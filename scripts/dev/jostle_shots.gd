extends Node3D

## Dev-only look at the LT marking jostle (Jostle): the same three starts as
## jostle_check (beside, behind, backed in), photographed from the side, from
## above-front and from behind once they have settled, and once with the stick
## pushing into him. One contact sheet, windowed only.
##
##   godot --path . res://scenes/dev/jostle_shots.tscn --fixed-fps 60 -- --shots=<dir> [--model=9thbuild]

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")
const KICKER_AT := Vector3(-30.0, 0.0, 0.0)
const VIEWS := {"side": Vector3(0.0, 0.5, 3.6), "front": Vector3(-2.9, 1.1, 2.2), "back": Vector3(2.9, 1.3, 2.0)}


class Scripted extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0
	var lt := false
	var aiming := false

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace

	func wants_shepherd() -> bool:
		return lt

	func wants_kick() -> bool:
		return aiming


var model := "9thbuild"
var shots := ""
var _camera: Camera3D


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--model="):
			model = arg.substr(8)
		elif arg.begins_with("--shots="):
			shots = arg.substr(8)
	if shots == "":
		push_error("jostle_shots needs --shots=<dir>")
		get_tree().quit(1)
		return
	DirAccess.make_dir_recursive_absolute(shots)
	CharacterProfile.model_id = model
	_dress()
	for i in 3:
		var throwaway := PlayerScene.instantiate()
		add_child(throwaway)
		throwaway.queue_free()
	await get_tree().physics_frame
	var sheet: Array[Image] = []
	for row: Array in [["beside", Vector3(0.0, 0.0, 2.0), Vector3.ZERO],
			["behind", Vector3(2.0, 0.0, 0.0), Vector3.ZERO],
			["front", Vector3(-2.0, 0.0, 0.0), Vector3.ZERO],
			["front_pushing", Vector3(-2.0, 0.0, 0.0), Vector3(1.0, 0.0, 0.0)]]:
		await _run(row[1], row[2], sheet)
	var w := sheet[0].get_width()
	var h := sheet[0].get_height()
	var out := Image.create(w * VIEWS.size(), h * (sheet.size() / VIEWS.size()), false, sheet[0].get_format())
	for i in sheet.size():
		out.blit_rect(sheet[i], Rect2i(0, 0, w, h), Vector2i((i % VIEWS.size()) * w, (i / VIEWS.size()) * h))
	out.save_png("%s/jostle.png" % shots)
	print("jostle_shots -> %s/jostle.png  (rows: beside, behind, front, front pushing)" % shots)
	get_tree().quit()


func _dress() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(160.0, 1.0, 120.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(160.0, 120.0)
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
	_camera.fov = 34.0
	add_child(_camera)
	_camera.current = true


func _player(team: Tuning.Team, at: Vector3, brain: PlayerBrain) -> PlayerController:
	var p: PlayerController = PlayerScene.instantiate()
	p.team = team
	add_child(p)
	p.set_brain(brain)
	p.global_position = at
	return p


func _run(offset: Vector3, push: Vector3, sheet: Array[Image]) -> void:
	var mine := Scripted.new()
	var kicking := Scripted.new()
	kicking.aiming = true
	var kicker := _player(Tuning.Team.HOME, KICKER_AT, kicking)
	var them := _player(Tuning.Team.HOME, Vector3.ZERO, Scripted.new())
	var me := _player(Tuning.Team.AWAY, offset, mine)
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = KICKER_AT + Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	kicker.give_possession(ball)
	for f in 20:
		await get_tree().physics_frame
	mine.lt = true
	for f in 100:
		await get_tree().physics_frame
	if push != Vector3.ZERO:
		mine.direction = push
		mine.pace = 0.6
		for f in 40:
			await get_tree().physics_frame
	for view: String in VIEWS:
		var middle := (me.global_position + them.global_position) * 0.5
		_camera.global_position = middle + (VIEWS[view] as Vector3) + Vector3(0.0, 0.8, 0.0)
		_camera.look_at(middle + Vector3(0.0, 0.95, 0.0), Vector3.UP)
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.resize(img.get_width() / 3, img.get_height() / 3)
		sheet.append(img)
	for n: Node in [me, them, kicker, ball]:
		n.queue_free()
	await get_tree().physics_frame
