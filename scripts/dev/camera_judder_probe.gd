extends Node

## Dev tool (2026-12-28, playtest: "the third-person camera is choppier than the side
## camera"): the real Full Game, windowed, the human sprinting with the move stick held,
## the rig on CHASE or FULL_SIDE. Every rendered frame it logs how many physics ticks the
## frame covered and where the player appears on screen, then prints what the eye reads
## as choppiness:
##
## * `ticks` - how many frames had no physics tick (the player does not move that
##   frame) and how many had two or more (he moves double). On a display faster than
##   the 60 Hz physics tick every third frame or so is a no-tick frame unless physics
##   interpolation is on.
## * `jitter` - the player's on-screen position minus its own moving average: the
##   sawtooth a camera that glides every frame leaves on a player who moves in 60 Hz
##   steps. The same distance is a few pixels from the FULL_SIDE mount and a visible
##   shiver from 9 m behind him.
## * `frame` - mean / 99th percentile / worst frame time.
##
##   Godot_console.exe --path . res://scenes/dev/camera_judder_probe.tscn -- \
##       [--mode=chase|side] [--seconds=20] [--stick=up|right|diag] [--field=park|bush|regional] \
##       [--vsync=0|1] [--nocam] [--noocc] [--noanim] [--scale=0.5] [--quality=0|1|2] [--seed=1]
##   --nocam stops the rig's _process (the view freezes: what the camera itself costs), --noocc
##   skips its scenery occluder boxes, --noanim stops every other player's PlayerAnimation
##   (what the 35 animated bodies cost), --quality sets Settings.graphics_quality.
##   (windowed: it needs a GPU.) Settings are changed in memory only, never saved.

const FULL_GAME := "res://scenes/modes/full_game.tscn"

var _args := {}
var _game: Node
var _camera: BroadcastCamera
var _t := 0.0
var _prev_frames := -1
var _dts: Array[float] = []
var _ticks: Array[int] = []
var _px: Array[Vector2] = []
var _speed: Array[float] = []
## How many bodies each animation LOD step covers, summed over the frames sampled.
var _lod_counts := {1: 0, 2: 0, 4: 0}
var _lod_samples := 0


func _ready() -> void:
	process_priority = 1000   # after the camera has moved this frame
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	seed(int(_args.get("seed", "1")))
	match String(_args.get("field", "")):
		"park":
			Settings.field_style = Settings.FieldStyle.CLASSIC
		"bush":
			Settings.field_style = Settings.FieldStyle.OVAL_1
		"regional":
			Settings.field_style = Settings.FieldStyle.REGIONAL
	if _args.has("vsync"):
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if int(_args.vsync) == 1 \
			else DisplayServer.VSYNC_DISABLED)
	if _args.has("quality"):
		Settings.graphics_quality = int(_args.quality) as Settings.GraphicsQuality
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	Settings.full_game_camera_mode = Settings.FullGameCameraMode.FULL_SIDE \
		if String(_args.get("mode", "chase")) == "side" else Settings.FullGameCameraMode.THIRD_PERSON
	HighlightPrefs.transient = true
	GameState.career_active = false
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	_camera = _game.get("_camera") as BroadcastCamera
	if _args.has("scale"):
		get_viewport().scaling_3d_scale = float(_args.scale)
	if _args.has("nocam"):
		_camera.set_process(false)
	if _args.has("noocc"):
		_camera.set("_occluders_looked", true)
	if _args.has("noanim"):
		for body: PlayerController in PlayerRegistry.all():
			var anim := body.get_node_or_null(^"PlayerAnimation")
			if anim != null and not (body.brain() is HumanBrain):
				anim.set_process(false)
	InputManager.gameplay_input_enabled = true
	Input.action_press(&"sprint", 1.0)
	match String(_args.get("stick", "up")):
		"right":
			Input.action_press(&"move_right", 1.0)
		"diag":
			Input.action_press(&"move_forward", 0.7)
			Input.action_press(&"move_right", 0.7)
		_:
			Input.action_press(&"move_forward", 1.0)
	print("JUDDER setup: mode=%s refresh=%.0f Hz vsync=%d window=%s physics=%d Hz max_fps=%d" % [
		_args.get("mode", "chase"), DisplayServer.screen_get_refresh_rate(), DisplayServer.window_get_vsync_mode(),
		str(get_window().size), Engine.physics_ticks_per_second, Engine.max_fps])


func _process(delta: float) -> void:
	_t += delta
	InputManager.gameplay_input_enabled = true
	var player := ControlMode.controlled_player(Tuning.Team.HOME)
	var frames := Engine.get_physics_frames()
	if _t > 5.0 and is_instance_valid(player) and _camera.target == player and _prev_frames >= 0:
		var v := player.velocity
		v.y = 0.0
		if v.length() > 3.0:
			_dts.append(delta)
			_ticks.append(frames - _prev_frames)
			var head := player.global_position + Vector3.UP
			if not _camera.camera().is_position_behind(head):
				_px.append(_camera.camera().unproject_position(head))
			elif not _px.is_empty():
				_px.append(_px[-1])
			else:
				_px.append(Vector2.ZERO)
			_speed.append(v.length())
			_sample_lod()
	_prev_frames = frames
	if _t >= 5.0 + float(_args.get("seconds", "20")):
		_report()
		get_tree().quit()


## PlayerAnimation's own LOD decision for every body, so the animated share is read
## without a frame time (which the rest of the machine's load makes useless).
func _sample_lod() -> void:
	_lod_samples += 1
	for body: PlayerController in PlayerRegistry.all():
		var anim := body.get_node_or_null(^"PlayerAnimation")
		if anim != null:
			var step: int = anim.call("_lod_step", body)
			_lod_counts[step] = int(_lod_counts.get(step, 0)) + 1


func _report() -> void:
	var n := _dts.size()
	if n < 60:
		print("JUDDER: only %d frames with the player running" % n)
		return
	var sorted := _dts.duplicate()
	sorted.sort()
	var mean := 0.0
	for d in _dts:
		mean += d
	mean /= float(n)
	var none := 0
	var many := 0
	for k in _ticks:
		if k == 0:
			none += 1
		elif k >= 2:
			many += 1
	# On-screen position minus its centred moving average (+-6 frames).
	var hp := 0.0
	var hp_n := 0
	for i in range(6, n - 6):
		var avg := Vector2.ZERO
		for j in range(i - 6, i + 7):
			avg += _px[j]
		avg /= 13.0
		hp += (_px[i] - avg).length_squared()
		hp_n += 1
	var rms := sqrt(hp / float(maxi(hp_n, 1)))
	var vh := float(get_viewport().get_visible_rect().size.y)
	var per := float(maxi(_lod_samples, 1))
	print("JUDDER animation mode flips: %d (%.1f a second)" % [PlayerAnimation.lod_mode_flips,
		float(PlayerAnimation.lod_mode_flips) / maxf(float(_args.get("seconds", "20")), 1.0)])
	print("JUDDER animation LOD, bodies per frame: full rate %.1f, every 2nd %.1f, every 4th %.1f" % [
		_lod_counts[1] / per, _lod_counts[2] / per, _lod_counts[4] / per])
	print("JUDDER frames=%d fps=%.0f | frame ms mean %.1f p99 %.1f worst %.1f | ticks: none %d (%.0f%%), double+ %d (%.0f%%) | player on-screen jitter rms %.2f px (%.2f%% of height)" % [
		n, 1.0 / mean, mean * 1000.0, sorted[int(float(n) * 0.99)] * 1000.0, sorted[n - 1] * 1000.0,
		none, 100.0 * none / n, many, 100.0 * many / n, rms, 100.0 * rms / vh])
