import os
import math
from PIL import Image, ImageDraw, ImageFilter
S = 4096
img = Image.new("RGB", (S, S), (18, 20, 24))
d = ImageDraw.Draw(img)
# faint beat grid (the score): evenly spaced dots on a line
y0 = int(S * 0.60)
n = 9
for k in range(n):
    x = int(S * (0.16 + 0.68 * k / (n - 1)))
    r = int(S * 0.010)
    d.ellipse([x - r, y0 - r, x + r, y0 + r], fill=(70, 76, 88))
# the performance: a line that breathes against the grid (held back, then pressing forward)
pts = []
for i in range(400):
    t = i / 399
    x = S * (0.12 + 0.76 * t)
    y = S * 0.56 - S * 0.17 * math.sin(math.pi * t) * (0.55 + 0.45 * math.sin(2.2 * math.pi * t + 0.4)) + S * 0.05 * math.sin(4.8 * math.pi * t) * t
    pts.append((x, y))
d.line(pts, fill=(245, 244, 240), width=int(S * 0.030), joint="curve")
for (x, y) in (pts[0], pts[-1]):
    r = int(S * 0.015)
    d.ellipse([x - r, y - r, x + r, y + r], fill=(245, 244, 240))
# accent at the moment of greatest breath
mx, my = min(pts, key=lambda p: p[1])
r = int(S * 0.034)
d.ellipse([mx - r, my - r, mx + r, my + r], fill=(226, 160, 84))
img = img.resize((1024, 1024), Image.LANCZOS)
img.save(os.path.join(os.path.dirname(__file__), "..", "Agogik/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"))
img.resize((256, 256), Image.LANCZOS).save("/tmp/icon_preview.png")
