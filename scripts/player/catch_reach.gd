class_name CatchReach
extends RefCounted

## Both hands round an incoming ball (2026-12-22, the Build 9 brief's "the
## ball must actually meet the player's hands"). Visual only, like ArmIK:
## who takes a mark is still decided by the reach tests and MarkContest in
## PlayerController; this only puts the arms where a body going for that ball
## would have them.
##
## Why it exists. A catch is decided the frame the ball enters a tier's reach
## of the CatchPoint (about 1.2 m), and the mark clip that starts that frame
## raises the hands from wherever they were, so the ball arrived at hands that
## were 1.0-1.7 m away and was eased the rest of the way by the "Catch glide"
## (`mark_hands_check`: 1.0 m mean gap, the ball crossing it at 15-24 m/s
## relative to the body). The clips pick a height and a side from the
## delivery, but nothing aimed the hands at the ball itself.
##
## What it does, per hand, on top of whatever pose the tree and the other
## passes left:
##   1. turn the hand so its palm faces the ball's side of it (a left palm
##      toward the player's right, and vice versa), fingers up and a little
##      forward, using the grip measured from the carry clip (the ball's
##      centre in the hand's own frame, PlayerAnimation._measure_grip), so
##      "the ball between the palms" is the same fit the carry has;
##   2. put the wrist where that turned hand has its grip centre on the
##      target (ArmIK, elbow out and down, the hinge fit the ragdoll needs);
##   3. set the hand's rotation last (it moves nothing else).
## Both grip centres land on the one target, so the palms end a ball's width
## apart with the ball between them, not one beside it.
##
## The target and the weight come from PlayerAnimation: the point where the
## ball's own flight (drag and gravity) passes the hands, a fixed place on the
## body for the whole approach, and a weight that comes in over the last half
## second and goes out after the take.

## The palm's distance along the hand from the wrist (m); the same number
## PlayerAnimation measures the grip with.
const PALM_REACH := 0.06
## Fingers point this far forward of straight up (the share of forward added
## to up): a ball taken at the chest has the fingers up and out, an overhead
## one has them up.
const FINGERS_FORWARD := 0.45


## Sets both hands on `target` (skeleton space). `grip` is PlayerAnimation's
## measured grip ({hand name: {"bone", "centre"}}), `right` and `forward` the
## body's right and forward in skeleton space, `weight` 0-1 from the pose they
## have. `scoop` (0-1) turns the catching pose into a scooping one for a ball on
## the turf: palms up under it, fingers forward, elbows out and back (arms hung
## from a stooped trunk), instead of palms to its sides and fingers up. Returns
## false when the rig has no arm bones to work on.
static func apply(skeleton: Skeleton3D, grip: Dictionary, target: Vector3,
		right: Vector3, forward: Vector3, weight: float, scoop := 0.0) -> bool:
	if weight <= 0.001:
		return false
	var fingers := (Vector3.UP + forward * FINGERS_FORWARD).normalized()
	fingers = fingers.lerp((forward + Vector3.DOWN * 0.1).normalized(), scoop).normalized()
	for side: StringName in [&"Left", &"Right"]:
		var hand_name := StringName(String(side) + "Hand")
		var upper := skeleton.find_bone(StringName(String(side) + "UpperArm"))
		var lower := skeleton.find_bone(StringName(String(side) + "LowerArm"))
		var hand := skeleton.find_bone(hand_name)
		if upper < 0 or lower < 0 or hand < 0 or not grip.has(hand_name):
			return false
		var sign_out := -1.0 if side == &"Left" else 1.0   # the side this arm is on
		var centre: Vector3 = (grip[hand_name] as Dictionary).centre
		var inward := (-right * sign_out).lerp((Vector3.UP - right * sign_out * 0.35).normalized(), scoop).normalized()
		var turned := _hand_basis(centre, inward, fingers)
		var wrist := target - turned * centre
		var pole := (right * sign_out * 0.6 + Vector3.DOWN).normalized()
		pole = pole.lerp((right * sign_out * 0.7 - forward * 0.3 + Vector3.UP * 0.2).normalized(), scoop).normalized()
		ArmIK.solve(skeleton, upper, lower, hand, wrist, pole, weight)
		var now := skeleton.get_bone_global_pose(hand).basis.get_rotation_quaternion()
		var want := turned.get_rotation_quaternion()
		ArmIK.set_global_rotation(skeleton, hand, now.slerp(want, weight))
	return true


## The palm's normal in the hand's own frame, for a palm laid flat on something (the fend,
## PlayerAnimation._fend_arm). The grip's ball centre sits beside the palm, out along the fingers
## a little too (the ball is gripped over the knuckles), so its direction from the palm is a
## diagonal; the palm's own normal is that with the along-the-fingers part taken out (the hand's
## +Y runs down the fingers). Measured (fend_contact_probe): the hand's +X on the left, -X on the right.
static func palm_normal_local(centre: Vector3) -> Vector3:
	var n := Vector3(centre.x, 0.0, centre.z)
	return n.normalized() if n.length_squared() > 1e-8 else Vector3.RIGHT


## The hand's rotation (skeleton space) with its palm facing `normal` and its fingers up the
## `fingers` side (a palm on a chest: normal at him, fingers up). Exact for the normal, which is
## square to the fingers' axis, and as close as the hand allows for the fingers.
static func palm_basis(centre: Vector3, normal: Vector3, fingers: Vector3) -> Basis:
	var local := _frame(palm_normal_local(centre), Vector3.UP)
	var world := _frame(normal, fingers)
	return world * local.inverse()


## The hand's rotation (skeleton space) that sends its palm-to-ball direction
## (`centre` in the hand's frame, less the palm point along the hand) onto
## `inward` and its length onto `fingers`: a two-vector fit, exact for the
## first and as close as a rigid hand allows for the second.
static func _hand_basis(centre: Vector3, inward: Vector3, fingers: Vector3) -> Basis:
	var palm_to_ball := centre - Vector3(0.0, PALM_REACH, 0.0)
	if palm_to_ball.length_squared() < 1e-6:
		palm_to_ball = Vector3.RIGHT
	var local := _frame(palm_to_ball, Vector3.UP)
	var world := _frame(inward, fingers)
	return world * local.inverse()


## An orthonormal basis with `a` as its first axis and `b` leaning its second.
static func _frame(a: Vector3, b: Vector3) -> Basis:
	var x := a.normalized()
	var z := x.cross(b)
	if z.length_squared() < 1e-6:
		z = x.cross(Vector3.RIGHT if absf(x.x) < 0.9 else Vector3.FORWARD)
	z = z.normalized()
	var y := z.cross(x)
	return Basis(x, y, z)
