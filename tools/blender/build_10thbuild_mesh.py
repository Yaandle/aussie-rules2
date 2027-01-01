"""Build 10 ("10thbuild"), step 2: the mesh, onto 10thbuild.blend's skeleton
(step 1, build_10thbuild_rig.py). See docs/BUILD10_MODEL.md.

The method: anatomy is a signed-distance field (muscle bellies and tapered
capsules, smooth-unioned, with the eye sockets and mouth cut out), and the
mesh is clean loft rings whose vertices march out from the limb's or the
trunk's axis to that field. So the muscle shapes come from anatomy and the
topology stays rings and columns: extra loops at the elbows and knees, dense
columns on the face, an armhole and leg openings that match their limbs vertex
for vertex. Half the body is built and mirrored; hair and catch-lights are
not symmetric.

Faces carry a kit slot (SLOTS; player_kit.gdshader draws the colours) and
the vertex colour carries Build 10's detail: rgb tints the slot colour
(lids, mouth line, iris), alpha is baked occlusion, and on a "fade" face the
green channel mixes skin toward the hair colour (stubble, faded sides).

Objects: B10_Body, B10_Hair, B10_Boots, one material Kit_Mat.

    blender assets/blender/10thbuild.blend --background --python tools/blender/build_10thbuild_mesh.py -- --save
"""

import math
import os
import random
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build10_common as C                                    # noqa: E402
from build10_common import Field, ell, cap, belly, march, gradient   # noqa: E402

PREFIX = "B10_"
MATERIAL = "Kit_Mat"
ARMATURE = "Armature"

## As player_kit.gdshader's SLOT_*. "tape" and "fade" are Build 10's.
SLOTS = {
	"skin": 0, "jersey": 1, "number": 2, "trim": 3, "shorts": 4, "socks": 5,
	"boot": 6, "sole": 7, "studs": 8, "hair": 9, "eyes": 10, "mouth": 11,
	"accent": 12, "eyewhite": 13, "tape": 14, "fade": 15,
}
## Blender preview colours (sRGB): a navy guernsey, gold chevron, as one of
## the game's kits might dress it. The game takes colours from TeamKit.
PREVIEW = {
	"skin": (0.80, 0.57, 0.43), "jersey": (0.07, 0.11, 0.22), "number": (0.07, 0.11, 0.22),
	"trim": (0.90, 0.89, 0.84), "shorts": (0.07, 0.09, 0.17), "socks": (0.07, 0.11, 0.22),
	"boot": (0.09, 0.09, 0.10), "sole": (0.05, 0.05, 0.06), "studs": (0.28, 0.28, 0.30),
	"hair": (0.15, 0.10, 0.06), "eyes": (0.03, 0.025, 0.025), "mouth": (0.64, 0.40, 0.33),
	"accent": (0.93, 0.68, 0.16), "eyewhite": (0.86, 0.84, 0.80), "tape": (0.88, 0.87, 0.83),
	"fade": (0.80, 0.57, 0.43),
}

## The sash mechanism of the kit shader, bent into a chevron: UV2.y is
## SASH_UV_BASE plus the distance from the V, scaled so the shader's half
## width (0.068) is CHEVRON_HALF here.
SASH_UV_BASE = 2.0
SASH_SHADER_HALF = 0.068
CHEVRON_APEX = 1.435
CHEVRON_SLOPE = 1.20
CHEVRON_HALF = 0.046
NUMBER_CENTRE = (0.0, 1.475)
NUMBER_SIZE = (0.318, 0.230)        # the shader's 1.3846 aspect


# ── helpers ────────────────────────────────────────────────────────────

def V(*a):
	return Vector(a)


def ramp(x, a, b):
	if a == b:
		return 1.0 if x >= a else 0.0
	t = max(0.0, min(1.0, (x - a) / (b - a)))
	return t * t * (3.0 - 2.0 * t)


def bump(x):
	return max(0.0, 1.0 - x * x)


def table(x, pts):
	"""Piecewise linear through [(x, y), ...]."""
	if x <= pts[0][0]:
		return pts[0][1]
	for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
		if x <= x1:
			return y0 + (y1 - y0) * (x - x0) / (x1 - x0)
	return pts[-1][1]


def mix(*pairs):
	out = {}
	for bone, w in pairs:
		if w > 1e-3:
			out[bone] = out.get(bone, 0.0) + w
	top = sorted(out.items(), key=lambda kv: -kv[1])[:4]
	s = sum(w for _, w in top)
	return {k: w / s for k, w in top} if s > 0 else {"pelvis": 1.0}


def blend(a, b, t):
	return mix(*([(k, w * (1 - t)) for k, w in a.items()] + [(k, w * t) for k, w in b.items()]))


def swap_side(name):
	if name.endswith(".l"):
		return name[:-2] + ".r"
	if name.endswith(".r"):
		return name[:-2] + ".l"
	return name


def field_march(field, origins, dirs, tmax=0.45):
	o = np.array([tuple(p) for p in origins])
	d = np.array([tuple(p) for p in dirs])
	t = march(field, o, d, tmax)
	return [Vector(o[i] + d[i] * t[i]) for i in range(len(o))]


def field_normals(field, points):
	return [Vector(n) for n in gradient(field, [tuple(p) for p in points])]


def offset_points(field, points, off):
	if off == 0:
		return points
	return [p + n * off for p, n in zip(points, field_normals(field, points))]


class Mesh:
	def __init__(self):
		self.co, self.w, self.tint, self.fade = [], [], [], []
		self.faces = []                       # (indices, slot)
		self.outward = {}                     # face index -> centre it faces away from

	def v(self, p, w, tint=(1.0, 1.0, 1.0), fade=0.0):
		self.co.append(Vector(p))
		self.w.append(dict(w))
		self.tint.append(tint)
		self.fade.append(fade)
		return len(self.co) - 1

	def f(self, idx, slot, outward=None):
		out = []
		for i in idx:
			if i not in out:
				out.append(i)
		if len(out) < 3:
			return
		if outward is not None:
			self.outward[len(self.faces)] = Vector(outward)
		self.faces.append((tuple(out), slot))

	def band(self, a, b, slot, closed=True):
		"""Quads between loops a and b. slot: a name, or f(column) -> name."""
		n = len(a)
		for i in range(n if closed else n - 1):
			j = (i + 1) % n
			self.f((a[i], a[j], b[j], b[i]), slot(i) if callable(slot) else slot)

	def extend_mirrored(self, half):
		"""Appends a half (x >= 0) and its mirror image."""
		base = []
		for i, p in enumerate(half.co):
			base.append(self.v(p, half.w[i], half.tint[i], half.fade[i]))
		other = []
		for i, p in enumerate(half.co):
			if abs(p.x) < 1e-5:
				other.append(base[i])
			else:
				other.append(self.v((-p.x, p.y, p.z), {swap_side(k): w for k, w in half.w[i].items()},
					half.tint[i], half.fade[i]))
		for fi, (idx, slot) in enumerate(half.faces):
			centre = half.outward.get(fi)
			left = "tape" if slot == "tapeL" else slot
			right = "skin" if slot == "tapeL" else slot
			self.f([base[i] for i in idx], left, centre)
			mirrored = None if centre is None else (-centre.x, centre.y, centre.z)
			self.f([other[i] for i in reversed(idx)], right, mirrored)


# ── anatomy ────────────────────────────────────────────────────────────

def add_neck(F):
	F.add(cap((0.0, 0.012, 1.750), (0.0, 0.006, 1.935), 0.066, 0.052), 0.028)
	F.add(cap((0.046, 0.022, 1.945), (0.014, -0.046, 1.795), 0.016, 0.013), 0.014)   # sternomastoid


def torso_field(neck=True):
	F = Field(mirror=True)
	F.add(ell((0.0, 0.006, 1.565), (0.168, 0.118, 0.235)))                      # ribcage
	F.add(ell((0.0, 0.012, 1.685), (0.175, 0.100, 0.095)), 0.03)                # upper chest
	F.add(ell((0.130, 0.014, 1.728), (0.096, 0.078, 0.060)), 0.03)              # clavicle, acromion
	F.add(ell((0.084, -0.080, 1.640), (0.094, 0.043, 0.072), C.rot('Y', -14)), 0.022)  # pectoral
	F.add(ell((0.134, 0.036, 1.520), (0.060, 0.078, 0.170), C.rot('Y', 11)), 0.028)    # lat
	F.add(ell((0.066, 0.064, 1.690), (0.094, 0.046, 0.108)), 0.025)             # upper back
	F.add(ell((0.090, 0.086, 1.615), (0.076, 0.034, 0.086)), 0.018)             # shoulder blade
	F.add(cap((0.042, 0.066, 1.19), (0.048, 0.082, 1.55), 0.035, 0.040), 0.025)   # erectors
	F.add(ell((0.0, -0.012, 1.300), (0.138, 0.096, 0.225)), 0.035)              # abdomen
	F.add(ell((0.104, -0.008, 1.280), (0.055, 0.080, 0.115)), 0.03)             # oblique
	F.add(ell((0.0, 0.016, 1.115), (0.163, 0.108, 0.125)), 0.035)               # pelvis
	F.add(ell((0.064, 0.056, 1.072), (0.082, 0.078, 0.106)), 0.030)             # glute
	F.add(ell((0.116, 0.008, 1.125), (0.056, 0.082, 0.080)), 0.03)              # hip
	F.add(cap((0.030, 0.036, 1.826), (0.195, 0.018, 1.742), 0.040, 0.040), 0.030)    # trapezius
	F.add(ell((0.0, 0.036, 1.784), (0.068, 0.052, 0.068)), 0.030)              # nape
	if neck:
		add_neck(F)
	F.cut(cap((0.0, 0.142, 1.25), (0.0, 0.136, 1.72), 0.012), 0.03)             # spine's groove
	return F


def head_field():
	F = Field(mirror=True)
	F.add(ell((0.0, 0.014, 2.068), (0.096, 0.116, 0.108)))                      # cranium
	F.add(ell((0.0, -0.018, 2.000), (0.078, 0.087, 0.098)), 0.03)               # face
	F.add(cap((0.0, -0.083, 1.911), (0.054, -0.008, 1.949), 0.021, 0.019), 0.016)   # jaw
	F.add(ell((0.0, -0.088, 1.912), (0.027, 0.023, 0.021)), 0.012)              # chin
	F.add(ell((0.058, -0.059, 2.006), (0.025, 0.028, 0.019)), 0.022)            # cheekbone
	F.add(cap((0.0, -0.095, 2.058), (0.060, -0.080, 2.058), 0.0165, 0.012), 0.018)   # brow ridge
	F.cut(ell((0.035, -0.108, 2.030), (0.025, 0.023, 0.0165)), 0.012)           # eye socket
	F.add(cap((0.0, -0.096, 2.040), (0.0, -0.1175, 1.995), 0.0085, 0.0120), 0.010)   # nose
	F.add(ell((0.0, -0.1150, 1.992), (0.0128, 0.0125, 0.0115)), 0.008)
	F.add(ell((0.0135, -0.108, 1.987), (0.0105, 0.0105, 0.0095)), 0.006)        # nostril wing
	F.add(cap((0.0, -0.0995, 1.9570), (0.024, -0.091, 1.9555), 0.0072, 0.0045), 0.006)   # upper lip
	F.add(cap((0.0, -0.0975, 1.9420), (0.019, -0.091, 1.9455), 0.0088, 0.0055), 0.006)   # lower lip
	F.cut(cap((0.0, -0.1130, 1.9503), (0.029, -0.0975, 1.9515), 0.0030, 0.0018), 0.004)  # mouth
	add_neck(F)
	return F


def leg_field(J):
	H, K = J["upperleg.l"]
	A = J["lowerleg.l"][1]
	F = Field()
	F.inflate = 0.0060
	F.add(ell((0.066, 0.068, 1.070), (0.084, 0.086, 0.104)))                    # glute
	F.add(ell((0.060, 0.012, 1.100), (0.118, 0.098, 0.110)), 0.03)              # pelvis
	F.add(cap(H, K, 0.094, 0.054), 0.03)
	F.add(belly((0.130, -0.032, 1.050), (0.136, -0.060, 0.660), 0.056, 0.063), 0.022)          # rectus femoris
	F.add(belly((0.174, -0.006, 1.030), (0.152, -0.036, 0.650), 0.052, 0.052, up=(1, 0, 0)), 0.022)   # outer quad
	F.add(belly((0.090, -0.028, 0.830), (0.116, -0.052, 0.625), 0.039, 0.046, 0.60), 0.014)    # teardrop
	F.add(belly((0.114, 0.048, 1.040), (0.132, 0.032, 0.640), 0.056, 0.063, up=(0, 1, 0)), 0.022)     # hamstrings
	F.add(belly((0.062, 0.006, 1.035), (0.104, -0.004, 0.740), 0.050, 0.052), 0.02)            # adductors
	F.add(ell((K.x, K.y - 0.010, K.z - 0.004), (0.056, 0.054, 0.062)), 0.016)    # knee
	F.add(ell((K.x, K.y - 0.048, K.z + 0.006), (0.028, 0.019, 0.033)), 0.012)    # kneecap
	F.add(cap(K, A, 0.056, 0.040), 0.022)
	F.add(belly((0.103, 0.034, 0.622), (0.124, 0.046, 0.275), 0.045, 0.053, 0.38), 0.016)      # calf, inner head
	F.add(belly((0.161, 0.030, 0.618), (0.139, 0.046, 0.315), 0.041, 0.047, 0.35), 0.016)      # calf, outer head
	F.add(belly((0.151, -0.018, 0.580), (0.134, -0.004, 0.260), 0.029, 0.032, 0.32), 0.014)    # shin muscle
	F.add(cap((0.129, 0.052, 0.310), (0.129, 0.052, 0.105), 0.024, 0.019), 0.018)              # achilles
	F.add(ell((A.x + 0.027, A.y + 0.006, A.z - 0.002), (0.016, 0.019, 0.025)), 0.010)          # ankle bones
	F.add(ell((A.x - 0.026, A.y - 0.002, A.z + 0.010), (0.016, 0.019, 0.023)), 0.010)
	return F


class Arm:
	def __init__(self, J):
		self.S, self.E = J["upperarm.l"]
		self.W = J["lowerarm.l"][1]
		self.a = (self.E - self.S).normalized()
		self.b = (self.W - self.E).normalized()
		self.L = (self.E - self.S).length
		self.L2 = (self.W - self.E).length
		up_out = V(0.6, 0.0, 0.8)
		self.u = (up_out - self.a * up_out.dot(self.a)).normalized()      # outward and up
		fwd = V(0.0, -1.0, 0.0)
		self.v = (fwd - self.a * fwd.dot(self.a) - self.u * fwd.dot(self.u)).normalized()
		self.h, self.t, self.n = C.hand_frame(self.W, J["hand.l"][1])

	def field(self):
		S, E, W, a, b, u, v = self.S, self.E, self.W, self.a, self.b, self.u, self.v
		R = np.array([[u.x, v.x, a.x], [u.y, v.y, a.y], [u.z, v.z, a.z]])
		F = Field()
		F.inflate = 0.0045
		F.add(cap(S, E, 0.060, 0.044))
		F.add(ell(S + a * 0.056 + u * 0.008, (0.058, 0.078, 0.114), R), 0.026)          # deltoid
		F.add(ell(S + a * 0.040 + v * 0.032, (0.037, 0.043, 0.074), R), 0.012)          # its front head
		F.add(belly(S + a * 0.085 + v * 0.024, S + a * 0.328 + v * 0.013, 0.040, 0.044, 0.52, up=v), 0.012)   # biceps
		F.add(belly(S + a * 0.065 - v * 0.026, S + a * 0.308 - v * 0.020, 0.040, 0.049, 0.42, up=-v), 0.012)  # triceps
		F.add(belly(S + a * 0.085 - v * 0.010 + u * 0.027, S + a * 0.255 - v * 0.010 + u * 0.014, 0.031, 0.032, up=u), 0.010)
		F.add(ell(E - v * 0.006, (0.037, 0.038, 0.040)), 0.018)                          # elbow
		F.add(ell(E - v * 0.032 + b * 0.004, (0.019, 0.019, 0.022)), 0.010)              # its point
		F.add(cap(E, W, 0.043, 0.026), 0.018)
		F.add(belly(E - a * 0.030 + v * 0.021 + u * 0.003, E + b * 0.180 + u * 0.006, 0.032, 0.035, 0.48, up=u), 0.018)
		F.add(belly(E + v * 0.004 - u * 0.019, E + b * 0.190 - u * 0.009, 0.037, 0.040, 0.36, up=v), 0.014)    # flexors
		F.add(belly(E + b * 0.012 + u * 0.017 - v * 0.014, E + b * 0.205 + u * 0.004, 0.032, 0.035, 0.34, up=u), 0.012)
		n, t = self.n, self.t
		Rw = np.array([[n.x, t.x, b.x], [n.y, t.y, b.y], [n.z, t.z, b.z]])
		F.add(ell(W - b * 0.012, (0.0265, 0.0380, 0.050), Rw), 0.016)                    # wrist
		return F


# ── weights ────────────────────────────────────────────────────────────

def trunk_w(p, J):
	z = p.z
	if z > 1.785:
		# The jaw and chin go with the head even though they hang low.
		zh = z + max(0.0, -p.y - 0.035) * 0.9
		n = ramp(z, 1.785, 1.862)
		h = ramp(zh, 1.875, 1.945)
		return mix(("spine2", (1 - n) * (1 - h)), ("neck", n * (1 - h)), ("head", h))
	a = ramp(z, 1.24, 1.39)
	b = ramp(z, 1.49, 1.63)
	w = {"pelvis": 1 - a, "spine1": a * (1 - b), "spine2": b}
	sh = ramp(abs(p.x), 0.085, 0.185) * ramp(z, 1.62, 1.74) * 0.45
	if sh > 0:
		w = {k: x * (1 - sh) for k, x in w.items()}
		w["shoulder.l"] = sh
	ua = ramp(abs(p.x), 0.165, 0.215) * ramp(z, 1.57, 1.70) * 0.22
	if ua > 0:
		w = {k: x * (1 - ua) for k, x in w.items()}
		w["upperarm.l"] = ua
	return mix(*w.items())


def arm_w(s, p, arm, front, top=0.0):
	"""s: metres along the arm from the shoulder joint, on past the elbow.
	top: how far up the shoulder's outer side the point is (0..1). The arm is
	built out at 37 degrees below level and mostly plays hanging, so the top
	of the deltoid has to come down with it almost fully: left partly with the
	shoulder it stayed out where it was built, a flat shelf ending in a square
	corner."""
	L, L2 = arm.L, arm.L2
	if s < 0.17:
		ua = 0.34 + 0.66 * ramp(s, 0.0, 0.17 - 0.07 * top)
		bic = 0.6 * bump((s - 0.205) / 0.105) * ramp(front, 0.25, 0.85)
		return mix(("upperarm.l", ua * (1 - bic)), ("biceps.l", ua * bic),
			("shoulder.l", (1 - ua) * 0.65), ("spine2", (1 - ua) * 0.35))
	if s < L + 0.065:
		e = ramp(s, L - 0.052, L + 0.052)
		fix = 0.72 * bump((s - L) / 0.062)
		upper = (1 - e) * (1 - fix)
		bic = 0.6 * bump((s - 0.205) / 0.105) * ramp(front, 0.25, 0.85)
		return mix(("upperarm.l", upper * (1 - bic)), ("biceps.l", upper * bic),
			("lowerarm.l", e * (1 - fix)), ("elbowfix.l", fix))
	s2 = s - L
	tw = ramp(s2, 0.07, L2 - 0.015)
	hw = ramp(s2, L2 - 0.022, L2 + 0.016)
	return mix(("lowerarm.l", (1 - tw) * (1 - hw)), ("forearmtwist.l", tw * (1 - hw)), ("hand.l", hw))


def leg_w(p, J):
	K = J["upperleg.l"][1]
	z = p.z
	front = ramp(-p.y, -0.04, 0.05)
	if z > K.z + 0.075:
		leg = 1.0 - ramp(z, 0.905 + 0.02 * front, 1.105 + 0.01 * front)
		leg *= 0.35 + 0.65 * ramp(p.x, 0.005, 0.06) if z > 0.97 else 1.0
		return mix(("pelvis", 1 - leg), ("upperleg.l", leg))
	if z > 0.22:
		k = ramp(-z, -(K.z + 0.062), -(K.z - 0.062))
		fix = 0.66 * bump((z - K.z) / 0.068) * (0.55 + 0.45 * front)
		return mix(("upperleg.l", (1 - k) * (1 - fix)), ("lowerleg.l", k * (1 - fix)), ("kneefix.l", fix))
	f = ramp(-z, -0.140, -0.080)
	return mix(("lowerleg.l", 1 - f), ("foot.l", f))


# ── the trunk, neck and head grid ──────────────────────────────────────

def theta_torso():
	t = [68.0 * i / 10 for i in range(11)]
	t += [79.0, 90.0, 101.0, 112.0]
	t += [112.0 + 68.0 * i / 10 for i in range(1, 11)]
	return [math.radians(x) for x in t]


THETA_HEAD = [0, .055, .11, .17, .235, .305, .38, .46, .55, .65, .76, .88, 1.01, 1.15, 1.30, 1.46,
	1.63, 1.80, 1.98, 2.17, 2.37, 2.57, 2.77, 2.96, math.pi]

TORSO_Z = [None, 1.095, 1.122, 1.146, 1.165, 1.180, 1.232, 1.285, 1.335, 1.385, 1.435, 1.485, 1.535,
	1.585, 1.615, 1.645, 1.675, 1.705, 1.735, 1.765]
## Cloth's stand-off from the skin per torso row: shorts, the waistband,
## the tucked guernsey's blouse over it, then the guernsey.
TORSO_OFF = [.009, .009, .010, .0115, .0120, .0175, .0075, .0050, .0045, .0045, .0045, .0045, .0045,
	.0045, .0045, .0045, .0045, .0045, .0045, .0045]
ARM_ROWS = (13, 19)            # torso rows the armhole spans
ARM_COLS = (10, 14)            # and columns

HEAD_Z = [1.874, 1.886, 1.895, 1.904, 1.916, 1.928, 1.9370, 1.9440, 1.9505, 1.9560, 1.9625, 1.972,
	1.981, 1.988, 1.997, 2.007, 2.017, 2.0235, 2.0305, 2.0375, 2.0440, 2.0490, 2.0570, 2.073, 2.088,
	2.103, 2.118, 2.133, 2.147, 2.158]
H_LIP_BOT, H_LIP_LOW, H_MOUTH, H_LIP_UP, H_LIP_TOP, H_BROW = 6, 7, 8, 9, 10, 21

HAIRLINE = [(0, 2.112), (0.3, 2.115), (0.62, 2.100), (0.85, 2.078), (1.05, 2.064), (1.25, 2.050),
	(1.45, 2.046), (1.7, 2.062), (2.0, 2.015), (2.3, 1.960), (2.6, 1.940), (math.pi, 1.932)]
## Above this the scalp is long hair; between it and HAIRLINE it's faded.
CAPLINE = [(0, 2.112), (0.3, 2.115), (0.62, 2.119), (0.85, 2.110), (1.05, 2.100), (1.5, 2.096),
	(1.9, 2.086), (2.15, 2.040), (2.35, 1.975), (2.6, 1.944), (math.pi, 1.932)]


def neck_ring_z(th):
	return table(th, [(0, 1.752), (0.25, 1.768), (0.55, 1.797), (1.0, 1.818), (1.6, 1.830), (math.pi, 1.850)])


def jaw_z(th):
	return table(th, [(0, 1.874), (0.4, 1.878), (0.7, 1.888), (1.1, 1.903), (1.6, 1.915), (math.pi, 1.915)])


def head_row_z(h, th):
	z = HEAD_Z[h]
	top = HEAD_Z[-1]
	if h == 0:
		return jaw_z(th)
	w = ramp(th, 0.55, 1.4)
	squeezed = jaw_z(th) + (z - HEAD_Z[0]) / (top - HEAD_Z[0]) * (top - jaw_z(th))
	z = z + (squeezed - z) * w
	# The lips close to a point at the mouth's corners.
	if h in (H_LIP_BOT, H_LIP_LOW, H_LIP_UP, H_LIP_TOP):
		z += (HEAD_Z[H_MOUTH] - z) * ramp(th, 0.10, 0.31) * (1.0 - ramp(th, 0.34, 0.66)) * 0.85
	if h == H_LIP_TOP:
		z += 0.0016 * bump((th - 0.08) / 0.055) - 0.0008 * bump(th / 0.035)
	if h in (H_MOUTH, H_LIP_UP, H_LIP_TOP, H_LIP_LOW):
		z += 0.0012 * ramp(th, 0.10, 0.31) * (1.0 - ramp(th, 0.34, 0.66))        # a slight upturn
	if h in (H_BROW, H_BROW + 1):
		u = max(0.0, min(1.0, (th - 0.10) / 0.55))
		z += 0.0042 * math.sin(math.pi * u * 0.8) - 0.0012
		if h == H_BROW + 1:
			z -= 0.0062 * ramp(th, 0.30, 0.68)     # tapering outward
			z -= 0.0014 * (1.0 - ramp(th, 0.10, 0.20))
	return z


def neck_axis_y(z):
	return table(z, [(1.75, 0.006), (1.88, 0.008), (1.93, 0.004), (2.2, 0.004)])


def fade_amount(p, th):
	"""How far skin mixes toward hair: stubble and the faded sides."""
	z = p.z
	s = 0.0
	if th < 1.75 and z < 1.99:
		s = 0.34 * (1 - ramp(z, 1.928, 1.975)) * (1 - ramp(th, 1.25, 1.75))
		if 1.960 < z < 1.975 and th < 0.40:
			s = max(s, 0.24)
		if z < 1.925 and th < 0.30:
			s = max(s, 0.40)                       # a little fuller on the chin
	if 0.55 <= th <= 2.6:
		lo, hi = table(th, HAIRLINE), table(th, CAPLINE)
		if z > lo - 0.012:
			# Skin and hair mix in linear light: under about half reads as skin.
			s = max(s, (0.48 + 0.46 * ramp(z, lo - 0.012, max(hi, lo + 0.02))) * ramp(th, 0.55, 0.80))
	if z < 2.075:
		s = max(s, 0.86 * bump((th - 1.33) / 0.24) * ramp(z, 1.990, 2.045))    # sideburn
	return s


def trunk_grid(J, half):
	torso = torso_field()
	head = head_field()
	rows = []                  # lists of vertex indices, 25 each
	pts_rows = []
	th_t = theta_torso()
	ncols = len(th_t)

	def dirs(ths):
		return [V(math.sin(t), -math.cos(t), 0.0) for t in ths]

	def add_row(points, weights, tints=None, fades=None):
		idx = []
		for c, p in enumerate(points):
			if c == 0 or c == len(points) - 1:
				p = V(0.0, p.y, p.z)
			idx.append(half.v(p, weights[c], tints[c] if tints else (1, 1, 1), fades[c] if fades else 0.0))
		rows.append(idx)
		pts_rows.append([half.co[i].copy() for i in idx])
		return idx

	# Torso rows: horizontal rays off the body's axis. The top ones dip at
	# the front, under the V of the collar.
	for r, z in enumerate(TORSO_Z):
		if z is None:
			zs = [table(t, [(0, 1.062), (math.pi * 0.5, 1.082), (math.pi, 1.030)]) for t in th_t]
		elif z > 1.645:
			zs = [z - (z - 1.645) * 0.40 * (1.0 - ramp(t, 0.25, 1.15)) for t in th_t]
		else:
			zs = [z] * ncols
		origins = []
		for zz in zs:
			axis_y = table(zz, [(1.0, 0.018), (1.14, 0.012), (1.30, -0.004), (1.60, 0.002), (1.80, 0.006)])
			origins.append(V(0.0, axis_y, zz))
		pts = field_march(torso, origins, dirs(th_t))
		pts = offset_points(torso, pts, TORSO_OFF[r])
		add_row(pts, [trunk_w(p, J) for p in pts])

	# The neck's base ring lies on top of the shoulders and upper chest: up
	# from inside the chest to that surface, round the neck.
	bare = torso_field(neck=False)
	origins = []
	for t in THETA_HEAD:
		# Wide enough that the collar sits round the base of the neck, not up it.
		rad = table(t, [(0, 0.071), (0.6, 0.080), (1.6, 0.093), (math.pi, 0.076)])
		origins.append(V(rad * math.sin(t), 0.008 - rad * math.cos(t), 1.64))
	neck_ring = field_march(bare, origins, [V(0, 0, 1)] * ncols, 0.40)
	for c, t in enumerate(THETA_HEAD):
		floor = table(t, [(1.5, 0.0), (1.9, 1.814), (math.pi, 1.826)])
		if neck_ring[c].z < floor:
			neck_ring[c].z = floor
	below = pts_rows[-1]
	centre = V(0.0, 0.010, 1.660)
	for t, off in ((0.34, 0.0045), (0.66, 0.0045), (0.87, 0.0050)):
		lerp = [below[c].lerp(neck_ring[c], t) for c in range(ncols)]
		ds = [(p - centre).normalized() for p in lerp]
		pts = field_march(bare, [centre] * ncols, ds)
		pts = offset_points(bare, pts, off)
		add_row(pts, [trunk_w(p, J) for p in pts])
	pts = offset_points(bare, neck_ring, 0.0040)
	add_row(pts, [trunk_w(p, J) for p in pts])
	neck_row = len(rows) - 1

	# The neck.
	jaw_origins = [V(0.0, neck_axis_y(jaw_z(t)), jaw_z(t)) for t in THETA_HEAD]
	jaw_ring = field_march(head, jaw_origins, dirs(THETA_HEAD))
	neck_only = Field(mirror=True)
	add_neck(neck_only)
	for t in (0.34, 0.68):
		zs = [neck_ring[c].z + (jaw_ring[c].z - neck_ring[c].z) * t for c in range(ncols)]
		origins = [V(0.0, neck_axis_y(z), z) for z in zs]
		pts = field_march(neck_only, origins, dirs(THETA_HEAD))
		# The lower row still flares a little toward the shoulders.
		pts = [p.lerp(neck_ring[c].lerp(jaw_ring[c], t), 0.45 if t < 0.5 else 0.12) for c, p in enumerate(pts)]
		add_row(pts, [trunk_w(p, J) for p in pts])

	# The head.
	head_row0 = len(rows)
	table_z = [[head_row_z(h, t) for t in THETA_HEAD] for h in range(len(HEAD_Z))]
	## Per column, the row lifted or lowered onto the hair's edge.
	cap_row = []
	for c, t in enumerate(THETA_HEAD):
		line = table(t, CAPLINE)
		h = min(range(1, len(HEAD_Z) - 1), key=lambda k: abs(table_z[k][c] - line))
		if c > 0 and h - cap_row[-1] > 4:
			h = cap_row[-1] + 4
		if c > 0 and cap_row[-1] - h > 4:
			h = cap_row[-1] - 4
		table_z[h][c] = line
		cap_row.append(h)
	for h in range(len(HEAD_Z)):
		zs = table_z[h]
		origins = [V(0.0, neck_axis_y(z), z) for z in zs]
		pts = field_march(head, origins, dirs(THETA_HEAD))
		normals = field_normals(head, pts)
		tints, fades, out = [], [], []
		for c, (p, n) in enumerate(zip(pts, normals)):
			th = THETA_HEAD[c]
			z = p.z
			capline = table(th, CAPLINE)
			if h >= cap_row[c]:
				p = p + n * (0.0006 + 0.0080 * ramp(z, capline + 0.014, capline + 0.050))
			elif h in (H_BROW, H_BROW + 1) and 0.09 < th < 0.68:
				p = p + n * 0.0022
			elif h == H_MOUTH and th < 0.30:
				p = p - n * 0.0012
			tint = (1.0, 1.0, 1.0)
			if h == H_MOUTH and th < 0.31:
				tint = (0.52, 0.40, 0.40)
			out.append(p)
			tints.append(tint)
			fades.append(fade_amount(p, th))
		add_row(out, [trunk_w(p, J) for p in out], tints, fades)

	# The crown: rings of rising elevation from inside the skull to one pole.
	crown = V(0.0, 0.014, 2.085)
	last = pts_rows[-1]
	elev = [math.asin(max(-1, min(1, (p - crown).normalized().z))) for p in last]
	for k in (1, 2, 3):
		ds = []
		for c, t in enumerate(THETA_HEAD):
			phi = elev[c] + (math.pi * 0.5 - elev[c]) * k / 4.0
			ds.append(V(math.sin(t) * math.cos(phi), -math.cos(t) * math.cos(phi), math.sin(phi)))
		pts = field_march(head, [crown] * ncols, ds)
		pts = [p + d * 0.012 for p, d in zip(pts, ds)]
		add_row(pts, [{"head": 1.0}] * ncols)
	top = field_march(head, [crown], [V(0, 0, 1)])[0] + V(0, 0, 0.012)
	pole = half.v(V(0.0, top.y, top.z), {"head": 1.0})

	# Faces.
	def slot_of(r, c):
		ps = [half.co[rows[r][c]], half.co[rows[r][c + 1]], half.co[rows[r + 1][c + 1]], half.co[rows[r + 1][c]]]
		centre = sum(ps, Vector()) / 4.0
		if r < neck_row:
			if r <= 2:
				return "shorts"
			if r == 3:
				return "trim"                       # the waistband
			if r == neck_row - 1:
				return "trim"                       # the collar
			th = (th_t[c] + th_t[c + 1]) * 0.5
			if 5 <= r <= 12 and math.radians(76) < th < math.radians(104):
				return "accent"                     # side panels
			(cx, cz), (w, h) = NUMBER_CENTRE, NUMBER_SIZE
			if centre.y > 0.04 and abs(centre.x) < w * 0.5 + 0.02 and abs(centre.z - cz) < h * 0.5 + 0.02:
				return "number"
			return "jersey"
		if r < head_row0:
			return "skin"
		h = r - head_row0
		th = (THETA_HEAD[c] + THETA_HEAD[c + 1]) * 0.5
		if H_LIP_BOT <= h < H_LIP_TOP and c <= 4:
			return "mouth"
		if h == H_BROW and 2 <= c <= 8:
			return "hair"
		if centre.z > table(th, CAPLINE) + 0.003 or h >= len(HEAD_Z) - 1:
			return "hair"
		if any(half.fade[i] > 0.015 for i in (rows[r][c], rows[r][c + 1], rows[r + 1][c], rows[r + 1][c + 1])):
			return "fade"
		return "skin"

	for r in range(len(rows) - 1):
		for c in range(ncols - 1):
			if ARM_ROWS[0] <= r < ARM_ROWS[1] and ARM_COLS[0] <= c < ARM_COLS[1]:
				continue
			half.f((rows[r][c], rows[r][c + 1], rows[r + 1][c + 1], rows[r + 1][c]), slot_of(r, c))
	for c in range(ncols - 1):
		half.f((rows[-1][c], rows[-1][c + 1], pole), "hair")

	# The straps come in toward the neck over the top of the arm, so the
	# deltoid shows outside them.
	for r in range(len(TORSO_Z) - 3, neck_row):
		k = ramp(r, len(TORSO_Z) - 4, len(TORSO_Z) - 1)
		for c in range(7, 18):
			p = half.co[rows[r][c]]
			limit = 0.186 - 0.028 * k
			if r >= len(TORSO_Z):
				limit -= 0.022 * (r - len(TORSO_Z) + 1)
			if p.x > limit:
				p.x = limit

	# The armhole's 20 vertices, from its bottom front corner: under the arm
	# to the back, up the back edge, over the top, down the front.
	(r0, r1), (c0, c1) = ARM_ROWS, ARM_COLS
	hole = [rows[r0][c] for c in range(c0, c1 + 1)]
	hole += [rows[r][c1] for r in range(r0 + 1, r1 + 1)]
	hole += [rows[r1][c] for c in range(c1 - 1, c0 - 1, -1)]
	hole += [rows[r][c0] for r in range(r1 - 1, r0, -1)]
	assert len(hole) == 20
	# Round its corners.
	for _ in range(3):
		was = [half.co[i].copy() for i in hole]
		for k, i in enumerate(hole):
			half.co[i] = was[k] * 0.5 + (was[k - 1] + was[(k + 1) % 20]) * 0.25
	return rows, hole


# ── arms and hands ─────────────────────────────────────────────────────

ARM_N = 20
## How far the shoulder's dome is pushed from a straight slope toward the arm's
## rounded surface over the joint.
DOME_BULGE = 0.3


def arm_angle(i, s, arm):
	"""Ring vertex i's angle about the arm: 0 outward, 90 forward. It eases
	9 degrees along the arm so the wrist's loop matches the hand's."""
	off = 135.0 - 9.0 * ramp(s, 0.05, arm.L + arm.L2 * 0.8)
	return math.radians(off + 360.0 / ARM_N * i)


def arm_frame(s, arm):
	"""Centre and ring basis (u, v) at distance s along the arm."""
	L = arm.L
	centre = arm.S + arm.a * s if s <= L else arm.E + arm.b * (s - L)
	t = ramp(s, L - 0.05, L + 0.05)
	axis = arm.a.lerp(arm.b, t).normalized()
	q = arm.a.rotation_difference(axis)
	return centre, q @ arm.u, q @ arm.v


def arm_mesh(J, half, rows, hole):
	arm = Arm(J)
	field = arm.field()
	torso = torso_field(neck=False)

	def ring(s, slot, off=0.0, prev=None):
		centre, u, v = arm_frame(s, arm)
		ds = []
		for i in range(ARM_N):
			a = arm_angle(i, s, arm)
			ds.append(u * math.cos(a) + v * math.sin(a))
		pts = field_march(field, [centre] * ARM_N, ds, 0.20)
		if off:
			pts = [p + d * off for p, d in zip(pts, ds)]
		idx = [half.v(p, arm_w(s, p, arm, math.sin(arm_angle(i, s, arm)),
			max(0.0, math.cos(arm_angle(i, s, arm))))) for i, p in enumerate(pts)]
		if prev is not None:
			half.band(prev, idx, slot)
		return idx

	# The bound armhole: a raised edge on the guernsey, and back in to skin.
	base = [half.co[i] for i in hole]
	normals = field_normals(torso, base)
	outer, inner = [], []
	for p, n in zip(base, normals):
		d = (n + arm.a * 0.35).normalized()
		outer.append(half.v(p + d * 0.0030 + arm.a * 0.004, trunk_w(p, J)))
		inner.append(half.v(p - n * 0.0030 + arm.a * 0.007, blend(trunk_w(p, J), {"upperarm.l": 1.0}, 0.15)))
	half.band(hole, outer, "trim")
	half.band(outer, inner, "trim")

	# The dome of the shoulder: from the armhole to the first true ring.
	first_s = 0.095
	centre, u, v = arm_frame(first_s, arm)
	ds = [u * math.cos(arm_angle(i, first_s, arm)) + v * math.sin(arm_angle(i, first_s, arm)) for i in range(ARM_N)]
	first = field_march(field, [centre] * ARM_N, ds, 0.20)
	prev = inner
	for k, t in enumerate((0.23, 0.47, 0.73)):
		pts, ws = [], []
		for i in range(ARM_N):
			straight = half.co[inner[i]].lerp(first[i], t)
			# The outer side of the dome bulges part way to the deltoid (all
			# the way stood as high as the strap); underneath
			# it stays a straight web into the armpit.
			on_axis = arm.S + arm.a * max(0.0, (straight - arm.S).dot(arm.a))
			radial = straight - on_axis
			a = arm_angle(i, 0.03, arm)
			out = max(0.0, min(1.0, (math.cos(a) + 0.35) / 0.9))
			if out > 0 and radial.length > 1e-4:
				d = radial.normalized()
				surf = (field_march(field, [on_axis], [d], 0.16)[0] - on_axis).length
				if surf > radial.length:
					straight = on_axis + d * (radial.length + (surf - radial.length) * out * DOME_BULGE)
			pts.append(straight)
			# The share that follows the arm eases in and out, so the first
			# true ring is no jump: with the arm down a straight ramp left a
			# flat shoulder ending in a square corner.
			ws.append(blend(half.w[inner[i]], arm_w(first_s, straight, arm, 0.0, max(0.0, math.cos(a))),
				t * t * (3.0 - 2.0 * t)))
		idx = [half.v(p, w) for p, w in zip(pts, ws)]
		half.band(prev, idx, "skin")
		prev = idx
	idx = [half.v(p, arm_w(first_s, p, arm, math.sin(arm_angle(i, first_s, arm)),
		max(0.0, math.cos(arm_angle(i, first_s, arm))))) for i, p in enumerate(first)]
	half.band(prev, idx, "skin")
	prev = idx

	L, L2 = arm.L, arm.L2
	for s in (0.125, 0.155, 0.185, 0.215, 0.245, 0.275, 0.300, 0.320, 0.338, L, L + 0.017, L + 0.034,
			L + 0.054, L + 0.080, L + 0.108, L + 0.138, L + 0.170, L + 0.200, L + L2 - 0.062):
		prev = ring(s, "skin", 0.0, prev)
	# Strapping round the left wrist.
	prev = ring(L + L2 - 0.058, "skin", 0.0022, prev)
	prev = ring(L + L2 - 0.038, "tapeL", 0.0026, prev)
	prev = ring(L + L2 - 0.016, "tapeL", 0.0024, prev)
	prev = ring(L + L2 - 0.012, "skin", 0.0, prev)
	wrist = ring(L + L2, "skin", 0.0, prev)
	hand_mesh(half, arm, wrist)


## The palm's end loop, across the hand from the thumb side: offsets toward
## the thumb and distances from the wrist. Even points are the finger edges.
PALM_END_T = [0.0475, 0.0340, 0.0222, 0.0110, 0.0000, -0.0110, -0.0218, -0.0318, -0.0430]
PALM_END_D = [0.100, 0.108, 0.104, 0.113, 0.105, 0.110, 0.101, 0.100, 0.092]


def hand_mesh(half, arm, wrist):
	"""Palm rings from the wrist's 20 vertices, four fingers sharing webs,
	and a thumb out of the palm's side. Wrist loop indices: 18 the thumb
	edge, 19 and 0-7 the palm face, 8 the little-finger edge, 9-17 the back."""
	W, h, t, n = arm.W, arm.h, arm.t, arm.n
	order_palm = [19, 0, 1, 2, 3, 4, 5, 6, 7]          # thumb side -> little finger
	order_back = [17, 16, 15, 14, 13, 12, 11, 10, 9]   # the same direction

	def place(d, tt, nn):
		return W + h * d + t * tt + n * nn

	def palm_ring(d, width, thick, thenar, hypo):
		pts = [None] * 20
		for k in range(9):
			x = 1.0 - k / 4.0                              # +1 thumb .. -1 little
			tt = x * width * 0.90
			prof = max(0.0, 1.0 - abs(x * 0.90) ** 3.0) ** 0.45
			swell = thenar * bump((x - 0.65) / 0.55) + hypo * bump((x + 0.70) / 0.50) - 0.0030 * bump(x / 0.45)
			pts[order_palm[k]] = place(d, tt, thick * prof + swell)
			pts[order_back[k]] = place(d, tt, -thick * prof * 0.92)
		pts[18] = place(d, width, 0.0)
		pts[8] = place(d, -width, 0.0)
		return [half.v(p, {"hand.l": 1.0}) for p in pts]

	r1 = palm_ring(0.024, 0.043, 0.0230, 0.0085, 0.0035)
	r2 = palm_ring(0.052, 0.048, 0.0200, 0.0080, 0.0045)
	r3 = palm_ring(0.080, 0.049, 0.0170, 0.0020, 0.0030)
	rings = [wrist, r1, r2, r3]
	# The end loop: knuckles.
	end = [None] * 20
	for k in range(9):
		web = k % 2 == 0
		thick = 0.0125 if web else 0.0142
		d = PALM_END_D[k]
		wa = mix(("hand.l", 1.0))
		end[order_palm[k]] = half.v(place(d - 0.004, PALM_END_T[k], thick * 0.9), wa)
		end[order_back[k]] = half.v(place(d - (0.0 if web else -0.002), PALM_END_T[k], -thick), wa)
	end[18] = half.v(place(0.096, PALM_END_T[0] + 0.004, 0.0), {"hand.l": 1.0})
	end[8] = half.v(place(0.089, PALM_END_T[8] - 0.004, 0.0), {"hand.l": 1.0})
	rings.append(end)

	# The thumb comes out between wrist and second ring, thumb side: skip
	# those four faces and build from the eight vertices round the opening.
	hole_cols = (17, 18)
	for a, (lo, hi) in enumerate(zip(rings, rings[1:])):
		for i in range(20):
			if a < 2 and i in hole_cols:
				continue
			j = (i + 1) % 20
			half.f((lo[i], lo[j], hi[j], hi[i]), "skin")
	thumb_base = [rings[0][17], rings[0][18], rings[0][19], rings[1][19], rings[2][19], rings[2][18],
		rings[2][17], rings[1][17]]
	digit_mesh(half, arm, "thumb", thumb_base)

	webs = []
	for k in (2, 4, 6):
		webs.append(half.v(place(PALM_END_D[k] - 0.007, PALM_END_T[k], 0.0), {"hand.l": 1.0}))
	sides = [end[18]] + webs + [end[8]]
	for f, name in enumerate(C.FINGERS):
		k = f * 2
		loop = [end[order_palm[k]], end[order_palm[k + 1]], end[order_palm[k + 2]], sides[f + 1],
			end[order_back[k + 2]], end[order_back[k + 1]], end[order_back[k]], sides[f]]
		digit_mesh(half, arm, name, loop)


def digit_mesh(half, arm, name, base):
	W, h, t, n = arm.W, arm.h, arm.t, arm.n
	chain = C.finger_chain(W, arm.W + arm.h, name)
	if name == "thumb":
		r0, r1, r2 = C.THUMB["r"]
		radii = [r0, r1, r2]
	else:
		r0, r1 = C.FINGER[name]["r"]
		radii = [r0, r0 * 0.5 + r1 * 0.5, r1]
	seg = [(chain[i + 1] - chain[i]) for i in range(3)]
	dirs = [s.normalized() for s in seg]

	def basis(d):
		e1 = (n - d * n.dot(d)).normalized()
		return e1, d.cross(e1).normalized()

	# Where each base vertex sits round the digit decides the rings' angles.
	e1, e2 = basis(dirs[0])
	centre = sum((half.co[i] for i in base), Vector()) / len(base)
	angles = [math.atan2((half.co[i] - centre).dot(e2), (half.co[i] - centre).dot(e1)) for i in base]
	# Even them out, keeping their order, so a ring is round.
	m = len(base)
	step = []
	for i in range(m):
		d = (angles[(i + 1) % m] - angles[i] + math.pi) % (2 * math.pi) - math.pi
		step.append(d)
	turn = 1.0 if sum(step) > 0 else -1.0
	even = [angles[0] + turn * 2 * math.pi * i / m for i in range(m)]
	offset = sum(((a - e + math.pi) % (2 * math.pi) - math.pi) for a, e in zip(angles, even)) / m
	angles = [e + offset for e in even]

	def ring(point, d, radius, weights, prev, flat=0.90, slot="skin", nail=False, bulge=0.0):
		e1, e2 = basis(d)
		idx = []
		for a in angles:
			p = point + e1 * math.cos(a) * radius * (flat + 0.10) + e2 * math.sin(a) * radius * 0.93
			if math.cos(a) < -0.5:
				p = p - e1 * bulge                        # knuckles stand proud
			idx.append(half.v(p, weights))
		for i in range(m):
			j = (i + 1) % m
			tag = slot
			if nail and math.cos((angles[i] + angles[j]) * 0.5) < -0.55:
				tag = "nail"
			half.f((prev[i], prev[j], idx[j], idx[i]), tag)
		return idx

	one, two = name + "1.l", name + "2.l"
	L0, L1, L2 = (s.length for s in seg)
	r0, r1, r2 = radii
	if name == "thumb":
		prev = ring(chain[0] + seg[0] * 0.42, dirs[0], r0 * 1.02, mix(("hand.l", 0.45), (one, 0.55)), base, 0.88)
		prev = ring(chain[1] - dirs[0] * 0.007, dirs[0], r1 * 1.05, mix((one, 0.75), (two, 0.25)), prev, bulge=0.001)
		prev = ring(chain[1] + dirs[1] * 0.006, dirs[1], r1 * 1.00, mix((one, 0.3), (two, 0.7)), prev)
		prev = ring(chain[2], (dirs[1] + dirs[2]).normalized(), r1 * 0.90, {two: 1.0}, prev)
		prev = ring(chain[2] + seg[2] * 0.52, dirs[2], r2 * 1.00, {two: 1.0}, prev, 0.80, nail=True)
		end_r = r2
	else:
		prev = ring(chain[0] + seg[0] * 0.30, dirs[0], r0 * 0.96, mix(("hand.l", 0.25), (one, 0.75)), base)
		prev = ring(chain[1] - dirs[0] * 0.0055, dirs[0], r1 * 1.03, mix((one, 0.78), (two, 0.22)), prev, bulge=0.0012)
		prev = ring(chain[1] + dirs[1] * 0.0055, dirs[1], r1 * 1.03, mix((one, 0.25), (two, 0.75)), prev, bulge=0.0012)
		prev = ring(chain[2] - dirs[1] * 0.004, dirs[1], r2 * 1.04, {two: 1.0}, prev)
		prev = ring(chain[2] + dirs[2] * 0.005, dirs[2], r2 * 1.03, {two: 1.0}, prev)
		prev = ring(chain[2] + seg[2] * 0.62, dirs[2], r2 * 0.96, {two: 1.0}, prev, 0.82, nail=True)
		end_r = r2
	prev = ring(chain[3] - dirs[2] * 0.0045, dirs[2], end_r * 0.74, {two: 1.0}, prev, 0.80, nail=True)
	prev = ring(chain[3], dirs[2], end_r * 0.34, {two: 1.0}, prev, 0.80)
	# Close the tip.
	for quad in ((0, 1, 2, 3), (0, 3, 4, 7), (4, 5, 6, 7)):
		half.f([prev[i] for i in quad], "skin")


# ── legs ───────────────────────────────────────────────────────────────

LEG_N = 28


def leg_mesh(J, half, rows):
	field = leg_field(J)
	H, K = J["upperleg.l"]
	A = J["lowerleg.l"][1]

	def axis(z):
		if z >= K.z:
			u = (H.z - z) / (H.z - K.z)
			return V(H.x + (K.x - H.x) * u, H.y + (K.y - H.y) * u, z)
		u = (K.z - z) / (K.z - A.z)
		return V(K.x + (A.x - K.x) * u, K.y + (A.y - K.y) * u, z)

	# The top ring: the trunk's bottom row, front centre round the side to
	# back centre, then under the crotch back to the front.
	top = list(rows[0])
	for y, z in ((0.052, 1.010), (0.006, 0.996), (-0.042, 1.012)):
		top.append(half.v(V(0.0, y, z), {"pelvis": 1.0}))
	assert len(top) == LEG_N

	def beta(i, z):
		"""Ring vertex i's angle about the leg (0 forward, 90 outward):
		matched to the crotch's loop at the top, even further down."""
		even = -0.26 * math.pi + 2 * math.pi * i / LEG_N
		if i <= 24:
			crotch = math.pi * (-0.26 + 1.54 * i / 24.0)
		else:
			crotch = math.pi * (1.39, 1.50, 1.61)[i - 25]
		return even + (crotch - even) * ramp(z, 0.86, 1.0)

	def ring(z, off, slot, prev, dz=None):
		c = axis(z)
		ds = [V(math.sin(beta(i, z)), -math.cos(beta(i, z)), 0.0) for i in range(LEG_N)]
		pts = field_march(field, [c] * LEG_N, ds, 0.20)
		if off:
			pts = offset_points(field, pts, off)
		out = []
		for p in pts:
			p = V(max(p.x, 0.007), p.y, z if dz is None else dz)
			out.append(p)
		idx = [half.v(p, leg_w(p, J)) for p in out]
		half.band(prev, idx, slot)
		return idx

	# The shorts' side stripe: the two columns down the outside of the thigh.
	outer = min(range(LEG_N), key=lambda i: abs(beta(i, 0.9) - math.pi * 0.5))
	short = lambda i: "accent" if i in (outer - 1, outer) else "shorts"
	prev = top
	for z, off in ((0.975, .012), (0.940, .0125), (0.902, .0140), (0.868, .0165), (0.836, .0190)):
		prev = ring(z, off, short, prev)
	prev = ring(0.838, 0.0040, "shorts", prev)          # the hem turns in
	prev = ring(0.852, 0.0000, "skin", prev)
	for z in (0.815, 0.778, 0.740, 0.705, 0.678, 0.658, 0.640, 0.624, 0.608, 0.592, 0.574, 0.556):
		prev = ring(z, 0.0, "skin", prev)
	prev = ring(0.540, 0.0, "skin", prev)
	prev = ring(0.544, 0.0055, "socks", prev)           # the sock's rolled top
	prev = ring(0.522, 0.0048, "socks", prev)
	prev = ring(0.498, 0.0040, "accent", prev)          # upper hoop
	prev = ring(0.480, 0.0040, "socks", prev)
	prev = ring(0.456, 0.0040, "accent", prev)          # lower hoop
	for z in (0.420, 0.375, 0.325, 0.275, 0.225, 0.185, 0.155, 0.130, 0.105, 0.080):
		prev = ring(z, 0.0032, "socks", prev)
	centre = half.v(axis(0.072), {"foot.l": 1.0})
	for i in range(LEG_N):
		half.f((prev[i], prev[(i + 1) % LEG_N], centre), "socks")


# ── boots ──────────────────────────────────────────────────────────────

def boot_mesh(J, half):
	A = J["lowerleg.l"][1]
	heel_y = A.y + 0.078
	#         u (heel->toe), half width, top height, sole bottom, centre x
	sections = [
		(0.000, .030, .092, .018, 0.000), (0.014, .043, .112, .015, 0.000), (0.040, .049, .122, .014, 0.000),
		(0.076, .050, .124, .014, 0.000), (0.112, .047, .118, .015, -.001), (0.150, .049, .101, .015, -.001),
		(0.190, .055, .083, .014, 0.000), (0.228, .058, .070, .014, 0.001), (0.262, .055, .061, .016, 0.002),
		(0.290, .047, .054, .020, 0.002), (0.308, .034, .047, .024, 0.001), (0.318, .018, .039, .028, 0.000),
	]
	rings = []
	for u, w, top, zb, cx in sections:
		y = heel_y - u
		x = A.x + cx
		zs = zb + 0.018
		h = top - zs
		prof = [
			(-w * .90, zb), (-w * .40, zb), (w * .40, zb), (w * .90, zb), (w * 1.03, zb + .006), (w * 1.00, zs),
			(w * .96, zs + h * .32), (w * .84, zs + h * .66), (w * .58, zs + h * .90), (w * .20, top),
			(-w * .20, top), (-w * .58, zs + h * .90), (-w * .84, zs + h * .66), (-w * .96, zs + h * .32),
			(-w * 1.00, zs), (-w * 1.03, zb + .006),
		]
		rings.append([half.v(V(x + px, y, pz), {"foot.l": 1.0}) for px, pz in prof])
	n = 16
	## The side stripe climbs from the sole toward the laces on the outside.
	stripe = {(1, 6), (2, 6), (3, 6), (4, 6), (5, 6), (6, 6), (7, 6)}
	for s, (a, b) in enumerate(zip(rings, rings[1:])):
		for i in range(n):
			j = (i + 1) % n
			if i in (0, 1, 2, 3, 4, 14, 15):
				slot = "sole"
			elif (s, i) in stripe:
				slot = "accent"
			else:
				slot = "boot"
			half.f((a[i], a[j], b[j], b[i]), slot)
	for ring, y in ((rings[0], heel_y + 0.006), (rings[-1], heel_y - 0.322)):
		c = sum((half.co[i] for i in ring), Vector()) / n
		mid = half.v(V(c.x, y, c.z), {"foot.l": 1.0})
		for i in range(n):
			half.f((ring[i], ring[(i + 1) % n], mid), "boot")

	# The collar round the ankle, its ring fitted to the sock inside it.
	leg = leg_field(J)
	loops = []
	for out, z in ((0.0100, 0.100), (0.0120, 0.122), (0.0095, 0.136), (0.0040, 0.134)):
		axis = V(A.x, A.y + 0.003, z)
		ds = [V(math.sin(2 * math.pi * i / 16), math.cos(2 * math.pi * i / 16), 0.0) for i in range(16)]
		pts = field_march(leg, [axis] * 16, ds, 0.15)
		loop = []
		for d, p in zip(ds, pts):
			p = p + d * out
			p.z += 0.010 * max(0.0, d.y) - 0.005 * max(0.0, -d.y)
			loop.append(half.v(p, mix(("foot.l", 0.70), ("lowerleg.l", 0.30))))
		loops.append(loop)
	for a, b in zip(loops, loops[1:]):
		half.band(a, b, "boot")

	def box(cx, cy, cz, sx, sy, sz, slot, tilt=0.0):
		idx = []
		for dz in (-sz, sz):
			for dx, dy in ((-sx, -sy), (sx, -sy), (sx, sy), (-sx, sy)):
				idx.append(half.v(V(cx + dx, cy + dy, cz + dz + dy * tilt), {"foot.l": 1.0}))
		for f in ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
			half.f([idx[i] for i in f], slot)

	# Laces over the instep.
	for k, u in enumerate((0.128, 0.150, 0.172, 0.194, 0.214)):
		top = table(u, [(s[0], s[2]) for s in sections])
		slope = (table(u + 0.01, [(s[0], s[2]) for s in sections]) - table(u - 0.01, [(s[0], s[2]) for s in sections])) / 0.02
		box(A.x, heel_y - u, top + 0.0004, 0.019 - k * 0.0008, 0.0042, 0.0026, "trim", -slope)

	# Studs: four forward, two under the heel.
	for sx, u in ((-.028, .030), (.028, .030), (-.037, .185), (.037, .185), (-.030, .262), (.032, .262)):
		zb = table(u, [(s[0], s[3]) for s in sections])
		top_ring, bottom = [], []
		for i in range(8):
			a = 2 * math.pi * i / 8
			top_ring.append(half.v(V(A.x + sx + 0.011 * math.cos(a), heel_y - u + 0.011 * math.sin(a), zb + 0.002), {"foot.l": 1.0}))
			bottom.append(half.v(V(A.x + sx + 0.0075 * math.cos(a), heel_y - u + 0.0075 * math.sin(a), 0.0), {"foot.l": 1.0}))
		half.band(top_ring, bottom, "studs")
		mid = half.v(V(A.x + sx, heel_y - u, 0.0), {"foot.l": 1.0})
		for i in range(8):
			half.f((bottom[i], bottom[(i + 1) % 8], mid), "studs")


# ── face ───────────────────────────────────────────────────────────────

EYE_R = 0.0148
IRIS_TINT = (0.30, 0.20, 0.13)


def eye_centre():
	head = head_field()
	hit = field_march(head, [V(0.035, 0.0, 2.031)], [V(0.0, -1.0, 0.0)])[0]
	return V(0.035, hit.y - 0.0040 + EYE_R, 2.031)


def on_eye(c, radius, az, el):
	"""A point on the sphere round an eye: az outward, el up, from straight ahead."""
	return c + V(math.sin(az) * math.cos(el), -math.cos(az) * math.cos(el), math.sin(el)) * radius


def eye_mesh(half):
	c = eye_centre()
	w = {"head": 1.0}
	seg = 18
	prev = None
	apex = half.v(c + V(0, -EYE_R - 0.0006, 0), w, IRIS_TINT)
	for psi, slot, tint in ((11.5, "eyes", (1, 1, 1)), (24.0, "eyewhite", IRIS_TINT),
			(29.5, "eyewhite", (0.14, 0.10, 0.08)), (47.0, "eyewhite", (0.74, 0.70, 0.68)),
			(68.0, "eyewhite", (0.70, 0.64, 0.62)), (95.0, "eyewhite", (0.5, 0.45, 0.43))):
		p = math.radians(psi)
		idx = []
		for i in range(seg):
			a = 2 * math.pi * i / seg
			d = V(math.sin(p) * math.cos(a), -math.cos(p), math.sin(p) * math.sin(a))
			bulge = 0.0006 * bump(psi / 30.0)
			idx.append(half.v(c + d * (EYE_R + bulge), w, tint))
		if prev is None:
			for i in range(seg):
				half.f((apex, idx[i], idx[(i + 1) % seg]), "eyes", c)
		else:
			for i in range(seg):
				j = (i + 1) % seg
				half.f((prev[i], prev[j], idx[j], idx[i]), slot, c)
		prev = idx

	# Lids: an almond opening; the corners meet at +-AZ.
	AZ = math.radians(54)
	cols = 10

	def edge(az, upper):
		u = az / AZ
		open_el = math.radians(13.5) if upper else math.radians(-12.5)
		skew = math.radians(3.5) * u                    # the outer corner sits higher
		return open_el * max(0.0, 1 - u * u) ** 0.75 + skew

	for upper in (True, False):
		sign = 1.0 if upper else -1.0
		loops = []
		for k, (lift, radius, tint) in enumerate((
				(-0.5, EYE_R + 0.0006, (0.22, 0.15, 0.13)),
				(0.0, EYE_R + 0.0030, (0.20, 0.14, 0.12) if upper else (0.70, 0.55, 0.50)),
				(6.0, EYE_R + 0.0036, (0.92, 0.84, 0.80)),
				(22.0, EYE_R + 0.0026, (0.88, 0.80, 0.77) if upper else (0.94, 0.88, 0.86)),
				(40.0, EYE_R + 0.0012, (1, 1, 1)))):
			loop = []
			for i in range(cols + 1):
				az = -AZ * 0.98 + AZ * (0.98 + 1.08) * i / cols
				base = edge(max(-AZ, min(AZ, az)), upper)
				el = base + sign * math.radians(lift)
				loop.append(half.v(on_eye(c, radius, az, el), w, tint))
			loops.append(loop)
		for a, b in zip(loops, loops[1:]):
			for i in range(cols):
				half.f((a[i], a[i + 1], b[i + 1], b[i]), "skin", c)


def catchlights(full):
	c = eye_centre()
	for side in (1.0, -1.0):
		centre = V(c.x * side, c.y, c.z)
		d = V(-0.16, -0.975, 0.17).normalized()
		e1 = d.cross(V(0, 0, 1)).normalized()
		e2 = e1.cross(d).normalized()
		idx = []
		for i in range(6):
			a = 2 * math.pi * i / 6
			idx.append(full.v(centre + d * (EYE_R + 0.0016) + (e1 * math.cos(a) + e2 * math.sin(a)) * 0.00135,
				{"head": 1.0}))
		full.f(idx, "eyewhite", centre)


def ear_mesh(half):
	"""A relief on an oval: the rim, the inner fold and the bowl, closed
	against the side of the head."""
	w = {"head": 1.0}
	seg = 16
	base = V(0.0885, 0.020, 2.012)
	hh, hw = 0.031, 0.018
	loops = []
	#         radius, how far out
	for rho, depth in ((1.04, -0.004), (1.02, 0.010), (0.92, 0.0175), (0.76, 0.0150), (0.64, 0.0085),
			(0.50, 0.0130), (0.30, 0.0070), (0.12, 0.0045)):
		loop = []
		for i in range(seg):
			a = 2 * math.pi * i / seg
			up = math.cos(a)
			back = math.sin(a)
			width = hw * (1.0 + 0.16 * up - 0.10 * max(0.0, -up))
			y = back * width * rho + up * 0.006 * rho           # leans back
			z = up * hh * rho
			flare = 0.0050 * max(0.0, back) + 0.0015 * up
			x = depth * 0.80 + flare * (1.0 if rho > 0.5 else 0.5)
			if 0.40 < rho < 0.70 and back < -0.6:
				x += 0.004                                      # the tragus
			loop.append(half.v(base + V(x, y, z), w, (0.97, 0.88, 0.85) if rho < 0.7 else (1.0, 0.93, 0.90)))
		loops.append(loop)
	for a, b in zip(loops, loops[1:]):
		half.band(a, b, "skin")
	mid = half.v(base + V(0.004, 0.0, 0.0), w, (0.85, 0.72, 0.68))
	for i in range(seg):
		half.f((loops[-1][i], loops[-1][(i + 1) % seg], mid), "skin")


# ── hair ───────────────────────────────────────────────────────────────

def hair_mesh(full):
	"""A swept-back top with a lifted front and a mullet: one sculpted mass
	over the skull, its strands as grooves running front to back, and a few
	flat tapering locks at the nape. One mass reads as hair at a
	playing distance where separate tubes read as braids."""
	head = head_field()
	rng = random.Random(1010)
	crown = V(0.0, 0.016, 2.068)
	cols, nrows = 112, 20

	# Each column runs from the hair's edge up to the pole: the edge's
	# elevation is where that column's ray meets the CAPLINE height.
	elev0, ths = [], []
	for c in range(cols):
		th = -math.pi + 2 * math.pi * c / cols
		a = abs(th)
		# Broken into strand points at the front, where a level edge read as
		# the rim of a cap; dropped behind the temples, over the steps in the
		# head mesh's own hair faces.
		point = abs(math.sin(th * 12.0 + 1.6 * math.sin(th * 5.0))) ** 3
		line = table(a, CAPLINE) - 0.0055 - (1.0 - ramp(a, 0.75, 1.05)) * (0.0005 + 0.0042 * point) \
			- 0.009 * bump((a - 2.05) / 0.5)
		o = V(0.0, neck_axis_y(line), line)
		edge = field_march(head, [o], [V(math.sin(th), -math.cos(th), 0.0)])[0]
		d = (edge - crown).normalized()
		elev0.append(math.asin(max(-1.0, min(1.0, d.z))))
		ths.append(th)

	def rise(th, v, p):
		"""How far the hair stands off the scalp."""
		front = bump(th / 1.25)
		quiff = 0.012 * front * math.exp(-((v - 0.22) / 0.17) ** 2)
		base = 0.0105 + 0.004 * ramp(p.y, -0.08, 0.02) * (1.0 - ramp(p.z, 2.06, 1.96))
		# Strands: sharp valleys, swept to one side and a little wavy.
		# Slanted across the front, so the lift reads as swept, not combed down.
		x = p.x + 0.34 * (p.y + 0.02) + 0.9 * bump(th / 1.5) * (p.z - 2.12) \
			+ 0.0045 * math.sin(p.y * 62.0 + p.z * 40.0)
		groove = 0.0058 * (abs(math.sin(x * math.pi / 0.021)) ** 0.55 - 0.6)
		edge = math.sin(min(1.0, v / (0.10 + 0.07 * front)) * math.pi * 0.5) ** 1.1
		return 0.0014 * (1.0 - edge) + (base + quiff) * edge + groove * ramp(v, 0.02, 0.09)

	rings = []
	for r in range(nrows):
		v = r / float(nrows)
		ds = []
		for c in range(cols):
			phi = elev0[c] + (math.pi * 0.5 - elev0[c]) * v
			ds.append(V(math.sin(ths[c]) * math.cos(phi), -math.cos(ths[c]) * math.cos(phi), math.sin(phi)))
		pts = field_march(head, [crown] * cols, ds)
		ring = []
		for c, (p, d) in enumerate(zip(pts, ds)):
			q = p + d * rise(ths[c], v, p)
			# The front lifts up off the skull (straight out, it overhung the
			# forehead like a brim) and sweeps back.
			q.z += 0.022 * bump(ths[c] / 1.25) * math.exp(-((v - 0.24) / 0.19) ** 2) * ramp(v, 0.0, 0.12)
			q.y += 0.012 * bump(ths[c] / 1.1) * math.exp(-((v - 0.24) / 0.2) ** 2)
			ring.append(full.v(q, _hair_w(q)))
		rings.append(ring)
	for a, b in zip(rings, rings[1:]):
		full.band(a, b, "hair")
	top = field_march(head, [crown], [V(0, 0, 1)])[0] + V(0, 0, 0.012)
	pole = full.v(top, {"head": 1.0})
	for c in range(cols):
		full.f((rings[-1][c], rings[-1][(c + 1) % cols], pole), "hair")

	def surface(p, height):
		q = p.copy()
		for _ in range(6):
			d = float(head(np.array([tuple(q)]))[0])
			q = q - field_normals(head, [q])[0] * (d - height)
		return q, field_normals(head, [q])[0]

	def start(th, z):
		o = V(0.0, neck_axis_y(z), z)
		return field_march(head, [o], [V(math.sin(th), -math.cos(th), 0.0)])[0]

	def lock(p0, flow, length, width, thick, base_h, lift=0.004, steps=7, curl=0.0):
		"""A flat, pointed lock that follows the skull, then hangs."""
		p, n = surface(p0, base_h)
		path, norms = [p - n * 0.005], [n]
		d = flow.normalized()
		ds = length / steps
		for k in range(1, steps + 1):
			u = k / steps
			if p.z > 1.945:
				d = (d - n * d.dot(n) * 0.9).normalized()
				q = p + d * ds
				q, n = surface(q, base_h + lift * math.sin(math.pi * u))
			else:
				d = (d + V(0.0, curl * u, -0.30)).normalized()
				q = p + d * ds
				out = field_normals(head, [q])[0]
				clear = float(head(np.array([tuple(q)]))[0])
				if clear < 0.010:
					q = q + out * (0.010 - clear)
				n = V(out.x, out.y, out.z * 0.3).normalized()
			d = (q - p).normalized()
			p = q
			path.append(p)
			norms.append(n)
		loops = []
		for k, (p, n) in enumerate(zip(path, norms)):
			u = k / steps
			along = (path[min(k + 1, steps)] - path[max(k - 1, 0)]).normalized()
			side = along.cross(n).normalized()
			out = side.cross(along).normalized()
			if out.dot(n) < 0:
				out = -out
			fat = max(0.10, 1.0 - u ** 1.7)
			wd, th = width * fat * 0.5, thick * fat * 0.5
			pts = [p + side * wd, p + out * th, p - side * wd, p - out * th * 0.5]
			loops.append([full.v(q, _hair_w(q)) for q in pts])
		for a, b in zip(loops, loops[1:]):
			full.band(a, b, "hair")
		tip = full.v(path[-1] + (path[-1] - path[-2]).normalized() * ds * 0.9, _hair_w(path[-1]))
		for i in range(4):
			full.f((loops[-1][i], loops[-1][(i + 1) % 4], tip), "hair")

	def j(x):
		return rng.uniform(-x, x)

	# The tail on the neck: two layers of flat locks.
	for layer, (z, count, spread, length, h) in enumerate((
			(2.005, 8, 0.82, 0.105, 0.012), (1.965, 9, 0.70, 0.105, 0.006))):
		for k in range(count):
			x = -1.0 + 2.0 * k / (count - 1)
			th = math.pi - x * spread + j(0.05)
			lock(start(th, z + j(0.010) + 0.012 * abs(x)), V(x * 0.22 + j(0.16), 0.18, -1.0),
				length + j(0.024) - 0.018 * abs(x), 0.030 + j(0.005), 0.010, h, curl=0.75)


def _hair_w(p):
	n = 0.6 * (1.0 - ramp(p.z, 1.855, 1.945))
	return mix(("head", 1.0 - n), ("neck", n))


# ── blender objects ────────────────────────────────────────────────────

def srgb_to_linear(c):
	return tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c)


def chevron_v(p):
	d = (p.z - (CHEVRON_APEX + abs(p.x) * CHEVRON_SLOPE)) / math.sqrt(1 + CHEVRON_SLOPE ** 2)
	return SASH_UV_BASE + d * (SASH_SHADER_HALF / CHEVRON_HALF)


def number_uv(p):
	(cx, cz), (w, h) = NUMBER_CENTRE, NUMBER_SIZE
	return ((cx + w * 0.5 - p.x) / w, (p.z - (cz - h * 0.5)) / h)


def make_object(name, src, collection, arm):
	old = bpy.data.objects.get(name)
	if old is not None:
		me = old.data
		bpy.data.objects.remove(old, do_unlink=True)
		bpy.data.meshes.remove(me)
	used = sorted({i for idx, _ in src.faces for i in idx})
	remap = {i: k for k, i in enumerate(used)}
	verts = [src.co[i] for i in used]
	faces = [[remap[i] for i in idx] for idx, _ in src.faces]
	me = bpy.data.meshes.new(name)
	me.from_pydata(verts, [], faces)
	assert len(me.polygons) == len(faces), "%s: %d faces lost" % (name, len(faces) - len(me.polygons))
	slot = me.attributes.new("slot_id", 'INT', 'FACE')
	nail = me.attributes.new("nail", 'INT', 'FACE')
	for k, (_, s) in enumerate(src.faces):
		nail.data[k].value = 1 if s == "nail" else 0
		slot.data[k].value = SLOTS["skin" if s == "nail" else s]

	# One consistent winding, outward.
	bm = bmesh.new()
	bm.from_mesh(me)
	bm.faces.ensure_lookup_table()
	bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
	bm.normal_update()
	for fi, centre in src.outward.items():
		f = bm.faces[fi]
		if f.normal.dot(f.calc_center_median() - centre) < 0:
			f.normal_flip()
	for f in bm.faces:
		f.smooth = True
	bm.normal_update()
	lay = bm.faces.layers.int.get("slot_id")
	body_slots = {SLOTS[k] for k in ("skin", "fade", "mouth", "hair", "eyes", "eyewhite")}
	for e in bm.edges:
		if len(e.link_faces) != 2:
			continue
		a, b = (f[lay] for f in e.link_faces)
		angle = e.calc_face_angle(0.0)
		cloth = a != b and not (a in body_slots and b in body_slots)
		if (cloth and angle > math.radians(30)) or (a == b == SLOTS["hair"] and angle > math.radians(34)) \
				or angle > math.radians(85):
			e.smooth = False
	bm.to_mesh(me)
	bm.free()

	ob = bpy.data.objects.new(name, me)
	collection.objects.link(ob)
	ob.parent = arm
	groups = {}
	for i in used:
		for bone, w in src.w[i].items():
			vg = groups.get(bone)
			if vg is None:
				vg = groups[bone] = ob.vertex_groups.new(name=bone)
			vg.add([remap[i]], w, 'REPLACE')
	mod = ob.modifiers.new("Armature", 'ARMATURE')
	mod.object = arm
	ob["tint"] = [c for i in used for c in src.tint[i]]
	ob["fade"] = [src.fade[i] for i in used]
	return ob


def bake_occlusion(objects):
	"""Per vertex: how open the sky above it is, and a touch darker in
	creases. Returns {object name: [0..1]}."""
	verts, tris = [], []
	for ob in objects:
		base = len(verts)
		verts += [v.co.copy() for v in ob.data.vertices]
		tris += [[base + i for i in p.vertices] for p in ob.data.polygons]
	bvh = BVHTree.FromPolygons(verts, tris)
	rng = random.Random(7)
	samples = []
	for _ in range(72):
		r1, r2 = rng.random(), rng.random()
		s = math.sqrt(1 - r1)
		samples.append((s * math.cos(2 * math.pi * r2), s * math.sin(2 * math.pi * r2), math.sqrt(r1)))
	out = {}
	for ob in objects:
		me = ob.data
		me.update()
		normals = [v.normal.copy() for v in me.vertices]
		neighbours = [[] for _ in me.vertices]
		for e in me.edges:
			a, b = e.vertices
			neighbours[a].append(b)
			neighbours[b].append(a)
		ao = []
		for i, v in enumerate(me.vertices):
			n = normals[i]
			t = n.orthogonal().normalized()
			b = n.cross(t)
			hit = 0.0
			origin = v.co + n * 0.0016
			for sx, sy, sz in samples:
				d = t * sx + b * sy + n * sz
				_loc, _n, _idx, dist = bvh.ray_cast(origin, d, 0.11)
				if dist is not None:
					hit += 1.0 - (dist / 0.11) ** 2
			value = 1.0 - 0.62 * hit / len(samples)
			if neighbours[i]:
				curve = sum((me.vertices[j].co - v.co).normalized().dot(n) for j in neighbours[i]) / len(neighbours[i])
				value *= 1.0 - max(0.0, min(0.12, curve * 0.22))
			ao.append(max(0.80 if ob.name.endswith("Hair") else 0.42, min(1.0, value)))
		for _ in range(3):
			ao = [(ao[i] * 2 + sum(ao[j] for j in neighbours[i]) / max(1, len(neighbours[i])) * 2) / 4
				if neighbours[i] else ao[i] for i in range(len(ao))]
		out[ob.name] = ao
	return out


def paint(ob, ao):
	"""Kit UVs, the exported detail colour "Col" and the Blender-only
	"Preview" colour."""
	me = ob.data
	tint = list(ob["tint"])
	fade = list(ob["fade"])
	del ob["tint"], ob["fade"]
	for uv in list(me.uv_layers):
		me.uv_layers.remove(uv)
	me.uv_layers.new(name="UVMap")
	me.uv_layers.new(name="Slot")
	me.color_attributes.new("Col", 'FLOAT_COLOR', 'CORNER')
	me.color_attributes.new("Preview", 'FLOAT_COLOR', 'CORNER')
	uv_num, uv_slot = me.uv_layers["UVMap"], me.uv_layers["Slot"]
	col, prev = me.color_attributes["Col"], me.color_attributes["Preview"]
	slot = me.attributes["slot_id"]
	nail = me.attributes["nail"]
	names = {v: k for k, v in SLOTS.items()}
	for poly in me.polygons:
		sid = slot.data[poly.index].value
		name = names[sid]
		centre = poly.center
		front = centre.y < 0.02
		for li in poly.loop_indices:
			vi = me.loops[li].vertex_index
			p = me.vertices[vi].co
			t = tint[vi * 3:vi * 3 + 3]
			if nail.data[poly.index].value:
				t = [1.0, 0.86, 0.86]
			sash = chevron_v(p) if name == "jersey" and front and centre.z < 1.775 else 0.5
			uv_slot.data[li].uv = (sid + 0.5, sash)
			uv_num.data[li].uv = number_uv(p) if name == "number" else (0.0, 0.0)
			a = ao[vi]
			if name == "fade":
				col.data[li].color = (1.0, fade[vi], 1.0, a)
				base = [s + (h - s) * fade[vi] for s, h in zip(srgb_to_linear(PREVIEW["skin"]), srgb_to_linear(PREVIEW["hair"]))]
				t = [1.0, 1.0, 1.0]
			else:
				col.data[li].color = (t[0], t[1], t[2], a)
				base = srgb_to_linear(PREVIEW[name])
			shade = 0.6 + 0.4 * a
			prev.data[li].color = (base[0] * t[0] * shade, base[1] * t[1] * shade, base[2] * t[2] * shade, 1.0)
	me.uv_layers.active = me.uv_layers["UVMap"]
	me.uv_layers["UVMap"].active_render = True
	me.color_attributes.active_color = me.color_attributes["Col"]
	me.color_attributes.render_color_index = me.color_attributes.find("Col")


def kit_material():
	"""Blender's preview of player_kit.gdshader: the Preview colour, with
	the chevron drawn per pixel from the Slot UV."""
	mat = bpy.data.materials.get(MATERIAL)
	if mat is None:
		mat = bpy.data.materials.new(MATERIAL)
	mat.use_nodes = True
	mat.use_backface_culling = True
	nt = mat.node_tree
	nt.nodes.clear()
	out = nt.nodes.new("ShaderNodeOutputMaterial")
	bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
	bsdf.inputs["Roughness"].default_value = 0.68
	col = nt.nodes.new("ShaderNodeAttribute")
	col.attribute_name = "Preview"
	uv = nt.nodes.new("ShaderNodeUVMap")
	uv.uv_map = "Slot"
	sep = nt.nodes.new("ShaderNodeSeparateXYZ")

	def math_node(op, a, b=None):
		node = nt.nodes.new("ShaderNodeMath")
		node.operation = op
		for i, x in enumerate((a, b)):
			if x is None:
				continue
			if isinstance(x, (int, float)):
				node.inputs[i].default_value = x
			else:
				nt.links.new(x, node.inputs[i])
		return node.outputs[0]

	nt.links.new(uv.outputs["UV"], sep.inputs[0])
	dist = math_node('ABSOLUTE', math_node('SUBTRACT', sep.outputs["Y"], SASH_UV_BASE))
	inside = math_node('LESS_THAN', dist, SASH_SHADER_HALF)
	mixn = nt.nodes.new("ShaderNodeMix")
	mixn.data_type = 'RGBA'
	nt.links.new(inside, mixn.inputs["Factor"])
	nt.links.new(col.outputs["Color"], mixn.inputs["A"])
	accent = srgb_to_linear(PREVIEW["accent"])
	mixn.inputs["B"].default_value = (accent[0], accent[1], accent[2], 1.0)
	nt.links.new(mixn.outputs["Result"], bsdf.inputs["Base Color"])
	nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
	return mat


def joints(arm):
	b = arm.data.bones
	return {n: (b[n].head_local.copy(), b[n].tail_local.copy()) for n in
		("pelvis", "spine1", "spine2", "neck", "head", "shoulder.l", "upperarm.l", "lowerarm.l",
		"hand.l", "upperleg.l", "lowerleg.l", "foot.l")}


def build():
	arm = bpy.data.objects[ARMATURE]
	J = joints(arm)
	half = Mesh()
	rows, hole = trunk_grid(J, half)
	arm_mesh(J, half, rows, hole)
	leg_mesh(J, half, rows)
	eye_mesh(half)
	ear_mesh(half)
	body = Mesh()
	body.extend_mirrored(half)
	catchlights(body)

	boot_half = Mesh()
	boot_mesh(J, boot_half)
	boots = Mesh()
	boots.extend_mirrored(boot_half)

	hair = Mesh()
	hair_mesh(hair)

	col = bpy.data.collections.get("Character")
	mat = kit_material()
	objects = []
	for name, src in (("Body", body), ("Hair", hair), ("Boots", boots)):
		ob = make_object(PREFIX + name, src, col, arm)
		ob.data.materials.clear()
		ob.data.materials.append(mat)
		objects.append(ob)
	ao = bake_occlusion(objects)
	total_v = total_t = 0
	for ob in objects:
		paint(ob, ao[ob.name])
		ob.data.calc_loop_triangles()
		total_v += len(ob.data.vertices)
		total_t += len(ob.data.loop_triangles)
		print("  %-10s %5d verts %6d tris" % (ob.name, len(ob.data.vertices), len(ob.data.loop_triangles)))
	print("build_10thbuild_mesh: %d verts, %d tris" % (total_v, total_t))
	return objects


if __name__ == "__main__":
	build()
	argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	if "--save" in argv:
		bpy.ops.wm.save_mainfile()
		print("build_10thbuild_mesh: saved", bpy.data.filepath)
