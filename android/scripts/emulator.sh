#!/usr/bin/env bash
# Starts the Google TV emulator (API 31, 2 GB RAM, 1080p) used before the real TV is available.
# Video decoding in the emulator is software/host-backed: use it for UI and flow, not for
# judging 4K/HDR playback.
set -euo pipefail
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
AVD="${1:-fTube_GoogleTV_API31}"
exec "$SDK/emulator/emulator" -avd "$AVD" -no-boot-anim "${@:2}"
