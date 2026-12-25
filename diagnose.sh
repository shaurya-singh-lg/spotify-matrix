#!/usr/bin/env bash
#
# Quick health check for the Spotify matrix display.
# Run on the Pi when the panel has stopped showing anything.

set -uo pipefail

PROJECT_DIR="${PROJECT_DIR:-$HOME/spotify-matrix}"
TOKEN_FILE="$PROJECT_DIR/.cache/spotify_token.json"

hr() { printf '\n\033[1;36m--- %s\033[0m\n' "$*"; }

hr "Service"
systemctl is-active spotify-matrix || true
systemctl is-enabled spotify-matrix || true

hr "Last 15 log lines"
sudo journalctl -u spotify-matrix -n 15 --no-pager

hr "Network"
if ping -c 2 -W 3 api.spotify.com >/dev/null 2>&1; then
  echo "api.spotify.com reachable"
else
  echo "CANNOT REACH api.spotify.com — check WiFi"
fi

hr "Token"
if [[ -f "$TOKEN_FILE" ]]; then
  sudo ls -la "$TOKEN_FILE"
  echo "last modified: $(sudo stat -c %y "$TOKEN_FILE")"
else
  echo "NO TOKEN FILE at $TOKEN_FILE — needs authorising"
  exit 1
fi

hr "Spotify API status"
TOKEN=$(sudo python3 -c "import json,sys;print(json.load(open('$TOKEN_FILE'))['access_token'])" 2>/dev/null)
if [[ -z "${TOKEN:-}" ]]; then
  echo "Could not read access token from $TOKEN_FILE"
  exit 1
fi

CODE=$(curl -s -o /dev/null -w "%{http_code}" \
  -H "Authorization: Bearer $TOKEN" \
  https://api.spotify.com/v1/me/player/currently-playing)

echo "HTTP $CODE"
case "$CODE" in
  200) echo "  Playing — data returned. Problem is downstream of the API." ;;
  204) echo "  Spotify reports nothing playing. Check Spotify Connect state." ;;
  401) echo "  Token expired and refresh is failing. Re-authorise." ;;
  403) echo "  Scope or User Management allowlist problem." ;;
  429) echo "  RATE LIMITED."
       RETRY=$(curl -s -D - -o /dev/null -H "Authorization: Bearer $TOKEN" \
         https://api.spotify.com/v1/me/player/currently-playing \
         | grep -i '^retry-after' | tr -d '\r' | awk '{print $2}')
       if [[ -n "${RETRY:-}" ]]; then
         echo "  Retry after ${RETRY}s (~$((RETRY / 60)) minutes)."
       fi
       echo "  Stop the service while it cools down; repeated 429s extend it."
       echo "  Then raise --poll-seconds in the unit file." ;;
  *)   echo "  Unexpected status." ;;
esac

hr "Flicker settings"
grep -o 'isolcpus=[0-9]*' /proc/cmdline || echo "isolcpus not set"
grep -o -- '--hardware-mapping [a-z-]*' /etc/systemd/system/spotify-matrix.service 2>/dev/null || true
grep -o -- '--poll-seconds [0-9.]*' /etc/systemd/system/spotify-matrix.service 2>/dev/null || echo "--poll-seconds not set (default 2.0 — will get rate limited)"
