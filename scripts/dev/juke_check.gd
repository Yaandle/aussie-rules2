extends Node3D

## Dev check for the carrier's juke and spin (2026-12-09, Tuning's "Juke and
## spin"). Real players on a floor: a carrier runs at a tackler and flicks the
## right stick at a chosen distance, and the check reads what the tackler's
## first attempt came to (PlayerController.last_tackle) and what happened to
## the carrier. Each move is run too early, in its window and too late, so the
## window is a number and not a hope.
##
## Cases:
##  - no flick: the tackle holds (the baseline everything else is read against),
##  - a juke in the window whiffs the tackler (slipped), who is stunned for it;
##    too early or too late it doesn't,
##  - a juke doesn't beat a tackler chasing from behind, or one on the side the
##    carrier cuts into; it does beat one on the side the carrier cuts away from,
##  - a spin in its window breaks the tackle (spun, not held) and the carrier
##    keeps the ball and keeps running; too early or too late it doesn't,
##  - the cut's heading and pace, the spin's side (away from the near
##    opponent) and the rig turning a full circle and coming back square,
##  - a flick ahead, or from a standstill, does nothing.
## Pass/fail is printed per case; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/juke_check.tscn --fixed-fps 60 --quit-after 6000

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

const RIGHT := Vector2(1.0, 0.0)    ## a flick right of the run (no camera: right is +X, ahead is -Z)
const LEFT := Vector2(-1.0, 0.0)
const BACK := Vector2(0.0, -1.0)
const AHEAD := Vector2(0.0, 1.0)
const TAIL_FRAMES := 45


class Carrier extends PlayerBrain:
	var direction := Vector3(0.0, 0.0, -1.0)
	var pace := 1.0
	var flick_now := Vector2.ZERO
	var handball_now := false

	func wants_handball() -> bool:
		if handball_now:
			handball_now = false
			return true
		return false

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace

	func evade_flick() -> Vector2:
		var flick := flick_now
		flick_now = Vector2.ZERO
		return flick


## A defender that closes on the carrier (or stands) and presses tackle inside
## the AI's own reach (AIBrain: TACKLE_RADIUS x 1.2).
class Tackler extends PlayerBrain:
	var target: PlayerController = null
	var charge := true
	var engage_gap := 28.0
	var pace := 1.0
	var _position := Vector3.ZERO

	func update(controller: PlayerController, _delta: float) -> void:
		_position = controller.global_position

	func _gap() -> float:
		if not is_instance_valid(target):
			return INF
		var flat := target.global_position - _position
		flat.y = 0.0
		return flat.length()

	func wish_direction(_controller: PlayerController) -> Vector3:
		if not charge or _gap() > engage_gap:
			return Vector3.ZERO
		var flat := target.global_position - _position
		flat.y = 0.0
		return flat.normalized() if flat.length_squared() > 0.0001 else Vector3.ZERO

	func gait() -> float:
		return pace

	func wants_tackle() -> bool:
		return _gap() <= Tuning.TACKLE_RADIUS * 1.2


var _failures := 0


func _ready() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 1.0, 200.0)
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

	# ── The juke against a tackler charging head-on (closing about 15 m/s) ──
	var head_on := {"tackler_at": Vector3(0.0, 0.0, -5.0), "charge": true}
	var base := await _run(head_on)
	_report("no flick: the tackle holds", base.attempt.get("held", false) and not base.attempt.get("slipped", false),
		base.line)
	for gap in [3.0, 4.0]:
		var c := head_on.duplicate()
		c.flick = RIGHT
		c.flick_gap = gap
		var r := await _run(c)
		var window_ok: bool = r.attempt.get("slipped", false) and r.attempt.get("missed", false) \
			and not r.attempt.get("held", true) and r.carrying and r.tackler_stun > 0.5
		_report("juke at %.1f m: the tackler whiffs and is stunned" % gap, window_ok, r.line)
	var left := head_on.duplicate()
	left.flick = LEFT
	left.flick_gap = 3.5
	var left_run := await _run(left)
	_report("juke the other way, at 3.5 m: the same",
		left_run.attempt.get("slipped", false) and left_run.carrying, left_run.line)
	var late := head_on.duplicate()
	late.flick = RIGHT
	late.flick_gap = 1.7
	var late_run := await _run(late)
	_report("juke too late (1.7 m): the tackle has already landed",
		not late_run.attempt.get("slipped", false) and late_run.attempt.get("held", false), late_run.line)
	var early := head_on.duplicate()
	early.flick = RIGHT
	early.flick_gap = 9.0
	var early_run := await _run(early)
	_report("juke too early (9 m): the window's over before the tackle",
		not early_run.attempt.get("slipped", false), early_run.line)

	# ── Where the tackler is ──
	var behind := {"tackler_at": Vector3(0.0, 0.0, 34.0), "charge": true, "carrier_pace": 0.7,
		"flick": RIGHT, "flick_gap": 2.6, "flick_min_speed": 3.0, "max_frames": 600}
	var behind_run := await _run(behind)
	_report("a tackler chasing from behind isn't slipped (and the flick did fire)",
		behind_run.into >= 0.0 and not behind_run.attempt.get("slipped", false), behind_run.line)
	await _case_slip_rule()

	# ── The spin ──
	for gap in [3.5, 5.0]:
		var c := head_on.duplicate()
		c.flick = BACK
		c.flick_gap = gap
		var r := await _run(c)
		var spun_ok: bool = r.attempt.get("spun", false) and not r.attempt.get("held", true) \
			and r.carrying and not r.ragdolled
		_report("spin at %.1f m: the tackle breaks, the carrier keeps the ball" % gap, spun_ok, r.line)
	var spin_early := head_on.duplicate()
	spin_early.flick = BACK
	spin_early.flick_gap = 10.0
	var spin_early_run := await _run(spin_early)
	_report("spin too early (10 m): not spun when the tackle lands",
		not spin_early_run.attempt.get("spun", false), spin_early_run.line)
	var spin_late := head_on.duplicate()
	spin_late.flick = BACK
	spin_late.flick_gap = 1.7
	var spin_late_run := await _run(spin_late)
	_report("spin too late (1.7 m): the tackle has already landed",
		not spin_late_run.attempt.get("spun", false) and spin_late_run.attempt.get("held", false), spin_late_run.line)

	# ── The move itself, with nobody to tackle ──
	var free_juke := await _run({"tackler_at": Vector3(60.0, 0.0, 0.0), "charge": false,
		"flick": RIGHT, "flick_gap": INF, "flick_at_frame": 150, "max_frames": 230})
	var turned: float = rad_to_deg(free_juke.run_heading.angle_to(free_juke.after_heading))
	var ended: float = rad_to_deg(free_juke.run_heading.angle_to(free_juke.end_heading))
	if Tuning.JUKE_SIDESTEP:
		# The side step: the body goes across by about JUKE_STEP_LATERAL and carries on
		# straight, never turning to face the cut.
		_report("juke: the side step carries the body JUKE_STEP_LATERAL across, to the right",
			absf(free_juke.across - Tuning.JUKE_STEP_LATERAL) < 0.4 and free_juke.across > 0.0,
			"across %.2f m (want about %.2f)" % [free_juke.across, Tuning.JUKE_STEP_LATERAL])
		_report("juke: the body stays square (the facing never turns to the cut) and the run carries on straight",
			free_juke.max_face_dev < 6.0 and ended < 8.0 and free_juke.end_face_dev < 6.0,
			"facing off the run by %.1f deg at most, run heading %.1f deg off the original once it is over" % [free_juke.max_face_dev, ended])
	else:
		_report("juke: the run turns about EVADE_ANGLE_DEG onto the cut",
			absf(turned - Tuning.EVADE_ANGLE_DEG) < 12.0 and free_juke.after_heading.x > 0.0,
			"turned %.0f deg (want about %.0f), pace %.1f -> %.1f m/s" % [turned, Tuning.EVADE_ANGLE_DEG,
			free_juke.run_speed, free_juke.min_speed_after])
	_report("juke: the pace keeps about EVADE_SPEED_KEEP",
		free_juke.min_speed_after >= free_juke.run_speed * (Tuning.EVADE_SPEED_KEEP - 0.12),
		"%.1f of %.1f m/s" % [free_juke.min_speed_after, free_juke.run_speed])
	var free_spin := await _run({"tackler_at": Vector3(60.0, 0.0, 0.0), "charge": false,
		"flick": BACK, "flick_gap": INF, "flick_at_frame": 150, "max_frames": 300})
	_report("spin: the rig turns a full circle and comes back square",
		absf(absf(free_spin.rig_winding) - TAU) < 0.6 and absf(wrapf(free_spin.rig_end, -PI, PI)) < 0.05,
		"wound %.2f rad (want %.2f), ends at %.3f rad" % [free_spin.rig_winding, TAU, free_spin.rig_end])
	_report("spin: the pace dips to about SPIN_SPEED_KEEP and the run carries on",
		free_spin.min_speed_after <= free_spin.run_speed * (Tuning.SPIN_SPEED_KEEP + 0.15)
		and free_spin.end_speed > free_spin.run_speed * 0.8,
		"%.1f of %.1f m/s, back to %.1f" % [free_spin.min_speed_after, free_spin.run_speed, free_spin.end_speed])
	# A near opponent standing left of the line: the spin goes right (negative).
	# (Fired at 5 m: SPIN_AWAY_RANGE is 6, and the opponent must be inside it.)
	var spin_right := await _run({"tackler_at": Vector3(-2.5, 0.0, -2.0), "charge": false,
		"flick": BACK, "flick_gap": 5.0, "max_frames": 330})
	var spin_left := await _run({"tackler_at": Vector3(2.5, 0.0, -2.0), "charge": false,
		"flick": BACK, "flick_gap": 5.0, "max_frames": 330})
	_report("spin goes away from the near opponent",
		spin_right.rig_winding < -3.0 and spin_left.rig_winding > 3.0,
		"opponent on the left: wound %.2f, on the right: %.2f" % [spin_right.rig_winding, spin_left.rig_winding])

	await _case_disposal()

	# ── Things that must do nothing ──
	var ahead := await _run({"tackler_at": Vector3(60.0, 0.0, 0.0), "charge": false,
		"flick": AHEAD, "flick_gap": INF, "flick_at_frame": 150, "max_frames": 200})
	_report("a flick ahead does nothing", not ahead.ever_evading and not ahead.ever_spinning, ahead.line)
	var standing := await _run({"tackler_at": Vector3(60.0, 0.0, 0.0), "charge": false,
		"flick": RIGHT, "flick_gap": INF, "flick_at_frame": 20, "carrier_pace": 0.0, "max_frames": 90})
	_report("a flick from a standstill does nothing", not standing.ever_evading and not standing.ever_spinning,
		standing.line)

	print("juke_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


## One run. `c`: tackler_at (world), charge, carrier_pace, flick (Vector2),
## flick_gap (the carrier-tackler distance the flick fires inside) or
## flick_at_frame, max_frames. The carrier starts at (0, 0, 30) running -Z.
func _run(c: Dictionary) -> Dictionary:
	var made := await _make_carrier(Vector3(0.0, 0.0, 30.0))
	var carrier: PlayerController = made[0]
	var brain: Carrier = made[1]
	var ball: Node3D = made[2]
	brain.pace = float(c.get("carrier_pace", 1.0))
	var tackler: PlayerController = PlayerScene.instantiate()
	tackler.team = Tuning.Team.AWAY
	add_child(tackler)
	var t_brain := Tackler.new()
	t_brain.target = carrier
	t_brain.charge = bool(c.get("charge", true))
	tackler.set_brain(t_brain)
	tackler.global_position = c.get("tackler_at", Vector3(0.0, 0.0, -5.0))
	var anim := _find_anim(carrier)

	var flick: Vector2 = c.get("flick", Vector2.ZERO)
	var flick_gap: float = c.get("flick_gap", 0.0)
	var flick_at_frame: int = c.get("flick_at_frame", -1)
	var max_frames: int = c.get("max_frames", 420)
	var out := {
		"attempt": {}, "carrying": true, "ragdolled": false, "tackler_stun": 0.0,
		"ever_evading": false, "ever_spinning": false, "run_speed": 0.0, "min_speed_after": INF,
		"end_speed": 0.0, "run_heading": Vector3.ZERO, "after_heading": Vector3.ZERO, "end_heading": Vector3.ZERO,
		"rig_winding": 0.0, "rig_end": 0.0, "into": -1.0,
		"start_pos": Vector3.ZERO, "across": 0.0, "max_face_dev": 0.0, "end_face_dev": 0.0,
	}
	var face_run := 0.0
	var flicked := -1
	var attempt_frame := -1
	var last_yaw := 0.0
	var closest := INF
	for f in max_frames:
		await get_tree().physics_frame
		var gap := (tackler.global_position - carrier.global_position) * Vector3(1, 0, 1)
		closest = minf(closest, gap.length())
		var fire := false
		if flicked < 0 and flick != Vector2.ZERO:
			if flick_at_frame >= 0:
				fire = f >= flick_at_frame
			else:
				fire = gap.length() <= flick_gap and carrier.speed() >= float(c.get("flick_min_speed", 6.0))
		if fire:
			brain.flick_now = flick
			flicked = f
			out.run_speed = carrier.speed()
			out.start_pos = carrier.global_position
			face_run = carrier.rotation.y
			out.run_heading = Vector3(carrier.velocity.x, 0.0, carrier.velocity.z).normalized() \
				if carrier.speed() > 0.5 else Vector3(0.0, 0.0, -1.0)
		if carrier.is_evading():
			out.ever_evading = true
		if carrier.is_spinning():
			out.ever_spinning = true
		if flicked >= 0:
			# How far the body has gone across the run's own line, and whether it ever
			# turned its facing away from the run (the side step stays square).
			if f <= flicked + 30:
				out.across = (carrier.global_position - out.start_pos).dot(out.run_heading.cross(Vector3.UP))
				out.max_face_dev = maxf(out.max_face_dev, absf(rad_to_deg(angle_difference(face_run, carrier.rotation.y))))
				out.end_face_dev = absf(rad_to_deg(angle_difference(face_run, carrier.rotation.y)))
			if f > flicked + 2:
				out.min_speed_after = minf(out.min_speed_after, carrier.speed())
			# The cut's heading is read once the swing is done (EVADE_DURATION is 0.3 s).
			if f == flicked + 14 and carrier.speed() > 0.5:
				out.after_heading = Vector3(carrier.velocity.x, 0.0, carrier.velocity.z).normalized()
			# ...and again once the step is over (0.3 s plus the run settling).
			if f == flicked + 30 and carrier.speed() > 0.5:
				out.end_heading = Vector3(carrier.velocity.x, 0.0, carrier.velocity.z).normalized()
		if anim != null:
			var yaw: float = anim.spin_yaw_applied()
			out.rig_winding += wrapf(yaw - last_yaw, -PI, PI)
			last_yaw = yaw
			out.rig_end = yaw
		if attempt_frame < 0 and not tackler.last_tackle.is_empty():
			out.attempt = tackler.last_tackle.duplicate()
			attempt_frame = f
			if flicked >= 0:
				out.into = float(f - flicked) / 60.0
		# Stop a little after the first attempt (or at the end of the budget).
		# A contest (TackleContest) says held or broken when it ends, not on contact.
		if attempt_frame >= 0 and f >= attempt_frame + TAIL_FRAMES \
				and tackler.last_tackle.get("resolved", true):
			break
	if out.attempt.get("contest", false):
		out.attempt = tackler.last_tackle.duplicate()
	out.carrying = carrier.is_carrying()
	out.ragdolled = carrier.is_ragdolled()
	out.end_speed = carrier.speed()
	out.tackler_stun = float(tackler.get("_stun_timer"))
	var flick_text := "none"
	if flicked >= 0:
		flick_text = ("%.2f s before contact" % float(out.into)) if out.into >= 0.0 else "no contact"
	out.line = "flick %s | attempt held=%s missed=%s slipped=%s spun=%s | carrier carrying=%s ragdolled=%s, tackler stun %.2f, closest %.2f m" % [
		flick_text, str(out.attempt.get("held", "-")), str(out.attempt.get("missed", "-")),
		str(out.attempt.get("slipped", "-")), str(out.attempt.get("spun", "-")),
		str(out.carrying), str(out.ragdolled), out.tackler_stun, closest]
	carrier.queue_free()
	tackler.queue_free()
	ball.queue_free()
	await get_tree().physics_frame
	return out


## The slip rule on its own (PlayerController.evade_slips): a carrier mid-cut
## (to the right) and a probe tackler put where the question is asked. A cut
## takes the carrier out of reach of anyone it's cut away from, so a real
## chase almost never reaches contact on the far side inside the window; the
## rule is asked directly instead of waiting for one.
func _case_slip_rule() -> void:
	var made := await _make_carrier(Vector3(0.0, 0.0, 30.0))
	var carrier: PlayerController = made[0]
	var brain: Carrier = made[1]
	var probe: PlayerController = PlayerScene.instantiate()
	probe.team = Tuning.Team.AWAY
	add_child(probe)
	probe.global_position = Vector3(60.0, 0.0, 0.0)
	var asked := {
		"ahead": Vector3(0.0, 0.0, -1.5),
		"behind": Vector3(0.0, 0.0, 1.5),
		"on the cut side": Vector3(1.5, 0.0, 0.0),
		"away from the cut": Vector3(-1.5, 0.0, 0.0),
		"ahead, cut side": Vector3(1.0, 0.0, -1.0),
		"ahead, away side": Vector3(-1.0, 0.0, -1.0),
		"behind, away side": Vector3(-1.0, 0.0, 1.0),
	}
	var expected := {
		"ahead": true, "behind": false, "on the cut side": false, "away from the cut": true,
		"ahead, cut side": false, "ahead, away side": true, "behind, away side": false,
	}
	var flicked := -1
	for f in 140:
		await get_tree().physics_frame
		if f == 100:
			brain.flick_now = RIGHT
			flicked = f
		if flicked < 0:
			continue
		var since := f - flicked
		# Mid-cut (about 0.1 s in): every position asked.
		if since == 6:
			var wrong := []
			for key in asked:
				probe.global_position = carrier.global_position + asked[key]
				if carrier.evade_slips(probe) != expected[key]:
					wrong.append(key)
			_report("slip rule by where the tackler is (cut right)", wrong.is_empty() and carrier.is_evading(),
				"wrong: %s" % str(wrong) if not wrong.is_empty() else "all %d positions as expected" % asked.size())
		# Before the window opens, and after it shuts, nothing slips.
		if since == 1:
			probe.global_position = carrier.global_position + asked["ahead"]
			_report("slip rule: not before EVADE_SLIP_FROM", not carrier.evade_slips(probe),
				"asked %.3f s in" % (since / 60.0))
		if since == 20:
			probe.global_position = carrier.global_position + asked["ahead"]
			_report("slip rule: not after EVADE_SLIP_TO", not carrier.evade_slips(probe),
				"asked %.3f s in" % (since / 60.0))
	carrier.queue_free()
	probe.queue_free()
	(made[2] as Node).queue_free()
	await get_tree().physics_frame


## A disposal out of a move: the juke (and the spin) end the frame the
## handball begins, and the ball goes.
func _case_disposal() -> void:
	for move in [{"name": "juke", "flick": RIGHT}, {"name": "spin", "flick": BACK}]:
		var made := await _make_carrier(Vector3(0.0, 0.0, 30.0))
		var carrier: PlayerController = made[0]
		var brain: Carrier = made[1]
		var flicked := -1
		var moving_at_press := false
		var still_moving_after := false
		var released := false
		for f in 200:
			await get_tree().physics_frame
			if f == 100:
				brain.flick_now = move.flick
				flicked = f
			if flicked >= 0 and f == flicked + 12:
				moving_at_press = carrier.is_evading() or carrier.is_spinning()
				brain.handball_now = true
			if flicked >= 0 and f >= flicked + 16 and f <= flicked + 40:
				still_moving_after = still_moving_after or carrier.is_evading() or carrier.is_spinning()
			if flicked >= 0 and f >= flicked + 60 and not carrier.is_carrying():
				released = true
		_report("%s: a handball out of it ends the move and the ball goes" % move.name,
			moving_at_press and not still_moving_after and released,
			"move live at the press %s, still live after %s, ball released %s" % [moving_at_press, still_moving_after, released])
		carrier.queue_free()
		(made[2] as Node).queue_free()
		await get_tree().physics_frame


func _make_carrier(at: Vector3) -> Array:
	var carrier: PlayerController = PlayerScene.instantiate()
	carrier.team = Tuning.Team.HOME
	add_child(carrier)
	var brain := Carrier.new()
	carrier.set_brain(brain)
	carrier.global_position = at
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = at + Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	carrier.give_possession(ball)
	return [carrier, brain, ball]


func _find_anim(player: PlayerController) -> Node:
	for child in player.get_children():
		if child.has_method(&"spin_yaw_applied"):
			return child
	return null


func _report(name: String, ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
	print("  [%s] %s: %s" % ["ok" if ok else "FAIL", name, detail])
