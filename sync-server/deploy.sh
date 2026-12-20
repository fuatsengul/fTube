#!/usr/bin/env bash
# Builds ftube-sync and runs it with Docker Compose on the home server.
#
#   sync-server/deploy.sh                 the host in sync-server/host.txt (or $FTUBE_SYNC_HOST)
#   sync-server/deploy.sh root@10.0.0.5   another host
#
# The first deploy generates a token on the server (in ~/ftube-sync/.env there). If
# ~/.ftube/provision.env exists, the server's address and token are written into it as
# provisionSyncURL / provisionSyncToken, so android/scripts/provision.sh hands them to each TV.
# The token is never printed.
set -euo pipefail
cd "$(dirname "$0")"
host="${1:-${FTUBE_SYNC_HOST:-$(cat host.txt 2>/dev/null || true)}}"
[[ -n $host ]] || { echo "Pass user@host or put it in sync-server/host.txt." >&2; exit 1; }
dir="ftube-sync"   # relative to the remote user's home
port=3100
ssh_() { ssh -o BatchMode=yes "$host" "$@"; }

case "$(ssh_ uname -m)" in
  x86_64) arch=amd64 ;;
  aarch64|arm64) arch=arm64 ;;
  armv7l) arch=arm ;;
  *) echo "Unknown server architecture." >&2; exit 1 ;;
esac

echo "Building for linux/${arch}…"
CGO_ENABLED=0 GOOS=linux GOARCH=$arch go build -trimpath -ldflags="-s -w" -o ftube-sync .

echo "Uploading to ${host}:~/${dir}…"
ssh_ "mkdir -p $dir/data && chown 65534:65534 $dir/data"
scp -q -o BatchMode=yes ftube-sync Dockerfile docker-compose.yml "$host:$dir/"
ssh_ "cd $dir && if [ ! -s .env ]; then
        umask 077
        printf 'FTUBE_SYNC_TOKEN=%s\n' \"\$(head -c 48 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | cut -c1-40)\" > .env
        echo 'Generated a new token.'
      fi
      docker compose up -d --build --remove-orphans 2>&1 | tail -3"
rm -f ftube-sync

ip="${host#*@}"
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if status="$(curl -fsS --max-time 2 "http://$ip:$port/v1/status" 2>/dev/null)"; then
    echo "Running: $status"
    break
  fi
  sleep 1
done
[[ -n ${status:-} ]] || { echo "Not answering on $ip:$port yet — check: ssh $host 'cd $dir && docker compose logs'" >&2; exit 1; }

env_file="$HOME/.ftube/provision.env"
if [[ -f $env_file ]]; then
  token="$(ssh_ "sed -n 's/^FTUBE_SYNC_TOKEN=//p' $dir/.env")"
  tmp="$(mktemp)"
  grep -v -E '^provisionSync(URL|Token)=' "$env_file" > "$tmp" || true
  printf 'provisionSyncURL=http://%s:%s\nprovisionSyncToken=%s\n' "$ip" "$port" "$token" >> "$tmp"
  chmod 600 "$tmp" && mv "$tmp" "$env_file"
  echo "Saved the address and token to $env_file — run android/scripts/provision.sh for each TV."

  # Offer the servers and keys from provision.env as the household's settings, dated so that
  # anything already set on a TV or in the web UI wins. The token goes by environment, not argv.
  FTUBE_SYNC_TOKEN="$token" python3 -I - "$env_file" "http://$ip:$port" <<'PY'
import json, os, sys, urllib.request
env, server = sys.argv[1:3]
token = os.environ["FTUBE_SYNC_TOKEN"]
names = {"provisionServerURL": "serverURL", "provisionTorrServerURL": "torrServerURL",
         "provisionProwlarrURL": "prowlarrURL", "provisionProwlarrKey": "prowlarrAPIKey",
         "provisionOpenSubtitlesKey": "openSubtitlesAPIKey", "provisionOpenSubtitlesUser": "openSubtitlesUsername",
         "provisionOpenSubtitlesPassword": "openSubtitlesPassword", "provisionTMDbKey": "tmdbAPIKey",
         "provisionMDBListKey": "mdbListAPIKey"}
changes = []
for line in open(env):
    key, _, value = line.strip().partition("=")
    if key in names and value:
        changes.append({"ns": "setting", "key": names[key], "value": value, "updatedAt": 1})
body = json.dumps({"device": "deploy", "since": 2**62, "changes": changes}).encode()
req = urllib.request.Request(server + "/v1/sync", data=body, method="POST",
                             headers={"Content-Type": "application/json", "Authorization": "Bearer " + token})
took = json.load(urllib.request.urlopen(req, timeout=10))["accepted"]
print(f"Household settings: offered {len(changes)}, {took} were new.")
PY
  unset token
fi
