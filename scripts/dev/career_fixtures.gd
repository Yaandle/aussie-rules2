class_name CareerFixtures
extends RefCounted

## Dev-only: builds a known Career state in the CareerProfile autoload so a
## screen can be looked at (ui_tour --career=NAME) or a rule checked
## (career_check) without playing weeks of football and without touching the
## player's real save: `CareerProfile.persist` is switched off first, so
## nothing here is ever written to user://career_profile.cfg.
##
## Scenarios (SCENARIOS):
##   new               a career just created, round 1 of a Juniors season
##   mid               three of six Juniors rounds simulated
##   state_mid         three of six rounds of the 8-team State league
##   season_promoted   a finished Juniors season that earned a move up
##   season_stay       a finished Juniors season that did not (a second
##                     season in the grade is on offer)
##   country9          season 9 of a Country career, finished, eight seasons
##                     of history (the long list that clipped in the playtest)
##   retired           that career, retired
##   pathway_summary   a career that has climbed Juniors, Representative, Academy and
##                     Seniors (four seasons filed) and just finished a State season
##                     that earned the move up
##   pathway_retired   the whole pathway, Juniors to Country, retired
##   finals            a Juniors season whose rounds are all in with you in the finals:
##                     your Semi Final is the next game
##   finals_gf         the same, you have won through and the Grand Final is next
##   premiers          a finished Juniors season that you won the Grand Final of
##   finals_out        a finished season you were knocked out of in a final
##   missed            a finished season you missed the finals in
##   final_won         full time after winning a Semi Final (the Match End card's finals and body lines)
##   final_lost        full time after losing a final, hurt (an injury, knocked out)
##   injured           mid-season, health 38 % and a hamstring strain keeping you out two games
##
## The squads and results are the game's own generators and sims, seeded, so
## the same name always gives the same screen.

## The player the fixtures create; footage sets its own before apply().
static var player_name := "Scratch Tester"

const SCENARIOS := ["new", "mid", "state_mid", "season_promoted", "season_stay", "country9", "retired",
		"pathway_summary", "pathway_retired", "finals", "finals_gf", "premiers", "finals_out", "missed",
		"injured", "final_won", "final_lost"]


## Returns false for a name that is not a scenario.
static func apply(scenario: String) -> bool:
	if not scenario in SCENARIOS:
		return false
	CareerProfile.persist = false
	CareerProfile.player_name = player_name
	CareerProfile.position = TeamFormation.Role.CENTRE
	CareerProfile.number = 7
	CareerProfile.difficulty = CareerProfile.DIFFICULTY_EASY
	match scenario:
		"new":
			_start(1)
		"mid":
			_start(1)
			for _i in 3:
				CareerProfile.sim_current_round()
		"state_mid":
			# The 8-team State league, half way through its 6 rounds.
			CareerProfile.start_career()
			_reseed(5)
			CareerProfile.league_index = 4
			CareerProfile._enter_league()
			CareerProfile._start_season()
			for _i in 3:
				CareerProfile.sim_current_round()
		"season_promoted":
			_find_finished_season(true)
		"season_stay":
			_find_finished_season(false)
		"pathway_summary":
			# Four grades climbed, the State season just finished with the move up earned.
			_pathway(4, true)
		"pathway_retired":
			# The whole pathway, Juniors to Country, and retired (the retirement reel visits
			# all three grounds).
			_pathway(5, false)
			CareerProfile.retire()
		"finals":
			_find_finals(false)
		"finals_gf":
			_find_finals(true)
		"premiers":
			_find_result("premiers")
		"finals_out":
			_find_result("eliminated")
		"missed":
			_find_result("missed")
		"final_won":
			_find_finals(false)
			_play_final(90, 60, 3, 4)
		"final_lost":
			_find_finals(false)
			CareerProfile.health = 18.0
			_play_final(40, 80, 14, 10)
		"injured":
			_start(1)
			for _i in 3:
				CareerProfile.sim_current_round()
			CareerProfile.health = 38.0
			CareerProfile.injury = {"name": "Hamstring strain", "severity": CareerHealth.MODERATE,
				"games_out": 2}
		"country9", "retired":
			_long_career(8)
			CareerProfile.sim_rest_of_season()
			if scenario == "retired":
				CareerProfile.retire()
	return true


## A fresh career on a known seed (start_career() draws a random one).
static func _start(seed_value: int) -> void:
	CareerProfile.start_career()
	_reseed(seed_value)


## Re-draws the league and the season on `seed_value`, as if the career had
## begun with it.
static func _reseed(seed_value: int) -> void:
	CareerProfile.career_seed = seed_value
	CareerProfile.season_stats.clear()
	CareerProfile.career_stats.clear()
	CareerProfile.season_history.clear()
	CareerProfile.roster.clear()
	CareerProfile.player_id = 0
	CareerProfile._ovr_cache.clear()
	CareerProfile._enter_league()
	CareerProfile._start_season()


## Plays a whole Juniors season on successive seeds until one earns (or does
## not earn) the move up.
static func _find_finished_season(want_promotion: bool) -> void:
	CareerProfile.start_career()
	for seed_value in range(1, 400):
		_reseed(seed_value)
		CareerProfile.sim_rest_of_season()
		if CareerProfile.promotion_earned() == want_promotion:
			return


## Plays the home-and-away rounds of a Juniors season (not the finals) on
## successive seeds until you are in the finals, or in the Grand Final if
## `grand_final` (the Semi Final is won on the way: a sim, so a seed that does it).
static func _find_finals(grand_final: bool) -> void:
	CareerProfile.start_career()
	for seed_value in range(1, 600):
		_reseed(seed_value)
		while not CareerProfile.season_complete():
			CareerProfile.sim_current_round()
		if grand_final:
			while CareerProfile.is_finals_match() and CareerProfile.finals_round_name() != "Grand Final":
				CareerProfile.sim_current_round()
		if CareerProfile.is_finals_match():
			return


## Plays your next final as a real match with `falls` and `knocks` taken, so last_result
## carries the Match End card's notes.
static func _play_final(mine: int, theirs: int, falls: int, knocks: int) -> void:
	var stats := {}
	for entry in CareerProfile.roster:
		stats[int(entry["id"])] = {"kicks": 2, "handballs": 1, "marks": 1, "tackles": 1, "goals": 0,
			"behinds": 0, "hitouts": 0}
	var load := CareerHealth.Load.new()
	for _i in falls:
		load.add(&"fall", 1.6)
	for _i in knocks:
		load.add(&"contact", 0.4)
	CareerProfile.record_result({"opponent": CareerProfile.current_fixture(),
		"home_score": "%d.0 (%d)" % [mine / 6, mine], "away_score": "%d.0 (%d)" % [theirs / 6, theirs],
		"home_points": mine, "away_points": theirs, "player_stats": stats, "opponent_stats": {},
		"body_load": load.to_dict()})


## A whole Juniors season, finals included, on successive seeds until your
## finals_result() is `result` ("premiers", "eliminated" or "missed").
static func _find_result(result: String) -> void:
	CareerProfile.start_career()
	for seed_value in range(1, 600):
		_reseed(seed_value)
		CareerProfile.sim_rest_of_season()
		if String(CareerProfile.finals_result()["result"]) == result:
			return


## Country, `past_seasons` seasons already filed; the next one is
## unplayed. Goes straight to the top league rather than earning every
## promotion on the way.
static func _long_career(past_seasons: int) -> void:
	CareerProfile.start_career()
	_reseed(7)
	CareerProfile.league_index = CareerSeason.LEAGUES.size() - 1
	CareerProfile._enter_league()
	CareerProfile._start_season()
	for _i in past_seasons:
		CareerProfile.sim_rest_of_season()
		CareerProfile.start_next_season(false)


## A career that has climbed the pathway: one finished season in each grade
## below `final_league`, each earning the move up and taking it through the
## real start_next_season(), then a finished season in `final_league` (which,
## with `want_promotion`, also earned the move up and is left unfiled, as the
## Season Summary finds it). For the demo footage: a believable long career, not
## nine seasons of one grade.
static func _pathway(final_league: int, want_promotion: bool) -> void:
	CareerProfile.start_career()
	for grade in final_league + 1:
		_play_season(grade < final_league or want_promotion)
		if grade < final_league:
			CareerProfile.start_next_season(true)


## Plays the current league's season on successive seeds until one earns (or
## does not earn) the move up. A redrawn season must not leave its games in the
## career totals, so those are put back before each attempt.
static func _play_season(want_promotion: bool) -> void:
	var career_before := CareerProfile.career_stats.duplicate(true)
	for attempt in 300:
		CareerProfile.career_seed = 11 + attempt * 7
		CareerProfile.career_stats = career_before.duplicate(true)
		CareerProfile.season_stats.clear()
		CareerProfile.roster.clear()
		CareerProfile.player_id = 0
		CareerProfile._ovr_cache.clear()
		CareerProfile._enter_league()
		CareerProfile._start_season()
		CareerProfile.sim_rest_of_season()
		if CareerProfile.promotion_earned() == want_promotion:
			return
