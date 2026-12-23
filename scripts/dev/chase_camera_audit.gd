extends Node

## The 3rd-person (CHASE) camera, measured on a real AI-v-AI Full Game
## (2026-11-25, "a camera the player never notices"). The home player the
## camera follows gets an AI brain, the rig stays on CHASE behind them, and
## every frame is logged: how much the lens shakes (position acceleration),
## how hard it turns (angular acceleration), how often the arm jumps, how
## often the lens is inside something solid, and how far the view points
## from where the player is running.
##
## Godot --headless --fixed-fps 60 --path . res://scenes/dev/chase_camera_audit.tscn -- --seconds=90
## Prints one CHASE_AUDIT line. Run it on the old and new camera to compare.
##
## 2026-12-17 (the target-seeking automatic view, Tuning.CAM_AUTO_TARGET): a
## second line, CHASE_TARGET, measures what the view is meant to look at, the
## same definition the rig uses: the goal mouth the player attacks while he has
## the ball, otherwise the ball (where it comes down while it's in the air).
## The angle between the view and the bearing from the player to that, median
## and p90, per situation (carrying, a teammate has it, defence = the rest),
## leaving out frames with the target within NEAR m (the bearing means little
## there). A "change" is the target switching (he gets or loses the ball) or
## its bearing swinging 45 degrees inside 0.3 s (a kick, a turnover); settle
## is the time from it until the view is inside 10 degrees. The move stick is
## held steady throughout (the AI player ignores it), and `steer` reports how
## far the camera turned while the automatic view drove it against how far the
## move stick's frame (steer_forward) followed: that should be about nothing,
## or a run would curl as the camera comes round.

const FULL_GAME := "res://scenes/modes/full_game.tscn"

var _game: Node
var _camera: BroadcastCamera
var _player: PlayerController
var _seconds := 90.0
## --mode=side measures the FULL_SIDE (broadcast) rig instead.
var _mode := BroadcastCamera.Mode.CHASE
var _sim := 0.0
var _pos: Array[Vector3] = []
var _fwd: Array[Vector3] = []
var _arm: Array[float] = []
## Per frame, the rig's state, for the worst shake frames (--worst=N).
var _state: Array[String] = []
## Frames that are the automatic view's own: no switch swing (a ruck's end
## included), no switch glide, the focus not gliding across after a restart
## (under 15 m/s). "shake_auto" is the shake on those only: what a change to
## the automatic view can move; the rest is the same code either way.
var _own: Array[bool] = []
var _focus: Array[Vector3] = []
var _worst := 0
var _inside := 0
var _off_heading: Array[float] = []
var _probe := PhysicsShapeQueryParameters3D.new()
## Frames the automatic view was fully in / turning the view (new rig only).
var _auto_full := 0
var _auto_turning := 0
## CHASE_TARGET (see the header).
## An own-frame lens acceleration worth naming (m/s^2): the p99 is ~80, the outlier ~3000.
const SHAKE_ALARM := 600.0
const NEAR := 6.0
const CHANGE_DEG := 45.0
const CHANGE_WINDOW := 0.3
const SETTLE_DEG := 10.0
var _err := {"carrying": [] as Array[float], "teammate": [] as Array[float], "defence": [] as Array[float]}
var _near := 0
var _special := 0
var _bearings: Array[Vector2] = []   # (sim time, bearing yaw)
var _last_kind := ""
var _change_at := -1.0
var _settles: Array[float] = []
var _unsettled := 0
var _cam_turned := 0.0
var _steer_turned := 0.0
var _prev_cam_yaw := INF
var _prev_steer_yaw := INF
## SIDE_FRAME (--mode=side): how far the broadcast lens pans off "straight across
## the ground" (the far touchline), how far the move stick's frame is from that, and
## how fast the stick's frame turns. A stick whose frame turns is a run that curls.
var _side_cam: Array[float] = []
var _side_steer: Array[float] = []
var _side_rate: Array[float] = []


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seconds="):
			_seconds = float(arg.get_slice("=", 1))
		if arg.begins_with("--seed="):
			seed(int(arg.get_slice("=", 1)))
		if arg.begins_with("--worst="):
			_worst = int(arg.get_slice("=", 1))
		if arg.begins_with("--seed="):
			seed(int(arg.get_slice("=", 1)))
		if arg == "--mode=side":
			_mode = BroadcastCamera.Mode.FULL_SIDE
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	_player = ControlMode.controlled_player(Tuning.Team.HOME)
	var slot: int = (_game.get("_home_players") as Array).find(_player)
	_player.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
		_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
	_camera = _game.get("_camera") as BroadcastCamera
	_camera.set_mode(_mode)
	var sphere := SphereShape3D.new()
	sphere.radius = 0.1
	_probe.shape = sphere
	_probe.collision_mask = 1
	Input.action_press(&"move_right", 1.0)


func _process(delta: float) -> void:
	_sim += delta
	if _camera.mode != BroadcastCamera.Mode.CHASE:
		_camera.set_mode(_mode)
	if _camera.target != _player:
		_camera.target = _player
	var cam := _camera.camera()
	if _sim > 3.0:
		var t := cam.global_transform
		_pos.append(t.origin)
		_own.append(float(_camera.get("_switch_timer")) <= 0.0 and float(_camera.get("_glide_timer")) <= 0.0
			and (_focus.is_empty() or _camera.global_position.distance_to(_focus[-1]) < 0.25))
		_focus.append(_camera.global_position)
		_state.append("yawv=%.2f arm=%.1f sw=%.2f glide=%.2f auto=%.2f yaw=%.3f aim=%.3f goals=%s carry=%s aiming=%s ruck=%s" % [
			float(_camera.get("_yaw_vel")), cam.position.z,
			float(_camera.get("_switch_timer")), float(_camera.get("_glide_timer")), float(_camera.get("_auto")),
			float(_camera.get("_yaw")), float(_camera.get("_aim_yaw")), str(_camera.get("_aim_goals")),
			str(_player.is_carrying()), str(_player.is_kick_aiming()), str(_camera.call("_is_target_ruck_contesting"))])
		_fwd.append(-t.basis.z)
		_arm.append(cam.position.z)
		_probe.transform = Transform3D(Basis.IDENTITY, t.origin)
		if not cam.get_world_3d().direct_space_state.intersect_shape(_probe, 1).is_empty():
			_inside += 1
		if float(_camera.get("_auto") if _camera.get("_auto") != null else 0.0) >= 0.99:
			_auto_full += 1
		if absf(float(_camera.get("_yaw_vel") if _camera.get("_yaw_vel") != null else 0.0)) > 0.01:
			_auto_turning += 1
		var v := _player.velocity
		v.y = 0.0
		if v.length() > 3.0:
			var f := -t.basis.z
			f.y = 0.0
			_off_heading.append(rad_to_deg(f.normalized().angle_to(v.normalized())))
			if false and OS.has_environment("AUDIT_DEBUG") and Engine.get_process_frames() % 30 == 0:
				var face := -_player.global_transform.basis.z
				face.y = 0.0
				var sv: Vector3 = _camera.get("_vel_smooth")
				print("DBG off=%.0f face_vs_vel=%.0f cam_vs_smooth=%.0f speed=%.1f ball_air=%s auto=%.2f" % [rad_to_deg(f.normalized().angle_to(v.normalized())),
					rad_to_deg(face.normalized().angle_to(v.normalized())), rad_to_deg(f.normalized().angle_to(sv.normalized())), v.length(),
					str(_camera.ball.is_airborne()) if _camera.ball != null else "-", float(_camera.get("_auto"))])
	if _sim > 3.0:
		_measure_target(cam)
	if _sim >= _seconds + 3.0:
		_report(delta)
		get_tree().quit()


func _report(dt: float) -> void:
	var accel: Array[float] = []
	var worst: Array = []
	var own: Array[float] = []
	var worst_turn: Array = []
	var turn: Array[float] = []
	var cuts := 0
	var arm_jumps := 0
	for i in range(2, _pos.size()):
		var a := (_pos[i] - 2.0 * _pos[i - 1] + _pos[i - 2]).length() / (dt * dt)
		# A teleport (a restart, a switch) is a cut, not shake.
		if (_pos[i] - _pos[i - 1]).length() > 2.0 or (_pos[i - 1] - _pos[i - 2]).length() > 2.0:
			cuts += 1
			continue
		accel.append(a)
		if _own[i] and _own[i - 1] and _own[i - 2]:
			own.append(a)
			if a > SHAKE_ALARM:
				print("SHAKE a=%.0f t=%.2f step=%.2f m (prev %.2f m), focus step %.2f m | %s | prev %s" % [a, 3.0 + i * dt,
					(_pos[i] - _pos[i - 1]).length(), (_pos[i - 1] - _pos[i - 2]).length(),
					(_focus[i] - _focus[i - 1]).length(), _state[i], _state[i - 1]])
		worst.append([a, i])
		var w1 := _fwd[i - 1].angle_to(_fwd[i]) / dt
		var w0 := _fwd[i - 2].angle_to(_fwd[i - 1]) / dt
		turn.append(rad_to_deg(absf(w1 - w0)) / dt)
		if _own[i] and _own[i - 1] and _own[i - 2]:
			worst_turn.append([rad_to_deg(absf(w1 - w0)) / dt, i])
		if absf(_arm[i] - _arm[i - 1]) > 0.3:
			arm_jumps += 1
	print("CHASE_AUDIT frames=%d cuts=%d shake_m_s2 p50=%.1f p95=%.1f p99=%.1f max=%.0f turn_accel_deg_s2 p50=%.0f p95=%.0f p99=%.0f arm_jumps=%d inside=%d off_heading_deg p50=%.0f p90=%.0f auto_full=%d auto_turning=%d" % [
		_pos.size(), cuts, _pct(accel, 0.5), _pct(accel, 0.95), _pct(accel, 0.99), _pct(accel, 1.0),
		_pct(turn, 0.5), _pct(turn, 0.95), _pct(turn, 0.99), arm_jumps, _inside,
		_pct(_off_heading, 0.5), _pct(_off_heading, 0.9), _auto_full, _auto_turning])
	print("CHASE_OWN frames=%d shake_auto_m_s2 p50=%.1f p95=%.1f p99=%.1f max=%.0f" % [own.size(),
		_pct(own, 0.5), _pct(own, 0.95), _pct(own, 0.99), _pct(own, 1.0)])
	_report_target()
	if not _side_cam.is_empty():
		print("SIDE_FRAME frames=%d cam_off_axis_deg p50=%.1f p95=%.1f max=%.1f  stick_frame_off_axis_deg p50=%.1f p95=%.1f max=%.1f  stick_frame_rate_deg_s p99=%.1f max=%.1f" % [
			_side_cam.size(), _pct(_side_cam, 0.5), _pct(_side_cam, 0.95), _pct(_side_cam, 1.0),
			_pct(_side_steer, 0.5), _pct(_side_steer, 0.95), _pct(_side_steer, 1.0),
			_pct(_side_rate, 0.99), _pct(_side_rate, 1.0)])
	if _worst > 0:
		worst.sort_custom(func(x: Array, y: Array) -> bool: return x[0] > y[0])
		for k in mini(_worst, worst.size()):
			if not (_own[worst[k][1]] and _own[worst[k][1] - 1] and _own[worst[k][1] - 2]):
				continue
			print("WORST a=%.0f t=%.2f %s" % [worst[k][0], 3.0 + worst[k][1] * dt, _state[worst[k][1]]])
		worst_turn.sort_custom(func(x: Array, y: Array) -> bool: return x[0] > y[0])
		for k in mini(_worst, worst_turn.size()):
			var i: int = worst_turn[k][1]
			print("TURN w=%.0f t=%.2f own=%s | %s | prev %s" % [worst_turn[k][0], 3.0 + i * dt, _own[i], _state[i], _state[i - 1]])


func _measure_target(cam: Camera3D) -> void:
	var f := -cam.global_transform.basis.z
	var cam_yaw := atan2(-f.x, -f.z)
	var steer := _camera.steer_forward()
	var steer_yaw := atan2(-steer.x, -steer.z)
	if _prev_cam_yaw != INF and bool(_camera.get("_auto_driving")):
		var turned := absf(angle_difference(_prev_cam_yaw, cam_yaw))
		if turned < 0.5:   # not a cut
			_cam_turned += rad_to_deg(turned)
			_steer_turned += rad_to_deg(absf(angle_difference(_prev_steer_yaw, steer_yaw)))
	if _mode == BroadcastCamera.Mode.FULL_SIDE and _camera.mode == BroadcastCamera.Mode.FULL_SIDE:
		var across := 0.0 if Tuning.CAM_FULL_SIDE_SIDE_OFFSET > 0.0 else PI
		_side_cam.append(rad_to_deg(absf(angle_difference(cam_yaw, across))))
		_side_steer.append(rad_to_deg(absf(angle_difference(steer_yaw, across))))
		if _prev_steer_yaw != INF:
			_side_rate.append(rad_to_deg(absf(angle_difference(_prev_steer_yaw, steer_yaw))) / get_process_delta_time())
	_prev_cam_yaw = cam_yaw
	_prev_steer_yaw = steer_yaw
	var ball := _camera.ball
	if not is_instance_valid(ball):
		return
	# The special cases the automatic view leaves alone (kick aim, a ruck
	# contest, a switch swing): counted, not judged.
	if _player.is_kick_aiming() or bool(_camera.call("_is_target_ruck_contesting")) \
			or float(_camera.get("_switch_timer")) > 0.0:
		_special += 1
		_bearings.clear()
		_last_kind = ""
		return
	var kind := "defence"
	var point := ball.global_position
	if _player.is_carrying():
		kind = "carrying"
		point = Vector3(_attack_dir() * (Tuning.FIELD_HALF_LENGTH - Field.GOAL_LINE_INSET), 0.0, 0.0)
	else:
		if ball.is_airborne():
			point = ball.predicted_landing_position(Tuning.CAM_FOCUS_HEIGHT)
		var h := ball.holder()
		if h is PlayerController and (h as PlayerController).team == _player.team:
			kind = "teammate"
	var to := point - _player.global_position
	to.y = 0.0
	if to.length() < NEAR:
		_near += 1
		_last_kind = kind
		_bearings.clear()
		return
	var want := atan2(-to.x, -to.z)
	var err := rad_to_deg(absf(angle_difference(cam_yaw, want)))
	(_err[kind] as Array[float]).append(err)
	_bearings.append(Vector2(_sim, want))
	while _bearings.size() > 1 and _sim - _bearings[0].x > CHANGE_WINDOW:
		_bearings.pop_front()
	var swung := rad_to_deg(absf(angle_difference(_bearings[0].y, want))) >= CHANGE_DEG
	var switched := _last_kind != "" and (_last_kind == "carrying") != (kind == "carrying")
	_last_kind = kind
	if (swung or switched) and err >= SETTLE_DEG:
		if _change_at < 0.0:
			_change_at = _sim
		_bearings.clear()
		_bearings.append(Vector2(_sim, want))
	elif _change_at >= 0.0:
		if err < SETTLE_DEG:
			_settles.append(_sim - _change_at)
			_change_at = -1.0
		elif _sim - _change_at > 6.0:
			_unsettled += 1
			_change_at = -1.0


## Which way the player's team attacks: HOME +x, AWAY -x (FullGame._spawn_team).
func _attack_dir() -> float:
	return 1.0 if _player.team == Tuning.Team.HOME else -1.0


func _report_target() -> void:
	var line := "CHASE_TARGET"
	for kind: String in _err:
		var a: Array[float] = _err[kind]
		line += "  %s n=%d err_deg p50=%.0f p90=%.0f" % [kind, a.size(), _pct(a, 0.5), _pct(a, 0.9)]
	line += "  special=%d" % _special
	line += "  near=%d  changes=%d settle_s p50=%.2f p90=%.2f unsettled=%d  steer cam_turned=%.0f steer_followed=%.0f" % [
		_near, _settles.size() + _unsettled, _pct(_settles, 0.5), _pct(_settles, 0.9), _unsettled,
		_cam_turned, _steer_turned]
	print(line)


static func _pct(values: Array[float], q: float) -> float:
	if values.is_empty():
		return 0.0
	var s := values.duplicate()
	s.sort()
	return float(s[clampi(int(q * (s.size() - 1)), 0, s.size() - 1)])
