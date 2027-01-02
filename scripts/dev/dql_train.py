"""Deep Q-learning for off-ball positioning: the learner (docs/DQL_PLAN.md).

The game is the actor. Headless all-AI matches (scenes/dev/dql_match.tscn) play
with the current network and write down every choice; this reads them, learns
(Double DQN, n-step returns, a replay buffer, numpy only) and writes new weights
the next matches load.

    python scripts/dev/dql_train.py train --run userdata/dql/free1 --task free --matches 300
    python scripts/dev/dql_train.py eval  --run userdata/dql/free1 --seeds 16
    python scripts/dev/dql_train.py check --run userdata/dql/check --seconds 20
    python scripts/dev/dql_train.py train --run userdata/dql/drill1 --task drill --matches 2000 --reps 40

The `drill` task plays the leading drill (scenes/dev/dql_drill.tscn) in place of
a match: a kicker, six forwards and six defenders, and what a "match" is here is
one run of --reps kicks.

`--project` is the game folder the matches run from. A copy of the project keeps
a long run safe from edits to the checkout; give it its own config/name so it
has its own user:// folder.

A run folder holds weights.json (what the game loads), state.npz (to resume),
train.csv (one row per match) and eval.csv (learned side against today's AI on
the same seeds). Judge by eval.csv, not by the loss.
"""

import argparse
import concurrent.futures
import csv
import hashlib
import json
import math
import shutil
import subprocess
import sys
import time
from pathlib import Path

import numpy as np

GODOT = r"D:\Downloads\Godot_v4.6-stable_win64.exe\Godot_v4.6-stable_win64_console.exe"
SCENE = "res://scenes/dev/dql_match.tscn"
DRILL_SCENE = "res://scenes/dev/dql_drill.tscn"

# Must match DqlState.SIZE / CHOICES and dql_match.gd's TERMS; checked per match.
STATE = 51
CHOICES = 9
HEAD = 4  # player, frame, quarter, choice
TERMS = [
    "territory", "marks_for", "marks_against", "goals_for", "goals_against",
    "behinds_for", "behinds_against", "won", "lost", "own_marks",
    "crowded", "nearest_opp", "we_hold", "to_carrier",
    "own_value", "cut_off", "potential", "chain", "picked",
]
T = {name: i for i, name in enumerate(TERMS)}
WIDTH = HEAD + STATE + len(TERMS)

SIZES = [STATE, 64, 64, CHOICES]
INTERVAL_FRAMES = 30  # Tuning.AI_DQL_INTERVAL at 60 Hz
GAMMA = 0.95          # per decision interval: a reward 10 s off counts about a third
N_STEP = 5
BATCH = 128
LEARNING_RATE = 5e-4
TARGET_EVERY = 500    # learning steps between copies of the network to the target
# Learning steps per new decision. With BATCH this replays each about 8 times.
STEPS_PER_DECISION = 1.0 / 16.0
# The drill makes one choice a rep, so its decisions are few and worth replaying.
DRILL_STEPS = 1.0 / 8.0
REPLAY = 400_000
WARMUP = 5_000
# Times a match that overran --timeout is started again before it counts as failed.
TRIES = 4
# The `lead` task's reward: what a kick cut off on its way to him costs, and the
# weight of the hint (how much the carrier would like to kick to him).
CUT_OFF_COST = 0.5
HINT = 0.5
# The `drill` task: his own mark on top of the side's.
OWN_SHARE = 0.5
# DqlState entries the drill holds still (or nearly): where his home is from him,
# the kicker's pressure and protection, time left, the score, his stamina. The
# drill can't teach them, so the learner fills them with noise and the network
# learns to leave them be; untouched, their weights would be anyone's guess the
# first time a match moved them.
DRILL_NOISE = {17: (-1.0, 1.0), 18: (-1.0, 1.0), 45: (0.0, 1.0), 46: (0.0, 1.0),
               48: (0.0, 1.0), 49: (-1.0, 1.0), 50: (0.3, 1.0)}


def rewards(task, terms, discount, done):
    """Reward for each step terms[i] -> terms[i + 1] of one player. `discount` and
    `done` are each step's, for the hint."""
    now, then = terms[1:], terms[:-1]
    d = now - then
    if task == "free":
        # The practice task: get away from your man when your side has it, near
        # enough to be any use to the carrier.
        useful = (now[:, T["we_hold"]] > 0) & (now[:, T["to_carrier"]] >= 6.0) \
            & (now[:, T["to_carrier"]] <= 40.0)
        open_ = np.minimum(now[:, T["nearest_opp"]], 8.0) / 8.0
        return open_ * useful - 0.05 * now[:, T["crowded"]]
    if task == "drill":
        # The side's marks and the ground they win, less the kicks cut off, so
        # getting out of another forward's way pays; and some for taking it
        # himself, so a choice of six can tell which of them did it.
        return (d[:, T["marks_for"]] + d[:, T["territory"]] - CUT_OFF_COST * d[:, T["marks_against"]]
                + OWN_SHARE * d[:, T["own_value"]])
    if task == "lead":
        # His own marks and the ground they won, less the kicks cut off on the
        # way to him. The hint is the change in how much the carrier wants to
        # kick to him: dense, and as a change in a potential it cannot alter
        # which way of leading is best (Ng, Harada and Russell 1999).
        potential = terms[:, T["potential"]]
        hint = discount * potential[1:] * ~done - potential[:-1]
        return d[:, T["own_value"]] - CUT_OFF_COST * d[:, T["cut_off"]] + HINT * hint
    # The real one (docs/DQL_PLAN.md "Reward"): marks and territory, the
    # scoreboard, winning the ball, and a little for the man who took the mark.
    return (
        d[:, T["territory"]]
        + 1.0 * (d[:, T["marks_for"]] - d[:, T["marks_against"]])
        + 2.0 * (d[:, T["goals_for"]] - d[:, T["goals_against"]])
        + 0.3 * (d[:, T["behinds_for"]] - d[:, T["behinds_against"]])
        + 0.3 * (d[:, T["won"]] - d[:, T["lost"]])
        + 0.5 * d[:, T["own_marks"]]
        - 0.05 * now[:, T["crowded"]]
    )


def transitions(task, rows):
    """(state, choice, n-step reward, next state, discount) from one match."""
    out = ([], [], [], [], [])
    for player in np.unique(rows[:, 0]):
        mine = rows[rows[:, 0] == player]
        if len(mine) < 2:
            continue
        frame, quarter = mine[:, 1], mine[:, 2]
        states = mine[:, HEAD:HEAD + STATE]
        terms = mine[:, HEAD + STATE:]
        # A step can span more than one interval: he was chasing, pressing or in
        # a stoppage and made no choices. The discount grows with the gap.
        gap = np.maximum(1, np.rint((frame[1:] - frame[:-1]) / INTERVAL_FRAMES))
        step_discount = GAMMA ** gap
        # A goal or a quarter break puts everyone back: nothing after it follows.
        goals = terms[:, T["goals_for"]] + terms[:, T["goals_against"]]
        done = (goals[1:] != goals[:-1]) | (quarter[1:] != quarter[:-1])
        if task in ("lead", "drill"):
            # So does losing the ball (in the drill, the next rep): the next lead is another story.
            done |= terms[1:, T["chain"]] != terms[:-1, T["chain"]]
        r = rewards(task, terms, step_discount, done)
        for i in range(len(mine) - 1):
            total, discount, j = 0.0, 1.0, i
            while True:
                total += discount * r[j]
                discount = 0.0 if done[j] else discount * step_discount[j]
                if done[j] or j - i + 1 >= N_STEP or j + 1 >= len(mine) - 1:
                    break
                j += 1
            out[0].append(states[i])
            out[1].append(int(mine[i, 3]))
            out[2].append(total)
            out[3].append(states[j + 1])
            out[4].append(discount)
    if not out[0]:
        return None
    states, following = np.array(out[0], np.float32), np.array(out[3], np.float32)
    if task == "drill":
        noise = np.random.default_rng()
        for column, (low, high) in DRILL_NOISE.items():
            states[:, column] = noise.uniform(low, high, len(states))
            following[:, column] = noise.uniform(low, high, len(following))
    return (states, np.array(out[1], np.int64), np.array(out[2], np.float32), following,
            np.array(out[4], np.float32))


class Net:
    def __init__(self, rng=None):
        self.w, self.b = [], []
        if rng is None:
            return
        for i, (n_in, n_out) in enumerate(zip(SIZES[:-1], SIZES[1:])):
            # The last layer starts at zero: every value ties, the game takes
            # the first choice, and an untrained network plays today's AI.
            last = i == len(SIZES) - 2
            scale = 0.0 if last else math.sqrt(2.0 / n_in)
            self.w.append((rng.standard_normal((n_out, n_in)) * scale).astype(np.float32))
            self.b.append(np.zeros(n_out, np.float32))

    def forward(self, x, keep=None):
        for i, (w, b) in enumerate(zip(self.w, self.b)):
            if keep is not None:
                keep.append(x)
            x = x @ w.T + b
            if i < len(self.w) - 1:
                x = np.maximum(x, 0.0)
        return x

    def copy(self):
        other = Net()
        other.w = [w.copy() for w in self.w]
        other.b = [b.copy() for b in self.b]
        return other

    def params(self):
        return self.w + self.b

    def save_json(self, path):
        layers = [{"in": int(w.shape[1]), "out": int(w.shape[0]),
                   "w": [round(float(v), 6) for v in w.ravel()],
                   "b": [round(float(v), 6) for v in b]} for w, b in zip(self.w, self.b)]
        tmp = Path(str(path) + ".tmp")
        tmp.write_text(json.dumps({"layers": layers}), encoding="utf-8")
        tmp.replace(path)


class Learner:
    def __init__(self, seed):
        self.rng = np.random.default_rng(seed)
        self.net = Net(self.rng)
        self.target = self.net.copy()
        self.m = [np.zeros_like(p) for p in self.net.params()]
        self.v = [np.zeros_like(p) for p in self.net.params()]
        self.steps = 0
        self.decisions = 0
        self.matches = 0
        self.size = 0
        self.next = 0
        self.s = np.zeros((REPLAY, STATE), np.float32)
        self.a = np.zeros(REPLAY, np.int64)
        self.r = np.zeros(REPLAY, np.float32)
        self.s2 = np.zeros((REPLAY, STATE), np.float32)
        self.d = np.zeros(REPLAY, np.float32)
        self.owed = 0.0
        self.per_decision = STEPS_PER_DECISION

    def add(self, batch):
        n = len(batch[1])
        at = (self.next + np.arange(n)) % REPLAY
        for store, values in zip((self.s, self.a, self.r, self.s2, self.d), batch):
            store[at] = values
        self.next = int((self.next + n) % REPLAY)
        self.size = min(REPLAY, self.size + n)
        self.decisions += n
        self.owed += n * self.per_decision

    def learn(self):
        """The steps owed for the decisions added. Returns (loss, mean value)."""
        if self.size < WARMUP:
            self.owed = 0.0
            return 0.0, 0.0
        losses, values = [], []
        while self.owed >= 1.0:
            self.owed -= 1.0
            loss, value = self._step()
            losses.append(loss)
            values.append(value)
        if not losses:
            return 0.0, 0.0
        return float(np.mean(losses)), float(np.mean(values))

    def _step(self):
        i = self.rng.integers(0, self.size, BATCH)
        s, a, r, s2, d = self.s[i], self.a[i], self.r[i], self.s2[i], self.d[i]
        rows = np.arange(BATCH)
        # Double DQN: the online net picks, the target net values.
        best = np.argmax(self.net.forward(s2), axis=1)
        y = r + d * self.target.forward(s2)[rows, best]
        inputs = []
        q = self.net.forward(s, inputs)
        error = q[rows, a] - y
        loss = float(np.mean(np.where(np.abs(error) < 1.0, 0.5 * error * error, np.abs(error) - 0.5)))
        grad = np.zeros_like(q)
        grad[rows, a] = np.clip(error, -1.0, 1.0) / BATCH  # Huber
        gw, gb = [None] * len(self.net.w), [None] * len(self.net.b)
        for layer in range(len(self.net.w) - 1, -1, -1):
            gw[layer] = grad.T @ inputs[layer]
            gb[layer] = grad.sum(axis=0)
            if layer > 0:
                grad = (grad @ self.net.w[layer]) * (inputs[layer] > 0.0)
        grads = gw + gb
        norm = math.sqrt(sum(float(np.sum(g * g)) for g in grads))
        if norm > 10.0:
            grads = [g * (10.0 / norm) for g in grads]
        self.steps += 1
        for p, g, m, v in zip(self.net.params(), grads, self.m, self.v):
            m += 0.1 * (g - m)
            v += 0.001 * (g * g - v)
            mh = m / (1.0 - 0.9 ** self.steps)
            vh = v / (1.0 - 0.999 ** self.steps)
            p -= (LEARNING_RATE * mh / (np.sqrt(vh) + 1e-8)).astype(np.float32)
        if self.steps % TARGET_EVERY == 0:
            self.target = self.net.copy()
        return loss, float(np.mean(q[rows, a]))

    def save(self, run):
        self.net.save_json(run / "weights.json")
        arrays = {}
        for name, group in (("w", self.net.w), ("b", self.net.b), ("tw", self.target.w),
                            ("tb", self.target.b), ("m", self.m), ("v", self.v)):
            for i, value in enumerate(group):
                arrays[f"{name}{i}"] = value
        tmp = run / "state.tmp.npz"
        np.savez(tmp, counts=np.array([self.steps, self.decisions, self.matches]), **arrays)
        tmp.replace(run / "state.npz")

    def load(self, run):
        data = np.load(run / "state.npz")
        for name, group in (("w", self.net.w), ("b", self.net.b), ("tw", self.target.w),
                            ("tb", self.target.b), ("m", self.m), ("v", self.v)):
            for i in range(len(group)):
                assert group[i].shape == data[f"{name}{i}"].shape, "another network's state"
                group[i] = data[f"{name}{i}"].copy()
        self.steps, self.decisions, self.matches = (int(v) for v in data["counts"])


def play(args, seed, learn, weights=None, epsilon=0.0, out=None):
    """One match; returns its DQL_MATCH report."""
    drill = args.task == "drill"
    command = [args.godot, "--headless", "--path", str(args.project), DRILL_SCENE if drill else SCENE,
               "--fixed-fps", "60",
               "--", f"--seed={seed}", f"--seconds={args.seconds}", f"--learn={learn}",
               f"--epsilon={epsilon}", f"--margin={args.margin}",
               f"--mode={'lead' if args.task == 'lead' else 'team'}",
               f"--hold={getattr(args, 'hold', 0.0)}"]
    if weights:
        command.append(f"--weights={weights.resolve().as_posix()}")
    if out:
        command.append(f"--out={out.resolve().as_posix()}")
    if drill:
        command.append(f"--reps={getattr(args, 'reps', 40)}")
    # Below normal priority on Windows, so a long run doesn't take the PC away
    # from whatever else is being done on it. The price: a video render can all
    # but stop a match, so one that overruns is started again, not given up on.
    for attempt in range(1, TRIES + 1):
        try:
            done = subprocess.run(command, capture_output=True, text=True, encoding="utf-8",
                                  errors="replace", timeout=args.timeout,
                                  creationflags=getattr(subprocess, "BELOW_NORMAL_PRIORITY_CLASS", 0))
            break
        except subprocess.TimeoutExpired:
            print(f"seed {seed}: timed out, try {attempt} of {TRIES} (is the PC busy?)", flush=True)
            if attempt == TRIES:
                raise
    for line in done.stdout.splitlines():
        if line.startswith("DQL_MATCH "):
            report = json.loads(line[len("DQL_MATCH "):])
            if report["state_size"] != STATE or report["terms"] != TERMS:
                raise SystemExit("dql_train: the game's state or terms differ from this script's")
            return report
    errors = [l for l in (done.stdout + done.stderr).splitlines() if "ERROR" in l]
    raise RuntimeError(f"seed {seed}: no report (exit {done.returncode}) {errors[:3]}")


def append_csv(path, row):
    new = not path.exists()
    with path.open("a", encoding="utf-8", newline="") as file:
        writer = csv.DictWriter(file, fieldnames=list(row))
        if new:
            writer.writeheader()
        writer.writerow(row)


EVAL_KEYS = ["marks", "territory", "openness", "marking", "won", "lost", "score", "kicks", "tackles",
             "targeted", "found", "cut_off", "mark_gain"]
CHOICE_NAMES = ["keep", "forward", "back", "wider", "corridor", "to_ball", "find_space", "goal_side",
                "drop"]  # DqlState.Choice, in order
# dql_drill.gd's LEAD_ANGLES, after "today's AI", and what its report counts per rep.
DRILL_CHOICE_NAMES = ["today", "at_kicker", "left_40", "right_40", "across_l", "across_r",
                      "deep_l", "deep_r", "away"]
DRILL_EVAL_KEYS = ["marks", "targeted", "cut_off", "no_kick", "mark_gain", "openness"]


def names(task):
    return DRILL_CHOICE_NAMES if task == "drill" else CHOICE_NAMES


def code_stamp(project):
    """A short name for the scripts a run plays. A saved baseline is only a fair
    pair for the code that made it: any edit, even one that changes nothing, can
    move the players' object ids, and the AI times its pacing off those."""
    digest = hashlib.sha1()
    for path in sorted(Path(project, "scripts").rglob("*.gd")):
        digest.update(path.read_bytes().replace(b"\r\n", b"\n"))
    return digest.hexdigest()[:8]


def evaluate(args, run, pool, label, baseline_only=False):
    """The learned side against today's AI, the same seeds with and without the
    network, ends swapped on odd seeds. Each number is the learned side's mean
    change from having the network, with its standard error."""
    weights = run / "eval_weights.json"
    shutil.copy(run / "weights.json", weights)
    seeds = [9000 + i for i in range(args.eval_seeds)]
    drill = args.task == "drill"  # the forwards are always the home side
    side = lambda seed: "home" if drill or seed % 2 == 0 else "away"
    stem = f"baseline_{args.reps}r" if drill else f"baseline_{args.seconds:g}s"
    cache_path = run / f"{stem}_{code_stamp(args.project)}.json"
    keys = DRILL_EVAL_KEYS if drill else EVAL_KEYS
    cache = json.loads(cache_path.read_text(encoding="utf-8")) if cache_path.exists() else {}
    missing = [s for s in seeds if str(s) not in cache]
    for seed, report in zip(missing, pool.map(lambda s: play(args, s, "none"), missing)):
        cache[str(seed)] = report["teams"]
    cache_path.write_text(json.dumps(cache), encoding="utf-8")
    if baseline_only:
        return
    reports = list(pool.map(lambda s: play(args, s, side(s), weights), seeds))
    row = {"label": label, "seeds": len(seeds)}
    picks = np.zeros(CHOICES)
    for report in reports:
        picks += report["choices"]
    row["kept"] = round(float(picks[0] / max(1.0, picks.sum())), 3)
    for key in keys:
        diffs, with_net = [], []
        for seed, report in zip(seeds, reports):
            index = 0 if side(seed) == "home" else 1
            a, b = report["teams"][index][key], cache[str(seed)][index][key]
            if a is None or b is None:
                continue
            diffs.append(a - b)
            with_net.append(a)
        diffs = np.array(diffs, float)
        row[key] = round(float(np.mean(with_net)), 3)
        row[f"{key}_change"] = round(float(diffs.mean()), 3)
        row[f"{key}_se"] = round(float(diffs.std(ddof=1) / math.sqrt(len(diffs))), 3) if len(diffs) > 1 else 0.0
    append_csv(run / "eval.csv", row)
    shown = keys if drill else ("openness", "marks", "marking", "territory", "score", "targeted", "found",
                                "cut_off", "mark_gain")
    print("eval %s: kept %.0f%%  " % (label, 100 * row["kept"]) + "  ".join(
        f"{k} {row[k]:g} ({row[k + '_change']:+g} +/-{row[k + '_se']:g})" for k in shown), flush=True)
    print("  chose " + "  ".join(f"{name} {share:.0%}" for name, share in
          zip(names(args.task), picks / max(1.0, picks.sum()))), flush=True)


def check(args, run):
    """The game's network picks what this script's picks, on the game's own
    states: random weights, one short match, every logged choice recomputed."""
    run.mkdir(parents=True, exist_ok=True)
    (run / ".gdignore").touch()
    net = Net(np.random.default_rng(args.seed))
    net.w[-1] = (np.random.default_rng(args.seed + 1).standard_normal(net.w[-1].shape) * 0.2).astype(np.float32)
    net.save_json(run / "check_weights.json")
    out = run / "check.bin"
    report = play(args, args.seed, "both", run / "check_weights.json", 0.0, out)
    rows = np.fromfile(out, np.float32).reshape(-1, WIDTH)
    values = net.forward(rows[:, HEAD:HEAD + STATE])
    chosen = rows[:, 3].astype(int)
    ordered = np.sort(values, axis=1)
    clear = ordered[:, -1] - ordered[:, -2] > 1e-3  # a near tie may round either way
    wrong = int(np.sum((np.argmax(values, axis=1) != chosen) & clear))
    used = len(np.unique(chosen))
    print(f"{report['decisions']} decisions, {int(clear.sum())} clear ones, {wrong} differ, "
          f"{used} of {CHOICES} choices used")
    for name in ("check_weights.json", "check.bin"):
        (run / name).unlink(missing_ok=True)
    ok = wrong == 0 and clear.sum() > 100 and used > 1
    print("dql_train check: all as expected" if ok else "dql_train check: FAILED")
    return 0 if ok else 1


def probe(args, run, pool):
    """Is there anything to learn? Every choice at random, then what came of each
    before that player's next one. If the nine come out alike, no amount of
    training will tell them apart."""
    run.mkdir(parents=True, exist_ok=True)
    (run / ".gdignore").touch()

    def one(seed):
        out = run / f"probe_{seed}.bin"
        play(args, seed, "both", None, 1.0, out)
        rows = np.fromfile(out, np.float32).reshape(-1, WIDTH)
        out.unlink()
        return rows

    tally = np.zeros((CHOICES, 4))  # choices made, then picked, marked, cut off
    for rows in pool.map(one, [7000 + i for i in range(args.matches)]):
        for player in np.unique(rows[:, 0]):
            mine = rows[rows[:, 0] == player]
            terms = mine[:, HEAD + STATE:]
            d = np.diff(terms, axis=0)
            choice = mine[:-1, 3].astype(int)
            np.add.at(tally[:, 0], choice, 1)
            for column, name in ((1, "picked"), (2, "own_value"), (3, "cut_off")):
                np.add.at(tally[:, column], choice, d[:, T[name]] > 0.5)
    print(f"hold {args.hold or (1.0 if args.task == 'drill' else 0.5):g} s, {args.matches} "
          f"{'runs' if args.task == 'drill' else 'matches'}, {int(tally[:, 0].sum())} choices")
    for k, name in enumerate(names(args.task)):
        n = max(1.0, tally[k, 0])
        rate = tally[k, 1:] / n
        print(f"  {name:10s} n {int(n):6d}  kicked to {rate[0]:6.2%} +/-{math.sqrt(rate[0] * (1 - rate[0]) / n):.2%}"
              f"  marked {rate[1]:6.2%}  cut off {rate[2]:6.2%}")
    everyone = tally[:, 1].sum() / tally[:, 0].sum()
    chance = tally[:, 0] * everyone
    # Chi-squared on "kicked to": 15.5 is the 5% line for nine choices.
    print(f"  kicked to, overall {everyone:.2%}; chi-squared across the nine "
          f"{float(np.sum((tally[:, 1] - chance) ** 2 / (chance * (1 - everyone)))):.1f} (above 15.5: they differ)")


def train(args):
    run = args.run
    run.mkdir(parents=True, exist_ok=True)
    (run / ".gdignore").touch()  # train.csv must not be imported as a translation
    scratch = run / "matches"
    scratch.mkdir(exist_ok=True)
    learner = Learner(args.seed)
    if args.task == "drill":
        learner.per_decision = DRILL_STEPS
    if (run / "state.npz").exists():
        learner.load(run)
        print(f"resuming at match {learner.matches}, {learner.decisions} decisions", flush=True)
    learner.save(run)
    (run / "run.json").write_text(json.dumps({"task": args.task, "seconds": args.seconds,
                                              "learn": args.learn, "hold": args.hold,
                                              "reps": args.reps}), encoding="utf-8")
    started = time.time()
    first = learner.matches
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        if not (run / "eval.csv").exists():
            evaluate(args, run, pool, "0", baseline_only=True)
        next_eval = (learner.matches // args.eval_every + 1) * args.eval_every
        running = {}
        launched = learner.matches
        failures = 0

        def launch():
            nonlocal launched
            launched += 1
            seed = args.seed * 100_000 + launched
            progress = min(1.0, launched / max(1.0, args.explore_matches))
            epsilon = args.epsilon_start + (args.epsilon_end - args.epsilon_start) * progress
            weights = scratch / f"{seed}.json"
            shutil.copy(run / "weights.json", weights)
            out = scratch / f"{seed}.bin"
            learn = args.learn
            if learn == "alternate":
                learn = "home" if launched % 2 == 0 else "away"
            future = pool.submit(play, args, seed, learn, weights, epsilon, out)
            running[future] = (weights, out, epsilon)

        while launched < args.matches and len(running) < args.jobs:
            launch()
        while running:
            done, _ = concurrent.futures.wait(running, return_when=concurrent.futures.FIRST_COMPLETED)
            for future in done:
                weights, out, epsilon = running.pop(future)
                weights.unlink(missing_ok=True)
                try:
                    report = future.result()
                    rows = np.fromfile(out, np.float32).reshape(-1, WIDTH)
                    failures = 0
                except (RuntimeError, OSError, ValueError, subprocess.TimeoutExpired) as problem:
                    failures += 1
                    print(f"match failed: {problem}", flush=True)
                    if failures >= 3:
                        raise SystemExit("dql_train: three matches in a row failed")
                    continue
                finally:
                    out.unlink(missing_ok=True)
                learner.matches += 1
                batch = transitions(args.task, rows)
                mean_reward = 0.0
                if batch is not None:
                    learner.add(batch)
                    mean_reward = float(batch[2].mean())
                loss, value = learner.learn()
                learner.save(run)
                learned = [t for t in report["teams"] if t["learns"]]
                append_csv(run / "train.csv", {
                    "match": learner.matches, "decisions": learner.decisions, "steps": learner.steps,
                    "epsilon": round(epsilon, 3), "reward": round(mean_reward, 4),
                    "loss": round(loss, 5), "value": round(value, 4),
                    "openness": round(float(np.mean([t["openness"] or 0 for t in learned])), 3),
                    "marks": round(sum(t["marks"] for t in learned), 3),
                    "territory": round(float(sum(t.get("territory", 0) for t in learned)), 3),
                    "wall_s": round(report["wall_s"], 1),
                })
                if learner.matches % 10 == 0:
                    per = args.reps if args.task == "drill" else args.seconds
                    rate = (learner.matches - first) * per / (time.time() - started)
                    print(f"match {learner.matches}: {learner.decisions} decisions, {learner.steps} steps, "
                          f"reward {mean_reward:.3f}, loss {loss:.4f}, {rate:.1f} "
                          f"{'kicks' if args.task == 'drill' else 'match-s'}/s", flush=True)
            if learner.matches >= next_eval:
                evaluate(args, run, pool, str(learner.matches))
                next_eval += args.eval_every
            stop = (run / "stop").exists() or (args.hours and time.time() - started > args.hours * 3600)
            while not stop and launched < args.matches and len(running) < args.jobs:
                launch()
        evaluate(args, run, pool, f"{learner.matches} final")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("mode", choices=["train", "eval", "check", "probe"])
    parser.add_argument("--run", type=Path, required=True)
    parser.add_argument("--project", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--godot", default=GODOT)
    parser.add_argument("--task", choices=["free", "full", "lead", "drill"], default="free",
                        help="eval takes it from the run's run.json")
    parser.add_argument("--learn", choices=["home", "away", "both", "alternate"], default="alternate",
                        help="which side plays the network while training")
    parser.add_argument("--matches", type=int, default=200, help="total, counting any already played")
    parser.add_argument("--seconds", type=float, default=90.0)
    parser.add_argument("--reps", type=int, default=40, help="drill: kicks in one run")
    parser.add_argument("--hold", type=float, default=0.0,
                        help="s a player keeps one choice (0: the game's half second)")
    parser.add_argument("--jobs", type=int, default=6)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--hours", type=float, default=0.0, help="stop starting matches after this long")
    parser.add_argument("--epsilon-start", type=float, default=0.5)
    parser.add_argument("--epsilon-end", type=float, default=0.05)
    parser.add_argument("--explore-matches", type=float, default=150.0,
                        help="matches over which exploring falls to its end value")
    parser.add_argument("--eval-every", type=int, default=100)
    parser.add_argument("--eval-seeds", "--seeds", type=int, default=12)
    parser.add_argument("--timeout", type=float, default=1800.0)
    parser.add_argument("--margin", type=float, default=0.0,
                        help="eval: use a choice only if the network rates it this far above keep")
    args = parser.parse_args()
    args.run = args.run.resolve()
    args.project = args.project.resolve()
    if args.mode == "eval":
        saved = json.loads((args.run / "run.json").read_text(encoding="utf-8"))
        args.task, args.hold = saved["task"], saved.get("hold", 0.0)
        args.reps = saved.get("reps", args.reps)
    if args.mode == "train":
        train(args)
    elif args.mode == "check":
        return check(args, args.run)
    elif args.mode == "probe":
        with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
            probe(args, args.run, pool)
    else:
        with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
            evaluate(args, args.run, pool, f"eval {args.eval_seeds}" + (f" margin {args.margin:g}" if args.margin else ""))


if __name__ == "__main__":
    sys.exit(main())
