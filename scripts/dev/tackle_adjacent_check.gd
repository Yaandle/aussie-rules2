extends Node3D

## Dev check for the human's X tackle at arm's length (2026-12-23 playtest: "when
## I am right next to the player it will still not tackle ... it would almost
## always be successful if they are just standing still"). A human tackler with
## a real X press stands (or chases) just behind a carrier who stands, walks,
## jogs, runs or sprints away; one outcome per case: held / broke / missed /
## none (no tackle started). The wrap assist (Tuning.TACKLE_WRAP_ASSIST) is
## meant to turn the slow-carrier rows from broke/missed into held while a
## carrier pulling away at a sprint still gets away: the run asserts a carrier
## who stands or walks is always held from 0.9 m, and a sprinter never is.
##
##   Godot_console.exe --headless --path . res://scenes/dev/tackle_adjacent_check.tscn --fixed-fps 60
##   ... -- --report   every row   ... -- --off   the assist switched off (the "before")

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")
const PAD_X := 2


class Runner extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0

	func wish_direction(_c: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace


class Pad extends HumanBrain:
	var chase := false
	var _me: PlayerController = null
	var target: PlayerController = null

	func update(controller: PlayerController, _delta: float) -> void:
		_me = controller

	func wish_direction(_c: PlayerController) -> Vector3:
		if not chase or _me == null or not is_instance_valid(target):
			return Vector3.ZERO
		var flat := target.global_position - _me.global_position
		flat.y = 0.0
		return flat.normalized() if flat.length_squared() > 0.0001 else Vector3.ZERO

	func gait() -> float:
		return 1.0 if chase else 0.0

	func look_direction(_c: PlayerController) -> Vector3:
		if _me == null or not is_instance_valid(target):
			return Vector3.ZERO
		var flat := target.global_position - _me.global_position
		flat.y = 0.0
		return flat.normalized() if flat.length_squared() > 0.0001 else Vector3.ZERO


var _report_all := false
var _failures := 0
var _results := {}


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg == "--report":
			_report_all = true
		if arg == "--off":
			Tuning.TACKLE_WRAP_ASSIST = false
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(300.0, 1.0, 300.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	for i in 3:
		var throwaway := PlayerScene.instantiate()
		add_child(throwaway)
		throwaway.queue_free()
	await get_tree().physics_frame
	InputManager.gameplay_input_enabled = true
	# [label, carrier pace, tackler chases?, gap]
	var rows := [
		["standing, tackler still", 0.0, false, 0.9, 1.2],
		["walking away, chased", 0.3, true, 3.0, 1.0], ["jogging away, chased", 0.55, true, 3.0, 1.0],
		["running away, chased", 0.8, true, 3.0, 1.0], ["sprinting away, chased", 1.0, true, 3.0, 1.0],
	]
	for r: Array in rows:
		await _case(r)
	var assist := Tuning.TACKLE_WRAP_ASSIST
	if assist:
		_expect("standing, tackler still", 0.9, "held")
		_expect("walking away, chased", 3.0, "held")
		_expect("jogging away, chased", 3.0, "held")
		_expect("sprinting away, chased", 3.0, "!held")
	print("tackle_adjacent_check: %s (assist %s)" % [
		"all as expected" if _failures == 0 else "%d failed" % _failures, "on" if assist else "OFF"])
	get_tree().quit(1 if _failures > 0 and assist else 0)


func _expect(label: String, gap: float, want: String) -> void:
	var got: String = _results.get("%s %.1f" % [label, gap], "?")
	var ok := (got != "held") if want == "!held" else (got == want)
	print("  %s %s %.1f m should be %s: %s" % ["PASS" if ok else "FAIL", label, gap, want, got])
	if not ok:
		_failures += 1


func _press(down: bool) -> void:
	for action in InputMap.get_actions():
		for ev in InputMap.action_get_events(action):
			if ev is InputEventJoypadButton and (ev as InputEventJoypadButton).button_index == PAD_X:
				if down:
					Input.action_press(action)
				else:
					Input.action_release(action)
				break


func _case(r: Array) -> void:
	_press(false)
	Input.flush_buffered_events()
	for i in 40:
		await get_tree().physics_frame
	var carrier: PlayerController = PlayerScene.instantiate()
	carrier.team = Tuning.Team.HOME
	add_child(carrier)
	var runner := Runner.new()
	runner.direction = Vector3(0, 0, -1)
	runner.pace = 0.0
	carrier.set_brain(runner)
	carrier.global_position = Vector3(0, 0, 0)
	carrier.face_toward(Vector3(0, 0, -50))
	carrier._heading = Vector3(0, 0, -1)
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = Vector3(0, 1.0, 0)
	var tackler: PlayerController = PlayerScene.instantiate()
	tackler.team = Tuning.Team.AWAY
	add_child(tackler)
	var pad := Pad.new()
	pad.target = carrier
	pad.chase = false
	tackler.set_brain(pad)
	tackler.global_position = Vector3(0, 0, r[3])
	tackler.face_toward(Vector3(0, 0, -50))
	tackler._heading = Vector3(0, 0, -1)
	await get_tree().physics_frame
	carrier.give_possession(ball)   # before anyone can gather it off the floor
	for i in 30:
		await get_tree().physics_frame   # land, settle (the chaser stays put until the press)
	var start_gap := (tackler.global_position - carrier.global_position).length()
	runner.pace = r[1]
	runner.direction = Vector3(0, 0, -1) if r[1] > 0.0 else Vector3.ZERO
	pad.chase = r[2]
	var outcome := "none"
	var closest := INF
	var pressed_at := -1
	var gap_at_press := 0.0
	for f in 240:
		await get_tree().physics_frame
		var d := (tackler.global_position - carrier.global_position).length()
		if pressed_at < 0 and d <= r[4]:
			pressed_at = f
			gap_at_press = d
			_press(true)
		if pressed_at >= 0 and f == pressed_at + 5:
			_press(false)
		# Long enough for a contest (TackleContest) to be fought out.
		if pressed_at >= 0 and f > pressed_at + 160:
			break
		closest = minf(closest, (tackler.global_position - carrier.global_position).length())
		if not tackler.last_tackle.is_empty() and tackler.last_tackle.get("resolved", true):
			var t: Dictionary = tackler.last_tackle
			outcome = "missed" if t.get("missed", false) else ("held" if t.get("held", false) else "broke")
			break
	_press(false)
	_results["%s %.1f" % [r[0], r[3]]] = outcome
	if _report_all or true:
		print("  %-26s gap %.1f (pressed at %.2f m) -> %s (closest %.2f m)" % [r[0], r[3], gap_at_press, outcome, closest])
	carrier.queue_free()
	tackler.queue_free()
	ball.queue_free()
	await get_tree().physics_frame
