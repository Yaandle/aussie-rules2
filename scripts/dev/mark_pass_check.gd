extends Node3D

## Dev check: do the AI's pass kicks after a mark (or a free) reach the man?
## Runs an all-AI Full Game headless (goal_kick_check's setup), follows every
## AI pass kick to where it first comes down or is taken, and says who got it.
##
## By default it stages marks up the ground, out of shooting range, one at a
## time (the walk-back, the man on the mark and the protected zone as a real
## one) and lets the brain do what it does. --live plays the match untouched
## instead and follows every AI pass kick, split into those after a walk-back
## and the rest (open play), and notes every shot at goal too.
##
## It also notes, for each kick, what held the stance up while the brain's hold
## timer ran (PlayerController starts no stance through an action, a stun or a
## walk-back): the cause of a boot with less on it than was planned.
##
## Per kick:
##   charge   planned by the brain / actually on the ball at release
##   carry    flat distance the launch flies (the aiming line's model), against
##            the distance to the point the brain aimed at
##   short    how far short of the receiver, along the line to him, the ball
##            first came down or was taken (negative: past him)
##   miss     flat distance from him at that moment
##   who      receiver, another mate, opponent, or nobody in FOLLOW_TIME
##   blocked  physics frames of the hold the stance was not live, by reason
## A shot at goal has no receiver: "reach" against "aim" (the spot on the goal
## line) says whether it had the legs.
##
## Switches, all as `-- --name=value`: seconds, seed, rounds, difficulty
## (0..3, default NORMAL), model (a HumanoidRig id, default 8thbuild), live,
## verbose. The saved character profile is ignored: the body and the stats both
## change how far a kick carries (a run with "10thbuild" saved released at about
## 3 m/s, not 0.5, and overshot).
##
##   Godot_console.exe --headless --path . res://scenes/dev/mark_pass_check.tscn --fixed-fps 60 -- --rounds=3 --seed=1
##   Godot_console.exe --headless --path . res://scenes/dev/mark_pass_check.tscn --fixed-fps 60 -- --live --seconds=600 --seed=1

const FULL_GAME := "res://scenes/modes/full_game.tscn"
## Staged marks: metres down the ground from the goal line being attacked (all
## past the longest shooting range) and metres off the middle.
const STAGE_DOWN := [65.0, 80.0, 95.0, 110.0]
const STAGE_LATERAL := [-30.0, 0.0, 30.0]
## A staged kicker who still has the ball after this long is given up on (s).
const STAGE_TIME := 12.0
const FOLLOW_TIME := 6.0

var _rounds := 3
var _seconds := 600.0
var _live := false
var _verbose := false
var _difficulty := 1
var _model := "8thbuild"
var _sim := 0.0
var _wait := 2.0
var _game: Node
var _ball: Ball
var _field: Field
var _queue: Array = []       # [team, down, lateral]
var _staged := {}            # {shooter, t} while a staged mark is waiting on its disposal
var _kick := {}              # the pass kick in the air
var _struck := {}            # kicker -> what his brain meant when the swing began
var _walked := {}            # carrier -> sim time his walk-back ended (INF: still walking)
var _commits := {}           # carrier -> pass kicks his brain has committed to this possession
var _committed := {}         # carrier -> a kick was pending on the last frame
var _blocked := {}           # carrier -> {reason: frames} for the kick pending
var _shots: Array[Dictionary] = []
var _results: Array[Dictionary] = []
## What a walk-back possession ended in.
var _ends := {"pass_kick": 0, "other_kick": 0, "handball": 0, "lost": 0, "held": 0}


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		match kv[0]:
			"seconds": _seconds = float(kv[1])
			"seed": seed(int(kv[1]))
			"rounds": _rounds = int(kv[1])
			"difficulty": _difficulty = clampi(int(kv[1]), 0, Settings.Difficulty.size() - 1)
			"model": _model = kv[1]
			"live": _live = true
			"verbose": _verbose = true
	# Set, never saved: the player's own profile stays as it was.
	CharacterProfile.model_id = _model
	CharacterProfile.speed = Tuning.CHARACTER_SPEED_DEFAULT
	CharacterProfile.height = Tuning.CHARACTER_HEIGHT_DEFAULT
	CharacterProfile.kick_power = Tuning.CHARACTER_KICK_POWER_DEFAULT
	CharacterProfile.kick_accuracy = Tuning.CHARACTER_KICK_ACCURACY_DEFAULT
	CharacterProfile.agility = Tuning.CHARACTER_AGILITY_DEFAULT
	CharacterProfile.jump = Tuning.CHARACTER_JUMP_DEFAULT
	HighlightPrefs.transient = true
	# No full-match recording: it would overwrite the player's last match.replay.
	HighlightPrefs._ensure()
	HighlightPrefs._full_match = false
	GameState.career_active = false
	# The longest quarter, so full time never swaps this scene out mid-run.
	Settings.quarter_length_index = Tuning.QUARTER_LENGTH_OPTIONS.size() - 1
	Settings.quick_difficulty = _difficulty as Settings.Difficulty
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if human != null:
		var slot: int = (_game.get("_home_players") as Array).find(human)
		human.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
			_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
		ControlMode.set_controlled_player(Tuning.Team.HOME, null)
	var squad := RosterGenerator.difficulty_squad(Settings.quick_away_name(), _difficulty)
	var home: Array = _game.get("_home_players")
	for i in mini(home.size(), squad.size()):
		var e := squad[i]
		_game.call("_apply_stats", home[i], float(e["speed"]), float(e["agility"]),
			float(e["kick_power"]), float(e["kick_accuracy"]), float(e["height"]), float(e["jump"]))
	_ball = _game.get("_ball") as Ball
	_field = _game.get("_field") as Field
	_ball.gathered.connect(_on_gathered)
	_ball.landed.connect(_on_landed)
	MatchState.score_changed.connect(func(_t: Tuning.Team) -> void: _finish("nobody"))
	for p: PlayerController in PlayerRegistry.all():
		p.ball_disposed.connect(_on_disposed.bind(p))
		p.action_started.connect(_on_action.bind(p))
		var brain := p.brain() as AIBrain
		if brain != null:
			brain.pass_released.connect(func(_r: PlayerController, use_kick: bool) -> void:
				if use_kick:
					_commits[p] = int(_commits.get(p, 0)) + 1)
	if _live:
		return
	for r in _rounds:
		for down: float in STAGE_DOWN:
			for z: float in STAGE_LATERAL:
				for team in [Tuning.Team.HOME, Tuning.Team.AWAY]:
					_queue.append([team, down, z])


func _physics_process(delta: float) -> void:
	_sim += delta
	# Runs before the players' own tick, so what is noted here still stands when
	# one of them lets go of the ball later in the same frame.
	for p: PlayerController in PlayerRegistry.all():
		if not p.is_carrying():
			_walked.erase(p)
			_commits.erase(p)
		elif p.is_retreating_from_mark():
			_walked[p] = INF
		elif _walked.get(p, 0.0) == INF:
			_walked[p] = _sim
		_watch_stance(p)
	if not _kick.is_empty() and _sim - float(_kick.t) > FOLLOW_TIME:
		_finish("nobody")
	if _live:
		if _sim >= _seconds:
			_report()
		return
	if not _staged.is_empty():
		var shooter := _staged.shooter as PlayerController
		var age := _sim - float(_staged.t)
		if age > 0.2 and not shooter.is_carrying():
			_end_staged("lost")
		elif age > STAGE_TIME:
			_end_staged("held")
		return
	if not _kick.is_empty():
		return
	_wait -= delta
	if _wait > 0.0:
		return
	if _queue.is_empty():
		_report()
		return
	_stage()


## While his brain has a kick pending, count the frames PlayerController could
## not have been charging it.
func _watch_stance(p: PlayerController) -> void:
	var brain := p.brain() as AIBrain
	if brain == null or not brain._kick_committed or not p.is_carrying():
		_committed[p] = false
		return
	if not _committed.get(p, false):
		_committed[p] = true
		_blocked[p] = {}
	var why := _why_blocked(p)
	if why != "":
		_blocked[p][why] = int(_blocked[p].get(why, 0)) + 1


## What stops the stance running this tick (PlayerController._update_charge), or "".
static func _why_blocked(p: PlayerController) -> String:
	if p.is_retreating_from_mark():
		return "walk"
	if p.current_action() != Tuning.Action.NONE:
		return str(Tuning.Action.find_key(p.current_action()))
	if float(p.get("_stun_timer")) > 0.0:
		return "stun"
	if not p.is_kick_aiming():
		return "no_stance"
	return ""


func _stage() -> void:
	if GameState.phase != GameState.Phase.PLAY or MatchState.seconds_remaining < 20.0 \
			or _game.call("_after_siren_active"):
		_wait = 1.0
		return
	var item: Array = _queue.pop_front()
	var team: Tuning.Team = item[0]
	var dir := 1.0 if team == Tuning.Team.HOME else -1.0
	var spot := Vector3(_field.goal_line_x(int(dir)) - dir * float(item[1]), 0.0, float(item[2]))
	var squad: Array = _game.get("_home_players") if team == Tuning.Team.HOME else _game.get("_away_players")
	var shooter: PlayerController = _game.call("_nearest_player", squad, spot)
	shooter.velocity = Vector3.ZERO
	shooter.face_toward(Vector3(_field.goal_line_x(int(dir)), 0.0, 0.0))
	_game.call("_award_possession_at", spot, shooter, true)
	shooter.note_legal_mark()
	_walked.erase(shooter)
	_commits.erase(shooter)
	_staged = {"shooter": shooter, "t": _sim}


## A staged mark is over: how it ended, and a breather before the next one.
func _end_staged(how: String) -> void:
	_ends[how] += 1
	if _verbose:
		print("MARK_PASS ended: %s" % how)
	_staged = {}
	_wait = 3.0


## The brain goes on deciding through the swing (the ball is still in his
## hands), so what this kick was meant to do is read as the swing starts, not as
## the ball leaves.
func _on_action(action: Tuning.Action, by: PlayerController) -> void:
	var brain := by.brain() as AIBrain
	if action != Tuning.Action.KICK or brain == null:
		return
	var receiver: PlayerController = null
	if is_instance_valid(brain._kick_receiver):
		receiver = brain._kick_receiver
	var aim_point := brain._kick_aim_point
	var at_goal := absf(absf(aim_point.x) - absf(_field.goal_line_x(1))) < 0.01 and absf(aim_point.z) < 30.0
	_struck[by] = {"receiver": receiver, "planned": brain._kick_charge_planned,
		"aim_point": aim_point, "commits": int(_commits.get(by, 0)),
		"kind": "pass" if receiver != null else ("shot" if at_goal else "other"),
		"blocked": (_blocked.get(by, {}) as Dictionary).duplicate()}


func _on_disposed(action: Tuning.Action, by: PlayerController) -> void:
	if action != Tuning.Action.KICK and action != Tuning.Action.HANDBALL:
		return
	_finish("nobody")
	var staged: bool = not _staged.is_empty() and by == _staged.shooter
	if not _live and not staged:
		return
	var walked := _walked.has(by)
	var meant: Dictionary = _struck.get(by, {}) if action == Tuning.Action.KICK else {}
	_struck.erase(by)
	var receiver: PlayerController = null
	if not meant.is_empty() and is_instance_valid(meant.receiver):
		receiver = meant.receiver
	if walked:
		var how := "handball" if action == Tuning.Action.HANDBALL \
			else ("pass_kick" if receiver != null else "other_kick")
		if staged:
			_end_staged(how)
		else:
			_ends[how] += 1
	elif staged:
		_end_staged("lost")
	if meant.is_empty():
		return
	var release := _ball.global_position
	var points: Array = by._kick_trajectory._simulate(release, _ball.linear_velocity)
	var landing: Vector3 = points[points.size() - 1]
	if receiver == null:
		var shot := {"walked": walked, "kind": meant.kind, "planned": meant.planned, "charge": by.kick_charge(),
			"aim": _flat((meant.aim_point as Vector3) - release), "reach": _flat(landing - release),
			"blocked": meant.blocked}
		_shots.append(shot)
		if _verbose:
			print("MARK_PASS %s walked=%s charge=%.2f/%.2f aim=%.1f reach=%.1f blocked=%s" % [shot.kind,
				walked, shot.charge, shot.planned, shot.aim, shot.reach, _reasons(shot.blocked)])
		return
	var flat_v := Vector3(_ball.linear_velocity.x, 0.0, _ball.linear_velocity.z).normalized()
	_kick = {
		"by": by, "team": by.team, "receiver": receiver, "t": _sim, "release": release,
		"walked": walked, "since_walk": _sim - float(_walked[by]) if walked else -1.0,
		"planned": meant.planned, "charge": by.kick_charge(),
		"aim": _flat((meant.aim_point as Vector3) - release), "reach": _flat(landing - release),
		"run": Vector3(by.velocity.x, 0.0, by.velocity.z).dot(flat_v),
		"commits": meant.commits, "blocked": meant.blocked,
	}


## The first time the ball comes down, or the take if that is sooner.
func _mark_spot(at: Vector3) -> void:
	if _kick.has("miss") or not is_instance_valid(_kick.receiver):
		return
	var release: Vector3 = _kick.release
	var to_him: Vector3 = (_kick.receiver as PlayerController).global_position - release
	to_him.y = 0.0
	var went := at - release
	went.y = 0.0
	_kick.short = to_him.length() - went.dot(to_him.normalized())
	_kick.miss = (went - to_him).length()


func _on_landed(_speed: float) -> void:
	# The launch itself starts on the ground side of is_airborne() for nobody, but
	# give it a moment clear of the boot all the same.
	if not _kick.is_empty() and _sim - float(_kick.t) > 0.2:
		_mark_spot(_ball.global_position)


func _on_gathered(by: Node3D) -> void:
	if _kick.is_empty() or not (by is PlayerController):
		return
	var who := by as PlayerController
	_mark_spot(who.global_position)
	if who == _kick.receiver:
		_finish("receiver")
	elif who == _kick.by:
		_finish("nobody")
	else:
		_finish("mate" if who.team == _kick.team else "opp")


func _finish(who: String) -> void:
	if _kick.is_empty():
		return
	_mark_spot(_ball.global_position)
	var k := _kick
	_kick = {}
	_wait = maxf(_wait, 3.0)
	if not k.has("miss"):
		return
	k.who = who
	_results.append(k)
	if _verbose:
		print("MARK_PASS kick walked=%s since_walk=%.2f commits=%d charge=%.2f/%.2f aim=%.1f reach=%.1f run=%.1f short=%.1f miss=%.1f %s blocked=%s" % [
			k.walked, k.since_walk, k.commits, k.charge, k.planned, k.aim, k.reach, k.run, k.short, k.miss, who,
			_reasons(k.blocked)])


static func _reasons(blocked: Dictionary) -> String:
	var parts: Array[String] = []
	for why: String in blocked:
		parts.append("%s:%d" % [why, blocked[why]])
	return "-" if parts.is_empty() else ",".join(parts)


## Of the kicks that left with less than planned, how many had their stance held
## up, and by what; and how many on-plan ones did.
func _cause(label: String, rows: Array) -> void:
	var under := rows.filter(_under_plan)
	var held := func(k: Dictionary) -> bool: return not (k.blocked as Dictionary).is_empty()
	var by_reason := {}
	for k: Dictionary in under:
		for why: String in k.blocked:
			by_reason[why] = int(by_reason.get(why, 0)) + 1
	var rest := rows.size() - under.size()
	print("MARK_PASS %s: n=%d under plan %d, stance held up in %d of them %s; held up in %d of the %d on plan" % [
		label, rows.size(), under.size(), under.filter(held).size(), str(by_reason),
		rows.filter(held).size() - under.filter(held).size(), rest])


static func _under_plan(k: Dictionary) -> bool:
	return float(k.charge) < float(k.planned) - 0.05


static func _flat(v: Vector3) -> float:
	return Vector2(v.x, v.z).length()


static func _median(values: Array) -> float:
	if values.is_empty():
		return 0.0
	values.sort()
	return values[values.size() / 2]


func _summary(label: String, rows: Array) -> void:
	var n := rows.size()
	if n == 0:
		print("MARK_PASS %s: no pass kicks" % label)
		return
	var sums := {"planned": 0.0, "charge": 0.0, "aim": 0.0, "reach": 0.0, "run": 0.0, "short": 0.0, "miss": 0.0}
	var who := {"receiver": 0, "mate": 0, "opp": 0, "nobody": 0}
	var under := 0      # left the boot with clearly less charge than planned
	var shorts := []
	var misses := []
	for k: Dictionary in rows:
		for key: String in sums:
			sums[key] += float(k[key])
		who[k.who] += 1
		under += 1 if float(k.charge) < float(k.planned) - 0.05 else 0
		shorts.append(float(k.short))
		misses.append(float(k.miss))
	var short_5 := shorts.filter(func(s: float) -> bool: return s > 5.0).size()
	print("MARK_PASS %s: n=%d charge %.2f of %.2f planned (under plan %d)  carry %.1f m for %.1f m aimed  run %.1f m/s" % [
		label, n, sums.charge / n, sums.planned / n, under, sums.reach / n, sums.aim / n, sums.run / n])
	print("MARK_PASS %s: short of him mean %.1f median %.1f m (over 5 m short %d, %.0f%%)  miss mean %.1f median %.1f m" % [
		label, sums.short / n, _median(shorts), short_5, 100.0 * short_5 / n, sums.miss / n, _median(misses)])
	print("MARK_PASS %s: receiver %d (%.0f%%)  mate %d (%.0f%%)  opp %d (%.0f%%)  nobody %d (%.0f%%)" % [label,
		who.receiver, 100.0 * who.receiver / n, who.mate, 100.0 * who.mate / n,
		who.opp, 100.0 * who.opp / n, who.nobody, 100.0 * who.nobody / n])


func _report() -> void:
	set_physics_process(false)
	_finish("nobody")
	_summary("after walk-back", _results.filter(func(k: Dictionary) -> bool: return k.walked))
	if _live:
		var open := _results.filter(func(k: Dictionary) -> bool: return not k.walked)
		_summary("open play", open)
		_cause("open play passes", open)
		var shots := _shots.filter(func(k: Dictionary) -> bool: return k.kind == "shot")
		_cause("shots at goal", shots)
		print("MARK_PASS shots at goal: flying short of the goal line %d of %d" % [shots.filter(
			func(k: Dictionary) -> bool: return float(k.reach) < float(k.aim)).size(), shots.size()])
	print("MARK_PASS walk-back possessions ended: %s" % str(_ends))
	get_tree().quit()
