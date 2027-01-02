extends Node3D

## The leading drill for learned positioning (docs/DQL_PLAN.md, E3b): a kicker,
## six forwards and six defenders, reset after every kick. Full matches gave a
## mark or two a side in 90 s, far too few to learn from; here nearly every rep
## ends in a kick. Players, ball, marking and the kick itself are the match's.
##
##   Godot_console.exe --headless --path . res://scenes/dev/dql_drill.tscn --fixed-fps 60 -- --seed=1 --reps=40 --learn=home --weights=C:/x/weights.json --out=C:/x/1.bin
##   Godot.exe --path . res://scenes/dev/dql_drill.tscn -- --reps=20     (to watch)
##
## The leads are the kick-to-kick kicking tutorial's (KickTutorial: back at the
## kicker, 40 degrees off either side, across), taken on round to straight away
## from him. The network's choice is one of those or "today's AI", taken while
## the kicker has the ball; the moment it leaves his boot everyone is back on
## the match AI, so the drop of the ball is contested exactly as in a match,
## marking cue and all (GATED; --cue=mlp turns the dev-only MLP cue on for both
## sides, to compare).
##
## --learn    none: the forwards run as today's AI. Anything else: they learn.
## --weights, --epsilon, --force, --margin, --out   as dql_match
## --hold     s a forward keeps a choice (0: HOLD_DEFAULT)
## --reps     kicks to run
## --defence  man (default): each minds one forward, on the goal side, --def-lag
##            seconds behind him. match: the match AI, as it picks for itself.
##            For asking whether a result is about the forwards or about him.
## --run-on   1 (default): the man the kick is meant for runs on to it, as the
##            kick-to-kick drill's leader does (LeadBrain). 0: as the match AI,
##            where he only goes if he is the closest to where it comes down,
##            so a man who led usually pulls up and the kick sails past.
## --verbose  1: a line a rep (the kick, where it came down, who was there)
##
## Each rep's start (where everyone stands, when the kicker looks) comes from the
## seed and the rep number alone, so a run with the network and one without face
## the same reps.

const DqlMatch := preload("res://scripts/dev/dql_match.gd")
const FIELD_SCENE := preload("res://scenes/field/field.tscn")
const BALL_SCENE := preload("res://scenes/ball/ball.tscn")
const PLAYER_SCENE := preload("res://scenes/player/player.tscn")

const FORWARDS := 6
## Roster places (TeamFormation.roster_slot), so each reads as his own line to
## the network and the AI: the centre kicks, the six forward-line men lead and
## the six back-line men mind them.
const KICKER_SLOT := 1
const FORWARD_SLOT := 12
const DEFENDER_SLOT := 4
const START_SPEED := 5.0   # m/s, the most a forward is already moving at
## Choices 1..8: the way from the forward to the kicker, turned this far
## (degrees, positive to his left). Choice 0 is today's AI.
const LEAD_ANGLES: Array[float] = [0.0, 40.0, -40.0, 90.0, -90.0, 140.0, -140.0, 180.0]
const LEAD_STEP := 10.0      # m ahead of himself a leading forward aims
const HOLD_DEFAULT := 1.0    # s between a forward's choices

const KICKER_X := Vector2(-35.0, 10.0)
const KICKER_Z := 25.0
const AHEAD := Vector2(18.0, 45.0)   # m the forwards start in front of the kicker
const SPREAD := 26.0                 # m either side of him
const APART := 6.0                   # m between forwards at the start
const LOOK_AFTER := Vector2(1.0, 2.5)  # s the kicker waits before looking
const DEADLINE := 6.0        # s with nobody to kick to before the rep is given up
const FLIGHT_LIMIT := 5.0
const SETTLE := 0.4
const RECOVER_LIMIT := 6.0   # s waited for a player to get up before moving him anyway
const REACTION := 0.3        # s a defender is behind his man's moves

enum Stage { HOLD, FLIGHT, SETTLING }


## Today's AI until he has the ball in hand, then: wait, and kick to the best
## forward by the carrier's own scoring (DqlState.pass_score, which mirrors
## AIBrain._best_disposal_target). He never runs, shoots or handballs.
##
## One thing he does that the match AI doesn't: he passes over a man whose
## lead point is too close to be marked. The match kicker judges the distance
## to where the man is now, so a runner coming back at him drew a kick that
## landed 13.6 m out, short of the 15 m a mark needs (12 reps in 30).
class KickerBrain extends AIBrain:
	var forwards: Array[PlayerController] = []
	var look_after := 1.5
	var chosen: PlayerController = null
	var _held := 0.0

	func update(controller: PlayerController, delta: float) -> void:
		super.update(controller, delta)
		if not controller.is_carrying():
			_move_dir = Vector3.ZERO
			_gait = 0.0
			_mark_safe_wanted = false
			_mark_aggressive_wanted = false

	func _think_carrying(controller: PlayerController, delta: float, pos: Vector3) -> void:
		if _call_frames > 0 or _kick_committed:
			super._think_carrying(controller, delta, pos)
			return
		_decision_committed = true
		var action := controller.current_action()
		if action == Tuning.Action.KICK or action == Tuning.Action.HANDBALL:
			return
		_move_toward(pos + Vector3(attack_direction * 3.0, 0.0, 0.0), pos, 0.0)
		_held += delta
		if _held < look_after or controller.is_disposal_held_up():
			return
		var ranked: Array = []   # [score, forward], best first
		for mate in forwards:
			var score := DqlState.pass_score(controller, mate, attack_direction)
			if score > Tuning.AI_DISPOSAL_SCORE_FLOOR:
				ranked.append([score, mate])
		ranked.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
		var wind_up := float(Tuning.AI_AIM_TURN_FRAMES_KICK) / Engine.physics_ticks_per_second
		for option: Array in ranked:
			var mate: PlayerController = option[1]
			var lands: Vector3 = controller.pass_kick_for(mate, wind_up)["point"]
			if Vector2(lands.x - pos.x, lands.z - pos.z).length() < Tuning.AI_KICK_MIN - 1.0:
				continue
			chosen = mate
			_pass_to(mate, true)
			return


## A forward: today's support and leading runs, with the network's lead in their
## place while the kicker has the ball.
class ForwardBrain extends AIBrain:
	var expected := false   ## the kick in the air is for him (--run-on)
	var _lead := Vector3.ZERO

	## He was calling for it, so there is no kick to notice: go at once, with no
	## reaction delay to pull up in.
	func expect_kick() -> void:
		expected = true
		_ball_was_held = false
		_reaction_timer = 0.0

	## The one test _think_loose_ball asks before sending a man for the ball.
	func _is_closest_teammate_to(controller: PlayerController, team: Tuning.Team,
			point: Vector3) -> bool:
		return expected or super._is_closest_teammate_to(controller, team, point)

	func _learned_run(controller: PlayerController, pos: Vector3, base: Vector3) -> bool:
		if policy == null:
			return false
		var holder := ball.holder() as PlayerController
		if holder == null or holder == controller or holder.team != controller.team:
			_dql_next_frame = 0
			return false
		var frame := Engine.get_physics_frames()
		if frame >= _dql_next_frame:
			_dql_next_frame = frame + policy.interval_frames
			_dql_choice = policy.choose(controller,
				DqlState.build(controller, ball, attack_direction, home_position, base))
			if _dql_choice > 0:
				# A direction on the ground, set when he chooses, so "across"
				# is a straight run and not a circle round the kicker.
				var back := holder.global_position - pos
				back.y = 0.0
				# Mirrored for a side attacking -x, as DqlState mirrors what he sees.
				_lead = back.normalized().rotated(Vector3.UP,
					deg_to_rad(LEAD_ANGLES[_dql_choice - 1]) * attack_direction)
		if _dql_choice == 0:
			return false
		_move_toward(_inside_ground(pos + _lead * LEAD_STEP), pos,
			_effort(controller, Tuning.AI_LEAD_GAIT, LEAD_STEP))
		_face_ball(controller, pos)
		return true


## A defender: man to man on the goal side all rep, reacting REACTION late, and
## the match AI for the ball once it is loose.
class DefenderBrain extends AIBrain:
	var man: PlayerController = null
	var delay := REACTION   ## s behind his man (--def-lag)
	var _seen: Array[Vector3] = []

	func _think_defend(controller: PlayerController, _holder: PlayerController, pos: Vector3) -> void:
		_shadow(controller, man, pos)

	func _shadow_or_zone(controller: PlayerController, pos: Vector3, _holder: PlayerController) -> void:
		_shadow(controller, man, pos)

	func _shadow(controller: PlayerController, who: PlayerController, pos: Vector3) -> void:
		_seen.append(who.global_position)
		if _seen.size() > int(delay * reaction_scale * Engine.physics_ticks_per_second) + 1:
			_seen.pop_front()
		var spot := _inside_ground(_seen[0]
			- Vector3(attack_direction * flow_mark_gap / maxf(press_intensity, 0.5), 0.0, 0.0))
		var lag := Vector2(spot.x - pos.x, spot.z - pos.z).length()
		if who.speed() < Tuning.AI_FLOW_LOOK_SPEED and lag <= Tuning.AI_FLOW_HOLD_RADIUS * 1.5:
			_hold(controller, spot, pos, Tuning.AI_FLOW_HOLD_GAIT)
			return
		_move_toward(spot, pos, Tuning.gait_for_speed(who.speed() + lag * Tuning.AI_FLOW_CATCHUP))
		_face_ball(controller, pos)


var _reps := 40
var _seed := 1
var _learn := "none"
var _weights := ""
var _epsilon := 0.0
var _force := -1
var _margin := 0.0
var _hold := 0.0
var _cue := "shipped"
var _out := ""
var _verbose := false
var _run_on := true
var _defence := "man"
var _def_lag := REACTION

var _ball: Ball
var _policy := DqlPolicy.new()
var _players: Array[PlayerController] = []   ## kicker, forwards, defenders
var _kicker: PlayerController
var _forwards: Array[PlayerController] = []
var _defenders: Array[PlayerController] = []

var _rep := 0
var _stage := Stage.SETTLING
var _clock := 0.0
var _sim := 0.0
var _release_x := 0.0
var _kick_from := Vector3.ZERO
var _target: PlayerController = null
var _rows := PackedFloat32Array()
var _decisions := 0
var _choices := PackedInt32Array()
var _hash := 0
var _started := 0

var _own_value := {}
var _own_marks := {}
var _cut_off := {}
var _picked := {}
var _team_marks := 0
var _outcomes := {"mark": 0, "intercept": 0, "gather": 0, "ground": 0, "out": 0, "no_kick": 0}
var _kicks := 0
var _gain := 0.0
var _open := 0.0           ## nearest defender to the target at each kick, summed

var _camera: Camera3D = null
var _label: Label = null


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"reps": _reps = int(kv[1])
			"seed": _seed = int(kv[1])
			"learn": _learn = kv[1]
			"weights": _weights = kv[1]
			"epsilon": _epsilon = float(kv[1])
			"force": _force = int(kv[1])
			"margin": _margin = float(kv[1])
			"hold": _hold = float(kv[1])
			"cue": _cue = kv[1]
			"out": _out = kv[1]
			"verbose": _verbose = int(kv[1]) != 0
			"run-on": _run_on = int(kv[1]) != 0
			"defence": _defence = kv[1]
			"def-lag": _def_lag = float(kv[1])
	_started = Time.get_ticks_msec()
	if get_tree().node_added.is_connected(Highlights._on_node_added):
		get_tree().node_added.disconnect(Highlights._on_node_added)
	seed(_seed)
	HighlightPrefs.transient = true
	GameState.career_active = false
	GameState.mode = GameState.Mode.KICK_TO_KICK
	GameState.phase = GameState.Phase.PLAY
	AIBrain.use_mark_cue_model = _cue == "mlp"

	add_child(FIELD_SCENE.instantiate())
	_ball = BALL_SCENE.instantiate() as Ball
	_ball.position = Vector3(0.0, 0.5, 40.0)
	add_child(_ball)
	_ball.landed.connect(func(_speed: float) -> void:
		if _stage == Stage.FLIGHT:
			_finish("ground", null))
	_kicker = _spawn(Tuning.Team.HOME, KICKER_SLOT)
	for i in FORWARDS:
		_forwards.append(_spawn(Tuning.Team.HOME, FORWARD_SLOT + i))
	for i in FORWARDS:
		_defenders.append(_spawn(Tuning.Team.AWAY, DEFENDER_SLOT + i))
	_kicker.ball_disposed.connect(_on_disposed)
	_choices.resize(DqlState.CHOICES)

	_policy.forced = _force
	_policy.epsilon = _epsilon
	_policy.margin = _margin
	_policy.interval_frames = roundi((_hold if _hold > 0.0 else HOLD_DEFAULT) * Engine.physics_ticks_per_second)
	_policy.rng.seed = hash("dql %d" % _seed)
	if _weights != "":
		_policy.net = DqlNet.load_file(_weights)
		if _policy.net == null or _policy.net.input_size() != DqlState.SIZE \
				or _policy.net.output_size() != DqlState.CHOICES:
			printerr("dql_drill: %s does not fit DqlState" % _weights)
			get_tree().quit(1)
			return
	_policy.decided.connect(_on_decided)
	if DisplayServer.get_name() != "headless":
		_add_view()


func _spawn(team: Tuning.Team, number: int) -> PlayerController:
	var p := PLAYER_SCENE.instantiate() as PlayerController
	p.team = team
	var rig := p.get_node("Rig") as HumanoidRig
	rig.away_kit = team == Tuning.Team.AWAY
	rig.guernsey_number = number + 1
	p.formation_index = number
	# Apart from everyone before the first rep puts him in his place.
	p.position = Vector3(-40.0 + _players.size() * 3.0, 0.0, -30.0)
	add_child(p)
	p.body_mass = Tuning.PLAYER_DEFAULT_MASS_KG
	p.set_brain(PlayerBrain.new())
	p.mark_caught.connect(_on_marked.bind(p))
	_players.append(p)
	return p


func _brain(brain: AIBrain, p: PlayerController, home: Vector3) -> AIBrain:
	brain.ball = _ball
	brain.home_position = home
	brain.attack_direction = 1.0 if p.team == Tuning.Team.HOME else -1.0
	brain.lateral_bias = Settings.BALL_MOVEMENT_BIAS[Settings.BallMovementPreference.MUTUAL]
	brain.press_intensity = Settings.DEFENSIVE_PRESSURE_INTENSITY[Settings.DefensivePressure.BALANCED]
	brain.reaction_scale = 1.0
	p.set_brain(brain)
	return brain


func _place(p: PlayerController, at: Vector3, look: Vector3) -> void:
	p.drop_ball()
	p.global_position = at
	p.velocity = Vector3.ZERO
	p.reset_stamina()
	p.face_toward(look)


func _start_rep() -> void:
	_rep += 1
	seed(hash([_seed, _rep]))   # the AI's own dice too
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("drill %d %d" % [_seed, _rep])
	var from := Vector3(rng.randf_range(KICKER_X.x, KICKER_X.y), 0.0, rng.randf_range(-KICKER_Z, KICKER_Z))
	var spots: Array[Vector3] = []
	while spots.size() < FORWARDS:
		var at := from + Vector3(rng.randf_range(AHEAD.x, AHEAD.y), 0.0, rng.randf_range(-SPREAD, SPREAD))
		at = AIBrain._inside_ground(at)
		var clear := true
		for other in spots:
			clear = clear and other.distance_to(at) >= APART
		# The range shrinks against the boundary, so don't insist for ever.
		if clear or rng.randf() < 0.05:
			spots.append(at)
	var goal := Vector3(Tuning.FIELD_HALF_LENGTH, 0.0, 0.0)
	_place(_kicker, from, goal)
	var kicker := _brain(KickerBrain.new(), _kicker, from) as KickerBrain
	kicker.forwards = _forwards
	kicker.look_after = rng.randf_range(LOOK_AFTER.x, LOOK_AFTER.y)
	# Nearer than this is a handball in a match, and under 15 m is no mark.
	kicker.handball_max = Tuning.AI_KICK_MIN - 0.5
	for i in FORWARDS:
		_place(_forwards[i], spots[i], from)
		var forward := _brain(ForwardBrain.new(), _forwards[i], spots[i]) as ForwardBrain
		forward.policy = _policy if _learn != "none" else null
		var behind := AIBrain._inside_ground(spots[i] + Vector3(Tuning.AI_FLOW_MARK_GAP, 0.0, rng.randf_range(-1.5, 1.5)))
		_place(_defenders[i], behind, from)
		if _defence == "match":
			_brain(AIBrain.new(), _defenders[i], behind)
		else:
			var minder := _brain(DefenderBrain.new(), _defenders[i], behind) as DefenderBrain
			minder.man = _forwards[i]
			minder.delay = _def_lag
		# Players are on the move when the kicker takes it, as in a match: he
		# and the man minding him, the same way.
		var going := Vector3.FORWARD.rotated(Vector3.UP, rng.randf_range(0.0, TAU)) \
			* rng.randf_range(0.0, START_SPEED)
		_forwards[i].velocity = going
		_defenders[i].velocity = going
	_ball.reset_at(from + Vector3(0.7, 1.0, 0.0))
	_kicker.give_possession(_ball)
	_kicker.grant_protection(DEADLINE + 2.0)
	_target = null
	_stage = Stage.HOLD
	_clock = 0.0
	if _camera != null:
		_camera.position = from + Vector3(-20.0, 17.0, 0.0)
		_camera.look_at(from + Vector3(22.0, 0.0, 0.0))


func _on_disposed(action: Tuning.Action) -> void:
	if _stage != Stage.HOLD:
		return
	if action != Tuning.Action.KICK:
		_finish("no_kick", null)
		return
	_stage = Stage.FLIGHT
	_clock = 0.0
	_kicks += 1
	_release_x = _ball.global_position.x
	_kick_from = _ball.global_position
	_target = (_kicker.brain() as KickerBrain).chosen
	if _target != null:
		_picked[_target] = int(_picked.get(_target, 0)) + 1
		if _run_on:
			(_target.brain() as ForwardBrain).expect_kick()
		var near := INF
		for d in _defenders:
			near = minf(near, d.global_position.distance_to(_target.global_position))
		_open += near


func _on_marked(_tier: Tuning.Action, legal_mark: bool, p: PlayerController) -> void:
	if _stage != Stage.FLIGHT or not legal_mark:
		return
	if p.team == Tuning.Team.HOME:
		var gain := (_ball.global_position.x - _release_x) / 50.0
		_gain += gain
		_team_marks += 1
		_own_marks[p] = int(_own_marks.get(p, 0)) + 1
		_own_value[p] = float(_own_value.get(p, 0.0)) + 1.0 + gain
		_finish("mark", p)
	else:
		_finish("intercept", p)


func _finish(outcome: String, who: PlayerController) -> void:
	if _stage == Stage.SETTLING:
		return
	if outcome == "intercept" or (outcome == "gather" and who != null and who.team == Tuning.Team.AWAY):
		outcome = "intercept"
		if _target != null:
			_cut_off[_target] = int(_cut_off.get(_target, 0)) + 1
	_outcomes[outcome] += 1
	if _verbose:
		_print_rep(outcome)
	_hash = hash([_hash, outcome, _ball.global_position.snappedf(0.001)])
	for p in _players:
		_hash = hash([_hash, p.global_position.snappedf(0.001)])
	_stage = Stage.SETTLING
	_clock = 0.0
	if _label != null:
		_label.text = "rep %d: %s    marked %d of %d kicks" % [_rep, outcome.replace("_", " "), _team_marks, _kicks]


func _physics_process(delta: float) -> void:
	if _policy == null or _choices.is_empty():
		return
	_sim += delta
	_clock += delta
	match _stage:
		Stage.HOLD:
			if _clock > DEADLINE or (_clock > 0.5 and not _kicker.is_carrying()):
				_finish("no_kick", null)
		Stage.FLIGHT:
			var holder := _ball.holder() as PlayerController
			var at := _ball.global_position
			if holder != null and holder != _kicker:
				_finish("gather", holder)
			elif pow(at.x / Tuning.FIELD_HALF_LENGTH, 2.0) + pow(at.z / Tuning.FIELD_HALF_WIDTH, 2.0) > 1.0:
				_finish("out", null)
			elif _clock > FLIGHT_LIMIT:
				_finish("ground", null)
		Stage.SETTLING:
			if _clock < SETTLE:
				return
			if _clock < RECOVER_LIMIT and _players.any(func(p: PlayerController) -> bool: return p.is_ragdolled()):
				return
			if _rep >= _reps:
				_report()
				set_physics_process(false)
				get_tree().quit()
				return
			_start_rep()


func _print_rep(outcome: String) -> void:
	if _target == null:
		print("rep %d: %s after %.1f s" % [_rep, outcome, _clock])
		return
	var at := _ball.global_position
	var flat := func(a: Vector3, b: Vector3) -> float: return Vector2(a.x - b.x, a.z - b.z).length()
	var near := func(side: Array[PlayerController]) -> float:
		var best := INF
		for p in side:
			best = minf(best, flat.call(p.global_position, at))
		return best
	print("rep %d: %-9s kick %4.1f m in %.1f s, ball %.1f m up; target %4.1f m from it, nearest forward %4.1f, defender %4.1f" % [
		_rep, outcome, flat.call(_kick_from, at), _clock, at.y,
		flat.call(_target.global_position, at), near.call(_forwards), near.call(_defenders)])


## The same row as dql_match writes, so one learner reads both. "chain" is the
## rep, which ends the episode; what the drill has no use for stays 0.
func _on_decided(player: PlayerController, state: PackedFloat32Array, choice: int) -> void:
	_decisions += 1
	_choices[choice] += 1
	if _out == "":
		return
	var pos := player.global_position
	var mate := SpatialQuery.nearest_teammate(player)
	var near := SpatialQuery.nearest_opponent_distance(player)
	var holder := _ball.holder() as PlayerController
	var terms := {
		"territory": _gain,   # ground the drill's marks have won, /50
		"marks_for": _team_marks,
		"marks_against": _outcomes["intercept"],
		"own_marks": float(_own_marks.get(player, 0)),
		"crowded": 1.0 if mate != null and pos.distance_to(mate.global_position) < DqlMatch.CROWDED else 0.0,
		"nearest_opp": near,
		"we_hold": 1.0,
		"to_carrier": pos.distance_to(holder.global_position) if holder != null else -1.0,
		"own_value": float(_own_value.get(player, 0.0)),
		"cut_off": float(_cut_off.get(player, 0)),
		"potential": DqlState.pass_score(holder, player, 1.0) if holder != null else 0.0,
		"chain": float(_rep),
		"picked": float(_picked.get(player, 0)),
	}
	_rows.append_array([float(_players.find(player)), float(Engine.get_physics_frames()), 1.0, float(choice)])
	_rows.append_array(state)
	for term: String in DqlMatch.TERMS:
		_rows.append(float(terms.get(term, 0.0)))


func _report() -> void:
	if _out != "":
		var file := FileAccess.open(_out, FileAccess.WRITE)
		if file == null:
			printerr("dql_drill: cannot write %s" % _out)
		else:
			file.store_buffer(_rows.to_byte_array())
			file.close()
	var per_rep := 1.0 / maxi(_rep, 1)
	print("DQL_MATCH " + JSON.stringify({
		"seed": _seed, "reps": _rep, "seconds": snappedf(_sim, 0.1), "learn": _learn,
		"decisions": _decisions, "choices": Array(_choices),
		"state_size": DqlState.SIZE, "terms": DqlMatch.TERMS, "head": DqlMatch.HEAD,
		"wall_s": (Time.get_ticks_msec() - _started) / 1000.0, "hash": _hash,
		"outcomes": _outcomes,
		# Per rep, so runs of any length compare. The forwards first; the
		# defenders have nothing of their own to report.
		"teams": [{
			"learns": _learn != "none",
			"marks": _team_marks * per_rep,
			"targeted": _kicks * per_rep,
			"cut_off": _outcomes["intercept"] * per_rep,
			"no_kick": _outcomes["no_kick"] * per_rep,
			"mark_gain": _gain * per_rep,
			"openness": _open / maxi(_kicks, 1),
		}, {"learns": false}],
	}))


func _add_view() -> void:
	var world := WorldEnvironment.new()
	world.environment = load("res://materials/broadcast_environment.tres")
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, 35.0, 0.0)
	sun.shadow_enabled = true
	add_child(sun)
	_camera = Camera3D.new()
	_camera.fov = 60.0
	add_child(_camera)
	_camera.make_current()
	var layer := CanvasLayer.new()
	add_child(layer)
	_label = Label.new()
	_label.position = Vector2(24.0, 18.0)
	_label.add_theme_font_size_override(&"font_size", 24)
	layer.add_child(_label)
