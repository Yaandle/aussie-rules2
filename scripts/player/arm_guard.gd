class_name ArmGuard
extends RefCounted
## Keeps a forearm or hand out of the trunk on the pose the game draws
## (Tuning.ARM_GUARD, models in ARM_GUARD_MODELS: Build 9). Cosmetic only:
## nothing in gameplay reads the arms' pose.
##
## Why (docs/BUILD9_MODEL.md, "Arm clearance"): Build 9's clips were re-keyed
## so no clip puts an arm inside the body (fix_9thbuild_arm_clearance.py), but
## the game draws more than single clips. The locomotion blend space mixes
## clips that hold the arms differently at the same moment of the stride (a
## jog's hand in front of the hip where a side-step's is behind it), and half
## way between them the hand goes through the hip: a weave had it 64 mm in on
## a third of its frames. The braking posture tips the trunk back and swings
## the arms forward over the hips (51 mm). Measured with
## scenes/dev/arm_clearance.tscn, which skins the game's mesh.
##
## How: the trunk is the generator's own rings (build_9thbuild_mesh.py's
## TRUNK, the outer surface: the guernsey's hem over the shorts), a
## superellipse per height in the rest frame of the bone that carries it
## (Hips below the Spine's root, Spine below the Chest's, then Chest). Each
## arm's elbow, forearm, wrist and hand are tested as spheres against it,
## taken into that bone's rest frame. A point inside is pushed straight out
## (from the ring's centre) to the surface plus MARGIN, by turning the upper
## arm about the shoulder by the cheapest turn that does it, as the clip fix
## chooses: a swivel about the shoulder-wrist line (the elbow comes off the
## hip, the hand stays), a fore-aft swing, a twist about the upper arm, a lift
## out sideways, or the least turn. Carrying the ball, only the swivel: the
## hands stay on it. The turn is eased from frame to frame (see apply()).
##
## Cost (2026-12-31): recording highlights animates all 36 every frame, and this
## pass was 14.8 ms of that. It now reads the three trunk bones' poses once a
## call (turning an arm doesn't move them), throws out a sphere too far to the
## side or front without working out its ring, and doesn't look a second time at
## an arm that was clear and has no eased turn left. Its arithmetic is otherwise
## in the order it was: the pose it leaves starts the tackle ragdolls, and a
## last-bit difference there changes how a body falls (ragdoll_joint_check).

## Rings, bottom to top, in the skeleton's rest space (metres; front is +Z):
## [height, half width, front depth, back depth, centre z, squareness].
## From build_9thbuild_mesh.py's TRUNK (Blender x, y, z -> x, z, -y) taking
## the outermost surface at each height (the hem hangs over the shorts).
const TRUNKS := {
	"9thbuild": [
		[1.000, 0.244, 0.122, 0.140, -0.008, 2.4],
		[1.045, 0.242, 0.124, 0.146, -0.008, 2.5],
		[1.072, 0.238, 0.160, 0.164, -0.006, 2.8],
		[1.150, 0.228, 0.158, 0.160, -0.004, 2.8],
		[1.250, 0.214, 0.155, 0.152, 0.000, 2.7],
		[1.360, 0.208, 0.158, 0.150, 0.004, 2.7],
		[1.460, 0.211, 0.163, 0.150, 0.006, 2.7],
		[1.555, 0.214, 0.162, 0.150, 0.006, 2.8],
		[1.640, 0.212, 0.154, 0.148, 0.004, 2.9],
	],
	## Build 10, measured off its mesh (tools/blender/measure_10thbuild.py):
	## a narrower waist under a broader chest. The top ring is drawn in to the
	## trapezius: above it the width is the shoulder joints themselves.
	"10thbuild": [
		[1.000, 0.215, 0.116, 0.116, -0.010, 2.6],
		[1.045, 0.194, 0.117, 0.117, -0.023, 2.6],
		[1.085, 0.179, 0.120, 0.120, -0.022, 2.6],
		[1.150, 0.184, 0.120, 0.120, -0.013, 2.6],
		[1.250, 0.162, 0.112, 0.112, 0.000, 2.6],
		[1.360, 0.154, 0.112, 0.112, -0.003, 2.6],
		[1.460, 0.185, 0.115, 0.115, -0.008, 2.6],
		[1.555, 0.199, 0.122, 0.122, -0.007, 2.6],
		[1.640, 0.205, 0.126, 0.126, 0.001, 2.6],
	],
}
## Each band's bone, and the height (rest) at which the next one takes over.
const BANDS := [[&"Hips", 1.36], [&"Spine", 1.615], [&"Chest", 99.0]]
## Air kept between the arm and the guernsey (m); the generator's sculpted
## lats and pecs stand up to 1.2 cm proud of the rings.
const MARGIN := 0.012
## Test spheres on each arm. The forearm: [fraction from the elbow to the
## wrist, radius]. The hand: [offset in the left hand bone's frame (+Y down
## the hand, +X the thumb's side; mirrored in X for the right), radius]: the
## palm, the knuckles, and the thumb and finger tips, which sit up to 16 cm
## down the hand and 6 cm to its thumb side (a first set down the hand's
## middle line to 12 cm missed them, and the fingertips stayed in the hip).
const FOREARM_POINTS := [[0.0, 0.048], [0.5, 0.044], [1.0, 0.036]]
const HAND_POINTS := [[Vector3(0.0, 0.05, 0.0), 0.036], [Vector3(0.0, 0.10, 0.01), 0.032],
	[Vector3(0.04, 0.12, 0.03), 0.024], [Vector3(0.06, 0.16, 0.04), 0.018],
	[Vector3(0.0, 0.16, 0.03), 0.020], [Vector3(-0.035, 0.14, 0.02), 0.018],
	[Vector3(0.075, 0.12, -0.015), 0.020], [Vector3(0.065, 0.10, -0.04), 0.018]]
## Extra hand spheres a model needs: Build 10's fingers are modelled apart and
## reach 22 cm from the wrist, and its thumb stands 11 cm out to the palm's side
## (a hand swinging across in a sprint had the thumb 5 cm into the chest while
## the other spheres were clear). The thumb's three, then the four fingertips,
## at its bones (same offsets frame as HAND_POINTS).
const HAND_POINTS_MORE := {"10thbuild": [
	[Vector3(0.021, 0.057, 0.066), 0.020], [Vector3(0.040, 0.080, 0.086), 0.017],
	[Vector3(0.058, 0.102, 0.104), 0.015],
	[Vector3(0.029, 0.200, 0.040), 0.012], [Vector3(0.038, 0.213, 0.011), 0.012],
	[Vector3(0.041, 0.200, -0.016), 0.012], [Vector3(0.039, 0.172, -0.042), 0.012]]}
## Per frame and arm: at most this many turns, each at most TURN_CAP.
const MAX_TURNS := 4
const TURN_CAP := deg_to_rad(15.0)
## How fast the eased turn follows the solver's (1/s): ~50 ms.
const FOLLOW_RATE := 20.0
const AXIS_COST := {&"swivel": 0.8, &"swing": 1.0, &"twist": 1.0, &"lift": 2.0, &"least": 1.5}

var _rings: Array = []
var _hand_points: Array = HAND_POINTS
var _bands: Array = []    # [bone index, top height, rest transform]
var _arms: Array = []     # [upper, lower, hand] per side
var _chest := -1
var ok := false
## The deepest point still inside after the last apply() (m), for checks.
var left := 0.0
var _eased: Array = [Quaternion.IDENTITY, Quaternion.IDENTITY]
## Each band's bone pose and its inverse (this apply() call), and its rest's inverse.
var _pose: Array[Transform3D] = [Transform3D.IDENTITY, Transform3D.IDENTITY, Transform3D.IDENTITY]
var _pose_inverse: Array[Transform3D] = [Transform3D.IDENTITY, Transform3D.IDENTITY, Transform3D.IDENTITY]
var _rest_inverse: Array[Transform3D] = [Transform3D.IDENTITY, Transform3D.IDENTITY, Transform3D.IDENTITY]
## The rings' widest half width and deepest front or back, for the quick throw-out.
var _widest := 0.0
var _deep := 0.0
## Where _inside() last found the surface, for the hit it returned a depth for.
var _target := Vector3.ZERO
## Whether the last _solve() ended with nothing left inside.
var _clear := true
## An eased turn smaller than this (quaternion x, y, z summed) has run out: the
## arm is where the first look found it.
const EASED_OUT := 0.00001


func _init(skeleton: Skeleton3D, model: String) -> void:
	if skeleton == null or not TRUNKS.has(model):
		return
	_rings = TRUNKS[model]
	if HAND_POINTS_MORE.has(model):
		_hand_points = HAND_POINTS + HAND_POINTS_MORE[model]
	for ring: Array in _rings:
		_widest = maxf(_widest, float(ring[1]))
		_deep = maxf(_deep, maxf(float(ring[2]), float(ring[3])) + absf(float(ring[4])))
	for band: Array in BANDS:
		var idx := skeleton.find_bone(band[0])
		if idx < 0:
			return
		_bands.append([idx, float(band[1]), skeleton.get_bone_global_rest(idx)])
		_rest_inverse[_bands.size() - 1] = skeleton.get_bone_global_rest(idx).affine_inverse()
	for side in ["Left", "Right"]:
		var chain: Array[int] = []
		for part in ["UpperArm", "LowerArm", "Hand"]:
			var idx := skeleton.find_bone(StringName(side + part))
			if idx < 0:
				return
			chain.append(idx)
		_arms.append(chain)
	_chest = skeleton.find_bone(&"Chest")
	ok = _chest >= 0


## Push both arms out of the trunk. `hold`: the hands are on the ball, so
## only swivel. Returns the deepest point found before (m), for checks.
##
## Smoothed: each arm's turn (on top of the tree's pose) eases toward what
## the solver wants at FOLLOW_RATE, then a last solve tops it up so nothing is
## left inside. Solving fresh every frame, the cheapest turn could flip from a
## swivel to a swing between frames, and the arm jerked (the weave's worst
## upper-arm pop went from 6.8 to 27.9 rad/s per frame).
func apply(skeleton: Skeleton3D, hold := false, delta := 1.0 / 60.0) -> float:
	if not ok:
		return 0.0
	var worst := 0.0
	left = 0.0
	var follow := 1.0 - exp(-FOLLOW_RATE * delta)
	for i in _bands.size():
		_pose[i] = skeleton.get_bone_global_pose(int(_bands[i][0]))
		_pose_inverse[i] = _pose[i].affine_inverse()
	for a in _arms.size():
		var chain: Array = _arms[a]
		var upper: int = chain[0]
		var tree := skeleton.get_bone_pose_rotation(upper)
		var first := _solve(skeleton, chain, hold)
		worst = maxf(worst, first)
		var untouched := first <= 0.0 and _clear
		var wanted := skeleton.get_bone_pose_rotation(upper) * tree.inverse()
		var eased: Quaternion = (_eased[a] as Quaternion).slerp(wanted, follow)
		skeleton.set_bone_pose_rotation(upper, (eased * tree).normalized())
		if not (untouched and absf(eased.x) + absf(eased.y) + absf(eased.z) < EASED_OUT):
			_solve(skeleton, chain, hold)
		_eased[a] = skeleton.get_bone_pose_rotation(upper) * tree.inverse()
		if not _clear:
			var rest := _deepest(skeleton, chain)
			if not rest.is_empty():
				left = maxf(left, float(rest.depth))
	return worst


## Forget the eased turns (a pose that jumped: a new clip, a hand-back).
func reset() -> void:
	_eased = [Quaternion.IDENTITY, Quaternion.IDENTITY]


## Turns this arm until it's clear or out of turns; the depth it started at.
func _solve(skeleton: Skeleton3D, chain: Array, hold: bool) -> float:
	var first := 0.0
	_clear = false
	for turn in MAX_TURNS:
		var hit := _deepest(skeleton, chain)
		if hit.is_empty():
			_clear = true
			break
		if turn == 0:
			first = float(hit.depth)
		if not _push(skeleton, chain, hit, hold):
			break
	return first


## The deepest test sphere inside the trunk: {point, target, depth}, or {}.
func _deepest(skeleton: Skeleton3D, chain: Array) -> Dictionary:
	var lower: Transform3D = skeleton.get_bone_global_pose(chain[1])
	var hand: Transform3D = skeleton.get_bone_global_pose(chain[2])
	var mirror := -1.0 if chain == _arms[1] else 1.0
	var best := 0.0
	var point := Vector3.ZERO
	var target := Vector3.ZERO
	var found := false
	for spec: Array in FOREARM_POINTS:
		var p: Vector3 = lower.origin.lerp(hand.origin, float(spec[0]))
		var depth := _inside(p, spec[1])
		if depth >= 0.0 and (not found or depth > best):
			found = true
			best = depth
			point = p
			target = _target
	for spec: Array in _hand_points:
		var o: Vector3 = spec[0]
		var p := hand * Vector3(o.x * mirror, o.y, o.z)
		var depth := _inside(p, spec[1])
		if depth >= 0.0 and (not found or depth > best):
			found = true
			best = depth
			point = p
			target = _target
	return {"point": point, "target": target, "depth": best} if found else {}


## How deep a sphere of `radius` at `p` is inside the trunk (m, the surface
## point left in _target), or -1 when it isn't.
func _inside(p: Vector3, radius: float) -> float:
	for i in _bands.size():
		var q: Vector3 = (_bands[i][2] as Transform3D) * (_pose_inverse[i] * p)
		if q.y >= float(_bands[i][1]):
			continue
		if absf(q.x) >= _widest + radius + MARGIN or absf(q.z) >= _deep + radius + MARGIN:
			return -1.0
		var ring := _ring_at(q.y)
		if ring.is_empty():
			return -1.0
		var n: float = ring[4]
		var dx := q.x
		var dz := q.z - float(ring[3])
		var w := float(ring[0]) + radius + MARGIN
		var d := (float(ring[1]) if dz >= 0.0 else float(ring[2])) + radius + MARGIN
		var f := pow(absf(dx) / w, n) + pow(absf(dz) / d, n)
		if f >= 1.0:
			return -1.0
		if Vector2(dx, dz).length() < 0.02:
			dx = 0.02 * signf(p.x) if p.x != 0.0 else 0.02
			f = pow(absf(dx) / w, n) + pow(absf(dz) / d, n)
		var k := pow(f, -1.0 / n)
		var out := Vector3(dx * k, q.y, float(ring[3]) + dz * k)
		_target = _pose[i] * (_rest_inverse[i] * out)
		return p.distance_to(_target)
	return -1.0


## The ring at rest height y, [half width, front, back, centre z, squareness]
## linearly between the table's, or [] outside it.
func _ring_at(y: float) -> Array:
	if y < float(_rings[0][0]) or y > float(_rings[-1][0]):
		return []
	for i in _rings.size() - 1:
		var a: Array = _rings[i]
		var b: Array = _rings[i + 1]
		if y <= float(b[0]):
			var t := (y - float(a[0])) / (float(b[0]) - float(a[0]))
			var out: Array = []
			for j in range(1, 6):
				out.append(lerpf(float(a[j]), float(b[j]), t))
			return out
	return []


## One turn of the upper arm about the shoulder carrying the point toward
## its target, the cheapest of AXIS_COST. False when none can.
func _push(skeleton: Skeleton3D, chain: Array, hit: Dictionary, hold: bool) -> bool:
	var upper_pose := skeleton.get_bone_global_pose(chain[0])
	var shoulder := upper_pose.origin
	var wrist := skeleton.get_bone_global_pose(chain[2]).origin
	var chest := skeleton.get_bone_global_pose(_chest).basis
	var p: Vector3 = hit.point
	var move: Vector3 = hit.target - p
	var depth := move.length()
	if depth < 1e-5:
		return false
	var dir := move / depth
	var r := p - shoulder
	var axes := {&"swivel": wrist - shoulder}
	if not hold:
		axes[&"swing"] = chest.x
		axes[&"twist"] = upper_pose.basis.y
		axes[&"lift"] = chest.z
		axes[&"least"] = r.cross(dir)
	var best_cost := INF
	var best_axis := Vector3.ZERO
	var best_angle := 0.0
	for name: StringName in axes:
		var axis: Vector3 = axes[name]
		if axis.length_squared() < 1e-10:
			continue
		axis = axis.normalized()
		var lever := axis.cross(r).dot(dir)
		if absf(lever) < 1e-3:
			continue
		var angle := depth / lever
		var cost := absf(angle) * float(AXIS_COST[name])
		if cost < best_cost:
			best_cost = cost
			best_axis = axis
			best_angle = angle
	if best_axis == Vector3.ZERO:
		return false
	_turn(skeleton, chain[0], Quaternion(best_axis, clampf(best_angle, -TURN_CAP, TURN_CAP)))
	return true


## A turn about a skeleton-space axis through the bone's own origin, onto
## its local pose (as PlayerAnimation._turn_bone).
static func _turn(skeleton: Skeleton3D, bone: int, turn: Quaternion) -> void:
	var parent := skeleton.get_bone_parent(bone)
	if parent >= 0:
		var to_parent := skeleton.get_bone_global_pose(parent).basis.orthonormalized().get_rotation_quaternion().inverse()
		turn = to_parent * turn * to_parent.inverse()
	skeleton.set_bone_pose_rotation(bone, turn * skeleton.get_bone_pose_rotation(bone))
