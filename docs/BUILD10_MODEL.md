# Build 10 player model ("10thbuild")

A new character built from nothing on 2027-01-01, beside Build 9. Build 9 and
its files are untouched.

## Design

**Who it is:** a modern AFL midfielder: same 2.20 m game height (same hitbox)
and same athletic male build as Build 9, but recognisably someone else.

| | Build 9 | Build 10 |
|---|---|---|
| Head | big (~7.5 heads), swept-up spikes, flat patch eyes and mouth | ~7.8 heads, mullet with faded sides, stubble, real eyeballs, lids, lips, ears |
| Shading | flat facets | smooth, with hard edges only at cloth hems, baked occlusion |
| Guernsey | diagonal sash, loose over the shorts | chevron V, side panels, bound armholes, tucked in |
| Shorts / socks | plain, one sock band | side stripe, waistband, two sock hoops |
| Hands | mitten with a thumb, one bone | five fingers, ten finger bones |
| Extras | | strapped left wrist, laced studded boots with a side stripe |

**References:** the reference turnaround (docs/review/8thbuild) for the build
and the faceted-but-clean direction. The two 2027-01-01 Instagram clips
(nicemessstudios elbow correctives; an arm and leg helper-bone rig) for
anatomy in motion: a bent elbow keeps a bony point and its volume, the
biceps bulges, the crease stays crisp, the knee keeps its cap, the forearm
twists along its length and not at the wrist.

## How it's built

* `tools/blender/build10_common.py`: joints, hand layout, the signed-distance
  anatomy library. Muscles are ellipsoid bellies and tapered capsules,
  smooth-unioned; every loft ring vertex is found by marching out to that
  surface, so the shapes are anatomical and the topology is still clean rings.
* `build_10thbuild_rig.py`: Build 8's armature and clips refitted (the Build 9
  functions, new joints), plus finger bones and corrective bones (elbow,
  knee, forearm twist, biceps).
* `build_10thbuild_mesh.py`: the mesh.
* `render_10thbuild_review.py`: review renders.
* `fix_10thbuild_arm_clearance.py`: Build 9's arm pass on this body, every
  clip. `measure_10thbuild.py`: the numbers `ArmGuard` and `BodyProfile` use.
* `export_build.py` (shared with Builds 7-9): writes
  `assets/characters/10thbuild.glb`, with the vertex colour the shader reads.

Rebuild from scratch (Blender 5.2):

    blender --background --factory-startup --python tools/blender/build_10thbuild_rig.py -- --save
    blender assets/blender/10thbuild.blend --background --python tools/blender/build_10thbuild_mesh.py -- --save
    blender assets/blender/10thbuild.blend --background --python tools/blender/fix_10thbuild_arm_clearance.py -- --save
    blender assets/blender/10thbuild.blend --background --python tools/blender/export_build.py
    godot --headless --path . --import

About 21.7k triangles (body 14.7k, hair 5.6k, boots 1.4k).

## In the game

Pick it on the character screen (MODEL) or, in the animation viewer, with the
MODEL button (the viewer only). Not the default.

* **Kit shader** (`player_kit.gdshader`): Build 10 turns on `kit_detail`
  (vertex colour: rgb tints the slot, alpha is baked occlusion) and uses two
  new slots, tape and fade. Builds 7-9 render as before.
* **Corrective bones and fingers** (`BodyCorrectives`, a SkeletonModifier3D
  that runs after clips, IK and ragdoll): elbow and knee bones turn half as
  far as their joint, the forearm takes half the wrist's twist, the biceps
  swells, the joints stop at straight, and the fingers curl, open for the ball
  and wrap the prolate football.
* **Limb clearance** (`LimbClearance`, `Tuning.LIMB_CLEARANCE`): arms stay out
  of other players' trunks, heads and thighs, and the player's own head.
  Cosmetic; no body moves.
* **Everything Build 9 has**: catch reach, gather scoop, arm guard, muscle
  model, fitted ragdoll, lunge commit, B bump, contact momentum, foot planting
  (the per-model lists in `tuning.gd`).

## The shoulder, collar and elbow (what went wrong first)

The mesh is built with the arms 37 degrees below level and the game mostly
plays them hanging. The first export's shoulders were a flat shelf with a square
corner, and the guernsey rose up the neck like a cowl. The fixes, in
`build_10thbuild_mesh.py`: the top of the deltoid follows the arm almost fully
(`arm_w`'s `top`), the dome over the joint is only part filled (`DOME_BULGE`),
and the neck opening is wider and lower. Judge a shoulder in `--clip=idle`, never
in the rest pose. Blender renders don't run `BodyCorrectives`, so elbows, knees
and fingers look plainer there than in the game.

## Arms through his own body, and joints

Check arms on the game's posed meshes (`arm_clearance.tscn`, then
`arm_clearance.py -- --posed=`), not only the clips: every clip read 0 mm while
in a sprint the left thumb was 5.2 cm inside the chest. Two causes, both fixed:

* `BodyCorrectives` measured elbow bend only within one hinge plane, read a
  forearm folded out of it as 175 degrees for a real 136, and "corrected" it
  into the chest. It now takes the angle between the two bones, caps folding
  always, and stops backwards bending only while the body is ragdolling.
* `ArmGuard`'s hand spheres (shaped on Build 9) missed Build 10's thumb, which
  stands 11 cm out from the hand (`HAND_POINTS_MORE`).

Game poses now: 0.0 mm on idle, jog, sprint, stop, cut, weave, backpedal and
strafes, 0.5 mm in the walk (Build 9: up to 6.9 mm).

## Marking and contact

* **Ball in the hands** (`Tuning.BALL_GRIP_FIT`): the carry clip holds the hand
  bones about 13 cm apart and the ball is 17.5 cm, so Build 10's solid palms sank
  about 57 mm into it. The grips are now held at the ball's surface, and the
  fingers wrap it. `mark_hands_check`, 39 deliveries: 37 caught (Build 9 37),
  mean gap 0.47 m (0.50), off the line 0.20 m (0.22), worst turn 19 degrees (25).
* **Ragdoll** (`BodyProfile.OVERRIDES`): the longer forearm hyperextended on 3
  of the 34 `ragdoll_joint_check` scenarios (Build 9 none). A lighter forearm
  and a closer elbow stop give none past 45 degrees and 2 past 35. Sensitive to
  small changes: re-run the check after touching arm bodies.
* **Tackles and get-ups:** `tackle_style_check` gives the same outcome as Build 9
  on all 18 cases; `getup_check` passes.
* `build10_check.tscn` covers the skeleton, hinge clamp, finger wrap, carry,
  limb clearance and a ragdoll knocked about.

## How it looks, and what still looks off

`docs/review/10thbuild/turnaround.jpg`. The hair's front edge is broken into
shallow points and lifted up off the skull: a level edge read as a cap, and
lifting it straight out made a brim. Skin and hair mix in linear light, so a
faded side needs about half or more to read at all.

Still off, seen in close-ups: the neck looks long; in hard backlight in game
the face shades in blotches; the collar then reads as a thick roll; the ears
are flat from three quarters; small notches behind the temples.

## Not done, and not seen

* Not played. Marking, the fingers, limb clearance and the ragdoll have only
  been checked headless and in posed renders.
* Get-up clips have arms inside the body (the arm pass can't fix them; Build 9
  has the same, up to 12 cm).
* Physical deformation is the biceps swell and the joint correctives only; no
  soft-tissue or impact deformation.
* The mark clips still cross the forearms overhead (shared with Build 9).
* The replay recorder stores every bone, so Build 10's 47 cost more than the
  older builds' when recording highlights. Not measured.

## Photographic pass (started 2027-01-01, not in the game yet)

The game still uses the model above. This pass rebuilds its body from CC0
MakeHuman data on the same skeleton and clips; it exists only as Blender
tooling so far.

- `tools/blender/mh_human.py` loads and fits the data,
  `build_10thbuild_human.py` builds body, kit, eyes and hair, and
  `build_10thbuild_textures.py` (system Python, Pillow) writes the textures to
  `assets/characters/10thbuild/` (not committed; run it first).
- Source files live outside the repo, in `F:\blender\human_assets` (or
  `AR2_HUMAN_ASSETS`): the MPFB add-on zip from extensions.blender.org (its
  CC0 mesh data read only, unpacked to `mpfb/files`; the add-on is not
  installed or run), `makehuman_system_assets_cc0.zip` (to `system/files`) and
  `skins02_cc0.zip` (to `skins02/files`) from files.makehumancommunity.org.
- Do not run the build with `--save` yet: the exporter and the game have no
  shader for its materials.
- Left: soften the hard hair edge at the temples; `player_photo` and hair
  shaders and `HumanoidRig` hookup; exporter material merge; export; check
  Godot's automatic LODs and frame cost; re-measure arm clearance and ragdoll
  fit; rerun the checks and look at it in motion and under other lighting.
