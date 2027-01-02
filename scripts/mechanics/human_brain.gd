class_name HumanBrain
extends PlayerBrain

## The default brain — reads InputManager/Input exactly as
## PlayerController used to do directly. PlayerController defaults every
## instance to one of these if nothing else assigns a brain, so the
## milestone-1 sandbox (scenes/main.tscn) needed no changes at all for
## this to land.
##
## Movement is relative to `controller.camera` — the field
## PlayerController already exposed for this — not to a camera this brain
## owns, so switching who's human-controlled is just handing a different
## controller the same camera reference (see FullGame._switch_human_player).
##
## Every edge-triggered want (a tap, not a hold) reads through
## InputManager.consume_buffered_press() instead of a bare
## Input.is_action_just_pressed() — fundamentals-pass input buffering (see
## InputManager.BUFFERED_ACTIONS). Safe here with no further changes
## needed anywhere else: every call site already only reads one of these
## once it's past its own blocking guards (action lock, cooldowns,
## stun) — the guard runs first and returns early otherwise, so a press
## arriving during a blocked frame is never even read, let alone consumed,
## and stays pending in the buffer for a later frame to pick up. Held-down
## wants (kick stance, tackle, Safe mark, bump stance) are untouched —
## is_action_pressed() has no single-frame edge to lose in the first place.


func wish_direction(controller: PlayerController) -> Vector3:
	return _camera_relative(controller, InputManager.get_move_vector())


## Right stick, camera-relative the same way the move stick is — see
## PlayerBrain.hit_out_aim. A neutral stick is ZERO, so the caller falls
## back to the left stick.
func hit_out_aim(controller: PlayerController) -> Vector3:
	var aim := _camera_relative(controller, InputManager.get_look_vector())
	return aim.normalized() if aim.length_squared() > 0.0001 else Vector3.ZERO


func _camera_relative(controller: PlayerController, input: Vector2) -> Vector3:
	var forward := Vector3.FORWARD
	var right := Vector3.RIGHT
	var camera := controller.camera
	if is_instance_valid(controller.camera_rig):
		# The rig's steering frame: the camera's, except while its automatic
		# swing turns and the stick holds steady (BroadcastCamera.steer_forward).
		forward = controller.camera_rig.steer_forward()
		right = Vector3(-forward.z, 0.0, forward.x)
	elif is_instance_valid(camera):
		var flat := -camera.global_transform.basis.z
		flat.y = 0.0
		if flat.length_squared() > 0.000001:
			forward = flat.normalized()
			right = Vector3(-forward.z, 0.0, forward.x)
	return right * input.x + forward * input.y


func gait() -> float:
	return InputManager.get_gait()


func wants_kick() -> bool:
	return Input.is_action_pressed(&"kick_stance")


func wants_kick_execute() -> bool:
	return InputManager.consume_buffered_press(&"kick_execute")


func kick_charge_override() -> float:
	return InputManager.kick_reach_strength()


func wants_handball() -> bool:
	return InputManager.consume_buffered_press(&"handball")


func charges_handball() -> bool:
	return true


func handball_held() -> bool:
	return InputManager.gameplay_input_enabled and Input.is_action_pressed(&"handball")


func wants_bounce() -> bool:
	return InputManager.consume_buffered_press(&"bounce")


func wants_tackle() -> bool:
	return Input.is_action_pressed(&"tackle")


func tackle_button_bumps() -> bool:
	return Tuning.B_BUTTON_BUMP


func tackle_held() -> bool:
	return InputManager.gameplay_input_enabled \
		and (Input.is_action_pressed(&"lunge_tackle") or Input.is_action_pressed(&"tackle"))


func wants_lunge_tackle() -> bool:
	return InputManager.consume_buffered_press(&"lunge_tackle")


func lunge_tackle_pending() -> bool:
	return InputManager.has_buffered_press(&"lunge_tackle")


## A tackle press waiting to act (Tuning's TACKLE_PRESS_*), per action
## (&"tackle" is B, &"lunge_tackle" X): [buffer left (s, <= 0 none), time it
## has waited out a block, age since the press]. Kept on the brain, not the
## body, because the one HumanBrain moves from body to body on a switch
## (FullGame._assign_human_to): a press made as auto-switch hands control over
## is the new body's to fire. PlayerController ages and spends it.
var _tackle_presses := {}


func latch_tackle_press(action: StringName) -> void:
	_tackle_presses[action] = [Tuning.TACKLE_PRESS_BUFFER, 0.0, 0.0]


func tackle_press_live(action: StringName) -> bool:
	var p: Array = _tackle_presses.get(action, [])
	return not p.is_empty() and float(p[0]) > 0.0


## Seconds since the press, blocked or not.
func tackle_press_age(action: StringName) -> float:
	var p: Array = _tackle_presses.get(action, [])
	return INF if p.is_empty() else float(p[2])


func spend_tackle_press(action: StringName) -> void:
	_tackle_presses.erase(action)


## One physics frame of a waiting press: while `blocked` it keeps its buffer
## and only waits (dropped past TACKLE_PRESS_BLOCK_HOLD); once free the buffer
## runs down.
func age_tackle_press(action: StringName, blocked: bool, delta: float) -> void:
	var p: Array = _tackle_presses.get(action, [])
	if p.is_empty():
		return
	p[2] = float(p[2]) + delta
	if blocked:
		p[1] = float(p[1]) + delta
		if float(p[1]) > Tuning.TACKLE_PRESS_BLOCK_HOLD:
			_tackle_presses.erase(action)
		return
	p[0] = float(p[0]) - delta
	if float(p[0]) <= 0.0:
		_tackle_presses.erase(action)


func wants_mark_safe() -> bool:
	return Input.is_action_pressed(&"mark_safe")


func wants_mark_running() -> bool:
	return InputManager.consume_buffered_press(&"mark_running")


func wants_mark_aggressive() -> bool:
	return InputManager.consume_buffered_press(&"mark_aggressive")


func wants_spoil() -> bool:
	return InputManager.consume_buffered_press(&"spoil")


func wants_smother() -> bool:
	return InputManager.consume_buffered_press(&"smother")


func wants_hit_out() -> bool:
	return InputManager.consume_buffered_press(&"hit_out")


func wants_fend() -> bool:
	return InputManager.consume_buffered_press(&"fend")


## The ruck tap's own press (RB): a fist is "the ruck tap, in a marking
## contest", so it reads the same binding rather than a second one.
func wants_fist() -> bool:
	return InputManager.consume_buffered_press(&"hit_out")


func wants_kick_curve() -> bool:
	return Input.is_action_pressed(&"kick_curve")


func wants_bump_stance() -> bool:
	return Input.is_action_pressed(&"bump_stance")


## The right stick's flick this frame (juke / spin, carrying). The same raw
## gesture the bump reads, and since 2026-12-17 (Tuning.JUKE_NEEDS_LB) only
## with the same button held, LB: a bare flick is the camera. A carrier can't
## bump, so LB + flick is a bump without the ball and a juke with it.
func evade_flick() -> Vector2:
	if Tuning.JUKE_NEEDS_LB and not Input.is_action_pressed(&"bump_stance"):
		return Vector2.ZERO
	return InputManager.flick_vector()


## LT held (the spoil's trigger; a tap still spoils a ball in reach).
func wants_shepherd() -> bool:
	return Input.is_action_pressed(&"spoil")


func wants_goal_set_shot() -> bool:
	return InputManager.consume_buffered_press(&"goal_set_shot")
