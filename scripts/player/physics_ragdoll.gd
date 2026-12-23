class_name PhysicsRagdoll
extends RefCounted

## The ragdoll behind docs/MECHANICS_AUDIT.md Â§B4, hung off an existing
## HumanoidRig's Skeleton3D. The body is posed (kinematic, following the
## skeleton) until start() switches every bone to rigid; then gravity, contacts
## and the joint limits below decide everything, plus, when `strength` is above
## zero, the ACTIVE layer (see "Motors"): joint motors pulling toward a captured
## target pose, a balance assist that tries to keep the body over its feet, and
## the protective reflexes (head held in line, arms braced into the fall).
## `strength` is the one 0-1 dial on all of it, so a tackle's balance loss b
## plugs in as 1 - b (PlayerRagdoll, TackleBalance). At the default 0 this is the
## PASSIVE ragdoll, which the lab's GO LIMP / PUSH / THROW and mark_landing_bake
## still use. The lab (scripts/dev/physics_ragdoll_lab.gd) is where it's tuned.
##
## Built in code rather than with the editor's "Create Physical Skeleton" tool
## because HumanoidRig assembles 6thbuild at runtime (it hoists the glb's
## Skeleton3D into itself, _try_build_from_import), so no saved scene exists to
## bake bodies into. This is that tool's recipe (one PhysicalBone3D per bone under
## a PhysicalBoneSimulator3D, body_offset placing the shape along the bone, joint
## pivot at the bone's origin) with its stubs filled in: per-bone shape types and
## sizes, masses, and real joint types and limits instead of default pin joints.
##
## Written against 6thbuild's skeleton (see BODIES): Hips is the root (no Root
## bone), "head" is lowercase, no Neck or Toes, and the clavicles and hands get no
## body of their own (each follows its parent through its local pose), which keeps
## the body count at 14 and avoids tiny, jittery links. Every bone's rest +Y
## points at its child (Blender convention), so "span" below is measured along the
## bone. The export (tools/blender/export_6thbuild.py) ships only the 18 deform
## bones; the IK helpers (ikpole.*/iktarget.*) and the stray pelvis.001 root never
## reach Godot.
##
## â”€â”€ What the lab's headless checks turned up (60 Hz, default Jolt) â”€â”€â”€
## * Ball joints are 6DOF, NOT PhysicalBone3D's CONE type. Under Jolt the
##   cone-twist joint blew the chain apart (hundreds of m/s, limbs inverted) on
##   any hit above ~250 NÂ·s; the same limits as a 6DOF joint held to ~18 m/s peak
##   on a 700 NÂ·s push. Unlimited pins were also stable, which pinned it on the
##   cone.
## * A jointed chain lying on the floor never fully rests on its own: feet and
##   forearms keep a ~0.3-0.7 rad/s contact buzz that stops Jolt sleeping the
##   island (a lone foot-sized box sleeps fine; joint type, limits,
##   self-collision and the simulator's pose write-back were each ruled out).
##   step() ramps damping up once everything is slow (SETTLE_*), then sleeps it
##   once nothing is going anywhere (SLEEP_*); rounded feet (see BODIES) took the
##   worst of the buzz out.
## * Hard landings sink a light link (a foot under the leg, a forearm under the
##   torso) 4-9 cm into the floor for a tick or two, up to ~15 cm on the hardest
##   700 NÂ·s hit; resting penetration is ~1-1.5 cm, inside Jolt's 2 cm slop. A
##   120 Hz physics tick roughly halves both: a project-wide change, left open.
## * A 6DOF joint's zero is the pose its bodies were in when it was made, and
##   asymmetric bend limits work (a spine held pushed both ways at 35Â° forward /
##   15Â° back), but a bend limit much past ~75Â° comes apart and wide ranges cost
##   stability in real falls. See build() and BODIES; scenes/dev/tackle_sweep.tscn
##   is the regression check.
##
## â”€â”€ Scaled rigs â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
## A match scales each Rig node by height (FullGame._apply_stats), and a physics
## body can't carry scale (Jolt orthonormalises it away, so shapes would shrink
## while the joints kept their scaled spacing: a solver fight from tick one).
## build() reads the skeleton's global scale once and bakes it into the physical
## side: shapes and joint anchors are sized in world metres and each body_offset
## carries the inverse scale, so skeleton * bone * body_offset is orthonormal and
## the simulator's write-back lands the bone back in scaled skeleton space. The
## rig's scale must not change after build().
##
## â”€â”€ Motors â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
## Velocity servos, not spring-dampers: each tick a joint's motor works out the
## relative spin that would close its pose error at MOTOR_RATE and applies an
## equal-and-opposite angular impulse to child and parent sized to close
## MOTOR_GAIN of the gap between that and its current spin. With the gain under 1
## that is stable at any stiffness, which a PD torque at 60 Hz on a 2 kg forearm
## isn't. Equal and opposite means joint motors can't move the body as a whole,
## only the balance assist can, and it is a deliberate cheat: a capsule-footed
## ragdoll can't make ankle torque, so nothing else could keep it standing. It
## turns the whole body as one rigid piece about the midpoint of its feet toward
## upright, until the lean passes an angle that grows with `strength`; past that
## the fall is committed and the assist lets go. Unplaytested feel guesses all
## through; the lab's TACKLE mode is where they get tuned.

enum Joint { NONE, BALL, HINGE }

## glTF faces +Z, and HumanoidRig fixes that up by rotating the Skeleton3D
## NODE 180° (_fix_imported_forward_axis), never the bone data — so in
## skeleton space an imported character still faces +Z. Only used to pick a
## hinge's bend direction below.
const SKELETON_FORWARD := Vector3(0.0, 0.0, 1.0)

## Godot's hinge angle has the opposite sign to a right-hand rotation of the
## child about the hinge axis, so an anatomical "flex 0..140" maps to a
## Godot lower/upper of -140..0. Confirmed in the lab's headless check: a
## limp fall buckles the knees to +110..+140 (measured by joint_report()).
const HINGE_ANGLE_SIGN := -1.0

## The same for a 6DOF joint's bend axes, which only matters where a BALL
## joint's limits aren't symmetric (BODIES' "flexion").
const SIX_DOF_ANGLE_SIGN := -1.0

## Every principal moment of inertia is raised to at least this fraction of
## the body's largest one. A limb capsule's moment about its own long axis
## is tiny (a forearm's is ~1/13 of its end-over-end one), so an off-centre
## contact can spin it up to absurd rates in a tick. Standard ragdoll
## stabiliser; costs a little realism in limb roll. Its measured effect in
## the lab was small either way once the ball joints were 6DOF.
const INERTIA_FLOOR := 0.35

## Share of an apply_impact() that lands on the body actually hit; the rest
## is split by mass across the bodies jointed to it. A real contact covers
## more than one link, and putting it all on one light link is the
## hardest case for the joint solver.
const IMPACT_DIRECT_SHARE := 0.6

## Its own "ragdoll" layer (project.godot layer_5), masking world + ragdoll:
## the body lands on the floor, non-adjacent limbs can't pass through each
## other, and two players' ragdolls in the same tackle pile into each other.
## Deliberately NOT the players layer: the player's own CharacterBody3D
## capsule (and everyone else's) would otherwise shove the light limbs
## around kinematically, and NOT the ball — a tackle spills the ball the
## same frame the body goes rigid, and the spill is the gameplay outcome,
## not something a flailing forearm gets to redirect. build()'s extra_mask
## adds layers back (the lab adds the ball so THROW still lands).
const COLLISION_LAYER := 1 << 4
const COLLISION_MASK := (1 << 0) | (1 << 4)
const BALL_LAYER := 1 << 2

## ── Motor, balance and reflex constants (see header) ───────────────────
## MOTOR_RATE: relative spin (rad/s) asked for per radian of pose error.
## MOTOR_GAIN: share of the gap between that and the joint's current spin
## closed each tick, at strength 1. MOTOR_MAX_TORQUE caps a joint's
## motor (N·m, at strength 1) so a big error can't wrench a light link.
const MOTOR_RATE := 30.0
const MOTOR_GAIN := 0.7
const MOTOR_MAX_RATE := 12.0
const MOTOR_MAX_TORQUE := 420.0

## Balance assist: lean (rad) -> tilt spin asked for, share of the gap
## closed per tick at full authority, and the lean past which it gives up —
## lerped from the first to the second as strength goes 0 -> 1, so a
## stronger body recovers from further over. Only acts while a foot is
## within UPRIGHT_FOOT_CONTACT of the floor (no balancing mid-air).
## Its authority is strength SQUARED, not strength: being external, every
## bit of tilt it takes out also takes out the hit's own momentum, and at a
## linear 0.4 (a b = 0.6 tackle) it soaked up a 200 N·s side push before
## letting go, so the body crumpled in place instead of falling away from
## the hit. Squared, a weakened body barely fights it.
const UPRIGHT_RATE := 5.0
const UPRIGHT_GAIN := 0.35
const UPRIGHT_GIVE_UP_DEG := Vector2(8.0, 48.0)
const UPRIGHT_FOOT_CONTACT := 0.18

## Share of each body's weight the balance assist carries while it holds
## (times its authority). The joint motors are servos sized by each link's
## own inertia, which is tiny next to the body weight a stance knee or hip
## carries — measured in the lab, full-strength motors alone let a
## standing body sink straight down onto its heels in under a second, knees
## at 140°. Same cheat as the rest of the assist, and it stops the instant
## the assist lets go, so it never slows a fall. 0.85 held a stance more
## upright but unloaded the feet so far their friction gave out and a side
## push slid them toward the hit.
const SUPPORT_SHARE := 0.5
const SUPPORT_RAMP := Vector2(0.3, 0.7)

## "Down": hips centre below this (m, before rig scale). Once down the
## motors relax to LYING_STRENGTH so a fallen player lies loose rather
## than holding the running pose rigid on the ground.
const DOWN_HIPS_HEIGHT := 0.45
const LYING_STRENGTH := 0.08

## Stage-5 reflexes, floors under `strength` that hold whatever the hit:
## the neck keeps the head roughly in line with the chest (no whiplash into
## the turf), and once the body is falling (lean past the give-up angle, or
## dropping faster than BRACE_FALL_SPEED) the upper arms swing to reach
## along the fall and down (BRACE_DOWN) to take it on the hands.
const HEAD_PROTECT_STRENGTH := 0.6
const ARM_BRACE_STRENGTH := 0.5
const BRACE_FALL_SPEED := 0.9
const BRACE_DOWN := 0.7
const BRACE_LOOKAHEAD := 0.25   ## s — see _topple
const ARM_BONES: Array[String] = ["LeftUpperArm", "RightUpperArm"]

## Contact feel. Friction high enough that a fallen body stops rather than
## skates; no bounce. A little angular damping stands in for the joint
## friction a real body has. Unplaytested feel guesses.
const FRICTION := 0.9
const BOUNCE := 0.0
const LINEAR_DAMP := 0.1
const ANGULAR_DAMP := 1.2

## Settle assist (see header): once every body has stayed under both speeds
## for SETTLE_DELAY — and the fall is at least SETTLE_MIN_TIME old, so the
## first instant of a limp collapse from standing doesn't count — damping
## ramps to SETTLE_*_DAMP over SETTLE_RAMP. Any body speeding back up (a
## second hit, a slow roll off something) drops it straight back to normal.
## A passive physics tweak, not a motor: it only ever removes energy. The
## speeds tested are smoothed over SETTLE_SMOOTHING seconds — the contact
## buzz throws single-tick spin spikes past SETTLE_SPIN that would
## otherwise keep restarting the clock on a body that isn't going anywhere.
const SETTLE_SMOOTHING := 0.3
const SETTLE_SPEED := 0.4
const SETTLE_SPIN := 2.0
const SETTLE_MIN_TIME := 0.6
const SETTLE_DELAY := 0.3
const SETTLE_RAMP := 0.8
const SETTLE_LINEAR_DAMP := 3.0
const SETTLE_ANGULAR_DAMP := 10.0

## Damping alone doesn't finish the job: the leftover buzz is the solver not
## quite converging joint + contact each tick, not energy, so it survives any
## amount of damping and keeps every body just over Jolt's own 0.03 m/s
## sleep threshold (with the odd spike well past it). It's buzz in place,
## though — so once fully settle-damped, if no body has moved more than
## SLEEP_DRIFT or turned more than SLEEP_TURN across a whole SLEEP_WINDOW,
## the bodies are put to sleep directly: what Jolt would have done itself,
## and woken the same way (any contact or impulse).
const SLEEP_WINDOW := 0.5
const SLEEP_DRIFT := 0.015
const SLEEP_TURN := 4.0

## Per-body spec, parents before children.
##   bone   — Skeleton3D bone the body drives
##   tip    — bone whose origin gives the segment direction; "" = the bone's
##            own rest +Y
##   shape  — &"box" | &"capsule" | &"foot" (a capsule lying flat along the
##            ground heel to toe, rather than along the foot bone's own
##            tilted axis — rounded, not a box: a box foot pinned against the
##            ground at its ankle limit chattered between its corner contacts
##            at 2-3 rad/s and kept the whole body from settling)
##   size   — capsule/foot: x = radius. box: x = width, y = depth
##   span   — start/end along the segment from the bone's origin, metres
##            (a capsule's height includes its caps, so a 0..length span
##            ends flush with both joints)
##   mass   — kg; ~86 kg total, rough adult segment proportions
##   joint  — to the nearest ancestor bone that has a body
##   limits — BALL: (swing, twist) in degrees — swing is the per-axis limit
##            on both bend axes, twist about the bone itself. HINGE: (min,
##            max) in degrees from the rest pose, positive = the anatomical
##            bend direction (negative = straighter than rest)
##   flexion — BALL only, optional: (back, forward) in degrees, replacing
##            `swing` on the bend axis that swings the segment toward
##            SKELETON_FORWARD. Hips and spine bend much further forward than
##            back, and a symmetric limit gets both ends wrong (see below).
##   flex   — HINGE only: skeleton-space direction the segment swings toward
##            when the joint bends (elbow forward, knee back, toes up)
##
## Every limit is measured from 6thbuild's REST pose (an A-pose: arms ~53°
## off the sides, knees 12° and elbows 27° bent), which is what build()
## makes the joints from. Audit 2026-10-28, against every clip's own range
## (sampled at 60 Hz) and adult ranges of motion: the hips were ±60°, which
## let a leg swing 60° behind the body (a real hip stops at ~20-30°, the run
## clips reach 26°) while capping it at 60° forward (the falls reach 120°);
## the spine bent as far back as forward; a knee or elbow could never
## straighten past its rest bend, and an elbow could fold to 166°; the run
## clips put the ankle at 33° of dorsiflexion against a 25° limit, so a body
## going rigid mid-stride snapped its foot on the first tick.
## The hips stop at 65° forward, not the ~110° a real one reaches: pushing a
## floating thigh steadily forward, Jolt's 6DOF swing limit held clean at
## 65°, bounced at 70-75° and came apart from 80° (the thigh snapped back
## through 100° at 20+ rad/s, the same failure whatever the back limit).
## Building the hip bent to the middle of its range, so a symmetric ±70°
## gave 30° back / 110° forward, held in that push test but not in real
## falls: across the 24 Lunges of scenes/dev/tackle_sweep.tscn's kind, spin
## spikes past 60 rad/s tripled and one thigh tore round to 172° behind the
## body. Bent to the middle at 65° forward was no better than this.
const BODIES := [
	{"bone": "Hips", "tip": "Spine", "shape": &"box", "size": Vector2(0.34, 0.22),
		"span": Vector2(-0.13, 0.19), "mass": 12.0, "joint": Joint.NONE},
	{"bone": "Spine", "tip": "Chest", "shape": &"box", "size": Vector2(0.30, 0.20),
		"span": Vector2(0.0, 0.25), "mass": 10.0, "joint": Joint.BALL, "limits": Vector2(20.0, 20.0),
		"flexion": Vector2(15.0, 35.0)},
	{"bone": "Chest", "tip": "head", "shape": &"box", "size": Vector2(0.36, 0.22),
		"span": Vector2(-0.02, 0.19), "mass": 17.0, "joint": Joint.BALL, "limits": Vector2(20.0, 20.0),
		"flexion": Vector2(15.0, 35.0)},
	{"bone": "head", "tip": "", "shape": &"capsule", "size": Vector2(0.11, 0.0),
		"span": Vector2(0.0, 0.37), "mass": 6.0, "joint": Joint.BALL, "limits": Vector2(40.0, 50.0)},

	{"bone": "LeftUpperArm", "tip": "LeftLowerArm", "shape": &"capsule", "size": Vector2(0.06, 0.0),
		"span": Vector2(0.0, 0.374), "mass": 2.6, "joint": Joint.BALL, "limits": Vector2(75.0, 60.0)},
	{"bone": "LeftLowerArm", "tip": "LeftHand", "shape": &"capsule", "size": Vector2(0.05, 0.0),
		"span": Vector2(0.0, 0.445), "mass": 2.0, "joint": Joint.HINGE, "limits": Vector2(-25.0, 120.0),
		"flex": SKELETON_FORWARD},
	{"bone": "RightUpperArm", "tip": "RightLowerArm", "shape": &"capsule", "size": Vector2(0.06, 0.0),
		"span": Vector2(0.0, 0.374), "mass": 2.6, "joint": Joint.BALL, "limits": Vector2(75.0, 60.0)},
	{"bone": "RightLowerArm", "tip": "RightHand", "shape": &"capsule", "size": Vector2(0.05, 0.0),
		"span": Vector2(0.0, 0.445), "mass": 2.0, "joint": Joint.HINGE, "limits": Vector2(-25.0, 120.0),
		"flex": SKELETON_FORWARD},

	{"bone": "LeftUpperLeg", "tip": "LeftLowerLeg", "shape": &"capsule", "size": Vector2(0.085, 0.0),
		"span": Vector2(0.0, 0.484), "mass": 10.0, "joint": Joint.BALL, "limits": Vector2(45.0, 25.0),
		"flexion": Vector2(30.0, 65.0)},
	{"bone": "LeftLowerLeg", "tip": "LeftFoot", "shape": &"capsule", "size": Vector2(0.065, 0.0),
		"span": Vector2(0.0, 0.521), "mass": 4.5, "joint": Joint.HINGE, "limits": Vector2(-10.0, 135.0),
		"flex": -SKELETON_FORWARD},
	{"bone": "LeftFoot", "tip": "", "shape": &"foot", "size": Vector2(0.045, 0.0),
		"span": Vector2(-0.05, 0.34), "mass": 1.3, "joint": Joint.HINGE, "limits": Vector2(-45.0, 35.0),
		"flex": Vector3.UP},
	{"bone": "RightUpperLeg", "tip": "RightLowerLeg", "shape": &"capsule", "size": Vector2(0.085, 0.0),
		"span": Vector2(0.0, 0.484), "mass": 10.0, "joint": Joint.BALL, "limits": Vector2(45.0, 25.0),
		"flexion": Vector2(30.0, 65.0)},
	{"bone": "RightLowerLeg", "tip": "RightFoot", "shape": &"capsule", "size": Vector2(0.065, 0.0),
		"span": Vector2(0.0, 0.521), "mass": 4.5, "joint": Joint.HINGE, "limits": Vector2(-10.0, 135.0),
		"flex": -SKELETON_FORWARD},
	{"bone": "RightFoot", "tip": "", "shape": &"foot", "size": Vector2(0.045, 0.0),
		"span": Vector2(-0.05, 0.34), "mass": 1.3, "joint": Joint.HINGE, "limits": Vector2(-45.0, 35.0),
		"flex": Vector3.UP},
]

## Gap left under the sole at rest so the posed body doesn't start the
## simulation already in contact with (or a hair inside) the floor.
const FOOT_CLEARANCE := 0.008
## Half a boot's width (m, before rig scale), for the bounded balance's
## footprints (BodyTelemetry measures support with the same width).
const FOOT_HALF_WIDTH := 0.045

## ── Upper-body reactions (2026-11-09) ────────────────────────────────
## A knock that doesn't put a player down (two players running into each
## other, a tackle that breaks, a held-up tackle, a glancing bump) used to
## change only the capsule's velocity, or play a clip over a body that never
## felt it. start_partial() simulates just these bodies while the legs and
## hips stay on the animation, so the player keeps running, standing or
## wrestling on their own feet while the torso, head and arms take the hit.
## The Hips body is left posed (kinematic), so the spine's joint to it keeps
## the trunk on the legs: measured on a sprinting runner, the spine's root
## stayed within 2-3 cm of the animated one.
##
## Joint motors alone can't hold a trunk up over moving hips (it sagged
## 0.6 m behind a sprinter), so a partial ragdoll also has `follow`: each
## tick every simulated body's linear and angular velocity closes that share
## of the gap to where the animation has it one tick ahead. That's the
## muscle tone: near 1 the body is the animation, near 0 it's a passive
## ragdoll hung off the hips. A hit drops it and it recovers (PlayerRagdoll's
## REACTING). With `track_pose` the motors' target is re-read from the
## animation every tick rather than frozen at contact (capture_target_pose),
## which works because Skeleton3D keeps reporting the animated pose while the
## simulator overrides what's rendered (probed 2026-11-09).
const UPPER_BODY: Array[StringName] = [&"Spine", &"Chest", &"head",
	&"LeftUpperArm", &"LeftLowerArm", &"RightUpperArm", &"RightLowerArm"]
## The trunk's bodies (the rest of UPPER_BODY is arms). Every partial
## ragdoll simulates the arms too: an arm left on the animation is a
## kinematic body still jointed to the simulated chest, with infinite mass,
## placed off last frame's chest, and those joints wrenched a carrier's chest
## to 55° at 44-65 rad/s (contact_sweep, 2026-11-09). A ball carrier's arms
## hold the carry pose instead on full-strength motors (arm_motor_floor).
const TRUNK: Array[StringName] = [&"Spine", &"Chest", &"head"]
## Stabilisers for a partial ragdoll. Arms near passive (low tone, light
## links) flailed into the shoulder's 75° swing limit and Jolt bounced them
## off it at 80-290 rad/s (contact_sweep, 2026-11-09). Given the trunk's
## world-space follow as well, they were worse: wherever a clip asks for an
## arm pose its joints can't reach (TACKLE_GRAB's reach does), the follow
## and the joint limit fought through the chest, which buzzed ±20-60° at
## 40-80 rad/s under a held-up tackler. So the arms only have their joint
## motors, which act between arm and chest and can't drive the trunk, at no
## less than ARM_MOTOR_FLOOR; and no simulated body turns faster than
## PARTIAL_MAX_SPIN (rad/s; arms PARTIAL_MAX_ARM_SPIN). A running arm swings
## at ~10-15 rad/s, a whipped head ~20: the caps only bite on what a body
## can't do anyway.
const ARM_MOTOR_FLOOR := 0.5
const ARM_FOLLOW := 0.0   ## a loose arm: motors only (TACKLE_GRAB's reach is past the joints, and any follow fought them)
## A loosened trunk knocked far enough reached the spine's bend limits
## (35° forward a joint), and Jolt bounced it off them at 45-65 rad/s
## (a broken tackle's lurch). Like tissue at the end of its range, a trunk
## body's follow climbs from the knock's tone to full between these angles
## off its animated pose (degrees), so it's caught well short of the stop.
const END_RANGE_DEG := Vector2(15.0, 35.0)
const PARTIAL_MAX_SPIN := 14.0
const PARTIAL_MAX_ARM_SPIN := 24.0

var simulator: PhysicalBoneSimulator3D

## bone name -> PhysicalBone3D
var bodies := {}

## 0 = passive (stage 1), 1 = motors and balance at full strength. The one
## dial a caller turns — see the header's "Motors".
var strength := 0.0
## Share of the body's weight the balance assist carries while it holds —
## SUPPORT_SHARE unless the hit asks for more (PlayerRagdoll sets it each
## time it goes rigid). A stumble that should stay on its feet carries more
## of it, so the body doesn't sink onto its heels.
var support_share := SUPPORT_SHARE
## Whether the balance assist reads the body's tilt relative to its feet,
## not from its absolute momentum. A body carried along at running pace
## isn't tilting, but read absolutely the assist takes a runner's whole run
## as a forward topple and cancels it: a strong stumbling body stopped dead
## in a tenth of a second and over-corrected into a backward lean
## (2026-10-30). Off for tackles: their bodies are weak enough that the
## assist barely acts, and switching it on for all of them moved the
## tackle sweep's falls (one carrier spun at 200 rad/s). Set each time the
## ragdoll goes rigid (PlayerRagdoll, the hit's "tilt_from_feet").
var tilt_from_feet := false

## bone -> world direction its segment should point (body +Y), set fresh
## each tick by whoever owns those limbs for now: TackleWrap's arms reaching
## round a carrier. An aimed bone's motor swings it onto that direction at
## no less than `aim_strength`, the way the arm brace swings arms along a
## fall, and it skips the brace. Cleared by start().
var aim_dirs := {}
var aim_strength := 0.0

## Partial ragdolls only (see "Upper-body reactions"): the share of the gap
## to the animated pose each simulated body closes per tick, as a rate (1/s;
## the share is 1 - exp(-follow·dt), so it means the same at any tick rate).
var follow := 0.0
## Re-read the motors' target from the animation every tick (see "Upper-body
## reactions"). Off, the target is the pose at capture_target_pose().
var track_pose := false
## The player's own velocity (world): a partial ragdoll's follow aims where
## the animated pose will be after the body moves this tick.
var carry_velocity := Vector3.ZERO
var _partial: Array[StringName] = []
## A partial ragdoll's arm motors never drop below this (ARM_MOTOR_FLOOR, or
## 1 to hold a carry pose).
var arm_motor_floor := ARM_MOTOR_FLOOR
## The arms' follow (1/s), toward their animated pose relative to the
## physical chest: ARM_FOLLOW for a loose arm, the full contact follow to
## keep a carrier's hands on the ball.
var arm_follow := ARM_FOLLOW

## bone name -> half the body's segment length in world metres (scaled),
## for segment_tip().
var _half_span := {}
## This skeleton's BodyProfile (set by build()).
var profile: BodyProfile = null
## The muscles behind the motors when the profile asks for them (see
## MuscleModel and "Muscles and the bounded balance" below); null otherwise.
var muscles: MuscleModel = null
## A partial ragdoll's muscle tone (0-1), set by PlayerRagdoll's reaction:
## what the trunk's muscles are asked for. Muscle models only.
var muscle_tone := 1.0
## The last bounded balance's numbers, for readouts: {"topple", "hold",
## "lever", "feet"} (N·m, N·m, m, count). Empty when it isn't balancing.
var balance_report := {}
## Whether a whole-body ragdoll runs on the muscles (their activations
## behind the joint motors, _apply_ground_balance for its feet) rather than
## the old motors and assist (_apply_balance). Only a stagger (promote())
## does. A tackle's fall keeps what the tackle sweep is tuned to: on the
## muscles, a wrapped pair's arms and chests (weaker while the brace builds,
## the balance pushing a trunk round the other body) tore joints 40-77
## degrees past their limits in lunge_run_090 in both lane layouts, and
## whether anyone in a tackle goes down is the tackle's call anyway.
var ground_balance := false
## A partial ragdoll's overload (muscle models): momentum (N·s, world,
## horizontal, the way the body is being pushed) the trunk passed to the
## animated legs past what the feet and muscles could hold. See
## partial_overload().
var overload := Vector3.ZERO
var _pushed := Vector3.ZERO
var _trunk_ref := Vector3.INF

var _skeleton: Skeleton3D

## Skeleton global scale at build() — see the header's "Scaled rigs".
var _scale := 1.0

## bone name -> skeleton-space forward / up (SKELETON_FORWARD, +Y) in that
## body's own frame, for front_of()/up_of().
var _front_local := {}
var _up_local := {}

## bone name -> the body's rest rotation in skeleton space: the pose its
## joint was built in, so the joint's zero (see build()).
var _rest_basis := {}

## bone name -> floored principal inertia (body frame), set in start().
var _inertia := {}

## Motor targets from capture_target_pose(): bone -> Quaternion, the child
## body's rotation in its parent body's frame. Empty = no motors.
var _target_rel := {}
var _falling := false

## One entry per jointed body, for joint_report(): the joint's axis and the
## segment direction in the child body's own frame, plus the same two
## vectors (and a BALL joint's forward-bend axis) expressed in the parent
## body's frame at rest (the joint's zero — see build()).
var _joints: Array[Dictionary] = []

## bone name -> {"shape": Shape3D, "xform": Transform3D (shape in body space)}
var _shapes := {}

var _sim_time := 0.0
var _quiet_time := 0.0
var _settle_blend := 0.0
var _smoothed_speed := 0.0
var _smoothed_spin := 0.0
var _sleep_time := 0.0
var _sleep_snapshot := {}


## True if `skeleton` has every bone BODIES needs (i.e. it's 6thbuild).
static func supports(skeleton: Skeleton3D) -> bool:
	if skeleton == null:
		return false
	for spec: Dictionary in BODIES:
		if skeleton.find_bone(spec.bone) < 0:
			return false
	return true


## Builds every body under a new PhysicalBoneSimulator3D on `skeleton`,
## which must be in the tree (its global scale is read — see the header's
## "Scaled rigs"). Bodies are built from the skeleton's REST pose whatever
## it's posed in now. `mass_scale` multiplies every BODIES mass (a 95 kg
## player is BODIES * 95/86); `extra_mask` adds collision layers on top of
## COLLISION_MASK. Returns false (and builds nothing) if a bone in BODIES
## is missing — i.e. not a 6thbuild skeleton.
##
## The skeleton is put in its rest pose for the build and handed back as it
## was. A PhysicalBone3D makes its joint the moment it enters the tree, from
## where it and its parent body are right then (the simulator places them on
## the skeleton's CURRENT pose), and the joint's zero never moves after. A
## match builds a player's ragdoll mid-run at their first tackle, so every
## limit was centred on that one frame of animation: measured, an elbow
## built bent 90° snapped back to 115° when the body later went rigid
## straight-armed, and every fall that player took after kept it. The lab
## and the bakes reset to rest first, which is why they never showed it.
func build(skeleton: Skeleton3D, mass_scale := 1.0, extra_mask := 0) -> bool:
	_skeleton = skeleton
	var missing: Array[String] = []
	for spec: Dictionary in BODIES:
		if skeleton.find_bone(spec.bone) < 0:
			missing.append(spec.bone)
	if not missing.is_empty():
		push_error("PhysicsRagdoll: skeleton has no bone(s) %s" % [missing])
		return false
	_scale = skeleton.global_basis.get_scale().x
	var posed := _bone_poses(skeleton)
	skeleton.reset_bone_poses()

	simulator = PhysicalBoneSimulator3D.new()
	simulator.name = "PhysicalBoneSimulator3D"
	skeleton.add_child(simulator)

	var unscale := Transform3D(Basis.from_scale(Vector3.ONE / _scale), Vector3.ZERO)
	# A model with its own proportions (Build 9) refits the segments to its
	# joints; Builds 6-8 get BODIES unchanged (BodyProfile).
	profile = BodyProfile.for_skeleton(skeleton)
	muscles = MuscleModel.new(mass_scale) if profile.muscles else null
	for row: Dictionary in BODIES:
		var spec := profile.fit(row)
		var bone_rest := skeleton.get_bone_global_rest(skeleton.find_bone(spec.bone))
		var dir := _segment_dir(spec, bone_rest)
		var body_xform := _body_rest_transform(spec, bone_rest, dir)

		var pb := PhysicalBone3D.new()
		pb.name = "Physical_" + String(spec.bone)
		pb.bone_name = spec.bone
		pb.body_offset = bone_rest.affine_inverse() * body_xform * unscale
		pb.mass = spec.mass * mass_scale
		pb.friction = FRICTION
		pb.bounce = BOUNCE
		pb.linear_damp = LINEAR_DAMP
		pb.angular_damp = ANGULAR_DAMP
		pb.collision_layer = COLLISION_LAYER
		pb.collision_mask = COLLISION_MASK | extra_mask

		var shape := CollisionShape3D.new()
		shape.name = "CollisionShape3D"
		shape.shape = _make_shape(spec)
		pb.add_child(shape)
		_shapes[spec.bone] = {"shape": shape.shape, "xform": shape.transform}
		var to_body := body_xform.basis.inverse()
		_front_local[spec.bone] = (to_body * SKELETON_FORWARD).normalized()
		_up_local[spec.bone] = (to_body * Vector3.UP).normalized()
		_rest_basis[spec.bone] = body_xform.basis

		_configure_joint(pb, spec, body_xform, bone_rest.origin, dir)
		simulator.add_child(pb)
		bodies[spec.bone] = pb
		_half_span[spec.bone] = ((spec.span as Vector2).y - (spec.span as Vector2).x) * 0.5 * _scale

	# Shapes deliberately overlap where they meet (a thigh's top cap sits
	# inside the pelvis box, a shin's end cap inside the foot box) so there's
	# no gap to snag on — so each body ignores its parent and grandparent
	# outright rather than relying on the joint to do it. A contact fighting
	# a joint every tick never settles.
	for bone: String in bodies:
		var parent := _parent_body(bone)
		if parent == null:
			continue
		(bodies[bone] as PhysicalBone3D).add_collision_exception_with(parent)
		var grandparent := _parent_body(String(parent.bone_name))
		if grandparent != null:
			(bodies[bone] as PhysicalBone3D).add_collision_exception_with(grandparent)
	_capture_joint_zero()
	_set_bone_poses(skeleton, posed)
	return true


func is_simulating() -> bool:
	return simulator != null and simulator.is_simulating_physics()


## Goes rigid: every body switches from following the skeleton to
## simulated, all moving at `initial_velocity` — a player tackled at a
## sprint carries that momentum into the fall rather than stopping dead.
## Motors (strength > 0) also need capture_target_pose() first.
func start(initial_velocity := Vector3.ZERO) -> void:
	_partial.clear()
	simulator.active = true
	simulator.influence = 1.0
	snap_to_pose()
	simulator.physical_bones_start_simulation()
	for bone: String in bodies:
		var pb: PhysicalBone3D = bodies[bone]
		pb.linear_velocity = initial_velocity
		pb.angular_velocity = Vector3.ZERO
		_inertia[bone] = _floored_inertia(bone)
		# Not exposed on PhysicalBone3D itself, only on the server.
		PhysicsServer3D.body_set_param(pb.get_rid(), PhysicsServer3D.BODY_PARAM_INERTIA,
			_inertia[bone])
		PhysicsServer3D.body_set_state(pb.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY,
			initial_velocity)
	_sim_time = 0.0
	_quiet_time = 0.0
	_smoothed_speed = 0.0
	_smoothed_spin = 0.0
	_falling = false
	aim_dirs.clear()
	_sleep_snapshot.clear()
	_set_settle_blend(0.0, true)
	# A whole-body ragdoll starts at the tone the hit left (`strength`, set
	# before start()): the tackle's balance loss already says how much of the
	# body's tone is gone at contact, and starting the muscles fully on and
	# letting them relax held up two of the tackle sweep's falls (b 0.98 and
	# 0.60). The activation dynamics then carry the reflexes and recovery.
	if muscles != null:
		muscles.reset(strength)
	balance_report = {}
	ground_balance = false


## Goes rigid in `bones` only (see "Upper-body reactions"); every other body
## stays posed on the animation. Each starts at the velocity it has on the
## animated, moving player (`carry_velocity` must be set first), so the
## hand-off doesn't stop a runner's torso dead. Motors need `strength` and a
## target (track_pose, or capture_target_pose first); `follow` holds the
## pose.
func start_partial(bones: Array[StringName]) -> void:
	simulator.active = true
	simulator.influence = 1.0
	snap_to_pose()
	_partial = bones.duplicate()
	simulator.physical_bones_start_simulation(_partial)
	# While any bone simulates, Godot makes the rest kinematic WITH their
	# collision on, and kinematic bodies have infinite mass: a held-up
	# tackler's animated legs shoved the carrier's standing ragdoll 1.7 m
	# (tackle_sweep, 2026-11-09). The simulated ones are as bad in a pile-up,
	# since the follow drives them almost kinematically at full tone. So a
	# partial ragdoll touches only the ground, and the posed bodies nothing.
	# Server-side only: the next start() puts every node's own layers back.
	for bone: String in bodies:
		var rid := (bodies[bone] as PhysicalBone3D).get_rid()
		var simulated := _partial.has(StringName(bone))
		PhysicsServer3D.body_set_collision_layer(rid, 0)
		PhysicsServer3D.body_set_collision_mask(rid, (1 << 0) if simulated else 0)
	for bone: StringName in _partial:
		var pb := body(bone)
		pb.angular_velocity = Vector3.ZERO
		_inertia[String(bone)] = _floored_inertia(String(bone))
		PhysicsServer3D.body_set_param(pb.get_rid(), PhysicsServer3D.BODY_PARAM_INERTIA,
			_inertia[String(bone)])
		PhysicsServer3D.body_set_state(pb.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY,
			carry_velocity)
		pb.linear_velocity = carry_velocity
	_sim_time = 0.0
	_falling = false
	aim_dirs.clear()
	_set_settle_blend(0.0, true)
	if muscles != null:
		muscles.reset(1.0)
	overload = Vector3.ZERO
	_pushed = Vector3.ZERO
	_trunk_ref = Vector3.INF


func is_partial() -> bool:
	return not _partial.is_empty()


## The bodies a partial ragdoll simulates (empty when it isn't one).
func partial_bones() -> Array[StringName]:
	return _partial


## Godot copies a body's state from the physics server onto its node at the
## START of the next physics tick (flush_queries), so between a step and the
## next tick every PhysicalBone3D node is a tick behind its body, and so is
## what the simulator writes into the skeleton. A whole ragdoll is all a tick
## late together; a partial one hangs off animated legs that are current, so
## its trunk rendered a tick behind them (14 cm at a sprint, with the server
## 1.8 cm off). Call before the skeleton updates (PlayerAnimation._process):
## puts each simulated body's node where its body really is.
func sync_partial_nodes() -> void:
	for bone: StringName in _partial:
		var pb := body(bone)
		var at: Transform3D = PhysicsServer3D.body_get_state(pb.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM)
		pb.global_transform = at


## Where the animation has `bone`'s body right now (world) — what a partial
## ragdoll's follow pulls toward.
func animated_transform(bone: StringName) -> Transform3D:
	var pb := body(bone)
	return _skeleton.global_transform * _skeleton.get_bone_global_pose(_skeleton.find_bone(bone)) \
		* pb.body_offset


## How far physics has moved `bone`'s body off the animated pose, as the
## world transform that takes the one onto the other. A partial ragdoll's
## hands ride its chest, so this is how PlayerAnimation keeps the ball in
## them.
func pose_offset(bone: StringName) -> Transform3D:
	var pb := body(bone)
	if pb == null or not is_simulating():
		return Transform3D.IDENTITY
	return pb.global_transform.orthonormalized() * animated_transform(bone).orthonormalized().affine_inverse()


## Back to kinematic. `reset_pose` puts the skeleton back to its rest pose
## (the simulator's last written pose would otherwise stick) — the lab
## wants that; a player whose AnimationTree is about to write the next
## pose anyway doesn't.
func stop(reset_pose := true) -> void:
	simulator.physical_bones_stop_simulation()
	_partial.clear()
	if reset_pose:
		_skeleton.reset_bone_poses()
	_set_settle_blend(0.0, true)
	snap_to_pose()


## Parks an idle ragdoll: the simulator stops processing at all, so the
## kinematic bodies stop being re-posed every frame. start() wakes it.
func park() -> void:
	if is_simulating():
		stop(false)
	simulator.active = false
	simulator.influence = 1.0


## Records the skeleton's CURRENT pose (whatever the animation last wrote)
## as the motors' target: each jointed body's rotation in its parent body's
## frame. Call while posed, before start(). Rotations only, so the rig's
## scale and where the player stands don't matter.
func capture_target_pose() -> void:
	_target_rel.clear()
	var rot := {}
	for bone: String in bodies:
		var pb: PhysicalBone3D = bodies[bone]
		var pose := _skeleton.get_bone_global_pose(_skeleton.find_bone(bone))
		rot[bone] = (pose.basis * pb.body_offset.basis).orthonormalized().get_rotation_quaternion()
	for bone: String in bodies:
		var parent := _parent_body(bone)
		if parent == null:
			continue
		_target_rel[bone] = ((rot[String(parent.bone_name)] as Quaternion).inverse()
			* (rot[bone] as Quaternion)).normalized()


## Puts every hinge (elbows, knees) of the CURRENT pose back on its hinge,
## inside its limits, before the bodies take the pose over. An animated elbow
## can be bent about the wrong axis or past its stop (Build 8's sprint holds the
## elbow at 128 degrees against a 120 limit and up to 29 degrees off the
## hinge's axis, MOTOR_CONTROL_AUDIT section 7): the joint then snaps it back in
## one tick, which showed as a 94 degree overshoot and forearms at 100+ rad/s.
## The forearm (and everything under it) is re-posed as the parent's frame times
## a pure turn about the hinge axis, so the hand-off starts on the manifold the
## joint allows. `margin` keeps it off the stop. Returns the worst correction in
## degrees (for checks). Call while posed, before capture_target_pose().
## On a partial ragdoll about to be promoted, the hinges of the bodies still
## posed (the knees and ankles): the simulated ones are physics' already.
func fit_hinges_to_limits(margin := 4.0) -> float:
	var worst := 0.0
	for j: Dictionary in _joints:
		if j.kind != Joint.HINGE:
			continue
		if _partial.has(StringName(j.bone)):
			continue
		var child_bone := String(j.bone)
		var child_idx := _skeleton.find_bone(child_bone)
		var parent_pb: PhysicalBone3D = j.get("parent")
		if child_idx < 0 or parent_pb == null:
			continue
		var parent_idx := _skeleton.find_bone(String(parent_pb.bone_name))
		if _skeleton.get_bone_parent(child_idx) != parent_idx:
			continue
		var child_pb: PhysicalBone3D = bodies[child_bone]
		var parent_off := parent_pb.body_offset.basis.orthonormalized()
		var child_off := child_pb.body_offset.basis.orthonormalized()
		var parent_bone := _skeleton.get_bone_global_pose(parent_idx).basis.orthonormalized()
		var parent_body := parent_bone * parent_off
		var child_body := _skeleton.get_bone_global_pose(child_idx).basis.orthonormalized() * child_off
		var rel := parent_body.inverse() * child_body
		var axis: Vector3 = j.axis_p
		var dir_now := rel * (j.dir_c as Vector3)
		var dir_zero: Vector3 = j.dir_p
		var flat := (dir_now - axis * dir_now.dot(axis))
		if flat.length() < 0.05:
			continue
		var bend := rad_to_deg(dir_zero.signed_angle_to(flat.normalized(), axis))
		var limits: Vector2 = j.limits
		var fitted := clampf(bend, limits.x + margin, limits.y - margin)
		var off_axis := rad_to_deg(asin(clampf(dir_now.normalized().dot(axis), -1.0, 1.0)))
		worst = maxf(worst, maxf(absf(fitted - bend), absf(off_axis)))
		if absf(fitted - bend) < 0.01 and absf(off_axis) < 0.5:
			continue
		var rest_rel: Basis = (_rest_basis[String(parent_pb.bone_name)] as Basis).inverse() * (_rest_basis[child_bone] as Basis)
		var want_rel := Basis(axis, deg_to_rad(fitted)) * rest_rel
		var want_bone := parent_body * want_rel * child_off.inverse()
		_skeleton.set_bone_pose_rotation(child_idx, (parent_bone.inverse() * want_bone).get_rotation_quaternion())
	return worst


## Gives each body the velocity and spin its animated limb had (from
## PlayerAnimation.limb_motion), after start(): the bodies' linear velocity is
## `base` plus the limb's velocity relative to the hips, and their spin is the
## limb's, each scaled by `share` and capped. An empty `motion` (no samples, a
## model without them) leaves start()'s uniform velocity alone.
func apply_limb_motion(motion: Dictionary, base: Vector3, share: float, max_spin: float, max_speed: float) -> void:
	if motion.is_empty() or not motion.has("Hips"):
		return
	var hips_v: Vector3 = motion["Hips"]["v"]
	for bone: String in bodies:
		if not motion.has(StringName(bone)):
			continue
		var m: Dictionary = motion[StringName(bone)]
		var rel: Vector3 = ((m["v"] as Vector3) - hips_v) * share
		if rel.length() > max_speed:
			rel = rel.normalized() * max_speed
		var spin: Vector3 = (m["w"] as Vector3) * share
		if spin.length() > max_spin:
			spin = spin.normalized() * max_spin
		var pb: PhysicalBone3D = bodies[bone]
		pb.linear_velocity = base + rel
		pb.angular_velocity = spin
		PhysicsServer3D.body_set_state(pb.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, base + rel)
		PhysicsServer3D.body_set_state(pb.get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, spin)


func has_target_pose() -> bool:
	return not _target_rel.is_empty()


## Re-weights every body to BODIES * `mass_scale` (the lab's mass sliders;
## a match builds at the player's mass and leaves it). Takes effect from
## the next start().
func set_mass_scale(mass_scale: float) -> void:
	for spec: Dictionary in BODIES:
		(bodies[spec.bone] as PhysicalBone3D).mass = float(spec.mass) * mass_scale
	if muscles != null:
		muscles.size = mass_scale


## Call every physics tick while simulating — drives the settle assist.
func step(delta: float) -> void:
	if not is_simulating():
		return
	_sim_time += delta
	if track_pose:
		capture_target_pose()
	if is_partial():
		_step_partial(delta)
		return
	# A sleeping body keeps reporting its last velocity — nothing to read.
	if is_asleep():
		return
	if strength > 0.0 and has_target_pose():
		_apply_motors(delta)
	# Smoothed on the way down only: a real hit (a ball arriving at a
	# sleeping, settle-damped body) has to drop the damping at once.
	var k := 1.0 - exp(-delta / SETTLE_SMOOTHING)
	var speed := peak_speed()
	var spin := peak_angular_speed()
	_smoothed_speed = speed if speed > SETTLE_SPEED * 2.0 else lerpf(_smoothed_speed, speed, k)
	_smoothed_spin = spin if spin > SETTLE_SPIN * 2.0 else lerpf(_smoothed_spin, spin, k)
	if _smoothed_speed < SETTLE_SPEED and _smoothed_spin < SETTLE_SPIN and _sim_time > SETTLE_MIN_TIME:
		_quiet_time += delta
	else:
		_quiet_time = 0.0
	_set_settle_blend(clampf((_quiet_time - SETTLE_DELAY) / SETTLE_RAMP, 0.0, 1.0))
	if _settle_blend < 1.0:
		_sleep_snapshot.clear()
		return
	if _sleep_snapshot.is_empty():
		_take_sleep_snapshot()
		return
	_sleep_time += delta
	if _sleep_time < SLEEP_WINDOW:
		return
	var still := true
	for bone: String in bodies:
		var now := (bodies[bone] as PhysicalBone3D).global_transform
		var then: Transform3D = _sleep_snapshot[bone]
		if now.origin.distance_to(then.origin) > SLEEP_DRIFT \
				or rad_to_deg(now.basis.get_rotation_quaternion().angle_to(
					then.basis.get_rotation_quaternion())) > SLEEP_TURN:
			still = false
			break
	if still:
		for pb: PhysicalBone3D in bodies.values():
			PhysicsServer3D.body_set_state(pb.get_rid(), PhysicsServer3D.BODY_STATE_SLEEPING, true)
	_take_sleep_snapshot()


func _take_sleep_snapshot() -> void:
	_sleep_time = 0.0
	for bone: String in bodies:
		_sleep_snapshot[bone] = (bodies[bone] as PhysicalBone3D).global_transform


## True once every body is asleep (Jolt's or step()'s doing).
func is_asleep() -> bool:
	for pb: PhysicalBone3D in bodies.values():
		if not PhysicsServer3D.body_get_state(pb.get_rid(), PhysicsServer3D.BODY_STATE_SLEEPING):
			return false
	return true


## 0 = normal damping, 1 = fully settle-damped. For the lab's readout.
func settle_blend() -> float:
	return _settle_blend


## Puts every body exactly on its bone's current pose right now. The
## simulator does this itself for posed bodies, but only on its next
## modification pass — a start() in the same frame as a stop() would
## otherwise go rigid wherever the last fall left the bodies.
func snap_to_pose() -> void:
	var skeleton_xform := _skeleton.global_transform
	for bone: String in bodies:
		var pb: PhysicalBone3D = bodies[bone]
		pb.global_transform = skeleton_xform * _skeleton.get_bone_global_pose(
			_skeleton.find_bone(bone)) * pb.body_offset


## Impulse (N·s, world space) into `bone`, spread over its jointed
## neighbours per IMPACT_DIRECT_SHARE. Call once per physics tick for a
## contact that lasts longer than one.
func apply_impact(bone: StringName, impulse: Vector3) -> void:
	_quiet_time = 0.0
	_sleep_snapshot.clear()
	_set_settle_blend(0.0)
	var hit := body(bone)
	var neighbours: Array[PhysicalBone3D] = []
	var neighbour_mass := 0.0
	for other: String in bodies:
		var pb: PhysicalBone3D = bodies[other]
		if pb == hit:
			continue
		if _parent_body(other) == hit or _parent_body(String(bone)) == pb:
			neighbours.append(pb)
			neighbour_mass += pb.mass
	if neighbours.is_empty():
		hit.apply_central_impulse(impulse)
		_note_push(hit, impulse)
		return
	hit.apply_central_impulse(impulse * IMPACT_DIRECT_SHARE)
	_note_push(hit, impulse * IMPACT_DIRECT_SHARE)
	for pb in neighbours:
		pb.apply_central_impulse(impulse * (1.0 - IMPACT_DIRECT_SHARE) * pb.mass / neighbour_mass)
		_note_push(pb, impulse * (1.0 - IMPACT_DIRECT_SHARE) * pb.mass / neighbour_mass)


## apply_impact() with the hit body's share landing at `world_point` rather
## than its centre, so a hit on one side of the chest also turns it.
func apply_impact_at(bone: StringName, impulse: Vector3, world_point: Vector3) -> void:
	var hit := body(bone)
	_quiet_time = 0.0
	_sleep_snapshot.clear()
	_set_settle_blend(0.0)
	var neighbours: Array[PhysicalBone3D] = []
	var neighbour_mass := 0.0
	for other: String in bodies:
		var pb: PhysicalBone3D = bodies[other]
		if pb != hit and (_parent_body(other) == hit or _parent_body(String(bone)) == pb):
			neighbours.append(pb)
			neighbour_mass += pb.mass
	var direct := impulse if neighbours.is_empty() else impulse * IMPACT_DIRECT_SHARE
	hit.apply_impulse(direct, world_point - hit.global_position)
	_note_push(hit, direct)
	for pb in neighbours:
		pb.apply_central_impulse(impulse * (1.0 - IMPACT_DIRECT_SHARE) * pb.mass / neighbour_mass)
		_note_push(pb, impulse * (1.0 - IMPACT_DIRECT_SHARE) * pb.mass / neighbour_mass)


## A tackle's push for one tick: `body_share` of it moves the whole body as
## one (every body by its share of the mass, so the centre of mass takes it
## without anything turning), the rest lands on `bone` at `world_point` via
## apply_impact_at. All of it on the hit link, as a pure apply_impact_at,
## put a hard hit's worth of momentum into the 17 kg chest alone: it shot
## back at 15 m/s while the legs carried on, and the body backflipped and
## landed face down, the wrong way round for a hit from the front. Moving
## the body as a whole lets the feet's grip on the turf do the toppling,
## which always topples it the way it was pushed; the contact share adds
## the turn a hit high on one side gives.
func apply_tackle_push(bone: StringName, impulse: Vector3, world_point: Vector3, body_share: float) -> void:
	body_share = clampf(body_share, 0.0, 1.0)
	if body_share > 0.0:
		var mass := total_mass()
		for pb: PhysicalBone3D in bodies.values():
			pb.apply_central_impulse(impulse * body_share * pb.mass / mass)
	apply_impact_at(bone, impulse * (1.0 - body_share), world_point)


func body(bone: StringName) -> PhysicalBone3D:
	return bodies.get(String(bone))


## The far end of `bone`'s segment, world space — a forearm's is the wrist.
## Body +Y runs along the segment from the bone's origin (_body_rest_transform).
func segment_tip(bone: StringName) -> Vector3:
	var pb := body(bone)
	return pb.global_position + pb.global_basis.y.normalized() * float(_half_span.get(String(bone), 0.0))


## The near end — where the joint to its parent is (an upper arm's is the
## shoulder).
func segment_root(bone: StringName) -> Vector3:
	var pb := body(bone)
	return pb.global_position - pb.global_basis.y.normalized() * float(_half_span.get(String(bone), 0.0))


## The segment's length, world metres.
func segment_length(bone: StringName) -> float:
	return float(_half_span.get(String(bone), 0.0)) * 2.0


## How fast a point fixed to `bone`'s body is moving, world space.
func point_velocity(bone: StringName, world_point: Vector3) -> Vector3:
	var pb := body(bone)
	return pb.linear_velocity + pb.angular_velocity.cross(world_point - pb.global_position)


## How heavy a point on `bone`'s body feels to a push along `dir` (kg): the
## body's own mass and inertia, as if it were free. Pushed sideways, a
## wrist is the tip of a 2 kg forearm and feels about 0.5 kg; pushed along
## the bone it feels the whole 2 kg. A body jointed to others only feels
## heavier, so a servo sized on this can under-correct but never overshoot.
func point_mass(bone: StringName, world_point: Vector3, dir: Vector3) -> float:
	var pb := body(bone)
	if dir.length_squared() < 1e-12:
		return pb.mass
	var lever := (world_point - pb.global_position).cross(dir.normalized())
	var local := pb.global_basis.orthonormalized().inverse() * lever
	var inertia: Vector3 = _inertia.get(String(bone), Vector3.ONE * 0.1)
	return 1.0 / (1.0 / pb.mass + local.x * local.x / inertia.x + local.y * local.y / inertia.y
		+ local.z * local.z / inertia.z)


## Where the skeleton's forward (the chest's front) / up points for `bone`'s
## body right now, world space.
func front_of(bone: String) -> Vector3:
	return ((bodies[bone] as PhysicalBone3D).global_basis.orthonormalized() * (_front_local[bone] as Vector3)).normalized()


func up_of(bone: String) -> Vector3:
	return ((bodies[bone] as PhysicalBone3D).global_basis.orthonormalized() * (_up_local[bone] as Vector3)).normalized()


## Hips below DOWN_HIPS_HEIGHT (scaled with the rig): on the ground.
func is_down() -> bool:
	return (bodies["Hips"] as PhysicalBone3D).global_position.y < DOWN_HIPS_HEIGHT * _scale


## True once the balance assist has let go or the body is dropping fast —
## the arms are bracing. For readouts.
func is_falling() -> bool:
	return _falling


func rig_scale() -> float:
	return _scale


func linear_momentum() -> Vector3:
	var sum := Vector3.ZERO
	for pb: PhysicalBone3D in bodies.values():
		sum += pb.linear_velocity * pb.mass
	return sum


func total_mass() -> float:
	var m := 0.0
	for pb: PhysicalBone3D in bodies.values():
		m += pb.mass
	return m


## Mass-weighted centre of the whole body, world space.
func centre_of_mass() -> Vector3:
	var sum := Vector3.ZERO
	for pb: PhysicalBone3D in bodies.values():
		sum += pb.global_position * pb.mass
	return sum / total_mass()


func peak_speed() -> float:
	var peak := 0.0
	for pb: PhysicalBone3D in bodies.values():
		peak = maxf(peak, pb.linear_velocity.length())
	return peak


func peak_angular_speed() -> float:
	var peak := 0.0
	for pb: PhysicalBone3D in bodies.values():
		peak = maxf(peak, pb.angular_velocity.length())
	return peak


## Lowest point of any collision shape, world y. Negative means a shape is
## inside a y=0 floor by that much — Jolt keeps up to 2 cm of resting
## penetration (its penetration slop), anything well past that is a link
## being squashed through.
func lowest_point() -> float:
	var lowest := INF
	for bone: String in bodies:
		lowest = minf(lowest, lowest_point_of(bone))
	return lowest


func lowest_point_of(bone: String) -> float:
	var pb: PhysicalBone3D = bodies[bone]
	var info: Dictionary = _shapes[bone]
	var xf: Transform3D = pb.global_transform * (info.xform as Transform3D)
	var shape: Shape3D = info.shape
	if shape is CapsuleShape3D:
		var cap := shape as CapsuleShape3D
		var half := cap.height * 0.5 - cap.radius
		return minf((xf * Vector3(0.0, half, 0.0)).y, (xf * Vector3(0.0, -half, 0.0)).y) - cap.radius
	var lowest := INF
	var h := (shape as BoxShape3D).size * 0.5
	for corner in 8:
		var c := Vector3(h.x if corner & 1 else -h.x, h.y if corner & 2 else -h.y,
			h.z if corner & 4 else -h.z)
		lowest = minf(lowest, (xf * c).y)
	return lowest


## Worst joint-limit overshoot right now, in degrees, plus which joint and
## its current angle — {"bone", "over", "angle"}, all from the rest pose
## the joints were built in. BALL angle is the swing off the rest
## direction, split onto its forward/back and sideways bend axes and each
## checked against its own limit; HINGE angle is the signed bend (positive =
## the spec's `flex` direction), so a knee reading -30 is bending backwards.
## Twist isn't measured. Only meaningful while simulating.
func joint_report() -> Dictionary:
	var worst := {"bone": "", "over": 0.0, "angle": 0.0}
	for j: Dictionary in _joints:
		var reading := _joint_reading(j)
		if reading.over > worst.over or worst.bone == "":
			worst = reading
	return worst


## Every joint's reading right now: [{"bone", "hinge" (bool), "over", "angle"}, ...]
## (the same numbers as joint_report(), for all joints at once). A hinge's angle
## is the signed bend, negative = backwards (ragdoll_joint_check.gd tracks the
## extremes over a run).
func joint_readings() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for j: Dictionary in _joints:
		var reading := _joint_reading(j)
		reading["hinge"] = j.kind == Joint.HINGE
		out.append(reading)
	return out


## Translucent copies of every collision shape, parented to each body so they
## ride along. Returned so the caller can toggle them; built once.
func build_debug_meshes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.95, 0.35, 0.2, 0.45)
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.no_depth_test = true
	for bone: String in bodies:
		var info: Dictionary = _shapes[bone]
		var mesh: Mesh
		if info.shape is CapsuleShape3D:
			var capsule := CapsuleMesh.new()
			capsule.radius = (info.shape as CapsuleShape3D).radius
			capsule.height = (info.shape as CapsuleShape3D).height
			capsule.radial_segments = 12
			capsule.rings = 4
			mesh = capsule
		else:
			var box := BoxMesh.new()
			box.size = (info.shape as BoxShape3D).size
			mesh = box
		var instance := MeshInstance3D.new()
		instance.name = "DebugShape"
		instance.mesh = mesh
		instance.material_override = material
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.transform = info.xform
		(bodies[bone] as PhysicalBone3D).add_child(instance)
		out.append(instance)
	return out


# ── Motors ───────────────────────────────────────────────────────────

func _apply_motors(delta: float) -> void:
	var down := is_down()
	var base := minf(strength, LYING_STRENGTH) if down else strength
	var muscled := muscles != null and ground_balance
	var balancing := _apply_ground_balance(delta) if muscled else _apply_balance(base, delta)
	var hips: PhysicalBone3D = bodies["Hips"]
	_falling = not down and (not balancing or hips.linear_velocity.y < -BRACE_FALL_SPEED)
	var brace_dir := Vector3.ZERO
	if _falling:
		var flat := _topple()
		if flat.length_squared() > 0.0001:
			brace_dir = (flat.normalized() + Vector3.DOWN * BRACE_DOWN).normalized()
	if muscled:
		# What each group is asked for this tick: the strength, and the
		# reflexes' floors (the neck's protect, the arms' brace or aim). The
		# joints below then pull at what the groups have actually built up.
		muscles.command_all(base)
		muscles.command(&"neck", HEAD_PROTECT_STRENGTH)
		if brace_dir != Vector3.ZERO:
			muscles.command(&"arms", ARM_BRACE_STRENGTH)
		if not aim_dirs.is_empty():
			muscles.command(&"arms", aim_strength)
		muscles.update(delta)
	for j: Dictionary in _joints:
		var bone: String = j.bone
		var parent: PhysicalBone3D = j.get("parent")
		if parent == null or not _target_rel.has(bone):
			continue
		var child: PhysicalBone3D = bodies[bone]
		var s := base
		if bone == "head":
			s = maxf(s, HEAD_PROTECT_STRENGTH)
		var aimed := aim_dirs.has(bone)
		var bracing := not aimed and brace_dir != Vector3.ZERO and ARM_BONES.has(bone)
		if bracing:
			s = maxf(s, ARM_BRACE_STRENGTH)
		if aimed:
			s = maxf(s, aim_strength)
		if s <= 0.0:
			continue
		var err: Vector3
		if aimed:
			err = _swing_error(child.global_basis.y.normalized(), aim_dirs[bone])
		elif bracing:
			# Body +Y runs along the segment (see _body_rest_transform).
			err = _swing_error(child.global_basis.y.normalized(), brace_dir)
		else:
			var goal := parent.global_basis.get_rotation_quaternion() * (_target_rel[bone] as Quaternion)
			err = _rotation_vector(goal * child.global_basis.get_rotation_quaternion().inverse())
		if muscled:
			_drive_joint(child, parent, err, muscles.activation_of(StringName(bone)), delta,
				muscles.cap(StringName(bone)))
		else:
			_drive_joint(child, parent, err, s, delta)


## A partial ragdoll's tick (see "Upper-body reactions"): the joint motors
## of the simulated bodies (no balance assist — the legs are the
## animation's), then each simulated body's follow toward the animated pose
## one tick ahead. Both are velocity changes, so the push a reaction is
## given stays in the bodies until the follow takes it back out.
func _step_partial(delta: float) -> void:
	# The posed bodies the chain hangs off (the Hips) are only moved when the
	# skeleton next updates, after this tick's physics step, so the trunk was
	# pinned to last tick's hips: a full tick of travel behind (14 cm at a
	# sprint, measured), a visible tear at the waist. Put them where the
	# animation will have them once the player has moved this tick (which is
	# where the simulator puts them itself at the next render, so nothing
	# jumps back). The rendered copy of the simulated bodies is
	# sync_partial_nodes()'s job.
	var ahead := carry_velocity * delta
	if muscles != null:
		_account_overload(delta)
		muscles.command_all(muscle_tone)
		muscles.command(&"neck", maxf(muscle_tone, HEAD_PROTECT_STRENGTH))
		muscles.command(&"arms", maxf(muscle_tone, arm_motor_floor))
		muscles.update(delta)
	for bone: String in bodies:
		if _partial.has(StringName(bone)):
			continue
		var child_simulated := false
		for other: StringName in _partial:
			if _parent_body(String(other)) == bodies[bone]:
				child_simulated = true
				break
		if child_simulated:
			var posed := animated_transform(StringName(bone))
			posed.origin += ahead
			PhysicsServer3D.body_set_state((bodies[bone] as PhysicalBone3D).get_rid(),
				PhysicsServer3D.BODY_STATE_TRANSFORM, posed)
	if strength > 0.0 and has_target_pose():
		for j: Dictionary in _joints:
			var bone: String = j.bone
			var parent: PhysicalBone3D = j.get("parent")
			if parent == null or not _target_rel.has(bone) or not _partial.has(StringName(bone)):
				continue
			var child: PhysicalBone3D = bodies[bone]
			var s := strength
			if bone == "head":
				s = maxf(s, HEAD_PROTECT_STRENGTH)
			elif not TRUNK.has(StringName(bone)):
				s = maxf(s, arm_motor_floor)
			var goal := parent.global_basis.get_rotation_quaternion() * (_target_rel[bone] as Quaternion)
			_drive_joint(child, parent, _rotation_vector(goal * child.global_basis.get_rotation_quaternion().inverse()),
				s, delta, muscles.cap(StringName(bone)) if muscles != null else -1.0)
	# The trunk's momentum before the follow: the follow stands in for the legs
	# carrying the trunk, so next tick's bookkeeping counts what it gives as
	# the legs' (_account_overload).
	if muscles != null:
		_trunk_ref = _trunk_momentum()
	for bone: StringName in _partial:
		var pb := body(bone)
		var arm := not TRUNK.has(bone)
		if follow > 0.0 and not arm:
			var target := animated_transform(bone)
			var turn := _rotation_vector(target.basis.get_rotation_quaternion()
				* pb.global_basis.get_rotation_quaternion().inverse())
			# End-of-range stiffening (see END_RANGE_DEG).
			var rate := maxf(follow, Tuning.CONTACT_REACT_FOLLOW
				* smoothstep(END_RANGE_DEG.x, END_RANGE_DEG.y, rad_to_deg(turn.length())))
			var k := 1.0 - exp(-rate * delta)
			var v_goal := (target.origin + ahead - pb.global_position) / delta
			pb.linear_velocity += (v_goal - pb.linear_velocity) * k
			var dw := (turn / delta - pb.angular_velocity) * k
			if muscles != null:
				# The follow turning the trunk back is the core's (the head's,
				# the neck's) work: no more than its muscles' torque this tick.
				var size := dw.length()
				if size > 1e-6:
					var most: float = muscles.cap(bone) * delta / maxf(_inertia_along(pb, dw / size), 1e-4)
					if size > most:
						dw *= most / size
			pb.angular_velocity += dw
		if arm and arm_follow > 0.0:
			# The arm's animated pose relative to the animated chest, put on
			# the chest as it really is: a target the joints can always
			# reach, so this can't fight them the way a world-space one did.
			var chest := body(&"Chest")
			var rel := animated_transform(&"Chest").affine_inverse() * animated_transform(bone)
			var target := chest.global_transform * rel
			var k := 1.0 - exp(-arm_follow * delta)
			var v_goal := (target.origin - pb.global_position) / delta
			pb.linear_velocity += (v_goal - pb.linear_velocity) * k
			var turn := _rotation_vector(target.basis.get_rotation_quaternion()
				* pb.global_basis.get_rotation_quaternion().inverse())
			pb.angular_velocity += (turn / delta - pb.angular_velocity) * k
		var cap := PARTIAL_MAX_ARM_SPIN if arm else PARTIAL_MAX_SPIN
		if pb.angular_velocity.length() > cap:
			pb.angular_velocity = pb.angular_velocity.normalized() * cap


## One joint's velocity servo (see header): an equal-and-opposite angular
## impulse on child and parent, sized by their reduced inertia about the
## correction axis.
func _drive_joint(child: PhysicalBone3D, parent: PhysicalBone3D, err: Vector3, s: float,
		delta: float, cap_nm := -1.0) -> void:
	var goal := err * MOTOR_RATE
	if goal.length() > MOTOR_MAX_RATE:
		goal = goal.normalized() * MOTOR_MAX_RATE
	var dw := (goal - (child.angular_velocity - parent.angular_velocity)) * MOTOR_GAIN * s
	var size := dw.length()
	if size < 0.00001:
		return
	var axis := dw / size
	var ic := _inertia_along(child, axis)
	var ip := _inertia_along(parent, axis)
	var impulse := dw * (ic * ip / (ic + ip))
	# A muscle model's cap is its group's torque now (MuscleModel.cap).
	var cap := (cap_nm if cap_nm >= 0.0 else MOTOR_MAX_TORQUE * s) * delta
	if impulse.length() > cap:
		impulse = impulse.normalized() * cap
	PhysicsServer3D.body_apply_torque_impulse(child.get_rid(), impulse)
	PhysicsServer3D.body_apply_torque_impulse(parent.get_rid(), -impulse)


## The balance assist (see header). Returns whether it's still holding the
## body up — false once the lean is past the give-up angle, both feet are
## off the floor, or there's no strength to hold with.
func _apply_balance(s: float, delta: float) -> bool:
	if s <= 0.0:
		return false
	var contact := UPRIGHT_FOOT_CONTACT * _scale
	if lowest_point_of("LeftFoot") > contact and lowest_point_of("RightFoot") > contact:
		return false
	var pivot := _feet_midpoint()
	var r := centre_of_mass() - pivot
	var height := r.length()
	if height < 0.3 * _scale:
		return false
	var lean := r / height
	var angle := lean.angle_to(Vector3.UP)
	if angle > deg_to_rad(lerpf(UPRIGHT_GIVE_UP_DEG.x, UPRIGHT_GIVE_UP_DEG.y, s)):
		return false
	# Weight support isn't squared — it's vertical, so it takes nothing out
	# of a sideways hit — but ramps in over SUPPORT_RAMP: linear in strength,
	# a 0.6 body sank onto its heels with no push at all, so whether a
	# middling hit stays up came down to its knees giving way rather than
	# the lean. Full support from the ramp's top keeps those standing until
	# the give-up angle decides; under its bottom (every live tackle sits at
	# 0.4 or less) there's next to none, so a connected tackle goes down.
	var support := Vector3.UP * _gravity() * delta * support_share \
		* smoothstep(SUPPORT_RAMP.x, SUPPORT_RAMP.y, s)
	s *= s   # tilt authority — see UPRIGHT_*
	var axis := lean.cross(Vector3.UP)
	var err := axis.normalized() * angle if axis.length_squared() > 1e-10 else Vector3.ZERO
	# The whole body's tilt rate about the pivot, from its centre of mass —
	# relative to the feet when tilt_from_feet (see there).
	var carried := Vector3.ZERO
	if tilt_from_feet:
		carried = ((bodies["LeftFoot"] as PhysicalBone3D).linear_velocity
			+ (bodies["RightFoot"] as PhysicalBone3D).linear_velocity) * 0.5
	var spin := r.cross(linear_momentum() / total_mass() - carried) / (height * height)
	var dw := (err * UPRIGHT_RATE - spin) * UPRIGHT_GAIN * s
	dw.y = 0.0
	var turning := dw.length_squared() > 1e-10
	var axis_dw := dw.normalized() if turning else Vector3.ZERO
	for pb: PhysicalBone3D in bodies.values():
		var impulse := support * pb.mass
		if turning:
			impulse += pb.mass * dw.cross(pb.global_position - pivot)
			PhysicsServer3D.body_apply_torque_impulse(pb.get_rid(), dw * _inertia_along(pb, axis_dw))
		pb.apply_central_impulse(impulse)
	return true


## ── Muscles and the bounded balance (2026-12-17, Phase 2) ─────────────
## On a model whose BodyProfile has muscles (Tuning.MUSCLE_MODEL; Build 9),
## the balance assist above is replaced by one bounded by what a standing
## body can really do, and a partial ragdoll keeps a ledger of what its trunk
## passed to the animated legs.
##
## The balance. The ground is the only thing that can hold a body up or turn
## it upright, so every correction is a ground reaction, and a ground
## reaction has limits:
##   * it acts only through a foot on the turf (UPRIGHT_FOOT_CONTACT);
##   * the ankle strategy: the centre of pressure can move at most to the
##     edge of the feet's footprints on the side the body leans (the lever),
##     so the feet turn the body back with at most weight x lever, and no
##     more than the ankles' muscles give;
##   * the hip strategy: bending at the hips adds the hips' torque, but only
##     as far as friction lets the feet push sideways (mu x weight x height);
##   * the horizontal push that turning the body back gives it is the
##     ground's, so at most mu x weight a second;
##   * the weight the legs carry (the old SUPPORT_SHARE) ramps with the
##     knees' and hips' activation, not the strength dial.
## The correction is the old assist's (lean -> tilt rate, its gain) cut to
## those limits, with no give-up angle: gravity's toppling torque (weight x
## how far the centre of mass is off the feet) passes what the feet and hips
## can hold, and the body goes over on its own, the muscles still resisting.
## It reports not balancing (so the arms brace) from that point.
##
## The ledger. A partial ragdoll's legs are animation: kinematic, infinitely
## strong. Whatever the trunk's momentum change the joints and the follow
## don't explain by the pushes is what those legs gave it, and real legs
## could only give it through the ground, within the same limits. The part
## past them is `overload`: momentum the body should still have. Draining at
## those limits once the push is over, it measures how far the knock has
## carried the body; PlayerRagdoll turns it into a stagger past
## MUSCLE_STEP_ALLOWANCE (partial_overload) and hands it back to the whole
## body when it does (promote).

## Bounded balance (see above). Returns whether the body can still hold
## itself: false off its feet, past 60 degrees, or once gravity's toppling
## torque is more than the feet and hips can give back.
func _apply_ground_balance(delta: float) -> bool:
	balance_report = {}
	var contact := UPRIGHT_FOOT_CONTACT * _scale
	var feet: Array[String] = []
	for foot: String in ["LeftFoot", "RightFoot"]:
		if lowest_point_of(foot) <= contact:
			feet.append(foot)
	if feet.is_empty():
		return false
	var pivot := Vector3.ZERO
	for foot: String in feet:
		pivot += (bodies[foot] as PhysicalBone3D).global_position
	pivot /= feet.size()
	var com := centre_of_mass()
	var r := com - pivot
	var height := r.length()
	if height < 0.3 * _scale:
		return false
	var lean := r / height
	var angle := lean.angle_to(Vector3.UP)
	if angle > deg_to_rad(60.0):
		return false
	var mass := total_mass()
	var g := _gravity()
	var weight := mass * g
	var flat := Vector3(r.x, 0.0, r.z)
	var lever := _support_reach(feet, Vector3(com.x, 0.0, com.z), flat)
	var ankles: float = minf(weight * lever, muscles.group_torque(&"ankles") * feet.size())
	var hips: float = minf(muscles.group_torque(&"hips") * 2.0,
		Tuning.MUSCLE_GROUND_FRICTION * weight * maxf(r.y, 0.3 * _scale))
	var hold := ankles + hips
	var topple := weight * flat.length()
	balance_report = {"topple": topple, "hold": hold, "lever": lever, "feet": feet.size()}

	var legs := minf(float(muscles.activation[&"knees"]), float(muscles.activation[&"hips"]))
	var support := Vector3.UP * g * delta * support_share * smoothstep(SUPPORT_RAMP.x, SUPPORT_RAMP.y, legs)
	var axis := lean.cross(Vector3.UP)
	var err := axis.normalized() * angle if axis.length_squared() > 1e-10 else Vector3.ZERO
	var carried := Vector3.ZERO
	if tilt_from_feet:
		for foot: String in feet:
			carried += (bodies[foot] as PhysicalBone3D).linear_velocity / feet.size()
	var spin := r.cross(linear_momentum() / mass - carried) / (height * height)
	var dw := (err * UPRIGHT_RATE - spin) * UPRIGHT_GAIN
	dw.y = 0.0
	var size := dw.length()
	if size > 1e-6:
		# The torque about the feet this tick's turn takes, cut to what the
		# feet and hips can give...
		var inertia := 0.0
		var unit := dw / size
		for pb: PhysicalBone3D in bodies.values():
			var arm := pb.global_position - pivot
			inertia += pb.mass * (arm - unit * arm.dot(unit)).length_squared() + _inertia_along(pb, unit)
		var torque := size * inertia / delta
		if torque > hold:
			dw *= hold / torque
		# ...and the push it gives the body to what friction allows.
		var push := mass * dw.cross(com - pivot)
		push.y = 0.0
		var most := Tuning.MUSCLE_GROUND_FRICTION * weight * delta
		if push.length() > most:
			dw *= most / push.length()
	var turning := dw.length_squared() > 1e-10
	var axis_dw := dw.normalized() if turning else Vector3.ZERO
	for pb: PhysicalBone3D in bodies.values():
		var impulse := support * pb.mass
		if turning:
			impulse += pb.mass * dw.cross(pb.global_position - pivot)
			PhysicsServer3D.body_apply_torque_impulse(pb.get_rid(), dw * _inertia_along(pb, axis_dw))
		pb.apply_central_impulse(impulse)
	return topple <= hold


## How far the feet's footprints reach from `from` (flat, world) along `dir`
## (flat; any length), metres, never negative: the lever the centre of
## pressure has on that side. Each footprint is its body's heel-to-toe
## segment, FOOT_HALF_WIDTH either side.
func _support_reach(feet: Array[String], from: Vector3, dir: Vector3) -> float:
	dir.y = 0.0
	if dir.length_squared() < 1e-10:
		return 0.0
	dir = dir.normalized()
	var reach := 0.0
	for foot: String in feet:
		var heel := segment_root(StringName(foot))
		var toe := segment_tip(StringName(foot))
		var along := toe - heel
		along.y = 0.0
		var side := along.cross(Vector3.UP).normalized() * FOOT_HALF_WIDTH * _scale \
			if along.length_squared() > 1e-10 else Vector3.ZERO
		for p: Vector3 in [heel + side, heel - side, toe + side, toe - side]:
			reach = maxf(reach, Vector3(p.x - from.x, 0.0, p.z - from.z).dot(dir))
	return reach


## Records a push on a partial ragdoll's simulated body for the ledger.
func _note_push(pb: PhysicalBone3D, impulse: Vector3) -> void:
	if is_partial() and _partial.has(StringName(pb.bone_name)):
		_pushed += impulse


## The simulated bodies' momentum, from the physics server (a node is a
## tick behind it; see sync_partial_nodes).
func _trunk_momentum() -> Vector3:
	var sum := Vector3.ZERO
	for bone: StringName in _partial:
		var pb := body(bone)
		var v: Vector3 = PhysicsServer3D.body_get_state(pb.get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		sum += v * pb.mass
	return sum


## The ledger's tick (see above): what the legs gave the trunk since the last
## one, the part past what the ground and muscles allow added to `overload`,
## and the rest of the allowance spent draining it.
func _account_overload(delta: float) -> void:
	var now := _trunk_momentum()
	if _trunk_ref == Vector3.INF:
		_pushed = Vector3.ZERO
		return
	# What the legs did to the trunk; the knock's push the other way is what
	# they had to hold. Horizontal only: gravity and the bob are the
	# animation's.
	var legs := now - _trunk_ref - _pushed
	_pushed = Vector3.ZERO
	legs.y = 0.0
	var asked := overload - legs
	var limit := _leg_hold(-asked) * delta
	overload = asked - asked.limit_length(limit)


## Most horizontal force (N) the animated legs could have put through the
## ground along `dir` (flat): friction, and the ankles' and hips' torque over
## the height of the centre of mass, the ankles no more than the weight on
## the edge of the footprints that way. Nothing with no foot on the turf.
func _leg_hold(dir: Vector3) -> float:
	var contact := UPRIGHT_FOOT_CONTACT * _scale
	var feet: Array[String] = []
	for foot: String in ["LeftFoot", "RightFoot"]:
		if lowest_point_of(foot) <= contact:
			feet.append(foot)
	if feet.is_empty():
		return 0.0
	var com := centre_of_mass()
	var ground := INF
	for foot: String in feet:
		ground = minf(ground, lowest_point_of(foot))
	var h := maxf(com.y - ground, 0.3 * _scale)
	var weight := total_mass() * _gravity()
	var lever := _support_reach(feet, Vector3(com.x, 0.0, com.z), -dir)
	var ankles: float = minf(weight * lever, muscles.group_torque(&"ankles") * feet.size())
	var hips: float = muscles.group_torque(&"hips") * 2.0
	return minf(Tuning.MUSCLE_GROUND_FRICTION * weight, (ankles + hips) / h)


## How far the knock has carried a partial ragdoll past what its legs could
## hold, as a capture-point excursion (m): overload / (mass x w0), w0 the
## pendulum's sqrt(g / height of the centre of mass). `limit` is how much the
## locomotion's own steps take up (Tuning.MUSCLE_STEP_ALLOWANCE, half of it
## with the hips switched off). Empty on a body without muscles.
##
## With recovery steps on (Tuning.MUSCLE_STEPS) `stance` is what the feet
## hold without a step, `reach` what one step takes up, and `limit` (the
## stagger's) one step past the stance; `w0` and `mass` turn an excursion
## back into momentum (take_step()).
func partial_overload() -> Dictionary:
	if muscles == null or not is_partial():
		return {}
	var com := centre_of_mass()
	var ground := minf(lowest_point_of("LeftFoot"), lowest_point_of("RightFoot"))
	var w0 := sqrt(_gravity() / maxf(com.y - ground, 0.3 * _scale))
	var mass := total_mass()
	var excursion := overload.length() / (mass * w0)
	var legs := _scale * (0.5 + 0.5 * float(muscles.activation[&"hips"]))
	var stance := Tuning.MUSCLE_STANCE_LIMIT * legs
	var reach := Tuning.MUSCLE_STEP_REACH * legs
	var limit := stance + reach if Tuning.MUSCLE_STEPS else Tuning.MUSCLE_STEP_ALLOWANCE * legs
	return {"excursion": excursion, "limit": limit, "stance": stance, "reach": reach,
		"momentum": overload, "w0": w0, "mass": mass}


## A recovery step (PlayerRagdoll's): `momentum` (N·s, flat) of the overload
## is no longer the animated legs' to hold, the step carries it. It comes off
## the ledger, and the simulated trunk gets its share of the body's change of
## velocity (`momentum` over the whole mass) so it moves with the stepping
## capsule rather than being dragged after it. Returns that change of
## velocity, for the capsule.
func take_step(momentum: Vector3) -> Vector3:
	momentum.y = 0.0
	overload -= momentum
	var dv := momentum / total_mass()
	for bone: StringName in _partial:
		var pb := body(bone)
		var rid := pb.get_rid()
		var v: Vector3 = PhysicsServer3D.body_get_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, v + dv)
		# Not the legs' doing: keep it out of next tick's ledger.
		_pushed += dv * pb.mass
	return dv


## A partial ragdoll becomes a whole one where it is (a knock turned into a
## stagger): the trunk keeps simulating as it was, and the hips and legs join
## it from the animated pose, moving at `initial_velocity` plus, from
## `motion` (PlayerAnimation.limb_motion, when given), the swing their clip
## had relative to the hips (capped as Tuning.RAGDOLL_LIMB_HANDOFF_* caps
## it). Then `extra` (m/s): the momentum the animated legs held that real
## ones couldn't, over the whole mass, as a turn about the planted feet.
##
## Not stop() and start(): a restart snaps every body to the clip, and
## putting the trunk back where the knock had it then tears the joints
## between it and the legs (243 rad/s, measured). The muscles carry on as
## they were. Motors need capture_target_pose() and `strength` first; call
## the hinge fit before it (PlayerRagdoll._stagger) so the knees and ankles
## join on their hinges.
func promote(initial_velocity: Vector3, extra: Vector3, motion := {}) -> void:
	var was := _partial.duplicate()
	# `extra` goes in as a turn about the feet on the turf, not a slide: a body
	# its legs can't hold pivots over them. Spread evenly, every body moving at
	# it, the planted feet were dragged across the turf and the ankle joints
	# whipped them round at 40-49 rad/s on the first tick (measured, once
	# recovery steps had more momentum to hand over). The turn is the one that
	# gives the centre of mass `extra` across the line to the feet; with no
	# foot down it is a slide after all.
	var pivot := Vector3.INF
	var down := 0
	for foot: String in ["LeftFoot", "RightFoot"]:
		if lowest_point_of(foot) <= UPRIGHT_FOOT_CONTACT * _scale:
			pivot = (bodies[foot] as PhysicalBone3D).global_position if down == 0 \
				else (pivot + (bodies[foot] as PhysicalBone3D).global_position) * 0.5
			down += 1
	var turn := Vector3.ZERO
	if down > 0:
		pivot.y = minf(lowest_point_of("LeftFoot"), lowest_point_of("RightFoot"))
		var r := centre_of_mass() - pivot
		if r.length_squared() > 0.01:
			turn = r.cross(extra) / r.length_squared()
	_partial.clear()
	simulator.physical_bones_start_simulation()
	# The legs onto the pose as it is now, AFTER they turn dynamic. Through a
	# knock they were kinematic bodies the server hadn't moved since it began
	# (the hips aside, _step_partial), and a kinematic body given a transform
	# (Godot's start does, reset_to_rest_position) is MOVED there over the
	# next step by Jolt, keeping that velocity once dynamic: a stepping body's
	# feet, a step and a turn from where they stood, went round 38 degrees in
	# a tick (40-49 rad/s, measured). Given to a dynamic body it's a teleport.
	var skeleton_xform := _skeleton.global_transform
	for bone: String in bodies:
		if was.has(StringName(bone)):
			continue
		var pb: PhysicalBone3D = bodies[bone]
		var xf := skeleton_xform * _skeleton.get_bone_global_pose(_skeleton.find_bone(bone)) * pb.body_offset
		PhysicsServer3D.body_set_state(pb.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
		pb.global_transform = xf

	var hips_v: Vector3 = (motion["Hips"] as Dictionary)["v"] if motion.has("Hips") else Vector3.ZERO
	for bone: String in bodies:
		var pb: PhysicalBone3D = bodies[bone]
		var rid := pb.get_rid()
		# A partial ragdoll's server-side layers (start_partial) back to the
		# node's own: a body already simulating isn't re-set by Godot.
		PhysicsServer3D.body_set_collision_layer(rid, pb.collision_layer)
		PhysicsServer3D.body_set_collision_mask(rid, pb.collision_mask)
		var v: Vector3
		var w: Vector3
		if was.has(StringName(bone)):
			v = PhysicsServer3D.body_get_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
			w = PhysicsServer3D.body_get_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY)
		else:
			_inertia[bone] = _floored_inertia(bone)
			PhysicsServer3D.body_set_param(rid, PhysicsServer3D.BODY_PARAM_INERTIA, _inertia[bone])
			v = initial_velocity
			w = Vector3.ZERO
			if motion.has(StringName(bone)):
				var m: Dictionary = motion[StringName(bone)]
				v += ((m["v"] as Vector3) - hips_v).limit_length(Tuning.RAGDOLL_LIMB_HANDOFF_MAX_SPEED)
				w = (m["w"] as Vector3).limit_length(Tuning.RAGDOLL_LIMB_HANDOFF_MAX_SPIN)
		if down > 0:
			v += turn.cross(pb.global_position - pivot)
			w += turn
		else:
			v += extra
		pb.linear_velocity = v
		pb.angular_velocity = w
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, v)
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, w)
	_sim_time = 0.0
	_quiet_time = 0.0
	_smoothed_speed = 0.0
	_smoothed_spin = 0.0
	_falling = false
	aim_dirs.clear()
	_sleep_snapshot.clear()
	_set_settle_blend(0.0, true)
	balance_report = {}
	overload = Vector3.ZERO
	ground_balance = true


## Which way the body is going over, flat (not normalised): how far the
## centre of mass already leans past the feet, plus where it's heading
## relative to them over the next BRACE_LOOKAHEAD. The arms reach along
## this. They used to reach along the body's momentum, but a tackled
## runner's momentum is mostly their own run: hit side-on, or from the
## front, they'd brace forward while toppling sideways or back.
func _topple() -> Vector3:
	var feet_vel := ((bodies["LeftFoot"] as PhysicalBone3D).linear_velocity
		+ (bodies["RightFoot"] as PhysicalBone3D).linear_velocity) * 0.5
	var lean := centre_of_mass() - _feet_midpoint()
	lean += (linear_momentum() / total_mass() - feet_vel) * BRACE_LOOKAHEAD
	lean.y = 0.0
	return lean


static func _gravity() -> float:
	return ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)


func _feet_midpoint() -> Vector3:
	return ((bodies["LeftFoot"] as PhysicalBone3D).global_position
		+ (bodies["RightFoot"] as PhysicalBone3D).global_position) * 0.5


## Moment of inertia of `pb` about a world `axis` through its centre.
func _inertia_along(pb: PhysicalBone3D, axis: Vector3) -> float:
	var local := pb.global_basis.orthonormalized().inverse() * axis
	var inertia: Vector3 = _inertia.get(String(pb.bone_name), Vector3.ONE * 0.1)
	return inertia.x * local.x * local.x + inertia.y * local.y * local.y + inertia.z * local.z * local.z


## Axis * angle (rad) of the shortest rotation `q`.
static func _rotation_vector(q: Quaternion) -> Vector3:
	q = q.normalized()
	if q.w < 0.0:
		q = -q
	var s := sqrt(maxf(1.0 - q.w * q.w, 0.0))
	if s < 0.00001:
		return Vector3.ZERO
	return Vector3(q.x, q.y, q.z) / s * 2.0 * acos(clampf(q.w, -1.0, 1.0))


## Axis * angle swinging direction `from` onto `to`.
static func _swing_error(from: Vector3, to: Vector3) -> Vector3:
	var axis := from.cross(to)
	if axis.length_squared() < 1e-10:
		return Vector3.ZERO
	return axis.normalized() * from.angle_to(to)


# ── Construction ─────────────────────────────────────────────────────

func _segment_dir(spec: Dictionary, bone_rest: Transform3D) -> Vector3:
	if spec.shape == &"foot":
		# Heel-to-toe along the ground: the foot bone's own axis, flattened.
		var flat := bone_rest.basis.y
		flat.y = 0.0
		return flat.normalized()
	if String(spec.tip) != "":
		var tip_rest := _skeleton.get_bone_global_rest(_skeleton.find_bone(spec.tip))
		return (tip_rest.origin - bone_rest.origin).normalized()
	return bone_rest.basis.y.normalized()


## Skeleton-space rest transform of the body itself: +Y along the segment
## (so a CapsuleShape3D, whose axis is Y, needs no rotation of its own),
## origin at the middle of `span`.
func _body_rest_transform(spec: Dictionary, bone_rest: Transform3D, dir: Vector3) -> Transform3D:
	var span: Vector2 = spec.span
	if spec.shape == &"foot":
		# Y = heel->toe (the capsule's own axis), Z = up.
		var basis := Basis(dir.cross(Vector3.UP).normalized(), dir, Vector3.UP)
		var radius: float = (spec.size as Vector2).x
		var origin := bone_rest.origin + dir * (span.x + span.y) * 0.5
		origin.y = FOOT_CLEARANCE + radius
		return Transform3D(basis.orthonormalized(), origin)
	# Keep the bone's own rest Z as the reference so a box's depth axis
	# stays front-to-back.
	var z := bone_rest.basis.z
	z = (z - dir * z.dot(dir)).normalized()
	var x := dir.cross(z).normalized()
	return Transform3D(Basis(x, dir, z), bone_rest.origin + dir * (span.x + span.y) * 0.5)


## Sized in world metres (skeleton units * _scale) — see "Scaled rigs".
func _make_shape(spec: Dictionary) -> Shape3D:
	var span: Vector2 = spec.span * _scale
	var length := span.y - span.x
	var size: Vector2 = spec.size * _scale
	if spec.shape == &"capsule":
		var capsule := CapsuleShape3D.new()
		capsule.radius = size.x
		capsule.height = maxf(length, size.x * 2.0)
		return capsule
	if spec.shape == &"foot":
		var foot := CapsuleShape3D.new()
		foot.radius = size.x
		foot.height = length
		return foot
	var box := BoxShape3D.new()
	box.size = Vector3(size.x, length, size.y)
	return box


## The joint's pivot is the bone's origin; its frame lives in this body's
## own space (PhysicalBone3D.joint_offset). The 6DOF joint's X axis is the
## twist axis (along the bone), Y/Z the two bend axes; a hinge turns about Z.
func _configure_joint(pb: PhysicalBone3D, spec: Dictionary, body_xform: Transform3D,
		pivot: Vector3, dir: Vector3) -> void:
	var to_body := body_xform.affine_inverse()
	# The body frame is in world metres (see "Scaled rigs"), the rest pose
	# in skeleton units.
	var origin := (to_body * pivot) * _scale
	var dir_body := (to_body.basis * dir).normalized()
	match spec.joint:
		Joint.BALL:
			var limits: Vector2 = spec.limits
			var frame := _basis_with_x(dir_body)
			pb.joint_type = PhysicalBone3D.JOINT_TYPE_6DOF
			pb.joint_offset = Transform3D(frame, origin)
			# The forward bend: a right-hand turn about dir x forward swings
			# the segment toward SKELETON_FORWARD. Whichever of the joint's two
			# bend axes lies along it takes BODIES' "flexion", signed by which
			# way round that axis points.
			var bend := (to_body.basis * dir.cross(SKELETON_FORWARD)).normalized()
			var flexion: Vector2 = spec.get("flexion", Vector2(limits.x, limits.x))
			var flex_axis := "y" if absf(bend.dot(frame.y)) >= absf(bend.dot(frame.z)) else "z"
			var flex_sign := signf(bend.dot(frame.y if flex_axis == "y" else frame.z)) * SIX_DOF_ANGLE_SIGN
			# Linear limits default to enabled at 0 (locked) — only angular
			# needs setting.
			for axis: String in ["x", "y", "z"]:
				var lower := -limits.y if axis == "x" else -limits.x
				var upper := limits.y if axis == "x" else limits.x
				if axis == flex_axis:
					lower = -flexion.x if flex_sign > 0.0 else -flexion.y
					upper = flexion.y if flex_sign > 0.0 else flexion.x
				pb.set("joint_constraints/%s/angular_limit_enabled" % axis, true)
				pb.set("joint_constraints/%s/angular_limit_upper" % axis, upper)
				pb.set("joint_constraints/%s/angular_limit_lower" % axis, lower)
			_joints.append({"bone": spec.bone, "kind": Joint.BALL, "limits": limits,
				"flexion": flexion, "axis_c": dir_body, "dir_c": dir_body, "bend_c": bend})
		Joint.HINGE:
			var limits: Vector2 = spec.limits
			var flex: Vector3 = spec.flex
			# Right-hand rotation about dir x flex swings dir toward flex.
			var axis := dir.cross(flex).normalized()
			var z := (to_body.basis * axis).normalized()
			var x := (dir_body - z * dir_body.dot(z)).normalized()
			pb.joint_type = PhysicalBone3D.JOINT_TYPE_HINGE
			pb.joint_offset = Transform3D(Basis(x, z.cross(x), z), origin)
			var a := limits.x * HINGE_ANGLE_SIGN
			var b := limits.y * HINGE_ANGLE_SIGN
			pb.set(&"joint_constraints/angular_limit_enabled", true)
			pb.set(&"joint_constraints/angular_limit_lower", minf(a, b))
			pb.set(&"joint_constraints/angular_limit_upper", maxf(a, b))
			_joints.append({"bone": spec.bone, "kind": Joint.HINGE, "limits": limits,
				"axis_c": z, "dir_c": dir_body})
		_:
			pb.joint_type = PhysicalBone3D.JOINT_TYPE_NONE


func _basis_with_x(x: Vector3) -> Basis:
	var ref := Vector3.UP if absf(x.dot(Vector3.UP)) < 0.9 else Vector3.RIGHT
	var z := x.cross(ref).normalized()
	return Basis(x, z.cross(x), z)


## Principal moments in the body's own frame (shape axes = body axes),
## each raised to INERTIA_FLOOR of the largest.
func _floored_inertia(bone: String) -> Vector3:
	var pb: PhysicalBone3D = bodies[bone]
	var shape: Shape3D = _shapes[bone].shape
	var m := pb.mass
	var inertia: Vector3
	if shape is CapsuleShape3D:
		var r := (shape as CapsuleShape3D).radius
		var h := (shape as CapsuleShape3D).height
		var side := m * (3.0 * r * r + h * h) / 12.0
		inertia = Vector3(side, 0.5 * m * r * r, side)
	else:
		var e := (shape as BoxShape3D).size
		inertia = Vector3(e.y * e.y + e.z * e.z, e.x * e.x + e.z * e.z, e.x * e.x + e.y * e.y) * m / 12.0
	var floor_value := maxf(inertia.x, maxf(inertia.y, inertia.z)) * INERTIA_FLOOR
	return Vector3(maxf(inertia.x, floor_value), maxf(inertia.y, floor_value), maxf(inertia.z, floor_value))


## Every bone's local pose, for build() to hand back.
static func _bone_poses(skeleton: Skeleton3D) -> Array:
	var out := []
	for i in skeleton.get_bone_count():
		out.append([skeleton.get_bone_pose_position(i), skeleton.get_bone_pose_rotation(i),
			skeleton.get_bone_pose_scale(i)])
	return out


static func _set_bone_poses(skeleton: Skeleton3D, poses: Array) -> void:
	for i in mini(poses.size(), skeleton.get_bone_count()):
		skeleton.set_bone_pose_position(i, poses[i][0])
		skeleton.set_bone_pose_rotation(i, poses[i][1])
		skeleton.set_bone_pose_scale(i, poses[i][2])


func _set_settle_blend(blend: float, force := false) -> void:
	if is_equal_approx(blend, _settle_blend) and not force:
		return
	_settle_blend = blend
	var linear := lerpf(LINEAR_DAMP, SETTLE_LINEAR_DAMP, blend)
	var angular := lerpf(ANGULAR_DAMP, SETTLE_ANGULAR_DAMP, blend)
	for pb: PhysicalBone3D in bodies.values():
		pb.linear_damp = linear
		pb.angular_damp = angular


# ── Joint measurement ────────────────────────────────────────────────

func _parent_body(bone: String) -> PhysicalBone3D:
	var idx := _skeleton.get_bone_parent(_skeleton.find_bone(bone))
	while idx >= 0:
		var name := _skeleton.get_bone_name(idx)
		if bodies.has(name):
			return bodies[name]
		idx = _skeleton.get_bone_parent(idx)
	return null


## The joints' zero is the rest pose they were built in (see build()).
func _capture_joint_zero() -> void:
	for j: Dictionary in _joints:
		var parent := _parent_body(j.bone)
		j.parent = parent
		var rel: Basis = (_rest_basis[String(parent.bone_name)] as Basis).inverse() * (_rest_basis[j.bone] as Basis)
		j.axis_p = rel * (j.axis_c as Vector3)
		j.dir_p = rel * (j.dir_c as Vector3)
		if j.has("bend_c"):
			j.bend_p = rel * (j.bend_c as Vector3)


func _joint_reading(j: Dictionary) -> Dictionary:
	var child: PhysicalBone3D = bodies[j.bone]
	var parent: PhysicalBone3D = j.get("parent")
	if parent == null:
		return {"bone": j.bone, "over": 0.0, "angle": 0.0}
	var rel := parent.global_basis.orthonormalized().inverse() * child.global_basis.orthonormalized()
	var limits: Vector2 = j.limits
	var dir_now := rel * (j.dir_c as Vector3)
	var dir_zero: Vector3 = j.dir_p
	if j.kind == Joint.BALL:
		# The swing split onto the two bend axes, each against its own limit
		# (the 6DOF limit is per axis): forward/back against "flexion",
		# sideways against `swing`.
		var swing := rad_to_deg(dir_zero.angle_to(dir_now))
		var turn := dir_zero.cross(dir_now)
		if turn.length_squared() < 1e-10:
			return {"bone": j.bone, "over": 0.0, "angle": swing}
		turn = turn.normalized()
		var bend: Vector3 = j.bend_p
		var side_axis := dir_zero.cross(bend).normalized()
		var forward := swing * turn.dot(bend)
		var side := absf(swing * turn.dot(side_axis))
		var flexion: Vector2 = j.flexion
		var over := maxf(maxf(forward - flexion.y, -forward - flexion.x), side - limits.x)
		return {"bone": j.bone, "over": maxf(over, 0.0), "angle": swing}
	var axis: Vector3 = j.axis_p
	var flat := (dir_now - axis * dir_now.dot(axis)).normalized()
	var bend := rad_to_deg(dir_zero.signed_angle_to(flat, axis))
	return {"bone": j.bone, "over": maxf(maxf(limits.x - bend, bend - limits.y), 0.0), "angle": bend}
