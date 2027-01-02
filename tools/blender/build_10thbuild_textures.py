"""Build 10's textures, from the CC0 source files (mh_human.py) and a little
procedural grain. Writes assets/characters/10thbuild/*.png.

    python tools/blender/build_10thbuild_textures.py

Needs numpy and Pillow (the system Python; Blender's has no Pillow).
What each file holds is in player_photo.gdshader and player_photo_hair.gdshader.
"""

import os

import numpy as np
from PIL import Image

ASSETS = os.environ.get("AR2_HUMAN_ASSETS", "F:/blender/human_assets")
SYSTEM = ASSETS + "/system/files"
MINDFRONT = ASSETS + "/skins02/files/skins/mindfront_skin_male_african_middleage/skin_male_african_middleage"
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "characters", "10thbuild")

LUM = np.array((0.299, 0.587, 0.114))
rng = np.random.default_rng(10)


def load(path, mode="RGB", size=None):
	im = Image.open(path).convert(mode)
	if size is not None and im.size != size:
		im = im.resize(size, Image.LANCZOS)
	return np.asarray(im, dtype=np.float32) / 255.0


def save(name, data):
	data = (np.clip(data, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8)
	Image.fromarray(data).save(os.path.join(OUT, name), optimize=True)
	print("  %-18s %s" % (name, data.shape))


def noise(size, cells):
	"""Smooth tiling value noise, -1..1."""
	grid = rng.uniform(-1.0, 1.0, (cells, cells)).astype(np.float32)
	pad = np.pad(grid, 2, mode="wrap")
	big = Image.fromarray(pad).resize((size + 4 * size // cells,) * 2, Image.BICUBIC)
	o = 2 * size // cells
	return np.asarray(big, dtype=np.float32)[o:o + size, o:o + size]


def normal_from_height(height, strength):
	"""Tangent-space normal (OpenGL: green up) of a tiling height field."""
	dx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * 0.5 * strength
	dy = (np.roll(height, 1, axis=0) - np.roll(height, -1, axis=0)) * 0.5 * strength
	n = np.stack((-dx, -dy, np.ones_like(height)), axis=-1)
	n /= np.linalg.norm(n, axis=-1, keepdims=True)
	return n * 0.5 + 0.5


def skin():
	size = (2048, 2048)
	colour = load(SYSTEM + "/skins/young_caucasian_male/young_lightskinned_male_diffuse.png", size=size)
	# Skin is never one colour: blotches at a few scales, warmer where darker.
	mottle = noise(2048, 96) * 0.022 + noise(2048, 256) * 0.018 + noise(2048, 700) * 0.014
	colour = colour * (1.0 + mottle[..., None] * np.array((0.6, 1.0, 1.15)))
	# Freckles and blemishes, sparse.
	spots = np.clip((noise(2048, 620) - 0.62) * 3.0, 0.0, 1.0) * np.clip(noise(2048, 40) + 0.2, 0.0, 1.0)
	colour = colour * (1.0 - spots[..., None] * np.array((0.07, 0.13, 0.15)))
	# Roughness in alpha, from the specular map: shinier on the forehead, nose
	# and lips, duller where it is dark.
	spec = load(MINDFRONT + "_SPEC.png", "L", size)
	rough = np.clip(0.74 - (spec - 0.30) * 0.45, 0.55, 0.82)
	rough = np.where(spec < 0.02, 0.66, rough) + noise(2048, 512) * 0.035
	save("skin_albedo.png", np.dstack((colour, rough)))
	save("skin_normal.png", load(MINDFRONT + "_NRM.png", size=size))


def pores():
	"""Tiling skin grain: pores and fine creases."""
	n = 512
	height = noise(n, 170) * 0.55 + noise(n, 64) * 0.30 + noise(n, 20) * 0.15
	height -= np.clip((noise(n, 128) - 0.25) * 2.0, 0.0, 1.0) * 0.9
	creases = 1.0 - np.abs(noise(n, 36))
	height -= np.clip((creases - 0.86) * 5.0, 0.0, 1.0) * 0.35
	save("skin_pores.png", normal_from_height(height, 1.6))


def fabric():
	"""Tiling knit: the guernsey's and socks' weave."""
	n = 256
	y, x = np.mgrid[0:n, 0:n].astype(np.float32) / n
	wales = np.abs(np.sin(x * np.pi * 32.0))
	rows = np.sin((y * 48.0 + np.abs(((x * 32.0) % 1.0) - 0.5)) * 2.0 * np.pi) * 0.5 + 0.5
	height = wales * 0.6 + rows * 0.4 + noise(n, 64) * 0.18
	save("fabric_normal.png", normal_from_height(height, 1.3))


def eyes():
	# The iris is a saturated red-brown and the whites glare in shade: calmed.
	colour = load(SYSTEM + "/eyes/materials/brown_eye.png", size=(512, 512))
	lum = (colour @ LUM)[..., None]
	colour = lum + (colour - lum) * 0.62
	save("eye_albedo.png", colour * 0.88)


def hair_atlas():
	"""Hair cards on the left half, eyebrows and eyelashes top right; grey
	with alpha, coloured by the shader (mid grey = the player's hair colour)."""
	out = np.zeros((1024, 2048, 4), dtype=np.float32)

	def put(path, x, y, side, level, contrast, density=1.0):
		im = load(path, "RGBA", (side, side))
		alpha = im[..., 3]
		lum = im[..., :3] @ LUM
		cover = alpha > 0.5
		grey = level * (1.0 + contrast * (lum / max(float(lum[cover].mean()), 1e-4) - 1.0))
		out[y:y + side, x:x + side, :3] = grey[..., None]
		out[y:y + side, x:x + side, 3] = alpha * density
		# Bleed the grey under the clear texels, so the mips don't darken.
		out[y:y + side, x:x + side, :3][alpha < 0.02] = level

	put(SYSTEM + "/hair/short01/short01_diffuse.png", 0, 0, 1024, 0.5, 0.75)
	# Drawn solid the brows and lashes read as make-up: thinned.
	put(SYSTEM + "/eyebrows/eyebrow010/eyebrow010.png", 1024, 0, 512, 0.58, 0.1, 0.62)
	put(SYSTEM + "/eyelashes/eyelashes01/eyelashes01.png", 1536, 0, 512, 0.34, 0.0, 0.55)
	save("hair_atlas.png", out)


if __name__ == "__main__":
	os.makedirs(OUT, exist_ok=True)
	skin()
	pores()
	fabric()
	eyes()
	hair_atlas()
