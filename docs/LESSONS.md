# Lessons

These are the durable engineering notes distilled from the session-by-session
handover log. That log was archived on 2026-10-24: it ran to 6,210 lines of
mostly superseded history. The full text lives outside the repo, in
`F:\dev\aussie-rules2-archive\2026-10-24_docs\HANDOVER.md`, and in git history
(`git log -- docs/HANDOVER.md`). Read this file instead of digging through it.

## Architecture principles

Written 2026-09-20, at the end of the technical architecture study. Every
change should fit them.

- **Separation of concerns:** logic, rendering, physics and visuals stay in
  their own layers. *In the code:* `PlayerController` simulates, a
  `PlayerBrain` decides, `PlayerAnimation` draws, `scripts/ui` shows.
- **Data driven:** telemetry, configs and assets; numbers live in Tuning or
  data files, not inline. *In the code:* `scripts/tuning.gd`,
  `data/ml/*.json`, `character_profile.cfg`.
- **Modular and extensible:** features, mechanics and AI plug in without
  rewiring the rest. *In the code:* `AIBrain` / `HumanBrain` / `DrillBrain`
  behind `set_brain()`; `TackleWrap` and `PlayerRagdoll` as child helpers.
- **Physics is authoritative for gameplay:** contests are decided by bodies,
  mass, speed and timing, never a probability roll. *In the code:*
  `TackleBalance` on the real contact, `PhysicsRagdoll`, `RULES_REFERENCE.md` §3.
- **Maintainable and scalable:** clean code, short accurate docs. *In the
  code:* a script's header carries the why; this file stays short.
- **Rendering and animation are decoupled:** gameplay never reads the
  animated pose; the visual layer follows the simulation. *In the code:*
  ragdoll state is read from bodies, not `get_bone_global_pose`;
  `PlayerAnimation` is driven by velocity and action, and nothing reads it back.

## Design decisions to keep

- **Weight is emergent, not scripted.** Turn rate falls as speed rises, and
  running against your own momentum drives target speed toward zero.
  Plant-and-pivot falls out of that. Don't special-case it.
- **The strafe axis is fed by physics, not input.** The body faces faster
  than the velocity heading turns, so mid-turn `locomotion_blend()` reports
  real lateral motion. That's why the 2D blend space exists.
- **The AnimationTree graph is built in GDScript**, not authored in a `.tscn`
  (`player_animation.gd`). Imported clips override the procedural fallback
  through `_build_merged_library()`. The umpire still uses the procedural rig.
- **Everything tunable lives in `scripts/tuning.gd`**, including the shared
  `Team` / `Action` enums. Autoload enums can't be type annotations. Don't
  rename or renumber `Tuning.Action`: it's positionally indexed by
  `ACTION_DURATION` / `ACTION_CONTACT`.
- **Contests are decided by collision, timing and momentum, never a
  probability roll** (`RULES_REFERENCE.md` §3). The ML models in
  `scripts/dev` are a sandbox. Gameplay uses two model-adjacent things. The
  mark cue is only a cue (`docs/ML_AI_AUDIT.md` §9). `TackleBalance`
  evaluates the tackle model's formula on the real contact: a threshold
  decides hold or break, and the same value sets ragdoll strength. It's
  never rolled. `MarkContest` is its twin for contested marks: every player
  going for the ball gets a rating from timing, position, hand height and
  body, and only the highest rated player's hands close
  (`_wins_mark_contest`). Its weights are hand-set, not trained.
  `scenes/dev/mark_contest_check.tscn` is the regression check.
- **Kits resolve in one place.** `TeamKit` gives HOME the CHARACTER
  screen's kit and AWAY a preset picked to contrast with it. Imported
  models are recoloured by Blender material name (`Shirt`/`Jersey`, `Short`,
  `Shoe`/`Boot`, `Sock`, `Skin`), so keep those words in new exports.
- **Field dressing is a setting, not a scene edit.** `Settings.field_style`
  picks Field 1, the park (`scenes/field/park_environment.tscn`), Field 2,
  the bush oval (`oval1_environment.tscn`) Field 3, the regional oval with
  stands (`regional_environment.tscn`) or Field 4, the small stadium with one big
  grandstand and a hill (`small_stadium_environment.tscn`; `docs/FIELD_TIERS.md` has the tier plan,
  the reusable `stand_kit.py` and how to add the next tier), on Field instances with
  `follow_field_style`. Lines, posts and collision never change with it.
  Menu backdrops still build `field.gd`'s generated field.
- **Draw calls in a field layout are surfaces, not objects.** (2026-12-23) A
  MultiMesh costs one draw per material slot per pass (shadow splits too), so a
  100-oak layer was 4 draws and Field 3's layout was ~205 surfaces. Blender
  scripts merge any all-flat-colour mesh to one slot with vertex colours
  (`stand_kit.merge_flat_meshes`: 683 -> 355 draws; Field 4 uses it from the start). And a
  MultiMesh is culled as ONE box, so `OvalEnvironment` cuts each layer into
  grid chunks to let off-screen ones skip (it changes primitives, not draws).
  Measure with `field_capture.tscn --views=... ` (FIELD_BENCH, a fixed lens),
  not the live-match means: those move with the ball and with other agents'
  load. GPU ms on this machine is too noisy to read.
- **Field props are generated in Blender and batched in Godot.** The scripts
  in `assets/blender/scripts/` build `park_props.blend` (run it first), then
  the layouts link its meshes. Godot's glTF importer gives every node that
  shares a glTF mesh the same `ArrayMesh`, so `OvalEnvironment` turns a
  layout of ~1,000-1,300 linked copies into ~30 MultiMeshes. Don't commit
  `.blend1` backups. A layout object can still be found by name while it's
  batched: that's how `FieldScoreboard` lands on the prop named
  "Scoreboard". Names carry two more rules: a plant mesh's name holds one of
  `TINTED_MESH_WORDS` (each copy gets its own tint) and nothing else's may,
  and a layout object named `Far*` casts no shadow. Add to a layout in a new
  pass with its own RNG after the seeded one; touching the seeded pass
  reshuffles every tree on the ground.
- **Mark reach is measured from the hands.** `CatchPoint` (in front of the
  chest, 1.4 m) and about an arm's length, not `CarryPoint` by the right
  hip with 2-3 m of reach. Judge a reach change by how close the ball's
  uncaught flight passes the hands, not by where it was when the catch was
  called: the ball is still flying toward the hands then. Mark reach also
  sets the AI's catch rate. A tap judged on its own frame is too tight: a
  kick crosses an arm's reach in about 0.1 s and then hits the chest, so
  the Running tap opens a catch window like the Aggressive leap's. Probe
  marks with presses off the cue, not just on it.
- **A kick that reaches you is a take, and a take of a live 15 m kick is a mark.**
  `_try_gather` (the walk-over pickup) used to take an airborne kick without
  asking, so a catch with A not quite on time was a plain pickup and no mark
  (`MARK_PASSIVE_TAKE_IS_MARK` routes it through the Safe contest). A is the
  conservative tier: `MARK_SAFE_CONTEST_BIAS` gives it the edge in a pack.
- **A mark's protected zone replaces the 10 m freeze.** `_apply_protected_zone`
  walks anyone but the kicker and the man on the mark out of the semicircle
  behind the kicker and 5 m round him. Set the velocity outright: locomotion
  rebuilds it from the stick every tick, so an eased push never wins. Freezing
  the crowd locked the human's own player. `mark_stoppage_check` pins it.
- **The A-mark dive and the knee secure are built per rig, not procedurally.**
  `MARK_SAFE_DIVE` / `MARK_SAFE_KNEE` have procedural clips in
  `humanoid_animations.gd`, but those write absolute rotations meant for identity
  rests and come out as a flip on an imported skeleton (Builds 6-9; seen 2026-12-22).
  On an imported rig `MarkVariants` bends the authored `smother_dive` and `mark_safe`
  instead (specs with `replaces_action_clip`, `stretch` to the action's length) and
  `PlayerAnimation._build_merged_library` swaps them over the procedural fallback.
  Any new action needs the same, and a look: `scenes/dev/mark_dive_shots.tscn`
  (`--clip=<ACTION>` plays one in place). The dive is human-only
  (`MARK_DIVE_ENABLED`); the knee rolls (`MARK_KNEE_CHANCE`), a flourish after the
  catch is decided, not a contest.
- **The ruckmen can't mark the throw-up.** `_mark_attempt_blocked` blocks
  anyone in a live ruck contest. When Safe reach grew, an AI ruckman
  holding A caught the umpire's toss and the stoppage looped.
- **One context-sensitive tap.** Keyboard Q / gamepad X is Handball when
  carrying, Running Mark when the ball is airborne and reachable, Lunge
  tackle against a carrier, and Smother against a kicker already in stance.
  Slide tackle is a hold (E / B). Bump is a hold of LB plus a right-stick
  flick.
- **Coach mode is data only so far** (`scripts/coach/`, `docs/COACH_MODE_AUDIT.md`).
  No match reads its squads or plans. Speed, agility, jump, kick power and
  accuracy, height, weight, endurance and marking reach play (from a roster
  entry), so three drilled attributes still do nothing; a neutral game plan must
  stay exactly today's AI (`coach_check`).
- **Stamina limits sprinting** (2026-12-27): empty means jog only, and each
  sprint shrinks the tank for the rest of the match (`stamina_check`; `--
  --match` prints what a match does to it). It never decides a contest.
- **AI effort runs** (2026-12-27, `AI_EFFORT_RUNS`): off the ball, a man far
  from his spot in live play sprints there. It took sprinting from a median 5%
  of live play to 9% (most 15% to 22%), with no certain box score change over 12
  seeds. No AI player runs dry even so, so stamina still mostly limits the
  controlled player; a faster drain would cut the human's sprint as well.

- **Learned positioning (DQL) is a correction on today's AI** (2026-12-30,
  `docs/DQL_PLAN.md`): choice 0 is "do what the AI does", ties go to 0, and
  `AIBrain.policy` is null unless something sets it. Changing `DqlState`'s
  numbers or the `AI_DQL_*` tunables means training again. A reward gets exactly
  what it pays for: paid only to be free, players ran behind play, stopped
  manning up and marked less. Judge a run by matches against today's AI (marks,
  marking, territory), never by its reward. And one team reward shared by 18
  players was too faint to learn from in 1.76 million decisions: the network
  rated every choice alike and did not beat today's AI, even on its surest ones.
  Give each player credit for his own act, or narrow who decides.
  A choice remade twice a second changes nothing measurable: the network
  rated all nine alike. Before hours of training, `dql_train.py probe` (every
  choice at random) shows in minutes whether they differ at all.
  `AIBrain.pass_released` is what a carrier means to do, not a kick: a stun or
  tackle can stop the ball ever leaving (17 signals for 7 kicks in a match).
  Count a kick at `PlayerController.ball_disposed`.
- **Judge a learned policy against the best fixed rule too** (2027-01-02, the
  leading drill). The network beat today's AI (marks a kick 0.60 to 0.74) and
  lost to "everyone runs deep" on its own reward: a run that is poor alone and
  best all together is not something separate learners find. It also showed that
  in matches an AI teammate goes for a kick only if he is closest to where it
  lands, so a man who led pulls up.

## Physics and engine gotchas

- **Seeded matches repeat only if the same objects exist and one process
  records (2026-12-30).** Adding any script changes object IDs, and `AIBrain`
  and `PlayerAnimation` use them for small choices, so a before/after pair
  differs with no logic change: pin those uses in both copies to compare. And
  `Highlights` attaches to every Full Game, but only one process at a time gets
  the full-match file, so parallel runs of one seed differ. `dql_match` and `plan_ab`
  turn it off.

- **Same-frame construction race (Jolt).** The first two or three
  `PlayerController`s a fresh scene builds can read garbled transforms if
  they're repositioned in the frame they're created. One can be launched
  across the map. There are two workarounds:
  - spawn and free a few throwaway players first
    (`AnimationViewer._ensure_player_construction_warmed`)
  - wait a few physics frames before touching them

  Normal match flow never hits it. Synthetic tests do.
- **Use 6DOF joints for PhysicalBone3D under Jolt, not CONE** (CONE
  explodes). A jointed chain needs a settle and sleep assist, and the feet
  must be capsules. See `scripts/player/physics_ragdoll.gd`.
- **Ragdoll bodies can't carry scale.** Match rigs are scaled by height, so
  `PhysicsRagdoll.build` bakes the scale into shapes, joint anchors and an
  inverse-scaled `body_offset`. They live on their own physics layer 5
  ("ragdoll"), because player capsules shove light limbs about.
- **Joint motors alone can't hold a ragdoll up.** Servos sized by each
  link's inertia are about 10× too weak for a stance knee. Standing needs
  the balance assist's weight support, and its tilt correction must be
  weak at low strength, or it soaks up the hit and the body crumples in
  place instead of falling away.
- **Push a tackled ragdoll along the contact line, mostly as a whole body.**
  Relative velocity sent a side-hit runner backwards. All of a hard push on
  the 17 kg chest backflipped the body, which then lay the wrong way round.
  Start the tackler's ragdoll at their post-collision velocity too. At full
  speed it ploughs into the carrier and sits down backwards.
- **Don't resolve a contact on post-`move_and_slide` velocity alone.** By
  then the part running into the other capsule is gone. A tackle pressed
  against a stopped carrier read 0 m/s closing and whiffed. Count the
  tackler's committed drive (`PlayerController._tackle_velocity`).
- **`move_and_slide` treats another player's capsule as a wall.** Any touch,
  even of a body going away at nearly your speed, zeroes your velocity into
  it, and locomotion reads its speed back from that velocity. A chaser
  brushing a carrier stopped dead and re-accelerated from zero, and on a
  partial ragdoll the hips stopped under a moving trunk (arms at 300 rad/s).
  Correct it after the slide by the other body's velocity, not just the hit
  (`_exchange_contact_momentum`), and leave bodies whose velocity is set
  afresh every tick (dashes, dives) out of it, or they pump momentum in.
  A wall met within `wall_min_slide_angle` of square (another player's back
  dead ahead) stops the body dead, sideways and all, and that player is
  *not* in the slide collision list: only `is_on_wall()` and
  `get_wall_normal()` say so, so look the player up along the normal.
- **Freezing a player's physics process freezes their ragdoll too.**
  Kick-to-kick froze the rival the frame a tutorial step cleared, and the
  tackle is what cleared it. The carrier's ragdoll sat mid-build, standing
  frozen, while only the tackler fell. Keep ragdolled players processing.
- **Judge a ragdoll's fall by how it lies at get-up, on a floor that's
  really under it.** A test floor that ended at x = 200 m let half a sweep
  fall into the void and still "connect".
- **Gait clips are slow for the game's speeds.** 6thbuild's run_fwd covers
  ~3.4 m/s of ground and the jog ~2.7, against 8.4 m/s sprints.
  PlayerAnimation measures each clip and scales cadence to match, capped
  at a realistic steps-per-second, so expect some foot skate at a sprint.
- **A clip on a new body has to be checked against that body.** Build 9
  replays 6thbuild's clips on its own trunk and the hands went 15 cm into it
  (`docs/BUILD9_MODEL.md`, "Arm clearance"). Measure the skinned mesh, in
  between keys too (a run's hand passed through the hip between two clear
  frames), and on a ball hold keep both hands together. Clean clips aren't
  enough: measure the game's skinned body too (`arm_clearance.tscn`), since
  blends and post-passes put the hands back in; a runtime push-out solved
  fresh each frame flips axes and jerks, so ease it.
- **Move a ragdoll limb with its joint motors, not a pull at its tip.** A
  forearm is jointed to the whole body, so a wrist servo sized for the
  forearm's own 2 kg barely moved it (TackleWrap closed at ~1.5 m/s).
  Solve IK and aim the segments (`PhysicsRagdoll.aim_dirs`); keep the
  point pull for holding on. Stop aiming once down: a target under the
  other body is in the turf, and the arm thrashes at it.
- **Resolve a ragdoll hit when the bodies meet, not at the trigger
  range.** A bump resolved at `BUMP_RANGE` (2 m) threw the carrier with the
  bumper still 1.9 m off them.
- **A leg IK pole has to ride up with a raised foot.** 6thbuild's
  `ikpole` sits at knee height in front; a kick's follow-through lifted
  the boot past it and flipped the knee for 0.1 s. To find a glitch like
  that, sample the clip's bones at 120 Hz in a scratch scene and look
  for a per-step spin spike.
- **Read a ragdoll's position from its bodies, not the skeleton.** In
  physics frames `get_bone_global_pose` didn't track the simulated bodies
  (1-3 m off after a fall), though the rendered skin did.
- **A `PhysicalBone3D` joint's zero is the pose it was built in.** The
  joint is made when the body enters the tree, from where the bodies are
  then. A match built ragdolls mid-run, so every limit was centred on one
  frame of running until `PhysicsRagdoll.build` started resetting to rest
  first.
- **Jolt's 6DOF swing limits won't go wide.** Asymmetric limits work, but a
  bend limit past ~75° from the joint's zero comes apart. Wide ranges cost
  stability in real falls even when a push test holds, so check limit
  changes with `scenes/dev/scenario_batch.tscn -- --compare`.
- **Check what else a Tuning constant feeds before changing it.**
  `RUCK_HIT_OUT_REACH` was defined as the Aggressive mark's reach, so
  cutting mark reach would have cut the ruck tap from 3.1 m to 1.4 m.
- **`git stash` here rewrites the files it restores with CRLF**
  (`core.autocrlf=true`), and several UI scripts are CRLF in the working
  tree anyway. A script edit that expects LF finds nothing; the Edit tool
  copes with either.
- **A partial ragdoll needs both ticks of lag taken out.** Posed bodies
  move when the skeleton updates (after the physics step), and nodes get
  their body's state at the start of the next tick. Step the partial after
  `move_and_slide` and copy server state onto the nodes before the skeleton
  draws (`PhysicsRagdoll.sync_partial_nodes`), or the simulated trunk draws
  a tick behind the animated legs (14 cm at a sprint).
- **While any bone simulates, the rest are kinematic and collide.** Turn
  their collision off server-side, or animated legs shove other ragdolls
  with infinite mass. And simulate the children of a simulated body: a
  kinematic child is still jointed to it.
- **Players are a moving platform's passengers by default.** CharacterBody3D
  hands the player the velocity of any body it stands on, the ball
  included; `platform_floor_layers` is world only (a catcher left at 41 m/s).
- **Ramp in any servo that grabs a ragdoll limb.** At full strength on its
  first tick, TackleWrap's wrist grip cancelled the whole closing speed at
  the wrist and whipped the arms at up to 105 rad/s.
- **Size a point servo on the point's own mass in the pull's direction**
  (`PhysicsRagdoll.point_mass`), not the limb's. Sideways, a wrist feels
  ~0.5 kg, not the arm's 4.6. Sized on the arm, TackleWrap's grip did ~6×
  too much each tick. It whipped forearms at 40-335 rad/s and broke elbows
  past their stops, which looked like a "pinned wrist" until a per-frame
  probe showed it happened mid-reach.
- **An AnimationTree `travel` lands on the tree's next update.** An action
  clip started ~2 frames behind the gameplay clock that fires its contact,
  so the kick's boot arrived after the ball had gone (0.4 m short on the
  launch frame). `PlayerAnimation.play_action` advances the tree one
  physics step right after the travel.
- **Key a kick's leg by joint angles, not boot positions.** A contact point
  0.5 m ahead of a 1.05 m hip is out of a straight leg's reach, so the leg
  IK folded the knee 80° and lifted it ("the knee comes up high"). See
  `solve_leg` in `tools/blender/author_6thbuild_clips.py`.
- **A blend space's `sync` doesn't line up phases.** It only keeps
  zero-weight clips' clocks running. Clips of different lengths drift, so
  `PlayerAnimation` rebuilds the stepping clips to one length and one
  stance phase ("Gait phase lock").
- **Python edits on Windows corrupt files.** `open()` defaults to cp1252
  and CRLF: an em dash came out as a raw 0x97 byte, which stopped
  `tuning.gd` loading at all. Use the Edit tool, or
  `encoding="utf-8", newline=""`.
- **Bit-identical physics replays need the ball pinned in the air**
  (`Ball.lock_at`) before launch. Launching from a ground contact drifts by
  about 1e-4 m through Jolt's contact warm-start.
- **The ball collides with player bodies.** A leap or dive at the wrong
  instant deflects it, which is why catchable windows have holes.
- **Godot imports any `.csv` under `res://` as a translation table.** Give
  data folders a `.gdignore`; FileAccess still reads them in the editor and
  headless runs. A `.gdignore`d folder isn't exported, so runtime data goes
  elsewhere.
- **A plain `Panel` inside a container collapses to zero height.** It
  doesn't size to its children, so its backing never draws and dark text
  vanishes on a dark page. Use `PanelContainer` for any card built in a
  `CenterContainer`/`VBoxContainer`. This hid the Career full-time screen.
- **`RetroWindow.card()` doesn't grow with its content.** The wrapper is a
  plain Control sized only by `minimum`. Inside a ScrollContainer that gives
  a scroll range of ~0; set the wrapper's minimum height from
  `inner.get_combined_minimum_size()` after filling it (side_select_screen.gd).
- **A hint bar's width is its column's minimum width.** A `DeviceHintBar` that
  grows (a debug-build F8 / F9 pair on the Career Dashboard) widens the
  VBox it sits in, and a neighbouring column is pushed off the right edge with
  no error. Screenshot every screen with the debug keys showing; put extra
  dev hints on a bar of their own.
- **A scroll area in a VBox needs `SIZE_EXPAND_FILL` and a small minimum
  height**, with the hint bar added after it, or a long list pushes the hints
  off the bottom (the Career Season Summary's seasons-so-far list at season 9).
  A `ScrollContainer` that is a focus stop and handles `ui_up`/`ui_down` itself
  (letting the press fall through at either end) is how a pad reaches it.
- **`ConfigFile.get_value(section, key, null)` errors when the key is
  missing.** A null default means "required". Probe optional or
  new-version keys with `has_section_key()` first (career_profile.gd's
  version-1 migration).
- **Kick aim/power coupling (open, unplaytested).** `get_look_vector()`
  shapes the stick's combined magnitude, so on the aim stick the x (aim) and
  y (power) axes aren't independent. A big diagonal push suppresses power.
  Worth checking if kicking off to the side feels inconsistent. (Full-side
  on a pad no longer splits the axes: the stick points, its push is the
  reach. See Tuning's "Full-side kick aim".)
- **A scripted bot's kick goes along its body facing when the stance
  starts** (`_current_look_yaw()` with no camera). Square it up with
  `face_toward()` every frame until `is_kick_aiming()`, not once: after a
  mark it walks back off the mark first and turns as it goes (DrillBrain).
- **A player spawned without `set_brain()` is human-controlled.**
  `_brain` defaults to `HumanBrain`, so a bot needs a brain before its
  first physics frame or it runs off the shared input.

- **Check a hand-modelled mesh's normals before blaming its weights.**
  Half of 6thbuild's original forearm and shin faces pointed inward, so
  with back faces culled those limbs drew as strips with a hole, which
  looked like a deformation bug. `bmesh.ops.recalc_face_normals` fixed the
  body; don't run it on meshes with zero-area faces (6thbuild's shorts):
  it flips the wrong way there.

- **The game isn't tick-rate invariant (2026-12-08).** The same tackle set at
  `Engine.physics_ticks_per_second = 240` (scenario_batch `--hz=240`) changes
  outcomes (the head-on Lunge fall -> stand, four carriers stay up) and cuts the
  worst joint overshoot from 38 to 11 degrees. Four constants are a share
  closed per tick, not per second (`MOTOR_GAIN`, `UPRIGHT_GAIN`,
  `TACKLE_WRAP_GAIN`, and `TACKLE_RAGDOLL_BUILD_FRAMES` in frames), so a faster
  tick is a stiffer body. Read from the code, not measured; not pursued, the
  game stays at 60 Hz. Rescale those four before trusting any other rate.
- **Stepping exactly one physics tick (2026-12-08):** a paused tree stops the
  physics server, so a node set to ALWAYS and first in the tree (`BodyLab.Gate`)
  unpauses at the start of a tick and pauses at the start of the next, before
  anything else runs. Pausing at the *end* of a tick skips that tick's physics
  step but not its scripts, so the next tick runs them twice. Cap
  `Engine.max_fps` to the tick rate, or `_process` (the animation tree) runs
  several frames per tick.
- **Shared `Animation` resources (2026-12-09):** every rig built from one glb
  shares its imported Animations, and `Animation.track_set_path` and
  `loop_mode =` emit `changed` even when the value is unchanged. Rewriting them
  per rig woke every earlier rig's AnimationTree, so the 32 MB message queue
  filled and Godot segfaulted at ~84 players spawned in one frame
  (`contact_sweep` with all 45 pairs). `HumanoidRig` now writes only when the
  value differs; spawn cost is linear. Guard any per-instance write to a
  shared resource the same way.
- **A state machine says it has arrived before it has (2026-12-15):**
  `AnimationNodeStateMachinePlayback.get_current_node()` names the new state on
  the first frame of a crossfade, while the pose is still mostly the old clip.
  `FootPlanter` took its standing stance from that pose after every action
  (a slung tackler stood on one foot for good). Anything that samples "the
  pose of state X" checks `get_fading_from_node()` is empty or X too.

- **A partial ragdoll's posed bodies are kinematic, and the server doesn't
  move them** (only the hips, `_step_partial`). A kinematic body given a
  transform is *moved* there over the next step by Jolt and keeps that
  velocity if it turns dynamic, so start them first and place them after
  (`PhysicsRagdoll.promote`; feet went round 38° in one tick, 40-49 rad/s,
  the other way). `physical_bones_start_simulation` skips bodies already
  simulating, so turning a partial ragdoll into a whole one is "start the
  rest", never stop-and-start (a restart snaps the trunk to the clip and
  putting it back tears its joints, 243-323 rad/s). The joints themselves are
  built once, at rest, in `build()`: never rebuild one at a pose, its limits
  would move with it.
- **A catch is decided long before the hands are there (2026-12-22).**
  `_finish_mark_catch` fires when the ball is inside a tier's reach of
  `CatchPoint` (1.1-1.2 m); the mark clip then raises the hands from wherever
  they were, so the ball arrived 0.8 m off the line the hands were on and
  covered 15-42 m/s relative to the body (`mark_hands_check`). `CatchReach`
  (Build 9, visual only) reaches both arms for the *flight* in the last half
  second, so who wins the mark never moves. Aim at the first point the ball
  is inside the arms' comfortable reach of the shoulders, not at its closest
  approach to the `CatchPoint` (that put the hands on the face for a steep
  drop). Two traps: `Ball.attach_to` copies `BallHold`'s transform, but the
  ball only follows `BallHold` in its own physics tick while `BallHold` is
  placed on render frames, so the ball showed in the hands for a tick and
  jumped back 0.6 m (place `BallHold` at the ball first, `note_catch`); and
  the mark clips' cradle crosses the forearms with the ball beside the head,
  so the take needs a "secure" phase that draws the hands down to the carry hold
  on the chest. Aim it at the ball while the catch is still gliding in, not at
  the hold from the first frame, or the hands are at the chest while the ball is
  still beside the head.
- **A loose ball was taken 1.1-1.7 m from the hands, in one tick (2026-12-22).**
  `_try_gather` and `_update_ground_pickup` call `_complete_gather` the moment
  the ball is in reach, which puts it on the hold at the chest with no clip and
  no glide (`gather_shots`: the ball moved 1.1-1.7 m in the body's frame on the
  take frame). The take stays instant, it decides who has the ball; Build 9
  shows it (`Tuning.GATHER_SCOOP`): `note_gather` starts the catch flight, the
  trunk tips forward and the hips drop with the ankles left where they are (the
  brake posture's solve the other way round), and CatchReach's scoop pose (palms
  up, fingers forward) puts the hands on the ball where it lies. The hands and
  the gliding ball chase each other, so aim the hands at the ball's own glide
  position (`_catch_pos`), never straight at the hold.

- **A menu SubViewport renders in layout pixels unless you size it yourself (2026-12-28).** A `SubViewportContainer` with `stretch` sizes its viewport at container size / `stretch_shrink` in canvas units, and the project's `canvas_items` stretch then enlarges that texture again to the window, so the Career pregame camera preview (shrink 2) drew about a third of the screen's real pixels, unfiltered. `CameraModePreview` now shows its SubViewport through a `TextureRect` and sizes it to the control's size x `get_viewport().get_final_transform().get_scale()` (4x MSAA, FXAA, linear filter, clamped to 1600x900, not rendered while hidden). Use that for any in-menu 3D preview. `camera_angle_shots.tscn` renders it at several angles on any ground.
- **FULL_SIDE's lens cannot go under about 12 m (2026-12-28).** At the 8 m mount (`Settings.camera_angle` 40%) the lens sits inside the tree ring on the park and bush ovals and behind the camera platform on the regional and small-stadium grounds, so `CAM_FULL_SIDE_ANGLE_MIN` floors it at 60%. 3RD PERSON uses the whole 40-250% range.

- **A SkeletonModifier3D that must see the ragdoll has to be the last child (2027-01-01, Build 10).** `PhysicsRagdoll` adds its `PhysicalBoneSimulator3D` after the rig is built, so anything added at rig time runs before it. `BodyCorrectives` moves itself to the end on `child_entered_tree` (deferred). It clamps what is drawn; the physics bodies still overshoot.
- **A ragdoll limit fix for one build goes in `BodyProfile.OVERRIDES`, and judge it over all scenarios (2027-01-01).** The same elbow stop that passed at mass 1.6 gave 125 degrees at mass 2.0: single runs mislead.
- **A joint's bend is the angle between the two bones; its direction is a separate, weaker question (2027-01-01).** Projected onto one hinge axis, a running forearm folded out of that plane read 175 degrees for 136 and was clamped into the chest. Clips may roll the upper arm, so only judge "backwards" on a ragdoll. And measure arms on the game's posed meshes (`arm_clearance.tscn`): all the clips read clean while a sprint had a thumb 5 cm inside.

- **Three traps from Build 10's photographic body (2027-01-02).** glTF clamps
  vertex colours to 0..1, so anything wider (the number box) must be encoded.
  `.import` files are gitignored, so a texture that needs its settings (mipmaps,
  normal map, no alpha border fix) needs its `.import` un-ignored. And
  `ArmGuard`'s rings set the pose a tackle ragdoll starts from: re-measuring
  them flipped `ragdoll_joint_check`, so A/B any change to them.
- **A push added to `velocity` after locomotion piles up on a still body
  (2027-01-02).** Locomotion rebuilds speed from whatever `velocity` holds and
  only decelerates `ACCELERATION * delta` a tick, so any bigger per-tick push
  stays in and grows (the marking jostle walked a standing man 9 m in 2 s).
  Take last tick's push back out before locomotion reads it
  (`PlayerController._take_back_jostle_push`).

## Verification that works here

- **A new `class_name` script** isn't known to other scripts headless until
  the class cache is refreshed: `godot --headless --path . --import` once
  ("Could not find type MuscleModel" otherwise).
- **The sweeps' tails depend on where a run sits on the ground.**
  `scenario_batch` lays runs 40 m apart, so a set's size moves every lane and
  a single row's worst spin or joint can swing 2-4x with no code change
  (Build 9 `lunge_run_090`: 76 vs 320 rad/s). Outcomes don't move. Read a
  worst-row change across two layouts (`--only=` all but the last id) before
  calling it, and keep a set at the size its baseline was written at.

- Headless runs use a dummy renderer: `MultiMesh.get_instance_transform()`
  reads back identity for every instance. Code that needs prop positions
  without a GPU (CameraOccluders) reads the `instance_transforms` meta the
  builders (OvalEnvironment, Field) leave on each MultiMeshInstance3D.
- A Packed*Array read out of a Dictionary is a copy: `(d.arr as
  PackedFloat32Array).append(x)` appends to nothing. Keep a plain Array in
  a Dictionary that's built up in place.
- **Lead passes (2026-12-09):** `PassLead` is the one place a lead is worked out (receiver velocity times the ball's real flight time, handball closed form, kick off the aiming line's own `_simulate`), shared by the human's assists, `AIBrain` and the checks, so what a check measures is the aim the player gets. `pass_lead_check.tscn` measures it on real players (closest approach of the ball to a receiver crossing at 14-24 m, assist off, aimed at where he stands, and led); `ai_flow_check.tscn` runs an all-AI match headless and follows each pass to whoever gets it (`-- --seconds=400 --seed=N --lead=0|1`). One run is ~40 passes, so use eight seeds and read differences under ten points as noise. The AI's pass kick used to be a fixed 0.55 charge (about 30 m whoever it was for). 2026-12-09, 8 seeds x 400 s, ~450 passes each: kicks to the receiver 42% old, 47% with the lead, 50% with the lead and the off-ball runs (`AIBrain.offball_runs`); kick turnovers 32, 25, 24%; all passes kept 68, 73, 72%. Handball turnovers went the other way, 15 to 23% (about 100 handballs a batch, so near the noise): watch handballs to a runner.
- **Juke and spin (2026-12-09):** a carrier's right-stick flick (sideways = juke, back = spin, ahead = nothing; `PlayerBrain.evade_flick`, `PlayerController._update_evade`, numbers in `Tuning`'s "Juke and spin"). The tackle model can't carry a dodge on geometry alone: b is a logistic of closing speed, and at 10 m/s it saturates near 1, so a 60-degree cut barely moves it (worked out before building: a head-on dive still holds). So the juke is a timing window instead: a tackle landing 0.04-0.26 s into the cut, from in front or the side and not from the side you cut into, is a whiff (`evade_slips`, read by the shared gate `_resolve_tackle_contact` and by `_land_lunge`, which skips the gate at arm's length), and a Slide whiff already stuns the tackler. The spin is the other half: a 0.08-0.40 s roll-off cuts b by 0.55 from any direction and the Slide judges it as a strip (`impact.spun`), so it breaks rather than whiffs. The spin's circle is the RIG's yaw (`PlayerAnimation._update_spin_yaw`), not the body's: the capsule, the facing and the locomotion blend stay put so the legs keep running forward. `juke_check.tscn` measures the windows on real players (a tackler charging head-on, closing about 15 m/s): a juke 0.10-0.22 s before contact whiffs, 0.02 s before or 0.60 s before it is tackled; a spin 0.13-0.27 s before contact breaks, 0.02 and 0.62 s before it holds. The slip rule itself is asked directly with a probe tackler, because a real cut takes the carrier out of reach of anyone on the far side before contact. Whiffs read close: the slipped carrier passed 0.74-0.83 m from the tackler. AI carriers never juke (a balance call, `PlayerBrain.evade_flick` is base ZERO for them).
- **Scenario batch (2026-12-08):** `godot --headless --path . res://scenes/dev/scenario_batch.tscn --fixed-fps 60 --quit-after 900 -- --compare`
  runs the sets in `data/scenarios/` and checks them against
  `docs/baselines/`, exit 1 on a changed outcome or a number past the tolerance;
  `--hz=240`, `--model=7thbuild`, `--set=`, `--write-baseline`. It reproduces
  `tackle_sweep`'s rows byte for byte. `body_lab_check.tscn` checks the Body
  Lab's transport (run it with and without `--fixed-fps 60`).
- Highlight camera changes: measure with `highlight_camera_audit.tscn` (subject
  px, ball in frame, inside/blocked scenery, in-shot jumps, goal seen) before
  and after, on several real exports, and look at `--frames` stills.

- The Godot binary is
  `D:\Downloads\Godot_v4.6-stable_win64.exe\Godot_v4.6-stable_win64_console.exe`
  (not on PATH).
- After adding a `class_name`, rebuild the class cache with
  `--headless --editor --quit --path .`.
- Boot check: `--headless --path . res://scenes/<scene>.tscn --quit-after 300`.
- For scripted checks, use a scratch scene run as a positional scene (not
  `--script`, which skips autoloads), with `--fixed-fps 60`, `--quit-after N`
  and an explicit `get_tree().quit()`. Delete it afterwards.
- For visual checks, run windowed with
  `--write-movie <dir>/x.png --fixed-fps 30` and read the frames. This
  caught a skinning bug the numbers missed. Frames come out at the
  project's 1600x900 window override; `--resolution` doesn't change that.
  `scenes/dev/demo_recorder.tscn` is a worked example (the README's GIFs).
- **A scratch scene that plays a Career match writes the real save**
  (`user://career_profile.cfg`, `settings.cfg`, under
  `%APPDATA%\Godot\app_userdata\Aussie Rules 2`). Back them up first, or
  set state in memory and open the screen directly instead.
  For Career: `CareerFixtures.apply("season_promoted")` (scripts/dev/career_fixtures.gd)
  builds a known career in memory with `CareerProfile.persist = false`, so
  nothing is saved; `ui_tour.tscn -- --career=NAME --only=SCREEN` shoots a
  Career screen in that state, and `career_check.tscn` runs the league,
  promotion, retirement and league-stats checks the same way.
  `career_finals_check.tscn` does finals, health, recovery and injuries
  (fixtures `finals`, `finals_gf`, `premiers`, `finals_out`, `missed`,
  `injured`, `final_won`, `final_lost`). `body_load_probe.tscn` is an AI v AI
  match that tallies every player's falls and knocks: what the
  `Tuning.CAREER_BODY_*` health numbers were set against.
  Footage of it: `scenes/dev/career_broll.tscn -- clip=menu|summary|create|state
  out=<dir>` presses real input at the real screens (menu, CAREER and its
  loading screen, Dashboard, Roster, Stats, Fixture, Edit Player, Pregame,
  Summary, Retirement) under `--write-movie`, writes segments.json, and
  `tools/encode_career_broll.py` cuts it into 1080p clips. It hides the
  dev-key hint bars from the first frame; a new screen needs no extra work.
- **A windowed capture gets the user's gamepad.** Godot reads joypads in
  an unfocused window, so a controller in use (the user playing their own
  build alongside) drives your capture too: rows moved, a stat nudged, and
  a Back on the character screen saves `character_profile.cfg`. Back the
  save files up around any windowed run of a menu, and don't read the
  frames' cursor or values as yours.
- `--scene res://...` picks the run scene reliably next to `--write-movie`;
  a bare positional scene path after it was ignored (the main menu ran).
- **Committing next to another session's edits in the same file:** with no
  `git add -p`, build the staged copy as `git show HEAD:<file>` plus only
  your hunk, then `git hash-object -w` it and `git update-index --cacheinfo`.
  Their hunks stay unstaged in the working tree (Career Phases 7-8).
- At render rates below the physics rate, `_process` skips physics ticks.
  Sample physics state on `SceneTree.physics_frame` instead.
- **A new player skin on 6thbuild's skeleton can't change gameplay**: the
  ragdoll, anchors and clips read bones only. Prove it by the tackle sweep
  printing identically with `MODEL_ID` swapped (a temporary copy), not by
  a match: two matches on the same model already end differently.
  Compare imported clips key for key; `Quaternion.angle_to` reads ~0.006 rad
  on a clip against itself. Check skin and cloth with
  `tools/blender/check_deform.py` and by eye (`build_compare.tscn`):
  a face crossing a crease can show with every vertex inside (Build 7).
- **Test a poke by the line from the vertex's own bone, not the nearest
  face.** A vertex deep in a folded crease finds a face whose normal points
  at it and reads "outside" (a jog read 38 mm that renders clean).
- **Hidden geometry under cloth at a ball joint has to fit the sphere the
  cloth leaves round the pivot.** Linear-blend creases cave in toward a
  bent joint; 6thbuild's hips leave ~5 cm in front of each hip joint, so
  Build 7's thigh under the shorts is a slim cone.
- **Draws scale with surfaces, times every shadow cascade.** Build 7
  before's ten surfaces cost 48 draws a player; one surface with per-face
  slots and instance shader parameters costs 5, and 36 players share one
  material. glTF flips V: a projection authored in Blender UVs reads
  upside down in Godot, and a value stored in a second UV's V (Build 8's
  sash distance) arrives as `1 - v`.
- **Check a clip against the turf on the skinned mesh, at every frame.**
  Hand-measured heights put Build 8's get-up thigh 31 cm under the turf
  between keys, and the game's foot clamp hid part of it by lifting the
  whole body. `author_6thbuild_clips.ground_fit` and
  `tools/blender/audit_8thbuild_motion.py` measure it.
- **Rigid gear needs its own weights, not the skin's.** A boot weighted
  like the ankle under it bends like a sock; keep it on the foot up to its
  collar and let the sock above take the bend
  (`tools/blender/audit_8thbuild_anim.py` measures strain per region).
- **Pattern lines on a lofted mesh go in the shader**, not the faces:
  store a planar distance per vertex and threshold it (Build 8's sash).
  Faces cut along a diagonal come out jagged.
- **Windowed review renders:** `scenes/dev/build_compare.tscn` (in-game
  look, takes a `res://` .glb for a before/after) and
  `scenes/dev/model_cost.tscn` (render cost, v-sync off).
- **Animated poses must stay inside the ragdoll's joint limits.** A tackle
  can land on any frame and the ragdoll starts from the pose: Build 7's
  first new sprint went 50° back at the hip and started tackle_sweep's
  falls at 100 rad/s. Check a gait's hip, knee and ankle ranges against
  PhysicsRagdoll.BODIES before shipping it. **That includes the hinge's
  axis:** a hinge allows one axis only, and a forearm bent about any other
  (the upper arm rolled wrong by the arm IK) is snapped onto it in one
  tick. `joint_report` can't see it (it measures bend, not twist or
  off-axis). Build 7's gaits had elbows 50-84° off-axis: forearms at 43
  rad/s at the hand-off, while every joint read inside its limits. The
  rest pose's carrying angle means the elbow's plane doesn't hold the
  upper arm, so fit the swivel and roll together
  (`author_6thbuild_clips.solve_arm(..., hinge=True)`).
- **A rigid foot rolls over its toe tip, not the ball.** With no toe bone,
  a heel-off pivoting on the ball sank the toe 6 cm into the turf.
- **Ragdoll tackles:** `scenes/dev/scenario_batch.tscn -- --compare` runs real X, B and
  bump connects between running 6thbuild players and prints how every body
  fell. Its header holds the 2026-10-28 baseline.
- **Knocks on the feet:** `scenes/dev/contact_sweep.tscn` (collisions,
  broken and held-up tackles, glancing bumps, contested marks, by bearing,
  pace and stamina; `-- --model=7thbuild`, `-- --cases=N`). Run mark cases
  one at a time: `_live_ball()` reads the first ball in the scene. By 2026-11-18
  (7cd83d1) all 45 cases at once overflow Godot's message queue at spawn (signal 11 in `humanoid_rig.gd _ready`): run `--cases=` in
  chunks of six or so.
- **Compare `mark_cue_harness -- probe` by its printed summary, not its
  CSVs.** A run is repeatable, but the raw state on its `no_attempt` rows
  (presses after the ball has gone) shifts with any non-comment code change,
  even new `Tuning` constants alone (2026-11-18). Caught/missed, bands and
  the summary lines don't move.
- **A recording must not read what the screen's LOD left behind (2026-12-31).**
  The highlight recorder copied a body only when its skeleton updated, so a far
  player the animation LOD skipped was saved frozen: running players stood still
  in ~70% of frames, worst for the CPU. It now sets
  `PlayerAnimation.record_frame` for the frames it captures, reads every root
  after all processing, and writes one sample per 1/60 s of physics time,
  interpolating poses between renders, so playback needs no resampling (only
  older recordings do: `ReplayClip.keys_around`). Full rate cost 14.8 ms a frame
  in `ArmGuard` alone until it stopped re-reading the trunk for every test
  sphere. `replay_smooth_check.tscn` is the check; `highlight_perf.tscn` prices a
  frame. `scenes/dev/highlight_check.tscn` checks an export.
- **A score's kick is the last kick nobody has gathered, whoever took it.**
  The recorder used the scoring team's last kick, so a goal that came after
  a turnover, a mark or a ball carried over the line named an earlier kick
  and its distance (60 m for a 6 m scrap). Where the kicker is on the other
  side (a defender kicking through his own goal) the row has
  `facts.own_goal`. The 2026-11-10 rows 05, 10 and 11 look like that: an Away
  player's kick-in or carry heading for the end Away defends (read from the
  replay's ball track, not yet reproduced).
- **FULL_TEAM control hands a HumanBrain to whoever HOME gains the ball.** A
  scratch all-AI match has to set `Settings.player_control_mode` to
  SINGLE_PLAYER in memory first, or its HOME players stand frozen as "human".
- **A replay camera has to be deterministic per frame.** Scrubbing, looping
  and the exporter all jump about, so anything a camera "remembers" (where a
  goal clip stops following the ball) is found once per clip from the
  recorded frames, not as state carried frame to frame.
- Nobody in this project's history has had a live GUI session during an
  agent run. Anything about feel, framing or camera needs the user's eyes:
  say so rather than claiming it.
- Movement is camera-relative (HumanBrain), so any camera that turns by
  itself curls the player's run as it turns. The chase rig's automatic view
  holds the steering frame while the move stick is steady
  (`BroadcastCamera.steer_forward`); keep that if the auto view changes.
  FULL_SIDE reads the stick on the ground, not through the lens (up = far
  touchline, `_side_steer_yaw`), and a switch swing latches the frame once at
  its destination. `chase_camera_audit --mode=side` prints `SIDE_FRAME`;
  `steer_probe` prints per-frame frame jumps. `steer_states_probe` (a check) walks the ball-up, kick aim, set shot
  and goal-kick sweep with the stick held.
  The switch swing and ruck framing ease on a damped spring (`_spring_view`), not
  an exponential lerp, whose top speed is on frame one (a visible lurch).
  `chase_camera_audit` prints `SHAKE` lines for own-frame lens spikes (`--seed=N`).
  Measure the chase camera with `scenes/dev/chase_camera_audit.tscn`.
- Use `Ball.predicted_drop(height)` (drag, the landing shadow's model) for
  anything that picks players by where a kick comes down.
  `predicted_landing_position` ignores drag and was ~6 m out on kicks over
  15 m (`scenes/dev/switch_audit.tscn`).

- **contact_sweep's `hold` rows depend on object instance IDs (2026-12-08).** Idle life seeds its phase from `get_instance_id()`, so any change that shifts how many objects exist at load (a new script or autoload, even a refactor) moves those rows with no logic change. To check a change is neutral, set `rng.seed = 12345` in `PlayerAnimation._apply_idle_life` in both the clean tree and yours, run `cs.sh` on each and diff (the LOD change matched this way).

- **`scenes/dev/jump_probe.tscn` measures the Y leap** (peak, air time, pace kept in the air and on landing, time back to pace). 2026-12-08: peak 0.85 m at 0.42 s, 0.83 s in the air, the action locks you out for 0.95 s. The cue probe (`mark_cue_harness -- probe`) catch count moves by one delivery with leap physics changes (20/27 gated before, 19/27 after the momentum change), so compare its per-delivery rows, not only the total.

- **Every automatic switch goes through `FullGame._auto_switch_at_least(mode)` (2026-12-09).** OFF is 0, ASSISTED 1, FULL 2 (`Settings.AutoSwitch`'s comment is the definition). A new automatic hand-over must start with it, or OFF stops meaning OFF: two playtests (2026-12-07, 2026-12-09) reported "OFF still switches" because paths were gated one by one. `FullGame.human_switched(reason, from, to)` names every hand-over; `scenes/dev/switch_check.tscn` counts them by reason against what each mode allows (`-- --probe=1` asks each gate directly). Its timed runs bind the switch button explicitly: a headless run reads the user's own `user://settings.cfg` (the playtester has SWITCH PLAYER on L3), so D-pad left isn't bound unless the run binds it.
- **A separate input action is invisible to a rebind of its sibling.** LB's `switch_player_defence` is its own action, so rebinding SWITCH PLAYER to L3 left LB switching (playtest 2026-12-09). It is unbound by default now; if two actions can do the same thing, say so on the remap screen.
- **The right stick switches only while the switch button is held.** `Tuning.SWITCH_BARE_FLICK` (false) is the old bare flick in FULL-SIDE.
- **Check an animated pose against the ragdoll's hinges, not only its limits (2026-12-11).** Build 8's sprint holds the elbow at 128 deg (stop 120) and 29 deg off the hinge axis; the joint snapped it in one tick (94 deg overshoot). `PhysicsRagdoll.fit_hinges_to_limits` re-poses elbows and knees onto the hinge at the hand-off, and `limb_motion` carries limb velocity. A worst-of-21 sweep table moves ~20 rad/s between near-identical settings: read it as a band.
- **Foot planting (2026-12-11):** `FootPlanter` locks the planted sole point, not the ankle (the ankle is only low for a frame), carries the lock across heel/ball/toe rolls, and softens leg stretch in the solver; a hard reach clamp pops the thigh 20+ rad/s because a near-straight knee swings as the square root of the slack.
- **A sleeping ragdoll's drawn pose is cached relative to the skeleton (2026-12-12).** Moving the player (PlayerRagdoll `_begin_getup`) carried the whole lying body with it, 0.5 m and up to 178 degrees in one frame, until a body woke and the simulator re-published it. The physics bodies and their nodes never moved. The blend out of the ragdoll is now written by `PlayerRagdoll.apply_handback()` from a snapshot of the drawn pose. Waking the bodies only turns the permanent offset into a one-frame flash: the cache is refreshed in the physics callback, which always runs before the script that moves the player.
- **`Skeleton3D.get_bone_global_pose` is the pose before the simulator (2026-12-12).** The drawn pose of a ragdoll is only readable inside `skeleton_updated`; reading it from `_process` or after a frame gives the animation's pose, 1 m from the body, which looked like a get-up jolt of 79 degrees that did not exist. Any "is the skeleton following the ragdoll" check has to hook that signal and run windowed.
- **`Quaternion.slerp` picks the short way every frame (2026-12-12).** Blending a limb toward a clip that is moving it past the half-turn flips it sides in one frame (126 degrees on Build 6's leg). Keep the sign of the relative rotation continuous across frames and turn by axis and angle (`apply_handback`).
- **A world-space lock needs a teleport guard (2026-12-12).** `FootPlanter`'s stationary mode held ankle positions in world space and, after a stoppage moved an idle player 20 m, kept them at the old spot (feet 1 m sideways at waist height) for good. It resets when a hold is further than `MAX_HOLD_DISTANCE` (0.7 m) from where the clip's foot is.
- **A bone pose written over a bone the AnimationTree does not key stays written (2026-12-12).** The tree (deterministic mode) rewrites every track any clip has, every frame; the rest keep whatever was last set. On this skeleton all 18 bones have rotation tracks but only `Hips` has a position track, so a post-mix pass may write rotations freely and the hips' position, and must never write another bone's position (the first `apply_handback` did and left 8-37 mm of joint slack in the skeleton for good). Check with the track listing, not by eye: it is invisible in a still.
- **Lay a locomotion clip out by its own sweep speed (2026-12-12).** A stance foot stays put only if the clip's foot sweeps at the body's speed, and the blend is barycentric, so `PlayerAnimation._side_geometry` puts each back and side clip at (its sweep / `SPRINT_SPEED`) along the way it travels, repeats it out to `LOCO_SIDE_HULL`, and plays it faster only past the ring (cap `LOCO_SIDE_MAX_RATE`): any point inside the ring then sweeps exactly the body's speed. A slow clip (1.1 m/s under a 4 m/s body) cannot be rescued by stride rate (3.4x). `anim_audit` slip counts touchdown and lift-off frames too, so judge a row against jog 0.32 and sprint 0.76, not 0. Moving which clips sit where moves Build 8's tackle rows (ragdolls are built from the pose, so it is chaotic, no outcome flipped): regenerate the baseline and say so.
- **An additive crouch on an already crouched clip is a squat (2026-12-12).** The shepherd stance's 32 degree leg bend plus the lowest-foot hips drop suits the upright forward clips; on the new back and side clips (knees 32-99 degrees already) it gave 28 cm of hip bob, and scaling it down only moved the bob around. Over those clips `_crouch_on_ankles` lowers the hips by a constant (`LOCO_SIDE_SHEPHERD_DROP`) and solves the legs back to the clip's own ankles (`FootPlanter.place_ankle`).
- **Measure a new AI behaviour on the box score as well as the positions (2026-12-14).** The first off-ball flow looked right on every position number (defenders standing 85% to 25%, facing the ball 30% to 95%) and had cut an all-AI 300 s match from 35 kicks and 22 tackles to 4 to 21 kicks and 35 to 49 tackles: a man shadowed at 2 m was tackled the frame the ball arrived, every contest became a ball-up and every player went to the pack. `scenes/dev/off_ball_check.tscn` (seed, seconds, `--flow=0|1`, the `AIBrain.flow_*` numbers as switches) prints both on one line; a change is judged on kicks, tackles per kick, goals and marks per disposal first. What fixed it: a press delay (`AI_FLOW_PRESS_DELAY`, 0.7 s), a 3.5 m gap, weaker ball pulls, and handballs only inside 10 m when unpressured. Then scoring fell from 3.5 to 2.0 shots in 300 s: a man shadowing goal-side sits inside the 4 m `AI_PRESSURE_RADIUS` all the time, so no marked forward could shoot; a carrier is now pressured only by a man inside `AI_FLOW_PRESSURE_RADIUS` (3 m) and scoring came back. Any new defender behaviour needs that shot count checked. Run seeds in parallel processes (`--seed=N`), 150 s each is enough to rank settings, 300 s on six seeds to confirm.
- **A seed's box score is chaos, not a fixture (2026-12-19).** One extra call that touched a player's state, inside a debug print, moved a Build 9 seed from 5 tackles to 10, and the same config rerun moved another from 7 to 9. Judge a contact or tackle change on sums over 12 seeds or more (`off_ball_check --model=`), and split a change into its parts with temporary switches before blaming one: the contact-momentum rework's tackle drop came from one of its three parts only (`docs/MOTOR_CONTROL_AUDIT.md` §15d).
- **Closing the gap between the teams costs pass retention, and it was never in the position numbers (2026-12-14).** `ai_flow_check` (next gatherer of each targeted pass) read 70% kept, 26% turnovers with the old AI and 54% and 43% with the shadowing flow (59% and 36% with the matchups off). The ball is first gathered about 10 m from the named receiver either way, so it is not worse kicking, it is more opponents standing in that 10 m: the old 70% came from defenders who stood still 86% of the time. A wider shadow gap, a reaction lag, open-over-forward disposal weights, a bigger or smaller pressure radius, no second man at the ball and no handball gate each moved it by less than the noise (three seeds of 300 s, about 5 points); only dropping the matchups did. So the matchups are their own switch (`AI_FLOW_MATCHUPS`, off) and the next AI item is where a kick lands, not more tuning of the shadow. Judge a defender change on retention as well as the box score.
- **A brain that wants the body turned needs a hook, not a heading (2026-12-14).** A standing AI player faced whatever his last step left. `PlayerBrain.look_direction(controller)` (zero = no opinion) is read by `PlayerController._update_facing` only when no action is running and the player is not on the mark; `AIBrain` sets it with hysteresis (face the ball below 2.2 m/s, release above 3.2) so a player does not flip between facing the ball and his heading.
- **Screen tours: free nothing, wait for the wipe (2026-12-14).** `scripts/dev/ui_tour.gd` sets `get_tree().current_scene = null` so a screen that redirects with `change_scene_to_file` (the season summary with no season) cannot free the tour, and waits for `SceneWipe._tween` to end before the capture (a half-faded wipe read as a black screen). Capture the game window's own pixels (`get_viewport().get_texture().get_image()`), never the desktop. `--press=ui_down:10` scrolls a long list before the shot.
- **`scripts/dev/run_checks.ps1` is the one entry point for the exit-code checks (2026-12-14)** (`load_all_check`, `body_lab`, `mark_contest`, `switch`, `pass_lead`, `juke`, `fend`, `scenario_batch --compare`, `centre_square`, `siren_kick`, `play_on_banner`; `-Only`, `-TimeoutSeconds`). `load_all_check` loads every script, scene and resource and checks scene dependencies, so a typo in a file nothing boots still fails. `Settings.apply_display` (window mode, vsync, quality) does nothing on the headless display.
- **A rule about where players stand needs a wall and a check, not only a starting slot (2026-12-15).** The centre-square law was kept only by where `_reposition_kickoff` placed people; the off-ball flow's zone pull then walked the half-backs and half-forwards 35% of the way to the ball during a goal restart's 4 s wait, to the 25 m line and 1-3 m past it (playtest: "the players start moving inside the square"), and no check could see it. `GameState.centre_square_closed` is true from `_prepare_centre_bounce` to the toss; `AIBrain.centre_hold` keeps the AI on its slot and `FullGame._police_centre_square` puts anyone else back. `centre_square_check` samples every non-on-baller against the line (old config: 8 players, 2.6 m deep; now none; `--hold=0 --police=0` shows it can see a breach). A short bounce (2 s) never showed it: check the goal restart's wait too. Any new stoppage movement goes through that check.
- **CPU shooting is `AIBrain._think_carrying` plus `Tuning.AI_SHOT_*` by level (2027-01-01).** Range was a flat 45 m, so ELITE legs (55-64 m full kick; NORMAL 42-49) never used it. `shot_choice_check.tscn` measures it: `--reach`, `--cases` (staged decisions, in `run_checks`) and `--difficulty=N --seconds=S`. A dev run of a Full Game records the match over `highlights/_recording/match.replay` unless it clears `HighlightPrefs._full_match` (`transient` only stops preference writes), and must set the longest quarter or full time swaps the probe's scene out. **Nothing can be kicked or handballed while `PlayerController.is_disposal_held_up()`** (the catch clip, stun, a walk-back, a set-shot run-up), so a scripted kicker must neither decide nor count its hold down through it. The AI did, and the boot got only what was left of the charge (not backward momentum, as first thought): about one open-play pass kick in six, all mid-catch. Through its **own** kick or handball, though, it must hold the line and pace it struck it on: gating that too sent kickers running at goal mid-swing (2.9 m/s at release, not 0.6) and kicks past the man, which an under-charge count alone passes, so check release speed as well. `mark_pass_check.tscn` follows the kicks and ignores the saved character profile; a measurement in a snapshot copy with its own `config/name` also keeps off the player's saves. From HARD up the saved card also lifts HOME's CPU players (`RosterGenerator.quick_home_stats`), so a measurement pins `Settings.quick_difficulty`.
- **`is_protected()` does not mean "took a mark" (2026-12-15).** A free kick, a protected kick-in and an out on the full grant the same protection as a mark (`_award_possession_at`), so the siren kick fired for all of them (playtest: "keeps coming up"). Ask `can_take_goal_kick` (the `_legal_mark_set_shot` latch plus range) for "marked and in set-shot range"; `siren_kick_check` has each case, and its old-gate run fails five of them.
- **A tackle press is the tackler's to keep, not the frame's (2026-12-17).** B tackled only on frames it was still held with the carrier already inside 1.4 m, and its InputManager buffer was spent the frame after the press whatever the range; X's buffer was lost to any block longer than 0.12 s. `tackle_press_check` (a real HumanBrain, real `Input.action_press` on every action bound to the pad button) found 22 of 80 presses with the carrier coming into reach doing nothing: B a beat early (2.6-3.4 m) and any press during a stun. The press is now latched on `HumanBrain` (it moves with a switch), waits out a block up to `TACKLE_PRESS_BLOCK_HOLD` and then `TACKLE_PRESS_BUFFER` for reach; a free kick still comes only from the press itself. Not latched while carrying (B kicks, X handballs) or for an X spent on a running mark. The AI path is untouched, so all-AI box scores are identical before and after; any human-input change needs a check that drives the real buttons, because all-AI matches can't see it.
- **Judge a camera change on the frames it owns, and expect the matches to differ (2026-12-17).** The same seed gives a different all-AI match once the 3rd-person camera behaves differently, so whole-run shake numbers (swamped by restart glides and the ruck framing's swings) can't compare an old and a new automatic view. `chase_camera_audit` now prints CHASE_OWN (shake only on frames with no switch swing, glide or restart) and CHASE_TARGET (view against ball or goals, settle time after a target change, how far `steer_forward` followed the turn); run six seeds of 90 s (`--seed=N`, `--worst=N` lists the worst frames and the rig's state). A faster swing is lens acceleration by geometry (the lens orbits ~9 m out), so cap the swing's acceleration (`CAM_AUTO_TARGET_MAX_ACCEL`) rather than lowering the spring: that kept the shake p99 under ~100 with no overshoot. Zero the automatic swing's speed on any frame something else turns the view, or it resumes with speed banked from before a ruck.
- **Match export (2026-12-22): `MatchRecorder` listens, `FullGame.match_event` reports FullGame's own decisions.** The recorder connects to PlayerController's signals before FullGame's own handlers (they flip the phase to STOPPAGE), samples bodies at 10 Hz of accumulated physics delta (a paused tree adds nothing), and writes JSON from a worker thread through a `.tmp` rename. `match_export_sim.tscn` plays a short all-AI match and exports it; `match_export_selftest.tscn` checks the file (ids, frame width, t, bounds, score counts, 12 m/s except around the game's own teleports). Gotcha: launched from the Claude desktop app, `DirAccess.make_dir*` through the `user://` junction fails with error 32 while the junction's real target path works, so both dev scenes write to `<project>/userdata/match_exports` (`MatchRecorder.export_dir`).
- **The move stick's frame must never jump (3rd person, 2026-12-22).** `BroadcastCamera.steer_forward()` is what `HumanBrain` reads the stick against. It is held while the automatic swing turns the view with a steady stick; when the swing ended it used to snap to the camera (a 40-180 degree flip of the run direction). Now a modest gap eases at `CAM_STEER_CATCHUP_RATE`, a gap past `CAM_STEER_HOLD_ANGLE` is held, and switches, recentres, set shots and goal-kick sweeps resync (`_steer_resync`). Measure with `scenes/dev/steer_probe.tscn -- --stick=up|diag|right [--mode=side]`: `STEER_FRAME jumps>1.5deg` should be 0 outside a switch swing.
- **Inverted faces are invisible in the game and visible in Blender (2026-12-23).** `player_kit.gdshader` is `cull_back`; Blender's Workbench render is not. Hair tufts wound the wrong way and a bmesh "flip the face patches" step that caught the back of the hair shell both read fine in Blender and showed the sky through the head in game. Judge head and hair changes with `build_compare` `head_*` shots, and `build_9thbuild_check.py` fails on back-of-head faces pointing inward.
- **A get-up clip's lying point is the last frame the hips are within 4 cm of the floor (2026-12-23).** A clip that starts lying and then rolls (`getup_roll`) would have its roll skipped; list it in `PlayerAnimation.GETUP_FROM_START`. Check which clip every downed body plays with `getup_check.tscn`.
- **Tighter ragdoll joint limits made the wrong-way bend worse (2026-12-23).** `ragdoll_joint_check.tscn` (tackle sweep + push ladder): the elbow went to -36 degrees at the -25 limit, -66 at -8; a spin guard and doubled Jolt steps did not help either. Treat the thresholds there as a regression line.
- **Air steering is ballistic (2026-12-23).** The ground locomotion kept full authority off the ground (the backpedal/standstill branches set `_heading` to the stick every frame), so a player leaping for a mark could be redirected at will: the "running in the air, helicopter" playtest note. `_update_airborne_locomotion` keeps the horizontal speed and bends it only at `AIR_ACCELERATION` (`Tuning.AIR_BALLISTIC`, `air_steer_check`).
- **A tackle from behind can never "hold" on closing speed alone (2026-12-23).** `TackleBalance` reads closing speed and squareness; from behind squareness is 0, so a Lunge needs about 8.4 m/s of closing speed, which a body a stride behind a runner never has. Playtest: "right next to the player and it still isn't successful". `PlayerController._wrap_assist` (human tacklers only, `TACKLE_WRAP_ASSIST_*`) scales the carrier's share down within arm's reach of a non-sprinting carrier; `tackle_adjacent_check` shows it (assist off: chase wraps all "broke").
- **A tackle on a `TACKLE_CONTEST_MODELS` body is a fight, not a tick (2027-01-02).** `TackleContest` (pure, deterministic: grip against an inverted-pendulum balance) decides it over up to 1.8 s, so `last_tackle` says held or broke only once `resolved` is true: a check that reads it on contact sees nothing. `tackle_variety_check` is the sweep; `tackle_contest_shots` (windowed) the pictures. Three things only the pictures showed: the ball in the carrier's hands is a body the tackler's capsule stops against (a metre short, arms at air); a pose with an upper arm past the ragdoll's 75 degree shoulder is flung wide when physics takes it; and a ragdoll starts two ticks after `begin()`, so a pose dropped before then (a dive) has already stood up.
- **A dead ball coasts.** After a boundary call the ball goes `set_unplayable(true)` (the goal's pattern) instead of `lock_at`, so it keeps rolling for the pause; the restart repositions it (`OUT_OF_BOUNDS_BALL_COASTS`, `oob_coast_check`).
- **The AI ruckman taps (`AIBrain.wants_hit_out`).** Before, only a human ever pressed a hit-out, so a ball-up was the human's alone (`ruck_ai_check`). AI passes shorter than `AI_KICK_MIN` are handballs, never kicks.
- **Model iteration loop (2026-12-24).** The Build 9 mesh script is deterministic and takes 17 s: run `build_9thbuild_mesh.py` (no `--save`) then `render_9thbuild_review.py -- OUT --close` in one Blender call for EEVEE close-ups, `compare_reference.py` for the outline, and only then the 7-minute save/check/export/import chain and a windowed `build_compare`. A hair shell that drops whole rows below the hairline steps; slide the edge vertices up the scalp instead.
- **A mark is its own entitlement to a kick after the siren (2026-12-28).** `_after_siren_candidate` used to ask `is_protected()`, the 5 s `MARK_HOLD_DURATION` hold, but the walk back, Y's camera sweep and the aim easily outlast it, so a mark taken in range before the siren could not be kicked. The mark now carries `_legal_mark_age` and counts for `SET_SHOT_CLOCK` while the player stays near the spot (`holds_set_shot_mark`); Y restarts the set-shot clock (`begin_set_shot_clock`). `siren_kick_check` plays every kick case out to the quarter's end (Q1-Q4 and the final siren), including a mark taken 6, 12 and 25 s before.
- **Hand the human the ruckman when the ruckmen are in place, not at the whistle (2026-12-28).** `_begin_ruck_contest` teleports them onto the spot about 2 s after the call; the old hand-over ran at the call, so the view switched to a man who was still across the ground. `_begin_ruck_handover` waits `RUCK_HANDOVER_DELAY` after they are placed. `ruck_handover_check`.
- **An AI player's "armed" state must be cleared by `update()`, not by the one method that is only polled when it matters (2026-12-28).** `AIBrain._ruck_tapped` was reset inside `wants_hit_out()`, which only runs while he is a ruck contestant, so after the first tap of a match the AI ruckman never leapt again. A contestant also stands where the umpire put him, faces the ball and leaps timed to its top (`_think_ruck_contest`); and `_resolve_hit_out` lets a rival palm that was airborne at the same time and nearer the ball beat the tap (`_ruck_tap_beaten`), one tap per ball. `ruck_contest_check` presses at 0.0 to 1.0 s after the toss.
- **Fend and juke as animation on an untouched contest (2026-12-28).** The juke's cut, pace and slip windows are the controller's and did not change; `PlayerAnimation._apply_juke_step` (after the foot planter and the brake, 8thbuild/9thbuild only) plants the cut-side foot out wide in the world and lets go as the hips go past it (the planted foot at a sprint's 6 m/s lateral is left behind in ~0.1 s, so the release is distance-based, not only timed). The fend goes out on the opponent's side (`_pick_fend_side` looks `FEND_SIDE_LOOK` out, because a press is often made before he is inside the arm's own range, and the hand is held once chosen) and the shove lands when the palm gets there; the knocked-back defender keeps his heading while `_shove_push_timer` runs, or he spins round to face where he is going. `juke_step_check`, `fend_check`; `juke_fend_shots.tscn` makes the contact sheets.
- **The juke is a side step, not a turn (2026-12-29, `Tuning.JUKE_SIDESTEP`).** Turning the heading 60 degrees read as "just a change of direction" however the legs moved, because the body followed the heading. Now `PlayerController._sidestep_run` keeps the heading and the facing on the run and adds a lateral push (eased, `JUKE_STEP_LATERAL` m) once the foot opposite the cut is planted (`JUKE_STEP_PLANT`), and the animation plants that opposite foot. It only runs for models that play the step (`PlayerAnimation.juke_step_model`, stored per cut in `_evade_sidestep`): physics that moves a body sideways with no stepping foot would look like skating, so Build 7 keeps the old turn. `evade_slips` uses the side step's own window then. The checks read where the body ended up across the run and that its yaw never moved, not the cut angle.
- **The fend lands on the chest and holds (2026-12-29, `Tuning.FEND_LOCK`).** The old fend shoved on the first frame the arm was out, so the hand was still in the air when he flew back. Now `_update_fend_contact` lands only when `PlayerAnimation.fend_palm_gap()` (palm to the chest surface the IK reaches for) is within `FEND_PALM_TOUCH`, then `_begin_fend_hold`/`receive_fend_hold`: he is arrested in `FEND_ARREST_TIME` (`fend_hold_speed`: closing speed to 0), walked back along the carrier-to-him line (peak `FEND_PUSH_BACK`) for `FEND_LOCK_TIME`, and the carrier is held to his back speed (not through him). Both sides skip `_react_to_body_contact` / `_exchange_contact_momentum` for the pair and `_shove_free()` is false while held, or Build 9's recovery steps cancel the push (it moved 0.46 m against 1.84). `take_knock(..., arms=false)`: the held man's arms must not rise onto the carrier's (it looked like a clinch). `fend_check _case_hold` asserts landed / arrested in under 14 frames / palm on the chest for 70% of the hold / peak and walked-back distance / faced the carrier. When the time is up the palm lets go on a last shove (`fend_release_push`, `FEND_RELEASE_PUSH`/`_TIME`) so the gap is open and the hand is clear of his chest, not just a hold that stops (`fend_check` asserts it adds at least 0.2 m). Camera for the capture is on the carrier's left (`compare_demo.gd --camx -6.6`): from the other side his own body hides the arm.
- **The ruckmen face each other and meet in the air (2026-12-29, `RUCK_FACE_EACH_OTHER`, `RUCK_MEET`).** `_begin_ruck_contest` used to leave both facing the same way side by side, so the leaps were parallel and `_ruck_collide` only jostled after the tap. `PlayerController.face_direction` (sets `_heading` too: `face_toward` alone is undone by `_update_facing`) turns them across the spot, `AIBrain._think_ruck_contest` looks at the rival, `_ruck_reach` adds a `RUCK_MEET_SPEED` drive into him, and inside `RUCK_MEET_CONTACT` `_ruck_air_collide` knocks each back once (`arms=false`, the arms are for the tap). **Leaps are committed (same day, after the first video: "the ruck in black does a 360 in the air, arms go inside and around his body"):** the drift that put the palm under the ball outlived the tap and `_update_locomotion` turned him to face it (a half turn in the air), and the hit on the physics ragdoll let loose arms through the trunk. Now `_ruck_flight` (first branch of `_update_locomotion` for HIT_OUT) never touches the heading and brakes the drift at `RUCK_MEET_BRAKE`; `_begin_hit_out` faces the rival and `face_direction` also sets `_wish_dir` (an idle body pivots to its last wish: a stale AI wish turned the black man 43 degrees at take-off); `_ruck_air_knock` throws each man back `RUCK_MEET_PUSH` m/s (dying away at `RUCK_MEET_RECOIL_BRAKE`) and puts the trunk on physics through `take_knock` with `arms` false and the hit scaled by `RUCK_MEET_REACT`. **The sway-only version (first video) read as no collision (2026-12-30: "the rucks look like they do not collide"), so the physics trunk is back with the arms still on the hit-out clip; the heading lock, not the ragdoll, is what had stopped the spinning.** A bigger recoil also moves the palm off the ball: past about 2.2 m/s the 0.30 s press stopped tapping at all, so the push is a compromise between a visible hit and a tap that still lands. `ruck_contest_check` measures it: no turn of more than 30 degrees during a leap, no hand inside the trunk or behind the back (0.30 m). Who taps is still the palm on the ball (`_ruck_tap_beaten`), never a roll: `ruck_contest_check` prints the first tap taker, the AI wins most (HOME 1 of 8 before this change too, it follows the AI's aim draw).

- **The frame rate is limited by the CPU, not the GPU (2027-01-02).** `perf_probe.tscn` headless with `--fixed-fps 60` gives the CPU cost of a frame (9th Build, five other headless runs going, so pessimistic): about 30 ms was mostly player logic and physics plus animation. Two fixes took it to about 19 (p99 38 to 26): the highlight recorder no longer makes all 36 animate on every frame it captures (`HighlightTable.LOD_POSES`, `--lodposes=0` for the old way), and far bodies on one LOD step now redraw on different frames (together, the worst frame cost what drawing everyone did). ArmGuard is about 4 ms (`--armguard=0`). The GPU sits at 20-35% load, clocked down, so frame-queue and swapchain settings buy no latency until a frame fits 16.7 ms. Capturing at 30 Hz for everyone was tried first and rejected: heavy and light frames alternated.
- **A camera that glides per frame shivers the player on a fast display (2026-12-28).** Bodies move on the 60 Hz physics tick, a focus spring run every rendered frame glides, so on 144 Hz 58% of frames have no tick and the player shakes about the screen by a few pixels. `BroadcastCamera._update_focus` now runs only on frames with a tick, for the time the ticks covered (`CAM_FOCUS_ON_TICK`); rotation, arm and FOV stay per frame. Measure with `camera_judder_probe.tscn --fixed-fps 144 -- --mode=chase|side` (windowed): on-screen jitter rms 4.8 px to 0.7 px, side mount 0.07. Real physics interpolation was not turned on: PlayerAnimation moves the carried ball and others move nodes in `_process`, which interpolation would flicker.
- **Chase vs side frame rate is the animation LOD (2026-12-28).** The LOD distances suited the far side mount; from the chase camera most players were inside the near distance and animated at full rate (about 27 body-updates a frame against 10 from the side). Now 24 / 55 m and an off-screen runner is every 4th frame (`ANIM_LOD_OFFSCREEN`), about 15. `camera_judder_probe` prints the bodies per LOD step; use that, not frame times, when the machine is shared (OBS or another Godot run swung the same scene between 20 and 80 ms): read the count, and A/B with `--noanim` only in back-to-back pairs. `get_nodes_in_group(&"players")` is empty now, so a probe that uses it silently does nothing: iterate `PlayerRegistry.all()`. `PlayerAnimation.lod_mode_flips` counts the switches between engine and manual processing (about 10 a second in chase with or without the off-screen rule, 6 from the side); I did not measure what one costs, so keep an eye on it if a LOD rule ever flips bodies at the screen edge.
- **Waking an LOD'd tree resets it, so wake before you travel (2026-12-29, `PlayerAnimation._lod_wake`).** Setting the AnimationTree's `callback_mode_process` back from manual re-activates it and drops it into its start state (`locomotion`). `play_action` used to travel the clip and then let the next frame's LOD wake-up do the switch, so a far or off-screen AI body that began an action stood in `locomotion` for all of it: the AI ruckman's hit-out never raised its arm (palm 1.4 m under the ball, no tap, `ruck_ai_check`), and any far kick, mark or tackle would have played no clip. Anything that travels or starts a state calls `_lod_wake()` first. The checks run on the saved camera settings, so a far camera exposed it where the default did not; ruck checks now pin difficulty and seed the RNG.
- **A fend's palm must land ON the shirt, not in it (2026-12-30, `FEND_PALM_STANDOFF`, `FEND_PALM_DROP`).** `PlayerAnimation._fend_arm` aimed the IK wrist at the chest *bone* plus `CONTACT_HANDS_SURFACE`; the hand is a hand's length beyond the wrist, so from behind the carrier the fingers were inside his jersey for most of the hold ("I literally see the hand go inside his chest"). The wrist now stops `FEND_PALM_STANDOFF` further out, on the side of the chest that faces the carrier and `FEND_PALM_DROP` below the collarbone, and `fend_check` fails if the hand gets within 0.15 m of the chest bone (`palm_min`). Strike models only. Judge it from the angle behind the carrier: from the front the hand hides behind the forearm either way. The ruck check also starts every trial with both men unstunned: a bump during the last trial's chase carried a 2 s stun into the next one.
- **A pad must always be able to leave an edit mode (2026-12-28).** Career's NAME row hands the keyboard to a hidden LineEdit, which ignores a pad, and the screen then ignored everything else: a controller that pressed A on the first row was stuck. Any pad press, Esc or Start now ends it. Same screen family: `ui_accept` alone did not fire for a pad's A on the full-time screens, so RETURN TO MENU was unreachable; `CareerMatchEndScreen.is_accept_press` also reads `confirm` and the raw A press.
- **The stick's frame always follows the camera, slowly (2026-12-28).** Holding it outright while the automatic swing turned, and for any gap over 120 degrees, left a run on its old line (steer_probe: the frame 130 to 165 degrees off the lens for a whole run). It now eases at up to `CAM_STEER_CATCHUP_RATE`, slower as the gap closes; `steer_probe` jumps over 1.5 degrees went 21 to 0 for stick right.
- **Contact reactions must run on the time a pass covers, not on one tick (2026-12-30, `PlayerAnimation._lod_pass_delta`).** Far AI bodies get their post-mix passes (`_apply_contact_reaction` and what it calls) only every 2nd or 4th frame, and `delta` handed down is still one tick, so a tilt or palm envelope on `delta` ran 4x slow for them (a ruckman 30 m away leaned for 0.5 s instead of 0.13 s). `_lod_update` sets `_lod_pass_delta` to the time the coming pass covers; `_apply_fend_held` and `_apply_ruck_contact` use it. Anything new in that group does too, and a probe that watches a far man turns `lod_enabled` off for him.
- **A physics trunk alone makes a 0-5 degree lean, so the visible hit is an animated spine rock (2026-12-30).** `take_knock` puts the push on the physics trunk, but the legs hold the hips and the trunk follows the animated pose with about a 70 ms lag, so for the real-footage 10-15 degrees at 0.1 s (`docs/REAL_AFL_CONTACT_2026.md`) `_apply_fend_held` (`_held_rock`) and `_apply_ruck_contact` (`_ruck_tilt`) turn the lean bone themselves, scaled by the closing speed. The capsules also give the pair an inelastic exchange of their own (`_exchange_contact_momentum`, 0.7 m/s over 1.5 m/s of closing speed): keep a scripted squeeze under `BODY_CONTACT_REACT_SPEED` or both react twice. A ruck's meeting velocity is nearly all drive and sideways toward the ball, so it is given the mass-weighted common velocity (`RUCK_MEET_COMMON`, capped), not a recoil along the contact line (a recoil is what threw them 2.4 m apart).
- **Measure contact with `fend_contact_probe` and `ruck_contact_probe`, read a flat palm from the surface (2026-12-30).** A hand's wrist sits a palm's length behind its surface, so "hand inside him" means the surface and fingertips (`FEND_PALM_THICK`, `CatchReach.palm_basis`), not the wrist, and the first 3 to 5 frames after landing always overlap (the carrier is arrested over `FEND_ARREST_TIME`, 12-17 cm, and the hand lags): `fend_check` reads `palm_min` only after landing plus 6 frames. In a ruck the two are often 0.4 m apart in height, so an arm target is a point on the other man's flank within the arm's reach (it fades out beyond), not his chest.
