"""Motion audit for Build 8's clips: does each clip MOVE well, as opposed to
does the mesh deform well (audit_8thbuild_anim.py) or does one layer come
through another (check_deform.py)?

Per clip, sampled at SUB subframes a frame (120 Hz at the scene's 24 fps):

* start / end  - how far the clip's first and last frame put the wrists,
                 elbows, knees, ankles and head from where the arms-down
                 idle has them (cm, the worst joint). The state machine
                 cross-fades 0.10 s in and 0.18 s out, so a big "end" is a
                 limb that swings across the body in 0.18 s as the clip
                 hands back: the A-pose "idle_base" every clip is built from
                 shows here as ~25 cm at the wrists. Loops (gaits, idle) and
                 the get-ups' lying start are reported but not flagged.
* speed        - the fastest any bone turns (rad/s) and where. A sprint arm
                 swing is ~10; a flail or a snap is 25+.
* pop          - the biggest jump in a bone's turn rate between two samples
                 (rad/s per sample): a smooth fast swing scores low, a seam
                 between two keys, a flip or a blend snap scores high.
* elbow / knee - the hinge bend's worst "off axis" (deg: the forearm or shin
                 swinging out of the plane the upper arm or thigh carries;
                 the ragdoll's hinge snaps that onto its axis in one tick at
                 a hand-off, LESSONS.md) and any bend the wrong way past
                 HYPER_DEG (a hyperextended or flipped joint).
* through      - wrist and forearm skin inside the torso (mm, deepest
                 vertex): a hand through the belly or chest. The torso is
                 the guernsey's rest cross-section, slice by slice, carried
                 by the pelvis and spine bones (_torso_proxy), SHRINK inside
                 the cloth. Read flagged frames by eye.
* turf         - the lowest boot and body vertex (mm under the turf, at the
                 clip's own origin): a foot through the ground while
                 standing.

    blender assets/blender/8thbuild.blend --background --python tools/blender/audit_8thbuild_motion.py
    blender ... --python tools/blender/audit_8thbuild_motion.py -- --only=kick,tackled

Nothing is saved. Thresholds are judgement calls for a low-poly figure
viewed at match distance, not measurements.
"""

import math
import sys

import bpy
from mathutils import Vector

sys.dont_write_bytecode = True

ARMATURE = "Armature"
IDLE = "idle"
SUB = 5                       # samples a frame (24 fps -> 120 Hz)
HYPER_DEG = 20.0             # the idle's own hanging arm reads ~12 (the carrying angle)
## Flag thresholds (judgement calls).
END_CM = 12.0
SPEED_RAD = 25.0
POP_RAD = 6.0                 # rad/s change between two 120 Hz samples
OFF_AXIS_DEG = 35.0
THROUGH_MM = 10.0
TURF_MM = 15.0
## Clips that loop or start lying down: their ends aren't a hand-back.
LOOPS = {"idle", "idle_base", "walk", "jog_fwd", "run_fwd", "run_back", "run_fwd_l",
	"run_fwd_r", "strafe_l", "strafe_r", "carry"}
GETUPS = {"getup_face_down", "getup_face_up", "getup_roll"}
## On the turf by design: lying or diving. Turf depth is still printed.
GROUNDED = {"tackled", "tackle_takedown", "knocked_back", "smother_dive"} | GETUPS

JOINTS = {
	"wrist.l": ("hand.l", "head"), "wrist.r": ("hand.r", "head"),
	"elbow.l": ("lowerarm.l", "head"), "elbow.r": ("lowerarm.r", "head"),
	"knee.l": ("lowerleg.l", "head"), "knee.r": ("lowerleg.r", "head"),
	"ankle.l": ("foot.l", "head"), "ankle.r": ("foot.r", "head"),
	"head": ("head", "tail"),
}
SPIN_BONES = ["pelvis", "spine1", "spine2", "head", "shoulder.l", "shoulder.r",
	"upperarm.l", "upperarm.r", "lowerarm.l", "lowerarm.r", "hand.l", "hand.r",
	"upperleg.l", "upperleg.r", "lowerleg.l", "lowerleg.r", "foot.l", "foot.r"]
HINGES = {
	# child: (parent, the side the child bends toward, in armature axes at rest)
	"lowerarm.l": ("upperarm.l", Vector((0, -1, 0))),
	"lowerarm.r": ("upperarm.r", Vector((0, -1, 0))),
	"lowerleg.l": ("upperleg.l", Vector((0, 1, 0))),
	"lowerleg.r": ("upperleg.r", Vector((0, 1, 0))),
}


def _joints(arm):
	out = {}
	for k, (b, end) in JOINTS.items():
		pb = arm.pose.bones[b]
		out[k] = (pb.head if end == "head" else pb.tail).copy()
	return out


def _rots(arm):
	return {n: arm.pose.bones[n].matrix.to_quaternion() for n in SPIN_BONES}


def _hinge(arm, child, parent, bend_rest):
	"""(bend deg, off-axis deg, wrong-way deg) for one elbow or knee, on the
	ragdoll's hinge as author_6thbuild_clips._hinge_fit defines it: the axis
	is the child's rest direction x the way it bends (forward for an elbow,
	back for a knee), fixed in the parent; "off axis" is how far the child
	leaves the plane square to it, "wrong way" a bend the other way round."""
	pp, pc = arm.pose.bones[parent], arm.pose.bones[child]
	rp = arm.data.bones[parent].matrix_local.to_quaternion()
	rc = arm.data.bones[child]
	rest_dir = (rc.tail_local - rc.head_local).normalized()
	q = pp.matrix.to_quaternion() @ rp.inverted()
	axis = (q @ rest_dir.cross(bend_rest)).normalized()
	rest_now = q @ rest_dir
	d = (pc.tail - pc.head).normalized()
	bend = math.degrees(rest_now.angle(d))
	off = abs(90.0 - math.degrees(axis.angle(d)))
	wrong = bend if rest_now.cross(d).dot(axis) < -0.05 * max(1e-6, rest_now.cross(d).length) and bend > HYPER_DEG else 0.0
	return bend, off, wrong


def _verts(ob, groups):
	idx = {ob.vertex_groups[g].index for g in groups if g in ob.vertex_groups}
	out = []
	for v in ob.data.vertices:
		best = max(v.groups, key=lambda g: g.weight, default=None)
		if best is not None and best.group in idx and best.weight > 0.5:
			out.append(v.index)
	return out


def _evaluated(ob, dg):
	ev = ob.evaluated_get(dg)
	me = ev.to_mesh()
	mw = ob.matrix_world
	verts = [mw @ v.co for v in me.vertices]
	polys = [tuple(p.vertices) for p in me.polygons]
	ev.to_mesh_clear()
	return verts, polys


TORSO_BONES = ("pelvis", "spine1", "spine2")
SLICE = 0.02                  # m: torso proxy slice height
SHRINK = 0.015                # m: the proxy sits this far inside the guernsey


def _torso_proxy(arm, guernsey):
	"""Per torso bone, the guernsey's rest cross-section by height: {bone:
	{slice: (cx, cy, ax, ay)}}, an ellipse in the bone's own rest placement.
	A hand is "through" the body when it's inside the ellipse its height
	gives once taken back to rest through that bone. Rest cross-sections
	stand in for the posed torso, which stays near rigid on its own bones;
	a crease fooled a nearest-face test (the hem's lining faces inward)."""
	names = {g.index: g.name for g in guernsey.vertex_groups}
	pts = {b: {} for b in TORSO_BONES}
	mw = guernsey.matrix_world
	for v in guernsey.data.vertices:
		best = max(v.groups, key=lambda g: g.weight, default=None)
		if best is None or names.get(best.group) not in pts:
			continue
		co = mw @ v.co
		pts[names[best.group]].setdefault(int(co.z // SLICE), []).append(co)
	out = {}
	for b, slices in pts.items():
		out[b] = {}
		for k, cs in slices.items():
			xs = [abs(c.x) for c in cs]
			ys = [c.y for c in cs]
			ax = max(xs) - SHRINK
			ay = (max(ys) - min(ys)) / 2.0 - SHRINK
			if len(cs) >= 6 and ax > 0.03 and ay > 0.03:
				out[b][k] = ((min(ys) + max(ys)) / 2.0, ax, ay)
	return out


def _through(dg, arm, body, arms_idx, proxy):
	verts, _ = _evaluated(body, dg)
	worst = 0.0
	for b in TORSO_BONES:
		back = arm.data.bones[b].matrix_local @ arm.pose.bones[b].matrix.inverted()
		table = proxy[b]
		for i in arms_idx:
			r = back @ verts[i]
			sl = table.get(int(r.z // SLICE))
			if sl is None:
				continue
			cy, ax, ay = sl
			q = (r.x / ax) ** 2 + ((r.y - cy) / ay) ** 2
			if q < 1.0:
				worst = max(worst, (1.0 - math.sqrt(q)) * min(ax, ay))
	return worst * 1000.0


def _lowest(dg, ob):
	verts, _ = _evaluated(ob, dg)
	return min(v.z for v in verts) * 1000.0


def audit(only=None):
	arm = bpy.data.objects[ARMATURE]
	ad = arm.animation_data
	scene = bpy.context.scene
	fps = scene.render.fps
	saved = (ad.action, ad.action_slot, ad.use_nla, scene.frame_current)
	body = bpy.data.objects["B8_Body"]
	boots = bpy.data.objects["B8_Boots"]
	arm.data.pose_position = 'REST'
	bpy.context.view_layer.update()
	proxy = _torso_proxy(arm, bpy.data.objects["B8_Guernsey"])
	arm.data.pose_position = 'POSE'
	arms_idx = _verts(body, ["hand.l", "hand.r", "lowerarm.l", "lowerarm.r"])
	ad.use_nla = False
	report = {}
	try:
		for pb in arm.pose.bones:
			pb.location = (0, 0, 0)
			pb.rotation_quaternion = (1, 0, 0, 0)
			pb.rotation_euler = (0, 0, 0)
		idle_act = bpy.data.actions[IDLE]
		ad.action = idle_act
		ad.action_slot = idle_act.slots[0]
		scene.frame_set(int(idle_act.frame_range[0]))
		idle = _joints(arm)
		for act in sorted(bpy.data.actions, key=lambda a: a.name):
			if (only and act.name not in only) or act.name.endswith("_backup") or act.name == "idle_base":
				continue
			for pb in arm.pose.bones:
				pb.location = (0, 0, 0)
				pb.rotation_quaternion = (1, 0, 0, 0)
				pb.rotation_euler = (0, 0, 0)
			ad.action = act
			ad.action_slot = act.slots[0]
			f0, f1 = (int(x) for x in act.frame_range)
			r = {"speed": (0.0, "", 0.0), "pop": (0.0, "", 0.0), "off": (0.0, "", 0.0),
				"hyper": (0.0, "", 0.0), "through": (0.0, 0), "boot": (1e9, 0), "body": (1e9, 0)}
			prev_q, prev_w = None, {}
			dt = 1.0 / (fps * SUB)
			n = (f1 - f0) * SUB
			for i in range(n + 1):
				fr = f0 + i // SUB
				sub = (i % SUB) / SUB
				scene.frame_set(fr, subframe=sub)
				t = i * dt
				q = _rots(arm)
				if i == 0:
					first = _joints(arm)
				if prev_q is not None:
					for b in SPIN_BONES:
						a = prev_q[b].rotation_difference(q[b]).angle
						w = min(a, 2.0 * math.pi - a) / dt
						if w > r["speed"][0]:
							r["speed"] = (w, b, t)
						if b in prev_w and abs(w - prev_w[b]) > r["pop"][0]:
							r["pop"] = (abs(w - prev_w[b]), b, t)
						prev_w[b] = w
				prev_q = q
				for child, (parent, bend_rest) in HINGES.items():
					bend, off, wrong = _hinge(arm, child, parent, bend_rest)
					if bend >= 20.0 and off > r["off"][0]:
						r["off"] = (off, child, t)
					if wrong > r["hyper"][0]:
						r["hyper"] = (wrong, child, t)
				if sub == 0.0:
					dg = bpy.context.evaluated_depsgraph_get()
					d = _through(dg, arm, body, arms_idx, proxy)
					if d > r["through"][0]:
						r["through"] = (d, fr)
					lb, lo = _lowest(dg, boots), _lowest(dg, body)
					if lb < r["boot"][0]:
						r["boot"] = (lb, fr)
					if lo < r["body"][0]:
						r["body"] = (lo, fr)
			last = _joints(arm)

			def gap(pose):
				k = max(pose, key=lambda j: (pose[j] - idle[j]).length)
				return (pose[k] - idle[k]).length * 100.0, k
			r["start"], r["end"] = gap(first), gap(last)
			r["frames"] = (f0, f1)
			report[act.name] = r
	finally:
		ad.action, slot, ad.use_nla, fr = saved
		if slot is not None:
			ad.action_slot = slot
		scene.frame_set(fr)
	return report


def flags(name, r):
	out = []
	if name not in LOOPS:
		if r["end"][0] > END_CM:
			out.append("end")
		if r["start"][0] > END_CM and name not in GETUPS:
			out.append("start")
	if r["speed"][0] > SPEED_RAD:
		out.append("speed")
	if r["pop"][0] > POP_RAD:
		out.append("pop")
	if r["off"][0] > OFF_AXIS_DEG:
		out.append("off-axis")
	if r["hyper"][0] > HYPER_DEG:
		out.append("wrong-way")
	if r["through"][0] > THROUGH_MM:
		out.append("through")
	if name not in GROUNDED and r["boot"][0] < -TURF_MM:
		out.append("turf")
	return out


if __name__ == "__main__":
	args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	only = None
	for a in args:
		if a.startswith("--only="):
			only = set(a[len("--only="):].split(","))
	rep = audit(only)
	print("\nMOTION %-18s %-15s %-15s %-26s %-26s %-24s %-22s %-10s %s" % (
		"clip", "start cm", "end cm", "speed rad/s", "pop", "off-axis deg", "wrong-way deg",
		"thru mm", "turf boot/body mm"))
	for name, r in rep.items():
		print("MOTION %-18s %5.1f %-9s %5.1f %-9s %5.1f %-11s@%.2f %5.1f %-11s@%.2f %5.1f %-10s@%.2f %5.1f %-10s@%.2f %5.1f@%-3d %6.0f/%6.0f  %s" % (
			name, r["start"][0], r["start"][1], r["end"][0], r["end"][1],
			r["speed"][0], r["speed"][1], r["speed"][2], r["pop"][0], r["pop"][1], r["pop"][2],
			r["off"][0], r["off"][1], r["off"][2], r["hyper"][0], r["hyper"][1], r["hyper"][2],
			r["through"][0], r["through"][1], r["boot"][0], r["body"][0],
			" ".join(flags(name, r)) or "ok"))
