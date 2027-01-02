class_name Tuning
extends RefCounted

## Every tunable number in one place.
##
## This is the direct descendant of Prototype 1's `settings.py` — the one
## file you open to change how the game feels. Prototype 1 proved that
## pattern works; the only difference here is units.
##
## UNITS: everything is SI. 1 Godot unit = 1 metre, 1 kg, 1 second.
## Prototype 1 ran on abstract "logical units" on a 166x88 grid; where a
## number here descends from one of its constants, the P1 name is cited.
## See docs/RULES_REFERENCE.md for the full translation table.
##
## AXES: the ground plane is XZ. +X is the direction the home team attacks
## (goal at +X), Z is wing-to-wing, +Y is up. Godot's -Z-is-forward
## convention applies to node local space as usual.


# ── Shared vocabulary ────────────────────────────────────────────────
# These live here, alongside the tunables, for the same reason Prototype
# 1's settings.py held colours and geometry and rule constants together:
# it is the one module everything else is allowed to depend on, so it is
# the only place a shared type can sit without creating a cycle.

enum Team { HOME, AWAY, NONE }

## Append new actions on the end: the ints stay stable for save data and
## AnimationTree state names (ACTION_DURATION / ACTION_CONTACT are keyed by this
## enum). Most clips below are cosmetic: the outcome (ball spilled, mark taken)
## is resolved before they start.
##
## MARK_SAFE_MISS / MARK_RUNNING_MISS: the reaction to a timing-graded mark that
## fails outside its window, a distinct clip, not a new resolution path.
## MARK_AGGRESSIVE has no _MISS twin: its catch resolves mid-clip and a state
## can't be forked mid-play without a pop, so its miss is feedback-only (rumble,
## SFX, ring). On a rig with MarkVariants, PlayerAnimation cross-fades a missed
## leap into mark_aggressive_miss at the contact instant (animation layer only).
## TACKLED: the fall/recover for anyone knocked flat (PlayerController.
## _knockdown): a Lunge connect, or a whiffed bump landing on the bumper. Falls
## forward, in the direction of travel (_fall_toward()).
## TACKLE_GRAB / TACKLE_HELD: a Slide connect read as a wrap-up hold, both
## standing: the tackler's beat and the target's reaction (ball stripped, not
## knocked down). Lunge's target still falls with TACKLED, so the two tackle
## types read differently.
## TACKLE_TAKEDOWN: the tackler's beat on a Lunge connect, a cosmetic crouch
## driving the target down (no stun, not a second knockdown; see
## _try_lunge_tackle).
## SMOTHERED: the recoil for a blocked kick (_get_smothered); not a knockdown,
## so it skips _knockdown().
## SMOTHER_DIVE: the smotherer's committed dive at the kicker's feet
## (_update_smother). Plays whether or not it connects: the dive is the
## animation, the block is the separate game effect.
## KNOCKED_BACK: a clean Bump connect: straight down onto the back, still facing
## where they were. Mirrors TACKLED's pose data but skips _fall_toward()'s
## facing snap (_knockdown's snap_facing).
## TACKLE_SLING: the tackler's beat on a Slide that knocks the carrier over
## (_slide_connect): wrap at the chest, twist and drive down to the left, then
## rise; the carrier's ragdoll is pushed the way the swing throws.
## MARK_SAFE_DIVE: an A mark's full-stretch dive for a ball just out of reach
## (_maybe_safe_mark_dive); the catch is graded mid-clip across its contact, like
## MARK_AGGRESSIVE's leap. MARK_SAFE_KNEE: an A mark taken and secured on one
## knee when the man is open (_should_kneel_secure); cosmetic once the catch is
## decided, like MARK_SAFE.
enum Action { NONE, KICK, HANDBALL, BOUNCE, MARK_SAFE, MARK_RUNNING, MARK_AGGRESSIVE, HIT_OUT,
	MARK_SAFE_MISS, MARK_RUNNING_MISS, TACKLED, TACKLE_GRAB, SMOTHERED, SMOTHER_DIVE,
	TACKLE_HELD, TACKLE_TAKEDOWN, KNOCKED_BACK, TACKLE_SLING, MARK_SAFE_DIVE, MARK_SAFE_KNEE }


# ── Ground geometry (metres) ─────────────────────────────────────────
# A real Aussie Rules oval varies ground to ground; 165 x 135 is a mid-size
# ground (the MCG is ~160 x 141). Prototype 1's 166 x 88 grid was a
# 16:9-framing compromise for its fixed diorama camera, not a real
# aspect ratio — a 3D camera has no such constraint, so the oval is
# correctly proportioned here.
const FIELD_LENGTH := 165.0            # goal to goal, along X
const FIELD_WIDTH := 135.0             # wing to wing, along Z
const FIELD_HALF_LENGTH := FIELD_LENGTH * 0.5
const FIELD_HALF_WIDTH := FIELD_WIDTH * 0.5

const GOAL_POST_SEPARATION := 6.4      # Aussie Rules: 6.4m between the goal posts
const BEHIND_POST_OFFSET := 6.4        # and 6.4m again out to each behind post
const GOAL_POST_HEIGHT := 10.0         # Aussie Rules minimum is 6m; Aussie Rules-level grounds use ~10m
const BEHIND_POST_HEIGHT := 6.0        # Aussie Rules minimum is 3m
const GOAL_SQUARE_DEPTH := 9.0
const CENTRE_SQUARE_SIZE := 50.0
# The centre-square law (docs/RULES_REFERENCE.md section 3): from the moment the
# teams are set for a centre bounce until the umpire throws the ball up, only the
# four on-ballers a side (roster indices 0 to 3: the ruck, the centre and the two
# rovers, who stand on the ring or in the contest) may be inside the square;
# everyone else stays outside its line. The AI holds the slot it was placed on
# (AIBrain.centre_hold) and FullGame puts back a body that gets inside anyway
# (the human's walk, a shove). Playtest 2026-12-15: "the other players on the
# field should not go inside the LARGE centre square until the ball is thrown
# up". false is the old behaviour: placed outside, then free to go.
const CENTRE_SQUARE_CLOSED := true
const CENTRE_SQUARE_ON_BALLERS := 4
const CENTRE_CIRCLE_OUTER := 5.0       # 10m diameter
const CENTRE_CIRCLE_INNER := 1.5       # 3m diameter
# The 50m arc. P1's SCORING_ARC_RADIUS was 40 in its compressed units and
# its own comment calls it "the 50m arc" — 50 is the real rule.
const SCORING_ARC_RADIUS := 50.0
const LINE_WIDTH := 0.1


# ── Player locomotion ────────────────────────────────────────────────
# Real Aussie Rules running speeds. An elite midfielder tops out around 8.5-9 m/s
# over a short burst and cruises at 4-5. Prototype 1's PLAYER_SPEED (28
# logical units/s on a 166-unit field) was an arcade abstraction; a 3D
# game in real metres has to use real numbers or nothing else reads right.
const WALK_SPEED := 1.8
const JOG_SPEED := 4.8
const SPRINT_SPEED := 8.4

# Gait thresholds the three named speeds sit at, so a controller's analog
# stick magnitude (and the keyboard's three-tier equivalent) maps onto
# them. See Tuning.speed_for_gait and InputManager.get_gait.
const GAIT_WALK := 0.35
const GAIT_JOG := 0.70

# Acceleration is what makes a body read as having mass. A human sustains
# roughly 3-4 m/s^2 to top speed; braking is always quicker than getting
# going. These are deliberately a shade brisker than reality so a
# controller still feels responsive.
#
# Fundamentals-pass retune: ACCELERATION nudged up from 9.0 — the model
# itself (real momentum, not instant-start/instant-stop) is staying, per
# design doc §5 and every contest in this file leaning on it, but the brief
# was "more responsive, forgiving" within that model, not a redesign. A
# slightly punchier get-going without touching BRAKING (already the
# quicker of the two, correctly) is the smallest lever toward that.
const ACCELERATION := 10.5             # m/s^2 speeding up
const BRAKING := 14.0                  # m/s^2 slowing down
const AIR_ACCELERATION := 2.0          # m/s^2 while airborne (very little authority)
## Off the ground the run keeps its speed and only bends toward the stick at
## AIR_ACCELERATION (PlayerController._update_airborne_locomotion). Was full
## ground steering in the air: the hover/helicopter the playtest saw on a mark
## leap. The delay keeps a one-frame floor flicker on a ramp from counting.
static var AIR_BALLISTIC := true   # a static var only so air_steer_check can flip it
const AIR_BALLISTIC_DELAY := 0.08   # s off the ground before it applies (unplaytested feel guess)

# Turn rate falls off with speed — this is the single biggest contributor
# to "weight". At a standstill you pivot on the spot; at a full sprint you
# describe an arc. Turn radius = speed / turn_rate, so SPRINT here gives
# 8.4 / 3.32 rad/s ~= 2.5m (was ~3.0m at the old 160 deg/s) — a touch
# tighter/quicker to recover from without losing the commitment a sprint
# is supposed to carry.
const TURN_RATE_STANDING := 900.0      # deg/s at zero speed
const TURN_RATE_SPRINT := 190.0        # deg/s at SPRINT_SPEED

# How much a change of direction costs you in speed. Running back against
# your own momentum drives target speed toward REVERSE_SPEED_SCALE, so you
# brake, and braking raises your turn rate, so you plant and swing round.
# Two coupled rules, one emergent plant-and-pivot — no special case.
#
# Fundamentals-pass retune: was 0.0 — a dead-stop on any reversal, which is
# the single biggest thing that read as "unresponsive" rather than "has
# weight". Raised off zero so a hard reversal still costs real speed (this
# is still meant to hurt enough that backpedal/plant-and-pivot stay the
# genuinely better techniques for reading the play, not a free direction
# change) without fully arresting momentum first.
const REVERSE_SPEED_SCALE := 0.18      # target speed multiplier at 180 deg off heading

# Below this speed there is no momentum worth fighting, so the heading
# snaps straight to intent and you simply turn on the spot.
const PIVOT_SPEED_THRESHOLD := 0.4     # m/s

# Below this speed, horizontal velocity is treated as exactly zero rather
# than real motion — see the comment at the top of _update_locomotion().
# Sub-cm/s residue is collision-response noise, not intent; letting it
# through made a standing-still player's animation blend visibly twitch.
const LOCOMOTION_VELOCITY_DEADZONE := 0.03   # m/s

# Backpedal (design brief: "backpedal-to-turn transitions for defenders
# reading the play"). Distinct from the plant-and-pivot above, which is
# what a full-speed sprint reversal already gets from the
# REVERSE_SPEED_SCALE/turn-rate coupling — this is the other technique:
# reading the play from a standstill or a jog, eyes (facing) locked on
# whatever they were already on while the feet answer the stick directly
# at a capped shuffle speed. See PlayerController._update_locomotion/
# _update_facing.
#
# Gated on wish-direction-vs-*facing* (not heading) so it only engages
# when the input is genuinely behind where the body is looking, and only
# from a modest starting speed — a player already sprinting who reverses
# gets the existing plant-and-pivot instead, a faster, more committed
# move for a different moment (chasing/leading) than this one (holding a
# defensive cushion).
const BACKPEDAL_ENTER_DOT := -0.25     # facing . wish_dir at/below this enters backpedal
const BACKPEDAL_EXIT_DOT := 0.15       # facing . wish_dir at/above this exits + arms a turn burst
const BACKPEDAL_ENTRY_SPEED_MARGIN := 0.5   # m/s above JOG_SPEED still allowed to enter
const BACKPEDAL_SPEED := 3.0           # m/s, capped backward shuffle
const BACKPEDAL_ACCELERATION := 7.0    # m/s^2 — deliberate, a shade under ACCELERATION
# How long a single backpedal can run before the body gives up on holding
# its facing, turns, and just runs that way. Not a rule number — this is
# the fix for two playtest reports. First ("sometimes I look the other way
# and it gets stuck in the backpedal and I have to do a small turn forwards
# and around"): facing is frozen while backpedalling, so holding the stick
# behind you can never turn the body, and BACKPEDAL_EXIT_DOT could only be
# reached by swinging the stick back around to where the body already
# looked. Second ("still get stuck backpedalling 2-3 too many steps before
# it turns the player around"): the original 1s was too long a grace — cut
# to 0.55s (~1.6m at BACKPEDAL_SPEED). This is the "-to-turn" half of the
# design brief's own "backpedal-to-turn transitions" — a shuffle is a
# transition, not a mode you can be parked in. This constant is the
# baseline (agility 1.0); Tuning.backpedal_turnout_duration() scales it per
# player from PlayerController.agility_scale — a nimbler player turns out
# sooner, down to BACKPEDAL_TURNOUT_MIN_DURATION.
const BACKPEDAL_MAX_DURATION := 0.55   # s of continuous shuffle before turning out of it (agility 1.0)
const BACKPEDAL_TURNOUT_MIN_DURATION := 0.28   # s floor so max agility still shuffles, not snaps
# Modest turn-rate swing from agility, applied to both the plant-and-pivot
# sweep and the rig's facing rotation. Bracketed so DEFAULT agility (1.0)
# lands exactly on the tuned turn rates — only off-default stats move it.
const AGILITY_TURN_RATE_MIN_MULT := 0.85
const AGILITY_TURN_RATE_MAX_MULT := 1.25

# The moment a backpedal resolves into a real direction (design brief:
# "acceleration bursts when starting a lead or chase") — heading is
# already aligned (backpedal tracks wish_dir directly, no turn-rate sweep
# to catch up on), so the burst is purely an accel spike driving off the
# plant, not a turn-rate change.
const TURN_BURST_DURATION := 0.22      # s
const TURN_BURST_ACCEL_MULT := 1.8

# The rig's facing turns faster than the velocity heading does, so the
# body leads the change of direction and the velocity lags behind it.
# That lag is what feeds the blend space's strafe axis (see
# player_animation.gd) — a hard turn genuinely blends lateral animation
# instead of the model just snapping round.
const FACING_TURN_RATE := 720.0        # deg/s

const GRAVITY := 9.80665               # m/s^2

## How far below the ground the ball has to fall before a mode's own
## out-of-bounds safety net gives up on it and resets it, rather than
## leaving it to fall forever. Was three independent copies of the same
## number (scripts/main.gd, kick_to_kick.gd, full_game.gd) — single-sourced
## here since none of them mean anything different by it.
const BALL_LOST_BELOW := -5.0          # m

# Force the player imparts to loose rigid bodies it walks into, as a
# multiple of the ball's mass. Running through a ball should shift it.
const PLAYER_PUSH_FORCE := 4.5


# ── Ball (RigidBody3D) ───────────────────────────────────────────────
# A match Sherrin: 450-500 g, 720-730mm longitudinal circumference,
# 545-555mm transverse. That works out to a prolate spheroid with a
# 0.14m semi-major and 0.0875m semi-minor axis.
const BALL_MASS := 0.475               # kg
const BALL_SEMI_MAJOR := 0.14          # m, along the ball's local Z
const BALL_SEMI_MINOR := 0.0875        # m
const BALL_FRICTION := 0.65            # on grass
# Restitution off turf. P1 faked this with a cosmetic two-hop height
# offset that never touched the ball's real position; here it is real.
# Rulebook §8: a ball landing from a kick should sit up livelier than it
# did — raised from 0.45. Not a rule number, a feel target, and it is the
# one value both halves of §8 run through: the manual bounce below rebounds
# off this same restitution, so the two were raised together.
const BALL_BOUNCE := 0.55
const BALL_ANGULAR_DAMP := 0.35        # spin bleeds off
const BALL_LINEAR_DAMP := 0.0          # air resistance is modelled properly below

# Quadratic air drag: F = -0.5 * rho * Cd * A * |v| * v, collapsed into
# one coefficient. rho=1.225, Cd~=0.2 for a spheroid, A = pi * 0.0875^2.
# At 25 m/s that is ~1.8 N on a 0.475 kg ball — about 3.9 m/s^2, which is
# exactly the order of magnitude that gives a kick its real arc shape
# (steeper on the way down than on the way up).
const BALL_DRAG_COEFF := 0.00294

# Magnus force from spin, F = MAGNUS * (omega x v). Small, but it is what
# makes a torpedo hold a line and a badly struck ball fade off it.
const BALL_MAGNUS_COEFF := 0.00022
# Sidespin (6Z, snap and banana kicks): the vertical part of the spin gets
# its own, larger coefficient, and only while the ball is in a kick's
# flight (Ball.is_kick_flight). BALL_MAGNUS_COEFF above was set for the
# punt's end-over-end backspin, where a big lift would float every kick;
# at that size a sidespun kick bent a few tens of centimetres, nothing like
# a real snap. 0.001 at 50 rad/s and 22 m/s is about 2.3 m/s^2 sideways:
# a 30-40 m banana bends a few metres. Unplaytested feel guess.
const BALL_SIDESPIN_MAGNUS_COEFF := 0.0010

const BALL_SLEEP_SPEED := 0.12         # m/s below which a resting ball is allowed to sleep


# ── Disposal ─────────────────────────────────────────────────────────
# Launch speeds, not distances — the ball's flight is simulated, so range
# is an outcome rather than an input. Numerically simulated against the
# actual drag+gravity model (matching KickTrajectory's own stepping),
# not hand-estimated: 24 m/s at 40 degrees carries ~46m in the air
# standing, ~55m kicking on the run, which lands the *total* travelled
# distance (including bounce/roll-out) around 60-70m once it's down —
# a real long Aussie Rules punt, not a 100m bomb. The first tuned value (30 m/s)
# measured out to ~65m flight / ~100m+ total once roll-out was included,
# confirmed too far by playtesting.
# (P1: KICK_MAX_RANGE = 88 logical units, BALL_FLIGHT_SPEED = 95 — both
# scripted-flight parameters with no physical meaning here.)
const KICK_CHARGE_TIME := 0.85         # seconds held to reach full power
const KICK_MIN_SPEED := 13.0           # m/s, a tapped stab pass
const KICK_MAX_SPEED := 24.0           # m/s, a full-blooded drop punt
const KICK_MIN_ANGLE := 22.0           # deg elevation at zero charge (flat, fast)
const KICK_MAX_ANGLE := 40.0           # deg elevation at full charge (long, high)
const KICK_BACKSPIN := 26.0            # rad/s end-over-end, the drop punt signature

const HANDBALL_SPEED := 15.0           # m/s (P1: HANDBALL_RANGE = 34 units)
const HANDBALL_ANGLE := 9.0            # deg elevation — flat and fast
const HANDBALL_SPIN := 4.0             # rad/s
# Power from how long X is held (playtest 2027-01-02: "a full longer press is a
# far handball, a quick tap is for shorter handball"). The ball leaves on the
# release, or by itself at HANDBALL_FULL_TIME. HANDBALL_SPEED / ANGLE above
# stay what every brain that doesn't charge throws (the AI). Unplaytested feel
# guesses; false = the old single handball on the press.
const HANDBALL_CHARGE_ENABLED := true
const HANDBALL_TAP_TIME := 0.12        # s: let go inside this is the shortest handball
const HANDBALL_FULL_TIME := 0.55       # s held for the longest one
const HANDBALL_SPEED_SHORT := 10.5     # m/s, about 6 m
const HANDBALL_SPEED_LONG := 19.5      # m/s, about 20 m
const HANDBALL_ANGLE_SHORT := 8.0      # deg
const HANDBALL_ANGLE_LONG := 13.0
# Who the assist picks while charging: the teammate in the cone nearest this
# distance for the power held, and nobody if the best is further from it than
# HANDBALL_ASSIST_SLACK (a long hold is not dragged onto a man at your elbow).
const HANDBALL_RANGE_SHORT := 5.0      # m
const HANDBALL_RANGE_LONG := 19.0
const HANDBALL_ASSIST_SLACK := 7.0

# Rulebook §8: the manual bounce should come back up higher than it did.
# Cranking this 8 -> 17 across playtests never fixed the ball coming up
# into the body, because the spheroid hull striking the turf nose-first
# scrubbed the rebound to near-dead at random (headless _scratch_bounce:
# apex ~0.5-0.9 m, sometimes basically zero, regardless of speed). The
# rebound is now scripted for a bounce flight only (BOUNCE_REBOUND_* below,
# Ball._physics_process), so this just carries the ball down and forward;
# the height comes from that.
const BOUNCE_SPEED := 11.0             # m/s driving the ball into the turf
# Down, but far enough ahead that a running player runs onto the rebound.
# Eased -52 -> -40: a glancing strike keeps more speed through the contact
# so the ball skips forward rather than stalling; the scripted rebound
# supplies the height regardless of what the hull does.
const BOUNCE_ANGLE := -40.0            # deg

# The manual bounce's rebound off the turf is scripted (Ball._physics_
# process), not left to the erratic hull: the first time a bounce flight
# comes back down through BOUNCE_REBOUND_HEIGHT still falling, its vertical
# speed is set to BOUNCE_REBOUND_UP_SPEED and its horizontal is scaled by
# BOUNCE_REBOUND_KEEP (the turf takes a cut of the forward speed, the way
# a real bounce does -- without it the ball sailed ~10 m downfield and
# outran the bouncer). ~1.2 m apex before drag: hands height on the run,
# not the shins, and slow enough forward that a sprinting carrier runs
# onto it. The trigger sits just above the ~0.22 m airborne threshold
# (BALL_SEMI_MINOR * 2.5) so a ball that has effectively landed can't set
# off a phantom hop. Only a BOUNCE disposal arms it (Ball.launch's
# is_bounce arg); a kick / handball / hit-out bounces off the hull as
# before.
const BOUNCE_REBOUND_HEIGHT := 0.30    # m, on the way down
# Raised 4.2 -> 5.2 (apex ~1.2 m -> ~1.7 m): see "Bouncing at pace" below.
const BOUNCE_REBOUND_UP_SPEED := 5.2   # m/s clean vertical rebound, unplaytested feel guess
# The forward speed when the bouncer can't be read (gone, or not a body):
# KEEP of the strike's horizontal speed, capped at MAX_AHEAD. A live
# bouncer's rebound follows their own pace instead (BOUNCE_REBOUND_MATCH).
const BOUNCE_REBOUND_KEEP := 0.55      # fraction of horizontal speed kept
# Hard ceiling on the rebound's forward speed after KEEP, applied on top:
# without it a sprint's momentum transfer put the ball far enough ahead to
# overrun the bouncer. Trimmed 4.5 -> 3.8 across two rounds of playtest
# feedback ("a little too far in front when sprinting", then "decrease it a
# little more") — lands the ball a short, consistent step in front at any
# run speed.
const BOUNCE_REBOUND_MAX_AHEAD := 3.8  # m/s

# Bouncing at pace. Playtest (2026-10-27): "bounce can be improved, make it
# come up higher, because the running player has to go into a jog ... the
# ball hits their legs when they run and bounce." Measured headless at an
# 11 m/s sprint, there were two causes. The BOUNCE action cut target
# speed to ACTION_SPEED_SCALE (0.4), which is the jog. And GATHER_COOLDOWN
# kept the bouncer off it for 0.45 s after release, so a runner still at
# pace reached the 3.8 m/s rebound while it was thigh-high (0.84 m),
# ran into it and knocked it sideways, dropping to 2 m/s. AFL players
# bounce at full stride. Now:
# * the bounce keeps BOUNCE_SPEED_SCALE of pace;
# * the rebound's forward speed is MATCH of the bouncer's own speed
#   along the bounce, plus LEAD, so it rises while they close on it
#   gently at any pace, instead of a sprinter overrunning a fixed 3.8;
# * the bouncer's own capsule ignores the ball for BOUNCE_RELEASE_GRACE
#   (Ball.launch), so their legs can't kick it;
# * the bouncer takes it back the moment it's up to
#   BOUNCE_REGATHER_HEIGHT on the way up (or once it starts falling, if it
#   never gets there), with no GATHER_COOLDOWN. Before that, their own
#   bounce isn't theirs to take: it has to hit the turf first.
# Unplaytested feel guesses.
const BOUNCE_SPEED_SCALE := 0.9
const BOUNCE_REBOUND_MATCH := 0.8
const BOUNCE_REBOUND_LEAD := 0.6       # m/s
const BOUNCE_RELEASE_GRACE := 0.9      # s
const BOUNCE_REGATHER_HEIGHT := 1.15   # m, just above the carry point (~1.05)

# A kick on the run goes further than the same kick standing still.
# Fraction of the player's horizontal velocity added to the ball.
const DISPOSAL_MOMENTUM_TRANSFER := 0.55

# You plant to kick. Fraction of target speed available mid-action.
const ACTION_SPEED_SCALE := 0.4

# LT kick stance (design brief's CONTROLS section): an ADS analogue, not a
# full plant — you can still move and reposition while aiming, just not at
# full pace. Deliberately less restrictive than ACTION_SPEED_SCALE, which
# is the actual kicking-motion lock that follows it.
const KICK_STANCE_SPEED_SCALE := 0.55

# deg/s the right stick/mouse swings the kick aim while in stance — a
# separate dial from CAM_YAW_SPEED, deliberately slower than camera-look
# (180) for precision control once actually aiming. Dropped from the
# first pass's 180 after playtesting read it as too twitchy to line up a
# kick with — P1's equivalent (a velocity-driven aim cursor, not a raw
# yaw rate) had the same "controlled, not snappy" quality; this is the
# simplest lever toward that without porting its cursor/projection system
# wholesale.
const KICK_AIM_YAW_SPEED := 100.0

# RT tapped without ever holding LT first — a hip-fired kick: whatever
# the body's facing, fixed middling power (there was no stance to charge
# through), extra random spread on top of KICK_ACCURACY_MAX_SPREAD_DEG's
# skill-based scatter. P1 itself has no hip-fire (every kick there goes
# through its aim-cursor pipeline) — this pairing is this project's own
# addition, modelled on ADS-vs-hip-fire in a shooter per the design
# brief's own CONTROLS section framing.
const KICK_HIP_FIRE_CHARGE := 0.55
const KICK_HIP_FIRE_SPREAD_DEG := 20.0

## Aiming at goal (2026-12-22: "if my player is facing up or down, side-on to
## goals, and I aim and hold the right stick toward goals it should kick around
## the body more ... better accuracy based on my aiming"). A human's kick whose
## aim line falls between the posts, widened by KICK_GOAL_AIM_MARGIN m each side
## at the goal line, is a deliberate shot, so its aim is drawn toward the centre
## of the goal by KICK_GOAL_AIM_PULL (KICK_GOAL_AIM_PULL_SIDE_ON when the body is
## square to the aim: the harder the stick had to work to swing it round, the more
## it is rewarded) and the random error from kick_accuracy is cut to
## KICK_GOAL_SPREAD_SCALE. The pull is in the aim itself, so the aiming line
## shows it. Set the wide aim outside the margin and nothing changes: a snap at
## the far post, a pass, a hip-fire. false = off. Unplaytested feel guesses.
const KICK_GOAL_AIM_ASSIST := true
const KICK_GOAL_AIM_MARGIN := 1.6            # m past each post
const KICK_GOAL_AIM_PULL := 0.45
const KICK_GOAL_AIM_PULL_SIDE_ON := 0.75
const KICK_GOAL_SPREAD_SCALE := 0.45
const KICK_GOAL_AIM_MIN_DISTANCE := 8.0      # m from the goal line

# Soft pull toward a nearby teammate while aiming — not a lock-on, a
# per-frame blend, same shape as P1's apply_aim_assist/AIM_ASSIST_STRENGTH
# (ported directly: the formula is a dimensionless k=min(1,STRENGTH*dt)
# blend fraction, so the same constant works whether what's being blended
# is P1's 2D screen cursor or this project's 1D aim yaw). CONE/RANGE have
# no P1 equivalent to port — P1's version worked in screen-space pixels
# around a 2D cursor, which doesn't translate to a world-space yaw system,
# so these are this project's own first pass at the same idea.
const KICK_AIM_ASSIST_STRENGTH := 6.0
const KICK_AIM_ASSIST_CONE_DEG := 18.0
const KICK_AIM_ASSIST_RANGE := 60.0

# Lead passes (2026-12-09, FIFA's lead pass). A disposal at a receiver who is
# running is aimed at where they will be when the ball gets there, not where
# they are (PassLead): the time the ball takes (the action's wind-up to the
# release plus the flight, from the real flight model) times their velocity.
# The kick assist above used to home on the receiver's current spot, so a
# runner was always passed behind. PASS_LEAD_ENABLED false brings that back
# for a side-by-side playtest, for the human's assists and the AI's passes.
# Every number here is an unplaytested feel guess.
const PASS_LEAD_ENABLED := true
const PASS_LEAD_MIN_SPEED := 2.0       # m/s: slower than this the receiver is treated as standing
const PASS_LEAD_MAX_TIME := 2.5        # s of the receiver's run that a lead will bank on
const PASS_LEAD_MAX_DISTANCE := 20.0   # m, the furthest a lead goes ahead of the receiver
# Handball assist: the handball is aimed with the left stick (body facing if
# it's neutral) at the instant of the press and can't be steered afterwards,
# so a stick that's a little off a teammate misses them. Within this cone of
# the stick the handball turns BLEND of the way onto the lead point (1 would
# be a lock-on; the rest is the stick's own error, so a deliberate pass past
# a teammate still goes past them).
const PASS_ASSIST_HANDBALL_CONE_DEG := 28.0
const PASS_ASSIST_HANDBALL_RANGE := 24.0
const PASS_ASSIST_HANDBALL_BLEND := 0.85

# Keyboard/mouse has no stick position for kick_charge_override() to read
# (that's gamepad-only), so power comes from PlayerController._update_kick_
# aim() instead: arrow up/down reads as a held rate over KICK_CHARGE_TIME,
# same pacing the old ramp and AI's ramp both already use (deliberately not
# a second, independent knob); mouse motion is a raw per-frame delta, this
# many power-fraction-per-pixel, same idea as CAM_MOUSE_SENSITIVITY but in
# 0..1 units instead of degrees since there's no angle involved here.
const KICK_MOUSE_REACH_SENSITIVITY := 0.0035
# Full-side kick aim on a gamepad (playtest 2026-10-30: "a better feel for
# the kicking aim ... take inspiration from FIFA (works well) and Madden's
# up/down"). The 3rd-person camera sits behind the kicker, Madden's view up
# the ground, where turning the line with the stick's left/right and pushing
# the reach out with up/down reads naturally, so it's unchanged. The
# full-side camera is FIFA's broadcast view, side-on, where the same turn
# rate fought the picture: the field runs left-right on screen and "aim at
# that player" meant steering a line round to them. There the right stick
# points: the kick goes the way the stick points on screen (turning to it at
# KICK_SIDE_AIM_TURN_RATE, so a flick doesn't snap it), and how far it's
# pushed is the reach, from KICK_SIDE_AIM_MIN_REACH just past the deadzone
# to full. Let go and the line stays where it was, so RT can be pressed
# with the stick back at rest. Stance starts at KICK_SIDE_AIM_START_REACH.
# Keyboard and mouse are unchanged in both cameras. Unplaytested feel guesses.
const KICK_SIDE_AIM_DEADZONE := 0.3
const KICK_SIDE_AIM_TURN_RATE := 14.0          # per s, as a blend fraction
const KICK_SIDE_AIM_MIN_REACH := 0.15
const KICK_SIDE_AIM_START_REACH := 0.5

# Action timing, keyed by Action. CONTACT is when the ball actually leaves,
# partway through the swing. Read both through action_duration() /
# action_contact_time(), never by raw key. Constants only because the clips are
# generated from them (humanoid_animations.gd); with mocap, contact becomes a
# call track and the CONTACT row goes.
#
# Why these lengths:
# HIT_OUT copies MARK_AGGRESSIVE: it is the identical jump, resolved as a palm,
#   so it peaks and lands on the same clock.
# MARK_SAFE_MISS / MARK_RUNNING_MISS: short on purpose, a whiffed reach is a
#   quick stumble-and-reset, not a settle-into-carry.
# TACKLED (1.3, contact 0.30): matches TACKLE_STUN_DURATION. Contact is where
#   the body hits the turf mid-clip, not a resolution instant (nothing fires
#   there); the clip still needs one for the shared bookkeeping. KNOCKED_BACK
#   and TACKLE_TAKEDOWN share the 1.3 so the tackler's drive-down-and-rise ends
#   with the target's fall-and-recover.
# TACKLE_GRAB / TACKLE_HELD (1.0 each): tackler and target settle together. The
#   tackler has no stun of its own but is pinned to the target for the clip
#   (TACKLE_HOLD_DISTANCE, _begin_tackle_hold). Rulebook Â§6 asks for 1-2 s held
#   and 0.55 s read as a flinch; still shorter than Lunge's 1.3 so the two
#   tackle types feel different. TACKLE_HELD_STUN_DURATION matches it.
# SMOTHERED: shorter than TACKLED (a recoil, not a fall), unstunned like the
#   mark misses.
# SMOTHER_DIVE: matches SMOTHER_DIVE_DURATION, the physical dive's own span;
#   0.55 s (from 0.4) gives the ground dive somewhere to go.
# TACKLE_SLING: 1.0 s, contact at the wrap (0.12 s): the carrier is going down
#   by the swing's peak and the tackler is upright as the carrier lands.
const ACTION_DURATION := {
	Action.NONE: 0.0,
	Action.KICK: 0.78, Action.HANDBALL: 0.45, Action.BOUNCE: 0.50,
	Action.MARK_SAFE: 0.55, Action.MARK_RUNNING: 0.40, Action.MARK_AGGRESSIVE: 0.95,
	Action.HIT_OUT: 0.95,
	Action.MARK_SAFE_MISS: 0.35, Action.MARK_RUNNING_MISS: 0.30,
	Action.TACKLED: 1.3, Action.TACKLE_GRAB: 1.0, Action.SMOTHERED: 0.45,
	Action.SMOTHER_DIVE: 0.55, Action.TACKLE_HELD: 1.0, Action.TACKLE_TAKEDOWN: 1.3,
	Action.KNOCKED_BACK: 1.3, Action.TACKLE_SLING: 1.0,
	Action.MARK_SAFE_DIVE: 0.72, Action.MARK_SAFE_KNEE: 0.85,
}
const ACTION_CONTACT := {
	Action.NONE: 0.0,
	Action.KICK: 0.42, Action.HANDBALL: 0.20, Action.BOUNCE: 0.22,
	Action.MARK_SAFE: 0.08, Action.MARK_RUNNING: 0.06, Action.MARK_AGGRESSIVE: 0.40,
	Action.HIT_OUT: 0.40,
	Action.MARK_SAFE_MISS: 0.10, Action.MARK_RUNNING_MISS: 0.10,
	Action.TACKLED: 0.30, Action.TACKLE_GRAB: 0.40, Action.SMOTHERED: 0.12,
	Action.SMOTHER_DIVE: 0.38, Action.TACKLE_HELD: 0.27, Action.TACKLE_TAKEDOWN: 0.30,
	Action.KNOCKED_BACK: 0.30, Action.TACKLE_SLING: 0.12,
	Action.MARK_SAFE_DIVE: 0.39, Action.MARK_SAFE_KNEE: 0.10,
}

# Aussie Rules rule: a player running with the ball must bounce or touch it to
# ground every 15 metres (Prototype 1's BOUNCE_INTERVAL, which matched the
# real rule). Raised to 20 here on playtest feel — the call was landing
# early. Two reasons it reads short at 15: _carry_distance accumulates
# path length, not downfield displacement, so any curve in the run counts
# against you faster than the eye expects; and a real umpire is lenient
# about the exact metre. 20 m of path ≈ 15 m of ground made good on a
# gently curving run. Deliberate deviation from the rule number, not an
# oversight.
# Playtest again ("called for running too far too soon"): at an 11 m/s
# CHARACTER sprint, 20 m of path is under two seconds of carry. 30 m.
const BOUNCE_INTERVAL := 30.0          # metres of carry between bounces

# An actual arm's reach. P1's LOOSE_BALL_GATHER_RADIUS was 4.0 units — a
# positional abstraction for "close enough", not a reach. Nudged up from
# the original 0.85 (still nowhere near P1's abstraction) after reports
# that a slightly-off pass or a bounce just outside true arm's-length was
# reading as ungatherable — a generous arm's reach, not a lunge.
const GATHER_RADIUS := 1.05            # m
# Speed at the moment of contact matters (design brief): a player running
# through a bounce or a loose ball gets a bit more reach than one standing
# over it, same idea as GROUND_PICKUP_LUNGE_PER_SPEED's deliberate reach,
# just gentler since this is the passive walk-over gather, not a button
# press. Capped well short of GROUND_PICKUP's own bonus so the two stay
# distinguishable — a deliberate reach should still out-range a passive one.
const GATHER_LUNGE_PER_SPEED := 0.04   # m of extra reach per m/s of current speed
const GATHER_LUNGE_MAX := 0.65         # m
const GATHER_MAX_BALL_SPEED := 16.0    # m/s above which the ball is going too fast to gather
const GATHER_COOLDOWN := 0.45          # s after disposal before you can regather your own kick
const RELEASE_GRACE := 0.25            # s the disposed ball ignores its own kicker


# ── Camera rig ───────────────────────────────────────────────────────
# Same focus-follow concept as Prototype 1's HeroCamera, as a real 3D
# spring arm. P1's MAIN_CAM_BACK/HEIGHT were 50/30 logical units on a
# 166-unit field — a very high, very distant diorama view. A broadcast
# third-person rig sits far closer to the player.
## Pulled in and raised from 7.5/1.35/-14 — at the old settings the rig sat
## low and far enough behind the player that Full Game's 4-a-side spread
## read as tiny, distant dots, making it hard to track teammates/passing
## lanes or judge a kick's target. Closer + higher + a touch more pitch
## gives more field awareness per frame without going all the way to
## Full-Side's broadcast distance. DISTANCE cut again 6.0 -> 4.5 on a
## "still too far" playtest note — the player now fills more of the frame;
## tune by eye alongside CAM_FOV_BASE.
const CAM_DISTANCE := 4.5              # m behind the focus point

## Settings.camera_zoom's own range — a user-adjustable multiplier on top
## of whichever mode's own baseline framing (BroadcastCamera.zoom): CHASE
## scales the spring-arm distance by 1/zoom (shorter arm = zoomed in),
## FULL_SIDE scales its FOV by 1/zoom (narrower FOV = zoomed in), so
## "zoom" means the same visual thing in both modes. Exposed first in the
## Full Game / Career pregame screens' CAMERA preview (user ask: "basic
## ways to adjust the camera settings... just start with zoom in/out").
## Widened 0.8-1.4 -> 0.5-3.0 (2026-11-24 highlights audit: "much closer and
## much further"); the steps and named presets are CameraZoom's, which every
## screen uses.
const CAM_ZOOM_MIN := 0.5
const CAM_ZOOM_MAX := 3.0
const CAM_ZOOM_DEFAULT := 1.0

## Settings.camera_angle's own range (2026-12-28, "an angle option, a higher or
## lower angle %"): how high the lens looks down from, as a multiple of each
## mode's own baseline. 1.0 is exactly the old camera. CHASE scales the pitch
## (CAM_PITCH_DEFAULT x angle: 40% is a near-level look from behind, 250% is
## a steep look down over the player's shoulder), FULL_SIDE scales the mount
## height (CAM_FULL_SIDE_HEIGHT x angle: 12 m to 50 m) and, above 100%, the pitch
## it may tip down to. The steps and names are CameraAngle's. Unplaytested feel guess.
const CAM_ANGLE_MIN := 0.4
const CAM_ANGLE_MAX := 2.5
const CAM_ANGLE_DEFAULT := 1.0
## FULL_SIDE only: the lowest angle it uses (so the lowest mount, 12 m). Below
## this the lens is inside the trees and the camera platform on every ground
## (checked on all four with camera_angle_shots.tscn), so 40% in FULL_SIDE looks
## the same as 60%. 3RD PERSON uses the whole range.
const CAM_FULL_SIDE_ANGLE_MIN := 0.6
## FULL_SIDE only: each 100% above the default lets the lens tip this many
## more degrees down before CAM_FULL_SIDE_PITCH_MAX_DOWN's backstop catches it.
const CAM_FULL_SIDE_ANGLE_PITCH_GAIN := 18.0

const CAM_FOCUS_HEIGHT := 1.6          # m up the player's body that the rig frames
const CAM_PITCH_DEFAULT := -18.0       # deg
const CAM_PITCH_MIN := -55.0
const CAM_PITCH_MAX := 22.0
const CAM_YAW_SPEED := 180.0           # deg/s at full right-stick deflection
const CAM_PITCH_SPEED := 110.0         # deg/s
const CAM_MOUSE_SENSITIVITY := 0.14    # deg per pixel of mouse motion

# Fundamentals-pass retune: FOLLOW_RATE down from 9.0 (was ~86% converged
# in a third of a second — tight enough that a fast direction change reads
# as the rig snapping rather than following) and LOOKAHEAD pulled in from
# 0.45s/3.5m — at full sprint the old value pushed the focus point nearly
# 3.5m ahead of the player, which on a plant-and-pivot flips almost
# instantly and was very likely a real chunk of the reported jarring,
# independent of the ball entirely. Both are still real, both just settle
# slower now.
const CAM_FOLLOW_RATE := 6.0           # exponential smoothing rate for the focus point
const CAM_ROTATE_RATE := 12.0          # ditto for yaw/pitch
const CAM_LOOKAHEAD_TIME := 0.30       # s of the target's velocity to lead by
const CAM_LOOKAHEAD_MAX := 2.5         # m cap on that lead

## Widened slightly alongside the closer CAM_DISTANCE above — a tighter
## distance without a wider lens would claw back the peripheral view the
## distance cut was meant to preserve, just from a different cause.
## Then narrowed 72 -> 64 with the further DISTANCE cut to 4.5: past a
## point a wide lens fighting a close rig just distorts, so some of the
## "zoom in" ask is spent on the lens, not only the arm.
const CAM_FOV_BASE := 64.0
const CAM_FOV_SPRINT_GAIN := 10.0      # deg added at SPRINT_SPEED — speed you can feel
const CAM_FOV_RATE := 5.0
const CAM_PUNCH_KICK := -6.0           # deg of transient tighten on a kick (§6)
const CAM_PUNCH_DECAY := 3.5

# The ball pulls the focus point toward itself once it is properly in
# flight, so you watch your own kick land instead of watching your
# player's back. This is §6's "follows the ball/play focus point" in its
# simplest honest form.
# Both cut after a direct "follows the ball a bit too long, and swivels
# too much right after a kick" report. MAX was 0.55 — over half the focus
# point's position could slide toward the ball, which is what read as a
# swivel the instant a kick sent the ball moving fast (the focus point,
# not the camera's own orientation, translates toward it; the apparent
# "swing" is the whole rig's vantage point shifting while the yaw itself
# stays exactly where the player was looking). RATE was 3.0 either
# direction, so recovery back to the player after the ball lands/is held
# was exactly as slow as the initial commit toward it; raised so letting
# go is snappier without also making the initial pull twitchy (still
# smoothed, just over a shorter window).
#
# Fundamentals-pass retune: cut again, same direction as that first pass —
# MAX 0.35 -> 0.25 (the ball can pull noticeably less of the focus now),
# RATE 4.5 -> 3.0 (slower to commit toward it in the first place). Still a
# real, smoothed blend, never a snap; just looser than before, per "follows
# the player and the ball with some blend/lag" rather than tracking the
# ball tightly.
const CAM_BALL_FOCUS_MAX := 0.25       # max weight the ball takes of the focus point
const CAM_BALL_FOCUS_MIN_HEIGHT := 1.6 # m, ball must be above this to pull focus
const CAM_BALL_FOCUS_RATE := 3.0
const CAM_MAX_FRAMING_DISTANCE := 45.0 # m, beyond which the ball stops pulling harder

# Two-shot conversation framing for the training-coach dialogue (see the
# Training coaches section below) — a deliberately different composition
# from the follow-cam above (a fixed side-on view of both parties rather
# than a spring arm behind one target), so it gets its own small set of
# constants rather than overloading the follow-cam's.
const CAM_DIALOGUE_DISTANCE := 3.2     # m to the side of the coach<->player line
const CAM_DIALOGUE_HEIGHT := 1.7       # m
const CAM_DIALOGUE_PITCH := -6.0       # deg
const CAM_DIALOGUE_FOV := 42.0         # deg, tighter for an intimate two-shot

# Full-Side (design brief; this project's own working title for it was
# "orthodox") — see BroadcastCamera._update_full_side(). A real broadcast
# full-ground rig: mounted outside the boundary and elevated, not hovering
# over the ball. Unlike the old top-down version this replaces, the rig's
# pivot sits at a genuinely fixed position outside the field on the Z axis
# (SIDE_OFFSET, just past Field.SURROUND_MARGIN's fence at ~76.5m) rather
# than reaching "outside" only as a side effect of enough arm-length/pitch
# tuning — "positioned outside the field" is where the rig actually lives.
# ARM stays short on purpose: HEIGHT does the elevation directly now
# (global_position.y), so the spring arm isn't being asked to carry both
# jobs the way the old fixed-pitch version needed it to.
# Several passes tried keeping the mount close (SIDE_OFFSET 35, inside
# FIELD_HALF_WIDTH's own 67.5) and reactively pulling it back only when
# play got close to it — that chased its tail (user report across several
# rounds: "tilts down and flips", then "gets under the camera" again right
# at the boundary once the reactive pullback had already eased back out).
# The actual ask was simpler: the rig should just always live outside the
# field, past Field.FENCE_OFFSET's fence at 76.5, full stop — a real
# broadcast camera doesn't wheel itself in and out, it has one mount and
# looks across from it. SIDE_OFFSET 90 clears the fence with real margin,
# so the horizontal gap to any point on the ground is never small enough
# for pitch/yaw to go near-singular in the first place — no reactive
# pullback needed any more. HEIGHT raised alongside it (11 -> 20) so the
# extra distance doesn't flatten the look-down angle into something that
# reads as eye-level pitch-side TV.
const CAM_FULL_SIDE_SIDE_OFFSET := 90.0    # m off the centreline (Z) — where the rig is mounted
const CAM_FULL_SIDE_HEIGHT := 20.0         # m elevation
const CAM_FULL_SIDE_ARM := 6.0             # m — short; position/height already do the work

# Cheap backstop only — SIDE_OFFSET/HEIGHT above are what actually keep
# the pitch sane now, this just catches anything that somehow still gets
# unreasonably steep.
const CAM_FULL_SIDE_PITCH_MAX_DOWN := 38.0 # deg
## FOV across the rig's actual current look-distance (BroadcastCamera.
## _update_full_side's zoom comment) — NEAR is about as close as play
## can realistically get to a mount that's now permanently outside the
## fence, FAR is the opposite far corner of the ground. Narrowed from an
## earlier 55/32 (user report: "zoom in general a little more as the
## baseline") — tighter throughout, not just at one extreme.
const CAM_FULL_SIDE_FOV_NEAR := 46.0
const CAM_FULL_SIDE_FOV_FAR := 26.0
const CAM_FULL_SIDE_ZOOM_NEAR_DIST := 25.0                          # m
const CAM_FULL_SIDE_ZOOM_FAR_DIST := 180.0                          # m — far corner at full width/length spread
const CAM_FULL_SIDE_FOLLOW_RATE := 2.2     # slower than CAM_FOLLOW_RATE — a deliberate pan, not a chase
## Smart framing on Full-Side (2026-11-24): the lens never goes wider than
## keeps a player this share of the frame's height at the zoom's 1.0 (scaled
## by the zoom), so the far side never shrinks play to dots, and the cap
## eases rather than snaps (it's just a narrower target for the same FOV
## lerp). 0.045 is ~49 px at 1080: about what the near-side lens already gives
## at mid-wing, double what the far corner did (~25 px). Unplaytested.
const CAM_FULL_SIDE_MIN_SUBJECT := 0.045
const CAM_FULL_SIDE_FOV_MIN := 10.0        # deg; the narrowest the cap may go
## 3rd person: the spring arm never comes closer than this, whatever the zoom
## (3.0 would put the lens 1.5 m off the player's back). Unplaytested.
const CAM_CHASE_MIN_ARM := 2.2

## The automatic 3rd-person view (2026-11-25, BroadcastCamera's header):
## all unplaytested feel guesses.
const CAM_AUTO_RETURN_DELAY := 1.6         # s after the last look before the automatic view comes back
const CAM_AUTO_BLEND_TIME := 0.8           # s for it to blend fully back in (smoothstep)
const CAM_AUTO_MIN_SPEED := 1.5            # m/s; slower than this the view holds still
const CAM_AUTO_BACKPEDAL_ANGLE := 130.0    # deg; running more than this toward the lens: hold
const CAM_AUTO_TURN_AROUND_TIME := 1.2     # s of that before the view comes round anyway
const CAM_AUTO_YAW_OMEGA := 2.0            # rad/s spring stiffness at sprint (higher = swings round faster)
const CAM_AUTO_YAW_MIN_DAMPING := 3.0      # rad/s; how quickly a swing settles when nothing pulls
const CAM_AUTO_YAW_MAX_SPEED := 80.0       # deg/s cap on the swing
const CAM_AUTO_DEAD_ZONE := 4.0            # deg of heading the view ignores
const CAM_AUTO_PITCH_RATE := 1.2           # 1/s back to CAM_PITCH_DEFAULT
const CAM_AUTO_BALL_MIN_DIST := 8.0        # m; a ball coming down nearer isn't looked toward
const CAM_AUTO_BALL_MAX_ANGLE := 100.0     # deg; nor one coming down behind the view
const CAM_AUTO_BALL_WEIGHT := 0.7          # share of the look a ball in the air takes
## 2026-12-28 playtest, "the third-person camera is choppier than the side camera":
## the rig's focus spring ran every rendered frame while the players only move on
## the 60 Hz physics tick, so on a faster display the player shivered about the
## screen (camera_judder_probe at 144 Hz: 4.8 px rms from behind him, 0.07 from the
## side mount, with 58% of frames having no tick at all). The spring now runs only on
## frames that had a physics tick, with the time those ticks covered, so the camera
## and the player step together; the view's yaw, pitch, arm and FOV stay per frame.
## False restores the per-frame spring.
const CAM_FOCUS_ON_TICK := true
const CAM_STEER_RELOCK_ANGLE := 35.0       # deg the move stick turns before it re-reads the camera
## While the move stick is steady the stick's frame follows the camera, never
## snapping: it closes the gap at CAM_STEER_FOLLOW_GAIN per second of the gap,
## between CAM_STEER_MIN_RATE (so the last few degrees still arrive) and
## CAM_STEER_CATCHUP_RATE (deg/s). Under the player's own turn cap on purpose:
## the curve is the camera's doing, so it must be gentler than a deliberate turn.
## 2026-12-28 playtest, "after the camera turns, your player keeps heading the old
## way ... the movement with left stick doesn't slowly update when the camera
## does": it used to hold the old frame outright while the automatic swing turned
## the view and for any gap over 120 degrees, so a run stayed on its old line for
## as long as the stick was held. Unplaytested feel guesses.
const CAM_STEER_CATCHUP_RATE := 55.0
const CAM_STEER_MIN_RATE := 12.0
const CAM_STEER_FOLLOW_GAIN := 1.6

## The target-seeking automatic view (2026-12-17 playtest: "in 3rd person I'm
## always turning the camera with the right stick"; BroadcastCamera's
## _auto_view_target). The player sits in line between the lens and what it
## looks at: the goal mouth he attacks while he has the ball, the ball (where
## it comes down, in the air) the rest of the time, at a walk or standing too.
## A two-stage spring: the aim eases onto the target (CAM_AUTO_TARGET_AIM_TIME)
## and the yaw follows the aim critically damped, so a 90 degree change settles
## inside 10 degrees in about 0.9 s with no overshoot and no jerk at the start.
## false = the 2026-11-25 run-heading view and its numbers above, exactly.
## All unplaytested feel guesses.
const CAM_AUTO_TARGET := true
const CAM_AUTO_TARGET_RETURN_DELAY := 0.5  # s after the last look before it comes back (was 1.6)
const CAM_AUTO_TARGET_BLEND_TIME := 0.4    # s to blend fully back in (smoothstep)
const CAM_AUTO_TARGET_OMEGA := 9.0         # rad/s yaw spring stiffness (critically damped)
const CAM_AUTO_TARGET_AIM_TIME := 0.1      # s time constant easing the aim onto a new target (no snap)
const CAM_AUTO_TARGET_MAX_SPEED := 180.0   # deg/s cap on the swing (a turnover behind: ~1.4 s, never a cut)
const CAM_AUTO_TARGET_MAX_ACCEL := 460.0   # deg/s^2 cap on how hard it starts and stops (the lens orbits ~9 m out)
const CAM_AUTO_TARGET_DEAD_ZONE := 2.0     # deg of target bearing the view ignores
const CAM_AUTO_TARGET_HOLD := 0.35         # s he must have (or have lost) the ball before the view switches target
const CAM_AUTO_TARGET_NEAR := Vector2(3.0, 7.0)  # m; target nearer than x: its bearing is ignored, by y fully used
const CAM_AUTO_LEASH := 0.06               # 1/m: yaw rate from (view x velocity).y; only ever turns toward the target
const CAM_VEL_SMOOTH_RATE := 4.0           # 1/s low-pass on the target's velocity
const CAM_FOCUS_SMOOTH_TIME := 0.22        # s, focus spring across the ground
const CAM_FOCUS_SMOOTH_TIME_Y := 0.45      # s, and up and down
const CAM_COLLISION_RADIUS := 0.25         # m, the lens's keep-out sphere
const CAM_COLLIDE_IN_RATE := 14.0          # 1/s arm in toward scenery
const CAM_COLLIDE_OUT_RATE := 2.0          # 1/s arm back out
const CAM_COLLIDE_SLACK := 0.5             # m the eased arm may run deeper than safe
## 2026-11-26, unplaytested feel guesses. A switch to a player this near
## glides on a quick spring for CAM_SWITCH_GLIDE_TIME instead of cutting.
const CAM_SWITCH_GLIDE_MAX_DIST := 30.0    # m
const CAM_SWITCH_GLIDE_TIME := 0.5         # s
const CAM_SWITCH_GLIDE_SMOOTH := 0.12      # s spring smooth time while gliding
## FULL_SIDE: the point of play's spring, and how far the ball's end of it
## leads toward a kick's drop.
const CAM_FULL_SIDE_SMOOTH_TIME := 0.45    # s
const CAM_FULL_SIDE_DROP_LEAD := 0.5       # 0 = the ball, 1 = where it comes down

# Player-switch reorient. The soft version of this (0.6s / rate 5.0, with
# position left to _update_focus()'s own lerp) was reported as not reading
# as a switch at all — the view just drifted. BroadcastCamera.switch_target()
# now snaps the focus position onto the new player outright, and these
# shorten/quicken the yaw/pitch swing behind them so the reorient still has
# a beat of motion without being a single-frame teleport.
const CAM_SWITCH_PAN_DURATION := 0.35      # s the rig eases toward the new target's facing
const CAM_SWITCH_YAW_RATE := 14.0          # brisk — a hard swing across, close to CAM_ROTATE_RATE

# Ruck contest framing on the 3rd-person (Chase) camera. While the camera's
# target is a nominated ruck contestant, the right stick aims the tap
# (PlayerBrain.hit_out_aim), so the camera stops reading it and eases at a
# constant rate to a side-on view instead of freezing wherever the user left
# it (playtest: "move with constant easing to a side angle for ruck contest
# so it isn't just paused"). Yaw 0 looks along -Z, from the same side of the
# ground the FULL_SIDE rig is mounted on (+Z), so attack runs left/right on
# screen. Unplaytested feel guesses.
const CAM_RUCK_SIDE_YAW := 0.0             # rad
const CAM_RUCK_SIDE_PITCH := -14.0         # deg — a touch flatter than CAM_PITCH_DEFAULT to see the leap
const CAM_RUCK_SIDE_EASE_RATE := 3.0       # 1/s exponential ease, gentler than CAM_SWITCH_YAW_RATE
# 1.4 -> 1.8 (playtest 2026-10-27: "move ruck contests back a little more").
const CAM_RUCK_SIDE_DISTANCE_MULT := 1.8   # × the arm length — pulled back to fit both ruckmen and the leap; unplaytested feel guess


# ── Input feel ───────────────────────────────────────────────────────
# §4's per-action deadzones and response curves. Movement wants a
# generous deadzone and a gentle curve (you are steering a body);
# camera-aim wants a tight deadzone and a sharper curve (you are pointing
# at something). The Input Map keeps its own deadzones at 0.05 so these,
# applied radially, are the ones that actually govern feel.
const MOVE_DEADZONE := 0.20
const MOVE_CURVE := 1.35               # >1 = finer control near centre
const LOOK_DEADZONE := 0.12
const LOOK_CURVE := 2.0

# Input buffering (fundamentals-pass brief: a press slightly early or late
# shouldn't be silently dropped just because the game wasn't in the exact
# right state on that one physics frame). See InputManager.
# consume_buffered_press() — a press is remembered for this long after the
# real Input edge, consumed (cleared) the instant whatever was blocking it
# actually acts on it. Short enough that a buffered press still reads as
# "that responded fast", not as input queuing up.
const INPUT_BUFFER_WINDOW := 0.12      # s
## The Aggressive mark's jump (Y) waits longer for the ball to come into
## MARK_CONTEST_RANGE (2026-12-08, playtest: the jump should feel fluent). A
## fast kick is 8-10 m out at the ideal press instant, past the 6 m gate, so
## a 0.12 s buffer let the press lapse before the gate opened and the jump
## never went. A press that is still unmet after this is dropped as before.
## Unplaytested feel guess.
const INPUT_BUFFER_WINDOW_JUMP := 0.30  # s

const RUMBLE_KICK := Vector3(0.35, 0.55, 0.18)     # (weak, strong, duration)
const RUMBLE_GATHER := Vector3(0.12, 0.0, 0.08)


# ── Match structure ──────────────────────────────────────────────────
# Full Game mode (design doc §7 priority 1). Real Aussie Rules 18-a-side. Each
# roster index maps 1:1 onto a TeamFormation slot via
# TeamFormation.ROSTER_ORDER (on-ball unit first, then back-to-forward),
# so a smaller value here still spawns a valid formation that is a strict
# prefix of the full 18 — shrinking the roster never reshuffles who
# remains. Values above 18 are unsupported: ROSTER_ORDER wraps and two
# players would double up on one slot.
const TEAM_SIZE := 18                  # players per side (real Aussie Rules)

# A real Aussie Rules quarter is 20 minutes plus time-on. 120s is a deliberately
# short default so a full 4-quarter match is playable in one sitting while
# this is being tuned by feel; QUARTERS_PER_MATCH stays at the real 4.
const QUARTER_LENGTH := 120.0          # s
const QUARTERS_PER_MATCH := 4
const QUARTER_BREAK_DURATION := 4.0    # s, paused between quarters
const SCORE_PAUSE_DURATION := 3.0      # s, paused after a goal/behind
const MATCH_END_FLASH_DURATION := 3.0  # s the "FULL TIME" scoreboard flash holds before MatchEndScreen
# Doubled from 1.0 on playtest feedback — every stoppage was snapping back
# into play too fast to read. Shared by the centre bounce, a field ball-up
# and the holding-the-ball free kick (and it is the scoreboard flash length
# for the latter two), so all of them get the same extra beat.
const CENTRE_BOUNCE_DELAY := 2.0       # s from formation-set to the bounce
# Rulebook §3: the restart after a goal specifically was reported as too
# rushed — "wait roughly 2 seconds longer than current before triggering
# the ball-up animation". That's this beat, not SCORE_PAUSE_DURATION above,
# which is the celebration/flash *before* the teams reset and is shared
# with the behind kick-in. Its own constant because CENTRE_BOUNCE_DELAY is
# also a field ball-up's delay, and a ball-up mid-play wants to stay snappy.
const GOAL_RESTART_BOUNCE_DELAY := CENTRE_BOUNCE_DELAY + 2.0   # s
const OUT_OF_BOUNDS_PAUSE_DURATION := 2.0   # s, paused for a boundary throw-in
## The ball keeps travelling after it crosses the line (unplayable, so nobody can
## gather it) rather than freezing on the spot; the throw-in or free kick then
## repositions it. false = the old hard freeze.
const OUT_OF_BOUNDS_BALL_COASTS := true

# The field umpire's throw-up itself: the beat between the players being
# set and the ball actually leaving their hands, during which the umpire
# crouches, winds up and tosses (see Umpire.throw_up). Every stoppage that
# resolves through a ruck contest waits this out on top of its own delay
# above, so a ball-up reads as being *thrown up by someone* rather than
# the ball simply appearing in the air. Playtest feedback: ball-ups ran
# too fast to see what had happened.
const BALL_UP_THROW_DURATION := 1.4     # s

# Vertical speed the umpire's toss actually leaves his hands at (see
# FullGame._release_ruck_contest). This used to borrow BOUNCE_SPEED (10 m/s
# — a figure tuned for driving a *player's* manual bounce hard into the
# turf), which threw the ball ~6.8 m into the air: a ruckman's contest jump
# is MARK_AGGRESSIVE_JUMP_SPEED (4 m/s, ~0.8 m of lift), so the ball was
# physically unreachable and had not fallen back to a contestable height
# before RUCK_CONTEST_WINDOW expired — the hit-out was unwinnable on a
# centre bounce. A gentle lob between the two ruckmen, peaking ~1 m above
# his hands, keeps the ball inside RUCK_HIT_OUT_REACH through the 0.4 s of
# jump. Verified with a scripted centre-bounce contest.
const BALL_UP_TOSS_SPEED := 5.0         # m/s of lift on the umpire's throw-up

# The ruck contestants are only nominated when the ball is released, not
# when the throw-up starts — otherwise RUCK_CONTEST_WINDOW would be
# burning down through the whole wind-up. See FullGame._begin_ruck_contest.


# ── Contests ─────────────────────────────────────────────────────────
# Tackling splits into two commitments, Slide (held tackle button — the
# original binding) and Lunge (a tap, see TACKLE_LUNGE_TAP_* below), both
# resolved by PlayerController._resolve_tackle_contact from real closing
# speed / approach angle / carrier speed at contact — never a probability
# table (design doc §5; RULES_REFERENCE.md §3 notes Prototype 1's old
# TACKLE_BREAK_CHANCE=0.45 coin-flip was deliberately dropped for exactly
# this reason). Holding-the-ball adjudication (free kick vs ball-up) is not
# modelled yet — see RULES_REFERENCE.md §4.
const TACKLE_RADIUS := 1.4             # m, more generous than GATHER_RADIUS
static var TACKLE_WRAP_ASSIST := true   # a static var only so tackle_adjacent_check can read the "before"
## The wrap assist (PlayerController._wrap_assist): a human tackler within RANGE m of
## the carrier scales the carrier's share of the hold test down (and adds SPEED m/s
## of closing speed), fading to nothing over FADE more metres
## and as the carrier's pace goes from PACE_FULL to PACE_NONE m/s. All unplaytested
## feel guesses; measured by tackle_adjacent_check.
const TACKLE_WRAP_ASSIST_SPEED := 0.0   # extra closing speed; 0 because it moved the baseline scenarios' drive (scenario_b6) and the hold relief alone fixes the playtest case
const TACKLE_WRAP_ASSIST_RANGE := 1.1
const TACKLE_WRAP_ASSIST_FADE := 0.8
const TACKLE_WRAP_ASSIST_PACE_FULL := 5.5
const TACKLE_WRAP_ASSIST_PACE_NONE := 8.0
# Raised from the original 0.5 alongside the original Action.TACKLED fall/
# recover clip (PlayerController._get_tackled, HumanoidAnimations._build_
# tackled) — 0.5s was tuned back when a tackle was a pure physics reaction
# with no animation to cover; now that a tackled player visibly goes down
# and gets back up, the "can't act" window needs to last as long as that
# clip does (ACTION_DURATION[TACKLED] below) or the player would be back on
# their feet and moving while the rig still reads as lying on the ground.
# Only used by Lunge's target now — a Slide connect uses TACKLE_HELD_STUN_
# DURATION just below instead, since playtest feedback wanted the two
# tackle types to read differently (see Action.TACKLE_HELD's own comment).
const TACKLE_STUN_DURATION := 1.3      # s the tackled player can't act
# Slide's target: standing, wrapped up, not knocked down — matches ACTION_
# DURATION[TACKLE_HELD] the same way TACKLE_STUN_DURATION matches TACKLED,
# just a shorter window since nobody's getting up off the ground here.
const TACKLE_HELD_STUN_DURATION := 1.0    # s

# Rulebook §6: "hold both players physically together" for the length of a
# Slide connect. How far apart they're pinned while the grab plays.
#
# Two 0.35m-radius capsules touch at 0.70m, and an earlier pass sat just
# outside that to avoid fighting move_and_slide. Playtest feedback was that
# at that range the two just collide and the arms wave near each other —
# the wrap never reads. An arm reaches 0.57m from the shoulder, so the
# hands have to get inside the other body's own radius for a wrap to look
# like a wrap. _begin_tackle_hold now adds a mutual collision exception for
# the duration instead, which is what lets this be closer than the capsules
# would otherwise allow, with no jitter from the two shoving each other.
const TACKLE_HOLD_DISTANCE := 0.55     # m between the two bodies' centres
const TACKLE_SPILL_SPEED := 3.0        # m/s the loose ball scatters at

# Slide tackle resolution (_resolve_tackle_contact(..., is_slide=true)):
# a low closing-speed bar and wide angle tolerance — it should connect even
# side-on or trailing, off almost any real motion toward the carrier ("higher
# takedown chance"). Its cost lives entirely in TACKLE_SLIDE_MISS_STUN_
# DURATION below, not in failing against a fast carrier.
const TACKLE_SLIDE_MIN_CLOSING_SPEED := 0.5     # m/s
const TACKLE_SLIDE_CLOSING_SPEED_SCALE := 0.05  # required closing speed added per m/s of carrier speed — shallow: even at CHARACTER_SPEED_MAX (11.0) this only asks for 1.05 m/s
const TACKLE_SLIDE_MAX_ANGLE_DEG := 160.0       # deg — wide; closing_speed is the real gate, this just excludes a carrier pulling straight away
# 2.6x PRIOR_OPPORTUNITY_GRACE (0.5s) — long enough that a whiffed slide
# can't reset within a single possession-grace window; longer than
# TACKLE_SLIDE_DIVE_COOLDOWN (1.1s) and BUMP_COOLDOWN (1.0s). Used to be the
# single costliest whiff in the kit outright; the hit-stick bump rework
# below gave BUMP_MISS_STUN_DURATION an even bigger number on purpose (a
# bigger swing deserves a bigger miss) — Slide stays the costliest *tackle*
# commitment, just no longer the costliest thing you can whiff, period.
const TACKLE_SLIDE_MISS_STUN_DURATION := 1.3    # s

# Lunge tackle (X tap, not carrying — a quick grab at a carrier within
# TACKLE_LUNGE_REACH, with a short dash if they're outside TACKLE_RADIUS;
# see TACKLE_LUNGE_REACH below). Its
# closing-speed bar starts higher than Slide's and scales up far more
# steeply with carrier speed — the concrete mechanism behind "correspondingly
# lower success chance against a strong/fast carry": at SPRINT_SPEED (8.4)
# a tackler chasing dead-straight behind a sprinting carrier nets ~0 closing
# speed and fails outright; only a genuine interception angle clears it.
const TACKLE_LUNGE_TAP_MIN_CLOSING_SPEED := 1.5    # m/s — 3x Slide's floor
const TACKLE_LUNGE_TAP_CLOSING_SPEED_SCALE := 0.35 # 7x steeper than Slide's — required closing speed hits 4.44 m/s against a SPRINT_SPEED carrier
# Was 70° ("front-on/crossing contact only") when this gate decided every
# tackle by itself. Since the model decides hold-or-break (Tuning's "Whether
# a tackle holds"), the gate only has to say the lunge reached them: a
# side-on grab now lands and the model judges it (side-on holds less often
# than square), instead of whiffing outright — playtest: the ragdoll barely
# fired in a match, where carriers mostly run across or away from you.
const TACKLE_LUNGE_TAP_MAX_ANGLE_DEG := 120.0      # deg, unplaytested feel guess
# Deliberately "minimal" (brief: stays on feet, low commitment) — on par
# with BUMP_STUN_DURATION (0.4s) as the nearest "brief overcommit, not a
# real setback" analog in this file, well under SPOIL_COOLDOWN (0.6s), and
# ~3x below TACKLE_SLIDE_MISS_STUN_DURATION so the two moves stay clearly
# separated by miss-cost.
const TACKLE_LUNGE_TAP_COOLDOWN := 0.4    # s
# The Lunge's reach (playtest, tackling coach: "standing right next to the
# player and use X, they're not being hugged"). It used to fire only at a
# carrier already inside TACKLE_RADIUS on the press frame, and judge the
# hit on the tackler's velocity after move_and_slide, which had already
# taken out everything that ran into the carrier's capsule. So a press
# against a carrier who'd stopped on you read 0 m/s closing and whiffed,
# and against one jogging in, only the ~0.1 s between 1.4 m and touching
# worked. Now a press with a carrier inside LUNGE_REACH commits: inside
# TACKLE_RADIUS it lands at once; further out it's a short dash at their
# live position, at LUNGE_SPEED or the tackler's own pace if faster, for
# up to LUNGE_DASH_DURATION. Either way the hit counts the tackler as
# driving in at least LUNGE_SPEED (PlayerController._tackle_velocity). A
# press with nobody in reach isn't spent: InputManager's buffer holds it
# for INPUT_BUFFER_WINDOW in case a carrier steps in.
const TACKLE_LUNGE_REACH := 2.2              # m, unplaytested feel guess
const TACKLE_LUNGE_SPEED := 7.0              # m/s, unplaytested feel guess
const TACKLE_LUNGE_DASH_DURATION := 0.25     # s, unplaytested feel guess
# The Lunge is the commitment tackle (playtest 2026-10-30: "X ... should
# trigger more reliably as a tackle; sometimes I'm right next to them and
# it won't trigger"). It wouldn't, silently: a carrier at arm's length who
# was running across or away from you failed the closing-speed / angle gate
# (TACKLE_LUNGE_TAP_*) and nothing played. At or inside this range the
# gate is waived — the wrap always lands, and the tackle model still
# decides whether it holds (TACKLE_LUNGE_BREAK_P), so a chase from behind
# still mostly breaks. Outside it, the dash and the gate are unchanged.
const TACKLE_LUNGE_SURE_RANGE := 1.4         # m (= TACKLE_RADIUS), unplaytested feel guess
# The Lunge's commitment (2026-12-19, the Build 9 brief: "a missed tackle
# should not result in instant control"). A whiff (the dash ran out, the
# gate failed, a juke cleared the line) only set the 0.4 s tap cooldown, and
# a broken tackle left the tackler free 0.02 s after the carrier ran off
# (tackle_style_check): the cheapest miss in the kit. With LUNGE_COMMIT (on
# a model in LUNGE_COMMIT_MODELS) a whiff throws him on past it, the bump
# miss's standing stumble on the ragdoll carrying WHIFF_CARRY of his speed,
# and he has no control for WHIFF_STUN; a broken one is stood up by the
# carrier's break (its own knock) and has no control for BROKEN_STUN. Both
# well over B's (SHOULDER_BUMP_MISS_STUN). A committed stun like these
# carries the body on, braking at COMMITTED_STUN_BRAKE (m/s^2, a stumbling
# run's friction) rather than BRAKING's pull-up: at 14 the legs stopped
# under a trunk still reacting to the break and threw it, 105 rad/s on the
# arms and down. Measured (tackle_style_check, Build 9): a whiff now leaves
# him 1.0 s without control (was 0.02), a broken one 0.7 s at 35 rad/s
# (was 0.02, 52 and down). Unplaytested feel guesses; false = the old
# cooldown only.
const LUNGE_COMMIT := true
const LUNGE_COMMIT_MODELS: Array[String] = ["9thbuild", "10thbuild"]
const TACKLE_LUNGE_WHIFF_CARRY := 0.6
const TACKLE_LUNGE_WHIFF_STUN := 1.0         # s
const TACKLE_LUNGE_BROKEN_STUN := 0.7        # s
const COMMITTED_STUN_BRAKE := 5.0            # m/s^2

# The human's tackle press (2026-12-17, playtest: "the player I control just
# doesn't tackle when I press"; scenes/dev/tackle_press_check.tscn). A B tap
# only tackled on the frames B was still held with the carrier already inside
# TACKLE_RADIUS, and its buffer was spent the frame after the press whatever the
# range, so a tap a beat early, or during a stun or another action, came to
# nothing; X kept its press for INPUT_BUFFER_WINDOW and lost it to any block
# longer than that. Now a human's B or X press is the tackler's (PlayerController
# _slide_press / _lunge_press): it waits out a block (stun, an action, a
# cooldown, a dive or dash under way) for up to TACKLE_PRESS_BLOCK_HOLD, then
# stays live for TACKLE_PRESS_BUFFER for a carrier to come into reach, and fires
# the moment both are true. Nothing about whether a tackle lands or holds
# changes, and the AI's tackling is untouched (its wants_tackle is a fresh
# decision every frame). A free kick or 50 against still only comes from the
# press itself, never from a press that waited.
## false = the old press handling, exactly (dev comparisons, or if it feels sticky).
const TACKLE_PRESS_KEEP := true
const TACKLE_PRESS_BUFFER := 0.15        # s, unplaytested feel guess
const TACKLE_PRESS_BLOCK_HOLD := 0.4     # s, unplaytested feel guess

# ── B off the ball: the contest bump ───────────────────────────────────
# Playtest 2026-10-30: "B should work more and act more like a bump in free
# movement". B on a carrier is still the Slide / Sling (README "Tackling").
# With no carrier to tackle, B on an opponent close by, while the ball is
# loose or in the air and within CONTEST_BUMP_BALL_RADIUS of them, is a
# legal bump — AFL lets a player bump or shepherd an opponent within 5 m of
# the ball, so it's never a free kick. Which bump depends on how they meet:
# - Side by side, both after the ball: a nudge. A short shoulder push off
#   the line between them (CONTEST_BUMP_NUDGE_*), the bumper taking a
#   share of it back. Nobody goes down; it's about getting there first.
# - Closing on each other (head-on, a contest): a hip-and-shoulder, the
#   hit stick's short dash at them (CONTEST_BUMP_DASH_DURATION) and its
#   connect: running onto it, they're knocked down on the ragdoll ("half
#   them"); glancing, they're knocked back. The bumper braces and stays up.
# A human's only; the AI doesn't bump off the ball.
const CONTEST_BUMP_RANGE := 2.2              # m, unplaytested feel guess
const CONTEST_BUMP_BALL_RADIUS := 5.0        # m, AFL's shepherd/bump distance
## Facing . to-opponent must clear this: a bump goes forward or sideways
## (a shoulder), not backward.
const CONTEST_BUMP_FACING_DOT := -0.2
## Closing speed along the line between them at or above which it's a
## hip-and-shoulder rather than a nudge.
const CONTEST_BUMP_HEAD_ON_SPEED := 3.0      # m/s, unplaytested feel guess
const CONTEST_BUMP_NUDGE_SPEED := 2.4        # m/s given to the opponent, unplaytested feel guess
const CONTEST_BUMP_NUDGE_STUN := 0.3         # s, unplaytested feel guess
const CONTEST_BUMP_NUDGE_RECOIL := 0.35      # share of the push the bumper takes back
const CONTEST_BUMP_DASH_DURATION := 0.3      # s, unplaytested feel guess
const CONTEST_BUMP_COOLDOWN := 0.8           # s, unplaytested feel guess

# ── B on a carrier: the hip-and-shoulder (2026-12-19) ──────────────────
# The Build 9 brief: X is the tackle (a lunge and a wrap, a big commitment, a
# long recovery) and B the bump (a hip-and-shoulder off a burst, quicker to
# recover from, a cheaper miss), and neither better everywhere. With
# B_BUTTON_BUMP a human's B on a carrier (on a model in B_BUTTON_BUMP_MODELS)
# is this bump instead of the Slide; off the ball it is still the contest
# bump above, and the AI's tackle is still its Slide.
# - The burst: a carrier within SHOULDER_BUMP_RANGE and not behind you
#   (facing . to-carrier >= SHOULDER_BUMP_MIN_DOT) gets a burst at where
#   he'll be. The run bends onto that line and builds at SHOULDER_BUMP_ACCEL
#   toward SHOULDER_BUMP_SPEED (or the run's own pace if faster), turning
#   with him at SHOULDER_BUMP_TURN_RATE, for SHOULDER_BUMP_DURATION: an
#   acceleration, not a set speed, so from a standstill it's a lunge of a
#   few metres and at a sprint a lean onto the line. With nobody in range
#   the press waits (TACKLE_PRESS_*).
# - The hit, when the centres come within SHOULDER_BUMP_REACH: the bodies
#   trade momentum along the line between them with
#   SHOULDER_BUMP_RESTITUTION (a shoulder bounces off; 0 is the wrap's
#   inelastic hold). What it does to the carrier is TackleBalance's b on the
#   contact (closing speed, how square, mass) and who won it the common
#   velocity (drive, the tackle's "who wins the collision"):
#     b >= FLOOR_B and drive >= FLOOR_DRIVE: down on the ragdoll, the ball
#       knocked loose along the hit (play on: a bump is not a tackle);
#     b >= RATTLE_B: off balance, no control for RATTLE_STUN x b, ball kept;
#     less: moved, his run changed by the hit plus a recovery step.
#   The bumper's own is the same formula with the masses the other way,
#   times BRACE when he won the collision (he picked the moment and set the
#   shoulder) and in full when he lost it (a heavier or faster man ran
#   through him): >= BUMPER_FALL_B and the collision clearly lost (drive
#   <= -FLOOR_DRIVE) he goes down too; >= BUMPER_STUMBLE_B he stumbles on
#   (the bump miss's standing ragdoll, STUMBLE_STUN), so a hard one about
#   even rocks them both; less, he runs on, only SHOULDER_BUMP_RECOVER
#   before he can bump or tackle again. From behind it's weak (b reads the
#   hit as glancing): that's X's chase.
# - A burst that meets nobody: SHOULDER_BUMP_MISS_STUN and no fall, carried
#   on at COMMITTED_STUN_BRAKE (a Slide's whiff is 1.3 s down, X's
#   TACKLE_LUNGE_WHIFF_*).
# Decided by the contact's own numbers, never a roll (RULES_REFERENCE §3).
# Measured (tackle_style_check, Build 9), X then B on the same run-in:
# head-on jog, a fall / rattled and both stumble; head-on sprint, stood up /
# the 8.4 m/s carrier runs the bumper over; side jog, a wrap / floored and
# the bumper runs on; side sprint, a fall / rattled and both stumble; chase,
# broken / moved and runs on; pulling away, both whiff, X 1.0 s without
# control, B 0.47 (the Slide was 1.3). Every B arm spin <= 44 rad/s.
# Unplaytested feel guesses; B_BUTTON_BUMP false = B is the Slide again.
const B_BUTTON_BUMP := true
const B_BUTTON_BUMP_MODELS: Array[String] = ["9thbuild", "10thbuild"]
const SHOULDER_BUMP_RANGE := 3.5         # m
const SHOULDER_BUMP_MIN_DOT := -0.2
const SHOULDER_BUMP_ACCEL := 14.0        # m/s^2
const SHOULDER_BUMP_SPEED := 7.0         # m/s
const SHOULDER_BUMP_TURN_RATE := 240.0   # deg/s
## How far ahead of the carrier the burst aims, as a share of the way to
## where they'd meet: all the way, a bumper on a sprinter crossed his path
## and was run into side-on (1.7 of 7 m/s into the hit); none, a chase.
const SHOULDER_BUMP_LEAD := 0.4
const SHOULDER_BUMP_DURATION := 0.5      # s
const SHOULDER_BUMP_REACH := 1.0         # m, centre to centre
const SHOULDER_BUMP_RESTITUTION := 0.3
const SHOULDER_BUMP_FLOOR_B := 0.8
const SHOULDER_BUMP_FLOOR_DRIVE := 1.0   # m/s
const SHOULDER_BUMP_FALL_PUSH := 1.5     # m/s, the throw on top of the hit
const SHOULDER_BUMP_RATTLE_B := 0.45
const SHOULDER_BUMP_RATTLE_STUN := 0.6   # s at b = 1
const SHOULDER_BUMP_BRACE := 0.6
const SHOULDER_BUMP_BUMPER_FALL_B := 0.8
const SHOULDER_BUMP_BUMPER_STUMBLE_B := 0.55
const SHOULDER_BUMP_STUMBLE_STUN := 0.8  # s
const SHOULDER_BUMP_RECOVER := 0.3       # s
const SHOULDER_BUMP_MISS_STUN := 0.45    # s
const SHOULDER_BUMP_COOLDOWN := 0.8      # s
# A standing Slide counts its tackler as stepping in at least this fast, for
# the same reason: pressed against a carrier who'd stopped, it used to read
# 0 m/s closing and whiff, at the full 1.3 s miss stun. A step, not a dive,
# so a wrap at point-blank stays a hold-up.
const TACKLE_SLIDE_STEP_SPEED := 2.0         # m/s, unplaytested feel guess
# Slide is the tackle that keeps the tackler on their feet (playtest: "closer
# to the bump"). A held Slide this hard (b at or past KNOCKDOWN_B) knocks
# the carrier over — ragdolled when a human made the tackle, through the
# same path as a held Lunge, while the tackler slings them down on their
# feet (TACKLE_SLING, "Sling" below). An AI's Slide still only ever holds
# up (no ragdoll on AI tackles). 0.9 -> 0.6, the same floor a held Lunge
# has (TACKLE_RAGDOLL_MIN_BALANCE_LOSS): playtest 2026-10-27, "the b tackle
# should have more ragdoll to the tackled player". Below it (a soft wrap
# from behind) it's still the held-up grab.
const TACKLE_SLIDE_KNOCKDOWN_B := 0.6        # unplaytested feel guess — was 0.97, then 0.9 ("ragdoll not being applied enough")

# Slide's dive-in (polish-pass brief: "it's a bit hard to get the ball off
# the AI" / FIFA-style assist) — purely a movement-closing mechanic, not a
# separate resolution: once it lands the same _resolve_tackle_contact test
# every standing Slide attempt does. Not a change to TACKLE_RADIUS or a
# success-chance roll on its own — the actual bottleneck is AI_PRESSURE_
# RADIUS forcing a disposal well outside TACKLE_RADIUS, so a defender
# closing at normal run speed rarely reaches tackle range before the ball
# is gone. This gives the player a committed dash (a genuine speed burst,
# not a scripted snap onto the target) to close that exact gap. A miss here
# just means the dive didn't land — TACKLE_SLIDE_MISS_STUN_DURATION above
# is what actually makes a bad Slide costly, not this dash itself.
const TACKLE_SLIDE_DIVE_RANGE := 2.4        # m — beyond TACKLE_RADIUS, short enough to require real proximity first
# Fundamentals-pass fix: this was 7.5 — *slower* than SPRINT_SPEED (8.4)
# despite its own comment saying otherwise. SPRINT_SPEED was evidently
# raised at some point after this was tuned and this never got revisited.
# The one tool the player has for closing a gap on an AI carrier (who
# always runs at full sprint gait the instant it has the ball — see
# AIBrain._think_carrying) was quietly worse than not diving at all, which
# is a large part of why the AI could feel un-catchable. Now a genuine
# ~25% burst over sprint, same short DURATION/COOLDOWN keeping it a real
# commitment rather than a new top speed.
const TACKLE_SLIDE_DIVE_SPEED := 10.5       # m/s, faster than SPRINT_SPEED — the point of committing
const TACKLE_SLIDE_DIVE_DURATION := 0.35    # s the dash overrides normal locomotion
const TACKLE_SLIDE_DIVE_COOLDOWN := 1.1     # s between attempts — a real commitment, not spammable
const TACKLE_SLIDE_DIVE_MIN_DOT := 0.5      # facing . to-carrier must clear this — no diving sideways/backward

# ── Active ragdoll tackles (docs/MECHANICS_AUDIT.md §B4 stages 2-5) ────
# A Lunge connect no longer plays the canned TACKLED fall: the target's
# 6thbuild skeleton goes physical (PlayerRagdoll / PhysicsRagdoll) and the
# hit decides the fall. Slide's held-up wrap and every bump knockdown stay
# on their clips, and so does any player on the procedural rig (no
# 6thbuild skeleton to build bodies on). Slide is the AI's only tackle; since
# 2026-11-11 its sling and stand ragdoll when either player is human (as the
# ruck collision), so the AI can put the human down, and with
# TACKLE_RAGDOLL_AI_V_AI AI on AI as well: the model's b and drive pick sling
# (to ground) or stand (on their feet), and motor control plays it out.
# Off puts AI-v-AI Slides back on the clips (cheaper: up to 36 ragdolls).
const TACKLE_RAGDOLL_AI_V_AI := true
#
# Balance loss b (TackleBalance.balance_loss) is the tackle model's own
# formula, σ(w_speed·speed + w_angle·angle + w_stamina·mass + bias), with
# the trained weights from data/ml/tackle_weights.json and each input
# normalised 0-1 from the real contact: closing speed over
# TACKLE_BALANCE_CLOSING_SPEED_MAX, how square the hit is (1 at 0°, in the
# carrier's path; 0 at 180°, chasing), and the tackler÷carrier mass ratio
# over 0..2 (1.0 = even, the slot the model used to call stamina). A
# formula, never a roll (RULES_REFERENCE.md §3). Muscle strength is 1 - b.
#
# Whether a tackle holds (user decision, 2026-10-26, replacing 2026-10-25's
# "the old check decides, the ragdoll only falls"): _resolve_tackle_contact
# still decides whether it LANDS — the approach gate, closing speed and
# angle, a miss is a whiff — and a landed tackle then holds or breaks on
# the model: p(break) = 1 - b, the carrier's share of the same formula.
# It breaks when p(break) reaches the tackle type's threshold below,
# deterministically. A broken tackle never ragdolls the carrier: they keep
# the ball, lose TACKLE_BREAK_SPEED_KEEP of their pace, and run on; the
# tackler pays what a whiff costs. Lunge is the quick strip ("lower success
# against a strong carry"), so anything the model reads as a coin-flip or
# worse breaks it; Slide is the committed wrap ("higher takedown chance"),
# so only a feeble touch breaks it — from straight behind, under ~1 m/s of
# closing speed. Slide is also the AI's only tackle, so this is the number
# that decides how often a human carrier shrugs off a chaser: at 0.9 a
# chase from behind broke at up to ~2.7 m/s closing.
# Playtest 2026-11-18: "a lot of tackles are successful, I never see some
# that are not". Lunge 0.5 -> 0.4 and Slide 0.95 -> 0.85, so a glancing or
# slow hit (the formula's own read) breaks more often; still the formula's
# call, never a roll.
const TACKLE_LUNGE_BREAK_P := 0.4               # unplaytested feel guess
const TACKLE_SLIDE_BREAK_P := 0.85              # unplaytested feel guess
const TACKLE_BREAK_SPEED_KEEP := 0.75           # unplaytested feel guess
const TACKLE_RAGDOLL_ENABLED := true
const TACKLE_BALANCE_CLOSING_SPEED_MAX := 10.0  # m/s — the fastest closing speed the formula tells apart; unplaytested feel guess
# A held Lunge takes the carrier all the way down, so its b never drops
# below this: the ragdoll's strength is at most 1 - this, which in the lab
# always went down. Lower b (staggers that recover) is the lab's to explore.
const TACKLE_RAGDOLL_MIN_BALANCE_LOSS := 0.6    # unplaytested feel guess
# The push: the pair's reduced mass (m₁m₂/(m₁+m₂) — an inelastic wrap-up)
# × closing speed × b × SCALE N·s, along the hit vector — the line from
# the tackler into the carrier (hit from the right, pushed left), whatever
# the carrier's own run, which they keep — tipped DRAG_DOWN toward the
# ground (a tackle drives you down, it doesn't just shove), delivered over
# PUSH_DURATION. BODY_SHARE of it moves the whole body as one; the rest
# lands on the chest, on the side that was hit (see
# PhysicsRagdoll.apply_tackle_push for why not all of it on the chest).
# Capped at the hardest push the lab ever ran clean.
# Over 1 because a tackler drives on through the wrap with their legs —
# and because at 1.0 a b ≈ 0.6 hit (strength 0.4) was too small to beat the
# body sagging under its own weight, so it crumpled in place, sometimes
# toward the tackler, instead of going down away from the hit.
const TACKLE_RAGDOLL_IMPULSE_SCALE := 1.6       # unplaytested feel guess
const TACKLE_RAGDOLL_IMPULSE_MAX := 700.0       # N·s
const TACKLE_RAGDOLL_DRAG_DOWN := 0.25          # unplaytested feel guess
const TACKLE_RAGDOLL_PUSH_DURATION := 0.12      # s, same as the lab's PUSH
## A downed player's collision capsule shrinks from the standing 1.85 m to
## this height (the capsule's own floor is twice its radius, 0.7 m) once
## they've been falling this long, and grows back when the get-up is over.
## Before it, others collided with an invisible standing body over someone
## lying on the turf. Unplaytested feel guess.
const TACKLE_DOWN_CAPSULE_HEIGHT := 0.7
const TACKLE_DOWN_CAPSULE_DELAY := 0.35         # s into the fall
const TACKLE_RAGDOLL_BODY_SHARE := 0.6          # unplaytested feel guess
const TACKLE_RAGDOLL_CONTACT_SIDE_OFFSET := 0.12  # m from the body centre toward the tackler
# The tackler: on a hit with b past TACKLER_MIN_B they lose balance too, by
# b × TACKLER_SHARE, and go down the way they were running (into the
# carrier if they'd stopped): their own momentum carries them on, and
# TACKLER_DRIVE of the push drives their chest down along it, so the pair
# go to ground together. It used to push them back the other way, which
# sat most tacklers down on their backs. SHARE was 0.6, which left a
# sprinting tackler strong enough (0.42) to skid to a stop on their feet
# and then topple whichever way, often backwards; at 0.8 every headless
# case went down the way they ran. Since 2026-10-27 every held Lunge takes
# the tackler down (see "Tackle wrap" below); tackler_b only sets how weak
# they are, capped at TACKLE_WRAP_TACKLER_MAX_STRENGTH.
const TACKLE_RAGDOLL_TACKLER_MIN_B := 0.8       # unplaytested feel guess
const TACKLE_RAGDOLL_TACKLER_SHARE := 0.8       # unplaytested feel guess
const TACKLE_RAGDOLL_TACKLER_DRIVE := 0.3       # unplaytested feel guess
# Getting up: once the ragdoll's been down GETUP_MIN_TIME and is moving
# slower than GETUP_SETTLED_SPEED — or GETUP_MAX_TIME regardless — the
# body blends from where it lies into the get-up half of TACKLED (face
# down) or KNOCKED_BACK (face up) over GETUP_BLEND, and the player's
# position is already where the hips landed. A ragdoll that never went
# down (a stagger) blends straight back to locomotion. Total time out is
# GETUP time + the clip's get-up half (~0.45-0.55 s) — a little longer
# than TACKLE_STUN_DURATION's old 1.3 s on a hard hit.
const TACKLE_RAGDOLL_GETUP_MIN_TIME := 0.8      # s, unplaytested feel guess
const TACKLE_RAGDOLL_GETUP_MAX_TIME := 1.3      # s, unplaytested feel guess — the headless sweep rarely settled before it
const TACKLE_RAGDOLL_GETUP_SETTLED_SPEED := 0.8 # m/s, peak body speed
const TACKLE_RAGDOLL_GETUP_BLEND := 0.3         # s
# The get-up blend writes the bones itself (PlayerRagdoll.apply_handback)
# instead of ramping the simulator's influence. When the hand-over moves the
# player to line the clip up with the body, the simulator keeps showing its
# last pose relative to the skeleton, so the whole lying body was carried
# along with the player for the blend: up to 0.54 m and 178 degrees in the one
# frame (measured on all three builds, docs/MOTOR_CONTROL_AUDIT.md §8). The
# blend is the same smoothstep over the same time, so this is a correction and
# not a feel change; false restores the old ramp.
const RAGDOLL_GETUP_OWN_BLEND := true
# Physics frames between building a player's ragdoll (first tackle only)
# and switching it on — LESSONS.md's same-frame construction race.
const TACKLE_RAGDOLL_BUILD_FRAMES := 2

# ── Tackle wrap, sling and hit-stick ragdolls (playtest 2026-10-27) ────
# Tackle wrap (X, Lunge). "The arms should wrap around the model and the
# two bodies fall down/ragdoll together with the tackling player holding
# onto tackled player." A held Lunge now always ragdolls the tackler too,
# at no more than TACKLER_MAX_STRENGTH (so their balance assist can't keep
# them up and pull the pair apart), and TackleWrap pulls their wrists round
# the carrier's waist and holds them there until either starts to get up
# (or MAX_TIME). The arms reach round on their own joint motors at no less
# than ARM_STRENGTH. The wrist grip asks for RATE m/s of closing per metre
# of gap, up to MAX_SPEED, closes GAIN of the shortfall a tick, and holds
# with at most MAX_FORCE N per wrist. TORSO_RADIUS is the
# carrier's waist, SIDE_MARGIN how far clear of it the wrists pass,
# BACK_SPREAD how far apart they meet behind it, HUG_DISTANCE the chest gap
# past which the chests are drawn together (all rig-scaled). Once the
# tackler is down the grip only holds what it has: DOWN_GRIP of the force,
# and inside DOWN_DEADZONE of its grip a wrist is damped, not pulled (one
# pinned against the turf buzzed at 8-12 m/s), and it lets go once both
# have been down HOLD_DOWN_TIME. The grip and the hug come on over
# GRIP_RAMP from the bind (TackleWrap._hold says why). Unplaytested feel
# guesses.
const TACKLE_WRAP_GRIP_RAMP := 0.12        # s
const TACKLE_WRAP_DOWN_GRIP := 0.35
const TACKLE_WRAP_DOWN_DEADZONE := 0.25    # m
const TACKLE_WRAP_HOLD_DOWN_TIME := 0.4    # s
const TACKLE_WRAP_TACKLER_MAX_STRENGTH := 0.3
const TACKLE_WRAP_ARM_STRENGTH := 0.9
const TACKLE_WRAP_RATE := 12.0             # 1/s
const TACKLE_WRAP_MAX_SPEED := 4.0         # m/s
const TACKLE_WRAP_GAIN := 0.5
const TACKLE_WRAP_MAX_FORCE := 900.0       # N per wrist
const TACKLE_WRAP_TORSO_RADIUS := 0.15     # m
const TACKLE_WRAP_SIDE_MARGIN := 0.10      # m
const TACKLE_WRAP_BACK_SPREAD := 0.07      # m
const TACKLE_WRAP_HUG_DISTANCE := 0.40     # m
const TACKLE_WRAP_MAX_TIME := 1.3          # s
# Sling (B, a human's Slide that knocks the carrier over: see
# TACKLE_SLIDE_KNOCKDOWN_B). "The b tackle should have more ragdoll to the
# tackled player ... the tackler animations needs more work because it
# looks like the old tackle animation." The tackler stays up and plays
# Action.TACKLE_SLING, swinging the carrier down to their left; the
# carrier's push runs that way: FORWARD along the hit and SIDE to the
# tackler's left (before DRAG_DOWN), PUSH_SCALE of the hit's push without
# its leg drive (the old knockdown's size: 1.25 slid a side-on carrier
# 3.9 m), and their muscles at STRENGTH_SCALE of 1 - b, so they go down
# looser. Unplaytested feel guesses.
const TACKLE_SLIDE_SLING_FORWARD := 0.6
const TACKLE_SLIDE_SLING_SIDE := 0.8
const TACKLE_SLIDE_SLING_PUSH_SCALE := 1.0
const TACKLE_SLIDE_SLING_STRENGTH_SCALE := 0.6
# The slinging tackler's plant (playtest 2026-11-18: "the tackler's feet
# stay flat and he slides forward"; wanted a quick grab-and-throw that keeps
# his feet and steps when his body is moved). For the TACKLE_SLING clip the
# throw owns his legs, as the hold owns a TACKLE_GRAB's
# (PlayerController._step_sling_plant): he keeps his run less what the
# collision took (TackleBalance's tackler_velocity) and plants it out at
# PLANT_BRAKE, his legs stepping on the locomotion blend under the clip
# (PlayerAnimation's "Wrestle" layer) instead of sliding on its planted
# stance. Before this he carried on at ACTION_SPEED_SCALE of whatever the
# stick (or the viewer's scripted run) asked: 2.4 m/s for the whole second.
# His trunk takes the hit on the upper-body ragdoll (take_knock): RECOIL_SHARE
# of the closing speed back along the hit line, at TONE_SHARE of the hit's b
# (the hold-up tackler's numbers). Adaptive stepping: while his simulated
# chest is more than STEP_SLACK off the clip's, his feet step under it at
# STEP_GAIN per metre past that, up to STEP_MAX. None of it touches the
# carrier or who wins. PLANT off is the old path. Unplaytested feel guesses.
const TACKLE_SLING_PLANT := true
const TACKLE_SLING_PLANT_BRAKE := 9.0       # m/s²
const TACKLE_SLING_RECOIL_SHARE := 0.5
const TACKLE_SLING_TONE_SHARE := 0.5
const TACKLE_SLING_STEP_SLACK := 0.05       # m
const TACKLE_SLING_STEP_GAIN := 8.0         # 1/s
const TACKLE_SLING_STEP_MAX := 1.5          # m/s
# Who wins the collision (playtest 2026-10-30: outcomes from approach
# angle, speed and both players' mass; "a head-on B where neither side
# wins: both wrapped up, on their feet, held, a ball-up"; "an X where the
# carrier is heavier may leave them standing"). A tackle that lands and
# holds now ends one of five ways, all deterministic from the contact:
#   stand — the carrier absorbs it and keeps their feet: the tackler didn't
#           win the collision (TackleBalance's "drive", the pair's common
#           velocity along the hit, below the tackle's DRIVE_MIN). The
#           tackler hangs on (TACKLE_GRAB); the carrier staggers on the
#           active ragdoll at STAND_STRENGTH, carrying STAND_SUPPORT of
#           their weight, and is back on their feet after STAND_TIME. Held
#           up: the ball drops at their feet and it's holding the ball or a
#           ball-up. An AI's Slide keeps the TACKLE_HELD clip.
#   hold  — B, the tackler wins but softly (b under SLIDE_KNOCKDOWN_B):
#           the TACKLE_GRAB / TACKLE_HELD hold-up clips, as before.
#   sling — B, the tackler wins hard: the carrier thrown, as before.
#   fall  — X, the tackler only just wins it (drive under LUNGE_WRAP_DRIVE):
#           the carrier loses balance and goes down alone (ragdoll); the
#           tackler stays up (TACKLE_TAKEDOWN).
#   wrap  — X, the tackler drives through (drive at or over
#           LUNGE_WRAP_DRIVE: side-on, from behind, or much heavier): both
#           down, the tackler's arms round the carrier (TackleWrap), as
#           before.
# Drive is mass-weighted, so mass decides a head-on: an 80 kg tackler
# meeting an 80 kg carrier at the same pace is 0 (a B there stands; an X
# knocks them over, its DRIVE_MIN being below 0), one meeting a 100 kg
# carrier is -0.9 m/s (an X stands too), a 90 kg tackler into a 65 kg
# carrier +1.4 (a fall). Side-on the tackler's whole run goes into the
# carrier's side (+4 m/s at a sprint), from behind both runs do: those
# wrap. How hard the hit is (b, the tackle model) still decides whether it
# holds and how much muscle the falling body keeps. Unplaytested feel
# guesses.
const TACKLE_SLIDE_DRIVE_MIN := 1.0        # m/s
const TACKLE_LUNGE_DRIVE_MIN := -0.5       # m/s
const TACKLE_LUNGE_WRAP_DRIVE := 2.0       # m/s
const TACKLE_STAND_STRENGTH := 0.75
const TACKLE_STAND_SUPPORT := 0.8
const TACKLE_STAND_STAGGER := 1.2          # m/s back along the hit, at the chest
const TACKLE_STAND_BODY_SHARE := 0.3
const TACKLE_STAND_TIME := 0.6             # s
# Hit stick (a clean Bump). "The tackling animation for hit stick can be
# more emphasized (player tackling should sort of dive forward into the
# player and send the tackled player in the direction of the momentum)."
# Both ragdoll now (the KNOCKED_BACK clip and hop stay for the procedural
# rig). The pair share the collision's common velocity along the dash —
# an inelastic hit with the bumper at BUMP_DASH_SPEED — and the carrier is
# thrown on along it at LAUNCH_SPEED more, lifted LIFT (a slope, up over
# along) and BODY_SHARE of it moving the whole body, at STRENGTH, so they
# fly loose. The bumper dives on after them: DIVE_DRIVE m/s worth of push
# along the dash, DIVE_BODY_SHARE of it on the whole body and the rest at
# the chest, which pitches them forward over their feet, arms braced out
# in front by the ragdoll's own reflex. Unplaytested feel guesses.
# A swing that has reached its carrier (BUMP_RANGE) drives on in and hits
# when the bodies meet — centres IMPACT_DISTANCE apart (two capsules
# touching) — or after CLOSE_IN_MAX_TIME. Resolved at BUMP_RANGE, the
# carrier flew with the bumper still ~1.9 m off them.
const BUMP_IMPACT_DISTANCE := 0.9          # m
const BUMP_CLOSE_IN_MAX_TIME := 0.2        # s
const BUMP_RAGDOLL_LAUNCH_SPEED := 3.5     # m/s
const BUMP_RAGDOLL_LIFT := 0.35
const BUMP_RAGDOLL_BODY_SHARE := 0.8
const BUMP_RAGDOLL_STRENGTH := 0.15
const BUMP_DIVE_DRIVE := 2.5               # m/s
const BUMP_DIVE_BODY_SHARE := 0.5
const BUMP_DIVE_STRENGTH := 0.25
# Marking pack (2026-11-24): two players off the ground going for a mark
# (a Y leap, or the Safe mark's hop), whose bodies meet on the way down,
# both go to the active ragdoll and come down in a heap
# (PlayerController._try_pack_contact / pack_ragdoll); whoever has taken
# the ball keeps their feet. In matches too since the same day ("it is
# more if there are just multiple bodies going for the mark"), AI and
# human alike, as AI-v-AI tackles are (TACKLE_RAGDOLL_AI_V_AI); off puts
# packs back to landing on their feet. Pushed
# off each other at PACK_RAGDOLL_PUSH_SPEED, tipped up by LIFT, BODY_SHARE
# on the whole body and the rest at the chest, motors at STRENGTH. Bodies
# meet at PACK_CONTACT_DISTANCE between centres, flat. Unplaytested feel
# guesses.
const PACK_RAGDOLL_PUSH_SPEED := 2.2      # m/s
const PACK_RAGDOLL_LIFT := 0.25
const PACK_RAGDOLL_BODY_SHARE := 0.6
const PACK_RAGDOLL_STRENGTH := 0.2
const PACK_CONTACT_DISTANCE := 0.8        # m
const PACK_RAGDOLL_IN_MATCHES := true
# Keep your feet or go down (2026-11-26: "in a marking contest the player
# does not always need to hit the ground, some might keep their feet,
# others might fall over"). PlayerController.pack_knock scores the contact
# from its physics: twice the closing speed along the line between the
# bodies times this player's mass share, plus PER_METRE_UP for each metre
# still off the turf, plus PER_OWN_SPEED of their own run speed. Under
# KEEP_FEET_KNOCK they land on their feet, pushed JOSTLE_SPEED off the
# line; over it, the pack ragdoll above. Equal bodies meeting at ~2.5 m/s
# from a standing leap stay up; a running pack collision goes down. The
# heavier of two usually keeps their feet. Unplaytested feel guesses.
const PACK_KEEP_FEET_KNOCK := 3.0
const PACK_KNOCK_PER_METRE_UP := 2.0
const PACK_KNOCK_PER_OWN_SPEED := 0.25
const PACK_JOSTLE_SPEED := 1.2           # m/s
# Bump miss (playtest 2026-10-30): a human's whiffed hit-stick on a 6thbuild
# rig is a stumble on the active ragdoll, not the canned TACKLED fall. The
# body is still going at STUMBLE_CARRY of BUMP_DASH_SPEED, gets a
# STUMBLE_DRIVE m/s pitch at the chest along the dash (tipped down by
# STUMBLE_DIP, BODY_SHARE of it on the whole body), and its motors are
# strong (STRENGTH) with the balance assist carrying SUPPORT of its weight,
# so it lurches forward and stays on its feet. After STUMBLE_TIME it hands
# back to locomotion while still up (PlayerRagdoll's "max_time"); the
# balance assist reads its tilt against the feet ("tilt_from_feet"), or it
# cancels the run and sits the body back. Measured on a sprinting player:
# hips no lower than ~0.85 m (from 1.0), a forward lurch to ~26° by 0.2 s
# and upright again by 0.5 s, ~1.1 m carried. More carry slid the frozen
# stride along the turf (it can't step); STUMBLE_STUN is the
# time from the miss until the bumper has control back: still the biggest
# miss in the kit, under the old fall's BUMP_MISS_STUN_DURATION plus its
# clip. The procedural rig and any AI keep that fall. Unplaytested feel
# guesses.
const BUMP_MISS_STUMBLE_STRENGTH := 0.75
const BUMP_MISS_STUMBLE_SUPPORT := 0.8
const BUMP_MISS_STUMBLE_CARRY := 0.4
const BUMP_MISS_STUMBLE_DRIVE := 1.6       # m/s
const BUMP_MISS_STUMBLE_DIP := 0.3
const BUMP_MISS_STUMBLE_BODY_SHARE := 0.2
const BUMP_MISS_STUMBLE_TIME := 0.5        # s
const BUMP_MISS_STUMBLE_STUN := 1.4        # s
# Body contact reaction (2026-11-09, Build 7 Phase 3): two players whose
# capsules meet closing at BODY_CONTACT_REACT_SPEED or more both play
# PlayerAnimation's contact reaction (a torso sway away from the push), and
# whoever has the other within BODY_CONTACT_HANDS_DOT of straight ahead
# puts their hands up to them. Not again for BODY_CONTACT_REACT_COOLDOWN, so
# two players leaning on each other don't buzz. Visual only: the capsules
# collide and slide exactly as before. Unplaytested feel guesses.
const BODY_CONTACT_REACT_SPEED := 1.5      # m/s
const BODY_CONTACT_REACT_COOLDOWN := 0.4   # s
const BODY_CONTACT_HANDS_DOT := 0.6
# Contact momentum (2026-12-19, PlayerController._exchange_contact_momentum).
# move_and_slide treats another player's capsule as a wall: whoever runs
# into someone loses every bit of speed into them in one tick, and
# locomotion then reads its speed back from that and re-accelerates from
# nothing. A tackler chasing a jogging carrier went 8.4 -> 0 m/s in one
# frame, and on a partial ragdoll the kinematic hips stopped dead under a
# trunk still doing 8.4: the arms whipped at 250-300 rad/s
# (tackle_style_check, "chase, jog carrier"). On: a contact closing at
# MIN_CLOSING or more is perfectly inelastic along the line between them,
# by mass. The runner keeps the pair's common velocity; the other takes the
# change, first out of their own run into the hit (their legs stop), then
# less BRACE (m/s: what planted feet take into the turf over a contact,
# friction's ~8 m/s^2 for ~0.12 s) as a recovery step (MUSCLE_STEP_BRAKE),
# so a standing player is shoved back by a hard hit and only rocked by a
# soft one, and a carrier caught from behind is pushed on. What the brace
# takes the runner loses too, a tick or two later, when they meet again.
# Anyone ragdolled, in a hold, knocked back, frozen on a mark or in a
# committed dash or dive is still a wall. Below MIN_CLOSING it's a touch:
# the toucher slides off as off a moving body, keeping pace with one going
# away (before, any touch took all the speed into them, as into a wall).
# A body met square on (inside move_and_slide's wall_min_slide_angle) was
# stopped dead, sideways and all, with the player not in the slide list:
# WALL_REACH finds him along the wall normal and the run's sideways speed
# comes back (the B bump's bumper, running on behind the man he'd moved:
# 7.4 -> 0 m/s and 94 rad/s on the arms, now 29). Build 9 AI v AI, 12
# seeds x 150 s: 74 tackles in 305 kicks (0.24 a kick); before it, seeds
# 1-6 gave 42 in 142 and now 36 in 155, inside what one seed moves on a
# rerun. Separating contacts are left as the slide has them: giving a
# body its own pace back there, or a faster one's, moved Build 9 AI
# tackles between 0.22 and 0.30 a kick, because the Slide reads a tackler
# touching a carrier from straight behind as a miss (docs/
# MOTOR_CONTROL_AUDIT.md §15d).
# Models in MODELS only (Build 9; the tackle sweep's Build 6 baselines stay
# as they were). Build 9 AI v AI, 6 seeds x 150 s (off_ball_check
# --model=9thbuild), off -> on: tackles 50 -> 42 (0.37 -> 0.30 a kick; real
# AFL 0.29-0.30), standing 12% -> 10%, kicks and marks level. Without the
# brace every shove went in full and packs came apart: 35 tackles (0.24).
# Unplaytested feel guesses; false = the old dead stop.
const CONTACT_MOMENTUM := true
const CONTACT_MOMENTUM_MODELS: Array[String] = ["9thbuild", "10thbuild"]
const CONTACT_MOMENTUM_MIN_CLOSING := 1.0  # m/s
const CONTACT_MOMENTUM_BRACE := 1.0        # m/s
## How far to look for the player a square-on wall stop met (centre to
## centre, m: two 0.35 m capsules touch at 0.7), since move_and_slide leaves
## that one out of the slide list.
const CONTACT_MOMENTUM_WALL_REACH := 0.9

# Physical contact reactions (2026-11-09, docs/ANIMATION_RAGDOLL_AUDIT.md
# "Contact on the motor ragdoll"). On a rig that can ragdoll, every knock
# that keeps a player on their feet goes to PlayerRagdoll.react instead of
# the procedural sway above: the upper body is simulated over the animated
# legs (PhysicsRagdoll's "Upper-body reactions") while the player keeps
# running under the controller. That's two capsules meeting, a tackle that
# lands but breaks (both players), a held-up tackle (both, AI or human), a
# glancing bump or contest nudge, and a ruck shove on an AI. The procedural
# rig keeps the sway. Nothing in gameplay reads any of it.
#
# The push is the tackle push's own sizing: the pair's reduced mass times
# the closing speed, times IMPULSE_SHARE (most of a collision goes into the
# legs and the capsules, which already took it), capped at IMPULSE_MAX, on
# the chest on the side that was hit. The tone it leaves is the tackle
# model's formula on the same contact: tone = 1 - TONE_DROP·b, with b from
# TackleBalance.balance_loss (closing speed, how square, mass ratio), times
# the player's stamina tone (below). A square hit at pace leaves a body
# loose; a brush leaves it nearly as it was. FOLLOW is the rate (1/s) the
# simulated bodies close on the animated pose at full tone (14/s closes
# ~21% a tick at 60 Hz: a 60 N·s knock moves a sprinter's chest ~10-14 cm
# at low tone and it's back inside ~0.3 s). MOTOR is the joint motors'
# strength at full tone. Tone climbs back over RECOVER; physics hands back
# to the animation over BLEND_OUT once TIME has passed. Unplaytested feel
# guesses.
const CONTACT_RAGDOLL_ENABLED := true
const CONTACT_REACT_FOLLOW := 14.0          # 1/s at full tone
const CONTACT_REACT_MOTOR := 0.6
const CONTACT_REACT_TONE_DROP := 0.85
const CONTACT_REACT_RECOVER := 0.45         # s
const CONTACT_REACT_TIME := 0.55            # s
const CONTACT_REACT_BLEND_OUT := 0.2        # s
const CONTACT_REACT_PUSH_DURATION := 0.15   # s
# How far off the chest's centre the push lands, toward the other body
# (the tackle push's 0.12 m turned the trunk at 35-40 rad/s on the hit).
const CONTACT_REACT_SIDE_OFFSET := 0.05     # m
const CONTACT_REACT_IMPULSE_SHARE := 0.15
const CONTACT_REACT_IMPULSE_MAX := 60.0    # N·s
# A tackle that breaks, or one that holds the carrier up: both bodies take
# half the closing speed along the hit line, as two players running into
# each other do. The carrier's tone is the hit's own b; a held-up tackler's
# is half of it, and a broken tackler bounces off with BREAK_RECOIL_SHARE
# of the push at the carrier's share, 1 - b (PlayerController._break_tackle).
# 0.5 -> 0.9 (playtest 2026-11-18: a broken tackle should visibly push the
# tackler back and stumble him, as a fend does). Unplaytested feel guess.
const CONTACT_REACT_BREAK_RECOIL_SHARE := 0.9
# A broken tackle drags the carrier's legs (TACKLE_BREAK_SPEED_KEEP), and
# their trunk lurches on over them by its own momentum. All of it (2 m/s off
# a sprint) pitched a loosened trunk 25° forward into the spine's bend limit,
# which Jolt snapped on to 53° at 65 rad/s; this share of it rocks them
# forward a step's worth. Unplaytested feel guess.
const CONTACT_REACT_LURCH_SHARE := 0.5
# A held-up pair used to stop dead on the frame the tackle held. They now
# meet at their common velocity (mass-weighted, an inelastic collision) and
# the carrier's legs brake it out at this rate, the tackler hanging on
# behind (PlayerController._begin_tackle_hold). From a sprint that's ~2 m
# over ~0.7 s. Unplaytested feel guess.
const TACKLE_HOLD_BRAKE := 11.0             # m/s²

# The held-up wrestle (2026-11-10). With WRESTLE_ENABLED a held-up pair
# isn't braked out (TACKLE_HOLD_BRAKE above, still the path with it off):
# for the length of the hold the two are one body that goes where its
# forces send it (PlayerController._step_wrestle).
#  - It starts at the pair's common velocity, as before: shared momentum.
#  - Each player's legs drive at WRESTLE_DRIVE m/s² times their effort. The
#    tackler drives along the line into the carrier; the carrier drives the
#    way they were running (a standing one straight back at the tackler).
#    Effort is the tackle formula's read of the contact, b for the tackler
#    and 1 - b for the carrier, times each one's stamina tone. Force is
#    mass × that, so the heavier, fresher player with the better of the hit
#    walks the other back, and a side-on hit carries the pair off diagonally.
#  - The feet bleed the pair's speed with time constant WRESTLE_SETTLE, so
#    it settles at (net drive) × SETTLE: about 0.9 m/s when one side has
#    all of it, nothing when they're even.
#  - The tackler's sideways speed at contact swings them round the carrier:
#    SPIN_SHARE of that angular rate, capped at SPIN_MAX, bled the same way.
#  - Both trunks stay on physics for the hold (PlayerRagdoll.sustain). Each
#    leans WRESTLE_LEAN_DEG × effort into their drive (the motors' target,
#    PlayerAnimation.set_press) and the force between the bodies lands on
#    both chests, TRUNK_SHARE of it; tone is 1 - WRESTLE_TONE_DROP × the
#    other one's effort, so who's being overpowered shows in who gives.
#  - With WRESTLE_LEGS the legs step on the locomotion blend under the
#    hold-up clips once the pair moves faster than WRESTLE_LEGS_SPEED,
#    instead of sliding on the clip's planted feet.
# Whether the tackle holds is still TackleBalance's threshold; this only
# moves the bodies by it. Where the pair ends up does change (it used to be
# the common velocity braked out), so it's a gameplay-visible number.
# Unplaytested feel guesses.
const TACKLE_WRESTLE_ENABLED := true
const TACKLE_WRESTLE_DRIVE := 6.0           # m/s² at full effort
const TACKLE_WRESTLE_SETTLE := 0.3          # s
const TACKLE_WRESTLE_SPIN_SHARE := 0.25
const TACKLE_WRESTLE_SPIN_MAX := 2.5        # rad/s
const TACKLE_WRESTLE_TRUNK_SHARE := 1.0
const TACKLE_WRESTLE_TONE_DROP := 0.2
const TACKLE_WRESTLE_LEAN_DEG := 14.0
const TACKLE_WRESTLE_LEGS := true
const TACKLE_WRESTLE_LEGS_SPEED := 0.5      # m/s
# Efforts fade over the hold's last RELEASE seconds, so the pair is nearly
# still when the controller takes the legs back.
const TACKLE_WRESTLE_RELEASE := 0.25        # s

# Direction from the angle of contact (2026-11-10). A knock's push used to
# run straight along the line between the bodies, or along the hitter's
# travel, applied at a point on that same line: nothing could turn a trunk,
# and a glancing bump knocked its target along the bumper's run whatever
# side it landed on. Now a contact's change of velocity is the closing
# speed along the contact normal plus the rubbing speed across it, the
# second capped at CONTACT_FRICTION × the first (a friction cone), and it
# lands on the chest's surface CONTACT_REACT_CHEST_RADIUS toward the other
# body: square on it shoves, off-centre it also turns the trunk. Glancing
# bumps and contest hits knock their target that way too
# (PlayerController.contact_change). Unplaytested feel guesses.
const CONTACT_FRICTION := 0.35
const CONTACT_REACT_CHEST_RADIUS := 0.16   # m
# Shoulder-to-shoulder push (2026-11-11, ANIMATION_RAGDOLL_AUDIT "Phase 3
# contact" item 2). Two players running the same way with their capsules
# pressed together used to just slide along each other: nobody gave ground.
# Now each drives into the other with mass × run speed × stamina tone (the
# held-up wrestle's drive), and the pair moves sideways toward the weaker
# side at SHOULDER_PUSH_SPEED × (stronger share - weaker share): the heavier
# or faster one runs the other off their line while both lean in. Only
# between runs within SHOULDER_PUSH_ALIGN of each other (head-on contacts
# are knocks, not pushes) and both at SHOULDER_PUSH_MIN_SPEED. It changes
# who wins a footrace for position, so it has its own switch.
# PlayerController._shoulder_push. Unplaytested feel guesses.
const SHOULDER_PUSH_ENABLED := true
const SHOULDER_PUSH_MIN_SPEED := 2.5      # m/s, each
const SHOULDER_PUSH_ALIGN := 0.5          # cos of the widest angle between the two runs (60°)
const SHOULDER_PUSH_SPEED := 3.0          # m/s sideways at a total mismatch
const SHOULDER_PUSH_SETTLE := 0.15        # s, time constant in and out
const SHOULDER_PUSH_HOLD := 0.12          # s the press outlives the last touch
const SHOULDER_PUSH_LEAN_DEG := 9.0       # trunk lean into the other, each
# The whole-body ragdolls that keep a player standing (a held-up carrier's
# stand, the whiffed bump's stumble, the ruck stagger) had their muscles
# pulling toward the pose the animation had at contact, for their whole
# 0.45-0.6 s: a body frozen mid-stride while it staggered. With this on,
# they pull toward the live animation (PhysicsRagdoll.track_pose), which
# while ragdolled is the controller's standing blend: the legs come back
# under the body and the arms settle as it recovers.
const STANDING_RAGDOLL_TRACKS := true

# Stamina (2026-11-09): how fresh a player's body is, 0-1. It drains while
# running faster than JOG_SPEED (all of SPRINT_DRAIN per second at a full
# sprint, less in between), comes back below it (RECOVERY per second
# standing, less while moving), and each knock takes CONTACT_COST × b.
#
# It limits sprinting (2026-12-27, the user's call): a player who empties the
# tank is out of puff and can only jog until WINDED_CLEAR is back. And the
# tank shrinks as the match goes on: every full tank of sprinting takes
# FATIGUE_SHARE off the most he can hold (never under CAP_FLOOR), a break
# gives BREAK_RECOVERY of it back, so late on he sprints for less. The share
# is for a match of MATCH_REFERENCE seconds and scales for longer quarters.
# The endurance attribute (0..9, neutral at CoachTuning.DEFAULT_LEVEL)
# stretches the tank by ENDURANCE_STEP a level.
#
# It also sets body tone, never who wins a contest: contact reactions are
# looser (tone × lerp(TONE_FLOOR, 1, stamina)) and every whole-body ragdoll's
# muscles weaker (strength × lerp(STRENGTH_FLOOR, 1, stamina)), so a tired
# player who's held up rocks further and a tired player who's tackled goes
# down looser. Whether a tackle holds and who wins the collision don't read
# it (RULES_REFERENCE.md §3's contests are unchanged); feeding it into
# TackleBalance is a gameplay call left for a playtest. Unplaytested feel
# guesses: 40 s of flat-out sprinting empties a full tank.
const STAMINA_SPRINT_DRAIN := 0.05          # per s at SPRINT_SPEED: 20 s flat out
const STAMINA_RECOVERY := 0.05              # per s standing still
const STAMINA_JOG_RECOVERY := 0.35          # share of RECOVERY still got at a jog
const STAMINA_WINDED_CLEAR := 0.25
const STAMINA_FATIGUE_SHARE := 0.1
const STAMINA_CAP_FLOOR := 0.45
const STAMINA_BREAK_RECOVERY := 0.05
const STAMINA_MATCH_REFERENCE := 480.0      # s, four 2-minute quarters
const STAMINA_ENDURANCE_STEP := 0.08
# What a level of the marking attribute adds inside MarkContest's sigmoid,
# where perfect timing is worth 4.0: it settles close contests and never
# beats being in the wrong place. Unplaytested feel guess.
const MARKING_CONTEST_STEP := 0.2
const STAMINA_CONTACT_COST := 0.04          # × b, per knock
const STAMINA_TONE_FLOOR := 0.55
const STAMINA_STRENGTH_FLOOR := 0.85

# Every PlayerController's body mass when nothing sets it — Career sets it
# from the roster's weight (RosterGenerator 58-92 kg). The ragdoll's
# segment masses scale from PhysicsRagdoll's ~86 kg build.
const PLAYER_DEFAULT_MASS_KG := 80.0

# Punch/Spoil (LT tap, not carrying, near an aerial contest): knocking a
# high ball away is easier than controlling it, so the reach is more
# generous than a catch's MARK_CATCH_RADIUS. Like tackle, this has no
# dedicated Tuning.Action/animation yet — an instantaneous physical contest,
# not a windup-and-contact disposal (see PlayerController._try_spoil).
const SPOIL_RADIUS := 1.6              # m
const SPOIL_IMPULSE_SPEED := 4.0       # m/s the ball is knocked away at
const SPOIL_COOLDOWN := 0.6            # s between attempts — a tap, not a battering

# Holding-the-ball ruling (RULES_REFERENCE.md §4): tackled inside this
# window since personally gaining the ball is the neutral case (ball-up,
# no signal); tackled after it has elapsed is a real ruling — see
# PlayerController._get_tackled's holding_the_ball_called signal. The
# ruling is decided here; awarding the actual free kick still needs the
# set-shot/free-kick apparatus this project doesn't have yet, so nothing
# consumes the signal today — a known, tracked gap, not a silent one.
const PRIOR_OPPORTUNITY_GRACE := 0.5   # s

# Free-kick/mark retreat distance — real Aussie Rules's "get back 10 metres" rule,
# distinct from stand-the-mark (MARK_STAND_MIN_DISTANCE above): the ONE
# nearest opponent stands exactly still (PlayerController.stand_the_mark),
# while every OTHER opponent within this radius of wherever protection was
# granted (a mark, a kick-in, a holding-the-ball free kick, an out-on-the-
# full free kick) must clear out to it. Simplified to a freeze rather than
# an active retreat-and-return (see PlayerController.grant_protection) —
# same MVP scope as everywhere else "possession + protection at the right
# spot" has been the deliberate stopping point. This
# is a real, well-known rule number, unlike Bump's dangerous-contact
# threshold below, which genuinely has none to use.
const FREE_KICK_RETREAT_DISTANCE := 10.0   # m
## The protected zone (2026-12-22, playtest: "players should not go near the
## player on the mark that is kicking it"; the AFL's "protected area"). While a
## player holds the ball under mark/free-kick protection, nobody else, team-mate
## or opponent, may be in the area around them: a semicircle
## PROTECTED_ZONE_BEHIND m deep on the side away from the goal they attack (where
## the kicker walks back to and runs up), plus PROTECTED_ZONE_PERSONAL m all
## round. The one man standing the mark is the only exception. It replaces the old
## 10 m freeze, which stopped every opponent where they stood, the human's own
## player included ("locked"), and left them standing beside the kicker. Now
## they're walked out (PROTECTED_ZONE_PUSH_*) and held at the edge, free to move
## anywhere outside it. false brings the freeze back. Unplaytested feel guesses.
const PROTECTED_ZONE := true
const PROTECTED_ZONE_BEHIND := 10.0         # m, the semicircle behind the kicker
const PROTECTED_ZONE_PERSONAL := 5.0        # m, all round
const PROTECTED_ZONE_PUSH_SPEED := 5.0      # m/s, the walk out of it
# 50 m penalty (FullGame._on_infringed): a hit on a player holding the ball
# under protection moves their mark this far toward the goal their team
# attacks — the real AFL distance — stopping this short of the goal line.
const FIFTY_METRE_PENALTY := 50.0          # m
const FIFTY_METRE_GOAL_LINE_SETBACK := 1.0 # m
# How long play stays dead before an infringement is awarded — longer than
# a ball-up's CENTRE_BOUNCE_DELAY because the hit still plays out
# (PlayerController._commit_foul): a ragdoll fall and get-up take ~1.8 s,
# and the award puts the fouled player on their feet at the spot.
const INFRINGEMENT_PAUSE_DURATION := 2.6  # s, unplaytested feel guess

# Smother (RB tap, not carrying — moved off X, which now always tackles;
# RB is shared with the ruck Hit-Out): closing down an opponent before their kick
# leaves the boot. SMOTHER_RADIUS is deliberately tighter than TACKLE_RADIUS
# — this has to be a genuine close-down, not a tackle with extra steps.
# Blocked at the boot means the ball barely moves, unlike a tackle's spill.
const SMOTHER_RADIUS := 1.1            # m
const SMOTHER_SPILL_SPEED := 1.5       # m/s

# Rebuilt from an instant "already within SMOTHER_RADIUS" check into a real
# committed dive at the kicker (PlayerController._update_smother/_try_
# smother_contact) — playtest feedback: "the X to smother does not dive the
# player onto the ground to smother the kick but rather knock the player
# over like tapping B" (that was Lunge tackle firing instead, on the same
# shared physical binding, because the old smother never actually moved —
# it only ever fired if you were already standing right on top of a kicker,
# which real play almost never lines up). Unlike Bump, this locks onto a
# specific target at launch (PlayerController._try_smother's own existing
# filter already has to find exactly one kick-aiming/mid-swing carrier to
# even trigger — "block THIS kick" is inherently targeted, not a swing at a
# spot) and re-aims at their live position every frame it's live, a
# stronger and more direct correction than Bump's own gentler assist.
const SMOTHER_COMMIT_RANGE := 3.0      # m — well beyond SMOTHER_RADIUS, close enough to require real anticipation of the kick
const SMOTHER_DIVE_SPEED := 9.0        # m/s — a genuine committed dive, just under BUMP_DASH_SPEED
# Raised from an original 0.4s after playtest feedback the dive "doesn't
# make the player dive at the ground towards oppositions player feet" —
# 0.4s wasn't enough window for the clip to actually reach the ground and
# read as a dive rather than a lunge. Matches ACTION_DURATION[SMOTHER_
# DIVE] exactly, same relationship every other paired duration in this
# file has.
const SMOTHER_DIVE_DURATION := 0.55    # s the dive overrides normal locomotion
const SMOTHER_DIVE_COOLDOWN := 0.6     # s between attempts — matches SPOIL_COOLDOWN, a committed tap, not a battering

# Intercept (RB, playtest 2026-11-18: "keep RB the smother and have it act as
# a steal if it is between a pass of the opponent's handball in the air").
# With no kicker to smother, RB while an opponent's handball is passing
# within INTERCEPT_COMMIT_RANGE (its path over the next INTERCEPT_LOOKAHEAD)
# steps in at INTERCEPT_STEP_SPEED toward where it passes, arms out, and
# takes the ball if it comes within INTERCEPT_REACH of the chest or a hand.
# Physics and timing, no roll (RULES_REFERENCE §3); a handball can't be
# marked, so it's a gather. Unplaytested feel guesses.
const INTERCEPT_COMMIT_RANGE := 3.0    # m, closest approach of the ball's path
const INTERCEPT_LOOKAHEAD := 0.8       # s of the ball's path considered
const INTERCEPT_MAX_HEIGHT := 2.8      # m, above this it's over your head
const INTERCEPT_STEP_SPEED := 6.0      # m/s
const INTERCEPT_DURATION := 0.45       # s
const INTERCEPT_COOLDOWN := 0.6        # s
const INTERCEPT_REACH := 1.3           # m, arms spread: wider than a catch

# Shepherd stance (LT held, not carrying; playtest 2026-11-18, board 6AA):
# a low crouch, arms out, the body keeps facing the way it faced while the
# feet go any way (the backpedal's frozen facing, with no turn-out), at
# SHEPHERD_SPEED. Unplaytested feel guesses.
const SHEPHERD_SPEED := 4.2            # m/s
const SHEPHERD_CROUCH_DEG := 32.0      # hip and knee bend
const SHEPHERD_LEAN_DEG := 14.0        # trunk forward
# 2026-11-26: "the players hands should be more like a T pose, reaching
# their arms and hands out as far as they can sideways ... when they are
# moving make their feet stances wider and their elbow joints straight".
# The arms are now set straight out (shoulder, elbow and wrist in one line)
# SHEPHERD_ARMS_DROP_DEG below horizontal and SHEPHERD_ARMS_AHEAD_DEG
# forward, whatever the run clip's arms were doing (it was 62° added on top
# of the clip's swinging, bent arms). Moving, the thighs spread a further
# SHEPHERD_STANCE_SPREAD_DEG at full SHEPHERD_SPEED.
const SHEPHERD_ARMS_DROP_DEG := 8.0
const SHEPHERD_ARMS_AHEAD_DEG := 6.0
const SHEPHERD_STANCE_SPREAD_DEG := 11.0
const SHEPHERD_BLEND_RATE := 10.0      # 1/s in and out


# ── Bump ─────────────────────────────────────────────────────────────
# LB hold + Right Stick flick (design brief priority 7): Madden's hit-stick
# model. A bump disrupts balance — knockback plus a short stun, or on a
# clean connect a full knockdown — it does not itself strip the ball the
# way a tackle does (real Aussie Rules: a legal bump can put a carrier off their
# line or to ground; dispossessing them is a tackle's job, not a bump's).
# Every number below is a physics-simulation parameter (impulse speed,
# cooldown, a detection cone/window), the same category SPOIL_IMPULSE_
# SPEED/TACKLE_SPILL_SPEED already are — none of them are Aussie Rules rule
# thresholds.
#
# CRITICAL, per the brief: dangerous/high contact needs a free-kick
# consequence under the real rules, and RULES_REFERENCE.md has zero
# numbers for that judgement (no distance/angle/force/timing threshold to
# call something "dangerous" by). That half is deliberately NOT built here
# — see PlayerController.bump_landed's own doc comment — rather than
# guessing a number and presenting it as an official rule.
#
# Rebuilt from an instant proximity+cone check into a real committed dash
# (PlayerController._update_bump/_try_bump_contact), the same "external
# velocity owns the body for a window" shape Slide's dive-in
# (TACKLE_SLIDE_DIVE_*) already uses — except a bump dash never locks onto
# a target first (direction comes straight from the flick gesture), so it
# can genuinely swing at empty air. BUMP_RANGE/BUMP_CONE_DEG keep their
# original meaning, just evaluated every physics frame the dash is live
# instead of once at the instant of the flick.
const BUMP_RANGE := 2.0                # m, contact range for an attempt to even register
const BUMP_CONE_DEG := 55.0            # deg the flick can be off dead-on the carrier and still count as aimed at them
# Faster than TACKLE_SLIDE_DIVE_SPEED (10.5) — the single fastest committed
# movement in the kit, matching the single biggest miss penalty below.
# Cut from an original 11.5/4.6m of travel after real playtesting reported
# the dash carrying the bumper "too far/fast" — still faster than a sprint,
# still the fastest committed move in the kit, just not a cross-field lunge.
const BUMP_DASH_SPEED := 9.5           # m/s
const BUMP_DASH_DURATION := 0.4        # s the dash overrides normal locomotion — ~3.8m of travel at BUMP_DASH_SPEED
# Real playtesting: the dash's direction was frozen at the exact instant of
# the flick and never corrected, so it almost never actually connected with
# a carrier who was still moving by the time the dash got there — "I cannot
# hit the other player over with the hit stick." Same fix kicks already have
# (KICK_AIM_ASSIST_*): a gentle homing correction while the dash is live,
# not a lock-on — see PlayerController._apply_bump_assist().
const BUMP_ASSIST_STRENGTH := 8.0      # per-frame turn rate toward the carrier, same shape as KICK_AIM_ASSIST_STRENGTH
const BUMP_ASSIST_CONE_DEG := 70.0     # deg — wider than BUMP_CONE_DEG (55) so assist can correct a somewhat-off flick, not just confirm an already-perfect one
const BUMP_ASSIST_RANGE := 7.0         # m — beyond BUMP_DASH_SPEED*BUMP_DASH_DURATION's own ~3.8m reach, so assist can pick up a target the dash is still closing on
# Also cut after the same report: a clean connect used to send the target
# sliding 5.5 m/s worth of ground, which read as flying rather than falling.
const BUMP_KNOCKBACK_SPEED := 3.0      # m/s, a clean connect
const BUMP_STUN_DURATION := 0.4        # s — the mistimed/glancing case only; shorter than TACKLE_STUN_DURATION, a stumble, not a wrap-up
const BUMP_COOLDOWN := 1.0             # s between attempts — a real commitment, not spammable
# "Add a bit of gravity" (playtest feedback: an all-horizontal slide read as
# floaty/unweighted) — a knockdown now gets a small vertical pop, then real
# gravity (Tuning.GRAVITY) pulls it back down over this window rather than
# the floor-snap bite in _physics_process instantly cancelling the hop the
# very next frame. See PlayerController._knockdown_hop_timer.
const BUMP_KNOCKDOWN_HOP_SPEED := 2.2      # m/s upward, on the instant of any bump-triggered knockdown
const BUMP_KNOCKDOWN_HOP_DURATION := 0.3   # s the floor-snap bite is suspended so the hop can actually arc
# A clean connect (see BUMP_APPROACH_DOT_MIN below) sends the carrier all
# the way down — reusing Action.KNOCKED_BACK's own fall/recover clip
# (mirrors Action.TACKLED's pose data but falls backward, facing unchanged
# — playtest feedback: a clean hit from the front was spinning the target
# 180° to face away before falling, when it should just go straight down
# onto their back — see that Action's own comment), so this has to cover
# the same window ACTION_DURATION[KNOCKED_BACK] does, exactly like TACKLE_
# STUN_DURATION does for ACTION_DURATION[TACKLED]. Same number as that
# constant (both clips share the same 1.3s length) but kept as its own
# named constant rather than aliased to it, since the two are conceptually
# independent — TACKLE_STUN_DURATION changing for tackle-specific reasons
# shouldn't silently retune Bump too.
const BUMP_KNOCKDOWN_STUN_DURATION := 1.3
# A clean bump on a ball-carrier now jolts the ball loose on the instant of
# the hit (playtest request: "they should drop the ball at the same time
# the animation plays"), spilling forward in the hit direction. A shade
# harder than TACKLE_SPILL_SPEED (3.0) — a hit-stick is a bigger collision
# than a wrap tackle. Same "invented physics parameter, not a rule number"
# category as TACKLE_SPILL_SPEED / SPOIL_IMPULSE_SPEED.
const BUMP_SPILL_SPEED := 4.0          # m/s the ball scatters at off a clean bump
# The whiff: the dash's own timer runs out with nobody ever found. Unlike
# Slide's dive-in (which just fizzles for free if it never reaches anyone
# — see _update_slide_dive), overcommitting a hit-stick swing at nobody
# costs the bumper the same Action.TACKLED knockdown a clean connect gives
# their target, plus real extra recovery on top: deliberately the single
# biggest miss penalty in the kit (bigger than TACKLE_SLIDE_MISS_STUN_
# DURATION's 1.3s, previously the record holder — see that constant's own
# updated comment) — the bigger the swing, the bigger the whiff.
const BUMP_MISS_STUN_DURATION := 2.0   # s
# "Timing relative to the ball carrier's approach determines the outcome"
# (design brief): a bump landed while the carrier is genuinely closing on
# the bumper is clean (full knockdown); one landed on a carrier who isn't
# closing (stationary, or moving away) still connects if in range/cone,
# but glances rather than connects properly — knockback and a brief stun,
# no clip.
const BUMP_APPROACH_DOT_MIN := 0.1     # carrier velocity . (toward bumper) at/above this = clean timing
const BUMP_MISTIMED_SCALE := 0.35      # knockback/stun fraction applied when timing wasn't clean

# Flick-gesture detection (design brief: "nothing equivalent currently
# exists" — held-axis reads and tap-edges are the only two input shapes
# InputManager had before this). A flick is the stick sweeping from near-
# neutral to a strong deflection inside FLICK_WINDOW — the shape a real
# hit-stick swing actually has — not just "the stick happens to be pushed"
# the way get_look_vector() reports every frame regardless of how it got
# there. See InputManager.flick_vector().
const FLICK_WINDOW := 0.15             # s the sweep has to complete within

# Switch on defence (6AB, playtest 2026-11-11: "LB the default change-player
# on defence"). LB is also bump stance (hold + right-stick flick), so the
# switch fires on a TAP: released within this long with no flick while held.
# A held LB, or one that flicked, is a bump and never switches.
const DEFENCE_SWITCH_TAP_MAX := 0.25   # s; unplaytested feel guess

# Fend-off, "don't argue" (6Y, playtest 2026-11-11: "RB in play with the
# ball is a palm"). RB while carrying puts a straight arm out for
# FEND_DURATION. A tackle that lands in that window from inside FEND_ARC_DEG
# of the carrier's facing has its balance loss b cut by FEND_B_CUT, so its
# p_break (1 - b) rises and more tackles break. Still the tackle model's
# comparison against TACKLE_*_BREAK_P, never a roll (RULES_REFERENCE §3).
# A fended Slide is judged on TACKLE_LUNGE_BREAK_P, not its own 0.95: the
# straight arm keeps the wrap from closing, so it's only as good as a
# strip. Without that a fend could never break a Slide (the AI's only
# tackle): measured, b cut by 0.45 still left every Slide in a 28-hit grid
# held. With it, a fend breaks a soft or glancing front-on tackle and a
# hard square one (about 4 m/s closing or more) still holds.
# A fended tackler who breaks is also shoved back FEND_PUSH_SPEED. From
# behind (outside the arc) a fend does nothing: you can't fend what you
# can't reach. All unplaytested feel guesses.
const FEND_DURATION := 0.45
const FEND_COOLDOWN := 1.2
const FEND_ARC_DEG := 100.0
const FEND_B_CUT := 0.35
const FEND_PUSH_SPEED := 2.0
const FEND_TARGET_RANGE := 2.2        # m: the arm goes to an opponent this close
# The palm in the chest (playtest 2026-11-16: "I want to see my player put
# a hand in the opponent's chest and push them back"). While the fend is
# out, the first opponent inside FEND_CONTACT_REACH (centre to centre,
# inside FEND_ARC_DEG of the facing) who isn't already diving, held or
# knocked is pushed back at FEND_SHOVE_SPEED times the fender's mass over
# theirs (clamped to FEND_SHOVE_MASS_RATIO) and is off balance for
# FEND_SHOVE_STUN, long enough that they can't tackle straight back. One
# per press. Physical and deterministic, never a roll. All unplaytested
# feel guesses.
const FEND_CONTACT_REACH := 1.25      # m: an arm's length plus two half-bodies
const FEND_SHOVE_SPEED := 3.0         # m/s back, at even mass
const FEND_SHOVE_MASS_RATIO := Vector2(0.7, 1.35)
const FEND_SHOVE_STUN := 0.4          # s

# Fend, second pass (playtest 2026-12-28: "use the left hand if the player is on
# the left, make it actually push off the player more and we see the defence get
# pushed back"). Three switches, each back to the 2026-11-16 behaviour when off:
#  FEND_SIDE_HAND   the hand on the opponent's side goes out (the left arm to a
#                   man on the left, the right to one on the right) and the ball
#                   sits in the other. Held for the whole fend, so it can't swap
#                   hands as the defender swings across.
#  FEND_STRIKE      the arm no longer just blends in: the palm starts cocked
#                   FEND_COCK_BACK m from the shoulder and drives out to the
#                   chest in FEND_STRIKE_TIME, the trunk twisting FEND_TWIST_DEG
#                   to put that shoulder forward and tipping FEND_LEAN_DEG into
#                   the man (ease out with the arm), and the shove lands when
#                   the palm gets there (FEND_SHOVE_AT into the fend) rather
#                   than on the first frame. Models in FEND_STRIKE_MODELS only
#                   (8thbuild, 9thbuild: the body work is gated, 2026-12-15).
#  FEND_SHOVE_STRONG the shove itself: FEND_SHOVE_SPEED_STRONG (not _SPEED) and
#                   a softer decay (FEND_SHOVE_BRAKE m/s^2 for FEND_SHOVE_PUSH_TIME
#                   instead of BRAKING 14), so the defender is driven back
#                   ~1.2 m, not 0.3 m, and off balance FEND_SHOVE_STUN_STRONG.
#                   Physical and deterministic, still never a roll.
# All unplaytested feel guesses.
const FEND_SIDE_HAND := true
const FEND_STRIKE := true
const FEND_STRIKE_MODELS: Array[String] = ["8thbuild", "9thbuild", "10thbuild"]
const FEND_SIDE_LOOK := 4.0           # m: who the hand is chosen by, before the arm's own range reaches him
const FEND_STRIKE_TIME := 0.12        # s, cocked to locked out
const FEND_COCK_BACK := 0.42          # m: where the palm starts from the shoulder
const FEND_TWIST_DEG := 18.0
const FEND_LEAN_DEG := 9.0
const FEND_SHOVE_AT := 0.09           # s into the fend the palm lands (FEND_STRIKE)
const FEND_SHOVE_STRONG := true
const FEND_SHOVE_SPEED_STRONG := 4.4  # m/s back, at even mass
const FEND_SHOVE_STUN_STRONG := 0.5   # s
const FEND_SHOVE_BRAKE := 8.0         # m/s^2: the shove's own decay (BRAKING is 14)
const FEND_SHOVE_PUSH_TIME := 0.6     # s the softer decay lasts after a shove

# Fend, third pass (2026-12-29, after watching real ones: "the hand goes onto the chest of
# the man coming at you, it stops him, and sends him back slowly"). The second pass's shove
# was a pop: the arm drew back, the man was thrown away at 4.4 m/s and the palm was left
# in the air. FEND_LOCK makes it a hold instead, in three beats:
#  1. the palm LANDS when the hand is really on his chest (the arm's own reach, FEND_PALM_TOUCH
#     from the chest surface), not when two body centres happen to be 1.25 m apart, so a
#     man who is still running in is met by an arm that is out and waiting;
#  2. he is ARRESTED: the speed he came in at is taken out over FEND_ARREST_TIME (a stop, not a
#     rebound), his trunk lurching on into the palm and rocking back (take_knock);
#  3. he is walked BACK, slowly: up to FEND_PUSH_BACK m/s (at even mass) over the rest of
#     FEND_LOCK_TIME, easing in and out, facing the carrier the whole way, the palm following
#     his chest. The carrier is held to his back speed plus FEND_CARRIER_CREEP (between
#     FEND_CARRIER_SPEED_MIN and FEND_CARRIER_SPEED: a straight arm against a running man
#     costs pace) and the hold lets go when the arm has folded (FEND_LOCK_MIN_GAP) or the
#     time is up. He is still off balance FEND_AFTER_STUN after.
# Models in FEND_STRIKE_MODELS only; the others keep the shove above. Physical and
# deterministic, never a roll. All unplaytested feel guesses.
const FEND_LOCK := true
const FEND_LOCK_TIME := 0.95          # s the palm stays on his chest once it lands
const FEND_PALM_TOUCH := 0.30         # m from the palm to his chest surface: it has landed
# The wrist is held this far off the chest (on top of CONTACT_HANDS_SURFACE, the chest bone to the
# shirt) so the hand lies ON the chest and the fingers do not go through it (playtest 2026-12-30,
# "in the 2nd angle I literally see the hand go inside his chest"): the IK aims the wrist, and the
# hand is about a hand's length beyond it. Strike models only. Unplaytested feel guess.
const FEND_PALM_STANDOFF := 0.10
# Where on him the palm goes: FEND_PALM_DROP below the chest bone (the middle of the chest, not the collarbone)
# and on the side of him that faces the carrier's body (not toward the carrier's shoulder: a man on one side
# of the run was being touched on his flank, behind his own arm). Strike models only; unplaytested.
const FEND_PALM_DROP := 0.12
const FEND_ARREST_TIME := 0.07        # s to take his closing speed out
const FEND_PUSH_BACK := 2.4           # m/s, peak, at even mass
const FEND_CARRIER_SPEED := 2.4       # m/s, the most the carrier's run is held to while the palm is on
const FEND_CARRIER_SPEED_MIN := 1.4   # m/s, the least: he is held to the man's back speed plus
const FEND_CARRIER_CREEP := 0.0       # m/s on top of it: he leans on the arm, no more, so he is not walked into the man
const FEND_CARRIER_BRAKE := 30.0      # m/s^2 he comes down to it at
const FEND_LOCK_MIN_GAP := 0.66       # m centre to centre: closer and the arm has folded, let go
const FEND_AFTER_STUN := 0.3          # s he is still off balance after the hold
const FEND_KNOCK_SPEED := 2.4         # m/s: the trunk's knock at the landing, at even mass
const FEND_LOCK_LURCH := 0.35         # share of his running pace the trunk carries on at when the legs stop
# The hold ends with the arm still out and him going back (playtest 2026-12-29, "show the tackler
# pushed back further, the hand no longer on his chest"): when the time is up the palm lets go and
# a last shove of FEND_RELEASE_PUSH m/s carries him off it (braked at FEND_RELEASE_BRAKE, about a metre,
# facing the carrier while it lasts), while the carrier is held to FEND_RELEASE_CARRIER m/s for
# FEND_RELEASE_TIME so the gap really opens and the arm is clear of his chest, then runs on. Unplaytested
# feel guesses.
const FEND_RELEASE_PUSH := 2.6          # m/s
const FEND_RELEASE_BRAKE := 3.5         # m/s^2: 2.6 m/s stops in about a metre
const FEND_RELEASE_TIME := 0.7          # s the carrier is held back after the palm lets go
const FEND_RELEASE_CARRIER := 0.9       # m/s

# Fend, fourth pass (2026-12-30, the playtest note on the Day 23 long video: "the open palm must land
# on the chest, not the fingertips or the edge of the hand", "fix the hand clipping between players",
# "the tackler should stumble and fight to regain balance, not just backpedal, with natural forward arm
# movement as his momentum is interrupted"). fend_contact_probe measured the third pass: the palm's normal
# was 100 degrees off his chest (the hand edge-on, the fingers 16 cm into the shirt, because the IK
# only aimed the wrist), his own run-swing arms sat in front of his chest where the palm lands (the
# 3:22 overlap), and his trunk never rocked back more than 7 degrees: he stopped and walked off
# upright. Real ones (the 2026 Grand Final highlights, docs/REAL_AFL_CONTACT_2026.md): a shove
# lands, the receiver's trunk rocks back 15-20 degrees, one or two short steps, the arms come out once,
# balance back in 0.3-0.5 s. Models in FEND_STRIKE_MODELS only. All unplaytested feel guesses.
#  FEND_PALM_FLAT        the carrier's hand is turned so the palm's normal faces his chest (fingers straight
#                        up, like a stop sign) and the wrist is put where that palm lies on the shirt
#                        FEND_PALM_AIR off it: the whole palm on him, not the fingers or the edge. The
#                        hand's own thickness is FEND_PALM_THICK (the palm's surface from its centre line).
#  FEND_STUMBLE          he is walked back in short stepping surges (FEND_STUMBLE_STEPS: [start s, length s,
#                        share of the push]) with the legs nearly planted between them (FEND_STUMBLE_FLOOR),
#                        not one smooth back-pedal, about the same distance in all.
#  FEND_HELD_ROCK_*      his trunk rocks back FEND_HELD_ROCK_DEG (at the full closing speed) as he is stopped:
#                        up in about FEND_HELD_ROCK_RISE s, gone in about FEND_HELD_ROCK_FALL s more. Animated
#                        on the spine (the physics trunk's knock only ever moved it 2-4 degrees: the legs
#                        hold the hips), so it works whether the trunk is on physics or not.
#  FEND_HELD_ARMS        his arms swing once as he is stopped: the upper arms turned on top of the clip (so
#                        the elbows keep its bend) FEND_HELD_ARMS_FLEX_DEG forward and FEND_HELD_ARMS_ABDUCT_DEG
#                        out to the side, scaled by how fast he was running in (full at
#                        FEND_HELD_ARMS_FULL_SPEED m/s), the forward part shrinking to a tenth as the two
#                        chests close (full when the carrier's chest is FEND_HELD_ARMS_ROOM_FROM +
#                        FEND_HELD_ARMS_ROOM_SPAN m ahead of him, a tenth at FEND_HELD_ARMS_ROOM_FROM: the
#                        carrier's arm is between them). Up in FEND_HELD_ARMS_RISE s, held to
#                        FEND_HELD_ARMS_HOLD, back down by FEND_HELD_ARMS_END: one swing, no flailing. (An IK
#                        aimed at points beside the carrier was tried first; it bent the elbows into a
#                        chicken wing and a clutched chest.)
const FEND_PALM_FLAT := true
const FEND_PALM_AIR := 0.02             # m, the palm's surface off his shirt (the chest's pecs stand 1.2 cm proud of the ring)
const FEND_PALM_THICK := 0.036          # m, the palm's surface from the hand's centre line (ArmGuard's palm sphere)
const FEND_STUMBLE := true
const FEND_STUMBLE_STEPS: Array = [[0.06, 0.32, 1.0], [0.40, 0.28, 0.62], [0.70, 0.24, 0.30]]
const FEND_STUMBLE_FLOOR := 0.22        # share of the push the legs still shuffle at between the surges
const FEND_HELD_ROCK_DEG := 14.0
const FEND_HELD_ROCK_RISE := 0.06       # s
const FEND_HELD_ROCK_FALL := 0.20       # s
const FEND_HELD_ARMS := true
const FEND_HELD_ARMS_FLEX_DEG := 30.0
const FEND_HELD_ARMS_ABDUCT_DEG := 35.0
const FEND_HELD_ARMS_ROOM_FROM := 0.60  # m
const FEND_HELD_ARMS_ROOM_SPAN := 0.45  # m
const FEND_HELD_ARMS_FULL_SPEED := 4.0
const FEND_HELD_ARMS_RISE := 0.10
const FEND_HELD_ARMS_HOLD := 0.35
const FEND_HELD_ARMS_END := 0.70

# Juke and spin (2026-12-09; MECHANICS_AUDIT B3, "Madden's juke"). A carrier
# flicks the RIGHT stick: sideways to the heading = a juke (a hard cut off
# the run), back toward where they came from = a spin. Forward does nothing.
# Both are ball-carrier only, need a run to cut off (EVADE_MIN_SPEED), and
# are committed: a velocity override like Slide's dive or the bump dash, not
# a nudge on the stick. Neither is a roll; both are a timing window against
# the tackle that lands inside it, which is how a human beats a dive that's
# already committed (a Slide dive's line is frozen at launch).
#  JUKE: the heading swings EVADE_ANGLE_DEG onto the cut at EVADE_TURN_RATE
#  and holds EVADE_SPEED_KEEP of the run for EVADE_DURATION. A tackle landing
#  from EVADE_SLIP_FROM to EVADE_SLIP_TO into the cut, from in front or the
#  side (inside EVADE_SLIP_ARC_DEG of the run before the cut) and not from
#  the side the carrier is cutting into (EVADE_SLIP_MAX_SIDE = how far round
#  to that side counts, as a dot), whiffs. A Slide whiff stuns the tackler
#  (TACKLE_SLIDE_MISS_STUN_DURATION), the reward for the read. A tackler
#  behind, or on the cut side, still gets there.
#  SPIN: the body turns a full circle (the rig's yaw, PlayerAnimation) while
#  the path curves SPIN_CURVE_DEG toward the side away from the nearest
#  opponent within SPIN_AWAY_RANGE (else the side the flick leans) at
#  SPIN_SPEED_KEEP of the run. A tackle landing from SPIN_ROLL_FROM to
#  SPIN_ROLL_TO has its balance loss b cut by SPIN_B_CUT from ANY direction
#  and is judged as a strip (like a fended Slide), so it breaks rather than
#  holds. Costs more than the juke: slower, longer, a long cooldown, and a
#  mistimed one is 0.5 s of lost pace.
# All unplaytested feel guesses.
const JUKE_ENABLED := true
## The right-stick flick only jukes or spins while the bump-stance button (LB,
## `L` on the keyboard) is held, and while it's held with the ball the stick
## doesn't turn the camera (playtest 2026-12-17: turning the 3rd-person camera
## with the ball juked by accident). false = the bare flick of 2026-12-09.
const JUKE_NEEDS_LB := true
const EVADE_MIN_SPEED := 2.0           # m/s: below this there's no run to cut
const EVADE_FORWARD_DEAD_DEG := 30.0   # a flick this close to the heading does nothing
const SPIN_BACK_DEG := 140.0           # a flick this far round from the heading is a spin
const EVADE_ANGLE_DEG := 60.0
const EVADE_TURN_RATE := 720.0         # deg/s onto the cut
const EVADE_DURATION := 0.30           # s
const EVADE_SPEED_KEEP := 0.85
const EVADE_COOLDOWN := 1.0            # s
const EVADE_SLIP_FROM := 0.04          # s into the cut
const EVADE_SLIP_TO := 0.26
const EVADE_SLIP_ARC_DEG := 100.0
const EVADE_SLIP_MAX_SIDE := 0.5
const SPIN_DURATION := 0.5             # s
const SPIN_SPEED_KEEP := 0.7
const SPIN_CURVE_DEG := 35.0
const SPIN_COOLDOWN := 2.5             # s
const SPIN_ROLL_FROM := 0.08           # s into the spin
const SPIN_ROLL_TO := 0.40
const SPIN_B_CUT := 0.55
const SPIN_AWAY_RANGE := 6.0           # m
const SPIN_YAW_FOLLOW := 30.0          # 1/s: how tightly the rig's yaw follows the spin (PlayerAnimation)

# The juke as a step (playtest 2026-12-28: "make the side step more of a juke/
# step instead of just a change of direction; one leg should go out further to
# one side and then step hard; use Madden's juke"). Pure animation on top of the
# cut above, whose path, pace and slip windows are untouched: the foot on the
# cut side reaches JUKE_STEP_OUT m out past the line of the run and plants
# (a lift and a drop, JUKE_STEP_LAND of the way into the cut), holds that spot
# while the body is driven over it (hips down JUKE_STEP_DROP m and shifted
# JUKE_STEP_SHIFT m toward it, the trunk banked JUKE_STEP_BANK_DEG and tipped
# JUKE_STEP_LEAN_DEG into the cut), then lets go, by JUKE_STEP_PUSH of the cut at
# the latest or as the hips go JUKE_STEP_LET_GO m past it (a fast cut clears the
# foot sooner), and the leg comes back to the clip over JUKE_STEP_TAIL s (the push-off). Models in
# JUKE_STEP_MODELS only. All unplaytested feel guesses.
const JUKE_STEP := true
# The juke as a real SIDE STEP (playtest 2026-12-29: "it just turns direction; it
# should step out with one leg far to the opposite side, then push off it,
# staying straight"). With JUKE_SIDESTEP the cut stops being a turn: the body
# keeps facing the way it runs, the foot on the side OPPOSITE the cut reaches
# JUKE_SIDESTEP_OUT out and plants (done by JUKE_STEP_PLANT of EVADE_DURATION),
# and the push off it carries the body JUKE_STEP_LATERAL m across to the cut
# side while the run carries on straight ahead at EVADE_SPEED_KEEP, so the line
# is the run's own, one step over. The animation (JUKE_STEP, the models in
# JUKE_STEP_MODELS) is the same step: wide opposite foot, hips over it, a trunk
# that stays square, then the foot drives and lets go as the hips clear it
# (JUKE_SIDESTEP_LET_GO m from the plant, measured along the cut). The tackler's
# slip window moves to where the body really is across (JUKE_STEP_SLIP_FROM/TO).
# false = the 60-degree turn of 2026-12-09 and its same-side step. All
# unplaytested feel guesses.
const JUKE_SIDESTEP := true
const JUKE_STEP_PLANT := 0.37          # share of EVADE_DURATION the foot is down by; the push starts
const JUKE_STEP_LATERAL := 1.2         # m the push carries the body across
const JUKE_STEP_SLIP_FROM := 0.08      # s into the step: the foot is out and the body is about to go across
const JUKE_STEP_SLIP_TO := 0.26
const JUKE_SIDESTEP_OUT := 0.75        # m the stepping foot reaches out opposite the cut
const JUKE_SIDESTEP_DROP := 0.12       # m the hips sink over it
const JUKE_SIDESTEP_SHIFT := 0.18      # m the hips move toward the planted foot
const JUKE_SIDESTEP_BANK_DEG := 5.0    # the trunk dips toward the plant (never into the cut)
const JUKE_SIDESTEP_LEAN_DEG := 6.0
const JUKE_SIDESTEP_LET_GO := Vector2(0.90, 1.30)  # m the hips have gone from the plant: the foot starts / finishes letting go
const JUKE_STEP_MODELS: Array[String] = ["8thbuild", "9thbuild", "10thbuild"]
const JUKE_STEP_OUT := 0.55            # m out from the hips, across the run
const JUKE_STEP_AHEAD := 0.10          # m of the plant ahead of the hips
const JUKE_STEP_LIFT := 0.14           # m the foot rises on its way out
const JUKE_STEP_LAND := 0.33           # share of EVADE_DURATION the foot lands by
const JUKE_STEP_PUSH := 0.70           # share it lets go at, at the latest
const JUKE_STEP_LET_GO := Vector2(0.10, 0.55)  # m the hips have gone past the plant: foot starts / finishes letting go
const JUKE_STEP_TAIL := 0.12           # s the pose takes to settle after
const JUKE_STEP_DROP := 0.09           # m the hips sink
const JUKE_STEP_SHIFT := 0.14          # m the hips move toward the planted foot
const JUKE_STEP_BANK_DEG := 9.0
const JUKE_STEP_LEAN_DEG := 7.0

# Fist the ball away (6Y: "RB in a mark contest you might not win is a
# fist-away, like the ruck tap"). The ruck tap's own leap (HIT_OUT, with its
# drift under the ball) and reach, then a punch: harder and flatter than the
# ruck palm, so it clears the contest. Unplaytested feel guesses.
const FIST_SPEED := 9.0               # m/s, horizontal
const FIST_UP_SPEED := 2.0            # m/s
# How close the ball has to come to the punching hand or the chest-height
# hands, any frame of the leap: the (Y) mark's own reach, so a fist meets
# what a contested mark could have.
const FIST_REACH := MARK_CATCH_RADIUS * MARK_AGGRESSIVE_REACH_SCALE + MARK_ASSIST_RADIUS_BONUS

# Snap and banana kicks (6Z, playtest 2026-11-11: "hold LB while kicking;
# the kick is chosen by the player's direction and kicking foot"). A kick
# aimed across the body to the side away from the kicking foot (a right
# footer aiming left of where they're running) by at least
# KICK_SNAP_MIN_ANGLE is a SNAP: struck side-on, flatter and softer, with the
# most sidespin. Anything else with LB held is a BANANA: closer to a normal
# kick, with less bend, off the outside of the boot. The two bend opposite
# ways: a right foot's snap hooks right to left (the inside of the boot), its
# banana swings left to right, away from the body, which is what makes it
# the kick from the wrong pocket. A left foot mirrors both. (Until
# 2026-11-12 the banana spun the snap's way and bent toward the body.) Most
# of the punt's backspin goes, since the ball is struck across rather than
# through.
# Unplaytested feel guesses.
const KICK_SNAP_MIN_ANGLE := 45.0       # deg between aim and run direction
const KICK_SNAP_SPIN := 60.0            # rad/s about vertical
const KICK_SNAP_SPEED_SCALE := 0.85
const KICK_SNAP_ELEVATION_DROP := 8.0   # deg flatter
const KICK_BANANA_SPIN := 45.0
const KICK_BANANA_SPEED_SCALE := 0.92
const KICK_BANANA_ELEVATION_DROP := 3.0
const KICK_CURVE_BACKSPIN_KEEP := 0.3
const FLICK_MIN_MAGNITUDE := 0.75      # deflection that counts as "the flick landed"
const FLICK_NEUTRAL_MAGNITUDE := 0.30  # deflection below this counts as "was neutral"
## A flick within this long of letting a strong deflection go, more than
## FLICK_REBOUND_ANGLE away from it, is the stick springing back, not a
## flick (InputManager._update_flick). Unplaytested guesses.
const FLICK_REBOUND_WINDOW := 0.25     # s
const FLICK_REBOUND_ANGLE := 110.0     # deg


# ── Marking / aerial contests ────────────────────────────────────────
# Three-tier contextual catch (design brief priority 2): Safe (A) is the
# generous, reliable default; Running/RAC (X) trades security for keeping
# your stride; Aggressive/Spectacular (Y) is a real committed jump with the
# tightest margin for error. None of these roll dice — every outcome is a
# reach-radius/timing test against the ball's actual position at the
# moment of resolution, matching RULES_REFERENCE.md §3's "physical, not a
# probability table" stance, the same one tackling already follows.

# Real Aussie Rules rule: a kick has to travel this far, uninterrupted (not touching
# the ground or another player), before a catch counts as a legal mark
# rather than just a possession. The same number is also the real trigger
# distance for stand-the-mark (RULES_REFERENCE.md's existing entry for this
# name) — one rule, two consequences, so it stays one constant.
const MARK_STAND_MIN_DISTANCE := 15.0   # m

# How long a legal mark protects its taker from being tackled, counted down
# in PlayerController._protected_timer and cleared early the instant they
# dispose. RULES_REFERENCE.md's MARK_HOLD_DURATION.
const MARK_HOLD_DURATION := 5.0         # s

# Walking back from the mark. A player who takes a legal mark retreats before
# they can kick or play on, backing away from the contest to give themselves a
# run-up (playtest: "they basically have to move backwards about 5m then they
# can do the rest of the kicking animation or play on"). Not a rule with a
# number: the real rule is the mark is taken where it was caught and the kicker
# may retreat as far as they like. The retreat is along the team's own
# defensive direction (away from the goal being attacked). Comfortably inside
# MARK_HOLD_DURATION above, so the protection outlasts the walk-back.
#
# Raised 5 -> 7.5 m, a touch brisker (3.4 -> 4.0 m/s, ~1.9 s): playtest
# 2026-10-27, "make player come back a bit further so they don't kick into
# player on mark".
const MARK_RETREAT_DISTANCE := 7.5      # m, unplaytested feel guess
const MARK_RETREAT_SPEED := 4.0         # m/s — a deliberate walk back
## The walk-back keeps the run's momentum (2026-12-19, Build 9 brief: "a player
## sprinting at full speed should not instantly change direction"). It used to
## set the backward walk on the frame of the take: a Y mark at 8.4 m/s was
## walking back at 1.9 m/s half a second later and had run 0.0 m past the mark
## (scenes/dev/mark_style_check.tscn). Now the run brakes out first at
## MARK_RETREAT_BRAKE (the player still facing the way he ran, so the braking
## posture plays), a leap keeps its pace in the air (AIR_ACCELERATION), then
## he turns to face goal and backs away at BACKPEDAL_ACCELERATION, easing to a
## stop on the spot. Running on past the mark adds to the walk-back, up to
## MARK_RETREAT_MAX_EXTRA, so the kicker still ends MARK_RETREAT_DISTANCE behind
## it. He faces the run until he's under MARK_RETREAT_FACE_RUN_SPEED. A sprint
## mark costs about a second more before the kick. Unplaytested feel guesses;
## false = the old one-frame reversal.
const MARK_RETREAT_BRAKE_OUT := true
const MARK_RETREAT_BRAKE := 8.0          # m/s^2: 8.4 m/s to a stop in ~1 s, ~4.4 m
const MARK_RETREAT_MAX_EXTRA := 3.0      # m
const MARK_RETREAT_FACE_RUN_SPEED := 2.5 # m/s
## Sprinting off cancels the walk-back and plays on (2026-12-22: "after I take a
## mark and my player is walking back I should be able to cancel out and play on
## if I try and sprint away"). Sprint held with the stick pushed this far. Playing
## on forfeits the mark's protection, exactly as a kick or handball does, so the
## man on the mark and the zone around the kicker are released. Human only.
const MARK_RETREAT_CANCEL_STICK := 0.5

# The set shot routine (playtest 2026-10-27): "the player should come back
# a little bit further from the mark and ... do a small walk up before
# kicking it ... so I aim, trigger the kick and kick but before it kicks
# make the player walk a few steps." Lining the shot up
# (_arm_goal_set_shot) walks the kicker RETREAT_EXTRA further back along
# the line from goal, the way a kicker paces out their run-up. The kick
# button then starts the run-up instead of the kick: RUN_UP_DISTANCE along
# the aim, from a walk to a jog (RUN_UP_SPEED, start and end), and the kick
# begins at its end. The kick doesn't take the run-up's momentum: what
# flies is the path the stance's trajectory cue showed. Unplaytested feel
# guesses.
const SET_SHOT_RETREAT_EXTRA := 3.0             # m
const SET_SHOT_RUN_UP_DISTANCE := 3.0           # m, ~1 s
const SET_SHOT_RUN_UP_SPEED := Vector2(2.0, 4.4)  # m/s at its start and end

# Set shot for goal: pressing goal_set_shot while still under mark/free-kick
# protection (_protected_timer > 0) and within this distance of the goal
# line lines up a kick aimed dead at goal instead of wherever the camera
# happens to be looking. 55m is comfortably inside AFL kicking range.
const GOAL_SET_SHOT_MAX_DISTANCE := 55.0   # m from the goal line

# Shot clock for a set shot. Arming goal_set_shot re-grants protection for
# this long (PlayerController._arm_goal_set_shot), so the kicker can't be
# tackled while lining up. Before this the set shot only had whatever was
# left of MARK_HOLD_DURATION after the 1.5s walk-back, about 3.5s, and the
# playtest got tackled mid-routine ("I didn't have 20s to kick the goal
# before play on"). Real AFL is 30s; 20s is the playtest's own number.
# When it runs out protection lapses, which is this project's "play on".
const SET_SHOT_CLOCK := 20.0   # s

# Kick after the siren (FullGame._update_after_siren): the longest the
# quarter waits on the ball once it has been kicked, in case it neither
# lands, scores, goes out nor gets caught (a ball stuck on someone).
# Comfortably longer than any kick's flight.
const AFTER_SIREN_MAX_FLIGHT := 6.0   # s

# A mark taken before the siren is kicked after it, however long the kick takes
# to line up (2026-12-28 playtest: "I took a mark before the siren, then it went.
# I went into the goal kick feature, but it didn't let me take the shot"). The
# siren kick used to need the mark's 5 s of tackle protection (MARK_HOLD_DURATION)
# to be running, and a shot lined up with the walk-back, the Y sweep and the aim
# outlasts it. Now the entitlement is the mark itself, for SET_SHOT_CLOCK, as long
# as he is still on it (within AFTER_SIREN_MARK_MAX_OFF of where he caught it:
# the walk-back, its run-on, the set shot's extra step back and its run-up, plus
# a couple of metres). Pressing Y starts the set-shot clock afresh
# (GOAL_KICK_STARTS_SET_SHOT_CLOCK), as goal_set_shot always did. false for both
# = the old protection-only rule. Unplaytested feel guesses.
const AFTER_SIREN_MARK_ENTITLEMENT := true
const AFTER_SIREN_MARK_MAX_OFF := MARK_RETREAT_DISTANCE + MARK_RETREAT_MAX_EXTRA \
	+ SET_SHOT_RETREAT_EXTRA + SET_SHOT_RUN_UP_DISTANCE + 2.0   # m
const GOAL_KICK_STARTS_SET_SHOT_CLOCK := true

# A legal mark inside this range may be turned into a set-shot presentation.
# 60m is the requested maximum and is within the measured full-charge range
# of the physical kick model above; it is a presentation gate, never a
# scripted scoring or range rule.
const GOAL_KICK_MAX_RANGE := 60.0       # m from the attacking goal line
const GOAL_KICK_CAMERA_SWEEP_DURATION := 0.55  # s, wide/match view -> behind-kicker view

# The man on the mark (PlayerController._apply_stand_the_mark) is the
# nearest opponent when the mark is taken, placed a metre goal-side of the
# mark-taker so their capsules don't overlap. They JOG onto that spot
# under real movement (velocity + move_and_slide, so it collides and the
# run clip plays) rather than being slid onto it — at 18-a-side the
# "nearest" opponent can be 15-20 m away, and the old fast position-slide
# hauled them across the ground. MARK_STAND_ARRIVE_RADIUS is where the jog
# stops and the exact hold takes over. Neither is a rule number —
# feel/readability values, same category as the retreat walk-back above.
# 6X (playtest 2026-11-11): he now stands on the exact spot, so the offset
# is 0. Collision with the retreating taker, not this offset, keeps the two
# capsules apart (see PlayerController._apply_stand_the_mark).
const MARK_STAND_GOAL_SIDE_OFFSET := 0.0   # m goal-side of the mark; 0 = on it
const MARK_STAND_JOG_SPEED := JOG_SPEED    # m/s onto the mark — a jog, not a drag
const MARK_STAND_ARRIVE_RADIUS := 0.3      # m — close enough, snap and hold
# Playtest 2027-01-02: "they get slid over ... get up then walk over". Nobody
# goes to the mark until they are on their own feet (PlayerController.
# is_on_own_feet), and inside MARK_STAND_WALK_WITHIN of it they walk.
const MARK_STAND_WALK_SPEED := 2.4         # m/s, a brisk walk
const MARK_STAND_WALK_WITHIN := 6.0        # m; further than this they jog first
# The same for the free kick's taker (FullGame): the stoppage waits until they
# are up, up to RESTART_WAIT_MAX past its usual length, and within
# RESTART_WALK_MAX of the spot they walk onto it. Further (a 50 m penalty)
# they are placed on it once up.
const MARK_STAND_UP_GRACE := 2.5           # s the man on the mark still has once up
const RESTART_WALK_MAX := 9.0              # m
const RESTART_WAIT_MAX := 5.0              # s

# ── Marking jostle (Jostle; playtest 2027-01-02) ─────────────────────
# LT held by an opponent in a marking contest: the body goes to them and the two
# fight for position, shoulder to shoulder, hands in their back, or backing in.
# All unplaytested feel guesses.
const JOSTLE_ENABLED := true
const JOSTLE_BALL_RADIUS := 14.0           # m: a kick coming down this close is a contest
const JOSTLE_CONTEST_HEIGHT := 2.0         # m, the height the drop point is read at
const JOSTLE_KICK_MIN_RANGE := MARK_STAND_MIN_DISTANCE   # a kick lined up further off than this
const JOSTLE_ENGAGE_RANGE := 3.2           # m to an opponent to lock on
const JOSTLE_BREAK_RANGE := 4.0            # m, and they are clear
const JOSTLE_BODY_GAP := 0.66              # m front or behind (capsules touch at 0.70)
const JOSTLE_SHOULDER_GAP := 0.68          # m side by side
const JOSTLE_FRONT_DOT := 0.55             # how squarely in line counts as front or behind
const JOSTLE_SPOT_HYSTERESIS := 0.15
const JOSTLE_PULL_GAIN := 5.0              # 1/s toward the spot
const JOSTLE_PULL_SPEED := 3.5             # m/s, at most
const JOSTLE_MOVE_SPEED := 2.2             # m/s the stick adds
const JOSTLE_CONTACT := 0.95               # m: inside this the push is on
const JOSTLE_PUSH_SPEED := 2.0             # m/s the pair moves at a total mismatch
const JOSTLE_STICK_DRIVE := 0.7            # share added by pushing the stick into them
const JOSTLE_GIVE := 0.5                   # and lost by pulling off
const JOSTLE_FRONT_LEVERAGE := 1.2         # backed in, low and wide
const JOSTLE_BEHIND_LEVERAGE := 1.0        # reaching with the hands
const JOSTLE_PARTNER_SPEED := 0.65         # the other body's run while wrestled
const JOSTLE_HOLD := 0.2                   # s the press outlives the last frame of it
const JOSTLE_TURN_RATE := 540.0            # deg/s to face the ball
const JOSTLE_LEAN_DEG := 10.0              # trunk into them
const JOSTLE_ESCAPE_STICK := 0.85          # sprinting away this hard lets go
const JOSTLE_DEADZONE := 0.1               # an edge smaller than this moves nobody: both hold
const JOSTLE_CROUCH_DEG := 20.0
const JOSTLE_BLEND_RATE := 9.0             # 1/s, the pose easing in and out
const JOSTLE_POSE_REACH := 1.3             # m apart inside which the arms and crouch are on


# ── The tackle contest (TackleContest; playtest 2027-01-02) ──────────────
# "every tackle is different ... when using x tackle I should try hugging the
# player ... players should try and maintain balance being tackled so some
# tackles don't always go to ground ... some tackles could be broken free".
# A connected tackle is a short fight, not a verdict on the tick of contact:
# the arms go on (the grip), the feet try to stay under the trunk (the
# balance), and it ends taken down, held up, broken free or with the ball got
# away. Nothing is rolled. Every number here is an unplaytested feel guess.
# Off TACKLE_CONTEST_MODELS, or with TACKLE_CONTEST_ENABLED false, the old
# one-tick hold-or-break above runs unchanged.
static var TACKLE_CONTEST_ENABLED := true   # a static var so a check can read the "before"
const TACKLE_CONTEST_MODELS: Array[String] = ["9thbuild", "10thbuild"]

# ── The three choices that go past the playtest note, each on its own switch ──

## A low grip (thighs) leaves the carrier's arms free to handball while dragged.
const TACKLE_CONTEST_LOW_GRIP_FREE_ARMS := true
## Holding X after contact adds a little tackler effort, and the stick picks
## which side they are spun down.
const TACKLE_CONTEST_HOLD_X_EFFORT_ENABLED := true
## A carrier's stick bends the way their legs drive while they fight.
const TACKLE_CONTEST_CARRIER_STICK_ENABLED := true

const TACKLE_CONTEST_HOLD_X_EFFORT := 1.15             # × tackler strength at most
const TACKLE_CONTEST_CARRIER_STICK_MAX_DEG := 45.0     # how far the stick bends the drive

# ── Reading the contact ──

const TACKLE_CONTEST_FRONT_MAX_DEG := 50.0             # tackler's bearing off the carrier's run
const TACKLE_CONTEST_SIDE_MAX_DEG := 130.0             # past this it is from behind
const TACKLE_CONTEST_RUN_MIN_SPEED := 1.0              # m/s; under it the facing stands in for the run
const TACKLE_CONTEST_LOW_GAP := 1.7                    # m at the press: only the legs are in reach
const TACKLE_CONTEST_LOW_CLOSING := 1.0                # m/s; under it they are pulling away
const TACKLE_CONTEST_HIGH_BEHIND_GAP := 1.2            # m: close enough behind to get over the arms
const TACKLE_CONTEST_HIGH_BEHIND_EDGE := 1.0           # m/s faster than the carrier, to do it
## m/s; a faster front hit drives rather than wrestles. The hit includes the
## Lunge's own 7 m/s, so two joggers meet at 11.8.
const TACKLE_CONTEST_DRIVE_CLOSING := 12.5

# ── The grip ──

const TACKLE_CONTEST_GRIP_BASE := 0.45                 # arms on at all
const TACKLE_CONTEST_GRIP_CLOSING := 0.35              # more for arriving with pace
const TACKLE_CONTEST_GRIP_CLOSING_FULL := 6.0          # m/s
const TACKLE_CONTEST_GRIP_SQUARE := 0.2                # more for arriving centred
const TACKLE_CONTEST_GRIP_SQUARE_LATERAL := 0.4        # m off centre that loses all of it
const TACKLE_CONTEST_GRIP_TIRED := 0.55                # × on an empty tackler
const TACKLE_CONTEST_GRIP_REACH_FROM := 1.2            # m at the press; beyond it the arms are stretched
const TACKLE_CONTEST_GRIP_REACH_CUT := 0.3             # share lost a metre beyond that
const TACKLE_CONTEST_GRIP_ASSIST := 0.3                # × the wrap assist (PlayerController._wrap_assist)
const TACKLE_CONTEST_GRIP_BREAK := 0.2                 # under this they are out
const TACKLE_CONTEST_MIN_ARMS_ON := 0.12               # s: every connected tackle visibly wraps first
const TACKLE_CONTEST_IMPACT_DRAIN := 0.03              # grip per m/s the arms have to absorb
const TACKLE_CONTEST_IMPACT_TIME := 0.12               # s over which that lands
const TACKLE_CONTEST_ESCAPE_DRAIN := 0.06              # grip per m/s of carrier momentum left over
const TACKLE_CONTEST_ESCAPE_TIME := 0.3                # s: the burst through
const TACKLE_CONTEST_ESCAPE_SIDE_SHARE := 0.6          # a hook lets some of that momentum carry them round
const TACKLE_CONTEST_FIGHT_DRAIN := 0.12               # grip per s of a fresh carrier writhing
const TACKLE_CONTEST_ARMS_TIRED := 0.5                 # × how well an empty tackler holds against it

# ── Effort and fatigue ──

const TACKLE_CONTEST_CARRIER_TIRED_EFFORT := 0.35      # × on an empty carrier
const TACKLE_CONTEST_TACKLER_TIRED_STRENGTH := 0.55    # × on an empty tackler
const TACKLE_CONTEST_SPEED_STAT_RANGE := Vector2(0.8, 1.25)
const TACKLE_CONTEST_STAMINA_COST_CARRIER := 0.10      # per s under a full grip
const TACKLE_CONTEST_STAMINA_COST_TACKLER := 0.08      # per s of holding on

# ── Balance ──

const TACKLE_CONTEST_LEG_HEIGHT := 1.0                 # m, the pendulum
const TACKLE_CONTEST_FOOT_RADIUS := 0.12               # m the ankles can push back within
const TACKLE_CONTEST_IMPACT_ABSORB := 1.5              # m/s of the hit's change of pace the body soaks up
const TACKLE_CONTEST_IMPACT_TIP := 0.4                 # share of the rest that tips the trunk
## Hit high the trunk goes with the hit; hit at the legs it goes the other way,
## over the feet that were stopped.
const TACKLE_CONTEST_TIP_BY_GRIP := {&"high": 0.7, &"waist": 0.6, &"low": -0.8}
const TACKLE_CONTEST_PULL_ACCEL := 4.5                 # m/s² of a fresh, firm tackler dragging
const TACKLE_CONTEST_PULL_RAMP := 0.25                 # s to get their weight into it
## Then they drop their weight ("drop your weight and spin them to ground"):
## the extra pull it gives, once they have had time to set.
const TACKLE_CONTEST_SINK := {&"drop": 0.7, &"hook": 0.65, &"twist": 0.45, &"drive": 0.1, &"drag": 0.9}
const TACKLE_CONTEST_SINK_AFTER := 0.35                # s
const TACKLE_CONTEST_SINK_TIME := 0.4                  # s to get all of it down
## The longer the arms are on, the less the feet can move: the share of the
## legs a full grip takes away. Held at the thighs, all of it in the end, which
## is the stumble a few steps and over.
const TACKLE_CONTEST_TIE := {&"drop": 0.4, &"hook": 0.35, &"twist": 0.35, &"drive": 0.15, &"drag": 0.85}
const TACKLE_CONTEST_TIE_TIME := 1.2                   # s
const TACKLE_CONTEST_LEVER := {&"high": 1.25, &"waist": 1.0, &"low": 0.9}
const TACKLE_CONTEST_LEGS := {&"high": 1.0, &"waist": 0.85, &"low": 0.5}   # how freely the feet move
const TACKLE_CONTEST_STEP_REACH := 0.55                # m, as Tuning.MUSCLE_STEP_REACH
const TACKLE_CONTEST_STEP_TIME := 0.22                 # s a catch step takes, fresh
const TACKLE_CONTEST_STEP_TIRED_REACH := 0.6           # × reach on empty
const TACKLE_CONTEST_STEP_TIRED_TIME := 1.45           # × step time on empty
const TACKLE_CONTEST_REACT_TIME := Vector2(0.06, 0.14) # s before the first step: fresh, empty
const TACKLE_CONTEST_FALL_CAPTURE := 0.62              # m the capture point may get from the feet
const TACKLE_CONTEST_FALL_TIRED := 0.8                 # × that on empty
const TACKLE_CONTEST_MIN_FALL_TIME := 0.1              # s: the arms are on before anyone goes

# ── Knees ──

## The share of the tackler's weight each technique hangs on the carrier.
const TACKLE_CONTEST_LOAD := {&"drop": 1.0, &"hook": 0.7, &"twist": 0.45, &"drive": 0.35, &"drag": 0.4}
const TACKLE_CONTEST_LOAD_RAMP := 0.35                 # s
const TACKLE_CONTEST_LEG_CAPACITY := Vector2(0.3, 0.8) # share the legs carry: empty, fresh
const TACKLE_CONTEST_BUCKLE_RATE := 6.0                # how fast an overload folds them

# ── The pair's travel (PlayerController._step_wrestle's model) ──

const TACKLE_CONTEST_PAIR_SETTLE := {&"drop": 0.35, &"hook": 0.55, &"twist": 0.3, &"drive": 0.3, &"drag": 0.4}
const TACKLE_CONTEST_TACKLER_DRIVE := {&"drop": 0.1, &"hook": 0.3, &"twist": 0.7, &"drive": 1.0, &"drag": 0.0}
## rad/s the tackler works round the carrier toward where their technique wants them.
const TACKLE_CONTEST_BEARING_RATE := {&"drop": 1.8, &"hook": 3.0, &"twist": 1.5, &"drive": 0.0, &"drag": 4.0}
const TACKLE_CONTEST_TURN_AFTER := 0.5                 # s a front wrestle pushes before the twist

# ── Endings ──

const TACKLE_CONTEST_HOLD_TIME := 1.8                  # s on their feet before the whistle
const TACKLE_CONTEST_EARLY_CALL_TIME := 1.0            # s; or sooner, once the pair has stopped
const TACKLE_CONTEST_EARLY_CALL_SPEED := 0.5           # m/s
const TACKLE_CONTEST_EARLY_CALL_STILL := 0.5           # s stopped and not stepping
const TACKLE_CONTEST_DISPOSE_AFTER := 0.25             # s to get a handball away
const TACKLE_CONTEST_BREAK_BURST_TIME := 1.2           # s after which a break has no burst left in it
const TACKLE_CONTEST_TACKLER_SHED_TIME := 0.25         # s the tackler takes to shed their own pace
## m/s between the two paces as they part that a fresh tackler has to stumble to
## stay under, and that puts them over.
const TACKLE_CONTEST_TACKLER_STUMBLE_MISMATCH := 4.5
const TACKLE_CONTEST_TACKLER_FALL_MISMATCH := 9.5
const TACKLE_CONTEST_TACKLER_FATE_TIRED := 0.6         # × both on empty

# ── The bodies, during a contest (PlayerController) ──
## m from the carrier's centre the tackler is drawn to, by grip.
const TACKLE_CONTEST_HOLD_DIST := {&"high": 0.46, &"waist": 0.5, &"low": 0.72}
const TACKLE_CONTEST_SNAP_TIME := 0.08      # s to close what is left of the gap
const TACKLE_CONTEST_SNAP_SPEED := 6.0      # m/s at most, closing it
const TACKLE_CONTEST_LOST_RANGE := 2.5      # m apart and it is over (a reset, a wall)
## What a fend, and a spin timed right, leave of the grip (the old model cut b).
const TACKLE_CONTEST_FEND_GRIP := 0.45
const TACKLE_CONTEST_SPIN_GRIP := 0.1
const TACKLE_CONTEST_SPIN_STICK := 0.5      # stick across the carrier's run that picks a side
const TACKLE_CONTEST_HELD_RELEASE := 0.8    # s they stay wrapped after a held-up whistle
const TACKLE_CONTEST_PART_TIME := 0.5       # s the two still pass through each other after a break
const TACKLE_CONTEST_CONTACT_B := 0.5       # the knock the carrier takes as the arms go on
## A second tackler on a wrapped carrier adds this share of their pace to the
## fight, and is not free for PILE_IN_STUN.
const TACKLE_CONTEST_PILE_IN_SHARE := 0.4
const TACKLE_CONTEST_PILE_IN_STUN := 0.8

# ── Taken down ──
const TACKLE_CONTEST_FALL_STRENGTH := 0.35  # carrier's motors, tipped over
const TACKLE_CONTEST_KNEES_STRENGTH := 0.2  # and with the knees gone
const TACKLE_CONTEST_FALL_PUSH := 1.6       # m/s of push along the way they were going
const TACKLE_CONTEST_ROLL_SHARE := 0.4      # of it to the side the tackle spins them
const TACKLE_CONTEST_RIDE_PUSH := 1.2       # m/s the tackler puts into riding them down

# ── Broken free ──
const TACKLE_CONTEST_BREAK_TUG := 1.0       # m/s the carrier is tugged as they slip the arms
const TACKLE_CONTEST_BREAK_TONE := 0.3      # their knock from it (take_knock's b)
const TACKLE_CONTEST_RECOIL_STUN := 0.5     # s without control, by what became of the tackler
const TACKLE_CONTEST_STUMBLE_STUN := 0.9
const TACKLE_CONTEST_FALL_STUN := 1.0

# ── The pose (PlayerAnimation) ──
const TACKLE_CONTEST_WRAP_RATE := 14.0      # 1/s the arms go round and the crouch comes on
const TACKLE_CONTEST_WRAP_BEHIND := 0.12    # m past the carrier's centre the wrists reach
const TACKLE_CONTEST_WRAP_HAND_SPREAD := 0.1
const TACKLE_CONTEST_ARM_MAX_DEG := 72.0     # deg off rest; the ragdoll's shoulder stops at 75
const TACKLE_CONTEST_TACKLER_LEAN_DEG := {&"high": 16.0, &"waist": 30.0, &"low": 36.0}
const TACKLE_CONTEST_CROUCH_DEG := {&"high": 26.0, &"waist": 38.0, &"low": 48.0}
# Head beside them, not into their face: the tackler sits this far off centre
# and tips their head away to the same side, the way it is coached.
const TACKLE_CONTEST_HEAD_SIDE := 0.16        # m
const TACKLE_CONTEST_HEAD_TILT_DEG := 22.0
const TACKLE_CONTEST_LOW_HOLD_DROP := 0.22    # m under the hips the arms hold, going down
const TACKLE_CONTEST_LOW_FALL_PUSH := 2.0     # times FALL_PUSH: legs caught, the trunk goes on
# What is shown of the model's lean: a few degrees off balance does not read.
const TACKLE_CONTEST_LEAN_SHOW := 2.5
const TACKLE_CONTEST_LEAN_MAX_DEG := 35.0   # the carrier's trunk, off the model's lean
const TACKLE_CONTEST_STEP_LIFT := 0.1       # m a catch step's foot lifts
## A thigh-high tackle is a dive: the tackler is laid out and dragged. False =
## they stay on their feet, crouched deep.
const TACKLE_CONTEST_LOW_DRAG := true
const TACKLE_CONTEST_DRAG_PITCH_DEG := 68.0
const TACKLE_CONTEST_DRAG_HIPS_DROP := 0.46 # m

# Base reach from the catch point (CarryPoint doubles as the hands here) to
# the ball's actual position, scaled per tier below. A real arm's-reach
# figure, deliberately looser than GATHER_RADIUS's "already basically in
# your hands".
const MARK_CATCH_RADIUS := 1.15         # m

## Hands on the ball (playtest 2026-10-29: "I can mark it too easily and
## sometimes I mark it without the players grabbing the ball"). Several "I
## cannot catch the ball" passes had widened the three scales to 2.2 / 1.15 / 2.7
## with a 0.5 m bonus: a Safe catch with the ball 3.0 m from the chest, an
## Aggressive one at 3.6 m, the ball then appearing in the hands. A probe of
## MARK DELIVERY's cue-timed presses caught every Safe ball even 2.6 m wide of
## the player. Now each tier is about an arm's reach from the chest and a catch
## shows the ball going into the hands (PlayerAnimation's "Catch glide"). Safe
## is a hold, so it catches as the ball comes in; reach no longer absorbs a
## delivery 1-2 m off target. The Aggressive leap is graded across the top of
## the jump (MARK_AGGRESSIVE_CATCH_WINDOW) instead of one instant, which is
## what the old 2.7 was making up for.
## Then too hard (playtest 2026-10-30: "A and X marks are hard to trigger"):
## Safe 0.9 -> 1.19 m and Running 0.8 -> 1.0 m, with Safe's hop
## (MARK_SAFE_JUMP_SPEED) for a ball over the hands and Running's catch window
## (MARK_RUNNING_CATCH_WINDOW). Unplaytested feel guesses; AI Safe marks use the
## same reach.
const MARK_SAFE_REACH_SCALE := 0.95        # 1.19 m from CatchPoint with the bonus
const MARK_RUNNING_REACH_SCALE := 0.78      # 1.0 m
const MARK_AGGRESSIVE_REACH_SCALE := 0.87   # 1.1 m
## Seconds either side of ACTION_CONTACT[MARK_AGGRESSIVE] that the leap's
## hands are up and can take the ball. The first physics frame in it with
## the ball in reach is the catch; none is a miss at its far end.
const MARK_AGGRESSIVE_CATCH_WINDOW := 0.14   # s, unplaytested feel guess
## How long a Running (X) tap keeps the hands out (playtest 2026-10-30: "X
## marks are hard to trigger"). It was the tap's frame alone. Every physics
## frame of the window is tested against the reach, the first in reach is
## the catch, and a window that closes empty is the miss. Timing is still
## the skill: tap more than this early and the hands are down again before
## the ball gets there. Unplaytested feel guess.
const MARK_RUNNING_CATCH_WINDOW := 0.25   # s
## Where the (X) ring closes: this long before the ball reaches the hands
## (MarkPrompt, MarkCueModel.press_target), so a tap on the ring opens the
## window just ahead of the ball and a press a beat either side still has
## the ball arrive inside it. A press much after arrival is the ball
## already off the chest (it collides with the body).
const MARK_RUNNING_CUE_LEAD := 0.15       # s

## A held Safe (A) mark — the high-percentage take (playtest 2026-10-30:
## "A should be the safe mark: a chest mark, or a small jump up when the
## ball is above the hands"). See PlayerController._maybe_safe_mark_jump.
## The hop: v^2 = 2*g*h -> ~0.4 m of lift, its top 0.29 s after take-off.
## A ball higher than that is Y's.
## 2.8 -> 3.2 (~0.52 m of lift) 2026-12-22: "if the ball is coming high the player
## should still jump with hands above head" on A.
const MARK_SAFE_JUMP_SPEED := 3.2          # m/s, unplaytested feel guess
## A is the high-percentage take (playtest 2026-12-22: "the chances of him
## catching should be higher than Y"). Added to a Safe attempt's contest score
## before the sigmoid (MarkContest.rating's `bias`), so in a pack the safe,
## well-placed hands beat an equally placed leap. Y keeps the height read
## (MarkContest's w_height); this is the conservative hands' edge. Unplaytested.
const MARK_SAFE_CONTEST_BIAS := 0.9
## A kick that reaches a player who isn't pressing anything is a take, and a
## take of a live kick of 15 m or more is a mark (2026-12-22: "I caught it and it
## didn't register as a mark"). It used to fall to the passive walk-over gather,
## a plain pickup. It goes through the same contest and Safe's rules. false
## restores the plain pickup.
const MARK_PASSIVE_TAKE_IS_MARK := true
## How far ahead the hop looks for the ball passing over the hands. Longer
## than the hop's rise, so the pass is found before it's time to go.
const MARK_SAFE_JUMP_LOOKAHEAD := 0.6      # s
## Holding A used to plant the player (MARK_SAFE_SPEED_SCALE) from the
## press, so holding it early while running onto the drop stopped them
## short of it. Now the hold costs this much until the ball is within
## MARK_SAFE_PLANT_TIME of the hands, then plants. Unplaytested feel guess.
const MARK_SAFE_APPROACH_SPEED_SCALE := 0.85
const MARK_SAFE_PLANT_TIME := 0.3          # s

# Movement cost while committed to each tier — see
# PlayerController._update_locomotion / Tuning.action_speed_scale. Safe
# plants you properly; Running barely interrupts your stride, which is the
# whole point of taking it on the run; Aggressive's mid-air control comes
# from AIR_ACCELERATION instead (it's airborne), so this only governs its
# brief landing recovery.
const MARK_SAFE_SPEED_SCALE := 0.30
const MARK_RUNNING_SPEED_SCALE := 0.88
const MARK_AGGRESSIVE_SPEED_SCALE := 0.45
## The Aggressive leap keeps its run's pace in the air; MARK_AGGRESSIVE_SPEED_SCALE
## only costs the landing (2026-12-08, jump pass). False restores the old drag.
const MARK_LEAP_KEEPS_MOMENTUM := true

# The vertical impulse a spectacular attempt launches with — real jump
# physics through the same gravity/is_on_floor integration every other
# airborne frame already uses (see PlayerController._physics_process), not
# a scripted hop. v^2 = 2*g*h -> ~0.82m of standing reach at the peak:
# elite-athlete territory without being cartoonish.
const MARK_AGGRESSIVE_JUMP_SPEED := 4.0    # m/s

## The little pop a Safe (A) mark takes on catch — not a jump commitment
## like MARK_AGGRESSIVE_JUMP_SPEED above, just a small reactive hop the
## instant the ball is secured on the ground, so a Safe take doesn't read
## as completely inert next to Running's stride and Aggressive's leap.
## A take already in the air (MARK_SAFE_JUMP_SPEED) doesn't get it.
## v^2 = 2*g*h -> ~0.16m of lift, a hop not a jump.
const MARK_SAFE_HOP_SPEED := 1.8           # m/s

## The A-mark dive (2026-12-22: "if the ball is just out of reach and my player
## needs to dive it should dive out to take it"). While A is held and the ball's
## flight, run forward, comes closest to the body between MARK_DIVE_MIN_DISTANCE
## and MARK_DIVE_MAX_DISTANCE away (too far for the hands or the hop) at a
## catchable height, with MARK_DIVE_MIN_LEAD to MARK_DIVE_LEAD seconds to go, the
## player dives at that point. The catch is graded across the clip's contact
## (MARK_DIVE_CATCH_WINDOW either side) as the hands would meet the ball at the
## end of the stretch (MARK_DIVE_HANDS_FORWARD / _DROP from the CatchPoint,
## MARK_DIVE_REACH round them), against the same contest as any A mark. A dive
## that comes up short is a miss and he is down for the clip: the cost of
## committing. Human-controlled players only; false turns it off.
## All unplaytested feel guesses.
const MARK_DIVE_ENABLED := true
const MARK_DIVE_MIN_DISTANCE := 1.5        # m, flat, from the body to where the ball passes
const MARK_DIVE_MAX_DISTANCE := 3.4        # m
const MARK_DIVE_MIN_HEIGHT := 0.3          # m above the feet, lowest ball a dive scoops
const MARK_DIVE_MAX_HEIGHT := 1.85         # m, higher is the hop's or Y's
const MARK_DIVE_LEAD := 0.50               # s before the pass the dive launches
const MARK_DIVE_MIN_LEAD := 0.12           # s, later than this is too late to leave the ground
const MARK_DIVE_LOOKAHEAD := 0.7           # s of flight read ahead
const MARK_DIVE_SPEED_MIN := 3.5           # m/s
const MARK_DIVE_SPEED_MAX := 9.0           # m/s, under SPRINT + a push, over SMOTHER_DIVE_SPEED
const MARK_DIVE_HOP_SPEED := 2.0           # m/s up, the take-off, ~0.2 m
const MARK_DIVE_HANDS_FORWARD := 0.7       # m the stretched hands are beyond the CatchPoint
const MARK_DIVE_HANDS_DROP := 0.5          # m below it
const MARK_DIVE_REACH := 1.25              # m round those hands
const MARK_DIVE_CATCH_WINDOW := 0.2        # s either side of ACTION_CONTACT
const MARK_DIVE_COOLDOWN := 1.5            # s, not a spam move
## Facing may be this far (dot) behind the dive: no diving backwards.
const MARK_DIVE_MIN_FACING_DOT := -0.35

## The take-a-knee secure (2026-12-22: "if I am open with no one on me it might
## trigger the take a knee secure, not every time just sometimes"). A human's
## standing A mark that is a legal mark, taken at body height with nobody within
## MARK_KNEE_OPEN_RADIUS, is secured on one knee MARK_KNEE_CHANCE of the time. It
## is a flourish, not a contest, so it rolls (PlayerController._should_kneel_
## secure): the catch is already decided and nothing it does changes who got the
## ball. The cost of the safety is he stays down for the clip (the walk-back
## starts after it). false turns it off. Unplaytested feel guesses.
const MARK_KNEE_SECURE := true
const MARK_KNEE_CHANCE := 0.4
const MARK_KNEE_OPEN_RADIUS := 9.0         # m, no opponent nearer than this
const MARK_KNEE_MAX_SPEED := 3.5           # m/s, not out of a run
const MARK_KNEE_MAX_BALL_HEIGHT := 1.75    # m above the feet, higher is a jump or a reach

# How far out an airborne ball has to be before an aggressive attempt is
# even considered live — no point committing to a leap for a ball still the
# length of the ground away.
const MARK_CONTEST_RANGE := 6.0            # m

## Minimum distance the ball must already have travelled from wherever it
## was launched before an Aggressive attempt is considered live at all.
## Without this, a ball that's only just left the boot (still is_airborne()
## by BALL_SEMI_MINOR*2.5's low bar) sat well inside MARK_CONTEST_RANGE of
## its own kicker — the (Y) prompt would flash on the kicker's own head for
## an instant right after every kick, since nothing else was gating "is
## this ball actually in a real flight yet". See Ball.distance_since_launch().
## Scoped to Aggressive only, and to no particular player — a genuinely
## short kick shouldn't draw a leap prompt from *anyone* nearby yet.
const MARK_AGGRESSIVE_MIN_FLIGHT_DISTANCE := 3.5   # m

## How far the ball has to travel from wherever *this player* just launched
## it before they can attempt (or be prompted for) any mark tier on it
## again — scoped per-disposer via Ball.last_disposer(), unlike
## MARK_AGGRESSIVE_MIN_FLIGHT_DISTANCE above which applies to everyone.
## Bigger than that one on purpose: GATHER_COOLDOWN's flat 0.45s already
## turned out not to reliably correlate with "the ball has actually gone
## somewhere" (a short or blocked kick can still be well inside every
## tier's reach at the 0.45s mark) — see PlayerController._mark_attempt_
## blocked()'s own comment.
##
## Widened again (user report: "apply the 1. changes even more, it still
## happens") after two compounding root causes: Ball._apply_catch_gravity()
## had no idea a kicker shouldn't be treated as a valid catch target for
## their own fresh disposal, so it was physically dragging the ball
## straight back toward them regardless of what the UI/attempt gates
## decided (see _nearest_uncontested_catcher()'s own comment, which now
## shares this same window) — and this constant's *previous* value (3.5m)
## was still less than MARK_CONTEST_RANGE (6.0m), so there was a real dead
## band between "the self-clear gate just lifted" and "the ball has left
## Aggressive's own 6m contest range" where the (Y) prompt could still
## flash on the kicker for exactly that gap. Pushed past MARK_CONTEST_RANGE
## entirely so the two can no longer overlap: by the time this gate lifts,
## the ball is already outside every tier's reach, contest range included.
const MARK_SELF_CLEAR_DISTANCE := 7.5   # m, deliberately > MARK_CONTEST_RANGE

## A catch you can feel (2026-12-08, playtest: "marking should give a force
## feedback vibration"): the old 0.20 / 0.35 for 0.12 s was easy to miss next
## to a kick's. A catch is a firm two-motor thump; one taken against other
## players in the contest (MarkContest) is longer and harder, so winning a
## pack mark feels different from a free one. Unplaytested feel guesses.
const RUMBLE_MARK := Vector3(0.45, 0.85, 0.22)
const RUMBLE_MARK_CONTESTED := Vector3(0.70, 1.00, 0.38)

# Timing-mechanic haptics (user brief: "subtle... on the press itself" plus
# "a distinct pulse for a successful mark vs a missed one"). PRESS is
# deliberately tiny — a tick confirming the input registered, not a second
# RUMBLE_MARK — fired at the moment of a graded press (Safe's first held
# frame, Aggressive's jump commit; Running resolves the same physics frame
# as its tap, so a separate press pulse there would just be clobbered by
# the outcome pulse a moment later — see PlayerController._attempt_running_
# mark). MISS is duller/longer than RUMBLE_MARK on purpose, so a catch and
# a drop are felt as different, not just "rumble happened."
const RUMBLE_MARK_PRESS := Vector3(0.05, 0.0, 0.05)
const RUMBLE_MARK_MISS := Vector3(0.30, 0.10, 0.20)

## Fired once by MarkPrompt itself (not PlayerController — this is a UI
## timing cue, not a gameplay outcome) the instant the loading-circle ring
## completes its lap, i.e. the real "press now" instant. Same tiny-tick
## weight as RUMBLE_MARK_PRESS but on the strong motor instead of the weak
## one, so the two read as distinct even though both are subtle: "you
## pressed" (weak tick) vs "this is the moment" (strong tick).
const RUMBLE_MARK_TIMING_CUE := Vector3(0.0, 0.10, 0.06)

## Which countdown the MarkPrompt ring (and so RUMBLE_MARK_TIMING_CUE) runs on
## in real matches: a MarkCueModel.CueSource, as an int so this file needn't
## depend on that class. 0 ANALYTIC (the original ring); 1 GATED (same
## countdown, but Aggressive's ring won't complete until a press could
## register: the original cued a press the controller ignores on fast run-ins
## from in front); 2 MLP (Aggressive on the trained MarkCueModel countdown plus
## the same gate). Only ever a cue, catch resolution never reads it
## (RULES_REFERENCE.md Â§3).
##
## 1 (GATED) by the user's call 2026-10-24, closing the ML page's MLP stage
## (docs/ML_AI_AUDIT.md Â§9): on the 27-delivery probe grid real presses caught
## 23/27 (analytic), 24/27 (GATED), 25/27 (MLP), and every analytic miss was a
## press that expired before the range gate opened. GATED fixes that with no
## model in the loop; MLP stays a dev-page option. The ML page and MARK
## DELIVERY switch their own cue without touching this. How GATED feels at
## match speed is unplaytested.
const MARK_CUE_SOURCE := 1

# Madden-style contest prompt (polish-pass brief: an (A)/(X)/(Y) icon over
# the receiver's head showing which mark tiers are live right now). Height
# is above the player's own origin, not the chest-height CAM_FOCUS_HEIGHT —
# a Madden-style prompt floats over the head, a camera frames the chest.
const MARK_PROMPT_HEIGHT := 2.05       # m above player origin
# MarkPrompt's "incoming" cue (pre-Day-5 W3): a dimmed badge with the ring
# already closing, from the moment a kick's predicted drop at hand height is
# this close to the controlled player, until live_mark_prompt() takes over.
# Display only. Unplaytested feel guess.
const MARK_CUE_INCOMING_RADIUS := 18.0  # m, drop to player, on the ground plane (12 -> 18, playtest 2026-11-18: "still too late")

# Mark-timing assist (6AF, playtest 2026-11-11: "the timing for marking is
# a bit hard"). A test feature, off by default (HUD STYLE > MARKING). As
# the press-now instant of the mark cue comes up the whole game runs at
# MARK_ASSIST_TIME_SCALE, from MARK_ASSIST_SLOW_LEAD game-seconds before it
# to MARK_ASSIST_SLOW_AFTER past it (or until the (Y) leap is committed),
# easing in and out over MARK_ASSIST_EASE real seconds. MarkPrompt draws a
# small graph over the player: the ball's height against time, a window on
# the curve MARK_ASSIST_WINDOW either side of the press instant, and the
# ball as a dot that goes green inside it. The window is the Stage 3 card's
# ~0.3 s catch window. It only shows the cue the ring already counts down
# to; nothing about how a mark is judged changes. Unplaytested feel guesses.
const MARK_ASSIST_TIME_SCALE := 0.4
const MARK_ASSIST_SLOW_LEAD := 0.6     # s of game time before the press instant
const MARK_ASSIST_SLOW_AFTER := 0.2    # s
const MARK_ASSIST_EASE := 0.12         # s, real time
const MARK_ASSIST_WINDOW := 0.15       # s either side of the press instant

# Timing-based skill mechanic: a graded press against the ball's live arrival
# (PlayerController.mark_timing_offset()), synced to its flight, not a fixed
# timer. Inside IDEAL_WINDOW is a full-strength attempt; inside OK_WINDOW but
# outside IDEAL is a contested one (reach narrowed by MARK_TIMING_OK_REACH_MULT,
# still physically resolved, never a probability roll, RULES_REFERENCE.md Â§3);
# outside OK_WINDOW is a drop.
#
# SAFE's window is ~3x wider than RUNNING/AGGRESSIVE's on purpose: Safe is the
# generous "no timing skill required" default, and a tight gate on a held
# button would punish the plant-early-and-wait style. A 0.65 s window is a
# distance well outside any tier's reach at real closing speeds, so reach, not
# timing, stays Safe's practical gate; the window still bites at the margins (a
# very late first hold, a ball already grounding).
#
# Why the windows are this wide: RUNNING/AGGRESSIVE were 0.12/0.24, tight enough
# that an ordinary mistiming dropped a catch that needed no timing skill before
# this feature existed. A scripted harness (many geometries and press offsets,
# real Field/Player/Ball physics) then showed mark_timing_offset()'s own
# estimate still errs by several tenths of a second on a typical delivery, even
# after the quadratic-ETA and premature-sentinel fixes in that function, and a
# window has to be wider than the error it absorbs. All three grew; Safe stays
# the widest.
const MARK_SAFE_IDEAL_WINDOW := 0.55   # s
const MARK_SAFE_OK_WINDOW := 0.95      # s
const MARK_RUNNING_IDEAL_WINDOW := 0.35   # s
const MARK_RUNNING_OK_WINDOW := 0.65      # s

## Split from RUNNING's profile (they used to share one) and widened again
## — "I cannot catch it" — Aggressive is graded against a *predicted*
## instant (the jump's fixed-length rise means resolution always lands
## ACTION_CONTACT[MARK_AGGRESSIVE] seconds after the press, not on it), so
## even a player who reads the ball correctly is fighting their own
## reaction time on top of the read itself, which Running's same-frame
## resolution never asks of them. The MarkPrompt ring's redesign into a
## completing loading-circle (see mark_prompt.gd) is the other half of
## this fix — a clearer "press now" cue — but the window itself needed
## real headroom too, not just a better cue for the same tight target.
##
## Widened again alongside SAFE/RUNNING above for the same "still bugging"
## report — see that comment for the harness this came out of. Aggressive
## stays the tightest of the three by design (it's the skill-reward tier),
## but "tightest" no longer means "a few tenths of a second," which the
## fresh verification pass showed was still landing inside the
## mark_timing_offset() estimate's own error margin, not a real skill gate.
const MARK_AGGRESSIVE_IDEAL_WINDOW := 0.45   # s
const MARK_AGGRESSIVE_OK_WINDOW := 0.85      # s

## Reach multiplier for a contested (in-OK, outside-IDEAL) attempt — applied
## to the tier's own REACH_SCALE before MARK_ASSIST_RADIUS_BONUS, same
## layering that bonus itself already uses. A genuine miss (outside OK
## entirely) scales reach to nothing at all: the user asked for "too early,
## too late, or not at all" to read as a real drop, same as a missed
## contest today, not a softened one — MARK_ASSIST_RADIUS_BONUS's flat
## +0.35m is the only forgiveness a bad-timed attempt keeps, same as it
## already applies uniformly to every tier regardless of timing.
##
## Fundamentals-pass retune: OK_REACH_MULT 0.55 -> 0.65 — a contested catch
## should still feel meaningfully live, not barely-there. MISS_REACH_SCALE
## stays at 0.0 on purpose: the wider windows above are the actual fix for
## "unreliable", not softening what a genuine drop means once you're
## outside them — that would blur the exact distinction the user asked for.
const MARK_TIMING_OK_REACH_MULT := 0.65
const MARK_TIMING_MISS_REACH_SCALE := 0.0

## Below this closing speed, mark_timing_offset() stops dividing distance by
## an near-zero rate (which would blow up toward +/-inf) and instead checks
## MARK_TIMING_ARRIVED_RADIUS below — the ball is no longer meaningfully
## closing on this player, whether because it's already arrived (radial
## closing speed naturally craters toward zero right at a true closest
## approach — see mark_timing_offset()'s own comment) or because it's
## genuinely drifting past/away.
const MARK_TIMING_MIN_CLOSING_SPEED := 0.6   # m/s
const MARK_TIMING_PAST_PEAK_OFFSET := 1.0    # s — sentinel, larger than every OK window above

## How close counts as "might as well already be here" — checked in
## mark_timing_offset() unconditionally, before any velocity-based read, and
## graded as offset 0 (ideal) rather than the past-peak sentinel. Set to
## Aggressive's own full reach (the widest of the three tiers, so this
## radius never grades a tier's own genuine miss as an arrival) plus the
## flat assist bonus every tier already gets.
##
## Originally gated behind closing speed dropping below
## MARK_TIMING_MIN_CLOSING_SPEED first (only treat "close" as "arrived" once
## the ball had also stopped visibly closing) — multi-trial scripted
## verification (real Field/Player/Ball physics, a moving Running-tier
## player, many geometries) found that gate could miss the ball's true
## closest approach entirely: a fast crossing can swing the radial closing
## speed from clearly-closing to clearly-departing within a single 60Hz
## physics step, so a frame sampled right at the crossing can read neither
## condition and fall straight through to the sentinel despite the ball
## being well inside reach. Distance alone doesn't have that blind spot, so
## it's checked first, unconditionally.
const MARK_TIMING_ARRIVED_RADIUS := MARK_CATCH_RADIUS * MARK_AGGRESSIVE_REACH_SCALE + MARK_ASSIST_RADIUS_BONUS


# ── Ruck contests ────────────────────────────────────────────────────
# Design brief priority 4: one shared contest mechanic for the centre
# bounce, a field ball-up (a tackle resolved inside PRIOR_OPPORTUNITY_GRACE
# — the neutral case, RULES_REFERENCE.md §4) and a boundary throw-in. All
# three differ only in where the contest happens and which two players are
# nominated to contest it (see FullGame._begin_ruck_contest and its call
# sites) — the contest itself, below, is the same every time.
#
# Ruckmen contest it with the exact same vertical jump a spectacular mark
# already uses (MARK_AGGRESSIVE_JUMP_SPEED, via PlayerController.
# _pending_jump — no separate arc code, see _begin_hit_out), so REACH is
# deliberately the aggressive mark's own catch radius, not a new number:
# it is the identical leap, just resolved as a palm instead of a grab.
## Pinned at that radius's old value (1.15 x 2.7) when the mark reach came
## in for "Hands on the ball" (2026-10-29): the ruck wasn't part of that
## playtest note and still measures from CarryPoint, not the CatchPoint the
## marks moved to. Bringing it in too is a separate call.
const RUCK_HIT_OUT_REACH := 3.105   # m
## Hands on the ball (playtest 2026-10-30: "make sure the hand is actually
## touching the ball — it works directionally but needs this fix"). The
## tap now measures from the right palm (PlayerAnimation.
## hand_world_position: where a ball in that hand would sit) instead of the
## hip, and the ball is set on the palm as it's knocked, so it visibly
## leaves the hand. RUCK_HIT_OUT_REACH is only the fallback for a rig with
## no measured hands. To get the hand there, the leap drifts the ruckman
## (RUCK_REACH_ASSIST_SPEED at most) so the right shoulder comes in under
## where the ball will be at contact, the way a ruckman jumps at the ball,
## not straight up beside it.
const RUCK_PALM_REACH := 1.2            # m from the palm, unplaytested feel guess
const RUCK_REACH_ASSIST_SPEED := 2.5    # m/s, unplaytested feel guess
## How far in front of the shoulder the palm is at contact: HIT_OUT's arm
## is near vertical then, tipped slightly forward.
const RUCK_PALM_FORWARD := 0.15         # m
## Two bodies meeting at the ball-up (same playtest: "apply the ragdoll
## contest to the ruck ... they just need to collide a little"). At a tap,
## if the other ruckman is within RUCK_COLLIDE_DISTANCE the two jostle: one
## already past their own contact (or not leaping) takes a light, short
## active-ragdoll knock off the other (strong muscles and balance support,
## so it's a jolt, not a fall); one still going up for it is only pushed,
## so the bump can't take their tap away. Only when a human is one of the
## two (Tuning's "Active ragdoll tackles": the AI never starts a ragdoll);
## two AI ruckmen just push off each other.
const RUCK_COLLIDE_DISTANCE := 1.2      # m, unplaytested feel guess
const RUCK_COLLIDE_RAGDOLL := true
const RUCK_COLLIDE_STRENGTH := 0.75
const RUCK_COLLIDE_SUPPORT := 0.85
const RUCK_COLLIDE_DRIVE := 1.3         # m/s, unplaytested feel guess
const RUCK_COLLIDE_BODY_SHARE := 0.3
const RUCK_COLLIDE_TIME := 0.45         # s
const RUCK_COLLIDE_PUSH := 0.5          # m/s, was 1.6: the footage has them stay together (docs/REAL_AFL_CONTACT_2026.md 2.4). unplaytested feel guess
## How far out a hit-out attempt can even be committed from — tighter than
## MARK_CONTEST_RANGE, since a ruck contest is point-blank by nature (two
## players standing either side of where the ball is about to come down),
## not a leap in from open play.
const RUCK_CONTEST_JUMP_RANGE := 3.0    # m
## The palm itself — a physical velocity given to the ball on a successful
## hit-out, same "invented physics parameter, not an invented rule number"
## category as SPOIL_IMPULSE_SPEED/TACKLE_SPILL_SPEED elsewhere in this
## file. Directed by the right stick (PlayerBrain.hit_out_aim), falling
## back to the left stick and then body-forward — see _resolve_hit_out.
const RUCK_HIT_OUT_SPEED := 6.0         # m/s, horizontal
const RUCK_HIT_OUT_UP_SPEED := 1.5      # m/s of lift, so it reads as a palm, not a grounder
## How long a nominated contestant reads RB as a hit-out at all (see
## PlayerController.set_ruck_contestant) — self-expiring like
## _protected_timer, so the flag can't linger past the one contest it was
## armed for. 2.0 s (up from 1.5): with the gentler BALL_UP_TOSS_SPEED the
## ball is contestable both on the way up and as it drops back to head
## height, and a human reacting to the visible throw-up rather than a
## frame-perfect input still gets a genuine shot at it.
const RUCK_CONTEST_WINDOW := 2.0        # s
## A field ball-up or a throw-in hands the human HOME's ruckman this long after the
## ruckmen are put on the spot (FullGame._begin_ruck_contest), not at the whistle:
## they only walk onto it ~2 s later, and the camera swung to a ruckman standing
## wherever he had been (playtest 2026-12-28, "pre-emptively switching to ruckman
## too soon"). 0 = the moment they are placed; < 0 = the old hand-over at the whistle.
## A centre bounce is unchanged (everyone is on his slot at once). Unplaytested feel guess.
const RUCK_HANDOVER_DELAY := 0.4        # s
## An RB press made early (during the throw-up, or with the ball out of
## RUCK_CONTEST_JUMP_RANGE) is latched rather than dropped, and leaps once
## the ball is in range and rising slower than this — near the toss's peak
## (BALL_UP_TOSS_SPEED 5 m/s), so the leap's contact lands around the top.
## Unplaytested feel guess.
const RUCK_ARMED_FIRE_MAX_RISE := 1.5   # m/s
## An early (latched) press fires when the ball is HIT_OUT's contact time from topping out
## (g x 0.4 s, 3.9 m/s of climb left) instead, so its palm arrives as the ball does and the
## human's latched press meets the AI ruckman's, who leaps at the same instant. At
## RUCK_ARMED_FIRE_MAX_RISE it fired a quarter-second late, after the ball had topped out.
## false = that. Unplaytested feel guess.
const RUCK_ARMED_FIRE_AT_TOP := true
## Two ruckmen on the same ball (playtest 2026-12-28: the opposition did not compete for
## the tap). Both leap for it, and each resolves at his own contact instant; the first palm
## used to take the ball whatever the other's was doing. Now a tap is beaten when the rival
## is in his own leap, resolves within RUCK_CONTEST_OVERLAP of this instant and will have his
## palm closer to the ball than mine is now by more than RUCK_CONTEST_MARGIN: the palm that
## is on the ball wins it, by who jumped on the toss, how high each reaches and where each
## stands, never a roll. false = the first palm to resolve takes it.
const RUCK_CONTEST_BY_PALM := true
const RUCK_CONTEST_OVERLAP := 0.15      # s, unplaytested feel guess
const RUCK_CONTEST_MARGIN := 0.05       # m, unplaytested feel guess

# The ruckmen come at each other (playtest 2026-12-29, after watching real ruck work:
# "both players coming at each other, leaping and colliding, one winning and getting a
# hand on the ball, tapping it in a direction"). Until now they stood side by side facing
# the same way (nobody turned them) and leapt straight up under the ball, so the contest
# was two palms and a jostle after the tap. Now:
#  RUCK_FACE_EACH_OTHER  placed on the spot facing across it, as they stand at a real ball-up
#                        (an unaimed tap then goes the way he attacks, not along the boundary);
#  RUCK_MEET             each leap also drives RUCK_MEET_SPEED m/s at the other ruckman, on top
#                        of the drift that puts the palm under the ball, and the moment the two
#                        bodies are within RUCK_MEET_CONTACT (centre to centre, both in the air)
#                        they collide: each is thrown back RUCK_MEET_PUSH m/s (the heavier man
#                        moves the lighter one more; it dies away at RUCK_MEET_RECOIL_BRAKE) and the
#                        trunk takes the hit on physics (the partial ragdoll, RUCK_MEET_REACT times
#                        the push, so it rocks and the shoulders give), and they come down apart. The
#                        tap is still the palm that is on the ball (RUCK_CONTEST_BY_PALM), never a roll.
# The body stays facing the other man for the whole leap (his heading is held: the drift under
# the ball used to turn it, spinning the black ruckman through 180 degrees in the air). The
# hit is on the physics trunk with the arms kept on the hit-out clip (take_knock's arms false):
# it was first put on the whole ragdoll, whose loose arms swung through the trunk and behind
# the back (ruck_contest_check measures this), then on the animation's contact sway only, which
# read as no collision at all (playtest 2026-12-30: "the rucks look like they do not collide").
# All unplaytested feel guesses.
const RUCK_FACE_EACH_OTHER := true
const RUCK_MEET := true
const RUCK_MEET_SPEED := 3.0            # m/s
const RUCK_MEET_CONTACT := 0.85         # m
const RUCK_MEET_PUSH := 0.0             # m/s, a recoil off the common velocity (before the mass ratio): none, they close instead (RUCK_MEET_CLOSE)
const RUCK_MEET_REACT := 3.0            # the trunk's physics hit is this many times the speed he gave up along the line (the tilt is mostly the animation, below)
const RUCK_MEET_RECOIL_BRAKE := 5.0     # m/s^2: that recoil is gone in about a tenth of a second, so they come down engaged, not apart
const RUCK_MEET_BRAKE := 6.0            # m/s^2 on his drift in the air once the reach is over

# The ruck meeting, second pass (2026-12-30, from docs/REAL_AFL_CONTACT_2026.md section 2.1 and 2.4: the
# 2026 Grand Final highlights). The first pass threw each man back at 2.0 m/s, so the pair came down 1.75 m
# apart a quarter second after they met (ruck_contact_probe; the footage has them at about 0.65 m, hands on
# each other's chest, "they stay together") and the trunk tilted 0-5 degrees (the footage: 10-15, peaking
# about 0.1 s after the contact and gone by the landing). Now:
#  RUCK_MEET_COMMON      at the contact each man's horizontal velocity becomes the (capped, RUCK_MEET_COMMON_MAX)
#                        mass-weighted common velocity of the pair (perfectly inelastic, the capsule contact's own rule,
#                        PlayerController._exchange_contact_momentum):
#                        the closing speed is given away and not reversed. false = the old reversal.
#  RUCK_MEET_CLOSE       the pair then close a little, RUCK_MEET_CLOSE m/s each toward the other (about 0.1 m in all, the
#                        braking cuts it): in the footage the centres go from about 0.8 m at the contact to 0.65 m, which
#                        is what puts the palms on the chest (at 0.85 m the arm does not reach: ruck_contact_probe).
#  RUCK_MEET_TILT_*      the trunk tips RUCK_MEET_TILT_DEG away from the other man (full when he gave up
#                        RUCK_MEET_TILT_FULL_SPEED m/s along the line, a third of it at the least): up in
#                        about RUCK_MEET_TILT_RISE s, gone in about RUCK_MEET_TILT_FALL s more, on the
#                        spine (the physics trunk alone gave 0-5 degrees, the legs hold the hips);
#  RUCK_MEET_PALM*       the free (left) hand goes flat onto the other man's near shoulder and flank for RUCK_MEET_PALM_HOLD s
#                        (the tapping arm is never touched), the palm RUCK_MEET_PALM_AIR m off his shirt, on
#                        the models in FEND_STRIKE_MODELS (the tilt too). All unplaytested feel guesses.
const RUCK_MEET_COMMON := true
const RUCK_MEET_COMMON_MAX := 0.8       # m/s, the most the pair drifts on after the meeting (arms and knees take the rest)
const RUCK_MEET_CLOSE := 0.7            # m/s, each is also given this toward the other (before the mass ratio): a squeeze of about 0.1 m, so the palms reach (kept under BODY_CONTACT_REACT_SPEED 1.5 between them, or the capsules react twice)
const RUCK_MEET_TILT_DEG := 18.0
const RUCK_MEET_TILT_FULL_SPEED := 3.0  # m/s
const RUCK_MEET_TILT_RISE := 0.08       # s
const RUCK_MEET_TILT_FALL := 0.20       # s
const RUCK_MEET_PALM := true
const RUCK_MEET_PALM_HOLD := 0.30       # s
const RUCK_MEET_PALM_AIR := 0.02        # m
const RUCK_MEET_PALM_DEPTH := 0.10      # m, the front of his shoulder and flank from the line of his joints (the deltoid and lats)

# The same A press that attempts a Safe Mark becomes this once the ball
# isn't in the air (design brief: the action comes from "ball state +
# player state + proximity + input", not just the button). Wider and
# speed-responsive versus the passive walk-over GATHER_RADIUS, modelling a
# deliberate reach for a contested ground ball rather than the ball simply
# ending up underfoot.
const GROUND_PICKUP_RADIUS := 1.3              # m
const GROUND_PICKUP_LUNGE_PER_SPEED := 0.05    # m of extra reach per m/s of current speed


# ── Catch assist ─────────────────────────────────────────────────────
# "Make marking a little easier" — two independent, additive forgiveness
# levers rather than one blunt one, both still resolved physically (a
# wider real reach / a real attractive force) rather than a hidden
# probability bump, so RULES_REFERENCE.md §3's stance holds even while
# being more forgiving.

# Widens every mark tier's reach uniformly — applied as a flat bonus on
# top of MARK_CATCH_RADIUS (see PlayerController._ball_in_catch_reach)
# rather than folded into the per-tier scales, so the *relative*
# safe/running/aggressive risk relationship — the whole point of having
# three tiers — doesn't get flattened out by making them all easier by
# the same multiple.
## Was 0.5 (nudged up from 0.35); cut with the reach scales above, for the
## same "marks too easy" playtest. Unplaytested feel guess.
const MARK_ASSIST_RADIUS_BONUS := 0.1    # m

# "Catch gravity": a genuine small attractive force pulling the ball
# toward whichever uncontested (not-carrying) player is nearest while
# it's airborne — the same physical-forces mechanism drag/Magnus already
# are (Ball._integrate_forces), not a scripted snap onto a player. Full
# strength at point-blank range, fading to nothing at CATCH_GRAVITY_RADIUS.
## Was 3.25 m / 2.6 m/s² (widened from 2.75 / 2.2). Pulled back with the
## mark reach for the "marks too easy" playtest (2026-10-29): it bent a
## ball 3 m wide in toward whoever stood nearest. Unplaytested feel guess.
const CATCH_GRAVITY_RADIUS := 2.0        # m
const CATCH_GRAVITY_ACCEL := 1.6         # m/s^2 at point-blank range


# ── Character screen ─────────────────────────────────────────────────
# Ported from Prototype 1's character_state.py / character_render.py: a
# live attributes screen with two adjustable stats (Speed, Height) and a
# pixel-wipe entry/exit. P1's CHARACTER_SPEED_MIN/MAX (12..26) were
# abstract logical units/s on its diorama grid; here Speed is the
# player's effective SPRINT_SPEED in real m/s, so PLAYER_CONTROLLER's
# speed_scale (speed / CHARACTER_SPEED_DEFAULT) multiplies WALK/JOG/
# SPRINT uniformly. Height stays real centimetres — HumanoidRig's
# proportions already assume a 185cm baseline, so CHARACTER_HEIGHT_
# DEFAULT matches it exactly and height_scale becomes a uniform rig
# scale rather than a re-derived skeleton.
const CHARACTER_SPEED_MIN := 6.0        # m/s
const CHARACTER_SPEED_MAX := 11.0       # m/s
const CHARACTER_SPEED_STEP := 0.25      # m/s per Left/Right nudge
const CHARACTER_SPEED_DEFAULT := SPRINT_SPEED

const CHARACTER_HEIGHT_MIN := 165.0     # cm
const CHARACTER_HEIGHT_MAX := 205.0     # cm
const CHARACTER_HEIGHT_STEP := 1.0      # cm per Left/Right nudge
const CHARACTER_HEIGHT_DEFAULT := 185.0 # matches HumanoidRig's HIP_HEIGHT rig

# Kicking Power is a straight multiplier on KICK_MIN/MAX_SPEED (see
# PlayerController._kick_parameters), so it scales range the same way a
# harder-struck ball naturally would. Kicking Accuracy is inverted from
# how it reads on screen: 1.0 (full bar) is pinpoint, 0.0 (empty bar) is
# KICK_ACCURACY_MAX_SPREAD_DEG of random aim error in every direction —
# see PlayerController._dispose's KICK branch for where the error is
# actually rolled (at the moment of the kick, not before — the on-screen
# trajectory cue shows the aimed path, since the error isn't knowable
# ahead of it).
const CHARACTER_KICK_POWER_MIN := 0.7
const CHARACTER_KICK_POWER_MAX := 1.3
const CHARACTER_KICK_POWER_STEP := 0.05
const CHARACTER_KICK_POWER_DEFAULT := 1.0

const CHARACTER_KICK_ACCURACY_MIN := 0.0
const CHARACTER_KICK_ACCURACY_MAX := 1.0
const CHARACTER_KICK_ACCURACY_STEP := 0.05
const CHARACTER_KICK_ACCURACY_DEFAULT := 0.8

# Agility is a unitless multiplier (1.0 == baseline tuning), not an SI
# quantity like Speed/Height. It drives how fast a player turns out of a
# backpedal (Tuning.backpedal_turnout_duration) and, more gently, the
# plant-and-pivot / rig-facing turn rates (Tuning.agility_turn_rate_mult).
# PlayerController.agility_scale is CharacterProfile.agility / DEFAULT.
const CHARACTER_AGILITY_MIN := 0.6
const CHARACTER_AGILITY_MAX := 1.5
const CHARACTER_AGILITY_STEP := 0.05
const CHARACTER_AGILITY_DEFAULT := 1.0

# Jump (6AD, playtest 2026-11-11: "a high jump stat jumps far higher") is a
# unitless multiplier on how HIGH a player leaves the ground: the (Y) mark's
# leap, the (A) mark's hop, the ruck tap and the fist. Height goes with
# takeoff speed squared, so Tuning.jump_speed scales the speed by the root:
# the (Y) leap's 0.82 m is 0.57 m at 0.7 and 1.22 m at 1.5. The leap's
# timing (ACTION_CONTACT) doesn't move, so the Stage 3 mark cue stays right
# for every jump value; what changes is how high the hands are when it
# resolves, which is MarkContest's height input. Unplaytested feel guesses.
const CHARACTER_JUMP_MIN := 0.7
const CHARACTER_JUMP_MAX := 1.5
const CHARACTER_JUMP_STEP := 0.05
const CHARACTER_JUMP_DEFAULT := 1.0

# Contested marks (6AE, MarkContest: the tackle formula's twin). A player
# counts as in the contest while they're attempting a mark with the hands
# within MARK_CONTEST_REACH of the ball; wider than any tier's own catch
# reach (about 1.0-1.2 m), so a rival about to get there is weighed too.
# MARK_CONTEST_HANDS_LOW / HIGH bracket the height input: the hands of the
# shortest player standing, to the tallest at the top of a full-jump leap.
# The body input is mass x run at the ball against MARK_CONTEST_BODY_REF_
# MASS at a sprint; a player standing under it still counts as moving at
# MARK_CONTEST_BODY_MIN_SPEED, so mass matters in a standing pack.
# Unplaytested feel guesses.
const MARK_CONTEST_REACH := 1.5            # m, hands to ball
const MARK_CONTEST_HANDS_LOW := 1.2        # m above the ground
const MARK_CONTEST_HANDS_HIGH := 2.9       # m
const MARK_CONTEST_BODY_REF_MASS := 100.0  # kg
const MARK_CONTEST_BODY_MIN_SPEED := 2.0   # m/s

# ── Career ───────────────────────────────────────────────────────────
## A Career player's trainable attributes (speed, kick power, kick
## accuracy, agility, jump) are stored as levels, one per square of the stat bar,
## not as free floats: the upgrade system hands out whole squares (see
## docs/CAREER_AUDIT.md), so a value between two squares has nowhere to
## come from. Level 0 is the CHARACTER_*_MIN above, this many is the MAX,
## linear between. Must match StatRow.SEGMENTS so a level is a square.
const CAREER_ATTRIBUTE_LEVELS := 9

## Career HEIGHT is picked once, on the create screen (CHARACTER_HEIGHT_MIN..MAX,
## default CHARACTER_HEIGHT_DEFAULT) and is fixed for the career: it is not an
## attribute or an upgrade, and since 2026-12-28 changing position no longer
## changes it. These per-position heights are only what a save from before then
## is pinned to when it first loads (CareerProfile.height_for_role()).
const CAREER_HEIGHT_RUCK := 200.0      # cm, unplaytested feel guess
const CAREER_HEIGHT_KEY := 193.0       # cm — FB/CHB/CHF/FF, unplaytested feel guess
const CAREER_HEIGHT_MEDIUM := 185.0    # cm — flanks, wings, centre, ruck rover; unplaytested feel guess
const CAREER_HEIGHT_SMALL := 178.0     # cm — pockets, rover; unplaytested feel guess

## The level every trainable attribute starts on when a career begins, by
## CareerProfile difficulty: Easy one square, Hard none (the Tuning
## minimums). User's numbers.
const CAREER_START_LEVEL_EASY := 1
const CAREER_START_LEVEL_HARD := 0

## Upgrades earned per real (played, not dev-simmed) Career match, each one
## a square on any attribute (Edit Player). User's numbers; the plan's
## earlier "3 for now" came before difficulty existed.
const CAREER_UPGRADES_PER_GAME_EASY := 5
const CAREER_UPGRADES_PER_GAME_HARD := 2
## A game you sim (CareerProfile.sim_current_round(), the dashboard's F8 / F9)
## earns this share of a played one's upgrades: 2026-12-28 playtest, "simming gives
## no upgrades, change this to just give a quarter as much as playing the full
## game". The fraction is carried between sims (CareerProfile.upgrade_credit), so
## five a game is 1.25 a sim: 1, 1, 1, 2 over four. A round you sit out injured
## still earns nothing, you weren't there. Unplaytested feel guess.
const CAREER_SIM_UPGRADE_SHARE := 0.25
## Highest level an attribute can reach in league tier 0 (Juniors); each
## league up allows one more, to CAREER_ATTRIBUTE_LEVELS at the top.
## Unspent upgrades bank, so promotion is what unlocks growth — without a
## cap Easy maxed everything inside the first season. Unplaytested feel
## guess.
const CAREER_ATTRIBUTE_CAP_START := 4

## Generated players in league tier N (CareerSeason.LEAGUES) get attributes
## between level N and N + this, so Juniors sides sit near the bottom of
## the range and each promotion meets a stronger league. Unplaytested feel
## guess.
const CAREER_LEAGUE_BAND_WIDTH := 4
## Ladder places promoted at the end of a season (out of a 12-team league).
const CAREER_PROMOTION_PLACES := 2
## A promotion is earned, not just a ladder place (CareerProfile.promotion_
## earned()): the finish has to be in the promotion places AND the share of
## your games won has to beat this (strictly), so a top-two side that lost
## most of a short season still plays another year. Even then you may choose
## to stay (the season summary's other chip). Unplaytested feel guess.
const CAREER_PROMOTION_MIN_WIN_SHARE := 0.5

## Off-screen box scores (CareerLeagueStats): what one side's 18 players
## add up to in a game nobody plays, so the league stats page and the
## dev-simmed rounds have numbers. Aimed at what the live Career matches
## produce (docs/REAL_AFL_REFERENCE.md: about 82 kicks, 15 handballs, 44
## marks and 24 tackles a match between the two sides), split per side.
## Never used inside a match. Unplaytested feel guess.
const CAREER_SIM_KICKS := 41.0
const CAREER_SIM_KICKS_SD := 6.0
const CAREER_SIM_KICKS_PER_OVR := 0.15    # extra kicks per point of OVERALL advantage
const CAREER_SIM_HANDBALLS := 8.0
const CAREER_SIM_HANDBALLS_SD := 3.0
const CAREER_SIM_MARKS := 22.0
const CAREER_SIM_MARKS_SD := 5.0
const CAREER_SIM_TACKLES := 12.0
const CAREER_SIM_TACKLES_SD := 3.5
const CAREER_SIM_HITOUTS := 9.0
const CAREER_SIM_HITOUTS_SD := 3.0

## Off-screen results for the league games you don't play (CareerSeason.
## sim_match) — goals and behinds drawn around these per side, nudged by
## the two teams' average OVERALL. Never used inside a match: RULES_
## REFERENCE §3's no-dice rule is about contests, and these games have no
## contests to decide. Aimed at what 4 × QUARTER_LENGTH of play produces;
## unplaytested feel guess, re-aim once there are real Career scorelines.
const CAREER_SIM_GOALS := 4.0            # mean goals per side
const CAREER_SIM_GOALS_SD := 1.8
const CAREER_SIM_GOALS_PER_OVR := 0.12   # extra goals per point of OVERALL advantage
const CAREER_SIM_BEHINDS := 3.0          # mean behinds per side
const CAREER_SIM_BEHINDS_SD := 1.5

## Career difficulty on the opposition (docs/CAREER_AUDIT.md Phase 8). The
## opponents' generated attribute band moves this many levels
## (CareerSeason.league_band(); your own teammates keep the league's band),
## and the away AI's tackle commitment (AIBrain.press_intensity) and
## loose-ball reaction delay (AIBrain.reaction_scale, a multiplier on
## AI_LOOSE_BALL_REACTION_MIN/MAX) scale with it. No dice anywhere: these
## change attributes and timings, and physics still decides every contest
## (RULES_REFERENCE §3). Unplaytested feel guesses.
const CAREER_OPPONENT_BAND_SHIFT_EASY := -1
const CAREER_OPPONENT_BAND_SHIFT_HARD := 1
const CAREER_AI_PRESS_EASY := 0.85
const CAREER_AI_PRESS_HARD := 1.15
const CAREER_AI_REACTION_EASY := 1.3
const CAREER_AI_REACTION_HARD := 0.75

## Career health and injuries (CareerHealth, 2026-12-25). Your player has a
## health % (100 fresh). A match takes some off for playing at all and more
## for every hard hit: a fall to the turf (PlayerController.body_hit "fall",
## sized by the hit's impulse against CAREER_BODY_FALL_REF_IMPULSE) and every
## knock taken on the feet (a "contact", sized by TackleBalance's balance
## loss b, 0-1). Below CAREER_HEALTH_FIT the body plays worse; weeks of rest
## and the Recovery treatments put it back; a worn-out body that keeps taking
## hits can pick up an injury that costs games. None of it is a contest in a
## match (RULES_REFERENCE §3): health only scales the player's attributes
## before the whistle, and the injury roll is a seeded career-level draw made
## after the match, like CareerSeason.sim_match. All unplaytested feel guesses
## until the body_load_probe numbers are checked against a real playtest.
const CAREER_HEALTH_FIT := 70.0                ## at or above this the player is at full strength
const CAREER_HEALTH_MAX_PENALTY := 0.20        ## attribute scale lost at 0 % health (0.2 = 20 % slower)
const CAREER_HEALTH_HURT_CAP := 45.0           ## effective health when playing through an injury
const CAREER_BODY_FALL_REF_IMPULSE := 400.0    ## N·s of a "normal" bump or tackle fall (severity 1.0)
const CAREER_BODY_FALL_COST := 2.0             ## health points a reference fall costs
const CAREER_BODY_CONTACT_COST := 0.6          ## health points per unit of balance loss on a knock
const CAREER_BODY_MATCH_WEAR := 4.0            ## health points just for playing four quarters
const CAREER_BODY_MATCH_MAX := 40.0            ## most one match can take off
const CAREER_HEALTH_WEEKLY_REST := 8.0         ## health a week of ordinary rest gives back
const CAREER_HEALTH_OFFSEASON_REST := 45.0     ## and the off-season between two seasons
const CAREER_RECOVERY_HOURS := 6               ## recovery time you have each week (hours)
const CAREER_INJURY_RISK_BELOW := 55.0         ## below this health after a match the injury risk starts
const CAREER_INJURY_RISK_MAX := 0.55           ## risk at 0 % health after a match
const CAREER_INJURY_BIG_HIT := 1.6             ## a single fall this many reference falls hard is a "big hit"
const CAREER_INJURY_BIG_HIT_RISK := 0.12       ## extra risk when the match had one
const CAREER_INJURY_PLAYED_HURT_GAMES := 1     ## games an injury is aggravated by when you play through it
const CAREER_INJURY_PLAYED_HURT_COST := 12.0   ## and the health it costs
const CAREER_INJURY_MAJOR_GAMES := 8           ## a major injury left alone
const CAREER_INJURY_SURGERY_GAMES := 4         ## the same injury after surgery
const CAREER_INJURY_OFFSEASON_GAMES := 4       ## games of an injury the off-season heals

## Quick-play difficulty (Settings.quick_difficulty, the FULL GAME pregame
## DIFFICULTY card). It moves the opposition's attributes, and from
## QUICK_TEAMMATE_BOOST_FROM your teammates' too: every
## AWAY player gets his own random draw (RosterGenerator.difficulty_squad())
## of speed, agility, jump, kick power, kick accuracy and height, each as the
## Tuning default plus an offset drawn between the two fractions below of
## that stat's MIN..MAX span, clamped to the range. NORMAL straddles the
## defaults, so on average it is the old even match (everyone on defaults);
## EASY sits below, HARD above. Offsets from the default rather than Career's
## level bands because the defaults sit at different points of their ranges
## (KICK_ACCURACY 0.8 is near the top, JUMP 1.0 near the bottom): a band of
## levels would make a NORMAL side kick worse than yours. The only decision a
## level changes is how keen the AI is to shoot (AI_SHOT_*, below); the rest of
## the AI's tactics are the later Deep-Q stage. Unplaytested feel guess.
const QUICK_DIFFICULTY_OFFSETS: Array[Vector2] = [
	Vector2(-0.30, -0.05),   # EASY
	Vector2(-0.10, 0.10),    # NORMAL
	Vector2(0.05, 0.30),     # HARD
	Vector2(0.20, 0.45),     # ELITE
]
## Height's offset is this share of the others': height also scales the rig,
## so a HARD side shouldn't be a team of giants. Unplaytested feel guess.
const QUICK_DIFFICULTY_HEIGHT_SHARE := 0.5
## From this level (Settings.Difficulty.HARD) your CPU teammates get the same
## offsets, added to what they already play on (RosterGenerator.quick_home_stats);
## your own slot never does. 2027-01-01: "boost teammates too", so HARD and ELITE
## are a better competition rather than a better opposition.
const QUICK_TEAMMATE_BOOST_FROM := 2

## FULL GAME pregame QUARTER LENGTH options (Settings.quarter_length_index),
## in seconds, shortest first. 2 MIN is the old fixed QUARTER_LENGTH and stays
## the default (index 0); 3 MIN was added 2026-12-29; 20 MIN is a real AFL
## quarter without time-on. Career keeps QUARTER_LENGTH. Settings saves the
## length in seconds, not the index, so adding an option never moves a saved one.
const QUARTER_LENGTH_OPTIONS: Array[float] = [120.0, 180.0, 300.0, 600.0, 1200.0]
## What the saved index meant before 2026-12-29 (the table without 3 MIN), to
## read an old settings file once: Settings.quarter_index_from_save.
const QUARTER_LENGTH_OPTIONS_LEGACY: Array[float] = [120.0, 300.0, 600.0, 1200.0]

## TeamKit.contrast() score an AWAY preset's jersey must reach against
## HOME's before it's used (see team_kit.gd). Default gold vs the red away
## preset scores ~0.77; crimson vs that red ~0.1. Unplaytested feel guess.
const AWAY_KIT_MIN_CONTRAST := 0.6
## Radius of the sock tube added over an imported character's lower leg
## (HumanoidRig._add_imported_socks) — the Blender models have bare legs and
## no sock material. Slightly fatter than the procedural shin's 0.062 so it
## sits over the skinned calf. Unplaytested feel guess, needs eyes.
const IMPORTED_SOCK_RADIUS := 0.07
## Fraction of the shin, measured up from the ankle, the sock covers.
const IMPORTED_SOCK_COVERAGE := 0.7

const KICK_ACCURACY_MAX_SPREAD_DEG := 12.0  # deg of random error at zero accuracy

const CHARACTER_TRANSITION_TIME := 0.3  # s, pixel-wipe cover/reveal duration


# ── AI ───────────────────────────────────────────────────────────────
# Deliberately simple: chase the loose ball, run the carry toward goal,
# press the opposing carrier, otherwise drift toward a kickoff slot. Not
# a tactics system — a baseline to prove the match loop, tuned by feel
# from here.
const AI_KICK_RANGE := 45.0            # m from the goal line at which a carrier shoots (and only a shot in reach: AIBrain._shot_charge)
const AI_PRESSURE_RADIUS := 4.0        # m opponent proximity that forces a quick disposal
const AI_SUPPORT_PULL := 0.35          # 0..1, how far off-ball players drift toward the ball
# Lead runs (2026-12-09, FIFA's off-ball movement). While a teammate has the
# ball, the AI_LEAD_RUNNERS nearest the space ahead of him break for it
# instead of drifting toward the ball, one to each side, so the carrier has
# someone to give it to and PassLead has a runner to lead. A runner's target
# is AI_LEAD_AHEAD metres ahead of the carrier and AI_LEAD_LATERAL to the side
# he is already on (a further AI_LEAD_OPEN_SHIFT out if an opponent is on it),
# and moves with the carrier, so a carrier on the run keeps his runners
# running. Only a teammate between AI_LEAD_MIN_DIST and AI_LEAD_MAX_DIST of the
# carrier and no more than AI_LEAD_BEHIND_ALLOWANCE behind him is a candidate.
# Re-ranked every AI_LEAD_RECHECK seconds. AI_OFFBALL_RUNS false is the old
# drift. All unplaytested feel guesses; measured by ai_flow_check.
const AI_OFFBALL_RUNS := true
const AI_LEAD_RUNNERS := 2
const AI_LEAD_AHEAD := 16.0
const AI_LEAD_LATERAL := 7.0
const AI_LEAD_OPEN_SHIFT := 6.0
const AI_LEAD_MIN_DIST := 8.0
const AI_LEAD_MAX_DIST := 40.0
const AI_LEAD_BEHIND_ALLOWANCE := 3.0
const AI_LEAD_GAIT := 0.9
const AI_LEAD_RECHECK := 0.4           # s

# Off-ball flow (2026-12-14, docs/REAL_AFL_REFERENCE.md section 4, measured by
# scripts/dev/off_ball_check.gd). Until now a player without a job went to his
# formation slot and stopped: 85% of the defenders in an all-AI match were
# standing still facing wherever their last step left them, the team's shape
# did not follow the ball (the mean X of a side against the ball's X had a slope
# of 0.03), and nobody was within 2 m of an opponent unless he was chasing
# him. With this on, whoever does not have the ball, is not chasing it and is not
# a lead runner:
#  - HOLDS A ZONE THAT FOLLOWS THE BALL: his formation slot pulled
#    AI_FLOW_ZONE_PULL of the way to the ball (AI_FLOW_CARRIER_PULL when the ball
#    is in an opponent's hands), so a side's shape shifts with the play instead
#    of snapping back to the kickoff layout the moment the other team has it.
#  - KEEPS MOVING: inside AI_FLOW_HOLD_RADIUS of where he should be he paces
#    across the line to the ball at AI_FLOW_HOLD_GAIT, a sway of
#    AI_FLOW_HOLD_PERIOD seconds, instead of stopping in the dead zone.
#  - READS THE PLAY: PlayerBrain.look_direction points the body at the ball
#    while he is walking (below AI_FLOW_LOOK_SPEED, released again above
#    AI_FLOW_LOOK_RELEASE_SPEED); a player running somewhere faces where he runs.
#  - A LOOSE BALL has a second player on it: the second closest teammate,
#    inside AI_FLOW_FALL_RANGE, goes to the fall of the ball (AI_FLOW_FALL_GAIT)
#    and stops AI_FLOW_FALL_STOP short of it, for the spill and the crumb.
#  - PRESSES WITH A BEAT'S DELAY: the nearest defender waits AI_FLOW_PRESS_DELAY
#    (scaled by the team's reaction_scale, plus or minus a quarter) after a new
#    carrier takes the ball before he may tackle. Without it a man shadowed at
#    two metres was tackled the frame the ball arrived: 300 s of an all-AI match
#    went from 35 kicks and 22 tackles to 4 to 21 kicks and 35 to 49 tackles,
#    every contest a ball-up and every player in the pack.
#  - OPEN BEATS FORWARD when a carrier picks a receiver (AI_FLOW_DISPOSAL_W_*):
#    with a man on every teammate, almost every forward target is covered, and the
#    old weights threw the ball into them. Retention (the next player to gather a
#    pass is a teammate) was 70% with the old AI and 54% with the flow; weighting
#    openness over forwardness brings it to about 60%.
#  - HANDBALLS ARE FOR PRESSURE: with the team close around the carrier a pass
#    inside AI_HANDBALL_MAX is almost always a handball, 1.0 to 1.5 of them a
#    kick against the real 0.5. An unpressured carrier handballs only inside
#    AI_FLOW_HANDBALL_FREE and kicks past it; a pressured one still handballs
#    inside AI_HANDBALL_MAX.
#  - A CARRIER IS PRESSURED ONLY BY A MAN INSIDE AI_FLOW_PRESSURE_RADIUS: a man
#    shadowing goal-side sits inside AI_PRESSURE_RADIUS (4 m) all the time, so a
#    marked forward never shot (2.0 shots in 300 s against 3.5) and every carrier
#    was hurried into a disposal the moment he got the ball.
#  - MATCHUPS (AI_FLOW_MATCHUPS, OFF): each of those players shadows his opposite
#    number (TeamFormation.MIRROR_SLOT: full forward against full back, centre
#    against centre) when that man is within AI_FLOW_MAN_RANGE of the ball,
#    standing AI_FLOW_MARK_GAP (scaled by the team's press_intensity) on the goal
#    side of him and following him at his own speed plus AI_FLOW_CATCHUP per
#    metre of lag; a man far from the ball is left to the zone. It is what real
#    defenders do and it moves the box score toward the real ratios (handballs
#    per kick 0.26 to 0.42, real 0.5), but it costs another 5 points of pass
#    retention and about 0.3 ms a frame, so it waits for a playtest.
# Measured, all-AI Full Game, six seeds of 300 s each (means), old AI -> flow ->
# flow with matchups:
#   off-ball players standing        63%  ->   9%  ->  14%
#   facing the ball                  33%  ->  85%  ->  86%
#   within 3 m of an opponent        10%  ->  32%  ->  28%
#   teammates within 4 / 8 m of him  0.05 / 0.28 -> 0.22 / 0.75 -> 0.26 / 0.91
#   mean distance to the ball        60 m -> 40 m  ->  38 m
#   kicks / handballs / marks / tackles  35.5 / 11.0 / 24.2 / 22.0 -> 49.0 / 12.2 / 32.5 / 18.3 -> 41.3 / 16.3 / 24.7 / 21.2
#   goals + behinds                  3.5  ->  3.5  ->  3.2
#   pass retention (the next player to gather is a teammate)  70% -> 59% -> 54%
# The retention cost is the price of a side that stays close to the ball: the old
# 70% was earned against defenders who stood still 86% of the time, and a kick's
# first touch is about 10 m from the receiver (a measure of the kicking, not the
# movement), so with opponents at the fall of every kick more of them gather it.
# The old behaviour (slot, stop) is AI_OFFBALL_FLOW false. Every number is an
# unplaytested feel guess (docs/GAME_AUDIT.md section 1 has the whole table).
# The team Edit press dial and the Career difficulty still scale the press delay
# and, with matchups, the gap (press_intensity).
const AI_OFFBALL_FLOW := true
# EFFORT RUNS (2026-12-27, the user: the AI should sprint more). Off the ball it
# walked or jogged to its spot however far off it was, and sprinted 3% of a
# match. Now, in live play, a player more than AI_EFFORT_NEAR from where he
# should be picks up the pace, flat out by AI_EFFORT_FAR: the run back after a
# turnover and the push up behind a long kick. It fades out as his stamina
# falls from AI_EFFORT_FRESH to AI_EFFORT_SPENT, so a tired man saves what he
# has for the ball. Stoppages and the walk back after a goal are unchanged.
# Unplaytested feel guesses; stamina_check `-- --match` measures them.
const AI_EFFORT_RUNS := true
const AI_EFFORT_NEAR := 6.0            # m
const AI_EFFORT_FAR := 16.0            # m
const AI_EFFORT_SPENT := 0.3           # stamina
const AI_EFFORT_FRESH := 0.55

# COACH TACTICS (2027-01-02, docs/COACH_MODE_AUDIT.md). What a side's game plan
# adds to the AI; none of it happens to a side without one. All unplaytested
# feel guesses.
#  - FORMATION, the user's definition: an attacking side sets up on the attacking
#    goal side of its opponents (COACH_SIDE_GAP in front of its opposite number),
#    a defensive side on the side nearer the goals it defends. It does so at the
#    bounce and whenever it hasn't the ball, picking up its man as with
#    AI_FLOW_MATCHUPS; with the ball it keeps that side of him while he is within
#    COACH_SIDE_RANGE. It also moves with
#    the ball unevenly: eager the way it leans, reluctant the other way, so an
#    attacking side is slow back and can be countered.
const COACH_SIDE_GAP := 2.0             # m; inside 3 m he still counts as marked
const COACH_SIDE_RANGE := 18.0          # m from his spot to his opposite number
const COACH_LEAN_EAGER := 1.5           # x the pull to the ball, the way it leans
const COACH_LEAN_RELUCTANT := 0.5       # x the pull the other way
const COACH_ATTACK_FORWARD_WEIGHT := 0.08   # disposal: forward over open, attacking
#  - PRESSURE: from COACH_SECOND_PRESS_AT a second man closes the carrier.
const COACH_SECOND_PRESS_AT := 1.15     # press_intensity (TIGHT is 1.3)
const COACH_SECOND_PRESS_RANGE := 20.0  # m
#  - RUN AND CARRY: an unpressured carrier runs on before he looks for a pass.
const COACH_CARRY_RUN_MAX := 14.0       # m at the top of the slider
const COACH_CARRY_SPACE := 2.5          # m: he runs while nobody is closer than this
const COACH_CARRY_EFFORT := 0.6         # at the top: off-ball sprints start this much sooner
#  - BALL MOVEMENT also moves where runners lead and support: at the full pull a
#    corridor side's runs end in the middle, a boundary side's out wide.
const COACH_WIDTH_PULL := 0.7
const COACH_WIDE_LANE := 0.75           # share of the half width a boundary lead aims for
const AI_FLOW_MATCHUPS := false        # the SHADOWS HIS MAN bullet above; see the note on it
const AI_FLOW_MARK_GAP := 3.5          # m: goal side of the man
const AI_FLOW_MAN_RANGE := 45.0        # m: the man must be this near the ball to be shadowed
const AI_FLOW_CATCHUP := 1.5           # m/s of extra speed per metre behind his spot
const AI_FLOW_ZONE_PULL := 0.35        # 0..1: slot toward the ball for a player with no man
const AI_FLOW_CARRIER_PULL := 0.35     # 0..1: the same once the carrier is an opponent
const AI_FLOW_HOLD_RADIUS := 1.6       # m: inside this of his spot he paces rather than goes
const AI_FLOW_HOLD_GAIT := 0.30        # about 1.5 m/s
const AI_FLOW_HOLD_PERIOD := 5.0       # s per sway
const AI_FLOW_LOOK_SPEED := 2.2        # m/s: face the ball below this
const AI_FLOW_LOOK_RELEASE_SPEED := 3.2  # m/s: face the heading again above this
const AI_FLOW_FALL_RANGE := 22.0       # m: the second player goes to a loose ball within this
const AI_FLOW_FALL_STOP := 5.0         # m: and stops this short of it
const AI_FLOW_FALL_GAIT := 0.8
const AI_FLOW_PRESS_DELAY := 0.7       # s a new carrier is left alone by the nearest defender before he tackles
const AI_FLOW_HANDBALL_FREE := 10.0    # m: an unpressured carrier handballs only inside this
const AI_FLOW_PRESSURE_RADIUS := 3.0   # m: with the flow a carrier is pressured (hurried into a disposal, shot off) only by a man this close; AI_PRESSURE_RADIUS is 4

# ── Learned positioning (DQL, docs/DQL_PLAN.md) ──────────────────────
# What a choice of the learned network means on the ground (DqlState). The
# first three are unplaytested feel guesses; changing any of them changes what
# a trained network was trained on, so train again after.
const AI_DQL_INTERVAL := 0.5        # s between one off-ball player's choices
const AI_DQL_STEP := 12.0           # m a choice moves him from where the AI would send him
const AI_DQL_GOAL_SIDE_GAP := 2.5   # m goal side of his man for GOAL_SIDE
const AI_DQL_GAIT := 0.85           # pace of a chosen run (effort runs may make it a sprint)
const AI_DQL_LEAD_RANGE := 65.0     # m: leading runs only, and only this near the teammate with the ball

## Off by default, and not to be turned on in real matches without the
## user's say-so. On, AIBrain
## stops being Safe-only. It leaps (Aggressive) for a contested kick, on
## the MarkCueModel countdown with its press gate. It taps Running in
## stride when it's moving at pace and the ball is in Running's reach.
## Otherwise it holds Safe as before. The model only times the press;
## the tier choice is a fixed rule, and the catch is still decided by
## reach + timing (RULES_REFERENCE.md §3). AIBrain.use_mark_cue_model
## starts from this, so a dev check can flip it for one run.
const AI_MARK_USE_CUE_MODEL := false
## With the flag on: only take a ball in stride (Running) when its
## straight-line closest approach comes this far inside Running's reach —
## the prediction ignores gravity's curve, so not right at the edge.
## Unplaytested feel guess.
const AI_MARK_RUNNING_TAKE_FRACTION := 0.75
## Marking packs in matches (2026-11-24, "bring the ragdolling pack into
## real matches ... multiple bodies going for the mark"): with the cue
## model flag above off, an AI still leaps (Aggressive) for a contested
## kick, an opponent within MARK_CONTEST_RANGE of the ball, on the shipped
## cue's countdown (MARK_CUE_SOURCE), and holds Safe otherwise, exactly as
## before. Without it AI never left the ground (a 600 s all-AI match: 3
## marking hops), so packs (Tuning's "Marking pack") could never form.
## Running marks are untouched: that's the cue model flag's. A leap at a
## ball it then can't reach is a real whiff, the risk a human takes too.
const AI_MARK_PACK_LEAP := true

## Team Edit expansion (polish-pass brief: Ball Movement preference — see
## AIBrain._lateral_target_z()). How close to the actual boundary a fully
## boundary-committed lateral target sits — short of 1.0 so "commits to the
## wing" still means "runs it down the flank", not "hugs the out-of-bounds
## line".
const AI_BOUNDARY_LEAN_FRACTION := 0.85

# A human notices a loose ball and starts moving with a beat of reaction
# time; an AI polling ball.holder() every frame does not. Without this, AI
# wins effectively every race to a loose ball (it also defaults to sprint
# gait, see _think_loose_ball) and the human can end up never touching the
# ball in a full match. Randomised per player so a whole team doesn't react
# in lockstep.
const AI_LOOSE_BALL_REACTION_MIN := 0.15   # s
const AI_LOOSE_BALL_REACTION_MAX := 0.40   # s
## The AI ruckman's reaction to the toss (AIBrain.wants_hit_out): seconds from the ball
## being in the air to his tap, scaled by reaction_scale. Unplaytested feel guess.
const AI_RUCK_REACTION := 0.12
## The two nominated AI ruckmen stand where FullGame placed them and face the ball while the
## contest lasts, instead of being walked back to their slots and sent after the loose ball
## (AIBrain._think_ruck_contest; playtest 2026-12-28, "the opposition ruckman ... just goes
## for the ball/player and doesn't compete for the ruck tap"). And his leap is timed from the
## ball's own climb (the palm arrives as it tops out), not a fixed delay. false = the old
## behaviour. Unplaytested feel guesses.
const AI_RUCK_HOLDS_SPOT := true
const AI_RUCK_TIMES_THE_TOP := true
## How far an AI ruckman steps in under the toss from where he was put (m).
const AI_RUCK_STEP := 1.0

# ── AI disposal target selection (ai_brain.gd _best_disposal_target / _think_carrying) ──
# Feel-tuned AI judgement, the same standing as AI_KICK_RANGE / AI_SUPPORT_
# PULL above — NOT Aussie Rules rule numbers. They decide which teammate a carrying
# AI gives it to when a shot at goal isn't on; before this pass there was
# nothing here at all (the AI fired every disposal down its own run line).
const AI_DISPOSAL_MIN := 6.0            # m — nearer than this isn't a real disposal option
const AI_HANDBALL_MAX := 18.0          # m — inside this the AI handballs the pass; past it, kicks
const AI_KICK_MAX := 50.0              # m — no target further than this is weighed
const AI_KICK_MIN := 17.0              # m — a pass nearer than this is a handball, never a kick (15 m is the shortest kick that can be marked; unplaytested feel guess)
const AI_DISPOSAL_MIN_FORWARD := -0.15 # dot(dir-to-mate, dir-to-goal); below = backwards, rejected unless pressured
const AI_LANE_BLOCK_RADIUS := 1.6      # m — an opponent within this of the pass line kills that option
const AI_DISPOSAL_SCORE_FLOOR := 0.35  # 0..1 — no teammate above this: keep running / blind fallback
const AI_DISPOSAL_W_FORWARD := 0.50    # weight: how far toward goal the pass advances it
const AI_DISPOSAL_W_OPEN := 0.35       # weight: how much room the receiver has (nearest opponent to them)
const AI_DISPOSAL_W_DIST := 0.15       # weight: shorter is safer
const AI_PASS_KICK_CHARGE := 0.55      # kick charge fraction for a pass to a teammate (a shot is charged to its distance: AI_SHOT_CARRY_PAST)
# 2026-12-09: a pass kick is charged to the distance to the receiver's lead
# point (PassLead; the old fixed 0.55 above reaches ~30 m whoever it's for)
# and aimed at that point on every frame of the wind-up and the hold, so it
# arrives where a running receiver will be. Off: the fixed charge, aimed at
# where the receiver stands (the 2026-11-16 fix of this kind, charge only, was
# reverted: it didn't move kick_turnover_check; this adds the lead).
# Unplaytested; measured by ai_flow_check.
const AI_PASS_LEAD := true
const AI_AIM_TURN_FRAMES_HANDBALL := 2 # physics frames the body pre-turns onto a handball target before release
const AI_AIM_TURN_FRAMES_KICK := 6     # ditto for a kick — longer, an AI kick's aim locks to body facing at stance start

# ── AI goal kicking (2026-11-21, ai_brain.gd _shot_point / _shot_charge) ──
# The playtest note "the AI misses even within range": scripts/dev/
# goal_kick_check.gd measured live AI shots falling short (a fixed 0.75
# charge at any distance, a 0.4 one under pressure) and 9-12 deg off-line
# (charged at a full sprint, the carry's momentum carried into the ball,
# the aim locked at stance start). A shot now aims at the goal's centre
# with the charge that carries it AI_SHOT_CARRY_PAST beyond the line,
# squares up first and jogs while charging; PlayerController steers an AI
# kick's aim at its target through the stance, allowing for momentum.
const AI_SHOT_CARRY_PAST := 6.0        # m beyond the goal line a shot is charged to land. Unplaytested feel guess
const AI_SHOT_HOLD_GAIT := 0.3         # 0..1 gait while a shot squares up and charges (was the full carry gait). Unplaytested feel guess
const AI_SHOT_TURN_FRAMES := 8         # physics frames squaring up to goal before the stance. Unplaytested feel guess
# 2026-12-04 audit: every staged AI shot from inside 35 m went through
# (goal_kick_check.gd), and a carrier deep in a pocket still shot. Each AI
# shot now carries its own aim error, a normal spread in degrees of
# BASE + PER_10M per 10 m past FROM, scaled by the kicker's kicking accuracy
# (SKILL_SCALE.x at 0, .y at 1) and by PRESSURE_SCALE for a snap under
# pressure; and a shot needs the goal mouth to fill MIN_MOUTH_DEG.
# Aimed for: 15-25 m nearly always, 35 m about two in three, 45 m about
# half, at the default 0.8 accuracy. Unplaytested feel guesses.
const AI_SHOT_AIM_SD_BASE_DEG := 2.5
const AI_SHOT_AIM_SD_PER_10M_DEG := 2.0
const AI_SHOT_AIM_SD_FROM := 15.0      # m from goal where the extra spread starts
const AI_SHOT_AIM_SKILL_SCALE := Vector2(1.6, 0.6)
const AI_SHOT_AIM_PRESSURE_SCALE := 1.5

# How keen a CPU carrier is to have a shot, by level (AIBrain.shot_level, in
# Settings.Difficulty order: EASY, NORMAL, HARD, ELITE). 2027-01-01 playtest:
# "sometimes it is within range but won't kick for goal ... go for goal
# slightly more on higher difficulty". Before this every level shot from 45 m
# at most, never with the mouth under 5 deg (the boundary side) and never with
# a man inside AI_FLOW_PRESSURE_RADIUS if any teammate was on, so an ELITE
# kicker with a 60 m leg centred it from 50. The longer range is only a limit:
# AIBrain._shot_charge still refuses a kick this leg can't make (a full kick
# is about 34-43 m on EASY, 42-49 NORMAL, 48-59 HARD, 55-64 ELITE), and past
# shot_range wants one that carries it well past the line.
# Unplaytested feel guesses.
const AI_SHOT_RANGE_EXTRA: Array[float] = [0.0, 0.0, 3.0, 7.0]       # m past shot_range (AI_KICK_RANGE)
const AI_SHOT_MIN_MOUTH_DEG: Array[float] = [5.0, 4.5, 3.8, 3.4]     # goal mouth a shot needs
const AI_SHOT_CLOSED_RADIUS: Array[float] = [3.0, 3.0, 2.8, 2.5]     # m: a man this close stops a set-up shot
const AI_SNAP_RANGE: Array[float] = [0.0, 22.0, 27.0, 32.0]          # m: closed down this near goal, snap it rather than give it off
# Centre it or have the shot. A hard one (a mouth under AI_SHOT_TIGHT_MOUTH_DEG,
# further out than shot_range, or closed down) goes to a teammate clearly better
# placed if there is one (AIBrain._centre_option): AI_CENTRE_BETTER times his
# view of the goal and at least AI_CENTRE_MIN_MOUTH_DEG (about 45 m straight in
# front), with nobody inside AI_CENTRE_FREE. None: he shoots. Unplaytested feel
# guesses.
const AI_SHOT_TIGHT_MOUTH_DEG := 5.0
const AI_CENTRE_BETTER := 1.5
const AI_CENTRE_MIN_MOUTH_DEG := 8.0
const AI_CENTRE_FREE := 5.0

# A carrying AI bounces at this fraction of BOUNCE_INTERVAL, so it disposes
# or bounces before ever conceding the 15 m free kick
# (PlayerController.run_too_far_called). Judgement value, not a rule.
const AI_BOUNCE_AT_FRACTION := 0.75

# ── AI off-ball spacing & contest commit (ai_brain.gd, "close the audit points" pass) ──
const AI_SPACING_RADIUS := 4.0          # m — off-ball teammates inside this push apart so they don't stack
const AI_TACKLE_CLOSING_MARGIN := 0.6   # m/s — carrier may be this much faster than us and we still commit the tackle
const AI_LOOSE_BALL_CEDE_MARGIN := 2.0  # m — an opponent this much nearer the drop zone: ease off rather than overrun

# ControlMode.Scheme.TEAM_COMMAND (control-mode pass): how far ahead of the
# selected player an issued "lead here" order's target point sits. Not an
# Aussie Rules number — there's nothing to cite — just a placeholder distance long
# enough to look like a real lead run and short enough to stay on-screen
# from the follow cam. Expect this to move once someone actually plays the
# mode.
const COMMAND_LEAD_DISTANCE := 12.0     # m

# Call for the ball (Settings.PlayerControlMode.SINGLE_PLAYER — see
# FullGame._call_for_ball). Not an Aussie Rules rule: there is no "calling" mechanic
# in the laws of the game, so nothing here has a rule number to cite. It
# exists because SINGLE_PLAYER locks the human to one body for the whole
# match, which removes switch_player's escape hatch and leaves them with no
# way at all to influence a teammate's disposal. Every number below is
# either derived from an existing constant in this file or explained where
# it sits.
#
# Range is the one number that IS derived rather than felt out: the flat
# ballistic range of this project's own handball (HANDBALL_SPEED 15 m/s at
# HANDBALL_ANGLE 9 deg) is v^2 * sin(2*theta) / g = 225 * 0.309 / 9.80665
# ~= 7.1 m, doubled because a handball is a lead pass onto a running
# receiver, not a pass to the chest — the receiver covers the back half.
# Past that a handball simply cannot reach, so the call is refused outright
# rather than rolled for and then thrown short.
const CALL_FOR_BALL_RANGE := 14.0       # m, ~2x a handball's own flat range

# A player can shout for it, not machine-gun it. Without a cooldown the
# probability below is meaningless — mashing the key converts any non-zero
# chance into a certainty within a second. Roughly the length of one called
# lead; short enough that a genuine second effort is still allowed.
const CALL_FOR_BALL_COOLDOWN := 1.2     # s

# Chance = BASE + PRESSURE_BONUS*p + OPENNESS_BONUS*o - RANGE_PENALTY*r,
# clamped to MIN..MAX. See FullGame._call_for_ball_success_chance() for what
# p/o/r actually measure and why pressure on the carrier RAISES the chance.
# BASE sits below even money: a called handball is a request, and the
# carrier's own AI is entitled to back its own judgement most of the time.
# The three weights are sized so pressure is the dominant term (it's the
# factor the human can actually create, by drawing a defender), openness
# second (it rewards leading into space rather than standing still), and
# range a modest tax rather than a cliff (the hard cliff is
# CALL_FOR_BALL_RANGE above).
const CALL_FOR_BALL_BASE_CHANCE := 0.35
const CALL_FOR_BALL_PRESSURE_BONUS := 0.30
const CALL_FOR_BALL_OPENNESS_BONUS := 0.25
const CALL_FOR_BALL_RANGE_PENALTY := 0.20
# Never a certainty and never impossible — the same reason this project
# resolves contests physically rather than on a die roll applies to the
# edges of a die roll it does keep: a guaranteed outcome stops being a
# decision.
const CALL_FOR_BALL_MIN_CHANCE := 0.05
const CALL_FOR_BALL_MAX_CHANCE := 0.95

# FULL_TEAM control: after the human's own kick, control moves to whoever is
# nearest where it'll land (FullGame._on_home_kick_disposed). Playtest
# 2026-10-28: "it is a little to fast I should see the player kicking
# animation complete before it switches". So it waits out the rest of the
# kick clip (ACTION_DURATION - ACTION_CONTACT of KICK, 0.36 s) and then
# this much more, for the follow-through to settle. The teammate it hands to
# is already running to the ball under its AI meanwhile. Unplaytested feel
# guess.
const FULL_TEAM_KICK_SWITCH_HOLD := 0.2   # s

# Switching, pre-Day-5 W3 (PRE_DAY5_PLAN, archived). FullGame owns all of it.
# Switch presses this close together walk down the HOME list sorted by
# distance to the ball (frozen at the first press), so a second press gets
# you the second nearest, a third the third. Unplaytested feel guess.
const SWITCH_CYCLE_WINDOW := 0.6          # s between presses
# Directional switch (right-stick flick): the teammate most nearly along the
# flick from the controlled player, inside this cone and range. Cost is
# distance x (1 + ANGLE_WEIGHT x radians off the line), lowest wins, so a
# close player a little off the line beats a far one dead on it.
# Unplaytested feel guesses.
const SWITCH_FLICK_CONE_DEG := 55.0       # deg either side of the flick
const SWITCH_FLICK_MAX_RANGE := 70.0      # m
const SWITCH_FLICK_ANGLE_WEIGHT := 1.5
# Auto-switch on a kick (Settings.auto_switch, FULL only: ASSISTED never moves
# control for a kick, see Settings.AutoSwitch): after this delay, control goes
# to the HOME player nearest the predicted drop, unless the human is within
# CONTEST_RADIUS of it or no more than KEEP_MARGIN further than that player
# (already contesting it). AUTO_SWITCH_DELAY_FULL is the wait after an AI
# teammate's or the opposition's kick; FULL_TEAM_KICK_SWITCH_HOLD is the
# human's own, after the kick clip. Unplaytested feel guesses.
const AUTO_SWITCH_DELAY := 0.35           # s: when dev/switch_audit.gd samples a kick's drop (ASSISTED's old delay)
const AUTO_SWITCH_DELAY_FULL := 0.2       # s after the kick (FULL)
# FULL on defence (2026-12-09): while the opposition has the ball, or it is
# loose in play, control follows the HOME player nearest their carrier (or the
# ball). Looked at every INTERVAL; it only moves when someone is more than
# MARGIN closer than the player already being driven, so two defenders at
# about the same distance don't trade the human between them. Never within
# AUTO_SWITCH_MANUAL_GRACE of a switch the human made. Unplaytested guesses.
const AUTO_SWITCH_DEFENCE_INTERVAL := 0.4  # s
const AUTO_SWITCH_DEFENCE_MARGIN := 3.0    # m
# A bare right-stick flick switches the player only when this is true AND the
# camera is FULL-SIDE (the stick doesn't move that camera) AND AUTO SWITCH is
# not OFF. False since 2026-12-09 (playtest: the stick switched control when
# the player was only trying to move the camera): the stick switches only
# while the SWITCH PLAYER button is held (a directional switch).
const SWITCH_BARE_FLICK := false
# A bare right-stick flick switches the player on DEFENCE (the opposition has
# the ball) in FULL-SIDE, whatever AUTO SWITCH says: the stick doesn't move
# that camera, and chasing a carrier needs the quick switch. Offence and
# 3RD PERSON are unchanged (the stick never switches there without the
# SWITCH PLAYER button). Playtest 2026-12-11: the right stick had stopped
# switching on defence.
const SWITCH_DEFENCE_FLICK := true
const AUTO_SWITCH_CONTEST_RADIUS := 8.0   # m from the predicted drop
const AUTO_SWITCH_KEEP_MARGIN := 4.0      # m
## Hand height the auto-switch predicts the drop at (Ball.predicted_drop):
## where a marking contest happens, not where the ball would bounce.
const AUTO_SWITCH_DROP_HEIGHT := 1.8      # m
## 2026-11-26 (FullGame.auto_switch_target), unplaytested feel guesses: a
## hand-picked player is never auto-switched away from for this long, and
## a player the human is running at the drop is kept unless someone else
## is more than this much closer.
const AUTO_SWITCH_MANUAL_GRACE := 2.5     # s
const AUTO_SWITCH_RUN_CONE_DEG := 50.0    # deg between the run and the drop
const AUTO_SWITCH_RUNNING_MARGIN := 12.0  # m


# ── Training coaches ────────────────────────────────────────────────
# All three now exist (design brief): kicking, marking, and tackling —
# all sharing the same proximity-trigger / dialogue / challenge shape
# (kick_to_kick.gd's CoachKind-parameterised state machine) — wiring any of
# this into Full Game is explicitly later work.
const COACH_INTERACT_RADIUS := 2.5             # m, proximity that shows the prompt
const COACH_STAND_OFFSET := Vector3(18.0, 0.0, 10.0)   # from field centre, kick_to_kick only
const MARK_COACH_STAND_OFFSET := Vector3(-18.0, 0.0, 10.0)   # opposite half, clear of the kicking drill's target zone
## Same X as the rival's own stand offset below, mirrored to +Z so it's
## clear of both the kicking/marking coaches' shared Z=10 row and the
## rival's own Z=-18 anchor.
const TACKLE_COACH_STAND_OFFSET := Vector3(0.0, 0.0, 18.0)

const KICK_CHALLENGE_TARGET_RADIUS := 3.0      # m, hit tolerance

# Kick-to-kick rival (polish-pass brief: "build out kick-to-kick so we can
# use this for testing" — a solo sandbox has nobody to tackle, bump, or
# contest a mark against, so none of Full Game's live contests could ever
# actually be practised here). Reuses AIBrain outright rather than a new
# "practice partner" behaviour tree — the same chase/mark/dispose/press-and-
# tackle loop Full Game's AI already runs is exactly the sparring partner
# this needs, and a chase-and-return loop against one real opponent is also
# just what "kick to kick" already means. Frozen (KickToKick.set_physics_
# process(false)) for the duration of a coach dialogue/challenge so a drill
# stays a clean 1-on-0 loop — see kick_to_kick.gd's _coach_state gate.
const KICK_TO_KICK_RIVAL_OFFSET := Vector3(0.0, 0.0, -18.0)   # from field centre, clear of both coach zones
const KICK_CHALLENGE_ATTEMPTS := 5

## The marking tutorial (MarkChallenge's steps): catches of a step's tier
## before it moves on. Unplaytested feel guess.
const MARK_TUTORIAL_CATCHES_PER_STEP := 2
const MARK_CHALLENGE_ELEVATION_DEG := 48.0     # deg, a generous hang-time arc
const MARK_CHALLENGE_MIN_DISTANCE := 16.0      # m, just past MARK_STAND_MIN_DISTANCE so every delivery is legal-mark eligible
const MARK_CHALLENGE_MAX_DISTANCE := 28.0      # m
const MARK_CHALLENGE_TARGET_SPREAD := 4.0      # m random offset from the player's current spot per delivery
## Widened from 1.4 (user report: "I miss the first kick because I don't
## have a chance to run before the coach kicks it") — 1.4s wasn't enough
## runway to come out of the accept-challenge camera cut, get moving, and
## actually be in position before the very first delivery left the coach.
## MARK_CHALLENGE_NEXT_DELAY (the gap between every later delivery) is
## untouched — by then the player is already warmed up from the previous
## rep and doesn't need the same head start.
const MARK_CHALLENGE_DELIVERY_DELAY := 2.6     # s, the coach "calling for it" before the ball leaves
const MARK_CHALLENGE_NEXT_DELAY := 1.6         # s after an attempt resolves before the next delivery

## Delivery cycles through all three tiers (MarkChallenge._deliver()) rather
## than always aiming a generic floaty ball at wherever the player already
## stands — the old single delivery shape only ever really trained Safe
## (a ball landing on your own spot never asks you to run onto it or leap
## for it), so Running/Aggressive went essentially untaught by "the marking
## coach". Values above (ELEVATION_DEG/TARGET_SPREAD) are now specifically
## the Safe delivery's own numbers; these two below are Running's and
## Aggressive's.
##
## Running: the target leads the player's current facing/motion by this
## much (plus the usual TARGET_SPREAD jitter) — a ball you have to run
## onto, not one that arrives on your own two feet.
const MARK_CHALLENGE_RUNNING_LEAD_DISTANCE := 5.0   # m

## Aggressive: the target sits this far off the player's current spot —
## inside Aggressive's own extended reach (MARK_CATCH_RADIUS *
## MARK_AGGRESSIVE_REACH_SCALE + MARK_ASSIST_RADIUS_BONUS ≈ 2.28m) but
## outside Safe's (≈1.65m), so standing still and waiting genuinely can't
## take it — only committing to the leap can. A steeper arc than the
## default buys extra hang time to actually read the timing cue.
const MARK_CHALLENGE_AGGRESSIVE_OFFSET := 1.9       # m
const MARK_CHALLENGE_AGGRESSIVE_ELEVATION_DEG := 60.0   # deg

# Tackling tutorial (design brief's third coach, reworked): a guided,
# step-by-step walk through the tackle kit rather than the old chase-from-
# behind drill. Each step freezes the game to show the binding (keyboard +
# controller, both at once), then sends the kick-to-kick rival — driven by
# TutorialDummyBrain, not its usual AIBrain — jogging straight at the player
# to apply that one control. See TackleTutorial's own header for the step
# list. Steps: close the gap / slide dive-in / standing slide / lunge / hit
# stick.
const TACKLE_TUTORIAL_APPROACH_DISTANCE := 16.0   # m, where the "close the gap" step spawns the dummy
const TACKLE_TUTORIAL_CONTACT_LEAD := 9.0         # m in front of the player a contact-range rep spawns the dummy
# The dummy holds here for the dive-in step: past TACKLE_RADIUS (1.4m) so a
# standing tackle can't reach, inside TACKLE_SLIDE_DIVE_RANGE (2.4m) so the
# dive can — the one gap only the dive-in closes.
const TACKLE_TUTORIAL_DIVE_HOLD_DISTANCE := 2.2   # m
const TACKLE_TUTORIAL_SPRINT_CLEAR_RANGE := 3.0   # m from the dummy that counts as "you closed the gap"
const TACKLE_TUTORIAL_STALE_REP_TIME := 4.0       # s a no-result rep runs before it silently restarts (a tutorial retries, it doesn't fail)
const TACKLE_TUTORIAL_STEP_GAP := 1.2             # s beat between a cleared step and the next card
const TACKLE_TUTORIAL_DUMMY_GAIT := 0.85          # 0..1 — a jog, not a sprint, so there's time to read the approach

# ── Kicking tutorial (KickTutorial) ─────────────────────────────────────
# Playtest 2026-10-30: "a random player currently just spawns in and takes
# the ball — remove that. Instead, have a player lead on different angles:
# kick to the player first, then practice kicking in front of them or to a
# certain spot." A teammate (LeadBrain) stands KICK_TUTORIAL_LEAD_DISTANCE
# out and, after KICK_TUTORIAL_LEAD_DELAY, leads for KICK_TUTORIAL_LEAD_TIME
# at KICK_TUTORIAL_LEAD_GAIT: back at you, then off to either side, then
# across you. Once the kick is in the air they run to where it'll come down
# and take it. All unplaytested feel guesses.
const KICK_TUTORIAL_LEAD_DISTANCE := 34.0     # m out from the kicker the leader starts
const KICK_TUTORIAL_LEAD_DELAY := 0.9         # s after the card's dismissed before they go
const KICK_TUTORIAL_LEAD_TIME := 2.8          # s they lead for before pulling up
const KICK_TUTORIAL_LEAD_GAIT := 0.9          # 0..1
## The across-you lead puts a ring this far along the lead from the
## leader's start: kick it there and they run onto it.
const KICK_TUTORIAL_SPACE_AHEAD := 14.0       # m
## The last step's ring, straight out from the kicker.
const KICK_TUTORIAL_SPOT_DISTANCE := 30.0     # m
const KICK_TUTORIAL_RING_RADIUS := 3.5        # m
## A catch counts as "in front of them" when it's at least this far along
## the lead from where they were when the ball left the boot.
const KICK_TUTORIAL_IN_FRONT_MIN := 2.0       # m
## A kick that isn't taken is over this long after it first lands.
const KICK_TUTORIAL_MISS_TIME := 1.2          # s
const KICK_TUTORIAL_RETRY_DELAY := 1.4        # s

# Padded tackle bags — training-ground dressing beside the tackling coach.
# Player-sized flat-topped red cylinders, no branding (see TackleBag).
# Offsets are from the tackling coach's own stand point; index 0 is the
# prominent upright bag right by the coach, indices 1+ are spares tipped
# over on the ground a couple of metres to the side (TACKLE_BAG_LIE_YAWS
# spins each so they don't line up).
const TACKLE_BAG_HEIGHT := 1.8                    # m, player height
const TACKLE_BAG_RADIUS := 0.33                   # m
const TACKLE_BAG_COLOUR := Color(0.78, 0.11, 0.11)
const TACKLE_BAG_BASE_COLOUR := Color(0.09, 0.09, 0.1)
const TACKLE_BAG_OFFSETS: Array[Vector3] = [
	Vector3(2.0, 0.0, 0.5),
	Vector3(4.4, 0.0, 2.4),
	Vector3(2.6, 0.0, 3.6),
]
## Yaw (radians) for each lying bag, i.e. TACKLE_BAG_OFFSETS[1..]. One shorter
## than the offsets list — the upright bag at index 0 doesn't use it.
const TACKLE_BAG_LIE_YAWS: Array[float] = [0.35, -0.95]


## Maps a 0..1 gait scalar onto the three named speeds, so WALK_SPEED,
## JOG_SPEED and SPRINT_SPEED stay meaningful tunables rather than being
## smeared into one linear ramp.
static func speed_for_gait(gait: float) -> float:
	var g := clampf(gait, 0.0, 1.0)
	if g <= 0.001:
		return 0.0
	if g < GAIT_WALK:
		return remap(g, 0.0, GAIT_WALK, 0.0, WALK_SPEED)
	if g < GAIT_JOG:
		return remap(g, GAIT_WALK, GAIT_JOG, WALK_SPEED, JOG_SPEED)
	return remap(g, GAIT_JOG, 1.0, JOG_SPEED, SPRINT_SPEED)


## The gait that asks for `speed` m/s: speed_for_gait run backwards, 1.0 at
## and above SPRINT_SPEED. For a player who has to match another's pace.
static func gait_for_speed(speed: float) -> float:
	if speed <= 0.0:
		return 0.0
	if speed < WALK_SPEED:
		return remap(speed, 0.0, WALK_SPEED, 0.0, GAIT_WALK)
	if speed < JOG_SPEED:
		return remap(speed, WALK_SPEED, JOG_SPEED, GAIT_WALK, GAIT_JOG)
	return minf(remap(speed, JOG_SPEED, SPRINT_SPEED, GAIT_JOG, 1.0), 1.0)


## How long a backpedal shuffle may run before the body turns out of it,
## for a player of the given agility_scale (CharacterProfile.agility_scale,
## 1.0 == baseline). Higher agility turns out sooner, clamped so it never
## drops below a readable shuffle (BACKPEDAL_TURNOUT_MIN_DURATION) and a
## sluggish player (agility CHARACTER_AGILITY_MIN) never exceeds the old
## ~1s feel.
static func backpedal_turnout_duration(agility_scale: float) -> float:
	return clampf(BACKPEDAL_MAX_DURATION / maxf(agility_scale, 0.01),
		BACKPEDAL_TURNOUT_MIN_DURATION, BACKPEDAL_MAX_DURATION / CHARACTER_AGILITY_MIN)


## Multiplier on turn rates (plant-and-pivot sweep + rig facing) for the
## given agility_scale. clampf keeps agility 1.0 at exactly 1.0x.
static func agility_turn_rate_mult(agility_scale: float) -> float:
	return clampf(agility_scale, AGILITY_TURN_RATE_MIN_MULT, AGILITY_TURN_RATE_MAX_MULT)


## A takeoff speed for a player of the given jump_scale (PlayerController.
## jump_scale, 1.0 == baseline). The root, so jump height scales with the
## stat itself (h = v^2 / 2g).
static func jump_speed(base_speed: float, jump_scale: float) -> float:
	return base_speed * sqrt(clampf(jump_scale, CHARACTER_JUMP_MIN, CHARACTER_JUMP_MAX))


static func action_duration(action: Action) -> float:
	return float(ACTION_DURATION.get(action, 0.0))


static func action_contact_time(action: Action) -> float:
	return float(ACTION_CONTACT.get(action, 0.0))


## Fraction of target speed available while `action` is active. KICK/
## HANDBALL share the one historical ACTION_SPEED_SCALE; BOUNCE is run at
## nearly full stride (BOUNCE_SPEED_SCALE, "Bouncing at pace"); the
## mark tiers each cost a different amount because that cost is the whole
## point of choosing between them (see the Marking section above).
static func action_speed_scale(action: Action) -> float:
	match action:
		Action.BOUNCE:
			return BOUNCE_SPEED_SCALE
		Action.MARK_SAFE, Action.MARK_SAFE_MISS:
			return MARK_SAFE_SPEED_SCALE
		Action.MARK_RUNNING, Action.MARK_RUNNING_MISS:
			return MARK_RUNNING_SPEED_SCALE
		Action.MARK_AGGRESSIVE, Action.HIT_OUT:
			return MARK_AGGRESSIVE_SPEED_SCALE
		Action.MARK_SAFE_DIVE, Action.MARK_SAFE_KNEE:
			# Down on the ground or a knee: the dive's own slide is driven by
			# PlayerController._mark_dive_timer, not by this scale.
			return 0.0
		Action.TACKLED:
			# Redundant with _stun_timer (which already forces gait to 0 for
			# this action's entire duration — see TACKLE_STUN_DURATION's own
			# comment) but explicit rather than incidental: a player lying on
			# the ground moves at 0, full stop, not "reduced".
			return 0.0
		_:
			return ACTION_SPEED_SCALE

# ── Animation level of detail (2026-12-08, W1) ─────────────────────
# A player far from the camera has the AnimationTree and the post-mix passes
# (lean, idle life, foot clamp...) run on every Nth frame instead of every
# frame: the pose just holds in between. Only for a free runner in plain
# locomotion (not the human's, not carrying, not in an action or ragdoll).
# All three are unplaytested feel guesses, in metres from the camera.
## Past this, update every 2nd frame.
const ANIM_LOD_NEAR_DISTANCE := 24.0
## Past this, every 4th.
const ANIM_LOD_FAR_DISTANCE := 55.0
## Master switch, so a playtest can compare.
const ANIM_LOD_ENABLED := true
## 2026-12-28 playtest, "3rd person camera is lower fps than full side": the two
## distances above were tuned for the FULL_SIDE mount, 25-60 m from everyone. A chase
## camera sits on the ground beside the human, so nearly all 35 others are inside
## ANIM_LOD_NEAR_DISTANCE and animate at the full rate although only a handful are in
## shot (camera_judder_probe --noanim: about 16-22 ms of a 40 ms chase frame, against
## 7 ms from the side mount; bodies updated per frame about 27 against 10). NEAR / FAR
## are now 24 / 55 (they were 35 / 70), and a runner outside the view (or behind the
## lens) also updates every 4th frame, past ANIM_LOD_OFFSCREEN_MIN_DISTANCE so one who
## is about to step into shot never holds a stale pose: about 15 body-updates a frame.
## Unplaytested feel guess.
const ANIM_LOD_OFFSCREEN := true
const ANIM_LOD_OFFSCREEN_MIN_DISTANCE := 8.0


# ── Foot planting (2026-12-11, MOTOR_CONTROL_AUDIT Phase 3 / task 6AG-b) ──
# FootPlanter: per-leg two-bone IK that locks a stance foot to the turf while
# the body moves over it, and steps (instead of sliding) when the body turns
# on the spot. All unplaytested feel guesses; the master switch turns the whole
# pass off and leaves the legs as the clips wrote them.
## Master switch.
const FOOT_PLANT_ENABLED := true
## Models it runs on. Build 6 stays off so the tackle sweep's baseline holds
## (its clips and the ragdoll hand-off were tuned without it).
const FOOT_PLANT_MODELS: Array[String] = ["7thbuild", "8thbuild", "9thbuild", "10thbuild"]
## Most a planted ankle is pulled back to its spot, in metres (xz). A stance
## foot at a sprint wants ~0.25 m.
const FOOT_PLANT_REACH := 0.32
## Seconds for the pull to come on once a foot is down, and to ease out once
## the clip lifts it.
const FOOT_PLANT_ENGAGE_TIME := 0.06
const FOOT_PLANT_RELEASE_TIME := 0.12
## Standing turn: degrees of twist between the body and a foot's spot before
## that foot steps, and how long a step takes (shorter for a big turn).
const FOOT_PLANT_STEP_DEG := 38.0
const FOOT_PLANT_STEP_TIME := 0.22
## Metres from the camera past which an AI player skips the planter (cost).
const FOOT_PLANT_MAX_DISTANCE := 28.0
## Coming to rest (2026-12-15): when the body stops, the planter swaps its
## moving holds for the standing stance. It used to take the stance from the
## clip with the holds dropped, so feet held up to 0.26 m off the clip snapped
## back in one frame at the end of every stop (anim_audit `brake`: up to 14 m/s
## on one planted sole). With the switch on the feet stay where they landed, and a
## foot left more than FOOT_PLANT_SETTLE_DISTANCE (m, xz) off its stance spot
## takes a settling step there (the turning step's arc), the farther one first:
## the little step a player takes to square up after pulling up. The same
## trigger lets a standing player shuffle a foot back under a body that has
## been eased off it. The stance also waits until the tree has finished
## crossfading in from an action clip (PlayerAnimation._plant_feet): taken
## mid-fade it was the sling's or get-up's leg pose, one foot off the turf
## for as long as the player stood. MOTOR_CONTROL_AUDIT section 10.
## Unplaytested feel guess; false is the old behaviour on both counts.
const FOOT_PLANT_SETTLE_STEP := true
const FOOT_PLANT_SETTLE_DISTANCE := 0.07

# ── Arm guard ──────────────────────────────────────────────────────────
# Build 9's forearms and hands kept out of its trunk on the pose the game
# draws (ArmGuard, docs/BUILD9_MODEL.md "Arm clearance"). The clips are clear
# on their own; this catches what the game adds: blends between clips that
# hold the arms differently (a weave put a hand 64 mm into the hip), the
# braking posture. The upper arm turns out round the shoulder just far enough.
# Cosmetic only; the switch turns it off. Measured clear in the game
# (scenes/dev/arm_clearance.tscn); how the eased turn looks is an
# unplaytested feel guess (ArmGuard.FOLLOW_RATE).
static var ARM_GUARD := true   # a static var so perf_probe can time a frame without it
const ARM_GUARD_MODELS: Array[String] = ["9thbuild", "10thbuild"]
# The same against other players (LimbClearance, Build 10, docs/
# BUILD10_MODEL.md): a hand, forearm or elbow inside another player's trunk,
# head or thigh is moved out to the surface, the arm bending to it. Cosmetic:
# no body moves and no contest reads it. Unplaytested feel guess.
const LIMB_CLEARANCE := true
const LIMB_CLEARANCE_MODELS: Array[String] = ["10thbuild"]
# Hands on the football, not in it (Build 10). The carry clip holds the hand
# bones 13 cm apart and the ball is 17.5 cm across, so both palms sank 4 cm
# into it (scenes/dev/build10_check.tscn). With this on, each hand's grip puts
# the ball's centre BALL_GRIP_OFF from the hand bone (the ball's half width
# and the palm's thickness), and a two-handed hold spreads the wrists to match.
const BALL_GRIP_FIT := true
const BALL_GRIP_FIT_MODELS: Array[String] = ["10thbuild"]
const BALL_GRIP_OFF := BALL_SEMI_MINOR + 0.019

# ── Catch reach (2026-12-22, the Build 9 brief: "the ball must actually meet
# the player's hands") ───────────────────────────────────────────────────
# A catch is decided when the ball comes inside a tier's reach of the
# CatchPoint, and the mark clip that starts then raises the hands from wherever
# they were: the ball was 1.0 m (up to 1.7 m on a leap) from the hands it was
# about to be in, and covered it at 15-24 m/s relative to the body
# (scenes/dev/mark_hands_check.tscn). While a player is going for a ball in the
# air (A held, X's hands-out window, Y's leap) CatchReach now aims both arms at
# the point where the ball's own flight passes the hands, palms turned to the
# ball's two sides, over the last CATCH_REACH_LEAD seconds before it gets there
# and fully from CATCH_REACH_FULL; a ball that will pass further than the arms'
# straight reach plus CATCH_REACH_EXTRA from the shoulders isn't reached for.
# The weight follows at CATCH_REACH_RISE and lets go at CATCH_REACH_FALL after
# the take (the hands first draw the ball in to the chest hold,
# CATCH_REACH_SECURE_FOLLOW), so the cradle clip and the carry layer take the
# arms back. Visual only: the catch
# is still decided by the reach tests and MarkContest, so catch rates don't
# move. Unplaytested feel guesses; false is the old hands.
const CATCH_REACH := true
const CATCH_REACH_MODELS: Array[String] = ["9thbuild", "10thbuild"]
const CATCH_REACH_LEAD := 0.5        # s before the ball meets the hands
const CATCH_REACH_FULL := 0.12       # s before: all the way
## The hands wait where the ball first comes inside this share of the arms'
## length (plus a hand) of the shoulders, so the arms are bent a little for it;
## a ball that never does is reached for up to CATCH_REACH_EXTRA further out
## (the arms straight) and not beyond.
const CATCH_REACH_COMFORT := 0.92
const CATCH_REACH_EXTRA := 0.6       # m
const CATCH_REACH_RISE := 16.0       # 1/s, exponential
const CATCH_REACH_FALL := 7.0        # 1/s
## How fast the aim point follows where it is moving to (1/s): ~two frames.
const CATCH_REACH_AIM_FOLLOW := 30.0
## Drawing the ball in to the carry hold once it is caught: slower, so an
## overhead take comes down to the chest over about a quarter of a second.
const CATCH_REACH_SECURE_FOLLOW := 9.0

# ── Gather scoop (2026-12-22, the Build 9 brief: "no snapping") ───────────
# A ball lying on the turf is taken the tick it is inside the gather reach
# (PlayerController._try_gather / _update_ground_pickup), which puts it on the
# hold at the chest: 1.1-1.7 m of snap on every pick-up
# (scenes/dev/gather_shots.tscn). The take itself stays that instant (a
# contest for a loose ball is decided by the same tests as before); what the
# body shows changes. For GATHER_SCOOP_TIME the trunk tips forward and the
# hips drop with the ankles left where they are (the brake posture's own
# solve, the other way), both hands reach the ball where it lies (CatchReach
# in its scoop pose, palms up, fingers forward) and it comes up with them to
# the carry. How far it all goes scales with how low the ball was: a ball
# taken at the chest does none of it. Visual only; Build 9. Unplaytested feel
# guesses; false is the old snap.
const GATHER_SCOOP := true
const GATHER_SCOOP_MODELS: Array[String] = ["9thbuild", "10thbuild"]
const GATHER_SCOOP_TIME := 0.38      # s, down, hands on it, up
const GATHER_SCOOP_DOWN := 0.35      # share of the time spent going down
const GATHER_SCOOP_DROP := 0.30      # m the hips drop at full depth
const GATHER_SCOOP_BACK := 0.08      # m the hips sit back with it
const GATHER_SCOOP_LEAN_DEG := 50.0  # trunk forward at full depth
const GATHER_SCOOP_HEAD_LEVEL := 0.8 # the head takes this share of it back out
## A ball at or above this height (m, its centre) is taken with no stoop; one
## on the turf, with all of it.
const GATHER_SCOOP_FROM := 1.0
## The ball comes in at no less than this relative to the body (m/s), so a
## walk-over still takes a quick scoop and not a drift.
const GATHER_SCOOP_MIN_SPEED := 6.0

# ── Braking posture (2026-12-15, MOTOR_CONTROL_AUDIT section 11) ─────
# A runner pulling up sits back against the deceleration: trunk tipped back,
# hips down and behind the feet (the last steps land ahead of the body), arms
# forward for balance, then rises out of it. The clips only wind the gait down,
# so a stop from a sprint read as floaty (anim_audit `brake`: trunk pitch never
# behind -0.7 deg). PlayerAnimation._apply_brake_pose adds it after the foot
# planter, from the body's real deceleration along its facing (BRAKING is 14
# m/s^2, a full stop from SPRINT_SPEED in 0.6 s), scaled by the speed the stop
# began at, so a jog pulls up softer and a walk not at all. Purely visual: the
# legs are re-solved to the planter's ankles and nothing in gameplay reads it.
# It eases out over an action clip a stop runs into, and is dropped at once by
# a contact, a spin or any ragdoll phase (it must never be on the pose a ragdoll
# is built from: that flipped a tackle). Build 8 only: Build 7 stays as it
# was (the user's call, 2026-12-15) and Build 6 is the tackle baseline.
# Unplaytested feel guesses; the switch turns it off.
const BRAKE_POSE := true
const BRAKE_POSE_MODELS: Array[String] = ["8thbuild", "9thbuild", "10thbuild"]
## Deceleration (m/s^2) along the facing under which nothing is shown.
const BRAKE_DECEL_MIN := 4.0
## At full posture (a full BRAKING stop begun at SPRINT_SPEED): trunk tipped
## back (deg), hips lowered and moved back (skeleton units, ~m), upper arms
## raised forward (deg).
const BRAKE_LEAN_DEG := 12.0
const BRAKE_HIPS_DROP := 0.07
const BRAKE_HIPS_BACK := 0.10
const BRAKE_ARMS_DEG := 18.0
## Share of the trunk's tip back the head turns out again (eyes level).
const BRAKE_HEAD_LEVEL := 0.8
## A critically damped spring's rate (1/s) coming on (the plant is sudden) and
## going off (rising out of the stop over about half a second).
const BRAKE_RISE_RATE := 14.0
const BRAKE_RELEASE_RATE := 7.0
## ...and going off over an action clip that a stop ran into (~0.15 s).
const BRAKE_EXIT_RATE := 20.0
## A loss of speed faster than BRAKING times this is a contact, not a plant:
## the posture is dropped and held off for BRAKE_CONTACT_HOLD s (a ragdoll is
## built from the pose in those frames; see PlayerAnimation._update_brake).
const BRAKE_CONTACT_MARGIN := 1.3
const BRAKE_CONTACT_HOLD := 0.5


# ── Back and side gaits (2026-12-12, MOTOR_CONTROL_AUDIT section 9) ──────
# The backpedal and the strafes skated at the body's own speed (anim_audit
# slip 3.2-4.0 m/s, the worst rows of the 2026-12-12 audit): Build 7 and 8
# had inherited Build 6's run_back and strafe clips, whose planted foot sweeps
# 1.1 m/s under a body doing 3-4.2 m/s, and the blend gave them weight 0.36-0.5
# at those speeds (the rest was idle). The clips are re-authored
# (tools/blender/author_7thbuild_gaits.py: run_back, strafe_l/r and the two
# back diagonals run_back_l/r, a planted foot sweeping 2.2-2.9 m/s at the 3
# steps/s the phase lock gives every gait). With the switch on,
# PlayerAnimation puts each of those clips at the speed its foot sweep
# matches (its blend anchor, so below that speed the weight, and with it the
# step length, scales with speed exactly as the walk and jog do), repeats it
# further out so a shepherd's 4.2 m/s doesn't blend in the sprint diagonals,
# and above it plays the clip faster (the stride rate) up to
# LOCO_SIDE_MAX_RATE: a backpedal at BACKPEDAL_SPEED turns over ~4 steps a
# second, a real one's cadence. The foot planter runs in every direction
# (it was off backwards), and the shepherd's crouch over these clips is done
# by solving the legs to the clips' own ankles (LOCO_SIDE_SHEPHERD_DROP).
# Builds 7 and 8 only: Build 6's clips are the tackle sweep's baseline.
# Unplaytested feel guesses; the switch turns it all off.
const LOCO_SIDE_GAITS := true
const LOCO_SIDE_GAIT_MODELS: Array[String] = ["7thbuild", "8thbuild", "9thbuild", "10thbuild"]
## Most the back and side clips are played faster than authored (cadence of
## 3 steps/s x this): 1.5 is 4.5 steps/s, a quick backpedal or side shuffle.
const LOCO_SIDE_MAX_RATE := 1.5
## Blend distance (x SPRINT_SPEED m/s) out to which each clip is repeated
## along its axis, past its own anchor: just over SHEPHERD_SPEED, the fastest
## the body goes sideways or backwards.
const LOCO_SIDE_HULL := 0.6
## The foot planter runs in every direction on these models (the clips'
## feet now sweep at the body's speed, so a held foot only has the last of
## the skate to take out), but going straight back it may pull a foot only
## this share of FOOT_PLANT_REACH: held further, the feet end up 0.3-0.4 m in
## front of the body (the 2026-12-11 backpedal complaint).
const LOCO_SIDE_BACK_PLANT := 0.3
## The shepherd's crouch over the back and side clips, in metres of hips
## height below the clip's own with the feet left where the clip had them
## (legs solved back to the ankles). Those clips are already crouched, so
## SHEPHERD_CROUCH_DEG is not added on top (that was a squat with 28 cm of hip
## bob); this puts the hips where the old stance had them, 0.73-0.75 m up
## (standing: 1.15). Unplaytested feel guess.
const LOCO_SIDE_SHEPHERD_DROP := 0.28


# ── Ragdoll hand-off (2026-12-11) ──────────────────────────────────────
## Elbows and knees are put back on their hinges, inside their limits, as the
## bodies take the animated pose over. Builds 7 and 8 only (Build 6's clips are
## authored on the hinge; its baseline must not move). Margin is degrees kept
## off the stop. Unplaytested feel guesses; the switch turns it off.
const RAGDOLL_HINGE_FIT := true
const RAGDOLL_HINGE_FIT_MODELS: Array[String] = ["7thbuild", "8thbuild", "9thbuild", "10thbuild"]
const RAGDOLL_HINGE_FIT_MARGIN := 4.0
## Limb velocity at the hand-off: a ragdoll's bodies start with the velocity
## and spin their animated limbs had (relative to the hips), not all at the
## player's velocity with no spin, so a swinging leg doesn't stop dead. All of
## it is carried (SHARE 1.0: shares of 0.3-0.8 were no better in the sweep, see
## MOTOR_CONTROL_AUDIT 7b), capped in spin and in speed against the hips.
## Builds 7 and 8 only; unplaytested feel guesses.
const RAGDOLL_LIMB_HANDOFF := true
const RAGDOLL_LIMB_HANDOFF_MODELS: Array[String] = ["7thbuild", "8thbuild", "9thbuild", "10thbuild"]
const RAGDOLL_LIMB_HANDOFF_RANGE := 7.0      ## m to the nearest opponent to sample at all
const RAGDOLL_LIMB_HANDOFF_SHARE := 1.0
const RAGDOLL_LIMB_HANDOFF_MAX_SPIN := 20.0   ## rad/s
const RAGDOLL_LIMB_HANDOFF_MAX_SPEED := 4.0  ## m/s relative to the hips
## Build 9 (2026-12-17, docs/BUILD9_MODEL.md) has its own proportions, so its
## ragdoll segments are refitted to its joints (BodyProfile.SPANS). Builds 6-8
## share the skeleton BODIES was measured on and are never refitted. False
## builds Build 9's bodies at 6thbuild's lengths (thighs 5 cm past the knee).
## Build 9 takes Build 8's foot planter, braking posture, side gaits and
## ragdoll hand-off (the *_MODELS lists above): same clips, refitted.
const RAGDOLL_BODY_FIT := true
const RAGDOLL_BODY_FIT_MODELS: Array[String] = ["9thbuild", "10thbuild"]

# ── Muscles and honest balance (2026-12-17, MOTOR_CONTROL_AUDIT Phase 2) ──
# MuscleModel behind the ragdoll's joint motors, a balance bounded by what the
# feet and muscles can do, and a knock that becomes a stagger when the legs
# can't take it. Build 9 only for now (Builds 6-8 keep the old motors and the
# balance assist, and their sweep baselines). A tackle's own fall keeps the
# old motors on Build 9 too (PhysicsRagdoll.ground_balance): the muscles run
# a knock's trunk, the stagger and the stagger's fall. docs/MOTOR_CONTROL_AUDIT.md
# section 13. False on MUSCLE_MODEL is the old behaviour on all of it.
const MUSCLE_MODEL := true
const MUSCLE_MODEL_MODELS: Array[String] = ["9thbuild", "10thbuild"]
## Peak joint torque per muscle group (N·m, one joint's worth, an 86 kg body;
## scaled by mass). Rough adult figures for a strong athlete: neck extensors
## 40-60, trunk extension 250-350, hip extension 250-350, knee extension
## 250-300, ankle plantarflexion 150-200, shoulder and elbow 60-120. The old
## single cap was 420 for every joint. Unplaytested feel guesses.
const MUSCLE_PEAK_NECK := 60.0
const MUSCLE_PEAK_CORE := 320.0
const MUSCLE_PEAK_HIPS := 300.0
const MUSCLE_PEAK_KNEES := 280.0
const MUSCLE_PEAK_ANKLES := 180.0
const MUSCLE_PEAK_ARMS := 110.0
## Activation's time constants (s): switching on, and letting go. Muscle
## takes ~30-60 ms to build force and somewhat longer to relax.
const MUSCLE_RISE_TIME := 0.05
const MUSCLE_RELAX_TIME := 0.09
## Short-term fatigue: a group's reserve drains at this rate (per s, at full
## activation; nothing under half) and refills at MUSCLE_RECOVER_RATE (per s,
## at rest), and activation can't pass lerp(FLOOR, 1, reserve). Unplaytested
## feel guesses: about 8 s of all-out effort takes a group to its floor.
const MUSCLE_FATIGUE_FLOOR := 0.55
const MUSCLE_FATIGUE_RATE := 0.12
const MUSCLE_RECOVER_RATE := 0.2
## Ground friction the balance may lean on (μ): the horizontal force the feet
## can take is at most this times the weight on them. Same as the bodies'
## own contact friction (PhysicsRagdoll.FRICTION).
const MUSCLE_GROUND_FRICTION := 0.9
## A knock on the feet (an upper-body reaction) becomes a whole-body stagger
## when the legs can't take what the trunk passed them: the momentum past
## what the ankles, hips and friction could hold, as a capture-point
## excursion, beyond the steps the locomotion takes anyway (this distance,
## m, at full hip activation; half of it with none). The stagger is a
## ragdoll on the bounded balance, which holds or goes down on its own. A
## knock a tackle gave (the wrap, the sling's recoil, a broken tackle) never
## escalates: whether anyone in a tackle goes down is the tackle's call.
## MUSCLE_STAGGER_CARRIERS: a ball carrier's knock never escalates while
## false, since what a stagger does to the ball is the rules' call (holding
## the ball), not this one's. Unplaytested feel guesses.
const MUSCLE_STAGGER := true
const MUSCLE_STAGGER_CARRIERS := false
const MUSCLE_STEP_ALLOWANCE := 0.25
## Recovery steps (MOTOR_CONTROL_AUDIT Phase 3, section 14): a knock that
## carries the centre of mass past the feet makes the player step with it,
## the way a shoved person does, before anything turns into a stagger. A
## step lasts MUSCLE_STEP_TIME (s, the foot in the air) and hands what the
## animated legs were holding over that time back to the whole body, up to
## MUSCLE_STEP_REACH of capture-point excursion (m; a step's length): the
## capsule moves with it, so the gaits show back and side steps.
## MUSCLE_STANCE_LIMIT is what the feet hold without a step (m, the
## footprint's reach). At most MUSCLE_STEP_COUNT steps; the stepping body
## brakes at MUSCLE_STEP_BRAKE (m/s², well under friction's ~8.8: at 6 a
## 320 N·s shove stepped 0.3 m, too short to read). With steps on, a knock staggers only past what one more
## step could catch (stance + reach), instead of MUSCLE_STEP_ALLOWANCE. All
## scaled by the hips' activation (half with none). Knocks a tackle gives
## never step (the tackle owns both bodies); a carrier steps
## (MUSCLE_STEP_CARRIERS: stepping changes no possession). Unplaytested feel
## guesses; false = section 13's planted knock.
const MUSCLE_STEPS := true
const MUSCLE_STEP_CARRIERS := true
const MUSCLE_STANCE_LIMIT := 0.08
const MUSCLE_STEP_REACH := 0.55
const MUSCLE_STEP_COUNT := 2
const MUSCLE_STEP_TIME := 0.25
const MUSCLE_STEP_BRAKE := 3.5

## Top-speed corner (MOTOR_CONTROL_AUDIT 7d): over the last ACCEL_TAPER_BAND m/s
## of a speed-up the acceleration eases off with the gap left, down to
## ACCEL_TAPER_FLOOR of full, instead of dropping to zero in one tick. Costs
## about 0.1 s to reach a given top speed. Unplaytested feel guess; false =
## the old straight-line ramp.
const ACCEL_TAPER_ENABLED := true
const ACCEL_TAPER_BAND := 1.2
const ACCEL_TAPER_FLOOR := 0.3
