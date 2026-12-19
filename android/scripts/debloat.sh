#!/usr/bin/env bash
# Turns off the ad, tracking and demo apps that TCL and Google ship on Google TV.
#
#   scripts/debloat.sh            disable them on the TV in scripts/tv.txt (or $FTUBE_TV)
#   scripts/debloat.sh --undo     turn them all back on
#   scripts/debloat.sh <ip>       another TV
#
# Nothing is uninstalled. `pm disable-user` only hides an app for this user, so --undo (or a
# factory reset) restores everything. Packages a TV doesn't have are skipped.
#
# The big ad banner on the Google TV home screen comes from the launcher itself:
# scripts/replace-launcher.sh swaps it for an ad-free one.
set -euo pipefail
cd "$(dirname "$0")/.."
ADB="${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}"

undo=0
target=""
for arg in "$@"; do
  case $arg in
    --undo) undo=1 ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) target=$arg ;;
  esac
done
tv="${target:-${FTUBE_TV:-$(cat scripts/tv.txt 2>/dev/null || true)}}"
[[ -n $tv ]] || { echo "Set the TV's IP in scripts/tv.txt or pass it." >&2; exit 1; }
[[ $tv == *:* ]] || tv="$tv:5555"
"$ADB" connect "$tv" >/dev/null || true

# package — why it goes
packages=(
  "tv.samba.ssm.ui                     Samba TV: watches what's on screen (ACR) to sell ads"
  "com.tcl.waterfall.overseas          TCL Channel: ad-supported channels and home-screen promos"
  "com.tcl.channelplus                 TCL Live TV: ad-supported internet channels (antenna and HDMI are com.tcl.tvinput)"
  "com.tcl.messagebox                  TCL push messages and promotions"
  "com.tcl.logkit                      TCL usage/log collection"
  "com.tcl.esticker                    shop-floor demo sticker"
  "com.tcl.smartalexa                  Alexa built-in"
  "com.tcl.gamebar                     game bar overlay"
  "com.tcl.magiconnectfree             TCL phone-connect app"
  "com.tcl.ocean.instructions          e-manual"
  "com.tcl.repairguide                 repair guide"
  "com.google.android.apps.tv.dreamx   Ambient mode screensaver (shows Google TV promotions)"
  "com.google.android.videos           Google TV movie store"
  "com.google.android.play.games       Play Games"
  "com.google.android.feedback         Google feedback reporter"
  "com.tcl.miracast                    Miracast screen mirroring (the household casts with AirPlay)"
  "tv.mopa.ginga                       Ginga interactive TV, a Brazilian broadcast standard"
)
# Kept on purpose: AirPlay and HomeKit (com.tcl.airplay2, com.mediatek.AirplayAPK,
# com.mediatek.airplaydaemon and the mDNS offload apps), which the household uses, and Art mode
# (com.tcl.exhibit, "T-Exhibition"; the remote's Art button), which needs com.tcl.ttvs (TCSCore)
# for its gallery.

installed="$("$ADB" -s "$tv" shell pm list packages | tr -d '\r' | sed 's/^package://')"
for entry in "${packages[@]}"; do
  pkg="${entry%% *}"
  why="$(sed -E 's/^[^ ]+ +//' <<<"$entry")"
  if ! grep -qx "$pkg" <<<"$installed"; then
    printf '  %-38s not on this TV\n' "$pkg"
    continue
  fi
  if [[ $undo == 1 ]]; then
    out="$("$ADB" -s "$tv" shell pm enable --user 0 "$pkg" 2>&1 | tr -d '\r')"
  else
    out="$("$ADB" -s "$tv" shell pm disable-user --user 0 "$pkg" 2>&1 | tr -d '\r')"
  fi
  if grep -qiE "new state: (disabled|enabled)" <<<"$out"; then
    printf '  %-38s %s  (%s)\n' "$pkg" "$([[ $undo == 1 ]] && echo enabled || echo disabled)" "$why"
  else
    printf '  %-38s FAILED: %s\n' "$pkg" "$out"
  fi
done
