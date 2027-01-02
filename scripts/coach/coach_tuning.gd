class_name CoachTuning
extends RefCounted
## Every number in Coach mode's foundations (docs/COACH_MODE_AUDIT.md). Kept out
## of scripts/tuning.gd because these are the rules of the training week, not of
## play: a match reads only DEFAULT_LEVEL, and what an attribute does on the
## field is in tuning.gd.
##
## All of them are unplaytested feel guesses. scripts/dev/coach_check.gd prints a
## season table from them, which is the thing to look at before changing one.

# --- The week ------------------------------------------------------------
const WEEKLY_MINUTES := 240          # team training time; unplaytested feel guess

# --- Attributes ----------------------------------------------------------
## The same 0..9 ladder Career uses (Tuning.CAREER_ATTRIBUTE_LEVELS), held as a
## float so a week of training can move a level by a fraction.
const LEVELS := float(Tuning.CAREER_ATTRIBUTE_LEVELS)
const DEFAULT_LEVEL := 4.0
## Attributes a match reads today (full_game.gd _apply_stats). The rest are
## trained and stored but change nothing on the field until hooked up, and any
## screen must say so.
const LIVE_ATTRIBUTES: Array[String] = [
	"speed", "agility", "jump", "kick_power", "kick_accuracy", "endurance", "marking",
]
const COACH_ONLY_ATTRIBUTES: Array[String] = [
	"acceleration", "strength", "tackling",
]

# --- Growth --------------------------------------------------------------
const MAX_WEEKLY_GAIN := 0.45        # levels, the ceiling for one attribute in one week; unplaytested feel guess
const STIMULUS_SCALE := 1.0          # weighted hours at which a week reaches 63 % of that ceiling; unplaytested feel guess
const HEADROOM_FLOOR := 0.15         # a level-8 player still creeps up; unplaytested feel guess
const FOCUS_BONUS := 1.25            # stimulus on a player's focus attribute; unplaytested feel guess

# --- Load and fatigue ----------------------------------------------------
## Load is minutes x intensity. A full match is about a training week's worth
## (AFL clubs put half a season's load in games), so it is set near one.
const MATCH_LOAD := 140.0            # unplaytested feel guess
const FATIGUE_PER_LOAD := 0.002      # fatigue (0..1) per load unit; unplaytested feel guess
const WEEKLY_RECOVERY := 0.55        # fatigue shed in a week at average endurance; unplaytested feel guess
const RECOVERY_PER_ENDURANCE := 0.04 # +/- this share of recovery per endurance level from DEFAULT_LEVEL; unplaytested feel guess
const FATIGUE_THRESHOLD := 0.4       # below this fatigue costs nothing; unplaytested feel guess
const FATIGUE_GAIN_PENALTY := 0.7    # share of gain lost at fatigue 1.0; unplaytested feel guess

# --- Injury risk ---------------------------------------------------------
## The load spike is this week's load over a running average of the last few
## (the acute:chronic workload ratio). The science behind the ratio is disputed;
## it is here because "don't ramp up suddenly" is a good game rule.
const CHRONIC_ALPHA := 0.25          # about a four-week memory
const CHRONIC_START := 260.0         # a normal week, so week one is not a spike
const CHRONIC_FLOOR := 100.0         # stops a rested player's ratio exploding
const SPIKE_RATIO := 1.3
const SPIKE_RISK := 2.0              # risk multiplier added per 1.0 of ratio over SPIKE_RATIO; unplaytested feel guess
const FATIGUE_RISK := 3.0            # risk multiplier added per 1.0 of fatigue over the threshold; unplaytested feel guess
const INJURY_RISK_MAX := 0.25        # per player per week; unplaytested feel guess

# --- Game plan -----------------------------------------------------------
## Familiarity is how well the plan has been drilled, 0..1. It decays a little
## each week and drops when the plan is changed.
const FAMILIARITY_START := 0.5       # unplaytested feel guess
const FAMILIARITY_DECAY := 0.04      # per week; unplaytested feel guess
const FAMILIARITY_CHANGE_COST := 0.5 # lost per 1.0 of mean slider movement; unplaytested feel guess

# --- Quick score (a Coach game nobody watches; CoachQuickScore) -----------
## Scoring shots a side gets a minute of play when everything is even, measured
## from AI-v-AI matches in the engine (2027-01-02, 46 shots: within 15% or so),
## so a simulated score and a watched one sit on the same ladder.
const SIM_SHOTS_PER_MINUTE := 0.30
const SIM_ACCURACY := 0.47           # share of shots that are goals (same measurement)
## Everything below is a design number: the engine is too noisy to measure a
## tactic's effect on the score. Each is the share a side's shots change by.
const SIM_MIDFIELD := 0.020          # per OVR point our midfield is better than theirs
const SIM_LINE := 0.015              # per OVR point our forwards are better than their defenders
const SIM_ACCURACY_PER_KICK := 0.35  # accuracy per 1.0 of forwards' kick_accuracy above the usual
const SIM_KICK_USUAL := 0.55         # a generated squad's mean kick_accuracy
const SIM_ATTACK_FOR := 0.14         # ATTACKING formation: we score more ...
const SIM_ATTACK_AGAINST := 0.14     # ... and concede more. DEFENSIVE: both the other way
const SIM_COUNTER := 0.10            # extra for a DEFENSIVE side against an ATTACKING one
const SIM_TIGHT := 0.10              # TIGHT pressure: they score less (LOOSE: more)
const SIM_MAN_UP := 0.03             # man on man: both score a little less
const SIM_KEEP_SLOWER := 0.08        # keeping the ball: fewer shots at both ends
const SIM_KEEP_ACCURACY := 0.04      # ... but better ones
const SIM_KEEP_BEATS_PRESS := 2.0    # keeping the ball turns a tight press against its side
const SIM_RUN := 0.08                # run and carry: more shots, unless they press tight
const SIM_DIRECT := 0.08             # straight at goal: more shots, worse ones
const SIM_DIRECT_ACCURACY := 0.04
const SIM_WIDE := 0.06               # round the boundary: lower scoring both ways
const SIM_ENDURANCE := 0.10          # per full scale of endurance over theirs
const SIM_TIRING := 0.06             # running and pressing cost this at zero endurance
