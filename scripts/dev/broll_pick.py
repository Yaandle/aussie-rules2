"""Builds candidate shots for scripts/dev/broll_render.gd from the matches'
match.json event lists (real recorded events only; nothing is invented).
Usage: python scripts/dev/broll_pick.py > data/broll/candidates.json
The candidates are then reviewed as stills and the keepers copied into
data/broll/shots.json."""
import json, random, sys, glob, os
random.seed(7)
MATCHES = ["2026-12-08_082042", "2026-12-07_173809", "2026-12-07_185626", "2026-12-04_191231",
           "2026-11-26_085436", "2026-11-24_080809", "2026-11-21_083910"]
OUT = []
n = 0
def num(p): return int(p.split("#")[1])
def add(**k):
    global n
    n += 1
    k["id"] = "c%03d" % n
    OUT.append(k)
for m in MATCHES:
    folder = glob.glob("highlights/%s_*" % m)[0]
    d = json.load(open(folder + "/match.json"))
    ev = d["events"]
    fc = d["frame_count"]
    base = dict(match=os.path.basename(folder), replay="match.replay")
    marks = [e for e in ev if e["kind"] == "mark"]
    kicks = [e for e in ev if e["kind"] == "kick"]
    goals = [e for e in ev if e["kind"] == "goal" and e.get("kick_frame")]
    behinds = [e for e in ev if e["kind"] == "behind" and e.get("kick_frame")]
    tackles = [e for e in ev if e["kind"] == "tackle"]
    bumps = [e for e in ev if e["kind"] == "bump"]
    bounces = [e for e in ev if e["kind"] == "bounce"]
    hands = [e for e in ev if e["kind"] == "handball"]
    fld = "classic" if m in ("2026-11-26_085436", "2026-11-24_080809") else "oval1"
    def sub(r, k): return random.sample(r, min(k, len(r)))
    for e in sub(goals, 2):
        f0, f1 = e["kick_frame"], e["frame"]
        who = e["player"]
        add(situation="goal_" + ("set" if e.get("set_shot") else "run"), rig="side", field=fld,
            subject={"switch": [[0, who], [f0 + 4, "ball"]]}, fov=26, frac=[0.22, 0.1], side=random.choice([1, -1]),
            height=2.0, dof=False, **{"from": f0 - 70, "to": min(fc - 1, f1 + 60)}, **base,
            description="%s kicks a goal from %dm" % (who, e.get("kick_distance", 0)))
        add(situation="goal_behind_posts", rig="posts", field=fld, subject={"switch": [[0, who], [f0 + 4, "ball"]]},
            fov=32, back=10.0, height=3.5, **{"from": f0 - 20, "to": min(fc - 1, f1 + 70)}, **base,
            description="%s goal seen from behind the posts" % who)
    for e in sub(behinds, 1):
        f0, f1 = e["kick_frame"], e["frame"]
        add(situation="behind", rig="wing", field=fld, subject={"switch": [[0, e["player"]], [f0 + 4, "ball"]]},
            fov=30, frac=[0.2, 0.08], height=9.0, side=1, **{"from": f0 - 60, "to": min(fc - 1, f1 + 50)}, **base,
            description="%s just misses" % e["player"])
    for e in sub([x for x in marks if x.get("contested")], 2) + sub([x for x in marks if not x.get("contested")], 3):
        f = e["frame"]
        add(situation="mark_contested" if e.get("contested") else "mark_clean", rig="side", field=fld,
            subject=e["player"], fov=26, frac=[0.2, 0.26], side=random.choice([1, -1]), height=1.8,
            **{"from": f - 80, "to": f + 55}, **base, description="%s marks" % e["player"])
    for e in sub(marks, 2):
        f = e["frame"]
        prior = [k for k in kicks if 40 < f - k["frame"] < 150]
        if not prior:
            continue
        k0 = prior[-1]["frame"]
        add(situation="kick_flight", rig="wing", field=fld, subject="ball", fov=28, frac=0.07, height=10.0,
            side=random.choice([1, -1]), **{"from": k0 - 15, "to": f + 25}, **base,
            description="A kick from %s found by %s" % (prior[-1]["player"], e["player"]))
    for e in sub(tackles, 3):
        f = e["frame"]
        add(situation="tackle", rig="side", field=fld, subject=e["player"], fov=24, frac=[0.3, 0.3], side=random.choice([1, -1]),
            height=1.6, **{"from": f - 50, "to": f + 70}, **base, description="Tackle by %s" % e["player"])
    for e in sub(bumps, 1):
        f = e["frame"]
        add(situation="bump", rig="side", field=fld, subject=e["player"], fov=24, frac=0.3, side=1, height=1.6,
            **{"from": f - 50, "to": f + 60}, **base, description="Bump by %s" % e["player"])
    for e in sub(bounces, 2):
        f = e["frame"]
        add(situation="bounce", rig="wing", field=fld, subject="ball", fov=30, frac=0.1, height=7.0, side=1,
            **{"from": f - 40, "to": f + 140}, **base, description="Bounce / ball-up")
    for e in sub(hands, 1):
        f = e["frame"]
        add(situation="handball", rig="side", field=fld, subject=e["player"], fov=24, frac=0.26, side=1, height=1.7,
            **{"from": f - 50, "to": f + 60}, **base, description="Handball by %s" % e["player"])
    for e in sub(kicks, 2):
        f = e["frame"]
        add(situation="run_carry", rig="chase", field=fld, subject=e["player"], fov=34, frac=0.22, height=2.6,
            tau=0.25, **{"from": f - 130, "to": f + 15}, **base, description="%s carries then kicks" % e["player"])
json.dump(OUT, sys.stdout, indent=1)
