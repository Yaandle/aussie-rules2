extends Node3D

## Dev-only probe of a loose ball being gathered off the turf (the Build 9
## brief's "ball-to-hand alignment", 2026-12-22): a runner on a set pace
## carries on over a ball lying on the ground (PlayerController._try_gather,
## the walk-over gather) and the probe prints how far the ball moved, in the
## body's own frame, on the frame it was taken (`snap`), how far it moved
## the frame after, and where it sat relative to the hands before it was
## taken. With --shots=<dir> (windowed) it also saves a contact sheet of the
## frames round the take.
##
##   godot --headless --path . res://scenes/dev/gather_shots.tscn --fixed-fps 60
##   godot --path . res://scenes/dev/gather_shots.tscn --fixed-fps 60 -- --shots=<dir> [--cam=side|three|front]
##       [--model=9thbuild] [--span=-12:24:3] [--fov=30]
##
## Cases: a ball at rest straight ahead, 0.5 m to the side, and rolling across.

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

## name, runner gait, ball offset from the runner's start along its run (m),
## ball sideways offset (m), ball velocity (m/s, world: x sideways, z along -run)
const CASES := [
	["walk over, straight", 0.4, 6.0, 0.0, Vector3.ZERO],
	["jog over, straight", 0.7, 9.0, 0.0, Vector3.ZERO],
	["jog over, 0.5 m right", 0.7, 9.0, 0.5, Vector3.ZERO],
	["sprint over, straight", 1.0, 14.0, 0.0, Vector3.ZERO],
	["jog, ball rolling across", 0.7, 9.0, -3.0, Vector3(2.5, 0.0, 0.0)],
]


class Runner extends PlayerBrain:
	var pace := 0.0

	func wish_direction(_controller: PlayerController) -> Vector3:
		return Vector3.FORWARD

	func gait() -> float:
		return pace


var model := "9thbuild"
var shots := ""
var cam_name := "side"
var cam_fov := 30.0
var span := Vector3i(-12, 24, 3)
var only := ""
var _camera: Camera3D


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--model="):
			model = arg.substr(8)
		elif arg.begins_with("--shots="):
			shots = arg.substr(8)
		elif arg.begins_with("--cam="):
			cam_name = arg.substr(6)
		elif arg.begins_with("--fov="):
			cam_fov = float(arg.substr(6))
		elif arg.begins_with("--only="):
			only = arg.substr(7)
		elif arg.begins_with("--span="):
			var p := arg.substr(7).split(":")
			if p.size() == 3:
				span = Vector3i(int(p[0]), int(p[1]), maxi(int(p[2]), 1))
	CharacterProfile.model_id = model
	_dress()
	await _warm_up()
	print("gather_shots  model %s" % model)
	print("%-28s | outcome | snap  next  gap_before | frames to take" % "case")
	var lane := 0
	for spec: Array in CASES:
		if only != "" and not String(spec[0]).contains(only):
			continue
		await _run(spec, Vector3(float(lane) * 40.0 - 80.0, 0.0, 120.0))
		lane += 1
	get_tree().quit()


func _dress() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(900.0, 1.0, 400.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	if shots == "":
		return
	DirAccess.make_dir_recursive_absolute(shots)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(900.0, 400.0)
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
	_camera.fov = cam_fov
	add_child(_camera)
	_camera.current = true


func _warm_up() -> void:
	var spare: Array[PlayerController] = []
	for i in 3:
		var p: PlayerController = PlayerScene.instantiate()
		add_child(p)
		p.global_position = Vector3(float(i) * 3.0, 0.0, -180.0)
		spare.append(p)
	for i in 4:
		await get_tree().physics_frame
	for p in spare:
		p.queue_free()
	await get_tree().physics_frame


func _run(spec: Array, start: Vector3) -> void:
	var runner: PlayerController = PlayerScene.instantiate()
	runner.team = Tuning.Team.HOME
	add_child(runner)
	var brain := Runner.new()
	brain.pace = spec[1]
	runner.set_brain(brain)
	runner.global_position = start
	runner.face_toward(start + Vector3.FORWARD)
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = start + Vector3.FORWARD * float(spec[2]) + Vector3.RIGHT * float(spec[3]) + Vector3(0.0, 0.12, 0.0)
	await get_tree().physics_frame
	ball.linear_velocity = spec[4]
	var taken := -1
	var snap := 0.0
	var next := 0.0
	var gap_before := 0.0
	var prev_body := Vector3.INF
	var prev_hands := Vector3.INF
	var sheet: Array[Image] = []
	var frames := 0
	for frame in 600:
		await get_tree().physics_frame
		frames = frame
		var anim: PlayerAnimation = runner.get_node_or_null(^"PlayerAnimation")
		var body_pos := runner.global_transform.affine_inverse() * ball.global_position
		var hands := Vector3.INF
		if anim != null:
			var h := anim.hand_world_position(&"RightHand")
			if h.is_finite():
				hands = runner.global_transform.affine_inverse() * h
		if taken < 0 and runner.is_carrying():
			taken = frame
			if prev_body.is_finite():
				snap = body_pos.distance_to(prev_body)
			if prev_hands.is_finite() and prev_body.is_finite():
				gap_before = prev_body.distance_to(prev_hands)
		elif taken >= 0 and frame == taken + 1 and prev_body.is_finite():
			next = body_pos.distance_to(prev_body)
		prev_body = body_pos
		prev_hands = hands
		if shots != "" and taken >= 0:
			var rel := frame - taken
			if rel >= span.x and rel <= span.y and (rel - span.x) % span.z == 0:
				await _grab(runner, sheet)
		elif shots != "" and taken < 0 and ball.global_position.distance_to(runner.global_position) < 2.4:
			# the lead-up: stills are taken from `span.x` frames before the take, so
			# keep a short rolling buffer of frames instead of guessing the take
			pass
		if taken >= 0 and frame - taken > maxi(span.y, 30):
			break
	print("%-28s | %-7s | %.2f  %.2f  %.2f       | %d" % [spec[0], "taken" if taken >= 0 else "MISSED",
		snap, next, gap_before, taken])
	if shots != "" and not sheet.is_empty():
		_save_sheet(sheet, String(spec[0]).replace(" ", "_").replace(",", ""))
	runner.queue_free()
	ball.queue_free()
	for i in 4:
		await get_tree().physics_frame


func _grab(runner: PlayerController, sheet: Array[Image]) -> void:
	var offset := Vector3(2.6, 1.2, -2.8)
	match cam_name:
		"side":
			offset = Vector3(3.6, 0.9, 0.0)
		"front":
			offset = Vector3(0.4, 1.0, -3.4)
	_camera.global_position = runner.global_position + offset
	_camera.look_at(runner.global_position + Vector3(0.0, 0.85, 0.0), Vector3.UP)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null:
		return
	img.resize(img.get_width() / 2, img.get_height() / 2)
	sheet.append(img)


func _save_sheet(sheet: Array[Image], label: String) -> void:
	var w := sheet[0].get_width()
	var h := sheet[0].get_height()
	var cols := 3
	var rows := int(ceil(float(sheet.size()) / float(cols)))
	var out := Image.create(w * cols, h * rows, false, Image.FORMAT_RGB8)
	for i in sheet.size():
		out.blit_rect(sheet[i], Rect2i(0, 0, w, h), Vector2i((i % cols) * w, (i / cols) * h))
	var path := "%s/%s_%s.png" % [shots, label, cam_name]
	out.save_png(path)
	print("  sheet -> %s" % path)
