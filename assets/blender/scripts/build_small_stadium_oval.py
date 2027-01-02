"""Field 4, the small stadium (tier 4 of the ground ladder: park, bush, regional,
SMALL STADIUM, then bigger; docs/FIELD_TIERS.md). Modelled on the Blacktown International
Sports Stadium (the user's reference photos, 2026-12-23): one big grandstand with a
cantilever roof over its middle, a clubhouse at one end of it, a white picket fence all
round, and the opposite side left open with a grassy hill to sit on. Builds the ground, the
fence and the layout and exports three glbs to assets/imported/:

  small_stadium_ground.glb   mown surround, striped turf, concourse and paths, the hill and
                            its path, the road and car park
  small_stadium_fence.glb    the white picket fence, gapped for the gates and the player's race
  small_stadium_layout.glb   the grandstand (roofed in the middle, unroofed wings), the
                            race, the coaches' box and camera deck, the clubhouse, the
                            scoreboard, amenities, interchange shelters and gates, light
                            towers, goal umpire stands, the user's bench on the hill,
                            trees and the rest

    blender -b --python assets/blender/scripts/build_small_stadium_oval.py

Needs park_props.blend (trees, shelters, bins) and assets/blender/bench/bench.blend (the
user's own bench, appended and joined into one mesh with its two textures packed). The
working .blend is written to ../ar2_blend/small_stadium_oval.blend (or $AR2_BLEND_OUT): a
.blend under res:// that Godot sees breaks headless import (assets/blender is .gdignored,
the working file just doesn't live in it).

Layout (Blender +Y is north = Godot -Z; the FULL_SIDE broadcast camera is on the SOUTH
wing, 90 m off the centreline, 20 m up): everything tall goes on the north half, as on Field
3, so the grandstand, clubhouse and scoreboard are behind the play from the broadcast lens.
The south wing is the open side: a low grassy hill with three benches and a few trees. The
hill rises no higher than 4.4 m and starts 6 m past the fence, so it stays under the lens
(the broadcast camera drops props over 3 m in the corridor on that side anyway:
OvalEnvironment.clear_broadcast_side, which spares terrain and benches).

The playing surface, boundary and goals are Field's and Tuning's: this script only dresses
around them, in the same fence ellipse as every oval (91.5 x 76.5, field_kit.FENCE_A/B).
"""

import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import field_kit as kit  # noqa: E402
import stand_kit as sk  # noqa: E402
import grandstand_kit as gk  # noqa: E402

OUT_DIR = os.environ.get("AR2_BLEND_OUT") or os.path.join(os.path.dirname(kit.REPO_DIR), "ar2_blend")
os.makedirs(OUT_DIR, exist_ok=True)
BLEND = os.path.join(OUT_DIR, "small_stadium_oval.blend")
BENCH_BLEND = os.path.join(kit.BLENDER_DIR, "bench", "bench.blend")

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.wm.save_as_mainfile(filepath=BLEND)   # so library links save relative
P = gk.palette()

STAND_OFF = 3.2          # the stand's front edge, metres past the fence ("up against the fence")


def to_world(origin, yaw, x, y):
    c, s = math.cos(yaw), math.sin(yaw)
    return Vector((origin[0] + c * x - s * y, origin[1] + s * x + c * y))


# ── The hill ─────────────────────────────────────────────────────────
# On the south (open) side. h(theta, offset): a soft dome 4.4 m high, fading to nothing at
# its ends and its back, so it joins the paddock without a wall. theta is the parametric
# angle (deg), offset the metres past the fence.
HILL_H = 6.5
HILL_A0, HILL_A1 = 200.0, 340.0


def _smooth(a, b, x):
    t = max(0.0, min(1.0, (x - a) / (b - a)))
    return t * t * (3.0 - 2.0 * t)


def hill_h(deg, off):
    along = _smooth(HILL_A0, HILL_A0 + 32.0, deg) * (1.0 - _smooth(HILL_A1 - 32.0, HILL_A1, deg))
    across = _smooth(7.0, 32.0, off) * (1.0 - _smooth(50.0, 98.0, off))
    return HILL_H * along * across


def hill_point(deg, off):
    p = kit.ellipse_point(off, math.radians(deg))
    return (p.x, p.y, hill_h(deg, off))


# ── Ground ───────────────────────────────────────────────────────────
GRASS = kit.material("S4Grass", "#58A82F")
MOWN = kit.material("S4Mown", "#6BBA3A")
TURF_LIGHT = kit.material("S4TurfLight", "#66C03A")
TURF_DARK = kit.material("S4TurfDark", "#4FAF2E")
TUFT_DARK = kit.material("S4TuftDark", "#468F28")
TUFT_LIGHT = kit.material("S4TuftLight", "#78C040")
TUFT_ROUGH = kit.material("S4TuftRough", "#5E9F32")
MOTTLE_DRY = kit.material("S4MottleDry", "#6FA83A")
MOTTLE_LUSH = kit.material("S4MottleLush", "#3F9A2E")
HILL_A = kit.material("S4HillA", "#4FAD2F")
HILL_B = kit.material("S4HillB", "#68BC38")
MOWN_PATH = kit.material("S4MownPath", "#86C94C")
GRAVEL = kit.material("S4Gravel", "#C9B78A")
GRAVEL_EDGE = kit.material("S4GravelEdge", "#A8956A")
LINE = kit.material("S4BayLine", "#EEEAE0")

ground = kit.collection("Ground")
g = kit.MeshBuilder()
g.ngon([(-3000, -3000), (3000, -3000), (3000, 3000), (-3000, 3000)], -0.06, GRASS)
ground.objects.link(bpy.data.objects.new("Grass_Outer", g.build("S4_GrassOuter")))
m = kit.MeshBuilder()
m.ngon([tuple(kit.ellipse_point(46.0, math.tau * i / 160)) for i in range(160)], -0.05, MOWN)
ground.objects.link(bpy.data.objects.new("Grass_Mown", m.build("S4_GrassMown")))

# Striped turf out to the fence, 9 m bands, kept as built (turf_stripes in the scene).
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
ground.objects.link(bpy.data.objects.new("Turf_Oval", t.build("S4_Turf")))

# The hill: a faceted heightfield of quads in two greens, polar about the oval.
hb = kit.MeshBuilder()
n_a, n_o = 56, 34
offs = [6.0 + 98.0 * (j / n_o) ** 1.35 for j in range(n_o + 1)]
for i in range(n_a):
    a0 = HILL_A0 + (HILL_A1 - HILL_A0) * i / n_a
    a1 = HILL_A0 + (HILL_A1 - HILL_A0) * (i + 1) / n_a
    for j in range(n_o):
        if hill_h((a0 + a1) * 0.5, (offs[j] + offs[j + 1]) * 0.5) < 0.002 and offs[j] > 30.0 and \
                hill_h((a0 + a1) * 0.5, offs[j]) < 0.002:
            continue
        quad = [hill_point(a0, offs[j]), hill_point(a1, offs[j]), hill_point(a1, offs[j + 1]), hill_point(a0, offs[j + 1])]
        # Mown in bands that follow the contours (every 5.5 m of offset), so the slope reads
        # as a slope; a per-quad shade made it a chequerboard.
        band_k = int(((offs[j] + offs[j + 1]) * 0.5) / 5.5)
        hb.poly(quad, HILL_A if band_k % 2 == 0 else HILL_B, (0, 0, 1))
ground.objects.link(bpy.data.objects.new("Hill", hb.build("S4_Hill")))

# Paths: out of the east and west gates, the apron in front of the stand, the player's race
# path from the boundary to the tunnel mouth, and a mown path up the hill.
RING_APRON = sk.Ring(1.6)
PATH_SPINES = [
    kit.catmull_rom([(93, 0), (130, 0), (180, 3), (260, 0), (340, -4)]),                    # east gate out
    kit.catmull_rom([(-92.5, 0), (-118, 0), (-140, 0)]),                                     # west gate to the road
]
hill_path_pts = [hill_point(270.0 + 16.0 * math.sin(o / 17.0), o) for o in range(3, 76, 3)]
p = kit.MeshBuilder()
for spine in PATH_SPINES:
    p.ribbon(spine, 4.6, -0.04, GRAVEL_EDGE)
    p.ribbon(spine, 4.0, -0.03, GRAVEL)
apron = [RING_APRON.at_theta(a)[0] for a in range(48, 160, 2)]
p.ribbon(apron, 3.0, -0.04, P["CONC_DARK"])
p.ribbon(apron, 2.6, -0.03, P["PAVER"])
# The race path: boundary line is 67.5 m north of the centre, the fence 76.5, the tunnel
# mouth 0.9 m past the fence; the path starts 1 m past the boundary line.
p.ribbon([(0.0, 68.5), (0.0, 77.6)], 3.4, 0.015, P["CONC_DARK"])
p.ribbon([(0.0, 68.5), (0.0, 77.6)], 3.0, 0.02, P["PAVER"])
ground.objects.link(bpy.data.objects.new("Paths", p.build("S4_Paths")))
# The hill path: a ribbon draped over the terrain (own height per point).
hp = kit.MeshBuilder()
for pa, pb in zip(hill_path_pts, hill_path_pts[1:]):
    d = Vector((pb[0] - pa[0], pb[1] - pa[1])).normalized()
    side = Vector((-d.y, d.x)) * 1.0
    q = [(pa[0] + side.x, pa[1] + side.y, pa[2] + 0.04), (pb[0] + side.x, pb[1] + side.y, pb[2] + 0.04),
         (pb[0] - side.x, pb[1] - side.y, pb[2] + 0.04), (pa[0] - side.x, pa[1] - side.y, pa[2] + 0.04)]
    hp.poly(q, MOWN_PATH, (0, 0, 1))
ground.objects.link(bpy.data.objects.new("HillPath", hp.build("S4_HillPath")))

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
ground.objects.link(bpy.data.objects.new("Carpark", road.build("S4_Road")))

# Tufts, mottle and a rough band: breaks up the flat green from the high camera. All one
# mesh and three-to-six materials, so no draw calls to speak of.
scatter = kit.Scatter(44, PATH_SPINES + [ROAD])
fill_rng = kit.random.Random(2312)
tufts = kit.MeshBuilder()


def blob(c, size, sides, z, mat, squash=False):
    corners = []
    for s_ in range(sides):
        ang = math.tau * s_ / sides + fill_rng.uniform(-0.3, 0.3)
        rad = size * fill_rng.uniform(0.55, 1.0)
        corners.append((c.x + math.cos(ang) * rad, c.y + math.sin(ang) * rad * (fill_rng.uniform(0.6, 1.0) if squash else 1.0)))
    tufts.ngon(corners, z, mat)


def in_hill(c):
    """True when `c` is under the hill (the hill hides patches there, so skip them)."""
    deg = math.degrees(math.atan2(c.y / (kit.FENCE_B + 1), c.x / (kit.FENCE_A + 1))) % 360.0
    return HILL_A0 < deg < HILL_A1 and 5.0 < kit.outside_offset(c) < 100.0


placed = 0
while placed < 420:
    r = fill_rng.uniform(6.0, 260.0)
    c = kit.ellipse_point(r, fill_rng.uniform(0.0, math.tau))
    size = min(6.0, fill_rng.uniform(1.5, 4.5) * (1.0 + r / 300.0))
    if in_hill(c) or not scatter.clear_of_paths(c, 4.0 + size) or (CAR_X0 - 6 < c.x < CAR_X1 + 6 and CAR_Y0 - 6 < c.y < CAR_Y1 + 6):
        continue
    if r < 22.0 and 40 < math.degrees(math.atan2(c.y, c.x)) % 360 < 150:
        continue                      # not under the stand and its concourse
    blob(c, size, 7, -0.044, fill_rng.choice((TUFT_DARK, TUFT_LIGHT, TUFT_ROUGH)))
    placed += 1
placed = 0
while placed < 220:
    r = fill_rng.uniform(4.0, 120.0)
    c = kit.ellipse_point(r, fill_rng.uniform(0.0, math.tau))
    if in_hill(c) or not scatter.clear_of_paths(c, 3.0) or (CAR_X0 - 6 < c.x < CAR_X1 + 6 and CAR_Y0 - 6 < c.y < CAR_Y1 + 6):
        continue
    if r < 22.0 and 40 < math.degrees(math.atan2(c.y, c.x)) % 360 < 150:
        continue
    blob(c, fill_rng.uniform(4.0, 11.0) * (1.0 + r / 160.0), 9, -0.046, fill_rng.choice((MOTTLE_DRY, MOTTLE_LUSH, MOTTLE_LUSH)), True)
    placed += 1
rough = kit.MeshBuilder()
for i in range(160):
    a0, a1 = kit.ellipse_point(47.0, math.tau * i / 160), kit.ellipse_point(47.0, math.tau * (i + 1) / 160)
    b0, b1 = kit.ellipse_point(70.0, math.tau * i / 160), kit.ellipse_point(70.0, math.tau * (i + 1) / 160)
    rough.ngon([tuple(a0), tuple(a1), tuple(b1), tuple(b0)], -0.048, TUFT_ROUGH)
ground.objects.link(bpy.data.objects.new("Grass_Rough", rough.build("S4_GrassRough")))
ground.objects.link(bpy.data.objects.new("Grass_Patches", tufts.build("S4_Tufts")))

# ── The picket fence ─────────────────────────────────────────────────
# White pickets on the fence ellipse (9 m behind the boundary line), gapped for the gates:
# east, west and south ground gates, the two interchange gates and the player's race at
# the centre of the stand.
RING0 = sk.Ring(0.0)
GATE_DEG = {"E": 0.0, "W": 180.0, "S": 270.0, "IW": 100.0, "IE": 80.0, "T": 90.0}
GATE_HALF = 2.0
gates = sorted(RING0.s_at_theta(d) for d in GATE_DEG.values())
ARCS = []
for gi, gs in enumerate(gates):
    nxt = gates[(gi + 1) % len(gates)] + (RING0.length if gi + 1 == len(gates) else 0.0)
    ARCS.append((gs + GATE_HALF, nxt - GATE_HALF))
fence_col = kit.collection("Fence")
fence_col.objects.link(bpy.data.objects.new("Fence", gk.picket_ring(P, RING0, ARCS).build("S4_Pickets")))

# ── Layout ───────────────────────────────────────────────────────────
layout = kit.collection("Layout")

lib = kit.link_meshes(kit.PROPS_BLEND, [
    "Prop_OakA", "Prop_OakB", "Prop_OakSpread", "Prop_Gum", "Prop_PlayerShelter",
    "Prop_Bin", "Prop_Bubbler", "Prop_ParkBench", "Prop_PicnicTable", "Prop_BikeRack",
    "Prop_BushGreen", "Prop_BushDark", "Prop_BushYellow", "Prop_FlowerPatch", "Prop_ShrubTall",
    "Prop_Tussock", "Prop_Rock", "Prop_Log",
])


def import_user_bench(name="Prop_UserBench"):
    """The user's own bench (assets/blender/bench/bench.blend, made 2026-09-23): six cubes
    with two textured materials. Appended, joined into one mesh with the origin moved to
    the middle of the seat on the ground, its textures packed so the glb carries them.
    Front faces -Y, as every prop here does."""
    with bpy.data.libraries.load(BENCH_BLEND, link=False) as (src, dst):
        dst.objects = [n for n in src.objects if n.startswith("Cube")]
    main = bmesh.new()
    mats = []
    for o in dst.objects:
        mat = o.material_slots[0].material
        if mat not in mats:
            mats.append(mat)
        tmp = bmesh.new()
        tmp.from_mesh(o.data)
        bmesh.ops.transform(tmp, matrix=Matrix.Translation((-0.9, 0.0, 0.0)) @ o.matrix_basis, verts=tmp.verts)
        for f in tmp.faces:
            f.material_index = mats.index(mat)
        scratch = bpy.data.meshes.new("scratch")
        tmp.to_mesh(scratch)
        tmp.free()
        main.from_mesh(scratch)
        bpy.data.meshes.remove(scratch)
    me = bpy.data.meshes.new(name)
    main.to_mesh(me)
    main.free()
    for mat in mats:
        me.materials.append(mat)
    for p_ in me.polygons:
        p_.use_smooth = False
    bench_dir = os.path.dirname(BENCH_BLEND)
    for img in bpy.data.images:
        if img.source == "FILE" and img.filepath:
            img.filepath = os.path.join(bench_dir, os.path.basename(img.filepath))
            img.reload()
            img.pack()
    return me


user_bench = import_user_bench()

meshes = {
    "bay": gk.gs_bay("Prop_GsBay", P),
    "tunnel": gk.gs_bay("Prop_GsBayRace", P, tunnel=True),
    "stair": gk.gs_stair("Prop_GsStair", P),
    "roof_bay": gk.gs_roof("Prop_GsRoofBay", P),
    "roof_tunnel": gk.gs_roof("Prop_GsRoofBayRace", P),
    "roof_stair": gk.gs_roof("Prop_GsRoofStair", P, width=2.4, columns=False),
    "cheek": gk.gs_cheek("Prop_GsCheek", P),
}
for key_ in meshes:
    gk.flare(meshes[key_], 115.0)
media = gk.gs_media("Prop_GsMedia", P)
clubhouse = gk.clubhouse("Prop_ClubhouseSmallStadium", P)
scoreboard = gk.modern_scoreboard("Prop_ModernScoreboard", P)
canteen = gk.amenities("Prop_CanteenBlock", P, with_hatch=True)
toilets = gk.amenities("Prop_ToiletBlockClad", P, w=7.0, d=3.8)
tower = sk.light_tower("Prop_LightTowerTall", P, height=26.0)
umpire_stand = sk.goal_umpire_stand("Prop_GoalUmpireStand", P)
gate = sk.interchange_gate("Prop_InterchangeGate", P)
flag = sk.flagpole("Prop_Flagpole", P)
cars = [sk.car("Prop_CarWhite", P, "#E6E6E2"), sk.car("Prop_CarSilver", P, "#9DA3A7"),
        sk.car("Prop_CarRed", P, "#9E2B26"), sk.car("Prop_CarBlue", P, "#2D4F82"),
        sk.car("Prop_CarGrey", P, "#4E5256")]

sc = kit.Scatter(2028, PATH_SPINES + [ROAD])

# The grandstand: [wing][aisle][roofed run of bays with the race in the middle][aisle][wing].
RING_STAND = sk.Ring(STAND_OFF)
STAND_ITEMS = ([("bay", 0), ("stair", 0)] + [("bay", 1)] * 3 + [("stair", 1)] + [("bay", 1)] * 2 + [("tunnel", 1)]
               + [("bay", 1)] * 2 + [("stair", 1)] + [("bay", 1)] * 3 + [("stair", 0), ("bay", 0)])
WIDTHS = {"bay": 6.0, "tunnel": 6.0, "stair": 2.4}
total = sum(WIDTHS[k] for k, _ in STAND_ITEMS)
s_centre = RING_STAND.s_at_theta(90.0)
s0 = s_centre - total * 0.5
s = s0
seat_count = 0
for n, (kind, roofed) in enumerate(STAND_ITEMS):
    w = WIDTHS[kind]
    pos, _, _, yaw = RING_STAND.at(s + w * 0.5)
    kit.place(layout, "Stand_%s%02d" % (kind.capitalize(), n), meshes[kind], pos, yaw)
    if roofed:
        key = "roof_tunnel" if kind == "tunnel" else ("roof_stair" if kind == "stair" else "roof_bay")
        kit.place(layout, "StandRoof%02d" % n, meshes[key], pos, yaw)
    if kind != "stair":
        seat_count += round((w - 0.2) / 0.54) * (gk.ROWS - (5 if kind == "tunnel" else 0))
    if kind == "tunnel":
        kit.place(layout, "StandMedia", media, pos, yaw)
        tunnel_pos, tunnel_yaw = pos, yaw
    s += w
for n, edge in enumerate((s0, s0 + total)):
    pos, _, _, yaw = RING_STAND.at(edge)
    kit.place(layout, "StandCheek%d" % n, meshes["cheek"], pos, yaw)
print("grandstand: %.1f m long, about %d seats" % (total, seat_count))
for off in (STAND_OFF + 3.0, STAND_OFF + 9.0, STAND_OFF + 15.0):
    ring = sk.Ring(off)
    s = s0 - 2.0
    while s < s0 + total + 2.0:
        sc.reserve(ring.at(s)[0], 5.5)
        s += 5.0

# Interchange: shelters inside the fence (there is no room between the fence and a stand
# built up against it), gates in the fence onto the apron, and the race's gate.
RING_IN = sk.Ring(-3.4)
for tag, deg in (("W", 98.0), ("E", 82.0)):
    pos, _, _, yaw = RING_IN.at_theta(deg)
    kit.place(layout, "InterchangeShelter" + tag, lib["Prop_PlayerShelter"], pos, yaw)
for key, deg in GATE_DEG.items():
    pos, _, _, yaw = RING0.at_theta(deg)
    kit.place(layout, "Gate" + key, gate, pos, yaw)

# The clubhouse at the west end, in line with the stand's front, a little beyond its cheek.
CLUB_W = 34.0
RING_CLUB = sk.Ring(STAND_OFF + 0.8)
club_s = s0 + total + 3.0 + CLUB_W * 0.5     # θ grows toward the west, as does s
club_pos, _, club_n, club_yaw = RING_CLUB.at(club_s)
kit.place(layout, "Clubhouse", clubhouse, club_pos, club_yaw)
sc.reserve(club_pos, 19.0)
for off in (4.0, 10.0, 16.0):
    ring = sk.Ring(STAND_OFF + off)
    for d in range(-18, 19, 6):
        sc.reserve(ring.at(club_s + d)[0], 5.0)
for n, x in enumerate((-4.0, 0.0, 4.0)):
    q = to_world(club_pos, club_yaw, x, -7.0)
    kit.place(layout, "Flagpole%d" % n, flag, q, club_yaw + math.radians(90.0 + 25.0 * (n - 1)))
    sc.reserve(q, 1.0)

# The scoreboard north-east (named "Scoreboard" so FieldScoreboard lands on it), the
# canteen and toilets east of the stand.
sb_pos, _, _, sb_yaw = sk.Ring(12.0).at_theta(14.0)
kit.place(layout, "Scoreboard", scoreboard, sb_pos, sb_yaw)
sc.reserve(sb_pos, 7.0)
for tag, mesh, deg, off in (("Canteen", canteen, 50.0, 12.0), ("ToiletBlock", toilets, 38.0, 12.0)):
    pos, _, _, yaw = sk.Ring(off).at_theta(deg)
    kit.place(layout, tag, mesh, pos, yaw)
    sc.reserve(pos, 6.0)

# Bins, a bubbler and benches along the apron.
for n, deg in enumerate((60.0, 74.0, 106.0, 120.0)):
    pos, _, _, yaw = RING_APRON.at_theta(deg)
    kit.place(layout, "ApronBin%d" % n, lib["Prop_Bin"], pos, yaw)
pos, _, _, yaw = RING_APRON.at_theta(66.0)
kit.place(layout, "ApronBubbler", lib["Prop_Bubbler"], pos, yaw)

# Four floodlight towers at the corners, Far* so they cast no shadow.
for n, deg in enumerate((30.0, 152.0, 208.0, 330.0)):
    pos, _, _, yaw = sk.Ring(17.0).at_theta(deg)
    kit.place(layout, "FarLightTower%d" % n, tower, pos, yaw)
    sc.reserve(pos, 3.0)

# Goal umpire stands behind each goal, off the post line.
RING_UMP = sk.Ring(-4.0)
for tag, deg in (("EN", 8.9), ("ES", -8.9), ("WN", 171.1), ("WS", 188.9)):
    pos, _, _, yaw = RING_UMP.at_theta(deg)
    kit.place(layout, "GoalUmpireStand" + tag, umpire_stand, pos, yaw)

# Cars: about two thirds of the car park's bays.
car_rng = kit.random.Random(62)
n_cars = 0
for row_y, nose in ((8.0, math.pi), (18.0, 0.0)):
    for i in range(bays):
        if car_rng.random() < 0.55:
            x = bay_x0 + (i + 0.5) * BAY_W
            kit.place(layout, "Car%02d" % n_cars, car_rng.choice(cars), (x, row_y + car_rng.uniform(-0.25, 0.25)),
                      nose + car_rng.uniform(-0.04, 0.04))
            n_cars += 1
sc.reserve(((CAR_X0 + CAR_X1) * 0.5, (CAR_Y0 + CAR_Y1) * 0.5), 32.0)
kit.place(layout, "CarparkBikeRack", lib["Prop_BikeRack"], (-139.0, 7.0), math.radians(90.0))

# ── The hill: three of the user's benches, a few trees ───────────────
HILL_BENCHES = [(251.0, 17.0), (270.0, 25.0), (291.0, 19.0)]
for n, (deg, off) in enumerate(HILL_BENCHES):
    pos3 = hill_point(deg, off)
    _, _, nrm, yaw = sk.Ring(off).at_theta(deg)
    # Upright, never tilted to the slope (a first version pitched each bench to the hill and
    # the seat leaned forward). The slope runs away from the field, so the front legs
    # (downhill, off - 0.45) are the lowest ground under the bench: the origin goes there,
    # 4 cm in, and the back legs end up buried by the slope's fall over the seat's depth.
    # The seat is level whatever the hill does.
    base = hill_h(deg, off - 0.45) - 0.04
    kit.place(layout, "HillBench%d" % n, user_bench, (pos3[0], pos3[1], base), yaw)
    sc.reserve(Vector((pos3[0], pos3[1])), 3.0)

# ── Trees and the fill ───────────────────────────────────────────────
ext = kit.random.Random(2312)
added = {}


def add(name, mesh_name, pos, yaw, scale=1.0, far=False):
    n = added.get(mesh_name, 0)
    added[mesh_name] = n + 1
    return kit.place(layout, "%s%s_x%03d" % ("Far" if far else "", name, n), lib[mesh_name], pos, yaw, scale)


TREES_NEAR = [("Prop_OakA", 0.3), ("Prop_OakB", 0.3), ("Prop_OakSpread", 0.15), ("Prop_Gum", 0.25)]
TREES_FAR = [("Prop_OakA", 0.5), ("Prop_OakB", 0.5)]


def trees(count, lo, hi, tries, far, lo_scale=0.95, hi_scale=1.3, angles=None):
    n = 0
    for _ in range(tries):
        if n >= count:
            break
        deg = ext.uniform(*angles) if angles else ext.uniform(0.0, 360.0)
        off = ext.uniform(lo, hi)
        pos = kit.ellipse_point(off, math.radians(deg))
        kind = kit.pick(ext, TREES_FAR if (far or (lo + hi) * 0.5 > 60.0) else TREES_NEAR)
        radius = 3.4 if kind == "Prop_Gum" else (5.4 if "Spread" in kind else 4.4)
        if sc.try_place(pos, radius, 7.0):
            z = hill_h(deg, off)
            add("Tree", kind, (pos.x, pos.y, z), ext.uniform(0, math.tau), ext.uniform(lo_scale, hi_scale),
                far or (lo + hi) * 0.5 > 60.0)
            n += 1
    return n


# ── The big gums ─────────────────────────────────────────────────────
# Three 24-36 m river red / ghost gums (grandstand_kit.big_gum), placed before the oaks so
# the smaller trees fill round them. They are the landmark trees: a crown of them behind the
# grandstand (so the broadcast lens sees them as the skyline, never as something in front
# of the play), one or two framing the clubhouse and the scoreboard, a few at the goal ends
# and along the road, a handful behind the hill and a loose ring on the horizon.
# The broadcast camera drops anything over 3 m in its corridor (OvalEnvironment.
# clear_broadcast_side: south of the fence, |x| < 105, z < 98), so the south gums stand
# behind that corridor (z > 104) or off it (|x| > 112) and survive FULL_SIDE.
for key_, seed_ in (("Prop_GumGreatA", 71), ("Prop_GumGreatB", 72), ("Prop_GumGreatC", 73)):
    lib[key_] = gk.big_gum(key_, seed_)
GREAT = ("Prop_GumGreatA", "Prop_GumGreatB", "Prop_GumGreatC")
great_n = {"stand": 0, "ends": 0, "road": 0, "south": 0, "ring": 0}


def great_gums(tag, count, lo, hi, angles, tries=6000, far=False, scale=(0.85, 1.2), clear=8.0, south_only=False):
    n = 0
    for _ in range(tries):
        if n >= count:
            break
        deg = ext.uniform(*angles)
        off = ext.uniform(lo, hi)
        pos = kit.ellipse_point(off, math.radians(deg))
        if south_only and not (-pos.y > 104.0 or abs(pos.x) > 112.0):
            continue
        if sc.try_place(pos, 7.0, clear):
            add("GreatGum", kit.pick(ext, [(k_, 1.0) for k_ in GREAT]), (pos.x, pos.y, hill_h(deg, off)),
                ext.uniform(0, math.tau), ext.uniform(*scale), far)
            n += 1
    great_n[tag] += n


great_gums("stand", 9, 36.0, 64.0, (34.0, 146.0))
great_gums("ends", 6, 20.0, 52.0, (-32.0, 32.0))
great_gums("ends", 6, 20.0, 52.0, (148.0, 212.0))
great_gums("road", 4, 14.0, 70.0, (176.0, 196.0))
great_gums("south", 8, 40.0, 110.0, (205.0, 335.0), south_only=True)
great_gums("ring", 14, 120.0, 260.0, (0.0, 360.0), far=True, scale=(1.1, 1.6), south_only=True)
print("great gums:", great_n)

belt = trees(36, 24.0, 62.0, 9000, False, angles=(0.0, 200.0))          # behind the stand, the ends
hill_trees = trees(14, 40.0, 70.0, 6000, False, angles=(215.0, 325.0))  # on and behind the hill's back
far = trees(60, 64.0, 190.0, 12000, True, 1.0, 1.5)
horizon = trees(60, 190.0, 330.0, 12000, True, 1.4, 2.0)

# A short avenue of oaks along the road and the east path.
avenue = 0
for spine, step, side in ((ROAD, 18.0, 9.5), (PATH_SPINES[0], 20.0, 6.5)):
    acc = 0.0
    for a, b_ in zip(spine, spine[1:]):
        seg = b_ - a
        acc += seg.length
        if acc < step or (a.x ** 2 / 131.5 ** 2 + a.y ** 2 / 116.5 ** 2) < 1.15:
            continue
        acc = 0.0
        nrm = Vector((-seg.y, seg.x)).normalized()
        for sgn in (-1, 1):
            pos = a + nrm * side * sgn
            if sc.try_place(pos, 4.0, 3.0):
                add("AvenueOak", "Prop_OakB" if ext.random() < 0.5 else "Prop_OakA", pos, ext.uniform(0, math.tau),
                    ext.uniform(1.0, 1.25))
                avenue += 1

SPECIES = [("Prop_BushGreen", 0.45), ("Prop_BushDark", 0.4), ("Prop_BushYellow", 0.15)]
bushes = clumps = 0
for _ in range(9000):
    if clumps >= 34:
        break
    centre = kit.ellipse_point(ext.uniform(20.0, 120.0), ext.uniform(0.0, math.tau))
    deg = math.degrees(math.atan2(centre.y / (kit.FENCE_B + 1), centre.x / (kit.FENCE_A + 1))) % 360.0
    if not sc.free(centre, 2.0, 6.0) or (HILL_A0 < deg < HILL_A1 and kit.outside_offset(centre) < 100.0):
        continue
    clumps += 1
    for _ in range(ext.randint(4, 7)):
        for _ in range(20):
            a_, d_ = ext.uniform(0, math.tau), ext.uniform(0.0, 4.4)
            pos = (centre.x + math.cos(a_) * d_, centre.y + math.sin(a_) * d_)
            if sc.try_place(pos, 0.9, 5.0):
                add("BushClump", kit.pick(ext, SPECIES), pos, ext.uniform(0, math.tau), ext.uniform(1.0, 1.8),
                    far=Vector(pos).length > 125.0)
                bushes += 1
                break

# Shrubs along the back of the stand, and flower beds at the clubhouse, the gates and the race.
shrubs = 0
for _ in range(6000):
    if shrubs >= 26:
        break
    deg = ext.uniform(48.0, 152.0)
    pos = sk.Ring(ext.uniform(21.0, 30.0)).at_theta(deg)[0]
    if sc.try_place(pos, 1.5, 5.0):
        add("Shrub", "Prop_ShrubTall", pos, ext.uniform(0, math.tau), ext.uniform(0.9, 1.4))
        shrubs += 1
beds = 0
for x in (-15.0, -11.0, 11.0, 15.0):
    q = to_world(club_pos, club_yaw, x, -9.0)
    add("FlowerBed", "Prop_FlowerPatch", q, ext.uniform(0, math.tau), 1.5)
    beds += 1
for deg in (84.0, 96.0, 3.0, 357.0, 183.0, 177.0):
    pos = sk.Ring(4.5 if 70 < deg < 110 else 20.0).at_theta(deg)[0]
    if sc.try_place(pos, 1.6, 2.0):
        add("FlowerBed", "Prop_FlowerPatch", pos, ext.uniform(0, math.tau), ext.uniform(1.2, 1.7))
        beds += 1

# Meadow clusters of tussocks (with the odd flower patch) in the long grass, a few rocks
# and logs, mostly on the open south side. Knee-high, so no-shadow Far* (see FIELD_TIERS.md).
meadow = {"tuss": 0, "bed": 0, "rock": 0}
for _ in range(14000):
    if meadow["tuss"] >= 520:
        break
    south_side = ext.random() < 0.6
    deg = ext.uniform(185.0, 355.0) if south_side else ext.uniform(0.0, 360.0)
    off = ext.uniform(5.0, 85.0 if south_side else 120.0)
    centre = kit.ellipse_point(off, math.radians(deg))
    if not sc.free(centre, 2.0, 3.0):
        continue
    z = hill_h(deg, off)
    for _ in range(ext.randint(4, 8)):
        a_, d_ = ext.uniform(0, math.tau), ext.uniform(0.0, 2.6)
        pos = (centre.x + math.cos(a_) * d_, centre.y + math.sin(a_) * d_)
        if sc.try_place(pos, 0.3, 2.0):
            add("Meadow", "Prop_Tussock", (pos[0], pos[1], z), ext.uniform(0, math.tau), ext.uniform(0.8, 1.4), far=True)
            meadow["tuss"] += 1
    if ext.random() < 0.5:
        pos = (centre.x + ext.uniform(-1.5, 1.5), centre.y + ext.uniform(-1.5, 1.5))
        if sc.try_place(pos, 0.9, 2.0):
            add("MeadowBed", "Prop_FlowerPatch", (pos[0], pos[1], z), ext.uniform(0, math.tau), ext.uniform(1.0, 1.7), far=True)
            meadow["bed"] += 1
for _ in range(3000):
    if meadow["rock"] >= 22:
        break
    deg = ext.uniform(0.0, 360.0)
    off = ext.uniform(44.0, 150.0)
    pos = kit.ellipse_point(off, math.radians(deg))
    if sc.try_place(pos, 1.0, 4.0):
        add("Rock", "Prop_Rock", (pos.x, pos.y, hill_h(deg, off)), ext.uniform(0, math.tau), ext.uniform(0.6, 1.5), far=True)
        meadow["rock"] += 1
for _ in range(400):
    if added.get("Prop_Log", 0) >= 5:
        break
    deg, off = ext.uniform(0.0, 360.0), ext.uniform(48.0, 140.0)
    pos = kit.ellipse_point(off, math.radians(deg))
    if sc.try_place(pos, 2.2, 4.0):
        add("Log", "Prop_Log", (pos.x, pos.y, hill_h(deg, off)), ext.uniform(0, math.tau), ext.uniform(0.8, 1.2), far=True)

# The south foreground (2026-12-28: it read as empty from a high lens). All of it is past the
# broadcast lens (Godot z > 104), so the match camera never draws it; Far* (no shadow) and meshes
# the layout already batches, so no new draw-call species. Its own RNG: nothing above moves.
south = kit.random.Random(1228)
south_trees = south_bushes = 0
for _ in range(12000):
    if south_trees >= 110 and south_bushes >= 90:
        break
    deg, off = south.uniform(215.0, 325.0), south.uniform(27.0, 105.0)
    pos = kit.ellipse_point(off, math.radians(deg))
    if not -180.0 < pos.y < -105.0 or not -110.0 < pos.x < 90.0:
        continue
    if -20.0 < pos.x < 25.0 and pos.y > -122.0:
        continue                      # the view from the top of the hill stays open
    at = (pos.x, pos.y, hill_h(deg, off))
    if south_trees < 110 and sc.try_place(pos, 3.6, 5.0):
        add("SouthTree", "Prop_OakA" if south.random() < 0.5 else "Prop_OakB", at, south.uniform(0, math.tau),
            south.uniform(0.85, 1.35), far=True)
        south_trees += 1
    elif south_bushes < 90 and sc.try_place(pos, 1.0, 3.0):
        add("SouthBush", kit.pick(south, SPECIES), at, south.uniform(0, math.tau), south.uniform(1.1, 2.2), far=True)
        south_bushes += 1
print("south foreground: %d trees, %d bushes" % (south_trees, south_bushes))

print("trees: %d belt / %d hill / %d far / %d horizon, %d avenue, %d bush-clump bushes in %d clumps, %d shrubs, "
      "%d beds, meadow %s, %d cars" % (belt, hill_trees, far, horizon, avenue, bushes, clumps, shrubs, beds, meadow, n_cars))

# ── Draw calls and export ────────────────────────────────────────────
sk.merge_flat_meshes(list(layout.objects))
sk.merge_flat_meshes(list(fence_col.objects))
print("layout objects:", len(layout.objects))
bpy.ops.wm.save_mainfile()
kit.export_glb(list(ground.objects), "small_stadium_ground.glb")
kit.export_glb(list(fence_col.objects), "small_stadium_fence.glb")
kit.export_glb(list(layout.objects), "small_stadium_layout.glb")
