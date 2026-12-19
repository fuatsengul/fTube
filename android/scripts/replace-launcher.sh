#!/usr/bin/env bash
# Swaps Google TV's home screen (recommendations, sponsored banners, the full-screen ads that
# remain even in Apps only mode) for an ad-free launcher that is already installed.
#
#   scripts/replace-launcher.sh [package] [ip]   default package: com.tvlauncher (TV Launcher)
#   scripts/replace-launcher.sh --undo [ip]      bring Google's home screen back
#
# Install the replacement first. TV Launcher needs no Google sign-in: it's on F-Droid
# (https://f-droid.org/packages/com.tvlauncher/), built and signed by F-Droid, so
# `adb install -r com.tvlauncher_<version>.apk` puts it on the TV. Projectivy
# (com.spocky.projengmenu) needs the Play Store, so a TV signed in to Google.
#
# Nothing is uninstalled: Google's launcher
# and the setup app are only disabled for this user. The setup app has to go too, or it takes
# over the Home button with its recovery screen once the launcher is off.
#
# Disabling the setup app also drops the Wi-Fi network it saved during first setup, so the TV
# goes offline (and adb with it). Re-enter the Wi-Fi password in Settings → Network; from then
# on Settings owns the network. Seen on the TCL at .35, 2026-12-19.
set -euo pipefail
cd "$(dirname "$0")/.."
ADB="${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}"

GOOGLE_HOME=com.google.android.apps.tv.launcherx
SETUP=com.google.android.tungsten.setupwraith

undo=0
pkg=com.tvlauncher
target=""
for arg in "$@"; do
  case $arg in
    --undo) undo=1 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *.*.*.*) [[ $arg =~ ^[0-9.:]+$ ]] && target=$arg || pkg=$arg ;;
    *) pkg=$arg ;;
  esac
done
tv="${target:-${FTUBE_TV:-$(cat scripts/tv.txt 2>/dev/null || true)}}"
[[ -n $tv ]] || { echo "Set the TV's IP in scripts/tv.txt or pass it." >&2; exit 1; }
[[ $tv == *:* ]] || tv="$tv:5555"
"$ADB" connect "$tv" >/dev/null || true
sh() { "$ADB" -s "$tv" shell "$@" | tr -d '\r'; }

if [[ $undo == 1 ]]; then
  sh pm enable --user 0 "$SETUP"
  sh pm enable --user 0 "$GOOGLE_HOME"
  sh cmd package set-home-activity "$GOOGLE_HOME/.home.HomeActivity" || true
  sh input keyevent KEYCODE_HOME
  echo "Google TV home screen restored."
  exit 0
fi

# The replacement's HOME activity, as the package manager reports it.
home="$(sh cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME \
  | grep -E "^ *$pkg/" | head -1 | tr -d ' ')"
[[ -n $home ]] || { echo "$pkg isn't installed, or has no home screen. Install it first (see the top of this script)." >&2; exit 1; }

sh cmd package set-home-activity "$home"
sh pm disable-user --user 0 "$GOOGLE_HOME"
sh pm disable-user --user 0 "$SETUP"
sh input keyevent KEYCODE_HOME
echo "Home is now $home. Undo with: scripts/replace-launcher.sh --undo"
echo "If the TV dropped off Wi-Fi, re-enter the password in Settings → Network (see the top of this script)."
