#!/bin/bash
set -euo pipefail

# Auto-Dev Framework installer
# Works on any Linux with systemd (AWS, Azure, GCP, on-premise)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="$(dirname "$SCRIPT_DIR")"
SERVICE_USER="${AUTO_DEV_USER:-devops}"
INSTALL_DIR="${AUTO_DEV_BASE:-/opt/auto-dev}"
LOG_DIR="${AUTO_DEV_LOG:-/var/log/auto-dev}"

echo "=== Auto-Dev Framework Installer ==="
echo "Install dir: $INSTALL_DIR"
echo "Service user: $SERVICE_USER"
echo ""

# 1. Create service user if not exists
if ! id "$SERVICE_USER" &>/dev/null; then
    echo "[1/7] Creating user: $SERVICE_USER"
    sudo useradd -r -m -s /bin/bash "$SERVICE_USER"
    sudo usermod -aG docker "$SERVICE_USER"
else
    echo "[1/7] User $SERVICE_USER already exists"
    # Ensure docker group membership
    sudo usermod -aG docker "$SERVICE_USER" 2>/dev/null || true
fi

# Configure passwordless sudo for service management
echo "[1.5/7] Configuring sudo permissions"
cat <<SUDOERS | sudo tee /etc/sudoers.d/auto-dev > /dev/null
# Auto-Dev Framework: allow service user to manage the service and docker
${SERVICE_USER} ALL=(root) NOPASSWD: /usr/bin/systemctl start auto-dev
${SERVICE_USER} ALL=(root) NOPASSWD: /usr/bin/systemctl stop auto-dev
${SERVICE_USER} ALL=(root) NOPASSWD: /usr/bin/systemctl restart auto-dev
${SERVICE_USER} ALL=(root) NOPASSWD: /usr/bin/systemctl restart docker
SUDOERS
sudo chmod 440 /etc/sudoers.d/auto-dev

# 2. Create directories
echo "[2/7] Creating directories"
sudo mkdir -p "$INSTALL_DIR"
sudo mkdir -p "$INSTALL_DIR/.secrets"
sudo mkdir -p "$INSTALL_DIR/.state-backup"
sudo mkdir -p "$LOG_DIR"
sudo chown -R "$SERVICE_USER:$SERVICE_USER" "$INSTALL_DIR"

sudo chown -R "$SERVICE_USER:$SERVICE_USER" "$LOG_DIR"
sudo chmod 700 "$INSTALL_DIR/.secrets"

# 3. Copy framework files
echo "[3/7] Copying framework files"
sudo cp -r "$BASE_DIR/src" "$INSTALL_DIR/"
sudo cp -r "$BASE_DIR/scripts" "$INSTALL_DIR/"
sudo cp -r "$BASE_DIR/config" "$INSTALL_DIR/"
sudo cp -r "$BASE_DIR/templates" "$INSTALL_DIR/"
sudo cp "$BASE_DIR/docker-compose.yml" "$INSTALL_DIR/"
sudo chmod +x "$INSTALL_DIR/scripts/"*.sh
sudo chmod +x "$INSTALL_DIR/scripts/hooks/"*.sh 2>/dev/null || true
sudo chmod +x "$INSTALL_DIR/scripts/lib/"*.sh 2>/dev/null || true
sudo chown -R "$SERVICE_USER:$SERVICE_USER" "$INSTALL_DIR"

# Create config.env from example if it does not exist
[ -f "$INSTALL_DIR/config/config.env" ] || sudo cp "$INSTALL_DIR/config/config.example.env" "$INSTALL_DIR/config/config.env"

# 4. Install systemd service (with user substitution)
echo "[4/7] Installing systemd service"
if [ -f "$BASE_DIR/config/auto-dev.service" ]; then
    sudo sed "s/User=devops/User=$SERVICE_USER/g; s/Group=devops/Group=$SERVICE_USER/g" \
        "$BASE_DIR/config/auto-dev.service" | sudo tee /etc/systemd/system/auto-dev.service > /dev/null
else
    echo "  Service file not found in config/, set up manually"
fi
sudo systemctl daemon-reload

# 5. Install cron jobs (with user substitution)
echo "[5/7] Installing cron jobs"
if [ -f "$BASE_DIR/config/auto-dev.cron" ]; then
    sudo sed "s/SERVICE_USER=devops/SERVICE_USER=$SERVICE_USER/g; s/ devops / $SERVICE_USER /g" \
        "$BASE_DIR/config/auto-dev.cron" | sudo tee /etc/cron.d/auto-dev > /dev/null
    sudo chmod 644 /etc/cron.d/auto-dev
else
    echo "  Cron file not found in config/, set up manually"
fi

# 6. Configure journald
echo "[6/7] Configuring journald"
sudo mkdir -p /etc/systemd/journald.conf.d
cat <<'EOF' | sudo tee /etc/systemd/journald.conf.d/auto-dev.conf > /dev/null
[Journal]
SystemMaxUse=2G
SystemMaxFileSize=200M
MaxRetentionSec=30day
Compress=yes
EOF
sudo systemctl restart systemd-journald

# 7. Configure logrotate
echo "[7/7] Configuring logrotate"
cat <<EOF | sudo tee /etc/logrotate.d/auto-dev > /dev/null
$LOG_DIR/*.log {
    daily
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    create 0640 $SERVICE_USER $SERVICE_USER
    maxsize 100M
}
EOF

echo ""
echo "=== Installation Complete ==="
echo ""
echo "Next steps:"
echo "  1. Add secrets:"
echo "     echo 'sk-ant-...' > $INSTALL_DIR/.secrets/anthropic-api-key"
echo "     echo 'https://...' > $INSTALL_DIR/.secrets/teams-webhook-url"
echo "     chmod 600 $INSTALL_DIR/.secrets/*"
echo ""
echo "  2. Set up your project:"
echo "     $INSTALL_DIR/scripts/init-project.sh /path/to/your/project"
echo ""
echo "  3. Start the service:"
echo "     sudo systemctl enable auto-dev"
echo "     sudo systemctl start auto-dev"
