# Build 8 animation audit (2026-12-01 to 03)

This pass audited every Build 8 (`8thbuild`) clip and the model, then fixed
what the numbers and the renders showed. It's exported: the game plays the
new clips. Nobody has played it yet; see "Needs your eyes".

## How it was measured

- **`tools/blender/audit_8thbuild_motion.py`** (new), for every clip at
  120 Hz:
  - how far the first and last frames put the joints from the arms-down
    idle (cm);
  - the fastest bone turn and the biggest jump in turn rate (rad/s);
  - how far each elbow or knee bends off the ragdoll's hinge, or the wrong
    way (degrees);
  - how deep a hand or forearm goes into the torso (mm);
  - how far the boots and the body go under the turf (mm).
- **`scenes/dev/anim_audit.tscn -- --model=8thbuild`**: the same clips in
  Godot, as exported, plus foot slip on a real player.
- **`render_8thbuild_review.py -- ABS_OUT.png --clip=a,b --frames=N
  --yaw=D`** (new): a strip of frames over a turf plane.

  Before and after: `docs/review/8thbuild/motion_before.png` and
  `motion_after.png` (the face-down get-up, the kick, the handball).
- `check_8thbuild_deform.py`, `audit_8thbuild_anim.py` and `tackle_sweep`
  as before.

## What was wrong, and what changed

All of it is in `author_6thbuild_clips.py`'s motion pass
(`UPGRADED_FILES = ("8thbuild",)`). It's off for Builds 6 and 7, so they
re-author byte for byte as before and `tackle_sweep` (Build 6) can't move.

| Problem | Before | After |
|---|---|---|
| Nine clips (kick, handball, the misses, hit-out, smothered, sling, knocked back, dive start) began or ended on the old A-pose, so the arms swung out and dropped in the 0.18 s blend back to standing | wrists 42.5 cm from the idle at the end | 0 to 20 cm. Standing clips end on the idle, in-stride ones on the run. Where under 0.16 s is left, the end key goes part way and the blend-out finishes it (`REST_SETTLE_TIME`) |
| Elbows bent off the ragdoll's hinge (a twisted elbow, and a snap when a tackle hands the pose to the ragdoll) | up to 85° (hit_out), 60° (mark_aggressive), 63° (tackled) | 24° or less in every clip |
| Elbows bent backwards: the pole was authored on the wrong side | handball 83°, kick 81°, knocked_back 88°, hit_out 70°, getup_face_up 55°, tackle clips 26° | none |
| Handball's fist into the belly | 73 mm | 0 |
| Get-ups through the turf | face down: thigh 307 mm, boots 148, forearms 138; face up: hands 128 | nothing more than 13 mm (a palm on the grass). `ground_fit` reads the skinned mesh at each key, and then at every frame |
| The kick's toe into the turf on the step-in (the game's foot clamp then hopped the whole body) | 72 mm | 0. Every standing clip gets the same frame check: handball 16 → 0, mark_aggressive 26 → 2, sling and tackle_grab 16-20 → 0-2 |
| Arm snaps at short hand-overs, in Godot | mark_running_miss 20.6 rad/s, getup_face_down 26.7, mark_aggressive 47.6 | 18.4, 14.9, 39.6 |
| The hand-keyed tackle clips | tackle_grab 16.7 rad/s, tackled's forearm 67 (Blender), seat 6 cm into the turf | 14.8, arm snap gone, seat at the turf. `rehinge()` re-solves the arms from each frame's wrist and elbow, then smooths. The originals are kept as `<name>_src`; export skips them |

In Godot, the hand-back angle to the idle after kick, handball and knocked
back halved (267° → 130°). Smothered and sling now start on the idle
(267° → 0-43°).

Slower or faster than before, in Godot:

- `tackle_sling` peaks at 27.6 rad/s (was 18.4), and `knocked_back` at 19.2
  (was 10.7). Both now start or end on the arms-down idle rather than near
  the A-pose, so the arms travel further in the same time.
- `hit_out` ends at 352° from the idle against 267°: the legs are still half
  crouched from the landing. The arms are closer.

## The model, against the reference

Side by side, in the game's light:

- `docs/review/8thbuild/turnaround_vs_build8.png` (front, side, back);
- `front_close_vs_build8.png`;
- `side_close_vs_build8.png`.

What changed in `build_8thbuild_mesh.py`:

- **Arms:** less of a tube from the front.
  - the deltoid's insertion is ~7% slimmer, so the deltoid reads as a cap;
  - the biceps' front peak is fuller;
  - the arm narrows into the elbow;
  - the forearm tapers harder to the wrist.
- **Armhole binding:** 12 mm (was 22). On the sash side it takes the sash's
  colour and read as a wide red stripe.
- **Neck:** ~8% wider at the sides from the collar up to the jaw.

**Left as is, your call:** from the front there's still a wedge of skin
between the guernsey's armhole and the deltoid. The reference's cloth runs
out to meet the deltoid. That wedge comes from the fourth pass's cut-in
armhole ("they should be joined and coming out of the upper body"), so
it's left for you to decide.

**Still can't match:** the skeleton's limb lengths, the flat shading on
12-segment arms, and the reference renderer's skin shading.

## Checks

- **`check_8thbuild_deform.py`** against ce68ea7: the same or better in
  every clip and ragdoll pose, except:
  - `knocked_back` frame 25: skin 21 mm through the shorts (was 14);
  - `getup_face_down` frame 1: 6 crushed faces (was 3);
  - `smother_dive`: hidden body-in-boot crossings 10 → 17.

  Better:
  - the diagonal-run and bounce shorts crossings are clear;
  - get-up boot crossings 22 → 6;
  - the dive's 7 mm sock poke is gone.
- **`audit_8thbuild_anim.py`**: bones and rigid parts still 0.00. Elbow and
  shoulder creases are as before.
- **`tackle_sweep`**: SUMMARY unchanged (`c.spin_worst 82.3,
  c.hip_back_worst 60.1, c.joint_over_worst 38.4; t 47.2 / 54.1 / 41.9`).

## Not done

- **Foot slip** (anim_audit, unchanged): mean 0.75 m/s jogging, 1.24
  sprinting, 2.20 on a 180° cut, 1.51 turning on the spot. It needs a
  sprint gait clip or per-leg foot locking in `PlayerAnimation`, and either
  would have to stay off for Build 6 to keep the sweep.
- **The leaping mark's arm swing** (39.6 rad/s) and the start of the
  smothered flinch (29.3): both are fast swings by design, mostly under the
  0.10 s blend-in.
- **`tackled`'s feet** (38 rad/s at 1.17 s in Godot): as keyed by hand.
- **Builds 6 and 7** have the same get-up, kick and elbow faults. To fix
  them: add each file to `UPGRADED_FILES`, re-author and re-export it, and
  check `tackle_sweep` (it runs on Build 6).

## Re-authoring Build 8's clips

```powershell
& "F:\blender\blender.exe" assets/blender/8thbuild.blend --background --python tools/blender/author_6thbuild_clips.py
& "F:\blender\blender.exe" assets/blender/8thbuild.blend --background --python tools/blender/fix_7thbuild_knee_flips.py -- smother_dive
& "F:\blender\blender.exe" assets/blender/8thbuild.blend --background --python tools/blender/audit_8thbuild_motion.py
& "F:\blender\blender.exe" assets/blender/8thbuild.blend --background --python tools/blender/export_8thbuild.py
```

Run the knee fix as its own Blender run. In the same run, the clip script
reads `smother_dive` as a clip filter and authors only that clip. Naming
any of `tackle_grab`, `tackle_held`, `tackle_takedown` or `tackled`
re-hinges just those.
