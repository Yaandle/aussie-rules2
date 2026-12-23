"""Authors 6thbuild's action clips (marking first) as real Blender actions on
6thbuild.blend's own Armature, keyed on the rig's NATIVE bone names (pelvis,
spine2, upperarm.l, iktarget.l, ...), so export_6thbuild.py ships them in the
.glb exactly like idle / run_* / tackle_* — and PlayerAnimation's
_build_merged_library() stops falling back to the procedural clip for them.

WHY THIS EXISTS (and why generate_gait_clip.py's approach wasn't reused
as-is): HumanoidAnimations' poses are absolute local rotations written for
the procedural rig's identity rests. 6thbuild's rests are not identity (every
bone's +Y runs along the bone, Blender convention, and the legs/clavicles sit
~90-180 deg off identity), so a verbatim port overwrites the rest and the
pose falls apart — measured in Godot before this script existed: every
procedural mark clip put both feet ~1.9 m up, above the head. This script
keeps the procedural clips' TIMING and INTENT (same keys at the same
fractions of Tuning.ACTION_DURATION / ACTION_CONTACT) but poses the rig
rest-relative:

* Torso / head / clavicles: a rotation R written in armature axes, applied
  as basis = G^-1 R G (G = the bone's rest rotation in armature space). That
  makes R mean "rotate this segment by R in the character's own frame, as
  carried by its parent" — the convention the procedural poses were written
  in, without overwriting the rest.
* Arms: analytic two-bone IK to a wrist target in armature space, with an
  elbow pole direction — so "the hands meet the ball at contact" is a
  position you can read off the clip spec, not a guessed joint angle. Each
  bone is swung onto its solved direction by the shortest arc from where its
  parent left it, so twist stays continuous from the rest A-pose.
* Legs: the rig's own leg IK (lowerleg IK -> iktarget, pole ikpole; foot
  COPY_ROTATION from iktarget) — feet are placed by keying iktarget
  location/rotation, exactly as the hand-authored tackle_* clips do, and the
  exporter's baked sampling resolves the IK.

Armature space: +X = character's left, -Y = forward, +Z = up (Blender front
view). P(left, fwd, up) below builds points/directions in those terms.

Run headless (from the repo root, or anywhere — paths are absolute):
    blender "F:\\dev\\learning-&-development\\New Folder\\6thbuild.blend" \\
        --background --python tools/blender/author_6thbuild_clips.py -- [clip ...]
No clip names = every clip in CLIPS. Re-runnable: an existing action of the
same name (and its NLA stash track) is replaced, never duplicated. Saves the
.blend unless --no-save is passed. Back the .blend up first — it isn't
version-controlled.

Then export (export_6thbuild.py, whose CLIP_RENAME lists these names) and
reimport in Godot — see tools/blender/README.md.

TIMING: the scene runs at 24 fps and an exported clip is sampled on whole
frames, so each clip's last key sits on the whole frame nearest
Tuning.ACTION_DURATION * fps (e.g. MARK_SAFE 0.55 s -> 13 frames = 0.542 s).
Contact keys sit on their exact (fractional) time. ACTION_TIMING below is a
copy of scripts/tuning.gd's ACTION_DURATION / ACTION_CONTACT — keep the two
in sync; gameplay reads Tuning, never the clip length.
"""

import bpy, math, sys
from mathutils import Matrix, Quaternion, Vector

ARMATURE = "Armature"
BASE_ACTION = "idle"         # frame 1 of this is the neutral pose clips settle back to
## Build 7's file keeps the inherited idle under this name once
## author_7thbuild_idle.py has replaced "idle" with an arms-down one; every
## clip here was authored against the inherited pose, so it's the base
## wherever it exists (base_action()).
BASE_ACTION_KEPT = "idle_base"
RUN_ACTION = "run_fwd"       # leg/pelvis source for the in-stride clips
IDLE_ACTION = "idle"         # the standing idle the game blends clips back into

## The 2026-12-01 motion pass (BUILD8_ANIMATION_AUDIT, archived), on for the
## files named here and off for the rest, so Builds 6 and 7 re-author byte
## for byte as before (and tackle_sweep, which runs on Build 6, can't move)
## until each is re-authored, re-exported and checked on purpose:
## * REST keys (a clip's standing start or end) are the file's own idle
##   pose, the arms-down one the game blends into, not idle_base's A-pose:
##   from the A-pose the wrists swung ~42 cm in the 0.18 s blend back to
##   locomotion after every kick, handball and miss.
## * An arm a key doesn't place hangs as in that idle, not in the A-pose.
## * Every arm is solved on the ragdoll's elbow hinge (solve_arm's
##   `hinge`): without it the measured forearms bent up to ~90 degrees off
##   their hinge (a twisted or backwards elbow), handball's right one the
##   worst.
## * A REST end key less than REST_SETTLE_TIME after the key before it
##   goes only that share of the way: the misses and the hit-out had
##   0.07-0.11 s to bring the arms all the way down and snapped them at
##   31-48 rad/s; the 0.18 s blend-out does the rest.
UPGRADED_FILES = ("8thbuild",)
REST_SETTLE_TIME = 0.16      # s; unplaytested feel guess
UPGRADED = False             # set in main() from the open file's name
ARM_CHAIN = ("shoulder", "upperarm", "lowerarm", "hand")


class Rest(dict):
	"""A key that stands the clip on the idle (see UPGRADED_FILES). Where
	the pass is off it's the plain spec it was built from, so older files
	get exactly the key they always had."""


REST = Rest()

# Copied from scripts/tuning.gd (ACTION_DURATION, ACTION_CONTACT), seconds.
ACTION_TIMING = {
	"mark_safe": (0.55, 0.08),
	"mark_running": (0.40, 0.06),
	"mark_aggressive": (0.95, 0.40),
	"mark_safe_miss": (0.35, 0.10),
	"mark_running_miss": (0.30, 0.10),
	"kick": (0.78, 0.42),
	"handball": (0.45, 0.20),
	"bounce": (0.50, 0.22),
	"hit_out": (0.95, 0.40),
	"knocked_back": (1.3, 0.30),
	"smothered": (0.45, 0.12),
	"smother_dive": (0.55, 0.38),
	"tackle_sling": (1.0, 0.12),
	# Get-ups (2026-11-26): not Actions either; PlayerRagdoll plays them
	# from the lying pose after a ragdoll fall. Lengths are unplaytested
	# feel guesses (contact unused).
	"getup_face_down": (1.10, 0.0),
	"getup_face_up": (1.15, 0.0),
	# The roll-over get-up (2026-12-23), motion-pass files only: a player
	# knocked on their back rolls onto the front and gets up from there.
	# PlayerAnimation plays it from its first frame (GETUP_FROM_START).
	"getup_roll": (2.7, 0.0),
	# Not an Action: the held pose PlayerAnimation's carry layer lays over
	# the arms while a player has the ball. Any length works; it's static.
	"carry": (0.5, 0.0),
}

## The motion pass's get-ups (2026-12-23, "get up naturally, never clip up"):
## slower than the 6thbuild originals, and the face-up one rolls over onto
## the front before it gets up. Lengths in s; applied in main() where the
## motion pass is on, so Builds 6 and 7 keep their clips.
UPGRADED_TIMING = {"getup_face_down": 1.8}

FK_BONES = ["pelvis", "spine1", "spine2", "head", "shoulder.l", "shoulder.r",
	"upperarm.l", "upperarm.r", "lowerarm.l", "lowerarm.r", "hand.l", "hand.r",
	"upperleg.l", "upperleg.r", "lowerleg.l", "lowerleg.r", "foot.l", "foot.r"]
LEG_CONTROL_BONES = ["iktarget.l", "iktarget.r", "ikpole.l", "ikpole.r"]


# ── Semantic helpers (armature space) ──────────────────────────────────

def P(left=0.0, fwd=0.0, up=0.0):
	"""Point/direction from character terms: +left, +forward, +up."""
	return Vector((left, -fwd, up))


def rot(axis, deg):
	return Quaternion(Vector(axis).normalized(), math.radians(deg))


def lean(fwd=0.0, left=0.0, turn=0.0):
	"""Segment rotation in character terms, degrees. fwd tips an upright
	segment's top forward (a hunch / nod down); left bends it toward the
	character's left; turn yaws it to face left. Rx(+a) tips +Z toward -Y
	(forward), Ry(+a) tips +Z toward +X (left), Rz(+a) turns -Y toward +X."""
	return rot((0, 0, 1), turn) @ rot((1, 0, 0), fwd) @ rot((0, 1, 0), left)


def mirror_q(q):
	"""Mirror a rotation across the character's sagittal plane (x -> -x):
	axis (x, y, z) -> (x, -y, -z), same angle. Used to derive right-side
	rotations from left-side ones."""
	axis, angle = q.to_axis_angle()
	return Quaternion(Vector((axis.x, -axis.y, -axis.z)), angle)


def mirror_v(v):
	return Vector((-v.x, v.y, v.z))


def clav(lift=0.0, fwd=0.0):
	"""Left clavicle rotation: lift raises the shoulder tip, fwd rolls it
	forward (protraction). The left clavicle runs along +X, so a lift is a
	negative turn about +Y and a forward roll a negative turn about +Z;
	mirror_q() gives the right side."""
	return rot((0, 0, 1), -fwd) @ rot((0, 1, 0), -lift)


# ── Rig access ─────────────────────────────────────────────────────────

class Rig:
	def __init__(self, arm_obj):
		self.obj = arm_obj
		self.bones = arm_obj.data.bones
		self.rest = {b.name: b.matrix_local.copy() for b in self.bones}
		self.rest_rot = {n: m.to_quaternion() for n, m in self.rest.items()}
		self.parent = {b.name: (b.parent.name if b.parent else None) for b in self.bones}
		self.length = {b.name: b.length for b in self.bones}
		# Arm segment lengths are joint-to-joint (head to child head), which
		# is what the IK needs — bone.length is the same thing here since
		# every arm bone's tail sits on its child's head.
		self.order = []
		def walk(b):
			self.order.append(b.name)
			for c in b.children:
				walk(c)
		for b in self.bones:
			if b.parent is None:
				walk(b)

	def fk(self, basis):
		"""basis: bone -> (loc Vector, rot Quaternion). Returns bone -> 4x4
		armature-space pose matrix, same composition Blender itself uses
		(pose = parent_pose @ parent_rest^-1 @ rest @ basis)."""
		pose = {}
		for name in self.order:
			loc, q = basis.get(name, (Vector(), Quaternion()))
			b = Matrix.Translation(loc) @ q.to_matrix().to_4x4()
			p = self.parent[name]
			if p is None:
				pose[name] = self.rest[name] @ b
			else:
				pose[name] = pose[p] @ self.rest[p].inverted() @ self.rest[name] @ b
		return pose

	def zero_basis_rot(self, name, pose):
		"""Armature-space rotation `name` would have with an identity basis,
		given its parent's current pose."""
		p = self.parent[name]
		if p is None:
			return self.rest_rot[name]
		return pose[p].to_quaternion() @ self.rest_rot[p].inverted() @ self.rest_rot[name]

	def rel_basis(self, name, R):
		"""basis = G^-1 R G: R in armature axes, carried by the parent."""
		G = self.rest_rot[name]
		return G.inverted() @ R @ G


def _arc(a, b):
	"""Shortest-arc rotation taking unit vector a onto unit vector b."""
	a = a.normalized()
	b = b.normalized()
	d = max(-1.0, min(1.0, a.dot(b)))
	if d > 0.999999:
		return Quaternion()
	if d < -0.999999:
		perp = a.orthogonal().normalized()
		return Quaternion(perp, math.pi)
	axis = a.cross(b).normalized()
	return Quaternion(axis, math.acos(d))


## Hinge-fitted arms (solve_arm's `hinge`): the shoulder twist the roll
## may use (deg; PhysicsRagdoll's upper-arm twist stop is 60), how far the
## elbow may swivel off the authored pole (deg), and what a degree of swivel
## costs against a degree of hinge error. Swivel is what shows: allowed 75°,
## the run's back swing used up to 73° and lifted the elbow near level behind
## the body; at 20° it reads like the authored swing, and the worst forearm
## left at a tackle's hand-off is ~27° off the hinge (73° before any fit).
HINGE_ROLL_TWIST_MAX = 58.0
HINGE_SWIVEL_MAX = 20.0
HINGE_SWIVEL_COST = 0.15
## The motion pass (UPGRADED_FILES) only. When no swivel inside
## HINGE_SWIVEL_MAX bends the elbow forward (a pole authored on the wrong
## side: the kick's balance arm swung back with its elbow pointing forward,
## the handball's wound-back fist), the search widens to this, all the way
## round, and a backwards bend costs HINGE_BACKWARDS_WIDE instead of 30, so
## any forward bend wins: a backwards elbow is the one thing a real arm
## can't do. Such a pole is authored ~180 degrees off, so nothing short of
## a half turn finds the forward bend. And each degree the roll or swivel moves from the clip's previous
## key costs this: fitted one key at a time, the roll jumped up to ~60
## degrees between keys a few frames apart and spun the upper arm at
## 30-50 rad/s. Judgement calls, checked with audit_8thbuild_motion.py.
HINGE_SWIVEL_WIDE = 180.0
HINGE_BACKWARDS_WIDE = 100.0
HINGE_CONTINUITY_COST = 0.12
HINGE_FULL_BEND = 30.0


def _hinge_fit(rig, ua, la, hd, q0, S, u, v, a, h, T, prev=None, wide=False):
	"""The elbow swivel (about the shoulder-to-wrist line `u`, from the
	authored pole direction `v`) and upper-arm roll that put the forearm on
	the ragdoll elbow's hinge plane, bending forward. Returns (E, qd): the
	elbow and the upper arm's armature rotation.

	The hinge axis is fixed in the upper arm: the forearm's rest direction x
	forward (PhysicsRagdoll HINGE, flex = forward). It isn't square to the
	upper arm (the rest pose's carrying angle), so the forearm's plane
	doesn't hold the upper arm; the roll alone would need up to ~100° of
	shoulder twist on Build 7's run, past the joint's 60° stop. Searched,
	not solved: cheap at a few hundred poses a clip."""
	rest_dir = (rig.rest[hd].translation - rig.rest[la].translation).normalized()
	axis_local = rig.rest_rot[ua].inverted() @ rest_dir.cross(Vector((0, -1, 0)))
	rest_la = rig.rest_rot[ua].inverted() @ rest_dir
	y_zero = q0 @ Vector((0, 1, 0))

	def place(swivel):
		vv = Quaternion(u, math.radians(swivel)) @ v
		E = S + u * a + vv * h
		return E, _arc(y_zero, E - S) @ q0

	def cost(E, qd, swivel, roll):
		w = (E - S).normalized()
		d = (T - E).normalized()
		q = Quaternion(w, math.radians(roll)) @ qd
		hinge_axis = q @ axis_local
		off = abs(90.0 - math.degrees(hinge_axis.angle(d)))
		# Forward bend is a right-hand turn about the axis from the rest forearm.
		backwards = back_cost[0] if (q @ rest_la).cross(d).dot(hinge_axis) < -0.05 else 0.0
		c = off + backwards + max(0.0, abs(roll) - HINGE_ROLL_TWIST_MAX) \
			+ HINGE_SWIVEL_COST * abs(swivel)
		if prev is not None:
			# A near-straight arm has no bend plane to be off: its off-hinge
			# reading swings with any roll, and the fit spun the upper arm
			# (71 rad/s in tackled as the arm straightened). Count it in
			# proportion to the bend, full from HINGE_FULL_BEND.
			bend = math.degrees((q @ rest_la).angle(d))
			c -= off * (1.0 - min(1.0, bend / HINGE_FULL_BEND))
			c += HINGE_CONTINUITY_COST * (abs(swivel - prev[0]) + abs(roll - prev[1]))
		return c

	def search(limit):
		best = None
		for swivel in range(-int(limit), int(limit) + 1, 5):
			E, qd = place(swivel)
			for roll in range(-60, 61, 4):
				c = cost(E, qd, swivel, roll)
				if best is None or c < best[0]:
					best = (c, swivel, roll)
		return best

	back_cost = [30.0]
	best = search(HINGE_SWIVEL_MAX)
	if wide and best[0] >= 30.0:
		# Backwards inside the usual swivel: look all the way round, with
		# backwards priced out.
		back_cost[0] = HINGE_BACKWARDS_WIDE
		best = search(HINGE_SWIVEL_WIDE)
	_, sw0, ro0 = best
	for i in range(-5, 6):
		swivel = sw0 + i * 0.5
		E, qd = place(swivel)
		for k in range(-8, 9):
			roll = ro0 + k * 0.5
			c = cost(E, qd, swivel, roll)
			if c < best[0]:
				best = (c, swivel, roll)
	_, swivel, roll = best
	E, qd = place(swivel)
	return E, Quaternion((E - S).normalized(), math.radians(roll)) @ qd, (swivel, roll)


def solve_arm(rig, basis, side, target, pole, hinge=False, fit_state=None):
	"""Two-bone IK for one arm: writes upperarm/lowerarm basis so the wrist
	(hand bone head) lands on `target` (clamped to reach) with the elbow bent
	toward `pole` (a direction from the shoulder). Returns the reached wrist
	position.

	`hinge` swivels the elbow about the shoulder-to-wrist line and rolls the
	upper arm so the elbow bends about the ragdoll's elbow hinge
	(_hinge_fit). Without it the upper arm takes the shortest turn and keeps
	whatever roll that leaves, so the elbow can bend about any axis: Build
	7's first gaits put the forearm 50-84° off the hinge, and a tackle's
	hand-off snapped it onto the hinge in one physics tick (forearms at ~43
	rad/s). The wrist lands in the same place either way; the elbow may sit
	off the authored pole. Off by default so Build 6's clips re-author
	exactly as before."""
	ua, la, hd = "upperarm." + side, "lowerarm." + side, "hand." + side
	pose = rig.fk(basis)
	S = pose[ua].translation
	L1 = (rig.rest[la].translation - rig.rest[ua].translation).length
	L2 = (rig.rest[hd].translation - rig.rest[la].translation).length
	to_t = target - S
	d = max(abs(L1 - L2) + 0.02, min(L1 + L2 - 0.004, to_t.length))
	u = to_t.normalized()
	v = pole - u * pole.dot(u)
	if v.length < 1e-4:
		v = u.orthogonal()
	v.normalize()
	a = (L1 * L1 - L2 * L2 + d * d) / (2.0 * d)
	h = math.sqrt(max(L1 * L1 - a * a, 0.0))
	E = S + u * a + v * h
	T = S + u * d

	q0 = rig.zero_basis_rot(ua, pose)
	if hinge:
		# fit_state: the motion pass's per-clip memory of each arm's last
		# fit (HINGE_CONTINUITY_COST); None keeps the older behaviour.
		prev = fit_state.get(side) if fit_state is not None else None
		E, qd, fit = _hinge_fit(rig, ua, la, hd, q0, S, u, v, a, h, T, prev, fit_state is not None)
		if fit_state is not None:
			fit_state[side] = fit
	else:
		y0 = q0 @ Vector((0, 1, 0))
		qd = _arc(y0, E - S) @ q0
	basis[ua] = (Vector(), q0.inverted() @ qd)

	pose = rig.fk(basis)
	q0 = rig.zero_basis_rot(la, pose)
	y0 = q0 @ Vector((0, 1, 0))
	qd = _arc(y0, T - E) @ q0
	basis[la] = (Vector(), q0.inverted() @ qd)
	return T


# ── Base pose ──────────────────────────────────────────────────────────

def _action_fcurves(action):
	out = {}
	for layer in action.layers:
		for strip in layer.strips:
			for cb in strip.channelbags:
				for fc in cb.fcurves:
					out[(fc.data_path, fc.array_index)] = fc
	return out


def sample_action(rig, action, frame):
	"""bone -> {"loc": Vector, "rot": Quaternion} for every bone the action
	keys, evaluated at `frame` (euler channels converted with the bone's own
	rotation mode)."""
	fcs = _action_fcurves(action)
	out = {}
	for name in rig.order:
		pb = rig.obj.pose.bones[name]
		def ch(prop, n, default):
			vals = []
			found = False
			for i in range(n):
				fc = fcs.get(('pose.bones["%s"].%s' % (name, prop), i))
				if fc is not None:
					found = True
					vals.append(fc.evaluate(frame))
				else:
					vals.append(default[i])
			return vals, found
		loc, _ = ch("location", 3, (0.0, 0.0, 0.0))
		if pb.rotation_mode == 'QUATERNION':
			q, _ = ch("rotation_quaternion", 4, (1.0, 0.0, 0.0, 0.0))
			q = Quaternion(q).normalized()
		else:
			from mathutils import Euler
			e, _ = ch("rotation_euler", 3, (0.0, 0.0, 0.0))
			q = Euler(e, pb.rotation_mode).to_quaternion()
		out[name] = {"loc": Vector(loc), "rot": q}
	return out


# ── Pose building ──────────────────────────────────────────────────────

class Clip:
	"""One authored clip: a list of (time_s, pose_spec) keys plus an optional
	leg/pelvis source action (in-stride clips keep the run cycle's legs).

	pose_spec keys (all optional; anything left out uses the base pose):
	  "pelvis": {"pos": P offset of the hips, "rot": lean(...)}
	  "spine1", "spine2", "head": lean(...) rotations, parent-carried
	  "clav_l", "clav_r": clav(...)  ("clav" = both, right side mirrored)
	  "hand_l", "hand_r": wrist target point (armature space, P(...))
	  "elbow_l", "elbow_r": elbow pole direction (default out-down-back)
	  "hands_in": "chest" -> hand targets are offsets from that arm's
	              shoulder joint, and poles directions, both in the chest's
	              own carried frame — for falls/dives, where a target fixed
	              in armature space would leave the arms behind the torso
	  "wrist_l", "wrist_r": lean(...) on the hand bone
	  "foot_l", "foot_r": {"pos": P offset from the rest ankle, "pitch": deg
	                       toe-down (negative = toe up), "turn": deg}
	  "leg_l", "leg_r": {"thigh": deg forward of straight down, "knee": deg
	                     of bend, "plantar": deg the foot points past square
	                     to the shin, "across": m toward the other leg} -
	                     the leg posed by joint angles off wherever the
	                     pelvis put the hip (solve_leg). It sets that leg's
	                     ikpole too, so don't also give "foot_"/"knee_".
	  "knee_l", "knee_r": P offset of that leg's ikpole from its rest spot
	                      (1.04 m in front of the knee, at knee height). The
	                      leg IK bends the knee toward the pole, so a foot
	                      raised past it flips the knee down and back. Any
	                      clip that lifts a foot above knee height out in
	                      front (the kick's follow-through) has to carry the
	                      pole up with it.
	"""

	def __init__(self, name, keys, legs_from=None, legs_offset=0.0):
		self.name = name
		self.keys = keys
		self.legs_from = legs_from
		self.legs_offset = legs_offset


DEFAULT_ELBOW_L = P(0.6, -0.4, -1.0)


# The foot bone's rest direction below horizontal (deg), measured in main():
# an iktarget pitch of p puts the foot p + this below horizontal (the foot
# copies iktarget's rotation, so it's absolute, not relative to the shin).
FOOT_REST_BELOW = 10.0


def solve_leg(rig, basis, side, leg):
	"""Poses one leg by joint angles: keys that leg's iktarget (ankle) and
	ikpole (knee direction) so the rig's own leg IK lands on them. A kick
	read wrong when its feet were placed as points: the contact point sat
	0.5 m ahead of the hip, which a near-straight leg can't reach, so the
	IK folded the knee 80 deg and lifted it, and the follow-through point
	folded it 114 deg with the thigh past horizontal (measured in Godot).
	Returns the ankle position."""
	pose = rig.fk(basis)
	H = pose["upperleg." + side].translation
	L1 = (rig.rest["lowerleg." + side].translation - rig.rest["upperleg." + side].translation).length
	L2 = (rig.rest["foot." + side].translation - rig.rest["lowerleg." + side].translation).length
	a = math.radians(leg["thigh"])
	s = math.radians(leg["thigh"] - leg["knee"])
	K = H + P(0, math.sin(a), -math.cos(a)) * L1
	across = leg.get("across", 0.0) * (1.0 if side == "r" else -1.0)
	A = K + P(0, math.sin(s), -math.cos(s)) * L2 + P(across, 0, 0)
	# The knee points away from the hip-ankle line, in the leg's own plane;
	# the pole goes out that way so the IK bends it there, never back.
	line = (A - H).normalized()
	out = (K - H) - line * (K - H).dot(line)
	if out.length < 0.02:
		out = line.cross(P(1, 0, 0))
	pole = K + out.normalized() * 0.8
	target, pole_name = "iktarget." + side, "ikpole." + side
	shin_deg = leg["thigh"] - leg["knee"]
	foot_below = leg.get("plantar", 0.0) - shin_deg
	pitch = (foot_below - FOOT_REST_BELOW) * FOOT_PITCH_SIGN
	basis[target] = (rig.rest_rot[target].inverted() @ (A - rig.rest[target].translation),
		rot((1, 0, 0), pitch))
	basis[pole_name] = (rig.rest_rot[pole_name].inverted() @ (pole - rig.rest[pole_name].translation),
		basis[pole_name][1])
	return A


def build_basis(rig, base, spec, idle=None, fit_state=None):
	basis = {}
	for name in FK_BONES + LEG_CONTROL_BONES:
		b = base.get(name)
		basis[name] = (b["loc"].copy(), b["rot"].copy()) if b else (Vector(), Quaternion())
	if idle is not None:
		# An arm the key leaves alone hangs as the idle has it (UPGRADED_FILES).
		for side in ("l", "r"):
			if ("hand_" + side) in spec:
				continue
			for part in ARM_CHAIN:
				if part == "shoulder" and ("clav" in spec or ("clav_" + side) in spec):
					continue
				b = idle[part + "." + side]
				basis[part + "." + side] = (b["loc"].copy(), b["rot"].copy())

	pel = spec.get("pelvis")
	if pel is not None:
		G = rig.rest_rot["pelvis"]
		base_loc = base["pelvis"]["loc"]
		offset = pel.get("pos", Vector())
		# Offset is in armature axes; basis location is in the pelvis's own
		# rest frame (pose head = rest head + G @ loc).
		loc = base_loc + G.inverted() @ offset
		basis["pelvis"] = (loc, rig.rel_basis("pelvis", pel.get("rot", Quaternion())))
	for name in ("spine1", "spine2", "head"):
		if name in spec:
			basis[name] = (Vector(), rig.rel_basis(name, spec[name]))
	clav_l = spec.get("clav_l", spec.get("clav"))
	clav_r = spec.get("clav_r", mirror_q(spec["clav"]) if "clav" in spec else None)
	if clav_l is not None:
		basis["shoulder.l"] = (Vector(), base["shoulder.l"]["rot"] @ rig.rel_basis("shoulder.l", clav_l))
	if clav_r is not None:
		basis["shoulder.r"] = (Vector(), base["shoulder.r"]["rot"] @ rig.rel_basis("shoulder.r", clav_r))

	reached = {}
	chest_frame = spec.get("hands_in") == "chest"
	for side in ("l", "r"):
		tgt = spec.get("hand_" + side)
		if tgt is None:
			continue
		pole = spec.get("elbow_" + side, DEFAULT_ELBOW_L if side == "l" else mirror_v(DEFAULT_ELBOW_L))
		if chest_frame:
			pose = rig.fk(basis)
			delta = pose["spine2"].to_quaternion() @ rig.rest_rot["spine2"].inverted()
			tgt = pose["upperarm." + side].translation + delta @ tgt
			pole = delta @ pole
		reached[side] = solve_arm(rig, basis, side, tgt, pole, spec.get("elbow_hinge", UPGRADED),
			fit_state if UPGRADED else None)
		w = spec.get("wrist_" + side)
		if w is not None:
			basis["hand." + side] = (Vector(), rig.rel_basis("hand." + side, w))

	for side in ("l", "r"):
		f = spec.get("foot_" + side)
		if f is None:
			continue
		loc = f.get("pos", Vector())
		q = rot((1, 0, 0), f.get("pitch", 0.0) * FOOT_PITCH_SIGN) @ rot((0, 0, 1), f.get("turn", 0.0))
		basis["iktarget." + side] = (loc.copy(), q)
	for side in ("l", "r"):
		k = spec.get("knee_" + side)
		if k is None:
			continue
		# Unlike iktarget's, the pole's rest frame isn't the armature's
		# (its +Y runs forward), so the armature-axis offset is taken into
		# it the same way the pelvis offset is.
		name = "ikpole." + side
		loc, q = basis[name]
		basis[name] = (loc + rig.rest_rot[name].inverted() @ k, q)
	for side in ("l", "r"):
		leg = spec.get("leg_" + side)
		if leg is not None:
			reached["ankle_" + side] = solve_leg(rig, basis, side, leg)
	return basis, reached


# iktarget rotation -> foot: the foot COPY_ROTATIONs iktarget in local space
# with X/Y inverted, which makes the sign of "toe down" non-obvious — so it
# is measured in calibrate_foot_pitch() at startup (on this rig: +1, a
# positive iktarget turn about X drops the toe) rather than assumed here.
FOOT_PITCH_SIGN = 1.0


def calibrate_foot_pitch(rig_obj):
	global FOOT_PITCH_SIGN
	pt = rig_obj.pose.bones["iktarget.l"]
	foot = rig_obj.pose.bones["foot.l"]
	saved_mode, saved_q = pt.rotation_mode, pt.rotation_quaternion.copy()
	pt.rotation_mode = 'QUATERNION'
	pt.rotation_quaternion = rot((1, 0, 0), 20.0)
	bpy.context.view_layer.update()
	toe_drop = foot.head.z - foot.tail.z
	pt.rotation_quaternion = rot((1, 0, 0), -20.0)
	bpy.context.view_layer.update()
	toe_drop_neg = foot.head.z - foot.tail.z
	pt.rotation_quaternion = saved_q
	pt.rotation_mode = saved_mode
	bpy.context.view_layer.update()
	FOOT_PITCH_SIGN = 1.0 if toe_drop > toe_drop_neg else -1.0
	print("author_6thbuild_clips: foot pitch sign", FOOT_PITCH_SIGN,
		"(toe drop +20deg: %.3f, -20deg: %.3f)" % (toe_drop, toe_drop_neg))


# ── Keying ─────────────────────────────────────────────────────────────

class Keyer:
	def __init__(self, rig, action, fps):
		self.rig = rig
		self.fps = fps
		self.action = action
		slot = None
		for s in action.slots:
			if s.target_id_type == 'OBJECT':
				slot = s
				break
		if slot is None:
			slot = action.slots.new(id_type='OBJECT', name="OBArmature")
		self.slot = slot
		layer = action.layers.new("Layer")
		strip = layer.strips.new(type='KEYFRAME')
		self.cb = strip.channelbag(slot, ensure=True)
		self.prev_euler = {}
		self.prev_quat = {}

	def _fc(self, path, index, group):
		for fc in self.cb.fcurves:
			if fc.data_path == path and fc.array_index == index:
				return fc
		fc = self.cb.fcurves.new(data_path=path, index=index)
		return fc

	def key(self, frame, name, loc=None, q=None):
		pb = self.rig.obj.pose.bones[name]
		if loc is not None:
			for i in range(3):
				self._fc('pose.bones["%s"].location' % name, i, name) \
					.keyframe_points.insert(frame, loc[i], options={'FAST'})
		if q is not None:
			if pb.rotation_mode == 'QUATERNION':
				prev = self.prev_quat.get(name)
				if prev is not None and prev.dot(q) < 0.0:
					q = -q
				self.prev_quat[name] = q.copy()
				for i in range(4):
					self._fc('pose.bones["%s"].rotation_quaternion' % name, i, name) \
						.keyframe_points.insert(frame, q[i], options={'FAST'})
			else:
				prev = self.prev_euler.get(name)
				e = q.to_euler(pb.rotation_mode, prev) if prev is not None else q.to_euler(pb.rotation_mode)
				self.prev_euler[name] = e.copy()
				for i in range(3):
					self._fc('pose.bones["%s"].rotation_euler' % name, i, name) \
						.keyframe_points.insert(frame, e[i], options={'FAST'})

	def finish(self):
		for fc in self.cb.fcurves:
			for kp in fc.keyframe_points:
				kp.interpolation = 'BEZIER'
				kp.handle_left_type = 'AUTO_CLAMPED'
				kp.handle_right_type = 'AUTO_CLAMPED'
			fc.update()


def author_clip(rig, clip, base, fps, idle=None):
	length, contact = ACTION_TIMING[clip.name]
	end_frame = 1 + round(length * fps)
	arm_obj = rig.obj

	old = bpy.data.actions.get(clip.name)
	if old is not None:
		for track in list(arm_obj.animation_data.nla_tracks):
			if any(s.action is old for s in track.strips):
				arm_obj.animation_data.nla_tracks.remove(track)
		bpy.data.actions.remove(old)
	action = bpy.data.actions.new(clip.name)
	action.use_fake_user = True
	keyer = Keyer(rig, action, fps)

	legs_src = bpy.data.actions.get(clip.legs_from) if clip.legs_from else None
	leg_bones = {"pelvis", "iktarget.l", "iktarget.r", "ikpole.l", "ikpole.r"}
	cycle_frames = (legs_src.frame_range[1] - legs_src.frame_range[0]) if legs_src else 0.0

	def legs_sample(t):
		f = (t + clip.legs_offset) * fps
		if cycle_frames > 0:
			f = math.fmod(f, cycle_frames)
		return sample_action(rig, legs_src, legs_src.frame_range[0] + f)

	report = []
	fit_state = {}
	prev = None          # (t, basis) of the key before
	for t, spec in clip.keys:
		t = min(t, length)
		frame = 1 + (end_frame - 1 if t >= length - 1e-6 else t * fps)
		key_base = base
		rest = idle is not None and isinstance(spec, Rest)
		if rest:
			# A clip in stride hands back to the run, so it ends on the run's
			# own pose at that instant, arms and all; a standing one on the idle.
			key_base = legs_sample(t) if legs_src is not None else idle
			spec = {}
		if legs_src is not None:
			key_base = dict(key_base)
			key_base.update({n: v for n, v in legs_sample(t).items() if n in leg_bones})
		basis, reached = build_basis(rig, key_base, spec, idle, fit_state)
		if rest and prev is not None and t - prev[0] < REST_SETTLE_TIME:
			# Too little time left to get all the way there: go part way and
			# let the state machine's blend-out finish it.
			w = (t - prev[0]) / REST_SETTLE_TIME
			basis = {n: (prev[1][n][0].lerp(loc, w), prev[1][n][1].slerp(q, w))
				for n, (loc, q) in basis.items()}
		prev = (t, basis)
		for name in FK_BONES + LEG_CONTROL_BONES:
			if legs_src is not None and name in leg_bones:
				continue
			loc, q = basis[name]
			keyer.key(frame, name, loc=loc if name == "pelvis" or name.startswith("ik") else None, q=q)
		report.append((round(t, 3), {s: tuple(round(x, 2) for x in p) for s, p in reached.items()}))

	if legs_src is not None:
		# Dense leg/pelvis keys straight off the run cycle, so the stride
		# never breaks under the catch.
		for i in range(end_frame):
			t = min(i / fps, length)
			s = legs_sample(t)
			for name in leg_bones:
				keyer.key(1 + i, name, loc=s[name]["loc"], q=s[name]["rot"])

	keyer.finish()
	track = arm_obj.animation_data.nla_tracks.new()
	track.name = clip.name
	track.strips.new(clip.name, 1, action)
	track.mute = True
	print("author_6thbuild_clips: %-18s %d frames (%.3fs, Tuning %.2fs), contact key %.3fs; wrist reach %s" %
		(clip.name, end_frame - 1, (end_frame - 1) / fps, length, contact, report))
	return action


# ── Clip specs ─────────────────────────────────────────────────────────
# Madden's catch types mapped to AFL:
#   Safe       = possession / chest mark: square up, gather into the chest.
#   Running    = catch in stride: hands mark on the lead, legs keep running.
#   Aggressive = high-point / pack mark: leap, lead knee up, take it overhead.
#
# Reference heights on 6thbuild (armature space, standing): ankle 0.08,
# hips 1.14, shoulder joint 1.735, head base 1.79, head top ~2.10. Arm
# reach shoulder->wrist 0.65 m. Godot's CarryPoint (where a held ball
# rides) is P(-0.14, 0.10, 1.05) in these terms — the right hip.
#
# RAGDOLL HAND-OFF CANDIDATES (MECHANICS_AUDIT §B4 stage 2, not built):
# the poses marked "hand-off" below are balanced, both-arms-committed poses
# a future animation->ragdoll switch can take over from cleanly on a hard
# contested hit — mark_safe's contact brace, mark_aggressive's contact
# (peak) and pre-landing keys.

# The ball carried in both hands in front of the belly (playtest: "it
# should be in players hands with the arms closer to body holding the
# ball", not floating at the hip with the arms out in the rest A-pose).
# Wrists either side of the ball, elbows tucked down by the ribs. The ball
# is centred about P(0, 0.30, 1.25): PlayerAnimation puts it midway between
# the palms. Every clip that starts or ends holding the ball uses these
# arms, so the carry layer blends in and out of it without a flick.
CARRY_ARMS = {
	"hand_l": P(0.128, 0.24, 1.21), "hand_r": P(-0.128, 0.24, 1.21),
	"elbow_l": P(0.30, -0.50, -1.0), "elbow_r": P(-0.30, -0.50, -1.0),
}


def carry(**spec):
	"""CARRY_ARMS plus whatever else the key sets."""
	out = dict(CARRY_ARMS)
	out.update(spec)
	return out


def clip_carry():
	length, _contact = ACTION_TIMING["carry"]
	return Clip("carry", [(0.0, carry()), (length, carry())])


def _safe_receive():
	return {
		"pelvis": {"pos": P(0, 0, -0.04)},
		"spine1": lean(fwd=4), "spine2": lean(fwd=3), "head": lean(fwd=4),
		"clav": clav(lift=4, fwd=6),
		"hand_l": P(0.16, 0.44, 1.50), "hand_r": P(-0.16, 0.44, 1.50),
		"elbow_l": P(0.7, -0.3, -1.0), "elbow_r": P(-0.7, -0.3, -1.0),
		"foot_l": {"pos": P(0, 0.06, 0)}, "foot_r": {"pos": P(0, -0.04, 0)},
	}


def clip_mark_safe():
	length, contact = ACTION_TIMING["mark_safe"]
	return Clip("mark_safe", [
		# t=0: the catch has already resolved (PlayerController._complete_mark
		# gathers before _begin), so the clip opens with hands out in front,
		# ball arriving.
		(0.0, _safe_receive()),
		# contact — hand-off: hands close on the ball against the chest,
		# elbows tucked under it, knees give, torso hunches over it.
		(contact, {
			"pelvis": {"pos": P(0, 0, -0.07)},
			"spine1": lean(fwd=8), "spine2": lean(fwd=6), "head": lean(fwd=10),
			"clav": clav(lift=2, fwd=10),
			"hand_l": P(0.15, 0.27, 1.42), "hand_r": P(-0.15, 0.27, 1.42),
			"elbow_l": P(0.35, -0.1, -1.0), "elbow_r": P(-0.35, -0.1, -1.0),
			"foot_l": {"pos": P(0, 0.06, 0)}, "foot_r": {"pos": P(0, -0.04, 0)},
		}),
		# secure: ball hugged in, settling.
		(contact + (length - contact) * 0.35, {
			"pelvis": {"pos": P(0, 0, -0.05)},
			"spine1": lean(fwd=6), "spine2": lean(fwd=4), "head": lean(fwd=8),
			"clav": clav(fwd=8),
			"hand_l": P(0.15, 0.24, 1.32), "hand_r": P(-0.13, 0.25, 1.30),
			"elbow_l": P(0.4, -0.1, -1.0), "elbow_r": P(-0.4, -0.1, -1.0),
			"foot_l": {"pos": P(0, 0.06, 0)}, "foot_r": {"pos": P(0, -0.04, 0)},
		}),
		# into the carry: both hands bring it down in front of the belly.
		(contact + (length - contact) * 0.72, carry(**{
			"pelvis": {"pos": P(0, 0, -0.02)},
			"spine1": lean(fwd=3), "spine2": lean(fwd=2), "head": lean(fwd=3),
			"foot_l": {"pos": P(0, 0.03, 0)}, "foot_r": {"pos": P(0, -0.02, 0)},
		})),
		(length, carry()),
	])


def clip_mark_safe_miss():
	length, contact = ACTION_TIMING["mark_safe_miss"]
	return Clip("mark_safe_miss", [
		# Same setup as the catch (_safe_receive), so the commitment reads
		# identically right up to contact.
		(0.0, _safe_receive()),
		# contact: it goes through — arms carried on past, hands apart and
		# open, head chasing the ball down.
		(contact, {
			"pelvis": {"pos": P(0, 0.02, -0.08)},
			"spine1": lean(fwd=10), "spine2": lean(fwd=8), "head": lean(fwd=22),
			"clav": clav(lift=0, fwd=12),
			"hand_l": P(0.24, 0.52, 1.26), "hand_r": P(-0.24, 0.52, 1.26),
			"elbow_l": P(0.8, -0.2, -1.0), "elbow_r": P(-0.8, -0.2, -1.0),
			"foot_l": {"pos": P(0, 0.08, 0)}, "foot_r": {"pos": P(0, -0.04, 0)},
		}),
		# deflate: arms drop, shoulders slump, still looking at the ball.
		(contact + (length - contact) * 0.55, {
			"pelvis": {"pos": P(0, 0.01, -0.06)},
			"spine1": lean(fwd=12), "spine2": lean(fwd=8), "head": lean(fwd=26),
			"clav": clav(lift=-4, fwd=6),
			"hand_l": P(0.30, 0.26, 1.04), "hand_r": P(-0.30, 0.26, 1.04),
			"elbow_l": P(1.0, 0.2, -0.5), "elbow_r": P(-1.0, 0.2, -0.5),
			"foot_l": {"pos": P(0, 0.06, 0)}, "foot_r": {"pos": P(0, -0.03, 0)},
		}),
		(length, REST),
	])


def _running_receive():
	return {
		"spine1": lean(fwd=7), "spine2": lean(fwd=4), "head": lean(fwd=2),
		"clav": clav(lift=6, fwd=8),
		"hand_l": P(0.17, 0.58, 1.56), "hand_r": P(-0.17, 0.58, 1.56),
		"elbow_l": P(0.7, -0.4, -1.0), "elbow_r": P(-0.7, -0.4, -1.0),
	}


def clip_mark_running():
	length, contact = ACTION_TIMING["mark_running"]
	return Clip("mark_running", [
		# Hands out on the lead, arms long, the run never breaks (legs come
		# from run_fwd below).
		(0.0, _running_receive()),
		# contact: hands close on it well out in front.
		(contact, {
			"spine1": lean(fwd=8), "spine2": lean(fwd=4), "head": lean(fwd=4),
			"clav": clav(lift=5, fwd=10),
			"hand_l": P(0.14, 0.54, 1.50), "hand_r": P(-0.14, 0.54, 1.50),
			"elbow_l": P(0.7, -0.4, -1.0), "elbow_r": P(-0.7, -0.4, -1.0),
		}),
		# pull it into the body without slowing.
		(contact + (length - contact) * 0.40, {
			"spine1": lean(fwd=8), "spine2": lean(fwd=3), "head": lean(fwd=4),
			"clav": clav(fwd=6),
			"hand_l": P(0.15, 0.32, 1.40), "hand_r": P(-0.13, 0.32, 1.40),
			"elbow_l": P(0.5, 0.0, -1.0), "elbow_r": P(-0.5, 0.0, -1.0),
		}),
		# into the two-hand carry, still running.
		(contact + (length - contact) * 0.75, carry(**{
			"spine1": lean(fwd=7), "spine2": lean(fwd=2), "head": lean(fwd=2),
		})),
		(length, carry()),
	], legs_from=RUN_ACTION)


def clip_mark_running_miss():
	length, contact = ACTION_TIMING["mark_running_miss"]
	return Clip("mark_running_miss", [
		(0.0, _running_receive()),
		# contact: grasping past it — arms fully out, hands apart.
		(contact, {
			"spine1": lean(fwd=12), "spine2": lean(fwd=6), "head": lean(fwd=14),
			"clav": clav(lift=2, fwd=12),
			"hand_l": P(0.20, 0.64, 1.38), "hand_r": P(-0.20, 0.64, 1.36),
			"elbow_l": P(0.8, -0.3, -1.0), "elbow_r": P(-0.8, -0.3, -1.0),
		}),
		# arms come back to the run.
		(contact + (length - contact) * 0.55, {
			"spine1": lean(fwd=9), "spine2": lean(fwd=3), "head": lean(fwd=10),
			"hand_l": P(0.30, 0.24, 1.24), "hand_r": P(-0.30, 0.24, 1.24),
			"elbow_l": P(1.0, 0.4, -0.6), "elbow_r": P(-1.0, 0.4, -0.6),
		}),
		(length, REST),
	], legs_from=RUN_ACTION)


def clip_mark_aggressive():
	length, contact = ACTION_TIMING["mark_aggressive"]
	# The real jump is CharacterBody3D physics launched on the press
	# (Tuning.MARK_AGGRESSIVE_JUMP_SPEED 4.0 m/s -> apex at ~0.41 s, back
	# down at ~0.82 s), so this clip only shapes the body around that arc:
	# contact (0.40 s) is the apex, the absorb lands just after 0.82 s.
	return Clip("mark_aggressive", [
		# load: a quick dip and arms swung back (mostly hidden under the
		# 0.10 s blend-in — the body is already rising).
		(0.0, {
			"pelvis": {"pos": P(0, 0.02, -0.09)},
			"spine1": lean(fwd=10), "spine2": lean(fwd=4), "head": lean(fwd=-12),
			"hand_l": P(0.30, -0.22, 1.08), "hand_r": P(-0.30, -0.22, 1.08),
			"elbow_l": P(0.6, 0.6, -0.4), "elbow_r": P(-0.6, 0.6, -0.4),
			"foot_l": {"pos": P(0, 0.04, 0)}, "foot_r": {"pos": P(0, -0.04, 0)},
		}),
		# take-off: legs drive straight, arms swing up through the face.
		(0.10, {
			"pelvis": {"pos": P(0, 0, 0.01)},
			"spine1": lean(fwd=2), "head": lean(fwd=-22),
			"clav": clav(lift=8),
			"hand_l": P(0.20, 0.36, 1.86), "hand_r": P(-0.20, 0.36, 1.86),
			"elbow_l": P(0.8, 0.2, -1.0), "elbow_r": P(-0.8, 0.2, -1.0),
			"foot_l": {"pos": P(0, 0.06, 0.06), "pitch": 20}, "foot_r": {"pos": P(0, -0.04, 0.10), "pitch": 35},
		}),
		# climbing: lead (left) knee driven up — the pack-mark knee — trail
		# leg long and toes pointed, arms going up past the head.
		(0.24, {
			"pelvis": {"pos": P(0, 0, 0.02), "rot": lean(fwd=-3)},
			"spine1": lean(fwd=-3), "spine2": lean(fwd=-1), "head": lean(fwd=-20),
			"clav": clav(lift=16),
			"hand_l": P(0.14, 0.20, 2.30), "hand_r": P(-0.14, 0.20, 2.30),
			"elbow_l": P(1.0, 0.3, -0.4), "elbow_r": P(-1.0, 0.3, -0.4),
			"foot_l": {"pos": P(0.02, 0.32, 0.50), "pitch": 25}, "foot_r": {"pos": P(0, -0.14, 0.16), "pitch": 45},
		}),
		# contact — hand-off: apex, full stretch, hands together on the ball
		# above and just in front of the head.
		(contact, {
			"pelvis": {"pos": P(0, 0, 0.02), "rot": lean(fwd=-4)},
			"spine1": lean(fwd=-3), "spine2": lean(fwd=-2), "head": lean(fwd=-18),
			"clav": clav(lift=22),
			"hand_l": P(0.07, 0.16, 2.48), "hand_r": P(-0.07, 0.16, 2.48),
			"elbow_l": P(1.0, 0.2, -0.3), "elbow_r": P(-1.0, 0.2, -0.3),
			"foot_l": {"pos": P(0.02, 0.30, 0.46), "pitch": 25}, "foot_r": {"pos": P(0, -0.16, 0.18), "pitch": 45},
		}),
		# pull it down in front of the face — keeps the hands on the ball's
		# line instead of letting the joint-space blend swing them out wide.
		(0.48, {
			"pelvis": {"pos": P(0, 0, 0.02)},
			"spine1": lean(fwd=0), "spine2": lean(fwd=0), "head": lean(fwd=-12),
			"clav": clav(lift=14, fwd=4),
			"hand_l": P(0.09, 0.26, 2.06), "hand_r": P(-0.09, 0.26, 2.06),
			"elbow_l": P(1.0, 0.0, -0.5), "elbow_r": P(-1.0, 0.0, -0.5),
			"foot_l": {"pos": P(0.02, 0.24, 0.32), "pitch": 20}, "foot_r": {"pos": P(0, -0.08, 0.16), "pitch": 35},
		}),
		# bring it down to the chest; legs come down under the body.
		(0.58, {
			"pelvis": {"pos": P(0, 0, 0.0)},
			"spine1": lean(fwd=4), "spine2": lean(fwd=2), "head": lean(fwd=-6),
			"clav": clav(lift=4, fwd=6),
			"hand_l": P(0.08, 0.30, 1.72), "hand_r": P(-0.08, 0.30, 1.72),
			"elbow_l": P(0.5, 0.0, -1.0), "elbow_r": P(-0.5, 0.0, -1.0),
			"foot_l": {"pos": P(0, 0.14, 0.12), "pitch": 15}, "foot_r": {"pos": P(0, 0.02, 0.06), "pitch": 20},
		}),
		# pre-landing — hand-off: ball on the chest, legs reaching for the
		# ground, knees soft.
		(0.80, {
			"pelvis": {"pos": P(0, 0, -0.02)},
			"spine1": lean(fwd=6), "spine2": lean(fwd=3), "head": lean(fwd=4),
			"clav": clav(fwd=8),
			"hand_l": P(0.09, 0.27, 1.40), "hand_r": P(-0.09, 0.27, 1.40),
			"elbow_l": P(0.4, -0.1, -1.0), "elbow_r": P(-0.4, -0.1, -1.0),
			"foot_l": {"pos": P(0, 0.08, 0.02), "pitch": 5}, "foot_r": {"pos": P(0, -0.05, 0.02), "pitch": 5},
		}),
		# absorb the landing.
		(0.88, {
			"pelvis": {"pos": P(0, 0.02, -0.15)},
			"spine1": lean(fwd=12), "spine2": lean(fwd=5), "head": lean(fwd=6),
			"clav": clav(fwd=8),
			"hand_l": P(0.10, 0.28, 1.28), "hand_r": P(-0.10, 0.28, 1.28),
			"elbow_l": P(0.4, -0.1, -1.0), "elbow_r": P(-0.4, -0.1, -1.0),
			"foot_l": {"pos": P(0, 0.08, 0)}, "foot_r": {"pos": P(0, -0.06, 0)},
		}),
		(length, carry()),
	])


# ── Disposals and contest reactions ────────────────────────────────────
# Same procedural timing as humanoid_animations.gd's _build_kick/_handball/
# _bounce/_hit_out/_knocked_back/_smothered/_smother_dive. Sides follow the
# gameplay markers rather than the procedural rig's naming: the procedural
# rig has "Left" bones on the anatomical right, but BootPoint and CarryPoint
# both sit on the player's right, so the kick is the right foot and the ball
# rides in the right hand.

def clip_kick():
	length, contact = ACTION_TIMING["kick"]
	# A right-foot drop punt, from the two-hand carry. Playtest 2026-10-28:
	# "the knee comes up high but the leg isn't doing the kicking motion
	# accurately. the foot should come out more forward and point forward."
	# The old keys placed the boot at points 0.5 m ahead of the hip, which a
	# near-straight leg can't reach, so the IK folded the knee instead: 79
	# deg of bend at contact with the shin hanging straight down, and 114 deg
	# in the follow-through with the thigh past horizontal.
	#
	# Now the kicking leg is keyed by joint angles (solve_leg), the way the
	# kick is coached: step onto the left foot, guide the ball down over the
	# right foot and let go of it, heel kicks up behind, knee drives through,
	# the shin snaps straight through the ball with the toes pointed, then
	# the whole leg follows through high toward the target, still pointed,
	# up onto the left toes. Contact is ~0.8 m ahead of the hip at ~0.3 m;
	# PlayerController's BootPoint sits on the instep there, and
	# PlayerAnimation drops the ball from the hands onto it.
	release = 0.16
	return Clip("kick", [
		(0.0, carry()),
		# step onto the left foot, ball brought over toward the right foot.
		(0.09, {
			"pelvis": {"pos": P(0, 0.04, -0.02), "rot": lean(turn=-2)},
			"spine1": lean(fwd=4), "spine2": lean(fwd=2), "head": lean(fwd=12),
			"hand_l": P(0.05, 0.29, 1.13), "hand_r": P(-0.17, 0.29, 1.13),
			"elbow_l": P(0.4, -0.4, -1.0), "elbow_r": P(-0.4, -0.4, -1.0),
			"foot_l": {"pos": P(0, 0.08, 0.07), "pitch": -5},
			"leg_r": {"thigh": -4, "knee": 45, "plantar": 25},
		}),
		# drop: hands let go out over the kicking foot (PlayerAnimation's
		# KICK_RELEASE_TIME), left foot planted, heel coming up behind.
		(release, {
			"pelvis": {"pos": P(0, 0.07, -0.03), "rot": lean(turn=-4)},
			"spine1": lean(fwd=6), "spine2": lean(fwd=3), "head": lean(fwd=18),
			"hand_l": P(0.01, 0.37, 1.04), "hand_r": P(-0.21, 0.37, 1.04),
			"elbow_l": P(0.6, -0.3, -1.0), "elbow_r": P(-0.6, -0.3, -1.0),
			"foot_l": {"pos": P(0, 0.16, 0)},
			"leg_r": {"thigh": -10, "knee": 82, "plantar": 45},
		}),
		# top of the backswing: hands parted for balance, hips opened.
		(0.25, {
			"pelvis": {"pos": P(0, 0.09, -0.04), "rot": lean(turn=-6)},
			"spine1": lean(fwd=5), "spine2": lean(fwd=2), "head": lean(fwd=20),
			"hand_l": P(0.38, 0.32, 1.25), "hand_r": P(-0.40, 0.0, 1.10),
			"elbow_l": P(1.0, -0.1, -0.6), "elbow_r": P(-1.0, 0.2, -0.6),
			"foot_l": {"pos": P(0, 0.16, 0)},
			"leg_r": {"thigh": -10, "knee": 100, "plantar": 55},
		}),
		# knee drives through, the shin still trailing.
		(0.34, {
			"pelvis": {"pos": P(0, 0.11, -0.03), "rot": lean(fwd=-2)},
			"spine1": lean(fwd=1), "spine2": lean(fwd=0), "head": lean(fwd=20),
			"hand_l": P(0.46, 0.30, 1.33), "hand_r": P(-0.42, -0.10, 1.14),
			"elbow_l": P(1.0, -0.2, -0.6), "elbow_r": P(-1.0, 0.3, -0.5),
			"foot_l": {"pos": P(0, 0.16, 0)},
			"leg_r": {"thigh": 32, "knee": 100, "plantar": 65},
		}),
		# contact: shin snapped through, leg near straight, toes pointed,
		# torso back over the plant foot, eyes on the ball.
		(contact, {
			"pelvis": {"pos": P(0, 0.12, -0.02), "rot": lean(fwd=-6, turn=5)},
			"spine1": lean(fwd=-4), "spine2": lean(fwd=-2), "head": lean(fwd=18),
			"hand_l": P(0.48, 0.28, 1.38), "hand_r": P(-0.42, -0.18, 1.18),
			"elbow_l": P(1.0, -0.2, -0.6), "elbow_r": P(-1.0, 0.4, -0.5),
			"foot_l": {"pos": P(0, 0.16, 0), "pitch": 4},
			"leg_r": {"thigh": 60, "knee": 30, "plantar": 72, "across": 0.02},
		}),
		# follow-through: the whole leg straight and high toward the target,
		# foot still pointed, up on the left toes.
		(0.55, {
			"pelvis": {"pos": P(0, 0.13, 0.0), "rot": lean(fwd=-12, turn=8)},
			"spine1": lean(fwd=-6), "spine2": lean(fwd=-2), "head": lean(fwd=6),
			"hand_l": P(0.42, 0.36, 1.50), "hand_r": P(-0.42, -0.22, 1.26),
			"elbow_l": P(1.0, -0.2, -0.5), "elbow_r": P(-1.0, 0.4, -0.5),
			"foot_l": {"pos": P(0, 0.16, 0.06), "pitch": 22},
			"leg_r": {"thigh": 88, "knee": 6, "plantar": 65, "across": 0.04},
		}),
		# coming back down to the turf in front.
		(0.66, {
			"pelvis": {"pos": P(0, 0.09, -0.03), "rot": lean(fwd=-4, turn=4)},
			"spine1": lean(fwd=-1), "spine2": lean(fwd=0), "head": lean(fwd=4),
			"hand_l": P(0.45, 0.20, 1.34), "hand_r": P(-0.45, -0.08, 1.22),
			"elbow_l": P(1.0, -0.1, -0.6), "elbow_r": P(-1.0, 0.2, -0.6),
			"foot_l": {"pos": P(0, 0.12, 0)},
			"leg_r": {"thigh": 35, "knee": 20, "plantar": 35},
		}),
		(length, REST),
	])


def clip_handball():
	length, contact = ACTION_TIMING["handball"]
	# Left hand is the platform holding the ball at the waist, right fist
	# punches through it — the torso winds right then drives through.
	return Clip("handball", [
		(0.0, carry()),
		(contact * 0.5, {
			"pelvis": {"pos": P(0, 0, -0.03), "rot": lean(turn=-6)},
			"spine1": lean(fwd=6, turn=-6), "spine2": lean(fwd=3, turn=-4), "head": lean(fwd=10, turn=8),
			"hand_l": P(0.08, 0.34, 1.24), "hand_r": P(-0.26, 0.02, 1.22),
			"elbow_l": P(0.6, -0.2, -1.0), "elbow_r": P(-0.6, 0.8, -0.4),
			"foot_l": {"pos": P(0, 0.12, 0)}, "foot_r": {"pos": P(0, -0.06, 0)},
		}),
		# contact: fist meets the ball on the platform.
		(contact, {
			"pelvis": {"pos": P(0, 0.01, -0.03), "rot": lean(turn=4)},
			"spine1": lean(fwd=6, turn=5), "spine2": lean(fwd=3, turn=4), "head": lean(fwd=10, turn=-4),
			"hand_l": P(0.06, 0.36, 1.22), "hand_r": P(-0.02, 0.40, 1.28),
			"elbow_l": P(0.6, -0.2, -1.0), "elbow_r": P(-0.8, 0.0, -0.6),
			"foot_l": {"pos": P(0, 0.12, 0)}, "foot_r": {"pos": P(0, -0.06, 0)},
		}),
		# punch carries through and up; platform hand drops away.
		(contact + (length - contact) * 0.5, {
			"pelvis": {"pos": P(0, 0.02, -0.02), "rot": lean(turn=8)},
			"spine1": lean(fwd=4, turn=8), "spine2": lean(fwd=2, turn=5), "head": lean(fwd=4, turn=-8),
			"hand_l": P(0.26, 0.20, 1.14), "hand_r": P(-0.04, 0.58, 1.46),
			"elbow_l": P(1.0, 0.2, -0.6), "elbow_r": P(-0.8, -0.2, -0.6),
			"foot_l": {"pos": P(0, 0.12, 0)}, "foot_r": {"pos": P(0, -0.04, 0.02), "pitch": 10},
		}),
		(length, REST),
	])


def clip_bounce():
	length, contact = ACTION_TIMING["bounce"]
	# Bounce on the run: legs keep the run cycle, the ball goes from the
	# hands down into the turf in front and is taken back up — a shallow
	# reach, not a crouch (see _build_bounce's own note).
	return Clip("bounce", [
		(0.0, carry(spine1=lean(fwd=6), spine2=lean(fwd=3))),
		(contact * 0.55, {
			"spine1": lean(fwd=10), "spine2": lean(fwd=6), "head": lean(fwd=14),
			"clav": clav(fwd=8),
			"hand_l": P(0.10, 0.48, 1.12), "hand_r": P(-0.10, 0.48, 1.12),
			"elbow_l": P(0.6, -0.1, -1.0), "elbow_r": P(-0.6, -0.1, -1.0),
		}),
		# release: driven down out of the right hand, left arm out.
		(contact, {
			"spine1": lean(fwd=13), "spine2": lean(fwd=8), "head": lean(fwd=18),
			"clav": clav(fwd=10),
			"hand_l": P(0.24, 0.42, 1.04), "hand_r": P(-0.08, 0.56, 0.92),
			"elbow_l": P(0.8, 0.0, -0.8), "elbow_r": P(-0.5, -0.1, -1.0),
		}),
		# back up and running, hands taking it again.
		(contact + (length - contact) * 0.35, carry(spine1=lean(fwd=7), spine2=lean(fwd=3),
			head=lean(fwd=4))),
		(length, carry()),
	], legs_from=RUN_ACTION)


def clip_hit_out():
	length, contact = ACTION_TIMING["hit_out"]
	# The ruck tap: mark_aggressive's identical leap (Tuning copies its
	# timing row) palmed with the right hand; the left arm stays low with
	# the elbow out for body-work on the opposing ruck, and the landing has
	# nothing to gather.
	return Clip("hit_out", [
		(0.0, {
			"pelvis": {"pos": P(0, 0.02, -0.09)},
			"spine1": lean(fwd=10), "spine2": lean(fwd=4), "head": lean(fwd=-12),
			"hand_l": P(0.32, -0.16, 1.10), "hand_r": P(-0.30, -0.22, 1.08),
			"elbow_l": P(0.6, 0.6, -0.4), "elbow_r": P(-0.6, 0.6, -0.4),
			"foot_l": {"pos": P(0, 0.04, 0)}, "foot_r": {"pos": P(0, -0.04, 0)},
		}),
		(contact * 0.6, {
			"pelvis": {"pos": P(0, 0, 0.02), "rot": lean(left=3)},
			"spine1": lean(left=3), "head": lean(fwd=-24),
			"clav_l": clav(lift=6, fwd=6), "clav_r": mirror_q(clav(lift=18)),
			"hand_l": P(0.36, 0.22, 1.62), "hand_r": P(-0.14, 0.16, 2.24),
			"elbow_l": P(1.0, 0.0, -0.4), "elbow_r": P(-1.0, 0.3, -0.4),
			"foot_l": {"pos": P(0.02, 0.30, 0.46), "pitch": 25}, "foot_r": {"pos": P(0, -0.12, 0.16), "pitch": 45},
		}),
		# contact: right palm at full stretch above the head.
		(contact, {
			"pelvis": {"pos": P(0, 0, 0.02), "rot": lean(fwd=-3, left=5)},
			"spine1": lean(fwd=-2, left=5), "spine2": lean(left=3), "head": lean(fwd=-20, turn=-6),
			"clav_l": clav(lift=6, fwd=8), "clav_r": mirror_q(clav(lift=24)),
			"hand_l": P(0.38, 0.24, 1.66), "hand_r": P(-0.10, 0.18, 2.50),
			"elbow_l": P(1.0, 0.0, -0.4), "elbow_r": P(-1.0, 0.2, -0.3),
			"wrist_r": lean(fwd=-25),
			"foot_l": {"pos": P(0.02, 0.30, 0.46), "pitch": 25}, "foot_r": {"pos": P(0, -0.16, 0.18), "pitch": 45},
		}),
		(contact + (length - contact) * 0.5, {
			"pelvis": {"pos": P(0, 0, -0.04)},
			"spine1": lean(fwd=5), "spine2": lean(fwd=2), "head": lean(fwd=2),
			"hand_l": P(0.40, 0.10, 1.24), "hand_r": P(-0.36, 0.16, 1.40),
			"elbow_l": P(1.0, 0.2, -0.6), "elbow_r": P(-1.0, 0.2, -0.6),
			"foot_l": {"pos": P(0, 0.08, 0.03), "pitch": 5}, "foot_r": {"pos": P(0, -0.05, 0.03), "pitch": 5},
		}),
		# absorb the landing.
		(0.88, {
			"pelvis": {"pos": P(0, 0.02, -0.13)},
			"spine1": lean(fwd=10), "spine2": lean(fwd=4), "head": lean(fwd=4),
			"hand_l": P(0.40, 0.14, 1.12), "hand_r": P(-0.40, 0.14, 1.12),
			"elbow_l": P(1.0, 0.2, -0.6), "elbow_r": P(-1.0, 0.2, -0.6),
			"foot_l": {"pos": P(0, 0.08, 0)}, "foot_r": {"pos": P(0, -0.06, 0)},
		}),
		(length, REST),
	])


def clip_knocked_back():
	length, contact = ACTION_TIMING["knocked_back"]
	# A clean bump from the front: driven straight back onto the backside
	# and then the back, still facing the way they were (KNOCKED_BACK skips
	# _fall_toward's facing snap), a beat on the ground, then up through a
	# crouch. Same beat structure as the hand-authored `tackled` fall on
	# this rig (down by ~0.5 s, held, up by the end), mirrored onto the back
	# without mirroring the knees. Arms ride the chest frame so they fall
	# with the torso. Hand-off candidate for ragdoll stage 2: the 0.15 s
	# key (airborne, balance gone, limbs clear of the body).
	return Clip("knocked_back", [
		# impact: hips knocked back under the torso, arms thrown forward,
		# chin tucked.
		(0.0, {
			"pelvis": {"pos": P(0, -0.08, -0.05), "rot": lean(fwd=-12)},
			"spine1": lean(fwd=6), "spine2": lean(fwd=4), "head": lean(fwd=14),
			"hands_in": "chest",
			"hand_l": P(0.30, 0.42, -0.10), "hand_r": P(-0.30, 0.42, -0.10),
			"elbow_l": P(1.0, -0.2, -0.6), "elbow_r": P(-1.0, -0.2, -0.6),
			"foot_l": {"pos": P(0, -0.10, 0.08)}, "foot_r": {"pos": P(0, 0.04, 0)},
		}),
		# going over backwards.
		(0.15, {
			"pelvis": {"pos": P(0, -0.26, -0.40), "rot": lean(fwd=-38)},
			"spine1": lean(fwd=8), "spine2": lean(fwd=4), "head": lean(fwd=22),
			"hands_in": "chest",
			"hand_l": P(0.40, 0.40, 0.00), "hand_r": P(-0.40, 0.40, 0.00),
			"elbow_l": P(1.0, -0.2, -0.4), "elbow_r": P(-1.0, -0.2, -0.4),
			"foot_l": {"pos": P(0, 0.06, 0.12)}, "foot_r": {"pos": P(0, 0.10, 0.04)},
		}),
		# contact: backside hits the turf, knees up.
		(contact, {
			"pelvis": {"pos": P(0, -0.44, -0.86), "rot": lean(fwd=-62)},
			"spine1": lean(fwd=10), "spine2": lean(fwd=6), "head": lean(fwd=26),
			"hands_in": "chest",
			"hand_l": P(0.42, 0.10, -0.22), "hand_r": P(-0.42, 0.10, -0.22),
			"elbow_l": P(1.0, 0.0, -0.4), "elbow_r": P(-1.0, 0.0, -0.4),
			"foot_l": {"pos": P(0, 0.16, 0)}, "foot_r": {"pos": P(0, 0.22, 0)},
		}),
		# flat on the back, head held up off the ground.
		(contact + (length - contact) * 0.30, {
			"pelvis": {"pos": P(0, -0.52, -0.99), "rot": lean(fwd=-92)},
			"spine1": lean(fwd=4), "spine2": lean(fwd=2), "head": lean(fwd=24),
			"hands_in": "chest",
			"hand_l": P(0.48, -0.04, -0.10), "hand_r": P(-0.48, -0.04, -0.10),
			"elbow_l": P(1.0, 0.4, 0.0), "elbow_r": P(-1.0, 0.4, 0.0),
			"foot_l": {"pos": P(0, 0.10, 0)}, "foot_r": {"pos": P(0, 0.20, 0)},
		}),
		# sitting up, hands pushing off the ground behind.
		(contact + (length - contact) * 0.55, {
			"pelvis": {"pos": P(0, -0.50, -0.96), "rot": lean(fwd=-66)},
			"spine1": lean(fwd=18), "spine2": lean(fwd=10), "head": lean(fwd=12),
			"hands_in": "chest",
			"hand_l": P(0.34, -0.10, -0.30), "hand_r": P(-0.34, -0.10, -0.30),
			"elbow_l": P(0.6, -1.0, 0.0), "elbow_r": P(-0.6, -1.0, 0.0),
			"foot_l": {"pos": P(0, 0.0, 0)}, "foot_r": {"pos": P(0, 0.06, 0)},
		}),
		# up through a crouch over the feet.
		(contact + (length - contact) * 0.80, {
			"pelvis": {"pos": P(0, -0.20, -0.50), "rot": lean(fwd=24)},
			"spine1": lean(fwd=14), "spine2": lean(fwd=6), "head": lean(fwd=-6),
			"hands_in": "chest",
			"hand_l": P(0.10, 0.34, -0.42), "hand_r": P(-0.10, 0.34, -0.42),
			"elbow_l": P(1.0, 0.0, -0.4), "elbow_r": P(-1.0, 0.0, -0.4),
			"foot_l": {"pos": P(0, -0.12, 0)}, "foot_r": {"pos": P(0, -0.04, 0)},
		}),
		(contact + (length - contact) * 0.93, {
			"pelvis": {"pos": P(0, -0.04, -0.10), "rot": lean(fwd=6)},
			"spine1": lean(fwd=6), "spine2": lean(fwd=2),
			"foot_l": {"pos": P(0, -0.04, 0)}, "foot_r": {"pos": P(0, 0.0, 0)},
		}),
		(length, REST),
	])


def clip_smothered():
	length, contact = ACTION_TIMING["smothered"]
	# The kicker whose kick was blocked: a flinch back off the boot, arms up
	# in front of the face, half a step back on the kicking (right) foot.
	return Clip("smothered", [
		(0.0, REST),
		(contact, {
			"pelvis": {"pos": P(0, -0.06, -0.04), "rot": lean(fwd=-8)},
			"spine1": lean(fwd=-6), "spine2": lean(fwd=-2), "head": lean(fwd=10, turn=10),
			"clav": clav(lift=6, fwd=4),
			"hand_l": P(0.16, 0.26, 1.72), "hand_r": P(-0.14, 0.24, 1.66),
			"elbow_l": P(0.6, -0.2, -1.0), "elbow_r": P(-0.6, -0.2, -1.0),
			"foot_l": {"pos": P(0, 0.06, 0)}, "foot_r": {"pos": P(0, -0.24, 0.04), "pitch": 10},
		}),
		(contact + (length - contact) * 0.55, {
			"pelvis": {"pos": P(0, -0.05, -0.03), "rot": lean(fwd=-3)},
			"spine1": lean(fwd=-2), "head": lean(fwd=6, turn=4),
			"hand_l": P(0.30, 0.20, 1.36), "hand_r": P(-0.30, 0.18, 1.34),
			"elbow_l": P(1.0, 0.0, -0.6), "elbow_r": P(-1.0, 0.0, -0.6),
			"foot_l": {"pos": P(0, 0.04, 0)}, "foot_r": {"pos": P(0, -0.20, 0)},
		}),
		(length, REST),
	])


def clip_smother_dive():
	length, contact = ACTION_TIMING["smother_dive"]
	# Committed dive at the kicker's boot (the playtest ask: it has to go to
	# ground): load on the left, launch, full stretch with both arms just off
	# the turf at contact. Then it pushes off the turf: the hands come back
	# under the chest and the right foot steps through, and it ends in a low
	# crouch on the way up, which PlayerAnimation fades into the run over
	# ACTION_BLEND_OUT_BY_STATE's longer blend. It used to hold the stretch
	# until 0.51 s and snap back to the standing base pose in the last
	# 0.04 s (92 rad/s at the knee, scenes/dev/anim_audit.tscn), because
	# Tuning ends the action there; this keeps Tuning's 0.55 s.
	return Clip("smother_dive", [
		(0.0, REST),
		(contact * 0.35, {
			"pelvis": {"pos": P(0, 0.06, -0.14), "rot": lean(fwd=14)},
			"spine1": lean(fwd=10), "spine2": lean(fwd=4), "head": lean(fwd=-6),
			"hand_l": P(0.20, 0.56, 1.08), "hand_r": P(-0.20, 0.56, 1.08),
			"elbow_l": P(0.8, -0.2, -1.0), "elbow_r": P(-0.8, -0.2, -1.0),
			"foot_l": {"pos": P(0, 0.26, 0)}, "foot_r": {"pos": P(0, -0.16, 0.06), "pitch": 25},
		}),
		(contact * 0.7, {
			"pelvis": {"pos": P(0, 0.30, -0.42), "rot": lean(fwd=42)},
			"spine1": lean(fwd=8), "spine2": lean(fwd=2), "head": lean(fwd=-18),
			"hands_in": "chest",
			"hand_l": P(0.16, 0.56, 0.10), "hand_r": P(-0.16, 0.56, 0.10),
			"elbow_l": P(1.0, 0.0, -0.6), "elbow_r": P(-1.0, 0.0, -0.6),
			"foot_l": {"pos": P(0, 0.20, 0.08), "pitch": 20}, "foot_r": {"pos": P(0, -0.46, 0.34), "pitch": 40},
		}),
		# contact: body near the ground, arms full length at the boot.
		(contact, {
			"pelvis": {"pos": P(0, 0.56, -0.76), "rot": lean(fwd=66)},
			"spine1": lean(fwd=6), "spine2": lean(fwd=0), "head": lean(fwd=-26),
			"hands_in": "chest",
			"hand_l": P(0.14, 0.50, 0.36), "hand_r": P(-0.14, 0.50, 0.36),
			"elbow_l": P(1.0, 0.0, -0.4), "elbow_r": P(-1.0, 0.0, -0.4),
			"foot_l": {"pos": P(0, 0.02, 0.13), "pitch": 30}, "foot_r": {"pos": P(0, -0.52, 0.30), "pitch": 45},
		}),
		# Pushing off: hands back under the chest, the trailing leg swinging
		# through.
		(contact + (length - contact) * 0.4, {
			"pelvis": {"pos": P(0, 0.50, -0.66), "rot": lean(fwd=56)},
			"spine1": lean(fwd=6), "spine2": lean(fwd=2), "head": lean(fwd=-20),
			"hands_in": "chest",
			"hand_l": P(0.14, 0.40, 0.10), "hand_r": P(-0.14, 0.40, 0.10),
			"elbow_l": P(1.0, -0.2, -0.6), "elbow_r": P(-1.0, -0.2, -0.6),
			"foot_l": {"pos": P(0, 0.06, 0.10), "pitch": 20}, "foot_r": {"pos": P(0, -0.24, 0.24), "pitch": 30},
		}),
		# A low crouch on the way up, right foot under the hips: the blend out
		# to the run finishes standing.
		(length, {
			"pelvis": {"pos": P(0, 0.30, -0.40), "rot": lean(fwd=34)},
			"spine1": lean(fwd=8), "spine2": lean(fwd=4), "head": lean(fwd=-12),
			"hands_in": "chest",
			"hand_l": P(0.10, 0.22, -0.30), "hand_r": P(-0.10, 0.22, -0.30),
			"elbow_l": P(0.8, -0.4, -0.8), "elbow_r": P(-0.8, -0.4, -0.8),
			"foot_l": {"pos": P(0, 0.10, 0.02), "pitch": 10}, "foot_r": {"pos": P(0, 0.22, 0.04), "pitch": 5},
		}),
	])


def clip_tackle_sling():
	length, contact = ACTION_TIMING["tackle_sling"]
	# The tackler's half of a Slide that knocks the carrier over (Tuning's
	# TACKLE_SLING). Playtest: "the tackler animations needs more work because
	# it looks like the old tackle animation". The tackler stays on their feet
	# and swings the carrier down across their body to the LEFT, which is the
	# way PlayerController._sling_impact throws the carrier's ragdoll: arms
	# locked round the chest at contact, then the twist. Pelvis, spine and
	# head turn together (~45 deg at the bottom), the torso drives forward and
	# down, the hands drag left and low, and the right foot steps through
	# across the body to carry the turn. Then up again by the end. Hands ride
	# the chest frame (offsets from each shoulder), so they stay round the
	# carrier's chest as the torso twists and leans.
	return Clip("tackle_sling", [
		(0.0, REST),
		# contact: wrapped round the chest, stepping in on the left.
		(contact, {
			"pelvis": {"pos": P(0, 0.04, -0.08), "rot": lean(fwd=4, turn=-4)},
			"spine1": lean(fwd=12, turn=-4), "spine2": lean(fwd=8), "head": lean(fwd=6),
			"hands_in": "chest",
			"hand_l": P(-0.10, 0.40, -0.30), "hand_r": P(0.10, 0.40, -0.30),
			"elbow_l": P(1.0, 0.1, -0.3), "elbow_r": P(-1.0, 0.1, -0.3),
			"foot_l": {"pos": P(0, 0.26, 0)}, "foot_r": {"pos": P(0, -0.14, 0.02), "pitch": 10},
		}),
		# the swing: turning left, driving down, hands dragging across.
		(contact + (length - contact) * 0.25, {
			"pelvis": {"pos": P(0.04, 0.08, -0.15), "rot": lean(fwd=8, turn=18)},
			"spine1": lean(fwd=18, turn=12), "spine2": lean(fwd=10, turn=8), "head": lean(fwd=10, turn=10),
			"hands_in": "chest",
			"hand_l": P(0.10, 0.32, -0.44), "hand_r": P(0.24, 0.42, -0.40),
			"elbow_l": P(1.0, -0.2, -0.3), "elbow_r": P(-0.8, 0.4, -0.4),
			"foot_l": {"pos": P(0, 0.26, 0)}, "foot_r": {"pos": P(0.10, 0.10, 0.06), "pitch": 15, "turn": 20},
		}),
		# through and low: the throw finishes down by the left knee, right
		# foot planted across.
		(contact + (length - contact) * 0.48, {
			"pelvis": {"pos": P(0.08, 0.10, -0.22), "rot": lean(fwd=12, turn=26)},
			"spine1": lean(fwd=24, turn=12), "spine2": lean(fwd=12, turn=8), "head": lean(fwd=12, turn=6),
			"hands_in": "chest",
			"hand_l": P(0.16, 0.24, -0.56), "hand_r": P(0.30, 0.36, -0.54),
			"elbow_l": P(1.0, -0.3, -0.2), "elbow_r": P(-0.6, 0.6, -0.4),
			"foot_l": {"pos": P(0, 0.26, 0)}, "foot_r": {"pos": P(0.18, 0.20, 0), "turn": 30},
		}),
		# coming back up over the feet.
		(contact + (length - contact) * 0.75, {
			"pelvis": {"pos": P(0.06, 0.08, -0.10), "rot": lean(fwd=6, turn=16)},
			"spine1": lean(fwd=12, turn=6), "spine2": lean(fwd=6, turn=4), "head": lean(fwd=4),
			"hands_in": "chest",
			"hand_l": P(0.06, 0.20, -0.48), "hand_r": P(-0.04, 0.22, -0.48),
			"elbow_l": P(1.0, -0.2, -0.5), "elbow_r": P(-1.0, -0.2, -0.5),
			"foot_l": {"pos": P(0, 0.16, 0)}, "foot_r": {"pos": P(0.10, 0.08, 0), "turn": 15},
		}),
		(length, REST),
	])


# ── Get-ups (2026-11-26) ───────────────────────────────────────────────
# Playtest: "the players [should] get up off the ground more naturally
# instead of clipping up. They should put their hands on the ground and
# push up and naturally stand up from the ground." Before, the get-up was
# the back half of `tackled` (face down) and `knocked_back` (face up), whose
# rise is short and barely uses the hands. These are whole clips of their
# own: PlayerAnimation plays one when the clip exists (GETUP_STATES), from
# where its hips leave the ground. Each starts lying still for a beat, so
# PlayerRagdoll's hand-off finds that lying pose, and ends standing on the
# rest feet so locomotion takes over without a slide. Hands are placed in
# armature space (on the turf), not the chest frame, so they stay planted
# while the body moves over them. Unplaytested look and timing.
#
# The prone feet sit a leg's length (~1.0 m) behind the hips, or the IK
# folds the knees and the shins stick up. Heights: the pelvis bone's head
# is 1.143 m up at rest; lying on the front
# or back its head is ~0.12 m off the turf (half the body's depth), so its
# "pos" drop is about -1.02. The rest ankle is at fwd -0.024, up 0.082.
GROUND = 0.05      # wrist height with the palm flat on the turf
## Both get-ups end standing with the arms hanging, as the arms-down idle
## (author_6thbuild_idle.py) has them, not the base's A-pose arms.
GETUP_END = {
	"hands_in": "chest", "elbow_hinge": True,
	"hand_l": P(0.042, 0.0, -0.635), "hand_r": P(-0.042, 0.0, -0.635),
	"elbow_l": P(0.15, -1.0, -0.1), "elbow_r": P(-0.15, -1.0, -0.1),
}


def clip_getup_face_down():
	if UPGRADED:
		return Clip("getup_face_down", _down_keys(0.0, ACTION_TIMING["getup_face_down"][0]))
	length, _ = ACTION_TIMING["getup_face_down"]
	plant = 0.74            # hands, forward of the origin, under the shoulders
	return Clip("getup_face_down", [
		# Lying on the front, cheek just off the turf, hands already under
		# the shoulders (the ragdoll lands with the arms anywhere; the
		# hand-off blend carries them here), toes tucked.
		(0.0, {
			"pelvis": {"pos": P(0, 0.26, -1.02), "rot": lean(fwd=86)},
			"spine1": lean(fwd=2), "spine2": lean(fwd=0), "head": lean(fwd=-28),
			"hand_l": P(0.27, plant + 0.06, GROUND), "hand_r": P(-0.27, plant + 0.06, GROUND),
			"elbow_l": P(0.6, -0.2, 1.0), "elbow_r": P(-0.6, -0.2, 1.0),
			"foot_l": {"pos": P(0.0, -0.76, 0.04), "pitch": 70}, "foot_r": {"pos": P(0.0, -0.76, 0.04), "pitch": 70},
			"knee_l": P(0.0, -1.0, -1.4), "knee_r": P(0.0, -1.0, -1.4),
		}),
		(0.10, {
			"pelvis": {"pos": P(0, 0.26, -1.02), "rot": lean(fwd=86)},
			"spine1": lean(fwd=2), "spine2": lean(fwd=0), "head": lean(fwd=-30),
			"hand_l": P(0.27, plant + 0.06, GROUND), "hand_r": P(-0.27, plant + 0.06, GROUND),
			"elbow_l": P(0.6, -0.2, 1.0), "elbow_r": P(-0.6, -0.2, 1.0),
			"foot_l": {"pos": P(0.0, -0.76, 0.04), "pitch": 70}, "foot_r": {"pos": P(0.0, -0.76, 0.04), "pitch": 70},
			"knee_l": P(0.0, -1.0, -1.4), "knee_r": P(0.0, -1.0, -1.4),
		}),
		# The push-up: arms straightening, chest off the turf, hips still
		# down.
		(0.30, {
			"pelvis": {"pos": P(0, 0.22, -0.96), "rot": lean(fwd=68)},
			"spine1": lean(fwd=4), "spine2": lean(fwd=2), "head": lean(fwd=-18),
			"hand_l": P(0.26, plant, GROUND), "hand_r": P(-0.26, plant, GROUND),
			"elbow_l": P(0.4, -0.6, 0.6), "elbow_r": P(-0.4, -0.6, 0.6),
			"foot_l": {"pos": P(0.0, -0.70, 0.04), "pitch": 70}, "foot_r": {"pos": P(0.0, -0.70, 0.04), "pitch": 70},
			"knee_l": P(0.0, -1.0, -1.4), "knee_r": P(0.0, -1.0, -1.4),
		}),
		# Hips back and up over the knees: the left knee drawn under the
		# hips onto the turf, the right foot stepped through beside the
		# hands. Arms straight, taking the weight.
		(0.55, {
			"pelvis": {"pos": P(0, 0.08, -0.74), "rot": lean(fwd=62)},
			"spine1": lean(fwd=8), "spine2": lean(fwd=4), "head": lean(fwd=-10),
			"hand_l": P(0.25, plant - 0.08, GROUND), "hand_r": P(-0.25, plant - 0.08, GROUND),
			"elbow_l": P(0.3, -1.0, 0.2), "elbow_r": P(-0.3, -1.0, 0.2),
			"foot_l": {"pos": P(0.0, -0.40, 0.0), "pitch": 55},
			"knee_l": P(0.0, 0.0, -1.2),
			"foot_r": {"pos": P(0.0, 0.22, 0.0), "pitch": 0},
		}),
		# Weight onto the front foot, hands pushing off and lifting, the
		# back foot coming up level: a deep squat over both feet.
		(0.76, {
			"pelvis": {"pos": P(0, 0.02, -0.46), "rot": lean(fwd=40)},
			"spine1": lean(fwd=10), "spine2": lean(fwd=4), "head": lean(fwd=-8),
			"hands_in": "chest",
			"hand_l": P(0.14, 0.34, -0.44), "hand_r": P(-0.14, 0.34, -0.44),
			"elbow_l": P(1.0, 0.0, -0.4), "elbow_r": P(-1.0, 0.0, -0.4),
			"foot_l": {"pos": P(0.0, -0.06, 0.0), "pitch": 0},
			"foot_r": {"pos": P(0.0, 0.06, 0.0), "pitch": 0},
		}),
		# Rising through the legs, chest coming up.
		(0.92, {
			"pelvis": {"pos": P(0, 0.0, -0.18), "rot": lean(fwd=16)},
			"spine1": lean(fwd=6), "spine2": lean(fwd=2), "head": lean(fwd=-2),
			"foot_l": {"pos": P(0.0, -0.02, 0.0)}, "foot_r": {"pos": P(0.0, 0.02, 0.0)},
			"hands_in": "chest", "elbow_hinge": True,
			"hand_l": P(0.042, 0.0, -0.62), "hand_r": P(-0.042, 0.0, -0.62),
			"elbow_l": P(0.15, -1.0, -0.1), "elbow_r": P(-0.15, -1.0, -0.1),
		}),
		(length, Rest(GETUP_END)),
	])


def clip_getup_roll():
	return Clip("getup_roll", _getup_roll_keys())


def clip_getup_face_up():
	length, _ = ACTION_TIMING["getup_face_up"]
	return Clip("getup_face_up", [
		# On the back, knees up, palms flat beside the hips, head off the
		# turf.
		(0.0, {
			"pelvis": {"pos": P(0, -0.56, -1.02), "rot": lean(fwd=-86)},
			"spine1": lean(fwd=2), "spine2": lean(fwd=2), "head": lean(fwd=22),
			"hand_l": P(0.36, -0.66, GROUND), "hand_r": P(-0.36, -0.66, GROUND),
			"elbow_l": P(1.0, 0.0, 0.4), "elbow_r": P(-1.0, 0.0, 0.4),
			"foot_l": {"pos": P(0.0, -0.06, 0.0), "pitch": -10}, "foot_r": {"pos": P(0.0, 0.02, 0.0), "pitch": -10},
			"knee_l": P(0.0, -0.3, 1.3), "knee_r": P(0.0, -0.3, 1.3),
		}),
		(0.10, {
			"pelvis": {"pos": P(0, -0.56, -1.02), "rot": lean(fwd=-86)},
			"spine1": lean(fwd=2), "spine2": lean(fwd=2), "head": lean(fwd=24),
			"hand_l": P(0.36, -0.66, GROUND), "hand_r": P(-0.36, -0.66, GROUND),
			"elbow_l": P(1.0, 0.0, 0.4), "elbow_r": P(-1.0, 0.0, 0.4),
			"foot_l": {"pos": P(0.0, -0.06, 0.0), "pitch": -10}, "foot_r": {"pos": P(0.0, 0.02, 0.0), "pitch": -10},
			"knee_l": P(0.0, -0.3, 1.3), "knee_r": P(0.0, -0.3, 1.3),
		}),
		# Sitting up on the hands, planted behind the hips.
		(0.32, {
			"pelvis": {"pos": P(0, -0.52, -1.00), "rot": lean(fwd=-30)},
			"spine1": lean(fwd=12), "spine2": lean(fwd=8), "head": lean(fwd=6),
			"hand_l": P(0.30, -0.80, GROUND), "hand_r": P(-0.30, -0.80, GROUND),
			"elbow_l": P(0.5, -1.0, 0.0), "elbow_r": P(-0.5, -1.0, 0.0),
			"foot_l": {"pos": P(0.0, -0.10, 0.0)}, "foot_r": {"pos": P(0.0, -0.02, 0.0)},
			"knee_l": P(0.0, 0.0, 1.0), "knee_r": P(0.0, 0.0, 1.0),
		}),
		# Pushing off the hands, the hips lift and rock forward over the
		# feet into a squat.
		(0.56, {
			"pelvis": {"pos": P(0, -0.26, -0.62), "rot": lean(fwd=22)},
			"spine1": lean(fwd=14), "spine2": lean(fwd=6), "head": lean(fwd=-4),
			"hand_l": P(0.30, -0.62, GROUND + 0.10), "hand_r": P(-0.30, -0.62, GROUND + 0.10),
			"elbow_l": P(0.5, -1.0, 0.0), "elbow_r": P(-0.5, -1.0, 0.0),
			"foot_l": {"pos": P(0.0, -0.08, 0.0)}, "foot_r": {"pos": P(0.0, 0.0, 0.0)},
		}),
		# Squat over the feet, arms forward for balance.
		(0.76, {
			"pelvis": {"pos": P(0, -0.10, -0.44), "rot": lean(fwd=36)},
			"spine1": lean(fwd=10), "spine2": lean(fwd=4), "head": lean(fwd=-8),
			"hands_in": "chest",
			"hand_l": P(0.12, 0.36, -0.40), "hand_r": P(-0.12, 0.36, -0.40),
			"elbow_l": P(1.0, 0.0, -0.4), "elbow_r": P(-1.0, 0.0, -0.4),
			"foot_l": {"pos": P(0.0, -0.04, 0.0)}, "foot_r": {"pos": P(0.0, 0.0, 0.0)},
		}),
		(0.93, {
			"pelvis": {"pos": P(0, -0.02, -0.16), "rot": lean(fwd=14)},
			"spine1": lean(fwd=6), "spine2": lean(fwd=2), "head": lean(fwd=-2),
			"foot_l": {"pos": P(0.0, -0.02, 0.0)},
			"hands_in": "chest", "elbow_hinge": True,
			"hand_l": P(0.042, 0.0, -0.62), "hand_r": P(-0.042, 0.0, -0.62),
			"elbow_l": P(0.15, -1.0, -0.1), "elbow_r": P(-0.15, -1.0, -0.1),
		}),
		(length, Rest(GETUP_END)),
	])



# ── The motion pass's get-ups (2026-12-23) ─────────────────────────────
## Playtest: the face-down one looked odd a quarter of a second in (the hips
## lifted into a plank, arms swinging, in 0.12 s) and a player knocked on
## their back should roll over before getting up. Same poses as above for
## the rise, stretched over time with a slower press-up, a knee-under step
## and a hold at each plant; the roll-over is new.

def _down_keys(t0, total):
	"""The face-down get-up from the prone pose at t0 to standing at `total`:
	press up on the hands, draw the knees under, step a foot through, rise."""
	plant = 0.74
	k = (total - t0) / 1.8      # the key times below are in a 1.8 s clip
	def T(t):
		return t0 + t * k
	def prone():
		return {
		"pelvis": {"pos": P(0, 0.26, -1.02), "rot": lean(fwd=86)},
		"spine1": lean(fwd=2), "spine2": lean(fwd=0), "head": lean(fwd=-28),
		"hand_l": P(0.27, plant + 0.06, GROUND), "hand_r": P(-0.27, plant + 0.06, GROUND),
		"elbow_l": P(0.6, -0.2, 1.0), "elbow_r": P(-0.6, -0.2, 1.0),
		"foot_l": {"pos": P(0.0, -0.76, 0.04), "pitch": 70}, "foot_r": {"pos": P(0.0, -0.76, 0.04), "pitch": 70},
		"knee_l": P(0.0, -1.0, -1.4), "knee_r": P(0.0, -1.0, -1.4),
		}
	return [
		(T(0.0), prone()),
		(T(0.22), prone()),
		# Palms flat under the shoulders, the chest comes up on straightening arms.
		(T(0.62), {
			"pelvis": {"pos": P(0, 0.22, -0.97), "rot": lean(fwd=66)},
			"spine1": lean(fwd=-2), "spine2": lean(fwd=-4), "head": lean(fwd=-22),
			"hand_l": P(0.27, plant, GROUND), "hand_r": P(-0.27, plant, GROUND),
			"elbow_l": P(0.5, -0.8, 0.5), "elbow_r": P(-0.5, -0.8, 0.5),
			"foot_l": {"pos": P(0.0, -0.72, 0.04), "pitch": 70}, "foot_r": {"pos": P(0.0, -0.72, 0.04), "pitch": 70},
			"knee_l": P(0.0, -1.0, -1.4), "knee_r": P(0.0, -1.0, -1.4),
		}),
		# The knees slide up under the hips, weight on hands and knees.
		(T(0.95), {
			"pelvis": {"pos": P(0, 0.12, -0.86), "rot": lean(fwd=68)},
			"spine1": lean(fwd=4), "spine2": lean(fwd=2), "head": lean(fwd=-14),
			"hand_l": P(0.26, plant - 0.04, GROUND), "hand_r": P(-0.26, plant - 0.04, GROUND),
			"elbow_l": P(0.4, -1.0, 0.3), "elbow_r": P(-0.4, -1.0, 0.3),
			"foot_l": {"pos": P(0.0, -0.52, 0.02), "pitch": 62}, "foot_r": {"pos": P(0.0, -0.52, 0.02), "pitch": 62},
			"knee_l": P(0.0, -0.6, -1.3), "knee_r": P(0.0, -0.6, -1.3),
		}),
		# On all fours; the right foot steps through beside the hands.
		(T(1.18), {
			"pelvis": {"pos": P(0, 0.08, -0.74), "rot": lean(fwd=62)},
			"spine1": lean(fwd=8), "spine2": lean(fwd=4), "head": lean(fwd=-10),
			"hand_l": P(0.25, plant - 0.08, GROUND), "hand_r": P(-0.25, plant - 0.08, GROUND),
			"elbow_l": P(0.3, -1.0, 0.2), "elbow_r": P(-0.3, -1.0, 0.2),
			"foot_l": {"pos": P(0.0, -0.40, 0.0), "pitch": 55},
			"knee_l": P(0.0, 0.0, -1.2),
			"foot_r": {"pos": P(0.0, 0.22, 0.0), "pitch": 0},
		}),
		# Weight onto the front foot, hands pushing off: a deep squat.
		(T(1.38), {
			"pelvis": {"pos": P(0, 0.02, -0.46), "rot": lean(fwd=40)},
			"spine1": lean(fwd=10), "spine2": lean(fwd=4), "head": lean(fwd=-8),
			"hands_in": "chest",
			"hand_l": P(0.14, 0.34, -0.44), "hand_r": P(-0.14, 0.34, -0.44),
			"elbow_l": P(1.0, 0.0, -0.4), "elbow_r": P(-1.0, 0.0, -0.4),
			"foot_l": {"pos": P(0.0, -0.06, 0.0), "pitch": 0},
			"foot_r": {"pos": P(0.0, 0.06, 0.0), "pitch": 0},
		}),
		(T(1.60), {
			"pelvis": {"pos": P(0, 0.0, -0.18), "rot": lean(fwd=16)},
			"spine1": lean(fwd=6), "spine2": lean(fwd=2), "head": lean(fwd=-2),
			"foot_l": {"pos": P(0.0, -0.02, 0.0)}, "foot_r": {"pos": P(0.0, 0.02, 0.0)},
			"hands_in": "chest", "elbow_hinge": True,
			"hand_l": P(0.042, 0.0, -0.62), "hand_r": P(-0.042, 0.0, -0.62),
			"elbow_l": P(0.15, -1.0, -0.1), "elbow_r": P(-0.15, -1.0, -0.1),
		}),
		(total, Rest(GETUP_END)),
	]


def _roll(phi):
	"""The pelvis lying on the front head-forward (lean fwd 86), turned
	phi degrees about its long axis: 0 is prone, 180 is on the back, 90 on
	the side with the chest facing right."""
	return rot((0, 1, 0), phi) @ lean(fwd=86)


def _getup_roll_keys():
	"""Face-up get-up: lying on the back, roll onto the left side and over
	onto the front (the left arm stretched overhead out of the way, the right
	reaching across to plant), then the face-down get-up. Head forward all
	the way, so the clip's rise runs on from the roll unbroken."""
	total = ACTION_TIMING["getup_roll"][0]
	t_prone = 1.15
	def supine():
		return {
		"pelvis": {"pos": P(0, 0.30, -1.02), "rot": _roll(180)},
		"spine1": lean(fwd=2), "spine2": lean(fwd=2), "head": lean(fwd=20),
		"hand_l": P(-0.36, 0.20, GROUND), "hand_r": P(0.36, 0.20, GROUND),
		"elbow_l": P(-1.0, 0.0, 0.4), "elbow_r": P(1.0, 0.0, 0.4),
		"foot_l": {"pos": P(-0.20, -0.18, 0.0), "pitch": -10}, "foot_r": {"pos": P(0.20, -0.18, 0.0), "pitch": -10},
		"knee_l": P(-0.2, 0.0, 1.3), "knee_r": P(0.2, 0.0, 1.3),
		}
	keys = [
		(0.0, supine()),
		(0.18, supine()),
		# Turning: right knee over, left arm going overhead, right arm across.
		(0.55, {
			"pelvis": {"pos": P(0, 0.30, -1.0), "rot": _roll(125)},
			"spine1": lean(fwd=2, turn=-8), "spine2": lean(fwd=2, turn=-10), "head": lean(fwd=8),
			"hand_l": P(-0.22, 0.95, GROUND), "hand_r": P(-0.05, 0.60, 0.34),
			"elbow_l": P(-0.6, 0.0, 0.8), "elbow_r": P(0.4, -0.6, 1.0),
			"foot_l": {"pos": P(-0.18, -0.18, 0.0), "pitch": -10}, "foot_r": {"pos": P(-0.10, -0.06, 0.10), "pitch": 0},
			"knee_l": P(-0.3, 0.0, 0.9), "knee_r": P(-0.5, 0.2, 0.7),
		}),
		# On the side, right hand reaching to the turf ahead of the chest.
		(0.86, {
			"pelvis": {"pos": P(0, 0.28, -1.0), "rot": _roll(70)},
			"spine1": lean(fwd=2), "spine2": lean(fwd=2), "head": lean(fwd=-4),
			"hand_l": P(-0.12, 0.95, GROUND), "hand_r": P(-0.30, 0.62, GROUND),
			"elbow_l": P(-0.5, 0.0, 0.8), "elbow_r": P(-0.8, -0.4, 0.6),
			"foot_l": {"pos": P(-0.06, -0.45, 0.0), "pitch": 40}, "foot_r": {"pos": P(-0.10, -0.22, 0.0), "pitch": 40},
			"knee_l": P(-0.2, -0.1, -0.3), "knee_r": P(-0.6, 0.2, 0.1),
		}),
	]
	keys += _down_keys(t_prone, total)
	return keys


# ── Ground fit (the motion pass) ───────────────────────────────────────
## The get-ups were keyed by hand-measured heights, and the deformed mesh
## went through the turf: Build 8's thigh 307 mm under as the knee came
## under the body, the boots 148 mm and forearms 138 mm while lying. In the
## game the foot clamp lifted the whole body by the boots' depth, which hid
## some of it and made the body bob. ground_fit() reads the real skinned
## mesh at every key and lifts what's under: the hips for the body, the
## foot target for a boot, the hand target for an arm or hand; then
## re-authors, until nothing is more than GROUND_FIT_TOL under. Lifting
## only to contact keeps a lying body on the turf, not floating.
GROUND_FIT_CLIPS = ("getup_face_down", "getup_face_up", "getup_roll")
GROUND_FIT_TOL = 0.004       # m under the turf that's left alone
GROUND_FIT_MARGIN = 0.006    # m above the turf a lifted part ends at
GROUND_FIT_ROUNDS = 6
_GROUND_REGIONS = {"pelvis": "body", "spine1": "body", "spine2": "body", "head": "body",
	"upperleg": "body", "lowerleg": "body", "foot": "boot",
	"shoulder": "arm", "upperarm": "arm", "lowerarm": "arm", "hand": "arm"}


def _ground_lows(arm_obj):
	"""{region: lowest z} for the posed skinned meshes: "body", "boot.l/r",
	"arm.l/r", by each vertex's strongest bone."""
	dg = bpy.context.evaluated_depsgraph_get()
	out = {}
	for ob in bpy.data.objects:
		if ob.type != 'MESH' or not any(m.type == 'ARMATURE' and m.object == arm_obj for m in ob.modifiers):
			continue
		names = {g.index: g.name for g in ob.vertex_groups}
		ev = ob.evaluated_get(dg)
		me = ev.to_mesh()
		mw = ob.matrix_world
		for v, src in zip(me.vertices, ob.data.vertices):
			g = max(src.groups, key=lambda g: g.weight, default=None)
			if g is None or g.group not in names:
				continue
			bone = names[g.group]
			part, _, side = bone.partition(".")
			reg = _GROUND_REGIONS.get(part)
			if reg is None:
				continue
			if "boot" in ob.name.lower():
				reg = "boot"
			key = reg if reg == "body" else reg + "." + (side or "l")
			z = (mw @ v.co).z
			if z < out.get(key, 1e9):
				out[key] = z
		ev.to_mesh_clear()
	return out


def ground_fit(rig, clip, base, fps, idle):
	"""Authors `clip`, lifting each key's parts out of the turf (see
	GROUND_FIT_CLIPS). Returns the action."""
	arm_obj = rig.obj
	ad = arm_obj.animation_data
	length, _ = ACTION_TIMING[clip.name]
	end_frame = 1 + round(length * fps)
	action = None
	for rnd in range(GROUND_FIT_ROUNDS):
		action = author_clip(rig, clip, base, fps, idle)
		saved = (ad.action, ad.use_nla)
		ad.use_nla = False
		ad.action = action
		ad.action_slot = action.slots[0]
		moved = 0.0
		for t, spec in clip.keys:
			if isinstance(spec, Rest):
				continue
			t = min(t, length)
			f = 1 + (end_frame - 1 if t >= length - 1e-6 else t * fps)
			bpy.context.scene.frame_set(int(f), subframe=f - int(f))
			lows = _ground_lows(arm_obj)

			def need(key):
				z = lows.get(key, 1.0)
				return GROUND_FIT_MARGIN - z if z < -GROUND_FIT_TOL else 0.0
			lift = need("body")
			if lift > 0.0:
				pel = spec.setdefault("pelvis", {})
				pel["pos"] = pel.get("pos", Vector()) + P(up=lift)
				moved = max(moved, lift)
			for side in ("l", "r"):
				b = need("boot." + side)
				foot = spec.get("foot_" + side)
				if b > 0.0 and foot is not None:
					foot["pos"] = foot.get("pos", Vector()) + P(up=b)
					moved = max(moved, b)
				a = need("arm." + side)
				hand = spec.get("hand_" + side)
				if a > 0.0 and hand is not None and spec.get("hands_in") != "chest":
					spec["hand_" + side] = hand + P(up=a)
					moved = max(moved, a)
		ad.action, ad.use_nla = saved
		print("author_6thbuild_clips: ground fit %s round %d, largest lift %.3f m" % (clip.name, rnd + 1, moved))
		if moved < 0.003:
			break
	_ground_fit_frames(rig, action, end_frame)
	return action


def _ground_fit_frames(rig, action, end_frame, feet=True):
	"""Between keys the curves still dipped (Build 8's knee 88 mm under as it
	swung under the body), so every whole frame still under gets a key of
	its own on the hips (or that foot's target), lifted to contact. Also run
	on every standing clip of the motion pass, for boots that dig in."""
	arm_obj = rig.obj
	ad = arm_obj.animation_data
	saved = (ad.action, ad.use_nla)
	ad.use_nla = False
	ad.action = action
	ad.action_slot = action.slots[0]
	cb = action.layers[0].strips[0].channelbag(action.slots[0])
	fcs = {(fc.data_path, fc.array_index): fc for fc in cb.fcurves}

	def lift(bone, frame, dz):
		local = rig.rest_rot[bone].inverted() @ P(up=dz)
		for i in range(3):
			key = ('pose.bones["%s"].location' % bone, i)
			if key not in fcs:
				fcs[key] = cb.fcurves.new(data_path=key[0], index=i)
			fc = fcs[key]
			fc.keyframe_points.insert(frame, fc.evaluate(frame) + local[i], options={'FAST'})
	worst = 0.0
	for rnd in range(GROUND_FIT_ROUNDS):
		moved = 0.0
		for f in range(1, end_frame + 1):
			bpy.context.scene.frame_set(f)
			lows = _ground_lows(arm_obj)
			z = lows.get("body", 1.0)
			if z < -GROUND_FIT_TOL:
				lift("pelvis", f, GROUND_FIT_MARGIN - z)
				moved = max(moved, GROUND_FIT_MARGIN - z)
			for side in (("l", "r") if feet else ()):
				zb = lows.get("boot." + side, 1.0)
				if zb < -GROUND_FIT_TOL:
					lift("iktarget." + side, f, GROUND_FIT_MARGIN - zb)
					moved = max(moved, GROUND_FIT_MARGIN - zb)
		for fc in cb.fcurves:
			for kp in fc.keyframe_points:
				kp.interpolation = 'BEZIER'
				kp.handle_left_type = 'AUTO_CLAMPED'
				kp.handle_right_type = 'AUTO_CLAMPED'
			fc.update()
		worst = max(worst, moved)
		if moved < 0.003:
			break
	ad.action, ad.use_nla = saved
	print("author_6thbuild_clips: ground fit %s between keys, largest lift %.3f m" % (action.name, worst))


# ── Hand-authored clips (the motion pass) ──────────────────────────────
## tackle_grab/held/takedown and tackled were keyed by hand in Blender, not
## by this script, and their elbows bent 44-63 degrees off the ragdoll's
## hinge and 26 the wrong way (audit_8thbuild_motion.py); a tackle hands
## these poses straight to the ragdoll. rehinge() keeps every frame's wrist
## where it was and the elbow on the side it was, and re-solves the arm on
## the hinge with the clip's continuity, keyed on every frame. Then the
## same ground fit as the standing clips (tackle_grab's boots were 20 mm
## under the turf).
HAND_AUTHORED = ("tackle_grab", "tackle_held", "tackle_takedown", "tackled")
## The hand-keyed original is kept as "<name>_src" (export skips it: not in
## CLIP_RENAME) and every run starts again from it, so re-running doesn't
## compound. The re-solved arm is smoothed by REHINGE_SMOOTH passes of a
## 1-2-1 filter over frames: the hand keys already turned the arms fast
## where tackled rises (67 rad/s at 0.90 s), and a per-frame fit follows
## any wobble.
REHINGE_SMOOTH = 2


def _fresh_from_source(name):
	"""The clip as hand-keyed: its "_src" copy (made on the first run),
	copied back over the clip."""
	arm_obj = bpy.data.objects[ARMATURE]
	src = bpy.data.actions.get(name + "_src")
	cur = bpy.data.actions[name]
	if src is None:
		src = cur.copy()
		src.name = name + "_src"
		src.use_fake_user = True
	for track in list(arm_obj.animation_data.nla_tracks):
		if any(s.action is cur for s in track.strips):
			arm_obj.animation_data.nla_tracks.remove(track)
	bpy.data.actions.remove(cur)
	action = src.copy()
	action.name = name
	action.use_fake_user = True
	track = arm_obj.animation_data.nla_tracks.new()
	track.name = name
	track.strips.new(name, int(action.frame_range[0]), action)
	track.mute = True
	return action


def _smooth_quats(seq, passes):
	for _ in range(passes):
		out = list(seq)
		for i in range(1, len(seq) - 1):
			a = seq[i - 1].slerp(seq[i + 1], 0.5)
			out[i] = seq[i].slerp(a, 0.5)
		seq = out
	return seq


def rehinge(rig, action, fps):
	arm_obj = rig.obj
	cb = action.layers[0].strips[0].channelbag(action.slots[0])
	f0, f1 = (int(x) for x in action.frame_range)
	bones = ["upperarm.l", "lowerarm.l", "upperarm.r", "lowerarm.r"]
	frames = {}
	fit_state = {}
	for f in range(f0, f1 + 1):
		basis = {n: (v["loc"], v["rot"]) for n, v in sample_action(rig, action, f).items()}
		pose = rig.fk(basis)
		for side in ("l", "r"):
			S = pose["upperarm." + side].translation
			T = pose["hand." + side].translation
			pole = pose["lowerarm." + side].translation - S
			solve_arm(rig, basis, side, T, pole, True, fit_state)
		frames[f] = {n: basis[n][1] for n in bones}
	order = sorted(frames)
	for n in bones:
		seq = []
		for f in order:
			q = frames[f][n]
			if seq and seq[-1].dot(q) < 0.0:
				q = -q
			seq.append(q)
		for f, q in zip(order, _smooth_quats(seq, REHINGE_SMOOTH)):
			frames[f][n] = q
	for fc in list(cb.fcurves):
		if any(fc.data_path == 'pose.bones["%s"].%s' % (n, prop) for n in bones
				for prop in ("rotation_quaternion", "rotation_euler")):
			cb.fcurves.remove(fc)
	for n in bones:
		pb = arm_obj.pose.bones[n]
		quat = pb.rotation_mode == 'QUATERNION'
		path = 'pose.bones["%s"].%s' % (n, "rotation_quaternion" if quat else "rotation_euler")
		fcs = [cb.fcurves.new(data_path=path, index=i) for i in range(4 if quat else 3)]
		prev_q = prev_e = None
		for f, rots in frames.items():
			q = rots[n]
			if quat:
				if prev_q is not None and prev_q.dot(q) < 0.0:
					q = -q
				prev_q = q
				vals = q
			else:
				e = q.to_euler(pb.rotation_mode, prev_e) if prev_e is not None else q.to_euler(pb.rotation_mode)
				prev_e = e
				vals = e
			for i, fc in enumerate(fcs):
				fc.keyframe_points.insert(f, vals[i], options={'FAST'})
		for fc in fcs:
			for kp in fc.keyframe_points:
				kp.interpolation = 'BEZIER'
				kp.handle_left_type = 'AUTO_CLAMPED'
				kp.handle_right_type = 'AUTO_CLAMPED'
			fc.update()
	print("author_6thbuild_clips: re-hinged %s (%d frames)" % (action.name, f1 - f0 + 1))


CLIPS = {
	"mark_safe": clip_mark_safe,
	"mark_running": clip_mark_running,
	"mark_aggressive": clip_mark_aggressive,
	"mark_safe_miss": clip_mark_safe_miss,
	"mark_running_miss": clip_mark_running_miss,
	"kick": clip_kick,
	"handball": clip_handball,
	"bounce": clip_bounce,
	"hit_out": clip_hit_out,
	"knocked_back": clip_knocked_back,
	"smothered": clip_smothered,
	"smother_dive": clip_smother_dive,
	"tackle_sling": clip_tackle_sling,
	"carry": clip_carry,
	"getup_face_down": clip_getup_face_down,
	"getup_face_up": clip_getup_face_up,
	"getup_roll": clip_getup_roll,
}


def base_action():
	"""The action whose first frame every clip is built from (see
	BASE_ACTION_KEPT)."""
	return bpy.data.actions.get(BASE_ACTION_KEPT) or bpy.data.actions[BASE_ACTION]


def main():
	argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	save = "--no-save" not in argv
	# Clip names only: other scripts chained in the same Blender run take
	# their own arguments (an output path) from the same list.
	names = [a for a in argv if a in CLIPS]
	if not names and not any(a in HAND_AUTHORED for a in argv):
		names = list(CLIPS.keys())

	arm_obj = bpy.data.objects[ARMATURE]
	fps = bpy.context.scene.render.fps
	ad = arm_obj.animation_data
	saved_action = ad.action
	saved_mutes = {t.name: t.mute for t in ad.nla_tracks}
	# Evaluate the bare rig for calibration: no action, no NLA.
	ad.action = None
	for t in ad.nla_tracks:
		t.mute = True
	for name in FK_BONES + LEG_CONTROL_BONES:
		pb = arm_obj.pose.bones[name]
		pb.location = (0, 0, 0)
		pb.rotation_quaternion = (1, 0, 0, 0)
		pb.rotation_euler = (0, 0, 0)
	calibrate_foot_pitch(arm_obj)
	global FOOT_REST_BELOW
	foot = arm_obj.data.bones["foot.r"]
	along = foot.tail_local - foot.head_local
	FOOT_REST_BELOW = math.degrees(math.atan2(-along.z, -along.y))

	rig = Rig(arm_obj)
	base_src = base_action()
	base = sample_action(rig, base_src, base_src.frame_range[0])
	global UPGRADED
	stem = bpy.path.basename(bpy.data.filepath).rsplit(".", 1)[0]
	UPGRADED = stem in UPGRADED_FILES and IDLE_ACTION in bpy.data.actions 		and "--no-motion-pass" not in argv
	idle = None
	if UPGRADED:
		idle_src = bpy.data.actions[IDLE_ACTION]
		idle = sample_action(rig, idle_src, idle_src.frame_range[0])
	print("author_6thbuild_clips: %s, motion pass %s" % (stem, "on" if UPGRADED else "off"))
	if UPGRADED:
		ACTION_TIMING.update({n: (t, 0.0) for n, t in UPGRADED_TIMING.items()})
	for name in names:
		if name == "getup_roll" and not UPGRADED:
			continue            # Builds 6 and 7 have no roll-over
		clip = CLIPS[name]()
		if UPGRADED and name in GROUND_FIT_CLIPS:
			ground_fit(rig, clip, base, fps, idle)
		else:
			action = author_clip(rig, clip, base, fps, idle)
			if UPGRADED and clip.legs_from is None:
				# Standing clips: a boot's toe dug in (the kick's step-in 72
				# mm, so the game's foot clamp hopped the whole body).
				length, _ = ACTION_TIMING[name]
				_ground_fit_frames(rig, action, 1 + round(length * fps))

	filtered = any(a in CLIPS or a in HAND_AUTHORED for a in argv)
	if UPGRADED:
		for name in HAND_AUTHORED:
			if (filtered and name not in argv) or name not in bpy.data.actions:
				continue
			action = _fresh_from_source(name)
			rehinge(rig, action, fps)
			# tackled's seat lay 6 cm in the turf: its hips come up, but its
			# feet stay as keyed (lifting them per frame jerked them about).
			_ground_fit_frames(rig, action, int(action.frame_range[1]), feet=name != "tackled")

	ad.action = saved_action
	for t in ad.nla_tracks:
		t.mute = saved_mutes.get(t.name, True)
	if save:
		bpy.ops.wm.save_mainfile()
		print("author_6thbuild_clips: saved", bpy.data.filepath)


if __name__ == "__main__":
	main()
