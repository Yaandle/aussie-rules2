class_name PlayerAnimation
extends Node

## The AnimationTree: a BlendSpace2D for locomotion inside a state
## machine for discrete actions (design doc §5).
##
## The blend space is keyed on (strafe, forward speed) exactly as the
## brief specifies, and both axes come straight off the character's
## actual velocity in body space — not off the input. That distinction is
## the whole reason this is worth building: when a sprinting player
## throws the stick sideways, the facing snaps round faster than the
## momentum does, the velocity spends half a second pointing off to one
## side of the body, and the strafe axis genuinely lights up. The
## animation is reporting the physics, not decorating it.
##
## WHY THE TREE IS BUILT IN CODE: there are no animation assets yet, so
## the clips are generated at load (humanoid_animations.gd) and the
## graph has to be assembled around them at the same moment. Once real
## mocap/Mixamo-style clips are imported this whole `_build_*` half goes
## away and `tree_root` gets authored in the editor instead — the blend
## point layout, the state names and the public methods below are already
## the ones it will use, so nothing outside this file changes. The rig
## itself (humanoid_rig.gd) already exposes a Skeleton3D whose bone names
## match Godot's SkeletonProfileHumanoid, so an imported clip's bone
## tracks land on it without renaming.
##
## NOT YET WIRED: root motion. §5 wants tackles and marks driven by root
## motion so a contest visibly decides where bodies end up, with
## locomotion staying code-driven. That needs contest mechanics and a
## second player to exist first; the hook is AnimationTree.root_motion_
## track plus get_root_motion_position() in the controller's move step.

## Blend point layout. Must agree with the clip names in
## HumanoidAnimations.GAITS. x = strafe (-1 left, +1 right),
## y = forward speed (-1 backpedal, +1 full sprint), both normalised
## against Tuning.SPRINT_SPEED.
const JOG_BLEND := 0.55
## A walk clip, where the model has one (Build 7, author_7thbuild_gaits.py),
## goes on the forward axis at walking pace. Without it, below a jog the
## blend is idle mixed with jog_fwd: half a jog stride under a walking body,
## and the feet slid ~1.4 m/s. A model without it keeps BLEND_POINTS as is.
const WALK_CLIP := &"walk"
const WALK_BLEND := Tuning.WALK_SPEED / Tuning.SPRINT_SPEED
const BLEND_POINTS := [
	[Vector2(0.0, 0.0), &"idle"],
	[Vector2(0.0, JOG_BLEND), &"jog_fwd"],
	[Vector2(0.0, 1.0), &"run_fwd"],
	[Vector2(0.0, -1.0), &"run_back"],
	[Vector2(-1.0, 0.0), &"strafe_l"],
	[Vector2(1.0, 0.0), &"strafe_r"],
	[Vector2(-0.75, 0.75), &"run_fwd_l"],
	[Vector2(0.75, 0.75), &"run_fwd_r"],
]

## Spoil stays a pure physics reaction (no Tuning.Action of its own — see
## PlayerController._try_spoil) and joins this list if that ever changes.
## Bump's own dash (_update_bump) is still a pure movement mechanic like
## Slide's dive-in, with no Action of its own; only its outcomes reuse
## existing clips — a clean connect plays Action.KNOCKED_BACK on the
## carrier, a whiffed dash plays Action.TACKLED on the bumper themselves
## (see _resolve_bump_contact/_resolve_bump_miss), a mistimed/glancing
## connect stays animation-free. Tackle now splits by type: a Slide
## connect plays TACKLE_GRAB/TACKLE_HELD (tackler/target, both stay
## standing); a Lunge connect plays TACKLE_TAKEDOWN/TACKLED (tackler/
## target, target goes all the way down) — see Action.TACKLE_HELD's own
## comment for why the two read differently.
const ACTION_STATES := {
	Tuning.Action.KICK: &"kick",
	Tuning.Action.HANDBALL: &"handball",
	Tuning.Action.BOUNCE: &"bounce",
	Tuning.Action.MARK_SAFE: &"mark_safe",
	Tuning.Action.MARK_RUNNING: &"mark_running",
	Tuning.Action.MARK_AGGRESSIVE: &"mark_aggressive",
	Tuning.Action.MARK_SAFE_MISS: &"mark_safe_miss",
	Tuning.Action.MARK_RUNNING_MISS: &"mark_running_miss",
	Tuning.Action.HIT_OUT: &"hit_out",
	Tuning.Action.TACKLED: &"tackled",
	Tuning.Action.TACKLE_GRAB: &"tackle_grab",
	Tuning.Action.TACKLE_HELD: &"tackle_held",
	Tuning.Action.TACKLE_TAKEDOWN: &"tackle_takedown",
	Tuning.Action.KNOCKED_BACK: &"knocked_back",
	Tuning.Action.TACKLE_SLING: &"tackle_sling",
	Tuning.Action.SMOTHERED: &"smothered",
	Tuning.Action.SMOTHER_DIVE: &"smother_dive",
	Tuning.Action.MARK_SAFE_DIVE: &"mark_safe_dive",
	Tuning.Action.MARK_SAFE_KNEE: &"mark_safe_knee",
}

## ── Situational marking variants (MarkVariants) ─────────────────────
## Which variant of a mark clip plays is decided HERE, from the catch's
## context, never in PlayerController: the catch itself is already resolved
## (Safe/Running) or the leap already committed (Aggressive) by the time
## play_action() runs, so these thresholds only ever change what the body
## looks like, not whether it caught the ball. PlayerController hands over
## the ball's state at that instant via note_mark_ball(), before the gather
## snaps the ball into the hands. Presentation-only numbers, kept local for
## the same reason MarkPrompt keeps its ring timings out of Tuning.
## Unplaytested feel guesses.
##
## Ball height (above the player's feet) below which a Safe/Running take is
## a low, knee-to-waist scoop, and above which it's taken overhead.
## 6thbuild's base clips take the ball at ~1.4-1.5 m.
const MARK_LOW_HEIGHT := 1.15
const MARK_OVERHEAD_HEIGHT := 1.85
## Over-the-shoulder (Running only): the flight is travelling the way the
## player faces — the ball is coming from behind, Madden's catch running
## with the flight — and hasn't got in front of them. Dot of the ball's
## flat velocity with the facing, and the most it may be ahead of the chest.
const MARK_SHOULDER_DOT := 0.35
const MARK_SHOULDER_MAX_AHEAD := 0.30
## The aggressive miss cross-fade: plays mark_aggressive_miss from the
## contact instant on (see _build_state_machine), blending out of the leap.
const MARK_MISS_BLEND := 0.08
## Context older than this many physics frames is stale (a _begin() that
## was blocked never consumed it).
const MARK_CONTEXT_FRAMES := 2

## ── Ragdoll get-ups (PlayerRagdoll) ─────────────────────────────────
## A model with a clip named after the state itself (getup_face_down,
## getup_face_up: 2026-11-26, hands planted, push up, stand; authored by
## tools/blender/author_6thbuild_clips.py) plays that whole clip from its
## lying point. Otherwise, the second half of the two canned falls, entered
## straight from a landed ragdoll: state -> source clip. TACKLED lands face down, KNOCKED_BACK face
## up. Each starts where its clip stops lying still — the last frame the
## Hips are within GETUP_LYING_TOLERANCE of their lowest — found from the
## clip's own Hips track at build time, so a re-authored clip moves it.
## `getup_roll` (2026-12-23, Builds 8 and 9 only) has no canned fall to fall back on
## and plays from its first frame: a player knocked on their back rolls over onto the
## front and gets up from there (PlayerRagdoll picks it for a body that landed face up),
## so its "lying point" is the start of the clip, not where the hips leave the turf.
const GETUP_STATES := {&"getup_face_down": &"tackled", &"getup_face_up": &"knocked_back", &"getup_roll": &""}
const GETUP_FROM_START: Array[StringName] = [&"getup_roll"]
const GETUP_LYING_TOLERANCE := 0.04
const GETUP_SAMPLE_STEP := 1.0 / 60.0
const HIPS_TRACK := ^"Skeleton3D:Hips"

## ── Stride matching ─────────────────────────────────────────────────
## The gait clips play at whatever cadence they were authored at, but the
## body moves at whatever the physics says. 6thbuild's run_fwd has its
## stance foot sweeping ~3.4 m/s under the hips while a sprint is 8.4 m/s
## (11 on a fast CHARACTER profile), so the legs read as running through
## treacle while the turf slides past under them. The locomotion blend
## space now plays through a TimeScale (STRIDE_NODE) whose rate is the
## body's real speed over the ground speed the blended clips were authored
## for, so the legs turn over faster the faster the player is going.
## Each clip's authored speed is measured off the clip itself at build time
## (_measure_stride: the planted foot's sweep under the hips), the same way
## the get-ups find their lying frame, so a re-authored clip re-measures
## itself and the procedural rig's much longer stride gets its own numbers.
## The rate is capped by cadence, not by a flat multiple: a short-strided
## clip matched all the way to a sprint would turn over 8-9 steps a second,
## which blurs rather than reads as fast. STRIDE_CADENCE is the most steps
## a second a runner makes at JOG_SPEED and at SPRINT_SPEED (real figures
## are ~3 and ~4.5-5, set a touch over to read quick on short-strided
## clips), extrapolated linearly either side, so past it the feet are left
## to skate a little instead. A backpedal is a short, quick shuffle rather
## than a stride, so going backwards just never plays slower than authored,
## up to STRIDE_BACK_MAX_RATE. Unplaytested feel guesses.
const GAIT_NODE := &"gait"
const STRIDE_NODE := &"stride"
const STRIDE_CLIPS: Array[StringName] = [&"walk", &"jog_fwd", &"run_fwd", &"run_back", &"strafe_l", &"strafe_r",
	&"run_back_l", &"run_back_r"]
## The back and side clips of "Back and side gaits" with the way each travels
## (degrees off dead ahead, + left), in order round the back from the left.
const SIDE_CLIPS := [[&"strafe_l", 90.0], [&"run_back_l", 135.0], [&"run_back", 180.0], [&"run_back_r", -135.0],
	[&"strafe_r", -90.0]]
const STRIDE_CADENCE := Vector2(3.4, 5.2)
const STRIDE_CADENCE_LIMITS := Vector2(1.8, 5.8)
const STRIDE_MIN_RATE := 0.85
## The floor for a model with a walk clip: a walk authored on the jog's
## cycle length plays at ~0.7 to put its feet down at walking pace. A model
## without one keeps STRIDE_MIN_RATE (lowering it for everyone changed
## Build 6's tackle_sweep output, so the floor does bind somewhere).
const STRIDE_MIN_RATE_WITH_WALK := 0.6
const STRIDE_BACK_MAX_RATE := 1.3
## Blend magnitude under which the rate eases back to 1, so a standing
## player's idle sway plays as authored.
const STRIDE_FADE := 0.08
## How far above its lowest point a foot still counts as planted, and the
## measuring step.
const STRIDE_PLANT_TOLERANCE := 0.03
const STRIDE_SAMPLE_STEP := 1.0 / 60.0

## ── Gait phase lock ─────────────────────────────────────────────────
## A blend space mixes poses, not gaits: two stepping clips blend cleanly
## only while both are at the same point of the stride. Nothing in Godot's
## blend space lines that up — its `sync` only keeps a clip's clock running
## while its weight is zero — so each clip loops on its own length, and
## 6thbuild's don't match: the jog family (jog_fwd, run_back, the strafes)
## is 0.708 s a cycle, the run family (run_fwd and its diagonals) 0.542 s.
## Every 1.2 s of running between jog and sprint pace the two drift half a
## stride apart, and the blend averages a planted foot with a swinging one:
## both feet hover and slide. The strafes and run_back weren't even in step
## at the start (left foot down at 36% / 63% / 12% of their cycles against
## 3% for the forward clips).
## So the stepping clips are rebuilt once per model, before anything else
## reads them: each is stretched to PHASE_LOCK_REFERENCE's length and turned
## round its loop so the middle of its left foot's stance lands at time 0.
## Same length, same start, and `sync` keeping every clock running, they stay
## in step for as long as the player runs. Stride matching measures the
## rebuilt clips, so the cadence it sets is unchanged. The reference is the
## jog: a jog-family clip only turns, and the run family is played back up
## to speed by the stride rate anyway. idle has no stride and keeps its own
## slow loop.
const PHASE_LOCK_CLIPS: Array[StringName] = [&"walk", &"jog_fwd", &"run_fwd", &"run_back", &"strafe_l",
	&"strafe_r", &"run_fwd_l", &"run_fwd_r", &"run_back_l", &"run_back_r"]
const PHASE_LOCK_REFERENCE := &"jog_fwd"
const PHASE_LOCK_SAMPLE_RATE := 60.0

## ── Drive lean ──────────────────────────────────────────────────────
## A runner leans into acceleration and sits back to brake; constant-speed
## clips do neither, so getting going looked like the legs speeding up
## under an upright torso. Added to the Spine after the tree mixes (the same
## post-mix pass as the foot clamp), from the body's change of speed plus a
## little for pace itself, only while running forwards in locomotion.
## Degrees, positive forward. Unplaytested feel guesses.
const LEAN_BONE := &"Spine"
const LEAN_PER_ACCEL_DEG := 1.1     ## per m/s² of speed gained
const LEAN_AT_SPRINT_DEG := 4.0
const LEAN_LIMITS_DEG := Vector2(-6.0, 12.0)
const LEAN_SMOOTHING := 10.0
## Easing back toward upright while still running is slower. Speed climbs at
## a constant Tuning.ACCELERATION and stops dead at the top, so the drive
## lean fell from 12° to 4° in a couple of frames the moment a sprint
## topped out, a visible pop upright. A sprinter rises out of the drive over
## a few strides instead. Leaving locomotion (a kick, a mark) still clears
## the lean at LEAN_SMOOTHING, so it doesn't ride into the action clip.
const LEAN_RELEASE_SMOOTHING := 3.5

## ── Turn bank ───────────────────────────────────────────────────────
## A runner cutting at pace tips into the turn: to stay balanced while the
## feet push sideways, the body leans toward the inside of the curve by
## atan(sideways acceleration / g). The clips all run straight, so a hard
## cut at a sprint swung the legs round under a bolt-upright torso. Taken
## from the body's real sideways acceleration (its velocity changing across
## its facing — the same velocity the blend space reads), at BANK_SHARE of
## the balanced angle (the legs and arms already show some of the turn),
## capped at BANK_MAX_DEG, and rolled into LEAN_BONE in the same post-mix
## pass as the drive lean. A tackle hold, a dash and every other
## non-locomotion state get none. Degrees. Unplaytested feel guesses.
const BANK_SHARE := 0.6
const BANK_MAX_DEG := 14.0
const BANK_SMOOTHING := 8.0

## ── Contact reaction ────────────────────────────────────────────────
## Players who ran into each other, or took a glancing bump or a contest
## nudge, only had their velocity changed: the capsule slid off or was
## knocked back under an animation that never knew. react_to_contact()
## kicks a spring on the torso: it rocks away from the push (the velocity
## change, in m/s) and back, about CONTACT_SWAY_HZ and a little under
## critically damped, so a solid knock wobbles once and settles. With
## `hands` (contact in front) the arms also come up and forward, palms to
## the other body, and drop again after CONTACT_HANDS_HOLD. Purely visual:
## rolled into LEAN_BONE and the upper arms in the same post-mix pass as
## the drive lean; nothing in gameplay reads it, and a ragdoll clears it.
## docs/ANIMATION_RAGDOLL_AUDIT.md "Phase 3". Unplaytested feel guesses.
const CONTACT_SWAY_HZ := 3.0
const CONTACT_SWAY_DAMPING := 0.45   ## of critical
const CONTACT_SWAY_KICK_DEG := 70.0  ## deg/s of sway rate per m/s of push
const CONTACT_SWAY_MAX_DEG := 18.0
const CONTACT_HANDS_REACH_DEG := 55.0  ## shoulder flexion at full brace
const CONTACT_HANDS_HOLD := 0.3        ## s at full brace after a contact
const CONTACT_HANDS_RISE := 25.0       ## 1/s, exponential
const CONTACT_HANDS_FALL := 6.0        ## 1/s
const CONTACT_ARM_BONES: Array[StringName] = [&"LeftUpperArm", &"RightUpperArm"]

## ── Idle life ───────────────────────────────────────────────────────
## Playtest 2026-11-17: "the players just stand there with a weird pose...
## make them a bit more jelly and natural/fluent." A standing player held
## the idle clip's one slow breath and nothing else, the whole ground in
## step. Three post-mix layers on top of whatever the tree wrote, all
## presentation (gameplay measures from the body, never these bones):
##   breath + weight shift: the chest rises and falls, the trunk rolls from
##     foot to foot with the neck keeping the eyes level, and the hanging
##     arms drift against it. Each player has his own clock (phases from his
##     instance id), so a team doesn't breathe as one. Fades in as he slows
##     below IDLE_LIFE_SPEED.
##   head: turns toward the ball (yaw within IDLE_LOOK_MAX_DEG, a little
##     pitch for a high ball), easing round at IDLE_LOOK_RATE like a head,
##     not a turret. Not while carrying: the carrier looks where he runs.
##   jelly: the arms and chest lag the body. A damped spring (JELLY_HZ,
##     JELLY_DAMPING) driven by the body's change of velocity, so pulling up
##     swings the arms forward and tips the chest, which then settle; a
##     start leaves them behind for a moment. Any speed.
## All of it is off while ragdolled or in an action clip (tackles, marks,
## kicks keep their authored poses exactly), and the arms are left alone
## while the carry layer, a brace or a fend has them. It's also off, at once,
## whenever an opponent is within IDLE_LIFE_CLEAR m: a ragdoll is built from
## the pose on screen at contact, and with the layer on, tackle_sweep's falls
## changed (same outcomes, different spins). Off near opponents, every
## contact starts from exactly the pose it did before, and the sweep is
## identical. Unplaytested feel guesses.
const IDLE_LIFE_SPEED := 1.2            ## m/s: full life below 30% of this, none above it
const IDLE_LIFE_FADE := 3.0             ## 1/s
const IDLE_LIFE_CLEAR := 3.0            ## m to the nearest opponent: closer, no idle life at all

## Idle life on or off for everyone. tackle_sweep switches it off: it puts
## each pair together in one frame, skipping the approach in which a match
## turns the layer off (IDLE_LIFE_CLEAR), so with it on the sweep would
## measure a pose no real contact starts from.
static var idle_life_enabled := true
const IDLE_BREATH_HZ := 0.27
const IDLE_BREATH_DEG := 2.2            ## chest pitch
const IDLE_SHIFT_HZ := 0.085            ## foot to foot
const IDLE_SHIFT_DEG := 3.2             ## spine roll
const IDLE_ARM_DRIFT := 0.8             ## arms against the roll, as a share of it
const IDLE_ARM_BREATH_DEG := 1.5        ## arms forward and back with the breath
const IDLE_LOOK_MAX_DEG := 55.0
const IDLE_LOOK_PITCH_DEG := 25.0
const IDLE_LOOK_RATE := 2.5             ## 1/s
const IDLE_LOOK_MOVING := 0.4           ## share of the look kept while moving
const JELLY_HZ := 2.2
const JELLY_DAMPING := 0.32             ## of critical
const JELLY_PER_ACCEL := 180.0          ## deg/s² of spring force per m/s² of the body's acceleration
const JELLY_ACCEL_CAP := 30.0           ## m/s²: a reset or teleport isn't a lurch
const JELLY_MAX_DEG := 10.0
const JELLY_CHEST_SHARE := 0.35         ## the chest moves this much of the arms' swing
## Hands on the other body (ArmIK, 2026-11-11): palms this far either side
## of their chest, this far out from its centre on this player's side, and
## only within this range of them. Unplaytested feel guesses.
const CONTACT_HANDS_SPREAD := 0.14   ## m
const CONTACT_HANDS_SURFACE := 0.16  ## m, as Tuning.CONTACT_REACT_CHEST_RADIUS
const CONTACT_HANDS_RANGE := 1.3     ## m between the players

## ── Wrestle ─────────────────────────────────────────────────────────
## A held-up tackle (Tuning's "The held-up wrestle"). set_press() tips the
## spine toward a world direction, eased at PRESS_SMOOTHING: the lean into
## the other body that a wrestling trunk's motors pull toward (the trunk is
## on physics; this pose is their target). And the two hold-up clips are
## blend trees here, not bare clips: the locomotion blend space over the leg
## bones only, faded in by drive() once the pair is moving, so the feet step
## the way the bodies go instead of sliding on the clip's planted stance.
## The layer is back under half before the clip ends: Blend2 reports the
## time of whichever input is over half, and the state leaves on its clip's.
## The sling's tackler gets the same legs while he plants his run out
## (Tuning.TACKLE_SLING_PLANT, 2026-11-18): the clip's flat feet slid.
const PRESS_SMOOTHING := 8.0
const WRESTLE_STATES: Array[StringName] = [&"tackle_grab", &"tackle_held", &"tackle_sling"]
const WRESTLE_LEG_BONES: Array[StringName] = [&"LeftUpperLeg", &"LeftLowerLeg", &"LeftFoot",
	&"RightUpperLeg", &"RightLowerLeg", &"RightFoot"]
const WRESTLE_LEGS_NODE := &"legs"
const WRESTLE_CLIP_NODE := &"clip"
const WRESTLE_LEGS_FADE_IN := 0.15    ## s
const WRESTLE_LEGS_FADE_OUT := Vector2(0.45, 0.25)   ## s before the clip ends: starts, done

## ── Ball carry ──────────────────────────────────────────────────────
## Playtest 2026-10-28: "the ball is also not in the players hands it is
## just sitting on its hip floating ... it should be in players hands with
## the arms closer to body holding the ball". The ball rode
## PlayerController's CarryPoint, a fixed spot by the right hip, while the
## gait clips swung the arms and idle held them out in the rest A-pose.
##
## Two parts. The arms: while the player has the ball, a filtered Blend2 in
## the locomotion tree lays the "carry" clip (6thbuild's two-hand hold,
## tools/blender/author_6thbuild_clips.py) over CARRY_BONES only, so the
## legs and torso keep running underneath. It fades at CARRY_BLEND_RATE.
## The ball: PlayerController carries it on BallHold, which this moves every
## frame to where the hands have it. Each hand's grip is measured once from
## the carry clip (the ball's centre in that hand's own frame), so a clip
## that parts the hands leaves the ball in the hand that keeps it. Gameplay
## still measures reach from CarryPoint; this is presentation. A rig with no
## carry clip (the procedural one) keeps the ball on CarryPoint.
const CARRY_CLIP := &"carry"
const CARRY_NODE := &"carry"
const CARRY_POSE_NODE := &"carry_pose"
const CARRY_BONES: Array[StringName] = [&"LeftShoulder", &"LeftUpperArm", &"LeftLowerArm",
	&"LeftHand", &"RightShoulder", &"RightUpperArm", &"RightLowerArm", &"RightHand"]
const CARRY_BLEND_RATE := 12.0     ## 1/s, exponential: ~0.2 s to settle
## A palm is this far along the hand from the wrist (m). In the carry clip
## the ball's centre is midway between the two palms.
const PALM_REACH := 0.06
## Once each hand would put the ball more than this far from the other (m),
## the ball is in one hand: the one ONE_HAND_STATES names for the clip, else
## whichever had it last.
const GRIP_SPLIT := Vector2(0.04, 0.12)
const ONE_HAND_STATES := {&"handball": &"LeftHand", &"bounce": &"RightHand"}
## The ball's nose above level while carried (deg), and on the drop: near
## upright with the top tipped back toward the kicker, a drop punt's grip.
const BALL_CARRY_PITCH_DEG := 25.0
const BALL_DROP_PITCH_DEG := 105.0
## The kick lets go of the ball this far into it (s; the "release" key of
## clip_kick in author_6thbuild_clips.py), and the ball falls under gravity
## onto BootPoint by Tuning's ACTION_CONTACT[KICK], where the boot meets it.
## Before, it sat at the hip until contact and jumped to the boot. Timed on
## the gameplay clock (PlayerController.action_elapsed), so it's at
## BootPoint on the very frame it's launched from there.
const KICK_RELEASE_TIME := 0.16

## ── Catch glide ─────────────────────────────────────────────────────
## Playtest 2026-10-29: "make sure I can see the player grab the ball". A
## caught ball was in the hands the frame the catch was decided, so it
## jumped from wherever it was. Now BallHold starts where the ball was
## (note_catch) and eases into the hands over CATCH_GLIDE_TIME, while the
## mark clip brings them up to meet it. Presentation only: the catch is
## already decided and possession is already the catcher's. Reach is
## Tuning's "Hands on the ball", so the gap this closes is short.
## Unplaytested feel guess.
const CATCH_GLIDE_TIME := 0.1
## ── Catch flight (2026-12-22, Tuning's "Catch reach") ───────────────
## The glide above eases the ball over a fixed 0.1 s, which for a catch
## decided ~1 m before the hands (mark_hands_check) is slower than the ball
## was flying: it braked in mid-air and drifted in. Now, on a model with the
## catch reach, the ball keeps its own speed relative to the body (clamped
## to these) until it is at the hands, easing out over the last few
## centimetres (speed capped at CATCH_FLIGHT_EASE per metre left, plus the
## creep so it does arrive), and turns from the attitude it had to the
## hold's on the way, rather than snapping to it. Presentation only.
const CATCH_FLIGHT_MIN_SPEED := 5.0    ## m/s
const CATCH_FLIGHT_MAX_SPEED := 30.0   ## m/s
const CATCH_FLIGHT_EASE := 25.0        ## 1/s
const CATCH_FLIGHT_CREEP := 0.6        ## m/s
const CATCH_FLIGHT_MAX_TIME := 0.2     ## s

const LOCOMOTION_STATE := &"locomotion"
const BLEND_SMOOTHING := 14.0     ## exponential rate; stops the blend snapping
const ACTION_BLEND_IN := 0.10     ## s
const ACTION_BLEND_OUT := 0.18    ## s
## Longer blends back to locomotion for clips that end far from a standing
## run (s). Presentation only: gameplay hands control back on the action's
## own timer either way. smother_dive ends in a low crouch on its way up
## from the turf (it used to snap upright in its last 0.04 s); a model whose
## dive still ends standing just blends a little slower.
const ACTION_BLEND_OUT_BY_STATE := {&"smother_dive": 0.32, &"mark_safe_dive": 0.30}

## HumanoidRig's own Boot mesh sits 0.07m below the ankle (Foot) bone
## (_box_on("Boot"..., size.y=0.07, offset.y=-0.035) — a box centred 0.035m
## below the bone with half-height 0.035m puts its bottom edge there), not
## a separately eyeballed number. Below this, the boot mesh is visibly
## through the flat y=0 ground plane every mode's Field actually uses.
##
## FLAGGED FOR 4A/4C: this number is specific to the PROCEDURAL Boot mesh
## and does not re-derive itself from an imported character (humanoid_rig.
## gd's "Import swap" — a Blender model's own sole-to-ankle-bone distance
## will almost never be exactly 0.07m). Once a real import exists and feet
## clip through or float above the turf, this is the constant to recheck/
## recalibrate against the new model's actual geometry — not a bug in the
## clamp logic itself.
const BOOT_GROUND_CLEARANCE := 0.07
const GROUND_CLAMP_FEET: Array[StringName] = [&"LeftFoot", &"RightFoot"]

@export var rig_path: NodePath = ^"../Rig"
@export var animation_player_path: NodePath = ^"../AnimationPlayer"
@export var animation_tree_path: NodePath = ^"../AnimationTree"
## See "Ball carry". Both are optional.
@export var ball_hold_path: NodePath = ^"../BallHold"
@export var boot_point_path: NodePath = ^"../BootPoint"

var _rig: Node3D
var _player: AnimationPlayer
var _tree: AnimationTree
## Animation LOD state (see _lod_update). `lod_enabled` is set by FullGame
## for the match's life only: the dev sweeps and viewers run the full rate,
## so their tables don't depend on where a camera happens to sit.
static var lod_enabled := false
## Set by HighlightRecorder before the players process: this frame's poses go
## into the recording, so a LOD body is advanced now rather than left holding
## its last one.
static var record_frame := false
## How many times a tree has been switched between the engine's own processing and
## manual advance (each switch rebuilds the tree's track caches). Dev probes read it.
static var lod_mode_flips := 0
## Handed out one per body, so that far bodies on the same step are drawn on
## different frames. Without it they all redrew together and the slowest frames
## cost as much as drawing everyone (2027-01-02, once the highlight recorder
## stopped resetting them every frame).
static var _lod_next_phase := 0
var _lod_phase := 0
var _lod_manual := false
var _lod_owed := 0.0
## The time the post-mix passes just run cover: this frame's delta at full rate, the whole owed run of
## skipped frames on a LOD frame (the contact envelopes would otherwise run 2-4 times slow on a far body).
var _lod_pass_delta := 0.0
var _lod_frame := 0
var _playback: AnimationNodeStateMachinePlayback
var _blend := Vector2.ZERO
var _blend_parameter := ""
var _stride_parameter := ""

## clip -> {"speed" (m/s, skeleton space), "cadence" (steps/s)} for
## STRIDE_CLIPS — see "Stride matching". Every rig on one model has the
## same clips, so it's measured once per model and shared.
static var _stride_cache := {}
## model -> {clip -> Animation}, the phase-locked gait clips (see "Gait
## phase lock"), built once per model and shared like _stride_cache. Shared
## because they must be: an imported clip is the glb's own resource, the same
## object in every rig, so rebuilding in place would stretch it once per
## player.
static var _phase_lock_cache := {}
var _strides := {}
var _stride_rate := 1.0
## See "Back and side gaits": this rig's model has them (Tuning.LOCO_SIDE_GAITS).
var _side_gaits := false
## Where each SIDE_CLIPS clip sits in the blend space (its authored ground speed
## along its own direction, over SPRINT_SPEED), and the lines between
## neighbouring points as [outward unit normal, distance from the origin], with
## the two upright edges that run forward from the strafes. See _side_gauge.
var _side_points: Array[Vector2] = []
var _side_edges: Array = []

## See "Drive lean". -1 when the gait clips don't all animate LEAN_BONE
## (the tree wouldn't overwrite it each frame, so the lean would pile up).
var _lean_bone := -1
var _lean_deg := 0.0
var _last_speed := 0.0
## See "Turn bank": degrees, positive = toward the body's right.
var _bank_deg := 0.0
## See Tuning "Braking posture": how much of it is shown now (0..1), the
## speed the current deceleration began at, and whether one is under way.
var _brake := 0.0
var _brake_from := 0.0
var _braking := false
var _brake_rate := 0.0
var _brake_hold := 0.0
## See "Contact reaction": torso sway (x toward the body's right, y
## forward), degrees and deg/s, and the arms' brace weight and hold time.
var _sway := Vector2.ZERO
var _sway_rate := Vector2.ZERO
var _brace := 0.0
var _brace_hold := 0.0
var _last_velocity := Vector3.ZERO
## See "Wrestle": the press lean now and wanted (degrees right, forward),
## which hold-up states got a legs layer, and the running one's clock.
var _press := Vector2.ZERO
var _press_target := Vector2.ZERO
var _wrestle_layers: Array[StringName] = []
var _wrestle_clock := 0.0

## See "Ball carry". _grip is {hand bone: {"bone": index, "centre": the
## ball's centre in that hand's frame}}, empty without a carry clip.
## model -> {hand bone: centre}, measured once per model like the strides.
static var _grip_cache := {}
## model -> the carry's ball centre in the Chest bone's frame (Vector3).
static var _carry_hold_cache := {}
var _carry_layer := false
var _carry_parameter := ""
var _carry_blend := 0.0
var _grip := {}
var _ball_hold: Node3D
var _ball_hold_rest := Transform3D.IDENTITY
var _boot_point: Node3D
var _last_hold := Vector3.ZERO
var _drop_from := Vector3.ZERO
var _dropping := false
## See "Catch glide": where the ball was caught (world), INF when not gliding.
var _catch_from := Vector3.INF
var _catch_glide := 0.0
## "Catch flight": the glide in the body's frame (position, attitude, speed).
var _catch_flight := false
var _catch_pos := Vector3.ZERO
var _catch_basis := Basis.IDENTITY
var _catch_speed := 0.0
var _catch_dist0 := -1.0
var _catch_max_time := CATCH_FLIGHT_MAX_TIME   ## s; a gather's scoop takes longer

## Snapshot from note_mark_ball() (ball relative to the player, its flight,
## the nearest opponent's side), consumed by the next play_action().
var _mark_context := {}
## What the last mark selection picked and why — for the animation viewer's
## readout and headless checks.
var _last_mark_selection := {}

## state -> {"time", "remaining", "hips_position", "hips_up"} (skeleton
## space) for each GETUP_STATES entry this rig's library could build.
var _getups := {}

## True while a ragdoll owns the skeleton (PlayerRagdoll sets it): the foot
## clamp below would otherwise lift the hips of a body lying on the turf.
var ragdoll_active := false

# Idle life (see its section). Bones are found on first use.
var _life_bones := {}
var _life_weight := 0.0
var _life_clock := 0.0
var _life_phase := Vector3.ZERO      ## breath, shift, spare
var _look := Vector2.ZERO            ## yaw, pitch (deg), eased
var _jelly := Vector2.ZERO           ## side, forward (deg)
var _jelly_rate := Vector2.ZERO
var _jelly_accel := Vector2.ZERO     ## body-space acceleration from drive() (m/s²)
var _jelly_last_velocity := Vector3.ZERO
var _ball_node: Node3D = null

# Shepherd stance and RB intercept poses (see _apply_stance_pose): blends
# 0-1 toward their targets at SHEPHERD_BLEND_RATE.
var _shepherd := 0.0
var _shepherd_on := false
## The marking jostle's pose (set_jostle): how far in, where on him, who, and
## how much longer without being set again.
var _jostle := 0.0
var _jostle_spot: Jostle.Spot = Jostle.Spot.NONE
var _jostle_other: Node3D = null
var _jostle_time := 0.0
var _intercept := 0.0
var _intercept_on := false
var _stance_bones := {}
## Whether every locomotion clip writes Hips' position (so lowering it
## post-mix never stacks); -1 until checked.
var _hips_position_animated := -1
var _opponent_near := false


func _ready() -> void:
	_rig = get_node_or_null(rig_path) as Node3D
	_player = get_node_or_null(animation_player_path) as AnimationPlayer
	_tree = get_node_or_null(animation_tree_path) as AnimationTree
	_lod_phase = _lod_next_phase % 4
	_lod_next_phase += 1
	if _rig == null or _player == null or _tree == null:
		push_error("PlayerAnimation: rig / AnimationPlayer / AnimationTree not found")
		return

	# Track paths are authored relative to the rig root, so both mixers
	# have to resolve against it.
	_player.root_node = _player.get_path_to(_rig)
	_tree.root_node = _tree.get_path_to(_rig)

	_player.add_animation_library(&"", _build_merged_library())
	_strides = _measure_strides()
	_side_gaits = _side_gaits_for_model()
	_side_geometry()
	_lean_bone = _find_lean_bone()
	_carry_layer = _player.has_animation(CARRY_CLIP)
	_grip = _measure_grip()
	_ball_hold = get_node_or_null(ball_hold_path) as Node3D
	if _ball_hold != null:
		_ball_hold_rest = _ball_hold.transform
	_boot_point = get_node_or_null(boot_point_path) as Node3D

	_tree.tree_root = _build_state_machine()
	_tree.anim_player = _tree.get_path_to(_player)
	_tree.active = true
	_playback = _tree.get("parameters/playback")
	_blend_parameter = "parameters/%s/%s/blend_position" % [LOCOMOTION_STATE, GAIT_NODE]
	_stride_parameter = "parameters/%s/%s/scale" % [LOCOMOTION_STATE, STRIDE_NODE]
	_carry_parameter = "parameters/%s/%s/blend_amount" % [LOCOMOTION_STATE, CARRY_NODE]

	var controller := get_parent() as PlayerController
	if controller != null:
		controller.mark_missed.connect(_on_mark_missed)


## Called every physics frame by the controller with the body-space
## velocity from PlayerController.locomotion_blend() and the body's real
## ground speed (m/s). Without a speed (the animation viewer drives a bare
## blend) it's read off the blend, which is normalised to SPRINT_SPEED.
func drive(blend: Vector2, delta: float, speed := -1.0) -> void:
	if _tree == null or not _tree.active:
		return
	_blend = _blend.lerp(blend, 1.0 - exp(-BLEND_SMOOTHING * delta))
	_tree.set(_blend_parameter, _blend)
	if speed < 0.0:
		speed = blend.length() * Tuning.SPRINT_SPEED
	_stride_rate = _stride_rate_for(speed)
	_tree.set(_stride_parameter, _stride_rate)
	_update_lean(speed, delta)
	_update_spin_yaw(delta)
	_update_jelly_accel(delta)
	if _carry_layer:
		var controller := get_parent() as PlayerController
		var holding := controller != null and controller.is_carrying()
		_carry_blend = lerpf(_carry_blend, 1.0 if holding else 0.0, 1.0 - exp(-CARRY_BLEND_RATE * delta))
		_tree.set(_carry_parameter, _carry_blend)
	# See "Wrestle": the legs step under a hold-up clip while the pair moves.
	_wrestle_clock += delta
	var state := current_state()
	for layered in _wrestle_layers:
		var amount := 0.0
		if layered == state and Tuning.TACKLE_WRESTLE_LEGS:
			var left := _player.get_animation(layered).length - _wrestle_clock
			amount = minf(clampf(speed / Tuning.TACKLE_WRESTLE_LEGS_SPEED, 0.0, 1.0),
				minf(clampf(_wrestle_clock / WRESTLE_LEGS_FADE_IN, 0.0, 1.0),
					clampf((left - WRESTLE_LEGS_FADE_OUT.y) / (WRESTLE_LEGS_FADE_OUT.x - WRESTLE_LEGS_FADE_OUT.y), 0.0, 1.0)))
		_tree.set("parameters/%s/%s/blend_position" % [layered, GAIT_NODE], _blend)
		_tree.set("parameters/%s/%s/scale" % [layered, STRIDE_NODE], _stride_rate)
		_tree.set("parameters/%s/%s/blend_amount" % [layered, WRESTLE_LEGS_NODE], amount)


## clip -> {"speed", "cadence"} as measured — see "Stride matching".
func stride_measurements() -> Dictionary:
	return _strides


func _stride_rate_for(speed: float) -> float:
	var reach := _blend.length()
	if _strides.is_empty() or reach < 0.0001:
		return 1.0
	reach = minf(reach, 1.0)
	# See "Back and side gaits": from 45 degrees off dead ahead round to
	# straight back the rate comes from the back and strafe clips, handed over
	# smoothly across the 45 so a heading swinging through it doesn't jump the
	# cadence.
	var side_share := 0.0
	if _side_gaits:
		side_share = _side_share()
		if side_share >= 1.0:
			return lerpf(1.0, _side_rate(), clampf(reach / STRIDE_FADE, 0.0, 1.0))
	# The ground speed and cadence the blend is showing, from the clips at
	# its anchors: idle -> jog_fwd covers no ground at one end and the jog's
	# at the other, jog_fwd -> run_fwd in between, run_back going backwards.
	# The strafes and diagonals ride along with the forward clips — a turn
	# leaves the body's speed, and so the rate, much where it was.
	var authored := 0.0
	var cadence := 0.0
	var backwards := _blend.y < -absf(_blend.x) and not _side_gaits
	if backwards:
		var back: Dictionary = _strides.get(&"run_back", {})
		authored = reach * float(back.get("speed", 0.0))
		cadence = float(back.get("cadence", 0.0))
	else:
		var jog: Dictionary = _strides.get(&"jog_fwd", {})
		var run: Dictionary = _strides.get(&"run_fwd", jog)
		var walk: Dictionary = _strides.get(WALK_CLIP, {})
		if not walk.is_empty() and reach <= WALK_BLEND:
			authored = reach / WALK_BLEND * float(walk.get("speed", 0.0))
			cadence = float(walk.get("cadence", 0.0))
		elif not walk.is_empty() and reach <= JOG_BLEND:
			var w := (reach - WALK_BLEND) / (JOG_BLEND - WALK_BLEND)
			authored = lerpf(float(walk.get("speed", 0.0)), float(jog.get("speed", 0.0)), w)
			cadence = lerpf(float(walk.get("cadence", 0.0)), float(jog.get("cadence", 0.0)), w)
		elif reach <= JOG_BLEND:
			authored = reach / JOG_BLEND * float(jog.get("speed", 0.0))
			cadence = float(jog.get("cadence", 0.0))
		else:
			var t := (reach - JOG_BLEND) / (1.0 - JOG_BLEND)
			authored = lerpf(float(jog.get("speed", 0.0)), float(run.get("speed", 0.0)), t)
			cadence = lerpf(float(jog.get("cadence", 0.0)), float(run.get("cadence", 0.0)), t)
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if skeleton != null:
		authored *= skeleton.global_basis.get_scale().x
	if authored < 0.05 or cadence <= 0.0:
		return 1.0
	if backwards:
		return lerpf(1.0, clampf(speed / authored, 1.0, STRIDE_BACK_MAX_RATE), clampf(reach / STRIDE_FADE, 0.0, 1.0))
	var steps := clampf(remap(speed, Tuning.JOG_SPEED, Tuning.SPRINT_SPEED, STRIDE_CADENCE.x, STRIDE_CADENCE.y),
		STRIDE_CADENCE_LIMITS.x, STRIDE_CADENCE_LIMITS.y)
	var floor_rate := STRIDE_MIN_RATE_WITH_WALK if _strides.has(WALK_CLIP) else STRIDE_MIN_RATE
	var rate := clampf(speed / authored, floor_rate, maxf(steps / cadence, floor_rate))
	var fade := clampf(reach / STRIDE_FADE, 0.0, 1.0)
	if side_share <= 0.0:
		return lerpf(1.0, rate, fade)
	return lerpf(lerpf(1.0, rate, fade), lerpf(1.0, _side_rate(), fade), side_share)


## ── Back and side gaits (Tuning.LOCO_SIDE_GAITS) ──────────────────────
## A stance foot has to sweep back under the hips at the body's speed or it
## skates. The forward gaits get that from the stride rate; going backwards or
## sideways the clips were Build 6's, whose foot sweeps 1.1 m/s under a body
## doing 3-4.2, and the blend only gave them 36-50% weight (the rest idle), so
## the feet slid at the body's own speed (anim_audit slip 3.2-4.0 m/s). Builds
## 7 and 8 now have back and side clips authored with a 2.2-2.9 m/s sweep
## (SIDE_CLIPS: the strafes, run_back and the two back diagonals), and:
##  - each sits in the blend space at the speed its foot sweeps, along the
##    direction it travels, so any blend position inside their ring sweeps the
##    body's speed at the clip's own cadence (the barycentric weights of a
##    clip at half its anchor give half its sweep, as the walk and jog do);
##  - each is repeated out to LOCO_SIDE_HULL so a point past the ring is
##    between two copies of one clip, not projected onto a sprint diagonal;
##  - past the ring the clips are played faster by how far out the point is
##    (_side_rate), up to LOCO_SIDE_MAX_RATE;
##  - the foot planter runs going backwards too, with its reach cut so a
##    held foot doesn't end up in front of the body;
##  - the shepherd's crouch is the clips' own pose with the hips lowered and
##    the legs solved back to their ankles (_crouch_on_ankles).
## True where this model's back and side clips are the stride-matched ones:
## the model is listed and every SIDE_CLIPS clip measured.
func _side_gaits_for_model() -> bool:
	if not Tuning.LOCO_SIDE_GAITS or not Tuning.LOCO_SIDE_GAIT_MODELS.has(_model_key()):
		return false
	for clip: Array in SIDE_CLIPS:
		if not _strides.has(clip[0]):
			return false
	return true


## Lays the SIDE_CLIPS out in the blend space. A clip sits at the speed its
## planted foot sweeps at (its authored ground speed, scaled by the rig like
## the stride rate is, over SPRINT_SPEED) along the direction it travels, so
## any blend position inside the ring of them (a share of two clips, the rest
## idle) sweeps exactly the body's speed at the clips' own cadence.
func _side_geometry() -> void:
	_side_points.clear()
	_side_edges.clear()
	if not _side_gaits:
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	var rig_scale := skeleton.global_basis.get_scale().x if skeleton != null else 1.0
	for clip: Array in SIDE_CLIPS:
		var radius := float((_strides[clip[0]] as Dictionary).get("speed", 0.0)) * rig_scale / Tuning.SPRINT_SPEED
		var angle := deg_to_rad(float(clip[1]))
		_side_points.append(Vector2(-sin(angle), cos(angle)) * radius)
	# The ring's edges, each with its normal turned away from the origin...
	for i in _side_points.size() - 1:
		var a := _side_points[i]
		var b := _side_points[i + 1]
		var normal := Vector2((b - a).y, -(b - a).x).normalized()
		if normal.dot(a) < 0.0:
			normal = -normal
		if normal.dot(a) > 0.001:
			_side_edges.append([normal, normal.dot(a)])
	# ...and the two upright edges forward from the strafes, past which a
	# sideways-and-forward blend is on the strafes' own anchors.
	_side_edges.append([Vector2.LEFT, -_side_points[0].x])
	_side_edges.append([Vector2.RIGHT, _side_points[_side_points.size() - 1].x])


## How far out a blend position is through the ring of back and side clips:
## 1 on it, 2 twice as far. The Minkowski gauge of the ring's polygon, which
## for a convex one is the largest of its edges' ratios. Zero going straight
## ahead.
func _side_gauge(at: Vector2) -> float:
	var out := 0.0
	for edge: Array in _side_edges:
		out = maxf(out, at.dot(edge[0] as Vector2) / float(edge[1]))
	return out


## The stride rate for a blend position that is backwards or more sideways
## than forwards. Inside the ring of clips the weights already give the body's
## speed, so the rate is 1; outside it (clamped to full weight) the feet are
## short by how far out the point is, which is how much faster the clips must
## turn over. Capped (LOCO_SIDE_MAX_RATE) like the forward gaits' cadence: past
## it the feet are left to skate a little.
func _side_rate() -> float:
	return clampf(_side_gauge(_blend), 1.0, Tuning.LOCO_SIDE_MAX_RATE)


## 0 going forward, 1 backwards or sideways, handed over across the 45 degree
## line (see _stride_rate_for).
func _side_share() -> float:
	return smoothstep(-0.25, 0.25, (absf(_blend.x) - _blend.y) / maxf(_blend.length(), 0.0001))


## 0..1: how much of the pose the back and side clips are. They are crouched
## already (hips 10-15 cm down, knees bent past 90 at the deepest), so the
## shepherd's crouch on them is done another way (_crouch_on_ankles): the
## added bend on top of them was a squat with the hips bobbing 28 cm a stride.
func _side_weight() -> float:
	if not _side_gaits:
		return 0.0
	return _side_share() * clampf(_side_gauge(_blend), 0.0, 1.0)


func _update_lean(speed: float, delta: float) -> void:
	var accel := (speed - _last_speed) / maxf(delta, 0.0001)
	_last_speed = speed
	var running := _blend.y > 0.1 and current_state() == LOCOMOTION_STATE and not ragdoll_active
	var target := 0.0
	if running:
		target = clampf(accel * LEAN_PER_ACCEL_DEG + speed / Tuning.SPRINT_SPEED * LEAN_AT_SPRINT_DEG,
			LEAN_LIMITS_DEG.x, LEAN_LIMITS_DEG.y)
	var rate := LEAN_SMOOTHING
	if running and absf(target) < absf(_lean_deg) and signf(target) != -signf(_lean_deg):
		rate = LEAN_RELEASE_SMOOTHING
	_lean_deg = lerpf(_lean_deg, target, 1.0 - exp(-rate * delta))
	_update_brake(speed, accel, delta)

	# Turn bank, off the velocity the body really has (a bare blend from the
	# animation viewer has no body, so no bank).
	var body := get_parent() as CharacterBody3D
	var bank := 0.0
	if body != null:
		var velocity := Vector3(body.velocity.x, 0.0, body.velocity.z)
		var sideways := (velocity - _last_velocity).dot(body.global_basis.x.normalized()) / maxf(delta, 0.0001)
		_last_velocity = velocity
		if running:
			bank = clampf(rad_to_deg(atan(sideways / Tuning.GRAVITY)) * BANK_SHARE, -BANK_MAX_DEG, BANK_MAX_DEG)
	_bank_deg = lerpf(_bank_deg, bank, 1.0 - exp(-(BANK_SMOOTHING if running else LEAN_SMOOTHING) * delta))


## See Tuning "Braking posture". From the body's change of speed, only while
## it slows going forwards in locomotion (a backpedal or a strafe pulling up
## is not a plant). Physics frame, beside the drive lean.
func _update_brake(speed: float, accel: float, delta: float) -> void:
	# Past what the legs can brake (BRAKING, with a margin for the frame's
	# rounding) the speed was taken by a contact, not a plant: a knock, a
	# shove, a tackle. Showing the posture then put it on the pose a ragdoll is
	# built from in the frames before it, with the spring's motion handed to the
	# limbs (Build 8 tackles: worst spin 51 -> 94 rad/s, one outcome flipped).
	# The posture lets go at once and stays off until the body is clear of it;
	# so does a spin, and any ragdoll phase, the partial one too (a knock's
	# trunk on physics over animated legs: moving the hips under it tore the
	# waist, 0.04 -> 0.11 m on a contested mark).
	if -accel > Tuning.BRAKING * Tuning.BRAKE_CONTACT_MARGIN:
		_brake_hold = Tuning.BRAKE_CONTACT_HOLD
	_brake_hold = maxf(_brake_hold - delta, 0.0)
	var controller := get_parent() as PlayerController
	var physical := controller != null and controller.ragdoll_controller() != null \
		and controller.ragdoll_controller().phase() != PlayerRagdoll.Phase.OFF
	if not Tuning.BRAKE_POSE or not _brake_model_ok() or ragdoll_active or physical \
			or _spin_yaw_set or _brake_hold > 0.0:
		_brake = 0.0
		_brake_rate = 0.0
		_braking = false
		return
	var running := current_state() == LOCOMOTION_STATE and _shepherd < 0.01
	var target := 0.0
	if running and -accel > Tuning.BRAKE_DECEL_MIN and _blend.y > absf(_blend.x) * 0.5:
		if not _braking:
			_braking = true
			_brake_from = speed - accel * delta   # the speed a frame ago
		target = clampf(-accel / Tuning.BRAKING, 0.0, 1.0) * clampf(_brake_from / Tuning.SPRINT_SPEED, 0.0, 1.0)
	else:
		_braking = false
	# A critically damped spring, not a first-order ease: that started at full
	# rate, a one-frame kick on the arms at the plant (10 rad/s of jerk).
	# Leaving locomotion (pulling up into a kick or a mark) it eases out over
	# the action clip at BRAKE_EXIT_RATE; dropped in one frame it was a trunk
	# snap of up to 7 rad/s more on a contested mark (contact_sweep).
	var w := Tuning.BRAKE_RISE_RATE if target > _brake else \
		(Tuning.BRAKE_RELEASE_RATE if running else Tuning.BRAKE_EXIT_RATE)
	_brake_rate += (w * w * (target - _brake) - 2.0 * w * _brake_rate) * delta
	_brake = clampf(_brake + _brake_rate * delta, 0.0, 1.0)


var _brake_model := -1
func _brake_model_ok() -> bool:
	if _brake_model < 0:
		_brake_model = 1 if Tuning.BRAKE_POSE_MODELS.has(_model_key()) else 0
	return _brake_model == 1


## The braking posture on the mixed pose, after the foot planter: hips down
## and back with both ankles left where they are (legs re-solved), trunk
## tipped back, upper arms forward. Only the hips' position is written, the
## one position any clip keys (MOTOR_CONTROL_AUDIT 8b).
func _apply_brake_pose() -> void:
	if _brake < 0.005 or _rig == null or ragdoll_active:
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	var body := get_parent() as Node3D
	if skeleton == null or body == null:
		return
	if _hips_position_animated < 0:
		_hips_position_animated = 1 if _position_animated(&"Hips") else 0
	var hips := skeleton.find_bone(&"Hips")
	if _hips_position_animated != 1 or hips < 0 or skeleton.get_bone_parent(hips) >= 0:
		return
	var to_skeleton := skeleton.global_basis.orthonormalized().inverse()
	var right := (to_skeleton * body.global_basis.x).normalized()
	var forward := (to_skeleton * -body.global_basis.z).normalized()
	var up := (to_skeleton * body.global_basis.y).normalized()
	var ankles: Array[Vector3] = []
	for foot: StringName in [&"LeftFoot", &"RightFoot"]:
		var idx := skeleton.find_bone(foot)
		if idx < 0:
			return
		ankles.append(skeleton.global_transform * skeleton.get_bone_global_pose(idx).origin)
	var b := _brake
	skeleton.set_bone_pose_position(hips, skeleton.get_bone_pose_position(hips)
		- up * Tuning.BRAKE_HIPS_DROP * b - forward * Tuning.BRAKE_HIPS_BACK * b)
	if _planter == null:
		_planter = FootPlanter.new()
	for leg in 2:
		_planter.place_ankle(skeleton, leg, ankles[leg])
	# As the shepherd's lean, the other way: a positive turn about `right` tips
	# an upward bone back, and swings a hanging arm forward.
	if _lean_bone >= 0:
		_turn_bone(skeleton, _lean_bone, Quaternion(right, deg_to_rad(Tuning.BRAKE_LEAN_DEG * b)))
		# Eyes stay on the play: the head takes most of the tip back out again.
		var head := skeleton.find_bone(&"head")
		if head >= 0:
			_turn_bone(skeleton, head, Quaternion(right, -deg_to_rad(Tuning.BRAKE_LEAN_DEG * Tuning.BRAKE_HEAD_LEVEL * b)))
	for arm: StringName in [&"LeftUpperArm", &"RightUpperArm"]:
		var idx := skeleton.find_bone(arm)
		if idx >= 0:
			_turn_bone(skeleton, idx, Quaternion(right, deg_to_rad(Tuning.BRAKE_ARMS_DEG * b)))


## Arms kept out of the trunk on the final pose (ArmGuard; Tuning.ARM_GUARD,
## models in ARM_GUARD_MODELS). After every pass that moves the arms or the
## trunk (the blend, lean, idle life, stance, brake) and before the ball is
## put in the hands, so BallHold follows wherever the hands end up. Only in
## locomotion: an action clip's hands are where its ball is.
var _arm_guard: ArmGuard
var _arm_guard_model := ""
## The deepest the guard found on its last frame (m), for checks.
var arm_guard_depth := 0.0
## What it couldn't push out (m), for checks.
var arm_guard_left := 0.0


func _apply_arm_guard(controller: PlayerController, delta: float) -> void:
	arm_guard_depth = 0.0
	arm_guard_left = 0.0
	if not Tuning.ARM_GUARD or _rig == null or ragdoll_active or current_state() != LOCOMOTION_STATE:
		if _arm_guard != null:
			_arm_guard.reset()
		return
	var model := _model_key()
	if not Tuning.ARM_GUARD_MODELS.has(model):
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if skeleton == null:
		return
	if _arm_guard == null or _arm_guard_model != model:
		_arm_guard = ArmGuard.new(skeleton, model)
		_arm_guard_model = model
	arm_guard_depth = _arm_guard.apply(skeleton, controller != null and controller.is_carrying(), delta)
	arm_guard_left = _arm_guard.left


## Both wrists spread so a two-handed hold has the football between the palms
## (Tuning.BALL_GRIP_FIT). The clip's own hands, and anything layered on them
## since, are only ever moved apart, each by half of what is missing.
var _grip_fit_w := 0.0
## How far each wrist was moved on the last frame (m), for checks.
var grip_fit_spread := 0.0


func _apply_grip_fit(controller: PlayerController, delta: float) -> void:
	grip_fit_spread = 0.0
	if not Tuning.BALL_GRIP_FIT or _rig == null or controller == null or _grip.is_empty() \
			or ragdoll_active or not Tuning.BALL_GRIP_FIT_MODELS.has(_model_key()):
		_grip_fit_w = 0.0
		return
	# Two hands on it: carried, not a one-handed clip or the fend, and not yet
	# dropped to the boot.
	var both := controller.is_carrying() and not ONE_HAND_STATES.has(current_state()) and _fend <= 0.01 \
		and not (controller.current_action() == Tuning.Action.KICK and controller.action_elapsed() >= KICK_RELEASE_TIME)
	# In fast: until the wrists are apart the two grips disagree, and the ball
	# leans toward one hand (GRIP_SPLIT). Out gently, for a hand-off.
	_grip_fit_w = lerpf(_grip_fit_w, 1.0 if both else 0.0, 1.0 - exp(-(60.0 if both else 14.0) * delta))
	if _grip_fit_w < 0.01:
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if skeleton == null:
		return
	var chains: Array = []
	var palms: Array[Vector3] = []
	var along := Vector3.ZERO
	for side: String in ["Left", "Right"]:
		var chain := [skeleton.find_bone(side + "UpperArm"), skeleton.find_bone(side + "LowerArm"),
			skeleton.find_bone(side + "Hand")]
		if chain.has(-1):
			return
		var pose := skeleton.get_bone_global_pose(chain[2])
		chains.append(chain)
		palms.append(pose.origin + pose.basis.y.normalized() * PALM_REACH)
		along += pose.basis.y.normalized()
	var gap := palms[0] - palms[1]
	# Across the ball only: one hand further down the fingers than the other
	# isn't room between them.
	along = along.normalized()
	gap -= along * gap.dot(along)
	var missing := 2.0 * Tuning.BALL_GRIP_OFF - gap.length()
	if missing <= 0.002 or gap.length() < 0.02 or palms[0].distance_to(palms[1]) > 0.34:
		return
	grip_fit_spread = missing * 0.5 * _grip_fit_w
	for i in 2:
		var chain: Array = chains[i]
		var root := skeleton.get_bone_global_pose(chain[0]).origin
		var wrist := skeleton.get_bone_global_pose(chain[2])
		var pole := skeleton.get_bone_global_pose(chain[1]).origin - root
		var keep := wrist.basis.get_rotation_quaternion()
		ArmIK.solve(skeleton, chain[0], chain[1], chain[2],
			wrist.origin + gap.normalized() * (grip_fit_spread if i == 0 else -grip_fit_spread), pole.normalized())
		ArmIK.set_global_rotation(skeleton, chain[2], keep)


## Arms out of other players (LimbClearance; Tuning's "Arm guard"). After the
## catch reach, which aims both hands at the ball without knowing whose chest
## is in the way, and before BallHold reads the hands.
var _limb_clearance: LimbClearance
var _limb_clearance_skeleton: Skeleton3D
## How far inside another player an arm was on the last frame (m), for checks.
var limb_clearance_depth := 0.0


func _apply_limb_clearance(controller: PlayerController, delta: float) -> void:
	limb_clearance_depth = 0.0
	if not Tuning.LIMB_CLEARANCE or _rig == null or controller == null or ragdoll_active \
			or not Tuning.LIMB_CLEARANCE_MODELS.has(_model_key()):
		if _limb_clearance != null:
			_limb_clearance.reset()
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if skeleton == null:
		return
	if _limb_clearance == null or _limb_clearance_skeleton != skeleton:
		_limb_clearance = LimbClearance.new(skeleton)
		_limb_clearance_skeleton = skeleton
	_limb_clearance.apply(skeleton, LimbClearance.capsules_near(controller), delta)
	limb_clearance_depth = _limb_clearance.depth


## ── Catch reach ─────────────────────────────────────────────────────
## Both arms aimed at the ball while this player is going for it, and then
## held on it while the take is secured (CatchReach; Tuning's "Catch reach").
## After the foot clamp, which can lift the hips and everything hung off
## them, and before the ball is put in the hands, so BallHold follows
## wherever the hands end up.
##
## Reaching: the target is a fixed place on the body, where the ball's own
## flight (drag and gravity, the player's pace and his leap carried on) first
## comes inside the arms' comfortable reach of the shoulders, or its closest
## pass if it never does. The hands wait there for it rather than chase it.
## (The first cut aimed at the closest pass to the CatchPoint, which for a
## ball dropping steeply is beside the face: the hands went to the head.)
## The weight comes in over the last CATCH_REACH_LEAD seconds before the ball
## gets there.
##
## Securing: once it is caught and the mark clip is still playing, the target
## is the carry's own hold, a point on the chest, so the take ends as the
## carry begins, palms either side of the ball. The mark clips' cradles cross
## the forearms over the chest (Build 9's: a leap's ended with the ball off
## the shoulder, hanging between two hands on the wrong sides). It goes out at
## CATCH_REACH_FALL when the action ends and the carry layer has the arms.
var _catch_w := 0.0
var _catch_rel := Vector3.ZERO   ## the meeting point, an offset from the body's origin
var _catch_target_w := 0.0       ## what the weight is heading for (for checks)
var _catch_aim := Vector3.INF    ## where the hands are aimed now, skeleton space
var _catch_securing := false     ## the take is being secured on the carry hold (for checks)


func _apply_catch_reach(controller: PlayerController, delta: float) -> void:
	if not Tuning.CATCH_REACH or _rig == null or controller == null or _grip.is_empty() \
			or ragdoll_active or not Tuning.CATCH_REACH_MODELS.has(_model_key()):
		_catch_w = 0.0
		_catch_target_w = 0.0
		_catch_aim = Vector3.INF
		_catch_securing = false
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if skeleton == null:
		return
	var to_skeleton := skeleton.global_transform.affine_inverse()
	var ball := controller.catch_reach_ball()
	var target_w := 0.0
	var aim := _catch_aim
	_catch_securing = false
	if ball != null:
		var shoulders := (shoulder_world_position(&"LeftHand") + shoulder_world_position(&"RightHand")) * 0.5
		if shoulders.is_finite():
			var reach := _arm_reach(skeleton)
			var meeting := _catch_meeting(controller, ball, shoulders - controller.global_position, reach)
			var soon := clampf((Tuning.CATCH_REACH_LEAD - float(meeting.t))
				/ (Tuning.CATCH_REACH_LEAD - Tuning.CATCH_REACH_FULL), 0.0, 1.0)
			var near := 1.0 - smoothstep(reach, reach + Tuning.CATCH_REACH_EXTRA, float(meeting.d))
			target_w = smoothstep(0.0, 1.0, soon) * near
			if target_w > 0.0:
				_catch_rel = meeting.rel
				aim = to_skeleton * (controller.global_position + _catch_rel)
	elif controller.is_carrying() and (_is_mark_action(controller.current_action()) or _scoop_t >= 0.0):
		var hold := _carry_hold_point(skeleton)
		if hold.is_finite():
			_catch_securing = true
			target_w = 1.0
			aim = hold
			if _catch_flight and _catch_from.is_finite():
				# The ball is still flying in to the hold (Catch flight): the
				# hands go with it, not to where it is going. Aimed at the
				# hold from the catch on, an overhead take had the hands at the
				# chest while the ball was still beside the head.
				aim = to_skeleton * (controller.global_transform * _catch_pos)
	_catch_target_w = target_w
	var rate := Tuning.CATCH_REACH_RISE if target_w > _catch_w else Tuning.CATCH_REACH_FALL
	_catch_w = lerpf(_catch_w, target_w, 1.0 - exp(-rate * delta))
	if _catch_w < 0.01:
		_catch_w = 0.0
		_catch_aim = Vector3.INF
		return
	if not aim.is_finite():
		return
	# Eased, so the aim moving from the flight's meeting point to the carry's
	# hold (or a prediction shifting a little) never jumps the hands.
	var follow := Tuning.CATCH_REACH_SECURE_FOLLOW if _catch_securing and not (_catch_flight and _catch_from.is_finite()) \
			else Tuning.CATCH_REACH_AIM_FOLLOW
	_catch_aim = aim if not _catch_aim.is_finite() \
		else _catch_aim.lerp(aim, 1.0 - exp(-follow * delta))
	var basis_in := skeleton.global_basis.orthonormalized().inverse()
	var body := controller as Node3D
	var right := (basis_in * body.global_basis.x).normalized()
	var forward := (basis_in * -body.global_basis.z).normalized()
	CatchReach.apply(skeleton, _grip, _catch_aim, right, forward, _catch_w, _scoop_arms)


static func _is_mark_action(action: Tuning.Action) -> bool:
	return action == Tuning.Action.MARK_SAFE or action == Tuning.Action.MARK_RUNNING \
		or action == Tuning.Action.MARK_AGGRESSIVE


## How far the hands can comfortably reach from the shoulders, world metres:
## the arm's two bones and a hand's grip. A ball inside it is taken with the
## arms bent; past it they are straight.
func _arm_reach(skeleton: Skeleton3D) -> float:
	var hand := skeleton.find_bone(&"RightHand")
	var lower := skeleton.get_bone_parent(hand) if hand >= 0 else -1
	var upper := skeleton.get_bone_parent(lower) if lower >= 0 else -1
	if upper < 0:
		return 0.7
	var span := skeleton.get_bone_global_pose(upper).origin.distance_to(skeleton.get_bone_global_pose(lower).origin) \
		+ skeleton.get_bone_global_pose(lower).origin.distance_to(skeleton.get_bone_global_pose(hand).origin)
	return (span + 0.1) * skeleton.global_basis.get_scale().y * Tuning.CATCH_REACH_COMFORT


## Where the carry clip holds the ball, as the chest has it now (skeleton
## space), or INF with no measured hold.
func _carry_hold_point(skeleton: Skeleton3D) -> Vector3:
	var chest := skeleton.find_bone(&"Chest")
	var key := _model_key()
	if chest < 0 or not _carry_hold_cache.has(key):
		return Vector3.INF
	return skeleton.get_bone_global_pose(chest) * (_carry_hold_cache[key] as Vector3)


## Where `ball`'s flight meets `controller`'s reach, from now: the offset from
## the player's origin (world axes, so a place on the body that moves with it),
## the seconds until then, and how close to the shoulders it gets (`d`). The
## meeting is the first step the ball is inside `reach` of the shoulders
## (`shoulder_off`, from the origin), else its closest pass. Drag and gravity as
## Ball._integrate_forces has them; the player carried on at his present
## velocity, and under gravity too if he is off the ground (a leap). Stops once
## the ball is clearly leaving or on the turf.
func _catch_meeting(controller: PlayerController, ball: Ball, shoulder_off: Vector3,
		reach: float) -> Dictionary:
	const STEP := 1.0 / 60.0
	var origin := controller.global_position
	var body_v := controller.velocity
	var airborne := not controller.is_on_floor()
	var pos := ball.global_position - origin
	var vel := ball.linear_velocity
	var best := pos
	var best_d := (pos - shoulder_off).length()
	var best_t := 0.0
	var t := 0.0
	for i in 60:
		var speed := vel.length()
		if speed > 0.05:
			vel += (-vel * speed * Tuning.BALL_DRAG_COEFF / Tuning.BALL_MASS) * STEP
		vel.y -= Tuning.GRAVITY * STEP
		pos += vel * STEP
		t += STEP
		var body_at := body_v * t
		if airborne:
			body_at.y -= 0.5 * Tuning.GRAVITY * t * t
		else:
			body_at.y = 0.0
		var rel := pos - body_at
		var d := (rel - shoulder_off).length()
		if d < best_d:
			best_d = d
			best = rel
			best_t = t
		if d <= reach:
			break
		if d > best_d + 0.4:
			break
		if pos.y + origin.y < 0.12:
			break
	return {"rel": best, "t": best_t, "d": best_d}


## The catch reach's weight now, 0..1, and what it is heading for (for checks).
func catch_reach_blend() -> float:
	return _catch_w


func catch_reach_target() -> float:
	return _catch_target_w


## The braking posture now, 0..1 (for checks).
func brake_amount() -> float:
	return _brake


## ── Spin ────────────────────────────────────────────────────────────
## A carrier's spin (Tuning's "Juke and spin") turns the body a full circle
## while the run carries on along its curve, so it's the rig that turns, not
## the body: the capsule, the facing and the locomotion blend stay put (the
## legs keep running forward) and the rig's yaw goes round on top. It follows
## PlayerController.spin_yaw at SPIN_YAW_FOLLOW rather than copying it, so a
## spin cut short (a disposal, a hit) eases back to square instead of
## snapping. The rig isn't touched at all unless a spin has been, and not
## while a ragdoll has it.
var _spin_yaw := 0.0
var _spin_yaw_set := false


func _update_spin_yaw(delta: float) -> void:
	var body := get_parent() as PlayerController
	if _rig == null or body == null:
		return
	if ragdoll_active:
		# The ragdoll places the skeleton itself: square the rig up for it.
		if _spin_yaw_set:
			_spin_yaw = 0.0
			_rig.rotation.y = 0.0
			_spin_yaw_set = false
		return
	var wanted := body.spin_yaw()
	if not _spin_yaw_set and absf(wanted) < 0.0001:
		return
	_spin_yaw = lerp_angle(_spin_yaw, wanted, 1.0 - exp(-Tuning.SPIN_YAW_FOLLOW * delta))
	_rig.rotation.y = _spin_yaw
	_spin_yaw_set = true
	if absf(wanted) < 0.0001 and absf(wrapf(_spin_yaw, -PI, PI)) < 0.01:
		_spin_yaw = 0.0
		_rig.rotation.y = 0.0
		_spin_yaw_set = false


## The rig's spin yaw right now, radians (for checks).
func spin_yaw_applied() -> float:
	return _spin_yaw


## Runs on the render frame (AnimationTree's own default process timing,
## decoupled from PlayerController's physics-frame drive() above) so it
## sees this frame's already-mixed skeleton pose — see _clamp_feet_to_
## ground()'s own doc comment for what it does and why it's a whole-body
## lift rather than real per-leg IK. Node order matters: this only sees a
## fresh pose because AnimationTree is an earlier sibling than
## PlayerAnimation under both player.tscn and animation_viewer.gd's
## equivalent (Godot processes siblings in child order), so its mixing has
## already run for this same frame by the time this fires.
func _process(delta: float) -> void:
	var controller := get_parent() as PlayerController
	if not _lod_update(controller, delta):
		return
	if controller != null:
		controller.sync_reaction_pose()
	_apply_lean()
	_apply_press(delta)
	_apply_contact_reaction(delta)
	_apply_idle_life(delta)
	_apply_stance_pose(delta)
	_apply_jostle_pose(delta)
	_apply_wrap_body(delta)
	_plant_feet(controller, delta)
	_apply_catch_step(delta)
	_apply_brake_pose()
	_apply_juke_step(controller, delta)
	_apply_gather_scoop(controller, delta)
	_apply_arm_guard(controller, delta)
	_apply_wrap_arms()
	_clamp_feet_to_ground()
	_apply_catch_reach(controller, delta)
	_apply_limb_clearance(controller, delta)
	_apply_grip_fit(controller, delta)
	if controller != null:
		controller.apply_ragdoll_handback()
	_update_ball_hold()
	_sample_limb_motion(controller, delta)


## Animation level of detail (Tuning.ANIM_LOD_*). A far free runner's tree
## is switched to manual and advanced every 2nd or 4th frame with the time it
## missed; the post-mix passes run only on those frames too (they sit on top
## of the tree's pose, and the tree rewrites the bones each time, so running
## them on a frame the tree skipped would stack the lean). Returns whether
## this frame should run the passes. With no camera (headless sweeps, the
## viewer before a camera exists) nobody is far, so nothing changes there.
func _lod_update(controller: PlayerController, delta: float) -> bool:
	var step := _lod_step(controller)
	if step <= 1:
		if _lod_manual:
			_lod_manual = false
			lod_mode_flips += 1
			_tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
			_lod_owed = 0.0
			_lod_frame = 0
		_lod_pass_delta = delta
		return true
	if not _lod_manual:
		_lod_manual = true
		lod_mode_flips += 1
		_tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		_lod_frame = _lod_phase % step
	_lod_owed += delta
	_lod_frame += 1
	if _lod_frame < step and not record_frame:
		return false
	_lod_frame = 0
	_lod_pass_delta = _lod_owed
	_tree.advance(_lod_owed)
	_lod_owed = 0.0
	return true


## Back to the full rate now. Switching the tree's callback mode resets it to its start
## state (AnimationMixer re-activates itself), so this has to come BEFORE a travel, never
## after: a far body whose action was travelled while the tree was still in manual mode
## had it wiped by the next frame's wake-up and stood in `locomotion` for the whole
## action (2026-12-29: the AI ruckman's hit-out never raised its arm, ruck_ai_check and
## ruck_contest_check, and any far kick, mark or tackle played no clip at all).
func _lod_wake() -> void:
	if not _lod_manual or _tree == null:
		return
	_lod_manual = false
	lod_mode_flips += 1
	_tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
	_lod_owed = 0.0
	_lod_frame = 0


## 1 for full rate, else how many frames between updates.
func _lod_step(controller: PlayerController) -> int:
	if not lod_enabled or not Tuning.ANIM_LOD_ENABLED or controller == null or _tree == null or not _tree.active 			or ragdoll_active or controller.is_ragdolled() or controller.is_carrying() 			or controller.brain() is HumanBrain or current_state() != LOCOMOTION_STATE:
		return 1
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return 1
	var d := camera.global_position.distance_to(controller.global_position)
	if d > Tuning.ANIM_LOD_FAR_DISTANCE:
		return 4
	# Nobody sees a runner who is outside the shot (a chase camera sees a small
	# slice of the ground, and everyone is within ANIM_LOD_NEAR_DISTANCE of it).
	if Tuning.ANIM_LOD_OFFSCREEN and d > Tuning.ANIM_LOD_OFFSCREEN_MIN_DISTANCE \
			and not _in_shot(camera, controller.global_position):
		return 4
	if d > Tuning.ANIM_LOD_NEAR_DISTANCE:
		return 2
	return 1


## Whether a body standing at `at` is, or is about to be, in `camera`'s shot: the
## centre, the head, and a metre to either side, so one half in at the edge counts.
func _in_shot(camera: Camera3D, at: Vector3) -> bool:
	var side := camera.global_transform.basis.x * 1.2
	var chest := at + Vector3.UP * 0.9
	return camera.is_position_in_frustum(chest) or camera.is_position_in_frustum(chest + side) \
		or camera.is_position_in_frustum(chest - side) or camera.is_position_in_frustum(at + Vector3.UP * 1.9)


## Tips the Spine by _lean_deg about the body's own left-right axis and
## rolls it by _bank_deg about its forward axis, on top of whatever the tree
## just wrote — see "Drive lean" and "Turn bank". The tree rewrites the bone
## every frame (_find_lean_bone checked it can), so this never stacks.
func _apply_lean() -> void:
	if _rig == null or ragdoll_active or _lean_bone < 0 \
			or (absf(_lean_deg) < 0.05 and absf(_bank_deg) < 0.05):
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	var body := get_parent() as Node3D
	if skeleton == null or body == null:
		return
	# The body's axes in skeleton space, then in the bone's parent's frame:
	# a rotation about a skeleton-space axis applied to the bone's global
	# pose is the same rotation about that axis taken into its parent's
	# frame, applied to its local pose. Forward is -Z, so tipping +Y toward
	# it is a negative turn about +X, and tipping it toward +X a positive
	# turn about -Z.
	var to_skeleton := skeleton.global_basis.orthonormalized().inverse()
	var right := (to_skeleton * body.global_basis.x).normalized()
	var forward := (to_skeleton * -body.global_basis.z).normalized()
	var parent := skeleton.get_bone_parent(_lean_bone)
	if parent >= 0:
		var to_parent := skeleton.get_bone_global_pose(parent).basis.orthonormalized().inverse()
		right = (to_parent * right).normalized()
		forward = (to_parent * forward).normalized()
	var turn := Quaternion(right, -deg_to_rad(_lean_deg)) * Quaternion(forward, deg_to_rad(_bank_deg))
	skeleton.set_bone_pose_rotation(_lean_bone, turn * skeleton.get_bone_pose_rotation(_lean_bone))


## See "Contact reaction". `push` is the velocity change the contact gave
## this body (world, m/s); `hands` brings the arms up to the other body.
func react_to_contact(push: Vector3, hands := false) -> void:
	var body := get_parent() as Node3D
	if ragdoll_active or body == null:
		return
	var flat := Vector3(push.x, 0.0, push.z)
	_sway_rate += Vector2(flat.dot(body.global_basis.x), flat.dot(-body.global_basis.z)) \
		* CONTACT_SWAY_KICK_DEG
	if hands:
		_brace_hold = CONTACT_HANDS_HOLD


## See "Wrestle": lean `degrees` toward `direction` (world) until told
## otherwise; zero lets it go.
func set_press(direction: Vector3, degrees: float) -> void:
	var body := get_parent() as Node3D
	direction.y = 0.0
	if body == null or direction.length_squared() < 0.0001 or degrees <= 0.0:
		_press_target = Vector2.ZERO
		return
	direction = direction.normalized()
	_press_target = Vector2(direction.dot(body.global_basis.x.normalized()),
		direction.dot(-body.global_basis.z.normalized())) * degrees


func _apply_press(delta: float) -> void:
	_press = _press.lerp(_press_target, 1.0 - exp(-PRESS_SMOOTHING * delta))
	if ragdoll_active or _lean_bone < 0 or _rig == null or _press.length() < 0.05:
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	var body := get_parent() as Node3D
	if skeleton == null or body == null:
		return
	var to_skeleton := skeleton.global_basis.orthonormalized().inverse()
	var right := (to_skeleton * body.global_basis.x).normalized()
	var forward := (to_skeleton * -body.global_basis.z).normalized()
	_turn_bone(skeleton, _lean_bone, Quaternion(right, -deg_to_rad(_press.y))
		* Quaternion(forward, deg_to_rad(_press.x)))


## A knock handing its trunk back from physics (PlayerRagdoll): the sway
## starts at the tilt the body really has (degrees right, forward) and
## settles from there, rather than the animation starting upright.
func adopt_lean(tilt: Vector2) -> void:
	_sway = tilt.limit_length(CONTACT_SWAY_MAX_DEG)
	_sway_rate = Vector2.ZERO


## Drops any contact reaction at once: a ragdoll taking over (even while
## its first build is pending) starts from the plain animated pose, and
## the hit it's taking is its own reaction.
func clear_contact_reaction() -> void:
	_sway = Vector2.ZERO
	_sway_rate = Vector2.ZERO
	_brace = 0.0
	_brace_hold = 0.0


## True while a contact reaction is still moving the pose (for checks).
func contact_reaction_active() -> bool:
	return _sway.length() > 0.05 or _sway_rate.length() > 0.5 or _brace > 0.01


## The trunk's sway and brace, then the fend arm on top of whatever pose
## that left. The fend runs on its own: it used to sit inside the sway pass
## and so was skipped whenever no contact was moving the pose, which is
## almost every fend (playtest 2026-11-16: "still can't see the fend off").
func _apply_contact_reaction(delta: float) -> void:
	if ragdoll_active:
		clear_contact_reaction()
		_fend = 0.0
		_ruck_age = -1.0
		_ruck_tilt = 0.0
		_ruck_palm = 0.0
		_ruck_palm_hold = 0.0
		return
	_apply_contact_sway(delta)
	_apply_fend(delta)
	_apply_fend_held(_lod_pass_delta)
	_apply_ruck_contact(_lod_pass_delta)


func _apply_contact_sway(delta: float) -> void:
	if not contact_reaction_active() and _brace_hold <= 0.0:
		return
	# Semi-implicit spring: steady at physics and render rates alike.
	var omega := TAU * CONTACT_SWAY_HZ
	_sway_rate += (-_sway * omega * omega - _sway_rate * 2.0 * CONTACT_SWAY_DAMPING * omega) * delta
	_sway += _sway_rate * delta
	if _sway.length() > CONTACT_SWAY_MAX_DEG:
		_sway = _sway.normalized() * CONTACT_SWAY_MAX_DEG
		_sway_rate -= _sway.normalized() * maxf(_sway_rate.dot(_sway.normalized()), 0.0)
	_brace_hold = maxf(_brace_hold - delta, 0.0)
	var rate := CONTACT_HANDS_RISE if _brace_hold > 0.0 else CONTACT_HANDS_FALL
	_brace = lerpf(_brace, 1.0 if _brace_hold > 0.0 else 0.0, 1.0 - exp(-rate * delta))
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D if _rig != null else null
	var body := get_parent() as Node3D
	if skeleton == null or body == null:
		return
	var to_skeleton := skeleton.global_basis.orthonormalized().inverse()
	var right := (to_skeleton * body.global_basis.x).normalized()
	var forward := (to_skeleton * -body.global_basis.z).normalized()
	# As in _apply_lean: a skeleton-space turn taken into the bone's parent's
	# frame. Forward sway tips the spine forward, sideways rolls it.
	if _lean_bone >= 0:
		_turn_bone(skeleton, _lean_bone, Quaternion(right, -deg_to_rad(_sway.y))
			* Quaternion(forward, deg_to_rad(_sway.x)))
	if _brace > 0.01:
		var controller := body as PlayerController
		if controller != null and controller.is_carrying():
			return   # the carry layer has the arms (see "Ball carry")
		if _hands_on_other(skeleton, body, right, forward):
			return
		for bone_name in CONTACT_ARM_BONES:
			var bone := skeleton.find_bone(bone_name)
			if bone >= 0:
				# Opposite sign to the lean's: that tips an upward bone forward,
				# this swings a hanging one forward.
				_turn_bone(skeleton, bone, Quaternion(right, deg_to_rad(CONTACT_HANDS_REACH_DEG * _brace)))


## The other body a brace's hands go to (set_hands_target), if any.
var _hands_target: Node3D = null

## Fend-off (6Y): the arm's blend (0-1) and who it's aimed at. The ball stays
## in the other hand (_hands_hold), the fend hand goes out straight.
var _fend := 0.0
var _fend_target: Node3D = null
const FEND_REACH := 0.75   ## m ahead of the shoulder when there's nobody to push
## Which hand: -1 the left, +1 the right (Tuning.FEND_SIDE_HAND: the one on the
## opponent's side, chosen as the fend starts and held until it is let go).
var _fend_side := -1.0
var _fend_side_set := false
var _fend_side_firm := false   ## chosen with an opponent in view (or the arm is committed)
var _fend_age := -1.0          ## s into the fend (PlayerController.fend_age), -1 when none
var _fend_model := -1
## Where the palm is going on the man's chest this frame (the surface point the arm's IK is
## aimed at), INF when the arm is not on a man. fend_palm_gap measures against it.
var _fend_chest := Vector3.INF
## The flat palm's surface point in the fending hand's own frame (Tuning.FEND_PALM_FLAT), INF when the
## arm is not laid on a man that way. fend_palm_gap measures this point against _fend_chest.
var _fend_palm_local := Vector3.INF
## How far the arms are out for a man being held off (_apply_fend_held), 0-1.
var _held_arms := 0.0
## How far the trunk is rocked back for a man being held off (_apply_fend_held), degrees.
var _held_rock := 0.0
## The ruck meeting (start_ruck_contact / _apply_ruck_contact): seconds since it, -1 when none; the
## flat world direction off the other man; the peak tilt (degrees); the tilt now; the man he met; how
## long the free palm is still held on his chest; and how far it is on, 0-1.
var _ruck_age := -1.0
var _ruck_away := Vector3.ZERO
var _ruck_tilt_deg := 0.0
var _ruck_tilt := 0.0
var _ruck_rival: Node3D = null
var _ruck_palm_hold := 0.0
var _ruck_palm := 0.0


func set_fend_target(other: Node3D) -> void:
	_fend_target = other


## How far the fending palm is from the spot on his chest it is going to, in metres, INF
## when the arm is not out or not on a man. The controller lands the palm (Tuning.FEND_LOCK)
## when this is under FEND_PALM_TOUCH: the hand really is on him.
func fend_palm_gap() -> float:
	if _fend <= 0.5 or not _fend_chest.is_finite():
		return INF
	if _fend_palm_local.is_finite():
		# The flat palm (Tuning.FEND_PALM_FLAT): its surface point, against the spot on his shirt.
		var skeleton := _skeleton_or_null()
		var hand := skeleton.find_bone(StringName(String(fend_hand()))) if skeleton != null else -1
		if hand < 0:
			return INF
		return (skeleton.global_transform * (skeleton.get_bone_global_pose(hand) * _fend_palm_local)).distance_to(_fend_chest)
	var palm := hand_world_position(fend_hand())
	return palm.distance_to(_fend_chest) if palm.is_finite() else INF


## The carrier's fending arm as world points [shoulder, elbow, hand], empty when it is not out:
## the man being held off keeps his own hands clear of it (_apply_fend_held).
func fend_arm_points() -> PackedVector3Array:
	var out := PackedVector3Array()
	if _fend <= 0.3:
		return out
	var skeleton := _skeleton_or_null()
	if skeleton == null:
		return out
	var prefix := "Left" if _fend_hand_side() < 0.0 else "Right"
	for bone_name in ["UpperArm", "LowerArm", "Hand"]:
		var bone := skeleton.find_bone(StringName(prefix + bone_name))
		if bone < 0:
			return PackedVector3Array()
		out.append(skeleton.global_transform * skeleton.get_bone_global_pose(bone).origin)
	# Then the axis of his trunk: the hips and the top of the chest.
	var hips := skeleton.find_bone(&"Hips")
	var chest := skeleton.find_bone(&"Chest")
	if hips < 0 or chest < 0:
		return out
	out.append(skeleton.global_transform * skeleton.get_bone_global_pose(hips).origin)
	out.append(skeleton.global_transform * skeleton.get_bone_global_pose(chest).origin + Vector3.UP * 0.15)
	return out


## Whether this model has the strike (and so the fend lock): Tuning.FEND_STRIKE_MODELS.
func fend_strike_model() -> bool:
	return _fend_strike_ok()


## Whether this model gets the second-pass fend (the hand on the opponent's
## side, the strike, the trunk into it): Tuning.FEND_STRIKE_MODELS.
func _fend_strike_ok() -> bool:
	if _fend_model < 0:
		_fend_model = 1 if Tuning.FEND_STRIKE_MODELS.has(_model_key()) else 0
	return _fend_model == 1 and (Tuning.FEND_STRIKE or Tuning.FEND_SIDE_HAND)


## The hand that fends now (-1 left, +1 right): the one on the opponent's side
## on a model that has it, else the left, as it always was.
func _fend_hand_side() -> float:
	return _fend_side if _fend_strike_ok() and Tuning.FEND_SIDE_HAND else -1.0


## Which of the two the opponent is on, from the carrier's own right: the left
## hand for a man on the left. Dead ahead keeps the left.
func _pick_fend_side(body: Node3D) -> float:
	var other: Node3D = _fend_target if _fend_target != null and is_instance_valid(_fend_target) else null
	if other == null and body is PlayerController:
		other = (body as PlayerController).fend_look_target()
	if other == null:
		return -1.0
	var lateral := (other.global_position - body.global_position).dot(body.global_basis.x)
	return 1.0 if lateral > 0.05 else -1.0


## The fend arm's blend in and out, and the arm itself (_fend_arm).
func _apply_fend(delta: float) -> void:
	var body := get_parent() as Node3D
	var controller := body as PlayerController
	var fending := controller != null and controller.is_fending()
	_fend_age = controller.fend_age() if controller != null else -1.0
	if fending and _fend_strike_ok():
		var have_target := _fend_target != null and is_instance_valid(_fend_target)
		if not _fend_side_set or (not _fend_side_firm and have_target):
			_fend_side = _pick_fend_side(body)
			_fend_side_set = true
			# Chosen with somebody in view: that's the hand, for this fend.
			if have_target or controller.fend_look_target() != null:
				_fend_side_firm = true
		if have_target or _fend_age >= Tuning.FEND_STRIKE_TIME:
			_fend_side_firm = true
	_fend = lerpf(_fend, 1.0 if fending else 0.0,
		1.0 - exp(-(CONTACT_HANDS_RISE if fending else CONTACT_HANDS_FALL) * delta))
	if _fend <= 0.01:
		_fend_side_set = false
		_fend_side_firm = false
		_fend_chest = Vector3.INF
		_fend_palm_local = Vector3.INF
	if _fend <= 0.01 or _rig == null:
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if skeleton == null:
		return
	var right := (skeleton.global_basis.orthonormalized().inverse() * body.global_basis.x).normalized()
	_fend_arm(skeleton, body, right)


## True while the fend arm is out at all (for checks).
func fend_blend() -> float:
	return _fend


## Which hand is out (&"LeftHand" / &"RightHand") while the arm is, else &"".
func fend_hand() -> StringName:
	if _fend <= 0.01:
		return &""
	return &"LeftHand" if _fend_hand_side() < 0.0 else &"RightHand"


## The fend's straight arm (ArmIK): onto the nearest opponent's chest when one
## is close, else out ahead of the shoulder at FEND_REACH, which is past the
## arm's length, so it locks straight. On a FEND_STRIKE model the palm starts
## cocked near the shoulder and drives out over FEND_STRIKE_TIME while the
## trunk twists that shoulder through and tips into the man, so it reads as a
## push and not an arm that fades in.
func _fend_arm(skeleton: Skeleton3D, body: Node3D, right: Vector3) -> void:
	var strike := _fend_strike_ok() and Tuning.FEND_STRIKE
	var side := _fend_hand_side()
	var prefix := "Left" if side < 0.0 else "Right"
	var upper := skeleton.find_bone(StringName(prefix + "UpperArm"))
	var lower := skeleton.find_bone(StringName(prefix + "LowerArm"))
	var hand := skeleton.find_bone(StringName(prefix + "Hand"))
	if upper < 0 or lower < 0 or hand < 0:
		return
	var ext := 1.0
	if strike and _fend_age >= 0.0:
		ext = smoothstep(0.0, 1.0, clampf(_fend_age / Tuning.FEND_STRIKE_TIME, 0.0, 1.0))
	if strike and _lean_bone >= 0:
		var up_s := (skeleton.global_basis.orthonormalized().inverse() * body.global_basis.y).normalized()
		var twist := deg_to_rad(Tuning.FEND_TWIST_DEG) * ext * _fend * side
		_turn_bone(skeleton, _lean_bone, Quaternion(up_s, twist)
			* Quaternion(right, -deg_to_rad(Tuning.FEND_LEAN_DEG) * ext * _fend))
		# The eyes stay on the man: most of the twist comes back out of the head.
		var head := skeleton.find_bone(&"head")
		if head < 0:
			head = skeleton.find_bone(&"Head")
		if head >= 0:
			_turn_bone(skeleton, head, Quaternion(up_s, -twist * 0.7))
	var shoulder := skeleton.global_transform * skeleton.get_bone_global_pose(upper).origin
	var ahead := -body.global_basis.z
	ahead.y = 0.0
	ahead = ahead.normalized()
	var target_world := shoulder + ahead * FEND_REACH
	_fend_chest = Vector3.INF
	_fend_palm_local = Vector3.INF
	# The flat palm (Tuning.FEND_PALM_FLAT): the hand turned to face his chest, set after the IK below.
	var turned := Basis.IDENTITY
	var flat_palm := false
	if _fend_target != null and is_instance_valid(_fend_target):
		var other_rig := _fend_target.get_node_or_null(^"Rig/Skeleton3D") as Skeleton3D
		var chest_bone := other_rig.find_bone(&"Chest") if other_rig != null else -1
		if chest_bone >= 0:
			var chest := other_rig.global_transform * other_rig.get_bone_global_pose(chest_bone).origin
			if chest.distance_to(shoulder) < FEND_REACH * 2.0:
				var toward := (shoulder - chest).normalized()
				var standoff := 0.0
				if strike:
					# The middle of his chest, on the side of him that faces the carrier's body, the wrist held off the
					# shirt by a hand's length (Tuning's FEND_PALM_*).
					standoff = Tuning.FEND_PALM_STANDOFF
					var facing := body.global_position - _fend_target.global_position
					facing.y = 0.0
					if facing.length_squared() > 0.0001:
						toward = facing.normalized()
					chest += Vector3.DOWN * Tuning.FEND_PALM_DROP
				target_world = chest + toward * (CONTACT_HANDS_SURFACE + standoff)
				_fend_chest = target_world
				var hand_name := StringName(prefix + "Hand")
				if strike and Tuning.FEND_PALM_FLAT and _grip.has(hand_name):
					# The whole palm on his shirt: the hand turned so its normal faces him (fingers up, a stop
					# sign), the wrist put where that turned hand has its palm surface FEND_PALM_AIR off the
					# chest. The IK only aims the wrist, so before this the hand was left edge-on with the
					# fingertips 16 cm inside him (fend_contact_probe).
					var centre: Vector3 = (_grip[hand_name] as Dictionary).centre
					var to_skeleton_basis := skeleton.global_basis.orthonormalized().inverse()
					var flat_toward := toward
					flat_toward.y = 0.0
					flat_toward = flat_toward.normalized()
					turned = CatchReach.palm_basis(centre, to_skeleton_basis * -flat_toward,
						to_skeleton_basis * Vector3.UP)
					_fend_palm_local = Vector3(0.0, CatchReach.PALM_REACH, 0.0) \
						+ CatchReach.palm_normal_local(centre) * Tuning.FEND_PALM_THICK
					var surface := chest + flat_toward * (CONTACT_HANDS_SURFACE + Tuning.FEND_PALM_AIR)
					_fend_chest = surface
					var wrist_s := skeleton.global_transform.affine_inverse() * surface - turned * _fend_palm_local
					target_world = skeleton.global_transform * wrist_s
					flat_palm = true
	if strike:
		# Cocked: the palm in front of the chest, the elbow back and bent.
		var drop := 0.2
		var cocked := shoulder + ahead * sqrt(maxf(Tuning.FEND_COCK_BACK * Tuning.FEND_COCK_BACK - drop * drop, 0.0)) \
			+ Vector3.DOWN * drop
		target_world = cocked.lerp(target_world, ext)
	var pole := (right * side * 0.6 + Vector3.DOWN).normalized()
	ArmIK.solve(skeleton, upper, lower, hand,
		skeleton.global_transform.affine_inverse() * target_world, pole, _fend)
	if flat_palm:
		# Turned onto his chest as the arm drives out (ext), not before: the cocked hand stays as it was.
		var now := skeleton.get_bone_global_pose(hand).basis.get_rotation_quaternion()
		ArmIK.set_global_rotation(skeleton, hand,
			now.slerp(turned.get_rotation_quaternion(), _fend * smoothstep(0.2, 1.0, ext)))


## The man a palm has stopped (PlayerController.receive_fend_hold; Tuning.FEND_HELD_*, models in
## FEND_STRIKE_MODELS). Before this he kept the run's arm swing, so his fists sat in front of his chest
## where the carrier's palm lands and the two pairs of hands overlapped (3:22 of the Day 23 long video),
## and his trunk stayed upright (fend_contact_probe: 2-4 degrees back at most) while he walked off. Now:
##  - the trunk rocks back (FEND_HELD_ROCK_*): a spine turn about his right axis, a quick rise and a slower
##    fall, so it is there whether the trunk is on physics or not (the muscles chase this pose);
##  - the arms swing once (FEND_HELD_ARMS_*): both upper arms turned forward and out on top of the clip, the
##    forward part shrinking as the chests close so they never reach into the carrier;
##  - the legs step in short surges (PlayerController.fend_stumble_speed).
## One swing, no flailing: real ones (docs/REAL_AFL_CONTACT_2026.md) put the arms out once and have their
## balance back in 0.3-0.5 s. Visual only; the partial ragdoll's arm motors follow this pose.
func _apply_fend_held(delta: float) -> void:
	var body := get_parent() as Node3D
	var controller := body as PlayerController
	if not Tuning.FEND_HELD_ARMS or controller == null or _rig == null:
		return
	var age := controller.fend_held_age()
	var want := 0.0
	var carrier := controller.fend_held_by()
	var live := age >= 0.0 and carrier != null and not controller.is_carrying() \
		and Tuning.FEND_STRIKE_MODELS.has(_model_key())
	if live:
		want = smoothstep(0.0, Tuning.FEND_HELD_ARMS_RISE, age) \
			* (1.0 - smoothstep(Tuning.FEND_HELD_ARMS_HOLD, Tuning.FEND_HELD_ARMS_END, age))
	_held_arms = lerpf(_held_arms, want, 1.0 - exp(-(40.0 if want > _held_arms else 9.0) * delta))
	var scale := clampf(controller.fend_held_closing() / Tuning.FEND_HELD_ARMS_FULL_SPEED, 0.35, 1.0)
	# The trunk's rock back: a quick rise and a slower fall, (1 - e^-t/rise) e^-t/fall, normalised to 1 at its peak.
	var rock_want := 0.0
	if live:
		var rise := Tuning.FEND_HELD_ROCK_RISE
		var fall := Tuning.FEND_HELD_ROCK_FALL
		var peak_t := rise * log(1.0 + fall / rise)
		var peak := (1.0 - exp(-peak_t / rise)) * exp(-peak_t / fall)
		rock_want = Tuning.FEND_HELD_ROCK_DEG * scale * (1.0 - exp(-age / rise)) * exp(-age / fall) / peak
	_held_rock = lerpf(_held_rock, rock_want, 1.0 - exp(-30.0 * delta))
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if skeleton == null:
		return
	if _held_rock > 0.05 and _lean_bone >= 0:
		var back_s := (skeleton.global_basis.orthonormalized().inverse() * body.global_basis.x).normalized()
		_turn_bone(skeleton, _lean_bone, Quaternion(back_s, deg_to_rad(_held_rock)))
	if _held_arms < 0.01:
		return
	var ahead := -body.global_basis.z
	ahead.y = 0.0
	ahead = ahead.normalized()
	# How much room there is ahead: the two chests are about 0.65 m apart in a hold, with the carrier's arm
	# between them, so the swing forward shrinks as they close (the swing out to the sides does not).
	var gap := INF
	var carrier_anim := carrier.get_node_or_null(^"PlayerAnimation") as PlayerAnimation if carrier != null else null
	var arm := carrier_anim.fend_arm_points() if carrier_anim != null else PackedVector3Array()
	if arm.size() >= 5:
		gap = (arm[4] - body.global_position).dot(ahead)
	var room := clampf((gap - Tuning.FEND_HELD_ARMS_ROOM_FROM) / Tuning.FEND_HELD_ARMS_ROOM_SPAN, 0.1, 1.0)
	var to_skeleton_basis := skeleton.global_basis.orthonormalized().inverse()
	var right_s := (to_skeleton_basis * body.global_basis.x).normalized()
	var ahead_s := (to_skeleton_basis * ahead).normalized()
	# The upper arms turned on whatever the clip had them doing, so the elbows keep the clip's own bend: up
	# and forward about the body's right axis, out to the side about its forward axis (a positive turn
	# about the forward axis takes a hanging arm to the body's left: the right arm takes the minus).
	for side: float in [-1.0, 1.0]:
		var upper := skeleton.find_bone(StringName(("Left" if side < 0.0 else "Right") + "UpperArm"))
		if upper < 0:
			return
		# The forward part goes first (by FEND_HELD_ARMS_HOLD + 0.15 s), the sideways part stays to END: a hand
		# coming back across his body would cross the carrier, who is straight ahead.
		var flex_k := (1.0 - smoothstep(Tuning.FEND_HELD_ARMS_HOLD - 0.1, Tuning.FEND_HELD_ARMS_HOLD + 0.1, age)) if age >= 0.0 else 0.0
		var flex := deg_to_rad(Tuning.FEND_HELD_ARMS_FLEX_DEG * room * scale * _held_arms * flex_k)
		var abduct := deg_to_rad(Tuning.FEND_HELD_ARMS_ABDUCT_DEG * scale * _held_arms)
		_turn_bone(skeleton, upper, Quaternion(ahead_s, -side * abduct) * Quaternion(right_s, flex))


## The two ruckmen have met in the air (PlayerController._ruck_air_knock; Tuning.RUCK_MEET_*, models in
## FEND_STRIKE_MODELS): the trunk tips `tilt_deg` away from `rival` (`away` is the flat world line off him)
## and the free hand goes flat onto his chest for RUCK_MEET_PALM_HOLD s. In the footage (docs/
## REAL_AFL_CONTACT_2026.md 2.1) the trunk goes 10-15 degrees back about 0.1 s after the contact and is
## upright again by the landing, and one or two palms are on the other man's chest; the physics trunk
## alone gave 0-5 degrees (the legs hold the hips) and no hand went near him.
func start_ruck_contact(rival: Node3D, away: Vector3, tilt_deg: float) -> void:
	if ragdoll_active or not Tuning.FEND_STRIKE_MODELS.has(_model_key()):
		return
	away.y = 0.0
	if away.length_squared() < 0.0001:
		return
	_ruck_age = 0.0
	_ruck_away = away.normalized()
	_ruck_tilt_deg = tilt_deg
	_ruck_rival = rival
	_ruck_palm_hold = Tuning.RUCK_MEET_PALM_HOLD if Tuning.RUCK_MEET_PALM else 0.0


## The meeting's trunk tilt (a quick rise and a slower fall, (1 - e^-t/rise) e^-t/fall normalised to 1
## at its peak) and the free palm on his chest. The tapping (right) arm is never touched.
func _apply_ruck_contact(delta: float) -> void:
	if _ruck_age < 0.0 and _ruck_tilt < 0.05 and _ruck_palm < 0.01:
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D if _rig != null else null
	var body := get_parent() as Node3D
	if skeleton == null or body == null:
		return
	var tilt_want := 0.0
	if _ruck_age >= 0.0:
		_ruck_age += delta
		var rise := Tuning.RUCK_MEET_TILT_RISE
		var fall := Tuning.RUCK_MEET_TILT_FALL
		var peak_t := rise * log(1.0 + fall / rise)
		var peak := (1.0 - exp(-peak_t / rise)) * exp(-peak_t / fall)
		tilt_want = _ruck_tilt_deg * (1.0 - exp(-_ruck_age / rise)) * exp(-_ruck_age / fall) / peak
		_ruck_palm_hold = maxf(_ruck_palm_hold - delta, 0.0)
		if _ruck_age > 1.0:
			_ruck_age = -1.0
			_ruck_rival = null
	_ruck_tilt = lerpf(_ruck_tilt, tilt_want, 1.0 - exp(-30.0 * delta))
	var rate := CONTACT_HANDS_RISE if _ruck_palm_hold > 0.0 else CONTACT_HANDS_FALL
	_ruck_palm = lerpf(_ruck_palm, 1.0 if _ruck_palm_hold > 0.0 else 0.0, 1.0 - exp(-rate * delta))
	var to_skeleton := skeleton.global_basis.orthonormalized().inverse()
	if _ruck_tilt > 0.05 and _lean_bone >= 0:
		# About up x away: a positive turn tips the top of the trunk toward `away`.
		var axis := (to_skeleton * Vector3.UP.cross(_ruck_away)).normalized()
		_turn_bone(skeleton, _lean_bone, Quaternion(axis, deg_to_rad(_ruck_tilt)))
	if _ruck_palm > 0.01 and _ruck_rival != null and is_instance_valid(_ruck_rival):
		_ruck_free_palm(skeleton, body)


## The left hand flat on the other ruckman, on the front of the shoulder nearer to it and down that flank
## ("hands to chest/shoulder" in the footage, docs/REAL_AFL_CONTACT_2026.md 2.1): the wrist put where the
## turned hand has its palm Tuning.RUCK_MEET_PALM_AIR off his shirt (the same flat-palm geometry as the
## fend, _fend_arm). Not his chest line: bodies at the capsules' limit (0.70 m) with both trunks tipped back
## are 0.7-0.9 m chest to chest, which a 0.6 m arm does not span (ruck_contact_probe: the palm was 0.4-0.9 m
## off him), and the two are often at different heights in the air (up to 0.4 m), so the palm goes to the
## point of that flank nearest this shoulder, and only where the arm reaches (the weight fades out from the
## arm's length plus a hand to a third longer), so it never stretches at empty air.
func _ruck_free_palm(skeleton: Skeleton3D, body: Node3D) -> void:
	var rival_rig := _ruck_rival.get_node_or_null(^"Rig/Skeleton3D") as Skeleton3D
	var chest_bone := rival_rig.find_bone(&"Chest") if rival_rig != null else -1
	var hips_bone := rival_rig.find_bone(&"Hips") if rival_rig != null else -1
	var their_left := rival_rig.find_bone(&"LeftUpperArm") if rival_rig != null else -1
	var their_right := rival_rig.find_bone(&"RightUpperArm") if rival_rig != null else -1
	var upper := skeleton.find_bone(&"LeftUpperArm")
	var lower := skeleton.find_bone(&"LeftLowerArm")
	var hand := skeleton.find_bone(&"LeftHand")
	if chest_bone < 0 or hips_bone < 0 or their_left < 0 or their_right < 0 or upper < 0 or lower < 0 or hand < 0 \
			or not _grip.has(&"LeftHand"):
		return
	var toward := body.global_position - _ruck_rival.global_position
	toward.y = 0.0
	if toward.length_squared() < 0.0001 or toward.length() > CONTACT_HANDS_RANGE:
		return
	toward = toward.normalized()
	var chest := rival_rig.global_transform * rival_rig.get_bone_global_pose(chest_bone).origin
	var hips := rival_rig.global_transform * rival_rig.get_bone_global_pose(hips_bone).origin
	var shoulder_w := skeleton.global_transform * skeleton.get_bone_global_pose(upper).origin
	# His shoulder nearer to my left one (facing each other, his right), and the flank below it.
	var near := rival_rig.global_transform * rival_rig.get_bone_global_pose(their_right).origin
	var other_side := rival_rig.global_transform * rival_rig.get_bone_global_pose(their_left).origin
	if other_side.distance_to(shoulder_w) < near.distance_to(shoulder_w):
		near = other_side
	var lateral := near - chest
	lateral.y = 0.0
	var on_flank := Geometry3D.get_closest_point_to_segment(shoulder_w, near, hips + lateral)
	var surface := on_flank + toward * (Tuning.RUCK_MEET_PALM_DEPTH + Tuning.RUCK_MEET_PALM_AIR)
	var to_skeleton_basis := skeleton.global_basis.orthonormalized().inverse()
	var centre: Vector3 = (_grip[&"LeftHand"] as Dictionary).centre
	var turned := CatchReach.palm_basis(centre, to_skeleton_basis * -toward, to_skeleton_basis * Vector3.UP)
	var palm_local := Vector3(0.0, CatchReach.PALM_REACH, 0.0) \
		+ CatchReach.palm_normal_local(centre) * Tuning.FEND_PALM_THICK
	var wrist_s := skeleton.global_transform.affine_inverse() * surface - turned * palm_local
	var upper_s := skeleton.get_bone_global_pose(upper).origin
	var arm_length := (skeleton.get_bone_global_pose(lower).origin - upper_s).length() \
		+ (skeleton.get_bone_global_pose(hand).origin - skeleton.get_bone_global_pose(lower).origin).length()
	var weight := _ruck_palm * (1.0 - smoothstep(arm_length + 0.05, arm_length * 1.33, (wrist_s - upper_s).length()))
	if weight < 0.01:
		return
	# The elbow out to its own side and down, as the brace holds it.
	var pole := (-body.global_basis.x * 0.6 + Vector3.DOWN).normalized()
	ArmIK.solve(skeleton, upper, lower, hand, wrist_s, pole, weight)
	var now := skeleton.get_bone_global_pose(hand).basis.get_rotation_quaternion()
	ArmIK.set_global_rotation(skeleton, hand, now.slerp(turned.get_rotation_quaternion(), weight))


## Aims the next brace's palms at `other`'s chest (Phase 2 step 4) rather
## than just swinging the arms forward. Null goes back to the swing.
func set_hands_target(other: Node3D) -> void:
	_hands_target = other


## Two-bone IK (ArmIK) of both arms onto the other body's chest, the hands
## CONTACT_HANDS_SPREAD either side of it on this player's side, blended in
## by the brace. Only within CONTACT_HANDS_RANGE; false when it didn't run
## (no target, out of reach), so the plain swing does.
func _hands_on_other(skeleton: Skeleton3D, body: Node3D, right: Vector3, _forward: Vector3) -> bool:
	if _hands_target == null or not is_instance_valid(_hands_target):
		return false
	var other_rig := _hands_target.get_node_or_null(^"Rig/Skeleton3D") as Skeleton3D
	if other_rig == null:
		return false
	var chest_bone := other_rig.find_bone(&"Chest")
	if chest_bone < 0:
		return false
	var chest := other_rig.global_transform * other_rig.get_bone_global_pose(chest_bone).origin
	var to_me := body.global_position - _hands_target.global_position
	to_me.y = 0.0
	if to_me.length() > CONTACT_HANDS_RANGE or to_me.length_squared() < 1e-4:
		return false
	to_me = to_me.normalized()
	var world_right := body.global_basis.x.normalized()
	var to_skeleton := skeleton.global_transform.affine_inverse()
	for side in [[&"Left", -1.0], [&"Right", 1.0]]:
		var upper := skeleton.find_bone(StringName(String(side[0]) + "UpperArm"))
		var lower := skeleton.find_bone(StringName(String(side[0]) + "LowerArm"))
		var hand := skeleton.find_bone(StringName(String(side[0]) + "Hand"))
		if upper < 0 or lower < 0 or hand < 0:
			return false
		var target_world: Vector3 = chest + to_me * CONTACT_HANDS_SURFACE 			+ world_right * CONTACT_HANDS_SPREAD * float(side[1])
		# The elbow down and out to its own side, as a brace holds it.
		var pole := (right * float(side[1]) * 0.6 + Vector3.DOWN).normalized()
		ArmIK.solve(skeleton, upper, lower, hand, to_skeleton * target_world, pole, _brace)
	return true


## The body's change of velocity in its own frame (x right, y forward), for
## the jelly spring. On the physics frame, where the velocity changes.
func _update_jelly_accel(delta: float) -> void:
	var body := get_parent() as CharacterBody3D
	if body == null or delta <= 0.0:
		_jelly_accel = Vector2.ZERO
		return
	var velocity := Vector3(body.velocity.x, 0.0, body.velocity.z)
	var accel := (velocity - _jelly_last_velocity) / delta
	_jelly_last_velocity = velocity
	if accel.length() > JELLY_ACCEL_CAP:
		accel = Vector3.ZERO
	_jelly_accel = Vector2(accel.dot(body.global_basis.x.normalized()), accel.dot(-body.global_basis.z.normalized()))


## See "Idle life".
func _apply_idle_life(delta: float) -> void:
	if _rig == null or delta <= 0.0:
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	var body := get_parent() as Node3D
	if skeleton == null or body == null:
		return
	if _life_bones.is_empty():
		for bone_name: StringName in [&"Spine", &"Chest", &"Neck", &"Head", &"LeftUpperArm", &"RightUpperArm"]:
			# Only bones the tree rewrites every frame, or the turns would stack.
			_life_bones[bone_name] = _find_animated_bone(bone_name)
			if _life_bones[bone_name] < 0:
				# 6thbuild spells it "head" (and has no neck).
				_life_bones[bone_name] = _find_animated_bone(StringName(String(bone_name).to_lower()))
		var rng := RandomNumberGenerator.new()
		rng.seed = get_instance_id()
		_life_phase = Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)
		_life_clock = rng.randf() * 10.0
	var controller := body as PlayerController
	if controller != null:
		# Every frame: at sprint pace two players close 3 m in about 0.15 s.
		_opponent_near = SpatialQuery.nearest_opponent_distance(controller) < IDLE_LIFE_CLEAR
	var live := idle_life_enabled and not ragdoll_active and current_state() == LOCOMOTION_STATE and not _opponent_near
	if not live:
		# Off at once: an action clip or a ragdoll starts from the plain pose.
		_life_weight = 0.0
		_look = Vector2.ZERO
		_jelly = Vector2.ZERO
		_jelly_rate = Vector2.ZERO
		return
	_life_clock += delta
	var speed := 0.0
	if body is CharacterBody3D:
		var v := (body as CharacterBody3D).velocity
		speed = Vector2(v.x, v.z).length()
	var standing := 1.0 - smoothstep(IDLE_LIFE_SPEED * 0.3, IDLE_LIFE_SPEED, speed)
	_life_weight = lerpf(_life_weight, standing, 1.0 - exp(-IDLE_LIFE_FADE * delta))

	# Jelly: semi-implicit spring, driven against the acceleration (inertia).
	var omega := TAU * JELLY_HZ
	_jelly_rate += (-_jelly * omega * omega - _jelly_rate * 2.0 * JELLY_DAMPING * omega
		- _jelly_accel * JELLY_PER_ACCEL) * delta
	_jelly += _jelly_rate * delta
	if _jelly.length() > JELLY_MAX_DEG:
		_jelly = _jelly.normalized() * JELLY_MAX_DEG

	var to_skeleton := skeleton.global_basis.orthonormalized().inverse()
	var right := (to_skeleton * body.global_basis.x).normalized()
	var forward := (to_skeleton * -body.global_basis.z).normalized()
	var up := (to_skeleton * body.global_basis.y).normalized()
	var w := _life_weight
	var breath := sin(TAU * IDLE_BREATH_HZ * _life_clock + _life_phase.x)
	var shift := sin(TAU * IDLE_SHIFT_HZ * _life_clock + _life_phase.y) \
		+ 0.35 * sin(TAU * IDLE_SHIFT_HZ * 2.3 * _life_clock + _life_phase.z)
	var roll := shift * IDLE_SHIFT_DEG * w

	# Trunk: weight shift on the spine, breath and jelly on the chest. A
	# negative turn about `right` tips forward (as _apply_lean), a positive
	# one about `forward` rolls to the right.
	var spine: int = _life_bones[&"Spine"]
	var chest: int = _life_bones[&"Chest"]
	if spine >= 0 and absf(roll) > 0.01:
		_turn_bone(skeleton, spine, Quaternion(forward, deg_to_rad(roll)))
	if chest >= 0:
		var pitch := -breath * IDLE_BREATH_DEG * w + _jelly.y * JELLY_CHEST_SHARE
		_turn_bone(skeleton, chest, Quaternion(right, -deg_to_rad(pitch))
			* Quaternion(forward, deg_to_rad(_jelly.x * JELLY_CHEST_SHARE)))

	# Head: level against the roll, then toward the ball.
	var carrying := controller != null and controller.is_carrying()
	var look_target := Vector2.ZERO
	if not carrying:
		if _ball_node == null or not is_instance_valid(_ball_node):
			_ball_node = get_tree().get_first_node_in_group(&"ball") as Node3D
		if _ball_node != null:
			var to_ball := _ball_node.global_position - body.global_position
			var flat := Vector3(to_ball.x, 0.0, to_ball.z)
			if flat.length() > 0.5:
				var body_fwd := -body.global_basis.z
				var yaw := rad_to_deg(atan2(-flat.dot(body.global_basis.x.normalized()), flat.dot(body_fwd.normalized())))
				var pitch_up := rad_to_deg(atan2(to_ball.y - 1.7, flat.length()))
				var share := lerpf(IDLE_LOOK_MOVING, 1.0, w)
				if absf(yaw) > IDLE_LOOK_MAX_DEG + 30.0:
					# Behind him: face front again rather than whip from one
					# shoulder to the other as it crosses.
					yaw = 0.0
				look_target = Vector2(clampf(yaw, -IDLE_LOOK_MAX_DEG, IDLE_LOOK_MAX_DEG),
					clampf(pitch_up, -IDLE_LOOK_PITCH_DEG * 0.5, IDLE_LOOK_PITCH_DEG)) * share
	_look = _look.lerp(look_target, 1.0 - exp(-IDLE_LOOK_RATE * delta))
	var neck: int = _life_bones[&"Neck"]
	var head: int = _life_bones[&"Head"]
	var level := Quaternion(forward, deg_to_rad(-roll * 0.7))
	var head_share := 0.6 if neck >= 0 else 1.0
	if neck >= 0:
		_turn_bone(skeleton, neck, level * Quaternion(up, deg_to_rad(_look.x * 0.4)))
	if head >= 0:
		_turn_bone(skeleton, head, (level if neck < 0 else Quaternion.IDENTITY)
			* Quaternion(up, deg_to_rad(_look.x * head_share)) * Quaternion(right, deg_to_rad(_look.y)))

	# Arms: drift against the roll, breathe, and swing on the jelly. A
	# positive turn about `right` swings a hanging arm forward (as the brace).
	if carrying or _brace > 0.01 or _fend > 0.01 or _shepherd > 0.01 or _intercept > 0.01:
		return
	var arm_side := -roll * IDLE_ARM_DRIFT + _jelly.x
	var arm_fwd := breath * IDLE_ARM_BREATH_DEG * w + _jelly.y
	for bone_name: StringName in [&"LeftUpperArm", &"RightUpperArm"]:
		var bone: int = _life_bones[bone_name]
		if bone >= 0:
			_turn_bone(skeleton, bone, Quaternion(right, deg_to_rad(arm_fwd)) * Quaternion(forward, deg_to_rad(arm_side)))


## The lower of the two feet along `up` (skeleton space).
func _lowest_foot(skeleton: Skeleton3D, up: Vector3) -> float:
	var low := INF
	for side: String in ["Left", "Right"]:
		var bone := int(_stance_bones[StringName(side + "Foot")])
		if bone >= 0:
			low = minf(low, skeleton.get_bone_global_pose(bone).origin.dot(up))
	return low


func set_shepherd(on: bool) -> void:
	_shepherd_on = on


## Holds the marking jostle's pose against `other` for a moment (set each tick).
func set_jostle(spot: Jostle.Spot, other: Node3D) -> void:
	_jostle_spot = spot
	_jostle_other = other
	_jostle_time = Tuning.JOSTLE_HOLD


## The marking jostle's body (Jostle, LT; playtest 2027-01-02), post-mix on top
## of the run: hips low, then the arms by where this body is on him. BEHIND, both
## palms into the top of his back; FRONT (backed into him), arms out low and back
## to feel where he is; SIDE, the near arm across his chest and the far one out
## for balance. The trunk's lean into him is set_press, from the controller.
func _apply_jostle_pose(delta: float) -> void:
	var live := not ragdoll_active and current_state() == LOCOMOTION_STATE
	_jostle_time = maxf(0.0, _jostle_time - delta)
	var on := _jostle_time > 0.0 and is_instance_valid(_jostle_other)
	_jostle = lerpf(_jostle, 1.0 if on else 0.0, 1.0 - exp(-Tuning.JOSTLE_BLEND_RATE * delta)) if live else 0.0
	if _jostle < 0.01 or _rig == null or not is_instance_valid(_jostle_other):
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	var body := get_parent() as Node3D
	var other_rig := _jostle_other.get_node_or_null(^"Rig/Skeleton3D") as Skeleton3D
	if skeleton == null or body == null or other_rig == null:
		return
	_fill_stance_bones()
	var to_skeleton := skeleton.global_basis.orthonormalized().inverse()
	var right := (to_skeleton * body.global_basis.x).normalized()
	var forward := (to_skeleton * -body.global_basis.z).normalized()
	var up := (to_skeleton * body.global_basis.y).normalized()
	_sink_hips(skeleton, up, right, Tuning.JOSTLE_CROUCH_DEG * _jostle * (1.0 - _side_weight()))

	var chest_bone := other_rig.find_bone(&"Chest")
	if chest_bone < 0:
		return
	var chest := other_rig.global_transform * other_rig.get_bone_global_pose(chest_bone).origin
	var toward := _jostle_other.global_position - body.global_position
	toward.y = 0.0
	if toward.length_squared() < 1e-4:
		return
	toward = toward.normalized()
	var body_right := body.global_basis.x.normalized()
	var body_forward := -body.global_basis.z.normalized()
	match _jostle_spot:
		Jostle.Spot.BEHIND:
			for side: Array in [["Left", -1.0], ["Right", 1.0]]:
				var at := chest - toward * CONTACT_HANDS_SURFACE + body_right * CONTACT_HANDS_SPREAD * float(side[1]) \
					+ Vector3.UP * 0.08
				_palm_on(skeleton, body, side[0], at, toward, _jostle)
		Jostle.Spot.FRONT:
			for side: Array in [["Left", -1.0], ["Right", 1.0]]:
				var out := right * float(side[1])
				_aim_arm(skeleton, side[0], (out * 0.65 - up * 0.65 - forward * 0.4).normalized(),
					(out * 0.75 - up * 0.45 - forward * 0.1).normalized(), _jostle)
		Jostle.Spot.SIDE:
			var near := "Right" if toward.dot(body_right) > 0.0 else "Left"
			var far := "Left" if near == "Right" else "Right"
			var at := chest + body_forward * CONTACT_HANDS_SURFACE - toward * 0.05
			_palm_on(skeleton, body, near, at, -body_forward, _jostle)
			var away := right * (1.0 if far == "Right" else -1.0)
			_aim_arm(skeleton, far, (away * 0.75 - up * 0.66).normalized(),
				(away * 0.6 - up * 0.4 + forward * 0.5).normalized(), _jostle)


## Bends the knees `bend_deg` and brings the hips down by what that lifts the
## lower foot, as the shepherd stance does.
func _sink_hips(skeleton: Skeleton3D, up: Vector3, right: Vector3, bend_deg: float) -> void:
	if bend_deg < 0.1:
		return
	for bone_name: StringName in [&"LeftUpperLeg", &"LeftLowerLeg", &"LeftFoot", &"RightUpperLeg",
			&"RightLowerLeg", &"RightFoot", &"Hips"]:
		if int(_stance_bones[bone_name]) < 0:
			return
	var before := _lowest_foot(skeleton, up)
	for side: String in ["Left", "Right"]:
		_turn_bone(skeleton, int(_stance_bones[StringName(side + "UpperLeg")]), Quaternion(right, deg_to_rad(bend_deg)))
		_turn_bone(skeleton, int(_stance_bones[StringName(side + "LowerLeg")]), Quaternion(right, deg_to_rad(-2.0 * bend_deg)))
		_turn_bone(skeleton, int(_stance_bones[StringName(side + "Foot")]), Quaternion(right, deg_to_rad(bend_deg)))
	if _hips_position_animated < 0:
		_hips_position_animated = 1 if _position_animated(&"Hips") else 0
	if _hips_position_animated == 1:
		var drop := _lowest_foot(skeleton, up) - before
		if drop > 0.0:
			var hips := int(_stance_bones[&"Hips"])
			skeleton.set_bone_pose_position(hips, skeleton.get_bone_pose_position(hips) - up * drop)


## Turns one arm so the upper arm lies along `upper_aim` and the forearm along
## `lower_aim` (skeleton space), blended in by `weight`.
func _aim_arm(skeleton: Skeleton3D, side: String, upper_aim: Vector3, lower_aim: Vector3, weight: float) -> void:
	var chain: Array[int] = [int(_stance_bones[StringName(side + "UpperArm")]),
		int(_stance_bones[StringName(side + "LowerArm")]), int(_stance_bones[StringName(side + "Hand")])]
	if chain.has(-1):
		return
	var aims: Array[Vector3] = [upper_aim, lower_aim]
	for link in 2:
		var now := skeleton.get_bone_global_pose(chain[link + 1]).origin \
			- skeleton.get_bone_global_pose(chain[link]).origin
		if now.length_squared() < 1e-8:
			continue
		_turn_bone(skeleton, chain[link], Quaternion.IDENTITY.slerp(Quaternion(now.normalized(), aims[link]), weight))


## ── The tackle contest's pose (Tuning's "The tackle contest") ─────────
## While PlayerController has this body in a contest (or reaching into one on a
## Lunge's dash): the tackler's knees bent and trunk into the carrier, both
## arms round them at the height of the grip, or laid out and dragged by a grip
## at the thighs; the carrier's catch steps. The trunk leans of both are
## set_press, from the controller. Post-mix, off in a ragdoll or an action clip,
## and only on bones every locomotion clip writes (no stacking).
var _wrap := 0.0
var _wrap_time := 0.0
var _wrap_other: Node3D = null
var _wrap_grip := &""
var _wrap_drag := 0.0
var _wrap_drag_on := false
var _wrap_side := 0.0
## Physics takes the body in a tick or two: the arms come inside its limits.
var _wrap_to_physics := false
var _catch_step := {}


## Call every physics tick while the arms should be going round `other`; it
## lapses on its own. `grip` is TackleContest's (&"high", &"waist", &"low"),
## `drag` lays this body out behind them, `side` (-1, 0, 1) tips the head away.
func set_wrap(other: Node3D, grip: StringName, drag := false, side := 0.0,
		to_physics := false) -> void:
	_wrap_side = side
	_wrap_to_physics = to_physics
	_wrap_other = other
	_wrap_grip = grip
	_wrap_drag_on = drag
	_wrap_time = 0.1


func clear_wrap() -> void:
	_wrap_time = 0.0
	_catch_step = {}


## The wrap's weight and the drag's, 0-1 (for checks).
func wrap_amount() -> float:
	return _wrap


func drag_amount() -> float:
	return _wrap_drag


## A carrier's catch step, as TackleContest takes it: `direction` (world) and
## `length` (m) from where the foot is, over `duration` seconds.
func catch_step(direction: Vector3, length: float, duration: float) -> void:
	_catch_step = {"direction": direction, "length": length, "duration": maxf(duration, 0.05), "t": 0.0}


func _apply_wrap_body(delta: float) -> void:
	var live := not ragdoll_active and current_state() == LOCOMOTION_STATE
	_wrap_time = maxf(0.0, _wrap_time - delta)
	var on := _wrap_time > 0.0 and is_instance_valid(_wrap_other)
	var ease := 1.0 - exp(-Tuning.TACKLE_CONTEST_WRAP_RATE * delta)
	_wrap = lerpf(_wrap, 1.0 if on else 0.0, ease) if live else 0.0
	_wrap_drag = lerpf(_wrap_drag, 1.0 if on and _wrap_drag_on else 0.0, ease) if live else 0.0
	if _wrap < 0.01 or _rig == null:
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	var body := get_parent() as Node3D
	if skeleton == null or body == null:
		return
	_fill_stance_bones()
	var to_skeleton := skeleton.global_basis.orthonormalized().inverse()
	var right := (to_skeleton * body.global_basis.x).normalized()
	var up := (to_skeleton * body.global_basis.y).normalized()
	var crouch := float(Tuning.TACKLE_CONTEST_CROUCH_DEG.get(_wrap_grip, 0.0))
	_sink_hips(skeleton, up, right, crouch * _wrap * (1.0 - _wrap_drag))
	var head := skeleton.find_bone(&"head")
	if head < 0:
		head = skeleton.find_bone(&"Head")
	if head >= 0 and _wrap_side != 0.0:
		var forward := (to_skeleton * -body.global_basis.z).normalized()
		_turn_bone(skeleton, head,
			Quaternion(forward, deg_to_rad(Tuning.TACKLE_CONTEST_HEAD_TILT_DEG * _wrap_side * _wrap)))
	var hips := int(_stance_bones[&"Hips"])
	if _wrap_drag < 0.01 or hips < 0:
		return
	if _hips_position_animated < 0:
		_hips_position_animated = 1 if _position_animated(&"Hips") else 0
	if _hips_position_animated != 1:
		return
	# Laid out: the whole body tips forward at the hips, which come down, so
	# the legs trail behind it; the head is lifted back to look.
	var pitch := deg_to_rad(Tuning.TACKLE_CONTEST_DRAG_PITCH_DEG * _wrap_drag)
	_turn_bone(skeleton, hips, Quaternion(right, -pitch))
	var scale := maxf(skeleton.global_basis.get_scale().y, 0.001)
	skeleton.set_bone_pose_position(hips, skeleton.get_bone_pose_position(hips)
		- up * Tuning.TACKLE_CONTEST_DRAG_HIPS_DROP * _wrap_drag / scale)
	if head >= 0:
		_turn_bone(skeleton, head, Quaternion(right, pitch * 0.55))


## Both wrists round the far side of the carrier, at the chest, the waist or
## the thighs, read off their bones.
func _apply_wrap_arms() -> void:
	if _wrap < 0.01 or _rig == null or ragdoll_active or not is_instance_valid(_wrap_other):
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	var other_rig := _wrap_other.get_node_or_null(^"Rig/Skeleton3D") as Skeleton3D
	var body := get_parent() as Node3D
	if skeleton == null or other_rig == null or body == null:
		return
	var bones: Array[StringName] = [&"Chest"]
	if _wrap_grip == &"waist":
		bones = [&"Spine"]
	elif _wrap_grip == &"low":
		bones = [&"LeftUpperLeg", &"LeftLowerLeg", &"RightUpperLeg", &"RightLowerLeg"]
	var centre := Vector3.ZERO
	for bone_name: StringName in bones:
		var idx := other_rig.find_bone(bone_name)
		if idx < 0:
			return
		centre += other_rig.global_transform * other_rig.get_bone_global_pose(idx).origin
	centre /= float(bones.size())
	var toward := centre - body.global_position
	toward.y = 0.0
	if toward.length_squared() < 1e-4:
		return
	toward = toward.normalized()
	var across := toward.cross(Vector3.UP).normalized()
	var to_skeleton := skeleton.global_transform.affine_inverse()
	var to_basis := skeleton.global_basis.orthonormalized().inverse()
	_fill_stance_bones()
	for side: Array in [["Left", -1.0], ["Right", 1.0]]:
		var upper := int(_stance_bones[StringName(String(side[0]) + "UpperArm")])
		var lower := int(_stance_bones[StringName(String(side[0]) + "LowerArm")])
		var hand := int(_stance_bones[StringName(String(side[0]) + "Hand")])
		if upper < 0 or lower < 0 or hand < 0:
			continue
		var s := float(side[1])
		var at := centre + toward * Tuning.TACKLE_CONTEST_WRAP_BEHIND \
			+ across * s * Tuning.TACKLE_CONTEST_WRAP_HAND_SPREAD
		var pole := to_basis * (across * s * 0.4 + Vector3.DOWN)
		ArmIK.solve(skeleton, upper, lower, hand, to_skeleton * at, pole.normalized(), _wrap)
		# Dragged, the arms reach past the head for the thighs, beyond the
		# ragdoll's shoulder; that is only brought in as physics takes them.
		if _wrap_drag < 0.5 or _wrap_to_physics:
			_keep_arm_in_limit(skeleton, upper, lower)


## Swings an upper arm back to inside the ragdoll's shoulder limit (against
## the chest). An arm posed past it is flung out sideways on the tick physics
## takes the body, which is what a hug going to ground did.
func _keep_arm_in_limit(skeleton: Skeleton3D, upper: int, lower: int) -> void:
	var chest := skeleton.find_bone(&"Chest")
	if chest < 0:
		return
	var turned := skeleton.get_bone_global_pose(chest).basis.get_rotation_quaternion() \
		* skeleton.get_bone_global_rest(chest).basis.get_rotation_quaternion().inverse()
	var rest := (turned * (skeleton.get_bone_global_rest(lower).origin
		- skeleton.get_bone_global_rest(upper).origin)).normalized()
	var now := (skeleton.get_bone_global_pose(lower).origin
		- skeleton.get_bone_global_pose(upper).origin).normalized()
	var excess := now.angle_to(rest) - deg_to_rad(Tuning.TACKLE_CONTEST_ARM_MAX_DEG)
	var axis := now.cross(rest)
	if excess <= 0.0 or axis.length_squared() < 1e-6:
		return
	ArmIK.set_global_rotation(skeleton, upper, Quaternion(axis.normalized(), excess)
		* skeleton.get_bone_global_pose(upper).basis.get_rotation_quaternion())


## The catch step's foot: from where it was, `length` along `direction`, up and
## down, then handed back to the gait.
func _apply_catch_step(delta: float) -> void:
	if _catch_step.is_empty():
		return
	if ragdoll_active or _rig == null or current_state() != LOCOMOTION_STATE:
		_catch_step = {}
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	var body := get_parent() as Node3D
	if skeleton == null or body == null:
		return
	_catch_step.t = float(_catch_step.t) + delta
	var k := float(_catch_step.t) / float(_catch_step.duration)
	if k > 1.6:
		_catch_step = {}
		return
	var direction: Vector3 = _catch_step.direction
	var ankles: Array[Vector3] = []
	for foot: StringName in [&"LeftFoot", &"RightFoot"]:
		var idx := skeleton.find_bone(foot)
		if idx < 0:
			_catch_step = {}
			return
		ankles.append(skeleton.global_transform * skeleton.get_bone_global_pose(idx).origin)
	if not _catch_step.has("leg"):
		# The foot left behind is the one that comes through.
		var leg := 0 if ankles[0].dot(direction) <= ankles[1].dot(direction) else 1
		_catch_step.leg = leg
		_catch_step.from = ankles[leg] - body.global_position
	var leg_index: int = _catch_step.leg
	var s := smoothstep(0.0, 1.0, clampf(k, 0.0, 1.0))
	var at: Vector3 = body.global_position + (_catch_step.from as Vector3) \
		+ direction * float(_catch_step.length) * s \
		+ Vector3.UP * sin(PI * clampf(k, 0.0, 1.0)) * Tuning.TACKLE_CONTEST_STEP_LIFT
	var weight := 1.0 if k <= 1.0 else 1.0 - (k - 1.0) / 0.6
	if _planter == null:
		_planter = FootPlanter.new()
	_planter.place_ankle(skeleton, leg_index, ankles[leg_index].lerp(at, weight))


## A palm laid on `at` (world) facing `into` (world), fingers up, the arm solved
## to it (ArmIK) and blended in by `weight`.
func _palm_on(skeleton: Skeleton3D, body: Node3D, side: String, at: Vector3, into: Vector3, weight: float) -> void:
	var upper := int(_stance_bones[StringName(side + "UpperArm")])
	var lower := int(_stance_bones[StringName(side + "LowerArm")])
	var hand_name := StringName(side + "Hand")
	var hand := int(_stance_bones[hand_name])
	if upper < 0 or lower < 0 or hand < 0:
		return
	var to_skeleton := skeleton.global_transform.affine_inverse()
	var to_basis := skeleton.global_basis.orthonormalized().inverse()
	var wrist := to_skeleton * (at - into * 0.08)
	var turned := Basis.IDENTITY
	var flat_palm := _grip.has(hand_name)
	if flat_palm:
		var centre: Vector3 = (_grip[hand_name] as Dictionary).centre
		turned = CatchReach.palm_basis(centre, to_basis * into, to_basis * Vector3.UP)
		wrist = to_skeleton * at - turned * (Vector3(0.0, CatchReach.PALM_REACH, 0.0)
			+ CatchReach.palm_normal_local(centre) * Tuning.FEND_PALM_THICK)
	var outward := body.global_basis.x.normalized() * (-1.0 if side == "Left" else 1.0)
	ArmIK.solve(skeleton, upper, lower, hand, wrist, (to_basis * (outward * 0.6 + Vector3.DOWN)).normalized(), weight)
	if flat_palm:
		var now := skeleton.get_bone_global_pose(hand).basis.get_rotation_quaternion()
		ArmIK.set_global_rotation(skeleton, hand, now.slerp(turned.get_rotation_quaternion(), weight))


## The bones the stance, and the jostle after it, turn.
func _fill_stance_bones() -> void:
	if not _stance_bones.is_empty():
		return
	for bone_name: StringName in [&"Hips", &"Spine", &"LeftUpperLeg", &"LeftLowerLeg", &"LeftFoot",
			&"RightUpperLeg", &"RightLowerLeg", &"RightFoot", &"LeftUpperArm", &"RightUpperArm",
			&"LeftLowerArm", &"RightLowerArm", &"LeftHand", &"RightHand"]:
		_stance_bones[bone_name] = _find_animated_bone(bone_name)


func set_intercept(on: bool) -> void:
	_intercept_on = on


## The shepherd stance (LT) and the RB intercept, post-mix (playtest
## 2026-11-18). Shepherd: hips and knees bent SHEPHERD_CROUCH_DEG with the
## hips lowered to match (so the feet stay on the turf), trunk forward
## SHEPHERD_LEAN_DEG, arms straight out (SHEPHERD_ARMS_DROP_DEG,
## SHEPHERD_ARMS_AHEAD_DEG). Intercept: the arms out and forward, no crouch. Off in a ragdoll or an action clip, like the
## other layers. Only bones every locomotion clip writes (no stacking).
func _apply_stance_pose(delta: float) -> void:
	var live := not ragdoll_active and current_state() == LOCOMOTION_STATE
	var k := 1.0 - exp(-Tuning.SHEPHERD_BLEND_RATE * delta)
	_shepherd = lerpf(_shepherd, 1.0 if _shepherd_on and live else 0.0, k)
	_intercept = lerpf(_intercept, 1.0 if _intercept_on and live else 0.0, k)
	if not live:
		_shepherd = 0.0
		_intercept = 0.0
	if (_shepherd < 0.01 and _intercept < 0.01) or _rig == null:
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	var body := get_parent() as Node3D
	if skeleton == null or body == null:
		return
	_fill_stance_bones()
	var to_skeleton := skeleton.global_basis.orthonormalized().inverse()
	var right := (to_skeleton * body.global_basis.x).normalized()
	var forward := (to_skeleton * -body.global_basis.z).normalized()

	if _shepherd > 0.01:
		var on_side_gait := _side_weight()
		var bend := Tuning.SHEPHERD_CROUCH_DEG * _shepherd * (1.0 - on_side_gait)
		var legs_ok := true
		for bone_name: StringName in [&"LeftUpperLeg", &"LeftLowerLeg", &"LeftFoot", &"RightUpperLeg",
				&"RightLowerLeg", &"RightFoot", &"Hips"]:
			if int(_stance_bones[bone_name]) < 0:
				legs_ok = false
		if legs_ok:
			# The lower foot's height (along the body's up, in the skeleton's
			# frame) before and after the bend: the hips come down by the
			# difference, so the planted foot stays on the turf whatever the
			# model's proportions or axes.
			var up_axis := (to_skeleton * body.global_basis.y).normalized()
			var before := _lowest_foot(skeleton, up_axis)
			# A positive turn about `right` swings a hanging bone forward
			# (as the brace's arms): thigh forward, shin back past vertical,
			# foot level again.
			for side: String in ["Left", "Right"]:
				_turn_bone(skeleton, int(_stance_bones[StringName(side + "UpperLeg")]), Quaternion(right, deg_to_rad(bend)))
				_turn_bone(skeleton, int(_stance_bones[StringName(side + "LowerLeg")]), Quaternion(right, deg_to_rad(-2.0 * bend)))
				_turn_bone(skeleton, int(_stance_bones[StringName(side + "Foot")]), Quaternion(right, deg_to_rad(bend)))
			# Moving: the feet go wider (2026-11-26), each thigh turned out
			# about `forward` (a positive turn swings a hanging bone toward
			# the body's left) and the foot turned back level.
			var spread := Tuning.SHEPHERD_STANCE_SPREAD_DEG * _shepherd * _stance_speed_share(body)
			var spread_by_thigh := spread * (1.0 - on_side_gait)
			if spread_by_thigh > 0.01:
				for pair: Array in [[&"Left", 1.0], [&"Right", -1.0]]:
					var turn := deg_to_rad(spread_by_thigh * float(pair[1]))
					_turn_bone(skeleton, int(_stance_bones[StringName(String(pair[0]) + "UpperLeg")]), Quaternion(forward, turn))
					_turn_bone(skeleton, int(_stance_bones[StringName(String(pair[0]) + "Foot")]), Quaternion(forward, -turn))
			var hips := int(_stance_bones[&"Hips"])
			if _hips_position_animated < 0:
				_hips_position_animated = 1 if _position_animated(&"Hips") else 0
			if _hips_position_animated == 1:
				var drop := _lowest_foot(skeleton, up_axis) - before
				if drop > 0.0:
					skeleton.set_bone_pose_position(hips, skeleton.get_bone_pose_position(hips) - up_axis * drop)
			if on_side_gait > 0.01:
				_crouch_on_ankles(skeleton, up_axis, right, on_side_gait * _shepherd, spread * on_side_gait)
		var spine := int(_stance_bones[&"Spine"])
		if spine >= 0:
			_turn_bone(skeleton, spine, Quaternion(right, -deg_to_rad(Tuning.SHEPHERD_LEAN_DEG * _shepherd)))

	# Arms out: a positive turn about `forward` swings a hanging arm toward
	# the body's left, so the left arm takes +, the right -; the intercept
	# also brings them a little forward to meet the ball.
	var out := 70.0 * _intercept
	var ahead := 25.0 * _intercept
	if out > 0.01:
		for pair: Array in [[&"LeftUpperArm", 1.0], [&"RightUpperArm", -1.0]]:
			var bone := int(_stance_bones[pair[0]])
			if bone >= 0:
				_turn_bone(skeleton, bone, Quaternion(right, deg_to_rad(ahead)) * Quaternion(forward, deg_to_rad(out * float(pair[1]))))
	# Shepherd (2026-11-26): a T. Each arm aimed straight out sideways,
	# a touch down and forward, and the forearm and hand lined up behind it
	# so the elbow and wrist are straight, whatever the clip's arms did.
	if _shepherd > 0.01:
		var up := (to_skeleton * body.global_basis.y).normalized()
		var drop := deg_to_rad(Tuning.SHEPHERD_ARMS_DROP_DEG)
		var fwd_tilt := deg_to_rad(Tuning.SHEPHERD_ARMS_AHEAD_DEG)
		for side: Array in [[&"Left", -1.0], [&"Right", 1.0]]:
			var aim := (right * float(side[1]) * cos(drop) * cos(fwd_tilt) - up * sin(drop) + forward * sin(fwd_tilt)).normalized()
			var chain: Array[int] = [int(_stance_bones[StringName(String(side[0]) + "UpperArm")]),
				int(_stance_bones[StringName(String(side[0]) + "LowerArm")]),
				int(_stance_bones[StringName(String(side[0]) + "Hand")])]
			if chain.has(-1):
				continue
			for link in 2:
				var a_pos := skeleton.get_bone_global_pose(chain[link]).origin
				var b_pos := skeleton.get_bone_global_pose(chain[link + 1]).origin
				var now := b_pos - a_pos
				if now.length_squared() < 1e-8:
					continue
				var full := Quaternion(now.normalized(), aim)
				_turn_bone(skeleton, chain[link], Quaternion.IDENTITY.slerp(full, _shepherd))


## The shepherd's crouch and wider stance over the back and side clips: the
## hips go down by LOCO_SIDE_SHEPHERD_DROP (scaled by `share`), each foot goes
## `spread_deg` outward (the angle the thigh-turn spread would have turned the
## leg, as a distance), and each leg is solved to its ankle. The feet keep the
## stride they were authored with and the hips come down by the same amount all
## the way round it. The additive bend and thigh turn (_apply_stance_pose)
## lower the hips by whatever the lowest foot's rise is, which on a stepping
## clip changes with every footfall.
func _crouch_on_ankles(skeleton: Skeleton3D, up_axis: Vector3, right: Vector3, share: float, spread_deg: float) -> void:
	var hips := int(_stance_bones[&"Hips"])
	var ankles: Array[Vector3] = []
	for pair: Array in [[&"Left", -1.0], [&"Right", 1.0]]:
		var thigh := skeleton.get_bone_global_pose(int(_stance_bones[StringName(String(pair[0]) + "UpperLeg")])).origin
		var ankle := skeleton.get_bone_global_pose(int(_stance_bones[StringName(String(pair[0]) + "Foot")])).origin
		var out := right * float(pair[1]) * thigh.distance_to(ankle) * sin(deg_to_rad(spread_deg))
		ankles.append(skeleton.global_transform * (ankle + out))
	# In the skeleton's own units, which already carry the character's size.
	skeleton.set_bone_pose_position(hips, skeleton.get_bone_pose_position(hips) - up_axis * Tuning.LOCO_SIDE_SHEPHERD_DROP * share)
	if _planter == null:
		_planter = FootPlanter.new()
	for leg in 2:
		_planter.place_ankle(skeleton, leg, ankles[leg])


## 0..1: the body's flat speed against the shepherd's (the stance widens
## with it).
static func _stance_speed_share(body: Node3D) -> float:
	var mover := body as CharacterBody3D
	if mover == null:
		return 0.0
	return clampf(Vector2(mover.velocity.x, mover.velocity.z).length() / Tuning.SHEPHERD_SPEED, 0.0, 1.0)


## Turns `bone` by `turn` (a skeleton-space rotation) on top of its pose.
static func _turn_bone(skeleton: Skeleton3D, bone: int, turn: Quaternion) -> void:
	var parent := skeleton.get_bone_parent(bone)
	if parent >= 0:
		var to_parent := skeleton.get_bone_global_pose(parent).basis.orthonormalized().get_rotation_quaternion().inverse()
		turn = to_parent * turn * to_parent.inverse()
	skeleton.set_bone_pose_rotation(bone, turn * skeleton.get_bone_pose_rotation(bone))


## ── Limb motion for the ragdoll hand-off ───────────────────────────
## A ragdoll used to start every body at the player's velocity and no spin, so
## a swinging leg or arm stopped dead (MOTOR_CONTROL_AUDIT F6). While an
## opponent is close enough to tackle or bump, the final pose's bone origins
## and orientations are sampled each frame; limb_motion() reports each bone's
## world velocity and angular velocity from the last two samples, for
## PhysicsRagdoll.apply_limb_motion. Models in Tuning.RAGDOLL_LIMB_HANDOFF_MODELS.
const MOTION_BONES: Array[StringName] = [&"Hips", &"Spine", &"Chest", &"head", &"LeftUpperArm",
	&"LeftLowerArm", &"RightUpperArm", &"RightLowerArm", &"LeftUpperLeg", &"LeftLowerLeg",
	&"LeftFoot", &"RightUpperLeg", &"RightLowerLeg", &"RightFoot"]
## Sample limb motion for every player, near an opponent or not (dev scenes).
static var limb_sampling_always := false
var _motion_prev := {}
var _motion_cur := {}
var _motion_prev_t := 0.0
var _motion_cur_t := 0.0
var _motion_clock := 0.0
var _motion_near := false
var _motion_check := 0


func _sample_limb_motion(controller: PlayerController, delta: float) -> void:
	_motion_clock += delta
	if not Tuning.RAGDOLL_LIMB_HANDOFF or controller == null or ragdoll_active or _rig == null \
			or not Tuning.RAGDOLL_LIMB_HANDOFF_MODELS.has(_model_key()):
		_motion_cur.clear()
		_motion_prev.clear()
		return
	_motion_check -= 1
	if _motion_check <= 0:
		_motion_check = 8
		# Dev scenes that place the other player at the contact itself (the
		# scenario runner) turn sampling on for everyone; a match samples only
		# near an opponent.
		_motion_near = limb_sampling_always \
			or SpatialQuery.nearest_opponent_distance(controller) < Tuning.RAGDOLL_LIMB_HANDOFF_RANGE
	if not _motion_near:
		_motion_cur.clear()
		_motion_prev.clear()
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if skeleton == null:
		return
	_motion_prev = _motion_cur
	_motion_prev_t = _motion_cur_t
	_motion_cur = {}
	_motion_cur_t = _motion_clock
	var to_world := skeleton.global_transform
	var world_basis := to_world.basis.orthonormalized()
	for bone in MOTION_BONES:
		var idx := skeleton.find_bone(bone)
		if idx < 0:
			continue
		var pose := skeleton.get_bone_global_pose(idx)
		_motion_cur[bone] = [to_world * pose.origin, (world_basis * pose.basis.orthonormalized()).get_rotation_quaternion()]


## bone -> {"v": Vector3, "w": Vector3} world velocity of the bone's origin and
## its angular velocity, from the last two samples; empty if there aren't two
## fresh ones (no opponent near, a model without it, a stale sample).
func limb_motion() -> Dictionary:
	var dt := _motion_cur_t - _motion_prev_t
	if _motion_prev.is_empty() or _motion_cur.is_empty() or dt < 0.002 or _motion_clock - _motion_cur_t > 0.1:
		return {}
	var out := {}
	for bone in _motion_cur:
		if not _motion_prev.has(bone):
			continue
		var a: Array = _motion_prev[bone]
		var b: Array = _motion_cur[bone]
		var dq: Quaternion = (b[1] as Quaternion) * (a[1] as Quaternion).inverse()
		if dq.w < 0.0:
			dq = -dq
		var angle := dq.get_angle()
		var w := dq.get_axis() * angle / dt if angle > 1e-5 else Vector3.ZERO
		out[bone] = {"v": ((b[0] as Vector3) - (a[0] as Vector3)) / dt, "w": w}
	return out


## Per-leg foot planting (FootPlanter): stance feet locked to the turf, a step
## instead of a slide when the body turns on the spot. Locomotion only, for
## near players on a model in Tuning.FOOT_PLANT_MODELS; anything else (an
## action clip, a ragdoll, a spin, a far player) forgets its locks, so the next
## time it's live it starts from the clip as it is.
## Not while backpedalling (the controller's own state, which also covers the
## diagonals the blend doesn't call backwards): the body goes backward faster
## than run_back's feet do, so a held foot stays put as the hips slide away
## from it and the feet end up 0.2-0.4 m in front of the body
## (MOTOR_CONTROL_AUDIT 7e).
func _plant_feet(controller: PlayerController, delta: float) -> void:
	var live := plant_feet and Tuning.FOOT_PLANT_ENABLED and controller != null and _rig != null \
		and not ragdoll_active and not _lod_manual and current_state() == LOCOMOTION_STATE \
		and not controller.is_ragdolled() and not _spin_yaw_set and _wrap_drag < 0.5 \
		and (_side_gaits or (not _blend.y < -absf(_blend.x) and not controller.is_backpedaling() and not _going_back(controller))) \
		and Tuning.FOOT_PLANT_MODELS.has(_model_key())
	if not live:
		if _planter != null:
			_planter.reset()
		return
	# Far from the camera a foot slide is a pixel: not worth ~30 us a player.
	var camera := get_viewport().get_camera_3d()
	if camera != null and not controller.brain() is HumanBrain \
			and camera.global_position.distance_to(controller.global_position) > Tuning.FOOT_PLANT_MAX_DISTANCE:
		if _planter != null:
			_planter.reset()
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if skeleton == null:
		return
	if _planter == null:
		_planter = FootPlanter.new()
	var speed := Vector2(controller.velocity.x, controller.velocity.z).length()
	# See "Back and side gaits": going backwards the feet are held only a little.
	var going_back := clampf(-_blend.y / maxf(_blend.length(), 0.001), 0.0, 1.0) if _side_gaits else 0.0
	_planter.reach_scale = lerpf(1.0, Tuning.LOCO_SIDE_BACK_PLANT, going_back)
	# The standing stance is taken from the clip, so not while the tree is still
	# crossfading in from an action clip (a sling, a get-up): that stance was a
	# mid-action leg pose the feet stayed pinned to, one foot off the turf for
	# good (Tuning.FOOT_PLANT_SETTLE_STEP). Reported as not yet settled.
	var settled := _blend.length()
	if Tuning.FOOT_PLANT_SETTLE_STEP and _playback != null:
		var fading := _playback.get_fading_from_node()
		if fading != &"" and fading != LOCOMOTION_STATE:
			settled = 1.0
	_planter.update(skeleton, controller, controller.global_rotation.y, speed, settled, delta)


## Whether the body is moving backwards against the way it faces, with some
## hysteresis so the planter doesn't flicker on and off at the edge (a switch
## drops the locks, and with them up to 0.3 m of leg in one frame). A backpedal
## times out after ~0.55 s into a turn, and the body is still going backwards
## for a moment after the controller's own flag has dropped.
func _going_back(controller: PlayerController) -> bool:
	var along := controller.velocity.dot(-controller.global_basis.z)
	_plant_back = along < (-0.2 if _plant_back else -0.5)
	return _plant_back


var _plant_back := false

## Per-player switch for the foot planter (dev scenes compare with and without).
var plant_feet := true

## The foot planter, built on first use (null while it has never been live).
var _planter: FootPlanter = null


func get_foot_planter() -> FootPlanter:
	return _planter


## A deliberately simple ground-contact fix, not full per-leg IK: the
## ground here is always flat (no terrain), so the only correction a
## clipping foot actually needs is "move up until it isn't clipping" —
## lifting the whole rig by whichever foot is clipping worst does that
## without re-solving each leg's hip/knee angles to replant that exact
## foot in place (real two-bone IK needs a pole vector to avoid ever
## bending a knee the wrong way, which isn't worth the risk here for a
## correction whose only job is "stop going through the floor"). That
## preserves every authored pose's shape exactly; the trade-off is it
## can't independently re-plant one foot while the other stays put, so it
## stops clipping rather than fully locking a stance foot to the ground.
func _clamp_feet_to_ground() -> void:
	if _rig == null or ragdoll_active:
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if skeleton == null:
		return
	var hips_idx := skeleton.find_bone(&"Hips")
	if hips_idx < 0:
		return
	var deepest := 0.0
	for bone_name: StringName in GROUND_CLAMP_FEET:
		var idx := skeleton.find_bone(bone_name)
		if idx < 0:
			continue
		var ankle_y := skeleton.get_bone_global_pose(idx).origin.y
		deepest = minf(deepest, ankle_y - BOOT_GROUND_CLEARANCE)
	if deepest >= 0.0:
		return
	var hips_pos := skeleton.get_bone_pose_position(hips_idx)
	skeleton.set_bone_pose_position(hips_idx, hips_pos + Vector3(0.0, -deepest, 0.0))


## Puts BallHold where the hands have the ball, or, for a kick past
## KICK_RELEASE_TIME, partway down the drop onto BootPoint (see "Ball
## carry"). After the foot clamp, which can lift the whole rig. BallHold is
## a child of the player, so the ball rides the body's own physics motion
## and only this offset is a frame behind.
func _update_ball_hold() -> void:
	if _ball_hold == null:
		return
	var controller := get_parent() as PlayerController
	var skeleton: Skeleton3D = null
	if _rig != null:
		skeleton = _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	# Kept on the hands with no ball too, so a gather or a mark lands the
	# ball straight in them: from the rest spot it showed at the hip for a
	# frame first.
	if ragdoll_active or _grip.is_empty() or skeleton == null or controller == null:
		_ball_hold.transform = _ball_hold_rest
		_dropping = false
		_catch_from = Vector3.INF
		return
	var to_body := controller.global_transform.affine_inverse() * skeleton.global_transform
	var state := current_state()
	var pitch := BALL_CARRY_PITCH_DEG
	var at: Vector3
	if controller.current_action() == Tuning.Action.KICK:
		var t := controller.action_elapsed()
		pitch = lerpf(BALL_CARRY_PITCH_DEG, BALL_DROP_PITCH_DEG, smoothstep(0.0, KICK_RELEASE_TIME, t))
		if t >= KICK_RELEASE_TIME and _boot_point != null:
			if not _dropping:
				_dropping = true
				_drop_from = _last_hold
			at = _drop_point(t - KICK_RELEASE_TIME)
		else:
			at = _hands_hold(skeleton, to_body, state)
	else:
		_dropping = false
		at = _hands_hold(skeleton, to_body, state)
	var hold_basis := Basis(Vector3.RIGHT, deg_to_rad(pitch))
	if _catch_from.is_finite() and _catch_flight:
		# The ball flies on into the hands at its own speed (see "Catch flight"),
		# easing out over the last few centimetres, its attitude turning to the
		# hold's as it goes. In the body's frame, so a runner doesn't leave the
		# glide's start behind.
		var dt := get_process_delta_time()
		_catch_glide += dt
		var left := _catch_pos.distance_to(at)
		if _catch_dist0 < 0.0:
			_catch_dist0 = maxf(left, 0.001)
		_catch_pos = _catch_pos.move_toward(at,
			minf(_catch_speed, left * CATCH_FLIGHT_EASE + CATCH_FLIGHT_CREEP) * dt)
		var progress := 1.0 - clampf(_catch_pos.distance_to(at) / _catch_dist0, 0.0, 1.0)
		hold_basis = _catch_basis.slerp(hold_basis, smoothstep(0.0, 1.0, progress))
		_last_hold = at
		var arrived := _catch_pos.distance_to(at) < 0.005 or _catch_glide >= _catch_max_time
		at = _catch_pos
		if arrived:
			_catch_from = Vector3.INF
	elif _catch_from.is_finite():
		_catch_glide += get_process_delta_time()
		var from := controller.global_transform.affine_inverse() * _catch_from
		at = from.lerp(at, smoothstep(0.0, 1.0, _catch_glide / CATCH_GLIDE_TIME))
		if _catch_glide >= CATCH_GLIDE_TIME:
			_catch_from = Vector3.INF
		_last_hold = at
	else:
		_last_hold = at
	# A carrier taking a knock on their feet has their trunk on physics and
	# their arms riding it (PhysicsRagdoll's "Upper-body reactions"), so the
	# hands are wherever the chest went: move the ball with them.
	var shift := controller.reaction_offset(&"Chest")
	if shift != Transform3D.IDENTITY:
		at = controller.global_transform.affine_inverse() * (shift * (controller.global_transform * at))
	_ball_hold.transform = Transform3D(hold_basis, at)


## See "Catch glide": the ball's world position the instant it was caught,
## before the gather puts it on BallHold. With the catch reach on (Build 9) the
## ball's velocity and attitude come too, for "Catch flight".
func note_catch(world_position: Vector3, ball_velocity := Vector3.ZERO, ball_basis := Basis.IDENTITY) -> void:
	_catch_from = world_position
	_catch_glide = 0.0
	# Ball.attach_to copies BallHold's transform onto the ball this very tick,
	# but BallHold is only moved on render frames, so it still held the last
	# one's: the hands. The ball showed there for a frame, jumped back to the
	# glide's start and glided in (mark_hands_check --trace: 0.9 m forward,
	# then 0.6 m back). Put BallHold where the ball is, so the attach moves
	# nothing and the glide carries on from it.
	var controller := get_parent() as PlayerController
	_catch_flight = Tuning.CATCH_REACH and controller != null and ball_velocity != Vector3.ZERO \
		and Tuning.CATCH_REACH_MODELS.has(_model_key())
	# With the catch flight the ball is also given this tick's flight, which a
	# frozen ball never takes: left out it sat a frame where it was.
	var start := world_position
	if _catch_flight:
		# In the body's frame, which moves on too: only the relative flight.
		start += (ball_velocity - Vector3(controller.velocity.x, 0.0, controller.velocity.z)) \
			* get_physics_process_delta_time()
	if _ball_hold != null and ball_velocity != Vector3.ZERO:
		_ball_hold.global_transform = Transform3D(ball_basis.orthonormalized(), start)
	if not _catch_flight:
		return
	var inverse := controller.global_transform.affine_inverse()
	_catch_pos = inverse * start
	_catch_basis = (inverse.basis * ball_basis).orthonormalized()
	var relative := ball_velocity - Vector3(controller.velocity.x, 0.0, controller.velocity.z)
	_catch_speed = clampf(relative.length(), CATCH_FLIGHT_MIN_SPEED, CATCH_FLIGHT_MAX_SPEED)
	_catch_dist0 = -1.0
	_catch_max_time = CATCH_FLIGHT_MAX_TIME


## ── Juke step ───────────────────────────────────────────────────────
## The carrier's juke (PlayerController._update_evade) as a step (Tuning's "The
## juke as a step"): the cut's path and timing are the controller's and are not
## touched, this is how the body shows it. The foot on the cut side lifts, goes
## JUKE_STEP_OUT m out across the line of the run and plants; the foot is held
## there in the world while the hips sink and shift over it and the trunk banks
## and tips into the cut; then it lets go and the leg comes back to the clip, the
## push-off. After the foot planter and the brake, like them: the hips' position
## (the one position the clips key) and both ankles re-solved. Models in
## Tuning.JUKE_STEP_MODELS.
var _jk_t := -1.0              ## seconds since the cut began; < 0 when none
var _jk_side := 0.0            ## +1 the cut is to the left of the run, -1 the right
var _jk_run := Vector3.FORWARD
var _jk_plant := Vector3.INF   ## world: where the planted ankle came down
var _jk_model := -1
## For checks: the step's weight now, the widest the planted ankle got across
## the run (m, measured on the solved pose), the hips' deepest drop (m).
var juke_step_weight := 0.0
var juke_step_foot_out := 0.0
var juke_step_hip_drop := 0.0
## Ankle height above the turf with the boot flat (FootPlanter's heel and ball
## clearances put it at about this).
const JUKE_ANKLE_FLAT := 0.09


func _juke_model_ok() -> bool:
	if _jk_model < 0:
		_jk_model = 1 if Tuning.JUKE_STEP_MODELS.has(_model_key()) else 0
	return _jk_model == 1


## Whether this body's model plays the juke as a step (Tuning.JUKE_STEP_MODELS).
## The controller asks, because JUKE_SIDESTEP only changes the cut's path for a
## body that has the stepping foot to show for it: a Build 7 keeps the old turn.
func juke_step_model() -> bool:
	return Tuning.JUKE_STEP and _rig != null and _juke_model_ok()


func juke_step_active() -> bool:
	return _jk_t >= 0.0


func _apply_juke_step(controller: PlayerController, delta: float) -> void:
	juke_step_weight = 0.0
	var progress := -1.0
	if Tuning.JUKE_STEP and controller != null and _rig != null and not ragdoll_active and _juke_model_ok():
		progress = controller.evade_progress()
	var dur := Tuning.EVADE_DURATION
	var t_push := Tuning.JUKE_STEP_PUSH * dur
	if progress >= 0.0:
		if _jk_t < 0.0:
			_jk_t = 0.0
			_jk_side = controller.evade_cut_side()
			_jk_run = controller.evade_run()
			_jk_plant = Vector3.INF
			juke_step_foot_out = 0.0
			juke_step_hip_drop = 0.0
		else:
			_jk_t += delta
	elif _jk_t >= 0.0:
		# The cut is over, or was cut short by a hit or a disposal: the foot lets
		# go from here (never before the push, so a short one still settles).
		_jk_t = maxf(_jk_t + delta, t_push)
	if _jk_t < 0.0:
		return
	var t_end := dur + Tuning.JUKE_STEP_TAIL
	if _jk_t >= t_end or ragdoll_active or _rig == null:
		_jk_t = -1.0
		_jk_plant = Vector3.INF
		return
	var sidestep := Tuning.JUKE_SIDESTEP
	var t_land := (Tuning.JUKE_STEP_PLANT if sidestep else Tuning.JUKE_STEP_LAND) * dur
	var w := smoothstep(0.0, t_land * 0.7, _jk_t) * (1.0 - smoothstep(t_push, t_end, _jk_t))
	var foot_w := 1.0 - smoothstep(t_push, t_end, _jk_t)
	juke_step_weight = w
	if w < 0.005 and _jk_t > t_land:
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	var body := get_parent() as Node3D
	if skeleton == null or body == null:
		return
	if _hips_position_animated < 0:
		_hips_position_animated = 1 if _position_animated(&"Hips") else 0
	var hips := skeleton.find_bone(&"Hips")
	if _hips_position_animated != 1 or hips < 0 or skeleton.get_bone_parent(hips) >= 0:
		return
	var to_skeleton := skeleton.global_basis.orthonormalized().inverse()
	var right := (to_skeleton * body.global_basis.x).normalized()
	var up := (to_skeleton * body.global_basis.y).normalized()
	var base := body.global_position
	var run := Vector3(_jk_run.x, 0.0, _jk_run.z)
	run = run.normalized() if run.length_squared() > 0.0001 else -body.global_basis.z
	# JUKE_SIDESTEP plants on the side OPPOSITE the cut (the foot pushes the body
	# away from it); the old step planted on the cut's own side. `lat` points at the
	# plant, `cut_lat` at where the body is going.
	var plant_dir := -_jk_side if sidestep else _jk_side
	var lat := run.rotated(Vector3.UP, plant_dir * PI * 0.5)
	var cut_lat := run.rotated(Vector3.UP, _jk_side * PI * 0.5)
	var ankles: Array[Vector3] = []
	for foot: StringName in [&"LeftFoot", &"RightFoot"]:
		var idx := skeleton.find_bone(foot)
		if idx < 0:
			return
		ankles.append(skeleton.global_transform * skeleton.get_bone_global_pose(idx).origin)
	# Leg 0 is the left, and goes out when the plant is on the left.
	var leg := 0 if plant_dir > 0.0 else 1
	var out_m := Tuning.JUKE_SIDESTEP_OUT if sidestep else Tuning.JUKE_STEP_OUT
	var wide := base + lat * out_m + run * Tuning.JUKE_STEP_AHEAD
	wide.y = base.y + JUKE_ANKLE_FLAT
	var target := ankles[leg]
	if _jk_t < t_land:
		var e := smoothstep(0.0, 1.0, _jk_t / t_land)
		target = ankles[leg].lerp(wide, e) + Vector3.UP * Tuning.JUKE_STEP_LIFT * sin(PI * e)
	else:
		if not _jk_plant.is_finite():
			_jk_plant = wide
		# The push-off ends when the body has gone over the foot and left it
		# behind (the hips past the plant along the cut), however fast that is: a
		# sprinting cut clears it in ~0.1 s, a jog's takes the whole step.
		var past := maxf((base - _jk_plant).dot(cut_lat), 0.0)
		var let_go := Tuning.JUKE_SIDESTEP_LET_GO if sidestep else Tuning.JUKE_STEP_LET_GO
		foot_w = minf(foot_w, 1.0 - smoothstep(let_go.x, let_go.y, past))
		target = ankles[leg].lerp(_jk_plant, foot_w) if foot_w < 1.0 else _jk_plant
	var lat_s := (to_skeleton * lat).normalized()
	var drop := (Tuning.JUKE_SIDESTEP_DROP if sidestep else Tuning.JUKE_STEP_DROP) * w
	var shift := Tuning.JUKE_SIDESTEP_SHIFT if sidestep else Tuning.JUKE_STEP_SHIFT
	skeleton.set_bone_pose_position(hips, skeleton.get_bone_pose_position(hips)
		- up * drop + lat_s * shift * w)
	juke_step_hip_drop = maxf(juke_step_hip_drop, drop)
	if _planter == null:
		_planter = FootPlanter.new()
	var placed: Array[Vector3] = [ankles[0], ankles[1]]
	placed[leg] = target
	for i in 2:
		_planter.place_ankle(skeleton, i, placed[i])
	var solved_idx := skeleton.find_bone(&"LeftFoot" if leg == 0 else &"RightFoot")
	var solved := skeleton.global_transform * skeleton.get_bone_global_pose(solved_idx).origin
	juke_step_foot_out = maxf(juke_step_foot_out, (solved - base).dot(lat))
	# Tipped into the cut, banked over the planted foot; the head takes most of
	# the bank back out so the eyes stay level.
	if _lean_bone >= 0:
		var bank_axis := up.cross(lat_s).normalized()
		# The side step stays square: the trunk only dips toward the foot it is
		# loading, and that comes back out as the push starts. The old step banked
		# into the cut.
		var bank_deg := Tuning.JUKE_SIDESTEP_BANK_DEG if sidestep else Tuning.JUKE_STEP_BANK_DEG
		var bank_w := w * (1.0 - smoothstep(t_land, t_land + 0.08, _jk_t)) if sidestep else w
		var lean_deg := Tuning.JUKE_SIDESTEP_LEAN_DEG if sidestep else Tuning.JUKE_STEP_LEAN_DEG
		_turn_bone(skeleton, _lean_bone, Quaternion(bank_axis, deg_to_rad(bank_deg) * bank_w)
			* Quaternion(right, -deg_to_rad(lean_deg) * w))
		var head := skeleton.find_bone(&"head")
		if head < 0:
			head = skeleton.find_bone(&"Head")
		if head >= 0:
			_turn_bone(skeleton, head, Quaternion(bank_axis, -deg_to_rad(bank_deg) * 0.6 * bank_w))


## ── Gather scoop ────────────────────────────────────────────────────
## A ball taken off the turf (PlayerController._try_gather and
## _update_ground_pickup call note_gather just before the take). The take is
## still the same tick; what shows changes: the ball flies in to the hands at
## the pace the body is closing on it, the hands reach it where it lies
## (CatchReach with its scoop pose), and for GATHER_SCOOP_TIME the trunk tips
## forward and the hips drop with the ankles left where they are, then it all
## comes back up with the ball in the hands. Scaled by how low the ball was.
## Tuning's "Gather scoop".
var _scoop_t := -1.0       ## seconds into the scoop; < 0 when none
var _scoop_depth := 0.0    ## 0-1, how low the ball was
var _scoop_w := 0.0        ## the stoop's weight now (for checks and the arms)
var _scoop_fade := 0.0     ## 0-1, an action cut it short: the stoop is let go
var _scoop_arms := 0.0     ## 0-1, how much of CatchReach's scoop pose the hands have


func note_gather(ball: Ball) -> void:
	var controller := get_parent() as PlayerController
	if not Tuning.GATHER_SCOOP or controller == null or not Tuning.CATCH_REACH \
			or not Tuning.GATHER_SCOOP_MODELS.has(_model_key()) or not Tuning.CATCH_REACH_MODELS.has(_model_key()):
		return
	var height := ball.global_position.y - controller.global_position.y
	_scoop_depth = clampf((Tuning.GATHER_SCOOP_FROM - height) / (Tuning.GATHER_SCOOP_FROM - 0.12), 0.0, 1.0)
	# A ball at rest has no velocity to fly in on; give it the body's closing
	# on it, and a nudge so the flight engages.
	var v := ball.linear_velocity
	if v.length_squared() < 0.0025:
		v = Vector3(0.0, 0.001, 0.0)
	note_catch(ball.global_position, v, ball.global_basis)
	if not _catch_flight:
		return
	_catch_speed = maxf(_catch_speed, Tuning.GATHER_SCOOP_MIN_SPEED)
	_catch_max_time = Tuning.GATHER_SCOOP_TIME
	_scoop_t = 0.0 if _scoop_depth > 0.05 else -1.0
	_scoop_fade = 0.0


func _apply_gather_scoop(controller: PlayerController, delta: float) -> void:
	_scoop_w = 0.0
	_scoop_arms = 0.0
	if _scoop_t < 0.0:
		return
	if _rig == null or ragdoll_active or controller == null or not controller.is_carrying() \
			or _lean_bone < 0:
		_scoop_t = -1.0
		return
	_scoop_t += delta
	# An action (a kick, a handball, a bump) takes over the body: let the stoop go.
	if controller.current_action() != Tuning.Action.NONE:
		_scoop_fade = minf(_scoop_fade + delta * 9.0, 1.0)
	var p := _scoop_t / Tuning.GATHER_SCOOP_TIME
	if p >= 1.0 or _scoop_fade >= 1.0:
		_scoop_t = -1.0
		return
	# Quickly down, slowly up: a bell with its peak at GATHER_SCOOP_DOWN.
	var bell := smoothstep(0.0, Tuning.GATHER_SCOOP_DOWN, p) * (1.0 - smoothstep(Tuning.GATHER_SCOOP_DOWN, 1.0, p))
	bell = pow(bell, 0.75)
	_scoop_w = bell * _scoop_depth * (1.0 - _scoop_fade)
	# The hands are palms up while the ball is low, and carry-shaped by the time
	# it is at the chest.
	_scoop_arms = _scoop_depth * (1.0 - smoothstep(Tuning.GATHER_SCOOP_DOWN, 0.9, p))
	if _scoop_w < 0.005:
		return
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	var body := get_parent() as Node3D
	if skeleton == null or body == null:
		return
	if _hips_position_animated < 0:
		_hips_position_animated = 1 if _position_animated(&"Hips") else 0
	var hips := skeleton.find_bone(&"Hips")
	if _hips_position_animated != 1 or hips < 0 or skeleton.get_bone_parent(hips) >= 0:
		return
	var to_skeleton := skeleton.global_basis.orthonormalized().inverse()
	var right := (to_skeleton * body.global_basis.x).normalized()
	var forward := (to_skeleton * -body.global_basis.z).normalized()
	var up := (to_skeleton * body.global_basis.y).normalized()
	var ankles: Array[Vector3] = []
	for foot: StringName in [&"LeftFoot", &"RightFoot"]:
		var idx := skeleton.find_bone(foot)
		if idx < 0:
			return
		ankles.append(skeleton.global_transform * skeleton.get_bone_global_pose(idx).origin)
	var w := _scoop_w
	skeleton.set_bone_pose_position(hips, skeleton.get_bone_pose_position(hips)
		- up * Tuning.GATHER_SCOOP_DROP * w - forward * Tuning.GATHER_SCOOP_BACK * w)
	if _planter == null:
		_planter = FootPlanter.new()
	for leg in 2:
		_planter.place_ankle(skeleton, leg, ankles[leg])
	# The brake's lean the other way: a negative turn about `right` tips an
	# upward bone forward.
	_turn_bone(skeleton, _lean_bone, Quaternion(right, -deg_to_rad(Tuning.GATHER_SCOOP_LEAN_DEG * w)))
	var head := skeleton.find_bone(&"head")
	if head >= 0:
		_turn_bone(skeleton, head, Quaternion(right,
			deg_to_rad(Tuning.GATHER_SCOOP_LEAN_DEG * Tuning.GATHER_SCOOP_HEAD_LEVEL * w)))


func _skeleton_or_null() -> Skeleton3D:
	if _rig == null:
		return null
	return _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D


## World position of where a ball held in `hand` would sit — that hand's
## grip centre, so the palm plus the ball's own radius — or Vector3.INF on a
## rig with no measured grip. The ruck's hit-out measures from it, so the
## tap needs the hand on the ball, not just the body near it.
func hand_world_position(hand: StringName = &"RightHand") -> Vector3:
	var skeleton := _skeleton_or_null()
	if skeleton == null or not _grip.has(hand):
		return Vector3.INF
	var grip: Dictionary = _grip[hand]
	return skeleton.global_transform * (skeleton.get_bone_global_pose(int(grip.bone)) * (grip.centre as Vector3))


## World position of the shoulder `hand` hangs off (the hand bone's
## grandparent: forearm, then upper arm), or Vector3.INF. Steadier than the
## hand itself for aiming a leap: it doesn't swing up as the arm does.
func shoulder_world_position(hand: StringName = &"RightHand") -> Vector3:
	var skeleton := _skeleton_or_null()
	if skeleton == null or not _grip.has(hand):
		return Vector3.INF
	var bone := skeleton.get_bone_parent(skeleton.get_bone_parent(int((_grip[hand] as Dictionary).bone)))
	if bone < 0:
		return Vector3.INF
	return skeleton.global_transform * skeleton.get_bone_global_pose(bone).origin


## Where the hands have the ball, body space: between the two grips while
## they agree, in one hand once they part (GRIP_SPLIT, ONE_HAND_STATES).
func _hands_hold(skeleton: Skeleton3D, to_body: Transform3D, state: StringName) -> Vector3:
	var left: Dictionary = _grip[&"LeftHand"]
	var right: Dictionary = _grip[&"RightHand"]
	var from_left := to_body * (skeleton.get_bone_global_pose(int(left.bone)) * (left.centre as Vector3))
	var from_right := to_body * (skeleton.get_bone_global_pose(int(right.bone)) * (right.centre as Vector3))
	var keeper: StringName = ONE_HAND_STATES.get(state, &"")
	if _fend > 0.01:
		# The fending hand is out (6Y); the ball stays in the other.
		keeper = &"LeftHand" if _fend_hand_side() > 0.0 else &"RightHand"
	var one := from_left
	if keeper == &"RightHand" or (keeper == &"" \
			and from_right.distance_squared_to(_last_hold) < from_left.distance_squared_to(_last_hold)):
		one = from_right
	var split := smoothstep(GRIP_SPLIT.x, GRIP_SPLIT.y, from_left.distance_to(from_right))
	return ((from_left + from_right) * 0.5).lerp(one, split)


## The dropped ball `since` seconds after the kick let go of it, body
## space: a fall under gravity from where the hands had it, solved to meet
## BootPoint at contact. Body space is the runner's own frame, so the ball
## keeps the body's pace the way a real drop does.
func _drop_point(since: float) -> Vector3:
	var span := Tuning.action_contact_time(Tuning.Action.KICK) - KICK_RELEASE_TIME
	var gravity := Vector3.DOWN * float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	var boot := _boot_point.position
	var launch := (boot - _drop_from - 0.5 * gravity * span * span) / span
	var s := minf(since, span)
	return _drop_from + launch * s + 0.5 * gravity * s * s


func play_action(action: Tuning.Action) -> void:
	if _playback == null:
		return
	var state: StringName = ACTION_STATES.get(action, &"")
	if state == &"":
		return
	match action:
		Tuning.Action.MARK_SAFE, Tuning.Action.MARK_RUNNING, Tuning.Action.MARK_AGGRESSIVE:
			state = _select_mark_state(action, state)
	_lod_wake()
	_mark_context = {}
	if _wrestle_layers.has(state):
		_wrestle_clock = 0.0
	_playback.travel(state)
	# Lands the travel now, one physics step in. Left to the tree's own next
	# update, the clip started ~2 frames behind the action's gameplay clock
	# (PlayerController._action_elapsed counts the tick it began on), so the
	# kick's boot reached the ball after it had already gone (measured: the
	# instep 0.4 m short on the launch frame). Every action's contact keys
	# now land on the gameplay contact.
	if _tree.active:
		_tree.advance(get_physics_process_delta_time())


## Plays any state by name if the graph has it (the animation viewer's
## variant buttons). Returns whether it did.
func play_state(state: StringName) -> bool:
	if _playback == null or _player == null or not _player.has_animation(state):
		return false
	_lod_wake()
	_playback.travel(state)
	return true


func has_state(state: StringName) -> bool:
	return _player != null and _player.has_animation(state)


func last_mark_selection() -> Dictionary:
	return _last_mark_selection


## Called by PlayerController the instant a mark is decided (Safe/Running,
## before the gather moves the ball) or a leap is committed (Aggressive) —
## see the "Situational marking variants" constants above. Cosmetic only.
func note_mark_ball(ball: Ball) -> void:
	var body := get_parent() as Node3D
	if body == null or not is_instance_valid(ball):
		_mark_context = {}
		return
	var to_local := body.global_basis.inverse()
	var body_vel := Vector3.ZERO
	if body is CharacterBody3D:
		body_vel = (body as CharacterBody3D).velocity
		body_vel.y = 0.0
	var context := {
		"frame": Engine.get_physics_frames(),
		# Player-local: +X right, +Y up, -Z forward. Where the flight WOULD
		# meet the player, not where the ball is now — see _flight_crossing.
		"rel": to_local * _flight_crossing(ball.global_position - body.global_position,
			ball.linear_velocity - body_vel),
		"vel": to_local * ball.linear_velocity,
		"opponent_side": 0,
	}
	var controller := body as PlayerController
	if controller != null:
		var opponent := SpatialQuery.nearest_opponent(controller, Tuning.MARK_CONTEST_RANGE)
		if opponent != null:
			var side := (to_local * (opponent.global_position - body.global_position)).x
			context.opponent_side = 1 if side >= 0.0 else -1
	_mark_context = context


## The point (relative to the player's feet) where the ball's flight passes
## closest to the player's vertical axis, from its relative position and
## velocity now. A catch resolves the instant the ball enters the tier's
## reach — up to ~2.9 m from the hands for Safe — and Ball.attach_to then
## snaps it into the hands, so the ball's position AT resolution says little
## about how the take should look (measured: a ball aimed to arrive at chest
## height was caught ~2.4 m up, still well out in front). Gravity-only,
## ~1 s look-ahead; good enough to tell a knee-high scoop from a chest mark
## from an overhead grab.
static func _flight_crossing(rel: Vector3, vel: Vector3) -> Vector3:
	const STEP := 1.0 / 60.0
	var best := rel
	var best_d := Vector2(rel.x, rel.z).length()
	for i in 60:
		vel.y -= Tuning.GRAVITY * STEP
		rel += vel * STEP
		var d := Vector2(rel.x, rel.z).length()
		if d < best_d:
			best_d = d
			best = rel
		if rel.y < 0.0:
			break
	return best


## Picks the mark state for `action` from _mark_context, falling back to
## `base` whenever there's no fresh context or the variant isn't in the
## library (procedural rigs have none).
func _select_mark_state(action: Tuning.Action, base: StringName) -> StringName:
	var pick := base
	var reason := "no context"
	var c := _mark_context
	if not c.is_empty() and Engine.get_physics_frames() - int(c.frame) <= MARK_CONTEXT_FRAMES:
		var rel: Vector3 = c.rel
		var vel: Vector3 = c.vel
		var contested: bool = int(c.opponent_side) != 0
		var flat_vel := Vector2(vel.x, vel.z)
		# Facing is -Z locally, so "travelling the way the player faces"
		# is velocity.z < 0.
		var with_flight := flat_vel.length() > 0.5 and -vel.z / flat_vel.length() > MARK_SHOULDER_DOT
		reason = "height %.2f m, %s%s" % [rel.y, "contested" if contested else "uncontested",
			", ball from behind" if with_flight else ""]
		match action:
			Tuning.Action.MARK_SAFE:
				if rel.y < MARK_LOW_HEIGHT:
					pick = &"mark_safe_low"
				elif rel.y > MARK_OVERHEAD_HEIGHT:
					pick = &"mark_safe_overhead"
				elif contested:
					pick = &"mark_safe_contested"
			Tuning.Action.MARK_RUNNING:
				if with_flight and -rel.z < MARK_SHOULDER_MAX_AHEAD:
					pick = &"mark_running_shoulder_r" if rel.x >= 0.0 else &"mark_running_shoulder_l"
				elif rel.y < MARK_LOW_HEIGHT:
					pick = &"mark_running_low"
				elif rel.y > MARK_OVERHEAD_HEIGHT:
					pick = &"mark_running_overhead"
			Tuning.Action.MARK_AGGRESSIVE:
				if contested:
					# Knocked away from the opponent: one on the right pushes
					# from the right.
					pick = &"mark_aggressive_offbalance_r" if int(c.opponent_side) > 0 \
						else &"mark_aggressive_offbalance_l"
	if pick != base and not has_state(pick):
		reason += " (%s not built for this rig)" % pick
		pick = base
	_last_mark_selection = {"action": action, "state": pick, "reason": reason}
	return pick


## An Aggressive leap that came up empty: cross-fade from the leap into its
## empty-handed landing, which starts from the leap's own contact pose (see
## _build_state_machine), so there's no pop. A contested leap is already
## in its off-balance variant and stays there.
func _on_mark_missed(tier: Tuning.Action) -> void:
	if tier != Tuning.Action.MARK_AGGRESSIVE or _playback == null:
		return
	if current_state() == ACTION_STATES[Tuning.Action.MARK_AGGRESSIVE] and has_state(&"mark_aggressive_miss"):
		_playback.travel(&"mark_aggressive_miss")


func current_state() -> StringName:
	if _playback == null:
		return &""
	return _playback.get_current_node()


## The get-up states this rig has (see GETUP_STATES), and for one of them
## where its clip picks up: {"time", "remaining" (s left to play),
## "hips_position", "hips_up"} — the Hips bone's pose at that instant in
## skeleton space, which PlayerRagdoll lines the player up against.
func getup_info(state: StringName) -> Dictionary:
	return _getups.get(state, {})


## Jumps straight into a get-up state, no cross-fade — the blend out of the
## ragdoll is the simulator's influence ramp, not the state machine's.
func play_getup(state: StringName) -> bool:
	if _playback == null or not _getups.has(state):
		return false
	_lod_wake()
	_playback.start(state)
	return true


## Back to locomotion at once (a ragdoll that never went down).
func play_locomotion() -> void:
	if _playback != null:
		_playback.start(LOCOMOTION_STATE)


## Finds where a fall clip stops lying still — see GETUP_STATES.
static func _getup_point(anim: Animation, from_start := false) -> Dictionary:
	var pos_track := anim.find_track(HIPS_TRACK, Animation.TYPE_POSITION_3D)
	var rot_track := anim.find_track(HIPS_TRACK, Animation.TYPE_ROTATION_3D)
	if pos_track < 0 or rot_track < 0:
		return {}
	var lowest := INF
	var lowest_t := 0.0
	var t := 0.0
	while t <= anim.length:
		var y := anim.position_track_interpolate(pos_track, t).y
		if y < lowest:
			lowest = y
			lowest_t = t
		t += GETUP_SAMPLE_STEP
	t = lowest_t
	while t + GETUP_SAMPLE_STEP <= anim.length \
			and anim.position_track_interpolate(pos_track, t + GETUP_SAMPLE_STEP).y <= lowest + GETUP_LYING_TOLERANCE:
		t += GETUP_SAMPLE_STEP
	if from_start:
		t = 0.0
	return {
		"time": t,
		"remaining": anim.length - t,
		"hips_position": anim.position_track_interpolate(pos_track, t),
		"hips_up": Basis(anim.rotation_track_interpolate(rot_track, t)).y,
	}


## Measures STRIDE_CLIPS on this rig's skeleton (cached per model — see
## _stride_cache). Poses the skeleton directly, then puts it back to rest
## before the tree takes over; empty if the rig has no skeleton yet.
func _measure_strides() -> Dictionary:
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if skeleton == null:
		return {}
	var key := _model_key()
	if _stride_cache.has(key):
		return _stride_cache[key]
	var out := {}
	for clip: StringName in STRIDE_CLIPS:
		if _player.has_animation(clip):
			var measured := _measure_stride(skeleton, _player.get_animation(clip))
			if not measured.is_empty():
				out[clip] = measured
	skeleton.reset_bone_poses()
	if not out.is_empty():
		_stride_cache[key] = out
	return out


## One looping gait clip's authored ground speed and cadence: while a foot is
## planted (within STRIDE_PLANT_TOLERANCE of its own lowest point) it should
## be standing still on the turf, so how fast it sweeps under the hips is how
## fast the clip means the body to travel. Both feet's sweeps over the whole
## cycle, over the time they were planted; two steps a cycle. Skeleton space,
## so unscaled by the rig's height.
static func _measure_stride(skeleton: Skeleton3D, anim: Animation) -> Dictionary:
	var hips := skeleton.find_bone(&"Hips")
	var feet := [skeleton.find_bone(&"LeftFoot"), skeleton.find_bone(&"RightFoot")]
	if hips < 0 or feet.has(-1) or anim.length <= 0.0:
		return {}
	var tracks := []
	for i in anim.get_track_count():
		var type := anim.track_get_type(i)
		if type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_POSITION_3D:
			continue
		var bone := skeleton.find_bone(String(anim.track_get_path(i).get_concatenated_subnames()))
		if bone >= 0:
			tracks.append([i, bone, type])
	var count := maxi(ceili(anim.length / STRIDE_SAMPLE_STEP), 2)
	var step := anim.length / count
	var samples := []   # per sample: [hips, left foot, right foot], skeleton space
	for s in count + 1:
		var t := step * s
		for track: Array in tracks:
			if track[2] == Animation.TYPE_ROTATION_3D:
				skeleton.set_bone_pose_rotation(track[1], anim.rotation_track_interpolate(track[0], t))
			else:
				skeleton.set_bone_pose_position(track[1], anim.position_track_interpolate(track[0], t))
		samples.append([skeleton.get_bone_global_pose(hips).origin,
			skeleton.get_bone_global_pose(feet[0]).origin, skeleton.get_bone_global_pose(feet[1]).origin])
	var swept := 0.0
	var planted := 0.0
	for f in [1, 2]:
		var lowest := INF
		for sample: Array in samples:
			lowest = minf(lowest, (sample[f] as Vector3).y)
		for s in range(1, samples.size()):
			var a: Array = samples[s - 1]
			var b: Array = samples[s]
			if (a[f] as Vector3).y > lowest + STRIDE_PLANT_TOLERANCE \
					or (b[f] as Vector3).y > lowest + STRIDE_PLANT_TOLERANCE:
				continue
			var moved: Vector3 = ((b[f] as Vector3) - (b[0] as Vector3)) - ((a[f] as Vector3) - (a[0] as Vector3))
			swept += Vector2(moved.x, moved.z).length()
			planted += step
	if planted <= 0.0:
		return {}
	return {"speed": swept / planted, "cadence": 2.0 / anim.length}


## Each hand's grip on the ball (see "Ball carry"): poses the skeleton in
## the carry clip, puts the ball's centre midway between the palms, and
## keeps it in each hand's own frame. Cached per model like the strides;
## empty without a carry clip. Resets the skeleton to rest after.
func _measure_grip() -> Dictionary:
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if not _carry_layer or skeleton == null:
		return {}
	var hands: Array[StringName] = [&"LeftHand", &"RightHand"]
	for hand: StringName in hands:
		if skeleton.find_bone(hand) < 0:
			return {}
	var key := _model_key()
	if not _grip_cache.has(key):
		var anim := _player.get_animation(CARRY_CLIP)
		for i in anim.get_track_count():
			var bone := skeleton.find_bone(String(anim.track_get_path(i).get_concatenated_subnames()))
			if bone < 0:
				continue
			match anim.track_get_type(i):
				Animation.TYPE_ROTATION_3D:
					skeleton.set_bone_pose_rotation(bone, anim.rotation_track_interpolate(i, 0.0))
				Animation.TYPE_POSITION_3D:
					skeleton.set_bone_pose_position(bone, anim.position_track_interpolate(i, 0.0))
		var poses := {}
		var centre := Vector3.ZERO
		for hand: StringName in hands:
			var pose := skeleton.get_bone_global_pose(skeleton.find_bone(hand))
			poses[hand] = pose
			centre += (pose.origin + pose.basis.y.normalized() * PALM_REACH) * 0.5
		var grip := {}
		var fit := Tuning.BALL_GRIP_FIT and Tuning.BALL_GRIP_FIT_MODELS.has(key)
		for hand: StringName in hands:
			grip[hand] = (poses[hand] as Transform3D).affine_inverse() * centre
			if fit:
				# Out from the bone to the ball's half width (Tuning's BALL_GRIP_OFF),
				# the same direction: the ball beside the palm, not through it.
				var c: Vector3 = grip[hand]
				var side := Vector3(c.x, 0.0, c.z)
				if side.length() > 0.001 and side.length() < Tuning.BALL_GRIP_OFF:
					side = side.normalized() * Tuning.BALL_GRIP_OFF
					grip[hand] = Vector3(side.x, c.y, side.z)
		# Where the carry holds the ball, on the chest (see "Catch reach").
		var chest := skeleton.find_bone(&"Chest")
		if chest >= 0:
			_carry_hold_cache[key] = skeleton.get_bone_global_pose(chest).affine_inverse() * centre
		skeleton.reset_bone_poses()
		_grip_cache[key] = grip
	var out := {}
	for hand: StringName in hands:
		out[hand] = {"bone": skeleton.find_bone(hand), "centre": (_grip_cache[key] as Dictionary)[hand]}
	return out


## Which model this rig's clips came from, for the per-model caches.
func _model_key() -> String:
	var rig := _rig as HumanoidRig
	return rig.selected_model() if rig != null and rig.is_imported() else "procedural"


## Public name of the model whose clips this rig plays.
func model_key() -> String:
	return _model_key()


## Swaps `library`'s PHASE_LOCK_CLIPS for their phase-locked rebuilds — see
## "Gait phase lock". Leaves the library alone when there's no skeleton to
## measure on or no reference clip.
func _phase_lock(library: AnimationLibrary) -> void:
	var key := _model_key()
	if not _phase_lock_cache.has(key):
		var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
		if skeleton == null or not library.has_animation(PHASE_LOCK_REFERENCE):
			return
		var length := library.get_animation(PHASE_LOCK_REFERENCE).length
		var locked := {}
		for clip: StringName in PHASE_LOCK_CLIPS:
			if not library.has_animation(clip):
				continue
			var anim := library.get_animation(clip)
			var stance := _stance_phase(skeleton, anim, &"LeftFoot")
			if stance >= 0.0:
				locked[clip] = _relooped(anim, length, stance)
		skeleton.reset_bone_poses()
		_phase_lock_cache[key] = locked
	var locked_clips: Dictionary = _phase_lock_cache[key]
	for clip: StringName in locked_clips:
		library.remove_animation(clip)
		library.add_animation(clip, locked_clips[clip])


## Where `foot`'s stance is centred in one loop of `anim`, 0-1: the middle of
## the longest stretch (round the loop) it spends within
## STRIDE_PLANT_TOLERANCE of its lowest point. -1 if the clip doesn't move it.
static func _stance_phase(skeleton: Skeleton3D, anim: Animation, foot: StringName) -> float:
	var bone := skeleton.find_bone(foot)
	if bone < 0 or anim.length <= 0.0:
		return -1.0
	var tracks := []
	for i in anim.get_track_count():
		var type := anim.track_get_type(i)
		if type != Animation.TYPE_ROTATION_3D and type != Animation.TYPE_POSITION_3D:
			continue
		var target := skeleton.find_bone(String(anim.track_get_path(i).get_concatenated_subnames()))
		if target >= 0:
			tracks.append([i, target, type])
	var count := maxi(ceili(anim.length / STRIDE_SAMPLE_STEP), 4)
	var heights: Array[float] = []
	for s in count:
		var t := anim.length * s / count
		for track: Array in tracks:
			if track[2] == Animation.TYPE_ROTATION_3D:
				skeleton.set_bone_pose_rotation(track[1], anim.rotation_track_interpolate(track[0], t))
			else:
				skeleton.set_bone_pose_position(track[1], anim.position_track_interpolate(track[0], t))
		heights.append(skeleton.get_bone_global_pose(bone).origin.y)
	var lowest: float = heights.min()
	if heights.max() - lowest <= STRIDE_PLANT_TOLERANCE:
		return -1.0
	# Longest run of planted samples, round the loop: start just after an
	# unplanted one so no run is split across the end.
	var start := 0
	while heights[start] <= lowest + STRIDE_PLANT_TOLERANCE:
		start += 1
	var best_from := 0
	var best_len := 0
	var run := 0
	for n in count:
		var s := (start + 1 + n) % count
		if heights[s] <= lowest + STRIDE_PLANT_TOLERANCE:
			run += 1
			if run > best_len:
				best_len = run
				best_from = s - run + 1
		else:
			run = 0
	return fposmod((best_from + (best_len - 1) * 0.5) / count, 1.0)


## A copy of looping `anim`, `length` seconds long, that starts `phase` (0-1)
## of the way into the original: every transform track resampled at
## PHASE_LOCK_SAMPLE_RATE. Any other track keeps its keys, moved the same way.
static func _relooped(anim: Animation, length: float, phase: float) -> Animation:
	var out := Animation.new()
	out.length = length
	out.loop_mode = Animation.LOOP_LINEAR
	var count := maxi(roundi(length * PHASE_LOCK_SAMPLE_RATE), 2)
	var source_offset := phase * anim.length
	for i in anim.get_track_count():
		var type := anim.track_get_type(i)
		var track := out.add_track(type)
		out.track_set_path(track, anim.track_get_path(i))
		out.track_set_interpolation_type(track, anim.track_get_interpolation_type(i))
		out.track_set_interpolation_loop_wrap(track, anim.track_get_interpolation_loop_wrap(i))
		if type == Animation.TYPE_ROTATION_3D or type == Animation.TYPE_POSITION_3D \
				or type == Animation.TYPE_SCALE_3D:
			for s in count + 1:
				var t := length * s / count
				var from := fposmod(source_offset + t / length * anim.length, anim.length)
				match type:
					Animation.TYPE_ROTATION_3D:
						out.rotation_track_insert_key(track, t, anim.rotation_track_interpolate(i, from))
					Animation.TYPE_POSITION_3D:
						out.position_track_insert_key(track, t, anim.position_track_interpolate(i, from))
					_:
						out.scale_track_insert_key(track, t, anim.scale_track_interpolate(i, from))
		else:
			for k in anim.track_get_key_count(i):
				var t := fposmod(anim.track_get_key_time(i, k) - source_offset, anim.length) / anim.length * length
				out.track_insert_key(track, t, anim.track_get_key_value(i, k), anim.track_get_key_transition(i, k))
	return out


## LEAN_BONE's index if every locomotion clip animates its rotation, else -1.
func _find_lean_bone() -> int:
	return _find_animated_bone(LEAN_BONE)


## Whether the tree rewrites `bone_name`'s position every frame: the
## AnimationTree is deterministic (the default), so a track any clip in the
## library has is written each frame, blended toward its rest where the
## playing clips don't key it. _clamp_feet_to_ground leans on the same for
## Hips.
func _position_animated(bone_name: StringName) -> bool:
	if _tree == null or not _tree.deterministic:
		return false
	for clip in _player.get_animation_list():
		var anim := _player.get_animation(clip)
		for i in anim.get_track_count():
			if anim.track_get_type(i) == Animation.TYPE_POSITION_3D 					and anim.track_get_path(i).get_concatenated_subnames() == String(bone_name):
				return true
	return false


## `bone_name`'s index if every locomotion clip writes its rotation (so the
## tree resets it each frame and a post-mix turn never stacks), else -1.
func _find_animated_bone(bone_name: StringName) -> int:
	var skeleton := _rig.get_node_or_null(^"Skeleton3D") as Skeleton3D
	if skeleton == null:
		return -1
	var bone := skeleton.find_bone(bone_name)
	if bone < 0:
		return -1
	for point: Array in BLEND_POINTS:
		var clip: StringName = point[1]
		if not _player.has_animation(clip):
			return -1
		var anim := _player.get_animation(clip)
		var animated := false
		for i in anim.get_track_count():
			if anim.track_get_type(i) == Animation.TYPE_ROTATION_3D \
					and anim.track_get_path(i).get_concatenated_subnames() == String(bone_name):
				animated = true
				break
		if not animated:
			return -1
	return bone


func blend_position() -> Vector2:
	return _blend


# ── Clip library ─────────────────────────────────────────────────────

## Starts from HumanoidAnimations' generated set (always complete — every
## BLEND_POINTS/ACTION_STATES name has an entry) and overrides individual
## clips with whatever HumanoidRig pulled out of the imported model's own
## AnimationPlayer (see humanoid_rig.gd's _extract_imported_animations),
## keyed by the same clip names. A clip not yet authored in Blender keeps
## its procedural fallback; nothing else here has to know which is which.
func _build_merged_library() -> AnimationLibrary:
	var library := HumanoidAnimations.build_library(HumanoidRig.HIP_HEIGHT)
	var rig := _rig as HumanoidRig
	if rig == null:
		return library
	for clip_name: String in rig.imported_animations():
		var anim: Animation = rig.imported_animations()[clip_name]
		if library.has_animation(clip_name):
			library.remove_animation(clip_name)
		library.add_animation(clip_name, anim)
	_phase_lock(library)
	# Situational mark variants, bent off the import's OWN mark clips only —
	# a rig still on the procedural fallbacks gets none, and play_action()
	# falls back to the base state.
	if rig.is_imported():
		var variants := MarkVariants.build(rig.skeleton(), rig.imported_animations())
		for clip_name: String in variants:
			# The dive and the knee secure stand in for an action's own clip, over
			# the procedural fallback that's only right on the procedural rig.
			if library.has_animation(clip_name):
				library.remove_animation(clip_name)
			library.add_animation(clip_name, variants[clip_name])
	return library


# ── Graph construction ───────────────────────────────────────────────

func _build_state_machine() -> AnimationNodeStateMachine:
	var machine := AnimationNodeStateMachine.new()
	machine.add_node(LOCOMOTION_STATE, _build_locomotion(), Vector2(260.0, 140.0))
	machine.add_transition(&"Start", LOCOMOTION_STATE,
		_transition(0.0, AnimationNodeStateMachineTransition.SWITCH_MODE_IMMEDIATE,
			AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO))

	var row := 0
	for action in ACTION_STATES:
		var state: StringName = ACTION_STATES[action]
		var clip := AnimationNodeAnimation.new()
		clip.animation = state
		if WRESTLE_STATES.has(state) and _player.has_animation(state):
			machine.add_node(state, _build_wrestle_state(clip), Vector2(560.0, 40.0 + 110.0 * row))
			_wrestle_layers.append(state)
		else:
			machine.add_node(state, clip, Vector2(560.0, 40.0 + 110.0 * row))
		row += 1

		# Entered on demand via playback.travel(); leaves on its own the
		# moment the clip finishes, so no caller has to remember to exit.
		machine.add_transition(LOCOMOTION_STATE, state,
			_transition(ACTION_BLEND_IN,
				AnimationNodeStateMachineTransition.SWITCH_MODE_IMMEDIATE,
				AnimationNodeStateMachineTransition.ADVANCE_MODE_ENABLED))
		machine.add_transition(state, LOCOMOTION_STATE,
			_transition(ACTION_BLEND_OUT_BY_STATE.get(state, ACTION_BLEND_OUT),
				AnimationNodeStateMachineTransition.SWITCH_MODE_AT_END,
				AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO))

	# Mark variants: same in/out wiring as the action states, for whichever
	# ones MarkVariants built for this rig.
	for variant in MarkVariants.variant_names():
		if not _player.has_animation(variant):
			continue
		var clip := AnimationNodeAnimation.new()
		clip.animation = variant
		if variant == "mark_aggressive_miss":
			# Entered mid-leap at the contact instant (_on_mark_missed), so it
			# plays from there on — its first frame is the leap's own contact
			# pose, which is what makes the cross-fade in seamless.
			var contact := Tuning.action_contact_time(Tuning.Action.MARK_AGGRESSIVE)
			clip.use_custom_timeline = true
			clip.start_offset = contact
			clip.timeline_length = _player.get_animation(variant).length - contact
			clip.stretch_time_scale = false
		machine.add_node(variant, clip, Vector2(860.0, 40.0 + 110.0 * row))
		row += 1
		machine.add_transition(LOCOMOTION_STATE, variant,
			_transition(ACTION_BLEND_IN,
				AnimationNodeStateMachineTransition.SWITCH_MODE_IMMEDIATE,
				AnimationNodeStateMachineTransition.ADVANCE_MODE_ENABLED))
		machine.add_transition(variant, LOCOMOTION_STATE,
			_transition(ACTION_BLEND_OUT,
				AnimationNodeStateMachineTransition.SWITCH_MODE_AT_END,
				AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO))
	if _player.has_animation(&"mark_aggressive_miss"):
		machine.add_transition(ACTION_STATES[Tuning.Action.MARK_AGGRESSIVE], &"mark_aggressive_miss",
			_transition(MARK_MISS_BLEND,
				AnimationNodeStateMachineTransition.SWITCH_MODE_IMMEDIATE,
				AnimationNodeStateMachineTransition.ADVANCE_MODE_ENABLED))

	# Ragdoll get-ups: the source clip from its lying point on (the same
	# custom-timeline trick as mark_aggressive_miss), entered with
	# play_getup() and leaving to locomotion when it ends. Imported rigs
	# only — they're the only ones that ragdoll.
	var rig := _rig as HumanoidRig
	for state: StringName in GETUP_STATES:
		var source: StringName = state if _player.has_animation(state) else GETUP_STATES[state]
		if rig == null or not rig.is_imported() or not _player.has_animation(source):
			continue
		var info := _getup_point(_player.get_animation(source), GETUP_FROM_START.has(state))
		if info.is_empty() or float(info.remaining) <= 0.0:
			continue
		_getups[state] = info
		var clip := AnimationNodeAnimation.new()
		clip.animation = source
		clip.use_custom_timeline = true
		clip.start_offset = info.time
		clip.timeline_length = info.remaining
		clip.stretch_time_scale = false
		machine.add_node(state, clip, Vector2(1160.0, 40.0 + 110.0 * row))
		row += 1
		machine.add_transition(state, LOCOMOTION_STATE,
			_transition(ACTION_BLEND_OUT,
				AnimationNodeStateMachineTransition.SWITCH_MODE_AT_END,
				AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO))
	return machine


## A hold-up clip with the stepping legs over it — see "Wrestle".
func _build_wrestle_state(clip: AnimationNodeAnimation) -> AnimationNodeBlendTree:
	var tree := AnimationNodeBlendTree.new()
	tree.add_node(WRESTLE_CLIP_NODE, clip, Vector2(0.0, 0.0))
	tree.add_node(GAIT_NODE, _build_blend_space(), Vector2(0.0, 160.0))
	tree.add_node(STRIDE_NODE, AnimationNodeTimeScale.new(), Vector2(260.0, 160.0))
	tree.connect_node(STRIDE_NODE, 0, GAIT_NODE)
	var layer := AnimationNodeBlend2.new()
	layer.filter_enabled = true
	for bone: StringName in WRESTLE_LEG_BONES:
		layer.set_filter_path(NodePath("Skeleton3D:" + String(bone)), true)
	tree.add_node(WRESTLE_LEGS_NODE, layer, Vector2(520.0, 0.0))
	tree.connect_node(WRESTLE_LEGS_NODE, 0, WRESTLE_CLIP_NODE)
	tree.connect_node(WRESTLE_LEGS_NODE, 1, STRIDE_NODE)
	tree.connect_node(&"output", 0, WRESTLE_LEGS_NODE)
	return tree


## The blend space through the stride TimeScale — see "Stride matching".
func _build_locomotion() -> AnimationNodeBlendTree:
	var tree := AnimationNodeBlendTree.new()
	tree.add_node(GAIT_NODE, _build_blend_space(), Vector2(0.0, 0.0))
	tree.add_node(STRIDE_NODE, AnimationNodeTimeScale.new(), Vector2(260.0, 0.0))
	tree.connect_node(STRIDE_NODE, 0, GAIT_NODE)
	if not _carry_layer:
		tree.connect_node(&"output", 0, STRIDE_NODE)
		return tree
	# See "Ball carry": the carry pose over the arms only, faded by drive().
	var pose := AnimationNodeAnimation.new()
	pose.animation = CARRY_CLIP
	tree.add_node(CARRY_POSE_NODE, pose, Vector2(260.0, 160.0))
	var layer := AnimationNodeBlend2.new()
	layer.filter_enabled = true
	for bone: StringName in CARRY_BONES:
		layer.set_filter_path(NodePath("Skeleton3D:" + String(bone)), true)
	tree.add_node(CARRY_NODE, layer, Vector2(520.0, 0.0))
	tree.connect_node(CARRY_NODE, 0, STRIDE_NODE)
	tree.connect_node(CARRY_NODE, 1, CARRY_POSE_NODE)
	tree.connect_node(&"output", 0, CARRY_NODE)
	return tree


static func _is_side_clip(clip: StringName) -> bool:
	for entry: Array in SIDE_CLIPS:
		if entry[0] == clip:
			return true
	return false


func _build_blend_space() -> AnimationNodeBlendSpace2D:
	var space := AnimationNodeBlendSpace2D.new()
	space.min_space = Vector2(-1.0, -1.0)
	space.max_space = Vector2(1.0, 1.0)
	space.snap = Vector2(0.05, 0.05)
	space.blend_mode = AnimationNodeBlendSpace2D.BLEND_MODE_INTERPOLATED
	space.auto_triangles = true
	# Keeps every clip's clock running while its weight is zero, so a clip
	# blending back in is still where the others are. That's all it does: it
	# doesn't match phases across clips of different lengths, which is why
	# the stepping clips are rebuilt to one length and one start first (see
	# "Gait phase lock"). Without it a clip would pause at weight zero and
	# come back out of step.
	space.sync = true
	space.x_label = "strafe"
	space.y_label = "forward"
	for point: Array in BLEND_POINTS:
		if _side_gaits and _is_side_clip(point[1] as StringName):
			continue
		var clip := AnimationNodeAnimation.new()
		clip.animation = point[1] as StringName
		space.add_blend_point(clip, point[0] as Vector2)
	if _side_gaits:
		# See "Back and side gaits": the clips sit at their own speed...
		for i in SIDE_CLIPS.size():
			var clip := AnimationNodeAnimation.new()
			clip.animation = SIDE_CLIPS[i][0] as StringName
			space.add_blend_point(clip, _side_points[i])
		# ...and again out to the top speed, so a point past an anchor is
		# between two copies of one clip instead of projected onto the nearest
		# edge of the hull (which at 4.2 m/s sideways was a sprint diagonal).
		for i in SIDE_CLIPS.size():
			var again := AnimationNodeAnimation.new()
			again.animation = SIDE_CLIPS[i][0] as StringName
			space.add_blend_point(again, _side_points[i].normalized() * Tuning.LOCO_SIDE_HULL)
	if _player.has_animation(WALK_CLIP):
		var walk := AnimationNodeAnimation.new()
		walk.animation = WALK_CLIP
		space.add_blend_point(walk, Vector2(0.0, WALK_BLEND))
	return space


func _transition(xfade: float, switch_mode: int,
		advance_mode: int) -> AnimationNodeStateMachineTransition:
	var transition := AnimationNodeStateMachineTransition.new()
	transition.xfade_time = xfade
	transition.switch_mode = switch_mode
	transition.advance_mode = advance_mode
	return transition
