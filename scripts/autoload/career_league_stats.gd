class_name CareerLeagueStats
extends RefCounted

## Box scores for games nobody plays — stateless, like CareerSeason. Career
## plays one match a round; the other games in the league (and a round you
## dev-simmed) only have a scoreline, so a stats page that wanted to compare
## you with the league had nothing to compare to, and a dev-simmed round left
## VIEW STATS at zero while the ladder moved.
##
## simulate_team() turns one side's goals and behinds into 18 player lines
## ({games, kicks, handballs, marks, tackles, goals, behinds, hitouts}, the
## MatchState.PLAYER_STATS shape CareerProfile keeps), seeded off a string that
## names the game, so the same game always comes out the same:
## * the team's totals are drawn around Tuning.CAREER_SIM_* (aimed at what a
##   live Career match produces, a little higher with a stronger side);
## * the goals and behinds are the scoreline's own, handed out by role (full
##   forwards and the pockets kick goals, backs almost none) and by the
##   player's kicking accuracy, so a team's goalkickers always add up to its
##   score;
## * every other stat is dealt out one event at a time by role weight × a
##   quality factor from the player's OVERALL × a per-game form draw, so a
##   ruckman takes the hit-outs, the key positions the marks and the
##   midfield the disposals, but anyone can have a big day.
## Random in the way the league's scores already are: this is only ever used
## for games off screen, and no contest in a played match reads it
## (docs/RULES_REFERENCE.md section 3).

## Per Role (TeamFormation.Role order, 18 entries): how much of each stat the
## position collects. Disposals are one weight for kicks and handballs.
##                       FB  BPL BPR CHB HBL HBR WL  C   WR  CHF HFL HFR FF  FPL FPR RK  RR  R
const W_DISPOSALS := [0.7, 0.9, 0.9, 1.0, 1.3, 1.3, 1.6, 1.8, 1.6, 1.0, 1.2, 1.2, 0.7, 0.9, 0.9, 0.8, 1.7, 1.7]
const W_MARKS := [1.8, 1.0, 1.0, 1.7, 1.1, 1.1, 0.8, 0.8, 0.8, 1.7, 1.1, 1.1, 1.8, 1.0, 1.0, 1.3, 0.7, 0.7]
const W_TACKLES := [0.6, 1.1, 1.1, 0.8, 1.0, 1.0, 1.1, 1.6, 1.1, 0.8, 1.1, 1.1, 0.6, 1.4, 1.4, 0.9, 1.6, 1.6]
const W_GOALS := [0.03, 0.06, 0.06, 0.1, 0.12, 0.12, 0.35, 0.3, 0.35, 2.0, 1.2, 1.2, 3.0, 2.0, 2.0, 0.6, 0.8, 0.9]
const W_BEHINDS := [0.1, 0.15, 0.15, 0.2, 0.25, 0.25, 0.5, 0.4, 0.5, 1.5, 1.0, 1.0, 2.0, 1.6, 1.6, 0.6, 0.8, 0.9]
const W_HITOUTS := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.02, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.1, 0.0]

## How far a player's form on the day can swing their share (a draw between
## these multiplies their weight, once per game).
const FORM_LOW := 0.55
const FORM_HIGH := 1.6


## 18 stat lines (index i is roster slot i) for one side of one game.
## `ovr_advantage` is the side's average OVERALL minus the other's.
static func simulate_team(seed_key: String, roster: Array[Dictionary], goals: int, behinds: int,
		ovr_advantage := 0.0) -> Array[Dictionary]:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(seed_key)
	var count := roster.size()
	var lines: Array[Dictionary] = []
	var quality: Array[float] = []
	var form: Array[float] = []
	for i in count:
		var line := {"games": 1}
		for stat: String in MatchState.PLAYER_STATS:
			line[stat] = 0
		lines.append(line)
		quality.append(0.7 + 0.6 * RosterGenerator.overall(roster[i]) / 100.0)
		form.append(rng.randf_range(FORM_LOW, FORM_HIGH))

	# Goals and behinds first: they're the scoreline, so they're exact.
	var goal_weights := _weights(W_GOALS, roster, quality, form, true)
	var behind_weights := _weights(W_BEHINDS, roster, quality, form, false)
	for _g in goals:
		lines[_pick(rng, goal_weights)]["goals"] += 1
	for _b in behinds:
		lines[_pick(rng, behind_weights)]["behinds"] += 1

	# Disposals: every shot at goal was a kick, so those come off the team's
	# kick total first.
	var kicks_total := _draw(rng, Tuning.CAREER_SIM_KICKS + Tuning.CAREER_SIM_KICKS_PER_OVR * ovr_advantage,
		Tuning.CAREER_SIM_KICKS_SD, goals + behinds + 8)
	var handballs_total := _draw(rng, Tuning.CAREER_SIM_HANDBALLS, Tuning.CAREER_SIM_HANDBALLS_SD, 0)
	for line in lines:
		line["kicks"] += int(line["goals"]) + int(line["behinds"])
	var disposal_weights := _weights(W_DISPOSALS, roster, quality, form, false)
	for _k in maxi(kicks_total - goals - behinds, 0):
		lines[_pick(rng, disposal_weights)]["kicks"] += 1
	for _h in handballs_total:
		lines[_pick(rng, disposal_weights)]["handballs"] += 1

	var mark_weights := _weights(W_MARKS, roster, quality, form, false)
	for _m in _draw(rng, Tuning.CAREER_SIM_MARKS, Tuning.CAREER_SIM_MARKS_SD, 4):
		lines[_pick(rng, mark_weights)]["marks"] += 1
	var tackle_weights := _weights(W_TACKLES, roster, quality, form, false)
	for _t in _draw(rng, Tuning.CAREER_SIM_TACKLES, Tuning.CAREER_SIM_TACKLES_SD, 2):
		lines[_pick(rng, tackle_weights)]["tackles"] += 1
	var hitout_weights := _weights(W_HITOUTS, roster, quality, form, false)
	for _o in _draw(rng, Tuning.CAREER_SIM_HITOUTS, Tuning.CAREER_SIM_HITOUTS_SD, 1):
		lines[_pick(rng, hitout_weights)]["hitouts"] += 1
	return lines


## `into` plus one game of `match_line` — the shape CareerProfile's
## season_stats lines have.
static func add_line(into: Dictionary, match_line: Dictionary) -> void:
	into["games"] = int(into.get("games", 0)) + 1
	for stat: String in MatchState.PLAYER_STATS:
		into[stat] = int(into.get(stat, 0)) + int(match_line.get(stat, 0))


## A sampled whole-number total around `mean`, never under `floor_value`.
static func _draw(rng: RandomNumberGenerator, mean: float, sd: float, floor_value: int) -> int:
	return maxi(roundi(rng.randfn(mean, sd)), floor_value)


## Role weight × quality × form for every player. `accuracy` also scales by
## the player's kicking accuracy, so the better kick is likelier to be the
## one who scores the goal.
static func _weights(by_role: Array, roster: Array[Dictionary], quality: Array[float],
		form: Array[float], accuracy: bool) -> Array[float]:
	var weights: Array[float] = []
	for i in roster.size():
		var role := clampi(int(roster[i].get("role", 0)), 0, by_role.size() - 1)
		var w := float(by_role[role]) * quality[i] * form[i]
		if accuracy:
			w *= 0.6 + 0.8 * float(roster[i].get("kick_accuracy", Tuning.CHARACTER_KICK_ACCURACY_DEFAULT))
		weights.append(w)
	return weights


## One index drawn in proportion to `weights` (0 if they're all zero).
static func _pick(rng: RandomNumberGenerator, weights: Array[float]) -> int:
	var total := 0.0
	for w in weights:
		total += w
	if total <= 0.0:
		return 0
	var roll := rng.randf() * total
	for i in weights.size():
		roll -= weights[i]
		if roll <= 0.0:
			return i
	return weights.size() - 1
