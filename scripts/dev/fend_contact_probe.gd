extends Node3D

## Measures what a fend-off looks like at the contact (2026-12-30, the playtest note on the
## long Day 23 video: "the open palm must land on the chest, not the fingertips or the edge of
## the hand", "fix the hand clipping between players", "the tackler should stumble and fight to
## regain balance, with natural forward arm movement"). It runs the FEND_LOCK scenario of
## fend_check (a defender runs straight at a jogging carrier who fends) and prints, over the
## frames the palm is on him:
##   - the palm: the angle between the palm's normal and the line to his chest (0 = flat on),
##     how far the palm centre is off the chest surface, and how far the fingertips are inside it;
##   - the clipping: the closest his arms get to the carrier's fending arm, the frames under
##     CLIP_GAP, and how deep his hands go into the carrier's trunk;
##   - his balance: the peak the trunk rocks back, how long until it is within 3 degrees of
##     upright, the foot steps he takes while held and how far his hands reach forward.
## Prints numbers only (the verdict is a human's); exit code 0. Run it before and after a change.
##
##   Godot_console.exe --headless --path . res://scenes/dev/fend_contact_probe.tscn --fixed-fps 60 -- 9thbuild

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")

## Closer than this between his hand/forearm and the carrier's fending arm counts as a clip (m).
const CLIP_GAP := 0.07
## The trunk as a capsule from the hips to the top of the chest (m).
const TRUNK_RADIUS := 0.17
const PALM := Vector3(0.0, 0.06, 0.0)
const FINGERTIP := Vector3(0.0, 0.16, 0.03)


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


func _ready() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80.0, 1.0, 80.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(shape)
	add_child(floor_body)
	for i in 3:
		var throwaway := PlayerScene.instantiate()
		add_child(throwaway)
		throwaway.queue_free()
	await get_tree().physics_frame
	var args := OS.get_cmdline_user_args()
	var models: Array = [args[0]] if args.size() > 0 else ["8thbuild", "9thbuild"]
	for model in models:
		for side in [1.0, -1.0]:
			await _run(String(model), side)
	get_tree().quit(0)


func _bone(skel: Skeleton3D, names: Array) -> int:
	for n in names:
		var b := skel.find_bone(n)
		if b >= 0:
			return b
	return -1


func _bone_world(skel: Skeleton3D, bone: int) -> Vector3:
	return skel.global_transform * skel.get_bone_global_pose(bone).origin


func _point(skel: Skeleton3D, bone: int, local: Vector3) -> Vector3:
	return skel.global_transform * (skel.get_bone_global_pose(bone) * local)


static func _seg_dist(p: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-8), 0.0, 1.0)
	return p.distance_to(a + ab * t)


## `lateral` is which side of the carrier the defender comes in on (+1 his right).
func _run(model: String, lateral: float) -> void:
	CharacterProfile.model_id = model
	var carrier: PlayerController = PlayerScene.instantiate()
	carrier.team = Tuning.Team.HOME
	add_child(carrier)
	var brain := ScriptedBrain.new()
	carrier.set_brain(brain)
	carrier.global_position = Vector3(-20.0, 0.0, 0.0)
	var ball: Ball = BallScene.instantiate()
	add_child(ball)
	ball.global_position = carrier.global_position + Vector3(0.0, 1.0, 0.0)
	await get_tree().physics_frame
	carrier.give_possession(ball)
	brain.direction = Vector3(0.0, 0.0, -1.0)
	brain.pace = 0.75
	var defender: PlayerController = PlayerScene.instantiate()
	defender.team = Tuning.Team.AWAY
	add_child(defender)
	var d_brain := ScriptedBrain.new()
	d_brain.direction = Vector3(0.0, 0.0, 1.0)
	d_brain.pace = 0.75
	defender.set_brain(d_brain)
	defender.global_position = carrier.global_position + Vector3(0.45 * lateral, 0.0, -9.0)
	defender.face_toward(carrier.global_position)
	var c_anim := carrier.get_node(^"PlayerAnimation") as PlayerAnimation
	var d_anim := defender.get_node(^"PlayerAnimation") as PlayerAnimation
	var cs := c_anim._skeleton_or_null() as Skeleton3D
	var ds := d_anim._skeleton_or_null() as Skeleton3D
	var d_chest := _bone(ds, [&"Chest"])
	var d_hips := _bone(ds, [&"Hips"])
	var c_hips := _bone(cs, [&"Hips"])
	var c_chest := _bone(cs, [&"Chest"])
	var d_arms := {}
	for side in ["Left", "Right"]:
		d_arms[side] = [_bone(ds, [StringName(side + "UpperArm")]), _bone(ds, [StringName(side + "LowerArm")]),
			_bone(ds, [StringName(side + "Hand")])]
	var d_feet := [_bone(ds, [&"LeftFoot"]), _bone(ds, [&"RightFoot"])]
	var pressed := false
	var land := -1
	var palm_angle := []
	var palm_off := []
	var tip_in := []
	var clip_min := INF
	var clip_frames := 0
	var trunk_depth := 0.0
	var trunk_frames := 0
	var held_frames := 0
	var pitch_peak := 0.0
	var pitch_peak_f := -1
	var settle_f := -1
	var reach_peak := 0.0
	var reach_peak_f := -1
	var steps := 0
	var in_air := [false, false]
	var foot_land_at := [Vector3.ZERO, Vector3.ZERO]
	var step_len := []
	var rows := []
	var last_held := -1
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
		if held:
			last_held = f
		if land < 0 or f > land + 140:
			continue
		var hand_name := c_anim.fend_hand()
		# The defender's trunk pitch, + back (his chest's up axis against his own body's, onto his forward).
		var body_basis := defender.global_basis.orthonormalized()
		var chest_up := (ds.global_basis * ds.get_bone_global_pose(d_chest).basis.y).normalized()
		var pitch := rad_to_deg(asin(clampf(chest_up.dot(-body_basis.z), -1.0, 1.0)))
		var back := -pitch   # chest up leaning toward his forward = forward lean; back is the other way
		if f - land <= 90 and back > pitch_peak:
			pitch_peak = back
			pitch_peak_f = f - land
		if pitch_peak > 3.0 and settle_f < 0 and f - land > pitch_peak_f and absf(pitch) < 3.0:
			settle_f = f - land
		# His hands' reach forward of his own shoulders.
		var reach := 0.0
		var up_hand := -9.0
		for side in d_arms:
			var arm: Array = d_arms[side]
			var shoulder := _bone_world(ds, arm[0])
			var hand := _point(ds, arm[2], PALM)
			reach = maxf(reach, (hand - shoulder).dot(-body_basis.z))
			up_hand = maxf(up_hand, (hand - shoulder).y)
		if f - land <= 90 and reach > reach_peak:
			reach_peak = reach
			reach_peak_f = f - land
		# Foot steps: each foot's time in the air.
		for i in 2:
			var fp := _bone_world(ds, d_feet[i])
			var up: bool = fp.y > 0.11
			if up and not in_air[i]:
				in_air[i] = true
				steps += 1
				foot_land_at[i] = fp
			elif not up and in_air[i]:
				in_air[i] = false
				step_len.append(snappedf((fp - foot_land_at[i]).length(), 0.01))
		if held and hand_name != &"" and c_anim.fend_palm_gap() < Tuning.FEND_PALM_TOUCH:
			held_frames += 1
			var hb := cs.find_bone(hand_name)
			var palm_pose := cs.get_bone_global_pose(hb)
			var n_local: Vector3 = CatchReach.palm_normal_local((c_anim._grip[hand_name] as Dictionary).centre as Vector3)
			var n_world := (cs.global_basis * palm_pose.basis * n_local).normalized()
			var palm_c := _point(cs, hb, PALM)
			var chest := _bone_world(ds, d_chest)
			# The line from the carrier to him; the palm's normal should lie along it (into him).
			var line := (defender.global_position - carrier.global_position)
			line.y = 0.0
			line = line.normalized()
			palm_angle.append(rad_to_deg(n_world.angle_to(line)))
			# How far the palm's surface is from his chest surface along that line (0 = on the surface,
			# + off it, - inside), taking the surface as CONTACT_HANDS_SURFACE from the bone.
			var surface_pt := _point(cs, hb, PALM + n_local * Tuning.FEND_PALM_THICK)
			palm_off.append((surface_pt - chest).dot(-line) - PlayerAnimation.CONTACT_HANDS_SURFACE)
			if held_frames == 25:
				var fr := -line
				var side_v := Vector3.UP.cross(fr).normalized()
				var fmt := func(v: Vector3) -> String:
					return "(depth %.3f lat %.3f up %.3f)" % [(v - chest).dot(fr), (v - chest).dot(side_v), (v - chest).y]
				var dirf := func(v: Vector3) -> String:
					return "(toward-carrier %.2f lat %.2f up %.2f)" % [v.dot(fr), v.dot(side_v), v.y]
			var tip := _point(cs, hb, FINGERTIP)
			tip_in.append(PlayerAnimation.CONTACT_HANDS_SURFACE - (tip - chest).dot(-line))
		# Clipping: his arms against the carrier's fending arm, and his hands in the carrier's trunk.
		if held and hand_name != &"":
			var c_up := cs.find_bone(StringName(String(hand_name).replace("Hand", "UpperArm")))
			var c_lo := cs.find_bone(StringName(String(hand_name).replace("Hand", "LowerArm")))
			var c_hd := cs.find_bone(hand_name)
			var carm := [_bone_world(cs, c_up), _bone_world(cs, c_lo), _point(cs, c_hd, PALM)]
			var worst := INF
			for side in d_arms:
				var arm: Array = d_arms[side]
				var pts := [_bone_world(ds, arm[1]), _point(ds, arm[2], PALM), _point(ds, arm[2], FINGERTIP),
					(_bone_world(ds, arm[1]) + _bone_world(ds, arm[2])) * 0.5]
				for p in pts:
					# Against the carrier's forearm and upper arm as two segments.
					worst = minf(worst, minf(_seg_dist(p, carm[1], carm[2]), _seg_dist(p, carm[0], carm[1])))
				var top := _bone_world(cs, c_chest) + Vector3.UP * 0.15
				var bottom := _bone_world(cs, c_hips)
				for p in [_point(ds, arm[2], PALM), _point(ds, arm[2], FINGERTIP), _bone_world(ds, arm[1])]:
					var depth := TRUNK_RADIUS - _seg_dist(p, bottom, top)
					if depth > 0.03:
						trunk_frames += 1
						trunk_depth = maxf(trunk_depth, depth)
			clip_min = minf(clip_min, worst)
			if worst < CLIP_GAP:
				clip_frames += 1
				if clip_frames == 1 or clip_frames == 20:
					# Where everything is, in the carrier->him frame about his chest (depth toward the carrier,
					# lateral, up), for the first and the 20th clipping frame.
					var chest_c := _bone_world(ds, d_chest)
					var fr2 := (carrier.global_position - defender.global_position) * Vector3(1, 0, 1)
					fr2 = fr2.normalized()
					var sd := Vector3.UP.cross(fr2).normalized()
					var fm := func(v: Vector3) -> String:
						return "(%.2f %.2f %.2f)" % [(v - chest_c).dot(fr2), (v - chest_c).dot(sd), (v - chest_c).y]
					print("  CLIP f+", f - land, " worst ", snappedf(worst, 0.001), " carrier arm shoulder/elbow/palm ", fm.call(carm[0]), fm.call(carm[1]), fm.call(carm[2]))
					for side in d_arms:
						var arm2: Array = d_arms[side]
						print("     his ", side, " shoulder/elbow/hand/tip ", fm.call(_bone_world(ds, arm2[0])), fm.call(_bone_world(ds, arm2[1])), fm.call(_point(ds, arm2[2], PALM)), fm.call(_point(ds, arm2[2], FINGERTIP)))
		if (f - land) % 6 == 0 and f - land <= 90:
			rows.append("    +%2d  pitch back %5.1f  reach %.2f  hand above shoulder %5.2f  vz %5.2f  held %s" % [f - land, back, reach, up_hand, defender.velocity.z, held])
	var mean := func(a: Array) -> float:
		if a.is_empty():
			return NAN
		var s := 0.0
		for v in a:
			s += float(v)
		return s / a.size()
	var worst_angle := 0.0
	for a in palm_angle:
		worst_angle = maxf(worst_angle, float(a))
	var deep_tip := 0.0
	for t in tip_in:
		deep_tip = maxf(deep_tip, float(t))
	print("== %s, defender on the %s ==" % [model, "right" if lateral > 0.0 else "left"])
	for r in rows:
		print(r)
	print("  held frames %d (palm on %d), last held +%d" % [last_held - land + 1, held_frames, last_held - land])
	print("  palm: angle off flat mean %.1f max %.1f deg, centre off his surface mean %.3f m, fingertips inside him max %.3f m"
		% [mean.call(palm_angle), worst_angle, mean.call(palm_off), deep_tip])
	print("  clip: closest his hand/forearm gets to the carrier's arm %.3f m, frames under %.2f m: %d; his hands in the carrier's trunk: %d samples, deepest %.3f m"
		% [clip_min, CLIP_GAP, clip_frames, trunk_frames, trunk_depth])
	print("  balance: trunk back peak %.1f deg at +%d, within 3 deg of upright at +%s, foot steps %d (%s), hands reach %.2f m forward at +%d"
		% [pitch_peak, pitch_peak_f, str(settle_f), steps, str(step_len), reach_peak, reach_peak_f])
	carrier.queue_free()
	defender.queue_free()
	ball.queue_free()
	for i in 3:
		await get_tree().physics_frame
