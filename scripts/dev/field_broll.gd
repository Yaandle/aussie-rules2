extends Node

## Dev-only (2026-12-23): b-roll and showcase footage of a ground. The real Full
## Game (AI against AI, so the players are alive in every shot) seen through a free
## camera that flies scripted shots: high cranes, slow and fast pans, orbits, low
## dollies, telephoto follows of the ball. Nothing here touches the game's own
## camera, HUD rules or settings on disk (Settings are changed in memory only).
##
##   Godot_console.exe --path . --resolution 1920x1080 --write-movie <frames>/f.png \
##       --fixed-fps 30 --scene res://scenes/dev/field_broll.tscn -- field=state out=<folder>
##
##   field=regional|state     which ground (the clip list is per ground, see _clips_for)
##   out=<folder>             segments.json is written here, beside the frames
##   preview=1                no recording: a PNG at the start, middle and end of each clip
##                            into <out>/preview, to aim the lens before a long recording
##   only=a,b                 only the clips whose names contain one of these words
##
## Frames are the movie writer's PNGs; segments.json holds each clip's start and end
## second (30 fps), and tools/encode_field_broll.py cuts them into MP4s.
##
## The match runs in CHASE camera mode so OvalEnvironment.clear_broadcast_side() never
## strips the south trees and towers (that only happens in FULL_SIDE): b-roll sees the
## whole ground from every side. The free camera is `current`, so the game's own rig is
## never seen.

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const FPS := 30
## Frames the match plays before the first clip (kick-off settles, players spread).
const WARM_FRAMES := 180
## Frames between clips: the lens is already on the next clip's first pose, so a cut
## never shows a half-moved camera.
const GAP_FRAMES := 12

var _args := {}
var _game: Node
var _camera: BroadcastCamera
var _cam: Camera3D
var _clips: Array[Dictionary] = []
var _frame := 0
var _index := 0
var _clip_start := 0
var _in_gap := true
var _gap_left := WARM_FRAMES
var _segments: Array[Dictionary] = []
var _out := ""
var _preview := false
var _preview_step := 0
var _look_smooth := Vector3.ZERO
var _look_primed := false


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var field := String(_args.get("field", "state"))
	match field:
		"park": Settings.field_style = Settings.FieldStyle.CLASSIC
		"bush": Settings.field_style = Settings.FieldStyle.OVAL_1
		"regional": Settings.field_style = Settings.FieldStyle.REGIONAL
		_: Settings.field_style = Settings.FieldStyle.SMALL_STADIUM
	_preview = _args.has("preview")
	_out = ProjectSettings.globalize_path(String(_args.get("out", "res://highlights/captures/broll_" + field)))
	DirAccess.make_dir_recursive_absolute(_out)
	if _preview:
		DirAccess.make_dir_recursive_absolute(_out.path_join("preview"))
	seed(7)
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	Settings.full_game_camera_mode = Settings.FullGameCameraMode.THIRD_PERSON
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	var player := ControlMode.controlled_player(Tuning.Team.HOME)
	var slot: int = (_game.get("_home_players") as Array).find(player)
	player.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
		_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
	_camera = _game.get("_camera") as BroadcastCamera
	_camera.set_mode(BroadcastCamera.Mode.CHASE)
	for layer in _game.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	# The generated ground ends about half a kilometre out, where the fog is meant to have
	# hidden it from a ground-level lens. From 70 m up the edge shows as a dark band
	# across the top of a high shot, so a huge plane in the far-ground green sits just
	# under it (b-roll only: the game's own ground is untouched).
	var skirt := MeshInstance3D.new()
	var skirt_mesh := PlaneMesh.new()
	skirt_mesh.size = Vector2(40000.0, 40000.0)
	skirt.mesh = skirt_mesh
	var skirt_mat := StandardMaterial3D.new()
	skirt_mat.albedo_color = Color(0.50, 0.68, 0.36)
	skirt_mat.roughness = 1.0
	skirt.material_override = skirt_mat
	skirt.position = Vector3(0.0, -0.4, 0.0)
	skirt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(skirt)
	# Fog and sky horizon differ by a few percent, which draws a faint line where the
	# far ground meets the sky in a high shot: make the fog the sky's horizon colour
	# (a copy of the environment, so the shared resource is untouched).
	var world_env := _game.find_child("WorldEnvironment", true, false) as WorldEnvironment
	if world_env != null and world_env.environment != null:
		var env := world_env.environment.duplicate() as Environment
		var sky_mat: ProceduralSkyMaterial = null
		if env.sky != null:
			sky_mat = env.sky.sky_material as ProceduralSkyMaterial
		if sky_mat != null:
			env.fog_light_color = sky_mat.sky_horizon_color
		world_env.environment = env
	_cam = Camera3D.new()
	# The far plane cuts the ground at the horizon as a faint line; this far the fog has
	# turned the ground fully to haze, so the cut is invisible.
	_cam.far = 12000.0
	_cam.near = 0.1
	add_child(_cam)
	var only: PackedStringArray = String(_args.get("only", "")).split(",", false)
	for c in _clips_for(field):
		var keep := only.is_empty()
		for word in only:
			if String(c.name).contains(word):
				keep = true
		if keep:
			_clips.append(c)
	_apply(_clips[0], 0.0)
	_cam.make_current()


func _process(_delta: float) -> void:
	_frame += 1
	if _index >= _clips.size():
		_finish()
		return
	var clip := _clips[_index]
	if _preview:
		_preview_tick(clip)
		return
	if _in_gap:
		_apply(clip, 0.0)
		_gap_left -= 1
		if _gap_left <= 0:
			_in_gap = false
			_clip_start = _frame
			_look_primed = false
		return
	var frames := int(round(float(clip.dur) * FPS))
	var done := _frame - _clip_start
	_apply(clip, clampf(float(done) / float(frames), 0.0, 1.0), 1.0 / FPS)
	if done >= frames:
		_segments.append({"name": clip.name, "start": float(_clip_start) / FPS,
			"end": float(_frame) / FPS})
		_index += 1
		_in_gap = true
		_gap_left = GAP_FRAMES
		_look_primed = false


## Preview: three stills per clip (start, middle, end), two frames apart so the
## render has caught up with the lens move.
func _preview_tick(clip: Dictionary) -> void:
	var p: float = [0.0, 0.5, 1.0][_preview_step / 3]
	_apply(clip, p)
	if _preview_step % 3 == 2:
		var path := _out.path_join("preview").path_join("%s_%d.png" % [clip.name, _preview_step / 3])
		get_viewport().get_texture().get_image().save_png(path)
		print("preview ", path)
	_preview_step += 1
	if _preview_step >= 9:
		_preview_step = 0
		_index += 1


func _finish() -> void:
	if not _preview:
		var f := FileAccess.open(_out.path_join("segments.json"), FileAccess.WRITE)
		f.store_string(JSON.stringify(_segments, "\t"))
		f.close()
		print("FIELD_BROLL wrote %d segments, %d frames" % [_segments.size(), _frame])
	get_tree().quit()


func _ease(p: float, kind: String) -> float:
	match kind:
		"linear":
			return p
		"out":
			return 1.0 - pow(1.0 - p, 2.0)
		"in":
			return p * p
		"smooth":
			return p * p * p * (p * (p * 6.0 - 15.0) + 10.0)
		_:
			return 0.5 - 0.5 * cos(PI * p)


## Puts the free camera where clip `c` has it at progress p (0..1). `dt` > 0 smooths a
## ball-follow look target; 0 (a still, or the gap) snaps.
func _apply(c: Dictionary, p: float, dt: float = 0.0) -> void:
	var e := _ease(p, String(c.get("ease", "sine")))
	var pos: Vector3
	var look: Vector3
	if c.type == "orbit":
		# pos = centre + (sin a * r, h, cos a * r): angle 0 is the south side of the
		# centre, 90 the east. `lift` raises the look-at point above the centre.
		var ctr: Vector3 = c.c
		var r := lerpf(c.r.x, c.r.y, e)
		var h := lerpf(c.h.x, c.h.y, e)
		var a := deg_to_rad(lerpf(c.a.x, c.a.y, e))
		pos = ctr + Vector3(sin(a) * r, h, cos(a) * r)
		look = ctr + Vector3(0.0, float(c.get("lift", 0.0)), 0.0)
	else:
		pos = (c.a as Vector3).lerp(c.b as Vector3, e)
		look = (c.la as Vector3).lerp(c.lb as Vector3, e)
	if c.get("follow", false) and _camera.ball != null:
		var target := _camera.ball.global_position + Vector3(0.0, 1.0, 0.0)
		if dt <= 0.0 or not _look_primed:
			_look_smooth = target
			_look_primed = true
		else:
			_look_smooth = _look_smooth.lerp(target, 1.0 - exp(-float(c.get("follow_rate", 2.5)) * dt))
		look = _look_smooth
	_cam.fov = lerpf(c.fov.x, c.fov.y, e)
	_cam.global_position = pos
	_cam.look_at(look)


# ── Clip lists ───────────────────────────────────────────────────────────────
# Godot axes: +x east, +z south, -z north (the stands and clubhouse), y up. The
# broadcast camera normally sits south; b-roll goes everywhere. `ease`: sine (default),
# linear (constant speed, for a steady pan), smooth, out, in.

func _move(name: String, dur: float, a: Vector3, b: Vector3, la: Vector3, lb: Vector3,
		fov: Vector2, ease_kind := "sine", follow := false) -> Dictionary:
	return {"name": name, "dur": dur, "type": "move", "a": a, "b": b, "la": la, "lb": lb,
		"fov": fov, "ease": ease_kind, "follow": follow}


func _orbit(name: String, dur: float, ctr: Vector3, r: Vector2, h: Vector2, ang: Vector2,
		fov: Vector2, lift := 0.0, ease_kind := "sine") -> Dictionary:
	return {"name": name, "dur": dur, "type": "orbit", "c": ctr, "r": r, "h": h, "a": ang,
		"fov": fov, "lift": lift, "ease": ease_kind}


func _clips_for(field: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if field == "regional":
		out.append_array(_regional_clips())
	else:
		out.append_array(_state_clips())
	return out


func _state_clips() -> Array[Dictionary]:
	return [
		_move("s4_01_crane_reveal", 13.0, Vector3(0, 70, 150), Vector3(0, 21, 96),
			Vector3(0, -35, -40), Vector3(0, 7, -78), Vector2(55, 50)),
		_orbit("s4_02_orbit_high", 20.0, Vector3(0, -16, -10), Vector2(135, 135),
			Vector2(88, 66), Vector2(-60, 120), Vector2(50, 50), 0.0, "linear"),
		_move("s4_03_pan_stand_front", 11.0, Vector3(-55, 2.2, -42), Vector3(-55, 2.2, -42),
			Vector3(-46, 5, -80), Vector3(46, 5, -80), Vector2(48, 48), "linear"),
		_move("s4_04_push_in_race", 10.0, Vector3(0, 1.7, -22), Vector3(0, 1.9, -61),
			Vector3(0, 3.5, -80), Vector3(0, 4.0, -80), Vector2(50, 40), "smooth"),
		_move("s4_05_clubhouse_truck", 12.0, Vector3(-8, 3.0, -38), Vector3(-92, 3.2, -30),
			Vector3(-60, 5, -78), Vector3(-62, 5, -78), Vector2(45, 45), "sine"),
		_move("s4_06_hill_view_dolly", 14.0, Vector3(-48, 15, 142), Vector3(12, 12, 114),
			Vector3(0, 6, -75), Vector3(0, 6, -75), Vector2(52, 44), "smooth"),
		_orbit("s4_07_arc_round_stand", 15.0, Vector3(0, 0, -78), Vector2(78, 62),
			Vector2(9, 5), Vector2(-52, 52), Vector2(46, 46), 6.0, "sine"),
		_move("s4_08_end_telephoto", 14.0, Vector3(-104, 4.5, 30), Vector3(-104, 4.5, 30),
			Vector3(0, 1, 0), Vector3(0, 1, 0), Vector2(26, 26), "linear", true),
		_move("s4_09_low_touchline_follow", 12.0, Vector3(-30, 1.7, 86), Vector3(30, 1.7, 86),
			Vector3(0, 1, 0), Vector3(0, 1, 0), Vector2(32, 32), "linear", true),
		_orbit("s4_10_bench_orbit", 11.0, Vector3(0, 5.25, 101.5), Vector2(8, 5.5),
			Vector2(2.6, 2.0), Vector2(-35, 35), Vector2(40, 40), 0.7, "sine"),
	]


func _regional_clips() -> Array[Dictionary]:
	return [
		_move("s3_01_crane_reveal", 13.0, Vector3(0, 70, 150), Vector3(0, 21, 96),
			Vector3(0, -35, -40), Vector3(0, 7, -78), Vector2(55, 50)),
		_orbit("s3_02_orbit_high", 20.0, Vector3(0, -16, -10), Vector2(135, 135),
			Vector2(88, 66), Vector2(-60, 120), Vector2(50, 50), 0.0, "linear"),
		_move("s3_03_pan_stand_front", 11.0, Vector3(-45, 2.2, -42), Vector3(-45, 2.2, -42),
			Vector3(-38, 4, -82), Vector3(38, 4, -82), Vector2(48, 48), "linear"),
		_move("s3_04_clubhouse_truck", 12.0, Vector3(-20, 3.0, -36), Vector3(-90, 3.2, -30),
			Vector3(-70, 5, -72), Vector3(-72, 5, -72), Vector2(45, 45), "sine"),
		_move("s3_05_scoreboard_push", 11.0, Vector3(30, 3.5, -28), Vector3(52, 4.5, -52),
			Vector3(66, 6, -68), Vector3(66, 6, -68), Vector2(48, 40), "smooth"),
		_orbit("s3_06_arc_round_stand", 15.0, Vector3(0, 0, -82), Vector2(80, 64),
			Vector2(9, 5), Vector2(-52, 52), Vector2(46, 46), 6.0, "sine"),
		_move("s3_07_south_looking_north", 14.0, Vector3(0, 10, 152), Vector3(0, 6, 108),
			Vector3(0, 6, -75), Vector3(0, 6, -75), Vector2(52, 44), "smooth"),
		_move("s3_08_end_telephoto", 14.0, Vector3(104, 4.5, 30), Vector3(104, 4.5, 30),
			Vector3(0, 1, 0), Vector3(0, 1, 0), Vector2(26, 26), "linear", true),
		_move("s3_09_low_touchline_follow", 12.0, Vector3(-30, 1.7, 86), Vector3(30, 1.7, 86),
			Vector3(0, 1, 0), Vector3(0, 1, 0), Vector2(34, 34), "linear", true),
	]
