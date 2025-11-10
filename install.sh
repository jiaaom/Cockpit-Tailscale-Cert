#!/bin/bash
#
# Cockpit Tailscale Certificate Installation Script
# This script automatically sets up Tailscale certificates for Cockpit and installs automatic renewal
#
# Prerequisites:
# - Tailscale must be installed and configured
# - Cockpit must be installed
# - Must be run as root or with sudo
#

set -euo pipefail

# Get the directory where this script is located (before we cd anywhere)
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Function to print colored messages
print_info() {
    echo -e "${GREEN}[INFO]${NC} $*"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $*"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $*"
}

# Check if running as root
if [[ $EUID -ne 0 ]]; then
   print_error "This script must be run as root or with sudo"
   exit 1
fi

# Check if Tailscale is installed
if ! command -v tailscale &> /dev/null; then
    print_error "Tailscale is not installed. Please install Tailscale first."
    exit 1
fi

# Check if Cockpit is installed
if ! systemctl list-unit-files --no-pager cockpit.socket &> /dev/null; then
    print_error "Cockpit is not installed. Please install Cockpit first."
    exit 1
fi

print_info "Starting Cockpit Tailscale certificate installation..."

# Get Tailscale hostname and DNS name
print_info "Detecting Tailscale hostname..."

# Get the short hostname for display
HOSTNAME=$(tailscale status 2>/dev/null | head -1 | awk '{print $2}' || true)
if [[ -z "$HOSTNAME" ]]; then
    HOSTNAME=$(tailscale status 2>/dev/null | grep -m1 "^100\." | awk '{print $2}' || true)
fi

if [[ -z "$HOSTNAME" ]]; then
    print_error "Could not determine Tailscale hostname. Is Tailscale running?"
    exit 1
fi

# Get the full DNS name for certificate requests
if command -v python3 &> /dev/null; then
    DNS_NAME=$(tailscale status --json | python3 -c "import sys, json; data = json.load(sys.stdin); print(data['Self']['DNSName'].rstrip('.'))" 2>/dev/null)
fi

# Fallback if python3 not available or JSON parsing failed
if [[ -z "$DNS_NAME" ]]; then
    # Try to extract from status output (format: hostname.tailnet.ts.net.)
    DNS_NAME=$(tailscale status --json 2>/dev/null | grep -o '"DNSName":[[:space:]]*"[^"]*"' | cut -d'"' -f4 | sed 's/\.$//' || true)
fi

# Last resort: construct from hostname (may not work for custom tailnets)
if [[ -z "$DNS_NAME" ]]; then
    print_error "Could not determine Tailscale DNS name. Please ensure Tailscale is running."
    exit 1
fi

print_info "Detected hostname: $HOSTNAME"
print_info "DNS name: $DNS_NAME"

# Certificate directory and file paths
CERT_DIR="/etc/cockpit/ws-certs.d"
CERT_FILE="${CERT_DIR}/10-tailscale.cert"
KEY_FILE="${CERT_DIR}/10-tailscale.key"
SELF_SIGNED_CERT="${CERT_DIR}/0-self-signed.cert"
SELF_SIGNED_KEY="${CERT_DIR}/0-self-signed.key"

# Check if Tailscale certificate already exists
if [[ -f "$CERT_FILE" ]]; then
    print_warning "Tailscale certificate already exists at $CERT_FILE"

    # Check if it's still valid
    if command -v openssl &> /dev/null; then
        EXPIRY=$(openssl x509 -in "$CERT_FILE" -noout -enddate | cut -d= -f2)
        EXPIRY_EPOCH=$(date -d "$EXPIRY" +%s 2>/dev/null || date -j -f "%b %d %T %Y %Z" "$EXPIRY" +%s 2>/dev/null)
        CURRENT_EPOCH=$(date +%s)
        DAYS_LEFT=$(( (EXPIRY_EPOCH - CURRENT_EPOCH) / 86400 ))

        if [[ $DAYS_LEFT -gt 0 ]]; then
            print_info "Current certificate is valid for $DAYS_LEFT more days (expires: $EXPIRY)"
            read -p "Do you want to renew it anyway? (y/N): " -n 1 -r
            echo
            if [[ ! $REPLY =~ ^[Yy]$ ]]; then
                print_info "Skipping certificate renewal"
            else
                print_info "Proceeding with certificate renewal..."
            fi
        else
            print_warning "Certificate has expired! Renewing..."
        fi
    fi
fi

# Request certificate from Tailscale if needed
if [[ ! -f "$CERT_FILE" ]] || [[ ${REPLY:-n} =~ ^[Yy]$ ]]; then
    print_info "Requesting certificate from Tailscale..."
    print_info "Running: tailscale cert $DNS_NAME"

    # Change to /tmp to avoid cluttering current directory
    cd /tmp

    if tailscale cert "$DNS_NAME"; then
        print_info "Certificate successfully obtained from Tailscale"
    else
        print_error "Failed to obtain certificate from Tailscale"
        exit 1
    fi

    # Check if certificate files exist (tailscale cert creates files with DNS name)
    if [[ ! -f "/tmp/${DNS_NAME}.crt" ]] || [[ ! -f "/tmp/${DNS_NAME}.key" ]]; then
        print_error "Certificate files not found in /tmp"
        exit 1
    fi

    # Create cert directory if it doesn't exist
    mkdir -p "$CERT_DIR"

    # Backup existing certificates if they exist
    if [[ -f "$CERT_FILE" ]]; then
        BACKUP="${CERT_FILE}.$(date +%Y%m%d-%H%M%S).bak"
        print_info "Backing up existing certificate to $BACKUP"
        cp "$CERT_FILE" "$BACKUP"
    fi
    if [[ -f "$KEY_FILE" ]]; then
        BACKUP="${KEY_FILE}.$(date +%Y%m%d-%H%M%S).bak"
        print_info "Backing up existing key to $BACKUP"
        cp "$KEY_FILE" "$BACKUP"
    fi

    # Copy certificate and key as separate files
    print_info "Installing certificate and key files..."
    cp "/tmp/${DNS_NAME}.crt" "$CERT_FILE"
    cp "/tmp/${DNS_NAME}.key" "$KEY_FILE"

    # Set proper permissions
    print_info "Setting permissions..."
    chmod 644 "$CERT_FILE"
    chmod 600 "$KEY_FILE"

    # Check if cockpit-ws group exists, otherwise use root
    if getent group cockpit-ws > /dev/null 2>&1; then
        chown root:cockpit-ws "$CERT_FILE"
        chown root:cockpit-ws "$KEY_FILE"
    else
        print_warning "cockpit-ws group not found, using root:root"
        chown root:root "$CERT_FILE"
        chown root:root "$KEY_FILE"
    fi

    # Clean up temporary certificate files
    print_info "Cleaning up temporary files..."
    rm -f "/tmp/${DNS_NAME}.crt" "/tmp/${DNS_NAME}.key"

    # Backup and disable self-signed certificates
    if [[ -f "$SELF_SIGNED_CERT" ]] && [[ -f "$SELF_SIGNED_KEY" ]]; then
        print_info "Backing up self-signed certificates..."
        mv "$SELF_SIGNED_CERT" "${SELF_SIGNED_CERT}.bak" 2>/dev/null || true
        mv "$SELF_SIGNED_KEY" "${SELF_SIGNED_KEY}.bak" 2>/dev/null || true
    fi
fi

# Install renewal script
print_info "Installing renewal script..."
if [[ -f "$SCRIPT_DIR/renew-tailscale-cockpit-cert.sh" ]]; then
    cp "$SCRIPT_DIR/renew-tailscale-cockpit-cert.sh" /usr/local/bin/
    chmod +x /usr/local/bin/renew-tailscale-cockpit-cert.sh
    print_info "Renewal script installed to /usr/local/bin/renew-tailscale-cockpit-cert.sh"
else
    print_error "Renewal script not found in $SCRIPT_DIR"
    exit 1
fi

# Install systemd service
print_info "Installing systemd service..."
if [[ -f "$SCRIPT_DIR/tailscale-cockpit-cert-renewal.service" ]]; then
    cp "$SCRIPT_DIR/tailscale-cockpit-cert-renewal.service" /etc/systemd/system/
    print_info "Systemd service installed"
else
    print_error "Systemd service file not found in $SCRIPT_DIR"
    exit 1
fi

# Install systemd timer
print_info "Installing systemd timer..."
if [[ -f "$SCRIPT_DIR/tailscale-cockpit-cert-renewal.timer" ]]; then
    cp "$SCRIPT_DIR/tailscale-cockpit-cert-renewal.timer" /etc/systemd/system/
    print_info "Systemd timer installed"
else
    print_error "Systemd timer file not found in $SCRIPT_DIR"
    exit 1
fi

# Reload systemd daemon
print_info "Reloading systemd daemon..."
systemctl daemon-reload

# Enable and start the timer
print_info "Enabling and starting automatic renewal timer..."
systemctl enable tailscale-cockpit-cert-renewal.timer
systemctl start tailscale-cockpit-cert-renewal.timer

# Restart Cockpit to use new certificate
print_info "Restarting Cockpit service..."
if systemctl restart cockpit.socket; then
    print_info "Cockpit service restarted successfully"
else
    print_warning "Failed to restart Cockpit service"
fi

# Display certificate information
if command -v openssl &> /dev/null && [[ -f "$CERT_FILE" ]]; then
    EXPIRY=$(openssl x509 -in "$CERT_FILE" -noout -enddate | cut -d= -f2)
    print_info "Certificate expires: $EXPIRY"
fi

# Display timer status
print_info "Checking timer status..."
systemctl list-timers tailscale-cockpit-cert-renewal.timer --no-pager

# Get Tailscale URL (use python if available, otherwise construct from hostname)
if command -v python3 &> /dev/null; then
    TAILSCALE_URL=$(tailscale status --json | python3 -c "import sys, json; data = json.load(sys.stdin); print(data['Self']['DNSName'].rstrip('.'))" 2>/dev/null || echo "${HOSTNAME}.ts.net")
else
    # Fallback: construct from hostname (may not be accurate for custom domains)
    TAILSCALE_URL="${HOSTNAME}.ts.net"
fi

echo ""
print_info "============================================"
print_info "Installation completed successfully!"
print_info "============================================"
echo ""
print_info "You can now access Cockpit using:"
print_info "  https://${TAILSCALE_URL}:9090"
echo ""
print_info "The certificate will be automatically renewed monthly."
print_info "Check renewal logs at: /var/log/tailscale-cockpit-cert-renewal.log"
echo ""
print_info "To manually test renewal, run:"
print_info "  sudo systemctl start tailscale-cockpit-cert-renewal.service"
echo ""
