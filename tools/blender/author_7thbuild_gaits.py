"""Authors Build 7's gait clips (walk, jog_fwd, run_fwd, run_fwd_l, run_fwd_r,
and the back and side gaits run_back, strafe_l, strafe_r, run_back_l,
run_back_r) from a parametric running model, as real actions on
assets/blender/7thbuild.blend's Armature (and 8thbuild.blend's: the same
script, run on that file). Build 6's clips (and its .blend) are never
touched; the builds share the skeleton but not these clips.

    blender assets/blender/7thbuild.blend --background --python tools/blender/author_7thbuild_gaits.py -- [clip ...] [--no-save]

WHY: the gait clips Build 7 inherited were authored for ~2.7 m/s (jog) and
~3.4 m/s (run) of ground under the planted foot, against the game's 4.8
and 8.4 m/s. PlayerAnimation plays them faster to keep up, but only up to a
believable cadence, so a planted foot skated 1.6 m/s at a jog and 3 m/s at
a sprint (scenes/dev/anim_audit.tscn). Their pelvis and chest never turned
(no counter-rotation), the arm swing was lopsided, the toe dipped through
the turf, and there was no walk: below a jog the feet were an idle/jog
blend sliding under a walking body.

THE MODEL: each foot's ball (the sole's contact under the toes) sweeps back
under the hip at exactly the design speed while it's down, so a played clip
plants its feet; the ankle is worked out from the ball and the foot's pitch
(heel strike, flat, heel-off rolling over the ball). Off the ground the
ankle swings forward on an arc that kicks the heel up behind at pace. Both
legs use the rig's own leg IK (iktarget, ikpole), with each knee's pole kept
in front of the knee as the foot rises (LESSONS.md: a pole left at knee
height flips a raised knee). On top: the pelvis drops through each stance
and rises through flight (walking the other way round), turns with the
swinging leg, and the chest counter-turns past it; the head undoes what's
left so it faces the way the body runs; the arms swing opposite their legs
from the shoulders, elbows bent more the faster the gait.

TIMING: every clip is one 16-frame cycle at 24 fps, the jog's length, so
PlayerAnimation's gait phase lock lines them up without stretching. That
makes each clip's design speed (what the planted foot sweeps at)
stride / (duty * cycle); PlayerAnimation's stride matching plays it at
the body's real speed over that, so a sprint's 8.4 m/s turns over ~4.8
steps a second. The left foot lands at frame 1.

GAITS below is the whole design: tune it and re-run, then export
(export_build.py) and import. Gameplay never reads these clips' shapes;
the ragdoll does read the pose a player is in when a tackle lands
(PhysicsRagdoll builds from the animated pose), so tackle_sweep.tscn on
Build 7 moves with any change here (Build 6's doesn't).

THE BACK AND SIDE GAITS (2026-12-12, run_back, strafe_l/strafe_r and the new
back diagonals run_back_l/run_back_r, which export_build.py's CLIP_RENAME
has to know): the same model with the toes' heading split from the travel
direction. A
backpedal travels along +axis = backwards while the toes still point forward,
a strafe travels sideways with them (nearly) forward, so the ankle is no
longer `ball - BALL*cos(pitch)` along the axis but `ball - hd*BALL*cos(pitch)`
where hd = cos(heading - travel): +1 for a forward run (the toes lead), -1
for a backpedal (they trail: the ankle sits a foot BEHIND the toe tip, which
is what keeps a backpedal's contact on the toes, under the hips, instead of
a stride reaching in front of them), ~0 for a strafe. A gait that gives a
"heading" key takes this path; the forward gaits and their diagonals never do,
and re-author exactly as they were. These clips existed already, inherited from
Build 6, and their planted foot swept 1.1 m/s under a body doing 3-4 m/s, so
the sole skated at the body's own speed (anim_audit slip 3.2-4.0 m/s, the
worst rows of the 2026-12-12 audit). Their design speeds (2.2-2.9 m/s) are set
so that, laid out at their own speed in the blend space and played up to
LOCO_SIDE_MAX_RATE faster, they reach the body's speed: see
Tuning.LOCO_SIDE_GAITS and docs/MOTOR_CONTROL_AUDIT.md section 9. `slope` (the
foot's speed over the turf at touchdown and lift-off, as a share of its stance
speed) and `lift` (how much sooner than the swing's own arc the foot rises) keep
the sole from being dragged along the turf at either end of a step; `yaw` and
`heading` turn the pelvis and the toes as a side shuffle does.

--check prints what the game will see, from the rig's own IK (not the targets
this script asks for): the planted foot's sweep under the hips as
PlayerAnimation._measure_stride reads it, how far each ankle gets from the
hips fore-aft and sideways, the knee and hip angles against the ragdoll's
joint stops, and whether the leg ever has to stretch past its length.
"""

import math
import os
import re
import sys

import bpy
from mathutils import Quaternion, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import author_6thbuild_clips as A  # noqa: E402  (the rig helpers: IK, keying, frames)

FRAMES = 16          # one cycle; the jog's length, so phase lock never stretches
## The stance foot's contact point, m from the ankle along the foot: the
## toe tip. The foot is one rigid bone (no toe bone), so a heel-off that
## rolled over the ball of the foot sank the toe 6 cm into the turf and
## slid it; rolling over the toe tip keeps the whole boot above ground.
BALL = 0.30
REST_ANKLE_Z = 0.082

## name -> parameters. stride: how far the ball sweeps back under the hip
## while down (m); duty: share of the cycle each foot is down; back: where
## the ball leaves the ground, metres behind the hip (set by the leg's
## reach with the heel up); pelvis: drop below the rest pose and the bob
## either way (m); swing: ankle lift at the top of the swing (m) and
## where in the swing it peaks (0-1); strike / off: the foot's angle below
## horizontal at touchdown and lift-off (deg; the rest foot is 10);
## track: feet's distance either side of the midline; turn: pelvis turn
## with the swinging leg (deg), chest counter-turns this much past
## straight; lean: forward tilt of pelvis and torso (deg); arms: hand
## range fore-aft from the shoulder (m back, m forward), hand height at
## the back and front (m below the shoulder), elbow pole; toe_up: how
## far into the swing the toe starts to lift (a walk clears the turf at
## once, a sprint's heel kick keeps the toe pointed); travel: the
## direction the body is running relative to its facing (deg, + = to the
## character's left), for the diagonals.
## Every pose stays inside PhysicsRagdoll.BODIES' joint limits (hip 30 deg
## back / 65 forward, arm 75 swing): a tackle can land on any frame, and
## the ragdoll starts from the animated pose. The first cut of these gaits
## went 50 deg back at the hip and started tackle_sweep's falls at 100
## rad/s; contact is short (duty) instead, as a sprinter's is.
GAITS = {
	"walk": {"stride": 0.99, "duty": 0.58, "back": 0.30, "pelvis": (0.040, -0.014), "swing": (0.12, 0.30), "toe_up": 0.0,
		"strike": -8.0, "off": 42.0, "track": 0.135, "turn": 6.0, "counter": 9.0, "lean": 2.0,
		"arms": (0.16, 0.16, 0.56, 0.54), "elbow": 0.35, "travel": 0.0},
	"jog_fwd": {"stride": 0.77, "duty": 0.24, "back": 0.27, "pelvis": (0.045, 0.022), "swing": (0.25, 0.38), "toe_up": 0.25,
		"strike": -2.0, "off": 44.0, "track": 0.125, "turn": 8.0, "counter": 12.0, "lean": 5.0,
		"arms": (0.20, 0.24, 0.40, 0.30), "elbow": 0.8, "travel": 0.0},
	"run_fwd": {"stride": 0.70, "duty": 0.20, "back": 0.28, "pelvis": (0.055, 0.026), "swing": (0.30, 0.34), "toe_up": 0.35,
		"strike": 20.0, "off": 46.0, "track": 0.115, "turn": 10.0, "counter": 15.0, "lean": 9.0,
		"arms": (0.24, 0.26, 0.38, 0.16), "elbow": 1.0, "travel": 0.0},
}
## The run diagonals: the sprint, running 45 deg off the facing, the pelvis
## turned 40% of the way toward where it's going. run_fwd_l runs to the
## character's left (blend point (-0.75, 0.75)).
DIAGONALS = {"run_fwd_l": ("run_fwd", 45.0), "run_fwd_r": ("run_fwd", -45.0)}

## The back and side gaits. Keys beyond the forward gaits': travel (deg off
## the facing, + = left: 180 backwards), heading (deg, the toes' direction
## off the facing), yaw (deg the pelvis turns toward the travel direction),
## fwd_sign (-1 where the swing of arms and pelvis follows the ankle that is
## furthest BACK along the axis, i.e. forward on the body, as in a backpedal),
## line_sign (-1 puts each foot's line on its own side of the body whatever
## the travel direction; +1, the forward gaits' rule, puts it on the side of
## the travel direction, which for a strafe staggers the feet fore and aft
## so they pass each other).
## slope: the swing leaves and lands at this share of the stance's foot speed (the
## forward gaits' 0.75; 1.0 lands the foot with no speed over the turf, which a
## strafe can afford and a backpedal pays for in a foot flung forward as it
## lifts); lift: how much sooner than the swing's own arc the foot rises, so the
## sole isn't dragged along the turf at lift-off (anim_audit counts that as slip).
## stride/back here are the TOE TIP's: a backpedal's ankle is a foot behind it.
## Design speed is stride / (duty * cycle), the same rule as the forward gaits.
SIDE_GAITS = {
	# Short quick steps on the toes, hips low, chest over the knees. The toe
	# tip lands just behind the hips and the ankle ~35 cm behind them; it
	# leaves ~15 cm in front (the overshoot as the foot lifts included),
	# never the half metre in front a forward stride would.
	"run_back": {"travel": 180.0, "heading": 0.0, "yaw": 0.0, "fwd_sign": -1.0, "line_sign": -1.0, "slope": 0.8, "lift": 1.6,
		"stride": 0.38, "duty": 0.26, "back": 0.34, "pelvis": (0.045, 0.016), "swing": (0.14, 0.45), "toe_up": 0.6,
		"strike": 22.0, "off": 34.0, "track": 0.14, "turn": 4.0, "counter": 7.0, "lean": 8.0,
		"arms": (0.15, 0.17, 0.46, 0.34), "elbow": 0.9},
	# Running sideways to the character's left with the chest still facing
	# forward; strafe_r is its mirror. The hips sit ~10 cm low so the legs can
	# reach 0.45 m either side of the midline.
	"strafe_l": {"travel": 90.0, "heading": 12.0, "yaw": 6.0, "fwd_sign": 1.0, "line_sign": 1.0, "slope": 1.0, "lift": 1.6,
		"stride": 0.60, "duty": 0.30, "back": 0.30, "pelvis": (0.12, 0.016), "swing": (0.14, 0.45), "toe_up": 0.5,
		"strike": 12.0, "off": 26.0, "track": 0.14, "turn": 3.0, "counter": 5.0, "lean": 5.0,
		"arms": (0.10, 0.12, 0.46, 0.40), "elbow": 0.8},
	"strafe_r": {"travel": -90.0, "heading": -12.0, "yaw": -6.0, "fwd_sign": 1.0, "line_sign": 1.0, "slope": 1.0, "lift": 1.6,
		"stride": 0.60, "duty": 0.30, "back": 0.30, "pelvis": (0.12, 0.016), "swing": (0.14, 0.45), "toe_up": 0.5,
		"strike": 12.0, "off": 26.0, "track": 0.14, "turn": 3.0, "counter": 5.0, "lean": 5.0,
		"arms": (0.10, 0.12, 0.46, 0.40), "elbow": 0.8},
	# The back diagonals, travelling 45 deg off straight back: the feet cross
	# the body's midline each step (the stance sweeps from behind-left to
	# in front-right of the hips), so the toes turn 25 deg toward the travel
	# side to keep the soles flat on the line they sweep. Without these a
	# back diagonal was a half-and-half blend of run_back and a strafe, whose
	# feet sweep along two different lines and get nowhere near the body's
	# speed along either.
	"run_back_l": {"travel": 135.0, "heading": 25.0, "yaw": 3.0, "fwd_sign": -1.0, "line_sign": -1.0, "slope": 1.0, "lift": 1.6,
		"stride": 0.49, "duty": 0.26, "back": 0.30, "pelvis": (0.10, 0.016), "swing": (0.12, 0.45), "toe_up": 0.55,
		"strike": 18.0, "off": 30.0, "track": 0.14, "turn": 4.0, "counter": 6.0, "lean": 7.0,
		"arms": (0.12, 0.14, 0.46, 0.37), "elbow": 0.85},
	"run_back_r": {"travel": -135.0, "heading": -25.0, "yaw": -3.0, "fwd_sign": -1.0, "line_sign": -1.0, "slope": 1.0, "lift": 1.6,
		"stride": 0.49, "duty": 0.26, "back": 0.30, "pelvis": (0.10, 0.016), "swing": (0.12, 0.45), "toe_up": 0.55,
		"strike": 18.0, "off": 30.0, "track": 0.14, "turn": 4.0, "counter": 6.0, "lean": 7.0,
		"arms": (0.12, 0.14, 0.46, 0.37), "elbow": 0.85},
}
GAITS.update(SIDE_GAITS)

## Build 8 only (2026-12-15): the walk's arms. GAITS' walk puts the wrist
## 0.54-0.56 m below the shoulder with the elbow pole out and back; on this
## rig the arm reaches 0.65 m, so the elbow bent ~55 deg and flared, and with
## the hands drawn in under the shoulder the walk read as hands-on-hips
## (MOTOR_CONTROL_AUDIT.md section 8c, 12). A walking arm hangs by the side
## and swings from the shoulder, more in front than behind, the elbow bending
## more as the hand comes forward (about 30-45 deg here). Keys: any GAITS key;
## elbow_pole (left, fwd, up) replaces the shared out-back-down pole (tried on
## the walk and dropped, section 12d). Hand heights within 1-2 cm of these flip
## chaotic tackle rows, so re-check scenario_batch after any change. Applied only when the open file is 8thbuild.blend, so
## a re-run on 7thbuild.blend re-authors Build 7's walk exactly as it was
## (the user's call: Build 7 is left alone).
BUILD_OVERRIDES = {
	"8": {
		"walk": {"arms": (0.16, 0.23, 0.61, 0.56), "elbow": 0.15},
	},
}


def apply_build_overrides():
	m = re.match(r"(\d)thbuild", os.path.basename(bpy.data.filepath))
	if not m:
		return
	for name, keys in BUILD_OVERRIDES.get(m.group(1), {}).items():
		GAITS[name] = dict(GAITS[name], **keys)
		print("author_7thbuild_gaits: build %s override for %s: %s" % (m.group(1), name, keys))


def smooth(t):
	t = max(0.0, min(1.0, t))
	return t * t * (3.0 - 2.0 * t)


def lerp(a, b, t):
	return a + (b - a) * t


def foot_state(g, phi):
	"""Ball position along the travel axis (m, + ahead of the hip), ankle
	height and foot angle below horizontal for one foot at cycle phase phi
	(0 = touchdown). Stance: the ball moves back linearly at the design
	speed. Swing: the ankle arcs forward."""
	d = g["duty"]
	front = g["stride"] - g["back"]
	back = -g["back"]
	hd = foot_hd(g)
	if phi < d:
		s = phi / d
		ball = lerp(front, back, s)
		# Heel strike rolls to flat over the first 20%, heel-off from 55%.
		if s < 0.2:
			ang = lerp(g["strike"], 10.0, smooth(s / 0.2))
		elif s > 0.55:
			ang = lerp(10.0, g["off"], smooth((s - 0.55) / 0.45))
		else:
			ang = 10.0
		ankle = ankle_from_ball(ball, ang, hd)
		return ankle, ang, True
	s = (phi - d) / (1.0 - d)
	lo = ankle_from_ball(back, g["off"], hd)
	td = ankle_from_ball(front, g["strike"], hd)
	# The foot leaves and lands still on the turf: it keeps sweeping back
	# at the stance speed as it lifts, turns forward (heel recovery, then
	# the knee drives it through), and is sweeping back again as it lands.
	# A cubic with those end velocities; stopping dead under the hip as the
	# swing began skated the toe forward at full body speed (the audit).
	peak = g["swing"][1]
	# 75% of the stance speed: the full speed overshot the touchdown point
	# mid-swing and took the thigh past the ragdoll's 65 deg hip stop.
	m = -g.get("slope", 0.75) * g["stride"] / g["duty"] * (1.0 - d)   # d x / d s
	h00, h10 = 2 * s ** 3 - 3 * s ** 2 + 1, s ** 3 - 2 * s ** 2 + s
	h01, h11 = -2 * s ** 3 + 3 * s ** 2, s ** 3 - s ** 2
	x = h00 * lo[0] + h10 * m + h01 * td[0] + h11 * m
	base_z = lerp(lo[1], td[1], s)
	arc = smooth(s * g.get("lift", 1.0) / peak) * (1.0 - smooth((s - 0.62) / 0.38) * 1.0)
	arc *= lerp(1.0, 0.8, smooth((s - peak) / (0.62 - peak)))
	z = base_z + g["swing"][0] * arc
	# Toe down as it leaves, toe up as it lands.
	up = g["toe_up"]
	ang = lerp(g["off"], g["strike"], smooth((s - up) / (0.95 - up)))
	return (x, z), ang, False


def foot_hd(g):
	"""How far the toes lead the travel direction: cos(heading - travel).
	+1 running forwards (the ankle trails the toe tip along the travel axis),
	-1 backpedalling (it leads it), ~0 strafing. A gait without a "heading"
	key is a forward run and takes the exact arithmetic it always did."""
	if "heading" not in g:
		return 1.0
	return math.cos(math.radians(g["heading"] - g["travel"]))


def ankle_from_ball(ball, ang, hd=1.0):
	"""Ankle (along-travel offset, height) for the ball at `ball` on the
	turf with the foot `ang` deg below horizontal; `hd` is foot_hd()."""
	a = math.radians(ang)
	ball_z = REST_ANKLE_Z - BALL * math.sin(math.radians(10.0))
	if ang < 10.0:
		# Toe up at heel strike: the heel is the contact, so the ankle sits
		# at its rest height and the ball rises.
		return (ball - hd * BALL * math.cos(a), REST_ANKLE_Z)
	return (ball - hd * BALL * math.cos(a), ball_z + BALL * math.sin(a))


def forwardness(g, phi):
	"""-1 (foot furthest back) .. +1 (furthest forward), smooth round the
	cycle: what the arms and pelvis turn follow."""
	(x, _), _, _ = foot_state(g, phi)
	if "heading" in g:
		# The ankle's own extremes over the cycle (they aren't the toe tip's
		# once the toes don't lead), signed so that +1 is forward ON THE BODY.
		lo, hi = ankle_range(g)
		return g.get("fwd_sign", 1.0) * max(-1.0, min(1.0, 2.0 * (x - lo) / (hi - lo) - 1.0))
	front = g["stride"] - g["back"]
	back = -g["back"] - BALL
	return max(-1.0, min(1.0, 2.0 * (x - back) / (front - back) - 1.0))


def ankle_range(g):
	"""(lowest, highest) ankle position along the travel axis over a cycle."""
	if "_range" not in g:
		xs = [foot_state(g, i / 96.0)[0][0] for i in range(96)]
		g["_range"] = (min(xs), max(xs))
	return g["_range"]


def leg_ik(rig, basis, side, ankle, ang, turn, yaw_last=False):
	"""Keys one leg: iktarget on the ankle with the foot's pitch, ikpole in
	front of the knee in the leg's own plane. The forward gaits' diagonals
	pitch the foot about the world's lateral axis AFTER yawing it (a foot
	turned 22 deg then lists a few degrees sideways); the back and side gaits
	(yaw_last) pitch it first and yaw the pitched foot, so it points where
	`turn` says at the pitch `ang` says."""
	pose = rig.fk(basis)
	H = pose["upperleg." + side].translation
	L1 = (rig.rest["lowerleg." + side].translation - rig.rest["upperleg." + side].translation).length
	L2 = (rig.rest["foot." + side].translation - rig.rest["lowerleg." + side].translation).length
	to_a = ankle - H
	d = max(abs(L1 - L2) + 0.02, min(L1 + L2 - 0.003, to_a.length))
	u = to_a.normalized()
	fwd = A.P(0, 1, 0)
	v = fwd - u * fwd.dot(u)
	if v.length < 1e-4:
		v = A.P(0, 0, 1)
	v.normalize()
	a = (L1 * L1 - L2 * L2 + d * d) / (2.0 * d)
	h = math.sqrt(max(L1 * L1 - a * a, 0.0))
	K = H + u * a + v * h
	pole = K + v * 0.8
	target, pole_name = "iktarget." + side, "ikpole." + side
	pitch = (ang - A.FOOT_REST_BELOW) * A.FOOT_PITCH_SIGN
	if yaw_last:
		q = A.rot((0, 0, 1), turn) @ A.rot((1, 0, 0), pitch)
	else:
		q = A.rot((1, 0, 0), pitch) @ A.rot((0, 0, 1), turn)
	basis[target] = (rig.rest_rot[target].inverted() @ (ankle - rig.rest[target].translation), q)
	basis[pole_name] = (rig.rest_rot[pole_name].inverted() @ (pole - rig.rest[pole_name].translation),
		basis[pole_name][1])


def pose_spec(rig, g, phi, travel):
	"""The spec for build_basis at cycle phase phi, plus the two feet."""
	phases = {"l": phi % 1.0, "r": (phi + 0.5) % 1.0}
	fl = forwardness(g, phases["l"])
	fr = forwardness(g, phases["r"])
	walk = g["duty"] > 0.5
	# Pelvis height: running drops through each stance (lowest mid-stance),
	# walking vaults over it (highest mid-stance).
	mid = g["duty"] * 0.5
	wave = math.cos(4.0 * math.pi * (phi - mid))   # 1 at each mid-stance
	drop, bob = g["pelvis"]
	z = -drop + abs(bob) * wave if walk else -drop - bob * wave
	# Pelvis turns with the swinging leg (left leg forward -> faces right),
	# the chest counter-turns past straight, the head faces the run.
	turn = -g["turn"] * 0.5 * (fl - fr)
	turn_travel = g.get("yaw", 0.4 * travel)
	counter = g["counter"] * 0.5 * (fl - fr)   # the chest turns against the pelvis
	sway = 0.012 * (fl - fr) * (0.5 if not walk else 1.0)
	spec = {
		# The forward tilt is all in the spine: tilting the pelvis took the
		# trailing thigh past the ragdoll's 30 deg hip stop, and a tackle
		# landing mid-stride snapped it there (tackle_sweep, Build 7).
		"pelvis": {"pos": A.P(sway, 0.0, z), "rot": A.lean(turn=turn + turn_travel)},
		"spine1": A.lean(fwd=g["lean"] * 0.5, turn=(counter - turn) * 0.5 - turn_travel * 0.3),
		"spine2": A.lean(fwd=g["lean"] * 0.5, turn=(counter - turn) * 0.5 - turn_travel * 0.3),
		"head": A.lean(fwd=-g["lean"] * 0.9, turn=-counter - turn_travel * 0.4),
		"hands_in": "chest",
		# Elbows bend about the ragdoll's hinge (author_6thbuild_clips.solve_arm).
		"elbow_hinge": True,
	}
	# Arms: each swings opposite its own leg, from the shoulder, in the
	# chest's frame; elbows bend more as the hand comes forward.
	back_r, fwd_r, low, high = g["arms"]
	for side, f in (("l", fr), ("r", fl)):
		k = (f + 1.0) * 0.5
		sx = 1.0 if side == "l" else -1.0
		reach_fwd = lerp(-back_r, fwd_r, k)
		down = lerp(low, high, k)
		inward = lerp(0.02, 0.10, k) * g["elbow"]
		spec["hand_" + side] = A.P(sx * (0.02 - inward), reach_fwd, -down)
		pole = g.get("elbow_pole", (0.35, -0.6, -0.8))
		spec["elbow_" + side] = A.P(sx * pole[0], pole[1], pole[2])
	clav = 3.0 * (fl - fr) * 0.5
	spec["clav_l"] = A.clav(lift=1.0, fwd=-clav)
	spec["clav_r"] = A.mirror_q(A.clav(lift=1.0, fwd=clav))
	return spec, phases


def author_gait(rig, base, name, g, travel=0.0, fps=24):
	arm_obj = rig.obj
	old = bpy.data.actions.get(name)
	if old is not None:
		for track in list(arm_obj.animation_data.nla_tracks):
			if any(s.action is old for s in track.strips):
				arm_obj.animation_data.nla_tracks.remove(track)
		bpy.data.actions.remove(old)
	action = bpy.data.actions.new(name)
	action.use_fake_user = True
	keyer = A.Keyer(rig, action, fps)
	tr = math.radians(travel)
	axis = Vector((math.sin(tr), -math.cos(tr), 0.0))   # travel, armature space (left +X, forward -Y)
	for f in range(FRAMES + 1):
		phi = (f % FRAMES) / FRAMES
		spec, phases = pose_spec(rig, g, phi, travel)
		basis, _ = A.build_basis(rig, base, spec)
		pose = rig.fk(basis)
		for side in ("l", "r"):
			(x, z), ang, _ = foot_state(g, phases[side])
			sx = 1.0 if side == "l" else -1.0
			# The feet run on two lines either side of the hips' midline.
			mid = (pose["upperleg.l"].translation + pose["upperleg.r"].translation) * 0.5
			lateral = Vector((-axis.y, axis.x, 0.0)) * sx * g.get("line_sign", 1.0)   # left of travel for the left foot
			ankle = Vector((mid.x, mid.y, 0.0)) + lateral * g["track"] + axis * x
			ankle.z = z
			# Rest ankles sit 2.4 cm behind the hip line.
			ankle += A.P(0, -0.024, 0)
			leg_ik(rig, basis, side, ankle, ang, g.get("heading", travel * 0.5), "heading" in g)
		for bone in A.FK_BONES + A.LEG_CONTROL_BONES:
			loc, q = basis[bone]
			keyer.key(1 + f, bone, loc=loc if bone == "pelvis" or bone.startswith("ik") else None, q=q)
	keyer.finish()
	track = arm_obj.animation_data.nla_tracks.new()
	track.name = name
	track.strips.new(name, 1, action)
	track.mute = True
	cycle = FRAMES / fps
	speed = g["stride"] / (g["duty"] * cycle)
	print("author_7thbuild_gaits: %-10s %d frames (%.3f s), design speed %.2f m/s, %.2f steps/s as authored" % (
		name, FRAMES, cycle, speed, 2.0 / cycle))
	return action


CHECK_SUBSTEPS = 4
## How far above its lowest point an ankle still counts as planted: the same
## number PlayerAnimation._measure_stride uses (STRIDE_PLANT_TOLERANCE).
PLANT_TOLERANCE = 0.03
## The sole as points along the foot bone (heel, ball, toe) and how high each
## rides above the turf when the boot lies flat: the same three points
## anim_audit and FootPlanter use. The bone's own tail is 3 cm past the toe.
SOLE_POINTS = (-0.02, 0.22, 0.30)
SOLE_LIFT = (0.07, 0.035, 0.028)


def check_clip(rig, action, name, g, trace=False):
	"""Plays the finished action through the rig's own leg IK and prints what
	the game will read off it. The same measurement as _measure_stride (the
	ankle's sweep under the hips while it is within PLANT_TOLERANCE of its
	lowest point), plus the numbers that decide whether the pose is
	possible: how far the ankles get from the hips, how bent the knees get,
	the thigh against the ragdoll's hip stops (65 deg forward, 30 back; the
	swing limit sideways is 45), and whether the IK ever has to stretch."""
	arm = rig.obj
	ad = arm.animation_data
	ad.action = action
	if len(action.slots):
		ad.action_slot = action.slots[0]
	scene = bpy.context.scene
	pb = arm.pose.bones
	n = FRAMES * CHECK_SUBSTEPS
	dt = (FRAMES / scene.render.fps) / n
	samples = []
	for i in range(n):
		scene.frame_set(1 + i // CHECK_SUBSTEPS, subframe=(i % CHECK_SUBSTEPS) / CHECK_SUBSTEPS)
		bpy.context.view_layer.update()
		row = {"hip": pb["pelvis"].head.copy()}
		for side in ("l", "r"):
			row["hj" + side] = pb["upperleg." + side].head.copy()
			row["knee" + side] = pb["lowerleg." + side].head.copy()
			row["ank" + side] = pb["foot." + side].head.copy()
			row["toe" + side] = pb["foot." + side].tail.copy()
			axis_dir = (pb["foot." + side].tail - pb["foot." + side].head).normalized()
			pts = [pb["foot." + side].head + axis_dir * t for t in SOLE_POINTS]
			row["pts" + side] = pts
			row["sole" + side] = [pt.z - lift for pt, lift in zip(pts, SOLE_LIFT)]
		samples.append(row)
	L1 = (rig.rest["lowerleg.l"].translation - rig.rest["upperleg.l"].translation).length
	L2 = (rig.rest["foot.l"].translation - rig.rest["lowerleg.l"].translation).length
	swept = 0.0
	planted = 0.0
	stats = {"fwd": [], "left": [], "knee": [], "sag": [], "lat": [], "reach": [], "toe": [], "hipz": []}
	for side in ("l", "r"):
		lowest = min(r["ank" + side].z for r in samples)
		for i in range(n):
			a, b = samples[i], samples[(i + 1) % n]
			rel_a = a["ank" + side] - a["hip"]
			rel_b = b["ank" + side] - b["hip"]
			if a["ank" + side].z <= lowest + PLANT_TOLERANCE and b["ank" + side].z <= lowest + PLANT_TOLERANCE:
				swept += math.hypot(rel_b.x - rel_a.x, rel_b.y - rel_a.y)
				planted += dt
			stats["fwd"].append(-rel_a.y)
			stats["left"].append(rel_a.x * (1.0 if side == "l" else -1.0))
			thigh = a["knee" + side] - a["hj" + side]
			shin = a["ank" + side] - a["knee" + side]
			stats["knee"].append(180.0 - math.degrees((-thigh).angle(shin, 0.0)))
			stats["sag"].append(math.degrees(math.atan2(-thigh.y, -thigh.z)))
			stats["lat"].append(math.degrees(math.atan2(thigh.x * (1.0 if side == "l" else -1.0), -thigh.z)))
			stats["reach"].append((a["ank" + side] - a["hj" + side]).length / (L1 + L2))
			stats["toe"].append(min(a["sole" + side]))
		stats["hipz"] += [r["hip"].z for r in samples]
	cycle = FRAMES / scene.render.fps
	speed = swept / planted if planted > 0.0 else 0.0
	# What the audit judges: the lowest of heel, ball and toe while it is within
	# 1.5 cm of the turf, and how fast THAT point moves under the hips. A body
	# moving at the gait's speed leaves it standing still when this equals it.
	axis = Vector((math.sin(math.radians(g["travel"])), -math.cos(math.radians(g["travel"])), 0.0))
	along = []
	across = []
	dug = 0.0
	for side in ("l", "r"):
		for i in range(n):
			a, b = samples[i], samples[(i + 1) % n]
			lows = [(c, k) for k, c in enumerate(a["sole" + side])]
			clear, k = min(lows)
			dug = min(dug, clear)
			if clear > 0.015:
				continue
			rel = (b["pts" + side][k] - b["hip"]) - (a["pts" + side][k] - a["hip"])
			rate = rel / dt
			along.append(-rate.dot(axis))   # the foot goes back under the hips as the body goes ahead
			across.append(rate.dot(Vector((-axis.y, axis.x, 0.0))))
			if trace:
				print("SOLE %-9s f%5.2f %s pt%d clear %+.3f sweep %+.2f" % (
					name, 1 + i / CHECK_SUBSTEPS, side, k, clear, along[-1]))
	if along:
		along.sort()
		mean = sum(along) / len(along)
		print("CHECK %-9s contact sweep along the travel axis: mean %.2f m/s (p10 %.2f, p90 %.2f), across %+.2f, %d samples; deepest sole point %+.3f m" % (
			name, mean, along[len(along) // 10], along[(len(along) * 9) // 10], sum(across) / len(across), len(along), dug))
	def rng(key, fmt="%+.2f"):
		return (fmt + " .. " + fmt) % (min(stats[key]), max(stats[key]))
	print("CHECK %-9s sweep %.2f m/s as the game measures it (design %.2f), planted %.0f%% of the cycle over both feet, %.2f steps/s" % (
		name, speed, g["stride"] / (g["duty"] * cycle), 100.0 * planted / (2.0 * n * dt), 2.0 / cycle))
	print("CHECK %-9s ankle fore-aft of hips %s m, outward %s m, lowest sole point %+.3f m above flat, pelvis z %s" % (
		name, rng("fwd"), rng("left"), min(stats["toe"]), rng("hipz", "%.3f")))
	print("CHECK %-9s knee flexion %s deg, thigh fore-aft %s (stops +65/-30), thigh outward %s (stop 45), leg reach max %.3f" % (
		name, rng("knee", "%.0f"), rng("sag", "%+.0f"), rng("lat", "%+.0f"), max(stats["reach"])))
	if trace:
		for i in range(0, n, CHECK_SUBSTEPS // 2):
			r = samples[i]
			def ank(side):
				d = r["ank" + side] - r["hip"]
				return "(%+.2f %+.2f %.2f)" % (-d.y, d.x, d.z)
			print("TRACE %-9s f%4.1f  L ankle %s  R ankle %s  pelvis z %.3f  toe z %.3f/%.3f" % (
				name, 1 + i / CHECK_SUBSTEPS, ank("l"), ank("r"), r["hip"].z, r["toel"].z, r["toer"].z))
	return {"speed": speed, "contact": (sum(along) / len(along), along[len(along) // 10], along[(len(along) * 9) // 10]) if along else (0.0, 0.0, 0.0),
		"dug": dug, "fwd": (min(stats["fwd"]), max(stats["fwd"])), "left": (min(stats["left"]), max(stats["left"])),
		"knee": (min(stats["knee"]), max(stats["knee"])), "sag": (min(stats["sag"]), max(stats["sag"])),
		"lat": (min(stats["lat"]), max(stats["lat"])), "reach": max(stats["reach"]),
		"pelvis": (min(stats["hipz"]), max(stats["hipz"]))}


def main():
	argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	save = "--no-save" not in argv
	# Other scripts chained in the same Blender run may pass their own args.
	names = [a for a in argv if a in GAITS or a in DIAGONALS] or list(GAITS) + list(DIAGONALS)
	check = "--check" in argv or "--trace" in argv
	apply_build_overrides()
	arm_obj = bpy.data.objects[A.ARMATURE]
	fps = bpy.context.scene.render.fps
	ad = arm_obj.animation_data
	saved_action = ad.action
	saved_mutes = {t.name: t.mute for t in ad.nla_tracks}
	ad.action = None
	for t in ad.nla_tracks:
		t.mute = True
	for name in A.FK_BONES + A.LEG_CONTROL_BONES:
		pb = arm_obj.pose.bones[name]
		pb.location = (0, 0, 0)
		pb.rotation_quaternion = (1, 0, 0, 0)
		pb.rotation_euler = (0, 0, 0)
	A.calibrate_foot_pitch(arm_obj)
	foot = arm_obj.data.bones["foot.r"]
	along = foot.tail_local - foot.head_local
	A.FOOT_REST_BELOW = math.degrees(math.atan2(-along.z, -along.y))
	rig = A.Rig(arm_obj)
	# The inherited idle (idle_base once author_7thbuild_idle.py has run).
	base_src = A.base_action()
	base = A.sample_action(rig, base_src, base_src.frame_range[0])
	for name in names:
		if name in GAITS:
			action = author_gait(rig, base, name, GAITS[name], GAITS[name].get("travel", 0.0), fps)
			if check:
				check_clip(rig, action, name, GAITS[name], "--trace" in argv)
		elif name in DIAGONALS:
			src, travel = DIAGONALS[name]
			action = author_gait(rig, base, name, GAITS[src], travel, fps)
			if check:
				check_clip(rig, action, name, GAITS[src], "--trace" in argv)
	ad.action = saved_action
	for t in ad.nla_tracks:
		t.mute = saved_mutes.get(t.name, True)
	if save:
		bpy.ops.wm.save_mainfile()
		print("author_7thbuild_gaits: saved", bpy.data.filepath)


if __name__ == "__main__":
	main()
