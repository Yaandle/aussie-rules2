extends Node

## Dev tool (2026-12-23, "it runs at 5 fps when I load a game"): the real Full
## Game, windowed, with the player's own saved settings unless an arg overrides
## them, printing once a second what a frame costs: fps, the slowest frame,
## script/physics/navigation time (Performance monitors), draw calls, primitives,
## objects, and the main viewport's CPU and GPU render time. The first lines also
## give the time the game took to build and the slowest early frames, because a
## hitch at load is a different problem from a slow steady state.
##
##   Godot_console.exe --path . res://scenes/dev/perf_probe.tscn -- \
##       [--field=park|bush|regional] [--mode=side|chase] [--quality=0|1|2] \
##       [--seconds=30] [--control=single|team] [--seed=1] [--build=<model setting>]
##       [--vsync=0|1|2]  (0 off, for the real cost of a frame with no 60 Hz cap)
##       [--record=0|1] [--noanim] [--contest=0|1] [--armguard=0|1] [--recordframes=0|1]
##       (recordframes=0 stops the highlight recorder forcing every far body to
##       animate on the frames it captures, to see what that costs)
##   (windowed for the GPU numbers. Headless with --fixed-fps 60 gives the CPU
##   cost alone: one physics tick and one frame, as fast as they will run, in
##   the "PERF summary" line.)
## Settings are changed in memory only, never saved. The full-match recording is
## off unless --record=1, which writes over highlights/_recording.

const FULL_GAME := "res://scenes/modes/full_game.tscn"

var _args := {}
var _game: Node
var _t := 0.0
var _second := 0.0
var _frames := 0
var _worst := 0.0
var _early: Array = []
var _rows: Array = []
## Wall time of every frame after the first 3 s, ms, and when the last one began.
var _walls: Array[float] = []
var _last_usec := 0


func _ready() -> void:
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
	if _args.has("quality"):
		Settings.graphics_quality = int(_args.quality) as Settings.GraphicsQuality
	if _args.has("vsync"):
		Settings.vsync_mode = int(_args.vsync) as Settings.VSyncMode
	match String(_args.get("control", "")):
		"single":
			Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
		"team":
			Settings.player_control_mode = Settings.PlayerControlMode.FULL_TEAM
	if _args.has("build"):
		CharacterProfile.model_id = String(_args.build)
	if _args.has("contest"):
		Tuning.TACKLE_CONTEST_ENABLED = String(_args.contest) != "0"
	if _args.has("armguard"):
		Tuning.ARM_GUARD = String(_args.armguard) != "0"
	if _args.has("mode"):
		Settings.full_game_camera_mode = Settings.FullGameCameraMode.THIRD_PERSON \
			if String(_args.mode) == "chase" else Settings.FullGameCameraMode.FULL_SIDE
	HighlightPrefs.transient = true
	# Loaded first, then set, so the load doesn't put the saved value back.
	HighlightPrefs.full_match()
	HighlightPrefs._full_match = String(_args.get("record", "0")) != "0"
	GameState.career_active = false
	print("PERF setup: field_style=%d quality=%d control=%d camera=%d vsync=%d display=%d window=%s" % [
		Settings.field_style, Settings.graphics_quality, Settings.player_control_mode,
		Settings.full_game_camera_mode, Settings.vsync_mode, Settings.display_mode, str(get_window().size)])
	var t0 := Time.get_ticks_msec()
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	var t1 := Time.get_ticks_msec()
	add_child(_game)
	var t2 := Time.get_ticks_msec()
	if _args.has("noanim"):
		for body: PlayerController in PlayerRegistry.all():
			var anim := body.get_node_or_null(^"PlayerAnimation")
			if anim != null:
				anim.set_process(false)
	print("PERF load: scene load+instantiate %d ms, add_child (_ready of the whole game) %d ms" % [t1 - t0, t2 - t1])
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)


func _process(delta: float) -> void:
	# After the recorder (it runs first) and before any player's animation.
	if String(_args.get("recordframes", "1")) == "0":
		PlayerAnimation.record_frame = false
	var now := Time.get_ticks_usec()
	if _t >= 3.0 and _last_usec > 0:
		_walls.append((now - _last_usec) / 1000.0)
	_last_usec = now
	_t += delta
	_second += delta
	_frames += 1
	_worst = maxf(_worst, delta)
	if _t < 3.0:
		_early.append(delta)
	if _t >= 3.0 and not _early.is_empty():
		_early.sort()
		print("PERF early (first 3 s): %d frames, slowest %.0f ms, median %.0f ms" % [
			_early.size(), _early[-1] * 1000.0, _early[_early.size() / 2] * 1000.0])
		_early.clear()
	if _second >= 1.0:
		var rid := get_viewport().get_viewport_rid()
		print("PERF t=%2d fps=%3d worst_frame=%4.0f ms | script=%.1f physics=%.1f ms nav=%.1f | draws=%.0f prims=%.0fk objs=%.0f | cpu_render=%.1f gpu=%.1f ms | physics objs active=%d" % [
			int(_t), _frames, _worst * 1000.0,
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.TIME_NAVIGATION_PROCESS) * 1000.0,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME),
			RenderingServer.viewport_get_measured_render_time_cpu(rid),
			RenderingServer.viewport_get_measured_render_time_gpu(rid),
			int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS))])
		_rows.append(_frames)
		_second = 0.0
		_frames = 0
		_worst = 0.0
	if _t >= float(_args.get("seconds", "20")):
		_summary()
		get_tree().quit()


func _summary() -> void:
	if _walls.is_empty():
		return
	var total := 0.0
	for ms: float in _walls:
		total += ms
	_walls.sort()
	print("PERF summary %s: frames=%d mean=%.1f ms median=%.1f p95=%.1f p99=%.1f" % [
		" ".join(OS.get_cmdline_user_args()), _walls.size(), total / _walls.size(),
		_walls[_walls.size() / 2], _walls[int(_walls.size() * 0.95)], _walls[int(_walls.size() * 0.99)]])
