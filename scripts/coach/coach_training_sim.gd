class_name CoachTrainingSim
extends RefCounted
## One training week, worked out on paper (docs/COACH_MODE_AUDIT.md section 3).
## Pure logic: run_week reads a player and returns what the week would do to
## him, and changes nothing until apply() is called.
##
## Deterministic, with the order of the drills making no difference, so a
## screen can show the coach exactly what a plan will gain before he commits
## to it. That is also why this returns an injury RISK and never decides that
## someone is hurt: whatever owns injuries does the rolling (roll_injury is
## here for tools and tests), so there can't be two injury systems.
##
## Two different diminishing returns: the exponential on a week's stimulus (a
## second hour on one thing is worth less than the first, whichever drills it
## came from) and the headroom left on the 0..9 ladder (a good kick improves
## slower than a poor one).
##
## context, every key optional:
##   train_fraction  0..1, how much of the week he trains (partly fit; 0 is rested)
##   match_load      load from this week's game; 0 for a bye or a spectator
##   cap             highest level training can reach: one number, or attribute -> number
##   gain_mult       attribute -> multiplier (staff)
##   risk_mult       multiplier on injury risk (a physio)
##   recovery_mult   multiplier on the week's recovery (treatment, rest facilities)


static func run_week(player: CoachPlayer, drill_ids: Array, library: CoachDrillLibrary,
		context := {}) -> Dictionary:
	var fraction := clampf(float(context.get("train_fraction", 1.0)), 0.0, 1.0)
	var stimulus := {}
	var train_load := 0.0
	var base_risk := 0.0
	var unknown: Array = []
	for id: String in drill_ids:
		if not library.has(id):
			unknown.append(id)
			continue
		var drill := library.drill(id)
		var hours := float(drill["minutes"]) / 60.0
		train_load += float(drill["minutes"]) * float(drill["intensity"])
		base_risk += hours * float(drill["injury_per_hour"])
		for attribute: String in drill["targets"]:
			stimulus[attribute] = float(stimulus.get(attribute, 0.0)) \
				+ hours * float(drill["targets"][attribute])
	train_load *= fraction

	# Tired legs: what he brought into the week, plus half of what the week
	# itself adds (the later sessions are done on the earlier ones).
	var tired := clampf(player.fatigue + train_load * CoachTuning.FATIGUE_PER_LOAD * 0.5, 0.0, 1.0)
	var over := maxf(tired - CoachTuning.FATIGUE_THRESHOLD, 0.0)
	var freshness := 1.0 - CoachTuning.FATIGUE_GAIN_PENALTY \
		* over / (1.0 - CoachTuning.FATIGUE_THRESHOLD)

	var multipliers: Dictionary = context.get("gain_mult", {})
	var deltas := {}
	for attribute: String in stimulus:
		var amount := float(stimulus[attribute]) * fraction
		if attribute == player.focus:
			amount *= CoachTuning.FOCUS_BONUS
		var level := player.level(attribute)
		var headroom := maxf((CoachTuning.LEVELS - level) / CoachTuning.LEVELS,
			CoachTuning.HEADROOM_FLOOR)
		var gain := CoachTuning.MAX_WEEKLY_GAIN \
			* (1.0 - exp(-amount / CoachTuning.STIMULUS_SCALE)) \
			* headroom * freshness * float(multipliers.get(attribute, 1.0))
		gain = clampf(gain, 0.0, maxf(_cap(context, attribute) - level, 0.0))
		if gain > 0.0:
			deltas[attribute] = gain

	var week_load := train_load + maxf(float(context.get("match_load", CoachTuning.MATCH_LOAD)), 0.0)
	var ratio := week_load / maxf(player.chronic_load, CoachTuning.CHRONIC_FLOOR)
	var risk := base_risk * fraction \
		* (1.0 + CoachTuning.FATIGUE_RISK * over) \
		* (1.0 + CoachTuning.SPIKE_RISK * maxf(ratio - CoachTuning.SPIKE_RATIO, 0.0)) \
		* float(context.get("risk_mult", 1.0))

	var recovery := CoachTuning.WEEKLY_RECOVERY \
		* (1.0 + CoachTuning.RECOVERY_PER_ENDURANCE
			* (player.level("endurance") - CoachTuning.DEFAULT_LEVEL)) \
		* float(context.get("recovery_mult", 1.0))
	return {
		"deltas": deltas,
		"load": week_load,
		"load_ratio": ratio,
		"injury_risk": clampf(risk, 0.0, CoachTuning.INJURY_RISK_MAX),
		"fatigue": clampf(player.fatigue + week_load * CoachTuning.FATIGUE_PER_LOAD - recovery,
			0.0, 1.0),
		"chronic_load": lerpf(player.chronic_load, week_load, CoachTuning.CHRONIC_ALPHA),
		"unknown": unknown,
	}


## Writes a week's result into the player.
static func apply(player: CoachPlayer, result: Dictionary) -> void:
	for attribute: String in result["deltas"]:
		player.set_level(attribute, player.level(attribute) + float(result["deltas"][attribute]))
	player.fatigue = float(result["fatigue"])
	player.chronic_load = float(result["chronic_load"])


## The same booked week for a whole squad: player id -> result. `contexts` is
## player id -> context for those who differ (injured, rested, on the bench).
static func run_squad_week(players: Array[CoachPlayer], budget: WeeklyTimeBudget,
		library: CoachDrillLibrary, contexts := {}) -> Dictionary:
	var results := {}
	for player in players:
		results[player.id] = run_week(player, budget.ids(), library, contexts.get(player.id, {}))
	return results


## The game plan's familiarity after a week: it fades a little, and sessions
## that run the plan bring it back.
static func familiarity_after(familiarity: float, drill_ids: Array,
		library: CoachDrillLibrary) -> float:
	var value := familiarity - CoachTuning.FAMILIARITY_DECAY
	for id: String in drill_ids:
		value += float(library.drill(id).get("familiarity", 0.0))
	return clampf(value, 0.0, 1.0)


## A repeatable roll against a week's risk. Seed it from the season, week and
## player so reloading can't reroll.
static func roll_injury(risk: float, seed_value: int) -> bool:
	var random := RandomNumberGenerator.new()
	random.seed = seed_value
	return random.randf() < risk


static func _cap(context: Dictionary, attribute: String) -> float:
	var cap: Variant = context.get("cap", CoachTuning.LEVELS)
	if cap is Dictionary:
		cap = cap.get(attribute, CoachTuning.LEVELS)
	return clampf(float(cap), 0.0, CoachTuning.LEVELS)
