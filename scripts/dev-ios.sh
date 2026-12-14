#!/usr/bin/env bash
# Spora iPhone feedback harness: the simulator's counterpart to dev.sh.
# Subcommands: build [xcodebuild args…] · run [locale] · quit · shot [name] ·
# state <cmd> [k=v…] · log · link <url>
#
# Builds the SporaIOS scheme for the simulator (ad-hoc signed, no team) into
# build-ios/, and drives one simulator (SPORA_SIM, default "iPhone 17";
# created if there is none booted by that name). The Rust library comes from
# ../spora/build-ffi-apple.sh --ios (rust-out/lib-ios-sim).
#
# States are driven through the DEBUG-only spora-debug:// scheme, with dev.sh's
# vocabulary and the iPhone's extras (iOS/Sources/DebugController.swift:
# share-ready, live, dim, resumed, sheet name=vpn). Screenshots are the
# simulator's, into artifacts/ios/.
#
# The simulator runs no packet tunnel: connecting is tried on a device. A
# debug build never contacts production: without SPORA_API it uses an address
# that answers nothing; `run` passes SPORA_API on when it is set.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PROJECT="Spora.xcodeproj"
SCHEME="SporaIOS"
CONFIG="Debug"
DERIVED="build-ios"
APP="$DERIVED/Build/Products/$CONFIG-iphonesimulator/Spora.app"
BUNDLE_ID="to.spora.apple"
SIM="${SPORA_SIM:-iPhone 17}"
ARTIFACTS="$ROOT/artifacts/ios"

device() {
  local id
  id="$(xcrun simctl list devices available | grep -F "$SIM (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')"
  if [ -z "$id" ]; then id="$(xcrun simctl create "$SIM" "$SIM")"; fi
  echo "$id"
}

boot() {
  local id="$1"
  xcrun simctl bootstatus "$id" -b >/dev/null 2>&1 || xcrun simctl boot "$id" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$id" >/dev/null
}

# The simulator asks before it opens a URL in an app, so a state is not sent
# as one: the app reads it from this file when the notification arrives
# (DebugController.listen).
CMD_FILE="$ROOT/$DERIVED/debug-cmd"
send() {
  printf '%s\n' "$1" > "$CMD_FILE"
  xcrun simctl spawn "$(device)" notifyutil -p to.spora.debug.cmd
}

cmd_build() {
  command -v xcodegen >/dev/null && xcodegen generate >/dev/null
  xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" \
    -derivedDataPath "$DERIVED" -sdk iphonesimulator \
    -destination "generic/platform=iOS Simulator" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
    build "$@" | tail -1
}

# A phone: a signed Debug build (DEVELOPMENT_TEAM in the environment, never
# in the repo), installed and started on SPORA_DEVICE (devicectl's
# identifier; the one connected phone when unset). Run it in the Mac's GUI
# session: signing needs the login keychain.
DEVICE_DERIVED="build-ios-device"
DEVICE_APP="$ROOT/$DEVICE_DERIVED/Build/Products/$CONFIG-iphoneos/Spora.app"
phone() {
  [ -n "${SPORA_DEVICE:-}" ] && { echo "$SPORA_DEVICE"; return; }
  xcrun devicectl list devices 2>/dev/null | awk '/available|connected/ && !/simulated/ {for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F-]{20,}$/) {print $i; exit}}'
}
cmd_device_build() {
  : "${DEVELOPMENT_TEAM:?set DEVELOPMENT_TEAM to the team ID}"
  command -v xcodegen >/dev/null && xcodegen generate >/dev/null
  xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" \
    -derivedDataPath "$DEVICE_DERIVED" -destination "generic/platform=iOS" \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_STYLE=Automatic \
    build "$@" | tail -1
}
cmd_device_run() {
  local id; id="$(phone)"; [ -n "$id" ] || { echo "no phone connected" >&2; exit 1; }
  [ -d "$DEVICE_APP" ] || cmd_device_build
  xcrun devicectl device install app --device "$id" "$DEVICE_APP" | tail -1
  xcrun devicectl device process launch --device "$id" --terminate-existing \
    --environment-variables "{\"SPORA_API\": \"${SPORA_API:-http://127.0.0.1:9}\"}" "$BUNDLE_ID" | tail -1
}

cmd_run() {
  local locale="${1:-en}" id
  [ -d "$APP" ] || cmd_build
  id="$(device)"
  boot "$id"
  xcrun simctl terminate "$id" "$BUNDLE_ID" >/dev/null 2>&1 || true
  xcrun simctl install "$id" "$APP"
  SIMCTL_CHILD_SPORA_DEBUG_CMD="$CMD_FILE" SIMCTL_CHILD_SPORA_API="${SPORA_API:-http://127.0.0.1:9}" \
    xcrun simctl launch "$id" "$BUNDLE_ID" -AppleLanguages "($locale)" -AppleLocale "$locale" >/dev/null
  echo "running on $SIM ($id), locale $locale"
}

# The simulator's text size (Dynamic Type): large is the default; up to
# accessibility-medium is what the app follows.
cmd_text_size() { xcrun simctl ui "$(device)" content_size "${1:-large}"; }

cmd_quit() { xcrun simctl terminate "$(device)" "$BUNDLE_ID" >/dev/null 2>&1 || true; }

cmd_shot() {
  local name="${1:-shot}"
  mkdir -p "$ARTIFACTS"
  sleep 0.8 # layout and transitions settle
  xcrun simctl io "$(device)" screenshot --type=png "$ARTIFACTS/$name.png" >/dev/null 2>&1
  echo "$ARTIFACTS/$name.png"
}

cmd_state() {
  local cmd="${1:?state <cmd> [k=v…]}"; shift
  local query="" kv
  for kv in "$@"; do query="${query:+$query&}$kv"; done
  send "$cmd${query:+?$query}"
}

cmd_log() {
  xcrun simctl spawn "$(device)" log stream --level debug --predicate 'subsystem == "to.spora"'
}

cmd_link() { xcrun simctl openurl "$(device)" "${1:?link <url>}"; }

case "${1:-}" in
  build) shift; cmd_build "$@" ;;
  run) shift; cmd_run "$@" ;;
  device-build) shift; cmd_device_build "$@" ;;
  device-run) shift; cmd_device_run "$@" ;;
  quit) cmd_quit ;;
  text-size) shift; cmd_text_size "$@" ;;
  shot) shift; cmd_shot "$@" ;;
  state) shift; cmd_state "$@" ;;
  log) cmd_log ;;
  link) shift; cmd_link "$@" ;;
  *) sed -n '2,19p' "$0"; exit 2 ;;
esac
