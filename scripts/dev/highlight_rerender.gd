extends Node

## Dev tool: renders an exported highlights folder again, into a new folder
## under highlights/rerender/. The source folder isn't touched.
##
## With --match: the whole export again from its match.replay, as the export
## window makes it (match_16x9.mp4, highlight.mp4, match_video.json), with the
## original export's match camera. The way to re-render an older match with
## today's playback (2026-12-31: 60 fps, stale frames filled).
##   godot --path . res://scenes/dev/highlight_rerender.tscn -- --match --src=<export folder>
##
## Without it: from its own clips. Use that when the folder's full-match recording (match.replay) is damaged
## and highlight.mp4 came out wrong: each NN_type.replay is a separate, whole
## recording of one moment, and moments.json says what each one is. This
## loads them all, renders every clip as 16:9 video with HighlightExporter
## into a new folder under highlights/rerender/, and joins the clips, in
## match order, into highlight.mp4 there.
##
## Windowed (it renders), with ffmpeg on PATH or in HighlightPaths.ffmpeg():
##   godot --path . res://scenes/dev/highlight_rerender.tscn -- --src=<export folder>

var _exporter: HighlightExporter


func _ready() -> void:
	var src := ""
	var whole := false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--src="):
			src = arg.substr(6).replace("\\", "/").trim_suffix("/")
		elif arg == "--match":
			whole = true
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(src.path_join("moments.json")))
	if src == "" or not (doc is Dictionary):
		push_error("usage: -- [--match] --src=<export folder with moments.json>")
		get_tree().quit(2)
		return
	if whole:
		await _render_match(src, doc)
		return
	# Older clips weren't sampled evenly: their frames' times are in match.json.
	var frame_times: Array = []
	var match_doc: Variant = null
	if FileAccess.file_exists(src.path_join(HighlightPaths.MATCH_JSON)):
		match_doc = JSON.parse_string(FileAccess.get_file_as_string(src.path_join(HighlightPaths.MATCH_JSON)))
	if match_doc is Dictionary:
		frame_times = match_doc.get("frame_times", [])
	var moments: Array[Dictionary] = []
	for row: Dictionary in doc.moments:
		var clip := ReplayClip.load_file(src.path_join(String(row.files.replay)))
		if clip == null or clip.frame_count() == 0:
			push_warning("skipping %s: unreadable" % row.files.replay)
			continue
		if not clip.even() and row.has("match_from") and int(row.match_from) + clip.frame_count() <= frame_times.size():
			for i in clip.frame_count():
				clip.times.append(float(frame_times[int(row.match_from) + i]))
		var moment := row.duplicate(true)
		moment["clip"] = clip
		moment["human"] = row.get("human_involved", false)
		moment.erase("files")
		moments.append(moment)
	var stage := ReplayStage.new()
	add_child(stage)
	_exporter = HighlightExporter.new()
	_exporter.stage = stage
	add_child(_exporter)
	_exporter.progress.connect(func(text: String, f: float) -> void: print("%3d%%  %s" % [int(f * 100.0), text]))
	var folder := await _exporter.export_moments(moments, doc.get("match", {}),
		{"full_match": {}, "clips": true, "aspect": "16x9", "subfolder": "rerender"})
	await _join(folder)
	print("RERENDER done: ", folder)
	get_tree().quit()


## --match: a copy of the recording and the moments in a new folder, rendered by
## the exporter's own full-match path.
func _render_match(src: String, doc: Dictionary) -> void:
	var info: Dictionary = doc.get("match", {})
	var folder := HighlightPaths.match_folder(String(info.get("home", "Home")), String(info.get("away", "Away")),
		"rerender")
	var names: Array[String] = [HighlightPaths.MATCH_REPLAY, HighlightPaths.MATCH_JSON]
	for row: Dictionary in doc.moments:
		names.append(String(row.files.replay))
	for file in names:
		if DirAccess.copy_absolute(src.path_join(file), folder.path_join(file)) != OK:
			push_error("can't copy %s from %s" % [file, src])
			get_tree().quit(1)
			return
	var copy := doc.duplicate(true)
	if copy.has("output"):
		copy.output.folder = folder
	var out := FileAccess.open(folder.path_join("moments.json"), FileAccess.WRITE)
	out.store_string(JSON.stringify(copy, "  ", false))
	out.close()
	var camera := HighlightPrefs.match_camera()
	if FileAccess.file_exists(src.path_join(HighlightExporter.MATCH_VIDEO_JSON)):
		var old: Variant = JSON.parse_string(FileAccess.get_file_as_string(src.path_join(HighlightExporter.MATCH_VIDEO_JSON)))
		if old is Dictionary:
			camera = String(old.get("camera", camera))
	var stage := ReplayStage.new()
	add_child(stage)
	_exporter = HighlightExporter.new()
	_exporter.stage = stage
	add_child(_exporter)
	_exporter.progress.connect(func(text: String, f: float) -> void:
		print("%3d%%  %s" % [int(f * 100.0), text])
		_exporter._status_tick(folder, text, f))
	var started := Time.get_ticks_msec()
	var complete := await _exporter.export_full_match(folder, MatchCameraPlan.from_export(folder, camera))
	_exporter._write_status(folder, "complete" if complete else "cancelled", 1.0, "done")
	print("RERENDER %s in %d s: %s" % ["done" if complete else "INCOMPLETE",
		(Time.get_ticks_msec() - started) / 1000, folder])
	get_tree().quit(0 if complete else 1)


## highlight.mp4 from the clips' own mp4s, in order.
func _join(folder: String) -> void:
	var ffmpeg := HighlightPaths.ffmpeg()
	if ffmpeg == "":
		return
	var list := FileAccess.open(folder.path_join("clips.txt"), FileAccess.WRITE)
	var names := DirAccess.get_files_at(folder)
	names.sort()
	for n in names:
		if n.ends_with("_16x9.mp4"):
			list.store_line("file '%s'" % n)
	list.close()
	var out := folder.path_join("highlight.mp4")
	var pid := OS.create_process(ffmpeg, ["-y", "-loglevel", "error", "-f", "concat", "-safe", "0",
		"-i", folder.path_join("clips.txt"), "-c", "copy", "-movflags", "+faststart", out])
	while OS.is_process_running(pid):
		await get_tree().create_timer(0.5).timeout
	DirAccess.remove_absolute(folder.path_join("clips.txt"))
