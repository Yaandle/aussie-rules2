class_name BodyCorrectives
extends SkeletonModifier3D

## Build 10's anatomy in motion (docs/BUILD10_MODEL.md). The clips and the
## ragdoll move the same nineteen bones as every build; this poses the extra
## ones from them, after everything else has had its say:
##
##   * a ragdoll's elbows and knees are not drawn bent backwards, and nothing
##     folds past its stop. A clip's own direction is left alone: it may roll
##     the upper arm so that a good-looking bend reads as backwards;
##   * ElbowFix and KneeFix turn half as far as their joint and ride out a
##     little on the bend, so a folded arm keeps a bony point and its volume
##     instead of creasing like a hose;
##   * ForearmTwist takes half the wrist's twist, so the wrist doesn't wring;
##   * Biceps swells as the arm bends;
##   * the ten finger bones a hand curl loosely at a run, clench in a tackle,
##     open for a ball coming in, and wrap the ball once it's in them: each
##     joint closes until the finger meets the ball's surface (the prolate
##     football's, as it lies).
##
## HumanoidRig adds one wherever a skeleton has these bones, so a build
## without them is untouched. It only reads the ball and the controller; no
## gameplay sees it.

const SIDES: Array[String] = ["Left", "Right"]
const FINGERS: Array[String] = ["Thumb", "Index", "Middle", "Ring", "Pinky"]
## Flexion allowed at each hinge, degrees from straight: backwards (ragdoll
## only) and folded (a soft stop: the ragdoll's joint limits are the physical
## ones).
const ELBOW_RANGE := Vector2(-3.0, 150.0)
const KNEE_RANGE := Vector2(-3.0, 155.0)
## How far the corrective bones ride out on a fully folded joint (m).
const ELBOW_PUSH := 0.030
const KNEE_PUSH := 0.022
## The biceps' extra girth at a hard bend. Unplaytested feel guess.
const BICEPS_SWELL := 0.22
## The outer segment of each finger (knuckle bone to tip is two segments;
## this is the second, which has no child bone to measure).
const TIP_LENGTH := {"Thumb": 0.070, "Index": 0.051, "Middle": 0.056, "Ring": 0.053, "Pinky": 0.045}
## A finger's own half thickness, kept between its bone and the ball.
const FINGER_RADIUS := 0.012
## The ball within this of the palm's centre is in the hand: fingers wrap it.
const WRAP_REACH := 0.215
## The ball within this is coming: the hand opens for it.
const OPEN_REACH := 1.4
## Extra curl at a sprint, and in a tackle's grip (radians per joint).
const RUN_CURL := 0.38
const GRIP_CURL := 0.80
const OPEN_CURL := -0.20
## How fast the fingers move to where they're going (1/s).
const FINGER_RATE := 16.0
## Past this the fingers are left as modelled: a hand is about ten pixels there
## and posing thirty-six players' fingers costs most of a millisecond a frame.
## Metres to the camera times the tangent of half its field of view, so a long
## lens still counts as close.
const FINGER_SEEN := 9.0

var _hinges: Array[Dictionary] = []
var _hands: Array[Dictionary] = []
var _ball: Node3D
var _controller: Node
var _built := false


func _ready() -> void:
	var skeleton := get_skeleton()
	if skeleton == null:
		return
	# The ragdoll adds its simulator later; this must stay behind it.
	skeleton.child_entered_tree.connect(_stay_last)
	_build(skeleton)


func _stay_last(node: Node) -> void:
	if node != self and node is SkeletonModifier3D:
		get_parent().move_child.call_deferred(self, -1)


func _build(skeleton: Skeleton3D) -> void:
	for side: String in SIDES:
		var elbow := _hinge(skeleton, side + "UpperArm", side + "LowerArm", side + "Hand", side + "ElbowFix",
			ELBOW_RANGE, ELBOW_PUSH, PhysicsRagdoll.SKELETON_FORWARD)
		if not elbow.is_empty():
			elbow.twist = skeleton.find_bone(side + "ForearmTwist")
			elbow.biceps = skeleton.find_bone(side + "Biceps")
			_hinges.append(elbow)
		var knee := _hinge(skeleton, side + "UpperLeg", side + "LowerLeg", side + "Foot", side + "KneeFix",
			KNEE_RANGE, KNEE_PUSH, -PhysicsRagdoll.SKELETON_FORWARD)
		if not knee.is_empty():
			_hinges.append(knee)
		var hand := _hand(skeleton, side)
		if not hand.is_empty():
			_hands.append(hand)
	_built = true


## folds: the way the joint bends, in skeleton space (the ragdoll's own).
func _hinge(skeleton: Skeleton3D, upper: String, lower: String, end: String, fix: String,
		range_deg: Vector2, push: float, folds: Vector3) -> Dictionary:
	var upper_i := skeleton.find_bone(upper)
	var lower_i := skeleton.find_bone(lower)
	var end_i := skeleton.find_bone(end)
	var fix_i := skeleton.find_bone(fix)
	if upper_i < 0 or lower_i < 0 or end_i < 0 or fix_i < 0:
		return {}
	var lower_rest := skeleton.get_bone_rest(lower_i)
	var end_dir := skeleton.get_bone_rest(end_i).origin.normalized()
	# In the upper bone's frame: its own direction, and the axis a bend the
	# right way turns about. Not the modelled rest pose's own bend, which with
	# the arms built out is mostly downward rather than an elbow's fold.
	var u := lower_rest.origin.normalized()
	var d := (lower_rest.basis * end_dir).normalized()
	var axis := u.cross(skeleton.get_bone_global_rest(upper_i).basis.orthonormalized().inverse() * folds)
	if axis.length() < 0.02:
		return {}
	axis = axis.normalized()
	return {
		"lower": lower_i, "end": end_i, "fix": fix_i, "u": u, "axis": axis, "end_dir": end_dir,
		"joint": lower_rest.origin, "lower_q": lower_rest.basis.get_rotation_quaternion(),
		"fix_q": skeleton.get_bone_rest(fix_i).basis.get_rotation_quaternion(),
		"rest_flex": u.angle_to(d), "range": range_deg * (PI / 180.0), "push": push,
		"end_q": skeleton.get_bone_rest(end_i).basis.get_rotation_quaternion(),
		"twist": -1, "biceps": -1,
	}


func _hand(skeleton: Skeleton3D, side: String) -> Dictionary:
	var hand := skeleton.find_bone(side + "Hand")
	if hand < 0 or skeleton.find_bone(side + "Index1") < 0:
		return {}
	var hand_rest := skeleton.get_bone_global_rest(hand)
	var along := (skeleton.get_bone_global_rest(skeleton.find_bone(side + "Middle1")).origin
		- hand_rest.origin).normalized()
	var across := skeleton.get_bone_global_rest(skeleton.find_bone(side + "Index1")).origin \
		- skeleton.get_bone_global_rest(skeleton.find_bone(side + "Pinky1")).origin
	across = (across - along * across.dot(along)).normalized()
	# The palm's normal: the modelled palms face the body.
	var normal := along.cross(across).normalized()
	if normal.x * hand_rest.origin.x > 0.0:
		normal = -normal
	var digits: Array[Dictionary] = []
	for finger: String in FINGERS:
		var first := skeleton.find_bone(side + finger + "1")
		var second := skeleton.find_bone(side + finger + "2")
		if first < 0 or second < 0:
			continue
		var digit := {"name": finger, "first": first, "second": second, "angle": Vector2.ZERO}
		var bones: Array[int] = [first, second]
		var keys: Array[String] = ["a", "b"]
		for i in 2:
			var basis := skeleton.get_bone_global_rest(bones[i]).basis.orthonormalized()
			var axis := (basis * Vector3.UP).cross(normal).normalized()
			digit[keys[i] + "_rest"] = skeleton.get_bone_rest(bones[i]).basis.get_rotation_quaternion()
			digit[keys[i] + "_axis"] = (basis.inverse() * axis).normalized()
		digit.a_origin = skeleton.get_bone_rest(first).origin
		digit.b_origin = skeleton.get_bone_rest(second).origin
		digit.tip = Vector3.UP * float(TIP_LENGTH[finger])
		digits.append(digit)
	var palm := hand_rest.basis.orthonormalized().inverse() * (along * 0.075 + normal * 0.022)
	return {"hand": hand, "palm": palm, "digits": digits}


func _process_modification() -> void:
	var skeleton := get_skeleton()
	if skeleton == null or not _built:
		return
	var ragdolling := _ragdolling(skeleton)
	for hinge: Dictionary in _hinges:
		_pose_hinge(skeleton, hinge, ragdolling)
	if _hands_seen(skeleton):
		_pose_hands(skeleton, get_process_delta_time())


func _hands_seen(skeleton: Skeleton3D) -> bool:
	var camera := skeleton.get_viewport().get_camera_3d()
	if camera == null:
		return true
	return camera.global_position.distance_to(skeleton.global_position) \
		* tan(deg_to_rad(camera.fov) * 0.5) < FINGER_SEEN


func _ragdolling(skeleton: Skeleton3D) -> bool:
	for child in skeleton.get_children():
		var simulator := child as PhysicalBoneSimulator3D
		if simulator != null and simulator.is_simulating_physics():
			return true
	return false


func _pose_hinge(skeleton: Skeleton3D, h: Dictionary, ragdolling: bool) -> void:
	var lower: int = h.lower
	var q := skeleton.get_bone_pose_rotation(lower)
	var axis: Vector3 = h.axis
	var u: Vector3 = h.u
	var d: Vector3 = Basis(q) * (h.end_dir as Vector3)
	# How far from straight: the angle between the two bones, whatever plane it
	# is in. Measured only within the built hinge's plane, a forearm folded
	# mostly out of it (the run clips do) read 175 degrees for a real 136, was
	# "corrected", and swung the thumb 5 cm into the chest.
	var flex := u.angle_to(d)
	var bend := u.cross(d)
	if bend.length() > 0.05:
		bend = bend.normalized()
		var limits: Vector2 = h.range
		var excess := flex - limits.y
		if ragdolling:
			# The wrong way past straight: only a bend mostly against the
			# joint counts, easing in so the stop never snaps on.
			var against := clampf((-bend.dot(axis) - 0.3) / 0.4, 0.0, 1.0)
			excess = maxf(excess, (flex + limits.x) * against)
		if excess > 0.0:
			q = (Quaternion(bend, -excess) * q).normalized()
			skeleton.set_bone_pose_rotation(lower, q)
			d = Basis(q) * (h.end_dir as Vector3)
			flex -= excess
	var lower_q: Quaternion = h.lower_q
	var turn := (q * lower_q.inverse()).normalized()
	var fix: int = h.fix
	skeleton.set_bone_pose_rotation(fix, Quaternion.IDENTITY.slerp(turn, 0.5) * (h.fix_q as Quaternion))
	var rest_flex: float = h.rest_flex
	var fold := maxf(sin(flex * 0.5) - sin(rest_flex * 0.5), -0.1)
	var out := u - d
	var offset := out.normalized() * fold * float(h.push) if out.length() > 0.02 else Vector3.ZERO
	skeleton.set_bone_pose_position(fix, (h.joint as Vector3) + offset)
	var twist_bone: int = h.twist
	if twist_bone >= 0:
		var end_q: Quaternion = h.end_q
		var delta := (skeleton.get_bone_pose_rotation(h.end) * end_q.inverse()).normalized()
		var along: Vector3 = h.end_dir
		var part := along * Vector3(delta.x, delta.y, delta.z).dot(along)
		var twist := Quaternion(part.x, part.y, part.z, delta.w)
		if twist.length_squared() > 1e-8:
			twist = twist.normalized()
			if twist.w < 0.0:
				twist = -twist
			skeleton.set_bone_pose_rotation(twist_bone,
				Quaternion.IDENTITY.slerp(twist, 0.5) * skeleton.get_bone_rest(twist_bone).basis.get_rotation_quaternion())
	var biceps: int = h.biceps
	if biceps >= 0:
		var girth := 1.0 + BICEPS_SWELL * clampf((flex - rest_flex) / deg_to_rad(100.0), -0.25, 1.0)
		skeleton.set_bone_pose_scale(biceps, Vector3(girth, 1.0, girth))


func _pose_hands(skeleton: Skeleton3D, delta: float) -> void:
	if _hands.is_empty():
		return
	if _ball == null or not is_instance_valid(_ball):
		_ball = get_tree().get_first_node_in_group(&"ball") as Node3D
	if _controller == null or not is_instance_valid(_controller):
		_controller = _find_controller()
	var extra := 0.0
	var gripping := false
	var carrying := false
	var player := _controller as PlayerController
	if player != null:
		var action := player.current_action()
		gripping = action == Tuning.Action.TACKLE_GRAB or action == Tuning.Action.TACKLE_HELD \
			or action == Tuning.Action.TACKLE_TAKEDOWN or action == Tuning.Action.TACKLE_SLING
		carrying = player.is_carrying()
		extra = GRIP_CURL if gripping else RUN_CURL * clampf(Vector2(player.velocity.x, player.velocity.z).length() / 7.0, 0.0, 1.0)
	var ball_at := Vector3.INF
	var ball_local := Transform3D.IDENTITY   # skeleton space -> the ball's own
	if _ball != null and _ball.is_inside_tree():
		var ball_xf := skeleton.global_transform.affine_inverse() * _ball.global_transform
		ball_at = ball_xf.origin
		ball_local = Transform3D(ball_xf.basis.orthonormalized(), ball_xf.origin).affine_inverse()
	var blend := 1.0 - exp(-FINGER_RATE * delta)
	for hand: Dictionary in _hands:
		var pose := skeleton.get_bone_global_pose(hand.hand)
		var palm: Vector3 = pose * (hand.palm as Vector3)
		var far := palm.distance_to(ball_at) if ball_at.is_finite() else INF
		var wrap := far < WRAP_REACH
		var open := not wrap and not carrying and not gripping and far < OPEN_REACH
		for digit: Dictionary in hand.digits:
			var target := Vector2.ONE * (OPEN_CURL if open else extra)
			if wrap:
				target = _wrap_angles(pose, digit, ball_local)
			elif digit.name == "Thumb":
				target *= 0.55
			var angle: Vector2 = (digit.angle as Vector2).lerp(target, blend)
			digit.angle = angle
			skeleton.set_bone_pose_rotation(digit.first,
				(digit.a_rest as Quaternion) * Quaternion(digit.a_axis as Vector3, angle.x))
			skeleton.set_bone_pose_rotation(digit.second,
				(digit.b_rest as Quaternion) * Quaternion(digit.b_axis as Vector3, angle.y))


## Whether a point (skeleton space) is within a finger's half thickness of the
## football: a prolate spheroid, long along the ball's own Z.
func _in_ball(point: Vector3, ball_local: Transform3D, slack := 0.0) -> bool:
	var q := ball_local * point
	var across := Tuning.BALL_SEMI_MINOR + FINGER_RADIUS - slack
	var along := Tuning.BALL_SEMI_MAJOR + FINGER_RADIUS - slack
	return (q.x * q.x + q.y * q.y) / (across * across) + q.z * q.z / (along * along) < 1.0


## How far each joint of a finger can close before it meets the ball.
func _wrap_angles(hand: Transform3D, digit: Dictionary, ball_local: Transform3D) -> Vector2:
	var most := 0.9 if digit.name == "Thumb" else 1.35
	var a := -0.45
	while a < most:
		var next := a + 0.09
		var first := hand * Transform3D(Basis((digit.a_rest as Quaternion)
			* Quaternion(digit.a_axis as Vector3, next)), digit.a_origin)
		var reach: Vector3 = digit.b_origin
		# The outer segment at its straightest too: a knuckle that stops only
		# when the first segment meets the ball can leave the tip inside it.
		var outer := first * Transform3D(Basis((digit.b_rest as Quaternion)
			* Quaternion(digit.b_axis as Vector3, -0.20)), digit.b_origin)
		if _in_ball(first * (reach * 0.55), ball_local) or _in_ball(first * reach, ball_local) \
				or _in_ball(outer * (digit.tip as Vector3), ball_local, 0.004):
			break
		a = next
	var base := hand * Transform3D(Basis((digit.a_rest as Quaternion)
		* Quaternion(digit.a_axis as Vector3, a)), digit.a_origin)
	var b := -0.20
	while b < 1.5:
		var next := b + 0.10
		var second := base * Transform3D(Basis((digit.b_rest as Quaternion)
			* Quaternion(digit.b_axis as Vector3, next)), digit.b_origin)
		var tip: Vector3 = digit.tip
		if _in_ball(second * (tip * 0.5), ball_local) or _in_ball(second * tip, ball_local, 0.004):
			break
		b = next
	return Vector2(a, b)


func _find_controller() -> Node:
	var node := get_parent()
	while node != null:
		if node is PlayerController:
			return node
		node = node.get_parent()
	return null


## For checks: how far the finger joints of a hand are curled past the
## modelled pose, radians, mean over the digits. side: 0 left, 1 right.
func mean_curl(side: int) -> float:
	if side >= _hands.size():
		return 0.0
	var total := 0.0
	for digit: Dictionary in _hands[side].digits:
		var angle: Vector2 = digit.angle
		total += angle.x + angle.y
	return total / maxf(1.0, (_hands[side].digits as Array).size() * 2.0)
