"""How far the arms and hands go inside the body: a build's own clips, frame by
frame, on its real skinned mesh. See docs/BUILD9_MODEL.md ("Arm clearance").

    blender assets/blender/9thbuild.blend --background --python tools/blender/arm_clearance.py [-- --frames=24 --only=run_fwd,jog_fwd]
    blender assets/blender/8thbuild.blend --background --python tools/blender/arm_clearance.py -- --body=B8_Body
    blender --background --python tools/blender/arm_clearance.py -- --posed=<dump dir>   (the game's poses, scripts/dev/arm_clearance.gd)

An arm vertex is one wholly on the upper arm, forearm or hand (no torso
weight), at least SHOULDER_SKIP from the shoulder joint at rest, so the
deltoid's own crease against the chest isn't counted. The body is every face
with no arm weight at all: trunk, neck, head, legs. A vertex is inside when the
nearest body surface faces away from it: depth = distance to that surface.
Reported per clip: the worst depth, where (arm part -> body region), and the
share of sampled frames with anything over TOUCH deep (a crease, not a fault)
and over BAD deep (an arm visibly through the body).

Inside is decided by the generalised winding number of the body triangles
(> 0.5), not by the nearest face's normal: the body has holes where the arms
were taken out and a fold where the guernsey hangs over the shorts, and the
nearest-normal test calls a hand beside the hem "150 mm in".

Exit code 1 (headless) if --max-depth=<m> is given and any clip passes it.
"""

import json
import math
import os
import sys
from collections import defaultdict

import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

ARM_GROUPS = ("upperarm", "lowerarm", "hand")
SHOULDER_SKIP = 0.12
TOUCH = 0.005
BAD = 0.015
SEARCH = 0.15


def _part(name):
	base = name.split(".")[0]
	return base if base in ARM_GROUPS else None


def labels_from_groups(ob):
	"""Per vertex: arm weight (0-1), dominant group name."""
	names = {g.index: g.name for g in ob.vertex_groups}
	arm_w, dom = [], []
	for v in ob.data.vertices:
		w = 0.0
		best, bw = "?", -1.0
		for g in v.groups:
			n = names[g.group]
			if _part(n):
				w += g.weight
			if g.weight > bw:
				best, bw = n, g.weight
		arm_w.append(w)
		dom.append(best)
	return arm_w, dom


def setup(rest_co, tris, arm_w, dom, shoulders):
	"""Which vertices are tested and which triangles are the body."""
	test = []
	for i, (w, d) in enumerate(zip(arm_w, dom)):
		if w < 0.999:
			continue
		side = "l" if d.endswith(".l") or d.endswith("Left") else "r"
		sh = shoulders.get(side)
		if sh is not None and (rest_co[i] - sh).length < SHOULDER_SKIP:
			continue
		test.append(i)
	body = [t for t in tris if all(arm_w[k] == 0.0 for k in t)]
	return test, body


def winding(points, tris_xyz):
	"""Generalised winding number of each point (P,3) against triangles
	(T,3,3): ~1 inside a closed surface, ~0 outside (Jacobson et al. 2013)."""
	out = np.zeros(len(points))
	for s in range(0, len(points), 64):
		p = points[s:s + 64][:, None, None, :]
		d = tris_xyz[None, :, :, :] - p
		a, b, c = d[..., 0, :], d[..., 1, :], d[..., 2, :]
		la, lb, lc = (np.linalg.norm(v, axis=-1) for v in (a, b, c))
		num = np.einsum("ijk,ijk->ij", a, np.cross(b, c))
		den = la * lb * lc + np.einsum("ijk,ijk->ij", a, b) * lc + np.einsum("ijk,ijk->ij", b, c) * la \
			+ np.einsum("ijk,ijk->ij", c, a) * lb
		out[s:s + 64] = np.arctan2(num, den).sum(axis=1) / (2.0 * math.pi)
	return out


def measure(co, test, body, dom):
	"""(worst depth, where), vertices over TOUCH, vertices over BAD. co: a
	list of Vectors or an (N, 3) array."""
	arr = co if isinstance(co, np.ndarray) else np.array([tuple(v) for v in co])
	bvh = BVHTree.FromPolygons(arr.tolist(), body, all_triangles=True)
	near = []
	for i in test:
		p = Vector(arr[i])
		hit = bvh.find_nearest(p, SEARCH)
		if hit[0] is not None and (p - hit[0]).dot(hit[1]) < 0.0:
			near.append((i, hit))
	worst = (0.0, "")
	touching = bad = 0
	if not near:
		return worst, 0, 0
	tris_xyz = arr[np.array(body)]
	w = winding(arr[[i for i, _ in near]], tris_xyz)
	for (i, (loc, normal, face, dist)), wn in zip(near, w):
		if abs(wn) < 0.5:
			continue
		if dist > worst[0]:
			worst = (dist, "%s -> %s" % (dom[i], dom[body[face][0]]))
		touching += dist > TOUCH
		bad += dist > BAD
	return worst, touching, bad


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


def evaluated_co(ob):
	dg = bpy.context.evaluated_depsgraph_get()
	ev = ob.evaluated_get(dg)
	me = ev.to_mesh()
	co = [ob.matrix_world @ v.co for v in me.vertices]
	ev.to_mesh_clear()
	return co


def report(rows, max_depth):
	print("%-22s %9s  %-38s %8s %8s" % ("clip", "worst mm", "where", ">5mm", ">15mm"))
	over = False
	for name, r in rows:
		print("%-22s %9.1f  %-38s %7.0f%% %7.0f%%" % (name, r["worst"][0] * 1000.0, r["worst"][1],
			100.0 * r["touch_frames"] / max(r["frames"], 1), 100.0 * r["bad_frames"] / max(r["frames"], 1)))
		if max_depth is not None and r["worst"][0] > max_depth:
			over = True
	return over


def clips(argv):
	frames = 24
	only = set()
	body_name = "B9_Body"
	max_depth = None
	for a in argv:
		if a.startswith("--frames="):
			frames = int(a.split("=")[1])
		elif a.startswith("--only="):
			only = set(a.split("=")[1].split(","))
		elif a.startswith("--body="):
			body_name = a.split("=")[1]
		elif a.startswith("--max-depth="):
			max_depth = float(a.split("=")[1])
	ob = bpy.data.objects[body_name]
	arm = ob.find_armature()
	set_action(arm, None)
	for pb in arm.pose.bones:
		pb.location = (0, 0, 0)
		pb.rotation_euler = (0, 0, 0)
		pb.rotation_quaternion = (1, 0, 0, 0)
	bpy.context.view_layer.update()
	rest = evaluated_co(ob)
	shoulders = {}
	for side in ("l", "r"):
		b = arm.pose.bones.get("upperarm." + side)
		if b:
			shoulders[side] = arm.matrix_world @ b.head
	arm_w, dom = labels_from_groups(ob)
	tris = []
	me = ob.data
	me.calc_loop_triangles()
	for t in me.loop_triangles:
		tris.append(tuple(t.vertices))
	test, body = setup(rest, tris, arm_w, dom, shoulders)
	print("%s: %d arm vertices tested against %d body triangles" % (body_name, len(test), len(body)))
	w, _, _ = measure(rest, test, body, dom)
	print("rest pose: worst %.1f mm %s" % (w[0] * 1000.0, w[1]))
	rows = []
	for act in actions(arm):
		if only and act.name not in only:
			continue
		set_action(arm, act)
		f0, f1 = int(act.frame_range[0]), int(act.frame_range[1])
		r = {"worst": (0.0, ""), "frames": 0, "touch_frames": 0, "bad_frames": 0}
		for k in range(frames):
			f = f0 + (f1 - f0) * k / frames
			bpy.context.scene.frame_set(int(f), subframe=f - int(f))
			worst, touching, bad = measure(evaluated_co(ob), test, body, dom)
			r["frames"] += 1
			r["touch_frames"] += 1 if touching else 0
			r["bad_frames"] += 1 if bad else 0
			if worst[0] > r["worst"][0]:
				r["worst"] = (worst[0], "%s @%.0f" % (worst[1], f))
		rows.append((act.name, r))
	set_action(arm, None)
	return report(rows, max_depth)


def posed(argv):
	"""The game's poses: a dump dir from scripts/dev/arm_clearance.gd with
	mesh.json (triangles, arm weight, dominant bone, rest positions, shoulder
	joints) and <move>.bin (frames of float32 x,y,z per vertex)."""
	root = next(a.split("=", 1)[1] for a in argv if a.startswith("--posed="))
	max_depth = None
	for a in argv:
		if a.startswith("--max-depth="):
			max_depth = float(a.split("=")[1])
	meta = json.load(open(os.path.join(root, "mesh.json")))
	rest = [Vector(p) for p in meta["rest"]]
	# Godot's front faces wind clockwise, Blender's counter-clockwise: turned
	# round so the normals face out.
	tris = [(t[0], t[2], t[1]) for t in meta["tris"]]
	arm_w = meta["arm_w"]
	dom = meta["dom"]
	shoulders = {k: Vector(v) for k, v in meta["shoulders"].items()}
	test, body = setup(rest, tris, arm_w, dom, shoulders)
	print("game mesh: %d arm vertices tested against %d body triangles" % (len(test), len(body)))
	n = len(rest)
	rows = []
	for move in meta["moves"]:
		data = open(os.path.join(root, move + ".bin"), "rb").read()
		count = len(data) // (n * 12)
		r = {"worst": (0.0, ""), "frames": 0, "touch_frames": 0, "bad_frames": 0}
		for f in range(count):
			co = np.frombuffer(data, dtype="<f4", count=n * 3, offset=f * n * 12).reshape(n, 3).astype(float)
			worst, touching, bad = measure(co, test, body, dom)
			r["frames"] += 1
			r["touch_frames"] += 1 if touching else 0
			r["bad_frames"] += 1 if bad else 0
			if worst[0] > r["worst"][0]:
				r["worst"] = (worst[0], "%s #%d" % (worst[1], f))
		rows.append((move, r))
	return report(rows, max_depth)


def main(argv):
	over = posed(argv) if any(a.startswith("--posed=") for a in argv) else clips(argv)
	if over and bpy.app.background:
		sys.exit(1)


if __name__ == "__main__":
	main(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
