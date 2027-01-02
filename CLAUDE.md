# Aussie Rules 2 — agent notes

This is a Godot 4.6 (Jolt) Aussie Rules football game. Work on branch
`update`. After every change: `git add` your files, commit, and push to
`origin/update`. The user opens PRs `update` → `dev` at the end of a
session and `dev` → `main` for releases; never push to `dev` or `main`.
Keep only the `main`, `dev` and `update` branches.

## Read only what the task needs

- `docs/LESSONS.md`: design decisions, engine gotchas, how to verify. Read
  this first for any gameplay or physics task.
- `docs/RULES_REFERENCE.md`: AFL rules as implemented. §3 says contests are
  decided by physics and timing, **never a probability roll**.
- `docs/MECHANICS_AUDIT.md`: the mechanics audit; §B4 is the 5-stage
  ragdoll plan (stage 1 done).
- `docs/ANIMATION_RAGDOLL_AUDIT.md`: movement animation and ragdoll tackle
  audit (2026-10-28): what was fixed, what's left, what needs a playtest.
- `docs/MOTOR_CONTROL_AUDIT.md`: (2026-12-08) the body-model audit (why a
  standing player has no physical body), the target body stack, the six-phase
  plan (scenario and telemetry spine, Body Lab, honest balance, stepping, one
  contact interface, hand-offs) and the task-board review. Read it before any
  ragdoll, contact or dev-tool work.
- `docs/BUILD7_MODEL.md`: the Build 7 player model (6thbuild's skeleton,
  new skin): assets, export, skinning rules, replacing the mesh with a scan.
- `docs/BUILD8_MODEL.md`: Build 8 (2026-11-20), Build 7 restyled to a
  reference image: the sash, the accent colour, what changed.
- `docs/BUILD9_MODEL.md`: Build 9 (2026-12-17), rebuilt from the reference
  turnaround in Blender by generator scripts, its own proportions and a
  Neck bone; ragdoll refitted by `BodyProfile`. Not the default.
- `docs/BUILD10_MODEL.md`: Build 10 (2027-01-01), a new character (fingers, joint
  correctives, limb clearance); its rebuild commands and what is left. Not the default.
- `docs/BUILD6_REWORK.md`: Build 6 (the user's own model) reworked
  2026-11-24: new hands, face, weights, idle, kit-shader export.
- `docs/ML_AI_AUDIT.md`: the ML ladder (LR, GA, MLP marking cue in §9).
- `docs/CAREER_AUDIT.md`: Career mode audit, the user's decisions, and the
  8-phase plan (all eight phases done; see its "For review").
- `docs/COACH_MODE_AUDIT.md`: (2026-12-25) a future Coach mode: research, design,
  phased plan. Foundations only in `scripts/coach/` and `data/coach/`.
- `docs/HIGHLIGHTS.md`: the highlights recorder, replay and exporter, and
  the `moments.json` format. `docs/HIGHLIGHTS_AUDIT.md`: the 2026-11-24
  capture audit, the camera director and the plan for what's left.
- `docs/REAL_AFL_REFERENCE.md`: (2026-12-09) what the 2024-26 Grand Finals show about
  off-ball movement, matchups, stoppages and contests, the stat ratios against AR2, and
  where `AIBrain` differs. Read it before changing AI positioning or movement.
- `docs/REAL_AFL_CONTACT_2026.md`: (2026-12-30) what the 2026 Grand Final shows of ruck contests, hold-offs, shoves and
  stumbles (numbers and what was not seen: no front-on fend), and which Tuning constants they set. Read it before
  changing the fend, ruck contact or generic contact reactions.
- `docs/GAME_AUDIT.md`: (2026-12-14) the whole-game audit across AI, UI,
  settings, tooling and docs, with the ranked plan and what is built. Read it
  to pick what to work on next. `scripts/dev/run_checks.ps1` runs every
  exit-code dev check in one go.
- `docs/FIELD_TIERS.md`: (2026-12-22) the ground ladder (park, bush, regional, then
  bigger), Field 3's layout, how to add the next tier with `stand_kit.py`, camera
  notes for stands and the frame cost. Read it before any ground or stand work.
- `docs/PLAYTEST_CHECKLIST.md`: one-line checks for everything that needs
  the user to play it. Add to it whenever you ship something like that.
- Code comments carry the "why". Read a script's header before changing it.

Don't go looking for `docs/HANDOVER.md`, `FEATURE_AUDIT.md`, `ui_audit.md`
or the old briefs. They were archived out of the repo on 2026-10-24 and are
superseded. `LESSONS.md` keeps what still matters from them.

## Where things are

- `scripts/tuning.gd`: every tunable plus the shared `Team` / `Action`
  enums. Never rename or renumber `Tuning.Action`.
- `scripts/player/player_controller.gd`: movement, actions, marking,
  tackling. Contest resolution lives here.
- `scripts/mechanics/ai_brain.gd`: AI. `human_brain.gd`: input.
- `scripts/dev/` and `scenes/dev/`: dev tools (animation viewer, ML page,
  ragdoll lab, data harnesses). New dev tooling goes here.
- `scripts/dev/body_lab/`, `data/scenarios/`, `docs/baselines/`: the Body Lab
  (`scenes/dev/body_lab.tscn`, from the viewer), scenarios as JSON, and
  `scenario_batch.tscn`, the headless regression that replaces the tackle
  sweep (`-- --compare`). See the Status block in `docs/MOTOR_CONTROL_AUDIT.md`.
- `data/ml/`: ML datasets (`.gdignore`d) and trained weights.

## Rules of thumb

- Match the surrounding style: long `##` comments that explain why, and
  `Tuning` constants marked "unplaytested feel guess" when that's what they
  are.
- Verify headless (see `docs/LESSONS.md`). Say plainly what still needs the
  user's eyes.
- Commit only your own files; other sessions may share this checkout.
- Don't add a session log to the repo. Put durable lessons in
  `docs/LESSONS.md` (keep it short) and the rest in the commit message.
