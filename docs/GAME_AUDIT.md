# Game audit and ranked plan

2026-12-14. Scope: the whole game, not one system. The earlier audits
(`MOTOR_CONTROL_AUDIT`, `ANIMATION_RAGDOLL_AUDIT`, `MECHANICS_AUDIT`,
`REAL_AFL_REFERENCE`) stay the source for their own areas; this one looks across
them, finds what is weakest, ranks it and records what was built. Everything
here was checked headless or on a screenshot of the game window. How it plays
still needs your eyes (see "For review").

## How it was audited

Each area got a tool that measures it, so the plan rests on numbers and the
next change can be compared with them.

- **AI movement:** `off_ball_check` (new, `scenes/dev/off_ball_check.tscn`). An
  all-AI Full Game, headless at a fixed 60 fps. It samples every off-ball player
  every frame and reports, by game state (own team has the ball, opponent has
  it, loose ball, stoppage): standing, walking and moving share, speed, how
  often the body faces the ball, how many are within 3 and 6 m of an opponent,
  teammates within 4, 8 and 12 m of the carrier, how closely the team's mean
  position follows the ball, and the box score. Seeds 1 to 6, 300 s each.
- **UI:** `ui_tour` (new, `scenes/dev/ui_tour.tscn`). Opens every screen at
  1280 x 720 in a window and saves the game window's own pixels (never the
  desktop) for a look. 19 screens plus stills of an all-AI match.
- **Project health:** `load_all_check` (new). Loads every script, scene and
  resource and checks every scene's dependencies exist, exit code 1 on a
  failure. `scripts/dev/run_checks.ps1` (new) runs it with the other exit-code
  checks (`body_lab`, `mark_contest`, `switch`, `pass_lead`, `juke`, `fend`,
  `scenario_batch --compare`) and prints one PASS / FAIL table.
- **Docs and release:** `git log origin/main..origin/dev`, the README and
  `RELEASE_NOTES.md`.

## Findings

### 1. AI off-ball play is the biggest gap (ranked first)
The 300 s baseline on six seeds, with the real Grand Final figures from
`REAL_AFL_REFERENCE.md` beside it where there is one:

| Measure | AR2 now | Real |
| ------- | ------- | ---- |
| Defenders standing still when the other team has the ball | 84 to 89% | a few % (always mid-stride, goal-side of a man) |
| Off-ball players facing the ball (opponent has it) | 12 to 25% | nearly all |
| Teammates within 4 m of the carrier | 0.00 to 0.08 | 1 to 2 (handball options at 3 to 6 m) |
| Team mean position follows the ball (slope) | 0.02 to 0.04 | strongly (the team shifts with play) |
| Handballs per kick | 0.16 to 0.52 (mean 0.31) | 0.49 to 0.59 |
| Marks per disposal | 0.48 to 0.60 | 0.24 to 0.36 |

Cause (`AIBrain`): only the one nearest defender presses; everyone else is sent
to a formation slot, and `_move_toward` stops inside a 0.2 m dead zone and then
idles with its last heading. A lone defender stands still and looks wherever he
stopped. The loose-ball chase is the nearest teammate only, so the second and
third players at the fall of the ball do nothing.

Built (`Tuning.AI_OFFBALL_FLOW`, on by default; false gives the old AI back):
every off-ball player holds a zone that shifts toward the ball (his slot pulled
35% of the way) instead of the kickoff layout, keeps pacing rather than freezing
(a sway about his spot), and faces the ball with hysteresis (a `look_direction`
hook on `PlayerBrain`, read by `PlayerController._update_facing` only when
nothing else turns the body). The second player at a loose ball backs the first
up, the nearest defender waits 0.7 s before he tackles a new carrier, an
unpressured carrier handballs only inside 10 m and a carrier is pressured only
by a man inside 3 m. Second switch, `Tuning.AI_FLOW_MATCHUPS` (off): each
player also shadows his opposite number goal-side at 3.5 m
(`TeamFormation.mirror_roster_index`, a `formation_index` on each player),
following at his own speed. The Edit press dial and Career difficulty still
scale the delay and the gap.

Result, all-AI Full Game, six seeds of 300 s each (means; `off_ball_check` and
`ai_flow_check`):

| Measure | Old AI | Flow (default) | Flow + matchups | Real |
| ------- | ------ | -------------- | --------------- | ---- |
| Off-ball players standing still | 63% | 9% | 14% | a few % |
| Defenders standing, other team has the ball | 86% | 15% | 14% | a few % |
| Off-ball players facing the ball | 33% | 85% | 86% | nearly all |
| Within 3 m of an opponent | 10% | 32% | 28% | most of the time |
| Teammates within 4 m / 8 m of the carrier | 0.05 / 0.28 | 0.22 / 0.75 | 0.26 / 0.91 | 1 to 2 at 3 to 6 m |
| Team shape against the ball (slope) | 0.03 | 0.32 | 0.26 | strong |
| Mean distance to the ball, share within 15 m | 60 m, 10% | 40 m, 14% | 38 m, 16% | |
| Kicks / handballs / marks / tackles | 35.5 / 11.0 / 24.2 / 22.0 | 49.0 / 12.2 / 32.5 / 18.3 | 41.3 / 16.3 / 24.7 / 21.2 | |
| Goals + behinds | 2.7 + 0.8 | 2.8 + 0.7 | 2.2 + 1.0 | |
| Handballs per kick | 0.31 | 0.26 | 0.42 | 0.49 to 0.59 |
| Marks per disposal | 0.52 | 0.53 | 0.43 | 0.24 to 0.36 |
| Tackles per kick | 0.62 | 0.38 | 0.53 | |
| Passes that reach the named receiver | 45% | 34% | 25% | |
| Pass retention (next to gather is a teammate) | 70% | 59% | 54% | about 75% |
| Disposals a minute, run of the same side's disposals | 9.6, 2.7 | 12.5, 2.3 | 11.2, 1.9 | |

The cost is pass retention, and it is not fixed. With the players close to the
ball, more opponents are standing where a kick comes down: the ball is first
gathered about 10 m from the named receiver in the old AI and the default flow
(9.6 and 9.9 m, 11.6 with matchups), so the kicking is no worse, there are just
more opponents in that 10 m. The old 70% was earned against defenders who stood
still 86% of the time. What
was tried to get it back, three seeds of 300 s each and about 5 points of noise,
none of it beating that noise: a wider gap (4.5 m and 8 m, 52 to 55%), a
reaction lag on the shadow (47 to 56%), a looser gap for a man far from the
ball (58%), the carrier's pressure radius from 2 to 4 m (47 to 56%), the
disposal score weighting open over forward (60% on three seeds, 53% on six), no
second man at the loose ball (46% with matchups, 64% without), no ball pulls
(worse, 45%), and the handball gate off (53%). Only the matchups off moved it,
by about 5 points (59% against 54%), which is at the edge of the noise. It
needs better kicks (where a kick lands) or receivers that make space, and is
ranked below.

Cost, headless, 100 s on a seed, a busy machine, frame time mean of two
identical runs: 13.4 ms the old AI, 14.0 to 14.3 the flow, 12.9 to 14.7 with
matchups (no more than noise). On an idle machine earlier the flow with
matchups read 11.0 to 11.3 ms against 9.4 to 9.9, and the AI logic itself
0.9 ms against 1.3: most of the rest is players really moving and animating
instead of standing, which is the point. A run is repeatable: the same seed gave
the same box score twice.

How it got there, because the first version was wrong in a way the position
numbers could not show. With a 2 m gap, an instant press and ball pulls of 0.5
to 0.6 every position number looked right (standing 85% to 25%, facing 30% to
95%) and the match was wrecked: 4 to 21 kicks and 35 to 49 tackles in 300 s
against 35 and 22, no goals, every contest a ball-up with the whole side in the
pack. A 0.7 s press delay, a 3.5 m gap with pulls of 0.35 and handballs only
inside 10 m for a carrier nobody is on fixed that. Scoring then fell to 2.0
shots in 300 s (old 3.5): a man shadowed goal-side is always inside the 4 m
pressure radius, so a marked forward could never take a shot. Only an opponent
inside 3 m pressures a carrier now, and scoring is back to 3.5 shots. Last, the
pass check showed the retention loss above, and the matchups were made a
second switch, off, so the default is the cheaper and gentler of the two.

Not built: dedicated outside runners at 3 to 6 m (`AI_DISPOSAL_MIN` is 6 m, so a
runner that close is not a target), a stoppage ring and a runner on the tap
direction (ruck contests are unchanged), and matchups that swap when a man goes
down for long. Not played: every number is an all-AI headless figure, so it says
how the new AI differs from the old one, not how it feels.

### 2. Settings had no display options
There was no fullscreen, vsync or quality control; the game ships at a fixed
1600 x 900 window with 4x MSAA. A weak GPU had no way to ease off, and the
fullscreen key was the only route out of the window. Built: DISPLAY (windowed
or fullscreen), VSYNC (off, on, adaptive) and GRAPHICS (low, medium, high:
3D MSAA, 3D render scale with FSR under 1.0, soft shadow filter; HIGH is the
project's own values). Applied the moment they change and at startup, saved
with the other settings. `Settings.apply_display` does nothing on the headless
display, so no check is affected. Also on the screen: the **SCREEN SHAKE** row
changes nothing (no code reads it, nothing in the camera shakes). That is a
decision for you: build a shake (a goal, a big tackle) or drop the row.

### 3. Three problems on screens
Found on the tour and fixed, each seen fixed on screen at 1280 x 720
(`2ca200f`, `c516b12`): Edit Player's SAVE button sat on the JUMPING row (the
attribute list grew to five rows, the layout still assumed four); the Full Game
pregame FORMATION card broke "ATTACKING" mid-word ("ATTACKIN" / "G"); and the
Career screens' key-hint labels ("Select", "Confirm", "Main menu") were about
2:1 contrast on their dark ground (the bar's default label colour is for cream
panels), now about 6.5:1. Not changed: the season summary can't be toured until
a season is finished (it redirects to the dashboard).

### 4. Project health is good
`load_all_check`: 169 scripts, 71 scenes and 13 resources load with no
failures; a deliberately broken script and a scene with a missing dependency
both fail it, so it can be trusted. Every existing exit-code check is in
`run_checks.ps1`.

### 5. Docs and release lag
`README.md` and `RELEASE_NOTES.md` stop at v1.5.0 and `dev` is 77 commits ahead
of `main` (Build 8, the motor-control spine, Body Lab, highlights camera
director, lead passes, juke and spin, AUTO SWITCH modes, the gait work and more).
A v1.6.0 draft would be a docs-only change, but cutting the release is your call
(it sits behind the playtest, 6A and 6B on your board).

### 6. Left alone on purpose
- Rules still not implemented: high contact and in the back, deliberately
  rushed behind. These change how matches are called, so the rule choices are
  yours.
- DQL stays behind the playtest.
- The editor prints "Node not found: AnimationPlayer (relative to .../MainMenu)"
  on `--import` only; a headless main-menu run prints nothing. Not traced.

## Ranked plan

| # | Item | Area | Status |
| - | ---- | ---- | ------ |
| 1 | AI off-ball flow: ball-following zone, pacing, facing, second man at a loose ball, a beat before the tackle | AI | Built, measured, on by default; unplayed; pass retention 70% to 59% |
| 2 | AI matchups (`AI_FLOW_MATCHUPS`): shadow the opposite number goal-side | AI | Built, off; closer to real handball and mark ratios, 5 more points of retention lost; try it in the playtest |
| 3 | Pass retention with the side close to the ball: where a kick lands, receivers that make space | AI | Not started; the next AI item |
| 4 | AI step 2: handball receivers at 3 to 6 m (`AI_DISPOSAL_MIN` is 6 m), then the stoppage ring and outside runners | AI | Not started; needs 1 played first |
| 5 | Display and quality settings | UI | Built, API checked headless, fullscreen not flipped |
| 6 | Layout fixes found on the tour | UI | Fixed, seen on screen |
| 7 | Check tooling: `load_all_check`, `run_checks.ps1`, `off_ball_check`, `ui_tour` | Tools | Built and run |
| 8 | SCREEN SHAKE: build it or drop the row | UI | Needs your call |
| 9 | v1.6.0 release notes | Docs | Needs your call (release is yours) |
| 10 | Rules: high contact, in the back, rushed behind | Rules | Needs your call |
| 11 | Physics and camera interpolation for smoother motion at 60 Hz physics | Feel | Needs your eyes first |
| 12 | DQL (team positioning), the difficulty system | AI | Behind the playtest |

## For review

The lines are in `docs/PLAYTEST_CHECKLIST.md` under "UI audit fixes and display
settings (2026-12-14)" and "AI off-ball flow (2026-12-14)".
