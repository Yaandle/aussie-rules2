extends Node3D

## Headless check for the juke as a step (2026-12-28 playtest: "the side step
## should be a step, one leg out wide and then a hard step, not just a change
## of direction"). A carrier runs full pace at -Z and flicks left or right; the
## check reads PlayerAnimation's juke-step pass and the solved pose, and that the
## cut itself (path, pace, window) is exactly what it was:
##  - the step runs for a cut either way, its weight peaks, hips sink, and it is
##    over again by EVADE_DURATION + JUKE_STEP_TAIL + a few frames,
##  - JUKE_SIDESTEP (2026-12-29, "step out with one leg far to the opposite side
##    then push off it, staying straight"): the foot OPPOSITE the cut (right foot
##    for a cut left) goes out across the run at least STEP_OUT_MIN and further
##    than the other foot, the body then goes JUKE_STEP_LATERAL across to the cut
##    side while its facing and its run stay straight (the old turn, with the foot
##    on the cut's own side, is still checked when the switch is off),
##  - nothing happens with no flick, and Build 7 (not in JUKE_STEP_MODELS) is left alone.
## Pass/fail is printed per case; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/juke_step_check.tscn --fixed-fps 60

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

const STEP_OUT_MIN := 0.35   ## m the stepping ankle must get out from the hips' line
const HIP_DROP_MIN := 0.05   ## m


class Runner extends PlayerBrain:
	var flick_now := Vector2.ZERO

	func wish_direction(_controller: PlayerController) -> Vector3:
		return Vector3(0.0, 0.0, -1.0)

	func gait() -> float:
		return 1.0

	func evade_flick() -> Vector2:
		var flick := flick_now
		flick_now = Vector2.ZERO
		return flick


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
	CharacterProfile.model_id = "8thbuild"
	for i in 3:
		var throwaway := PlayerScene.instantiate()
		add_child(throwaway)
		throwaway.queue_free()
	await get_tree().physics_frame
	await _case("juke left", Vector2(-1.0, 0.0), "8thbuild", true)
	await _case("juke right", Vector2(1.0, 0.0), "8thbuild", true)
	await _case("no flick", Vector2.ZERO, "8thbuild", false)
	await _case("Build 9 juke left", Vector2(-1.0, 0.0), "9thbuild", true)
	await _case("Build 7 juke left (not stepped)", Vector2(-1.0, 0.0), "7thbuild", false)
	print("juke_step_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _case(label: String, flick: Vector2, model: String, expect_step: bool) -> void:
	CharacterProfile.model_id = model
	var carrier: PlayerController = PlayerScene.instantiate()
	carrier.team = Tuning.Team.HOME
	add_child(carrier)
	var brain := Runner.new()
	carrier.set_brain(brain)
	carrier.global_position = Vector3(0.0, 0.0, 30.0)
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = carrier.global_position + Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	carrier.give_possession(ball)
	for i in 80:
		await get_tree().physics_frame
	var anim: PlayerAnimation = carrier.get_node(^"PlayerAnimation") as PlayerAnimation
	var skeleton := anim._skeleton_or_null()
	var run_speed := Vector2(carrier.velocity.x, carrier.velocity.z).length()
	var side := -1.0 if flick.x > 0.0 else 1.0   # +1 = cut to the left
	var left_bone := skeleton.find_bone(&"LeftFoot") if skeleton != null else -1
	var right_bone := skeleton.find_bone(&"RightFoot") if skeleton != null else -1
	var peak_w := 0.0
	var out_left := 0.0
	var out_right := 0.0
	var cut_angle := 0.0
	var cut_speed := 0.0
	var face_dev := 0.0
	var start_yaw := carrier.rotation.y
	var active_frames := 0
	var last_active := -1
	var origin := carrier.global_position
	var total := 70
	for f in total:
		if f == 4 and flick != Vector2.ZERO:
			brain.flick_now = flick
		await get_tree().physics_frame
		await get_tree().process_frame
		peak_w = maxf(peak_w, anim.juke_step_weight)
		if anim.juke_step_active():
			active_frames += 1
			last_active = f
			if skeleton != null and left_bone >= 0:
				var base := carrier.global_position
				# Left of -Z is -X: `lat` points to the cut side. The old step planted
				# on that side, the side step plants on the other (JUKE_SIDESTEP).
				var lat := Vector3(-side, 0.0, 0.0)
				if Tuning.JUKE_SIDESTEP:
					lat = -lat
				var l := skeleton.global_transform * skeleton.get_bone_global_pose(left_bone).origin
				var r := skeleton.global_transform * skeleton.get_bone_global_pose(right_bone).origin
				out_left = maxf(out_left, (l - base).dot(lat))
				out_right = maxf(out_right, (r - base).dot(lat))
		face_dev = maxf(face_dev, absf(rad_to_deg(angle_difference(start_yaw, carrier.rotation.y))))
		if carrier.is_evading() and f >= 4 + int(0.2 * 60.0) and cut_angle == 0.0:
			var v := Vector3(carrier.velocity.x, 0.0, carrier.velocity.z)
			cut_speed = v.length()
			cut_angle = rad_to_deg(Vector3(0.0, 0.0, -1.0).angle_to(v))
	var step_ok := false
	var detail := ""
	if expect_step:
		# The foot that goes out: the cut's own side for the old step (left foot for
		# a cut left), the opposite side for the side step (right foot for a cut left).
		var left_goes := (side > 0.0) != Tuning.JUKE_SIDESTEP
		var cut_side_foot := out_left if left_goes else out_right
		var other_foot := out_right if left_goes else out_left
		step_ok = peak_w > 0.8 and anim.juke_step_foot_out >= STEP_OUT_MIN \
			and anim.juke_step_hip_drop >= HIP_DROP_MIN and cut_side_foot >= STEP_OUT_MIN \
			and cut_side_foot > other_foot + 0.1 and last_active >= 0 and not anim.juke_step_active()
		var want_angle := Tuning.EVADE_ANGLE_DEG
		var path_ok := absf(cut_angle - want_angle) < 8.0 \
			and absf(cut_speed - run_speed * Tuning.EVADE_SPEED_KEEP) < 0.5
		if Tuning.JUKE_SIDESTEP:
			# The body ends up JUKE_STEP_LATERAL to the cut side on a run that is still
			# straight, and the facing never swung round to the cut.
			var across := (carrier.global_position - origin).dot(Vector3(-side, 0.0, 0.0))
			var heading := Vector3(carrier.velocity.x, 0.0, carrier.velocity.z)
			var heading_off := rad_to_deg(Vector3(0.0, 0.0, -1.0).angle_to(heading)) if heading.length() > 0.5 else 0.0
			path_ok = absf(across - Tuning.JUKE_STEP_LATERAL) < 0.4 and heading_off < 8.0 and face_dev < 6.0
			cut_angle = heading_off
			cut_speed = across
		detail = "weight peak %.2f, ankle out %.2f m (stepping foot %.2f, other %.2f), hips down %.3f m, step ran %d frames; %s" \
			% [peak_w, anim.juke_step_foot_out, cut_side_foot, other_foot, anim.juke_step_hip_drop, active_frames,
			("went %.2f m across, run %.1f deg off straight, facing off by %.1f deg (run %.2f m/s)" % [cut_speed, cut_angle, face_dev, run_speed]) if Tuning.JUKE_SIDESTEP \
			else "cut %.0f deg at %.2f m/s (run %.2f)" % [cut_angle, cut_speed, run_speed]]
		_report(label, step_ok and path_ok, detail)
	else:
		step_ok = peak_w < 0.001 and active_frames == 0
		_report(label, step_ok, "weight peak %.3f, step frames %d%s" % [peak_w, active_frames,
			"" if flick == Vector2.ZERO else ", cut still taken (%.0f deg)" % cut_angle])
	carrier.queue_free()
	ball.queue_free()
	for i in 3:
		await get_tree().physics_frame


func _report(name: String, ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
	print("  [%s] %s: %s" % ["ok" if ok else "FAIL", name, detail])
