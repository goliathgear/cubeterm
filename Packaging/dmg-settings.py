from pathlib import Path

app = Path("dist/CubeTerm.app").resolve()
files = [str(app)]
symlinks = {"Applications": "/Applications"}
icon = str(app / "Contents/Resources/CubeTerm.icns")
background = str(Path(defines["art"], "background.tiff").resolve())
format = "ULFO"
filesystem = "APFS"
window_rect = ((180, 150), (680, 410))
icon_locations = {"CubeTerm.app": (176, 203), "Applications": (504, 203)}
icon_size = 124
text_size = 14
default_view = "icon-view"
show_toolbar = False
show_status_bar = False
show_sidebar = False
show_pathbar = False
