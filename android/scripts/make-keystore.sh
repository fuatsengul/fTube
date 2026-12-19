#!/usr/bin/env bash
# Creates the release signing key for the Android build, once, in ~/.ftube (outside the repo).
#
# BACK THIS FOLDER UP. Android only installs an update over an existing app if it is signed with
# the same key; with a new key the only way forward is uninstall + reinstall, which wipes every
# profile, history and setting on the TV.
set -euo pipefail
DIR="$HOME/.ftube"
STORE="$DIR/ftube-release.jks"
PROPS="$DIR/keystore.properties"
if [[ -f "$STORE" ]]; then echo "Keystore already exists: $STORE"; exit 0; fi

JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}"
mkdir -p "$DIR" && chmod 700 "$DIR"
PASS="$(openssl rand -hex 24)"
"$JAVA_HOME/bin/keytool" -genkeypair -keystore "$STORE" -storetype PKCS12 \
  -alias ftube -keyalg RSA -keysize 4096 -validity 36500 \
  -storepass "$PASS" -keypass "$PASS" -dname "CN=fTube" >/dev/null
cat >"$PROPS" <<PROPS
storeFile=$STORE
storePassword=$PASS
keyAlias=ftube
keyPassword=$PASS
PROPS
chmod 600 "$STORE" "$PROPS"
echo "Created $STORE"
echo "Back up $DIR (both files) somewhere safe, e.g. a password manager or encrypted drive."
