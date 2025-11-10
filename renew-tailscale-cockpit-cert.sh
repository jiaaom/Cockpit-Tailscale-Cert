#!/bin/bash
#
# Tailscale Certificate Renewal Script for Cockpit
# This script renews the Tailscale certificate and updates Cockpit configuration
#

set -euo pipefail

# Automatically detect the Tailscale hostname and DNS name
HOSTNAME=$(tailscale status 2>/dev/null | head -1 | awk '{print $2}' || true)
if [[ -z "$HOSTNAME" ]]; then
    HOSTNAME=$(tailscale status 2>/dev/null | grep -m1 "^100\." | awk '{print $2}' || true)
fi

if [[ -z "$HOSTNAME" ]]; then
    echo "ERROR: Could not determine Tailscale hostname"
    exit 1
fi

# Get the full DNS name for certificate requests
if command -v python3 &> /dev/null; then
    DNS_NAME=$(tailscale status --json | python3 -c "import sys, json; data = json.load(sys.stdin); print(data['Self']['DNSName'].rstrip('.'))" 2>/dev/null)
fi

# Fallback if python3 not available or JSON parsing failed
if [[ -z "$DNS_NAME" ]]; then
    DNS_NAME=$(tailscale status --json 2>/dev/null | grep -o '"DNSName":[[:space:]]*"[^"]*"' | cut -d'"' -f4 | sed 's/\.$//' || true)
fi

if [[ -z "$DNS_NAME" ]]; then
    echo "ERROR: Could not determine Tailscale DNS name"
    exit 1
fi

CERT_DIR="/etc/cockpit/ws-certs.d"
COMBINED_CERT="${CERT_DIR}/10-tailscale.cert"
LOG_FILE="/var/log/tailscale-cockpit-cert-renewal.log"

# Function to log messages
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

# Start renewal process
log "Starting Tailscale certificate renewal for Cockpit"
log "Detected hostname: $HOSTNAME"

# Request new certificate from Tailscale
log "Requesting certificate from Tailscale..."
if tailscale cert "$DNS_NAME"; then
    log "Certificate successfully obtained from Tailscale"
else
    log "ERROR: Failed to obtain certificate from Tailscale"
    exit 1
fi

# Check if certificate files exist
if [[ ! -f "${DNS_NAME}.crt" ]] || [[ ! -f "${DNS_NAME}.key" ]]; then
    log "ERROR: Certificate files not found in current directory"
    exit 1
fi

# Backup existing certificate if it exists
if [[ -f "$COMBINED_CERT" ]]; then
    BACKUP="${COMBINED_CERT}.$(date +%Y%m%d-%H%M%S).bak"
    log "Backing up existing certificate to $BACKUP"
    cp "$COMBINED_CERT" "$BACKUP"
fi

# Combine certificate and key
log "Creating combined certificate file..."
cat "${DNS_NAME}.crt" "${DNS_NAME}.key" > "$COMBINED_CERT"

# Set proper permissions
log "Setting permissions..."
chmod 640 "$COMBINED_CERT"
chown root:cockpit-ws "$COMBINED_CERT"

# Clean up temporary certificate files
log "Cleaning up temporary files..."
rm -f "${DNS_NAME}.crt" "${DNS_NAME}.key"

# Restart Cockpit to use new certificate
log "Restarting Cockpit service..."
if systemctl restart cockpit.socket; then
    log "Cockpit service restarted successfully"
else
    log "WARNING: Failed to restart Cockpit service"
    exit 1
fi

# Verify certificate expiration date
if command -v openssl &> /dev/null; then
    EXPIRY=$(openssl x509 -in "$COMBINED_CERT" -noout -enddate | cut -d= -f2)
    log "New certificate expires: $EXPIRY"
fi

log "Certificate renewal completed successfully"
exit 0
