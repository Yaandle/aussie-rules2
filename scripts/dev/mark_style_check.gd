extends Node3D

## Dev-only headless check of the two marking styles side by side (the Build 9
## brief's "marking test", 2026-12-19): the same delivery taken with A (the
## safe mark, a hold) and with Y (the aggressive leap, pressed on the cue),
## alone and against a rival. A runner runs onto a kick led to where he will
## be; the check prints, for each style, what happened and what it cost:
##
##   outcome  mark A / mark Y / spill / miss / rival (the other man took it)
##   hands    how high the hands were when the ball was taken (m)
##   peak     how high the body went (pelvis origin, m)
##   pace     speed along the run before, at the take, and 0.5 s and 1.0 s
##            after (m/s, signed: negative = going back the other way, which
##            is the walk-back off a legal mark)
##   carry    metres the body ran on past the take before it turned back
##   free     seconds from the take (or the ball's arrival) until the player
##            can act again (no action, no stun, not on the ragdoll)
##   steps    recovery steps the muscles took; down = went to ground
##   spin     on the ragdoll (a knock, a stagger, a fall): the fastest any
##            body turned (rad/s) and moved (m/s), to catch a pop
##
##   godot --headless --path . res://scenes/dev/mark_style_check.tscn --fixed-fps 60 -- [--model=9thbuild] [--only=sprint]
##
## Numbers only, nothing graded: run it before and after a marking change and
## compare. Scripted brains, so a Safe hold goes down the AI's path (no
## HumanBrain timing grade), and the Y press lands on the cue instant
## (arrival - ACTION_CONTACT[MARK_AGGRESSIVE]).

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

const RUN_IN := 150          # frames to reach pace before the kick
const AFTER := 150           # frames watched after the ball arrives
const HOLD_LEAD := 0.9       # s before arrival the A hold starts
const CHEST := 0.0           # m above the hands' own height at arrival
const HIGH := 1.35           # m above them: over the hands, a leap's ball
const KICK_DISTANCE := 25.0  # m from the kick to the catch

## name, runner gait (0 stand, 0.6 jog, 1 sprint), ball over the hands (m),
## flight (s), kick from ("behind" = a lead over the shoulder, "front"),
## rival: [] or [offset from the arrival point (x side, z along the run), style "A"/"Y"]
const CASES := [
	["sprint, led chest", 1.0, CHEST, 1.5, "behind", []],
	["jog, led chest", 0.6, CHEST, 1.5, "behind", []],
	["jog, chest from front", 0.6, CHEST, 1.3, "front", []],
	["stand, high", 0.0, HIGH, 1.4, "front", []],
	["stand, chest, rival beside (A)", 0.0, CHEST, 1.3, "front", [Vector3(0.8, 0.0, 0.0), "A"]],
	["jog, high, rival under it (Y)", 0.6, HIGH, 1.5, "front", [Vector3(0.7, 0.0, 0.0), "Y"]],
	["sprint, chest, rival arriving (A)", 1.0, CHEST, 1.5, "behind", [Vector3(0.9, 0.0, 0.0), "A"]],
]


class RunBrain extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0
	var steer_to := Vector3.INF
	var hold_safe := false
	var press_aggressive := false

	func wish_direction(controller: PlayerController) -> Vector3:
		if pace <= 0.0:
			return Vector3.ZERO
		if steer_to.is_finite():
			var d := steer_to - controller.global_position
			d.y = 0.0
			# Run onto the ball, the way a player follows the drop; close in,
			# carry on the way he was going.
			if d.length() > 0.6 and d.normalized().dot(direction) > 0.0:
				return d.normalized()
		return direction

	func gait() -> float:
		return pace

	func wants_mark_safe() -> bool:
		return hold_safe

	func wants_mark_aggressive() -> bool:
		if press_aggressive:
			press_aggressive = false
			return true
		return false


var model := "9thbuild"
var only := ""
var _events := {}


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--model="):
			model = arg.substr(8)
		elif arg.begins_with("--only="):
			only = arg.substr(7)
	CharacterProfile.model_id = model
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 1.0, 400.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	await _warm_up()
	print("mark_style_check  model %s" % model)
	print("%-36s %-5s | %-7s | hands  peak | pace before/take/+0.5/+1.0 | carry | free | steps down | spin  vmax" % ["case", "style", "outcome"])
	var lane := 0
	for spec: Array in CASES:
		if only != "" and not String(spec[0]).contains(only):
			continue
		for style: String in ["A", "Y"]:
			await _run(spec, style, Vector3(float(lane) * 24.0 - 170.0, 0.0, 150.0))
			lane += 1
	get_tree().quit()


## The first players a fresh scene builds can read garbled transforms when
## moved in the frame they're made (LESSONS, "Same-frame construction race").
func _warm_up() -> void:
	var spare: Array[PlayerController] = []
	for i in 3:
		var p: PlayerController = PlayerScene.instantiate()
		add_child(p)
		p.global_position = Vector3(float(i) * 3.0, 0.0, -180.0)
		spare.append(p)
	for i in 4:
		await get_tree().physics_frame
	for p in spare:
		p.queue_free()
	await get_tree().physics_frame


func _run(spec: Array, style: String, start: Vector3) -> void:
	var gait: float = spec[1]
	var runner: PlayerController = PlayerScene.instantiate()
	runner.team = Tuning.Team.HOME
	add_child(runner)
	runner.global_position = start
	var brain := RunBrain.new()
	brain.direction = Vector3.FORWARD
	brain.pace = gait
	runner.set_brain(brain)

	var rival: PlayerController = null
	var rival_brain: RunBrain = null
	var rival_spec: Array = spec[5]
	if not rival_spec.is_empty():
		rival = PlayerScene.instantiate()
		rival.team = Tuning.Team.AWAY
		add_child(rival)
		rival.global_position = start + Vector3(12.0, 0.0, 0.0)
		rival_brain = RunBrain.new()
		rival.set_brain(rival_brain)

	_events = {"runner": "", "rival": "", "t_take": -1.0, "hands": 0.0, "take_speed": 0.0}
	runner.mark_caught.connect(func(tier: Tuning.Action, _legal: bool) -> void:
		if _events.runner == "" and _events.rival == "":
			_events.runner = "mark A" if tier == Tuning.Action.MARK_SAFE else \
				("mark Y" if tier == Tuning.Action.MARK_AGGRESSIVE else "mark X")
			_events.hands = runner.catch_point_position().y
			_events.take_speed = -runner.velocity.z)
	runner.mark_missed.connect(func(_tier: Tuning.Action) -> void:
		if _events.runner == "":
			_events.runner = "miss")
	if runner.has_signal(&"mark_spilled"):
		runner.connect(&"mark_spilled", func(_tier: Tuning.Action) -> void:
			if _events.runner == "":
				_events.runner = "spill"
				_events.hands = runner.catch_point_position().y)
	if rival != null:
		rival.mark_caught.connect(func(_tier: Tuning.Action, _legal: bool) -> void:
			if _events.runner == "" and _events.rival == "":
				_events.rival = "rival")

	for i in RUN_IN:
		await get_tree().physics_frame

	var flight: float = spec[3]
	var pre := -runner.velocity.z
	var run_v := Vector3(runner.velocity.x, 0.0, runner.velocity.z)
	var arrival: Vector3 = runner.catch_point_position() + run_v * flight + Vector3.UP * float(spec[2])
	var from_dir := Vector3.FORWARD if spec[4] == "behind" else Vector3.BACK
	var origin := arrival - from_dir * KICK_DISTANCE
	origin.y = 1.0
	if rival != null:
		var spot: Vector3 = arrival + (rival_spec[0] as Vector3)
		spot.y = 0.0
		rival.global_position = spot
		rival.velocity = Vector3.ZERO
		rival.face_toward(origin)

	var ball := BallScene.instantiate() as Ball
	add_child(ball)
	ball.global_position = origin
	var v := _solve_launch(origin, arrival, flight)
	ball.launch(v.normalized(), v.length(), Vector3.ZERO, null, true)

	var press_frame := int(round((flight - Tuning.action_contact_time(Tuning.Action.MARK_AGGRESSIVE)) * 60.0))
	var hold_from := int(round((flight - HOLD_LEAD) * 60.0))
	var arrive_frame := int(round(flight * 60.0))
	var peak := 0.0
	var steps := 0
	var stepping := false
	var down := false
	var spin := 0.0
	var spin_body := ""
	var vmax := 0.0
	var free_t := -1.0
	var after_speed := -INF
	var later_speed := -INF
	var take_z := INF
	var carry := 0.0
	var take_frame := -1
	var total := arrive_frame + AFTER
	for frame in total:
		brain.steer_to = ball.predicted_drop(arrival.y) if ball.is_airborne() else Vector3.INF
		if style == "A":
			brain.hold_safe = frame >= hold_from and frame <= arrive_frame + 40
		elif frame == press_frame:
			brain.press_aggressive = true
		if rival_brain != null:
			if rival_spec[1] == "A":
				rival_brain.hold_safe = frame >= hold_from and frame <= arrive_frame + 40
			elif frame == press_frame:
				rival_brain.press_aggressive = true
		await get_tree().physics_frame
		peak = maxf(peak, runner.global_position.y - start.y)
		var stepping_now := runner._step_velocity != Vector3.ZERO
		if stepping_now and not stepping:
			steps += 1
		stepping = stepping_now
		down = down or runner.is_ragdolled() and runner.ragdoll_controller() != null \
			and runner.ragdoll_controller().phase() != PlayerRagdoll.Phase.REACTING
		var rc := runner.ragdoll_controller()
		if rc != null and rc.ragdoll() != null and (runner.is_ragdolled() or rc.is_reacting()):
			var bodies: Dictionary = rc.ragdoll().bodies
			for bone: String in bodies:
				var pb: PhysicalBone3D = bodies[bone]
				if pb.angular_velocity.length() > spin:
					spin = pb.angular_velocity.length()
					spin_body = bone
				vmax = maxf(vmax, pb.linear_velocity.length())
		if take_frame < 0 and (_events.runner != "" or _events.rival != ""):
			take_frame = frame
			take_z = runner.global_position.z
		if take_z < INF:
			carry = maxf(carry, take_z - runner.global_position.z)
		var settled_from := take_frame if take_frame >= 0 else arrive_frame
		if frame < settled_from:
			continue
		var t := float(frame - settled_from) / 60.0
		var speed := -runner.velocity.z
		if after_speed == -INF and t >= 0.5:
			after_speed = speed
		if later_speed == -INF and t >= 1.0:
			later_speed = speed
		if free_t < 0.0 and runner.current_action() == Tuning.Action.NONE \
				and runner._stun_timer <= 0.0 and not runner.is_ragdolled() and frame > settled_from:
			free_t = t
	var outcome: String = _events.runner if _events.runner != "" else (_events.rival if _events.rival != "" else "none")
	print("%-36s %-5s | %-7s | %4.2f  %4.2f | %4.1f / %4.1f / %4.1f / %4.1f    | %4.1f  | %4s | %d     %-4s | %4.1f  %4.1f %s" % [
		spec[0], style, outcome, _events.hands, peak, pre, _events.take_speed, after_speed, later_speed,
		carry, "%.2f" % free_t if free_t >= 0.0 else "-", steps, "DOWN" if down else "", spin, vmax, spin_body])
	runner.queue_free()
	if rival != null:
		rival.queue_free()
	ball.queue_free()
	for i in 4:
		await get_tree().physics_frame


## Launch velocity that puts the ball at `to` after `flight` seconds, with the
## ball's own drag (Ball._integrate_forces, no spin): a ballistic guess,
## corrected by the miss a few times.
func _solve_launch(from: Vector3, to: Vector3, flight: float) -> Vector3:
	var v := (to - from) / flight
	v.y += 0.5 * Tuning.GRAVITY * flight
	for i in 8:
		var landed := _simulate(from, v, flight)
		v += (to - landed) / flight
	return v


func _simulate(from: Vector3, v0: Vector3, flight: float) -> Vector3:
	var pos := from
	var vel := v0
	var step := 1.0 / 60.0
	for i in int(round(flight * 60.0)):
		var speed := vel.length()
		if speed > 0.05:
			vel += (-vel * speed * Tuning.BALL_DRAG_COEFF / Tuning.BALL_MASS) * step
		vel.y -= Tuning.GRAVITY * step
		pos += vel * step
	return pos
