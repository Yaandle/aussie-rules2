extends Node

## Dev tool: renders one stretch of an exported match.replay to an mp4, with the
## cameras the export itself would use there, for before / after comparisons of
## replay playback.
##
## Video frame j shows recorder time t_from + j / fps (match.json's
## `frame_times`), so two runs at different frame rates show the same play at
## the same speed. `--save-camera` writes where the lens was on every frame and
## `--camera` flies that path again, so a change to playback can't move the
## camera between the two clips.
##
## Windowed (it renders), with ffmpeg where HighlightPaths.ffmpeg() finds it:
##   godot --path . res://scenes/dev/replay_window.tscn -- --src=<export folder>
##     --from=26115 --to=26379 --out=<file.mp4> [--fps=60]
##     [--save-camera=<json> | --camera=<json>]


func _ready() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		var at := arg.find("=")
		if arg.begins_with("--") and at > 0:
			args[arg.substr(2, at - 2)] = arg.substr(at + 1)
	var src := String(args.get("src", ""))
	var out := String(args.get("out", ""))
	var fps := int(args.get("fps", 60))
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(src.path_join("match.json")))
	var clip := ReplayClip.load_file(src.path_join("match.replay"))
	if out == "" or not (doc is Dictionary) or clip == null:
		push_error("usage: -- --src=<export folder> --from=N --to=N --out=<mp4> [--fps=60]")
		get_tree().quit(2)
		return

	var cut := FullMatchCut.new()
	cut.fps = float(fps)
	for t in doc.frame_times:
		cut.times.append(float(t))
	var from := clampi(int(args.get("from", 0)), 0, clip.frame_count() - 1)
	var to := clampi(int(args.get("to", clip.frame_count() - 1)), from, clip.frame_count() - 1)
	var span := {"from": from, "to": to, "t_from": cut.times[from], "t_to": cut.times[to]}
	var total := int(floor((float(span.t_to) - float(span.t_from)) * fps)) + 1

	var flown: Array = []
	if args.has("camera"):
		flown = JSON.parse_string(FileAccess.get_file_as_string(String(args.camera))).frames
	var track: Array = []

	var stage := ReplayStage.new()
	add_child(stage)
	var viewport := SubViewport.new()
	viewport.size = HighlightTable.EXPORT_LANDSCAPE
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.msaa_3d = Viewport.MSAA_4X
	var camera := Camera3D.new()
	camera.current = true
	viewport.add_child(camera)
	stage.add_child(viewport)
	clip.times = cut.times
	stage.load_clip(clip)
	var plan := MatchCameraPlan.from_export(src, HighlightPrefs.match_camera())

	DirAccess.make_dir_recursive_absolute(out.get_base_dir())
	var size := viewport.size
	var pipe := OS.execute_with_pipe(HighlightPaths.ffmpeg(), ["-y", "-loglevel", "error", "-nostats",
		"-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "%dx%d" % [size.x, size.y], "-r", str(fps), "-i", "pipe:0",
		"-c:v", "libx264", "-preset", "medium", "-crf", "16", "-pix_fmt", "yuv420p", "-movflags", "+faststart", out])
	if pipe.is_empty():
		push_error("replay_window: couldn't start ffmpeg")
		get_tree().quit(1)
		return
	var stretch := -2
	for j in total:
		var source := cut.source_frame(span, j)
		var s := plan.at(int(round(source)))
		var snap := j == 0 or s != stretch
		if s != stretch:
			stage.set_context(plan.context(s))
			stretch = s
		stage.apply_frame(source)
		var time := float(span.t_from) + float(j) / fps
		if flown.is_empty():
			stage.frame_camera(camera, plan.preset(s), false, float(j) / fps, 1.0 / fps, snap)
			var q := camera.global_transform.basis.get_rotation_quaternion()
			var p := camera.global_position
			track.append({"t": time, "cut": snap, "shot": "%d:%s" % [s, stage.current_shot().index],
				"pos": [p.x, p.y, p.z], "rot": [q.x, q.y, q.z, q.w], "fov": camera.fov})
		else:
			_fly(camera, flown, time)
		await RenderingServer.frame_post_draw
		var image := viewport.get_texture().get_image()
		if image.get_format() != Image.FORMAT_RGB8:
			image.convert(Image.FORMAT_RGB8)
		(pipe.stdio as FileAccess).store_buffer(image.get_data())
	(pipe.stdio as FileAccess).close()
	while OS.is_process_running(int(pipe.pid)):
		await get_tree().create_timer(0.2).timeout
	if args.has("save-camera"):
		var file := FileAccess.open(String(args["save-camera"]), FileAccess.WRITE)
		file.store_string(JSON.stringify({"fps": fps, "frames": track}))
		file.close()
	print("REPLAY WINDOW done: %s, %d frames at %d fps" % [out, total, fps])
	get_tree().quit()


## Puts `camera` where the saved path had it at recorder time `t`. A cut in the
## path holds the old shot until the new one starts.
func _fly(camera: Camera3D, frames: Array, t: float) -> void:
	var i := 0
	while i < frames.size() - 2 and float(frames[i + 1].t) <= t + 1e-6:
		i += 1
	var a: Dictionary = frames[i]
	var b: Dictionary = frames[mini(i + 1, frames.size() - 1)]
	var gap := float(b.t) - float(a.t)
	var w := clampf((t - float(a.t)) / gap, 0.0, 1.0) if gap > 0.0 else 0.0
	if bool(b.cut) or String(b.shot) != String(a.shot):
		w = 1.0 if t >= float(b.t) - 1e-6 else 0.0
	var pa := Vector3(a.pos[0], a.pos[1], a.pos[2])
	var pb := Vector3(b.pos[0], b.pos[1], b.pos[2])
	var qa := Quaternion(a.rot[0], a.rot[1], a.rot[2], a.rot[3]).normalized()
	var qb := Quaternion(b.rot[0], b.rot[1], b.rot[2], b.rot[3]).normalized()
	camera.fov = lerpf(float(a.fov), float(b.fov), w)
	camera.global_transform = Transform3D(Basis(qa.slerp(qb, w)), pa.lerp(pb, w))
