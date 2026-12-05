# dmgbuild settings for the Bubblegum disk image (BUB-32). Used by scripts/make-dmg.sh:
#   dmgbuild -s scripts/dmg_settings.py -D app=build/Bubblegum.app "Bubblegum <version>" out.dmg
# Window: 660×400, icons 128 px, app at (170, 180), Applications at (490, 180) — the
# "DMG background 660×400 · Graphite" design, from Resources/dmg/background.tiff. If that file
# is missing the window falls back to the default white instead of failing the build.
import os.path

app = defines.get("app", "build/Bubblegum.app")  # noqa: F821 (injected by dmgbuild)
app_name = os.path.basename(app)

format = "UDZO"
compression_level = 9
filesystem = "HFS+"

files = [app]
symlinks = {"Applications": "/Applications"}

# Volume icon = the app icon.
icon = os.path.join(app, "Contents", "Resources", "AppIcon.icns")

# background.tiff = background.png (660×400) + background@2x.png (1320×800), combined with
#   tiffutil -cathidpicheck background.png background@2x.png -out background.tiff
_background = "Resources/dmg/background.tiff"
if os.path.exists(_background):
    background = _background

window_rect = ((200, 120), (660, 400))
default_view = "icon-view"
show_toolbar = False
show_sidebar = False
show_status_bar = False
show_tab_view = False
show_pathbar = False
show_icon_preview = False

icon_size = 128
text_size = 13
arrange_by = None
icon_locations = {
    app_name: (170, 180),
    "Applications": (490, 180),
}
