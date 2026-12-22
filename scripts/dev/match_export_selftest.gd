extends Node

## Headless check of an exported match file (MatchRecorder, format "ar-afl-match" v1).
## A scene like mark_cue_selftest, so it exits with a code. Run with:
##   godot --headless --path . res://scenes/dev/match_export_selftest.tscn -- --file=<path>
## With no --file it reads the newest match_*.json in <project>/userdata/match_exports
## (where match_export_sim.tscn writes). Make a file first with:
##   godot --headless --path . res://scenes/dev/match_export_sim.tscn --fixed-fps 60 -- --quarter=60
##
## Checks:
##  1. format, version, game; teams; field; every player has id/number/name/team/role
##  2. player ids unique; every event's player / target exists (a score's player may
##     be null: a rushed behind); event types, kinds and sources are in the format
##  3. every frame has exactly 4 + 2 * players values (null or number pairs)
##  4. t starts at 0 and strictly increases in each quarter; events in time order
##  5. ball and player positions stay within the field plus 15 m (ball z 0..60). The one
##     exception is the ball in the SCORE_PAUSE seconds after a score: FullGame leaves
##     it flying on through the posts under its own physics (set_unplayable), and it
##     was seen 18 m past the end. That window gets SCORED_BALL_MARGIN instead, and
##     the frames it covers are counted in the output.
##  6. goals and behinds counted from score events equal final_score
##  7. no body moves faster than 12 m/s between frames, except in the one interval
##     around each place the game itself moves people: a centre bounce (everyone to
##     their slots when it is logged, the ruckmen onto the spot 2 s or 4 s later), a
##     throw-in (placed when it is logged), a ball-up (placed 2 s after the whistle,
##     when the umpire starts the throw), and a free kick or kick-in (the taker is placed on the mark as he is
##     given the ball). Everything else, goal celebrations and walks back included,
##     is checked.
##
## What the speed check exempts is deliberately narrow and printed: a units mistake
## (a ground in centimetres, a missing 10 Hz) fails every interval, not a few.

const POSITION_MARGIN := 15.0
const MAX_SPEED := 12.0
## Tuning.CENTRE_BOUNCE_DELAY: a ball-up places its ruckmen this long after the stoppage is logged.
const BALL_UP_PLACE_DELAY := 2.0
## An interval counts as holding a reset when the reset falls within this of it.
const RESET_SLACK := 0.25
## Tuning.SCORE_PAUSE_DURATION and how far a scored ball may run on in it.
const SCORE_PAUSE := 3.0
const SCORED_BALL_MARGIN := 40.0
const SOURCES := ["mark", "ground", "handball", "ruck", "free_kick", "kick_in"]
const STOPPAGES := ["centre_bounce", "ball_up", "throw_in", "out_of_bounds"]

var _failures := 0


func _ready() -> void:
	var path := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--file="):
			path = arg.substr(7)
	if path == "":
		path = _newest(ProjectSettings.globalize_path("res://").path_join("userdata/match_exports"))
	if path == "":
		_fail("no export file: pass --file= or run match_export_sim.tscn first")
	else:
		_check_file(path)
	print("SELFTEST %s (%d failure%s)" % ["PASS" if _failures == 0 else "FAIL", _failures, "" if _failures == 1 else "s"])
	get_tree().quit(1 if _failures > 0 else 0)


func _fail(msg: String) -> void:
	_failures += 1
	print("  FAIL: " + msg)


func _newest(dir: String) -> String:
	var best := ""
	var best_time := 0
	for f in DirAccess.get_files_at(dir):
		if f.begins_with("match_") and f.ends_with(".json"):
			var t := FileAccess.get_modified_time(dir.path_join(f))
			if t >= best_time:
				best_time = t
				best = dir.path_join(f)
	return best


func _check_file(path: String) -> void:
	var text := FileAccess.get_file_as_string(path)
	print("file: %s (%.2f MB)" % [path, text.length() / 1048576.0])
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		_fail("not a JSON object")
		return
	var d: Dictionary = parsed

	# 1. header
	if d.get("format") != "ar-afl-match":
		_fail("format is %s" % d.get("format"))
	if d.get("version") != 1.0:
		_fail("version is %s" % d.get("version"))
	print("1. format %s v%d, game %s, recorded %s" % [d.get("format"), int(d.get("version", 0)), d.get("game"), d.get("recorded_at")])
	var field: Dictionary = d.get("field", {})
	var half_x := float(field.get("length", 0.0)) * 0.5 + POSITION_MARGIN
	var half_y := float(field.get("width", 0.0)) * 0.5 + POSITION_MARGIN
	if half_x <= POSITION_MARGIN or half_y <= POSITION_MARGIN:
		_fail("field size missing")
	var teams: Dictionary = d.get("teams", {})
	for side in ["home", "away"]:
		if not (teams.get(side) is Dictionary) or String(teams[side].get("code", "")) == "" or String(teams[side].get("name", "")) == "":
			_fail("team %s needs code and name" % side)
	if teams.get("home", {}).get("code") == teams.get("away", {}).get("code"):
		_fail("both teams have the same code")

	# 2. players and events
	var players: Array = d.get("players", [])
	var ids := {}
	var teams_seen := {"home": 0, "away": 0, "umpire": 0}
	for p: Dictionary in players:
		for key in ["id", "number", "name", "team", "role"]:
			if not p.has(key):
				_fail("player %s lacks %s" % [p.get("id"), key])
		if ids.has(p.get("id")):
			_fail("duplicate player id %s" % p.get("id"))
		ids[p.get("id")] = true
		if not teams_seen.has(p.get("team")):
			_fail("player %s has team %s" % [p.get("id"), p.get("team")])
		else:
			teams_seen[p.team] += 1
	print("2. %d players (%d home, %d away, %d umpires), ids unique: %s" % [
		players.size(), teams_seen.home, teams_seen.away, teams_seen.umpire, str(ids.size() == players.size())])
	var stride := 4 + 2 * players.size()
	var quarters: Array = d.get("quarters", [])
	if quarters.is_empty():
		_fail("no quarters")
	var counts := {"possession": 0, "disposal": 0, "tackle": 0, "score": 0, "stoppage": 0}
	var sources := {}
	var score := {"home": {"goals": 0, "behinds": 0}, "away": {"goals": 0, "behinds": 0}}
	var total_frames := 0
	var exempt_intervals := 0
	var checked_intervals := 0
	var max_speed := 0.0
	var max_where := ""
	var speed_fails := 0
	var scored_ball_frames := 0
	for q: Dictionary in quarters:
		var qn := int(q.get("number", -1))
		if int(q.get("home_attacks", 0)) != 1 and int(q.get("home_attacks", 0)) != -1:
			_fail("quarter %d home_attacks is %s" % [qn, q.get("home_attacks")])
		var frames: Array = q.get("frames", [])
		var events: Array = q.get("events", [])
		total_frames += frames.size()
		# events
		var last_et := -1.0
		var reset_times: Array[float] = []
		var score_times: Array[float] = []
		for e: Dictionary in events:
			var et := float(e.get("t", -1.0))
			if et < last_et:
				_fail("q%d events out of time order at t=%.2f" % [qn, et])
			last_et = et
			var type := String(e.get("type", ""))
			if not counts.has(type):
				_fail("q%d unknown event type %s" % [qn, type])
				continue
			counts[type] += 1
			match type:
				"possession":
					if not ids.has(e.get("player")):
						_fail("q%d possession by unknown %s" % [qn, e.get("player")])
					if not SOURCES.has(e.get("source")):
						_fail("q%d possession source %s" % [qn, e.get("source")])
					if not (e.get("contested") is bool):
						_fail("q%d possession contested is not a bool" % qn)
					sources[e.get("source")] = int(sources.get(e.get("source"), 0)) + 1
					if e.get("source") == "free_kick" or e.get("source") == "kick_in":
						reset_times.append(et)
				"disposal":
					if not ids.has(e.get("player")):
						_fail("q%d disposal by unknown %s" % [qn, e.get("player")])
					if e.get("kind") != "kick" and e.get("kind") != "handball":
						_fail("q%d disposal kind %s" % [qn, e.get("kind")])
				"tackle":
					if not ids.has(e.get("player")) or not ids.has(e.get("target")):
						_fail("q%d tackle %s -> %s names an unknown player" % [qn, e.get("player"), e.get("target")])
				"score":
					if not teams_seen.has(e.get("team")) or e.get("team") == "umpire":
						_fail("q%d score team %s" % [qn, e.get("team")])
					elif e.get("kind") != "goal" and e.get("kind") != "behind":
						_fail("q%d score kind %s" % [qn, e.get("kind")])
					else:
						score[e.team]["goals" if e.kind == "goal" else "behinds"] += 1
					if e.get("player") != null and not ids.has(e.get("player")):
						_fail("q%d score by unknown %s" % [qn, e.get("player")])
					score_times.append(et)
				"stoppage":
					if not STOPPAGES.has(e.get("kind")):
						_fail("q%d stoppage kind %s" % [qn, e.get("kind")])
					elif e.kind == "ball_up":
						reset_times.append(et + BALL_UP_PLACE_DELAY)
					elif e.kind == "centre_bounce":
						# Everyone to the kickoff slots when it is logged, then the ruckmen
						# and umpire onto the spot after the bounce delay (2 s at a quarter's
						# start, 4 s after a goal).
						reset_times.append_array([et, et + BALL_UP_PLACE_DELAY, et + BALL_UP_PLACE_DELAY + 2.0])
					elif e.kind == "throw_in":
						reset_times.append(et)
		# frames
		var prev: Array = []
		var prev_t := -1.0
		for fi in frames.size():
			var f: Array = frames[fi]
			if f.size() != stride:
				_fail("q%d frame %d has %d values, expected %d" % [qn, fi, f.size(), stride])
				break
			var t := float(f[0])
			if fi == 0 and t != 0.0:
				_fail("q%d first frame t is %s, not 0" % [qn, t])
			if fi > 0 and t <= prev_t:
				_fail("q%d frame %d: t %.2f does not increase from %.2f" % [qn, fi, t, prev_t])
			if f[1] == null or f[2] == null or f[3] == null:
				_fail("q%d frame %d: ball is null" % [qn, fi])
			else:
				var after_score := false
				for st in score_times:
					if t >= st and t <= st + SCORE_PAUSE:
						after_score = true
				var extra := SCORED_BALL_MARGIN - POSITION_MARGIN if after_score else 0.0
				if after_score:
					scored_ball_frames += 1
				if absf(float(f[1])) > half_x + extra or absf(float(f[2])) > half_y + extra or float(f[3]) < -0.5 or float(f[3]) > 60.0:
					_fail("q%d t=%.2f: ball at (%.1f, %.1f, %.1f) is off the field" % [qn, t, f[1], f[2], f[3]])
			for i in players.size():
				var x: Variant = f[4 + 2 * i]
				var y: Variant = f[5 + 2 * i]
				if (x == null) != (y == null):
					_fail("q%d t=%.2f %s: only one of x, y is null" % [qn, t, players[i].id])
				elif x != null and (absf(float(x)) > half_x or absf(float(y)) > half_y):
					_fail("q%d t=%.2f %s at (%.1f, %.1f) is off the field" % [qn, t, players[i].id, x, y])
			# speed
			if fi > 0 and t > prev_t:
				var dt := t - prev_t
				var exempt := false
				for rt in reset_times:
					if rt >= prev_t - RESET_SLACK and rt <= t + RESET_SLACK:
						exempt = true
						break
				if exempt:
					exempt_intervals += 1
				else:
					checked_intervals += 1
					for i in players.size():
						var x0: Variant = prev[4 + 2 * i]
						var x1: Variant = f[4 + 2 * i]
						if x0 == null or x1 == null:
							continue
						var v := Vector2(float(x1) - float(x0), float(f[5 + 2 * i]) - float(prev[5 + 2 * i])).length() / dt
						if v > max_speed:
							max_speed = v
							max_where = "%s q%d t=%.2f" % [players[i].id, qn, t]
						if v > MAX_SPEED:
							speed_fails += 1
							if speed_fails <= 8:
								_fail("q%d t=%.2f %s moved at %.1f m/s" % [qn, t, players[i].id, v])
			prev = f
			prev_t = t
		if not frames.is_empty() and prev_t < last_et - 0.3:
			_fail("q%d has events after its last frame (%.2f > %.2f)" % [qn, last_et, prev_t])
	if speed_fails > 8:
		_fail("... and %d more intervals over %.0f m/s" % [speed_fails - 8, MAX_SPEED])
	print("3. %d quarters, %d frames, each %d values" % [quarters.size(), total_frames, stride])
	print("4. t strictly increasing in every quarter, events in order")
	print("5. positions within the field + %.0f m (limits x %.1f, y %.1f); %d ball frames in a score pause allowed %.0f m" % [
		POSITION_MARGIN, half_x, half_y, scored_ball_frames, SCORED_BALL_MARGIN])
	print("   events: %d possessions %s, %d disposals, %d tackles, %d scores, %d stoppages" % [
		counts.possession, str(sources), counts.disposal, counts.tackle, counts.score, counts.stoppage])

	# 6. final score
	var fs: Dictionary = d.get("final_score", {})
	for side in ["home", "away"]:
		for kind in ["goals", "behinds"]:
			if int(fs.get(side, {}).get(kind, -1)) != score[side][kind]:
				_fail("final_score %s %s is %s but score events say %d" % [side, kind, fs.get(side, {}).get(kind), score[side][kind]])
	print("6. final_score home %d.%d away %d.%d; score events home %d.%d away %d.%d" % [
		int(fs.get("home", {}).get("goals", -1)), int(fs.get("home", {}).get("behinds", -1)),
		int(fs.get("away", {}).get("goals", -1)), int(fs.get("away", {}).get("behinds", -1)),
		score.home.goals, score.home.behinds, score.away.goals, score.away.behinds])
	print("7. speed: %d intervals checked, %d skipped as game resets; fastest %.2f m/s (%s); limit %.0f" % [
		checked_intervals, exempt_intervals, max_speed, max_where, MAX_SPEED])
