#!/usr/bin/env bash
# Records what the TV is: Android version, SoC, RAM, UI resolution, display modes, HDR and video
# decoders. Run once when the TV arrives (and after firmware updates); the report decides
# minSdk, the default codec and quality cap, and how much UI headroom there is.
#
#   scripts/probe.sh [serial]     default: the TV from $FTUBE_TV / scripts/tv.txt
# Writes probe/<model>-<date>.txt
set -euo pipefail
cd "$(dirname "$0")/.."
ADB="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb"

serial="${1:-${FTUBE_TV:-$(cat scripts/tv.txt 2>/dev/null || true)}}"
[[ -n $serial ]] || { echo "Usage: scripts/probe.sh <tv-ip|serial>" >&2; exit 1; }
[[ $serial == *:* || $serial == emulator-* ]] || serial="$serial:5555"
[[ $serial == emulator-* ]] || "$ADB" connect "$serial" >/dev/null || true
sh() { "$ADB" -s "$serial" shell "$@" 2>/dev/null | tr -d '\r'; }

model="$(sh getprop ro.product.model | tr ' /' '__')"
mkdir -p probe
out="probe/${model:-device}-$(date +%Y%m%d).txt"
{
  echo "# fTube device probe - $(date)"
  echo; echo "## Identity"
  for p in ro.product.manufacturer ro.product.model ro.product.device ro.build.version.release \
           ro.build.version.sdk ro.build.version.security_patch ro.build.fingerprint \
           ro.soc.manufacturer ro.soc.model ro.board.platform ro.hardware ro.product.cpu.abi; do
    printf '%-34s %s\n' "$p" "$(sh getprop "$p")"
  done
  echo; echo "## Memory / storage"
  sh cat /proc/meminfo | grep -E '^(MemTotal|MemAvailable|SwapTotal)'
  sh df -h /data | tail -1
  echo; echo "## CPU"
  sh cat /proc/cpuinfo | grep -E '^(processor|Hardware|CPU part|CPU implementer)' | sort | uniq -c
  echo; echo "## UI (what Compose lays out against)"
  sh wm size; sh wm density
  echo; echo "## Display modes / HDR"
  sh dumpsys display | grep -o -E 'supportedModes \[[^]]*\]|mActiveModeId=[0-9]+|supportedHdrTypes=\[[^]]*\]|HdrCapabilities\{[^}]*\}|allmSupported=[a-z]+|gameContentTypeSupported=[a-z]+' | sort -u | head -20
  echo; echo "## Video decoders (codec XMLs)"
  for f in $(sh 'ls /vendor/etc/media_codecs*.xml /odm/etc/media_codecs*.xml /apex/com.android.media.swcodec/etc/media_codecs*.xml 2>/dev/null'); do
    sh cat "$f" | grep -o -E '<MediaCodec name="[^"]*decoder[^"]*"( type="[^"]*")?' | sed "s|^|$f: |"
  done | grep -i -E 'av1|av01|vp9|hevc|avc|dolby|dvhe|dav1d|gav1' || true
  echo; echo "## Feature flags"
  sh pm list features | grep -i -E 'leanback|tunneled|hdmi|live_tv|picture_in_picture|freeform' || true
  echo; echo "## Google TV launcher"
  sh dumpsys package com.google.android.apps.tv.launcherx | grep -m1 versionName || true
  echo; echo "## fTube MediaCodec view (needs fTube installed)"
  if sh pm path com.futube.app | grep -q package; then
    "$ADB" -s "$serial" logcat -c
    sh am start -W -n com.futube.app/com.futube.app.MainActivity >/dev/null
    sleep 3
    "$ADB" -s "$serial" logcat -d -s fTubeCaps:I | tr -d '\r' | sed -n 's/.*fTubeCaps: //p'
  else
    echo "(not installed - run scripts/deploy.sh first, then probe again)"
  fi
} | tee "$out"
echo; echo "Saved $out"
