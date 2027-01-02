extends Node3D

## One all-AI Full Game for learned positioning (docs/DQL_PLAN.md): a side, or
## both, chooses where its off-ball players run with DqlPolicy, and every choice
## is written down with what has happened so far, for scripts/dev/dql_train.py
## to learn from. It prints one `DQL_MATCH {json}` line: what was played, the box
## score and how open each side got.
##
##   Godot_console.exe --headless --path . res://scenes/dev/dql_match.tscn --fixed-fps 60 -- --seed=1 --learn=home --weights=C:/x/weights.json --out=C:/x/1.bin
##
## --learn     home | away | both | none (none: the policy is made but nobody has it)
## --weights   a network (DqlNet's JSON); without it every choice is KEEP
## --epsilon   share of choices taken at random
## --force     every choice is this number (0 = KEEP, the replay check)
## --margin    DqlPolicy.margin: the lead over KEEP a choice needs
## --mode      team (every off-ball run) | lead (only while a teammate has the ball)
## --hold      s a player keeps one choice, 0 for Tuning.AI_DQL_INTERVAL. In lead
##             mode he chooses again whenever the ball has left the carrier.
## --seconds   match time simulated, breaks included
## --out       where the decisions go (float32, WIDTH per row)
##
## Both squads get identical default players and the same starting brain, as
## plan_ab does, so the network is the only difference between the sides.
## Highlights recording is switched off: it costs time, and only one process at
## a time gets to record in full, which made two runs of one seed differ. The
## HUD is switched off too: matches play out identically without it (2026-12-30)
## and a 30 s match took about 8% less processor time. Animation stays on: without
## it matches take a third less time but play out differently.

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const SAMPLE_SECONDS := 0.5
const CLOSE := 3.0        # m: an opponent inside this is marking a player
const CROWDED := 4.0      # m: a teammate inside this crowds him
## A ball that moved further than this in one tick was put there, not played.
const TELEPORT := 1.5

## What has happened, from the deciding player's side. All but the last four are
## running totals since the match began, so the learner takes differences.
const TERMS: Array[String] = [
	"territory",      # m/50 the ball has gone toward the goal his side attacks
	"marks_for", "marks_against",
	"goals_for", "goals_against", "behinds_for", "behinds_against",
	"won", "lost",    # possession taken from them, and given up
	"own_marks",      # legal marks he took himself
	"crowded", "nearest_opp", "we_hold", "to_carrier",   # as they are now
	"own_value",      # 1 a mark he took, plus the ground (m/50) the kick gained
	"cut_off",        # kicks meant for him that the other side got
	"potential",      # now: DqlState.pass_score, 0 when no teammate has it
	"chain",          # which of his side's possessions this is
	"picked",         # kicks a carrier aimed at him
]
## Row: player, frame, quarter, choice, state, terms.
const HEAD := 4

var _seconds := 120.0
var _seed := 1
var _learn := "none"
var _weights := ""
var _epsilon := 0.0
var _force := -1
var _margin := 0.0
var _mode := "team"
var _hold := 0.0
var _out := ""

var _game: Node
var _ball: Ball
var _policy := DqlPolicy.new()
var _players: Array[PlayerController] = []
var _index := {}
var _rows := PackedFloat32Array()
var _decisions := 0
var _choices := PackedInt32Array()
var _sim := 0.0
var _sample_in := 0.0
var _hash := 0
var _started := 0

var _territory := 0.0    ## HOME's view
var _last_ball_x := 0.0
var _was_live := false
var _last_holding := Tuning.Team.NONE
var _marks := [0, 0]
var _own_marks := {}
var _won := [0, 0]
var _lost := [0, 0]
## [sum, samples] per team.
var _openness := [[0.0, 0], [0.0, 0]]
var _marking := [[0.0, 0], [0.0, 0]]
## The kick in the air: {team, kicker, target, x, attack, frame}, or empty.
var _kick := {}
## Who each carrier has said he will kick to, until the ball leaves his boot.
var _meant_for := {}
var _own_value := {}
var _cut_off := {}
var _picked := {}
var _chain := [0, 0]
var _chain_team := Tuning.Team.NONE
## Per team: kicks aimed at a teammate, how many of them he or another marked,
## how many the other side got, and the ground (m/50) the marked ones gained.
var _targeted := [0, 0]
var _found := [0, 0]
var _lost_kicks := [0, 0]
var _mark_gain := [0.0, 0.0]


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"seconds": _seconds = float(kv[1])
			"seed": _seed = int(kv[1])
			"learn": _learn = kv[1]
			"weights": _weights = kv[1]
			"epsilon": _epsilon = float(kv[1])
			"force": _force = int(kv[1])
			"margin": _margin = float(kv[1])
			"mode": _mode = kv[1]
			"hold": _hold = float(kv[1])
			"out": _out = kv[1]
	_started = Time.get_ticks_msec()
	if get_tree().node_added.is_connected(Highlights._on_node_added):
		get_tree().node_added.disconnect(Highlights._on_node_added)
	seed(_seed)
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	for layer: Node in _game.find_children("*", "CanvasLayer", true, false):
		layer.process_mode = Node.PROCESS_MODE_DISABLED
	MatchState.quarter_length = Tuning.QUARTER_LENGTH
	MatchState.seconds_remaining = Tuning.QUARTER_LENGTH
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if human != null:
		var slot: int = (_game.get("_home_players") as Array).find(human)
		human.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
			_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
		ControlMode.set_controlled_player(Tuning.Team.HOME, null)
	_ball = _game.get("_ball") as Ball
	_last_ball_x = _ball.global_position.x
	for p: PlayerController in PlayerRegistry.all():
		_index[p] = _players.size()
		_players.append(p)
	_choices.resize(DqlState.CHOICES)

	# Made after the match, so no player's object ID depends on the arguments.
	_policy.forced = _force
	_policy.epsilon = _epsilon
	_policy.margin = _margin
	_policy.leading = _mode == "lead"
	if _hold > 0.0:
		_policy.interval_frames = roundi(_hold * Engine.physics_ticks_per_second)
	_policy.rng.seed = hash("dql %d" % _seed)
	if _weights != "":
		_policy.net = DqlNet.load_file(_weights)
		if _policy.net == null or _policy.net.input_size() != DqlState.SIZE \
				or _policy.net.output_size() != DqlState.CHOICES:
			printerr("dql_match: %s does not fit DqlState" % _weights)
			get_tree().quit(1)
			return
	_policy.decided.connect(_on_decided)
	for p: PlayerController in _players:
		_prepare(p)
	MatchState.score_changed.connect(func(_t: Tuning.Team) -> void:
		_last_holding = Tuning.Team.NONE
		_kick = {})


func _prepare(p: PlayerController) -> void:
	_game.call("_apply_stats", p, Tuning.CHARACTER_SPEED_DEFAULT, Tuning.CHARACTER_AGILITY_DEFAULT,
		Tuning.CHARACTER_KICK_POWER_DEFAULT, Tuning.CHARACTER_KICK_ACCURACY_DEFAULT,
		Tuning.CHARACTER_HEIGHT_DEFAULT, Tuning.CHARACTER_JUMP_DEFAULT)
	p.body_mass = Tuning.PLAYER_DEFAULT_MASS_KG
	var brain := p.brain() as AIBrain
	brain.lateral_bias = Settings.BALL_MOVEMENT_BIAS[Settings.BallMovementPreference.MUTUAL]
	brain.press_intensity = Settings.DEFENSIVE_PRESSURE_INTENSITY[Settings.DefensivePressure.BALANCED]
	brain.reaction_scale = 1.0
	brain.shot_level = Settings.Difficulty.NORMAL   # not the saved pregame card
	if _learns(p.team):
		brain.policy = _policy
	p.mark_caught.connect(_on_marked.bind(p))
	brain.pass_released.connect(_on_pass.bind(p))
	p.ball_disposed.connect(_on_disposed.bind(p))


func _learns(team: Tuning.Team) -> bool:
	return _learn == "both" or (_learn == "home" and team == Tuning.Team.HOME) \
		or (_learn == "away" and team == Tuning.Team.AWAY)


func _on_marked(_tier: Tuning.Action, legal_mark: bool, player: PlayerController) -> void:
	if not legal_mark:
		return
	_marks[player.team] += 1
	_own_marks[player] = int(_own_marks.get(player, 0)) + 1
	var gain := 0.0
	if not _kick.is_empty():
		if _kick.team == player.team:
			gain = (_ball.global_position.x - float(_kick.x)) * float(_kick.attack) / 50.0
			if _kick.target != null:
				_found[player.team] += 1
			_mark_gain[player.team] += gain
			_kick = {}
		else:
			_cut_kick()
	_own_value[player] = float(_own_value.get(player, 0.0)) + 1.0 + gain


## An AI carrier has picked who the kick is for; it may still be a moment, or
## never (a tackle), before the ball leaves him.
func _on_pass(receiver: PlayerController, use_kick: bool, kicker: PlayerController) -> void:
	if use_kick and is_instance_valid(receiver):
		_meant_for[kicker] = receiver


## The ball has left a boot or a fist. Only a kick can be marked.
func _on_disposed(action: Tuning.Action, kicker: PlayerController) -> void:
	var target := _meant_for.get(kicker) as PlayerController
	_meant_for.erase(kicker)
	if action != Tuning.Action.KICK:
		_kick = {}
		return
	if target != null:
		_targeted[kicker.team] += 1
		_picked[target] = int(_picked.get(target, 0)) + 1
	_kick = {"team": kicker.team, "kicker": kicker, "target": target, "x": _ball.global_position.x,
		"attack": (kicker.brain() as AIBrain).attack_direction, "frame": Engine.get_physics_frames()}


## The other side has the kick.
func _cut_kick() -> void:
	if _kick.target != null:
		_cut_off[_kick.target] = int(_cut_off.get(_kick.target, 0)) + 1
		_lost_kicks[_kick.team] += 1
	_kick = {}


## The kick ends when somebody else has the ball or play stops. A mark is seen
## first (_on_marked): the players move after this node does.
func _follow_kick(holder: PlayerController, live: bool) -> void:
	if _kick.is_empty():
		return
	if not live or Engine.get_physics_frames() - int(_kick.frame) > 600:
		_kick = {}
	elif holder != null and holder != _kick.kicker:
		if holder.team != _kick.team:
			_cut_kick()
		else:
			_kick = {}


func _on_decided(player: PlayerController, state: PackedFloat32Array, choice: int) -> void:
	_decisions += 1
	_choices[choice] += 1
	if _out == "":
		return
	var team := int(player.team)
	var other := 1 - team
	var pos := player.global_position
	var holder := _ball.holder() as PlayerController
	var mate := SpatialQuery.nearest_teammate(player)
	var near := SpatialQuery.nearest_opponent_distance(player)
	_rows.append_array([float(_index[player]), float(Engine.get_physics_frames()),
		float(MatchState.quarter), float(choice)])
	_rows.append_array(state)
	_rows.append_array([
		_territory if team == Tuning.Team.HOME else -_territory,
		_marks[team], _marks[other],
		MatchState.goals[team], MatchState.goals[other],
		MatchState.behinds[team], MatchState.behinds[other],
		_won[team], _lost[team],
		float(_own_marks.get(player, 0)),
		1.0 if mate != null and pos.distance_to(mate.global_position) < CROWDED else 0.0,
		near,
		1.0 if holder != null and holder.team == player.team else 0.0,
		pos.distance_to(holder.global_position) if holder != null else -1.0,
		float(_own_value.get(player, 0.0)),
		float(_cut_off.get(player, 0)),
		DqlState.pass_score(holder, player, (player.brain() as AIBrain).attack_direction) \
			if holder != null and holder != player and holder.team == player.team else 0.0,
		float(_chain[team]),
		float(_picked.get(player, 0)),
	])


func _physics_process(delta: float) -> void:
	if _game == null:
		return
	_sim += delta
	var live := GameState.phase == GameState.Phase.PLAY
	var ball_x := _ball.global_position.x
	if live and _was_live and absf(ball_x - _last_ball_x) < TELEPORT:
		_territory += (ball_x - _last_ball_x) / 50.0
	_last_ball_x = ball_x
	_was_live = live
	var holder := _ball.holder() as PlayerController
	if holder != null and live:
		if _last_holding != Tuning.Team.NONE and holder.team != _last_holding:
			_won[holder.team] += 1
			_lost[_last_holding] += 1
		_last_holding = holder.team
		if holder.team != _chain_team:
			_chain[holder.team] += 1
			_chain_team = holder.team
	if not live:
		_chain_team = Tuning.Team.NONE
	_follow_kick(holder, live)
	_sample_in -= delta
	if _sample_in <= 0.0:
		_sample_in = SAMPLE_SECONDS
		if live:
			_sample(holder)
		_hash = hash([_hash, _ball.global_position.snappedf(0.001)])
		for p in _players:
			_hash = hash([_hash, p.global_position.snappedf(0.001)])
	if _sim >= _seconds or GameState.phase == GameState.Phase.FINISHED:
		_report()
		set_physics_process(false)
		get_tree().quit()


## How open the side with the ball is, and how often the other side is on a man.
func _sample(holder: PlayerController) -> void:
	if holder == null:
		return
	for p in _players:
		if p == holder or p.is_ruck_contestant():
			continue
		var near := SpatialQuery.nearest_opponent_distance(p)
		if p.team == holder.team:
			_openness[p.team][0] += minf(near, 15.0)
			_openness[p.team][1] += 1
		else:
			_marking[p.team][0] += 1.0 if near <= CLOSE else 0.0
			_marking[p.team][1] += 1


func _report() -> void:
	if _out != "":
		var file := FileAccess.open(_out, FileAccess.WRITE)
		if file == null:
			printerr("dql_match: cannot write %s" % _out)
		else:
			file.store_buffer(_rows.to_byte_array())
			file.close()
	var teams: Array[Dictionary] = []
	for team: Tuning.Team in [Tuning.Team.HOME, Tuning.Team.AWAY]:
		teams.append({
			"learns": _learns(team),
			"marks": _marks[team], "kicks": MatchState.kicks[team],
			"handballs": MatchState.handballs[team], "tackles": MatchState.tackles[team],
			"goals": MatchState.goals[team], "behinds": MatchState.behinds[team],
			"score": MatchState.points(team),
			"territory": snappedf(_territory if team == Tuning.Team.HOME else -_territory, 0.001),
			"won": _won[team], "lost": _lost[team],
			"openness": null if _openness[team][1] == 0 else snappedf(_openness[team][0] / _openness[team][1], 0.001),
			"marking": null if _marking[team][1] == 0 else snappedf(_marking[team][0] / _marking[team][1], 0.001),
			"targeted": _targeted[team], "found": _found[team], "cut_off": _lost_kicks[team],
			"mark_gain": snappedf(_mark_gain[team], 0.001),
		})
	print("DQL_MATCH " + JSON.stringify({
		"seed": _seed, "seconds": snappedf(_sim, 0.1), "learn": _learn, "mode": _mode,
		"decisions": _decisions, "choices": Array(_choices),
		"state_size": DqlState.SIZE, "terms": TERMS, "head": HEAD,
		"wall_s": (Time.get_ticks_msec() - _started) / 1000.0,
		"hash": _hash, "teams": teams,
	}))
