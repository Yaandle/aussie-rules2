"""What Build 10's scripts share: the joints, the hand layout and the
signed-distance anatomy library. See docs/BUILD10_MODEL.md.

Blender's axes throughout: +X the body's left, -Y forward, +Z up, metres.
"""

import math

import numpy as np
from mathutils import Matrix, Vector

## Soles to the top of the hair, as Builds 8 and 9, so the hitbox holds.
HEIGHT = 2.20

## Joint positions (left side; the right mirrors). ~7.8 heads: a smaller,
## truer head than Build 9's, and the length that frees goes into the legs.
JOINTS = {
	"pelvis": Vector((0.0, 0.020, 1.130)),
	"spine1": Vector((0.0, -0.005, 1.330)),
	"spine2": Vector((0.0, 0.0, 1.570)),
	"neck": Vector((0.0, 0.006, 1.805)),
	"head": Vector((0.0, 0.004, 1.915)),
	"head_tip": Vector((0.0, 0.004, 2.165)),
	"shoulder.l": Vector((0.075, 0.0, 1.765)),
	"upperarm.l": Vector((0.232, 0.0, 1.725)),
	"upperleg.l": Vector((0.112, 0.0, 1.085)),
}
LENGTHS = {
	"upperarm.l": 0.355,
	"lowerarm.l": 0.285,
	"hand.l": 0.115,
	"upperleg.l": 0.470,
	"foot.l": 0.250,
}
ANKLE_Z = 0.100

FINGERS = ("index", "middle", "ring", "pinky")
## Per finger: offset across the palm toward the thumb, knuckle distance from
## the wrist, three phalanges, radius at the knuckle and at the tip, splay
## toward the thumb (radians), and the resting curl of each joint (degrees).
## The curl is modelled in, so an idle hand hangs like a hand.
FINGER = {
	"index": {"t": 0.0335, "d": 0.112, "len": (0.043, 0.027, 0.024), "r": (0.0120, 0.0092), "splay": 0.070, "curl": (9, 13, 9)},
	"middle": {"t": 0.0110, "d": 0.117, "len": (0.049, 0.031, 0.025), "r": (0.0123, 0.0094), "splay": 0.004, "curl": (11, 16, 10)},
	"ring": {"t": -0.0110, "d": 0.113, "len": (0.046, 0.029, 0.024), "r": (0.0117, 0.0090), "splay": -0.062, "curl": (13, 18, 11)},
	"pinky": {"t": -0.0325, "d": 0.103, "len": (0.037, 0.023, 0.022), "r": (0.0104, 0.0082), "splay": -0.135, "curl": (15, 20, 12)},
}
## The thumb: its base off the wrist (along the hand, toward the thumb,
## toward the palm), its direction in the same terms, three segment lengths
## and radii.
THUMB = {
	"base": (0.020, 0.035, 0.008),
	"dir": (0.74, 0.62, 0.26),
	"len": (0.050, 0.038, 0.032),
	"r": (0.0192, 0.0142, 0.0110),
	"curl": (0, 12, 12),
}


def hand_frame(wrist, tip):
	"""(along, thumbward, palm normal) unit vectors for the hand whose bone
	runs wrist -> tip. The palm faces the body in the rest pose."""
	h = (tip - wrist).normalized()
	fwd = Vector((0.0, -1.0, 0.0))
	t = (fwd - h * fwd.dot(h)).normalized()
	medial = Vector((-1.0 if wrist.x > 0 else 1.0, 0.0, 0.0))
	n = (medial - h * medial.dot(h) - t * medial.dot(t)).normalized()
	return h, t, n


def _turn(d, toward, deg):
	axis = d.cross(toward)
	if axis.length < 1e-6:
		return d
	return (Matrix.Rotation(math.radians(deg), 3, axis.normalized()) @ d).normalized()


def finger_chain(wrist, tip, name):
	"""The four joint positions (knuckle, PIP, DIP, tip) of a finger."""
	h, t, n = hand_frame(wrist, tip)
	if name == "thumb":
		a, b, c = THUMB["base"]
		p = wrist + h * a + t * b + n * c
		d = (h * THUMB["dir"][0] + t * THUMB["dir"][1] + n * THUMB["dir"][2]).normalized()
		lens, curls = THUMB["len"], THUMB["curl"]
	else:
		s = FINGER[name]
		p = wrist + h * s["d"] + t * s["t"]
		d = (h + t * s["splay"]).normalized()
		lens, curls = s["len"], s["curl"]
	out = [p.copy()]
	for length, curl in zip(lens, curls):
		d = _turn(d, n, curl)
		p = p + d * length
		out.append(p.copy())
	return out


# ── signed distances (numpy, N x 3 points) ─────────────────────────────

def _v(a):
	return np.asarray(a, dtype=float)


def rot(axis, deg):
	return np.array(Matrix.Rotation(math.radians(deg), 3, axis))


def ell(c, r, R=None):
	c, r = _v(c), _v(r)

	def f(P):
		q = P - c
		if R is not None:
			q = q @ R                       # R's columns are the local axes
		k0 = np.linalg.norm(q / r, axis=1)
		k1 = np.maximum(np.linalg.norm(q / (r * r), axis=1), 1e-9)
		return np.where(k0 > 1e-6, k0 * (k0 - 1.0) / k1, -r.min())
	return f


def cap(a, b, ra, rb=None):
	a, b = _v(a), _v(b)
	rb = ra if rb is None else rb
	ba = b - a
	bb = max(float(ba @ ba), 1e-12)

	def f(P):
		pa = P - a
		h = np.clip((pa @ ba) / bb, 0.0, 1.0)
		return np.linalg.norm(pa - ba * h[:, None], axis=1) - (ra + (rb - ra) * h)
	return f


def belly(a, b, rx, ry, bulge_at=0.5, up=(0.0, -1.0, 0.0)):
	"""A muscle belly from a to b: an ellipsoid on that line, rx across
	toward `up`, ry across the other way, centred bulge_at along it."""
	a, b = _v(a), _v(b)
	z = b - a
	length = np.linalg.norm(z)
	z = z / length
	x = _v(up) - z * (_v(up) @ z)
	x = x / max(np.linalg.norm(x), 1e-9)
	y = np.cross(z, x)
	R = np.stack([x, y, z], axis=1)
	return ell(a + (b - a) * bulge_at, (rx, ry, length * 0.5), R)


class Field:
	"""Smooth unions and subtractions, applied in order."""

	def __init__(self, mirror=False):
		self.ops = []
		self.mirror = mirror          # evaluate with |x|: a symmetric part
		self.inflate = 0.0            # the whole surface pushed out this far

	def add(self, f, k=0.02):
		self.ops.append((1, f, k))
		return self

	def cut(self, f, k=0.008):
		self.ops.append((-1, f, k))
		return self

	def __call__(self, P):
		if self.mirror:
			P = P.copy()
			P[:, 0] = np.abs(P[:, 0])
		d = None
		for sign, f, k in self.ops:
			e = f(P)
			if d is None:
				d = e
			elif sign > 0:
				h = np.maximum(k - np.abs(d - e), 0.0) / k
				d = np.minimum(d, e) - h * h * k * 0.25
			else:
				h = np.maximum(k - np.abs(d + e), 0.0) / k
				d = np.maximum(d, -e) + h * h * k * 0.25
		return d - self.inflate


def union(*fields, k=0.02):
	out = Field()
	for f in fields:
		out.add(f, k)
	return out


def march(field, origins, dirs, tmax=0.45, step=0.0025):
	"""For each ray, the distance to where it first leaves the solid. The
	origins are meant to be inside; one that isn't gets its first exit
	after entering. Returns an array of distances."""
	origins, dirs = _v(origins), _v(dirs)
	n = len(origins)
	ts = np.arange(0.0, tmax + step, step)
	P = (origins[:, None, :] + dirs[:, None, :] * ts[None, :, None]).reshape(-1, 3)
	d = field(P).reshape(n, len(ts))
	inside = d < 0.0
	out = np.zeros(n)
	lo = np.zeros(n)
	hi = np.zeros(n)
	found = np.zeros(n, dtype=bool)
	for i in range(n):
		idx = np.nonzero(inside[i])[0]
		if len(idx) == 0:
			# Never inside: fall back on the closest approach.
			out[i] = ts[int(np.argmin(d[i]))]
			continue
		j = idx[0]
		after = np.nonzero(~inside[i, j:])[0]
		if len(after) == 0:
			out[i] = tmax
			continue
		k = j + after[0]
		lo[i], hi[i], found[i] = ts[k - 1], ts[k], True
	for _ in range(14):
		mid = (lo + hi) * 0.5
		dm = field(origins + dirs * mid[:, None])
		lo = np.where(dm < 0.0, mid, lo)
		hi = np.where(dm < 0.0, hi, mid)
	return np.where(found, (lo + hi) * 0.5, out)


def gradient(field, points, e=0.0015):
	"""Unit outward normals of the field at points."""
	P = _v(points)
	g = np.zeros_like(P)
	for axis in range(3):
		o = np.zeros(3)
		o[axis] = e
		g[:, axis] = field(P + o) - field(P - o)
	return g / np.maximum(np.linalg.norm(g, axis=1), 1e-9)[:, None]
