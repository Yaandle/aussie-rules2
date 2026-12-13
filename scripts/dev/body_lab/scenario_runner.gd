class_name ScenarioRunner
extends Node3D

## Runs Scenarios through the game's own code and records what every body did
## (docs/MOTOR_CONTROL_AUDIT.md, Phase 0). It is what `tackle_sweep.gd` did, as
## data: real PlayerControllers on a floor run in at pace, are put where they
## meet, and the real resolver (`_lunge_connect`, `_slide_connect`,
## `_resolve_bump_contact`, ...) is called before either moves, so the ragdoll
## builds mid-stride the way it does in a match. Several scenarios share one
## scene, side by side, as the sweep's did, so a batch costs one run; the Body
## Lab runs one.
##
## Frame order matches the sweep exactly (this node's physics runs before its
## children's): count the frame, observe every body at the start of it, and on
## the frame `run_in` fire the contacts. After `watch` more frames a batch
## reports (`finished`) and stops; a live run (the lab) reports once and goes
## on recording.
##
## The scenarios must share one model: CharacterProfile.model_id is set from the
## first (in memory only, never saved), and idle life is switched off so the
## contact starts from the pose a real one does (PlayerAnimation.
## IDLE_LIFE_CLEAR, as the sweep did).

signal finished(runs: Array)

const PlayerScene := preload("res://scenes/player/player.tscn")
const PAIR_SPACING := 40.0
## Where the tackler stands off the carrier at the hit (inside TACKLE_RADIUS).
const CONTACT_GAP := 0.8
## Where a batch's players run in: far off the contact so the run-in is
## clear of everything. The hit puts them together.
const RUN_IN_Z := 60.0

## Runs one way at one gait and does nothing else. A HumanBrain because the
## Sling knockdown is a human's only (PlayerController._slide_connect);
## headless, there's no input for the rest of it to read.
class ScriptedBrain extends HumanBrain:
	var direction := Vector3.ZERO
	var pace := 0.0

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace

	# Nobody's hands are on it: a HumanBrain reads the real input, so a key the
	# lab uses (Space, R) would otherwise kick, tackle or mark for the actor.
	# Headless there is no input and these change nothing.
	func wants_kick() -> bool:
		return false

	func wants_kick_execute() -> bool:
		return false

	func kick_charge_override() -> float:
		return -1.0

	func wants_handball() -> bool:
		return false

	func wants_bounce() -> bool:
		return false

	func wants_tackle() -> bool:
		return false

	func wants_lunge_tackle() -> bool:
		return false

	func lunge_tackle_pending() -> bool:
		return false

	func wants_mark_safe() -> bool:
		return false

	func wants_mark_running() -> bool:
		return false

	func wants_mark_aggressive() -> bool:
		return false

	func wants_spoil() -> bool:
		return false

	func wants_smother() -> bool:
		return false

	func wants_hit_out() -> bool:
		return false

	func wants_fend() -> bool:
		return false

	func wants_fist() -> bool:
		return false

	func wants_kick_curve() -> bool:
		return false

	func wants_bump_stance() -> bool:
		return false

	func wants_shepherd() -> bool:
		return false

	func wants_goal_set_shot() -> bool:
		return false

	func hit_out_aim(_controller: PlayerController) -> Vector3:
		return Vector3.ZERO


## One scenario in the scene.
class Run extends RefCounted:
	var scenario: Scenario
	var base := Vector3.ZERO
	var carrier: PlayerController
	var tackler: PlayerController
	var from := Vector3.ZERO
	var contact := Vector3.ZERO
	var direction := Vector3.ZERO
	var telemetry := {}
	var hit_tick := -1
	var hit_time := 0.0

	func actors() -> Array[StringName]:
		var tags: Array[StringName] = [&"c"]
		if tackler != null:
			tags.append(&"t")
		return tags

	func player(tag: StringName) -> PlayerController:
		return carrier if tag == &"c" else tackler

	func outcome() -> Dictionary:
		return tackler.last_tackle if tackler != null else {}

	func summary() -> Dictionary:
		var out := {"event": String(scenario.event()), "label": scenario.label()}
		var tackle := outcome()
		if not tackle.is_empty():
			out["outcome"] = String(tackle.get("outcome", "-"))
			out["drive"] = snappedf(float(tackle.get("drive", NAN)), 0.1) if tackle.has("drive") else null
			out["b"] = snappedf(float(tackle.get("b", NAN)), 0.01) if tackle.has("b") else null
		for tag: StringName in actors():
			out[String(tag)] = (telemetry[tag] as BodyTelemetry).summary(maxi(hit_tick, 0), contact, direction)
		return out


var scenarios: Array[Scenario] = []
## false: report once after the watch window and stop; the batch tool quits.
## true: keep recording past it, for the lab.
var live := false
## Staged: start the run-in on the contact's own line, so the lab shows the
## approach where the camera is. A batch keeps the sweep's far-off start.
var staged := false
var build_floor := true
## A batch tool that wants the exit code itself sets this false.
var quit_on_finish := true
var keep_hulls := false
var keep_centres := false
var keep_poses := false
var runs: Array[Run] = []
var frame := 0

var _reported := false
## Scenarios count their run-in and watch in frames at 60 Hz; at another tick
## rate (the lab's 240 Hz reference) the same seconds are more frames.
var _scale := 1.0


## These two are process-wide switches for the lab's comparisons; put them back
## when the lab closes, so a match played afterwards in the same session isn't
## running without the taper and sampling limb motion for everyone.
func _exit_tree() -> void:
	PlayerAnimation.limb_sampling_always = false
	PlayerController.accel_taper_off = false


func _ready() -> void:
	# The other player is placed at the contact, so nobody is "near" before it.
	PlayerAnimation.limb_sampling_always = true
	PlayerController.accel_taper_off = true
	if scenarios.is_empty():
		return
	CharacterProfile.model_id = scenarios[0].model()
	PlayerAnimation.idle_life_enabled = false
	_scale = float(Engine.physics_ticks_per_second) / 60.0
	if build_floor:
		add_child(_build_floor())
	# LESSONS.md's same-frame construction race.
	for i in 3:
		var throwaway := PlayerScene.instantiate()
		add_child(throwaway)
		throwaway.queue_free()
	for i in scenarios.size():
		runs.append(_spawn(scenarios[i], Vector3((i - scenarios.size() * 0.5) * PAIR_SPACING, 0.0, 0.0)
			if scenarios.size() > 1 else Vector3.ZERO))


func _physics_process(_delta: float) -> void:
	if runs.is_empty():
		return
	frame += 1
	var run_in := _run_in()
	var end := run_in + roundi(runs[0].scenario.watch() * _scale)
	if frame > end and not live:
		_finish()
		return
	for run in runs:
		for tag: StringName in run.actors():
			(run.telemetry[tag] as BodyTelemetry).observe()
	if frame == run_in:
		for run in runs:
			_hit(run)
	elif frame == end + 1 and live and not _reported:
		_finish()


func _finish() -> void:
	if _reported:
		return
	_reported = true
	finished.emit(runs)
	if not live and quit_on_finish:
		get_tree().quit()


## The frame the contacts fire on.
func _run_in() -> int:
	return roundi(runs[0].scenario.run_in() * _scale)


## Public for the lab, which stops on the frame before it.
func hit_frame() -> int:
	return _run_in() if not runs.is_empty() else -1


func _build_floor() -> StaticBody3D:
	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	floor_body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	# Wide enough that nothing lands off the edge (LESSONS.md: judge a fall
	# on a floor that's really under it).
	box.size = Vector3(PAIR_SPACING * (scenarios.size() + 2), 1.0, 200.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	return floor_body


func _spawn(scenario: Scenario, base: Vector3) -> Run:
	var run := Run.new()
	run.scenario = scenario
	run.base = base
	run.contact = base
	var c := scenario.actor(&"carrier")
	var t := scenario.actor(&"tackler")
	var heading := Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(float(c.bearing)))
	run.from = heading.rotated(Vector3.UP, -deg_to_rad(float(t.from)))
	var poke := scenario.event() == &"poke"

	var carrier: PlayerController = PlayerScene.instantiate()
	carrier.team = Tuning.Team.HOME
	if float(c.mass) > 0.0:
		carrier.body_mass = float(c.mass)
	add_child(carrier)
	var carrier_brain := ScriptedBrain.new()
	carrier_brain.direction = heading if float(c.gait) > 0.0 else Vector3.ZERO
	carrier_brain.pace = float(c.gait)
	carrier.set_brain(carrier_brain)
	run.carrier = carrier

	var carrier_start := base + Vector3(0.0, 0.0, RUN_IN_Z)
	var tackler_start := base + Vector3(15.0, 0.0, RUN_IN_Z)
	if staged:
		carrier_start = base - heading * _approach(float(c.gait), roundi(scenario.run_in() * _scale))
	if not poke:
		var tackler: PlayerController = PlayerScene.instantiate()
		tackler.team = Tuning.Team.AWAY
		if float(t.mass) > 0.0:
			tackler.body_mass = float(t.mass)
		add_child(tackler)
		var tackler_brain := ScriptedBrain.new()
		tackler_brain.direction = -run.from
		tackler_brain.pace = float(t.gait)
		tackler.set_brain(tackler_brain)
		run.tackler = tackler
		if staged:
			tackler_start = base + run.from * (CONTACT_GAP + _approach(float(t.gait),
				roundi(scenario.run_in() * _scale)))
		tackler.global_position = tackler_start
		if staged:
			tackler.rotation.y = atan2(run.from.x, run.from.z)
	carrier.global_position = carrier_start
	if float(c.gait) <= 0.0 or staged:
		carrier.rotation.y = atan2(-heading.x, -heading.z)

	run.telemetry[&"c"] = BodyTelemetry.new(carrier, keep_hulls, keep_centres, keep_poses)
	if run.tackler != null:
		run.telemetry[&"t"] = BodyTelemetry.new(run.tackler, keep_hulls, keep_centres, keep_poses)
	return run


## How far a body running at `gait` has got in `frames` physics frames from
## standing, by the locomotion's own acceleration (PlayerController).
func _approach(gait: float, frames: int) -> float:
	var top := Tuning.speed_for_gait(gait)
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	var speed := 0.0
	var distance := 0.0
	for i in frames:
		speed = minf(speed + Tuning.ACCELERATION * dt, top)
		distance += speed * dt
	return distance


## Both players where they meet, still at the pace and stride they ran in at,
## then the real connect, before either moves this frame.
func _hit(run: Run) -> void:
	var sc := run.scenario
	var carrier := run.carrier
	var tackler := run.tackler
	run.hit_tick = frame - 1
	run.hit_time = float(frame - 1) / float(Engine.physics_ticks_per_second)
	carrier.global_position = run.contact
	# Fresh legs unless the case sets them: a tired body's muscles are weaker.
	carrier.stamina = float(sc.actor(&"carrier").stamina)
	if tackler != null:
		tackler.global_position = run.contact + run.from * CONTACT_GAP
		tackler.stamina = float(sc.actor(&"tackler").stamina)
	match sc.event():
		&"lunge":
			var impact := TackleBalance.resolve(tackler.global_position,
				tackler._tackle_velocity(carrier, Tuning.TACKLE_LUNGE_SPEED), tackler.body_mass,
				carrier.global_position, carrier.velocity, carrier.body_mass,
				Tuning.TACKLE_RAGDOLL_MIN_BALANCE_LOSS, -carrier.global_transform.basis.z)
			run.direction = impact.direction
			tackler.last_tackle = impact.duplicate()
			tackler._lunge_connect(carrier, impact, false)
		&"sling":
			var impact := TackleBalance.resolve(tackler.global_position,
				tackler._tackle_velocity(carrier, Tuning.TACKLE_SLIDE_STEP_SPEED), tackler.body_mass,
				carrier.global_position, carrier.velocity, carrier.body_mass, 0.0,
				-carrier.global_transform.basis.z)
			# Always the knockdown, whatever this hit's b would have been.
			impact.b = maxf(float(impact.b), Tuning.TACKLE_SLIDE_KNOCKDOWN_B)
			run.direction = impact.direction
			tackler.last_tackle = impact.duplicate()
			tackler._slide_connect(carrier, impact, false)
		&"bump":
			tackler._bump_dash_direction = -run.from
			run.direction = -run.from
			tackler._resolve_bump_contact(carrier, true)
		&"bump_miss":
			# A whiffed dash: nobody there. The tackler's own run line, well
			# clear of the carrier, at the dash's speed when it ran out.
			tackler.global_position = run.contact + Vector3(12.0, 0.0, 0.0)
			run.contact = tackler.global_position
			tackler._bump_dash_direction = -run.from
			tackler.velocity = -run.from * Tuning.BUMP_DASH_SPEED
			run.direction = -run.from
			tackler._resolve_bump_miss()
		&"poke":
			var poke: Dictionary = sc.actor(&"poke")
			# From `bearing` relative to the way the carrier runs, as the lab's
			# IMPACT FROM is: 0 = from in front, so the push goes along their heading.
			var heading := -carrier.global_transform.basis.z
			heading.y = 0.0
			var source := heading.rotated(Vector3.UP, -deg_to_rad(float(poke.bearing)))
			var impulse := -source * float(poke.impulse)
			run.direction = -source
			carrier.dev_poke(impulse, StringName(String(poke.bone)), source * Tuning.CONTACT_REACT_CHEST_RADIUS,
				float(poke.tone), bool(poke.fall))
	for tag: StringName in run.actors():
		var brain := run.player(tag).brain() as ScriptedBrain
		if brain != null:
			brain.direction = Vector3.ZERO
		# Placed at the contact: a velocity across that jump is not the body's.
		var telemetry := run.telemetry[tag] as BodyTelemetry
		telemetry.discontinuity()
		telemetry.note("contact", {"event": String(sc.event())})
	if run.tackler != null and run.outcome().has("b"):
		(run.telemetry[&"c"] as BodyTelemetry).note("tackle", {"b": float(run.outcome().b),
			"impulse": run.outcome().get("impulse", Vector3.ZERO)})
