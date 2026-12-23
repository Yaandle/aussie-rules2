"""Build 9, step 3: keep the arms out of the body in every exported clip.
Run after build_9thbuild_rig.py / build_9thbuild_mesh.py and before
export_build.py. See docs/BUILD9_MODEL.md ("Arm clearance").

    blender assets/blender/9thbuild.blend --background --python tools/blender/fix_9thbuild_arm_clearance.py [-- --only=run_fwd,idle] [--save] [--force]

Why: Build 9's clips are Build 8's (6thbuild's), replayed on a body with its
own proportions: shorter upper arms, the shoulder joints where the reference
has them, a guernsey that hangs straight over the hips. The clips' arm swing
was authored for 6thbuild's slimmer trunk, so on Build 9 the hands went
through the body: up to 15 cm into the back on a run's back-swing and into
the belly on the fore-swing, 4 cm into the hips standing still
(tools/blender/arm_clearance.py measures it).

What it does, per clip and frame, per arm: while any arm vertex is inside the
body (arm_clearance's test: the body's winding number), find the deepest one,
p, with the outward normal n of the body surface nearest it, and turn the
upper arm about the shoulder joint by the turn that carries p out along n by
its depth plus MARGIN for the least AXIS_COST: a fore-aft swing, a twist
about the upper arm, a lift out sideways, or the least turn of all (axis
r x n, r = p - shoulder); capped at STEP_CAP a turn, MAX_TURNS turns. Only
the upper arm turns, so the elbow keeps the clip's bend and the hand its
grip; a bent arm swings its hand out round the shoulder, the way a runner's
hand passes the hip, rather than the elbow sticking out. The corrections are
then smoothed over time (the largest within a frame either side, then a 1-2-1
blur; round the loop for a looping clip) so an arm doesn't flick (frames
holding the ball swing both arms as one: HOLD_GAP), the quarter frames
between the keys are checked and pushed too (a run's hand passed through the hip
between two clear frames), the frames
are checked again and any still inside get their own turns, and the upper
arms are keyed on every frame.

Only the upper arms' rotation keys change; every other bone, and every frame
the arm is already clear, is the clip as it was. Without --save nothing is
written: it reports what it would do. A clip it has keyed is marked and
skipped on the next run (--force pushes it again, on top).
"""

import math
import os
import sys

import bpy
from mathutils import Matrix, Quaternion, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import arm_clearance as ac  # noqa: E402

BODY = "B9_Body"
## How far past the surface the deepest point is carried (m): a little air,
## so a blend between two clear frames stays clear.
MARGIN = 0.012
STEP_CAP = math.radians(12.0)
MAX_TURNS = 14
## How much a degree of each kind of turn costs, the cheapest taken: swing
## (the shoulder's fore-aft swing, about the chest's left-right axis) and
## twist (about the upper arm's own length, which swings a bent forearm out
## or in with the elbow where it is) are what a runner's arm does; lift (out
## sideways, about the chest's front-back axis) and the least turn that does
## it are dearer, so the elbow only comes out from the side when the others
## would need far more. Swivel (about the line from the shoulder to the
## wrist: the elbow moves, the hand stays where the clip put it) is the
## cheapest: it takes an elbow off the hip and leaves the hands' work alone.
AXIS_COST = {"swing": 1.0, "twist": 1.0, "swivel": 0.8, "lift": 2.0, "least": 1.5}
## The locomotion clips carry their arms this much further out from the body
## (deg, about the chest's front-back axis) on every frame, before anything
## is pushed: without it a run's back-swing could only clear the hip by
## lifting the elbow to shoulder height. Every frame alike, so a blend
## between two of these clips keeps the same carriage. The idle takes less
## (BASE_LIFT_IDLE_DEG): the push alone holds its hands off the shorts, but in
## the game the breathing and stance layers then rested the upper arm 8 mm
## into the lat on a third of frames; the full 10 hung the arms wider than
## the reference stands. Not the action clips: a mark's or the carry's hands
## are where the ball is.
BASE_LIFT_DEG = 10.0
BASE_LIFT_IDLE_DEG = 4.0
BASE_LIFT_CLIPS = {"walk", "jog_fwd", "run_fwd", "run_back", "strafe_l", "strafe_r", "run_back_l",
	"run_back_r", "run_fwd_l", "run_fwd_r"}
## Frames whose palms are closer than this (m) are holding the ball (the
## carry, a mark, the kick's drop, a bounce): there both arms take one swing
## together, about the chest's left-right axis, so the hands stay as far
## apart as the clip had them and the ball stays in both. Turning each arm
## its own way parted the carry's hands from 0.17 m to 0.56 m.
HOLD_GAP = 0.26
## The most the two arms swing together on a frame (deg): past it the ball
## would be held up at the chest (the kick's drop went from the belt to
## shoulder height); what's left is cleared arm by arm.
MAX_PAIR_SWING = 30.0
## Where between two keys the arms are checked too (fractions of a frame).
BETWEEN = (0.25, 0.5, 0.75)
## Set on an action once its arms are keyed: a second run would add another
## BASE_LIFT_DEG, so it skips them unless --force (after build_9thbuild_rig.py
## has appended the clips afresh, there is no mark).
DONE_MARK = "arm_clearance"
## Clips the game plays (export_build.py's CLIP_RENAME keys).
CLIPS = ["idle", "walk", "jog_fwd", "run_fwd", "run_back", "strafe_l", "strafe_r", "run_back_l",
	"run_back_r", "run_fwd_l", "run_fwd_r", "tackle_grab", "tackle_held", "tackle_takedown", "tackled",
	"mark_safe", "mark_running", "mark_aggressive", "mark_safe_miss", "mark_running_miss", "kick",
	"handball", "bounce", "hit_out", "knocked_back", "smothered", "smother_dive", "tackle_sling", "carry",
	"getup_face_down", "getup_face_up", "getup_roll"]


class Body:
	"""The skinned body with the arm/body split of arm_clearance."""

	def __init__(self, ob):
		self.ob = ob
		self.arm = ob.find_armature()
		ac.set_action(self.arm, None)
		for pb in self.arm.pose.bones:
			pb.location = (0, 0, 0)
			pb.rotation_euler = (0, 0, 0)
			pb.rotation_quaternion = (1, 0, 0, 0)
		bpy.context.view_layer.update()
		rest = ac.evaluated_co(ob)
		shoulders = {s: self.arm.matrix_world @ self.arm.pose.bones["upperarm." + s].head for s in "lr"}
		arm_w, self.dom = ac.labels_from_groups(ob)
		ob.data.calc_loop_triangles()
		tris = [tuple(t.vertices) for t in ob.data.loop_triangles]
		test, self.body = ac.setup(rest, tris, arm_w, self.dom, shoulders)
		self.test = {s: [i for i in test if self.dom[i].endswith("." + s)] for s in "lr"}

	def deepest(self, side):
		"""(depth, point, outward normal) of the deepest arm vertex of this
		side inside the body, or None."""
		co = ac.evaluated_co(self.ob)
		bvh = ac.BVHTree.FromPolygons(co, self.body, all_triangles=True)
		near = []
		for i in self.test[side]:
			hit = bvh.find_nearest(co[i], ac.SEARCH)
			if hit[0] is not None and (co[i] - hit[0]).dot(hit[1]) < 0.0:
				near.append((i, hit))
		if not near:
			return None
		arr = ac.np.array([tuple(v) for v in co])
		wn = ac.winding(arr[[i for i, _ in near]], arr[ac.np.array(self.body)])
		best = None
		for (i, (loc, normal, _face, dist)), w in zip(near, wn):
			if abs(w) >= 0.5 and (best is None or dist > best[0]):
				best = (dist, co[i].copy(), normal.copy())
		return best


def frame_matrix(pb):
	"""The upper arm's pose matrix without its own basis: the frame its
	rotation keys are in (armature space)."""
	return pb.matrix @ pb.matrix_basis.inverted()


def turn_about_shoulder(body, side, axis, angle):
	pb = body.arm.pose.bones["upperarm." + side]
	shoulder = body.arm.matrix_world @ pb.head
	F = frame_matrix(pb)
	R = Matrix.Rotation(angle, 4, axis.normalized())
	world = Matrix.Translation(shoulder) @ R @ Matrix.Translation(-shoulder)
	pb.matrix_basis = F.inverted() @ world @ F @ pb.matrix_basis
	bpy.context.view_layer.update()


def base_lift(body, side, degrees):
	"""The upper arm out from the body by this much, whichever way about the
	chest's front-back axis takes the elbow further from the midline."""
	pb = body.arm.pose.bones["upperarm." + side]
	chest = body.arm.matrix_world @ body.arm.pose.bones["spine2"].matrix
	axis = chest.col[2].xyz
	lateral = chest.col[0].xyz.normalized()
	centre = chest.to_translation()
	shoulder = body.arm.matrix_world @ pb.head
	elbow = body.arm.matrix_world @ pb.tail
	moved = Matrix.Rotation(math.radians(degrees), 3, axis.normalized()) @ (elbow - shoulder) + shoulder
	sign = 1.0 if abs((moved - centre).dot(lateral)) > abs((elbow - centre).dot(lateral)) else -1.0
	turn_about_shoulder(body, side, axis, sign * math.radians(degrees))


def palm_gap(arm):
	pts = []
	for side in "lr":
		pb = arm.pose.bones["hand." + side]
		pts.append(arm.matrix_world @ ((pb.head + pb.tail) * 0.5))
	return (pts[0] - pts[1]).length


def push_out_pair(body, turns_left=MAX_TURNS):
	"""The arms cleared without parting the hands: an arm swivelled (its
	hand stays put), or both swung together fore or aft about the chest's
	left-right axis, whichever turns less. Returns the turns taken and the
	depth left."""
	swung = 0.0
	for k in range(turns_left):
		hits = [(h, side) for side in "lr" for h in (body.deepest(side),) if h is not None]
		if not hits:
			return k, 0.0
		(depth, p, n), side = max(hits, key=lambda x: x[0][0])
		chest = body.arm.matrix_world @ body.arm.pose.bones["spine2"].matrix
		shoulder = body.arm.matrix_world @ body.arm.pose.bones["upperarm." + side].head
		wrist = body.arm.matrix_world @ body.arm.pose.bones["lowerarm." + side].tail
		best = None
		for name, axis in (("swivel", wrist - shoulder), ("swing", chest.col[0].xyz)):
			if name == "swing" and swung >= math.radians(MAX_PAIR_SWING):
				continue
			axis = axis.normalized()
			lever = axis.cross(p - shoulder).dot(n)
			if abs(lever) < 1e-3:
				continue
			angle = (depth + MARGIN) / lever
			if best is None or abs(angle) * AXIS_COST[name] < best[0]:
				best = (abs(angle) * AXIS_COST[name], name, axis, angle)
		if best is None:
			# Neither clears it without parting the hands: arm by arm.
			t, left = push_out(body, side, turns_left - k)
			return k + t, left
		_cost, name, axis, angle = best
		angle = max(-STEP_CAP, min(STEP_CAP, angle))
		if name == "swing":
			angle = math.copysign(min(abs(angle), math.radians(MAX_PAIR_SWING) - swung), angle)
			swung += abs(angle)
		for s2 in ("lr" if name == "swing" else side):
			turn_about_shoulder(body, s2, axis, angle)
	left = [h[0] for side in "lr" for h in (body.deepest(side),) if h is not None]
	return turns_left, max(left) if left else 0.0


def push_out(body, side, turns_left=MAX_TURNS):
	"""Turn this side's upper arm until the arm is clear. Returns the turns
	taken and the depth left (0 when clear)."""
	pb = body.arm.pose.bones["upperarm." + side]
	for k in range(turns_left):
		hit = body.deepest(side)
		if hit is None:
			return k, 0.0
		depth, p, n = hit
		shoulder = body.arm.matrix_world @ pb.head
		r = p - shoulder
		chest = body.arm.matrix_world @ body.arm.pose.bones["spine2"].matrix
		best = None
		wrist = body.arm.matrix_world @ body.arm.pose.bones["lowerarm." + side].tail
		for name, axis in (("swing", chest.col[0].xyz), ("twist", (body.arm.matrix_world @ pb.matrix).col[1].xyz),
				("swivel", wrist - shoulder), ("lift", chest.col[2].xyz), ("least", r.cross(n))):
			if axis.length < 1e-6:
				continue
			axis = axis.normalized()
			lever = axis.cross(r).dot(n)
			if abs(lever) < 1e-3:
				continue
			angle = (depth + MARGIN) / lever
			cost = abs(angle) * AXIS_COST[name]
			if best is None or cost < best[0]:
				best = (cost, axis, angle)
		if best is None:
			return k, depth
		_cost, axis, angle = best
		angle = max(-STEP_CAP, min(STEP_CAP, angle))
		R = Matrix.Rotation(angle, 4, axis.normalized())
		F = frame_matrix(pb)
		world = Matrix.Translation(shoulder) @ R @ Matrix.Translation(-shoulder)
		pb.matrix_basis = F.inverted() @ world @ F @ pb.matrix_basis
		bpy.context.view_layer.update()
	hit = body.deepest(side)
	return turns_left, 0.0 if hit is None else hit[0]


def is_loop(act, arm):
	"""Whether the clip's first and last frames are one pose."""
	f0, f1 = int(act.frame_range[0]), int(act.frame_range[1])
	ac.set_action(arm, act)
	poses = []
	for f in (f0, f1):
		bpy.context.scene.frame_set(f)
		poses.append([pb.matrix_basis.copy() for pb in arm.pose.bones])
	return all(max(abs(a[i][j] - b[i][j]) for i in range(4) for j in range(4)) < 1e-3 for a, b in zip(*poses))


def smooth(corrections, loop):
	"""Per frame rotation vectors -> the largest within a frame either side,
	then a 1-2-1 blur, twice."""
	n = len(corrections)

	def at(k):
		if loop:
			# The last frame is the first again: wrap over n - 1 frames.
			return corrections[k % (n - 1)] if n > 1 else corrections[0]
		return corrections[min(max(k, 0), n - 1)]

	big = [max((at(k - 1), at(k), at(k + 1)), key=lambda v: v.length) for k in range(n)]
	out = big
	for _ in range(2):
		src = out

		def at2(k):
			if loop:
				return src[k % (n - 1)] if n > 1 else src[0]
			return src[min(max(k, 0), n - 1)]

		out = [(at2(k - 1) + 2.0 * at2(k) + at2(k + 1)) / 4.0 for k in range(n)]
	if loop and n > 1:
		out[-1] = out[0]
	return out


def rotvec(q):
	q = q.normalized()
	if q.w < 0.0:
		q = -q
	return q.axis * q.angle if q.angle > 1e-9 else Vector((0.0, 0.0, 0.0))


def fix_clip(body, act):
	arm = body.arm
	ac.set_action(arm, act)
	f0, f1 = int(act.frame_range[0]), int(act.frame_range[1])
	frames = list(range(f0, f1 + 1))
	loop = is_loop(act, arm)
	ac.set_action(arm, act)
	result = {"clip": act.name, "loop": loop}
	before = {"l": 0.0, "r": 0.0}
	# Pass 1: each frame on its own. The correction is kept as a rotation in
	# the upper arm's own key frame (left of its basis), so it can be blended.
	corr = {"l": [], "r": []}
	orig = {"l": [], "r": []}
	holding = []
	gap_before = []
	for f in frames:
		bpy.context.scene.frame_set(f)
		gap = palm_gap(arm)
		gap_before.append(gap)
		holding.append(gap < HOLD_GAP)
		q0 = {}
		for side in "lr":
			pb = arm.pose.bones["upperarm." + side]
			q0[side] = pb.matrix_basis.to_quaternion()
			orig[side].append(pb.matrix_basis.copy())
			hit = body.deepest(side)
			before[side] = max(before[side], hit[0] if hit else 0.0)
		if holding[-1]:
			push_out_pair(body)
		else:
			for side in "lr":
				if act.name in BASE_LIFT_CLIPS:
					base_lift(body, side, BASE_LIFT_DEG)
				elif act.name == "idle":
					base_lift(body, side, BASE_LIFT_IDLE_DEG)
				push_out(body, side)
		for side in "lr":
			pb = arm.pose.bones["upperarm." + side]
			corr[side].append(rotvec(pb.matrix_basis.to_quaternion() @ q0[side].inverted()))
	result["before_mm"] = 1000.0 * max(before.values())
	if result["before_mm"] == 0.0 and act.name not in BASE_LIFT_CLIPS and act.name != "idle":
		result["changed"] = False
		return result, None
	smoothed = {s: smooth(corr[s], loop) for s in "lr"}
	# Pass 2: the smoothed corrections, then turns for anything still in.
	keys = {"l": [], "r": []}
	after = 0.0
	extra_turns = 0
	gap_change = 0.0
	for k, f in enumerate(frames):
		bpy.context.scene.frame_set(f)
		for side in "lr":
			pb = arm.pose.bones["upperarm." + side]
			v = smoothed[side][k]
			Q = Quaternion(v.normalized(), v.length) if v.length > 1e-9 else Quaternion()
			M = orig[side][k]
			pb.matrix_basis = Matrix.Translation(M.to_translation()) @ (Q @ M.to_quaternion()).to_matrix().to_4x4()
		bpy.context.view_layer.update()
		if holding[k]:
			turns, left = push_out_pair(body)
			extra_turns += turns
			after = max(after, left)
		else:
			for side in "lr":
				turns, left = push_out(body, side)
				extra_turns += turns
				after = max(after, left)
		gap_change = max(gap_change, abs(palm_gap(arm) - gap_before[k]) if holding[k] else 0.0)
		for side in "lr":
			keys[side].append(arm.pose.bones["upperarm." + side].matrix_basis.to_quaternion())
	if loop:
		for side in "lr":
			keys[side][-1] = keys[side][0]
	# Pass 3: between the keys. A run's arm swings ~20 degrees a frame, so two
	# clear frames can have the hand pass through the hip between them (the
	# game plays every moment, slerping the keys). At each of BETWEEN, the
	# upper arms half way between their keys and the rest of the clip as it
	# plays there: anything inside is pushed out, and the push goes onto
	# both keys either side.
	between = 0.0
	for _round in range(3):
		worst = 0.0
		for k, sub in ((k, sub) for k in range(len(frames) - 1) for sub in BETWEEN):
			bpy.context.scene.frame_set(frames[k], subframe=sub)
			for side in "lr":
				q = keys[side][k].slerp(keys[side][k + 1], sub)
				pb = arm.pose.bones["upperarm." + side]
				M = pb.matrix_basis
				pb.matrix_basis = Matrix.Translation(M.to_translation()) @ q.to_matrix().to_4x4()
			bpy.context.view_layer.update()
			start = {side: arm.pose.bones["upperarm." + side].matrix_basis.to_quaternion() for side in "lr"}
			hits = [body.deepest(side) for side in "lr"]
			depth = max((h[0] for h in hits if h is not None), default=0.0)
			worst = max(worst, depth)
			if depth == 0.0:
				continue
			if holding[k] or holding[k + 1]:
				push_out_pair(body)
			else:
				for side in "lr":
					push_out(body, side)
			for side in "lr":
				extra = arm.pose.bones["upperarm." + side].matrix_basis.to_quaternion() @ start[side].inverted()
				for kk in (k, k + 1):
					keys[side][kk] = extra @ keys[side][kk]
			if loop and k == 0:
				for side in "lr":
					keys[side][-1] = keys[side][0]
			if loop and k + 1 == len(frames) - 1:
				for side in "lr":
					keys[side][0] = keys[side][-1]
		if _round == 0:
			between = worst
		if worst == 0.0:
			break
	result["between_mm"] = 1000.0 * between
	result["between_left_mm"] = 1000.0 * worst
	result.update(changed=True, after_mm=1000.0 * after, extra_turns=extra_turns,
		holding=sum(holding), gap_change_mm=1000.0 * gap_change,
		max_turn_deg=max(math.degrees(v.length) for s in "lr" for v in smoothed[s]))
	return result, (frames, keys)


def write_keys(arm, act, frames, keys):
	ac.set_action(arm, act)
	for side in "lr":
		pb = arm.pose.bones["upperarm." + side]
		prev = None
		for f, q in zip(frames, keys[side]):
			e = q.to_euler('XYZ', prev) if prev is not None else q.to_euler('XYZ')
			prev = e
			pb.rotation_euler = e
			pb.keyframe_insert("rotation_euler", frame=f)


def main(argv):
	only = set()
	save = False
	force = False
	for a in argv:
		if a.startswith("--only="):
			only = set(a.split("=", 1)[1].split(","))
		elif a == "--save":
			save = True
		elif a == "--force":
			force = True
	ob = bpy.data.objects[BODY]
	arm = ob.find_armature()
	ad = arm.animation_data
	kept = (ad.action, [tr.mute for tr in ad.nla_tracks])
	body = Body(ob)
	todo = [c for c in CLIPS if not only or c in only]
	results = []
	for name in todo:
		act = bpy.data.actions.get(name)
		if act is None:
			print("missing action", name)
			continue
		if act.get(DONE_MARK) and not force:
			print("ARMFIX %-18s already done (--force to push it again)" % name)
			continue
		res, data = fix_clip(body, act)
		if data is not None:
			write_keys(body.arm, act, *data)
			act[DONE_MARK] = 1
		results.append(res)
		print("ARMFIX %-18s loop %-5s before %6.1f mm  after %5.1f mm  between keys %5.1f -> %5.1f mm  turn %5.1f deg  extra turns %3d  holding %2d frames, hand gap moved %4.0f mm" % (
			res["clip"], res["loop"], res["before_mm"], res.get("after_mm", 0.0), res.get("between_mm", 0.0),
			res.get("between_left_mm", 0.0), res.get("max_turn_deg", 0.0),
			res.get("extra_turns", 0), res.get("holding", 0), res.get("gap_change_mm", 0.0)), flush=True)
	ac.set_action(arm, kept[0])
	for tr, mute in zip(ad.nla_tracks, kept[1]):
		tr.mute = mute
	if save:
		bpy.ops.wm.save_mainfile()
		print("saved", bpy.data.filepath)


if __name__ == "__main__":
	main(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
