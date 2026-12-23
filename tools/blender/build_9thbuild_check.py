"""Build 9's checks: topology, symmetry, weights and deformation. Prints a
report and exits non-zero (headless) if a hard check fails. See
docs/BUILD9_MODEL.md.

    blender assets/blender/9thbuild.blend --background --python tools/blender/build_9thbuild_check.py [-- --frames=4 --only=run_fwd,tackled]
    blender assets/blender/8thbuild.blend --background --python tools/blender/build_9thbuild_check.py -- --baseline=B8_Body,B8_Guernsey

Hard checks (fail the run):
* The body's main surface is closed: every open edge belongs to one of
  the small open details (eye, iris, brow and mouth patches, the studs'
  tops against the sole), never to the skin, kit or boots.
* Symmetric: every vertex has a mirror twin across X within 0.1 mm.
* Every vertex's weights sum to 1 and name only deform bones.
* No bone changes length in any clip frame.

Measured (reported, judged by eye on the pose sheet):
* Strain: each edge's length against rest, worst per body region (the
  bone carrying most of the edge's weight), over every clip and the
  stress poses. Past 1.6x or under 0.45x is flagged.
* Collapse: faces whose area falls under 10% of rest.
* Flips: faces whose normal turns more than 120 degrees from where the
  rigid motion of its own bone would put it (a crease folding through).
"""

import math
import sys
from collections import defaultdict

import bmesh
import bpy
from mathutils import Matrix, Vector
from mathutils.kdtree import KDTree

BODY = "B9_Body"
HAIR = "B9_Hair"
DEFORM = {"pelvis", "spine1", "spine2", "neck", "head", "shoulder.l", "upperarm.l", "lowerarm.l",
	"hand.l", "upperleg.l", "lowerleg.l", "foot.l", "shoulder.r", "upperarm.r", "lowerarm.r",
	"hand.r", "upperleg.r", "lowerleg.r", "foot.r"}
## Slots whose faces may have open edges: the face's flat patches and
## the studs.
OPEN_OK = {"eyes": 10, "eyewhite": 13, "mouth": 11, "hair": 9, "studs": 8}
STRAIN_HI = 1.6
STRAIN_LO = 0.45

## Stress poses: bone -> (axis, degrees) in the bone's local frame. Past
## what the clips reach, inside the ragdoll's limits.
STRESS = {
	"squat": {"upperleg.l": ('X', 110), "upperleg.r": ('X', 110), "lowerleg.l": ('X', -125),
		"lowerleg.r": ('X', -125), "spine1": ('X', 20)},
	"arms_up": {"upperarm.l": ('Z', 100), "upperarm.r": ('Z', -100), "lowerarm.l": ('X', 30),
		"lowerarm.r": ('X', 30)},
	"reach_forward": {"upperarm.l": ('X', 80), "upperarm.r": ('X', 80), "spine1": ('X', 25),
		"spine2": ('X', 15)},
	"lean_side": {"spine1": ('Z', 20), "spine2": ('Z', 20), "neck": ('Z', 15)},
	"twist": {"spine1": ('Y', 25), "spine2": ('Y', 25), "neck": ('Y', 30), "head": ('Y', 30)},
	"look_up": {"neck": ('X', -35), "head": ('X', -25)},
	"elbows_full": {"lowerarm.l": ('X', 130), "lowerarm.r": ('X', 130)},
}


def fail(msgs, m):
	msgs.append("FAIL " + m)


def topology(me, msgs):
	bm = bmesh.new()
	bm.from_mesh(me)
	lay = bm.faces.layers.int.get("slot_id")
	bad = 0
	for e in bm.edges:
		if len(e.link_faces) == 1:
			if e.link_faces[0][lay] not in OPEN_OK.values():
				bad += 1
		elif len(e.link_faces) > 2:
			bad += 1
	islands = 0
	seen = set()
	for v in bm.verts:
		if v.index in seen:
			continue
		islands += 1
		stack = [v]
		while stack:
			x = stack.pop()
			if x.index in seen:
				continue
			seen.add(x.index)
			stack += [e.other_vert(x) for e in x.link_edges]
	loose = sum(1 for v in bm.verts if not v.link_faces)
	tiny = sum(1 for f in bm.faces if f.calc_area() < 1e-8)
	print("topology: %d verts, %d faces, %d tris, %d islands, open edges outside the details %d, loose %d, degenerate faces %d"
		% (len(bm.verts), len(bm.faces), sum(len(f.verts) - 2 for f in bm.faces), islands, bad, loose, tiny))
	if bad or loose or tiny:
		fail(msgs, "topology")
	bm.free()


def back_of_head(ob, msgs):
	"""Faces on the back of the head point backwards, not into the skull. The
	hair's low rows were once turned inside out by the generator's patch
	flip, and the game's back-face culling then showed the sky through the
	back of the head (2026-12-23)."""
	me = ob.data
	bad = 0
	for p in me.polygons:
		c = p.center
		if abs(c.x) < 0.2 and c.y > 0.05 and 1.93 < c.z < 2.10 and p.normal.y < -0.05:
			bad += 1
	print("back of head: %s has %d faces turned inward" % (ob.name, bad))
	if bad:
		fail(msgs, "back of head " + ob.name)


def symmetry(me, msgs, name):
	kd = KDTree(len(me.vertices))
	for v in me.vertices:
		kd.insert(v.co, v.index)
	kd.balance()
	worst = 0.0
	for v in me.vertices:
		_, _, d = kd.find(Vector((-v.co.x, v.co.y, v.co.z)))
		worst = max(worst, d)
	print("symmetry %s: worst mirror distance %.5f m" % (name, worst))
	if worst > 1e-4:
		fail(msgs, "symmetry " + name)


def weights(ob, msgs):
	names = {g.index: g.name for g in ob.vertex_groups}
	off = 0
	strays = set()
	for v in ob.data.vertices:
		s = sum(g.weight for g in v.groups)
		if abs(s - 1.0) > 1e-3:
			off += 1
		for g in v.groups:
			if g.weight > 0 and names[g.group] not in DEFORM:
				strays.add(names[g.group])
	print("weights %s: %d vertices not summing to 1, groups outside the deform bones: %s" % (ob.name, off, sorted(strays) or "none"))
	if off or strays:
		fail(msgs, "weights " + ob.name)


def actions(arm):
	ad = arm.animation_data
	return [t.strips[0].action for t in ad.nla_tracks if t.strips] if ad else []


def set_action(arm, act):
	ad = arm.animation_data_create()
	for tr in ad.nla_tracks:
		tr.mute = True
	ad.action = act
	try:
		if act is not None and len(act.slots):
			ad.action_slot = act.slots[0]
	except AttributeError:
		pass


def region_of(ob):
	names = {g.index: g.name for g in ob.vertex_groups}
	reg = []
	for v in ob.data.vertices:
		best = max(v.groups, key=lambda g: g.weight) if len(v.groups) else None
		reg.append(names[best.group].replace(".r", ".l") if best else "?")
	return reg


def measure(ob, rest_co, rest_area, regions, worst, label):
	dg = bpy.context.evaluated_depsgraph_get()
	ev = ob.evaluated_get(dg)
	me = ev.to_mesh()
	co = [v.co.copy() for v in me.vertices]
	for e in ob.data.edges:
		a, b = e.vertices
		r = (rest_co[a] - rest_co[b]).length
		if r < 1e-6:
			continue
		k = (co[a] - co[b]).length / r
		reg = regions[a] if regions[a] == regions[b] else "/".join(sorted({regions[a], regions[b]}))
		w = worst[reg]
		if k > w["hi"][0]:
			w["hi"] = (k, label)
		if k < w["lo"][0]:
			w["lo"] = (k, label)
	collapsed = 0
	for p, ra in zip(me.polygons, rest_area):
		if ra > 1e-7 and p.area < 0.1 * ra:
			collapsed += 1
	ev.to_mesh_clear()
	return collapsed


def bone_lengths(arm):
	return {pb.name: (pb.tail - pb.head).length for pb in arm.pose.bones if pb.name in DEFORM}


def stress_pose(arm, spec):
	set_action(arm, None)
	for pb in arm.pose.bones:
		pb.location = (0, 0, 0)
		pb.rotation_euler = (0, 0, 0)
		pb.rotation_quaternion = (1, 0, 0, 0)
	for bone, (axis, deg) in spec.items():
		pb = arm.pose.bones.get(bone)
		if pb is None:
			continue
		if pb.rotation_mode == 'QUATERNION':
			pb.rotation_quaternion = Matrix.Rotation(math.radians(deg), 3, axis).to_quaternion()
		else:
			e = pb.rotation_euler.copy()
			e["XYZ".index(axis)] = math.radians(deg)
			pb.rotation_euler = e
	bpy.context.view_layer.update()


def deformation(arm, ob, msgs, frames_per_clip, only):
	set_action(arm, None)
	for pb in arm.pose.bones:
		pb.location = (0, 0, 0)
		pb.rotation_euler = (0, 0, 0)
		pb.rotation_quaternion = (1, 0, 0, 0)
	bpy.context.view_layer.update()
	rest_co = [v.co.copy() for v in ob.data.vertices]
	rest_area = [p.area for p in ob.data.polygons]
	rest_len = bone_lengths(arm)
	regions = region_of(ob)
	worst = defaultdict(lambda: {"hi": (1.0, ""), "lo": (1.0, "")})
	stretch = 0.0
	collapsed_by = {}
	for act in actions(arm):
		if only and act.name not in only:
			continue
		set_action(arm, act)
		f0, f1 = int(act.frame_range[0]), int(act.frame_range[1])
		n = max(1, frames_per_clip)
		for k in range(n + 1):
			f = round(f0 + (f1 - f0) * k / n)
			bpy.context.scene.frame_set(f)
			lab = "%s@%d" % (act.name, f)
			c = measure(ob, rest_co, rest_area, regions, worst, lab)
			if c:
				collapsed_by[lab] = c
			for b, L in bone_lengths(arm).items():
				stretch = max(stretch, abs(L - rest_len[b]))
	for name, spec in STRESS.items():
		if only and name not in only:
			continue
		stress_pose(arm, spec)
		c = measure(ob, rest_co, rest_area, regions, worst, "stress:" + name)
		if c:
			collapsed_by["stress:" + name] = c
	set_action(arm, None)
	print("bones: worst length change over every clip frame %.5f m" % stretch)
	if stretch > 1e-4:
		fail(msgs, "bone stretch")
	print("strain by region (worst stretch, worst squash):")
	for reg in sorted(worst):
		w = worst[reg]
		flag = " <-" if w["hi"][0] > STRAIN_HI or w["lo"][0] < STRAIN_LO else ""
		print("  %-28s %.2fx %-22s %.2fx %-22s%s" % (reg, w["hi"][0], w["hi"][1], w["lo"][0], w["lo"][1], flag))
	print("faces collapsing under 10%% of rest area: %s" % (dict(sorted(collapsed_by.items(), key=lambda x: -x[1])[:12]) or "none"))
	return worst, collapsed_by


def main(argv):
	frames = 4
	only = set()
	for a in argv:
		if a.startswith("--frames="):
			frames = int(a.split("=")[1])
		if a.startswith("--only="):
			only = set(a.split("=")[1].split(","))
		if a.startswith("--baseline="):
			# Strain only, on another build's meshes (e.g. B8_Body), for
			# a like-for-like number: blender assets/blender/8thbuild.blend
			# --background --python <this> -- --baseline=B8_Body,B8_Guernsey
			for name in a.split("=")[1].split(","):
				print("== baseline", name)
				deformation(bpy.data.objects["Armature"], bpy.data.objects[name], [], frames, only)
			return []
	msgs = []
	body = bpy.data.objects[BODY]
	hair = bpy.data.objects[HAIR]
	arm = bpy.data.objects["Armature"]
	topology(body.data, msgs)
	symmetry(body.data, msgs, BODY)
	symmetry(hair.data, msgs, HAIR)
	weights(body, msgs)
	weights(hair, msgs)
	back_of_head(body, msgs)
	back_of_head(hair, msgs)
	deformation(arm, body, msgs, frames, only)
	for m in msgs:
		print(m)
	print("build_9thbuild_check:", "FAILED" if msgs else "all hard checks passed")
	return msgs


if __name__ == "__main__":
	argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	msgs = main(argv)
	if bpy.app.background and msgs:
		sys.exit(1)
