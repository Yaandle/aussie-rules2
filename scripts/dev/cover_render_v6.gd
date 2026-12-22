extends Node

## UNTRACKED dev helper (video-editor ar2-intro-v2 cover): --mode=find finds frames where a group of players runs
## the same way near the ball carrier; --mode=render poses one replay frame and saves a PNG from a custom camera.
## Args: --match= --replay= --mode= --from= --to= --shots=<json for render> --out=<dir> --size=3840x2160 --model=8thbuild

var _args := {}
var _stage: ReplayStage
var _clip: ReplayClip
var _view: SubViewport
var _camera: Camera3D


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	Settings.field_style = Settings.FieldStyle.OVAL_1
	var path := ProjectSettings.globalize_path("res://highlights/%s/%s" % [_args.match, _args.get("replay", "match.replay")])
	_clip = ReplayClip.load_file(path)
	var models := {}
	for b: Dictionary in _clip.meta.bodies:
		if String(b.kind) == "player":
			models[String(b.get("model", "?"))] = true
	print("MODELS ", models.keys(), " frames ", _clip.frame_count())
	if String(_args.get("mode", "find")) == "find":
		_find()
		get_tree().quit()
		return
	if _args.has("model"):
		for b: Dictionary in _clip.meta.bodies:
			if String(b.kind) == "player":
				b["model"] = String(_args.model)
				if _args.has("kits"):
					var away := bool(b.get("away_kit", false))
					var jersey := Color(0.78, 0.09, 0.12) if away else Color(0.1, 0.24, 0.66)
					b["kit"] = {"jersey": jersey.to_html(), "shorts": (Color(0.08, 0.08, 0.1)).to_html(),
						"socks": jersey.to_html(), "boot": Color(0.05, 0.05, 0.06).to_html(),
						"skin": (b.get("kit", {}) as Dictionary).get("skin", Color(0.75, 0.55, 0.4).to_html())}
	await _render()
	get_tree().quit()


func _vel(f: int, i: int) -> Vector3:
	return (_clip.body_position(f + 3, i) - _clip.body_position(f - 3, i)) / 0.2


func _find() -> void:
	var bodies := _clip.meta.bodies as Array
	var players: Array = []
	for i in bodies.size():
		if String(bodies[i].kind) == "player":
			players.append(i)
	var results: Array = []
	for f in range(int(_args.get("from", 100)), int(_args.get("to", 18000)), 6):
		var ball := _clip.ball_position(f)
		for c in players:
			var pc := _clip.body_position(f, c)
			if pc.distance_to(Vector3(ball.x, pc.y, ball.z)) > 3.0 or ball.y > 2.5:
				continue
			var vc := _vel(f, c)
			vc.y = 0
			if vc.length() < 4.0:
				continue
			var dir := vc.normalized()
			var n := 0
			var home := 0
			var away := 0
			for o in players:
				var po := _clip.body_position(f, o)
				var rel := po - pc
				if Vector2(rel.x, rel.z).length() > 11.0:
					continue
				var vo := _vel(f, o)
				vo.y = 0
				if vo.length() > 4.0 and vo.normalized().dot(dir) > 0.85:
					n += 1
					if bool(bodies[o].get("away_kit", false)):
						away += 1
					else:
						home += 1
			if n >= int(_args.get("minn", "4")) and home > 0 and away > 0:
				results.append([n, f, c, pc, dir, home, away])
	results.sort_custom(func(a, b): return a[0] > b[0])
	for k in mini(25, results.size()):
		var r: Array = results[k]
		print("CAND n=%d f=%d carrier=%d pos=(%.1f,%.1f,%.1f) dir=(%.2f,%.2f) home=%d away=%d" % [r[0], r[1], r[2], r[3].x, r[3].y, r[3].z, r[4].x, r[4].z, r[5], r[6]])


func _render() -> void:
	var size := Vector2i(3840, 2160)
	if _args.has("size"):
		var wh := String(_args.size).split("x")
		size = Vector2i(int(wh[0]), int(wh[1]))
	_stage = ReplayStage.new()
	add_child(_stage)
	_view = SubViewport.new()
	_view.size = size
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_view.msaa_3d = Viewport.MSAA_4X
	_view.positional_shadow_atlas_size = 4096
	_camera = Camera3D.new()
	_camera.current = true
	_camera.near = 0.2
	_camera.far = 800.0
	_view.add_child(_camera)
	_stage.add_child(_view)
	await get_tree().process_frame
	_stage.load_clip(_clip)
	await get_tree().process_frame
	await get_tree().process_frame
	var out := String(_args.out)
	DirAccess.make_dir_recursive_absolute(out)
	var shots: Array = JSON.parse_string(FileAccess.get_file_as_string(String(_args.shots)))
	for s: Dictionary in shots:
		_stage.apply(float(s.frame) / _clip.fps())
		var pos := Vector3(s.pos[0], s.pos[1], s.pos[2])
		var look := Vector3(s.look[0], s.look[1], s.look[2])
		_camera.fov = float(s.fov)
		_camera.global_position = pos
		_camera.look_at(look, Vector3.UP)
		for i in 4:
			await RenderingServer.frame_post_draw
		var img := _view.get_texture().get_image()
		img.convert(Image.FORMAT_RGB8)
		img.save_png(out.path_join(String(s.name) + ".png"))
		print("SAVED ", s.name)
