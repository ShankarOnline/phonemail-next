#!/usr/bin/env bash
# Sends this folder to the Raspberry Pi and runs deploy/install.sh there.
# Run from this PC (Git Bash), in the phonemail folder:
#
#   bash deploy/push.sh                     # to jaiaditya@100.93.52.114:/srv/phonemail-next
#   PI=jai@100.117.120.84 bash deploy/push.sh   # the staging Pi
#
# Only the source goes: no .env (secrets stay on the Pi), no node_modules, builds,
# backups, test output or screenshots. Needs SSH key access to the Pi.
set -euo pipefail
cd "$(dirname "$0")/.."

PI="${PI:-jaiaditya@100.93.52.114}"
APP_DIR="${APP_DIR:-/srv/phonemail-next}"

echo "Packing…"
tar -czf /tmp/phonemail-src.tgz \
  --exclude='./.env' --exclude='./backups' --exclude='*/node_modules' --exclude='./web/dist' \
  --exclude='./web/e2e/test-results' --exclude='./web/e2e/screenshots' --exclude='./.git' \
  --exclude='*.log' --exclude='./.idea' --exclude='./.vscode' --exclude='./deploy/live-config' .
ls -lh /tmp/phonemail-src.tgz | awk '{print "  " $5}'

echo "Copying to $PI:$APP_DIR…"
ssh "$PI" "sudo mkdir -p '$APP_DIR' && sudo chown \$(id -u):\$(id -g) '$APP_DIR'"
scp -q /tmp/phonemail-src.tgz "$PI:/tmp/phonemail-src.tgz"
# Unpack over the old copy; files deleted here are removed there too (except .env, its copies and data).
ssh "$PI" "cd '$APP_DIR' && find . -mindepth 1 -maxdepth 1 ! -name '.env*' ! -name backups -exec rm -rf {} + && tar -xzf /tmp/phonemail-src.tgz && rm /tmp/phonemail-src.tgz"
rm -f /tmp/phonemail-src.tgz

echo "Installing…"
ssh -t "$PI" "cd '$APP_DIR' && bash deploy/install.sh"
