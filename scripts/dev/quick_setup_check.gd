extends Node3D

## Dev check: the FULL GAME pregame DIFFICULTY and QUARTER LENGTH cards
## (2026-12-20). Both were inert placeholders; now:
##   difficulty   every AWAY player plays to RosterGenerator.difficulty_squad()
##                at Settings.quick_difficulty: the average OVERALL rises EASY <
##                NORMAL < HARD < ELITE, NORMAL sits round the all-defaults side
##                you play with, the stats vary player to player, and the
##                match puts exactly those stats on the AWAY players
##   teammates    from HARD up every HOME player but your own slot is lifted by
##                the level, never below what he played on; below HARD nothing
##                changes, and your own player is never boosted
##   quarter      MatchState.quarter_length and the opening clock follow
##                Settings.quarter_length_index; 3 MIN is on the card; a
##                settings file saved before 3 MIN existed (an index into the
##                old table) still reads as the length it meant
##
## Prints a table of average OVERALL per difficulty for the table in the commit.
## Settings are changed in memory only (Settings.save() is never called).
## Exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/quick_setup_check.tscn --fixed-fps 60

const FULL_GAME := "res://scenes/modes/full_game.tscn"

var _failures := 0


func _ready() -> void:
	HighlightPrefs.transient = true
	# No full-match recording: it would overwrite the user's last match.
	HighlightPrefs._ensure()
	HighlightPrefs._full_match = false
	GameState.career_active = false
	var saved_difficulty := Settings.quick_difficulty
	var saved_quarter := Settings.quarter_length_index
	var club := Settings.quick_away_name()

	# --- the squads, per difficulty
	var defaults := {"speed": Tuning.CHARACTER_SPEED_DEFAULT, "agility": Tuning.CHARACTER_AGILITY_DEFAULT,
		"kick_power": Tuning.CHARACTER_KICK_POWER_DEFAULT,
		"kick_accuracy": Tuning.CHARACTER_KICK_ACCURACY_DEFAULT, "jump": Tuning.CHARACTER_JUMP_DEFAULT}
	var default_ovr := RosterGenerator.overall(defaults)
	print("all-defaults OVERALL %d" % default_ovr)
	var last_avg := -1.0
	for d in Settings.Difficulty.size():
		var squad := RosterGenerator.difficulty_squad(club, d)
		var total := 0.0
		var lo := 100
		var hi := 0
		var speeds := {}
		for entry in squad:
			var ovr := RosterGenerator.overall(entry)
			total += ovr
			lo = mini(lo, ovr)
			hi = maxi(hi, ovr)
			speeds[snappedf(float(entry["speed"]), 0.01)] = true
		var avg := total / squad.size()
		print("%-7s avg OVR %5.1f  range %d-%d  avg HT %.0f" % [Settings.DIFFICULTY_NAMES[d], avg, lo, hi,
			_avg(squad, "height")])
		_report("%s is stronger than the level below" % Settings.DIFFICULTY_NAMES[d], avg > last_avg,
			"%.1f vs %.1f" % [avg, last_avg])
		_report("%s players differ from each other" % Settings.DIFFICULTY_NAMES[d], speeds.size() > 9,
			"%d distinct speeds of 18" % speeds.size())
		if d == Settings.Difficulty.NORMAL:
			_report("NORMAL averages round the defaults", absf(avg - default_ovr) <= 6.0,
				"%.1f vs %d" % [avg, default_ovr])
		last_avg = avg
	_report("a squad is the same every time (seeded)",
		RosterGenerator.difficulty_squad(club, 2) == RosterGenerator.difficulty_squad(club, 2), "")

	# --- your teammates, per difficulty
	var home_club := Settings.quick_home_name()
	var slot := Settings.home_human_slot
	var last_team_avg := -1.0
	for d in Settings.Difficulty.size():
		var lifted := 0
		var lowered := 0
		var yours_same := true
		var total := 0.0
		for i in Tuning.TEAM_SIZE:
			var base := RosterGenerator.quick_home_stats(home_club, Settings.Difficulty.NORMAL, i, slot)
			var now := RosterGenerator.quick_home_stats(home_club, d, i, slot)
			if i == slot:
				yours_same = now == base
				continue
			total += RosterGenerator.overall(now)
			if now != base:
				lifted += 1
			for key: String in base:
				if float(now[key]) < float(base[key]) - 0.0001:
					lowered += 1
		var avg := total / (Tuning.TEAM_SIZE - 1)
		print("%-7s teammates avg OVR %5.1f" % [Settings.DIFFICULTY_NAMES[d], avg])
		var want := Tuning.TEAM_SIZE - 1 if d >= Tuning.QUICK_TEAMMATE_BOOST_FROM else 0
		_report("%s boosts %d teammates, none lower, not you" % [Settings.DIFFICULTY_NAMES[d], want],
			lifted == want and lowered == 0 and yours_same, "%d lifted, %d lowered" % [lifted, lowered])
		if d > Tuning.QUICK_TEAMMATE_BOOST_FROM:
			_report("%s teammates beat the level below" % Settings.DIFFICULTY_NAMES[d],
				avg > last_team_avg, "%.1f vs %.1f" % [avg, last_team_avg])
		last_team_avg = avg

	# --- 3 MIN is a choice, and old saves keep their meaning
	var names := Settings.quarter_length_names()
	_report("the card offers 2, 3, 5, 10 and 20 MIN", names == ["2 MIN", "3 MIN", "5 MIN", "10 MIN", "20 MIN"],
		str(names))
	var three := Settings.quarter_index_for_seconds(180.0)
	_report("3 MIN is 180 s", is_equal_approx(Tuning.QUARTER_LENGTH_OPTIONS[three], 180.0) and names[three] == "3 MIN", "")
	var from_old := []
	for old_index in 4:
		var secs: float = Tuning.QUARTER_LENGTH_OPTIONS[Settings.quarter_index_from_save(-1.0, old_index)]
		from_old.append(secs)
	_report("a file saved before 3 MIN existed reads as it did (index 1 was 5 MIN)",
		from_old == [120.0, 300.0, 600.0, 1200.0], str(from_old))
	_report("a file saved in seconds reads as seconds",
		Settings.quarter_index_from_save(180.0, 1) == three and Settings.quarter_index_from_save(1200.0, 0) == 4, "")

	# --- a match on HARD, 3 MIN quarters
	Settings.quick_difficulty = Settings.Difficulty.HARD
	Settings.quarter_length_index = three
	var game: Node = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(game)
	await get_tree().physics_frame
	var want_len: float = 180.0
	_report("quarter length follows the card", is_equal_approx(MatchState.quarter_length, want_len)
		and is_equal_approx(MatchState.seconds_remaining, want_len),
		"%.0f s, clock %.0f s" % [MatchState.quarter_length, MatchState.seconds_remaining])
	var squad := RosterGenerator.difficulty_squad(club, Settings.Difficulty.HARD)
	var away: Array = game.get("_away_players")
	var home: Array = game.get("_home_players")
	var matched := 0
	for i in away.size():
		var p: PlayerController = away[i]
		if is_equal_approx(p.speed_scale, float(squad[i]["speed"]) / Tuning.CHARACTER_SPEED_DEFAULT) \
				and is_equal_approx(p.kick_accuracy, float(squad[i]["kick_accuracy"])) \
				and is_equal_approx(p.jump_scale, float(squad[i]["jump"]) / Tuning.CHARACTER_JUMP_DEFAULT):
			matched += 1
	_report("every AWAY player has the HARD squad's stats", matched == away.size(),
		"%d of %d" % [matched, away.size()])
	var home_matched := 0
	for i in home.size():
		var p: PlayerController = home[i]
		var stats := RosterGenerator.quick_home_stats(home_club, Settings.Difficulty.HARD, i, slot)
		if is_equal_approx(p.speed_scale, float(stats["speed"]) / Tuning.CHARACTER_SPEED_DEFAULT) \
				and is_equal_approx(p.kick_power_scale, float(stats["kick_power"])) \
				and is_equal_approx(p.jump_scale, float(stats["jump"]) / Tuning.CHARACTER_JUMP_DEFAULT):
			home_matched += 1
	_report("every HOME player has his HARD stats", home_matched == home.size(),
		"%d of %d" % [home_matched, home.size()])
	game.queue_free()
	await get_tree().process_frame

	Settings.quick_difficulty = saved_difficulty
	Settings.quarter_length_index = saved_quarter
	print("quick_setup_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _avg(squad: Array[Dictionary], key: String) -> float:
	var total := 0.0
	for entry in squad:
		total += float(entry[key])
	return total / maxf(1.0, squad.size())


func _report(what: String, ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
	print("  [%s] %s%s" % ["ok" if ok else "FAIL", what, ("  (%s)" % detail) if detail != "" else ""])
