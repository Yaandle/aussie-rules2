extends Node

## Dev check: the Coach save and the quick score (CoachSeason, CoachQuickScore).
## Plays whole seasons by simulation, saves and loads, and asks the score model
## whether each tactic moves a result the way CoachTuning says it should.
## Never writes the player's save (CoachSeason.persist is off; the round trip
## uses a scratch file). Exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/coach_season_check.tscn

const TRIES := 4000
const TEMP := "res://userdata/coach_check_save.cfg"

var _failures := 0


func _ready() -> void:
	CoachSeason.persist = false
	_season()
	_save_round_trip()
	_tactics()
	_from_career()
	print("COACH_SEASON_CHECK %s" % ("PASS" if _failures == 0 else "FAIL (%d)" % _failures))
	get_tree().quit(1 if _failures else 0)


func _expect(ok: bool, what: String) -> void:
	print("  %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_failures += 1


func _season() -> void:
	var names := CoachSeason.club_names(7)
	var styles := {}
	for team in names:
		styles[CoachSeason.style_of(team)] = true
	_expect(names.size() == 12 and styles.size() >= 5, "12 clubs, %d play styles" % styles.size())
	var finals_seen := false
	for s in 6:
		var season := CoachSeason.start(names[s], names, 180.0, 100 + s)
		var games := 0
		while season.next_opponent() != "" and games < 30:
			finals_seen = finals_seen or season.rounds_played() >= season.rounds.size()
			season.simulate_next()
			games += 1
		var played := 0
		for row in season.ladder():
			played += int(row["played"])
		_expect(season.season_over() and played == 12 * 11,
			"season %d: %d of your games, premier %s" % [s, games, season.premier()])
		season.next_season()
		_expect(season.season_index == 1 and season.rounds_played() == 0
			and season.history.size() == 1, "season %d rolls over" % s)
	_expect(finals_seen, "at least one season took you to the finals")


func _save_round_trip() -> void:
	var names := CoachSeason.club_names(3)
	var season := CoachSeason.start(names[2], names, 120.0, 55)
	season.formation = 1
	season.pressure = 2
	season.simulate_next()
	season.simulate_next()
	var path := ProjectSettings.globalize_path(TEMP)
	_expect(season.save(path) == OK, "save writes")
	var back := CoachSeason.load_save(path)
	_expect(back != null and back.club == season.club and back.rounds_played() == 2
		and back.formation == 1 and back.pressure == 2 and back.quarter_seconds == 120.0
		and back.roster.size() == 18 and back.ladder() == season.ladder()
		and back.next_opponent() == season.next_opponent(), "save loads the same season")
	# The next round must come out the same from the loaded save.
	var a := season.simulate_next().duplicate()
	var b := back.simulate_next().duplicate()
	_expect(a == b, "the same round gives the same score (%s v %s)" % [a.home_score, a.away_score])
	DirAccess.remove_absolute(path)


## A retired Career's club, squad and league carry over, and the player who
## retired is replaced. Career's own save is left alone (persist off).
func _from_career() -> void:
	CareerProfile.persist = false
	CareerProfile.player_name = "Check Retiree"
	CareerProfile.start_career()
	CareerProfile.retired = true
	_expect(CoachSeason.can_start_from_career(), "a retired career can be coached")
	var season := CoachSeason.start_from_career(180.0, 9)
	var names := PackedStringArray()
	for entry in season.roster:
		names.append(String(entry["name"]))
	_expect(season.club == CareerProfile.team_name
		and season.opponents == CareerProfile.league_teams
		and season.roster.size() == 18 and not "Check Retiree" in names,
		"it takes the club, squad and league, without the retired player")
	var games := 0
	while season.next_opponent() != "" and games < 30:
		season.simulate_next()
		games += 1
	_expect(season.season_over(), "and plays a season out (%d games)" % games)


## Mean points for and against, and the share of games won, over many draws.
func _play(mine: CoachGamePlan, theirs: CoachGamePlan, edge := 0.0) -> Dictionary:
	var home := RosterGenerator.generate_team("Brookfield Hawks", 1, Vector2i(3, 7))
	var away := home.duplicate(true)
	for entry in home:
		for key in ["speed", "agility", "jump", "kick_power"]:
			entry[key] = float(entry[key]) * (1.0 + edge)
	var us := 0.0
	var them := 0.0
	var wins := 0.0
	for i in TRIES:
		var r := CoachQuickScore.play("check%d" % i, home, mine, away, theirs, 180.0)
		us += r.home_points
		them += r.away_points
		wins += 1.0 if r.home_points > r.away_points else (0.5 if r.home_points == r.away_points else 0.0)
	return {"for": us / TRIES, "against": them / TRIES, "wins": wins / TRIES}


func _plan(formation := 0, ball := 1, pressure := 1) -> CoachGamePlan:
	return CoachGamePlan.from_menu(formation, ball, pressure)


func _tactics() -> void:
	var even := _play(_plan(), _plan())
	print("  even sides, 3 minute quarters: %.1f v %.1f points, win share %.2f"
		% [even["for"], even["against"], even["wins"]])
	var attack := _play(_plan(1), _plan())
	_expect(attack["for"] > even["for"] and attack["against"] > even["against"],
		"attacking scores and concedes more (%.1f v %.1f)" % [attack["for"], attack["against"]])
	var defend := _play(_plan(2), _plan())
	_expect(defend["for"] < even["for"] and defend["against"] < even["against"],
		"defensive scores and concedes less (%.1f v %.1f)" % [defend["for"], defend["against"]])
	var counter := _play(_plan(2), _plan(1))
	var open := _play(_plan(0), _plan(1))
	_expect(counter["wins"] > open["wins"],
		"against an attacking side, defending wins more than staying balanced (%.2f v %.2f)"
		% [counter["wins"], open["wins"]])
	var tight := _play(_plan(0, 1, 2), _plan())
	var loose := _play(_plan(0, 1, 0), _plan())
	_expect(tight["against"] < even["against"] and loose["against"] > even["against"],
		"tight concedes less, loose more (%.1f, %.1f)" % [tight["against"], loose["against"]])
	var presets := CoachGamePlan.load_presets()
	var keep: CoachGamePlan = presets["possession"]
	keep.familiarity = 1.0
	var pressed := _play(keep, _plan(0, 1, 2))
	var unpressed := _play(keep, _plan())
	_expect(pressed["for"] > unpressed["for"], "keeping the ball beats a tight press (%.1f v %.1f)"
		% [pressed["for"], unpressed["for"]])
	var better := _play(_plan(), _plan(), 0.08)
	_expect(better["wins"] > even["wins"] + 0.08, "a better squad wins more (%.2f)" % better["wins"])
