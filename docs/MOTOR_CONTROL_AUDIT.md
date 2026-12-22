# Motor control: audit and plan

2026-12-08. Scope: make a player's body act like a real body, so a tackle,
bump, mark contest or shove is a *force on it* and its own motor control
fights to keep its feet. This audit covers the body model, the contact
paths, the two dev tools (Animation Viewer, Ragdoll Lab) and the headless
sweeps, scored against the six architecture principles (LESSONS.md). The
plan at the end starts with the tools, because nothing below can be tuned
without seeing it. Nothing here changes gameplay; no code was edited.

Measured today: `tackle_sweep` on `update` at d0a5a51 (Build 6, 32 falls):
carriers down 17/20, tacklers 10/12, worst spin 82.3 / 47.2 rad/s, worst
joint past its limit 38.4° / 41.9°, worst thigh behind the pelvis 60° / 54°.
Same as the 2026-11-10 baseline, so it's a clean starting line.

## Verdict

The ragdoll work is good engineering on a shaky foundation. The foundation:
**a standing player has no physical body.** Their position is a velocity
written onto a `CharacterBody3D`, and the body only becomes physical in two
cases: lying down (full ragdoll) or being knocked (upper body only, legs
left on the clip). Everything a contact does is a scalar `b` (balance loss)
mapped through a separate set of constants per contact type. So "motor
control fights to keep its feet" can't emerge: there are no feet to fight
with. Three recent patches (trunk follow with yaw rate, hand-back lean,
inlined scans) were tried and dropped because they treated symptoms of
this: the trunk follow carrying yaw rate and the whole-body hand-back lean
both made `contact_sweep` rows worse. Fix the body model first; the tackle
and mark formulas then have something real to push on.

## 1. The six principles, scored

| Principle | State | Evidence |
|---|---|---|
| 1. Separation of concerns | Mostly | Brain / controller / animation seams are clean. But `player_controller.gd` is 5,379 lines and owns locomotion, ten contact paths, stamina and ragdoll glue (MECHANICS_AUDIT A3, still open). |
| 2. Data driven | Partial | 659 `const`s in one script (157 of them in the ragdoll and tackle blocks, `tuning.gd` 1072-1658). Two JSON weight files. No per-body motor data, no scenario data, and every baseline lives in a script header or prose. |
| 3. Modular, extensible | Partial | Brains plug in (`set_brain`). Contact reactions don't: see F2. |
| 4. Physics is authoritative | Partial | True for the ball and for a fallen body. False for a standing body (F1) and for outcomes (F4). |
| 5. Maintainable, scalable | Partial | Docs are good. 208 playtest items are open and none ticked, and the audit's "tried and dropped" entries show local patches hitting a wall. |
| 6. Rendering decoupled from animation | Mostly | Ragdoll state is read from bodies. Exception: the ball launches from `BallHold` / `BootPoint`, markers placed to match the clips (F8). |

## 2. Findings

**F1. No single body model.** `_update_locomotion`
([player_controller.gd:745](../scripts/player/player_controller.gd)) is a
priority stack: 14 early-return branches before free running starts (ragdoll,
knockback, ruck reach, wrestle, tackle hold, sling plant, mark retreat,
set-shot run-up, slide dive, bump dash, smother dive, intercept step, lunge
dash, stand-the-mark), each writing `velocity` directly. Physics owns a body
only while it's down (`PlayerRagdoll` FALLING / GETTING_UP) or its trunk is
being knocked (REACTING).

**F2. Ten contact paths, one shape.** Every contact becomes a scalar `b`
from `TackleBalance` and then goes down its own path with its own
constants: `take_knock` / `_knock_on_physics`, `_shoulder_push`,
`_step_wrestle`, `_hold_up` / `_stand_ragdoll`, `_bump_miss_stumble`,
`pack_knock` / `pack_jostle` / `pack_ragdoll`, `_ruck_jostle`,
`receive_bump`, `receive_fend` / `_fended_off`, plus `TackleWrap`'s servo
grip. `_step_wrestle` is the clearest case: a hand-built two-point-mass
integrator on the capsules (common velocity, drives, a 0.3 s settle) that
imitates what two motor-controlled bodies would do on their own, then
pushes the result onto the trunks. There is no shared "force on a body at a
point for a time" interface, so nothing can be reused or compared.

**F3. The legs never respond, and the balance assist is a cheat.**
- Partial ragdolls (knocks) leave the hips and legs on the animation
  (`PhysicsRagdoll._step_partial`). Nobody steps to recover a knock.
- The full ragdoll's `_apply_balance` is declared a cheat in its own header:
  it turns the whole body as one rigid piece about the feet's midpoint and
  adds vertical weight support. It has no ground-reaction limit, so the
  only limit on what a standing ragdoll can resist is a give-up angle that
  grows with `strength`. A body can't be overpowered by a heavier, faster
  tackler *because of friction or foot placement*, only because `b` is
  larger.
- Feet are single rounded capsules (`BODIES`, shape `foot`), so there's no
  ankle torque or centre-of-pressure to work with. That's why the cheat exists.
- No per-leg foot IK: the foot clamp lifts the whole rig. Turning on the
  spot spins the body at 720°/s over an idle pose with sliding feet (slip
  1.5 m/s, both builds, audit 2026-11-09). Foot sliding and "can't step" are
  the same missing primitive.

**F4. The outcome is decided before the physics runs.** `TackleBalance`
evaluates a logistic on closing speed, angle and mass, compares `p_break`
with a threshold, and the ragdoll is then dressed to match (strength =
1 - b). That is deterministic and RULES_REFERENCE §3-compliant, and it is
the right call for a first version. But it means better physics can't change
a single outcome, and the formula and the body can disagree (a "stand" whose
ragdoll nearly falls). "As the physics improves the mechanics improve" is
only true if the formula is derived from, or at least checked against, what
the body does.

**F5. Strength is one scalar.** Stamina becomes `stamina_tone()` /
`stamina_strength()`, a contact becomes `1 - b`, and that's all the body
knows about itself. Mass reaches the ragdoll as a scale and the formula as a
ratio. Nothing like leg strength, foot spacing, stance or reaction time is
data, so two players can't tackle differently for physical reasons.

**F6. The hand-offs have artefacts that local patches haven't fixed.**
Every body starts at the player's velocity, so a swinging leg stops dead
(audit "What's left" 3). Ground impact overshoots joint limits by 10-45°.
3 of 256 Build 7 falls tear an elbow. A whipping body drags its trunk
(tried 2026-12-07, dropped). Stand and stumble ragdolls hand back upright
(tried 2026-12-08, dropped, hold rows got worse). The first two are the
60 Hz tick and the missing body model; the last two are what a body without
a balance controller looks like.

**F7. The tick is 60 Hz.** Project default (`project.godot` has no override).
The lab measured that 120 Hz roughly halves landing penetration, and
Jolt's 6DOF swing limits come apart past ~75° (LESSONS), which caps how far
a hip or spine can be asked to bend. A faster tick is a project-wide cost. W1's distance LOD (p95 16-19 ms in a
scripted run) bought some headroom, not necessarily 2×. This is a decision
that needs numbers, and the numbers need the tool in F9 (see "Fidelity" in
the plan).

**F8. The ball launches from the animated pose.** `PlayerAnimation` moves
`BallHold` to where the hands are each frame, and `BootPoint` is a point
placed to match the kick clip's contact; kicks and handballs launch from
them. It's documented and works with clips. With a body
that moves its limbs by motors, the boot and the hands will be where
physics puts them, so ball contact should eventually read the body, not a
clip's marker. Not blocking; flag it so it isn't a surprise in Phase 5.

**F9. The tools can't answer the question you're asking.**

| | Animation Viewer | Ragdoll Lab | Headless checks (`tackle_sweep`, `contact_sweep`, `anim_audit`, `jump_probe`, ...) |
|---|---|---|---|
| Subject | real `PlayerController`s | bare 6thbuild rig | real players |
| Contest setup | 5 contests + mark delivery, fixed stage | PUSH / THROW / TACKLE (formula only) | each builds its own floor, players, brains |
| Force you control | approach angle, speeds, staminas | bone, N·s, bearing, muscle | per-script constants |
| Doesn't cover | masses, strength, push on a standing body, wrap in the lab | the real controller, `TackleWrap`, stamina, holds, Build 7/8 skin (hard-coded `6thbuild`) | looking at it |
| Output | one end-of-event text readout | 4 metrics + a text card | a printed table per script |

Gaps common to all of them:
- no pause, single-step, slow motion, scrub or replay;
- no overlays: centre of mass, support polygon, foot contacts, contact
  force arrows, motor saturation, limb velocity;
- no time series and no machine-readable output, so a regression is read by
  eye off a console table, and baselines are prose in a header;
- scenarios are code, not data (`CONTEST_RUN_IN`, `PACK_*`, a separate
  floor-and-players setup in every check scene, each with its own same-frame
  construction race workaround);
- the viewer is one 2,159-line script: three tabs (locomotion, actions,
  contests with sequences and mark delivery) plus free move.

**F10. Verification is manual and partly fragile.** There's no CI. The
sweeps are deterministic, but `contact_sweep`'s `hold` rows move with object
instance IDs (LESSONS 2026-12-08), and running all 45 cases at once overflows
the message queue, so "this change is neutral" takes a seed hack and a
second checkout.

## 3. Target: a body stack

One path from intent to pixels, with one tap for telemetry. Each box has one
job and a data file or a Tuning block, no more.

```mermaid
flowchart TD
    Brain["Brain (Human / AI / Drill)<br/>BodyIntent: wish velocity, facing, posture"] --> Ctl
    Mech["Mechanics (tackle, bump, mark, ruck, fend)<br/>ContactEvent: bone, point, N·s, duration, source"] --> Body
    subgraph Body["Body (one per player)"]
        Ctl["MotorController<br/>balance estimate: COM, capture point, support polygon, margin<br/>strategies: ground reaction · trunk · step · brace"]
        Phys["Jolt bodies and joints<br/>PROXY capsule · ACTIVE legs+trunk · DOWN ragdoll"]
        Ctl --> Phys
    end
    Profile["BodyProfile (data)<br/>masses, limits, foot shape, strength, gains"] --> Body
    Anim["AnimationTree<br/>target pose only"] --> Ctl
    Phys --> Pose["Skeleton pose write (influence blend)"]
    Phys --> State["BodyState (read by gameplay)<br/>is_down, hips height, margin, time off feet"]
    Phys -.-> Tel["BodyTelemetry (ring buffer)"]
    Mech -.-> Tel
    Tel --> Tools["Body Lab overlays and plots · sweeps · JSON baselines"]
```

The rules that follow from the principles:
- **Mechanics only ever push**, through `ContactEvent`. They never write a
  body's velocity or pose. `TackleBalance` keeps its job (it turns a contact
  into a push) and gains a second one (a fast predictor, see Phase 4).
- **Gameplay reads `BodyState`**, never the pose. Held / broke / down come
  from the body (hips height, margin, time off the feet) or the formula,
  decided in Phase 4.
- **Three tiers, one controller.** PROXY (capsule + clip) is the cheap
  default for all 36. ACTIVE simulates legs and trunk with the motor
  controller when a contact or a close opponent warrants it, and the capsule
  follows the hips the way it already does for a fall. DOWN is today's
  ragdoll at low strength. Strength is continuous, not a mode, and promotion
  follows contact energy and proximity (same gating idea as idle life's
  3 m rule), so the cost stays where the contact is.
- **Motor control is the textbook set**, built honest: a balance estimate
  (centre of mass plus its velocity over the pendulum frequency, against the
  support polygon from the foot contacts), then in order of cost an *ankle /
  ground-reaction* strategy bounded by μN and the foot's length, a *trunk*
  strategy with limited hip torque, a *step* strategy that places the swing
  foot from the centre-of-mass offset and velocity (SIMBICON-style, three
  gains), and the *brace* reflexes that already exist (head, arms). A real
  tackle then overpowers a body because friction and torque ran out, and a
  heavier, faster, fresher tackler does it more often because the numbers
  say so.

## 4. Plan

Six phases, each shippable on its own and gated by a measurement. Phases
0-1 are dev-only and change no gameplay, so they add nothing to the
playtest queue. From Phase 2 each change ships behind a Tuning switch with
one line in `PLAYTEST_CHECKLIST.md`, and `tackle_sweep` / `contact_sweep`
are the regression tables.

### Status (2026-12-08)

Phases 0 and 1 are built and pushed on `update`; the Viewer's CONTESTS and the
Ragdoll Lab stay until you have played the Body Lab (decision 3).

2026-12-17: Phase 2 started on Build 9 only (section 13): muscles behind the
motors, a balance bounded by the feet and muscles, and a knock that turns into
a stagger when the legs can't take it. Push ladder baseline in, unplayed. Recovery steps on the knock (section 14), unplayed.

- **Phase 0, exit met.** `data/scenarios/*.json` (`tackle_sweep.json`, the 21
  cases; `pokes.json`, 8 pushes) go through `scripts/dev/body_lab/`
  (`Scenario`, `ScenarioRunner`, `BodyTelemetry`, `ScenarioReport`) and
  `scenes/dev/scenario_batch.tscn`. On Build 6 it reproduces `tackle_sweep`'s
  21 rows and its SUMMARY **byte for byte**. Baselines are in
  `docs/baselines/`; `--compare` exits 1 on a changed outcome or a number past
  the set's tolerance. Not done: `contact_sweep`'s cases (its rows depend on
  instance IDs, so it stays the knock regression for now) and per-joint error
  and motor saturation channels (they need the ragdoll's own state each tick).
- **Phase 1, built, not yet played.** `scenes/dev/body_lab.tscn`, from the
  viewer's BODY LAB button: scenario picker and sliders generated from
  `Scenario.PARAMS`, the five events (lunge, sling, bump, miss, poke), Build
  6/7/8, pause and exact single-tick step (`.`), review back through recorded
  ticks with the real skin put back (`,`, or click the plots), 0.1x / 0.25x,
  60 / 120 / 240 Hz, overlays for the centre of mass, extrapolated centre of
  mass, support polygon and margin, limb velocities and a segment frame, a
  plot strip (margin, lean, hips, spin) with a pinned grey reference run, and
  JSON export. `body_lab_check.tscn` checks the transport headless (step is
  one tick at 60 and 240 Hz, "stop before contact" stops on the frame before
  the hit, review leaves the run alone, every event on every build runs).
  Not done: joint-limit heat and motor saturation overlays, a click-to-poke
  tool (the POKE scenario and its sliders instead), the bare-rig mode, and an
  A/B side by side (a pinned trace replaces it).
- **First 60 vs 240 Hz table** (`scenario_batch -- --hz=240 --compare`, the
  same 21 cases): carriers down 13 of 20 (17 at 60 Hz), tacklers 8 of 12 (10);
  worst joint overshoot 11° / 9° (38° / 42°); worst `hip_back` 40° / 37° (60° /
  54°); and one *outcome* flips, the head-on even-pace Lunge, fall -> stand.
  So the 60 Hz tick shapes what the sweeps measured. **Why, from reading the
  code (not measured):** four numbers are a share of a gap closed *per tick*,
  not per second: `MOTOR_GAIN` 0.7 and `UPRIGHT_GAIN` 0.35 in `PhysicsRagdoll`,
  `TACKLE_WRAP_GAIN` 0.5, and `TACKLE_RAGDOLL_BUILD_FRAMES` 2 (a frame count).
  At 240 Hz each closes its gap four times as often a second, so the body is
  stiffer, which fits the smaller joint overshoots. So the table says more
  about those gains than about the solver. **Closed 2026-12-08:** I stopped
  here on your call that running at other rates isn't relevant. The game stays
  at 60 Hz; `--hz` and the lab's rate buttons stay as tools, uncompensated.
  If it ever matters, rescale the four (`1 - (1 - g)^(60/hz)`, and frames by
  hz/60), leave 60 Hz untouched, and rerun the table.
- Observation, found while building it: a running body's margin of stability
  is negative by nature (the extrapolated centre is ~3 m ahead of the feet and
  the next step catches it), so the margin reads as stability only for a
  standing or slow body; for a runner, read its change at the contact.

### Phase 0. A scenario and telemetry spine (dev-only)

- `Scenario` data (JSON in `data/scenarios/`, `.gdignore`d like `data/ml`):
  actors (model, mass, height, stamina, strength, position, velocity,
  facing, brain), one event (tackle, bump, mark delivery, shoulder run,
  poke), duration, seed. The viewer's `CONTEST_RUN_IN` and `PACK_*` and the
  sweeps' case lists become scenario files.
- `ScenarioRunner`: builds the floor, warms the player constructor (the
  same-frame race lives in one place), spawns through the real
  `PlayerController`, fires the event through the real resolvers, steps at a
  fixed tick, returns telemetry. A `--seed` switch for idle life, so the
  LESSONS hack is a flag.
- `BodyTelemetry`: one record per physics tick per body: position,
  velocity, centre of mass, **capture point and support polygon from foot
  contacts, margin**, trunk lean, hips height, foot slip, per-joint error
  and motor saturation, peak spin; plus one record per `ContactEvent`.
  Observation only: the margin starts as a number you can look at before any
  controller uses it.
- JSON out, JSON baselines in `docs/baselines/`, and a compare mode that
  exits non-zero past a tolerance.
- **Exit:** `tackle_sweep`'s SUMMARY reproduces from telemetry (today's
  line above), then `contact_sweep` rows; the old scripts stay until it does.

### Phase 1. One Body Lab (replaces the Viewer's CONTESTS and the Ragdoll Lab)

Minimal, high fidelity: one scene, one panel, one transport bar.
- **Source:** scenario picker plus sliders generated from the scenario's
  parameters (mass, speed, bearing, stamina, strength, push N·s and
  duration, which bone). A "poke" tool for free-move: click a body part to
  fire a `ContactEvent` at the player you're driving.
- **Subject:** bare rig for fast skin/limit checks, real `PlayerController`
  for everything else, from the same scenario. A model picker (Build 6/7/8;
  they share a skeleton, so physics is identical and only the skin differs,
  per LESSONS).
- **Transport:** pause, single tick, 0.1x / 0.25x / 1x, scrub back through
  recorded body transforms (14 bodies x a tick, cheap), loop, A/B two runs
  side by side.
- **Overlays**, each a toggle: centre of mass and its ground projection,
  support polygon, capture point, margin gauge, contact force arrows,
  limb velocity vectors, joint-limit heat, motor saturation, hips height.
  Plot strip under the viewport: margin, trunk lean, hips height, peak
  spin, with event markers.
- **Fidelity:** a reference mode that runs the same scenario at 240 Hz
  (`Engine.physics_ticks_per_second` set before spawning) next to the 60 Hz
  run and prints how far they diverge. This answers F7 with data and tells
  us what the controller needs, without changing the game's tick.
- Text stays at the project's dev-tool shell (UIStyle), readable at 1080p and
  up; four metric cards and nothing else on the panel.
- **Exit:** every existing "Dev tool screens" checklist item still holds; a
  `tackle_sweep` case plays back with overlays; the 60 vs 240 Hz table exists.

### Phase 2. Honest balance

- Replace `_apply_balance`'s rigid-body turn with a ground-reaction actuator
  at the foot contacts: horizontal force clamped to μN and applied only
  while the centre of pressure stays inside the foot, plus a trunk strategy
  through the hip motors with a torque cap. `strength` scales those caps, so
  stamina and strength become physical limits.
- Foot shape: try a flat box foot with a rolled toe in the lab (the capsule
  was a stability fix; revisit with the settle and sleep assist in place).
- Ground impact: try 120 Hz and a torque cap on the elbow servo (6AG-a
  elbow tear) before anything else, using Phase 1's divergence table.
- Per-player `BodyProfile` (data) for the numbers above.
- **Exit:** a push-recovery curve (the largest N·s a standing body survives
  by bearing and by mass) lives in the baselines and changes in the
  direction physics says when mass, stance width or friction change.
  `tackle_sweep` stays within tolerance of today's table.

### Phase 3. Stepping and planted feet

- Step strategy on ACTIVE bodies: when the margin goes negative, place the
  swing foot from the centre-of-mass offset and velocity, up to two recovery
  steps, then commit to the fall with the existing brace reflexes.
- The same primitive turns on the spot (6AG-b), and per-leg planted-foot IK
  (audit item 6) gives it feet that don't slide.
- **Exit:** the Phase 2 curve rises (the body survives pushes it fell from
  before) by stepping, and planted-foot slip stays under 0.15 m/s; turning
  on the spot reads in `anim_audit` as stepping, not sliding.

### Phase 4. One contact interface, outcome from the body

- Define `ContactEvent`. Convert the ten paths in F2 one at a time, deleting
  each one's constants as it goes: shoulder push, wrestle (becomes two bodies
  pushing, and its integrator goes), stand and stumble ragdolls, pack, ruck
  jostle, fend, bump. Wrap / hug stays as sustained `ContactEvent`s.
- Calibrate the formula against the body: batch-run angle x speed x mass x
  stamina scenarios, compare `p_break` with what the body did (carrier down,
  or margin below zero for T seconds), refit `data/ml/tackle_weights.json`
  with the ML page's GA tab. **Decision for you below** on whether gameplay
  then reads the body or the formula.
- Stamina enters outcomes physically (torque caps), which is the "stamina
  into `TackleBalance`" item without a new formula input.
- **Exit:** `contact_sweep` rows within tolerance; formula-vs-body agreement
  reported as a number in the baselines.

### Phase 5. Hand-offs and tiers

- Per-limb velocity at the hand-off (sample the last two rendered poses on
  `SceneTree.physics_frame`), upright and lean-aware hand-backs now that a
  controller exists, continuous strength with PROXY / ACTIVE / DOWN
  promotion, and the W1 profiler to hold the frame budget.
- Ball contact from physical hands and boots (F8), only once the above is
  steady.
- **Exit:** `tackle_sweep` start-spin and hand-back pop at or below Build 6's
  baseline on every build; p95 frame unchanged in a full match.

## 5. Task board review

I couldn't find the "W47 Context" board that PRE_DAY5_PLAN names: it isn't in
the repo or in your artifacts. This is built from the open lists in
PRE_DAY5_PLAN, ANIMATION_RAGDOLL_AUDIT, MECHANICS_AUDIT and the checklist.
Paste the board if it has newer items.

**Folded into the plan above (do them there, not as patches):**

| Open item | Where |
|---|---|
| Impact overshoot, 120 Hz physics | Phase 1 measures, Phase 2 decides |
| 6AG-a elbow tear (3 of 256 Build 7 falls) | Phase 2 |
| Speed curve's corner at top speed (W4) | Phase 2 (acceleration limited by friction and leg force instead of a hard cap) |
| 6AG-b turning on the spot; per-leg foot IK | Phase 3 |
| Stamina into outcomes | Phase 4 |
| Shoulder push, wrestle, hands on a wall (6Q, `ArmIK` exists) | Phase 4 |
| Limb velocity at hand-off; stand and stumble hand back upright | Phase 5 |
| Trunk follow carrying yaw rate (tried, dropped) | Don't retry as a patch; a controller replaces the follow |
| Re-bake the off-balance mark landing | After Phase 2: the limits may move |

**Start now, independent of the physics:**
1. **Phase 0 + 1** themselves. Dev-only, so no new playtest debt, and every
   other item needs the measurements.
2. A baseline of today's push survival, as a throwaway number before
   Phase 2 touches the balance assist (a few lines on the lab, kept in the
   baselines folder).
3. **The playtest queue.** 208 checklist items are open and none ticked
   (114 on 2026-11-18). Several are the kind that change what the physics
   work needs to preserve: tackles that break, the held-up wrestle,
   contested-mark packs, the knock size ("tone and push are first guesses").
   If you can play even the "Contact on the motor ragdoll" and "held-up
   wrestle" sections before Phase 2, the plan keeps what you liked.

**Leave alone for now:** the X steal call (your decision, per the 2026-11-18
notes), stadium venues (6E), on-screen maths (6S), highlights work, the
A3 `PlayerController` split (do it as Phase 4 removes the ten contact paths:
it becomes much smaller to split).

## 6. Decisions that are yours

1. **Who decides "held" or "broke"?** (a) The formula, as now: simple,
   tunable, but physics improvements won't change outcomes. (b) The body:
   physically honest, but chaotic and harder to tune. **Recommended:** (c)
   the body decides, the formula is calibrated against it and kept as the
   AI's predictor and a regression target, with a Tuning switch to flip
   back. RULES_REFERENCE §3 holds either way (no roll): a run repeats from
   the same start, though not bit for bit across code changes (LESSONS), so
   the sweeps compare within a tolerance, not exactly.
2. **120 Hz.** Closed 2026-12-08: not pursued, the game stays at 60 Hz (see
   the Status block's 60 vs 240 Hz note for what would have to change).
3. **Merge the Viewer's CONTESTS and the Ragdoll Lab** into one Body Lab,
   keeping LOCOMOTION, ACTIONS, SEQUENCES and MARK DELIVERY where they are
   for now? (Recommended: yes. Mark delivery is its own large thing and can
   be ported last.)
4. **ACTIVE tier near contact only**, not all 36 bodies physical all the
   time. (Recommended: yes; the frame is CPU-bound.)

## How to re-check

- Scenarios and baselines (replaces the tackle sweep once you have played
  the lab): `godot --headless --path . res://scenes/dev/scenario_batch.tscn --fixed-fps 60 --quit-after 900 -- --compare`
  (`--set=res://data/scenarios/pokes.json`, `--model=7thbuild`, `--hz=240`,
  `--write-baseline`, `--out=`, `--trace=`; see the script header).
- Body Lab transport: `scenes/dev/body_lab_check.tscn`, with and without
  `--fixed-fps 60` (`--quit-after 6000`).
- Tackles: `godot --headless --path . res://scenes/dev/tackle_sweep.tscn --fixed-fps 60 --quit-after 700`
  (today's output is the SUMMARY line at the top of this file).
- Knocks: `scenes/dev/contact_sweep.tscn`, in chunks (`-- --cases=...`), per LESSONS.
- Animation: `scenes/dev/anim_audit.tscn`.

## 7. Animation and motor audit, Part 1 and the first fix (2026-12-11)

Scope: player model, animation, locomotion feel, ragdoll hand-off. Build 8 is
the default; every number is from `scenes/dev/anim_audit.tscn --model=8thbuild`
(`--trace` prints planted-foot frames and any one-frame jump over 9 rad/s with
the planter's state) unless stated. **Part 1 is partial:** locomotion is
measured in full; the action, contest and ragdoll rows are the clip numbers the
audit already prints, not re-measured this session. What is not yet measured is
listed under "Not done".

### State table (what was measured, what it says)

| Pose / transition | Evidence | Verdict |
|---|---|---|
| Idle | clip peak 0.1 rad/s | fine |
| Walk | slip 0.33 m/s, 14% of planted frames over 0.5 | ok; fixed to 0.11 |
| Jog | slip 0.75, 55% over 0.5 | skates; fixed to 0.29 |
| Sprint | slip 1.24, p90 3.99 | skates; 0.81 now (touchdown frames remain, see below) |
| Start / stop | slip 0.45, pop 13.9 | ok; 0.29 |
| Cut 90 / 180 | slip 1.20 / 2.20 | worst locomotion row; 0.73 / 1.63 |
| Turn on the spot (pivot, 110 deg at 720 deg/s) | slip mean 0.44, p90 3.93, feet ride round with the body | no turn-in-place existed; slip 0.09, p90 0.02 now |
| Backpedal / strafe | clips peak 3.2 / 2.8 rad/s | smooth, not changed |
| Kick, handball, bounce | peaks 21.6 / 18.1 / 10.9 rad/s | within a fast swing, not changed |
| Leaping mark | `mark_aggressive` arm 39.6 rad/s at 0.07 s | as authored, not changed |
| Smother flinch | `smothered` 29.3 rad/s at 0.04 s | not changed |
| Tackled / knocked clips | `tackled` feet 38.4 rad/s | not changed (Part 2c) |
| Get-ups | peaks 14.9 / 14.1 rad/s, out-pose 0 deg | clean |
| Tackle ragdolls, Build 6 | worst spin 82 / 47, joint overshoot 38 / 42 deg | baseline kept |
| **Tackle ragdolls, Build 8** (new finding) | worst spin **108 / 118**, joint overshoot **94 / 35 deg**, hip_back 46 / 53 | far worse than Build 6 on the spin and the carrier's joint; Part 2c target (needs the limb-velocity hand-off) |

Foot-slip cause, measured: in a jog a foot is within 15 mm of the turf for
only 3-4 frames a stride, and slip there is the difference between the body's
speed and the clip's authored stance sweep; the foot clamp only lifts the rig.

### Fixed: `FootPlanter` (scripts/player/foot_planter.gd, `Tuning.FOOT_PLANT_*`)

Per-leg two-bone IK after the mix, on Builds 7 and 8 only (Build 6's baseline
is untouched by construction, and `scenario_batch -- --compare` still prints
`21 scenarios match ... (0 notes)`). Moving: the sole point that is down is
held at its touchdown spot (soft-saturating pull, ramped on and off).
Standing: both feet hold their spot while the body turns, past 38 deg one
foot steps (lift arc), then the other.

| Move (slip mean m/s, before -> after) | |
|---|---|
| walk 0.33 -> 0.11, jog 0.75 -> 0.29, sprint 1.24 -> 0.81 | |
| weave 0.82 -> 0.27, start_stop 0.45 -> 0.29, cut90 1.20 -> 0.73, cut180 2.20 -> 1.63 | |
| pivot 0.44 -> 0.09 (p90 3.93 -> 0.02) | |
| turn_spot (a walking dab) 1.51 -> 1.21 | |

One-frame pop (rad/s): jog 6.2 -> 7.7, sprint 16.4 -> 16.4, cut180 16.7 -> 16.7,
start_stop 13.9 -> 15.7; walk and weave read 11.5-12 in a full run against 4.5
and 6.1 but 5.1 when the walk is run alone (the pop is a start-from-idle phase
that depends on the object's idle-life seed). turn_spot rises 2.0 -> 19.8: that
is the thighs counter-rotating against a body that begins to turn at 720
deg/s, measured in the body's frame; it is the price of a held foot.
Cost: 30 jogging players, 0.85 ms per frame (28 us a player, 5.0 -> 5.8 ms
process); AI players past 28 m from the camera skip it (`FOOT_PLANT_MAX_DISTANCE`),
so a match pays for the dozen near ones. Checks: `scenario_batch -- --compare`
Build 6 matches; Build 8 identical with the planter on or off (tackles hand
off from the ragdoll, not the planter); `contact_sweep` chunks 0-17 are
identical to a clean tree with the idle-life seed pinned (LESSONS 2026-12-08).
Looked at: a windowed 30 fps render of a standing 100-degree pivot, planter on
vs off (feet hold, one steps, then the other; no tearing or T-pose); the
oblique camera cropped the off player, so the side-by-side was not judged.

### Tried and dropped (this fix)
- **Lock on the ankle's height** (clearance + 25 mm): the ankle is only that
  low for ~1 frame; the pull never exceeded 3 cm. Lock the lowest sole point.
- **Lock the lowest sole point without carrying it across a roll** (heel to
  toe): the pull jumped 0.32 m in one frame (a 19 m/s "slip"). Carry the lock.
- **Hard reach clamp on the target**, and a **height fade** on release: both
  made the leg snap (thigh jerk 20-26 rad/s) because a leg near full stretch
  swings its knee as the square root of the slack. A soft stretch limit in the
  solver (`LEG_STRETCH`) fixed it.
- **Linear engage/release ramps and a frozen pull after release**: the thigh
  popped when the pull stopped following the contact. Keep following the old
  spot while the weight fades; smoothstep the weight.
- **Taking the stance while the legs are still settling to idle**: a 0.2 m
  pull on the stance. The stance now waits for the blend to reach idle.

### Not done (stated plainly)
Parts 2b (stride/start-stop polish, the speed-curve taper), 2c (limb velocity
at the hand-off, ground-impact overshoot, hand-back pop), 2d (ragdoll cost
before/after) and the re-measure of every action and contest row are still
open. The sprint's touchdown frames still show ~4 m/s slip: the clip lands its
foot faster than the ground, which needs a late-swing ground-speed match, not a
lock. The Build 8 ragdoll worst-case numbers above are the first target.

### 7b. Ragdoll hand-off on Builds 7 and 8 (2026-12-11)

Cause found for the Build 8 tackle numbers: the skeleton's rest is identical on
all three builds, so the bodies are too; the difference is the animated pose the
ragdoll starts from. Sampled on a bare rig (elbow bend about the hinge axis, and
how far the forearm sits off that axis), Build 8's `run_fwd` / `run_fwd_l/r`
hold the elbow at **68-128 deg against a 120 deg stop and up to 29 deg off the
axis**, `jog_fwd` 75-106 and 15 off; Build 6's gaits sit at 59-63 and 3 off. A
tackle at a sprint therefore started with a forearm the joint snapped back in a
tick. Two changes, both Builds 7 and 8 only and switchable in `Tuning`
(`RAGDOLL_HINGE_FIT*`, `RAGDOLL_LIMB_HANDOFF*`):

1. `PhysicsRagdoll.fit_hinges_to_limits`: before the bodies take the pose over,
   each elbow and knee is re-posed as the parent's frame times a pure turn about
   the hinge axis, clamped 4 deg inside its limits (worst correction ~23 deg on
   a sprint's elbows, ~12 on the rest).
2. `PlayerAnimation.limb_motion` + `PhysicsRagdoll.apply_limb_motion`: while an
   opponent is within 7 m the final pose's bone origins and orientations are
   sampled each frame; at the hand-off every body starts at the tackle velocity
   plus its limb's velocity relative to the hips, with its own spin (capped 20
   rad/s and 4 m/s). Before, all 14 bodies started at one velocity with no spin,
   so a swinging leg or arm stopped dead (F6).

`scenario_batch -- --model=8thbuild`, 21 scenarios (Build 6 still matches its
baseline, `COMPARE: 21 scenarios match ... (0 notes)`):

| Build 8, worst of 21 | before | hinge fit | + limb velocity (shipped) |
|---|---|---|---|
| carrier spin / tackler spin (rad/s) | 108.0 / 117.9 | 93.6 / 76.3 | **70.2 / 50.7** |
| carrier / tackler joint overshoot (deg) | 93.8 / 35.1 | 75.7 / 20.9 | **27.1 / 27.9** |
| carrier / tackler hip_back (deg) | 45.5 / 52.7 | 48.2 / 54.8 | 42.9 / 46.2 |
| start spin, carrier / tackler (rad/s) | 17.5 / 18.0 | 20.1 / 18.3 | 25.7 / 18.6 |
| tacklers down (of 12) | 10 | 11 | 11 |

Rows that moved: one tackler (standing lunge from 90 deg, wrap) now ends down
instead of up; several bodies lie face up where they lay face down (landings are
chaotic). The carriers' start spin rises because the limbs now really swing at
the hand-off: that is the intended carry, not a regression. A new Build 8
baseline is `docs/baselines/tackle_sweep_8thbuild.json` (deterministic: compare
matches). Build 7 gives 33.1 / 28.3 joint overshoot, 70.2 / 50.7 spin. The
`contact_sweep` rows (0-17, idle-life seed pinned) are identical to the tree
before this change.

What is left on the elbow: the standing wrap lunge from 90 deg still shows a
carrier elbow at -101 deg (hyperextended) during the fall: that is TackleWrap's
arm aim, not the hand-off.

**Tried and dropped:** limb velocity on the legs and trunk only (arms left at
rest): worst spin went to 181 / 152 rad/s, because arms starting still against
a spinning trunk fight the joints. Shares of 0.3-0.8 and spin caps of 5-14
rad/s: no better than the full carry and noisier (every setting reshuffles the
landings, and a worst-of-21 table moves 20 rad/s between runs of nearly equal
settings, so read these rows as a band, not a trend).

**Still open:** the ground-impact overshoot, the stand/stumble hand-back pop and
the elbow tear are not touched; the ragdoll cost (2d) and the stride and
speed-curve polish (2b) are not started.

### 7c. Ragdoll cost (2026-12-11, measured, nothing changed)

Headless, 16 Build 8 players standing in one scene (no brain input), N of them
hit at once with `_begin_ragdoll`; wall time per 60 Hz physics frame, averaged
over 0.5 s slots (this machine; the 16-player baseline is 3.7 ms/frame):

| down at once | build frame (first hit only) | falling, ~1.5 s | lying/asleep | after the get-up |
|---|---|---|---|---|
| 1 | max 5.3 ms (about +1.3) | not visible | not visible | baseline |
| 8 | max 12 ms | avg 4.9 | avg 3.9 (+0.1-0.2) | baseline |
| 16 | max 19 ms | avg 5.6-5.9 (+1.9, ~8 us per body) | avg 4.1-4.3 | +0.4 (see below) |

A match has two to four players down at once, so the fall costs under +0.5 ms for
about a second and a half, then the settle/sleep logic (SETTLE_*, SLEEP_*) takes
a lying body to near zero. The one-off build (about 1.3 ms per player, once per
player per match) is the only spike; spread over a match it is not a hitch.
The +0.4 ms that stays after all 16 have got up is not the ragdoll: freeing the
simulator node, disabling the bodies and zeroing their collision layers each move
it by under 0.1 ms (inside the noise); it follows the players' own animation
state after a get-up, not physics.

**Tried and dropped:** `jolt_physics_3d/simulation/velocity_steps` 10 -> 5: no
change to the fall cost (5.5 vs 5.6 ms) and the Build 8 sweep was identical, so
it is not worth carrying a project setting that every other body would share.
Pre-building ragdolls in idle frames would remove the first-hit build and its
PENDING wait, but moves the cost to every player and changes when a first tackle
lands, so it was left alone. No code change for 2d: the measured cost does not
justify one.

### 7d. Top-speed corner (2026-12-11, `Tuning.ACCEL_TAPER_*`)

Speeding up held a flat 10.5 m/s^2 to the target and then dropped to zero in one
tick, so speed against time had a corner at top speed. Over the last 1.2 m/s of
a speed-up the acceleration now eases off with the gap left (floored at 30 % so
it still arrives); ground, forward runs only, not braking, backpedal or a leap.
Arithmetic on the speed curve (0 -> 8.4 m/s): 0.80 s -> 0.93 s to top speed,
about 0.1 m behind a straight-ramp player once both are there. `anim_audit`
Build 8 (sprint slip mean 0.81 -> 0.76, p90 3.98 -> 3.57 m/s; jog and start_stop
within noise; no pop row worse). Unplaytested feel guess: sprint starts should
feel the same, only the arrival at top speed softer.

The scenario batch and `contact_sweep` start players from rest and make contact
inside the ramp, so with the taper on 52 rows moved on each baseline (chaotic
landings from a speed 0.05 m/s apart). They set `PlayerController.accel_taper_off`
so they measure contacts, not the ramp: both baselines match unchanged (21 / 0
notes) and `contact_sweep` rows 0-17 are identical. The taper is live in play.

**Not done in 2b:** stride length matched to speed and the lean into turns were
not changed (the audit rows above show no pop or slip there worth a new risk);
the sprint touchdown slip (~4 m/s p90) needs a late-swing ground-speed match
that was not attempted.

### 7e. Backpedal: feet too far in front (2026-12-12, regression from 7)

Playtest: Build 8's backpedal looked like leaning back with the feet well ahead
of the body. Measured (`anim_audit` `backpedal`, body facing forward, stick back,
foot origin ahead of the hips): Build 6 -0.11..+0.12 m, the bare `run_back` clip
-0.20..+0.22, **Build 8 with the foot planter +0.20..+0.41 m, both feet in front
all the time** (with the planter off: -0.11..+0.12). Cause: the body goes back
faster (3 m/s) than `run_back`'s feet (authored 1.14 m/s), so a held foot stays
on the turf while the hips slide away from it. Trunk pitch was never the
problem (+4.5 deg forward on both builds); it looked like a lean because the
feet were ahead of the hips. Fix: the planter is not live while the blend is
going backwards (`_blend.y < -|x|`). Feet now +-0.11 m, as Build 6.

Baseline: Build 8 `sling_run_000 t.obs.margin_neg_s` 4.5 -> 0.72 (an observation,
no outcome moved); `tackle_sweep_8thbuild.json` rewritten. Build 6 unchanged.
Still open and old: `run_back` skates (slip mean 3.7 m/s on both builds), because
a 1.14 m/s shuffle is played at most 1.3x against a 3 m/s body; the fix is a
faster-stepping clip, not a planter.

## 8. Audit of the changes, how the builds look, and the get-up pop (2026-12-12)

Asked for: audit the changes, review how the player model and the builds hold up
in different situations and positions, grade how it looks. Method: the code
review of commits `ec8e344`..`5ccc1bf`; the headless `anim_audit` tables (slip,
pop, pose rows) and a new transition audit (every action entered from idle, jog
and sprint on Builds 6, 7 and 8: fastest bone per frame, distance from the bind
pose, hips jump); and stills rendered from the game viewport itself (a scratch
scene, windowed, nothing else on screen) for 10 locomotion cases x 2 views, 17
action clips x 2 views, 29 clips at their most extreme frame, the three builds
from five angles, and seven real ragdoll tackles frame by frame. Stills cannot
judge smoothness; that comes from the numbers.

### 8a. Defects found in my own earlier work (all fixed)

| Defect | Evidence | Fix |
|---|---|---|
| Foot planter kept its world-space lock through a teleport (a stoppage moving the player) | Idle player moved 20 m: feet stayed 1 m sideways at waist height (h 1.05 m), for good | `MAX_HOLD_DISTANCE` 0.7 m (longest real hold is 0.35 m): past it the planter resets. Feet +-0.16 m, h 0.08 m after |
| Planter live on a diagonal backpedal (7e only caught the straight one) | `back_diag` feet +0.11..+0.22 m ahead of the hips | off while `is_backpedaling()` or moving backwards (`_going_back`, hysteresis -0.5/-0.2 m/s along the facing): -0.06..+0.06 m |
| `anim_audit` "ankle moved" row was never filled | always 0 | filled: mean 0.04-0.11 m on the gaits, max 0.32 m (the reach cap; strafe sits at the cap all the time) |
| `limb_sampling_always` and `accel_taper_off` (dev flags) were never reset | a Body Lab run would leak them into a match in the same process | `_exit_tree` resets them |
| `Tuning.RAGDOLL_LIMB_HANDOFF` comment out of date | said a partial share was carried | corrected (share 1.0, all carried) |

### 8b. The get-up hand-back pop: found, measured, fixed (`Tuning.RAGDOLL_GETUP_OWN_BLEND`)

The pop was on the original list and never measured, because the skeleton
poses a headless run reads are not the drawn ones (`get_bone_global_pose` is the
pose BEFORE the simulator; the drawn pose has to be read inside
`Skeleton3D.skeleton_updated`). In a windowed run it is plain:

* Cause. `_begin_getup` moves the player so the get-up clip's lying frame sits
  on the landed body. The simulator keeps a sleeping body's pose relative to the
  skeleton and only refreshes it when a body wakes, so the move carried the whole
  lying body with the player for the 0.3 s blend. The bodies themselves had not
  moved (hips node and physics server agree to 0.1 mm).
* Measured, 3 builds x 6 tackles (lunge run 0/90/180, lunge standing, bump, sling):
  at the hand-over frame the hips jumped **0.16-0.54 m in 15 of 18 runs** (the
  sling never lies down) and the whole body turned **89-178 degrees in one frame in
  6 of 18** (it flipped over); in 7 of 18 it jumped again two frames later
  (presumably a body waking and the simulator re-publishing its pose). 16 frames
  past the hand-over had a bone moving > 40 degrees per frame.
  Build 6 does it too, so it is not from the hinge fit or the limb hand-off.
* Fix. `PlayerRagdoll` records the pose that was on screen when the fall ends
  (`_snapshot_handback`: bodied bones from their bodies, the rest from the
  animation, read before the player moves), sets the simulator's influence to 0,
  and `apply_handback()` (called at the end of `PlayerAnimation._process`) blends
  every bone from it to the clip with the same smoothstep over the same
  `TACKLE_RAGDOLL_GETUP_BLEND`. Only the hips are tied to the world (re-expressed
  in the moved skeleton's frame); every other bone is parent-relative, so the body
  stays where it lay. The rotation blend keeps the way round that the first frame
  chose (`Quaternion.slerp` re-picks the short way each frame, and a limb lying
  nearly opposite the clip flipped sides in one frame: 126 degrees on Build 6).
* After, same 18 runs: hips jump <= 0.008 m, mean bone turn <= 2.0 degrees
  (fastest bone <= 9.6) in the hand-over frame, **0 frames past the hand-over
  above 40 degrees/frame** (fastest anywhere after it: 33, one thigh swinging as
  the blend fades, was 130), blend peak 4-22 degrees/frame (the clip's own speed).
  Frames at -1, 0, +1, +2, +5, +12, +26 confirm it and the get-up itself is
  unchanged. `scenario_batch --compare`
  matches on Build 6 and Build 8 (21 scenarios, 0 notes: physics untouched).
  The switch false restores the old ramp.
* A bug in my own first version of this fix, found by tracing a contact-sweep
  row and fixed. It wrote every bone's position, but only the hips' position is
  keyed by any clip (18 bones, 18 rotation tracks, 1 position track, all three
  builds), so the tree never rewrites the other 17 and the bodies' joint slack
  stayed in the skeleton for good: **8-37 mm per bone**, measured 40 frames after
  the hand-over on all six tackles on Builds 6 and 8 (an upper arm up to 3.7 cm off
  its shoulder). Now only the hips' position is written: 0.0 mm at +4, +20 and +40
  frames. The same trap waits for anything that writes a bone pose property over a
  bone the tree does not key.
* Contact sweep, 45 cases, seed pinned, switch on against off: 44 rows identical.
  `hold from 0 degrees` differs for the pushing player (spin 18.4 to 18.5 rad/s,
  pop 14.6 to 15.0, the worst frame at 0.97 s instead of 0.40 s). Traced to the
  frame: with the switch on and no pose written the whole run is bit-identical to
  the old ramp, and with the pose written the first thing to differ is the other
  player's simulated body, 0.04 mm, a frame after the get-up starts, while the
  getting-up player's bodies (asleep), capsule, ball and phases are identical. So
  the only channel is the skeleton poses other code reads during the 0.3 s (they
  are now the drawn ones), and the row is a chaotic amplification of it, not a worse
  blend. A different but equally valid outcome; I did not chase which reader.
* Tried and dropped: setting each body node's transform from the physics
  server (nothing changed); calling `PhysicalBone3D._direct_state_changed` (not
  exposed to scripts); waking the bodies for a tick (the displaced pose shows for
  exactly one frame and then jumps back: a flash instead of a 0.3 s wrong pose).
  The cache is refreshed in the physics callback, which always runs before the
  script that moves the player, so no ordering of the move can avoid a frame.

### 8c. Grades

A = reads right and measures clean. B = good with a small flaw. C = acceptable, a
visible flaw. D = wrong in some cases. F = broken. Build 8 (the default) unless
stated; Builds 6 and 7 share the skeleton, clips and poses and differ in the
numbers noted.

| Situation | Grade | Evidence |
|---|---|---|
| Idle | A- | still, arms relaxed, shoulders level; feet +-0.16 m of the hips |
| Walk | B | slip 0.09 m/s, clean cycle; the arms stay bent at the waist like hands-on-hips and look stiff beside the jog |
| Jog | A- | slip 0.32 m/s; knee drive and arm swing read as a jog |
| Sprint | A- | slip 0.76 m/s mean (p90 3.6 m/s, the touchdowns), strong lean, pumping arms; the playtest said it feels fine |
| Start from rest | B+ | first steps read; taper softens the top-speed arrival |
| Stop | B | winds down cleanly (slip 0.27); no braking plant or lean back, so it reads a little floaty |
| Cut 90 / cut 180 | B+ / B | the body twists into the turn, no tearing; slip 0.75 / 1.73 m/s |
| Turn on the spot | C+ | stepping turn, but slip is still 1.46 m/s |
| Pivot | A- | slip 0.09 m/s |
| Backpedal | B- | after 7e and 8a feet within +-0.11 m of the hips and upright; the clip still skates at 3.7 m/s (a 1.14 m/s shuffle on a 3 m/s body) |
| Strafe | C+ | skates 3.2-3.8 m/s with the planter on or off; same cause |
| Kick, hit-out | A- | full swing and follow-through, nothing pops |
| Mark: safe, running | B+ | reads; hands arrive together |
| Mark: aggressive | A- | real leap, overhead reach; the sharpest entry in the set (49 deg/frame as the arms snap up, still nowhere near the bind pose) |
| Handball, bounce, misses | B | correct and compact, a little stiff |
| Tackle grab / held / takedown | B / B / B+ | arms-forward holds, the kneel reads |
| Sling, smother, smother dive | B / B / A- | sling folds over the carrier; the dive is the most committed pose |
| Knocked back, tackled (canned falls) | B+ / B | fall and rise read; `tackled` exit is the fastest foot (40 deg/frame) |
| Ragdoll tackle: contact and fall | B+ | bodies tangle believably; worst joint overshoot 27 degrees (ankles on landing) |
| Ragdoll tackle: get-up | D -> B+ | the pop above; now continuous |
| Transitions, all 51 x 3 builds | A | no T-pose flash (never nearer than 145 degrees to the bind pose), hips jump <= 0.15 m (the falls' own travel); fastest entry from sprint 35 deg/frame (legs crossfading into the action stance) |
| Build 8 look | A- | sash, shoulders, calves; at close range the face reads as two dots |
| Build 7 look | B | clean proportions, no sash, plainer |
| Build 6 look | B- | boxy sleeve caps and thin legs; the baseline model, animation is the same |
| Cost | A | planter ~36 us and limb sampling ~19 us per player (36 players within 7 m: +1.8 ms worst case); ragdoll ~8 us per body; the new blend runs for 0.3 s per fall |

Overall: B+. The weakest rows are the ones that skate (strafe, backpedal, turn on
the spot): the clips' stepping is too slow for the body speed, and no planter
fixes that.

### 8d. Not verified, and left

* Smoothness and feel of anything in motion (stills and per-frame numbers only);
  the new blend's timing is the old one's, but whether it now looks right in play
  needs a look (`docs/PLAYTEST_CHECKLIST.md`).
* The REACTING phase (knocks that keep the player standing) was not rendered.
* A faster-stepping `run_back` / strafe clip (the skating): done, section 9.
  The walk's arm pose, the sprint touchdown slip, and clips for celebration,
  pick-up, stumble, stun, fend and juke (all procedural or borrowed) are still
  open.

## 9. Skating: back and side gaits (2026-12-12, `Tuning.LOCO_SIDE_GAITS`)

Asked for after section 8: fix the skating (backpedal, strafe, the shepherd's
moves, the turn on the spot if it comes with it). Builds 7 and 8 only; Build 6's
clips stay as they are, they are the tackle sweep's baseline.

### 9a. Cause

`run_back`, `strafe_l` and `strafe_r` were Build 6's clips: the planted foot sweeps
1.1 m/s under the hips. The body goes 3 m/s backpedalling and 4.2 m/s in the
shepherd stance (LT held, any direction), and the blend gave those clips only
36-50% weight at those speeds (the rest was idle), so the feet swept 0.4-0.5 m/s
under a body doing 3-4.2 and slid at the body's own speed: slip 3.2-4.0 m/s on
every back and side row, with the foot planter on or off. Raising the stride
rate cannot cover a 3.4x gap (it stops at about 1.3x, a believable cadence).

### 9b. What was built

* **Clips** (`tools/blender/author_7thbuild_gaits.py`, run on both `.blend`s,
  exported by `export_build.py`): `run_back`, `strafe_l`, `strafe_r` re-authored
  with a 2.2-3.0 m/s design sweep at the 3 steps/s the phase lock gives every
  gait, plus two NEW clips, `run_back_l` and `run_back_r` (the back diagonals,
  2.8 m/s). Compared by content, the other 26 clips and every mesh, skin, node
  and material in each `.glb` are unchanged. The model is the forward gaits' (the ball of
  each foot sweeps back at the design speed while down) with the toes' heading
  split from the travel direction (a backpedal's ankle sits behind the toe tip), a
  `slope` and a `lift` so the foot neither lands nor leaves with speed over the turf,
  and knees and thighs kept inside the ragdoll's joint stops (`--check` prints
  them). Stride as the game measures it: `run_back` 2.24, `strafe` 2.81,
  `run_back_l/r` 2.85 m/s at 3 steps/s; knee flexion 32-99 degrees.
* **Blend layout** (`PlayerAnimation._side_geometry`, `_build_blend_space`): each
  side clip sits at the blend point whose speed is its own sweep (sweep / 8.4 along
  the direction it travels), so any point inside their ring is a barycentric mix
  whose feet sweep exactly the body's speed (the weights of a clip at half its
  anchor give half its stride, as the walk and jog do). Each clip is repeated out
  to `LOCO_SIDE_HULL` (0.6) so a point past the ring is between two copies of one
  clip and not projected onto a sprint diagonal, and past the ring the clips play
  faster by how far out the point is (`_side_rate`, at most `LOCO_SIDE_MAX_RATE`
  1.5, i.e. 4.5 steps/s).
* **Planter** runs in every direction on these models (it was off backwards, 7e),
  with its reach scaled by how straight back the blend points
  (`LOCO_SIDE_BACK_PLANT` 0.3, `FootPlanter.reach_scale`), because held further a
  foot ends up in front of the body (7e).
* **Shepherd crouch** (`_crouch_on_ankles`). The old stance bends every leg by 32
  degrees on top of the clip; on the new clips, which are already crouched, that was
  a squat with 28 cm of hip bob. On these models the hips are lowered by a constant
  `LOCO_SIDE_SHEPHERD_DROP` (0.28 m) and each leg is re-solved to the clip's own
  ankle, spread outward (the planter's `_solve_leg`, new public `place_ankle`).
* **Dev tools**: `anim_audit` has the shepherd rows (`shep_*`), speed, blend, stride
  rate, backpedal-state share and hips-height columns, and `--noplant`.

### 9c. Numbers (`anim_audit`, Build 8, planter on; Build 7 within 0.05 of these)

Slip is the lowest sole point's speed while it is within 1.5 cm of the turf, so it
counts the touchdown and lift-off frames too: jog 0.32, sprint 0.76 and cut 90
0.75 m/s are what a clean gait scores, and none of those rows moved.

| Row (m/s body speed) | Slip before | Slip after |
|---|---|---|
| backpedal (3.8, the audit's row, over the game's 3.0 cap) | 3.71 | 1.44 |
| backpedal at 2.7 / 2.1 / 1.8 / 1.5 | 2.65 / 2.15 / 1.82 / 1.53 | 0.88 / 0.75 / 1.21 / 1.27 |
| strafe left / right (3.9) | 3.23 / 3.24 | 0.99 / 0.93 |
| back diagonal / back wide (3.9) | 3.76 / 3.76 | 1.16 / 1.14 |
| shepherd back (4.2) | 4.03 | 0.97 |
| shepherd left / right | 4.01 / 4.01 | 0.36 / 0.33 |
| shepherd back-left / forward-right | 3.87 / 2.56 | 0.43 / 0.76 |
| turn on the spot | 1.46 | 0.83 |
| cut 180 | 1.73 | 0.84 |

The last two are side effects (the planter is now live during the backpedal state
they pass through). Every forward row (jog, sprint, start-stop, cut 90, weave, walk,
pivot) has identical slip and pose statistics.

* The residue is the swing foot, not the stance foot. Traced on the 1.8 m/s row:
  the stance sole holds at 0.3-0.5 m/s, and the spikes are the swing foot skimming
  within 1.5 cm of the turf for about 0.1 s a step at 3 m/s. The sprint has the same
  spikes (p90 3.6). Straight back in the shepherd stance (4.2 m/s) needs a stride
  rate of 1.87 and the cap is 1.5, so that row keeps 0.97.
* Feet. The 7e fix held the feet within +-0.11 m of the hips because the clip barely
  moved them; a foot that sweeps at the body's speed travels about half a metre
  under it. Foot origin ahead of the hips, backpedal at 2.7 m/s: **-0.36 .. +0.27 m**
  (jog: -0.72 .. +0.31; strafe +0.16). Both feet are no longer in front all the time,
  but the front-most reach is bigger than 7e's. Trunk pitch is 5.5 degrees forward
  (3.7 before). `LOCO_SIDE_BACK_PLANT` trades the two (reach / slip at 2.7 m/s):
  0.3 +0.27 / 0.88, 0.15 +0.23 / 0.92, 0 +0.18 / 1.06; at 4.2 m/s straight back
  0.3 +0.23 / 0.97, 0.15 +0.18 / 1.14, 0 +0.14 / 1.41. I kept 0.3: the 4 cm either
  way is not something stills can judge, and slip is what was asked for.
* Shepherd hips height (mean, range), before -> after: back 0.73 m (2.7 cm) -> 0.79
  (2.8), left 0.75 (4.3) -> 0.71 (2.9), back-left 0.66 (3.9) -> 0.73 (2.9),
  forward-right 0.71 (11.4) -> 0.74 (13.6). The forward diagonal is made of the
  forward clips and wobbled before; it is 2 cm worse now (the strafe clip has some
  weight there), not fixed. Standing is 1.15, jog 1.07.
* Pop and counter-rotation on the new rows are the walk's and jog's: pop max 5-7 rad/s
  (jog 8.2), chest counter 10-14 degrees (jog 20).
* Stills (windowed, the game viewport only, 8 frames each from the front and the
  side): shepherd left, back, back-left, forward-right, strafe and backpedal. Low wide
  stance, arms out, hips at a steady height, feet on the turf, alternating steps, no
  floating or penetration in the close-ups. Stills do not show whether it moves well.

### 9d. Regression checks

* `scenario_batch --compare`: Build 6 21 scenarios match, 0 notes. **Build 8 moved**
  and its baseline (`tackle_sweep_8thbuild.json`) is rewritten: 35 changes beyond
  tolerance, and 17 of the 21 scenarios have some changed number. The new layout puts
  a little strafe and back weight on forward running with some sideways drift, which
  changes the pose a ragdoll is built from, and the tackle is chaotic about that pose
  (same as 8b). With the new clips but the switch off 4 scenarios move (9 changes; the
  back and strafe clips play when a body is shoved backwards before it falls); the HEAD
  clips with the switch off reproduce the old baseline exactly. `LOCO_SIDE_BACK_PLANT`
  0, `LOCO_SIDE_MAX_RATE` 1 and the old planter condition each left 34-38 changes, and
  the planter off altogether was worse (93, with a worse worst joint overshoot), so
  none of them is the cause. **No outcome changed** (carrier down 17 of 20, tackler
  down 11 of 12, as before). Worst cases: carrier spin 70.2 -> 80.8 (lunge_run_090
  carrier 38.1 -> 80.8; Build 6's own worst is 82.3), hip-back 42.9 -> 41.8, joint
  overshoot 27.1 -> 28.1; the other rows moved both ways (lunge_run_270 carrier spin
  48.7 -> 33.4, lunge_stand_090 48.7 -> 24.4, lunge_jog_b30_090 27.1 -> 35.6,
  bump_run_090 tackler 22.1 -> 29.3). That one row is worse; it is documented, not
  reverted. Build 7 has no baseline; against HEAD, 40 rows moved and one outcome
  changed (lunge_stand_090's tackler goes down: 10 -> 11).
* `contact_sweep`, 45 cases (56 rows), idle-life seed pinned, both builds: the HEAD
  clips with the switch off reproduce HEAD in 56 of 56 rows (so the harness is the
  same); the new tree differs in 34 (Build 8) and 33 (Build 7) rows, the same tree
  run twice in 0. No outcome or reaction kind changed in any case. Means over the
  rows, Build 8 before -> after: spin 20.7 -> 20.8, pop 11.8 -> 11.3, waist 0.035
  both, shift 0.106 -> 0.105; max twist 49 -> 62 (a mark row). The `mark` rows are
  chaotic about the pose, as in 8b.
* Cost: 36 players headless (crowd benchmark) 14.8 -> 15.0-15.1 ms a frame, +0.25 ms,
  almost all of it the repeated clips in the blend space (without them 14.77);
  windowed Full Game with 36 AI players, the switch on against off over three runs
  each: 8.4 / 9.4 / 9.4 ms against 9.5 / 8.8 / 8.4, i.e. inside the run-to-run noise.
* Config files (`user://*.cfg`) unchanged after the windowed runs.

### 9e. Tried and dropped

* More stride rate on the old clips: it needs 3.4x, a cadence nobody has.
* The first cut of the clips landed and left the foot at the forward gaits' 75% of
  its stance speed and skimmed the turf at lift-off, which the audit scores as slip;
  `slope` and `lift` are the fix, found by six rounds of parameter sweeps with `--check`.
* Diagonals made of `run_back` and the strafes alone: a back diagonal sat between
  them at a weight that needed a stride rate above the cap. Hence `run_back_l/r`.
* The old additive shepherd crouch on the new clips, then scaled down (0.5, 0.7, 0.9):
  the hips rose unevenly and still bobbed 11-22 cm, because the drop that follows the
  lowest foot varies with each footfall. Replaced by lowering the hips by a constant
  and solving the legs to the ankles.
* A planter that is off while going backwards (7e) is wrong for these clips: it left
  the rows at 2-3 m/s. On is right, with its reach cut.

### 9f. Not verified, and left

* Whether it plays well. Nothing in motion was seen: the stepping cadence (3.5-4.5
  steps/s at speed), whether the backpedal still reads as leaning back with the feet
  reaching out in front (the number above is the thing to look at), whether the
  shepherd's deeper crouch (hips 0.71-0.79 m) feels right, and the blend into and out
  of these clips from a jog or a stop. See `docs/PLAYTEST_CHECKLIST.md`.
* Straight-back shepherd at 4.2 m/s (0.97) is held by the rate cap; the turn on the
  spot got better as a side effect and was not worked on.
* Regrades, from the numbers and stills only, so provisional: backpedal B- -> B,
  strafe C+ -> B, turn on the spot C+ -> B-; the shepherd stance was not graded
  before and is B. Overall stays B+ until it has been played.

## 10. Coming to rest: the stop's foot snap and the stance after an action (2026-12-15, `Tuning.FOOT_PLANT_SETTLE_STEP`)

Picked as the highest-impact open item from section 8c ("Stop: B, reads a little
floaty") once it was measured on its own. Builds 7 and 8 (the planter's models);
Build 6 is untouched.

### 10a. What was wrong (measured, not guessed)

* **The stop snapped the feet.** A new `anim_audit` row, `brake` (sprint, stick
  released at 2.5 s, only 2.5-3.6 s scored), and a new `SLIP` line (slip in the
  steady window only, with the worst single frame; the `MOVE` slip covers the whole
  run, so a stop was diluted by the sprint before it). At the frame the body came to
  rest both planted soles jumped: **13.5 m/s on Build 8, 14.0 on Build 7**, i.e. up to
  0.26 m in one frame, at the end of every stop. Cause: `FootPlanter` swaps its
  moving holds for the standing stance at rest, and took that stance from the clip
  with the holds dropped, so whatever offset the moving mode was holding vanished in
  one frame. The turn on the spot did the same (13.9 / 14.3 m/s) each time a dab of
  stick ended.
* **After an action the stance was a mid-action pose.** `get_current_node()` names
  LOCOMOTION on the first frame of the crossfade out of an action clip, and the
  stance was taken right then: the feet were pinned to the sling's (or get-up's) leg
  pose for as long as the player stood. Seen in `scenario_batch` telemetry: the slung
  tackler stood on **one foot** with his balance point 14 cm outside it, for the whole
  of the remaining 4 s. Seven Build 8 tackler rows spent 4.4-4.9 s with the capture
  point outside the feet (`margin_neg_s`) while standing still.
* The brake lean was looked at too: the trunk never sits back (pitch min -0.7 degrees
  over the stop) because the -6 degree spine lean only offsets the sprint clip's own
  forward lean. Not changed here; see 10e.

### 10b. What changed (one switch, false restores all of it)

* `FootPlanter._stationary_targets`: the stance keeps each foot where the moving mode
  was holding it (clip foot plus last frame's pull), and a foot more than
  `FOOT_PLANT_SETTLE_DISTANCE` (0.07 m) off its stance spot takes a settling step
  there, the farther first, on the turning step's arc and timing. The same trigger
  steps a foot back under a standing body that has been eased off it.
* `PlayerAnimation._plant_feet`: while the tree is fading in from a non-locomotion
  state, the planter is told the body is not settled, so the stance is taken from the
  clip once the crossfade is over.
* Dev: `anim_audit` `brake` row and the `SLIP` line.

### 10c. Numbers (before -> after)

`anim_audit`, steady-window slip (mean / p90 / worst frame, m/s):

| Row | Build 8 | Build 7 |
|---|---|---|
| brake | 0.43 / 0.68 / 13.52 -> 0.29 / 0.85 / 4.24 | 0.41 / 0.62 / 14.04 -> 0.26 / 0.68 / 4.24 |
| start_stop | 0.27 / 0.51 / 13.52 -> 0.24 / 0.55 / 7.35 | 0.26 / 0.48 / 14.04 -> 0.22 / 0.51 / 5.34 |
| turn_spot | 0.90 / 2.91 / 13.92 -> 0.97 / 3.12 / 7.65 | 0.81 / 2.58 / 14.34 -> 0.78 / 2.61 / 7.51 |
| pivot | 0.09 / 0.02 / 3.98 -> 0.09 / 0.02 / 3.98 | 0.09 / 0.01 / 3.98 -> 0.11 / 0.01 / 3.98 |

* turn_spot pop max 15.8 -> 10.4 rad/s (Build 8), 20.7 -> 9.2 (Build 7). Its mean
  slip on Build 8 is up because fewer standing-still frames dilute it (feet are in the
  air for the settling steps); total planted-sole travel over the row fell 6.74 ->
  5.53 m and frames over 3 m/s 48 -> 42. The rest of that row is the old open item
  (the body spins over a moving-mode stance during the dab), not touched.
* brake p90 is up (0.68 -> 0.85): the two settling steps' lift-off and touchdown
  frames, which the audit counts as slip.
* **pivot, Build 7, mean 0.08 -> 0.11 (documented, kept):** after each 110 degree
  turn the two turning steps leave one foot over 7 cm off its spot and it takes a
  third small squaring step; its lift-off and touchdown frames are the difference.
  Worst frame and p90 unchanged; foot ahead of hips max 0.135 -> 0.18 m mid-step.
* Every other row (jog, sprint, cuts, weave, walk, backpedal, strafes, back
  diagonals, all shepherd rows) is identical on both builds.
* `scenario_batch --compare`: Build 6 21/21 match, 0 notes. Build 8: **no outcome
  or worst case changed** (summary identical), 9 telemetry drifts, all better:
  standing tacklers' `margin_neg_s` 4.4-4.9 -> 0.8-1.6 s on lunge_run_000 / 045 / 315,
  lunge_run_000_65v90, sling_jog_000, sling_run_000 / 090; carrier `slip_max` 8.68 ->
  3.03 (bump_miss_000), 9.42 -> 6.0 (sling_run_000_t06). sling_run_000's tackler
  now stands on both feet with the capture point 5 cm inside them (was one foot, 14 cm
  outside). `tackle_sweep_8thbuild.json` is rewritten for these (14 lines, all
  `obs` numbers), so `--compare` matches again; the switch false reproduces the old file.
  Inside the tolerance, four numbers went the other way: `margin_neg_s` +0.08 to
  +0.18 s (bump_miss_000 carrier 0.43 -> 0.60, lunge_run_000_100v80 tackler 0.65 ->
  0.73, sling_run_000_t06 carrier 0.42 -> 0.60 and tackler 0.85 -> 1.02): a settling
  step lifts one foot for 0.2 s, and with one foot down the capture point is more
  often outside it. Expected of a step, and small next to the 3-3.5 s gained above.

### 10d. Tried and dropped

* Keeping a held foot locked as a standing player sets off (the mirror of the stance
  fix: the moving mode re-locks on the clip's foot at touchdown and drops the held
  offset, up to 7 m/s on one sole leaving a turn). It cut turn_spot's worst frame to
  6.3 but every row that starts from a stand slid ~3 cm more over its first steps
  (jog, strafes, shepherd p90 +0.03-0.1), even gated to offsets over 2 cm. Not worth it.

### 10e. Not verified, and next

* Nothing here was seen in motion. Whether the settling step reads as a natural
  square-up or as fidgeting needs a play (checklist "Coming to rest").
* The stop still has no sit-back: trunk pitch min -0.7 degrees over the stop. The
  next player-experience item is a braking posture (lean back against the
  deceleration with the hips lowered and the last steps landing ahead of the hips),
  measured on the `brake` row's POSE line (trunk pitch min, foot ahead of hips max,
  hips height min).

## 11. Braking posture (2026-12-15, `Tuning.BRAKE_POSE`)

The item 10e named: the stop had no sit-back. Build 8 only (Build 7 was dropped from it on 2026-12-15 at the user's request; Build 6 untouched).

### 11a. What was built

`PlayerAnimation._update_brake` (physics frame, beside the drive lean) reads the
body's real loss of speed while it goes forwards in locomotion and turns it into a
0..1 amount: deceleration over `BRAKING`, times the speed the stop began at over
`SPRINT_SPEED` (a jog pulls up softer, a walk not at all), on a critically damped
spring (rise 14/s, release 7/s, about half a second to rise out of it).
`_apply_brake_pose` runs after the foot planter: hips down `BRAKE_HIPS_DROP` and
back `BRAKE_HIPS_BACK` with both legs re-solved to the planted ankles (the feet land
ahead of the body), trunk tipped back `BRAKE_LEAN_DEG` with the head taking 80% of
it out again (eyes level), upper arms forward `BRAKE_ARMS_DEG`. Purely visual. The
`anim_audit` BODY line now has `brake max`.

Guards, each found by a regression run:

* **Never on a ragdoll's pose.** The first cut flipped a Build 8 tackle outcome
  (lunge_stand_090's tackler stayed up) and took the worst spin 51 -> 94 rad/s and
  joint overshoot 28 -> 81 degrees: a contact takes several m/s in a frame, which read
  as a huge deceleration, so the posture sprang on in the frames before the ragdoll
  was built and the limb hand-off carried that motion. A loss of speed past `BRAKING`
  x 1.3 is a contact: the posture drops at once and stays off 0.5 s. Also off at once
  for a spin and for any `PlayerRagdoll` phase, the partial one included: easing it
  out over a contested mark moved the hips under a trunk on physics (contact_sweep
  waist tear 0.04 -> 0.11 m).
* **No onset kick.** A first-order ease started at full rate (10 rad/s of jerk on the
  arms in the plant frame); the spring starts from zero rate.
* **Out over an action.** A stop that runs into a kick or a mark eases the posture
  out over the clip at 20/s instead of dropping it in a frame.

### 11b. Numbers

`anim_audit` (Build 8; Build 7 the same to 0.02), switch off -> on:

| Row | trunk pitch min | foot ahead of hips max | hips height min | brake max |
|---|---|---|---|---|
| brake | -0.8 -> -8.4 deg | 0.29 -> 0.38 m | 1.04 -> 0.99 m | 0.99 |
| start_stop | -0.6 -> -8.4 | 0.30 -> 0.38 | 1.03 -> 0.99 | 0.99 |
| cut90 | 3.5 -> -1.1 | 0.28 -> 0.34 | 1.03 -> 1.01 | 0.62 |
| cut180 | 1.0 -> -5.7 | 0.31 -> 0.38 | 0.98 -> 0.93 | 0.87 |

Slip, pop and p99 are identical in every row, so the posture moves no foot and adds
no snap; every other row has `brake max` 0 (the turn on the spot 0.02, under what
is drawn) and is unchanged (Build 7 against a fresh switch-off run; Build 8's other
rows moved 0.1 degree between runs with the switch off too, from another session's
uncommitted edits). The cuts get it because a hard cut at a sprint costs speed
(`REVERSE_SPEED_SCALE`, the target speed falling with the angle off the heading): a plant there is right, but say if a cut 90 sitting back
reads wrong.

* `scenario_batch --compare`: Build 6 and Build 8 both 21/21, 0 notes.
* `contact_sweep`, 45 cases, idle-life seed pinned, Build 8, on against off: 55 of
  56 rows identical; `hold from 0 degrees` A ends 2 cm further (the row 8b documents
  as chaotic). No outcome, reaction, pop or tear changed.
* `run_checks.ps1`: 11 of 11 pass.

### 11c. Not verified, and left

* Nothing seen in motion; how far back is right (12 degrees of trunk, 10 cm of hips,
  half a second up) is a feel call. Checklist "Braking posture".
* The ease out over an action clip has no headless row (no check stops into a kick);
  the transition audit of section 8 is the place to add one.
* The stop is still the clips winding down under the posture: no dedicated
  plant-and-stop clip with a last long braking step. That is mocap or authoring work.

## 12. The walk's arms (2026-12-15, Build 8 only)

Picked as the weakest thing left that players see most: off-ball players walk
for much of a match, and section 8c graded the walk B for "the arms stay bent at
the waist like hands-on-hips". Build 8 only, at the user's request; Build 7's and
Build 6's clips are unchanged.

### 12a. Cause

The walk is authored by `tools/blender/author_7thbuild_gaits.py`. It put the wrist
0.54-0.56 m below the shoulder with the hands drawn in under it and the elbow pole
out and back. Build 8's arm reaches 0.65 m (upper arm 0.374, forearm 0.275), so the
elbow sat bent about 55 degrees and flared, with the hands on the hips. Stills
(`build_compare.tscn`, new shots `walk_side`, `walk_side_b`, `walk_front`, `jog_side`)
showed it from the side and front on both builds.

### 12b. What changed

* `BUILD_OVERRIDES` in the gait script: keys that replace a gait's for one build
  only, chosen by the open `.blend`'s name. Build 8's walk: hands 0.16 m behind to
  0.23 m in front of the shoulder (was 0.16 / 0.16), 0.61 to 0.56 m below it (was
  0.56 / 0.54), drawn in 0.15 as much (`elbow` 0.15, was 0.35). The elbow now bends
  about 30-45 degrees through the swing, the hands pass beside the hips, and the arm
  swings more in front than behind. A re-run on `7thbuild.blend` authors Build 7's
  walk exactly as before.
* An optional `elbow_pole` gait key (unused now, see 12d).
* Only the walk was re-authored on `8thbuild.blend` and exported; `anim_audit`'s
  clip lines show every other clip unchanged.

### 12c. Numbers

`anim_audit`, Build 8: walk slip, legs, pop and counter-rotation are identical
(the legs are the same keys); arm swing 19 -> 20 degrees; every other row is
unchanged except the arm swing of start_stop and brake (+2-3 degrees, they pass
through the walk) and strafe left's start, where the blend passes the walk on the
way out: pop max 5.2 -> 5.9 rad/s (RightLowerArm at 0.35 s; the jog's own steady pop
is 8.2).

* `scenario_batch --compare`, Build 8: every summary worst value and down count is
  the baseline's (carrier down 17 of 20, tackler 11 of 12, worst joint overshoot
  28.1, spin 80.8). 9 changes, all in rows earlier sections call chaotic: the
  biggest is lunge_jog_b30_090 (carrier gait 0.6, between walk and jog, so the walk
  is on the pose at contact), whose carrier spin went 35.6 -> 52.1 and which now
  has an instant with neither foot down (`feet_down_min` 1 -> 0). Baseline
  `tackle_sweep_8thbuild.json` rewritten. Build 6 untouched.
* `contact_sweep`, 45 cases, idle-life seed pinned: no outcome or reaction changed;
  means spin 14.15 -> 14.16, pop 7.50 -> 7.95, waist 0.023 -> 0.021; worst pop
  37.9 -> 46.8, from the rows below.
* Chaos, measured: the same four contact cases with the walk's hands 1-2 cm higher or
  lower. "hold from 0" A pop: HEAD 18.0, 0.60/0.55 m 25.7, 0.61/0.56 m (kept) 29.1,
  0.615/0.565 m 70.0, 0.62/0.58 m 20.3. "mark from 45" 32.9 / 49.8 / 46.8 / 54.2 /
  26.9. lunge_jog_b30_090's carrier elbow overshoot 13.6 -> 63.8 at 0.60/0.55 and
  16 at 0.61/0.56. These rows depend on the exact arm pose at contact and nothing
  in the walk can be tuned against them; the kept values are the ones whose
  scenario worst cases match the baseline.
* `run_checks.ps1`: all 36 pass.

### 12d. Tried and dropped

* Hands 0.625 / 0.585 m with the elbow pole pointed back (`elbow_pole`): straightest
  arms, but the swing fell 19 -> 15 degrees and the strafe start's forearm pop rose
  to 9.1 rad/s (the blend mixed arms with different upper-arm roll).
* 0.62 / 0.58 m: three tackle outcomes flipped in `scenario_batch` and the worst
  joint overshoot went 28 -> 58 degrees (chaos, as above, but the run kept is the
  one that left the summary alone).

### 12e. Not verified, and left

* Nothing seen in motion: the swing, and the blend from walk arms (near straight)
  into jog arms (bent) as a player speeds up. Checklist "Walk arms".
* The wrist stays at the idle's angle, so at the back of the swing the hand can
  look cocked back in a side still.
* The walk's knees are deep for a stroll in the raw clip (a still shows both bent),
  and the planter changes them in play; not looked at.
* The ragdoll's sensitivity to the arm pose at contact (12c) is the real weakness
  those numbers point at: a contact that hits a near-straight elbow can drive it 60
  degrees past its stop. That belongs to the contact work (Phases 4-5), not the walk.

## 13. Muscles, bounded balance and the stagger (2026-12-17, `Tuning.MUSCLE_MODEL`, Build 9 only)

The first piece of Phase 2, on Build 9 (`docs/BUILD9_MODEL.md`) only: Builds 6-8
keep the old motors and balance assist, and their baselines compare clean. False
on `MUSCLE_MODEL` (or Build 9 out of `MUSCLE_MODEL_MODELS`) is the old behaviour
on all of it.

### 13a. What was built

* **`MuscleModel`** (`scripts/player/muscle_model.gd`, made by `BodyProfile`
  when the build asks for it): six groups (neck, core, hips, knees, ankles,
  arms), each with an activation that rises over `MUSCLE_RISE_TIME` (0.05 s)
  and relaxes over `MUSCLE_RELAX_TIME` (0.09 s) toward what the tick commands,
  a peak torque (`MUSCLE_PEAK_*`, N·m, scaled by mass) and a reserve that
  drains above half activation and caps it (`MUSCLE_FATIGUE_*`). A joint motor
  pulls at its group's activation, capped at peak x activation. The reflexes
  (head protect, arm brace and aim) are commands on their groups, so they
  build over the rise time like everything else.
* **Bounded balance** (`PhysicsRagdoll._apply_ground_balance`): the old
  assist's turn toward upright, cut each tick to the torque the feet and hips
  can hold (ankles: weight x how far the footprint reaches past the centre of
  mass, at most the ankles' torque; hips: their torque, at most friction x
  weight x height) and to the push friction allows. No give-up angle: once
  gravity's toppling torque passes what they hold, the body goes over on its
  own, the muscles still resisting. Support is scaled by the legs' activation.
* **The ledger and the stagger** (knocks: `_account_overload`,
  `partial_overload`, `PlayerRagdoll._should_stagger`). A knock simulates
  only the trunk; the animated legs used to absorb any push for free. Now each
  tick the momentum the legs gave the trunk is counted, and the part past what
  the ankles, hips and friction could hold is kept as overload. As a
  capture-point excursion past `MUSCLE_STEP_ALLOWANCE` (0.25 m at full hips,
  the steps the locomotion takes anyway) the knock becomes a **stagger**: the
  partial ragdoll is promoted in place to a whole one (`promote()`: the trunk
  keeps simulating, the legs join it from the clip with the overload spread
  over the body), on the muscles and the bounded balance. It holds and gets
  up, or goes down, on its own. Not for a ball carrier (`MUSCLE_STAGGER_CARRIERS`
  false: what a stagger does to the ball is the rules' call), not in a held-up
  wrestle, and never for a knock a tackle gave (the wrap, the sling's recoil, a
  broken tackle; `take_knock(..., stagger := false)`).
* **A tackle's fall stays on the old motors** (`ground_balance` false unless
  promoted). On the muscles a wrapped pair's arms and chests (weaker while the
  brace builds, the balance pushing a trunk round the other body) tore joints
  40-77° past their limits in `lunge_run_090`, in both lane layouts; whether
  anyone in a tackle goes down is the tackle's call (the brief's "don't
  redesign tackling").
* `BodyTelemetry` uses the profile's refitted spans for the posed centre of
  mass. `data/scenarios/push_ladder.json` (21 pokes: standing chest pushes from
  the front, right and behind at 100-400 N·s, a runner from the front, a tired
  body) and its baseline `docs/baselines/push_ladder_9thbuild.json`, in
  `run_checks.ps1`.

### 13b. Numbers (Build 9; "up" = whole-body ragdoll and back on its feet)

| push (N·s, chest) | muscles off | muscles on |
|---|---|---|
| stand, front 100 / 180 / 260 / 320 / 400 | knock x5 | knock / up / up / DOWN / DOWN |
| stand, right | knock x5 | knock / up / up / DOWN / DOWN |
| stand, behind | knock x5 | knock / up / up / DOWN / DOWN |
| run, front 140 / 260 / 400 | knock x3 | knock / DOWN / DOWN |
| tired (stamina 0.2), front 100 / 180 / 260 | knock x3 | knock / up / DOWN |

Muscles off, no push up to 400 N·s left the knock: the animated legs took
anything. On, the curve moves the way physics says with mass (scratch
set, front pushes 180-340): 70 kg down from 260, 86 kg from 300, 100 kg up at
340. Worst over the ladder: spin 29.5 rad/s, start 13.3.

Regressions: `tackle_sweep` 6thbuild and 8thbuild and `pokes` 6thbuild match
their baselines (0 notes); Build 9's sweep is identical to the muscles-off table
(17/20 carriers, 10/12 tacklers down, worst spin 76.1, joint 31.8°), and with
every lane moved 20 m too (85.5, 60.1°: the sweep's tails depend on where on
the ground a run is, so read single-row worsts across two layouts before
calling a change). `body_lab_check` PASS.

### 13c. Tried and dropped

* Restarting the ragdoll for the stagger (park, start, then restore the trunk
  where the knock had it): the restart snapped the trunk to the clip and
  putting it back tore its joints to the legs (243-323 rad/s). `promote()`
  instead.
* The bounded balance and muscle motors on a tackle's fall: above. Also a
  stronger arm peak (220, 330): the caps never bound, it changed nothing.
* Muscles starting fully on for a tackle's fall: held two sweep falls up.

### 13d. Not verified, and left

* Nothing seen in motion: what a stagger looks like (a whole-body ragdoll that
  stays up is the hand-back's get-up, not a step), how often one happens in a
  match, the running case (a head-on 260 N·s on a runner goes down sliding ~3 m
  on, face up). Checklist "Muscles and the stagger".
* Phase 3's stepping: built on the knock (section 14); a stagger that stays
  up is still a ragdoll holding its feet planted.
* The peaks, time constants and allowance are unplaytested feel guesses; no
  friction or stance-width sweep yet (Phase 2's exit asks for them).
* Builds 6-8 and a tackle's fall are untouched by design; turning the muscles
  on for them is a decision for after the playtest.

## 14. Recovery steps (2026-12-17, `Tuning.MUSCLE_STEPS`, Build 9 only)

Phase 3's first piece, on the knock: a push that carries the centre of mass
past the feet makes the player step with it before anything turns into a
stagger. False on `MUSCLE_STEPS` is section 13 as it was.

### 14a. What was built

* **When:** the knock's ledger (section 13) puts the capture point past what
  the feet hold where they stand (`MUSCLE_STANCE_LIMIT`, 0.08 m at full hips).
* **A step** (`PlayerRagdoll._maybe_step`) lasts `MUSCLE_STEP_TIME` (0.25 s, the
  foot in the air). Everything the trunk hands the legs over that time, up to
  one step's reach (`MUSCLE_STEP_REACH`, 0.55 m of excursion), goes back to the
  whole body: the trunk gets its share of the change of velocity
  (`PhysicsRagdoll.take_step`), and the capsule moves off with it
  (`PlayerController.on_recovery_step`), braking at `MUSCLE_STEP_BRAKE`
  (3.5 m/s²). The facing is left alone, so the back and side gaits show the
  step. At most `MUSCLE_STEP_COUNT` (2). Reach and stance scale with the hips'
  activation, so a tired body steps shorter.
* **The stagger** now waits until even one more step couldn't catch it
  (stance + reach), instead of `MUSCLE_STEP_ALLOWANCE`.
* Never in a held-up wrestle or for a knock a tackle gave. Carriers step
  (`MUSCLE_STEP_CARRIERS`): stepping changes no possession.
* **Fixes in the stagger's hand-over found on the way** (they apply with steps
  off too): the knees and ankles are hinge-fitted first (as `_go_rigid` does),
  the legs are started *before* they're placed on the pose (kinematic bodies
  given a transform are moved there by Jolt, LESSONS), and the leftover push
  goes in as a turn about the planted feet, not a slide across them. The
  stagger's worst start spin went 50 -> 14 rad/s.
* The scenario report and baselines show `steps` and `stepped` (how far the
  player ended from the contact) when there were any.

### 14b. Numbers (push ladder, Build 9; "steps n d" = steps taken, metres moved)

| push (N·s, chest) | no steps (section 13) | with steps |
|---|---|---|
| stand, front 100 / 180 / 260 / 320 / 400 | knock / up / up / DOWN / DOWN | knock (1 shuffle, 0.01) / 1 step 0.24 / 1 step 0.32 / 2 steps 0.54 / DOWN |
| stand, right | knock / up / up / DOWN / DOWN | knock / 1 step 0.19 / 1 step 0.31 / 2 steps 0.57 / DOWN |
| stand, behind | knock / up / up / DOWN / DOWN | knock / 1 step 0.13 / 1 step 0.30 / 2 steps 0.40 / up |
| run, front 140 / 260 / 400 | knock / DOWN / DOWN | 1 step each, on his feet |
| tired, front 100 / 180 / 260 | knock / up / DOWN | shuffle / 1 step 0.22 / 2 steps 0.36 |

The curve rises by stepping (Phase 3's exit): standing, the body now keeps its
feet to 320 N·s from every side and goes down at 400 from the front and
right. By mass (front, 180-340): 70 kg steps to 260 and staggers from 300,
86 kg takes two steps at 300-340, 100 kg one. Worst over the ladder: start
13.9, spin 25.0 rad/s.

Regressions: `tackle_sweep` 6thbuild / 8thbuild and `pokes` 6thbuild match;
Build 9's sweep is identical to before (tackles never step); new
`push_ladder_9thbuild` baseline.

### 14c. Tried and dropped

* A step that took only the overload of the tick it fired on: the push lands
  over several ticks, so the first step carried a few N·s and moved the player
  1 cm. The step is a window instead.
* The step velocity left in `velocity`: locomotion reads its speed and heading
  back off it, so the step built on itself (4 m from a 400 N·s push) and would
  have turned the player round. It's taken back out before locomotion runs.
* Rebuilding the legs' joints at the current pose for the stagger: Godot builds
  joints once, at rest, and a rebuilt one carries its limits to the new pose.
* Brake 6 m/s²: 0.1-0.3 m of stepping for 180-320 N·s, too short to read.

### 14d. Not verified, and left

* Nothing seen in motion. The capsule moves and the gaits are picked off its
  velocity, so a step should show as a back or side step; whether it reads as a
  stumble, and whether the foot planter lets it, needs your eyes. Checklist.
* The feet aren't placed: the step is the capsule moving with the clip's gait,
  not a foot put at the capture point. Foot placement on the turf is the rest of
  Phase 3 (with planted-foot IK).
* A stagger (whole-body ragdoll) still can't step; it holds or falls.
* Running: a head-on 400 N·s on a runner is now one step and he runs on. That
  may be too forgiving; the tackle, not a knock, is what puts a runner down.
* Numbers are unplaytested feel guesses.

## 15. Contact momentum, the hip-and-shoulder and the Lunge's commitment (2026-12-19, Build 9 only)

The Build 9 brief asked for X and B to be different tools: X the wrap (a big
commitment, a long recovery), B the bump (a burst and a shoulder, quick to
recover from, a cheap miss), neither better everywhere, physics deciding.
`scenes/dev/tackle_style_check.tscn` runs X and B on the same run-ins
(head-on, side, chase, jog and sprint, late, early, out of reach, pulling
away) and prints the outcome, both bodies' state, time to control and the
contact's numbers (`--only=`, `--trace`, `--model=`).

### 15a. What was wrong (measured)

* **A capsule touch stopped a runner dead.** `move_and_slide` treats another
  player's capsule as a static wall, and locomotion reads its speed back from
  the velocity, so a chaser who reached a carrier's back went 8.4 -> 0 m/s and
  his reacting trunk whipped the arms to 304 rad/s. Square on (inside
  `wall_min_slide_angle`) the stop takes the sideways speed too, and that
  player isn't in the slide collision list at all (only `is_on_wall()`).
* **B on a carrier was the Slide**, a dive with a 1.3 s whiff, so X and B were
  two tackles; nothing was a bump.
* **X's miss cost nothing**: a whiff set the 0.4 s tap cooldown, and a broken
  tackle left the tackler free 0.02 s after the carrier ran off.

### 15b. What changed (each behind its own switch)

* `CONTACT_MOMENTUM`: after the slide the two bodies trade momentum along the
  contact (a hit, closing >= `CONTACT_MOMENTUM_MIN_CLOSING`) or the mover just
  keeps up with a body going away (a touch); the struck body takes its share
  through `absorb_contact` (against its run off the velocity, with it as a
  recovery step, `CONTACT_MOMENTUM_BRACE` braced). The square-on stop finds
  its player along the wall normal (`CONTACT_MOMENTUM_WALL_REACH`) and gives
  back the run's sideways speed (Build 9 AI v AI, 12 seeds x 150 s: 0.24
  tackles a kick; seeds 1-6, 42 tackles in 142 kicks before, 36 in 155 after,
  inside the seed noise below).
  Driven motions (dashes, dives, the walk-back) are left out: they set their
  velocity afresh every tick.
* `B_BUTTON_BUMP`: a human's B on a carrier within `SHOULDER_BUMP_RANGE` is a
  burst (an acceleration toward a point `SHOULDER_BUMP_LEAD` of the way to the
  intercept, not a set speed) and, within `SHOULDER_BUMP_REACH`, a restitution
  hit. TackleBalance's b and the common velocity (drive) decide: floored (ball
  spilled, play on), rattled (stun, ball kept) or moved, and for the bumper
  ran on, stumbled, or fell (only off a collision he clearly lost). A miss is
  `SHOULDER_BUMP_MISS_STUN` carried on at `COMMITTED_STUN_BRAKE`.
* `LUNGE_COMMIT`: a whiffed Lunge carries the body on past (the standing
  stumble, `TACKLE_LUNGE_WHIFF_CARRY`) and costs `TACKLE_LUNGE_WHIFF_STUN`; a
  broken one `TACKLE_LUNGE_BROKEN_STUN`. A committed stun brakes at
  `COMMITTED_STUN_BRAKE` (5 m/s^2), not `BRAKING` (14): stopping the legs under
  a trunk still reacting threw it (105 rad/s, down).

### 15c. Numbers (tackle_style_check, Build 9; old = B the Slide, no commitment)

| run-in | X old -> new | B old (Slide) -> new (bump) |
| -- | -- | -- |
| head-on, jog | fall | sling, 69 rad/s -> carrier rattled, both stumble, 25 |
| head-on, sprint | stand | sling -> the 8.4 m/s carrier runs the bumper over |
| side, jog | wrap | sling, 75 -> floored, bumper runs on (free 0.02 s) |
| side, sprint | fall | stand, 52 -> rattled, both stumble |
| chase, jog | broken: free 0.02 s, down, 52 -> free 0.70 s, 35 | whiff, free 1.30 s -> moved, runs on, 29 |
| late, side sprint | fall | stand, 61 -> rattled, bumper down (run into side-on) |
| pressed early | - | stand, 180 -> floored, bumper stumbles, 14 |
| pulling away | whiff, free 0.02 s -> 1.00 s | whiff, free 1.30 s -> 0.47 s |

Every B arm spin is now under 44 rad/s (the Slide's reached 180).

### 15d. Not verified, and left

* None of it played. Whether the burst reads as a hip-and-shoulder and not a
  lunge, and whether the misses feel fair, needs your eyes. Checklist.
* The AI still tackles with the Slide and never bumps.
* "Late" B: the bumper is still run into side-on (in 1.1 of 5.3 m/s) and goes
  down. A shoulder that arrives late should probably be a foul, not a fall.
* The bumper has no shoulder pose: the hit is the capsule and the trunk's
  reaction. An authored shoulder-drop clip would sell it.
* **Separating contacts.** A body that touches one going away faster is
  left as the slide has it (stopped along the line between them, for that
  tick). Giving it back its own pace is the right physics, but with the
  square-on fix it took Build 9 AI tackles to 0.22 a kick (12 seeds x 150 s;
  real AFL 0.29-0.30), and towing it at the faster one's pace kept 0.30.
  A trace of one seed showed why: 8 of 12 AI Slides "missed" with the
  capsules touching, the tackler moving on with the carrier, read as no
  closing speed, or from straight behind past the gate's 160 degrees. A
  standing step measured onto the man instead of over the ground didn't move
  the count. The tackle from behind (the Slide's gate and the break model) is
  what has to change before separating contacts can be made physical. The
  runs are chaotic: one extra state-touching call in a debug print moved a
  seed from 5 tackles to 10, so compare sums over many seeds, never one.
