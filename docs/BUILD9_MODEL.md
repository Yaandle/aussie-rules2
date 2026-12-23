# Build 9 player model

Build 9 (2026-12-17) is a rebuild from the reference turnaround
(`docs/review/8thbuild/reference_turnaround.webp`: black guernsey with the red
sash, black shorts, black socks with a red band, low-cut black boots). Builds
7 and 8 put a new skin on 6thbuild's skeleton; Build 9 also refits the
skeleton to the reference's proportions and adds a neck bone. It is
registered (`HumanoidRig.CHARACTER_MODELS["9thbuild"]`, the Body Lab's BUILD 9)
but is **not the default**: Build 8 stays the default until the user picks.

![reference vs Build 9](review/9thbuild/reference_vs_build9.png)

## Where things are

| What | Where |
|---|---|
| Source file | `assets/blender/9thbuild.blend` (rebuilt by the two scripts below; hand edits get overwritten) |
| Step 1: proportion guide, reference planes, rig | `tools/blender/build_9thbuild_rig.py` |
| Step 2: the mesh, weights and kit | `tools/blender/build_9thbuild_mesh.py` |
| Step 3: the arms kept out of the body in every clip | `tools/blender/fix_9thbuild_arm_clearance.py` |
| Checks (topology, symmetry, weights, deformation over every clip) | `tools/blender/build_9thbuild_check.py` |
| Arms inside the body: per clip, or as the game shows them | `tools/blender/arm_clearance.py`, `scenes/dev/arm_clearance.tscn` |
| Review renders (ortho panels at the reference's scale, close-ups, pose sheet) | `tools/blender/render_9thbuild_review.py` |
| Silhouette score against the reference | `tools/blender/compare_reference.py` (plain Python: Pillow, numpy, scipy) |
| Export | `tools/blender/export_build.py` (shared with Builds 7 and 8) -> `assets/characters/9thbuild.glb` |
| Ragdoll fit | `scripts/player/body_profile.gd` (`BodyProfile.SPANS`), `Tuning.RAGDOLL_BODY_FIT` |
| Review images | `docs/review/9thbuild/` |

Rebuild from nothing (Blender 5.2, `F:\blender\blender.exe`):

    blender --background --python tools/blender/build_9thbuild_rig.py
    blender assets/blender/9thbuild.blend --background --python tools/blender/build_9thbuild_mesh.py
    blender assets/blender/9thbuild.blend --background --python tools/blender/fix_9thbuild_arm_clearance.py -- --save
    blender assets/blender/9thbuild.blend --background --python tools/blender/build_9thbuild_check.py
    blender assets/blender/9thbuild.blend --background --python tools/blender/export_build.py

then `godot --headless --path . --import`.

## How it was built

The brief asked for the box-modelling order; the generator follows it, as
code so it can be re-run and tuned by number:

1. **Proportion guide.** A cube a head high with an Array of 8 down -Z
   (`ProportionGuide`, wireframe, unselectable), 2.20 m to match Build 8's
   height in game units. The reference is ~7.5 heads; the guide shows it.
2. **Reference planes.** The turnaround is cut into front, side and back
   (`docs/review/9thbuild/ref_*.png`) and set up as image empties at the
   figure's scale.
3. **Skeleton.** Build 8's armature and its 38 actions are appended and each
   bone is moved to the reference's joints along its own old direction (so
   every clip still means the same thing): shoulders 1.72 m, elbows 1.51,
   wrists 1.29, hips 1.08, knees 0.65, ankles 0.105. Thighs and upper arms
   come out shorter than 6thbuild's, the shin longer. A `neck` bone is added
   between the chest and the head, and every clip's head turn is split half
   to the neck and half to the head. Limit Rotation constraints are posing
   aids only (the game's limits are the ragdoll's).
4. **Torso.** Half a body with a Mirror modifier (clipping on): rings of 13
   vertices front to back, a superellipse each, from the crotch to the
   armpits; the guernsey hangs loose over the shorts (a fold at the hem).
   Edge loops sit where the trunk bends (waist, ribs, chest).
5. **Leg openings.** The bottom ring plus three crotch vertices make a
   16-sided opening; each leg is extruded down from it with loops at the
   thigh, above and below the knee (kneecap), calf, shin, sock top and ankle.
6. **Neck and arm openings.** A V-neck collar and a sleeveless armhole, each
   with a 1 cm binding (accent colour, the reference's red piping).
7. **Arms.** Extruded from the armhole with a dome over the shoulder, loops
   either side of the elbow and the wrist; muscle shaping (deltoid heads,
   biceps, triceps, forearm) as radial pushes.
8. **Sculpted shapes.** Pecs, lats, shoulder blades, traps, glutes, quads,
   hamstrings and calves as smooth radial pushes on the rings (repeatable,
   unlike brush strokes).
9. **Head.** Rings from the throat to the crown with a pole fan on top, the
   face pushed out (brow, cheekbones, nose, lips, jaw, chin), ears, eye,
   brow and mouth patches, and a hair shell with a textured crop.
10. **Joined at the neck.** The neck rings run straight into the head's: one
    connected mesh, no seam.
11. **Feet.** A low-cut boot rolled from the sock's ankle ring through 90°,
    with a flat sole, a proud sole edge and six studs.
12. **Hands.** A palm, a thumb from the palm's side and four three-segment
    fingers, slightly curled.

Then the Mirror is applied into `B9_Body` (and `B9_Hair`), normals are made
consistent and the kit is painted (the kit shader's slot UV, the sash in
UV2.y, the same contract as Build 8: `docs/BUILD8_MODEL.md`). The modelling
halves stay in the hidden "Modelling" collection.

## Numbers

* 2,502 vertices and 4,858 triangles in the body, 5,218 with the hair; one material
  (`Kit_Mat`); 19 skinned bones (Build 8's 18 plus `Neck`); 31 clips.
* Silhouette against the reference (IoU of the masks, `compare_reference.py`):
  front 0.803, side 0.779, back 0.810 since the arm clearance (below); 0.844 /
  0.782 / 0.843 before it, when the idle's hands sat 4 cm inside the hips
  and so inside the reference's arm outline. The first pass was 0.640 /
  0.703 / 0.556. The side's gap is mostly the reference's hand hanging in front of
  the thigh and its boot drawn in perspective.
* Width bands, model/reference px (front): head 86/92, shoulders 280/261,
  waist 179/175, hem 195/198, thigh 68/62, knee 55/54, calf 62/65.
* `build_9thbuild_check.py`: closed surface (open edges only round the
  face's flat patches), mirror-exact, every vertex's weights sum to 1 on
  deform bones only, no bone changes length in any clip.
* Deformation (edge strain over every exported clip at 5 frames each plus
  seven stress poses) is in Build 8's range; Build 8's body and guernsey
  were measured with the same script (`--baseline=B8_Body,B8_Guernsey`).
  Three weights were changed after the first measurement: the back of the
  knee blends over 4 cm below the joint instead of 12 cm across it (it was
  folding to 0.11x in the run clips; now 0.33x worst, in a fall), the
  armhole's binding and the arm's first two rings lean on the trunk's
  weights (the top of the armhole was stretching 3.5x as the arm swung), and
  the shorts' leg band follows the thigh by a quarter.

![deformation poses](review/9thbuild/deform_poses.png)

## In game

* `export_build.py` takes Build 9 (`neck` -> `Neck`; `head` stays lowercase as
  on every build). `HumanoidRig` stamps the model id on the skeleton
  (`model_id` meta) so `BodyProfile` can tell which body it is.
* **Ragdoll.** `PhysicsRagdoll.BODIES` was measured on 6thbuild's skeleton
  (Builds 6-8). On Build 9 a thigh body at 0.484 m ran 5 cm past the knee,
  so `BodyProfile.SPANS` refits the arm and leg segments to Build 9's joints
  and starts the head body at the neck's root. Builds 6-8 get an empty
  profile, so their ragdoll is unchanged (both tackle-sweep baselines
  compare clean). Build 9's sweep (21 scenarios) against the fit off:
  same falls (17 of 20 carriers down), worst joint overshoot 31.8° vs 50.2°,
  worst spin 76 vs 61 rad/s (falls are chaotic; Build 8's is 81).
* Build 9 is in Build 8's model lists (foot planter, braking posture, side
  gaits, ragdoll hinge fit and limb hand-off): the same clips, refitted.
* Body Lab: BUILD 9 in the model picker; `body_lab_check` runs every event
  on it.
* **Muscles** (`Tuning.MUSCLE_MODEL`, Build 9 only): a knock's trunk runs on
  `MuscleModel` groups, and a push the legs can't take turns into a stagger,
  a whole-body ragdoll on a balance bounded by the feet and muscles
  (`docs/MOTOR_CONTROL_AUDIT.md` section 13, `push_ladder` baseline). A
  tackle's own fall is unchanged.

## Arm clearance (2026-12-18)

The user, running Build 9 in game: the hands and arms went in and through
the body. Measured (`arm_clearance.py`: an arm vertex is inside when the body's
generalised winding number says so; depth is the distance to the body's
surface) on the clips and, with `scenes/dev/arm_clearance.tscn`, on the body
the game actually draws (CPU-skinned, blends and post-passes included):

| | before | after |
|---|---|---|
| Game: idle / walk / jog | 67 / 104 / 133 mm, every frame | 3 (upper arm on the lat) / 0 / 0 mm |
| Game: sprint / start-stop / cut / weave / back-pedal / strafes | 149-150 mm, 78-100% of frames | 0 / 3.5 (the same) / 0 / 3 (upper arm on the lat) / 0 / 0 mm |
| Clips, 48 samples a cycle: idle, walk, jog, runs, back-pedal, strafes | 44-150 mm | 0 |

Why: the clips are 6thbuild's, authored for a slimmer trunk, replayed on
shorter upper arms beside a guernsey that hangs straight over the hips. A
run's back-swing put the hand 15 cm into the back; idle held the hands 4 cm
into the hips.

The fix is in the clips (step 3), only the upper arms' keys:

* The locomotion clips carry the arms 10° further out (`BASE_LIFT_DEG`), the
  idle 4° (`BASE_LIFT_IDLE_DEG`): with the full 10 there the idle hung wider
  than the reference, and with none the game's breathing layer rested the
  upper arm in the lat. The review renders no longer open the arms
  (`STANCE` upper arm 0): the idle's own pose is now the reference's gap.
* Whatever is still inside is turned out round the shoulder by the cheapest
  turn: a swivel about the shoulder-wrist line (the elbow comes off the hip,
  the hand stays where the clip put it), a fore-aft swing, a twist about the
  upper arm, then a lift out sideways. Turning by the least angle alone lifted
  the elbows to shoulder height on the back-swing.
* Frames holding the ball (palms under 26 cm apart) clear without parting the
  hands: a swivel, or both arms swung together, at most 30°. Turning each arm
  its own way had parted the carry's hands from 17 to 56 cm.
* Smoothed over time, then checked at quarter frames between the keys too: a
  run's hand passed back through the hip between two clear keyframes (60 mm
  in the game's sprint after the first pass).

The clips alone weren't enough in the game: the locomotion blend space mixes
clips that hold the arms differently at the same moment, and the braking
posture swings the arms forward, so a weave still put a hand 64 mm into the
hip (32% of frames), a start-stop 51 mm and a strafe 16 mm. `ArmGuard`
(`scripts/player/arm_guard.gd`, `Tuning.ARM_GUARD`, Build 9 only through
`ARM_GUARD_MODELS`) runs after every pose pass in locomotion: the trunk as the
generator's own superellipse rings in the Hips/Spine/Chest frames, spheres on
the forearm and over the whole hand (the fingertips and the thumb, 16 cm down
the hand and 6 cm aside, were what went in; a first set down the hand's middle
line missed them), each pushed out by the cheapest upper-arm turn (swivel only
while carrying, so the hands stay on the ball). The turn is eased between
frames: solved fresh, the cheapest axis flipped and the weave's upper arm
popped 27.9 rad/s; eased it peaks at 10.0 (6.8 without the guard).

Left: `tackle_held` (the wrestle pose; the body is mostly ragdoll there) still
has a hand 15 cm into the hip on a few frames, and the short action clips can
touch for a frame between keys. The kick's drop now holds the ball at the chest
rather than the belt: the kicking knee comes up into the hands, and that was
the only way out.

Also from the 2026-12-18 cosmetic review: the fingers curl as a relaxed
hand (the first cut read as an open claw), the eyes and brows are a size
bigger, the hair's tufts lie swept back instead of standing like thorns, and
the boots have a thicker sole edge and studs that show.

## Hands and the ball (2026-12-22)

The ball used to arrive at hands that were somewhere else: a catch is decided
1.0-1.7 m from them, and a loose ball was put on the hold at the chest in one
tick. Both are fixed on Build 9 only, as visual passes (who takes the ball is
decided by the same tests as before):

* **Catch reach** (`Tuning.CATCH_REACH`, `scripts/player/catch_reach.gd`, the
  "Catch reach" block of `player_animation.gd`): over the last half second the
  arms are aimed at where the ball's flight comes inside their reach, palms to
  its two sides; after the take the hands draw it down to the chest carry.
  `scenes/dev/mark_hands_check.tscn` measures it over 39 deliveries (mean gap
  from the hands 1.12 -> 0.50 m, mean distance of the hands off the ball's line
  0.78 -> 0.23 m, worst relative speed into the hands 42 -> 19 m/s) and
  `--shots=<dir>` saves contact sheets (windowed; `--rival=0.8:Y` adds a second
  leaper, `--look=` lowers the camera for landings).
* **Gather scoop** (`Tuning.GATHER_SCOOP`): taking a ball off the turf tips the
  trunk forward, drops the hips with the ankles planted and puts both hands on
  it where it lies (`scenes/dev/gather_shots.tscn`: the snap on the take frame
  1.1-1.7 m -> 0.07-0.28 m).

The mark clips themselves are unchanged: their cradle still crosses the
forearms over the chest, and the Y clip's take-off still swings the hands
through the face; CatchReach covers both while a ball is in play.

## Cosmetic pass 1 (2026-12-22)

Measured against the reference (`docs/review/9thbuild/cosmetic/`: `before_*` and
`after_*` are Blender sheets and close-ups, `after_game_*` the game's lighting). The difference list, biggest first, and what was done:

| Difference | Done |
|---|---|
| Face: flat block, no brow ridge, eyes level with the skin, the jaw as wide as the cheeks | brow ridge, eye sockets and cheekbones pushed (`FACE_OUT`), the jaw tapers (jaw .070, chin .076, mouth .088 half-widths: widths must grow upward ring by ring, a chin narrower than the jaw below it made terraces in the game), head ~6% wider from the lips up (ears, eyes and brows moved out with it), nose bridge stronger |
| Hair: a straight bowl-cut fringe, a hard step above the ear, flat top | an arched front hairline, sideburns that run down in front of the ear, a smoother drop to the nape, more volume and lift at the front (`HAIRLINE`, `HAIR_TOP`) |
| Neck a thin column, no trapezius slope | neck rings 11-12% wider and deeper (80 against the reference's 83 px, was 71), the strap beside the neck raised 1-2 cm so the shoulder line slopes up into it |
| Knees: no kneecap or tendon | a rounded patella (11 mm) with the quad tendon above and the tibial tuberosity below |
| Boots: a plain slipper | a raised lace strip up the instep (grey `studs` slot) |
| Forearms thin | thicker at the top of the forearm (`ARM` row 0.425) |

## Cosmetic pass 2 (2026-12-22): upper arms and deltoids

The reference's arms are the thing it does best (round deltoid, a full biceps and triceps,
thick forearm). Pass 1 tried thicker upper arms on the old clips and backed out: the idle's
upper arm went 18-21 mm into the lat in game. Pass 2 did it properly, from a fresh rig:

* `ARM` rows 0-0.255 m: the deltoid dome 9.6-9.8 cm outer (was 9.0), rounder (squareness 2.0-2.1),
  biceps 7.2 cm front (was 6.8), triceps and mid-arm +2-5 mm, biceps push 11 mm (was 9).
  Inner radii unchanged (that is the side the lat is on).
* The torso above the waist is 6% narrower: ribs .208, chest .211-.214, armpit .212, mid .207 half-widths
  (was .219-.229). The reference's guernsey is 175 px wide at the chest against the old
  model's 190, and the arms need the room: with fat arms and the old trunk, clearance flared the
  idle's arms out to a 30 degree A-pose. `scripts/player/arm_guard.gd`'s trunk rings were
  changed to match (they are copies of these rings).
* Rebuilt from nothing (`build_9thbuild_rig.py --save`, `build_9thbuild_mesh.py --save`,
  `fix_9thbuild_arm_clearance.py --save`, the check, `export_build.py`): the clips' upper-arm
  keys are re-solved against the new arms. As a result `tackle_held`'s hand-in-hip case (142 mm
  before) is 0 mm, `tackle_grab` 3.9, `kick` 2.4, `handball` 1.3; `mark_aggressive` still has
  19.5 mm (the hands crossing in front of the face as the arms go up; CatchReach covers it in play).
* In the game (`arm_clearance.tscn`): idle 5.1 mm on 12% of frames (the breathing layer; was 3),
  start-stop 2.6, weave 1.6, every other move 0. Silhouette against the reference: front 0.804
  (0.801), side 0.781 (0.779), back 0.813 (0.810).
* `push_ladder_9thbuild` baseline rewritten: the same two falls and the same worst numbers; one
  poke (`stand_front_400`) now loads the left upper arm first (97 deg) instead of the chest (70).
* Frame cost, `model_cost` stress x36: 3.70 ms frame / 3.29 ms GPU / 181 draws (Build 8 4.07 / 3.60 / 181).

Clip audit on Build 9 (`tools/blender/audit_8thbuild_motion.py` through a wrapper
that points it at `B9_Body`, and `scenes/dev/anim_audit.tscn --model=9thbuild`):
no elbow or knee bends the wrong way in any clip, no boot or body below the turf
beyond the studs' 14 mm, and no pop in the exported clips (the fastest bone turn
is 56 rad/s, `tackle_held`'s forearm; a sprint arm swing is ~10-30). The Blender
audit's 188-380 rad/s peaks for `handball`, `kick`, `mark_*` and `smother_dive`
are Blender's own interpolation between two keys whose quaternions have opposite
signs, not in the exported glTF (the Godot numbers above are the ones to trust).
Forearm off-axis (how far the forearm leaves the elbow's hinge plane): run 19
degrees, `tackled` 21, `getup_face_down` 45 on its first frame; Build 8 has 29,
16 and 21, so none of these is new.

## Cosmetic pass 3 (2026-12-23): face, hands, deltoid, boots

* **Face**: the single-triangle mouth is now two lip patches (upper with a cupid's bow, lower
  fuller, mirrored) with a dark line between them, a lid crescent over each eye (the upper lid
  covers the top of the white so the eye is not staring) and a thin lower lid, and two
  nostrils under the nose. `head_surface_y` now interpolates the face's slope between rings, so a
  detail sits on the surface along its whole height (the old nearest-vertex lookup buried the
  lips at one end). The nose base is a little less shelf-like. These are still flat patches on
  the 13-column head, not modelled lips: a real lip volume needs more head rows and columns,
  and that is not done.
* **Hands** +10%: palm 47/55/55 mm half-widths over 26/66/104 mm, fingers about 10% longer and
  thicker, thumb 37/33/28 mm. They are the same hand bone, so no skinning change.
* **Deltoid**: squareness 1.9 (was 2.0-2.1) on the top four `ARM` rows and the outer radius
  +1-2 mm, so the top rounds off.
* Rebuilt from the rig again, arm clearance re-solved; game clearance: idle 4.7 mm, weave 1.2,
  start-stop 2.1, every other move 0. `build_9thbuild_check` passes. Silhouette IoU front
  0.805, side 0.786, back 0.814 (the side figure includes the new hand). Frame cost,
  `model_cost` stress x36: 3.67 ms frame / 3.28 ms GPU / 181 draws.
* **Boots**: the shader's `kit_boot_rough` instance uniform is set to 0.8 for 8thbuild and
  9thbuild only (`HumanoidRig.BOOT_MATTE_MODELS`); Builds 6-7 keep 0.45. The studs slot
  (and Build 9's lace strip, which is in it) is now dark grey matte on every build: it was
  0.32 at 0.5 roughness and read as a blue-white patch across the instep.
* `push_ladder_9thbuild` baseline rewritten again: the same two falls and the same worst numbers,
  one foot-contact observation inside a fall (`stand_right_400` `feet_down_min` 1 to 0).

## Cosmetic pass 4 (2026-12-23): neck, legs, face softening, hair, collar

Side by side with the reference (`docs/review/9thbuild/cosmetic/p4/sheet.png`):

* **Neck and trapezius**: `neck_base` half-width .106 (was .101), `neck_mid` .091 (.084), the
  shoulder line beside the neck 4-10 mm higher, trapezius push 16 mm (8) over a wider area.
  The neck no longer reads as a stalk between the head and the shoulders.
* **Legs**: vastus-medialis teardrop and the quad's outer sweep 14 mm (10 and 8), calves 14 and 12
  mm (10 and 8), a small bulge on the inner knee, kneecap 15 mm and narrower (34 degrees round,
  was 45) so it is a block on the knee and not a band across it.
* **Face**: brow ridge and eye sockets about 30% shallower: at close range the old depth cast
  a stripe across the face under the brow.
* **Hair**: the front lifts 24 mm (was 14) and the tufts are 2-4 mm taller, closer to the
  reference's swept-up crop.
* **Collar and armhole binding** is now the guernsey's own colour (`BINDING_SLOT = "jersey"`):
  the reference's trim is dark, and the red line read as a drawn-on outline.
* Silhouette IoU against the reference: front 0.824 (0.805), side 0.788 (0.786), back 0.833 (0.814).
  Game arm clearance: idle 0, weave 1.4 mm, every other move 0. `mark_aggressive` is 29.8 mm
  after the re-solve (was 21): the hands pass the thicker neck on the way up. It is the same
  case as before (CatchReach covers it in play) and it is the one number that got worse.

Visual clip audit (`render_9thbuild_review.py` pose sheets and `build_compare` shots): get-up
face up and face down, the knocked-back and tackled falls, `tackle_held`, `tackle_sling`,
`smother_dive`, marks (safe, running, aggressive), hit-out, handball, kick, run and run-back
show no collapsed shoulder, no limb through the body and no knee bending backwards.

Still different from the reference, in order: lips and eyelids are patches, not volumes;
there is a stipple of shadow acne on surfaces turned from the sun (guernsey side, calf) in
`build_compare`'s lighting, which is the sun's bias settings, not the model.

## Cosmetic pass 5 (2026-12-23): hair you cannot see through, neck inside the collar, get-ups

* **See-through hair, two causes.** (1) All 120 tuft faces were wound inward, so the shader's
  `cull_back` removed them (Blender's Workbench render shows back faces, which hid it).
  (2) The generator's "flip the flat face patches" step also flipped every hair face below
  z 2.07, which included the shell down the back of the head once it was extended to the nape:
  in game the sky showed through the back and sides. It now flips only the front half
  (`y < 0.02`). `build_9thbuild_check.py` has a `back_of_head` hard check (no face on the back
  of the head may point into the skull) so this cannot come back silently.
* **Hair shape**: the shell starts at the jaw row, the hairline is lower at the back and sides
  (`HAIRLINE`), the quiff lift is 12 mm (was 24), and body faces above the hairline take the
  hair slot, a dark scalp, so a gap in the shell shows hair colour and not skin.
* **Neck and collar**: `neck_base` half-width .084 (was .106), `neck_mid` .077 (.091); the
  collar opening is 12% wider (`COLLAR_X`) and 4% deeper at the back (`COLLAR_Y_BACK`). The
  skin ring is inside the collar everywhere, front, side and back (`build_compare` shots
  `head_*` and `neck_front`).
* **Get-ups** (8thbuild.blend authors them, Build 9 copies them): `getup_face_down` is rebuilt
  (prone hold, press-up with the hands planted, knees slide under, all fours, step through,
  squat, stand; 1.8 s, was 1.1) and there is a new `getup_roll` (on the back, roll over through
  the side onto the front, then the same get-up; 2.7 s). `PlayerRagdoll._begin_getup` plays
  `getup_roll` for a back landing on a model that has it (Builds 8 and 9; the others keep
  `getup_face_up`). `PlayerAnimation._getup_point` takes the lying point from the start for the
  roll (`GETUP_FROM_START`): for the others it is the last frame the hips are within 4 cm of the
  floor, which for a roll would skip the roll. `scripts/dev/getup_check.gd` runs the tackle
  sweep and reports the clip chosen for every downed body.
* **Joints**: `scripts/dev/ragdoll_joint_check.gd` (tackle sweep + push ladder). Build 9:
  elbows bend back at most 36 degrees (limit 25), knees 19 (limit 10), feet point 77 (limit
  45); worst overshoot 32 degrees. Tried and rejected: tighter limits (elbow went to -66), a
  per-tick spin guard and positional correction (-54), doubled Jolt solver steps (no change).
  Build 8 reaches -51 on the same sweep. Thresholds are a regression line, not a target.

## Cosmetic pass 6 (2026-12-24): boots, hair volume, ears, skin facets

Iterated with the 17-second loop in `tools/blender/render_9thbuild_review.py --close` (run the
mesh script without `--save`, then the renderer: `blender 9thbuild.blend -b --python
build_9thbuild_mesh.py --python render_9thbuild_review.py -- OUT --close`), which now also
renders `boot_side`, `boot_front`, `head_34` and `legs`. `build_compare` gained the shots
`boot_side`, `boot_front`, `legs_front`, `full_34` and `torso_back`.

* **Boots** were a long flat slipper with studs hanging under the ground plane. Now: a padded
  collar standing 8 mm proud of the sock (a ledge, then the collar, then into the heel counter),
  a taller, rounder toe box, a thicker sole whose underside is 14 mm up (`SOLE_Z`) with ten
  six-sided studs standing on the ground (six forefoot, four heel; `STUD_POS`), a rounder heel.
* **Hair**: forehead 8 mm taller, a hairline that follows the curve (`build_hair` slides the
  shell's edge vertices up the scalp to `hairline()` instead of dropping whole rows, which
  stepped), sideburns that stop at the top of the ear, fuller sides and back (`HAIR_SIDE`,
  `HAIR_BACK`), a quiff that lifts off the brow, tufts swept back. Ears now stand clear of
  the hair and 8-12 mm off the skull (they were buried in the cheek and covered by hair).
* **Face**: square, proud chin and a defined jaw angle, cheekbones, fuller lips, heavier brows.
* **Skin facets** (`facet_noise`): 3 mm of seeded jitter along the outward direction on legs and
  forearms and 2.6 mm on the head, so flat shading breaks into the reference's varied triangles
  where smooth quad rings shaded as bands. Skin only; cloth stays clean; the mirror plane keeps
  its vertices.
* **Legs**: stronger vastus medialis teardrop, quad sweep, rectus femoris, hamstrings, calves and
  kneecap (+3 to +6 mm). Arms untouched, so the arm clearance numbers stand.
* Silhouette IoU: front 0.825, side 0.785, back 0.832 (it was 0.824, 0.788, 0.833: the pass
  changed surface and detail, not outline).

## Not done, and known differences

* Not the default model, and not seen in a match by the user yet
  (`docs/PLAYTEST_CHECKLIST.md`).
* The head is ~7% narrower than the reference's and the neck reads a little
  long from the front; the face is simple (flat eye, lid and lip patches).
* The clips are Build 8's on a refitted skeleton, with the upper arms
  re-keyed to clear the body (above). Hands reach and feet land where the
  bones put them; a clip whose contact depends on 6thbuild's limb lengths (a
  foot on the ball in `kick`) may be off by a few centimetres and has not been
  re-authored.
* The loose guernsey hem squares off over the thighs when seated (as Build
  8's does).
* The brief's "sculpt mode" refinement is done as parametric pushes in the
  generator, not brush strokes, so the model can be rebuilt; any hand
  sculpting on the .blend would be lost on the next rebuild.
