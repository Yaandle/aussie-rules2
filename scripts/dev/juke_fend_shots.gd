extends Node3D

## Dev-only WINDOWED contact sheets of the carrier's juke step and fend-off
## (2026-12-28 playtest: "the side step should read as a step, one leg out wide
## and then a hard step; the fend should use the hand on the defender's side and
## push him back"), to look at the bodies. Scripted brains drive the real
## controller path (PlayerController._update_evade / _update_fend), a still every
## few frames from a camera that follows the carrier. Numbers are juke_check's and
## fend_check's job.
##
##   godot --path . res://scenes/dev/juke_fend_shots.tscn --fixed-fps 60 -- \
##       --shots=<dir> [--model=8thbuild] [--only=juke_left|juke_right|fend_left|fend_right] \
##       [--cam=side|front|back|three|top] [--step=2] [--div=2] [--cols=6] [--zoom=1] [--tag=after]
##
## One PNG per case: <dir>/<tag>_<case>_<cam>.png, `cols` stills to a row. Windowed only.

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

var model := "8thbuild"
var only := ""
var shots := ""
var cam_name := "front"
var tag := "shot"
var step := 2
var zoom := 1.0
var divisor := 2
var cols := 6
var frames_before := 6
var frames_after := 42
var _camera: Camera3D


class Runner extends PlayerBrain:
	var direction := Vector3(0.0, 0.0, -1.0)
	var pace := 1.0
	var flick_now := Vector2.ZERO
	var fend_now := false

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace

	func evade_flick() -> Vector2:
		var flick := flick_now
		flick_now = Vector2.ZERO
		return flick

	func wants_fend() -> bool:
		if fend_now:
			fend_now = false
			return true
		return false


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--model="):
			model = arg.substr(8)
		elif arg.begins_with("--only="):
			only = arg.substr(7)
		elif arg.begins_with("--shots="):
			shots = arg.substr(8)
		elif arg.begins_with("--cam="):
			cam_name = arg.substr(6)
		elif arg.begins_with("--tag="):
			tag = arg.substr(6)
		elif arg.begins_with("--zoom="):
			zoom = clampf(float(arg.substr(7)), 0.2, 3.0)
		elif arg.begins_with("--step="):
			step = maxi(int(arg.substr(7)), 1)
		elif arg.begins_with("--div="):
			divisor = maxi(int(arg.substr(6)), 1)
		elif arg.begins_with("--cols="):
			cols = maxi(int(arg.substr(7)), 1)
		elif arg.begins_with("--after="):
			frames_after = maxi(int(arg.substr(8)), 1)
	if shots == "":
		push_error("juke_fend_shots: --shots=<dir> is required (windowed only)")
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
	for kind in ["juke_left", "juke_right", "fend_left", "fend_right"]:
		if only != "" and kind != only and not kind.begins_with(only):
			continue
		if kind.begins_with("juke"):
			await _run_juke(kind, 1.0 if kind == "juke_left" else -1.0)
		else:
			await _run_fend(kind, -1.0 if kind == "fend_left" else 1.0)
	get_tree().quit()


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
	# A lane line along the run so the sideways step reads against the turf.
	for i in 40:
		var mark := MeshInstance3D.new()
		var quad := BoxMesh.new()
		quad.size = Vector3(0.05, 0.01, 0.5)
		mark.mesh = quad
		mark.position = Vector3(0.0, 0.006, -float(i) * 1.0 + 8.0)
		var white := StandardMaterial3D.new()
		white.albedo_color = Color(0.92, 0.92, 0.92)
		mark.material_override = white
		add_child(mark)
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


func _carrier(at: Vector3, pace: float) -> Array:
	var carrier: PlayerController = PlayerScene.instantiate()
	carrier.team = Tuning.Team.HOME
	add_child(carrier)
	var brain := Runner.new()
	brain.pace = pace
	carrier.set_brain(brain)
	carrier.global_position = at
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = at + Vector3(0.0, 1.0, 0.0)
	for i in 4:
		await get_tree().physics_frame
	carrier.give_possession(ball)
	return [carrier, brain, ball]


## The carrier runs -Z at full pace and flicks `side` (+1 left of the run) after
## a settle; a stills row from just before the flick.
func _run_juke(kind: String, side: float) -> void:
	var made: Array = await _carrier(Vector3(0.0, 0.0, 6.0), 1.0)
	var carrier: PlayerController = made[0]
	var brain: Runner = made[1]
	for i in 70:
		await get_tree().physics_frame
	var flick := Vector2(-side, 0.0)   # right-stick x: +1 right of the run
	var sheet: Array[Image] = []
	var started := false
	var log_line := ""
	for f in frames_before + frames_after:
		if f == frames_before:
			brain.flick_now = flick
			started = true
		await get_tree().physics_frame
		if f % step == 0:
			await _grab(carrier, sheet, side > 0.0)
		if started and carrier.is_evading() and log_line == "":
			log_line = "  %s: cut started at frame %d, speed %.2f" % [kind, f, carrier.velocity.length()]
	if log_line != "":
		print(log_line)
	else:
		print("  %s: NO JUKE STARTED (speed %.2f)" % [kind, carrier.velocity.length()])
	_save_sheet(sheet, kind)
	carrier.queue_free()
	(made[2] as Node).queue_free()
	for i in 4:
		await get_tree().physics_frame


## The carrier jogs -Z with the ball and a defender comes at them offset to
## `side` (+1 their right), the press going in as the gap closes under 2.6 m.
func _run_fend(kind: String, side: float) -> void:
	var made: Array = await _carrier(Vector3(0.0, 0.0, 6.0), 0.6)
	var carrier: PlayerController = made[0]
	var brain: Runner = made[1]
	var defender: PlayerController = PlayerScene.instantiate()
	defender.team = Tuning.Team.AWAY
	add_child(defender)
	var d_brain := Runner.new()
	d_brain.direction = Vector3(0.0, 0.0, 1.0)
	d_brain.pace = 0.6
	defender.set_brain(d_brain)
	defender.global_position = carrier.global_position + Vector3(0.45 * side, 0.0, -7.0)
	defender.face_toward(carrier.global_position)
	var sheet: Array[Image] = []
	var pressed_at := -1
	var f := 0
	var closest := INF
	var farthest := 0.0
	while f < 400:
		await get_tree().physics_frame
		f += 1
		var gap := (defender.global_position - carrier.global_position) * Vector3(1, 0, 1)
		if pressed_at < 0 and gap.length() < 2.6:
			brain.fend_now = true
			pressed_at = f
		if pressed_at >= 0:
			closest = minf(closest, gap.length())
			if f > pressed_at + 6:
				farthest = maxf(farthest, gap.length())
		if pressed_at >= 0 and f >= pressed_at - frames_before and (f - pressed_at + frames_before) % step == 0:
			await _grab(carrier, sheet, side < 0.0)
		if pressed_at >= 0 and f > pressed_at + frames_after:
			break
	print("  %s: pressed at frame %d, closest %.2f m, pushed out to %.2f m" % [kind, pressed_at, closest, farthest])
	if not sheet.is_empty():
		_save_sheet(sheet, kind)
	carrier.queue_free()
	defender.queue_free()
	(made[2] as Node).queue_free()
	for i in 4:
		await get_tree().physics_frame


## The carrier runs -Z, so "front" is ahead of them, "side" is their right
## (+X; mirrored for a left-hand case so the active side faces the lens), "back"
## is behind and "three" is behind-left-high.
func _grab(carrier: PlayerController, sheet: Array[Image], mirror: bool) -> void:
	var mid := carrier.global_position
	var offset := Vector3(1.4, 1.4, -4.2)
	match cam_name:
		"side":
			offset = Vector3(4.6, 1.1, 0.0)
		"back":
			offset = Vector3(0.0, 1.7, 4.4)
		"three":
			offset = Vector3(-3.2, 2.2, 3.4)
		"top":
			offset = Vector3(1.6, 3.6, 2.6)
	if mirror:
		offset.x = -offset.x   # the lens on the side the move goes to, so the foot or hand faces it
	_camera.global_position = mid + offset * zoom
	_camera.look_at(mid + Vector3(0.0, 0.85, 0.0), Vector3.UP)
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
	var path := "%s/%s_%s_%s.png" % [shots, tag, label, cam_name]
	out.save_png(path)
	print("  sheet -> %s" % path)
