# Runs dmgbuild for scripts/make-dmg.sh, then checks the image it made.
#
#   build.py <Spora.app> <layout.json> <background.png> <out.dmg>
#
# Finder finds a window's background through one of two entries in the
# volume's .DS_Store: an alias in the icon view's settings (icvp's
# backgroundImageAlias), which every macOS reads, and a bookmark (pBBk),
# which newer ones read first. Finder on macOS 26 draws nothing from the
# bookmark dmgbuild makes without Finder (mac_alias's Bookmark.for_file),
# and while there is one it ignores the alias too: the window came up plain
# white, without the arrow and the caption (0.2.3). A bookmark Finder wrote
# itself works only beside another entry of its own (pBB0). So dmgbuild runs
# here without its bookmark, and the image is checked for the alias and
# against a bookmark: should a later dmgbuild write one some other way, the
# build fails instead of the window.
import os
import subprocess
import sys
import tempfile

import dmgbuild.core
from ds_store import DSStore
from mac_alias import Alias

VOLUME = "Spora"
SETTINGS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "settings.py")


class NoBookmark:
    @staticmethod
    def for_file(path):
        return None


def build(app, layout, background, dmg):
    dmgbuild.core.Bookmark = NoBookmark
    dmgbuild.core.build_dmg(
        dmg,
        VOLUME,
        SETTINGS,
        defines={"app": app, "layout": layout, "background": background},
    )


def check(dmg):
    mount = tempfile.mkdtemp()
    subprocess.run(
        ["hdiutil", "attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount, dmg],
        check=True,
        stdout=subprocess.DEVNULL,
    )
    try:
        with DSStore.open(os.path.join(mount, ".DS_Store"), "r") as d:
            codes = {e.code for e in d if e.filename == "."}
            icvp = d["."]["icvp"]
        background = os.path.isfile(os.path.join(mount, ".background.tiff"))
    finally:
        subprocess.run(["hdiutil", "detach", mount], check=True, stdout=subprocess.DEVNULL)
        os.rmdir(mount)
    if b"pBBk" in codes:
        sys.exit("the image's .DS_Store has a background bookmark (pBBk): Finder on macOS 26 would show no background")
    if icvp.get("backgroundType") != 2 or "backgroundImageAlias" not in icvp:
        sys.exit("the image's .DS_Store names no background picture")
    target = Alias.from_bytes(icvp["backgroundImageAlias"]).target.filename
    if target != ".background.tiff" or not background:
        sys.exit("the background's alias names %r, the image has %s .background.tiff"
                 % (target, "a" if background else "no"))


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit("usage: build.py <Spora.app> <layout.json> <background.png> <out.dmg>")
    build(*sys.argv[1:])
    check(sys.argv[4])
