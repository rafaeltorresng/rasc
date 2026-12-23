"""Writes background.tiff (1x and 2x) and DS_Store from a 2x screenshot. Called by make-window.sh."""
import os
import subprocess
import sys

from ds_store import DSStore
from mac_alias import Alias
from PIL import Image

shot, here, work = sys.argv[1:]
WINDOW = (660, 440)  # the content; the picture is taller so no title bar height leaves a gap
TITLE_BAR = 28

tiff = os.path.join(here, "background.tiff")
large = Image.open(shot).convert("RGB")
small = large.resize((large.width // 2, large.height // 2), Image.LANCZOS)
# JPEG inside TIFF, written here: tiffutil would turn it into LZW, about 4 MB more in a 7 MB download.
large.encoderinfo = {"compression": "jpeg", "quality": 80, "dpi": (144, 144)}
small.save(tiff, save_all=True, append_images=[large], compression="jpeg", quality=80, dpi=(72, 72))

# The alias has to be taken from a volume named like the real one.
volume = os.path.join(work, "volume")
image = os.path.join(work, "alias.dmg")
os.makedirs(os.path.join(volume, ".background"))
subprocess.run(["cp", tiff, os.path.join(volume, ".background/background.tiff")], check=True)
subprocess.run(["hdiutil", "create", "-quiet", "-volname", "Rasc", "-srcfolder", volume, image], check=True)
mount = os.path.join(work, "mount")
subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", mount, image], check=True)
try:
    alias = Alias.for_file(os.path.join(mount, ".background/background.tiff"))
finally:
    subprocess.run(["hdiutil", "detach", "-quiet", mount], check=True)
alias.volume.posix_path = b"/Volumes/Rasc"
alias.target.posix_path = b"/.background/background.tiff"

store = os.path.join(here, "DS_Store")
if os.path.exists(store):
    os.remove(store)
with DSStore.open(store, "w+") as d:
    d["."]["bwsp"] = {
        "ShowStatusBar": False,
        "ShowToolbar": False,
        "ShowTabView": False,
        "ShowPathbar": False,
        "ShowSidebar": False,
        "ContainerShowSidebar": False,
        "PreviewPaneVisibility": False,
        "SidebarWidth": 0,
        "WindowBounds": "{{360, 260}, {%d, %d}}" % (WINDOW[0], WINDOW[1] + TITLE_BAR),
    }
    d["."]["vSrn"] = ("long", 1)
    d["."]["icvl"] = ("type", b"icnv")
    d["."]["icvp"] = {
        "viewOptionsVersion": 1,
        "backgroundType": 2,
        "backgroundImageAlias": alias.to_bytes(),
        "backgroundColorRed": 1.0,
        "backgroundColorGreen": 1.0,
        "backgroundColorBlue": 1.0,
        "arrangeBy": "none",
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "gridSpacing": 100.0,
        "iconSize": 128.0,
        "textSize": 13.0,
        "labelOnBottom": True,
        "showIconPreview": False,
        "showItemInfo": False,
    }
    d["Rasc.app"]["Iloc"] = (165, 198)
    d["Applications"]["Iloc"] = (495, 198)
    # For people who show hidden files: out of the way, below the window.
    d[".background"]["Iloc"] = (165, 700)
    d[".VolumeIcon.icns"]["Iloc"] = (495, 700)
