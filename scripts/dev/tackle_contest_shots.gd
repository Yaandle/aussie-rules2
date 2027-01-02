extends Node3D

## Dev-only WINDOWED contact sheets of the tackle contest's endings, to look at
## the bodies (tackle_variety_check does the numbers). The two are placed at the
## press as that check's part B places them (a bearing, both paces, both
## staminas, the gap), X is pressed through a scripted brain, and stills are
## grabbed at the listed frames after the press from a camera that follows them.
##
##   godot --path . res://scenes/dev/tackle_contest_shots.tscn --fixed-fps 60 -- \
##       --shots=<dir> [--model=9thbuild] [--only=hug] [--cam=three|side|front|back|low|high] \
##       [--case=name:bearing,carrier_pace,tackler_pace,carrier_st,tackler_st,gap:f1,f2,...]
##
## One PNG per case and camera: <dir>/<name>_<cam>.png, three stills to a row.
## Windowed only (a headless viewport draws nothing).

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")
const RUN_UP := 60

## name, bearing, carrier pace, tackler pace, carrier stamina, tackler stamina,
## gap, frames after the press
var _cases := [
	["hug", 0.0, 4.8, 4.8, 1.0, 1.0, 1.2, [6, 12, 20, 30, 45, 60, 68, 80, 100]],
	["stumble_both_up", 90.0, 4.8, 4.8, 1.0, 1.0, 1.2, [6, 18, 30, 45, 65, 85, 105, 125, 150]],
	["taken_down", 180.0, 4.8, 8.4, 0.25, 1.0, 1.2, [8, 20, 35, 50, 70, 100]],
	["broke_tackler_falls", 45.0, 8.4, 4.8, 1.0, 0.25, 1.2, [6, 14, 24, 34, 48, 70]],
	["low_drag", 180.0, 4.8, 8.4, 1.0, 1.0, 2.1, [10, 20, 30, 45, 60, 90]],
]


class Runner extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction if pace > 0.0 else Vector3.ZERO

	func gait() -> float:
		return pace


class Tackler extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0
	var press := false

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace

	func wants_lunge_tackle() -> bool:
		if press:
			press = false
			return true
		return false


var model := "9thbuild"
var only := ""
var shots := ""
var cam_name := "three"
var cam_fov := 38.0
## --trace: the pair's numbers at each still, for when the picture looks wrong.
var trace := false
var _camera: Camera3D
var _centre := Vector3.ZERO


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--model="):
			model = arg.substr(8)
		elif arg.begins_with("--only="):
			only = arg.substr(7)
		elif arg.begins_with("--shots="):
			shots = arg.substr(8)
		elif arg == "--trace":
			trace = true
		elif arg.begins_with("--cam="):
			cam_name = arg.substr(6)
		elif arg.begins_with("--fov="):
			cam_fov = float(arg.substr(6))
		elif arg.begins_with("--case="):
			var p := arg.substr(7).split(":")
			if p.size() == 3:
				var v := p[1].split_floats(",")
				var frames: Array = []
				for f in p[2].split(","):
					frames.append(int(f))
				_cases = [[p[0], v[0], v[1], v[2], v[3], v[4], v[5], frames]]
	if shots == "":
		push_error("tackle_contest_shots: --shots=<dir> is required (windowed only)")
		get_tree().quit(1)
		return
	CharacterProfile.model_id = model
	DirAccess.make_dir_recursive_absolute(shots)
	_dress()
	for i in 3:
		var spare: PlayerController = PlayerScene.instantiate()
		add_child(spare)
		spare.global_position = Vector3(float(i) * 3.0, 0.0, -180.0)
		await get_tree().physics_frame
		spare.queue_free()
	await get_tree().physics_frame
	var lane := 0
	for spec: Array in _cases:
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
	# A checked ground, so the travel can be seen from one still to the next.
	var image := Image.create(2, 2, false, Image.FORMAT_RGB8)
	var dark := Color(0.2, 0.39, 0.18)
	var light := Color(0.25, 0.47, 0.22)
	image.set_pixel(0, 0, dark)
	image.set_pixel(1, 1, dark)
	image.set_pixel(1, 0, light)
	image.set_pixel(0, 1, light)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(900.0, 400.0)
	ground.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(image)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.uv1_scale = Vector3(450.0, 200.0, 1.0)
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


func _run(spec: Array, start: Vector3) -> void:
	var run := Vector3.FORWARD
	var carrier: PlayerController = PlayerScene.instantiate()
	carrier.team = Tuning.Team.AWAY
	add_child(carrier)
	var runner := Runner.new()
	runner.direction = run
	runner.pace = Tuning.gait_for_speed(float(spec[2])) if float(spec[2]) > 0.0 else 0.0
	carrier.set_brain(runner)
	carrier.global_position = start
	carrier.face_toward(start + run * 50.0)
	carrier._heading = run
	var tackler: PlayerController = PlayerScene.instantiate()
	tackler.team = Tuning.Team.HOME
	add_child(tackler)
	var brain := Tackler.new()
	tackler.set_brain(brain)
	tackler.global_position = start + Vector3(15.0, 0.0, 0.0)
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = start + Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	carrier.give_possession(ball)
	_centre = start
	for i in RUN_UP:
		await get_tree().physics_frame
		_aim_camera(carrier, carrier)

	var rel := run.rotated(Vector3.UP, deg_to_rad(-float(spec[1])))
	var own := -rel
	tackler.global_position = carrier.global_position + rel * float(spec[6])
	tackler.face_toward(carrier.global_position)
	tackler._heading = own
	tackler._speed = float(spec[3])
	tackler.velocity = own * float(spec[3])
	brain.direction = own
	brain.pace = Tuning.gait_for_speed(float(spec[3]))
	brain.press = true
	carrier.stamina = spec[4]
	tackler.stamina = spec[5]
	_centre = (carrier.global_position + tackler.global_position) * 0.5

	var frames: Array = spec[7]
	var sheet: Array[Image] = []
	var last := int(frames.max())
	var frame := 0
	while frame <= last:
		await get_tree().physics_frame
		frame += 1
		if tackler.last_tackle.get("contest", false):
			brain.direction = Vector3.ZERO
			brain.pace = 0.0
		_aim_camera(carrier, tackler)
		if trace and frames.has(frame):
			var between := carrier.global_position - tackler.global_position
			between.y = 0.0
			var c: TackleContest = tackler._contest
			print("    f%-3d gap %.2f m  role %d  action %d  tackler v %.1f  carrier v %.1f  %s" % [
				frame, between.length(), tackler._contest_role, tackler._action,
				tackler.velocity.length(), carrier.velocity.length(),
				"grip %s lean %.0f bearing %s" % [c.grip, c.lean_degrees(), c.bearing] if c != null else "-"])
			print("      ragdolled %s %s (physics %s %s) wrap %.2f drag %.2f" % [tackler.is_ragdolled(),
				carrier.is_ragdolled(), tackler._animation.ragdoll_active, carrier._animation.ragdoll_active,
				tackler._animation.wrap_amount(), tackler._animation.drag_amount()])
			print("      upper arms off rest (deg, in the chest's frame): %s" % _arm_angles(tackler))
			if tackler._tackle_wrap != null:
				print("      arms %s gaps %s" % [TackleWrap.Phase.keys()[tackler._tackle_wrap.phase()],
					tackler._tackle_wrap.last_gaps])
		if trace and frames.has(frame):
			for i in tackler.get_slide_collision_count():
				var hit := tackler.get_slide_collision(i)
				var what := hit.get_collider() as Node
				print("      hits %s n %s layer %d" % [what.get_path() if what != null else "?",
					hit.get_normal(), (what as CollisionObject3D).collision_layer if what is CollisionObject3D else -1])
			print("      exceptions %s  stamina %.2f %.2f" % [tackler.get_collision_exceptions().map(
				func(n: Node) -> String: return String(n.name)), tackler.stamina, carrier.stamina])
		if frames.has(frame):
			await RenderingServer.frame_post_draw
			var img := get_viewport().get_texture().get_image()
			if img != null:
				img.resize(img.get_width() / 2, img.get_height() / 2)
				sheet.append(img)
	print("  %s: %s" % [spec[0], tackler.last_tackle.get("ending", "-")])
	if not sheet.is_empty():
		_save_sheet(sheet, String(spec[0]))
	tackler.queue_free()
	carrier.queue_free()
	ball.queue_free()
	for i in 4:
		await get_tree().physics_frame


## Follows the pair, eased, from beside them and a little ahead.
func _aim_camera(a: Node3D, b: Node3D) -> void:
	_centre = _centre.lerp((a.global_position + b.global_position) * 0.5, 0.25)
	var offset := Vector3(3.4, 1.5, -2.6)
	match cam_name:
		"side":
			offset = Vector3(4.4, 1.2, 0.0)
		"front":
			offset = Vector3(0.4, 1.3, -4.6)
		"back":
			offset = Vector3(0.4, 1.3, 4.6)
		"low":
			offset = Vector3(3.4, 0.5, -2.0)
		"high":
			offset = Vector3(3.0, 3.6, -2.0)
	_camera.global_position = _centre + offset
	_camera.look_at(_centre + Vector3(0.0, 0.8, 0.0), Vector3.UP)


func _save_sheet(sheet: Array[Image], label: String) -> void:
	var w := sheet[0].get_width()
	var h := sheet[0].get_height()
	var cols := 3
	var rows := int(ceil(float(sheet.size()) / float(cols)))
	var out := Image.create(w * cols, h * rows, false, sheet[0].get_format())
	for i in sheet.size():
		out.blit_rect(sheet[i], Rect2i(0, 0, w, h), Vector2i((i % cols) * w, (i / cols) * h))
	var path := "%s/%s_%s.png" % [shots, label, cam_name]
	out.save_png(path)
	print("  sheet -> %s" % path)


## How far each upper arm is swung from its rest pose, against the chest: the
## ragdoll's shoulder stops at 75 degrees, and a pose past that is flung back
## when physics takes the arm.
func _arm_angles(p: PlayerController) -> String:
	var skeleton := p.get_node_or_null(^"Rig/Skeleton3D") as Skeleton3D
	if skeleton == null:
		return "-"
	var out := PackedStringArray()
	var chest := skeleton.find_bone(&"Chest")
	for side: String in ["Left", "Right"]:
		var upper := skeleton.find_bone(side + "UpperArm")
		var lower := skeleton.find_bone(side + "LowerArm")
		var now := skeleton.get_bone_global_pose(chest).basis.get_rotation_quaternion().inverse() \
			* (skeleton.get_bone_global_pose(lower).origin - skeleton.get_bone_global_pose(upper).origin)
		var rest := skeleton.get_bone_global_rest(chest).basis.get_rotation_quaternion().inverse() \
			* (skeleton.get_bone_global_rest(lower).origin - skeleton.get_bone_global_rest(upper).origin)
		out.append("%s %.0f" % [side, rad_to_deg(now.angle_to(rest))])
	return ", ".join(out)
