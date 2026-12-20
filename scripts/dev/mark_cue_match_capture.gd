extends Node3D

## Dev tool: footage of the marking cue in an ordinary match moment, for the MLP
## video (user brief 2026-12-15: "another clip with the gated cue ring in a normal
## match moment"). It runs an all-AI Full Game like highlight_generator, hides the
## HUD, and puts the game's own MarkPrompt (the closing ring on the turf and the
## tier letter, on Tuning.MARK_CUE_SOURCE, the gated cue) over whichever player
## has a mark live. Nothing is scripted: the AI kicks, the AI marks, and the ring
## shows what a human in that spot would have been shown. When a player takes a
## mark the ring was up for, the last RECORD_BEFORE seconds and the next RECORD_AFTER
## seconds of frames are written as PNGs, and the run quits.
##
## Frames come from a rolling buffer of viewport images, so the whole match isn't
## written to disk. Run WINDOWED, fixed frame rate, and turn the PNGs into a clip
## with ffmpeg (every second frame for 30 fps at normal speed):
##
##   Godot.exe --path . res://scenes/dev/mark_cue_match_capture.tscn --fixed-fps 60
##       -- --out=C:/path/to/frames --seed=7 --max-seconds=600
##
## The AI only holds Safe (A) marks unless Tuning.AI_MARK_USE_CUE_MODEL is on, so
## the ring in these clips is the Safe ring. Camera numbers are unplaytested guesses.

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const RECORD_BEFORE := 1.6   ## s of frames kept ahead of the mark
const RECORD_AFTER := 1.0    ## s of frames kept after it
const FPS := 60.0
## The marker's camera: metres to the side, up, and back from the line to the ball.
const CAM_SIDE := 4.6
const CAM_UP := 1.7
const CAM_BACK := 1.5
const CAM_SMOOTHING := 4.0

var _out := ""
var _max_seconds := 600.0
var _game: Node
var _ball: Ball
var _players: Array[PlayerController] = []
var _prompt: MarkPrompt
var _camera: Camera3D
var _subject: PlayerController
var _sim := 0.0
var _buffer: Array[Image] = []
var _after := -1
var _done := false
var _caught_by: PlayerController
## Frames drawn so far, the frame this subject got the prompt on, and whether
## the camera should jump to them instead of easing there.
var _frame := 0
var _subject_since := 0
var _snap := false
## The ring has to have been up this long (s) before the catch, or the clip would
## open on a mark already happening.
const MIN_RING_TIME := 0.8
## Lead-in kept before the ring comes up (s).
const LEAD_IN := 0.0


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("mark_cue_match_capture needs a real renderer: run it windowed")
		get_tree().quit(2)
		return
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"out": _out = kv[1]
			"seed": seed(int(kv[1]))
			"max-seconds": _max_seconds = float(kv[1])
	if _out == "":
		push_error("mark_cue_match_capture: --out=<folder> is required")
		get_tree().quit(2)
		return
	DirAccess.make_dir_recursive_absolute(_out)
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if human != null:
		var slot: int = (_game.get("_home_players") as Array).find(human)
		human.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
			_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
		ControlMode.set_controlled_player(Tuning.Team.HOME, null)
	_ball = _game.get("_ball")
	_players.assign((_game.get("_home_players") as Array) + (_game.get("_away_players") as Array))
	# A clean frame: every HUD layer off, the game's own cue prompt stays.
	for child in _game.get_children():
		if child is CanvasLayer and not child is MarkPrompt:
			(child as CanvasLayer).visible = false
	_prompt = _game.get("_mark_prompt")
	_prompt.cue_source = Tuning.MARK_CUE_SOURCE
	_prompt.letter_mode = 1
	_prompt.ring_mode = 1
	_camera = Camera3D.new()
	_camera.fov = 42.0
	_camera.near = 0.1
	add_child(_camera)
	_camera.make_current()
	for p in _players:
		p.mark_caught.connect(_on_mark_caught.bind(p))
	print("MARK_CUE_CAPTURE: AI v AI, looking for a marked ball with the ring up, out=%s" % _out)


func _on_mark_caught(_tier: Tuning.Action, legal: bool, player: PlayerController) -> void:
	if _after >= 0 or not legal or player != _subject:
		return
	if float(_frame - _subject_since) / FPS < MIN_RING_TIME:
		print("MARK_CUE_CAPTURE: %s marked with the ring up only %.2f s, skipped" % [player.name, float(_frame - _subject_since) / FPS])
		return
	_caught_by = player
	_after = int(RECORD_AFTER * FPS)
	print("MARK_CUE_CAPTURE: %s marked at %.0f s, recording the rest" % [player.name, _sim])


func _process(delta: float) -> void:
	if _game == null or _done:
		return
	_sim += delta
	_frame += 1
	if _after < 0 and _sim >= _max_seconds:
		push_error("mark_cue_match_capture: no suitable mark in %.0f s" % _max_seconds)
		_done = true
		get_tree().quit(1)
		return
	_pick_subject()
	_steer_camera(delta)
	# The frame being drawn is the one the previous _process left; the buffer
	# is a frame behind, which is fine for footage.
	_buffer.append(get_viewport().get_texture().get_image())
	var keep := int((RECORD_BEFORE + RECORD_AFTER) * FPS) + 8
	while _buffer.size() > keep:
		_buffer.pop_front()
	if _after >= 0:
		_after -= 1
		if _after < 0:
			_save()


## While a kick is in the air, the player nearest where it will come down at
## hand height holds the prompt and the camera (MarkPrompt shows its own
## "incoming" ring, then the live one, only when the ball is really theirs to
## mark, so a player the ball isn't heading for shows nothing). Held until the
## ball is down, so the ring doesn't hop between players in a pack.
func _pick_subject() -> void:
	if _after >= 0:
		return
	var want: PlayerController = null
	if _ball.is_airborne() and not _ball.is_held:
		var land := _landing_point()
		# The one already followed keeps it while the ball still comes their way.
		if _subject != null and Vector2(_subject.global_position.x - land.x, _subject.global_position.z - land.z).length() < 9.0:
			return
		var best := 7.0
		for p in _players:
			var d := Vector2(p.global_position.x - land.x, p.global_position.z - land.z).length()
			if d < best:
				best = d
				want = p
	if want == _subject:
		return
	_subject = want
	_prompt.player = _subject
	_prompt.ball = _ball
	if _subject != null:
		_subject.camera = _camera
		_subject_since = _frame
		_snap = true


## Where the ball will be when it falls to hand height (gravity only; it's a
## guess for picking who to follow, nothing in the match reads it).
func _landing_point() -> Vector3:
	var p := _ball.global_position
	var v := _ball.linear_velocity
	var g := Tuning.GRAVITY
	var disc := v.y * v.y + 2.0 * g * (p.y - 1.5)
	var t := (v.y + sqrt(maxf(disc, 0.0))) / g
	return p + Vector3(v.x, 0.0, v.z) * maxf(t, 0.0)


func _steer_camera(delta: float) -> void:
	var focus_player := _subject if _subject != null else _caught_by
	if focus_player == null:
		# Nothing live: a wide look at the ball so the buffer isn't empty.
		var to := _ball.global_position + Vector3(0, 1.0, 0)
		_camera.global_position = _camera.global_position.lerp(to + Vector3(14, 6, 14), 1.0 - exp(-2.0 * delta))
		_camera.look_at(to)
		return
	var p := focus_player.global_position
	var to_ball := _ball.global_position - p
	to_ball.y = 0.0
	var line := to_ball.normalized() if to_ball.length() > 0.5 else Vector3.FORWARD
	var side := line.cross(Vector3.UP).normalized()
	var want := p + side * CAM_SIDE + Vector3.UP * CAM_UP - line * CAM_BACK
	if _snap:
		_camera.global_position = want
		_snap = false
	else:
		_camera.global_position = _camera.global_position.lerp(want, 1.0 - exp(-CAM_SMOOTHING * delta))
	_camera.look_at(p + Vector3(0, 1.5, 0) + line * 1.2)


func _save() -> void:
	_done = true
	# Start LEAD_IN before the ring came up, not at the oldest frame held.
	var first := maxi(0, _buffer.size() - (_frame - _subject_since + int(LEAD_IN * FPS)))
	var n := 0
	for i in range(first, _buffer.size()):
		_buffer[i].save_png("%s/f%05d.png" % [_out, n])
		n += 1
	print("MARK_CUE_CAPTURE: wrote %d frames to %s" % [n, _out])
	get_tree().quit()
