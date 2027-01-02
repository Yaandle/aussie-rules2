extends Node

## Dev check: how often a RUNNING player is frozen in a match recording, as
## saved and as ReplayStage plays it back, CPU (Away) and Home apart. Frozen:
## position, facing and every bone identical to the frame before (what made
## highlights look choppy, 2026-12-31: a far body's animation LOD skipped it and
## the recorder kept its old pose). Exit 1 when either team's players freeze in
## LIMIT or more of their running frames, played back (or, for a recording made
## since even sampling, as saved too). Played back, bones held for LIMIT or more
## of running frames fail as well: a body skating along in one pose. As saved
## that is expected of a `lod_poses` recording, which playback fills in.
##
##   godot --headless --path . res://scenes/dev/replay_smooth_check.tscn -- \
##       [--src=<folder with match.replay>] [--from=N --to=N | --all] [--fps=60]
##
## --src defaults to highlights/_recording. The windows default to the goals in
## the folder's moments.json, else the whole match.

const LIMIT := 0.02
## Horizontal speed that counts as running, m/s, over SPEED_SPAN either side.
const RUN_SPEED := 2.0
const SPEED_SPAN := 0.25
## Above this it's a reset to a set play, not running.
const TOP_SPEED := 12.0
## Played back, "identical" allows float noise: blending two equal keys gives
## values a few millionths apart. A runner at RUN_SPEED moves 33 mm a frame.
const SAME_METRES := 0.001
const SAME_TURN := 0.0002

var _groups := {}


func _ready() -> void:
	var args := {}
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var src := String(args.get("src", HighlightPaths.recording_dir()))
	var fps := float(args.get("fps", 60))
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(src.path_join("match.json")))
	var clip := ReplayClip.load_file(src.path_join("match.replay"))
	if not (doc is Dictionary) or clip == null or clip.frame_count() == 0:
		push_error("no match.replay / match.json in %s" % src)
		get_tree().quit(2)
		return
	var times := PackedFloat64Array()
	for t in doc.frame_times:
		times.append(float(t))
	var even := String(clip.meta.get("sampling", "")) == "even"

	var windows: Array[Vector2i] = []
	var moments: Variant = null
	if FileAccess.file_exists(src.path_join("moments.json")):
		moments = JSON.parse_string(FileAccess.get_file_as_string(src.path_join("moments.json")))
	if args.has("from"):
		windows.append(Vector2i(int(args.from), int(args.get("to", clip.frame_count() - 1))))
	elif not args.has("all") and moments is Dictionary:
		for row: Dictionary in moments.moments:
			if String(row.type) == "goal" and row.has("match_from"):
				windows.append(Vector2i(int(row.match_from), int(row.match_to)))
	if windows.is_empty():
		windows.append(Vector2i(0, clip.frame_count() - 1))

	print("SMOOTH %s: %d frames at %d fps%s, %d window(s)" % [src, clip.frame_count(), int(clip.fps()),
		", even sampling" if even else "", windows.size()])
	_report_times(times, windows)

	var failures := 0
	_groups = {}
	for w in windows:
		_as_saved(clip, times, w)
	# A lod_poses recording holds far bodies' bones on purpose: only playback counts.
	failures += _report("as saved", even and not bool(clip.meta.get("lod_poses", false)))

	_groups = {}
	var stage := ReplayStage.new()
	add_child(stage)
	if "times" in clip:
		clip.set("times", times)
	stage.load_clip(clip)
	for w in windows:
		_as_played(stage, clip, times, w, fps)
	failures += _report("played back at %d fps" % int(fps), true)

	print("SMOOTH %s" % ("PASS" if failures == 0 else "FAIL"))
	get_tree().quit(1 if failures > 0 else 0)


func _report_times(times: PackedFloat64Array, windows: Array[Vector2i]) -> void:
	var low := INF
	var high := 0.0
	for w in windows:
		for i in range(w.x, mini(w.y, times.size() - 1)):
			var d := times[i + 1] - times[i]
			low = minf(low, d)
			high = maxf(high, d)
	print("SMOOTH sample spacing %.1f to %.1f ms" % [low * 1000.0, high * 1000.0])


func _as_saved(clip: ReplayClip, times: PackedFloat64Array, w: Vector2i) -> void:
	var bodies: Array = clip.meta.bodies
	for b in bodies.size():
		if String(bodies[b].kind) != "player":
			continue
		var at := clip._offset_of(b)
		var size := 20 + int(bodies[b].bones) * 8 + (bodies[b].pos_bones as Array).size() * 12
		var frozen: Array[bool] = []
		var held_position: Array[bool] = []
		var held_pose: Array[bool] = []
		var positions: Array[Vector3] = []
		var stamps := PackedFloat64Array()
		var previous := clip.frames[maxi(0, w.x - 1)].slice(at, at + size)
		for i in range(w.x, w.y + 1):
			var now := clip.frames[i].slice(at, at + size)
			frozen.append(i > 0 and now == previous)
			held_position.append(i > 0 and now.slice(0, 12) == previous.slice(0, 12))
			held_pose.append(i > 0 and now.slice(20) == previous.slice(20))
			previous = now
			positions.append(clip.body_position(i, b))
			stamps.append(times[i])
		_count(bodies[b], frozen, held_position, held_pose, positions, stamps)


## Poses the stage at an even `fps` by recorded time, as an export does, and
## reads the puppets back.
func _as_played(stage: ReplayStage, clip: ReplayClip, times: PackedFloat64Array, w: Vector2i, fps: float) -> void:
	var cut := FullMatchCut.new()
	cut.fps = fps
	cut.times = times
	var span := {"from": w.x, "to": w.y, "t_from": times[w.x], "t_to": times[w.y]}
	var total := int(floor((times[w.y] - times[w.x]) * fps)) + 1
	var bodies: Array = clip.meta.bodies
	var rows: Array = []
	for b in bodies.size():
		rows.append({"frozen": [], "position": [], "pose": [], "path": [], "previous": []})
	var stamps := PackedFloat64Array()
	for j in total:
		var source := cut.source_frame(span, j)
		if stage.has_method("apply_frame"):
			stage.call("apply_frame", source)
		else:
			stage.apply(source / clip.fps())
		stamps.append(times[w.x] + float(j) / fps)
		for b in bodies.size():
			var puppet: Dictionary = stage._puppets[b]
			if String(bodies[b].kind) != "player" or puppet.node == null:
				continue
			var skeleton: Skeleton3D = puppet.skeleton
			var at := (puppet.node as Node3D).global_position
			var turns: Array[Quaternion] = []
			for k in skeleton.get_bone_count():
				turns.append(skeleton.get_bone_pose_rotation(k))
			var offsets: Array[Vector3] = []
			for k: Variant in bodies[b].pos_bones:
				offsets.append(skeleton.get_bone_pose_position(int(k)))
			var row: Dictionary = rows[b]
			var still_position := false
			var still_pose := false
			if not (row.previous as Array).is_empty():
				still_position = at.distance_to(row.previous[0]) < SAME_METRES
				still_pose = _same_pose(turns, offsets, row.previous[1], row.previous[2])
			row.frozen.append(still_position and still_pose)
			row.position.append(still_position)
			row.pose.append(still_pose)
			row.path.append(at)
			row.previous = [at, turns, offsets]
	for b in bodies.size():
		if String(bodies[b].kind) == "player":
			_count(bodies[b], rows[b].frozen, rows[b].position, rows[b].pose, rows[b].path, stamps)


static func _same_pose(turns: Array[Quaternion], offsets: Array[Vector3], old_turns: Array[Quaternion],
		old_offsets: Array[Vector3]) -> bool:
	for k in turns.size():
		var a := turns[k]
		var b := old_turns[k] if a.dot(old_turns[k]) >= 0.0 else -old_turns[k]
		if absf(a.x - b.x) > SAME_TURN or absf(a.y - b.y) > SAME_TURN or absf(a.z - b.z) > SAME_TURN \
				or absf(a.w - b.w) > SAME_TURN:
			return false
	for k in offsets.size():
		if offsets[k].distance_to(old_offsets[k]) > SAME_METRES:
			return false
	return true


## Adds one body's running frames to its team's tally.
func _count(body: Dictionary, frozen: Array, held_position: Array, held_pose: Array, positions: Array,
		stamps: PackedFloat64Array) -> void:
	var team := "Home" if int(body.team) == int(Tuning.Team.HOME) else "CPU"
	var group: Dictionary = _groups.get(team, _empty())
	var lo := 0
	var hi := 0
	var run := 0
	for i in stamps.size():
		while stamps[i] - stamps[lo] > SPEED_SPAN:
			lo += 1
		while hi + 1 < stamps.size() and stamps[hi + 1] - stamps[i] <= SPEED_SPAN:
			hi += 1
		var span := stamps[hi] - stamps[lo]
		var moved: Vector3 = (positions[hi] as Vector3) - (positions[lo] as Vector3)
		var speed := Vector2(moved.x, moved.z).length() / span if span > 0.05 else 0.0
		if speed < RUN_SPEED or speed > TOP_SPEED:
			run = 0
			continue
		group.running += 1
		group.position += 1 if held_position[i] else 0
		group.pose += 1 if held_pose[i] else 0
		if frozen[i]:
			group.frozen += 1
			run += 1
			group.longest = maxi(int(group.longest), run)
		else:
			run = 0
	_groups[team] = group


static func _empty() -> Dictionary:
	return {"running": 0, "frozen": 0, "position": 0, "pose": 0, "longest": 0}


func _report(label: String, judged: bool) -> int:
	var failures := 0
	for team: String in ["CPU", "Home"]:
		var group: Dictionary = _groups.get(team, _empty())
		var running := maxf(float(group.running), 1.0)
		var share := float(group.frozen) / running
		var verdict := ""
		if judged:
			verdict = "ok" if share < LIMIT and float(group.pose) / running < LIMIT \
				and int(group.running) > 0 else "FAIL"
			failures += 1 if verdict == "FAIL" else 0
		print("SMOOTH %-22s %-4s: frozen %5.1f%% of %d running frames, longest %d frames (position held %.1f%%, pose held %.1f%%) %s" % [
			label, team, share * 100.0, int(group.running), int(group.longest),
			100.0 * float(group.position) / running, 100.0 * float(group.pose) / running, verdict])
	return failures
