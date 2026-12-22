"""Field 3, the regional oval (tier 3 of the ground ladder: park, bush, REGIONAL,
then bigger; docs/FIELD_TIERS.md). Builds the ground, the boundary advertising
run and the venue layout, and exports three glbs to assets/imported/:

  regional_ground.glb   mown surround, striped turf out to the fence, concourse,
                        paths, the road and car park
  regional_fence.glb    the boundary run: advertising boards on posts, gapped for
                        the interchange gates and the three ground gates
  regional_layout.glb   stands, roofs, clubhouse, brick scoreboard, interchange
                        shelters and gates, light towers, goal umpire stands, flags,
                        the outer fence, cars and the tree belt

    blender -b --python assets/blender/scripts/build_regional_oval.py

Needs park_props.blend (build_park_props.py) for the trees, shelters and bins. The
working .blend is written to ../ar2_blend/regional_oval.blend beside the repo (or
$AR2_BLEND_OUT): a .blend under res:// breaks Godot's headless import, and the script
is the source of truth anyway, so the .blend is a convenience for looking at it.

The playing surface and the boundary are Field's and Tuning's: this script only
dresses around them, in the same fence ellipse as the other two ovals (91.5 x 76.5,
field_kit.FENCE_A/FENCE_B). Placement is deterministic (seeded). A later pass gets
its own RNG, like the other layouts, so the trees stay put.

Layout (Blender +Y is north = Godot -Z; the FULL_SIDE broadcast camera is on the
SOUTH wing, 90 m off the centreline, so the stands, clubhouse and scoreboard go on
the north and the broadcast side stays open, like the other two grounds):
- north wing: a 67 m tiered stand (roofed in the middle), the interchange shelters
  and gates in front of it, a canteen and toilet block, the brick scoreboard to the
  north-east and the clubhouse to the north-west;
- two small unroofed flank stands (2.75 m high) on the north half, at the half-forward
  flanks; none on the south wing, where the broadcast lens would be above them;
- four floodlight towers, four goal umpire stands, flags, an outer fence with three
  gates, a car park west of the west gate and a tree belt outside everything.
"""

import math
import os
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import field_kit as kit  # noqa: E402
import stand_kit as sk  # noqa: E402

OUT_DIR = os.environ.get("AR2_BLEND_OUT") or os.path.join(os.path.dirname(kit.REPO_DIR), "ar2_blend")
os.makedirs(OUT_DIR, exist_ok=True)
BLEND = os.path.join(OUT_DIR, "regional_oval.blend")

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.wm.save_as_mainfile(filepath=BLEND)   # so library links save relative
P = sk.palette()

# A switch for judging a look: lets a capture say what the flank stands cost or cleared.
FLANK_STANDS = os.environ.get("AR2_FLANK_STANDS", "1") != "0"


def polar_rect(centre, yaw, x0, x1, y0, y1):
    """A rectangle's four corners, local (x0..x1, y0..y1) turned by yaw about centre."""
    c, s = math.cos(yaw), math.sin(yaw)
    return [(centre[0] + c * x - s * y, centre[1] + s * x + c * y) for x, y in ((x0, y0), (x1, y0), (x1, y1), (x0, y1))]


def to_world(origin, yaw, x, y):
    c, s = math.cos(yaw), math.sin(yaw)
    return Vector((origin[0] + c * x - s * y, origin[1] + s * x + c * y))


# ── Ground ───────────────────────────────────────────────────────────
GRASS = kit.material("RegGrass", "#6A983B")
MOWN = kit.material("RegMown", "#7DAB47")
TURF_LIGHT = kit.material("RegTurfLight", "#74A83F")
TURF_DARK = kit.material("RegTurfDark", "#629838")
TUFT_DARK = kit.material("RegTuftDark", "#5E8C34")
TUFT_LIGHT = kit.material("RegTuftLight", "#86B24A")
GRAVEL = kit.material("RegGravel", "#C9B78A")
GRAVEL_EDGE = kit.material("RegGravelEdge", "#A8956A")
LINE = kit.material("RegBayLine", "#EEEAE0")

ground = kit.collection("Ground")

g = kit.MeshBuilder()
g.ngon([(-600, -600), (600, -600), (600, 600), (-600, 600)], -0.06, GRASS)
ground.objects.link(bpy.data.objects.new("Grass_Outer", g.build("Reg_GrassOuter")))

# A mown surround out past the outer fence.
m = kit.MeshBuilder()
m.ngon([tuple(kit.ellipse_point(46.0, math.tau * i / 160)) for i in range(160)], -0.05, MOWN)
ground.objects.link(bpy.data.objects.new("Grass_Mown", m.build("Reg_GrassMown")))

# Striped turf right out to the fence, 9 m bands (turf.gdshader's stripe_width),
# kept as built: the environment scene sets turf_stripes, a regional ground is mown
# in bands. Each band is the ellipse clipped between two x lines, which is convex.
TURF_A, TURF_B = kit.FENCE_A + 0.4, kit.FENCE_B + 0.4
t = kit.MeshBuilder()
band = 9.0
edges = [-TURF_A]
k = math.floor(-TURF_A / band - 0.5) + 1
while (k - 0.5) * band < TURF_A:
    e = (k - 0.5) * band
    if e > -TURF_A:
        edges.append(e)
    k += 1
edges.append(TURF_A)
for i, (xa, xb) in enumerate(zip(edges, edges[1:])):
    xs = [xa + (xb - xa) * s / 6.0 for s in range(7)]
    top = [(x, TURF_B * math.sqrt(max(0.0, 1.0 - (x / TURF_A) ** 2))) for x in xs]
    pts = top + [(x, -y) for x, y in reversed(top)]
    clean = []
    for p in pts:
        if not clean or abs(p[0] - clean[-1][0]) > 1e-4 or abs(p[1] - clean[-1][1]) > 1e-4:
            clean.append(p)
    if len(clean) >= 3:
        t.ngon(clean, 0.0, TURF_LIGHT if i % 2 == 0 else TURF_DARK)
ground.objects.link(bpy.data.objects.new("Turf_Oval", t.build("Reg_Turf")))

# Paths: the concourse in front of the stand, and a gravel path out of each gate.
RING7 = sk.Ring(7.0)
PATH_SPINES = [
    kit.catmull_rom([(93, 0), (130, 0), (180, 3), (260, 0), (340, -4)]),                    # east gate out
    kit.catmull_rom([(0, -77.5), (0, -130), (-2, -190), (3, -260), (0, -340)]),             # south gate out
    kit.catmull_rom([(-92.5, 0), (-118, 0), (-140, 0)]),                                     # west gate to the road
]
p = kit.MeshBuilder()
for spine in PATH_SPINES:
    p.ribbon(spine, 4.6, -0.04, GRAVEL_EDGE)
    p.ribbon(spine, 4.0, -0.03, GRAVEL)
concourse = [RING7.at_theta(a)[0] for a in range(36, 146, 2)]
p.ribbon(concourse, 3.4, -0.04, P["CONC_DARK"])
p.ribbon(concourse, 3.0, -0.03, P["CONC"])
ground.objects.link(bpy.data.objects.new("Paths", p.build("Reg_Paths")))

# The road in from the west and the car park beside it.
ROAD = kit.catmull_rom([(-340, 3), (-250, 2), (-190, 0), (-141, 0)])
road = kit.MeshBuilder()
road.ribbon(ROAD, 7.0, -0.04, P["ASPHALT"])
CAR_X0, CAR_X1, CAR_Y0, CAR_Y1 = -192.0, -142.0, 3.5, 22.5
road.ngon([(CAR_X0, CAR_Y0), (CAR_X1, CAR_Y0), (CAR_X1, CAR_Y1), (CAR_X0, CAR_Y1)], -0.04, P["ASPHALT"])
BAY_W = 2.6
bays = int((CAR_X1 - CAR_X0 - 2.0) / BAY_W)
bay_x0 = CAR_X0 + 1.0
for row_y0, row_y1 in ((5.5, 10.5), (15.5, 20.5)):
    for i in range(bays + 1):
        x = bay_x0 + i * BAY_W
        road.ngon([(x - 0.05, row_y0), (x + 0.05, row_y0), (x + 0.05, row_y1), (x - 0.05, row_y1)], -0.03, LINE)
ground.objects.link(bpy.data.objects.new("Carpark", road.build("Reg_Road")))

# Tufts (irregular darker/lighter patches) so the surround isn't one flat fill
# from the high camera, away from the paths.
scatter = kit.Scatter(33, PATH_SPINES + [ROAD])
tufts = kit.MeshBuilder()
placed = 0
while placed < 220:
    r = scatter.rng.uniform(44.0, 150.0)
    c = kit.ellipse_point(r, scatter.rng.uniform(0.0, math.tau))
    size = scatter.rng.uniform(1.5, 4.0)
    if not scatter.clear_of_paths(c, 4.0 + size) or (CAR_X0 - 6 < c.x < CAR_X1 + 6 and CAR_Y0 - 6 < c.y < CAR_Y1 + 6):
        continue
    corners = []
    for s in range(6):
        ang = math.tau * s / 6 + scatter.rng.uniform(-0.3, 0.3)
        rad = size * scatter.rng.uniform(0.55, 1.0)
        corners.append((c.x + math.cos(ang) * rad, c.y + math.sin(ang) * rad))
    tufts.ngon(corners, -0.045, TUFT_DARK if scatter.rng.random() < 0.65 else TUFT_LIGHT)
    placed += 1
ground.objects.link(bpy.data.objects.new("Grass_Patches", tufts.build("Reg_Tufts")))

# ── The boundary run: advertising boards on posts ────────────────────
# At the fence ellipse (9 m behind the boundary line), 0.9 m of board and a white cap.
# Gaps: the west and east ground gates, the south service gate and the two interchange
# gates in front of the north stand.
RING0 = sk.Ring(0.0)
GATE_DEG = {"E": 0.0, "W": 180.0, "S": 270.0, "IW": 100.0, "IE": 80.0}
GATE_HALF = 2.0     # the gate prop's posts stand 2 m either side of its centre
gates = sorted(RING0.s_at_theta(d) for d in GATE_DEG.values())
# The run is laid in arcs from one gate's edge to the next, so every opening is exact.
ARCS = []
for gi, gs in enumerate(gates):
    nxt = gates[(gi + 1) % len(gates)] + (RING0.length if gi + 1 == len(gates) else 0.0)
    ARCS.append((gs + GATE_HALF, nxt - GATE_HALF))


AD = {
    "NAVY": kit.material("AdNavy", "#1F2C44"), "RED": kit.material("AdRed", "#B32A27"),
    "WHITE": kit.material("AdWhite", "#EEEAE0"), "YELLOW": kit.material("AdYellow", "#E2B52E"),
    "GREEN": kit.material("AdGreen", "#2E6B3C"), "BLUE": kit.material("AdBlue", "#2B5FA8"),
    "BLACK": kit.material("AdBlack", "#1B1C1E"), "ORANGE": kit.material("AdOrange", "#D9692A"),
}
# (board, band, logo shape, logo colour): fictional sponsors in colour blocks.
AD_STYLES = [
    ("NAVY", "YELLOW", "disc", "WHITE"), ("RED", "WHITE", "bar", "YELLOW"), ("WHITE", "GREEN", "disc", "GREEN"),
    ("YELLOW", "BLACK", "bar", "BLACK"), ("BLUE", "WHITE", "disc", "ORANGE"), ("GREEN", "WHITE", "disc", "YELLOW"),
    ("ORANGE", "NAVY", "bar", "WHITE"), ("BLACK", "RED", "disc", "WHITE"),
]
fence_col = kit.collection("Fence")
f = kit.MeshBuilder()
SPACING = 3.0
panels = 0
for a0, a1 in ARCS:
    n = max(1, round((a1 - a0) / SPACING))
    step = (a1 - a0) / n
    for i in range(n + 1):
        pa = RING0.at(a0 + i * step)[0]
        f.box((pa.x, pa.y, 0.6), (0.14, 0.14, 1.2), P["GALV_DARK"])
    for i in range(n):
        pa = RING0.at(a0 + i * step)[0]
        pb = RING0.at(a0 + (i + 1) * step)[0]
        pm, _, nrm, face_yaw = RING0.at(a0 + (i + 0.5) * step)
        yaw = math.atan2(pb.y - pa.y, pb.x - pa.x)
        length = (pb - pa).length
        board, band_c, logo, logo_c = AD_STYLES[(panels * 3 + panels // 8) % len(AD_STYLES)]
        f.box((pm.x, pm.y, 0.58), (length - 0.08, 0.07, 0.9), AD[board], rot=(0, 0, yaw))
        f.box((pm.x, pm.y, 1.08), (length, 0.1, 0.07), P["WHITE"], rot=(0, 0, yaw))
        f.box((pm.x, pm.y, 0.08), (length - 0.04, 0.09, 0.14), P["STEEL_DARK"], rot=(0, 0, yaw))
        face = pm + nrm * 0.045
        f.box((face.x, face.y, 0.38), (length - 0.5, 0.02, 0.14), AD[band_c], rot=(0, 0, yaw))
        if logo == "disc":
            f.cylinder((face.x, face.y, 0.74), 0.012, 0.25, 0.25, AD[logo_c], segments=10,
                       tilt=(math.pi / 2, 0, face_yaw))
        else:
            f.box((face.x, face.y, 0.74), (length * 0.45, 0.02, 0.2), AD[logo_c], rot=(0, 0, yaw))
        panels += 1
fence_col.objects.link(bpy.data.objects.new("Fence", f.build("Reg_AdRun")))
print("advertising run: %d panels over %.0f m" % (panels, RING0.length))

# ── Layout ───────────────────────────────────────────────────────────
layout = kit.collection("Layout")

lib = kit.link_meshes(kit.PROPS_BLEND, [
    "Prop_OakA", "Prop_OakB", "Prop_OakSpread", "Prop_OakDarkA", "Prop_Gum", "Prop_PlayerShelter",
    "Prop_Bin", "Prop_Bubbler", "Prop_ParkBench", "Prop_PicnicTable", "Prop_BikeRack",
    "Prop_BushGreen", "Prop_BushDark", "Prop_FlowerPatch", "Prop_ShrubTall",
])

meshes = {
    "bay": sk.stand_bay("Prop_StandBay", P),
    "stair": sk.stand_stair("Prop_StandStair", P),
    "roof_bay": sk.stand_roof("Prop_StandRoofBay", P),
    "roof_stair": sk.stand_roof("Prop_StandRoofStair", P, width=2.4),
    "cheek": sk.stand_cheek("Prop_StandCheek", P),
}
clubhouse = sk.clubhouse("Prop_ClubhouseRegional", P)
scoreboard = sk.brick_scoreboard("Prop_BrickScoreboard", P)
canteen = sk.amenities("Prop_Canteen", P, with_hatch=True)
toilets = sk.amenities("Prop_ToiletBlock", P, w=7.0, d=3.8)
tower = sk.light_tower("Prop_LightTower", P)
umpire_stand = sk.goal_umpire_stand("Prop_GoalUmpireStand", P)
gate = sk.interchange_gate("Prop_InterchangeGate", P)
flag = sk.flagpole("Prop_Flagpole", P)
fence_bay = sk.perimeter_fence_bay("Prop_PerimeterFence", P)
cars = [sk.car("Prop_CarWhite", P, "#E6E6E2"), sk.car("Prop_CarSilver", P, "#9DA3A7"),
        sk.car("Prop_CarRed", P, "#9E2B26"), sk.car("Prop_CarBlue", P, "#2D4F82"),
        sk.car("Prop_CarGrey", P, "#4E5256")]

sc = kit.Scatter(2027, PATH_SPINES + [ROAD])

# North stand: 2 unroofed bays, a stair, three roofed bays, a stair, three roofed
# bays, a stair and two more unroofed. 67.2 m at the 9 m ring.
RING9 = sk.Ring(9.0)
north_items = ([("bay", 0)] * 2 + [("stair", 0)] + [("bay", 1)] * 3 + [("stair", 1)] + [("bay", 1)] * 3
               + [("stair", 0)] + [("bay", 0)] * 2)
north = sk.place_block(layout, RING9, 90.0, north_items, meshes, "NorthStand")
# Keep trees and props off it: reserve along the whole front.
for off in (9.0, 13.0):
    ring = sk.Ring(off)
    s = north["start"]
    while s < north["end"]:
        sc.reserve(ring.at(s)[0], 5.0)
        s += 5.0

if FLANK_STANDS:
    # Two small unroofed stands at the half-forward flanks on the NORTH half. Not the
    # south: from the FULL_SIDE lens (20 m up, 6 m behind a rail 90 m off the
    # centreline) a south-wing stand sits under the camera and fills the bottom corner
    # of the frame whenever the ball is on that wing (seen in a capture, 2026-12-22,
    # when the first version had them there). AR2_FLANK_STANDS=0 leaves them out.
    RING11 = sk.Ring(11.0)
    for tag, deg in (("NorthWest", 158.0), ("NorthEast", 22.0)):
        sk.place_block(layout, RING11, deg, [("bay", 0)] * 2 + [("stair", 0)] + [("bay", 0)] * 2, meshes, tag)

# Interchange shelters and gates, in front of the stand.
RING45 = sk.Ring(4.5)
for tag, deg in (("W", 99.7), ("E", 80.3)):
    pos, _, _, yaw = RING45.at_theta(deg)
    kit.place(layout, "InterchangeShelter" + tag, lib["Prop_PlayerShelter"], pos, yaw)
    sc.reserve(pos, 4.0)
for tag, deg in (("W", GATE_DEG["IW"]), ("E", GATE_DEG["IE"])):
    pos, _, _, yaw = RING0.at_theta(deg)
    kit.place(layout, "InterchangeGate" + tag, gate, pos, yaw)
# The ground's three gates get the same posts; the leaf swings open to the ground.
for tag, deg in (("E", GATE_DEG["E"]), ("W", GATE_DEG["W"]), ("S", GATE_DEG["S"])):
    pos, _, _, yaw = RING0.at_theta(deg)
    kit.place(layout, "GroundGate" + tag, gate, pos, yaw)

# The scoreboard, north-east, named "Scoreboard" so FieldScoreboard lands on it.
sb_pos, _, _, sb_yaw = sk.Ring(12.0).at_theta(51.0)
kit.place(layout, "Scoreboard", scoreboard, sb_pos, sb_yaw)
sc.reserve(sb_pos, 7.0)

# The clubhouse, north-west.
club_pos, _, _, club_yaw = sk.Ring(14.5).at_theta(131.0)
kit.place(layout, "Clubhouse", clubhouse, club_pos, club_yaw)
sc.reserve(club_pos, 17.0)
CLUB_FRONT = 11.8
for n, x in enumerate((-4.5, 0.0, 4.5)):
    q = to_world(club_pos, club_yaw, x, -CLUB_FRONT)
    kit.place(layout, "Flagpole%d" % n, flag, q, club_yaw + math.radians(90.0 + 25.0 * (n - 1)))
    sc.reserve(q, 1.0)
for x, kind in ((-14.5, "Prop_BushGreen"), (14.5, "Prop_BushDark"), (-10.0, "Prop_FlowerPatch"), (10.0, "Prop_FlowerPatch")):
    q = to_world(club_pos, club_yaw, x, -9.4)
    kit.place(layout, "ClubGarden_%d" % int(x), lib[kind], q, 0.0, 1.0)
for kind, x in (("Prop_PicnicTable", 17.0), ("Prop_PicnicTable", 20.0)):
    q = to_world(club_pos, club_yaw, x, -6.5)
    kit.place(layout, "ClubTable_%d" % int(x), lib[kind], q, club_yaw + 0.3)

# The canteen and toilet block either side of the stand.
for tag, mesh, deg, ring_off in (("Canteen", canteen, 66.0, 14.0), ("ToiletBlock", toilets, 115.0, 14.0)):
    pos, _, _, yaw = sk.Ring(ring_off).at_theta(deg)
    kit.place(layout, tag, mesh, pos, yaw)
    sc.reserve(pos, 6.0)

# Bins, a bubbler and benches along the concourse.
for n, deg in enumerate((57.0, 74.0, 106.0, 122.0)):
    pos, _, _, yaw = RING7.at_theta(deg)
    kit.place(layout, "ConcourseBin%d" % n, lib["Prop_Bin"], pos, yaw)
for n, deg in enumerate((47.0, 135.0)):
    pos, _, _, yaw = RING7.at_theta(deg)
    kit.place(layout, "ConcourseBench%d" % n, lib["Prop_ParkBench"], pos, yaw)
pos, _, _, yaw = RING7.at_theta(68.0)
kit.place(layout, "ConcourseBubbler", lib["Prop_Bubbler"], pos, yaw)

# Four floodlight towers at the corners, named Far* so they cast no shadow (a 22 m
# pole's shadow is a long thin line across the ground). None behind the goals: from a
# chase camera at the end they would stand in the posts' background.
for n, deg in enumerate((32.0, 148.0, 212.0, 328.0)):
    pos, _, _, yaw = sk.Ring(17.0).at_theta(deg)
    kit.place(layout, "FarLightTower%d" % n, tower, pos, yaw)
    sc.reserve(pos, 3.0)

# Goal umpire stands behind each goal, off the post line (posts +-3.2, behinds +-9.6).
RING_IN = sk.Ring(-4.0)
for tag, deg in (("EN", 8.9), ("ES", -8.9), ("WN", 171.1), ("WS", 188.9)):
    pos, _, _, yaw = RING_IN.at_theta(deg)
    kit.place(layout, "GoalUmpireStand" + tag, umpire_stand, pos, yaw)

# The outer fence: 3 m bays at the 40 m ring, gapped at the east, south and west gates.
RING40 = sk.Ring(40.0)
nb = round(RING40.length / 3.0)
bay_step = RING40.length / nb
gate40 = [RING40.s_at_theta(d) for d in (0.0, 180.0, 270.0)]
fence_n = 0
for i in range(nb):
    s = (i + 0.5) * bay_step
    if any(min(abs(s - g_), RING40.length - abs(s - g_)) < 4.0 for g_ in gate40):
        continue
    pos = RING40.at(s)[0]
    kit.place(layout, "FarPerimeterFence%03d" % fence_n, fence_bay, pos, RING40.tangent_yaw(s))
    fence_n += 1

# Cars: about two thirds of the car park's bays.
car_rng = kit.random.Random(61)
n_cars = 0
for row_y, nose in ((8.0, math.pi), (18.0, 0.0)):
    for i in range(bays):
        if car_rng.random() < 0.62:
            x = bay_x0 + (i + 0.5) * BAY_W
            kit.place(layout, "Car%02d" % n_cars, car_rng.choice(cars), (x, row_y + car_rng.uniform(-0.25, 0.25)),
                      nose + car_rng.uniform(-0.04, 0.04))
            n_cars += 1
sc.reserve(((CAR_X0 + CAR_X1) * 0.5, (CAR_Y0 + CAR_Y1) * 0.5), 32.0)
kit.place(layout, "CarparkBikeRack", lib["Prop_BikeRack"], (-139.0, 7.0), math.radians(90.0))

# Trees. Three bands: a few inside the fence round the ends, a belt just outside it
# and a far band named Far* (no shadow). Oaks and gums only, no undergrowth: a
# regional ground is mown to the fence.
TREE_KINDS = [("Prop_OakA", 0.28), ("Prop_OakB", 0.28), ("Prop_OakSpread", 0.16), ("Prop_OakDarkA", 0.1),
              ("Prop_Gum", 0.18)]
tree_rng = kit.random.Random(5051)


def scatter_trees(prefix, count, lo, hi, tries, radius_scale=1.0):
    n = 0
    for _ in range(tries):
        if n >= count:
            break
        kind = kit.pick(tree_rng, TREE_KINDS)
        pos = kit.ellipse_point(tree_rng.uniform(lo, hi), tree_rng.uniform(0.0, math.tau))
        radius = (3.4 if kind == "Prop_Gum" else 4.6) * radius_scale
        if sc.try_place(pos, radius, 7.0):
            scale = tree_rng.uniform(0.95, 1.25) if kind != "Prop_Gum" else tree_rng.uniform(0.9, 1.15)
            kit.place(layout, "%s%s_%03d" % (prefix, kind.replace("Prop_", ""), n), lib[kind], pos,
                      tree_rng.uniform(0, math.tau), scale)
            n += 1
    return n


inside = scatter_trees("", 16, 20.0, 36.0, 4000)
belt = scatter_trees("", 84, 44.0, 70.0, 12000)
far = scatter_trees("Far", 70, 72.0, 140.0, 9000)
print("trees: %d inside, %d belt, %d far; %d perimeter bays; %d cars" % (inside, belt, far, fence_n, n_cars))
print("layout objects:", len(layout.objects))

bpy.ops.wm.save_mainfile()
kit.export_glb(list(ground.objects), "regional_ground.glb")
kit.export_glb(list(fence_col.objects), "regional_fence.glb")
kit.export_glb(list(layout.objects), "regional_layout.glb")
