extends Node3D

## Dev-only WINDOWED contact sheets of a tackle, to look at the bodies (the
## Build 9 brief's "inspect the model in gameplay poses", 2026-12-22): the
## tackler's press goes down the same path as tackle_style_check (a scripted
## brain presses at a set gap, so the controller's own dash, gate, hold-or-break
## and ragdoll paths run), and every `step` frames from `a` to `b` after the
## press a still is grabbed from a camera that follows the pair. Numbers are
## tackle_style_check's job; this is for eyes.
##
##   godot --path . res://scenes/dev/tackle_shots.tscn --fixed-fps 60 -- \
##       --shots=<dir> [--model=9thbuild] [--style=X|B] [--only=head-on] \
##       [--cam=three|side|opp|front|back|low] [--span=0:60:4] [--fov=40]
##
## One PNG per case: <dir>/<case>_<style>_<cam>.png, three stills to a row at half
## the window's size. Windowed only (a headless viewport draws nothing).

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

const TIMEOUT := 420

## name, carrier gait, approach ("front", "side", "behind", "close_behind"),
## tackler gait, press gap (m), first frame the press may go
const CASES := [
	["head-on jog", 0.6, "front", 0.6, 2.1, 0],
	["head-on sprint", 1.0, "front", 0.6, 2.1, 0],
	["side jog", 0.6, "side", 0.8, 2.1, 0],
	["side sprint", 1.0, "side", 0.8, 2.1, 0],
	["chase jog", 0.6, "behind", 1.0, 2.1, 0],
	["stand front", 0.0, "front", 0.6, 2.1, 0],
	["stand side", 0.0, "side", 0.6, 2.1, 0],
	["stand behind", 0.0, "behind", 0.6, 2.1, 0],
]


class Runner extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction if pace > 0.0 else Vector3.ZERO

	func gait() -> float:
		return pace


class Tackler extends PlayerBrain:
	var target: PlayerController
	var run_on := Vector3.ZERO
	var pace := 0.6
	var button := "X"
	var press := false
	var hold_frames := 0

	func wish_direction(controller: PlayerController) -> Vector3:
		if run_on != Vector3.ZERO:
			return run_on
		if not is_instance_valid(target):
			return Vector3.ZERO
		var dist := (target.global_position - controller.global_position).length()
		var aim := target.global_position + target.velocity * clampf(dist / 8.0, 0.0, 0.6) - controller.global_position
		aim.y = 0.0
		return aim.normalized() if aim.length_squared() > 0.01 else Vector3.ZERO

	func gait() -> float:
		return pace

	func wants_lunge_tackle() -> bool:
		if button == "X" and press:
			press = false
			return true
		return false

	func wants_tackle() -> bool:
		return button == "B" and hold_frames > 0


var model := "9thbuild"
var only := ""
var shots := ""
var style := "X"
var cam_name := "three"
var cam_fov := 40.0
var span := Vector3i(0, 60, 4)
var _camera: Camera3D


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--model="):
			model = arg.substr(8)
		elif arg.begins_with("--only="):
			only = arg.substr(7)
		elif arg.begins_with("--shots="):
			shots = arg.substr(8)
		elif arg.begins_with("--style="):
			style = arg.substr(8)
		elif arg.begins_with("--cam="):
			cam_name = arg.substr(6)
		elif arg.begins_with("--fov="):
			cam_fov = float(arg.substr(6))
		elif arg.begins_with("--span="):
			var p := arg.substr(7).split(":")
			if p.size() == 3:
				span = Vector3i(int(p[0]), int(p[1]), maxi(int(p[2]), 1))
	if shots == "":
		push_error("tackle_shots: --shots=<dir> is required (windowed only)")
		get_tree().quit(1)
		return
	CharacterProfile.model_id = model
	DirAccess.make_dir_recursive_absolute(shots)
	_dress()
	await _warm_up()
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


func _run(spec: Array, meet: Vector3) -> void:
	var run_dir := Vector3.FORWARD
	var carrier_gait: float = spec[1]
	var carrier: PlayerController = PlayerScene.instantiate()
	carrier.team = Tuning.Team.AWAY
	add_child(carrier)
	var runner := Runner.new()
	runner.direction = run_dir
	runner.pace = carrier_gait
	carrier.set_brain(runner)
	var carrier_start := meet - run_dir * (10.0 if carrier_gait < 0.9 else 16.0)
	if carrier_gait == 0.0:
		carrier_start = meet
	carrier.global_position = carrier_start
	carrier.face_toward(carrier_start + run_dir)

	var tackler: PlayerController = PlayerScene.instantiate()
	tackler.team = Tuning.Team.HOME
	add_child(tackler)
	var brain := Tackler.new()
	brain.target = carrier
	brain.pace = spec[3]
	brain.button = style
	tackler.set_brain(brain)
	var tackler_start := meet + run_dir * 8.0
	match spec[2]:
		"side":
			tackler_start = meet + Vector3.RIGHT * 9.0 - run_dir * 2.0
		"behind":
			tackler_start = carrier_start - run_dir * 6.0
		"close_behind":
			tackler_start = carrier_start - run_dir * 1.9
	if carrier_gait == 0.0:
		match spec[2]:
			"front":
				tackler_start = carrier_start + run_dir * 8.0
			"side":
				tackler_start = carrier_start + Vector3.RIGHT * 8.0
			"behind":
				tackler_start = carrier_start - run_dir * 8.0
	tackler.global_position = tackler_start
	tackler.face_toward(carrier_start)

	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = carrier_start + Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	carrier.give_possession(ball)

	var press_gap: float = spec[4]
	var press_from: int = spec[5]
	var pressed := -1
	var sheet: Array[Image] = []
	for frame in TIMEOUT + span.y + 10:
		var gap := Vector2(carrier.global_position.x - tackler.global_position.x,
			carrier.global_position.z - tackler.global_position.z).length()
		if pressed < 0 and gap <= press_gap and frame >= press_from:
			pressed = frame
			brain.press = true
			brain.hold_frames = 36
		if brain.hold_frames > 0 and pressed >= 0 and frame > pressed:
			brain.hold_frames -= 1
		await get_tree().physics_frame
		if pressed < 0:
			if frame >= TIMEOUT:
				break
			continue
		var rel := frame - pressed
		if rel >= span.x and rel <= span.y and (rel - span.x) % span.z == 0:
			await _grab(carrier, tackler, sheet)
		if rel > span.y:
			break
	if not sheet.is_empty():
		_save_sheet(sheet, "%s_%s" % [String(spec[0]).replace(" ", "_"), style])
	tackler.queue_free()
	carrier.queue_free()
	ball.queue_free()
	for i in 4:
		await get_tree().physics_frame


func _grab(carrier: PlayerController, tackler: PlayerController, sheet: Array[Image]) -> void:
	var mid := (carrier.global_position + tackler.global_position) * 0.5
	var offset := Vector3(2.6, 1.5, -3.2)
	match cam_name:
		"side":
			offset = Vector3(4.2, 1.2, 0.0)
		"opp":
			offset = Vector3(-4.2, 1.2, 0.0)
		"front":
			offset = Vector3(0.4, 1.3, -4.6)
		"back":
			offset = Vector3(0.4, 1.3, 4.6)
		"low":
			offset = Vector3(3.0, 0.4, -2.4)
	_camera.global_position = mid + offset
	_camera.look_at(mid + Vector3(0.0, 0.9, 0.0), Vector3.UP)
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
