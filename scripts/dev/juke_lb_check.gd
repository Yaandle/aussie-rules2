extends Node3D

## Dev check for the juke and spin needing LB (2026-12-17, Tuning.JUKE_NEEDS_LB;
## playtest: "when I have the ball and flick the right stick to move the camera,
## I trigger a juke or a spin by accident"). Real players on a floor, a real
## HumanBrain carrier and a real 3rd-person BroadcastCamera on him; the right
## stick and the buttons are pressed as a pad presses them (Input.action_press
## on the actions, so InputManager's flick detector sees a real gesture). Only
## the carrier's run is scripted.
##
## Counted, each a rising edge of is_evading() / is_spinning():
##  1. LB up, carrying and running: right-stick flicks right, left, back,
##     right. Jukes + spins must be 0 (the stick is the camera).
##  2. LB held, carrying and running: a flick right is a juke, a flick back
##     (after the spin's cooldown) a spin. Both must still happen.
##  3. LB held without the ball, then the ball arrives on the frame of a
##     flick, and again the frame after one (the bump's flick): no juke.
##  4. Kick stance with LB held (the snap/banana curve): a flick is no juke,
##     and the curve still reads LB.
##  5. The camera: holding the right stick turns the view with LB up, and with
##     LB held while carrying it doesn't (the look timer keeps running).
## Exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/juke_lb_check.tscn --fixed-fps 60 --quit-after 6000

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")
const CameraScene := preload("res://scenes/camera/broadcast_camera.tscn")

const STICK := {
	"right": [&"camera_right"], "left": [&"camera_left"], "back": [&"camera_down"],
}


## A real HumanBrain (every button read through Input / InputManager); only
## the run is scripted.
class Runner extends HumanBrain:
	var direction := Vector3(0.0, 0.0, -1.0)
	var pace := 1.0

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace


var _failures := 0
var _carrier: PlayerController
var _ball: Ball
var _camera: BroadcastCamera
var _jukes := 0
var _spins := 0
var _was_evading := false
var _was_spinning := false


func _ready() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 1.0, 400.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	# LESSONS.md's same-frame construction race.
	for i in 3:
		var throwaway := PlayerScene.instantiate()
		add_child(throwaway)
		throwaway.queue_free()
	await get_tree().physics_frame
	InputManager.gameplay_input_enabled = true

	_carrier = PlayerScene.instantiate()
	_carrier.team = Tuning.Team.HOME
	add_child(_carrier)
	_carrier.set_brain(Runner.new())
	_carrier.global_position = Vector3(0.0, 0.0, 150.0)
	_ball = BallScene.instantiate()
	add_child(_ball)
	_ball.global_position = _carrier.global_position + Vector3.UP
	_camera = CameraScene.instantiate()
	add_child(_camera)
	_camera.target = _carrier
	_camera.ball = _ball
	_carrier.camera = _camera.camera()
	await get_tree().physics_frame
	_carrier.give_possession(_ball)
	await _frames(60)

	# 1. LB up: no juke, no spin.
	_reset_counts()
	for dir: String in ["right", "left", "back", "right"]:
		await _flick(dir)
		await _frames(70)
	_report("LB up, carrying: 4 flicks juke/spin nothing", _jukes == 0 and _spins == 0,
		"jukes %d spins %d" % [_jukes, _spins])

	# 2. LB held: still a juke and a spin.
	_reset_counts()
	_lb(true)
	await _frames(3)
	await _flick("right")
	await _frames(80)
	await _flick("back")
	await _frames(40)
	_lb(false)
	_report("LB held, carrying: flick right jukes, flick back spins", _jukes == 1 and _spins == 1,
		"jukes %d spins %d" % [_jukes, _spins])
	await _frames(160)   # the spin's cooldown

	# 3. LB held without the ball; it arrives with the flick, or a frame after.
	for after in [0, 1]:
		_carrier.drop_ball()
		_ball.global_position = _carrier.global_position + Vector3(0.0, 1.0, -30.0)
		await _frames(30)
		_reset_counts()
		_lb(true)
		await _frames(3)
		if after == 0:
			_carrier.give_possession(_ball)
			await _flick("right")
		else:
			await _flick("right", func() -> void: _carrier.give_possession(_ball))
		await _frames(30)
		_lb(false)
		_report("LB held, ball arrives %s the flick: no juke" % ("with" if after == 0 else "a frame after"),
			_jukes == 0 and _spins == 0 and _carrier.is_carrying(),
			"jukes %d spins %d carrying %s" % [_jukes, _spins, _carrier.is_carrying()])
		await _frames(80)

	# 4. Kick stance with LB held: the curve, never a juke.
	_reset_counts()
	if not _carrier.is_carrying():
		_carrier.give_possession(_ball)
		await _frames(10)
	Input.action_press(&"kick_stance")
	await _frames(12)
	_lb(true)
	await _frames(3)
	var curve_read := (_carrier.get("_brain") as PlayerBrain).wants_kick_curve()
	var aiming := _carrier.is_kick_aiming()
	await _flick("right")
	await _frames(20)
	_lb(false)
	Input.action_release(&"kick_stance")
	_report("kick stance + LB: curve read, no juke", aiming and curve_read and _jukes == 0 and _spins == 0,
		"aiming %s curve %s jukes %d spins %d" % [aiming, curve_read, _jukes, _spins])
	await _frames(60)

	# 5. The camera: the stick turns it with LB up, not with LB held carrying.
	if not _carrier.is_carrying():
		_carrier.give_possession(_ball)
		await _frames(10)
	for lb in [false, true]:
		await _frames(60)
		if lb:
			_lb(true)
		Input.action_press(&"camera_right", 0.8)
		await _frames(20)
		var idle := float(_camera.get("_look_idle"))
		Input.action_release(&"camera_right")
		_lb(false)
		var ok := (idle > 0.25) if lb else (idle < 0.05)
		_report("camera, stick held, LB %s: %s" % ["held" if lb else "up", "no look" if lb else "looks"], ok,
			"look idle %.2f s" % idle)

	print("juke_lb_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _physics_process(_delta: float) -> void:
	if _carrier == null:
		return
	var e := _carrier.is_evading()
	var s := _carrier.is_spinning()
	if e and not _was_evading:
		_jukes += 1
	if s and not _was_spinning:
		_spins += 1
	_was_evading = e
	_was_spinning = s


func _reset_counts() -> void:
	_jukes = 0
	_spins = 0


## A flick: the stick from neutral to full in one frame, held 3 frames, let go.
## `on_second_frame` runs on the frame after the flick lands.
func _flick(dir: String, on_second_frame: Callable = Callable()) -> void:
	for action: StringName in STICK[dir]:
		Input.action_press(action, 1.0)
	await get_tree().physics_frame
	if on_second_frame.is_valid():
		on_second_frame.call()
	await _frames(2)
	for action: StringName in STICK[dir]:
		Input.action_release(action)
	await _frames(6)


## LB as the pad presses it: every action bound to joypad button 9
## (bump_stance, kick_curve, toggle_opposition).
func _lb(down: bool) -> void:
	for action in InputMap.get_actions():
		for ev in InputMap.action_get_events(action):
			if ev is InputEventJoypadButton and (ev as InputEventJoypadButton).button_index == JOY_BUTTON_LEFT_SHOULDER:
				if down:
					Input.action_press(action)
				else:
					Input.action_release(action)
				break


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _report(name: String, ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
	print("  %s %s  (%s)" % ["PASS" if ok else "FAIL", name, detail])
