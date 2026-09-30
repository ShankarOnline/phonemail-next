#!/usr/bin/env bash
# Copies the live build's Twilio and mail-relay settings into this build's .env, on the Pi,
# so the secrets never travel anywhere. Run on the Pi at the switch-over (deploy/README.md):
#
#   cd /srv/phonemail-next && bash deploy/import-live-settings.sh /path/to/live/build
#
# Without a path, the live build's folder is found from its running containers. Existing
# values in .env are replaced; nothing else in .env changes. A copy of .env is kept first.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f .env ] || { echo "No .env here yet: run deploy/install.sh first." >&2; exit 1; }

live="${1:-}"
if [ -z "$live" ]; then
  id=$(docker ps --format '{{.ID}} {{.Ports}}' | awk '/:2525->/ {print $1; exit}')
  [ -n "$id" ] && live=$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project.working_dir" }}' "$id")
fi
[ -n "$live" ] && [ -f "$live/.env" ] || { echo "Can't find the live build's .env; pass its folder." >&2; exit 1; }
echo "Live build: $live"

get() { # KEY FILE -> value (last one wins), quotes removed
  { grep -E "^$1=" "$2" 2>/dev/null || true; } | tail -1 | cut -d= -f2- | sed -E 's/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/'
}
set_env() { # KEY VALUE: replace or append in our .env
  local k="$1" v="$2"
  [ -n "$v" ] || return 0
  if grep -qE "^$k=" .env; then
    sed -i "s|^$k=.*|$k=$(printf '%s' "$v" | sed 's/[|&\\]/\\&/g')|" .env
  else
    printf '%s=%s\n' "$k" "$v" >> .env
  fi
  echo "  $k copied"
}

cp .env ".env.before-import.$(date +%Y%m%d-%H%M%S)"
chmod 600 .env.before-import.*

# The live build keeps the SID and token in a separate root-only file (TWILIO_ENV_FILE).
twenv=$(get TWILIO_ENV_FILE "$live/.env")
secrets=$(mktemp); chmod 600 "$secrets"; trap 'rm -f "$secrets"' EXIT
cat "$live/.env" > "$secrets"
if [ -n "$twenv" ]; then
  case "$twenv" in /*) ;; *) twenv="$live/$twenv";; esac
  sudo cat "$twenv" >> "$secrets"
fi

for k in TWILIO_ACCOUNT_SID TWILIO_AUTH_TOKEN TWILIO_VERIFY_SID TWILIO_FROM_NUMBER MAIL_DOMAIN MAIL_LEGACY_DOMAINS RESERVED_ALIASES SMTP_RELAY SMTP_HOSTNAME; do
  set_env "$k" "$(get "$k" "$secrets")"
done
echo "Done. Check .env (AUTH_MODE=auto, the ports and DOCKER_SUBNET for the switch), then: bash deploy/install.sh"
