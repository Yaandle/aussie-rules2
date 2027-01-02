extends Node

## Do different situations give different tackles? (2027-01-02 playtest: "every
## tackle is different".) Part A: the pure model, TackleContest, over a grid of
## bearing x carrier pace x tackler pace x each stamina x gap at the press. No
## bodies and no physics, so it says what the model decides, not how it looks.
## Part B presses X with live players on a floor (a scripted brain, so the
## controller's own lunge, contest, ragdoll and handball paths run): the same
## bearings, paces and staminas, placed at the press so each case is exact.
##
## Fails (exit 1) unless every ending, grip and technique turns up, many
## different tackles come out of the grid, the same case twice is identical,
## more stamina never hurts the player who has it, and the playtest's own case
## (a fresh, quick carrier meeting a tired, slow tackler at an angle from in
## front) breaks the tackle and leaves the tackler stumbling or down.
##
##   Godot_console.exe --headless --path . res://scenes/dev/tackle_variety_check.tscn
##   ... -- --trace=bearing,carrier_pace,tackler_pace,carrier_stamina,tackler_stamina,gap
##   ... -- --violations   every monotonicity violation, not just the first few
##   ... -- --pure / --live   one part only

const Contest := preload("res://scripts/mechanics/tackle_contest.gd")
const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

const DT := 1.0 / 60.0
const MAX_TICKS := 600
const CONTACT_DISTANCE := 0.7   # m between centres as the arms go on

const BEARINGS := [-135.0, -90.0, -45.0, 0.0, 30.0, 45.0, 60.0, 90.0, 120.0, 135.0, 150.0, 180.0]
const CARRIER_PACES := [0.0, Tuning.JOG_SPEED, Tuning.SPRINT_SPEED]
const TACKLER_PACES := [Tuning.JOG_SPEED, Tuning.SPRINT_SPEED]
const STAMINAS := [0.25, 0.6, 1.0]
const GAPS := [0.8, 1.3, 2.0]

const MIN_SIGNATURES := 20

var _failures: Array[String] = []


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--trace="):
			_trace(arg.trim_prefix("--trace="))
			get_tree().quit(0)
			return
	var args := OS.get_cmdline_user_args()
	if not args.has("--live"):
		_run_pure()
	if not args.has("--pure"):
		await _run_live()
		# A script error stops the part above without failing it.
		_expect(_live_done, "live: ran to the end")
	print("\ntackle variety: %d failures" % _failures.size())
	for failure in _failures:
		print("  FAIL  ", failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


# ── Cases ────────────────────────────────────────────────────────────

func _case(bearing: float, carrier_pace: float, tackler_pace: float, carrier_stamina: float,
		tackler_stamina: float, gap: float) -> Dictionary:
	return {"bearing": bearing, "carrier_pace": carrier_pace, "tackler_pace": tackler_pace,
		"carrier_stamina": carrier_stamina, "tackler_stamina": tackler_stamina, "gap": gap}


## The grid case as TackleContest takes it: the carrier at the origin running
## -Z, the tackler `bearing` degrees off that (+ to the right) running at them,
## hitting with at least the Lunge's drive (PlayerController._tackle_velocity).
func _params(c: Dictionary, extra := {}) -> Dictionary:
	var run := Vector3.FORWARD
	var rel := run.rotated(Vector3.UP, deg_to_rad(-float(c.bearing)))
	var own := -rel * float(c.tackler_pace)
	var hit := own - rel * maxf(0.0, Tuning.TACKLE_LUNGE_SPEED - own.dot(-rel))
	var out := {
		"tackler_position": rel * CONTACT_DISTANCE,
		"tackler_velocity": hit,
		"tackler_run_velocity": own,
		"tackler_mass": Tuning.PLAYER_DEFAULT_MASS_KG,
		"tackler_stamina": c.tackler_stamina,
		"carrier_position": Vector3.ZERO,
		"carrier_velocity": run * float(c.carrier_pace),
		"carrier_facing": run,
		"carrier_mass": Tuning.PLAYER_DEFAULT_MASS_KG,
		"carrier_stamina": c.carrier_stamina,
		"gap": c.gap,
	}
	out.merge(extra, true)
	return out


func _run(c: Dictionary, extra := {}, effort := 1.0, spin := 0, drive := Vector3.ZERO,
		dispose := false) -> Contest:
	var contest: Contest = Contest.new(_params(c, extra))
	var ticks := 0
	while contest.is_running() and ticks < MAX_TICKS:
		if dispose and contest.time >= 0.3:
			contest.ball_away()
		contest.step(DT, effort, spin, drive)
		ticks += 1
	return contest


## How well the carrier did: down 0, held up 1, free 2, free with the tackler
## stumbling 3, free with the tackler on the ground 4.
func _score(contest: Contest) -> int:
	match contest.result:
		&"down":
			return 0
		&"held_up":
			return 1
		&"broke":
			return {&"recoil": 2, &"stumble": 3, &"fall": 4}[contest.tackler_fate]
	return -1


## Every float that matters, to the last digit, for the same-again test.
func _exact(contest: Contest) -> String:
	return "%s %.12f %.12f %.12f %.12f %.12f %.12f %d %s %s" % [contest.result, contest.time,
		contest.grip_strength, contest.lean.x, contest.lean.z, contest.pair_velocity.x,
		contest.pair_velocity.z, contest.steps, contest.tackler_fate, contest.down_reason]


func _name(c: Dictionary) -> String:
	return "bearing %4.0f  carrier %3.1f st %.2f  tackler %3.1f st %.2f  gap %.1f" % [c.bearing,
		c.carrier_pace, c.carrier_stamina, c.tackler_pace, c.tackler_stamina, c.gap]


func _line(contest: Contest) -> String:
	return "%-6s %-5s %-5s -> %-7s %-6s %.2fs  steps %d  %4.1f m  %s" % [contest.zone, contest.grip,
		contest.technique, contest.result, contest.down_reason, contest.time, contest.steps,
		contest.travel,
		("fall %4.0f deg" % contest.fall_bearing_deg()) if contest.result == &"down"
			else ("tackler " + contest.tackler_fate)]


# ── Part A ───────────────────────────────────────────────────────────

func _run_pure() -> void:
	var cases: Array[Dictionary] = []
	for bearing: float in BEARINGS:
		for carrier_pace: float in CARRIER_PACES:
			for tackler_pace: float in TACKLER_PACES:
				for gap: float in GAPS:
					for sc: float in STAMINAS:
						for st: float in STAMINAS:
							cases.append(_case(bearing, carrier_pace, tackler_pace, sc, st, gap))
	print("A. pure model: %d cases" % cases.size())

	var counts := {}
	var signatures := {}
	var scores := {}
	var down_times := Vector2(INF, -INF)
	var stumbling_held := 0
	var by_zone := {}
	var by_stamina := {}
	var different_again := 0
	var bad_numbers := 0
	var early_breaks := 0
	var late := 0
	for c: Dictionary in cases:
		var contest := _run(c)
		var again := _run(c)
		if _exact(contest) != _exact(again):
			different_again += 1
		if not (is_finite(contest.time) and contest.lean.is_finite()
				and contest.pair_velocity.is_finite() and contest.carrier_exit_velocity.is_finite()
				and is_finite(contest.grip_strength)):
			bad_numbers += 1
		if contest.result == &"broke" and contest.time < Tuning.TACKLE_CONTEST_MIN_ARMS_ON:
			early_breaks += 1
		if contest.result == &"" or contest.time > Tuning.TACKLE_CONTEST_HOLD_TIME + DT:
			late += 1
		for key: StringName in [contest.result, contest.grip, contest.technique,
				StringName("tackler_" + contest.tackler_fate), StringName("by_" + contest.down_reason)]:
			counts[key] = int(counts.get(key, 0)) + 1
		signatures[contest.signature()] = true
		scores[_name(c)] = _score(contest)
		if contest.result == &"down":
			down_times = Vector2(minf(down_times.x, contest.time), maxf(down_times.y, contest.time))
		if contest.result == &"held_up" and contest.steps >= 2:
			stumbling_held += 1
		_tally(by_zone, String(contest.zone), contest.result)
		_tally(by_stamina, "carrier %.2f tackler %.2f" % [c.carrier_stamina, c.tackler_stamina],
			contest.result)

	# Handballs away from a low grip.
	var released := 0
	for c: Dictionary in cases:
		if _run(c, {}, 1.0, 0, Vector3.ZERO, true).ending() == &"released":
			released += 1
	counts[&"released"] = released

	_print_tally("ending by zone", by_zone)
	_print_tally("ending by stamina", by_stamina)
	print("\nendings: down %d, held_up %d (%d of them stumbling), broke %d, released %d" % [
		counts.get(&"down", 0), counts.get(&"held_up", 0), stumbling_held,
		counts.get(&"broke", 0), released])
	print("grips: high %d, waist %d, low %d    techniques: drop %d, hook %d, twist %d, drive %d, drag %d"
		% [counts.get(&"high", 0), counts.get(&"waist", 0), counts.get(&"low", 0),
		counts.get(&"drop", 0), counts.get(&"hook", 0), counts.get(&"twist", 0),
		counts.get(&"drive", 0), counts.get(&"drag", 0)])
	print("tackler after a break: recoil %d, stumble %d, fall %d    down by: tipped %d, knees %d"
		% [counts.get(&"tackler_recoil", 0), counts.get(&"tackler_stumble", 0),
		counts.get(&"tackler_fall", 0), counts.get(&"by_tipped", 0), counts.get(&"by_knees", 0)])
	print("time to ground %.2f - %.2f s    distinct tackles: %d" % [down_times.x, down_times.y,
		signatures.size()])

	_named_cases()

	for key: StringName in [&"down", &"held_up", &"broke", &"released", &"high", &"waist", &"low",
			&"drop", &"hook", &"twist", &"drive", &"drag", &"tackler_recoil", &"tackler_stumble",
			&"tackler_fall", &"by_tipped", &"by_knees"]:
		_expect(int(counts.get(key, 0)) >= 3, "%s turns up at least 3 times (%d)" % [key,
			counts.get(key, 0)])
	_expect(signatures.size() >= MIN_SIGNATURES, "at least %d distinct tackles (%d)"
		% [MIN_SIGNATURES, signatures.size()])
	_expect(stumbling_held >= 3, "some stumble and both stay up (%d)" % stumbling_held)
	_expect(down_times.y - down_times.x >= 0.5, "some go down at once, some after a fight")
	_expect(different_again == 0, "same case, same tackle (%d differ)" % different_again)
	_expect(bad_numbers == 0, "no NaN or infinity (%d)" % bad_numbers)
	_expect(early_breaks == 0, "arms on at least %.2f s (%d broke sooner)"
		% [Tuning.TACKLE_CONTEST_MIN_ARMS_ON, early_breaks])
	_expect(late == 0, "every contest ends by the whistle (%d did not)" % late)
	_check_monotonic(cases, scores)
	_check_playtest_cases()
	_check_switches(cases)


func _tally(table: Dictionary, row: String, result: StringName) -> void:
	if not table.has(row):
		table[row] = {&"down": 0, &"held_up": 0, &"broke": 0}
	if table[row].has(result):
		table[row][result] += 1


func _print_tally(title: String, table: Dictionary) -> void:
	print("\n%-28s %6s %8s %6s" % [title, "down", "held_up", "broke"])
	for row: String in table:
		print("  %-26s %6d %8d %6d" % [row, table[row][&"down"], table[row][&"held_up"],
			table[row][&"broke"]])


## More carrier stamina never lowers the carrier's score; more tackler stamina
## never raises it.
func _check_monotonic(cases: Array[Dictionary], scores: Dictionary) -> void:
	var all := OS.get_cmdline_user_args().has("--violations")
	var carrier_bad: Array[String] = []
	var tackler_bad: Array[String] = []
	for c: Dictionary in cases:
		for i in STAMINAS.size() - 1:
			if is_equal_approx(c.carrier_stamina, STAMINAS[i]):
				var fresher := c.duplicate()
				fresher.carrier_stamina = STAMINAS[i + 1]
				if scores[_name(fresher)] < scores[_name(c)]:
					carrier_bad.append("%s: score %d -> %d with carrier at %.2f" % [_name(c),
						scores[_name(c)], scores[_name(fresher)], STAMINAS[i + 1]])
			if is_equal_approx(c.tackler_stamina, STAMINAS[i]):
				var fresher := c.duplicate()
				fresher.tackler_stamina = STAMINAS[i + 1]
				if scores[_name(fresher)] > scores[_name(c)]:
					tackler_bad.append("%s: score %d -> %d with tackler at %.2f" % [_name(c),
						scores[_name(c)], scores[_name(fresher)], STAMINAS[i + 1]])
	for bad: Array in [carrier_bad, tackler_bad]:
		for i in (bad.size() if all else mini(bad.size(), 5)):
			print("  monotonic: ", bad[i])
	_expect(carrier_bad.is_empty(), "carrier stamina never helps the tackler (%d violations)"
		% carrier_bad.size())
	_expect(tackler_bad.is_empty(), "tackler stamina never helps the carrier (%d violations)"
		% tackler_bad.size())


func _check_playtest_cases() -> void:
	# The playtest's own: front on an angle, the tackler with little left.
	for bearing: float in [-45.0, -30.0, 30.0, 45.0]:
		var contest := _run(_case(bearing, Tuning.SPRINT_SPEED, Tuning.JOG_SPEED, 1.0, 0.25, 1.3))
		_expect(contest.result == &"broke" and contest.tackler_fate in [&"stumble", &"fall"],
			"fresh sprinter breaks a tired jogging tackler at %.0f deg, who stumbles or falls (%s %s)"
			% [bearing, contest.result, contest.tackler_fate])
	# And the chasedown the footage is made of.
	for bearing: float in [150.0, 180.0]:
		var contest := _run(_case(bearing, Tuning.JOG_SPEED, Tuning.SPRINT_SPEED, 0.25, 1.0, 1.3))
		_expect(contest.result == &"down", "fresh chaser brings down a tired jogger from %.0f deg (%s)"
			% [bearing, contest.result])


## Each of the three switches: off changes nothing, on does what it says.
func _check_switches(cases: Array[Dictionary]) -> void:
	var free_when_off := 0
	var effort_when_off := 0
	var effort_helped_carrier := 0
	var effort_changed := 0
	var stick_when_off := 0
	var stick_changed := 0
	var spin_followed := true
	var stick := Vector3.RIGHT
	for i in range(0, cases.size(), 5):
		var c: Dictionary = cases[i]
		var base := _run(c)
		if _run(c, {"free_arms": false}, 1.0, 0, Vector3.ZERO, true).ending() == &"released":
			free_when_off += 1
		if _exact(_run(c, {"hold_effort": false}, Tuning.TACKLE_CONTEST_HOLD_X_EFFORT, 1)) != _exact(base):
			effort_when_off += 1
		var pushed := _run(c, {}, Tuning.TACKLE_CONTEST_HOLD_X_EFFORT)
		if _score(pushed) > _score(base):
			effort_helped_carrier += 1
		if _exact(pushed) != _exact(base):
			effort_changed += 1
		if _run(c, {}, 1.0, int(-base.side)).roll_side != -base.side:
			spin_followed = false
		if _exact(_run(c, {"carrier_stick": false}, 1.0, 0, stick)) != _exact(base):
			stick_when_off += 1
		if _exact(_run(c, {}, 1.0, 0, stick)) != _exact(base):
			stick_changed += 1
	print("\nswitches: hold-X effort changes %d cases (helps the carrier in %d), carrier stick %d"
		% [effort_changed, effort_helped_carrier, stick_changed])
	_expect(free_when_off == 0, "free arms off: nobody handballs (%d did)" % free_when_off)
	_expect(effort_when_off == 0, "hold-X off: effort and stick ignored (%d changed)" % effort_when_off)
	_expect(effort_changed > 0, "hold-X on changes some tackles")
	_expect(effort_helped_carrier == 0, "holding X never helps the carrier (%d cases)"
		% effort_helped_carrier)
	_expect(spin_followed, "the tackler's stick picks the spin side")
	_expect(stick_when_off == 0, "carrier stick off: ignored (%d changed)" % stick_when_off)
	_expect(stick_changed > 0, "carrier stick on changes some tackles")


## A handful of situations a player would recognise, printed to be read.
func _named_cases() -> void:
	var jog := Tuning.JOG_SPEED
	var sprint := Tuning.SPRINT_SPEED
	var rows := [
		["chasedown, both fresh", _case(180.0, sprint, sprint, 1.0, 1.0, 1.3)],
		["chasedown, tired carrier", _case(180.0, jog, sprint, 0.25, 1.0, 1.3)],
		["chasedown, tired chaser", _case(180.0, sprint, jog, 1.0, 0.25, 1.3)],
		["full stretch from behind", _case(160.0, sprint, sprint, 0.6, 1.0, 2.0)],
		["side, jog, both fresh", _case(90.0, jog, jog, 1.0, 1.0, 1.3)],
		["side, sprinter v tired", _case(90.0, sprint, jog, 1.0, 0.25, 1.3)],
		["side, tired carrier", _case(-90.0, jog, jog, 0.25, 1.0, 1.3)],
		["front, jog, both fresh", _case(0.0, jog, jog, 1.0, 1.0, 1.0)],
		["front, both sprinting", _case(0.0, sprint, sprint, 1.0, 1.0, 1.3)],
		["playtest: angle, tired tackler", _case(45.0, sprint, jog, 1.0, 0.25, 1.3)],
		["same, fresh tackler", _case(45.0, sprint, jog, 1.0, 1.0, 1.3)],
		["standing carrier, jog in", _case(0.0, 0.0, jog, 1.0, 1.0, 1.0)],
	]
	print("")
	for row: Array in rows:
		print("  %-32s %s" % [row[0], _line(_run(row[1]))])


func _trace(spec: String) -> void:
	var v := spec.split_floats(",")
	if v.size() < 6:
		print("--trace=bearing,carrier_pace,tackler_pace,carrier_stamina,tackler_stamina,gap")
		return
	var c := _case(v[0], v[1], v[2], v[3], v[4], v[5])
	var contest: Contest = Contest.new(_params(c))
	print(_name(c))
	var ticks := 0
	while contest.is_running() and ticks < MAX_TICKS:
		contest.step(DT)
		ticks += 1
		if ticks % 6 == 0 or not contest.is_running():
			print("  %.2fs grip %.2f  lean %4.0f deg  capture %.2f m  buckle %.2f  steps %d  pace %.1f" % [
				contest.time, contest.grip_strength, contest.lean_degrees(),
				contest.capture_point().length(), contest.buckle, contest.steps,
				contest.pair_velocity.length()])
	print("  ", _line(contest))


func _expect(ok: bool, what: String) -> void:
	if not ok:
		_failures.append(what)


# ── Part B ───────────────────────────────────────────────────────────

const LIVE_MODEL := "9thbuild"
const LIVE_PRESS_GAP := 1.2
const LIVE_STRETCH_GAP := 2.1
const LIVE_RUN_UP := 60      # frames the carrier gets up to pace
const LIVE_FRAMES := 220     # after the press: the longest fight and what follows
const LIVE_STAMINAS := [0.25, 1.0]
const MAX_JUMP := 0.3        # m a capsule may move in one tick
const MAX_SWING := 60.0      # deg the carrier may be turned from their line
const MAX_APART := 0.25      # m short of the grip's hold distance, once closed in
const CLOSE_TICKS := 24      # ticks the arms have to close in
const MAX_ARM_SPIN := 100.0   # rad/s: a pose past the shoulder's limit is flung at 200


class Runner extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0
	var handball := false

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction if pace > 0.0 else Vector3.ZERO

	func gait() -> float:
		return pace

	func wants_handball() -> bool:
		return handball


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


var _lane := 0
var _live_done := false


func _run_live() -> void:
	CharacterProfile.model_id = LIVE_MODEL
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(900.0, 1.0, 900.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	# LESSONS.md's same-frame construction race.
	for i in 3:
		var spare: PlayerController = PlayerScene.instantiate()
		add_child(spare)
		spare.global_position = Vector3(float(i) * 3.0, 0.0, -300.0)
		await get_tree().physics_frame
		spare.queue_free()
	await get_tree().physics_frame

	var jog := Tuning.JOG_SPEED
	var sprint := Tuning.SPRINT_SPEED
	var cases: Array[Dictionary] = []
	for bearing: float in [0.0, 45.0, 90.0, 180.0]:
		for carrier_pace: float in [jog, sprint]:
			for tackler_pace: float in [jog, sprint]:
				for sc: float in LIVE_STAMINAS:
					for st: float in LIVE_STAMINAS:
						cases.append(_case(bearing, carrier_pace, tackler_pace, sc, st, LIVE_PRESS_GAP))
	for bearing: float in [0.0, 90.0, 180.0]:
		for tackler_pace: float in [jog, sprint]:
			cases.append(_case(bearing, 0.0, tackler_pace, 1.0, 1.0, LIVE_PRESS_GAP))
	# Full stretch, caught by the dash.
	for bearing: float in [90.0, 135.0, 180.0]:
		for sc: float in LIVE_STAMINAS:
			cases.append(_case(bearing, jog, sprint, sc, 1.0, LIVE_STRETCH_GAP))
	print("\nB. live, %s: %d cases" % [LIVE_MODEL, cases.size()])

	var counts := {}
	var signatures := {}
	var scores := {}
	var worst_jump := 0.0
	var worst_swing := 0.0
	var worst_apart := 0.0
	var worst_whip := 0.0
	var bad_numbers := 0
	var on_feet := 0
	var stuck := 0
	var unresolved := 0
	var stumbling_held := 0
	for c: Dictionary in cases:
		var row := await _live(c)
		worst_jump = maxf(worst_jump, row.jump)
		worst_swing = maxf(worst_swing, row.swing)
		worst_apart = maxf(worst_apart, row.apart)
		worst_whip = maxf(worst_whip, row.whip)
		bad_numbers += int(row.bad)
		on_feet += int(row.on_feet)
		stuck += int(row.stuck)
		if not row.resolved:
			unresolved += 1
			print("  %s  -> never resolved (%s)" % [_name(c), row.t])
			continue
		var t: Dictionary = row.t
		for key: StringName in [t.ending, t.grip, t.technique]:
			counts[key] = int(counts.get(key, 0)) + 1
		signatures[t.signature] = true
		scores[_name(c)] = row.score
		if t.ending == &"held_up" and int(t.steps) >= 2:
			stumbling_held += 1
		print("  %s  -> %-8s %-5s %-5s %.2fs steps %d %4.1f m %s" % [_name(c), t.ending, t.grip,
			t.technique, t.time, t.steps, t.travel,
			("fall %4.0f" % t.fall_bearing) if t.outcome == &"down" else String(t.fate)])

	# A handball away from a grip at the thighs; none from a pinned one.
	var released := 0
	for sc: float in LIVE_STAMINAS:
		for bearing: float in [135.0, 180.0, 90.0]:
			var row := await _live(_case(bearing, jog, sprint, sc, 1.0, LIVE_STRETCH_GAP), {"handball": true})
			if row.resolved and row.t.ending == &"released" and not row.carrying:
				released += 1
				signatures[row.t.signature] = true
	var pinned := await _live(_case(0.0, jog, jog, 1.0, 1.0, LIVE_PRESS_GAP), {"handball": true})
	var pile := await _live(_case(90.0, jog, jog, 1.0, 1.0, LIVE_PRESS_GAP), {"pile_in": true})
	var torn := await _live(_case(0.0, jog, jog, 1.0, 1.0, LIVE_PRESS_GAP), {"teleport": true})
	var old := await _live(_case(90.0, jog, jog, 1.0, 1.0, LIVE_PRESS_GAP), {"model": "8thbuild"})

	var repeats := 0
	for i in range(0, cases.size(), 11):
		var a := await _live(cases[i])
		var b := await _live(cases[i])
		if a.resolved != b.resolved or (a.resolved and (a.t.ending != b.t.ending
				or not is_equal_approx(a.t.time, b.t.time) or a.t.steps != b.t.steps)):
			repeats += 1
			print("  not the same twice: %s  %s / %s" % [_name(cases[i]), a.t, b.t])

	print("\nlive endings: down %d, held_up %d (%d stumbling), broke %d, released %d    distinct %d" % [
		counts.get(&"down", 0), counts.get(&"held_up", 0), stumbling_held, counts.get(&"broke", 0),
		released, signatures.size()])
	print("live worst: capsule jump %.2f m in a tick, carrier turned %.0f deg, arms' length short %.2f m, "
		% [worst_jump, worst_swing, worst_apart] + "arm spin going down %.0f rad/s" % worst_whip)

	for key: StringName in [&"down", &"held_up", &"broke", &"high", &"waist", &"low", &"drop", &"hook",
			&"twist", &"drive", &"drag"]:
		_expect(int(counts.get(key, 0)) >= 2, "live: %s turns up (%d)" % [key, counts.get(key, 0)])
	_expect(released >= 2, "live: a low grip lets a handball go (%d)" % released)
	_expect(pinned.resolved and pinned.held_at_half, "live: pinned arms keep the ball")
	_expect(signatures.size() >= MIN_SIGNATURES, "live: at least %d distinct tackles (%d)"
		% [MIN_SIGNATURES, signatures.size()])
	_expect(unresolved == 0, "live: every tackle resolves (%d did not)" % unresolved)
	_expect(worst_jump <= MAX_JUMP, "live: no capsule jump over %.1f m (%.2f)" % [MAX_JUMP, worst_jump])
	_expect(worst_swing <= MAX_SWING, "live: the carrier is not turned round (%.0f deg)" % worst_swing)
	# Arms round somebody means being there: the held ball once stopped the
	# tackler's capsule a metre off, arms out straight at a wall of air.
	_expect(worst_apart <= MAX_APART, "live: the tackler gets in to hold them (%.2f m short)" % worst_apart)
	_expect(worst_whip <= MAX_ARM_SPIN, "live: the arms go down with the body (%.0f rad/s)" % worst_whip)
	_expect(bad_numbers == 0, "live: no NaN (%d)" % bad_numbers)
	_expect(on_feet == 0, "live: nobody on their own feet while held (%d cases)" % on_feet)
	_expect(stuck == 0, "live: nobody left stuck to anybody (%d cases)" % stuck)
	_expect(repeats == 0, "live: same case, same tackle (%d differ)" % repeats)
	_expect(not pile.bad and not pile.stuck and pile.piled, "live: a second tackler joins cleanly")
	_expect(not torn.stuck, "live: a pair pulled apart lets go")
	_expect(not old.contest, "live: 8thbuild keeps the old tackle")
	_check_live_monotonic(cases, scores)

	# The playtest's own case and the chasedown, on real bodies.
	for bearing: float in [45.0]:
		var row := await _live(_case(bearing, sprint, jog, 1.0, 0.25, LIVE_PRESS_GAP))
		_expect(row.resolved and row.t.ending == &"broke" and row.t.fate in [&"stumble", &"fall"]
			and row.tackler_went, "live: a fresh sprinter breaks a tired jogger at %.0f deg, who goes (%s)"
			% [bearing, row.t])
	var chase := await _live(_case(180.0, jog, sprint, 0.25, 1.0, LIVE_PRESS_GAP))
	_expect(chase.resolved and chase.t.ending == &"down" and chase.carrier_went,
		"live: a fresh chaser brings a tired jogger down (%s)" % chase.t)
	_live_done = true


func _check_live_monotonic(cases: Array[Dictionary], scores: Dictionary) -> void:
	var bad := 0
	for c: Dictionary in cases:
		if not scores.has(_name(c)):
			continue
		if c.carrier_stamina < 1.0:
			var fresher := c.duplicate()
			fresher.carrier_stamina = 1.0
			if scores.has(_name(fresher)) and scores[_name(fresher)] < scores[_name(c)]:
				bad += 1
				print("  live monotonic (carrier): ", _name(c))
		if c.tackler_stamina < 1.0:
			var fresher := c.duplicate()
			fresher.tackler_stamina = 1.0
			if scores.has(_name(fresher)) and scores[_name(fresher)] > scores[_name(c)]:
				bad += 1
				print("  live monotonic (tackler): ", _name(c))
	_expect(bad == 0, "live: stamina only ever helps its owner (%d violations)" % bad)


## One live press. `extra`: handball (the carrier tries one all the while),
## pile_in (a second tackler presses 0.3 s later), teleport (the tackler is
## pulled 10 m away mid-fight), model.
func _live(c: Dictionary, extra := {}) -> Dictionary:
	CharacterProfile.model_id = String(extra.get("model", LIVE_MODEL))
	_lane += 1
	var start := Vector3(float(_lane % 25) * 32.0 - 400.0, 0.0, 200.0 - float(_lane / 25 % 4) * 100.0)
	var run := Vector3.FORWARD
	var carrier: PlayerController = PlayerScene.instantiate()
	carrier.team = Tuning.Team.AWAY
	add_child(carrier)
	var runner := Runner.new()
	runner.direction = run
	runner.pace = Tuning.gait_for_speed(float(c.carrier_pace)) if float(c.carrier_pace) > 0.0 else 0.0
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
	for i in LIVE_RUN_UP:
		await get_tree().physics_frame

	var rel := run.rotated(Vector3.UP, deg_to_rad(-float(c.bearing)))
	var own := -rel
	tackler.global_position = carrier.global_position + rel * float(c.gap)
	tackler.face_toward(carrier.global_position)
	tackler._heading = own
	tackler._speed = float(c.tackler_pace)
	tackler.velocity = own * float(c.tackler_pace)
	brain.direction = own
	brain.pace = Tuning.gait_for_speed(float(c.tackler_pace))
	brain.press = true
	carrier.stamina = c.carrier_stamina
	tackler.stamina = c.tackler_stamina

	var out := {"resolved": false, "t": {}, "score": -1, "jump": 0.0, "swing": 0.0, "bad": false,
		"on_feet": false, "stuck": false, "carrying": true, "held_at_half": false, "contest": false,
		"piled": false, "carrier_went": false, "tackler_went": false, "apart": 0.0, "whip": 0.0}
	var second: PlayerController = null
	var second_brain: Tackler = null
	var was_carrier := carrier.global_position
	var was_tackler := tackler.global_position
	var line := carrier.rotation.y
	var resolved_at := -1
	var held_ticks := 0
	for f in LIVE_FRAMES:
		if extra.get("handball", false) and f == 20:
			runner.handball = true
		await get_tree().physics_frame
		var t: Dictionary = tackler.last_tackle
		out.contest = out.contest or t.get("contest", false)
		if brain.direction != Vector3.ZERO and t.get("contest", false):
			brain.direction = Vector3.ZERO
			brain.pace = 0.0
		var inside := carrier._contest_role != 0
		if inside:
			out.jump = maxf(out.jump, maxf(was_carrier.distance_to(carrier.global_position),
				was_tackler.distance_to(tackler.global_position)))
			out.swing = maxf(out.swing, absf(rad_to_deg(angle_difference(line, carrier.rotation.y))))
			if carrier.is_on_own_feet() or tackler.is_on_own_feet():
				out.on_feet = true
			# Once the arms have had a moment to close in (not a pair the
			# check itself has just pulled apart).
			if tackler._contest != null and not extra.get("teleport", false):
				held_ticks += 1
				if held_ticks > CLOSE_TICKS:
					var between := carrier.global_position - tackler.global_position
					between.y = 0.0
					out.apart = maxf(out.apart, between.length()
						- float(Tuning.TACKLE_CONTEST_HOLD_DIST[tackler._contest.grip]))
		else:
			line = carrier.rotation.y
		was_carrier = carrier.global_position
		was_tackler = tackler.global_position
		if not carrier.global_position.is_finite() or not tackler.global_position.is_finite():
			out.bad = true
		if f == 30 and inside:
			out.held_at_half = carrier.is_carrying()
		if extra.get("teleport", false) and f == 15:
			tackler.global_position += Vector3(10.0, 0.0, 0.0)
		if extra.get("pile_in", false) and f == 18:
			second = PlayerScene.instantiate()
			second.team = Tuning.Team.HOME
			add_child(second)
			second_brain = Tackler.new()
			second.set_brain(second_brain)
			second.global_position = carrier.global_position + Vector3(-1.1, 0.0, 0.0)
			second.face_toward(carrier.global_position)
		if second != null and f == 24:
			second_brain.press = true
		if second != null and second.last_tackle.get("outcome", &"") == &"pile_in":
			out.piled = true
		if not out.resolved and t.get("resolved", false):
			out.resolved = true
			out.t = t.duplicate()
			out.score = 0 if t.outcome == &"down" else (1 if t.outcome == &"held_up"
				else int({&"recoil": 2, &"stumble": 3, &"fall": 4}.get(t.fate, -1)))
			resolved_at = f
		# The tackler's arms on the first ticks physics has them.
		var rc := tackler.ragdoll_controller()
		if resolved_at >= 0 and f - resolved_at < 12 and tackler.is_ragdolled() and rc != null \
				and rc.ragdoll() != null:
			for bone: String in ["LeftUpperArm", "RightUpperArm", "LeftLowerArm", "RightLowerArm"]:
				out.whip = maxf(out.whip, (rc.ragdoll().bodies[bone] as PhysicalBone3D).angular_velocity.length())
		if resolved_at >= 0:
			out.carrier_went = out.carrier_went or carrier.is_ragdolled()
			out.tackler_went = out.tackler_went or tackler.is_ragdolled()
	out.carrying = carrier.is_carrying()
	if not out.resolved:
		out.t = tackler.last_tackle.duplicate()
	out.stuck = carrier._contest_role != 0 or tackler._contest_role != 0 \
		or carrier._tackle_hold_timer > 0.0 or tackler._tackle_hold_timer > 0.0
	tackler.queue_free()
	carrier.queue_free()
	ball.queue_free()
	if second != null:
		second.queue_free()
	for i in 3:
		await get_tree().physics_frame
	CharacterProfile.model_id = LIVE_MODEL
	return out
