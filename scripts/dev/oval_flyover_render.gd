extends Node

## Dev tool: renders empty-ground flyover footage of the two ovals (2026-12-17),
## the same kind of slow camera moves as the menu's montage (MenuBackdrop) but
## at video quality, for trailers and the menu background. No players, no ball,
## no umpires, no HUD: just the ground, its markings, the boundary and the
## environment, lit like a match (ReplayStage's sun and broadcast_environment).
##
##   Godot_console.exe --path . res://scenes/dev/oval_flyover_render.tscn -- \
##       [--out=res://highlights/oval_flyover/<date>] [--size=3840x2160] \
##       [--fps=60] [--seconds=8] [--only=park_field,bush_wide] [--stills] [--crf=12]
##   (windowed: it needs a GPU; --headless has no renderer.)
##
## Per oval, three clips in this order: `field` (a low glide down the ground
## toward the goals), `boundary` (along the wing just outside the boundary
## line, looking along it) and `wide` (a high orbit showing the whole ground
## and its surrounds). Field 1, the park (CLASSIC), first; then Field 2, the
## bush oval (OVAL_1). Clips move at a constant speed with no easing, so an
## editor can cut into or out of any frame. Output: <out>/NN_<oval>_<shot>.mp4
## (H.264 High, BT.709, CRF 12), a sequence.mp4 of all of them back to back,
## and a mid-clip JPEG per shot in _thumbs/. `--stills` writes only the
## first/middle/last frame of each shot, to check framing quickly.
##
## Settings.field_style is set in memory only, never saved.

const ENVIRONMENT := preload("res://materials/broadcast_environment.tres")
const FIELD_SCENE := preload("res://scenes/field/field.tscn")
## Frames rendered and thrown away after a ground is built, so the shadow
## cascades, MultiMesh batches and any shader warm-up are settled first.
const WARM_FRAMES := 20

var _args := {}
var _size := Vector2i(3840, 2160)
var _fps := 60
var _seconds := 8.0
var _crf := 12
var _stills := false
var _out := ""
var _root: Node3D
var _view: SubViewport
var _camera: Camera3D
var _sun: DirectionalLight3D
var _env: Environment
var _files: Array[String] = []


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if _args.has("size"):
		var wh := String(_args.size).split("x")
		_size = Vector2i(int(wh[0]), int(wh[1]))
	_fps = int(_args.get("fps", "60"))
	_seconds = float(_args.get("seconds", "8"))
	_crf = int(_args.get("crf", "12"))
	_stills = _args.has("stills")
	_out = ProjectSettings.globalize_path(String(_args.get("out",
		"res://highlights/oval_flyover/%s" % Time.get_date_string_from_system())))
	DirAccess.make_dir_recursive_absolute(_out.path_join("_thumbs"))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	RenderingServer.directional_shadow_atlas_set_size(8192, true)
	var only := String(_args.get("only", "")).split(",", false)
	var number := 0
	for oval: String in ["park", "bush"]:
		var built := false
		for shot: Dictionary in _shots():
			number += 1
			var id := "%s_%s" % [oval, shot.name]
			if not only.is_empty() and not only.has(id):
				continue
			if not built:
				await _build(oval)
				built = true
			await _render(shot, "%02d_%s" % [number, id])
	if not _stills and _files.size() > 1:
		_concat()
	print("FLYOVER done: %d clips -> %s" % [_files.size(), _out])
	get_tree().quit()


## Each shot is a camera path over `t` in [0, 1] (constant speed): position,
## look point and vertical fov. The boundary ellipse is 82.5 x 67.5 m, the
## goal lines are at x = +-81 and the fence sits 9 m outside the boundary.
func _shots() -> Array[Dictionary]:
	var a := Tuning.FIELD_HALF_LENGTH
	var b := Tuning.FIELD_HALF_WIDTH
	var goal_x := a - Field.GOAL_LINE_INSET
	return [
		{"name": "field", "shadow": 160.0, "path": func(t: float) -> Array:
			# Low behind the goals, sliding across, looking down the whole ground
			# with the posts framing it (the menu montage's first angle).
			var pos := Vector3(goal_x + 8.5, 3.2, -16.0).lerp(Vector3(goal_x + 8.5, 3.8, 16.0), t)
			return [pos, Vector3(12.0, 0.0, 0.0), 44.0]},
		{"name": "boundary", "shadow": 160.0, "path": func(t: float) -> Array:
			# Along the wing just outside the boundary line, looking along it
			# and a little in, so the line curves away ahead with the fence and
			# the surrounds on one side and the ground on the other.
			var th := deg_to_rad(lerpf(68.0, 112.0, t))
			var pos := Vector3((a + 4.0) * cos(th), 1.6, (b + 4.0) * sin(th))
			var ahead := th + deg_to_rad(32.0)
			var look := Vector3((a - 4.0) * cos(ahead), 1.2, (b - 4.0) * sin(ahead))
			return [pos, look, 42.0]},
		{"name": "wide", "shadow": 420.0, "fog": 0.35, "path": func(t: float) -> Array:
			# A high, slow orbit of the whole ground and what's around it,
			# pitched down far enough that the top of the frame stays on the
			# trees: the ground slab ends ~500 m out (Field.SURROUND_MARGIN)
			# and a shallower lens showed its edge against the sky.
			var th := deg_to_rad(lerpf(-150.0, -105.0, t))
			var pos := Vector3(150.0 * cos(th), lerpf(108.0, 100.0, t), 128.0 * sin(th))
			return [pos, Vector3(0.0, -6.0, 0.0), 40.0]},
		{"name": "scoreboard", "shadow": 160.0, "path": func(t: float) -> Array:
			# A low dolly across the ground, well inside the boundary, with the
			# camera gently turning so the ground's scoreboard (north of centre,
			# 82 m out, facing the pitch) slides past: the trees, fence and
			# board shift against each other. Added 2026-12-21 for the Stage 1
			# tackle-model video (use a 4:5 --size; the framing is for portrait).
			var e := t * t * (3.0 - 2.0 * t)
			var pos := Vector3(lerpf(-24.0, 24.0, e), lerpf(2.2, 2.8, e), -47.0)
			var look := Vector3(lerpf(-9.0, 9.0, e), 4.6, -82.0)
			return [pos, look, 30.0]},
	]


func _build(oval: String) -> void:
	if _root != null:
		_root.queue_free()
		_root = null
		await get_tree().process_frame
	# Field reads Settings in its _ready; never saved (Settings only writes on save).
	Settings.field_style = Settings.FieldStyle.CLASSIC if oval == "park" else Settings.FieldStyle.OVAL_1
	_view = SubViewport.new()
	_view.size = _size
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_view.msaa_3d = Viewport.MSAA_8X
	_view.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	_view.mesh_lod_threshold = 0.0
	_view.positional_shadow_atlas_size = 4096
	_root = Node3D.new()
	_view.add_child(_root)
	add_child(_view)
	var environment := WorldEnvironment.new()
	# A copy, so a shot can thin the fog (the wide orbit looks through far
	# more air than any match camera does) without touching the resource.
	_env = ENVIRONMENT.duplicate() as Environment
	environment.environment = _env
	_root.add_child(environment)
	_sun = DirectionalLight3D.new()
	# ReplayStage's (and so full_game.tscn's) sun, with more shadow reach.
	_sun.transform = Transform3D(Basis(Vector3(0.8637, -0.3627, 0.3499), Vector3(0.0, 0.6943, 0.7197),
		Vector3(-0.5039, -0.6216, 0.5998)).transposed(), Vector3(0.0, 40.0, 0.0))
	_sun.light_energy = 1.05
	_sun.light_angular_distance = 0.0
	_sun.shadow_bias = 0.05
	_sun.shadow_normal_bias = 1.0
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.shadow_enabled = true
	_sun.shadow_opacity = 0.9
	_sun.directional_shadow_blend_splits = true
	_root.add_child(_sun)
	var field := FIELD_SCENE.instantiate() as Field
	field.follow_field_style = true
	_root.add_child(field)
	var umpires := field.get_node_or_null("Umpires") as Node3D
	if umpires != null:
		umpires.visible = false
		umpires.process_mode = Node.PROCESS_MODE_DISABLED
	_camera = Camera3D.new()
	_camera.current = true
	_camera.near = 0.2
	_camera.far = 1500.0
	_root.add_child(_camera)
	await get_tree().process_frame
	await get_tree().process_frame


func _place(shot: Dictionary, t: float) -> void:
	var p: Array = (shot.path as Callable).call(t)
	_camera.fov = float(p[2])
	_camera.global_position = p[0]
	_camera.look_at(p[1], Vector3.UP)


func _render(shot: Dictionary, name: String) -> void:
	_sun.directional_shadow_max_distance = float(shot.shadow)
	_env.fog_density = ENVIRONMENT.fog_density * float(shot.get("fog", 1.0))
	var frames := maxi(2, roundi(_seconds * _fps))
	_place(shot, 0.0)
	for i in WARM_FRAMES:
		await RenderingServer.frame_post_draw
	if _stills:
		for f: int in [0, frames / 2, frames - 1]:
			_place(shot, float(f) / float(frames - 1))
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			var still := _view.get_texture().get_image()
			still.convert(Image.FORMAT_RGB8)
			still.resize(1920, 1080, Image.INTERPOLATE_LANCZOS)
			still.save_jpg(_out.path_join("_thumbs/%s_%d.jpg" % [name, f]), 0.9)
		print("FLYOVER stills %s" % name)
		return
	var path := _out.path_join(name + ".mp4")
	var pipe := OS.execute_with_pipe(HighlightPaths.ffmpeg(), ["-y", "-loglevel", "error", "-nostats",
		"-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "%dx%d" % [_size.x, _size.y], "-r", str(_fps), "-i", "pipe:0",
		"-vf", "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p",
		"-c:v", "libx264", "-preset", "slow", "-crf", str(_crf), "-profile:v", "high", "-g", str(_fps),
		"-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709",
		"-movflags", "+faststart", path])
	if pipe.is_empty():
		push_error("FLYOVER: no ffmpeg")
		return
	var t0 := Time.get_ticks_msec()
	for f in frames:
		_place(shot, float(f) / float(frames - 1))
		await RenderingServer.frame_post_draw
		var image := _view.get_texture().get_image()
		if image.get_format() != Image.FORMAT_RGB8:
			image.convert(Image.FORMAT_RGB8)
		if f == frames / 2:
			var thumb := image.duplicate() as Image
			thumb.resize(960, 540, Image.INTERPOLATE_LANCZOS)
			thumb.save_jpg(_out.path_join("_thumbs/%s.jpg" % name), 0.9)
		(pipe.stdio as FileAccess).store_buffer(image.get_data())
	(pipe.stdio as FileAccess).close()
	while OS.is_process_running(int(pipe.pid)):
		await get_tree().create_timer(0.2).timeout
	_files.append(path)
	print("FLYOVER %s  %d frames in %.1fs" % [name, frames, float(Time.get_ticks_msec() - t0) / 1000.0])


## All clips back to back, hard cuts, no re-encode.
func _concat() -> void:
	var list := _out.path_join("_concat.txt")
	var f := FileAccess.open(list, FileAccess.WRITE)
	for p in _files:
		f.store_line("file '%s'" % p.replace("\\", "/"))
	f.close()
	OS.execute(HighlightPaths.ffmpeg(), ["-y", "-loglevel", "error", "-f", "concat", "-safe", "0",
		"-i", list, "-c", "copy", "-movflags", "+faststart", _out.path_join("sequence.mp4")])
	DirAccess.remove_absolute(list)
