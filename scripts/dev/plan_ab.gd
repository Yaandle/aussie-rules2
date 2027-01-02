extends Node3D

## Dev harness: does a game plan change a match (docs/COACH_MODE_AUDIT.md
## section 4)? An all-AI Full Game, headless, with each side given its own
## plan, fully drilled. Both squads get identical default players and the same
## starting brain, so the plan is the only difference between the sides.
##
## One process plays one seed and prints one `PLAN_AB {json}` line: the plan
## and the box score of each side, plus a number or two per slider that shows
## whether the BEHAVIOUR changed even where the box score doesn't. Run many
## seeds with scripts/dev/plan_ab.py, which also does the sums; one match is
## noise.
##
##   Godot_console.exe --headless --path . res://scenes/dev/plan_ab.tscn --fixed-fps 60 -- --seed=1 --home=forward_press --away=balanced
##
## --home / --away: `none` (the brain is left as made), a preset id from
## data/coach/game_plans.json, `slider:value+slider:value` (0..1), or `random`
## (each slider independently at 0, today's value or 1, drawn from the seed, so
## a few hundred matches separate every slider's effect at once).
## --seconds is match time simulated, breaks included.
##
## The starting brain is HOME's today: ball movement MUTUAL, pressure BALANCED.
## In a real match AWAY runs lateral_bias 0 (straight down the corridor) instead.

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const FOLLOW_SECONDS := 6.0
const SAMPLE_SECONDS := 0.5
const MARKED_WITHIN := 3.0     # m: an opponent this close is "on" a player
const CROWD_WITHIN := 6.0      # m around the carrier
const SHOT_RANGE := 65.0       # m from goal: an unaimed kick inside this is a shot
const TEAMS: Array[Tuning.Team] = [Tuning.Team.HOME, Tuning.Team.AWAY]

var _seconds := 240.0
var _seed := 1
var _specs: Array[String] = ["none", "none"]
var _plans: Array[CoachGamePlan] = [null, null]
var _game: Node
var _ball: Ball
var _sim := 0.0
var _sample_in := 0.0
## Per team: running totals. _sums[team][key] / _counts[team][key] is a mean.
var _sums: Array[Dictionary] = [{}, {}]
var _counts: Array[Dictionary] = [{}, {}]
## The targeted pass in flight, and the receiver each brain has just named.
var _pending := {}
var _named := {}
## Where each ball carrier got it.
var _got_at := {}


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"seconds": _seconds = float(kv[1])
			"seed": _seed = int(kv[1])
			"home": _specs[0] = kv[1]
			"away": _specs[1] = kv[1]
			"effort": AIBrain.effort_runs = int(kv[1]) != 0
	# The same objects are made whatever the specs say: AIBrain uses instance ids
	# (which way a lead runner breaks, when a matchup is re-found), so loading
	# the presets for one side only would be enough to change the match.
	var presets := CoachGamePlan.load_presets()
	var random := RandomNumberGenerator.new()
	for side in 2:
		_plans[side] = _plan_from(_specs[side], side, presets, random)
	# No highlight recorder. Only one process at a time gets its full-match file,
	# so runs side by side would not be the same match (docs/LESSONS.md).
	if get_tree().node_added.is_connected(Highlights._on_node_added):
		get_tree().node_added.disconnect(Highlights._on_node_added)
	seed(_seed)
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	# The match sets up with these plans (formation moves the starting spots).
	_game.set("team_plans_given", true)
	var playing: Array[CoachGamePlan] = [null, null]
	for side in 2:
		if _specs[side] != "none":
			playing[side] = _plans[side]
	_game.set("team_plans", playing)
	add_child(_game)
	# The same quarter whoever's settings file this reads.
	MatchState.quarter_length = Tuning.QUARTER_LENGTH
	MatchState.seconds_remaining = Tuning.QUARTER_LENGTH
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if human != null:
		var slot: int = (_game.get("_home_players") as Array).find(human)
		human.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
			_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
		ControlMode.set_controlled_player(Tuning.Team.HOME, null)
	_ball = _game.get("_ball") as Ball
	_ball.gathered.connect(_on_gathered)
	MatchState.score_changed.connect(func(_t: Tuning.Team) -> void: _pending = {})
	for p: PlayerController in PlayerRegistry.all():
		_prepare(p)


func _prepare(p: PlayerController) -> void:
	_game.call("_apply_stats", p, Tuning.CHARACTER_SPEED_DEFAULT, Tuning.CHARACTER_AGILITY_DEFAULT,
		Tuning.CHARACTER_KICK_POWER_DEFAULT, Tuning.CHARACTER_KICK_ACCURACY_DEFAULT,
		Tuning.CHARACTER_HEIGHT_DEFAULT, Tuning.CHARACTER_JUMP_DEFAULT)
	p.body_mass = Tuning.PLAYER_DEFAULT_MASS_KG
	p.ball_disposed.connect(_on_disposed.bind(p))
	var brain := p.brain() as AIBrain
	brain.lateral_bias = Settings.BALL_MOVEMENT_BIAS[Settings.BallMovementPreference.MUTUAL]
	brain.press_intensity = Settings.DEFENSIVE_PRESSURE_INTENSITY[Settings.DefensivePressure.BALANCED]
	brain.reaction_scale = 1.0
	brain.shot_level = Settings.Difficulty.NORMAL   # not the saved pregame card
	var knobs := _plans[p.team].team_knobs()
	if _specs[p.team] != "none":
		CoachGamePlan.apply_knobs(brain, knobs)
	brain.pass_released.connect(_on_named.bind(p))


## The plan a --home / --away spec names, fully drilled. `none` gets a neutral
## one that is never applied.
func _plan_from(spec: String, side: int, presets: Dictionary,
		random: RandomNumberGenerator) -> CoachGamePlan:
	var plan := CoachGamePlan.new()
	if spec == "random":
		# Its own generator: drawing the plan must not move the match's dice.
		random.seed = hash("plan %d %d" % [_seed, side])
		for param in CoachGamePlan.PARAM_NAMES:
			var levels: Array[float] = [0.0, CoachGamePlan.default_slider(param), 1.0]
			if param == "man_on_man":
				levels = [0.0, 1.0]   # a switch, off by default
			plan.set_slider(param, levels[random.randi() % levels.size()])
	elif ":" in spec:
		for part in spec.split("+"):
			var kv := part.split(":")
			plan.set_slider(kv[0], float(kv[1]))
	elif spec != "none":
		if presets.has(spec):
			plan.from_vector((presets[spec] as CoachGamePlan).to_vector())
		else:
			push_error("plan_ab: no preset %s" % spec)
	plan.familiarity = 1.0
	return plan


func _add(team: int, key: String, value := 1.0) -> void:
	_sums[team][key] = float(_sums[team].get(key, 0.0)) + value
	_counts[team][key] = int(_counts[team].get(key, 0)) + 1


func _on_named(receiver: PlayerController, use_kick: bool, by: PlayerController) -> void:
	_named[by] = {"receiver": receiver, "kick": use_kick, "t": _sim}


func _on_disposed(action: Tuning.Action, by: PlayerController) -> void:
	if action != Tuning.Action.KICK and action != Tuning.Action.HANDBALL:
		return
	var team := int(by.team)
	var pos := by.global_position
	var dir := 1.0 if team == Tuning.Team.HOME else -1.0
	_add(team, "width", absf(pos.z) / Tuning.FIELD_HALF_WIDTH)
	if _got_at.has(by):
		_add(team, "carry_m", pos.distance_to(_got_at[by]))
		_add(team, "ran", 1.0 if pos.distance_to(_got_at[by]) > 8.0 else 0.0)
		_got_at.erase(by)
	_pending = {}
	var named: Variant = _named.get(by)
	_named.erase(by)
	if named == null or _sim - float(named.t) > 3.0 or not is_instance_valid(named.receiver):
		var from_goal := Vector2(dir * Tuning.FIELD_HALF_LENGTH - pos.x, pos.z).length()
		if action == Tuning.Action.KICK and from_goal <= SHOT_RANGE:
			_add(team, "shot_dist", from_goal)
		return
	var to := (named.receiver as PlayerController).global_position
	_add(team, "kick_dist" if action == Tuning.Action.KICK else "handball_dist", pos.distance_to(to))
	_add(team, "gain", (to.x - pos.x) * dir)
	_add(team, "back", 1.0 if (to.x - pos.x) * dir < -2.0 else 0.0)
	_pending = {"team": team, "t": _sim}


func _on_gathered(by: Node3D) -> void:
	if by is PlayerController:
		_got_at[by] = by.global_position
	if _pending.is_empty() or not (by is PlayerController):
		return
	_add(_pending.team, "retention", 1.0 if int((by as PlayerController).team) == _pending.team else 0.0)
	_pending = {}


func _physics_process(delta: float) -> void:
	if _game == null:
		return
	_sim += delta
	if not _pending.is_empty() and _sim - float(_pending.t) > FOLLOW_SECONDS:
		_pending = {}
	var holder := _ball.holder() as PlayerController
	if holder != null:
		_add(int(holder.team), "held_s", delta)
	_sample_in -= delta
	if _sample_in <= 0.0:
		_sample_in = SAMPLE_SECONDS
		if GameState.phase == GameState.Phase.PLAY:
			_sample(holder)
	# Stop before the full-time screen would replace this scene.
	if _sim >= _seconds or GameState.phase == GameState.Phase.FINISHED:
		_report()
		set_physics_process(false)
		get_tree().quit()


## Where everybody is, for the things a box score can't show.
func _sample(holder: PlayerController) -> void:
	var players := PlayerRegistry.all()
	var press_gap := [INF, INF]
	if holder != null:
		_add(int(holder.team), "ball_width", absf(_ball.global_position.z) / Tuning.FIELD_HALF_WIDTH)
		# Opponents around the carrier.
		var crowd := 0
		for p: PlayerController in players:
			if p.team != holder.team \
					and p.global_position.distance_to(holder.global_position) <= CROWD_WITHIN:
				crowd += 1
		_add(1 - int(holder.team), "crowd", float(crowd))
	for p: PlayerController in players:
		if p == holder:
			continue
		var team := int(p.team)
		var pos := p.global_position
		_add(team, "ball_dist", pos.distance_to(_ball.global_position))
		var dir := 1.0 if team == Tuning.Team.HOME else -1.0
		# Metres up the ground of the ball, and the share in front of his man.
		_add(team, "up_ground", (pos.x - _ball.global_position.x) * dir)
		var other_team: Tuning.Team = Tuning.Team.AWAY if team == Tuning.Team.HOME else Tuning.Team.HOME
		var man := PlayerRegistry.by_formation(other_team,
			TeamFormation.mirror_roster_index(p.formation_index))
		if man != null:
			_add(team, "in_front", 1.0 if (pos.x - man.global_position.x) * dir > 0.0 else 0.0)
		if holder == null:
			continue
		if int(holder.team) == team:
			var brain := p.brain() as AIBrain
			_add(team, "leading", 1.0 if brain != null and brain.get("_lead_runner") else 0.0)
		else:
			press_gap[team] = minf(press_gap[team], pos.distance_to(holder.global_position))
			var near := false
			for other: PlayerController in players:
				if int(other.team) != team and pos.distance_to(other.global_position) <= MARKED_WITHIN:
					near = true
					break
			_add(team, "marking", 1.0 if near else 0.0)
	for team in 2:
		if press_gap[team] < INF:
			_add(team, "press_gap", press_gap[team])


func _mean(team: int, key: String) -> Variant:
	var n := int(_counts[team].get(key, 0))
	return null if n == 0 else snappedf(float(_sums[team][key]) / n, 0.001)


func _report() -> void:
	var out := {"seed": _seed, "seconds": snappedf(_sim, 0.1), "teams": []}
	for team in TEAMS:
		var t := int(team)
		var shots := int(_counts[t].get("shot_dist", 0))
		var row := {
			"spec": _specs[t],
			"sliders": _plans[t].sliders,
			"kicks": MatchState.kicks[team], "handballs": MatchState.handballs[team],
			"marks": MatchState.marks[team], "tackles": MatchState.tackles[team],
			"goals": MatchState.goals[team], "behinds": MatchState.behinds[team],
			"score": MatchState.goals[team] * 6 + MatchState.behinds[team],
			"possession_s": snappedf(float(_sums[t].get("held_s", 0.0)), 0.1),
			"shots": shots,
		}
		for key: String in ["retention", "width", "kick_dist", "handball_dist", "gain",
				"shot_dist", "ball_dist", "marking", "leading", "press_gap",
			"up_ground", "in_front", "carry_m", "back", "ran", "ball_width", "crowd"]:
			row[key] = _mean(t, key)
		# Lead runners at once, not the share of samples.
		if row["leading"] != null:
			row["leading"] = snappedf(float(row["leading"]) * (Tuning.TEAM_SIZE - 1), 0.001)
		out["teams"].append(row)
	print("PLAN_AB " + JSON.stringify(out))
