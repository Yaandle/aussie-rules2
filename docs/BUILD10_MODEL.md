# Build 10 player model ("10thbuild")

A separate character beside Build 9, and the project's photographic one.
Build 9 stays low-poly and is untouched. Not the default; pick it on the
character screen (MODEL) or, in the animation viewer, with the MODEL button.

## What it is

- **Same body in the game:** 2.20 m, the same hitbox, the same bones and clips
  as the first Build 10 (nineteen game bones, ten finger bones, and elbow,
  knee, forearm-twist and biceps correctives).
- **Photographic since 2027-01-02:** the body, face, hands, eyes, lashes and
  hair cards come from MakeHuman's CC0 data, refitted to those bones, with
  photographed skin, baked normals and pores, a knit on the cloth, and its own
  shaders. The kit, number, chevron, boots and grooming (mullet, faded sides)
  are made by our scripts. It is not a scan of a person.
- The first, stylised body (2027-01-01) is in git at `ba39f14`.

## Files

| | |
|---|---|
| `tools/blender/build_10thbuild_rig.py` | armature and clips (Build 8's, refitted) |
| `tools/blender/mh_human.py` | loads and fits the MakeHuman data |
| `tools/blender/build_10thbuild_textures.py` | textures (system Python + Pillow) |
| `tools/blender/build_10thbuild_human.py` | body, kit, boots, eyes, hair, eyebrow mask |
| `tools/blender/export_build.py` | writes the glb, two materials |
| `assets/characters/10thbuild/` | textures and their `.import` settings |
| `assets/shaders/player_photo*.gdshader` | skin-and-kit shader, hair card shader |
| `tools/blender/measure_10thbuild.py` | numbers for `ArmGuard` and `BodyProfile` |

`build_10thbuild_mesh.py` and `build10_common.py` made the first body. Don't
run the mesh script on the current file: it writes the old body over this one.

Rebuild (Blender 5.2), from the repo root:

    python tools/blender/build_10thbuild_textures.py
    blender assets/blender/10thbuild.blend --background --python tools/blender/build_10thbuild_human.py -- --save
    blender assets/blender/10thbuild.blend --background --python tools/blender/export_build.py
    godot --headless --path . --import

Source files live outside the repo, in `F:\blender\human_assets` (or
`AR2_HUMAN_ASSETS`): the MPFB add-on zip from extensions.blender.org (its CC0
mesh data read only, unpacked to `mpfb/files`; the add-on is not installed or
run), and `makehuman_system_assets_cc0.zip` (to `system/files`) and
`skins02_cc0.zip` (to `skins02/files`) from files.makehumancommunity.org.

## In the game

- A material with "photo" in its name gets the photographic shaders
  (`HumanoidRig._apply_photo_shader`). Kit colours and the number are instance
  parameters, as on the other builds.
- The skin shader draws both faces, so a pinched crease or a shorts leg never
  shows the sky.
- `BodyCorrectives` turns the elbow and knee bones half as far as their joint,
  shares the wrist's twist, swells the biceps and curls the fingers round the
  ball. Fingers are not posed past about 14 m.
- Everything Build 9 has (catch reach, gather, arm guard, muscle model, fitted
  ragdoll, lunge commit, B bump, contact momentum, foot planting).

## Measured

- About 44k triangles (body and boots 40k, hair 4k), two draws. Godot makes
  its own LODs (down to about 500 triangles), so there are no hand-made ones.
- `model_cost` stress, 36 players all on screen: frame 4.7 ms against Build 9's
  4.1, GPU 4.2 against 3.6. Only back-to-back pairs mean anything on this
  machine. Match mode was not measured: other work was loading the machine.
- `build10_check` passes. `mark_hands_check`: 37 of 39 caught, mean gap 0.47 m.
  `ragdoll_joint_check`: worst reverse 39 degrees (limit 45), overshoot 38 (40).
- Arm clearance on the game's poses: nothing inside walking, jogging,
  sprinting, stopping or strafing; up to 9 mm in 3% of frames cutting and
  weaving.

**`ArmGuard`'s rings for this build are the first body's, on purpose.** Rings
re-measured off the new mesh cleared those 9 mm and flipped
`ragdoll_joint_check` to a fail (60 degrees): the pose the arm is held in is
the pose a tackle's ragdoll starts from. Measure both before changing them.

## What still looks off

- The hair is still the weakest part: card hair, near black on the shaded side.
  The mullet's ragged end is combed by the shader (`COLOR.r` is the height above
  its lower edge).
- No cloth or soft tissue moves: the guernsey and shorts follow the body.
- The face is lean and a little severe, with dark eyelids close up.
- In strong side light the knit reads as fine dots. The speckle on lit skin in
  close-ups is the scene's soft shadows (Build 9 has it too).
- Looked at in posed captures under four sun angles, not played.

## Getting to a true scan

This body will not pass for a captured person. Three routes would:

1. **MetaHuman** (Epic). Free under US$1M revenue and allowed in other engines
   (metahuman.com/license). Needs Unreal Engine installed and the user's own
   Epic account, then export and retargeting onto these bones. The licence
   forbids using MetaHuman characters or animation, renders included, to train
   or test AI or build datasets, which matters next to `data/ml/` and DQL.
2. **Photogrammetry** of a consenting person: 80 to 200 photos, standing still
   in an A-pose under even light, RealityScan or Meshroom, then wrapped onto
   this skeleton.
3. **Buying** a commercial scan or skin maps.

Any of them replaces the mesh and skin textures; the skeleton, clips, kit
shader and physics stay.

## Marking and contact (from the first pass, still true)

- **Ball in the hands** (`Tuning.BALL_GRIP_FIT`): the carry clip holds the hand
  bones about 13 cm apart and the ball is 17.5 cm, so the grips are held at the
  ball's surface and the fingers wrap it.
- **Ragdoll** (`BodyProfile.OVERRIDES`): a lighter forearm and a closer elbow
  stop. Sensitive to small changes: re-run `ragdoll_joint_check` after touching
  arm bodies.
- Check arms on the game's posed meshes (`arm_clearance.tscn`, then
  `arm_clearance.py -- --posed=`), not only the clips.
- Get-up clips have arms inside the body (Build 9 too).
- The replay recorder stores every bone, so Build 10's 47 cost more than the
  older builds' when recording highlights. Not measured.
