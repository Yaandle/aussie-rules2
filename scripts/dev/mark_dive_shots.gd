extends Node3D

## Dev-only WINDOWED contact sheets of the A mark's dive and take-a-knee secure
## (2026-12-22), to look at the bodies: the real controller path (a human brain
## holding A, a kick past or at him), a still every few frames from the moment the
## action starts, from a camera that follows him. Numbers are mark_dive_check's job.
##
##   godot --path . res://scenes/dev/mark_dive_shots.tscn --fixed-fps 60 -- \
##       --shots=<dir> [--model=8thbuild] [--only=dive|knee] [--cam=side|front|three] [--span=0:60:4]
##
## One PNG per case: <dir>/<case>_<cam>.png, four stills to a row. Windowed only.

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

var model := "8thbuild"
var only := ""
var clip := ""
var shots := ""
var cam_name := "side"
var divisor := 3
var cols := 4
var span := Vector3i(0, 60, 4)
var _camera: Camera3D


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--model="):
			model = arg.substr(8)
		elif arg.begins_with("--only="):
			only = arg.substr(7)
		elif arg.begins_with("--div="):
			divisor = maxi(int(arg.substr(6)), 1)
		elif arg.begins_with("--cols="):
			cols = maxi(int(arg.substr(7)), 1)
		elif arg.begins_with("--clip="):
			clip = arg.substr(7)
		elif arg.begins_with("--shots="):
			shots = arg.substr(8)
		elif arg.begins_with("--cam="):
			cam_name = arg.substr(6)
		elif arg.begins_with("--span="):
			var p := arg.substr(7).split(":")
			if p.size() == 3:
				span = Vector3i(int(p[0]), int(p[1]), maxi(int(p[2]), 1))
	if shots == "":
		push_error("mark_dive_shots: --shots=<dir> is required (windowed only)")
		get_tree().quit(1)
		return
	CharacterProfile.model_id = model
	DirAccess.make_dir_recursive_absolute(shots)
	_dress()
	for i in 3:
		var spare: PlayerController = PlayerScene.instantiate()
		add_child(spare)
		spare.queue_free()
	await get_tree().physics_frame
	InputManager.gameplay_input_enabled = true
	if clip != "":
		await _run_clip(clip)
		get_tree().quit()
		return
	for kind in ["dive", "dive_low", "knee"]:
		if only != "" and kind != only and not kind.begins_with(only):
			continue
		await _run(kind)
	get_tree().quit()


## --clip=NAME: plays Tuning.Action.NAME in place on a still player (for comparing
## a clip against a known-good one), the camera at his right side.
func _run_clip(action_name: String) -> void:
	var p: PlayerController = PlayerScene.instantiate()
	p.team = Tuning.Team.HOME
	add_child(p)
	p.set_brain(PlayerBrain.new())
	p.global_position = Vector3.ZERO
	p.face_toward(Vector3(0.0, 0.0, -1.0))
	for i in 12:
		await get_tree().physics_frame
	var action: int = Tuning.Action[action_name]
	var rig = p._animation._rig
	if rig != null and rig.has_method("imported_animations"):
		print("  imported clips on %s: %s" % [model, rig.imported_animations().keys()])
	p._begin(action)
	var length := int(Tuning.action_duration(action) * 60.0)
	var sheet: Array[Image] = []
	for frame in length + 4:
		await get_tree().physics_frame
		if frame % span.z == 0:
			await _grab(p, sheet)
	_save_sheet(sheet, "clip_" + action_name.to_lower())
	p.queue_free()


func _dress() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 1.0, 400.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(400.0, 400.0)
	ground.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.22, 0.42, 0.2)
	ground.material_override = mat
	add_child(ground)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, -35.0, 0.0)
	sun.shadow_enabled = true
	add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.62, 0.74, 0.88)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.75, 0.78, 0.85)
	env.environment.ambient_light_energy = 0.6
	add_child(env)
	_camera = Camera3D.new()
	_camera.fov = 40.0
	add_child(_camera)
	_camera.current = true


func _kick_past(at: Vector3, side: float, height: float, speed := 15.0) -> Ball:
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	var lead := 9.0
	var t := lead / speed
	var start_y := height + 0.3
	var vy := (height - start_y + 0.5 * Tuning.GRAVITY * t * t) / t
	ball.global_position = Vector3(at.x - lead, start_y, at.z + side)
	var dir := Vector3(speed, vy, 0.0)
	ball.launch(dir.normalized(), dir.length(), Vector3.ZERO, null, true)
	ball._flight_origin = Vector3(at.x - 20.0, 0.0, at.z + side)
	return ball


func _run(kind: String) -> void:
	var p: PlayerController = PlayerScene.instantiate()
	p.team = Tuning.Team.HOME
	add_child(p)
	p.set_brain(HumanBrain.new())
	p.global_position = Vector3.ZERO
	p.face_toward(Vector3.RIGHT)
	p._heading = Vector3.RIGHT
	if kind == "knee":
		p.knee_roll_override = 0.0
	for i in 12:
		await get_tree().physics_frame
	Input.action_press(&"mark_safe", 1.0)
	var ball: Ball
	match kind:
		"dive":
			ball = _kick_past(p.global_position, 2.4, 1.0)
		"dive_low":
			ball = _kick_past(p.global_position, -2.6, 0.5)
		_:
			ball = _kick_past(p.global_position, 0.1, 1.3)
	var started := -1
	var sheet: Array[Image] = []
	for frame in 200:
		await get_tree().physics_frame
		if started < 0 and p._action in [Tuning.Action.MARK_SAFE_DIVE, Tuning.Action.MARK_SAFE_KNEE]:
			started = frame
		if started < 0:
			continue
		var rel := frame - started
		if rel >= span.x and rel <= span.y and (rel - span.x) % span.z == 0:
			await _grab(p, sheet)
		if rel > span.y:
			break
	Input.action_release(&"mark_safe")
	if started < 0:
		print("  %s: no dive/knee started (action %s)" % [kind, p._action])
	if not sheet.is_empty():
		_save_sheet(sheet, kind)
	p.queue_free()
	ball.queue_free()
	for i in 4:
		await get_tree().physics_frame


func _grab(p: PlayerController, sheet: Array[Image]) -> void:
	var mid := p.global_position
	var offset := Vector3(4.6, 1.1, 0.0)
	match cam_name:
		"front":
			offset = Vector3(3.2, 1.3, -3.4)
		"three":
			offset = Vector3(3.4, 1.6, 3.0)
	if p._mark_dive_dir.z < 0.0 and cam_name == "side":
		offset.x = -4.6
	_camera.global_position = mid + offset
	_camera.look_at(mid + Vector3(0.0, 0.7, 0.0), Vector3.UP)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null:
		return
	img.resize(img.get_width() / divisor, img.get_height() / divisor)
	sheet.append(img)


func _save_sheet(sheet: Array[Image], label: String) -> void:
	var w := sheet[0].get_width()
	var h := sheet[0].get_height()
	var rows := int(ceil(float(sheet.size()) / float(cols)))
	var out := Image.create(w * cols, h * rows, false, Image.FORMAT_RGB8)
	for i in sheet.size():
		out.blit_rect(sheet[i], Rect2i(0, 0, w, h), Vector2i((i % cols) * w, (i / cols) * h))
	var path := "%s/%s_%s.png" % [shots, label, cam_name]
	out.save_png(path)
	print("  sheet -> %s" % path)
