# Release notes

## v1.6.0 (draft, not released) — Build 8, new gaits, lead passes, a better highlights camera

Written 2026-12-14 from the 77 commits on `dev` since v1.5.0. `project.godot`
still says 1.5.0 and there is no tag: the number, the tag and the Windows zip
are yours to cut after the playtest (`docs/PLAYTEST_CHECKLIST.md`). Everything
below is built and checked headless; most of it has not been played.

### Players and movement
- Build 8 is the default player model on a fresh install: Build 7 restyled to
  a reference image (the sash, cut-in armholes, shaped shoulders and thighs).
- Foot planting: standing feet stay put and a standing turn steps. Back and
  side gaits: backpedal and strafe clips laid out by their own speed so the
  feet step with the body instead of skating (`LOCO_SIDE_GAITS`). A gentler
  taper into top speed (`ACCEL_TAPER_ENABLED`).
- Get-ups plant their hands, hand off from the ragdoll without a pop, and a
  fall carries the arms and legs' swing; downed players get a short collision
  capsule, and marking packs can keep their feet.
- Juke and spin: a carrier's right-stick flick against the tackle's timing
  window (sideways is a juke, back is a spin).

### Passing and marking
- Lead passes: the kick and handball assists and the AI's passes aim where a
  running receiver will be. A ring marks who the next disposal goes to and a
  diamond marks the lead point. The AI sends two teammates to break for space
  ahead of the carrier.
- Marking: optional cue letter and timing ring in the world, contests that
  favour timing and position, run-in leaps and ragdolling marking packs, and a
  jump pass that keeps its run's pace in the air.
- AI goal kicking aims at the goal's centre, charges to the distance and
  squares up; AI shots can miss and take no pocket shots.

### AI off-ball play
- Players without the ball no longer stand still: they hold a zone that moves
  with the ball, keep stepping, face the ball, back up a loose ball with a
  second man, and the nearest defender gives a new carrier half a second
  before he tackles. In an all-AI match the share standing fell from 63% to 9%
  and the share facing the ball rose from 33% to 85%; kicks, marks, tackles
  and scoring stayed in the same range, but passes between teammates are kept
  less often (59% against 70%) because the sides now stay close to the ball.
  Behind `Tuning.AI_OFFBALL_FLOW`; `AI_FLOW_MATCHUPS` (off) adds man-on-man
  shadowing. Not yet played.

### Control and cameras
- AUTO SWITCH is defined and enforced: OFF, ASSISTED or FULL. The right stick
  switches only while the switch button is held, and LB is unbound by default.
- A third-person camera with an automatic look-ahead and smooth springs, a
  ruck camera that swings round behind the player afterwards, and a D-pad zoom
  adjust on the pregame CAMERA card.

### Highlights
- A camera director with framing, scenery avoidance and protected tails;
  moments ranked by how well they were filmed, with the reasons on the page.
- Export highlights only by default (the full match is an option), FAST or
  HIGH export quality, optional slow motion around each key frame and optional
  background blur on close shots. A re-render tool re-exports from the saved
  clips, and a recording lock stops two games writing the same match.

### Look, menus and speed
- Player shadows are visible again and the ball has a soft shadow on the turf.
- Menus that run off the screen scroll (the highlight export window, the
  settings rows), the squad table moved to team select, the side-select MATCH
  SETUP button works by click, accept and D-pad.
- Far players animate at a lower rate (distance LOD), the ball lookup is
  cached, and a crash with 84 players on the pitch is fixed.

### For developers
- Body Lab, a scenario and telemetry spine with a regression batch
  (`scenario_batch --compare`), a B-roll renderer, and `docs/MOTOR_CONTROL_AUDIT.md`,
  `docs/REAL_AFL_REFERENCE.md` and `docs/GAME_AUDIT.md`.

## v1.5.0 — Full-match highlights, smoother control, marking and contests

Everything since v1.4.0 (merged to `main` 2026-11-13, never tagged on its
own).

### Highlights
- The whole match is recorded, then rendered as one 16:9 video with breaks
  and dead time cut (`match_16x9.mp4`), plus `highlight.mp4`: every clip of
  the types you tick, in match order.
- A MATCH view on the Highlights screen (T / View): the full match on a
  timeline with every moment and event marked; seek, jump between moments,
  and set each moment's camera (broadcast, close, end-on, third person).
- A simpler export window: one row per clip type, then EXPORT.
  `match_video.json` carries the timeline (markers, moments, cameras) for
  the video editor.

### Control
- Switching cycles to the next-nearest teammate on a second press, a
  right-stick flick switches to the teammate that way, a marker shows who
  you'd switch to, and AUTO SWITCH (off / assisted / full) puts you on the
  player best placed when the opposition kicks.
- You can switch at stoppages (an opposition free kick), and a teammate's
  intercept mark always hands you control.
- RB smothers a kicker lining up, or intercepts an opponent's handball in
  flight. Hold LT without the ball for the shepherd stance: crouched, arms
  out, facing held while you move any way.

### Marking and contests
- The mark cue comes in earlier (an "incoming" badge from 18 m) and bigger.
- Jump attribute, contested marks decided by the MarkContest formula, and
  an optional mark-timing assist (HUD STYLE > MARKING).
- A take that isn't a mark says why: "PLAY ON — UNDER 15 M / TOUCHED / OFF
  THE GROUND".
- Glancing or slow tackles break more often, and a broken tackler is pushed
  back and stumbles. Free-kick takers start on the spot, so the man on the
  mark lines up with them.
- The fend arm always shows and shoves a defender back. The Slide's sling
  tackler plants his run out on stepping legs instead of sliding.
- Goal kicking after a mark: the "[Y] Goals" chip, then LT aim, RT kick.

### Look and feel
- Standing players breathe, shift their weight, and watch the ball; arms
  and chest swing and settle as players stop and start (off near
  opponents, so contacts are unchanged).
- Redesigned main menu (oval footage montage, loading screens per mode)
  and Full Game pregame.
- HUD STYLE > BALL DROP: the landing icon off / chevron / ring, colour,
  size.

### Known follow-ups (not in this release)
- Performance: a full match isn't a steady 60 fps yet (profiling notes in
  `PRE_DAY5_PLAN.md`, archived 2026-12-11).
- Camera smoothing and movement feel (speed curve, turning on the spot).

## v1.4.0 — Career seasons, active ragdoll tackles, new ovals

Everything since v1.2.0 (the 1.3 UI pass was never released on its own).

### Career
- Full 12-round seasons with a ladder and promotion through six leagues,
  per-player season stats, a fixture carousel, a roster grouped by
  position, and continuing a saved career.
- Create Your Player (identity, Easy/Hard, kit), Edit Player with upgrades
  to spend, and Easy/Hard setting the opposition's strength.

### Contests
- Tackles and bumps hand players to an active ragdoll. The X wrap takes
  both players down together, the B sling throws the carrier while the
  tackler stays up, and a clean hit stick ragdolls both. Whether a landed
  tackle holds is the trained tackle model's formula against a threshold,
  never a roll.
- Marks need the hands on the ball. Reach is about an arm's length from
  the hands (it was 2-3 m from the hip), an aggressive leap can take the
  ball across the top of the jump, and a caught ball travels into the
  hands. The AI's marks use the same reach.
- Off-the-ball tackles and late hits give a free kick, a hit on a
  protected player gives a 50. Holding the ball and running too far stop
  the ball for the pause.
- Ruck: only the two ruckmen contest, an early RB press waits for the toss
  to peak, and the right stick aims the tap. Set shots pace back and walk
  in. Kicks after the siren still get their shot.

### Movement and animation
- Drop-punt kick, the ball carried in both hands, phase-locked gaits,
  stride cadence that matches speed, turn bank and drive lean.
- Situational marking variants (low, overhead, over the shoulder).

### Look
- Field 1 park oval and Field 2 bush oval, and kit colours with an away
  kit that contrasts.
- A seven-segment scoreboard (goals | behinds | total, quarter and clock)
  on screen and on the ground's own board.
- The pregame camera preview renders the real ground, lit as in a match.
- The full-side camera's wing is clear of the trees that blocked the play
  at either 50 m arc.
- Camera zoom can be changed from the Full Game pause menu.

### Known follow-ups (not in this release)
- Marking contests on the ragdoll (aggressive marks against an opponent).
- The new mark reach, the AI's lower mark rate and the scoreboard's look
  still need a playtest.

## v1.2.0 — UI & accessibility consistency pass

Focus of this release: presentation only. No gameplay, physics, or AI
behaviour changed. Scope was a full audit of every menu/HUD screen in the
game, closing the accessibility and consistency gaps that audit found, and
a redundant-code sweep of the UI layer.

### Design analysis (what the audit found)

The game already has a deliberate, non-generic UI design system — this was
a consistency and completion pass on top of it, not a redesign:

- Three intentional, documented visual families: **SoftBrutalist** (cream,
  rounded, soft shadow, green accent — quick-play), **RetroWindow** (warm
  parchment, sharp corners, hard offset shadow, rust accent — Settings /
  Pause / Remap / Team List / Character / pregame), and **CareerTheme**
  (dark/tan — Career mode reads as its own mode by design). These stay
  separate; unifying them would undo an intentional decision, not fix a
  bug.
- A real spacing/type scale and shared components (`KeyHintBar`,
  `ActionButton`, `StatRow`, `UIIcon`, `SoftShadow`) already existed and are
  used consistently — no default Godot styling, no generic-AI-UI tells
  (gradients, glassmorphism, uniform rounded cards) anywhere in the project.
- The real gaps were narrower and concrete: device-aware control prompts
  were wired up on only 2 of 11 player-facing screens, several controls
  were reachable by mouse only, one screen (`match_end_screen`) was a
  visually-orphaned placeholder, and one gamepad binding never fired.

### Accessibility fixes

- **Device-aware control prompts everywhere.** New shared
  `DeviceHintBar` component (pulled out of `character_screen.gd`'s one-off
  implementation) shows the correct keyboard *or* gamepad glyphs and
  switches live when the last-used input device changes. Rolled out to
  every screen that has a control legend: main menu, Full Game pregame,
  Team List, Character / Career Character, Settings, Remap, Pause,
  Match End, Career Match End, Career Pregame, and Career Dashboard (the
  last of these had no legend at all before).
- **Every control is now reachable without a mouse.** Main menu's
  SETTINGS/EXIT GAME footer, Career Dashboard's VIEW ROSTER, roster-table
  BACK, and locked-overlay MAIN MENU, and both Match End screens' RETURN TO
  MENU control all gained real focus handling (`FOCUS_ALL`, hover ≡ focus
  styling, keyboard/gamepad activation) — previously click-only.
- **Explicit default focus** added on every screen/sub-state that was
  missing it (Career Dashboard's next-game card, roster table, and locked
  overlay), so a keyboard/gamepad player always has something focused to
  start from, with focus correctly returned on close.
- **Two real soft-locks fixed:** a gamepad player opening Remap's
  "press a key" listening mode had no way to cancel it (keyboard-only
  escape path); Career Dashboard's Esc/B shortcut bypassed the roster
  table's own BACK control instead of closing the table first.
- **Dead gamepad binding fixed.** `toggle_opposition` (Team List's
  opposition-overlay toggle) was bound to the D-Pad-Down button, which
  Team List's own row cursor already consumes as "move down" — the action
  could never fire on a gamepad. Rebound to the left shoulder button
  (`project.godot`, consistent with other screens pairing shoulder buttons
  for secondary menu actions) and the on-screen hint corrected to match.

### Visual fix

- `match_end_screen.gd` brought to parity with `career_match_end_screen.gd`
  — RetroWindow shell, selectable/hover RETURN TO MENU row — instead of
  the plain placeholder card it shipped as.

### Redundant code removed

- `character_screen.gd`'s hand-rolled `_hint_sets`/`_apply_hints`/
  `_on_device_changed` glue deleted in favour of the new shared
  `DeviceHintBar` (same behaviour, one copy instead of duplicating it per
  screen going forward).
- No other dead code, unused functions, or duplicated helpers found in the
  UI layer — the existing component set (`ActionButton`, `StatRow`,
  `UIIcon`, `SoftShadow`, `KeyHintBar`) is already reused consistently
  rather than re-implemented per screen.

### Verified

Headless boot of all 12 touched/player-facing UI scenes plus the
rebuilt global class-name cache — all exit clean, no script errors.
Visual/input-feel correctness (focus order, hover styling, exact layout
fit) has not been confirmed in the editor — flag for whoever next opens
the project in a GUI.

### Known follow-ups (not in this release)

- `settings_screen.gd`, `remap_screen.gd`, and `pause_screen.gd` still lay
  out controls by hand-placed `.position` against a fixed 1280×720
  assumption, unlike the container-based layouts `main_menu.gd` /
  `full_game_pregame_screen.gd` / `team_list_screen.gd` already moved to.
  Real robustness gap at other window sizes, but higher risk to migrate
  blind without a GUI to verify in — left for a follow-up pass with
  editor access.
- `debug_hud.gd` (a diagnostic overlay, not player-facing) still carries
  its own independent copy of the device-aware-hint pattern rather than
  using `DeviceHintBar`. Left alone — not worth the risk for consistency
  alone on a dev-only screen.
