# Cockpit Tailscale Certificate Automation

Automatically configure and renew Tailscale TLS certificates for Cockpit web interface on Linux systems.

## Overview

This project provides scripts and systemd units to automatically obtain and renew valid TLS certificates from Tailscale for use with the Cockpit web interface, eliminating the need for self-signed certificates and browser security warnings.

## Features

- Automatic hostname detection from Tailscale
- Automatic certificate renewal via systemd timer
- Monthly renewal schedule (Tailscale certificates valid for 90 days)
- Detailed logging to `/var/log/tailscale-cockpit-cert-renewal.log`
- Automatic backup of previous certificates
- Zero manual configuration required

## Prerequisites

- Linux system with systemd
- [Tailscale](https://tailscale.com/) installed and configured
- [Cockpit](https://cockpit-project.org/) installed
- Root/sudo access

## Quick Installation

The easiest way to install is using the automated installation script:

```bash
# Clone the repository
git clone https://github.com/jiaaom/Cockpit-Tailscale-Cert.git
cd Cockpit-Tailscale-Cert

# Run the installation script
sudo ./install.sh
```

The script will:
- Automatically detect your Tailscale hostname
- Request and install the Tailscale certificate (if not already present)
- Set up automatic monthly certificate renewal
- Configure and restart Cockpit with the new certificate

That's it! You can now access Cockpit securely using your Tailscale URL.

## Manual Installation

If you prefer to install manually or need more control:

### 1. Initial Certificate Setup

First, manually request and install the Tailscale certificate:

```bash
# Request certificate from Tailscale (replace with your hostname or let the script detect it)
sudo tailscale cert $(tailscale status --json | grep -o '"HostName":"[^"]*"' | cut -d'"' -f4 | head -n1)

# Create combined certificate file for Cockpit
sudo bash -c 'HOSTNAME=$(tailscale status --json | grep -o '"'"'"HostName":"[^"]*"'"'"' | cut -d'"'"' -f4 | head -n1); cat ${HOSTNAME}.crt ${HOSTNAME}.key > /etc/cockpit/ws-certs.d/10-tailscale.cert'

# Set proper permissions
sudo chmod 640 /etc/cockpit/ws-certs.d/10-tailscale.cert
sudo chown root:cockpit-ws /etc/cockpit/ws-certs.d/10-tailscale.cert

# Backup and remove self-signed certificates
sudo mv /etc/cockpit/ws-certs.d/0-self-signed.cert /etc/cockpit/ws-certs.d/0-self-signed.cert.bak
sudo mv /etc/cockpit/ws-certs.d/0-self-signed.key /etc/cockpit/ws-certs.d/0-self-signed.key.bak

# Restart Cockpit
sudo systemctl restart cockpit.socket
```

### 2. Install Automatic Renewal

```bash
# Make the script executable and copy to system location
chmod +x renew-tailscale-cockpit-cert.sh
sudo cp renew-tailscale-cockpit-cert.sh /usr/local/bin/

# Install systemd service and timer
sudo cp tailscale-cockpit-cert-renewal.service /etc/systemd/system/
sudo cp tailscale-cockpit-cert-renewal.timer /etc/systemd/system/

# Reload systemd daemon
sudo systemctl daemon-reload

# Enable and start the timer
sudo systemctl enable tailscale-cockpit-cert-renewal.timer
sudo systemctl start tailscale-cockpit-cert-renewal.timer
```

### 3. Verify Installation

```bash
# Check timer status
sudo systemctl status tailscale-cockpit-cert-renewal.timer

# Check when the timer will run next
sudo systemctl list-timers tailscale-cockpit-cert-renewal.timer
```

## Testing

To manually test the renewal script:

```bash
# Run the script directly
sudo /usr/local/bin/renew-tailscale-cockpit-cert.sh

# Or trigger via systemd
sudo systemctl start tailscale-cockpit-cert-renewal.service

# View logs
sudo journalctl -u tailscale-cockpit-cert-renewal.service -f
# Or check the log file
sudo tail -f /var/log/tailscale-cockpit-cert-renewal.log
```

## How It Works

1. **Hostname Detection**: The script automatically detects your Tailscale hostname using `tailscale status --json`
2. **Certificate Request**: Requests a new certificate from Tailscale for your machine
3. **Certificate Installation**: Combines the certificate and key into a single file that Cockpit expects
4. **Permission Setup**: Sets appropriate permissions for security
5. **Service Restart**: Restarts Cockpit to use the new certificate
6. **Automatic Scheduling**: The systemd timer runs monthly to ensure certificates stay valid

## Accessing Cockpit

After installation, access Cockpit using your Tailscale hostname:

```
https://<your-hostname>.tail<xxxxx>.ts.net:9090
```

The browser will trust the certificate since it's signed by Tailscale's CA.

## Troubleshooting

### Check Tailscale hostname
```bash
tailscale status
```

### Verify certificate expiration
```bash
sudo openssl x509 -in /etc/cockpit/ws-certs.d/10-tailscale.cert -noout -dates
```

### View renewal logs
```bash
sudo cat /var/log/tailscale-cockpit-cert-renewal.log
```

### Manual renewal
If automatic renewal fails, you can always run the script manually:
```bash
sudo /usr/local/bin/renew-tailscale-cockpit-cert.sh
```

## Customization

### Change Renewal Frequency

Edit the timer file to change how often certificates are renewed:

```bash
sudo systemctl edit tailscale-cockpit-cert-renewal.timer
```

Example configurations:
- `OnCalendar=weekly` - Renew weekly
- `OnCalendar=*-*-1,15 03:00` - Renew on 1st and 15th of each month at 3 AM

After editing:
```bash
sudo systemctl daemon-reload
sudo systemctl restart tailscale-cockpit-cert-renewal.timer
```

## Supported Systems

- RHEL 9 / Rocky Linux 9 / AlmaLinux 9
- Fedora
- Debian / Ubuntu
- Any Linux distribution with systemd, Tailscale, and Cockpit

## License

MIT License - See LICENSE file for details

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

## Acknowledgments

- [Tailscale](https://tailscale.com/) for providing free, valid TLS certificates
- [Cockpit Project](https://cockpit-project.org/) for the excellent web-based administration interface
