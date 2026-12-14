#!/usr/bin/env bash
# Make the direct download's disk image: the app and a link to /Applications,
# in a Finder window that says what to do with them (an arrow from one to the
# other, a caption in English), with the app's icon on the volume. release.sh
# signs, notarizes and staples it after.
#
#   scripts/make-dmg.sh <Spora.app> <out.dmg> [<preview dir>]
#
# Finder keeps a window's layout (its size, where the icons sit, the
# background) in the volume's .DS_Store. dmgbuild writes that file itself,
# with no Finder involved, so this runs over SSH as well as in the GUI
# session. It is pinned by hash (scripts/dmg/requirements.txt) and installed
# into a venv in build-dmg/ with the Python macOS ships, the first time and
# whenever the pins change.
#
#   scripts/dmg/layout.json       the window's size and the icons' places
#   scripts/dmg/background.swift  the background around them, 1x and 2x
#   scripts/dmg/settings.py       dmgbuild's settings, from both
#   scripts/dmg/build.py          runs dmgbuild without the background's
#                                 bookmark, which macOS 26's Finder refuses,
#                                 and checks the image it made
#
# Only Finder shows whether the window came out right: the files can all be
# in place and the window still plain white. Open the image on a Mac and
# look before releasing it.
#
# With a preview dir, it also leaves the background there with
# preview@2x.png, the window drawn as Finder shows it.
set -euo pipefail
cd "$(dirname "$0")/.."

die() { echo "error: $*" >&2; exit 1; }
[ $# -eq 2 ] || [ $# -eq 3 ] || { echo "usage: scripts/make-dmg.sh <Spora.app> <out.dmg> [<preview dir>]" >&2; exit 2; }
[ "$(uname)" = Darwin ] || die "run it on a Mac"
APP=${1%/}
DMG=$2
PREVIEW=${3:-}
[ -d "$APP/Contents" ] || die "no app at $APP"
[ "$(basename "$APP")" = Spora.app ] || die "the app must be named Spora.app (the window's layout names it)"
[ -f "$APP/Contents/Resources/AppIcon.icns" ] || die "no AppIcon.icns in $APP"

VENV=build-dmg/venv
REQ=scripts/dmg/requirements.txt
if ! cmp -s "$REQ" "$VENV/requirements.txt"; then
  rm -rf "$VENV"
  /usr/bin/python3 -m venv "$VENV"
  "$VENV/bin/pip" install --quiet --disable-pip-version-check \
    --require-hashes --only-binary :all: --no-deps -r "$REQ" || die "could not install dmgbuild"
  cp "$REQ" "$VENV/requirements.txt"
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
xcrun swift scripts/dmg/background.swift scripts/dmg/layout.json "$WORK" ${PREVIEW:+"$APP"} \
  || die "could not draw the background"
if [ -n "$PREVIEW" ]; then mkdir -p "$PREVIEW" && cp "$WORK"/*.png "$PREVIEW/"; fi

rm -f "$DMG"
"$VENV/bin/python" scripts/dmg/build.py "$APP" scripts/dmg/layout.json "$WORK/background.png" "$DMG" \
  || die "dmgbuild failed"
[ -f "$DMG" ] || die "dmgbuild made no $DMG"
