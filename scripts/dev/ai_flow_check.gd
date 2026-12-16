extends Node3D

## Dev check: how the ball moves in an all-AI Full Game, headless (the same
## setup as kick_turnover_check, no recorder or export). It follows every
## targeted pass (AIBrain.pass_released: a handball pressed or a kick's stance
## started at a named receiver) to the next player who gathers or marks the
## ball and says who that was:
##   to the receiver  - the pass went where it was aimed
##   another mate     - kept, not as aimed
##   an opponent      - a turnover
##   nobody           - out of bounds, a score or a stoppage first (6 s)
## and how far the ball came down from the receiver (the pass's miss, on
## the flat, where it was first gathered). Plus the pace of play: disposals
## a minute and the mean length of a run of the same side's disposals.
##
## AI v AI is not a human reading the play, so the numbers compare one build
## with another and don't predict a match. One run holds only ~100 passes, so
## differences of ten points are noise: use several seeds (the kick_turnover
## note, 2026-11-16, found the same).
##
## Switches, all as `-- --name=value`: seconds, seed, lead (0/1: PassLead and
## AIBrain.pass_lead, the lead passes), runs (0/1: AIBrain.offball_runs, the
## off-ball lead runs, when built), flow (0/1: AIBrain.offball_flow, the
## off-ball zone, pacing and facing), matchups (0/1: AIBrain.flow_matchups, man-on-man
## shadowing), gap / range / zpull / cpull / delay / hbfree / pressr (the flow's own
## numbers, AIBrain.flow_*). One line out, `AI_FLOW ...`.
##
##   Godot_console.exe --headless --path . res://scenes/dev/ai_flow_check.tscn --fixed-fps 60 -- --seconds=300 --seed=1 --lead=1

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const FOLLOW_SECONDS := 6.0

var _seconds := 300.0
var _game: Node
var _ball: Ball
var _sim := 0.0
## The pass being followed: {team, receiver, kick, dist, t, from} or empty.
var _pending := {}
## A receiver named by a brain, waiting for the controller's disposal event.
var _named := {}
var _stats := {
	"kick": _blank(), "handball": _blank(),
}
var _disposals := 0
var _chain_lengths: Array[int] = []
var _chain := 0
var _chain_team := -1


static func _blank() -> Dictionary:
	return {"n": 0, "receiver": 0, "mate": 0, "opp": 0, "none": 0, "miss_sum": 0.0, "miss_n": 0,
		"dist_sum": 0.0}


func _ready() -> void:
	var lead := true
	var runs := true
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"seconds": _seconds = float(kv[1])
			"seed": seed(int(kv[1]))
			"flow": AIBrain.offball_flow = kv[1] != "0"
			"matchups": AIBrain.flow_matchups = kv[1] != "0"
			"gap": AIBrain.flow_mark_gap = float(kv[1])
			"range": AIBrain.flow_man_range = float(kv[1])
			"zpull": AIBrain.flow_zone_pull = float(kv[1])
			"cpull": AIBrain.flow_carrier_pull = float(kv[1])
			"delay": AIBrain.flow_press_delay = float(kv[1])
			"hbfree": AIBrain.flow_handball_free = float(kv[1])
			"pressr": AIBrain.flow_pressure_radius = float(kv[1])
			"lead": lead = kv[1] != "0"
			"runs": runs = kv[1] != "0"
	PassLead.lead_enabled = lead
	AIBrain.pass_lead = lead
	AIBrain.offball_runs = runs
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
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
		p.ball_disposed.connect(_on_disposed.bind(p))
		var brain: Variant = p.get("_brain")
		if brain is AIBrain:
			(brain as AIBrain).pass_released.connect(_on_named.bind(p))


func _on_named(receiver: PlayerController, use_kick: bool, by: PlayerController) -> void:
	_named[by] = {"receiver": receiver, "kick": use_kick, "t": _sim}


func _on_disposed(action: Tuning.Action, by: PlayerController) -> void:
	if action != Tuning.Action.KICK and action != Tuning.Action.HANDBALL:
		return
	_disposals += 1
	if by.team == _chain_team:
		_chain += 1
	else:
		if _chain > 0:
			_chain_lengths.append(_chain)
		_chain = 1
		_chain_team = by.team
	_pending = {}
	var named: Variant = _named.get(by)
	_named.erase(by)
	if named == null or _sim - float(named.t) > 3.0 or not is_instance_valid(named.receiver):
		return   # a shot, a blind disposal or a pass that was not an AI pick
	var kind := "kick" if (action == Tuning.Action.KICK) else "handball"
	var st: Dictionary = _stats[kind]
	var dist := by.global_position.distance_to(named.receiver.global_position)
	st.n += 1
	st.dist_sum += dist
	_pending = {"team": by.team, "receiver": named.receiver, "kind": kind, "t": _sim}


func _on_gathered(by: Node3D) -> void:
	if _pending.is_empty() or not (by is PlayerController):
		return
	var st: Dictionary = _stats[_pending.kind]
	var who := by as PlayerController
	if who == _pending.receiver:
		st.receiver += 1
	elif who.team == _pending.team:
		st.mate += 1
	else:
		st.opp += 1
	if is_instance_valid(_pending.receiver):
		var r := _pending.receiver as PlayerController
		st.miss_sum += Vector2(who.global_position.x - r.global_position.x,
			who.global_position.z - r.global_position.z).length()
		st.miss_n += 1
	_pending = {}


func _physics_process(delta: float) -> void:
	_sim += delta
	if not _pending.is_empty() and _sim - float(_pending.t) > FOLLOW_SECONDS:
		(_stats[_pending.kind] as Dictionary).none += 1
		_pending = {}
	if _sim >= _seconds:
		_report()
		set_physics_process(false)
		get_tree().quit()


func _report() -> void:
	if _chain > 0:
		_chain_lengths.append(_chain)
	var chain_sum := 0
	for c in _chain_lengths:
		chain_sum += c
	var line := "AI_FLOW seconds=%d lead=%s" % [int(_seconds), PassLead.lead_enabled]
	var all := _blank()
	for kind: String in _stats:
		var st: Dictionary = _stats[kind]
		for key: String in st:
			all[key] += st[key]
		line += "  %s n=%d to_receiver=%d mate=%d opp=%d none=%d dist=%.1f miss=%.1f" % [kind, st.n,
			st.receiver, st.mate, st.opp, st.none, st.dist_sum / maxf(st.n, 1.0),
			st.miss_sum / maxf(st.miss_n, 1.0)]
	line += "  ALL n=%d to_receiver=%d (%.0f%%) kept=%d (%.0f%%) opp=%d (%.0f%%) miss=%.1f" % [all.n,
		all.receiver, 100.0 * all.receiver / maxf(all.n, 1.0),
		all.receiver + all.mate, 100.0 * (all.receiver + all.mate) / maxf(all.n, 1.0),
		all.opp, 100.0 * all.opp / maxf(all.n, 1.0), all.miss_sum / maxf(all.miss_n, 1.0)]
	line += "  disposals_per_min=%.1f chain=%.2f" % [_disposals * 60.0 / _seconds,
		float(chain_sum) / maxf(_chain_lengths.size(), 1.0)]
	# The box score both sides (MatchState, as the FULL TIME screen reads it):
	# tackle_press_check's match half, AI pressure before and after a change.
	var h := Tuning.Team.HOME
	var w := Tuning.Team.AWAY
	line += "  box tackles=%d/%d disposals=%d/%d marks=%d/%d" % [MatchState.tackles[h], MatchState.tackles[w],
		MatchState.kicks[h] + MatchState.handballs[h], MatchState.kicks[w] + MatchState.handballs[w],
		MatchState.marks[h], MatchState.marks[w]]
	print(line)
