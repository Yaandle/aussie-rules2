extends Node
## Coach mode's foundations (scripts/coach/, docs/COACH_MODE_AUDIT.md): the
## drill catalogue, the weekly time budget, the training week and the game
## plan. Nothing in the game calls any of it yet, so this is the only thing
## that runs it. It reads data/coach/ and writes nothing.
##
## It also prints a season table per training style: the numbers in
## coach_tuning.gd are feel guesses, and this is where they can be judged.
##
##   Godot_v4.6-stable_win64_console.exe --headless --path . res://scenes/dev/coach_check.tscn

const SEASON_WEEKS := 12

var _failures := 0
var _library: CoachDrillLibrary


func _ready() -> void:
	_library = CoachDrillLibrary.load_default()
	_check_catalogue()
	_check_budget()
	_check_training()
	_check_fatigue_and_risk()
	_check_round_trips()
	_check_game_plan()
	_print_seasons()
	print("coach_check: %s" % ("all as expected" if _failures == 0 else "%d FAILED" % _failures))
	get_tree().quit(0 if _failures == 0 else 1)


func _check_catalogue() -> void:
	_report("the drill catalogue loads", _library.errors.is_empty() and not _library.ids().is_empty(),
		", ".join(_library.errors))
	var trained := {}
	var too_long: Array = []
	for id: String in _library.ids():
		var drill := _library.drill(id)
		if int(drill["minutes"]) > CoachTuning.WEEKLY_MINUTES:
			too_long.append(id)
		for attribute: String in drill["targets"]:
			trained[attribute] = true
	_report("every drill fits in a week", too_long.is_empty(), str(too_long))
	var untrained: Array = []
	for attribute in CoachPlayer.attributes():
		if not trained.has(attribute):
			untrained.append(attribute)
	_report("every attribute has a drill", untrained.is_empty(), str(untrained))


func _check_budget() -> void:
	var budget := WeeklyTimeBudget.new(100)
	_report("a drill is booked at its own length",
		budget.book_drill(_library, "field_kicking") and budget.used() == 45)
	_report("another category shares the pool",
		budget.book("ice_bath", 30, WeeklyTimeBudget.RECOVERY) and budget.remaining() == 25)
	_report("what doesn't fit is refused and not booked",
		not budget.book_drill(_library, "goal_kicking") and budget.remaining() == 25)
	_report("an unknown drill or no minutes is refused",
		not budget.book_drill(_library, "no_such_drill") and not budget.book("x", 0))
	_report("only training is handed to the sim", budget.ids() == ["field_kicking"],
		str(budget.ids()))
	var saved: Dictionary = JSON.parse_string(JSON.stringify(budget.to_dict()))
	var loaded := WeeklyTimeBudget.from_dict(saved)
	_report("a budget survives JSON", loaded.remaining() == 25 and loaded.ids() == budget.ids())
	_report("cancelling frees the time",
		budget.cancel("field_kicking") and budget.remaining() == 70
		and not budget.cancel("field_kicking"))


func _check_training() -> void:
	var player := CoachPlayer.new("p1", "Test")
	var before := JSON.stringify(player.to_dict())
	var week := ["sprint_repeats", "field_kicking", "gym"]
	var result := CoachTrainingSim.run_week(player, week, _library)
	_report("the sim changes nothing by itself", JSON.stringify(player.to_dict()) == before)
	_report("the same week gives the same result",
		JSON.stringify(CoachTrainingSim.run_week(player, week, _library)) == JSON.stringify(result))
	var reversed := week.duplicate()
	reversed.reverse()
	var backwards := CoachTrainingSim.run_week(player, reversed, _library)
	_report("drill order makes no difference", _same(result["deltas"], backwards["deltas"]))
	_report("drills raise what they target",
		result["deltas"].has("speed") and result["deltas"].has("strength")
		and result["deltas"].has("kick_accuracy") and not result["deltas"].has("tackling"),
		str(result["deltas"].keys()))

	var one := _gain(player, ["goal_kicking"], "kick_accuracy")
	var two := _gain(player, ["goal_kicking", "goal_kicking"], "kick_accuracy")
	_report("a second session in a week is worth less than the first",
		two > one and two - one < one, "%.3f then +%.3f" % [one, two - one])

	var poor := CoachPlayer.new("p2")
	poor.set_level("kick_accuracy", 2.0)
	var good := CoachPlayer.new("p3")
	good.set_level("kick_accuracy", 8.0)
	_report("a poor kick improves faster than a good one",
		_gain(poor, ["goal_kicking"], "kick_accuracy") > _gain(good, ["goal_kicking"], "kick_accuracy"))

	player.focus = "kick_accuracy"
	_report("his focus attribute gains more", _gain(player, ["goal_kicking"], "kick_accuracy") > one)
	player.focus = ""

	var capped := CoachTrainingSim.run_week(player, ["goal_kicking"], _library,
		{"cap": CoachTuning.DEFAULT_LEVEL + 0.01})
	_report("training stops at the cap",
		is_equal_approx(float(capped["deltas"].get("kick_accuracy", 0.0)), 0.01))
	good.set_level("kick_accuracy", CoachTuning.LEVELS)
	_report("nothing goes past the top of the ladder",
		_gain(good, ["goal_kicking"], "kick_accuracy") == 0.0)

	var unknown := CoachTrainingSim.run_week(player, ["no_such_drill"], _library)
	_report("an unknown drill is named, not trained",
		unknown["unknown"] == ["no_such_drill"] and unknown["deltas"].is_empty())


func _check_fatigue_and_risk() -> void:
	var hard := ["match_simulation", "sprint_repeats", "tackle_bags", "jumping",
		"aerobic_running", "marking_contests"]
	var fresh := CoachPlayer.new("fresh")
	var tired := CoachPlayer.new("tired")
	tired.fatigue = 0.8
	var fresh_week := CoachTrainingSim.run_week(fresh, hard, _library)
	var tired_week := CoachTrainingSim.run_week(tired, hard, _library)
	_report("a tired player gains less",
		float(tired_week["deltas"]["speed"]) < float(fresh_week["deltas"]["speed"]))
	_report("and is likelier to be hurt",
		float(tired_week["injury_risk"]) > float(fresh_week["injury_risk"]),
		"%.3f against %.3f" % [tired_week["injury_risk"], fresh_week["injury_risk"]])

	var easy_week := CoachTrainingSim.run_week(fresh, ["goal_kicking"], _library)
	_report("a hard week risks more than an easy one",
		float(fresh_week["injury_risk"]) > float(easy_week["injury_risk"]))
	var rested := CoachPlayer.new("rested")
	rested.chronic_load = CoachTuning.CHRONIC_FLOOR
	_report("ramping up suddenly risks more",
		float(CoachTrainingSim.run_week(rested, hard, _library)["injury_risk"])
		> float(fresh_week["injury_risk"]))

	var off := CoachTrainingSim.run_week(tired, hard, _library,
		{"train_fraction": 0.0, "match_load": 0.0})
	_report("a week off trains nothing, risks nothing and recovers",
		off["deltas"].is_empty() and off["injury_risk"] == 0.0 and float(off["fatigue"]) < 0.8,
		"fatigue %.2f" % off["fatigue"])
	var fit := CoachPlayer.new("fit")
	fit.fatigue = 0.8
	fit.set_level("endurance", 9.0)
	var unfit := CoachPlayer.new("unfit")
	unfit.fatigue = 0.8
	unfit.set_level("endurance", 0.0)
	_report("a fitter player recovers faster",
		float(CoachTrainingSim.run_week(fit, hard, _library)["fatigue"])
		< float(CoachTrainingSim.run_week(unfit, hard, _library)["fatigue"]))

	var flogged := CoachPlayer.new("flogged")
	var sane := true
	for i in 30:
		var result := CoachTrainingSim.run_week(flogged, hard + hard, _library)
		CoachTrainingSim.apply(flogged, result)
		sane = sane and flogged.fatigue >= 0.0 and flogged.fatigue <= 1.0 \
			and float(result["injury_risk"]) <= CoachTuning.INJURY_RISK_MAX
		for attribute in CoachPlayer.attributes():
			sane = sane and flogged.level(attribute) <= CoachTuning.LEVELS
	_report("thirty absurd weeks stay in range", sane)
	_report("a seeded injury roll repeats",
		CoachTrainingSim.roll_injury(0.5, 1234) == CoachTrainingSim.roll_injury(0.5, 1234)
		and not CoachTrainingSim.roll_injury(0.0, 1234)
		and CoachTrainingSim.roll_injury(1.1, 1234))


func _check_round_trips() -> void:
	var player := CoachPlayer.from_roster({"id": "r1", "name": "Roster",
		"speed": Tuning.CHARACTER_SPEED_DEFAULT, "kick_accuracy": 0.8})
	_report("a roster value becomes a level and back",
		is_equal_approx(player.real_value("speed"), Tuning.CHARACTER_SPEED_DEFAULT)
		and is_equal_approx(player.real_value("kick_accuracy"), 0.8))
	player.focus = "marking"
	player.fatigue = 0.3
	player.set_level("marking", 6.25)
	player.tendencies["shoot"] = 0.9
	var loaded := CoachPlayer.from_dict(JSON.parse_string(JSON.stringify(player.to_dict())))
	_report("a player survives JSON",
		loaded.focus == "marking" and is_equal_approx(loaded.level("marking"), 6.25)
		and is_equal_approx(loaded.fatigue, 0.3)
		and is_equal_approx(float(loaded.tendencies["shoot"]), 0.9))
	var squad: Array[CoachPlayer] = [player, CoachPlayer.new("r2")]
	var budget := WeeklyTimeBudget.new()
	budget.book_drill(_library, "marking_contests")
	var results := CoachTrainingSim.run_squad_week(squad, budget, _library,
		{"r2": {"train_fraction": 0.0}})
	_report("a squad week gives each player his own result",
		results["r1"]["deltas"].has("marking") and results["r2"]["deltas"].is_empty())


func _check_game_plan() -> void:
	var errors: PackedStringArray = []
	var presets := CoachGamePlan.load_presets(errors)
	_report("the preset plans load", errors.is_empty() and presets.has("balanced"),
		", ".join(errors))

	# The one that matters: wired into a match, a neutral plan must change nothing.
	var neutral := CoachGamePlan.new()
	neutral.familiarity = 1.0
	var knobs := neutral.team_knobs()
	var today := {
		"boundary_bias": Settings.BALL_MOVEMENT_BIAS[Settings.BallMovementPreference.MUTUAL],
		"press": Settings.DEFENSIVE_PRESSURE_INTENSITY[Settings.DefensivePressure.BALANCED],
		"shot_range": Tuning.AI_KICK_RANGE,
		"handball_max": Tuning.AI_HANDBALL_MAX,
		"kick_max": Tuning.AI_KICK_MAX,
		"direct_play": Tuning.AI_DISPOSAL_W_FORWARD,
		"open_weight": Tuning.AI_DISPOSAL_W_OPEN,
		"lead_runners": Tuning.AI_LEAD_RUNNERS,
		"support_pull": Tuning.AI_FLOW_ZONE_PULL,
		"man_on_man": Tuning.AI_FLOW_MATCHUPS,
		"formation": 0.0,
		"run_carry": 0.0,
		"handball_free": Tuning.AI_FLOW_HANDBALL_FREE,
		"keep_ball": Tuning.AI_DISPOSAL_MIN_FORWARD,
	}
	var drifted: Array = []
	for key: String in today:
		if not is_equal_approx(float(knobs[key]), float(today[key])):
			drifted.append("%s %s is %s in the game" % [key, knobs[key], today[key]])
	_report("a neutral plan is today's game", drifted.is_empty(), ", ".join(drifted))

	# And on the brain itself: every field a neutral plan writes is one the brain
	# was born with. lateral_bias is the exception: born 0, set to the HOME
	# side's Ball Movement dial (today's AWAY side still plays with 0).
	var born := AIBrain.new()
	var told := AIBrain.new()
	CoachGamePlan.apply_knobs(told, knobs)
	var touched: Array = []
	for field: String in ["press_intensity", "shot_range", "handball_max", "kick_max",
			"disposal_w_forward", "disposal_w_open", "lead_runners", "support_pull", "zone_pull",
			"carrier_pull", "man_on_man", "formation_lean", "run_carry", "effort_eager",
			"handball_free", "min_forward", "second_press", "press_delay_scale", "width_pref"]:
		if not is_equal_approx(float(told.get(field)), float(born.get(field))):
			touched.append("%s %s -> %s" % [field, born.get(field), told.get(field)])
	_report("a neutral plan leaves a brain as it was made", touched.is_empty()
		and is_equal_approx(told.lateral_bias, float(today["boundary_bias"])), ", ".join(touched))

	var out_of_range: Array = []
	var table := CoachGamePlan.knob_table()
	for extreme: float in [0.0, 1.0]:
		var plan := CoachGamePlan.new()
		plan.familiarity = 1.0
		for param in CoachGamePlan.PARAM_NAMES:
			plan.set_slider(param, extreme)
		var ends := plan.team_knobs()
		for param in CoachGamePlan.PARAM_NAMES:
			var want := float(table[param][0 if extreme == 0.0 else 2])
			if not is_equal_approx(float(ends[param]), want):
				out_of_range.append("%s at %s" % [param, extreme])
	_report("each slider reaches both its ends", out_of_range.is_empty(), ", ".join(out_of_range))

	var menu := CoachGamePlan.from_menu(0, Settings.BallMovementPreference.MUTUAL,
		Settings.DefensivePressure.BALANCED)
	_report("the menu's middle cards are no plan", menu.changed_params().is_empty(),
		str(menu.changed_params()))
	var attacking := CoachGamePlan.from_menu(1, Settings.BallMovementPreference.BOUNDARY,
		Settings.DefensivePressure.TIGHT).team_knobs()
	_report("the menu cards reach the knobs", is_equal_approx(float(attacking["formation"]), 1.0)
		and is_equal_approx(float(attacking["press"]), 1.3)
		and is_equal_approx(float(attacking["boundary_bias"]), 0.85), str(attacking))

	var unstyled: Array = []
	for mascot: String in RosterGenerator.MASCOTS:
		var style := CoachGamePlan.club_style("Brookfield " + mascot)
		if not presets.has(style) or style == "balanced":
			unstyled.append("%s -> %s" % [mascot, style])
	_report("every club has a style of its own", unstyled.is_empty(), ", ".join(unstyled))

	var press: CoachGamePlan = presets["forward_press"]
	press.familiarity = 0.0
	_report("an undrilled plan plays like no plan",
		is_equal_approx(float(press.team_knobs()["press"]), 1.0) and not press.team_knobs()["man_on_man"])
	press.familiarity = 1.0
	_report("a drilled one plays as written",
		float(press.team_knobs()["press"]) > 1.0 and press.team_knobs()["man_on_man"])

	var changed := CoachGamePlan.new()
	changed.familiarity = 1.0
	changed.apply_plan_change((presets["kick_long"] as CoachGamePlan).sliders)
	_report("changing the plan costs familiarity", changed.familiarity < 1.0,
		"%.2f" % changed.familiarity)
	var drilled := CoachTrainingSim.familiarity_after(changed.familiarity, ["walkthrough"], _library)
	_report("a walkthrough wins it back", drilled > changed.familiarity)

	var player := CoachPlayer.new("home_1")
	player.tendencies["shoot"] = 0.8
	var plan := CoachGamePlan.new()
	plan.familiarity = 1.0
	_report("with no instruction a player keeps his habit",
		is_equal_approx(float(plan.player_values(player)["shoot"]), 0.8))
	plan.instruct("home_1", "shoot", 0.0)
	plan.instruct("home_1", "depth", 5.0)
	plan.instruct("home_1", "tag", "away_7")
	var values := plan.player_values(player)
	_report("an instruction moves him, within limits",
		float(values["shoot"]) < 0.8 and values["tag"] == "away_7"
		and is_equal_approx(float(values["depth"]), CoachGamePlan.MAX_POSITION_OFFSET))

	var vector := plan.to_vector()
	var copy := CoachGamePlan.new()
	copy.from_vector(vector)
	_report("the policy vector round trips",
		vector.size() == CoachGamePlan.PARAM_NAMES.size() and copy.to_vector() == vector)
	var loaded := CoachGamePlan.from_dict(JSON.parse_string(JSON.stringify(plan.to_dict())))
	_report("a plan survives JSON",
		JSON.stringify(loaded.player_values(player)) == JSON.stringify(values)
		and _same(loaded.sliders, plan.sliders))


## A season for one average player under four ways of filling the week.
func _print_seasons() -> void:
	var styles := {
		"nothing": [],
		"skills": ["field_kicking", "goal_kicking", "marking_contests", "walkthrough",
			"agility_course", "field_kicking"],
		"balanced": ["aerobic_running", "sprint_repeats", "field_kicking", "marking_contests",
			"tackle_bags", "gym"],
		"flogged": ["match_simulation", "sprint_repeats", "tackle_bags", "jumping",
			"aerobic_running", "marking_contests"],
	}
	print("\n%d weeks, a match a week, every attribute starting at %d (levels gained)" \
		% [SEASON_WEEKS, int(CoachTuning.DEFAULT_LEVEL)])
	var header := "%-9s %4s" % ["style", "min"]
	for attribute in CoachPlayer.attributes():
		header += " %5s" % attribute.left(5)
	print(header + "  fatigue  injuries/squad")
	for style: String in styles:
		var budget := WeeklyTimeBudget.new()
		for id: String in styles[style]:
			_report("%s week fits: %s" % [style, id], budget.book_drill(_library, id), "", true)
		var player := CoachPlayer.new(style)
		var expected_injuries := 0.0
		for week in SEASON_WEEKS:
			var result := CoachTrainingSim.run_week(player, budget.ids(), _library)
			expected_injuries += float(result["injury_risk"]) * 18.0
			CoachTrainingSim.apply(player, result)
		var line := "%-9s %4d" % [style, budget.used()]
		for attribute in CoachPlayer.attributes():
			line += " %5.2f" % (player.level(attribute) - CoachTuning.DEFAULT_LEVEL)
		print(line + "  %7.2f  %8.1f" % [player.fatigue, expected_injuries])
	print("")


func _gain(player: CoachPlayer, drills: Array, attribute: String) -> float:
	return float(CoachTrainingSim.run_week(player, drills, _library)["deltas"].get(attribute, 0.0))


func _same(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for key: String in a:
		if not b.has(key) or not is_equal_approx(float(a[key]), float(b[key])):
			return false
	return true


func _report(what: String, ok: bool, detail := "", quiet := false) -> void:
	if not ok:
		_failures += 1
	if not (ok and quiet):
		print("  [%s] %s%s" % ["ok" if ok else "FAIL", what,
			"" if detail.is_empty() else " (%s)" % detail])
