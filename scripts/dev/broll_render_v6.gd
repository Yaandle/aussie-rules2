extends Node

## UNTRACKED v4 COPY of broll_render.gd (video-editor ar2-intro broll_v4): adds shot keys trail_from/trail_to = a thin
## line drawn along the REAL recorded ball positions of those frames (shown from trail_from on).
## Dev tool: renders the B-roll / gameplay footage pack (2026-12-08): short
## clips of real recorded play, shot like a broadcast operator would, with no
## HUD, for the video-editor repo's daily series and covers.
##
##   Godot_console.exe --path . res://scenes/dev/broll_render.tscn -- \
##       [--shots=data/broll/shots.json] [--out=highlights/broll/2026-12-08] \
##       [--size=3840x2160] [--only=id,id] [--stills] [--crf=14] [--preset=medium]
##   (windowed: it needs a GPU; --headless has no renderer.)
##   scripts/dev/broll_render.ps1 wraps it.
##
## Footage is never made up: every shot names a `.replay` (a moment's own, or a
## match's full `match.replay`), a frame range, and what the lens follows. The
## poses come out of ReplayStage exactly as the highlights exporter draws
## them, at the recorded 30 fps with no frame interpolation. Only the CAMERA
## is new: ReplayStage's presets are the highlight cameras and are left alone;
## the rigs here (RIGS below) are dev-only, driven by the shot's numbers.
##
## A shot (data/broll/shots.json, array):
##   id, situation, description   names and the editor's one-liner
##   match   folder under highlights/;  replay  file in it;  from / to  frames
##   field   "oval1" (bush oval) or "classic" (park); default oval1
##   subject  what the lens follows: "ball", "Away #14", or an array of those
##            (the centroid); or {"switch": [[frame, subject], ...]}
##   rig     side | wing | posts | overhead | chase | path   (see _rig_*)
##   fov     vertical lens angle, a number or [from, to] (eased over the shot)
##   frac    player height as a fraction of frame height; sets the distance.
##           [from, to] pushes in or out. Ignored by `path`.
##   ... plus per-rig numbers: side (+-1), height, back, end, tau, push, dof.
##
## Output per run: <out>/NN_<situation>_<camera>.mp4, broll.json, stills.
## The contact sheet is built by broll_contact.py from the saved thumbnails.

const SUBJECT_HEIGHT := 1.9
const WARM_FRAMES := 45
## Fence ellipse margin: keeps the lens inside the ground for the wing rigs.
const FENCE_MARGIN := 2.0

var _args := {}
var _size := Vector2i(3840, 2160)
var _stage: ReplayStage
var _view: SubViewport
var _camera: Camera3D
var _field_style := ""
var _clip: ReplayClip
var _clip_path := ""
var _out := ""
var _crf := 14
var _preset := "medium"
var _stills := false
var _report: Array = []


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if _args.has("size"):
		var wh := String(_args.size).split("x")
		_size = Vector2i(int(wh[0]), int(wh[1]))
	_crf = int(_args.get("crf", "14"))
	_preset = String(_args.get("preset", "medium"))
	_stills = _args.has("stills")
	_out = ProjectSettings.globalize_path(String(_args.get("out", "res://highlights/broll/%s" % Time.get_date_string_from_system())))
	DirAccess.make_dir_recursive_absolute(_out)
	DirAccess.make_dir_recursive_absolute(_out.path_join("_thumbs"))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var shots_path := ProjectSettings.globalize_path(String(_args.get("shots", "res://data/broll/shots.json")))
	var shots: Variant = JSON.parse_string(FileAccess.get_file_as_string(shots_path))
	if not (shots is Array):
		push_error("BROLL: no shots in '%s'" % shots_path)
		get_tree().quit(2)
		return
	var only := String(_args.get("only", "")).split(",", false)
	var number := 0
	for shot: Dictionary in shots:
		number += 1
		if not only.is_empty() and not only.has(String(shot.id)):
			continue
		await _render_shot(shot, number)
	# Merge with a previous broll.json so --only re-renders keep the rest.
	var json_path := _out.path_join("broll.json")
	var merged := {}
	var old: Variant = JSON.parse_string(FileAccess.get_file_as_string(json_path)) if FileAccess.file_exists(json_path) else null
	if old is Dictionary:
		for c: Dictionary in old.get("clips", []):
			merged[String(c.id)] = c
	for r: Dictionary in _report:
		merged[String(r.id)] = r
	var clips: Array = []
	for shot: Dictionary in shots:
		if merged.has(String(shot.id)):
			clips.append(merged[String(shot.id)])
	var f := FileAccess.open(json_path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"format": "aussie-rules-2-broll", "version": 1, "resolution": "%dx%d" % [_size.x, _size.y],
		"fps": 30, "clips": clips}, "  "))
	f.close()
	print("BROLL done: %d clips this run -> %s" % [_report.size(), _out])
	get_tree().quit()


func _build_stage(style: String) -> void:
	if _stage != null:
		_stage.queue_free()
		_stage = null
		_clip = null
		_clip_path = ""
		await get_tree().process_frame
	# Field reads Settings in its _ready; never saved (Settings only writes on save).
	Settings.field_style = Settings.FieldStyle.CLASSIC if style == "classic" else Settings.FieldStyle.OVAL_1
	_field_style = style
	_stage = ReplayStage.new()
	add_child(_stage)
	_view = SubViewport.new()
	_view.size = _size
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_view.msaa_3d = Viewport.MSAA_4X
	_view.positional_shadow_atlas_size = 4096
	_camera = Camera3D.new()
	_camera.current = true
	_camera.near = 0.3
	_camera.far = 800.0
	_view.add_child(_camera)
	_stage.add_child(_view)
	await get_tree().process_frame
	await get_tree().process_frame


func _render_shot(shot: Dictionary, number: int) -> void:
	var style := String(shot.get("field", "oval1"))
	if _stage == null or style != _field_style:
		await _build_stage(style)
	var path := ProjectSettings.globalize_path("res://highlights/%s/%s" % [shot.match, shot.replay])
	if path != _clip_path:
		_clip = ReplayClip.load_file(path)
		_clip_path = path
		if _clip == null:
			push_error("BROLL: can't read %s" % path)
			return
		_stage.load_clip(_clip)
	var fps := int(_clip.fps())
	var from := int(shot.get("from", 0))
	var to := mini(int(shot.get("to", _clip.frame_count() - 1)), _clip.frame_count() - 1)
	var rig := _Rig.new(self, shot, _clip, _stage, from, to)
	var name := "%02d_%s_%s" % [number, shot.situation, rig.camera_name()]
	var sink: Dictionary = {}
	if not _stills:
		sink = _open_sink(_out.path_join(name + ".mp4"), int(shot.get("out_fps", fps)))
		if sink.is_empty():
			push_error("BROLL: no ffmpeg")
			return
	if shot.has("out_fps"):
		await _render_fixed(shot, number, sink, fps, from)
		return
	# Warm-up: run the rig over the frames before `from` so its smoothing has
	# settled; the clip starts on a lens that's already moving like an operator's.
	var trail: Node3D = _make_trail(shot)
	var warm_from := maxi(0, from - WARM_FRAMES)
	var t0 := Time.get_ticks_msec()
	var stills_at := {int(lerpf(from, to, 0.2)): "a", int(lerpf(from, to, 0.55)): "b", int(lerpf(from, to, 0.9)): "c"}
	for f in range(warm_from, to + 1):
		_stage.apply(float(f) / float(fps))
		if trail != null:
			for seg: MeshInstance3D in trail.get_children():
				seg.visible = f >= int(shot.trail_from)
		rig.update(_camera, f, f >= from)
		if f < from:
			continue
		await RenderingServer.frame_post_draw
		var image := _view.get_texture().get_image()
		if _stills:
			if stills_at.has(f):
				image.convert(Image.FORMAT_RGB8)
				image.save_jpg(_out.path_join("_thumbs/%s_%s.jpg" % [name, stills_at[f]]), 0.88)
			continue
		if f == int(lerpf(from, to, 0.5)):
			var thumb := image.duplicate() as Image
			thumb.convert(Image.FORMAT_RGB8)
			thumb.resize(960, 540, Image.INTERPOLATE_LANCZOS)
			thumb.save_jpg(_out.path_join("_thumbs/%s.jpg" % name), 0.9)
		if image.get_format() != Image.FORMAT_RGB8:
			image.convert(Image.FORMAT_RGB8)
		(sink.pipe.stdio as FileAccess).store_buffer(image.get_data())
	if trail != null:
		trail.queue_free()
	if not _stills:
		await _close_sink(sink)
	var secs := float(Time.get_ticks_msec() - t0) / 1000.0
	var frames := to - from + 1
	print("BROLL %s  %d frames in %.1fs (%.2f s/frame)  subj %d%%  flagged %d  pull %d  crowded %d" % [name, frames, secs,
		secs / maxf(1.0, frames), roundi(rig.median_fraction() * 100.0), rig.flagged, rig.pulled, rig.crowded])
	if _stills:
		return
	_report.append({"id": shot.id, "file": name + ".mp4", "duration_s": snappedf(float(frames) / float(fps), 0.01),
		"resolution": "%dx%d" % [_size.x, _size.y], "fps": fps, "source_match": String(shot.match),
		"replay": String(shot.replay), "frame_from": from, "frame_to": to, "field": style,
		"camera": rig.describe(), "subject_frame_fraction": snappedf(rig.median_fraction(), 0.01),
		"players": rig.players_in_shot((from + to) / 2), "situation": String(shot.situation),
		"description": String(shot.get("description", "")), "frames_flagged": rig.flagged, "frames_crowded": rig.crowded})


## v6: strictly overhead, FIXED camera, rendered at out_fps (stage interpolates the 30 fps replay), `secs` long.
func _render_fixed(shot: Dictionary, number: int, sink: Dictionary, fps: int, from: int) -> void:
	var out_fps := int(shot.out_fps)
	var count := int(round(float(shot.secs) * out_fps))
	var width_m := float(shot.width_m)
	var fov := float(shot.get("fov", 40.0))
	var aspect := float(_size.x) / float(_size.y)
	var half_h := width_m * 0.5 / aspect
	var h := half_h / tan(deg_to_rad(fov) * 0.5)
	if shot.has("diag"):
		var bodies := _clip.meta.bodies as Array
		var f1 := from + int(float(shot.secs) * float(fps))
		var inbox0 := 0
		var inbox1 := 0
		var moved := 0.0
		var maxspd := 0.0
		var jumps := 0
		var moving_inview := 0
		for i in bodies.size():
			if String(bodies[i].kind) != "player":
				continue
			var a := _clip.body_position(from, i)
			var b := _clip.body_position(f1, i)
			if absf(a.x) < width_m * 0.5 and absf(a.z) < half_h:
				inbox0 += 1
			if absf(b.x) < width_m * 0.5 and absf(b.z) < half_h:
				inbox1 += 1
			var path := 0.0
			var lastk := from
			var lastp := a
			for ff in range(from + 1, f1 + 1):
				var q := _clip.body_position(ff, i)
				if q.distance_to(lastp) > 0.0001:
					var spd := q.distance_to(lastp) / float(ff - lastk)
					path += q.distance_to(lastp)
					maxspd = maxf(maxspd, spd)
					if spd > 0.5:
						jumps += 1
					lastk = ff
					lastp = q
			moved += path
			if path > 3.0 and absf(a.x) < width_m * 0.5 and absf(a.z) < half_h:
				moving_inview += 1
		print("DIAG %s inview %d/%d moving_inview %d path %.0f maxspd %.2f m/frame jumps %d" % [shot.id, inbox0, inbox1, moving_inview, moved, maxspd, jumps])
	_camera.fov = fov
	_camera.global_position = Vector3(0.0, h, 0.0)
	_camera.look_at(Vector3(0.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0))
	print("FIXED cam pos ", _camera.global_position, " height ", h, " width_m ", width_m, " frames ", count)
	var t_start := float(from) / float(fps)
	for n in count:
		_stage.apply(t_start + float(n) / float(out_fps))
		if bool(shot.get("smooth", true)):
			_smooth_bodies(float(from) + float(n) * float(fps) / float(out_fps))
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := _view.get_texture().get_image()
		if _stills:
			if n % int(shot.get("still_every", 90)) == 0:
				image.convert(Image.FORMAT_RGB8)
				image.save_jpg(_out.path_join("_thumbs/%s_%03d.jpg" % [shot.id, n]), 0.9)
			continue
		if image.get_format() != Image.FORMAT_RGB8:
			image.convert(Image.FORMAT_RGB8)
		(sink.pipe.stdio as FileAccess).store_buffer(image.get_data())
	if not _stills:
		await _close_sink(sink)
	_report.append({"id": shot.id, "file": "fixed", "frames": count})


## The match recorder stores far-from-the-ball bodies at a low update rate (held, then a jump). Re-pose every body by
## interpolating between its own UPDATE frames (root and bones separately) so motion is smooth at 60 fps.
var _dc := {}
var _upd := {}

func _dec(ff: int) -> Dictionary:
	ff = clampi(ff, 0, _clip.frame_count() - 1)
	if not _dc.has(ff):
		if _dc.size() > 700:
			_dc.clear()
			_upd.clear()
		_dc[ff] = _clip.decode(ff)
	return _dc[ff]


func _updated(ff: int, i: int, bones: bool) -> bool:
	if ff <= 0:
		return true
	var key := (ff * 64 + i) * 2 + (1 if bones else 0)
	if _upd.has(key):
		return _upd[key]
	var a: Dictionary = _dec(ff).bodies[i]
	var b: Dictionary = _dec(ff - 1).bodies[i]
	var r: bool
	if bones:
		r = a.bones != b.bones or a.bone_pos != b.bone_pos
	else:
		r = a.pos != b.pos or a.rot != b.rot
	_upd[key] = r
	return r


## [k1, k2, w] for body i at fractional frame f.
func _span(f: float, i: int, bones: bool) -> Array:
	var ia := int(floor(f))
	var k1 := ia
	while k1 > 0 and not _updated(k1, i, bones) and ia - k1 < 90:
		k1 -= 1
	var k2 := -1
	for k in range(ia + 1, ia + 91):
		if k >= _clip.frame_count():
			break
		if _updated(k, i, bones):
			k2 = k
			break
	if k2 < 0:
		return [k1, k1, 0.0]
	return [k1, k2, clampf((f - float(k1)) / float(k2 - k1), 0.0, 1.0)]


func _smooth_bodies(f: float) -> void:
	var puppets: Array = _stage._puppets
	for i in puppets.size():
		var puppet: Dictionary = puppets[i]
		var node: Node3D = puppet.node
		var skeleton: Skeleton3D = puppet.skeleton
		if node == null or skeleton == null:
			continue
		var sp := _span(f, i, false)
		var ba: Dictionary = _dec(sp[0]).bodies[i]
		var bb: Dictionary = _dec(sp[1]).bodies[i]
		var w: float = sp[2]
		# A recorded teleport (kick-off reset) isn't glided across: hold the old pose.
		if (ba.pos as Vector3).distance_to(bb.pos) > 0.6 * float(maxi(1, int(sp[1]) - int(sp[0]))) + 1.0:
			w = 0.0
		node.global_transform = Transform3D(Basis((ba.rot as Quaternion).slerp(bb.rot, w)).scaled(Vector3.ONE * float(puppet.scale)),
			(ba.pos as Vector3).lerp(bb.pos, w))
		var sb := _span(f, i, true)
		var ca: Dictionary = _dec(sb[0]).bodies[i]
		var cb: Dictionary = _dec(sb[1]).bodies[i]
		var wb: float = sb[2]
		var bones_a: Array[Quaternion] = ca.bones
		var bones_b: Array[Quaternion] = cb.bones
		for k in mini(bones_a.size(), skeleton.get_bone_count()):
			skeleton.set_bone_pose_rotation(k, bones_a[k].slerp(bones_b[k], wb))
		var pos_bones: Array = _clip.meta.bodies[i].pos_bones
		var pos_a: Array[Vector3] = ca.bone_pos
		var pos_b: Array[Vector3] = cb.bone_pos
		for k in pos_bones.size():
			if int(pos_bones[k]) < skeleton.get_bone_count():
				skeleton.set_bone_pose_position(int(pos_bones[k]), pos_a[k].lerp(pos_b[k], wb))


func _make_trail(shot: Dictionary) -> Node3D:
	if not shot.has("trail_from"):
		return null
	var root := Node3D.new()
	_stage.add_child(root)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.62, 0.98, 0.5)
	var r := float(shot.get("trail_radius", 0.05))
	var pts: Array[Vector3] = []
	for f in range(int(shot.trail_from), int(shot.trail_to) + 1):
		pts.append(_clip.ball_position(f))
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var d := b - a
		if d.length() < 0.01:
			continue
		var m := CylinderMesh.new()
		m.top_radius = r
		m.bottom_radius = r
		m.height = d.length() * 1.04
		m.radial_segments = 6
		var mi := MeshInstance3D.new()
		mi.mesh = m
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		root.add_child(mi)
		var y := d.normalized()
		var x := y.cross(Vector3.FORWARD if absf(y.dot(Vector3.FORWARD)) < 0.95 else Vector3.RIGHT).normalized()
		var z := x.cross(y)
		mi.global_transform = Transform3D(Basis(x, y, z), (a + b) * 0.5)
	return root


func _open_sink(path: String, fps: int) -> Dictionary:
	var ffmpeg := HighlightPaths.ffmpeg()
	if ffmpeg == "":
		return {}
	var pipe := OS.execute_with_pipe(ffmpeg, ["-y", "-loglevel", "error", "-nostats",
		"-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "%dx%d" % [_size.x, _size.y], "-r", str(fps), "-i", "pipe:0",
		"-vf", "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p",
		"-c:v", "libx264", "-preset", _preset, "-crf", str(_crf), "-profile:v", "high", "-g", "30",
		"-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709",
		"-movflags", "+faststart", path])
	return {} if pipe.is_empty() else {"pipe": pipe}


func _close_sink(sink: Dictionary) -> void:
	(sink.pipe.stdio as FileAccess).close()
	var pid := int(sink.pipe.pid)
	while OS.is_process_running(pid):
		await get_tree().create_timer(0.2).timeout


## One shot's camera. Holds the smoothing state and the per-frame numbers.
class _Rig:
	var shot: Dictionary
	var clip: ReplayClip
	var stage: ReplayStage
	var from: int
	var to: int
	var rig: String
	var occ: CameraOccluders
	var subjects: Array = []        ## [[from_frame, [body index or -1 for ball, ...]], ...]
	var target := Vector3.INF       ## the smoothed point the lens looks at
	var rail := Vector3.INF         ## the smoothed point the lens position follows
	var heading := Vector3.RIGHT
	var prev_main := Vector3.INF
	var pull := 0.0
	var flagged := 0
	var pulled := 0
	var crowded := 0     ## frames with a bystander within 4 m of a low lens
	var fractions: Array[float] = []
	var _end := 0.0
	var _owner: Node

	func _init(owner: Node, s: Dictionary, c: ReplayClip, st: ReplayStage, f: int, t: int) -> void:
		_owner = owner
		shot = s
		clip = c
		stage = st
		from = f
		to = t
		rig = String(s.get("rig", "side"))
		occ = st.occluders()
		var subj: Variant = s.get("subject", "ball")
		if subj is Dictionary:
			for pair: Array in subj.switch:
				subjects.append([int(pair[0]), _resolve(pair[1])])
		else:
			subjects.append([0, _resolve(subj)])
		# The end a posts camera sits behind: the end the ball is kicked toward.
		var e: Variant = s.get("end", "auto")
		if e is String:
			var ball_x := clip.ball_position(int(s.get("end_frame", t))).x
			_end = 1.0 if ball_x >= 0.0 else -1.0
		else:
			_end = float(e)

	func camera_name() -> String:
		return String(shot.get("camera_name", rig))

	func describe() -> Dictionary:
		var d := {"rig": rig}
		for k: String in ["fov", "frac", "side", "height", "back", "end", "tau", "dof", "push", "dolly", "subject"]:
			if shot.has(k):
				d[k] = shot[k]
		return d

	## "ball" -> -1; "Away #14" -> that body's index.
	func _resolve(who: Variant) -> Array:
		var out: Array = []
		var list: Array = who if who is Array else [who]
		for w: String in list:
			if w == "ball":
				out.append(-1)
				continue
			if w.begins_with("@"):
				# A fixed point on the ground ("@x,y,z"), e.g. the goal square.
				var xyz := w.substr(1).split(",")
				out.append(Vector3(float(xyz[0]), float(xyz[1]), float(xyz[2])))
				continue
			var away := w.begins_with("Away")
			var number := int(w.get_slice("#", 1))
			var found := -1
			for i in (clip.meta.bodies as Array).size():
				var b: Dictionary = clip.meta.bodies[i]
				if String(b.kind) == "player" and int(b.get("number", -1)) == number and bool(b.get("away_kit", false)) == away:
					found = i
					break
			if found < 0:
				push_error("BROLL: no body '%s' in this replay" % w)
			out.append(found)
		return out

	func _current_subjects(f: int) -> Array:
		var cur: Array = subjects[0][1]
		for s: Array in subjects:
			if f >= int(s[0]):
				cur = s[1]
		return cur

	func _point(index: Variant, f: int) -> Vector3:
		if index is Vector3:
			return index
		if index < 0:
			return clip.ball_position(f)
		return clip.body_position(f, index) + Vector3.UP * 1.05

	## A shot number that may be [from, to]: eased across the shot.
	func _num(key: String, default: float, p: float) -> float:
		var v: Variant = shot.get(key, default)
		if v is Array:
			var s := smoothstep(0.0, 1.0, p)
			return lerpf(float(v[0]), float(v[1]), s)
		return float(v)

	func players_in_shot(f: int) -> Array:
		var centre := _raw_target(f)
		var out: Array = []
		for i in (clip.meta.bodies as Array).size():
			var b: Dictionary = clip.meta.bodies[i]
			if String(b.kind) != "player":
				continue
			if clip.body_position(f, i).distance_to(centre) < 14.0:
				out.append({"team": "Away" if bool(b.get("away_kit", false)) else "Home", "number": int(b.get("number", 0))})
		return out

	func _raw_target(f: int) -> Vector3:
		var sum := Vector3.ZERO
		var cur := _current_subjects(f)
		for idx: Variant in cur:
			sum += _point(idx, f)
		return sum / float(maxi(1, cur.size()))

	func median_fraction() -> float:
		if fractions.is_empty():
			return 0.0
		var s := fractions.duplicate()
		s.sort()
		return s[s.size() / 2]

	func update(camera: Camera3D, f: int, record: bool) -> void:
		var dt := 1.0 / clip.fps()
		var p := clampf(float(f - from) / maxf(1.0, float(to - from)), 0.0, 1.0)
		var raw := _raw_target(f)
		var tau := float(shot.get("tau", 0.35))
		var rail_tau := float(shot.get("rail_tau", 0.9))
		if target == Vector3.INF:
			target = raw
			rail = raw
		else:
			target = target.lerp(raw, 1.0 - exp(-dt / tau))
			rail = rail.lerp(raw, 1.0 - exp(-dt / rail_tau))
		# Heading of the first body in the shot (for the chase rig), smoothed.
		var main := _point(_current_subjects(f)[0], f)
		if prev_main != Vector3.INF:
			var v := (main - prev_main) / dt
			v.y = 0.0
			if v.length() > 1.5:
				heading = heading.lerp(v.normalized(), 1.0 - exp(-dt / 0.5)).normalized()
		prev_main = main
		var fov := _num("fov", 30.0, p)
		var frac := _num("frac", 0.2, p)
		var dist := maxf(4.0, SUBJECT_HEIGHT / (2.0 * frac * tan(deg_to_rad(fov) * 0.5)))
		var dolly := _num("dolly", 0.0, p)
		var pos := Vector3.ZERO
		var look := target
		match rig:
			"side", "wing":
				var side := float(shot.get("side", 1.0))
				var h := _num("height", 2.2 if rig == "side" else 12.0, p)
				# The lens runs on a rail along the touchline: it follows the
				# play slowly in x and z, and pans (look) quicker than it moves.
				pos = Vector3(rail.x + dolly, h, rail.z + side * dist)
				pos = ReplayStage._inside_fence(pos, FENCE_MARGIN)
			"posts":
				var back := float(shot.get("back", 8.0))
				var h := _num("height", 4.5, p)
				pos = Vector3(_end * (Tuning.FIELD_HALF_LENGTH + back), h, rail.z * 0.35)
				# Distance to the subject varies with the play: fov alone frames.
			"overhead":
				var h := _num("height", 40.0, p)
				pos = Vector3(rail.x + float(shot.get("off_x", 0.0)), h, rail.z + float(shot.get("off_z", 7.0)))
			"chase":
				var h := _num("height", 3.0, p)
				pos = target - heading * dist + Vector3.UP * h + Vector3.UP * 0.0
				pos.y = h
			"path":
				var a: Array = shot.pos0
				var b: Array = shot.get("pos1", a)
				var s := smoothstep(0.0, 1.0, p)
				var mx := _end if bool(shot.get("mirror", false)) else 1.0
				pos = Vector3(a[0] * mx, a[1], a[2]).lerp(Vector3(b[0] * mx, b[1], b[2]), s)
				var la: Array = shot.look0
				var lb: Array = shot.get("look1", la)
				look = Vector3(la[0] * mx, la[1], la[2]).lerp(Vector3(lb[0] * mx, lb[1], lb[2]), s)
				if shot.get("track", false):
					look = target
		if rig == "posts":
			# Look a little below a high ball so the ground and the posts stay
			# in frame rather than a frame of sky.
			look.y = minf(look.y, 2.0 + 0.3 * look.y)
		# Clearance: pull the lens toward what it films until it's out of
		# scenery and has a view, with a quick attack and a slow release so a
		# prop doesn't jerk the shot.
		var wanted := 0.0
		if rig != "path":
			for k in 9:
				var q := pos.lerp(look, wanted)
				var c := occ.check(q, look)
				if not c.inside and not c.blocked:
					break
				wanted += 0.07
		pull = wanted if wanted > pull else lerpf(pull, wanted, 1.0 - exp(-dt / 1.5))
		if pull > 0.01:
			pos = pos.lerp(look, pull)
			if record:
				pulled += 1
		if record:
			var mine: Array = _current_subjects(f)
			for i in (clip.meta.bodies as Array).size():
				if String(clip.meta.bodies[i].kind) != "player" or mine.has(i):
					continue
				var bp := clip.body_position(f, i)
				if Vector2(bp.x - pos.x, bp.z - pos.z).length() < 4.0 and pos.y < 4.0:
					crowded += 1
					break
			var c2 := occ.check(pos, look)
			if c2.inside or c2.blocked:
				flagged += 1
		pos.y = maxf(pos.y, 0.9)
		camera.fov = fov
		camera.global_position = pos
		var up := Vector3.UP
		if absf((look - pos).normalized().dot(Vector3.UP)) > 0.97:
			up = Vector3.RIGHT
		camera.look_at(look, up)
		if bool(shot.get("dof", false)) and record:
			var attrs := camera.attributes as CameraAttributesPractical
			if attrs == null:
				attrs = CameraAttributesPractical.new()
				attrs.dof_blur_far_enabled = true
				attrs.dof_blur_far_transition = 30.0
				attrs.dof_blur_amount = 0.1
				camera.attributes = attrs
			attrs.dof_blur_far_distance = pos.distance_to(look) + 6.0
		if record:
			var fr := _player_fraction(camera, f)
			if fr > 0.0:
				fractions.append(fr)

	## The main subject's on-screen height as a fraction of the frame.
	func _player_fraction(camera: Camera3D, f: int) -> float:
		var idx: Variant = _current_subjects(f)[0]
		if idx is Vector3 or idx < 0:
			return 0.0
		var base := clip.body_position(f, idx)
		var top := base + Vector3.UP * SUBJECT_HEIGHT
		if camera.is_position_behind(base) or camera.is_position_behind(top):
			return 0.0
		var a := camera.unproject_position(base)
		var b := camera.unproject_position(top)
		return a.distance_to(b) / float(camera.get_viewport().size.y)
