"""Build 10, photographic pass: a MakeHuman body on Build 10's own skeleton
and clips. Replaces B10_Body and B10_Hair in 10thbuild.blend and keeps the
boots. See docs/BUILD10_MODEL.md.

    blender assets/blender/10thbuild.blend --background --python tools/blender/build_10thbuild_human.py -- [--save]

Needs the CC0 source files (mh_human.py).
"""

import math
import os
import random
import sys

import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mh_human as mh                                   # noqa: E402
from build_10thbuild_mesh import SLOTS, chevron_v, number_uv      # noqa: E402

ARMATURE = "Armature"
PREFIX = "B10_"

## Who he is: the shaping targets on MakeHuman's young man. Identity carried
## over from the first Build 10: square jaw, lean cheeks, V torso.
MUSCLE, LEAN, IDEAL = 1.0, 0.22, 0.80
DETAILS = (
	("head/head-square", 0.30), ("chin/chin-width-incr", 0.30), ("chin/chin-prominent-incr", 0.25),
	("chin/chin-height-incr", 0.10), ("cheek/l-cheek-bones-incr", 0.35), ("cheek/r-cheek-bones-incr", 0.35),
	("cheek/l-cheek-volume-decr", 0.25), ("cheek/r-cheek-volume-decr", 0.25),
	("torso/torso-vshape-incr", 0.40), ("torso/torso-muscle-dorsi-incr", 0.45),
	("torso/torso-muscle-pectoral-incr", 0.30), ("stomach/stomach-tone-incr", 0.80),
	("neck/neck-scale-vert-decr", 0.45), ("neck/neck-scale-horiz-incr", 0.20),
) + tuple(("%s/%s-%s-incr" % (folder, side, part), amount) for side in ("l", "r") for folder, part, amount in (
	("arms", "upperarm-shoulder-muscle", 0.75), ("arms", "upperarm-muscle", 0.65), ("arms", "lowerarm-muscle", 0.55),
	("legs", "upperleg-muscle", 0.60), ("legs", "lowerleg-muscle", 0.60),
))
## The top of the skull (m): as the first Build 10's, under its hair.
HEAD_TOP = 2.172
## The head a touch under the body's own scale: nearer eight heads tall.
HEAD_SCALE = 0.95

TEXTURES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "characters", "10thbuild")
SKIN_TEXTURE = mh.SYSTEM + "/skins/young_caucasian_male/young_lightskinned_male_diffuse.png"
HAIR_RGB = (0.16, 0.11, 0.075)
## The review renders' team colours (sRGB); the game takes TeamKit's.
KIT = {"jersey": (0.07, 0.11, 0.22), "accent": (0.93, 0.68, 0.16), "trim": (0.90, 0.89, 0.84),
	"shorts": (0.07, 0.09, 0.17), "socks": (0.07, 0.11, 0.22), "tape": (0.86, 0.85, 0.81)}

SIDES = (("l", 1.0), ("r", -1.0))
FINGERS = ("index", "middle", "ring", "pinky")


def ramp(x, a, b):
	t = np.clip((x - a) / (b - a), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


def bump(x):
	return np.maximum(0.0, 1.0 - x * x)


# ── fitting the body to the skeleton ───────────────────────────────────

def bone_points(arm):
	return {b.name: (np.array(b.head_local), np.array(b.tail_local)) for b in arm.data.bones}


def _frame(d, lat):
	u = d / np.linalg.norm(d)
	v = lat - u * np.dot(lat, u)
	v /= np.linalg.norm(v)
	return np.stack((u, v, np.cross(u, v)), axis=1)


class Framed:
	"""As mh.Segment, with the roll about the bone pinned by a second
	direction on each side (the knuckle line, for a hand)."""

	def __init__(self, a, b, c, d, lat_a, lat_b, girth):
		along = np.linalg.norm(d - c) / np.linalg.norm(b - a)
		u = (b - a) / np.linalg.norm(b - a)
		stretch = girth * np.eye(3) + (along - girth) * np.outer(u, u)
		self.m = _frame(d - c, lat_b) @ _frame(b - a, lat_a).T @ stretch
		self.a, self.c = a, c

	def __call__(self, p):
		return (p - self.a) @ self.m.T + self.c


class Twisted:
	"""A forearm: the roll the hand needs, built up from the elbow to the
	wrist so that neither end wrings."""

	def __init__(self, segment, c, d, angle):
		self.segment = segment
		self.c = c
		self.axis = (d - c) / np.linalg.norm(d - c)
		self.length = np.linalg.norm(d - c)
		self.angle = angle

	def __call__(self, p):
		q = self.segment(p) - self.c
		s = np.clip(q @ self.axis / self.length, 0.0, 1.0)
		a = (self.angle * s)[:, None]
		k = self.axis
		q = q * np.cos(a) + np.cross(k, q) * np.sin(a) + np.outer(q @ k, k) * (1.0 - np.cos(a))
		return q + self.c


class Trunk:
	"""Torso, neck and head move as one piece: at game scale MakeHuman's upper
	body already sits within a few centimetres of the skeleton's, and fitting
	it bone by bone squashed the chest into a shelf. `profile` rows are
	(height, x scale, y shift, z shift), heights in the scaled body."""

	def __init__(self, scale, floor, profile, head=1.0, neck=(0.0, 0.0, 0.0)):
		self.scale = scale
		self.floor = floor
		self.table = np.array(profile, dtype=float)
		self.head = head
		self.neck = np.array(neck)

	def __call__(self, p):
		q = (p - (0.0, 0.0, self.floor)) * self.scale
		h = self.table[:, 0]
		out = q.copy()
		out[:, 0] *= np.interp(q[:, 2], h, self.table[:, 1])
		out[:, 1] += np.interp(q[:, 2], h, self.table[:, 2])
		out[:, 2] += np.interp(q[:, 2], h, self.table[:, 3])
		if self.head != 1.0:
			out = (out - self.neck) * self.head + self.neck
		return out


## (height, x scale, y shift, z shift): hips and shoulders in to the skeleton's
## pivots, the pelvis down to its lower hip joint.
TRUNK_PROFILE = (
	(0.80, 0.90, 0.000, -0.080), (1.10, 0.90, 0.000, -0.085), (1.20, 0.92, 0.000, -0.080),
	(1.35, 0.95, 0.000, -0.050), (1.55, 0.93, 0.012, -0.025), (1.73, 0.89, 0.024, -0.008),
	(1.86, 0.96, 0.028, -0.004), (2.20, 1.00, 0.030, -0.004),
)
## The top of the neck, about which the head is scaled.
NECK_TOP = (0.0, -0.02, 1.86)


def segments(joints, bones, scale, floor):
	"""{MakeHuman bone: transform} onto the skeleton `bones`."""
	def j(name, end=0):
		return joints[name][end]

	def t(name, end=0):
		return bones[name][end]

	seg = {}
	trunk = Trunk(scale, floor, TRUNK_PROFILE)
	seg["head"] = Trunk(scale, floor, TRUNK_PROFILE, HEAD_SCALE, NECK_TOP)
	for name in ("neck_01", "pelvis", "spine_01", "spine_02", "spine_03", "Root", "clavicle_l", "clavicle_r"):
		seg[name] = trunk
	for s, _sign in SIDES:
		sh, el, wr = t("upperarm." + s), t("lowerarm." + s), t("hand." + s)
		seg["upperarm_" + s] = mh.Segment(j("upperarm_" + s), j("lowerarm_" + s), sh, el, scale)
		# The hand: wrist to middle knuckle, rolled so the knuckle line
		# (little finger to index) lies as the skeleton's does.
		lat_a = j("index_01_" + s) - j("pinky_01_" + s)
		lat_b = t("index1." + s) - t("pinky1." + s)
		seg["hand_" + s] = Framed(j("hand_" + s), j("middle_01_" + s), wr, t("middle1." + s), lat_a, lat_b, scale)
		fore = mh.Segment(j("lowerarm_" + s), j("hand_" + s), el, wr, scale * 0.97)
		axis = (wr - el) / np.linalg.norm(wr - el)

		def across(v):
			v = v - axis * np.dot(v, axis)
			return v / np.linalg.norm(v)

		have = across(fore.m @ lat_a)
		want = across(lat_b)
		angle = math.atan2(np.dot(np.cross(have, want), axis), np.dot(have, want))
		seg["lowerarm_" + s] = Twisted(fore, el, wr, angle)
		for f in FINGERS:
			one, two = f + "1." + s, f + "2." + s
			knee = t(two)
			near = knee + (t(two, 1) - knee) * 0.55
			for k, (a, b, c, d) in enumerate((
					(j(f + "_01_" + s), j(f + "_02_" + s), t(one), knee),
					(j(f + "_02_" + s), j(f + "_03_" + s), knee, near),
					(j(f + "_03_" + s), j(f + "_03_" + s, 1), near, t(two, 1)))):
				seg["%s_%02d_%s" % (f, k + 1, s)] = Framed(a, b, c, d, lat_a, lat_b, scale * 0.96)
		palm_a = j("middle_01_" + s) - j("hand_" + s)
		palm_b = t("middle1." + s) - wr
		knee = t("thumb2." + s)
		near = knee + (t("thumb2." + s, 1) - knee) * 0.5
		for k, (a, b, c, d) in enumerate((
				(j("thumb_01_" + s), j("thumb_02_" + s), t("thumb1." + s), knee),
				(j("thumb_02_" + s), j("thumb_03_" + s), knee, near),
				(j("thumb_03_" + s), j("thumb_03_" + s, 1), near, t("thumb2." + s, 1)))):
			seg["thumb_%02d_%s" % (k + 1, s)] = Framed(a, b, c, d, palm_a, palm_b, scale * 0.96)
		hip, knee_at, ankle = t("upperleg." + s), t("lowerleg." + s), t("foot." + s)
		seg["thigh_" + s] = mh.Segment(j("thigh_" + s), j("calf_" + s), hip, knee_at, scale)
		seg["calf_" + s] = mh.Segment(j("calf_" + s), j("foot_" + s), knee_at, ankle, scale)
		toe = ankle + (t("foot." + s, 1) - ankle) * 0.72
		seg["foot_" + s] = mh.Segment(j("foot_" + s), j("ball_" + s), ankle, toe, scale * 0.9)
		seg["ball_" + s] = mh.Segment(j("ball_" + s), j("ball_" + s, 1), toe, t("foot." + s, 1), scale * 0.9)
	return seg


# ── weights on the skeleton ────────────────────────────────────────────

def _target_bone(name):
	base, _, side = name.rpartition("_")
	if side not in ("l", "r"):
		return {"Root": "pelvis", "spine_01": "spine1", "spine_02": "spine1", "spine_03": "spine2",
			"neck_01": "neck"}.get(name, name)
	simple = {"clavicle": "shoulder", "upperarm": "upperarm", "lowerarm": "lowerarm", "hand": "hand",
		"thigh": "upperleg", "calf": "lowerleg", "foot": "foot", "ball": "foot"}
	if base in simple:
		return "%s.%s" % (simple[base], side)
	finger, _, k = base.rpartition("_")
	return "%s%d.%s" % (finger, min(int(k), 2), side)


def skeleton_weights(positions, normals, mh_weights, bones):
	"""MakeHuman's weights on Build 10's bones, with its corrective bones
	(elbow, knee, biceps, forearm twist) given their share."""
	out = []
	for i, source in enumerate(mh_weights):
		w = {}
		for name, v in source.items():
			bone = _target_bone(name)
			w[bone] = w.get(bone, 0.0) + v
		p, n = positions[i], normals[i]
		for s, _sign in SIDES:
			upper, lower = "upperarm." + s, "lowerarm." + s
			a, b = w.get(upper, 0.0), w.get(lower, 0.0)
			if a + b > 0.0:
				shoulder, elbow, wrist = bones[upper][0], bones[lower][0], bones["hand." + s][0]
				ue = (elbow - shoulder) / np.linalg.norm(elbow - shoulder)
				uf = (wrist - elbow) / np.linalg.norm(wrist - elbow)
				length, length2 = np.linalg.norm(elbow - shoulder), np.linalg.norm(wrist - elbow)
				past = float(np.dot(p - elbow, uf))
				at = float(np.dot(p - shoulder, ue)) if past < 0.0 else length + past
				fix = 0.72 * float(bump((at - length) / 0.062))
				bic = 0.6 * float(bump((at - 0.205) / 0.105) * ramp(-n[1], 0.25, 0.85))
				twist = float(ramp(at - length, 0.07, length2 - 0.015))
				w[upper] = a * (1.0 - fix) * (1.0 - bic)
				w["biceps." + s] = a * (1.0 - fix) * bic
				w[lower] = b * (1.0 - fix) * (1.0 - twist)
				w["forearmtwist." + s] = b * (1.0 - fix) * twist
				w["elbowfix." + s] = (a + b) * fix
			thigh, shin = "upperleg." + s, "lowerleg." + s
			a, b = w.get(thigh, 0.0), w.get(shin, 0.0)
			if a + b > 0.0:
				knee = bones[shin][0]
				fix = 0.66 * float(bump((p[2] - knee[2]) / 0.068) * (0.55 + 0.45 * ramp(-p[1], -0.04, 0.05)))
				w[thigh] = a * (1.0 - fix)
				w[shin] = b * (1.0 - fix)
				w["kneefix." + s] = (a + b) * fix
		top = sorted(((v, k) for k, v in w.items() if v > 0.004), reverse=True)[:4]
		total = sum(v for v, _ in top)
		out.append({k: v / total for v, k in top})
	return out


# ── the fitted body ────────────────────────────────────────────────────

def vertex_normals(positions, faces):
	normals = np.zeros_like(positions)
	for f in faces:
		q = positions[f]
		if len(f) == 4:
			n = np.cross(q[2] - q[0], q[3] - q[1])
		else:
			n = sum(np.cross(q[i], q[(i + 1) % len(f)]) for i in range(len(f)))
		normals[f] += n
	length = np.linalg.norm(normals, axis=1)
	return normals / np.maximum(length, 1e-12)[:, None]


def body(arm):
	"""The fitted body: positions, normals, quads, corner UVs, weights."""
	verts, uvs, faces = mh.shaped(MUSCLE, LEAN, IDEAL, DETAILS)
	joints = mh.joints(verts)
	bones = bone_points(arm)
	kept = [(vi, ti) for g, vi, ti in faces if g == "body"]
	quads = [vi for vi, _ in kept]
	uv = [[uvs[t] for t in ti] for _, ti in kept]
	raw = mh.to_blender(verts[:mh.BODY_VERTS])
	scale = (HEAD_TOP - 0.03) / (raw[:, 2].max() - raw[:, 2].min())
	seg = segments(joints, bones, scale, raw[:, 2].min())
	source = mh.weights()
	positions = mh.fit(raw, source, seg)
	normals = vertex_normals(positions, quads)
	return {"verts": verts, "positions": positions, "normals": normals, "faces": quads, "uvs": uv,
		"weights": skeleton_weights(positions, normals, source, bones), "mh_weights": source,
		"segments": seg, "scale": scale, "bones": bones}


# ── review materials ───────────────────────────────────────────────────

## Slots the shader draws from another's code (brows and lashes live on the
## hair surface).
SHADER_SLOT = {"brows": "hair", "lashes": "hair"}


def material(name, colour=(1, 1, 1), image=None, roughness=0.6, alpha=False, sss=0.0, tint=None):
	mat = bpy.data.materials.get(name) or bpy.data.materials.new(name)
	mat.use_nodes = True
	nt = mat.node_tree
	nt.nodes.clear()
	out = nt.nodes.new("ShaderNodeOutputMaterial")
	bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
	bsdf.inputs["Roughness"].default_value = roughness
	linear = tuple(c ** 2.2 for c in colour) + (1.0,)
	bsdf.inputs["Base Color"].default_value = linear
	if sss > 0.0:
		bsdf.inputs["Subsurface Weight"].default_value = sss
		bsdf.inputs["Subsurface Radius"].default_value = (1.0, 0.45, 0.22)
		bsdf.inputs["Subsurface Scale"].default_value = 0.008
	if image is not None:
		tex = nt.nodes.new("ShaderNodeTexImage")
		tex.image = bpy.data.images.load(image, check_existing=True)
		nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
		if alpha:
			if tint is None:
				nt.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
			else:
				nt.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
				nt.links.remove(bsdf.inputs["Base Color"].links[0])
				bsdf.inputs["Base Color"].default_value = tuple(c ** 2.2 for c in tint) + (1.0,)
	nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
	return mat


def skin_material():
	"""The skin atlas, mixed toward hair by Col's green (fade and stubble)."""
	mat = material("B10_Skin", image=SKIN_TEXTURE, roughness=0.48, sss=1.0)
	nt = mat.node_tree
	bsdf = next(n for n in nt.nodes if n.type == 'BSDF_PRINCIPLED')
	tex = next(n for n in nt.nodes if n.type == 'TEX_IMAGE')
	col = nt.nodes.new("ShaderNodeAttribute")
	col.attribute_name = "Col"
	sep = nt.nodes.new("ShaderNodeSeparateColor")
	mix = nt.nodes.new("ShaderNodeMix")
	mix.data_type = 'RGBA'
	nt.links.new(col.outputs["Color"], sep.inputs[0])
	nt.links.new(sep.outputs["Green"], mix.inputs["Factor"])
	nt.links.new(tex.outputs["Color"], mix.inputs["A"])
	mix.inputs["B"].default_value = tuple(c ** 2.2 for c in HAIR_RGB) + (1.0,)
	nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
	return mat


def card_material():
	"""hair_atlas.png tinted with the hair colour, as the game's hair shader."""
	mat = material("B10_Card", image=os.path.join(TEXTURES, "hair_atlas.png"), alpha=True, roughness=0.55)
	nt = mat.node_tree
	bsdf = next(n for n in nt.nodes if n.type == 'BSDF_PRINCIPLED')
	tex = next(n for n in nt.nodes if n.type == 'TEX_IMAGE')
	tex.image.colorspace_settings.name = 'Non-Color'
	mix = nt.nodes.new("ShaderNodeMix")
	mix.data_type = 'RGBA'
	mix.blend_type = 'MULTIPLY'
	mix.inputs["Factor"].default_value = 1.0
	nt.links.new(tex.outputs["Color"], mix.inputs["A"])
	mix.inputs["B"].default_value = tuple(min(1.0, 2.0 * c ** 2.2) for c in HAIR_RGB) + (1.0,)
	nt.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
	return mat


def preview_materials():
	eye = mh.SYSTEM + "/eyes/materials/brown_eye.png"
	cards = card_material()
	return {
		"fade": skin_material(), "eyes": material("B10_Eyes", image=eye, roughness=0.08),
		"jersey": material("B10_Jersey", KIT["jersey"], roughness=0.8),
		"number": material("B10_Jersey", KIT["jersey"], roughness=0.8),
		"accent": material("B10_Accent", KIT["accent"], roughness=0.8),
		"trim": material("B10_Trim", KIT["trim"], roughness=0.75),
		"shorts": material("B10_Shorts", KIT["shorts"], roughness=0.65),
		"socks": material("B10_Socks", KIT["socks"], roughness=0.85),
		"tape": material("B10_Tape", KIT["tape"], roughness=0.85),
		"hair": cards, "brows": cards, "lashes": cards,
	}


# ── meshes ─────────────────────────────────────────────────────────────

class Mesh:
	"""Polygons with UVs per corner and, per vertex, a position, a normal,
	skeleton weights and a slot-independent set of values."""

	def __init__(self):
		self.pos, self.nrm, self.w = [], [], []
		self.faces, self.uv, self.slot = [], [], []

	@staticmethod
	def of(positions, normals, weights, faces, uvs, slot="fade"):
		m = Mesh()
		m.pos = [np.array(p) for p in positions]
		m.nrm = [np.array(n) for n in normals]
		m.w = list(weights)
		m.faces = [list(f) for f in faces]
		m.uv = [[np.array(c) for c in u] for u in uvs]
		m.slot = [slot] * len(faces)
		return m

	def P(self):
		return np.array(self.pos)

	def compact(self):
		used = sorted({i for f in self.faces for i in f})
		at = {i: k for k, i in enumerate(used)}
		self.pos = [self.pos[i] for i in used]
		self.nrm = [self.nrm[i] for i in used]
		self.w = [self.w[i] for i in used]
		self.faces = [[at[i] for i in f] for f in self.faces]
		return self

	def add(self, other):
		base = len(self.pos)
		self.pos += other.pos
		self.nrm += other.nrm
		self.w += other.w
		self.faces += [[base + i for i in f] for f in other.faces]
		self.uv += other.uv
		self.slot += other.slot
		return self


def cut(m, field, both=False):
	"""The part of `m` where field(positions, mesh) > 0, its edge cut cleanly
	along zero. With `both`, nothing is dropped: the faces are split there and
	the return is (mesh, [True where positive])."""
	values = field(m.P(), m)
	out = Mesh()
	out.pos, out.nrm, out.w = list(m.pos), list(m.nrm), list(m.w)
	cache = {}
	sides = []

	def crossing(a, b):
		key = (min(a, b), max(a, b))
		t = values[key[0]] / (values[key[0]] - values[key[1]])
		if key not in cache:
			lo, hi = key
			cache[key] = len(out.pos)
			out.pos.append(m.pos[lo] * (1 - t) + m.pos[hi] * t)
			n = m.nrm[lo] * (1 - t) + m.nrm[hi] * t
			out.nrm.append(n / max(np.linalg.norm(n), 1e-12))
			w = {k: v * (1 - t) for k, v in m.w[lo].items()}
			for k, v in m.w[hi].items():
				w[k] = w.get(k, 0.0) + v * t
			top = sorted(((v, k) for k, v in w.items() if v > 0.004), reverse=True)[:4]
			total = sum(v for v, _ in top)
			out.w.append({k: v / total for v, k in top})
		return cache[key], (t if key[0] == a else 1 - t)

	for face, uvs, slot in zip(m.faces, m.uv, m.slot):
		for positive in ((True, False) if both else (True,)):
			poly, puv = [], []
			for i, a in enumerate(face):
				j = (i + 1) % len(face)
				b = face[j]
				ia, ib = values[a] > 0, values[b] > 0
				if ia == positive:
					poly.append(a)
					puv.append(uvs[i])
				if ia != ib:
					v, t = crossing(a, b)
					poly.append(v)
					puv.append(uvs[i] * (1 - t) + uvs[j] * t)
			if len(poly) >= 3:
				out.faces.append(poly)
				out.uv.append(puv)
				out.slot.append(slot)
				sides.append(positive)
	if both:
		return out, sides
	return out.compact()


def paint_slot(m, field, slot, only=None):
	"""Split `m` along field's zero and give the positive side `slot`."""
	out, sides = cut(m, field, both=True)
	out.slot = [slot if (pos and (only is None or s in only)) else s for s, pos in zip(out.slot, sides)]
	return out


def face_normal(m, f):
	p = [m.pos[i] for i in f]
	n = np.zeros(3)
	for k in range(1, len(p) - 1):
		n += np.cross(p[k] - p[0], p[k + 1] - p[0])
	return n / max(np.linalg.norm(n), 1e-12)


def face_centre(m, f):
	return sum(m.pos[i] for i in f) / len(f)


# ── the kit, cut from the body's own surface ───────────────────────────

ARM_BONES = ("upperarm.", "biceps.", "elbowfix.", "lowerarm.", "forearmtwist.", "hand.",
	"thumb", "index", "middle", "ring", "pinky")


def arm_weight(m):
	return np.array([sum(v for k, v in w.items() if k.startswith(ARM_BONES)) for w in m.w])


def g_neck(p):
	"""Metres below the neckline, which sits higher behind than in front."""
	angle = np.abs(np.arctan2(p[:, 0], -(p[:, 1] - 0.005)))
	line = np.interp(angle, (0.0, 0.5, 1.0, 1.6, 2.3, math.pi), (1.772, 1.786, 1.818, 1.842, 1.850, 1.852))
	return line - p[:, 2]


def g_arm(p, m):
	"""Metres inside the armhole."""
	limit = np.interp(p[:, 2], (1.30, 1.48, 1.55, 1.62, 1.70, 1.76, 1.82), (0.30, 0.235, 0.208, 0.192, 0.188, 0.188, 0.190))
	return np.minimum(limit - np.abs(p[:, 0]), (0.75 - arm_weight(m)) * 0.4)


def g_binding(p, m):
	return np.minimum(g_neck(p), g_arm(p, m))


def g_jersey(p, m):
	return np.minimum(g_binding(p, m), p[:, 2] - 1.115)


def g_shorts(p, m):
	hands = (0.30 - arm_weight(m)) * 0.2
	return np.minimum(np.minimum(p[:, 2] - 0.805, 1.178 - p[:, 2]), hands)


def g_socks(p, m):
	return np.minimum(p[:, 2] - 0.112, 0.552 - p[:, 2])


def g_skin(p, m):
	"""Bare skin, and a margin under every cloth edge."""
	hidden = np.maximum(np.maximum(g_jersey(p, m), g_shorts(p, m)), g_socks(p, m))
	return np.minimum(0.022 - hidden, p[:, 2] - 0.125)


def region(body, field):
	"""The part of the body under one garment, its rings split first so the
	cloth can fold and its edge runs smooth."""
	return cut(subdivide(cut(body, lambda p, m: field(p, m) + 0.035)), field)


def paint_band(m, lo, hi, slot):
	"""A level stripe. Split at each edge in turn: one cut on the band itself
	misses any polygon taller than it."""
	for z in (lo, hi):
		m, _ = cut(m, lambda p, m, z=z: p[:, 2] - z, both=True)
	m.slot = [slot if lo < face_centre(m, f)[2] < hi else s for f, s in zip(m.faces, m.slot)]
	return m


def smooth(m, rounds, weight=0.5):
	"""Laplacian, the cloth's edges held."""
	near = [set() for _ in m.pos]
	edges = {}
	for f in m.faces:
		for i, a in enumerate(f):
			b = f[(i + 1) % len(f)]
			near[a].add(b)
			near[b].add(a)
			key = (min(a, b), max(a, b))
			edges[key] = edges.get(key, 0) + 1
	rim = {v for e, n in edges.items() if n == 1 for v in e}
	for _ in range(rounds):
		new = list(m.pos)
		for i, nb in enumerate(near):
			if nb and i not in rim:
				new[i] = m.pos[i] * (1 - weight) + sum(m.pos[j] for j in nb) / len(nb) * weight
		m.pos = new


def wobble(p, seed):
	"""A cheap smooth noise, -1..1."""
	a = np.sin(p[:, 0] * 61.0 + p[:, 2] * 37.0 + seed) + np.sin(p[:, 1] * 53.0 - p[:, 2] * 71.0 + seed * 2.3)
	return (a + np.sin((p[:, 0] - p[:, 1]) * 97.0 + seed * 5.1)) / 3.0


def subdivide(m):
	"""Each polygon into quads round its middle: the body's own rings are too
	far apart to carry cloth folds."""
	out = Mesh()
	out.pos, out.nrm, out.w = list(m.pos), list(m.nrm), list(m.w)
	mids = {}

	def mix(ids):
		k = len(out.pos)
		out.pos.append(sum(out.pos[i] for i in ids) / len(ids))
		n = sum(out.nrm[i] for i in ids)
		out.nrm.append(n / max(np.linalg.norm(n), 1e-12))
		w = {}
		for i in ids:
			for bone, v in out.w[i].items():
				w[bone] = w.get(bone, 0.0) + v / len(ids)
		top = sorted(((v, b) for b, v in w.items()), reverse=True)[:4]
		total = sum(v for v, _ in top)
		out.w.append({b: v / total for v, b in top})
		return k

	for f, uvs, slot in zip(m.faces, m.uv, m.slot):
		centre = mix(f)
		cuv = sum(uvs) / len(uvs)
		edge = []
		for i, a in enumerate(f):
			b = f[(i + 1) % len(f)]
			key = (min(a, b), max(a, b))
			if key not in mids:
				mids[key] = mix([a, b])
			edge.append((mids[key], (uvs[i] + uvs[(i + 1) % len(f)]) / 2))
		for i, a in enumerate(f):
			out.faces.append([a, edge[i][0], centre, edge[i - 1][0]])
			out.uv.append([uvs[i], edge[i][1], cuv, edge[i - 1][1]])
			out.slot.append(slot)
	return out


def garment(m, offset, rounds, folds=None, slot="jersey"):
	base = m.P().copy()
	normal = np.array(m.nrm)
	off = offset(base)
	m.pos = list(base + normal * off[:, None])
	smooth(m, rounds)
	p = m.P()
	# Smoothing must not sink the cloth into what it covers.
	gap = np.einsum("ij,ij->i", p - base, normal)
	p += normal * np.maximum(0.0, off * 0.75 - gap)[:, None]
	if folds is not None:
		p += normal * folds(p)[:, None]
	m.pos = list(p)
	m.slot = [slot] * len(m.faces)
	return m


def jersey_folds(p):
	z, x = p[:, 2], p[:, 0]
	angle = np.arctan2(x, -(p[:, 1] - 0.01))
	waist = bump((z - 1.205) / 0.085)
	out = 0.0036 * waist * np.sin(z * 145.0 + 2.4 * np.sin(angle * 2.0 + 0.6) + wobble(p, 1.3))
	pit = bump(np.hypot(np.abs(x) - 0.17, z - 1.52) / 0.12)
	out += 0.0026 * pit * np.sin((np.abs(x) * 0.8 + z * 0.9) * 210.0 + wobble(p, 4.0))
	return out + 0.0007 * wobble(p * 1.7, 9.0) + 0.0015


def shorts_folds(p):
	z, x = p[:, 2], p[:, 0]
	crotch = bump(np.hypot(x * 0.9, z - 0.99) / 0.15)
	out = 0.0040 * crotch * np.sin(np.arctan2(z - 0.99, np.abs(x) + 0.02) * 11.0 + wobble(p, 2.0))
	hang = bump((z - 0.86) / 0.11)
	out += 0.0030 * hang * np.sin(np.arctan2(np.abs(x) - 0.125, -p[:, 1]) * 7.0 + z * 20.0)
	return out + 0.0015


def sock_folds(p):
	z = p[:, 2]
	return 0.0016 * bump((z - 0.17) / 0.08) * np.sin(z * 330.0 + 4.0 * wobble(p, 7.0)) + 0.0004


def forearm_past(p, bones, side):
	"""Metres past the elbow along the forearm."""
	elbow, wrist = bones["lowerarm." + side][0], bones["hand." + side][0]
	u = (wrist - elbow) / np.linalg.norm(wrist - elbow)
	return (p - elbow) @ u


def kit(body, bones):
	"""The bare skin that shows, and the clothes over it."""
	skin = cut(body, g_skin)
	jersey = garment(region(body, g_jersey), lambda p: np.full(len(p), 0.0058), 12, jersey_folds)
	# Binding round the neck and armholes.
	jersey = paint_slot(jersey, lambda p, m: 0.012 - g_binding(p, m), "trim")
	# Side panels, by which way the body under the cloth faces.
	jersey = paint_slot(jersey, lambda p, m: np.minimum(
		np.abs(np.array(m.nrm)[:, 0]) - 0.85, np.minimum(1.56 - p[:, 2], np.abs(p[:, 0]) - 0.10)),
		"accent", ("jersey",))
	shorts = garment(region(body, g_shorts),
		lambda p: np.interp(p[:, 2], (0.80, 0.90, 1.05, 1.13, 1.18), (0.021, 0.017, 0.012, 0.0118, 0.0122)),
		14, shorts_folds, "shorts")
	shorts = paint_slot(shorts, lambda p, m: np.minimum(
		np.abs(np.array(m.nrm)[:, 0]) - 0.90, np.abs(p[:, 0]) - 0.14), "accent")
	shorts = paint_slot(shorts, lambda p, m: p[:, 2] - 1.150, "trim")
	socks = garment(region(body, g_socks), lambda p: np.full(len(p), 0.0034), 6, sock_folds, "socks")
	for lo, hi in ((0.462, 0.484), (0.508, 0.530)):
		socks = paint_band(socks, lo, hi, "accent")
	wrist = np.linalg.norm(bones["hand.l"][0] - bones["lowerarm.l"][0])

	def g_tape(p, m):
		past = forearm_past(p, bones, "l")
		on_arm = (arm_weight(m) - 0.5) * 0.1 + np.where(p[:, 0] > 0.4, 0.0, -1.0)
		return np.minimum(np.minimum(past - (wrist - 0.050), (wrist - 0.006) - past), on_arm)

	tape = garment(cut(body, g_tape), lambda p: np.full(len(p), 0.0022), 1, None, "tape")
	return skin, jersey, shorts, socks, tape


def slot_number(jersey):
	"""Where the number is drawn."""
	for i, f in enumerate(jersey.faces):
		n, c = sum(jersey.nrm[v] for v in f) / len(f), face_centre(jersey, f)
		if jersey.slot[i] == "jersey" and n[1] > 0.45 and abs(c[0]) < 0.185 and 1.33 < c[2] < 1.62:
			jersey.slot[i] = "number"


# ── hair line and stubble (painted on the skin) ────────────────────────

## (angle round the head from the front, height): where hair starts. Heights
## are above the eyes (m).
HAIRLINE = ((0.0, 0.082), (0.45, 0.084), (0.75, 0.076), (1.0, 0.050), (1.20, 0.012), (1.40, 0.000),
	(1.62, 0.030), (1.85, 0.010), (2.15, -0.052), (2.5, -0.072), (math.pi, -0.080))


def head_angle(p, eye):
	return np.abs(np.arctan2(p[:, 0], -(p[:, 1] - (eye[1] + 0.085))))


def hair_rise(p, eye):
	"""Metres above the hairline."""
	line = np.interp(head_angle(p, eye), [a for a, _ in HAIRLINE], [h for _, h in HAIRLINE])
	return p[:, 2] - (eye[2] + line)


def fade_values(p, eye):
	"""How far the skin mixes toward hair: the faded sides, then stubble."""
	angle = head_angle(p, eye)
	rise = hair_rise(p, eye)
	on_head = (p[:, 2] > eye[2] - 0.11) & (np.abs(p[:, 0]) < 0.13)
	scalp = ramp(rise, -0.012, 0.006) * (0.55 + 0.40 * ramp(rise, 0.0, 0.075))
	scalp = np.where(on_head, scalp, 0.0)
	below = eye[2] - p[:, 2]
	jaw = ramp(below, 0.052, 0.072) * (1.0 - ramp(below, 0.135, 0.165)) * (1.0 - ramp(angle, 0.85, 1.35))
	lips = bump((below - 0.083) / 0.018) * (1.0 - ramp(np.abs(p[:, 0]), 0.026, 0.038))
	jaw = np.where(on_head & (p[:, 1] < eye[1] + 0.07), jaw * (1.0 - lips) * 0.20, 0.0)
	return np.maximum(scalp, jaw)


# ── eyes, brows, lashes ────────────────────────────────────────────────

def proxy(b, mhclo_path, obj_path, slot, keep=None):
	"""A fitted MakeHuman asset, carried through the same fit as the body."""
	raw, _refs = mh.mhclo(mhclo_path, b["verts"])
	_, uvs, faces = mh.load_obj(obj_path)
	positions = mh.fit(mh.to_blender(raw), [{"head": 1.0}] * len(raw), b["segments"])
	quads = [vi for _, vi, _ in faces]
	corner = [[uvs[t] for t in ti] for _, _, ti in faces]
	normals = vertex_normals(positions, quads)
	if keep is not None:
		picked = [(f, c) for f, c in zip(quads, corner) if keep(sum(np.array(x) for x in c) / len(c))]
		quads, corner = [f for f, _ in picked], [c for _, c in picked]
	return Mesh.of(positions, normals, [{"head": 1.0}] * len(raw), quads, corner, slot).compact()


def parts(b):
	e = mh.SYSTEM + "/eyes/high-poly/high-poly"
	# The clear cornea over each eye is mapped to a see-through corner of the
	# texture; drawn solid it blacks the eyes out, so it goes.
	eyes = proxy(b, e + ".mhclo", e + ".obj", "eyes", lambda uv: not (uv[0] > 0.86 and uv[1] < 0.13))
	brow = mh.SYSTEM + "/eyebrows/eyebrow010/eyebrow010"
	lash = mh.SYSTEM + "/eyelashes/eyelashes01/eyelashes01"
	return eyes, proxy(b, brow + ".mhclo", brow + ".obj", "brows"), proxy(b, lash + ".mhclo", lash + ".obj", "lashes")


## (angle round the head from the front, height above the eyes): the sides are
## cut back to here and the skin under them faded; the front and back keep theirs.
SIDE_CUT = ((0.0, -1.0), (0.75, -1.0), (1.0, 0.030), (1.6, 0.048), (2.15, 0.026), (2.5, -1.0), (math.pi, -1.0))
## (u, v, width, height) of each part in hair_atlas.png, v from the bottom.
ATLAS = {"hair": (0.0, 0.0, 0.5, 1.0), "brows": (0.5, 0.5, 0.25, 0.5), "lashes": (0.75, 0.5, 0.25, 0.5)}


def in_atlas(m):
	u, v, w, h = ATLAS[m.slot[0]]
	m.uv = [[np.array((u + c[0] * w, v + c[1] * h)) for c in face] for face in m.uv]
	return m


def hair(b, eye):
	"""A CC0 short cut made his: sides faded, the back grown into a short
	mullet. Its loose strips of tufts are dropped; drawn here they read as dirt."""
	d = mh.SYSTEM + "/hair/short01/short01"
	m = proxy(b, d + ".mhclo", d + ".obj", "hair", lambda uv: uv[0] < 0.69 and uv[1] < 0.935)
	m = cut(m, lambda p, m: p[:, 2] - (eye[2] + np.interp(head_angle(p, eye),
		[a for a, _ in SIDE_CUT], [h for _, h in SIDE_CUT])))
	p = m.P()
	back = ramp(head_angle(p, eye), 1.9, 2.6) * ramp(eye[2] + 0.015 - p[:, 2], 0.0, 0.085)
	p[:, 2] -= 0.052 * back
	p[:, 1] += 0.010 * back
	m.pos = list(p)
	m.nrm = list(vertex_normals(p, m.faces))
	return m


# ── blender objects ────────────────────────────────────────────────────

def bake_occlusion(obj_meshes, rays=64, reach=0.11):
	"""Per vertex of each Mesh: how open it is to the sky."""
	verts, polys = [], []
	for m in obj_meshes:
		base = len(verts)
		verts += [Vector(p) for p in m.pos]
		polys += [[base + i for i in f] for f in m.faces]
	tree = BVHTree.FromPolygons(verts, polys)
	rng = random.Random(7)
	samples = []
	for _ in range(rays):
		r1, r2 = rng.random(), rng.random()
		s = math.sqrt(1 - r1)
		samples.append((s * math.cos(2 * math.pi * r2), s * math.sin(2 * math.pi * r2), math.sqrt(r1)))
	out = []
	for m in obj_meshes:
		normals = vertex_normals(m.P(), m.faces)
		ao = []
		for p, n in zip(m.pos, normals):
			n = Vector(n)
			if n.length < 0.5:
				ao.append(1.0)
				continue
			t = n.orthogonal().normalized()
			c = n.cross(t)
			hit = 0.0
			origin = Vector(p) + n * 0.0025
			for sx, sy, sz in samples:
				dist = tree.ray_cast(origin, t * sx + c * sy + n * sz, reach)[3]
				if dist is not None:
					hit += 1.0 - (dist / reach) ** 2
			ao.append(max(0.40, 1.0 - 0.70 * hit / len(samples)))
		near = [set() for _ in m.pos]
		for f in m.faces:
			for i, a in enumerate(f):
				near[a].add(f[(i + 1) % len(f)])
				near[f[(i + 1) % len(f)]].add(a)
		for _ in range(2):
			ao = [(ao[i] + sum(ao[j] for j in near[i]) / len(near[i])) / 2 if near[i] else ao[i]
				for i in range(len(ao))]
		out.append(ao)
	return out


def make_object(name, m, arm, collection, materials, ao, fade):
	"""The Mesh as a skinned object, with what player_kit_photo.gdshader
	reads: UV the skin atlas (or the part's own), Slot = (slot, chevron), and
	the colour "Col" = (fade on skin, box position on the number; alpha how
	open). `materials` is {slot: Blender material} for the review renders."""
	old = bpy.data.objects.get(name)
	if old is not None:
		me = old.data
		bpy.data.objects.remove(old, do_unlink=True)
		bpy.data.meshes.remove(me)
	me = bpy.data.meshes.new(name)
	me.from_pydata([tuple(p) for p in m.pos], [], m.faces)
	assert len(me.polygons) == len(m.faces), "%s: %d faces lost" % (name, len(m.faces) - len(me.polygons))
	me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
	used = []
	for slot in m.slot:
		if materials[slot] not in used:
			used.append(materials[slot])
	for mat in used:
		me.materials.append(mat)
	uv_map = me.uv_layers.new(name="UVMap")
	uv_slot = me.uv_layers.new(name="Slot")
	col = me.color_attributes.new("Col", 'FLOAT_COLOR', 'CORNER')
	for poly, slot in zip(me.polygons, m.slot):
		poly.material_index = used.index(materials[slot])
		sid = SLOTS[SHADER_SLOT.get(slot, slot)]
		front = face_normal(m, m.faces[poly.index])[1] < 0.15
		for k, li in enumerate(poly.loop_indices):
			i = m.faces[poly.index][k]
			p = m.pos[i]
			sash = chevron_v(Vector(p)) if slot in ("jersey", "number") and front else 0.5
			uv_map.data[li].uv = m.uv[poly.index][k]
			uv_slot.data[li].uv = (sid + 0.5, sash)
			colour = (1.0, 1.0, 1.0)
			if slot == "fade":
				colour = (1.0, float(fade[i]), 1.0)
			elif slot == "number":
				u, v = number_uv(Vector(p))
				colour = (u, v, 0.0)
			col.data[li].color = (colour[0], colour[1], colour[2], ao[i])
	me.uv_layers.active = me.uv_layers["UVMap"]
	me.color_attributes.active_color = col
	ob = bpy.data.objects.new(name, me)
	collection.objects.link(ob)
	ob.parent = arm
	groups = {}
	for i, w in enumerate(m.w):
		for bone, v in w.items():
			if bone not in groups:
				groups[bone] = ob.vertex_groups.new(name=bone)
			groups[bone].add([i], v, 'REPLACE')
	ob.modifiers.new("Armature", 'ARMATURE').object = arm
	return ob


def remove(name):
	old = bpy.data.objects.get(name)
	if old is not None:
		bpy.data.objects.remove(old, do_unlink=True)


def build():
	arm = bpy.data.objects[ARMATURE]
	collection = bpy.data.collections.get("Character")
	b = body(arm)
	whole = Mesh.of(b["positions"], b["normals"], b["weights"], b["faces"], b["uvs"])
	eyes, brows, lashes = parts(b)
	eye = eyes.P()[eyes.P()[:, 0] > 0].mean(axis=0)
	locks = hair(b, eye)
	skin, jersey, shorts, socks, tape = kit(whole, b["bones"])
	slot_number(jersey)
	all_body = Mesh()
	for m in (skin, jersey, shorts, socks, tape, eyes):
		all_body.add(m)
	hairy = Mesh()
	for m in (locks, brows, lashes):
		hairy.add(in_atlas(m))
	ao_body, ao_hair = bake_occlusion([all_body, hairy])
	fade = fade_values(all_body.P(), eye)
	materials = preview_materials()
	remove(PREFIX + "Hair")
	make_object(PREFIX + "Body", all_body, arm, collection, materials, ao_body, fade)
	make_object(PREFIX + "Hair", hairy, arm, collection, materials, ao_hair, np.zeros(len(hairy.pos)))
	print("build_10thbuild_human: scale %.3f, eye %s" % (b["scale"], np.round(eye, 3)))
	print("  faces", ", ".join("%s %d" % (n, len(m.faces)) for n, m in (("skin", skin), ("jersey", jersey),
		("shorts", shorts), ("socks", socks), ("tape", tape), ("eyes", eyes), ("hair", locks))))
	for name in ("Body", "Hair", "Boots"):
		me = bpy.data.objects[PREFIX + name].data
		me.calc_loop_triangles()
		print("  %-6s %6d verts %6d tris" % (name, len(me.vertices), len(me.loop_triangles)))
	return b


if __name__ == "__main__":
	build()
	argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	if "--save" in argv:
		bpy.ops.wm.save_mainfile()
