extends Node3D

## Dev probe: how the two ruckmen's bodies behave through the contact in the air (2026-12-30).
## ruck_contest_check says WHETHER they meet before the tap and that no arm goes through a body;
## this prints HOW, in the numbers the research on real ruck work gives (docs/REAL_AFL_CONTACT_2026.md
## section 2.1, from the 2026 Grand Final highlights):
##   - centre distance at the meeting (~0.8 m), 0.25 s after it (~0.65 m: they stay engaged, they do
##     not bounce apart) and at the landing (inside ~1.0 m);
##   - the trunk's tilt away from the other man, peak 10-15 degrees about 0.1 s after contact, gone by
##     the landing (taken from the hip bone to the chest bone, minus what it was at the contact);
##   - how far the pelvis travels away from him because of the hit (<= 0.15 m in the footage), over
##     0.4 s after the contact;
##   - airtime of the leap (0.6-0.8 s) and take-off to tap (about 0.5 s);
##   - both men's hip speed along the line at the contact and 0.1 s and 0.3 s after it: the closing
##     speed should be given away to a common (mass-weighted) speed, not reversed.
## The same seeded Full Game ball-up as ruck_contest_check, the human on the HOME ruckman pressing the
## hit-out at a few times after the toss. Prints one block per press time and a one-line summary per
## number; no pass/fail (the guards are in ruck_contest_check and run_checks).
##
##   Godot_console.exe --headless --path . res://scenes/dev/ruck_contact_probe.tscn --fixed-fps 60

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const FPS := 60.0

## Seconds after the toss leaves the umpire's hands that the human presses RB. The early ones put both
## men in the air together (the collision); the late one is the lone leap with no meeting.
const PRESS_AT := [0.0, 0.1, 0.2, 0.3]

var _game: Node
var _home: PlayerController
var _away: PlayerController
var _frame := 0
var _taps: Array[Dictionary] = []
var _summary: Array[Dictionary] = []


func _ready() -> void:
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.FULL_TEAM
	Settings.auto_switch = Settings.AutoSwitch.FULL
	Settings.quick_difficulty = Settings.Difficulty.NORMAL
	seed(20261229)
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	_home = (_game.get("_home_players") as Array)[0]
	_away = (_game.get("_away_players") as Array)[0]
	# Full-rate animation for the pair: a far AI body only runs its post-mix passes every 4th frame.
	for who: PlayerController in [_home, _away]:
		(who.get("_animation") as PlayerAnimation).lod_enabled = false
	for who: PlayerController in [_home, _away]:
		who.hit_out_resolved.connect(func(p: PlayerController, connected: bool) -> void:
			_taps.append({"who": p.team, "connected": connected, "frame": _frame}))
	_run()


func _tick() -> void:
	await get_tree().physics_frame
	_frame += 1


func _run() -> void:
	while GameState.phase != GameState.Phase.PLAY and _frame < 3000:
		await _tick()
	for i in 240:
		await _tick()
	for press_at: float in PRESS_AT:
		await _trial(press_at)
	_print_summary()
	get_tree().quit(0)


func _bone_pos(who: PlayerController, bone: StringName) -> Vector3:
	var skeleton := who.get_node_or_null(^"Rig/Skeleton3D") as Skeleton3D
	if skeleton == null:
		return Vector3.INF
	var index := skeleton.find_bone(bone)
	if index < 0:
		return Vector3.INF
	return skeleton.global_transform * skeleton.get_bone_global_pose(index).origin


## One frame of the two men: hips, chest, root height, action, flags.
func _sample(release: int) -> Dictionary:
	var s := {"t": float(_frame - release) / FPS, "met": bool(_home.get("_ruck_collided"))}
	for key: String in ["h", "a"]:
		var who := _home if key == "h" else _away
		s[key] = {"hips": _bone_pos(who, &"Hips"), "chest": _bone_pos(who, &"Chest"), "root": who.global_position, "lsh": _bone_pos(who, &"LeftUpperArm"), "rsh": _bone_pos(who, &"RightUpperArm"), "lhand": (who.get("_animation") as PlayerAnimation).hand_world_position(&"LeftHand"),
			"y": who.global_position.y, "leap": who._action == Tuning.Action.HIT_OUT,
			"vel": Vector3(who.velocity.x, 0.0, who.velocity.z)}
	return s


func _trial(press_at: float) -> void:
	_game.set("_pause_timer", 0.0)
	_game.set("_pause_callback", Callable())
	GameState.phase = GameState.Phase.PLAY
	_game.call("_drop_all_balls")
	for p: PlayerController in (_game.get("_home_players") as Array) + (_game.get("_away_players") as Array):
		if p != _home and p != _away:
			p.global_position = Vector3(40.0 * signf(p.global_position.x + 0.01), 0.0, 30.0)
	_home._stun_timer = 0.0
	_away._stun_timer = 0.0
	_game.call("_assign_human_to", _home, &"probe")
	_game.call("_begin_ruck_contest", Vector3.ZERO, _home, _away)
	_taps.clear()
	var guard := 0
	while GameState.phase != GameState.Phase.PLAY and guard < 400:
		await _tick()
		guard += 1
	var release := _frame
	var samples: Array[Dictionary] = []
	var pressed := false
	var first_tap_t := -1.0
	for i in int(2.0 * FPS):
		var t := float(_frame - release) / FPS
		if not pressed and t >= press_at:
			pressed = true
			Input.action_press(&"camera_left", 1.0)
			Input.action_press(&"hit_out", 1.0)
		elif pressed and Input.is_action_pressed(&"hit_out"):
			Input.action_release(&"hit_out")
		samples.append(_sample(release))
		for tap in _taps:
			if tap.connected and first_tap_t < 0.0:
				first_tap_t = float(tap.frame - release) / FPS
		await _tick()
	Input.action_release(&"hit_out")
	Input.action_release(&"camera_left")
	_analyse(press_at, samples, first_tap_t)
	for i in 90:
		await _tick()


## The numbers for one trial. The contact is the first frame `_ruck_collided` is set; everything after
## is measured from there, along the line from one man's chest to the other's at that frame.
func _analyse(press_at: float, samples: Array[Dictionary], tap_t: float) -> void:
	var met := -1
	for i in samples.size():
		if samples[i].met:
			met = i
			break
	var take_off := {"h": -1.0, "a": -1.0}
	var landed := {"h": -1.0, "a": -1.0}
	for key: String in ["h", "a"]:
		for s in samples:
			if take_off[key] < 0.0 and s[key].leap and s[key].y > 0.03:
				take_off[key] = s.t
			if take_off[key] >= 0.0 and landed[key] < 0.0 and s.t > take_off[key] + 0.2 and s[key].y < 0.03:
				landed[key] = s.t
	print("== press %.2f: take-off H %s A %s, tap %s, landing H %s A %s" % [press_at, _fmt(take_off.h), _fmt(take_off.a),
		_fmt(tap_t), _fmt(landed.h), _fmt(landed.a)])
	if met < 0:
		print("   the bodies never met in the air")
		_summary.append({"press": press_at, "met": false})
		return
	var m: Dictionary = samples[met]
	# The line between them at the contact, from the chests (the hips swing with the leap's clip).
	var line: Vector3 = (m.a.chest - m.h.chest)
	line.y = 0.0
	line = line.normalized()
	var row := {"press": press_at, "met": true, "met_t": m.t}
	row["gap0"] = _gap(m, "chest")
	row["root0"] = _gap(m, "root")
	for after: float in [0.25, 0.5]:
		var idx := mini(met + int(after * FPS), samples.size() - 1)
		row["gap_%d" % int(after * 100.0)] = _gap(samples[idx], "chest")
		row["root_%d" % int(after * 100.0)] = _gap(samples[idx], "root")
	var land_t := maxf(landed.h, landed.a)
	if land_t > 0.0:
		var idx := mini(int(round((land_t - samples[0].t) * FPS)), samples.size() - 1)
		row["gap_land"] = _gap(samples[idx], "chest")
		row["root_land"] = _gap(samples[idx], "root")
	row["gap_min"] = row.gap0
	for i in range(met, mini(met + int(0.6 * FPS), samples.size())):
		row["gap_min"] = minf(row["gap_min"], _gap(samples[i], "chest"))
	for key: String in ["h", "a"]:
		# Positive along `away_dir` = away from the other man.
		var away_dir := -line if key == "h" else line
		var lean0 := _lean(m[key], away_dir)
		var peak := 0.0
		var peak_t := 0.0
		var travel := 0.0
		for i in range(met, mini(met + int(0.4 * FPS), samples.size())):
			var lean := _lean(samples[i][key], away_dir) - lean0
			# The collision tilt peaks about 0.1 s in; later the tapping clip's own follow-through leans him, so the peak
			# is read in the first quarter second only.
			if lean > peak and i - met <= int(0.25 * FPS):
				peak = lean
				peak_t = float(i - met) / FPS
			# The body itself (its root), not the pelvis bone: the leap's clip swings the pelvis.
			var moved: Vector3 = samples[i][key].root - m[key].root
			travel = maxf(travel, moved.dot(away_dir))
		var end_i := mini(met + int(0.4 * FPS), samples.size() - 1)
		row[key + "_peak"] = peak
		row[key + "_peak_t"] = peak_t
		row[key + "_lean_end"] = _lean(samples[end_i][key], away_dir) - lean0
		row[key + "_travel"] = travel
		for after: float in [0.0, 0.1, 0.3]:
			var idx := mini(met + int(after * FPS), samples.size() - 1)
			row[key + "_v%d" % int(after * 10.0)] = samples[idx][key].vel.dot(away_dir)
	# The free (left) hand against the other man's near flank (shoulder joint down to the hips) over +0.05..+0.30 s: flat on his shirt is about
	# 0.15-0.25 m from that line (RUCK_MEET_PALM_DEPTH 0.10 + the air gap + the palm's thickness, the wrist below), inside him is
	# under about 0.1 m.
	for key: String in ["h", "a"]:
		var other := "a" if key == "h" else "h"
		var near := INF
		var mean := 0.0
		var count := 0
		for i in range(met + 3, mini(met + int(0.3 * FPS), samples.size())):
			var hand: Vector3 = samples[i][key].lhand
			if not hand.is_finite():
				continue
			var d := _flank_distance(hand, samples[i][other])
			near = minf(near, d)
			mean += d
			count += 1
		row[key + "_palm_near"] = near
		row[key + "_palm_mean"] = mean / maxf(count, 1)
	if OS.get_environment("RUCK_PROBE_TRACE") == "1":
		for i in range(met - 1, mini(met + 30, samples.size()), 1):
			var s: Dictionary = samples[i]
			var prev: Dictionary = samples[maxi(i - 1, 0)]
			print("   TRACE f%+d  H lean %.1f y %.2f | A lean %.1f y %.2f vel %.2f | chest gap %.2f" % [i - met,
				_lean(s.h, -line) - _lean(m.h, -line), s.h.y, _lean(s.a, line) - _lean(m.a, line), s.a.y, s.a.vel.length(), _gap(s, "chest")])
	print("   met at %.2f: chest-to-chest %.2f m -> %.2f (+0.25 s) %.2f (+0.5 s) landing %s, closest %.2f; body roots %.2f -> %.2f -> %.2f"
		% [m.t, row.gap0, row.gap_25, row.gap_50, ("%.2f" % row.gap_land) if row.has("gap_land") else "-", row.gap_min,
		row.root0, row.root_25, row.root_50])
	for key: String in ["h", "a"]:
		print("   %s: trunk tilt away from him peak %.1f deg at +%.2f s, %.1f deg by +0.4 s; body went %.2f m away; speed away %.2f -> %.2f (+0.1 s) -> %.2f (+0.3 s) m/s"
			% [key.to_upper(), row[key + "_peak"], row[key + "_peak_t"], row[key + "_lean_end"], row[key + "_travel"],
			row[key + "_v0"], row[key + "_v1"], row[key + "_v3"]])
		print("      free palm to the other man's near shoulder joint, +0.05..+0.30 s: nearest %.2f m, mean %.2f m" % [row[key + "_palm_near"], row[key + "_palm_mean"]])
	_summary.append(row)


## The trunk's tilt (degrees) from the hip bone to the chest bone, in the vertical plane through `away_dir`:
## positive leans away from the other man.
func _lean(s: Dictionary, away_dir: Vector3) -> float:
	var v: Vector3 = s.chest - s.hips
	return rad_to_deg(atan2(v.dot(away_dir), maxf(v.y, 0.01)))


func _print_summary() -> void:
	var met := 0
	var peaks: Array[float] = []
	var travels: Array[float] = []
	var gaps25: Array[float] = []
	for r in _summary:
		if not r.met:
			continue
		met += 1
		for key in ["h", "a"]:
			peaks.append(r[key + "_peak"])
			travels.append(r[key + "_travel"])
		gaps25.append(r.gap_25)
	print("SUMMARY: bodies met in %d of %d trials; trunk tilt peak %s deg (footage 10-15); body travel %s m (footage pelvis <= 0.15); chest gap at +0.25 s %s m (footage centres ~0.65)"
		% [met, _summary.size(), _range(peaks, "%.1f"), _range(travels, "%.2f"), _range(gaps25, "%.2f")])


func _range(values: Array[float], fmt: String) -> String:
	if values.is_empty():
		return "-"
	return (fmt + " to " + fmt) % [values.min(), values.max()]


func _fmt(t: float) -> String:
	return "-" if t < 0.0 else "%.2f" % t


## The flat distance between the two men by `kind`: "chest" bones or body "root"s.
func _gap(s: Dictionary, kind: String) -> float:
	var d: Vector3 = s.a[kind] - s.h[kind]
	return Vector2(d.x, d.z).length()


## How far `hand` is from the other man's near flank: the line from his shoulder joint nearer the hand down
## to his hips (moved the same way sideways), as RUCK_MEET_PALM aims it.
func _flank_distance(hand: Vector3, other: Dictionary) -> float:
	var near: Vector3 = other.rsh
	if (other.lsh as Vector3).distance_to(hand) < near.distance_to(hand):
		near = other.lsh
	var lateral: Vector3 = near - other.chest
	lateral.y = 0.0
	return hand.distance_to(Geometry3D.get_closest_point_to_segment(hand, near, other.hips + lateral))
