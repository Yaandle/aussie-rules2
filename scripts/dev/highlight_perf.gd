extends Node

## Dev tool: what a frame of a real 36-player Full Game costs with the highlight
## recorder attached, by wall clock. Run with --fixed-fps 60 so every frame is
## one 60 Hz step of the match (the same seed then plays much the same match, and
## the recorder takes its worst case, a sample every frame) and vsync off, so a
## frame takes as long as its work does.
##
##   godot --path . res://scenes/dev/highlight_perf.tscn --fixed-fps 60 -- \
##       [--mode=side|chase] [--frames=2400] [--seed=1] [--lod=0]
##
## Windowed (it needs a GPU). Settings change in memory only. The recorder
## writes highlights/_recording/match.replay as any match does.

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const WARMUP := 180

var _args := {}
var _frame := 0
var _last := 0
var _ms := PackedFloat64Array()
var _script_ms := 0.0


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	seed(int(_args.get("seed", "1")))
	Settings.full_game_camera_mode = Settings.FullGameCameraMode.THIRD_PERSON \
		if String(_args.get("mode", "side")) == "chase" else Settings.FullGameCameraMode.FULL_SIDE
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	HighlightPrefs.transient = true
	GameState.career_active = false
	add_child((load(FULL_GAME) as PackedScene).instantiate())
	# --lod=0: every player animated every frame, to price the animation LOD.
	if String(_args.get("lod", "1")) == "0":
		PlayerAnimation.lod_enabled = false


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	_frame += 1
	if _frame == 10:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
	if _frame > WARMUP:
		_ms.append(float(now - _last) / 1000.0)
		_script_ms += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	_last = now
	if _ms.size() < int(_args.get("frames", "2400")):
		return
	var sorted := _ms.duplicate()
	sorted.sort()
	var total := 0.0
	for v in sorted:
		total += v
	print("HIGHLIGHT PERF mode=%s frames=%d mean=%.2f median=%.2f p95=%.2f ms (process %.2f ms)" % [
		String(_args.get("mode", "side")), sorted.size(), total / sorted.size(), sorted[sorted.size() / 2],
		sorted[int(sorted.size() * 0.95)], _script_ms / sorted.size()])
	var recorder: HighlightRecorder = Highlights.get("_recorder")
	if recorder != null and recorder.get("cost_usec") != null:
		# Capture and sample writing over the whole run, warm-up included.
		print("HIGHLIGHT PERF recorder %.2f ms/frame" % (float(recorder.cost_usec) / 1000.0 / float(_frame)))
	get_tree().quit()
