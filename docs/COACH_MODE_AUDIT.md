# Coach mode: research, design and plan (2026-12-25)

A future mode modelled on Ultimate Team and MyLeague: you manage the team, spend a
limited training week, and set how players behave on the field. **No menu entry,
no UI, no Career wiring yet.** What exists is the logic and data layer
(`scripts/coach/`, `data/coach/`) and `scripts/dev/coach_check.gd`.

The way in already exists: Career's retirement screen has a locked "Want to
start coaching?" button (`docs/CAREER_AUDIT.md`), described as a team-management
and tactics dashboard like the user's AFL analysis dashboard.

## Where it stands (2027-01-02)

- **Built:** each side of a match can play a game plan. HOME plays the pregame
  Formation, Ball Movement and Defensive Pressure cards; AWAY plays its club's
  style. A side whose cards are all in the middle plays exactly as before (old
  and new code gave identical positions and events for 986 exported frames).
- **Formation**, which did nothing at 18 a side, works: see section 4.
- **Styles** (`data/coach/game_plans.json`, `clubs`): run and carry, hard at it,
  keep the ball, and the four older presets, one per mascot.
- **Headless runs give AWAY no style** unless they set
  `FullGame.club_styles_in_headless`, so dev checks, baselines and DQL
  comparisons still play today's AI.
- **Measured** in short matches (section 4, "What each tactic does").
- **Watching:** the user's dashboard is in `dashboard/`. The Full Game full-time
  screen has WATCH ON DASHBOARD, and `match_export_sim -- --watch` simulates a
  match and opens it. It replays a finished match; it is not live.
- **Coach save and season** (main menu, COACH): `CoachSeason` in
  `user://coach_save.cfg`, its own file. Twelve clubs, one per mascot, or the
  club a retired Career finished at. Each round: set the three tactics, then
  SIMULATE, WATCH (the engine, both sides AI, side-on camera) or PLAY IT
  YOURSELF. Eleven rounds and a top-six finals. Check: `coach_season_check`.
- **Quick score** (`CoachQuickScore`): both squads' lines, forwards' kicking,
  endurance and both game plans. The scoring level is measured from the engine;
  each tactic's effect on the score is a design number (`CoachTuning`).
- **Still to do:** longer matches for the box score; a live field view in game,
  training in place of upgrade points, ageing; acceleration, tackling and
  strength. A drawn final goes to the higher seed (no extra time).

## 1. Research

Confidence: **official** = the publisher's own page, **guide** = a third-party
guide, **snippet** = seen only as a search result excerpt (page not read).

| Game | Idea | Borrow? | Source |
|---|---|---|---|
| FC Ultimate Team | Chemistry: links by club, league, nation; chemistry styles boost 2-3 stats (guides disagree on whether full is 30 or 33) | Later, as **combination familiarity** (players who keep playing together). No card collecting: AR2 has one squad | guide: [fifauteam](https://fifauteam.com/fc-26-chemistry/), [Operation Sports](https://www.operationsports.com/ultimate-team-chemistry-guide-new-rules-tips-for-ea-fc-26), [GamesRadar](https://www.gamesradar.com/games/ea-sports-fc/fc-26-chemistry-styles) |
| FC (FC IQ) | A player has a **Role** (job) and a **Focus** (how to do it) | Yes: position slot + per-player instruction | snippet: [EA FC IQ deep dive](https://www.ea.com/games/ea-sports-fc/fc-25/news/pitch-notes-fc-25-fc-iq-deep-dive) |
| FC 26 | A tactic = formation + build-up style + defensive approach with a line height | Yes: named presets over a few sliders | guide: [fifauteam](https://fifauteam.com/fc-26-tactics/), [Operation Sports](https://www.operationsports.com/ea-fc-26-how-to-customize-tactics-and-player-instructions) |
| FC career | Training trades match sharpness against fitness; auto plans with thresholds | The trade-off yes (growth against fatigue). Sharpness left out for now | guide: [Dexerto](https://dexerto.com/ea-sports-fc/best-training-plans-ea-fc-25-career-mode-sharpness-fitness-2913374) |
| Football Manager | Every session shows what it improves **and** its injury risk and fatigue; intensity drives both | Yes, this is the drill card | manual: [FM training](https://community.sports-interactive.com/manual/football-manager-2020/training-r565); guide: [FM Scout](https://www.fmscout.com/a-fm18-tips-understanding-injuries.html) |
| Madden 26 franchise | Weekly strategy loadouts; playsheet boosts apply only while those plays run; hits accumulate as wear and tear with partial weekly recovery; player traits change **decisions, not outcomes** | Carry-over fatigue yes. Traits-shape-decisions is AR2's rule already | official: [EA deep dive](https://www.ea.com/en/games/madden-nfl/madden-nfl-26/news/madden-26-gridiron-notes-franchise-deep-dive) |
| Madden | Weekly practice earns XP; goals, age and injury drive progression and regression | Regression is an open question (section 8) | guide: [GamesRadar](https://www.gamesradar.com/uk/madden-nfl-25-connected-franchise-tips-guide/6/); snippet: [EA help](https://help.ea.com/articles/madden-nfl/progression-regression-franchise-mode/) |
| NBA 2K MyNBA | Staff roles (sports medicine cuts fatigue and injury, coaches speed attribute growth); facility points buy better training or recovery | Staff as multipliers, later | official: [2K25](https://nba.2k.com/2k25/courtside-report/mynba/), [2K26](https://nba.2k.com/2k26/courtside-report/mynba/) |
| NBA 2K | Rotations, game-plan sliders, per-player tendencies | Sliders and tendencies yes. No rotations: AR2 has no bench | unverified (general knowledge; no official page found) |
| Real AFL | Half a season's load is games, half training; the week is recovery, then skills, main session, captain's run | Yes: a match costs about as much load as a training week | [AFL.com.au](https://www.afl.com.au/news/496045/97-hours-inside-carltons-four-day-break) |
| Sport science | Acute:chronic workload ratio: a sudden jump in load raises injury risk | As a game rule only. The ratio's science is disputed | [Gabbett 2016](https://pmc.ncbi.nlm.nih.gov/articles/PMC4789704); critics: [Impellizzeri 2020](https://pmc.ncbi.nlm.nih.gov/articles/PMC7534938), [Lolli](https://bjsm.bmj.com/content/53/15/921) |

No source gave a diminishing-returns curve. Section 3's is our own.

The loop worth copying is the same in all of them: **a fixed week, more good
things to do than time, each with a visible gain and a visible cost, then a match
that shows whether it worked.**

## 2. What the stats really drive today

`full_game.gd` `_apply_stats` is the whole list of character stats that reach play:

| Stat | Reaches | Range (default) |
|---|---|---|
| speed | `speed_scale` on every gait speed (not on acceleration) | 6.0-11.0 m/s (8.4) |
| agility | `agility_scale`: turn rate, backpedal turn-out | 0.6-1.5 (1.0) |
| jump | `jump_scale`: take-off speed by its square root | 0.7-1.5 (1.0) |
| kick_power | `kick_power_scale` on `KICK_MIN/MAX_SPEED` | 0.7-1.3 (1.0) |
| kick_accuracy | spread of `KICK_ACCURACY_MAX_SPREAD_DEG` | 0-1 (0.8) |
| height | rig scale (so hand height in marks) | 165-205 cm |
| weight (Career) | `body_mass`: tackles and mark contests | |

Endurance and marking have been hooked since (section 3). **Acceleration,
strength and tackling still have nowhere to go.** The sim trains and stores them;
nothing reads them. Any screen must say so or those drills are fake.

## 3. Training design

### The week

One pool of minutes (`CoachTuning.WEEKLY_MINUTES` = 240), held by
`WeeklyTimeBudget`. An entry is `{id, category, minutes}`; the budget refuses one
that does not fit. The same drill can be booked twice. The squad trains together;
each player has one **focus** attribute that gets 1.25x stimulus (the individual
development plan, without splitting the squad into groups).

### Attributes

Ten, all on Career's 0-9 level scale, held as floats so a week can move one by a
fraction. Live: speed, agility, jump, kick_power, kick_accuracy. Coach-only until
hooked: acceleration, endurance, strength, marking, tackling.

### Drill catalogue (`data/coach/drills.json`)

| Drill | Min | Trains (weight) | Load | What it would change in play | Status |
|---|---|---|---|---|---|
| Aerobic running | 45 | endurance 1.0, acceleration 0.2 | 0.7 | per-player scale on `STAMINA_SPRINT_DRAIN` and `STAMINA_RECOVERY` | **needs hook** |
| Sprint repeats | 30 | speed 1.0, acceleration 0.8 | 0.9 | `speed_scale`; new `accel_scale` on `ACCELERATION` | speed **live**, accel needs hook |
| Jumping and plyometrics | 30 | jump 1.0, agility 0.5 | 0.8 | `jump_scale`, `agility_scale` | **live** |
| Agility course | 30 | agility 1.0, acceleration 0.5 | 0.7 | `agility_scale`; `accel_scale` | agility **live** |
| Field kicking | 45 | kick_power 0.8, kick_accuracy 0.8 | 0.4 | `KICK_MIN/MAX_SPEED` via `kick_power_scale`; `KICK_ACCURACY_MAX_SPREAD_DEG` via `kick_accuracy` | **live** |
| Goal kicking | 30 | kick_accuracy 1.0 | 0.2 | `kick_accuracy` | **live** |
| Marking contests | 45 | marking 1.0, jump 0.3 | 0.7 | `MarkContest.rating` `tier_bias` (small), or a scale on `MARK_*_REACH_SCALE` | marking needs hook |
| Tackle bags | 30 | tackling 1.0, strength 0.4 | 0.8 | the mass `TackleBalance.resolve` sees for the tackler | **needs hook** |
| Gym | 45 | strength 1.0, jump 0.2 | 0.7 | effective mass when **being** tackled and in mark contests (not `body_mass` itself, which moves both ways) | strength needs hook |
| Match simulation | 60 | a little of most; team familiarity +0.10 | 1.0 | all of the above | mixed |
| Game-plan walkthrough | 30 | none; familiarity +0.15 | 0.15 | section 4 | design only |

Load is relative intensity; a drill's load units are minutes x intensity.

### Hooks for the five new attributes (two built)

All must stay inside RULES_REFERENCE section 3: an attribute changes what a body
can do, never a dice roll on a contest. All are neutral at level 4 so quick play
and existing saves play as now.

- **endurance** (built 2026-12-27): stretches the stamina tank 8% a level. For it
  to matter, stamina now limits sprinting for every player: see "Stamina" in
  `tuning.gd`. `stamina_check` covers it. **The attribute still does little for
  AI players:** even with effort runs (`AI_EFFORT_RUNS`, median 9% of live play
  spent sprinting) none of them runs dry, so in a simulated match endurance
  barely counts.
- **marking** (built 2026-12-27): 0.2 a level inside `MarkContest`'s sigmoid, so
  it settles close contests only.
- **acceleration**: `accel_scale` beside `speed_scale` where `accel` is chosen.
- **tackling / strength**: scale the masses passed to `TackleBalance.resolve`.

A match reads `endurance` and `marking` from the roster entry as levels. No
roster writes them yet, so every player is still level 4 until the Coach save (or
Career) does.

### How a week is calculated (`CoachTrainingSim`)

Pure and deterministic: same input, same output, drill order irrelevant.

1. Stimulus per attribute = sum of `hours x weight` over the week, x focus bonus.
2. Gain = `MAX_WEEKLY_GAIN x (1 - e^(-stimulus / STIMULUS_SCALE)) x headroom x
   fatigue factor x staff multiplier`, never past the cap.
   - The exponential is the diminishing return **inside** a week: a second hour on
     one thing is worth less than the first, whichever drills supply it.
   - Headroom `(9 - level) / 9`, floored at 0.15, is the diminishing return
     **across** a career.
3. Fatigue (0-1) carries over: up by training and match load, down by a weekly
   recovery that endurance improves. Above 0.4 it cuts gains and raises risk.
4. Injury **risk**, not an injury: each drill's risk per hour x fatigue x a
   load-spike multiplier (this week's load over a 4-week average, past 1.3). The
   sim returns the probability; `roll_injury(risk, seed)` exists for tools.
5. `train_fraction` (0-1) scales a partly fit player's stimulus, load and risk; 0
   is rested.

First numbers, all **unplaytested feel guesses** (`coach_tuning.gd`). `coach_check`
prints a season table so they can be judged; section 6 has the current one.

### Injuries and the shared week

Career is getting injuries, health % and a recovery budget in another change. This
code depends on none of it. To join them later:

- One pool: book recovery items into the same `WeeklyTimeBudget` with category
  `"recovery"` (or set `total_minutes` to the shared total). The budget already
  counts every category.
- One injury system: Career's should be the only one that rolls. It adds the
  sim's `injury_risk` to its match risk.
- Health % maps to `train_fraction`; "out injured" is `train_fraction` 0.
- An ice bath or massage becomes extra `recovery` in the sim's context.

## 4. Tactics, positioning and tendencies

### Three layers

1. **Game plan** (team): thirteen values, 0-1, `CoachGamePlan`.
2. **Instruction** (per player, the coach's order): depth and width offsets,
   roam, lead priority, shoot, press, a tag target.
3. **Tendency** (per player, his habit): the same 0-1 behaviour keys without
   the positional ones.

Familiarity (0-1) is how well the plan is drilled:

- team value = lerp(today's default, plan value, familiarity)
- player value = tendency + (instruction - 0.5) x familiarity

So a player's neutral is 0.5, each team slider's neutral is its own default (the
middle column below), **a neutral plan is exactly today's game** (the check
asserts it against `Tuning` and `Settings`), and a new plan has to be trained in.
`apply_plan_change` drops familiarity in proportion to how far the plan moved.

### Team sliders

| Slider | At 0 / default / 1 | Knob (an `AIBrain` field since phase 1) | Constant behind the default |
|---|---|---|---|
| `boundary_bias` | 0 / 0.40 / 1 | `lateral_bias` | `Settings` ball movement |
| `press` | 0.65 / 1.0 / 1.3 | `press_intensity` | `Settings` pressure |
| `shot_range` | 35 / 45 / 55 m | `shot_range` | `AI_KICK_RANGE` |
| `handball_max` | 17 / 18 / 26 m | `handball_max` (never under `AI_KICK_MIN`) | `AI_HANDBALL_MAX` |
| `kick_max` | 35 / 50 / 55 m | `kick_max` | `AI_KICK_MAX` |
| `direct_play` | 0.35 / 0.50 / 0.65 | `disposal_w_forward`; `disposal_w_open` = 0.85 - it | `AI_DISPOSAL_W_*` |
| `lead_runners` | 1 / 2 / 4 | `lead_runners` | `AI_LEAD_RUNNERS` |
| `support_pull` | 0.20 / 0.35 / 0.55 | `zone_pull`, `carrier_pull`, `support_pull` | `AI_FLOW_*_PULL`, `AI_SUPPORT_PULL` |

Plus one switch, `man_on_man` (the field of that name, off by default because it
was measured to cost pass retention: see the `AI_FLOW_MATCHUPS` note in
`tuning.gd`).

Added 2027-01-02, appended to `PARAM_NAMES` (Tuning's COACH TACTICS holds the
numbers, all unplaytested):

| Slider | At 0 / default / 1 | What the AI does |
|---|---|---|
| `formation` | defensive / balanced / attacking | sets up 2 m in front of or behind the opposite number at the bounce, and mans up on that side without the ball; moves 1.5x as far with the ball the way it leans and 0.5x the other way; attacking favours the forward pass a little |
| `run_carry` | 0 / 0 / 14 m | an unpressured carrier runs that far before looking for a pass, and the side sprints off the ball sooner |
| `handball_free` | 6 / 10 / 20 m | how far an unpressured carrier still handballs |
| `keep_ball` | off / off / full | how far backwards an unpressured pass may go |

`press` at 0.85 or higher on the slider (press 1.15+) also sends a second man at
the carrier, and shortens the wait before tackling to 1 / press of it. The Tight card mans
up too. `boundary_bias` also moves where lead runs and support runs end.

Not in the styles yet: using a side's speed beyond sprinting sooner (that is the
squad's attributes).

### What each tactic does (measured 2027-01-02)

`plan_ab`, six 60 s matches a setting, the tactic on one side against a standard
one, the same seeds with no tactic to compare. Positions and habits are solid;
tackles, marks and score are **not** (a side makes about 2.5 tackles in 60 s, and
every row is compared with the same six standard matches).

| Setting | What showed (standard game in brackets) |
|---|---|
| Attacking | in front of the opposite number 94% of the time (31%); players average 13 m ahead of the ball (6 m behind) |
| Defensive | in front 2% (31%); 20 m behind the ball (6 m) |
| Corridor | ball carried 16% of the way to the wing (28%) |
| Boundary | 41% of the way (28%); the weakest of the card settings, 1 standard error |
| Loose | about half the tackles (1.2 against 2.5), after its fix |
| Tight | opponents marked within 3 m 65% (35%); tackles no different |
| Run and carry | runs over 8 m on 29% of disposals (9%); handballs 57% of disposals (35%) |
| Hard at it | marking 48% (35%); handballs 19% (35%) |
| Keep the ball | backward passes 17% (7%) |

Open: Attacking and Defensive sides made about half the tackles in these matches
(0.7 and 1.2 against 2.5). It needs longer matches to tell whether that is real.

### Do the sliders change a match? (measured 2026-12-25, older AI)

`scripts/dev/plan_ab.py sweep`: 128 all-AI matches of 150 s with identical
squads, both sides drawing every slider at random (0, today, 1), 256 sides. Each
effect is a slider level against today's value, averaged over whatever the other
sliders drew. Only differences of 3 standard errors or more are counted; with
about 300 comparisons, the 2 to 3 ones are mostly luck. A side averaged about 10
kicks, 7 marks, 3.6 tackles and 3 points.

| Slider | Box score | Behaviour | Verdict |
|---|---|---|---|
| `press` | at 0: tackles -1.2 (about 30% fewer), margin -3.1 points. At 1: nothing | marking up at 1, through `man_on_man`'s gap | keep; the top half does little |
| `support_pull` | at 0: opponent marks +1.5. At 1: handballs +2.0 (about 40% more) | 5 m further from the ball at 0, 8 m nearer at 1 | **keep** |
| `man_on_man` | tackles +0.7, opponent marks -1.1, opponent retention -9 points | marked men +14 points, presser 0.3 m closer | **keep**: the strongest defensive switch |
| `kick_max` | at 0: handballs +2.4, handball share +11 points. At 1: nothing | at 0: kicks 5 m shorter, 4 m less ground a pass | keep the low end |
| `direct_play` | nothing certain (score +1.2 at 1 is 1.9 errors) | 2.8 m more ground a pass at 1 | keep, test longer |
| `lead_runners` | nothing | 0.8 fewer or 1.3 more runners, exactly | a look, not a lever |
| `boundary_bias` | nothing | play 5 points narrower or 11 wider | a look, not a lever |
| `shot_range` | nothing | nothing certain (shots 4.5 m closer at 0, 1.6 errors) | **unproven**: under one shot a side a match |
| `handball_max` | nothing | nothing certain | **cut** |

So: cut `handball_max` (its whole range is 17 to 26 m and almost no decision
falls in it). Do not cut `shot_range` on this: there are too few shots in 150 s
to see it, and it needs full-length matches. Nothing is removed in code yet; the
slider list is the policy vector's order, so remove before any policy is trained
on it.

`man_on_man` was left off in December for costing retention. Here it mostly costs
the **opponent's** retention, which is what a defence is for. Worth a playtest
with it on.

Not run: each named preset against a neutral side (`plan_ab.py preset`; stopped
to save time). The presets are still untested.

**Wiring:** `FullGame.team_plans` holds a plan a side and `_configure_ai_brain`
puts it on each brain with `apply_to`, which writes only the sliders the plan
moves. A side with no plan is today's AI (AWAY still plays `lateral_bias` 0,
straight down the corridor). Career difficulty multiplies the style's press.
Harnesses set `team_plans` and `team_plans_given` before adding the match.

### Per-player instructions (not wired)

- `_kickoff_slot` adds the instruction's depth and width offsets to
  `home_position`.
- Player values: `shoot` adds up to +/-8 m of shot range, `roam` scales
  `support_pull`, `lead_priority` biases `_is_lead_runner`, `press` scales that
  brain's `press_intensity`, `tag_target` replaces `MIRROR_SLOT` for one man.

Judge every knob the way `docs/LESSONS.md` says: box score over 12+ seeds (kicks,
tackles per kick, goals, marks per disposal, `ai_flow_check` retention). A slider
whose ends give the same box score and the same behaviour should be cut.

### What real AFL adds later

`docs/REAL_AFL_REFERENCE.md`: matchups with taggers, a stoppage ring, a second and
third player to the fall, outside handball runners, rebound chains, intercept
defenders, forward-half press. Each is a candidate slider or role **once the
behaviour exists** in `AIBrain`; a slider for a behaviour that does not exist
does nothing.

## 5. Staff and roster (later)

- **Staff**: a skills, strength, fitness coach and a physio. Each is a `gain_mult`
  per attribute, a `risk_mult` or a `recovery_mult` in the sim's context, which
  already takes all three. Hire with a season budget; no card packs.
- **Roster**: AR2 has 18 and no bench, so there is no depth chart or rotation.
  Resting a player means he trains less, not that he sits out. A bench (22) is its
  own piece of work in the match code and comes before trades or a draft.
- **Chemistry**: minutes played together could raise familiarity faster for a
  line (backs, mids, forwards).

## 6. What is built, and the numbers

| File | What |
|---|---|
| `scripts/coach/coach_tuning.gd` | every constant |
| `scripts/coach/coach_drill_library.gd` | loads and validates `drills.json` |
| `scripts/coach/weekly_time_budget.gd` | the minute pool |
| `scripts/coach/coach_player.gd` | levels, fatigue, chronic load, focus, tendencies |
| `scripts/coach/coach_game_plan.gd` | sliders, instructions, familiarity, knobs, policy vector, presets (`game_plans.json`) |
| `scripts/coach/coach_training_sim.gd` | the week |
| `scripts/dev/plan_ab.gd`, `plan_ab.py` | matches with a game plan a side, and the sums (section 4) |

All plain `RefCounted` with `to_dict` / `from_dict`. Nothing autoloads, saves a
file or is referenced by the game.

One average player (every attribute 4), 12 weeks with a match a week, levels
gained. "Injuries" is the expected number across 18 players, from training only.

| Week filled with | Min | Speed | Agility | Jump | Kick power | Kick acc. | Accel. | Endur. | Strength | Marking | Tackling | Fatigue at end | Injuries |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| nothing | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0.00 | 0 |
| skills | 225 | 0 | 1.06 | 0.57 | 1.74 | 1.97 | 0.62 | 0 | 0 | 1.37 | 0 | 0.00 | 2.5 |
| balanced | 240 | 0.97 | 0 | 0.79 | 1.10 | 1.10 | 1.04 | 1.26 | 1.43 | 1.26 | 0.97 | 0.51 | 4.6 |
| flogged | 240 | 0.72 | 0.37 | 0.82 | 0 | 0.30 | 0.68 | 1.01 | 0.30 | 0.99 | 0.84 | 1.00 | 11.1 |

Skills work is safe and grows the kicking; a hard week every week ends spent,
gains less than the balanced one and hurts more than twice as many.

## 7. Dashboard and the learning pass

**Dashboard.** `MatchRecorder` already writes `ar-afl-match` v1 JSON (positions at
10 Hz; possession, disposal, tackle, score and stoppage events) and the AR
Analytics dashboard imports it: disposals, metres gained, contested possessions
and marks, tackles, score involvements, distance and speed, heatmaps. The copy in
`dashboard/ar-afl-dashboard.html` is the user's own, kept unchanged:
`MatchRecorder.write_watch_page` puts a match inside a copy of it. Its ANALYTICS
and INSIGHTS pages are empty, and are the natural place for a coach report:

- what the last match says to train (lost contested marks: marking; late-quarter
  speed drop: running);
- whether the plan was followed (handballs per kick against `handball_max`,
  boundary share against `boundary_bias`);
- the plan sliders themselves, exported as JSON the game reads back.

Note its players are ids by guernsey (`home_14`), not Career roster ids; a season
view needs the mapping.

**Playback** (an export checked 2027-01-02). In the file: field size, team names,
41 bodies (36 players, 5 umpires) with guernsey, name and role, their x and y and
the ball's x, y and height at 10 Hz per quarter, which way HOME kicks, and
possession (with mark and contested), disposal, tackle (only ones that stuck),
score and stoppage events, the final score, the quarter length and each side's
style and moved sliders. Not in it: the scoreboard clock (`t` is seconds of play
from 0 each quarter), kit colours, and which way a body faces or what it is doing (jumping,
down, tackling). The dashboard plays it without those, in its own red and blue.
Short quarters of 25 s made a 0.7 MB file.

**Simulating takes real time.** A headless match runs at about the speed of play
on this PC (`DQL_PLAN.md`: 32 processor seconds for 30 s), so four 3-minute
quarters is roughly a quarter of an hour. Measured with DQL training running, it
was slower still.

**DQL** (`docs/ML_AI_AUDIT.md` section 10). `CoachGamePlan.to_vector()` is nine
floats in 0-1 in a fixed order (`PARAM_NAMES`); `from_vector()` reads it back.

- Level 1, the coach: pick a preset or nudge one slider per quarter. Observation =
  score margin, quarter, box-score ratios, average fatigue. Reward = margin change.
  Small action space, so a bandit or tabular learner should be tried before DQL.
- Level 2, the player: the tendencies are the bounded input a learned off-ball
  policy would be conditioned on or would tune.
- Unchanged rule: a policy chooses what a player **tries**, never whether it
  succeeds.

## 8. Decisions

Answered by the user 2027-01-02:

- **Coach save.** Separate from Career; a retired Career can start it with the
  player's club.
- **Your match.** From the calendar or fixture screen, either simulate it (as
  Career does) or watch it. A watched match is played by the real engine. At
  first it is shown on the field-and-players view of the user's AFL analysis
  dashboard; later a toggle switches to in-game cameras (such as the fixed
  computer-vision one). The other matches of a round get a quick score.
- **Formation.** Attacking: our players are on the attacking goal side of their
  opponents. Defensive: on the side nearer the goals we defend. It changes the
  style too: attacking sides commit forward and can be countered, defensive
  ones stay back. Later: man-to-man or zone for the forward line and defence,
  midfield ruck set-ups and ruck plays.
- **Opposition tactics.** Each club has its own style, no extra menu. Examples
  given: run and carry with handballs and speed; tough, built on tackling and
  defence; safe, kick and mark to the free man, going backwards to keep it.

Answered by the user 2026-12-27:

1. **Who is coached?** A separate Coach save (above).
2. **Play or simulate?** Both, mostly simulated, with a small option to play a
   match yourself.
3. **Training replaces Career's upgrade points.** Picking a training session
   raises your players' overall rating slightly, according to the session and
   its reward.
4. **Players age.** A young player's attributes rise slowly, one past his prime
   slowly loses a little. Not built.
5. **Hooks:** endurance first (how long a player can sprint, with a stamina bar
   in the match, so he has less of it late on), then marking.
6. **No card collecting.** Later: trading, releasing, free agency and a yearly
   draft of young players, with a team salary cap and a cost per player.

## 9. Phased plan

| Phase | What | Needs |
|---|---|---|
| 0 (done) | Data, budget, plan, training sim, headless check | |
| 1 (done) | Per-brain AI fields for the plan sliders; the A/B harness; sliders measured | |
| 2 (built) | A plan per team in the match, formation, club styles | match numbers and a playtest |
| 3 (part) | Watching a match: replay on the dashboard built. Left: the dashboard's field view in game, fed live | a playtest |
| 4 (part) | Coach save and season loop: fixture with simulate, watch or play, quick scores: built. Left: week plan screen, training instead of upgrade points, ageing, recovery and injury joined with Career | a playtest |
| 5 | Tactics screen with the formation board, player instructions, tag; zone or man-to-man; ruck set-ups and plays | phase 4 |
| 6 | Dashboard coach report and plan import; in-game camera toggle while watching | phases 3 and 4 |
| 7 (part) | Endurance and marking hooked, with the stamina bar. Left: acceleration, tackling, strength | a playtest each |
| 8 | Learned coach (`DQL_PLAN.md` E7; the DQL work's, fed by these plans) | phase 2 |
| 9 | Staff, bench, chemistry; salary cap and player costs, trading, releasing, free agency, the draft | |

Deep Q-learning for positioning is being built alongside (`docs/DQL_PLAN.md`).
How players decide things on the field, difficulty included, belongs to it; this
plan is what the coach chooses and what happens around the match. `PARAM_NAMES`
is the contract between the two: append only.
