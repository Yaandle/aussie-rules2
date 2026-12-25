# Career mode audit and plan

2026-10-26. Scope: Career mode only. This covers what's built, what's
missing or broken, ideas that fit, and a phased plan for the changes the
user asked for. Each phase is one commit on `update`, verified headless
(see `docs/LESSONS.md`). Visual feel still needs the user's eyes.

## Your earlier notes on Career

- **Original brief (2026-10-17):** start in Juniors U18s with generated
  teams and players, a 12-game season, a NEXT GAME card with a yellow pixel
  exclamation mark, a Career-styled pregame, track player stats, a
  full-time screen (score, top 3 goalkickers, top 3 disposals), then a
  locked page because nothing past game 1 existed yet. The palette is
  `#2a2a2a` / `#d4b5a0` / `#fefefe`, laid out left-aligned "to avoid AI
  look".
- **W42 notes:** "play a full season in juniors and work our way up,
  similar to the Aussie Rules Hero from the arcade aussierules1 prototype",
  and "in juniors we would start at a local oval and work our way up to a
  full stadium environment".
- **Prototype 1 Hero mode** (`E:\aussie-rules_game\hero_levels.py`) has a
  league ladder: JUNIORS → REPRESENTATIVE → ACADEMY → SENIORS → STATE →
  COUNTRY.
- **W44 board, 4B:** "decide if Career needs its own kit editor". The new
  Customise button on the Create screen answers this: yes.
- **Later playtest asks, all built:** a roster spreadsheet, the camera and
  zoom preview on the pregame screen, quitting returns to the Dashboard,
  and position changeable on the pregame screen. That last one moves to
  Edit Player in this plan.

## Have

| Area | What exists | Files |
| --- | --- | --- |
| Entry | Main menu CAREER card opens the Create screen | `main_menu.gd` |
| Create | Parchment RetroWindow card over the 3D backdrop: NAME, POSITION, NUMBER, FOOT, then five free attribute sliders (SPEED, KICK POWER, KICK ACCURACY, AGILITY, HEIGHT). CONFIRM generates the roster and 12 fixtures | `career_character_screen.gd` |
| Save | `CareerProfile` writes `user://career_profile.cfg`: identity, attributes, kit colours (fields exist, but no Career screen sets them), team name, an 18-player roster, 12 fixture names, `games_played`, `last_result` | `career_profile.gd` |
| Generation | Teams are seeded off their own name, so they rebuild the same without being saved. `overall()` rates a player 0–100 | `roster_generator.gd` |
| Dashboard | Left-aligned. NEXT GAME card, VIEW ROSTER (spreadsheet page), VIEW STATS (reopens the last full-time card), and a locked overlay after game 1 | `career_dashboard_screen.gd` |
| Pregame | PLAYER CONTROL, CAMERA + ZOOM with a live preview, FORMATION, BALL MOVEMENT, DEFENSIVE PRESSURE, YOUR POSITION, START MATCH | `career_pregame_screen.gd` |
| Match | Both teams play to their roster attributes, weight sets body mass, `roster_name` drives the per-player goal and disposal tallies, Career kit colours win in `TeamKit`, and quitting returns to the Dashboard | `full_game.gd`, `team_kit.gd`, `pause_screen.gd` |
| Full time | Both scores, top 3 goalkickers, top 3 disposals. It's persisted so VIEW STATS can reopen it | `career_match_end_screen.gd` |
| Palette | `CareerTheme`: dark/tan plus POSITIVE green and NEGATIVE brick. Keep it separate from the other two UI families (a documented decision) | `career_theme.gd` |

## Don't have: gaps and bugs

**Bugs, in order of how much they'd hurt a season:**

1. **Every visit to CAREER wipes the save.** The card always opens Create
   (`has_player()` is never used for routing), and CONFIRM calls
   `start_season()`, which overwrites the roster, fixtures and results.
   Nothing offers Continue or New.
2. **Stats are keyed by display name across both teams.** Names come from
   24 first × 20 last names (480 combinations). With 36 players a match,
   about 3 in 4 matches have two players sharing a name, and their goals
   and disposals merge. About 1 in 4 home rosters has a duplicate within
   the team itself. Your own name can also match a generated player.
   Season stats need a stable per-player id.
3. **Changing YOUR POSITION on the pregame screen makes you play as a
   teammate.** `full_game.gd` puts the human on `Settings.home_human_slot`,
   but applies your Career stats to the slot for `CareerProfile.position`.
   So you run around as a generated teammate, with their name and stats,
   while your Career player is an AI in the old slot. Your goals are
   credited to the teammate.
4. **Career leaks into quick play.** The Career pregame writes
   `Settings.home_human_slot` and `Settings.player_control_mode`, the same
   fields the quick-play Full Game uses.
5. **Every career gets the same opponents and teammates.** Fixture names
   use a fixed seed (`"career_fixtures"`), and the roster is seeded off the
   default team name, so each new career has the same 12 opponents in the
   same order and the same 17 teammates.
6. **Your number can clash with a teammate's.** Teammates get 1–18
   shuffled, and you pick any of 1–99.
7. **Tackles only count when a ball-up or holding-the-ball free kick is
   called.** A tackle that just knocks the ball loose isn't counted. A
   per-player tackle stat needs a thin `tackle_landed` hook in
   `player_controller.gd`.

**Missing features:**

- No game past round 1 (the locked overlay), no results history (only
  `last_result`), no win/loss record, no ladder, no end of season, no
  leagues, no promotion, no multi-season.
- Per-player stats are goals and disposals for one match only. Kicks,
  handballs, marks and tackles are team-level only. Nothing persists
  across games, so there are no averages.
- No difficulty, no progression, and attributes can be set freely at
  creation.
- No Career kit editor.
- The roster table is sorted by number, has no position grouping, and the
  POS column shows duplicate labels (two "BP", two "HBF" and so on) with
  no L/R.
- "JUNIORS U18s" is hard-coded in the Dashboard header and the Create
  subtitle.
- The away AI has no difficulty knobs (always `AIBrain` defaults).

## Could have

Ideas from your notes, plus things that fit cheaply once a ladder exists:

- **League pathway with environments:** P1's ladder, with Juniors on the
  local Oval 1 and a stadium dressing for the higher leagues (W42).
- **Finals:** top 4, two semis and a grand final, once the ladder works.
- **Match votes:** 3-2-1 from match stats each round, a season best and
  fairest, and a match rating shown on fixture cards.
- **Season goals:** for example, kick 10 goals this season for bonus
  upgrades.
- **Milestones:** 50 games, 100 goals.

Leave out for now: injuries, form, contracts, trades. They're a lot of
system for a minimal indie career.

## Decisions (recommended default first)

1. **Upgrades per game:** Easy 5, Hard 2. This replaces the "3 for now",
   which came before difficulty did. Kept as Tuning constants marked
   unplaytested.
2. **HEIGHT is not an upgrade.** Under the 1-square start rule a ruckman
   would be 169 cm. Default: set it from position (ruck about 200 cm, key
   positions about 192, mids about 183, small forwards and backs about 178)
   and re-set it when you change position.
3. **Cap attributes per league.** With HEIGHT out there are 4 × 9 = 36
   squares. Easy starts on 4, so you'd max out after 7 games, inside the
   first season. Hard takes 18 games. Default: the cap starts at 4 squares
   in Juniors and rises by 1 per league. Unspent upgrades are banked, so
   promotion is what unlocks growth.
4. **Promotion:** finishing top 2 of the 12-team ladder moves you up a
   league. Finals come later.
5. **On promotion you join a new club** (new teammates, opponents and team
   name) at the new tier, like a pathway draft. Your player carries over.
6. **Fixture carousel left arrow** steps back one card, and LB or Home
   jumps to the first card. Your note said the left arrow goes "back to
   first card", so this needs confirming.
7. **"Field 2"** means Oval 1, the second FIELD option in Settings.
8. **Sim match** is dev-only (a debug key) to run seasons fast for
   testing. It also drives the headless season harness.

## Plan

Phases are in dependency order: the save model comes first because every
screen reads it.

### Phase 0: save model and the bugs above (done 2026-10-26)

Landed as below, except `difficulty`, `league_index`, `season_index`,
`upgrades_available`, `season_stats` and `career_history`. Those join
the save in the phase that first reads them (1, 2, 6, 7), since a
ConfigFile key with a default needs no migration. HEIGHT now follows
position (decision 2), so the Create screen shows it read-only until
Phase 6 removes the attribute rows. YOUR POSITION stays on the pregame
screen, but it now moves your roster entry (`set_position()`) until
Phase 7 moves it into Edit Player.

- `CareerProfile` v2 adds `save_version`, `difficulty` (EASY/HARD),
  `league_index`, `season_index`, attribute **levels** 0–9 (the floats are
  derived: `MIN + level/9 × (MAX − MIN)`), `upgrades_available`, a stable
  `id` on every roster entry, `rounds` (one dict per round with
  opponent/result/scores), `season_stats` and `career_history`. v1 saves
  migrate by converting each float to its nearest level, with difficulty
  set to Easy.
- Routing: the CAREER card opens the Dashboard when `has_player()`, and
  Create otherwise. A "New Career" control on the Dashboard asks before it
  overwrites.
- Fixes bugs 2–6: tallies keyed by roster id; Career always plays
  single-player (`full_game.gd` gets one `_full_team_control()` gate that's
  false when `career_active`, instead of reading
  `Settings.player_control_mode` in five places); the human slot comes from
  `CareerProfile.position`; Career stops writing quick-play Settings;
  fixtures and the roster get a per-career seed; picking a taken number
  swaps it with that teammate.

### Phase 1: season loop, ladder, leagues (done 2026-10-26)

Landed as below. Extras: a `season_history` of finished seasons (shown
on the Season Summary as CAREER SO FAR), the ladder as a panel on the
Dashboard, and generated club names in place of "YOUR JUNIORS U18s" for
new careers. An older save's season is rebuilt into a 12-team league,
keeping any round already played. Its opponents keep their names but now
have Juniors-strength squads. F8 is the dev sim key (debug builds only).

- 12 rounds against a 12-team league (you plus 11 opponents: a round robin
  over 11 rounds, then a round-12 rematch). Win 4 points, draw 2, and
  percentage is points for ÷ against × 100.
- Other teams' games are simulated deterministically: a margin from the
  team OVR difference plus noise seeded off (season, round, teams). This
  is off-screen only and never touches an in-match contest, so the
  RULES_REFERENCE §3 rule holds.
- The locked overlay goes. NEXT GAME walks through the rounds. After round
  12 a Season Summary shows your ladder finish, your season line and
  promoted or not, then Start Next Season.
- Leagues use P1's ladder. Generated attribute ranges rise with tier. The
  Dashboard header shows league · season — player name; the round is on
  the Next Game card and the ladder position on the ladder panel.
- A headless harness sims 3 seasons and checks the ladder sums, promotion
  and save round-trips. Back up the real save first (see LESSONS).

### Phase 2: per-player stats and VIEW STATS (done 2026-10-26)

Landed as below, with two changes. Tackles needed no new signal:
`tackle_committed` already fires on the tackler only for an on-the-ball
tackle that holds. "Last Match" is a button rather than a tab. The
"+5 upgrades" line waits for Phase 7, when upgrades exist. Your season
line also shows on the Season Summary and is filed in `season_history`.

The per-player TACKLES stat counts every held on-ball tackle. At first
the team tally didn't match it: in a 60 s live run, 4 of 15 landed while
the holding-the-ball or running-too-far whistle had left the ball live.
Fixed in full_game.gd (`_dead_ball_at()`), and the two now agree.

- `MatchState` keeps per-player tallies by id: kicks, handballs, marks
  (legal only), tackles, goals, behinds, hit-outs. Disposals are derived.
  This needs a thin `tackle_landed(tackler, carrier)` signal in
  `player_controller.gd`, flagged as a gameplay-file touch.
- At full time those tallies fold into `season_stats`: all 18 home players
  get +1 game (there's no interchange yet), and your player also gets
  career totals.
- New VIEW STATS page in CareerTheme: ← → cycles the stat, and the table
  is **PLAYER | TOTAL | AVERAGE | GAMES PLAYED**, sorted by total, with
  your row tinted. (It first shipped as AVG | GP; spelled out after review.)
  A "Last Match" tab keeps the full-time card reachable.
- The full-time card adds a "+5 upgrades" line.

### Phase 3: Dashboard layout (done 2026-10-27)

Landed as below. New Career moved up beside the team name. Edit Player
and View Fixture show a lock until Phases 5 and 6–7 build their pages.
There's no upgrades badge yet (Phase 7). The ladder widened to 560 px.

- Stack, all 520 px wide: the Next Game card, then an **Edit Player**
  button at full width and about 40 px tall (with an upgrades badge when
  you have some to spend), then a row of **View Roster | View Stats | View
  Fixture**, each about 165 px with a 12 px gap.
- Title Case labels with no letter tracking ("Next Game", "Edit Player",
  ...).
- Explicit focus neighbours so a pad moves through it as a grid.

### Phase 4: View Roster table (done 2026-10-27)

Landed as below. The table is a `CareerTable`, which gained position-line
divider rows. ↑/↓ are caught before the GUI so they scroll instead of
moving focus onto the Dashboard behind the page.

- Keep the CareerTheme look and the same six fields (#, NAME, POS,
  HEIGHT, WEIGHT, OVERALL). Take the TEAMS squad sheet's structure: a
  header row over a 2 px rule, players grouped BACK → FOLLOWERS under
  line-colour bar dividers, a zebra stripe, your row tinted, and L/R on
  POS.
- Move `TeamListScreen._position_label()` to
  `TeamFormation.position_label()` so both screens share it. That's the
  only change to the TEAMS screen.
- Scroll with keyboard or pad, like TEAMS.

### Phase 5: View Fixture carousel (the BEAT look) (done 2026-10-27)

Landed as below, with three changes. The yellow tick runs down the
card's left edge so it never crosses the opponent's name. The left arrow
shows whenever there's an earlier round, so a fresh season shows only the
right one. RB / End jumps back to the next game. The yellow is now
`CareerTheme.MARKER`.

Reference: scene 02 (BEAT) of `showcase_1080p30.mp4`, 4–8 s. It's a row
of numbered squares on a dark grid. Filled squares carry a hard offset
shadow, empty ones are outlined over a dot grid, a vertical tick marks the
current one, there's a mono caption row underneath and a progress bar
along the bottom.

- New `career_fixture_screen`. Cards use the main menu's proportions
  (216×288, sharp 3 px border, the 1.07 selected pop). Four are visible
  and slide one per press with a tween.
- Card states: a played round is filled tan with a hard offset shadow, a
  W/L chip in POSITIVE/NEGATIVE and the score. An upcoming round is an
  outline over a dot grid. The current round has the yellow tick (the
  same `#F5C518` as the Next Game marker). Each card shows "01"–"12"
  large in the top-left. No lime: the Career palette stays.
- Above the cards: a small FIXTURE eyebrow and a heavy headline ("Round
  5 — Glenroy Hawks"). Below: a caption row (ROUND 5 OF 12 · 3RD · W3 L1)
  and a season progress bar.
- A right arrow shows whenever there's a next card. The left arrow appears
  once you've moved right (decision 6). It opens on the current round.
  Mouse clicks, D-pad and LB/RB all work.

### Phase 6: Create Your Player rework (done 2026-10-27)

Landed as below. Customise Player is the CHARACTER screen's floating
button (Y / Tab). "Field 2" is the bush oval (`OVAL_1`) that another
session built. The backdrop dresses itself with it and pushes the studio
fog past the gum ring, so `field.gd` is untouched. POSITION shows its
height ("RUCK · 200 cm"). Edit mode is Phase 7.

- Rows: NAME, POSITION, NUMBER, FOOT, then a **Customise Player** button
  (reusing `CharacterScreen.CUSTOMISE_ROWS` and `SWATCHES`, with the
  backdrop's `zoom_in()`), then a divider, then **CAREER SETTINGS:
  DIFFICULTY ‹ Easy / Hard ›** with a one-line explanation ("Attributes
  start on 1 square · 5 upgrades per game"), then CONFIRM — START CAREER.
  The attribute rows are gone.
- Backdrop: `CharacterBackdrop` gets a `subject_screen_x` setting. Career
  sets it to 0.83 (the middle of the right third). The camera sidestep is
  worked out from the FOV: 50° at 4.15 m gives about 2.3 m, against 0.46
  today. The ring moves with the player. The field uses the Oval 1
  dressing, with an outdoor environment in place of the studio box.
- One script, two scenes: `career_character_screen.gd` gets
  `@export var edit_mode`. Create and Edit then can't drift apart.

### Phase 7: Edit Player and upgrades (done 2026-10-27)

Landed as below: same script as Create (`edit_mode`) on
`career_edit_player_screen.tscn`. The Dashboard's Edit Player says how
many upgrades are waiting. A dev-simmed round earns none.

- EDIT YOUR PLAYER has the same rows (NAME, POSITION, NUMBER, FOOT,
  Customise), plus an ATTRIBUTES section headed "5 upgrades to spend".
  Right adds a square. Left removes only squares added on this visit.
  Save commits. Difficulty shows read-only.
- A position change swaps your roster entry with the teammate in that
  slot, so you play the new position as yourself. HEIGHT re-sets from
  position (decision 2). This replaces YOUR POSITION on the pregame screen.
- The pregame screen loses PLAYER CONTROL and YOUR POSITION.
- Upgrades are granted when a played match is recorded:
  `Tuning.CAREER_UPGRADES_PER_GAME_EASY/HARD`, capped per league
  (decision 3).

### Phase 8: difficulty and the AI (done 2026-10-27)

Landed as below. Only opponents move band (Easy −1 level, Hard +1); your
club keeps the league's. The AI knobs are set on AWAY brains in Career
only, so quick play is unchanged.

- Easy and Hard shift the opponents' generated attribute band (low on
  Easy, high on Hard, both rising with the league). The away AI gets
  difficulty knobs: `press_intensity`, and a per-brain multiplier on
  `AI_LOOSE_BALL_REACTION_MIN/MAX`. No dice in contests. Every new number
  goes in `Tuning`, marked "unplaytested feel guess".
- A Hard start (Tuning minimums: 6 m/s, 0.7× kick, 0% accuracy, 0.6×
  agility) is very weak against today's opponents, whose attributes spread
  across the full range. Phases 1 and 8 put Juniors opponents near the
  bottom of the range too.

## Needs your eyes after each phase

How the BEAT-style carousel feels, where the player sits on the Create
screen, Title Case on the Dashboard, and whether Easy and Hard feel
different in a match. Headless checks can't judge any of these.

## For review (all eight phases done, 2026-10-27)

Commits on `update`, oldest first: `f7cf90a` (0), `2cefede` (1), `d85863f`
(2), `5fb7bd0` (stoppage dead ball, found through Phase 2), `7eea0f4` (3),
`634d86d` (4), `549b432` (5), `9755693` (6), `2ff61e3` (7), `93f79c4` (8).
Each commit message lists what was verified headless and what needs eyes.

A review agent went through all eight phases and found no crashes or
broken paths. Its four small fixes landed in one follow-up commit: the
Dashboard ignores input once a wipe starts (a double press started two
scene changes), the full-time card's upgrades line shows only straight
after a match, the stats headings are spelled out, and the Phase 1 header
wording above. Left as the user's call: View Roster keeps the six Career
fields rather than the TEAMS sheet's attribute columns, and the fixture's
left arrow shows whenever there's an earlier round.

Tuning numbers that are unplaytested feel guesses: `CAREER_HEIGHT_*`,
`CAREER_LEAGUE_BAND_WIDTH`, `CAREER_SIM_*` (aimed at 27 points a side
with no real Career scorelines to check against), `CAREER_ATTRIBUTE_CAP_START`,
`CAREER_OPPONENT_BAND_SHIFT_*` and `CAREER_AI_*`. The user set
`CAREER_START_LEVEL_*`, `CAREER_UPGRADES_PER_GAME_*` and
`CAREER_PROMOTION_PLACES` (2, decision 4).

Known limits:
- Hard makes every opponent stronger than your own AI teammates, and the
  dev sim (F8) rates your side on squad OVR alone, so simmed Hard seasons
  finish low. Real matches are where your player counts.
- No finals yet; top 2 on the ladder go up.
- A promoted club's name is drawn fresh and can repeat one from an earlier
  league.
- Nobody has looked at any of these screens in a live window with a pad.
  Every frame check was a headless `--write-movie` capture.

## Career overhaul (2026-12-23): grounds, short seasons, league stats, choices, retirement

The user's list after playing a Season 1 Juniors and a Season 9 Country
career. All of it is Career only; the quick-play modes are untouched.

**The pathway** (`CareerSeason.LEAGUES`, one row per grade):

| Grade | Clubs | Games | Ground | Names |
|---|---|---|---|---|
| JUNIORS U18s | 12 | 6 | park oval (Field 1) | club |
| REPRESENTATIVE | 12 | 12 | bush oval (Field 2) | club |
| ACADEMY | 12 | 6 | regional oval (Field 3) | "<Suburb> Academy" |
| SENIORS | 12 | 12 | regional oval | club |
| STATE | 8 | 6 | small stadium (Field 4) | the real states and territories |
| COUNTRY | 12 | 12 | small stadium | club |

The regional oval covers Academy and Seniors; State and Country play on the
small stadium (2026-12-23, user decision). `Field._apply_environment` reads the league's ground
when `GameState.career_active`, and never writes `Settings`, so quick play's
FIELD choice survives. The Edit Player backdrop follows it too
(`CharacterBackdrop.follow_career_field`). Saves from before the change
rebuild with the old 12-club, 12-game shape (`LEGACY_*`).

**Season choices.** A promotion is *earned* (`CareerProfile.promotion_earned()`:
top `CAREER_PROMOTION_PLACES` and more than half the games won) but never
forced. The Season Summary's outcome chips are buttons: "PROMOTED TO X"
moves you up to a new club, "ANOTHER SEASON IN Y" stays (the only chip when
the move was not earned, so a side that missed out plays the grade again).
START SEASON N takes the first path on offer. A good first season can go up
at once; there is no wait for season two. `start_next_season(move_up)` will
not move you up unearned. RETIRE (with a confirm) is on offer at every
season's end; the career is filed and `retired` is saved.

**League stats.** Every other club's 18 players get box scores from
`CareerLeagueStats.simulate_team()` (goals and behinds exactly the scoreline,
the rest dealt by role, quality and form around `CAREER_SIM_*`, which are
unplaytested feel guesses). They are not saved: `league_player_rows()`
recomputes them from the played rounds, so old saves work and nothing can
drift from the ladder. A played match stores the real opponent tallies on the
round (`opponent_stats`). The dev sim (F8; F9 for the rest of the season) now
also simulates your own squad's box score, so VIEW STATS moves with the ladder
(a simmed round earns no upgrades). The stats page has MY TEAM and LEAGUE
scopes; LEAGUE is the top 18 for the stat, and your player is shown against
that (their true rank and the gap to 18th, in a row under a divider when
outside it).

**Retirement.** A new Retirement screen (b-roll of the player on the grounds
the career visited, congratulations, the career in numbers, season by season,
START A NEW CAREER, MAIN MENU, and a **locked** "Want to start coaching?"
button: the placeholder for the coaching mode, a team-management and tactics
dashboard like the user's AFL analysis dashboard). The main menu's CAREER card
opens it while the saved career is retired.

**Screens touched:** Create/Edit Player (tabs, per-row icons, spacing as in the
main-menu character screen), Dashboard (ground, F9, redirect when retired),
Pregame (match-up card: ground, ladder places and records, ratings by area,
your player, what the finish is worth), Season Summary (chips, START, RETIRE,
a scrolling seasons list so nothing clips), Stats (league scope), Retirement
(new). The Fixture screen is unchanged and works at 6 rounds and 8 clubs.

**Checks.** `scripts/dev/career_check.gd` (in `run_checks.ps1`) covers the
league table, a simmed season in every grade (ladder totals, goals add up to
scores for every club), a played match's tallies, promotion/stay/retire and
every Career screen building in each state. `CareerFixtures` +
`ui_tour --career=NAME` give any Career state without touching the save.

**Not done / open:** (finals are done, see below) no match awards or best-and-fairest; the
retirement b-roll uses the idle pose only; the league leaderboard's numbers
are generated, not the AI's real play; nobody has played the new flow live.

## Finals and health (2026-12-25): finals, injuries, recovery

**Finals.** Each grade has a `finals` size in `CareerSeason.LEAGUES`: the top 4
play (Semi Finals, then the Grand Final) in the 6-game grades (Juniors,
Academy, State, where State's 8 clubs send half), the top 6 in the 12-game
ones (Representative, Seniors, Country: Semi Finals 3v6 and 4v5 with the top two
on a bye, Preliminary Finals, Grand Final). Every round is re-seeded best v worst
(`CareerSeason.finals_pairings()`), a series is drawn by `CareerProfile._ensure_finals()` when the last round is
recorded (also for a save from before finals, from the ladder) and kept in
`CareerProfile.finals` = `{seeds, rounds:[{name, games, byes}], out, premier}`.
Every game that is not yours is simmed straight away; yours is a real match you
play from the Dashboard's "Finals · Semi Final" card. A loss ends your season (the
rest of the finals are simmed so the season can end), a win moves you on. A
level real final goes to the higher seed (no extra time yet), a simmed one is
never level. `season_complete()` still means "every round is in";
`season_over()` is rounds + finals and is what the Season Summary, "start next
season" and retiring wait on. The flag always earns the move up (promotion rule:
top 2 with a winning record, or premiers); in the top grade "champions" means
premiers. Real finals add to career stats and earn upgrades, not to the season's
stats (the league tables compare everyone over the same rounds). The Dashboard
swaps the ladder for the bracket (`CareerFinalsView`) once it is drawn; the Match
End card says what a final settled; summaries and retirement count premierships.

**Health and injuries.** `CareerHealth` (static helpers) and the profile's
`health`, `injury`, `recovery_hours_left`, `recovery_used`, `played_hurt`.
`PlayerController.body_hit` fires on every fall (sized by the hit's impulse) and every
knock that costs balance; `full_game.gd` tallies your player's into a
`CareerHealth.Load` and sends it as `body_load` with the result. At full time a
match costs base wear plus falls plus knocks (capped), the week's rest brings 8% back,
and an injury roll (seeded off the career, round and body, never a match-contest
roll) can only land on a body worn under 55% or after one huge hit: minor,
moderate or major. Below 70% health your player's speed, jump, agility and kick
power and accuracy are scaled down up to 20% (at 0%). Injured rounds are simulated
without you (no game, no stats) and take a game off the layoff.

**Recovery.** Edit Player's PLAYER tab ends with HEALTH (bar, % or INJURED) and
RECOVERY (hours left); Enter or a click opens the Recovery card. Six hours a week to
spend: ice bath (1 h, +6%), massage (2 h, +13%), physio (3 h, +20% and a game off a
minor or moderate injury), injection (2 h, +25%, plays you through a minor or moderate
injury this round, then it flares: a game longer and 12% health), surgery (6 h, a major
injury only, once: 8 games become 4). The same treatment twice a week gives half. It is a row
under HEALTH rather than a chip beside it: the StatRow's bar and value columns leave no room.

**Numbers.** All `Tuning.CAREER_*`, unplaytested feel guesses. `body_load_probe.tscn`
(AI v AI, same physics) gives the floor: a whole 4 x 120 s match put 0.6 falls and 8.7
knocks on an average player (seed 2), costing 7.8 health on average (4 of that is the base
wear), 13 at the 90th percentile and 15.7 at the worst. A fresh body was never injured; a body
at 45% was in 4 of 36 cases. A human in the packs takes more (tackled, bumped), perhaps
twice that, so a rough match costs 15-25 and a week of rest (+8) plus six recovery hours
(up to ~25-30) can win it back: the numbers were left to sit there until someone plays it.

**Checks.** `career_finals_check.gd` (in `run_checks.ps1`): bracket maths for 4 and 6
teams, a simmed season with finals in every grade, your own finals as real matches
(win, loss, level), the season waiting for the finals, health maths, every
treatment, injuries (sit-out, injection, surgery, off-season), the legacy save
reading, a ConfigFile round trip of a mid-series bracket, and each Career screen in
the new states. Fixtures: `finals`, `finals_gf`, `premiers`, `finals_out`, `missed`,
`injured`, `final_won`, `final_lost`.

**Not done / open:** no extra time in a drawn final; no injury news or "return
round" on the Dashboard card beyond the header line; surgery cannot be
chosen for a minor injury (by design); the Coach mode that will use the weekly
hours has its own audit (`docs/COACH_MODE_AUDIT.md`).
