class_name PlayerRagdoll
extends RefCounted

## One player's active ragdoll in a live match (docs/MECHANICS_AUDIT.md §B4
## stages 2-5): the hand-off from animation to a PhysicsRagdoll when a
## tackle connects, the fall, and the hand-back to animation through a
## get-up. Owned and stepped by PlayerController (see _begin_ragdoll there);
## every gameplay number is in Tuning's "Active ragdoll tackles".
##
## Kept cheap on purpose:
## * Nothing is built until a player's first tackle — never all 36 up
##   front. The build waits Tuning.TACKLE_RAGDOLL_BUILD_FRAMES physics
##   frames before going rigid (LESSONS.md's same-frame construction race),
##   so the first hit on a player lands that many frames late; every later
##   one is immediate.
## * Between tackles the simulator is parked (PhysicsRagdoll.park): no body
##   follows the skeleton, nothing collides, nothing is simulated.
## * Only the players in the contact simulate — the target, and the tackler
##   too on a big enough hit.
##
## The phases:
##   FALLING    — physics owns the skeleton. The motors pull toward the pose
##                the animation had at contact, at strength 1 - b. The
##                player's CharacterBody3D follows the ragdoll's hips across
##                the ground (hips_ground_position), so gameplay position is
##                wherever the body actually ends up.
##   GETTING_UP — the bodies are put to sleep where they lie, the player is
##                turned and placed so the get-up clip's own lying pose sits
##                on the ragdoll's (yaw from the spine's line along the
##                ground, position from the hips), the clip starts from its
##                lying frame, and the physics pose fades into the clip over
##                Tuning.TACKLE_RAGDOLL_GETUP_BLEND (apply_handback: the pose
##                that was on screen when the fall ended, blended bone by bone
##                into the clip; the simulator's own influence ramp can't do it,
##                see there). A ragdoll that never went down (a stagger) does
##                the same into locomotion instead.
##   REACTING   — (2026-11-09) a knock that keeps the player on their feet:
##                only the upper body is simulated (PhysicsRagdoll's
##                "Upper-body reactions"), the legs and the player stay on
##                the animation and the controller, and nothing in gameplay
##                changes. Muscle tone drops by the hit's balance loss and
##                recovers over Tuning.CONTACT_REACT_RECOVER, then physics
##                fades back out over CONTACT_REACT_BLEND_OUT. is_active()
##                is false throughout: the player isn't ragdolled.
## Any teleport (a stoppage repositioning the player) or cancel() drops
## straight back to animation.

enum Phase { OFF, PENDING, FALLING, GETTING_UP, REACTING }

## How far the player's body may sit from the ragdoll's hips before it's
## taken as a teleport (a stoppage moved the player) rather than following.
const TELEPORT_DISTANCE := 3.0

var _player: CharacterBody3D
var _rig: HumanoidRig
var _animation: PlayerAnimation
var _ragdoll: PhysicsRagdoll
var _mass_kg := Tuning.PLAYER_DEFAULT_MASS_KG

var _phase := Phase.OFF
var _pending_frames := 0
var _hit := {}
var _push := Vector3.ZERO
var _push_left := 0.0
var _time := 0.0
var _blend := 0.0
var _getup_state: StringName = &""
## GETTING_UP's blend source: every bone's local pose as it was on screen when
## the fall ended (bone index -> Transform3D), and the hips' world transform
## then. See apply_handback().
var _handback := {}
## Per bone, last frame's rotation from the clip to the snapshot, kept in one
## branch so the blend never changes which way round it goes.
var _handback_rel := {}
var _handback_hips := -1
var _handback_hips_world := Transform3D.IDENTITY
## REACTING: the hit being taken (react()'s), how long it has run, and
## whether PENDING is waiting to start one rather than a fall.
var _reaction := {}
var _pending_reaction := false
var _react_time := 0.0
var _react_blend := 0.0
## A reaction being held open (sustain): its tone is capped here, -1 = not.
var _hold_tone := -1.0
## Recovery steps (Tuning.MUSCLE_STEPS) taken in the current knock; stays
## readable after the knock ends, for the lab, until the next one starts.
var steps_taken := 0
## The step under way: seconds of it left, and the excursion (m) it has
## carried so far.
var _step_left := 0.0
var _step_took := 0.0

## For headless checks and the lab: what the last hit was, and how the
## fall ended.
var last_hit := {}
var last_landing := {}


func _init(player: CharacterBody3D, rig: HumanoidRig, animation: PlayerAnimation) -> void:
	_player = player
	_rig = rig
	_animation = animation


## Whether this player can ragdoll at all: a 6thbuild-skeleton import (the
## procedural rig keeps the canned clips) and the feature switched on.
static func supported(rig: HumanoidRig) -> bool:
	return Tuning.TACKLE_RAGDOLL_ENABLED and rig != null and rig.is_imported() \
		and PhysicsRagdoll.supports(rig.skeleton())


## Whether physics owns the body (a fall or its get-up). A reaction isn't
## that: see is_reacting().
func is_active() -> bool:
	return _phase != Phase.OFF and not is_reacting()


## An upper-body reaction running (or its first build pending).
func is_reacting() -> bool:
	return _phase == Phase.REACTING or (_phase == Phase.PENDING and _pending_reaction)


func phase() -> Phase:
	return _phase


func ragdoll() -> PhysicsRagdoll:
	return _ragdoll


## Goes physical. `hit`: {"strength" 0-1, "impulse" (N·s, world), "bone",
## "contact_offset" (world, from that body's centre), "body_share" (of the
## push that moves the whole body — PhysicsRagdoll.apply_tackle_push),
## "velocity" (the player's own at contact), "mass_kg"}. Returns false if
## this rig can't ragdoll, so the caller plays its canned clip instead.
func begin(hit: Dictionary) -> bool:
	if not supported(_rig):
		return false
	if _phase == Phase.PENDING:
		# Still inside the first build's wait (a reaction's, or another hit's):
		# the fall takes the rest of it rather than starting a body built a
		# frame ago (LESSONS.md's same-frame construction race).
		_hit = hit
		last_hit = hit
		last_landing = {}
		_pending_reaction = false
		return true
	if _phase != Phase.OFF:
		cancel()
	_hit = hit
	last_hit = hit
	last_landing = {}
	if _ragdoll == null:
		if not _build(hit):
			return false
		_pending_reaction = false
		return true
	_go_rigid()
	return true


## An upper-body reaction (see the header's REACTING). `hit`: "impulse"
## (N·s, world), "bone" and "contact_offset" (as begin()'s), "tone" (0-1:
## muscle tone at the hit, 1 = none lost), "arms" (simulate the arms too —
## false for a ball carrier, whose arms hold the ball), "mass_kg". A
## reaction already running takes the new push on top, at the lower of the
## two tones, and starts its recovery again. Returns false when this rig
## can't, or physics already has the body.
func react(hit: Dictionary) -> bool:
	if not supported(_rig) or is_active():
		return false
	if is_reacting():
		_reaction.impulse = (_reaction.get("impulse", Vector3.ZERO) as Vector3) \
			+ (hit.get("impulse", Vector3.ZERO) as Vector3)
		_reaction.tone = minf(float(_reaction.get("tone", 1.0)), float(hit.get("tone", 1.0)))
		_reaction.stagger = bool(_reaction.get("stagger", true)) and bool(hit.get("stagger", true))
		_reaction.bone = hit.get("bone", &"Chest")
		_reaction.contact_offset = hit.get("contact_offset", Vector3.ZERO)
		if _phase == Phase.REACTING:
			_react_time = 0.0
			_react_blend = 0.0
			_ragdoll.simulator.influence = 1.0
			_push = (hit.get("impulse", Vector3.ZERO) as Vector3) / Tuning.CONTACT_REACT_PUSH_DURATION
			_push_left = Tuning.CONTACT_REACT_PUSH_DURATION
		return true
	_reaction = hit.duplicate()
	if _ragdoll == null:
		if not _build(hit):
			return false
		_pending_reaction = true
		return true
	_start_reacting()
	return true


func _build(hit: Dictionary) -> bool:
	_mass_kg = float(hit.get("mass_kg", Tuning.PLAYER_DEFAULT_MASS_KG))
	_ragdoll = PhysicsRagdoll.new()
	if not _ragdoll.build(_rig.skeleton(), _mass_kg / _rest_mass()):
		_ragdoll = null
		return false
	_ragdoll.park()
	_phase = Phase.PENDING
	_pending_frames = Tuning.TACKLE_RAGDOLL_BUILD_FRAMES
	return true


## Drops straight back to animation, wherever the ragdoll is.
func cancel() -> void:
	if _ragdoll != null:
		_ragdoll.park()
	_phase = Phase.OFF
	_hold_tone = -1.0
	_pending_reaction = false
	_push_left = 0.0
	_handback.clear()
	_handback_rel.clear()
	if _animation != null:
		_animation.ragdoll_active = false


## Call every physics frame while is_active(), before the player moves.
func step(delta: float) -> void:
	match _phase:
		Phase.PENDING:
			_pending_frames -= 1
			if _pending_frames <= 0:
				if _pending_reaction:
					_pending_reaction = false
					_start_reacting()
				else:
					_go_rigid()
		Phase.FALLING:
			_step_falling(delta)
		Phase.GETTING_UP:
			_step_getting_up(delta)
		Phase.REACTING:
			_step_reacting(delta)


## Where the player's body should be while FALLING: the hips, on the ground.
func hips_ground_position() -> Vector3:
	var hips := _ragdoll.body(&"Hips").global_position
	return Vector3(hips.x, _player.global_position.y, hips.z)


## Whether the player's body should follow the hips this frame (FALLING
## only — GETTING_UP has already placed it).
func is_falling() -> bool:
	return _phase == Phase.FALLING


## Elbows and knees back on their hinges before the bodies take over (see
## PhysicsRagdoll.fit_hinges_to_limits). Builds 7 and 8 only: Build 6's clips
## were authored on the hinge and its sweep baseline stays as it is.
func _fit_hinges() -> void:
	if Tuning.RAGDOLL_HINGE_FIT and _animation != null \
			and Tuning.RAGDOLL_HINGE_FIT_MODELS.has(_animation.model_key()):
		_ragdoll.fit_hinges_to_limits(Tuning.RAGDOLL_HINGE_FIT_MARGIN)


func _go_rigid() -> void:
	_fit_hinges()
	_ragdoll.track_pose = bool(_hit.get("track", false))
	_ragdoll.capture_target_pose()
	_ragdoll.strength = clampf(float(_hit.get("strength", 0.0)), 0.0, 1.0)
	_ragdoll.support_share = float(_hit.get("support", PhysicsRagdoll.SUPPORT_SHARE))
	_ragdoll.tilt_from_feet = bool(_hit.get("tilt_from_feet", false))
	_ragdoll.start(_hit.get("velocity", Vector3.ZERO))
	if Tuning.RAGDOLL_LIMB_HANDOFF and _animation != null:
		_ragdoll.apply_limb_motion(_animation.limb_motion(), _hit.get("velocity", Vector3.ZERO),
			Tuning.RAGDOLL_LIMB_HANDOFF_SHARE, Tuning.RAGDOLL_LIMB_HANDOFF_MAX_SPIN,
			Tuning.RAGDOLL_LIMB_HANDOFF_MAX_SPEED)
	_push = _hit.get("impulse", Vector3.ZERO) / Tuning.TACKLE_RAGDOLL_PUSH_DURATION
	_push_left = Tuning.TACKLE_RAGDOLL_PUSH_DURATION if _push != Vector3.ZERO else 0.0
	_time = 0.0
	_phase = Phase.FALLING
	if _animation != null:
		_animation.ragdoll_active = true


func _step_falling(delta: float) -> void:
	if _player.global_position.distance_to(hips_ground_position()) > TELEPORT_DISTANCE:
		cancel()
		return
	if _push_left > 0.0:
		var dt := minf(delta, _push_left)
		var bone: StringName = _hit.get("bone", &"Chest")
		var point := _ragdoll.body(bone).global_position + (_hit.get("contact_offset", Vector3.ZERO) as Vector3)
		_ragdoll.apply_tackle_push(bone, _push * dt, point, float(_hit.get("body_share", 0.0)))
		_push_left -= dt
	_ragdoll.step(delta)
	_time += delta
	var settled := _ragdoll.is_asleep() or _ragdoll.peak_speed() < Tuning.TACKLE_RAGDOLL_GETUP_SETTLED_SPEED
	# A hit can ask for a shorter fall ("max_time"): a stumble hands back to
	# animation while the body is still up, rather than waiting to settle.
	var max_time := float(_hit.get("max_time", Tuning.TACKLE_RAGDOLL_GETUP_MAX_TIME))
	if (_time >= minf(Tuning.TACKLE_RAGDOLL_GETUP_MIN_TIME, max_time) and settled) \
			or _time >= max_time:
		_begin_getup()


## See the header's GETTING_UP. Sets last_landing.
func _begin_getup() -> void:
	var hips := _ragdoll.body(&"Hips").global_position
	var chest := _ragdoll.body(&"Chest").global_position
	var down := _ragdoll.is_down()
	var face_down := (_ragdoll.front_of("Hips") + _ragdoll.front_of("Chest")).y < 0.0
	for pb: PhysicalBone3D in _ragdoll.bodies.values():
		PhysicsServer3D.body_set_state(pb.get_rid(), PhysicsServer3D.BODY_STATE_SLEEPING, true)

	var state: StringName = &"getup_face_down" if face_down else &"getup_face_up"
	# On the back: roll over onto the front and get up from there, when the model has
	# the clip (Builds 8 and 9); the others sit up as before.
	if not face_down and _animation != null and not _animation.getup_info(&"getup_roll").is_empty():
		state = &"getup_roll"
	var info := _animation.getup_info(state) if _animation != null and down else {}
	# Read before the player moves: the pose is recorded in the skeleton's old frame.
	var own_blend := Tuning.RAGDOLL_GETUP_OWN_BLEND
	if own_blend:
		_snapshot_handback()
	# Skeleton -> player-local: the rig node (height scale) and the
	# skeleton's own 180° import fix-up.
	var skel_to_player := _rig.transform * _rig.skeleton().transform
	var local_hips: Vector3
	var local_line: Vector3
	var world_line: Vector3
	if info.is_empty():
		# Standing (or no clip): face where the chest faces, hips where
		# they are.
		local_hips = skel_to_player * (_rest_hips())
		local_line = skel_to_player.basis * PhysicsRagdoll.SKELETON_FORWARD
		world_line = _ragdoll.front_of("Chest")
		state = &""
	else:
		local_hips = skel_to_player * (info.hips_position as Vector3)
		local_line = skel_to_player.basis * (info.hips_up as Vector3)
		world_line = chest - hips
	local_line.y = 0.0
	world_line.y = 0.0
	# The yaw that turns the clip's line (player-local) onto the ragdoll's.
	var yaw := _player.rotation.y
	if local_line.length_squared() > 1e-6 and world_line.length_squared() > 1e-6:
		yaw = local_line.normalized().signed_angle_to(world_line.normalized(), Vector3.UP)
	var basis := Basis(Vector3.UP, yaw)
	var offset := basis * local_hips
	var origin := Vector3(hips.x - offset.x, _player.global_position.y, hips.z - offset.z)

	_getup_state = state
	last_landing = {
		"hips": hips,
		"down": down,
		"face_down": face_down,
		"state": state,
		"origin": origin,
		"yaw": yaw,
		"time": _time,
		# The clip starts now and the blend rides its first moments, so the
		# player is back when the clip ends.
		"stun": maxf(float(info.get("remaining", 0.0)), Tuning.TACKLE_RAGDOLL_GETUP_BLEND),
	}
	# Duck-typed so the lab can drive one of these without a PlayerController.
	if _player.has_method(&"on_ragdoll_getup"):
		_player.call(&"on_ragdoll_getup", origin, yaw, float(last_landing.stun))
	if state != &"":
		_animation.play_getup(state)
	elif _animation != null:
		_animation.play_locomotion()
	_blend = 0.0
	if own_blend:
		# From here the bones are written by apply_handback(), not the simulator.
		_ragdoll.simulator.influence = 0.0
	_phase = Phase.GETTING_UP


## Eased, not linear: a straight ramp starts and stops the hand-over at full
## rate, so the body visibly jerks into motion at the start of the get-up and
## lands on the clip with a kink at the end.
func _step_getting_up(delta: float) -> void:
	_blend += delta
	var t := clampf(_blend / Tuning.TACKLE_RAGDOLL_GETUP_BLEND, 0.0, 1.0)
	if not Tuning.RAGDOLL_GETUP_OWN_BLEND:
		_ragdoll.simulator.influence = 1.0 - smoothstep(0.0, 1.0, t)
	if t >= 1.0:
		cancel()


## The pose on screen when the fall ends, kept for apply_handback(): each
## bone's local pose as the simulator was showing it (a body's bone is where its
## body is, the rest follow the animation), and the hips' world transform. Call
## BEFORE the player is moved for the get-up, while the skeleton is still in the
## frame the bodies were drawn in. Bones come parent before child.
func _snapshot_handback() -> void:
	_handback.clear()
	_handback_rel.clear()
	var skeleton := _rig.skeleton()
	var to_skeleton := skeleton.global_transform.affine_inverse()
	var global_pose := {}
	for i in skeleton.get_bone_count():
		var parent := skeleton.get_bone_parent(i)
		var body: PhysicalBone3D = _ragdoll.bodies.get(skeleton.get_bone_name(i))
		var local: Transform3D
		var global: Transform3D
		if body != null:
			global = to_skeleton * (body.global_transform * body.body_offset.affine_inverse())
			local = (global_pose[parent] as Transform3D).affine_inverse() * global if parent >= 0 else global
		else:
			local = skeleton.get_bone_pose(i)
			global = (global_pose[parent] as Transform3D) * local if parent >= 0 else local
		global_pose[i] = global
		_handback[i] = local
	_handback_hips = skeleton.find_bone("Hips")
	_handback_hips_world = skeleton.global_transform * (global_pose[_handback_hips] as Transform3D)


## GETTING_UP's blend, written over the bones every frame (PlayerAnimation calls
## it after its own passes, where the simulator used to sit): each bone eases
## from the pose it was drawn with when the fall ended to the get-up clip, by the
## same smoothstep over TACKLE_RAGDOLL_GETUP_BLEND the simulator's influence ramp
## used.
##
## The ramp can't be used because of the player move in _begin_getup. The
## simulator keeps the sleeping bodies' pose relative to the skeleton and only
## refreshes it when a body wakes, so moving the player carried the whole lying
## body with it for the blend (or until a body woke): 0.5 m and up to 178 degrees
## in the one frame, measured on all three builds. Here only the hips are tied to
## the world (re-expressed in the skeleton's new frame); every other bone is
## relative to its parent, so the pose stays where the body lay.
func apply_handback() -> void:
	if _phase != Phase.GETTING_UP or _handback.is_empty():
		return
	var weight := 1.0 - smoothstep(0.0, 1.0, clampf(_blend / Tuning.TACKLE_RAGDOLL_GETUP_BLEND, 0.0, 1.0))
	if weight <= 0.0:
		return
	var skeleton := _rig.skeleton()
	for i: int in _handback:
		var from: Transform3D = _handback[i]
		if i == _handback_hips:
			var in_skeleton := skeleton.global_transform.affine_inverse() * _handback_hips_world
			var parent := skeleton.get_bone_parent(i)
			from = skeleton.get_bone_global_pose(parent).affine_inverse() * in_skeleton if parent >= 0 else in_skeleton
			# Only the hips' position is written. It is the one position any clip keys,
			# so the tree rewrites it every frame; the tree never writes the others, so
			# whatever is put there stays for good. The first version wrote them all and
			# left the bodies' joint slack in the skeleton (8-37 mm per bone, measured
			# 40 frames later), a bone-length error that never went away.
			skeleton.set_bone_pose_position(i, skeleton.get_bone_pose_position(i).lerp(from.origin, weight))
		# Quaternion.slerp takes the short way round every frame, so a limb that
		# lay almost opposite the clip's pose (a leg folded up against one
		# straightened out) flips sides in a single frame when the clip moves it
		# past the half-turn: 126 degrees in one frame on Build 6, measured. Keep
		# the way round the first frame picked instead.
		var clip := skeleton.get_bone_pose_rotation(i)
		var rel := clip.inverse() * from.basis.orthonormalized().get_rotation_quaternion()
		if _handback_rel.has(i):
			if rel.dot(_handback_rel[i] as Quaternion) < 0.0:
				rel = -rel
		elif rel.w < 0.0:
			rel = -rel
		_handback_rel[i] = rel
		var axis := Vector3(rel.x, rel.y, rel.z)
		if axis.length_squared() > 1e-10:
			var turn := 2.0 * acos(clampf(rel.w, -1.0, 1.0))
			clip = clip * Quaternion(axis.normalized(), turn * weight)
		skeleton.set_bone_pose_rotation(i, clip)


func _start_reacting() -> void:
	_fit_hinges()
	_ragdoll.track_pose = true
	_ragdoll.capture_target_pose()
	# The trunk starts at the velocity the body had before the contact
	# ("velocity"), not the capsule's after it: when the legs are stopped or
	# turned by the collision, the trunk carries on by its own momentum and
	# lurches over them until the follow brings it back. That's the inertial
	# half of the knock, and it's free; the push is only the other body's
	# contact on the chest.
	_ragdoll.carry_velocity = _reaction.get("velocity", _player.velocity)
	_apply_reaction_tone(0.0)
	_set_arms_loose(bool(_reaction.get("arms", true)))
	_ragdoll.start_partial(PhysicsRagdoll.UPPER_BODY)
	_push = (_reaction.get("impulse", Vector3.ZERO) as Vector3) / Tuning.CONTACT_REACT_PUSH_DURATION
	_push_left = Tuning.CONTACT_REACT_PUSH_DURATION if _push != Vector3.ZERO else 0.0
	_react_time = 0.0
	_react_blend = 0.0
	steps_taken = 0
	_step_left = 0.0
	_step_took = 0.0
	_phase = Phase.REACTING


## A carrier's arms hold the ball on full-strength motors, following the
## carry pose on the chest (see PhysicsRagdoll.TRUNK for why they're
## simulated at all); anyone else's hang on the floor motors.
func _set_arms_loose(loose: bool) -> void:
	_ragdoll.arm_motor_floor = PhysicsRagdoll.ARM_MOTOR_FLOOR if loose else 1.0
	_ragdoll.arm_follow = PhysicsRagdoll.ARM_FOLLOW if loose else Tuning.CONTACT_REACT_FOLLOW * 2.0


## Tone climbs from the hit's back to full over CONTACT_REACT_RECOVER,
## eased, and sets both the follow and the joint motors.
func _apply_reaction_tone(t: float) -> void:
	var hit_tone := clampf(float(_reaction.get("tone", 1.0)), 0.0, 1.0)
	var tone := lerpf(hit_tone, 1.0, smoothstep(0.0, Tuning.CONTACT_REACT_RECOVER, t))
	if _hold_tone >= 0.0:
		tone = minf(tone, _hold_tone)
	_ragdoll.follow = Tuning.CONTACT_REACT_FOLLOW * tone
	_ragdoll.strength = Tuning.CONTACT_REACT_MOTOR * tone
	_ragdoll.muscle_tone = tone


## See the header's REACTING.
func _step_reacting(delta: float) -> void:
	# A stoppage moved the player: the posed hips went with them, and the
	# trunk mustn't be dragged after them through the joint.
	if _ragdoll.body(&"Chest").global_position.distance_to(
			_ragdoll.animated_transform(&"Chest").origin) > TELEPORT_DISTANCE * 0.25:
		cancel()
		return
	_react_time += delta
	# Stepped after the player's move (PlayerController), so the animated
	# pose is already where it'll be when physics steps: nothing to lead by.
	_ragdoll.carry_velocity = Vector3.ZERO
	_apply_reaction_tone(_react_time)
	# The ball can change hands mid-knock (a contested mark spills off one
	# body into the other's arms). Duck-typed, as on_ragdoll_getup is.
	if _player.has_method(&"is_carrying"):
		_set_arms_loose(not bool(_player.call(&"is_carrying")))
	if _push_left > 0.0:
		var dt := minf(delta, _push_left)
		var bone: StringName = _reaction.get("bone", &"Chest")
		var pb := _ragdoll.body(bone)
		if pb != null:
			_ragdoll.apply_impact_at(bone, _push * dt,
				pb.global_position + (_reaction.get("contact_offset", Vector3.ZERO) as Vector3))
		_push_left -= dt
	_ragdoll.step(delta)
	_maybe_step(delta)
	if _should_stagger():
		_stagger()
		return
	if _react_time < Tuning.CONTACT_REACT_TIME:
		return
	if _react_blend == 0.0:
		_hand_back_lean()
	_react_blend += delta
	var t := clampf(_react_blend / Tuning.CONTACT_REACT_BLEND_OUT, 0.0, 1.0)
	_ragdoll.simulator.influence = 1.0 - smoothstep(0.0, 1.0, t)
	if t >= 1.0:
		cancel()


## A recovery step (Tuning.MUSCLE_STEPS, muscle models): the knock has
## carried the centre of mass past what the feet hold where they stand
## (`stance`), so the player steps with it, at most MUSCLE_STEP_COUNT times.
## A step lasts MUSCLE_STEP_TIME, the foot in the air: everything the trunk
## hands the legs over that time, up to one step's reach, goes back to the
## whole body, the capsule moving off with it (PlayerController.
## on_recovery_step) and the trunk with the capsule (PhysicsRagdoll.
## take_step). A step triggered on the first tick over the stance took only
## that tick's few N·s (the push lands over several), so it moved the player
## 1 cm. What's left past one more step is the stagger's (_should_stagger).
## Not in a held-up wrestle or for a knock a tackle gave: those bodies are
## the tackle's to move.
func _maybe_step(delta: float) -> void:
	if not Tuning.MUSCLE_STEPS or _ragdoll.muscles == null or _hold_tone >= 0.0 \
			or not bool(_reaction.get("stagger", true)):
		return
	if not Tuning.MUSCLE_STEP_CARRIERS and _player.has_method(&"is_carrying") \
			and bool(_player.call(&"is_carrying")):
		return
	if not _player.has_method(&"on_recovery_step"):
		return
	var o := _ragdoll.partial_overload()
	if o.is_empty():
		return
	if _step_left > 0.0:
		_step_left -= delta
	elif steps_taken < Tuning.MUSCLE_STEP_COUNT and float(o.excursion) > float(o.stance):
		steps_taken += 1
		_step_left = Tuning.MUSCLE_STEP_TIME
		_step_took = 0.0
	else:
		return
	var per_metre := float(o.mass) * float(o.w0)
	var room := (float(o.reach) - _step_took) * per_metre
	var momentum: Vector3 = o.momentum
	momentum.y = 0.0
	if room <= 0.0 or momentum.length_squared() < 1e-6:
		return
	var carried := momentum.limit_length(room)
	_step_took += carried.length() / per_metre
	_player.call(&"on_recovery_step", _ragdoll.take_step(carried))


## A knock the legs can't take (muscle models, Tuning.MUSCLE_STAGGER): the
## ledger in PhysicsRagdoll ("Muscles and the bounded balance") says the
## trunk has passed the animated legs more momentum than real ones could put
## through the turf, by more than the locomotion's own steps take up. Never
## for a ball carrier unless MUSCLE_STAGGER_CARRIERS, nor in a held-up
## wrestle (sustain), nor for a knock the tackle itself gave (hit "stagger"
## false, PlayerController.take_knock): those outcomes are the tackle's.
func _should_stagger() -> bool:
	if not Tuning.MUSCLE_STAGGER or _ragdoll.muscles == null or _hold_tone >= 0.0 \
			or not bool(_reaction.get("stagger", true)):
		return false
	if not Tuning.MUSCLE_STAGGER_CARRIERS and _player.has_method(&"is_carrying") \
			and bool(_player.call(&"is_carrying")):
		return false
	var o := _ragdoll.partial_overload()
	return not o.is_empty() and float(o.excursion) > float(o.limit)


## The knock becomes a whole-body stagger: a ragdoll at the tone the reaction
## had, on the bounded balance, starting from the trunk where the knock put
## it and with the momentum the animated legs held handed back to the whole
## body. From there it is a fall like a tackle's: it holds and hands back to
## locomotion, or goes down and gets up. The rest of the knock's push comes
## with it. The player is told (on_ragdoll_staggered) so whatever they were
## doing stops, as a tackle's begin() does.
func _stagger() -> void:
	var o := _ragdoll.partial_overload()
	var tone := clampf(_ragdoll.muscle_tone, 0.0, 1.0)
	var flat_velocity := Vector3(_player.velocity.x, 0.0, _player.velocity.z)
	_hit = {"strength": tone, "velocity": flat_velocity, "track": false,
		"impulse": _push * _push_left, "bone": _reaction.get("bone", &"Chest"),
		"contact_offset": _reaction.get("contact_offset", Vector3.ZERO), "body_share": 0.0,
		"mass_kg": _mass_kg, "stagger": true, "excursion": o.excursion}
	last_hit = _hit
	last_landing = {}
	_hold_tone = -1.0
	_react_blend = 0.0
	_ragdoll.simulator.influence = 1.0
	_ragdoll.track_pose = false
	# The knees and ankles onto their hinges first, as _go_rigid does: a step's
	# clip turns the feet off the ankle's axis, and the joint snapped both
	# round at 40 rad/s on the first tick (measured).
	_fit_hinges()
	_ragdoll.capture_target_pose()
	_ragdoll.strength = tone
	_ragdoll.support_share = PhysicsRagdoll.SUPPORT_SHARE
	_ragdoll.tilt_from_feet = false
	_ragdoll.follow = 0.0
	_ragdoll.promote(flat_velocity, (o.momentum as Vector3) / _ragdoll.total_mass(), {})
	_push = _hit.impulse / Tuning.TACKLE_RAGDOLL_PUSH_DURATION
	_push_left = Tuning.TACKLE_RAGDOLL_PUSH_DURATION if _push != Vector3.ZERO else 0.0
	_time = 0.0
	_phase = Phase.FALLING
	if _animation != null:
		_animation.ragdoll_active = true
	if _player.has_method(&"on_ragdoll_staggered"):
		_player.call(&"on_ragdoll_staggered")


## Holds a running reaction open at no more than `tone` for as long as it's
## called every tick (a held-up wrestle): the trunk stays on physics past
## CONTACT_REACT_TIME. release() lets it recover and hand back as usual.
func sustain(tone: float) -> void:
	if _phase != Phase.REACTING:
		return
	_hold_tone = clampf(tone, 0.0, 1.0)
	_react_time = minf(_react_time, Tuning.CONTACT_REACT_RECOVER)
	_react_blend = 0.0
	_ragdoll.simulator.influence = 1.0


## Ends sustain(): tone climbs from where it was held, then the usual
## hand-back.
func release() -> void:
	if _hold_tone < 0.0:
		return
	if _phase == Phase.REACTING:
		_reaction.tone = minf(_hold_tone, reaction_tone())
		_react_time = 0.0
	_hold_tone = -1.0


## A steady contact on a reacting trunk, this tick's worth (N·s, world), on
## the chest `offset` from its centre: the force between two wrestling
## bodies, which a one-off knock's push can't carry.
func press(impulse: Vector3, offset: Vector3) -> void:
	if _phase != Phase.REACTING or impulse.length_squared() < 1e-8:
		return
	_ragdoll.apply_impact_at(&"Chest", impulse, _ragdoll.body(&"Chest").global_position + offset)


## The hand-back starts from the body's own lean, not upright: whatever tilt
## the trunk still has off the animation becomes the animation's own sway
## (PlayerAnimation.adopt_lean), which settles it from there, so physics
## fades into a pose that's already where the body is.
func _hand_back_lean() -> void:
	if _animation == null:
		return
	var up := _ragdoll.pose_offset(&"Chest").basis.orthonormalized() * Vector3.UP
	var basis := _player.global_basis.orthonormalized()
	_animation.adopt_lean(Vector2(rad_to_deg(asin(clampf(up.dot(basis.x), -1.0, 1.0))),
		rad_to_deg(asin(clampf(up.dot(-basis.z), -1.0, 1.0)))))


## For checks: the reaction's tone right now (1 = none lost), or -1 when
## none is running.
func reaction_tone() -> float:
	if _phase != Phase.REACTING:
		return -1.0
	return _ragdoll.follow / maxf(Tuning.CONTACT_REACT_FOLLOW, 0.0001)


func _rest_mass() -> float:
	var m := 0.0
	for spec: Dictionary in PhysicsRagdoll.BODIES:
		m += float(spec.mass)
	return m


func _rest_hips() -> Vector3:
	var skeleton := _rig.skeleton()
	return skeleton.get_bone_global_rest(skeleton.find_bone(&"Hips")).origin
