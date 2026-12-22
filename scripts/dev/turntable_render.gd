extends Node

## Dev-only: one 360-degree turn of a character model on the character screen's studio backdrop
## (CharacterBackdrop: same light, floor ring and idle loop), rendered to an mp4 at any size.
## The figure turns on the spot; the camera stays where the character screen puts it.
##   godot --path . res://scenes/dev/turntable_render.tscn -- --model=procedural --out=<dir> [--size=2160x3840]
##       [--seconds=4] [--fps=30] [--name=turn_procedural] [--zoom=1.0] [--crf=14] [--preset=medium]
## --field=1 park (default, as on the character screen), 0 generated, 2 bush; --lift / --shift nudge the camera.
## --zoom < 1 moves the camera in, > 1 out (multiplies the screen's own distance).

const BACKDROP := preload("res://scenes/ui/character_backdrop.tscn")

var _args := {}


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var size := Vector2i(2160, 3840)
	if _args.has("size"):
		var wh := String(_args.size).split("x")
		size = Vector2i(int(wh[0]), int(wh[1]))
	var model := String(_args.get("model", "procedural"))
	var secs := float(_args.get("seconds", "4"))
	var fps := int(_args.get("fps", "30"))
	var zoom := float(_args.get("zoom", "1.0"))
	var out := ProjectSettings.globalize_path(String(_args.get("out", "res://highlights/turntable")))
	DirAccess.make_dir_recursive_absolute(out)
	var name := String(_args.get("name", "turn_%s" % model))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)

	CharacterProfile.model_id = model
	var view := SubViewport.new()
	view.size = size
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.msaa_3d = Viewport.MSAA_4X
	add_child(view)
	var backdrop := BACKDROP.instantiate()
	backdrop.subject_screen_x = 0.5   # centred (the character screen parks the figure at 0.764)
	backdrop.dress_field = int(_args.get("field", "1"))   # 1 = the park, as on the character screen
	view.add_child(backdrop)
	await get_tree().process_frame
	await get_tree().process_frame
	var cam: Camera3D = backdrop._camera
	cam.current = true
	cam.position = cam.position * Vector3(1, 1, zoom) if zoom != 1.0 else cam.position
	cam.position.y -= float(_args.get("lift", "0.0"))   # lowering the camera moves the figure up the frame
	cam.position.x += float(_args.get("shift", "0.0"))
	var rig: Node3D = backdrop._rig_holder
	var base_y := rig.rotation.y
	for i in 30:   # let the idle settle
		await get_tree().process_frame

	var ffmpeg := HighlightPaths.ffmpeg()
	var pipe := OS.execute_with_pipe(ffmpeg, ["-y", "-loglevel", "error", "-nostats",
		"-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "%dx%d" % [size.x, size.y], "-r", str(fps), "-i", "pipe:0",
		"-vf", "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p",
		"-c:v", "libx264", "-preset", String(_args.get("preset", "medium")), "-crf", String(_args.get("crf", "14")),
		"-profile:v", "high", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709",
		"-movflags", "+faststart", out.path_join(name + ".mp4")])
	var frames := int(secs * fps)
	for f in frames:
		rig.rotation.y = base_y + TAU * float(f) / float(frames)
		await RenderingServer.frame_post_draw
		var image := view.get_texture().get_image()
		if image.get_format() != Image.FORMAT_RGB8:
			image.convert(Image.FORMAT_RGB8)
		(pipe.stdio as FileAccess).store_buffer(image.get_data())
		if f == frames / 4:
			var t := image.duplicate() as Image
			t.resize(size.x / 4, size.y / 4, Image.INTERPOLATE_LANCZOS)
			t.save_jpg(out.path_join(name + ".jpg"), 0.9)
	(pipe.stdio as FileAccess).close()
	while OS.is_process_running(int(pipe.pid)):
		await get_tree().create_timer(0.2).timeout
	print("TURNTABLE %s  %d frames  %s" % [name, frames, out])
	get_tree().quit()
