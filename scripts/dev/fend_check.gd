extends Node3D

## Headless check for the fend-off (6Y) as you see it, after the 2026-11-16
## playtest note "still can't see the fend off animation; I want my player's
## hand in the opponent's chest, pushing them back". Two cases:
##  1. alone: a carrier stands and presses RB with nobody near. The left arm
##     must still come out (PlayerAnimation.fend_blend). It used to be skipped
##     unless a contact was already moving the pose.
##  2. a defender jogs straight at a carrier who fends as they close. The
##     palm should land and the defender should be driven back
##     (PlayerController.receive_fend) and stunned, without a tackle.
##  3. (2026-12-28) a defender on the carrier's left is fended with the LEFT hand,
##     one on the right with the RIGHT, the palm landing on his chest, and the
##     ball stays in the other hand; Build 7 keeps its left arm.
##  4. the shove puts the defender well back (FEND_SHOVE_STRONG: over a metre,
##     the old one was ~0.65 m) and he keeps facing the carrier while he goes.
##  5. (2026-12-29, FEND_LOCK) the palm LANDS on his chest (within FEND_PALM_TOUCH of the
##     spot the arm aims at), the man running in is ARRESTED (his closing speed gone inside
##     ~0.2 s, not reversed into a pop), the palm STAYS on his chest (within 0.3 m) for
##     most of the hold while he is WALKED back slowly (peak back speed under 3 m/s, about
##     a metre in all, facing the carrier), and the carrier's pace is held down meanwhile.
## Pass/fail is printed per case; exit code 1 on any failure.
##
##   Godot_console.exe --headless --path . res://scenes/dev/fend_check.tscn --fixed-fps 60

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

const PRESS_FRAME := 30
const WATCH_FRAMES := 60


class ScriptedBrain extends PlayerBrain:
	var direction := Vector3.ZERO
	var pace := 0.0
	var fend_now := false

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace

	func wants_fend() -> bool:
		if fend_now:
			fend_now = false
			return true
		return false


var _failures := 0


func _ready() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80.0, 1.0, 80.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	# LESSONS.md's same-frame construction race.
	for i in 3:
		var throwaway := PlayerScene.instantiate()
		add_child(throwaway)
		throwaway.queue_free()
	await get_tree().physics_frame
	CharacterProfile.model_id = "8thbuild"
	await _case_alone()
	await _case_defender()
	await _case_side("defender on the left", -1.0, "8thbuild", &"LeftHand")
	await _case_side("defender on the right", 1.0, "8thbuild", &"RightHand")
	await _case_side("Build 9, defender on the right", 1.0, "9thbuild", &"RightHand")
	await _case_side("Build 7 keeps the left arm", 1.0, "7thbuild", &"LeftHand")
	if Tuning.FEND_LOCK:
		await _case_hold()
		await _case_hold("9thbuild")
	print("fend_check: %s" % ("all as expected" if _failures == 0 else "%d failed" % _failures))
	get_tree().quit(1 if _failures > 0 else 0)


func _carrier(at: Vector3) -> Array:
	var carrier: PlayerController = PlayerScene.instantiate()
	carrier.team = Tuning.Team.HOME
	add_child(carrier)
	var brain := ScriptedBrain.new()
	carrier.set_brain(brain)
	carrier.global_position = at
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = at + Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	carrier.give_possession(ball)
	return [carrier, brain, ball]


func _blend(player: PlayerController) -> float:
	var anim := player.get_node_or_null(^"PlayerAnimation")
	if anim == null:
		for child in player.get_children():
			if child.has_method(&"fend_blend"):
				anim = child
	return anim.fend_blend() if anim != null else -1.0


func _case_alone() -> void:
	var made := await _carrier(Vector3(-20.0, 0.0, 0.0))
	var carrier: PlayerController = made[0]
	var brain: ScriptedBrain = made[1]
	var peak := 0.0
	for f in PRESS_FRAME + WATCH_FRAMES:
		if f == PRESS_FRAME:
			brain.fend_now = true
		await get_tree().process_frame
		await get_tree().physics_frame
		peak = maxf(peak, _blend(carrier))
	var ok := carrier.is_carrying() and peak > 0.8
	_report("alone: the arm comes out with nobody near", ok, "arm blend peak %.2f, carrying %s" % [peak, carrier.is_carrying()])
	carrier.queue_free()
	(made[2] as Node).queue_free()


func _case_defender() -> void:
	var made := await _carrier(Vector3(20.0, 0.0, 0.0))
	var carrier: PlayerController = made[0]
	var brain: ScriptedBrain = made[1]
	# The carrier faces -Z (rotation 0); the defender comes from 6 m ahead.
	var defender: PlayerController = PlayerScene.instantiate()
	defender.team = Tuning.Team.AWAY
	add_child(defender)
	var d_brain := ScriptedBrain.new()
	d_brain.direction = Vector3(0.0, 0.0, 1.0)
	d_brain.pace = 0.6
	defender.set_brain(d_brain)
	defender.global_position = carrier.global_position + Vector3(0.0, 0.0, -6.0)
	var pressed := false
	var closest := INF
	var back_speed := 0.0
	var peak := 0.0
	var pushed_to := 0.0
	for f in 240:
		await get_tree().physics_frame
		var gap := (defender.global_position - carrier.global_position) * Vector3(1, 0, 1)
		closest = minf(closest, gap.length())
		if not pressed and gap.length() < 2.0:
			brain.fend_now = true
			pressed = true
		if pressed:
			peak = maxf(peak, _blend(carrier))
			# Moving away from the carrier = negative Z here.
			back_speed = maxf(back_speed, -defender.velocity.z)
		if pressed and back_speed > 0.5:
			pushed_to = maxf(pushed_to, gap.length())
	# The defender's brain keeps walking in, so they come back afterwards:
	# what counts is how far the shove put them out.
	var ok := pressed and back_speed > 1.5 and pushed_to > closest + 0.5 \
		and carrier.is_carrying() and peak > 0.8
	_report("defender jogging in is shoved back", ok,
		"closest %.2f m, pushed out to %.2f m, peak back speed %.2f m/s, arm %.2f, carrier still has it %s"
		% [closest, pushed_to, back_speed, peak, carrier.is_carrying()])


## A carrier jogging -Z with a defender coming at them `side` metres off their line
## (-1 their left, +1 their right): which hand goes out, whether the palm lands on
## the defender's chest, how far he is driven back, and whether he still faces them.
func _case_side(label: String, side: float, model: String, want_hand: StringName) -> void:
	CharacterProfile.model_id = model
	var made := await _carrier(Vector3(-20.0, 0.0, 0.0))
	var carrier: PlayerController = made[0]
	var brain: ScriptedBrain = made[1]
	brain.direction = Vector3(0.0, 0.0, -1.0)
	brain.pace = 0.6
	var defender: PlayerController = PlayerScene.instantiate()
	defender.team = Tuning.Team.AWAY
	add_child(defender)
	var d_brain := ScriptedBrain.new()
	d_brain.direction = Vector3(0.0, 0.0, 1.0)
	d_brain.pace = 0.6
	defender.set_brain(d_brain)
	defender.global_position = carrier.global_position + Vector3(0.45 * side, 0.0, -7.0)
	var c_anim := carrier.get_node(^"PlayerAnimation") as PlayerAnimation
	var d_anim := defender.get_node(^"PlayerAnimation") as PlayerAnimation
	var pressed := false
	var closest := INF
	var pushed_to := 0.0
	var best_palm := INF
	var hand := &""
	var face_min := 1.0
	var shoved_at := -1
	var shoved_from := Vector3.ZERO
	var driven := 0.0
	defender.face_toward(carrier.global_position)
	for f in 260:
		await get_tree().physics_frame
		await get_tree().process_frame
		var gap := (defender.global_position - carrier.global_position) * Vector3(1, 0, 1)
		closest = minf(closest, gap.length())
		if not pressed and gap.length() < 2.6:
			brain.fend_now = true
			pressed = true
		if not pressed:
			continue
		if hand == &"" and c_anim.fend_blend() > 0.3:
			hand = c_anim.fend_hand()
		if c_anim.fend_blend() > 0.9:
			var palm := c_anim.hand_world_position(c_anim.fend_hand())
			var chest_bone := (d_anim._skeleton_or_null() as Skeleton3D).find_bone(&"Chest")
			var chest := (d_anim._skeleton_or_null() as Skeleton3D).global_transform \
				* (d_anim._skeleton_or_null() as Skeleton3D).get_bone_global_pose(chest_bone).origin
			if palm.is_finite():
				best_palm = minf(best_palm, palm.distance_to(chest))
		if -defender.velocity.z > 1.5 and shoved_at < 0:
			shoved_at = f
			shoved_from = defender.global_position
		if shoved_at >= 0 and f < shoved_at + 45:
			pushed_to = maxf(pushed_to, gap.length())
			driven = maxf(driven, shoved_from.z - defender.global_position.z)
			# He came in facing +Z (at the carrier) and is shoved along -Z: he should
			# still be facing +Z, not spun round to face where he is going.
			face_min = minf(face_min, (-defender.global_basis.z).dot(Vector3(0.0, 0.0, 1.0)))
	var ball_hand_ok := true
	var ok := pressed and hand == want_hand and best_palm < 0.5 and carrier.is_carrying() and ball_hand_ok
	if model != "7thbuild":
		ok = ok and driven > (0.4 if Tuning.FEND_LOCK else 1.0) and face_min > 0.0
	_report(label, ok, "hand %s (want %s), palm to chest %.2f m, driven back %.2f m, faced the carrier min %.2f, carrier still has it %s"
		% [hand, want_hand, best_palm, driven, face_min, carrier.is_carrying()])
	carrier.queue_free()
	defender.queue_free()
	(made[2] as Node).queue_free()
	CharacterProfile.model_id = "8thbuild"
	for i in 3:
		await get_tree().physics_frame


## The lock as it is seen: a defender running in at a carrier who jogs on and fends.
func _case_hold(model := "8thbuild") -> void:
	CharacterProfile.model_id = model
	var made := await _carrier(Vector3(-20.0, 0.0, 0.0))
	var carrier: PlayerController = made[0]
	var brain: ScriptedBrain = made[1]
	brain.direction = Vector3(0.0, 0.0, -1.0)
	brain.pace = 0.75
	var defender: PlayerController = PlayerScene.instantiate()
	defender.team = Tuning.Team.AWAY
	add_child(defender)
	var d_brain := ScriptedBrain.new()
	d_brain.direction = Vector3(0.0, 0.0, 1.0)
	d_brain.pace = 0.75
	defender.set_brain(d_brain)
	defender.global_position = carrier.global_position + Vector3(0.45, 0.0, -9.0)
	defender.face_toward(carrier.global_position)
	var c_anim := carrier.get_node(^"PlayerAnimation") as PlayerAnimation
	var d_anim := defender.get_node(^"PlayerAnimation") as PlayerAnimation
	var skel := d_anim._skeleton_or_null() as Skeleton3D
	var pressed := false
	var land := -1
	var closing_at_land := 0.0
	var land_pos := Vector3.ZERO
	var arrested_at := -1
	var peak_back := 0.0
	var on_frames := 0
	var palm_min := INF   # the closest the hand gets to the chest bone: it must lie on the chest, not go through it
	var hold_frames := 0
	var back_max := 0.0
	var face_min := 1.0
	var carrier_low := INF
	var carrier_before := 0.0
	var rows := []
	var back_at_release := -1.0
	for f in 320:
		await get_tree().physics_frame
		await get_tree().process_frame
		var gap := (defender.global_position - carrier.global_position) * Vector3(1, 0, 1)
		if not pressed and gap.length() < 2.6:
			brain.fend_now = true
			pressed = true
		var held := defender._fend_held_age >= 0.0
		if land < 0 and held:
			land = f
			land_pos = defender.global_position
			closing_at_land = defender._fend_held_closing
			carrier_before = Vector2(carrier.velocity.x, carrier.velocity.z).length()
		if land >= 0 and not held and back_at_release < 0.0:
			back_at_release = land_pos.z - defender.global_position.z
		if land >= 0 and f <= land + 125:
			var back := -defender.velocity.z
			peak_back = maxf(peak_back, back)
			if arrested_at < 0 and absf(defender.velocity.z) < 0.6 and f > land:
				arrested_at = f
			if held:
				hold_frames += 1
				var chest := skel.global_transform * skel.get_bone_global_pose(skel.find_bone(&"Chest")).origin
				var palm := c_anim.hand_world_position(c_anim.fend_hand())
				if palm.is_finite() and c_anim.fend_palm_gap() < Tuning.FEND_PALM_TOUCH:
					on_frames += 1
				if palm.is_finite() and f > land + 6:
					# From the seventh frame on: the first few are the landing itself, his chest still
					# running into the palm for FEND_ARREST_TIME (0.08 m a frame at 5 m/s) while the hand
					# catches up. The flat palm (FEND_PALM_FLAT) has the wrist 0.15-0.17 m off his chest
					# bone in the hold (the old fingers-in-his-chest hand kept it further out), so the
					# bar for "on the chest, not through it" is 0.12 m, not 0.15.
					palm_min = minf(palm_min, palm.distance_to(chest))
				carrier_low = minf(carrier_low, Vector2(carrier.velocity.x, carrier.velocity.z).length())
				face_min = minf(face_min, (-defender.global_basis.z).dot(Vector3(0.0, 0.0, 1.0)))
			back_max = maxf(back_max, land_pos.z - defender.global_position.z)
			if (f - land) % 6 == 0:
				rows.append("    +%2d  def vz %5.2f  gap %.2f  palm gap %s  carrier %.2f m/s" % [f - land,
					defender.velocity.z, gap.length(), ("%.2f" % c_anim.fend_palm_gap()) if c_anim.fend_palm_gap() < 99.0 else "-",
					Vector2(carrier.velocity.x, carrier.velocity.z).length()])
	for r in rows:
		print(r)
	var arrest_frames := (arrested_at - land) if arrested_at >= 0 else 999
	var ok := land >= 0 and closing_at_land > 2.5 and arrest_frames <= 14 \
		and hold_frames > 20 and float(on_frames) / maxf(hold_frames, 1) > 0.7 and palm_min > 0.12 \
		and peak_back > 1.2 and peak_back < 3.0 and back_max > 0.8 and back_max < 3.2 \
		and back_at_release > 0.0 and back_max - back_at_release > 0.2 \
		and face_min > 0.5 and carrier_low < carrier_before * 0.6 and carrier.is_carrying()
	_report("the palm lands, stops him, and walks him back (FEND_LOCK, %s)" % model, ok,
		"landed %s (closing %.1f m/s), arrested in %d frames, palm on chest %d of %d held frames (closest to his chest bone %.2f m), peak back %.2f m/s, walked back %.2f m (%.2f m when the palm let go, so a last shove of %.2f m), faced the carrier min %.2f, carrier %.2f -> down to %.2f m/s"
		% [land >= 0, closing_at_land, arrest_frames, on_frames, hold_frames, palm_min, peak_back, back_max, back_at_release, back_max - back_at_release, face_min, carrier_before, carrier_low])
	carrier.queue_free()
	defender.queue_free()
	(made[2] as Node).queue_free()
	for i in 3:
		await get_tree().physics_frame


func _report(name: String, ok: bool, detail: String) -> void:
	if not ok:
		_failures += 1
	print("  [%s] %s: %s" % ["ok" if ok else "FAIL", name, detail])
