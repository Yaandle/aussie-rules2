class_name AIBrain
extends PlayerBrain

## Full-game AI (design doc §7 priority 1): chase the loose ball, run a
## carry toward goal, dispose of it, press the opposing carrier, otherwise
## drift toward a kickoff slot. Still not a team-tactics / zone-coverage
## system, but no longer "no decision-making beyond the state machine":
## _best_disposal_target scores teammates (distance / how forward / how
## open / a cheap pass-lane check) so a carry that can't shoot looks for
## the right player to give it to instead of firing every disposal down its
## own run line, and _think_carrying bounces on the run so it keeps inside
## the 15 m rule (PlayerController.run_too_far_called). Team Edit dials —
## lateral_bias and press_intensity — still apply; both default to this
## file's original un-tuned numbers, so an AIBrain nobody configures
## behaves as before apart from the disposal/bounce additions.
##
## Aims the same way a human does: by facing a direction and firing the
## same kick/handball PlayerController already has. There is no separate
## "AI aims perfectly" path — a kick under pressure is exactly as good as
## the body it left, which is the project's whole physical-not-scripted
## stance (see RULES_REFERENCE.md §3). A targeted disposal is aimed by
## turning the body onto the receiver for a few physics frames before the
## release (_pass_to), the same lead-the-release trick request_handball_to
## already used.

## Emitted when a targeted disposal is committed: the handball pressed, or the
## kick's stance started, at `receiver`. For dev checks (ai_flow_check) that
## follow a pass to whoever gets it next; nothing in the game listens.
signal pass_released(receiver: PlayerController, use_kick: bool)

var ball: Ball
var home_position := Vector3.ZERO
var attack_direction := 1.0     ## +1 attacks +X (HOME's goal), -1 attacks -X

## Team Edit expansion: 0 keeps a carry's disposal aim and a support run's
## target dead through the corridor (world Z 0); 1 commits fully to
## whichever boundary the player already happens to be nearer to. See
## _lateral_target_z(), the one place this is actually consumed. Set by
## whoever spawns/hands back this brain (FullGame._configure_ai_brain)
## from Settings.home_lateral_bias() — left at 0.0 (this file's original
## dead-centre behaviour) for anyone that doesn't.
var lateral_bias := 0.0

## Team Edit expansion: multiplies both a defender's chase gait and the
## distance it commits to an actual tackle attempt from (_think_defend) —
## 1.0 is this file's original, un-tuned behaviour. Set from Settings.
## home_press_intensity() the same way lateral_bias is.
var press_intensity := 1.0

## Multiplies the loose-ball reaction delay (AI_LOOSE_BALL_REACTION_MIN/
## MAX) — above 1 a slower read, below 1 a sharper one. Career difficulty
## sets it on the away side (FullGame._configure_ai_brain, CareerProfile.
## ai_reaction_scale()); 1.0 everywhere else, this file's original timing.
var reaction_scale := 1.0

## How keen this brain is to have a shot, a Settings.Difficulty (it indexes
## Tuning's AI_SHOT_* arrays). FullGame._configure_ai_brain sets it; NORMAL for
## a brain nobody configures.
var shot_level: int = Settings.Difficulty.NORMAL

## Drill-only dial: multiplies the gait a carrying brain runs for goal at
## in _think_carrying (1.0 is this file's original un-tuned behaviour).
## Added for the old chase-from-behind tackling drill — a straight foot
## race between two bodies with identical accel/top speed keeps whatever
## gap they started at constant forever, so the rival needed easing to a
## beatable pace. That drill is now a guided tutorial (TackleTutorial)
## driving the rival with TutorialDummyBrain instead, so nothing currently
## sets this — it stays at 1.0 and every carrying AIBrain runs exactly as
## it always has. Kept (rather than removed) as the ready hook if a paced-
## carrier drill comes back.
var carry_gait_scale := 1.0

var _move_dir := Vector3.ZERO
var _gait := 0.0
var _kick_pressed := false
var _handball_pressed := false
var _tackle_wanted := false
## Basic marking stub: AI only ever attempts the Safe tier, never Running
## or Aggressive — proving the contest resolves correctly is this pass's
## job, not giving AI good judgement about which tier to pick.
var _mark_safe_wanted := false

## Tuning.AI_MARK_USE_CUE_MODEL, as a static so a dev check can flip it for
## one run without editing the constant. Off: the Safe-only stub above,
## unchanged. On: see _think_mark_tier.
static var use_mark_cue_model := Tuning.AI_MARK_USE_CUE_MODEL
var _mark_running_wanted := false
var _mark_aggressive_wanted := false
## Counts down a committed leap (ACTION_DURATION[MARK_AGGRESSIVE]) so the
## AI neither taps again nor holds Safe mid-air — _update_aerial_contest
## still runs during the leap, and a Safe hold there would take the ball
## before the leap's own contact frame.
var _leap_timer := 0.0

## Set by _think_carrying once carry_distance passes BOUNCE_INTERVAL *
## AI_BOUNCE_AT_FRACTION, so a carrying AI bounces before it can ever
## concede the 15 m free kick. Overrides wants_bounce() (base false).
## Reset every update().
var _bounce_pressed := false

## Whether this frame's decision was a live job — carrying, chasing a
## loose ball this player is closest to, or pressing the carrier — rather
## than idle drift. CommandBrain reads it: a queued "lead here" order
## overrides drift, but never a live contest. Reset every update().
var _decision_committed := false

## Simulates holding LT (stance) for _kick_hold_timer seconds, then
## tapping RT for exactly one frame — PlayerController now fires on that
## execute pulse, not on a hold->release edge, so this needs both signals
## rather than just one boolean. Kept as separate state from is_carrying()
## because the action's windup keeps is_carrying() true well past release.
var _kick_committed := false
var _kick_hold_timer := 0.0
var _kick_execute_pressed := false

## Where a committed kick is aimed (the goal for a shot, a teammate for a
## pass) and the gait to run while the charge holds — a pass to a nearby
## teammate must not sprint through them the way a shot at a distant goal
## runs on. Both read by _think_carrying's _kick_committed branch.
var _kick_aim_point := Vector3.ZERO
var _kick_hold_gait := 1.0

## Was the ball held last frame, so a held->loose edge can be caught and
## turned into a reaction delay (see AI_LOOSE_BALL_REACTION_MIN/MAX).
var _ball_was_held := true
## The ruck tap (wants_hit_out). 2026-12-23 playtest: "the opposition ruckman does not
## jump or compete for the ruck" - the AI never pressed a hit-out at all, so a
## ball-up was the human's alone. _ruck_me is the body this brain drives (set in
## update()); the tap goes once per nomination, a reaction delay after the toss
## leaves the umpire's hands (the human's own timing is not beaten to it).
var _ruck_me: PlayerController = null
var _ruck_tapped := false
var _ruck_seen_at := -1
## Where this ruckman was put when he was nominated into a contest (FullGame places the
## two either side of the spot), held until the contest is over. Vector3.INF = none.
var _ruck_stand := Vector3.INF
var _reaction_timer := 0.0

## An aimed disposal winding up — the receiver, how many physics frames of
## the turn-then-release sequence are left (AI_AIM_TURN_FRAMES_*), and
## whether it releases as a kick or a handball. Set by _pass_to
## (_think_carrying's own target pick) or request_handball_to (an external
## call for the ball). Zero frames means nothing is winding up.
var _call_receiver: PlayerController = null
var _call_frames := 0
var _call_use_kick := false
## Tuning.AI_PASS_LEAD, as a static so a dev check can flip it for one run
## without editing the constant (the same shape as use_mark_cue_model).
static var pass_lead := Tuning.AI_PASS_LEAD
## Tuning.AI_OFFBALL_RUNS, as a static for the same reason.
static var offball_runs := Tuning.AI_OFFBALL_RUNS
## Tuning.AI_OFFBALL_FLOW, as a static for the same reason, and the flow's own
## numbers (the AI_FLOW_* of the same name) so a dev check can sweep them.
static var offball_flow := Tuning.AI_OFFBALL_FLOW
## While the centre square is closed (GameState.centre_square_closed) everyone but
## the two ruckmen waits on the slot he was placed on. Off only so a dev check can
## show what the flow's zone pull did to the bounce: it walked the half-backs and
## half-forwards, 35% of the way to the ball, into the square.
static var centre_hold := true
static var flow_matchups := Tuning.AI_FLOW_MATCHUPS
static var flow_mark_gap := Tuning.AI_FLOW_MARK_GAP
static var flow_man_range := Tuning.AI_FLOW_MAN_RANGE
static var flow_zone_pull := Tuning.AI_FLOW_ZONE_PULL
static var flow_carrier_pull := Tuning.AI_FLOW_CARRIER_PULL
static var flow_press_delay := Tuning.AI_FLOW_PRESS_DELAY
static var flow_handball_free := Tuning.AI_FLOW_HANDBALL_FREE
static var flow_pressure_radius := Tuning.AI_FLOW_PRESSURE_RADIUS
## Tuning's EFFORT RUNS; static so a dev check can play a match without them.
static var effort_runs := Tuning.AI_EFFORT_RUNS
## A side's game plan (docs/COACH_MODE_AUDIT.md section 4). Each was one number
## for both teams; per brain, two sides can play differently. The defaults are
## those numbers, so a brain nobody gives a plan plays exactly as before.
## lateral_bias and press_intensity above are the other two knobs.
## CoachGamePlan.apply_knobs is what sets them (FullGame._configure_ai_brain).
var shot_range := Tuning.AI_KICK_RANGE
var handball_max := Tuning.AI_HANDBALL_MAX
var kick_max := Tuning.AI_KICK_MAX
var disposal_w_forward := Tuning.AI_DISPOSAL_W_FORWARD
var disposal_w_open := Tuning.AI_DISPOSAL_W_OPEN
var lead_runners := Tuning.AI_LEAD_RUNNERS
var support_pull := Tuning.AI_SUPPORT_PULL
## These three start from the statics above, which the dev checks sweep before
## the match (and so its brains) is made.
var zone_pull := flow_zone_pull
var carrier_pull := flow_carrier_pull
var man_on_man := flow_matchups
var handball_free := flow_handball_free
## Tuning's COACH TACTICS. formation_lean: -1 defensive, 0 balanced, 1 attacking.
var formation_lean := 0.0
var run_carry := 0.0
var effort_eager := 1.0
var second_press := false
var press_delay_scale := 1.0
## How far the plan moved Ball Movement from the standard: below 0 corridor,
## above 0 boundary, as a share of the way to that end.
var width_pref := 0.0
## How far behind him a pass may go when he isn't pressured (a dot product with
## the way to goal).
var min_forward := Tuning.AI_DISPOSAL_MIN_FORWARD
## Where this carrier got the ball, for run_carry. INF while he hasn't got it.
var _carry_from := Vector3.INF
## Learned positioning (docs/DQL_PLAN.md): a policy that may correct where this
## brain sends an off-ball player (_learned_run). null, which is every match
## today, is the AI in this file, untouched.
var policy: DqlPolicy = null
var _dql_choice := 0
var _dql_next_frame := 0
var _dql_holder: Node = null   ## who had the ball when a lead was chosen
## Off-ball flow state (Tuning.AI_OFFBALL_FLOW). `_look` is this frame's body
## facing for PlayerBrain.look_direction (ZERO: face the heading), `_looking`
## the hysteresis of _face_ball, `_sway` seconds of pacing for _hold, and
## `_matchup` the opposite number _shadow follows (re-found at `_matchup_frame`).
var _look := Vector3.ZERO
var _looking := false
var _sway := 0.0
var _matchup: PlayerController = null
var _matchup_frame := 0
## The carrier the nearest defender is closing on and how long he still waits
## before he may tackle (flow_press_delay).
var _press_holder: PlayerController = null
var _press_wait := 0.0
## Counts down to the next lead-runner ranking, and the last answer.
var _lead_timer := 0.0
var _lead_runner := false
var _lead_frame := -10
## The charge a pass kick winding up has been worked out to (-1 until the
## first wind-up frame, when the receiver's distance is known), and the
## receiver a committed pass kick is still being aimed at (null for a shot).
var _call_charge := -1.0
var _kick_receiver: PlayerController = null
var _kick_charge_planned := 0.0

## A shot at goal squaring up: physics frames left turning onto the goal
## before the stance (Tuning.AI_SHOT_TURN_FRAMES), and the charge it will
## take. Zero frames means no shot is lining up.
var _shot_frames := 0
var _shot_charge_planned := 0.0
## Where the lined-up shot really goes: the goal's centre moved along the
## line by this shot's own aim error (_shot_aim).
var _shot_aim_planned := Vector3.ZERO


func update(controller: PlayerController, delta: float) -> void:
	_ruck_me = controller
	_handball_pressed = false
	_tackle_wanted = false
	_kick_execute_pressed = false
	_mark_safe_wanted = false
	_mark_running_wanted = false
	_mark_aggressive_wanted = false
	_leap_timer = maxf(0.0, _leap_timer - delta)
	_bounce_pressed = false
	_decision_committed = false
	_look = Vector3.ZERO
	_sway += delta

	if ball == null:
		_move_dir = Vector3.ZERO
		_gait = 0.0
		_kick_pressed = false
		return

	if not controller.is_carrying():
		_kick_committed = false
		_kick_pressed = false
		# A tackle (or any other lost-possession mid-windup) leaves an aimed
		# disposal half-done — clear it so the next carry doesn't inherit a
		# stale receiver and fire at them on the frame it gains the ball.
		_call_frames = 0
		_call_receiver = null
		_call_use_kick = false
		_call_charge = -1.0
		_kick_receiver = null
		_shot_frames = 0
		_carry_from = Vector3.INF

	var pos := controller.global_position
	var team := controller.team

	if controller.is_carrying():
		_ball_was_held = true
		_think_carrying(controller, delta, pos)
		return

	if not controller.is_ruck_contestant():
		# Between contests, every frame: wants_hit_out is only asked while he IS one, so
		# its own reset never ran and _ruck_tapped stayed true after the first tap of
		# the match. From then on the AI ruckman never leapt again (2026-12-28 playtest:
		# "the opposition ruckman is not really competing for the ruck tap").
		_ruck_stand = Vector3.INF
		_ruck_tapped = false
		_ruck_seen_at = -1
	elif Tuning.AI_RUCK_HOLDS_SPOT:
		_think_ruck_contest(controller, pos)
		return

	var holder := ball.holder() as PlayerController
	var is_held := holder != null
	if not is_held and _ball_was_held:
		_reaction_timer = randf_range(
			Tuning.AI_LOOSE_BALL_REACTION_MIN, Tuning.AI_LOOSE_BALL_REACTION_MAX) * reaction_scale
	_ball_was_held = is_held

	# Hold the line — don't chase or support the ball — in either of two
	# stoppage situations:
	#  1. The umpire has it (Ball.lock_at/lock_to). is_held is true but
	#     holder() is null since no *player* has it; without this guard that
	#     combination reads as a loose ball and the whole side sprints at
	#     the umpire's hands and stands on top of him.
	#  2. A ruck contest is live and this player is NOT one of the two
	#     nominated ruckmen. ball.is_held goes false the instant the
	#     throw-up is released (FullGame._release_ruck_contest), so without
	#     this every nearby AI would immediately crash the pack — only the
	#     two ruckmen should contest. PlayerController.ruck_contest_locked()
	#     already self-clears on a connected hit-out
	#     (FullGame._on_hit_out_resolved) or when RUCK_CONTEST_WINDOW
	#     lapses, so normal chasing resumes after the tap on its own.
	# Control-mode agnostic: this also keeps SINGLE_PLAYER's non-ruck AI
	# spread when the human is playing a non-ruck position.
	if (holder == null and ball.is_held) \
			or (not controller.is_ruck_contestant() and controller.ruck_contest_locked()):
		# The two ruckmen hold their contest spot; everyone else, in the flow,
		# shadows his man or holds his zone rather than the kickoff slot, except
		# while the umpire has the ball at a centre bounce: the centre square is
		# closed to all but the four on-ballers, who are on the ring, so the rest
		# wait on their slots (pacing about them, facing the ball) until the
		# ball is thrown up.
		if offball_flow and not controller.is_ruck_contestant():
			if centre_hold and GameState.centre_square_closed:
				_hold(controller, home_position, pos, 0.5)
			else:
				_shadow_or_zone(controller, pos, null)
		else:
			_move_toward(home_position, pos, 0.5)
		return

	if holder == null:
		if _reaction_timer > 0.0:
			_reaction_timer -= delta
			if offball_flow:
				_shadow_or_zone(controller, pos, null)
			else:
				_move_toward(home_position, pos, 0.5)
		else:
			_think_loose_ball(controller, pos, team)
	elif holder.team == team:
		_think_support(controller, holder, pos, delta)
	else:
		_think_defend(controller, holder, pos)


## "Call for the ball" (Settings.PlayerControlMode.SINGLE_PLAYER — see
## FullGame._call_for_ball, which is the only caller and which has already
## decided the call succeeded by the time this is reached). Asks a carrying
## brain to handball to `receiver` instead of continuing its own carry.
##
## Deliberately routed through _think_carrying's existing _handball_pressed
## path rather than launching the ball directly: PlayerController._begin()
## captures a handball's aim from _wish_dir at the instant of the press, so
## pointing this brain's own movement intent at the receiver first IS the
## aiming mechanism. There is no second way to aim a handball, and building
## one would be a parallel disposal system with its own accuracy.
##
## The turn-then-release ordering is load-bearing: _wish_dir is written by
## PlayerController._update_locomotion, which runs *after* _update_charge
## reads wants_handball() within the same physics frame. A handball pressed
## on the same frame the aim changes would fire along the previous frame's
## _wish_dir — straight at goal, the direction _think_carrying was already
## running. The wind-up frames turn the intent first; the last one releases
## into it. Routed through the shared _pass_to so this and _think_carrying's
## own target pick can't drift on how an aimed disposal is aimed.
##
## Any kick this brain had committed to is abandoned: the two are mutually
## exclusive disposals and _update_charge would otherwise still be holding
## stance while the handball fires.
func request_handball_to(receiver: PlayerController) -> void:
	_pass_to(receiver, false)
	_kick_committed = false
	_kick_pressed = false
	_shot_frames = 0


func wish_direction(_controller: PlayerController) -> Vector3:
	return _move_dir


func gait() -> float:
	return _gait


func look_direction(_controller: PlayerController) -> Vector3:
	return _look


## One of the two nominated ruckmen, from the moment he is placed at the contest until it
## is over (a tap connects, or the window lapses): stand where he was put and face the
## ball, whatever the ball is doing. Playtest 2026-12-28: "the opposition ruckman does not
## compete for the ruck tap, it just goes for the ball/player". He used to be handled like
## any other man: while the umpire held the ball he walked back toward his kickoff slot, and
## the moment it was thrown up the ball was loose and he chased it, so he was 4-5 m from it,
## out of leap range (RUCK_CONTEST_JUMP_RANGE), when it topped out, and jumped (if at all)
## as it fell past him. A ruckman stays under it and goes up for it (wants_hit_out times
## the leap, PlayerController._ruck_reach carries him under the ball while he is in the air).
func _think_ruck_contest(controller: PlayerController, pos: Vector3) -> void:
	if not _ruck_stand.is_finite():
		_ruck_stand = pos
	var under := _ruck_stand
	if ball.is_airborne() and not ball.is_held and controller.current_action() != Tuning.Action.HIT_OUT:
		# The toss is up: step in under where it will top out (at most AI_RUCK_STEP of the
		# way from where he was put), so the leap's reach (PlayerController._ruck_reach) has
		# the ball to close on, not a ball a metre and a half off his shoulder.
		var top := ball.global_position + ball.linear_velocity \
			* (maxf(ball.linear_velocity.y, 0.0) / Tuning.GRAVITY)
		var flat := Vector3(top.x, _ruck_stand.y, top.z) - _ruck_stand
		under = _ruck_stand + flat.limit_length(Tuning.AI_RUCK_STEP)
		_move_toward(under, pos, 0.7)
	else:
		_move_toward(under, pos, 0.5)
	# Facing the other ruckman across the spot, as they stand at a real ball-up (Tuning's
	# RUCK_FACE_EACH_OTHER): the ball is between them, so it is still in front of him.
	var watched := ball.global_position
	if Tuning.RUCK_FACE_EACH_OTHER:
		var rival := controller.ruck_rival()
		if rival != null:
			watched = rival.global_position
	var to_ball := watched - pos
	to_ball.y = 0.0
	if to_ball.length() > 0.3:
		_look = to_ball.normalized()
	else:
		_look = Vector3.ZERO


## A ruckman reads the toss: once the ball is in the air in his reach he taps, after
## a reaction time (AI_RUCK_REACTION_*, scaled by reaction_scale like the loose-ball
## one), and not before the ball is no more than the leap's own length (HIT_OUT's
## contact) from topping out, so his palm arrives as the ball does. PlayerController._update_ruck_contest latches it and leaps at the ball's
## peak, exactly as it does for a human's RB; the contact is the same palm-and-ball
## geometry, so who wins is timing and reach, never a roll.
func wants_hit_out() -> bool:
	var me := _ruck_me
	if me == null or not is_instance_valid(me) or not me.is_ruck_contestant():
		_ruck_tapped = false
		_ruck_seen_at = -1
		return false
	if _ruck_tapped or ball == null or ball.is_held or not ball.is_airborne():
		return false
	var frame := Engine.get_physics_frames()
	if _ruck_seen_at < 0:
		_ruck_seen_at = frame
	# A higher toss than the usual one is gone up for later: contact is a fixed
	# HIT_OUT_CONTACT after the press, so press that long before the ball's top.
	var to_top := maxf(ball.linear_velocity.y, 0.0) / Tuning.GRAVITY
	if Tuning.AI_RUCK_TIMES_THE_TOP and to_top > Tuning.action_contact_time(Tuning.Action.HIT_OUT):
		return false
	var wait := Tuning.AI_RUCK_REACTION * reaction_scale * Engine.physics_ticks_per_second
	if frame - _ruck_seen_at < wait:
		return false
	_ruck_tapped = true
	return true


## Where the AI ruckman taps it: to the nearest teammate on the attacking side
## of him (a runner at least 4 m away, within 20 m), otherwise toward his goal.
func hit_out_aim(controller: PlayerController) -> Vector3:
	var best: PlayerController = null
	var best_d := 20.0
	for other in PlayerRegistry.all():
		if other == controller or other.team != controller.team or other.is_ruck_contestant():
			continue
		var to := other.global_position - controller.global_position
		to.y = 0.0
		var d := to.length()
		if d < 4.0 or d >= best_d or to.x * attack_direction <= 0.0:
			continue
		best_d = d
		best = other
	if best != null:
		var dir := best.global_position - controller.global_position
		dir.y = 0.0
		return dir.normalized()
	return Vector3(attack_direction, 0.0, 0.0)


func wants_kick() -> bool:
	return _kick_pressed


func wants_kick_execute() -> bool:
	return _kick_execute_pressed


func wants_handball() -> bool:
	return _handball_pressed


func wants_tackle() -> bool:
	return _tackle_wanted


func wants_mark_safe() -> bool:
	return _mark_safe_wanted


func wants_mark_running() -> bool:
	return _mark_running_wanted


func wants_mark_aggressive() -> bool:
	return _mark_aggressive_wanted


func wants_bounce() -> bool:
	return _bounce_pressed


# ── Decisions ────────────────────────────────────────────────────────

func _think_carrying(controller: PlayerController, delta: float, pos: Vector3) -> void:
	_decision_committed = true

	# 15 m rule (RULES_REFERENCE.md §1): bounce well before the umpire would
	# ping it (PlayerController.run_too_far_called fires at BOUNCE_INTERVAL).
	# Keep running the carry line — a bounce is taken on the move.
	if controller.carry_distance() >= Tuning.BOUNCE_INTERVAL * Tuning.AI_BOUNCE_AT_FRACTION:
		_bounce_pressed = true
		_move_toward(_goal_point(pos), pos, carry_gait_scale)
		return

	# An aimed disposal winding up — an accepted call for the ball
	# (request_handball_to) or this brain's own target pick (_pass_to). Turn
	# onto the receiver every frame of the wind-up; never fall through to
	# the goal-ward move below, or the disposal fires back toward goal on
	# the release frame (see _pass_to). A handball is a quick pivot (gait 0);
	# a kick jogs onto the line so the body keeps coming around.
	if _call_frames > 0:
		if not is_instance_valid(_call_receiver):
			_call_frames = 0
			_call_use_kick = false
			_call_charge = -1.0
		else:
			_call_frames -= 1
			var wind_up := float(_call_frames) / float(Engine.physics_ticks_per_second)
			var aim_at := _call_receiver.global_position
			if _call_use_kick:
				# Charge to the lead point once, on the first frame (the
				# distance to settle it on is known now), then keep the
				# point moving with the receiver through the turn and the hold.
				var charge := Tuning.AI_PASS_KICK_CHARGE
				if pass_lead:
					if _call_charge < 0.0:
						_call_charge = float(controller.pass_kick_for(_call_receiver, wind_up)["charge"])
					charge = _call_charge
					aim_at = controller.kick_lead_point(_call_receiver, charge,
						wind_up + Tuning.KICK_CHARGE_TIME * charge)
				_move_toward(aim_at, pos, 0.35)
				if _call_frames <= 0:
					_commit_kick(charge, aim_at, 0.3)
					_kick_receiver = _call_receiver if pass_lead else null
					pass_released.emit(_call_receiver, true)
			else:
				if pass_lead:
					aim_at = controller.handball_lead_point(_call_receiver, wind_up)
				_move_toward(aim_at, pos, 0.0)
				if _call_frames <= 0:
					_handball_pressed = true
					pass_released.emit(_call_receiver, false)
			if _call_frames <= 0:
				_call_receiver = null
				_call_use_kick = false
				_call_charge = -1.0
		return

	if _shot_frames > 0:
		_shot_frames -= 1
		var aim := _shot_point()
		_move_toward(aim, pos, Tuning.AI_SHOT_HOLD_GAIT)
		if _shot_frames <= 0:
			_commit_kick(_shot_charge_planned, _shot_aim_planned, Tuning.AI_SHOT_HOLD_GAIT)
		return

	if _kick_committed:
		# A pass keeps leading its receiver through the hold: the point it
		# aims at is where he'll be when the ball arrives, from now.
		if is_instance_valid(_kick_receiver):
			_kick_aim_point = controller.kick_lead_point(_kick_receiver,
				_kick_charge_planned, maxf(_kick_hold_timer, 0.0))
		_move_toward(_kick_aim_point, pos, _kick_hold_gait)
		_kick_pressed = true
		# The hold counts only while the stance can run. Through a stun or an
		# action it waits, or the boot gets just what is left of the planned
		# charge and the kick dribbles out short.
		if controller.is_disposal_held_up():
			return
		if _kick_hold_timer > 0.0:
			_kick_hold_timer -= delta
		else:
			# Stay "in stance" one last tick and pulse execute together, so
			# PlayerController sees wants_kick() and wants_kick_execute()
			# true on the same frame, as a human holding LT and tapping RT
			# would land it.
			_kick_execute_pressed = true
			_kick_committed = false
		return

	# Through his own kick or handball he holds the line and pace he struck it
	# on. Turning to run at goal there put that pace into the ball, and the kick
	# sailed past the man (mark_pass_check: released at 2.9 m/s, not 0.6).
	var action := controller.current_action()
	if action == Tuning.Action.KICK or action == Tuning.Action.HANDBALL:
		return

	var goal_point := _goal_point(pos)
	# The walk-back owns his feet; through anything else he keeps running.
	_move_toward(goal_point, pos, 0.0 if controller.is_retreating_from_mark() else carry_gait_scale)
	# Nothing can be started while the catch is still playing, he's stunned or
	# he's walking back off a mark, so nothing is decided until he's free, and then
	# on where everyone is by then. A kick committed early used to run its hold
	# timer anyway and dribbled out short (mark_pass_check).
	if controller.is_disposal_held_up():
		return

	# Straight-line distance to the goal LINE, not to the (possibly
	# lateral-biased) aim point — otherwise a strong boundary bias would
	# inflate this whenever the carrier isn't already over near that wing,
	# wrongly reading as "too far to shoot" for a player well within range
	# straight down the middle. Measured to the goal line itself
	# (Field.GOAL_LINE_INSET inside the oval's end), not the oval's end.
	var dist := absf(_goal_line_x() - pos.x)
	# A man shadowing him goal-side at the flow's gap is inside AI_PRESSURE_RADIUS
	# all the time, which took the shot away from every forward who was marked (the
	# all-AI match scored about 2 shots in 300 s against 3.5) and hurried every
	# carrier into a disposal the moment he got the ball. With the flow only a man
	# inside flow_pressure_radius pressures him.
	var pressure_radius := Tuning.AI_PRESSURE_RADIUS
	if offball_flow:
		pressure_radius = minf(pressure_radius, flow_pressure_radius)
	# A man with a mark or a free can't be tackled, so nobody is pressuring him
	# however close they stand (he was passing off set shots for the man beside him).
	var nearest := _nearest_opponent_distance(controller, pos)
	if controller.is_protected():
		nearest = INF
	var pressured := nearest < pressure_radius
	if _carry_from == Vector3.INF:
		_carry_from = pos
	var range_now := shot_range + Tuning.AI_SHOT_RANGE_EXTRA[shot_level]
	# A set shot is judged from the mark and kicked from the end of the walk-back.
	if controller.holds_set_shot_mark(Tuning.FIELD_LENGTH):
		range_now += Tuning.MARK_RETREAT_DISTANCE
	var shot_charge := _shot_charge(controller, pos) if dist <= range_now * 1.4 else 1.5
	var mouth := _shot_mouth_deg(pos)
	var angle_ok := mouth >= Tuning.AI_SHOT_MIN_MOUTH_DEG[shot_level]

	# A shot in range that this player can reach (past full charge it falls
	# short) beats going looking for a pass. A hard one (tight, long or closed
	# down) is centred to someone clearly better placed if there is one.
	# Otherwise square up to the goal (_shot_frames) and charge at a jog, or,
	# closed down, snap it. Past shot_range only a leg with something to spare
	# tries (charge under full).
	var long_shot := dist > shot_range
	if dist <= range_now and shot_charge <= 1.0 and angle_ok \
			and not (long_shot and shot_charge >= 0.999):
		var closed := nearest < minf(pressure_radius, Tuning.AI_SHOT_CLOSED_RADIUS[shot_level])
		var centre: PlayerController = null
		if closed or long_shot or mouth < Tuning.AI_SHOT_TIGHT_MOUTH_DEG:
			centre = _centre_option(controller, pos)
		if centre != null:
			_pass_to(centre, pos.distance_to(centre.global_position) >= Tuning.AI_KICK_MIN)
			return
		if not closed:
			_shot_frames = Tuning.AI_SHOT_TURN_FRAMES
			_shot_charge_planned = shot_charge
			_shot_aim_planned = _shot_aim(controller, pos, false)
			_move_toward(_shot_point(), pos, Tuning.AI_SHOT_HOLD_GAIT)
			return
		if pos.distance_to(_shot_point()) <= Tuning.AI_SNAP_RANGE[shot_level]:
			_commit_kick(shot_charge, _shot_aim(controller, pos, true), carry_gait_scale)
			return

	# A run-and-carry side takes the ground in front of it first (the shot above
	# still comes before this, and a man closing ends the run).
	if run_carry > 0.0 and not controller.is_protected() \
			and nearest >= Tuning.COACH_CARRY_SPACE \
			and pos.distance_to(_carry_from) < run_carry:
		return

	# Otherwise look for the best teammate to give it to (see
	# _best_disposal_target). Handball inside AI_HANDBALL_MAX, kick past it.
	var mate := _best_disposal_target(controller, pos, pressured)
	if mate != null:
		# With the off-ball flow the team is close around him, so an unpressured
		# carrier hands off only to a teammate within flow_handball_free and
		# kicks to anyone further (a handball for every pass is 1.0 to 1.5 of
		# them a kick, against the real 0.5).
		var hand_max := handball_max
		if offball_flow and not pressured:
			hand_max = minf(hand_max, handball_free)
		# A kick shorter than AI_KICK_MIN is no kick at all (2026-12-23 playtest: "the CPU
		# is kicking it too short, or into me"): under 15 m it is not even a mark, so
		# the unpressured carrier's 10-17 m "kicks" became a short ball at a man's
		# feet. That range is a handball now, and a kick only goes long enough to be a
		# real one.
		var pass_dist := pos.distance_to(mate.global_position)
		_pass_to(mate, pass_dist > hand_max and pass_dist >= Tuning.AI_KICK_MIN)
		return

	# Nothing worth aiming at — the original blind fallback. Under pressure
	# in range, a snap at goal: no squaring up, but at the goal's centre with
	# the charge for the distance (it was a 0.4 charge down the carry line,
	# which dribbled out short from anywhere past ~25 m).
	if pressured:
		if dist <= range_now * 1.4 and angle_ok:
			_commit_kick(minf(shot_charge, 1.0), _shot_aim(controller, pos, true), carry_gait_scale)
		else:
			_handball_pressed = true


func _think_loose_ball(controller: PlayerController, pos: Vector3, team: Tuning.Team) -> void:
	# While the ball is still in flight, chase where it's actually going to
	# land rather than where it currently is — a kick can hang for well
	# over a second, and "run at the ball's current position" means
	# chasing a moving target across the ground the whole way instead of
	# meeting it. This is what P1 called converging on the drop zone, and
	# it's the difference between a receiver who's already standing under
	# a long kick when it arrives and one who's still three strides away.
	# Grounded (non-airborne) loose balls have no arc to anticipate, so
	# those still chase the live position. In the air, the spot is where the
	# ball comes down through the hands' height, not where it would land.
	var chase_point := ball.predicted_landing_position(controller.catch_point_position().y - pos.y) \
		if ball.is_airborne() else ball.global_position
	if _is_closest_teammate_to(controller, team, chase_point):
		_decision_committed = true
		# Audit point 5: still go, but don't sprint-commit into a race an
		# opponent has clearly already won — ease to a contain gait so we
		# arrive balanced for the spill instead of overrunning it.
		var lost_race := _nearest_opponent_distance_to(controller, chase_point) \
			< pos.distance_to(chase_point) - Tuning.AI_LOOSE_BALL_CEDE_MARGIN
		_move_toward(chase_point, pos, 0.7 if lost_race else 1.0)
		# Close enough to a ball still in the air that holding up for a
		# catch beats running through where it currently is — the same
		# reach test PlayerController._update_aerial_contest itself uses,
		# just gated a little earlier by range so the AI commits from a
		# sensible distance rather than at the very last instant.
		if ball.is_airborne() and pos.distance_to(ball.global_position) <= Tuning.MARK_CONTEST_RANGE:
			if use_mark_cue_model:
				_think_mark_tier(controller)
			elif not (Tuning.AI_MARK_PACK_LEAP and _think_pack_leap(controller)):
				_mark_safe_wanted = true
	elif offball_flow:
		_loose_flow(controller, pos, team, chase_point)
	else:
		_move_toward(home_position + _spacing_push(controller, pos), pos, 0.5)


## Tuning.AI_MARK_USE_CUE_MODEL's marking. A fixed rule picks the tier and
## the cue only says WHEN to press it — the catch itself is still the
## controller's reach + timing test, same as for a human:
##  - Contested (an opponent within MARK_CONTEST_RANGE of the ball) on a
##    live kick flight: leap. Aggressive's wider reach gets there before a
##    Safe hold does, which is that tier's whole point in a contest. Tapped
##    the frame the MLP cue says press now (MarkCueModel.cue_press_now,
##    press gate included); nothing is held while waiting, or Safe would
##    take the ball first and the leap never happen. If the ball reaches
##    Safe's reach without the cue having fired, fall back to Safe.
##  - Moving faster than JOG_SPEED, and the ball's straight-line closest
##    approach comes well inside Running's reach: take it in stride — hold
##    nothing (an AI's Safe hold is unconditional and would take the ball
##    at Safe's much wider reach first), tap Running once live_mark_prompt()
##    says Running. No model here: Running's analytic timing beat the
##    trained one on the probe grid (docs/ML_AI_AUDIT.md §9), and "in
##    reach" IS its press-now. If the ball turns out to pass wide, Safe
##    takes over once it's no longer closing.
##  - Otherwise: Safe, exactly as with the flag off.
## No learned "is this catchable" — a leap at an uncatchable ball is a real
## whiff, the risk a human takes too. That's one reason this is off.
func _think_mark_tier(controller: PlayerController) -> void:
	if _leap_timer > 0.0:
		return
	var to_ball := ball.global_position - controller.catch_point_position()
	var closing := ball.linear_velocity - controller.velocity
	var contested := ball.is_kick_flight() and \
		_nearest_opponent_distance_to(controller, ball.global_position) <= Tuning.MARK_CONTEST_RANGE
	if contested:
		if MarkCueModel.cue_press_now(controller, ball, Tuning.Action.MARK_AGGRESSIVE, MarkCueModel.CueSource.MLP):
			_mark_aggressive_wanted = true
			_leap_timer = Tuning.ACTION_DURATION[Tuning.Action.MARK_AGGRESSIVE]
			return
		if to_ball.length() > Tuning.MARK_CATCH_RADIUS * Tuning.MARK_SAFE_REACH_SCALE + Tuning.MARK_ASSIST_RADIUS_BONUS:
			return
	elif Vector2(controller.velocity.x, controller.velocity.z).length() > Tuning.JOG_SPEED \
			and to_ball.dot(closing) < 0.0 \
			and _closest_approach(to_ball, closing) <= Tuning.AI_MARK_RUNNING_TAKE_FRACTION \
				* (Tuning.MARK_CATCH_RADIUS * Tuning.MARK_RUNNING_REACH_SCALE + Tuning.MARK_ASSIST_RADIUS_BONUS):
		_mark_running_wanted = controller.live_mark_prompt(ball) == Tuning.Action.MARK_RUNNING
		return
	_mark_safe_wanted = true


## Tuning.AI_MARK_PACK_LEAP: a contested kick (an opponent within
## MARK_CONTEST_RANGE of the ball) is leapt for on the shipped cue's
## countdown, _think_mark_tier's contested branch on MARK_CUE_SOURCE rather
## than the dev-only MLP. True when it has handled this frame (leapt, or
## is holding off Safe so the leap isn't pre-empted: a Safe hold takes the
## ball at Safe's wider reach first); false to fall back to Safe.
func _think_pack_leap(controller: PlayerController) -> bool:
	if _leap_timer > 0.0:
		return true
	if not ball.is_kick_flight() 			or _nearest_opponent_distance_to(controller, ball.global_position) > Tuning.MARK_CONTEST_RANGE:
		return false
	if MarkCueModel.cue_press_now(controller, ball, Tuning.Action.MARK_AGGRESSIVE, Tuning.MARK_CUE_SOURCE):
		_mark_aggressive_wanted = true
		_leap_timer = Tuning.ACTION_DURATION[Tuning.Action.MARK_AGGRESSIVE]
		return true
	var to_ball := ball.global_position - controller.catch_point_position()
	return to_ball.length() > Tuning.MARK_CATCH_RADIUS * Tuning.MARK_SAFE_REACH_SCALE + Tuning.MARK_ASSIST_RADIUS_BONUS


## Closest distance between the ball and the catch point if both carried on
## at their current relative velocity — straight lines, no gravity: a
## tier-choice heuristic, not a resolution test.
static func _closest_approach(to_ball: Vector3, closing: Vector3) -> float:
	var speed_sq := closing.length_squared()
	if speed_sq < 0.0001:
		return to_ball.length()
	var t := maxf(0.0, -to_ball.dot(closing) / speed_sq)
	return (to_ball + closing * t).length()


func _think_support(controller: PlayerController, holder: PlayerController, pos: Vector3,
		delta: float) -> void:
	if offball_runs and holder != controller:
		# A brain that wasn't supporting last frame (it was chasing, defending
		# or in a stoppage) starts fresh: no stale run, a ranking at once.
		var frame := Engine.get_physics_frames()
		if frame - _lead_frame > 2:
			_lead_timer = 0.0
			_lead_runner = false
		_lead_frame = frame
		_lead_timer -= delta
		if _lead_timer <= 0.0:
			# Staggered so a team's brains don't all re-rank on one frame.
			_lead_timer = Tuning.AI_LEAD_RECHECK * randf_range(0.8, 1.2)
			_lead_runner = _is_lead_runner(controller, holder, pos)
		if _lead_runner:
			var run_to := _lead_run_target(controller, holder, pos)
			run_to += _spacing_push(controller, pos) * 0.5
			if _learned_run(controller, pos, run_to):
				return
			_move_toward(run_to, pos, Tuning.AI_LEAD_GAIT)
			return
	else:
		_lead_runner = false
	var target := _take_side(controller, _pulled(support_pull))
	# Half-weighted, not a full lean onto _lateral_target_z(pos) — a
	# support run is already anchored between home_position and the ball;
	# fully overriding its own Z with the boundary lean would fight that
	# anchor rather than just colouring it toward the team's preference.
	target.z = lerpf(target.z, _lateral_target_z(pos), minf(0.5 + absf(width_pref), 0.9))
	# Audit point 4: spread off the nearest teammate so support runs don't
	# stack onto the same point.
	target += _spacing_push(controller, pos)
	if _learned_run(controller, pos, _inside_ground(target)):
		return
	if offball_flow:
		_hold(controller, _inside_ground(target), pos, 0.6)
	else:
		_move_toward(target, pos, 0.6)


## Is `mate_pos` somebody the carrier at `holder_pos` could be given a lead run:
## far enough from him to be a real option, near enough to be in the play,
## and not well behind him (a run goes forward).
func _lead_candidate(mate_pos: Vector3, holder_pos: Vector3) -> bool:
	var to_mate := mate_pos - holder_pos
	to_mate.y = 0.0
	var d := to_mate.length()
	if d < Tuning.AI_LEAD_MIN_DIST or d > Tuning.AI_LEAD_MAX_DIST:
		return false
	return to_mate.x * attack_direction >= -Tuning.AI_LEAD_BEHIND_ALLOWANCE


## The space the carrier's runners are sent to: straight ahead of him.
func _lead_zone(holder: PlayerController) -> Vector3:
	var h := holder.global_position
	return Vector3(h.x + attack_direction * Tuning.AI_LEAD_AHEAD, 0.0, h.z)


## True if this player is one of the AI_LEAD_RUNNERS candidates nearest the
## space ahead of the carrier. Every brain works the same ranking out for
## itself (no one tells anyone to run), so it is a pure function of where
## everyone is, and the teams agree on who goes.
func _is_lead_runner(controller: PlayerController, holder: PlayerController, pos: Vector3) -> bool:
	var holder_pos := holder.global_position
	if not _lead_candidate(pos, holder_pos) or controller.is_ruck_contestant() 			or controller.ruck_contest_locked():
		return false
	var zone := _lead_zone(holder)
	var mine := Vector2(pos.x - zone.x, pos.z - zone.z).length()
	var rank := 0
	for mate in PlayerRegistry.all():
		if mate == controller or mate == holder or mate.team != controller.team 				or mate.is_ragdolled():
			continue
		var mp := mate.global_position
		if not _lead_candidate(mp, holder_pos):
			continue
		if Vector2(mp.x - zone.x, mp.z - zone.z).length() < mine:
			rank += 1
			if rank >= lead_runners:
				return false
	return true


## Where a lead runner heads: AI_LEAD_AHEAD ahead of the carrier and
## AI_LEAD_LATERAL out to the side he is already on (alternating by identity
## if he is level with the carrier), shifted further out if an opponent is
## on the spot, and kept inside the ground.
func _lead_run_target(controller: PlayerController, holder: PlayerController, pos: Vector3) -> Vector3:
	var zone := _lead_zone(holder)
	var dz := pos.z - zone.z
	var side := signf(dz) if absf(dz) > 0.5 else (1.0 if controller.get_instance_id() % 2 == 0 else -1.0)
	var target := Vector3(zone.x, 0.0, zone.z + side * Tuning.AI_LEAD_LATERAL)
	if _nearest_opponent_distance_to(controller, target) < Tuning.AI_PRESSURE_RADIUS:
		target.z += side * Tuning.AI_LEAD_OPEN_SHIFT
	if width_pref < 0.0:
		target.z = lerpf(target.z, 0.0, -width_pref * Tuning.COACH_WIDTH_PULL)
	elif width_pref > 0.0:
		target.z = lerpf(target.z, side * Tuning.FIELD_HALF_WIDTH * Tuning.COACH_WIDE_LANE,
			width_pref * Tuning.COACH_WIDTH_PULL)
	target.x = clampf(target.x, -Tuning.FIELD_HALF_LENGTH + 6.0, Tuning.FIELD_HALF_LENGTH - 6.0)
	target.z = clampf(target.z, -Tuning.FIELD_HALF_WIDTH + 5.0, Tuning.FIELD_HALF_WIDTH - 5.0)
	return target


func _think_defend(controller: PlayerController, holder: PlayerController, pos: Vector3) -> void:
	if _is_closest_teammate_to(controller, controller.team, holder.global_position):
		_decision_committed = true
		_move_toward(holder.global_position, pos, minf(press_intensity, 1.0))
		# Audit point 5: commit the tackle only when in range AND actually
		# staying with the carrier. Lunging at someone pulling away faster
		# than we close is a near-certain miss that just takes us out of the
		# play — hold the chase instead.
		var in_range := pos.distance_to(holder.global_position) \
			<= Tuning.TACKLE_RADIUS * 1.2 * press_intensity
		var keeping_up := controller.speed() + Tuning.AI_TACKLE_CLOSING_MARGIN >= holder.speed()
		# A new carrier is left alone for flow_press_delay first: the defender
		# has to see him have it. A shadow two metres from his man was
		# tackling the receiver the frame the ball arrived.
		if offball_flow:
			if holder != _press_holder:
				_press_holder = holder
				_press_wait = flow_press_delay * reaction_scale * press_delay_scale \
				* randf_range(0.75, 1.25)
			_press_wait = maxf(_press_wait - 1.0 / Engine.physics_ticks_per_second, 0.0)
			keeping_up = keeping_up and _press_wait <= 0.0
		_tackle_wanted = in_range and keeping_up
	elif second_press and pos.distance_to(holder.global_position) <= Tuning.COACH_SECOND_PRESS_RANGE \
			and SpatialQuery.rank_on_team(controller, controller.team, holder.global_position) == 1:
		_decision_committed = true
		_move_toward(holder.global_position, pos, 1.0)
		_tackle_wanted = pos.distance_to(holder.global_position) <= Tuning.TACKLE_RADIUS * 1.2
	elif offball_flow:
		_shadow_or_zone(controller, pos, holder)
	else:
		_move_toward(home_position + _spacing_push(controller, pos), pos, 0.5)


## Team Edit expansion (Ball Movement preference — see Settings.
## BallMovementPreference): pulls a lateral world Z target toward whichever
## boundary `pos` is already nearer to, scaled by lateral_bias — 0 keeps it
## dead through the corridor, 1 commits fully to that wing. Shared by
## _think_carrying (where a carrier aims to dispose) and _think_support
## (where an off-ball teammate runs) so one number governs both halves of
## "how this team prefers to move the ball" instead of two independently-
## tuned ones.
func _lateral_target_z(pos: Vector3) -> float:
	var side := signf(pos.z) if absf(pos.z) > 0.01 else 1.0
	var boundary_z := side * Tuning.FIELD_HALF_WIDTH * Tuning.AI_BOUNDARY_LEAN_FRACTION
	return lerpf(0.0, boundary_z, lateral_bias)


func _commit_kick(charge_fraction: float, aim_point: Vector3, hold_gait: float) -> void:
	_kick_committed = true
	_kick_receiver = null   # a pass sets it right after; a shot has none
	_kick_aim_point = aim_point
	_kick_hold_gait = hold_gait
	_kick_charge_planned = charge_fraction
	_kick_hold_timer = Tuning.KICK_CHARGE_TIME * charge_fraction
	_kick_pressed = true


## The goal line this brain attacks (x).
func _goal_line_x() -> float:
	return attack_direction * (Tuning.FIELD_HALF_LENGTH - Field.GOAL_LINE_INSET)


## Where a shot at goal aims: the middle of the goal, on the line. Not
## _goal_point's lateral-biased carry line, which a team on a wing-heavy
## Ball Movement setting would have kicked wide of the posts.
func _shot_point() -> Vector3:
	return Vector3(_goal_line_x(), 0.0, 0.0)


## The angle the goal mouth (between the two goal posts) fills from `pos`,
## degrees: ~10 from 35 m straight in front, under 4 from deep in a pocket.
## A shot needs Tuning.AI_SHOT_MIN_MOUTH_DEG of it (by shot_level). The range check alone
## measures down the ground, so the AI shot from anywhere near the line,
## the boundary included.
func _shot_mouth_deg(pos: Vector3) -> float:
	var half := Tuning.GOAL_POST_SEPARATION * 0.5
	var a := Vector3(_goal_line_x(), 0.0, -half) - pos
	var b := Vector3(_goal_line_x(), 0.0, half) - pos
	a.y = 0.0
	b.y = 0.0
	if a.length_squared() < 0.01 or b.length_squared() < 0.01:
		return 180.0
	return rad_to_deg(a.angle_to(b))


## The teammate to centre it to instead of having a hard shot: clearly better
## placed (a wider view of the goal, Tuning's AI_CENTRE_*), free, with a clear
## lane. The widest view wins. null when nobody is, and then he has the shot.
func _centre_option(controller: PlayerController, pos: Vector3) -> PlayerController:
	var best: PlayerController = null
	var best_mouth := maxf(_shot_mouth_deg(pos) * Tuning.AI_CENTRE_BETTER,
		Tuning.AI_CENTRE_MIN_MOUTH_DEG)
	for mate in PlayerRegistry.all():
		if mate == controller or mate.team != controller.team:
			continue
		var at := mate.global_position
		var d := Vector2(at.x - pos.x, at.z - pos.z).length()
		if d < Tuning.AI_DISPOSAL_MIN or d > kick_max:
			continue
		var mouth := _shot_mouth_deg(at)
		if mouth <= best_mouth \
				or _nearest_opponent_distance_to(controller, at) < Tuning.AI_CENTRE_FREE \
				or _lane_blocked(controller, pos, at):
			continue
		best = mate
		best_mouth = mouth
	return best


## Where this shot really goes: the goal's centre moved along the line by
## an aim error that grows with the distance (AI_SHOT_AIM_SD_*), shrinks
## with the kicker's own kicking accuracy, and grows under pressure. Every
## AI shot from inside 35 m went through (goal_kick_check.gd, 2026-12-04):
## the skill spread alone (_apply_kick_accuracy, under 2.5 degrees at the
## default accuracy) can't miss a 6.4 m goal from there. A kick's accuracy
## is a skill roll by design (KICK_ACCURACY_MAX_SPREAD_DEG); contests stay
## physics (RULES_REFERENCE §3).
func _shot_aim(controller: PlayerController, pos: Vector3, pressured: bool) -> Vector3:
	var to_goal := _shot_point() - pos
	to_goal.y = 0.0
	var dist := to_goal.length()
	var sd := Tuning.AI_SHOT_AIM_SD_BASE_DEG 		+ Tuning.AI_SHOT_AIM_SD_PER_10M_DEG * maxf(dist - Tuning.AI_SHOT_AIM_SD_FROM, 0.0) / 10.0
	sd *= lerpf(Tuning.AI_SHOT_AIM_SKILL_SCALE.x, Tuning.AI_SHOT_AIM_SKILL_SCALE.y,
		clampf(controller.kick_accuracy, 0.0, 1.0))
	if pressured:
		sd *= Tuning.AI_SHOT_AIM_PRESSURE_SCALE
	var err := deg_to_rad(clampf(randfn(0.0, sd), -3.0 * sd, 3.0 * sd))
	# Where that line crosses the goal line (the aim point stays on it).
	var dir := to_goal.rotated(Vector3.UP, err)
	if absf(dir.x) < 0.001:
		return _shot_point()
	var along := (_goal_line_x() - pos.x) / dir.x
	return Vector3(_goal_line_x(), 0.0, pos.z + dir.z * along)


## The charge that carries a shot from `pos` through the goal's centre to
## Tuning.AI_SHOT_CARRY_PAST beyond the line, by the controller's own
## flight model (charge_for_distance). 1.5 means out of reach: even a full
## charge comes down short of the line plus a metre.
func _shot_charge(controller: PlayerController, pos: Vector3) -> float:
	var to_goal := _shot_point() - pos
	to_goal.y = 0.0
	var need := to_goal.length() * (1.0 + Tuning.AI_SHOT_CARRY_PAST / maxf(absf(to_goal.x), 1.0))
	var charge := controller.charge_for_distance(need)
	if charge >= 0.999 and controller.charge_for_distance(to_goal.length() + 1.0) >= 0.999:
		return 1.5
	return charge


## PlayerBrain: a committed kick's target (a shot's goal centre, a pass's
## receiver), which PlayerController steers the aim at through the stance.
func kick_aim_point() -> Variant:
	return _kick_aim_point if _kick_committed else null


## The point a carry aims at: the goal line at this player's lateral-biased
## Z (see _lateral_target_z). Extracted because the 15 m-bounce early
## return and the main carry path both build it.
func _goal_point(pos: Vector3) -> Vector3:
	return Vector3(
		attack_direction * Tuning.FIELD_HALF_LENGTH, 0.0, _lateral_target_z(pos))


## Wind up an aimed disposal to `receiver`: point the body at them for a
## few physics frames (AI_AIM_TURN_FRAMES_*) before releasing, because
## PlayerController captures a handball's aim from _wish_dir at the press
## and an AI kick's from body facing at stance start — the turn has to lead
## the release. A kick gets the longer wind-up, since its aim locks the
## instant stance begins and can't be nudged afterward. Shared by
## request_handball_to (external call for the ball) and _think_carrying's
## own target pick.
func _pass_to(receiver: PlayerController, use_kick: bool) -> void:
	_call_receiver = receiver
	_call_frames = Tuning.AI_AIM_TURN_FRAMES_KICK if use_kick \
		else Tuning.AI_AIM_TURN_FRAMES_HANDBALL
	_call_use_kick = use_kick


## Audit point 1: when a shot at goal isn't on, pick the teammate to give
## it to. Scores every teammate on the three things the brief named —
##   forward:  dot(dir to them, dir to goal) — moves it on, not backwards
##   open:     nearest opponent to THEM — of two mates level, the free one
##   dist:     shorter is safer
## and rejects anyone too close to be a real option, too far to reach,
## behind (unless pressured leaves nothing else), or with an opponent
## standing in the pass line. Returns null when nothing clears
## AI_DISPOSAL_SCORE_FLOOR, and the caller keeps running / falls back to
## its old blind disposal.
func _best_disposal_target(controller: PlayerController, pos: Vector3,
		pressured: bool) -> PlayerController:
	var to_goal := Vector3(attack_direction, 0.0, 0.0)
	var best: PlayerController = null
	var best_score := Tuning.AI_DISPOSAL_SCORE_FLOOR
	for mate in PlayerRegistry.all():
		if mate == controller or mate.team != controller.team:
			continue
		var to_mate := mate.global_position - pos
		to_mate.y = 0.0
		var d := to_mate.length()
		if d < Tuning.AI_DISPOSAL_MIN or d > kick_max:
			continue
		var forwardness := (to_mate / d).dot(to_goal)
		if forwardness < min_forward and not pressured:
			continue
		if _lane_blocked(controller, pos, mate.global_position):
			continue
		var openness := clampf(
			_nearest_opponent_distance_to(controller, mate.global_position) \
			/ (Tuning.AI_PRESSURE_RADIUS * 2.0), 0.0, 1.0)
		var dist_term := clampf(1.0 - (d - Tuning.AI_DISPOSAL_MIN) \
			/ (kick_max - Tuning.AI_DISPOSAL_MIN), 0.0, 1.0)
		var lean_weight := Tuning.COACH_ATTACK_FORWARD_WEIGHT * maxf(formation_lean, 0.0)
		var score := (disposal_w_forward + lean_weight) * maxf(forwardness, 0.0) \
			+ (disposal_w_open - lean_weight) * openness \
			+ Tuning.AI_DISPOSAL_W_DIST * dist_term
		if score > best_score:
			best_score = score
			best = mate
	return best


## Cheap "is an opponent standing in the pass lane" test for
## _best_disposal_target — perpendicular distance from each opponent to the
## from->to segment, counting only those whose projection lands between the
## endpoints. Not a physics ray; just enough to stop the AI drilling a
## disposal into someone.
func _lane_blocked(controller: PlayerController, from: Vector3, to: Vector3) -> bool:
	return SpatialQuery.lane_blocked(from, to, Tuning.AI_LANE_BLOCK_RADIUS, controller.team)


# ── Off-ball flow (Tuning.AI_OFFBALL_FLOW) ───────────────────────────

## What a player with no ball to chase and no ball to support does: shadow his
## man if the man is in the play (Tuning.AI_FLOW_MATCHUPS, off by default, or a
## side set up attacking or defensive), else hold his zone. `holder` is the opposing
## carrier, or null (a loose ball, a stoppage); the carrier himself is the
## nearest teammate's to press, so he is never a man here.
func _shadow_or_zone(controller: PlayerController, pos: Vector3, holder: PlayerController) -> void:
	var man := _matchup_for(controller) if man_on_man or formation_lean != 0.0 else null
	if man != null and man != holder and not man.is_ragdolled():
		var from_ball := Vector2(man.global_position.x - ball.global_position.x,
			man.global_position.z - ball.global_position.z).length()
		if from_ball <= flow_man_range:
			_shadow(controller, man, pos)
			return
	var pull := carrier_pull if holder != null else zone_pull
	var spot := _take_side(controller, _zone_anchor(pull)) + _spacing_push(controller, pos)
	if _learned_run(controller, pos, spot):
		return
	_hold(controller, spot, pos, 0.5)


## The opposite number this player shadows (TeamFormation.mirror_roster_index),
## or the nearest opponent for a body not spawned from a formation. Looked up
## about twice a second, not every frame: it only changes when somebody goes
## down.
func _matchup_for(controller: PlayerController) -> PlayerController:
	var frame := Engine.get_physics_frames()
	if frame >= _matchup_frame or not is_instance_valid(_matchup):
		_matchup_frame = frame + 30 + controller.get_instance_id() % 17
		var other := Tuning.Team.AWAY if controller.team == Tuning.Team.HOME else Tuning.Team.HOME
		_matchup = null
		if controller.formation_index >= 0:
			_matchup = PlayerRegistry.by_formation(other,
				TeamFormation.mirror_roster_index(controller.formation_index))
		if _matchup == null:
			_matchup = SpatialQuery.nearest_opponent(controller)
	return _matchup


## Stand AI_FLOW_MARK_GAP (looser or tighter with press_intensity) on the goal
## side of `man`, the side he is attacking (an attacking formation takes the
## other side, in front of him), and stay there as he moves: at his
## own pace plus AI_FLOW_CATCHUP per metre of lag, pacing while he is still.
func _shadow(controller: PlayerController, man: PlayerController, pos: Vector3) -> void:
	var gap := Tuning.COACH_SIDE_GAP if formation_lean != 0.0 \
		else flow_mark_gap / maxf(press_intensity, 0.5)
	var side := 1.0 if formation_lean > 0.0 else -1.0
	var spot := _inside_ground(man.global_position + Vector3(side * attack_direction, 0.0, 0.0) * gap)
	if _learned_run(controller, pos, spot):
		return
	var lag := Vector2(spot.x - pos.x, spot.z - pos.z).length()
	var man_speed := man.speed()
	if man_speed < Tuning.AI_FLOW_LOOK_SPEED and lag <= Tuning.AI_FLOW_HOLD_RADIUS * 1.5:
		_hold(controller, spot, pos, Tuning.AI_FLOW_HOLD_GAIT)
		return
	_move_toward(spot, pos, Tuning.gait_for_speed(man_speed + lag * Tuning.AI_FLOW_CATCHUP))
	_face_ball(controller, pos)


## A loose ball's second player: the second closest teammate, inside
## AI_FLOW_FALL_RANGE, goes to the fall of it and stops AI_FLOW_FALL_STOP short;
## everyone else shadows or holds his zone. `chase_point` is where the closest
## teammate is going (the landing spot of a ball still in the air).
func _loose_flow(controller: PlayerController, pos: Vector3, team: Tuning.Team,
		chase_point: Vector3) -> void:
	var gap := Vector2(chase_point.x - pos.x, chase_point.z - pos.z).length()
	if gap <= Tuning.AI_FLOW_FALL_RANGE and SpatialQuery.rank_on_team(controller, team, chase_point) == 1:
		var back := pos - chase_point
		back.y = 0.0
		var side := back.normalized() if back.length_squared() > 0.01 else Vector3(-attack_direction, 0.0, 0.0)
		_hold(controller, _inside_ground(chase_point + side * Tuning.AI_FLOW_FALL_STOP), pos,
			Tuning.AI_FLOW_FALL_GAIT)
		return
	_shadow_or_zone(controller, pos, null)


## Learned positioning: true when the policy has taken this frame's off-ball run
## over from `base`, the spot today's AI was about to send him to. False, having
## done nothing, when there's no policy, when play isn't live, for a ruckman, or
## when the choice is KEEP. It decides every AI_DQL_INTERVAL and holds the
## choice between; the spot it means is worked out afresh each frame.
## Chasing the ball, pressing the carrier, marking and tackling never come here.
func _learned_run(controller: PlayerController, pos: Vector3, base: Vector3) -> bool:
	if policy == null or GameState.phase != GameState.Phase.PLAY \
			or controller.is_ruck_contestant() or controller.ruck_contest_locked():
		return false
	if policy.leading:
		# A new man on the ball, or none he can lead for: he chooses afresh.
		var holder := ball.holder()
		if holder != _dql_holder or not _can_lead(controller, pos):
			_dql_holder = holder
			_dql_next_frame = 0
		if not _can_lead(controller, pos):
			return false
	var frame := Engine.get_physics_frames()
	if frame >= _dql_next_frame:
		# The first wait is shortened by his number, so 36 players don't all think
		# on one frame from then on.
		var stagger := 0 if _dql_next_frame > 0 else maxi(controller.formation_index, 0)
		_dql_next_frame = frame + policy.interval_frames - stagger % policy.interval_frames
		_dql_choice = policy.choose(controller,
			DqlState.build(controller, ball, attack_direction, home_position, base))
	if _dql_choice == DqlState.Choice.KEEP:
		return false
	var target := DqlState.target_for(_dql_choice, controller, ball, attack_direction, base)
	# A leading run is run as hard as today's leads are.
	var gait := Tuning.AI_LEAD_GAIT if policy.leading else Tuning.AI_DQL_GAIT
	_move_toward(target, pos, _effort(controller, gait,
		Vector2(target.x - pos.x, target.z - pos.z).length()))
	_face_ball(controller, pos)
	return true


## A teammate has the ball and this player is near enough to be kicked to.
func _can_lead(controller: PlayerController, pos: Vector3) -> bool:
	var holder := ball.holder() as PlayerController
	return holder != null and holder != controller and holder.team == controller.team \
		and pos.distance_to(holder.global_position) <= Tuning.AI_DQL_LEAD_RANGE


## Where a player with no man stands: his formation slot pulled `pull` of the
## way to the ball, so a side's shape follows the ball instead of snapping back
## to the kickoff layout the moment the other team has it.
func _zone_anchor(pull: float) -> Vector3:
	return _inside_ground(_pulled(pull))


## home_position pulled `pull` of the way to the ball. A side that leans
## (formation_lean) goes up or down the ground unevenly: see Tuning's COACH
## TACTICS.
func _pulled(pull: float) -> Vector3:
	var out := home_position.lerp(ball.global_position, pull)
	if formation_lean != 0.0:
		var ahead := ball.global_position.x - home_position.x
		var eager := (ahead * attack_direction > 0.0) == (formation_lean > 0.0)
		var factor := lerpf(1.0, Tuning.COACH_LEAN_EAGER if eager \
			else Tuning.COACH_LEAN_RELUCTANT, absf(formation_lean))
		out.x = home_position.x + ahead * pull * factor
	return out


## `spot`, moved to this side's side of the opposite number if he is near it:
## in front of him (attacking) or between him and the goal we defend (defensive).
func _take_side(controller: PlayerController, spot: Vector3) -> Vector3:
	if formation_lean == 0.0 or not offball_flow:
		return spot
	var man := _matchup_for(controller)
	if man == null or man.is_ragdolled() or Vector2(man.global_position.x - spot.x,
			man.global_position.z - spot.z).length() > Tuning.COACH_SIDE_RANGE:
		return spot
	var side := signf(formation_lean) * attack_direction
	var gap := Tuning.COACH_SIDE_GAP * absf(formation_lean)
	if (spot.x - man.global_position.x) * side < gap:
		spot.x = man.global_position.x + side * gap
	return _inside_ground(spot)


## `p` on the turf, kept a few metres inside the boundary.
static func _inside_ground(p: Vector3) -> Vector3:
	return Vector3(
		clampf(p.x, -Tuning.FIELD_HALF_LENGTH + 4.0, Tuning.FIELD_HALF_LENGTH - 4.0), 0.0,
		clampf(p.z, -Tuning.FIELD_HALF_WIDTH + 3.0, Tuning.FIELD_HALF_WIDTH - 3.0))


## Be at `target` without standing in it. Outside AI_FLOW_HOLD_RADIUS go there at
## `gait_value`. Inside it pace to and fro across the line to the ball (a point
## swaying about the target, AI_FLOW_HOLD_PERIOD seconds a sway, each player on
## his own phase) at AI_FLOW_HOLD_GAIT, facing the ball. _move_toward alone
## stops inside its dead zone, and a stopped player was a statue.
func _hold(controller: PlayerController, target: Vector3, pos: Vector3, gait_value: float) -> void:
	var to_target := target - pos
	to_target.y = 0.0
	if to_target.length() > Tuning.AI_FLOW_HOLD_RADIUS:
		_move_toward(target, pos, _effort(controller, gait_value, to_target.length()))
		_face_ball(controller, pos)
		return
	var to_ball := ball.global_position - pos
	to_ball.y = 0.0
	var along := to_ball.normalized() if to_ball.length_squared() > 1.0 \
		else Vector3(attack_direction, 0.0, 0.0)
	var across := Vector3(-along.z, 0.0, along.x)
	var phase := _sway * TAU / Tuning.AI_FLOW_HOLD_PERIOD + float(controller.get_instance_id() % 7)
	_move_toward(target + across * (sin(phase) * Tuning.AI_FLOW_HOLD_RADIUS * 0.7), pos,
		Tuning.AI_FLOW_HOLD_GAIT)
	_face_ball(controller, pos)


## The pace for a run of `distance` that would otherwise be taken at `gait_value`
## (Tuning's EFFORT RUNS).
func _effort(controller: PlayerController, gait_value: float, distance: float) -> float:
	if not effort_runs or GameState.phase != GameState.Phase.PLAY:
		return gait_value
	var urgency := smoothstep(Tuning.AI_EFFORT_NEAR, Tuning.AI_EFFORT_FAR,
		distance * effort_eager) \
		* smoothstep(Tuning.AI_EFFORT_SPENT, Tuning.AI_EFFORT_FRESH, controller.stamina)
	return lerpf(gait_value, maxf(gait_value, 1.0), urgency)


## Face the ball while walking: the body PlayerController._update_facing turns
## through look_direction. Hysteresis between AI_FLOW_LOOK_SPEED and
## AI_FLOW_LOOK_RELEASE_SPEED, so a pace around the threshold doesn't flick the
## body between the ball and his heading.
func _face_ball(controller: PlayerController, pos: Vector3) -> void:
	_looking = controller.speed() < (Tuning.AI_FLOW_LOOK_RELEASE_SPEED if _looking \
		else Tuning.AI_FLOW_LOOK_SPEED)
	if not _looking:
		return
	var to_ball := ball.global_position - pos
	to_ball.y = 0.0
	if to_ball.length_squared() > 1.0:
		_look = to_ball.normalized()


# ── Spatial helpers ──────────────────────────────────────────────────

func _move_toward(target: Vector3, pos: Vector3, gait_value: float) -> void:
	var to_target := target - pos
	to_target.y = 0.0
	if to_target.length_squared() > 0.04:   # ~0.2m dead zone so it stops rather than jitters
		_move_dir = to_target.normalized()
		_gait = gait_value
	else:
		_move_dir = Vector3.ZERO
		_gait = 0.0


func _nearest_opponent_distance(controller: PlayerController, pos: Vector3) -> float:
	return _nearest_opponent_distance_to(controller, pos)


## Distance from an arbitrary `point` (not necessarily the controller's own
## position) to the nearest opponent — used to score how open a prospective
## pass target is. _nearest_opponent_distance defers to this.
func _nearest_opponent_distance_to(controller: PlayerController, point: Vector3) -> float:
	return SpatialQuery.nearest_opponent_distance(controller, point)


## Nearest same-team player to `pos`, excluding the controller itself, or
## null if somehow alone. Feeds the off-ball spacing push.
func _nearest_teammate(controller: PlayerController, pos: Vector3) -> PlayerController:
	return SpatialQuery.nearest_teammate(controller, pos)


## Audit point 4: a light shove away from the nearest teammate when they're
## inside AI_SPACING_RADIUS, added onto an off-ball move target so support
## and drift runners spread rather than pile onto one point. Falls to zero
## at the radius edge — it nudges, it doesn't scatter.
func _spacing_push(controller: PlayerController, pos: Vector3) -> Vector3:
	var mate := _nearest_teammate(controller, pos)
	if mate == null:
		return Vector3.ZERO
	var away := pos - mate.global_position
	away.y = 0.0
	var d := away.length()
	if d < 0.01 or d >= Tuning.AI_SPACING_RADIUS:
		return Vector3.ZERO
	return (away / d) * (Tuning.AI_SPACING_RADIUS - d)


## True if `controller` is the closest player on `team` to `point` — used
## both to pick who chases a loose ball and who presses the carrier, so
## a whole team doesn't converge on the same spot at once.
func _is_closest_teammate_to(controller: PlayerController, team: Tuning.Team,
		point: Vector3) -> bool:
	return SpatialQuery.is_closest_on_team(controller, team, point)
