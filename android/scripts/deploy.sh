#!/usr/bin/env bash
# Builds fTube for Android TV and installs it over the network, then launches it.
#
#   scripts/deploy.sh               release build -> the TV
#   scripts/deploy.sh --debug       debug build (installs alongside as com.futube.app.debug)
#   scripts/deploy.sh --emulator    -> the running Android emulator instead of the TV
#   scripts/deploy.sh --no-build    reinstall the last build
#
# The TV's address comes from $FTUBE_TV, else scripts/tv.txt (gitignored), e.g. "192.168.1.50".
# First connection: the TV shows an "Allow USB debugging?" prompt - tick "Always allow".
#
# Unlike the tvOS app there is no 7-day expiry: a sideloaded APK keeps working until replaced.
# Installing over the top keeps all data. Never uninstall to "fix" an install error - that
# wipes profiles and history; a signature error means the wrong keystore was used.
set -euo pipefail
cd "$(dirname "$0")/.."

SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$SDK/platform-tools/adb"
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}"

variant=release target=tv build=1
for arg in "$@"; do
  case "$arg" in
    --debug) variant=debug ;;
    --emulator) target=emulator ;;
    --no-build) build=0 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

if [[ $target == emulator ]]; then
  serial="$("$ADB" devices | awk '/^emulator-[0-9]+\tdevice/{print $1; exit}')"
  [[ -n $serial ]] || { echo "No running emulator. Start one with scripts/emulator.sh" >&2; exit 1; }
else
  tv="${FTUBE_TV:-$(cat scripts/tv.txt 2>/dev/null || true)}"
  [[ -n $tv ]] || { echo "Set the TV's IP: echo 192.168.1.50 > scripts/tv.txt (or export FTUBE_TV)" >&2; exit 1; }
  [[ $tv == *:* ]] || tv="$tv:5555"
  "$ADB" connect "$tv" >/dev/null || true
  state="$("$ADB" -s "$tv" get-state 2>/dev/null || true)"
  if [[ $state != device ]]; then
    echo "TV at $tv is not ready ($state)." >&2
    echo "On the TV: Settings > System > Developer options > USB debugging ON, then accept the prompt." >&2
    exit 1
  fi
  serial="$tv"
fi

Variant="$(tr '[:lower:]' '[:upper:]' <<<"${variant:0:1}")${variant:1}"
if [[ $build == 1 ]]; then ./gradlew ":app:assemble$Variant" --console=plain -q; fi
apk="app/build/outputs/apk/$variant/app-$variant.apk"
[[ -f $apk ]] || { echo "No APK at $apk" >&2; exit 1; }

pkg=com.futube.app; [[ $variant == debug ]] && pkg=com.futube.app.debug
echo "Installing $apk on ${serial}..."
if ! out="$("$ADB" -s "$serial" install -r "$apk" 2>&1)"; then
  echo "$out" >&2
  if grep -q UPDATE_INCOMPATIBLE <<<"$out"; then
    echo "The installed app was signed with a different key. Do NOT uninstall (that wipes data);" >&2
    echo "restore the original ~/.ftube keystore and deploy again." >&2
  fi
  exit 1
fi
"$ADB" -s "$serial" shell am start -n "$pkg/com.futube.app.MainActivity" >/dev/null
echo "Launched $pkg on $serial."
