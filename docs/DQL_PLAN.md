# Stage 4: deep Q-learning for team positioning (plan, 2026-12-25)

Status (2027-01-02): **D1 to D4, E3 and E3b done.** In the leading drill the
trained network beats today's AI, but not a fixed rule, so it has not learned to
read the play (E3b below). No match in the game uses a network, and nobody has
watched one play. Coach mode is being built alongside, by another session; what
the AI decides on the field is this plan's.

Decided by the user: team positioning, reward marks + territory, start from
today's AI. The extra reward terms below are logged separately, so their weights
(`dql_train.py`, `rewards()`) can change without new matches.

## Built

| Piece | Where |
|---|---|
| What a player sees (51 numbers) and the nine choices | `scripts/mechanics/dql_state.gd` |
| Choosing, and the forward pass | `dql_policy.gd`, `dql_net.gd` |
| Where it acts | `AIBrain._learned_run`, on off-ball runs in live play only; `AIBrain.policy` is null in every real match |
| One headless training match | `scenes/dev/dql_match.tscn` |
| Learner and evaluation (numpy) | `scripts/dev/dql_train.py train` / `eval` / `check` |
| Check | `scenes/dev/dql_check.tscn` (in `run_checks.ps1`) |
| The leading drill | `scenes/dev/dql_drill.tscn`, `dql_train.py --task drill`; run it with a window to watch |

Train from a copy of the project (`--project`), with its own `config/name`, so
editing the checkout doesn't change a run half way. Runs go in `userdata/dql/`.
A file named `stop` in the run folder ends it cleanly, and the same command
resumes it.

**Proof that nothing changed:** with `get_instance_id()` uses pinned to player
numbers in both, the old and new `ai_brain.gd` play four seeds identically; a
policy forced to KEEP replays a match exactly.

**Speed (D2).** Processor seconds for a 30 s match: 32 as it was, 29.5 with the
HUD off (same match, so it is off), 20 with animation off (a different match, so
it stays on). Training uses the game as it plays.

## First practice run (2026-12-30)

The `free` task: a player is paid only for being far from an opponent while his
side has the ball, 6 to 40 m from the carrier. 240 matches of 90 s, about 590,000
decisions, five matches at once for about an hour and a half
(`userdata/dql/free1`, not in git). Then 36 matches against today's AI on the same
seeds, per side:

| | today's AI | with the network | change, ± standard error |
|---|---|---|---|
| metres to nearest opponent, side with ball | 4.7 | 9.2 | +4.57 ± 0.10 |
| marks | 3.0 | 1.8 | -1.19 ± 0.41 |
| kicks | 6.5 | 5.2 | -1.36 ± 0.43 |
| time within 3 m of a man when defending | 36% | 11% | -25 ± 1 points |
| territory | -0.08 | -0.13 | -0.05 ± 0.29 |
| score | 1.3 | 0.8 | -0.44 ± 0.52 |

It chose: drop 25%, back 22%, do as the AI would 15%, find space 14%, toward the
ball 9%, corridor 8%, goal side 5%, forward and wider 3%.

The learning works, and it learned exactly what paid: go behind the play, where
nobody is, and stop manning up, which was never paid for. **Not for the game.**

The `full` reward, measured over one match as the sum of each part's size per
player: territory 8.5, marks 6.0, winning and losing the ball 3.0, goals 2.0,
crowding 1.0, own mark 0.1. No personal term swamps the team's.

## D4: the real reward (2027-01-01)

The `full` reward, one side learning per match against today's AI: 719 matches,
1.76 million decisions, 110,000 learning steps, four hours
(`userdata/dql/full1`, not in git). Marks, territory and openness in the training
matches were flat from the first hundred to the last.

Then 36 matches on the same seeds, per side per 90 s. "Sure only" uses a choice
when the network rates it more than that far above "do as the AI would"
(`eval --margin`), so it departs from today's AI less often.

| | today's AI | as trained | sure only, 0.16 | sure only, 0.4 |
|---|---|---|---|---|
| departs from today's AI | | 81% | 24% | 9% |
| marks | 2.8 | 2.3 (-0.50 ± 0.35) | 2.4 (-0.39 ± 0.37) | 2.6 (-0.22 ± 0.30) |
| territory | 0.04 | -0.06 (-0.10 ± 0.27) | 0.33 (+0.29 ± 0.34) | -0.26 (-0.30 ± 0.24) |
| score | 2.1 | 0.8 (-1.28 ± 0.57) | 1.3 (-0.81 ± 0.67) | 1.3 (-0.86 ± 0.49) |
| time within 3 m of a man when defending | 36% | 17% | 32% | 33% |
| metres to nearest opponent, side with ball | 4.8 | 7.3 | 5.2 | 4.9 |

**Nothing beats today's AI**, its surest choices included. Why:

- **The reward is shared by 18 players**, so one player's choice barely moves it.
  The network rates the nine choices nearly alike: its favourite beats "keep" by
  a median of 0.07, where a mark is 1.
- **The events are rare.** The whole run saw about 4,000 marks.
- So it overrides a hand-tuned AI on differences that are mostly noise.

More of the same training is not likely to fix that. What might:

1. **Narrow it to leading runs** (recommended): the network drives off-ball
   players only when their side has the ball, and each is paid for the marks he
   takes himself and the ground they gain, less turnovers. Defence stays today's
   AI. The choice then bears directly on the player who made it.
2. Keep the whole side and learn the team's value as the sum of the players'
   ([VDN](https://arxiv.org/abs/1706.05296), in the table below).

## E3: leading runs (2027-01-02): did not beat today's AI

The network chose only while a teammate had the ball (reward under Roadmap).
409 matches, 612,000 choices, 2,343 marks, about four hours
(`userdata/dql/lead1`, not in git; a video render on the same PC stopped it once).
Then 72 matches on the same seeds, per side per 90 s:

| | today's AI | with the network | change, ± standard error |
|---|---|---|---|
| departs from today's AI | | 76% (corridor 45%, to the ball 20%) | |
| kicks marked by the man aimed at, or a teammate | 2.25 | 1.76 | -0.49 ± 0.23 |
| marks | 2.76 | 2.35 | -0.42 ± 0.27 |
| kicks meant for a man that the other side got | 1.39 | 1.69 | +0.31 ± 0.20 |
| territory | -0.07 | -0.37 | -0.30 ± 0.24 |
| score | 1.90 | 1.50 | -0.40 ± 0.50 |
| metres to nearest opponent, side with ball | 4.87 | 5.55 | +0.68 ± 0.08 |

A 12-match test at the end of training had shown nothing either way: too small.

**Why: it saw no difference between its choices.** Between its favourite and
"keep" the median gap was 0.005, where a mark is 1; the nine values in one state
had a spread of 0.004. It learned what a position is worth and not what a choice
is worth, so its picks were noise.

**Tested, not guessed** (`dql_train.py probe`: every choice at random, both sides,
60 matches each, on the training copy of the game):

| share of choices after which the ball was kicked to him | held 0.5 s | held 3 s |
|---|---|---|
| keep (today's AI) | 0.75% | 2.89% |
| back | 0.69% | 3.50% |
| forward | 0.72% | 2.80% |
| find space | 0.53% | 2.77% |
| wider | 0.60% | 2.48% |
| to the ball | 0.81% | 2.46% |
| drop | 0.51% | 2.36% |
| corridor | 0.65% | 2.35% |
| goal side | 0.56% | 1.66% |
| chi-squared across the nine (15.5 is the 5% line) | 12.8: alike | 20.9: they differ |

Deciding twice a second, each choice is overwritten before it can matter. Held
for a whole lead the choices do differ, but modestly: nothing is clearly better
than today's run on average, and the marked shares are all about 1.0 to 1.4%.
Whether one is better *in a given situation* is what a network would have to
learn. The test is a rough one (choices in one possession are not independent).

## E3b: the leading drill (2027-01-02): beat today's AI, not a fixed rule

A kicker, six forwards and six man-marking defenders (0.3 s behind their man),
reset after every kick. The players, marking and kick are the match's. A
forward's choices are "today's AI" or a lead at the kick-to-kick tutorial's
angles (back at the kicker, 40 degrees off it, across, deep, away), one choice a
lead. The marking-cue MLP only times a press, so it has no part in the choice;
marking is as in matches (`--cue=mlp` to compare).

**Two things the match AI does that stop a lead paying**, both worked round in
the drill and unchanged in matches:

- Once the ball is kicked only the teammate closest to where it will come down
  goes for it. The man who led usually pulls up and the kick sails past: a lead
  40 degrees back at the kicker was marked 3% of the time, and 16% when he runs
  on (`--run-on`). Today's AI gets 9%.
- The kicker judges range to where a man is now, so a kick to one running back
  at him can land under the 15 m a mark needs.

**Random choices first** (`probe`): held 1 s the nine are alike (chi-squared
5.3); held for the whole kick they are far apart (679).

**Trained:** 204 runs of 40 kicks, about 80,000 choices and 9,500 learning steps,
an hour and a half (`userdata/dql/drill1`, not in git). On 960 starts it had not
trained on, marks a kick went from 0.60 to 0.74 (+0.14 +/- 0.02) and ground a
kick from 12 to 18.5 m, with intercepts unchanged. It chose: across to the left
41%, deep left 25%, across right 15%.

**Then against fixed rules**, and other defenders (480 kicks a cell, the same
starts; `--def-lag`, `--defence=match`; standard errors 0.02 to 0.035):

| marks a kick / ground a kick (m) | man-marking | man-marking, no delay | match AI defenders |
|---|---|---|---|
| today's AI | 0.60 / 12 | 0.55 / 11 | 0.63 / 12 |
| the network | 0.72 / 18 | 0.59 / 17 | 0.88 / 25 |
| everyone runs across | 0.70 / 20 | 0.64 / 20 | 0.88 / 27 |
| everyone runs deep | 0.71 / 28 | not run | not run |

**The gain is real and it is not learning to read the play.** Any committed run
by all six does as well: today's forwards average 3.8 m/s when the kick goes, a
quarter of them under 2 m/s, against 7.5 m/s on a set run. "Everyone runs deep"
beats the network on the network's own reward, so it did not even find the best
fixed choice. The likely reason (not tested): with the others choosing at random,
a deep run is marked 2% of the time against 9% for today's AI; it pays only when
all six go, and each forward learns what his own choice is worth with the others
as they are.

**E3c, next:** one choice for the whole forward line (a set play a kick), so the
coordination is inside the choice. Judge it against the best fixed rule as well
as today's AI, and give the drill starts that want different runs (kicker on the
boundary, defenders bunched or zoned), or a rule will always do.

## Roadmap (2027-01-02)

The user's aim: learn DQL, apply it to the game, and show results. It should end
up under the tactics and coaching (a changed game plan makes the AI play
differently, later a play style a team), and under difficulty (reactions and
decisions, not only stats). Each experiment is judged against today's AI and
leaves something to post.

| | Experiment | Done when | To show |
|---|---|---|---|
| E1 | Get free (done) | behaviour changed | it did exactly what it was paid to |
| E2 | Whole side, team reward (done: no) | measured | when everyone is paid, no one learns |
| E3 | Leading runs, own marks (done: no) | more marks and found kicks than today's AI, 2 standard errors, territory and score not down | credit for your own act |
| E3b | Leading drill, one choice per lead (done: beat today's AI, not a fixed rule) | found more often than today's AI in the drill, then in matches | a choice has to last long enough to matter |
| E3c | **One run picked for the whole forward line** | beats the best fixed rule on starts it didn't train on | the network reads the play |
| E4 | Watch it: a switch to play a match with the network | you have watched it | before and after clips, where players lead |
| E5 | Styles: the plan's numbers as inputs, reward weighted by style | corridor and boundary play measurably differ | one network, two game plans |
| E6 | Difficulty: decision rate, random choices, older copies | each level beats the one below | the same players, harder to beat |
| E7 | Coach: pick a plan from the match state (a bandit first) | beats a fixed plan | simulated matches on the dashboard |

**E3's reward, per player:** 1 for a mark he takes plus the ground that kick
gained (per 50 m), -0.5 for a kick meant for him that the other side gets, and a
hint: the change in how much the carrier wants to kick to him
(`DqlState.pass_score`), as a potential, so it cannot change which lead is best.
The network is asked only while a teammate has the ball, within 65 m. Judged on
marks, kicks found and cut off, ground per mark, territory and score.

**What could sink it:** about 3,000 marks a side is still little data; and the
rule-based AI's own lead-runner count made no certain difference to a match
(`COACH_MODE_AUDIT.md` section 4).

**What E5 needs from the game.** At first the three pregame tactics barely reached
play. Since `543ebf7` (2027-01-02, Coach mode) both sides carry a plan, Formation
works at 18 a side, and `CoachGamePlan.PARAM_NAMES` is 13 numbers: E5's inputs.
Whether each changes the box score is Coach mode's to show
(`COACH_MODE_AUDIT.md`). Training matches still give neither side a plan.

## What was asked for

From the user's notes (`draftingar2dql.md` and the weekly notes) and the brief:

- Teach **behaviour over time**, not one action: state, action, reward, new
  state, update, repeat.
- **Team positioning.** Teammates stand still while their opponent leads up;
  first use should show which players are stagnant.
- **Reward = marks + territory** (for example).
- **Simulate many CPU v CPU games.**
- "A team with no coach": it learns from the scoreboard and the umpire. A coach
  comes in later.
- It becomes the difficulty setting's second half: not only better stats but
  tendencies, decisions and reactions; and it gives the ball-movement settings
  more meaning.

The goal now is a trained model that plays the game, to close off Stage 4.

Elsewhere: `docs/ML_AI_AUDIT.md` section 10 makes Stage 4 the home of difficulty
and movement. An older audit note proposed DQL for the **ball carrier** instead
(move, kick, handball, bounce); this plan follows the positioning version.
`docs/GAME_AUDIT.md` and the weekly notes gate DQL on a playtest of the off-ball
flow and a last marking audit: training on behaviour nobody has played bakes it
in.

## What the research says

| Finding | What it means here | Source |
|---|---|---|
| DQN: learn action values from replayed experience with a slow-moving target copy | The base algorithm, the paper on the reading log | [Mnih 2013](https://arxiv.org/abs/1312.5602), [2015](https://www.nature.com/articles/nature14236) |
| Plain DQN overestimates values | Use Double DQN | [van Hasselt 2016](https://arxiv.org/abs/1509.06461) |
| Google Research Football: scoring only is hard to learn from; a reward for gaining ground toward goal ("checkpoint") helps | Territory is that reward. Good choice already | [Kurach 2019](https://arxiv.org/abs/1907.11180) |
| Its DQN (Ape-X) results on full 11 v 11 are at **500 million steps**; Google's blog says 20 million only beats the easy side | We will have a few million. Learning football from nothing is out of reach; narrow the problem | same |
| Shaping a reward as the change in a potential does not change which policy is best | Make territory `new ball position - old`, never "being far forward" | [Ng, Harada, Russell 1999](https://people.eecs.berkeley.edu/~russell/papers/icml99-shaping.pdf) (not re-read; standard result) |
| Teammates can share one network, each acting on its own view | One policy, 18 players, 18 times the experience | [Tampuu 2017](https://arxiv.org/abs/1511.08779); [survey](https://arxiv.org/pdf/2006.07869) |
| One shared team reward lets idle players be paid for others' work | Add a small personal term; watch for stragglers. VDN or QMIX if it still happens | [VDN](https://arxiv.org/abs/1706.05296), [QMIX](https://arxiv.org/abs/1803.11485) |
| Learning a correction on top of a working controller is far quicker than learning the whole thing | Start from today's AI (below) | [Silver 2018](https://arxiv.org/abs/1812.06298) |
| No published work on RL positioning for Australian football was found (one search) | Soccer is the nearest reference | |

Your own racing experiment is the other source: DQL there **diverged** (loss 54
to 103) from reward shaping, bootstrapping, and training on logged data that did
not match what the model then did. So: learn online from the model's own
matches, judge by evaluation matches rather than loss, and keep the reward small
and checked.

## Design

### Who the network drives

The **off-ball players** of a side: supporting, defending and shadowing
(`AIBrain._think_support`, `_think_defend`'s non-pressers, `_shadow_or_zone`).
The carrier's disposal, the player chasing a loose ball, the one pressing the
carrier, the ruckmen and the centre-square rule stay rule-based. The network
chooses where a player **tries** to run; marks and tackles are still decided by
bodies and timing (`RULES_REFERENCE.md` section 3).

### Actions, chosen about twice a second

Nine, each a correction to where today's AI would send him:

| # | Action |
|---|---|
| 0 | do what the AI does now |
| 1 / 2 | 12 m further forward / back |
| 3 / 4 | 12 m wider / toward the corridor |
| 5 | toward the ball (offer support) |
| 6 | away from the nearest opponent (find space) |
| 7 | goal side of the nearest opponent (man up) |
| 8 | to where the ball will land, or behind the contest |

An untrained network picks 0, so it starts playing exactly like today's game and
can only be kept if it does better. Existing movement code does the running.

### State: about 45 numbers, from the player's own view

Flipped so his side always attacks the same way (both teams can then share one
network): his position and speed; the ball's position and speed; who has it (us,
them, loose); the carrier; his formation slot and line; whether he is a ruckman;
the four nearest teammates and four nearest opponents; time left and margin.

Later, an attention layer over all 36 players instead of the four nearest (the
idea in your note on the Transformer paper).

### Reward, per decision

| Term | Value | Why |
|---|---|---|
| territory | change in the ball's distance toward our goal, per 50 m | the brief |
| mark | +1 ours, -1 theirs | the brief |
| goal / behind | +2 / +0.3 ours, minus theirs | the scoreboard |
| possession | +0.3 won, -0.3 lost | stops handball loops paying |
| personal | +0.5 to the player who took the mark; -0.05 while within 4 m of a teammate | credit, and no bunching |

All terms but the personal ones are the same for every teammate and the mirror
image for the opposition. The values are first guesses.

### Learning

- Double DQN, a replay buffer of about a million decisions, 5-step returns,
  Huber loss, clipped gradients, a target copy.
- Network 45 → 64 → 64 → 9 (about 7,000 weights), small enough to run in
  GDScript for 36 players and to show on the ML page.
- **Actors are the game itself**: headless matches (the `plan_ab` harness)
  write their decisions to files. A Python learner (numpy, already installed;
  nothing to download) trains and writes new weights that the next matches load.
  The game reads weights from JSON and runs the forward pass, as the MLP stage
  does.
- Opponent: today's AI first. Then frozen earlier copies of itself.

### How much experience we can make

Measured 2026-12-30 on this PC, with other programs running: 4.3 match-seconds
per second with five headless matches. With one learning side that is about 115
decisions a second: **roughly 3 million in an 8 hour night.** A simpler 2D copy
of the game would be far faster but teaches a different game, which is the gap
that sank the racing run.

### Judging it

`scripts/dev/plan_ab.py`'s method: learned side against today's AI, ends
swapped, 30 or more matches. Report marks, territory, margin, retention and
tackles with their error bars. Success: ahead on marks and territory by at least
two standard errors, and it looks like football when you watch it. A positioning
change that only wins by looking broken is a failed run.

### Later: difficulty and the coach

- Difficulty: copies saved at different points of training, a slower decision
  rate and some random choices for reactions, plus the stat offsets that exist.
- Coach: feed the game plan's sliders in as extra inputs, or train with
  different reward weights (territory against marks is direct play against
  possession), and the coach picks. Nothing in this stage depends on it.

## Phases

| Step | What | Done when |
|---|---|---|
| D1 | State, nine actions, reward and decision logging in the match; network forward pass in GDScript | With action 0 forced, matches replay exactly as today |
| D2 | Speed up the headless match | Profiled; throughput recorded |
| D3 | Python learner and the actor loop; a tiny task first (get free of your man) | The curve rises and you can see the behaviour |
| D4 | Full reward against today's AI, overnight runs | Evaluation beats today's AI, or a written reason why not |
| D5 | Self-play against frozen copies | Beats the D4 copy |
| D6 | DQL tab on the ML page, in-match switch, difficulty levels | Your playtest |

A negative result at D4 is a result: the ladder's other stages were also closed
on what was measured. From E3 on, the roadmap above is the order of work.
