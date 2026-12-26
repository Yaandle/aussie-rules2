# Field tiers (2026-12-22)

The grounds climb in tiers, from a park to a 100,000-seat stadium. Every tier is
**environment only**: the playing surface, boundary, lines, goal posts and collision are
`Field`'s and `Tuning.FIELD_*`'s, identical on every ground. A ground is a scene of
glbs that `Field._apply_environment` adds when `Settings.field_style` picks it.

| Tier | `Settings.FieldStyle` | Name | Scene | Built by |
|---|---|---|---|---|
| 1 | `CLASSIC` | Field 1, the park | `park_environment.tscn` | `build_park_oval.py` |
| 2 | `OVAL_1` | Field 2, the bush oval | `oval1_environment.tscn` | `build_oval1_layout.py` + hand-made grass/fence |
| 3 | `REGIONAL` | Field 3, the regional oval | `regional_environment.tscn` | `build_regional_oval.py` (+ `stand_kit.py`) |
| 4 | `SMALL_STADIUM` | Field 4, the small stadium | `small_stadium_environment.tscn` | `build_small_stadium_oval.py` (+ `grandstand_kit.py`, `stand_kit.py`) |
| 5+ | to come | 10k, 40k, 100k stadiums | | |

The enum's ordinal is the save format: append only. The pickers (Settings and the
pregame FIELD card) list "FIELD 3 · REGIONAL" and "FIELD 4 · SMALL STADIUM"; a stored 2 loads as Field 3, and
`Settings.load` clamps to the enum's size.

## What Field 3 has

A regional ground: a 67 m, 4-row silver-bench stand (roofed in the middle) with the
interchange shelters and gates in front of it, a two-storey brick clubhouse with a balcony
(NW), a retro brick scoreboard (NE, `FieldScoreboard.Style.RETRO` on it, live score), a
canteen and a toilet block, two small flank stands (NW and NE), four floodlight towers,
four goal umpire stands, a boundary advertising run, an outer fence with three gates,
three flagpoles, a car park and road west of the west gate, and a belt of oaks and gums.
Striped turf (`turf_stripes = true` on the environment node).

Where things are (Blender +Y is north = Godot -Z):

- **Everything with height is on the north half.** The FULL_SIDE broadcast camera is
  mounted at Godot +Z, 90 m off the centreline and 20 m up, so the south is the open
  side: no stand, clubhouse, board or tower stands there. (`OvalEnvironment.
  clear_broadcast_side` also drops anything over 3 m tall between the fence and that rail,
  so south trees and towers vanish when the broadcast camera is on. That is existing
  behaviour.) A first version had two small stands on the south flanks; a capture with
  the ball on the south wing showed one filling the bottom corner of the frame, so they
  moved to the north half. They are 2.75 m tall, so they would have survived the clear.
- The stands start 9 m beyond the fence (18 m from the boundary line). Only the
  interchange shelters (2.5 m tall, from 3.5 m past the fence) and the gate posts are
  closer. The chase camera (4.5 m behind the player) did not clip anything in the captures,
  but only the captures have checked it.

## Files

- `assets/blender/scripts/stand_kit.py`: the reusable parts (see below). Never run alone.
- `assets/blender/scripts/build_regional_oval.py`: composes tier 3 and exports
  `assets/imported/regional_{ground,fence,layout}.glb`.
- `assets/blender/scripts/field_kit.py`: the shared helpers (unchanged).
- `scenes/field/regional_environment.tscn`: the `OvalEnvironment` node and the three glbs.
- `scripts/dev/field_capture.gd` / `scenes/dev/field_capture.tscn`: the real Full Game on
  any ground, through the real FULL_SIDE or CHASE camera, with the frame cost printed.
- The working `.blend` is written **outside the repo**, to `../ar2_blend/regional_oval.blend`
  (or `$AR2_BLEND_OUT`). A `.blend` under `res://` breaks headless import, and the script is
  the source of truth. It links `assets/blender/park_props.blend` for the trees, shelters
  and bins, so run `build_park_props.py` first if that file is missing.

```
blender -b --python assets/blender/scripts/build_regional_oval.py
godot --headless --path . --import
```

## Adding the next tier

1. `Settings.FieldStyle`: append a name (never reorder), add its label to the two FIELD
   rows (`settings_screen.gd`, `full_game_pregame_screen.gd`) and a `match` arm in
   `Field._apply_environment`.
2. Copy `regional_environment.tscn` (set `scoreboard_style`, `turf_stripes`, and any tree
   ring arrays if wanted) and `build_regional_oval.py` to `build_<tier>.py`.
3. Reuse `stand_kit`: `Ring(offset)` lays things along the fence ellipse by arc length
   or parametric angle and turns them to face the pitch along the true normal;
   `place_block` lays a row of `stand_bay`/`stand_stair` (+ `stand_roof`) with cheeks at
   the ends. Make a taller stand by passing more `tiers`: `stand_bay(name, P, tiers=12,
   deck=0.9, rise=0.4)`, and the same numbers to `stand_stair`, `stand_roof`,
   `stand_cheek`. A bay is one mesh batched into one MultiMesh, so 200 bays cost the
   same draw calls as 10.
4. A prop's front faces -Y, its origin is on the ground; `Ring.at(...)` yaw turns it to
   face the oval. Name a scoreboard object exactly `Scoreboard`. Name no-shadow things
   `Far*`. Keep plant words (Oak, Bush, Gum, Tree, ...) out of non-plant mesh names
   (`TINTED_MESH_WORDS`).
5. Check it: `field_capture.tscn` with `--mode=side` and `--mode=chase`, windowed, and read
   the frames (below). Run `scripts/dev/run_checks.ps1`.

## What the next tiers will hit

These are not environment changes, so they are notes for whoever owns the cameras:

- **FULL_SIDE sits at Godot +Z, 90 m out and 20 m up.** A stand on that side is under or
  in front of the lens. For a tier with stands all round, either the south stand has to be
  low and set back past 100 m (a stand 20 m high and 30 m deep starts at about +Z 85 and
  is higher than the lens's sight-line over the fence), or the camera mount has to move
  (higher, or over a gap in the stand, or onto a gantry on the stand's roof, as real
  broadcasts do). `clear_broadcast_side` (and the `FENCE_AXES` it hard-codes) would need
  to know about it: it drops every prop above 3 m on that wing, which would delete a
  stand. Today that is right for trees and wrong for a grandstand.
- **The chase camera is 4.5 m behind the player.** It is safe while the nearest solid is
  more than ~8 m past the boundary line. A tier with a stand close behind the goal needs
  `CameraOccluders`-style avoidance on the chase rig too (it has `_safe_arm_length`).
- `CameraOccluders` skips any box over 40 m across and bakes one box per MultiMesh instance:
  build stands from 6 m bays (as here), not as one 300 m mesh, or replay cameras will fly
  through them.
- A 100,000-seat bowl is a different pipeline: the crowd should be a shader or a
  procedural ring, not modelled seats; the 0.4 m-per-seat bays here are the right size for
  a few thousand seats only.

## Cost

`field_capture.tscn`, windowed 1600x900 on a GTX 1660 SUPER, AI against AI, the same seed
and length per ground, the mean over the second half of a 40 s run (34 s for chase). Draw
calls and primitives are exact counters; the milliseconds move with where the ball is and
what the lens sees, so read them as "about the same", not a benchmark.

| Ground | FULL_SIDE draws | FULL_SIDE prims | CHASE draws | CHASE prims |
|---|---|---|---|---|
| Field 1, park | 428 | 584k | 387 | 546k |
| Field 2, bush | 475 | 409k | 580 | 463k |
| Field 3, regional | 431 | 282k | 621 | 359k |

**Fill-out pass (2026-12-22):** after the user asked for a less empty surround, the layout went
from 520 to 1550 objects (more oaks and gums in bands out to 330 m, an avenue along the road
and entry paths, hedges along both sides of the outer fence, shrubs, ~66 bush clumps with a
low-planted south foreground, flower beds, tussocks, rocks and logs, a rougher grass band and
more turf patches). Re-measured the same way, `--nohud`, whole 40 s run (34 s chase):

| Ground | FULL_SIDE draws | FULL_SIDE prims | FULL_SIDE GPU | CHASE draws | CHASE prims |
|---|---|---|---|---|---|
| Field 1, park | 452 | 591k | 6.3 ms | | |
| Field 2, bush | 494 | 432k | 7.1 ms | | |
| Field 3, regional, filled | 631 | 472k | 8.6 ms | 538 | 460k |

Draw calls are the cost to watch: each distinct mesh is one MultiMesh per layer (near and
`Far*`), so a new species costs ~2-3 draws per layer per pass. The first fill-out cost 790+
draws and 11 ms; it was brought down by keeping the far bands to the two cheap oaks (244
triangles, 4 surfaces), putting all knee-high floor clutter on the no-shadow `Far*` layer,
and dropping the berry/lavender/dark-oak variants that were only a few instances each.
Chase GPU stays noisy (13-20 ms in these runs on every ground), so make no claim there.

**Draw-call pass (2026-12-23).** The first fill-out had ~680 draws in the fixed-lens bench,
two thirds of them the layout (the 36 players, turf and HUD are ~225). Three changes:

1. **Surfaces merged** (`merge_flat_meshes`, the end of `build_regional_oval.py`): any prop
   whose materials are all opaque, non-emissive, non-metallic diffuse becomes ONE surface with
   its old colours baked into vertex colours (an oak was 4 draws, a gum 6, a stand bay 7).
   205 layout surfaces became 43; the look is unchanged (read in captures). Glass, lamps and
   anything emissive keep their slots. The shared `park_props.blend` is copied, not edited, so
   Fields 1 and 2 are untouched. **This was the big one: 683 -> 355 draws.**
2. **Chunked culling** (`OvalEnvironment`, `CHUNK_*`): a MultiMesh is culled as one box, so a
   layer that spans the whole surround was drawn in full whenever any of it was on screen. Each
   layer is now cut into 70 m grid cells (wider for sparse meshes) that cull on their own. It
   saves primitives and shadow work (-5% in the bench), not draws (+2).
3. **Distance cut for knee-high clutter** (`SMALL_PROP_RANGE`, 130 m): tussocks, flower beds,
   rocks and logs stop drawing past it.

Fixed-lens bench (`field_capture.tscn --views=...`, 7 lenses: three FULL_SIDE, four chase-height;
`FIELD_BENCH` lines), regional after the ground fill: **373 draws, 220k primitives**, against
683 / 373k before the pass. Park, unchanged assets: ~620 / 330k in the same bench, so Field 3
is now the lightest of the three in draws. GPU ms was too noisy (8-25 on every ground, other
programs share the card) to quote.

FULL_SIDE GPU was 6.9 ms (regional), 7.4 (park), 8.0 (bush); CHASE 5.9-15 ms on all
three with no pattern, so no claim there. Field 3's data: 33 layout meshes / 141 surfaces
(each a MultiMesh draw per pass, shadows included), 95k triangles instanced, the advertising
run 15k (one mesh), the ground 2k; 520 layout objects, 254 of them perimeter-fence bays
(`Far*`, no shadow) and 24 cars. Nothing was profiled on a GPU weaker than that one.

## Field 4, the small stadium (2026-12-23, environment only)

Reference: Blacktown AFL International Sports Stadium (yellow, navy and charcoal). Built by
`build_small_stadium_oval.py` with `grandstand_kit.py` (stand, roof, clubhouse, picket fence,
modern scoreboard) on top of `stand_kit.py`.

- **One grandstand, on the north half** (the broadcast camera is south), against the fence on
  the `STAND_OFF` 3.2 m ring: 13 bays and 4 aisles, 87.6 m long, about 1,660 blue seats in 12
  rows, centred on 90 degrees. The middle is roofed (charcoal cantilever, yellow fascia, white
  lattice truss, glazed upper level, skylight strips); the two wings are open. A race (tunnel,
  covered, with a paved path and a fence gate) runs from the turf into the centre bay. A
  walkway runs along the top with the coaches' box, and a camera deck sits on the roof
  (`StandMedia`). Stairs between bays, end cheeks, a bay-flare (`gk.flare`) so the curved stand
  has no gaps between wedges.
- **Clubhouse** (two-storey, glass ground floor, yellow end panel) west of the stand, then the
  canteen, toilets and a modern scoreboard on the east side.
- **South: an open grass hill** (heightfield, 6.5 m at its crest, mown in contour bands, a
  worn path) with three of the user's own benches (`assets/blender/bench/bench.blend`, imported
  as `Prop_UserBench`, textures packed) standing upright with a level seat, plus the usual trees. It starts
  6 m past the fence and is low on purpose: the broadcast lens sits on the south side, 20 m up.
- **Big gums** (2026-12-23, `gk.big_gum`, `Prop_GumGreatA/B/C`): 24-36 m river red / ghost gums, a
  crown of nine behind the stand (the broadcast lens sees them as the skyline), a dozen at the
  goal ends, four on the road, eight behind the hill and a ring of 14 `Far*` on the horizon.
  South ones stand at z > 104 or |x| > 112 so `clear_broadcast_side` never strips them.
  About 8 more draws and 15k triangles per view than before.
- **Sky and greens** (2026-12-23, all grounds for the sky, Field 4 for the grass): the match
  sky in `materials/broadcast_environment.tres` is a vivid blue (top `0.05,0.31,0.93`), fog
  matched to the horizon, ambient 0.64; `SkyClouds` (set by `OvalEnvironment.sky_clouds`) adds 16 faceted
  low-poly clouds in one unshaded mesh. Field 4's turf, hill and mown greens were pushed to
  saturated, lush values in `build_small_stadium_oval.py`.
- Four 26 m floodlight towers, picket fence with gates (E, W, S, the interchange two and the
  race), road, car park and gate paths as Field 3, 28 avenue oaks, 110 belt/hill/far trees.
- Rebuild: `blender -b --python assets/blender/scripts/build_small_stadium_oval.py`, then
  `godot --headless --path . --import`. Working `.blend` goes to `../ar2_blend/`.
- Cost, fixed-lens bench (`FIELD_BENCH`, draws / prims): overview 494 / 264k, stand front
  155 / 116k, from the east 255 / 184k, hill 174 / 116k. Live FULL_SIDE 193 / 307k, CHASE 176 /
  239k: under Field 3's 431 / 621 because the stand and fence are merged to flat-colour
  surfaces (`stand_kit.merge_flat_meshes`, now shared by both build scripts).
- **Career:** State and Country are played here (`CareerSeason.LEAGUES`, field 3; Academy and
  Seniors stay on Field 3). `CharacterBackdrop.dress_field` 4 dresses it for the Edit Player screen and
  the retirement reel. **Not done:** no spectators.

## B-roll and showcase footage

`scripts/dev/field_broll.gd` (`scenes/dev/field_broll.tscn`) flies a free camera through scripted
shots (crane, orbits, slow and fast pans, dollies, low and high lenses, telephoto follows of
the ball) over a live AI-v-AI match, per ground (`_clips_for`: Field 3 and Field 4 lists). The
match runs in CHASE mode so `clear_broadcast_side` never strips the south. Record, then encode:

```
Godot_console.exe --path . --write-movie <frames>/f.png --fixed-fps 30 res://scenes/dev/field_broll.tscn -- field=state|regional out=<frames>
python tools/encode_field_broll.py <frames_root> <out_dir>
```

`preview=1` writes three stills per clip (aim a lens in a minute, not a 20-minute recording) and
`only=06,10` re-takes named clips. `--resolution` is ignored by the movie writer: for 1080p put
a temporary `override.cfg` (`[display]` `window/size/window_width_override=1920`, `..._height_...=1080`)
in the project root and delete it afterwards. Recording runs about 3 frames a second at 1080p.
The ground plane ends ~500 m out; the tool adds a huge plane under it and matches the fog to the sky so a
high lens does not show the edge (a faint hairline can remain in the highest frames).

## Captures

`docs/media/field4/`: overview, stand front, the roof from the east, a FULL_SIDE frame, a chase
frame, the hill and the clubhouse.


`docs/media/field3/`: `full_side_*.jpg` are the real FULL_SIDE broadcast lens (centre,
ball on the north wing, ball on the south wing, ball beside the scoreboard),
`chase_third_person.jpg` the third-person lens, `overview_high.jpg` a fixed high lens.
Regenerate: `field_capture.tscn -- --mode=side|chase --seed=N --shots=8,20 --nohud`
(`--teleport=x,z` drops the ball; `--views=...` places a fixed lens).

## Player stills for a detector dataset

`scripts/dev/player_photos.gd` (`scenes/dev/player_photos.tscn`, 2026-12-24) flies a free camera over a live
AI-v-AI match and saves 1920x1080 JPGs of players: solo, pairs, packs, close, far, high, low, front, side, back.
`field=park|bush|regional|state kit=0..7 count=N only=solo_close,solo_mid seed=N out=...`, run windowed with
`--resolution 1920x1080` and the scene as a positional argument. `kit` picks the home guernsey (the away side
takes the contrasting preset). `manifest.json` in `out` lists the ground, kit, shot kind and how many players
stand at least 28 px tall in frame. Those counts are the tool's own bone projection, not annotations.
`only=full_one,full_two_three,full_four_five` takes full-frame shots with a held number of players to annotate
(1, 2-3 or 4-5, cropped ones counted, no umpire in frame); the manifest's `annotatable_players` is that count.
`only=bcrop` shoots the high south broadcast lens, then crops the frame to a 16:9 window (960-1344 px wide, native pixels) holding exactly 1-5 whole players and no umpire; `annotatable_players` is that count.
