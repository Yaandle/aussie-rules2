# Build 8 animation audit (2026-12-01, in progress)

Status: **half done.** The clips in `assets/blender/8thbuild.blend` are
re-authored with the motion pass below. They are **not exported** yet, so
the game still plays the old clips. Nothing here has been seen in Godot.

## Tools added

- `tools/blender/audit_8thbuild_motion.py`: for each clip it measures how
  far the start and end are from the arms-down idle (cm), the fastest bone
  turn and the biggest jump in turn rate (rad/s), how far each elbow and
  knee bends off the ragdoll's hinge or the wrong way (deg), how deep a
  hand or forearm goes into the torso (mm), and how far the boots and body
  go under the turf (mm).
- `render_8thbuild_review.py -- ABS_OUT.png --clip=a,b --frames=N
  [--yaw=90]`: draws each clip as a strip of frames over a turf plane.
- `scenes/dev/anim_audit.tscn -- --model=8thbuild` already existed. It
  gives the in-game numbers: foot slip, pops, arm swing.

## Findings (before) and what the motion pass changed

The motion pass is in `author_6thbuild_clips.py` (`UPGRADED_FILES`). It is
on for `8thbuild` only, so Builds 6 and 7, and `tackle_sweep`, re-author
exactly as before. With the pass off, the script still reproduces 13 of the
16 clips in Build 8's file exactly. The three in-stride clips
(`mark_running`, `mark_running_miss`, `bounce`) come out with different
knees, and the new knees pop less (13.4 → 7.7 rad/s).

| Problem | Before | After the pass |
|---|---|---|
| Nine clips start or end on the old A-pose (`idle_base`), so the arms swing out and drop during the 0.18 s blend back | the wrists move 42.5 cm | 0 cm: standing clips end on the idle, in-stride ones on the run's own pose |
| Elbows bend off the ragdoll's hinge | up to 85° (hit_out), 47° (handball, kick), 60° (mark_aggressive) | 22° or less in every scripted clip |
| Elbows bend backwards (the pole is on the wrong side) | handball 83°, kick 81°, knocked_back 88°, hit_out 70°, getup_face_up 55° | none: the solver searches all the way round before it will bend an elbow backwards |
| Handball's fist goes into the belly | 73 mm | 0 |
| knocked_back's body under the turf | 36 mm | 0 (18 mm above the turf) |

## Still open (in priority order)

1. **The get-ups sink into the turf.** In `getup_face_down` the thigh goes
   up to 307 mm under the turf at frames 9-14 (the knee drawn under the
   body), and while lying the boots are 148 mm under and the arms 138 mm.
   `getup_face_up`'s hands go 128 mm under at frames 6-9. In the game,
   `_clamp_feet_to_ground` lifts the whole body by however deep the boots
   are. That hides part of it, but the body bobs and the knee still goes
   under. Fix: raise the pelvis and the feet at those keys.
   Measured per body region, frame by frame (method in the commit message).
2. **The kick:** the boot goes 72 mm into the turf at frames 2-3 (the right
   toe on the step-in), so the foot clamp makes the body hop. Fix
   `leg_r` at the 0.09 s key.
3. **Arm snaps at short hand-overs:** mark_running_miss is 48 rad/s at its
   end (it was 27), mark_aggressive 47 at the start (as authored),
   hit_out 41 at the end, smothered and tackle_sling 33-34 at the start.
   For in-stride clips, keys that don't place the hands should take the
   run's arms.
4. **The hand-authored clips** (`tackle_grab`, `tackle_held`,
   `tackle_takedown`, `tackled`) aren't scripted. Their elbows are 44-63°
   off the hinge and 26° the wrong way. `tackle_held`'s hand goes 63 mm into
   the body. `tackle_grab`'s boots are 20 mm under the turf. `tackled` has a
   67 rad/s forearm snap at 0.90 s. They need a re-hinge pass on their
   sampled frames.
5. **Foot slip in game** (anim_audit, Build 8): mean slip is 0.75 m/s
   jogging, 1.24 sprinting, 2.20 cutting 180° and 1.51 turning on the
   spot. A sprint gait clip or foot-lock IK would fix it.
6. **Model against the reference:** not started. Still open from the last
   pass: the arms look like tubes from the front, the armhole trim reads
   wide and red on the sash side, and the neck-to-head join.
7. **Then:** run `check_8thbuild_deform.py` and `audit_8thbuild_anim.py`
   against the committed numbers, export (`export_8thbuild.py`), reimport,
   run `tackle_sweep` (expected unchanged: Build 6 isn't touched), do Godot
   renders, and add playtest lines.

## Re-authoring Build 8's clips

```powershell
& "F:\blender\blender.exe" assets/blender/8thbuild.blend --background --python tools/blender/author_6thbuild_clips.py
& "F:\blender\blender.exe" assets/blender/8thbuild.blend --background --python tools/blender/fix_7thbuild_knee_flips.py -- smother_dive
& "F:\blender\blender.exe" assets/blender/8thbuild.blend --background --python tools/blender/audit_8thbuild_motion.py
```

Run the knee fix as its own Blender run. In the same run, the clip script
reads `smother_dive` as a clip filter and authors only that clip.
