class_name CoachGamePlan
extends RefCounted
## How the coach wants the side to play: team sliders, per-player instructions
## and how well it has all been drilled in (docs/COACH_MODE_AUDIT.md section 4).
##
## Every value is 0..1 and every default is TODAY'S behaviour, so a neutral plan
## wired into a match changes nothing. team_knobs() and player_values() turn the
## sliders into the numbers AIBrain uses. A match gives the home side the three
## menu tactics (from_menu) and the other side its club's style (for_club);
## player_values() has no caller yet.
##
## The team sliders are also a flat vector in a fixed order (PARAM_NAMES), so a
## learned policy can read or set a plan without knowing what a slider means.
## As with every policy in this project, it would choose what players TRY, never
## whether a contest comes off.

const PATH := "res://data/coach/game_plans.json"

## Vector order. Append only: a trained policy depends on it.
const PARAM_NAMES: Array[String] = [
	"boundary_bias", "press", "shot_range", "handball_max", "kick_max",
	"direct_play", "lead_runners", "support_pull", "man_on_man",
	"formation", "run_carry", "handball_free", "keep_ball",
]
## Behaviour keys that are both a player's tendency and a coach's instruction.
const PLAYER_KEYS: Array[String] = ["shoot", "roam", "lead_priority", "press"]
## Instruction only: where he is told to stand, as a share of the field half
## length (depth, + is forward) and half width (lateral).
const MAX_POSITION_OFFSET := 0.25

var id := "balanced"
var display_name := "Balanced"
## PARAM_NAMES -> 0..1
var sliders: Dictionary = {}
## player id -> {shoot, roam, lead_priority, press, depth, lateral, tag}
var instructions: Dictionary = {}
var familiarity := CoachTuning.FAMILIARITY_START


func _init() -> void:
	sliders = default_sliders()


## The knob each slider drives, at slider 0, at today's value and at slider 1.
## Read from Tuning and Settings' own numbers so "neutral" can't drift from the
## game. A function rather than a const because the ends are compound values.
static func knob_table() -> Dictionary:
	return {
		"boundary_bias": [0.0, 0.40, 1.0],
		"press": [0.65, 1.0, 1.3],
		"shot_range": [35.0, Tuning.AI_KICK_RANGE, 55.0],
		# Never under AI_KICK_MIN: a shorter pass is a handball anyway.
		"handball_max": [Tuning.AI_KICK_MIN, Tuning.AI_HANDBALL_MAX, 26.0],
		"kick_max": [35.0, Tuning.AI_KICK_MAX, 55.0],
		"direct_play": [0.35, Tuning.AI_DISPOSAL_W_FORWARD, 0.65],
		"lead_runners": [1.0, float(Tuning.AI_LEAD_RUNNERS), 4.0],
		"support_pull": [0.20, Tuning.AI_FLOW_ZONE_PULL, 0.55],
		"man_on_man": [0.0, 1.0 if Tuning.AI_FLOW_MATCHUPS else 0.0, 1.0],
		# -1 defensive, 1 attacking.
		"formation": [-1.0, 0.0, 1.0],
		"run_carry": [0.0, 0.0, Tuning.COACH_CARRY_RUN_MAX],
		"handball_free": [6.0, Tuning.AI_FLOW_HANDBALL_FREE, 20.0],
		# The furthest back an unpressured pass may go (dot with the way to goal).
		"keep_ball": [Tuning.AI_DISPOSAL_MIN_FORWARD, Tuning.AI_DISPOSAL_MIN_FORWARD, -1.0],
	}


## The slider position that gives today's value for `param`.
static func default_slider(param: String) -> float:
	var row: Array = knob_table()[param]
	var span := float(row[2]) - float(row[0])
	if param == "man_on_man":
		return float(row[1])
	return 0.5 if span <= 0.0 else _slider_of(row, float(row[1]))


static func default_sliders() -> Dictionary:
	var values := {}
	for param in PARAM_NAMES:
		values[param] = default_slider(param)
	return values


## Sliders are piecewise linear through the default, so today's value can sit
## anywhere between the two ends and still be hit exactly.
static func _knob_of(row: Array, slider: float, middle: float) -> float:
	# Today's number itself, not a lerp that lands a rounding error away from it:
	# a match is chaotic enough for that to play out differently.
	if is_equal_approx(slider, middle):
		return float(row[1])
	if slider <= middle:
		return lerpf(float(row[0]), float(row[1]), 1.0 if middle <= 0.0 else slider / middle)
	return lerpf(float(row[1]), float(row[2]), (slider - middle) / (1.0 - middle))


static func _slider_of(row: Array, value: float) -> float:
	# The default sits at its own share of the whole range, kept off the ends so
	# both halves have room.
	return clampf(inverse_lerp(float(row[0]), float(row[2]), value), 0.05, 0.95)


func set_slider(param: String, value: float) -> void:
	if param in PARAM_NAMES:
		sliders[param] = clampf(value, 0.0, 1.0)
	else:
		push_error("CoachGamePlan: no slider %s" % param)


func slider(param: String) -> float:
	return float(sliders.get(param, default_slider(param)))


## The slider as the team actually plays it: only as far from today's game as
## the plan has been drilled.
func effective_slider(param: String) -> float:
	return lerpf(default_slider(param), slider(param), familiarity)


## The numbers for AIBrain. "open_weight" is what direct_play leaves of the
## disposal score (distance keeps its share); man_on_man is a switch and needs
## the plan to be more than half drilled before the side does it.
func team_knobs() -> Dictionary:
	var table := knob_table()
	var knobs := {}
	for param in PARAM_NAMES:
		knobs[param] = _knob_of(table[param], effective_slider(param), default_slider(param))
	knobs["lead_runners"] = roundi(knobs["lead_runners"])
	knobs["man_on_man"] = effective_slider("man_on_man") > 0.5
	knobs["open_weight"] = 1.0 - Tuning.AI_DISPOSAL_W_DIST - float(knobs["direct_play"])
	return knobs


func instruct(player_id: String, key: String, value: Variant) -> void:
	var entry: Dictionary = instructions.get(player_id, {})
	if key in PLAYER_KEYS:
		entry[key] = clampf(float(value), 0.0, 1.0)
	elif key == "depth" or key == "lateral":
		entry[key] = clampf(float(value), -MAX_POSITION_OFFSET, MAX_POSITION_OFFSET)
	elif key == "tag":
		entry[key] = String(value)   # an opponent's id
	else:
		push_error("CoachGamePlan: no instruction %s" % key)
		return
	instructions[player_id] = entry


## Sets a brain to play `knobs` (a team_knobs() result), the sliders in `only`.
## The one place a slider's name meets the AIBrain field it drives, so the dev
## harness and FullGame can't disagree. Per-player instructions are not applied
## here.
static func apply_knobs(brain: AIBrain, knobs: Dictionary,
		only: Array[String] = PARAM_NAMES) -> void:
	if "boundary_bias" in only:
		var bias: float = knobs["boundary_bias"]
		var standard: float = knob_table()["boundary_bias"][1]
		brain.lateral_bias = bias
		brain.width_pref = (bias - standard) / (standard if bias < standard else 1.0 - standard)
	if "press" in only:
		var press: float = knobs["press"]
		brain.press_intensity = press
		brain.second_press = press >= Tuning.COACH_SECOND_PRESS_AT
		# Only Tight changes the wait. A longer one for Loose all but stopped
		# its tackling (0.3 a match against 2.5): the carrier had gone.
		brain.press_delay_scale = 1.0 / maxf(press, 1.0)
	if "shot_range" in only:
		brain.shot_range = knobs["shot_range"]
	if "handball_max" in only:
		brain.handball_max = knobs["handball_max"]
	if "kick_max" in only:
		brain.kick_max = knobs["kick_max"]
	if "direct_play" in only:
		brain.disposal_w_forward = knobs["direct_play"]
		brain.disposal_w_open = knobs["open_weight"]
	if "lead_runners" in only:
		brain.lead_runners = knobs["lead_runners"]
	if "support_pull" in only:
		brain.support_pull = knobs["support_pull"]
		brain.zone_pull = knobs["support_pull"]
		brain.carrier_pull = knobs["support_pull"]
	if "man_on_man" in only:
		brain.man_on_man = knobs["man_on_man"]
	if "formation" in only:
		brain.formation_lean = knobs["formation"]
	if "run_carry" in only:
		brain.run_carry = knobs["run_carry"]
		brain.effort_eager = 1.0 + Tuning.COACH_CARRY_EFFORT \
			* float(knobs["run_carry"]) / Tuning.COACH_CARRY_RUN_MAX
	if "handball_free" in only:
		brain.handball_free = knobs["handball_free"]
	if "keep_ball" in only:
		brain.min_forward = knobs["keep_ball"]


## The sliders this plan actually moves off today's game.
func changed_params() -> Array[String]:
	var changed: Array[String] = []
	for param in PARAM_NAMES:
		if not is_equal_approx(effective_slider(param), default_slider(param)):
			changed.append(param)
	return changed


## Puts the plan on a brain, leaving everything it doesn't move as the brain had
## it, so a neutral plan is no plan at all.
func apply_to(brain: AIBrain) -> void:
	apply_knobs(brain, team_knobs(), changed_params())


## The three pregame tactics as a plan. Indexes are Settings': formation
## (BALANCED, ATTACKING, DEFENSIVE), BallMovementPreference, DefensivePressure.
static func from_menu(formation_index: int, ball_movement: int, pressure: int) -> CoachGamePlan:
	var plan := CoachGamePlan.new()
	plan.id = "menu"
	plan.display_name = "Your tactics"
	plan.familiarity = 1.0
	plan.set_slider("formation", [0.5, 1.0, 0.0][formation_index])
	plan.set_slider("boundary_bias",
		[0.05, default_slider("boundary_bias"), 0.85][ball_movement])
	plan.set_slider("press", [0.0, default_slider("press"), 1.0][pressure])
	# Tight also mans up: the second presser alone barely showed in matches.
	if pressure == 2:
		plan.set_slider("man_on_man", 1.0)
	return plan


## The style a club plays, by its mascot (the last word of its name): the
## "clubs" table in game_plans.json. "balanced" for one not listed.
static func club_style(club: String) -> String:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	var clubs: Dictionary = parsed.get("clubs", {}) if parsed is Dictionary else {}
	return String(clubs.get(club.get_slice(" ", club.get_slice_count(" ") - 1), "balanced"))


## That club's style as a plan, fully drilled.
static func for_club(club: String) -> CoachGamePlan:
	var plan: CoachGamePlan = load_presets().get(club_style(club), CoachGamePlan.new())
	plan.familiarity = 1.0
	return plan


## One player's behaviour: his habit, moved by what he is told as far as the
## plan is drilled. An instruction of 0.5 (or none) leaves the habit alone.
func player_values(player: CoachPlayer) -> Dictionary:
	var told: Dictionary = instructions.get(player.id, {})
	var values := {}
	for key in PLAYER_KEYS:
		var habit := float(player.tendencies.get(key, 0.5))
		values[key] = clampf(habit + (float(told.get(key, 0.5)) - 0.5) * familiarity, 0.0, 1.0)
	values["depth"] = float(told.get("depth", 0.0)) * familiarity
	values["lateral"] = float(told.get("lateral", 0.0)) * familiarity
	values["tag"] = String(told.get("tag", "")) if familiarity > 0.5 else ""
	return values


## Switches to `sliders_wanted` (left-out sliders go to their defaults) and
## pays for it in familiarity by how far the plan moved.
func apply_plan_change(sliders_wanted: Dictionary) -> void:
	var moved := 0.0
	for param in PARAM_NAMES:
		var next := clampf(float(sliders_wanted.get(param, default_slider(param))), 0.0, 1.0)
		moved += absf(next - slider(param))
		sliders[param] = next
	moved /= PARAM_NAMES.size()
	familiarity = clampf(familiarity - moved * CoachTuning.FAMILIARITY_CHANGE_COST, 0.0, 1.0)


func to_vector() -> PackedFloat32Array:
	var vector := PackedFloat32Array()
	for param in PARAM_NAMES:
		vector.append(slider(param))
	return vector


## A shorter vector (from a policy trained before a slider was added) leaves the
## newer sliders as they are.
func from_vector(vector: PackedFloat32Array) -> void:
	for i in mini(vector.size(), PARAM_NAMES.size()):
		set_slider(PARAM_NAMES[i], vector[i])


func to_dict() -> Dictionary:
	return {
		"id": id,
		"name": display_name,
		"sliders": sliders.duplicate(),
		"instructions": instructions.duplicate(true),
		"familiarity": familiarity,
	}


static func from_dict(data: Dictionary) -> CoachGamePlan:
	var plan := CoachGamePlan.new()
	plan.id = String(data.get("id", "balanced"))
	plan.display_name = String(data.get("name", "Balanced"))
	var saved: Dictionary = data.get("sliders", {})
	for param: String in saved:
		if param in PARAM_NAMES:
			plan.set_slider(param, float(saved[param]))
	var told: Dictionary = data.get("instructions", {})
	for player_id: String in told:
		for key: String in told[player_id]:
			plan.instruct(player_id, key, told[player_id][key])
	plan.familiarity = clampf(float(data.get("familiarity", CoachTuning.FAMILIARITY_START)), 0.0, 1.0)
	return plan


## The preset plans, keyed by id. Unknown slider names are reported through
## `errors` rather than silently ignored.
static func load_presets(errors: PackedStringArray = []) -> Dictionary:
	var presets := {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if not (parsed is Dictionary and parsed.get("plans") is Array):
		errors.append("%s: not a plan list" % PATH)
		return presets
	for entry: Dictionary in parsed["plans"]:
		for param: String in entry.get("sliders", {}):
			if not param in PARAM_NAMES:
				errors.append("%s: no slider %s" % [entry.get("id", "?"), param])
		var plan := from_dict(entry)
		presets[plan.id] = plan
	return presets
