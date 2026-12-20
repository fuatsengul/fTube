#!/usr/bin/env bash
# Sends your servers and API keys to an fTube install, so a fresh TV or emulator is ready to use.
#
#   scripts/provision.sh               the TV in scripts/tv.txt (or $FTUBE_TV)
#   scripts/provision.sh --emulator    the running emulator
#   scripts/provision.sh <ip>          another TV
#
# Values come from ~/.ftube/provision.env (outside the repo, mode 600), one per line, e.g.
#   provisionServerURL=http://192.168.1.50:3000
#   provisionTorrServerURL=192.168.1.50:8090
#   provisionProwlarrURL=192.168.1.50:9696
#   provisionProwlarrKey=…
# Other keys: provisionOpenSubtitlesKey/User/Password, provisionTMDbKey, provisionMDBListKey. Nothing is printed.
set -euo pipefail
cd "$(dirname "$0")/.."
ADB="${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}"
ENV_FILE="${FTUBE_PROVISION:-$HOME/.ftube/provision.env}"
[[ -r $ENV_FILE ]] || { echo "No $ENV_FILE — see the comment at the top of this script." >&2; exit 1; }

serial=""
case "${1:-}" in
  -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
  --emulator) serial="$("$ADB" devices | awk '/^emulator-/{print $1; exit}')"
              [[ -n $serial ]] || { echo "No emulator running." >&2; exit 1; } ;;
  *) tv="${1:-${FTUBE_TV:-$(cat scripts/tv.txt 2>/dev/null || true)}}"
     [[ -n $tv ]] || { echo "Set the TV's IP in scripts/tv.txt or pass it." >&2; exit 1; }
     [[ $tv == *:* ]] || tv="$tv:5555"
     "$ADB" connect "$tv" >/dev/null || true
     serial=$tv ;;
esac

# adb shell joins its arguments into one remote command line, so quote each value for sh.
quote() { printf "'%s'" "${1//\'/\'\\\'\'}"; }
cmd="am start -n com.futube.app/.MainActivity"
names=()
while IFS='=' read -r key value; do
  [[ $key =~ ^provision[A-Za-z]+$ && -n $value ]] || continue
  cmd+=" --es $key $(quote "$value")"
  names+=("$key")
done < "$ENV_FILE"
[[ ${#names[@]} -gt 0 ]] || { echo "Nothing to send in $ENV_FILE." >&2; exit 1; }

out="$("$ADB" -s "$serial" shell "$cmd" 2>&1 | tr -d '\r')"
if grep -q "Error" <<<"$out"; then echo "Failed: $out" >&2; exit 1; fi
echo "Sent ${names[*]} to $serial."
