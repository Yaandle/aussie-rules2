extends Node

## Dev tool: re-renders an exported highlights folder from its own clips.
## Use it when the folder's full-match recording (match.replay) is damaged
## and highlight.mp4 came out wrong: each NN_type.replay is a separate, whole
## recording of one moment, and moments.json says what each one is. This
## loads them all, renders every clip as 16:9 video with HighlightExporter
## into a new folder under highlights/rerender/, and joins the clips, in
## match order, into highlight.mp4 there. The source folder isn't touched.
##
## Windowed (it renders), with ffmpeg on PATH or in HighlightPaths.ffmpeg():
##   godot --path . res://scenes/dev/highlight_rerender.tscn -- --src=<export folder>

var _exporter: HighlightExporter


func _ready() -> void:
	var src := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--src="):
			src = arg.substr(6)
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(src.path_join("moments.json")))
	if src == "" or not (doc is Dictionary):
		push_error("usage: -- --src=<export folder with moments.json>")
		get_tree().quit(2)
		return
	var moments: Array[Dictionary] = []
	for row: Dictionary in doc.moments:
		var clip := ReplayClip.load_file(src.path_join(String(row.files.replay)))
		if clip == null or clip.frame_count() == 0:
			push_warning("skipping %s: unreadable" % row.files.replay)
			continue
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
