#!/usr/bin/env bash
# Installs or updates fTube's server on the home server from this checkout: copies sync-server
# there and runs stack/install.sh, which runs the ftube server with Invidious, TorrServer,
# Prowlarr and FlareSolverr behind it.
#
#   sync-server/deploy.sh                          the host in sync-server/host.txt
#   sync-server/deploy.sh root@10.0.0.5            another host
#   sync-server/deploy.sh [host] --import          first install: copy the indexers and torrent
#                                                  cache settings of the Prowlarr and TorrServer
#                                                  named in ~/.ftube/provision.env
#   sync-server/deploy.sh [host] --no-provision    leave ~/.ftube/provision.env alone
#
# Any other option goes to install.sh (--port, --also-port, --language, …; see its top).
# Unless told otherwise it installs into ~/ftube-sync on the host.
#
# ~/.ftube/provision.env, when it exists, gets the server's address and token and the addresses
# of what it runs, so android/scripts/provision.sh hands them to each TV. Nothing secret is
# printed.
set -euo pipefail
cd "$(dirname "$0")"
host="${FTUBE_SYNC_HOST:-$(cat host.txt 2>/dev/null || true)}"
if [[ $# -gt 0 && $1 != -* ]]; then host="$1"; shift; fi
[[ -n $host ]] || { echo "Pass user@host or put it in sync-server/host.txt." >&2; exit 1; }
env_file="$HOME/.ftube/provision.env"
import="" provision=1 dir="ftube-sync" args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --import) import=1; shift ;;
    --no-provision) provision=""; shift ;;
    --dir) dir="$2"; shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done
ssh_() { ssh -o BatchMode=yes "$host" "$@"; }
penv() { [[ -f $env_file ]] && sed -n "s/^$1=//p" "$env_file" | tail -1; }

[[ -z $import || -f $env_file ]] || { echo "--import reads $env_file, which doesn't exist." >&2; exit 1; }

echo "Uploading to ${host}:~/ftube-src…"
rsync -a --delete --exclude ftube-sync --exclude data --exclude '*_test.go' --exclude '*.mjs' \
  -e 'ssh -o BatchMode=yes' ./ "$host:ftube-src/"

# The import's addresses and key go by stdin, not the command line.
{
  if [[ -n $import ]]; then
    printf 'export FTUBE_IMPORT_PROWLARR_URL=%q FTUBE_IMPORT_PROWLARR_KEY=%q FTUBE_IMPORT_TORRSERVER_URL=%q\n' \
      "$(penv provisionProwlarrURL)" "$(penv provisionProwlarrKey)" "$(penv provisionTorrServerURL)"
  fi
  printf 'exec ftube-src/stack/install.sh --dir %q --quiet' "$dir"
  [[ ${#args[@]} -gt 0 ]] && printf ' %q' "${args[@]}"
  echo
} | ssh_ bash -s

[[ -n $provision && -f $env_file ]] || exit 0
remote="$(ssh_ "sed -n -e 's/^FTUBE_PUBLIC_URL=/url=/p' -e 's/^FTUBE_SYNC_TOKEN=/token=/p' -e 's/^PROWLARR_API_KEY=/prowlarr=/p' $dir/.env")"
url="$(sed -n 's/^url=//p' <<<"$remote")"
token="$(sed -n 's/^token=//p' <<<"$remote")"
prowlarr="$(sed -n 's/^prowlarr=//p' <<<"$remote")"
tmp="$(mktemp)"
grep -v -E '^provision(Sync(URL|Token)|ServerURL|TorrServerURL|ProwlarrURL|ProwlarrKey)=' "$env_file" > "$tmp" || true
printf 'provisionSyncURL=%s\nprovisionSyncToken=%s\nprovisionServerURL=%s\nprovisionTorrServerURL=%s/ts\nprovisionProwlarrURL=%s/prowlarr\nprovisionProwlarrKey=%s\n' \
  "$url" "$token" "$url" "$url" "$url" "$prowlarr" >> "$tmp"
chmod 600 "$tmp" && mv "$tmp" "$env_file"
echo "Saved the server's addresses and token to $env_file for android/scripts/provision.sh."

# Offer the other keys in provision.env as the household's settings, dated so that anything
# already set on a TV or in the web UI wins. (The server sets its own addresses itself.) The
# token goes by environment, not argv.
FTUBE_SYNC_TOKEN="$token" python3 -I - "$env_file" "$url" <<'PY'
import json, os, sys, urllib.request
env, server = sys.argv[1:3]
token = os.environ["FTUBE_SYNC_TOKEN"]
names = {"provisionOpenSubtitlesKey": "openSubtitlesAPIKey", "provisionOpenSubtitlesUser": "openSubtitlesUsername",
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
