extends Node3D

## Dev-only headless probe of ball-to-hand alignment on a mark (the Build 9
## brief, 2026-12-22: "the ball must actually meet the player's hands").
##
## A catch is decided the frame the ball enters a tier's reach of the
## CatchPoint, up to ~1 m before it is at the hands, and the mark clip that
## starts then used to raise hands that were somewhere else. This measures,
## on real players, per delivery (A hold, X tap, Y leap):
##
##   gap      metres from the ball's centre to the midpoint of the two palms'
##            grips (PlayerAnimation.hand_world_position) the frame the catch
##            was decided. The decision comes ahead of the ball reaching the
##            hands, so this alone isn't a miss: see off.
##   off      how far that grip midpoint is from the ball's line of flight (m):
##            zero is hands waiting on the trajectory, whatever the gap.
##   apart    the palms' separation at the catch (m): a catch is two hands
##            round the ball (a ball is ~0.2 m across), not one beside it.
##   vin      the ball's speed relative to the body just before the catch, and
##   glide    the fastest it moved relative to the body over the 0.4 s after
##            (m/s): a ball that flies into the hands is vin down to a stop;
##            one that brakes in mid-air and drifts in (the old fixed 0.1 s
##            glide) or snaps (a glide above vin) is the defect.
##   frames   physics frames from the decision until the ball is within 2 cm
##            of the grip midpoint (-1: never in 0.4 s).
##   turn     the ball's biggest turn between frames after the catch (deg).
##   close    the closest either palm came to the ball over the whole
##            approach, caught or not (m): the hands meeting the flight.
##
##   godot --headless --path . res://scenes/dev/mark_hands_check.tscn --fixed-fps 60 -- [--model=9thbuild] [--only=text] [--style=A|X|Y]
##
## Numbers only, nothing graded: run before and after a change to the hands
## and compare. Scripted brains, so a Safe hold goes down the AI's path
## (no HumanBrain timing grade) and X / Y press on their cue instants.

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

const RUN_IN := 150          # frames to reach pace before the kick
const AFTER := 36            # frames watched after the catch
const HOLD_LEAD := 0.9       # s before arrival the A hold starts
const KICK_DISTANCE := 25.0  # m from the kick to the catch

## name, runner gait (0 stand, 0.6 jog, 1 sprint), where the ball arrives
## relative to the catch point in the runner's frame (x right, y up, z back),
## flight (s)
const CASES := [
	["stand, chest", 0.0, Vector3(0.0, 0.0, 0.0), 1.3, "front"],
	["stand, high 0.7", 0.0, Vector3(0.0, 0.7, 0.0), 1.4, "front"],
	["stand, high 1.35", 0.0, Vector3(0.0, 1.35, 0.0), 1.4, "front"],
	["stand, low -0.5", 0.0, Vector3(0.0, -0.5, 0.0), 1.3, "front"],
	["stand, 0.6 right", 0.0, Vector3(0.6, 0.0, 0.0), 1.3, "front"],
	["stand, 0.6 left, high 0.5", 0.0, Vector3(-0.6, 0.5, 0.0), 1.4, "front"],
	["jog, chest", 0.6, Vector3(0.0, 0.0, 0.0), 1.5, "behind"],
	["jog, chest from front", 0.6, Vector3(0.0, 0.0, 0.0), 1.4, "front"],
	["jog, 0.5 right, high 0.4", 0.6, Vector3(0.5, 0.4, 0.0), 1.5, "behind"],
	["jog, high 1.0", 0.6, Vector3(0.0, 1.0, 0.0), 1.5, "behind"],
	["sprint, chest", 1.0, Vector3(0.0, 0.0, 0.0), 1.5, "behind"],
	["sprint, 0.5 left", 1.0, Vector3(-0.5, 0.0, 0.0), 1.5, "behind"],
	["sprint, high 0.8", 1.0, Vector3(0.0, 0.8, 0.0), 1.5, "behind"],
]


class RunBrain extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0
	var steer_to := Vector3.INF
	var hold_safe := false
	var press_aggressive := false
	var press_running := false

	func wish_direction(controller: PlayerController) -> Vector3:
		if pace <= 0.0:
			return Vector3.ZERO
		if steer_to.is_finite():
			var d := steer_to - controller.global_position
			d.y = 0.0
			if d.length() > 0.6 and d.normalized().dot(direction) > 0.0:
				return d.normalized()
		return direction

	func gait() -> float:
		return pace

	func wants_mark_safe() -> bool:
		return hold_safe

	func wants_mark_running() -> bool:
		if press_running:
			press_running = false
			return true
		return false

	func wants_mark_aggressive() -> bool:
		if press_aggressive:
			press_aggressive = false
			return true
		return false


var model := "9thbuild"
var only := ""
var style_only := ""
var trace := false
## --shots=<dir>: windowed only, a contact sheet of stills round each catch.
var shots := ""
var cam_name := "three"
var cam_fov := 38.0
## --look=<m>: the height the camera looks at (default 1.55 m, the chest; 0.9 for a landing).
var cam_look := -1.0
## --rival=<x>:<A|Y>: a second player standing x m to the right of where the ball arrives (his
## brain holds A or leaps with Y on the cue), for a contest. The runner may then lose the
## mark; the sheet follows the pair.
var rival_x := 0.0
var rival_style := ""
var _rival: PlayerController = null
var span := Vector2i(-12, 16)
var span_step := 2
var _camera: Camera3D


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--model="):
			model = arg.substr(8)
		elif arg.begins_with("--only="):
			only = arg.substr(7)
		elif arg.begins_with("--shots="):
			shots = arg.substr(8)
		elif arg.begins_with("--rival="):
			var rp := arg.substr(8).split(":")
			if rp.size() == 2:
				rival_x = float(rp[0])
				rival_style = rp[1]
		elif arg.begins_with("--look="):
			cam_look = float(arg.substr(7))
		elif arg.begins_with("--fov="):
			cam_fov = float(arg.substr(6))
		elif arg.begins_with("--span="):
			var bits := arg.substr(7).split(":")
			span = Vector2i(int(bits[0]), int(bits[1]))
			span_step = int(bits[2]) if bits.size() > 2 else 2
		elif arg.begins_with("--cam="):
			cam_name = arg.substr(6)
		elif arg == "--trace":
			trace = true
		elif arg.begins_with("--style="):
			style_only = arg.substr(8)
	CharacterProfile.model_id = model
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 1.0, 400.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	if shots != "":
		_dress_for_shots()
	await _warm_up()
	print("mark_hands_check  model %s" % model)
	print("%-28s %-3s | %-7s | gap  off  apart | vin  glide frames turn | close" % ["case", "sty", "outcome"])

	var caught := 0
	var total := 0
	var gap_sum := 0.0
	var off_sum := 0.0
	var glide_max := 0.0
	var turn_max := 0.0
	for spec: Array in CASES:
		if only != "" and not String(spec[0]).contains(only):
			continue
		for style: String in ["A", "X", "Y"]:
			if style_only != "" and style != style_only:
				continue
			var row: Dictionary = await _run(spec, style, Vector3(0.0, 0.0, 120.0))

			total += 1
			if String(row.outcome).begins_with("mark"):
				caught += 1
				gap_sum += float(row.gap)
				off_sum += float(row.off)
				glide_max = maxf(glide_max, float(row.glide))
				turn_max = maxf(turn_max, float(row.turn))
	print("caught %d of %d   mean gap %.2f m   mean off the line %.2f m   worst glide %.1f m/s   worst turn %.0f deg" % [
		caught, total, gap_sum / maxf(float(caught), 1.0), off_sum / maxf(float(caught), 1.0), glide_max, turn_max])
	get_tree().quit()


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


func _grip_mid(anim: PlayerAnimation) -> Vector3:
	var l := anim.hand_world_position(&"LeftHand")
	var r := anim.hand_world_position(&"RightHand")
	if not l.is_finite() or not r.is_finite():
		return Vector3.INF
	return (l + r) * 0.5


func _run(spec: Array, style: String, start: Vector3) -> Dictionary:
	var gait: float = spec[1]
	var runner: PlayerController = PlayerScene.instantiate()
	runner.team = Tuning.Team.HOME
	add_child(runner)
	runner.global_position = start
	var brain := RunBrain.new()
	brain.direction = Vector3.FORWARD
	brain.pace = gait
	runner.set_brain(brain)
	var anim: PlayerAnimation = runner._animation

	var outcome := {"v": ""}
	runner.mark_caught.connect(func(tier: Tuning.Action, _legal: bool) -> void:
		if outcome.v == "":
			outcome.v = "mark " + ("A" if tier == Tuning.Action.MARK_SAFE else \
				("Y" if tier == Tuning.Action.MARK_AGGRESSIVE else "X")))
	runner.mark_missed.connect(func(_tier: Tuning.Action) -> void:
		if outcome.v == "":
			outcome.v = "miss")

	for i in RUN_IN:
		await get_tree().physics_frame

	var flight: float = spec[3]
	var run_v := Vector3(runner.velocity.x, 0.0, runner.velocity.z)
	var off_set: Vector3 = spec[2]
	# The runner faces -Z, so his right is +X and "back" is +Z.
	var arrival: Vector3 = runner.catch_point_position() + run_v * flight + off_set
	var from_dir := Vector3.FORWARD if String(spec[4]) == "behind" else Vector3.BACK
	var origin := arrival - from_dir * KICK_DISTANCE
	origin.y = 1.0

	var ball := BallScene.instantiate() as Ball
	add_child(ball)
	ball.global_position = origin
	var v := _solve_launch(origin, arrival, flight)
	ball.launch(v.normalized(), v.length(), Vector3.ZERO, null, true)

	var rival_brain: RunBrain = null
	if rival_style != "":
		_rival = PlayerScene.instantiate()
		_rival.team = Tuning.Team.AWAY
		add_child(_rival)
		_rival.global_position = Vector3(arrival.x + rival_x, 0.0, arrival.z)
		rival_brain = RunBrain.new()
		rival_brain.direction = Vector3.FORWARD
		_rival.set_brain(rival_brain)
		_rival.face_toward(origin)
	var arrive_frame := int(round(flight * 60.0))
	var hold_from := int(round((flight - HOLD_LEAD) * 60.0))
	var press_frame := int(round((flight - (Tuning.action_contact_time(Tuning.Action.MARK_AGGRESSIVE) \
		if style == "Y" else Tuning.MARK_RUNNING_CUE_LEAD)) * 60.0))

	var gap := -1.0
	var off := -1.0
	var apart := -1.0
	var close := INF
	var glide := 0.0
	var vin := 0.0
	var frames_in := -1
	var turn := 0.0
	var catch_frame := -1
	var prev_local := Vector3.INF
	var prev_basis := Basis.IDENTITY
	var pre_basis := Basis.IDENTITY
	var prev_pos := Vector3.INF
	var prev_vel := Vector3.ZERO
	var tr: Array[String] = []
	var sheet: Array[Image] = []
	for frame in arrive_frame + AFTER + 20:
		brain.steer_to = ball.predicted_drop(arrival.y) if ball.is_airborne() else Vector3.INF
		if style == "A":
			brain.hold_safe = frame >= hold_from and frame <= arrive_frame + 40
		elif frame == press_frame:
			if style == "Y":
				brain.press_aggressive = true
			else:
				brain.press_running = true
		if rival_brain != null:
			if rival_style == "A":
				rival_brain.hold_safe = frame >= hold_from and frame <= arrive_frame + 40
			elif frame == press_frame:
				rival_brain.press_aggressive = true
		await get_tree().physics_frame
		var mid := _grip_mid(anim)
		var lp := anim.hand_world_position(&"LeftHand")
		var rp := anim.hand_world_position(&"RightHand")
		if catch_frame < 0:
			if mid.is_finite():
				close = minf(close, minf(lp.distance_to(ball.global_position), rp.distance_to(ball.global_position)))
			if String(outcome.v).begins_with("mark"):
				catch_frame = frame
				var at: Vector3 = anim._catch_from if anim._catch_from.is_finite() else ball.global_position
				gap = at.distance_to(mid)
				apart = lp.distance_to(rp)
				if prev_pos.is_finite() and prev_vel.length() > 0.1:
					off = (mid - prev_pos).cross(prev_vel.normalized()).length()
					vin = (prev_vel - Vector3(runner.velocity.x, 0.0, runner.velocity.z)).length()
				# The turn the ball makes on being taken: from the attitude it
				# flew in with to the one it is held at.
				turn = rad_to_deg(pre_basis.orthonormalized().get_rotation_quaternion()
					.angle_to((runner.global_basis.inverse() * ball.global_basis).orthonormalized().get_rotation_quaternion()))
				prev_basis = runner.global_basis.inverse() * ball.global_basis
			else:
				prev_pos = ball.global_position
				prev_vel = ball.linear_velocity
				pre_basis = runner.global_basis.inverse() * ball.global_basis
		else:
			# The ball relative to the body, per second: what a camera sees.
			var local := runner.global_transform.affine_inverse() * ball.global_position
			if prev_local.is_finite():
				glide = maxf(glide, local.distance_to(prev_local) * 60.0)
			prev_local = local
			var b := runner.global_basis.inverse() * ball.global_basis
			turn = maxf(turn, rad_to_deg(prev_basis.orthonormalized().get_rotation_quaternion()
				.angle_to(b.orthonormalized().get_rotation_quaternion())))
			prev_basis = b
			if frames_in < 0 and ball.global_position.distance_to(_grip_mid(anim)) < 0.02:
				frames_in = frame - catch_frame
		if shots != "" and frame >= arrive_frame + span.x and frame <= arrive_frame + span.y and (frame - arrive_frame - span.x) % span_step == 0:
			await _grab(runner, frame - arrive_frame, sheet)
		if trace:
			var lb := runner.global_transform.affine_inverse() * ball.global_position
			var lm := runner.global_transform.affine_inverse() * mid if mid.is_finite() else Vector3.ZERO
			var sk: Skeleton3D = anim._rig.get_node("Skeleton3D")
			var inv := runner.global_transform.affine_inverse() * sk.global_transform
			var wl: Vector3 = inv * sk.get_bone_global_pose(sk.find_bone("LeftHand")).origin
			var wr: Vector3 = inv * sk.get_bone_global_pose(sk.find_bone("RightHand")).origin
			var hd: Vector3 = inv * sk.get_bone_global_pose(sk.find_bone("head")).origin
			tr.append("       wristL %5.2f %5.2f %5.2f  wristR %5.2f %5.2f %5.2f  head %5.2f %5.2f %5.2f" % [wl.x, wl.y, wl.z, wr.x, wr.y, wr.z, hd.x, hd.y, hd.z])
			tr.append("  f%3d ball(body) %5.2f %5.2f %5.2f  grip %5.2f %5.2f %5.2f  d %.2f  w %.2f/%.2f  aim(body) %5.2f %5.2f %5.2f  y %.2f" % [frame, lb.x, lb.y, lb.z, lm.x, lm.y, lm.z, ball.global_position.distance_to(mid) if mid.is_finite() else -1.0, anim.catch_reach_blend(), anim.catch_reach_target(), anim._catch_rel.x, anim._catch_rel.y, anim._catch_rel.z, runner.global_position.y])
		if catch_frame < 0 and outcome.v == "miss" and _rival == null:
			break
	var res: String = outcome.v if outcome.v != "" else "none"
	print("%-28s %-3s | %-7s | %4.2f %4.2f %4.2f | %4.1f %5.1f %4d %5.1f | %4.2f" % [
		spec[0], style, res, maxf(gap, 0.0), maxf(off, 0.0), maxf(apart, 0.0), vin, glide, frames_in, turn,
		close if close < INF else -1.0])
	if shots != "" and not sheet.is_empty():
		_save_sheet(sheet, "%s_%s" % [String(spec[0]).replace(", ", "_").replace(" ", "_"), style])
	if trace and catch_frame >= 0:
		for line in tr.slice(maxi(catch_frame - 8, 0) * 2, (catch_frame + 6) * 2):
			print(line)
	if _rival != null:
		_rival.queue_free()
		_rival = null
	runner.queue_free()
	ball.queue_free()
	for i in 4:
		await get_tree().physics_frame
	return {"outcome": res, "gap": gap, "glide": glide, "off": off, "turn": turn}


func _solve_launch(from: Vector3, to: Vector3, flight: float) -> Vector3:
	var v := (to - from) / flight
	v.y += 0.5 * Tuning.GRAVITY * flight
	for i in 8:
		var landed := _simulate(from, v, flight)
		v += (to - landed) / flight
	return v


func _simulate(from: Vector3, v0: Vector3, flight: float) -> Vector3:
	var pos := from
	var vel := v0
	var step := 1.0 / 60.0
	for i in int(round(flight * 60.0)):
		var speed := vel.length()
		if speed > 0.05:
			vel += (-vel * speed * Tuning.BALL_DRAG_COEFF / Tuning.BALL_MASS) * step
		vel.y -= Tuning.GRAVITY * step
		pos += vel * step
	return pos


## ── Stills (windowed only) ──────────────────────────────────────────

func _dress_for_shots() -> void:
	DirAccess.make_dir_recursive_absolute(shots)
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
	_camera.fov = cam_fov
	add_child(_camera)
	_camera.current = true


## One still of `runner` from the chosen side, kept (halved) for the sheet.
func _grab(runner: PlayerController, rel_frame: int, sheet: Array[Image]) -> void:
	var offset := Vector3(2.4, 1.9, -2.6)
	match cam_name:
		"front":
			offset = Vector3(0.3, 1.7, -3.4)
		"side":
			offset = Vector3(3.4, 1.7, -0.3)
		"back":
			offset = Vector3(-0.3, 1.9, 3.4)
	var centre := runner.global_position
	if is_instance_valid(_rival):
		centre = (runner.global_position + _rival.global_position) * 0.5
	var base := Vector3(centre.x, 0.0, centre.z) if cam_look > 0.0 else centre
	var look := cam_look if cam_look > 0.0 else 1.55 + (0.35 if cam_fov < 30.0 else 0.0)
	var at := Vector3(base.x, 0.0, base.z - 0.2) + Vector3(0.0, look, 0.0) if cam_look > 0.0 \
		else centre + Vector3(0.0, look, -0.2)
	_camera.global_position = base + offset
	_camera.look_at(at, Vector3.UP)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null:
		return
	img.resize(img.get_width() / 3, img.get_height() / 3)
	sheet.append(img)


func _save_sheet(sheet: Array[Image], label: String) -> void:
	var w := sheet[0].get_width()
	var h := sheet[0].get_height()
	var cols := 4
	var rows := int(ceil(float(sheet.size()) / float(cols)))
	var out := Image.create(w * cols, h * rows, false, Image.FORMAT_RGB8)
	for i in sheet.size():
		out.blit_rect(sheet[i], Rect2i(0, 0, w, h), Vector2i((i % cols) * w, (i / cols) * h))
	var path := "%s/%s_%s.png" % [shots, label, cam_name]
	out.save_png(path)
	print("  sheet -> %s" % path)
