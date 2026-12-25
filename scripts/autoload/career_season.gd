class_name CareerSeason
extends RefCounted

## Career mode's league maths — stateless, same "static helper" shape as
## RosterGenerator (nothing here holds state between calls; CareerProfile
## owns the save and calls in).
##
## * LEAGUES is the pathway, Prototype 1's Hero ladder (hero_levels.py):
##   Juniors first, Country at the top. Each tier's generated players sit
##   in a higher attribute band (league_band()).
## * A league is `teams` clubs (12, or 8 for State): you plus the rest.
##   build_rounds() is a circle-method round robin: over (teams - 1) rounds
##   every team meets every other once, and a longer season then replays
##   round 1 (a rematch). A short season (6 games) is simply the first six
##   rounds of it.
## * sim_match() scores the games each round that you're not in, so a
##   ladder exists at all. Seeded and stored at the time (CareerProfile.
##   record_result()), so re-tuning the sim later never rewrites a played
##   round. It is only ever used off-screen — see Tuning's CAREER_SIM_*.
## * ladder() is a pure function of the stored rounds: AFL premiership
##   points (4 a win, 2 a draw), percentage = points for / against × 100.

## One row per tier (2026-12-23 reshape):
## * `teams` is the league's size, `rounds` the games you play in a season
##   (a short season is the first rounds of the same circle-method fixture,
##   so every team still plays exactly `rounds` games).
## * `field` is the ground the league's matches are played on, as a
##   Settings.FieldStyle ordinal (0 park, 1 bush, 2 regional, 3 small stadium), and `ground`
##   its name. Quick play's own FIELD setting is never touched: Field reads
##   CareerProfile.field_style() while a Career match is on. Academy and
##   Seniors play on the regional oval, State and Country on the small
##   stadium, Field 4 (docs/FIELD_TIERS.md).
## * `finals` is how many of the league's teams play finals once the home and
##   away season is over (2026-12-25): the top 4 (a short 6-game season, or the
##   8-team State league: Semi Finals, then the Grand Final) or the top 6 (a
##   12-game season: Semi Finals, Preliminary Finals, Grand Final, with the top
##   two sides waiting out the first round). See finals_pairings().
## * `naming` picks the club names (RosterGenerator.generate_league_names()):
##   "club" is "{Suburb} {Mascot}", "academy" is "{Suburb} Academy" and
##   "state" is the eight states and territories, one team each.
const LEAGUES := [
	{"name": "JUNIORS U18s", "tagline": "WHERE IT ALL STARTS", "teams": 12, "rounds": 6,
		"field": 0, "ground": "PARK OVAL", "naming": "club", "finals": 4},
	{"name": "REPRESENTATIVE", "tagline": "PUT YOUR HAND UP", "teams": 12, "rounds": 12,
		"field": 1, "ground": "BUSH OVAL", "naming": "club", "finals": 6},
	{"name": "ACADEMY", "tagline": "THE PATHWAY GETS SERIOUS", "teams": 12, "rounds": 6,
		"field": 2, "ground": "REGIONAL OVAL", "naming": "academy", "finals": 4},
	{"name": "SENIORS", "tagline": "MAN'S FOOTY NOW", "teams": 12, "rounds": 12,
		"field": 2, "ground": "REGIONAL OVAL", "naming": "club", "finals": 6},
	{"name": "STATE", "tagline": "PLAYING FOR THE JUMPER", "teams": 8, "rounds": 6,
		"field": 3, "ground": "SMALL STADIUM", "naming": "state", "finals": 4},
	{"name": "COUNTRY", "tagline": "THE HIGHEST HONOUR THERE IS", "teams": 12, "rounds": 12,
		"field": 3, "ground": "SMALL STADIUM", "naming": "club", "finals": 6},
]

## The finals round names, by how many rounds the series has (the last is always
## the Grand Final, the one before it the Preliminary Final, and so on back).
## One Grand Final; a 4-team series is two rounds, a 6- or 8-team series three
## or four. Singular on purpose: a game is "the Semi Final" to the two clubs in it.
const FINALS_ROUND_NAMES := {
	1: ["Grand Final"],
	2: ["Semi Final", "Grand Final"],
	3: ["Semi Final", "Preliminary Final", "Grand Final"],
	4: ["Elimination Final", "Semi Final", "Preliminary Final", "Grand Final"],
}

## Version-1 and early version-2 saves: a 12-team league, 12 rounds.
const LEGACY_LEAGUE_SIZE := 12
const LEGACY_SEASON_LENGTH := 12
const WIN_POINTS := 4
const DRAW_POINTS := 2


static func _league(index: int) -> Dictionary:
	return LEAGUES[clampi(index, 0, LEAGUES.size() - 1)]


static func league_name(index: int) -> String:
	return String(_league(index)["name"])


static func league_size(index: int) -> int:
	return int(_league(index)["teams"])


## Games you play in a season of league `index`.
static func season_rounds(index: int) -> int:
	return int(_league(index)["rounds"])


## Settings.FieldStyle ordinal of the ground league `index` is played on.
static func field_style(index: int) -> int:
	return int(_league(index)["field"])


static func ground_name(index: int) -> String:
	return String(_league(index)["ground"])


static func naming(index: int) -> String:
	return String(_league(index)["naming"])


static func is_top_league(index: int) -> bool:
	return index >= LEAGUES.size() - 1


## Teams in league `index`'s finals (0 for a league with none).
static func finals_teams(index: int) -> int:
	return int(_league(index).get("finals", 0))


## Rounds a series of `finalists` teams takes to find a premier: a knockout
## halves the field each round, and a field that isn't a power of two plays a
## short first round (finals_pairings()), so 4 teams is 2 rounds and 6 is 3.
static func finals_round_count(finalists: int) -> int:
	if finalists < 2:
		return 0
	var rounds_needed := 0
	var p := 1
	while p < finalists:
		p *= 2
		rounds_needed += 1
	return rounds_needed


## Name of round `round_index` (0-based) of a `finalists`-team series.
static func finals_round_name(finalists: int, round_index: int) -> String:
	var total := finals_round_count(finalists)
	var names: Array = FINALS_ROUND_NAMES[clampi(total, 1, 4)]
	return String(names[clampi(round_index, 0, names.size() - 1)])


## One round of a knockout from the teams still alive, best seed first (the
## ladder order they qualified in). A field that isn't a power of two gives
## the top seeds a bye: with 6 alive the lowest four play (3 v 6, 4 v 5) and 1
## and 2 wait, with 4 or 8 everyone plays. Each game is the best seed left in
## the group at home against the worst (re-seeded every round, so a long-shot
## winner meets the top seed). Returns {games: [{home, away}], byes: [team]}.
static func finals_pairings(alive: Array[String]) -> Dictionary:
	var count := alive.size()
	var power := 1
	while power * 2 <= count:
		power *= 2
	var playing := count if count == power else 2 * (count - power)
	var byes: Array[String] = []
	byes.assign(alive.slice(0, count - playing))
	var in_play := alive.slice(count - playing)
	var games: Array[Dictionary] = []
	for i in floori(playing / 2.0):
		games.append({"home": in_play[i], "away": in_play[playing - 1 - i]})
	return {"games": games, "byes": byes}


## One behind added to a "G.B (P)" score: how a level final is settled (below).
## The match itself has no extra time yet, so a drawn final goes to the
## higher-seeded side, which is always the home side of its pairing.
static func score_plus_behind(score: String) -> String:
	var gb := parse_score(score)
	return scoreline(gb.x, gb.y + 1)


## sim_match() for a final: a draw is settled by a single extra behind to the
## home (higher-seeded) side. {home_score, away_score, home_points,
## away_points, extra_time}.
static func sim_final_match(seed_key: String, home_ovr: float, away_ovr: float) -> Dictionary:
	var result := sim_match(seed_key, home_ovr, away_ovr)
	result["extra_time"] = false
	if int(result["home_points"]) == int(result["away_points"]):
		result["home_score"] = score_plus_behind(String(result["home_score"]))
		result["home_points"] = int(result["home_points"]) + 1
		result["extra_time"] = true
	return result


## The G and B of a "G.B (P)" scoreline (scoreline()'s text), (0, 0) if it
## isn't one. Every stored score is kept as that string, so the goals and
## behinds of a played game come from here.
static func parse_score(score: String) -> Vector2i:
	var dot := score.find(".")
	var open := score.find(" (")
	if dot < 0 or open < dot:
		return Vector2i.ZERO
	return Vector2i(score.substr(0, dot).to_int(), score.substr(dot + 1, open - dot - 1).to_int())


## Attribute levels a generated player in league `index` is drawn between.
## `shift` moves both ends (Career difficulty on the opposition, see
## CareerProfile.opponent_band()), each clamped to the level range.
static func league_band(index: int, shift := 0) -> Vector2i:
	var top := Tuning.CAREER_ATTRIBUTE_LEVELS
	var low := clampi(index + shift, 0, top)
	return Vector2i(low, clampi(index + Tuning.CAREER_LEAGUE_BAND_WIDTH + shift, low, top))


## `your_opponents` is the order you meet the 11 opponents in rounds 1-11
## (the caller shuffles it per season). The other five games each round
## follow from the circle method: you're fixed at position 0, the others
## rotate one place a round, and position k plays position 11 - k. Placing
## your sequence at position 11 (round r: order[(r + 10) % 11]) is what
## lets a caller choose your fixture order — the version-1 save rebuild
## needs that to keep a round it already played. Rounds past 11 replay the
## first ones with home and away swapped.
static func build_rounds(your_opponents: Array[String], season_length: int) -> Array[Dictionary]:
	var others := your_opponents.size()
	var order: Array[String] = []
	order.resize(others)
	for r in others:
		order[(r + others - 1) % others] = your_opponents[r]

	var base_rounds: Array[Dictionary] = []
	for r in others:
		var positions: Array[String] = [""]
		for k in range(1, others + 1):
			positions.append(order[(k - 1 + r) % others])
		var games: Array[Dictionary] = []
		for k in range(1, floori((others + 1) / 2.0)):
			games.append({"home": positions[k], "away": positions[others - k]})
		base_rounds.append({"opponent": positions[others], "others": games})

	var rounds: Array[Dictionary] = []
	for r in season_length:
		var base: Dictionary = base_rounds[r % others]
		var games: Array[Dictionary] = []
		for game: Dictionary in base["others"]:
			var swap := r >= others
			games.append({"home": game["away"] if swap else game["home"],
				"away": game["home"] if swap else game["away"]})
		rounds.append({"opponent": base["opponent"], "played": false, "others": games})
	return rounds


## Average OVERALL of a roster — what sim_match() weighs two sides by.
static func team_ovr(roster: Array[Dictionary]) -> float:
	if roster.is_empty():
		return 0.0
	var total := 0.0
	for entry in roster:
		total += RosterGenerator.overall(entry)
	return total / roster.size()


static func scoreline(goals: int, behinds: int) -> String:
	return "%d.%d (%d)" % [goals, behinds, goals * 6 + behinds]


## Both sides' scores for one off-screen game, from a seed that names the
## game (season, round and teams) so it comes out the same every time.
static func sim_match(seed_key: String, home_ovr: float, away_ovr: float) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(seed_key)
	var home := _sim_side(rng, home_ovr - away_ovr)
	var away := _sim_side(rng, away_ovr - home_ovr)
	return {
		"home_score": scoreline(home.x, home.y), "home_points": home.x * 6 + home.y,
		"away_score": scoreline(away.x, away.y), "away_points": away.x * 6 + away.y,
	}


static func _sim_side(rng: RandomNumberGenerator, ovr_advantage: float) -> Vector2i:
	var goals := rng.randfn(Tuning.CAREER_SIM_GOALS + Tuning.CAREER_SIM_GOALS_PER_OVR * ovr_advantage,
		Tuning.CAREER_SIM_GOALS_SD)
	var behinds := rng.randfn(Tuning.CAREER_SIM_BEHINDS, Tuning.CAREER_SIM_BEHINDS_SD)
	return Vector2i(maxi(roundi(goals), 0), maxi(roundi(behinds), 0))


## One row per team, best first: {team, you, played, won, lost, drawn,
## points_for, points_against, percentage, points}. Ties on points go to
## percentage, then name, so the order never wobbles.
static func ladder(your_team: String, opponents: Array[String], rounds: Array[Dictionary]) -> Array[Dictionary]:
	var rows := {}
	for team: String in [your_team] + opponents:
		rows[team] = {"team": team, "you": team == your_team, "played": 0, "won": 0, "lost": 0,
			"drawn": 0, "points_for": 0, "points_against": 0, "percentage": 0.0, "points": 0}
	for round_entry in rounds:
		if not bool(round_entry.get("played", false)):
			continue
		_add_game(rows, your_team, String(round_entry["opponent"]),
			int(round_entry.get("home_points", 0)), int(round_entry.get("away_points", 0)))
		for game: Dictionary in round_entry.get("others", []):
			if game.has("home_points"):
				_add_game(rows, String(game["home"]), String(game["away"]),
					int(game["home_points"]), int(game["away_points"]))

	var table: Array[Dictionary] = []
	for row: Dictionary in rows.values():
		var against := int(row["points_against"])
		row["percentage"] = float(row["points_for"]) / against * 100.0 if against > 0 \
			else (100.0 if int(row["points_for"]) == 0 else 999.9)
		table.append(row)
	table.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["points"] != b["points"]:
			return a["points"] > b["points"]
		if not is_equal_approx(a["percentage"], b["percentage"]):
			return a["percentage"] > b["percentage"]
		return String(a["team"]) < String(b["team"]))
	return table


static func _add_game(rows: Dictionary, home: String, away: String, home_points: int,
		away_points: int) -> void:
	for side: Array in [[home, home_points, away_points], [away, away_points, home_points]]:
		if not rows.has(side[0]):
			continue
		var row: Dictionary = rows[side[0]]
		var scored: int = side[1]
		var conceded: int = side[2]
		row["played"] += 1
		row["points_for"] += scored
		row["points_against"] += conceded
		if scored > conceded:
			row["won"] += 1
			row["points"] += WIN_POINTS
		elif scored < conceded:
			row["lost"] += 1
		else:
			row["drawn"] += 1
			row["points"] += DRAW_POINTS


## "1st", "2nd", "3rd", "4th" ... "11th", "12th".
static func ordinal(n: int) -> String:
	var suffix := "th"
	if n % 100 < 11 or n % 100 > 13:
		match n % 10:
			1: suffix = "st"
			2: suffix = "nd"
			3: suffix = "rd"
	return "%d%s" % [n, suffix]
