#!/usr/bin/env bash
#
# Build fTube and (re)install it on the Apple TV.
#
# Why this exists: a free Apple developer account signs apps with a provisioning profile that
# expires after 7 days. The app stays installed but stops launching, and the only fix is to
# re-sign and reinstall it from a Mac. This script is that fix, in one step.
#
# Reinstalling over the top is an *upgrade*, not a fresh install: the bundle id stays
# com.futube.app, so profiles, history, saved videos and settings in UserDefaults survive.
# (Deleting the app from the Apple TV first would wipe all of it — don't.)
#
#   ./scripts/deploy.sh              build, install, launch
#   ./scripts/deploy.sh --no-launch  build and install, but don't start it
#   ./scripts/deploy.sh --dry-run    check tooling, team and device; build nothing
#   ./scripts/deploy.sh --provision  also hand it the sync server's address and token from
#                                    ~/.ftube/provision.env (provisionSyncURL, provisionSyncToken),
#                                    and name it after the device. Nothing is printed.
#
# The team id is resolved from $FTUBE_TEAM_ID, then scripts/team.txt, then your keychain.

set -euo pipefail

SCHEME="ftube"
BUNDLE_ID="com.futube.app"
CONFIGURATION="Release"   # an A8 Apple TV needs the optimised build
DERIVED_DATA="build-device"

LAUNCH=1
DRY_RUN=0
PROVISION=0
for arg in "$@"; do
    case "$arg" in
        --no-launch) LAUNCH=0 ;;
        --dry-run)   DRY_RUN=1 ;;
        --provision) PROVISION=1 ;;
        -h|--help)   sed -n '3,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "unknown option: $arg" >&2; exit 2 ;;
    esac
done

# Resolve the repo root from this script's location, following symlinks so the Desktop
# shortcut works.
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
    DIR="$(cd -P "$(dirname "$SOURCE")" && pwd)"
    SOURCE="$(readlink "$SOURCE")"
    [[ "$SOURCE" != /* ]] && SOURCE="$DIR/$SOURCE"
done
ROOT="$(cd -P "$(dirname "$SOURCE")/.." && pwd)"
cd "$ROOT"

bold()  { printf '\033[1m%s\033[0m\n' "$*"; }
step()  { printf '\033[1;34m==>\033[0m \033[1m%s\033[0m\n' "$*"; }
warn()  { printf '\033[1;33m warning:\033[0m %s\n' "$*"; }
fail()  { printf '\033[1;31m error:\033[0m %s\n' "$*" >&2; exit 1; }

bold "fTube deploy"
echo "  $ROOT"
echo

# --- Tooling ---------------------------------------------------------------------------------

command -v xcodebuild >/dev/null 2>&1 || fail "xcodebuild not found. Install Xcode from the App Store."
command -v xcodegen   >/dev/null 2>&1 || fail "xcodegen not found. Install it with: brew install xcodegen"

# --- Team id ---------------------------------------------------------------------------------
# project.yml deliberately ships with DEVELOPMENT_TEAM empty so the repo stays personal-info
# free, so it gets passed on the xcodebuild command line instead. If the account behind the
# signing certificate ever changes (a paid membership lapsing back to a personal team, say),
# the keychain lookup below picks up the new id automatically.

step "Resolving signing team"
TEAM_ID="${FTUBE_TEAM_ID:-}"
if [ -z "$TEAM_ID" ] && [ -f "$ROOT/scripts/team.txt" ]; then
    TEAM_ID="$(tr -d '[:space:]' < "$ROOT/scripts/team.txt")"
fi
if [ -z "$TEAM_ID" ]; then
    # The Team ID is the OU field of the "Apple Development" certificate's subject.
    TEAM_ID="$(security find-identity -v -p codesigning 2>/dev/null \
        | grep -o '"Apple Development: [^"]*"' \
        | head -1 \
        | sed 's/^"//; s/"$//' \
        | while read -r cn; do
              security find-certificate -c "${cn#Apple Development: }" -p 2>/dev/null \
                  | openssl x509 -noout -subject 2>/dev/null \
                  | sed -n 's/.*OU=\([A-Z0-9]*\).*/\1/p'
          done)"
fi
[ -n "$TEAM_ID" ] || fail "No signing team found. Open Xcode > Settings > Accounts, add your
         Apple ID, then either re-run this or put the Team ID in scripts/team.txt."
echo "    team $TEAM_ID"

# --- Device ----------------------------------------------------------------------------------

step "Looking for the Apple TV"
DEVICE_JSON="$(mktemp -t ftube-devices)"
trap 'rm -f "$DEVICE_JSON"' EXIT
xcrun devicectl list devices --json-output "$DEVICE_JSON" >/dev/null 2>&1 \
    || fail "devicectl could not list devices. Is Xcode fully installed?"

# Prefer a paired Apple TV; among those, one that's currently reachable.
DEVICE_INFO="$(python3 -c '
import json, sys

with open(sys.argv[1]) as handle:
    devices = json.load(handle)["result"]["devices"]

# Simulators are listed here too, and report themselves as paired and connected. Without
# the reality check a booted "Apple TV" simulator gets picked over the real device, and the
# build quietly comes out as a simulator binary that cannot be installed.
# (No apostrophes in here: this block is inside a single-quoted shell string.)
tvs = [d for d in devices
       if d.get("hardwareProperties", {}).get("deviceType") == "appleTV"
       and d.get("hardwareProperties", {}).get("reality") == "physical"]
paired = [d for d in tvs if d.get("connectionProperties", {}).get("pairingState") == "paired"]
ready = [d for d in paired
         if d.get("connectionProperties", {}).get("tunnelState") != "unavailable"]

chosen = (ready or paired or [None])[0]
if chosen:
    print(chosen["identifier"], chosen.get("deviceProperties", {}).get("name", "Apple TV"))
' "$DEVICE_JSON" 2>/dev/null)"

read -r DEVICE_ID DEVICE_NAME <<<"$DEVICE_INFO"

[ -n "${DEVICE_ID:-}" ] || fail "No paired physical Apple TV found (simulators don't count).
         Wake the Apple TV, check it's on the same network, and make sure it's still paired
         under Xcode > Window > Devices and Simulators."
echo "    $DEVICE_NAME ($DEVICE_ID)"

if [ "$DRY_RUN" -eq 1 ]; then
    echo
    bold "Dry run OK — tooling, team and device all resolved. Nothing was built."
    exit 0
fi

# --- Build -----------------------------------------------------------------------------------

step "Generating the Xcode project"
xcodegen generate --quiet

step "Building ($CONFIGURATION) — this takes a few minutes"
BUILD_LOG="$(mktemp -t ftube-build)"
if ! xcodebuild \
        -scheme "$SCHEME" \
        -configuration "$CONFIGURATION" \
        -destination "id=$DEVICE_ID" \
        -derivedDataPath "$DERIVED_DATA" \
        DEVELOPMENT_TEAM="$TEAM_ID" \
        -allowProvisioningUpdates \
        build > "$BUILD_LOG" 2>&1; then
    echo
    tail -40 "$BUILD_LOG"
    echo
    fail "Build failed. Full log: $BUILD_LOG

         If it's complaining about signing, your Apple ID session may have expired —
         open Xcode, go to Settings > Accounts, and sign in again."
fi
rm -f "$BUILD_LOG"

APP_PATH="$ROOT/$DERIVED_DATA/Build/Products/$CONFIGURATION-appletvos/$SCHEME.app"
[ -d "$APP_PATH" ] || fail "Build reported success but $SCHEME.app isn't where expected:
         $APP_PATH

         That usually means the build resolved to a different platform than the device —
         check which device was chosen above."

# --- Install ---------------------------------------------------------------------------------

step "Installing to $DEVICE_NAME"
xcrun devicectl device install app --device "$DEVICE_ID" "$APP_PATH" >/dev/null \
    || fail "Install failed. Make sure the Apple TV is awake and on the network."

# Launch arguments land in UserDefaults' argument domain, where AppSettings picks up the
# provision* keys once and stores them. Values stay out of the output.
LAUNCH_ARGS=()
if [ "$PROVISION" -eq 1 ]; then
    ENV_FILE="${FTUBE_PROVISION:-$HOME/.ftube/provision.env}"
    [ -r "$ENV_FILE" ] || fail "No $ENV_FILE to provision from."
    while IFS='=' read -r key value; do
        case "$key" in
            provisionSyncURL|provisionSyncToken) [ -n "$value" ] && LAUNCH_ARGS+=("-$key" "$value") ;;
        esac
    done < "$ENV_FILE"
    [ ${#LAUNCH_ARGS[@]} -gt 0 ] || fail "No provisionSyncURL/provisionSyncToken in $ENV_FILE."
    LAUNCH_ARGS+=(-provisionTVName "$DEVICE_NAME")
    LAUNCH=1
fi

if [ "$LAUNCH" -eq 1 ]; then
    step "Launching${LAUNCH_ARGS:+ with the sync settings}"
    # Not fatal: the install is what matters, and launching can fail if the TV is asleep.
    # "--" keeps devicectl from reading the app's -provision… arguments as its own options.
    xcrun devicectl device process launch --device "$DEVICE_ID" --terminate-existing -- "$BUNDLE_ID" \
        ${LAUNCH_ARGS[@]+"${LAUNCH_ARGS[@]}"} >/dev/null 2>&1 \
        || warn "Couldn't launch it remotely — just open fTube on the Apple TV."
fi

echo
bold "Done. fTube is reinstalled and your data is intact."
echo "  Signed today; this build stops launching around $(date -v+7d '+%a %e %b')."
echo "  When it does, run this again."
