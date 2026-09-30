#!/usr/bin/env bash
# Installs or updates PhoneMail on the Raspberry Pi, next to whatever else runs there.
# Run it on the Pi, in the unpacked folder (push.sh does this for you):
#
#   cd /srv/phonemail-next && bash deploy/install.sh
#
# First run: makes .env from deploy/env.pi.example with fresh secrets and stops, so you
# can read it. Later runs: back up the data, rebuild, restart, and check it's healthy.
set -euo pipefail
cd "$(dirname "$0")/.."

say() { printf '\n== %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

command -v docker >/dev/null || die "Docker isn't installed (curl -fsSL https://get.docker.com | sh)."
docker compose version >/dev/null 2>&1 || die "Docker Compose v2 is missing (apt install docker-compose-plugin)."
docker info >/dev/null 2>&1 || die "Can't talk to Docker: add yourself to the docker group (sudo usermod -aG docker \$USER, then log in again) or run with sudo."

# ---- .env ----
if [ ! -f .env ]; then
  say "First run: creating .env"
  cp deploy/env.pi.example .env
  secret() { head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n'; }
  sed -i "s/^INTERNAL_TOKEN=$/INTERNAL_TOKEN=$(secret)/; s/^POSTGRES_PASSWORD=$/POSTGRES_PASSWORD=$(secret)/" .env
  chmod 600 .env
  echo "Wrote .env with new secrets. Check DATA_DIR, the ports, PUBLIC_BASE_URL and COOKIE_SECURE,"
  echo "then run this script again:  nano .env && bash deploy/install.sh"
  exit 0
fi
set -a; . ./.env; set +a
[ -n "${DATA_DIR:-}" ] || die "DATA_DIR is not set in .env."
[ "${#INTERNAL_TOKEN}" -ge 32 ] || die "INTERNAL_TOKEN in .env must be at least 32 characters."

# ---- ports ----
# A port is fine if it's free, or already ours (this project's containers are running).
ours=$(docker compose ps -q 2>/dev/null | wc -l)
for p in "$WEB_PORT" "$API_PORT" "$MAILSVC_PORT" "$DB_PORT"; do
  if ss -ltnH "( sport = :$p )" 2>/dev/null | grep -q . && [ "$ours" -eq 0 ]; then
    die "Port $p is already in use on this Pi. Pick another in .env."
  fi
done

# ---- data folders (owned by the users inside the containers) ----
say "Data in $DATA_DIR"
sudo mkdir -p "$DATA_DIR/pgdata" "$DATA_DIR/attachments" "$DATA_DIR/avatars"
sudo chown 10001 "$DATA_DIR/attachments"   # mailsvc runs as "app" (uid 10001)
sudo chown 1000 "$DATA_DIR/avatars"        # api runs as "node" (uid 1000)

# ---- back up before changing anything (not on the very first install) ----
# To a different disk from DATA_DIR by default (home is on the SD card, data on the NVMe).
export BACKUP_DIR="${BACKUP_DIR:-$HOME/phonemail-backups}"
if [ "$ours" -gt 0 ]; then
  say "Backing up first, to $BACKUP_DIR"
  bash scripts/backup.sh
fi

say "Building and starting (the first build on a Pi takes a few minutes)"
docker compose up -d --build --remove-orphans

say "Waiting for it to be healthy"
for i in $(seq 1 60); do
  if curl -fsS "http://${WEB_BIND:-127.0.0.1}:$WEB_PORT/api/health" >/dev/null 2>&1; then
    curl -sS "http://${WEB_BIND:-127.0.0.1}:$WEB_PORT/api/health"; echo
    docker compose ps --format 'table {{.Service}}\t{{.Status}}'
    say "PhoneMail is up on http://${WEB_BIND:-127.0.0.1}:$WEB_PORT (and via nginx at ${PUBLIC_BASE_URL:-your site})"
    exit 0
  fi
  sleep 3
done
docker compose ps
docker compose logs --tail 40 api mailsvc
die "Not healthy after 3 minutes: see the logs above."
