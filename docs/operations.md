# Operations Guide

## Prerequisites

- VM: 2vCPU, 4GB RAM, ARM recommended
  - AWS: t4g.medium
  - Azure: B2pts v2
  - GCP: t2a-standard-2
- OS: Ubuntu 24.04 LTS (or equivalent)
- Docker + Docker Compose v2
- Claude Code CLI (authenticated)
- Python 3.12+

## systemd Service

### Unit File

```ini
# /etc/systemd/system/auto-dev.service
[Unit]
Description=Auto-Dev Framework (immortal.py)
After=network-online.target docker.service
Wants=network-online.target
Requires=docker.service

[Service]
Type=notify
User=devops
Group=devops
WorkingDirectory=/opt/auto-dev

EnvironmentFile=-/opt/auto-dev/config/config.env

# NOTE: Docker Compose lifecycle (up/down) removed because NoNewPrivileges=true
# blocks sudo. Manage Docker containers separately or via socket activation.
ExecStart=/usr/bin/python3 /opt/auto-dev/src/immortal.py
ExecStop=/bin/kill -TERM $MAINPID

# Restart policy
TimeoutStopSec=30
Restart=always
RestartSec=30
StartLimitIntervalSec=300
StartLimitBurst=5

# Resource limits (cgroup v2)
MemoryMax=4G
MemoryHigh=3G
CPUQuota=200%
LimitNOFILE=65536

# Security
ProtectSystem=strict
ReadWritePaths=/opt/auto-dev/.state-backup /opt/auto-dev/project /opt/auto-dev/metrics /opt/auto-dev/.secrets /var/log/auto-dev
PrivateTmp=true
NoNewPrivileges=true
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
ProtectHostname=true
ProtectClock=true
RestrictNamespaces=true
PrivateDevices=true

# OOM
OOMPolicy=stop
OOMScoreAdjust=-500

# Watchdog
WatchdogSec=120
NotifyAccess=main

# Logging
StandardOutput=journal
StandardError=journal
SyslogIdentifier=auto-dev

[Install]
WantedBy=multi-user.target
```

### Basic Commands

```bash
sudo systemctl start auto-dev
sudo systemctl stop auto-dev
sudo systemctl restart auto-dev
sudo systemctl status auto-dev
journalctl -u auto-dev -f                        # realtime log
journalctl -u auto-dev --since "1 hour ago"      # recent log
```

## Cron Jobs

```bash
# /etc/cron.d/auto-dev

# --- Health ---
*/5  * * * * devops /opt/auto-dev/scripts/watchdog-cron.sh >> /var/log/auto-dev/watchdog.log 2>&1
*/15 * * * * devops /opt/auto-dev/scripts/disk-monitor.sh  >> /var/log/auto-dev/disk.log 2>&1

# --- Metrics ---
*    * * * * devops /opt/auto-dev/scripts/collect-metrics.sh

# --- Cleanup ---
0 3  * * *   devops /opt/auto-dev/scripts/docker-cleanup.sh >> /var/log/auto-dev/docker-cleanup.log 2>&1

# --- Reporting ---
0 9  * * *   devops /opt/auto-dev/scripts/daily-report.sh

# --- Autonomy Level ---
# Autonomy level switching (weekday/weekend/holiday) is consolidated in holiday-check.sh
55 8 * * *   devops /opt/auto-dev/scripts/holiday-check.sh

# --- Maintenance ---
0 3  * * 0   root   /opt/auto-dev/scripts/maintenance.sh >> /var/log/auto-dev/maintenance.log 2>&1
0 */6 * * *  devops /opt/auto-dev/scripts/backup-state.sh

# --- VM Events (cloud-specific, optional) ---
# */30 * * * * devops /opt/auto-dev/scripts/check-vm-events.sh
```

## Log Management

### journald

```ini
# /etc/systemd/journald.conf.d/auto-dev.conf
[Journal]
SystemMaxUse=2G
SystemMaxFileSize=200M
MaxRetentionSec=30day
Compress=yes
```

### logrotate

```conf
# /etc/logrotate.d/auto-dev
/var/log/auto-dev/*.log {
    daily
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    create 0640 devops devops
    maxsize 100M
}
```

## Monitoring Layers

```
Layer 1: systemd watchdog     Process liveness (120s timeout)
Layer 2: immortal.py          disk / network / docker / API health check
Layer 3: cron scripts         Host-level monitoring (disk, VM events)
Layer 4: Teams notification   Human notification (with throttle)
Layer 5: Local metrics        TSV files for trend analysis (30-day retention)
```

### Metrics Collection

1-minute interval, appended to daily TSV. 30-day retention.

```
timestamp  cpu_usage  mem_usage  disk_usage  docker_containers  docker_disk
```

### Daily Report (Teams)

Sent at 09:00 daily:
- CPU/Memory/Disk peak values
- Service uptime
- Restart count
- Completed task count
- Estimated API cost

## Kill Switch

```bash
# L1: Soft stop (next cycle)
touch /opt/auto-dev/project/.state/KILL_SWITCH

# L2: Service stop (immediate)
sudo systemctl stop auto-dev

# L3: Full stop (including Docker)
sudo systemctl stop auto-dev
docker compose -f /opt/auto-dev/docker-compose.yml down

# L4: VM stop
# AWS:   aws ec2 stop-instances --instance-ids i-xxxxx
# Azure: az vm stop --name myVm --resource-group myRg
# GCP:   gcloud compute instances stop myVm --zone us-central1-a
```

## Weekly Maintenance

Runs automatically at Sunday 03:00 (scripts/maintenance.sh):

1. Back up .state/
2. Enter maintenance mode
3. `apt-get update && upgrade`
4. Pull latest Docker images
5. Docker system prune
6. Reboot if required (systemd auto-recovery)

## Troubleshooting

### Service won't start

```bash
journalctl -u auto-dev -n 50 --no-pager
# If StartLimitBurst exceeded:
sudo systemctl reset-failed auto-dev
sudo systemctl start auto-dev
```

### Disk full

```bash
docker system prune -af
journalctl --vacuum-size=500M
find /tmp -type f -mtime +1 -delete
```

### Claude Code authentication expired

```bash
claude auth login
sudo systemctl restart auto-dev
```

### Docker environment broken

```bash
docker compose -f /opt/auto-dev/docker-compose.yml down
sudo systemctl restart auto-dev
```

## Multi-Cloud Deployment Notes

| Item | AWS | Azure | GCP |
|------|-----|-------|-----|
| VM | EC2 (t4g) | VM (B2pts v2) | Compute Engine (t2a) |
| Spot/Preemptible | Spot Instance | Spot VM | Spot VM |
| Secrets (optional) | SSM Parameter Store | Key Vault | Secret Manager |
| Firewall | Security Group | NSG | Firewall Rules |
| Auto-start on boot | systemd enable | systemd enable | systemd enable |
| VM metadata | IMDSv2 | IMDS | Metadata Server |

Core deployment is identical across all clouds. Only the VM provisioning and optional secret management differ.
