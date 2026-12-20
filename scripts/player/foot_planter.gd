class_name FootPlanter
extends RefCounted

## Per-leg foot planting for a player on foot (MOTOR_CONTROL_AUDIT Phase 3,
## task 6AG-b). Until now nothing locked a foot to the turf: the clip's feet
## sweep under the hips at the speed the clip was authored for, the foot
## clamp (PlayerAnimation._clamp_feet_to_ground) only lifts the whole rig,
## and turning on the spot spun the body at up to 900 deg/s over an idle pose
## whose feet rode round with it (slip 1.5 m/s). This is the missing
## primitive: a two-bone IK per leg, run after the AnimationTree and the
## other post-mix passes, that moves the ankle in the world and bends the
## clip's own knee to meet it. Nothing but the ankle's world position, the
## foot's yaw and the two leg bones' rotations is touched, so every authored
## pose keeps its shape, and the knee's pole is the clip's own (the plane the
## clip bends the leg in), not a guessed vector.
##
## Two modes, chosen by the body's ground speed (with hysteresis):
##  MOVING     A foot is "planted" while the clip has its ankle near the
##             turf. At touchdown its world position is stored; every frame
##             after, the ankle is pulled back to that spot (xz only, the
##             clip keeps its own height), so the sole stops skating across
##             the turf at the difference between the body's speed and the
##             clip's authored stride. The pull is capped (FOOT_PLANT_REACH)
##             and the stored spot slides rather than snaps if the cap is hit.
##             When the clip lifts the foot the offset eases out over a few
##             frames, while it is in the air.
##  STATIONARY Both feet hold their world spot while the body turns above
##             them. Past FOOT_PLANT_STEP_DEG of twist one foot steps (an arc
##             with a lift) to where the stance wants it at the body's
##             current yaw, then the other, so the pivot reads as stepping
##             instead of a sliding spin. The foot on the side of the turn
##             leads.
##
## Off (and the legs exactly as the clip left them) for: ragdolls, action
## clips, a spin, far players on the animation LOD, and any model not listed
## in Tuning.FOOT_PLANT_MODELS (Build 6 stays as it was, so the tackle sweep
## baseline stays valid). Unplaytested feel guesses throughout; see Tuning.

const LEGS: Array[Array] = [
	[&"LeftUpperLeg", &"LeftLowerLeg", &"LeftFoot"],
	[&"RightUpperLeg", &"RightLowerLeg", &"RightFoot"],
]

## Ankle height above the turf, beyond the flat-foot clearance, under which a
## clip foot counts as down, and over which it counts as lifted (hysteresis).
const DOWN_HEIGHT := 0.012
const UP_HEIGHT := 0.04
## Standing still: speed to enter, speed to leave (m/s).
const STATIONARY_ENTER := 0.45
const STATIONARY_EXIT := 0.8
## ...and the locomotion blend's length (0 = idle) to enter and to leave.
const SETTLED_ENTER := 0.04
const SETTLED_EXIT := 0.12
## The sole, as points along the foot bone (+Y runs ankle to toe) and how high
## each rides above the turf when the boot is flat on it: heel, ball, toe.
## The same three points anim_audit judges slip by.
const SOLE_POINTS: Array[Vector3] = [Vector3(0.0, -0.02, 0.0), Vector3(0.0, 0.22, 0.0), Vector3(0.0, 0.30, 0.0)]
const SOLE_LIFT: Array[float] = [0.07, 0.035, 0.028]
## A leg is never asked to stretch past this share of its length.
const LEG_STRETCH := 0.985
## The lock slides, not snaps, once the raw pull is this many reaches.
const PULL_CAP := 2.5
const SWING_LIFT := 0.07            ## m, peak height of a turning step
const MIN_OFFSET := 0.002           ## m: nothing to do under this
## Most a held foot can be from the clip's own foot (m) before the hold is
## taken as stale (a teleport), not a turn or a stride. The longest real one is
## a held foot after the hardest turn a step takes to answer: ~0.35 m.
const MAX_HOLD_DISTANCE := 0.7

var _bones: Array = []              ## per leg: [upper, lower, foot, upper's parent]
var _ready_bones := false
var _stationary := false
var _adopt_lock := false          ## just left a stance: re-express the holds on the sole
## Moving mode.
var _locked := [false, false]
var _pull: Array = [Vector3.ZERO, Vector3.ZERO]        ## the raw pull back to the lock (xz), kept after release
var _weight := [0.0, 0.0]                              ## how much of it is applied, 0..1
var _lock_k := [0, 0]                                  ## which part of the sole is down
var _lock_pos: Array = [Vector3.ZERO, Vector3.ZERO]    ## world
var _offset: Array = [Vector3.ZERO, Vector3.ZERO]      ## world, what was applied
## Stationary mode.
var _stance_ready := false
var _rest_local: Array = [Vector3.ZERO, Vector3.ZERO]  ## foot in the body's frame at idle
var _rest_yaw: Array = [0.0, 0.0]                      ## foot yaw against the body's, idle
var _lock_body_yaw: Array = [0.0, 0.0]                 ## body yaw when the foot was placed
var _swing := [-1.0, -1.0]                             ## 0..1 while stepping, else -1
var _swing_from: Array = [Vector3.ZERO, Vector3.ZERO]
var _swing_from_yaw: Array = [0.0, 0.0]
## What the last update did (for checks): ankle moved this frame, metres.
var last_moved := [0.0, 0.0]
## Share of Tuning.FOOT_PLANT_REACH the moving mode may pull a foot back: the
## owner sets it each frame (PlayerAnimation lowers it going backwards, where a
## foot held while the hips slide away from it ends up in front of the body).
var reach_scale := 1.0
var steps_taken := 0
## Turning steps each foot has taken (for checks).
var step_count_by_foot := [0, 0]


## Forget everything; the next live frame starts from the clip as it is.
func reset() -> void:
	_stationary = false
	_stance_ready = false
	for i in 2:
		_locked[i] = false
		_offset[i] = Vector3.ZERO
		_pull[i] = Vector3.ZERO
		_weight[i] = 0.0
		_swing[i] = -1.0
		last_moved[i] = 0.0


func is_stepping() -> bool:
	return _swing[0] >= 0.0 or _swing[1] >= 0.0


## One pass, after the mix. `yaw` is the body's world yaw, `speed` its ground
## speed, `settled` the length of the locomotion blend (0 is the idle clip: the
## stance is only taken once the legs have finished coming to rest). Moves nothing when there is nothing to plant.
func update(skeleton: Skeleton3D, body: Node3D, yaw: float, speed: float, settled: float, delta: float) -> void:
	if not _ready_bones and not _find_bones(skeleton):
		return
	if _stationary:
		if speed > STATIONARY_EXIT or settled > SETTLED_EXIT:
			_enter_moving()
	elif speed < STATIONARY_ENTER and settled < SETTLED_ENTER:
		_stationary = true
		_stance_ready = false
	var to_world := skeleton.global_transform
	var ground := body.global_position.y
	var body_pos := body.global_position
	var targets: Array = [Vector3.ZERO, Vector3.ZERO]
	var wants: Array = [false, false]
	var clip_world: Array = [Vector3.ZERO, Vector3.ZERO]
	var sole: Array = [Vector3.ZERO, Vector3.ZERO]   ## the lowest sole point, world
	var sole_h := [0.0, 0.0]                         ## and its height over a flat foot's
	var sole_k := [0, 0]                             ## and which point (heel, ball, toe) it is
	var sole_pts: Array = [[], []]                   ## all three, world
	for i in 2:
		var foot_xf := to_world * skeleton.get_bone_global_pose(int(_bones[i][2]))
		clip_world[i] = foot_xf.origin
		var low := INF
		sole_pts[i] = [foot_xf * SOLE_POINTS[0], foot_xf * SOLE_POINTS[1], foot_xf * SOLE_POINTS[2]]
		for k in 3:
			var point: Vector3 = sole_pts[i][k]
			var height := point.y - ground - SOLE_LIFT[k]
			if height < low:
				low = height
				sole[i] = point
				sole_k[i] = k
		sole_h[i] = low
	if _adopt_lock:
		# A stance held the ankles; the moving mode holds a sole point. Carry
		# each hold over as the pull it already was (no jump on the first frame).
		_adopt_lock = false
		for i in 2:
			_lock_k[i] = 1
			_lock_pos[i] = (sole_pts[i][1] as Vector3) + (_offset[i] as Vector3)
	if _stationary:
		_stationary_targets(skeleton, body, yaw, delta, clip_world, targets, wants, ground, body_pos)
	else:
		_moving_targets(delta, clip_world, sole, sole_h, sole_k, sole_pts, targets, wants)
	# A hold this far from where the clip has the foot can't be a turn or a
	# stride: the body was teleported (a stoppage put the player somewhere
	# else) or shoved a long way, and the locks are still on the old spot. Drop
	# them and show the clip; the next frame takes a fresh stance. Without this
	# a stood-still player teleported 20 m kept both feet pinned to the old
	# place, legs stretched out sideways at waist height, until they moved.
	for i in 2:
		if wants[i]:
			var away: Vector3 = targets[i] - clip_world[i]
			if Vector2(away.x, away.z).length() > MAX_HOLD_DISTANCE:
				reset()
				return
	for i in 2:
		last_moved[i] = 0.0
		if not wants[i]:
			continue
		var move: Vector3 = targets[i] - clip_world[i]
		if move.length() < MIN_OFFSET and absf(_foot_yaw_delta(i, yaw)) < 0.003:
			continue
		last_moved[i] = move.length()
		_solve_leg(skeleton, i, targets[i], _foot_yaw_delta(i, yaw))


func _find_bones(skeleton: Skeleton3D) -> bool:
	_bones.clear()
	for leg: Array in LEGS:
		var upper := skeleton.find_bone(leg[0])
		var lower := skeleton.find_bone(leg[1])
		var foot := skeleton.find_bone(leg[2])
		if upper < 0 or lower < 0 or foot < 0:
			return false
		_bones.append([upper, lower, foot, skeleton.get_bone_parent(upper)])
	_ready_bones = true
	return true


func _enter_moving() -> void:
	_stationary = false
	_stance_ready = false
	for i in 2:
		_locked[i] = false
		_swing[i] = -1.0
		# The offset a stationary foot was holding eases out in the air, not
		# on the turf: start from it and let the release rate take it.
		_offset[i] = Vector3(_offset[i].x, 0.0, _offset[i].z)
		_pull[i] = _offset[i]
		_weight[i] = 1.0
		_adopt_lock = true


## MOVING mode: world-lock each foot while the clip has it down.
func _moving_targets(delta: float, clip_world: Array, sole: Array, sole_h: Array, sole_k: Array, sole_pts: Array,
		targets: Array, wants: Array) -> void:
	var reach := Tuning.FOOT_PLANT_REACH * reach_scale
	for i in 2:
		var clip: Vector3 = clip_world[i]
		var contact: Vector3 = sole[i]
		var h: float = sole_h[i]
		if not _locked[i] and h < DOWN_HEIGHT:
			_locked[i] = true
			_lock_k[i] = int(sole_k[i])
			_lock_pos[i] = contact
		elif _locked[i] and h > UP_HEIGHT:
			_locked[i] = false
		if _locked[i] and int(sole_k[i]) != _lock_k[i]:
			# The foot has rolled onto another part of the sole (heel, ball,
			# toe): carry the lock over so the pull doesn't jump.
			_lock_pos[i] = contact + _offset[i]
			_lock_k[i] = int(sole_k[i])
		if not _locked[i] and float(_weight[i]) > 0.0:
			# The same part of the sole the lock was taken on, not the lowest
			# (which jumps heel to toe as the foot leaves the turf).
			contact = sole_pts[i][_lock_k[i]]
		if _locked[i] or float(_weight[i]) > 0.0:
			# After the clip lifts the foot the pull keeps following the old
			# spot while it fades, so the foot leaves the turf at the speed it
			# had (zero), not at the clip's (the 20 rad/s thigh pop).
			var raw := Vector3(_lock_pos[i].x - contact.x, 0.0, _lock_pos[i].z - contact.z)
			if raw.length() > reach * PULL_CAP:
				raw = raw.normalized() * reach * PULL_CAP
				_lock_pos[i] = contact + raw
			_pull[i] = raw
		if _locked[i]:
			_weight[i] = move_toward(float(_weight[i]), 1.0, delta / Tuning.FOOT_PLANT_ENGAGE_TIME)
		else:
			_weight[i] = move_toward(float(_weight[i]), 0.0, delta / Tuning.FOOT_PLANT_RELEASE_TIME)
		# A saturating pull: the foot is held for the first part of a leg's
		# reach, then slides back ever more freely, so it never goes from
		# stuck to dragged in one frame (that was a 26 rad/s thigh pop).
		var raw_len: float = (_pull[i] as Vector3).length()
		var applied := Vector3.ZERO
		if raw_len > 0.0001:
			applied = (_pull[i] as Vector3) / raw_len * reach * tanh(raw_len / reach) * smoothstep(0.0, 1.0, float(_weight[i]))
		_offset[i] = applied
		if (_offset[i] as Vector3).length() > MIN_OFFSET:
			var goal: Vector3 = clip + _offset[i]
			targets[i] = goal
			wants[i] = true


## STATIONARY mode: both feet keep their spot; past the twist limit one steps.
func _stationary_targets(skeleton: Skeleton3D, body: Node3D, yaw: float, delta: float,
		clip_world: Array, targets: Array, wants: Array, ground: float, body_pos: Vector3) -> void:
	if not _stance_ready:
		# The clip is the stance: remember where each foot is in the body's
		# frame, once, while nothing has turned the legs yet.
		var inverse := Transform3D(Basis(Vector3.UP, yaw), body_pos).affine_inverse()
		var to_world := skeleton.global_transform
		for i in 2:
			_rest_local[i] = inverse * (clip_world[i] as Vector3)
			var foot_basis: Basis = (to_world.basis * skeleton.get_bone_global_pose(int(_bones[i][2])).basis).orthonormalized()
			_rest_yaw[i] = _basis_yaw(foot_basis) - yaw
			_lock_pos[i] = clip_world[i]
			if Tuning.FOOT_PLANT_SETTLE_STEP:
				# Keep the foot where the moving mode was holding it (the clip's
				# foot plus last frame's pull), not where the clip has it: the
				# difference used to jump in this one frame. A foot left far off
				# its stance spot takes a settling step below.
				var held_offset: Vector3 = _offset[i]
				_lock_pos[i] = clip_world[i] + Vector3(held_offset.x, 0.0, held_offset.z)
			_lock_body_yaw[i] = yaw
			_swing[i] = -1.0
			_offset[i] = Vector3.ZERO
		_stance_ready = true
	# Stepping: finish a swing in progress, else start one if a foot's twisted
	# too far. Only one foot is ever in the air.
	var step_len := Tuning.FOOT_PLANT_STEP_TIME
	var current := -1
	for i in 2:
		if _swing[i] >= 0.0:
			current = i
	if current < 0:
		var twist := Tuning.FOOT_PLANT_STEP_DEG
		var best := -1
		var best_twist := twist
		for i in 2:
			var t := absf(wrapf(yaw - float(_lock_body_yaw[i]), -PI, PI))
			if rad_to_deg(t) > best_twist:
				best = i
				best_twist = rad_to_deg(t)
		if best < 0 and Tuning.FOOT_PLANT_SETTLE_STEP:
			# No turn to answer: step a foot that sits too far off its stance
			# spot (the end of a stop, or a body eased off its feet).
			var best_gap := Tuning.FOOT_PLANT_SETTLE_DISTANCE
			var stance := Transform3D(Basis(Vector3.UP, yaw), body_pos)
			for i in 2:
				var gap := stance * (_rest_local[i] as Vector3) - (_lock_pos[i] as Vector3)
				var gap_len := Vector2(gap.x, gap.z).length()
				if gap_len > best_gap:
					best = i
					best_gap = gap_len
		if best >= 0:
			current = best
			_swing[best] = 0.0
			_swing_from[best] = _lock_pos[best]
			_swing_from_yaw[best] = _lock_body_yaw[best]
			# A bigger turn steps quicker; the feet have to catch a body that
			# turns at up to 900 deg/s.
			steps_taken += 1
			step_count_by_foot[best] += 1
	for i in 2:
		var held: Vector3 = _lock_pos[i]
		if i == current:
			var rest_world := Transform3D(Basis(Vector3.UP, yaw), body_pos) * (_rest_local[i] as Vector3)
			rest_world.y = clip_world[i].y
			var big := clampf(rad_to_deg(absf(wrapf(yaw - float(_swing_from_yaw[i]), -PI, PI))) / 120.0, 0.0, 1.0)
			var time := lerpf(step_len, step_len * 0.6, big)
			_swing[i] = minf(1.0, float(_swing[i]) + delta / maxf(time, 0.02))
			var k: float = _swing[i]
			var eased := k * k * (3.0 - 2.0 * k)
			held = (_swing_from[i] as Vector3).lerp(rest_world, eased)
			held.y = clip_world[i].y + SWING_LIFT * sin(PI * k)
			if k >= 1.0:
				_swing[i] = -1.0
				_lock_pos[i] = rest_world
				_lock_body_yaw[i] = yaw
				held = rest_world
			# The yaw eases with the step.
			_lock_body_yaw[i] = lerp_angle(float(_swing_from_yaw[i]), yaw, eased) if k < 1.0 else yaw
		else:
			held.y = clip_world[i].y
		targets[i] = held
		wants[i] = true
		_offset[i] = held - clip_world[i]


## How far the clip's foot yaw (which rides with the body) has to turn back to
## hold the yaw it was placed at; only the stationary mode sets one.
func _foot_yaw_delta(i: int, yaw: float) -> float:
	if not _stationary or not _stance_ready:
		return 0.0
	return wrapf(float(_lock_body_yaw[i]) - yaw, -PI, PI)


static func _basis_yaw(b: Basis) -> float:
	# The yaw of the foot's own forward: the bone's +Y runs ankle to toe.
	var toe := b * Vector3.UP
	return atan2(-toe.x, -toe.z)


## One leg's ankle to `target_world` (0 left, 1 right), the foot keeping its
## world orientation: the planter's own solver for a caller that has moved the
## hips and wants the feet left where they were (the shepherd's crouch).
func place_ankle(skeleton: Skeleton3D, leg: int, target_world: Vector3) -> void:
	if not _ready_bones and not _find_bones(skeleton):
		return
	_solve_leg(skeleton, leg, target_world, 0.0)


## Two-bone IK in the skeleton's space: ankle to `target_world`, the knee
## bent in the clip's own plane, the foot's world orientation kept (turned by
## `foot_yaw` about the vertical).
func _solve_leg(skeleton: Skeleton3D, leg: int, target_world: Vector3, foot_yaw: float) -> void:
	var upper: int = _bones[leg][0]
	var lower: int = _bones[leg][1]
	var foot: int = _bones[leg][2]
	var parent: int = _bones[leg][3]
	var to_skeleton := skeleton.global_transform.affine_inverse()
	var hip_pose := skeleton.get_bone_global_pose(upper)
	var knee_pose := skeleton.get_bone_global_pose(lower)
	var foot_pose := skeleton.get_bone_global_pose(foot)
	var hip := hip_pose.origin
	var knee := knee_pose.origin
	var ankle := foot_pose.origin
	var target := to_skeleton * target_world
	var l1 := hip.distance_to(knee)
	var l2 := knee.distance_to(ankle)
	if l1 < 0.01 or l2 < 0.01:
		return
	var axis_clip := (ankle - hip)
	var d_clip := axis_clip.length()
	if d_clip < 0.01:
		return
	axis_clip /= d_clip
	var to_target := target - hip
	# Stretching a leg past what the clip has it at is soft: a leg near full
	# extension swings its knee fast for a centimetre (the bend goes as the
	# square root of the slack), which was a 20 rad/s thigh pop at toe-off.
	var d_want := to_target.length()
	var d_max := (l1 + l2) * LEG_STRETCH
	if d_want > d_clip:
		var room := maxf(d_max - d_clip, 0.003)
		d_want = d_clip + room * tanh((d_want - d_clip) / room)
	var d := clampf(d_want, absf(l1 - l2) + 0.01, l1 + l2 - 0.005)
	var axis := to_target.normalized()
	# The knee's side: the clip's own bend, kept off the new axis. A leg the
	# clip holds dead straight has none, and is left alone.
	var pole := (knee - hip) - axis_clip * (knee - hip).dot(axis_clip)
	pole = pole.normalized() if pole.length() > 0.004 else Vector3.ZERO
	if pole == Vector3.ZERO:
		return
	pole = (pole - axis * pole.dot(axis)).normalized()
	var a := (l1 * l1 - l2 * l2 + d * d) / (2.0 * d)
	var h := sqrt(maxf(l1 * l1 - a * a, 0.0))
	var new_knee := hip + axis * a + pole * h
	var new_ankle := hip + axis * d
	# Thigh: point it at the new knee. Shin: at the new ankle. Foot: keep its
	# world orientation, turned about the vertical.
	var parent_basis := Basis.IDENTITY
	if parent >= 0:
		parent_basis = skeleton.get_bone_global_pose(parent).basis.orthonormalized()
	var foot_world_basis := foot_pose.basis.orthonormalized()
	if absf(foot_yaw) > 0.0001:
		var up_skeleton := (to_skeleton.basis * Vector3.UP).normalized()
		foot_world_basis = Basis(up_skeleton, foot_yaw) * foot_world_basis
	var hip_basis := hip_pose.basis.orthonormalized()
	var swing_hip := Quaternion((knee - hip).normalized(), (new_knee - hip).normalized())
	var new_hip_basis := Basis(swing_hip) * hip_basis
	skeleton.set_bone_pose_rotation(upper, (parent_basis.inverse() * new_hip_basis).get_rotation_quaternion())
	# The shin's own frame, with the thigh moved: its parent's pose changed.
	var knee_basis := skeleton.get_bone_global_pose(lower).basis.orthonormalized()
	var knee_origin := skeleton.get_bone_global_pose(lower).origin
	var shin_dir_now := (skeleton.get_bone_global_pose(foot).origin - knee_origin).normalized()
	var shin_dir_new := (new_ankle - knee_origin).normalized()
	var swing_shin := Quaternion(shin_dir_now, shin_dir_new)
	var new_knee_basis := Basis(swing_shin) * knee_basis
	var thigh_basis := skeleton.get_bone_global_pose(upper).basis.orthonormalized()
	skeleton.set_bone_pose_rotation(lower, (thigh_basis.inverse() * new_knee_basis).get_rotation_quaternion())
	skeleton.set_bone_pose_rotation(foot, (new_knee_basis.inverse() * foot_world_basis).get_rotation_quaternion())
