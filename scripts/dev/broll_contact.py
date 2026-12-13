"""Contact sheet + clean-up for a B-roll folder: python scripts/dev/broll_contact.py <folder> [dropped,numbers]
Removes the named clips (two-digit numbers) from the folder and broll.json
(the ones the review rejected), then writes contact.jpg: one labelled frame per
remaining clip from the _thumbs the renderer saved."""
import json, os, sys, glob
from PIL import Image, ImageDraw
folder = sys.argv[1]
drop = set(sys.argv[2].split(",")) if len(sys.argv) > 2 else set()
doc = json.load(open(os.path.join(folder, "broll.json")))
keep = []
for c in doc["clips"]:
    if c["file"][:2] in drop:
        for p in (os.path.join(folder, c["file"]), os.path.join(folder, "_thumbs", c["file"][:-4] + ".jpg")):
            if os.path.exists(p): os.remove(p)
    else:
        keep.append(c)
doc["clips"] = keep
json.dump(doc, open(os.path.join(folder, "broll.json"), "w"), indent=2)
W, H, COLS = 640, 360, 5
rows = (len(keep) + COLS - 1) // COLS
sheet = Image.new("RGB", (W * COLS, H * rows)); d = ImageDraw.Draw(sheet)
for i, c in enumerate(keep):
    im = Image.open(os.path.join(folder, "_thumbs", c["file"][:-4] + ".jpg")).resize((W, H), Image.LANCZOS)
    x, y = (i % COLS) * W, (i // COLS) * H
    sheet.paste(im, (x, y)); d.rectangle([x, y, x + 330, y + 16], fill=(0, 0, 0)); d.text((x + 4, y + 2), c["file"][:-4], fill=(255, 255, 0))
sheet.save(os.path.join(folder, "contact.jpg"), quality=88)
print(len(keep), "clips; contact.jpg", sheet.size)
