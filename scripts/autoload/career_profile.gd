extends Node

## The Career mode save — one created player, one generated roster, one
## 12-round season. Separate from CharacterProfile (the quick-play Full
## Game/Kick-to-Kick profile) rather than extending it: Career's player
## carries fields quick-play never needed (name/position/number/foot, a
## roster, a season), and the two should never bleed into each other —
## editing your Career player shouldn't touch the quick-play draft, and
## vice versa.
##
## Persisted to its own ConfigFile, same pattern as character_profile.gd
## (and for the same reason: this autoload has to load before Settings,
## see project.godot's [autoload] order, so it can't lean on Settings for
## its own persistence).
##
## Save version 2 (docs/CAREER_AUDIT.md Phase 0):
## * Attributes are levels, one per stat-bar square (Tuning.CAREER_
##   ATTRIBUTE_LEVELS), not free floats — attribute_value() turns one back
##   into the units PlayerController reads. HEIGHT isn't one of them: it is
##   picked when the career is created and never changes (2026-12-28: it used
##   to follow position, so changing position changed your height). A save
##   from before then keeps the height its position gave it (height_for_role()).
## * Every roster entry carries a stable "id", and player_id names yours.
##   Per-player stats are keyed by it: display names repeat (480 name
##   combinations across 36 players a match) and merged two players' tallies.
## * The roster copy of you is kept in sync with these fields on every
##   save (_sync_player_entry()), so a match, the roster table and OVERALL
##   all read one place instead of a creation-time snapshot.
## * `rounds` replaces the bare fixture-name list, so each played round
##   keeps its result.
## * career_seed salts every generated name/roster, so a new career gets
##   new teammates and opponents (the old fixed seeds gave every career the
##   same 12 opponents in the same order). 0 is the version-1 seeding.
## A version-1 file loads and converts in place (_load()).
##
## Seasons (docs/CAREER_AUDIT.md Phase 1): you play in a league
## (league_teams + you) on CareerSeason's round-robin fixture. Recording
## your result also scores that round's other games, so the ladder
## is always complete. Each tier has its own size, season length, ground and
## club names (CareerSeason.LEAGUES: Juniors 6 games on the park oval, Academy
## 6 games, State 6 games between the eight states and territories, the rest
## 12). After the last round, start_next_season(move_up) files the season in
## season_history and either promotes you to a new club in the next league
## (with new teammates and opponents) or starts another season in the same
## league with the same club. A promotion is earned (promotion_earned(): a
## top place and a winning record), and an earned one is still a choice:
## you may stay. Your player (and player_id) carries over either way. A save
## from before leagues existed gets its season rebuilt into one
## (_rebuild_legacy_season()).
##
## League stats (2026-12-23): the box scores of every other club's players
## are never saved. They come from the played rounds
## (league_player_rows()): each game's goals and behinds are dealt out by
## CareerLeagueStats from a seed that names the game, so a game always gives
## the same lines, a dev-simmed round (F8) counts like a played one, and an
## old save has them too. Your own club's lines are season_stats, real for a
## played match and CareerLeagueStats' for a simmed one; a played round also
## keeps the opponent's real tallies on the round (`opponent_stats`).
##
## retire() (season summary → RETIRE) ends the career: `retired` is set, the
## final season is filed, and the CAREER card opens the retirement screen
## until a new career starts.
##
## Finals (2026-12-25): once the last home-and-away round is in, the league's
## top CareerSeason.finals_teams() sides play off (`finals`): Semi Finals, then
## Preliminary Finals, then the Grand Final, a knockout re-seeded each round
## with byes for the top seeds when the field isn't a power of two. Your
## finals are real matches (current_fixture() names your opponent, record_
## result() takes the result), everyone else's are simmed, and if you miss out
## or lose the rest is simmed straight away so the season ends. season_
## complete() still means "the home-and-away rounds are all in"; season_over()
## is the whole season. A drawn final goes to the higher seed. Winning the
## flag always earns the move up (promotion_earned()) and is what "champions"
## means at the top.
##
## Health (2026-12-25, CareerHealth): `health` is a % that a match wears down
## (falls, knocks) and a week of rest and the Recovery treatments put back;
## `injury` is {name, severity, games_out} while one keeps you out, and a
## sidelined round is simulated without you (sim_current_round(true)).

const CONFIG_PATH := "user://career_profile.cfg"
const SECTION := "career"
const SAVE_VERSION := 2

const FOOT_LEFT := "LEFT"
const FOOT_RIGHT := "RIGHT"

## Fixed roster size — a real AFL team (see Tuning.TEAM_SIZE), not a
## Career-specific number.
const ROSTER_SIZE := Tuning.TEAM_SIZE

const DEFAULT_TEAM_NAME := "YOUR JUNIORS U18s"

## CAREER SETTINGS on the Create screen, fixed for the career once it
## starts. Sets where attributes start (start_level()); later phases of
## docs/CAREER_AUDIT.md hang upgrades and opponent strength off it too.
const DIFFICULTY_EASY := 0
const DIFFICULTY_HARD := 1
const DIFFICULTY_NAMES := ["EASY", "HARD"]

## season_outcome() values. PROMOTED means a promotion was earned: moving up
## is still the player's choice (start_next_season()'s `move_up`).
const OUTCOME_PROMOTED := "promoted"
const OUTCOME_CHAMPIONS := "champions"
const OUTCOME_STAY := "stay"

## The four trainable attributes and the Tuning range each level maps
## across — the same ranges the quick-play CHARACTER screen drafts within,
## so a Career player's OVERALL sits on the same scale as everyone else's.
const ATTRIBUTE_RANGES := {
	"speed": [Tuning.CHARACTER_SPEED_MIN, Tuning.CHARACTER_SPEED_MAX],
	"kick_power": [Tuning.CHARACTER_KICK_POWER_MIN, Tuning.CHARACTER_KICK_POWER_MAX],
	"kick_accuracy": [Tuning.CHARACTER_KICK_ACCURACY_MIN, Tuning.CHARACTER_KICK_ACCURACY_MAX],
	"agility": [Tuning.CHARACTER_AGILITY_MIN, Tuning.CHARACTER_AGILITY_MAX],
	"jump": [Tuning.CHARACTER_JUMP_MIN, Tuning.CHARACTER_JUMP_MAX],
}
const ATTRIBUTE_DEFAULTS := {
	"speed": Tuning.CHARACTER_SPEED_DEFAULT,
	"kick_power": Tuning.CHARACTER_KICK_POWER_DEFAULT,
	"kick_accuracy": Tuning.CHARACTER_KICK_ACCURACY_DEFAULT,
	"agility": Tuning.CHARACTER_AGILITY_DEFAULT,
	"jump": Tuning.CHARACTER_JUMP_DEFAULT,
}

var player_name := ""
var difficulty := DIFFICULTY_EASY
var position: TeamFormation.Role = TeamFormation.Role.CENTRE
var number := 1
var foot := FOOT_RIGHT
## Your height in cm, fixed for the career: picked on the create screen and never
## touched by a change of position. -1 until set; player_height() falls back to
## the position's height for a save made before height was its own field, and
## load() pins that value so it stops following position from then on.
var height := -1.0

## Attribute key -> level, 0..Tuning.CAREER_ATTRIBUTE_LEVELS. Starts at the
## level nearest each Tuning default.
var levels := {}

## Squares earned and not yet spent (Edit Player) — upgrades_per_game() for
## every real match recorded, banked without limit; spending is capped per
## attribute by attribute_cap().
var upgrades_available := 0
## The part of an upgrade that simming has earned so far (Tuning.CAREER_SIM_UPGRADE_
## SHARE of a game's upgrades is rarely a whole number); a whole one moves to
## upgrades_available. Always under 1.
var upgrade_credit := 0.0

var model_id := "8thbuild"
var skin_color := ""
var jersey_color := ""
var shorts_color := ""
var boot_color := ""
var socks_color := ""

var team_name := DEFAULT_TEAM_NAME
var career_seed := 0

## Tier in CareerSeason.LEAGUES, and seasons played before this one.
var league_index := 0
var season_index := 0
## The 11 other teams in this season's league.
var league_teams: Array[String] = []
## Finished seasons, oldest first: {season, league, team, position, played,
## won, lost, drawn, outcome, moved_up, player} — `player` is your
## season_stats line, `moved_up` whether you took a promotion that season.
var season_history: Array[Dictionary] = []

## True once the player has retired (retire()): the career is over and the
## retirement screen is what the CAREER card opens.
var retired := false

## False in a headless check, so it can run careers through without writing
## the player's real save.
var persist := true

## This season's box score for your club, roster id -> {games, kicks,
## handballs, marks, tackles, goals, behinds, hitouts} (MatchState.
## PLAYER_STATS). Every played match adds a game to all 18 — no interchange
## yet — and a dev-simmed round adds nothing, so averages are over real
## matches only. Cleared each season; career_stats keeps your totals
## across all of them.
var season_stats := {}
var career_stats := {}

## Team name -> average OVERALL for the sim, rebuilt on demand (generating
## a roster is cheap, but the sim asks for 10 of them a round).
var _ovr_cache := {}

## Every other club's player lines this season (league_player_rows()),
## rebuilt whenever a round is recorded: {key, rows}. See _lines_key().
var _lines_cache := {}

## 18 {id, name, role, number, height, weight, speed, kick_power,
## kick_accuracy, agility} dicts in roster-spawn order (index i's role ==
## TeamFormation.roster_slot(i).role). The entry whose id is player_id is
## you. Empty until a career has been started.
var roster: Array[Dictionary] = []
var player_id := 0

## One {opponent, played, home_score, away_score, home_points, away_points}
## per round. Opponent rosters aren't saved — RosterGenerator rebuilds one
## from its name and career_seed right before the match (opponent_roster()).
var rounds: Array[Dictionary] = []

## The number of rounds played so far, which is also the index of the next
## one. Derived from `rounds` so the two can't disagree.
var games_played: int:
	get:
		var count := 0
		for round_entry in rounds:
			if not bool(round_entry.get("played", false)):
				break
			count += 1
		return count

## The most recent full-time result, for the full-time screen and the
## Dashboard's VIEW STATS: {"opponent": String, "home_score": String,
## "away_score": String, "goals": [{name, value}], "disposals": [{name,
## value}]}. Persisted so the result can be reopened after the full-time
## screen is gone (playtest: "still cannot see the stats page"). Empty
## until a Career match has finished.
var last_result: Dictionary = {}

## The finals series once the home-and-away season is over, {} before that:
## {seeds: [team, ...] best first, rounds: [{name, games: [{home, away,
## played, winner, home_score, away_score, home_points, away_points,
## simulated, level}], byes: [team]}], out: [teams knocked out], premier: team
## or ""}. Rebuilt from the ladder by _ensure_finals() if a save lacks it.
var finals := {}

## Your player's body (CareerHealth): health % (100 fresh), the injury keeping
## you out ({} or {name, severity, games_out, operated}), the recovery hours
## still to spend this week, how often each treatment has been used this week
## (a repeat gives half) and whether an injection has you playing through an
## injury this round.
var health := CareerHealth.MAX_HEALTH
var injury := {}
var recovery_hours_left := Tuning.CAREER_RECOVERY_HOURS
var recovery_used := {}
var played_hurt := false


func _ready() -> void:
	_reset_levels()
	_load()


func has_player() -> bool:
	return not player_name.is_empty()


## A career in progress — what the main menu's CAREER card checks to send
## you to the Dashboard instead of character creation. A retired career still
## has its save (the retirement screen reads it), so check `retired` too.
func has_career() -> bool:
	return has_player() and roster.size() == ROSTER_SIZE and not rounds.is_empty()


## The ground (Settings.FieldStyle ordinal) this season's matches are played on.
func field_style() -> int:
	return CareerSeason.field_style(league_index)


func ground_name() -> String:
	return CareerSeason.ground_name(league_index)


# ── Attributes ───────────────────────────────────────────────────────

static func level_value(key: String, level: int) -> float:
	var range_pair: Array = ATTRIBUTE_RANGES[key]
	var t := clampf(float(level) / float(Tuning.CAREER_ATTRIBUTE_LEVELS), 0.0, 1.0)
	return lerpf(float(range_pair[0]), float(range_pair[1]), t)


## Nearest level to a raw value — used to convert a version-1 save and to
## seed the defaults.
static func level_for(key: String, value: float) -> int:
	var range_pair: Array = ATTRIBUTE_RANGES[key]
	var span := float(range_pair[1]) - float(range_pair[0])
	if span <= 0.0:
		return 0
	return clampi(roundi((value - float(range_pair[0])) / span * Tuning.CAREER_ATTRIBUTE_LEVELS),
		0, Tuning.CAREER_ATTRIBUTE_LEVELS)


static func height_for_role(role: TeamFormation.Role) -> float:
	if role == TeamFormation.Role.RUCK:
		return Tuning.CAREER_HEIGHT_RUCK
	if role in [TeamFormation.Role.FULL_BACK, TeamFormation.Role.CENTRE_HALF_BACK,
			TeamFormation.Role.CENTRE_HALF_FORWARD, TeamFormation.Role.FULL_FORWARD]:
		return Tuning.CAREER_HEIGHT_KEY
	if role in [TeamFormation.Role.BACK_POCKET_LEFT, TeamFormation.Role.BACK_POCKET_RIGHT,
			TeamFormation.Role.FORWARD_POCKET_LEFT, TeamFormation.Role.FORWARD_POCKET_RIGHT,
			TeamFormation.Role.ROVER]:
		return Tuning.CAREER_HEIGHT_SMALL
	return Tuning.CAREER_HEIGHT_MEDIUM


func level(key: String) -> int:
	return int(levels.get(key, 0))


func set_level(key: String, value: int) -> void:
	levels[key] = clampi(value, 0, Tuning.CAREER_ATTRIBUTE_LEVELS)


## The attribute in the units PlayerController and RosterGenerator use.
func attribute_value(key: String) -> float:
	return level_value(key, level(key))


func player_height() -> float:
	return height if height > 0.0 else height_for_role(position)


func _reset_levels() -> void:
	for key: String in ATTRIBUTE_RANGES:
		levels[key] = level_for(key, float(ATTRIBUTE_DEFAULTS[key]))


func upgrades_per_game() -> int:
	return Tuning.CAREER_UPGRADES_PER_GAME_HARD if difficulty == DIFFICULTY_HARD \
		else Tuning.CAREER_UPGRADES_PER_GAME_EASY


## The highest level an upgrade can take an attribute to in this league.
func attribute_cap() -> int:
	return mini(Tuning.CAREER_ATTRIBUTE_CAP_START + league_index, Tuning.CAREER_ATTRIBUTE_LEVELS)


## Where every trainable attribute starts for `for_difficulty`.
static func start_level(for_difficulty: int) -> int:
	return Tuning.CAREER_START_LEVEL_HARD if for_difficulty == DIFFICULTY_HARD \
		else Tuning.CAREER_START_LEVEL_EASY


# ── Roster ───────────────────────────────────────────────────────────

## Your index in `roster` (= your roster-spawn slot), or -1 with no career.
func player_roster_index() -> int:
	for i in roster.size():
		if int(roster[i].get("id", -1)) == player_id:
			return i
	return RosterGenerator.roster_index_for_role(roster, position)


## Moves you to `role`'s slot: your entry and the teammate already there
## swap places, each taking the role of the slot they land in. Without the
## swap a position change put the human on a generated teammate (their
## name, their stats) while your own player ran as AI in the old slot.
func set_position(role: TeamFormation.Role) -> void:
	position = role
	var from := player_roster_index()
	var to := RosterGenerator.roster_index_for_role(roster, role)
	if from >= 0 and to >= 0 and from != to:
		var displaced := roster[to]
		roster[to] = roster[from]
		roster[from] = displaced
		roster[from]["role"] = TeamFormation.roster_slot(from)["role"]
	save()


## Takes `value` as your number; a teammate already wearing it gets your
## old one, so two players never share a jumper.
func set_number(value: int) -> void:
	_take_number(value)
	save()


func _take_number(value: int) -> void:
	value = clampi(value, 1, 99)
	var mine := player_roster_index()
	var old_number := number if mine < 0 else int(roster[mine]["number"])
	for i in roster.size():
		if i != mine and int(roster[i]["number"]) == value:
			roster[i]["number"] = old_number
	number = value


## Writes your current identity and attributes into your roster entry.
func _sync_player_entry() -> void:
	var i := player_roster_index()
	if i < 0:
		return
	var entry := roster[i]
	entry["id"] = player_id
	entry["name"] = player_name
	entry["role"] = position
	entry["number"] = number
	entry["height"] = player_height()
	for key: String in ATTRIBUTE_RANGES:
		entry[key] = attribute_value(key)


func opponent_roster() -> Array[Dictionary]:
	return _league_roster(current_fixture())


## Any team in the current league, as RosterGenerator rebuilds it. An
## opponent's squad sits in opponent_band(); your own club's in the
## league's plain band.
func _league_roster(team: String, opponent := true) -> Array[Dictionary]:
	var band := opponent_band() if opponent else CareerSeason.league_band(league_index)
	return RosterGenerator.generate_team(team, _league_salt(), band)


## The league's band moved by difficulty: weaker opponents on Easy,
## stronger on Hard (Tuning.CAREER_OPPONENT_BAND_SHIFT_*).
func opponent_band() -> Vector2i:
	var shift := Tuning.CAREER_OPPONENT_BAND_SHIFT_HARD if difficulty == DIFFICULTY_HARD \
		else Tuning.CAREER_OPPONENT_BAND_SHIFT_EASY
	return CareerSeason.league_band(league_index, shift)


## The away AI's AIBrain.press_intensity and reaction_scale in a Career
## match, by difficulty (Tuning.CAREER_AI_*).
func ai_press() -> float:
	return Tuning.CAREER_AI_PRESS_HARD if difficulty == DIFFICULTY_HARD else Tuning.CAREER_AI_PRESS_EASY


func ai_reaction_scale() -> float:
	return Tuning.CAREER_AI_REACTION_HARD if difficulty == DIFFICULTY_HARD \
		else Tuning.CAREER_AI_REACTION_EASY


## Salt for this league's generated names and squads. League 0 uses
## career_seed itself, so a version-1 save (seed 0) keeps its names.
func _league_salt() -> int:
	return career_seed if league_index == 0 else hash("%d#league%d" % [career_seed, league_index])


## Joins `club` in the current league: its generated squad with you
## spliced into your position's slot. Ids carry on from the last club's,
## so a player id never repeats within a career; you keep player_id (or
## take your slot's id on a brand-new career), your number (swapping with
## whoever had it) and your weight.
func _join_club(club: String) -> void:
	var first_id := 1
	var carried_weight := -1.0
	var mine := player_roster_index()
	if mine >= 0:
		carried_weight = float(roster[mine].get("weight", -1.0))
	for entry in roster:
		first_id = maxi(first_id, int(entry.get("id", 0)) + 1)

	team_name = club
	roster = _league_roster(club, false)
	for i in roster.size():
		roster[i]["id"] = first_id + i
	var slot := RosterGenerator.roster_index_for_role(roster, position)
	if player_id <= 0:
		player_id = int(roster[slot]["id"])
	roster[slot]["id"] = player_id
	if carried_weight > 0.0:
		roster[slot]["weight"] = carried_weight
	var wanted_number := number
	number = int(roster[slot]["number"])
	_take_number(wanted_number)


# ── Season ───────────────────────────────────────────────────────────

func season_length() -> int:
	return rounds.size()


## True once every round has been played.
func season_complete() -> bool:
	return games_played >= rounds.size()


## Who you play next: the home-and-away round's opponent, or in the finals the
## side across from you in your unplayed final. "" when you have no game (the
## season is over, or you are out of the finals).
func current_fixture() -> String:
	var index := games_played
	if index >= rounds.size():
		var game := finals_game()
		if game.is_empty():
			return ""
		return String(game["away"]) if String(game["home"]) == team_name else String(game["home"])
	return String(rounds[index]["opponent"])


## Called once, on character creation, after the identity fields and
## `difficulty` are set: every attribute on difficulty's start_level(), a
## fresh seed, a club and league in the first tier, an
## 18-player roster with you spliced into your position's slot, and the
## season's fixture. Overwrites any career in progress — the Dashboard's
## New Career asks before getting here. WEIGHT has no draft row (same
## "flavour only" status it has on the quick-play CHARACTER screen), so
## you keep your slot's generated weight.
func start_career() -> void:
	if height <= 0.0:
		height = Tuning.CHARACTER_HEIGHT_DEFAULT
	for key: String in ATTRIBUTE_RANGES:
		set_level(key, start_level(difficulty))
	upgrades_available = 0
	upgrade_credit = 0.0
	career_seed = _new_seed()
	league_index = 0
	season_index = 0
	retired = false
	season_history.clear()
	season_stats.clear()
	career_stats.clear()
	roster.clear()
	player_id = 0
	_ovr_cache.clear()
	_lines_cache = {}
	health = CareerHealth.MAX_HEALTH
	injury = {}
	_new_week()
	_enter_league()
	_start_season()
	last_result = {}
	save()


## A club and the rest of the current league (CareerSeason.league_size(): 11
## opponents, or 7 in the State league), all drawn from that league's own
## name list so they never repeat within it.
func _enter_league() -> void:
	var names := RosterGenerator.generate_league_names(CareerSeason.naming(league_index),
		CareerSeason.league_size(league_index), _league_salt())
	league_teams.assign(names.slice(1))
	_join_club(names[0])


## This season's fixture: the league's teams in a per-season order, so a
## repeat season in the same league isn't the same draw again.
func _start_season() -> void:
	var order: Array[String] = league_teams.duplicate()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d#season%d#%d" % [career_seed, league_index, season_index])
	for i in range(order.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := order[i]
		order[i] = order[j]
		order[j] = tmp
	rounds = CareerSeason.build_rounds(order, CareerSeason.season_rounds(league_index))
	finals = {}
	_lines_cache = {}


## Records the current round's result and advances to the next one. Score
## text is whatever MatchState.scoreline() produced for each side, kept as
## display strings; the points are kept as numbers for the ladder. The
## round's other games are scored here too (_sim_other_games()). Once every
## round is in, a result is a finals game's (_record_final()). The week closes
## either way (_close_week()): a played match wears your body down, a round
## you sat out heals an injury a game, and the weekly rest comes in.
func record_result(result: Dictionary = {}) -> void:
	var index := games_played
	if index >= rounds.size():
		if is_finals_match():
			_record_final(result)
		return
	var round_entry := rounds[index]
	round_entry["played"] = true
	for key in ["home_score", "away_score", "home_points", "away_points", "simulated",
			"opponent_stats"]:
		if result.has(key):
			round_entry[key] = result[key]
	_sim_other_games(index)
	# A real match (it carries the box score) earns upgrades. The count rides
	# on the result for the full-time card. A simmed round brings a simulated
	# box score instead (sim_current_round()): the stats pages move with the
	# ladder and it earns a quarter of a game's upgrades (_grant_sim_upgrades()).
	if result.get("player_stats") is Dictionary:
		_add_player_stats(result["player_stats"])
		upgrades_available += upgrades_per_game()
		result["upgrades"] = upgrades_per_game()
	elif result.get("sim_stats") is Dictionary:
		_add_player_stats(result["sim_stats"])
		_grant_sim_upgrades(result)
	_close_week(result, index)
	_lines_cache = {}
	_remember_result(result)
	# The last round in opens the finals.
	_ensure_finals()
	save()


## A simmed game's share of the upgrades a played one gives
## (Tuning.CAREER_SIM_UPGRADE_SHARE), unless you sat it out injured. The
## fraction is kept in upgrade_credit until it makes a whole one; the result
## gets the whole ones it paid, as a played match's does.
func _grant_sim_upgrades(result: Dictionary) -> void:
	if bool(result.get("sat_out", false)):
		return
	upgrade_credit += float(upgrades_per_game()) * Tuning.CAREER_SIM_UPGRADE_SHARE
	var whole := floori(upgrade_credit + 0.0001)
	upgrade_credit = maxf(upgrade_credit - float(whole), 0.0)
	if whole > 0:
		upgrades_available += whole
		result["upgrades"] = whole


## The full-time card's copy of a result: everything but the box scores, which
## are folded into the stats above.
func _remember_result(result: Dictionary) -> void:
	if result.is_empty():
		return
	last_result = result
	for key in ["player_stats", "sim_stats", "opponent_stats", "body_load"]:
		last_result.erase(key)


## `stats` is FullGame's {roster id: {stat: n}} for every HOME player.
func _add_player_stats(stats: Dictionary) -> void:
	for id in stats:
		var key := int(id)
		var row: Dictionary = season_stats.get(key, {})
		season_stats[key] = row
		_add_line(row, stats[id])
		if key == player_id:
			_add_line(career_stats, stats[id])


func _add_line(into: Dictionary, match_line: Dictionary) -> void:
	into["games"] = int(into.get("games", 0)) + 1
	for stat: String in MatchState.PLAYER_STATS:
		into[stat] = int(into.get(stat, 0)) + int(match_line.get(stat, 0))


## A season_stats/career_stats line's count of `stat` — a PLAYER_STATS
## entry, "games", or "disposals" (kicks + handballs).
static func stat_total(line: Dictionary, stat: String) -> int:
	if stat == "disposals":
		return int(line.get("kicks", 0)) + int(line.get("handballs", 0))
	return int(line.get(stat, 0))


## This season's line for roster id `id` (empty before their first game).
func season_line(id: int) -> Dictionary:
	return season_stats.get(id, {})


## Scores your own game with the same off-screen sim as everyone else's and
## records it, so a season can be run through without playing it: the
## Dashboard's debug key (F8), and the real way an injured player's rounds are
## played (`sit_out`, or automatically while is_sidelined()): the club plays
## on without you and you get no game or stats out of it. Marked "simulated" on the
## round. Its box score is simulated too (CareerLeagueStats), for your own club
## here and for the other clubs through league_player_rows(), so VIEW STATS
## moves with the ladder instead of staying at zero; unless you sat it out it
## earns a quarter of a played game's upgrades (_grant_sim_upgrades()).
## In the finals it plays your final (_sim_your_final()).
func sim_current_round(sit_out := false) -> void:
	sit_out = sit_out or is_sidelined()
	if season_complete():
		_ensure_finals()
		if is_finals_match():
			_sim_your_final(sit_out)
		return
	var opponent := current_fixture()
	var key := _game_key(games_played, team_name, opponent)
	var mine := CareerSeason.team_ovr(roster)
	var result := CareerSeason.sim_match(key, mine, _team_ovr(opponent))
	result["opponent"] = opponent
	result["simulated"] = true
	result["sat_out"] = sit_out
	var score := CareerSeason.parse_score(String(result["home_score"]))
	var lines := CareerLeagueStats.simulate_team(key + "|you", roster, score.x, score.y,
		mine - _team_ovr(opponent))
	var stats := {}
	for i in mini(lines.size(), roster.size()):
		lines[i].erase("games")
		stats[int(roster[i].get("id", i))] = lines[i]
	if sit_out:
		# You weren't there: no game and no stats for you this round.
		stats.erase(player_id)
	result["sim_stats"] = stats
	record_result(result)


## Dev-only: sims every round left in the season, finals included.
func sim_rest_of_season() -> void:
	while not season_complete():
		sim_current_round()
	_ensure_finals()
	while is_finals_match():
		sim_current_round()


func _sim_other_games(index: int) -> void:
	for game: Dictionary in rounds[index].get("others", []):
		var home := String(game["home"])
		var away := String(game["away"])
		game.merge(CareerSeason.sim_match(_game_key(index, home, away),
			_team_ovr(home), _team_ovr(away)), true)


func _game_key(index: int, home: String, away: String) -> String:
	return "%d|%d|%d|%d|%s|%s" % [career_seed, league_index, season_index, index, home, away]


func _team_ovr(team: String) -> float:
	var key := "%d|%d|%s" % [career_seed, league_index, team]
	if not _ovr_cache.has(key):
		_ovr_cache[key] = CareerSeason.team_ovr(_league_roster(team))
	return _ovr_cache[key]


func ladder() -> Array[Dictionary]:
	return CareerSeason.ladder(team_name, league_teams, rounds)


## Your place on the ladder, 1-based.
func ladder_position() -> int:
	var table := ladder()
	for i in table.size():
		if table[i]["you"]:
			return i + 1
	return table.size()


## True when this finish earns a move up: the premiership, or a place in the
## top Tuning.CAREER_PROMOTION_PLACES AND more than
## Tuning.CAREER_PROMOTION_MIN_WIN_SHARE of your games won. The top league
## has nowhere to go to. A season you didn't finish (finals included) earns
## nothing.
func promotion_earned() -> bool:
	if CareerSeason.is_top_league(league_index) or not season_over():
		return false
	if is_premier():
		return true
	var row: Dictionary = ladder()[ladder_position() - 1]
	var played := int(row["played"])
	return ladder_position() <= Tuning.CAREER_PROMOTION_PLACES and played > 0 \
		and float(row["won"]) / played > Tuning.CAREER_PROMOTION_MIN_WIN_SHARE


## What finishing where you are now means, once the season is over.
func season_outcome() -> String:
	if CareerSeason.is_top_league(league_index):
		return OUTCOME_CHAMPIONS if is_premier() else OUTCOME_STAY
	return OUTCOME_PROMOTED if promotion_earned() else OUTCOME_STAY


## season_outcome() in words, for the Dashboard and the Season Summary.
func season_outcome_text() -> String:
	match season_outcome():
		OUTCOME_PROMOTED:
			return "Promoted to %s" % CareerSeason.league_name(league_index + 1)
		OUTCOME_CHAMPIONS:
			return "Champions of %s" % CareerSeason.league_name(league_index)
	return "Another season in %s" % CareerSeason.league_name(league_index)


## One line on what it takes to go up from here, for the pregame/summary
## screens ("Finish top 2 with a winning record to go up.").
func promotion_rule_text() -> String:
	if CareerSeason.is_top_league(league_index):
		return "Win the premiership." if finals_size() >= 2 else "Finish 1st."
	if finals_size() >= 2:
		return "Finish top %d with a winning record, or win the premiership, to go up." \
			% Tuning.CAREER_PROMOTION_PLACES
	return "Finish top %d with a winning record to go up." % Tuning.CAREER_PROMOTION_PLACES


## Files the finished season in season_history (`moved_up`: you took a
## promotion).
func _file_season(moved_up: bool) -> void:
	var row: Dictionary = ladder()[ladder_position() - 1]
	season_history.append({
		"season": season_index + 1, "league": CareerSeason.league_name(league_index),
		"team": team_name, "position": ladder_position(), "played": row["played"],
		"won": row["won"], "lost": row["lost"], "drawn": row["drawn"],
		"outcome": season_outcome(), "moved_up": moved_up,
		"premier": is_premier(), "finals": String(finals_result()["result"]),
		"player": season_line(player_id).duplicate(),
	})


## Files the finished season and starts the next one: up a league with a
## new club if `move_up` and a promotion was earned, else the same league and
## club again (the chip on the season summary that says "another season in
## JUNIORS U18s" — a choice even when you could have gone up).
func start_next_season(move_up := true) -> void:
	if not season_over() or retired:
		return
	var moving := move_up and season_outcome() == OUTCOME_PROMOTED
	_file_season(moving)
	_off_season()
	season_stats.clear()
	season_index += 1
	if moving:
		league_index += 1
		_enter_league()
	_start_season()
	last_result = {}
	save()


## Ends the career at the end of a season: the season is filed, `retired` is
## set and the save is kept for the retirement screen (career_summary()).
## Only a finished season can be the last one.
func retire() -> void:
	if not season_over() or retired:
		return
	_file_season(false)
	retired = true
	save()


## The whole career in numbers, for the retirement screen: seasons filed in
## season_history plus your career_stats line.
func career_summary() -> Dictionary:
	var wins := 0
	var losses := 0
	var draws := 0
	var titles := 0
	var promotions := 0
	var top_league := 0
	var best_place := 99
	var clubs: Array[String] = []
	var leagues: Array[int] = []
	for entry in season_history:
		wins += int(entry.get("won", 0))
		losses += int(entry.get("lost", 0))
		draws += int(entry.get("drawn", 0))
		# A premiership; a season filed before finals existed has no flag, so
		# finishing first stands in for one.
		if bool(entry.get("premier", int(entry.get("position", 99)) == 1)):
			titles += 1
		if bool(entry.get("moved_up", false)):
			promotions += 1
		best_place = mini(best_place, int(entry.get("position", 99)))
		var club := String(entry.get("team", ""))
		if not club.is_empty() and not club in clubs:
			clubs.append(club)
		for i in CareerSeason.LEAGUES.size():
			if CareerSeason.league_name(i) == String(entry.get("league", "")):
				top_league = maxi(top_league, i)
				if not i in leagues:
					leagues.append(i)
	if season_history.is_empty():
		top_league = league_index
		leagues.append(league_index)
		if not team_name.is_empty():
			clubs.append(team_name)
	var line := career_stats
	return {
		"name": player_name, "seasons": season_history.size(),
		"games": stat_total(line, "games"), "wins": wins, "losses": losses, "draws": draws,
		"kicks": stat_total(line, "kicks"), "handballs": stat_total(line, "handballs"),
		"disposals": stat_total(line, "disposals"), "marks": stat_total(line, "marks"),
		"tackles": stat_total(line, "tackles"), "goals": stat_total(line, "goals"),
		"behinds": stat_total(line, "behinds"), "hitouts": stat_total(line, "hitouts"),
		"titles": titles, "promotions": promotions, "top_league": top_league,
		"top_league_name": CareerSeason.league_name(top_league),
		"best_place": best_place if best_place < 99 else 0, "clubs": clubs, "leagues": leagues,
		"difficulty": DIFFICULTY_NAMES[difficulty], "position": position, "number": number,
	}


# ── Finals ───────────────────────────────────────────────────────────

## Teams in this league's finals (0 or 1: it has none).
func finals_size() -> int:
	return CareerSeason.finals_teams(league_index)


## The series has been drawn up: every home-and-away round is in and the league
## has finals.
func has_finals() -> bool:
	_ensure_finals()
	return not finals.is_empty()


## A premier has been found.
func finals_complete() -> bool:
	_ensure_finals()
	return not finals.is_empty() and not String(finals.get("premier", "")).is_empty()


## The whole season is done: every round, and the finals if the league has them.
## What the Season Summary, retiring and starting the next season wait on.
func season_over() -> bool:
	if not season_complete():
		return false
	_ensure_finals()
	return finals_size() < 2 or finals_complete()


## Your club won the Grand Final.
func is_premier() -> bool:
	return finals_complete() and String(finals["premier"]) == team_name


## The final you have still to play in the round being played, {} when you have
## none: no finals, a bye, knocked out, or already played it.
func finals_game() -> Dictionary:
	if not season_complete():
		return {}
	_ensure_finals()
	if finals.is_empty() or finals_complete():
		return {}
	var round_list: Array = finals["rounds"]
	var current: Dictionary = round_list[round_list.size() - 1]
	for game: Dictionary in current["games"]:
		if not bool(game.get("played", false)) and team_name in [game["home"], game["away"]]:
			return game
	return {}


## True while the match you are about to play is a final.
func is_finals_match() -> bool:
	return not finals_game().is_empty()


## The round being played now (the last one drawn up): "Semi Final", ...
func finals_round_name() -> String:
	_ensure_finals()
	if finals.is_empty():
		return ""
	var round_list: Array = finals["rounds"]
	return String(round_list[round_list.size() - 1]["name"])


## How your finals went: {result, round, text}. `result` is "none" (no finals),
## "missed", "alive" (still in it), "eliminated", "runner_up" or "premiers";
## `round` is where you went out.
func finals_result() -> Dictionary:
	_ensure_finals()
	if finals.is_empty():
		return {"result": "none", "round": "", "text": ""}
	if not team_name in finals["seeds"]:
		return {"result": "missed", "round": "", "text": "Missed the finals"}
	if String(finals.get("premier", "")) == team_name:
		return {"result": "premiers", "round": "", "text": "Premiers"}
	if team_name in finals["out"]:
		var lost_in := ""
		for round_entry: Dictionary in finals["rounds"]:
			for game: Dictionary in round_entry["games"]:
				if team_name in [game["home"], game["away"]] and bool(game.get("played", false)) \
						and String(game.get("winner", "")) != team_name:
					lost_in = String(round_entry["name"])
		if lost_in == CareerSeason.finals_round_name(2, 1):
			return {"result": "runner_up", "round": lost_in, "text": "Runners-up"}
		return {"result": "eliminated", "round": lost_in, "text": "Out in the %s" % lost_in}
	return {"result": "alive", "round": finals_round_name(), "text": "Into the %s" % finals_round_name()}


## Draws the series up from the ladder once the last round is in (and for a
## save that finished its rounds before finals existed), then plays on every
## game that doesn't need you (_advance_finals()). A league with no finals, or
## a season still being played, does nothing.
func _ensure_finals() -> void:
	if not finals.is_empty() or not season_complete() or finals_size() < 2:
		return
	var table := ladder()
	var seeds: Array[String] = []
	for i in mini(finals_size(), table.size()):
		seeds.append(String(table[i]["team"]))
	finals = {"seeds": seeds, "rounds": [], "out": [], "premier": ""}
	_build_finals_round()
	_advance_finals()


## Draws the next round from the sides still alive.
func _build_finals_round() -> void:
	var alive: Array[String] = []
	for team: String in finals["seeds"]:
		if not team in finals["out"]:
			alive.append(team)
	var pairing := CareerSeason.finals_pairings(alive)
	var games: Array = []
	for game: Dictionary in pairing["games"]:
		games.append({"home": game["home"], "away": game["away"], "played": false})
	var round_list: Array = finals["rounds"]
	round_list.append({
		"name": CareerSeason.finals_round_name((finals["seeds"] as Array).size(), round_list.size()),
		"games": games, "byes": pairing["byes"],
	})


## Plays the round being played to its end, and every round after it, up to the
## point it needs you: your own unplayed final stops it. A round with you
## knocked out of it (or on a bye) is simmed whole, losers drop into `out`, the
## next round is drawn, and the last game's winner is the premier.
func _advance_finals() -> void:
	while not finals.is_empty() and String(finals["premier"]).is_empty():
		var round_list: Array = finals["rounds"]
		var games: Array = (round_list[round_list.size() - 1] as Dictionary)["games"]
		for game: Dictionary in games:
			if not bool(game["played"]) and team_name in [game["home"], game["away"]]:
				return
		for i in games.size():
			var game: Dictionary = games[i]
			if not bool(game["played"]):
				_sim_final(game, round_list.size() - 1, i)
		for game: Dictionary in games:
			finals["out"].append(String(game["away"]) if String(game["winner"]) == String(game["home"])
				else String(game["home"]))
		var alive: Array[String] = []
		for team: String in finals["seeds"]:
			if not team in finals["out"]:
				alive.append(team)
		if alive.size() <= 1:
			finals["premier"] = alive[0] if not alive.is_empty() else ""
			return
		_build_finals_round()


## One final nobody plays, scored like the rest of the league's games and from
## a seed that names it. A level score is settled for the home (higher-seeded) side.
func _sim_final(game: Dictionary, round_index: int, game_index: int) -> void:
	var home := String(game["home"])
	var away := String(game["away"])
	var key := "%d|%d|%d|final%d|%d|%s|%s" % [career_seed, league_index, season_index, round_index,
		game_index, home, away]
	game.merge(CareerSeason.sim_final_match(key, _final_ovr(home), _final_ovr(away)), true)
	game["played"] = true
	game["simulated"] = true
	game["winner"] = home if int(game["home_points"]) >= int(game["away_points"]) else away


## A club's strength for a final: yours is your roster as it is now.
func _final_ovr(team: String) -> float:
	return CareerSeason.team_ovr(roster) if team == team_name else _team_ovr(team)


## Plays your own final off-screen (the dev key, or an injured player's week),
## as a result in the shape a real match gives record_result(): you are the
## home side of it whatever the bracket says.
func _sim_your_final(sat_out: bool) -> void:
	var game := finals_game()
	var home := String(game["home"])
	var away := String(game["away"])
	var round_list: Array = finals["rounds"]
	var key := "%d|%d|%d|final%d|you|%s|%s" % [career_seed, league_index, season_index,
		round_list.size() - 1, home, away]
	var sim := CareerSeason.sim_final_match(key, _final_ovr(home), _final_ovr(away))
	var you_home := home == team_name
	_record_final({
		"opponent": away if you_home else home,
		"home_score": sim["home_score" if you_home else "away_score"],
		"away_score": sim["away_score" if you_home else "home_score"],
		"home_points": sim["home_points" if you_home else "away_points"],
		"away_points": sim["away_points" if you_home else "home_points"],
		"simulated": true, "sat_out": sat_out,
	})


## Your final's result (from the match, or _sim_your_final()): written into the
## bracket (its home is the better seed, your match's home is always you),
## settled if level, then the round plays on without you (_advance_finals()).
## A real match earns upgrades and counts in your career totals but not in the
## season's stats, which the league's tables compare over the same rounds for
## everyone. The result gets a `finals` note for the full-time card.
func _record_final(result: Dictionary) -> void:
	var game := finals_game()
	if game.is_empty():
		return
	var round_list: Array = finals["rounds"]
	var current: Dictionary = round_list[round_list.size() - 1]
	var you_home := String(game["home"]) == team_name
	var mine := int(result.get("home_points", 0))
	var theirs := int(result.get("away_points", 0))
	var level := mine == theirs
	var mine_score := String(result.get("home_score", "-"))
	var theirs_score := String(result.get("away_score", "-"))
	game["home_score"] = mine_score if you_home else theirs_score
	game["away_score"] = theirs_score if you_home else mine_score
	game["home_points"] = mine if you_home else theirs
	game["away_points"] = theirs if you_home else mine
	game["played"] = true
	game["simulated"] = bool(result.get("simulated", false))
	game["level"] = level
	var opponent := String(game["away"]) if you_home else String(game["home"])
	var you_won := mine > theirs or (level and you_home)
	game["winner"] = team_name if you_won else opponent
	if result.get("player_stats") is Dictionary:
		var line: Variant = (result["player_stats"] as Dictionary).get(player_id, {})
		if line is Dictionary:
			_add_line(career_stats, line)
		upgrades_available += upgrades_per_game()
		result["upgrades"] = upgrades_per_game()
	elif bool(result.get("simulated", false)):
		_grant_sim_upgrades(result)
	_close_week(result, 100 + round_list.size())
	_advance_finals()
	var outcome := "advance"
	if is_premier():
		outcome = "premiers"
	elif team_name in finals["out"]:
		outcome = "runner_up" if finals_result()["result"] == "runner_up" else "eliminated"
	result["finals"] = {"round": String(current["name"]), "outcome": outcome, "level": level,
		"next": finals_round_name() if outcome == "advance" else ""}
	_remember_result(result)
	save()


# ── Body ─────────────────────────────────────────────────────────────

## Out with an injury: the round is simulated without you. An injection (played_hurt) puts you
## back on the list for the round.
func is_sidelined() -> bool:
	return not injury.is_empty() and int(injury.get("games_out", 0)) > 0 and not played_hurt


## The health the next match is played at (an injection caps it).
func match_health() -> float:
	return CareerHealth.effective_health(health, played_hurt)


## "FIT · 82%" or "INJURED · Hamstring strain · 2 games", for the Dashboard.
func health_text() -> String:
	if not injury.is_empty():
		var out := int(injury.get("games_out", 0))
		return "INJURED · %s · %d game%s" % [String(injury.get("name", "")), out, "" if out == 1 else "s"]
	return "%s · %.0f%%" % [CareerHealth.label(health), health]


## Every treatment on the Recovery menu with what it would do now:
## [{treatment, reason ("" when it can be used), effect, used}].
func recovery_menu() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for entry: Dictionary in CareerHealth.TREATMENTS:
		var used := int(recovery_used.get(String(entry["id"]), 0))
		rows.append({"treatment": entry, "used": used,
			"reason": CareerHealth.unavailable_reason(entry, health, injury, recovery_hours_left,
				played_hurt),
			"effect": CareerHealth.effect_text(entry, used, injury)})
	return rows


## Spends the hours on treatment `id`. Returns {ok, text}: `text` is what
## happened, or why it didn't.
func treat(id: String) -> Dictionary:
	var entry := CareerHealth.treatment(id)
	if entry.is_empty():
		return {"ok": false, "text": "Unknown treatment"}
	var reason := CareerHealth.unavailable_reason(entry, health, injury, recovery_hours_left, played_hurt)
	if not reason.is_empty():
		return {"ok": false, "text": reason}
	var used := int(recovery_used.get(id, 0))
	var before := health
	health = minf(health + CareerHealth.gain_for(entry, used), CareerHealth.MAX_HEALTH)
	var parts: Array[String] = []
	if health > before:
		parts.append("+%.0f%% health" % (health - before))
	var injury_name := String(injury.get("name", ""))
	if int(entry["heals"]) > 0 and not injury.is_empty() and int(injury["severity"]) < CareerHealth.MAJOR:
		injury["games_out"] = int(injury["games_out"]) - int(entry["heals"])
		if int(injury["games_out"]) <= 0:
			injury = {}
			parts.append("%s healed" % injury_name)
		else:
			parts.append("a game off your %s" % injury_name.to_lower())
	if bool(entry["play_hurt"]):
		played_hurt = true
		parts.append("numbed: you can play this round, but it will flare up")
	if bool(entry["surgery"]):
		injury["games_out"] = mini(int(injury["games_out"]), Tuning.CAREER_INJURY_SURGERY_GAMES)
		injury["operated"] = true
		parts.append("%s operated on: %d games" % [injury_name, int(injury["games_out"])])
	recovery_hours_left -= int(entry["hours"])
	recovery_used[id] = used + 1
	save()
	return {"ok": true, "text": "%s: %s" % [String(entry["name"]).capitalize(), ", ".join(parts)]}


## What a played match did to your body: its Load (CareerHealth.Load.to_dict())
## turned into damage and maybe an injury, an injury you played through made
## worse. Returns the note the full-time card shows.
func _apply_match_body(load: Dictionary, seed_index: int) -> Dictionary:
	var key := "%d|%d|%d|%d|body" % [career_seed, league_index, season_index, seed_index]
	var res := CareerHealth.resolve_match(load, health, key)
	var note := {"health_before": health, "falls": int(load.get("falls", 0)),
		"contacts": int(load.get("contacts", 0)), "injury": {}, "aggravated": false}
	health = float(res["health_after"])
	if not injury.is_empty():
		if played_hurt:
			injury["games_out"] = int(injury["games_out"]) + Tuning.CAREER_INJURY_PLAYED_HURT_GAMES
			health = maxf(health - Tuning.CAREER_INJURY_PLAYED_HURT_COST, 0.0)
			note["aggravated"] = true
	elif not (res["injury"] as Dictionary).is_empty():
		injury = (res["injury"] as Dictionary).duplicate()
		note["injury"] = injury.duplicate()
	played_hurt = false
	note["health_after"] = health
	note["damage"] = float(note["health_before"]) - health
	return note


## A round missed through injury: a game off the layoff, healed at nil.
func _sit_out_round() -> Dictionary:
	var note := {"health_before": health, "health_after": health, "damage": 0.0, "falls": 0,
		"contacts": 0, "injury": {}, "aggravated": false, "sat_out": true, "recovered": ""}
	if not injury.is_empty():
		injury["games_out"] = int(injury["games_out"]) - 1
		if int(injury["games_out"]) <= 0:
			note["recovered"] = String(injury.get("name", ""))
			injury = {}
	return note


## The week turns over (a round was recorded): the rest comes in and the
## recovery hours, and last week's treatments, start again.
func _new_week() -> void:
	health = minf(health + Tuning.CAREER_HEALTH_WEEKLY_REST, CareerHealth.MAX_HEALTH)
	_reset_week_budget()


func _reset_week_budget() -> void:
	recovery_hours_left = Tuning.CAREER_RECOVERY_HOURS
	recovery_used = {}
	played_hurt = false


## Between two seasons: a long rest, and part of an injury heals.
func _off_season() -> void:
	health = minf(health + Tuning.CAREER_HEALTH_OFFSEASON_REST, CareerHealth.MAX_HEALTH)
	if not injury.is_empty():
		injury["games_out"] = int(injury["games_out"]) - Tuning.CAREER_INJURY_OFFSEASON_GAMES
		if int(injury["games_out"]) <= 0:
			injury = {}
	_reset_week_budget()


## What closes a recorded round for your body: a played match's hits, a round
## you sat out, or nothing for a healthy dev-simmed round, then the week turns.
## The note goes on the result (`body`) for the full-time card.
func _close_week(result: Dictionary, seed_index: int) -> void:
	if result.get("player_stats") is Dictionary:
		var load: Dictionary = result["body_load"] if result.get("body_load") is Dictionary else {}
		result["body"] = _apply_match_body(load, seed_index)
	elif bool(result.get("sat_out", false)):
		result["body"] = _sit_out_round()
	_new_week()


# ── League stats ─────────────────────────────────────────────────────

func _lines_key() -> String:
	return "%d|%d|%d|%d|%d" % [career_seed, league_index, season_index, games_played, league_teams.size()]


## Every player in the league this season, yours included:
## [{name, team, you, mine, line}] where `line` is {games, kicks, ...}
## (stat_total() reads it). The other clubs' lines are worked out from the
## played rounds, not saved (see the header); yours are season_stats.
func league_player_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for i in roster.size():
		var id := int(roster[i].get("id", i))
		rows.append({"name": String(roster[i]["name"]), "team": team_name, "you": id == player_id,
			"mine": true, "line": season_line(id)})
	for row in _other_club_rows():
		rows.append(row)
	return rows


func _other_club_rows() -> Array[Dictionary]:
	var key := _lines_key()
	if _lines_cache.get("key", "") == key:
		return _lines_cache["rows"]
	var rosters := {}
	var lines := {}
	for team in league_teams:
		rosters[team] = _league_roster(team)
		var blank: Array[Dictionary] = []
		for _i in rosters[team].size():
			blank.append({})
		lines[team] = blank
	for r in games_played:
		var entry := rounds[r]
		var opponent := String(entry["opponent"])
		# Your opponent: what really happened if the match was played, else
		# (a dev-simmed round) a simulated game from the same scoreline.
		var stored: Variant = entry.get("opponent_stats")
		if opponent in lines:
			if stored is Dictionary:
				for slot in (stored as Dictionary):
					if int(slot) < lines[opponent].size():
						CareerLeagueStats.add_line(lines[opponent][int(slot)], stored[slot])
			else:
				_add_simulated_side(lines, rosters, opponent,
					_game_key(r, team_name, opponent) + "|them",
					CareerSeason.parse_score(String(entry.get("away_score", ""))))
		for game: Dictionary in entry.get("others", []):
			if not game.has("home_score"):
				continue
			for side in ["home", "away"]:
				var team := String(game[side])
				if team in lines:
					_add_simulated_side(lines, rosters, team,
						_game_key(r, String(game["home"]), String(game["away"])) + "|" + side,
						CareerSeason.parse_score(String(game[side + "_score"])))
	var rows: Array[Dictionary] = []
	for team in league_teams:
		for slot in rosters[team].size():
			rows.append({"name": String(rosters[team][slot]["name"]), "team": team, "you": false,
				"mine": false, "line": lines[team][slot]})
	_lines_cache = {"key": key, "rows": rows}
	return rows


## One game's simulated box score for `team` added to its season lines. The
## strength nudge is the club's OVERALL against the league's average, so it
## depends on nothing that changes while a season is played (an upgrade
## spent on your player must not rewrite the other clubs' old games).
func _add_simulated_side(lines: Dictionary, rosters: Dictionary, team: String, seed_key: String,
		score: Vector2i) -> void:
	var simulated := CareerLeagueStats.simulate_team(seed_key, rosters[team], score.x, score.y,
		_team_ovr(team) - _league_average_ovr())
	for slot in simulated.size():
		CareerLeagueStats.add_line(lines[team][slot], simulated[slot])


func _league_average_ovr() -> float:
	var total := 0.0
	for team in league_teams:
		total += _team_ovr(team)
	return total / maxf(float(league_teams.size()), 1.0)


## Never 0 — 0 means "seeded the version-1 way" (see the header).
func _new_seed() -> int:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return rng.randi_range(1, 0x7FFFFFFF)


# ── Persistence ──────────────────────────────────────────────────────

func save() -> void:
	_sync_player_entry()
	if not persist:
		return
	var config := ConfigFile.new()
	config.set_value(SECTION, "save_version", SAVE_VERSION)
	config.set_value(SECTION, "player_name", player_name)
	config.set_value(SECTION, "difficulty", difficulty)
	config.set_value(SECTION, "position", int(position))
	config.set_value(SECTION, "number", number)
	config.set_value(SECTION, "foot", foot)
	config.set_value(SECTION, "height", player_height())
	config.set_value(SECTION, "levels", levels)
	config.set_value(SECTION, "upgrades_available", upgrades_available)
	config.set_value(SECTION, "upgrade_credit", upgrade_credit)
	config.set_value(SECTION, "model_id", model_id)
	config.set_value(SECTION, "skin_color", skin_color)
	config.set_value(SECTION, "jersey_color", jersey_color)
	config.set_value(SECTION, "shorts_color", shorts_color)
	config.set_value(SECTION, "boot_color", boot_color)
	config.set_value(SECTION, "socks_color", socks_color)
	config.set_value(SECTION, "team_name", team_name)
	config.set_value(SECTION, "career_seed", career_seed)
	config.set_value(SECTION, "league_index", league_index)
	config.set_value(SECTION, "season_index", season_index)
	config.set_value(SECTION, "league_teams", league_teams)
	config.set_value(SECTION, "season_history", season_history)
	config.set_value(SECTION, "season_stats", season_stats)
	config.set_value(SECTION, "career_stats", career_stats)
	config.set_value(SECTION, "roster", roster)
	config.set_value(SECTION, "player_id", player_id)
	config.set_value(SECTION, "rounds", rounds)
	config.set_value(SECTION, "last_result", last_result)
	config.set_value(SECTION, "retired", retired)
	config.set_value(SECTION, "finals", finals)
	config.set_value(SECTION, "health", health)
	config.set_value(SECTION, "injury", injury)
	config.set_value(SECTION, "recovery_hours_left", recovery_hours_left)
	config.set_value(SECTION, "recovery_used", recovery_used)
	config.set_value(SECTION, "played_hurt", played_hurt)
	config.save(CONFIG_PATH)


## Never raises — a missing or corrupt file just means "no Career save
## yet", same as never having created a character (has_player() stays
## false). A version-1 file (no "save_version") is converted: attribute
## floats to levels, the fixture list + games_played to rounds, ids onto
## the roster. Nothing is written back until the next save().
func _load() -> void:
	var config := ConfigFile.new()
	if config.load(CONFIG_PATH) != OK:
		return
	player_name = config.get_value(SECTION, "player_name", player_name)
	difficulty = clampi(int(config.get_value(SECTION, "difficulty", DIFFICULTY_EASY)),
		DIFFICULTY_EASY, DIFFICULTY_HARD)
	var loaded_position: int = config.get_value(SECTION, "position", int(position))
	if loaded_position >= 0 and loaded_position < TeamFormation.Role.size():
		position = loaded_position
	number = clampi(config.get_value(SECTION, "number", number), 1, 99)
	# A save with no height (made when it followed position) is pinned at the
	# height its position gave it, so changing position can't move it again.
	var loaded_height: float = float(config.get_value(SECTION, "height", -1.0))
	height = clampf(loaded_height, Tuning.CHARACTER_HEIGHT_MIN, Tuning.CHARACTER_HEIGHT_MAX) \
		if loaded_height > 0.0 else height_for_role(position)
	var loaded_foot: String = config.get_value(SECTION, "foot", foot)
	foot = loaded_foot if loaded_foot in [FOOT_LEFT, FOOT_RIGHT] else foot

	var loaded_levels: Variant = config.get_value(SECTION, "levels", {})
	for key: String in ATTRIBUTE_RANGES:
		if loaded_levels is Dictionary and (loaded_levels as Dictionary).has(key):
			set_level(key, int(loaded_levels[key]))
		elif config.has_section_key(SECTION, key):
			set_level(key, level_for(key, float(config.get_value(SECTION, key))))

	upgrades_available = maxi(int(config.get_value(SECTION, "upgrades_available", 0)), 0)
	upgrade_credit = clampf(float(config.get_value(SECTION, "upgrade_credit", 0.0)), 0.0, 0.9999)

	var loaded_model: String = config.get_value(SECTION, "model_id", model_id)
	if loaded_model == "procedural" or HumanoidRig.CHARACTER_MODELS.has(loaded_model):
		model_id = loaded_model
	skin_color = _load_hex(config, "skin_color")
	jersey_color = _load_hex(config, "jersey_color")
	shorts_color = _load_hex(config, "shorts_color")
	boot_color = _load_hex(config, "boot_color")
	socks_color = _load_hex(config, "socks_color")
	team_name = config.get_value(SECTION, "team_name", team_name)
	career_seed = int(config.get_value(SECTION, "career_seed", 0))
	league_index = clampi(int(config.get_value(SECTION, "league_index", 0)),
		0, CareerSeason.LEAGUES.size() - 1)
	season_index = maxi(int(config.get_value(SECTION, "season_index", 0)), 0)
	league_teams.assign(config.get_value(SECTION, "league_teams", []))
	season_history.assign(config.get_value(SECTION, "season_history", []))
	var loaded_season_stats: Variant = config.get_value(SECTION, "season_stats", {})
	season_stats = loaded_season_stats if loaded_season_stats is Dictionary else {}
	var loaded_career_stats: Variant = config.get_value(SECTION, "career_stats", {})
	career_stats = loaded_career_stats if loaded_career_stats is Dictionary else {}

	var loaded_roster: Array = config.get_value(SECTION, "roster", [])
	roster.assign(loaded_roster)
	for i in roster.size():
		if not roster[i].has("id"):
			roster[i]["id"] = i + 1
	if config.has_section_key(SECTION, "player_id"):
		player_id = int(config.get_value(SECTION, "player_id"))
	else:
		var slot := RosterGenerator.roster_index_for_role(roster, position)
		player_id = int(roster[slot]["id"]) if slot >= 0 else 0

	retired = bool(config.get_value(SECTION, "retired", false))
	var loaded_result: Variant = config.get_value(SECTION, "last_result", {})
	last_result = loaded_result if loaded_result is Dictionary else {}
	var loaded_finals: Variant = config.get_value(SECTION, "finals", {})
	finals = loaded_finals if loaded_finals is Dictionary else {}
	health = clampf(float(config.get_value(SECTION, "health", CareerHealth.MAX_HEALTH)),
		0.0, CareerHealth.MAX_HEALTH)
	var loaded_injury: Variant = config.get_value(SECTION, "injury", {})
	injury = loaded_injury if loaded_injury is Dictionary else {}
	recovery_hours_left = clampi(int(config.get_value(SECTION, "recovery_hours_left",
		Tuning.CAREER_RECOVERY_HOURS)), 0, Tuning.CAREER_RECOVERY_HOURS)
	var loaded_used: Variant = config.get_value(SECTION, "recovery_used", {})
	recovery_used = loaded_used if loaded_used is Dictionary else {}
	played_hurt = bool(config.get_value(SECTION, "played_hurt", false))

	if config.has_section_key(SECTION, "rounds"):
		rounds.assign(config.get_value(SECTION, "rounds"))
	else:
		_rounds_from_version_1(config)
	if league_teams.is_empty() and not rounds.is_empty():
		_rebuild_legacy_season()
	# A save that finished its rounds before finals existed gets its bracket now.
	_ensure_finals()
	_sync_player_entry()


## A save from before leagues (version 1, or version 2 before Phase 1) has
## 12 rounds against 12 different opponents and no other games, so there's
## no ladder to build. It becomes a 12-team league of the first 11
## opponents, rounds already played kept in order at the front of your
## fixture (with their results), and those rounds' other games scored.
## Those saves could only ever have played round 1 (the Dashboard locked
## after it), so nothing past that needs keeping.
func _rebuild_legacy_season() -> void:
	var played: Array[Dictionary] = []
	for round_entry in rounds:
		if not bool(round_entry.get("played", false)):
			break
		played.append(round_entry)
	var sequence: Array[String] = []
	for round_entry in played + rounds:
		var opponent := String(round_entry["opponent"])
		if not opponent in sequence and sequence.size() < CareerSeason.LEGACY_LEAGUE_SIZE - 1:
			sequence.append(opponent)
	league_teams.assign(sequence)
	rounds = CareerSeason.build_rounds(sequence, CareerSeason.LEGACY_SEASON_LENGTH)
	for i in mini(played.size(), sequence.size()):
		rounds[i]["played"] = true
		for key in ["home_score", "away_score", "home_points", "away_points"]:
			if played[i].has(key):
				rounds[i][key] = played[i][key]
		# Version 1 kept only the "G.B (P)" text.
		for side in ["home", "away"]:
			if not rounds[i].has(side + "_points"):
				rounds[i][side + "_points"] = _points_in(String(rounds[i].get(side + "_score", "")))
		_sim_other_games(i)


## The P out of a "G.B (P)" scoreline, 0 if there isn't one.
static func _points_in(scoreline: String) -> int:
	var open := scoreline.find("(")
	var close := scoreline.find(")", open)
	if open < 0 or close < 0:
		return 0
	return scoreline.substr(open + 1, close - open - 1).to_int()


## Version 1 kept only the opponent names and a played count; the only
## result it kept was the last one, which lands on the last played round.
func _rounds_from_version_1(config: ConfigFile) -> void:
	rounds.clear()
	var fixtures: Array = config.get_value(SECTION, "fixtures", [])
	var played := clampi(int(config.get_value(SECTION, "games_played", 0)), 0, fixtures.size())
	for i in fixtures.size():
		rounds.append({"opponent": String(fixtures[i]), "played": i < played})
	if played > 0 and not last_result.is_empty():
		var last := rounds[played - 1]
		last["home_score"] = last_result.get("home_score", "-")
		last["away_score"] = last_result.get("away_score", "-")


## Guards against a hand-edited or stale config naming something that
## isn't a "#rrggbb" colour at all — same check character_profile.gd uses.
func _load_hex(config: ConfigFile, key: String) -> String:
	var value: String = config.get_value(SECTION, key, "")
	if value.is_empty():
		return ""
	if value.length() != 7 or value[0] != "#":
		return ""
	for i in range(1, 7):
		if not value[i].is_valid_hex_number():
			return ""
	return value
