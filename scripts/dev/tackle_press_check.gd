extends Node3D

## Dev check for the human's tackle press (2026-12-17, playtest: "the player I
## control just doesn't tackle when I press"). Real players on a floor; the
## tackler has a real HumanBrain, and the press is a real button press
## (Input.action_press on every action the pad button is bound to, as a
## controller does), so it goes through InputManager's buffer exactly as play
## does. Only the stick is scripted (the brain below steers and faces).
##
## Each case presses B (the Slide) or X (the Lunge) once, a short tap
## (PRESS_FRAMES), at a set gap to a carrier, sometimes while the tackler is
## blocked (stunned) for a while, and reads what the press came to:
##   commit  the frames from the press to the tackler doing something with it
##           (a dive, a lunge dash, a tackle, a bump),
##   contact the frames from the press to the tackle resolving (last_tackle),
##   outcome held / broke / missed / bump / foul / none.
## A press is SWALLOWED when nothing at all came of it although the carrier
## was in reach for it (B: TACKLE_SLIDE_DIVE_RANGE, X: TACKLE_LUNGE_REACH) at
## some point in the TACKLE_PRESS_BUFFER after the press could act (at once, or
## when a block no longer than TACKLE_PRESS_BLOCK_HOLD ran out): the case the
## playtest describes. Those are what this check fails on. A press that came to
## nothing but whose carrier only reached TACKLE_RADIUS later than that is
## counted as EARLY (pressed too soon), for the record, and doesn't fail.
##
##   Godot_console.exe --headless --path . res://scenes/dev/tackle_press_check.tscn --fixed-fps 60 --quit-after 30000
##   ... -- --report    every case's line, not only the swallowed ones
##   ... -- --no-fail   exit 0 whatever (to record a "before")

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

const PAD_B := 1
const PAD_X := 2
## A quick tap (~83 ms), the short end of a real one.
const PRESS_FRAMES := 5
## How long after a press it still counts as that press's tackle.
const RESPOND_WINDOW := 0.6   # s
const FPS := 60.0


## The carrier: runs `direction` at `pace`, or stands.
class Runner extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace


## The human: a real HumanBrain (so every press reads through InputManager),
## steered by script. `mode` "close" runs at the target, "hold" stands, "line"
## runs `direction`. It faces the target throughout, as a player watching the
## carrier does.
class Pad extends HumanBrain:
	var target: PlayerController = null
	var mode := "close"
	var direction := Vector3.ZERO
	var pace := 0.7
	var _me: PlayerController = null

	func update(controller: PlayerController, _delta: float) -> void:
		_me = controller

	func _to_target() -> Vector3:
		if _me == null or not is_instance_valid(target):
			return Vector3.ZERO
		var flat := target.global_position - _me.global_position
		flat.y = 0.0
		return flat.normalized() if flat.length_squared() > 0.0001 else Vector3.ZERO

	func wish_direction(_controller: PlayerController) -> Vector3:
		match mode:
			"close":
				return _to_target()
			"line":
				return direction
		return Vector3.ZERO

	func gait() -> float:
		return 0.0 if mode == "hold" else pace

	func look_direction(_controller: PlayerController) -> Vector3:
		return _to_target()


var _report_all := false
var _no_fail := false
var _rows: Array = []


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg == "--report":
			_report_all = true
		elif arg == "--no-fail":
			_no_fail = true
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(300.0, 1.0, 300.0)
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

	# Geometries: [name, carrier start, carrier run, carrier pace, tackler start, tackler mode, tackler pace].
	# The carrier runs -Z from z = 30 unless it stands; the tackler waits up the line.
	var geometries := [
		["head-on jog", Vector3(0, 0, 30), Vector3(0, 0, -1), 0.7, Vector3(0, 0, 0), "close", 0.7],
		["head-on sprint", Vector3(0, 0, 30), Vector3(0, 0, -1), 1.0, Vector3(0, 0, 0), "hold", 0.0],
		["crossing", Vector3(-20, 0, 0.8), Vector3(1, 0, 0), 0.7, Vector3(0, 0, -2.5), "close", 0.7],
		["chase", Vector3(0, 0, 10), Vector3(0, 0, -1), 0.6, Vector3(0, 0, 18), "close", 1.0],
		["standing carrier", Vector3(0, 0, 0), Vector3.ZERO, 0.0, Vector3(0, 0, 12), "close", 0.6],
	]
	var gaps := [1.0, 1.6, 2.2, 2.8, 3.4, 4.2]
	for g: Array in geometries:
		for button in [PAD_B, PAD_X]:
			for gap: float in gaps:
				await _case(g, button, gap, 0.0)
	# Pressed while blocked (a stun still running at the press, as after a
	# bump, a fend or a missed tackle), at a gap the press would land from.
	for g: Array in [geometries[0], geometries[2], geometries[4]]:
		for button in [PAD_B, PAD_X]:
			for block in [0.1, 0.2, 0.35]:
				await _case(g, button, 1.6, block)
	await _case_gather()
	_summarise()


## One press. `block` > 0 stuns the tackler for that long at the press.
func _case(g: Array, button: int, gap: float, block: float) -> void:
	var made := await _make_carrier(g[1])
	var carrier: PlayerController = made[0]
	var runner: Runner = made[1]
	runner.direction = g[2]
	runner.pace = g[3]
	var tackler: PlayerController = PlayerScene.instantiate()
	tackler.team = Tuning.Team.AWAY
	add_child(tackler)
	var pad := Pad.new()
	pad.target = carrier
	pad.mode = g[5]
	pad.pace = g[6]
	tackler.set_brain(pad)
	tackler.global_position = g[4]
	var r := await _watch(tackler, carrier, button, gap, block, 600)
	r.case = "%-16s %s gap %.1f%s" % [g[0], "B" if button == PAD_B else "X", gap,
		(" blocked %.2fs" % block) if block > 0.0 else ""]
	r.button = button
	r.blocked = block > 0.0
	_rows.append(r)
	if _report_all or r.swallowed:
		_print_row(r)
	carrier.queue_free()
	tackler.queue_free()
	(made[2] as Node).queue_free()
	await get_tree().physics_frame


## The press and what came of it. Pressed once the carrier is within `gap`
## (or never, if they never get that close in `budget` frames).
func _watch(tackler: PlayerController, carrier: PlayerController, button: int, gap: float,
		block: float, budget: int) -> Dictionary:
	var out := {"pressed": false, "commit": -1, "contact": -1, "outcome": "none",
		"in_reach": false, "expected": false, "swallowed": false, "early": false,
		"gap_at_press": 0.0, "min_gap": INF}
	var reach := Tuning.TACKLE_SLIDE_DIVE_RANGE if button == PAD_B else Tuning.TACKLE_LUNGE_REACH
	var live_from := roundi(block * FPS) if block <= Tuning.TACKLE_PRESS_BLOCK_HOLD else 1 << 30
	var live_to := live_from + roundi(Tuning.TACKLE_PRESS_BUFFER * FPS)
	var bumped := [false]
	var on_bump := func(_b, _c, _clean): bumped[0] = true
	tackler.bump_landed.connect(on_bump)
	var press_frame := -1
	for f in budget:
		await get_tree().physics_frame
		var d := _gap(tackler, carrier)
		if press_frame < 0:
			if d <= gap:
				press_frame = f
				out.pressed = true
				out.gap_at_press = d
				if block > 0.0:
					tackler.set("_stun_timer", block)
				_press(button, true)
			continue
		if f == press_frame + PRESS_FRAMES:
			_press(button, false)
		var since := f - press_frame
		if since > roundi(RESPOND_WINDOW * FPS):
			break
		out.min_gap = minf(out.min_gap, d)
		if d <= Tuning.TACKLE_RADIUS:
			out.in_reach = true
		if since >= live_from and since <= live_to and d <= reach:
			out.expected = true
		if out.commit < 0 and (float(tackler.get("_slide_dive_timer")) > 0.0 \
				or float(tackler.get("_lunge_dash_timer")) > 0.0 or not tackler.last_tackle.is_empty() \
				or bumped[0]):
			out.commit = since
		if out.contact < 0 and (not tackler.last_tackle.is_empty() or bumped[0]):
			out.contact = since
			out.outcome = _outcome(tackler.last_tackle, bumped[0])
	_press(button, false)
	tackler.bump_landed.disconnect(on_bump)
	out.swallowed = out.pressed and out.commit < 0 and out.expected
	out.early = out.pressed and out.commit < 0 and out.in_reach and not out.expected
	return out


## A carrier gathering a loose ball 0.1 s after the press (the Day 17 goal:
## B pressed as the carrier picks the ball up). The press should become the
## tackle once they have it, not a bump on the gatherer or nothing.
func _case_gather() -> void:
	for button in [PAD_B, PAD_X]:
		var carrier: PlayerController = PlayerScene.instantiate()
		carrier.team = Tuning.Team.HOME
		add_child(carrier)
		var runner := Runner.new()
		runner.direction = Vector3(0, 0, -1)
		runner.pace = 0.5
		carrier.set_brain(runner)
		carrier.global_position = Vector3(0, 0, 4.0)
		var ball: Ball = BallScene.instantiate()
		add_child(ball)
		ball.global_position = Vector3(0, 0.15, 1.6)
		var tackler: PlayerController = PlayerScene.instantiate()
		tackler.team = Tuning.Team.AWAY
		add_child(tackler)
		var pad := Pad.new()
		pad.target = carrier
		pad.mode = "close"
		pad.pace = 0.5
		tackler.set_brain(pad)
		tackler.global_position = Vector3(0, 0, -1.5)
		var bumped := [false]
		var on_bump := func(_b, _c, _clean): bumped[0] = true
		tackler.bump_landed.connect(on_bump)
		var gathered := -1
		var press_frame := -1
		var out := {"pressed": true, "commit": -1, "contact": -1, "outcome": "none", "in_reach": false,
			"expected": false, "swallowed": false, "early": false, "gap_at_press": 0.0, "min_gap": INF,
			"button": button, "blocked": false}
		var reach := Tuning.TACKLE_SLIDE_DIVE_RANGE if button == PAD_B else Tuning.TACKLE_LUNGE_REACH
		for f in 240:
			await get_tree().physics_frame
			if gathered < 0 and carrier.is_carrying():
				gathered = f
			# Press about 0.1 s before the gather: when the carrier is ~0.5 m off the ball.
			if press_frame < 0 and gathered < 0:
				var to_ball := (ball.global_position - carrier.global_position) * Vector3(1, 0, 1)
				if to_ball.length() <= Tuning.GATHER_RADIUS + 0.25:
					press_frame = f
					out.gap_at_press = _gap(tackler, carrier)
					_press(button, true)
				continue
			if press_frame < 0:
				continue
			var since := f - press_frame
			if since == PRESS_FRAMES:
				_press(button, false)
			if since > roundi(RESPOND_WINDOW * FPS):
				break
			var d := _gap(tackler, carrier)
			out.min_gap = minf(out.min_gap, d)
			if d <= Tuning.TACKLE_RADIUS and carrier.is_carrying():
				out.in_reach = true
			if carrier.is_carrying() and d <= reach and since <= roundi(Tuning.TACKLE_PRESS_BUFFER * FPS):
				out.expected = true
			if out.commit < 0 and (float(tackler.get("_slide_dive_timer")) > 0.0 \
					or float(tackler.get("_lunge_dash_timer")) > 0.0 or not tackler.last_tackle.is_empty() \
					or bumped[0]):
				out.commit = since
			if out.contact < 0 and (not tackler.last_tackle.is_empty() or bumped[0]):
				out.contact = since
				out.outcome = _outcome(tackler.last_tackle, bumped[0])
		_press(button, false)
		# A bump on a player who gathers the ball two frames later is the press
		# going to the wrong move: counted with the swallowed ones.
		out.swallowed = out.expected and (out.commit < 0 or out.outcome == "bump")
		out.early = not out.expected and out.in_reach and out.commit < 0
		out.case = "gather          %s press %d frames before the pick-up" % [
			"B" if button == PAD_B else "X", maxi(gathered - press_frame, 0)]
		_rows.append(out)
		if _report_all or out.swallowed:
			_print_row(out)
		carrier.queue_free()
		tackler.queue_free()
		ball.queue_free()
		await get_tree().physics_frame


func _outcome(t: Dictionary, bumped: bool) -> String:
	if t.is_empty():
		return "bump" if bumped else "none"
	if t.get("foul", false):
		return "foul"
	if t.get("missed", false):
		return "missed"
	# A contest (TackleContest) has the arms on and no verdict yet.
	if t.get("contest", false) and not t.get("resolved", false):
		return "wrapped"
	return "held" if t.get("held", false) else "broke"


## Presses (or releases) every action bound to pad button `button`, as the
## pad itself would: X is also handball, running mark and interact.
func _press(button: int, down: bool) -> void:
	for action in InputMap.get_actions():
		for ev in InputMap.action_get_events(action):
			if ev is InputEventJoypadButton and (ev as InputEventJoypadButton).button_index == button:
				if down:
					Input.action_press(action)
				else:
					Input.action_release(action)
				break


func _gap(a: Node3D, b: Node3D) -> float:
	var d := (a.global_position - b.global_position) * Vector3(1, 0, 1)
	return d.length()


func _make_carrier(at: Vector3) -> Array:
	var carrier: PlayerController = PlayerScene.instantiate()
	carrier.team = Tuning.Team.HOME
	add_child(carrier)
	var brain := Runner.new()
	carrier.set_brain(brain)
	carrier.global_position = at
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = at + Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	carrier.give_possession(ball)
	return [carrier, brain, ball]


func _print_row(r: Dictionary) -> void:
	var ms := func(frames: int) -> String:
		return "  -  " if frames < 0 else "%4d ms" % roundi(frames / FPS * 1000.0)
	print("  %s %s | pressed at %.2f m, closest %.2f m | commit %s contact %s | %s" % [
		"SWALLOWED" if r.swallowed else ("early    " if r.early else "ok       "), r.case, r.gap_at_press, r.min_gap,
		ms.call(r.commit), ms.call(r.contact), r.outcome])


func _summarise() -> void:
	var swallowed := 0
	var early := 0
	var expected := 0
	var in_reach := 0
	var commits: Array = []
	var contacts: Array = []
	var by := {}
	for r: Dictionary in _rows:
		if r.in_reach:
			in_reach += 1
		if r.swallowed:
			swallowed += 1
		if r.early:
			early += 1
		if r.expected:
			expected += 1
		if r.commit >= 0:
			commits.append(r.commit / FPS * 1000.0)
		if r.contact >= 0:
			contacts.append(r.contact / FPS * 1000.0)
		var key := "%s%s" % ["B" if r.button == PAD_B else "X", " blocked" if r.blocked else ""]
		if not by.has(key):
			by[key] = [0, 0, 0]
		by[key][0] += 1
		by[key][1] += 1 if r.expected else 0
		by[key][2] += 1 if r.swallowed else 0
		var o: String = r.outcome
		by["outcome " + o] = by.get("outcome " + o, 0) + 1
	commits.sort()
	contacts.sort()
	var med := func(a: Array) -> float: return a[a.size() / 2] if not a.is_empty() else -1.0
	var mx := func(a: Array) -> float: return a[-1] if not a.is_empty() else -1.0
	print("SUMMARY presses %d, carrier in reach in time for %d, swallowed %d; reached TACKLE_RADIUS later %d, of which pressed too early %d" % [
		_rows.size(), expected, swallowed, in_reach, early])
	for key in by:
		if by[key] is Array:
			print("  %-12s presses %d, in reach in time %d, swallowed %d" % [key, by[key][0], by[key][1], by[key][2]])
	for key in by:
		if not by[key] is Array:
			print("  %s: %d" % [key, by[key]])
	print("  press -> commit  median %.0f ms, max %.0f ms (%d presses)" % [med.call(commits), mx.call(commits), commits.size()])
	print("  press -> contact median %.0f ms, max %.0f ms (%d presses)" % [med.call(contacts), mx.call(contacts), contacts.size()])
	var ok := swallowed == 0
	print("tackle_press_check: %s" % ("no press swallowed" if ok else "%d presses swallowed" % swallowed))
	get_tree().quit(0 if ok or _no_fail else 1)
