extends Node3D

## Headless check for what Build 10 adds (docs/BUILD10_MODEL.md):
##  - the model loads with its finger and corrective bones, parents before
##    children, BodyCorrectives last among the modifiers, vertex colour and
##    kit_detail in place;
##  - a ragdoll's elbow or knee bent backwards is drawn at straight, a clip's
##    is left alone, nothing folds past its stop, a fold out of the hinge's
##    plane is kept, and the corrective bone turns half as far as the joint;
##  - fingers close round a ball in the hand and no fingertip ends up inside it;
##  - carrying, the fingers of both hands sit on the football;
##  - standing inside another player, the arm is moved out to their surface;
##  - in a ragdoll knocked about, the elbows and knees that are drawn never
##    bend back past straight, whatever the physics bodies do.
## Pass/fail per case; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/build10_check.tscn --fixed-fps 60

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

const MODEL := "10thbuild"
const BONES: Array[String] = ["Hips", "Spine", "Chest", "Neck", "head", "LeftUpperArm", "LeftLowerArm",
	"LeftHand", "RightHand", "LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "LeftElbowFix", "LeftKneeFix",
	"LeftForearmTwist", "LeftBiceps", "LeftThumb1", "LeftThumb2", "LeftIndex1", "LeftPinky2",
	"RightElbowFix", "RightKneeFix", "RightThumb1", "RightMiddle2", "RightPinky2"]


class Still extends PlayerBrain:
	func wish_direction(_controller: PlayerController) -> Vector3:
		return Vector3.ZERO

	func gait() -> float:
		return 0.0


var _failures := 0


func _ready() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 1.0, 200.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	CharacterProfile.model_id = MODEL
	await get_tree().physics_frame
	await _model_case()
	await _hinge_case()
	await _wrap_case()
	await _carry_case()
	await _clearance_case()
	await _ragdoll_case()
	print("build10_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _report(ok: bool, label: String, detail: String) -> void:
	if not ok:
		_failures += 1
	print("%s  %-44s %s" % ["ok  " if ok else "FAIL", label, detail])


func _bare_rig() -> HumanoidRig:
	var rig := HumanoidRig.new()
	rig.character_model_override = MODEL
	add_child(rig)
	return rig


func _model_case() -> void:
	var rig := _bare_rig()
	await get_tree().process_frame
	var skeleton := rig.skeleton()
	var missing: Array[String] = []
	for bone in BONES:
		if skeleton.find_bone(bone) < 0:
			missing.append(bone)
	_report(rig.is_imported() and missing.is_empty(), "model and bones",
		"%d bones, missing %s" % [skeleton.get_bone_count(), missing])
	var disorder := 0
	for i in skeleton.get_bone_count():
		if skeleton.get_bone_parent(i) >= i:
			disorder += 1
	_report(disorder == 0, "parents before children", "%d out of order" % disorder)
	var correctives := skeleton.get_node_or_null(^"BodyCorrectives") as BodyCorrectives
	_report(correctives != null, "correctives attached", "")
	var detail := false
	var colours := 0
	var varied := false
	for node in skeleton.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		detail = detail or mesh.get_instance_shader_parameter(&"kit_detail") == 1
		for s in mesh.mesh.get_surface_count():
			var arrays := mesh.mesh.surface_get_arrays(s)
			if arrays[Mesh.ARRAY_COLOR] != null:
				var list: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
				colours += list.size()
				for c in list:
					if c.a < 0.8:
						varied = true
						break
	_report(detail and colours > 0 and varied, "vertex detail and kit_detail", "%d coloured vertices" % colours)
	rig.queue_free()


## Bend of a hinge from straight, degrees; negative when it is mostly against
## the built hinge (bent backwards).
func _flex(_skeleton: Skeleton3D, hinge: Dictionary, rotation: Quaternion) -> float:
	var u: Vector3 = hinge.u
	var d: Vector3 = Basis(rotation) * (hinge.end_dir as Vector3)
	var bend := rad_to_deg(u.angle_to(d))
	return -bend if u.cross(d).normalized().dot(hinge.axis) < -0.7 else bend


## The lower bone's rotation that bends `hinge` by `degrees` about `about`.
func _bent(hinge: Dictionary, degrees: float, about: Vector3) -> Quaternion:
	var d: Vector3 = Quaternion(about.normalized(), deg_to_rad(degrees)) * (hinge.u as Vector3)
	return Quaternion((hinge.end_dir as Vector3).normalized(), d.normalized())


func _hinge_case() -> void:
	var rig := _bare_rig()
	await get_tree().process_frame
	var skeleton := rig.skeleton()
	var correctives := skeleton.get_node(^"BodyCorrectives") as BodyCorrectives
	var seen := {}
	correctives.modification_processed.connect(func() -> void:
		for hinge: Dictionary in correctives._hinges:
			seen[hinge.lower] = [skeleton.get_bone_pose_rotation(hinge.lower),
				skeleton.get_bone_pose_rotation(hinge.fix)])
	# Through the modifier pass: poses set, what it drew read back.
	var drawn := func(poses: Dictionary) -> Dictionary:
		for lower: int in poses:
			skeleton.set_bone_pose_rotation(lower, poses[lower])
		await get_tree().process_frame
		await get_tree().process_frame
		return seen
	var half_way := {}
	var past := {}
	var sideways := {}
	var back := {}
	for hinge: Dictionary in correctives._hinges:
		var axis: Vector3 = hinge.axis
		var aside: Vector3 = (hinge.u as Vector3).cross(axis).normalized()
		half_way[hinge.lower] = _bent(hinge, 110.0, axis)
		past[hinge.lower] = _bent(hinge, 175.0, axis)
		# About an axis mostly off the hinge, as a running forearm is.
		sideways[hinge.lower] = _bent(hinge, 130.0, axis * 0.15 + aside)
		back[hinge.lower] = _bent(hinge, -50.0, axis)
	var ratio_low := INF
	var ratio_high := 0.0
	var out: Dictionary = await drawn.call(half_way)
	for hinge: Dictionary in correctives._hinges:
		var whole := ((out[hinge.lower][0] as Quaternion) * (hinge.lower_q as Quaternion).inverse()).get_angle()
		var half := ((out[hinge.lower][1] as Quaternion) * (hinge.fix_q as Quaternion).inverse()).get_angle()
		ratio_low = minf(ratio_low, half / maxf(whole, 0.001))
		ratio_high = maxf(ratio_high, half / maxf(whole, 0.001))
	_report(correctives._hinges.size() == 4 and ratio_low > 0.4 and ratio_high < 0.6, "corrective bone turns half",
		"%d hinges, %.2f to %.2f" % [correctives._hinges.size(), ratio_low, ratio_high])
	var most := 0.0
	out = await drawn.call(past)
	for hinge: Dictionary in correctives._hinges:
		most = maxf(most, _flex(skeleton, hinge, out[hinge.lower][0]))
	_report(most < 156.0, "a fold past the stop is held", "175 deg drawn at %.0f" % most)
	var moved := 0.0
	out = await drawn.call(sideways)
	for hinge: Dictionary in correctives._hinges:
		moved = maxf(moved, rad_to_deg((out[hinge.lower][0] as Quaternion).angle_to(sideways[hinge.lower])))
	_report(moved < 1.0, "a fold out of the hinge's plane is kept", "moved %.1f deg" % moved)
	moved = 0.0
	out = await drawn.call(back)
	for hinge: Dictionary in correctives._hinges:
		moved = maxf(moved, rad_to_deg((out[hinge.lower][0] as Quaternion).angle_to(back[hinge.lower])))
	_report(moved < 1.0, "a clip's own bend direction is kept", "moved %.1f deg" % moved)
	# The same pose as a ragdoll would leave it.
	var worst_back := 0.0
	for hinge: Dictionary in correctives._hinges:
		skeleton.set_bone_pose_rotation(hinge.lower, back[hinge.lower])
		correctives._pose_hinge(skeleton, hinge, true)
		worst_back = minf(worst_back, _flex(skeleton, hinge, skeleton.get_bone_pose_rotation(hinge.lower)))
	_report(worst_back > -4.0, "a ragdoll's backwards joint is drawn straight",
		"50 deg back drawn at %.1f" % worst_back)
	rig.queue_free()


## How far outside the football a point is (m, negative inside), along the
## line from its centre.
func _off_ball(point: Vector3, ball: Transform3D) -> float:
	var q := ball.affine_inverse() * point
	var k := sqrt((q.x * q.x + q.y * q.y) / pow(Tuning.BALL_SEMI_MINOR, 2.0) + q.z * q.z / pow(Tuning.BALL_SEMI_MAJOR, 2.0))
	return q.length() * (1.0 - 1.0 / maxf(k, 0.001))


## Fingertip distances off the ball for one hand of `correctives`, from the
## angles it has settled on (skeleton poses are only its own inside the pass).
func _tips(skeleton: Skeleton3D, correctives: BodyCorrectives, side: int, ball: Transform3D) -> Array[float]:
	var hand: Dictionary = correctives._hands[side]
	var root := skeleton.global_transform * skeleton.get_bone_global_pose(hand.hand)
	var out: Array[float] = []
	for digit: Dictionary in hand.digits:
		var angle: Vector2 = digit.angle
		var first := root * Transform3D(Basis((digit.a_rest as Quaternion)
			* Quaternion(digit.a_axis as Vector3, angle.x)), digit.a_origin)
		var second := first * Transform3D(Basis((digit.b_rest as Quaternion)
			* Quaternion(digit.b_axis as Vector3, angle.y)), digit.b_origin)
		out.append(_off_ball(second * (digit.tip as Vector3), ball))
	return out


func _wrap_case() -> void:
	var rig := _bare_rig()
	await get_tree().process_frame
	var skeleton := rig.skeleton()
	var correctives := skeleton.get_node(^"BodyCorrectives") as BodyCorrectives
	var hand: Dictionary = correctives._hands[0]
	var pose := skeleton.global_transform * skeleton.get_bone_global_pose(hand.hand)
	var normal := ((hand.palm as Vector3) - Vector3.UP * 0.075).normalized()
	# A little off the palm, so the fingers have to close to reach it.
	var ball := Node3D.new()
	add_child(ball)
	ball.add_to_group(&"ball")
	ball.global_position = pose * (Vector3.UP * 0.085 + normal * (Tuning.BALL_SEMI_MINOR + 0.036))
	var before := correctives.mean_curl(0)
	for i in 40:
		await get_tree().process_frame
	var tips := _tips(skeleton, correctives, 0, ball.global_transform)
	_report(correctives.mean_curl(0) > before + 0.15 and correctives.mean_curl(0) > correctives.mean_curl(1) + 0.15,
		"fingers close on a ball in the hand", "curl %.2f, other hand %.2f" % [correctives.mean_curl(0), correctives.mean_curl(1)])
	var list := ""
	for t in tips:
		list += " %.0f" % (1000.0 * t)
	_report(tips.min() > -0.012, "no fingertip through the ball", "tips off the ball (mm):" + list)
	ball.remove_from_group(&"ball")
	ball.queue_free()
	rig.queue_free()


func _spawn(at: Vector3) -> PlayerController:
	var player: PlayerController = PlayerScene.instantiate()
	player.team = Tuning.Team.HOME
	add_child(player)
	player.set_brain(Still.new())
	player.global_position = at
	return player


func _carry_case() -> void:
	var carrier := _spawn(Vector3(20.0, 0.0, 0.0))
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = carrier.global_position + Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	carrier.give_possession(ball)
	for i in 90:
		await get_tree().physics_frame
	await get_tree().process_frame
	var skeleton := (carrier.get_node(^"Rig") as HumanoidRig).skeleton()
	var correctives := skeleton.get_node(^"BodyCorrectives") as BodyCorrectives
	for side in 2:
		var tips := _tips(skeleton, correctives, side, ball.global_transform.orthonormalized())
		var on := 0
		var text := ""
		for t in tips:
			on += int(t > -0.015 and t < 0.045)
			text += " %.0f" % (1000.0 * t)
		var hand: Dictionary = correctives._hands[side]
		var palm: Vector3 = skeleton.global_transform * (skeleton.get_bone_global_pose(hand.hand) * (hand.palm as Vector3))
		var palm_off := _off_ball(palm, ball.global_transform.orthonormalized())
		_report(palm_off > -0.012 and palm_off < 0.02, "carry: %s palm on the ball" % ("left" if side == 0 else "right"),
			"palm %.0f mm off the ball" % (1000.0 * palm_off))
		_report(on >= 3 and tips.min() > -0.02, "carry: %s fingers on the ball" % ("left" if side == 0 else "right"),
			"tips off the ball (mm):%s" % text)
	carrier.queue_free()
	ball.queue_free()


## The deepest any of this player's arm points is inside the other's capsules.
func _arm_depth(player: PlayerController) -> float:
	var skeleton := (player.get_node(^"Rig") as HumanoidRig).skeleton()
	var capsules := LimbClearance.capsules_near(player)
	var worst := 0.0
	for side in ["Left", "Right"]:
		var elbow := skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(side + "LowerArm")).origin
		var hand := skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(side + "Hand"))
		var wrist := hand.origin
		var down := hand.basis.y.normalized()
		for spec: Array in [[elbow, LimbClearance.ELBOW_RADIUS], [elbow.lerp(wrist, 0.5), 0.040],
				[wrist, 0.033], [wrist + down * 0.075, 0.034], [wrist + down * 0.165, 0.018]]:
			worst = maxf(worst, LimbClearance._out(spec[0], spec[1], capsules).length())
	return worst


func _clearance_case() -> void:
	var near := _spawn(Vector3(-20.0, 0.0, 0.0))
	# His chest where the first player's right arm hangs.
	var other := _spawn(Vector3(-19.66, 0.0, -0.04))
	near.add_collision_exception_with(other)
	other.add_collision_exception_with(near)
	var anim := near.get_node(^"PlayerAnimation") as PlayerAnimation
	var found := 0.0
	var left := 0.0
	for i in 90:
		await get_tree().physics_frame
		await get_tree().process_frame
		if i > 45:
			found = maxf(found, anim.limb_clearance_depth)
			left = maxf(left, _arm_depth(near))
	_report(found > 0.04, "clearance finds the overlap", "%.0f mm inside before the push" % (1000.0 * found))
	_report(left < 0.035, "arm moved out to his surface", "%.0f mm left inside" % (1000.0 * left))
	near.queue_free()
	other.queue_free()


## The lowest bend of any of the four hinges as the pose stands, degrees.
func _lowest_flex(skeleton: Skeleton3D, correctives: BodyCorrectives) -> float:
	var low := INF
	for hinge: Dictionary in correctives._hinges:
		low = minf(low, _flex(skeleton, hinge, skeleton.get_bone_pose_rotation(hinge.lower)))
	return low


func _ragdoll_case() -> void:
	var rig := _bare_rig()
	rig.position = Vector3(40.0, 0.0, 0.0)
	await get_tree().process_frame
	var skeleton := rig.skeleton()
	var ragdoll := PhysicsRagdoll.new()
	var built := ragdoll.build(skeleton)
	for i in 3:
		await get_tree().physics_frame
	var correctives := skeleton.get_node(^"BodyCorrectives") as BodyCorrectives
	_report(built and correctives.get_index() > ragdoll.simulator.get_index(),
		"correctives run after the ragdoll", "")
	var lowest := [INF, INF]   # simulated, drawn
	ragdoll.simulator.modification_processed.connect(func() -> void:
		lowest[0] = minf(lowest[0], _lowest_flex(skeleton, correctives)))
	correctives.modification_processed.connect(func() -> void:
		lowest[1] = minf(lowest[1], _lowest_flex(skeleton, correctives)))
	ragdoll.start(Vector3(0.0, 1.0, 3.0))
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	var rng := RandomNumberGenerator.new()
	rng.seed = 10
	for i in 240:
		await get_tree().physics_frame
		ragdoll.step(dt)
		if i % 12 == 0:
			# Hard knocks on the forearms and shins, from all round.
			for bone: StringName in [&"LeftLowerArm", &"RightLowerArm", &"LeftLowerLeg", &"RightLowerLeg"]:
				ragdoll.apply_impact(bone, Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.3, 0.8),
					rng.randf_range(-1.0, 1.0)).normalized() * 12.0)
	_report(lowest[1] > -4.0, "drawn hinges never bend backwards",
		"physics reached %.1f deg, drawn %.1f deg" % [lowest[0], lowest[1]])
	rig.queue_free()
