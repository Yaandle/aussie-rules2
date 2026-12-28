extends Node

## Dev tool (2026-12-28): stills of the call-for-ball cue (CallForBallCue) in a live
## single-player Full Game on the 3rd-person camera. It waits for play, fires the
## cue on the human's player and writes a frame at each offset after it, plus a
## crop around the player so the icon's detail can be judged:
##
##   godot --path . res://scenes/dev/call_cue_shots.tscn -- --out=<dir> [--at=0.05,0.2,0.4,0.6,0.8] [--cam=0|1] [--angle=1.0] [--crop=360x300]
##
## Windowed only (a renderer is needed). Nothing is saved: Settings are only
## changed in memory and no screen that saves is opened.

const FULL_GAME := "res://scenes/modes/full_game.tscn"

var _out := ""
var _at: Array[float] = [0.05, 0.2, 0.4, 0.6, 0.8]
var _crop := Vector2i(360, 300)
var _game: Node
var _human: PlayerController
var _fired := -1.0
var _next := 0
var _wait := 0.0


func _ready() -> void:
	var cam := 0
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"out": _out = kv[1]
			"cam": cam = int(kv[1])
			"angle": Settings.camera_angle = float(kv[1])   # in memory only
			"at":
				_at.clear()
				for part in kv[1].split(","):
					_at.append(float(part))
			"crop":
				var wh := kv[1].split("x")
				_crop = Vector2i(int(wh[0]), int(wh[1]))
	if _out.is_empty():
		push_error("call_cue_shots: --out=<dir> is required")
		get_tree().quit(1)
		return
	DirAccess.make_dir_recursive_absolute(_out)
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	Settings.full_game_camera_mode = cam as Settings.FullGameCameraMode
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)


func _process(delta: float) -> void:
	if _fired < 0.0:
		_wait += delta
		if GameState.phase == GameState.Phase.PLAY and _wait > 2.0:
			_human = ControlMode.controlled_player(Tuning.Team.HOME)
			if is_instance_valid(_human):
				(_game.get("_call_cue") as CallForBallCue).show_for(_human)
				(_game.get("_controlled_ring") as ControlledPlayerRing).flash()
				_fired = 0.0
		return
	_fired += delta
	if _next < _at.size() and _fired >= _at[_next]:
		_snap(_next)
		_next += 1
	elif _next >= _at.size():
		get_tree().quit()


func _snap(index: int) -> void:
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var name := "%s/cue_%d_%03dms" % [_out, index, int(_at[index] * 1000.0)]
	image.save_png(name + ".png")
	var camera := get_viewport().get_camera_3d()
	if camera == null or not is_instance_valid(_human):
		return
	var screen := camera.unproject_position(_human.global_position)
	var scale := float(image.get_width()) / get_viewport().get_visible_rect().size.x
	var centre := Vector2i(int(screen.x * scale), int((screen.y + 30.0) * scale))
	var rect := Rect2i(centre - _crop / 2, _crop).intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	image.get_region(rect).save_png(name + "_crop.png")
