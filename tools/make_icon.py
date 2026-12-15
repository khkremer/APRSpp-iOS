# Builds App/Assets.xcassets/AppIcon.appiconset/AppIcon.png from APRS++'s Android adaptive icon:
# python3 tools/make_icon.py ../upstream/aprsplus-1.0.6/app/src/main/res/mipmap-xxxhdpi/ic_launcher_foreground.png App/Assets.xcassets/AppIcon.appiconset/AppIcon.png
import sys
from PIL import Image
fg_path, out = sys.argv[1], sys.argv[2]
S = 1024
fg = Image.open(fg_path).convert("RGBA")
n = fg.width  # 108 dp canvas
# Android shows the middle 72 dp of the 108 dp adaptive icon; iOS shows the whole square.
c = round(n * 18 / 108)
fg = fg.crop((c, c, n - c, n - c)).resize((S, S), Image.LANCZOS)
# Background: the linear gradient #0F766E -> #134E4A, top-left to bottom-right.
a, b = (0x0F, 0x76, 0x6E), (0x13, 0x4E, 0x4A)
bg = Image.new("RGB", (S, S))
px = bg.load()
for y in range(S):
    for x in range(S):
        t = (x + y) / (2 * (S - 1))
        px[x, y] = tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))
bg.paste(fg, (0, 0), fg)
bg.save(out)  # RGB, no alpha: iOS app icons must be opaque
