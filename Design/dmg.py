# Settings for dmgbuild. The application itself has no dependency on dmgbuild.
import os
format = "UDZO"
files = [defines["app"]]
symlinks = {"Applications": "/Applications"}
icon = os.path.abspath("Resources/Studio.icns")
background = os.path.abspath("build/installer.png")
window_rect = ((160, 160), (660, 414))
icon_locations = {"PDF Studio.app": (172, 214), "Applications": (488, 214)}
icon_size = 100
text_size = 14
show_sidebar = False
show_toolbar = False
show_status_bar = False
