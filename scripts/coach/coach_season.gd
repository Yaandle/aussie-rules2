class_name CoachSeason
extends RefCounted
## A Coach mode save: your club and squad, the league, the season's results and
## your tactics (docs/COACH_MODE_AUDIT.md section 9). Its own file, not
## Career's; a retired Career can start one with that player's club.
##
## Each round you simulate your match (CoachQuickScore, which reads both
## squads and both game plans) or have the engine play it (match_setup(), which
## FullGame takes). The other games are always simulated. Opponents' squads
## aren't saved: they are generated again from the save's seed.
##
## The fixture, ladder and finals draw are CareerSeason's, which are pure
## functions of the results; nothing here writes Career's save.

const SAVE_PATH := "user://coach_save.cfg"
const SECTION := "coach"
const VERSION := 1
const FINALS_TEAMS := 6
## A generated squad's Career attribute levels, and how far a club's own
## squad sits above or below it: some sides are better than others.
const SQUAD_BAND := Vector2i(3, 7)

## The save in play, if one has been loaded or started.
static var current: CoachSeason
## The match FullGame should play next (match_setup()); taken once.
static var pending_match: Dictionary = {}
## The engine match just finished, for the full-time screen; {} otherwise.
static var played_match: Dictionary = {}
## True while FullGame is playing a Coach match, so quitting returns here.
static var in_match := false
## Dev checks turn this off so they never write the player's save.
static var persist := true

var club := ""
var opponents: Array[String] = []
var roster: Array[Dictionary] = []
var band := SQUAD_BAND
var seed_value := 1
var season_index := 0
var quarter_seconds := 180.0
## The three tactics, as the pregame cards index them (CoachGamePlan.from_menu).
var formation := 0   ## balanced, attacking, defensive
var ball_movement := 1   ## corridor, mutual, boundary
var pressure := 1   ## loose, balanced, tight
var rounds: Array[Dictionary] = []
## {seeds, rounds: [{name, games, byes}], out, premier}; {} before the finals.
var finals: Dictionary = {}
var history: Array[Dictionary] = []
## {label, opponent, home_score, away_score, home_points, away_points, watched}
var last_result: Dictionary = {}
var from_career := false


# ── Starting ─────────────────────────────────────────────────────────

## Twelve clubs, one for each mascot, so every play style is in the league.
static func club_names(for_seed: int) -> Array[String]:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("coach_clubs#%d" % for_seed)
	var suburbs: Array = RosterGenerator.SUBURBS.duplicate()
	for i in range(suburbs.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp: Variant = suburbs[i]
		suburbs[i] = suburbs[j]
		suburbs[j] = tmp
	var names: Array[String] = []
	for i in mini(suburbs.size(), RosterGenerator.MASCOTS.size()):
		names.append("%s %s" % [suburbs[i], RosterGenerator.MASCOTS[i]])
	return names


## A new save coaching `club_name`, one of `names` (the league).
static func start(club_name: String, names: Array[String], quarter: float, for_seed: int) -> CoachSeason:
	var season := CoachSeason.new()
	season.club = club_name
	for team in names:
		if team != club_name:
			season.opponents.append(team)
	season.quarter_seconds = quarter
	season.seed_value = for_seed
	season.roster = season.squad(club_name)
	season._start_season()
	current = season
	season.save()
	return season


static func can_start_from_career() -> bool:
	return CareerProfile.has_career() and CareerProfile.retired \
		and not CareerProfile.roster.is_empty() and CareerProfile.league_teams.size() % 2 == 1


## Takes over the club a retired Career finished at: its squad and league. The
## player who retired is you, now coaching, so a new recruit takes the spot.
static func start_from_career(quarter: float, for_seed: int) -> CoachSeason:
	var season := CoachSeason.new()
	season.from_career = true
	season.club = CareerProfile.team_name
	season.opponents.assign(CareerProfile.league_teams)
	season.band = CareerProfile.opponent_band()
	season.quarter_seconds = quarter
	season.seed_value = for_seed
	season.roster = CareerProfile.roster.duplicate(true)
	var mine := CareerProfile.player_roster_index()
	if mine >= 0:
		var recruit: Dictionary = RosterGenerator.generate_team(season.club, for_seed, season.band)[mine]
		recruit["number"] = season.roster[mine].get("number", recruit["number"])
		recruit["id"] = season.roster[mine].get("id", mine)
		season.roster[mine] = recruit
	season._start_season()
	current = season
	season.save()
	return season


func _start_season() -> void:
	var order: Array[String] = opponents.duplicate()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d#fixture#%d" % [seed_value, season_index])
	for i in range(order.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := order[i]
		order[i] = order[j]
		order[j] = tmp
	rounds = CareerSeason.build_rounds(order, order.size())
	finals = {}


# ── The league ───────────────────────────────────────────────────────

func squad(team: String) -> Array[Dictionary]:
	if team == club and not roster.is_empty():
		return roster
	var shift := posmod(hash("%d#strength#%s" % [seed_value, team]), 3) - 1
	var top := Tuning.CAREER_ATTRIBUTE_LEVELS
	return RosterGenerator.generate_team(team, seed_value,
		Vector2i(clampi(band.x + shift, 0, top), clampi(band.y + shift, 0, top)))


## A club's play style: its mascot's (game_plans.json), or, for a side with no
## mascot (an academy, a state), one fixed by its name.
static func style_of(team: String) -> String:
	var style := CoachGamePlan.club_style(team)
	if style != "balanced":
		return style
	var ids: Array = CoachGamePlan.load_presets().keys()
	return String(ids[posmod(hash(team), ids.size())])


static func style_name(team: String) -> String:
	var plan: CoachGamePlan = CoachGamePlan.load_presets().get(style_of(team))
	return plan.display_name if plan != null else "Balanced"


func plan_of(team: String) -> CoachGamePlan:
	if team == club:
		return CoachGamePlan.from_menu(formation, ball_movement, pressure)
	var plan: CoachGamePlan = CoachGamePlan.load_presets().get(style_of(team), CoachGamePlan.new())
	plan.familiarity = 1.0
	return plan


func ladder() -> Array[Dictionary]:
	return CareerSeason.ladder(club, opponents, rounds)


func rounds_played() -> int:
	var n := 0
	for entry in rounds:
		if bool(entry.get("played", false)):
			n += 1
	return n


# ── Where the season is ──────────────────────────────────────────────

func premier() -> String:
	return String(finals.get("premier", ""))


func season_over() -> bool:
	return premier() != ""


## Who you play next, "" if you have no game (season over, or out of finals).
func next_opponent() -> String:
	if rounds_played() < rounds.size():
		return String(rounds[rounds_played()]["opponent"])
	var game := _my_final()
	if game.is_empty():
		return ""
	return String(game["away"]) if game["home"] == club else String(game["home"])


func next_label() -> String:
	if rounds_played() < rounds.size():
		return "Round %d of %d" % [rounds_played() + 1, rounds.size()]
	if season_over():
		return "Season over"
	var list: Array = finals.get("rounds", [])
	return String(list.back()["name"]) if not list.is_empty() else ""


# ── Playing ──────────────────────────────────────────────────────────

## Simulates your next match, and the round round it. Returns last_result, or
## {} if you have no game.
func simulate_next() -> Dictionary:
	var opponent := next_opponent()
	if opponent == "":
		return {}
	var result := CoachQuickScore.play(_game_key(club, opponent), roster, plan_of(club),
		squad(opponent), plan_of(opponent), quarter_seconds)
	_apply(result, false)
	return last_result


## The result of a match the engine played, you as its home side.
func record_played(result: Dictionary) -> void:
	if next_opponent() != "":
		_apply(result, true)


## What FullGame needs to play your next match. `spectate`: both sides AI.
func match_setup(spectate: bool) -> Dictionary:
	var opponent := next_opponent()
	return {
		"home_name": club, "away_name": opponent,
		"home_roster": roster, "away_roster": squad(opponent),
		"home_plan": plan_of(club), "away_plan": plan_of(opponent),
		"quarter_seconds": quarter_seconds, "spectate": spectate,
	}


## Moves on to the next season with the same club and squad.
func next_season() -> void:
	if not season_over():
		return
	var table := ladder()
	var place := 0
	for i in table.size():
		if table[i]["you"]:
			place = i + 1
	history.append({"season": season_index, "place": place, "premier": premier()})
	season_index += 1
	last_result = {}
	_start_season()
	save()


func _game_key(home: String, away: String) -> String:
	return "%d|%d|%d|%d|%s|%s" % [seed_value, season_index, rounds_played(),
		(finals.get("rounds", []) as Array).size(), home, away]


func _apply(result: Dictionary, watched: bool) -> void:
	var opponent := next_opponent()
	last_result = {"label": next_label(), "opponent": opponent, "watched": watched,
		"home_score": result["home_score"], "away_score": result["away_score"],
		"home_points": int(result["home_points"]), "away_points": int(result["away_points"])}
	if rounds_played() < rounds.size():
		var index := rounds_played()
		for game: Dictionary in rounds[index]["others"]:
			game.merge(_simulate(String(game["home"]), String(game["away"])), true)
		rounds[index].merge({"home_points": last_result["home_points"],
			"away_points": last_result["away_points"], "home_score": last_result["home_score"],
			"away_score": last_result["away_score"]}, true)
		rounds[index]["played"] = true
		if rounds_played() >= rounds.size():
			_start_finals()
	else:
		var game := _my_final()
		var you_home: bool = game["home"] == club
		var mine: int = last_result["home_points"]
		var theirs: int = last_result["away_points"]
		_finish_final(game, mine if you_home else theirs, theirs if you_home else mine)
		_advance_finals()
	save()


func _simulate(home: String, away: String) -> Dictionary:
	return CoachQuickScore.play(_game_key(home, away), squad(home), plan_of(home),
		squad(away), plan_of(away), quarter_seconds)


# ── Finals ───────────────────────────────────────────────────────────

func _start_finals() -> void:
	var table := ladder()
	var seeds: Array[String] = []
	for i in mini(FINALS_TEAMS, table.size()):
		seeds.append(String(table[i]["team"]))
	finals = {"seeds": seeds, "rounds": [], "out": [], "premier": ""}
	_draw_finals_round()
	_advance_finals()


func _alive() -> Array[String]:
	var alive: Array[String] = []
	for team: String in finals["seeds"]:
		if not team in finals["out"]:
			alive.append(team)
	return alive


func _draw_finals_round() -> void:
	var pairing := CareerSeason.finals_pairings(_alive())
	var games: Array = []
	for game: Dictionary in pairing["games"]:
		games.append({"home": game["home"], "away": game["away"], "played": false})
	var list: Array = finals["rounds"]
	list.append({"name": CareerSeason.finals_round_name((finals["seeds"] as Array).size(), list.size()),
		"games": games, "byes": pairing["byes"]})


func _my_final() -> Dictionary:
	if finals.is_empty() or season_over():
		return {}
	var list: Array = finals["rounds"]
	for game: Dictionary in list.back()["games"]:
		if not bool(game["played"]) and club in [game["home"], game["away"]]:
			return game
	return {}


## A drawn final goes to the higher seed (there is no extra time).
func _finish_final(game: Dictionary, home_points: int, away_points: int) -> void:
	var seeds: Array = finals["seeds"]
	var home_wins := home_points > away_points or (home_points == away_points \
		and seeds.find(game["home"]) < seeds.find(game["away"]))
	game["played"] = true
	game["home_points"] = home_points
	game["away_points"] = away_points
	game["winner"] = game["home"] if home_wins else game["away"]


## Plays on every final that doesn't need you, round after round.
func _advance_finals() -> void:
	while not season_over():
		var list: Array = finals["rounds"]
		var games: Array = list.back()["games"]
		if not _my_final().is_empty():
			return
		for game: Dictionary in games:
			if not bool(game["played"]):
				var result := _simulate(String(game["home"]), String(game["away"]))
				_finish_final(game, int(result["home_points"]), int(result["away_points"]))
		for game: Dictionary in games:
			finals["out"].append(game["away"] if game["winner"] == game["home"] else game["home"])
		var alive := _alive()
		if alive.size() <= 1:
			finals["premier"] = alive[0]
		else:
			_draw_finals_round()


# ── Save ─────────────────────────────────────────────────────────────

const SAVED: Array[String] = ["club", "opponents", "roster", "band", "seed_value",
	"season_index", "quarter_seconds", "formation", "ball_movement", "pressure", "rounds",
	"finals", "history", "last_result", "from_career"]


static func has_save() -> bool:
	return FileAccess.file_exists(SAVE_PATH)


static func load_save(path := SAVE_PATH) -> CoachSeason:
	var config := ConfigFile.new()
	if config.load(path) != OK or int(config.get_value(SECTION, "version", 0)) != VERSION:
		return null
	var season := CoachSeason.new()
	for key in SAVED:
		if not config.has_section_key(SECTION, key):
			continue
		var value: Variant = config.get_value(SECTION, key)
		var held: Variant = season.get(key)
		if held is Array:
			(held as Array).assign(value)   # keeps the array's type
		else:
			season.set(key, value)
	current = season
	return season


func save(path := SAVE_PATH) -> Error:
	if not persist and path == SAVE_PATH:
		return OK
	var config := ConfigFile.new()
	config.set_value(SECTION, "version", VERSION)
	for key in SAVED:
		config.set_value(SECTION, key, get(key))
	return config.save(path)


## The pending match, once: FullGame calls this when it starts.
static func take_match() -> Dictionary:
	var taken := pending_match
	pending_match = {}
	return taken
