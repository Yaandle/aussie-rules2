extends Node3D

## Dev check for the 2027-01-02 playtest note: "sometimes when I get tackled and I
## ragdoll to the ground, before I see player get up they get slided over to where
## they need to stand on the mark ... fix this so they get up then walk over".
## A real Full Game is booted and a free kick is called by hand with a player who
## is still down (PlayerController.on_ragdoll_getup, the same hand-back a tackle
## fall ends in). Each case says what may move when:
##
##  1. the man on the mark is down: they do not move until they are up, then walk
##     to the mark (no faster than MARK_STAND_WALK_SPEED) and get there;
##  2. the taker is a few metres off the spot: they walk onto it during the
##     stoppage, and the award finds them there (no jump);
##  3. the taker is still down when the stoppage would end: it waits for them.
##
## Pass/fail is printed per case; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/restart_walk_check.tscn --fixed-fps 60

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const HOME := Tuning.Team.HOME
const AWAY := Tuning.Team.AWAY
## The furthest one frame's walking or jogging covers, with room for a capsule's
## shove. Anything over this is a slide or a teleport.
const STEP_LIMIT := Tuning.MARK_STAND_WALK_SPEED / 60.0 + 0.02

var _game: Node
var _failures := 0


func _ready() -> void:
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	await _live()
	_strip_human()
	await _case_man_down()
	await _case_taker_walks()
	await _case_taker_down()
	print("restart_walk_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _strip_human() -> void:
	var human := ControlMode.controlled_player(HOME)
	if human != null:
		var slot: int = (_game.get("_home_players") as Array).find(human)
		human.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), HOME, 1.0,
			_game.call("_kickoff_home_position", slot, 1.0, HOME)))
		ControlMode.set_controlled_player(HOME, null)


func _live() -> void:
	while GameState.phase != GameState.Phase.PLAY or not MatchState.clock_running:
		await get_tree().physics_frame
	for f in 30:
		await get_tree().physics_frame


## A HOME player put on an empty patch of the ground with an AWAY player
## `gap` metres along +X of them, everyone standing.
func _pair(at: Vector3, gap: float) -> Array[PlayerController]:
	var home: PlayerController = (_game.get("_home_players") as Array)[8]
	var away: PlayerController = (_game.get("_away_players") as Array)[8]
	for other: PlayerController in (_game.get("_home_players") as Array) \
			+ (_game.get("_away_players") as Array):
		if other != home and other != away and other.global_position.distance_to(at) < 20.0:
			other.global_position = at + Vector3(-35.0, 0.0, randf_range(-20.0, 20.0))
	home.global_position = at
	away.global_position = at + Vector3(gap, 0.0, 0.0)
	home.velocity = Vector3.ZERO
	away.velocity = Vector3.ZERO
	await get_tree().physics_frame
	return [home, away]


func _down(p: PlayerController, seconds: float) -> void:
	p.on_ragdoll_getup(p.global_position, p.rotation.y, seconds)


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _case_man_down() -> void:
	var pair := await _pair(Vector3(10.0, 0.0, 30.0), 3.5)
	var taker := pair[0]
	var man := pair[1]
	var spot := taker.global_position
	var start := man.global_position
	_down(man, 2.6)
	_game.call("_on_holding_the_ball", taker)
	var slid := 0.0
	var biggest := 0.0
	var last := man.global_position
	var arrived := -1.0
	for f in 420:   # 7 s
		await get_tree().physics_frame
		var step := _flat(man.global_position, last)
		last = man.global_position
		if f > 0:
			biggest = maxf(biggest, step)
		if float(f) / 60.0 < 2.4:
			slid = maxf(slid, _flat(man.global_position, start))
		if arrived < 0.0 and _flat(man.global_position, spot) < 0.9:
			arrived = float(f) / 60.0
	_report("the man on the mark does not move while down", slid < 0.15, "%.2f m" % slid)
	_report("then walks, never slid or jumped", biggest <= STEP_LIMIT + 0.28,
		"biggest step %.3f m (arrival snap allowed)" % biggest)
	_report("and gets to the mark", arrived > 2.6, "at %.1f s" % arrived)
	await _live()


func _case_taker_walks() -> void:
	var pair := await _pair(Vector3(-10.0, 0.0, -30.0), 5.0)
	var carrier := pair[0]
	var taker := pair[1]
	var spot := carrier.global_position
	carrier.global_position = spot + Vector3(0.0, 0.0, 12.0)
	await get_tree().physics_frame
	# Run too far: the nearest AWAY player to the spot gets it; put our pair back.
	carrier.global_position = spot
	_game.call("_on_run_too_far", carrier)
	carrier.global_position = spot + Vector3(0.0, 0.0, 3.0)
	var last := taker.global_position
	var biggest := 0.0
	var at_award := -1.0
	var award_step := 0.0
	for f in 480:
		await get_tree().physics_frame
		var step := _flat(taker.global_position, last)
		last = taker.global_position
		if GameState.phase == GameState.Phase.PLAY:
			at_award = _flat(taker.global_position, spot)
			award_step = step
			break
		biggest = maxf(biggest, step)
	_report("the taker walks to the spot in the stoppage", biggest <= STEP_LIMIT + 0.28 and at_award >= 0.0,
		"biggest step %.3f m" % biggest)
	_report("and is not jumped there by the award", award_step <= Tuning.MARK_STAND_ARRIVE_RADIUS + STEP_LIMIT and at_award < 0.35,
		"%.2f m step, %.2f m off the spot" % [award_step, at_award])
	await _live()


func _case_taker_down() -> void:
	var pair := await _pair(Vector3(15.0, 0.0, -20.0), 2.0)
	var taker := pair[0]
	var spot := taker.global_position
	_down(taker, 3.5)
	_game.call("_on_holding_the_ball", taker)
	var awarded := -1.0
	var moved := 0.0
	for f in 600:
		await get_tree().physics_frame
		if float(f) / 60.0 < 3.3:
			moved = maxf(moved, _flat(taker.global_position, spot))
		if GameState.phase == GameState.Phase.PLAY:
			awarded = float(f) / 60.0
			break
	_report("the stoppage waits for a taker who is down", awarded > 3.4, "awarded at %.1f s" % awarded)
	_report("who is not moved while down", moved < 0.15, "%.2f m" % moved)
	await _live()


func _report(name: String, ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
	print("%s  %s  (%s)" % ["PASS" if ok else "FAIL", name, detail])
