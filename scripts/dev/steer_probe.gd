extends Node

## Probe for the 3rd-person move stick's frame of reference (2026-12-22 audit): a
## real Full Game, the human's player on a real HumanBrain, the rig on CHASE or
## FULL_SIDE, the move stick held steady (and sprint) for --seconds while the
## automatic view swings. Every frame the player's run heading is logged against
## the camera's yaw and the rig's steering frame (steer_forward). A run that curls
## or snaps when the frame re-locks shows as a big per-frame heading step.
##
## Godot --headless --fixed-fps 60 --path . res://scenes/dev/steer_probe.tscn -- --seconds=25 [--mode=side] [--stick=right|up|diag]

const FULL_GAME := "res://scenes/modes/full_game.tscn"

var _game: Node
var _camera: BroadcastCamera
var _player: PlayerController
var _seconds := 25.0
var _mode := BroadcastCamera.Mode.CHASE
var _stick := "right"
var _sim := 0.0
var _prev_head := INF
var _prev_cam := INF
var _steps: Array = []   # [deg step, t, cam yaw step deg, steer-cam gap deg, auto_driving]
var _heading_total := 0.0
var _cam_total := 0.0
var _frames := 0
var _held_frames := 0
var _prev_steer := INF
var _steer_jumps: Array = []   # [deg, t]
var _steer_total := 0.0
var _last_target: Node3D = null
var _last_pos := Vector3.ZERO


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seconds="):
			_seconds = float(arg.get_slice("=", 1))
		if arg == "--mode=side":
			_mode = BroadcastCamera.Mode.FULL_SIDE
		if arg.begins_with("--stick="):
			_stick = arg.get_slice("=", 1)
		if arg.begins_with("--seed="):
			seed(int(arg.get_slice("=", 1)))
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	_player = ControlMode.controlled_player(Tuning.Team.HOME)
	_camera = _game.get("_camera") as BroadcastCamera
	_camera.set_mode(_mode)
	InputManager.gameplay_input_enabled = true
	_press()
	print("steer_probe: brain %s, mode %s, stick %s" % [_player._brain.get_script().get_global_name(), _mode, _stick])


func _press() -> void:
	Input.action_press(&"sprint", 1.0)
	match _stick:
		"right":
			Input.action_press(&"move_right", 1.0)
		"up":
			Input.action_press(&"move_forward", 1.0)
		"diag":
			Input.action_press(&"move_forward", 0.7)
			Input.action_press(&"move_right", 0.7)


func _physics_process(delta: float) -> void:
	_sim += delta
	InputManager.gameplay_input_enabled = true
	if _camera.mode != _mode:
		_camera.set_mode(_mode)
	_player = ControlMode.controlled_player(Tuning.Team.HOME)
	if _camera.target != _player:
		return   # a switch is in flight; the probe follows whoever the rig frames
	if _sim < 4.0:
		return
	var v := _player.velocity
	v.y = 0.0
	if v.length() < 3.0:
		_prev_head = INF
		return
	var head := atan2(-v.x, -v.z)
	var f := -_camera.camera().global_transform.basis.z
	var cam := atan2(-f.x, -f.z)
	var sf := _camera.steer_forward()
	var steer := atan2(-sf.x, -sf.z)
	if _prev_steer != INF:
		var jump := rad_to_deg(absf(angle_difference(_prev_steer, steer)))
		_steer_total += jump
		if jump > 1.5:
			_steer_jumps.append([jump, _sim, "flat_fwd=%.3f cam_yaw_step=%.0f switch_t=%.2f glide=%.2f target_changed=%s moved=%.1fm carry=%s looking=%s" % [
				Vector2(f.x, f.z).length(), rad_to_deg(absf(angle_difference(_prev_cam, cam))),
				float(_camera.get("_switch_timer")), float(_camera.get("_glide_timer")),
				str(_camera.target != _last_target), _player.global_position.distance_to(_last_pos),
				str(_player.is_carrying()), str(_camera.get("_looking_now"))]])
	_prev_steer = steer
	_last_target = _camera.target
	_last_pos = _player.global_position
	if _prev_head != INF:
		var step := rad_to_deg(absf(angle_difference(_prev_head, head)))
		var cam_step := rad_to_deg(absf(angle_difference(_prev_cam, cam)))
		var why := ""
		if step > 15.0:
			var near := 99.0
			for q in get_tree().get_nodes_in_group(&"players"):
				if q != _player and q is Node3D:
					near = minf(near, (q as Node3D).global_position.distance_to(_player.global_position))
			why = "speed %.1f, nearest player %.1f m, on_wall %s, action %s, ragdoll %s, phase %s, carrying %s" % [
				v.length(), near, str(_player.is_on_wall()), str(_player.get("_action")),
				str(_player.get("_ragdolled") if _player.get("_ragdolled") != null else "-"), GameState.phase_name(),
				str(_player.is_carrying())]
		_steps.append([step, _sim, cam_step, rad_to_deg(absf(angle_difference(steer, cam))), bool(_camera.get("_auto_driving")), why])
		_heading_total += angle_difference(_prev_head, head)
		_cam_total += angle_difference(_prev_cam, cam)
		_frames += 1
		if absf(angle_difference(steer, cam)) > deg_to_rad(1.0):
			_held_frames += 1
	_prev_head = head
	_prev_cam = cam
	if _sim >= _seconds + 4.0:
		_report()
		get_tree().quit()


func _report() -> void:
	var big := 0
	var worst: Array = []
	for s in _steps:
		if s[0] > 4.0:
			big += 1
		worst.append(s)
	worst.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	print("STEER frames=%d heading_turned=%.0f cam_turned=%.0f steer_held_frames=%d steps>4deg=%d" % [
		_frames, rad_to_deg(_heading_total), rad_to_deg(_cam_total), _held_frames, big])
	_steer_jumps.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	print("STEER_FRAME total_travel=%.0f deg, jumps>1.5deg=%d" % [_steer_total, _steer_jumps.size()])
	for j in _steer_jumps.slice(0, 6):
		print("  jump %.0f deg at t=%.2f: %s" % [j[0], j[1], j[2]])
	for k in mini(8, worst.size()):
		var w: Array = worst[k]
		print("  step %.1f deg at t=%.2f (cam step %.2f, steer-vs-cam gap %.1f deg, auto_driving %s) %s" % [w[0], w[1], w[2], w[3], str(w[4]), str(w[5])])
