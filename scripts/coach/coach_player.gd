class_name CoachPlayer
extends RefCounted
## What Coach mode knows about one player: the ten attribute levels, the
## training state that carries from week to week, and his habits.
##
## Deliberately not Career's roster dictionary. Career stores real values (m/s
## and so on) for five stats; training needs a level with a fraction, plus five
## attributes Career has never heard of. from_roster/real_value are the two
## crossings between them, for when Coach mode is wired up.

var id := ""
var display_name := ""
## attribute -> level, 0..CoachTuning.LEVELS
var levels: Dictionary = {}
var fatigue := 0.0
var chronic_load := CoachTuning.CHRONIC_START
## The one attribute his individual plan leans on; "" for none.
var focus := ""
## CoachGamePlan.PLAYER_KEYS -> 0..1, 0.5 being an ordinary player.
var tendencies: Dictionary = {}


func _init(player_id := "", player_name := "") -> void:
	id = player_id
	display_name = player_name
	for attribute in attributes():
		levels[attribute] = CoachTuning.DEFAULT_LEVEL
	for key in CoachGamePlan.PLAYER_KEYS:
		tendencies[key] = 0.5


static func attributes() -> Array[String]:
	var all: Array[String] = []
	all.append_array(CoachTuning.LIVE_ATTRIBUTES)
	all.append_array(CoachTuning.COACH_ONLY_ATTRIBUTES)
	return all


func level(attribute: String) -> float:
	return float(levels.get(attribute, CoachTuning.DEFAULT_LEVEL))


func set_level(attribute: String, value: float) -> void:
	levels[attribute] = clampf(value, 0.0, CoachTuning.LEVELS)


## A Career roster entry ({id, name, speed, ...}, real values) as a coach
## player. Attributes Career doesn't store start at the default level.
static func from_roster(entry: Dictionary) -> CoachPlayer:
	var player := CoachPlayer.new(String(entry.get("id", "")), String(entry.get("name", "")))
	for attribute in CoachTuning.LIVE_ATTRIBUTES:
		if entry.has(attribute):
			var span := _range_of(attribute)
			player.set_level(attribute,
				inverse_lerp(span.x, span.y, float(entry[attribute])) * CoachTuning.LEVELS)
	return player


## The match value of a live attribute at this player's level (speed in m/s,
## accuracy 0..1, the rest as scales).
func real_value(attribute: String) -> float:
	var span := _range_of(attribute)
	return lerpf(span.x, span.y, level(attribute) / CoachTuning.LEVELS)


static func _range_of(attribute: String) -> Vector2:
	match attribute:
		"speed":
			return Vector2(Tuning.CHARACTER_SPEED_MIN, Tuning.CHARACTER_SPEED_MAX)
		"agility":
			return Vector2(Tuning.CHARACTER_AGILITY_MIN, Tuning.CHARACTER_AGILITY_MAX)
		"jump":
			return Vector2(Tuning.CHARACTER_JUMP_MIN, Tuning.CHARACTER_JUMP_MAX)
		"kick_power":
			return Vector2(Tuning.CHARACTER_KICK_POWER_MIN, Tuning.CHARACTER_KICK_POWER_MAX)
		"kick_accuracy":
			return Vector2(Tuning.CHARACTER_KICK_ACCURACY_MIN, Tuning.CHARACTER_KICK_ACCURACY_MAX)
		"endurance", "marking":
			# A match reads these two as the level itself.
			return Vector2(0.0, CoachTuning.LEVELS)
	push_error("CoachPlayer: %s has no match value yet" % attribute)
	return Vector2(0.0, 1.0)


func to_dict() -> Dictionary:
	return {
		"id": id,
		"name": display_name,
		"levels": levels.duplicate(),
		"fatigue": fatigue,
		"chronic_load": chronic_load,
		"focus": focus,
		"tendencies": tendencies.duplicate(),
	}


static func from_dict(data: Dictionary) -> CoachPlayer:
	var player := CoachPlayer.new(String(data.get("id", "")), String(data.get("name", "")))
	var saved_levels: Dictionary = data.get("levels", {})
	for attribute: String in player.levels.keys():
		player.set_level(attribute, float(saved_levels.get(attribute, CoachTuning.DEFAULT_LEVEL)))
	var saved_tendencies: Dictionary = data.get("tendencies", {})
	for key: String in player.tendencies.keys():
		player.tendencies[key] = clampf(float(saved_tendencies.get(key, 0.5)), 0.0, 1.0)
	player.fatigue = clampf(float(data.get("fatigue", 0.0)), 0.0, 1.0)
	player.chronic_load = maxf(float(data.get("chronic_load", CoachTuning.CHRONIC_START)), 0.0)
	player.focus = String(data.get("focus", ""))
	return player
