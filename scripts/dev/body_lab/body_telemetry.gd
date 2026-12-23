class_name BodyTelemetry
extends RefCounted

## What one player's body is doing, tick by tick (docs/MOTOR_CONTROL_AUDIT.md,
## Phase 0). An observer: it reads a PlayerController, its skeleton and its
## ragdoll and writes numbers; nothing in gameplay reads it, and it changes
## nothing it reads. ScenarioRunner calls observe() once per physics frame,
## at the start of the frame (before any body has moved), the same moment the
## old sweeps sampled.
##
## Each tick it records, per channel in CHANNELS:
##   com           mass-weighted centre of mass (PhysicsRagdoll.BODIES' masses;
##                 the bodies' own positions while a ragdoll simulates, the
##                 skeleton's segments otherwise, as LESSONS.md says to read it)
##   xcom          the extrapolated centre of mass: com + velocity / w0, with
##                 w0 = sqrt(g / com height), the point the body would have to
##                 step to or lean back from to stop (Hof's capture point)
##   margin        signed distance (m) from xcom to the support polygon, +ve
##                 inside, -ve outside (that is: the body can't stop without a
##                 step); NaN with no foot down
##   support       how many feet are planted; the polygon is their footprints'
##                 hull (kept per tick when keep_hulls is set)
##   lean          trunk lean from vertical (deg), hips to chest
##   hips          hips height above the turf (m)
##   slip          a planted foot's speed over the turf (m/s); NaN if none
##   phase         PlayerRagdoll.Phase, or -1 for a player with no ragdoll
##   strength      the ragdoll's motor strength while it simulates, else NaN
##   spin, speed   fastest body spin (rad/s) / speed (m/s) while it simulates
## Foot footprints are approximate: a posed foot is heel, ball and toe along
## the bone with a fixed half width (FOOT_HALF_WIDTH), a ragdoll's is its
## capsule's two ends, and a foot counts as down within PLANT_HEIGHT of the
## turf (anim_audit's sole test, a little looser). It's an observation, so the
## numbers are for comparing runs, not for the physics to act on.
##
## `stats` is the old tackle_sweep's per-body "rows" (start spin, peaks, worst
## hip, joint overshoot, landing), kept the same way so its SUMMARY can be
## reproduced from here.

const PLANT_HEIGHT := 0.03
const FOOT_HALF_WIDTH := 0.045
const MIN_PENDULUM := 0.3
## Seconds of a fall counted as "the hand-off" for the start-spin figure: the
## old sweep's 6 frames at 60 Hz, kept as time so another tick rate compares.
const START_WINDOW := 0.1

const CHANNELS: Array[String] = ["x", "z", "speed_c", "com_x", "com_y", "com_z", "com_vx", "com_vz",
	"xcom_x", "xcom_z", "margin", "support", "lean", "hips", "slip", "phase", "strength", "spin", "speed"]

const SEGMENTS: Array[StringName] = [&"Hips", &"Spine", &"Chest", &"head",
	&"LeftUpperArm", &"LeftLowerArm", &"RightUpperArm", &"RightLowerArm",
	&"LeftUpperLeg", &"LeftLowerLeg", &"LeftFoot", &"RightUpperLeg", &"RightLowerLeg", &"RightFoot"]

var player: PlayerController
var keep_hulls := false
## Segment centres per tick (SEGMENTS order), for the lab's scrub and limb velocities.
var keep_centres := false
## The skeleton's bone poses and the player's own transform per tick, so the lab
## can put the real skin back where it was. 780 floats a tick for a rig of 65 bones.
var keep_poses := false

var dt := 1.0 / 60.0
var start_frames := 6
var ticks := 0
var channels := {}
var hulls: Array[PackedVector2Array] = []
var centres: Array[PackedVector3Array] = []
var poses: Array[PackedFloat32Array] = []
var roots: Array[Transform3D] = []
## {"tick", "kind", ...}: a contact, a landing, a get-up.
var events: Array[Dictionary] = []
## The sweep's rows: "frames", "start", "speed", "spin", "hip_back",
## "joint_over", "joint", "landing".
var stats := {}
## The latest sample, as the overlays read it: {"com", "xcom", "margin", "hull",
## "feet", "centres", ...}.
var last := {}

var _skeleton: Skeleton3D
var _bone_index := {}
var _profile: BodyProfile = null
var _prev_com := Vector3.INF
var _prev_foot := {}
var _was_simulating := false


func _init(for_player: PlayerController, hulls_kept := false, centres_kept := false,
		poses_kept := false) -> void:
	player = for_player
	keep_hulls = hulls_kept
	keep_centres = centres_kept
	keep_poses = poses_kept
	dt = 1.0 / float(Engine.physics_ticks_per_second)
	start_frames = maxi(1, roundi(START_WINDOW / dt))
	for name in CHANNELS:
		# Plain arrays: a packed array pulled out of a Dictionary is a copy,
		# so appending to it would keep nothing.
		channels[name] = []


## Every bone's local pose, 12 floats each (three basis columns, the origin).
func capture_pose() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if _skeleton == null:
		return out
	var count := _skeleton.get_bone_count()
	out.resize(count * 12)
	for i in count:
		var pose := _skeleton.get_bone_pose(i)
		var k := i * 12
		for c in 3:
			var column := pose.basis[c]
			out[k + c * 3] = column.x
			out[k + c * 3 + 1] = column.y
			out[k + c * 3 + 2] = column.z
		out[k + 9] = pose.origin.x
		out[k + 10] = pose.origin.y
		out[k + 11] = pose.origin.z
	return out


## Puts the skin back as `pose` (capture_pose's) and the player where `root` was.
## The bodies' own physics is not touched, so this is for a paused tree: the
## lab restores the live pose before it lets a tick through.
func apply_pose(pose: PackedFloat32Array, root: Transform3D) -> void:
	if _skeleton == null or pose.size() != _skeleton.get_bone_count() * 12:
		return
	player.global_transform = root
	for i in _skeleton.get_bone_count():
		var k := i * 12
		var basis := Basis(Vector3(pose[k], pose[k + 1], pose[k + 2]),
			Vector3(pose[k + 3], pose[k + 4], pose[k + 5]), Vector3(pose[k + 6], pose[k + 7], pose[k + 8]))
		_skeleton.set_bone_pose(i, Transform3D(basis, Vector3(pose[k + 9], pose[k + 10], pose[k + 11])))


## The body was put somewhere (the runner's hit places both players at the
## contact point): the next reading has nothing to take a velocity from.
func discontinuity() -> void:
	_prev_com = Vector3.INF
	_prev_foot.clear()


func note(kind: String, extra := {}) -> void:
	var event := {"tick": ticks, "kind": kind}
	event.merge(extra)
	events.append(event)


## One physics frame's reading. Call at the start of the frame.
func observe() -> void:
	if _skeleton == null:
		var rig := player.get_node_or_null(^"Rig") as HumanoidRig
		if rig == null or rig.skeleton() == null:
			return
		_skeleton = rig.skeleton()
		for spec: Dictionary in PhysicsRagdoll.BODIES:
			_bone_index[String(spec.bone)] = _skeleton.find_bone(spec.bone)
	var controller := player.ragdoll_controller()
	var ragdoll: PhysicsRagdoll = controller.ragdoll() if controller != null else null
	var simulating := ragdoll != null and ragdoll.is_simulating()
	if controller != null and controller.steps_taken > 0:
		stats["steps"] = maxi(int(stats.get("steps", 0)), controller.steps_taken)
	var ground := player.global_position.y
	# A foot is followed by one point of the pose and by another of the
	# ragdoll: across the hand-off that is not a slip.
	if simulating != _was_simulating:
		_prev_foot.clear()
		_was_simulating = simulating

	# Segment centres and the whole body's centre of mass.
	var com := Vector3.ZERO
	var mass := 0.0
	var at := {}
	if _profile == null:
		_profile = BodyProfile.for_skeleton(_skeleton)
	for row: Dictionary in PhysicsRagdoll.BODIES:
		# Build 9's segments are its own (BodyProfile); a posed body's centre
		# is where its ragdoll's would be.
		var spec := _profile.fit(row)
		var bone := StringName(spec.bone)
		var centre: Vector3
		if simulating:
			centre = ragdoll.body(bone).global_position
		else:
			var xf := _skeleton.global_transform * _skeleton.get_bone_global_pose(_bone_index[String(bone)])
			var span: Vector2 = spec.span
			centre = xf * Vector3(0.0, (span.x + span.y) * 0.5, 0.0)
		at[bone] = centre
		com += centre * float(spec.mass)
		mass += float(spec.mass)
	com /= mass

	var com_v := Vector3.ZERO if _prev_com == Vector3.INF else (com - _prev_com) / dt
	_prev_com = com
	var pendulum := maxf(com.y - ground, MIN_PENDULUM)
	var w0 := sqrt(_gravity() / pendulum)
	var xcom := com + Vector3(com_v.x, 0.0, com_v.z) / w0

	# Feet: which are down, their footprints, how fast a planted one moves.
	var points: Array[Vector2] = []
	var planted := 0
	var slip := NAN
	var feet := []
	for foot: StringName in [&"LeftFoot", &"RightFoot"]:
		var info := _foot(foot, ragdoll if simulating else null, ground)
		feet.append(info)
		if info.planted:
			planted += 1
			for p: Vector3 in info.points:
				points.append(Vector2(p.x, p.z))
			if _prev_foot.has(foot):
				var moved: Vector3 = (info.ref as Vector3) - (_prev_foot[foot] as Vector3)
				slip = maxf(slip if not is_nan(slip) else 0.0, Vector2(moved.x, moved.z).length() / dt)
			_prev_foot[foot] = info.ref
		else:
			_prev_foot.erase(foot)
	var hull := convex_hull(points)
	var margin := signed_margin(Vector2(xcom.x, xcom.z), hull)

	var trunk: Vector3 = (at[&"Chest"] as Vector3) - (at[&"Hips"] as Vector3)
	var lean := rad_to_deg(trunk.angle_to(Vector3.UP)) if trunk.length_squared() > 1e-8 else 0.0

	var phase: int = controller.phase() if controller != null else -1
	_push("x", player.global_position.x)
	_push("z", player.global_position.z)
	_push("speed_c", Vector2(player.velocity.x, player.velocity.z).length())
	_push("com_x", com.x)
	_push("com_y", com.y)
	_push("com_z", com.z)
	_push("com_vx", com_v.x)
	_push("com_vz", com_v.z)
	_push("xcom_x", xcom.x)
	_push("xcom_z", xcom.z)
	_push("margin", margin)
	_push("support", planted)
	_push("lean", lean)
	_push("hips", (at[&"Hips"] as Vector3).y - ground)
	_push("slip", slip)
	_push("phase", phase)
	_push("strength", ragdoll.strength if simulating else NAN)
	_push("spin", ragdoll.peak_angular_speed() if simulating else NAN)
	_push("speed", ragdoll.peak_speed() if simulating else NAN)
	if keep_hulls:
		hulls.append(hull)
	if keep_centres:
		var packed := PackedVector3Array()
		for bone: StringName in SEGMENTS:
			packed.append(at[bone])
		centres.append(packed)
	if keep_poses:
		poses.append(capture_pose())
		roots.append(player.global_transform)
	last = {"tick": ticks, "com": com, "com_v": com_v, "xcom": xcom, "margin": margin, "hull": hull,
		"feet": feet, "lean": lean, "ground": ground, "planted": planted, "simulating": simulating,
		"centres": at}
	ticks += 1
	if controller != null and ragdoll != null:
		_observe_ragdoll(controller, ragdoll)


## Per joint over the whole fall (ragdoll_joint_check.gd's numbers; not in the
## summary or the baselines): the worst limit overshoot in degrees, and for the
## hinges (knees, elbows, ankles) the signed bend's lowest and highest. A
## negative minimum is a joint bent backwards.
var joint_over_max := {}
var joint_angle_min := {}
var joint_angle_max := {}


## The old sweep's `_watch`, unchanged.
func _observe_ragdoll(controller: PlayerRagdoll, ragdoll: PhysicsRagdoll) -> void:
	if controller.phase() == PlayerRagdoll.Phase.FALLING:
		var frames := int(stats.get("frames", 0)) + 1
		stats["frames"] = frames
		var spin := ragdoll.peak_angular_speed()
		if frames <= start_frames:
			_keep_max("start", spin)
		_keep_max("speed", ragdoll.peak_speed())
		_keep_max("spin", spin)
		var front := ragdoll.front_of("Hips")
		var up := ragdoll.up_of("Hips")
		for side in ["Left", "Right"]:
			var thigh := ragdoll.body(side + "UpperLeg").global_basis.y.normalized()
			_keep_max("hip_back", -rad_to_deg(atan2(thigh.dot(front), thigh.dot(-up))))
		for reading: Dictionary in ragdoll.joint_readings():
			var bone: String = reading.bone
			joint_over_max[bone] = maxf(float(joint_over_max.get(bone, 0.0)), float(reading.over))
			if reading.hinge:
				joint_angle_min[bone] = minf(float(joint_angle_min.get(bone, INF)), float(reading.angle))
				joint_angle_max[bone] = maxf(float(joint_angle_max.get(bone, -INF)), float(reading.angle))
		var joint := ragdoll.joint_report()
		if float(joint.over) > float(stats.get("joint_over", 0.0)):
			stats["joint_over"] = float(joint.over)
			stats["joint"] = "%s %.0f°" % [joint.bone, float(joint.angle)]
	elif controller.phase() == PlayerRagdoll.Phase.GETTING_UP and not stats.has("landing"):
		stats["landing"] = controller.last_landing.duplicate()
		note("landing", {"down": bool(controller.last_landing.get("down", false))})


## {"planted", "points" (world, the footprint), "ref" (a point to follow for slip)}.
func _foot(foot: StringName, ragdoll: PhysicsRagdoll, ground: float) -> Dictionary:
	if ragdoll != null:
		var root := ragdoll.segment_root(foot)
		var tip := ragdoll.segment_tip(foot)
		var side := _side(tip - root) * FOOT_HALF_WIDTH * ragdoll.rig_scale()
		return {"planted": ragdoll.lowest_point_of(String(foot)) - ground <= PLANT_HEIGHT,
			"points": [root + side, root - side, tip + side, tip - side],
			"ref": (root + tip) * 0.5}
	var xf := _skeleton.global_transform * _skeleton.get_bone_global_pose(_bone_index[String(foot)])
	var heel := xf * Vector3(0.0, -0.02, 0.0)
	var ball := xf * Vector3(0.0, 0.22, 0.0)
	var toe := xf * Vector3(0.0, 0.30, 0.0)
	var side := _side(toe - heel) * FOOT_HALF_WIDTH
	# anim_audit's sole test: each point's height above its own bit of boot.
	var low := minf(heel.y - PlayerAnimation.BOOT_GROUND_CLEARANCE, minf(ball.y - 0.035, toe.y - 0.028))
	return {"planted": low - ground <= PLANT_HEIGHT,
		"points": [heel + side * 0.8, heel - side * 0.8, ball + side, ball - side, toe],
		"ref": ball}


static func _side(along: Vector3) -> Vector3:
	along.y = 0.0
	var side := along.cross(Vector3.UP)
	return side.normalized() if side.length_squared() > 1e-10 else Vector3.RIGHT


func _push(channel: String, value: float) -> void:
	(channels[channel] as Array).append(value)


func _keep_max(key: String, value: float) -> void:
	stats[key] = maxf(float(stats.get(key, -INF)), value)


static func _gravity() -> float:
	return ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)


# ── Geometry ─────────────────────────────────────────────────────────

## Andrew's monotone chain, counter-clockwise in (x, y). Under three
## distinct points it returns what there is.
static func convex_hull(points: Array[Vector2]) -> PackedVector2Array:
	var pts: Array[Vector2] = points.duplicate()
	pts.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x or (a.x == b.x and a.y < b.y))
	var unique: Array[Vector2] = []
	for p in pts:
		if unique.is_empty() or unique[-1].distance_squared_to(p) > 1e-10:
			unique.append(p)
	if unique.size() < 3:
		return PackedVector2Array(unique)
	var lower: Array[Vector2] = []
	for p in unique:
		while lower.size() >= 2 and (lower[-1] - lower[-2]).cross(p - lower[-2]) <= 0.0:
			lower.pop_back()
		lower.append(p)
	var upper: Array[Vector2] = []
	for i in range(unique.size() - 1, -1, -1):
		var p := unique[i]
		while upper.size() >= 2 and (upper[-1] - upper[-2]).cross(p - upper[-2]) <= 0.0:
			upper.pop_back()
		upper.append(p)
	lower.pop_back()
	upper.pop_back()
	return PackedVector2Array(lower + upper)


## Signed distance from `point` to a convex `hull` (counter-clockwise, as
## convex_hull returns it): the distance to the nearest edge, positive inside
## and negative outside. NaN for an empty hull. A hull of one or two points
## has no inside, so it's the negative distance to it.
static func signed_margin(point: Vector2, hull: PackedVector2Array) -> float:
	var n := hull.size()
	if n == 0:
		return NAN
	if n == 1:
		return -point.distance_to(hull[0])
	if n == 2:
		return -_segment_distance(point, hull[0], hull[1])
	var inside := true
	var nearest_edge := INF
	var nearest_out := INF
	for i in n:
		var a := hull[i]
		var b := hull[(i + 1) % n]
		var edge := b - a
		var length := edge.length()
		if length < 1e-9:
			continue
		var side := edge.cross(point - a) / length
		nearest_edge = minf(nearest_edge, side)
		if side < 0.0:
			inside = false
		nearest_out = minf(nearest_out, _segment_distance(point, a, b))
	return nearest_edge if inside else -nearest_out


static func _segment_distance(p: Vector2, a: Vector2, b: Vector2) -> float:
	var edge := b - a
	var length_sq := edge.length_squared()
	if length_sq < 1e-12:
		return p.distance_to(a)
	return p.distance_to(a + edge * clampf((p - a).dot(edge) / length_sq, 0.0, 1.0))


# ── Reading it back ──────────────────────────────────────────────────

## A copy of one channel, a reading a tick.
func channel(name: String) -> PackedFloat32Array:
	return PackedFloat32Array(channels[name])


## One reading, NaN outside what has been recorded.
func value_at(name: String, tick: int) -> float:
	var values: Array = channels[name]
	return float(values[tick]) if tick >= 0 and tick < values.size() else NAN


## The numbers a baseline keeps for this body, from tick `from` on (the
## contact). `contact` and `line` place where the hips landed (the sweep's
## along / across): the contact point and the hit line's direction.
func summary(from: int, contact: Vector3, line: Vector3) -> Dictionary:
	var out := {}
	var kind := "-"
	if stats.has("frames"):
		kind = "fall"
		var landing: Dictionary = stats.get("landing", {})
		var moved := Vector3.ZERO
		if landing.has("hips"):
			moved = (landing.hips as Vector3) - contact
			moved.y = 0.0
		out["kind"] = kind
		out["down"] = bool(landing.get("down", false))
		out["along"] = snappedf(moved.dot(line), 0.01)
		out["across"] = snappedf(moved.dot(Vector3.UP.cross(line)), 0.01)
		out["face_down"] = bool(landing.get("face_down", false))
		out["get_up_t"] = snappedf(float(landing.get("time", -1.0)), 0.01)
		for key in ["start", "speed", "spin", "hip_back", "joint_over"]:
			out[key] = snappedf(float(stats.get(key, 0.0)), 0.1)
		out["joint"] = String(stats.get("joint", "-"))
	else:
		out["kind"] = kind
	# Recovery steps (Tuning.MUSCLE_STEPS): how many, and how far the player
	# (the capsule) ended up from where the contact found it. Only when there
	# were any, so baselines from before them compare as they were.
	if stats.has("steps"):
		out["steps"] = int(stats.steps)
		out["stepped"] = snappedf(_capsule_moved(from), 0.01)
	# Observation, not part of the old sweep: how the support held up.
	var margin := _window("margin", from)
	var support := _window("support", from)
	var lean := _window("lean", from)
	var hips := _window("hips", from)
	var slip := _window("slip", from)
	var negative := 0
	var unsupported := 0
	var finite := 0
	var lowest := INF
	for i in margin.size():
		if is_nan(margin[i]):
			unsupported += 1
		else:
			finite += 1
			lowest = minf(lowest, margin[i])
			if margin[i] < 0.0:
				negative += 1
	var peak_slip := 0.0
	for v in slip:
		if not is_nan(v):
			peak_slip = maxf(peak_slip, v)
	# How long the ragdoll controller had hold of the body (any phase but OFF),
	# which is how a knock on the feet, with no fall to describe, shows.
	var reacting := 0
	for v in _window("phase", from):
		if not is_nan(v) and v > 0.0:
			reacting += 1
	if reacting > 0 and out.kind == "-":
		out["kind"] = "knock"
	out["obs"] = {
		"margin_min": snappedf(lowest, 0.001) if finite > 0 else null,
		"margin_neg_s": snappedf(negative * dt, 0.01),
		"unsupported_s": snappedf(unsupported * dt, 0.01),
		"lean_max": snappedf(_max_of(lean), 0.1),
		"hips_min": snappedf(_min_of(hips), 0.01),
		"slip_max": snappedf(peak_slip, 0.01),
		"feet_down_min": int(_min_of(support)),
		"reaction_s": snappedf(reacting * dt, 0.01),
	}
	return out


## How far (m, flat) the player stands at the end from where they stood at
## tick `from`.
func _capsule_moved(from: int) -> float:
	var xs: Array = channels["x"]
	var zs: Array = channels["z"]
	if xs.is_empty() or from >= xs.size():
		return 0.0
	var i := mini(from + 2, xs.size() - 1)
	return Vector2(float(xs[-1]) - float(xs[i]), float(zs[-1]) - float(zs[i])).length()


func _window(name: String, from: int) -> Array:
	var all: Array = channels[name]
	return all.slice(mini(from, all.size()))


static func _max_of(values: Array) -> float:
	var m := -INF
	for v in values:
		if not is_nan(v):
			m = maxf(m, v)
	return m if m > -INF else 0.0


static func _min_of(values: Array) -> float:
	var m := INF
	for v in values:
		if not is_nan(v):
			m = minf(m, v)
	return m if m < INF else 0.0


## Every channel as arrays of numbers (NaN as null), for a JSON file.
func to_json(decimals := 4) -> Dictionary:
	var out := {"dt": dt, "ticks": ticks, "channels": {}, "events": events}
	var step := pow(10.0, -decimals)
	for name: String in channels:
		var row := []
		for v: float in (channels[name] as Array):
			row.append(null if is_nan(v) else snappedf(v, step))
		out.channels[name] = row
	return out
