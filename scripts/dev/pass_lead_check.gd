extends Node3D

## Dev check for lead passes (2026-12-09, PassLead). The maths first, then the
## real thing on real players: a carrier disposes of the ball to a teammate
## who is running across his front, and the check measures how close the ball
## comes to the receiver's chest on its way (the closest approach, metres) and
## whether the receiver gathers it. Each disposal is run with the assist off,
## with it on but aimed at where the receiver stands (the old kick assist),
## and with the lead, so what the lead buys is a number.
##
## Cases:
##  - a human handball from a neutral stick (the carrier faces the pass line),
##  - a charged handball (X held): a tap against a full hold, how far each goes
##    and which teammate each finds,
##  - a human kick in stance on a gamepad (the kick assist),
##  - an AI handball (request_handball_to) and an AI kick (a pass pick),
##    with AIBrain.pass_lead off and on.
## A case's result is a closest approach, so it is a measure of the AIM; the
## catch itself (reach, timing) is the controller's, unchanged.
##
## Pass/fail is printed; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/pass_lead_check.tscn --fixed-fps 60 --quit-after 4000

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

const RUN_UP_FRAMES := 60       ## the receiver gets to speed before the press
const WATCH_FRAMES := 300       ## 5 s after the press
const RECEIVER_PACE := 0.7      ## gait: a jog (4.8 m/s)
const CHEST := Vector3(0.0, 1.3, 0.0)
const HANDS_HEIGHT := 2.4       ## m: a kick coming down through this is catchable


class ScriptedHuman extends HumanBrain:
	var direction := Vector3.ZERO
	var stance := false
	var charge := -1.0
	var execute_now := false
	var handball_now := false
	var hold := -1.0   ## >= 0: a charged handball, X let go after this many seconds
	var _held := 0

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return 0.0

	func charges_handball() -> bool:
		return hold >= 0.0

	func handball_held() -> bool:
		_held += 1
		return float(_held) / 60.0 <= hold

	func wants_kick() -> bool:
		return stance

	func wants_kick_execute() -> bool:
		if execute_now:
			execute_now = false
			return true
		return false

	func kick_charge_override() -> float:
		return charge

	func wants_handball() -> bool:
		if handball_now:
			handball_now = false
			return true
		return false

	func wants_bounce() -> bool:
		return false


class Runner extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace


var _failures := 0
var _gatherer: Node3D = null


func _ready() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(160.0, 1.0, 160.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	# LESSONS.md's same-frame construction race.
	for i in 3:
		var throwaway := PlayerScene.instantiate()
		add_child(throwaway)
		throwaway.queue_free()
	await get_tree().physics_frame

	_maths()
	await _human_handball()
	await _charged_handball()
	await _human_kick()
	await _ai_handball()
	await _ai_kick()

	PassLead.lead_enabled = Tuning.PASS_LEAD_ENABLED
	PassLead.handball_blend = Tuning.PASS_ASSIST_HANDBALL_BLEND
	AIBrain.pass_lead = Tuning.AI_PASS_LEAD
	InputManager.device = InputManager.Device.KEYBOARD
	print("pass_lead_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _report(name: String, ok: bool, detail: String) -> void:
	print("%s  %s  (%s)" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		_failures += 1


# ── The maths ────────────────────────────────────────────────────────

func _maths() -> void:
	PassLead.lead_enabled = true
	var flat := func(d: float) -> float: return d / 15.0   # a 15 m/s ball, no delay
	var from := Vector3.ZERO
	# Standing: the point is the receiver.
	var p := PassLead.lead_point(from, Vector3(0.0, 0.0, -15.0), Vector3.ZERO, flat)
	_report("a standing receiver is aimed at where he stands", p.distance_to(Vector3(0.0, 0.0, -15.0)) < 0.01,
		"%s" % p)
	# Crossing at 5 m/s, 15 m out: the ball takes ~1 s (a bit more as the point moves out).
	p = PassLead.lead_point(from, Vector3(-10.0, 0.0, -15.0), Vector3(5.0, 0.0, 0.0), flat)
	var lead := p.x - (-10.0)
	_report("a crosser is led by his speed times the flight", lead > 5.0 and lead < 7.5, "lead %.2f m" % lead)
	# The delay adds to the flight.
	var with_delay := PassLead.lead_point(from, Vector3(-10.0, 0.0, -15.0), Vector3(5.0, 0.0, 0.0), flat, 0.5)
	_report("a release delay leads further", with_delay.x > p.x + 2.0, "%.2f m vs %.2f m" % [with_delay.x - (-10.0), lead])
	# The cap.
	p = PassLead.lead_point(from, Vector3(0.0, 0.0, -15.0), Vector3(30.0, 0.0, 0.0), flat, 3.0)
	_report("the lead is capped", Vector2(p.x, p.z + 15.0).length() <= Tuning.PASS_LEAD_MAX_DISTANCE + 0.01,
		"%.2f m" % Vector2(p.x, p.z + 15.0).length())
	# Switched off: where he stands.
	PassLead.lead_enabled = false
	p = PassLead.lead_point(from, Vector3(-10.0, 0.0, -15.0), Vector3(5.0, 0.0, 0.0), flat)
	_report("lead off aims at where he stands", p.distance_to(Vector3(-10.0, 0.0, -15.0)) < 0.01, "%s" % p)
	PassLead.lead_enabled = true
	# Handball and kick times agree with the models.
	var t := PassLead.handball_time(15.0, Vector3.FORWARD, Vector3.ZERO)
	_report("a 15 m handball takes about a second", t > 0.9 and t < 1.2, "%.2f s" % t)
	var points: Array[Vector3] = []
	for i in 40:
		points.append(Vector3(0.0, 0.0, -float(i + 1) * 0.05 * 20.0))   # 20 m/s along -Z
	var kt := PassLead.kick_time(points, Vector3.ZERO, 10.0)
	_report("kick_time reads the flight at a distance", absf(kt - 0.5) < 0.02, "%.3f s for 10 m at 20 m/s" % kt)
	_report("kick_time past the end is the whole flight",
		absf(PassLead.kick_time(points, Vector3.ZERO, 500.0) - 40.0 * KickTrajectory.SIM_STEP_TIME) < 0.001, "")


# ── Real players ─────────────────────────────────────────────────────

## A carrier at the origin facing -Z with the ball, and a teammate who runs
## +X at a jog. The receiver is moved to `receiver_at` on the frame before
## the press (his speed carries on) so every case starts the same.
func _stage(carrier_brain: PlayerBrain, receiver_at: Vector3, run_dir: Vector3) -> Dictionary:
	var carrier: PlayerController = PlayerScene.instantiate()
	carrier.team = Tuning.Team.HOME
	add_child(carrier)
	carrier.set_brain(carrier_brain)
	carrier.global_position = Vector3.ZERO
	var receiver: PlayerController = PlayerScene.instantiate()
	receiver.team = Tuning.Team.HOME
	add_child(receiver)
	var runner := Runner.new()
	runner.direction = run_dir
	runner.pace = RECEIVER_PACE
	receiver.set_brain(runner)
	receiver.global_position = receiver_at - run_dir * 20.0
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	carrier.give_possession(ball)
	ball.gathered.connect(func(by: Node3D) -> void: _gatherer = by)
	for f in RUN_UP_FRAMES:
		await get_tree().physics_frame
	receiver.global_position = receiver_at
	await get_tree().physics_frame
	return {"carrier": carrier, "receiver": receiver, "ball": ball}


## Runs the watch window and returns {closest, gathered}.
func _watch(staged: Dictionary) -> Dictionary:
	var receiver: PlayerController = staged.receiver
	var ball: Ball = staged.ball
	var carrier: PlayerController = staged.carrier
	_gatherer = null
	var closest := INF
	var at_hands := INF   # flat miss where the ball first comes down through hand height
	var released := false
	for f in WATCH_FRAMES:
		await get_tree().physics_frame
		if not is_instance_valid(ball) or not is_instance_valid(receiver):
			break
		if not carrier.is_carrying():
			released = true
		if released:
			closest = minf(closest, ball.global_position.distance_to(receiver.global_position + CHEST))
			if at_hands == INF and ball.global_position.y < HANDS_HEIGHT and ball.linear_velocity.y < 0.0:
				at_hands = Vector2(ball.global_position.x - receiver.global_position.x,
					ball.global_position.z - receiver.global_position.z).length()
		if _gatherer == receiver:
			break
	var out := {"closest": closest, "at_hands": at_hands, "gathered": _gatherer == receiver,
		"released": released}
	for key: String in ["carrier", "receiver", "ball"]:
		(staged[key] as Node).queue_free()
	await get_tree().physics_frame
	return out


## X held: a tap goes short, a full hold goes far, and the assist finds the
## teammate at the distance the power asks for.
func _charged_handball() -> void:
	PassLead.handball_blend = Tuning.PASS_ASSIST_HANDBALL_BLEND
	PassLead.lead_enabled = true
	var carry := {}
	for hold: float in [0.05, 0.33, 1.0]:
		var brain := ScriptedHuman.new()
		brain.hold = hold
		var staged := await _stage(brain, Vector3(30.0, 0.0, 30.0), Vector3.ZERO)
		brain.handball_now = true
		carry[hold] = await _carry(staged)
		print("  charged handball, held %.2f s: first bounce %.1f m" % [hold, carry[hold]])
	_report("a tap handball is short", float(carry[0.05]) > 3.0 and float(carry[0.05]) < 9.0,
		"%.1f m" % carry[0.05])
	_report("a full hold is a far handball", float(carry[1.0]) > 15.0 and float(carry[1.0]) < 26.0,
		"%.1f m" % carry[1.0])
	_report("a half hold is between them",
		float(carry[0.33]) > float(carry[0.05]) + 2.0 and float(carry[0.33]) < float(carry[1.0]) - 2.0,
		"%.1f m" % carry[0.33])
	for row: Array in [["tap finds the man at 6 m", 0.05, 6.0], ["full hold finds the man at 18 m", 1.0, 18.0]]:
		var brain := ScriptedHuman.new()
		brain.hold = row[1]
		var staged := await _stage(brain, Vector3(0.0, 0.0, -float(row[2])), Vector3.ZERO)
		brain.handball_now = true
		var r := await _watch(staged)
		_report(row[0], r.gathered or r.closest < 1.2, "closest %.2f m, gathered %s" % [r.closest, r.gathered])


## Flat distance from the spot of the press to the ball's first bounce.
func _carry(staged: Dictionary) -> float:
	var carrier: PlayerController = staged.carrier
	var ball: Ball = staged.ball
	var from := carrier.global_position
	var out := 0.0
	for f in WATCH_FRAMES:
		await get_tree().physics_frame
		if not carrier.is_carrying() and ball.global_position.y < 0.25:
			out = Vector2(ball.global_position.x - from.x, ball.global_position.z - from.z).length()
			break
	for key: String in ["carrier", "receiver", "ball"]:
		(staged[key] as Node).queue_free()
	await get_tree().physics_frame
	return out


func _human_handball() -> void:
	var rows := {}
	for mode: String in ["no assist", "assist, aimed at him", "assist with the lead"]:
		PassLead.handball_blend = 0.0 if mode == "no assist" else Tuning.PASS_ASSIST_HANDBALL_BLEND
		PassLead.lead_enabled = mode == "assist with the lead"
		var brain := ScriptedHuman.new()
		# Neutral stick: the carrier faces -Z, 14 m up the pass line.
		var staged := await _stage(brain, Vector3(-9.0, 0.0, -14.0), Vector3(1.0, 0.0, 0.0))
		brain.handball_now = true
		var r := await _watch(staged)
		rows[mode] = r
		print("  human handball, %-22s closest %5.2f m  gathered %s" % [mode, r.closest, r.gathered])
	var lead: Dictionary = rows["assist with the lead"]
	_report("human handball: the lead gets the ball to a crosser",
		lead.closest < 2.0 and lead.closest < float((rows["no assist"] as Dictionary).closest),
		"%.2f m against %.2f m unassisted" % [lead.closest, (rows["no assist"] as Dictionary).closest])
	_report("human handball: the lead beats aiming at where he stands",
		lead.closest < float((rows["assist, aimed at him"] as Dictionary).closest),
		"%.2f m against %.2f m" % [lead.closest, (rows["assist, aimed at him"] as Dictionary).closest])


func _human_kick() -> void:
	InputManager.device = InputManager.Device.GAMEPAD
	var rows := {}
	for mode: String in ["no assist", "assist, aimed at him", "assist with the lead"]:
		PassLead.lead_enabled = mode == "assist with the lead"
		var brain := ScriptedHuman.new()
		var staged := await _stage(brain, Vector3(-10.0, 0.0, -24.0), Vector3(1.0, 0.0, 0.0))
		# The power a player would pick off the aiming line: the charge that
		# lands the ball about where the receiver is going to be (the assist
		# aims the kick, it doesn't set the power).
		brain.charge = (staged.carrier as PlayerController).charge_for_distance(24.5)
		brain.stance = true
		for f in 40:   # let the assist turn the aim while the stance holds
			await get_tree().physics_frame
		brain.execute_now = true
		var r := await _watch(staged)
		rows[mode] = r
		print("  human kick,     %-22s closest %5.2f m  miss at hands %5.2f m  gathered %s" % [mode, r.closest, r.at_hands, r.gathered])
	InputManager.device = InputManager.Device.KEYBOARD
	var lead: Dictionary = rows["assist with the lead"]
	_report("human kick: the lead brings the ball to a crosser",
		lead.closest < 2.5 and lead.closest < float((rows["no assist"] as Dictionary).closest),
		"%.2f m against %.2f m unassisted, gathered %s" % [lead.closest, (rows["no assist"] as Dictionary).closest, lead.gathered])
	_report("human kick: the lead beats aiming at where he stands",
		lead.closest < float((rows["assist, aimed at him"] as Dictionary).closest),
		"%.2f m against %.2f m" % [lead.closest, (rows["assist, aimed at him"] as Dictionary).closest])


func _ai_handball() -> void:
	var rows := {}
	for lead_on: bool in [false, true]:
		AIBrain.pass_lead = lead_on
		PassLead.lead_enabled = lead_on
		var brain := AIBrain.new()
		var staged := await _stage(brain, Vector3(-9.0, 0.0, -14.0), Vector3(1.0, 0.0, 0.0))
		brain.ball = staged.ball
		brain.attack_direction = -1.0
		brain.request_handball_to(staged.receiver)
		var r := await _watch(staged)
		rows[lead_on] = r
		print("  AI handball,    lead %-17s closest %5.2f m  gathered %s" % [lead_on, r.closest, r.gathered])
	_report("AI handball: the lead gets the ball to a crosser",
		float((rows[true] as Dictionary).closest) < 2.0
			and float((rows[true] as Dictionary).closest) < float((rows[false] as Dictionary).closest),
		"%.2f m against %.2f m" % [(rows[true] as Dictionary).closest, (rows[false] as Dictionary).closest])


func _ai_kick() -> void:
	var rows := {}
	for lead_on: bool in [false, true]:
		AIBrain.pass_lead = lead_on
		PassLead.lead_enabled = lead_on
		var brain := AIBrain.new()
		var staged := await _stage(brain, Vector3(-10.0, 0.0, -24.0), Vector3(1.0, 0.0, 0.0))
		brain.ball = staged.ball
		brain.attack_direction = -1.0
		brain._pass_to(staged.receiver, true)
		var r := await _watch(staged)
		rows[lead_on] = r
		print("  AI kick,        lead %-17s closest %5.2f m  miss at hands %5.2f m  gathered %s" % [lead_on, r.closest, r.at_hands, r.gathered])
	_report("AI kick: the lead brings the ball to a crosser",
		float((rows[true] as Dictionary).closest) < 2.5
			and float((rows[true] as Dictionary).closest) < float((rows[false] as Dictionary).closest),
		"%.2f m against %.2f m" % [(rows[true] as Dictionary).closest, (rows[false] as Dictionary).closest])
