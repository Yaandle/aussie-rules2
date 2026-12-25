extends Node3D

## Dev probe: what a match does to a body (2026-12-25). An all-AI Full Game,
## headless (the ai_flow_check setup), with every player's body_hit signal
## tallied into a CareerHealth.Load the way full_game.gd tallies your player's in
## Career. At the end it says, per player and in all, how many falls and knocks
## a match gives, what that costs in health (CareerHealth.match_damage()) and how
## often it would injure a fresh body (100 %) and a worn one (45 %). It is what
## the Tuning.CAREER_BODY_* and CAREER_INJURY_* numbers were set against: AI v AI
## is not a human, but it is the same physics, and a human who is in the packs
## meets about as much contact as an AI midfielder.
##
##   Godot_console.exe --headless --path . res://scenes/dev/body_load_probe.tscn --fixed-fps 60 -- --seconds=600 --seed=1
##
## One summary line out, `BODY_LOAD ...`, then the five hardest-hit players.

const FULL_GAME := "res://scenes/modes/full_game.tscn"

var _seconds := 600.0
var _game: Node
var _sim := 0.0
var _loads := {}


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"seconds": _seconds = float(kv[1])
			"seed": seed(int(kv[1]))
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
	for p: PlayerController in PlayerRegistry.all():
		var load := CareerHealth.Load.new()
		_loads[p] = load
		p.body_hit.connect(load.add)


func _physics_process(delta: float) -> void:
	_sim += delta
	if _sim >= _seconds:
		_report()
		set_physics_process(false)
		get_tree().quit()


func _report() -> void:
	var rows: Array[Dictionary] = []
	var injured_fresh := 0
	var injured_worn := 0
	var index := 0
	for p: PlayerController in _loads:
		var load: CareerHealth.Load = _loads[p]
		var data := load.to_dict()
		var damage := CareerHealth.match_damage(data)
		rows.append({"who": "%s #%d" % ["H" if p.team == Tuning.Team.HOME else "A", index],
			"falls": load.falls, "contacts": load.contacts, "worst": load.worst, "damage": damage})
		var fresh := CareerHealth.resolve_match(data, 100.0, "probe-fresh-%d" % index)
		var worn := CareerHealth.resolve_match(data, 45.0, "probe-worn-%d" % index)
		injured_fresh += 0 if (fresh["injury"] as Dictionary).is_empty() else 1
		injured_worn += 0 if (worn["injury"] as Dictionary).is_empty() else 1
		index += 1
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["damage"] > b["damage"])
	var damages: Array[float] = []
	var falls := 0
	var contacts := 0
	for row in rows:
		damages.append(float(row["damage"]))
		falls += int(row["falls"])
		contacts += int(row["contacts"])
	damages.sort()
	var n := maxi(rows.size(), 1)
	print("BODY_LOAD seconds=%d players=%d falls/player=%.1f contacts/player=%.1f damage mean=%.1f p50=%.1f p90=%.1f max=%.1f injured_fresh=%d/%d injured_at_45=%d/%d" % [
		int(_sim), rows.size(), float(falls) / n, float(contacts) / n,
		_sum(damages) / n, damages[damages.size() / 2], damages[int(damages.size() * 0.9)],
		damages[damages.size() - 1], injured_fresh, rows.size(), injured_worn, rows.size()])
	for i in mini(5, rows.size()):
		print("  top %d  %s  falls=%d contacts=%d worst=%.2f damage=%.1f" % [i + 1, rows[i]["who"],
			rows[i]["falls"], rows[i]["contacts"], rows[i]["worst"], rows[i]["damage"]])


static func _sum(values: Array[float]) -> float:
	var total := 0.0
	for v in values:
		total += v
	return total
