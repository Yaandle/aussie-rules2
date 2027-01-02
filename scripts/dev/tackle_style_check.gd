extends Node3D

## Dev-only headless check of the two tackle buttons side by side (the Build 9
## brief's "tackling test", 2026-12-19): X (the lunge and wrap) and B against
## a ball carrier from the front, the side and behind, at a jog and a sprint,
## and a press made too early. Unlike scenario_batch, which calls the
## resolvers on bodies already touching, this goes through the press: the
## tackler's brain presses at a set gap and the controller's own dash, gate,
## hold-or-break and miss paths run. It prints, per press:
##
##   outcome   what the tackle model and the bodies did: wrap / fall / stand /
##             hold / sling (held), down / held_up / broken (a contest on a
##             TACKLE_CONTEST_MODELS model, read when it ends), whiff, bump clean / bump glancing,
##             a hip-and-shoulder's carrier/bumper (floored, rattled or moved /
##             ran, stumbled or fell; Tuning.B_BUTTON_BUMP), or - (nothing came
##             of the press)
##   carrier   down (his hips went under 0.45 m: on the ground, not a body
##             held up on the ragdoll), ball (still has it), and his speed
##             0.5 s after the contact (m/s)
##   tackler   down, and seconds from the contact (or the whiff) until he can act again (free:
##             no action, stun, dash, hold or ragdoll) and until he is running
##             at 3.5 m/s again (run; from the contact on, his brain runs him
##             straight on rather than after the carrier)
##   spin      worst ragdoll body spin of the tackler (rad/s), to catch a pop
##
##   godot --headless --path . res://scenes/dev/tackle_style_check.tscn --fixed-fps 60 -- [--model=9thbuild] [--only=side] [--trace]
##
## --trace prints the tackler's ragdoll frame by frame for 40 frames after the
## contact (body spins, k = still kinematic, capsule and hips speed, recovery
## step): how the 300 rad/s arm pop on a broken chase was found (Tuning's
## "Contact momentum").
##
## Scripted brains, so the press goes down the AI's path; "B" is whatever the
## B button does for a human (PlayerBrain.tackle_button_bumps). Numbers only:
## compare before and after a tackle change.

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

const WATCH := 240          # frames after the press
const TIMEOUT := 420        # frames to wait for the press gap

## name, carrier gait, approach ("front", "side", "behind", "late",
## "close_behind"), tackler gait, press gap (m, flat between the two), and
## optionally the first frame the press may go (so both are up to speed)
const CASES := [
	["head-on, jog", 0.6, "front", 0.6, 2.1],
	["head-on, sprint", 1.0, "front", 0.6, 2.1],
	["side, jog", 0.6, "side", 0.8, 2.1],
	["side, sprint", 1.0, "side", 0.8, 2.1],
	["chase, jog carrier", 0.6, "behind", 1.0, 2.1],
	["chase, sprint carrier (out of reach)", 1.0, "behind", 1.0, 2.1],
	["side, sprint, arriving late", 1.0, "late", 0.8, 2.1],
	["head-on, jog, pressed early", 0.6, "front", 0.6, 3.4],
	["chase, sprint, pulling away (whiff)", 1.0, "close_behind", 0.97, 2.2, 60],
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
		var to := target.global_position - controller.global_position
		to.y = 0.0
		var dist := to.length()
		# Lead the carrier a little, the way a tackler cuts him off.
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

	func tackle_button_bumps() -> bool:
		return Tuning.B_BUTTON_BUMP


var model := "9thbuild"
var only := ""
var trace := false


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--model="):
			model = arg.substr(8)
		elif arg.begins_with("--only="):
			only = arg.substr(7)
		elif arg == "--trace":
			trace = true
	CharacterProfile.model_id = model
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	# Wide enough for every lane (26 m apart from x = -170): at 400 m the
	# last cases ran off the edge.
	box.size = Vector3(900.0, 1.0, 400.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	await _warm_up()
	print("tackle_style_check  model %s  B = %s" % [model, "bump" if Tuning.B_BUTTON_BUMP else "slide"])
	print("%-38s %-2s | %-16s | carrier            | tackler                 | spin                | contact" % ["case", "  ", "outcome"])
	var lane := 0
	for spec: Array in CASES:
		if only != "" and not String(spec[0]).contains(only):
			continue
		for button: String in ["X", "B"]:
			await _run(spec, button, Vector3(float(lane) * 26.0 - 170.0, 0.0, 120.0))
			lane += 1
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


func _run(spec: Array, button: String, meet: Vector3) -> void:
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
	carrier.global_position = carrier_start
	carrier.face_toward(carrier_start + run_dir)

	var tackler: PlayerController = PlayerScene.instantiate()
	tackler.team = Tuning.Team.HOME
	add_child(tackler)
	var brain := Tackler.new()
	brain.target = carrier
	brain.pace = spec[3]
	brain.button = button
	tackler.set_brain(brain)
	var tackler_start := meet + run_dir * 8.0
	match spec[2]:
		"side":
			tackler_start = meet + Vector3.RIGHT * 9.0 - run_dir * 2.0
		"behind":
			tackler_start = carrier_start - run_dir * 4.0
		"late":
			tackler_start = meet + Vector3.RIGHT * 7.0 - run_dir * 4.0
		"close_behind":
			tackler_start = carrier_start - run_dir * 1.9
	tackler.global_position = tackler_start
	tackler.face_toward(carrier_start)

	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = carrier_start + Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	carrier.give_possession(ball)

	var press_gap: float = spec[4]
	var press_from: int = spec[5] if spec.size() > 5 else 0
	var pressed := -1
	var contact := -1
	var free_t := -1.0
	var run_t := -1.0
	var tackler_down := false
	var carrier_down := false
	var carrier_speed := -1.0
	var spin := 0.0
	var spin_body := ""
	var bump := ""
	tackler.bump_landed.connect(func(_by: PlayerController, _who: PlayerController, clean: bool) -> void:
		if bump == "":
			bump = "bump clean" if clean else "bump glancing")
	for frame in TIMEOUT + WATCH:
		var gap := Vector2(carrier.global_position.x - tackler.global_position.x,
			carrier.global_position.z - tackler.global_position.z).length()
		if pressed < 0 and gap <= press_gap and frame >= press_from:
			pressed = frame
			if trace:
				print("    press f%d gap %.2f carrier %.1f tackler %.1f" % [frame, gap,
					Vector2(carrier.velocity.x, carrier.velocity.z).length(),
					Vector2(tackler.velocity.x, tackler.velocity.z).length()])
			brain.press = true
			brain.hold_frames = 36
		if brain.hold_frames > 0 and pressed >= 0 and frame > pressed:
			brain.hold_frames -= 1
		await get_tree().physics_frame
		if pressed < 0:
			if frame >= TIMEOUT:
				break
			continue
		if contact < 0 and (not carrier.is_carrying() or carrier.is_ragdolled() or bump != "" \
				or not tackler.last_tackle.is_empty() or not tackler.last_bump.is_empty()):
			contact = frame
			var on := Vector3(tackler.velocity.x, 0.0, tackler.velocity.z)
			brain.run_on = on.normalized() if on.length_squared() > 0.25 else -run_dir
		tackler_down = tackler_down or _is_down(tackler)
		carrier_down = carrier_down or _is_down(carrier)
		var rc := tackler.ragdoll_controller()
		if rc != null and rc.ragdoll() != null and (tackler.is_ragdolled() or rc.is_reacting()):
			var bodies: Dictionary = rc.ragdoll().bodies
			if trace and contact >= 0 and frame - contact < 40:
				var row := "    f+%02d %s" % [frame - contact, PlayerRagdoll.Phase.keys()[rc.phase()]]
				for bone: String in ["Chest", "RightUpperArm", "RightLowerArm", "LeftUpperArm", "head"]:
					var b := bodies.get(bone) as PhysicalBone3D
					if b != null:
						row += "  %s %.0f%s" % [bone.substr(0, 9), b.angular_velocity.length(),
							"k" if not b.is_simulating_physics() else ""]
				var hb := rc.ragdoll().body(&"Hips")
				row += "  cap v %.1f  hips v %.1f w %.0f  step %.2f" % [Vector2(tackler.velocity.x, tackler.velocity.z).length(),
					hb.linear_velocity.length(), hb.angular_velocity.length(), tackler._step_velocity.length()]
				print(row)
			for bone: String in bodies:
				var w := (bodies[bone] as PhysicalBone3D).angular_velocity.length()
				if w > spin:
					spin = w
					spin_body = bone
		if contact < 0:
			continue
		var t := float(frame - contact) / 60.0
		if contact >= 0 and carrier_speed < 0.0 and frame - contact >= 30:
			carrier_speed = Vector2(carrier.velocity.x, carrier.velocity.z).length()
		if free_t < 0.0 and frame > contact and _free(tackler):
			free_t = t
		if run_t < 0.0 and frame > contact and Vector2(tackler.velocity.x, tackler.velocity.z).length() >= 3.5 \
				and _free(tackler):
			run_t = t
		if frame - pressed >= WATCH:
			break
	var outcome := "-"
	var lt: Dictionary = tackler.last_tackle
	var lb: Dictionary = tackler.last_bump
	if not lb.is_empty():
		# B as the hip-and-shoulder: what it did to the carrier / the bumper.
		outcome = "whiff" if lb.get("missed", false) \
			else "%s/%s" % [lb.get("carrier", "?"), lb.get("bumper", "?")]
	elif bump != "":
		outcome = bump
	elif not lt.is_empty():
		if lt.get("missed", false):
			outcome = "whiff"
		elif lt.get("contest", false) and not lt.get("resolved", false):
			outcome = "wrapped"
		elif not lt.get("held", false):
			outcome = "broken"
		else:
			outcome = String(lt.get("outcome", "held"))
	if pressed < 0:
		outcome = "never in range"
	# The contact's numbers: b (the carrier's balance loss), the bumper's, the
	# common velocity along the hit (drive) and the closing speed.
	var detail := ""
	if lb.has("b"):
		detail = "b %.2f bb %.2f drive %4.1f close %4.1f (in %.1f of %.1f, his %.1f)" % [lb.b, lb.b_bumper,
			lb.drive, lb.closing, lb.into, lb.speed, lb.theirs_into]
	elif lt.has("b"):
		detail = "b %.2f p_break %.2f drive %4.1f close %4.1f" % [lt.b, lt.p_break, lt.drive, lt.closing_speed]
	print("%-38s %-2s | %-16s | %-4s %-4s %4.1f m/s | %-4s free %4s run %4s | %5.1f %-13s | %s" % [
		spec[0], button, outcome, "DOWN" if carrier_down else "up",
		"ball" if carrier.is_carrying() else "lost", maxf(carrier_speed, 0.0),
		"DOWN" if tackler_down else "up",
		"%.2f" % free_t if free_t >= 0.0 else "-", "%.2f" % run_t if run_t >= 0.0 else "-", spin, spin_body,
		detail])
	tackler.queue_free()
	carrier.queue_free()
	ball.queue_free()
	for i in 4:
		await get_tree().physics_frame


func _is_down(p: PlayerController) -> bool:
	var rc := p.ragdoll_controller()
	if not p.is_ragdolled() or rc == null or rc.ragdoll() == null:
		return false
	var hips := rc.ragdoll().body(&"Hips")
	return hips != null and hips.global_position.y < 0.45


func _free(p: PlayerController) -> bool:
	return p.current_action() == Tuning.Action.NONE and p._stun_timer <= 0.0 and not p.is_ragdolled() \
		and p._lunge_dash_timer <= 0.0 and p._bump_dash_timer <= 0.0 and p._slide_dive_timer <= 0.0 \
		and p._tackle_hold_timer <= 0.0
