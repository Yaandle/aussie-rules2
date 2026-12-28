extends Node

## Dev check: Career mode's league shape, season choices, retirement and
## league stats (2026-12-23). Headless, in memory only: CareerProfile.persist
## is switched off first (CareerFixtures), so the real save is never written.
##
##   leagues     the six grades' team counts, season lengths, grounds and
##               naming: Juniors/Academy/State play 6 rounds, Representative/
##               Seniors/Country 12; State has 8 teams, the rest 12; Academy
##               clubs are "<Suburb> Academy", State's are the real states
##   ladder      a whole simmed season in every grade is consistent: each club
##               plays `rounds` games, wins equal losses, you meet each
##               opponent once
##   stats       a dev-simmed season fills the stats pages: your squad's goals
##               add up to your scores, each other club's players' goals add up
##               to that club's scores, every club has 18 players, a real
##               result's box scores are kept as played
##   promotion   earned = top places AND a winning record; the move up is
##               optional (stay), an unearned one cannot be forced; retire only
##               after a finished season, files it, and ends the career
##   screens     the Season Summary (promoted, not promoted, a long history),
##               Stats (team and league), Pregame, Dashboard and the
##               Retirement screen all build from those states without a script
##               error (run_checks.ps1 fails the check on one)
##
## Exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/career_check.tscn

const EXPECTED_TEAMS := [12, 12, 12, 12, 8, 12]
const EXPECTED_ROUNDS := [6, 12, 6, 12, 6, 12]
const EXPECTED_FIELDS := [0, 1, 2, 2, 3, 3]

var _failures := 0


func _ready() -> void:
	_check_leagues()
	_check_ladders_and_stats()
	_check_real_result()
	_check_height_and_sim_credit()
	_check_promotion_and_retire()
	await _check_screens()
	print("career_check: %s" % ("all as expected" if _failures == 0 else "%d FAILED" % _failures))
	get_tree().quit(0 if _failures == 0 else 1)


func _report(what: String, ok: bool, detail := "") -> void:
	print("  %s  %s%s" % ["ok  " if ok else "FAIL", what, "" if detail.is_empty() or ok else "  (" + detail + ")"])
	if not ok:
		_failures += 1


# ── Leagues ──────────────────────────────────────────────────────────

func _check_leagues() -> void:
	print("leagues")
	_report("six grades", CareerSeason.LEAGUES.size() == 6)
	for i in CareerSeason.LEAGUES.size():
		var name := CareerSeason.league_name(i)
		_report("%s: %d teams" % [name, EXPECTED_TEAMS[i]], CareerSeason.league_size(i) == EXPECTED_TEAMS[i],
			"got %d" % CareerSeason.league_size(i))
		_report("%s: %d rounds" % [name, EXPECTED_ROUNDS[i]], CareerSeason.season_rounds(i) == EXPECTED_ROUNDS[i],
			"got %d" % CareerSeason.season_rounds(i))
		_report("%s: ground %d (%s)" % [name, EXPECTED_FIELDS[i], CareerSeason.ground_name(i)],
			CareerSeason.field_style(i) == EXPECTED_FIELDS[i] and not CareerSeason.ground_name(i).is_empty())
	var academy := RosterGenerator.generate_league_names("academy", 12, 123)
	var all_academy := academy.size() == 12 and academy.all(func(n: String) -> bool: return n.ends_with(" Academy"))
	_report("Academy: 12 clubs, each \"<Suburb> Academy\"", all_academy and _unique(academy), ", ".join(academy))
	var states := RosterGenerator.generate_league_names("state", 8, 456)
	var real_states := states.size() == 8 and states.all(func(n: String) -> bool: return n in RosterGenerator.STATES)
	_report("State: 8 real states and territories, no repeats", real_states and _unique(states), ", ".join(states))
	var club := RosterGenerator.generate_league_names("club", 12, 789)
	_report("club names: 12, no repeats", club.size() == 12 and _unique(club))


static func _unique(names: Array) -> bool:
	var seen := {}
	for n in names:
		if seen.has(n):
			return false
		seen[n] = true
	return true


# ── Ladders and stats ────────────────────────────────────────────────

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


func _check_ladders_and_stats() -> void:
	for index in CareerSeason.LEAGUES.size():
		var name := CareerSeason.league_name(index)
		print("%s: a simmed season" % name)
		_career_in(index, 1000 + index)
		var p := CareerProfile
		_report("season is %d rounds" % EXPECTED_ROUNDS[index], p.season_length() == EXPECTED_ROUNDS[index])
		var opponents := {}
		for r: Dictionary in p.rounds:
			opponents[r["opponent"]] = true
		# A short season never repeats an opponent; a 12-round one in a 12-club
		# league plays everyone once and the first again (11 opponents, 12 games).
		var distinct := mini(EXPECTED_ROUNDS[index], EXPECTED_TEAMS[index] - 1)
		_report("you meet %d different clubs" % distinct, opponents.size() == distinct,
			"met %d" % opponents.size())
		p.sim_rest_of_season()
		_report("season complete", p.season_complete())

		var ladder := p.ladder()
		var played_ok: bool = ladder.size() == EXPECTED_TEAMS[index]
		var won := 0
		var lost := 0
		for row in ladder:
			played_ok = played_ok and int(row["played"]) == EXPECTED_ROUNDS[index]
			won += int(row["won"])
			lost += int(row["lost"])
		_report("ladder: %d clubs, each on %d games" % [EXPECTED_TEAMS[index], EXPECTED_ROUNDS[index]], played_ok)
		_report("ladder: wins equal losses", won == lost, "%d v %d" % [won, lost])

		# The stats pages moved with the ladder: goals add up to the scoreboard.
		var expected := _goals_by_team(p)
		var got := {}
		var players_per_team := {}
		for row in p.league_player_rows():
			var team := String(row["team"])
			got[team] = int(got.get(team, 0)) + CareerProfile.stat_total(row["line"], "goals")
			players_per_team[team] = int(players_per_team.get(team, 0)) + 1
		var goals_ok: bool = got.size() == EXPECTED_TEAMS[index]
		for team: String in expected:
			goals_ok = goals_ok and int(got.get(team, -1)) == int(expected[team])
		_report("league rows: every club's goals equal its scores", goals_ok,
			"expected %s got %s" % [str(expected), str(got)])
		var squads_ok := true
		for team: String in players_per_team:
			squads_ok = squads_ok and int(players_per_team[team]) == 18
		_report("league rows: 18 players a club", squads_ok)
		var line := p.season_line(p.player_id)
		_report("your player has a game for every round", CareerProfile.stat_total(line, "games") == EXPECTED_ROUNDS[index],
			"games %d" % CareerProfile.stat_total(line, "games"))
		# Each simmed game pays a quarter of a played one's upgrades, the fraction carried
		# (Tuning.CAREER_SIM_UPGRADE_SHARE); the finals the season ran on into add up to
		# four more games at most. Nothing is spent here, so it all sits in the bank.
		var per_sim := float(p.upgrades_per_game()) * Tuning.CAREER_SIM_UPGRADE_SHARE
		var banked := float(p.upgrades_available) + p.upgrade_credit
		_report("a simmed season earns a quarter of a played game's upgrades per round",
			banked >= per_sim * EXPECTED_ROUNDS[index] - 0.001
				and banked <= per_sim * (EXPECTED_ROUNDS[index] + 4) + 0.001,
			"%.2f banked, %.2f a sim over %d rounds" % [banked, per_sim, EXPECTED_ROUNDS[index]])
		_report("the unspent fraction stays under one upgrade", p.upgrade_credit < 1.0)


## Goals each club scored over the season's played rounds: yours from
## home_score, the opponent's from away_score, the rest from `others`.
func _goals_by_team(p: Node) -> Dictionary:
	var goals := {}
	for r: Dictionary in p.rounds:
		if not r.get("played", false):
			continue
		goals[p.team_name] = int(goals.get(p.team_name, 0)) + CareerSeason.parse_score(String(r["home_score"])).x
		var opponent := String(r["opponent"])
		goals[opponent] = int(goals.get(opponent, 0)) + CareerSeason.parse_score(String(r["away_score"])).x
		for game: Dictionary in r.get("others", []):
			if not game.has("home_score"):
				continue
			for side in ["home", "away"]:
				var team := String(game[side])
				goals[team] = int(goals.get(team, 0)) + CareerSeason.parse_score(String(game[side + "_score"])).x
	return goals


## Your height is your own (2026-12-28): a change of position leaves it where it
## was, the roster copy of you matches it, and a save from before it was stored
## is pinned to the height its position gave it. Simmed games also carry a quarter
## of an upgrade game across rounds (upgrade_credit), not one a time lost to rounding.
func _check_height_and_sim_credit() -> void:
	print("height and sim credit")
	_career_in(0, 777)
	var p := CareerProfile
	p.height = 192.0
	p.position = TeamFormation.Role.RUCK
	p.set_position(TeamFormation.Role.ROVER)
	_report("a change of position keeps your height", is_equal_approx(p.player_height(), 192.0),
		"%.1f" % p.player_height())
	p._sync_player_entry()
	_report("the roster copy of you has it too",
		is_equal_approx(float(p.roster[p.player_roster_index()]["height"]), 192.0))
	p.height = -1.0
	_report("a career with no stored height reads its position's",
		is_equal_approx(p.player_height(), CareerProfile.height_for_role(p.position)))
	p.height = 192.0
	p.upgrades_available = 0
	p.upgrade_credit = 0.0
	for i in 4:
		p.sim_current_round()
	_report("four simmed rounds earn one game's upgrades",
		p.upgrades_available == p.upgrades_per_game() and p.upgrade_credit < 0.001,
		"%d banked, credit %.2f" % [p.upgrades_available, p.upgrade_credit])


## A really-played match keeps its box scores: yours earn upgrades, the
## opponent's tallies are the ones the league table shows.
func _check_real_result() -> void:
	print("a played match")
	_career_in(0, 4242)
	var p := CareerProfile
	var opponent := p.current_fixture()
	var mine := {}
	for entry in p.roster:
		mine[int(entry["id"])] = {"kicks": 2, "handballs": 1, "marks": 1, "tackles": 1, "goals": 0, "behinds": 0, "hitouts": 0}
	var theirs := {}
	for slot in 18:
		theirs[slot] = {"kicks": 3, "handballs": 0, "marks": 0, "tackles": 0, "goals": 0, "behinds": 0, "hitouts": 0}
	p.record_result({"opponent": opponent, "home_score": "5.4 (34)", "away_score": "3.3 (21)",
		"home_points": 34, "away_points": 21, "player_stats": mine, "opponent_stats": theirs})
	_report("a played match earns upgrades", p.upgrades_available == p.upgrades_per_game(),
		"%d" % p.upgrades_available)
	var opponent_kicks := 0
	var my_kicks := 0
	for row in p.league_player_rows():
		if row["team"] == opponent:
			opponent_kicks += CareerProfile.stat_total(row["line"], "kicks")
		elif row["mine"]:
			my_kicks += CareerProfile.stat_total(row["line"], "kicks")
	_report("the opponent's played tallies are kept (18 x 3 kicks)", opponent_kicks == 54, "%d" % opponent_kicks)
	_report("your tallies are kept (18 x 2 kicks)", my_kicks == 36, "%d" % my_kicks)
	_report("the box score is not left on the last result", not p.last_result.has("player_stats")
		and not p.last_result.has("opponent_stats"))


# ── Promotion, choice and retirement ─────────────────────────────────

func _check_promotion_and_retire() -> void:
	print("promotion and retirement")
	var p := CareerProfile

	CareerFixtures.apply("season_promoted")
	_report("fixture: promotion earned", p.promotion_earned() and p.season_outcome() == CareerProfile.OUTCOME_PROMOTED)
	var row: Dictionary = p.ladder()[p.ladder_position() - 1]
	_report("earned means top %d and a winning record, or the premiership" % Tuning.CAREER_PROMOTION_PLACES,
		p.is_premier() or (p.ladder_position() <= Tuning.CAREER_PROMOTION_PLACES
			and float(row["won"]) / int(row["played"]) > 0.5))
	var club := p.team_name
	p.start_next_season(false)
	_report("staying keeps the grade, the club and starts a fresh season",
		p.league_index == 0 and p.team_name == club and p.season_index == 1 and p.games_played == 0)
	_report("the stay is filed as not moved up", p.season_history.size() == 1
		and not bool(p.season_history[0]["moved_up"]))

	CareerFixtures.apply("season_promoted")
	club = p.team_name
	p.start_next_season(true)
	_report("moving up goes a grade to a new club", p.league_index == 1 and p.team_name != club and p.games_played == 0,
		"league %d club %s" % [p.league_index, p.team_name])
	_report("the move is filed as moved up", p.season_history.size() == 1 and bool(p.season_history[0]["moved_up"]))
	_report("the new grade's season has its own length", p.season_length() == EXPECTED_ROUNDS[1])

	CareerFixtures.apply("season_stay")
	_report("fixture: promotion not earned", not p.promotion_earned() and p.season_outcome() == CareerProfile.OUTCOME_STAY)
	club = p.team_name
	p.start_next_season(true)
	_report("a move up cannot be forced when it was not earned", p.league_index == 0 and p.team_name == club
		and p.season_index == 1)

	CareerFixtures.apply("mid")
	p.retire()
	_report("retiring mid-season does nothing", not p.retired and p.season_history.is_empty())
	CareerFixtures.apply("retired")
	_report("retiring after a finished season ends the career", p.retired and p.has_career())
	_report("the last season is filed", p.season_history.size() == 9, "%d" % p.season_history.size())
	var seasons := p.season_history.size()
	p.start_next_season(true)
	_report("no season starts after retiring", p.season_history.size() == seasons and p.retired)
	var summary := p.career_summary()
	_report("career summary counts the seasons and games", summary["seasons"] == 9 and summary["games"] == 108,
		"%d seasons %d games" % [summary["seasons"], summary["games"]])
	_report("career summary's highest grade is the top one", summary["top_league"] == CareerSeason.LEAGUES.size() - 1)
	_report("career wins + losses + draws = games", summary["wins"] + summary["losses"] + summary["draws"] == 108)
	p.start_career()
	_report("a new career clears the retirement", not p.retired and p.season_history.is_empty())


# ── Screens ──────────────────────────────────────────────────────────

func _check_screens() -> void:
	print("screens build without errors")
	for pair: Array in [
			["season_promoted", ["career_season_summary_screen", "career_dashboard_screen"]],
			["season_stay", ["career_season_summary_screen"]],
			["country9", ["career_season_summary_screen", "career_stats_screen", "career_stats_screen_league"]],
			["mid", ["career_pregame_screen", "career_dashboard_screen", "career_stats_screen_league"]],
			["new", ["career_pregame_screen", "career_stats_screen"]],
			# (Not the Dashboard: a retired career sends it on to the Retirement screen,
			# which would change this scene out from under the check.)
			["retired", ["career_retirement_screen"]]]:
		CareerFixtures.apply(pair[0])
		for screen: String in pair[1]:
			var league_scope := screen.ends_with("_league")
			CareerStatsScreen._scope = CareerStatsScreen.Scope.LEAGUE if league_scope \
				else CareerStatsScreen.Scope.TEAM
			var path := "res://scenes/ui/%s.tscn" % screen.trim_suffix("_league")
			var inst := (load(path) as PackedScene).instantiate()
			add_child(inst)
			for _i in 8:
				await get_tree().process_frame
			_report("%s (%s)" % [screen.trim_suffix("_league"), pair[0] + (", league scope" if league_scope else "")],
				is_instance_valid(inst) and inst.is_inside_tree())
			inst.queue_free()
			await get_tree().process_frame
	CareerStatsScreen._scope = CareerStatsScreen.Scope.TEAM
