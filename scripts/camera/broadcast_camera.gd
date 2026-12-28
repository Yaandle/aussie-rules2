class_name BroadcastCamera
extends Node3D

## Dynamic third-person broadcast rig (design doc §6).
##
## Same focus-follow idea Prototype 1's HeroCamera had — a point of
## interest, smoothed, with a zoom that reacts to the moment — rebuilt as
## a real 3D rig: a yaw/pitch gimbal on a SpringArm3D so the camera
## climbs over obstructions instead of clipping through them, with
## look-ahead into the direction of travel and an FOV that opens up as
## the player winds up.
##
## The focus point is not simply the player. Once the ball is properly in
## the air it pulls the focus toward itself, in proportion to how far it
## has gone — so a long kick is framed as a long kick rather than as the
## back of a jumper. That is the "follows the ball/play focus point" line
## in §6, in the smallest honest form it can take before there is a
## second team to have a play focus between.

## 2026-11-25, "a camera the player never notices" (CHASE only): the rig
## now drives itself. When the player isn't looking around it swings in
## behind where they're running, and toward where a kick in the air will
## come down, on a critically damped spring (no snaps, no wobble); a look
## on the right stick or mouse takes over at once, and CAM_AUTO_RETURN_DELAY
## after letting go the automatic view eases back in. The focus is a damped
## spring on a smoothed velocity, so steps, tackles and jumps don't shake
## it. The arm no longer snaps in for anything between the lens and the
## player (posts, fences, players pass through the shot); it only keeps the
## lens out of solid things and out from behind big scenery, easing in fast
## and out slowly. While the automatic swing is turning the view and the
## move stick is held steady, the stick's frame follows the view slowly
## (steer_forward), so a run bends gently with the camera instead of curling
## at its speed or staying on the old line.

## 2026-12-17, "the camera does the work" (Tuning.CAM_AUTO_TARGET, the
## playtest: "in 3rd person I'm always turning the camera with the right
## stick"): the automatic view now aims at something, with the player in line
## between the lens and it. With the ball: the goal mouth he attacks, so the
## view drifts round to the goals. Otherwise (defence, a loose ball, a
## teammate's ball): the ball, or where it comes down while it's in the air,
## so the play stays in view. Standing or walking too, back 0.5 s after a
## look, a 90 degree change settled in under a second (_auto_view_target). The
## run heading is only the fallback when the ball is right on top of him, where
## its bearing jumps about. A "leash" adds yaw from the run across the view
## (the orbit-camera trick), but only ever toward the target, so it helps the
## swing and never fights it. Kick aim, the set shot, the ruck, the switch
## swing and dialogue framing are untouched: they return before this runs.

## CHASE is the rig described above — this is Full Game's "3rd Person"
## option. FULL_SIDE is a real broadcast full-ground rig: mounted outside
## the boundary and elevated, panning to track play rather than orbiting
## behind one player — offered as a Full Game settings option
## (Settings.full_game_camera_mode) alongside it, not a replacement for it.
## See _update_full_side().
enum Mode { CHASE, FULL_SIDE }

@export var distance := Tuning.CAM_DISTANCE

## What the rig frames. Set by whoever owns the scene.
var target: Node3D = null
var ball: Ball = null
var mode: Mode = Mode.CHASE

## User-adjustable zoom multiplier (Settings.camera_zoom) — see Tuning.
## CAM_ZOOM_MIN's own comment for what this does in each mode. Re-applies
## the CHASE spring-arm length immediately on change; FULL_SIDE reads it
## fresh every frame in _update_full_side() already, so nothing extra is
## needed there.
var zoom := Tuning.CAM_ZOOM_DEFAULT:
	set(value):
		zoom = clampf(value, Tuning.CAM_ZOOM_MIN, Tuning.CAM_ZOOM_MAX)
		if is_instance_valid(_arm):
			_arm.spring_length = _chase_arm()
			_arm_len = _arm.spring_length

## User-adjustable camera angle (Settings.camera_angle), 1.0 = the camera as it
## was. CHASE: the default look-down pitch is CAM_PITCH_DEFAULT x angle (the
## lens swings up over the player on the same arm), and the automatic view
## settles back to that pitch. FULL_SIDE: the mount height is CAM_FULL_SIDE_
## HEIGHT x angle (never under CAM_FULL_SIDE_ANGLE_MIN, below which the lens is
## inside the scenery), so the lens sits lower or higher on the same side line.
## A change takes the view there at once (smoothed by the usual rotate rate).
var angle := Tuning.CAM_ANGLE_DEFAULT:
	set(value):
		angle = clampf(value, Tuning.CAM_ANGLE_MIN, Tuning.CAM_ANGLE_MAX)
		_pitch = _default_pitch()

@onready var _yaw_pivot: Node3D = $Yaw
@onready var _pitch_pivot: Node3D = $Yaw/Pitch
@onready var _arm: SpringArm3D = $Yaw/Pitch/SpringArm3D
@onready var _camera: Camera3D = $Yaw/Pitch/SpringArm3D/Camera3D

var _yaw := 0.0
var _pitch := deg_to_rad(Tuning.CAM_PITCH_DEFAULT)
var _focus := Vector3.ZERO
var _ball_weight := 0.0
var _punch := 0.0

## Counts down from CAM_SWITCH_PAN_DURATION after switch_target() — while
## positive, _update_rotation() eases yaw/pitch toward the new target's
## facing instead of reading stick/mouse input. See switch_target().
var _switch_timer := 0.0
## True while the side-on ruck framing was in force last frame, so the frame it
## ends we start the same swing round behind the player a switch does
## (playtest 2026-12-07: after the tap the view stayed side-on).
var _was_ruck_framing := false

## Set by FullGame while the switch button is held (pre-Day-5 W3): the right
## stick then picks a teammate to switch to, so CHASE stops orbiting on it
## (mouse look is drained, not banked) until the button comes back up.
var hold_look := false

## Training-coach two-shot (see Tuning's "Training coaches" section): a
## fixed side-on framing of two parties instead of the follow-cam's spring
## arm behind one target, entered/exited explicitly rather than falling
## out of the normal focus/rotation update.
var _dialogue_left: Node3D = null
var _dialogue_right: Node3D = null

## A short, intentional move from the match view to the normal behind-player
## kick view. It does not own aiming or ball flight: once it lands, the
## existing chase camera and PlayerController kick stance take over.
var _goal_kick_sweep := 0.0
var _goal_kick_start_yaw := 0.0
var _goal_kick_start_pitch := 0.0
var _goal_kick_saved_mode: Mode = Mode.CHASE
var _goal_kick_active := false

## The automatic view (see the header). Seconds since the last manual look;
## how far the automatic swing is blended in (0-1); its yaw speed, rad/s.
var _look_idle := 99.0
var _auto := 1.0
var _yaw_vel := 0.0
## Seconds the player has kept running at the lens (CAM_AUTO_TURN_AROUND_TIME).
var _toward_time := 0.0
## True on a frame the automatic swing turned the view (steer_forward).
var _auto_driving := false
## The target-seeking view (_auto_view_target): the aim, eased onto the
## target's bearing; whether it's aiming at the goals (the player has the
## ball), and how long the carry state has disagreed with that (the hold that
## stops a contest's back-and-forth swinging the view to and fro).
var _aim_yaw := 0.0
var _aim_goals := false
var _aim_flip := 0.0
## The target's ground velocity, low-passed: what the look-ahead, the swing
## and the sprint FOV read, so a stutter step doesn't move the camera.
var _vel_smooth := Vector3.ZERO
var _focus_vel := Vector3.ZERO
## The arm length before scenery is accounted for (zoom, ruck pull-back).
var _arm_len := -1.0
## The ground's big scenery (trees, stands, sheds) as boxes, from the
## Field once (CameraOccluders, shared with the highlight cameras).
var _occluders: CameraOccluders = null
var _occluders_looked := false
var _probe: PhysicsShapeQueryParameters3D
## The move stick's frame of reference (steer_forward): the camera's yaw,
## followed slowly (CAM_STEER_*) while the stick doesn't turn.
var _steer_yaw := 0.0
var _steer_move := Vector2.ZERO
## The switch swing's destination frame has been taken (see _update_steer).
var _steer_swing_latched := false
## The switch swing and the ruck framing ease the view on a critically damped spring
## (_spring_view) so they start from rest: the exponential ease they used had its
## top speed on the first frame (a 14/s switch ease turned the view 38 degrees in
## the one frame on a 180 degree swing; the ruck's 8 per frame, 2026-12-23
## chase_camera_audit SHAKE lines). Their speeds, and whether this frame used them.
var _ease_yaw_vel := 0.0
var _ease_pitch_vel := 0.0
var _easing_view := false
var _was_easing := false
## The automatic swing's yaw speed as the frame began: an ease that takes over from a
## swing in motion starts at that speed, not from a dead stop.
var _yaw_vel_in := 0.0
## True on a frame the player is turning the view himself (right stick or mouse):
## the move stick's frame follows it at once, not at CAM_STEER_CATCHUP_RATE.
var _looking_now := false
## A switch to a nearby player glides there (CAM_SWITCH_GLIDE_*) instead
## of cutting: the seconds of quick focus spring left.
var _glide_timer := 0.0
## FULL_SIDE's point of play, on its own spring (CAM_FULL_SIDE_SMOOTH_TIME);
## INF until the mode first runs.
var _side_focus := Vector3.INF
var _side_focus_vel := Vector3.ZERO


## The CHASE look-down pitch at the current angle, radians.
func _default_pitch() -> float:
	return deg_to_rad(Tuning.CAM_PITCH_DEFAULT * angle)


## CHASE's spring-arm length at the current zoom, never under
## CAM_CHASE_MIN_ARM.
func _chase_arm() -> float:
	return maxf(distance / zoom, Tuning.CAM_CHASE_MIN_ARM)


func _ready() -> void:
	_arm.spring_length = _chase_arm()
	_arm_len = _arm.spring_length
	# The arm's own collision snapped the lens in front of anything on the
	# world layer between it and the player, a goal post included, for one
	# frame at a time. _update_arm_length does it now (see the header).
	_arm.collision_mask = 0
	_probe = PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = Tuning.CAM_COLLISION_RADIUS
	_probe.shape = sphere
	_probe.collision_mask = 1
	_camera.fov = Tuning.CAM_FOV_BASE
	recenter()


func _process(delta: float) -> void:
	if not is_instance_valid(target):
		return
	_switch_timer = maxf(0.0, _switch_timer - delta)
	_auto_driving = false
	_looking_now = false
	_easing_view = false
	if target is CharacterBody3D:
		var v := (target as CharacterBody3D).velocity
		_vel_smooth = _vel_smooth.lerp(Vector3(v.x, 0.0, v.z), 1.0 - exp(-Tuning.CAM_VEL_SMOOTH_RATE * delta))
	# Safety net for the set-shot override: it only makes sense while its
	# target is still lining the kick up. PlayerController hands it back on
	# every path it knows about, but a full-team focus switch nulls the old
	# player's camera_rig, and one missed exit used to leave the rig on
	# Chase until something else recentred it (playtest: stuck behind the
	# player until the next throw-in).
	if _in_goal_shot_override and not _is_target_aiming():
		exit_goal_set_shot()
	if is_instance_valid(_dialogue_left) and is_instance_valid(_dialogue_right):
		_update_dialogue_framing(delta)
	elif _in_goal_shot_override:
		# Same cinematic pan switch_target() uses to ease behind a new
		# target's own facing — called directly rather than through
		# _update_rotation() because that path's very first line is
		# `if _is_target_aiming(): return`, and goal_set_shot already set
		# is_kick_aiming() true the same frame enter_goal_set_shot() ran,
		# so the normal route never even started the pan (user report: ends
		# up "side on", still aimed wherever FULL_SIDE last left it, not
		# swung round behind the player). Kept running every frame the
		# override is active, not just while _switch_timer is still
		# counting down, so the camera keeps tracking the player's facing
		# live as it turns to the goal, the same way is_kick_aiming() being
		# true would otherwise have frozen it from doing.
		_ease_toward_switch_target(delta)
		_update_focus(delta)
		_update_fov(delta)
	elif _goal_kick_sweep > 0.0:
		_update_goal_kick_sweep(delta)
	elif mode == Mode.FULL_SIDE:
		_update_full_side(delta)
	else:
		_update_rotation(delta)
		_update_focus(delta)
		_update_fov(delta)
		_update_arm_length(delta)
	_clamp_camera_height()
	if not _easing_view:
		_ease_yaw_vel = 0.0
		_ease_pitch_vel = 0.0
	_was_easing = _easing_view
	_update_steer(delta)


## Switches the rig's behaviour. Safe to call at any time, including
## mid-match — the target mode's own update function fully repositions
## the rig on its very next _process(), so there is nothing to hand off
## explicitly between modes beyond what recenter() already resets.
func set_mode(new_mode: Mode) -> void:
	if mode == new_mode:
		return
	mode = new_mode
	_side_focus = Vector3.INF
	if mode == Mode.FULL_SIDE:
		# The rig's wing of the ground loses the trees between it and the
		# fence (OvalEnvironment.clear_broadcast_side).
		get_tree().call_group(OvalEnvironment.GROUP, &"clear_broadcast_side")
	recenter()


## The SpringArm3D's own shapecast keeps the camera from clipping through
## geometry *in front of* it, but nothing stops a steep upward-look pitch
## from swinging the lens *below* the ground plane behind/under the rig —
## concretely, CAM_PITCH_MAX combined with the arm's length and the focus
## point's chest-height offset can put the camera's own Y below zero, so
## the pitch itself was never the bug, just one of several inputs (pitch,
## dialogue's collapsed arm, a future mode) that can produce the same
## underground lens. Clamping the one thing that actually matters — the
## rendered lens height — after every mode's update runs is robust to all
## of them at once, rather than re-deriving a safe bound for each. Pushes
## the whole rig up by the shortfall rather than editing the camera's own
## local transform directly, so yaw/pitch/arm framing stays exactly as
## each mode computed it, just translated clear of the ground.
const MIN_CAMERA_HEIGHT := 0.4   # m

func _clamp_camera_height() -> void:
	var shortfall := MIN_CAMERA_HEIGHT - _camera.global_position.y
	if shortfall > 0.0:
		global_position.y += shortfall


## Side-on two-shot of `left` and `right` (design brief: coach on one side,
## player on the other, a chat bubble's worth of space between them) —
## called by kick_to_kick.gd when a coach conversation starts.
func enter_dialogue(left: Node3D, right: Node3D) -> void:
	_dialogue_left = left
	_dialogue_right = right


## Drops straight back to the normal follow-cam behind `target` — the
## brief's "pans the camera back out behind the player" is just this: stop
## framing the conversation and recentre on the player like any other time
## the rig snaps back to them.
func exit_dialogue() -> void:
	_dialogue_left = null
	_dialogue_right = null
	recenter()


## Snap the view round to look where the player is looking, and drop the
## focus straight back onto them — "camera, get back on me".
func recenter() -> void:
	_steer_resync()
	if not is_instance_valid(target):
		return
	var forward := -target.global_transform.basis.z
	_yaw = atan2(-forward.x, -forward.z)
	_pitch = _default_pitch()
	_ball_weight = 0.0
	_yaw_vel = 0.0
	_focus_vel = Vector3.ZERO
	_look_idle = 99.0
	_auto = 1.0
	_focus = _target_focus()
	global_position = _focus
	_yaw_pivot.rotation.y = _yaw
	_pitch_pivot.rotation.x = _pitch
	# Undoes the dialogue framing's collapsed arm/tightened FOV, if either
	# was left mid-lerp — recenter() is the one path every camera state
	# funnels back through (exit_dialogue included), so it's the one place
	# that has to restore both rather than just rotation/focus.
	_arm.spring_length = _chase_arm()
	_arm_len = _arm.spring_length
	_camera.fov = Tuning.CAM_FOV_BASE


## Moves the rig onto `new_target` for the human-controlled-player switch.
##
## Was a soft yaw-only ease with position left to _update_focus()'s own
## lerp — playtest: on the chase cam that barely read as a switch at all,
## the view just drifted. Now the focus position snaps straight onto the
## new player and yaw/pitch reorient behind them over a short brisk window
## (CAM_SWITCH_PAN_DURATION at CAM_SWITCH_YAW_RATE), so the cut is
## unmistakable while keeping a beat of motion rather than a single-frame
## teleport. FULL_SIDE recomputes its own rig position from `target` every
## frame, so setting `target` here is all that mode needs.
func switch_target(new_target: Node3D) -> void:
	_steer_resync()
	target = new_target
	_ball_weight = 0.0
	if mode == Mode.FULL_SIDE:
		# FULL_SIDE already recomputes the rig's own position from `target`
		# every frame via its own slow pan (_update_full_side,
		# CAM_FULL_SIDE_FOLLOW_RATE) — nothing to snap here. Doing the
		# CHASE snap below instead yanked global_position down to the new
		# target's own position (player height, right next to them), which
		# _update_full_side then had to visibly pan back out from on the
		# very next frames — playtest report: "switches to player quickly
		# then zooms out". Just retargeting and letting the existing pan
		# carry the transition is the smooth/subtle version asked for.
		return
	_yaw_vel = 0.0
	_switch_timer = Tuning.CAM_SWITCH_PAN_DURATION
	_vel_smooth = Vector3.ZERO
	var goal := _target_focus()
	if _focus.distance_to(goal) <= Tuning.CAM_SWITCH_GLIDE_MAX_DIST:
		# 2026-11-26: a quick glide reads as a switch without the jump cut
		# (auto-switches made the cut frequent). Far switches still cut.
		_glide_timer = Tuning.CAM_SWITCH_GLIDE_TIME
		return
	_focus = goal
	_focus_vel = Vector3.ZERO
	global_position = _focus


## A transient FOV nudge on a key moment — §6's "tightens on contests and
## goals". Negative tightens.
func punch(amount: float) -> void:
	_punch += amount


## True while a set shot for goal has temporarily borrowed the normal
## behind-the-player Chase framing from FULL_SIDE — see enter_goal_set_
## shot()/exit_goal_set_shot(), called by PlayerController._update_charge.
## Lining up a kick on the full-ground broadcast rig reads as "which end
## is play at", not "exactly where is my body aimed" — a set shot wants
## the same over-the-shoulder view Chase already gives, just borrowed for
## the moment rather than requiring that setting.
var _goal_shot_prev_mode := Mode.CHASE
var _in_goal_shot_override := false


## No-op (and safe to call every frame a human brain presses goal_set_shot)
## unless currently on FULL_SIDE — a player already on Chase is already
## behind-the-player, nothing to borrow. Pans in over CAM_SWITCH_PAN_
## DURATION, the same cinematic sweep switch_target() uses, rather than
## cutting straight there.
##
## On CHASE too (2026-10-24 playtest, 3rd person: "the aim is off, I
## couldn't line it up with goals... front on works better"): Chase freezes
## its rotation while the target aims, so a set shot taken with the camera
## off to the side stayed side-on for the whole routine. The override now
## swings in behind the kicker on either mode; on CHASE there's no mode
## to borrow, just the same follow-the-facing ease.
func enter_goal_set_shot() -> void:
	if _in_goal_shot_override or not is_instance_valid(target):
		return
	_in_goal_shot_override = true
	_goal_shot_prev_mode = mode
	if mode == Mode.FULL_SIDE:
		mode = Mode.CHASE
		_focus = _target_focus()
		global_position = _focus
	_switch_timer = Tuning.CAM_SWITCH_PAN_DURATION


## Hands FULL_SIDE back once the set shot is fired, cancelled, or the ball
## is lost — see PlayerController._update_charge, every path that clears
## _goal_set_shot_locked calls this alongside it. recenter() snapping back
## is deliberate here, unlike the pan in: a kick has just been struck (or
## the chance lost), so cutting straight back to the broadcast wide shot to
## follow the ball reads as the director doing their job, not a glitch.
func exit_goal_set_shot() -> void:
	if not _in_goal_shot_override:
		return
	_in_goal_shot_override = false
	# Only FULL_SIDE needs the cut back out; a Chase camera is already
	# where it should be, behind the kicker.
	if _goal_shot_prev_mode == Mode.FULL_SIDE:
		mode = _goal_shot_prev_mode
		recenter()


func camera() -> Camera3D:
	return _camera


func begin_goal_kick() -> void:
	if not is_instance_valid(target):
		return
	_goal_kick_saved_mode = mode
	_goal_kick_active = true
	_goal_kick_sweep = Tuning.GOAL_KICK_CAMERA_SWEEP_DURATION
	_goal_kick_start_yaw = _yaw_pivot.rotation.y
	_goal_kick_start_pitch = _pitch_pivot.rotation.x
	mode = Mode.CHASE
	_ball_weight = 0.0


func end_goal_kick() -> void:
	if not _goal_kick_active:
		return
	_goal_kick_active = false
	_goal_kick_sweep = 0.0
	set_mode(_goal_kick_saved_mode)


func _update_goal_kick_sweep(delta: float) -> void:
	_goal_kick_sweep = maxf(0.0, _goal_kick_sweep - delta)
	var progress := 1.0 - _goal_kick_sweep / Tuning.GOAL_KICK_CAMERA_SWEEP_DURATION
	progress = progress * progress * (3.0 - 2.0 * progress)
	var forward := -target.global_transform.basis.z
	var desired_yaw := atan2(-forward.x, -forward.z)
	_yaw = lerp_angle(_goal_kick_start_yaw, desired_yaw, progress)
	_pitch = lerpf(_goal_kick_start_pitch, _default_pitch(), progress)
	_yaw_pivot.rotation.y = _yaw
	_pitch_pivot.rotation.x = _pitch
	_focus = _focus.lerp(_target_focus(), progress)
	global_position = _focus
	_arm.spring_length = lerpf(_arm.spring_length, distance, progress)
	_camera.fov = lerpf(_camera.fov, Tuning.CAM_FOV_BASE, progress)


func _update_rotation(delta: float) -> void:
	_yaw_vel_in = _yaw_vel
	# While the player is in kick stance, the right stick/mouse drives kick
	# aim instead (PlayerController._update_kick_aim) — so the camera has
	# to stop consuming that input for the duration, not fight over it.
	# Holding last orientation is correct here: _update_focus/_update_fov
	# keep running unaffected, so the rig still tracks position and speed,
	# it just stops re-orienting from stick/mouse until aiming ends.
	if _is_target_aiming():
		_auto_idle()
		return

	# Ruck contest: the right stick aims the tap, so ease to the side-on
	# framing instead of reading it (see Tuning.CAM_RUCK_SIDE_*). Mouse look
	# is drained so it doesn't bank up and jump the view afterwards.
	if _is_target_ruck_contesting():
		InputManager.take_mouse_look()
		_auto_idle()
		_ease_toward_ruck_side(delta)
		_was_ruck_framing = true
		return
	if _was_ruck_framing:
		_was_ruck_framing = false
		_switch_timer = Tuning.CAM_SWITCH_PAN_DURATION

	if Input.is_action_just_pressed(&"camera_recenter"):
		recenter()
		return

	if hold_look:
		InputManager.take_mouse_look()
		_yaw_vel = 0.0
		return

	var stick := InputManager.get_look_vector()
	# LB held with the ball: the right stick is the juke and spin, not the
	# view (Tuning.JUKE_NEEDS_LB), so a flick doesn't swing the camera too.
	if Tuning.JUKE_NEEDS_LB and target is PlayerController and (target as PlayerController).is_carrying() \
			and Input.is_action_pressed(&"bump_stance"):
		stick = Vector2.ZERO
	var mouse := InputManager.take_mouse_look()
	var looking := stick.length() > 0.05 or mouse.length_squared() > 0.25

	# The swing round after a switch gives way to a look at once (playtest
	# 2026-11-26: "it locks a bit too much, sometimes I cannot move the
	# camera"; with auto-switching the swing came often).
	if _switch_timer > 0.0 and not looking:
		_auto_idle()
		_ease_toward_switch_target(delta)
		return
	if looking:
		_switch_timer = 0.0

	if looking:
		# The player is looking: theirs at once, the automatic view out.
		_looking_now = true
		_look_idle = 0.0
		_auto = 0.0
		_yaw_vel = 0.0
		_aim_yaw = _yaw
		_yaw -= stick.x * deg_to_rad(Tuning.CAM_YAW_SPEED) * delta + deg_to_rad(mouse.x)
		_pitch += stick.y * deg_to_rad(Tuning.CAM_PITCH_SPEED) * delta - deg_to_rad(mouse.y)
	else:
		_look_idle += delta
		var return_delay := Tuning.CAM_AUTO_TARGET_RETURN_DELAY if Tuning.CAM_AUTO_TARGET \
			else Tuning.CAM_AUTO_RETURN_DELAY
		var blend_time := Tuning.CAM_AUTO_TARGET_BLEND_TIME if Tuning.CAM_AUTO_TARGET \
			else Tuning.CAM_AUTO_BLEND_TIME
		if _look_idle >= return_delay:
			_auto = minf(1.0, _auto + delta / blend_time)
		if Tuning.CAM_AUTO_TARGET:
			_auto_view_target(delta)
		else:
			_auto_view(delta)
	_pitch = clampf(_pitch,
		deg_to_rad(Tuning.CAM_PITCH_MIN), deg_to_rad(Tuning.CAM_PITCH_MAX))

	var rate := 1.0 - exp(-Tuning.CAM_ROTATE_RATE * delta)
	_yaw_pivot.rotation.y = lerp_angle(_yaw_pivot.rotation.y, _yaw, rate)
	_pitch_pivot.rotation.x = lerpf(_pitch_pivot.rotation.x, _pitch, rate)


## The switch_target() window's yaw/pitch tail — same lerp shape
## _update_rotation()'s own tail end uses, just easing toward the new
## target's facing (recenter()'s own formula for "behind them looking
## forward") instead of toward stick/mouse input, and at the slower,
## deliberately cinematic CAM_SWITCH_YAW_RATE rather than CAM_ROTATE_RATE.
## The automatic view: yaw on a critically damped spring toward where the
## play is going, pitch back to its default. Where it looks:
## - where the player is running, once they're moving properly
##   (CAM_AUTO_MIN_SPEED), harder the faster they go; not when they run at
##   the lens (past CAM_AUTO_BACKPEDAL_ANGLE): swinging 180° round a player
##   who turned back for a moment is the camera being noticed; after
##   CAM_AUTO_TURN_AROUND_TIME of it, though, they mean it, and it comes
##   round (AI-v-AI audit: players run up and back a lot);
## - where a ball in the air comes down, when that's CAM_AUTO_BALL_MIN_DIST
##   away, not behind the view, and the player isn't running away from
##   it: chasing a kick, contesting a mark.
## A soft CAM_AUTO_DEAD_ZONE keeps it off small heading changes, and the
## spring always bleeds off its own speed, so it never overshoots or rocks.
func _auto_view(delta: float) -> void:
	var weight := smoothstep(0.0, 1.0, _auto)
	var desired := _yaw
	var strength := 0.0
	var speed := Vector2(_vel_smooth.x, _vel_smooth.z).length()
	if speed > Tuning.CAM_AUTO_MIN_SPEED:
		var heading := atan2(-_vel_smooth.x, -_vel_smooth.z)
		var toward := absf(angle_difference(_yaw, heading)) >= deg_to_rad(Tuning.CAM_AUTO_BACKPEDAL_ANGLE)
		_toward_time = _toward_time + delta if toward else 0.0
		if not toward or _toward_time >= Tuning.CAM_AUTO_TURN_AROUND_TIME:
			desired = heading
			strength = clampf((speed - Tuning.CAM_AUTO_MIN_SPEED)
				/ (Tuning.SPRINT_SPEED - Tuning.CAM_AUTO_MIN_SPEED), 0.25, 1.0)
	if is_instance_valid(ball) and ball.is_airborne():
		var to := ball.predicted_landing_position(Tuning.CAM_FOCUS_HEIGHT) - target.global_position
		to.y = 0.0
		if to.length() > Tuning.CAM_AUTO_BALL_MIN_DIST:
			var ball_yaw := atan2(-to.x, -to.z)
			# Not when the player is running hard away from it (getting back
			# to defend): the view stays with the run, not over the shoulder.
			var with_run := speed <= Tuning.CAM_AUTO_MIN_SPEED 				or absf(angle_difference(atan2(-_vel_smooth.x, -_vel_smooth.z), ball_yaw)) < PI * 0.5
			if with_run and absf(angle_difference(_yaw, ball_yaw)) < deg_to_rad(Tuning.CAM_AUTO_BALL_MAX_ANGLE):
				desired = lerp_angle(desired, ball_yaw, Tuning.CAM_AUTO_BALL_WEIGHT)
				strength = maxf(strength, Tuning.CAM_AUTO_BALL_WEIGHT)
	var diff := angle_difference(_yaw, desired)
	var dead := deg_to_rad(Tuning.CAM_AUTO_DEAD_ZONE)
	diff = signf(diff) * maxf(0.0, absf(diff) - dead)
	if speed <= Tuning.CAM_AUTO_MIN_SPEED:
		_toward_time = 0.0
	var omega := Tuning.CAM_AUTO_YAW_OMEGA * strength * weight
	var damping := maxf(omega, Tuning.CAM_AUTO_YAW_MIN_DAMPING)
	_yaw_vel += (omega * omega * diff - 2.0 * damping * _yaw_vel) * delta
	var cap := deg_to_rad(Tuning.CAM_AUTO_YAW_MAX_SPEED)
	_yaw_vel = clampf(_yaw_vel, -cap, cap)
	_yaw += _yaw_vel * delta
	_pitch = lerpf(_pitch, _default_pitch(),
		(1.0 - exp(-Tuning.CAM_AUTO_PITCH_RATE * delta)) * weight)
	_auto_driving = weight > 0.0 and absf(_yaw_vel) > 0.01


## The target-seeking automatic view (Tuning.CAM_AUTO_TARGET; the header's
## 2026-12-17 note). Where it looks:
## - the goal mouth the player attacks while he has had the ball for
##   CAM_AUTO_TARGET_HOLD (and until he's been without it that long: a
##   contest's spills don't swing the view to and fro);
## - otherwise the ball, or where it comes down while it's in the air;
## - the bearing counts in full from CAM_AUTO_TARGET_NEAR.y away and not at
##   all inside .x, where it jumps about (the ball at his feet); there the
##   view holds, or follows the run heading if he's running (not back at the
##   lens, as the old view: CAM_AUTO_BACKPEDAL_ANGLE, CAM_AUTO_TURN_AROUND_TIME).
## The aim eases onto that bearing (CAM_AUTO_TARGET_AIM_TIME) and the yaw
## follows the aim on a critically damped spring, capped: a turnover that puts
## the target behind him comes round in about a second, smoothly. The leash
## (CAM_AUTO_LEASH): the run across the view, (view x velocity).y, turns the
## yaw at once, as an orbit camera follows a runner, but only while it turns
## the same way the spring is pulling, so it never drags the view off target.
func _auto_view_target(delta: float) -> void:
	var weight := smoothstep(0.0, 1.0, _auto)
	var player := target as PlayerController
	var carrying := player != null and player.is_carrying()
	if carrying != _aim_goals:
		_aim_flip += delta
		if _aim_flip >= Tuning.CAM_AUTO_TARGET_HOLD:
			_aim_goals = carrying
			_aim_flip = 0.0
	else:
		_aim_flip = 0.0
	var point := Vector3.INF
	if _aim_goals and player != null:
		point = Vector3(_attack_direction(player) * (Tuning.FIELD_HALF_LENGTH - Field.GOAL_LINE_INSET), 0.0, 0.0)
	elif is_instance_valid(ball):
		point = ball.predicted_landing_position(Tuning.CAM_FOCUS_HEIGHT) if ball.is_airborne() \
			else ball.global_position
	var desired := _yaw
	var strength := 0.0
	var speed := Vector2(_vel_smooth.x, _vel_smooth.z).length()
	var near_share := 1.0
	if point != Vector3.INF:
		var to := point - target.global_position
		to.y = 0.0
		near_share = 1.0 - smoothstep(Tuning.CAM_AUTO_TARGET_NEAR.x, Tuning.CAM_AUTO_TARGET_NEAR.y, to.length())
		if near_share < 1.0:
			desired = atan2(-to.x, -to.z)
			strength = 1.0 - near_share
	if near_share > 0.0 and speed > Tuning.CAM_AUTO_MIN_SPEED:
		var heading := atan2(-_vel_smooth.x, -_vel_smooth.z)
		var toward := absf(angle_difference(_yaw, heading)) >= deg_to_rad(Tuning.CAM_AUTO_BACKPEDAL_ANGLE)
		_toward_time = _toward_time + delta if toward else 0.0
		if not toward or _toward_time >= Tuning.CAM_AUTO_TURN_AROUND_TIME:
			desired = heading if strength <= 0.0 else lerp_angle(desired, heading, near_share)
			strength = maxf(strength, near_share)
	else:
		_toward_time = 0.0
	if weight <= 0.0:
		_aim_yaw = _yaw
	# The aim eases onto the target, then the spring follows the aim.
	if strength > 0.0:
		_aim_yaw = lerp_angle(_aim_yaw, desired, 1.0 - exp(-delta / Tuning.CAM_AUTO_TARGET_AIM_TIME))
	var diff := angle_difference(_yaw, _aim_yaw)
	var dead := deg_to_rad(Tuning.CAM_AUTO_TARGET_DEAD_ZONE)
	diff = signf(diff) * maxf(0.0, absf(diff) - dead)
	var omega := Tuning.CAM_AUTO_TARGET_OMEGA * strength * weight
	var damping := maxf(omega, Tuning.CAM_AUTO_YAW_MIN_DAMPING)
	var accel_cap := deg_to_rad(Tuning.CAM_AUTO_TARGET_MAX_ACCEL)
	_yaw_vel += clampf(omega * omega * diff - 2.0 * damping * _yaw_vel, -accel_cap, accel_cap) * delta
	var cap := deg_to_rad(Tuning.CAM_AUTO_TARGET_MAX_SPEED)
	_yaw_vel = clampf(_yaw_vel, -cap, cap)
	_yaw += _yaw_vel * delta
	# The leash: only toward the target, and never past it.
	var view := Vector3(-sin(_yaw), 0.0, -cos(_yaw))
	var leash := Tuning.CAM_AUTO_LEASH * view.cross(_vel_smooth).y * weight
	var leash_step := 0.0
	var left := angle_difference(_yaw, _aim_yaw)
	left = signf(left) * maxf(0.0, absf(left) - dead)
	if strength > 0.0 and left != 0.0 and signf(leash) == signf(left):
		leash_step = signf(leash) * minf(absf(leash) * delta, absf(left))
		_yaw += leash_step
	_pitch = lerpf(_pitch, _default_pitch(),
		(1.0 - exp(-Tuning.CAM_AUTO_PITCH_RATE * delta)) * weight)
	_auto_driving = weight > 0.0 and (absf(_yaw_vel) > 0.01 or absf(leash_step) > 0.0002)


## Which way `player`'s team attacks along x: HOME +1, AWAY -1, as
## FullGame._spawn_team sets them (the ends don't change in a match).
static func _attack_direction(player: PlayerController) -> float:
	return 1.0 if player.team == Tuning.Team.HOME else -1.0


## A frame something else turns the view (kick aim, the ruck framing, a
## switch swing): the automatic swing's speed and aim mustn't carry over and
## kick in where that leaves off (a ruck's start left 2 rad/s banked).
## Target view only; the old view keeps exactly what it did.
func _auto_idle() -> void:
	if Tuning.CAM_AUTO_TARGET:
		_yaw_vel = 0.0
		_aim_yaw = _yaw


## The forward the move stick is read against (HumanBrain). Normally the
## camera's. While the stick is held within CAM_STEER_RELOCK_ANGLE of where it
## was, the frame follows the camera at a capped, eased rate (CAM_STEER_*): holding
## right as the automatic swing turns the view, the run bends round with it
## slowly, a gentle curve, rather than curling at the camera's own speed.
##
## It used to snap to the camera in one frame when the swing ended (a 40-80 degree
## jump of the run direction, 136-179 when the swing had carried the view round to
## the goals behind a run, steer_probe 2026-12-22), and then to hold the old frame
## outright while the swing turned and for any gap past 120 degrees; the 2026-12-28
## playtest said a run "keeps heading the old way" after the camera turns (steer_
## probe: the frame sat 130-165 degrees off the lens for the whole run). It now always
## follows, only slowly. It re-syncs at once when the move stick is let go or
## turned past the relock angle (a new intent), when he looks round himself, and on
## any real camera cut or swing (a switch, a recentre, the set shot, the goal-kick
## sweep: _steer_resync), where the stick must read against what he now sees.
func steer_forward() -> Vector3:
	return Vector3(-sin(_steer_yaw), 0.0, -cos(_steer_yaw))


## FULL_SIDE's fixed stick frame: the way from the mount, across the ground.
func _side_steer_yaw() -> float:
	return 0.0 if Tuning.CAM_FULL_SIDE_SIDE_OFFSET > 0.0 else PI


## Forget the held frame: the next _update_steer reads the camera as it is.
func _steer_resync() -> void:
	_steer_move = Vector2.ZERO
	_steer_swing_latched = false


func _update_steer(delta: float) -> void:
	var flat := -_camera.global_transform.basis.z
	var cam_yaw := atan2(-flat.x, -flat.z) if Vector2(flat.x, flat.z).length_squared() > 0.000001 else _steer_yaw
	var move := InputManager.get_move_vector()
	if mode == Mode.FULL_SIDE and not _in_goal_shot_override and _goal_kick_sweep <= 0.0:
		# The broadcast rig reads the stick on the ground, not through the lens: up is
		# the far touchline whatever the pan is doing (FIFA's side view does the same).
		# The lens drifts up to ~12 degrees off straight across as it follows the play
		# (chase_camera_audit --mode=side), and a frame that turned with it curled a
		# held run at up to ~23 deg/s.
		_steer_yaw = _side_steer_yaw()
		_steer_move = move
		return
	var cutting := _glide_timer > 0.0 or _goal_kick_sweep > 0.0 \
		or _in_goal_shot_override or _is_target_aiming() or _is_target_ruck_contesting()
	# The swing round behind a new player (a switch, the end of a ruck): the frame
	# jumps ONCE to where the swing is going (the facing it eases toward) and holds
	# there. Following the lens round it turned a held stick at the swing's own
	# speed, up to 5 degrees a frame (steer_probe, kickoff switch), and following
	# the live facing would feed back as he turns toward the stick.
	if _switch_timer > 0.0 and not cutting and not _looking_now:
		if not _steer_swing_latched:
			var fwd := -target.global_transform.basis.z
			_steer_yaw = atan2(-fwd.x, -fwd.z) if Vector2(fwd.x, fwd.z).length_squared() > 0.000001 else cam_yaw
			_steer_swing_latched = true
		_steer_move = move
		return
	_steer_swing_latched = false
	var steady := mode == Mode.CHASE and not cutting and move.length() > 0.3 and _steer_move.length() > 0.3 \
		and absf(_steer_move.angle_to(move)) < deg_to_rad(Tuning.CAM_STEER_RELOCK_ANGLE)
	if steady and not _looking_now:
		# Always follow, slowly: fast for a wide gap, easing off as it closes so the
		# frame arrives without a kink (a constant rate stops dead at the end), and
		# never faster than CAM_STEER_CATCHUP_RATE however fast the swing is.
		var gap := angle_difference(_steer_yaw, cam_yaw)
		var rate := clampf(rad_to_deg(absf(gap)) * Tuning.CAM_STEER_FOLLOW_GAIN,
			Tuning.CAM_STEER_MIN_RATE, Tuning.CAM_STEER_CATCHUP_RATE)
		var step := deg_to_rad(rate) * delta
		_steer_yaw += clampf(gap, -step, step)
		if absf(angle_difference(_steer_yaw, cam_yaw)) < 0.002:
			_steer_move = move
		return
	_steer_yaw = cam_yaw
	_steer_move = move


func _ease_toward_switch_target(delta: float) -> void:
	var forward := -target.global_transform.basis.z
	_spring_view(atan2(-forward.x, -forward.z), _default_pitch(),
		Tuning.CAM_SWITCH_YAW_RATE, delta)


## One step of the view's critically damped ease onto a yaw and pitch: from rest,
## no overshoot, settling in about 4.7 / rate seconds. Yaw goes the short way round.
func _spring_view(goal_yaw: float, goal_pitch: float, rate: float, delta: float) -> void:
	if not _was_easing and not _easing_view:
		_ease_yaw_vel = _yaw_vel_in
	var smooth_time := 2.0 / maxf(rate, 0.01)
	var y := _damp(_yaw, _ease_yaw_vel, _yaw + angle_difference(_yaw, goal_yaw), smooth_time, delta)
	var p := _damp(_pitch, _ease_pitch_vel, goal_pitch, smooth_time, delta)
	_yaw = y.x
	_ease_yaw_vel = y.y
	_pitch = p.x
	_ease_pitch_vel = p.y
	_easing_view = true
	_yaw_pivot.rotation.y = _yaw
	_pitch_pivot.rotation.x = _pitch


func _is_target_aiming() -> bool:
	return target is PlayerController and (target as PlayerController).is_kick_aiming()


## Chase only: the spring arm eases out to CAM_RUCK_SIDE_DISTANCE_MULT while
## the target's in a ruck contest (playtest: "zoom the ruck contest out a
## little bit more"), so both ruckmen and the leap fit the side-on frame,
## and back once it's over. Every other time the target length is the
## plain distance / zoom, which this leaves exactly where it is.
##
## Then scenery (2026-11-25): the lens comes in only as far as it must to
## stay out of anything solid (a CAM_COLLISION_RADIUS sphere on the world
## layer) and out from behind the ground's big scenery (CameraOccluders:
## trees, stands, sheds; thin things like posts and fences aren't in it).
## In at CAM_COLLIDE_IN_RATE, out at the slower CAM_COLLIDE_OUT_RATE, and
## never more than CAM_COLLIDE_SLACK deeper than safe.
func _update_arm_length(delta: float) -> void:
	var length := _chase_arm()
	if _is_target_ruck_contesting():
		length *= Tuning.CAM_RUCK_SIDE_DISTANCE_MULT
	if _arm_len < 0.0:
		_arm_len = _arm.spring_length
	_arm_len = lerpf(_arm_len, length, 1.0 - exp(-Tuning.CAM_RUCK_SIDE_EASE_RATE * delta))
	var safe := _safe_arm_length(_arm_len)
	var rate := Tuning.CAM_COLLIDE_IN_RATE if safe < _arm.spring_length else Tuning.CAM_COLLIDE_OUT_RATE
	var eased := lerpf(_arm.spring_length, safe, 1.0 - exp(-rate * delta))
	_arm.spring_length = minf(eased, safe + Tuning.CAM_COLLIDE_SLACK)


static func _find_field(node: Node) -> Field:
	if node == null or node is Field:
		return node as Field
	for child in node.get_children():
		var found := _find_field(child)
		if found != null:
			return found
	return null


## The longest arm up to `want` with the lens clear (see _update_arm_length).
func _safe_arm_length(want: float) -> float:
	if not _occluders_looked:
		_occluders_looked = true
		var field := _find_field(get_tree().current_scene)
		if field != null:
			_occluders = CameraOccluders.build(field)
	var origin := _arm.global_position
	var dir := _arm.global_transform.basis.z.normalized()
	var space := get_world_3d().direct_space_state
	var length := want
	if _occluders != null:
		var hit := _occluders.first_hit(origin, origin + dir * want)
		if hit < 1.0:
			length = minf(length, want * hit - Tuning.CAM_COLLISION_RADIUS)
	while length > Tuning.CAM_CHASE_MIN_ARM * 0.5:
		var p := origin + dir * length
		p.y = maxf(p.y, MIN_CAMERA_HEIGHT)
		_probe.transform = Transform3D(Basis.IDENTITY, p)
		if space.intersect_shape(_probe, 1).is_empty() and (_occluders == null or not _occluders.inside(p)):
			return length
		length -= 0.25
	return maxf(length, 0.3)


func _is_target_ruck_contesting() -> bool:
	return target is PlayerController and (target as PlayerController).is_ruck_contestant()


## Same exponential lerp shape as _ease_toward_switch_target, toward a fixed
## side-on yaw/pitch at the gentler CAM_RUCK_SIDE_EASE_RATE, so the swing
## round is one smooth constant ease whatever angle it starts from.
func _ease_toward_ruck_side(delta: float) -> void:
	_spring_view(Tuning.CAM_RUCK_SIDE_YAW, deg_to_rad(Tuning.CAM_RUCK_SIDE_PITCH),
		Tuning.CAM_RUCK_SIDE_EASE_RATE, delta)


## Positions the rig off to the side of the left<->right line, level with
## both faces, and points the whole yaw/pitch/spring-arm chain at the
## midpoint between them — with the arm collapsed to ~0, the camera ends
## up sitting essentially at that side position looking at the midpoint,
## which is the two-shot the follow-cam's own spring-arm parameterisation
## has no way to express (it only ever frames one target from behind).
func _update_dialogue_framing(delta: float) -> void:
	var a := _dialogue_left.global_position + Vector3.UP * Tuning.CAM_FOCUS_HEIGHT
	var b := _dialogue_right.global_position + Vector3.UP * Tuning.CAM_FOCUS_HEIGHT
	var mid := (a + b) * 0.5
	var along := b - a
	along.y = 0.0
	along = along.normalized() if along.length_squared() > 0.0001 else Vector3.FORWARD
	var side := Vector3(along.z, 0.0, -along.x)

	var desired_pos := mid + side * Tuning.CAM_DIALOGUE_DISTANCE \
		+ Vector3.UP * Tuning.CAM_DIALOGUE_HEIGHT
	var rate := 1.0 - exp(-Tuning.CAM_FOLLOW_RATE * delta)
	_focus = _focus.lerp(desired_pos, rate)
	global_position = _focus

	var to_mid := mid - global_position
	to_mid.y = 0.0
	var desired_yaw := _yaw
	if to_mid.length_squared() > 0.0001:
		desired_yaw = atan2(-to_mid.x, -to_mid.z)
	_yaw = lerp_angle(_yaw, desired_yaw, rate)
	_pitch = deg_to_rad(Tuning.CAM_DIALOGUE_PITCH)
	_yaw_pivot.rotation.y = _yaw
	_pitch_pivot.rotation.x = lerpf(_pitch_pivot.rotation.x, _pitch, rate)

	_arm.spring_length = lerpf(_arm.spring_length, 0.05, rate)
	_camera.fov = lerpf(_camera.fov, Tuning.CAM_DIALOGUE_FOV, rate)


## Full-Side (design brief; this project's earlier working title for it
## was "orthodox" — Prototype 1's own camera style is what it started
## from). A real broadcast full-ground rig, not a blimp hovering over the
## ball: the pivot itself sits at a fixed position outside the field
## (Tuning.CAM_FULL_SIDE_SIDE_OFFSET past the boundary, CAM_FULL_SIDE_
## HEIGHT up), panning along the field's length to track which end play is
## at, and looking back across at the play rather than straight down —
## "outside the field in the air", not the old version's steep top-down
## pitch reached by leaning on the spring arm's length. The look-down pitch
## is derived from the real geometry (elevation vs. horizontal distance to
## the play) each frame rather than a fixed guessed angle, so it's never
## aimed above or below the actual ball as play moves along the ground —
## the "do not simply rotate the camera downward" instruction this was
## built against, satisfied by computing the angle instead of picking one.
## Full Game only (see Settings.full_game_camera_mode's own doc comment) —
## kick_to_kick has no second team or tactical shape for this view to
## show, so it keeps the chase cam unconditionally.
func _update_full_side(delta: float) -> void:
	var focus_point := target.global_position
	if is_instance_valid(ball):
		# 2026-11-26: the ball's end of the frame leads toward where a kick
		# comes down (the shadow's drop), so the pan gets there with the
		# ball rather than chasing it, and the whole point rides a damped
		# spring: a switch (the midpoint jumps) or a bounce is a smooth pan.
		var play := ball.global_position
		if ball.is_kick_flight():
			play = play.lerp(ball.predicted_drop(), Tuning.CAM_FULL_SIDE_DROP_LEAD)
		focus_point = focus_point.lerp(play, 0.5)
	focus_point.y = 0.0
	if _side_focus == Vector3.INF:
		_side_focus = focus_point
		_side_focus_vel = Vector3.ZERO
	var fx := _damp(_side_focus.x, _side_focus_vel.x, focus_point.x, Tuning.CAM_FULL_SIDE_SMOOTH_TIME, delta)
	var fz := _damp(_side_focus.z, _side_focus_vel.z, focus_point.z, Tuning.CAM_FULL_SIDE_SMOOTH_TIME, delta)
	_side_focus = Vector3(fx.x, 0.0, fz.x)
	_side_focus_vel = Vector3(fx.y, 0.0, fz.y)
	focus_point = _side_focus

	# A fixed mount, permanently outside the field (see Tuning.CAM_FULL_
	# SIDE_SIDE_OFFSET's own comment — earlier passes here reactively
	# pulled the mount back only when play got close to it, which just
	# meant the gap collapsed again the moment the reaction eased off;
	# living outside the fence at all times removes the near-zero-gap
	# case rather than chasing it).
	var mount_height := Tuning.CAM_FULL_SIDE_HEIGHT * maxf(angle, Tuning.CAM_FULL_SIDE_ANGLE_MIN)
	var rig_target := Vector3(focus_point.x, mount_height, Tuning.CAM_FULL_SIDE_SIDE_OFFSET)
	var rate := 1.0 - exp(-Tuning.CAM_FULL_SIDE_FOLLOW_RATE * delta)
	_focus = _focus.lerp(rig_target, rate)
	global_position = _focus

	var to_play := focus_point - Vector3(global_position.x, 0.0, global_position.z)
	var look_dist := to_play.length()
	var desired_yaw := _yaw
	if to_play.length_squared() > 1.0:
		desired_yaw = atan2(-to_play.x, -to_play.z)
	_yaw = lerp_angle(_yaw, desired_yaw, rate)

	var desired_pitch := -atan2(mount_height, maxf(look_dist, 1.0))
	# Cheap backstop, not the primary fix any more — see its own Tuning
	# comment. The pullback above is what actually keeps this from being
	# hit in normal play.
	var max_down := Tuning.CAM_FULL_SIDE_PITCH_MAX_DOWN \
		+ maxf(angle - 1.0, 0.0) * Tuning.CAM_FULL_SIDE_ANGLE_PITCH_GAIN
	desired_pitch = maxf(desired_pitch, -deg_to_rad(max_down))
	_pitch = lerpf(_pitch, desired_pitch, rate)

	_yaw_pivot.rotation.y = _yaw
	_pitch_pivot.rotation.x = _pitch

	_arm.spring_length = lerpf(_arm.spring_length, Tuning.CAM_FULL_SIDE_ARM, rate)

	# Zoom off the rig's actual current look-distance (not a fixed lateral
	# read off SIDE_OFFSET any more — that ignored the pullback above and
	# the along-length (X) component both) — narrower as play gets further
	# from the lens, the real broadcast-lens answer to the far side
	# otherwise reading small and distant. ZOOM_NEAR_DIST is exactly the
	# closest approach the pullback now allows, so the near end of this
	# range lines up with the near end of the pitch/yaw fix above rather
	# than being tuned independently of it.
	var zoom_t := clampf(
		(look_dist - Tuning.CAM_FULL_SIDE_ZOOM_NEAR_DIST)
		/ (Tuning.CAM_FULL_SIDE_ZOOM_FAR_DIST - Tuning.CAM_FULL_SIDE_ZOOM_NEAR_DIST),
		0.0, 1.0)
	# User zoom (see this class's own `zoom` var) narrows the FOV further on
	# top of the near/far lerp above — division, not subtraction, so it
	# scales proportionally at both ends of that range instead of flattening
	# the near/far spread at high zoom.
	var target_fov := lerpf(
		Tuning.CAM_FULL_SIDE_FOV_NEAR, Tuning.CAM_FULL_SIDE_FOV_FAR, zoom_t) / zoom
	# Smart framing: never so wide that the player at the ball is smaller
	# than CAM_FULL_SIDE_MIN_SUBJECT of the frame (times the zoom). The
	# distance is the real lens-to-play one, height included.
	var lens_dist := Vector3(global_position.x - focus_point.x, global_position.y,
		global_position.z - focus_point.z).length()
	var min_frac := Tuning.CAM_FULL_SIDE_MIN_SUBJECT * zoom
	var cap := rad_to_deg(2.0 * atan(1.9 / (2.0 * min_frac * maxf(lens_dist, 1.0))))
	target_fov = clampf(minf(target_fov, cap), Tuning.CAM_FULL_SIDE_FOV_MIN, 110.0)
	_camera.fov = lerpf(_camera.fov, target_fov, 1.0 - exp(-Tuning.CAM_FOV_RATE * delta))


## The physics frame the focus spring last ran on (CAM_FOCUS_ON_TICK).
var _focus_tick := -1


func _update_focus(delta: float) -> void:
	if Tuning.CAM_FOCUS_ON_TICK:
		# The players move on the physics tick, so the spring that follows them runs
		# on it too, for the time those ticks covered: on a frame with no tick the
		# rig stays where it is and the player with it (see CAM_FOCUS_ON_TICK).
		var tick := Engine.get_physics_frames()
		if tick == _focus_tick:
			return
		var ticks := clampi(tick - _focus_tick, 1, 8) if _focus_tick >= 0 else 1
		_focus_tick = tick
		delta = float(ticks) / float(Engine.physics_ticks_per_second)
	var want := 0.0
	if is_instance_valid(ball) and ball.is_airborne():
		var travelled := ball.global_position.distance_to(target.global_position)
		want = Tuning.CAM_BALL_FOCUS_MAX \
			* clampf(travelled / Tuning.CAM_MAX_FRAMING_DISTANCE, 0.0, 1.0)
	_ball_weight = lerpf(_ball_weight, want,
		1.0 - exp(-Tuning.CAM_BALL_FOCUS_RATE * delta))

	var desired := _target_focus()
	if _ball_weight > 0.001 and is_instance_valid(ball):
		desired = desired.lerp(ball.global_position, _ball_weight)

	# A critically damped spring (smooth position and speed: no step when
	# the player stops or turns), slower vertically so a leap or a tackle
	# doesn't bob the view.
	_glide_timer = maxf(0.0, _glide_timer - delta)
	var across := Tuning.CAM_SWITCH_GLIDE_SMOOTH if _glide_timer > 0.0 else Tuning.CAM_FOCUS_SMOOTH_TIME
	var x := _damp(_focus.x, _focus_vel.x, desired.x, across, delta)
	var y := _damp(_focus.y, _focus_vel.y, desired.y,
		Tuning.CAM_SWITCH_GLIDE_SMOOTH if _glide_timer > 0.0 else Tuning.CAM_FOCUS_SMOOTH_TIME_Y, delta)
	var z := _damp(_focus.z, _focus_vel.z, desired.z, across, delta)
	_focus = Vector3(x.x, y.x, z.x)
	_focus_vel = Vector3(x.y, y.y, z.y)
	global_position = _focus


## One step of a critically damped spring (Game Programming Gems 4 §1.10,
## the "SmoothDamp" form): returns (value, speed).
static func _damp(value: float, speed: float, goal: float, smooth_time: float, delta: float) -> Vector2:
	var omega := 2.0 / maxf(smooth_time, 0.0001)
	var x := omega * delta
	var decay := 1.0 / (1.0 + x + 0.48 * x * x + 0.235 * x * x * x)
	var change := value - goal
	var temp := (speed + omega * change) * delta
	return Vector2(goal + (change + temp) * decay, (speed - omega * temp) * decay)


## Where on the player the rig points, led by where they are going. The
## look-ahead is what stops a fast turn feeling like the camera is being
## dragged along behind you.
func _target_focus() -> Vector3:
	var point := target.global_position + Vector3.UP * Tuning.CAM_FOCUS_HEIGHT
	# The smoothed velocity: the raw one flicks with every step and stop.
	var lead := _vel_smooth * Tuning.CAM_LOOKAHEAD_TIME
	if lead.length() > Tuning.CAM_LOOKAHEAD_MAX:
		lead = lead.normalized() * Tuning.CAM_LOOKAHEAD_MAX
	return point + lead


func _update_fov(delta: float) -> void:
	_punch = lerpf(_punch, 0.0, 1.0 - exp(-Tuning.CAM_PUNCH_DECAY * delta))
	var speed := _vel_smooth.length()
	var desired := Tuning.CAM_FOV_BASE + _punch \
		+ Tuning.CAM_FOV_SPRINT_GAIN * clampf(speed / Tuning.SPRINT_SPEED, 0.0, 1.0)
	_camera.fov = lerpf(_camera.fov, desired, 1.0 - exp(-Tuning.CAM_FOV_RATE * delta))
