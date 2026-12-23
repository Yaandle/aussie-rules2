extends Node

## The 3rd-person move stick's frame through the camera states steer_probe's plain
## run doesn't reach (2026-12-22): the opening ball-up (a ruck contest, in a real
## Full Game), then in an empty world kick aim, a set shot and the goal-kick sweep.
## The human is on a real HumanBrain, the rig on CHASE, the move stick held steady
## and every button pressed through Input as a pad would. Each scenario logs, per
## physics frame while the stick is down, the stick frame's turn
## (BroadcastCamera.steer_forward) and the player's run-heading turn, and reports
## the biggest of each plus how the rig ended. Kick aim, the set shot and the sweep
## are cuts by design (the stick re-reads the view he now sees), so what matters is
## one change at the start, nothing mid-way, and the rig back to normal afterwards.
## The empty world is on purpose: in a live match every teleport and kick is a
## stoppage and the scenarios would measure the umpire.
##
## Godot --headless --fixed-fps 60 --path . res://scenes/dev/steer_states_probe.tscn [-- --stick=right]
## Exit code 1 if a scenario fails to reach its state or leaves the rig abnormal.

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const PLAYER := "res://scenes/player/player.tscn"
const BALL := "res://scenes/ball/ball.tscn"
const CAMERA := "res://scenes/camera/broadcast_camera.tscn"

var _game: Node
var _camera: BroadcastCamera
var _player: PlayerController
var _ball: Ball
var _stick := &"move_forward"
var _log := false
var _stick_down := false
var _isolated := false
var _scenario := ""
var _steer_prev := INF
var _head_prev := INF
var _jumps: Array = []     # [deg, frame within scenario]
var _heads: Array = []
var _frame := 0
var _fails := 0


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "--stick=right":
			_stick = &"move_right"
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	_camera = _game.get("_camera") as BroadcastCamera
	_camera.set_mode(BroadcastCamera.Mode.CHASE)
	InputManager.gameplay_input_enabled = true
	_run()


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


## The stick goes down / up. Frames with it up aren't counted: let go, the frame
## re-reads the camera by design and that is not a swerve.
func _hold() -> void:
	Input.action_press(_stick, 1.0)
	_stick_down = true


func _release() -> void:
	Input.action_release(_stick)
	_stick_down = false


func _begin(name: String) -> void:
	_scenario = name
	_steer_prev = INF
	_head_prev = INF
	_jumps.clear()
	_heads.clear()
	_frame = 0
	_log = true


func _end(extra: String, ok: bool) -> void:
	_log = false
	_jumps.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	_heads.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var big := 0
	for e in _jumps:
		if e[0] > 1.5:
			big += 1
	var j := "none" if _jumps.is_empty() else "%.0f deg at frame %d" % [_jumps[0][0], _jumps[0][1]]
	var h := "none" if _heads.is_empty() else "%.0f deg at frame %d" % [_heads[0][0], _heads[0][1]]
	print("%s  %s: frame jumps>1.5deg=%d (biggest %s), run-heading step biggest %s; %s" % [
		"ok  " if ok else "FAIL", _scenario, big, j, h, extra])
	if not ok:
		_fails += 1


func _physics_process(_delta: float) -> void:
	if not _log or not is_instance_valid(_camera):
		return
	if not _stick_down:
		_steer_prev = INF
		_head_prev = INF
		return
	_frame += 1
	var sf := _camera.steer_forward()
	var steer := atan2(-sf.x, -sf.z)
	if _steer_prev != INF:
		var jd := rad_to_deg(absf(angle_difference(_steer_prev, steer)))
		_jumps.append([jd, _frame])
		if jd > 1.5 and _frame < 100000:
			print("   jump %.0f deg at frame %d (switch_t %.2f, looking %s, ruck %s, aiming %s)" % [
				jd, _frame, float(_camera.get("_switch_timer")), str(_camera.get("_looking_now")),
				str(_player.is_ruck_contestant()), str(_player.is_kick_aiming())])
	_steer_prev = steer
	var v := _player.velocity
	v.y = 0.0
	if v.length() > 2.0:
		var head := atan2(-v.x, -v.z)
		if _head_prev != INF:
			_heads.append([rad_to_deg(absf(angle_difference(_head_prev, head))), _frame])
		_head_prev = head
	else:
		_head_prev = INF


func _state() -> String:
	return "mode=%d aiming=%s switch_t=%.2f override=%s sweep=%.2f" % [
		_camera.mode, str(_player.is_kick_aiming()), float(_camera.get("_switch_timer")),
		str(_camera.get("_in_goal_shot_override")), float(_camera.get("_goal_kick_sweep"))]


func _normal() -> bool:
	return _camera.mode == BroadcastCamera.Mode.CHASE and not bool(_camera.get("_in_goal_shot_override")) \
		and float(_camera.get("_goal_kick_sweep")) <= 0.0 and not _player.is_kick_aiming()


func _run() -> void:
	await _frames(5)
	_player = ControlMode.controlled_player(Tuning.Team.HOME)
	print("steer_states_probe: stick %s" % _stick)
	# 1. The opening ball-up, stick held from the first frame; he taps the ruck once the ball is up.
	_hold()
	_begin("ball-up (10 s, stick held)")
	for i in 600:
		await get_tree().physics_frame
		if i > 150 and i % 40 == 0 and GameState.phase != GameState.Phase.PLAY:
			Input.action_press(&"hit_out")
		elif i % 40 == 3:
			Input.action_release(&"hit_out")
	_end("phase %s; %s" % [GameState.phase_name(), _state()], true)
	_release()
	Input.action_release(&"hit_out")

	# The rest in an empty world.
	_game.queue_free()
	await _frames(5)
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 1.0, 400.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	for i in 3:   # LESSONS.md's same-frame construction race
		var throwaway := (load(PLAYER) as PackedScene).instantiate()
		add_child(throwaway)
		throwaway.queue_free()
	await _frames(2)
	_player = (load(PLAYER) as PackedScene).instantiate()
	_player.team = Tuning.Team.HOME
	add_child(_player)
	_player.set_brain(HumanBrain.new())
	_ball = (load(BALL) as PackedScene).instantiate()
	add_child(_ball)
	_camera = (load(CAMERA) as PackedScene).instantiate()
	add_child(_camera)
	_camera.target = _player
	_camera.ball = _ball
	_player.camera = _camera.camera()
	_player.camera_rig = _camera
	_isolated = true
	var spot := Vector3(Tuning.FIELD_HALF_LENGTH - 38.0, 0.0, 0.0)
	await _reset_carrier(spot)

	# 2. Kick aim: kick_stance held 1.5 s while the stick is held.
	_hold()
	await _frames(30)
	_begin("kick aim (LT held 1.5 s, stick held)")
	Input.action_press(&"kick_stance")
	await _frames(90)
	var aiming := _player.is_kick_aiming()
	Input.action_release(&"kick_stance")
	await _frames(120)
	_end("aiming during %s; after: %s" % [str(aiming), _state()], aiming and _normal())
	_release()

	# 3. A set shot, stick held through the lining up, then let go and fire.
	await _reset_carrier(spot)
	_player.grant_protection(30.0)
	_hold()
	await _frames(20)
	_begin("set shot (stick held)")
	var can := _player.can_take_goal_set_shot()
	Input.action_press(&"goal_set_shot")
	await _frames(3)
	Input.action_release(&"goal_set_shot")
	await _frames(150)
	var locked: bool = _player.get("_goal_set_shot_locked")
	var override: bool = _camera.get("_in_goal_shot_override")
	_release()
	Input.action_press(&"kick_execute")
	await _frames(3)
	Input.action_release(&"kick_execute")
	await _frames(240)
	Input.action_release(&"kick_stance")
	_end("could %s, locked %s, override during %s; after the kick: %s" % [str(can), str(locked), str(override), _state()],
		can and locked and override and _normal())

	# 4. The goal-kick sweep with the stick held.
	await _reset_carrier(spot)
	_hold()
	await _frames(20)
	_begin("goal-kick sweep (stick held)")
	_camera.begin_goal_kick()
	await _frames(150)
	var sweeping := float(_camera.get("_goal_kick_sweep")) > 0.0
	_camera.end_goal_kick()
	await _frames(90)
	_end("still sweeping after 2.5 s %s; after: %s" % [str(sweeping), _state()], not sweeping and _normal())
	_release()
	print("steer_states_probe: %s" % ("all as expected" if _fails == 0 else "%d failed" % _fails))
	get_tree().quit(1 if _fails > 0 else 0)


## The carrier back on the spot facing the goals, the camera behind him.
func _reset_carrier(spot: Vector3) -> void:
	_player.drop_ball()
	_player.global_position = spot
	_player.velocity = Vector3.ZERO
	await _frames(3)
	_player.look_at(spot + Vector3(1.0, 0.0, 0.0), Vector3.UP)
	_camera.recenter()
	_ball.global_position = spot + Vector3.UP
	await _frames(5)
	_player.give_possession(_ball)
	await _frames(60)
