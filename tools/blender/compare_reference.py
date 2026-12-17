"""Side-by-side sheet and silhouette overlap of Build 9's review renders
against the reference turnaround. Plain Python (Pillow, numpy, scipy), run
after render_9thbuild_review.py. See docs/BUILD9_MODEL.md.

    python tools/blender/compare_reference.py RENDER_DIR [OUT.png]

Prints, per view, the silhouette IoU (intersection over union) and the
width difference per body band (head, shoulders, chest, waist, hips,
thighs, knees, calves, ankles; model minus reference, in px of the
1024-high panel, + = the model is wider). The reference's silhouette is
segmented by colour (skin, the black kit, the red sash) and cleaned to
the body's own connected region; trees touching an arm leave a little
noise there, so read the bands, not just the IoU.
"""

import os
import sys

import numpy as np
from PIL import Image, ImageDraw

REPO = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
REFERENCE = os.path.join(REPO, "docs", "review", "8thbuild", "reference_turnaround.webp")
VIEWS = ["front", "side", "back"]
## (name, y px) in the front panel: where the bands are read.
BANDS = [("head", 110), ("neck", 172), ("shoulders", 240), ("chest", 300), ("waist", 430),
	("hem", 490), ("hips", 550), ("thigh", 640), ("knee", 680), ("calf", 735), ("shin", 790),
	("ankle", 845), ("boot", 905)]


def reference_masks():
	import scipy.ndimage as nd
	im = np.asarray(Image.open(REFERENCE).convert("RGB")).astype(int)
	R, G, B = im[..., 0], im[..., 1], im[..., 2]
	lum = (R + G + B) / 3
	skin = (R > G + 12) & (G > B + 8) & (R > 110)
	dark = (lum < 70) & (G <= R + 4) & (B <= R + 12)
	red = (R > 110) & (G < 80) & (B < 80)
	m = nd.binary_opening(nd.binary_closing(skin | dark | red, iterations=2), iterations=1)
	lab, _ = nd.label(m)
	out = np.zeros_like(m)
	seeds = [(275, 400), (762, 400), (1274, 400), (275, 700), (762, 700), (1274, 700), (200, 700),
		(340, 700), (1214, 700), (1354, 700), (275, 120), (762, 100), (1284, 100)]
	for cx, cy in seeds:
		if lab[cy, cx]:
			out |= lab == lab[cy, cx]
	out = nd.binary_fill_holes(out)
	return [out[:, i * 512:(i + 1) * 512] for i in range(3)], np.asarray(Image.open(REFERENCE).convert("RGB"))


def runs(row):
	xs = np.nonzero(row)[0]
	if not len(xs):
		return []
	cuts = np.nonzero(np.diff(xs) > 1)[0]
	starts = np.concatenate(([xs[0]], xs[cuts + 1]))
	ends = np.concatenate((xs[cuts], [xs[-1]]))
	return [(int(a), int(b)) for a, b in zip(starts, ends) if b - a >= 3]


def central(row, centre):
	"""Width of the run through the body's centre line (the torso without
	arms that hang clear of it), or 0."""
	for a, b in runs(row):
		if a <= centre <= b:
			return b - a + 1
	return 0


def legs(row, centre):
	"""Mean width of the runs either side of the centre (two legs)."""
	r = [b - a + 1 for a, b in runs(row) if b < centre or a > centre]
	return sum(r) / len(r) if r else 0


def main():
	rdir = sys.argv[1]
	out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(rdir, "compare.png")
	refs, ref_rgb = reference_masks()
	sheet = Image.new("RGB", (512 * 6, 1024), (20, 20, 20))
	for i, v in enumerate(VIEWS):
		model = np.asarray(Image.open(os.path.join(rdir, v + "_mask.png")).convert("L")) > 127
		ref = refs[i]
		# Line the two up across the frame by the body's mean column (rows
		# from the shoulders to the hem), so a framing offset isn't scored
		# as a shape difference.
		dx = int(round(np.nonzero(ref[200:480])[1].mean() - np.nonzero(model[200:480])[1].mean()))
		model = np.roll(model, dx, axis=1)
		inter = (model & ref).sum()
		union = (model | ref).sum()
		print("%-5s IoU %.3f (model shifted %+d px)" % (v, inter / max(union, 1), dx))
		if v in ("front", "side"):
			centre = 275 if v == "front" else 262
			diffs = []
			for n, y in BANDS:
				if v == "front" and y >= 610:
					m_w, r_w = legs(model[y], centre), legs(ref[y], centre)
				else:
					m_w, r_w = central(model[y], centre), central(ref[y], centre)
				diffs.append("%s %d/%d" % (n, round(m_w), round(r_w)))
			print("      model/ref px: " + ", ".join(diffs))
		shaded = Image.open(os.path.join(rdir, v + ".png")).convert("RGB")
		shaded = Image.fromarray(np.roll(np.asarray(shaded), dx, axis=1))
		sheet.paste(Image.fromarray(ref_rgb[:, i * 512:(i + 1) * 512]), (i * 1024, 0))
		sheet.paste(shaded, (i * 1024 + 512, 0))
		# The reference's outline over the model, in yellow.
		import scipy.ndimage as nd
		edge = ref & ~nd.binary_erosion(ref, iterations=2)
		over = np.array(sheet)
		ys, xs = np.nonzero(edge)
		over[ys, xs + i * 1024 + 512] = (255, 220, 0)
		# And the model's outline over the reference, in cyan.
		medge = model & ~nd.binary_erosion(model, iterations=2)
		ys, xs = np.nonzero(medge)
		over[ys, xs + i * 1024] = (0, 230, 255)
		sheet = Image.fromarray(over)
	sheet.save(out)
	print("sheet:", out)


if __name__ == "__main__":
	main()
