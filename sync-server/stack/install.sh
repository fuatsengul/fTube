#!/usr/bin/env bash
# Installs or updates fTube's all-in-one server: the ftube server with Invidious (and its
# companion), TorrServer, Prowlarr and FlareSolverr behind it. Run it on the machine that will
# host everything (Linux with Docker and git):
#
#   git clone https://github.com/fuatsengul/fTube.git
#   fTube/sync-server/stack/install.sh
#
# Running it again updates the server and keeps the data, keys and settings.
#
#   --dir DIR                   where it lives: compose file, .env (secrets), data  [~/ftube]
#   --url URL                   how the TVs reach it  [http://<this machine's IP>:<port>]
#   --port N                    the web page and the TVs' port  [3100]
#   --also-port N               answer on a second port too, e.g. 3000 for TVs still set to
#                               an older Invidious at this address
#   --peer-port N               TorrServer's BitTorrent port, opened on this machine  [6881]
#   --language CODE             the language asked of YouTube, e.g. tr  [en]
#   --import-prowlarr URL KEY   copy the indexers of another Prowlarr (or FTUBE_IMPORT_PROWLARR_URL
#                               and FTUBE_IMPORT_PROWLARR_KEY in the environment)
#   --import-torrserver URL     copy the cache settings of another TorrServer
#                               (or FTUBE_IMPORT_TORRSERVER_URL)
#   --no-defaults               start without the default indexers
#   --quiet                     don't print the sign-in link (it holds the token)
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
src="$(dirname "$here")"
dir="$HOME/ftube"
url="" port="" also_port="" peer_port="" language="" quiet="" defaults=1
# The import can come by environment too, keeping the key off the command line.
import_prowlarr="${FTUBE_IMPORT_PROWLARR_URL:-}" import_key="${FTUBE_IMPORT_PROWLARR_KEY:-}"
import_torrserver="${FTUBE_IMPORT_TORRSERVER_URL:-}"
# What stack/*/ftube.patch apply to.
invidious_repo="https://github.com/iv-org/invidious.git"
invidious_commit="1ee5530ccedf75aa52080643df472249d0807105"
companion_repo="https://github.com/iv-org/invidious-companion.git"
companion_commit="2476628"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir) dir="$2"; shift 2 ;;
    --url) url="${2%/}"; shift 2 ;;
    --port) port="$2"; shift 2 ;;
    --also-port) also_port="$2"; shift 2 ;;
    --peer-port) peer_port="$2"; shift 2 ;;
    --language) language="$2"; shift 2 ;;
    --import-prowlarr) import_prowlarr="$2"; import_key="$3"; shift 3 ;;
    --import-torrserver) import_torrserver="$2"; shift 2 ;;
    --no-defaults) defaults=""; shift ;;
    --quiet) quiet=1; shift ;;
    -h|--help) sed -n '2,23p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1 (see --help)" >&2; exit 1 ;;
  esac
done

say() { printf '\033[1m%s\033[0m\n' "$*"; }
die() { echo "$*" >&2; exit 1; }
command -v docker >/dev/null || die "Docker isn't installed: https://docs.docker.com/engine/install/"
docker compose version >/dev/null 2>&1 || die "Docker Compose v2 isn't installed (the 'docker compose' plugin)."
command -v curl >/dev/null || die "curl isn't installed."

mkdir -p "$dir"
dir="$(cd "$dir" && pwd)"
cd "$dir"
mkdir -p data torrserver torrserver-cache prowlarr build
cp "$here/docker-compose.yml" .

# region Secrets and settings (.env, written once; never printed)
touch .env && chmod 600 .env
has() { grep -q "^$1=" .env; }
get() { sed -n "s/^$1=//p" .env | tail -1; }
put() { # put NAME VALUE: set or replace
  local tmp; tmp="$(mktemp)"
  grep -v "^$1=" .env > "$tmp" || true
  printf '%s=%s\n' "$1" "$2" >> "$tmp"
  cat "$tmp" > .env && rm -f "$tmp"
}
add() { has "$1" || printf '%s=%s\n' "$1" "$2" >> .env; }
rand() { head -c 96 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | cut -c1-"$1"; }

put FTUBE_SRC "$src"
[[ -n $port ]] && put FTUBE_PORT "$port"
[[ -n $peer_port ]] && put FTUBE_PEER_PORT "$peer_port"
[[ -n $language ]] && put INVIDIOUS_HL "$language"
port="$(get FTUBE_PORT)"; port="${port:-3100}"
if [[ -n $url ]]; then
  put FTUBE_PUBLIC_URL "$url"
elif ! has FTUBE_PUBLIC_URL; then
  # The address the default route leaves from (hostname -I may list Docker's first).
  ip="$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p')"
  [[ -n $ip ]] || ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
  [[ -n $ip ]] || ip="$(ipconfig getifaddr en0 2>/dev/null || true)"
  [[ -n $ip ]] || die "Couldn't tell this machine's address: pass --url http://<address>:$port"
  put FTUBE_PUBLIC_URL "http://$ip:$port"
fi
add FTUBE_SYNC_TOKEN "$(rand 40)"
add POSTGRES_PASSWORD "$(rand 32)"
add INVIDIOUS_HMAC_KEY "$(rand 40)"
add INVIDIOUS_COMPANION_KEY "$(rand 16)" # the companion wants exactly 16 characters
add PROWLARR_API_KEY "$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')"
public="$(get FTUBE_PUBLIC_URL)"

if [[ -n $also_port ]]; then
  cat > docker-compose.override.yml <<EOF
# Written by install.sh --also-port: the ftube server answers here too.
services:
  ftube:
    ports:
      - "$also_port:3100"
EOF
fi
# endregion

# region First start of each service
# The server runs as nobody when installed by root, else as whoever installs it. Prowlarr's
# image sets its own files to 1000 (its PUID).
if [[ $(id -u) == 0 ]]; then
  chown -R 65534:65534 data
else
  add FTUBE_UID "$(id -u)"
  add FTUBE_GID "$(id -g)"
fi
if [[ ! -f prowlarr/config.xml ]]; then
  # Prowlarr behind the ftube server: its key from .env, under /prowlarr (the path the server
  # passes on), no login page of its own (nothing outside can reach it).
  cat > prowlarr/config.xml <<EOF
<Config>
  <BindAddress>*</BindAddress>
  <Port>9696</Port>
  <SslPort>6969</SslPort>
  <EnableSsl>False</EnableSsl>
  <LaunchBrowser>False</LaunchBrowser>
  <ApiKey>$(get PROWLARR_API_KEY)</ApiKey>
  <AuthenticationMethod>External</AuthenticationMethod>
  <AuthenticationRequired>DisabledForLocalAddresses</AuthenticationRequired>
  <Branch>master</Branch>
  <LogLevel>info</LogLevel>
  <UrlBase>/prowlarr</UrlBase>
  <InstanceName>Prowlarr</InstanceName>
  <UpdateMechanism>Docker</UpdateMechanism>
  <AnalyticsEnabled>False</AnalyticsEnabled>
</Config>
EOF
  chown -R 1000:1000 prowlarr 2>/dev/null || true
fi
# endregion

# region Images
# Invidious and its companion are built from source with fTube's patches, once per version
# (the image's label holds the patch's checksum). INVIDIOUS_IMAGE / COMPANION_IMAGE in .env use
# ready-made images instead.
compose() { docker compose "$@"; }
patched() { # patched SERVICE REPO COMMIT DOCKERFILE: build ftube-SERVICE:local unless current
  local svc="$1" sum; sum="$(cksum < "$here/$svc/ftube.patch" | cut -d' ' -f1)"
  [[ $(docker image inspect -f '{{index .Config.Labels "ftube.patch"}}' "ftube-$svc:local" 2>/dev/null) == "$sum" ]] && return
  say "Building $svc from source (several minutes, once)…"
  command -v git >/dev/null || die "git is needed to build $svc."
  rm -rf "build/$svc"
  git clone -q "$2" "build/$svc"
  git -C "build/$svc" -c advice.detachedHead=false checkout -q "$3"
  git -C "build/$svc" apply "$here/$svc/ftube.patch"
  printf '\nLABEL ftube.patch="%s"\n' "$sum" >> "build/$svc/$4" # tells the next run it's current
  compose build "$svc"
}
has INVIDIOUS_IMAGE || patched invidious "$invidious_repo" "$invidious_commit" docker/Dockerfile
has COMPANION_IMAGE || patched companion "$companion_repo" "$companion_commit" Dockerfile
say "Building the ftube server…"
compose build --quiet ftube
say "Starting…"
compose pull --ignore-buildable --quiet 2>/dev/null || true
compose up -d --remove-orphans
# endregion

# region Waiting, then filling a new install
token="$(get FTUBE_SYNC_TOKEN)"
api() { curl -fsS --max-time 120 -H "Authorization: Bearer $token" -H 'Content-Type: application/json' "$@"; }
for _ in $(seq 60); do
  curl -fsS --max-time 2 "http://127.0.0.1:$port/v1/status" >/dev/null 2>&1 && break
  sleep 2
done
curl -fsS --max-time 2 "http://127.0.0.1:$port/v1/status" >/dev/null || die "The server isn't answering: docker compose -f $dir/docker-compose.yml logs ftube"

if [[ ! -f data/.stack-setup ]]; then
  say "Waiting for Prowlarr…"
  for _ in $(seq 90); do
    api "http://127.0.0.1:$port/api/admin/status" 2>/dev/null | grep -q '"id":"prowlarr","name":"Prowlarr","ok":true' && break
    sleep 2
  done
  body="{\"defaults\": $([[ -n $defaults ]] && echo true || echo false)"
  if [[ -n $import_prowlarr || -n $import_torrserver ]]; then
    body+=", \"import\": {\"prowlarrURL\": \"$import_prowlarr\", \"prowlarrKey\": \"$import_key\", \"torrServerURL\": \"$import_torrserver\"}"
  fi
  body+="}"
  say "Adding torrent sites (a few minutes: each is tried, Cloudflare ones through FlareSolverr)…"
  if result="$(api --max-time 1200 -X POST --data "$body" "http://127.0.0.1:$port/api/admin/setup")"; then
    echo "$result" | python3 -c 'import json,sys
r=json.load(sys.stdin)
print("Indexers added:", ", ".join(r["added"]) or "none")
for k,v in r["failed"].items(): print(f"  not added: {k}: {v}")
if r["torrServer"]: print("TorrServer settings copied:", r["torrServer"])' 2>/dev/null || echo "$result"
    touch data/.stack-setup
  else
    echo "Setting up indexers failed; run install.sh again, or add them on the Settings page." >&2
  fi
fi
# endregion

say "fTube is running at $public"
if [[ -z $quiet ]]; then
  echo "Sign in on this browser link (it holds the household token; keep it private):"
  echo "  $public/#token=$token"
fi
echo "TVs: Options → Sync Across TVs → $public and the token (grep FTUBE_SYNC_TOKEN $dir/.env)."
