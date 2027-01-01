class_name LimbClearance
extends RefCounted

## Keeps a player's arms out of other players' bodies (Tuning.LIMB_CLEARANCE,
## Build 10). Cosmetic only: nothing in gameplay reads the arms' pose, and no
## body is moved, so contests play out exactly as without it.
##
## Why: the capsules that collide are narrower than the bodies drawn on them,
## and clips, CatchReach, the fend and the tackle reaches aim hands without
## knowing who else is there. A tackler's wrapping arm, a marker's hands over
## a pack and a runner brushing past all went straight through the other man.
## ArmGuard already keeps an arm out of its own trunk; this is the same idea
## against everyone else's, and against the player's own head (a mark's
## take-off swung the hands through the face).
##
## How: each other player near enough is a handful of capsules from their own
## posed skeleton (pelvis to neck, head, thighs). This player's elbow,
## forearm, wrist, palm and fingertips are spheres. A hand or forearm inside
## a capsule moves the wrist out to the surface, and ArmIK bends the arm to
## it, so the hand rests on him; an elbow inside turns the upper arm. The
## push is eased (fast in, slower out) so brushing past doesn't flick.
## A ragdolling player's arms belong to physics and are left alone; another
## player who is ragdolling still counts, where his bones are.

## Another player further than this (origin to origin, m) can't be touched.
const NEAR := 1.9
## [from bone, to bone, radius, extra along +Y at the far end]. The chest's
## radius is CONTACT_HANDS_SURFACE less the margin, so the fend's and the
## ruck's palm-on-shirt placements are left where they are.
const CAPSULES := [
	[&"Hips", &"Spine", 0.145, 0.0],
	[&"Spine", &"Chest", 0.140, 0.0],
	[&"Chest", &"head", 0.150, -0.06],
	[&"head", &"head", 0.105, 0.14],
	[&"LeftUpperLeg", &"LeftLowerLeg", 0.080, 0.0],
	[&"RightUpperLeg", &"RightLowerLeg", 0.080, 0.0],
]
const MARGIN := 0.008
## The player's own head: a capsule from this far up the head bone to this far
## up, and its radius (a little inside the skull, so a hand at the ear for a
## catch isn't shoved off).
const OWN_HEAD := Vector3(0.07, 0.13, 0.088)
const ELBOW_RADIUS := 0.045
## [fraction from elbow to wrist, radius].
const FOREARM_POINTS := [[0.5, 0.040], [1.0, 0.033]]
## [offset down the hand bone (+Y), radius]: the palm and the fingertips.
const HAND_POINTS := [[0.075, 0.034], [0.165, 0.018]]
## The furthest a wrist is moved to get clear (m): past it the other body is
## wrapped round the arm and moving the hand that far would look worse.
const MAX_PUSH := 0.28
const RISE := 30.0   ## 1/s
const FALL := 9.0    ## 1/s

var _arms: Array = []    # [upper, lower, hand] per side
var _wrist_push: Array = [Vector3.ZERO, Vector3.ZERO]   # world
var _elbow_push: Array = [Vector3.ZERO, Vector3.ZERO]   # world
## The deepest the last apply() found, and how many arms it moved (for checks).
var depth := 0.0
var moved := 0


func _init(skeleton: Skeleton3D) -> void:
	for side in ["Left", "Right"]:
		var chain: Array[int] = []
		for part in ["UpperArm", "LowerArm", "Hand"]:
			chain.append(skeleton.find_bone(StringName(side + part)))
		if not chain.has(-1):
			_arms.append(chain)


func reset() -> void:
	_wrist_push = [Vector3.ZERO, Vector3.ZERO]
	_elbow_push = [Vector3.ZERO, Vector3.ZERO]


## The capsules, world space, of every other player near `body`: [a, b, r].
static func capsules_near(body: Node3D) -> Array:
	var out: Array = []
	var team := body.get_parent()
	if team == null:
		return out
	var here := body.global_position
	for node in team.get_children():
		var other := node as PlayerController
		if other == null or other == body or not other.visible:
			continue
		if other.global_position.distance_squared_to(here) > NEAR * NEAR:
			continue
		var rig := other.get_node_or_null(^"Rig") as HumanoidRig
		if rig == null or rig.skeleton() == null:
			continue
		var skeleton := rig.skeleton()
		var xf := skeleton.global_transform
		for c: Array in CAPSULES:
			var i := skeleton.find_bone(c[0])
			var j := skeleton.find_bone(c[1])
			if i < 0 or j < 0:
				continue
			var a := skeleton.get_bone_global_pose(i)
			var b := skeleton.get_bone_global_pose(j)
			var end := b.origin + b.basis.y.normalized() * float(c[3])
			out.append([xf * a.origin, xf * end, float(c[2])])
	return out


## Pushes this skeleton's arms out of `capsules`. Call after every other
## pass that places the arms.
func apply(skeleton: Skeleton3D, capsules: Array, delta: float) -> void:
	depth = 0.0
	moved = 0
	var xf := skeleton.global_transform
	var inverse := xf.affine_inverse()
	var head := skeleton.find_bone(&"head")
	if head >= 0:
		var pose := xf * skeleton.get_bone_global_pose(head)
		var up := pose.basis.y.normalized()
		capsules = capsules + [[pose.origin + up * OWN_HEAD.x, pose.origin + up * OWN_HEAD.y, OWN_HEAD.z]]
	for a in _arms.size():
		var chain: Array = _arms[a]
		var shoulder := xf * skeleton.get_bone_global_pose(chain[0]).origin
		var elbow := xf * skeleton.get_bone_global_pose(chain[1]).origin
		var hand_pose := skeleton.get_bone_global_pose(chain[2])
		var wrist := xf * hand_pose.origin
		var down := (xf.basis * hand_pose.basis.y).normalized()
		var wrist_to := Vector3.ZERO
		var elbow_to := Vector3.ZERO
		if not capsules.is_empty():
			elbow_to = _out(elbow, ELBOW_RADIUS, capsules)
			for spec: Array in FOREARM_POINTS:
				var f := float(spec[0])
				var push := _out(elbow.lerp(wrist, f), spec[1], capsules) / maxf(f, 0.6)
				if push.length_squared() > wrist_to.length_squared():
					wrist_to = push
			for spec: Array in HAND_POINTS:
				var push := _out(wrist + down * float(spec[0]), spec[1], capsules)
				if push.length_squared() > wrist_to.length_squared():
					wrist_to = push
		depth = maxf(depth, maxf(wrist_to.length(), elbow_to.length()))
		_wrist_push[a] = _ease(_wrist_push[a], wrist_to.limit_length(MAX_PUSH), delta)
		_elbow_push[a] = _ease(_elbow_push[a], elbow_to.limit_length(MAX_PUSH * 0.6), delta)
		var turned := false
		var lift: Vector3 = _elbow_push[a]
		if lift.length_squared() > 1e-6:
			# Turn the upper arm so the elbow comes out by that much.
			var from := elbow - shoulder
			var to := from + lift
			if from.length_squared() > 1e-6 and to.length_squared() > 1e-6:
				var turn := Quaternion(inverse.basis.orthonormalized() * from.normalized(),
					inverse.basis.orthonormalized() * to.normalized())
				ArmGuard._turn(skeleton, chain[0], turn)
				turned = true
		var push: Vector3 = _wrist_push[a]
		if push.length_squared() > 1e-6:
			var now := skeleton.get_bone_global_pose(chain[2])
			var root := skeleton.get_bone_global_pose(chain[0]).origin
			var pole := skeleton.get_bone_global_pose(chain[1]).origin - root
			var keep := now.basis.get_rotation_quaternion()
			ArmIK.solve(skeleton, chain[0], chain[1], chain[2],
				now.origin + inverse.basis * push, pole.normalized())
			ArmIK.set_global_rotation(skeleton, chain[2], keep)
			turned = true
		if turned:
			moved += 1


func _ease(now: Vector3, to: Vector3, delta: float) -> Vector3:
	var rate := RISE if to.length_squared() > now.length_squared() else FALL
	var out := now.lerp(to, 1.0 - exp(-rate * delta))
	return Vector3.ZERO if out.length_squared() < 1e-6 else out


## The push that takes a sphere out of whichever capsule it is deepest in.
static func _out(p: Vector3, radius: float, capsules: Array) -> Vector3:
	var best := Vector3.ZERO
	var deepest := 0.0
	for c: Array in capsules:
		var a: Vector3 = c[0]
		var ab: Vector3 = (c[1] as Vector3) - a
		var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
		var off := p - (a + ab * t)
		var reach := float(c[2]) + radius + MARGIN
		var distance := off.length()
		var inside := reach - distance
		if inside > deepest:
			deepest = inside
			best = (off / distance if distance > 1e-4 else Vector3.UP) * inside
	return best
