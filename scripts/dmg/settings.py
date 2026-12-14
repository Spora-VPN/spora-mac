# dmgbuild's settings for the direct download's disk image: run by
# scripts/dmg/build.py, which defines app (the app to put in it), layout
# (layout.json) and background (background.png, its @2x beside it).
import json
import os.path

app = defines["app"]
app_name = os.path.basename(app)
layout = json.load(open(defines["layout"]))

# lzma: the smallest of hdiutil's formats, read by macOS 10.15 and later.
format = "ULMO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
# The app's icon on the mounted volume, in Finder's sidebar and on the desktop.
icon = os.path.join(app, "Contents", "Resources", "AppIcon.icns")

background = defines["background"]
# Finder's window bounds take the title bar in (layout.json).
width, height = layout["window"]
window_rect = ((200, 160), (width, height + layout["title_bar"]))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
arrange_by = None
icon_size = layout["icon_size"]
text_size = layout["text_size"]
icon_locations = {
    app_name: tuple(layout["app"]),
    "Applications": tuple(layout["applications"]),
}
