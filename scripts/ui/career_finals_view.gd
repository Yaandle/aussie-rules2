class_name CareerFinalsView
extends RefCounted

## The finals bracket as a CareerTable card (2026-12-25), standing in for the
## ladder on the Dashboard once the home-and-away rounds are in. Rows come from
## CareerProfile.finals: one heading per round (the round being played in the
## marker yellow, finished rounds green, rounds still to be drawn muted), a
## row per game ("Winner def. Loser" with the points, "A v B" before it is
## played, NEXT on yours), the sides on a bye, and the premier at the foot.
## Rounds not drawn yet are listed by name so the whole road to the Grand Final
## shows from the first game.

const COLUMNS := [
	{"label": "MATCH", "width": 0.0, "align": HORIZONTAL_ALIGNMENT_LEFT},
	{"label": "SCORE", "width": 84.0, "align": HORIZONTAL_ALIGNMENT_RIGHT},
]

const DONE := CareerTheme.POSITIVE
const NOW := CareerTheme.MARKER
const LATER := Color("#8C7B6E")


## `finals` is CareerProfile.finals, `team_name` yours (its rows are tinted).
static func build(finals: Dictionary, team_name: String, width: float) -> Control:
	return CareerTable.build(COLUMNS, rows(finals, team_name), width)


## The table's rows, apart from build() so the check can read them.
static func rows(finals: Dictionary, team_name: String) -> Array:
	var out: Array = []
	var seeds: Array = finals.get("seeds", [])
	var round_list: Array = finals.get("rounds", [])
	var decided := not String(finals.get("premier", "")).is_empty()
	for i in round_list.size():
		var entry: Dictionary = round_list[i]
		var games: Array = entry["games"]
		var all_played := games.all(func(g: Dictionary) -> bool: return bool(g.get("played", false)))
		out.append({"divider": String(entry["name"]).to_upper(),
			"colour": DONE if all_played else NOW})
		for game: Dictionary in games:
			out.append(_game_row(game, team_name))
		var byes: Array = entry.get("byes", [])
		if not byes.is_empty():
			var names := ", ".join(byes.map(func(b: Variant) -> String: return String(b)))
			out.append({"you": team_name in byes, "cells": ["%s (bye)" % names, ""]})
	if not decided:
		for i in range(round_list.size(), CareerSeason.finals_round_count(seeds.size())):
			out.append({"divider": CareerSeason.finals_round_name(seeds.size(), i).to_upper(), "colour": LATER})
			out.append({"cells": ["To be drawn", ""]})
	else:
		out.append({"divider": "PREMIERS", "colour": DONE})
		var premier := String(finals["premier"])
		out.append({"you": premier == team_name, "cells": [premier, ""]})
	return out


static func _game_row(game: Dictionary, team_name: String) -> Dictionary:
	var home := String(game["home"])
	var away := String(game["away"])
	var you := team_name in [home, away]
	if not bool(game.get("played", false)):
		return {"you": you, "cells": ["%s v %s" % [home, away], "NEXT" if you else "—"]}
	var winner := String(game["winner"])
	var loser := away if winner == home else home
	var won_points := int(game["home_points"]) if winner == home else int(game["away_points"])
	var lost_points := int(game["away_points"]) if winner == home else int(game["home_points"])
	return {"you": you, "cells": ["%s def. %s" % [winner, loser], "%d–%d" % [won_points, lost_points]]}
