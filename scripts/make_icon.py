"""Draws Homestow's icon (a house with five drawers) and copies the other apps' icons as PNGs.

Run it from the project folder, beside the other Stow projects.
"""
from PIL import Image, ImageDraw

S = 1024
img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(img)
d.rounded_rectangle([40, 40, S - 40, S - 40], radius=220, fill=(176, 84, 40, 255))
d.polygon([(512, 170), (190, 450), (834, 450)], fill=(255, 255, 255, 255))
d.rounded_rectangle([250, 420, 774, 830], radius=36, fill=(255, 255, 255, 255))
colours = [(79, 124, 255), (15, 157, 122), (46, 94, 170), (138, 79, 216)]
for i, c in enumerate(colours):
    x, y = 300 + (i % 2) * 222, 480 + (i // 2) * 116
    d.rounded_rectangle([x, y, x + 202, y + 96], radius=20, fill=c + (255,))
d.rounded_rectangle([300, 712, 724, 790], radius=20, fill=(38, 92, 82, 255))
img.save("windows/runner/resources/app_icon.ico", sizes=[(n, n) for n in (16, 24, 32, 48, 64, 128, 256)])
for app in ("reelstow", "sitestow", "libstow", "findstow", "talestow"):
    ico = Image.open(f"../{app}/windows/runner/resources/app_icon.ico")
    ico.size = max(ico.info["sizes"])
    ico.convert("RGBA").resize((128, 128), Image.LANCZOS).save(f"assets/{app}.png")
