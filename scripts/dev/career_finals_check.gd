extends Node

## Dev check: Career finals, player health, injuries and recovery
## (2026-12-25). Headless, in memory only: CareerFixtures switches
## CareerProfile.persist off first, so the real save is never written.
##
##   finals      the bracket maths (4 and 6 team series, byes, re-seeding, round
##               names), then a whole simmed season in every grade: the right
##               number of finalists and games, one premier, everyone else knocked
##               out once, no level scores; your own finals are real matches
##               (a win advances, a loss ends the season, a level score goes to
##               the higher seed, upgrades and career stats count but the season's
##               stats don't); the premiership earns the move up; a season is not
##               over, so cannot be started on or retired from, until the
##               finals are; a save that lacks its bracket rebuilds the same one
##   health      performance scale, what a match costs, when injuries can happen
##               (never to a fresh body without a huge hit), seeded and repeatable
##   recovery    each treatment's cost and effect, a repeat giving half, running out
##               of hours, the week turning over, what is refused
##   injuries    an injured player is sidelined, a sat-out round is simulated
##               with no game or stats for you and heals a game, physio, an
##               injection (play through it, then it flares), surgery (major
##               only, once), the off-season heals part of it
##   screens     Dashboard, Pregame, Match End, Season Summary, Edit Player in the
##               finals and injured states build without a script error
##
## Exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/career_finals_check.tscn

var _failures := 0


func _ready() -> void:
	_check_loaded_save()
	_check_bracket_maths()
	_check_seasons()
	_check_real_finals()
	_check_save_round_trip()
	_check_season_gates()
	_check_health_maths()
	_check_recovery()
	_check_injuries()
	await _check_screens()
	print("career_finals_check: %s" % ("all as expected" if _failures == 0 else "%d FAILED" % _failures))
	get_tree().quit(0 if _failures == 0 else 1)


func _report(what: String, ok: bool, detail := "") -> void:
	print("  %s  %s%s" % ["ok  " if ok else "FAIL", what, "" if detail.is_empty() or ok else "  (" + detail + ")"])
	if not ok:
		_failures += 1


## A career dropped into league `index` on a fixed seed, nothing played.
func _career_in(index: int, seed_value: int) -> void:
	CareerFixtures.apply("new")
	CareerProfile.career_seed = seed_value
	CareerProfile.season_stats.clear()
	CareerProfile.career_stats.clear()
	CareerProfile.season_history.clear()
	CareerProfile.roster.clear()
	CareerProfile.player_id = 0
	CareerProfile._ovr_cache.clear()
	CareerProfile.league_index = index
	CareerProfile._enter_league()
	CareerProfile._start_season()
	CareerProfile.health = CareerHealth.MAX_HEALTH
	CareerProfile.injury = {}


func _regular_season() -> void:
	while not CareerProfile.season_complete():
		CareerProfile.sim_current_round()


## A Juniors career on the first seed whose regular season leaves you in the
## finals with your Semi Final to play (and no premiership yet).
func _in_the_finals(index := 0, first_seed := 1) -> bool:
	for seed_value in range(first_seed, first_seed + 200):
		_career_in(index, seed_value)
		_regular_season()
		if CareerProfile.is_finals_match():
			return true
	return false


## Whatever career the autoload loaded at start-up (a save from before finals and
## health existed, if the machine has one): reading the new state off it must work
## and give sane values. Nothing here writes.
func _check_loaded_save() -> void:
	print("the saved career, as loaded")
	var p := CareerProfile
	if not p.has_career():
		_report("no saved career on this machine: nothing to read", true)
		return
	_report("health is a % and the week's hours are whole", p.health >= 0.0 and p.health <= 100.0
		and p.recovery_hours_left >= 0 and p.recovery_hours_left <= Tuning.CAREER_RECOVERY_HOURS)
	_report("an injury is empty or has a name and games out", p.injury.is_empty() or (
		not String(p.injury.get("name", "")).is_empty() and int(p.injury.get("games_out", 0)) > 0))
	_report("health text and the Recovery menu read", not p.health_text().is_empty() and p.recovery_menu().size() == 5)
	var result: Dictionary = p.finals_result()
	_report("finals state is consistent with the season (%s)" % result["result"],
		(p.season_complete() or String(result["result"]) == "none") and (p.season_over() or not p.retired))
	_report("the NEXT GAME fixture reads", not p.current_fixture().is_empty() or p.season_over() or p.retired)


# ── Bracket maths ────────────────────────────────────────────────────

func _check_bracket_maths() -> void:
	print("the bracket")
	var sizes := [4, 6, 4, 6, 4, 6]
	for i in CareerSeason.LEAGUES.size():
		_report("%s: top %d play finals" % [CareerSeason.league_name(i), sizes[i]],
			CareerSeason.finals_teams(i) == sizes[i])
	_report("a 4 team series is 2 rounds, a 6 team series 3",
		CareerSeason.finals_round_count(4) == 2 and CareerSeason.finals_round_count(6) == 3
		and CareerSeason.finals_round_count(8) == 3 and CareerSeason.finals_round_count(2) == 1)
	var names4: Array[String] = [CareerSeason.finals_round_name(4, 0), CareerSeason.finals_round_name(4, 1)]
	var names6: Array[String] = [CareerSeason.finals_round_name(6, 0), CareerSeason.finals_round_name(6, 1),
		CareerSeason.finals_round_name(6, 2)]
	_report("top 4: Semi Final then Grand Final", names4 == ["Semi Final", "Grand Final"], str(names4))
	_report("top 6: Semi Final, Preliminary Final, Grand Final",
		names6 == ["Semi Final", "Preliminary Final", "Grand Final"], str(names6))
	var six: Array[String] = ["A", "B", "C", "D", "E", "F"]
	var pairing := CareerSeason.finals_pairings(six)
	_report("six teams: the top two wait, 3 v 6 and 4 v 5 play",
		pairing["byes"] == ["A", "B"] and pairing["games"].size() == 2
		and pairing["games"][0] == {"home": "C", "away": "F"} and pairing["games"][1] == {"home": "D", "away": "E"},
		str(pairing))
	var four: Array[String] = ["A", "D", "F", "E"]
	pairing = CareerSeason.finals_pairings(four)
	_report("four teams, re-seeded: best v worst", pairing["byes"].is_empty()
		and pairing["games"][0] == {"home": "A", "away": "E"} and pairing["games"][1] == {"home": "D", "away": "F"},
		str(pairing))
	var two: Array[String] = ["A", "B"]
	pairing = CareerSeason.finals_pairings(two)
	_report("two teams: the Grand Final", pairing["games"].size() == 1 and pairing["byes"].is_empty())
	var drawn := CareerSeason.sim_final_match("always-level", 50.0, 50.0)
	var level_ok := true
	for i in 200:
		var result := CareerSeason.sim_final_match("final%d" % i, 50.0, 50.0)
		level_ok = level_ok and int(result["home_points"]) != int(result["away_points"])
	_report("a simmed final is never level", level_ok and drawn.has("extra_time"))


# ── Whole simmed seasons ─────────────────────────────────────────────

func _check_seasons() -> void:
	for index in CareerSeason.LEAGUES.size():
		var name := CareerSeason.league_name(index)
		print("%s: finals" % name)
		_career_in(index, 2000 + index)
		var p := CareerProfile
		_regular_season()
		_report("the series is drawn up when the last round is in", p.has_finals())
		var seeds: Array = p.finals["seeds"]
		var table := p.ladder()
		var seeded := seeds.size() == CareerSeason.finals_teams(index)
		for i in seeds.size():
			seeded = seeded and String(seeds[i]) == String(table[i]["team"])
		_report("the top %d on the ladder are the seeds, in order" % CareerSeason.finals_teams(index), seeded)
		_report("a round is drawn (the %s, waiting for you if you are in it)" % p.finals_round_name(),
			(p.finals["rounds"] as Array).size() >= 1 and (p.is_finals_match() or p.finals_complete()))
		while p.is_finals_match():
			p.sim_current_round()
		_report("the season is over once the finals are", p.season_over() and p.finals_complete())
		var finalists: int = CareerSeason.finals_teams(index)
		var games := 0
		var no_level := true
		var winners_ok := true
		for round_entry: Dictionary in p.finals["rounds"]:
			for game: Dictionary in round_entry["games"]:
				games += 1
				winners_ok = winners_ok and bool(game["played"]) \
					and String(game["winner"]) in [String(game["home"]), String(game["away"])]
				if not bool(game.get("level", false)):
					no_level = no_level and int(game["home_points"]) != int(game["away_points"])
		_report("%d games: a knockout of %d teams" % [finalists - 1, finalists], games == finalists - 1,
			"%d games" % games)
		_report("every game has a winner", winners_ok)
		_report("a premier, and everyone else is knocked out once",
			not String(p.finals["premier"]).is_empty() and (p.finals["out"] as Array).size() == finalists - 1
			and not String(p.finals["premier"]) in (p.finals["out"] as Array)
			and String(p.finals["premier"]) in seeds)
		_report("no finals game is level", no_level)
		var last_round: Dictionary = (p.finals["rounds"] as Array)[(p.finals["rounds"] as Array).size() - 1]
		_report("the last round is the Grand Final", String(last_round["name"]) == "Grand Final"
			and (last_round["games"] as Array).size() == 1)
		var result: Dictionary = p.finals_result()
		_report("your finals result is one of the six", String(result["result"]) in
			["missed", "eliminated", "runner_up", "premiers"], str(result))
		_report("is_premier agrees with the result", p.is_premier() == (String(result["result"]) == "premiers"))
		_report("promotion rule: the flag earns the move up", CareerSeason.is_top_league(index)
			or not p.is_premier() or p.promotion_earned())
		if CareerSeason.is_top_league(index):
			_report("top league: champions only if you won the flag",
				(p.season_outcome() == CareerProfile.OUTCOME_CHAMPIONS) == p.is_premier())


# ── Your own finals are real matches ─────────────────────────────────

func _real_result(p: Node, my_points: int, their_points: int) -> Dictionary:
	var mine := {}
	for entry in p.roster:
		mine[int(entry["id"])] = {"kicks": 2, "handballs": 1, "marks": 1, "tackles": 1, "goals": 0,
			"behinds": 0, "hitouts": 0}
	return {"opponent": p.current_fixture(), "home_score": "%d.0 (%d)" % [my_points / 6, my_points],
		"away_score": "%d.0 (%d)" % [their_points / 6, their_points], "home_points": my_points,
		"away_points": their_points, "player_stats": mine, "opponent_stats": {},
		"body_load": CareerHealth.Load.new().to_dict()}


func _check_real_finals() -> void:
	print("your own finals")
	var p := CareerProfile
	if not _in_the_finals():
		_report("found a seed that puts you in the finals", false)
		return
	_report("your Semi Final names an opponent among the finalists",
		not p.current_fixture().is_empty() and p.current_fixture() in (p.finals["seeds"] as Array))
	var round_name := p.finals_round_name()
	var opponent := p.current_fixture()
	var upgrades := p.upgrades_available
	var season_games := CareerProfile.stat_total(p.season_line(p.player_id), "games")
	var career_games := CareerProfile.stat_total(p.career_stats, "games")
	var rounds_played := p.games_played
	var result := _real_result(p, 90, 60)
	p.record_result(result)
	_report("a win in the %s is recorded in the bracket" % round_name, p.last_result.has("finals")
		and String(p.last_result["finals"]["round"]) == round_name
		and String(p.last_result["finals"]["outcome"]) in ["advance", "premiers"], str(p.last_result.get("finals")))
	_report("a finals match earns upgrades", p.upgrades_available == upgrades + p.upgrades_per_game())
	_report("it counts in your career games, not the season's",
		CareerProfile.stat_total(p.career_stats, "games") == career_games + 1
		and CareerProfile.stat_total(p.season_line(p.player_id), "games") == season_games)
	_report("the home-and-away rounds stay as they were", p.games_played == rounds_played)
	_report("the opponent is out", opponent in (p.finals["out"] as Array))
	_report("you are still alive and your next final is drawn", p.is_finals_match() or p.finals_complete())
	var wins := 1
	while p.is_finals_match() and wins < 5:
		p.record_result(_real_result(p, 90, 60))
		wins += 1
	_report("winning every final makes you premiers", p.is_premier() and p.season_over(),
		str(p.finals_result()))
	_report("and the flag earns the move up", p.promotion_earned()
		and p.season_outcome() == CareerProfile.OUTCOME_PROMOTED)
	_report("premiers is the result filed", String(p.finals_result()["result"]) == "premiers")
	p.start_next_season(true)
	_report("moving up files a premiership", p.season_history.size() == 1 and bool(p.season_history[0]["premier"])
		and String(p.season_history[0]["finals"]) == "premiers" and p.league_index == 1)
	_report("the new season has no finals yet", p.finals.is_empty() and not p.season_complete())

	# A loss ends it and the rest is simmed at once.
	_in_the_finals()
	var loss := _real_result(p, 40, 80)
	p.record_result(loss)
	_report("a loss knocks you out", String(p.last_result["finals"]["outcome"]) == "eliminated"
		and not p.is_finals_match(), str(p.last_result.get("finals")))
	_report("and the rest of the finals are played out", p.finals_complete() and p.season_over()
		and not p.is_premier())
	_report("a knocked-out season files as not a premiership", String(p.finals_result()["result"]) in
		["eliminated", "runner_up"])

	# Level at full time: the higher seed goes through.
	_in_the_finals()
	var game := p.finals_game()
	var you_home := String(game["home"]) == p.team_name
	p.record_result(_real_result(p, 60, 60))
	_report("a level final goes to the higher seed (%s)" % ("you" if you_home else "them"),
		bool(p.last_result["finals"]["level"])
		and (String(p.last_result["finals"]["outcome"]) != "eliminated") == you_home,
		str(p.last_result.get("finals")))

	# A save from before finals existed gets its bracket drawn from the ladder:
	# the same seeds and the same first round as the original, which waits for you.
	_in_the_finals()
	var seeds: Array = (p.finals["seeds"] as Array).duplicate()
	var first_round: Array = ((p.finals["rounds"] as Array)[0]["games"] as Array).map(
		func(g: Dictionary) -> Array: return [g["home"], g["away"]])
	p.finals = {}
	p._ensure_finals()
	var rebuilt: Array = ((p.finals["rounds"] as Array)[0]["games"] as Array).map(
		func(g: Dictionary) -> Array: return [g["home"], g["away"]])
	_report("a save without a bracket gets the same seeds and first round back",
		(p.finals["seeds"] as Array) == seeds and rebuilt == first_round and p.is_finals_match())


## The save file keeps these dictionaries as text (ConfigFile): a bracket in the
## middle of a series, an injury and the week's treatments must come back from it
## and play on, typed arrays and all.
func _check_save_round_trip() -> void:
	print("saving")
	var p := CareerProfile
	if not _in_the_finals():
		_report("found a seed that puts you in the finals", false)
		return
	p.record_result(_real_result(p, 90, 60))
	p.injury = {"name": "Hamstring strain", "severity": CareerHealth.MODERATE, "games_out": 2}
	p.health = 61.5
	p.treat("ice_bath")
	var before: Dictionary = p.finals_result()
	var config := ConfigFile.new()
	for key: String in ["finals", "injury", "recovery_used", "last_result"]:
		config.set_value("career", key, p.get(key))
	config.set_value("career", "health", p.health)
	config.set_value("career", "recovery_hours_left", p.recovery_hours_left)
	var text := config.encode_to_text()
	var loaded := ConfigFile.new()
	_report("the text parses", loaded.parse(text) == OK)
	var finals_before: Dictionary = p.finals.duplicate(true)
	p.finals = {}
	p.injury = {}
	p.recovery_used = {}
	p.health = 100.0
	p.finals = loaded.get_value("career", "finals", {})
	p.injury = loaded.get_value("career", "injury", {})
	p.recovery_used = loaded.get_value("career", "recovery_used", {})
	p.health = float(loaded.get_value("career", "health", 100.0))
	p.recovery_hours_left = int(loaded.get_value("career", "recovery_hours_left", 0))
	p.last_result = loaded.get_value("career", "last_result", {})
	_report("the bracket comes back whole", p.finals == finals_before or str(p.finals) == str(finals_before))
	_report("your finals result is the same after loading", p.finals_result() == before)
	_report("the injury, health, hours and treatments come back", int(p.injury["games_out"]) == 2
		and is_equal_approx(p.health, 67.5) and p.recovery_hours_left == Tuning.CAREER_RECOVERY_HOURS - 1
		and int(p.recovery_used["ice_bath"]) == 1, "%s %.1f" % [str(p.injury), p.health])
	_report("the last result's finals note survives", String(p.last_result["finals"]["outcome"]) in
		["advance", "premiers"])
	var rounds_before := (p.finals["rounds"] as Array).size()
	while p.is_finals_match():
		p.sim_current_round(true)
	_report("a loaded bracket plays on to a premier", p.finals_complete() and
		(p.finals["rounds"] as Array).size() >= rounds_before)


# ── The season waits for the finals ─────────────────────────────────

func _check_season_gates() -> void:
	print("the season waits for the finals")
	var p := CareerProfile
	if not _in_the_finals():
		_report("found a seed that puts you in the finals", false)
		return
	_report("rounds all in, finals not: season_complete but not season_over", p.season_complete()
		and not p.season_over())
	var club := p.team_name
	var season := p.season_index
	p.start_next_season(true)
	p.retire()
	_report("neither a new season nor retiring is allowed yet", p.season_index == season and not p.retired
		and p.team_name == club and p.season_history.is_empty())
	_report("the Dashboard's promotion check waits too", not p.promotion_earned())


# ── Health maths ─────────────────────────────────────────────────────

func _check_health_maths() -> void:
	print("health")
	_report("a fit body plays at full strength", is_equal_approx(CareerHealth.performance_scale(100.0), 1.0)
		and is_equal_approx(CareerHealth.performance_scale(Tuning.CAREER_HEALTH_FIT), 1.0))
	_report("a wrecked body plays %d%% slower" % int(Tuning.CAREER_HEALTH_MAX_PENALTY * 100.0),
		is_equal_approx(CareerHealth.performance_scale(0.0), 1.0 - Tuning.CAREER_HEALTH_MAX_PENALTY))
	var monotonic := true
	var last := 0.0
	for h in range(0, 101, 5):
		var s := CareerHealth.performance_scale(float(h))
		monotonic = monotonic and s >= last - 0.0001
		last = s
	_report("performance never drops as health rises", monotonic)
	_report("playing through an injury caps the body", CareerHealth.effective_health(90.0, true)
		== Tuning.CAREER_HEALTH_HURT_CAP and CareerHealth.effective_health(30.0, true) == 30.0
		and CareerHealth.effective_health(90.0, false) == 90.0)

	var none := CareerHealth.Load.new().to_dict()
	_report("a quiet match still costs the base wear", is_equal_approx(CareerHealth.match_damage(none),
		Tuning.CAREER_BODY_MATCH_WEAR))
	var load := CareerHealth.Load.new()
	for i in 10:
		load.add(&"fall", 1.0)
	for i in 20:
		load.add(&"contact", 0.5)
	load.add(&"contact", 0.02)   # a brush isn't a hit
	_report("a brush is not a hit", load.contacts == 20 and load.falls == 10 and load.hits() == 30)
	var expected := Tuning.CAREER_BODY_MATCH_WEAR + 10.0 * Tuning.CAREER_BODY_FALL_COST \
		+ 10.0 * Tuning.CAREER_BODY_CONTACT_COST
	_report("10 falls and 20 knocks cost wear + falls + knocks", is_equal_approx(
		CareerHealth.match_damage(load.to_dict()), minf(expected, Tuning.CAREER_BODY_MATCH_MAX)),
		"%.1f" % CareerHealth.match_damage(load.to_dict()))
	var huge := CareerHealth.Load.new()
	for i in 200:
		huge.add(&"fall", 2.0)
	_report("a match can't cost more than the cap", CareerHealth.match_damage(huge.to_dict())
		== Tuning.CAREER_BODY_MATCH_MAX)
	_report("round-trips through the result dictionary", CareerHealth.Load.from_dict(load.to_dict()).falls == 10)
	_report("an impulse maps to a severity of 1.0 at the reference", is_equal_approx(
		CareerHealth.fall_severity(Tuning.CAREER_BODY_FALL_REF_IMPULSE), 1.0))

	_report("no injury risk to a body that stays healthy", is_zero_approx(CareerHealth.injury_risk(
		Tuning.CAREER_INJURY_RISK_BELOW, none)) and is_zero_approx(CareerHealth.injury_risk(100.0, none)))
	var big := CareerHealth.Load.new()
	big.add(&"fall", Tuning.CAREER_INJURY_BIG_HIT + 0.2)
	_report("one huge hit alone can risk an injury", CareerHealth.injury_risk(90.0, big.to_dict())
		== Tuning.CAREER_INJURY_BIG_HIT_RISK)
	_report("risk is greatest at 0 %", CareerHealth.injury_risk(0.0, none) >= CareerHealth.injury_risk(25.0, none)
		and CareerHealth.injury_risk(25.0, none) > 0.0)

	# Repeatable, and rare when fresh, common when worn.
	var first := CareerHealth.resolve_match(load.to_dict(), 60.0, "k")
	var again := CareerHealth.resolve_match(load.to_dict(), 60.0, "k")
	_report("a match always gives the same injury outcome", first == again)
	var fresh_injuries := 0
	var worn_injuries := 0
	var majors := 0
	for i in 400:
		if not (CareerHealth.resolve_match(none, 95.0, "fresh%d" % i)["injury"] as Dictionary).is_empty():
			fresh_injuries += 1
		var worn := CareerHealth.resolve_match(huge.to_dict(), 35.0, "worn%d" % i)
		if not (worn["injury"] as Dictionary).is_empty():
			worn_injuries += 1
			majors += 1 if int(worn["injury"]["severity"]) == CareerHealth.MAJOR else 0
	_report("a fresh body is never injured by an ordinary match", fresh_injuries == 0, "%d" % fresh_injuries)
	_report("a body worn to nothing is hurt in a good share of matches (%d / 400)" % worn_injuries,
		worn_injuries > 100 and worn_injuries < 400)
	_report("some of those are major, most are not (%d major)" % majors, majors > 0 and majors < worn_injuries / 2)


# ── Recovery ─────────────────────────────────────────────────────────

func _check_recovery() -> void:
	print("recovery")
	var p := CareerProfile
	_career_in(0, 55)
	_report("a fresh career has full health, no injury and the week's hours", p.health == 100.0
		and p.injury.is_empty() and p.recovery_hours_left == Tuning.CAREER_RECOVERY_HOURS)
	_report("nothing to treat at 100 %", not p.treat("ice_bath")["ok"] and not p.treat("massage")["ok"])
	_report("injection and surgery need an injury", not p.treat("injection")["ok"] and not p.treat("surgery")["ok"])
	p.health = 50.0
	var bath := p.treat("ice_bath")
	_report("an ice bath gives a little back", bath["ok"] and is_equal_approx(p.health, 56.0)
		and p.recovery_hours_left == Tuning.CAREER_RECOVERY_HOURS - 1, "%s %.1f" % [bath, p.health])
	p.treat("ice_bath")
	_report("a second ice bath the same week gives half", is_equal_approx(p.health, 59.0), "%.1f" % p.health)
	var massage := p.treat("massage")
	_report("a massage takes longer and gives more", massage["ok"] and is_equal_approx(p.health, 72.0)
		and p.recovery_hours_left == Tuning.CAREER_RECOVERY_HOURS - 4, "%.1f" % p.health)
	var physio := p.treat("physio")
	_report("running out of time is refused", not physio["ok"] and "time" in String(physio["text"]).to_lower(),
		str(physio))
	var menu := p.recovery_menu()
	_report("the menu lists every treatment with a reason when it can't be used", menu.size() == 5
		and not String(menu[2]["reason"]).is_empty() and String(menu[0]["reason"]).is_empty())
	var health_before := p.health
	p.sim_current_round()
	_report("the week turning over brings the rest and the hours back", p.recovery_hours_left
		== Tuning.CAREER_RECOVERY_HOURS and p.recovery_used.is_empty()
		and is_equal_approx(p.health, minf(health_before + Tuning.CAREER_HEALTH_WEEKLY_REST, 100.0)),
		"%.1f -> %.1f" % [health_before, p.health])


# ── Injuries ─────────────────────────────────────────────────────────

func _injure(severity: int, games: int) -> void:
	CareerProfile.injury = {"name": "Hamstring strain" if severity < 3 else "Knee reconstruction",
		"severity": severity, "games_out": games}


func _check_injuries() -> void:
	print("injuries")
	var p := CareerProfile
	_career_in(0, 77)
	_injure(CareerHealth.MODERATE, 2)
	_report("an injured player is sidelined", p.is_sidelined())
	var round_before := p.games_played
	p.sim_current_round()
	_report("a sidelined round is simulated and the club plays on", p.games_played == round_before + 1
		and bool(p.rounds[round_before]["simulated"]))
	var mate := 0
	for entry in p.roster:
		if int(entry["id"]) != p.player_id:
			mate = int(entry["id"])
			break
	_report("you get no game or stats for it, your teammates do", CareerProfile.stat_total(
		p.season_line(p.player_id), "games") == 0 and CareerProfile.stat_total(p.season_line(mate), "games") == 1)
	_report("and a game comes off the injury", int(p.injury["games_out"]) == 1)
	p.sim_current_round()
	_report("the last game out clears it", p.injury.is_empty() and not p.is_sidelined())
	p.sim_current_round()
	_report("a healthy player's dev sim still counts as a game", CareerProfile.stat_total(
		p.season_line(p.player_id), "games") == 1)

	_career_in(0, 78)
	_injure(CareerHealth.MODERATE, 3)
	p.health = 80.0
	var physio := p.treat("physio")
	_report("physio takes a game off a moderate injury", physio["ok"] and int(p.injury["games_out"]) == 2)
	var surgery := p.treat("surgery")
	_report("surgery is refused for anything but a major injury", not surgery["ok"], str(surgery))
	_report("an injection plays you through it", p.treat("injection")["ok"] and p.played_hurt
		and not p.is_sidelined())
	_report("a second injection is refused", not p.treat("injection")["ok"])
	var games_out := int(p.injury["games_out"])
	var health := p.health
	var result := _real_result(p, 70, 50)
	p.record_result(result)
	_report("playing hurt makes it worse: a game longer and a hit to the body",
		int(p.injury["games_out"]) == games_out + Tuning.CAREER_INJURY_PLAYED_HURT_GAMES
		and bool(p.last_result["body"]["aggravated"]) and p.health < health, str(p.last_result.get("body")))
	_report("the injection wears off with the week", not p.played_hurt)
	_report("a played match leaves a note for the full-time card", p.last_result["body"].has("health_after")
		and not p.last_result.has("body_load"))

	_career_in(0, 79)
	_injure(CareerHealth.MAJOR, Tuning.CAREER_INJURY_MAJOR_GAMES)
	_report("a major injury can't be played through or physio'd away", not p.treat("injection")["ok"]
		and int(p.injury["games_out"]) == Tuning.CAREER_INJURY_MAJOR_GAMES)
	var cut := p.treat("physio")
	_report("physio doesn't touch a major injury", int(p.injury["games_out"]) == Tuning.CAREER_INJURY_MAJOR_GAMES
		or not cut["ok"])
	p.recovery_hours_left = Tuning.CAREER_RECOVERY_HOURS
	var op := p.treat("surgery")
	_report("surgery takes the whole week and halves the layoff", op["ok"] and p.recovery_hours_left == 0
		and int(p.injury["games_out"]) == Tuning.CAREER_INJURY_SURGERY_GAMES, str(op))
	p._new_week()
	_report("a second operation is refused", not p.treat("surgery")["ok"])

	# An injury's games are played out across the season gap too.
	_career_in(0, 80)
	_injure(CareerHealth.MAJOR, Tuning.CAREER_INJURY_MAJOR_GAMES)
	p.health = 30.0
	p.sim_rest_of_season()
	_report("a long injury is sat out through the season", p.season_over())
	var left := int(p.injury.get("games_out", 0))
	p.start_next_season(false)
	_report("the off-season restores health and heals part of the injury", p.health >= 30.0
		+ Tuning.CAREER_HEALTH_OFFSEASON_REST - 0.5 and (p.injury.is_empty()
		or int(p.injury["games_out"]) <= maxi(left - Tuning.CAREER_INJURY_OFFSEASON_GAMES, 0)),
		"health %.0f injury %s" % [p.health, str(p.injury)])

	# The match itself leaves a note and can injure a worn body.
	_career_in(0, 81)
	p.health = 20.0
	var load := CareerHealth.Load.new()
	for i in 12:
		load.add(&"fall", 2.0)
	var hits := _real_result(p, 70, 50)
	hits["body_load"] = load.to_dict()
	p.record_result(hits)
	var body: Dictionary = p.last_result["body"]
	_report("a hard match takes health off", float(body["health_after"]) < float(body["health_before"]), str(body))
	_report("the body is kept on the career and saved fields exist", p.health >= 0.0 and p.has_method("health_text"))


# ── Screens ──────────────────────────────────────────────────────────

func _check_screens() -> void:
	print("screens build without errors")
	for pair: Array in [
			["finals", ["career_dashboard_screen", "career_pregame_screen", "career_fixture_screen"]],
			["finals_gf", ["career_dashboard_screen", "career_pregame_screen"]],
			["premiers", ["career_dashboard_screen", "career_season_summary_screen"]],
			["finals_out", ["career_dashboard_screen", "career_season_summary_screen"]],
			["missed", ["career_dashboard_screen", "career_season_summary_screen"]],
			["injured", ["career_dashboard_screen", "career_pregame_screen", "career_edit_player_screen"]],
			["mid", ["career_edit_player_screen"]]]:
		CareerFixtures.apply(pair[0])
		for screen: String in pair[1]:
			var path := "res://scenes/ui/%s.tscn" % screen
			var inst := (load(path) as PackedScene).instantiate()
			add_child(inst)
			for _i in 8:
				await get_tree().process_frame
			_report("%s (%s)" % [screen, pair[0]], is_instance_valid(inst) and inst.is_inside_tree())
			inst.queue_free()
			await get_tree().process_frame
