class_name CoachQuickScore
extends RefCounted
## The score of a Coach mode game nobody watches: from both squads and both
## game plans, so what the coach chose counts (Career's CareerSeason.sim_match
## only compares two OVERALL averages). It is not a contest in the engine: like
## Career's, it is a seeded draw, here of how many scoring shots each side gets
## and how many go through.
##
## The level (CoachTuning.SIM_SHOTS_PER_MINUTE) was measured from AI-v-AI
## matches, so simulated and watched results share a ladder. What each tactic
## does to the score is designed, not measured (CoachTuning, "Quick score").

## The squad as the model sees it: mean OVERALL of forwards, midfield (with the
## ruck) and defenders, the forwards' kicking, and endurance (0..1).
static func ratings(roster: Array[Dictionary]) -> Dictionary:
	var sums := {"attack": 0.0, "midfield": 0.0, "defence": 0.0}
	var counts := {"attack": 0, "midfield": 0, "defence": 0}
	var kicking := 0.0
	var endurance := 0.0
	for i in roster.size():
		var entry := roster[i]
		var group := line_of(i)
		sums[group] += RosterGenerator.overall(entry)
		counts[group] += 1
		if group == "attack":
			kicking += float(entry.get("kick_accuracy", Tuning.CHARACTER_KICK_ACCURACY_DEFAULT))
		endurance += float(entry.get("endurance", CoachTuning.DEFAULT_LEVEL))
	var out := {}
	for group: String in sums:
		out[group] = sums[group] / counts[group] if counts[group] > 0 else 50.0
	out["kicking"] = kicking / counts["attack"] if counts["attack"] > 0 else CoachTuning.SIM_KICK_USUAL
	out["endurance"] = endurance / maxi(roster.size(), 1) / CoachTuning.LEVELS
	return out


## Which line a roster slot plays in: "attack", "midfield" or "defence".
static func line_of(index: int) -> String:
	var slot := TeamFormation.roster_slot(index)
	match int(slot["line"]):
		TeamFormation.Line.BACK, TeamFormation.Line.HALF_BACK:
			return "defence"
		TeamFormation.Line.HALF_FORWARD, TeamFormation.Line.FORWARD:
			return "attack"
	return "midfield"


## The plan's choices as the model reads them; null is the standard game.
static func habits(plan: CoachGamePlan) -> Dictionary:
	if plan == null:
		plan = CoachGamePlan.new()
	var knobs := plan.team_knobs()
	var table := CoachGamePlan.knob_table()
	var press: float = knobs["press"]
	var bias: float = knobs["boundary_bias"]
	var usual_bias: float = table["boundary_bias"][1]
	var direct: float = knobs["direct_play"]
	return {
		"formation": float(knobs["formation"]),                       # -1 .. 1
		# -1 loose .. 1 tight
		"press": (press - 1.0) / 0.3 if press >= 1.0 else (press - 1.0) / 0.35,
		"man_up": 1.0 if knobs["man_on_man"] else 0.0,
		"keep": clampf(inverse_lerp(Tuning.AI_DISPOSAL_MIN_FORWARD, -1.0,
			float(knobs["keep_ball"])), 0.0, 1.0),
		"run": clampf(float(knobs["run_carry"]) / Tuning.COACH_CARRY_RUN_MAX, 0.0, 1.0),
		"direct": clampf((direct - Tuning.AI_DISPOSAL_W_FORWARD) / 0.15, -1.0, 1.0),
		# -1 corridor .. 1 boundary
		"wide": (bias - usual_bias) / (usual_bias if bias < usual_bias else 1.0 - usual_bias),
	}


## {shots, accuracy}: what `us` can expect against `them` in `minutes` of play.
## Each side is {ratings: ratings(), habits: habits()}.
static func expected(us: Dictionary, them: Dictionary, minutes: float) -> Dictionary:
	var a: Dictionary = us.ratings
	var b: Dictionary = them.ratings
	var x: Dictionary = us.habits
	var y: Dictionary = them.habits
	var shots := CoachTuning.SIM_SHOTS_PER_MINUTE * minutes
	shots *= exp(CoachTuning.SIM_MIDFIELD * (a.midfield - b.midfield)
		+ CoachTuning.SIM_LINE * (a.attack - b.defence))
	# Formation: ours on our scoring, theirs on what they let us score.
	shots *= 1.0 + CoachTuning.SIM_ATTACK_FOR * x.formation
	shots *= 1.0 + CoachTuning.SIM_ATTACK_AGAINST * y.formation
	shots *= 1.0 + CoachTuning.SIM_COUNTER * maxf(-x.formation, 0.0) * maxf(y.formation, 0.0)
	# Their pressure, which a side that keeps the ball plays through.
	var press: float = y.press * (1.0 - CoachTuning.SIM_KEEP_BEATS_PRESS * x.keep * maxf(y.press, 0.0))
	shots *= 1.0 - CoachTuning.SIM_TIGHT * press
	shots *= 1.0 - CoachTuning.SIM_MAN_UP * (x.man_up + y.man_up)
	shots *= 1.0 - CoachTuning.SIM_KEEP_SLOWER * (x.keep + y.keep)
	shots *= 1.0 + CoachTuning.SIM_RUN * x.run * (1.0 - maxf(y.press, 0.0))
	shots *= 1.0 + CoachTuning.SIM_DIRECT * x.direct
	shots *= 1.0 - CoachTuning.SIM_WIDE * (maxf(x.wide, 0.0) + maxf(y.wide, 0.0)) * 0.5
	# Legs: the fitter side gets more of it, and running and pressing cost the unfit.
	shots *= 1.0 + CoachTuning.SIM_ENDURANCE * (a.endurance - b.endurance)
	shots *= 1.0 - CoachTuning.SIM_TIRING * (x.run + maxf(x.press, 0.0)) * (1.0 - a.endurance)
	var accuracy: float = CoachTuning.SIM_ACCURACY \
		+ CoachTuning.SIM_ACCURACY_PER_KICK * (a.kicking - CoachTuning.SIM_KICK_USUAL) \
		+ CoachTuning.SIM_KEEP_ACCURACY * x.keep \
		- CoachTuning.SIM_DIRECT_ACCURACY * maxf(x.direct, 0.0) \
		- CoachTuning.SIM_DIRECT_ACCURACY * maxf(x.wide, 0.0)
	return {"shots": maxf(shots, 0.0), "accuracy": clampf(accuracy, 0.2, 0.75)}


## One game. The same seed and squads give the same score. Keys match
## CareerSeason.sim_match, so its ladder reads them.
static func play(seed_key: String, home_roster: Array[Dictionary], home_plan: CoachGamePlan,
		away_roster: Array[Dictionary], away_plan: CoachGamePlan, quarter_seconds: float) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(seed_key)
	var home := {"ratings": ratings(home_roster), "habits": habits(home_plan)}
	var away := {"ratings": ratings(away_roster), "habits": habits(away_plan)}
	var minutes := quarter_seconds * 4.0 / 60.0
	var h := _draw(rng, expected(home, away, minutes))
	var a := _draw(rng, expected(away, home, minutes))
	return {
		"home_score": CareerSeason.scoreline(h.x, h.y), "home_points": h.x * 6 + h.y,
		"away_score": CareerSeason.scoreline(a.x, a.y), "away_points": a.x * 6 + a.y,
	}


## (goals, behinds): a Poisson number of shots, each a goal at `accuracy`.
static func _draw(rng: RandomNumberGenerator, side: Dictionary) -> Vector2i:
	var limit := exp(-float(side.shots))
	var product := rng.randf()
	var shots := 0
	while product > limit and shots < 200:
		shots += 1
		product *= rng.randf()
	var goals := 0
	for i in shots:
		if rng.randf() < float(side.accuracy):
			goals += 1
	return Vector2i(goals, shots - goals)
