"""Runs many matches of scenes/dev/plan_ab.tscn and does the sums
(docs/COACH_MODE_AUDIT.md section 4: does a game plan change a match?).

  python scripts/dev/plan_ab.py preset --godot <exe> [--seeds 12]
      each preset against a neutral side, home and away by turns, with a
      neutral-v-neutral run of the same seeds to compare with
  python scripts/dev/plan_ab.py sweep --godot <exe> [--matches 144]
      both sides draw every slider at random (0, today, 1); each slider's
      effect is the difference between the sides that drew one level and the
      sides that drew today's value, over everything else

One match is one Godot process, about three minutes of play; several run at
once. Results are kept in --out, one file a match, so an interrupted run goes
on where it stopped. Delete the folder after changing the AI or a preset.
"""
import argparse
import concurrent.futures
import json
import math
import os
import subprocess
import sys
import time

# Box score first, then what shows that the behaviour changed.
BOX = ["kicks", "handballs", "marks", "tackles", "goals", "behinds", "score", "retention",
       "possession_s"]
BEHAVIOUR = ["width", "kick_dist", "handball_dist", "gain", "shots", "shot_dist",
             "ball_dist", "marking", "leading", "press_gap",
             "up_ground", "in_front", "carry_m", "back", "ran", "ball_width", "crowd"]
DERIVED = ["handball_share", "margin", "opp_retention", "opp_marks"]
METRICS = BOX + DERIVED + BEHAVIOUR
PARAMS = ["boundary_bias", "press", "shot_range", "handball_max", "kick_max",
          "direct_play", "lead_runners", "support_pull", "man_on_man",
          "formation", "run_carry", "handball_free", "keep_ball"]
PRESETS = ["run_and_carry", "contest", "possession",
           "corridor_attack", "boundary_control", "forward_press", "kick_long"]


def play(args, name, seed, home, away):
    """One match, from its file if it has already been played."""
    path = os.path.join(args.out, "%s_%04d.json" % (name, seed))
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    command = [args.godot, "--headless", "--path", args.project,
               "res://scenes/dev/plan_ab.tscn", "--fixed-fps", "60", "--",
               "--seed=%d" % seed, "--seconds=%d" % args.seconds,
               "--home=%s" % home, "--away=%s" % away]
    done = subprocess.run(command, capture_output=True, text=True, encoding="utf-8",
                          errors="replace", timeout=args.timeout)
    lines = [l for l in done.stdout.splitlines() if l.startswith("PLAN_AB ")]
    errors = [l for l in (done.stdout + done.stderr).splitlines() if "SCRIPT ERROR" in l]
    if not lines or errors:
        raise RuntimeError("%s seed %d: %s" % (name, seed, (errors or ["no result"])[0]))
    result = json.loads(lines[-1][len("PLAN_AB "):])
    with open(path, "w", encoding="utf-8") as f:
        json.dump(result, f)
    return result


def play_all(args, jobs):
    """jobs: [(name, seed, home, away)] -> {(name, seed): result}"""
    os.makedirs(args.out, exist_ok=True)
    results = {}
    started = time.time()
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        futures = {pool.submit(play, args, *job): job for job in jobs}
        for i, future in enumerate(concurrent.futures.as_completed(futures), 1):
            name, seed = futures[future][:2]
            try:
                results[(name, seed)] = future.result()
            except Exception as error:   # one lost match shouldn't lose the run
                print("LOST %s" % error, flush=True)
            if i % 12 == 0 or i == len(jobs):
                print("  %d/%d matches, %.0f min" % (i, len(jobs), (time.time() - started) / 60),
                      file=sys.stderr, flush=True)
    return results


def team_rows(match):
    """The two sides, each with its margin and what the other side managed."""
    rows = []
    for side in (0, 1):
        row = dict(match["teams"][side])
        other = match["teams"][1 - side]
        disposals = row["kicks"] + row["handballs"]
        row["handball_share"] = row["handballs"] / disposals if disposals else None
        row["margin"] = row["score"] - other["score"]
        row["opp_retention"] = other["retention"]
        row["opp_marks"] = other["marks"]
        rows.append(row)
    return rows


def stats(rows, key):
    """(mean, standard error, n) over the rows that have the metric."""
    values = [r[key] for r in rows if r.get(key) is not None]
    n = len(values)
    if n == 0:
        return None, None, 0
    mean = sum(values) / n
    if n == 1:
        return mean, None, 1
    variance = sum((v - mean) ** 2 for v in values) / (n - 1)
    return mean, math.sqrt(variance / n), n


def number(value):
    if value is None:
        return "-"
    return "%.2f" % value if abs(value) < 10 else "%.1f" % value


def table(header, rows):
    print("| " + " | ".join(header) + " |")
    print("|" + "---|" * len(header))
    for row in rows:
        print("| " + " | ".join(row) + " |")
    print()


def preset_run(args):
    seeds = range(1, args.seeds + 1)
    jobs = [("balanced", s, "balanced", "balanced") for s in seeds]
    for preset in args.presets or PRESETS:
        for seed in seeds:
            # The plan swaps ends every other seed.
            home, away = (preset, "balanced") if seed % 2 else ("balanced", preset)
            jobs.append((preset, seed, home, away))
    results = play_all(args, jobs)

    baseline = [r for (name, _), match in results.items() if name == "balanced"
                for r in team_rows(match)]
    columns = {"neutral": baseline}
    for preset in args.presets or PRESETS:
        planned, against = [], []
        for seed in seeds:
            match = results.get((preset, seed))
            if match is None:
                continue
            rows = team_rows(match)
            side = 0 if seed % 2 else 1
            planned.append(rows[side])
            against.append(rows[1 - side])
        columns[preset] = planned
        columns[preset + " (opponent)"] = against
    print("Mean per side per match, %d seeds of %d s. * is 2 standard errors from neutral,"
          " ** is 3.\n" % (args.seeds, args.seconds))
    body = []
    for key in METRICS:
        base, base_se, _ = stats(baseline, key)
        line = [key]
        for name, rows in columns.items():
            mean, se, _ = stats(rows, key)
            mark = ""
            if name != "neutral" and None not in (mean, base, se, base_se):
                spread = math.hypot(se, base_se)
                if spread > 0:
                    z = abs(mean - base) / spread
                    mark = "**" if z >= 3 else "*" if z >= 2 else ""
            line.append(number(mean) + mark.replace("*", "\\*"))
        body.append(line)
    table(["per side"] + list(columns), body)


def sweep_run(args):
    jobs = [("sweep", s, "random", "random") for s in range(1, args.matches + 1)]
    results = play_all(args, jobs)
    rows = [r for match in results.values() for r in team_rows(match)]
    print("%d matches of %d s, %d sides." % (len(results), args.seconds, len(rows)))
    print("Each cell: mean at that slider level minus mean at today's value (z = difference"
          " in standard errors).\n")
    moves = {}
    for param in PARAMS:
        groups = {}
        for row in rows:
            groups.setdefault(round(row["sliders"][param], 3), []).append(row)
        levels = sorted(groups)
        if param == "man_on_man":
            base = 0.0
        else:
            base = next(l for l in levels if l not in (0.0, 1.0))
        body = []
        others = [l for l in levels if l != base]
        for key in METRICS:
            base_mean, base_se, _ = stats(groups[base], key)
            line = [key, number(base_mean)]
            for level in others:
                mean, se, _ = stats(groups[level], key)
                if None in (mean, base_mean, se, base_se) or math.hypot(se, base_se) == 0:
                    line.append("-")
                    continue
                difference = mean - base_mean
                z = difference / math.hypot(se, base_se)
                line.append("%s%s (%.1f)" % ("+" if difference >= 0 else "", number(difference), abs(z)))
                if abs(z) >= 3:
                    moves.setdefault(param, []).append((key, level, difference, abs(z)))
            body.append(line)
        print("### %s (today %.2f; sides per level: %s)\n"
              % (param, base, ", ".join("%.2f: %d" % (l, len(groups[l])) for l in levels)))
        table(["per side", "today"] + ["at %g" % l for l in others], body)
    print("### What moved (3 standard errors or more)\n")
    for param in PARAMS:
        found = moves.get(param, [])
        box = sorted({k for k, _, _, _ in found if k in BOX + DERIVED})
        behaviour = sorted({k for k, _, _, _ in found if k in BEHAVIOUR})
        print("- %s: box score %s; behaviour %s"
              % (param, ", ".join(box) or "nothing", ", ".join(behaviour) or "nothing"))


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("mode", choices=["preset", "sweep"])
    parser.add_argument("presets", nargs="*", help="preset mode: which presets (default all)")
    parser.add_argument("--godot", required=True, help="Godot console executable")
    parser.add_argument("--project", default=os.path.dirname(os.path.dirname(os.path.dirname(
        os.path.abspath(__file__)))))
    parser.add_argument("--out", default=None, help="folder for per-match results")
    parser.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 4) * 2 // 3))
    parser.add_argument("--seconds", type=int, default=180)
    parser.add_argument("--seeds", type=int, default=12)
    parser.add_argument("--matches", type=int, default=144)
    parser.add_argument("--timeout", type=int, default=1800, help="seconds for one match")
    args = parser.parse_args()
    if args.out is None:
        import tempfile
        args.out = os.path.join(tempfile.gettempdir(), "ar2_plan_ab")
    if args.mode == "preset":
        preset_run(args)
    else:
        sweep_run(args)


if __name__ == "__main__":
    main()
