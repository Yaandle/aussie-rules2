"""Build 9 ("9thbuild"), step 2 of 2: models the body on the skeleton that
build_9thbuild_rig.py fitted to the reference. See docs/BUILD9_MODEL.md.

    blender assets/blender/9thbuild.blend --background --python tools/blender/build_9thbuild_mesh.py -- --save

Box modelling, done by script so it can be re-run and tuned. The steps
are the brief's, in its order:

1. The proportion guide and reference panels are build_9thbuild_rig.py's.
2. Torso: one half (x >= 0) of a box-like loft, a ring per edge loop
   (TRUNK below: chest, waist, hips...), each ring a superellipse with
   its own width, front depth, back depth and squareness. A Mirror
   modifier with clipping makes the other half ("B9_Body_Half").
3. Leg openings: the bottom ring plus three crotch vertices on the mirror
   plane is the opening each leg is extruded from (the crotch's side
   faces that would lie on the mirror plane are never made).
4. Neck and arm openings: the collar ring is the neck opening; each arm
   opening is a hole cut in the side of the upper torso across three rings
   (armpit, mid, shoulder top), an 12-vertex loop.
5. Legs: rings down the thigh, knee, calf and ankle, extra loops around
   the knee, front and back profiles per ring (LEG).
6. Arms: rings out of the hole (the first two blend from the hole's shape
   to the arm's), deltoid, upper arm, elbow (three loops), forearm, wrist
   (ARM).
7. Refinement: the sculpt pass (SCULPT): radial pushes with a smooth
   falloff, like a grab brush, for the pecs, lats, shoulder blades, glutes,
   quads, calves and so on.
8. Head: a cube's topology refined into rings round the head (HEAD), its
   columns bunched at the front so the face has the geometry, mirrored
   with the body.
9. Head and neck are one loop count (13 per half), so they join without a
   seam: the neck's top ring is the head's bottom ring.
10. Feet: the leg's tube turns forward into a boot: the ring frame rolls
   90 degrees about X from the ankle to the toe box, the bottom flattened
   to a sole (BOOT).
11. Hands: a palm extruded from the wrist, four fingers extruded from the
   knuckle cap's four columns, a thumb from the palm's side (HAND).
12. Checks: build_9thbuild_check.py (manifold, symmetry, flipped faces,
   silhouette against the reference, deformation over every clip).

Every vertex is weighted as it's made, from where it sits on the skeleton
(the weight functions below), the same way Builds 7 and 8 are: a joint's
pivot ring is shared, a short blend either side, rigid in between. That
deforms more predictably than heat weights on a mesh with folded hems.

The kit follows Build 8's contract with player_kit.gdshader (slot in UV2.x,
the sash's distance in UV2.y, SLOTS and PREVIEW below), so team colours,
the sash and the accent work unchanged. The reference's guernsey is plain
on the back, so Build 9 has no number faces (NUMBER below turns them on).
"""

import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

PREFIX = "B9_"
MATERIAL = "Kit_Mat"
ARMATURE = "Armature"

SLOTS = {
	"skin": 0, "jersey": 1, "number": 2, "trim": 3, "shorts": 4, "socks": 5,
	"boot": 6, "sole": 7, "studs": 8, "hair": 9, "eyes": 10, "mouth": 11,
	"accent": 12, "eyewhite": 13,
}
## Preview colours (sRGB), the reference's kit: black guernsey, red sash,
## red piping and sock bands, black shorts, socks and boots.
PREVIEW = {
	"skin": (0.78, 0.55, 0.38), "jersey": (0.06, 0.06, 0.07), "number": (0.06, 0.06, 0.07),
	"trim": (0.06, 0.06, 0.07), "shorts": (0.06, 0.06, 0.07), "socks": (0.06, 0.06, 0.07),
	"boot": (0.09, 0.09, 0.10), "sole": (0.05, 0.05, 0.06), "studs": (0.30, 0.30, 0.32),
	"hair": (0.10, 0.07, 0.05), "eyes": (0.10, 0.07, 0.05), "mouth": (0.58, 0.36, 0.28),
	"accent": (0.80, 0.10, 0.10), "eyewhite": (0.88, 0.86, 0.82),
}
## The sash: the reference's runs from the left shoulder's strap (the
## viewer's right) to the right hip at the hem, 28 degrees off vertical,
## 14 cm across. Same meaning as Build 8's SASH_* (player_kit.gdshader's
## SASH_HALF_WIDTH is the game's width).
SASH_TOP = (0.190, 1.840)
SASH_BOTTOM = (-0.205, 1.080)
SASH_UV_BASE = 2.0
SASH_HALF_WIDTH = 0.068
## The armhole and collar piping: the reference's side and back views show
## a thin red edge, so the accent slot. "jersey" makes it plain.
BINDING_SLOT = "jersey"
## The reference's back is plain; True adds Build 8's number box.
NUMBER = False
NUMBER_CENTRE = (0.0, 1.50)
NUMBER_SIZE = (0.360, 0.260)


# ── helpers ────────────────────────────────────────────────────────────

def lerp(a, b, t):
	return a + (b - a) * t


def smooth(t):
	t = max(0.0, min(1.0, t))
	return t * t * (3.0 - 2.0 * t)


def ramp(x, x0, x1):
	return smooth((x - x0) / (x1 - x0)) if x1 != x0 else (1.0 if x >= x1 else 0.0)


def angdiff(a, b):
	d = (a - b + 180.0) % 360.0 - 180.0
	return d


def sgnpow(v, e):
	return math.copysign(abs(v) ** e, v)


def joints():
	arm = bpy.data.objects[ARMATURE]
	b = arm.data.bones
	return {n: (b[n].head_local.copy(), b[n].tail_local.copy()) for n in
		("pelvis", "spine1", "spine2", "neck", "head", "shoulder.l", "upperarm.l", "lowerarm.l",
		"hand.l", "upperleg.l", "lowerleg.l", "foot.l")}


class Part:
	"""A growing half mesh: vertices with their weights, faces with slots."""

	def __init__(self):
		self.co = []
		self.w = []
		self.faces = []
		self.tag = []

	def v(self, p, w, tag=""):
		self.co.append(Vector(p))
		self.w.append(dict(w))
		self.tag.append(tag)
		return len(self.co) - 1

	def f(self, idx, slot):
		self.faces.append((tuple(idx), slot))

	def strip(self, a, b, slot, closed=True, skip=()):
		"""Quads between two equal loops a and b (indices)."""
		n = len(a)
		for i in range(n if closed else n - 1):
			if i in skip:
				continue
			j = (i + 1) % n
			self.f((a[i], a[j], b[j], b[i]), slot)


# ── weights ────────────────────────────────────────────────────────────

def mix(*pairs):
	out = {}
	for bone, w in pairs:
		if w > 1e-4:
			out[bone] = out.get(bone, 0.0) + w
	s = sum(out.values())
	return {k: v / s for k, v in out.items()} if s > 0 else {"pelvis": 1.0}


def trunk_w(p, J):
	"""Pelvis below the waist, spine1 at the ribs, spine2 at the chest,
	blends at each joint; the shoulder (clavicle) takes a share near the
	armhole; the neck and head above the collar."""
	z = p.z
	if z >= J["neck"][0].z - 0.03:
		t = ramp(z, J["neck"][0].z - 0.03, J["neck"][0].z + 0.04)
		u = ramp(z, J["head"][0].z - 0.025, J["head"][0].z + 0.03)
		return mix(("spine2", (1 - t)), ("neck", t * (1 - u)), ("head", u))
	a = ramp(z, J["spine1"][0].z - 0.09, J["spine1"][0].z + 0.05)
	b = ramp(z, J["spine2"][0].z - 0.08, J["spine2"][0].z + 0.06)
	w = {"pelvis": 1 - a, "spine1": a * (1 - b), "spine2": b}
	# The clavicle's share: the upper chest and back toward the shoulder.
	sh = ramp(abs(p.x), 0.10, 0.19) * ramp(z, 1.60, 1.72) * 0.45
	if sh > 0:
		for k in w:
			w[k] *= 1 - sh
		w["shoulder.l"] = sh
	return mix(*w.items())


def arm_w(s, J, Lu):
	"""s: distance along the arm from the shoulder joint (negative inside
	the deltoid's dome). The dome is shared with the clavicle; the elbow
	blends over five rings; the wrist into the hand."""
	if s < 0.06:
		t = ramp(s, -0.06, 0.06)
		return mix(("shoulder.l", 0.5 * (1 - t)), ("upperarm.l", 0.5 + 0.5 * t))
	e = ramp(s, Lu - 0.07, Lu + 0.06)
	if s < Lu + 0.15:
		return mix(("upperarm.l", 1 - e), ("lowerarm.l", e))
	h = ramp(s, J["wrist_s"] - 0.03, J["wrist_s"] + 0.015)
	return mix(("lowerarm.l", 1 - h), ("hand.l", h))


def leg_w(z, J, phi=0.0):
	"""phi: the vertex's angle round the leg (0 front, 180 back). The
	knee blends over 12 cm at the front, where the kneecap wraps, but at
	the back over 4 cm just below the joint: a 50/50 ring behind a
	bending knee collapses toward the joint (linear blend skinning), while
	one that follows the thigh tucks into the calf, which reads as the
	crease."""
	hip = J["upperleg.l"][0].z
	knee = J["lowerleg.l"][0].z
	ank = J["foot.l"][0].z
	p = ramp(z, hip - 0.20, hip - 0.04)            # pelvis share at the top of the thigh
	back = ramp(abs(angdiff(phi, 0.0)), 80.0, 160.0)
	k = ramp(z, lerp(knee - 0.06, knee - 0.055, back), lerp(knee + 0.06, knee - 0.012, back))
	a = ramp(z, ank + 0.02, ank + 0.10)
	if z > knee + 0.06:
		return mix(("pelvis", p * 0.6), ("upperleg.l", 1 - p * 0.6))
	if z > ank + 0.10:
		return mix(("upperleg.l", k), ("lowerleg.l", 1 - k))
	return mix(("lowerleg.l", a), ("foot.l", 1 - a))


# ── torso, neck, head: rings of 13 vertices from front centre to back ──

## Column angles (deg from the front, round the left side to the back).
## The trunk's are bunched where the arm opening's edges go (62, 118); the
## head's at the front, where the face needs them.
TRUNK_ANGLES = [0, 15, 30, 45, 62, 76, 90, 104, 118, 135, 150, 165, 180]
HEAD_ANGLES = [0, 8, 17, 27, 38, 52, 68, 88, 110, 132, 152, 168, 180]
HOLE_COLS = (4, 8)   # the arm opening spans these columns

## Superellipse rings: (name, z front/side/back, half width W, front depth
## Df, back depth Db, centre y, squareness n, slot of the band ABOVE it).
## Bottom to top. The guernsey hangs loose over the shorts: the shorts
## run up inside it to R_SHORTS_TOP, fold down as the guernsey's lining to
## its hem and back up its outside (three rings, one fold).
TRUNK = [
	("crotch", (1.000, 0.990, 1.005), 0.244, 0.122, 0.140, 0.008, 2.4, "shorts"),
	("hips", (1.045, 1.045, 1.050), 0.242, 0.124, 0.146, 0.008, 2.5, "shorts"),
	("shorts_top", (1.112, 1.112, 1.112), 0.222, 0.118, 0.132, 0.008, 2.5, "jersey"),
	("hem_in", (1.080, 1.080, 1.080), 0.230, 0.150, 0.156, 0.006, 2.8, "jersey"),
	("hem", (1.072, 1.072, 1.072), 0.238, 0.160, 0.164, 0.006, 2.8, "jersey"),
	("belly", (1.150, 1.150, 1.150), 0.228, 0.158, 0.160, 0.004, 2.8, "jersey"),
	("waist", (1.250, 1.250, 1.250), 0.214, 0.155, 0.152, 0.0, 2.7, "jersey"),
	("ribs", (1.360, 1.360, 1.360), 0.208, 0.158, 0.150, -0.004, 2.7, "jersey"),
	("chest_low", (1.460, 1.460, 1.460), 0.211, 0.163, 0.150, -0.006, 2.7, "jersey"),
	("chest", (1.555, 1.555, 1.555), 0.214, 0.162, 0.150, -0.006, 2.8, "jersey"),
	("armpit", (1.640, 1.635, 1.640), 0.212, 0.154, 0.148, -0.004, 2.9, "jersey"),
]
## The ring between the armpit and the shoulder's top: its columns 5-7 are
## the arm opening and are never made.
MID = ("mid", (1.705, 1.712, 1.728), 0.207, 0.142, 0.140, -0.002, 2.9, "jersey")
## The shoulder's top (the armhole's top edge runs along columns 4-8: the
## strap) and the collar (the neck opening's edge, a V at the front).
SHOULDER_TOP = [
	(0.000, -0.128, 1.722), (0.052, -0.126, 1.732), (0.098, -0.118, 1.750), (0.136, -0.100, 1.768),
	(0.168, -0.062, 1.784), (0.178, -0.032, 1.794), (0.181, 0.000, 1.798), (0.178, 0.032, 1.796),
	(0.170, 0.060, 1.796), (0.138, 0.100, 1.812), (0.098, 0.120, 1.822), (0.050, 0.130, 1.824),
	(0.000, 0.132, 1.800),
]
COLLAR = [
	(0.000, -0.104, 1.752), (0.022, -0.100, 1.776), (0.044, -0.090, 1.800), (0.064, -0.074, 1.822),
	(0.080, -0.052, 1.836), (0.089, -0.027, 1.842), (0.092, 0.000, 1.845), (0.090, 0.027, 1.846),
	(0.084, 0.052, 1.845), (0.072, 0.072, 1.843), (0.052, 0.086, 1.842), (0.027, 0.092, 1.841),
	(0.000, 0.094, 1.841),
]
## The neck opening is cut wider than the neck, so the neck stands inside the
## collar with a gap round it (2026-12-23: the neck was wider than the opening
## and came through the guernsey).
COLLAR_X = 1.12
COLLAR_Y_BACK = 1.04
## The collar's binding: this much toward the neck's axis and up.
BINDING_IN = 0.012
BINDING_UP = 0.004

## Neck and head rings: (z front/side/back, W, Df, Db, centre y, n). The
## first ring's front is the skin inside the V. Row names are for the
## sculpt pass and the face features.
NECK = [
	("neck_base", (1.790, 1.852, 1.850), 0.084, 0.078, 0.086, -0.002, 2.3),
	("neck_mid", (1.862, 1.880, 1.880), 0.077, 0.070, 0.079, -0.008, 2.1),
]
HEAD = [
	("throat", (1.898, 1.905, 1.905), 0.074, 0.054, 0.076, -0.014, 2.1),
	("jaw", (1.884, 1.928, 1.930), 0.072, 0.097, 0.087, -0.004, 2.5),
	("chin", (1.912, 1.950, 1.960), 0.078, 0.105, 0.096, -0.002, 2.4),
	("mouth", (1.940, 1.958, 1.990), 0.089, 0.103, 0.104, 0.0, 2.3),
	("lip", (1.962, 1.974, 2.016), 0.094, 0.104, 0.111, 0.002, 2.3),
	("nose_base", (1.978, 1.988, 2.034), 0.099, 0.102, 0.116, 0.004, 2.3),
	("nose", (1.998, 2.006, 2.052), 0.104, 0.100, 0.119, 0.006, 2.3),
	("eye_low", (2.018, 2.024, 2.066), 0.109, 0.097, 0.123, 0.008, 2.3),
	("eye", (2.032, 2.038, 2.078), 0.109, 0.094, 0.125, 0.008, 2.3),
	("brow", (2.056, 2.062, 2.096), 0.108, 0.106, 0.125, 0.008, 2.3),
	("forehead", (2.090, 2.094, 2.122), 0.104, 0.098, 0.121, 0.008, 2.3),
	("crown_low", (2.120, 2.122, 2.140), 0.095, 0.088, 0.111, 0.010, 2.3),
	("crown", (2.142, 2.143, 2.153), 0.074, 0.066, 0.085, 0.012, 2.3),
	("crown_top", (2.157, 2.157, 2.162), 0.043, 0.038, 0.050, 0.012, 2.2),
]
HEAD_TOP = (0.0, 0.012, 2.164)

## Face features: (row, column) -> push (m) along the ring's outward
## direction (+ out, - in), and forward (-Y) pushes for the nose.
FACE_OUT = {
	# brow ridge (heavy, the reference's straight dark brow) over deep sockets
	("brow", 0): 0.004, ("brow", 1): 0.007, ("brow", 2): 0.010, ("brow", 3): 0.011, ("brow", 4): 0.008, ("brow", 5): 0.004,
	("eye", 1): -0.002, ("eye", 2): -0.007, ("eye", 3): -0.009, ("eye", 4): -0.006, ("eye", 5): -0.001,
	("eye_low", 1): -0.001, ("eye_low", 2): -0.005, ("eye_low", 3): -0.005, ("eye_low", 4): 0.002,
	("eye_low", 5): 0.011, ("eye_low", 6): 0.009,                          # cheekbones
	("nose", 2): 0.001, ("nose", 3): 0.003, ("nose", 4): 0.004, ("nose", 5): 0.008, ("nose", 6): 0.004,
	("nose_base", 2): 0.002, ("nose_base", 3): 0.003,
	# lips full, the groove under the lower lip, a cleft-less strong chin
	("lip", 0): 0.0,
	("mouth", 0): 0.0,
	("chin", 0): 0.008, ("chin", 1): 0.008, ("chin", 2): 0.004,   # a square, proud chin
	("jaw", 0): 0.004, ("jaw", 1): 0.003,
	("jaw", 5): 0.003, ("jaw", 6): 0.008, ("jaw", 7): 0.009,      # the jaw's angle
	("forehead", 2): 0.002, ("forehead", 3): 0.002,
}
## The nose: (row, column) -> forward push (m) beyond the face.
NOSE = {
	("brow", 0): 0.004,
	("eye", 0): 0.010, ("eye", 1): 0.006,
	("eye_low", 0): 0.018, ("eye_low", 1): 0.010,
	("nose", 0): 0.028, ("nose", 1): 0.016, ("nose", 2): 0.004,
	("nose_base", 0): 0.026, ("nose_base", 1): 0.019, ("nose_base", 2): 0.008,
	("lip", 0): 0.002, ("lip", 1): 0.001,
	("mouth", 0): 0.001,
}


def ring_super(z3, W, Df, Db, yc, n, angles):
	e = 2.0 / n
	zf, zs, zb = z3
	pts = []
	for th in angles:
		t = math.radians(th)
		s, c = math.sin(t), math.cos(t)
		x = W * abs(s) ** e
		y = yc - Df * c ** e if c >= 0 else yc + Db * (-c) ** e
		z = zs + (zf - zs) * max(c, 0.0) ** 2 + (zb - zs) * max(-c, 0.0) ** 2
		pts.append(Vector((x, y, z)))
	return pts


def outward(p, yc=0.0):
	d = Vector((p.x, p.y - yc, 0.0))
	return d.normalized() if d.length > 1e-6 else Vector((0.0, -1.0, 0.0))


## Sculpt: (part, centre (x, y, z), radius xyz, amount m). A push along the
## surface's outward direction with a smooth falloff, like a grab brush.
## Parts: "trunk" (guernsey and shorts), "leg", "arm".
SCULPT = [
	# pecs under the guernsey: a slab across the chest with a lower edge
	("trunk", (0.085, -0.13, 1.545), (0.085, 0.06, 0.075), 0.012),
	# lats: the V from the armpit down
	("trunk", (0.205, 0.04, 1.50), (0.04, 0.09, 0.14), 0.010),
	# shoulder blades
	("trunk", (0.11, 0.12, 1.58), (0.08, 0.05, 0.09), 0.010),
	# trapezius over the top of the back
	("trunk", (0.09, 0.07, 1.775), (0.08, 0.07, 0.06), 0.016),
	# glutes, under the shorts
	("trunk", (0.11, 0.14, 1.04), (0.09, 0.06, 0.07), 0.012),
	# the quad's outer sweep and the teardrop above the knee
	("leg", (0.20, -0.02, 0.80), (0.05, 0.07, 0.12), 0.017),
	("leg", (0.095, -0.07, 0.71), (0.035, 0.045, 0.055), 0.020),
	("leg", (0.14, -0.06, 0.60), (0.03, 0.05, 0.04), 0.006),
	# the rectus femoris down the front of the thigh
	("leg", (0.125, -0.085, 0.80), (0.025, 0.04, 0.10), 0.008),
	# hamstrings
	("leg", (0.14, 0.06, 0.82), (0.06, 0.05, 0.12), 0.010),
	# calves: the inner head lower than the outer
	("leg", (0.11, 0.09, 0.50), (0.04, 0.04, 0.07), 0.019),
	("leg", (0.17, 0.085, 0.53), (0.04, 0.04, 0.06), 0.017),
]


def sculpt(part, kind, mask):
	for i, p in enumerate(part.co):
		if not mask[i]:
			continue
		for k, c, r, amt in SCULPT:
			if k != kind:
				continue
			d = ((p.x - c[0]) / r[0]) ** 2 + ((p.y - c[1]) / r[1]) ** 2 + ((p.z - c[2]) / r[2]) ** 2
			if d < 4.0:
				fall = math.exp(-d * 1.4)
				part.co[i] = p + outward(p) * amt * fall if kind == "trunk" else p + mask[i] * amt * fall
				p = part.co[i]


FACET_LIMB = 0.0030
FACET_HEAD = 0.0026


def seg_radial(p, a, b):
	ab = b - a
	t = max(0.0, min(1.0, (p - a).dot(ab) / ab.length_squared))
	d = p - (a + ab * t)
	return d.normalized() if d.length > 1e-6 else Vector()


def facet_noise(P, J):
	"""A few millimetres of jitter along the skin's outward direction so the
	flat shading breaks into the reference's varied triangles, where smooth
	rings of quads shade as bands. Deterministic, skin only (the cloth stays
	clean), and the mirror plane's vertices stay on it."""
	import random
	rnd = random.Random(9)
	for i, p in enumerate(P.co):
		r = rnd.uniform(-1.0, 1.0)
		tag = P.tag[i]
		w = P.w[i]
		d = None
		amp = 0.0
		if tag == "leg" and 0.41 < p.z < 0.83 and w.get("upperleg.l", 0.0) + w.get("lowerleg.l", 0.0) > 0.9:
			a, b = (J["upperleg.l"][0], J["lowerleg.l"][0]) if p.z > J["lowerleg.l"][0].z else (J["lowerleg.l"][0], J["foot.l"][0])
			d, amp = seg_radial(p, a, b), FACET_LIMB
		elif tag == "arm" and w.get("upperarm.l", 0.0) + w.get("lowerarm.l", 0.0) > 0.9:
			a, b = (J["upperarm.l"][0], J["lowerarm.l"][0]) if w.get("upperarm.l", 0.0) >= w.get("lowerarm.l", 0.0) else (J["lowerarm.l"][0], J["hand.l"][0])
			d, amp = seg_radial(p, a, b), FACET_LIMB
		elif tag.startswith("trunk:") and p.z > 1.89:
			d, amp = outward(p, 0.008), FACET_HEAD
		if d is None or amp == 0.0:
			continue
		q = p + d * amp * r
		if abs(p.x) < 1e-6:
			q.x = 0.0
		P.co[i] = q


def build_trunk_and_head(P, J):
	"""Returns the rings' vertex indices (for the openings) and the arm
	opening loop."""
	rings = []
	slots = []
	names = []
	for name, z3, W, Df, Db, yc, n, slot in TRUNK:
		rings.append(ring_super(z3, W, Df, Db, yc, n, TRUNK_ANGLES))
		slots.append(slot)
		names.append(name)
	name, z3, W, Df, Db, yc, n, slot = MID
	rings.append(ring_super(z3, W, Df, Db, yc, n, TRUNK_ANGLES))
	slots.append(slot)
	names.append(name)
	rings.append([Vector(p) for p in SHOULDER_TOP])
	slots.append("jersey")
	names.append("shoulder_top")
	collar = [Vector((p[0] * COLLAR_X, p[1] * (COLLAR_Y_BACK if p[1] > 0 else 1.0), p[2])) for p in COLLAR]
	rings.append(collar)
	slots.append(BINDING_SLOT)
	names.append("collar")
	bind = []
	for q in collar:
		d = Vector((q.x, q.y - 0.0, 0.0))
		q = q - d.normalized() * BINDING_IN if d.length > 1e-6 else q
		bind.append(q + Vector((0.0, 0.0, BINDING_UP)))
	rings.append(bind)
	slots.append("skin")
	names.append("binding")
	for k, (name, z3, W, Df, Db, yc, n) in enumerate(NECK):
		t = (k + 1) / (len(NECK) + 1)
		angles = [lerp(a, b, t) for a, b in zip(TRUNK_ANGLES, HEAD_ANGLES)]
		rings.append(ring_super(z3, W, Df, Db, yc, n, angles))
		slots.append("skin")
		names.append(name)
	for name, z3, W, Df, Db, yc, n in HEAD:
		r = ring_super(z3, W, Df, Db, yc, n, HEAD_ANGLES)
		for c, p in enumerate(r):
			out = outward(p, yc)
			r[c] = p + out * FACE_OUT.get((name, c), 0.0) + Vector((0.0, -NOSE.get((name, c), 0.0), 0.0))
		rings.append(r)
		slots.append("skin")
		names.append(name)

	# Vertices: the mid ring's columns inside the arm opening are skipped.
	idx = []
	mid = names.index("mid")
	for k, r in enumerate(rings):
		row = []
		for c, p in enumerate(r):
			if k == mid and HOLE_COLS[0] < c < HOLE_COLS[1]:
				row.append(None)
				continue
			if c in (0, len(r) - 1):
				p = Vector((0.0, p.y, p.z))
			row.append(P.v(p, trunk_w(p, J), "trunk:" + names[k]))
		idx.append(row)
	armpit = names.index("armpit")
	top = names.index("shoulder_top")
	scalp_row = names.index("jaw")
	for k in range(len(rings) - 1):
		a, b = idx[k], idx[k + 1]
		for c in range(len(a) - 1):
			if k in (armpit, mid) and HOLE_COLS[0] <= c < HOLE_COLS[1]:
				continue
			slot = slots[k]
			if k >= scalp_row and slot == "skin":
				# The scalp under the hair is hair coloured, so nothing shows
				# through a gap in the shell.
				zs = sum(P.co[i].z for i in (a[c], a[c + 1], b[c + 1], b[c])) / 4.0
				if zs > hairline((HEAD_ANGLES[c] + HEAD_ANGLES[c + 1]) / 2.0):
					slot = "hair"
			P.f((a[c], a[c + 1], b[c + 1], b[c]), slot)
	# The head's top: a fan to one vertex on the midline.
	pole = P.v(Vector(HEAD_TOP), {"head": 1.0}, "trunk:top")
	last = idx[-1]
	for c in range(len(last) - 1):
		P.f((last[c], last[c + 1], pole), "hair")

	hole = ([idx[armpit][c] for c in range(HOLE_COLS[0], HOLE_COLS[1] + 1)]
		+ [idx[mid][HOLE_COLS[1]]]
		+ [idx[top][c] for c in range(HOLE_COLS[1], HOLE_COLS[0] - 1, -1)]
		+ [idx[mid][HOLE_COLS[0]]])
	return {"idx": idx, "names": names, "hole": hole, "crotch": idx[0]}


# ── legs and boots ─────────────────────────────────────────────────────

## Crotch vertices on the mirror plane, back to front: (y, z).
CROTCH = [(0.070, 0.975), (0.0, 0.962), (-0.068, 0.975)]

## Leg rings, top to bottom: (z of the ring's centre on the leg's axis,
## front, back, outer, inner radius, squareness, slot of the band BELOW).
## The shorts' leg folds at its hem like the guernsey's (two rings).
LEG = [
	(0.935, 0.112, 0.118, 0.122, 0.100, 2.2, "shorts"),
	(0.880, 0.114, 0.116, 0.120, 0.102, 2.2, "shorts"),
	(0.826, 0.113, 0.113, 0.118, 0.100, 2.2, "shorts"),   # shorts hem, outside
	(0.836, 0.098, 0.099, 0.102, 0.088, 2.1, "skin"),     # hem, inside (the fold)
	(0.818, 0.088, 0.086, 0.092, 0.080, 2.1, "skin"),     # thigh under the hem
	(0.755, 0.086, 0.080, 0.088, 0.078, 2.1, "skin"),
	(0.700, 0.078, 0.074, 0.076, 0.078, 2.1, "skin"),     # vastus medialis
	(0.672, 0.070, 0.070, 0.068, 0.068, 2.0, "skin"),     # above the knee
	(0.650, 0.072, 0.078, 0.066, 0.065, 2.1, "skin"),     # knee (kneecap in front)
	(0.622, 0.062, 0.090, 0.067, 0.065, 2.0, "skin"),     # below the knee
	(0.585, 0.058, 0.106, 0.075, 0.073, 2.0, "skin"),
	(0.535, 0.057, 0.114, 0.080, 0.078, 2.0, "skin"),     # calf
	(0.475, 0.054, 0.102, 0.073, 0.071, 2.0, "skin"),
	(0.420, 0.050, 0.080, 0.060, 0.058, 2.0, "skin"),
	(0.378, 0.048, 0.072, 0.056, 0.054, 2.0, "socks"),    # skin at the sock's top
	(0.376, 0.053, 0.077, 0.061, 0.059, 2.0, "socks"),    # the sock's turned top
	(0.340, 0.050, 0.068, 0.057, 0.055, 2.0, "accent"),   # band
	(0.316, 0.049, 0.064, 0.055, 0.053, 2.0, "socks"),
	(0.250, 0.046, 0.054, 0.050, 0.048, 2.0, "socks"),
	(0.196, 0.045, 0.052, 0.048, 0.046, 2.0, "boot"),     # the ankle, in the sock (the band below is the collar's ledge)
	(0.186, 0.055, 0.060, 0.058, 0.056, 2.0, "boot"),     # the boot's collar stands proud of the sock
	(0.166, 0.058, 0.063, 0.061, 0.059, 2.0, "boot"),     # the padded collar
	(0.148, 0.057, 0.064, 0.058, 0.056, 2.0, "boot"),     # collar into the heel counter
]
## Boot rings below the collar: (roll about X in degrees: 0 = horizontal
## ring, 90 = a section across the foot), centre (y, z), front (instep),
## back (heel / sole), outer, inner radius, squareness. Front and back
## turn with the roll: at 90 the front is the instep and the back the sole.
BOOT = [
	(0, (0.024, 0.128), 0.062, 0.068, 0.057, 0.055, 2.2),
	(35, (0.028, 0.070), 0.064, 0.100, 0.060, 0.057, 2.7),    # heel counter, rounder and fuller
	(75, (-0.040, 0.056), 0.056, 0.058, 0.060, 0.056, 2.9),   # instep, a taller throat
	(90, (-0.100, 0.048), 0.046, 0.048, 0.062, 0.058, 3.0),
	(90, (-0.160, 0.042), 0.039, 0.042, 0.064, 0.060, 2.9),   # ball of the foot, widest
	(90, (-0.215, 0.038), 0.035, 0.038, 0.059, 0.055, 2.7),
	(90, (-0.258, 0.034), 0.031, 0.034, 0.051, 0.048, 2.5),   # toe box, tall and round (the reference's is chunky)
	(90, (-0.284, 0.031), 0.024, 0.031, 0.039, 0.037, 2.2),
]
BOOT_TIP = (-0.300, 0.030)
## How far the lace strip stands off the instep.
LACE_LIFT = 0.006
## The sole stands this far out from the upper and up this high. Were
## 0.004 and 0.020 until the 2026-12-18 review: the boot read as a slipper,
## where the reference's has a thick sole edge and studs that show.
SOLE_LIP = 0.008
SOLE_TOP = 0.032
## The sole's underside is this high off the ground; the studs make up the
## difference (they used to hang below the ground plane, where the grass
## hid them, and the reference's studs stand clear of the turf).
SOLE_Z = 0.014
STUD_R = 0.0125
STUD_POS = ((-0.255, -0.021), (-0.255, 0.021), (-0.205, -0.037), (-0.205, 0.037), (-0.150, -0.041), (-0.150, 0.041),
	(0.058, -0.031), (0.058, 0.031), (0.098, -0.017), (0.098, 0.017))
LEG_SIDES = 16


def limb_frame(axis, hint=Vector((0.0, -1.0, 0.0))):
	axis = axis.normalized()
	f = (hint - axis * hint.dot(axis)).normalized()
	o = f.cross(axis).normalized()
	return f, o


def limb_point(c, f, o, phi, rf, rb, ro, ri, n):
	e = 2.0 / n
	t = math.radians(phi)
	cs, sn = math.cos(t), math.sin(t)
	a = sgnpow(cs, e) * (rf if cs >= 0 else rb)
	b = sgnpow(sn, e) * (ro if sn >= 0 else ri)
	return c + f * a + o * b


def loop_phis(points, c, f, o):
	out = []
	for p in points:
		d = p - c
		out.append(math.degrees(math.atan2(d.dot(o), d.dot(f))) % 360.0)
	return out


def even_phis(phis, t):
	"""Blend a loop's angles toward evenly spaced ones (same start and
	direction) by t."""
	n = len(phis)
	direction = 1.0 if angdiff(phis[1], phis[0]) > 0 else -1.0
	start = 0.0
	out = []
	for i, p in enumerate(phis):
		u = (start + direction * 360.0 * i / n) % 360.0
		out.append((p + angdiff(u, p) * t) % 360.0)
	return out


def leg_axis_at(z, J):
	h, k = J["upperleg.l"]
	k2, a = J["lowerleg.l"]
	if z >= k.z:
		t = (h.z - z) / (h.z - k.z)
		return h.lerp(k, t), (k - h).normalized()
	t = (k.z - z) / (k.z - a.z)
	return k.lerp(a, t), (a - k).normalized()


def build_leg_and_boot(P, J, crotch_ring):
	# The leg opening: the bottom trunk ring (front centre -> side -> back
	# centre) and the crotch vertices back to front.
	opening = list(crotch_ring)
	# The shorts' leg band follows the thigh a little (a quarter), off the
	# midline: all-pelvis here against a first leg ring that is three
	# quarters thigh stretched the inner thigh 6x in a kick. The midline
	# vertices stay all pelvis, being shared with the mirrored half.
	for i in crotch_ring:
		if P.co[i].x > 0.01:
			P.w[i] = mix(*[(b, 0.75 * w) for b, w in P.w[i].items()], ("upperleg.l", 0.25))
	for y, z in CROTCH:
		p = Vector((0.0, y, z))
		opening.append(P.v(p, {"pelvis": 1.0}, "crotch"))
	assert len(opening) == LEG_SIDES
	c0, ax0 = leg_axis_at(0.99, J)
	f0, o0 = limb_frame(ax0)
	phis0 = loop_phis([P.co[i] for i in opening], c0, f0, o0)
	if angdiff(phis0[1], phis0[0]) < 0:
		# Keep the loop running front -> outside -> back.
		pass
	prev = opening
	knee_z = J["lowerleg.l"][0].z
	for k, (z, rf, rb, ro, ri, n, slot) in enumerate(LEG):
		c, ax = leg_axis_at(z, J)
		f, o = limb_frame(ax)
		t = ramp(z, 0.95, 0.74)
		phis = even_phis(phis0, t)
		row = []
		for phi in phis:
			p = limb_point(c, f, o, phi, rf, rb, ro, ri, n)
			# The kneecap: a rounded block on the knee, with the tendon
			# above it and the tibial tuberosity below (the reference's
			# knees are the sharpest-drawn thing on the legs).
			dphi = abs(angdiff(phi, 0.0))
			if dphi < 34:
				cap = math.exp(-(((z - knee_z) / 0.022) ** 2)) * (1.0 - (dphi / 34.0) ** 2)
				p = p + f * 0.019 * cap
				if dphi < 20:
					p = p + f * 0.004 * math.exp(-(((z - (knee_z - 0.05)) / 0.016) ** 2))
			# The shin's flat front below the knee.
			if z < knee_z - 0.03 and z > 0.40 and abs(angdiff(phi, 0.0)) < 25:
				p = p - f * 0.004
			row.append(P.v(p, leg_w(p.z, J, phi), "leg"))
		upper_slot = LEG[k - 1][6] if k > 0 else "shorts"
		P.strip(prev, row, upper_slot)
		prev = row
	# The boot.
	ank = J["foot.l"][0]
	phis = [(i * 360.0 / LEG_SIDES) % 360.0 for i in range(LEG_SIDES)]
	direction = 1.0 if angdiff(even_phis(phis0, 1.0)[1], 0.0) > 0 else -1.0
	phis = [(direction * i * 360.0 / LEG_SIDES) % 360.0 for i in range(LEG_SIDES)]
	boot_rings = []
	for roll, (y, z), rf, rb, ro, ri, n in BOOT:
		a = math.radians(roll)
		t = Vector((0.0, -math.sin(a), -math.cos(a)))
		f = Vector((0.0, -math.cos(a), math.sin(a)))
		o = f.cross(t).normalized()
		c = Vector((ank.x, y, z))
		row = []
		for phi in phis:
			p = limb_point(c, f, o, phi, rf, rb, ro, ri, n)
			z_in = p.z
			if p.z < SOLE_Z:
				p.z = SOLE_Z
			if z_in < SOLE_TOP and roll > 0:
				# The sole's edge stands proud of the upper.
				d = Vector((p.x - c.x, 0.0, 0.0))
				p = p + d.normalized() * SOLE_LIP * (1.0 - max(z_in, 0.0) / SOLE_TOP) if d.length > 1e-6 else p
			w = mix(("lowerleg.l", ramp(p.z, 0.10, 0.20) * (1 - ramp(-p.y, 0.0, 0.05))), ("foot.l", 1.0))
			row.append(P.v(p, w, "boot"))
		boot_rings.append(row)
	P.strip(prev, boot_rings[0], "boot")
	for a, b in zip(boot_rings, boot_rings[1:]):
		P.strip(a, b, "boot")
	# Laces: a raised strip of grey (the studs' slot) up the instep, the
	# reference's laced boot. Columns -1, 0, +1 of the instep rings 2-5.
	lace_v = set()
	for r in (2, 3, 4, 5):
		for col in (LEG_SIDES - 1, 0, 1):
			vi = boot_rings[r][col]
			lace_v.add(vi)
			c_r = Vector((ank.x, P.co[vi].y, P.co[vi].z))
			P.co[vi] = P.co[vi] + Vector((0.0, 0.0, LACE_LIFT if col == 0 else LACE_LIFT * 0.4))
	for k, (idx, slot) in enumerate(P.faces):
		if slot == "boot" and all(i in lace_v for i in idx):
			P.faces[k] = (idx, "studs")
	tip = P.v(Vector((ank.x, BOOT_TIP[0], BOOT_TIP[1])), {"foot.l": 1.0}, "boot")
	last = boot_rings[-1]
	for i in range(LEG_SIDES):
		P.f((last[i], last[(i + 1) % LEG_SIDES], tip), "boot")
	# The sole: faces flat on the ground.
	for k, (idx, slot) in enumerate(P.faces):
		if slot == "boot" and all(P.co[i].z < SOLE_TOP + 0.002 for i in idx):
			P.faces[k] = (idx, "sole")
	# Studs: six on the forefoot's edge and four on the heel, standing on the ground.
	for (y, dx) in STUD_POS:
		stud(P, Vector((ank.x + dx, y, SOLE_Z)))


def stud(P, c):
	"""A six-sided tapered stud from the sole (at c.z) down to the ground."""
	r = STUD_R
	angs = [2 * math.pi * k / 6 for k in range(6)]
	top = [P.v(Vector((c.x + math.cos(a) * r, c.y + math.sin(a) * r, c.z + 0.001)), {"foot.l": 1.0}, "stud") for a in angs]
	bot = [P.v(Vector((c.x + math.cos(a) * r * 0.62, c.y + math.sin(a) * r * 0.62, 0.0)), {"foot.l": 1.0}, "stud") for a in angs]
	P.strip(top, bot, "studs")
	P.f(list(reversed(bot)), "studs")


# ── arms and hands ─────────────────────────────────────────────────────

## Arm rings: (s = distance along the arm from the shoulder joint; past
## the elbow it runs on down the forearm), front, back, outer (lateral),
## inner (medial) radius, squareness. The first two blend from the
## opening's own shape (ARM_BLEND).
ARM = [
	(-0.045, 0.066, 0.070, 0.080, 0.058, 1.9),
	(0.000, 0.074, 0.078, 0.097, 0.060, 1.9),     # over the joint: the deltoid's dome
	(0.050, 0.073, 0.075, 0.100, 0.062, 1.9),
	(0.100, 0.070, 0.070, 0.092, 0.060, 1.95),
	(0.150, 0.067, 0.065, 0.078, 0.058, 2.0),     # deltoid insertion
	(0.200, 0.072, 0.064, 0.072, 0.060, 2.0),     # biceps
	(0.255, 0.068, 0.062, 0.067, 0.058, 2.0),
	(0.300, 0.054, 0.056, 0.058, 0.054, 2.0),     # above the elbow
	(0.345, 0.049, 0.057, 0.055, 0.050, 2.0),     # elbow (olecranon behind)
	(0.380, 0.058, 0.055, 0.062, 0.056, 2.0),     # below the elbow
	(0.425, 0.062, 0.056, 0.067, 0.058, 2.0),     # forearm
	(0.490, 0.050, 0.046, 0.052, 0.046, 2.0),
	(0.555, 0.038, 0.036, 0.038, 0.034, 2.0),
	(0.598, 0.031, 0.029, 0.030, 0.027, 2.2),     # wrist
]
ARM_BLEND = {0: 0.45, 1: 0.80}
## Arm muscles, as radial pushes in the arm's own terms: (s, angle round
## the arm (0 front, 90 outside, 180 back), width along, width round,
## amount m). The sculpt pass for the arms.
ARM_MUSCLES = [
	(0.200, 0.0, 0.055, 45.0, 0.011),     # biceps peak
	(0.160, 180.0, 0.070, 50.0, 0.007),   # triceps, long head
	(0.050, 35.0, 0.040, 30.0, 0.006),    # deltoid, front head
	(0.050, 150.0, 0.040, 30.0, 0.006),   # deltoid, back head
	(0.110, 90.0, 0.035, 35.0, -0.004),   # the groove under the deltoid
	(0.420, 50.0, 0.050, 50.0, 0.007),    # brachioradialis and the extensors
	(0.440, 270.0, 0.050, 40.0, 0.004),   # flexors
]
ARM_SIDES = 12
## The binding round the arm opening: a band this far out from the hole.
ARMHOLE_BIND = 0.010


def arm_axis_at(s, J):
	sj, el = J["upperarm.l"]
	_, wr = J["lowerarm.l"]
	Lu = (el - sj).length
	au = (el - sj).normalized()
	al = (wr - el).normalized()
	if s <= Lu:
		c = sj + au * s
		# Near the elbow the frame turns toward the forearm's.
		t = ramp(s, Lu - 0.05, Lu + 0.05)
		return c, (au.lerp(al, t)).normalized()
	t = ramp(s, Lu - 0.05, Lu + 0.05)
	return el + al * (s - Lu), (au.lerp(al, t)).normalized()


def build_arm_and_hand(P, J, hole):
	sj, el = J["upperarm.l"]
	Lu = (el - sj).length
	J["wrist_s"] = Lu + (J["lowerarm.l"][1] - J["lowerarm.l"][0]).length
	f0, o0 = limb_frame((el - sj))
	centroid = sum((P.co[i] for i in hole), Vector()) / len(hole)
	phis0 = loop_phis([P.co[i] for i in hole], centroid, f0, o0)
	# The binding: the hole pushed out along the arm's axis a little.
	axis0 = (el - sj).normalized()
	bind = []
	for i in hole:
		p = P.co[i]
		q = p + (p - centroid).normalized() * 0.004 + axis0 * ARMHOLE_BIND
		# A fifth of the way to the arm's first ring: the band is 1 cm
		# wide, so a hard step from trunk to arm weights here stretches it
		# 3x when the arm swings.
		first = arm_w(ARM[0][0], J, Lu)
		bind.append(P.v(q, mix(*[(b, 0.8 * w) for b, w in P.w[i].items()],
			*[(b, 0.2 * w) for b, w in first.items()]), "arm"))
	P.strip(hole, bind, BINDING_SLOT)
	prev = bind
	for k, (s, rf, rb, ro, ri, n) in enumerate(ARM):
		c, ax = arm_axis_at(s, J)
		f, o = limb_frame(ax)
		t = ramp(s, 0.0, 0.25)
		phis = even_phis(phis0, t)
		row = []
		for j, phi in enumerate(phis):
			p = limb_point(c, f, o, phi, rf, rb, ro, ri, n)
			push = sum(a * math.exp(-((s - s0) / ws) ** 2 - (angdiff(phi, p0) / wp) ** 2)
				for s0, p0, ws, wp, a in ARM_MUSCLES)
			if push:
				d = p - c
				d = d - ax * d.dot(ax)
				p = p + d.normalized() * push
			if k in ARM_BLEND:
				p = P.co[hole[j]].lerp(p, ARM_BLEND[k])
			w = arm_w(s, J, Lu)
			if k in ARM_BLEND:
				# The dome's first rings lean on the hole's weights as they
				# lean on its shape.
				q = ARM_BLEND[k]
				w = mix(*[(b, (1 - q) * x) for b, x in P.w[hole[j]].items()], *[(b, q * x) for b, x in w.items()])
			row.append(P.v(p, w, "arm"))
		P.strip(prev, row, "skin")
		prev = row
	build_hand(P, J, prev, phis)


## The hand, in the hand bone's frame (front = thumb side, out = back of
## the hand). Palm rings: (distance from the wrist, half width front to
## back, half thickness).
PALM = [(0.026, 0.047, 0.021), (0.066, 0.055, 0.020), (0.104, 0.055, 0.016)]
## Fingers, index to little: (length of each phalanx, curl per joint in
## degrees, half width, half thickness). A relaxed hand's curl, more toward
## the little finger: there are no finger bones, so this is the hand in every
## clip. The first cut (10-28 degrees) read as an open claw beside the hip
## (2026-12-18 review).
FINGERS = [
	((0.046, 0.030, 0.025), (24, 38, 24), 0.0124, 0.0113),
	((0.051, 0.033, 0.027), (28, 42, 26), 0.0130, 0.0113),
	((0.047, 0.031, 0.026), (32, 46, 28), 0.0124, 0.0108),
	((0.037, 0.024, 0.022), (36, 50, 30), 0.0108, 0.0097),
]
THUMB = ((0.037, 0.033, 0.028), 0.0135, 0.0124)


def build_hand(P, J, wrist, wrist_phis):
	h0, h1 = J["hand.l"]
	ax = (h1 - h0).normalized()
	f, o = limb_frame(ax)
	W = {"hand.l": 1.0}
	# The wrist ring's angles are evenly spaced from 0 by now, so its 12
	# vertices are 5 on the back of the hand, one on the little finger's
	# side, 5 on the palm and one on the thumb's side (see the header).
	order = sorted(range(ARM_SIDES), key=lambda j: wrist_phis[j] % 360.0)
	assert abs(angdiff(wrist_phis[order[0]], 0.0)) < 1.0, wrist_phis
	rings = []
	for d, hw, ht in PALM:
		c = h0 + ax * d
		row = [None] * ARM_SIDES
		for j in range(ARM_SIDES):
			phi = wrist_phis[j] % 360.0
			# Rectangle: 0 thumb side, 30..150 back, 180 little side, 210..330 palm.
			if phi < 1 or phi > 359:
				a, b = hw, 0.0
			elif abs(phi - 180) < 1:
				a, b = -hw, 0.0
			elif phi < 180:
				a, b = hw * (1 - (phi - 30) / 60.0), ht
			else:
				a, b = hw * ((phi - 210) / 60.0 - 1), -ht
			# Round the corners a touch, a hand isn't a box.
			if abs(abs(a) - hw) < 1e-6 and b != 0.0:
				a *= 0.92
			row[j] = P.v(c + f * a + o * b, W, "hand")
		rings.append(row)
	P.strip(wrist, rings[0], "skin")
	# The thumb comes out of the palm's thumb side between rings 0 and 1.
	k_front = [j for j in range(ARM_SIDES) if abs(angdiff(wrist_phis[j], 0)) < 1][0]
	k_up = [j for j in range(ARM_SIDES) if abs(angdiff(wrist_phis[j], 30)) < 1][0]
	k_dn = [j for j in range(ARM_SIDES) if abs(angdiff(wrist_phis[j], 330)) < 1][0]
	skip = set()
	for i in range(ARM_SIDES):
		jj = (i + 1) % ARM_SIDES
		if {i, jj} <= {k_front, k_up, k_dn}:
			skip.add(i)
	P.strip(rings[0], rings[1], "skin", skip=skip)
	P.strip(rings[1], rings[2], "skin")
	thumb_loop = [rings[0][k_dn], rings[0][k_front], rings[0][k_up], rings[1][k_up], rings[1][k_front], rings[1][k_dn]]
	# A relaxed thumb lies down beside the index finger, a little in front
	# of the palm.
	tdir = (ax * 0.90 + f * 0.20 - o * 0.40).normalized()
	extrude_digit(P, thumb_loop, tdir, THUMB[0], (8, 14, 10), THUMB[1], THUMB[2], -o, W)
	# The knuckle cap: 3 vertices down the middle split the end ring into
	# four columns of two quads, one column per finger.
	end = rings[2]
	by = {round(wrist_phis[j] % 360.0): end[j] for j in range(ARM_SIDES)}
	back = [by[30], by[60], by[90], by[120], by[150]]
	palm = [by[330], by[300], by[270], by[240], by[210]]
	cK = h0 + ax * PALM[2][0]
	hw = PALM[2][1]
	mid = [by[0]] + [P.v(cK + f * hw * (1 - 0.5 * k), W, "hand") for k in (1, 2, 3)] + [by[180]]
	for k, (lens, curl, fw, ft) in enumerate(FINGERS):
		loop = [back[k], back[k + 1], mid[k + 1], palm[k + 1], palm[k], mid[k]]
		extrude_digit(P, loop, ax, lens, curl, fw, ft, -o, W)


def extrude_digit(P, loop, direction, lengths, curls, hw, ht, palm_dir, W):
	"""A finger (or thumb) from a six-vertex loop on the hand: rings at
	each knuckle, bending toward the palm by `curls`, closed at the tip."""
	c = sum((P.co[i] for i in loop), Vector()) / len(loop)
	d = direction.normalized()
	side = palm_dir.cross(d).normalized()
	up = d.cross(side).normalized()           # toward the back of the finger
	prev = loop
	for k, (L, cu) in enumerate(zip(lengths, curls)):
		# About palm x d, a negative turn takes d toward the palm.
		rot = Matrix.Rotation(-math.radians(cu), 3, side)
		d = (rot @ d).normalized()
		up = (rot @ up).normalized()
		c = c + d * L
		taper = 1.0 - 0.10 * k
		row = []
		for phi in range(0, 360, 60):
			t = math.radians(phi + 30)
			p = c + side * math.cos(t) * hw * taper + up * math.sin(t) * ht * taper
			row.append(P.v(p, W, "hand"))
		# Match the loop's own winding: start where loop[0] is nearest.
		best = min(range(6), key=lambda r: (P.co[row[r]] - P.co[prev[0]]).length
			+ (P.co[row[(r + 1) % 6]] - P.co[prev[1]]).length)
		row = row[best:] + row[:best]
		if (P.co[row[1]] - P.co[prev[1]]).length > (P.co[row[-1]] - P.co[prev[1]]).length:
			row = [row[0]] + list(reversed(row[1:]))
		P.strip(prev, row, "skin")
		prev = row
	tip = P.v(c + d * hw * 0.8, W, "hand")
	for i in range(6):
		P.f((prev[i], prev[(i + 1) % 6], tip), "skin")


# ── face details, ears and hair (separate islands, rigid to the head) ──

def head_surface_y(P, x, z, front=True):
	"""The head's surface (front or back) at (x, z), to sit a detail on:
	each ring's vertex nearest in x, then a straight line in z between the
	two rings that bracket z (the face slopes 5 mm over a lip's height, so one
	nearest vertex left lips buried at one end)."""
	rows = {}
	for i, t in enumerate(P.tag):
		if not t.startswith("trunk:") or P.co[i].z < 1.88:
			continue
		p = P.co[i]
		if (p.y < 0) != front:
			continue
		k = t
		if k not in rows or abs(p.x - x) < abs(rows[k].x - x):
			rows[k] = p
	pts = sorted(((p.z, p.y) for p in rows.values()))
	for (z0, y0), (z1, y1) in zip(pts, pts[1:]):
		if z0 <= z <= z1 and z1 > z0:
			return lerp(y0, y1, (z - z0) / (z1 - z0))
	return min(pts, key=lambda q: abs(q[0] - z))[1]


def add_patch(P, centre, half_w, half_h, slot, normal_y=-1.0, segments=8, bulge=0.0):
	"""A flat almond (eye, brow, mouth) facing -Y, a fan round its centre."""
	W = {"head": 1.0}
	ring = []
	for k in range(segments):
		a = 2 * math.pi * k / segments
		ring.append(P.v(centre + Vector((math.cos(a) * half_w, 0.0, math.sin(a) * half_h * (1.0 - 0.35 * abs(math.cos(a))))), W, "face"))
	cv = P.v(centre + Vector((0.0, -bulge, 0.0)), W, "face")
	for k in range(segments):
		P.f((ring[k], ring[(k + 1) % segments], cv), slot)
	return ring


## The eyes, irises and brows were a size smaller until the 2026-12-18
## review: at game distance the face read as blank beside the reference's
## dark eyes and heavy brows.
EYE = (0.036, 2.034)          # centre (x, z)
EYE_SIZE = (0.0170, 0.0072)
IRIS_SIZE = (0.0074, 0.0064)
BROW = (0.038, 2.055, 0.024, 0.0074)
MOUTH = (0.0, 1.945, 0.025, 0.0030)
## Where the nostrils sit (x, z).
NOSTRIL = (0.0085, 1.9725)


def build_face(P):
	x, z = EYE
	y = head_surface_y(P, x, z) - 0.0015
	add_patch(P, Vector((x, y, z)), EYE_SIZE[0], EYE_SIZE[1], "eyewhite", bulge=0.001)
	add_patch(P, Vector((x + 0.001, y - 0.0015, z - 0.0004)), IRIS_SIZE[0], IRIS_SIZE[1], "eyes", segments=6, bulge=0.001)
	bx, bz, bw, bh = BROW
	by = head_surface_y(P, bx, bz) - 0.002
	add_patch(P, Vector((bx, by, bz)), bw, bh, "hair", segments=8, bulge=0.002)
	# Lids: a skin-dark crescent over each eye (the upper lid covers the top
	# of the white, so the eye isn't staring) and a thin lower lid line.
	ex, ez = EYE
	ey = head_surface_y(P, ex, ez) - 0.0030
	add_patch(P, Vector((ex, ey, ez + EYE_SIZE[1] * 0.78)), EYE_SIZE[0] * 1.10, 0.0036, "mouth", segments=8, bulge=0.0012)
	add_patch(P, Vector((ex, ey + 0.0006, ez - EYE_SIZE[1] * 1.05)), EYE_SIZE[0] * 0.85, 0.0016, "mouth", segments=6, bulge=0.0008)
	# Nostrils: two dark patches under the nose's tip.
	nx, nz = NOSTRIL
	ny = head_surface_y(P, 0.0, nz) - 0.0015
	add_patch(P, Vector((nx, ny, nz)), 0.0042, 0.0026, "eyes", segments=6, bulge=0.0)
	# Lips. Half a mouth (the mirror makes the other half); the outlines run
	# from the middle to the corner, the line between them is dark. The
	# upper lip has a cupid's bow, the lower lip is fuller.
	mx, mz, mw, mh = MOUTH
	my = head_surface_y(P, 0.012, mz) - 0.0018
	W = {"head": 1.0}

	def lip(points, slot, lift=0.0016):
		ids = [P.v(Vector((x, head_surface_y(P, x, mz + dz) - lift + back, mz + dz)), W, "face") for x, dz, back in points]
		P.f(ids, slot)

	half = mw
	lip([(0.0, 0.0006, 0.0), (half, 0.0006, 0.0030), (half * 0.78, 0.0056, 0.0022),
		(half * 0.34, 0.0102, 0.0006), (0.0, 0.0088, 0.0)], "mouth")
	lip([(0.0, -0.0006, 0.0), (0.0, -0.0102, 0.0), (half * 0.50, -0.0096, 0.0006),
		(half * 0.86, -0.0052, 0.0022), (half, -0.0006, 0.0030)], "mouth")
	# The line between the lips, a hair thick (a hair more proud of the lips).
	lip([(0.0, 0.0006, -0.0004), (half * 1.02, 0.0006, 0.0028), (half * 1.02, -0.0006, 0.0028), (0.0, -0.0006, -0.0004)], "eyes", lift=0.0021)


def build_ear(P):
	"""A C-shaped ear: a short loft of an elongated ring, tilted back."""
	W = {"head": 1.0}
	c = Vector((0.102, 0.022, 2.008))
	rows = []
	for k, (dx, s) in enumerate(((-0.008, 0.80), (0.006, 1.0), (0.015, 0.85))):
		row = []
		for j in range(8):
			a = 2 * math.pi * j / 8
			p = c + Vector((dx, math.cos(a) * 0.020 * s, math.sin(a) * 0.033 * s))
			# Lean the ear's top back.
			p = c + Matrix.Rotation(math.radians(-12), 3, 'X') @ (p - c)
			row.append(P.v(p, W, "ear"))
		rows.append(row)
	for a, b in zip(rows, rows[1:]):
		P.strip(a, b, "skin")
	# Close the outer face (the concha's dish reads as a darker centre in
	# flat shading because it faces out).
	cv = P.v(c + Vector((0.010, 0.002, 0.0)), W, "ear")
	for j in range(8):
		P.f((rows[-1][j], rows[-1][(j + 1) % 8], cv), "skin")
	# Cap the base too, inside the head, so the ear is a closed shell and
	# the body has no open edges outside the face's flat patches.
	cb = P.v(c + Vector((-0.008, 0.0, 0.0)), W, "ear")
	for j in range(8):
		P.f((rows[0][(j + 1) % 8], rows[0][j], cb), "skin")


## The hairline: (column angle, z) round the head; the hair covers the
## head above it. Thickness on top, less at the sides and back.
## The sideburn stops at the top of the ear and the ear stands clear of the
## hair (it was covered until 2026-12-24); behind it the hair drops to the nape.
HAIRLINE = [(0, 2.120), (14, 2.123), (27, 2.116), (40, 2.108), (46, 2.100), (52, 2.074), (62, 2.052), (72, 2.056),
	(88, 2.064), (100, 2.062), (112, 2.040), (125, 2.000), (140, 1.962), (160, 1.935), (180, 1.925)]
HAIR_TOP = 0.028
HAIR_SIDE = 0.009
## The back and sides are fuller than the scalp's shell (the reference's crop
## stands off the head at the nape and behind the ears).
HAIR_BACK = 0.016


def hairline(deg):
	for (a0, z0), (a1, z1) in zip(HAIRLINE, HAIRLINE[1:]):
		if a0 <= deg <= a1:
			return lerp(z0, z1, (deg - a0) / (a1 - a0))
	return HAIRLINE[-1][1]


def build_hair(H, P, trunk):
	"""A shell over the head above the hairline, a separate object (slot
	hair). Each head vertex is pushed out by a thickness that grows from 0
	at the hairline, so the shell's edge sits on the scalp with no gap;
	the top rows get a little tuft noise (the reference's textured crop)."""
	idx = trunk["idx"]
	names = trunk["names"]
	start = names.index("jaw")
	rows = []
	live = []
	for k in range(start, len(idx)):
		name = names[k]
		row = []
		lv = []
		for c, vi in enumerate(idx[k]):
			p = P.co[vi]
			deg = HEAD_ANGLES[c]
			above = p.z - hairline(deg)
			if above < -0.004 and k + 1 < len(idx):
				# Below the hairline: if the row above clears it, slide this
				# vertex up the scalp to the hairline so the shell's edge
				# follows the curve and not the rows' steps.
				pu = P.co[idx[k + 1][c]]
				zh = hairline(deg)
				if pu.z > zh + 0.002:
					p = p.lerp(pu, (zh - p.z) / (pu.z - p.z))
					above = 0.0
			lv.append(above >= -0.004)
			yc = 0.008
			out = Vector((p.x, p.y - yc, p.z - 2.02)).normalized()
			if above < -0.004:
				thick = -0.002
			else:
				thick = lerp(HAIR_SIDE, HAIR_TOP, ramp(p.z, 2.06, 2.15)) * ramp(above, -0.004, 0.035)
				if deg >= 88:
					thick = max(thick, lerp(HAIR_SIDE, HAIR_BACK, ramp(deg, 88, 130)) * ramp(above, -0.004, 0.030))
				# Tufts: alternate columns and rows up, more toward the front top.
				if p.z > 2.10:
					thick += 0.004 * ((c + k) % 2) * ramp(p.z, 2.10, 2.15)
				# The front lifts a little (the quiff), up rather than out.
				if c <= 4 and p.z > 2.10:
					thick += 0.008 * ramp(p.z, 2.09, 2.14)
			q = p + out * thick
			if c <= 5 and p.z > 2.09 and above >= -0.004:
				# The quiff stands up and a little forward off the brow.
				q = q + Vector((0.0, -0.004, 0.014)) * ramp(p.z, 2.09, 2.13)
			if c in (0, len(idx[k]) - 1):
				q.x = 0.0
			row.append(H.v(q, {"head": 1.0}, "hair"))
		rows.append(row)
		live.append(lv)
	pole = H.v(Vector(HEAD_TOP) + Vector((0.0, 0.0, HAIR_TOP)), {"head": 1.0}, "hair")
	for k in range(len(rows) - 1):
		a, b = rows[k], rows[k + 1]
		for c in range(len(a) - 1):
			# Keep only faces above the hairline (some at the temples are cut).
			if not (live[k][c] or live[k][c + 1] or live[k + 1][c] or live[k + 1][c + 1]):
				continue
			H.f((a[c], a[c + 1], b[c + 1], b[c]), "hair")
	for c in range(len(rows[-1]) - 1):
		H.f((rows[-1][c], rows[-1][c + 1], pole), "hair")
	# Tufts: low three-sided spikes over the top, leaning back and out,
	# for the reference's textured crop. Rows and columns alternate so
	# the mirror doesn't line them up in pairs.
	for k, row in enumerate(rows):
		for c, vi in enumerate(row):
			p = H.co[vi]
			if p.z < 2.108 or (c + k) % 2 or c == 0:
				continue
			out = Vector((p.x, p.y - 0.008, p.z - 2.04)).normalized()
			# Swept back and low: taller, narrower ones stood up like thorns
			# (2026-12-18 review); the reference's crop is textured, not spiked.
			tip_dir = (out + Vector((0.0, 0.95, 0.10))).normalized()
			h = 0.009 + 0.006 * ((c * 7 + k * 3) % 3) / 2.0
			r = 0.022
			side = out.cross(Vector((0.0, 0.0, 1.0)))
			side = side.normalized() if side.length > 1e-6 else Vector((1.0, 0.0, 0.0))
			fwd = side.cross(out).normalized()
			base = [H.v(p + (side * math.cos(a) + fwd * math.sin(a)) * r - out * 0.003, {"head": 1.0}, "tuft")
				for a in (0.0, 2.094, 4.189)]
			tip = H.v(p + tip_dir * h, {"head": 1.0}, "tuft")
			for i in range(3):
				# The base runs counter-clockwise seen from inside the head, so
				# the other way round for the face to look out (they were
				# culled, leaving holes, until 2026-12-23).
				H.f((base[(i + 1) % 3], base[i], tip), "hair")


# ── objects ────────────────────────────────────────────────────────────

def srgb_to_linear(c):
	return tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c)


def kit_material():
	"""The one material. Its base colour is the per-face preview colour
	("Col"), with the sash drawn per pixel from the Slot UV the way
	player_kit.gdshader draws it, so Blender's renders show a crisp band.
	The game replaces the whole material with its shader."""
	m = bpy.data.materials.get(MATERIAL) or bpy.data.materials.new(MATERIAL)
	m.use_nodes = True
	nt = m.node_tree
	for n in list(nt.nodes):
		if n.type not in ('BSDF_PRINCIPLED', 'OUTPUT_MATERIAL'):
			nt.nodes.remove(n)
	bsdf = nt.nodes.get("Principled BSDF")
	col = nt.nodes.new("ShaderNodeVertexColor")
	col.name = "Slot colour"
	col.layer_name = "Col"
	uv = nt.nodes.new("ShaderNodeUVMap")
	uv.uv_map = "Slot"
	sep = nt.nodes.new("ShaderNodeSeparateXYZ")
	nt.links.new(uv.outputs["UV"], sep.inputs[0])

	def math(op, a, b):
		n = nt.nodes.new("ShaderNodeMath")
		n.operation = op
		for k, x in enumerate((a, b)):
			if isinstance(x, float):
				n.inputs[k].default_value = x
			else:
				nt.links.new(x, n.inputs[k])
		return n.outputs[0]

	jersey = math('MULTIPLY', math('GREATER_THAN', sep.outputs["X"], 1.0), math('LESS_THAN', sep.outputs["X"], 3.0))
	band = math('LESS_THAN', math('ABSOLUTE', math('SUBTRACT', sep.outputs["Y"], SASH_UV_BASE), 0.0), SASH_HALF_WIDTH)
	mix = nt.nodes.new("ShaderNodeMix")
	mix.data_type = 'RGBA'
	nt.links.new(math('MULTIPLY', jersey, band), mix.inputs["Factor"])
	nt.links.new(col.outputs["Color"], mix.inputs["A"])
	a = srgb_to_linear(PREVIEW["accent"])
	mix.inputs["B"].default_value = (a[0], a[1], a[2], 1.0)
	if bsdf is not None:
		nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
		bsdf.inputs["Roughness"].default_value = 0.8
	return m


def make_half_object(name, part, arm, collection):
	old = bpy.data.objects.get(name)
	if old is not None:
		me_old = old.data
		bpy.data.objects.remove(old, do_unlink=True)
		bpy.data.meshes.remove(me_old)
	me = bpy.data.meshes.new(name)
	me.from_pydata([tuple(c) for c in part.co], [], [f for f, _ in part.faces])
	attr = me.attributes.new("slot_id", 'INT', 'FACE')
	for i, (_, slot) in enumerate(part.faces):
		attr.data[i].value = SLOTS[slot]
	me.validate()
	me.update()
	me.materials.append(kit_material())
	ob = bpy.data.objects.new(name, me)
	collection.objects.link(ob)
	ob.parent = arm
	groups = {}
	for i, w in enumerate(part.w):
		for b, x in w.items():
			vg = groups.get(b) or ob.vertex_groups.new(name=b)
			groups[b] = vg
			vg.add([i], x, 'REPLACE')
	# The other half: every name ending .l has a .r twin to mirror into.
	for b in list(groups):
		if b.endswith(".l") and ob.vertex_groups.get(b[:-2] + ".r") is None:
			ob.vertex_groups.new(name=b[:-2] + ".r")
	mir = ob.modifiers.new("Mirror", 'MIRROR')
	mir.use_axis = (True, False, False)
	mir.use_clip = True
	mir.use_mirror_merge = True
	mir.merge_threshold = 0.0005
	mir.use_mirror_vertex_groups = True
	mod = ob.modifiers.new("Armature", 'ARMATURE')
	mod.object = arm
	return ob


def full_object(half, name, collection):
	"""The half with its mirror applied: the mesh that's rigged, checked and
	exported. Kit UVs and colours go on here (the sash isn't symmetric)."""
	old = bpy.data.objects.get(name)
	if old is not None:
		me_old = old.data
		bpy.data.objects.remove(old, do_unlink=True)
		bpy.data.meshes.remove(me_old)
	dg = bpy.context.evaluated_depsgraph_get()
	# Evaluate the mirror only: the armature would bake the current pose.
	arm_mod = half.modifiers["Armature"]
	arm_mod.show_viewport = False
	dg.update()
	ev = half.evaluated_get(dg)
	me = bpy.data.meshes.new_from_object(ev, preserve_all_data_layers=True, depsgraph=dg)
	arm_mod.show_viewport = True
	me.name = name
	ob = bpy.data.objects.new(name, me)
	collection.objects.link(ob)
	ob.parent = half.parent
	for vg in half.vertex_groups:
		if ob.vertex_groups.get(vg.name) is None:
			ob.vertex_groups.new(name=vg.name)
	bm = bmesh.new()
	bm.from_mesh(me)
	bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
	# The face's flat patches (eyes, brows, mouth) are open discs: they
	# face forward whatever the recalculation decided.
	lay = bm.faces.layers.int.get("slot_id")
	if lay is not None:
		flat = {SLOTS["eyewhite"], SLOTS["eyes"], SLOTS["mouth"]}
		for f in bm.faces:
			if (f[lay] in flat or (f[lay] == SLOTS["hair"] and f.calc_center_median().z < 2.07
						and f.calc_center_median().y < 0.02)) and f.normal.y > 0:
				f.normal_flip()
	bm.to_mesh(me)
	bm.free()
	mod = ob.modifiers.new("Armature", 'ARMATURE')
	mod.object = half.parent
	paint_kit(me)
	return ob


def sash_v(p):
	(x0, z0), (x1, z1) = SASH_TOP, SASH_BOTTOM
	d = Vector((x1 - x0, z1 - z0)).normalized()
	return SASH_UV_BASE + (p.x - x0) * d.y - (p.z - z0) * d.x


def number_uv(p):
	(cx, cz), (w, h) = NUMBER_CENTRE, NUMBER_SIZE
	return ((cx + w * 0.5 - p.x) / w, (p.z - (cz - h * 0.5)) / h)


def paint_kit(me):
	slot = me.attributes["slot_id"]
	if NUMBER:
		for poly in me.polygons:
			c = poly.center
			(cx, cz), (w, h) = NUMBER_CENTRE, NUMBER_SIZE
			if slot.data[poly.index].value == SLOTS["jersey"] and c.y > 0.05 and abs(c.x - cx) < w * 0.5 and abs(c.z - cz) < h * 0.5:
				slot.data[poly.index].value = SLOTS["number"]
	for uv in list(me.uv_layers):
		me.uv_layers.remove(uv)
	uv_num = me.uv_layers.new(name="UVMap")
	uv_slot = me.uv_layers.new(name="Slot")
	col = me.color_attributes.get("Col") or me.color_attributes.new("Col", 'FLOAT_COLOR', 'CORNER')
	names = {v: k for k, v in SLOTS.items()}
	sash_ids = {SLOTS["jersey"], SLOTS["number"]}
	accent = srgb_to_linear(PREVIEW["accent"])
	for poly in me.polygons:
		poly.use_smooth = False
		sid = slot.data[poly.index].value
		rgb = srgb_to_linear(PREVIEW[names[sid]])
		# Preview colour per face (crisp facets); the material draws the
		# sash per pixel from the Slot UV, as the game's shader does.
		c = rgb
		for li in poly.loop_indices:
			p = me.vertices[me.loops[li].vertex_index].co
			sv = sash_v(p)
			uv_slot.data[li].uv = (sid + 0.5, sv if sid in sash_ids else 0.5)
			uv_num.data[li].uv = number_uv(p) if sid == SLOTS["number"] else (0.0, 0.0)
			col.data[li].color = (c[0], c[1], c[2], 1.0)
	me.uv_layers.active = uv_num
	uv_num.active_render = True
	me.color_attributes.active_color = col


def modelling_collection():
	col = bpy.data.collections.get("Modelling")
	if col is None:
		col = bpy.data.collections.new("Modelling")
		bpy.context.scene.collection.children.link(col)
	return col


def build():
	J = joints()
	arm = bpy.data.objects[ARMATURE]
	P = Part()
	trunk = build_trunk_and_head(P, J)
	n_trunk = len(P.co)
	build_leg_and_boot(P, J, trunk["crotch"])
	n_leg = len(P.co)
	build_arm_and_hand(P, J, trunk["hole"])
	n_arm = len(P.co)
	# Sculpt: trunk pushes along the ring's outward direction; limbs along
	# their own radial direction from the bone.
	mask = [i < n_trunk and P.tag[i].startswith("trunk:") and P.co[i].z < 1.80 for i in range(len(P.co))]
	sculpt(P, "trunk", mask)
	leg_dirs = [None] * len(P.co)
	for i in range(n_trunk, n_leg):
		if P.tag[i] == "leg":
			c, ax = leg_axis_at(P.co[i].z, J)
			d = P.co[i] - c
			d = d - ax * d.dot(ax)
			leg_dirs[i] = d.normalized() if d.length > 1e-6 else Vector()
	sculpt(P, "leg", leg_dirs)
	facet_noise(P, J)
	build_face(P)
	build_ear(P)
	H = Part()
	build_hair(H, P, trunk)

	model = modelling_collection()
	char = bpy.data.collections["Character"]
	half = make_half_object(PREFIX + "Body_Half", P, arm, model)
	hair_half = make_half_object(PREFIX + "Hair_Half", H, arm, model)
	body = full_object(half, PREFIX + "Body", char)
	hair = full_object(hair_half, PREFIX + "Hair", char)
	half.hide_set(True)
	hair_half.hide_set(True)
	half.hide_render = True
	hair_half.hide_render = True
	return {"verts": len(body.data.vertices), "tris": sum(len(p.vertices) - 2 for p in body.data.polygons)
		+ sum(len(p.vertices) - 2 for p in hair.data.polygons), "parts": (n_trunk, n_leg - n_trunk, n_arm - n_leg)}


if __name__ == "__main__":
	print("build_9thbuild_mesh:", build())
	argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	if "--save" in argv:
		bpy.ops.wm.save_mainfile()
