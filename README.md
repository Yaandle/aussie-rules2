# Aussie Rules 2

A realistic 3D Aussie Rules football game built in **Godot 4.6** with Jolt
physics.

Contests are physically simulated. Kicking, marking, tackling, spoiling,
smothering and ruck contests come from player movement, timing, positioning
and physics, never from a dice roll.

**Status:** a full 18-a-side match. AI runs every player you're not
controlling. There's a real clock and quarters, and goal/behind restarts.
Kicking, handballing, bouncing, marking, tackling, spoiling, smothering,
bumping and ruck contests are all physically resolved. Umpiring covers
holding the ball, running too far, off-the-ball free kicks and 50 m
penalties. Tackles and bumps hand the players to an **active ragdoll**, and a
tackle that lands holds or breaks on a trained tackle model. A carrier can
fend a tackler off, and a contested mark goes to the player with the best
timing, position, hand height and body. There's also a
**Career** mode: create a player and play a season with a ladder, fixture,
roster and stats. A solo **Kick-to-Kick** mode has kicking, marking and
tackling coaches. Players use an imported Blender model with 26 clips, and
the two ovals are generated in Blender. A scoreboard card in the corner of
the screen and the ground's own board (seven-segment at the park, hung number
tiles at the bush oval) show goals, behinds and total for each side. Sound is
still synthesized in code.

![Screenshot](assets/textures/images/screenshot.png)

- [Run](#run)
- [Feature demos](#feature-demos): [marking](#marking), [tackling](#tackling), [ruck](#ruck), [kicking](#kicking)
- [Architecture](#architecture)
- [Architectural principles](#architectural-principles)
- [Controls](#controls)
- [Project layout](#project-layout)
- [Dev tools](#dev-tools)
- [Git branch guide](#git-branch-guide)

The rules as implemented are in
[docs/RULES_REFERENCE.md](docs/RULES_REFERENCE.md). The engineering notes are
in [docs/LESSONS.md](docs/LESSONS.md).

## Run

### Windows: play the game

1. Go to the [latest release](https://github.com/Yaandle/aussie-rules2/releases).
2. Download **`Aussie-Rules-2-v1.5.0-Windows.zip`**.
3. Extract the ZIP, open its `builds` folder and run **`Aussie Rules 2.exe`**.
4. Select **FULL GAME** or **CAREER** from the main menu.

No Godot, Python, Git or other setup is needed. What's in each release is
in [docs/RELEASE_NOTES.md](docs/RELEASE_NOTES.md).

### Development: Godot editor

1. Install **Godot 4.6+**.
2. Clone the repository:

```powershell
git clone https://github.com/Yaandle/aussie-rules2.git
```

3. In Godot, choose **Import**, open the project's `project.godot`, then
   press **Play Project**.

### Development: PowerShell

```powershell
& "C:\Godot\Godot_v4.6-stable_win64_console.exe" --path "F:\dev\aussie-rules2"
```

Use your own Godot path and project path. No build step is needed.


## Feature demos

Each demo was recorded by `scenes/dev/demo_recorder.tscn` on the game's own
grounds (marking and tackling on the bush oval, the ruck and the kick on the
park) under the match's sun. It runs the real gameplay code on real players,
not canned poses. The recorder only presses the buttons and moves the
camera; its header lists the staging. Clean 1600×900, 30 fps video copies were archived out of the repo
(2026-12-11; regenerate with the recorder), and `docs/media/demos.json` describes each
one.

### Marking

![Marking demo](docs/media/marking.gif)

There are three ways to take a mark. Each trades reach against commitment.

| Mark | Keyboard | Pad | What it does |
|---|---|---|---|
| **Safe** | `G` (hold) | A (hold) | The high-percentage mark: on the chest, or a small jump when the ball is going over your hands. Widest reach. |
| **Running** | `Q` (tap) | X (tap) | Takes it in stride without breaking your run. The hands stay out for a quarter of a second after the tap. Tighter reach. |
| **Aggressive** | `H` (tap) | Y (tap) | Commits you to a leap the instant you press. It catches at the top of the jump, 0.4 s later. |
| Spoil | `P` (tap) | LT (tap) | Punches the ball off its line instead of catching it. |
| Fist | `J` (tap) | RB (tap) | In a mark contest: the ruck tap's leap, then a punch that sends the ball away at 9 m/s, toward the right stick if it's held. |

- **One prompt.** A badge over your player's head shows the mark that fits
  right now, chosen from your speed and where the ball is. Once you press,
  it shows the button you pressed.
- **Timing ring.** A ring closes in on the badge. It lands at the moment to
  press, timed from the ball's real flight. That's the same number the catch
  is graded on (`PlayerController.mark_timing_offset`). With the current
  `GATED` cue, the Aggressive ring won't finish until the leap can reach the
  ball.
- **Hands on the ball.** Reach is measured from where the hands take a mark
  (`CatchPoint`, in front of the chest) and is about an arm's length: 1.2 m
  for Safe, 1.0 m for Running, 1.1 m for Aggressive. You have to get to
  the ball. Holding Safe early only plants you in the last 0.3 s, so you
  can hold it while running onto the drop. A Running tap and an Aggressive
  leap each take the ball on any frame of their catch window, and a caught
  ball travels into the hands rather than appearing in them.
- **Timing sets reach.** A press inside the ideal window gets full reach. A
  press in the contested window gets less, and a press outside it gets none.
  The catch then checks the ball's real position against that reach. The
  ball collides with bodies, so a leap at the wrong moment can knock it away.
- **Contested marks.** When more than one player goes for the same ball,
  `MarkContest` rates each of them on four reads of the real contest: timing
  (the same press offset as above), position (hands to ball), height (how
  high the hands are, so stature, the leap and the Jump attribute all count)
  and body (mass times the run at the ball). Only the highest-rated
  player's hands close. It's evaluated, never rolled: the same contest goes
  the same way every time. The weights are hand-set, not trained.
- **Timing assist (optional, off by default).** Settings → HUD STYLE →
  MARKING → TIMING ASSIST slows the game to 0.4× from 0.6 s before the press
  instant and draws the ball's height against time over your player, with
  the press window marked. It shows the cue; it doesn't change how a mark is
  judged.
- **Legal mark.** A kick that has travelled 15 m and is caught is a mark.
  You're protected, and you walk back 7.5 m off the mark before a set shot.

### Tackling

![Tackling demo](docs/media/tackling.gif)

| Tackle | Keyboard | Pad | What it does |
|---|---|---|---|
| **Wrap (Lunge)** | `Q` (tap) | X (tap) | The commitment tackle. At arm's length it always lands; from further out it dashes at a carrier within 2.2 m. If it holds and the tackler drives through (side-on, from behind, or heavier), the tackler wraps their arms round the waist and both go down. An even head-on hit knocks the carrier over on their own. A heavier carrier running into it keeps their feet and is held up. |
| **Sling (Slide)** | `E` (hold) | B (hold) | Steps in, or dives at a carrier just out of reach. A soft hit holds them up with both players standing. A hard hit slings them to the ground while the tackler stays up. Head-on with neither winning, both stay on their feet, wrapped up and held. |
| **Bump (off the ball)** | `E` (tap) | B (tap) | With nobody's ball to tackle and the ball loose or in the air within 5 m: alongside an opponent it's a shoulder nudge off their line; closing on one head-on it's a hip-and-shoulder that knocks them back, or down on the ragdoll if they run onto it. Legal, so never a free kick. |
| **Fend off** | `J` (tap, carrying) | RB (tap, carrying) | The "don't argue": a straight arm for 0.45 s. A tackle that lands in that time from inside 100° of where you're facing has its balance loss `b` cut by 35%, so more tackles break, and a tackler who is broken is shoved back. A soft or glancing tackle breaks; a hard square one still holds; from behind it does nothing. |
| **Hit stick (Bump)** | `L` + arrow tap | LB + right-stick flick | Dashes in the flick's direction, with a little homing. A clean hit on a carrier running onto it spills the ball, throws the carrier and sends the bumper diving after them. A whiff sends the bumper stumbling. |
| **Juke** | `L` + arrow tap sideways (carrying, running) | LB + right-stick flick sideways (carrying, running) | A hard 60° cut off the run for 0.3 s at 85% pace. A tackle that lands from 0.04 s to 0.26 s into the cut, from in front or the side and not from the side you cut into, whiffs, and a tackler who whiffs is stunned. Too early or too late it's just a turn; a tackler behind you still gets there. 1 s cooldown. |
| **Spin** | `L` + arrow tap back (carrying, running) | LB + right-stick flick back (carrying, running) | The body turns a full circle while the run curves 35° away from the nearest defender, at 70% pace, for 0.5 s. A tackle landing from 0.08 s to 0.40 s in has its balance loss cut by 55% from any direction and is judged as a strip, so it breaks. A mistimed spin is half a second of lost pace. 2.5 s cooldown. |

The juke and spin need LB held (`L` on the keyboard), the same button as the
hit stick: LB + flick is a bump without the ball and a juke or spin with it. A
bare right-stick flick only moves the camera, and while LB is held with the
ball the right stick doesn't move the camera at all. (Before 2026-12-17 a bare
flick juked; `Tuning.JUKE_NEEDS_LB := false` brings that back.)

How a tackle is decided:

1. **Did it land?** The tackle must reach the carrier with enough closing
   speed and from a square enough angle. A missed lunge only costs a short
   cooldown. A missed slide stuns you.
2. **Does it hold?** `TackleBalance` reads the contact: closing speed,
   squareness and the two players' mass ratio. From those it computes a
   balance loss `b` using the logistic-regression formula. Its weights were
   trained on the ML page (LR, then GA) and stored in
   `data/ml/tackle_weights.json`. The carrier's share is `p(break) = 1 − b`.
   The tackle breaks if that's past a fixed threshold (wrap 0.5, sling
   0.95; a fended sling is judged on the wrap's 0.5). It's evaluated, never
   rolled: the same hit gives the same result every time.
3. **Who wins the collision?** The pair's common velocity along the hit
   line, weighted by mass, says whether the tackler drives the carrier
   back, neither moves the other, or the carrier runs on into the tackle.
   That picks the outcome: held up standing, knocked over alone, slung, or
   wrapped and taken down together.
4. **How do they fall?** `b` sets how hard the ragdoll's muscles fight to
   stay up (`1 − b`). The push goes along the hit line. Where the body ends
   up is where the player is. A carrier held up standing absorbs the hit on
   the ragdoll with strong muscles and keeps their feet.
5. **What's the ruling?** If the carrier had prior opportunity (0.5 s), it's
   holding the ball and a free kick. If not, it's a ball-up. Tackling or
   bumping a player without the ball is a free kick to them. Hitting a player
   protected by a mark or free kick gives away a 50 m penalty.

The AI's only tackle is the sling. Since 2026-11-11 it goes on the ragdoll
too, against a human or another AI player (`Tuning.TACKLE_RAGDOLL_AI_V_AI`).

### Ruck

![Ruck demo](docs/media/ruck.gif)

| Action | Keyboard | Pad |
|---|---|---|
| Hit-out (ruck contest only) | `J` | RB |
| Aim the tap | arrow keys | right stick |

- **One contest, three restarts.** Centre bounces, field ball-ups and
  boundary throw-ins all go through the same contest.
  `FullGame._begin_ruck_contest` decides where it happens and who contests
  it. `PlayerController` only knows how to contest one.
- **Two ruckmen.** Only the two nominated players may play the ball. The
  players around the contest hold their positions until the tap lands or
  the 2 s window ends.
- **Your timing.** Pressing RB with the ball in range jumps at once. An
  early press, during the umpire's throw-up, is held until the ball slows
  near its peak, so you never leap under a ball that's still rising.
- **A palm, not a catch.** The hit-out sends the ball off the palm at 6 m/s
  (plus 1.5 m/s of lift), toward the right stick if you're holding it.
  Otherwise it goes toward the left stick, and failing that, straight
  ahead. It first lands about 6 m away, which lets a ruckman tap to a
  runner.

### Kicking

![Kicking demo](docs/media/kicking.gif)

| Action | Keyboard / mouse | Pad |
|---|---|---|
| Kick stance: hold to aim and charge | Right mouse (or `K`) | LT (hold) |
| Kick: aimed, while in stance | Left mouse (or `F`) | RT |
| Hip-fire: quick and less accurate | Left mouse (or `F`) without stance | RT without LT |
| Line up a set shot after a mark | `X` | Y |
| Handball, toward the move direction | `Q` | X |
| Bounce, at least every 30 m of running | `Space` | B |
| Snap or banana: hold while kicking | `L` | LB |
| Smother an opponent's kick | `J` | RB |

- **Stance, then strike.** Holding the stance charges the kick and draws
  the predicted flight. Releasing without kicking cancels it. A hip-fire
  kicks at fixed power with up to 20° of scatter.
- **A drop punt.** The ball is dropped, the leg swings straight and the
  foot is pointed. The boot meets the ball about 0.95 m in front of the
  player. The contact moment comes from `Tuning.ACTION_CONTACT`, and the
  clip is lined up to it.
- **The ball does the rest.** A kick is an impulse with end-over-end
  backspin, from 13 m/s for a stab pass to 24 m/s for a full drop punt. The
  ball is a `RigidBody3D` with a prolate-spheroid hull, so bounces are
  erratic. In flight, `v²` air drag gives the lazy-up, steep-down arc, and
  Magnus force lets spin curve the flight.
- **Snap and banana.** With LB held, a kick aimed 45° or more across the
  body is a snap: flatter, softer, hooking hard off the inside of the boot.
  Any other kick with LB held is a banana, which bends the other way.
- **Set shot.** After a mark within 55 m of goal, lining up the shot walks
  the kicker back to pace out a run-up. The kick button then starts a short
  walk-to-jog run-up, and the kick happens at the end of it.


## Architecture

This section started from the project's first sketchbook diagrams of the
technical architecture. It was checked against the code on 2026-10-29. It has
five parts, one for each layer of a frame.

### 1. Game loop (gameplay)

```mermaid
flowchart LR
    Brain["Brain<br/>Human / AI / Command"] -- intent --> PC["PlayerController<br/>movement · actions · contests"]
    PC -- signals --> Mode["Match / Mode controller<br/>full_game · kick_to_kick"]
    Mode --> Rules["Rules / officiating<br/>free kick · 50 m · ball dead"]
    PC <--> State[("Gameplay state<br/>GameState · MatchState · ControlMode<br/>Ball · PlayerRegistry · CareerProfile")]
    ML["ML models<br/>TackleBalance · MarkCueModel"] -.-> PC
```

| Part | Where | What it owns |
|---|---|---|
| Match / Mode controller | `scripts/modes/full_game.gd`, `kick_to_kick.gd` | Phases and stoppages, scoring, free kicks, control switching |
| Player Controller | `scripts/player/player_controller.gd` (`CharacterBody3D`) | Movement, actions, contest resolution |
| Brain | `scripts/mechanics/*_brain.gd` | Intent. Human reads input; AI decides and positions; Command is AI plus a move-here order |
| Gameplay state | autoloads, `Ball`, `PlayerRegistry` | Each piece of state has one owner. There's no single global store. |

The AI thinks every physics tick, with human-like reaction delays. Two
trained models feed gameplay. `TackleBalance` (LR/GA weights) decides
whether a tackle holds. `MarkCueModel` times the marking ring. `MarkContest`
is the tackle formula's twin for contested marks, with hand-set weights.

### 2. Player and ball physics

| Body | Type | What it does |
|---|---|---|
| Player body | Kinematic capsule (`CharacterBody3D`) | Velocity set by movement code; gravity applied by hand; `move_and_slide()` |
| Player ragdoll | `PhysicalBone3D` under Jolt (`PhysicsRagdoll`, `PlayerRagdoll`) | 6DOF joints built at rest pose, anatomical limits (Jolt fails past ~75°), joint motors plus a balance assist at strength `1 − b`, face-up and face-down get-ups. A tackler's wrap is a servo (`TackleWrap`), not a joint. |
| Ball | `RigidBody3D` | Mass, gravity and impulses; prolate-spheroid hull; `v²` drag; Magnus force; locked while held and at stoppages |
| Collision | Jolt | Collision layers (ragdolls on their own layer 5), a temporary collision exception between tackle partners, and contact checks in code for gathers, tackles, bumps and smothers |

A player is a kinematic capsule until a tackle or bump hands them to the
ragdoll. While they fall, the capsule follows the ragdoll's hips, so gameplay
position is wherever the body lands. The get-up hands them back. Ragdolls
are built on a player's first tackle, not up front, and they're parked
between tackles.

### 3. Movement and collision (frame timing)

Every player runs the same five steps in each physics tick. This is an
abridged excerpt of `PlayerController._physics_process`:

```gdscript
func _physics_process(delta: float) -> void:
	_brain.update(self, delta)          # 1. Intent: the brain thinks
	# ...timers tick down...
	if is_ragdolled():
		_ragdoll.step(delta)            #    a ragdoll or wrap steps in the same tick
	_update_charge(delta)               #    action updates: kick charge, marking,
	_update_marking(delta)              #    ruck, bump, fend, tackle hold, dives...
	_update_action(delta)
	_update_locomotion(delta)           # 2. Move: gravity and locomotion
	move_and_slide()
	_try_gather()                       # 3. Contact and contest: resolved
	_try_tackle()                       #    deterministically, no dice
	_try_lunge_tackle()                 # 4. Results: possession, ragdoll hand-off,
	_try_bump_contact()                 #    signals to the rules
	_try_smother_contact()
	_animation.drive(locomotion_blend(), delta, ground_speed)  # 5. Drive animation
```

Every contest is resolved before the next physics step. A tackle runs like
this: the tackle lands, `TackleBalance` gives `b`, `p(break) = 1 − b` is
checked against the threshold, and the result is hold or break. A hold hands
the player to the ragdoll.

### 4. Animation (visual state)

```mermaid
flowchart LR
    In["Gameplay inputs<br/>body-space velocity · ground speed<br/>action + elapsed · ragdoll flag"] --> Tree["AnimationTree<br/>locomotion BlendSpace2D<br/>action state machine<br/>carry Blend2 · 10 mark variants"]
    Assets["Blender → 6thbuild.glb<br/>26 clips · 18 deform bones"] --> Tree
    Tree --> Layers["Post-tree layers (_process)<br/>lean / bank · foot clamp · BallHold"]
    Layers --> Skel["Skeleton bone poses"]
    Rag["Ragdolled: physics owns the skeleton<br/>tree muted"] --> Skel
```

- **Animated mode.** Information flows one way, from physics to animation.
  The blend space is keyed on the body's real velocity in body space, not on
  the stick. When a sprinting player cuts, the body turns before the
  momentum does, and the strafe clips blend in on their own. Stride rate is
  matched to the real ground speed. The tree itself is built in GDScript
  (`player_animation.gd`).
- **Ragdolled mode.** Physics owns the skeleton through `PhysicalBone3D`
  bodies, motors and the wrap IK. The tree is muted until the get-up.
- There's no root motion. Animation maps gameplay state to motion and never
  moves the body.

### 5. Rendering (visual output)

Godot 4.6, Forward+.

| Scene input | Detail |
|---|---|
| Camera | `BroadcastCamera`: third-person chase or full-side broadcast |
| Lights | Sun with shadows, 120 m shadow distance in matches |
| Meshes and materials | Players, turf, fences and umpires. Kit colours are applied by Blender material name. |
| Environment | `broadcast_environment`: sky, ACES tonemapping, glow, fog |
| MultiMesh | `OvalEnvironment` batches ~1,000-1,300 linked tree and prop copies into ~30 MultiMeshes |

The passes run in this order: shadow maps, depth pre-pass, opaque
(materials, lights, shadows), procedural sky, transparent, post (ACES, glow,
fog), UI canvas layers, frame buffer (MSAA 4×). How much visual complexity
this can comfortably support hasn't been measured yet. That's the planned
graphics and performance test.


## Architectural principles

### Separation of concerns: logic, rendering, physics, visuals

The player doesn't know who's driving it. The rules don't live in the player,
and the audio and UI don't reach into either one. `PlayerController` decides a
holding-the-ball ruling and only announces it. The match mode awards the free
kick:

```gdscript
# scripts/player/player_controller.gd: the tackle decides and announces
if holding_the_ball:
	holding_the_ball_called.emit(by)
else:
	field_ball_up_called.emit(by, self)

# scripts/modes/full_game.gd: the match listens and officiates
player.field_ball_up_called.connect(_on_field_ball_up)
player.holding_the_ball_called.connect(_on_holding_the_ball)
player.run_too_far_called.connect(_on_run_too_far)
player.infringed.connect(_on_infringed.bind(player))
```

`AudioManager` hooks the same signals, so gameplay code never knows sound
exists. `MarkPrompt` draws `mark_timing_offset()` and never works out
eligibility on its own.

### Data driven: telemetry, configs, assets

- **Config:** every tunable number is in `scripts/tuning.gd`, including
  action timing tables that gameplay reads by index. Guesses that haven't
  been playtested are marked as such.
- **Trained data:** the tackle model's weights are a JSON file the ML page
  writes and the game reads.
- **Telemetry:** the mark-cue harness records every attempt to
  `data/ml/mark_cue/*.csv` (464 attempts trained the MLP cue).
- **Assets:** imported models are recoloured by material name (`Shirt`,
  `Short`, `Sock`, `Boot`, `Skin`). Settings, the character and the Career
  save persist to `user://*.cfg`.

```gdscript
# scripts/mechanics/tackle_balance.gd
const WEIGHTS_PATH := "res://data/ml/tackle_weights.json"

static func reload() -> void:
	_weights = DEFAULT_WEIGHTS.duplicate()
	if not FileAccess.file_exists(WEIGHTS_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(WEIGHTS_PATH))
	...
```

```json
{ "w_speed": 4.49, "w_angle": 3.37, "w_stamina": 3.36, "bias": -5.6,
  "source": "GA tab, default params (seed 1), retrained 2026-10-25 with weight ratio as the third input" }
```

### Modular and extensible: features, mechanics, AI

Every decision a player makes goes through one `PlayerBrain` interface. A
human, the AI and a team-command order all plug into the same
`PlayerController`. Adding a new controller type means writing a new brain,
not changing the player:

```gdscript
# scripts/mechanics/human_brain.gd
class_name HumanBrain extends PlayerBrain
func wants_tackle() -> bool:
	return Input.is_action_pressed(&"tackle")

# scripts/mechanics/ai_brain.gd
class_name AIBrain extends PlayerBrain
func wants_tackle() -> bool:
	return _tackle_wanted          # cached by this tick's think in update()

# scripts/mechanics/command_brain.gd
class_name CommandBrain extends AIBrain   # AI, plus a move-here order on top
```

Mechanics are built the same way. One ruck contest serves three restarts.
Kick, handball and bounce all launch through `_launch_from`. The coaches
share a `CoachChallenge` base.

### Physics is authoritative for gameplay

An outcome comes from the bodies, the ball and timing. The ML model is
evaluated on the real contact, not rolled. This is a lunge landing
(`_land_lunge` in `player_controller.gd`):

```gdscript
var impact := TackleBalance.resolve(global_position, hit_velocity, body_mass,
	target.global_position, target.velocity, target.body_mass, ...)
impact = target.fend_impact(self, impact)   # a fend cuts b; it rolls nothing
last_tackle = impact.merged({"slide": false,
	"held": float(impact.p_break) < Tuning.TACKLE_LUNGE_BREAK_P})
if not last_tackle.held:
	target._break_tackle(self, impact)
	return
_lunge_connect(target, impact, true)   # ragdoll at strength 1 - b
```

Marking works the same way. Timing narrows your reach, and the ball's real
position decides the catch (`_timing_reach_mult`, `_ball_in_catch_reach`).
The ball's flight is forces inside Jolt's own integration step:

```gdscript
# scripts/ball/ball.gd
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	var v := state.linear_velocity
	state.apply_central_force(-v * v.length() * Tuning.BALL_DRAG_COEFF)              # v² drag
	state.apply_central_force(state.angular_velocity.cross(v) * Tuning.BALL_MAGNUS_COEFF)  # Magnus
```

(Simplified. The real function skips near-zero speed and spin, and adds the
catch assist.)

### Maintainable and scalable: clean code, docs

- Each script starts with a `##` header that explains why the code is the
  way it is. Durable lessons go in `docs/LESSONS.md`. Audits and plans are in
  `docs/*_AUDIT.md`.
- Feel numbers say whether they've been playtested:

  ```gdscript
  const TACKLE_LUNGE_BREAK_P := 0.5               # unplaytested feel guess
  const TACKLE_SLIDE_BREAK_P := 0.95              # unplaytested feel guess
  ```

- Changes are verified headless. `scenes/dev/scenario_batch.tscn -- --compare`
  runs real wrap, sling and bump connects and checks how every body fell
  against `docs/baselines/`.
- Costs scale with what's happening, not with team size. Ragdolls are built
  on a player's first tackle ("never all 36 up front") and parked between
  tackles. Only players in the contact are simulated. Field props are
  batched into MultiMeshes.

### Rendering and animation are decoupled

Gameplay runs on its own clock, and animation follows it. Each action's
contact moment is a number in `Tuning`, not an event in a clip. The
controller fires the kick when that time passes:

```gdscript
# scripts/player/player_controller.gd
var contact := Tuning.action_contact_time(_action)
if not _action_fired and _action_elapsed >= contact:
	_action_fired = true
	...
	_dispose()          # the ball leaves the boot here, whatever the clip is doing
```

```gdscript
# scripts/player/player_animation.gd
func play_action(action: Tuning.Action) -> void:
	...
	_playback.travel(state)
	# Lands the travel now, one physics step in, so the clip's contact keys
	# line up with the gameplay contact.
	if _tree.active:
		_tree.advance(get_physics_process_delta_time())

func _process(_delta: float) -> void:   # render frame, after the tree has mixed
	_apply_lean()
	_clamp_feet_to_ground()
	_update_ball_hold()
```

`drive()` runs on the physics tick. The lean, foot clamp and ball-in-hands
layers run on the render frame. Mark variants (low scoop, overhead,
over-the-shoulder) are chosen after the catch is already decided, so they
change what the body looks like, never whether the ball was caught.
Swapping the model or a clip doesn't change any outcome.


## Controls

Every keyboard control can be remapped in **Settings → Remap Controls**.
Most buttons do different things depending on whether you have the ball.

| Action | Keyboard / mouse | Pad |
|---|---|---|
| Move / walk / sprint | `WASD` / `Ctrl` / `Shift` | Left stick / — / L3 or RT |
| Camera / recentre | Mouse or arrows / `C` | Right stick / R3 |
| Kick stance (hold to aim and charge) | Right mouse (or `K`) | LT |
| Kick (in stance) · hip-fire (no stance) | Left mouse (or `F`) | RT |
| Line up a set shot | `X` | Y |
| Handball (carrying) | `Q` | X |
| Bounce (carrying) | `Space` | B |
| Wrap tackle (tap, not carrying) | `Q` | X |
| Sling tackle (hold, not carrying) | `E` | B |
| Hit stick / bump (hold, then flick) | `L` + arrow tap | LB + right-stick flick |
| Juke (carrying: flick sideways) · spin (flick back) | `L` + arrow tap | LB + right-stick flick |
| Mark: Safe (hold) · Running (tap) · Aggressive (tap, leaps) | `G` · `Q` · `H` | A · X · Y |
| Spoil (not carrying, near a contest) | `P` | LT (tap) |
| Snap / banana (hold while kicking) | `L` | LB |
| Fend off (carrying) · fist (mark contest) | `J` | RB |
| Smother (opponent kicking) · hit-out (ruck contest) | `J` | RB |
| Call for the ball (Single Player control) | `V` | A |
| Switch player (Full Team control) | `Tab` | D-pad left (rebindable; hold it and flick the right stick to pick a teammate by direction). "Switch on defence" is a separate action, unbound by default |
| Toggle Single Player / Team Command scheme | `M` | D-pad right |
| Issue a move-here order (Team Command) | `B` | Share / Create |
| Pause | `Esc` | Start |
| Camera zoom (Full Game pause menu) | `←` / `→` on CAMERA ZOOM | D-pad ↔ on CAMERA ZOOM |
| Reset ball · debug HUD | `R` · `F3` | Back · D-pad up |

**3rd-person camera.** It turns itself, so the right stick is only for a
look round: with the ball it drifts round to the goals you're attacking, and
otherwise (defence, a loose ball, a teammate's ball) it looks at the ball, or
where it comes down, with your player in line between the lens and it. Half a
second after you let go of the right stick or the mouse it takes over again.
Kick aim, the set shot, ruck contests and switches frame themselves as before.

**Auto switch** (Settings > AUTO SWITCH, Full Team control; the settings
screen spells these out too). **OFF**: control never moves by itself, only the
switch button does. **ASSISTED** (default): on offence control is always on
your ball carrier (a teammate gathers or marks it and you jump to them); your
own kick leaves you on the kicker until a teammate has the ball; defence is by
hand; a centre bounce, ball-up or throw-in sends you to the ruckman. **FULL**:
ASSISTED, plus ahead of the ball: after any kick to whoever is nearest where it
comes down, and on defence to whoever is nearest their carrier or the loose
ball. The right stick never switches on its own: hold the switch button and
flick to pick a teammate by direction.

**Modes.** **Full Game** is a quick match, with the camera, control mode,
formation and tactics set on the pregame screen. **Career** starts with
creating a player. **Kick-to-Kick** is reached from the character screen:
walk up to a coach and press `Q`/X.


## Project layout

```
project.godot            input map, autoloads, physics layers (Jolt)
scripts/
  tuning.gd              every tunable constant + shared enums (Team, Action)
  autoload/              InputManager, GameState, ControlMode, MatchState,
                         CharacterProfile, CareerProfile (+ CareerSeason,
                         RosterGenerator), Settings, SceneWipe, AudioManager
  player/                PlayerController, PlayerAnimation, HumanoidRig /
                         HumanoidAnimations (procedural fallback), MarkVariants,
                         PhysicsRagdoll / PlayerRagdoll / TackleWrap,
                         KickTrajectory, TeamKit
  mechanics/             PlayerBrain / HumanBrain / AIBrain / CommandBrain,
                         TackleBalance, MarkContest, MarkCueModel, coaches +
                         challenges
  modes/                 full_game.gd (match state machine), kick_to_kick.gd
  ball/                  Ball (RigidBody3D: spheroid hull, drag, Magnus)
  camera/                BroadcastCamera (chase, full side, dialogue two-shot)
  field/                 Field (markings, posts, score triggers),
                         OvalEnvironment (Field 1 park / Field 2 bush oval), Umpire
  ai/                    TeamFormation, PlayerRegistry, SpatialQuery
  ui/                    menus, Career screens, pregame, HUD, mark prompt
  dev/                   animation viewer, ML page, ragdoll lab, harnesses
scenes/                  mirrors scripts/; see each script's header comment
assets/                  6thbuild player model, Blender field props, shaders
data/ml/                 ML datasets (.gdignore'd) and trained weights
tools/blender/           clip authoring and export scripts for the player model
docs/
  RULES_REFERENCE.md     AFL rules as implemented
  LESSONS.md             design decisions, engine gotchas, how to verify
  MECHANICS_AUDIT.md     mechanics audit + the 5-stage ragdoll plan (§B4)
  ANIMATION_RAGDOLL_AUDIT.md  movement animation + ragdoll tackle audit
  ML_AI_AUDIT.md         the ML ladder: LR, GA, MLP marking cue
  CAREER_AUDIT.md        Career mode audit and plan
  RELEASE_NOTES.md       per-release notes
```


## Dev tools

None of these are on the main menu. Open the scene in the editor and press
**F6**, or pass it on the command line:

```powershell
& "C:\Godot\Godot_v4.6-stable_win64_console.exe" --path . res://scenes/dev/animation_viewer.tscn
```

| Scene | What it's for |
|---|---|
| `scenes/dev/animation_viewer.tscn` | Every clip and blend point, contests between two real players (tackles, bumps, smother, mark deliveries) and the ML page (tackle LR/GA, MLP marking cue). The SEQUENCES buttons have done nothing since 2026-10-08. |
| `scenes/dev/demo_recorder.tscn` | Records the demos above on a real ground (`-- demo=marking`, `tackling`, `ruck` or `kicking`, and `field=bush` or `park`); `tools/make_demo_gifs.py` builds the GIFs and the MP4s. Its header has the commands. |
| `scenes/dev/mark_contest_check.tscn` | Headless regression check for contested marks |
| `scenes/dev/physics_ragdoll_lab.tscn` | One ragdoll you can push, throw at or tackle |
| `scenes/dev/scenario_batch.tscn` | Headless regression check for ragdoll tackles (`-- --compare`) |
| `scenes/dev/mark_cue_harness.tscn` | Records marking attempts for the ML datasets |
| `scenes/dev/rig_export.tscn` | Bakes the rig and clips to a skinned `.glb` for Blender |


## Git branch guide

| Branch | Purpose | Stability |
| --- | --- | --- |
| **`dev`** | Active development | May break |
| **`main`** | Public / releasable game | Highest |
| **`feature/...`** | Larger isolated features | Temporary |
| **`fix/...`** | Bug fixes | Temporary |
| **`experiment/...`** | AI / gameplay experiments that may be abandoned | Temporary |

**Default branch:** `dev`

Work normally happens on `dev` or a temporary `feature/...`, `fix/...` or
`experiment/...` branch. Releases are made from `main`.
