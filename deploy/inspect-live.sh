#!/usr/bin/env bash
# Reads (never changes) how the live build is set up on the Pi: its folder, its settings with
# every secret masked, Postfix, OpenDKIM and the nginx site. Run from this PC (Git Bash):
#
#   bash deploy/inspect-live.sh          # writes deploy/live-config/<date>.txt
#
# The Twilio secrets themselves never leave the Pi: import-live-settings.sh copies them there.
set -euo pipefail
cd "$(dirname "$0")"
PI="${PI:-jaiaditya@100.93.52.114}"
mkdir -p live-config
out="live-config/$(date +%Y%m%d-%H%M%S).txt"

ssh "$PI" 'bash -s' > "$out" <<'REMOTE'
mask() { sed -E 's/^([A-Za-z_]*(TOKEN|SECRET|PASSWORD|PASS|SID|KEY|AUTH)[A-Za-z_]*=).+/\1<set>/'; }
section() { printf '\n==== %s\n' "$*"; }

section "Live build containers"
docker ps --format '{{.Names}}\t{{.Image}}\t{{.Ports}}' 2>/dev/null || sudo -n docker ps --format '{{.Names}}\t{{.Ports}}'
# The live build's folder: the compose project of the container that publishes port 2525.
live=$(docker ps --format '{{.ID}} {{.Ports}}' 2>/dev/null | awk '/:2525->/ {print $1; exit}')
dir=""
[ -n "$live" ] && dir=$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project.working_dir" }}' "$live")
section "Live build folder"; echo "${dir:-not found}"

if [ -n "$dir" ]; then
  section "Its .env (secrets masked)"; mask < "$dir/.env" 2>/dev/null || echo "(unreadable)"
  twenv=$(grep -E '^TWILIO_ENV_FILE=' "$dir/.env" 2>/dev/null | cut -d= -f2-)
  if [ -n "$twenv" ]; then
    case "$twenv" in /*) ;; *) twenv="$dir/$twenv";; esac
    section "Twilio secrets file $twenv (masked)"; sudo -n cat "$twenv" 2>/dev/null | mask || echo "(root-only; import-live-settings.sh reads it with sudo)"
  fi
  section "Docker network"; docker network inspect -f '{{.Name}} {{range .IPAM.Config}}{{.Subnet}} gw {{.Gateway}}{{end}}' $(docker network ls -q --filter "label=com.docker.compose.project") 2>/dev/null
fi

section "Postfix (postconf -n)"; /usr/sbin/postconf -n 2>/dev/null | mask || echo "postfix not found"
section "Postfix services (master.cf, active lines)"; grep -Ev '^\s*(#|$)' /etc/postfix/master.cf 2>/dev/null
for f in transport virtual relay_domains relay_recipients sender_canonical; do
  [ -f "/etc/postfix/$f" ] && { section "/etc/postfix/$f"; grep -Ev '^\s*(#|$)' "/etc/postfix/$f"; }
done
section "OpenDKIM"; grep -Ev '^\s*(#|$)' /etc/opendkim.conf 2>/dev/null || echo "not found"
for f in /etc/opendkim/KeyTable /etc/opendkim/SigningTable /etc/opendkim/TrustedHosts; do
  [ -f "$f" ] && { section "$f"; cat "$f"; }
done
section "DNS the world sees"
for q in "MX phonemail.net" "TXT phonemail.net" "TXT _dmarc.phonemail.net"; do
  echo "$q: $(dig +short $q 2>/dev/null | tr '\n' ' ')"
done
section "nginx sites for phonemail"
grep -l phonemail /etc/nginx/sites-enabled/* 2>/dev/null | while read -r f; do echo "--- $f"; grep -Ev '^\s*(#|$)' "$f"; done
section "Listening ports"; ss -ltn 2>/dev/null | awk 'NR>1 {print $4}' | sort -u | tr '\n' ' '; echo
REMOTE

echo "Wrote deploy/$out"
