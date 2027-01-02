class_name PlayerController
extends CharacterBody3D

## Velocity-based movement with real momentum (design doc §5).
##
## Prototype 1 moved a player by adding `speed * dt` to a position every
## frame — instant starts, instant stops, instant reversals. Everything
## here exists to take that away:
##
##   - speed changes through an acceleration, and braking is faster than
##     accelerating, so a body has to be got going and got stopped
##   - the turn rate falls off as speed rises, so a sprint commits you to
##     an arc while a standstill lets you pivot
##   - running against your own momentum drives target speed toward zero,
##     which brakes you, which raises your turn rate, which swings you
##     round and lets you go again
##
## That last one is the whole plant-and-pivot move, and it is not a
## special case anywhere in this file — it falls out of the first two
## rules being coupled. Which is the point: weight should be a property
## of the simulation, not an animation played on top of a teleport.
##
## The rig's facing turns faster than the velocity heading does, so the
## body leads and the velocity lags. That lag is the strafe axis the
## blend space reads (see player_animation.gd) — the animation system is
## being driven by the physical state, not running alongside it.

signal action_started(action: Tuning.Action)
signal ball_gathered(ball: Ball)
signal ball_disposed(action: Tuning.Action)
signal mark_caught(tier: Tuning.Action, legal_mark: bool)
signal mark_missed(tier: Tuning.Action)

## Fired from _get_tackled only when the tackled player had already had
## Tuning.PRIOR_OPPORTUNITY_GRACE seconds of personal possession — a real
## holding-the-ball ruling (RULES_REFERENCE.md §4), as opposed to the
## neutral case (tackled inside the grace window), which stays silent since
## nothing about it differs from a plain tackle today. Nothing consumes
## this yet: awarding the actual free kick needs a set-shot/free-kick
## apparatus this project doesn't have — the ruling is decided correctly,
## the consequence is the next piece.
signal holding_the_ball_called(tackler: PlayerController)

## Fired from _get_tackled only in the *neutral* case — tackled inside
## Tuning.PRIOR_OPPORTUNITY_GRACE, the mirror image of
## holding_the_ball_called above (RULES_REFERENCE.md §4: "tackled inside
## the grace window is neutral, a ball-up"). Whoever owns match flow
## resolves the actual ball-up through the shared ruck contest — see
## FullGame._begin_ruck_contest.
signal field_ball_up_called(tackler: PlayerController, tackled: PlayerController)

## Fired from _track_carry_distance the instant a carry passes
## Tuning.BOUNCE_INTERVAL (15 m — the real Aussie Rules run-without-bouncing limit,
## RULES_REFERENCE.md §1) with no bounce. Latched so it fires once per
## overrun, not every frame past 15 m; the latch clears on the next
## gather / bounce / disposal / drop. FullGame turns it into a free kick to
## the nearest opponent at the spot — the same restart shape
## holding_the_ball_called already uses. An AIBrain carrier bounces well
## before this (Tuning.AI_BOUNCE_AT_FRACTION), so in practice it only ever
## catches a human who didn't bounce.
signal run_too_far_called(carrier: PlayerController)

## Fired when a ruck contest's Hit-Out resolves — see _resolve_hit_out.
## `connected` is false on a clean miss (nothing about the ball changes).
signal hit_out_resolved(player: PlayerController, connected: bool)
## A fist-away's contact instant (6Y): whether the punch reached the ball.
signal fist_resolved(player: PlayerController, connected: bool)

## Fired on the TACKLER the frame a tackle connects and holds (a broken one
## doesn't count) — `is_slide` true for a standing/dive-in Slide
## (_try_tackle), false for a Lunge (_try_lunge_tackle).
## The tackled-side outcome is already covered by holding_the_ball_called /
## field_ball_up_called; this exists so something watching the tackler can tell
## *which* commitment landed (the tackling tutorial keys its per-step success on
## it). Career's per-player TACKLES stat counts it too (FullGame) — only an
## on-the-ball tackle emits it, so a tackle off the ball never counts.
signal tackle_committed(is_slide: bool)

## Fired on the bumper when a Bump connects (design brief priority 7).
## `clean` reflects timing (Tuning.BUMP_APPROACH_DOT_MIN), not legality —
## whether contact was *dangerous* enough to warrant a free kick is a real
## Aussie Rules rule this project has no numbers for yet (RULES_REFERENCE.md has no
## distance/angle/force/timing threshold for "high contact"), so nothing
## here judges that. This signal exists so a future pass that *does* have
## real numbers has an event to hook rather than needing to re-derive one.
signal bump_landed(bumper: PlayerController, carrier: PlayerController, clean: bool)
## A body blow this player took, for Career's health (CareerHealth): `kind` is
## &"fall" (taken to the turf by a ragdoll; `severity` is the hit's impulse
## against a normal bump or tackle, CareerHealth.fall_severity()) or &"contact"
## (a knock absorbed on the feet; `severity` is the balance it took out, 0-1).
## Only full_game.gd's tally of the Career player listens. It never changes a
## contest, only what the match costs the body afterwards.
signal body_hit(kind: StringName, severity: float)

## Fired on the OFFENDER when a human's tackle or bump lands on an
## opponent it isn't allowed to touch (playtest): one without the ball (a
## tackle off the ball, a late hit) — a free kick to them where they stand
## — or one holding the ball under protection (a mark or free kick) — a
## 50 m penalty (`fifty`). Nothing physical happens to `fouled`: no spill,
## no ragdoll; whoever owns match flow (FullGame._on_infringed) stops play
## and awards it. AI never tackles off the ball, so only a human can
## concede one.
signal infringed(fouled: PlayerController, fifty: bool)

@export var team: Tuning.Team = Tuning.Team.HOME

## Identity only, not gameplay — Career mode's per-player goal/disposal
## stats (MatchState's player-keyed dictionaries, see match_state.gd) are
## keyed by roster_id and shown under roster_name. The id is unique across
## both teams ("H<roster id>" / "A<index>"); the name isn't. Both empty for
## every non-Career spawn (Kick-to-Kick, a quick-play Full Game), so
## nothing outside Career ever reads or writes a per-player stat row. Set
## by full_game.gd's _spawn_team() from CareerProfile.roster/the generated
## opponent roster, only when GameState.career_active is true.
var roster_name := ""
var roster_id := ""

## Which of its team's 18 this body was spawned as (FullGame._spawn_team: the
## roster index, which TeamFormation.ROSTER_ORDER turns into a position), or -1
## for a body that was not spawned from a formation (Kick-to-Kick, the
## sandbox). Identity only: AIBrain's off-ball flow reads it to find the
## opposite number a defender shadows (TeamFormation.mirror_roster_index,
## PlayerRegistry.by_formation).
var formation_index := -1

## Uniform multiplier over WALK/JOG/SPRINT_SPEED — 1.0 leaves Full Game
## and the sandbox exactly as tuned. The character screen's SPEED stat
## (CharacterProfile.speed_scale()) is the only thing that sets this to
## anything else, on whichever player it hands off to.
var speed_scale := 1.0

## Multiplier on KICK_MIN/MAX_SPEED — see _kick_parameters(). 1.0 leaves
## Full Game/the sandbox exactly as tuned, same as speed_scale above.
var kick_power_scale := 1.0

## Unitless nimbleness multiplier (1.0 == tuned baseline). Shortens the
## backpedal turn-out (Tuning.backpedal_turnout_duration) and nudges the
## plant-and-pivot / facing turn rates (Tuning.agility_turn_rate_mult).
## CharacterProfile.agility_scale() is the only thing that sets this to
## anything other than 1.0, on whichever player(s) it's applied to.
var agility_scale := 1.0

## Unitless jump multiplier (1.0 == tuned baseline): how high the mark
## leap, the Safe hop, the ruck tap and the fist leave the ground
## (Tuning.jump_speed). Set from CharacterProfile / the roster entry.
var jump_scale := 1.0

## 0..1, where 1.0 is pinpoint and 0.0 is KICK_ACCURACY_MAX_SPREAD_DEG of
## random aim error — see _dispose()'s KICK branch, the only place this
## is actually rolled.
var kick_accuracy := 1.0

## Body mass, kg. Not the CharacterBody3D's (kinematic bodies have none) —
## it's what a tackle weighs the two players by (TackleBalance's mass
## ratio, the push's size) and what this player's ragdoll is built at.
## Career sets it from the roster's weight (FullGame._apply_career_rosters);
## everywhere else every player is the same Tuning.PLAYER_DEFAULT_MASS_KG.
var body_mass := Tuning.PLAYER_DEFAULT_MASS_KG

## Set by whatever owns the view — movement is camera-relative, as every
## third-person game's is. Left null the player still works, just in
## world axes, which keeps this node testable headless.
var camera: Node3D = null

## The rig `camera` belongs to, set alongside it by the same owner — only
## so _current_look_yaw() can tell FULL_SIDE apart from CHASE (see there).
## Left null wherever `camera` is too (sandbox/kick_to_kick never switch
## modes, so this is always CHASE there and nothing reads it).
var camera_rig: BroadcastCamera = null

@onready var _animation: PlayerAnimation = $PlayerAnimation
@onready var _carry_point: Marker3D = $CarryPoint
## Where the hands take a mark: in front of the chest at the height 6thbuild's
## mark clips catch at (~1.4 m). Mark reach and mark timing measure from
## here, not from CarryPoint by the right hip, which put a ball on the left
## 0.3 m further away than one on the right (Tuning's "Hands on the ball").
## Gathers, spoils and the ruck still use CarryPoint.
@onready var _catch_point: Marker3D = $CatchPoint
## Where the carried ball is drawn: PlayerAnimation moves it into the hands
## every frame ("Ball carry"). Gameplay reach still measures from
## _carry_point; at rest the two are the same spot.
@onready var _ball_hold: Marker3D = $BallHold
## Where the kick meets the ball: on the instep at contact in 6thbuild's
## drop punt (author_6thbuild_clips.py's clip_kick), ~0.95 m out.
@onready var _boot_point: Marker3D = $BootPoint
@onready var _gather_zone: Area3D = $GatherZone
@onready var _kick_trajectory: KickTrajectory = $KickTrajectory

## Defaults to a HumanBrain so a bare instance (the milestone-1 sandbox,
## scenes/main.tscn) behaves exactly as it always did. Full Game assigns
## AIBrain to everyone but the one human-controlled player.
var _brain: PlayerBrain = HumanBrain.new()

## Seconds left unable to move or act after being tackled. Zero the rest
## of the time.
var _stun_timer := 0.0

## Playtest feedback on the bump rework specifically (tackle's own knockdown
## feel was never flagged, so this is scoped to bump's two knockdown call
## sites, not the shared _knockdown() helper itself): an all-horizontal
## slide read as floaty. While positive, _physics_process's floor-snap bite
## is suspended so a small upward hop (BUMP_KNOCKDOWN_HOP_SPEED) can
## actually arc under real gravity instead of being cancelled the very next
## frame — see _resolve_bump_contact()/_resolve_bump_miss().
var _knockdown_hop_timer := 0.0

## Seconds left immune to _try_tackle() after taking a legal mark — the
## stand-the-mark protection window (Tuning.MARK_HOLD_DURATION). Cleared
## early the instant this player disposes of the ball; also doubles as the
## protection mechanism a future kick-in's goal square will use.
var _protected_timer := 0.0

## Seconds left frozen in place — the *other* half of stand-the-mark
## (RULES_REFERENCE.md's MARK_STAND_MIN_DISTANCE entry): a legal mark
## doesn't just protect the taker from being tackled, it obliges the
## nearest opponent onto the mark (see _frozen_anchor) — or, for the wider
## retreat crowd, to stand where they are — until the mark-taker plays on.
## Purely a movement freeze (see _update_locomotion) — unlike _stun_timer,
## a frozen player can still act, they just can't reposition. Set on the
## OPPONENT by _apply_stand_the_mark(), not on the mark-taker themselves.
var _frozen_timer := 0.0

## World-space spot the frozen player is being held on, or Vector3.INF for
## "just hold wherever you already are". Only the one direct opponent named
## by _apply_stand_the_mark() gets a real spot — the mark itself — so the
## man on the mark ends up standing *on the mark* instead of frozen
## wherever they happened to be when it was taken. The 10m retreat crowd
## (_apply_retreat_freeze) passes no spot and just stops where they are.
## Cleared alongside _frozen_timer.
var _frozen_anchor := Vector3.INF
## Which way the man on the mark faces once he's on it: up the line of the
## mark, at the kicker (_apply_stand_the_mark). ZERO keeps whatever heading
## he jogged in on. Cleared with _frozen_anchor.
var _frozen_facing := Vector3.ZERO
## The player he faces while holding the mark: whoever has the ball
## (6X, playtest 2026-11-11: "the player on the mark should face the player
## with the ball"). Tracked live, since the kicker walks back off the mark
## and then turns to aim; _frozen_facing is only the fallback once this is
## gone. Cleared with _frozen_anchor.
var _frozen_face_target: Node3D = null

## Every opponent this player is currently obliging to hold position, for
## whatever reason — the one direct opponent standing the mark exactly
## (_apply_stand_the_mark) plus anyone else caught inside the 10m retreat
## radius (grant_protection's own _apply_retreat_freeze) — kept so a
## disposal can release all of them early (real Aussie Rules: everyone's free to
## move the instant the kick is taken or the mark-taker plays on, not just
## once the full 5s window lapses). Cleared alongside _protected_timer in
## _dispose()/drop_ball().
var _frozen_opponents: Array[PlayerController] = []

## 0.0 = no jump pending. Set for exactly one physics frame by
## _begin_aggressive_mark()/_begin_hit_out() (to Tuning.MARK_AGGRESSIVE_
## JUMP_SPEED) or _complete_mark() on a Safe catch (to Tuning.MARK_SAFE_
## HOP_SPEED), consumed by the gravity block in _physics_process so the
## impulse lands after the floor-snap/gravity assignment rather than being
## immediately overwritten by it. A float rather than the bool this used to
## be, so the same hand-off serves both a real committed leap and a much
## smaller reactive hop on catch.
var _pending_jump_speed := 0.0

## Held-stance flag for a Safe Mark, exactly parallel to _charging for a
## kick — true only while the ball is airborne, in reach range hasn't
## resolved yet, and the brain still wants it. Read by _update_locomotion
## for MARK_SAFE_SPEED_SCALE, same mechanism KICK_STANCE_SPEED_SCALE uses.
var _mark_readying := false
## Whether a held Safe mark has planted yet: only in the last
## Tuning.MARK_SAFE_PLANT_TIME before the ball arrives. Before that the
## hold costs MARK_SAFE_APPROACH_SPEED_SCALE, so a player can hold A while
## still running onto the drop (playtest 2026-10-30).
var _mark_safe_planted := false
## A held Safe mark's one hop at a ball going over the hands (see
## _maybe_safe_mark_jump). Cleared once the hold ends with the feet down.
var _mark_safe_jumped := false
## The A-mark dive (Tuning's MARK_DIVE_*, _maybe_safe_mark_dive): the slide's
## remaining and total seconds, its direction and launch speed, and the
## cooldown before another. The slide owns the body while the timer runs.
var _mark_dive_timer := 0.0
var _mark_dive_total := 0.0
var _mark_dive_dir := Vector3.FORWARD
var _mark_dive_speed := 0.0
var _mark_dive_cooldown := 0.0
## Seconds the walk-back waits after a mark taken down on a knee or in a dive
## (_complete_mark, _complete_dive_catch): he stays put for the clip.
var _mark_retreat_hold := 0.0
## Test hook: a roll in 0..1 for the knee secure instead of randf(), so a check
## can pick "sometimes" and "not this time". -1 = roll for real.
var knee_roll_override := -1.0
## Seconds left of a Running mark's catch window, opened by the tap (see
## _attempt_running_mark). 0 when no tap is live.
var _running_mark_window := 0.0

## Seconds left before another Punch/Spoil attempt can connect — a tap
## action with no windup, so this is the only thing stopping it being held
## down for a continuous battering (see _try_spoil).
var _spoil_cooldown := 0.0

## True while nominated into a live ruck contest (centre bounce / field
## ball-up / boundary throw-in — see FullGame._begin_ruck_contest and
## set_ruck_contestant below) — the only context RB reads as a Hit-Out.
## Self-expires via _ruck_contest_timer so it can never linger past the
## one contest it was armed for.
var _is_ruck_contestant := false
var _ruck_contest_timer := 0.0

## An RB press latched for this contest but not yet jumped on — see
## _update_ruck_contest. Cleared with the contestant flag.
var _hit_out_armed := false

## Seconds left before another Bump attempt can commit — a real hit-stick
## commitment, not spammable (see _update_bump).
var _bump_cooldown := 0.0

## Bump's hit-stick dash (see _update_bump/_try_bump_contact): while
## _bump_dash_active is true, _update_locomotion overrides normal
## input-driven movement with a committed dash toward _bump_dash_direction
## — the same "external velocity owns the body for a window" shape Slide's
## dive-in (_slide_dive_timer, just below) already uses. Direction comes
## straight from the flick gesture, not a locked target — a bump never
## picks a target ahead of time, it swings at a spot and physics decides
## whether anyone was there. _bump_dash_active outlives the last frame
## _bump_dash_timer is positive by exactly one frame — that final frame is
## when _try_bump_contact() (running after move_and_slide, like every
## other contest resolution in this file) gets to check "did the dash's
## own clock run out with nobody found," which is the whiff case.
var _bump_dash_timer := 0.0
var _bump_dash_direction := Vector3.FORWARD
var _bump_dash_active := false

## Seconds this dash has spent driving in on a carrier it reached, before
## the bodies meet (Tuning.BUMP_IMPACT_DISTANCE) — see _try_bump_contact.
var _bump_close_in_time := 0.0
## Who a B-off-the-ball hip-and-shoulder is going at, while its dash runs
## (Tuning's "B off the ball: the contest bump"), else null. The hit-stick
## dash only ever looks for carriers; this one has a man to hit.
var _contest_bump_target: PlayerController = null
## True while the bump dash is B's hip-and-shoulder on a carrier (Tuning's
## "B on a carrier: the hip-and-shoulder"), and who it's going at.
var _shoulder_bump := false
var _shoulder_bump_target: PlayerController = null

## Seconds left before another Smother attempt can launch — see
## _update_smother.
var _smother_dive_cooldown := 0.0

## Smother's own committed dive (see _update_smother/_try_smother_contact):
## while _smother_dive_timer is positive, _update_locomotion overrides
## normal movement with a dive toward _smother_dive_direction, the same
## "external velocity owns the body for a window" shape every other
## committed movement in this file uses — except this one re-aims every
## frame at _smother_dive_target's live position rather than a direction
## frozen at launch, since smother (unlike Bump) already has a specific,
## known target the instant it's triggered.
var _smother_dive_timer := 0.0
var _smother_dive_direction := Vector3.FORWARD
var _smother_dive_target: PlayerController = null

# Intercept (RB on an opponent's handball, Tuning's "Intercept").
var _intercept_timer := 0.0
var _intercept_cooldown := 0.0
var _intercept_dir := Vector3.FORWARD
var _intercept_speed := 0.0
var _intercept_ball: Ball = null

## Shepherd stance (LT held, Tuning's "Shepherd stance"), set each physics
## frame in _update_locomotion.
var _shepherding := false
## Marking jostle (Jostle, LT held by a human): who this body is wrestling, from
## which side, over what point, and its own velocity through it; and, set by the
## other body's tick, how much longer this one is being wrestled.
var _jostle_partner: PlayerController = null
var _jostle_spot: Jostle.Spot = Jostle.Spot.NONE
var _jostle_point := Vector3.ZERO
var _jostle_velocity := Vector3.ZERO
var _jostled_timer := 0.0
## The push on this body (either side's tick sets it), and what of it was added
## to velocity last tick (_take_back_jostle_push).
var _jostle_walk := Vector3.ZERO
var _jostle_applied := Vector3.ZERO
## Handball charge (Tuning.HANDBALL_CHARGE_*): seconds X has been held (< 0 not
## charging), and the power the next handball goes at (< 0 the stock handball,
## every brain that doesn't charge).
var _handball_hold := -1.0
var _handball_power := -1.0
## The tackle contest this body is in (see "The tackle contest"). The tackler
## owns the TackleContest; both know their part and the other player.
enum ContestRole { NONE, TACKLER, CARRIER }
var _contest_role := ContestRole.NONE
var _contest_other: PlayerController = null
var _contest: TackleContest = null
var _contest_info := {}
var _contest_grip := &""
var _contest_release := 0.0
## Who this body still passes through after they slipped its arms, or it theirs.
var _contest_ghost: PlayerController = null
var _contest_ghost_timer := 0.0
## The ball in the carrier's hands, which this tackler's capsule would otherwise
## stop against a metre short of getting their arms round them.
var _contest_ball: Ball = null
var _contest_ball_timer := 0.0
## The gap and the run a Lunge was pressed at: a dive from full stretch is not
## the same tackle as a wrap at arm's length.
var _lunge_press_gap := 1.0
var _lunge_press_velocity := Vector3.ZERO

## Slide tackle's dive-in (see _update_slide_dive): while _slide_dive_timer
## is positive, _update_locomotion overrides normal input-driven movement
## with a committed dash toward _slide_dive_direction, same "external
## velocity owns the body for a window" shape _knockback already uses below.
var _slide_dive_timer := 0.0
var _slide_dive_cooldown := 0.0
var _slide_dive_direction := Vector3.FORWARD
var _slide_was_pressed := false
## The tackle button's rising edge this frame (set in _update_slide_dive) —
## only a fresh press can concede a free kick off the ball, never B held
## down while running past someone on the way to the carrier.
var _slide_just_pressed := false

## Seconds left before another Lunge tackle attempt can fire — see
## _try_lunge_tackle. Unlike a missed Slide (which sets _stun_timer, a real
## off-balance penalty), a missed Lunge only pays this short cooldown: it
## never leaves the ground, so nothing else about the player is affected.
var _lunge_tap_cooldown := 0.0

## A Lunge pressed at a carrier just out of reach (Tuning.TACKLE_LUNGE_REACH):
## while _lunge_dash_timer is positive the body drives at the live target
## at _lunge_dash_speed, the same "committed movement owns the body" shape
## as Smother's dive, and _try_lunge_tackle lands it the frame they're in
## TACKLE_RADIUS or whiffs it when the clock runs out.
var _lunge_dash_timer := 0.0
var _lunge_dash_speed := 0.0
var _lunge_dash_target: PlayerController = null

## Residual horizontal knockback velocity from being bumped, decaying via
## BRAKING each frame — see _update_locomotion's early branch and
## receive_bump(). While nonzero this overrides normal input-driven
## movement entirely: the hit is what's moving the body, not the stick.
var _knockback := Vector3.ZERO

## Rulebook §6's "hold both players physically together": while
## _tackle_hold_timer is positive these two bodies are locked to each
## other, the same "something external owns the body for a window" shape
## _knockback and the various dives already use. Only the tackler drives
## the pair (_tackle_hold_is_tackler) — the target simply stands — so the
## two can never fight each other over the same offset. Both face each
## other for the duration. See _begin_tackle_hold/_end_tackle_hold.
var _tackle_hold_timer := 0.0
var _tackle_hold_partner: PlayerController = null
var _tackle_hold_is_tackler := false
## The held-up pair's shared velocity, braking out (Tuning.TACKLE_HOLD_BRAKE).
var _tackle_hold_velocity := Vector3.ZERO
## A slinging tackler's run as his feet plant it out (Tuning's
## TACKLE_SLING_PLANT, _step_sling_plant).
var _sling_velocity := Vector3.ZERO
## The held-up wrestle (Tuning's "The held-up wrestle"), one Dictionary shared
## by both players for the hold: "b" (the tackle formula's balance loss),
## "run" (the way the carrier drives, zero if they were standing), "velocity"
## (the pair's, the carrier's to integrate), "bearing" and "spin" (where the
## tackler hangs round the carrier, the tackler's to turn) and "force" (N,
## the tackler's on the carrier, for both trunks). Empty outside a wrestle.
var _wrestle := {}

## This player's active ragdoll (Tuning's "Active ragdoll tackles"), made
## on their first ragdoll tackle and kept (parked) after — see
## _begin_ragdoll. While it's active the ragdoll owns the body: the player
## can't act, and _update_locomotion just follows the hips.
var _ragdoll: PlayerRagdoll = null

## The other player in the tackle that ragdolled this one. Their capsules
## pass through each other until this ragdoll ends: each capsule follows its
## own body's hips, and a tackler falling on through the carrier otherwise
## jammed on the carrier's capsule — far enough behind its own body, on a
## long fall, to trip PlayerRagdoll's teleport check and snap upright.
var _ragdoll_partner: PlayerController = null
## See _react_to_body_contact.
var _contact_react_cooldown := 0.0
## See _shoulder_push: the sideways velocity a shoulder-to-shoulder press is
## giving this body now, where it's heading, and how long the press lasts
## without another touch.
var _shove := Vector3.ZERO
## A recovery step's velocity (PlayerRagdoll._maybe_step, Tuning.MUSCLE_STEPS):
## added to what locomotion sets, like the shove, braking out at
## MUSCLE_STEP_BRAKE. The facing is left alone, so the gaits show a step
## back or to the side rather than the body turning into it.
var _step_velocity := Vector3.ZERO
## What _apply_recovery_step added last tick, taken back out before
## locomotion reads the velocity again (it reads its speed and heading back
## off `velocity`): left in, the step fed into the run, built on itself and
## turned the player to face it.
var _step_applied := Vector3.ZERO
var _shove_target := Vector3.ZERO
var _shove_time := 0.0

## A held Lunge's arms round the carrier while both fall (TackleWrap), on
## the tackler; null otherwise.
var _tackle_wrap: TackleWrap = null

## The last tackle this player made, for headless checks and readouts:
## TackleBalance.resolve's read of it (empty when it never landed) plus
## "slide", "held" and, for a whiff, "missed".
var last_tackle := {}
## The last hip-and-shoulder this player threw on a carrier, for headless
## checks: "carrier" (floored / rattled / moved), "bumper" (ran / stumbled /
## fell), the contact's b, b_bumper, drive and closing; or "missed".
var last_bump := {}
## This tick's velocity before move_and_slide took the contacts out of it.
var _pre_slide := Vector3.ZERO
## How hard locomotion brakes while this stun lasts (m/s^2), for a stun
## that's a body carried on by its own momentum (a Lunge's whiff or break,
## a burst that met nobody: Tuning.COMMITTED_STUN_BRAKE) rather than a
## player pulling up; 0 = BRAKING. Cleared when the stun ends.
var _stun_brake := 0.0

## The last contested mark this player's hands reached the ball in, for
## headless checks and the maths display: MarkContest's inputs and rating
## for this player, the best rating in the contest, how many were in it,
## whether this player won it, and who did.
var last_mark_contest := {}

## Seconds this player personally has held the ball since their own last
## gather/mark. Distinct from MatchState.possession_seconds(), which
## tracks the whole TEAM's unbroken hold and does not reset on a same-team
## handball — holding-the-ball's "prior opportunity" (RULES_REFERENCE.md
## §4) is about this individual player's own chance to dispose, so
## _get_tackled reads this instead.
var _possession_held_seconds := 0.0

## Unit XZ direction the body is actually travelling. Kept as state
## rather than re-derived from velocity every frame so it survives a
## complete stop — you keep facing where you were going.
var _heading := Vector3.FORWARD
var _wish_dir := Vector3.ZERO
## Dev scenes that compare contact outcomes turn the top-speed taper off, so a
## baseline measures the contact model and not the speed ramp before it.
static var accel_taper_off := false
var _speed := 0.0
## Seconds off the ground (0 on it). Airborne steering is ballistic once this passes
## Tuning.AIR_BALLISTIC_DELAY (see _update_airborne_locomotion).
var _air_time := 0.0
var _facing_yaw := 0.0

## True while reading the play backward — see the Backpedal section of
## Tuning. Feet answer the stick directly (heading = wish_dir, no turn-rate
## sweep); facing is deliberately left alone by _update_facing while this
## is true, which is the whole mechanic: eyes stay on the play, only the
## feet move.
var _backpedaling := false

## How long the current backpedal has been running, and whether one just
## timed out. Facing is frozen while backpedalling, so nothing about
## holding the stick behind you can ever bring facing_alignment back up to
## BACKPEDAL_EXIT_DOT on its own — without a cap the shuffle is a state you
## can be parked in indefinitely. The lockout is what stops the timeout
## from immediately re-entering on the very next frame, when the body has
## only turned a few degrees and is still well inside BACKPEDAL_ENTER_DOT;
## it lifts as soon as facing has caught up (or the stick is released).
## See Tuning.BACKPEDAL_MAX_DURATION and _end_backpedal().
var _backpedal_seconds := 0.0
var _backpedal_locked_out := false

## Walking back from a legal mark (Tuning.MARK_RETREAT_DISTANCE) — metres
## still to cover, and which way "back" is. While this is running the body
## is driven by it rather than by the stick or the AI, and the kick is
## blocked: the player has to get off the mark before they can go at goal
## or play on. _heading is snapped to the attacking goal the instant the
## retreat begins (see _begin_mark_retreat), so _update_facing turns the
## body to face goal while the feet carry it backwards — matches the real
## kicker's look, not whichever way they happened to be facing on the take.
var _mark_retreat_remaining := 0.0
var _mark_retreat_dir := Vector3.ZERO
var _legal_mark_set_shot := false
## Where a legal mark was taken and the seconds since, while _legal_mark_set_shot
## holds. The kick after the siren (FullGame._after_siren_candidate) reads them
## through holds_set_shot_mark(): a mark entitles its taker to the shot for
## Tuning.SET_SHOT_CLOCK, not only for the 5 s of tackle protection, because
## lining the shot up takes longer than that (playtest 2026-12-28: "I took a
## mark before the siren ... it didn't let me take the shot after the siren").
var _legal_mark_spot := Vector3.INF
var _legal_mark_age := 0.0

## True from the instant goal_set_shot is pressed (in range, still under
## mark/free-kick protection) until the kick actually fires or is lost —
## keeps _update_charge's kick-stance branch alive even though nothing is
## being held down, the way wants_kick() being true every frame normally
## would. See _update_charge.
var _goal_set_shot_locked := false

## The set shot's run-up (Tuning.SET_SHOT_RUN_UP_*): metres still to walk in
## along the aim before the kick begins, and which way. Like the mark
## walk-back it owns the body while it runs; the kick charge and aim are
## the ones the stance had when the kick button went. _set_shot_kick is the
## kick at its end, which flies without the run-up's momentum (_dispose).
var _set_shot_run_up_remaining := 0.0
var _set_shot_run_up_dir := Vector3.ZERO
var _set_shot_kick := false

## Seconds left of the acceleration spike that fires the instant a
## backpedal resolves into a real direction (Tuning.TURN_BURST_*) — see
## _update_locomotion.
var _turn_burst_timer := 0.0

var _carried_ball: Ball = null
var _gather_cooldown := 0.0
var _carry_distance := 0.0
## The marking pack's leap tracking (in_marking_leap): 0 grounded, 1 a
## marking leap or hop launched this frame, 2 off the ground in it.
var _mark_leap_state := 0
## Who this player met in the air in a marking leap: they come down on the
## ragdoll off them once on the way down (_try_pack_contact).
var _pack_contact: PlayerController = null
## Whether run_too_far_called has already fired for the current unbroken
## carry — so FullGame gets one call, not one per frame past 15 m. Reset
## wherever _carry_distance is (see _track_carry_distance / _complete_gather
## / drop_ball).
var _run_too_far_latched := false

var _action: Tuning.Action = Tuning.Action.NONE
var _action_elapsed := 0.0
var _action_fired := false
var _kick_charge := 0.0
var _charging := false

## World-space yaw the kick is currently aimed along, decoupled from body
## facing (design brief's CONTROLS section: "aim is fully decoupled from
## movement/facing"). Snapped to _facing_yaw when stance begins, then
## nudged by the right stick/mouse for a human for as long as stance
## holds — see _update_kick_aim(). Frozen the instant the swing begins,
## same as _kick_charge, so waggling the stick after committing can't
## retroactively change where an already-struck kick goes.
var _kick_aim_yaw := 0.0

## Where a HANDBALL launches, captured once in _begin() at the moment the
## button is pressed — not read fresh in _dispose(), which fires later at
## the animation's contact time and would otherwise pick up wherever the
## stick had drifted to by then.
var _handball_aim_dir := Vector3.FORWARD

## The teammate a disposal would go to right now, and the point it is aimed
## at (a lead, for a runner): set every physics tick for a human who is
## carrying (_update_pass_target) and read by PassTargetMarker. Null for
## everyone else, and for a human with nobody in the cone of the stick (or
## of the kick aim in stance).
var _pass_target: PlayerController = null
var _pass_lead := Vector3.ZERO

## Where a HIT_OUT palms the ball, captured in _begin() on the RB press the
## same way _handball_aim_dir is — a ruck tap is aimed with Left stick
## ("tap direction = pass direction", user brief), not just punched
## straight ahead off the body. Falls back to body-forward if the stick is
## neutral at the instant of the press (see _resolve_hit_out).
var _hit_out_aim_dir := Vector3.ZERO
## True while the HIT_OUT leap under way is a fist in a mark contest (6Y),
## not a ruck tap: _resolve_hit_out punches instead and skips the ruck's
## collision and signal.
var _fisting := false
## The fist under way has already met the ball on an earlier frame of its
## leap (_fist_reach_check). _fisting stays up to the contact instant so
## _resolve_hit_out still knows the leap was a fist: clearing it on the
## early punch let the ruck's own palm, collision and hit_out_resolved run
## at contact, as if the mark contest were a ball-up.
var _fist_landed := false

## Fend-off (6Y): seconds left on the straight arm, and the wait before the
## next. See _update_fend and Tuning's "Fend-off".
var _fend_timer := 0.0
var _fend_cooldown := 0.0
## This fend has already shoved someone (_update_fend_contact): one per press.
var _fend_shoved := false
## A fend's shove is still driving this body back: the softer decay (Tuning.FEND_SHOVE_BRAKE).
var _shove_push_timer := 0.0
## Fend lock (Tuning's "Fend, third pass"), the carrier's side: seconds the palm has been on
## somebody's chest (-1 when it is not), who, and the pace his run is held to meanwhile.
var _fend_hold_age := -1.0
var _fend_hold_target: PlayerController = null
var _fend_hold_speed := 0.0
## The carrier's side of the release: counts down while his run is still held to FEND_RELEASE_CARRIER.
var _fend_release_timer := 0.0
## The last shove after a fend hold (fend_release_push) is braked at FEND_RELEASE_BRAKE, not the shove brake.
var _release_shove := false
## And the side of the man it is on: seconds he has been held (-1 = not), the line from the
## carrier to him, the speed he came in at along it and the back speed he is walked to.
var _fend_held_age := -1.0
var _fend_held_dir := Vector3.ZERO
var _fend_held_closing := 0.0
var _fend_held_push := 0.0
var _fend_held_by: PlayerController = null
## The juke and the spin (Tuning's "Juke and spin"). A timer runs while the
## move owns the body (_update_locomotion); the direction is fixed at the
## flick, so what the player does with the stick afterwards can't re-aim it.
var _evade_timer := 0.0
var _evade_cooldown := 0.0
## The cut's direction and the run it was cut off (evade_slips reads both).
var _evade_dir := Vector3.ZERO
var _evade_from := Vector3.ZERO
var _evade_speed := 0.0
## +1 the step is to the left of the run, -1 the right (JUKE_SIDESTEP's push is along it).
var _evade_side := 0.0
## This cut is a side step (JUKE_SIDESTEP on a model that plays the step), not the
## 60-degree turn; read by _update_locomotion and evade_slips.
var _evade_sidestep := false
var _spin_timer := 0.0
var _spin_cooldown := 0.0
## +1 spins (and curves) to the left of the run, -1 to the right.
var _spin_side := 1.0
var _spin_from := Vector3.ZERO
var _spin_speed := 0.0

## Kicking foot (6Z): which way a snap or banana bends. No player has a
## stored foot yet (no attribute, no UI), so everyone kicks right-footed
## until one does.
var left_footed := false
## The last kick's curve: &"" for a plain kick, else &"snap" / &"banana".
var last_kick_curve: StringName = &""

## True for exactly the one KICK currently in flight through _action, set
## when it was fired as a hip-fire (RT with no prior LT) rather than an
## aimed one — _dispose() reads this once to decide whether the extra
## hip-fire scatter applies, then clears it.
var _hip_fire_kick := false


## The per-player body capsule and whether it's currently the short "downed"
## one (_update_down_capsule).
var _body_capsule: CapsuleShape3D = null
var _stand_height := 1.85
var _capsule_down := false
var _down_time := 0.0


func _ready() -> void:
	# PlayerRegistry replaces the old &"players" group as the source for
	# every proximity/contest query (see SpatialQuery, docs/MECHANICS_AUDIT.md
	# A1). Nothing reads the group any more.
	PlayerRegistry.add(self)

	_facing_yaw = rotation.y
	_heading = -global_transform.basis.z
	_heading.y = 0.0
	_heading = _heading.normalized()

	# Only the ground is ever something to stand on. CharacterBody3D treats
	# any body it touches from above as a moving platform and, by default,
	# hands the player that body's velocity when they leave it; players'
	# mask includes the ball and other players. A kick arriving at ~40 m/s
	# into a contested mark slid under the catcher's capsule, and the catcher
	# was flung off at 41 m/s on the catch frame (contact_sweep, 2026-11-10;
	# the same with every contact reaction switched off).
	platform_floor_layers = 1
	platform_wall_layers = 0

	# Own the gather shape rather than editing the one in the .tscn, so
	# GATHER_RADIUS stays single-sourced in Tuning and instances of this
	# scene do not share a mutated resource. Sized to the largest reach a
	# sprinting player could ever get (GATHER_LUNGE_MAX) rather than the
	# base radius — the physics shape only has to generate candidates, the
	# real speed-scaled cutoff is an explicit distance test in
	# _try_gather(), same pattern _update_ground_pickup already uses. That
	# avoids resizing a live Area3D shape and querying its (one-physics-
	# -step-stale) overlap list in the same frame.
	var reach := SphereShape3D.new()
	reach.radius = Tuning.GATHER_RADIUS + Tuning.GATHER_LUNGE_MAX
	($GatherZone/CollisionShape3D as CollisionShape3D).shape = reach


func _exit_tree() -> void:
	PlayerRegistry.remove(self)


func set_brain(brain: PlayerBrain) -> void:
	_brain = brain


func brain() -> PlayerBrain:
	return _brain


## Every cooldown/timer field on this controller follows this same
## "subtract delta, clamp at zero" shape — shared here so they can't drift
## out of sync with each other (see _update_slide_dive, the one timer
## that used to decrement without the clamp).
func _tick_down(value: float, delta: float) -> float:
	return maxf(0.0, value - delta)


func _physics_process(delta: float) -> void:
	_brain.update(self, delta)
	_update_down_capsule(delta)

	_gather_cooldown = _tick_down(_gather_cooldown, delta)
	_stun_timer = _tick_down(_stun_timer, delta)
	if _stun_timer <= 0.0:
		_stun_brake = 0.0
	_protected_timer = _tick_down(_protected_timer, delta)
	if _legal_mark_set_shot:
		_legal_mark_age += delta
	_frozen_timer = _tick_down(_frozen_timer, delta)
	if _frozen_timer <= 0.0 and _frozen_anchor.is_finite():
		_frozen_anchor = Vector3.INF
		_frozen_face_target = null
		_frozen_facing = Vector3.ZERO
	_spoil_cooldown = _tick_down(_spoil_cooldown, delta)
	_jostled_timer = _tick_down(_jostled_timer, delta)
	_bump_cooldown = _tick_down(_bump_cooldown, delta)
	_fend_cooldown = _tick_down(_fend_cooldown, delta)
	_fend_timer = _tick_down(_fend_timer, delta)
	_shove_push_timer = _tick_down(_shove_push_timer, delta)
	_fend_release_timer = _tick_down(_fend_release_timer, delta)
	_tick_fend_hold(delta)
	_evade_cooldown = _tick_down(_evade_cooldown, delta)
	_evade_timer = _tick_down(_evade_timer, delta)
	_spin_cooldown = _tick_down(_spin_cooldown, delta)
	_spin_timer = _tick_down(_spin_timer, delta)
	_slide_dive_cooldown = _tick_down(_slide_dive_cooldown, delta)
	_lunge_tap_cooldown = _tick_down(_lunge_tap_cooldown, delta)
	_smother_dive_cooldown = _tick_down(_smother_dive_cooldown, delta)
	_mark_dive_cooldown = _tick_down(_mark_dive_cooldown, delta)
	_intercept_cooldown = _tick_down(_intercept_cooldown, delta)
	_possession_held_seconds = _possession_held_seconds + delta if is_carrying() else 0.0
	if _is_ruck_contestant:
		_ruck_contest_timer = maxf(0.0, _ruck_contest_timer - delta)
		if _ruck_contest_timer <= 0.0:
			_is_ruck_contestant = false
			_hit_out_armed = false

	if is_ragdolled():
		_ragdoll.step(delta)
		# Down (or about to be) for as long as physics has the body; the
		# get-up sets its own stun in on_ragdoll_getup.
		if is_ragdolled() and _ragdoll.phase() != PlayerRagdoll.Phase.GETTING_UP:
			_stun_timer = maxf(_stun_timer, 0.1)
	if _tackle_wrap != null:
		_tackle_wrap.step(delta)
		if _tackle_wrap.is_done():
			_tackle_wrap = null
	if _contest_ghost_timer > 0.0:
		_contest_ghost_timer -= delta
		if _contest_ghost_timer <= 0.0:
			if is_instance_valid(_contest_ghost) and _contest_ghost != _ragdoll_partner:
				remove_collision_exception_with(_contest_ghost)
			_contest_ghost = null
	if _contest_ball_timer > 0.0:
		_contest_ball_timer -= delta
		if _contest_ball_timer <= 0.0:
			if is_instance_valid(_contest_ball):
				remove_collision_exception_with(_contest_ball)
			_contest_ball = null
	if _ragdoll_partner != null and not is_ragdolled():
		if is_instance_valid(_ragdoll_partner):
			remove_collision_exception_with(_ragdoll_partner)
		_ragdoll_partner = null

	_update_charge(delta)
	_update_pass_target()
	_update_marking(delta)
	_update_ruck_contest(delta)
	_update_bump(delta)
	_update_fend()
	_update_evade()
	_update_tackle_hold(delta)
	_update_slide_dive(delta)
	_update_smother(delta)
	_update_action(delta)

	if _knockdown_hop_timer > 0.0:
		# A bump knockdown's hop (BUMP_KNOCKDOWN_HOP_SPEED) is already sitting
		# in velocity.y — let it arc under real gravity instead of the
		# floor-snap bite below instantly cancelling it back to -0.5 the very
		# next frame. See _resolve_bump_contact()/_resolve_bump_miss().
		_knockdown_hop_timer = _tick_down(_knockdown_hop_timer, delta)
		velocity.y -= Tuning.GRAVITY * delta
	elif is_on_floor():
		velocity.y = -0.5   # a little bite into the floor keeps is_on_floor stable
	else:
		velocity.y -= Tuning.GRAVITY * delta
	_air_time = 0.0 if is_on_floor() else _air_time + delta
	if _pending_jump_speed > 0.0:
		# Applied after the floor-snap above, not before — is_on_floor() is
		# still true for one more frame at the instant a jump is triggered
		# (the physics server hasn't seen us leave the ground yet), so
		# setting this any earlier would just get overwritten by the -0.5
		# floor bite on the very frame that matters.
		velocity.y = _pending_jump_speed
		_pending_jump_speed = 0.0

	velocity.x -= _step_applied.x
	velocity.z -= _step_applied.z
	_step_applied = Vector3.ZERO
	_update_locomotion(delta)
	_apply_protected_zone(delta)
	_apply_shove(delta)
	_apply_jostle_push()
	_apply_recovery_step(delta)
	_apply_fend_hold(delta)
	_update_stamina(delta)

	var before := global_position
	var pre_slide := velocity
	_pre_slide = pre_slide
	move_and_slide()
	if _ragdoll != null and _ragdoll.is_reacting():
		# An upper-body knock (take_knock): physics has the trunk, the
		# player keeps their legs and their controls. Stepped after the
		# move, so it aims at where the animation really is now rather than
		# where this tick's velocity says it will be (a held-up tackler's
		# catch-up velocity overshot and yanked the trunk at 70-90 rad/s).
		_ragdoll.step(delta)
	_push_rigid_bodies()
	_react_to_body_contact(pre_slide, delta)
	_exchange_contact_momentum(pre_slide)
	_shoulder_push()
	_contain_to_field()

	_update_facing(delta)
	_track_carry_distance(before)
	_try_gather()
	_try_tackle()
	_try_lunge_tackle()
	_try_bump_contact()
	_try_smother_contact()
	_try_intercept_contact()
	_try_pack_contact()

	# The real ground speed sets how fast the legs turn over (PlayerAnimation's
	# "Stride matching"), not just which clips blend.
	if is_ragdolled():
		_animation.drive(Vector2.ZERO, delta, 0.0)
	else:
		_animation.drive(locomotion_blend(), delta, Vector2(velocity.x, velocity.z).length())


# ── Locomotion ───────────────────────────────────────────────────────

func _update_locomotion(delta: float) -> void:
	# Set again by _step_jostle further down if it still holds; any branch that
	# owns the body before then has broken it.
	var held_jostle := _jostle_spot
	_jostle_spot = Jostle.Spot.NONE
	_take_back_jostle_push()
	# Shepherd stance (LT held; Tuning's "Shepherd stance"): only free, on
	# the feet, without the ball, outside an action and the kick stance.
	_shepherding = _brain.wants_shepherd() and not is_carrying() and _action == Tuning.Action.NONE \
		and not is_ragdolled() and _stun_timer <= 0.0 and not is_kick_aiming()
	if _animation != null:
		_animation.set_shepherd(_shepherding)
	# A ragdoll owns the body outright: while it falls the capsule just
	# follows its hips along the ground, so where the body lands is where
	# the player is; while it waits to go rigid or blends into the get-up,
	# the capsule holds still. Through velocity, like the tackle hold below,
	# so move_and_slide still keeps it out of other players and the fence.
	if is_ragdolled():
		_speed = 0.0
		velocity.x = 0.0
		velocity.z = 0.0
		if _ragdoll.is_falling():
			var follow := (_ragdoll.hips_ground_position() - global_position) / delta
			follow.y = 0.0
			if follow.length() > Tuning.TACKLE_SLIDE_DIVE_SPEED * 2.0:
				follow = follow.normalized() * Tuning.TACKLE_SLIDE_DIVE_SPEED * 2.0
			velocity.x = follow.x
			velocity.z = follow.z
		return

	# A tackle being fought out owns both bodies (see "The tackle contest").
	match _contest_role:
		ContestRole.TACKLER:
			_step_contest(delta)
			return
		ContestRole.CARRIER:
			_follow_contest()
			return

	# A fend's palm on his chest owns the body the same way: stopped, then walked back.
	if _fend_held_age >= 0.0:
		_step_fend_held()
		return

	# A contesting ruckman's leap is committed: it carries him under the ball and into the other man,
	# and never turns him (Tuning's RUCK_MEET).
	if _action == Tuning.Action.HIT_OUT and _ruck_leap and not _fisting:
		_ruck_flight(delta)
		return

	# A bump's knockback overrides normal input-driven movement entirely
	# while it's still decaying — the hit is what's moving this body right
	# now, not the stick (see receive_bump()). Applied here, before
	# anything reads velocity for _speed/_heading, so the knocked-back
	# motion is what the rest of this frame (animation blend included)
	# actually sees.
	if _knockback.length_squared() > 0.0001:
		velocity.x = _knockback.x
		velocity.z = _knockback.z
		var brake := Tuning.BRAKING
		if _shove_push_timer > 0.0:
			brake = minf(brake, Tuning.FEND_SHOVE_BRAKE)
		if _release_shove:
			brake = Tuning.FEND_RELEASE_BRAKE
		_knockback = _knockback.move_toward(Vector3.ZERO, brake * delta)
		if _knockback.length_squared() <= 0.0001:
			_release_shove = false
		var horizontal_kb := Vector3(velocity.x, 0.0, velocity.z)
		_speed = horizontal_kb.length()
		# A fend's shove drives him back the way he came: he keeps facing the
		# carrier and goes backwards, not spun round to face where he is going.
		# The same for a ruckman knocked back in the air (_ruck_air_collide): he keeps facing the
		# man he met, he is not turned round to look where he is going.
		var ruck_met := Tuning.RUCK_FACE_EACH_OTHER and _is_ruck_contestant and _ruck_collided
		if _speed > Tuning.PIVOT_SPEED_THRESHOLD and _shove_push_timer <= 0.0 and not ruck_met:
			_heading = horizontal_kb / _speed
		return

	# A ruckman's leap drifts in under the ball (_ruck_reach), up to the tap.
	if _action == Tuning.Action.HIT_OUT and _ruck_reach():
		return

	# A tackle hold owns both bodies the same way — the tackler closes and
	# stays welded to the target, the target simply can't go anywhere.
	# Driven through velocity rather than by writing global_position so it
	# still goes through move_and_slide's own collision response on the
	# very next line of _physics_process, and neither body can be shoved
	# into geometry by the lock. See _begin_tackle_hold.
	if _tackle_hold_timer > 0.0 and is_instance_valid(_tackle_hold_partner) and not _wrestle.is_empty():
		_step_wrestle(delta)
		return
	if _tackle_hold_timer > 0.0 and is_instance_valid(_tackle_hold_partner):
		var to_partner := _tackle_hold_partner.global_position - global_position
		to_partner.y = 0.0
		if to_partner.length_squared() > 0.000001:
			_heading = to_partner.normalized()
		_speed = 0.0
		# Carried on together and braked out, not stopped dead on the frame
		# the tackle held (Tuning.TACKLE_HOLD_BRAKE).
		_tackle_hold_velocity = _tackle_hold_velocity.move_toward(Vector3.ZERO,
			Tuning.TACKLE_HOLD_BRAKE * delta)
		velocity.x = _tackle_hold_velocity.x
		velocity.z = _tackle_hold_velocity.z
		if _tackle_hold_is_tackler:
			# Where the tackler wants to be: TACKLE_HOLD_DISTANCE back
			# along the line to the target, closed within this one frame.
			var hold_spot := _tackle_hold_partner.global_position - _heading * Tuning.TACKLE_HOLD_DISTANCE
			var correction := hold_spot - global_position
			correction.y = 0.0
			# Closed in one frame, but never faster than the dive that got
			# here could have travelled — if the target is ever moved a
			# long way while the lock is live (it shouldn't be; see
			# _end_tackle_hold's callers) this drags rather than teleports.
			var closing := correction / delta
			velocity.x = closing.x
			velocity.z = closing.z
			var closing_speed := Vector2(closing.x, closing.z).length()
			if closing_speed > Tuning.TACKLE_SLIDE_DIVE_SPEED:
				var scale := Tuning.TACKLE_SLIDE_DIVE_SPEED / closing_speed
				velocity.x *= scale
				velocity.z *= scale
		return

	# A sling's throw owns the tackler's legs the same way: his run planted
	# out under the clip, stepping where the hit moves him (_step_sling_plant).
	if _action == Tuning.Action.TACKLE_SLING and Tuning.TACKLE_SLING_PLANT:
		_step_sling_plant(delta)
		return

	# The A-mark dive's slide owns the body the same way (_begin_safe_mark_dive):
	# a launch along the dive direction that eases off as he goes down. Before
	# the walk-back below so a dive that catches keeps sliding while the walk-back
	# waits (_mark_retreat_hold) for him to get up.
	if _mark_dive_timer > 0.0:
		_mark_dive_timer = _tick_down(_mark_dive_timer, delta)
		var slid := 1.0 - _mark_dive_timer / maxf(_mark_dive_total, 0.01)
		_heading = _mark_dive_dir
		_speed = lerpf(_mark_dive_speed, _mark_dive_speed * 0.25, slid)
		velocity.x = _heading.x * _speed
		velocity.z = _heading.z * _speed
		return

	# Walking back off a legal mark (Tuning.MARK_RETREAT_DISTANCE) owns the
	# body the same way. _heading is snapped to the attacking goal once, in
	# _begin_mark_retreat() — not touched here every frame — so the body
	# faces goal while the feet carry it backwards, locomotion_blend()
	# picking the backward run clip off the heading/velocity mismatch
	# rather than off facing ever pointing the wrong way. Distance is
	# retired at the intended rate rather than by measured displacement,
	# so being blocked by the fence or another body can't leave the
	# retreat running forever.
	if _mark_retreat_remaining > 0.0 and (_mark_retreat_hold > 0.0 or not is_on_own_feet()):
		# Down on a knee, or lying after a dive: he stays put for the clip, then
		# walks back. No sprint-cancel until he's up either. A free kick's taker
		# still getting up from the tackle that won it waits the same way.
		_mark_retreat_hold = _tick_down(_mark_retreat_hold, delta)
		_speed = 0.0
		velocity.x = 0.0
		velocity.z = 0.0
		return
	if _mark_retreat_remaining > 0.0:
		_try_cancel_mark_retreat()
	if _mark_retreat_remaining > 0.0 and Tuning.MARK_RETREAT_BRAKE_OUT:
		_step_mark_retreat(delta)
		return
	if _mark_retreat_remaining > 0.0:
		_mark_retreat_remaining = maxf(0.0,
			_mark_retreat_remaining - Tuning.MARK_RETREAT_SPEED * delta)
		_speed = Tuning.MARK_RETREAT_SPEED
		velocity.x = _mark_retreat_dir.x * _speed
		velocity.z = _mark_retreat_dir.z * _speed
		if _mark_retreat_remaining <= 0.0:
			# The retreat's own velocity is still sitting in `velocity` the
			# instant it ends — left alone, next frame's generic heading
			# read a few lines down ("if _speed > PIVOT_SPEED_THRESHOLD:
			# _heading = horizontal/_speed") would snap _heading straight
			# back to this frame's backward retreat direction, undoing the
			# goal-facing _begin_mark_retreat() just set and spinning the
			# body 180° the instant it's allowed to move again. Zeroing it
			# here, on the exact frame the walk-back finishes, is what
			# actually makes the goal-facing stick afterward.
			velocity.x = 0.0
			velocity.z = 0.0
			_speed = 0.0
		return

	# A set shot's run-up owns the body the same way: a walk into a jog
	# along the aim, and the kick the moment it's covered the distance.
	if _set_shot_run_up_remaining > 0.0:
		var progress := 1.0 - _set_shot_run_up_remaining / Tuning.SET_SHOT_RUN_UP_DISTANCE
		_speed = lerpf(Tuning.SET_SHOT_RUN_UP_SPEED.x, Tuning.SET_SHOT_RUN_UP_SPEED.y, progress)
		_set_shot_run_up_remaining = maxf(0.0, _set_shot_run_up_remaining - _speed * delta)
		_heading = _set_shot_run_up_dir
		velocity.x = _heading.x * _speed
		velocity.z = _heading.z * _speed
		if _set_shot_run_up_remaining <= 0.0:
			_cancel_goal_set_shot()
			_set_shot_kick = true
			_begin(Tuning.Action.KICK)
		return

	# Slide's dive-in owns the body the same way knockback does above, just
	# driving forward at a fixed speed instead of decaying — a committed
	# dash, not a bounce being absorbed. See _update_slide_dive.
	if _slide_dive_timer > 0.0:
		_heading = _slide_dive_direction
		_speed = Tuning.TACKLE_SLIDE_DIVE_SPEED
		velocity.x = _heading.x * _speed
		velocity.z = _heading.z * _speed
		return

	# Bump's hit-stick dash owns the body the same way Slide's dive-in does
	# just above — a committed lunge toward _bump_dash_direction, not the
	# stick. See _update_bump/_try_bump_contact.
	if _bump_dash_timer > 0.0:
		if _shoulder_bump:
			_shoulder_bump_run(delta)
			return
		_heading = _bump_dash_direction
		_speed = Tuning.BUMP_DASH_SPEED
		velocity.x = _heading.x * _speed
		velocity.z = _heading.z * _speed
		return

	# The carrier's juke and spin own the body the same way (_update_evade):
	# a committed cut or curve, fixed at the flick rather than following the
	# stick. The juke swings the heading onto the cut at EVADE_TURN_RATE (so
	# the body's own facing lags and the legs read as a plant and a cut); the
	# spin carries the run on a curve at a lower pace.
	if _evade_timer > 0.0 and _evade_sidestep:
		_sidestep_run()
		return
	if _evade_timer > 0.0:
		var swing := deg_to_rad(Tuning.EVADE_TURN_RATE) * delta
		var to_cut := _heading.signed_angle_to(_evade_dir, Vector3.UP)
		_heading = _heading.rotated(Vector3.UP, clampf(to_cut, -swing, swing)).normalized()
		_speed = _evade_speed
		velocity.x = _heading.x * _speed
		velocity.z = _heading.z * _speed
		return
	if _spin_timer > 0.0:
		var done := 1.0 - _spin_timer / Tuning.SPIN_DURATION
		_heading = _spin_from.rotated(Vector3.UP,
			_spin_side * deg_to_rad(Tuning.SPIN_CURVE_DEG) * done).normalized()
		_speed = _spin_speed
		velocity.x = _heading.x * _speed
		velocity.z = _heading.z * _speed
		return

	# Smother's own committed dive owns the body the same way — a lunge
	# toward _smother_dive_direction, re-aimed at the live target every
	# frame in _update_smother rather than frozen at launch. See
	# _update_smother/_try_smother_contact.
	if _smother_dive_timer > 0.0:
		_heading = _smother_dive_direction
		_speed = Tuning.SMOTHER_DIVE_SPEED
		velocity.x = _heading.x * _speed
		velocity.z = _heading.z * _speed
		return

	# The RB intercept's step toward where the handball passes (see
	# _update_intercept), re-aimed every frame.
	if _intercept_timer > 0.0:
		_heading = _intercept_dir
		_speed = _intercept_speed
		velocity.x = _heading.x * _speed
		velocity.z = _heading.z * _speed
		return

	# A Lunge's dash the same way, re-aimed at the carrier every frame — see
	# _try_lunge_tackle.
	if _lunge_dash_timer > 0.0 and is_instance_valid(_lunge_dash_target):
		var to_target := _lunge_dash_target.global_position - global_position
		to_target.y = 0.0
		if to_target.length_squared() > 0.0001:
			_heading = to_target.normalized()
		_speed = _lunge_dash_speed
		velocity.x = _heading.x * _speed
		velocity.z = _heading.z * _speed
		return

	# Stand-the-mark: this player has been obliged to hold their ground by
	# an opponent's legal mark (see _apply_stand_the_mark). Input is simply
	# ignored for movement purposes — facing/actions are untouched, only
	# repositioning is blocked, same as the real rule.
	if _frozen_timer > 0.0:
		# The man on the mark stands *on the mark*, not wherever they were
		# when it was taken. While still short of it, jog there under real
		# movement — a capped velocity, so the body collides and the run
		# clip plays — rather than being slid across the ground. Once within
		# MARK_STAND_ARRIVE_RADIUS, snap the last few centimetres and hold
		# exactly. The 10m retreat crowd has no anchor and just stops where
		# they are, so all of this is skipped for them.
		if _frozen_anchor.is_finite():
			if not is_on_own_feet():
				# Down or getting up: nobody is slid over to the mark (playtest
				# 2027-01-02). The body coasts to rest where it is, gets up, and
				# then walks, with at least MARK_STAND_UP_GRACE left to do it in.
				_frozen_timer = maxf(_frozen_timer, Tuning.MARK_STAND_UP_GRACE)
				var brake := _stun_brake if _stun_brake > 0.0 else Tuning.ACCELERATION
				velocity.x = move_toward(velocity.x, 0.0, brake * delta)
				velocity.z = move_toward(velocity.z, 0.0, brake * delta)
				_speed = Vector2(velocity.x, velocity.z).length()
				return
			var to_mark := Vector3(_frozen_anchor.x - global_position.x, 0.0,
				_frozen_anchor.z - global_position.z)
			var gap := to_mark.length()
			if gap > Tuning.MARK_STAND_ARRIVE_RADIUS:
				_heading = to_mark / gap
				var pace := Tuning.MARK_STAND_JOG_SPEED if gap > Tuning.MARK_STAND_WALK_WITHIN \
					else Tuning.MARK_STAND_WALK_SPEED
				_speed = move_toward(_speed, pace, Tuning.ACCELERATION * delta)
				velocity.x = _heading.x * _speed
				velocity.z = _heading.z * _speed
				return
			global_position = Vector3(_frozen_anchor.x, global_position.y, _frozen_anchor.z)
			var face := _frozen_facing
			if is_instance_valid(_frozen_face_target):
				var to_carrier := _frozen_face_target.global_position - global_position
				to_carrier.y = 0.0
				if to_carrier.length_squared() > 0.0001:
					face = to_carrier.normalized()
			if face != Vector3.ZERO:
				_heading = face
			# A backpedal latched when the freeze landed would pin his facing
			# (_update_facing returns early on it) for the whole hold (6X).
			_backpedaling = false
		_speed = 0.0
		velocity.x = 0.0
		velocity.z = 0.0
		return

	if _step_jostle(held_jostle, delta):
		return

	var wish := _brain.wish_direction(self)
	var gait := 0.0 if _stun_timer > 0.0 else stamina_limited_gait(_brain.gait())

	# move_and_slide()'s own collision response can leave `velocity` with a
	# sub-millimetre horizontal residue even for a player standing dead
	# still on flat ground (the floor-snap "bite" below re-triggers a
	# resting contact every physics frame, and each contact's slide
	# resolution can nudge velocity by a hair). That residue is otherwise
	# read straight into _speed/_heading, which locomotion_blend() then
	# reports to the AnimationTree as genuine motion — a standing player
	# would visibly twitch toward whatever clip that phantom direction
	# blends in. Snapping it to exact zero below the threshold nothing
	# gameplay-relevant ever needs kills the feedback loop at its source,
	# for every player this runs on, not just one screen's preview.
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	if horizontal.length_squared() < Tuning.LOCOMOTION_VELOCITY_DEADZONE ** 2:
		horizontal = Vector3.ZERO
		velocity.x = 0.0
		velocity.z = 0.0
	_speed = horizontal.length()
	if _speed > Tuning.PIVOT_SPEED_THRESHOLD:
		_heading = horizontal / _speed

	_turn_burst_timer = maxf(0.0, _turn_burst_timer - delta)

	if Tuning.AIR_BALLISTIC and _air_time > Tuning.AIR_BALLISTIC_DELAY:
		_update_airborne_locomotion(wish, delta)
		return

	var target_speed := 0.0
	if wish.length_squared() > 0.000001:
		_wish_dir = wish.normalized()

		# Backpedal gate: how far behind where the body is currently
		# *facing* (not travelling) the new input is. Hysteresis between
		# ENTER/EXIT so a diagonal push near the threshold doesn't flicker
		# in and out every frame.
		var facing_alignment := _yaw_direction(_facing_yaw).dot(_wish_dir)
		if _shepherding:
			# Shepherd stance: the backpedal's frozen facing for any direction
			# and no turn-out. Pinning the alignment inside the gate's
			# hysteresis band holds the state; the speed is set below.
			_backpedaling = true
			_backpedal_seconds = 0.0
			facing_alignment = 0.0
		if _backpedaling:
			_backpedal_seconds += delta
			if _backpedal_seconds >= Tuning.backpedal_turnout_duration(agility_scale):
				# Held it long enough that this stopped being a defender
				# reading the play and became a request to go that way.
				# Dropping out here hands this frame to the normal branch
				# below, which turns the body toward _heading (already the
				# stick direction, tracked every frame of the shuffle) at
				# the usual turn rate — so it reads as planting and running
				# out of the backpedal, not as a snap. No turn burst: that
				# belongs to the EXIT_DOT case, where facing has already
				# come around and there is only the drive-off left.
				_end_backpedal(true)
		if facing_alignment <= Tuning.BACKPEDAL_ENTER_DOT \
				and _speed <= Tuning.JOG_SPEED + Tuning.BACKPEDAL_ENTRY_SPEED_MARGIN \
				and not _backpedal_locked_out:
			_backpedaling = true
		elif facing_alignment >= Tuning.BACKPEDAL_EXIT_DOT:
			# Facing has caught up with the stick, whether it got here by
			# the player swinging it around or by the body turning after a
			# timeout — either way there is nothing left to lock out.
			_backpedal_locked_out = false
			if _backpedaling:
				# _heading was tracking the *old* (backward) wish_dir every
				# frame of the backpedal, not this frame's new one — left
				# stale it would read as a full reversal against the new
				# wish_dir below (alignment -1, REVERSE_SPEED_SCALE braking,
				# exactly the plant-and-pivot's brake instead of a drive-off).
				# Snap it to the new direction now: facing is already there
				# (that is what just triggered the exit), so there is
				# nothing left to turn through, only to drive off from —
				# that drive-off is the burst.
				_heading = _wish_dir
				_turn_burst_timer = Tuning.TURN_BURST_DURATION
			_end_backpedal(false)
		# Else: inside the hysteresis band — hold whatever state we're already in.

		if _backpedaling:
			# A defensive shuffle, not a sprint commitment: feet answer the
			# stick directly every frame, capped at BACKPEDAL_SPEED
			# regardless of gait input — you cannot backpedal at a sprint
			# with any control. _update_facing() leaves facing alone while
			# this is true.
			_heading = _wish_dir
			# _stun_timer forces gait to 0 above for every other path via
			# Tuning.speed_for_gait(0) == 0; BACKPEDAL_SPEED is a flat
			# constant that never reads gait, so it needs the same guard
			# explicitly or a stunned player could still shuffle backward.
			target_speed = Tuning.BACKPEDAL_SPEED * speed_scale if _stun_timer <= 0.0 else 0.0
			if _shepherding:
				target_speed = Tuning.SHEPHERD_SPEED * speed_scale if _stun_timer <= 0.0 else 0.0
		else:
			# From a near standstill there is no momentum to fight, so the
			# heading just snaps to intent. Without this a player stopped
			# facing north who presses south would compute a target speed
			# of zero forever and never get moving.
			if _speed <= Tuning.PIVOT_SPEED_THRESHOLD:
				_heading = _wish_dir

			# How much of your requested speed you get, given how far off
			# your current momentum it is. Dead ahead is full, square
			# across is half, straight back is REVERSE_SPEED_SCALE — this
			# is the plant-and-pivot case, a full-speed reversal, distinct
			# from the backpedal shuffle above.
			var alignment := _heading.dot(_wish_dir)
			target_speed = Tuning.speed_for_gait(gait) * speed_scale \
				* remap(alignment, -1.0, 1.0, Tuning.REVERSE_SPEED_SCALE, 1.0)

			var speed_ratio := clampf(_speed / Tuning.SPRINT_SPEED, 0.0, 1.0)
			var turn_rate := deg_to_rad(
				lerpf(Tuning.TURN_RATE_STANDING, Tuning.TURN_RATE_SPRINT, speed_ratio)) \
				* Tuning.agility_turn_rate_mult(agility_scale)
			var to_turn := _heading.signed_angle_to(_wish_dir, Vector3.UP)
			var step := clampf(to_turn, -turn_rate * delta, turn_rate * delta)
			_heading = _heading.rotated(Vector3.UP, step).normalized()
	else:
		_wish_dir = Vector3.ZERO
		_end_backpedal(false)

	# Planting to kick or handball costs you your legs for a moment; the
	# kick stance ahead of that (LT held, still aiming/repositioning) costs
	# less, same relationship as ADS-walk vs. firing in a shooter. Each mark
	# tier costs its own amount — see Tuning.action_speed_scale. A Safe
	# Mark held early costs a little while the player runs onto the drop,
	# and the mark's full plant once the ball is about to arrive
	# (_mark_safe_planted).
	if _action != Tuning.Action.NONE:
		# A leap in the air is ballistic: the run's momentum carries it (jump
		# probe 2026-12-08: a sprinter lost 1.9 m/s and a jogger over half
		# their pace in the air, because the landing's speed cost was applied
		# from take-off). The cost only applies on the ground, as the
		# landing recovery it was written for.
		if is_on_floor() or not Tuning.MARK_LEAP_KEEPS_MOMENTUM or _action != Tuning.Action.MARK_AGGRESSIVE:
			target_speed *= Tuning.action_speed_scale(_action)
	elif _charging:
		target_speed *= Tuning.KICK_STANCE_SPEED_SCALE
	elif _mark_readying:
		target_speed *= Tuning.MARK_SAFE_SPEED_SCALE if _mark_safe_planted \
			else Tuning.MARK_SAFE_APPROACH_SPEED_SCALE

	if _jostled_timer > 0.0:
		target_speed *= Tuning.JOSTLE_PARTNER_SPEED   # wrestled: not free to run

	var accel: float
	if _backpedaling:
		accel = Tuning.BACKPEDAL_ACCELERATION
	elif not is_on_floor():
		accel = Tuning.AIR_ACCELERATION
	else:
		accel = Tuning.ACCELERATION if target_speed > _speed \
			else (_stun_brake if _stun_timer > 0.0 and _stun_brake > 0.0 else Tuning.BRAKING)
	if _turn_burst_timer > 0.0 and target_speed > _speed:
		accel *= Tuning.TURN_BURST_ACCEL_MULT
	# Speeding up used to hold full ACCELERATION to the target and then drop to
	# zero in one tick: a corner in the speed curve that the stride and the
	# lean read as a snap into top speed. Over the last ACCEL_TAPER_BAND m/s
	# the push eases off in proportion to the gap left (floored, so it still
	# arrives). Only when speeding up on the ground, not backpedalling.
	if Tuning.ACCEL_TAPER_ENABLED and not accel_taper_off and target_speed > _speed and is_on_floor() and not _backpedaling:
		var gap := target_speed - _speed
		accel *= clampf(gap / Tuning.ACCEL_TAPER_BAND, Tuning.ACCEL_TAPER_FLOOR, 1.0)
	_speed = move_toward(_speed, target_speed, accel * delta)

	velocity.x = _heading.x * _speed
	velocity.z = _heading.z * _speed


## Off the ground the run is ballistic (2026-12-23 playtest: a player leaping
## for a mark "runs in the air" and pivots, a helicopter hover that moves far
## more than the pose does). The ground code above kept full authority in the
## air: the backpedal and standstill branches set _heading to the stick every
## frame and the turn-rate step swung it round, and only the speed was held to
## AIR_ACCELERATION, so a leap could be redirected at will. Now the horizontal
## velocity keeps its size and only bends toward the stick at AIR_ACCELERATION
## (a metre a second takes half a second), the way a body in flight can only
## lean. Heading follows the travel, so the landing starts from where he went.
func _update_airborne_locomotion(wish: Vector3, delta: float) -> void:
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	var held := flat.length()
	if wish.length_squared() > 0.000001 and held > 0.01:
		flat = flat.move_toward(wish.normalized() * held, Tuning.AIR_ACCELERATION * delta)
		# Bending must not shorten or lengthen it: steering, not braking.
		flat = flat.normalized() * held
	velocity.x = flat.x
	velocity.z = flat.z
	_speed = held
	if held > Tuning.PIVOT_SPEED_THRESHOLD:
		_heading = flat / held
	_end_backpedal(false)


## Turns the body to face `point` this instant. For scripted drills
## (DrillBrain): a bot's kick is aimed along its body facing at stance
## start (_current_look_yaw), so it squares up to the target first.
func face_toward(point: Vector3) -> void:
	var to_point := point - global_position
	to_point.y = 0.0
	if to_point.length_squared() < 0.0001:
		return
	_facing_yaw = atan2(-to_point.x, -to_point.z)
	rotation.y = _facing_yaw


## Turns the body to face along `direction` now and keeps it there: the heading as well as
## the facing, so _update_facing does not turn it back to where it was going (face_toward
## leaves the heading, which is only right for a body about to run). The ruckmen, placed to
## face each other.
func face_direction(direction: Vector3) -> void:
	direction.y = 0.0
	if direction.length_squared() < 0.0001:
		return
	_heading = direction.normalized()
	_wish_dir = _heading   # a standing body pivots to its last wish (_update_facing): it must not undo this
	_facing_yaw = atan2(-_heading.x, -_heading.z)
	rotation.y = _facing_yaw


## The aim yaw whose launch, with the momentum this body carries into the
## ball (_launch_from, DISPOSAL_MOMENTUM_TRANSFER), heads flat at `point`
## at the current charge: the aim leads against a sideways run the way a
## kicker on the run kicks across the ball. Straight at the point if the
## run is too fast for the kick to cancel.
func _aim_yaw_for_point(point: Vector3) -> float:
	var to_point := point - global_position
	to_point.y = 0.0
	if to_point.length_squared() < 0.0001:
		return _kick_aim_yaw
	var d := to_point.normalized()
	var m := Vector3(velocity.x, 0.0, velocity.z) * Tuning.DISPOSAL_MOMENTUM_TRANSFER
	var elevation := deg_to_rad(lerpf(Tuning.KICK_MIN_ANGLE, Tuning.KICK_MAX_ANGLE, _kick_charge))
	var s := lerpf(Tuning.KICK_MIN_SPEED, Tuning.KICK_MAX_SPEED, _kick_charge) * kick_power_scale * cos(elevation)
	# Solve |lambda d - m| = s for the forward root: s a + m = lambda d.
	var dm := d.dot(m)
	var disc := dm * dm - m.length_squared() + s * s
	var aim := d
	if disc >= 0.0 and s > 0.001:
		aim = (d * (dm + sqrt(disc)) - m) / s
	return atan2(-aim.x, -aim.z)


## The kick charge that lands a kick from here `distance` metres away, by
## the same flight model the aiming line draws (KickTrajectory), for a
## scripted kicker (DrillBrain). A bisection on the reach: the flight gets
## longer as the charge goes up. Full charge if even that's short.
func charge_for_distance(distance: float) -> float:
	var low := 0.0
	var high := 1.0
	for i in 12:
		var mid := (low + high) * 0.5
		var params := _kick_parameters(mid, false)
		var points := _kick_trajectory._simulate(params.origin, params.launch_velocity)
		var landing: Vector3 = points[points.size() - 1] if not points.is_empty() else params.origin
		var reach := Vector2(landing.x - params.origin.x, landing.z - params.origin.z).length()
		if reach < distance:
			low = mid
		else:
			high = mid
	return high


func _update_facing(delta: float) -> void:
	# In a contest the tackler faces who they hold; the carrier is not turned
	# round to face them.
	if _contest_role == ContestRole.CARRIER:
		return
	if _contest_role == ContestRole.TACKLER and is_instance_valid(_contest_other):
		var held := _contest_other.global_position - global_position
		held.y = 0.0
		if held.length_squared() > 0.01:
			_facing_yaw = rotate_toward(_facing_yaw, atan2(-held.x, -held.z),
				deg_to_rad(Tuning.FACING_TURN_RATE) * delta)
			rotation.y = _facing_yaw
		return
	# A jostle faces the ball it is being fought over: the back to him when
	# backed in, the chest into his back when behind.
	if is_jostling() and not is_ragdolled() and _action == Tuning.Action.NONE:
		var over := _jostle_point - global_position
		over.y = 0.0
		if over.length_squared() > 0.01:
			_facing_yaw = rotate_toward(_facing_yaw, atan2(-over.x, -over.z),
				deg_to_rad(Tuning.JOSTLE_TURN_RATE) * delta)
			rotation.y = _facing_yaw
			return
	# The whole backpedal mechanic: the body keeps reading the play instead
	# of chasing the direction the feet are shuffling in. Facing simply
	# doesn't move — see _update_locomotion for where the feet do.
	if _backpedaling:
		return
	# A ragdoll's get-up has placed the body to match the clip's lying
	# pose; turning it now would spin the clip on the turf.
	if is_ragdolled():
		return
	var desired := _heading
	# Standing still, the body turns to the stick (a pivot)... except on the
	# mark (6X): there _update_locomotion points _heading at the kicker, and
	# a frozen AI's wish (where it would run if it could) used to win here,
	# so the man on the mark faced off at whatever it wanted to chase.
	var on_the_mark := _frozen_timer > 0.0 and _frozen_anchor.is_finite()
	if _speed <= Tuning.PIVOT_SPEED_THRESHOLD and _wish_dir != Vector3.ZERO and not on_the_mark:
		desired = _wish_dir
	# A brain can ask for a body that reads the play while the feet go their
	# own way (PlayerBrain.look_direction: the AI's off-ball flow, a defender
	# on his man facing the ball). Never in an action, which has its own
	# facing, and never on the mark.
	if not on_the_mark and _action == Tuning.Action.NONE:
		var look := _brain.look_direction(self)
		if look != Vector3.ZERO:
			desired = look
	# A node's forward is -Z, so the yaw that points -Z along `desired`.
	var target_yaw := atan2(-desired.x, -desired.z)
	_facing_yaw = rotate_toward(_facing_yaw, target_yaw,
		deg_to_rad(Tuning.FACING_TURN_RATE) * Tuning.agility_turn_rate_mult(agility_scale) * delta)
	rotation.y = _facing_yaw


## (strafe, forward) in -1..1, relative to where the body is facing.
## Non-zero on the strafe axis exactly when the velocity has fallen
## behind the facing — i.e. mid-turn — which is what makes the blend
## space earn its keep even in a game where you mostly run forwards.
func locomotion_blend() -> Vector2:
	var horizontal := Vector3(velocity.x, 0.0, velocity.z)
	# This is called after move_and_slide() has already run for the frame
	# (see _physics_process), so `velocity` here is move_and_slide's own
	# collision-response output, not the value _update_locomotion() set —
	# a standing player's velocity can pick up sub-millimetre horizontal
	# noise from the floor-contact slide resolution even when nothing is
	# actually moving. The deadzone in _update_locomotion() guards a
	# different, earlier read of velocity and does not catch this one;
	# this is the read that actually feeds the AnimationTree, so it needs
	# its own guard, applied at the one place its output is used, rather
	# than trusting an upstream snap that runs before move_and_slide has
	# had its say.
	if horizontal.length_squared() < Tuning.LOCOMOTION_VELOCITY_DEADZONE ** 2:
		horizontal = Vector3.ZERO
	var forward := -global_transform.basis.z
	var right := global_transform.basis.x
	return Vector2(
		clampf(right.dot(horizontal) / Tuning.SPRINT_SPEED, -1.0, 1.0),
		clampf(forward.dot(horizontal) / Tuning.SPRINT_SPEED, -1.0, 1.0))


## CharacterBody3D does not shove rigid bodies on its own. Running
## through a loose ball has to actually move it, or the ball reads as
## scenery.
func _push_rigid_bodies() -> void:
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		var body := collision.get_collider() as RigidBody3D
		if body == null:
			continue
		if body is Ball and (body as Ball).is_held:
			continue
		var push := -collision.get_normal()
		push.y = 0.0
		if push.length_squared() < 0.000001:
			continue
		var strength := Tuning.PLAYER_PUSH_FORCE * body.mass \
			* clampf(_speed / Tuning.SPRINT_SPEED, 0.15, 1.0)
		body.apply_impulse(
			push.normalized() * strength,
			collision.get_position() - body.global_position)


## Two capsules meeting (no tackle, no bump): both players' animations get
## the push (Tuning's "Body contact reaction"). `pre_slide` is this body's
## velocity before move_and_slide took the collision out of it.
func _react_to_body_contact(pre_slide: Vector3, delta: float) -> void:
	_contact_react_cooldown = maxf(_contact_react_cooldown - delta, 0.0)
	if _animation == null or _contact_react_cooldown > 0.0 or is_ragdolled():
		return
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		var other := collision.get_collider() as PlayerController
		if other == null or other == _ragdoll_partner or other.is_ragdolled() \
				or other._contact_react_cooldown > 0.0:
			continue
		# The palm that stopped him is the contact (receive_fend_hold took the landing): he does
		# not also throw his arms round the man whose arm is holding him off.
		if (_fend_held_age >= 0.0 and other == _fend_held_by) \
				or (other._fend_held_age >= 0.0 and other._fend_held_by == self):
			continue
		var normal := collision.get_normal()   # from them to me
		normal.y = 0.0
		if normal.length_squared() < 0.0001:
			continue
		normal = normal.normalized()
		var relative := Vector3(other.velocity.x - pre_slide.x, 0.0, other.velocity.z - pre_slide.z)
		var closing := relative.dot(normal)
		if closing < Tuning.BODY_CONTACT_REACT_SPEED:
			continue
		# Along the normal, and across it as far as friction carries (a body
		# clipped off-centre is turned by it): contact_change.
		var change := contact_change(relative, normal)
		# Half the closing speed each, whatever the masses: it's a look, not
		# the collision (the capsules have already slid as they always did).
		# How much it takes out of each is the tackle formula's read of the
		# same contact with the other one as the hitter (take_knock).
		var mine := TackleBalance.contact_metrics(other.global_position, other.velocity,
			global_position, pre_slide)
		var theirs := TackleBalance.contact_metrics(global_position, pre_slide,
			other.global_position, other.velocity)
		take_knock(change * 0.5, TackleBalance.balance_loss(closing,
				float(mine.approach_angle), other.body_mass / maxf(body_mass, 1.0)),
			(-global_transform.basis.z).dot(-normal) >= Tuning.BODY_CONTACT_HANDS_DOT, Vector3.INF, -normal, other)
		other.take_knock(-change * 0.5, TackleBalance.balance_loss(closing,
				float(theirs.approach_angle), body_mass / maxf(other.body_mass, 1.0)),
			(-other.global_transform.basis.z).dot(normal) >= Tuning.BODY_CONTACT_HANDS_DOT, Vector3.INF, normal, self)
		_contact_react_cooldown = Tuning.BODY_CONTACT_REACT_COOLDOWN
		other._contact_react_cooldown = Tuning.BODY_CONTACT_REACT_COOLDOWN
		return


## Whether capsule contacts trade momentum for this player (Tuning's
## CONTACT_MOMENTUM, on a model in CONTACT_MOMENTUM_MODELS).
func _has_contact_momentum() -> bool:
	return Tuning.CONTACT_MOMENTUM and _animation != null \
		and Tuning.CONTACT_MOMENTUM_MODELS.has(_animation.model_key())


## Two capsules meeting hard trade momentum (Tuning's "Contact momentum"):
## move_and_slide has just taken all of `pre_slide` that went into the other
## player out of this one, as if they were a wall. Along the line between
## them the contact is perfectly inelastic: the pair leaves at
## u = (m1·v1n + m2·v2n) / (m1 + m2). This body gets u back along that line
## (the sideways part as the slide left it, or as the run had it if the
## slide stopped the body dead), so locomotion reads its speed on from there
## instead of from zero; the other takes the change (absorb_contact). A
## touch under CONTACT_MOMENTUM_MIN_CLOSING moves nobody: this body just
## keeps pace with one going away. The first player contact only, as the
## reaction above.
func _exchange_contact_momentum(pre_slide: Vector3) -> void:
	if not _has_contact_momentum() or not _contact_movable():
		return
	var other: PlayerController = null
	var normal := Vector3.ZERO   # from them to me
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		var touched := collision.get_collider() as PlayerController
		if touched != null and touched != _ragdoll_partner:
			other = touched
			normal = collision.get_normal()
			break
	if other == null and is_on_wall():
		# move_and_slide's square-on wall stop (wall_min_slide_angle) leaves
		# whoever it met out of the slide list, with only is_on_wall() and
		# the normal to say so: the player straight through that normal.
		var wall := get_wall_normal()
		wall.y = 0.0
		if wall.length_squared() > 0.0001:
			wall = wall.normalized()
			normal = wall
			other = _nearest_player(Tuning.CONTACT_MOMENTUM_WALL_REACH,
				func(o: PlayerController) -> bool:
					var to := o.global_position - global_position
					to.y = 0.0
					return o != _ragdoll_partner and to.length_squared() > 0.0001 \
						and to.normalized().dot(-wall) >= 0.8)
	if other == null or not other._contact_movable():
		return
	# The palm holding him off is the exchange (receive_fend_hold): the capsules do not trade
	# a second one on top, which held a walked-back man to half his pace.
	if (_fend_held_age >= 0.0 and other == _fend_held_by) \
			or (other._fend_held_age >= 0.0 and other._fend_held_by == self):
		return
	normal.y = 0.0
	if normal.length_squared() < 0.0001:
		return
	normal = normal.normalized()
	var pre_flat := Vector3(pre_slide.x, 0.0, pre_slide.z)
	var mine := pre_flat.dot(normal)
	var theirs := Vector3(other.velocity.x, 0.0, other.velocity.z).dot(normal)
	if theirs - mine <= 0.0:
		return
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	var now := flat.dot(normal)
	var keep := 0.0
	if theirs - mine < Tuning.CONTACT_MOMENTUM_MIN_CLOSING:
		# A touch, not a hit: slide off them as off a moving body,
		# keeping up with them as far as they're going away (the slide
		# took everything, as if they stood still: a chaser who
		# brushed a carrier's back stopped dead the tick after).
		keep = theirs
		if keep >= now:
			return
	else:
		keep = (body_mass * mine + other.body_mass * theirs) \
			/ maxf(body_mass + other.body_mass, 1.0)
		other.absorb_contact(normal * (keep - theirs))
	# Along them `keep`; across, what the slide left, or the run's own if
	# it took that too: move_and_slide stops a body dead against a
	# "wall" it meets within wall_min_slide_angle of square, and another
	# player's back straight ahead is one (a bumper running on behind
	# the man he'd moved went 7.4 -> 0 m/s, sideways and all).
	var side := flat - normal * now
	var pre_side := pre_flat - normal * mine
	if side.length_squared() < pre_side.length_squared():
		side = pre_side
	flat = side + normal * keep
	velocity.x = flat.x
	velocity.z = flat.z


## Whether a capsule contact can move this body (_exchange_contact_momentum):
## on its feet and its own, not in a hold, a knockback or frozen on a mark,
## and not in one of locomotion's committed moves (a dive, a dash, a juke, a
## walk-back), which set their velocity afresh every tick: a slide dive that
## clipped a carrier's back pumped him up to 8.2 m/s, a push a tick, and
## their contacts are the tackle's and the bump's to resolve.
func _contact_movable() -> bool:
	return _shove_free() and _frozen_timer <= 0.0 and _slide_dive_timer <= 0.0 \
		and _bump_dash_timer <= 0.0 and _evade_timer <= 0.0 and _spin_timer <= 0.0 \
		and _smother_dive_timer <= 0.0 and _intercept_timer <= 0.0 \
		and _lunge_dash_timer <= 0.0 and _set_shot_run_up_remaining <= 0.0 \
		and _mark_retreat_remaining <= 0.0


## Another player ran into this one (_exchange_contact_momentum): `dv`
## (world, m/s) is the change of velocity the hit means for this body. As
## much of it as goes against this body's own run comes out of the run (the
## legs were driving into the hit and stop); of the rest, the planted feet
## take CONTACT_MOMENTUM_BRACE into the turf and what's left is a recovery
## step, braked out at MUSCLE_STEP_BRAKE without touching locomotion's speed.
func absorb_contact(dv: Vector3) -> void:
	dv.y = 0.0
	var size := dv.length()
	if size < 0.0001:
		return
	var along := dv / size
	var run := Vector3(velocity.x - _step_applied.x, 0.0, velocity.z - _step_applied.z)
	var against := clampf(-run.dot(along), 0.0, size)
	velocity += along * against
	var shove := size - against - (Tuning.CONTACT_MOMENTUM_BRACE if is_on_floor() else 0.0)
	if shove > 0.0001:
		on_recovery_step(along * shove)


## Shoulder to shoulder (Tuning's "Shoulder-to-shoulder push"): two
## capsules pressed together while both run the same way. Each drives into
## the other with mass × run speed × stamina tone, as the held-up wrestle's
## drive is sized, and the pair moves sideways toward the weaker one at
## SHOULDER_PUSH_SPEED × the difference of their shares, so the heavier or
## faster player runs the other off their line. Both trunks lean in
## (PlayerAnimation.set_press), the contact reaction's own lean. Sets both
## players' target, so it doesn't matter which capsule reported the touch.
func _shoulder_push() -> void:
	if not Tuning.SHOULDER_PUSH_ENABLED or not _shove_free() or is_jostling():
		return
	for i in get_slide_collision_count():
		var other := get_slide_collision(i).get_collider() as PlayerController
		if other == null or other == _ragdoll_partner or not other._shove_free() \
				or other.is_jostling():
			continue
		var mine := Vector3(velocity.x, 0.0, velocity.z)
		var theirs := Vector3(other.velocity.x, 0.0, other.velocity.z)
		if mine.length() < Tuning.SHOULDER_PUSH_MIN_SPEED or theirs.length() < Tuning.SHOULDER_PUSH_MIN_SPEED 				or mine.normalized().dot(theirs.normalized()) < Tuning.SHOULDER_PUSH_ALIGN:
			continue
		# Across both runs, from me to them (the collision normal tilts with
		# the capsules' overlap; the push is square to where they're going).
		var run := (mine + theirs).normalized()
		var to_other := other.global_position - global_position
		to_other.y = 0.0
		to_other -= run * to_other.dot(run)
		if to_other.length_squared() < 0.0001:
			continue
		to_other = to_other.normalized()
		var drive_me := body_mass * mine.length() * stamina_tone()
		var drive_them := other.body_mass * theirs.length() * other.stamina_tone()
		var gain := (drive_me - drive_them) / maxf(drive_me + drive_them, 0.001)
		var pair_velocity := to_other * Tuning.SHOULDER_PUSH_SPEED * gain
		_shove_target = pair_velocity
		other._shove_target = pair_velocity
		_shove_time = Tuning.SHOULDER_PUSH_HOLD
		other._shove_time = Tuning.SHOULDER_PUSH_HOLD
		if _animation != null:
			_animation.set_press(to_other, Tuning.SHOULDER_PUSH_LEAN_DEG)
		if other._animation != null:
			other._animation.set_press(-to_other, Tuning.SHOULDER_PUSH_LEAN_DEG)
		return


## Wrestling for position, or being wrestled (Jostle).
func is_jostling() -> bool:
	return _jostle_spot != Jostle.Spot.NONE or _jostled_timer > 0.0


## Where this body is on the man it is wrestling (NONE: not wrestling anyone).
func jostle_spot() -> Jostle.Spot:
	return _jostle_spot


## LT in a marking contest (Jostle): the body goes to the nearest opponent and
## fights them for position, and while they're touching the stronger drive walks
## the pair (the shoulder push's channel, _apply_shove). Returns true when this
## tick's velocity is the jostle's. `held` is last tick's spot (NONE to start).
func _step_jostle(held: Jostle.Spot, delta: float) -> bool:
	if not Tuning.JOSTLE_ENABLED or not _brain.wants_shepherd() or is_carrying() \
			or _action != Tuning.Action.NONE or _stun_timer > 0.0 or is_kick_aiming() \
			or not is_on_floor():
		return false
	var ball := _live_ball()
	if ball == null:
		return false
	var point: Variant = Jostle.contest_point(global_position, ball, ball.holder() as PlayerController)
	if point == null:
		return false
	var partner := Jostle.pick_partner(self, _jostle_partner if held != Jostle.Spot.NONE else null)
	if partner == null:
		return false
	var to_them := partner.global_position - global_position
	to_them.y = 0.0
	var gap := to_them.length()
	if gap < 0.01:
		return false
	var line := to_them / gap
	var push := _brain.wish_direction(self)
	push.y = 0.0
	push = push.limit_length(1.0)
	if _brain.gait() > Tuning.GAIT_JOG + 0.05 and push.length() > 0.5 \
			and -push.normalized().dot(line) >= Tuning.JOSTLE_ESCAPE_STICK:
		return false   # sprinting off them

	if held == Jostle.Spot.NONE or partner != _jostle_partner:
		_jostle_velocity = Vector3(velocity.x, 0.0, velocity.z) - _shove
	_jostle_partner = partner
	_jostle_point = point
	_jostle_spot = Jostle.classify(global_position, partner.global_position, point, held)
	var goal := Jostle.stand_at(global_position, partner.global_position, point, _jostle_spot)
	var pull := goal - global_position
	pull.y = 0.0
	pull = (pull * Tuning.JOSTLE_PULL_GAIN).limit_length(Tuning.JOSTLE_PULL_SPEED)
	var touching := gap < Tuning.JOSTLE_CONTACT
	var step := push * Tuning.JOSTLE_MOVE_SPEED
	if touching:
		step -= line * maxf(step.dot(line), 0.0)   # into them is the push below, not ground gained
	var their_feet := Vector3(partner.velocity.x, 0.0, partner.velocity.z) - partner._shove \
		- partner._jostle_applied
	var top := Tuning.speed_for_gait(stamina_limited_gait(1.0)) * speed_scale
	_jostle_velocity = _jostle_velocity.move_toward((their_feet + pull + step).limit_length(top),
		Tuning.ACCELERATION * delta)
	velocity.x = _jostle_velocity.x
	velocity.z = _jostle_velocity.z
	_speed = _jostle_velocity.length()
	if _speed > Tuning.PIVOT_SPEED_THRESHOLD:
		_heading = _jostle_velocity / _speed
	_wish_dir = push.normalized() if push.length_squared() > 0.0001 else Vector3.ZERO
	# The stance and its backpedal give way to the jostle's own.
	_shepherding = false
	_end_backpedal(false)
	if _animation != null:
		_animation.set_shepherd(false)

	if gap > Tuning.JOSTLE_POSE_REACH:
		return true
	partner._jostled_timer = Tuning.JOSTLE_HOLD
	if partner._jostle_spot == Jostle.Spot.NONE:
		partner._jostle_point = point
	if _animation != null:
		_animation.set_jostle(_jostle_spot, partner)
	if partner._animation != null:
		partner._animation.set_jostle(Jostle.mirror(_jostle_spot), self)
	if not touching:
		_jostle_walk = Vector3.ZERO
		partner._jostle_walk = Vector3.ZERO
		return true
	var edge := Jostle.winning(Jostle.drive(self, push, line, _jostle_spot),
		Jostle.drive(partner, partner._wish_dir, -line, Jostle.mirror(_jostle_spot)))
	edge = signf(edge) * maxf(absf(edge) - Tuning.JOSTLE_DEADZONE, 0.0) / (1.0 - Tuning.JOSTLE_DEADZONE)
	var walked := line * edge * Tuning.JOSTLE_PUSH_SPEED
	_jostle_walk = walked
	partner._jostle_walk = walked
	if _animation != null:
		_animation.set_press(line, Tuning.JOSTLE_LEAN_DEG)
	if partner._animation != null:
		partner._animation.set_press(-line, Tuning.JOSTLE_LEAN_DEG)
	return true


## The last tick's push comes back out before locomotion reads the velocity: the
## speed is rebuilt from whatever is there, so a push left in would pile up on a
## body standing still. Only what survived the collision is taken back, and the
## lean goes with the jostle.
func _take_back_jostle_push() -> void:
	if _jostle_applied == Vector3.ZERO:
		return
	var along := _jostle_applied.normalized()
	velocity -= along * clampf(velocity.dot(along), 0.0, _jostle_applied.length())
	_jostle_applied = Vector3.ZERO


func _apply_jostle_push() -> void:
	if _jostle_walk == Vector3.ZERO:
		return
	if not is_jostling() or not _shove_free():
		_jostle_walk = Vector3.ZERO
		if _animation != null and _wrestle.is_empty():
			_animation.set_press(Vector3.ZERO, 0.0)
		return
	velocity.x += _jostle_walk.x
	velocity.z += _jostle_walk.z
	_jostle_applied = _jostle_walk


## Whether this body can take part in a shoulder push: on its feet, not in
## a hold, a knockback or a ragdoll's charge.
func _shove_free() -> bool:
	return not is_ragdolled() and _tackle_hold_timer <= 0.0 and _wrestle.is_empty() 		and _knockback.length_squared() < 0.0001 and _fend_held_age < 0.0


## Adds the push to the velocity locomotion just set (it's rebuilt from the
## heading each tick, so this never accumulates), easing in and out on
## SHOULDER_PUSH_SETTLE. When the press ends the lean is let go.
func _apply_shove(delta: float) -> void:
	if _shove_time > 0.0:
		_shove_time -= delta
		if _shove_time <= 0.0 or not _shove_free():
			_shove_time = 0.0
			_shove_target = Vector3.ZERO
			if _animation != null and _wrestle.is_empty():
				_animation.set_press(Vector3.ZERO, 0.0)
	if _shove == Vector3.ZERO and _shove_target == Vector3.ZERO:
		return
	_shove = _shove.lerp(_shove_target, 1.0 - exp(-delta / Tuning.SHOULDER_PUSH_SETTLE))
	if _shove_target == Vector3.ZERO and _shove.length_squared() < 0.0004:
		_shove = Vector3.ZERO
		return
	if _shove_free():
		velocity.x += _shove.x
		velocity.z += _shove.z


## A knock's recovery step (PlayerRagdoll._maybe_step): `dv` (world, m/s)
## is the whole body's change of velocity the step carries.
func on_recovery_step(dv: Vector3) -> void:
	_step_velocity += Vector3(dv.x, 0.0, dv.z)


## Adds a recovery step's velocity to the one locomotion just set, braking
## it out. Dropped the moment anything else owns the body (a ragdoll, a
## hold, a knockback), as the shove is.
func _apply_recovery_step(delta: float) -> void:
	if _step_velocity == Vector3.ZERO:
		return
	if not _shove_free():
		_step_velocity = Vector3.ZERO
		return
	velocity.x += _step_velocity.x
	velocity.z += _step_velocity.z
	_step_applied = _step_velocity
	_step_velocity = _step_velocity.move_toward(Vector3.ZERO, Tuning.MUSCLE_STEP_BRAKE * delta)


## A knock this player takes on their feet: `push` is the change of velocity
## the contact means for them (world, m/s), `b` how much it takes out of
## their balance (TackleBalance's formula on the contact, 0-1), `hands`
## whether the other body is in front to put their hands to, `before` the
## velocity they had before the contact changed it (default: as they are
## now). On a rig that can ragdoll the upper body takes it on physics
## (Tuning's "Physical contact reactions"): the trunk starts at `before`, so
## a body whose legs were stopped or turned lurches on by its own momentum,
## plus a push of body mass × push × IMPULSE_SHARE at the chest where the
## other body met it, at tone 1 - TONE_DROP·b times their stamina's.
## Otherwise PlayerAnimation's procedural sway. Either way the arms come up
## to a body in front: on physics, the brace is in the animated pose the
## arms follow. Never changes velocity, possession or anything else in
## gameplay.
## `toward` (flat, unit) points at the other body: the push lands on that
## side of the chest, CONTACT_REACT_CHEST_RADIUS out, so any part of it
## across that line turns the trunk (Tuning's "Direction from the angle of
## contact"). Without it the push lands as it used to, on its own line.
## `by` is the other body, for the hands to land on (PlayerAnimation's
## set_hands_target / ArmIK); null keeps the plain forward swing.
## `stagger` false: the knock may not become a whole-body stagger (muscle
## models, PlayerRagdoll._should_stagger). The tackle's own knocks pass false:
## whether anyone in a tackle goes down is the tackle's call.
## `arms` false: the arms do not come up to the body in front (a man held off at arm's
## length keeps them where the run had them: they were hugging the carrier).
func take_knock(push: Vector3, b: float, hands := false, before := Vector3.INF,
		toward := Vector3.ZERO, by: PlayerController = null, stagger := true, arms := true) -> void:
	b = clampf(b, 0.0, 1.0)
	body_hit.emit(&"contact", b)
	if _animation != null and hands:
		_animation.set_hands_target(by)
	stamina = clampf(stamina - Tuning.STAMINA_CONTACT_COST * b, 0.0, 1.0)
	if _knock_on_physics(push, b, before, toward, stagger, arms):
		if _animation != null and hands:
			_animation.react_to_contact(Vector3.ZERO, true)
		return
	if _animation != null:
		_animation.react_to_contact(push, hands)


## Dev hook (the Body Lab's poke, ScenarioRunner's "poke" event): a push of
## `impulse` (N·s, world) on `bone`, `offset` from that body's centre, with
## nobody there to have made it. The same hit dictionaries a real contact
## builds: `fall` false is a knock on the feet (the upper body on physics,
## as _knock_on_physics does it), true a whole-body fall at motor strength
## `tone`. Returns false if this rig can't ragdoll. Nothing in a match calls
## it; Phase 4 of docs/MOTOR_CONTROL_AUDIT.md turns the idea into a real
## ContactEvent every contact goes through.
func dev_poke(impulse: Vector3, bone: StringName, offset: Vector3, tone: float, fall: bool) -> bool:
	var rig := get_node_or_null(^"Rig") as HumanoidRig
	if not PlayerRagdoll.supported(rig):
		return false
	var flat_velocity := Vector3(velocity.x, 0.0, velocity.z)
	var hit := {"impulse": impulse, "bone": bone, "contact_offset": offset, "mass_kg": body_mass,
		"velocity": flat_velocity}
	if fall:
		hit["strength"] = tone
		hit["body_share"] = Tuning.TACKLE_RAGDOLL_BODY_SHARE
		return _begin_ragdoll(hit)
	if _ragdoll == null:
		_ragdoll = PlayerRagdoll.new(self, rig, _animation)
	hit["tone"] = tone * stamina_tone()
	hit["arms"] = not is_carrying()
	if not _ragdoll.react(hit):
		return false
	if _animation != null:
		_animation.clear_contact_reaction()
	return true


## What a contact does to the velocity of the body it lands on (Tuning's
## "Direction from the angle of contact"). `relative` is the hitter's
## velocity relative to that body, `normal` the unit line from the hitter
## into it: the closing speed along the normal, plus the rubbing speed across
## it up to CONTACT_FRICTION times that. Nothing if they aren't closing.
static func contact_change(relative: Vector3, normal: Vector3) -> Vector3:
	relative.y = 0.0
	var closing := relative.dot(normal)
	if closing <= 0.0:
		return Vector3.ZERO
	var across := relative - normal * closing
	return normal * closing + across.limit_length(closing * Tuning.CONTACT_FRICTION)


func _knock_on_physics(push: Vector3, b: float, before: Vector3, toward := Vector3.ZERO,
		stagger := true, arms := true) -> bool:
	if not Tuning.CONTACT_RAGDOLL_ENABLED or is_ragdolled():
		return false
	var flat := Vector3(push.x, 0.0, push.z)
	var lurch := Vector3(before.x - velocity.x, 0.0, before.z - velocity.z) if before.is_finite() 		else Vector3.ZERO
	if flat.length_squared() < 0.0001 and lurch.length_squared() < 0.0001:
		return false
	var rig := get_node_or_null(^"Rig") as HumanoidRig
	if not PlayerRagdoll.supported(rig):
		return false
	if _ragdoll == null:
		_ragdoll = PlayerRagdoll.new(self, rig, _animation)
	var impulse := flat * body_mass * Tuning.CONTACT_REACT_IMPULSE_SHARE
	if impulse.length() > Tuning.CONTACT_REACT_IMPULSE_MAX:
		impulse = impulse.normalized() * Tuning.CONTACT_REACT_IMPULSE_MAX
	var hit := {
			"impulse": impulse,
			"bone": &"Chest",
			"contact_offset": toward * Tuning.CONTACT_REACT_CHEST_RADIUS if toward != Vector3.ZERO
				else (-flat.normalized() * Tuning.CONTACT_REACT_SIDE_OFFSET
					if flat.length_squared() > 0.0001 else Vector3.ZERO),
			"tone": (1.0 - Tuning.CONTACT_REACT_TONE_DROP * b) * stamina_tone(),
			"arms": arms and not is_carrying(),
			"mass_kg": body_mass,
			"stagger": stagger,
		}
	# The lurch is only for knocks that grab the legs (a broken tackle's drag);
	# anything that shoves the whole body — a bump, a hold, two players
	# meeting — starts the trunk with the body as it is when physics takes
	# over. Given the bump's old pace, the trunk whipped round the hips at
	# ~40 rad/s while the capsule was knocked sideways.
	if before.is_finite():
		hit.velocity = Vector3(velocity.x, 0.0, velocity.z) + lurch * Tuning.CONTACT_REACT_LURCH_SHARE
	if not _ragdoll.react(hit):
		return false
	if _animation != null:
		_animation.clear_contact_reaction()
	return true


## PlayerAnimation calls this every render frame, before the skeleton
## updates: a knock's simulated trunk is drawn where its bodies really are
## (PhysicsRagdoll.sync_partial_nodes).
func sync_reaction_pose() -> void:
	if _ragdoll != null and _ragdoll.phase() == PlayerRagdoll.Phase.REACTING:
		_ragdoll.ragdoll().sync_partial_nodes()


## The get-up's blend out of the ragdoll pose, written over the bones after
## PlayerAnimation's own passes (PlayerRagdoll.apply_handback).
func apply_ragdoll_handback() -> void:
	if _ragdoll != null and _ragdoll.phase() == PlayerRagdoll.Phase.GETTING_UP:
		_ragdoll.apply_handback()


## How far a knock has moved `bone` off its animated pose (world), identity
## when no knock is on physics (PhysicsRagdoll.pose_offset).
func reaction_offset(bone: StringName) -> Transform3D:
	if _ragdoll == null or _ragdoll.phase() != PlayerRagdoll.Phase.REACTING:
		return Transform3D.IDENTITY
	return _ragdoll.ragdoll().pose_offset(bone)


## How fresh this player's body is, 0-1 (Tuning's "Stamina"): drains at
## pace, comes back at a jog or slower, and each knock takes a little.
var stamina := 1.0
## The most `stamina` can come back to: it shrinks with every sprint.
var stamina_cap := 1.0
## Ran the tank dry: no sprinting until some of it is back.
var winded := false
## Attribute levels, 0..9, set from a roster entry where a mode has one.
var endurance := CoachTuning.DEFAULT_LEVEL
var marking := CoachTuning.DEFAULT_LEVEL


func _update_stamina(delta: float) -> void:
	# Effort, not ground speed: a quick player's jog is still a jog.
	var pace := Vector2(velocity.x, velocity.z).length() / maxf(speed_scale, 0.1)
	if pace > Tuning.JOG_SPEED + 0.1:
		var spent := Tuning.STAMINA_SPRINT_DRAIN * delta \
			* clampf((pace - Tuning.JOG_SPEED) / (Tuning.SPRINT_SPEED - Tuning.JOG_SPEED), 0.0, 1.5) \
			/ (1.0 + Tuning.STAMINA_ENDURANCE_STEP * (endurance - CoachTuning.DEFAULT_LEVEL))
		stamina -= spent
		var match_length := MatchState.quarter_length * Tuning.QUARTERS_PER_MATCH
		stamina_cap = maxf(Tuning.STAMINA_CAP_FLOOR, stamina_cap - spent
			* Tuning.STAMINA_FATIGUE_SHARE * Tuning.STAMINA_MATCH_REFERENCE / match_length)
	else:
		var rate := lerpf(1.0, Tuning.STAMINA_JOG_RECOVERY, minf(pace / Tuning.JOG_SPEED, 1.0))
		# maxf: a tool may set the tank above the cap, and resting mustn't
		# take that off again.
		stamina = minf(stamina + Tuning.STAMINA_RECOVERY * delta * rate,
			maxf(stamina, stamina_cap))
	stamina = clampf(stamina, 0.0, 1.0)
	if stamina <= 0.0:
		winded = true
	elif stamina >= Tuning.STAMINA_WINDED_CLEAR:
		winded = false


## The gait this body can still give: out of puff, a jog at most.
func stamina_limited_gait(gait: float) -> float:
	return minf(gait, Tuning.GAIT_JOG) if winded else gait


## A quarter or half-time break: full to the cap, and a little of the cap back.
func rest_at_break() -> void:
	stamina_cap = minf(1.0, stamina_cap + Tuning.STAMINA_BREAK_RECOVERY)
	stamina = stamina_cap
	winded = false


func reset_stamina() -> void:
	stamina_cap = 1.0
	stamina = 1.0
	winded = false


## Muscle tone left to a knock by stamina (see Tuning's "Stamina").
func stamina_tone() -> float:
	return lerpf(Tuning.STAMINA_TONE_FLOOR, 1.0, stamina)


## A whole-body ragdoll's muscle strength left by stamina.
func stamina_strength() -> float:
	return lerpf(Tuning.STAMINA_STRENGTH_FLOOR, 1.0, stamina)


## Nothing about CharacterBody3D's collision stops it walking off the
## ground slab's edge into the void — the slab is finite (Field.SURROUND_
## MARGIN past the oval boundary) but there is no wall there. Keep every
## player (human or AI) inside that slab, a small buffer short of its
## true edge. AI never deliberately paths past the boundary, but a chase
## or a plant-and-pivot can carry it there anyway, so this is enforced for
## both brains in one place rather than trusted to AI target selection.
const FIELD_CONTAINMENT_BUFFER := 1.5   # m short of the slab's true edge

func _contain_to_field() -> void:
	var limit_x := Tuning.FIELD_HALF_LENGTH + Field.SURROUND_MARGIN - FIELD_CONTAINMENT_BUFFER
	var limit_z := Tuning.FIELD_HALF_WIDTH + Field.SURROUND_MARGIN - FIELD_CONTAINMENT_BUFFER
	var pos := global_position
	var nx := pos.x / limit_x
	var nz := pos.z / limit_z
	var radial := sqrt(nx * nx + nz * nz)
	if radial > 1.0:
		global_position.x = pos.x / radial
		global_position.z = pos.z / radial


# ── Possession ───────────────────────────────────────────────────────

func is_carrying() -> bool:
	return is_instance_valid(_carried_ball) and _carried_ball.is_held


func carried_ball() -> Ball:
	return _carried_ball


## The action under way and how far into it, on the gameplay clock that
## fires its contact (Tuning.action_contact_time). PlayerAnimation times the
## kick's ball drop on this rather than the clip's own clock, which only
## advances on render frames: the ball has to reach BootPoint on the very
## physics tick it's launched from there.
func current_action() -> Tuning.Action:
	return _action


func action_elapsed() -> float:
	return _action_elapsed


## True while a stand-the-mark protection window (Tuning.MARK_HOLD_DURATION)
## from a legal mark is still running — _try_tackle() skips a protected
## carrier entirely. Also the hook a future protected kick-in state reuses
## for goal-square immunity (see docs' Priority 5).
func is_protected() -> bool:
	return _protected_timer > 0.0


## Grants tackle immunity for `duration` seconds — the exact same
## _protected_timer a legal mark already uses (design brief priority 5:
## "do not build a new protection system... reuse _protected_timer/
## is_protected() directly"), for a protected kick-in's goal-square
## immunity. Already clears itself early the moment this player disposes
## (_dispose()'s existing "playing on forfeits protection" line) — a
## kick-in that plays on loses its immunity exactly like a mark that does,
## with no extra code needed here for that.
func grant_protection(duration: float) -> void:
	_protected_timer = maxf(_protected_timer, duration)
	_apply_retreat_freeze(duration)


## True while obliged to stand the mark — see _frozen_timer.
func is_standing_the_mark() -> bool:
	return _frozen_timer > 0.0


## Called on the opponent by whoever just took a legal mark
## (_apply_stand_the_mark) or granted a free-kick retreat
## (_apply_retreat_freeze) — freezes movement for `duration` seconds. When
## `hold_at` is a real point (the mark itself), the player is also slid
## onto it and held there; the default Vector3.INF means "hold your current
## ground", which is what the 10m retreat crowd gets.
func stand_the_mark(duration: float, hold_at := Vector3.INF, facing := Vector3.ZERO,
		face_target: Node3D = null) -> void:
	_frozen_timer = maxf(_frozen_timer, duration)
	if hold_at.is_finite():
		_frozen_anchor = hold_at
		_frozen_facing = facing
		_frozen_face_target = face_target


## Releases early — called on every entry in _frozen_opponents the instant
## the mark-taker/free-kick-taker disposes, so a frozen player isn't held
## past the moment the rule actually requires (real Aussie Rules: free to move once
## the kick is taken or the mark-taker plays on, not just once the full
## window lapses).
func release_stand_the_mark() -> void:
	_frozen_timer = 0.0
	_frozen_anchor = Vector3.INF
	_frozen_facing = Vector3.ZERO
	_frozen_face_target = null


## Public entry point onto the same shared attach/possession/signal path
## every other way of gaining the ball already goes through
## (_complete_gather) — for placements that hand a player the ball outright
## rather than having them reach for it, like a protected kick-in.
func give_possession(ball: Ball) -> void:
	_complete_gather(ball)


## Let go without disposing — for resets and, later, for a tackle
## stripping the ball.
func drop_ball() -> void:
	if is_instance_valid(_carried_ball):
		_carried_ball.detach()
	_carried_ball = null
	_legal_mark_set_shot = false
	_carry_distance = 0.0
	_run_too_far_latched = false
	_kick_charge = 0.0
	_charging = false
	_cancel_goal_set_shot()
	# Otherwise a hip-fire windup broken by a tackle before it reaches
	# _dispose() would leave this stuck true — the next kick to actually
	# fire, possibly a properly-aimed one with a fresh ball, would wrongly
	# inherit hip-fire's extra scatter.
	_hip_fire_kick = false
	# No ball, no mark to walk back off — covers disposing early, being
	# stripped, and every stoppage reset, all of which come through here.
	# Same for a set shot's run-up and the kick it was walking into.
	_end_mark_retreat()
	_set_shot_run_up_remaining = 0.0
	_set_shot_kick = false
	_gather_cooldown = Tuning.GATHER_COOLDOWN
	_protected_timer = 0.0
	_release_frozen_opponents()
	if MatchState.possession == team:
		MatchState.possession = Tuning.Team.NONE


## Metres run since the last bounce. Aussie Rules requires a bounce every 15m
## (Tuning.BOUNCE_INTERVAL, unchanged from Prototype 1's already-correct
## BOUNCE_INTERVAL). Tracked now because it shapes how running with the
## ball feels; the free kick for running too far is a match rule and
## waits for the milestone that owns match rules.
func carry_distance() -> float:
	return _carry_distance


func bounce_overdue() -> bool:
	return is_carrying() and _carry_distance >= Tuning.BOUNCE_INTERVAL


func speed() -> float:
	return _speed


## Diagnostic — see DebugHud. True while reading the play backward (see the
## Backpedal section of Tuning / _update_locomotion).
func is_backpedaling() -> bool:
	return _backpedaling


## The one place a backpedal ends, so its timer can never be left running
## into the next one. `locked_out` is true only for the
## BACKPEDAL_MAX_DURATION timeout, where the stick is still behind the
## body and re-entry has to be held off until facing catches up — every
## other exit (facing came around, stick released) is already clear.
func _end_backpedal(locked_out: bool) -> void:
	_backpedaling = false
	_backpedal_seconds = 0.0
	_backpedal_locked_out = locked_out


func kick_charge() -> float:
	return _kick_charge


func animation_state() -> StringName:
	return _animation.current_state()


func _track_carry_distance(previous_position: Vector3) -> void:
	if not is_carrying():
		_carry_distance = 0.0
		_run_too_far_latched = false
		return
	var moved := global_position - previous_position
	moved.y = 0.0
	_carry_distance += moved.length()
	# 15 m run rule (RULES_REFERENCE.md §1). Only while genuinely running
	# with it — a disposal already underway (_action) means the run's over,
	# and a stunned player isn't running anywhere. Latched so FullGame gets
	# one call, not one per frame past the line.
	if not _run_too_far_latched and _carry_distance >= Tuning.BOUNCE_INTERVAL \
			and _action == Tuning.Action.NONE and _stun_timer <= 0.0:
		_run_too_far_latched = true
		run_too_far_called.emit(self)


## Passive walk-over gather (design brief: bringing the ball to hand must be
## affected by the player's speed at the moment of contact rather than being
## independent of movement). The Area3D shape is sized generously (see
## _ready()); the real cutoff is this explicit distance test against the
## current speed-scaled reach, so a player running through a bounce
## genuinely gets more reach than one standing still over it — not by much,
## GATHER_LUNGE_MAX keeps it well short of the deliberate GROUND_PICKUP
## reach, but real.
func _try_gather() -> void:
	# A bounce is taken back on the run, before its clip has finished: the
	# clip's own last beat is the hands taking it again (Tuning's
	# "Bouncing at pace").
	var bouncing := _action == Tuning.Action.BOUNCE and _action_fired
	if is_carrying() or _gather_cooldown > 0.0 or (_action != Tuning.Action.NONE and not bouncing) \
			or _stun_timer > 0.0:
		return
	if ruck_contest_locked():
		return
	var reach := Tuning.GATHER_RADIUS \
		+ minf(_speed * Tuning.GATHER_LUNGE_PER_SPEED, Tuning.GATHER_LUNGE_MAX)
	for body in _gather_zone.get_overlapping_bodies():
		if not (body is Ball):
			continue
		var ball := body as Ball
		if ball.is_held or ball.awaiting_own_bounce(self):
			continue
		if ball.linear_velocity.length() > Tuning.GATHER_MAX_BALL_SPEED:
			continue
		if _carry_point.global_position.distance_to(ball.global_position) > reach:
			continue
		# A live kick that reaches you is a take, not a pickup (Tuning's
		# MARK_PASSIVE_TAKE_IS_MARK): same contest and same Safe catch as holding
		# A, so a 15 m kick is paid as the mark it is.
		if Tuning.MARK_PASSIVE_TAKE_IS_MARK and ball.is_airborne() and ball.is_kick_flight() \
				and not _mark_attempt_blocked(ball) and _wins_mark_contest(ball, Tuning.Action.MARK_SAFE):
			_complete_mark(ball, Tuning.Action.MARK_SAFE)
			return
		_note_gather(ball)
		_complete_gather(ball)
		return


## A ball taken off the turf, for PlayerAnimation's "Gather scoop" (Build 9):
## the hands reach it where it lies and it comes up with them. Called just
## before the take, which is still the same tick.
func _note_gather(ball: Ball) -> void:
	if _animation != null:
		_animation.note_gather(ball)


## Shared attach/possession/signal path for every way of gaining the ball —
## the passive walk-over gather just above, an explicit ground pickup and
## every mark tier (see the Marking section below) — so none of them can
## drift out of sync about what "gained possession" actually does.
func _complete_gather(ball: Ball) -> void:
	# A new possession is an ordinary gather until _finish_mark_catch()
	# explicitly proves it was a legal mark.
	_legal_mark_set_shot = false
	# Whoever has the ball is no longer wrestling for it — covers both a
	# free kick/kick-in placement (give_possession) and the tackler simply
	# picking up what they just stripped while the grab is still playing.
	# Same for a ragdoll: a free kick awarded to a tackler still on the
	# ground puts them on their feet with the ball.
	_end_tackle_hold()
	_cancel_ragdoll()
	ball.attach_to(_ball_hold, self)
	_carried_ball = ball
	_carry_distance = 0.0
	_run_too_far_latched = false
	MatchState.possession = team
	if _brain is HumanBrain:
		InputManager.rumble(Tuning.RUMBLE_GATHER)
	ball_gathered.emit(ball)


# ── Contests ─────────────────────────────────────────────────────────
# Tackling splits into two commitments sharing one physical resolver
# (_resolve_tackle_contact): Slide (held tackle button, this section) and
# Lunge (a tap, see _try_lunge_tackle further down). Design doc §5: decided
# by real closing speed / approach angle / carrier speed at contact, never a
# dice roll (RULES_REFERENCE.md §3 notes Prototype 1's old flat
# TACKLE_BREAK_CHANCE=0.45 coin-flip was deliberately dropped for exactly
# this reason). Two steps, both off the contact's own numbers: the gate
# decides whether it lands (a miss is a whiff), then TackleBalance's model
# decides whether a landed tackle holds or the carrier breaks it (Tuning's
# "Whether a tackle holds") — evaluated against a threshold, never rolled.
# A held tackle, of either kind, spills the ball loose for a fresh contest
# (holding-the-ball vs ball-up is _get_tackled's call, RULES_REFERENCE.md §4).

## Shared physical gate for both tackle commitments. closing_speed is the
## tackler-minus-target relative velocity dotted along the tackler→target
## line — positive means the gap is shrinking; a stationary tackler standing
## square in a sprinting carrier's path reads a HIGH closing_speed here
## because the carrier's own momentum is doing the work, which is exactly
## why a well-placed stand should almost always win. approach_angle is the
## angle between "target→tackler" and the target's own heading — 0° means
## the tackler is sitting in the carrier's path, 180° means chasing from
## directly behind — and falls back to the most favourable 0° when the
## target is below PIVOT_SPEED_THRESHOLD, since a near-stationary carrier
## has no meaningful heading to be "ahead of." carrier_speed stands in for
## carrier momentum: CharacterProfile has no weight stat, every
## PlayerController shares one physics mass, so speed alone is the proxy.
## Slide and Lunge feed the same three numbers into different thresholds
## (see Tuning's TACKLE_SLIDE_*/TACKLE_LUNGE_TAP_* constants) rather than
## being two separate contest mechanics.
## The three numbers themselves come from TackleBalance.contact_metrics, the
## same ones the ragdoll's balance loss is worked out from. `tackler_velocity`
## is what the tackler hits with — _tackle_velocity, not their raw velocity.
func _resolve_tackle_contact(tackler: PlayerController, target: PlayerController, is_slide: bool,
		tackler_velocity: Vector3) -> bool:
	# A carrier whose juke has cleared the tackler's line isn't there (Tuning's
	# "Juke and spin"): a whiff, before the numbers are even looked at.
	if target.evade_slips(tackler):
		return false
	var to_target := target.global_position - tackler.global_position
	to_target.y = 0.0
	if to_target.length_squared() < 0.0001:
		return true
	var m := TackleBalance.contact_metrics(tackler.global_position, tackler_velocity,
		target.global_position, target.velocity)
	var closing_speed: float = m.closing_speed
	var carrier_speed: float = m.carrier_speed
	var approach_angle: float = m.approach_angle

	if is_slide:
		var required := Tuning.TACKLE_SLIDE_MIN_CLOSING_SPEED \
			+ Tuning.TACKLE_SLIDE_CLOSING_SPEED_SCALE * carrier_speed
		return closing_speed >= required and approach_angle <= Tuning.TACKLE_SLIDE_MAX_ANGLE_DEG
	var required := Tuning.TACKLE_LUNGE_TAP_MIN_CLOSING_SPEED \
		+ Tuning.TACKLE_LUNGE_TAP_CLOSING_SPEED_SCALE * carrier_speed
	return closing_speed >= required and approach_angle <= Tuning.TACKLE_LUNGE_TAP_MAX_ANGLE_DEG


## The velocity a tackle hits with: this body's own, topped up so it's
## driving at `target` at no less than `drive` m/s (the Lunge's lunge, the
## Slide's dive or step-in — Tuning's TACKLE_LUNGE_SPEED /
## TACKLE_SLIDE_*_SPEED). Contacts resolve after move_and_slide, which has
## already taken out whatever part of `velocity` ran into the target's
## capsule, so a tackler standing on a carrier otherwise reads as not
## moving at them at all. Topping up the tackler's own speed, not the
## closing speed, keeps a chase a chase: driving at 7 m/s after a carrier
## running away at 8 still closes on nothing.
func _tackle_velocity(target: PlayerController, drive: float) -> Vector3:
	var dir := target.global_position - global_position
	dir.y = 0.0
	if dir.length_squared() < 0.0001:
		return velocity
	dir = dir.normalized()
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	return flat + dir * (maxf(0.0, drive - flat.dot(dir)) + Tuning.TACKLE_WRAP_ASSIST_SPEED * _wrap_assist(target))


## The grip of arms already round a carrier (Tuning's TACKLE_WRAP_ASSIST), 0-1.
## Playtest 2026-12-23: a tackle pressed right behind a jogger "doesn't work" - it
## fired and then broke every time (tackle_adjacent_check, assist off: walking,
## jogging and running carriers at 0.9-1.0 m all broke). The hold model reads the
## closing speed and the squareness of the hit, and a hit from behind has none:
## a Lunge needs about 8.4 m/s of closing speed to hold, which a body one stride
## behind a runner can never have. Real tackles from behind hang on by the arms,
## not the legs. So a human tackler within TACKLE_WRAP_ASSIST_RANGE gets this, fading
## out with distance and again as the carrier's own pace reaches a sprint (no one
## drags back a sprinter). It scales the carrier's share of the hold test (_wrap_p_break)
## and adds a little closing speed (_tackle_velocity). Deterministic and the
## human's only: the AI's tackles are measured on the plain numbers.
func _wrap_assist(target: PlayerController) -> float:
	if not Tuning.TACKLE_WRAP_ASSIST or not (_brain is HumanBrain):
		return 0.0
	var reach := 1.0 - clampf((_flat_distance_to(target) - Tuning.TACKLE_WRAP_ASSIST_RANGE)
		/ Tuning.TACKLE_WRAP_ASSIST_FADE, 0.0, 1.0)
	var pace := Vector2(target.velocity.x, target.velocity.z).length()
	var slow := 1.0 - clampf((pace - Tuning.TACKLE_WRAP_ASSIST_PACE_FULL)
		/ (Tuning.TACKLE_WRAP_ASSIST_PACE_NONE - Tuning.TACKLE_WRAP_ASSIST_PACE_FULL), 0.0, 1.0)
	return reach * slow


## The carrier's share of the hold test with the wrap assist taken off it.
func _wrap_p_break(impact: Dictionary, target: PlayerController) -> float:
	return float(impact.p_break) * (1.0 - _wrap_assist(target))


## FIFA-style ball-steal assist (polish-pass brief: "it's a bit hard to get
## the ball off the AI"). See Tuning's own "Slide's dive-in" comment for the
## actual diagnosis (AI_PRESSURE_RADIUS forces a disposal outside
## TACKLE_RADIUS, so a defender closing at normal run speed rarely gets
## there in time) and why this is a speed burst rather than a radius/chance
## change. Triggers on the tackle button's rising edge, not the held state
## _try_tackle() reads directly — holding tackle at standing range still
## works exactly as it always has; this only adds a commit option the one
## time it's actually needed, just out of that reach. Purely a movement-
## closing mechanic — once it lands, _try_tackle() below still has to pass
## _resolve_tackle_contact like any other Slide attempt; a miss here just
## means the dive didn't land, TACKLE_SLIDE_MISS_STUN_DURATION is what
## actually makes a bad Slide costly.
func _update_slide_dive(delta: float) -> void:
	var pressed := _brain.wants_tackle()
	var just_pressed := pressed and not _slide_was_pressed
	_slide_was_pressed = pressed
	_slide_just_pressed = just_pressed

	# A human's press is kept until it can act (Tuning's TACKLE_PRESS_*): it
	# waits out a block, then stays live a moment for a carrier to come into
	# reach, and both the dive below and the standing tackle (_try_tackle)
	# fire off it. Before, the press was spent the frame after it whatever
	# the range, and a standing tackle needed B still held. The AI's
	# wants_tackle() is a fresh decision every frame: nothing to keep.
	var pad: HumanBrain = (_brain as HumanBrain) if Tuning.TACKLE_PRESS_KEEP else null
	if pad != null:
		if is_carrying():
			pad.spend_tackle_press(&"tackle")
		pad.age_tackle_press(&"tackle", _tackle_press_blocked(), delta)
		# The InputManager buffer is read every frame now, so a tap shorter
		# than a physics frame still counts. B with the ball is a kick or a
		# bounce: never kept for a tackle after the ball's gone.
		if (InputManager.consume_buffered_press(&"tackle") or just_pressed) and not is_carrying():
			pad.latch_tackle_press(&"tackle")

	if _slide_dive_timer > 0.0:
		_slide_dive_timer = _tick_down(_slide_dive_timer, delta)
		return
	if _slide_dive_cooldown > 0.0 or is_carrying() or _stun_timer > 0.0 or _action != Tuning.Action.NONE:
		return
	if pad != null:
		if not pad.tackle_press_live(&"tackle"):
			return
	elif not just_pressed \
			and not (_brain is HumanBrain and InputManager.consume_buffered_press(&"tackle")):
		return   # the old way (TACKLE_PRESS_KEEP off), and the AI's

	var carrier := _nearest_opposing_carrier()
	if carrier == null or carrier.is_protected():
		# Nobody to tackle: B is a bump on whoever's contesting the ball
		# with you. One that fires isn't also a late-hit foul (_try_tackle).
		# A hip-and-shoulder's dash keeps the press: if the man it's going at
		# picks the ball up meanwhile, it's a tackle (_try_tackle), not a
		# bump that quietly ends (_step_contest_bump).
		if _try_contest_bump():
			_slide_just_pressed = false
			if pad != null and _contest_bump_target == null:
				pad.spend_tackle_press(&"tackle")
		return
	if _b_is_bump():
		_try_shoulder_bump(carrier, pad)
		return
	var to_carrier := carrier.global_position - global_position
	to_carrier.y = 0.0
	var dist := to_carrier.length()
	if dist <= Tuning.TACKLE_RADIUS or dist > Tuning.TACKLE_SLIDE_DIVE_RANGE:
		return   # already close enough for a standing tackle, or too far to commit to (yet)
	var direction := to_carrier / dist
	if (-global_transform.basis.z).dot(direction) < Tuning.TACKLE_SLIDE_DIVE_MIN_DOT:
		return   # not roughly facing them — no diving sideways or backward

	_slide_dive_direction = direction
	_slide_dive_timer = Tuning.TACKLE_SLIDE_DIVE_DURATION
	_slide_dive_cooldown = Tuning.TACKLE_SLIDE_DIVE_COOLDOWN
	if pad != null:
		pad.spend_tackle_press(&"tackle")


## Whether a human's waiting tackle press (Tuning's TACKLE_PRESS_*) is held
## up rather than running down its buffer: anything that stops a tackle
## starting this frame and ends by itself.
func _tackle_press_blocked() -> bool:
	return _stun_timer > 0.0 or _action != Tuning.Action.NONE or _mark_readying \
		or _lunge_dash_timer > 0.0 or _slide_dive_timer > 0.0 or _bump_dash_timer > 0.0 \
		or is_ragdolled()


## Slide connect: the target is held up, not knocked down — playtest
## feedback wanted the two tackle types to read differently (see Tuning.
## Action.TACKLE_HELD's own comment). TACKLE_GRAB (tackler) and TACKLE_HELD
## (target) are a synced pair, the same "two bodies meeting" relationship
## TACKLE_TAKEDOWN/TACKLED are for Lunge just below. The tackler always
## keeps their feet. A human's Slide hard enough to pass
## Tuning.TACKLE_SLIDE_KNOCKDOWN_B knocks the carrier over instead of holding
## them up — the held Lunge's ragdoll path — while the tackler slings them
## down (TACKLE_SLING); an AI's never does, since AI tackles stay on their
## clips. A Slide that lands but breaks (_break_tackle) leaves the carrier
## running.
func _try_tackle() -> void:
	if is_carrying() or _stun_timer > 0.0 or _action != Tuning.Action.NONE or _mark_readying \
			or _lunge_dash_timer > 0.0 or _b_is_bump():
		return
	# A dive in progress is a commitment — it still has to land the same
	# proximity test below, but it doesn't need the button held throughout,
	# same as an aggressive mark's jump or a bump's flick don't need theirs
	# held either once launched.
	var pad: HumanBrain = (_brain as HumanBrain) if Tuning.TACKLE_PRESS_KEEP else null
	var press_live := pad != null and pad.tackle_press_live(&"tackle")
	if not _brain.wants_tackle() and _slide_dive_timer <= 0.0 and not press_live:
		return
	var target := _nearest_player(Tuning.TACKLE_RADIUS, func(other: PlayerController) -> bool:
		return other.team != team and other.is_carrying() and not other.is_protected())
	if target == null:
		# A press that just launched a dive at a carrier is going for them.
		if _slide_just_pressed and _slide_dive_timer <= 0.0:
			var fouled := _foul_target(Tuning.TACKLE_RADIUS)
			if fouled != null:
				_commit_foul(fouled, &"slide")
		return
	if pad != null:
		pad.spend_tackle_press(&"tackle")
	# Landed (the gate), then held or broken on the model (Tuning's "Whether
	# a tackle holds"). A broken Slide costs the tackler what a whiff does.
	# Mid-dive it hits at the dive's speed; otherwise it steps in.
	var hit_velocity := _tackle_velocity(target, Tuning.TACKLE_SLIDE_DIVE_SPEED
		if _slide_dive_timer > 0.0 else Tuning.TACKLE_SLIDE_STEP_SPEED)
	var impact := {}
	if _resolve_tackle_contact(self, target, true, hit_velocity):
		impact = TackleBalance.resolve(global_position, hit_velocity, body_mass,
			target.global_position, target.velocity, target.body_mass, 0.0,
			-target.global_transform.basis.z)
		impact = target.fend_impact(self, impact)
		if _contest_applies(target):
			_start_contest(target, impact, hit_velocity, true)
			return
		# A fended Slide (6Y) can't get its arms round: judged as a strip,
		# on the Lunge's threshold (Tuning's "Fend-off").
		# A spun one (the roll-off) the same: a body turning through it gives
		# the arms nothing to close on.
		var slide_break_p := Tuning.TACKLE_LUNGE_BREAK_P \
			if impact.get("fended", false) or impact.get("spun", false) \
			else Tuning.TACKLE_SLIDE_BREAK_P
		last_tackle = impact.merged({"slide": true, "held": _wrap_p_break(impact, target) < slide_break_p})
	else:
		last_tackle = {"slide": true, "held": false, "missed": true,
			"slipped": target.evade_slips(self)}
	if last_tackle.held:
		_slide_connect(target, impact, true)
	else:
		if not impact.is_empty():
			target._break_tackle(self, impact)
			_fended_off(impact)
		# A whiffed Slide used to be the single costliest miss in the kit;
		# the hit-stick bump rework gave that title to a whiffed bump instead
		# — see TACKLE_SLIDE_MISS_STUN_DURATION's own updated comment. maxf,
		# not overwrite, matches receive_bump's pattern of never shortening a
		# stun already in progress.
		_stun_timer = maxf(_stun_timer, Tuning.TACKLE_SLIDE_MISS_STUN_DURATION)


## A Slide that holds, both sides of it. A human's that wins the collision
## (Tuning's "Who wins the collision": TACKLE_SLIDE_DRIVE_MIN) hard enough to
## pass Tuning.TACKLE_SLIDE_KNOCKDOWN_B knocks the target over rather than
## holding them up: the tackler slings them down on their feet
## (Action.TACKLE_SLING, facing the hit) and the target goes down the held
## Lunge's ragdoll path, thrown the way the swing goes (_sling_impact).
## One that doesn't win it — head-on into a carrier with as much momentum,
## or more — holds them up with both on their feet, the carrier absorbing
## the hit on the ragdoll ("stand", _hold_up). Otherwise the hold-up clips.
## `ruling` false is a tackle off the ball (_commit_foul): the same hit,
## minus the ball and the holding-the-ball call (see _get_tackled).
func _slide_connect(target: PlayerController, impact: Dictionary, ruling: bool) -> void:
	var won := float(impact.get("drive", INF)) >= Tuning.TACKLE_SLIDE_DRIVE_MIN
	# Whether this Slide goes on the ragdoll: the tackle model's b and drive
	# decide sling (to ground) or stand (a fight on their feet), and the
	# bodies' motor control shows it. Any tackle with a human in it, and
	# since 2026-11-11 AI on AI too (Tuning.TACKLE_RAGDOLL_AI_V_AI).
	var human := _brain is HumanBrain or target.brain() is HumanBrain 		or Tuning.TACKLE_RAGDOLL_AI_V_AI
	if human and won and float(impact.b) >= Tuning.TACKLE_SLIDE_KNOCKDOWN_B:
		last_tackle.knocked_down = true
		last_tackle.outcome = &"sling"
		_slide_dive_timer = 0.0
		target._get_tackled(self, false, _sling_impact(impact, target), ruling)
		_fall_toward(impact.direction)
		_begin(Tuning.Action.TACKLE_SLING)
		if Tuning.TACKLE_SLING_PLANT:
			_begin_sling_plant(impact)
	else:
		last_tackle.outcome = &"hold" if won else &"stand"
		# With the ragdoll off for this pair, the stand is the hold-up clip.
		_hold_up(target, impact if not won and human else {}, ruling, impact)
	if ruling:
		tackle_committed.emit(true)


## A tackle that holds the carrier up on their feet: the tackler hangs on
## (TACKLE_GRAB) and the carrier is held, the ball at their feet and the
## holding-the-ball call or a ball-up to follow (_get_tackled). With a
## `stand_impact` the carrier absorbs the hit on the active ragdoll instead
## of the TACKLE_HELD clip (_stand_ragdoll). `impact` (TackleBalance.resolve's,
## stand_impact when that's given) is the hit both bodies feel over their
## clips, AI or human (take_knock, Tuning's "Physical contact reactions"):
## two players meeting and staying on their feet, nudged by it.
func _hold_up(target: PlayerController, stand_impact: Dictionary, ruling: bool,
		impact := {}) -> void:
	if impact.is_empty():
		impact = stand_impact
	target._get_tackled(self, true, stand_impact, ruling)
	if not impact.is_empty():
		var line: Vector3 = impact.direction
		var closing := maxf(float(impact.closing_speed), 0.0)
		var b := float(impact.b)
		if not target.is_ragdolled():
			target.take_knock(line * closing * 0.5, b, true, Vector3.INF, -line, self, false)
		take_knock(-line * closing * 0.5, b * 0.5, true, Vector3.INF, line, target, false)
	# Never blocked here: every caller already requires _action == NONE.
	_begin(Tuning.Action.TACKLE_GRAB)
	# Both sides of the same wrestle, started on the same frame.
	_begin_tackle_hold(target, true)
	target._begin_tackle_hold(self, false, impact)


## The slinging tackler's side of the hit (Tuning's TACKLE_SLING_PLANT): he
## keeps his run less what the collision took out of it, for
## _step_sling_plant to plant out, and his trunk takes the carrier's weight
## on the upper-body ragdoll. Arms on the clip's grab (no hands target: the
## carrier is already a falling ragdoll). Changes nothing on the carrier.
func _begin_sling_plant(impact: Dictionary) -> void:
	var carried: Vector3 = impact.get("tackler_velocity", velocity)
	_sling_velocity = Vector3(carried.x, 0.0, carried.z)
	velocity.x = _sling_velocity.x
	velocity.z = _sling_velocity.z
	var line: Vector3 = impact.direction
	take_knock(-line * maxf(float(impact.closing_speed), 0.0) * Tuning.TACKLE_SLING_RECOIL_SHARE,
		float(impact.b) * Tuning.TACKLE_SLING_TONE_SHARE, false, Vector3.INF, line, null, false)


## One tick of the slinging tackler's plant (_update_locomotion, for the
## TACKLE_SLING clip): his carried run braked out at PLANT_BRAKE, plus a step
## toward wherever the hit has pushed his trunk past his feet (adaptive
## stepping, Tuning's TACKLE_SLING_STEP_*). The clip's legs step on the
## locomotion blend at that velocity (PlayerAnimation's "Wrestle" layer).
## Facing stays on the hit line (_fall_toward); the stick waits for the clip.
func _step_sling_plant(delta: float) -> void:
	_speed = 0.0
	_sling_velocity = _sling_velocity.move_toward(Vector3.ZERO, Tuning.TACKLE_SLING_PLANT_BRAKE * delta)
	var lean := _reaction_chest_shift()
	var past := lean.length() - Tuning.TACKLE_SLING_STEP_SLACK
	var step := Vector3.ZERO
	if past > 0.0:
		step = lean.normalized() * minf(past * Tuning.TACKLE_SLING_STEP_GAIN, Tuning.TACKLE_SLING_STEP_MAX)
	velocity.x = _sling_velocity.x + step.x
	velocity.z = _sling_velocity.z + step.z


## How far an upper-body knock has carried the simulated chest off the
## clip's, on the ground plane (world); zero with no knock on physics.
func _reaction_chest_shift() -> Vector3:
	if _ragdoll == null or _ragdoll.phase() != PlayerRagdoll.Phase.REACTING:
		return Vector3.ZERO
	var physics := _ragdoll.ragdoll()
	var chest := physics.body(&"Chest") if physics != null else null
	if chest == null:
		return Vector3.ZERO
	var shift := chest.global_position - physics.animated_transform(&"Chest").origin
	shift.y = 0.0
	return shift


## The push for a sling (Tuning's "Sling"): the hit's push without the
## Lunge's leg drive (TACKLE_RAGDOLL_IMPULSE_SCALE: with it a 10.5 m/s dive
## sent a standing carrier tumbling 4 m), at SLING_PUSH_SCALE, turned off the
## hit line toward the tackler's left (TACKLE_SLING swings that way) and
## tipped down; the carrier's muscles at SLING_STRENGTH_SCALE. The tackler
## plants and stays up, so whatever of the carrier's run was going into them
## stops there. Left at their own, a head-on carrier ran on straight through
## the tackler's (unsimulated, animated) body. The tackler's own dive isn't
## handed on either: counted in (a shared velocity, as a bump's), a side-on
## carrier slid 5.3 m.
func _sling_impact(impact: Dictionary, target: PlayerController) -> Dictionary:
	var out := impact.duplicate()
	var line: Vector3 = impact.direction
	var left := Vector3.UP.cross(line).normalized()
	var throw := (line * Tuning.TACKLE_SLIDE_SLING_FORWARD + left * Tuning.TACKLE_SLIDE_SLING_SIDE).normalized()
	throw = (throw + Vector3.DOWN * Tuning.TACKLE_RAGDOLL_DRAG_DOWN).normalized()
	out.impulse = throw * (impact.impulse as Vector3).length() \
		/ Tuning.TACKLE_RAGDOLL_IMPULSE_SCALE * Tuning.TACKLE_SLIDE_SLING_PUSH_SCALE
	out.strength_scale = Tuning.TACKLE_SLIDE_SLING_STRENGTH_SCALE
	var run := Vector3(target.velocity.x, 0.0, target.velocity.z)
	out.start_velocity = run - line * minf(run.dot(line), 0.0)
	return out


## A Lunge that holds, both sides of it, one of three ways (Tuning's "Who
## wins the collision"):
##  - stand: the carrier won the collision (drive under
##    TACKLE_LUNGE_DRIVE_MIN — heavier, or running harder into the tackle
##    than the tackler drives in): they keep their feet and are held up
##    (_hold_up), the tackler hanging on.
##  - fall: the tackler only just won it (drive under
##    TACKLE_LUNGE_WRAP_DRIVE): the target loses balance and goes down
##    (ragdoll on a 6thbuild rig); the tackler stays up with the takedown
##    beat.
##  - wrap: the tackler drove through: the target down, and the tackler down with them,
##    arms wrapped round their waist (Tuning's "Tackle wrap", TackleWrap),
##    going the way they were running. Playtest 2026-10-27 wanted every
##    held X to hug and fall together; 2026-10-30 wanted it to depend on
##    the hit. The tackler's strength is capped low so their balance can't
##    keep them up. A target that can't ragdoll (procedural rig) still gets
##    the takedown beat on the tackler's feet.
## `ruling` as _slide_connect's.
func _lunge_connect(target: PlayerController, impact: Dictionary, ruling: bool) -> void:
	if float(impact.get("drive", INF)) < Tuning.TACKLE_LUNGE_DRIVE_MIN:
		last_tackle.outcome = &"stand"
		_hold_up(target, impact, ruling)
		if ruling:
			tackle_committed.emit(false)
		return
	if float(impact.get("drive", INF)) < Tuning.TACKLE_LUNGE_WRAP_DRIVE:
		last_tackle.outcome = &"fall"
		target._get_tackled(self, false, impact, ruling)
		_begin(Tuning.Action.TACKLE_TAKEDOWN)
		if ruling:
			tackle_committed.emit(false)
		return
	last_tackle.outcome = &"wrap"
	target._get_tackled(self, false, impact, ruling)
	var tackler_b: float = impact.tackler_b
	if not target.is_ragdolled() or not _begin_ragdoll({
			"strength": minf(1.0 - tackler_b, Tuning.TACKLE_WRAP_TACKLER_MAX_STRENGTH),
			"impulse": impact.tackler_impulse,
			"bone": &"Chest",
			"contact_offset": Vector3.ZERO,
			"body_share": 0.0,
			"partner": target,
			"velocity": impact.tackler_velocity,
			"mass_kg": body_mass,
		}):
		_begin(Tuning.Action.TACKLE_TAKEDOWN)
	else:
		_tackle_wrap = TackleWrap.new(_ragdoll, target.ragdoll_controller())
	if ruling:
		tackle_committed.emit(false)


## Lunge tackle (Q/X tap, not carrying): a quick grab at a carrier within
## Tuning.TACKLE_LUNGE_REACH — at once if they're inside TACKLE_RADIUS,
## otherwise after a short dash at them (_lunge_dash_*), hitting as if
## driving in at TACKLE_LUNGE_SPEED either way (see that constant's comment
## for the playtest report behind it). Playtest feedback: "the lunge tackle can
## take both players to the ground" — the target still goes all the way
## down (Action.TACKLED, unchanged), and now the tackler gets their own
## synced Action.TACKLE_TAKEDOWN beat too, driving down and ending low
## rather than standing untouched. The tackler themselves still isn't
## stunned and stays on their feet physically (no _stun_timer change, no
## collision/capsule change, `_lunge_tap_cooldown` unaffected either way) —
## TACKLE_TAKEDOWN is a cosmetic crouch layered on top of that, not a
## second real knockdown; a whiffed Lunge still only pays the short tap
## cooldown below, same as always, and so does one that lands but breaks.
## On a 6thbuild rig a held Lunge ragdolls the target instead (and the
## tackler too on a big hit) — see _get_tackled. Shares its physical
## binding with wants_handball()/wants_mark_running(); Smother moved to RB,
## so a kicker lining up is a Lunge target too.
func _try_lunge_tackle() -> void:
	# A human's X is kept until it can act, the same as B (Tuning's
	# TACKLE_PRESS_*; _update_slide_dive): read off InputManager every frame,
	# it waits out a block and then a moment for a carrier to come into
	# reach. Aged before the dash below, which is itself a block.
	var pad: HumanBrain = (_brain as HumanBrain) if Tuning.TACKLE_PRESS_KEEP else null
	if pad != null:
		if is_carrying():
			pad.spend_tackle_press(&"lunge_tackle")
		pad.age_tackle_press(&"lunge_tackle", _tackle_press_blocked() or _lunge_tap_cooldown > 0.0,
			get_physics_process_delta_time())
		# X with the ball is a handball, and X at a ball in flight a running
		# mark (_update_marking, earlier this frame): neither is kept for a
		# lunge once that's over.
		if pad.wants_lunge_tackle() and not is_carrying() and _running_mark_window <= 0.0 \
				and _action != Tuning.Action.MARK_RUNNING and _action != Tuning.Action.MARK_RUNNING_MISS:
			pad.latch_tackle_press(&"lunge_tackle")
	if _lunge_dash_timer > 0.0:
		_step_lunge_dash()
		return
	if is_carrying() or _stun_timer > 0.0 or _lunge_tap_cooldown > 0.0 \
			or _action != Tuning.Action.NONE or _mark_readying:
		return
	if pad != null:
		if not pad.tackle_press_live(&"lunge_tackle"):
			return
		# Nobody legal in reach yet: the press waits for the carrier to step
		# in. Someone right there who can't be tackled is a free kick or 50,
		# as before, but only off the press itself (inside the old
		# INPUT_BUFFER_WINDOW), never off one that waited: a press that sat
		# out a running mark's clip must not become a hit on the marker.
		if _lunge_target(Tuning.TACKLE_LUNGE_REACH) == null \
				and (_foul_target(Tuning.TACKLE_RADIUS) == null
				or pad.tackle_press_age(&"lunge_tackle") > Tuning.INPUT_BUFFER_WINDOW):
			return
		pad.spend_tackle_press(&"lunge_tackle")
	else:
		# The old way (TACKLE_PRESS_KEEP off), and the AI's.
		if _brain.lunge_tackle_pending() and _lunge_target(Tuning.TACKLE_LUNGE_REACH) == null \
				and _foul_target(Tuning.TACKLE_RADIUS) == null:
			return
		if not _brain.wants_lunge_tackle():
			return
	var target := _lunge_target(Tuning.TACKLE_LUNGE_REACH)
	if target == null:
		# Nobody legal to tackle, but someone right there who isn't (no ball,
		# or protected): a free kick or 50 against. Point-blank only — no
		# dash at somebody you can't tackle.
		var fouled := _foul_target(Tuning.TACKLE_RADIUS)
		if fouled != null:
			_commit_foul(fouled, &"lunge")
		return
	_lunge_press_gap = _flat_distance_to(target)
	_lunge_press_velocity = Vector3(velocity.x, 0.0, velocity.z)
	if _flat_distance_to(target) <= Tuning.TACKLE_RADIUS:
		_land_lunge(target)
		return
	_lunge_dash_target = target
	_lunge_dash_speed = maxf(Tuning.TACKLE_LUNGE_SPEED, _speed)
	_lunge_dash_timer = Tuning.TACKLE_LUNGE_DASH_DURATION


func _lunge_target(reach: float) -> PlayerController:
	return _nearest_player(reach, func(other: PlayerController) -> bool:
		return _is_lunge_target(other))


## A kicker lining up counts: Smother is on its own button now (RB, with the
## ruck tap) rather than X, so X tackles them instead of diving at the boot
## — playtest: "the X tackle is just smothering".
func _is_lunge_target(other: PlayerController) -> bool:
	return is_instance_valid(other) and other.team != team and other.is_carrying() \
		and not other.is_protected()


## Who a human's tackle within `reach` would foul, or null: the nearest
## opponent this player may not tackle — no ball, or holding it under
## protection (see `infringed`). Never while a kick is in the air: in a
## marking contest X is also the running mark, and a contest for the ball
## isn't a tackle off it. AI brains never get one (null), so an AI only
## ever tackles carriers.
func _foul_target(reach: float) -> PlayerController:
	if not _brain is HumanBrain:
		return null
	var ball := _live_ball()
	if ball != null and (ball.is_kick_flight() or ball.is_airborne()):
		return null
	return _nearest_player(reach, func(other: PlayerController) -> bool:
		return other.team != team and (not other.is_carrying() or other.is_protected()))


## A human's tackle or bump on `fouled` that isn't allowed (see `infringed`).
## The hit itself still happens (playtest: "make sure the ragdoll tackle
## animation still plays") — `kind` &"lunge", &"slide" or &"bump" plays that
## move's connect, the model setting how hard, just never the hold-or-break
## check (a free kick isn't something to break) and never a strip: a
## protected carrier only lets the ball fall at their feet, which the award
## puts straight back in their hands. Then match flow is told.
func _commit_foul(fouled: PlayerController, kind: StringName) -> void:
	var fifty := fouled.is_carrying() and fouled.is_protected()
	last_tackle = {"foul": true, "fifty": fifty}
	_lunge_tap_cooldown = Tuning.TACKLE_LUNGE_TAP_COOLDOWN
	_lunge_dash_timer = 0.0
	if fifty:
		fouled.drop_ball()
	if kind == &"bump":
		_resolve_bump_contact(fouled, true)
	else:
		var slide := kind == &"slide"
		var drive := Tuning.TACKLE_LUNGE_SPEED
		if slide:
			drive = Tuning.TACKLE_SLIDE_DIVE_SPEED if _slide_dive_timer > 0.0 else Tuning.TACKLE_SLIDE_STEP_SPEED
		var impact := TackleBalance.resolve(global_position, _tackle_velocity(fouled, drive), body_mass,
			fouled.global_position, fouled.velocity, fouled.body_mass,
			0.0 if slide else Tuning.TACKLE_RAGDOLL_MIN_BALANCE_LOSS, -fouled.global_transform.basis.z)
		last_tackle.merge(impact)
		if slide:
			_slide_connect(fouled, impact, false)
		else:
			_lunge_connect(fouled, impact, false)
	infringed.emit(fouled, fifty)


func _flat_distance_to(other: Node3D) -> float:
	var d := other.global_position - global_position
	d.y = 0.0
	return d.length()


## One frame of a Lunge's dash, after this frame's move: lands it once the
## carrier is inside TACKLE_RADIUS, whiffs it (the tap cooldown) when the
## clock runs out, and lets it go quietly if they stopped being a target
## (the ball went elsewhere).
func _step_lunge_dash() -> void:
	_lunge_dash_timer = _tick_down(_lunge_dash_timer, get_physics_process_delta_time())
	var target := _lunge_dash_target
	if not _is_lunge_target(target) or _stun_timer > 0.0 or is_carrying():
		_lunge_dash_timer = 0.0
		return
	if _flat_distance_to(target) <= Tuning.TACKLE_RADIUS:
		_lunge_dash_timer = 0.0
		_land_lunge(target)
	elif _lunge_dash_timer <= 0.0:
		last_tackle = {"slide": false, "held": false, "missed": true}
		_lunge_tap_cooldown = Tuning.TACKLE_LUNGE_TAP_COOLDOWN
		_lunge_whiff()
	else:
		_reach_for(target)


## The arms coming out on the dash, so the press reads as reaching to hug them.
func _reach_for(target: PlayerController) -> void:
	if not _contest_applies(target):
		return
	var read := TackleContest.read_contact(_contest_params(target,
		_tackle_velocity(target, Tuning.TACKLE_LUNGE_SPEED), _lunge_press_velocity, _lunge_press_gap, 1.0))
	_animation.set_wrap(target, read.grip, false)


## A Lunge reaching its carrier: the gate, then hold or break, then the fall.
func _land_lunge(target: PlayerController) -> void:
	var hit_velocity := _tackle_velocity(target, Tuning.TACKLE_LUNGE_SPEED)
	# At arm's length the wrap always lands (Tuning's TACKLE_LUNGE_SURE_RANGE);
	# the gate only judges a lunge from further out.
	var point_blank := _flat_distance_to(target) <= Tuning.TACKLE_LUNGE_SURE_RANGE
	# A juke that has cleared the line beats even an arm's-length lunge.
	if target.evade_slips(self):
		last_tackle = {"slide": false, "held": false, "missed": true, "slipped": true}
		_lunge_tap_cooldown = Tuning.TACKLE_LUNGE_TAP_COOLDOWN
		_lunge_whiff()
		return
	if not point_blank and not _resolve_tackle_contact(self, target, false, hit_velocity):
		last_tackle = {"slide": false, "held": false, "missed": true}
		_lunge_tap_cooldown = Tuning.TACKLE_LUNGE_TAP_COOLDOWN
		_lunge_whiff()
		return
	# Worked out once, before either body changes, so both players react
	# to the same hit — and whether it holds at all comes off the same read
	# (Tuning's "Whether a tackle holds").
	var impact := TackleBalance.resolve(global_position, hit_velocity, body_mass,
		target.global_position, target.velocity, target.body_mass,
		Tuning.TACKLE_RAGDOLL_MIN_BALANCE_LOSS, -target.global_transform.basis.z)
	impact = target.fend_impact(self, impact)
	if _contest_applies(target):
		_lunge_tap_cooldown = Tuning.TACKLE_LUNGE_TAP_COOLDOWN
		_start_contest(target, impact, hit_velocity, false)
		return
	last_tackle = impact.merged({"slide": false, "held": _wrap_p_break(impact, target) < Tuning.TACKLE_LUNGE_BREAK_P})
	if not last_tackle.held:
		target._break_tackle(self, impact)
		_fended_off(impact)
		_lunge_tap_cooldown = Tuning.TACKLE_LUNGE_TAP_COOLDOWN
		if _lunge_commits():
			_stun_timer = maxf(_stun_timer, Tuning.TACKLE_LUNGE_BROKEN_STUN)
			_stun_brake = Tuning.COMMITTED_STUN_BRAKE
		return
	_lunge_connect(target, impact, true)


## Whether this player's Lunge carries its commitment (Tuning's LUNGE_COMMIT).
func _lunge_commits() -> bool:
	return Tuning.LUNGE_COMMIT and _animation != null \
		and Tuning.LUNGE_COMMIT_MODELS.has(_animation.model_key())


## A Lunge that met nobody (Tuning's LUNGE_COMMIT): the body carries on past
## where the carrier was, on the bump miss's standing stumble, at
## TACKLE_LUNGE_WHIFF_CARRY of its speed, and there's no control for
## TACKLE_LUNGE_WHIFF_STUN. A rig that can't ragdoll just gets the stun.
func _lunge_whiff() -> void:
	_lunge_dash_timer = 0.0
	if not _lunge_commits() or is_ragdolled():
		return
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	var direction := flat.normalized() if flat.length() > Tuning.PIVOT_SPEED_THRESHOLD \
		else -global_transform.basis.z
	_standing_stumble(direction, direction * maxf(flat.length(), Tuning.TACKLE_LUNGE_SPEED)
		* Tuning.TACKLE_LUNGE_WHIFF_CARRY)
	_stun_timer = maxf(_stun_timer, Tuning.TACKLE_LUNGE_WHIFF_STUN)
	_stun_brake = Tuning.COMMITTED_STUN_BRAKE


## Called on the tackled player, by the tackler. `is_slide` picks which
## reaction plays — a Slide connect holds the target up (Action.TACKLE_
## HELD, standing, no fall); a Lunge connect still takes them all the way
## down (Action.TACKLED via _knockdown(), falling facing away from the
## hit — the same scatter direction the ball spills in, design brief: a
## tackled player goes down "in the direction it is coming from"). The
## ball's own drop differs too, on purpose: a Lunge connecting is a real
## loose-ball spill (TACKLE_SPILL_SPEED scatter impulse, the same physical
## contest a knockdown always has); a Slide connect is a held-up strip —
## playtest feedback: "the animation drops the ball, the ball typically
## would not spill out if the tackle is held" — so it just falls straight
## down from wherever it was carried (drop_ball()'s own detach(), no
## impulse at all), landing at the target's feet rather than scattering
## away from them.
##
## On a 6thbuild rig a Lunge connect goes to the active ragdoll instead of
## the TACKLED clip (Tuning's "Active ragdoll tackles"): `impact` is
## TackleBalance.resolve's read of the hit, and the body falls however that
## push and its own momentum take it. The ball spills exactly as before —
## the ragdoll changes how the player goes down, never what the tackle
## decided.
##
## `ruling` false is a tackle off the ball (PlayerController._commit_foul):
## the body reacts exactly the same — the hit is real — but there's no ball
## to spill and no holding-the-ball/ball-up call; the free kick or 50 is
## FullGame's to award.
##
## `is_slide` really means "held up": since 2026-10-30 a Lunge the carrier
## won the collision holds them up too (_lunge_connect's "stand"), and a
## held-up carrier given an `impact` absorbs the hit on the ragdoll on their
## feet (_stand_ragdoll) instead of playing TACKLE_HELD.
func _get_tackled(by: PlayerController, is_slide: bool, impact := {}, ruling := true,
		prior := -1, stay_up := false) -> void:
	var ball := _carried_ball if ruling else null
	# Captured before drop_ball() resets anything, though drop_ball() itself
	# doesn't touch this timer — is_carrying() going false next frame is what
	# actually zeroes it (see _physics_process) — read now regardless, so
	# there's no dependency on exactly when that reset happens to land.
	# A contest judged prior opportunity as the arms went on (`prior` 0 or 1).
	var holding_the_ball := _possession_held_seconds >= Tuning.PRIOR_OPPORTUNITY_GRACE \
		if prior < 0 else prior == 1
	var scatter := _scatter_from(by, 0.0)
	if ruling:
		drop_ball()
	if stay_up:
		_stun_timer = maxf(_stun_timer, Tuning.TACKLE_HELD_STUN_DURATION)
	elif is_slide:
		_stun_timer = maxf(_stun_timer, Tuning.TACKLE_HELD_STUN_DURATION)
		_action = Tuning.Action.NONE
		if impact.is_empty() or not _stand_ragdoll(by, impact):
			_begin(Tuning.Action.TACKLE_HELD)
	else:
		var ragdolled := not impact.is_empty() and _begin_ragdoll({
			"strength": (1.0 - float(impact.b)) * float(impact.get("strength_scale", 1.0)),
			"impulse": impact.impulse,
			"bone": impact.bone,
			"contact_offset": impact.contact_offset,
			"body_share": impact.body_share,
			"partner": by,
			"velocity": impact.get("start_velocity", velocity),
			"mass_kg": body_mass,
		})
		if not ragdolled:
			_knockdown(scatter, Tuning.TACKLE_STUN_DURATION)
		if is_instance_valid(ball):
			ball.apply_central_impulse(scatter * Tuning.TACKLE_SPILL_SPEED * ball.mass)
	if not ruling:
		return
	if holding_the_ball:
		holding_the_ball_called.emit(by)
	else:
		field_ball_up_called.emit(by, self)


## A held-up carrier who won the collision (Tuning's "Who wins the
## collision", "stand"): on their feet through motor control. Their run
## along the hit line becomes the pair's common velocity (`drive`, the two
## having met and held on) and the hit staggers them back a step at the
## chest; strong motors, most of their weight held up and the balance
## assist reading tilt against the feet keep them standing, and the ragdoll
## hands back to animation after TACKLE_STAND_TIME. Returns false when this
## rig can't ragdoll, so the caller plays TACKLE_HELD.
func _stand_ragdoll(by: PlayerController, impact: Dictionary) -> bool:
	var line: Vector3 = impact.direction
	var run := Vector3(velocity.x, 0.0, velocity.z)
	return _begin_ragdoll({
		"strength": Tuning.TACKLE_STAND_STRENGTH,
		"support": Tuning.TACKLE_STAND_SUPPORT,
		"tilt_from_feet": true,
		"impulse": (line + Vector3.DOWN * Tuning.TACKLE_RAGDOLL_DRAG_DOWN).normalized()
			* body_mass * Tuning.TACKLE_STAND_STAGGER,
		"bone": &"Chest",
		"contact_offset": impact.get("contact_offset", Vector3.ZERO),
		"body_share": Tuning.TACKLE_STAND_BODY_SHARE,
		"partner": by,
		"velocity": run - line * run.dot(line) + line * float(impact.get("drive", 0.0)),
		"mass_kg": body_mass,
		"max_time": Tuning.TACKLE_STAND_TIME,
		# Muscles chase the live animation, not the pose at contact
		# (PhysicsRagdoll.track_pose).
		"track": Tuning.STANDING_RAGDOLL_TRACKS,
	})


## Called on the carrier when a tackle lands but the model says it breaks
## (Tuning's "Whether a tackle holds"): they shrug it, keep the ball and
## run on, a step slower for it, and the locomotion they never left picks
## the pace back up. No fall and no clip: in gameplay nothing about them
## changes but their speed. Since 2026-11-09 both bodies feel it (`by` and
## `impact`, TackleBalance.resolve's read of the hit): each takes a knock
## of half the closing speed along the hit line (take_knock), the carrier
## at the hit's own b, the tackler bouncing off at RECOIL_SHARE of it and
## the carrier's share of the formula (1 - b) — the softer the hit that
## failed, the more it was the tackler who came off worse.
func _break_tackle(by: PlayerController = null, impact := {}) -> void:
	var before := velocity
	velocity.x *= Tuning.TACKLE_BREAK_SPEED_KEEP
	velocity.z *= Tuning.TACKLE_BREAK_SPEED_KEEP
	_speed *= Tuning.TACKLE_BREAK_SPEED_KEEP
	if impact.is_empty() or not is_instance_valid(by):
		return
	var line: Vector3 = impact.direction
	var closing := maxf(float(impact.closing_speed), 0.0)
	var b := float(impact.b)
	# The carrier's legs lost the pace the grab took (above), so their trunk
	# lurches on over them by its own momentum (`before`); the hit itself
	# pushes along the line. The tackler is yanked after the carrier by the
	# pace the grab took off them, in proportion to the masses, and bounces
	# back off the hit.
	var run := Vector3(before.x, 0.0, before.z)
	var drag := run * (1.0 - Tuning.TACKLE_BREAK_SPEED_KEEP) * body_mass / maxf(by.body_mass, 1.0)
	take_knock(line * closing * 0.5, b, false, before, -line, null, false)
	by.take_knock(drag - line * closing * 0.5 * Tuning.CONTACT_REACT_BREAK_RECOIL_SHARE, 1.0 - b, true,
		Vector3.INF, line, self, false)


## Rulebook §6: a Slide connect should read as one wrestle, not two clips
## that happen to play at the same time. For as long as the synced
## TACKLE_GRAB/TACKLE_HELD pair runs, the tackler is pinned at
## Tuning.TACKLE_HOLD_DISTANCE from the target and both are turned to face
## each other (see _update_locomotion's own branch, which is where the
## actual movement override lives — this only sets the state it reads).
##
## Called on both players from _try_tackle, so the two windows start on the
## same frame and can't drift. Duration is the grab clip's own length
## rather than a constant of its own: the hold IS the clip, and the two
## going out of sync is exactly the "snaps to a resolved state" the
## rulebook is describing.
func _begin_tackle_hold(partner: PlayerController, is_tackler: bool, impact := {}) -> void:
	_tackle_hold_partner = partner
	_tackle_hold_is_tackler = is_tackler
	_tackle_hold_timer = Tuning.action_duration(Tuning.Action.TACKLE_GRAB)
	# The pair meets at its common velocity (Tuning.TACKLE_HOLD_BRAKE), set on
	# the carrier's call, which comes second, from both bodies' run as it was.
	if not is_tackler and is_instance_valid(partner):
		var common := (Vector3(velocity.x, 0.0, velocity.z) * body_mass
			+ Vector3(partner.velocity.x, 0.0, partner.velocity.z) * partner.body_mass) \
			/ maxf(body_mass + partner.body_mass, 1.0)
		_tackle_hold_velocity = common
		partner._tackle_hold_velocity = common
		if Tuning.TACKLE_WRESTLE_ENABLED and impact.has("b"):
			_begin_wrestle(partner, common, float(impact.b))
	# The two capsules would otherwise hold each other 0.70m apart — far
	# enough that the wrap can't reach and the pair reads as two bodies
	# bumping. Lifted only for the length of the hold, and only between
	# these two; everyone else still collides with both of them normally.
	if is_instance_valid(partner):
		add_collision_exception_with(partner)
	# The dive that got here has landed — it must not keep driving the body
	# forward through the player it just caught.
	_slide_dive_timer = 0.0


## Released the moment the hold's window ends, the partner goes away, or a
## stoppage takes over (give_possession/set_ruck_contestant both call this
## — a free kick or a ball-up repositions players outright, and a lock
## still pulling toward an old partner would drag them straight back off
## the spot they were just placed on).
func _end_tackle_hold() -> void:
	if _contest_role != ContestRole.NONE:
		_leave_contest()
		return
	if is_instance_valid(_tackle_hold_partner):
		remove_collision_exception_with(_tackle_hold_partner)
	if not _wrestle.is_empty():
		_wrestle = {}
		# Locomotion takes its heading from the way a body is moving: handed a
		# carrier still being walked backward at 0.6 m/s, it spun them to face
		# the way they were going and back (72 degrees in a quarter second).
		velocity.x = 0.0
		velocity.z = 0.0
		if _ragdoll != null:
			_ragdoll.release()
		if _animation != null:
			_animation.set_press(Vector3.ZERO, 0.0)
	_tackle_hold_timer = 0.0
	_tackle_hold_partner = null
	_tackle_hold_is_tackler = false


## Called on the carrier as the hold begins, the tackler's hold already set:
## the wrestle both will step (Tuning's "The held-up wrestle"). `common` is
## the pair's shared velocity, `b` the tackle formula's read of the contact.
func _begin_wrestle(tackler: PlayerController, common: Vector3, b: float) -> void:
	var arm := tackler.global_position - global_position
	arm.y = 0.0
	if arm.length_squared() < 0.0001:
		arm = global_transform.basis.z
	var run := Vector3(velocity.x, 0.0, velocity.z)
	var relative := Vector3(tackler.velocity.x - velocity.x, 0.0, tackler.velocity.z - velocity.z)
	# The tackler's speed across the line, as a turn about the carrier.
	var spin := arm.cross(relative).y / maxf(arm.length_squared(), Tuning.TACKLE_HOLD_DISTANCE ** 2) \
		* Tuning.TACKLE_WRESTLE_SPIN_SHARE
	_wrestle = {
		"b": clampf(b, 0.0, 1.0),
		"run": run.normalized() if run.length() > Tuning.PIVOT_SPEED_THRESHOLD else Vector3.ZERO,
		"velocity": common,
		"bearing": arm.normalized(),
		"spin": clampf(spin, -Tuning.TACKLE_WRESTLE_SPIN_MAX, Tuning.TACKLE_WRESTLE_SPIN_MAX),
		"force": Vector3.ZERO,
	}
	tackler._wrestle = _wrestle


## One tick of the held-up wrestle for this player (_update_locomotion's hold
## branch). The carrier integrates the pair's velocity from both players'
## drives; the tackler turns their bearing and keeps their hold spot on it.
## Then each one's trunk: tone, the force between the bodies on the chest,
## and the lean into their own drive as the motors' target.
func _step_wrestle(delta: float) -> void:
	var w := _wrestle
	var partner := _tackle_hold_partner
	var to_partner := partner.global_position - global_position
	to_partner.y = 0.0
	if to_partner.length_squared() > 0.000001:
		_heading = to_partner.normalized()
	_speed = 0.0
	var fade := clampf(_tackle_hold_timer / Tuning.TACKLE_WRESTLE_RELEASE, 0.0, 1.0)
	var b: float = w.b
	var line := _heading if _tackle_hold_is_tackler else -_heading   # tackler into carrier
	var tackler := self if _tackle_hold_is_tackler else partner
	var carrier := partner if _tackle_hold_is_tackler else self
	var tackler_effort := b * tackler.stamina_tone() * fade
	var carrier_effort := (1.0 - b) * carrier.stamina_tone() * fade
	var run: Vector3 = w.run
	if run == Vector3.ZERO:
		run = -line   # a standing carrier only pushes back
	var drive_dir := line
	var effort := tackler_effort
	var other_effort := carrier_effort
	var force: Vector3 = -(w.force as Vector3)
	if _tackle_hold_is_tackler:
		w.spin = float(w.spin) * exp(-delta / Tuning.TACKLE_WRESTLE_SETTLE)
		w.bearing = (w.bearing as Vector3).rotated(Vector3.UP, float(w.spin) * delta)
		# TACKLE_HOLD_DISTANCE out on the bearing, closed within this frame but
		# never faster than the dive that got here.
		var correction := partner.global_position + (w.bearing as Vector3) * Tuning.TACKLE_HOLD_DISTANCE \
			- global_position
		correction.y = 0.0
		var closing := (correction / delta).limit_length(Tuning.TACKLE_SLIDE_DIVE_SPEED)
		velocity.x = closing.x
		velocity.z = closing.z
	else:
		var tackler_force := line * tackler.body_mass * Tuning.TACKLE_WRESTLE_DRIVE * tackler_effort
		var carrier_force := run * body_mass * Tuning.TACKLE_WRESTLE_DRIVE * carrier_effort
		var total := maxf(body_mass + tackler.body_mass, 1.0)
		var pair: Vector3 = w.velocity
		# Over the release the feet take the last of it out four times as fast:
		# what's left when the hold ends is dropped (_end_tackle_hold).
		var settle := Tuning.TACKLE_WRESTLE_SETTLE * lerpf(0.25, 1.0, fade)
		pair += ((tackler_force + carrier_force) / total - pair / settle) * delta
		w.velocity = pair
		# What the tackler's body puts on the carrier's for both to share that
		# acceleration: the carrier's mass × it, less the carrier's own drive.
		w.force = (tackler_force * body_mass - carrier_force * tackler.body_mass) / total
		velocity.x = pair.x
		velocity.z = pair.z
		drive_dir = run
		effort = carrier_effort
		other_effort = tackler_effort
		force = w.force
	if _ragdoll != null and _ragdoll.is_reacting():
		_ragdoll.sustain((1.0 - Tuning.TACKLE_WRESTLE_TONE_DROP * other_effort) * stamina_tone())
		_ragdoll.press(force * delta * Tuning.TACKLE_WRESTLE_TRUNK_SHARE,
			_heading * Tuning.CONTACT_REACT_CHEST_RADIUS)
	if _animation != null:
		_animation.set_press(drive_dir, Tuning.TACKLE_WRESTLE_LEAN_DEG * effort)


func _update_tackle_hold(delta: float) -> void:
	if _tackle_hold_timer <= 0.0:
		return
	_tackle_hold_timer -= delta
	if _tackle_hold_timer <= 0.0 or not is_instance_valid(_tackle_hold_partner):
		_end_tackle_hold()


# ── The tackle contest (Tuning's "The tackle contest") ────────────────
# On a model in TACKLE_CONTEST_MODELS a connected tackle is not decided on the
# tick of contact: the arms go on and TackleContest runs the fight. The tackler
# owns it and steps it; the carrier only knows who has them. Both read as held
# (_tackle_hold_timer, TACKLE_GRAB / TACKLE_HELD, set without playing either
# clip) so everything that already keeps a held pair out of other things still
# does, and neither is on their own feet as far as a restart is concerned.


## Whether this tackle on `target` is a contest rather than the old one-tick
## hold-or-break.
func _contest_applies(target: PlayerController) -> bool:
	if not Tuning.TACKLE_CONTEST_ENABLED or _animation == null or target._animation == null:
		return false
	if not Tuning.TACKLE_CONTEST_MODELS.has(_animation.model_key()) \
			or not Tuning.TACKLE_CONTEST_MODELS.has(target._animation.model_key()):
		return false
	return not is_ragdolled() and not target.is_ragdolled() \
		and PlayerRagdoll.supported(get_node_or_null(^"Rig") as HumanoidRig) \
		and PlayerRagdoll.supported(target.get_node_or_null(^"Rig") as HumanoidRig)


## What TackleContest reads at contact, for this tackler on `target`.
func _contest_params(target: PlayerController, hit_velocity: Vector3, run_velocity: Vector3,
		gap: float, fend: float) -> Dictionary:
	return {
		"tackler_position": global_position,
		"tackler_velocity": hit_velocity,
		"tackler_run_velocity": run_velocity,
		"tackler_mass": body_mass,
		"tackler_stamina": stamina,
		"carrier_position": target.global_position,
		"carrier_velocity": Vector3(target.velocity.x, 0.0, target.velocity.z),
		"carrier_facing": -target.global_transform.basis.z,
		"carrier_mass": target.body_mass,
		"carrier_stamina": target.stamina,
		"carrier_speed_scale": target.speed_scale,
		"carrier_agility": target.agility_scale,
		"gap": gap,
		"assist": _wrap_assist(target),
		"fend": fend,
	}


## The arms go on. `impact` is the contact's own numbers (fend and spin marked
## on it), `hit_velocity` what it hit with, `slide` B's tackle (the AI's) rather
## than X's.
func _start_contest(target: PlayerController, impact: Dictionary, hit_velocity: Vector3,
		slide: bool) -> void:
	last_tackle = impact.merged({"slide": slide, "contest": true, "resolved": false})
	_lunge_dash_timer = 0.0
	_slide_dive_timer = 0.0
	if target._contest_role == ContestRole.CARRIER:
		_pile_in(target, impact)
		return
	var gap := _flat_distance_to(target) if slide else _lunge_press_gap
	var run_velocity := Vector3(velocity.x, 0.0, velocity.z) if slide else _lunge_press_velocity
	var fend := 1.0
	if impact.get("fended", false):
		fend *= Tuning.TACKLE_CONTEST_FEND_GRIP
	if impact.get("spun", false):
		fend *= Tuning.TACKLE_CONTEST_SPIN_GRIP
	var contest := TackleContest.new(_contest_params(target, hit_velocity, run_velocity, gap, fend))
	# Holding the ball is judged on what they had when the arms went on, however
	# long the fight then runs (RULES_REFERENCE.md §4).
	_contest_info = {"slide": slide, "impact": impact,
		"holding_the_ball": target._possession_held_seconds >= Tuning.PRIOR_OPPORTUNITY_GRACE}

	_contest = contest
	_contest_role = ContestRole.TACKLER
	_contest_other = target
	target._contest_role = ContestRole.CARRIER
	target._contest_other = self
	for pair: Array in [[self, target], [target, self]]:
		var p: PlayerController = pair[0]
		var other: PlayerController = pair[1]
		p._drop_jostle()
		p._knockback = Vector3.ZERO
		p._tackle_hold_timer = Tuning.TACKLE_CONTEST_HOLD_TIME + 2.0   # ended by the contest
		p._tackle_hold_partner = other
		p._tackle_hold_is_tackler = p == self
		p._wrestle = {}
		p.add_collision_exception_with(other)
	_contest_ball_timer = 0.0
	if is_instance_valid(_contest_ball):
		remove_collision_exception_with(_contest_ball)
	_contest_ball = target.carried_ball()
	if is_instance_valid(_contest_ball):
		add_collision_exception_with(_contest_ball)
	_action = Tuning.Action.TACKLE_GRAB
	_action_elapsed = 0.0
	_action_fired = true
	# Arms pinned: whatever they were winding up is lost. Arms free (a grip at
	# the thighs): a kick or handball already going still goes.
	target._end_fend_hold()
	target._fend_timer = 0.0
	var winding := target._action == Tuning.Action.KICK or target._action == Tuning.Action.HANDBALL
	if not (contest.grip == &"low" and Tuning.TACKLE_CONTEST_LOW_GRIP_FREE_ARMS and winding):
		target._charging = false
		target._handball_hold = -1.0
		target._cancel_goal_set_shot()
		target._action = Tuning.Action.TACKLE_HELD
		target._action_elapsed = 0.0
		target._action_fired = true

	var line: Vector3 = impact.direction
	target.take_knock(line * maxf(float(impact.closing_speed), 0.0) * 0.5,
		minf(float(impact.b), Tuning.TACKLE_CONTEST_CONTACT_B), false, Vector3.INF, -line, self, false)
	body_hit.emit(&"contact", float(impact.b) * 0.5)
	_pose_contest(target)


## One tick of the fight, on the tackler (from _update_locomotion).
func _step_contest(delta: float) -> void:
	var other := _contest_other
	if not is_instance_valid(other) or other._contest_other != self or is_ragdolled() \
			or other.is_ragdolled() or _flat_distance_to(other) > Tuning.TACKLE_CONTEST_LOST_RANGE:
		_leave_contest()
		return
	if _contest == null:
		# Held up and the whistle gone: they stand there wrapped a moment.
		_contest_release -= delta
		velocity.x = 0.0
		velocity.z = 0.0
		_speed = 0.0
		_pose_contest(other)
		if _contest_release <= 0.0:
			_leave_contest()
		return
	if GameState.phase in [GameState.Phase.STOPPAGE, GameState.Phase.SCORE,
			GameState.Phase.FINISHED, GameState.Phase.CENTRE_BOUNCE]:
		# Play stopped for something else: nothing here to rule on.
		_leave_contest()
		return
	var effort := 1.0
	var spin := 0
	if _brain.tackle_held():
		effort = Tuning.TACKLE_CONTEST_HOLD_X_EFFORT
	if _brain is HumanBrain:
		var across := _brain.wish_direction(self).dot(
			_contest.run_direction.rotated(Vector3.UP, -PI * 0.5))
		if absf(across) > Tuning.TACKLE_CONTEST_SPIN_STICK:
			spin = 1 if across > 0.0 else -1
	var drive := other._brain.wish_direction(other) if other._brain is HumanBrain else Vector3.ZERO
	if not other.is_carrying():
		_contest.released = true
	_contest.step(delta, effort, spin, drive)
	var step_taken := _contest.take_step_event()
	if not step_taken.is_empty() and other._animation != null:
		other._animation.catch_step(step_taken.direction, step_taken.length, step_taken.duration)
	if not _contest.is_running():
		_resolve_contest(other)
		return
	# Drawn in to where the grip holds them, and carried along with the pair.
	var at := other.global_position \
		+ _contest.bearing * float(Tuning.TACKLE_CONTEST_HOLD_DIST[_contest.grip]) \
		+ _contest.bearing.cross(Vector3.UP) * _contest.side * Tuning.TACKLE_CONTEST_HEAD_SIDE
	var gap := at - global_position
	gap.y = 0.0
	var go := _contest.pair_velocity \
		+ (gap / Tuning.TACKLE_CONTEST_SNAP_TIME).limit_length(Tuning.TACKLE_CONTEST_SNAP_SPEED)
	velocity.x = go.x
	velocity.z = go.z
	_speed = _contest.pair_velocity.length()
	var toward := other.global_position - global_position
	toward.y = 0.0
	if toward.length_squared() > 0.000001:
		_heading = toward.normalized()
	_pose_contest(other)


## The carrier's tick: carried along with the pair, still facing and running
## their own way.
func _follow_contest() -> void:
	var tackler := _contest_other
	if not is_instance_valid(tackler) or tackler._contest_other != self:
		_leave_contest()
		return
	var go := tackler._contest.pair_velocity if tackler._contest != null else Vector3.ZERO
	velocity.x = go.x
	velocity.z = go.z
	_speed = go.length()
	# A handball got away while held: they are still in the arms.
	if _action == Tuning.Action.NONE:
		_action = Tuning.Action.TACKLE_HELD
		_action_elapsed = 0.0
		_action_fired = true


## The two poses off the fight as it stands: the carrier's trunk where the
## model's balance has it, the tackler's arms round them and body low.
func _pose_contest(other: PlayerController) -> void:
	var grip := _contest.grip if _contest != null else _contest_grip
	_contest_grip = grip
	if other._animation != null:
		if _contest != null:
			other._animation.set_press(_contest.lean, minf(_contest.lean_degrees()
				* Tuning.TACKLE_CONTEST_LEAN_SHOW, Tuning.TACKLE_CONTEST_LEAN_MAX_DEG))
		else:
			other._animation.set_press(Vector3.ZERO, 0.0)
	if _animation != null:
		var drag := grip == &"low" and Tuning.TACKLE_CONTEST_LOW_DRAG
		_animation.set_press(other.global_position - global_position,
			0.0 if drag else float(Tuning.TACKLE_CONTEST_TACKLER_LEAN_DEG[grip]))
		_animation.set_wrap(other, grip, drag, _contest.side if _contest != null else 0.0)


func _resolve_contest(other: PlayerController) -> void:
	var contest := _contest
	var info := _contest_info
	stamina = maxf(0.0, stamina - contest.tackler_stamina_cost)
	other.stamina = maxf(0.0, other.stamina - contest.carrier_stamina_cost)
	# Nothing to rule on once the ball has gone.
	var ruling := not contest.released and other.is_carrying()
	last_tackle.merge({"resolved": true, "held": contest.result != &"broke",
		"outcome": contest.result, "ending": contest.ending(), "released": contest.released,
		"zone": contest.zone, "grip": contest.grip, "technique": contest.technique,
		"time": contest.time, "steps": contest.steps, "travel": contest.travel,
		"fate": contest.tackler_fate, "fall_bearing": contest.fall_bearing_deg(),
		"signature": contest.signature()}, true)
	_lunge_tap_cooldown = Tuning.TACKLE_LUNGE_TAP_COOLDOWN
	match contest.result:
		&"down":
			_contest_down(other, contest, info, ruling)
		&"held_up":
			_contest_held(other, info, ruling)
		_:
			_contest_broke(other, contest, info)


## Their balance or knees gave: both go to ground from the pose they were in,
## the way the trunk was going, the tackler's arms still round them.
func _contest_down(other: PlayerController, contest: TackleContest, info: Dictionary,
		ruling: bool) -> void:
	var line := other.global_position - global_position
	line.y = 0.0
	line = line.normalized() if line.length_squared() > 0.000001 else -contest.bearing
	var roll := contest.run_direction.rotated(Vector3.UP, -PI * 0.5) * contest.roll_side
	var knees := contest.down_reason == &"knees"
	var over := (contest.tip_direction + roll * Tuning.TACKLE_CONTEST_ROLL_SHARE).normalized()
	var push := (over + Vector3.DOWN * Tuning.TACKLE_RAGDOLL_DRAG_DOWN * (3.0 if knees else 1.0)) \
		.normalized() * other.body_mass * Tuning.TACKLE_CONTEST_FALL_PUSH
	# Legs caught, the trunk carries on over them.
	if contest.grip == &"low":
		push *= Tuning.TACKLE_CONTEST_LOW_FALL_PUSH
	var carry := contest.carrier_exit_velocity
	var grip := contest.grip
	var side := contest.side
	var slide: bool = info.slide
	_leave_contest()
	velocity.x = carry.x
	velocity.z = carry.z
	other.velocity.x = carry.x
	other.velocity.z = carry.z
	other._get_tackled(self, false, {
		# _get_tackled's ragdoll strength is 1 - b.
		"b": 1.0 - (Tuning.TACKLE_CONTEST_KNEES_STRENGTH if knees
			else Tuning.TACKLE_CONTEST_FALL_STRENGTH),
		"impulse": push,
		"bone": &"Hips" if knees else &"Chest",
		"contact_offset": -line * Tuning.TACKLE_RAGDOLL_CONTACT_SIDE_OFFSET,
		"body_share": Tuning.TACKLE_RAGDOLL_BODY_SHARE,
		"start_velocity": carry,
	}, ruling, 1 if info.holding_the_ball else 0)
	if not other.is_ragdolled() or not _begin_ragdoll({
			"strength": Tuning.TACKLE_WRAP_TACKLER_MAX_STRENGTH,
			"impulse": (line + Vector3.DOWN * Tuning.TACKLE_RAGDOLL_DRAG_DOWN).normalized()
				* body_mass * Tuning.TACKLE_CONTEST_RIDE_PUSH,
			"bone": &"Chest",
			"contact_offset": Vector3.ZERO,
			"body_share": 0.0,
			"partner": other,
			"velocity": carry,
			"mass_kg": body_mass,
		}):
		_begin(Tuning.Action.TACKLE_TAKEDOWN)
	else:
		_tackle_wrap = TackleWrap.new(_ragdoll, other.ragdoll_controller(), grip)
		# The body is built a couple of ticks before physics takes it, from
		# whatever pose it is in then: keep the wrap on, or a dragged tackler
		# stands up first and falls from there.
		_animation.set_wrap(other, grip,
			grip == &"low" and Tuning.TACKLE_CONTEST_LOW_DRAG, side, true)
	if ruling:
		tackle_committed.emit(slide)


## Both still up when the umpire has seen enough: the call, and they stay
## wrapped on their feet a moment.
func _contest_held(other: PlayerController, info: Dictionary, ruling: bool) -> void:
	if not ruling:
		_leave_contest()
		return
	_contest = null
	_contest_release = Tuning.TACKLE_CONTEST_HELD_RELEASE
	_stun_timer = maxf(_stun_timer, Tuning.TACKLE_CONTEST_HELD_RELEASE)
	velocity.x = 0.0
	velocity.z = 0.0
	_speed = 0.0
	other._get_tackled(self, true, {}, true, 1 if info.holding_the_ball else 0, true)
	tackle_committed.emit(info.slide)


## The arms lost them: they slip out and carry on with what the fight left of
## their run, and the tackler is left however badly the two paces say.
func _contest_broke(other: PlayerController, contest: TackleContest, info: Dictionary) -> void:
	var impact: Dictionary = info.impact
	var slide: bool = info.slide
	var out := contest.carrier_exit_velocity
	var left := contest.tackler_exit_velocity
	var bearing := contest.bearing
	var fate := contest.tackler_fate
	_leave_contest(true)
	# Their own heading is kept where the run they are left with still goes
	# that way; walked backwards by a drive, they go with it.
	other.velocity.x = out.x
	other.velocity.z = out.z
	var along := out.dot(other._heading)
	if along > 0.0:
		other._speed = out.length()
		other._heading = out.normalized()
	else:
		other._speed = 0.0
	other.take_knock(bearing * Tuning.TACKLE_CONTEST_BREAK_TUG, Tuning.TACKLE_CONTEST_BREAK_TONE,
		false, Vector3.INF, bearing, self, false)

	velocity.x = left.x
	velocity.z = left.z
	_speed = left.length()
	var way := left.normalized() if left.length() > Tuning.PIVOT_SPEED_THRESHOLD else -bearing
	var commit := 0.0
	if slide:
		commit = Tuning.TACKLE_SLIDE_MISS_STUN_DURATION
	elif _lunge_commits():
		commit = Tuning.TACKLE_LUNGE_BROKEN_STUN
	var stun := Tuning.TACKLE_CONTEST_RECOIL_STUN
	if fate == &"stumble" and _standing_stumble(way, left):
		stun = Tuning.TACKLE_CONTEST_STUMBLE_STUN
	elif fate == &"fall" and _begin_ragdoll({
			"strength": Tuning.TACKLE_CONTEST_FALL_STRENGTH,
			"impulse": (way + Vector3.DOWN * 0.6).normalized() * body_mass
				* Tuning.TACKLE_CONTEST_FALL_PUSH,
			"bone": &"Chest",
			"contact_offset": Vector3.ZERO,
			"body_share": 0.3,
			"velocity": left,
			"mass_kg": body_mass,
		}):
		stun = Tuning.TACKLE_CONTEST_FALL_STUN
	else:
		_fended_off(impact)
	_stun_timer = maxf(_stun_timer, maxf(stun, commit))
	_stun_brake = Tuning.COMMITTED_STUN_BRAKE


## A second tackler on a carrier who is already wrapped: their momentum goes
## into the fight that is on, and they are not free for a moment.
func _pile_in(target: PlayerController, impact: Dictionary) -> void:
	var tackler := target._contest_other
	if is_instance_valid(tackler) and tackler._contest != null:
		tackler._contest.add_hit(Vector3(velocity.x, 0.0, velocity.z)
			* Tuning.TACKLE_CONTEST_PILE_IN_SHARE)
	last_tackle.merge({"resolved": true, "held": true, "outcome": &"pile_in"}, true)
	var line: Vector3 = impact.direction
	take_knock(-line, 0.3, false, Vector3.INF, line, target, false)
	velocity.x = 0.0
	velocity.z = 0.0
	_speed = 0.0
	_stun_timer = maxf(_stun_timer, Tuning.TACKLE_CONTEST_PILE_IN_STUN)


## Out of the contest, both of them: whoever ends it, and however (an ending, a
## reset, a knock from somebody else). `part` leaves them passing through each
## other for a moment, so a carrier slipping the arms is not thrown off by two
## capsules that were inside each other.
func _leave_contest(part := false) -> void:
	if _contest_role == ContestRole.NONE:
		return
	var other := _contest_other
	_contest_role = ContestRole.NONE
	_contest_other = null
	_contest = null
	_contest_release = 0.0
	_contest_info = {}
	# Given back a moment later, once the bodies and the ball are apart.
	if is_instance_valid(_contest_ball):
		_contest_ball_timer = Tuning.TACKLE_CONTEST_PART_TIME
	_tackle_hold_timer = 0.0
	_tackle_hold_partner = null
	_tackle_hold_is_tackler = false
	_tackle_hold_velocity = Vector3.ZERO
	if _action == Tuning.Action.TACKLE_GRAB or _action == Tuning.Action.TACKLE_HELD:
		_action = Tuning.Action.NONE
		_action_elapsed = 0.0
	if _animation != null:
		_animation.set_press(Vector3.ZERO, 0.0)
		_animation.clear_wrap()
	if not is_instance_valid(other):
		return
	if part:
		_contest_ghost = other
		_contest_ghost_timer = Tuning.TACKLE_CONTEST_PART_TIME
	else:
		remove_collision_exception_with(other)
	if other._contest_other == self:
		other._leave_contest(part)


## Whether this carrier is held low enough to get a handball away.
func _contest_free_arms() -> bool:
	return _contest_role == ContestRole.CARRIER and is_instance_valid(_contest_other) \
		and _contest_other._contest != null and _contest_other._contest.can_dispose()


## A hold of any kind ends a jostle.
func _drop_jostle() -> void:
	_jostle_spot = Jostle.Spot.NONE
	_jostle_partner = null
	_jostled_timer = 0.0
	_jostle_walk = Vector3.ZERO


## Shared "play the fall/recover clip" beat behind every hard knockdown in
## the kit — a Lunge tackle connecting (_get_tackled above, is_slide=false)
## and, since the hit-stick bump rework, a clean bump connect or a whiffed
## bump dash landing on the bumper themselves (_resolve_bump_contact/
## _resolve_bump_miss below). Never touches the ball or possession —
## callers that need that (a Lunge tackle strips it; a clean bump now
## spills it too) do it themselves before calling this. `action` defaults to
## Action.TACKLED (fall forward, in the direction of travel); Bump's clean
## connect passes Action.KNOCKED_BACK instead (falls backward — see that
## Action's own comment) along with `snap_facing = false`, since a backward
## fall should NOT spin the body around to face the direction it's
## travelling the way TACKLED's own forward crumple wants to.
func _knockdown(direction: Vector3, stun_duration: float,
		action: Tuning.Action = Tuning.Action.TACKLED, snap_facing: bool = true) -> void:
	_stun_timer = maxf(_stun_timer, stun_duration)
	_action = Tuning.Action.NONE
	if snap_facing:
		_fall_toward(direction)
	_begin(action)


## Snaps facing to `direction` immediately, bypassing _update_facing()'s
## normal rotate_toward easing — a tackle puts the body down facing away
## from the hit on the very frame it connects, not several frames later.
## Also updates _heading so every subsequent frame's _update_facing() call
## agrees with this rather than trying to rotate back toward wherever the
## body was facing a moment before impact.
func _fall_toward(direction: Vector3) -> void:
	if direction.length_squared() < 0.0001:
		return
	_heading = direction.normalized()
	_facing_yaw = atan2(-_heading.x, -_heading.z)
	rotation.y = _facing_yaw


## Hands the body to the active ragdoll (PlayerRagdoll) for a tackle — see
## its header for the phases. `hit` is PlayerRagdoll.begin's, plus an
## optional "partner" (the other player in the tackle — see
## _ragdoll_partner). Returns false
## when this player can't ragdoll (procedural rig, feature off), so the
## caller plays its canned clip instead. Whatever action was playing is cut
## — physics has the skeleton now.
func _begin_ragdoll(hit: Dictionary) -> bool:
	var rig := get_node_or_null(^"Rig") as HumanoidRig
	if not PlayerRagdoll.supported(rig):
		return false
	if _ragdoll == null:
		_ragdoll = PlayerRagdoll.new(self, rig, _animation)
	# A tired body's muscles are weaker (Tuning's "Stamina"); the hit is the
	# same hit.
	hit = hit.duplicate()
	hit.strength = float(hit.get("strength", 0.0)) * stamina_strength()
	if not _ragdoll.begin(hit):
		return false
	_on_ragdoll_began()
	body_hit.emit(&"fall", CareerHealth.fall_severity((hit.get("impulse", Vector3.ZERO) as Vector3).length()))
	var partner := hit.get("partner") as PlayerController
	if is_instance_valid(partner) and partner != _ragdoll_partner:
		if is_instance_valid(_ragdoll_partner):
			remove_collision_exception_with(_ragdoll_partner)
		add_collision_exception_with(partner)
		_ragdoll_partner = partner
	return true


## A knock turned into a stagger (PlayerRagdoll._stagger, muscle models):
## physics has the whole body now, as after a tackle's begin().
func on_ragdoll_staggered() -> void:
	_on_ragdoll_began()


## What physics taking the body cuts: the action, the charge, every dash and
## timer, the contact reaction clip.
func _on_ragdoll_began() -> void:
	if _animation != null:
		_animation.clear_contact_reaction()
	# Tackled out of a wrap of their own: those arms aren't holding anyone.
	if _tackle_wrap != null:
		_tackle_wrap.release()
		_tackle_wrap = null
	_action = Tuning.Action.NONE
	_charging = false
	_jostle_spot = Jostle.Spot.NONE
	_jostle_partner = null
	_jostled_timer = 0.0
	_jostle_walk = Vector3.ZERO
	_jostle_applied = Vector3.ZERO
	_end_tackle_hold()
	_step_velocity = Vector3.ZERO
	_step_applied = Vector3.ZERO
	_slide_dive_timer = 0.0
	_bump_dash_timer = 0.0
	_smother_dive_timer = 0.0
	_mark_dive_timer = 0.0
	_mark_retreat_hold = 0.0
	_lunge_dash_timer = 0.0
	_evade_timer = 0.0
	_spin_timer = 0.0
	_knockback = Vector3.ZERO
	_stun_timer = maxf(_stun_timer, 0.1)


func _cancel_ragdoll() -> void:
	if is_ragdolled():
		_ragdoll.cancel()


## Shrinks this player's own copy of the body capsule while they lie on the
## turf (Tuning's TACKLE_DOWN_CAPSULE_*), so the ball, a leaping marker and
## anyone running past meet the body that's there, not a standing one. Its
## footprint (radius) is unchanged, so nobody walks through a lying player.
## Only the height changes, and the shape is a per-instance copy because the
## scene's resource is shared by every player.
func _update_down_capsule(delta: float) -> void:
	var physics := _ragdoll.ragdoll() if _ragdoll != null else null
	var lying := _ragdoll != null and _ragdoll.is_active() and _ragdoll.is_falling() \
		and physics != null and physics.is_down()
	_down_time = _down_time + delta if lying else 0.0
	# A stand ragdoll (held up on the feet) falls too but never gets its hips
	# down, so only a body really on the turf counts; the get-up keeps it
	# short until the ragdoll is over.
	var down := _down_time >= Tuning.TACKLE_DOWN_CAPSULE_DELAY \
		or (_capsule_down and _ragdoll != null and _ragdoll.is_active())
	if down == _capsule_down:
		return
	var node := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if node == null or not (node.shape is CapsuleShape3D):
		return
	if _body_capsule == null:
		_body_capsule = (node.shape as CapsuleShape3D).duplicate() as CapsuleShape3D
		_stand_height = _body_capsule.height
		node.shape = _body_capsule
	var h := maxf(Tuning.TACKLE_DOWN_CAPSULE_HEIGHT, _body_capsule.radius * 2.0) if down else _stand_height
	_body_capsule.height = h
	node.position.y = h * 0.5
	_capsule_down = down


## True from a ragdoll tackle connecting until its get-up blend finishes —
## physics owns this player's body for all of it.
func is_ragdolled() -> bool:
	return _ragdoll != null and _ragdoll.is_active()


## For headless checks: the active ragdoll, or null if this player has
## never been ragdoll-tackled.
func ragdoll_controller() -> PlayerRagdoll:
	return _ragdoll


## PlayerRagdoll's hand-back: the get-up clip is about to start from its
## lying frame, so put the player where that frame lines up with the landed
## body and keep them down until the clip ends.
func on_ragdoll_getup(origin: Vector3, yaw: float, stun: float) -> void:
	global_position = origin
	velocity = Vector3.ZERO
	_speed = 0.0
	_facing_yaw = yaw
	rotation.y = yaw
	_heading = -global_transform.basis.z
	_heading.y = 0.0
	_heading = _heading.normalized()
	_stun_timer = maxf(_stun_timer, stun)


## Smother (X tap, not carrying): a real committed dive at a kicker (design
## brief, after playtest feedback the old instant-radius version never
## actually moved: "does not dive the player onto the ground to smother the
## kick"). Targets anyone still carrying whose kick hasn't fired yet —
## either still in stance (is_kick_aiming()) or mid-swing but before
## contact (is_mid_kick_swing()) — since a kick already gone is nothing a
## smother can do anything about. Unlike Bump, this locks the target at
## launch (the filter below already has to find exactly one to trigger at
## all) and re-aims _smother_dive_direction at their live position every
## frame while the dive is active — see the block below and Tuning's own
## Smother section. Resolution (did the dive actually reach them in time)
## happens post-move in _try_smother_contact(), the same split every other
## contest in this file follows.
func _update_smother(delta: float) -> void:
	if _smother_dive_timer > 0.0:
		_smother_dive_timer = _tick_down(_smother_dive_timer, delta)
		if is_instance_valid(_smother_dive_target):
			var to_target := _smother_dive_target.global_position - global_position
			to_target.y = 0.0
			if to_target.length_squared() > 0.0001:
				_smother_dive_direction = to_target.normalized()
		return
	if live_smother_target() == null:
		_update_intercept(delta)
		return
	if not _brain.wants_smother():
		return
	var target := live_smother_target()

	_smother_dive_target = target
	var to_target := target.global_position - global_position
	to_target.y = 0.0
	_smother_dive_direction = to_target.normalized() if to_target.length_squared() > 0.0001 \
		else -global_transform.basis.z
	_smother_dive_timer = Tuning.SMOTHER_DIVE_DURATION
	_smother_dive_cooldown = Tuning.SMOTHER_DIVE_COOLDOWN
	_begin(Tuning.Action.SMOTHER_DIVE)


## Who a smother tap would dive at right now, or null: the nearest opponent
## within SMOTHER_COMMIT_RANGE whose kick can still be blocked (in stance or
## mid-swing), and only while this player is free to commit. The one filter
## behind both _update_smother and MarkPrompt's SMOTHER badge, so the badge
## shows exactly when the button would do something.
func live_smother_target() -> PlayerController:
	if is_carrying() or _stun_timer > 0.0 or _action != Tuning.Action.NONE \
			or _smother_dive_timer > 0.0 or _smother_dive_cooldown > 0.0:
		return null
	return _nearest_player(Tuning.SMOTHER_COMMIT_RANGE, func(other: PlayerController) -> bool:
		return other.team != team and other.is_carrying() \
			and (other.is_kick_aiming() or other.is_mid_kick_swing()))


## RB with no kicker to smother: the intercept (Tuning's "Intercept").
## Steps toward the point where the opponent's handball passes closest,
## arms out (PlayerAnimation.set_intercept); _try_intercept_contact takes the
## ball if it comes within reach. Re-aims every frame of the step.
func _update_intercept(delta: float) -> void:
	if _intercept_timer > 0.0:
		_intercept_timer = _tick_down(_intercept_timer, delta)
		if is_instance_valid(_intercept_ball):
			_intercept_dir = _intercept_heading(_intercept_ball)
		if _intercept_timer <= 0.0 and _animation != null:
			_animation.set_intercept(false)
		return
	var ball := live_intercept_ball()
	if ball == null or not _brain.wants_smother():
		return
	_intercept_ball = ball
	_intercept_dir = _intercept_heading(ball)
	_intercept_timer = Tuning.INTERCEPT_DURATION
	_intercept_cooldown = Tuning.INTERCEPT_COOLDOWN
	if _animation != null:
		_animation.set_intercept(true)


## The opponent's handball an RB press would go for right now, or null:
## in flight, under INTERCEPT_MAX_HEIGHT, its flat path over the next
## INTERCEPT_LOOKAHEAD passing within INTERCEPT_COMMIT_RANGE.
func live_intercept_ball() -> Ball:
	if is_carrying() or _stun_timer > 0.0 or _action != Tuning.Action.NONE or is_ragdolled() \
			or _intercept_timer > 0.0 or _intercept_cooldown > 0.0:
		return null
	var ball := _live_ball()
	if ball == null or not ball.is_handball_flight() or ball.global_position.y > Tuning.INTERCEPT_MAX_HEIGHT:
		return null
	var thrower := ball.last_disposer() as PlayerController
	if thrower == null or thrower.team == team:
		return null
	if _closest_pass_point(ball).distance_to(Vector3(global_position.x, 0.0, global_position.z)) \
			> Tuning.INTERCEPT_COMMIT_RANGE:
		return null
	return ball


## Where (flat) the ball's path over the next INTERCEPT_LOOKAHEAD comes
## closest to this player.
func _closest_pass_point(ball: Ball) -> Vector3:
	var p := Vector3(ball.global_position.x, 0.0, ball.global_position.z)
	var v := Vector3(ball.linear_velocity.x, 0.0, ball.linear_velocity.z)
	var me := Vector3(global_position.x, 0.0, global_position.z)
	var t := 0.0
	if v.length_squared() > 0.0001:
		t = clampf((me - p).dot(v) / v.length_squared(), 0.0, Tuning.INTERCEPT_LOOKAHEAD)
	return p + v * t


## Also sets _intercept_speed: full step speed far off, easing to a stop on
## the ball's line (it overshot the line at a flat 6 m/s and missed).
func _intercept_heading(ball: Ball) -> Vector3:
	var to_point := _closest_pass_point(ball) - Vector3(global_position.x, 0.0, global_position.z)
	_intercept_speed = minf(Tuning.INTERCEPT_STEP_SPEED, to_point.length() * 8.0)
	if to_point.length_squared() < 0.0001:
		return -global_transform.basis.z
	return to_point.normalized()


## After the move, every frame of the intercept step: the ball within
## INTERCEPT_REACH of the chest (CatchPoint) or either hand is taken.
func _try_intercept_contact() -> void:
	if _intercept_timer <= 0.0 or not is_instance_valid(_intercept_ball):
		return
	var ball := _intercept_ball
	if ball.is_held or not ball.is_handball_flight():
		_intercept_timer = 0.0
		if _animation != null:
			_animation.set_intercept(false)
		return
	var near := ball.global_position.distance_to(_catch_point.global_position) <= Tuning.INTERCEPT_REACH
	if not near and _animation != null:
		for hand: StringName in [&"LeftHand", &"RightHand"]:
			var at := _animation.hand_world_position(hand)
			if at.is_finite() and ball.global_position.distance_to(at) <= Tuning.INTERCEPT_REACH * 0.6:
				near = true
	if near:
		_intercept_timer = 0.0
		if _animation != null:
			_animation.set_intercept(false)
		_complete_gather(ball)


## Runs every physics frame a smother dive is live, after the body has
## actually moved this frame (same ordering _try_tackle()/_try_bump_
## contact() use). The dive's own clip (Action.SMOTHER_DIVE) plays out
## regardless of outcome — this only decides the game effect: did it
## actually reach SMOTHER_RADIUS of the target while their kick was still
## blockable. If the target disposed, got tackled, or their kick already
## fired before the dive got there, this just quietly does nothing and the
## dive's own timer runs out on its own — no separate miss penalty, the
## same "stays on feet, minimal cost" precedent Lunge tackle already set
## for a low-commitment miss.
func _try_smother_contact() -> void:
	if _smother_dive_timer <= 0.0 or not is_instance_valid(_smother_dive_target):
		return
	var target := _smother_dive_target
	if not target.is_carrying() or not (target.is_kick_aiming() or target.is_mid_kick_swing()):
		return
	if global_position.distance_to(target.global_position) <= Tuning.SMOTHER_RADIUS:
		target._get_smothered(self)
		_smother_dive_timer = 0.0


## Shared spill-direction math for _get_tackled/_get_smothered: away from
## whoever caused it, flattened and re-lifted by `up_bias` (a smother pops
## the ball up slightly at the boot; a tackle spills it flat), falling back
## to straight ahead on the (near-impossible) exact-same-position case
## rather than normalizing a zero vector.
func _scatter_from(attacker: PlayerController, up_bias: float) -> Vector3:
	var scatter := global_position - attacker.global_position
	scatter.y = up_bias
	return scatter.normalized() if scatter.length_squared() > 0.0001 else Vector3.FORWARD


## Called on the smothered player, by the smotherer. Cancels the kick
## outright — whatever stage the swing was at, it doesn't complete — and
## the ball drops right at their feet rather than spilling like a tackle:
## blocked at the boot means it barely moves. Plays the Action.SMOTHERED
## recoil/stumble (design brief: "should visibly react/stumble, not just
## silently lose the ball") — a reaction, not a knockdown, so unlike
## _get_tackled/_knockdown this never touches facing or _stun_timer, just
## the usual _action != NONE gate for its own short duration. `_action` is
## force-reset to NONE first (same as _knockdown) since the player is very
## likely mid-KICK right now — that's the whole reason they were a valid
## smother target (is_kick_aiming()/is_mid_kick_swing()) — and _begin()
## would otherwise refuse to start a new action over an active one.
func _get_smothered(by: PlayerController) -> void:
	var ball := _carried_ball
	drop_ball()
	_action = Tuning.Action.NONE
	_begin(Tuning.Action.SMOTHERED)
	if is_instance_valid(ball):
		ball.knock(_scatter_from(by, 0.3) * Tuning.SMOTHER_SPILL_SPEED * ball.mass)


# ── Bump ─────────────────────────────────────────────────────────────
# Design brief priority 7: LB hold + Right Stick flick, Madden's hit-stick
# model. Out-of-possession only, same as tackle/spoil/smother. The flick
# gesture itself lives in InputManager (a raw device primitive that didn't
# exist before this pass).
#
# Rebuilt from an instant proximity+cone check into a real committed dash,
# the same "external velocity owns the body for a window" shape Slide's
# dive-in (_update_slide_dive) already uses: a completed flick launches
# _bump_dash_timer/_bump_dash_direction (see _update_locomotion's own
# dash branch for the movement side), and resolution happens after the
# body has actually moved — _try_bump_contact(), called alongside
# _try_tackle()/_try_smother_contact() post-move in _physics_process, the
# same "physics decides after the body moves" split every other contest
# here follows. Unlike Slide's dive-in, which never locks onto a target ahead
# of time either but just fizzles for free if it never reaches anyone, a
# bump dash that reaches the end of its own clock with nobody found is a
# genuine whiff (design brief: full commitment, full consequence) — see
# _resolve_bump_miss.

func _update_bump(delta: float) -> void:
	if _bump_dash_timer > 0.0:
		_bump_dash_timer = _tick_down(_bump_dash_timer, delta)
		if _shoulder_bump:
			_steer_shoulder_bump(delta)
		else:
			_apply_bump_assist(delta)
		return
	if is_carrying() or _stun_timer > 0.0 or _action != Tuning.Action.NONE or _bump_cooldown > 0.0:
		return
	if not _brain.wants_bump_stance():
		return
	var flick := InputManager.flick_vector()
	if flick == Vector2.ZERO:
		return

	_bump_dash_direction = _flick_world_direction(flick)
	_bump_dash_timer = Tuning.BUMP_DASH_DURATION
	_bump_dash_active = true
	_bump_close_in_time = 0.0
	_bump_cooldown = Tuning.BUMP_COOLDOWN


## `flick_raw` is the stick's raw (x, y) at the instant the gesture
## completed — converted to a world-space direction the same camera-
## relative way HumanBrain.wish_direction() already converts movement
## input, so "flick right" means the same thing on screen a bump does as
## it does for running.
func _flick_world_direction(flick_raw: Vector2) -> Vector3:
	var forward := Vector3.FORWARD
	var right := Vector3.RIGHT
	if is_instance_valid(camera):
		var flat := -camera.global_transform.basis.z
		flat.y = 0.0
		if flat.length_squared() > 0.000001:
			forward = flat.normalized()
			right = Vector3(-forward.z, 0.0, forward.x)
	var dir := right * flick_raw.x + forward * flick_raw.y
	return dir.normalized() if dir.length_squared() > 0.0001 else forward


## Gentle homing correction while a bump dash is live — the same "nudge
## toward the play, don't lock onto it" spirit _apply_aim_assist() already
## uses for kicks (KICK_AIM_ASSIST_*). Added directly off real playtesting:
## a dash frozen at the flick's exact instant direction almost never
## connects with a carrier who's still moving by the time the dash gets
## there ("I cannot hit the other player over with the hit stick"). Only
## pulls toward a carrier already roughly in front of the swing (BUMP_
## ASSIST_CONE_DEG, wider than the contact cone BUMP_CONE_DEG itself) and
## within plausible reach (BUMP_ASSIST_RANGE) — a correction on top of a
## real flick, not a substitute for aiming one.
func _apply_bump_assist(delta: float) -> void:
	var carrier := _nearest_opposing_carrier()
	if carrier == null:
		return
	var to_carrier := carrier.global_position - global_position
	to_carrier.y = 0.0
	var dist := to_carrier.length()
	if dist < 0.01 or dist > Tuning.BUMP_ASSIST_RANGE:
		return
	var to_carrier_dir := to_carrier / dist
	if _bump_dash_direction.angle_to(to_carrier_dir) > deg_to_rad(Tuning.BUMP_ASSIST_CONE_DEG):
		return
	var k := minf(1.0, Tuning.BUMP_ASSIST_STRENGTH * delta)
	_bump_dash_direction = _bump_dash_direction.slerp(to_carrier_dir, k).normalized()


## Runs every physics frame a bump dash is live, after the body has
## actually moved this frame (same ordering _try_tackle()/_try_smother_
## contact() use). No target to lock onto ahead of time — a bump is a physical
## swing, not a selection — so this just keeps asking "is anyone in range
## and roughly in front of the swing right now," the same "physically
## doing the right thing is what resolves it" stance every other contest
## here takes. The instant that's true, it connects (_resolve_bump_
## contact); if the dash's own clock runs out first, it's a whiff
## (_resolve_bump_miss). _bump_dash_active (not _bump_dash_timer) gates
## this so the one frame the timer reaches exactly zero still gets
## evaluated — see that field's own doc comment. Both resolution branches
## also zero _bump_dash_timer itself, not just _bump_dash_active — a
## connect can land well before the dash's own clock runs out (unlike
## Slide's dive-in, a bump dash has no launch-range gate, so it can
## connect on its very first frame), and _update_locomotion's dash-override
## branch keys off _bump_dash_timer > 0.0; leaving it positive would keep
## sliding the bumper forward at full dash speed, straight through whoever
## they just hit, until the leftover clock ran out on its own.
func _try_bump_contact() -> void:
	if not _bump_dash_active:
		return
	if _contest_bump_target != null:
		_step_contest_bump()
		return
	if _shoulder_bump:
		_step_shoulder_bump()
		return
	var carrier := _nearest_opposing_carrier()
	if carrier != null and _bump_reaches(carrier):
		# A carrier under protection (mark/free kick) can't be bumped off it —
		# that used to strip the ball; now it's a 50 m penalty (`infringed`).
		if carrier.is_protected() and _brain is HumanBrain:
			_commit_foul(carrier, &"bump")
		elif not carrier.is_protected():
			if _bump_closing_in(carrier):
				return
			_resolve_bump_contact(carrier)
		_bump_dash_active = false
		_bump_dash_timer = 0.0
		return
	# A late hit: the dash connecting with an opponent who hasn't got it.
	var fouled := _foul_target(Tuning.BUMP_RANGE)
	if fouled != null and not fouled.is_carrying() and _bump_reaches(fouled):
		_commit_foul(fouled, &"bump")
		_bump_dash_active = false
		_bump_dash_timer = 0.0
		return
	if _bump_dash_timer <= 0.0:
		_resolve_bump_miss()
		_bump_dash_active = false


## A swing that's reached its carrier (BUMP_RANGE, so a bump is no harder to
## land) drives the rest of the way in, straight at them, and hits when the
## bodies meet: true while it's still closing. Resolved at BUMP_RANGE, a
## ragdolled carrier was thrown back with the bumper still ~1.9 m off them
## (Tuning's "Hit stick"). BUMP_CLOSE_IN_MAX_TIME caps the wait, so a carrier
## who somehow keeps the gap still gets hit; the dash's own clock can't run
## out to a whiff meanwhile.
func _bump_closing_in(carrier: PlayerController) -> bool:
	var to_carrier := carrier.global_position - global_position
	to_carrier.y = 0.0
	if to_carrier.length() <= Tuning.BUMP_IMPACT_DISTANCE \
			or _bump_close_in_time >= Tuning.BUMP_CLOSE_IN_MAX_TIME:
		return false
	var delta := get_physics_process_delta_time()
	_bump_close_in_time += delta
	_bump_dash_direction = to_carrier.normalized()
	_bump_dash_timer = maxf(_bump_dash_timer, delta)
	return true


## Whether this frame's bump dash reaches `other`: in BUMP_RANGE and inside
## BUMP_CONE_DEG of the dash.
func _bump_reaches(other: PlayerController) -> bool:
	var to_other := other.global_position - global_position
	to_other.y = 0.0
	var dist := to_other.length()
	return dist <= Tuning.BUMP_RANGE and dist > 0.0001 \
		and _bump_dash_direction.angle_to(to_other.normalized()) <= deg_to_rad(Tuning.BUMP_CONE_DEG)


## A bump dash connecting — clean or mistimed exactly as the old
## instant-resolve version already decided it (design brief: "timing
## relative to the ball carrier's approach determines the outcome" —
## BUMP_APPROACH_DOT_MIN/BUMP_MISTIMED_SCALE, unchanged). A clean connect
## now goes further than a knockback: the carrier goes all the way down,
## Action.KNOCKED_BACK, not Action.TACKLED — a clean hit from the front
## should send them straight down onto their back, still facing roughly
## where they already were, not spin them 180° to face away first the way
## TACKLED's own "face the fall direction" convention would (playtest
## feedback caught exactly that spin). `snap_facing = false` is what skips
## it — see _knockdown()'s own doc comment. The bumper stays on their feet
## either way, the whole point of a hit-stick over a tackle. A clean
## connect also spills the ball loose on the instant of the hit
## (BUMP_SPILL_SPEED, forward in the hit direction) — playtest request, so
## a bump is now a genuine turnover, not just a knock that leaves the
## carrier holding on. A mistimed/glancing connect stays the original
## lighter physics-only reaction with no clip of its own and no strip.
## `always_clean` is a late hit (_commit_foul): the timing read assumes a
## carrier running onto the bump, so a hit on someone standing off the ball
## came out glancing and nothing played — a foul is a full hit regardless.
func _resolve_bump_contact(carrier: PlayerController, always_clean := false) -> void:
	if _shoulder_bump:
		_resolve_shoulder_bump(carrier)
		return
	var to_carrier := carrier.global_position - global_position
	to_carrier.y = 0.0
	var carrier_velocity := Vector3(carrier.velocity.x, 0.0, carrier.velocity.z)
	var approach_dot := 0.0
	if carrier_velocity.length_squared() > 0.01 and to_carrier.length_squared() > 0.0001:
		approach_dot = carrier_velocity.normalized().dot(-to_carrier.normalized())
	var clean := always_clean or approach_dot >= Tuning.BUMP_APPROACH_DOT_MIN
	var scale := 1.0 if clean else Tuning.BUMP_MISTIMED_SCALE

	carrier.receive_bump(_knock_direction(carrier) * Tuning.BUMP_KNOCKBACK_SPEED * scale,
		Tuning.BUMP_STUN_DURATION * scale, self)
	if clean:
		# The ball comes loose on the hit, synced with the KNOCKED_BACK fall
		# — a clean hit-stick jolts it out of the carrier's hands, spilling
		# forward in the hit direction. Grabbed before drop_ball() clears the
		# reference, same shape as _get_tackled's Lunge spill.
		var spilled_ball := carrier.carried_ball()
		carrier.drop_ball()
		# A 6thbuild pair both ragdoll (Tuning's "Hit stick"): the carrier
		# thrown along the dash, the bumper diving on after them. The
		# procedural rig keeps the canned fall and hop.
		if carrier._bump_ragdoll(self, _bump_dash_direction):
			_bump_dive(carrier, _bump_dash_direction)
		else:
			carrier._knockdown(_bump_dash_direction, Tuning.BUMP_KNOCKDOWN_STUN_DURATION,
				Tuning.Action.KNOCKED_BACK, false)
			carrier._apply_knockdown_hop()
		if is_instance_valid(spilled_ball):
			spilled_ball.apply_central_impulse(
				_bump_dash_direction * Tuning.BUMP_SPILL_SPEED * spilled_ball.mass)
	bump_landed.emit(self, carrier, clean)


## Called on the carrier of a clean bump by the bumper: thrown along the
## dash `direction` as a ragdoll (Tuning's "Hit stick"). Their run along the
## line is replaced by the collision's common velocity — the bumper at
## BUMP_DASH_SPEED, both by mass — and the throw goes on top of that, lifted
## off the turf. Their run across the line they keep. Returns false when this
## rig can't ragdoll, so the caller plays the canned fall instead.
func _bump_ragdoll(by: PlayerController, direction: Vector3) -> bool:
	var along := velocity.dot(direction)
	var common := (by.body_mass * Tuning.BUMP_DASH_SPEED + body_mass * along) / (by.body_mass + body_mass)
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	return _begin_ragdoll({
		"strength": Tuning.BUMP_RAGDOLL_STRENGTH,
		"impulse": (direction + Vector3.UP * Tuning.BUMP_RAGDOLL_LIFT).normalized()
			* body_mass * Tuning.BUMP_RAGDOLL_LAUNCH_SPEED,
		"bone": &"Chest",
		"contact_offset": -direction * Tuning.TACKLE_RAGDOLL_CONTACT_SIDE_OFFSET,
		"body_share": Tuning.BUMP_RAGDOLL_BODY_SHARE,
		"partner": by,
		"velocity": flat - direction * flat.dot(direction) + direction * maxf(common, 0.0),
		"mass_kg": body_mass,
	})


## True while this player is off the ground going for a mark and on the
## way down: a Y leap, or the Safe mark's hop (_maybe_safe_mark_jump), the
## two ways a body goes up for a ball. The marking pack's contact test
## (_try_pack_contact) is between two of these.
##
## Tracked by _mark_leap_state rather than the current action: a Y leap's
## action changes the instant the catch is decided at the top of the jump,
## so on the way down, where packs meet, few bodies still counted as
## leaping (a 600 s all-AI match: 22 airborne contests, most with bodies
## touching at ~0.7 m, 6 falls).
func in_marking_leap() -> bool:
	return _mark_leap_state == 2 and not is_ragdolled()


## The marking pack (Tuning's "Marking pack"): two bodies off the ground
## going for a mark that meet in the air (PACK_CONTACT_DISTANCE, flat)
## remember it (_pack_contact), and each comes down on the ragdoll once
## it's on the way down, pushed off the other: the ball is contested at the
## top of the leap, the tumble follows. Whoever has the ball keeps their
## feet (pack_ragdoll). Measured contact-and-fall on the way down alone
## almost never fired: contested leapers meet on the way up and drift a few
## centimetres apart by the top (a 600 s all-AI match: 15 airborne
## contests touching at ~0.7 m, 1 fall).
func _try_pack_contact() -> void:
	# 1 = a marking leap or hop just launched, 2 = off the ground in it,
	# back to 0 on landing.
	if _mark_leap_state == 1 and not is_on_floor():
		_mark_leap_state = 2
	elif _mark_leap_state == 2 and is_on_floor():
		_mark_leap_state = 0
		_pack_contact = null
	if not Tuning.PACK_RAGDOLL_IN_MATCHES or not in_marking_leap():
		return
	if _pack_contact == null:
		for other: PlayerController in PlayerRegistry.all():
			if other == self or not is_instance_valid(other) or not other.in_marking_leap():
				continue
			var d := other.global_position - global_position
			d.y = 0.0
			if d.length() < Tuning.PACK_CONTACT_DISTANCE:
				_pack_contact = other
				if other._pack_contact == null:
					other._pack_contact = self
				break
	if _pack_contact != null and velocity.y < 0.0:
		var partner := _pack_contact
		_pack_contact = null
		var away := global_position - partner.global_position if is_instance_valid(partner) else Vector3.ZERO
		if is_instance_valid(partner) and pack_knock(partner) < Tuning.PACK_KEEP_FEET_KNOCK:
			pack_jostle(away)
		else:
			pack_ragdoll(away, partner if is_instance_valid(partner) else null)


## How hard a marking-pack contact knocks this player (m/s-like units),
## from the physics of the meeting, never a roll (RULES_REFERENCE §3):
## the speed the two close at along the line between them, this player's
## share of it by mass (the lighter one takes more), how high off the turf
## they still are (further to fall, less chance to get a foot down), and
## how fast they were travelling themselves (balance). Under
## Tuning.PACK_KEEP_FEET_KNOCK they keep their feet (pack_jostle); over it,
## down they go (pack_ragdoll). 2026-11-26: "the player does not always need
## to hit the ground, some might keep their feet, others might fall over".
func pack_knock(partner: PlayerController) -> float:
	var line := global_position - partner.global_position
	line.y = 0.0
	line = line.normalized() if line.length_squared() > 0.0001 else -global_transform.basis.z
	var flat_mine := Vector3(velocity.x, 0.0, velocity.z)
	var flat_theirs := Vector3(partner.velocity.x, 0.0, partner.velocity.z)
	var closing := maxf((flat_theirs - flat_mine).dot(line), 0.0)
	var share := partner.body_mass / maxf(body_mass + partner.body_mass, 1.0)
	var height := maxf(global_position.y, 0.0)
	return closing * share * 2.0 		+ height * Tuning.PACK_KNOCK_PER_METRE_UP 		+ flat_mine.length() * Tuning.PACK_KNOCK_PER_OWN_SPEED


## A soft marking-pack contact: knocked a step off the line along `push`
## and lands on their feet (the leap or hop clip plays out).
func pack_jostle(push: Vector3) -> void:
	var dir := Vector3(push.x, 0.0, push.z)
	if dir.length_squared() < 0.0001:
		return
	dir = dir.normalized()
	velocity.x += dir.x * Tuning.PACK_JOSTLE_SPEED
	velocity.z += dir.z * Tuning.PACK_JOSTLE_SPEED


## A marking pack's body contact: this player, off the ground in a
## contest, is knocked out of it along `push` (flat, away from whoever they
## met) and comes down on the active ragdoll with the velocity they had,
## the push on top. From _try_pack_contact, and from the animation
## viewer's MARK DELIVERY pack for the bodies still up once the ball is
## decided. False if this rig can't ragdoll, is already down, or has the
## ball: a mark taken is kept.
func pack_ragdoll(push: Vector3, partner: PlayerController) -> bool:
	if is_ragdolled() or is_carrying():
		return false
	var dir := Vector3(push.x, 0.0, push.z)
	dir = dir.normalized() if dir.length_squared() > 0.0001 else -global_transform.basis.z
	return _begin_ragdoll({
		"strength": Tuning.PACK_RAGDOLL_STRENGTH,
		"impulse": (dir + Vector3.UP * Tuning.PACK_RAGDOLL_LIFT).normalized()
			* body_mass * Tuning.PACK_RAGDOLL_PUSH_SPEED,
		"bone": &"Chest",
		"contact_offset": -dir * Tuning.TACKLE_RAGDOLL_CONTACT_SIDE_OFFSET,
		"body_share": Tuning.PACK_RAGDOLL_BODY_SHARE,
		"partner": partner,
		"velocity": velocity,
		"mass_kg": body_mass,
	})


## The bumper's half of a clean ragdoll bump: on at the collision's common
## velocity along the dash and diving after the carrier — the push mostly at
## the chest pitches them forward over their feet (Tuning's "Hit stick"). If
## this rig can't ragdoll they just stay up, as a bump always used to.
func _bump_dive(carrier: PlayerController, direction: Vector3) -> void:
	var along := carrier.velocity.dot(direction)
	var common := (body_mass * Tuning.BUMP_DASH_SPEED + carrier.body_mass * along) \
		/ (body_mass + carrier.body_mass)
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	_begin_ragdoll({
		"strength": Tuning.BUMP_DIVE_STRENGTH,
		"impulse": direction * body_mass * Tuning.BUMP_DIVE_DRIVE,
		"bone": &"Chest",
		"contact_offset": Vector3.ZERO,
		"body_share": Tuning.BUMP_DIVE_BODY_SHARE,
		"partner": carrier,
		"velocity": flat - direction * flat.dot(direction) + direction * maxf(common, 0.0),
		"mass_kg": body_mass,
	})


## The dash ran its full course without ever finding a target — a genuine
## whiff. Overcommitting a hit-stick swing at nobody sends the bumper down
## too, tumbling forward in the direction they were already committed to
## (Action.TACKLED, unchanged — an overextending whiff reads as toppling
## forward past the swing, not backward, so this keeps the default action/
## facing-snap _knockdown() already has), with real extra recovery on top
## of Action.TACKLED's own clip length — see BUMP_MISS_STUN_DURATION's own
## comment on why this is deliberately the single biggest miss penalty in
## the kit. Playtest feedback: this used to keep sliding at the dash's own
## full speed for a good half-second after the miss was already decided
## (_update_locomotion's dash-override branch stops as soon as _bump_dash_
## timer hits zero, but nothing had ever reset the velocity IT had already
## set, so normal locomotion's own braking curve took over from wherever
## that left off) — zeroing horizontal velocity here means the fall starts
## from a dead stop exactly where the whiff happened, not several metres
## further on.
##
## Since 2026-10-30 a human on a 6thbuild rig stumbles on the active ragdoll
## instead (_bump_miss_stumble): carried on by the dash, pitched forward,
## strong enough to keep their feet. The canned fall above is what the
## procedural rig, and any AI, still gets.
func _resolve_bump_miss() -> void:
	if _brain is HumanBrain and _bump_miss_stumble():
		return
	velocity.x = 0.0
	velocity.z = 0.0
	_knockdown(_bump_dash_direction, Tuning.BUMP_MISS_STUN_DURATION)
	_apply_knockdown_hop()


## The whiffed bumper's stumble (Tuning's "Bump miss"): the dash carries the
## body on, a push at the chest pitches it forward, and strong motors with
## most of the weight held up keep it on its feet until the ragdoll hands
## back to locomotion, still standing, after BUMP_MISS_STUMBLE_TIME.
## Returns false when this rig can't ragdoll.
func _bump_miss_stumble() -> bool:
	var direction := _bump_dash_direction
	if not _standing_stumble(direction,
			direction * Tuning.BUMP_DASH_SPEED * Tuning.BUMP_MISS_STUMBLE_CARRY):
		return false
	_stun_timer = maxf(_stun_timer, Tuning.BUMP_MISS_STUMBLE_STUN)
	return true


## The standing stumble (Tuning's "Bump miss"): the body on the ragdoll at
## `moving` (world, m/s), pitched along `direction` at the chest, strong
## motors and the balance assist keeping it on its feet, handed back to
## locomotion still standing after BUMP_MISS_STUMBLE_TIME. The bump's miss,
## a Lunge's whiff, a hip-and-shoulder that rocks the bumper. False when
## this rig can't ragdoll.
func _standing_stumble(direction: Vector3, moving: Vector3) -> bool:
	return _begin_ragdoll({
		"strength": Tuning.BUMP_MISS_STUMBLE_STRENGTH,
		"support": Tuning.BUMP_MISS_STUMBLE_SUPPORT,
		"tilt_from_feet": true,
		"impulse": (direction + Vector3.DOWN * Tuning.BUMP_MISS_STUMBLE_DIP).normalized()
			* body_mass * Tuning.BUMP_MISS_STUMBLE_DRIVE,
		"bone": &"Chest",
		"contact_offset": Vector3.ZERO,
		"body_share": Tuning.BUMP_MISS_STUMBLE_BODY_SHARE,
		"velocity": moving,
		"mass_kg": body_mass,
		"max_time": Tuning.BUMP_MISS_STUMBLE_TIME,
		# Muscles chase the live animation, not the pose at contact
		# (PhysicsRagdoll.track_pose).
		"track": Tuning.STANDING_RAGDOLL_TRACKS,
	})


# ── B on a carrier: the hip-and-shoulder (Tuning's section of that name) ──

## Whether B is this player's hip-and-shoulder rather than the Slide: the
## brain says so (a human's, Tuning.B_BUTTON_BUMP) on a model in
## B_BUTTON_BUMP_MODELS.
func _b_is_bump() -> bool:
	return _brain.tackle_button_bumps() and _animation != null \
		and Tuning.B_BUTTON_BUMP_MODELS.has(_animation.model_key())


## B with a carrier about (from _update_slide_dive, past its press and
## block gates): a burst at him if he's within SHOULDER_BUMP_RANGE and not
## behind. Otherwise the press is left to wait for him.
func _try_shoulder_bump(carrier: PlayerController, pad: HumanBrain) -> void:
	if _bump_cooldown > 0.0 or _bump_dash_timer > 0.0 or is_ragdolled():
		return
	var to_carrier := carrier.global_position - global_position
	to_carrier.y = 0.0
	var dist := to_carrier.length()
	if dist > Tuning.SHOULDER_BUMP_RANGE or dist < 0.0001 \
			or (-global_transform.basis.z).dot(to_carrier / dist) < Tuning.SHOULDER_BUMP_MIN_DOT:
		return
	_shoulder_bump = true
	_shoulder_bump_target = carrier
	_bump_dash_direction = _shoulder_bump_line(carrier)
	_bump_dash_timer = Tuning.SHOULDER_BUMP_DURATION
	_bump_dash_active = true
	_bump_close_in_time = 0.0
	_bump_cooldown = Tuning.SHOULDER_BUMP_COOLDOWN
	_slide_dive_cooldown = maxf(_slide_dive_cooldown, Tuning.SHOULDER_BUMP_COOLDOWN)
	last_bump = {}
	if pad != null:
		pad.spend_tackle_press(&"tackle")


## Which way to burst to meet `carrier`: SHOULDER_BUMP_LEAD of the way from
## him to where the two meet, this body at its pace or the burst's, he on
## his run (the first time |d + v t| = s t; straight at him if they never
## would, and never further ahead than the burst lasts). Led by distance
## over pace instead, a carrier running at the bumper put the point behind
## him and the burst went backwards; led all the way, the bumper crossed a
## sprinter's path and was run into side-on.
func _shoulder_bump_line(carrier: PlayerController) -> Vector3:
	var d := carrier.global_position - global_position
	d.y = 0.0
	var v := Vector3(carrier.velocity.x, 0.0, carrier.velocity.z)
	var pace := maxf(Vector2(velocity.x, velocity.z).length(), Tuning.SHOULDER_BUMP_SPEED)
	var a := v.length_squared() - pace * pace
	var b := 2.0 * d.dot(v)
	var c := d.length_squared()
	var t := 0.0
	if absf(a) < 0.0001:
		t = -c / b if b < 0.0 else 0.0
	else:
		var disc := b * b - 4.0 * a * c
		if disc >= 0.0:
			var root := sqrt(disc)
			var t1 := (-b - root) / (2.0 * a)
			var t2 := (-b + root) / (2.0 * a)
			t = minf(t1, t2) if minf(t1, t2) > 0.0 else maxf(maxf(t1, t2), 0.0)
	var meet := d + v * clampf(t, 0.0, Tuning.SHOULDER_BUMP_DURATION) * Tuning.SHOULDER_BUMP_LEAD
	if meet.length_squared() < 0.0001 or meet.dot(d) <= 0.0:
		meet = d
	return meet.normalized() if meet.length_squared() > 0.0001 else -global_transform.basis.z


## The burst turns with its man at SHOULDER_BUMP_TURN_RATE (it bends, it
## doesn't lock on).
func _steer_shoulder_bump(delta: float) -> void:
	var target := _shoulder_bump_target
	if not is_instance_valid(target) or not target.is_carrying():
		return
	var want := _shoulder_bump_line(target)
	var step := deg_to_rad(Tuning.SHOULDER_BUMP_TURN_RATE) * delta
	var angle := _bump_dash_direction.signed_angle_to(want, Vector3.UP)
	_bump_dash_direction = _bump_dash_direction.rotated(Vector3.UP,
		clampf(angle, -step, step)).normalized()


## The burst's locomotion: the run's velocity built toward the burst line at
## SHOULDER_BUMP_ACCEL, up to SHOULDER_BUMP_SPEED or the run's own pace if
## faster. Speed and heading are read off the result, as locomotion does.
func _shoulder_bump_run(delta: float) -> void:
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	var top := maxf(Tuning.SHOULDER_BUMP_SPEED, minf(flat.length(), Tuning.SPRINT_SPEED))
	flat = flat.move_toward(_bump_dash_direction * top, Tuning.SHOULDER_BUMP_ACCEL * delta)
	velocity.x = flat.x
	velocity.z = flat.z
	_speed = flat.length()
	if _speed > Tuning.PIVOT_SPEED_THRESHOLD:
		_heading = flat / _speed


## One frame of the burst, after this frame's move: the hit once its man is
## within SHOULDER_BUMP_REACH (unless his juke has cleared the line), a foul
## on a protected carrier or on one who's just got rid of it (the hit
## stick's rules), the miss when the clock runs out.
func _step_shoulder_bump() -> void:
	if is_ragdolled() or _stun_timer > 0.0 or is_carrying():
		_end_shoulder_bump()
		return
	var target := _shoulder_bump_target
	if is_instance_valid(target) and target.is_carrying() and not target.is_ragdolled() \
			and _flat_distance_to(target) <= Tuning.SHOULDER_BUMP_REACH \
			and not target.evade_slips(self):
		if target.is_protected():
			_commit_foul(target, &"bump")
		else:
			_resolve_shoulder_bump(target)
		_end_shoulder_bump()
		return
	var fouled := _foul_target(Tuning.SHOULDER_BUMP_REACH)
	if fouled != null and not fouled.is_carrying():
		_commit_foul(fouled, &"bump")
		_end_shoulder_bump()
		return
	if _bump_dash_timer <= 0.0:
		last_bump = {"missed": true}
		_stun_timer = maxf(_stun_timer, Tuning.SHOULDER_BUMP_MISS_STUN)
		_stun_brake = Tuning.COMMITTED_STUN_BRAKE
		_end_shoulder_bump()


func _end_shoulder_bump() -> void:
	_shoulder_bump = false
	_shoulder_bump_target = null
	_bump_dash_active = false
	_bump_dash_timer = 0.0


## The hip-and-shoulder landing on `target` (Tuning's "B on a carrier"):
## momentum traded along the line between them with
## SHOULDER_BUMP_RESTITUTION, then each body's outcome off the contact's
## numbers. Hits with this tick's velocity before the slide (_pre_slide):
## the capsules may already have touched.
func _resolve_shoulder_bump(target: PlayerController) -> void:
	var mine := Vector3(_pre_slide.x, 0.0, _pre_slide.z)
	var theirs := Vector3(target.velocity.x, 0.0, target.velocity.z)
	var hit := TackleBalance.resolve(global_position, mine, body_mass,
		target.global_position, theirs, target.body_mass, 0.0, -target.global_transform.basis.z)
	var line: Vector3 = hit.direction
	var closing := maxf((mine - theirs).dot(line), 0.0)
	var impulse := (1.0 + Tuning.SHOULDER_BUMP_RESTITUTION) * closing \
		* body_mass * target.body_mass / maxf(body_mass + target.body_mass, 1.0)
	var mine_after := mine - line * impulse / maxf(body_mass, 1.0)
	var their_change := line * impulse / maxf(target.body_mass, 1.0)
	var b := float(hit.b)
	var drive := float(hit.drive)
	var won := drive >= 0.0
	var b_bumper := TackleBalance.balance_loss(closing, float(hit.approach_angle),
		target.body_mass / maxf(body_mass, 1.0)) * (Tuning.SHOULDER_BUMP_BRACE if won else 1.0)

	var carrier_outcome := &"moved"
	if target.is_carrying() and b >= Tuning.SHOULDER_BUMP_FLOOR_B \
			and drive >= Tuning.SHOULDER_BUMP_FLOOR_DRIVE:
		carrier_outcome = &"floored"
		var ball := target.carried_ball()
		target.drop_ball()
		if not target._shoulder_bump_fall(self, line, theirs + their_change):
			target._knockdown(line, Tuning.BUMP_KNOCKDOWN_STUN_DURATION,
				Tuning.Action.KNOCKED_BACK, false)
			target._apply_knockdown_hop()
		if is_instance_valid(ball):
			ball.apply_central_impulse(line * Tuning.BUMP_SPILL_SPEED * ball.mass)
	else:
		target.absorb_contact(their_change)
		target.take_knock(their_change, b,
			(-target.global_transform.basis.z).dot(-line) >= Tuning.BODY_CONTACT_HANDS_DOT,
			theirs, -line, self)
		if b >= Tuning.SHOULDER_BUMP_RATTLE_B:
			carrier_outcome = &"rattled"
			target._stun_timer = maxf(target._stun_timer, Tuning.SHOULDER_BUMP_RATTLE_STUN * b)

	var bumper_outcome := &"ran"
	var falling := mine_after.normalized() if mine_after.length() > Tuning.PIVOT_SPEED_THRESHOLD \
		else line
	# Down only off a collision he clearly lost, as the carrier's only off
	# one the bumper clearly won; about even, a hard one rocks them both.
	if b_bumper >= Tuning.SHOULDER_BUMP_BUMPER_FALL_B \
			and drive <= -Tuning.SHOULDER_BUMP_FLOOR_DRIVE:
		bumper_outcome = &"fell"
		if not _begin_ragdoll({
			"strength": Tuning.BUMP_DIVE_STRENGTH,
			"impulse": falling * body_mass * Tuning.SHOULDER_BUMP_FALL_PUSH,
			"bone": &"Chest",
			"contact_offset": Vector3.ZERO,
			"body_share": Tuning.BUMP_DIVE_BODY_SHARE,
			"partner": target,
			"velocity": mine_after,
			"mass_kg": body_mass,
		}):
			_knockdown(falling, Tuning.BUMP_KNOCKDOWN_STUN_DURATION)
	elif b_bumper >= Tuning.SHOULDER_BUMP_BUMPER_STUMBLE_B \
			and _standing_stumble(falling, mine_after):
		bumper_outcome = &"stumbled"
		_stun_timer = maxf(_stun_timer, Tuning.SHOULDER_BUMP_STUMBLE_STUN)
	else:
		# On his feet and running: along the line he keeps what's still
		# going forward, and a bounce back off the man is a step (as his run
		# it would turn him round).
		var along := mine_after.dot(line)
		var run := mine_after - line * along + line * maxf(along, 0.0)
		velocity.x = run.x
		velocity.z = run.z
		if along < 0.0:
			on_recovery_step(line * along)
		take_knock(mine_after - mine, b_bumper, true, mine, line, target, false)
		_lunge_tap_cooldown = maxf(_lunge_tap_cooldown, Tuning.SHOULDER_BUMP_RECOVER)
		_slide_dive_cooldown = maxf(_slide_dive_cooldown, Tuning.SHOULDER_BUMP_RECOVER)
	last_bump = {"carrier": carrier_outcome, "bumper": bumper_outcome, "b": b,
		"b_bumper": b_bumper, "drive": drive, "closing": closing,
		"into": mine.dot(line), "theirs_into": -theirs.dot(line), "speed": mine.length()}
	bump_landed.emit(self, target, carrier_outcome == &"floored")


## The carrier's half of a hip-and-shoulder that floors him: on the ragdoll
## at `moving` (his velocity after the hit), thrown along `direction` at the
## chest by SHOULDER_BUMP_FALL_PUSH and lifted off the turf, the hit stick's
## throw at a bump's size. False when this rig can't ragdoll.
func _shoulder_bump_fall(by: PlayerController, direction: Vector3, moving: Vector3) -> bool:
	return _begin_ragdoll({
		"strength": Tuning.BUMP_RAGDOLL_STRENGTH,
		"impulse": (direction + Vector3.UP * Tuning.BUMP_RAGDOLL_LIFT).normalized()
			* body_mass * Tuning.SHOULDER_BUMP_FALL_PUSH,
		"bone": &"Chest",
		"contact_offset": -direction * Tuning.TACKLE_RAGDOLL_CONTACT_SIDE_OFFSET,
		"body_share": Tuning.BUMP_RAGDOLL_BODY_SHARE,
		"partner": by,
		"velocity": moving,
		"mass_kg": body_mass,
	})


## The vertical half of "add a bit of gravity" (playtest feedback on the
## bump rework — an all-horizontal slide read as floaty). A small upward
## pop, then real gravity pulls it back down over BUMP_KNOCKDOWN_HOP_
## DURATION (see _knockdown_hop_timer's own doc comment for why the
## floor-snap bite in _physics_process has to be suspended for this to
## actually arc rather than being cancelled the next frame). Scoped to
## bump's two knockdown call sites only — tackle's own knockdown feel
## wasn't part of this report.
func _apply_knockdown_hop() -> void:
	velocity.y = Tuning.BUMP_KNOCKDOWN_HOP_SPEED
	_knockdown_hop_timer = Tuning.BUMP_KNOCKDOWN_HOP_DURATION


## Stand-the-mark (RULES_REFERENCE.md's MARK_STAND_MIN_DISTANCE entry): a
## legal mark obliges the nearest opponent — no player-marking assignment
## exists in this project, so "nearest at the moment of the mark" stands in
## for "whoever the umpire would call the mark against" — to hold their
## ground until this player disposes. Scoped to marks only, not free kicks/
## kick-ins: those already reuse _protected_timer for the taker's own
## immunity, but the broader "every other opponent retreats 10m" rule is a
## separate, bigger piece of work left for when
## the rest of the free-kick/set-shot apparatus gets built.
## Free kicks now get a man on the mark too (6X): FullGame's
## _award_possession_at calls apply_stand_the_mark() with the free's spot.
func _apply_stand_the_mark(spot := Vector3.INF) -> void:
	var opponent := _nearest_opponent()
	if opponent == null:
		return
	# The mark itself is where this player is standing right now (the catch
	# spot, captured before _begin_mark_retreat() walks them back off it),
	# or the free kick's spot when one is passed. 6X (playtest 2026-11-11):
	# the man on the mark goes onto the EXACT spot, not "close but a little
	# off", so MARK_STAND_GOAL_SIDE_OFFSET is now 0. He can't overlap the
	# taker: he jogs in under move_and_slide, so the taker's capsule holds
	# him off until the walk-back clears it, and only then does the
	# MARK_STAND_ARRIVE_RADIUS snap put him dead on it. He faces whoever has
	# the ball (stand_the_mark's face_target), the line of the mark only as
	# a fallback.
	var mark := global_position if not spot.is_finite() else spot
	var line := line_of_the_mark(mark)
	var mark_spot := mark - line * Tuning.MARK_STAND_GOAL_SIDE_OFFSET
	mark_spot.y = 0.0
	opponent.stand_the_mark(Tuning.MARK_HOLD_DURATION, mark_spot, line, self)
	if opponent not in _frozen_opponents:
		_frozen_opponents.append(opponent)


## The general "get back 10 metres" rule (Tuning.FREE_KICK_RETREAT_
## DISTANCE) — every opponent within range of THIS player's current
## position, not just the one _apply_stand_the_mark() names. Called from
## grant_protection() itself so all four moments that grant it (a legal
## mark, a protected kick-in, a holding-the-ball free kick, an out-on-the-
## full free kick) get the same retreat for free, with nothing extra
## needed at any of those call sites.
func _apply_retreat_freeze(duration: float) -> void:
	if Tuning.PROTECTED_ZONE:
		return   # the zone (_apply_protected_zone) replaces the freeze
	for other in SpatialQuery.opponents_within(self, Tuning.FREE_KICK_RETREAT_DISTANCE):
		other.stand_the_mark(duration)
		if other not in _frozen_opponents:
			_frozen_opponents.append(other)


## Public entry for free kicks (6X): the nearest opponent stands the mark
## on `spot`, the free's exact spot (the tackle, the holding-the-ball call),
## the way a legal mark already gets one. Call after grant_protection().
func apply_stand_the_mark(spot: Vector3) -> void:
	_apply_stand_the_mark(spot)


func _release_frozen_opponents() -> void:
	for opponent in _frozen_opponents:
		if is_instance_valid(opponent):
			opponent.release_stand_the_mark()
	_frozen_opponents.clear()


## Shared "closest player matching a filter" search behind every tackle/
## smother/bump/stand-the-mark lookup — one place to change if the filter
## itself ever needs to (e.g. excluding stunned players), instead of six
## separately-maintained copies of the same loop.
## `max_dist` is INF for callers that want the nearest regardless of range
## and apply their own distance test afterward (e.g. tackle lunge's wider
## commit range vs. the standing tackle radius). Thin wrapper over
## SpatialQuery (which iterates PlayerRegistry, not a group scan).
func _nearest_player(max_dist: float, predicate: Callable) -> PlayerController:
	return SpatialQuery.nearest_where(global_position, self, max_dist, predicate)


func _nearest_opponent() -> PlayerController:
	return SpatialQuery.nearest_opponent(self)


func _nearest_opposing_carrier() -> PlayerController:
	return SpatialQuery.nearest_opposing_carrier(self)


## B with no carrier to tackle (Tuning's "B off the ball: the contest
## bump"): a nudge on an opponent alongside, or a hip-and-shoulder on one
## coming at you, if the ball's loose, in the air or a teammate's and within
## CONTEST_BUMP_BALL_RADIUS of them. Returns whether one went. Human only.
func _try_contest_bump() -> bool:
	if not _brain is HumanBrain or _bump_cooldown > 0.0 or _bump_dash_timer > 0.0 			or is_ragdolled():
		return false
	var ball := _live_ball()
	if ball == null:
		return false
	var holder := ball.holder() as PlayerController
	if ball.is_held and (holder == null or holder.team != team):
		return false
	var facing := -global_transform.basis.z
	var target := _nearest_player(Tuning.CONTEST_BUMP_RANGE, func(other: PlayerController) -> bool:
		if other.team == team or other.is_carrying() or other.is_ragdolled():
			return false
		var to_other := other.global_position - global_position
		to_other.y = 0.0
		if to_other.length_squared() < 0.0001 				or facing.dot(to_other.normalized()) < Tuning.CONTEST_BUMP_FACING_DOT:
			return false
		var to_ball := ball.global_position - other.global_position
		to_ball.y = 0.0
		return to_ball.length() <= Tuning.CONTEST_BUMP_BALL_RADIUS)
	if target == null:
		return false
	var to_target := target.global_position - global_position
	to_target.y = 0.0
	var direction := to_target.normalized()
	var closing := Vector3(velocity.x - target.velocity.x, 0.0, velocity.z - target.velocity.z).dot(direction)
	_bump_cooldown = Tuning.CONTEST_BUMP_COOLDOWN
	_slide_dive_cooldown = maxf(_slide_dive_cooldown, Tuning.CONTEST_BUMP_COOLDOWN)
	if closing >= Tuning.CONTEST_BUMP_HEAD_ON_SPEED:
		_bump_dash_direction = direction
		_bump_dash_timer = Tuning.CONTEST_BUMP_DASH_DURATION
		_bump_dash_active = true
		_bump_close_in_time = 0.0
		_contest_bump_target = target
	else:
		_contest_nudge(target, direction)
	return true


## Shoulder to shoulder: a push along the line between them on top of the
## opponent's own run, so they're moved off it rather than stopped dead, and
## a share of it back on the bumper by mass. Not a knockdown.
func _contest_nudge(target: PlayerController, direction: Vector3) -> void:
	var theirs := Vector3(target.velocity.x, 0.0, target.velocity.z)
	target.receive_bump(theirs + direction * Tuning.CONTEST_BUMP_NUDGE_SPEED,
		Tuning.CONTEST_BUMP_NUDGE_STUN, self)
	var mine := Vector3(velocity.x, 0.0, velocity.z)
	_knockback = mine - direction * Tuning.CONTEST_BUMP_NUDGE_SPEED 		* Tuning.CONTEST_BUMP_NUDGE_RECOIL * target.body_mass / body_mass
	take_knock(_knockback - mine, TackleBalance.balance_loss((_knockback - mine).length(), 0.0,
		target.body_mass / maxf(body_mass, 1.0)), true)
	bump_landed.emit(self, target, false)


## A hip-and-shoulder's dash, one frame after this frame's move: drives in
## the last bit like the hit stick (_bump_closing_in) and hits, or lets go
## when the clock runs out. A miss costs nothing more than the cooldown: it
## was a brace, not the hit stick's full dive.
func _step_contest_bump() -> void:
	var target := _contest_bump_target
	if not is_instance_valid(target) or target.is_ragdolled() or is_ragdolled() 			or target.is_carrying():
		_end_contest_bump()
		return
	if _bump_reaches(target):
		if _bump_closing_in(target):
			return
		_resolve_contest_hit(target)
		_end_contest_bump()
	elif _bump_dash_timer <= 0.0:
		_end_contest_bump()


func _end_contest_bump() -> void:
	_contest_bump_target = null
	_bump_dash_active = false
	_bump_dash_timer = 0.0


## The hip-and-shoulder connecting. Timed like the hit stick
## (BUMP_APPROACH_DOT_MIN): one running onto it goes down on the ragdoll,
## thrown along the hit ("half them"), or the canned knock-back fall on a
## rig that can't ragdoll; a glancing one is knocked back on their feet.
## The bumper braces and stays up, taking a little of it back.
func _resolve_contest_hit(target: PlayerController) -> void:
	var to_target := target.global_position - global_position
	to_target.y = 0.0
	var theirs := Vector3(target.velocity.x, 0.0, target.velocity.z)
	var onto := 0.0
	if theirs.length_squared() > 0.01 and to_target.length_squared() > 0.0001:
		onto = theirs.normalized().dot(-to_target.normalized())
	var clean := onto >= Tuning.BUMP_APPROACH_DOT_MIN
	if clean:
		if not target._bump_ragdoll(self, _bump_dash_direction):
			target._knockdown(_bump_dash_direction, Tuning.BUMP_KNOCKDOWN_STUN_DURATION,
				Tuning.Action.KNOCKED_BACK, false)
			target._apply_knockdown_hop()
	else:
		target.receive_bump(_knock_direction(target) * Tuning.BUMP_KNOCKBACK_SPEED,
			Tuning.BUMP_STUN_DURATION, self)
	_knockback = -_bump_dash_direction * Tuning.CONTEST_BUMP_NUDGE_SPEED * Tuning.CONTEST_BUMP_NUDGE_RECOIL
	bump_landed.emit(self, target, clean)


## Called on the bumped player, by the bumper, on every connect (clean or
## mistimed) — a knockback that overrides normal movement until it decays
## (see _update_locomotion) plus a stun. Never strips the ball, distinct
## from a tackle (real Aussie Rules: dispossession is a tackle's job) — the ball
## stays carried even through a clean connect's full knockdown. A clean
## connect layers _knockdown() on top of this from _resolve_bump_contact
## (the carrier goes all the way down, not just knocked off balance); this
## function by itself only ever does the physics side.
## Which way a bump dash knocks `target` back on their feet: along the line
## from this body into theirs, plus as much of the dash across that line as
## friction carries (contact_change), not straight along the dash. Square
## on, the two are the same; clipping their side, they go away from the
## bumper rather than along the bumper's run.
func _knock_direction(target: PlayerController) -> Vector3:
	var normal := target.global_position - global_position
	normal.y = 0.0
	if normal.length_squared() < 0.0001:
		return _bump_dash_direction
	var change := contact_change(_bump_dash_direction, normal.normalized())
	return change.normalized() if change.length_squared() > 0.0001 else normal.normalized()


func receive_bump(impulse: Vector3, stun_duration: float, _by: PlayerController) -> void:
	# The stagger: the torso takes the change in velocity, not the run a
	# contest nudge carries on with (take_knock). A glancing bump is a hard
	# knock: b from the tackle formula at that change of speed, square on.
	var change := Vector3(impulse.x - velocity.x, 0.0, impulse.z - velocity.z)
	var toward := Vector3.ZERO
	if is_instance_valid(_by):
		toward = _by.global_position - global_position
		toward.y = 0.0
		toward = toward.normalized() if toward.length_squared() > 0.0001 else Vector3.ZERO
	take_knock(change, TackleBalance.balance_loss(change.length(), 0.0, 1.0), false, Vector3.INF, toward)
	_knockback = Vector3(impulse.x, 0.0, impulse.z)
	_stun_timer = maxf(_stun_timer, stun_duration)


# ── Marking ──────────────────────────────────────────────────────────
# Design brief priority 2: a three-tier contextual catch, resolved by a
# reach-radius/timing test against the ball's live position rather than a
# probability roll (RULES_REFERENCE.md §3, same physical-not-scripted
# stance tackling already follows). Safe (A, held) plants and waits for the
# ball to arrive; Running (X, tapped) snap-grabs at pace with a tighter
# margin; Aggressive (Y, tapped) commits to a real jump. The same A button
# becomes a ground pickup once the ball isn't airborne — the brief's "ball
# state + player state + proximity + input, not just the button" framing.

## Every condition that makes a mark attempt a non-starter regardless of
## ball state — shared between _update_marking (the real resolution path)
## and live_mark_prompt (the UI hint) so the two can't silently disagree
## about when a mark is actually live. They used to: live_mark_prompt had
## its own, incomplete copy of this that never checked _gather_cooldown
## (0.45s "before you can regather your own kick," set on every disposal —
## see _dispose()), so the badge/ring briefly read as live for a player
## standing right where they just kicked from, before the ball had gone
## anywhere. _update_marking already enforced this correctly; the prompt
## just wasn't asking the same question.
##
## `ball` is optional (live_mark_prompt/_update_marking both already have
## it in hand) so this extends beyond the flat GATHER_COOLDOWN timer: user
## report — "I still see the flash on kick, it happens half a second after
## I've kicked it" — GATHER_COOLDOWN alone only guarantees the block lifts
## after a fixed 0.45s, with no guarantee the ball has actually gone
## anywhere by then (a short or blocked kick can still be sitting well
## inside every tier's reach at that exact instant). This project only
## ever has one ball in play, and Ball.last_disposer() tracks who most
## recently launched it — so while it's still this same player's own
## disposal *and* it hasn't covered Tuning.MARK_SELF_CLEAR_DISTANCE yet,
## the block holds regardless of how much time has passed. A teammate (or
## the coach, in a training drill) is a different `last_disposer()`, so
## this never blocks a genuine incoming ball from someone else.
func _mark_attempt_blocked(ball: Ball = null) -> bool:
	if is_carrying() or _stun_timer > 0.0 or _action != Tuning.Action.NONE:
		return true
	# The umpire's throw-up is hit, not caught: the two ruckmen tap it
	# (_update_ruck_contest) and everyone else waits for the tap. Found when
	# Safe's reach and hop grew (2026-10-30): an AI ruckman holding A under
	# the toss took it before the hit-out, and the stoppage looped.
	if _is_ruck_contestant or ruck_contest_locked():
		return true
	if _gather_cooldown > 0.0:
		return true
	if is_instance_valid(ball) and ball.last_disposer() == self \
			and ball.distance_since_launch() < Tuning.MARK_SELF_CLEAR_DISTANCE:
		return true
	return false


func _update_marking(delta: float) -> void:
	# A fist's leap (6Y) is an action, which blocks every mark attempt
	# below, so its reach is checked here first, every frame of the swing.
	if _fisting and not _fist_landed and _action == Tuning.Action.HIT_OUT \
			and _action_elapsed < Tuning.action_contact_time(Tuning.Action.HIT_OUT):
		_fist_reach_check()
	# A held Safe mark gets one hop (_maybe_safe_mark_jump); the next hold
	# can have another once this one has ended and the feet are down.
	if not _mark_readying and is_on_floor():
		_mark_safe_jumped = false
	var ball := _live_ball()
	if _mark_attempt_blocked(ball):
		_mark_readying = false
		_running_mark_window = 0.0
		return

	if not is_instance_valid(ball) or ball.is_held:
		_mark_readying = false
		_running_mark_window = 0.0
		return

	if ball.is_airborne():
		if _try_fist(ball):
			return
		_try_spoil(ball)
		_update_aerial_contest(ball, delta)
	else:
		# The one Safe-miss detection point: this player was genuinely
		# holding (readying) a Safe attempt and the ball has now touched
		# down uncaught — a real drop, worth the same feedback trio a
		# failed Running/Aggressive attempt gets. Deliberately scoped to
		# just this common case, not every theoretical way a held Safe
		# attempt can end (stunned mid-hold, an opponent beats them to a
		# loose ball first) — those stay silent, same as they already are
		# today, rather than chasing every exit path for a tier whose whole
		# point is staying simple.
		if _mark_readying and _brain is HumanBrain:
			InputManager.rumble(Tuning.RUMBLE_MARK_MISS)
			mark_missed.emit(Tuning.Action.MARK_SAFE)
			_begin(Tuning.Action.MARK_SAFE_MISS)
			_mark_readying = false
			return   # whiff reaction owns this frame — don't also attempt a ground pickup under it
		_mark_readying = false
		_running_mark_window = 0.0
		_update_ground_pickup(ball, delta)


## Punch/Spoil (LT tap, not carrying, near an aerial contest): knocks a
## contestable ball off its line rather than controlling it. No target
## player to name — physically deflecting the ball is enough on its own to
## spoil whoever else was about to mark it, since their own reach test
## (_ball_in_catch_reach) reads the ball's real position/velocity, which
## this has just changed. wants_spoil() is already edge-triggered (one tap,
## one attempt); the cooldown on top of that is what stops a volley of fast
## repeat taps from re-punching the same ball again a few frames later,
## faster than a real swing could reset.
func _try_spoil(ball: Ball) -> void:
	if _spoil_cooldown > 0.0 or not _brain.wants_spoil():
		return
	if ball.global_position.distance_to(_carry_point.global_position) > Tuning.SPOIL_RADIUS:
		return
	_spoil_cooldown = Tuning.SPOIL_COOLDOWN
	var away := ball.global_position - global_position
	away.y = 0.4   # a real punch knocks it up and away, not flat along the ground
	away = away.normalized() if away.length_squared() > 0.0001 else Vector3.UP
	ball.knock(away * Tuning.SPOIL_IMPULSE_SPEED * ball.mass)


## Safe branch splits on brain type — a HumanBrain gets the graded timing
## treatment (press rumble on the rising edge of the hold, reach narrowed
## by how well the hold's timing lines up — see mark_timing_offset), an
## AIBrain gets the exact original unconditional-reach check, byte for
## byte. Deliberate, not an oversight: AI marking is a documented, minimal
## stub that this feature isn't meant to touch, and
## AI never taps Running/Aggressive by default (AIBrain only does behind
## Tuning.AI_MARK_USE_CUE_MODEL, off — and those two tiers are graded the
## same for every brain anyway), so only Safe needs the split.
func _update_aerial_contest(ball: Ball, delta: float) -> void:
	if _brain.wants_mark_safe():
		_running_mark_window = 0.0
		var offset := mark_timing_offset(ball, Tuning.Action.MARK_SAFE)
		_mark_safe_planted = offset > -Tuning.MARK_SAFE_PLANT_TIME \
			and offset < Tuning.MARK_TIMING_PAST_PEAK_OFFSET
		if _brain is HumanBrain:
			# _mark_readying still holds *last* frame's value here — reading
			# it before the unconditional assignment below is what makes
			# this a rising-edge check with no extra state of its own.
			if not _mark_readying:
				InputManager.rumble(Tuning.RUMBLE_MARK_PRESS)
			_mark_readying = true
			var mult := _timing_reach_mult(offset, Tuning.MARK_SAFE_IDEAL_WINDOW, Tuning.MARK_SAFE_OK_WINDOW)
			if mult > 0.0 and _ball_in_catch_reach(ball, Tuning.MARK_SAFE_REACH_SCALE * mult) \
					and _wins_mark_contest(ball, Tuning.Action.MARK_SAFE):
				_complete_mark(ball, Tuning.Action.MARK_SAFE)
				return
		else:
			_mark_readying = true
			if _ball_in_catch_reach(ball, Tuning.MARK_SAFE_REACH_SCALE) \
					and _wins_mark_contest(ball, Tuning.Action.MARK_SAFE):
				_complete_mark(ball, Tuning.Action.MARK_SAFE)
				return
		if _maybe_safe_mark_dive(ball):
			return
		_maybe_safe_mark_jump(ball)
		return
	_mark_readying = false

	# The window is checked before the brain: a live tap mustn't consume (and
	# lose) the next buffered press.
	if _running_mark_window > 0.0 or _brain.wants_mark_running():
		_attempt_running_mark(ball, delta)
		return

	# Gate on distance/flight-distance *before* consulting the brain —
	# consume_buffered_press() (what wants_mark_aggressive() calls under the
	# hood) erases the buffered press the instant it's read, per its own
	# doc comment: "callers must only call this at the point they are
	# actually about to act on it." With the brain check first (short-
	# circuit `and`), a press read on a frame where the ball was still a
	# hair outside MARK_CONTEST_RANGE or MIN_FLIGHT_DISTANCE got silently
	# eaten — _begin_aggressive_mark() never fired, but the buffer was
	# already gone, so a later frame (ball now genuinely in range) saw
	# nothing left to consume. That reads to the player as "I timed it
	# right and nothing happened" — issue 2's exact symptom, since the ring
	# cue's own "press now" instant is timed off mark_timing_offset() (see
	# MarkPrompt._press_target_offset), not off this distance gate, so the
	# two can legitimately disagree by a frame or two on a fast/steep
	# delivery. Checking the gates first means a press that arrives early
	# stays buffered (Tuning.INPUT_BUFFER_WINDOW) until the ball is
	# actually in range, instead of being thrown away.
	if ball.global_position.distance_to(_carry_point.global_position) <= Tuning.MARK_CONTEST_RANGE \
			and ball.distance_since_launch() >= Tuning.MARK_AGGRESSIVE_MIN_FLIGHT_DISTANCE \
			and _brain.wants_mark_aggressive():
		_begin_aggressive_mark()


## A Running tap puts the hands out for Tuning.MARK_RUNNING_CATCH_WINDOW,
## and every physics frame of that the ball is tested against the hands'
## reach; the first frame in reach is the catch, the same way an
## Aggressive leap is graded across the top of its jump. It used to be the
## tap's frame alone (playtest 2026-10-30: "X marks are hard to trigger"):
## a ball at 15 m/s spends about a tenth of a second inside an arm's reach,
## so a tap a few frames early whiffed outright. A window that closes with
## nothing caught is a miss; one that closes with the ball outside
## MARK_CONTEST_RANGE is treated as no attempt at all (silent) rather than
## a graded miss — the range gate is the same "is this even live" test
## _update_aerial_contest's own Aggressive branch already uses.
func _attempt_running_mark(ball: Ball, delta: float) -> void:
	if _running_mark_window <= 0.0:
		_running_mark_window = Tuning.MARK_RUNNING_CATCH_WINDOW
	var mult := _timing_reach_mult(mark_timing_offset(ball, Tuning.Action.MARK_RUNNING),
		Tuning.MARK_RUNNING_IDEAL_WINDOW, Tuning.MARK_RUNNING_OK_WINDOW)
	if mult > 0.0 and _ball_in_catch_reach(ball, Tuning.MARK_RUNNING_REACH_SCALE * mult) \
			and _wins_mark_contest(ball, Tuning.Action.MARK_RUNNING):
		_running_mark_window = 0.0
		_complete_mark(ball, Tuning.Action.MARK_RUNNING)
		return
	_running_mark_window -= delta
	if _running_mark_window > 0.0:
		return
	_running_mark_window = 0.0
	if ball.global_position.distance_to(_carry_point.global_position) <= Tuning.MARK_CONTEST_RANGE:
		if _brain is HumanBrain:
			InputManager.rumble(Tuning.RUMBLE_MARK_MISS)
		mark_missed.emit(Tuning.Action.MARK_RUNNING)
		_begin(Tuning.Action.MARK_RUNNING_MISS)


## A — the hands-up hop (playtest 2026-10-30: "A should jump when it needs
## to"). Safe is the high-percentage mark: a chest mark, or a small jump
## when the ball will go over the hands. Each frame of a held Safe mark
## that hasn't caught yet, the ball's flight is run forward against the
## hands (carried on at the body's ground velocity, gravity only, like
## PlayerAnimation._flight_crossing) to where it passes over them. If that
## pass is above the hands, out of standing reach but inside it with the
## hop's lift, the player hops so the top of the hop meets the ball. Then
## the ordinary Safe reach test catches it, from the hands where they
## really are. A ball too high even for that is Y's (the big leap). One
## hop per hold; nothing is rolled, the hop just moves the hands.
func _maybe_safe_mark_jump(ball: Ball) -> void:
	if _mark_safe_jumped or _pending_jump_speed > 0.0 or not is_on_floor():
		return
	const STEP := 1.0 / 60.0
	var reach := Tuning.MARK_CATCH_RADIUS * Tuning.MARK_SAFE_REACH_SCALE + Tuning.MARK_ASSIST_RADIUS_BONUS
	var jump_speed := Tuning.jump_speed(Tuning.MARK_SAFE_JUMP_SPEED, jump_scale)
	var rise := jump_speed / Tuning.GRAVITY
	var rel := ball.global_position - _catch_point.global_position
	var rel_velocity := ball.linear_velocity - Vector3(velocity.x, 0.0, velocity.z)
	var pass_rel := rel
	var pass_time := 0.0
	var pass_flat := Vector2(rel.x, rel.z).length()
	var t := 0.0
	while t < Tuning.MARK_SAFE_JUMP_LOOKAHEAD:
		rel_velocity.y -= Tuning.GRAVITY * STEP
		rel += rel_velocity * STEP
		t += STEP
		var flat := Vector2(rel.x, rel.z).length()
		if flat >= pass_flat:
			break
		pass_flat = flat
		pass_rel = rel
		pass_time = t
	if pass_rel.y <= 0.0 or pass_rel.length() <= reach:
		return   # at or under the hands, or a chest mark: no hop
	if pass_time > rise:
		return   # not yet: hop so the top of it meets the ball
	var lift := jump_speed * pass_time - 0.5 * Tuning.GRAVITY * pass_time * pass_time
	if Vector3(pass_rel.x, pass_rel.y - lift, pass_rel.z).length() > reach:
		return
	_mark_safe_jumped = true
	_pending_jump_speed = jump_speed
	_mark_leap_state = 1


## A — the dive (2026-12-22: "if the ball is just out of reach and my player
## needs to dive it should dive out to take it"). The ball's flight is run
## forward against where the body stands (gravity only, like the hop's look-
## ahead); if it comes closest between MARK_DIVE_MIN_DISTANCE and _MAX_DISTANCE
## away, at a catchable height, and out of the standing hands' reach, with
## MARK_DIVE_MIN_LEAD to MARK_DIVE_LEAD seconds to go, he goes: a launch along
## the line to that point at the speed that gets the stretched hands there on
## time. Returns whether it dived. Human only, one every MARK_DIVE_COOLDOWN.
func _maybe_safe_mark_dive(ball: Ball) -> bool:
	if not Tuning.MARK_DIVE_ENABLED or not (_brain is HumanBrain):
		return false
	if _mark_dive_cooldown > 0.0 or _mark_safe_jumped or _pending_jump_speed > 0.0 \
			or not is_on_floor() or not ball.is_kick_flight():
		return false
	var plan := _safe_mark_dive_plan(ball)
	if plan.is_empty():
		return false
	_begin_safe_mark_dive(plan)
	return true


## Where and how to dive for `ball`, or {} if it isn't a dive: "dir" (flat unit
## vector), "speed", "slide" (seconds the slide lasts), "time" (seconds until
## the ball is there) and "point".
func _safe_mark_dive_plan(ball: Ball) -> Dictionary:
	const STEP := 1.0 / 60.0
	var feet := global_position
	var pos := ball.global_position
	var vel := ball.linear_velocity
	var best_d := INF
	var best_t := 0.0
	var best_pos := pos
	var t := 0.0
	while t < Tuning.MARK_DIVE_LOOKAHEAD:
		vel.y -= Tuning.GRAVITY * STEP
		pos += vel * STEP
		t += STEP
		var d := Vector2(pos.x - feet.x, pos.z - feet.z).length()
		if d < best_d:
			best_d = d
			best_t = t
			best_pos = pos
		elif d > best_d + 0.5:
			break   # past the closest approach and leaving
		if pos.y < feet.y + 0.1:
			break   # on the ground
	if best_t < Tuning.MARK_DIVE_MIN_LEAD or best_t > Tuning.MARK_DIVE_LEAD:
		return {}
	if best_d < Tuning.MARK_DIVE_MIN_DISTANCE or best_d > Tuning.MARK_DIVE_MAX_DISTANCE:
		return {}
	var height := best_pos.y - feet.y
	if height < Tuning.MARK_DIVE_MIN_HEIGHT or height > Tuning.MARK_DIVE_MAX_HEIGHT:
		return {}
	# Within the standing hands' reach it's an ordinary catch (or the hop's).
	var reach := Tuning.MARK_CATCH_RADIUS * Tuning.MARK_SAFE_REACH_SCALE + Tuning.MARK_ASSIST_RADIUS_BONUS
	if best_pos.distance_to(_catch_point.global_position) <= reach:
		return {}
	var dir := Vector3(best_pos.x - feet.x, 0.0, best_pos.z - feet.z).normalized()
	if _yaw_direction(_facing_yaw).dot(dir) < Tuning.MARK_DIVE_MIN_FACING_DOT:
		return {}
	var travel := maxf(best_d - Tuning.MARK_DIVE_HANDS_FORWARD, 0.0)
	var speed := clampf(travel / best_t, Tuning.MARK_DIVE_SPEED_MIN, Tuning.MARK_DIVE_SPEED_MAX)
	return {"dir": dir, "speed": speed, "slide": clampf(best_t + 0.15, 0.25, 0.55),
		"time": best_t, "point": best_pos}


func _begin_safe_mark_dive(plan: Dictionary) -> void:
	InputManager.rumble(Tuning.RUMBLE_MARK_PRESS)
	_mark_dive_dir = plan.dir
	_mark_dive_speed = plan.speed
	_mark_dive_total = plan.slide
	_mark_dive_timer = plan.slide
	_mark_dive_cooldown = Tuning.MARK_DIVE_COOLDOWN
	_mark_safe_jumped = true
	_mark_readying = false
	_pending_jump_speed = Tuning.MARK_DIVE_HOP_SPEED
	_heading = _mark_dive_dir
	face_toward(global_position + _mark_dive_dir)
	_begin(Tuning.Action.MARK_SAFE_DIVE)


## Where the hands are for a contest: the CatchPoint, or while diving the
## stretched hands out in front of and below it.
func _contest_hands() -> Vector3:
	if _action != Tuning.Action.MARK_SAFE_DIVE:
		return _catch_point.global_position
	return _catch_point.global_position + _mark_dive_dir * Tuning.MARK_DIVE_HANDS_FORWARD \
		+ Vector3.DOWN * Tuning.MARK_DIVE_HANDS_DROP


func _ball_in_dive_reach(ball: Ball) -> bool:
	return ball.is_airborne() and ball.global_position.distance_to(_contest_hands()) <= Tuning.MARK_DIVE_REACH


## Runs every physics frame across the dive's contact window (_update_action).
## The first frame the ball is in the stretched hands' reach, and he wins the
## contest for it, is the catch; the window closing empty is a miss, and he's
## down for the rest of the clip. Returns whether the dive is resolved.
func _resolve_dive_mark(last_chance: bool) -> bool:
	var ball := _live_ball()
	if not is_instance_valid(ball) or ball.is_held:
		return true   # someone else has it: nothing left to resolve
	if _ball_in_dive_reach(ball) and _wins_mark_contest(ball, Tuning.Action.MARK_SAFE):
		_finish_mark_catch(ball, Tuning.Action.MARK_SAFE)
		if _mark_retreat_remaining > 0.0:
			_mark_retreat_hold = maxf(Tuning.action_duration(Tuning.Action.MARK_SAFE_DIVE) \
				- _action_elapsed, 0.0)
		return true
	if not last_chance:
		return false
	InputManager.rumble(Tuning.RUMBLE_MARK_MISS)
	mark_missed.emit(Tuning.Action.MARK_SAFE)
	return true


## The take-a-knee secure (Tuning's MARK_KNEE_*): a legal A mark taken
## standing, at body height, with nobody near, is sometimes secured on a knee.
## The catch is already decided when this is asked, so rolling it changes
## nothing about who has the ball; it is the flourish, and the cost is staying
## down for the clip. Human only.
func _should_kneel_secure(ball: Ball, tier: Tuning.Action) -> bool:
	if not Tuning.MARK_KNEE_SECURE or tier != Tuning.Action.MARK_SAFE \
			or not (_brain is HumanBrain) or not is_on_floor():
		return false
	if _speed > Tuning.MARK_KNEE_MAX_SPEED or not ball.is_mark_eligible():
		return false
	if ball.global_position.y - global_position.y > Tuning.MARK_KNEE_MAX_BALL_HEIGHT:
		return false
	if SpatialQuery.nearest_opponent(self, Tuning.MARK_KNEE_OPEN_RADIUS) != null:
		return false
	var roll := knee_roll_override if knee_roll_override >= 0.0 else randf()
	return roll < Tuning.MARK_KNEE_CHANCE


## A — Ground Pickup once the ball is loose rather than in flight (design
## brief): a deliberate reach, wider and speed-responsive versus the
## passive walk-over _try_gather() above, not an instant snap onto the ball.
func _update_ground_pickup(ball: Ball, _delta: float) -> void:
	if not _brain.wants_mark_safe():
		return
	if ball.linear_velocity.length() > Tuning.GATHER_MAX_BALL_SPEED:
		return
	if ruck_contest_locked():
		return
	var reach := Tuning.GROUND_PICKUP_RADIUS + _speed * Tuning.GROUND_PICKUP_LUNGE_PER_SPEED
	var to_ball := ball.global_position - _carry_point.global_position
	to_ball.y = 0.0
	if to_ball.length() <= reach:
		_note_gather(ball)
		_complete_gather(ball)


## Resolved immediately rather than deferred through the _action/contact
## machinery below: Safe/Running only ever call this once they already know
## the catch connects, so the "attempt" and the "outcome" are the same
## event. _begin() just plays the catch/cradle animation after the fact.
## Why the last take wasn't paid as a mark (Ball.mark_ineligible_reason),
## "" if it was. Read by FullGame for the PLAY ON banner.
var last_play_on_reason := ""


func _complete_mark(ball: Ball, tier: Tuning.Action) -> void:
	# Cosmetic: hands the animation layer the ball's state while it's still
	# where it was caught (the gather below snaps it into the hands), so it
	# can pick a low / overhead / over-the-shoulder / braced variant. The
	# catch is already decided; nothing reads this back.
	_animation.note_mark_ball(ball)
	var kneel := _should_kneel_secure(ball, tier)
	_finish_mark_catch(ball, tier)
	_mark_readying = false
	if kneel:
		# Secured on one knee: no hop, and he stays down for the clip before
		# the walk-back starts.
		_begin(Tuning.Action.MARK_SAFE_KNEE)
		if _action == Tuning.Action.MARK_SAFE_KNEE and _mark_retreat_remaining > 0.0:
			_mark_retreat_hold = Tuning.action_duration(Tuning.Action.MARK_SAFE_KNEE) - 0.05
		return
	if tier == Tuning.Action.MARK_SAFE and is_on_floor():
		# A small reactive hop on the catch itself — see Tuning.MARK_SAFE_
		# HOP_SPEED's own comment. Not when the take was already in the air
		# (_maybe_safe_mark_jump): a second push mid-air would float them.
		_pending_jump_speed = Tuning.MARK_SAFE_HOP_SPEED
	_begin(tier)


## Shared tail for a legal-or-not catch once the gather itself has already
## happened — protection + stand-the-mark (only on a legal mark), rumble,
## and the outcome signal. _complete_mark (Safe/Running) and
## _resolve_aggressive_mark differ only in what leads up to the catch: the
## former already knows it connects before calling this, the latter is
## still mid-air and resolves contact here.
func _finish_mark_catch(ball: Ball, tier: Tuning.Action) -> void:
	var legal_mark := ball.is_mark_eligible()
	last_play_on_reason = ball.mark_ineligible_reason()
	# Cosmetic: the ball eases into the hands from here (PlayerAnimation's
	# "Catch glide") instead of appearing in them.
	_animation.note_catch(ball.global_position, ball.linear_velocity, ball.global_basis)
	_complete_gather(ball)
	if legal_mark:
		note_legal_mark()
		grant_protection(Tuning.MARK_HOLD_DURATION)
		_apply_stand_the_mark()
		_begin_mark_retreat()
	if _brain is HumanBrain:
		# last_mark_contest was written this very frame by _wins_mark_contest
		# on every path that reaches a catch.
		var contested := int(last_mark_contest.get("contestants", 1)) > 1
		InputManager.rumble(Tuning.RUMBLE_MARK_CONTESTED if contested else Tuning.RUMBLE_MARK)
	mark_caught.emit(tier, legal_mark)


## A legal mark has just been taken where he stands: latches the set shot, with
## the spot and the clock the siren kick reads. Public so a check can stage one.
func note_legal_mark() -> void:
	_legal_mark_set_shot = true
	_legal_mark_spot = Vector3(global_position.x, 0.0, global_position.z)
	_legal_mark_age = 0.0


## Whether he still has the shot a mark gave him: the latch, the ball in his
## hands, inside `max_range` of the goal he attacks, the shot clock
## (Tuning.SET_SHOT_CLOCK) not run out and still on the mark: the walk-back, the
## set shot's extra step back and its run-up are the most he can be off it
## without having played on. Unlike is_protected() this survives the 5 s tackle
## protection lapsing while the kick is lined up. What the kick after the siren
## asks (FullGame._after_siren_candidate).
func holds_set_shot_mark(max_range: float) -> bool:
	if not can_take_goal_kick(max_range) or _legal_mark_age > Tuning.SET_SHOT_CLOCK:
		return false
	if not _legal_mark_spot.is_finite():
		return true
	var off := Vector2(global_position.x - _legal_mark_spot.x, global_position.z - _legal_mark_spot.z)
	return off.length() <= Tuning.AFTER_SIREN_MARK_MAX_OFF


## The set-shot clock for a shot the human has called for with Y (FullGame.
## _request_goal_kick): the same grant goal_set_shot makes when it lines a kick
## up, so lining up is not cut short by the mark's 5 s of protection, and the man
## on the mark is held for as long (stand_the_mark keeps an existing anchor when
## given none). Also restarts the entitlement the siren kick reads.
func begin_set_shot_clock() -> void:
	_legal_mark_age = 0.0
	grant_protection(Tuning.SET_SHOT_CLOCK)
	for opponent in _frozen_opponents:
		if is_instance_valid(opponent):
			opponent.stand_the_mark(Tuning.SET_SHOT_CLOCK)


## Walking back off the mark (Tuning.MARK_RETREAT_DISTANCE), along the
## line of the mark: away from the centre of the goal being attacked,
## through the mark (line_of_the_mark). That's what backwards means from a
## kicker's point of view regardless of which way they happened to be
## facing when they took the grab. It used to be straight down the X axis,
## which in a pocket walked the kicker off the line and left the man on the
## mark beside them, not in front (playtest 2026-10-30).
##
## Only ever started from a legal mark: a scrambled catch in general play
## isn't a mark and has no mark to walk off.
func _begin_mark_retreat() -> void:
	_mark_retreat_hold = 0.0
	_mark_retreat_dir = line_of_the_mark(global_position)
	_mark_retreat_remaining = Tuning.MARK_RETREAT_DISTANCE
	# Face the goal being attacked while walking back off it — see this
	# var's own comment just above. _update_facing() turns the body toward
	# _heading every frame regardless of which branch of _update_locomotion
	# is actually driving the feet, so this is the one line that needs to
	# change for the retreat to turn and look at goal. With the brake-out
	# (Tuning.MARK_RETREAT_BRAKE_OUT) _step_mark_retreat turns it once the
	# run has braked out instead.
	if not Tuning.MARK_RETREAT_BRAKE_OUT:
		_heading = -_mark_retreat_dir


## One tick of the walk-back with the run's momentum kept (Tuning's
## MARK_RETREAT_BRAKE_OUT): velocity goes toward the walk-back's own, braking
## at MARK_RETREAT_BRAKE while the run still carries him on (or sideways),
## then backing away at BACKPEDAL_ACCELERATION; off the ground only
## AIR_ACCELERATION, so a leap lands with its pace. Distance is retired at the
## commanded velocity along the line (never the measured displacement, so a
## fence can't hold it open), and running on past the mark adds to it, up to
## MARK_RETREAT_MAX_EXTRA. Near the end the walk eases off (v^2 = 2ad) rather
## than stopping dead. He faces the run while it carries him, then the goal.
func _step_mark_retreat(delta: float) -> void:
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	var back_speed := minf(Tuning.MARK_RETREAT_SPEED,
		sqrt(2.0 * Tuning.BACKPEDAL_ACCELERATION * maxf(_mark_retreat_remaining, 0.0)))
	var target := _mark_retreat_dir * back_speed
	var going_back := flat.dot(_mark_retreat_dir)
	var rate := Tuning.BACKPEDAL_ACCELERATION
	if not is_on_floor():
		rate = Tuning.AIR_ACCELERATION
	elif going_back < 0.0 or (flat - _mark_retreat_dir * going_back).length() > 0.5:
		rate = Tuning.MARK_RETREAT_BRAKE
	flat = flat.move_toward(target, rate * delta)
	velocity.x = flat.x
	velocity.z = flat.z
	_speed = flat.length()
	_mark_retreat_remaining = minf(_mark_retreat_remaining - flat.dot(_mark_retreat_dir) * delta,
		Tuning.MARK_RETREAT_DISTANCE + Tuning.MARK_RETREAT_MAX_EXTRA)
	if _speed > Tuning.MARK_RETREAT_FACE_RUN_SPEED and flat.dot(_mark_retreat_dir) < 0.5 * _speed:
		_heading = flat / _speed
	else:
		_heading = -_mark_retreat_dir
	if _mark_retreat_remaining <= 0.01:
		# Same reason as the old branch: a velocity left in `velocity` on the
		# last frame would turn _heading back down the line next frame.
		_mark_retreat_remaining = 0.0
		velocity.x = 0.0
		velocity.z = 0.0
		_speed = 0.0


## The line of the mark at `mark`: the flat unit direction from the centre
## of the goal this player attacks, through the mark and on past it — the
## way the kicker walks back, and (negated) the way they face to kick. The
## man on the mark stands on it goal-side (_apply_stand_the_mark). A mark
## on the goal line's centre has no line; it falls back to straight up the
## ground. Public for a future goal-kicking mode, which lines up the same
## way.
func line_of_the_mark(mark: Vector3) -> Vector3:
	var attack_x := 1.0 if team == Tuning.Team.HOME else -1.0
	var back := mark - Vector3(attack_x * Tuning.FIELD_HALF_LENGTH, mark.y, 0.0)
	back.y = 0.0
	if back.length_squared() < 0.01:
		return Vector3(-attack_x, 0.0, 0.0)
	return back.normalized()


## Public entry to the walk-back, for the free-kick / turnover restarts that
## should read the same as a mark — holding the ball, run too far, out on
## the full (see FullGame._award_possession_at). A goal-square kick-in
## deliberately does NOT call this: the kicker is already on the line with
## nowhere to back up to.
func begin_mark_retreat() -> void:
	_begin_mark_retreat()


func _end_mark_retreat() -> void:
	_mark_retreat_remaining = 0.0
	_mark_retreat_dir = Vector3.ZERO
	_mark_retreat_hold = 0.0


## Sprint away from the mark to play on (Tuning's MARK_RETREAT_CANCEL_STICK): the
## walk-back ends where he stands, his momentum untouched, and the mark is
## given up exactly as disposing would give it up (protection, the man on the
## mark, the protected zone, a lined-up set shot). Human only: the AI plays on by
## kicking or handballing, which already clears all of it.
func _try_cancel_mark_retreat() -> bool:
	if not (_brain is HumanBrain) or not is_carrying() or _stun_timer > 0.0:
		return false
	if _brain.gait() <= Tuning.GAIT_JOG + 0.02 \
			or _brain.wish_direction(self).length() < Tuning.MARK_RETREAT_CANCEL_STICK:
		return false
	_end_mark_retreat()
	_cancel_goal_set_shot()
	_charging = false
	_kick_charge = 0.0
	_legal_mark_set_shot = false
	_protected_timer = 0.0
	_release_frozen_opponents()
	return true


## The protected zone (Tuning's PROTECTED_ZONE): the player holding the ball under
## mark/free-kick protection, or null. One scan a physics frame, shared by every
## player, rather than one each.
static var _zone_frame := -1
static var _zone_holder: PlayerController = null


static func _protected_holder() -> PlayerController:
	var frame := Engine.get_physics_frames()
	if frame == _zone_frame:
		return _zone_holder if is_instance_valid(_zone_holder) else null
	_zone_frame = frame
	_zone_holder = null
	for other in PlayerRegistry.all():
		if is_instance_valid(other) and other._protected_timer > 0.0 and other.is_carrying():
			_zone_holder = other
			break
	return _zone_holder


## Whether `point` is in the protected zone around `holder`: within
## PROTECTED_ZONE_PERSONAL of him, or behind him (away from the goal he attacks)
## within PROTECTED_ZONE_BEHIND. Flat. Public for the AI and the checks.
func in_protected_zone(point: Vector3, margin := 0.0) -> bool:
	var rel := Vector3(point.x - global_position.x, 0.0, point.z - global_position.z)
	var dist := rel.length()
	if dist <= Tuning.PROTECTED_ZONE_PERSONAL + margin:
		return true
	return dist <= Tuning.PROTECTED_ZONE_BEHIND + margin \
		and rel.dot(line_of_the_mark(global_position)) > 0.0


## Keeps everyone but the kicker and the man on the mark out of the zone: inside
## it they're walked out radially at PROTECTED_ZONE_PUSH_SPEED, at its edge the
## part of their run that goes in is taken off. Nothing else about their
## movement is touched, so a player outside it, the human's included, moves freely
## and a player inside can still turn and act. Skipped for anyone whose body
## something else owns (a ragdoll, a tackle hold, a dive).
func _apply_protected_zone(delta: float) -> void:
	if not Tuning.PROTECTED_ZONE or is_carrying():
		return
	var holder := PlayerController._protected_holder()
	if holder == null or holder == self or _frozen_anchor.is_finite() \
			or not is_on_own_feet() or not _shove_free():
		return
	var rel := Vector3(global_position.x - holder.global_position.x, 0.0,
		global_position.z - holder.global_position.z)
	var dist := rel.length()
	var out := rel / dist if dist > 0.01 else holder.line_of_the_mark(holder.global_position)
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	if holder.in_protected_zone(global_position):
		# Out the nearest way: straight away from him, or, behind him, sideways
		# off the line of the mark when that is the shorter way clear.
		# Set outright every tick, not eased: locomotion rebuilds the velocity
		# from the stick each tick, so an eased push never gets ahead of it.
		var along_out := flat.dot(out)
		flat += out * (maxf(along_out, Tuning.PROTECTED_ZONE_PUSH_SPEED) - along_out)
	elif holder.in_protected_zone(global_position + flat * delta, 0.0) and flat.dot(out) < 0.0:
		flat -= out * flat.dot(out)   # at the edge: no further in
	else:
		return
	velocity.x = flat.x
	velocity.z = flat.z
	_speed = flat.length()


## Up and free to walk somewhere: not ragdolled or getting up, not held, and not
## in a clip that has the body on the ground or in someone's arms. Restarts wait
## for this before they move anyone (the man on the mark, FullGame's free-kick
## taker, the protected zone's push), so nobody is slid across the grass.
func is_on_own_feet() -> bool:
	if is_ragdolled() or _stun_timer > 0.0 or _tackle_hold_timer > 0.0:
		return false
	return _action not in [Tuning.Action.TACKLED, Tuning.Action.KNOCKED_BACK,
		Tuning.Action.TACKLE_TAKEDOWN, Tuning.Action.TACKLE_HELD, Tuning.Action.TACKLE_GRAB,
		Tuning.Action.TACKLE_SLING, Tuning.Action.SMOTHER_DIVE, Tuning.Action.SMOTHERED,
		Tuning.Action.MARK_SAFE_DIVE, Tuning.Action.MARK_SAFE_KNEE]


func is_retreating_from_mark() -> bool:
	return _mark_retreat_remaining > 0.0


## Whether goal_set_shot should do anything right now: still under mark/
## free-kick protection (_protected_timer — the same primitive a legal mark
## or a protected kick-in already grants) and within Tuning.GOAL_SET_SHOT_
## MAX_DISTANCE of the goal LINE, not whatever lateral-biased aim point an
## actual kick might use — a straight shot-distance read, same as AIBrain's
## own dist check in _think_carrying.
## Public read for UI (DebugHud's goal-shot hint chip) — same eligibility
## the goal_set_shot press itself is gated on, see _can_take_goal_set_shot.
func can_take_goal_set_shot() -> bool:
	return _can_take_goal_set_shot()


## Lines the set shot up: latch the kick stance, snap aim to the goal, and
## start the shot clock (Tuning.SET_SHOT_CLOCK). The clock re-grants the
## same _protected_timer the mark did, so the kicker can't be tackled while
## lining up, and re-freezes the man on the mark and the 10m crowd for as
## long (stand_the_mark keeps an existing anchor when given none, so the
## man on the mark stays on the mark).
func _arm_goal_set_shot() -> void:
	_goal_set_shot_locked = true
	_charging = true
	var aim_dir := _goal_aim_direction()
	_kick_aim_yaw = atan2(-aim_dir.x, -aim_dir.z)
	_heading = aim_dir
	# Pacing out the run-up: a few metres further back along the line from
	# goal (Tuning.SET_SHOT_RETREAT_EXTRA), on the mark walk-back's own
	# machinery, still facing goal. The stance waits for it like it waits
	# for the walk-back off the mark.
	_mark_retreat_dir = -aim_dir
	_mark_retreat_remaining = Tuning.SET_SHOT_RETREAT_EXTRA
	begin_set_shot_clock()
	# Borrow the normal behind-the-player Chase framing for the shot if
	# the broadcast rig is on FULL_SIDE — a no-op there already if it
	# isn't (see BroadcastCamera.enter_goal_set_shot).
	if is_instance_valid(camera_rig):
		camera_rig.enter_goal_set_shot()


## Clears the set-shot latch and hands the camera back, on every way a set
## shot ends: fired, cancelled, or the ball lost. drop_ball() calls this
## too. It used to clear only _charging, so a set shot broken by a tackle
## left the latch set and the camera stuck in its borrowed Chase framing
## (playtest: stuck behind the player until a throw-in reset things).
func _cancel_goal_set_shot() -> void:
	if _goal_set_shot_locked and is_instance_valid(camera_rig):
		camera_rig.exit_goal_set_shot()
	_goal_set_shot_locked = false


func _can_take_goal_set_shot() -> bool:
	if _protected_timer <= 0.0:
		return false
	var attack_x := 1.0 if team == Tuning.Team.HOME else -1.0
	var dist := absf(attack_x * Tuning.FIELD_HALF_LENGTH - global_position.x)
	return dist <= Tuning.GOAL_SET_SHOT_MAX_DISTANCE


## Flat, normalized direction from the boot to the centre of the goal being
## attacked — what a set shot snaps _kick_aim_yaw (and _heading) to the
## instant it's lined up. Dead centre, not AIBrain._goal_point's lateral
## bias: that bias is for a carry still choosing an angle on the move, a
## set shot is already standing still lining up the middle of the big
## sticks.
func _goal_aim_direction() -> Vector3:
	var attack_x := 1.0 if team == Tuning.Team.HOME else -1.0
	var goal_point := Vector3(attack_x * Tuning.FIELD_HALF_LENGTH, 0.0, 0.0)
	var to_goal := goal_point - _boot_point.global_position
	to_goal.y = 0.0
	if to_goal.length_squared() < 0.0001:
		return _heading
	return to_goal.normalized()
## A set-shot is only offered from a real legal mark, never from an ordinary
## gather or a free kick. The underlying kick remains the normal physical
## kick, with its existing manual aim, charge and accuracy.
func can_take_goal_kick(max_range: float) -> bool:
	if not _legal_mark_set_shot or not is_carrying():
		return false
	var goal_x := Tuning.FIELD_HALF_LENGTH if team == Tuning.Team.HOME else -Tuning.FIELD_HALF_LENGTH
	var to_goal := Vector3(goal_x, 0.0, 0.0) - global_position
	to_goal.y = 0.0
	return to_goal.length() <= max_range


## Y commits to the jump the instant it's pressed, whether or not it will
## actually connect — that commitment is the entire risk of an aggressive
## attempt. The vertical impulse goes through _pending_jump_speed so it survives
## this frame's floor-snap (see _physics_process); everything after that is
## the same gravity integration every other airborne frame already uses —
## no separate jump-arc code, the arc just falls out of it.
func _begin_aggressive_mark() -> void:
	if _brain is HumanBrain:
		InputManager.rumble(Tuning.RUMBLE_MARK_PRESS)
	_pending_jump_speed = Tuning.jump_speed(Tuning.MARK_AGGRESSIVE_JUMP_SPEED, jump_scale)
	_mark_leap_state = 1
	# Cosmetic, like _complete_mark's: lets the animation layer pick the
	# contested off-balance landing. The leap is already committed.
	_animation.note_mark_ball(_live_ball())
	_begin(Tuning.Action.MARK_AGGRESSIVE)


## Runs every physics frame of the top of the jump: from
## Tuning.MARK_AGGRESSIVE_CATCH_WINDOW before the contact instant
## (ACTION_CONTACT) to that long after it — see _update_action. The first
## frame the ball is in the hands' reach is the catch. Returns whether the
## leap is resolved: caught, or `last_chance` (the window's far end) with
## nothing caught, which is a miss. A clean miss leaves the ball untouched:
## no contact happened, so nothing about its flight changes.
##
## It used to be one frame at the contact instant, and the ball's closest
## pass often fell either side of it, which is why the reach had grown to
## 2.7x (Tuning's "Hands on the ball").
##
## Timing is graded *here*, fresh, rather than captured back at the tap in
## _begin_aggressive_mark — the jump always takes the same fixed
## ACTION_CONTACT[MARK_AGGRESSIVE] seconds to reach this instant, so "good
## timing" for this tier really means "the ball's offset is near zero by
## the time the jump peaks," which is exactly what re-reading
## mark_timing_offset() right now measures. That also makes it automatically
## reward the real skill (committing with the right lead time before the
## ball arrives, not stabbing the button as it lands) with no extra state
## carried between the two functions.
func _resolve_aggressive_mark(last_chance: bool) -> bool:
	var ball := _live_ball()
	var mult := 0.0
	if is_instance_valid(ball) and not ball.is_held:
		mult = _timing_reach_mult(mark_timing_offset(ball, Tuning.Action.MARK_AGGRESSIVE),
			Tuning.MARK_AGGRESSIVE_IDEAL_WINDOW, Tuning.MARK_AGGRESSIVE_OK_WINDOW)
	if mult > 0.0 and _ball_in_catch_reach(ball, Tuning.MARK_AGGRESSIVE_REACH_SCALE * mult) \
			and _wins_mark_contest(ball, Tuning.Action.MARK_AGGRESSIVE):
		_finish_mark_catch(ball, Tuning.Action.MARK_AGGRESSIVE)
		return true
	if not last_chance:
		return false
	if _brain is HumanBrain:
		InputManager.rumble(Tuning.RUMBLE_MARK_MISS)
	mark_missed.emit(Tuning.Action.MARK_AGGRESSIVE)
	return true


# ── Contested marks (6AE) ────────────────────────────────────────────

## The mark tier this player is attempting right now, for a rival's
## contest read: A held, X's hands-out window, or Y's leap up to the end
## of its catch window. NONE when they aren't going for it.
func _contesting_tier() -> Tuning.Action:
	if _stun_timer > 0.0 or is_ragdolled() or is_carrying():
		return Tuning.Action.NONE
	if _action == Tuning.Action.MARK_AGGRESSIVE:
		var last := Tuning.action_contact_time(Tuning.Action.MARK_AGGRESSIVE) \
			+ Tuning.MARK_AGGRESSIVE_CATCH_WINDOW
		return Tuning.Action.MARK_AGGRESSIVE if _action_elapsed <= last else Tuning.Action.NONE
	if _action == Tuning.Action.MARK_SAFE_DIVE:
		var dive_last := Tuning.action_contact_time(Tuning.Action.MARK_SAFE_DIVE) \
			+ Tuning.MARK_DIVE_CATCH_WINDOW
		return Tuning.Action.MARK_SAFE if not _action_fired and _action_elapsed <= dive_last \
			else Tuning.Action.NONE
	if _running_mark_window > 0.0:
		return Tuning.Action.MARK_RUNNING
	if _mark_readying:
		return Tuning.Action.MARK_SAFE
	return Tuning.Action.NONE


## MarkContest's read of this player going for `ball` on `tier`: the four
## inputs plus "rating". Read from the bodies as they are this frame.
func _mark_contest_read(ball: Ball, tier: Tuning.Action) -> Dictionary:
	var ideal := Tuning.MARK_SAFE_IDEAL_WINDOW
	var ok := Tuning.MARK_SAFE_OK_WINDOW
	match tier:
		Tuning.Action.MARK_RUNNING:
			ideal = Tuning.MARK_RUNNING_IDEAL_WINDOW
			ok = Tuning.MARK_RUNNING_OK_WINDOW
		Tuning.Action.MARK_AGGRESSIVE:
			ideal = Tuning.MARK_AGGRESSIVE_IDEAL_WINDOW
			ok = Tuning.MARK_AGGRESSIVE_OK_WINDOW
	var hands := _contest_hands()
	var to_ball := ball.global_position - hands
	var flat := Vector3(to_ball.x, 0.0, to_ball.z)
	var closing := 0.0
	if flat.length_squared() > 0.0001:
		closing = Vector3(velocity.x, 0.0, velocity.z).dot(flat.normalized())
	# CatchPoint sits at a fixed 1.4 m on the body; the Rig's scale is the
	# player's stature, so a taller player's hands are that much higher.
	var rig := get_node_or_null("Rig") as Node3D
	var stature := rig.scale.y if rig != null else 1.0
	var hands_height := hands.y + _catch_point.position.y * (stature - 1.0)
	var read := MarkContest.inputs(mark_timing_offset(ball, tier), ideal, ok,
		to_ball.length(), hands_height, body_mass, closing)
	read["rating"] = MarkContest.rating(read,
		(Tuning.MARK_SAFE_CONTEST_BIAS if tier == Tuning.Action.MARK_SAFE else 0.0)
		+ (marking - CoachTuning.DEFAULT_LEVEL) * Tuning.MARKING_CONTEST_STEP)
	return read


## This player's P(mark) on `ball` if they're in the contest for it
## (attempting a mark, hands within Tuning.MARK_CONTEST_REACH), else -1.
func mark_contest_rating(ball: Ball) -> float:
	var tier := _contesting_tier()
	if tier == Tuning.Action.NONE:
		return -1.0
	var reach := Tuning.MARK_DIVE_REACH if _action == Tuning.Action.MARK_SAFE_DIVE \
		else Tuning.MARK_CONTEST_REACH
	if ball.global_position.distance_to(_contest_hands()) > reach:
		return -1.0
	return float(_mark_contest_read(ball, tier).rating)


## Asked on the frame this player's hands would close on the ball: is
## theirs the highest rating of everyone in the contest (MarkContest)?
## Alone, always yes. Out-rated, the hands don't close this frame; the
## better player takes it on their own frame by their own reach, and if
## they never get there the ball goes through the pack. A dead heat goes
## to the lower instance id, so it's the same every run. Never rolled.
func _wins_mark_contest(ball: Ball, tier: Tuning.Action) -> bool:
	var read := _mark_contest_read(ball, tier)
	var best := float(read.rating)
	var winner: PlayerController = self
	var contestants := 1
	# Two sets of hands each within reach of one ball: the bodies can't be
	# further apart than this.
	var near_sq := pow(2.0 * Tuning.MARK_CONTEST_REACH + 1.0, 2.0)
	for other: PlayerController in PlayerRegistry.all():
		if other == self or not is_instance_valid(other):
			continue
		if other.global_position.distance_squared_to(global_position) > near_sq:
			continue
		var theirs := other.mark_contest_rating(ball)
		if theirs < 0.0:
			continue
		contestants += 1
		if theirs > best or (is_equal_approx(theirs, best)
				and other.get_instance_id() < winner.get_instance_id()):
			best = theirs
			winner = other
	read["best"] = best
	read["contestants"] = contestants
	read["won"] = winner == self
	read["winner"] = winner
	last_mark_contest = read
	return winner == self


## MARK_ASSIST_RADIUS_BONUS is added after the per-tier scale, not before —
## a flat metres bonus applied uniformly to Safe/Running/Aggressive keeps
## their relative difficulty spread intact rather than compressing it.
func _ball_in_catch_reach(ball: Ball, reach_scale: float) -> bool:
	if not ball.is_airborne():
		return false
	var reach := Tuning.MARK_CATCH_RADIUS * reach_scale + Tuning.MARK_ASSIST_RADIUS_BONUS
	return ball.global_position.distance_to(_catch_point.global_position) <= reach


## Live estimate of seconds until the ball reaches this player's hands —
## negative while it's still closing (counting up to zero), or the flat
## Tuning.MARK_TIMING_PAST_PEAK_OFFSET sentinel once it no longer is
## (already arrived, or drifting past/away). Recomputed fresh from the
## ball's current position/velocity on every call rather than predicted
## once ahead of time and cached: this project already has three
## independent hand-rolled forward-simulation copies for three different
## purposes (Ball._integrate_forces itself, KickTrajectory._simulate's
## preview stepper, MarkChallenge._predicted_range's inverse-ballistics
## guess) and a fourth wasn't worth adding here — a live reactive estimate
## is simpler and self-corrects every physics frame if the ball's flight is
## perturbed after launch (catch gravity, a spoil), which a one-shot
## prediction committed to in advance wouldn't.
##
## Public (no leading underscore) because MarkPrompt needs the same number
## the resolution logic uses to draw an honest countdown — same convention
## as live_mark_prompt()/catch_point_position() below, both also written
## for an outside caller.
##
## `tier` scopes the "basically here" arrived-radius check below to the
## reach the *caller* actually cares about — MARK_SAFE/MARK_RUNNING/
## MARK_AGGRESSIVE, or NONE (the default) for a generic/tier-agnostic read
## (e.g. a ruck contest). Multi-trial scripted verification caught a real
## bug from treating every caller alike here: a single shared radius wide
## enough to rescue Aggressive's own frame-skip case (see below) was wide
## enough to read as "arrived" well before the ball was actually inside
## Running's much tighter reach, so Running's same-frame resolution (no
## forward delay to self-correct on, unlike Aggressive) was grading a press
## as ideal-timed while still genuinely out of reach — the ring cue itself
## would tell a real player to press before the ball had actually arrived.
func mark_timing_offset(ball: Ball, tier: Tuning.Action = Tuning.Action.NONE) -> float:
	var to_catch := ball.global_position - _catch_point.global_position
	var dist := to_catch.length()
	if dist < 0.001:
		return 0.0
	# "Basically here" (relative to *this tier's own* reach) beats any
	# velocity-based read, checked first and unconditionally — not just
	# when closing speed happens to be low. A fast crossing (both ball and
	# Running-tier player can easily be moving at several m/s) can swing
	# the radial closing speed from clearly closing to clearly departing
	# within a single 60Hz physics step, so a check gated on "closing speed
	# is currently low" can miss the ball's true closest approach entirely
	# — it can legitimately never sample a frame where closing speed reads
	# inside any narrow band, however wide, right as the two paths cross.
	# Multi-trial scripted verification (many geometries, a real
	# Running-tier player actually moving) caught exactly this: carry-point
	# distance bottomed out well inside reach on a frame where the
	# closing-speed-gated version of this check never fired at all, reading
	# the whole approach as "never arrived." Distance alone doesn't have
	# that blind spot.
	var arrived_radius := Tuning.MARK_TIMING_ARRIVED_RADIUS
	match tier:
		Tuning.Action.MARK_SAFE:
			arrived_radius = Tuning.MARK_CATCH_RADIUS * Tuning.MARK_SAFE_REACH_SCALE + Tuning.MARK_ASSIST_RADIUS_BONUS
		Tuning.Action.MARK_RUNNING:
			arrived_radius = Tuning.MARK_CATCH_RADIUS * Tuning.MARK_RUNNING_REACH_SCALE + Tuning.MARK_ASSIST_RADIUS_BONUS
		Tuning.Action.MARK_AGGRESSIVE, _:
			pass   # the wide, Aggressive-scoped default above already fits
	if dist <= arrived_radius:
		return 0.0
	# Relative to this player's own motion, not just the ball's — matters
	# for a Running mark taken at pace, where closing the gap is a joint
	# effort between the ball's flight and the player's own sprint toward
	# it, not the ball's velocity alone.
	var to_catch_dir := to_catch.normalized()
	var closing_speed := -to_catch_dir.dot(ball.linear_velocity - velocity)
	if closing_speed <= Tuning.MARK_TIMING_MIN_CLOSING_SPEED:
		return Tuning.MARK_TIMING_PAST_PEAK_OFFSET
	# A falling ball's closing speed keeps rising under gravity right up to
	# the catch — a real, physical acceleration, not sensor noise — so a
	# plain dist/closing_speed (constant-velocity) ETA is a systematic
	# under-estimate of urgency: it reads the *slowest* closing speed of
	# the remaining approach (now) and assumes that rate the whole way in.
	# Safe/Running never notice, because they grade the very instant the
	# button is pressed — this is only ever asked "is it here right now,"
	# never "how long until." Aggressive is the one tier that *commits*
	# ACTION_CONTACT[MARK_AGGRESSIVE] (0.4s) ahead of its own resolution
	# (the jump has to physically rise first — see _resolve_aggressive_
	# mark's own comment), so it's the one tier actually relying on this
	# number as a forward prediction, and the bias bit exactly there:
	# scripted verification (a real Ball/PlayerController physics run, not
	# just this comment) showed a steep coach-drill-style delivery's true
	# closest approach landing roughly twice as soon as the plain linear
	# estimate promised, so a jump committed off "offset == -0.4s" was
	# still mid-air, arm still rising, after the ball had already passed
	# and moved on — a real, reproducible cause of "aggressive mark misses
	# on seemingly correct timing," not player error. Folding in gravity's
	# contribution to closing acceleration (constant-acceleration ETA,
	# solved the same way a real trajectory would be — drag omitted, same
	# simplification Ball.predicted_landing_position() already makes for a
	# live in-the-loop estimate) corrects for exactly that rise.
	var closing_accel := -to_catch_dir.dot(Vector3(0.0, -Tuning.GRAVITY, 0.0))
	if absf(closing_accel) > 0.001:
		var discriminant := closing_speed * closing_speed + 2.0 * closing_accel * dist
		if discriminant >= 0.0:
			var eta := (-closing_speed + sqrt(discriminant)) / closing_accel
			if eta > 0.0:
				return -eta
	return -dist / closing_speed


## The physical (never probabilistic — RULES_REFERENCE.md §3) consequence
## of timing accuracy: full reach inside the ideal band, a narrowed one
## inside the wider "contested" band, none at all outside it. One shared
## step function behind all three tiers' timing grading, so they can't
## drift out of sync about what "inside the window" actually means.
func _timing_reach_mult(offset: float, ideal_window: float, ok_window: float) -> float:
	var magnitude := absf(offset)
	if magnitude <= ideal_window:
		return 1.0
	if magnitude <= ok_window:
		return Tuning.MARK_TIMING_OK_REACH_MULT
	return Tuning.MARK_TIMING_MISS_REACH_SCALE


## World position of this player's catch point (their hands, for marking
## purposes: CatchPoint, see _catch_point). Exposed so Ball's catch-gravity
## assist (_apply_catch_gravity) can find the nearest live target without
## needing its own copy of where "the hands" are.
func catch_point_position() -> Vector3:
	return _catch_point.global_position


## Madden-style contest prompt (polish-pass brief) — the single tier
## actually relevant right now, not every tier that would technically
## connect (an early version of this showed all three simultaneously,
## since Safe's reach always covers Running's narrower one and Aggressive's
## MARK_CONTEST_RANGE is wider again — nearly every live moment had all
## three "live" at once, which is correct but not useful as a prompt).
##
## Reuses the exact reach tests _update_aerial_contest itself resolves
## against, picking exactly one to recommend by the same speed-scale
## reasoning the tiers themselves are already built on (Tuning's "Safe
## plants you properly; Running barely interrupts your stride" comment):
## Running is only the natural read while actually moving at pace: Safe is
## the default the instant you're not; Aggressive is only ever the one
## live option while the ball hasn't reached normal catching reach yet —
## once it has, a leap stops being the natural action even though it
## would still technically connect, so it stops being recommended.
## The tier the mark prompt shows (MarkPrompt's badge and ring, the
## animation viewer's AUTO): the take the delivery is heading for, not just
## the first tier that went live. live_mark_prompt() lights (Y) from
## MARK_CONTEST_RANGE (6 m) but (A) only once the ball is within Safe reach
## of the hands (~1.2 m), so the ring completed on (Y) for every delivery
## and a player following it leapt every time (design call 2026-11-09,
## docs/ANIMATION_RAGDOLL_AUDIT.md). So while (Y) is the only tier live,
## an uncontested ball whose flight will pass within Safe reach of the
## hands shows (A) instead (a hold, so it can start early). Contested, or
## passing above Safe reach, it stays (Y). A cue only: catch resolution and
## the AI (which reads live_mark_prompt) never read this.
func prompt_mark_tier(ball: Ball) -> Tuning.Action:
	var live := live_mark_prompt(ball)
	if live != Tuning.Action.MARK_AGGRESSIVE:
		return live
	if SpatialQuery.nearest_opponent(self, Tuning.MARK_CONTEST_RANGE) != null:
		return live
	var reach := Tuning.MARK_CATCH_RADIUS * Tuning.MARK_SAFE_REACH_SCALE + Tuning.MARK_ASSIST_RADIUS_BONUS
	if _predicted_pass_distance(ball) <= reach:
		return Tuning.Action.MARK_SAFE
	return live


## How close the ball's flight will come to the hands (CatchPoint) over the
## next second, gravity only, with the player carrying on at their current
## velocity. A prompt-sized estimate, like PlayerAnimation._flight_crossing.
func _predicted_pass_distance(ball: Ball) -> float:
	const STEP := 1.0 / 60.0
	var rel := ball.global_position - _catch_point.global_position
	var body_vel := Vector3(velocity.x, 0.0, velocity.z)
	var vel := ball.linear_velocity - body_vel
	var best := rel.length()
	for i in 60:
		vel.y -= Tuning.GRAVITY * STEP
		rel += vel * STEP
		best = minf(best, rel.length())
	return best


func live_mark_prompt(ball: Ball) -> Tuning.Action:
	# Rulebook §5: the contest prompt is for a ball *kicked* at you, and
	# nothing else. This used to read is_airborne(), which is true of any
	# ball off the ground — so an opponent's handball, or a teammate's
	# handball going past, lit the prompt up in close general play.
	# is_kick_flight() is the same "is this a live, untouched kick" test
	# FullGame's out-on-the-full check already uses, and it subsumes the
	# airborne check: Ball clears the flag the moment the kick lands (and
	# on knock(), so a spoiled ball stops prompting too).
	#
	# Deliberately gated here and not in _mark_attempt_blocked(): taking a
	# teammate's handball out of the air is still a legitimate catch, it
	# just isn't a marking contest. Ball.is_mark_eligible() is what already
	# decides whether a take earns real mark protection (_complete_mark),
	# and it says no to a handball for the same reason.
	if not is_instance_valid(ball) or _mark_attempt_blocked(ball) or not ball.is_kick_flight():
		return Tuning.Action.NONE
	# An opponent's kick still within MARK_STAND_MIN_DISTANCE of the boot is
	# a smother chance, not a mark (playtest: the man on the mark saw A/X/Y
	# light up the instant the kicker struck it). It couldn't be a legal mark
	# anyway: that needs the same 15m. MarkPrompt shows the SMOTHER badge
	# while the kicker is still lining up instead.
	if ball.kick_team() != team and ball.kick_team() != Tuning.Team.NONE \
			and ball.distance_since_launch() < Tuning.MARK_STAND_MIN_DISTANCE:
		return Tuning.Action.NONE
	var running_live :=_ball_in_catch_reach(ball, Tuning.MARK_RUNNING_REACH_SCALE)
	if running_live and _speed > Tuning.JOG_SPEED:
		return Tuning.Action.MARK_RUNNING
	if _ball_in_catch_reach(ball, Tuning.MARK_SAFE_REACH_SCALE):
		return Tuning.Action.MARK_SAFE
	if running_live:
		return Tuning.Action.MARK_RUNNING
	if ball.global_position.distance_to(_carry_point.global_position) <= Tuning.MARK_CONTEST_RANGE \
			and ball.distance_since_launch() >= Tuning.MARK_AGGRESSIVE_MIN_FLIGHT_DISTANCE:
		return Tuning.Action.MARK_AGGRESSIVE
	return Tuning.Action.NONE


# ── Ruck contests ────────────────────────────────────────────────────
# Design brief priority 4: centre bounce, field ball-up and boundary
# throw-in all resolve through the same contest — see Tuning's own "Ruck
# contests" section and FullGame._begin_ruck_contest, which is the one
# place that decides *where* a contest happens and *who* contests it. This
# section only knows how to contest one, the same way regardless of which
# situation nominated it.

## Called by whoever is orchestrating a contest (FullGame._begin_ruck_
## contest) on exactly the two nominated players. Self-expiring — see
## _ruck_contest_timer in _physics_process — so a ruckman can't hold RB's
## Hit-Out meaning past the one contest they were nominated into.
##
## `window` defaults to RUCK_CONTEST_WINDOW; FullGame passes a longer one
## when it nominates at the start of the umpire's throw-up, so the window
## still covers RUCK_CONTEST_WINDOW of live ball after the release.
func set_ruck_contestant(value: bool, window: float = Tuning.RUCK_CONTEST_WINDOW) -> void:
	if value:
		# The nominated ruckmen are placed at the contest — nothing may
		# still be pulling them back toward an earlier tackle.
		_end_tackle_hold()
		_cancel_ragdoll()
	_is_ruck_contestant = value
	_ruck_contest_timer = window if value else 0.0
	_ruck_collided = false
	if value:
		# Kept through the end of the contest (the first tap clears the flags): the man whose leap
		# is still going must not set off after a ball that has been tapped away.
		_ruck_met_air = false
	if not value:
		_hit_out_armed = false


func is_ruck_contestant() -> bool:
	return _is_ruck_contestant


## Set once this contest's two ruckmen have met (_ruck_collide), so a pair
## jostles once per ball-up, not again at the second one's tap.
var _ruck_collided := false
## Set when the two ruckmen met in the air (_ruck_air_collide): his reach has done, he is braked.
var _ruck_met_air := false
## This HIT_OUT leap began as a contesting ruckman's (it stays set after the first tap clears
## _is_ruck_contestant, until the leap is over): _ruck_flight owns its movement.
var _ruck_leap := false


## True while a ruck contest is live (a centre bounce / field ball-up /
## boundary throw-in) and this player is NOT one of the two nominated
## ruckmen. Used by _try_gather / _update_ground_pickup to keep the
## on-ballers ringed around the contest from just scooping the ball
## straight off the umpire's throw-up, and by AIBrain.update() to hold
## those same non-ruckmen on their positions instead of crashing the pack
## the frame the throw-up is released. The two contestants get first use of
## it; everyone else waits for the tap (FullGame clears the flags early on
## a connected hit-out — see _on_hit_out_resolved) or for the contest
## window to lapse (RUCK_CONTEST_WINDOW, self-expiring). No-op in modes
## with no ruck contests, since nobody is ever a contestant there.
func ruck_contest_locked() -> bool:
	return SpatialQuery.any_other_ruck_contestant(self)


func _update_ruck_contest(_delta: float) -> void:
	if not _is_ruck_contestant or is_carrying() or _stun_timer > 0.0 \
			or _action != Tuning.Action.NONE:
		return
	# The press is read (and latched) before any ball checks. It used to be
	# read only once the ball was airborne, then dropped if the ball was
	# still out of range — consumed and gone — and a press during the
	# umpire's throw-up only waited INPUT_BUFFER_WINDOW (0.12 s), so RB
	# often did nothing (playtest: "the ruck tap is not always activating").
	var fresh := _brain.wants_hit_out()
	if fresh:
		_hit_out_armed = true
	if not _hit_out_armed:
		return
	var ball := _live_ball()
	if not is_instance_valid(ball) or ball.is_held or not ball.is_airborne():
		return
	if ball.global_position.distance_to(_carry_point.global_position) > Tuning.RUCK_CONTEST_JUMP_RANGE:
		return
	# A press made with the ball already live and in range jumps now — the
	# player's own timing. An early (latched) press waits for the toss to
	# slow near its peak, so it can't leap under a ball still climbing.
	var fire_below := Tuning.RUCK_ARMED_FIRE_MAX_RISE
	if Tuning.RUCK_ARMED_FIRE_AT_TOP:
		# The leap's contact is HIT_OUT's contact time away, so go up when the ball is
		# that far (g x contact, ~3.9 m/s) from topping out: the palm arrives as it does.
		fire_below = Tuning.GRAVITY * Tuning.action_contact_time(Tuning.Action.HIT_OUT)
	if not fresh and ball.linear_velocity.y > fire_below:
		return
	_hit_out_armed = false
	_begin_hit_out()


## Commits to the leap immediately, exactly like _begin_aggressive_mark —
## same _pending_jump_speed hand-off into the existing gravity integration, no
## separate arc code (design brief: "reuse the existing aggressive-mark
## jump impulse pattern... let the existing gravity integration handle the
## jump arc").
func _begin_hit_out() -> void:
	_fisting = false
	_ruck_leap = Tuning.RUCK_MEET and _is_ruck_contestant
	if Tuning.RUCK_FACE_EACH_OTHER and Tuning.RUCK_MEET and _is_ruck_contestant:
		# Faces the other man for the whole leap (_ruck_flight keeps him there).
		var rival := ruck_rival()
		if rival != null:
			face_direction(rival.global_position - global_position)
	_pending_jump_speed = Tuning.jump_speed(Tuning.MARK_AGGRESSIVE_JUMP_SPEED, jump_scale)
	_begin(Tuning.Action.HIT_OUT)


## Fires at the jump's contact instant, same timing as an aggressive mark's
## own resolution (Tuning.ACTION_CONTACT — HIT_OUT copies MARK_AGGRESSIVE's
## row verbatim, see Tuning's comment there). A palm, not a catch: knocks
## the ball away rather than gathering it, same knock() primitive spoil/
## smother already use for "an external hit that doesn't take control".
## Directed by _hit_out_aim_dir (captured on the RB press, see _begin), or
## by the right stick if it's held right now at contact — so a ruckman taps
## to a runner, not just straight off the body.
func _resolve_hit_out() -> void:
	if _fisting:
		_fisting = false
		if not _fist_landed:
			_resolve_fist()
		return
	var ball := _live_ball()
	var palm := _animation.hand_world_position(&"RightHand") if _animation != null else Vector3.INF
	var connected := false
	if is_instance_valid(ball) and not ball.is_held:
		if palm.is_finite():
			connected = ball.global_position.distance_to(palm) <= Tuning.RUCK_PALM_REACH \
				and not _ruck_tap_beaten(ball, palm)
		else:
			connected = ball.global_position.distance_to(_carry_point.global_position) \
				<= Tuning.RUCK_HIT_OUT_REACH
		# One tap per ball: a palm that resolves in the same moment as the other's, with the
		# ball already on its way off his hand, only brushes it (it used to be tapped twice and
		# went where the second palm sent it).
		if connected and Tuning.RUCK_CONTEST_BY_PALM:
			var frames := Engine.get_physics_frames()
			if frames - _ruck_tap_frame <= ceili(Tuning.RUCK_CONTEST_OVERLAP * Engine.physics_ticks_per_second):
				connected = false
			else:
				_ruck_tap_frame = frames
	if connected:
		var direction := _brain.hit_out_aim(self)
		if direction.length_squared() < 0.0001:
			direction = _hit_out_aim_dir if _hit_out_aim_dir.length_squared() > 0.0001 \
				else -global_transform.basis.z
		direction = direction.normalized()
		# Off the hand: the ball is on the palm as it goes (Tuning's
		# RUCK_PALM_REACH), so the tap reads as a touch.
		if palm.is_finite():
			ball.global_position = palm
		# The palm SETS the ball's velocity (Tuning calls these "a physical
		# velocity given to the ball"). knock() takes an impulse, and this
		# used to pass the velocity straight in, so with the ball's 0.475 kg
		# the tap left at about 2.1x: 12.6 m/s flat, first bounce ~15 m
		# instead of ~6 m. Same form as the fist's _punch.
		var out := direction * Tuning.RUCK_HIT_OUT_SPEED + Vector3.UP * Tuning.RUCK_HIT_OUT_UP_SPEED
		ball.knock((out - ball.linear_velocity) * ball.mass)
	_ruck_collide()
	hit_out_resolved.emit(self, connected)


## The physics frame of the last ruck tap that connected, for the one-tap-per-ball rule above.
static var _ruck_tap_frame := -100000


## Whether the other ruckman's palm will be on the ball ahead of mine: he is in his own
## leap, his contact is within RUCK_CONTEST_OVERLAP of now, and at that instant (the ball
## and his palm carried on as they are moving) his palm is closer to it than mine is now
## by RUCK_CONTEST_MARGIN. Then my palm only brushes it and his takes the tap when he
## resolves. A rival who has already resolved (his contact is behind him) is not asked:
## either he took the ball, and mine finds it gone, or he missed.
func _ruck_tap_beaten(ball: Ball, my_palm: Vector3) -> bool:
	if not Tuning.RUCK_CONTEST_BY_PALM:
		return false
	var rival := _nearest_player(INF, func(other: PlayerController) -> bool:
		return other.team != team and other._action == Tuning.Action.HIT_OUT and not other._fisting)
	if rival == null or rival._animation == null:
		return false
	var remaining := Tuning.action_contact_time(Tuning.Action.HIT_OUT) - rival._action_elapsed
	if remaining <= 0.0 or remaining > Tuning.RUCK_CONTEST_OVERLAP:
		return false
	var their_palm := rival._animation.hand_world_position(&"RightHand")
	if not their_palm.is_finite():
		return false
	var ball_then := ball.global_position + ball.linear_velocity * remaining \
		+ Vector3.DOWN * (0.5 * Tuning.GRAVITY * remaining * remaining)
	var palm_then := their_palm + rival.velocity * remaining
	var mine := ball.global_position.distance_to(my_palm)
	return palm_then.distance_to(ball_then) + Tuning.RUCK_CONTEST_MARGIN < mine


## The leap's drift toward the ball (Tuning's RUCK_REACH_ASSIST_SPEED),
## up to contact: the horizontal velocity that puts the right shoulder,
## plus RUCK_PALM_FORWARD, under where the ball will be by then. False when
## there's nothing to reach for, and locomotion carries on as usual.
func _ruck_reach() -> bool:
	var contact := Tuning.action_contact_time(Tuning.Action.HIT_OUT)
	if _action_elapsed >= contact or _animation == null or _ruck_met_air:
		return false
	var ball := _live_ball()
	if not is_instance_valid(ball) or ball.is_held:
		return false
	var shoulder := _animation.shoulder_world_position(&"RightHand")
	if not shoulder.is_finite():
		return false
	var remaining := maxf(contact - _action_elapsed, get_physics_process_delta_time())
	var forward := -global_transform.basis.z
	var palm := shoulder + Vector3(forward.x, 0.0, forward.z) * Tuning.RUCK_PALM_FORWARD
	var ahead := ball.global_position + ball.linear_velocity * remaining
	var wanted := Vector3(ahead.x - palm.x, 0.0, ahead.z - palm.z) / remaining
	var cap := Tuning.RUCK_REACH_ASSIST_SPEED
	if Tuning.RUCK_MEET:
		# Coming at the other ruckman as well as under the ball: the leap is into him.
		var rival := ruck_rival()
		if rival != null and rival._action == Tuning.Action.HIT_OUT:
			var to_rival := rival.global_position - global_position
			to_rival.y = 0.0
			if to_rival.length() > Tuning.RUCK_MEET_CONTACT:
				wanted += to_rival.normalized() * Tuning.RUCK_MEET_SPEED
				cap += Tuning.RUCK_MEET_SPEED
			elif _ruck_air_collide(rival, to_rival):
				return false   # the knock owns the body now
	wanted = wanted.limit_length(cap)
	velocity.x = wanted.x
	velocity.z = wanted.z
	return true


## A ruckman in the air (Tuning's RUCK_MEET): the reach up to the tap, then his drift braked to
## nothing, and never a turn of the body: the heading stays where _begin_hit_out put it (on the
## other man). Before this, the reach's last velocity (2.5 m/s under a ball behind him) outlived
## the tap and _update_locomotion turned him to face it, a half turn in the air.
func _ruck_flight(delta: float) -> void:
	if _ruck_reach():
		return
	# Before the two meet the drift is cut at RUCK_MEET_BRAKE; once they have, the pair's common drift and recoil
	# die away quickly (RUCK_MEET_RECOIL_BRAKE), so they come down engaged where they met.
	var brake := Tuning.RUCK_MEET_RECOIL_BRAKE if _ruck_met_air else Tuning.RUCK_MEET_BRAKE
	var v := Vector3(velocity.x, 0.0, velocity.z).move_toward(Vector3.ZERO, brake * delta)
	velocity.x = v.x
	velocity.z = v.z
	_speed = v.length()


## The other nominated ruckman, or null.
func ruck_rival() -> PlayerController:
	return _nearest_player(INF, func(other: PlayerController) -> bool:
		return other.team != team and other.is_ruck_contestant())


## The two bodies meeting in the air (Tuning's RUCK_MEET): once per contest. Both men's horizontal
## velocity becomes the mass-weighted common velocity of the pair (perfectly inelastic: the closing
## speed is given away, not reversed, and so is the sideways drive toward the ball; in the footage they
## stay together, docs/REAL_AFL_CONTACT_2026.md 2.1), capped at RUCK_MEET_COMMON_MAX, plus a small
## RUCK_MEET_PUSH recoil apart. The trunk takes the hit (take_knock, arms false: the arms stay on the
## tap) while PlayerAnimation tips it and puts the free palm on his chest. False if they had already met.
func _ruck_air_collide(rival: PlayerController, to_rival: Vector3) -> bool:
	if _ruck_collided or to_rival.length_squared() < 0.0001:
		return false
	_ruck_collided = true
	rival._ruck_collided = true
	_ruck_met_air = true
	rival._ruck_met_air = true
	var line := to_rival.normalized()
	var mine := Vector3(velocity.x, 0.0, velocity.z)
	var theirs := Vector3(rival.velocity.x, 0.0, rival.velocity.z)
	var common := (body_mass * mine + rival.body_mass * theirs) / maxf(body_mass + rival.body_mass, 1.0)
	# The leap's drive (up to ~5 m/s each, toward the ball as well as at each other) is often unequal, and
	# momentum alone would carry the pair on at 1-2 m/s: real ones hold each other where they met.
	common = common.limit_length(Tuning.RUCK_MEET_COMMON_MAX)
	_ruck_air_knock(-line, rival, mine.dot(line), common)
	rival._ruck_air_knock(line, self, theirs.dot(-line), common)
	return true


## One man's half of the meeting. `away` is the unit line off the other man, `toward_speed` his own speed
## into him before it and `common` the pair's common velocity after it.
func _ruck_air_knock(away: Vector3, by: PlayerController, toward_speed: float, common: Vector3) -> void:
	var ratio := clampf(by.body_mass / maxf(body_mass, 1.0), Tuning.FEND_SHOVE_MASS_RATIO.x,
		Tuning.FEND_SHOVE_MASS_RATIO.y)
	var out := away * Tuning.RUCK_MEET_PUSH * ratio - away * Tuning.RUCK_MEET_CLOSE * ratio
	if Tuning.RUCK_MEET_COMMON:
		out += common
	# What he gave up along the line (+ = his speed into the other man went down).
	var lost := toward_speed - out.dot(-away)
	velocity.x = out.x
	velocity.z = out.z
	if lost > 0.05:
		# The trunk takes the hit on physics (arms false: they stay on the tap, not loose), the legs carry on
		# under it: that is the collision you can see. _ruck_flight keeps the heading on the other man.
		take_knock(away * lost * Tuning.RUCK_MEET_REACT, TackleBalance.balance_loss(lost, 0.0, ratio), false,
			Vector3.INF, -away, by, false, false)
	if _animation != null:
		_animation.start_ruck_contact(by, away, Tuning.RUCK_MEET_TILT_DEG
			* clampf(lost / maxf(Tuning.RUCK_MEET_TILT_FULL_SPEED, 0.1), 0.35, 1.0))


## The two ruckmen meeting at the ball (Tuning's RUCK_COLLIDE_*), once a
## contest, from whichever taps first.
func _ruck_collide() -> void:
	if _ruck_collided:
		return
	var rival := _nearest_player(Tuning.RUCK_COLLIDE_DISTANCE, func(other: PlayerController) -> bool:
		return other.team != team and other.is_ruck_contestant())
	if rival == null:
		return
	_ruck_collided = true
	rival._ruck_collided = true
	var to_rival := rival.global_position - global_position
	to_rival.y = 0.0
	if to_rival.length_squared() < 0.0001:
		to_rival = -global_transform.basis.z
	var direction := to_rival.normalized()
	var ragdoll := Tuning.RUCK_COLLIDE_RAGDOLL and (_brain is HumanBrain or rival.brain() is HumanBrain)
	_ruck_jostle(-direction, ragdoll, rival)
	rival._ruck_jostle(direction, ragdoll, self)


## This ruckman's half of the meeting, knocked along `direction`.
func _ruck_jostle(direction: Vector3, ragdoll: bool, by: PlayerController) -> void:
	var going_up := _action == Tuning.Action.HIT_OUT \
		and _action_elapsed < Tuning.action_contact_time(Tuning.Action.HIT_OUT)
	if ragdoll and not going_up and _begin_ragdoll({
		"strength": Tuning.RUCK_COLLIDE_STRENGTH,
		"support": Tuning.RUCK_COLLIDE_SUPPORT,
		"impulse": direction * body_mass * Tuning.RUCK_COLLIDE_DRIVE,
		"bone": &"Chest",
		"contact_offset": Vector3.ZERO,
		"body_share": Tuning.RUCK_COLLIDE_BODY_SHARE,
		"partner": by,
		"velocity": Vector3(velocity.x, 0.0, velocity.z) + direction * Tuning.RUCK_COLLIDE_DRIVE,
		"mass_kg": body_mass,
		"max_time": Tuning.RUCK_COLLIDE_TIME,
		# Muscles chase the live animation, not the pose at contact
		# (PhysicsRagdoll.track_pose).
		"track": Tuning.STANDING_RAGDOLL_TRACKS,
	}):
		_stun_timer = maxf(_stun_timer, Tuning.RUCK_COLLIDE_TIME)
		return
	_knockback = direction * Tuning.RUCK_COLLIDE_PUSH
	var change := _knockback - Vector3(velocity.x, 0.0, velocity.z)
	take_knock(change, TackleBalance.balance_loss(change.length(), 0.0,
		by.body_mass / maxf(body_mass, 1.0)) if is_instance_valid(by) else 0.5, true)


## Right stick (brain), then left stick, then body-forward — see _begin's
## HIT_OUT capture.
func _hit_out_aim() -> Vector3:
	var aim := _brain.hit_out_aim(self)
	if aim.length_squared() > 0.0001:
		return aim
	return _wish_dir if _wish_dir.length_squared() > 0.0001 else -global_transform.basis.z


## The ball this player's hands are going for right now, or null: an A hold
## (`_mark_readying`), X's hands-out window or Y's leap, with the ball in the
## air and not yet caught. PlayerAnimation reads it every frame to reach the
## arms for the ball (CatchReach); gameplay never does, the tests that decide
## the catch are the ones above. Not while carrying, stunned or on the ragdoll.
func catch_reach_ball() -> Ball:
	if is_ragdolled() or _stun_timer > 0.0 or is_carrying():
		return null
	var going := _mark_readying or _running_mark_window > 0.0 \
		or _action == Tuning.Action.MARK_AGGRESSIVE \
		or (_action == Tuning.Action.MARK_SAFE_DIVE and not _action_fired)
	if not going:
		return null
	var ball := _live_ball()
	if not is_instance_valid(ball) or ball.is_held or not ball.is_airborne():
		return null
	return ball


## The one ball in the scene, found by group rather than a wired reference —
## every mode's Ball adds itself to the "ball" group (see Ball._ready()), so
## this needs no per-mode setup the way AIBrain.ball does.
## The match ball. Cached: this runs several times per player per tick and
## get_nodes_in_group allocates an array each call (2026-12-08, W1). Looked up
## again when the cached ball is freed or has left the tree.
static var _ball_cache: Ball = null


func _live_ball() -> Ball:
	if is_instance_valid(_ball_cache) and _ball_cache.is_inside_tree():
		return _ball_cache
	var nodes := get_tree().get_nodes_in_group(&"ball")
	_ball_cache = nodes[0] as Ball if not nodes.is_empty() else null
	return _ball_cache


# ── Disposal ─────────────────────────────────────────────────────────

## LT-hold-stance / RT-tap-execute (design brief's CONTROLS section), not
## the old single-button hold-then-release-to-fire: wants_kick() (LT) only
## ever charges and aims; wants_kick_execute() (RT) is the one thing that
## actually fires the kick. Releasing LT without ever tapping RT cancels —
## no kick, charge discarded — where the old model would have fired on
## release regardless.
##
## RT on its own (never having held LT this attempt) doesn't no-op any
## more — it hip-fires: whatever the body's facing, fixed power, extra
## scatter. Matches P1's actual structure for the aimed case (LT/enter_
## aim_mode gates the aim cursor there too, confirmed by re-reading it —
## this was never meant to lose that gate); the hip-fire option itself has
## no P1 equivalent, it's this project's own ADS-vs-hip-fire addition.
##
## True while no kick, handball or bounce can be started: an action is playing
## (the catch itself, for one), stunned, walking back off a mark, or running a
## set shot in. _update_charge does nothing through it, so a scripted kicker
## (AIBrain) must not count its hold down through it either.
func is_disposal_held_up() -> bool:
	# Held at the thighs, the arms are free: a handball can still go.
	if _action == Tuning.Action.TACKLE_HELD and _stun_timer <= 0.0 and _contest_free_arms():
		return false
	return _action != Tuning.Action.NONE or _stun_timer > 0.0 \
		or _mark_retreat_remaining > 0.0 or _set_shot_run_up_remaining > 0.0


func _update_charge(delta: float) -> void:
	# Still walking back off the mark — get off it before going at goal.
	# Handball and simply running are untouched, so "play on" stays
	# available the moment the retreat finishes; it's the set shot that has
	# to wait for it (Tuning.MARK_RETREAT_DISTANCE).
	# The same for a set shot's run-up: the kick's already been called for.
	if is_disposal_held_up():
		_handball_hold = -1.0
		_kick_trajectory.update_preview(false, Vector3.ZERO, Vector3.ZERO)
		return

	# In a contest with the arms free, the handball and nothing else.
	if _contest_role == ContestRole.CARRIER:
		_charging = false
		_kick_trajectory.update_preview(false, Vector3.ZERO, Vector3.ZERO)
		if _handball_hold < 0.0 and _brain.wants_handball() and is_carrying():
			_handball_hold = 0.0
		if _handball_hold >= 0.0:
			_step_handball_charge(delta)
		return

	# Set shot for goal: a tap of goal_set_shot, not a hold, so it needs its
	# own latch (_goal_set_shot_locked) to keep the kick-stance branch below
	# alive on every later frame exactly as if wants_kick() itself were
	# being held — see that var's own comment. Only arms within range and
	# while still under mark/free-kick protection (_can_take_goal_set_shot);
	# a stray press outside both does nothing, same as pressing kick_stance
	# this frame already not-carrying would.
	if _brain.wants_goal_set_shot() and is_carrying() and not _charging \
			and _can_take_goal_set_shot():
		_arm_goal_set_shot()

	if (_brain.wants_kick() or _goal_set_shot_locked) and is_carrying():
		if not _charging:
			_charging = true
			# Wherever the camera/crosshair is currently pointing, not body
			# facing — see _current_look_yaw(). Camera turned toward goals
			# while still running a different line, then pull the trigger:
			# the kick starts aimed at goals, not wherever your legs
			# happened to be carrying you.
			_kick_aim_yaw = _current_look_yaw()
			if _full_side_pad_aim():
				_kick_charge = Tuning.KICK_SIDE_AIM_START_REACH
		var override := _brain.kick_charge_override()
		if override >= 0.0 and not _full_side_pad_aim():
			# Power is wherever the trajectory line currently reaches to —
			# a gamepad's right stick sets it directly and live, not a
			# value that only ever ramps up with no way back down.
			_kick_charge = override
		elif not (_brain is HumanBrain):
			# AI has no stick/mouse to read a live position from, so it
			# keeps the original hold-duration ramp. A human on keyboard/
			# mouse gets a live, reversible read too now — see
			# _update_kick_aim(), just below, not a ramp at all any more.
			_kick_charge = minf(1.0, _kick_charge + delta / Tuning.KICK_CHARGE_TIME)
		_update_kick_aim(delta)
		if _brain.wants_kick_execute():
			_charging = false
			if _goal_set_shot_locked:
				# A set shot walks in first (Tuning.SET_SHOT_RUN_UP_*): the
				# run-up in _update_locomotion begins the kick at its end and
				# hands the camera back then. Charge and aim stay as set now.
				_set_shot_run_up_remaining = Tuning.SET_SHOT_RUN_UP_DISTANCE
				_set_shot_run_up_dir = _yaw_direction(_kick_aim_yaw)
			else:
				_cancel_goal_set_shot()
				_begin(Tuning.Action.KICK)
	elif _charging:
		# LT released without RT — cancel, no kick.
		_charging = false
		_cancel_goal_set_shot()
		_kick_charge = 0.0
	elif _brain.wants_kick_execute() and is_carrying():
		_hip_fire_kick = true
		_kick_charge = Tuning.KICK_HIP_FIRE_CHARGE
		# Fresh body-facing every time — deliberately _facing_yaw, not
		# _current_look_yaw(): hip-fire is specifically "didn't aim down
		# sights," so it stays tied to the body the way it always has,
		# not wherever the camera happens to be pointed. Also not whatever
		# _kick_aim_yaw was last left at by an earlier cancelled ADS
		# attempt — _kick_parameters() reads _kick_aim_yaw unconditionally,
		# so this is what actually makes a hip-fire go "wherever the
		# body's facing" rather than some stale aim.
		_kick_aim_yaw = _facing_yaw
		_begin(Tuning.Action.KICK)

	if _handball_hold < 0.0 and _brain.wants_handball() and is_carrying():
		_handball_hold = 0.0
	if _handball_hold >= 0.0:
		_step_handball_charge(delta)
	elif _brain.wants_bounce() and is_carrying():
		_begin(Tuning.Action.BOUNCE)

	# Only the human player gets the on-screen cue — an AI doesn't need to
	# see its own aim, and it'd be a lot of idle preview updates for
	# nothing on every AI-controlled player every frame.
	if _charging and _brain is HumanBrain:
		var params := _kick_parameters(_kick_charge)
		var curve := _curve_kick()
		if not curve.is_empty():
			params = _shape_curve_launch(params, curve)
		_kick_trajectory.update_preview(true, params.origin, params.launch_velocity,
			curve.get("spin", Vector3.ZERO))
	elif _handball_hold >= Tuning.HANDBALL_TAP_TIME and _brain is HumanBrain:
		# The same line for a handball being held (not for a tap: it would only flash).
		var power := handball_charge()
		var throw := _handball_launch(_assisted_handball_dir(_handball_stick_dir(), power), power)
		_kick_trajectory.update_preview(true, throw.origin, throw.launch_velocity, Vector3.ZERO)
	else:
		_kick_trajectory.update_preview(false, Vector3.ZERO, Vector3.ZERO)


## One tick of X held with the ball: the handball goes on the release, or by
## itself once the hold is as long as it gets. A brain that doesn't charge
## throws the stock handball on the press.
func _step_handball_charge(delta: float) -> void:
	if not is_carrying():
		_handball_hold = -1.0
		return
	var charges := Tuning.HANDBALL_CHARGE_ENABLED and _brain.charges_handball()
	if charges and _brain.handball_held() and _handball_hold < Tuning.HANDBALL_FULL_TIME:
		_handball_hold += delta
		return
	_handball_power = handball_charge() if charges else -1.0
	_handball_hold = -1.0
	if _contest_role == ContestRole.CARRIER and _action == Tuning.Action.TACKLE_HELD:
		_action = Tuning.Action.NONE
	_begin(Tuning.Action.HANDBALL)


## 0..1: how far between a tap and a full hold the handball being charged is.
func handball_charge() -> float:
	return clampf((_handball_hold - Tuning.HANDBALL_TAP_TIME)
		/ maxf(Tuning.HANDBALL_FULL_TIME - Tuning.HANDBALL_TAP_TIME, 0.01), 0.0, 1.0)


static func handball_speed(power: float) -> float:
	return Tuning.HANDBALL_SPEED if power < 0.0 \
		else lerpf(Tuning.HANDBALL_SPEED_SHORT, Tuning.HANDBALL_SPEED_LONG, power)


static func handball_angle(power: float) -> float:
	return Tuning.HANDBALL_ANGLE if power < 0.0 \
		else lerpf(Tuning.HANDBALL_ANGLE_SHORT, Tuning.HANDBALL_ANGLE_LONG, power)


## The handball that leaves the hands along `dir` at `power`: what _dispose
## throws and what the preview line draws.
func _handball_launch(dir: Vector3, power: float) -> Dictionary:
	return _launch_from(_ball_hold.global_position, dir, handball_angle(power), handball_speed(power))


## Right stick (or mouse, off the same look input the camera would
## otherwise be reading — see BroadcastCamera._is_target_aiming) swings
## the aim yaw independently of where the body is facing or heading. AI
## has nothing to feed this, and no camera assigned either (see
## _current_look_yaw()'s fallback), so it simply never moves past the
## body-forward snapshot _update_charge took when stance began — exactly
## its old always-body-forward kick, unchanged by any of this.
func _update_kick_aim(delta: float) -> void:
	if not (_brain is HumanBrain):
		# An AI (or drill) brain with a target: aim at it every frame of the
		# stance. Locked to body facing at stance start, a shot or pass
		# taken on the run went 9-12 deg off-line (goal_kick_check.gd).
		var target: Variant = _brain.kick_aim_point()
		if target is Vector3:
			_kick_aim_yaw = _aim_yaw_for_point(target)
		return
	if _full_side_pad_aim():
		_update_full_side_aim(delta)
		_apply_aim_assist(delta)
		return
	var stick := InputManager.get_look_vector()
	var mouse := InputManager.take_mouse_look()
	_kick_aim_yaw -= stick.x * deg_to_rad(Tuning.KICK_AIM_YAW_SPEED) * delta \
		+ deg_to_rad(mouse.x)
	if InputManager.device != InputManager.Device.GAMEPAD:
		# No stick position for kick_charge_override() to read on keyboard
		# (see that function) — power comes from here instead, the same
		# per-axis split as aim yaw just above: arrow up/down is a held
		# rate (stick.y, the same vector's other axis, paced the same as
		# the hold-ramp everyone else still uses), mouse is a raw
		# per-frame delta. Both push the reach up AND down live, same
		# spirit as a gamepad's stick position — replaces holding K alone
		# auto-ramping power up with no way back down.
		_kick_charge = clampf(_kick_charge
			+ stick.y * delta / Tuning.KICK_CHARGE_TIME
			- mouse.y * Tuning.KICK_MOUSE_REACH_SENSITIVITY, 0.0, 1.0)
	_apply_aim_assist(delta)


## Where the camera (and the on-screen crosshair — see KickCrosshair,
## instantiated by whichever mode owns this scene) is currently pointing,
## flattened to yaw. What a freshly-entered aim stance snaps to instead of
## body facing — see _update_charge. Falls back to _facing_yaw with no
## camera assigned (AI, and this node under test headless — same reasoning
## HumanBrain.wish_direction's own camera fallback documents) or if the
## camera happens to be looking close enough to straight down/up that a
## flattened forward has nothing meaningful left to point along.
##
## Also falls back to _facing_yaw in BroadcastCamera.Mode.FULL_SIDE: that
## rig looks across the field at the play from a fixed side-on mount, not
## wherever the player means to kick, so its forward is meaningless as an
## aim base there (playtest report: the aim/trajectory snapped toward the
## far side of the field — the camera's own forward, rendered dead ahead
## on screen since screen centre always *is* camera forward — rather than
## anywhere near the body's own facing). Body facing is exactly what the
## stick/mouse then swings away from in _update_kick_aim regardless of
## camera mode, so this is the one spot that needs to know about FULL_SIDE
## at all.
## Tuning's "Full-side kick aim": a human on a gamepad with the full-side
## camera points the kick instead of turning it.
func _full_side_pad_aim() -> bool:
	return _brain is HumanBrain and InputManager.device == InputManager.Device.GAMEPAD \
		and is_instance_valid(camera_rig) and camera_rig.mode == BroadcastCamera.Mode.FULL_SIDE


func _update_full_side_aim(delta: float) -> void:
	var stick := InputManager.get_look_vector()
	var push := stick.length()
	if push < Tuning.KICK_SIDE_AIM_DEADZONE or not is_instance_valid(camera):
		return   # at rest: the line stays where it was left
	var forward := -camera.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.000001:
		return
	forward = forward.normalized()
	var right := Vector3(-forward.z, 0.0, forward.x)
	var dir := right * stick.x + forward * stick.y
	var target_yaw := atan2(-dir.x, -dir.z)
	_kick_aim_yaw = lerp_angle(_kick_aim_yaw, target_yaw, minf(1.0, Tuning.KICK_SIDE_AIM_TURN_RATE * delta))
	_kick_charge = remap(minf(push, 1.0), Tuning.KICK_SIDE_AIM_DEADZONE, 1.0,
		Tuning.KICK_SIDE_AIM_MIN_REACH, 1.0)


func _current_look_yaw() -> float:
	if not is_instance_valid(camera):
		return _facing_yaw
	if is_instance_valid(camera_rig) and camera_rig.mode == BroadcastCamera.Mode.FULL_SIDE:
		return _facing_yaw
	var forward := -camera.global_transform.basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.000001:
		return _facing_yaw
	return atan2(-forward.x, -forward.z)


## Soft pull toward the nearest teammate roughly in the aim direction — a
## per-frame blend toward their angle, not a snap-to (design brief: "not
## lock on but a small aim assist"). Ported from P1's apply_aim_assist:
## same k = min(1, STRENGTH * dt) blend fraction: dimensionless, so it
## carries over even though P1 blends a 2D screen cursor and this blends
## a yaw angle. Gamepad only, matching P1's controller-only gate — a
## mouse already points exactly where aimed, so assist would only fight
## it, and it's the stick's indirection this is actually compensating for.
##
## Off during a set shot: the target is the goal, and the assist was
## dragging the aim toward whichever teammate drifted into the cone
## (playtest: "it was following a player walk as I was in set shot mode").
func _apply_aim_assist(delta: float) -> void:
	if InputManager.device != InputManager.Device.GAMEPAD or _goal_set_shot_locked:
		return
	var pick := _pick_kick_receiver()
	if pick.is_empty():
		return
	var to_target: Vector3 = (pick.point as Vector3) - _boot_point.global_position
	to_target.y = 0.0
	if to_target.length_squared() < 0.0001:
		return
	var target_yaw := atan2(-to_target.x, -to_target.z)
	var k := minf(1.0, Tuning.KICK_AIM_ASSIST_STRENGTH * delta)
	_kick_aim_yaw = lerp_angle(_kick_aim_yaw, target_yaw, k)


## The teammate a kick at the current aim and charge would go to, with the
## point to aim at: the nearest within KICK_AIM_ASSIST_RANGE whose lead point
## (PassLead: where they'll be when the ball gets there, so a runner is
## aimed ahead of) is within KICK_AIM_ASSIST_CONE_DEG of the *current* aim
## direction. The cone gates it to "roughly where you're already pointing",
## same spirit as P1's radius gate around the cursor, adapted from
## screen-space pixels to a world-space angle. The cone is measured to the
## lead point, so aiming at the space a runner is heading into still picks
## him. Empty if nobody qualifies. The flight is read off the same flight
## model the aiming line draws (KickTrajectory._simulate) at the live charge,
## so the lead always matches the line on screen.
func _pick_kick_receiver() -> Dictionary:
	if _kick_trajectory == null:
		return {}
	var params := _kick_parameters(_kick_charge)
	var points: Array[Vector3] = _kick_trajectory._simulate(params.origin, params.launch_velocity)
	var origin: Vector3 = params.origin
	var flight := func(distance: float) -> float:
		return PassLead.kick_time(points, origin, distance)
	return _pick_receiver(_yaw_direction(_kick_aim_yaw), Tuning.KICK_AIM_ASSIST_CONE_DEG,
		Tuning.KICK_AIM_ASSIST_RANGE, flight, Tuning.action_contact_time(Tuning.Action.KICK))


## Shared by the kick and handball picks: the nearest teammate (by the
## distance to his lead point) inside `cone_deg` of `dir` and `max_range`.
## `flight` maps a flat distance to the ball's flight time, `delay` is the
## time from the press to the ball leaving the hand or boot. With `wanted` >= 0
## (a charged handball) the pick is the one nearest that distance instead, and
## none further from it than HANDBALL_ASSIST_SLACK.
func _pick_receiver(dir: Vector3, cone_deg: float, max_range: float,
		flight: Callable, delay: float, wanted := -1.0) -> Dictionary:
	var cone := deg_to_rad(cone_deg)
	var best := {}
	var best_score := INF
	for other in PlayerRegistry.all():
		if other == self or other.team != team or other.is_ragdolled():
			continue
		var point := PassLead.lead_point(global_position, other.global_position,
			other.velocity, flight, delay)
		var to_point := point - global_position
		to_point.y = 0.0
		var dist := to_point.length()
		if dist < 0.01 or dist > max_range:
			continue
		var score := dist if wanted < 0.0 else absf(dist - wanted)
		if score > best_score or (wanted >= 0.0 and score > Tuning.HANDBALL_ASSIST_SLACK):
			continue
		if dir.angle_to(to_point / dist) > cone:
			continue
		best_score = score
		best = {"mate": other, "point": point}
	return best


## Where the left stick points a handball (body facing if it's neutral),
## flat and unit length. Read off the brain, not _wish_dir: standing on a
## mark returns from movement before the stick is read, so _wish_dir there is
## still the run you marked on and a handball off the mark went that way
## whatever you held (found 2026-11-02 in the kicking-circuit drill, C's
## handball to A).
func _handball_stick_dir() -> Vector3:
	var wish := _brain.wish_direction(self)
	wish.y = 0.0
	if wish.length_squared() > 0.0001:
		return wish.normalized()
	var forward := -global_transform.basis.z
	forward.y = 0.0
	return forward.normalized()


## The teammate a handball in `stick_dir` would go to, with its lead point.
## `power` < 0 is the stock handball: the nearest in the cone.
func _pick_handball_receiver(stick_dir: Vector3, power := -1.0) -> Dictionary:
	var carried := Vector3(velocity.x, 0.0, velocity.z) * Tuning.DISPOSAL_MOMENTUM_TRANSFER
	var speed := handball_speed(power)
	var angle := handball_angle(power)
	var flight := func(distance: float) -> float:
		return PassLead.handball_time(distance, stick_dir, carried, speed, angle)
	var wanted := -1.0 if power < 0.0 \
		else lerpf(Tuning.HANDBALL_RANGE_SHORT, Tuning.HANDBALL_RANGE_LONG, power)
	return _pick_receiver(stick_dir, Tuning.PASS_ASSIST_HANDBALL_CONE_DEG,
		Tuning.PASS_ASSIST_HANDBALL_RANGE, flight,
		Tuning.action_contact_time(Tuning.Action.HANDBALL), wanted)


## A human's handball turned PASS_ASSIST_HANDBALL_BLEND of the way from the
## stick onto the lead point of the teammate in its cone. Everyone else's
## (an AI aims by turning onto its receiver, AIBrain._pass_to) is the stick
## as given, and so is a handball with nobody in the cone.
func _assisted_handball_dir(stick_dir: Vector3, power := -1.0) -> Vector3:
	if not (_brain is HumanBrain) or PassLead.handball_blend <= 0.0:
		return stick_dir
	var pick := _pick_handball_receiver(stick_dir, power)
	if pick.is_empty():
		return stick_dir
	var to_point: Vector3 = (pick.point as Vector3) - global_position
	to_point.y = 0.0
	if to_point.length_squared() < 0.0001:
		return stick_dir
	return stick_dir.slerp(to_point.normalized(), PassLead.handball_blend).normalized()


## Refreshes pass_target() / pass_lead_point(): in kick stance, the kick
## pick; otherwise the handball pick off the stick. A human who is carrying
## and on his feet only.
func _update_pass_target() -> void:
	_pass_target = null
	if not (_brain is HumanBrain) or not is_carrying() or is_ragdolled() or _stun_timer > 0.0:
		return
	# Not charging, the marker shows who a tap would find.
	var power := -1.0
	if Tuning.HANDBALL_CHARGE_ENABLED and _brain.charges_handball():
		power = handball_charge() if _handball_hold >= 0.0 else 0.0
	var pick := _pick_kick_receiver() if _charging \
		else _pick_handball_receiver(_handball_stick_dir(), power)
	if pick.is_empty():
		return
	_pass_target = pick.mate
	_pass_lead = pick.point


## The teammate a disposal would go to right now, or null (PassTargetMarker).
func pass_target() -> PlayerController:
	return _pass_target if is_instance_valid(_pass_target) else null


## Where that disposal is aimed: the teammate's lead point.
func pass_lead_point() -> Vector3:
	return _pass_lead


## The charge and the point for a kick to `receiver` by a scripted kicker
## (AIBrain): the charge that reaches the receiver's lead point by the same
## flight model the aiming line draws, and that point. `release_delay` is
## the time before the kick is struck, beyond the charge hold and the
## action's own wind-up. Two passes of charge-then-lead settle it. With
## PASS_LEAD_ENABLED off the point is where the receiver stands.
func pass_kick_for(receiver: PlayerController, release_delay: float) -> Dictionary:
	var point := receiver.global_position
	var charge := Tuning.AI_PASS_KICK_CHARGE
	for i in 2:
		charge = charge_for_distance(Vector2(point.x - global_position.x,
			point.z - global_position.z).length())
		point = kick_lead_point(receiver, charge, release_delay + Tuning.KICK_CHARGE_TIME * charge)
	return {"charge": charge, "point": point}


## The lead point of `receiver` for a kick struck `release_delay` seconds
## from now at `charge`: the hold still to run, plus the action's wind-up
## to the boot meeting the ball, plus the flight. One flight simulation.
func kick_lead_point(receiver: PlayerController, charge: float, release_delay: float) -> Vector3:
	var params := _kick_parameters(charge, false)
	var points: Array[Vector3] = _kick_trajectory._simulate(params.origin, params.launch_velocity)
	var origin: Vector3 = params.origin
	var flight := func(distance: float) -> float:
		return PassLead.kick_time(points, origin, distance)
	return PassLead.lead_point(global_position, receiver.global_position, receiver.velocity,
		flight, release_delay + Tuning.action_contact_time(Tuning.Action.KICK))


## The lead point of `receiver` for a handball this player throws
## `release_delay` seconds from now (AIBrain's turn-then-release).
func handball_lead_point(receiver: PlayerController, release_delay: float) -> Vector3:
	var toward := receiver.global_position - global_position
	toward.y = 0.0
	var dir := toward.normalized() if toward.length_squared() > 0.0001 else -global_transform.basis.z
	var carried := Vector3(velocity.x, 0.0, velocity.z) * Tuning.DISPOSAL_MOMENTUM_TRANSFER
	var flight := func(distance: float) -> float:
		return PassLead.handball_time(distance, dir, carried)
	return PassLead.lead_point(global_position, receiver.global_position, receiver.velocity,
		flight, release_delay + Tuning.action_contact_time(Tuning.Action.HANDBALL))


func is_kick_aiming() -> bool:
	return _charging


## True from the moment a KICK's swing begins until the ball actually
## leaves at its contact instant — see _update_smother, which reads this
## alongside is_kick_aiming() to find a target whose kick can still be
## blocked.
func is_mid_kick_swing() -> bool:
	return _action == Tuning.Action.KICK and not _action_fired


func is_mark_readying() -> bool:
	return _mark_readying


## The mark tier this player has already committed to and that hasn't
## resolved yet: MARK_SAFE while A is held, MARK_AGGRESSIVE from the Y jump
## until its contact frame. NONE otherwise (Running resolves on its own
## press frame, so there is nothing in between to report). MarkPrompt reads
## this so the badge shows the button actually pressed, not whichever tier
## live_mark_prompt() would recommend (playtest: "Y still comes up" while
## holding A).
func committed_mark_tier() -> Tuning.Action:
	if _mark_readying:
		return Tuning.Action.MARK_SAFE
	if _action == Tuning.Action.MARK_AGGRESSIVE and not _action_fired:
		return Tuning.Action.MARK_AGGRESSIVE
	if _action == Tuning.Action.MARK_SAFE_DIVE and not _action_fired:
		return Tuning.Action.MARK_SAFE
	return Tuning.Action.NONE


func protected_seconds() -> float:
	return _protected_timer


func _yaw_direction(yaw: float) -> Vector3:
	return Vector3(-sin(yaw), 0.0, -cos(yaw))


func _begin(action: Tuning.Action) -> void:
	if _action != Tuning.Action.NONE:
		return
	if action == Tuning.Action.HANDBALL:
		# "Toward wherever Left stick is currently held" (CONTROLS section),
		# captured now rather than at _dispose()'s later contact time, and
		# falling back to body-forward if the stick is neutral at the
		# instant of the press. Read off the brain, not _wish_dir: standing
		# on a mark returns from movement before the stick is read, so
		# _wish_dir there is still the run you marked on and a handball off
		# the mark went that way whatever you held (found 2026-11-02 in the
		# kicking-circuit drill, C's handball to A).
		_handball_aim_dir = _assisted_handball_dir(_handball_stick_dir(), _handball_power)
	elif action == Tuning.Action.HIT_OUT:
		# Captured on the RB press so a ruckman can palm it to a runner
		# rather than only straight off the body: the right stick for a
		# human (PlayerBrain.hit_out_aim — playtest: RB + right stick, so
		# the left stick stays free to move), else the left stick, else
		# body-forward. _resolve_hit_out re-reads the right stick at
		# contact, so a flick during the leap still counts.
		_hit_out_aim_dir = _hit_out_aim()
	_action = action
	_action_elapsed = 0.0
	_action_fired = false
	_animation.play_action(action)
	action_started.emit(action)


## Disposal fires partway through its animation, not at the start and not
## at the end — the boot meets the ball when the boot meets the ball.
## Right now the contact instant is a constant that the placeholder
## animation is generated to match; once real Mixamo animations land, it
## becomes a call track on the animation itself and these constants go
## away. The rest of this function does not change either way.
func _update_action(delta: float) -> void:
	if _action == Tuning.Action.NONE:
		return
	# A contest's TACKLE_GRAB / TACKLE_HELD lasts as long as the fight does.
	if _contest_role != ContestRole.NONE and (_action == Tuning.Action.TACKLE_GRAB
			or _action == Tuning.Action.TACKLE_HELD):
		return
	_action_elapsed += delta

	var contact := Tuning.action_contact_time(_action)
	if _action == Tuning.Action.MARK_AGGRESSIVE:
		# The leap's hands are up across the top of the jump, not at one
		# instant (Tuning.MARK_AGGRESSIVE_CATCH_WINDOW).
		var window := Tuning.MARK_AGGRESSIVE_CATCH_WINDOW
		if not _action_fired and _action_elapsed >= contact - window:
			_action_fired = _resolve_aggressive_mark(_action_elapsed >= contact + window)
	elif _action == Tuning.Action.MARK_SAFE_DIVE:
		# Same shape as the leap: the hands are out across the stretch.
		var dive_window := Tuning.MARK_DIVE_CATCH_WINDOW
		if not _action_fired and _action_elapsed >= contact - dive_window:
			_action_fired = _resolve_dive_mark(_action_elapsed >= contact + dive_window)
	elif not _action_fired and _action_elapsed >= contact:
		_action_fired = true
		match _action:
			Tuning.Action.HIT_OUT:
				_resolve_hit_out()
			Tuning.Action.MARK_SAFE, Tuning.Action.MARK_RUNNING, \
					Tuning.Action.MARK_SAFE_MISS, Tuning.Action.MARK_RUNNING_MISS, \
					Tuning.Action.TACKLED, Tuning.Action.TACKLE_GRAB, Tuning.Action.SMOTHERED, \
					Tuning.Action.SMOTHER_DIVE, Tuning.Action.TACKLE_HELD, \
					Tuning.Action.TACKLE_TAKEDOWN, Tuning.Action.KNOCKED_BACK, \
					Tuning.Action.TACKLE_SLING, Tuning.Action.MARK_SAFE_KNEE:
				pass   # already resolved in _update_marking()/_get_tackled()/_get_smothered(); this leg is cosmetic only
			_:
				_dispose()

	if _action_elapsed >= Tuning.action_duration(_action):
		_action = Tuning.Action.NONE
		_action_elapsed = 0.0


## Shared elevation/speed -> direction/launch_velocity math every
## disposal action goes through, so kicks, handballs and bounces can't
## quietly diverge in how "how hard, how high" becomes a velocity.
## `horizontal_dir` is the caller's aim source made explicit (kick: the
## free-aim yaw; handball: wherever the stick was held; bounce: body
## facing) — this function no longer assumes body-forward itself, so it
## can't quietly default to the wrong source for whichever action is
## calling it.
func _launch_from(origin: Vector3, horizontal_dir: Vector3, elevation_deg: float,
		speed_out: float, carry_momentum := true) -> Dictionary:
	var elevation := deg_to_rad(elevation_deg)
	var direction := (horizontal_dir * cos(elevation) + Vector3.UP * sin(elevation)).normalized()

	# Carry the player's own momentum into the ball, the way it actually
	# works — a kick on the run goes further than the same kick standing.
	# Not a set shot's: its run-up is the routine, and the kick goes where
	# the standing stance's cue showed (Tuning.SET_SHOT_RUN_UP_*).
	var carried_momentum := Vector3(velocity.x, 0.0, velocity.z) \
		* Tuning.DISPOSAL_MOMENTUM_TRANSFER if carry_momentum else Vector3.ZERO
	return {
		"origin": origin,
		"launch_velocity": direction * speed_out + carried_momentum,
	}


## The exact KICK launch a release at `charge` (0..1) would produce, sans
## accuracy error — the aimed path, not the executed one. Called both by
## the on-screen trajectory cue (every frame while charging, see
## _update_charge) and by _dispose() (once, at execute) so the two can
## never disagree about what "the aim" actually is. Direction comes from
## _kick_aim_yaw, not body facing — see _update_kick_aim.
func _kick_parameters(charge: float, carry_momentum := true) -> Dictionary:
	var elevation_deg := lerpf(Tuning.KICK_MIN_ANGLE, Tuning.KICK_MAX_ANGLE, charge)
	var speed_out := lerpf(Tuning.KICK_MIN_SPEED, Tuning.KICK_MAX_SPEED, charge) * kick_power_scale
	var aim_yaw := _kick_aim_yaw
	var goal := _goal_aim(aim_yaw)
	if not goal.is_empty():
		aim_yaw = float(goal.yaw)
	return _launch_from(_boot_point.global_position, _yaw_direction(aim_yaw),
		elevation_deg, speed_out, carry_momentum)


## The goal-aim assist (Tuning's KICK_GOAL_AIM_ASSIST), or {} when the aim isn't a
## shot at goal. A human's aim line that crosses the goal line between the posts
## (plus KICK_GOAL_AIM_MARGIN each side) is drawn toward the centre of the goal by
## KICK_GOAL_AIM_PULL, more when the body is square-on to the aim (a kicker
## facing up or down the ground who has swung the stick round to goals). Returns
## the pulled yaw. Read by _kick_parameters, so the aiming line and the kick
## agree, and by _apply_kick_accuracy, which cuts the random error for it.
func _goal_aim(aim_yaw: float) -> Dictionary:
	if not Tuning.KICK_GOAL_AIM_ASSIST or not (_brain is HumanBrain) or _hip_fire_kick:
		return {}
	var attack_x := 1.0 if team == Tuning.Team.HOME else -1.0
	var to_goal := Vector3(attack_x * Tuning.FIELD_HALF_LENGTH, 0.0, 0.0) - _boot_point.global_position
	to_goal.y = 0.0
	var dist := to_goal.length()
	if dist < Tuning.KICK_GOAL_AIM_MIN_DISTANCE:
		return {}
	var centre_yaw := atan2(-to_goal.x, -to_goal.z)
	var half := atan2(Tuning.GOAL_POST_SEPARATION * 0.5 + Tuning.KICK_GOAL_AIM_MARGIN, dist)
	var off := angle_difference(centre_yaw, aim_yaw)
	if absf(off) > half:
		return {}
	var side_on := clampf(rad_to_deg(absf(angle_difference(_facing_yaw, aim_yaw))) / 90.0, 0.0, 1.0)
	var pull := lerpf(Tuning.KICK_GOAL_AIM_PULL, Tuning.KICK_GOAL_AIM_PULL_SIDE_ON, side_on)
	return {"yaw": centre_yaw + off * (1.0 - pull)}


## Rotates the whole resultant launch vector (aim + carried momentum
## together) by a random amount rather than re-deriving it, so a spread
## kick goes off-line, not further or shorter. Shared by the two things
## that make a kick less than pinpoint — skill (_apply_kick_accuracy) and
## not having aimed down sights at all (the hip-fire spread in
## _dispose()) — so neither can quietly drift out of sync with the other
## about what "how far off" actually means.
func _apply_spread(launch: Dictionary, right: Vector3, spread_deg: float) -> Dictionary:
	if spread_deg <= 0.0:
		return launch
	var spread := deg_to_rad(spread_deg)
	launch.launch_velocity = (launch.launch_velocity as Vector3) \
		.rotated(Vector3.UP, randf_range(-spread, spread)) \
		.rotated(right, randf_range(-spread, spread) * 0.5)
	return launch


## Random aim error from the character's own skill, rolled fresh here
## rather than while charging — the trajectory cue can't show it because
## it isn't knowable ahead of the actual kick. Zero at kick_accuracy ==
## 1.0, up to KICK_ACCURACY_MAX_SPREAD_DEG at 0.0.
func _apply_kick_accuracy(launch: Dictionary, right: Vector3) -> Dictionary:
	var spread_deg := Tuning.KICK_ACCURACY_MAX_SPREAD_DEG \
		* (1.0 - clampf(kick_accuracy, 0.0, 1.0))
	if not _goal_aim(_kick_aim_yaw).is_empty():
		spread_deg *= Tuning.KICK_GOAL_SPREAD_SCALE
	return _apply_spread(launch, right, spread_deg)


func _dispose() -> void:
	if not is_carrying():
		_kick_charge = 0.0
		return

	var ball := _carried_ball
	var right := global_transform.basis.x

	var launch: Dictionary
	var spin: Vector3

	match _action:
		Tuning.Action.KICK:
			launch = _kick_parameters(_kick_charge, not _set_shot_kick)
			_set_shot_kick = false
			# Backspin: the top of the ball travels backwards, which for a
			# ball moving along `forward` is a positive spin about `right`.
			spin = right * Tuning.KICK_BACKSPIN
			# Snap / banana (6Z): flatter, softer, and sidespin for the bend.
			var curve := _curve_kick()
			last_kick_curve = curve.get("kind", &"")
			if not curve.is_empty():
				launch = _shape_curve_launch(launch, curve)
				spin = right * Tuning.KICK_BACKSPIN * Tuning.KICK_CURVE_BACKSPIN_KEEP + curve.spin
			launch = _apply_kick_accuracy(launch, right)
			if _hip_fire_kick:
				launch = _apply_spread(launch, right, Tuning.KICK_HIP_FIRE_SPREAD_DEG)
			_hip_fire_kick = false
		# A handball and a bounce leave from where the hands have the ball
		# (_ball_hold), not CarryPoint by the hip: with the ball drawn in the
		# hands, launching from the hip jumped it 0.33-0.38 m back at release.
		Tuning.Action.HANDBALL:
			launch = _handball_launch(_handball_aim_dir, _handball_power)
			_handball_power = -1.0
			spin = right * Tuning.HANDBALL_SPIN
		Tuning.Action.BOUNCE:
			launch = _launch_from(_ball_hold.global_position, -global_transform.basis.z,
				Tuning.BOUNCE_ANGLE, Tuning.BOUNCE_SPEED)
			spin = right * Tuning.HANDBALL_SPIN
		_:
			return

	var origin: Vector3 = launch.origin
	var launch_velocity: Vector3 = launch.launch_velocity
	var flight := launch_velocity.normalized()

	# Placed while the ball is still frozen, then launched — a rigid body
	# should not be teleported once it is awake. Pointing the long axis
	# along the flight path matters because the hull is a spheroid: how
	# the ball is oriented on the way down changes how it lands.
	var up_reference := Vector3.UP if absf(flight.y) < 0.98 else Vector3.FORWARD
	ball.global_transform = Transform3D(Basis.looking_at(-flight, up_reference), origin)
	ball.launch(launch_velocity, launch_velocity.length(), spin, self,
		_action == Tuning.Action.KICK, _action == Tuning.Action.BOUNCE,
		_action == Tuning.Action.HANDBALL)

	_carried_ball = null
	_legal_mark_set_shot = false
	_carry_distance = 0.0
	# Your own bounce is gated by the ball instead — it's yours again once
	# it's back up (Ball.awaiting_own_bounce), not after a fixed wait.
	_gather_cooldown = 0.0 if _action == Tuning.Action.BOUNCE else Tuning.GATHER_COOLDOWN
	_protected_timer = 0.0   # playing on forfeits stand-the-mark protection
	_release_frozen_opponents()
	if _action != Tuning.Action.BOUNCE:
		MatchState.possession = Tuning.Team.NONE
	if _brain is HumanBrain:
		InputManager.rumble(Tuning.RUMBLE_KICK)
	ball_disposed.emit(_action)
	_kick_charge = 0.0


# ── Fend-off, fist, curve kicks (6Y, 6Z) ─────────────────────────────

## RB while carrying (6Y): a straight arm out for Tuning.FEND_DURATION. It
## only changes how a tackle landing in that window resolves (fend_impact);
## the arm itself is PlayerAnimation's (set_fend_target).
func _update_fend() -> void:
	if not is_carrying() or _stun_timer > 0.0 or is_ragdolled() or _contest_role != ContestRole.NONE:
		_fend_timer = 0.0
		_end_fend_hold()
		return
	if _fend_timer > 0.0 or _fend_hold_age >= 0.0:
		_update_fend_contact()
		return
	if _fend_cooldown > 0.0 or not _brain.wants_fend():
		return
	_fend_timer = Tuning.FEND_DURATION
	_fend_cooldown = Tuning.FEND_COOLDOWN
	_fend_shoved = false
	_update_fend_contact()


## Every frame of a fend: the arm goes to whoever is nearest now (a tackler
## closing in, not just whoever was near at the press), and the first
## opponent inside Tuning.FEND_CONTACT_REACH in front of the carrier is
## shoved back (receive_fend). That's the palm in the chest you can see; a
## tackle already landing is still the tackle model's (fend_impact).
func _update_fend_contact() -> void:
	var other := _nearest_opponent_within(Tuning.FEND_TARGET_RANGE)
	var lock := _fend_lock_ok()
	if lock and _fend_hold_age >= 0.0 and is_instance_valid(_fend_hold_target):
		other = _fend_hold_target   # the palm stays on the man it landed on
	if _animation != null:
		_animation.set_fend_target(other)
	if _fend_shoved or other == null or not other.can_be_fended():
		return
	# The palm lands when the arm gets there (PlayerAnimation's strike), not on
	# the first frame of the press.
	if Tuning.FEND_STRIKE and Tuning.FEND_DURATION - _fend_timer < Tuning.FEND_SHOVE_AT:
		return
	var to_other := other.global_position - global_position
	to_other.y = 0.0
	var facing := -global_transform.basis.z
	facing.y = 0.0
	if to_other.length() > Tuning.FEND_CONTACT_REACH or to_other.length_squared() < 0.0001 \
			or facing.length_squared() < 0.0001:
		return
	if rad_to_deg(facing.normalized().angle_to(to_other.normalized())) > Tuning.FEND_ARC_DEG:
		return
	if lock:
		# Not before the palm is really on his chest: the man running in is met by an arm
		# that is out and waiting.
		if _animation.fend_palm_gap() > Tuning.FEND_PALM_TOUCH:
			return
		_fend_shoved = true
		_begin_fend_hold(other, to_other.normalized())
		return
	_fend_shoved = true
	other.receive_fend(to_other.normalized(), self)


## Whether this carrier fends with the lock (Tuning.FEND_LOCK): only on the models that
## have the strike (Tuning.FEND_STRIKE_MODELS) and measured hands.
func _fend_lock_ok() -> bool:
	return Tuning.FEND_LOCK and _animation != null and _animation.fend_strike_model()


## The palm has landed: hold it there (this side), stop and walk back the man it is on.
func _begin_fend_hold(other: PlayerController, line: Vector3) -> void:
	_fend_hold_age = 0.0
	_fend_hold_target = other
	_fend_hold_speed = Vector2(velocity.x, velocity.z).length()
	other.receive_fend_hold(line, self)


## The hold's clock, every tick: it ends on time, when the arm has folded (he has come
## in to FEND_LOCK_MIN_GAP), when the man is gone (tackled, down, someone else's) or when
## the carrier is no longer able to fend. The man's side follows the carrier's.
func _tick_fend_hold(delta: float) -> void:
	if _fend_hold_age >= 0.0:
		_fend_hold_age += delta
		var other := _fend_hold_target
		var done := _fend_hold_age >= Tuning.FEND_LOCK_TIME or not is_instance_valid(other) \
			or not is_carrying() or is_ragdolled()
		if not done:
			var gap := other.global_position - global_position
			gap.y = 0.0
			done = gap.length() < Tuning.FEND_LOCK_MIN_GAP or other.is_ragdolled()
		if done:
			# On time (the arm still out, the man still there): the palm lets go with a last shove.
			if _fend_hold_age >= Tuning.FEND_LOCK_TIME and is_instance_valid(other) and is_carrying() \
					and not other.is_ragdolled():
				other.fend_release_push()
				_fend_release_timer = Tuning.FEND_RELEASE_TIME
			_end_fend_hold()
	if _fend_held_age >= 0.0:
		_fend_held_age += delta
		var by := _fend_held_by
		if is_ragdolled() or not is_instance_valid(by) or by._fend_hold_target != self \
				or by._fend_hold_age < 0.0:
			_fend_held_age = -1.0
			_fend_held_by = null


func _end_fend_hold() -> void:
	_fend_hold_age = -1.0
	_fend_hold_target = null


## The man the palm is on: he was running at the carrier at `closing` m/s along `line`
## (carrier to him). Taken out over FEND_ARREST_TIME, then he is walked back along it
## (fend_hold_speed). The trunk takes the landing on physics, so it lurches on into the palm
## and rocks back while the legs have stopped.
func receive_fend_hold(line: Vector3, by: PlayerController) -> void:
	var ratio := clampf(by.body_mass / maxf(body_mass, 1.0),
		Tuning.FEND_SHOVE_MASS_RATIO.x, Tuning.FEND_SHOVE_MASS_RATIO.y)
	var flat := Vector3(velocity.x, 0.0, velocity.z)
	_fend_held_dir = line
	_fend_held_closing = maxf(-flat.dot(line), 0.0)
	_fend_held_push = Tuning.FEND_PUSH_BACK * ratio
	_fend_held_by = by
	_fend_held_age = 0.0
	_knockback = Vector3.ZERO
	_shove_push_timer = 0.0
	var knock := Tuning.FEND_KNOCK_SPEED * ratio
	# The legs stop now; the trunk starts at a share of the pace he came in at, not all of it:
	# stopped dead, a runner's chest still carries on into the palm, but not onto the man's
	# shoulder. His arms stay where the run had them (arms false: PlayerAnimation's held-arms pass
	# puts them out and rocks the trunk back, see Tuning.FEND_HELD_ARMS and FEND_HELD_ROCK_*).
	velocity.x = 0.0
	velocity.z = 0.0
	take_knock(line * knock, TackleBalance.balance_loss(knock + _fend_held_closing * 0.5, 0.0, 1.0), false,
		flat * Tuning.FEND_LOCK_LURCH, -line, null, true, false)
	_stun_timer = maxf(_stun_timer, Tuning.FEND_LOCK_TIME + Tuning.FEND_AFTER_STUN)


## The hold is over on time: one last shove along the line, off the palm (Tuning's FEND_RELEASE_PUSH).
func fend_release_push() -> void:
	if _fend_held_age < 0.0:
		return
	_fend_held_age = -1.0
	_fend_held_by = null
	_knockback = _fend_held_dir * Tuning.FEND_RELEASE_PUSH
	_release_shove = true
	_shove_push_timer = Tuning.FEND_RELEASE_TIME


## His speed along the line from the carrier (+ away from him) `age` seconds into the hold:
## the `closing` speed he came in at brought to nothing over FEND_ARREST_TIME, then up to
## `push` and back down to nothing by FEND_LOCK_TIME, so he is walked back, not thrown.
static func fend_hold_speed(age: float, closing: float, push: float) -> float:
	var arrest := maxf(Tuning.FEND_ARREST_TIME, 0.01)
	if age < arrest:
		return lerpf(-closing, 0.0, smoothstep(0.0, 1.0, age / arrest))
	var u := clampf((age - arrest) / maxf(Tuning.FEND_LOCK_TIME - arrest, 0.01), 0.0, 1.0)
	return push * smoothstep(0.0, 0.25, u) * (1.0 - smoothstep(0.25, 1.0, u))


## The same hold as a stumble (Tuning.FEND_STUMBLE): the closing speed is taken out over
## FEND_ARREST_TIME as before, then he is walked back in the short stepping surges of
## FEND_STUMBLE_STEPS, each a bump of sin^2 over its length with the legs shuffling at
## FEND_STUMBLE_FLOOR of the push between them, the floor easing in and out with the hold. The
## first step is the biggest and each one after is smaller: a man catching himself, not walking.
## About the distance the smooth hump went (a little under a metre in all).
static func fend_stumble_speed(age: float, closing: float, push: float) -> float:
	var arrest := maxf(Tuning.FEND_ARREST_TIME, 0.01)
	if age < arrest:
		return lerpf(-closing, 0.0, smoothstep(0.0, 1.0, age / arrest))
	var surge := 0.0
	for step: Array in Tuning.FEND_STUMBLE_STEPS:
		var x := (age - float(step[0])) / maxf(float(step[1]), 0.01)
		if x > 0.0 and x < 1.0:
			surge += float(step[2]) * pow(sin(PI * x), 2.0)
	var floor_share := Tuning.FEND_STUMBLE_FLOOR * smoothstep(arrest, arrest + 0.2, age) \
		* (1.0 - smoothstep(Tuning.FEND_LOCK_TIME - 0.25, Tuning.FEND_LOCK_TIME, age))
	return push * (surge + floor_share)


## Whether this body's side of a fend hold stumbles (Tuning.FEND_STUMBLE, FEND_STRIKE_MODELS only).
func _fend_stumble_ok() -> bool:
	return Tuning.FEND_STUMBLE and _animation != null and Tuning.FEND_STRIKE_MODELS.has(_animation.model_key())


## Seconds into being held off by a palm (receive_fend_hold), -1 when not held. PlayerAnimation
## times the arms coming out from it.
func fend_held_age() -> float:
	return _fend_held_age


## The speed (m/s) he was running in at when the palm landed, for how hard the reaction reads.
func fend_held_closing() -> float:
	return _fend_held_closing


## The carrier whose palm has him, or null.
func fend_held_by() -> PlayerController:
	return _fend_held_by if _fend_held_age >= 0.0 and is_instance_valid(_fend_held_by) else null


## One tick of being held: along the line at that speed, facing the carrier the whole way
## (the heading is not touched, so the feet go backwards under him).
func _step_fend_held() -> void:
	var s := fend_stumble_speed(_fend_held_age, _fend_held_closing, _fend_held_push) if _fend_stumble_ok() \
		else fend_hold_speed(_fend_held_age, _fend_held_closing, _fend_held_push)
	velocity.x = _fend_held_dir.x * s
	velocity.z = _fend_held_dir.z * s
	_speed = absf(s)
	_knockback = Vector3.ZERO


## The carrier's run is held to the man's back speed plus FEND_CARRIER_CREEP (between
## FEND_CARRIER_SPEED_MIN and FEND_CARRIER_SPEED) while the palm is on, brought down to it
## at FEND_CARRIER_BRAKE: bracing a straight arm against a running man costs pace, and
## leaning on it keeps the arm from folding.
func _apply_fend_hold(delta: float) -> void:
	if _fend_hold_age < 0.0:
		if _fend_release_timer > 0.0 and is_carrying():
			# The palm has let go: he is still held back while the man is shoved off it.
			_fend_hold_speed = move_toward(_fend_hold_speed, Tuning.FEND_RELEASE_CARRIER, Tuning.FEND_CARRIER_BRAKE * delta)
			var held := Vector2(velocity.x, velocity.z)
			if held.length() > _fend_hold_speed:
				held = held.normalized() * _fend_hold_speed
				velocity.x = held.x
				velocity.z = held.y
				_speed = minf(_speed, _fend_hold_speed)
		return
	var cap := Tuning.FEND_CARRIER_SPEED
	if is_instance_valid(_fend_hold_target):
		var other := _fend_hold_target
		var back := maxf(Vector3(other.velocity.x, 0.0, other.velocity.z).dot(other._fend_held_dir), 0.0)
		cap = clampf(back + Tuning.FEND_CARRIER_CREEP, Tuning.FEND_CARRIER_SPEED_MIN, Tuning.FEND_CARRIER_SPEED)
	_fend_hold_speed = move_toward(_fend_hold_speed, cap, Tuning.FEND_CARRIER_BRAKE * delta)
	var flat := Vector2(velocity.x, velocity.z)
	if flat.length() > _fend_hold_speed:
		flat = flat.normalized() * _fend_hold_speed
		velocity.x = flat.x
		velocity.z = flat.y
		_speed = minf(_speed, _fend_hold_speed)


## A fend can only move a body nothing else owns: not one on the ground, in
## a tackle hold or wrestle, already knocked back, or committed to a dive
## or lunge (that tackle lands and fend_impact judges it).
func can_be_fended() -> bool:
	return _shove_free() and _slide_dive_timer <= 0.0 and _lunge_dash_timer <= 0.0 \
		and _fend_held_age < 0.0


## The fended player's side: driven back along `direction` (from the fender
## to them) at FEND_SHOVE_SPEED, scaled by the masses, the trunk knocked the
## same way at the chest the palm met, and off balance for FEND_SHOVE_STUN.
## Same "knockback owns the body for a moment" shape as receive_bump.
func receive_fend(direction: Vector3, by: PlayerController) -> void:
	var ratio := clampf(by.body_mass / maxf(body_mass, 1.0),
		Tuning.FEND_SHOVE_MASS_RATIO.x, Tuning.FEND_SHOVE_MASS_RATIO.y)
	var strong := Tuning.FEND_SHOVE_STRONG
	var shove := direction * (Tuning.FEND_SHOVE_SPEED_STRONG if strong else Tuning.FEND_SHOVE_SPEED) * ratio
	take_knock(shove, TackleBalance.balance_loss(shove.length(), 0.0, 1.0), false,
		Vector3.INF, -direction)
	_knockback = shove
	_stun_timer = maxf(_stun_timer, Tuning.FEND_SHOVE_STUN_STRONG if strong else Tuning.FEND_SHOVE_STUN)
	if strong:
		_shove_push_timer = Tuning.FEND_SHOVE_PUSH_TIME


func is_fending() -> bool:
	return (_fend_timer > 0.0 or _fend_hold_age >= 0.0) and is_carrying()


## The opponent a fend would go to, for choosing its hand: the nearest within
## FEND_SIDE_LOOK, a little wider than the arm's own FEND_TARGET_RANGE, so the
## hand is right from the first frame of a press made as he closes.
func fend_look_target() -> PlayerController:
	return _nearest_opponent_within(Tuning.FEND_SIDE_LOOK)


## Seconds into the current fend (0 at the press), or -1 when not fending:
## PlayerAnimation times the arm's strike from it.
func fend_age() -> float:
	if not is_fending():
		return -1.0
	return Tuning.FEND_DURATION - _fend_timer


func _nearest_opponent_within(radius: float) -> PlayerController:
	return _nearest_player(radius, func(other: PlayerController) -> bool:
		return other.team != team)


## `impact` (TackleBalance.resolve's, tackler -> this carrier) with the fend
## applied: inside Tuning.FEND_ARC_DEG of where this carrier faces, b is cut
## by FEND_B_CUT and p_break follows (p_break = 1 - b). Unchanged when not
## fending, or from behind. The caller still compares p_break with its
## tackle type's threshold: a fend shifts the comparison, it rolls nothing.
func fend_impact(tackler: PlayerController, impact: Dictionary) -> Dictionary:
	if impact.is_empty():
		return impact
	# The spin's roll-off goes on top of a fend (both can be up at once).
	return _spin_impact(_fend_cut(tackler, impact))


## The fend's own cut (see fend_impact).
func _fend_cut(tackler: PlayerController, impact: Dictionary) -> Dictionary:
	if not is_fending():
		return impact
	var to_tackler := tackler.global_position - global_position
	to_tackler.y = 0.0
	var facing := -global_transform.basis.z
	facing.y = 0.0
	if to_tackler.length_squared() < 0.0001 or facing.length_squared() < 0.0001:
		return impact
	if rad_to_deg(facing.normalized().angle_to(to_tackler.normalized())) > Tuning.FEND_ARC_DEG:
		return impact
	var out := impact.duplicate()
	out.b = float(impact.b) * (1.0 - Tuning.FEND_B_CUT)
	out.p_break = 1.0 - float(out.b)
	out.fended = true
	return out


## The tackler's side of a fend that broke the tackle: shoved back along
## the line of the hit, on top of _break_tackle's own recoil.
func _fended_off(impact: Dictionary) -> void:
	if not impact.get("fended", false):
		return
	var line: Vector3 = impact.direction
	take_knock(-line * Tuning.FEND_PUSH_SPEED, 0.5)


# ── Juke and spin (Tuning's "Juke and spin") ─────────────────────────

## The right stick flicked while carrying: a flick sideways to the run is a
## juke, one back toward where the run came from is a spin, one ahead does
## nothing. The flick is read camera-relative (_flick_world_direction), the
## same as the bump's, then against the heading the body has now. A flick
## while the kick or handball is being set up, or in any action, is left for
## that (the right stick aims the kick).
func _update_evade() -> void:
	if not Tuning.JUKE_ENABLED:
		return
	# Not on the frame the ball arrives: LB held for a bump without the ball
	# and the same flick (or one a frame later, the stick still swinging)
	# must not become a juke the moment the player has it (2026-12-17).
	var fresh := not _evade_carried
	_evade_carried = is_carrying()
	if fresh:
		return
	# One already running: it ends if the body stops being free to run it (a
	# tackle's hold, a knock, the ground), or the moment a disposal begins
	# (so a juke into a handball hands the body straight back).
	if _evade_timer > 0.0 or _spin_timer > 0.0:
		if not _juke_free() or _action != Tuning.Action.NONE:
			_evade_timer = 0.0
			_spin_timer = 0.0
		return
	if not _juke_free() or _action != Tuning.Action.NONE or _charging or _mark_readying:
		return
	var flick := _brain.evade_flick()
	if flick == Vector2.ZERO or _speed < Tuning.EVADE_MIN_SPEED:
		return
	var run := Vector3(_heading.x, 0.0, _heading.z)
	if run.length_squared() < 0.0001:
		return
	run = run.normalized()
	var off := rad_to_deg(run.signed_angle_to(_flick_world_direction(flick), Vector3.UP))
	if absf(off) < Tuning.EVADE_FORWARD_DEAD_DEG:
		return
	if absf(off) >= Tuning.SPIN_BACK_DEG:
		_begin_spin(run, signf(off))
	else:
		_begin_evade(run, signf(off))


## Carrying, on the feet and free: not stunned, down, held, or being knocked.
## Whether this body had the ball at the last _update_evade (see there).
var _evade_carried := false


func _juke_free() -> bool:
	return is_carrying() and _stun_timer <= 0.0 and _shove_free() and _frozen_timer <= 0.0


func _begin_evade(run: Vector3, side: float) -> void:
	if _evade_cooldown > 0.0:
		return
	_evade_from = run
	_evade_side = side
	_evade_sidestep = Tuning.JUKE_SIDESTEP and _animation != null and _animation.juke_step_model()
	_evade_dir = run.rotated(Vector3.UP, side * deg_to_rad(Tuning.EVADE_ANGLE_DEG)).normalized()
	_evade_speed = _speed * Tuning.EVADE_SPEED_KEEP
	_evade_timer = Tuning.EVADE_DURATION
	_evade_cooldown = Tuning.EVADE_COOLDOWN


## `side` is the way the flick leaned (+1 left of the run), the fallback for
## which way to spin when nobody is near; with a defender within
## Tuning.SPIN_AWAY_RANGE the spin goes the other side to them.
func _begin_spin(run: Vector3, side: float) -> void:
	if _spin_cooldown > 0.0:
		return
	var away := side if side != 0.0 else 1.0
	var opponent := _nearest_opponent_within(Tuning.SPIN_AWAY_RANGE)
	if opponent != null:
		var to_opponent := opponent.global_position - global_position
		to_opponent.y = 0.0
		var their_side := signf(run.signed_angle_to(to_opponent, Vector3.UP))
		if their_side != 0.0:
			away = -their_side
	_spin_side = away
	_spin_from = run
	_spin_speed = _speed * Tuning.SPIN_SPEED_KEEP
	_spin_timer = Tuning.SPIN_DURATION
	_spin_cooldown = Tuning.SPIN_COOLDOWN


## JUKE_SIDESTEP's movement for this frame: the run carries on straight at
## EVADE_SPEED_KEEP of its pace, the body keeps facing it, and once the stepping
## foot is down (JUKE_STEP_PLANT of the way in) a lateral push, eased in and out,
## carries it JUKE_STEP_LATERAL m to the cut side by the end. The heading is never
## turned, so the facing doesn't, and the run leaves the step on the same line
## it entered on, one step over.
func _sidestep_run() -> void:
	var span := Tuning.EVADE_DURATION
	var into := span - _evade_timer
	var push_from := Tuning.JUKE_STEP_PLANT * span
	var x := clampf((into - push_from) / maxf(span - push_from, 0.001), 0.0, 1.0)
	# Eased in over the first fifth of the push and out over the last quarter:
	# mean height 0.775, so this peak puts JUKE_STEP_LATERAL m across.
	var shape := smoothstep(0.0, 0.2, x) * (1.0 - smoothstep(0.75, 1.0, x))
	var v_lat := Tuning.JUKE_STEP_LATERAL / (maxf(span - push_from, 0.001) * 0.775) * shape
	var across := _evade_from.rotated(Vector3.UP, _evade_side * PI * 0.5)
	_heading = _evade_from
	var v := _evade_from * _evade_speed + across * v_lat
	velocity.x = v.x
	velocity.z = v.z
	_speed = v.length()


func is_evading() -> bool:
	return _evade_timer > 0.0 and is_carrying()


func is_spinning() -> bool:
	return _spin_timer > 0.0 and is_carrying()


## How far through the juke's cut the body is, 0-1 (EVADE_DURATION spent), or -1
## when not evading. PlayerAnimation's juke step is timed from it.
func evade_progress() -> float:
	if not is_evading():
		return -1.0
	return clampf(1.0 - _evade_timer / Tuning.EVADE_DURATION, 0.0, 1.0)


## Which side the cut goes: +1 left of the run, -1 right (0 when not evading).
func evade_cut_side() -> float:
	if not is_evading():
		return 0.0
	return signf(_evade_from.signed_angle_to(_evade_dir, Vector3.UP))


## The run the cut was taken off (flat, unit), for the step's own axes.
func evade_run() -> Vector3:
	return _evade_from


## How far round the spin the body is, radians (signed with the spin's
## side), for PlayerAnimation to turn the rig by. Zero when not spinning.
func spin_yaw() -> float:
	if not is_spinning():
		return 0.0
	return _spin_side * TAU * (1.0 - _spin_timer / Tuning.SPIN_DURATION)


## Whether this carrier's juke has them out of `tackler`'s reach right now
## (Tuning's "Juke and spin"): into the cut's quick part, the tackler in
## front or alongside (inside EVADE_SLIP_ARC_DEG of the run before the cut)
## and not out on the side being cut into. A tackler behind, or already on
## the cut side, still gets there. Read by the tackle gate
## (_resolve_tackle_contact) and a Lunge's landing, so a whiff costs the
## tackler what any whiff does.
func evade_slips(tackler: PlayerController) -> bool:
	if _evade_timer <= 0.0 or not is_carrying():
		return false
	var into := Tuning.EVADE_DURATION - _evade_timer
	var slip_from := Tuning.JUKE_STEP_SLIP_FROM if _evade_sidestep else Tuning.EVADE_SLIP_FROM
	var slip_to := Tuning.JUKE_STEP_SLIP_TO if _evade_sidestep else Tuning.EVADE_SLIP_TO
	if into < slip_from or into > slip_to:
		return false
	var to_tackler := tackler.global_position - global_position
	to_tackler.y = 0.0
	if to_tackler.length_squared() < 0.0001:
		return false
	var line := to_tackler.normalized()
	if rad_to_deg(_evade_from.angle_to(line)) > Tuning.EVADE_SLIP_ARC_DEG:
		return false
	var cut_side := _evade_dir - _evade_from * _evade_dir.dot(_evade_from)
	if cut_side.length_squared() > 0.0001 and line.dot(cut_side.normalized()) > Tuning.EVADE_SLIP_MAX_SIDE:
		return false
	return true


## `impact` with the spin's roll-off applied: through SPIN_ROLL_FROM to
## SPIN_ROLL_TO the balance loss b is cut by SPIN_B_CUT from any direction (a
## body turning through the hit gives the arms nothing to close on), p_break
## follows, and the callers judge a spun tackle as a strip (impact.spun).
func _spin_impact(impact: Dictionary) -> Dictionary:
	if not is_spinning():
		return impact
	var into := Tuning.SPIN_DURATION - _spin_timer
	if into < Tuning.SPIN_ROLL_FROM or into > Tuning.SPIN_ROLL_TO:
		return impact
	var out := impact.duplicate()
	out.b = float(impact.b) * (1.0 - Tuning.SPIN_B_CUT)
	out.p_break = 1.0 - float(out.b)
	out.spun = true
	return out


## RB in a live mark contest (6Y): the ruck tap's leap, then a punch
## (_resolve_fist) rather than a palm. Only while a mark prompt is up for
## this ball (live_mark_prompt), so the press is read where a mark could be
## taken, and only from a standing start (no action running).
func _try_fist(ball: Ball) -> bool:
	if _action != Tuning.Action.NONE or _stun_timer > 0.0 or is_carrying() \
			or not ball.is_kick_flight():
		return false
	if live_mark_prompt(ball) == Tuning.Action.NONE:
		return false
	if not _brain.wants_fist():
		return false
	_mark_readying = false
	_running_mark_window = 0.0
	_pending_jump_speed = Tuning.jump_speed(Tuning.MARK_AGGRESSIVE_JUMP_SPEED, jump_scale)
	_begin(Tuning.Action.HIT_OUT)
	_fisting = true
	_fist_landed = false
	return true


## The fist's reach (6Y), checked every frame of the leap up to its contact
## instant rather than on that one frame the ruck tap uses: a punch can
## meet the ball anywhere along the swing, and the ruck's one-frame check
## from the top of the leap missed 24 of 27 harness deliveries (it only
## reached balls coming in overhead). In reach of either the punching hand
## or the chest-height hands (CatchPoint), at Tuning.FIST_REACH (the (Y)
## mark's own reach), the ball is punched. Returns whether it was.
func _fist_reach_check() -> bool:
	var ball := _live_ball()
	if not is_instance_valid(ball) or ball.is_held or not ball.is_airborne():
		return false
	var palm := _animation.hand_world_position(&"RightHand") if _animation != null else Vector3.INF
	var near := ball.global_position.distance_to(_catch_point.global_position) <= Tuning.FIST_REACH
	if palm.is_finite() and ball.global_position.distance_to(palm) <= Tuning.FIST_REACH:
		near = true
	if not near:
		return false
	_fist_landed = true
	_punch(ball)
	return true


## At the leap's contact instant (from _resolve_hit_out): one last reach
## check, else the punch has missed.
func _resolve_fist() -> void:
	if not _fist_reach_check():
		fist_resolved.emit(self, false)


## The punch: the ball's velocity is replaced, along the right stick if it's
## held, else on along its own line. Ball.knock takes an impulse, so it's the
## change of velocity times the mass. knock() ends the kick flight, so
## nobody can mark it after.
func _punch(ball: Ball) -> void:
	var direction := _brain.hit_out_aim(self)
	if direction.length_squared() < 0.0001:
		direction = Vector3(ball.linear_velocity.x, 0.0, ball.linear_velocity.z)
	if direction.length_squared() < 0.0001:
		direction = -global_transform.basis.z
	direction.y = 0.0
	direction = direction.normalized()
	var out := direction * Tuning.FIST_SPEED + Vector3.UP * Tuning.FIST_UP_SPEED
	ball.knock((out - ball.linear_velocity) * ball.mass)
	fist_resolved.emit(self, true)


## Snap or banana (6Z), or {} for a plain kick: LB held, then the aim
## against the run (the body's facing when standing) and the kicking foot.
## Aimed across the body to the side away from the kicking foot by
## KICK_SNAP_MIN_ANGLE or more is a snap, anything else a banana. The spin
## is about vertical: +Y hooks a kick to its left (omega x v), which is a
## right foot's inside-of-the-boot curl, the snap. A banana comes off the
## outside of the boot and spins the other way, so it bends away from the
## body: a right foot's goes left to right. Read again at the strike, so
## the preview and the kick agree.
func _curve_kick() -> Dictionary:
	if not _brain.wants_kick_curve():
		return {}
	var aim := _yaw_direction(_kick_aim_yaw)
	aim.y = 0.0
	var run := _heading if _speed > Tuning.PIVOT_SPEED_THRESHOLD else -global_transform.basis.z
	run.y = 0.0
	if aim.length_squared() < 0.0001 or run.length_squared() < 0.0001:
		return {}
	aim = aim.normalized()
	run = run.normalized()
	var foot := -1.0 if left_footed else 1.0
	var to_left := run.cross(aim).y   # > 0: aimed left of the run
	var across := rad_to_deg(run.angle_to(aim)) >= Tuning.KICK_SNAP_MIN_ANGLE and to_left * foot > 0.0
	if across:
		return {"kind": &"snap", "spin": Vector3.UP * foot * Tuning.KICK_SNAP_SPIN,
			"speed": Tuning.KICK_SNAP_SPEED_SCALE, "drop": Tuning.KICK_SNAP_ELEVATION_DROP}
	return {"kind": &"banana", "spin": Vector3.UP * -foot * Tuning.KICK_BANANA_SPIN,
		"speed": Tuning.KICK_BANANA_SPEED_SCALE, "drop": Tuning.KICK_BANANA_ELEVATION_DROP}


## A launch from _kick_parameters reshaped for `curve`: tipped flatter by
## its drop and slowed by its speed scale.
func _shape_curve_launch(launch: Dictionary, curve: Dictionary) -> Dictionary:
	var v: Vector3 = launch.launch_velocity
	var flat := Vector3(v.x, 0.0, v.z)
	if flat.length_squared() > 0.0001:
		var axis := flat.normalized().cross(Vector3.UP).normalized()
		v = v.rotated(axis, -deg_to_rad(float(curve.drop)))
	launch.launch_velocity = v * float(curve.speed)
	return launch
