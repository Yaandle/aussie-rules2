"""Builds Build 8's ("8thbuild") player mesh on 6thbuild's own Armature.

Build 8 is Build 7's generator (build_7thbuild_mesh.py) retuned to the
2026-11-20 reference image (docs/BUILD8_MODEL.md): a stronger athlete,
longer and looser shorts, a V-neck guernsey with a diagonal sash, banded
socks, and a fuller, side-swept haircut. Same skeleton, clips and anchors
as Build 7 and Build 6, so it plays exactly the same.

Run with assets/blender/8thbuild.blend open. That file started as a byte
copy of 7thbuild.blend (itself a copy of 6thbuild.blend), so it has the
same Armature, the same actions (Build 7's gaits and idle included) and
the same IK helpers. This script only ever touches meshes and materials:
it deletes the copy's Build 7 (or Build 6) meshes if they're still there
(gone from the COPY only; 7thbuild.blend is never opened for writing) and
generates five parts, parented to the untouched Armature. Re-running
replaces them, so tune the tables below and run it again rather than
hand-editing the result.

    blender assets/blender/8thbuild.blend --background --python tools/blender/build_8thbuild_mesh.py -- --save

or from the Scripting tab / the Blender MCP: exec this file, then save.

Why it's generated rather than sculpted: every part is a loft of rings
along a bone, so each vertex knows exactly where it sits on the skeleton.
That gives two things a hand-modelled mesh has to earn:

* Deliberate topology. Every joint gets a ring on the pivot plus a support
  ring either side, and that's where the extra geometry goes; a long
  straight segment gets two or three rings and no more.
* Explicit skin weights. Build 6's Body and Shirt didn't take Blender's
  automatic (heat) weights at all (one coarse box overlapping everything).
  Here each ring's weights are written from its position: 50/50 on a
  joint's pivot ring, a short blend either side, rigid in between. Cloth
  and the skin under it use the SAME weight functions at the same height
  (torso_w, ankle_foot), so a bend moves them together instead of pushing
  one through the other.

Parts that meet at a ball joint (arm into the guernsey, thigh into the
shorts, hand into the forearm, neck into the head) overlap rather than
weld: the inner part ends in a dome centred on the joint's pivot, rigid to
its own bone, so it turns in place and never opens a gap. That's the
standard low-poly trick, and it keeps each part a clean tube. The
guernsey's shoulder yoke tucks its outer end inside the deltoid's dome for
the same reason: a raised arm turns the dome over it.

Shading is flat. The facets are meant to be seen, so the profile tables
run in straight tapers between a few deliberate kinks (a muscle's edge, a
hem, the jaw), and a joint's support rings sit on those straight runs where
they can: on a straight taper the bands between rings face the same way
and don't show.

Kit: one material, Kit_Mat, for everything. Each face carries a kit slot
(SLOTS below) as the integer part of its "Slot" UV, which Godot imports as
UV2; materials/player_kit.gdshader colours each slot from per-player
instance parameters that HumanoidRig sets (docs/BUILD7_MODEL.md). The
"number" faces on the back carry a planar projection of the number box in
their "UVMap" UV, and the shader draws the player's own number there. The
"Col" colour attribute is only the preview look (Blender, and the .glb if
it's opened without the shader). export_8thbuild.py joins the five parts
into one mesh, so a player is one skinned mesh and one draw.

Gameplay doesn't read any of this. The skeleton (bone names, rests,
hierarchy) is 6thbuild's, unchanged, and every gameplay anchor and every
ragdoll body is built from the skeleton (PhysicsRagdoll.BODIES), not the
mesh. See docs/BUILD7_MODEL.md.
"""

import math
import sys

import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

ARMATURE = "Armature"
BUILD6_MESHES = ["Body", "Shirt", "Shorts", "Shoes",
	"B7_Body", "B7_Hair", "B7_Guernsey", "B7_Shorts", "B7_Boots"]
PREFIX = "B8_"
MATERIAL = "Kit_Mat"

FORWARD = Vector((0.0, -1.0, 0.0))   # Blender: the rig faces -Y
UP = Vector((0.0, 0.0, 1.0))
SIDE = Vector((1.0, 0.0, 0.0))

## Kit slot per face. The numbers are the contract with
## materials/player_kit.gdshader (its SLOT_* constants): change both or
## neither.
SLOTS = {
	"skin": 0, "jersey": 1, "number": 2, "trim": 3, "shorts": 4, "socks": 5,
	"boot": 6, "sole": 7, "studs": 8, "hair": 9, "eyes": 10, "mouth": 11,
	# Build 8: the band round each sock, in the kit's accent colour.
	"accent": 12,
	# Build 8: the whites of the eyes (the "eyes" faces are now the irises).
	"eyewhite": 13,
}

## Preview colours (sRGB): Blender's viewport and the .glb's vertex colours.
## In the game the shader's per-player colours replace them.
##
## Build 8 previews in the reference image's kit: black with a red sash and
## red sock bands.
PREVIEW = {
	"skin": (0.80, 0.56, 0.40), "jersey": (0.07, 0.07, 0.08), "number": (0.07, 0.07, 0.08),
	"trim": (0.07, 0.07, 0.08), "shorts": (0.07, 0.07, 0.08), "socks": (0.07, 0.07, 0.08),
	"boot": (0.10, 0.10, 0.11), "sole": (0.05, 0.05, 0.06), "studs": (0.55, 0.55, 0.57),
	"hair": (0.13, 0.09, 0.06), "eyes": (0.05, 0.05, 0.06), "mouth": (0.50, 0.30, 0.22),
	"accent": (0.78, 0.12, 0.12), "eyewhite": (0.86, 0.84, 0.80),
}

## The sash (Build 8): a diagonal band from the left shoulder to the right
## hip, as in the reference image. It isn't geometry: a band cut from faces
## would be jagged on a loft whose faces run round the body, so each
## guernsey vertex carries its distance across the sash (a plane through
## the body, seen front-on, so the same band runs over the shoulder and
## down the back) in the Slot UV's V, offset by SASH_UV_BASE. The shader
## draws the band where that distance is under its half width, crisp at any
## size. Build 7's V is a flat 0.5, under SASH_UV_BASE - 0.5, so the same
## shader never draws a sash on it. SASH_TOP and SASH_BOTTOM are points on
## the band's centre line, (x, z) in metres (+x is the body's left).
##
## Second pass, from the reference: steeper (29° off vertical, was 34°),
## wider (SASH_HALF_WIDTH), and running down to the lower hem.
SASH_TOP = (0.205, 1.820)
SASH_BOTTOM = (-0.150, 1.180)
SASH_UV_BASE = 2.0
## The band's half width (m), for the preview colours only: the game's is
## SASH_HALF_WIDTH in player_kit.gdshader. Keep them equal.
SASH_HALF_WIDTH = 0.068
## Every slot that can carry the sash: the guernsey and the number on it.
SASH_SLOTS = ("jersey", "number")

## The number box on the back, as seen from behind: centre (x, z) and size
## (w, h) in metres. Faces of the guernsey's back inside it are "number"
## faces; their UVMap maps the box to 0..1 (u from the viewer's left).
## player_kit.gdshader's NUMBER_BOX_ASPECT is w / h: change both together.
NUMBER_CENTRE = (0.004, 1.565)
NUMBER_SIZE = (0.360, 0.260)


# ── small helpers ─────────────────────────────────────────────────────

def clamp01(x):
	return 0.0 if x < 0.0 else 1.0 if x > 1.0 else x


def ramp(x, x0, x1):
	return clamp01((x - x0) / (x1 - x0))


def lerp(a, b, t):
	return a + (b - a) * t


def blend(a, b, t):
	"""Weights a -> b by t (0 = all a)."""
	if t <= 0.0:
		return {a: 1.0}
	if t >= 1.0:
		return {b: 1.0}
	return {a: 1.0 - t, b: t}


def bone(name):
	b = bpy.data.objects[ARMATURE].data.bones[name]
	return b.head_local.copy(), b.tail_local.copy()


def frame(axis, side_sign):
	"""(axis, side, front): front is FORWARD made perpendicular to the
	axis; side points away from the body's midline (side_sign +1 = left,
	+X). For an arm in the A-pose that's up-and-out, for a leg straight
	out."""
	a = axis.normalized()
	f = (FORWARD - a * FORWARD.dot(a)).normalized()
	s = f.cross(a).normalized() * side_sign
	return a, s, f


def profile_point(c, s, f, theta, prof):
	"""A point on a ring: theta 0 = side (out), 90 = front, 180 = in,
	270 = back. prof: out/in/front/back radii, a squareness ("sq": 2 is an
	ellipse, higher is boxier, for flat planes like a chest) and optional
	bulges [(deg, width deg, amount)] for muscle shapes."""
	co, si = math.cos(theta), math.sin(theta)
	e = 2.0 / prof.get("sq", 2.0)
	cx = math.copysign(abs(co) ** e, co)
	cy = math.copysign(abs(si) ** e, si)
	rs = prof["out"] if co >= 0.0 else prof["in"]
	rf = prof["front"] if si >= 0.0 else prof["back"]
	p = s * (cx * rs) + f * (cy * rf)
	for deg, width, amount in prof.get("bulge", ()):
		d = math.degrees(math.atan2(math.sin(theta - math.radians(deg)), math.cos(theta - math.radians(deg))))
		k = 1.0 - (d / width) ** 2
		if k > 0.0:
			p += p.normalized() * (amount * k)
	return c + p


def P(out, inn, front, back, bulge=(), sq=2.0):
	return {"out": out, "in": inn, "front": front, "back": back, "bulge": bulge, "sq": sq}


def srgb_to_linear(c):
	return tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c)


# ── mesh assembly ─────────────────────────────────────────────────────

class Part:
	"""Vertices with weights and faces with kit slots, oriented as they're
	added (no normal recalculation guesswork on thin lips)."""

	def __init__(self, name):
		self.name = name
		self.co = []
		self.w = []
		self.faces = []

	def v(self, co, w):
		total = sum(w.values())
		self.co.append(Vector(co))
		self.w.append({k: x / total for k, x in w.items() if x > 1e-4})
		return len(self.co) - 1

	def ring(self, pts, w):
		return [self.v(p, w(p) if callable(w) else w) for p in pts]

	def face(self, idx, slot, out):
		"""`out`: a direction the face should point along, or a point it
		should point away from (Vector wrapped in a tuple: (point,))."""
		n = self.normal(idx)
		pts = [self.co[i] for i in idx]
		centre = sum(pts, Vector()) / len(pts)
		ref = (centre - out[0]) if isinstance(out, tuple) else out
		if n.dot(ref) < 0.0:
			idx = list(reversed(idx))
		self.faces.append((list(idx), slot))

	def normal(self, idx):
		"""Newell's normal: holds for quads and n-gons alike."""
		pts = [self.co[i] for i in idx]
		n = Vector()
		for a, b in zip(pts, pts[1:] + pts[:1]):
			n += Vector(((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y)))
		return n

	def bridge(self, ra, rb, slot, ca, cb, closed=True, hint=None, slots=None):
		"""Quads between two rings of equal size. Each face points away
		from the line ca-cb (radially) unless `hint` gives a direction."""
		n = len(ra)
		axis = cb - ca
		for i in range(n if closed else n - 1):
			j = (i + 1) % n
			quad = [ra[i], ra[j], rb[j], rb[i]]
			if hint is not None:
				out = hint
			else:
				centre = sum((self.co[k] for k in quad), Vector()) / 4.0
				t = (centre - ca).dot(axis) / max(axis.length_squared, 1e-9)
				out = (ca + axis * t,)
			self.face(quad, slots[i] if slots else slot, out)

	def cap(self, ring, apex, w, slot, closed=True):
		a = self.v(apex, w)
		centre = sum((self.co[k] for k in ring), Vector()) / len(ring)
		out = (self.co[a] - centre)
		n = len(ring)
		for i in range(n if closed else n - 1):
			self.face([ring[i], ring[(i + 1) % n], a], slot, out)
		return a

	def loft(self, rings, slot, n, phase, frame_fn, slot_fn=None):
		"""rings: [(centre, axis, prof, weights)], built in order and bridged.
		Returns the vertex index lists."""
		out = []
		for c, axis, prof, w in rings:
			a, s, f = frame_fn(axis)
			pts = [profile_point(c, s, f, phase + 2.0 * math.pi * i / n, prof) for i in range(n)]
			out.append(self.ring(pts, w))
		for k in range(len(rings) - 1):
			self.bridge(out[k], out[k + 1], slot_fn(k) if slot_fn else slot, rings[k][0], rings[k + 1][0])
		return out

	def bvh(self, faces=None):
		faces = self.faces if faces is None else faces
		return BVHTree.FromPolygons([tuple(c) for c in self.co], [f for f, _ in faces])


def kit_material():
	"""The one material every part uses. Its base colour reads the "Col"
	attribute, so Blender (and a .glb opened without the game's shader)
	shows the preview colours; the game swaps in player_kit.gdshader."""
	m = bpy.data.materials.get(MATERIAL)
	if m is None:
		m = bpy.data.materials.new(MATERIAL)
	m.use_nodes = True
	m.diffuse_color = (0.8, 0.8, 0.8, 1.0)
	m.roughness = 0.75
	nt = m.node_tree
	bsdf = nt.nodes.get("Principled BSDF")
	col = nt.nodes.get("Slot colour")
	if col is None:
		col = nt.nodes.new("ShaderNodeVertexColor")
		col.name = "Slot colour"
		col.location = (-300.0, 200.0)
	col.layer_name = "Col"
	if bsdf is not None:
		nt.links.new(col.outputs["Color"], bsdf.inputs["Base Color"])
		bsdf.inputs["Roughness"].default_value = 0.75
		bsdf.inputs["Metallic"].default_value = 0.0
	return m


def sash_v(p):
	"""Signed distance (m) from the sash's centre line, in the body's
	front-on plane, plus SASH_UV_BASE."""
	(x0, z0), (x1, z1) = SASH_TOP, SASH_BOTTOM
	d = Vector((x1 - x0, z1 - z0)).normalized()
	return SASH_UV_BASE + (p.x - x0) * d.y - (p.z - z0) * d.x


def number_uv(p):
	"""Planar projection of the number box, seen from behind: u runs from
	the viewer's left (+X on a body facing -Y) to their right."""
	(cx, cz), (w, h) = NUMBER_CENTRE, NUMBER_SIZE
	return ((cx + w * 0.5 - p.x) / w, (p.z - (cz - h * 0.5)) / h)


def build_object(part, arm_obj, collection):
	name = PREFIX + part.name
	old = bpy.data.objects.get(name)
	if old is not None:
		old_me = old.data
		bpy.data.objects.remove(old, do_unlink=True)
		bpy.data.meshes.remove(old_me, do_unlink=True)
	me = bpy.data.meshes.new(name)
	me.from_pydata([tuple(c) for c in part.co], [], [f for f, _ in part.faces])
	# The slot goes on as a face attribute before validate(), which keeps
	# attributes in step if it ever has to drop a face.
	slot_attr = me.attributes.new("slot_id", 'INT', 'FACE')
	for i, (_, slot) in enumerate(part.faces):
		slot_attr.data[i].value = SLOTS[slot]
	me.validate()
	me.update()
	me.materials.append(kit_material())
	uv_num = me.uv_layers.new(name="UVMap")
	uv_slot = me.uv_layers.new(name="Slot")
	col = me.color_attributes.new("Col", 'FLOAT_COLOR', 'CORNER')
	names = {v: k for k, v in SLOTS.items()}
	SASH_IDS = {SLOTS[k] for k in SASH_SLOTS}
	slot_attr = me.attributes["slot_id"]
	for poly in me.polygons:
		poly.material_index = 0
		poly.use_smooth = False
		sid = slot_attr.data[poly.index].value
		rgb = srgb_to_linear(PREVIEW[names[sid]])
		accent = srgb_to_linear(PREVIEW["accent"])
		for li in poly.loop_indices:
			vi = me.loops[li].vertex_index
			uv_slot.data[li].uv = (sid + 0.5, sash_v(me.vertices[vi].co) if sid in SASH_IDS else 0.5)
			uv_num.data[li].uv = number_uv(me.vertices[vi].co) if sid == SLOTS["number"] else (0.0, 0.0)
			c = rgb
			if sid in SASH_IDS and abs(sash_v(me.vertices[vi].co) - SASH_UV_BASE) < SASH_HALF_WIDTH:
				c = accent   # preview only: per corner, so its edge is soft
			col.data[li].color = (c[0], c[1], c[2], 1.0)
	me.uv_layers.active = uv_num
	uv_num.active_render = True
	me.color_attributes.active_color = col
	ob = bpy.data.objects.new(name, me)
	collection.objects.link(ob)
	ob.parent = arm_obj
	groups = {}
	for i, w in enumerate(part.w):
		for b, x in w.items():
			vg = groups.get(b)
			if vg is None:
				vg = ob.vertex_groups.new(name=b)
				groups[b] = vg
			vg.add([i], x, 'REPLACE')
	mod = ob.modifiers.new("Armature", 'ARMATURE')
	mod.object = arm_obj
	return ob


# ── weights shared by skin and cloth ──────────────────────────────────

def spine_y(z):
	"""The spine's y at height z, from the bones (it leans a touch)."""
	ph, pt = bone("pelvis")
	_, s1t = bone("spine1")
	if z <= pt.z:
		return lerp(ph.y, pt.y, ramp(z, ph.z, pt.z))
	return lerp(pt.y, s1t.y, ramp(z, pt.z, s1t.z))


def torso_w(p):
	"""Guernsey, shorts waist, collar: pelvis -> spine1 -> spine2 by
	height, the shoulder (clavicle) bones over the top of each shoulder,
	and a touch of head at the collar."""
	z = p.z
	a = ramp(z, 1.30, 1.43)
	b = ramp(z, 1.58, 1.69)
	w = {"pelvis": 1.0 - a, "spine1": a * (1.0 - b), "spine2": a * b}
	sh = ramp(abs(p.x), 0.11, 0.20) * ramp(z, 1.62, 1.74) * 0.55
	if sh > 0.0:
		w = {k: x * (1.0 - sh) for k, x in w.items()}
		w["shoulder.l" if p.x > 0.0 else "shoulder.r"] = sh
	# The guernsey's shoulder cap rides on the deltoid: its outer edge
	# takes a share of the upper arm, so a hanging arm rounds the cap down
	# over it and a raised one lifts it, as the fabric over a real shoulder
	# does. Rigid to the clavicle, the cap's corner stood out over a hanging
	# arm like a shoulder pad.
	#
	# Build 8 (third pass): the cap is gone (the strap stops on the top of
	# the deltoid), so only a little of the arm reaches the armhole's top:
	# at 30% a hanging arm pulled the strap's end down off the deltoid and
	# left a notch between them.
	ua = ramp(abs(p.x), 0.200, 0.250) * ramp(z, 1.70, 1.78) * 0.10
	if ua > 0.0:
		w = {k: x * (1.0 - ua) for k, x in w.items()}
		w["upperarm.l" if p.x > 0.0 else "upperarm.r"] = ua
	hd = ramp(z, 1.83, 1.90) * 0.5
	if hd > 0.0:
		w = {k: x * (1.0 - hd) for k, x in w.items()}
		w["head"] = hd
	return w


def ankle_foot(z):
	"""Share of the foot bone by height: the boot and the sock inside it
	use the same number, so a pointed or flexed foot moves them alike.

	Build 8 (animation audit, 2026-11-20): the blend starts at 0.11 m, not
	Build 7's 0.085, so the boot stays rigid on the foot up to just under
	its collar and the sock above bends instead. From 0.085 the boot's
	upper bent like a sock at a pointed foot (kick, tackled, takedown):
	squashed to 11% of its rest length in front of the ankle and stretched
	1.9x behind it. Now 37% and 1.6x, and only at the collar's top edge;
	check_8thbuild_deform.py finds no sock through the boot."""
	return 1.0 - ramp(z, 0.110, 0.17)


# ── legs ──────────────────────────────────────────────────────────────

## Leg rings, metres down the leg from the hip pivot (K = the knee pivot).
## theta: 0 out, 90 front, 180 in, 270 back. Everything above 0.20 is
## inside the shorts, and it's a slim cone from a small dome on the hip
## pivot rather than a thigh: the shorts round the hip follow the pelvis
## (or blend it with the thigh, and a blend caves in at a bent joint's
## crease), so anything of the thigh further from the pivot than they are
## sweeps out through them as the hip bends. A thigh-sized ring there came
## through the front of the hip in every running stride and 4 cm through
## the crease in a dive. 6thbuild's hip joints sit far out on the hips, so
## in front of each pivot there's only ~5 cm of shorts: the cone keeps
## inside that. The visible thigh starts under the hem.
def thigh_table(K):
	return [
		# No dome above the pivot: nothing shows there, and a dome's top
		# came out under the seat when a kneeling thigh (the takedown)
		# turned it into the blended seat.
		(-0.008, P(0.022, 0.022, 0.022, 0.022)),
		(0.010, P(0.030, 0.029, 0.028, 0.031)),
		(0.045, P(0.030, 0.029, 0.028, 0.032)),
		(0.095, P(0.034, 0.032, 0.030, 0.036)),
		(0.140, P(0.052, 0.044, 0.040, 0.050)),
		# Under the longer shorts now, so Build 7's size: a fuller ring here
		# crossed the shorts at the crease in the sprint (run_fwd_l/r).
		(0.215, P(0.084, 0.084, 0.093, 0.088)),
		# Build 8: the reference's footballer's thighs. The shorts' hem is
		# now at 0.262, so the quads show from there: an outer sweep
		# (vastus lateralis), a teardrop of vastus medialis low and inside,
		# hamstrings behind.
		# Third pass (2026-11-21): ~12% slimmer through the quads and the
		# teardrop smaller, for the turnaround's athletic legs (the first
		# pass's quads read as bulky), and a longer, straighter taper into
		# the knee so the thigh runs into it rather than stopping on it.
		# 2026-11-25 (match the reference side by side): ~6% back on
		# through the quads, the teardrop a little fuller.
		# The ring just under the hem stays at the first 2026-11-25 size:
		# fuller there, the thigh crossed the shorts' hem in every bent-hip
		# clip (bounce, kick, marks).
		(0.295, P(0.093, 0.090, 0.109, 0.099, ((50, 40, 0.007), (270, 35, 0.006)))),
		# Side on (2026-11-25): deeper front to back, the quads in front
		# and the hamstrings behind.
		(0.370, P(0.090, 0.094, 0.106, 0.095, ((135, 30, 0.012), (40, 35, 0.007), (270, 40, 0.006)))),
		(0.428, P(0.074, 0.086, 0.086, 0.078, ((140, 28, 0.011),))),
		(K - 0.020, P(0.063, 0.066, 0.068, 0.061)),
		# Knee: the kneecap's flat front, the hamstring tendons either side
		# behind.
		(K, P(0.061, 0.061, 0.068, 0.058)),
		(K + 0.030, P(0.060, 0.060, 0.061, 0.064)),
		(K + 0.058, P(0.063, 0.063, 0.058, 0.074)),
		# Build 8: the reference's socks sit at mid-calf, so the top of the
		# calf is bare skin: the inner head of gastrocnemius the bigger and
		# lower one, both bulging behind.
		# 2026-11-25: fuller calves behind and inside, the reference's
		# diamond, ~10% more at the back.
		# Third 2026-11-25 pass: back down from 0.108/0.114 behind ("the
		# calves are too big"), a little under the first pass.
		(K + 0.105, P(0.072, 0.079, 0.061, 0.096, ((235, 30, 0.009), (305, 30, 0.004)))),
		(K + 0.150, P(0.074, 0.082, 0.062, 0.098, ((235, 30, 0.010), (305, 30, 0.004)))),
		# 2026-11-25: the sock now starts lower (sock_table), so the calf's
		# lower half and the start of the Achilles taper are skin too.
		(K + 0.205, P(0.070, 0.077, 0.060, 0.090, ((235, 30, 0.007),))),
		(K + 0.250, P(0.064, 0.070, 0.057, 0.080)),
	]


def sock_table(K):
	return [
		# Build 8: the sock's top at mid-calf, a few millimetres proud of the
		# skin above it so the cuff has an edge, then the accent band a
		# couple of centimetres under it (SOCK_BAND: the faces between the
		# second and third rings), as in the reference.
		# 2026-11-25 (side by side with the reference): the top at ~55% of
		# the way down the shin, below the calf's belly, the band just under
		# it. It was at mid-calf (K + 0.166), which hid the calf and read as
		# long socks next to the reference's.
		(K + 0.276, P(0.064, 0.069, 0.059, 0.078)),   # sock top
		(K + 0.296, P(0.061, 0.065, 0.057, 0.073)),
		(K + 0.320, P(0.057, 0.060, 0.055, 0.067)),
		(K + 0.360, P(0.051, 0.052, 0.050, 0.058)),
		(K + 0.410, P(0.045, 0.045, 0.045, 0.047)),
		(K + 0.452, P(0.040, 0.040, 0.042, 0.041)),   # just above the boot's collar
		# Inside the boot from here, and no lower than the ankle pivot: a
		# sock ring further down rode a fully pointed foot (tackled) up and
		# out through the back of the boot's collar.
		(K + 0.500, P(0.034, 0.034, 0.036, 0.031)),
	]


## Which of sock_table's face strips is the accent band (0 = the strip
## between its first two rings).
SOCK_BAND = (1,)


def build_legs(skin):
	"""Thigh dome (inside the shorts) to ankle (inside the boot), one tube
	per leg: skin to just under the knee, then sock."""
	for sfx, sign in ((".l", 1.0), (".r", -1.0)):
		hip, knee = bone("upperleg" + sfx)
		_, ankle = bone("lowerleg" + sfx)
		thigh_dir = (knee - hip).normalized()
		shin_dir = (ankle - knee).normalized()
		K = (knee - hip).length
		ul, ll, ft = "upperleg" + sfx, "lowerleg" + sfx, "foot" + sfx

		def leg_point(t):
			"""Centre and axis t metres down the leg from the hip pivot."""
			if t <= K:
				return hip + thigh_dir * t, thigh_dir
			return knee + shin_dir * (t - K), shin_dir

		def knee_w(t):
			return blend(ul, ll, ramp(t, K - 0.05, K + 0.06))

		def foot_w(t, z):
			"""Per vertex, by its own height: the boot is weighted that
			way, and a sock ring weighted by its centre's height moved
			apart from the boot round it when the foot pointed."""
			share = ankle_foot(z)
			base = knee_w(t)
			if share <= 0.0:
				return base
			out = {k: x * (1.0 - share) for k, x in base.items()}
			out[ft] = out.get(ft, 0.0) + share
			return out

		thigh, sock = thigh_table(K), sock_table(K)
		rings = []
		for t, prof in thigh + sock:
			c, axis = leg_point(t)
			rings.append((c, axis, prof, lambda p, t=t: foot_w(t, p.z)))
		n_skin = len(thigh)

		def slots(k):
			if k < n_skin - 1:
				return "skin"
			return "accent" if k - n_skin in SOCK_BAND else "socks"

		lofted = skin.loft(rings, None, 14, 0.0, lambda ax: frame(ax, sign), slots)
		top_c, _ = leg_point(-0.018)
		skin.cap(lofted[0], top_c, {ul: 1.0}, "skin")
		end_c, _ = leg_point(K + 0.525)
		skin.cap(lofted[-1], end_c, foot_w(K + 0.525, end_c.z), "socks")


# ── arms and hands ────────────────────────────────────────────────────

## Build 8: radius scale on the upper arm and forearm (not the elbow).
## 2026-11-25: 1.30 (was 1.20), the reference's arms side by side.
## Third 2026-11-25 pass: 1.22 ("the biceps are too big").
ARM_BULK = 1.22
## The clavicle's share of the dome over the shoulder joint (build_arms'
## arm_w). 0.35 first: hanging, the dome's top stayed so high it pressed
## flat into one bright facet; 0.22 keeps it round.
CLAV_SHARE = 0.22


def build_arms(skin):
	"""Shoulder dome to wrist. theta 0 is up-and-out in the A-pose (the
	side of the deltoid), 90 front, 180 the armpit side, 270 behind."""
	for sfx, sign in ((".l", 1.0), (".r", -1.0)):
		sh, elbow = bone("upperarm" + sfx)
		_, wrist = bone("lowerarm" + sfx)
		ua_dir = (elbow - sh).normalized()
		la_dir = (wrist - elbow).normalized()
		E = (elbow - sh).length
		W = E + (wrist - elbow).length
		ua, la, hd = "upperarm" + sfx, "lowerarm" + sfx, "hand" + sfx

		def arm_point(t):
			if t <= E:
				return sh + ua_dir * t, ua_dir
			return elbow + la_dir * (t - E), la_dir

		clav = "shoulder" + sfx

		def arm_w(t):
			# Third 2026-11-25 pass: the dome over the joint and the top of
			# the deltoid take a share of the clavicle (CLAV_SHARE at the dome,
			# none by 8 cm down the arm). Rigid to the upper arm, the dome
			# swung out with the arm as a ball: hanging, it pulled away from
			# the trapezius and the chest and the arm read as stuck on the
			# side. Now the top of the shoulder stays where the shoulder is
			# and the deltoid stretches down over the joint into the arm.
			if t < 0.08:
				share = CLAV_SHARE * ramp(t, 0.08, -0.04)
				if share > 0.0:
					return {clav: share, ua: 1.0 - share}
			if t < E + 0.06:
				return blend(ua, la, ramp(t, E - 0.07, E + 0.06))
			return blend(la, hd, ramp(t, W - 0.03, W + 0.05) * 0.5)

		# A lean AFL player's arm (about 186 cm and 84 kg is the league's
		# average), sized against Build 6's: an upper arm of ~0.055 m radius
		# on this 2.15 m rig, an elbow under the forearm's width. The first
		# polish had a bodybuilder's arm (a 0.088 deltoid, a 0.079 biceps
		# and an elbow as wide as the upper arm), which read as a separate
		# ball on the side of a narrow guernsey. The deltoid now starts
		# inside the guernsey's shoulder cap and only its lower half shows,
		# so the shoulder line runs from the collar over the cap and down
		# the arm in one sweep.
		table = [
			# Build 8 (third pass): the guernsey no longer covers the
			# shoulder, so the deltoid is the shoulder: a round cap over the
			# joint, close to a sphere on the pivot so a raised or swung arm
			# turns it in place, meeting the strap's end at its top, and its
			# inner side tucked under the strap and the armhole. Then a
			# straight taper to its insertion, a step in to the biceps.
			(-0.062, P(0.020, 0.020, 0.020, 0.020)),
			# 2026-11-25: the cap's top over the joint is smaller, so the
			# deltoid's bulk sits on the arm's side under the strap rather
			# than standing above the shoulder line as a block.
			(-0.050, P(0.040, 0.036, 0.040, 0.040)),
			(-0.030, P(0.060, 0.050, 0.058, 0.058)),
			# 2026-11-25: the cap ~7% fuller out and in front (the
			# reference's round, heavy deltoids).
			# Third 2026-11-25 pass: deeper front to back (side on, the
			# reference's deltoid is the arm's widest part and then tapers
			# in a third of the way down; ours was no wider than the arm
			# below it, so the arm read as a tube under the guernsey).
			(-0.006, P(0.088, 0.060, 0.088, 0.086, ((0, 50, 0.006),))),
			(0.032, P(0.099, 0.061, 0.096, 0.093, ((0, 50, 0.009), (90, 40, 0.005)))),
			(0.080, P(0.084, 0.058, 0.084, 0.082)),
			# 2026-11-25: the insertion no longer pinches in (it was 0.050
			# out against the deltoid's 0.080, a notch that made the
			# deltoid read as a ball stuck on a tube). The reference's
			# deltoid runs down into the arm.
			# Third 2026-11-25 pass, side on: the upper arm below the
			# deltoid ~20% shallower front to back (with ARM_BULK it was
			# ~0.14 m deep, as deep as the deltoid, so side on the arm was
			# one thick slab from shoulder to elbow; the reference's is
			# ~0.10 below a deltoid that stands out).
			# 2026-12-01: ~7% slimmer at the insertion, so seen from the front
			# the deltoid reads as a round cap over a narrower arm; the arm
			# was one straight tube from the deltoid to the elbow.
			(0.125, P(0.054, 0.047, 0.048, 0.047)),       # the deltoid's insertion
			# Biceps in front, the triceps behind: a long, lean upper arm.
			# Biceps in front and triceps behind, narrower seen from the
			# front than the deltoid, so the upper arm tapers from it.
			# Third 2026-11-25 pass: the biceps' front 0.058 (was 0.068),
			# so side on the arm tapers from the deltoid instead of
			# swelling again below it.
			# 2026-12-01: the biceps' peak a little fuller in front (no wider
			# overall), for the curve the reference's arm has side on.
			(0.220, P(0.049, 0.047, 0.046, 0.050, ((90, 35, 0.007), (270, 35, 0.005)))),
			# 2026-11-25: a ring either side of the elbow's pivot ring and
			# a wider blend (arm_w), so a bend turns over five rings instead
			# of three: it rounds instead of folding to a point behind.
			# The rings either side step down to the elbow gradually (the
			# ARM_BULK'd rings at E -/+ 0.044/0.040 were 1.45x the elbow's
			# width, a pinch that read as a hinge), and the olecranon is no
			# fuller than the sides, so a bent elbow rounds instead of
			# coming to a point behind.
			# 2026-12-01: the arm narrows into the elbow (was as wide as the
			# biceps a hand above it).
			(E - 0.044, P(0.037, 0.035, 0.037, 0.039)),
			(E - 0.022, P(0.044, 0.042, 0.045, 0.046)),
			(E, P(0.043, 0.041, 0.040, 0.045)),           # elbow, olecranon behind
			(E + 0.020, P(0.045, 0.042, 0.044, 0.045)),
			(E + 0.040, P(0.040, 0.037, 0.040, 0.038)),
			# Forearm: the brachioradialis bulge out-front below the elbow,
			# then a straight taper to the wrist.
			(E + 0.090, P(0.055, 0.046, 0.053, 0.045, ((45, 40, 0.006),))),
			# 2026-12-01: tapers harder from the brachioradialis to the wrist,
			# so the forearm reads thick at the top and slim at the wrist.
			(E + 0.170, P(0.036, 0.032, 0.040, 0.034)),
			# 2026-11-25: a slimmer wrist (~10%) under the thick forearm,
			# as the reference's; the hand's palm starts at its size.
			# Third 2026-11-25 pass: ~10% slimmer again ("the wrists are
			# too big"), and the forearm tapers into them from E + 0.17.
			(W - 0.022, P(0.030, 0.027, 0.036, 0.029)),
			(W, P(0.027, 0.025, 0.034, 0.028)),           # wrist: wide front-back
			(W + 0.020, P(0.024, 0.023, 0.030, 0.026)),
		]
		rings = []
		for t, prof in table:
			c, axis = arm_point(t)
			# Build 8: the reference's thicker biceps and forearms. The
			# elbow and the deltoid's top, under the guernsey's cap, stay
			# as they are.
			k = ARM_BULK if 0.10 < t < W - 0.03 and abs(t - E) > 0.03 else 1.0
			if k != 1.0:
				prof = dict(prof, out=prof["out"] * k, **{"in": prof["in"] * k},
					front=prof["front"] * k, back=prof["back"] * k)
			rings.append((c, axis, prof, arm_w(t)))
		first = len(skin.faces)
		lofted = skin.loft(rings, "skin", 12, math.radians(15.0), lambda ax: frame(ax, sign))
		# The guernsey's armholes are traced round this arm's surface.
		skin.arm_faces = getattr(skin, "arm_faces", {})
		skin.arm_faces[sfx] = (first, len(skin.faces))
		c0, _ = arm_point(-0.068)
		skin.cap(lofted[0], c0, {ua: 1.0}, "skin")
		c1, _ = arm_point(W + 0.034)
		skin.cap(lofted[-1], c1, arm_w(W + 0.034), "skin")


## Fingers (2026-11-25, toward the reference turnaround's relaxed hands; the
## same hand as Build 6's rework): (offset across the palm toward the thumb
## side, knuckle distance from the wrist joint, fan in degrees toward the
## thumb side, phalanx lengths proximal/middle/distal, radius at the
## knuckle). Index, middle, ring, little. A real hand is ~0.19 m wrist to
## fingertip on a 1.86 m man, ~0.215 m on this 2.15 m rig. Before this
## pass: a palm and four chunky two-segment fingers touching, which read as
## a mitten close up.
FINGERS = [
	(0.0335, 0.104, 5.0, (0.048, 0.029, 0.023), 0.0112),
	(0.0115, 0.108, 0.5, (0.052, 0.032, 0.025), 0.0118),
	(-0.0105, 0.104, -4.5, (0.049, 0.030, 0.024), 0.0111),
	(-0.0305, 0.096, -10.0, (0.039, 0.023, 0.021), 0.0096),
]
## Relaxed curl at each finger joint (MCP, PIP, DIP), degrees toward the
## palm; the little finger curls a touch more, as a relaxed hand does. One
## pose reads for the hanging idle, a carry and a mark alike (there are no
## finger bones). Unplaytested look.
CURL = (14.0, 28.0, 18.0)
CURL_LITTLE_EXTRA = 6.0
FINGER_SIDES = 8
## Palm rings along the hand bone from the wrist (m): (t, dorsal, palmar,
## thumb-side half width, little-side half width, bulges on theta 0 = back
## of the hand, 90 thumb side, 180 palm, 270 little side): the thenar pad,
## the hypothenar ridge, the knuckles. The first two rings match the
## forearm's wrist ring, so the arm runs into the hand without a cuff.
PALM = [
	(-0.016, 0.025, 0.023, 0.033, 0.028, ()),
	(0.000, 0.025, 0.024, 0.035, 0.030, ()),
	(0.024, 0.022, 0.024, 0.041, 0.036, ((140, 40, 0.007), (225, 35, 0.003))),
	(0.054, 0.016, 0.021, 0.044, 0.040, ((140, 40, 0.006), (225, 35, 0.003))),
	(0.084, 0.016, 0.018, 0.046, 0.041, ((0, 60, 0.002),)),
	(0.100, 0.015, 0.015, 0.045, 0.038, ((0, 60, 0.003),)),
	(0.112, 0.010, 0.010, 0.040, 0.032, ()),
]
PALM_SIDES = 12


def build_hands(skin):
	"""A domed palm with a thenar pad, four fingers of three phalanges with
	knuckles, slightly fanned and gently curled, and a thumb lying along the
	index finger. Rigid on the hand bone (there are no finger bones), so a
	pose can't crumple them. The palm faces the body's midline with the
	thumb forward: the pose 6thbuild's clips were authored against."""
	for sfx, sign in ((".l", 1.0), (".r", -1.0)):
		build_hand(skin, sfx, sign)


def build_hand(skin, sfx, sign):
	"""d runs down the hand bone (wrist to knuckles), s away from the body's
	midline (the back of a hanging hand), f forward (the thumb side)."""
	w0, w1 = bone("hand" + sfx)
	hd, la = "hand" + sfx, "lowerarm" + sfx
	d, s, f = frame(w1 - w0, sign)
	palm_n = -s
	rigid = {hd: 1.0}
	wrist_w = {hd: 0.6, la: 0.4}

	def fr(_ax):
		return d, s, f

	rings = []
	for t, dorsal, palmar, thumb, little, bulges in PALM:
		prof = P(dorsal, palmar, thumb, little, bulges, sq=2.6)
		rings.append((w0 + d * t, d, prof, wrist_w if t <= 0.0 else rigid))
	lofted = skin.loft(rings, "skin", PALM_SIDES, 0.0, fr)
	skin.cap(lofted[0], w0 - d * 0.024, wrist_w, "skin")
	skin.cap(lofted[-1], w0 + d * 0.116, rigid, "skin")

	def digit(base, dirs, lengths, radius, taper=0.80):
		"""A ring on each joint (a knuckle, a little fuller), one at each
		phalanx's middle (a little slimmer), and a rounded tip."""
		pts, axes, radii = [base], [dirs[0]], [radius * 1.02]
		p = base
		for k, (dd, length) in enumerate(zip(dirs, lengths)):
			r0 = radius * (1.0 - (1.0 - taper) * k / len(lengths))
			r1 = radius * (1.0 - (1.0 - taper) * (k + 1) / len(lengths))
			pts.append(p + dd * (length * 0.5))
			axes.append(dd)
			radii.append((r0 + r1) * 0.5 * 0.90)
			p = p + dd * length
			pts.append(p)
			nxt = dirs[k + 1] if k + 1 < len(dirs) else dd
			axes.append((dd + nxt).normalized())
			radii.append(r1 * (1.02 if k + 1 < len(dirs) else 0.92))
		tip = dirs[-1]
		pts += [p + tip * radii[-1] * 0.55, p + tip * radii[-1] * 0.95]
		axes += [tip, tip]
		radii += [radii[-1] * 0.82, radii[-1] * 0.45]

		def finger_frame(ax):
			u = palm_n - ax * palm_n.dot(ax)
			if u.length < 1e-6:
				u = s.copy()
			u.normalize()
			return ax, -u, ax.cross(-u)

		specs = [(c, ax, P(r * 0.92, r * 0.96, r, r, sq=2.3), rigid) for c, ax, r in zip(pts, axes, radii)]
		lf = skin.loft(specs, "skin", FINGER_SIDES, math.pi / FINGER_SIDES, finger_frame)
		skin.cap(lf[0], pts[0] - dirs[0] * 0.004, rigid, "skin")
		skin.cap(lf[-1], pts[-1] + tip * radii[-1] * 0.5, rigid, "skin")

	def bend(direction, degrees):
		a = math.radians(degrees)
		return (direction * math.cos(a) + palm_n * math.sin(a)).normalized()

	for i, (off, knuckle_t, fan, lengths, radius) in enumerate(FINGERS):
		fan_r = math.radians(fan)
		along = (d * math.cos(fan_r) + f * math.sin(fan_r)).normalized()
		extra = CURL_LITTLE_EXTRA if i == len(FINGERS) - 1 else 0.0
		c1 = CURL[0] + extra
		c2 = c1 + CURL[1] + extra
		c3 = c2 + CURL[2] + extra
		# The finger starts inside the palm, under its knuckle, so the
		# knuckle ring stands just proud of the back of the hand.
		base = w0 + d * (knuckle_t - 0.014) + f * off + s * 0.002
		digit(base, [bend(along, c1), bend(along, c2), bend(along, c3)], lengths, radius)

	# The thumb: its metacarpal from the wrist's thumb side through the
	# thenar pad, the phalanges lying along the index finger.
	base = w0 + d * 0.014 + f * 0.022 + palm_n * 0.008
	dirs = [
		(d * 0.72 + f * 0.42 + palm_n * 0.40).normalized(),
		(d * 0.86 + f * 0.10 + palm_n * 0.42).normalized(),
		(d * 0.84 - f * 0.06 + palm_n * 0.52).normalized(),
	]
	digit(base, dirs, (0.046, 0.036, 0.029), 0.0135, taper=0.78)


# ── neck, head and hair ───────────────────────────────────────────────

## Head rings by height, chin to crown: (z, centre y, front, cheek, side,
## back-side, back) radii. The cheek and back-side radii sit at 45° between
## the others, so a square jaw is a cheek radius close to the side one, and
## a rounder skull is a cheek radius well inside it.
##
## Build 8: the reference's squarer, stronger jaw (the cheek radius closer
## to the side one at the chin and mouth rows) and fuller cheekbones; the
## chin a touch further forward.
HEAD = [
	(1.872, -0.042, 0.032, 0.031, 0.032, 0.030, 0.026),
	# Third 2026-11-25 pass, side on: the jaw's angle sits higher than the
	# chin (narrower sides and back on the two rows under the mouth), so the
	# jawline slopes up from the chin to under the ear; it was a flat shelf
	# from the chin straight back to the neck.
	(1.888, -0.034, 0.067, 0.058, 0.044, 0.038, 0.032),   # under the chin
	(1.914, -0.021, 0.086, 0.076, 0.062, 0.055, 0.050),   # chin and the jaw's line
	(1.952, -0.008, 0.094, 0.091, 0.088, 0.082, 0.078),   # mouth, the jaw's corner
	(1.990, 0.000, 0.100, 0.098, 0.092, 0.094, 0.097),    # cheekbones
	(2.024, 0.002, 0.102, 0.092, 0.088, 0.098, 0.104),    # eyes
	(2.048, 0.003, 0.105, 0.090, 0.087, 0.100, 0.107),    # brow ridge
	(2.084, 0.005, 0.094, 0.085, 0.084, 0.098, 0.104),    # forehead
	(2.117, 0.007, 0.074, 0.072, 0.072, 0.083, 0.089),
	(2.141, 0.008, 0.042, 0.042, 0.042, 0.050, 0.054),
]
HEAD_X = 0.007
## How far (m) the neck's top sits forward of its base (build_neck_and_head).
NECK_LEAN = -0.030
## Build 8: 16, turned half a segment (HEAD_PHASE) so the middle of the
## face is a flat facet, not a ridge (a ridge there broke the mouth and the
## brows). Build 7 has 14 with no turn.
HEAD_SEGMENTS = 16
HEAD_PHASE = 0.5
## Build 8: the head and hair are scaled by this about HEAD_PIVOT after
## they're built (features and all), for the reference's bigger head. The
## pivot is under the jaw, so the neck's join doesn't move.
## 2026-11-25: 1.10 (was 1.07): side by side, the reference's head is
## still the bigger.
HEAD_SCALE = 1.10
HEAD_PIVOT = (0.007, 0.0, 1.900)


def head_row(z):
	if z <= HEAD[0][0]:
		return HEAD[0]
	for a, b in zip(HEAD, HEAD[1:]):
		if z <= b[0]:
			t = (z - a[0]) / (b[0] - a[0])
			return tuple(lerp(x, y, t) for x, y in zip(a, b))
	return HEAD[-1]


def head_radius(theta, row):
	"""Piecewise-linear in angle between the row's control radii: side
	(0°), cheek (45°), front (90°), cheek, side (180°), back-side (225°),
	back (270°), back-side."""
	_, _, front, cheek, side, backside, back = row
	ctrl = [(0, side), (45, cheek), (90, front), (135, cheek), (180, side),
		(225, backside), (270, back), (315, backside), (360, side)]
	deg = math.degrees(theta) % 360.0
	for (a0, r0), (a1, r1) in zip(ctrl, ctrl[1:]):
		if deg <= a1:
			return lerp(r0, r1, (deg - a0) / (a1 - a0))
	return side


def head_point(theta, z, grow_by=0.0):
	row = head_row(z)
	r = head_radius(theta, row) + grow_by
	return Vector((HEAD_X + math.cos(theta) * r, row[1] - math.sin(theta) * r, z))


def build_neck_and_head(skin, hair):
	# A thick athlete's neck: it's what joins the head to the trapezius
	# slope of the guernsey rather than balancing on it.
	neck = [
		(1.730, P(0.064, 0.064, 0.060, 0.068)),
		# Build 8 (third pass): thicker through the base, toward the
		# turnaround's neck, which runs into the trapezius.
		# 2026-11-25 (side on): deeper front to back, the reference's
		# neck runs from the traps to the jaw as one thick column; side on
		# it was a thin stalk under an overhanging skull.
		# 2026-12-01: ~8% wider at the sides from here up: from the front
		# the neck was a stalk ~70% of the jaw's width; the reference's
		# runs from the jaw's corners straight down into the traps.
		(1.800, P(0.080, 0.080, 0.068, 0.076)),
		# ~12% deeper front to back over the visible part: side on it was
		# a thin column next to the bigger head (HEAD_SCALE 1.10).
		(1.850, P(0.079, 0.079, 0.071, 0.082)),
		(1.890, P(0.073, 0.073, 0.065, 0.085)),
		# The top rings reach up under the skull at the back (the
		# occiput), so the back of the neck runs into the head in one curve
		# instead of stopping on a shelf under it.
		(1.928, P(0.065, 0.065, 0.057, 0.086)),
		(1.952, P(0.052, 0.052, 0.046, 0.082)),
	]
	ny = COLLAR_Y

	def neck_w(p):
		return blend("spine2", "head", ramp(p.z, 1.78, 1.90))

	def neck_y(z):
		"""Third 2026-11-25 pass: the neck leans forward as it rises, as
		the reference's does side on (from the trapezius behind up to the
		jaw in front); it stood straight up as a post under the skull."""
		return ny + NECK_LEAN * (ramp(z, 1.73, 1.93) - 0.3)

	rings = [(Vector((HEAD_X, neck_y(z), z)), UP, prof, neck_w(Vector((0, 0, z)))) for z, prof in neck]
	lofted = skin.loft(rings, "skin", 10, math.radians(18.0), lambda ax: (UP, SIDE, FORWARD))
	skin.cap(lofted[0], Vector((HEAD_X, neck_y(1.72), 1.72)), {"spine2": 1.0}, "skin")
	skin.cap(lofted[-1], Vector((HEAD_X, neck_y(1.96), 1.96)), {"head": 1.0}, "skin")

	head_w = {"head": 1.0}
	n = HEAD_SEGMENTS
	start_face = len(skin.faces)
	start_v = len(skin.co)
	head_rings = []
	for row in HEAD:
		pts = [head_point(2.0 * math.pi * (i + HEAD_PHASE) / n, row[0]) for i in range(n)]
		head_rings.append(skin.ring(pts, head_w))
	for k in range(len(HEAD) - 1):
		ca = Vector((HEAD_X, HEAD[k][1], HEAD[k][0]))
		cb = Vector((HEAD_X, HEAD[k + 1][1], HEAD[k + 1][0]))
		skin.bridge(head_rings[k], head_rings[k + 1], "skin", ca, cb)
	skin.cap(head_rings[0], Vector((HEAD_X, HEAD[0][1] + 0.005, HEAD[0][0] - 0.006)), head_w, "skin")
	skin.cap(head_rings[-1], Vector((HEAD_X, HEAD[-1][1], 2.151)), head_w, "skin")

	# Features are placed by casting onto the head itself, so they sit on
	# whatever the HEAD table says the face is.
	tree = skin.bvh(skin.faces[start_face:])

	def on_face(x, z, lift=0.002):
		hit, normal, _, _ = tree.ray_cast(Vector((x, -0.5, z)), Vector((0, 1, 0)))
		if hit is None:
			row = head_row(z)
			return Vector((x, row[1] - row[2], z)), FORWARD
		return hit + normal * lift, normal

	add_face(skin, on_face, head_w)

	build_hair(hair, on_face)

	# Build 8: the bigger head, features and hair together.
	pv = Vector(HEAD_PIVOT)
	for i in range(start_v, len(skin.co)):
		skin.co[i] = pv + (skin.co[i] - pv) * HEAD_SCALE
	for i in range(len(hair.co)):
		hair.co[i] = pv + (hair.co[i] - pv) * HEAD_SCALE


## The face (2026-11-25, the same features as Build 6's rework; they
## replaced a wedge nose, flat eye quads, a mouth line and box ears). Nose
## rows, root to tip: (z, ridge depth off the face, half width at the
## ridge's shoulders, half width at the base).
NOSE = [
	(2.046, 0.004, 0.006, 0.011),
	(2.026, 0.011, 0.007, 0.013),
	(2.006, 0.019, 0.008, 0.016),
	(1.991, 0.027, 0.010, 0.021),   # the tip's top
	(1.982, 0.029, 0.011, 0.023),   # the tip, the wings at their widest
]
NOSE_UNDER_Z = 1.974                # the columella's foot, under the tip
EYE_X = 0.036                       # eye centre from the midline
EYE_Z = 2.022
MOUTH_Z = 1.946


def add_face(skin, on_face, w):
	"""Nose, brow ridge, eyes with lids, lips and ears on the head loft.
	Every piece is a shallow shell standing off the face, its edges tucked
	just under the surface, rigid to the head."""
	F = FORWARD
	hx = HEAD_X

	# Nose: a five-column shell (base, shoulder, ridge, shoulder, base),
	# closed underneath with a columella and the nostrils' floor.
	cols = []
	for z, depth, ridge_w, base_w in NOSE:
		mid, _ = on_face(hx, z, 0.0)
		row = []
		for dx, dd in ((-base_w, -0.002), (-ridge_w, depth * 0.72), (0.0, depth), (ridge_w, depth * 0.72), (base_w, -0.002)):
			p, _ = on_face(hx + dx, z, 0.0)
			y = mid.y - dd if abs(dx) < base_w else p.y + 0.002
			row.append(skin.v(Vector((p.x, y, z)), w))
		cols.append(row)
	nose_c = Vector((hx, on_face(hx, 2.0, 0.0)[0].y + 0.02, 2.0))
	for a, b in zip(cols, cols[1:]):
		for i in range(4):
			skin.face([a[i], a[i + 1], b[i + 1], b[i]], "skin", (nose_c,))
	mid, _ = on_face(hx, NOSE_UNDER_Z, 0.0)
	under = [skin.v(Vector((hx + dx, mid.y - dd, NOSE_UNDER_Z)), w)
		for dx, dd in ((-0.019, 0.004), (-0.008, 0.012), (0.0, 0.016), (0.008, 0.012), (0.019, 0.004))]
	for i in range(4):
		skin.face([cols[-1][i], cols[-1][i + 1], under[i + 1], under[i]], "skin", (nose_c,))
	back = [skin.v(on_face(hx + dx, NOSE_UNDER_Z + 0.001, -0.002)[0], w) for dx in (-0.019, -0.008, 0.0, 0.008, 0.019)]
	for i in range(4):
		skin.face([under[i], under[i + 1], back[i + 1], back[i]], "skin", Vector((0, 0, -1)))

	for side in (-1.0, 1.0):
		ex = hx + side * EYE_X
		# Brow ridge: a low wedge over the eye, highest over its outer half,
		# so the eye sits back under it.
		brow = []
		for dx, dz, lift in ((-0.022, 0.016, 0.001), (-0.008, 0.020, 0.005), (0.008, 0.021, 0.006), (0.022, 0.017, 0.004)):
			p, _ = on_face(ex + side * dx, EYE_Z + dz, lift)
			q, _ = on_face(ex + side * dx, EYE_Z + dz + 0.012, -0.001)
			r, _ = on_face(ex + side * dx, EYE_Z + dz - 0.007, -0.001)
			brow.append((skin.v(q, w), skin.v(p, w), skin.v(r, w)))
		bc = Vector((ex, on_face(ex, EYE_Z + 0.02, 0.0)[0].y + 0.01, EYE_Z + 0.02))
		for a, b in zip(brow, brow[1:]):
			skin.face([a[0], b[0], b[1], a[1]], "skin", (bc,))
			skin.face([a[1], b[1], b[2], a[2]], "skin", (bc,))
		# The eye: an almond of white, an iris, an upper lid over its top
		# edge and a thin lower lid.
		almond = [(-0.0150, -0.0008), (-0.0070, -0.0050), (0.0040, -0.0054), (0.0150, 0.0004),
			(0.0060, 0.0054), (-0.0060, 0.0056)]
		skin.face([skin.v(on_face(ex + side * dx, EYE_Z + dz, 0.0010)[0], w) for dx, dz in almond], "eyewhite", F)
		iris = []
		for k in range(6):
			a = 2.0 * math.pi * k / 6.0
			iris.append(skin.v(on_face(ex + side * 0.0006 + math.cos(a) * 0.0060, EYE_Z + math.sin(a) * 0.0050, 0.0018)[0], w))
		skin.face(iris, "eyes", F)
		lid_lo, lid_hi = [], []
		for dx, dz in ((-0.0165, 0.0005), (-0.006, 0.0068), (0.006, 0.0066), (0.0165, 0.0012)):
			lid_lo.append(skin.v(on_face(ex + side * dx, EYE_Z + dz, 0.0036)[0], w))
			lid_hi.append(skin.v(on_face(ex + side * dx, EYE_Z + dz + 0.0065, 0.0004)[0], w))
		for i in range(3):
			skin.face([lid_lo[i], lid_lo[i + 1], lid_hi[i + 1], lid_hi[i]], "skin", (bc,))
		low_a, low_b = [], []
		for dx, dz in ((-0.014, -0.0020), (-0.005, -0.0068), (0.006, -0.0070), (0.0150, -0.0010)):
			low_a.append(skin.v(on_face(ex + side * dx, EYE_Z + dz, 0.0016)[0], w))
			low_b.append(skin.v(on_face(ex + side * dx, EYE_Z + dz - 0.004, -0.0004)[0], w))
		for i in range(3):
			skin.face([low_a[i], low_a[i + 1], low_b[i + 1], low_b[i]], "skin", F)

	# Lips: an upper lip with a cupid's bow, a fuller lower lip, the mouth's
	# line between them.
	xs = (-0.024, -0.012, -0.004, 0.0, 0.004, 0.012, 0.024)
	rows = [[], [], [], [], []]
	for x in xs:
		bow = 0.0016 if abs(x) == 0.004 else 0.0
		corner = abs(x) > 0.02
		rows[0].append(skin.v(on_face(hx + x, MOUTH_Z + 0.0085 + bow, -0.0005)[0], w))
		rows[1].append(skin.v(on_face(hx + x, MOUTH_Z + 0.0035, 0.0005 if corner else 0.0028)[0], w))
		rows[2].append(skin.v(on_face(hx + x, MOUTH_Z, 0.0002 if corner else 0.0014)[0], w))
		rows[3].append(skin.v(on_face(hx + x * 0.92, MOUTH_Z - 0.0045, 0.0005 if corner else 0.0034)[0], w))
		rows[4].append(skin.v(on_face(hx + x * 0.85, MOUTH_Z - 0.0105, -0.0005)[0], w))
	for r0, r1 in zip(rows, rows[1:]):
		for i in range(len(xs) - 1):
			skin.face([r0[i], r0[i + 1], r1[i + 1], r1[i]], "mouth", F)

	# Ears: a C-shaped rim round an inner bowl, angled back off the head.
	for side in (-1.0, 1.0):
		row = head_row(2.0)
		root = Vector((hx + side * (head_radius(0.0, row) - 0.006), row[1] + 0.012, 2.000))
		out = Vector((side, 0.32, 0.0)).normalized()
		up = Vector((0.0, 0.18, 1.0)).normalized()
		back = up.cross(out).normalized()
		if back.y < 0.0:
			back = -back
		rim, bowl, plate = [], [], []
		for k in range(10):
			a = 2.0 * math.pi * k / 10.0
			hz = 0.031 if math.sin(a) > 0 else 0.026
			hy = 0.019 if math.sin(a) > 0 else 0.014
			e = up * (math.sin(a) * hz) + back * (math.cos(a) * hy)
			rim.append(skin.v(root + e + out * 0.016, w))
			bowl.append(skin.v(root + e * 0.55 + out * 0.010, w))
			plate.append(skin.v(root + e * 0.85, w))
		for k in range(10):
			j = (k + 1) % 10
			skin.face([rim[k], rim[j], bowl[j], bowl[k]], "skin", out)
			skin.face([plate[k], plate[j], rim[j], rim[k]], "skin", (root + out * 0.008,))
		centre = skin.v(root + out * 0.004, w)
		for k in range(10):
			skin.face([bowl[k], bowl[(k + 1) % 10], centre], "skin", out)

## Hairline height by angle round the head (theta as head_point: 0 the left
## side, 90 the front, 270 the back): a straight front edge, a little
## recession at the temples, sideburns down in front of each ear, up over
## the ear, and a nape at the back. Short back and sides, longer on top.
##
## Build 8: the reference's short sideburns (they stop level with the top of
## the ear, where Build 7's ran down in front of it) and temples set back.
HAIRLINE = [(0, 2.056), (10, 2.034), (18, 2.040), (34, 2.072), (60, 2.090), (90, 2.096),
	(120, 2.090), (146, 2.072), (162, 2.040), (170, 2.034), (180, 2.056), (205, 1.990),
	(240, 1.962), (270, 1.954), (300, 1.962), (335, 1.990), (360, 2.056)]


def hairline(deg):
	deg %= 360.0
	for (a0, z0), (a1, z1) in zip(HAIRLINE, HAIRLINE[1:]):
		if deg <= a1:
			return lerp(z0, z1, (deg - a0) / (a1 - a0))
	return HAIRLINE[-1][1]


def build_hair(hair, on_face):
	"""A shell over the skull: tight at the back and sides, thicker on top
	with a lift at the front, and a lip folded back to the scalp so its
	edge has depth. Brows are hair-coloured strips on the brow ridge."""
	head_w = {"head": 1.0}
	hn = 20
	crown = 2.150
	hair_rings = []
	# Rings all the way up to the crown: with the last one lower, the cap's
	# straight faces cut under the skull's top and it showed through.
	#
	# Build 8: the reference's cut. Tight at the back and sides still, but
	# a fuller top: more volume as it rises, a bigger lift at the front, and
	# the top swept a little to the right (-x) from a part over the left
	# eye, so the silhouette isn't a helmet.
	for u in (0.0, 0.0, 0.25, 0.50, 0.72, 0.88, 0.97):
		pts = []
		for i in range(hn):
			th = 2.0 * math.pi * i / hn
			deg = math.degrees(th)
			edge = hairline(deg)
			z = lerp(edge, crown, u)
			front = max(0.0, math.sin(th))
			if not hair_rings:
				g = 0.006
			else:
				# Build 8: a tight taper at the back and sides (4-8 mm, a
				# short back and sides close to the skull), and the volume
				# on top, most of it at the front.
				# At least 7 mm: thinner, the 16-sided skull's corners came
				# through between the hair's 20 at the nape.
				# 2026-11-25: a fuller top again (the reference's thick,
				# textured crop): +12 mm on top, +6 at the front.
				g = 0.007 + 0.005 * u + (0.024 + 0.022 * front) * u * u
				# Fullness over the temples and the top of the sides, so
				# from the front the hair is as broad as the head rather
				# than a narrow dome.
				g += 0.040 * u * (1.0 - u) * (0.6 + 0.4 * front)
			p = head_point(th, z, g)
			if hair_rings and u >= 0.2:
				# The top stands up off the skull (head_point only grows the
				# rings outward, which near the crown isn't up), higher at
				# the front: the reference's quiff. Swept to the right (-x)
				# from a part over the left eye.
				p.z += (0.002 + 0.010 * front) * u * u
				p.x -= 0.014 * u * u * front
				if u >= 0.45 and i % 2:
					p.z += 0.010 * (0.4 + 0.6 * front)   # chunky strands, all over the top
			pts.append(p)
		hair_rings.append(hair.ring(pts, head_w))
	hc = Vector((HEAD_X, 0.0, 2.05))
	hair.bridge(hair_rings[0], hair_rings[1], "hair", hc, hc, hint=Vector((0, 0, -1)))
	for k in range(1, len(hair_rings) - 1):
		hair.bridge(hair_rings[k], hair_rings[k + 1], "hair", Vector((HEAD_X, 0.0, 1.95)), Vector((HEAD_X, 0.0, 2.2)))
	# The apex sits above the last ring's highest point (the lifted front),
	# or the cap's faces there turn inside out and the skull shows.
	top_z = max(hair.co[k].z for k in hair_rings[-1])
	hair.cap(hair_rings[-1], Vector((HEAD_X - 0.006, -0.004, max(crown + 0.010, top_z + 0.004))), head_w, "hair")

	for ex in (-0.035, 0.035):
		corners = []
		for dx, dz in ((-0.018, 0.0), (0.018, 0.0), (0.018, 0.008), (-0.018, 0.008)):
			slope = -0.004 if dx * ex < 0 else 0.003
			p, _ = on_face(HEAD_X + ex + dx, 2.038 + dz + slope, 0.0045)
			corners.append(hair.v(p, head_w))
		hair.face(corners, "hair", FORWARD)


def box(part, c, ex, ey, ez, w, slot):
	"""A box centred on c with half-extent vectors ex, ey, ez."""
	idx = []
	for sx in (-1, 1):
		for sy in (-1, 1):
			for sz in (-1, 1):
				idx.append(part.v(c + ex * sx + ey * sy + ez * sz, w))
	faces = ((0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3))
	for fc in faces:
		part.face([idx[k] for k in fc], slot, (c,))


# ── guernsey ──────────────────────────────────────────────────────────

## Guernsey rings: (z, half width, front, back, squareness, bulges). A
## sleeveless AFL guernsey on an athlete: a waist that tucks into the
## shorts, lats flaring out to a deep chest, and a shoulder yoke that runs
## out to the acromion and tucks under each deltoid. Above the yoke the
## trapezius slopes up to the collar. Bulge angles: 90 front, 270 back,
## 0 / 180 the sides; pecs either side of the sternum, lats and the
## shoulder blades behind.
## Build 8: fuller pecs and lats than Build 7's (the reference's chest).
## Fourth 2026-11-25 pass: the pecs and shoulder blades fuller (side on the
## reference's upper chest and back are the deepest part of the torso).
PECS = ((62, 26, 0.016), (118, 26, 0.016))
LATS = ((222, 30, 0.012), (318, 30, 0.012))
BLADES = ((246, 22, 0.011), (294, 22, 0.011))
##
## The shape follows Build 6's: a narrow waist, a chest no deeper than
## the shoulders need, and square shoulders that run straight out to a cap
## over each deltoid (Build 6's shirt is widest at its shoulder line, ~0.29
## m, not at its chest). The first polish was a barrel: widest at the chest
## and 0.26 m deep, its top falling away at 32° to the collar, with the
## deltoids stuck on the sides below that line. Now the top runs out from
## the collar at ~20° (the trapezius) to the cap's corner, and the cap's
## side wall drops straight to the armpit, so from the front the shoulders
## are one block and the arm hangs out from under it.
##
## Build 8: a stronger V than Build 7: the chest and lats ~4% wider, the
## shoulder cap 0.8 cm further out on each side, the waist as before.
##
## Build 8 (second pass): worn out over the shorts, as the reference's hangs:
## from the lats it runs almost straight down to a hem at the top of the
## shorts' seat, standing clear of the shorts' waistband and hips all
## round, so it reads as a loose, boxy guernsey rather than a tucked-in
## second skin. Its hem stays above the shorts' rows that a lifted thigh
## shoves up (SHORTS_HIPS rows 2-3), so a stride can't push them out
## through it. The bottom rows' weights are all pelvis (torso_w).
##
## Build 8 (third pass, 2026-11-21, the front/side/back turnaround): the
## guernsey is cut as a sleeveless top, not a shoulder block. The first two
## passes had a cap 0.29 m out over each deltoid, so the arm came out from
## under a square shoulder pad and the join showed. Now the shoulder strap
## runs from the neck down the trapezius slope and stops at the top of the
## deltoid (0.20 m out); the armhole drops straight down the side of the
## chest from there to the armpit, and the whole deltoid is skin outside it,
## so the shoulder's outline is neck, strap, the round of the deltoid and
## down the arm in one line. Below the armpit it hangs straight and loose to
## the hem over the shorts, as before.
GUERNSEY = [
	# Third pass: longer and a little fuller toward the hem, as the
	# turnaround's hangs (boxy, to the top of the shorts' legs), and still
	# above the shorts' row a lifted thigh shoves up most (SHORTS_HIPS row 3).
	# Third 2026-11-25 pass: fitted like a singlet ("bring the jersey in a
	# little"): ~1 cm in round the waist and hem, the chest and back
	# closer to the body than the second pass's (which went 1.4 cm deeper)
	# but still a touch deeper than before it, so side on the arm hangs
	# mid-torso. The hem stays clear of the shorts (the checker's pair).
	(1.136, 0.231, 0.140, 0.150, 2.6, ()),     # hem, over the seat
	(1.178, 0.226, 0.135, 0.145, 2.6, ()),
	(1.235, 0.215, 0.125, 0.137, 2.5, ()),     # over the shorts' waistband
	(1.310, 0.206, 0.117, 0.124, 2.4, ()),
	(1.400, 0.202, 0.115, 0.118, 2.4, ()),
	(1.480, 0.205, 0.118, 0.118, 2.4, ()),
	(1.550, 0.215, 0.121, 0.118, 2.5, LATS),
	(1.610, 0.228, 0.127, 0.121, 2.6, LATS + PECS),   # the armpit
	(1.665, 0.233, 0.129, 0.120, 2.7, PECS + BLADES),
	# The armhole's side wall: straight up from the armpit, the arm in front
	# of it from the side.
	# Third 2026-11-25 pass: the armhole cut further in at the top (the
	# strap's end 0.196 out, was 0.208), so side on the deltoid's top
	# shows above the armhole as the reference's does, instead of the
	# guernsey covering the shoulder and the arm starting under it.
	(1.712, 0.222, 0.119, 0.112, 2.8, BLADES),
	(1.752, 0.210, 0.104, 0.101, 2.8, ()),
	(1.790, 0.196, 0.088, 0.090, 2.6, ()),     # the strap's end, on the deltoid's top
	# Third 2026-11-25 pass: the trapezius slope a little gentler (wider
	# just above the strap's end), so side on and in front the shoulder
	# line runs out from the collar to the deltoid instead of dropping.
	(1.814, 0.180, 0.080, 0.084, 2.4, ()),     # trapezius slope
	(1.832, 0.140, 0.074, 0.080, 2.2, ()),
	(1.848, 0.088, 0.071, 0.082, 2.0, ()),     # the neckline, close round the neck
]
GUERNSEY_SEGMENTS = 24
## Build 8: the collar and armhole bindings are the guernsey's own colour,
## as on the reference (Build 7's are the contrasting trim). The number's
## digits still use the trim colour.
TRIM_SLOT = "jersey"
## The neck's centre line, front to back (build_neck_and_head's ny): the
## collar and the guernsey's top rings sit on it.
COLLAR_Y = 0.012

## The V-neck (third pass): the top of the guernsey is cut down to a V at
## the front, V_DEPTH under the neckline at its point, V_HALF_DEG either side
## of straight ahead at the neckline. The rows above V_FROM_Z are slid down
## their own columns of the loft to fit under the cut, so the V's edge is
## the loft's top ring and its faces stay whole (cutting faces out of the
## loft left a staircase edge). Under the V is skin: a shell inset
## V_SHELL_INSET under the guernsey's top (the upper chest and the base of
## the neck), weighted as the guernsey there, so the two move together.
V_DEPTH = 0.122
V_HALF_DEG = 52.0
V_FROM_Z = 1.665
V_SHELL_INSET = 0.008
V_SHELL_FRONT = 62.0
## The binding round the neckline: its width down the guernsey and how far
## it stands off it.
NECK_BIND_WIDTH = 0.014
NECK_BIND_LIFT = 0.0035


def torso_frame(_ax):
	return UP, SIDE, FORWARD


def guernsey_grid(n):
	"""The guernsey's rings as points, before the V cut: [(centre, pts)]."""
	grid = []
	for z, hw, fr, bk, sq, bulge in GUERNSEY:
		# The top rings move back onto the neck's centre line (COLLAR_Y):
		# on the spine's, the back of the neck came out over the edge.
		y = lerp(spine_y(z), COLLAR_Y, ramp(z, 1.75, 1.84))
		c = Vector((0.004, y, z))
		grid.append((c, [profile_point(c, SIDE, FORWARD, 2.0 * math.pi * i / n,
			P(hw, hw, fr, bk, bulge, sq)) for i in range(n)]))
	return grid


def column_at(grid, i, z):
	"""The point at height z down column i of the loft (on its surface: the
	bridge between two rings is straight along a column)."""
	for (ca, ra), (cb, rb) in zip(grid, grid[1:]):
		if z <= cb.z:
			return ra[i].lerp(rb[i], clamp01((z - ca.z) / (cb.z - ca.z)))
	return grid[-1][1][i].copy()


def v_top(theta):
	"""The neckline's height at angle theta (90° straight ahead)."""
	d = abs(math.degrees(math.atan2(math.sin(theta - math.pi / 2), math.cos(theta - math.pi / 2))))
	return GUERNSEY[-1][0] - V_DEPTH * max(0.0, 1.0 - d / V_HALF_DEG)


def grid_normals(rows, closed=True):
	"""Outward normals per point of a grid of rings [(centre, pts)]."""
	out = []
	for k, (c, pts) in enumerate(rows):
		n = len(pts)
		lo = rows[max(k - 1, 0)][1]
		hi = rows[min(k + 1, len(rows) - 1)][1]
		ns = []
		for i in range(n):
			a = pts[(i + 1) % n] - pts[(i - 1) % n]
			b = hi[i] - lo[i]
			nm = a.cross(b)
			if nm.length < 1e-9:
				nm = pts[i] - c
			nm.normalize()
			if nm.dot(pts[i] - c) < 0.0:
				nm = -nm
			ns.append(nm)
		out.append(ns)
	return out


def build_guernsey(shirt, skin, arm_trees):
	n = GUERNSEY_SEGMENTS
	grid = guernsey_grid(n)
	z_top = GUERNSEY[-1][0]
	# The V: every row above V_FROM_Z slides down its column in proportion,
	# so the top ring follows the neckline's V.
	cut = []
	for c, pts in grid:
		if c.z <= V_FROM_Z:
			cut.append((c, pts))
			continue
		u = (c.z - V_FROM_Z) / (z_top - V_FROM_Z)
		new = []
		for i in range(n):
			zt = v_top(2.0 * math.pi * i / n)
			new.append(column_at(grid, i, V_FROM_Z + u * (zt - V_FROM_Z)))
		cut.append((c, new))
	first = len(shirt.faces)
	rings = [shirt.ring(pts, torso_w) for _, pts in cut]
	for k in range(len(rings) - 1):
		shirt.bridge(rings[k], rings[k + 1], "jersey", cut[k][0], cut[k + 1][0])
	hem_ring = rings[0]
	# Build 8: the hem hangs free, so it gets a lining folded up inside it
	# (thickness at the edge, and nothing to see into from below).
	z0, hw, fr, bk, sq, _ = GUERNSEY[0]
	c_fold = Vector((0.004, spine_y(z0 + 0.03), z0 + 0.03))
	fold = shirt.ring([profile_point(c_fold, SIDE, FORWARD, 2.0 * math.pi * i / n,
		P(hw - 0.008, hw - 0.008, fr - 0.008, bk - 0.008, sq=sq)) for i in range(n)], torso_w)
	shirt.bridge(hem_ring, fold, "jersey", c_fold, c_fold, hint=Vector((0, 0, -1)))

	# The number: guernsey faces on the back inside the number box (plus a
	# face's width, so the box never straddles a jersey face) become
	# "number" faces; the shader draws the digits from their UVMap.
	(cx, cz), (w, h) = NUMBER_CENTRE, NUMBER_SIZE
	for k in range(first, len(shirt.faces)):
		idx, slot = shirt.faces[k]
		pts = [shirt.co[i] for i in idx]
		c = sum(pts, Vector()) / len(pts)
		nrm = shirt.normal(idx).normalized()
		if nrm.y > 0.25 and abs(c.x - cx) < w * 0.5 + 0.03 and abs(c.z - cz) < h * 0.5 + 0.05:
			shirt.faces[k] = (idx, "number")

	# The neckline's binding: a band down the guernsey from the cut edge,
	# standing a few millimetres proud, its inner edge turned down to the
	# skin under it, so the V has an edge with thickness all round.
	top_c, top = cut[-1]
	below = cut[-2][1]
	t_norm = grid_normals(cut[-2:])[-1]
	inner, outer = [], []
	for i in range(n):
		down = (below[i] - top[i])
		down = (down - t_norm[i] * down.dot(t_norm[i])).normalized()
		inner.append(top[i])
		outer.append(top[i] + down * NECK_BIND_WIDTH)
	bind = [
		[p - nm * (V_SHELL_INSET - 0.001) for p, nm in zip(inner, t_norm)],
		[p + nm * NECK_BIND_LIFT for p, nm in zip(inner, t_norm)],
		[p + nm * NECK_BIND_LIFT for p, nm in zip(outer, t_norm)],
		[p - nm * NECK_BIND_LIFT for p, nm in zip(outer, t_norm)],
	]
	bind_rings = [shirt.ring(r, torso_w) for r in bind]
	for k, (ra, rb) in enumerate(zip(bind_rings, bind_rings[1:])):
		for i in range(n):
			j = (i + 1) % n
			quad = [ra[i], ra[j], rb[j], rb[i]]
			if k == 1:
				out = t_norm[i] + t_norm[j]
			else:
				# The edge's walls: the inner one faces up out of the cut
				# (toward the neck), the outer one down the guernsey.
				d = (outer[i] - inner[i]) + (outer[j] - inner[j])
				out = -d if k == 0 else d
			shirt.face(quad, TRIM_SLOT, out)

	# The skin under the V: the guernsey's upper rows before the cut, inset,
	# closing in onto the neck at the top. All the way round, so the back of
	# the neckline has skin under it too.
	shell_rows = [(c, pts) for c, pts in grid if c.z >= 1.70]
	s_norm = grid_normals(shell_rows)
	shell = []
	for (c, pts), ns in zip(shell_rows, s_norm):
		# Weighted as the guernsey's point over it, not by its own
		# position, so the two move as one. Below the strap only the front
		# (V_SHELL_FRONT either side of straight ahead) has any: under the
		# armholes a raised arm folds the guernsey's side wall, and skin
		# there read as coming through the fold.
		row = []
		for i, (p, nm) in enumerate(zip(pts, ns)):
			th = 2.0 * math.pi * i / n
			front = abs(math.degrees(math.atan2(math.sin(th - math.pi / 2), math.cos(th - math.pi / 2)))) <= V_SHELL_FRONT
			row.append(skin.v(p - nm * V_SHELL_INSET, torso_w(p)) if c.z >= 1.785 or front else None)
		shell.append((c, row))
	# The last ring tucks just inside the neck (build_neck_and_head's ring
	# at 1.85), so the skin runs on into it.
	nc = Vector((HEAD_X, COLLAR_Y, 1.856))
	neck_in = [profile_point(nc, SIDE, FORWARD, 2.0 * math.pi * i / n, P(0.066, 0.066, 0.056, 0.068))
		for i in range(n)]
	shell.append((nc, skin.ring(neck_in, torso_w)))
	for (ca, ra), (cb, rb) in zip(shell, shell[1:]):
		for i in range(n):
			j = (i + 1) % n
			quad = [ra[i], ra[j], rb[j], rb[i]]
			if None in quad:
				continue
			mid = sum((skin.co[k] for k in quad), Vector()) / 4.0
			skin.face(quad, "skin", (Vector((ca.x, lerp(ca.y, cb.y, 0.5), mid.z)),))

	build_armholes(shirt, shirt.bvh(shirt.faces[first:]), arm_trees)


## Armhole binding: the band's width across the guernsey, its height off
## it, and how many points round each armhole.
## 2026-12-01: 12 mm (was 22): the reference's binding is a thin line, and
## on the sash side (it takes the sash's colour there) 22 mm read as a wide
## red stripe down the front of the shoulder.
ARMHOLE_WIDTH = 0.012
ARMHOLE_LIFT = 0.0035
## The armhole (2026-11-25, fourth pass: "the shoulders still look like
## they are only just touching, they should be joined and coming out of the
## upper body"). Before, the armhole's binding ran round the seam where the
## arm leaves the guernsey, so the cloth went all the way out to the arm
## and from the front the arm hung beside a box of shirt. The reference's
## singlet is cut in: from the front, its armhole curves from the strap's
## end down and in across the upper chest to the armpit, and outside that
## curve the shoulder (the deltoid's front and the top of the pec) is skin
## that the arm grows out of.
##
## So: ARMHOLE_EDGE gives, by height, how far out (|x|, m) the guernsey
## stays cloth; every part of its surface further out, front, side and back,
## is covered by a skin shell lying ARMHOLE_SHELL_LIFT over it, and a
## binding runs along that edge (up the front, over the shoulder at the
## top row, down the back). Shell and binding are weighted as the guernsey
## under them (torso_w), so they move as one; the arm goes through the
## shell exactly as it went through the cloth. Unplaytested look.
ARMHOLE_EDGE = [
	(1.540, 0.216), (1.575, 0.205), (1.615, 0.193), (1.660, 0.183),
	(1.705, 0.176), (1.750, 0.171), (1.790, 0.168), (1.812, 0.167),
]
ARMHOLE_ROWS = 13
ARMHOLE_ARC_POINTS = 9
## 4 mm: at 1.6 the guernsey's curve came up between the shell's flat
## faces (red fragments through the skin under the sash).
ARMHOLE_SHELL_LIFT = 0.004
## The binding stands this far off the guernsey, over the shell.
ARMHOLE_BIND_LIFT = 0.006


def armhole_edge_x(z):
	for (z0, x0), (z1, x1) in zip(ARMHOLE_EDGE, ARMHOLE_EDGE[1:]):
		if z <= z1:
			return lerp(x0, x1, ramp(z, z0, z1))
	return ARMHOLE_EDGE[-1][1]


def _resample(poly, count):
	"""count points evenly by arc length along a polyline."""
	lengths = [0.0]
	for a, b in zip(poly, poly[1:]):
		lengths.append(lengths[-1] + (b - a).length)
	total = lengths[-1]
	out = []
	for k in range(count):
		target = total * k / (count - 1)
		for j in range(len(poly) - 1):
			if lengths[j + 1] >= target or j == len(poly) - 2:
				seg = max(lengths[j + 1] - lengths[j], 1e-9)
				out.append(poly[j].lerp(poly[j + 1], clamp01((target - lengths[j]) / seg)))
				break
	return out


def build_armholes(shirt, tree, arm_trees):
	"""The skin shell outside ARMHOLE_EDGE and the binding along it, each
	side. Rows run up the side of the guernsey; each row is the arc of the
	guernsey's ring outside the edge, from where the ring crosses the edge
	behind to where it crosses it in front (resampled evenly), projected onto
	the guernsey itself and lifted off it."""
	n = GUERNSEY_SEGMENTS
	grid = guernsey_grid(n)
	z0, z1 = ARMHOLE_EDGE[0][0], ARMHOLE_EDGE[-1][0]
	m = ARMHOLE_ARC_POINTS
	for sign in (1.0, -1.0):
		rows = []
		for r in range(ARMHOLE_ROWS):
			z = lerp(z0, z1, r / (ARMHOLE_ROWS - 1))
			X = armhole_edge_x(z)
			pts = [column_at(grid, i, z) for i in range(n)]
			sx = [sign * (p.x - 0.004) - X for p in pts]
			start = None
			for i in range(n):
				j = (i + 1) % n
				if sx[i] < 0.0 <= sx[j]:
					start = i
			if start is None:
				continue
			t = -sx[start] / (sx[(start + 1) % n] - sx[start])
			poly = [pts[start].lerp(pts[(start + 1) % n], t)]
			i = (start + 1) % n
			while sx[i] >= 0.0:
				poly.append(pts[i])
				nxt = (i + 1) % n
				if sx[nxt] < 0.0:
					t = sx[i] / (sx[i] - sx[nxt])
					poly.append(pts[i].lerp(pts[nxt], t))
					break
				i = nxt
			row = []
			for p in _resample(poly, m):
				hit, nh, _, _ = tree.find_nearest(p)
				row.append((hit, nh.normalized()))
			rows.append((z, row))
		if len(rows) < 2:
			continue
		# The shell.
		idx = [shirt.ring([p + nm * ARMHOLE_SHELL_LIFT for p, nm in row], torso_w) for _, row in rows]
		for (za, _), ra, rb in zip(rows, idx, idx[1:]):
			c = Vector((0.004, spine_y(za), za))
			for k in range(m - 1):
				shirt.face([ra[k], ra[k + 1], rb[k + 1], rb[k]], "skin", (c,))
		# The binding: up one edge, over the top row, down the other, closed
		# at the bottom where the edges meet.
		chain = [row[0] for _, row in rows] + rows[-1][1][1:-1] + [row[-1] for _, row in reversed(rows)]
		count = len(chain)
		half = ARMHOLE_WIDTH * 0.5
		lo_a, hi_a, hi_b, lo_b, across = [], [], [], [], []
		for k in range(count):
			p, nm = chain[k]
			tang = (chain[(k + 1) % count][0] - chain[k - 1][0]).normalized()
			side = nm.cross(tang).normalized()
			across.append(side)
			pa, na, _, _ = tree.find_nearest(p + side * half)
			pb, nb, _, _ = tree.find_nearest(p - side * half)
			na, nb = na.normalized(), nb.normalized()
			lo_a.append(pa - na * ARMHOLE_LIFT)
			hi_a.append(pa + na * ARMHOLE_BIND_LIFT)
			hi_b.append(pb + nb * ARMHOLE_BIND_LIFT)
			lo_b.append(pb - nb * ARMHOLE_LIFT)
		rings = [shirt.ring(r, torso_w) for r in (lo_a, hi_a, hi_b, lo_b)]
		for k in range(count):
			j = (k + 1) % count
			nm = chain[k][1] + chain[j][1]
			sd = across[k] + across[j]
			shirt.face([rings[0][k], rings[0][j], rings[1][j], rings[1][k]], TRIM_SLOT, sd)
			shirt.face([rings[1][k], rings[1][j], rings[2][j], rings[2][k]], TRIM_SLOT, nm)
			shirt.face([rings[2][k], rings[2][j], rings[3][j], rings[3][k]], TRIM_SLOT, -sd)


# ── shorts ────────────────────────────────────────────────────────────

## Shorts hip rings: (z, half width, front, back). Fitted AFL shorts: a
## waistband just under the guernsey's hem line, a little room for the
## glutes, and no wider at the hips than the thighs under them need.
##
## Build 8: the reference's shorts sit fuller on the hips and seat.
SHORTS_HIPS = [
	(1.262, 0.176, 0.112, 0.121),   # waistband, on the hips
	(1.200, 0.195, 0.118, 0.131),
	(1.132, 0.218, 0.124, 0.141),   # glutes
	(1.068, 0.233, 0.127, 0.141),
	(1.012, 0.238, 0.125, 0.134),
]


def build_shorts(shorts):
	"""One mesh from waistband to both hems. The two legs split off the
	bottom hip ring at a crotch vertex, so there's no seam to hide: each
	leg's first loop is half the hip ring plus that vertex, and every ring
	below matches its angles."""
	n = 20
	hips = []
	# Centred between the hip joints, not on the spine: 6thbuild's hips
	# sit at +0.140 / -0.147, so a spine-centred pair of shorts left the
	# right thigh 1 cm less room and it crossed the shorts in the carry.
	cx = (bone("upperleg.l")[0].x + bone("upperleg.r")[0].x) * 0.5
	# Low down they're centred on the hip joints too, front to back, not on
	# the spine 2.4 cm behind them: a thigh turns about its joint, and the
	# shorts in front of it were only ~5 cm away, so a running stride's
	# knee lift swept the top of the thigh out through the front of the hip.
	# A slightly squarer section there gives the front corners more room.
	hip_y = bone("upperleg.l")[0].y
	for z, hw, fr, bk in SHORTS_HIPS:
		c = Vector((cx, lerp(hip_y, spine_y(z), ramp(z, 1.10, 1.20)), z))
		sq = lerp(2.4, 2.0, ramp(z, 1.10, 1.22))
		pts = [profile_point(c, SIDE, FORWARD, 2.0 * math.pi * i / n, P(hw, hw, fr, bk, sq=sq)) for i in range(n)]
		hips.append((c, shorts.ring(pts, torso_w)))
	for (ca, ra), (cb, rb) in zip(hips, hips[1:]):
		shorts.bridge(ra, rb, "shorts", ca, cb)
	# The front panel over each hip rides up with its thigh a little, the
	# way real shorts get shoved up by a lifted knee. Rigid to the pelvis,
	# a sprint's knee lift (run_fwd) put the thigh straight through it.
	# The seat's lower edge does the same with a leg swung back (the
	# smother dive's trailing legs pushed the back of the thigh into it).
	for row, share, seat in ((2, 0.12, 0.0), (3, 0.34, 0.22)):
		c_row, ring = hips[row]
		for k in ring:
			d = shorts.co[k] - c_row
			front = clamp01(-d.y / max(d.length, 1e-6))
			back = clamp01(d.y / max(d.length, 1e-6))
			side = ramp(abs(d.x), 0.03, 0.10)
			s = (share * front + seat * back) * side
			if s > 0.0:
				ul = "upperleg.l" if d.x > 0.0 else "upperleg.r"
				w = {b: x * (1.0 - s) for b, x in shorts.w[k].items()}
				w[ul] = w.get(ul, 0.0) + s
				shorts.w[k] = w

	# Waistband lip folded inside.
	z0, hw, fr, bk = SHORTS_HIPS[0]
	c0 = Vector((cx, spine_y(z0), z0 - 0.012))
	fold = shorts.ring([profile_point(c0, SIDE, FORWARD, 2.0 * math.pi * i / n,
		P(hw - 0.012, hw - 0.012, fr - 0.011, bk - 0.011)) for i in range(n)], torso_w)
	shorts.bridge(hips[0][1], fold, "shorts", c0, c0, hint=UP)

	bottom_c, bottom = hips[-1]
	# The inseam: the crotch plus a point either side of it on the centre
	# seam, shared by both legs. With the crotch alone, each leg's inner
	# side was one flat chord from the front centre to the crotch to the
	# back centre, and the inner thigh came straight through it.
	crotch = shorts.v(Vector((cx, bottom_c.y + 0.004, 0.980)), {"pelvis": 1.0})
	seam_f = shorts.v(Vector((cx, bottom_c.y - 0.074, 0.987)), {"pelvis": 1.0})
	seam_b = shorts.v(Vector((cx, bottom_c.y + 0.082, 0.989)), {"pelvis": 1.0})
	front_i, back_i = n // 4, 3 * n // 4
	loops = {
		".l": [bottom[(back_i + k) % n] for k in range(n // 2 + 1)] + [seam_f, crotch, seam_b],
		".r": [bottom[front_i + k] for k in range(n // 2 + 1)] + [seam_b, crotch, seam_f],
	}
	for sfx, sign in ((".l", 1.0), (".r", -1.0)):
		hip, knee = bone("upperleg" + sfx)
		thigh_dir = (knee - hip).normalized()
		ul = "upperleg" + sfx
		loop = loops[sfx]
		a, s, f = frame(thigh_dir, sign)
		c_loop = hip + thigh_dir * 0.09
		thetas = []
		for k in loop:
			d = shorts.co[k] - c_loop
			thetas.append(math.atan2(d.dot(f), d.dot(s)))
		prev = loop
		prev_c = c_loop
		# Build 8: the reference's longer, looser legs, to about mid-thigh.
		# The hem stands ~1.5 cm off the quads all round (Build 7's sat a
		# centimetre off a slimmer thigh, 5.6 cm higher), and the leg runs
		# almost straight down from the seat, so the shorts read as cloth
		# hanging off the hips rather than a second skin.
		legs = [
			(0.110, P(0.114, 0.112, 0.124, 0.120), 0.22),   # eases the pelvis -> thigh blend
			(0.160, P(0.114, 0.111, 0.124, 0.119), 0.08),
			(0.215, P(0.114, 0.115, 0.124, 0.117), 0.0),
			(0.262, P(0.113, 0.115, 0.124, 0.115), 0.0),   # hem
		]
		for t, prof, pelvis_share in legs:
			c = hip + thigh_dir * t
			pts = [profile_point(c, s, f, th, prof) for th in thetas]
			w = {"pelvis": pelvis_share, ul: 1.0 - pelvis_share} if pelvis_share > 0 else {ul: 1.0}
			ring = shorts.ring(pts, w)
			shorts.bridge(prev, ring, "shorts", prev_c, c)
			prev, prev_c = ring, c
		# Blend the split loop itself between pelvis and thigh, so the legs
		# of the shorts follow the thighs from the crotch down. Like real
		# shorts, the front creases with the pelvis and the seat stretches
		# with the thigh: weighted evenly, a big hip flexion (knocked_back,
		# tackle_takedown) dragged the front of the loop up into the body
		# and the shorts caved in at the crease.
		for k in loop:
			if k in (crotch, seam_f, seam_b, bottom[front_i], bottom[back_i]):
				continue
			d = shorts.co[k] - c_loop
			back = clamp01(0.5 + 0.5 * d.dot(-f) / max(d.length, 1e-6))   # 0 front .. 1 back
			th = lerp(0.55, 0.72, back)
			shorts.w[k] = {"pelvis": 1.0 - th, ul: th}
		# The hem's lining: a short strip folded up inside, close to the
		# outer wall, so the edge has thickness without a cuff showing.
		c_hem = hip + thigh_dir * 0.256
		hem_fold = shorts.ring([profile_point(c_hem, s, f, th, P(0.110, 0.106, 0.121, 0.112)) for th in thetas], {ul: 1.0})
		shorts.bridge(prev, hem_fold, "shorts", c_hem, c_hem, hint=-thigh_dir)
	# The crotch and the two centre-seam vertices belong to both legs. The
	# crotch itself follows them more: at 70% pelvis a running stride left
	# it behind and the leading thigh came through the inside of the leg.
	for k in (bottom[front_i], bottom[back_i]):
		shorts.w[k] = {"pelvis": 0.7, "upperleg.l": 0.15, "upperleg.r": 0.15}
	for k in (seam_f, seam_b):
		shorts.w[k] = {"pelvis": 0.6, "upperleg.l": 0.2, "upperleg.r": 0.2}
	shorts.w[crotch] = {"pelvis": 0.5, "upperleg.l": 0.25, "upperleg.r": 0.25}


# ── boots ─────────────────────────────────────────────────────────────

## Boot cross-sections along the foot: (y, half width, top z, sole z).
## A low cut, like a real football boot: the collar sits just under the
## ankle, so a pointed foot (the tackled clip points it to 5° off the
## shin) has a short lever to wrench the collar round the sock.
## 2026-11-25: the heel and ankle rows ~1 cm taller (the reference's boots
## have a high collar and a deep heel), the sole thicker (SOLE).
BOOT = [
	(0.078, 0.028, 0.114, 0.020),
	(0.062, 0.046, 0.138, 0.014),
	(0.020, 0.054, 0.142, 0.012),
	(-0.030, 0.054, 0.132, 0.012),
	(-0.090, 0.051, 0.100, 0.012),
	(-0.150, 0.054, 0.086, 0.012),
	(-0.210, 0.055, 0.076, 0.012),
	(-0.270, 0.051, 0.066, 0.014),
	(-0.310, 0.041, 0.056, 0.020),
	(-0.334, 0.026, 0.046, 0.028),
]
SOLE = 0.022


## 2026-11-25: BOOT's toe runs 0.36 m in front of the ankle, a 0.41 m boot
## where a real one on this 2.15 m rig is ~0.31-0.34; side on, the boots
## read as flippers next to the reference's. Everything in front of the
## ankle is pulled in by this (the studs too): 0.80 first, then 0.72 (~0.32
## m) after the side-on comparison. Gameplay's BootPoint comes from the
## skeleton, not the mesh.
BOOT_FRONT_SCALE = 0.72


def boot_y(y, ankle_y):
	return ankle_y + (y - ankle_y) * BOOT_FRONT_SCALE if y < ankle_y else y


def build_boots(boots):
	for sfx in (".l", ".r"):
		a0, _ = bone("foot" + sfx)
		x0 = a0.x
		ft = "foot" + sfx

		def bw(p):
			share = ankle_foot(p.z)
			return {ft: share, "lowerleg" + sfx: 1.0 - share} if share < 1.0 else {ft: 1.0}

		rings = []
		for y, w, zt, zs in BOOT:
			y = boot_y(y, a0.y)
			prof = [
				(-w, zs), (-w, zs + SOLE), (-w * 0.98, zs + (zt - zs) * 0.45), (-w * 0.74, zt - 0.014),
				(-w * 0.28, zt), (w * 0.28, zt), (w * 0.74, zt - 0.014), (w * 0.98, zs + (zt - zs) * 0.45),
				(w, zs + SOLE), (w, zs),
			]
			pts = [Vector((x0 + px, y, pz)) for px, pz in prof]
			rings.append((Vector((x0, y, (zt + zs) * 0.5)), boots.ring(pts, bw)))
		# Ring segments: 0 the sole's outer edge, 1-7 the upper, 8 the other
		# edge, 9 the underside.
		seg = ["sole"] + ["boot"] * 7 + ["sole", "sole"]
		for (ca, ra), (cb, rb) in zip(rings, rings[1:]):
			boots.bridge(ra, rb, None, ca, cb, slots=seg)
		hc = rings[0][0]
		boots.cap(rings[0][1], hc + Vector((0, 0.012, 0)), bw(hc), "boot")
		tc = rings[-1][0]
		boots.cap(rings[-1][1], tc + Vector((0, -0.012, -0.004)), {ft: 1.0}, "boot")

		# Studs: six hex frustums, four under the forefoot, two at the heel.
		for sx, sy in ((-0.030, -0.205), (0.030, -0.205), (-0.028, -0.268), (0.028, -0.268),
				(-0.022, 0.032), (0.022, 0.032)):
			c = Vector((x0 + sx, boot_y(sy, a0.y), 0.0))
			top = boots.ring([c + Vector((math.cos(k * math.pi / 3) * 0.0095, math.sin(k * math.pi / 3) * 0.0095, 0.013)) for k in range(6)], {ft: 1.0})
			bot = boots.ring([c + Vector((math.cos(k * math.pi / 3) * 0.0062, math.sin(k * math.pi / 3) * 0.0062, 0.0)) for k in range(6)], {ft: 1.0})
			boots.bridge(top, bot, "studs", c + Vector((0, 0, 0.013)), c)
			boots.face(list(bot), "studs", Vector((0, 0, -1)))


# ── entry point ───────────────────────────────────────────────────────

def remove_build6_meshes():
	removed = []
	for name in BUILD6_MESHES:
		ob = bpy.data.objects.get(name)
		if ob is None:
			continue
		me = ob.data
		bpy.data.objects.remove(ob, do_unlink=True)
		if me.users == 0:
			bpy.data.meshes.remove(me)
		removed.append(name)
	return removed


def remove_old_materials():
	"""The first Build 7 had a material per kit slot; this one has one."""
	gone = []
	for m in list(bpy.data.materials):
		if m.name != MATERIAL and m.users == 0:
			gone.append(m.name)
			bpy.data.materials.remove(m)
	return gone


def build():
	arm = bpy.data.objects[ARMATURE]
	collection = arm.users_collection[0]
	removed = remove_build6_meshes()

	skin = Part("Body")
	build_legs(skin)
	build_arms(skin)
	build_hands(skin)
	hair = Part("Hair")
	build_neck_and_head(skin, hair)
	shirt = Part("Guernsey")
	build_guernsey(shirt, skin, {k: skin.bvh(skin.faces[a:b]) for k, (a, b) in skin.arm_faces.items()})
	shorts = Part("Shorts")
	build_shorts(shorts)
	boots = Part("Boots")
	build_boots(boots)

	report = {"removed_build6_meshes_from_copy": removed}
	total = 0
	for part in (skin, hair, shirt, shorts, boots):
		ob = build_object(part, arm, collection)
		tris = sum(len(p.vertices) - 2 for p in ob.data.polygons)
		total += tris
		slots = sorted({s for _, s in part.faces})
		report[ob.name] = {"verts": len(ob.data.vertices), "tris": tris, "slots": slots}
	report["total_tris"] = total
	report["old_materials_removed"] = remove_old_materials()
	deform = {b.name for b in arm.data.bones if b.use_deform}
	for part in (skin, hair, shirt, shorts, boots):
		bad = {b for w in part.w for b in w if b not in deform}
		if bad:
			report.setdefault("WARNING_non_deform_weights", {})[part.name] = sorted(bad)
	return report


if __name__ == "__main__":
	result = build()
	print("build_8thbuild_mesh:", result)
	if "--save" in sys.argv:
		bpy.ops.wm.save_mainfile()
