"""Reusable venue parts for the tiered grounds (Field 3, the regional oval, and
the tiers after it): tiered bench stands and their roofs, a brick clubhouse, a
brick scoreboard, floodlight towers, a goal umpire's stand, an interchange
gate, flagpoles, fence bays and a few cars.

Imported by build_regional_oval.py (and by the next tier's script), never run
on its own. It builds on field_kit.py's MeshBuilder: every prop is one mesh
named Prop_*, origin on the ground, front facing -Y (kit.place turns it toward
the oval), one material slot per colour, so a layout of copies batches in
Godot (OvalEnvironment) into one MultiMesh per mesh.

Scaling to a bigger tier: stand_bay() takes the bay width, the number of rows,
the row depth and rise, so a 20-row stand is stand_bay("Prop_StandBayTall",
tiers=20, ...) and the same Ring.place_block() lays it out. The roof, cheek and
stair props take the same numbers, so they stay in step with the bay.

Names: OvalEnvironment tints any mesh whose name holds Oak, Bush, Fruit, Gum,
Shrub, Fern, Tussock, Agave, Eucalyptus, Tree or FlowerPatch, and treats a
layout object named Far* as no-shadow. Don't put those words in a venue
prop's name unless it is a plant.
"""

import bisect
import math

import bpy
from mathutils import Vector

import field_kit as kit


# ── Palette (sRGB hex) ───────────────────────────────────────────────

def palette():
    """Materials by name, made once (kit.material reuses by name). Returns a
    dict so a script can say P["ALU"]."""
    m = kit.material
    return {
        "ALU": m("VenueAlu", "#C9CED1", roughness=0.45),
        "ALU_DARK": m("VenueAluDark", "#8E9699", roughness=0.5),
        "CONC": m("VenueConcrete", "#A9A69E"),
        "CONC_DARK": m("VenueConcreteDark", "#86837C"),
        "GALV": m("VenueGalv", "#A4A9A8", roughness=0.6),
        "GALV_DARK": m("VenueGalvDark", "#7F8584", roughness=0.6),
        "STEEL_DARK": m("VenueSteelDark", "#4B5052", roughness=0.6),
        "ROOF": m("VenueRoof", "#46524C", roughness=0.7),
        "BRICK": m("VenueBrick", "#9B4A34"),
        "BRICK_DARK": m("VenueBrickDark", "#7C3827"),
        "BRICK_LIGHT": m("VenueBrickLight", "#B15D43"),
        "RENDER": m("VenueRender", "#E6DCC3"),
        "WHITE": m("VenueWhite", "#EEEAE0"),
        "WINDOW": m("VenueWindow", "#2B3338", roughness=0.3),
        "GLASS": m("VenueGlass", "#5C7C88", roughness=0.15),
        "NAVY": m("VenueNavy", "#1F2C44"),
        "GOLD": m("VenueGold", "#D8A82E"),
        "TIMBER": m("VenueTimber", "#8A6A4A"),
        "TIMBER_DARK": m("VenueTimberDark", "#5A4330"),
        "BOARD_GREEN": m("PropBoardGreen", "#1F3A2B"),   # same name as park_props: the face
        "LAMP": m("VenueLamp", "#FFF6D8", roughness=0.4, emission=1.4),
        "ASPHALT": m("VenueAsphalt", "#4A4C4E"),
        "BLACK": m("VenueBlack", "#1B1C1E"),
    }


# ── An ellipse ring to lay things along ─────────────────────────────

class Ring:
    """The fence ellipse pushed `offset` metres out (field_kit.ellipse_point),
    sampled finely so a prop can be put at an arc length, a parametric angle
    or the far side of a gap, and turned to face the oval along the true
    normal (not just toward the centre, which is off by ~4 degrees at the
    wing's shoulders)."""

    def __init__(self, offset, samples=6000):
        self.offset = offset
        self.theta = [math.tau * i / samples for i in range(samples + 1)]
        self.pts = [kit.ellipse_point(offset, t) for t in self.theta]
        self.s = [0.0]
        for a, b in zip(self.pts, self.pts[1:]):
            self.s.append(self.s[-1] + (b - a).length)
        self.length = self.s[-1]

    def s_at_theta(self, deg):
        t = math.radians(deg) % math.tau
        i = bisect.bisect_left(self.theta, t)
        return self.s[min(i, len(self.s) - 1)]

    def at(self, s):
        """(point, theta radians, inward normal, yaw to face along it)."""
        s %= self.length
        i = max(1, min(bisect.bisect_left(self.s, s), len(self.s) - 1))
        f = (s - self.s[i - 1]) / max(self.s[i] - self.s[i - 1], 1e-9)
        p = self.pts[i - 1].lerp(self.pts[i], f)
        th = self.theta[i - 1] + (self.theta[i] - self.theta[i - 1]) * f
        n = -Vector((math.cos(th) / (kit.FENCE_A + self.offset), math.sin(th) / (kit.FENCE_B + self.offset)))
        n.normalize()
        # A prop's front is -Y; rotating -Y by t gives (sin t, -cos t) = n.
        return p, th, n, math.atan2(n.x, -n.y)

    def at_theta(self, deg):
        return self.at(self.s_at_theta(deg))

    def tangent_yaw(self, s):
        """Yaw that lays an object's X axis along the ring (a fence rail)."""
        a, b = self.at(s - 0.3)[0], self.at(s + 0.3)[0]
        return math.atan2(b.y - a.y, b.x - a.x)


# ── Tiered bench stands ──────────────────────────────────────────────
# Local frame for the three stand props: x across, y back from the front
# edge (the stand rises toward +Y), z up, origin on the ground at the
# front-centre of the bay.

def _stand_dims(tiers, deck, rise, base):
    f = [base + rise * i for i in range(tiers)]   # footboard tops
    return f, tiers * deck


def stand_bay(name, P, width=6.0, tiers=4, deck=0.85, rise=0.45, base=0.40):
    """One bay of silver bench seating: rows of aluminium plank seats over
    footboards on a galvanised frame, a navy fascia with a gold line at the
    front, a spectator rail along the front and a rail round the top.
    Top of the 4-row bay is 2.75 m (the broadcast-side clear drops anything
    taller than 3 m, so an unroofed stand is left alone)."""
    b = kit.MeshBuilder()
    f, depth = _stand_dims(tiers, deck, rise, base)
    w = width
    # Front fascia, and the club's gold line along its top.
    b.box((0, 0.02, base * 0.5), (w, 0.06, base), P["NAVY"])
    b.box((0, -0.005, base - 0.05), (w, 0.02, 0.05), P["GOLD"])
    for i in range(tiers):
        y0 = i * deck
        # Riser (the row's front face) from the last footboard up.
        if i > 0:
            b.box((0, y0 + 0.02, (f[i - 1] + f[i]) * 0.5), (w - 0.04, 0.04, rise), P["ALU"])
        # Footboard.
        b.box((0, y0 + deck * 0.5, f[i] - 0.03), (w - 0.04, deck - 0.02, 0.06), P["ALU_DARK"])
        # Seat: two planks near the back of the row, on four brackets.
        seat_top = f[i] + 0.40
        for dy in (0.50, 0.67):
            b.box((0, y0 + dy, seat_top - 0.02), (w - 0.5, 0.15, 0.04), P["ALU"])
        for x in (-w * 0.43, -w * 0.15, w * 0.15, w * 0.43):
            b.box((x, y0 + 0.585, f[i] + 0.19), (0.05, 0.28, 0.38), P["GALV_DARK"])
        # Frame under the footboard: posts at each side and a cross beam.
        for sx in (-1, 1):
            b.box((sx * (w * 0.5 - 0.06), y0 + 0.06, (f[i] - 0.06) * 0.5), (0.08, 0.08, f[i] - 0.06), P["GALV"])
            if i < tiers - 1:
                # Brace from this row's foot to the next row's top.
                y1 = (i + 1) * deck
                dy, dz = y1 - y0, f[i + 1] - 0.18 - 0.1
                length = math.hypot(dy, dz)
                b.box((sx * (w * 0.5 - 0.06), (y0 + y1) * 0.5, 0.1 + dz * 0.5), (0.05, length, 0.05), P["GALV"],
                      rot=(math.atan2(dz, dy), 0, 0))
        b.box((0, y0 + 0.06, f[i] - 0.14), (w - 0.1, 0.06, 0.1), P["GALV"])
    # Back posts and the top rail.
    top = f[-1]
    for sx in (-1, 1):
        b.box((sx * (w * 0.5 - 0.06), depth - 0.06, (top + 0.9) * 0.5), (0.08, 0.08, top + 0.9), P["GALV"])
    for z in (top + 0.45, top + 0.9):
        b.box((0, depth - 0.06, z), (w, 0.05, 0.05), P["WHITE"])
    # A backrest plank on the top row.
    b.box((0, depth - 0.12, top + 0.62), (w - 0.5, 0.04, 0.2), P["ALU"])
    # Spectator rail along the front, 1.0 m, white.
    for x in (-w * 0.5 + 0.05, 0.0, w * 0.5 - 0.05):
        b.box((x, -0.22, 0.5), (0.05, 0.05, 1.0), P["WHITE"])
    for z in (0.55, 1.0):
        b.box((0, -0.22, z), (w, 0.04, 0.04), P["WHITE"])
    return b.build(name)


def stand_stair(name, P, width=2.4, tiers=4, deck=0.85, rise=0.45, base=0.40):
    """The aisle between bays: concrete steps up the whole stand and a white
    handrail down each side. Solid steps, so there is nothing under them
    to see."""
    b = kit.MeshBuilder()
    f, depth = _stand_dims(tiers, deck, rise, base)
    n = tiers * 2
    top = f[-1]
    run, step = depth / n, top / n
    for k in range(1, n + 1):
        b.box((0, (k - 0.5) * run, step * k * 0.5), (width - 0.3, run, step * k), P["CONC"])
    dz = top
    length = math.hypot(depth, dz)
    for sx in (-1, 1):
        x = sx * (width * 0.5 - 0.08)
        b.box((x, depth * 0.5, 0.9 + dz * 0.5), (0.05, length, 0.05), P["WHITE"], rot=(math.atan2(dz, depth), 0, 0))
        for t in (0.0, 0.5, 1.0):
            hz = 0.9 + dz * t
            b.box((x, depth * t, hz * 0.5), (0.05, 0.05, hz), P["WHITE"])
    return b.build(name)


def stand_roof(name, P, width=6.0, tiers=4, deck=0.85, rise=0.45, base=0.40):
    """A skillion roof over a bay (or a stair): corrugated sheet rising
    toward the back, a navy fascia on its front edge, two steel posts behind
    the top row with a raking strut each, and a cladded back."""
    b = kit.MeshBuilder()
    f, depth = _stand_dims(tiers, deck, rise, base)
    w = width
    top = f[-1]
    y_front, y_back = -0.7, depth + 1.3
    z_front = top + 2.7
    z_back = top + 3.9
    run = y_back - y_front
    phi = math.atan2(z_back - z_front, run)
    length = math.hypot(run, z_back - z_front)
    mid_y, mid_z = (y_front + y_back) * 0.5, (z_front + z_back) * 0.5
    b.box((0, mid_y, mid_z), (w + 0.02, length, 0.08), P["ROOF"], rot=(phi, 0, 0))
    ribs = max(2, int(w / 0.6))
    for i in range(ribs + 1):
        x = -w * 0.5 + 0.05 + i * (w - 0.1) / ribs
        b.box((x, mid_y, mid_z + 0.06), (0.05, length, 0.05), P["GALV_DARK"], rot=(phi, 0, 0))
    b.box((0, y_front - 0.02, z_front - 0.12), (w + 0.02, 0.1, 0.42), P["NAVY"])
    b.box((0, y_front - 0.04, z_front - 0.36), (w + 0.02, 0.04, 0.06), P["GOLD"])
    # Posts behind the top row, a raking strut from each up to the roof.
    for sx in (-1, 1):
        x = sx * (w * 0.5 - 0.1)
        b.box((x, depth + 1.0, z_back * 0.5 - 0.1), (0.2, 0.2, z_back - 0.2), P["STEEL_DARK"])
        y_hi = depth + 1.0
        z_lo = top + 1.0
        y_s, z_s = 1.0, z_front + (z_back - z_front) * (1.0 - y_front) / run - 0.12
        dy, dz = y_s - y_hi, z_s - z_lo
        b.box((x, (y_s + y_hi) * 0.5, (z_s + z_lo) * 0.5), (0.1, math.hypot(dy, dz), 0.1), P["GALV_DARK"],
              rot=(math.atan2(dz, dy), 0, 0))
    # Cladded back, from above the top rail to the roof.
    z0 = top + 1.0
    b.box((0, depth + 1.05, (z0 + z_back - 0.05) * 0.5), (w, 0.06, z_back - 0.05 - z0), P["ROOF"])
    return b.build(name)


def stand_cheek(name, P, tiers=4, deck=0.85, rise=0.45, base=0.40):
    """The stepped end wall of a block of stands. The profile is the same
    both ends, so one mesh serves left and right."""
    b = kit.MeshBuilder()
    f, depth = _stand_dims(tiers, deck, rise, base)
    for i in range(tiers):
        h = f[i] + 0.4
        b.box((0, (i + 0.5) * deck, h * 0.5), (0.12, deck, h), P["ALU_DARK"])
    b.box((0, depth - 0.06, (f[-1] + 0.9) * 0.5), (0.12, 0.12, f[-1] + 0.9), P["GALV"])
    b.box((0, 0.03, (base + 0.35) * 0.5), (0.14, 0.06, base + 0.35), P["NAVY"])
    return b.build(name)


def place_block(layout, ring, theta_deg, items, meshes, prefix, bay_width=6.0, stair_width=2.4):
    """Lays a row of stand modules along `ring`, centred on the parametric
    angle `theta_deg`. items: list of (kind, roofed) with kind "bay" or
    "stair". meshes: dict with bay, stair, roof_bay, roof_stair, cheek.
    Returns {"width", "start", "end"} as arc lengths."""
    widths = {"bay": bay_width, "stair": stair_width}
    total = sum(widths[k] for k, _ in items)
    s0 = ring.s_at_theta(theta_deg) - total * 0.5
    s = s0
    for n, (kind, roofed) in enumerate(items):
        w = widths[kind]
        p, _, _, yaw = ring.at(s + w * 0.5)
        kit.place(layout, "%s_%s%02d" % (prefix, kind.capitalize(), n), meshes[kind], p, yaw)
        if roofed:
            kit.place(layout, "%s_Roof%02d" % (prefix, n), meshes["roof_" + kind], p, yaw)
        s += w
    for n, (edge, sign) in enumerate(((s0, 1), (s0 + total, -1))):
        p, _, nrm, yaw = ring.at(edge)
        kit.place(layout, "%s_Cheek%d" % (prefix, n), meshes["cheek"], p, yaw)
    return {"width": total, "start": s0, "end": s0 + total}


# ── Brick scoreboard ─────────────────────────────────────────────────

def _bricks(b, P, centre, size_x, size_y, height, course=0.34):
    """Course lines on a brick pier: thin darker bands on all four faces."""
    z = course
    while z < height - 0.05:
        zc = centre[2] - height * 0.5 + z
        b.box((centre[0], centre[1], zc), (size_x + 0.03, size_y + 0.03, 0.035), P["BRICK_DARK"])
        z += course


def brick_scoreboard(name, P):
    """Field 3's board: the same face as the bush oval's timber one (8.0 x
    3.3 m, centred 5.25 m up, painted front 0.30 m forward of the origin:
    FieldScoreboard's RETRO_FACE_*), but in a brick frame: two piers with
    concrete caps, a brick timekeeper's room under it, a concrete roof
    visor and a steel ladder to the scorer's ledge. Front faces -Y."""
    b = kit.MeshBuilder()
    face_w, face_h, face_z, face_y = 8.0, 3.3, 5.25, -0.30
    pier_x, pier_w, pier_d, pier_h = 4.95, 1.3, 1.1, 8.3
    for sx in (-1, 1):
        c = (sx * pier_x, 0.0, pier_h * 0.5)
        b.box(c, (pier_w, pier_d, pier_h), P["BRICK"])
        _bricks(b, P, c, pier_w, pier_d, pier_h)
        b.box((sx * pier_x, 0.0, pier_h + 0.1), (pier_w + 0.3, pier_d + 0.3, 0.2), P["CONC"])
        b.box((sx * pier_x, 0.0, 0.18), (pier_w + 0.2, pier_d + 0.2, 0.36), P["CONC_DARK"])
    # The painted face in its frame, set between the piers.
    b.box((0, 0.0, face_z), (face_w + 0.6, 0.4, face_h + 0.6), P["TIMBER_DARK"])
    b.box((0, face_y + 0.05, face_z), (face_w, 0.1, face_h), P["BOARD_GREEN"])
    for z in (face_z + face_h * 0.5 + 0.12, face_z - face_h * 0.5 - 0.12):
        b.box((0, face_y + 0.04, z), (face_w + 0.6, 0.16, 0.24), P["WHITE"])
    for x in (-face_w * 0.5 - 0.15, face_w * 0.5 + 0.15):
        b.box((x, face_y + 0.04, face_z), (0.3, 0.16, face_h + 0.48), P["WHITE"])
    # Brick band above the face and the concrete visor over it.
    b.box((0, -0.05, 7.55), (face_w + 0.6, 0.7, 0.9), P["BRICK"])
    b.box((0, -0.05, 8.1), (face_w + 0.9, 0.9, 0.18), P["CONC"])
    b.box((0, -0.55, 8.62), (face_w + 1.3, 1.9, 0.12), P["GALV"], rot=(math.radians(-6), 0, 0))
    # The scorer's ledge and ladder.
    b.box((0, -0.72, 3.2), (face_w + 0.6, 0.85, 0.08), P["TIMBER"])
    for x in (-3.0, -1.0, 1.0, 3.0):
        b.box((x, -0.45, 2.95), (0.1, 0.5, 0.1), P["STEEL_DARK"], rot=(math.radians(-35), 0, 0))
    for x in (-3.4, -2.9):
        b.box((x, -0.85, 1.65), (0.06, 0.06, 3.3), P["STEEL_DARK"])
    for i in range(9):
        b.box((-3.15, -0.85, 0.35 + i * 0.34), (0.5, 0.05, 0.04), P["STEEL_DARK"])
    # Timekeeper's room: brick, flat concrete roof, window and door.
    hut = (0.0, 0.7, 1.35)
    b.box(hut, (3.8, 2.4, 2.7), P["BRICK"])
    _bricks(b, P, hut, 3.8, 2.4, 2.7, course=0.3)
    b.box((0, 0.7, 2.78), (4.1, 2.7, 0.16), P["CONC"])
    b.box((0, hut[1] - 1.21, 1.55), (2.4, 0.04, 0.9), P["WHITE"])
    b.box((0, hut[1] - 1.24, 1.55), (2.2, 0.04, 0.7), P["WINDOW"])
    b.box((1.93, hut[1] + 0.3, 1.0), (0.04, 0.9, 2.0), P["BRICK_DARK"])
    # Rear steel bracing back to the ground.
    for sx in (-1, 1):
        brace = math.atan2(2.2, 7.4)
        b.box((sx * pier_x, 1.1 + 1.1, 3.9), (0.16, 0.16, 8.0), P["STEEL_DARK"], rot=(-brace, 0, 0))
    return b.build(name)


# ── Clubhouse ────────────────────────────────────────────────────────

def clubhouse(name, P, w=26.0, d=11.0):
    """A two-storey brick clubhouse, much bigger than the bush oval's
    weatherboard clubroom: brick ground floor with glass doors and windows
    under a deep verandah, a rendered upper floor with a glass front opening
    on a full-width balcony with a glass balustrade, a low-pitched
    charcoal-green roof carried over the balcony on steel posts, a club sign
    band, rooftop plant and an external stair at the east end. 26 x 11 m
    plus the 3 m balcony. Front faces -Y."""
    b = kit.MeshBuilder()
    g_h, u_h = 3.3, 3.1            # storey heights
    slab_z = g_h + 0.1
    top = g_h + 0.2 + u_h          # 6.6: under the roof
    yf = -d * 0.5
    bal = 3.0                      # balcony / verandah depth
    # Ground floor.
    c = (0, 0, g_h * 0.5)
    b.box(c, (w, d, g_h), P["BRICK"])
    _bricks(b, P, c, w, d, g_h)
    b.box((0, 0, 0.25), (w + 0.12, d + 0.12, 0.5), P["BRICK_DARK"])
    # Floor slab, the balcony and verandah ceiling.
    b.box((0, -bal * 0.5, slab_z), (w + 0.3, d + bal, 0.2), P["CONC"])
    # Upper floor.
    b.box((0, 0, g_h + 0.2 + u_h * 0.5), (w, d, u_h), P["RENDER"])
    # Verandah posts and its concrete slab.
    b.box((0, yf - bal * 0.5, 0.06), (w, bal, 0.12), P["CONC_DARK"])
    for i in range(7):
        x = -w * 0.5 + 0.3 + i * (w - 0.6) / 6
        b.box((x, yf - bal + 0.2, (top + 0.1) * 0.5), (0.16, 0.16, top + 0.1), P["STEEL_DARK"])
    # Ground floor openings: a pair of glass double doors in the middle, windows between.
    b.box((0, yf - 0.03, 1.2), (2.9, 0.06, 2.4), P["WHITE"])
    b.box((0, yf - 0.06, 1.15), (2.6, 0.04, 2.2), P["WINDOW"])
    b.box((0, yf - 0.08, 1.15), (0.06, 0.04, 2.2), P["WHITE"])
    for x in (-10.0, -6.8, 6.8, 10.0):
        b.box((x, yf - 0.03, 1.8), (2.4, 0.06, 1.4), P["WHITE"])
        b.box((x, yf - 0.06, 1.8), (2.2, 0.04, 1.2), P["WINDOW"])
    # A canteen hatch with an awning at the west end.
    b.box((-12.1, yf - 0.03, 1.55), (1.3, 0.06, 1.1), P["WHITE"])
    b.box((-12.1, yf - 0.06, 1.55), (1.1, 0.04, 0.9), P["WINDOW"])
    b.box((-12.1, yf - 0.55, 2.55), (1.9, 1.1, 0.06), P["NAVY"], rot=(math.radians(-14), 0, 0))
    # Upper-floor glass front: six panels with white mullions, one door.
    gz = g_h + 0.2 + u_h * 0.5 - 0.1
    b.box((0, yf - 0.03, gz), (w - 1.6, 0.06, 2.4), P["WHITE"])
    panels = 7
    pw = (w - 1.8) / panels
    for i in range(panels):
        x = -(w - 1.8) * 0.5 + pw * (i + 0.5)
        b.box((x, yf - 0.06, gz), (pw - 0.14, 0.04, 2.2), P["GLASS"])
    # Balcony balustrade: a glass panel with a white top rail, posts each 2 m.
    zb = slab_z + 0.1
    b.box((0, yf - bal + 0.05, zb + 0.5), (w + 0.3, 0.05, 1.0), P["GLASS"])
    b.box((0, yf - bal + 0.05, zb + 1.04), (w + 0.3, 0.08, 0.08), P["WHITE"])
    for i in range(int(w / 2.0) + 2):
        x = -w * 0.5 - 0.1 + i * (w + 0.2) / (int(w / 2.0) + 1)
        b.box((x, yf - bal + 0.05, zb + 0.52), (0.07, 0.07, 1.04), P["WHITE"])
    for sx in (-1, 1):
        b.box((sx * (w * 0.5 + 0.15), yf - bal * 0.5, zb + 0.5), (0.05, bal, 1.0), P["GLASS"])
        b.box((sx * (w * 0.5 + 0.15), yf - bal * 0.5, zb + 1.04), (0.08, bal, 0.08), P["WHITE"])
    # Club sign band across the front of the upper floor, over the roof edge.
    b.box((0, yf - bal - 0.1, top + 0.55), (w + 1.0, 0.18, 0.9), P["NAVY"])
    b.box((0, yf - bal - 0.2, top + 0.12), (w + 1.0, 0.04, 0.06), P["GOLD"])
    b.text("CLUBROOMS", (0, yf - bal - 0.24, top + 0.56), 0.62, P["WHITE"])
    # Low-pitched roof, ridge over the building's middle, eaves over the balcony.
    pitch = math.radians(13)
    y_eave_f = yf - bal - 0.4
    y_eave_b = d * 0.5 + 0.5
    y_ridge = (y_eave_f + y_eave_b) * 0.5
    half_f = y_ridge - y_eave_f
    half_b = y_eave_b - y_ridge
    rise = half_f * math.tan(pitch)
    for sign, half in ((-1, half_f), (1, half_b)):
        slope = half / math.cos(pitch)
        cy = y_ridge + sign * half * 0.5
        cz = top + 0.45 + rise * 0.5 - 0.0
        b.box((0, cy, cz), (w + 1.6, slope, 0.1), P["ROOF"], rot=(-sign * pitch, 0, 0))
        for i in range(30):
            b.box((-w * 0.5 - 0.7 + i * (w + 1.4) / 29, cy, cz + 0.07), (0.05, slope, 0.05), P["ROOF"],
                  rot=(-sign * pitch, 0, 0))
    b.box((0, y_ridge, top + 0.5 + rise), (w + 1.6, 0.35, 0.14), P["GALV"])
    # Gable-end infill.
    for sx in (-1, 1):
        b.poly([(sx * w * 0.5, y_eave_f, top + 0.45), (sx * w * 0.5, y_eave_b, top + 0.45),
                (sx * w * 0.5, y_ridge, top + 0.5 + rise)], P["RENDER"], (sx, 0, 0))
    # Plant on the roof: two air-conditioning units and a flue.
    for x in (-5.0, -2.8):
        b.box((x, d * 0.25, top + 0.45 + rise * 0.5 + 0.7), (1.6, 1.2, 0.9), P["GALV_DARK"])
    b.cylinder((7.0, d * 0.28, top + 0.9), 1.5, 0.15, 0.15, P["GALV"], segments=8)
    # External stair at the east end up to the balcony, 1.2 m wide, rails.
    sx0 = w * 0.5 + 0.3
    steps = 17
    run, step = 0.27, (slab_z + 0.1) / steps
    sy = yf - 1.7
    for k in range(steps):
        x = sx0 + (steps - 1 - k) * run + run * 0.5 + 0.3
        z = step * (k + 1)
        b.box((x, sy, z - 0.04), (run, 1.2, 0.07), P["STEEL_DARK"])
    stair_len = steps * run + 0.3
    alpha = math.atan2(slab_z + 0.1, stair_len)
    for dy in (-0.6, 0.6):
        b.box((sx0 + 0.3 + stair_len * 0.5, sy + dy, 0.9 + (slab_z + 0.1) * 0.5 - 0.1),
              (math.hypot(stair_len, slab_z + 0.1), 0.05, 0.05), P["WHITE"], rot=(0, alpha, 0))
    b.box((sx0 + 0.1, sy, slab_z), (1.4, 1.4, 0.14), P["STEEL_DARK"])
    return b.build(name)


def amenities(name, P, w=9.0, d=4.2, h=2.8, with_hatch=False):
    """A small brick block: toilets or a canteen, flat steel roof, two
    doors or a hatch. Front faces -Y."""
    b = kit.MeshBuilder()
    c = (0, 0, h * 0.5)
    b.box(c, (w, d, h), P["BRICK"])
    _bricks(b, P, c, w, d, h, course=0.3)
    b.box((0, 0, h + 0.1), (w + 0.5, d + 0.5, 0.2), P["ROOF"])
    b.box((0, 0, 0.12), (w + 0.1, d + 0.1, 0.24), P["BRICK_DARK"])
    yf = -d * 0.5
    if with_hatch:
        b.box((-1.2, yf - 0.03, 1.5), (3.0, 0.06, 1.2), P["WHITE"])
        b.box((-1.2, yf - 0.06, 1.5), (2.8, 0.04, 1.0), P["WINDOW"])
        b.box((-1.2, yf - 0.7, 2.3), (3.4, 1.4, 0.06), P["NAVY"], rot=(math.radians(-12), 0, 0))
        b.box((2.6, yf - 0.04, 1.05), (1.0, 0.06, 2.1), P["BRICK_DARK"])
    else:
        for x in (-w * 0.22, w * 0.22):
            b.box((x, yf - 0.04, 1.05), (1.0, 0.06, 2.1), P["BRICK_DARK"])
            b.box((x, yf - 0.1, 2.35), (0.7, 0.04, 0.3), P["NAVY"])
    return b.build(name)


# ── Floodlight tower, goal umpire stand, gate, flag, fence, cars ─────

def light_tower(name, P, height=22.0):
    """A tapered steel pole with a catwalk and a head frame of 2 x 4 lamps
    angled down toward -Y (the oval, once placed). The lamp faces glow a
    little (emission) so a tower still reads in shade."""
    b = kit.MeshBuilder()
    b.cylinder((0, 0, 0), 0.5, 0.7, 0.55, P["CONC"], segments=8)
    b.cylinder((0, 0, 0.5), height - 0.5, 0.36, 0.2, P["GALV"], segments=8)
    z = height
    b.box((0, 0, z - 0.05), (1.4, 1.4, 0.1), P["STEEL_DARK"])
    b.box((0, 0, z + 0.3), (6.2, 0.3, 0.3), P["STEEL_DARK"])
    tilt = math.radians(-20)
    for row, dz in enumerate((0.9, 2.0)):
        for i in range(4):
            x = -2.55 + i * 1.7
            b.box((x, -0.35, z + dz), (1.3, 0.35, 0.9), P["GALV_DARK"], rot=(tilt, 0, 0))
            b.box((x, -0.55, z + dz - 0.06), (1.15, 0.05, 0.78), P["LAMP"], rot=(tilt, 0, 0))
    b.box((0, 0.1, z + 1.45), (0.12, 0.12, 2.4), P["STEEL_DARK"])
    return b.build(name)


def goal_umpire_stand(name, P):
    """A little white timber platform behind the goal, 1.1 m up, rail on
    three sides, steps at the back, a navy roof stripe. 1.8 m square."""
    b = kit.MeshBuilder()
    s, h = 1.8, 1.1
    for x in (-s * 0.5 + 0.1, s * 0.5 - 0.1):
        for y in (-s * 0.5 + 0.1, s * 0.5 - 0.1):
            b.box((x, y, h * 0.5), (0.1, 0.1, h), P["WHITE"])
    b.box((0, 0, h), (s, s, 0.1), P["TIMBER"])
    for z in (h + 0.5, h + 0.95):
        b.box((0, -s * 0.5 + 0.04, z), (s, 0.04, 0.05), P["WHITE"])
        for sx in (-1, 1):
            b.box((sx * (s * 0.5 - 0.04), 0, z), (0.04, s, 0.05), P["WHITE"])
    for sx in (-1, 1):
        b.box((sx * (s * 0.5 - 0.04), 0, h + 0.5), (0.05, 0.05, 1.0), P["WHITE"])
    b.box((0, -s * 0.5 + 0.04, h + 0.5), (0.05, 0.05, 1.0), P["WHITE"])
    for k in range(3):
        b.box((0, s * 0.5 + 0.2 + (2 - k) * 0.26, 0.19 + k * 0.36), (0.9, 0.26, 0.05), P["TIMBER"])
    b.box((0, -s * 0.5 + 0.04, h + 0.08), (s, 0.02, 0.1), P["NAVY"])
    return b.build(name)


def interchange_gate(name, P, width=4.0):
    """A gate in the boundary run for the interchange: two white posts, a
    leaf swung open toward the ground, and a navy header board. The run is
    gapped `width` wide to take it."""
    b = kit.MeshBuilder()
    for sx in (-1, 1):
        b.box((sx * width * 0.5, 0, 1.45), (0.2, 0.2, 2.9), P["WHITE"])
        b.box((sx * width * 0.5, 0, 2.95), (0.28, 0.28, 0.1), P["GALV"])
    b.box((0, 0, 2.62), (width, 0.08, 0.5), P["NAVY"])
    b.box((0, -0.05, 2.62), (width - 0.3, 0.02, 0.06), P["GOLD"])
    # The open leaf, hinged at the left post, running out toward -Y.
    hx = -width * 0.5 + 0.12
    leaf = width * 0.45
    for z in (0.35, 0.75, 1.15):
        b.box((hx, -leaf * 0.5, z), (0.05, leaf, 0.07), P["WHITE"])
    for y in (-0.05, -leaf * 0.5, -leaf):
        b.box((hx, y, 0.75), (0.05, 0.07, 0.95), P["WHITE"])
    return b.build(name)


def flagpole(name, P, height=10.0):
    """A club flagpole with a navy flag streaming toward +X."""
    b = kit.MeshBuilder()
    b.cylinder((0, 0, 0), 0.25, 0.22, 0.22, P["CONC"], segments=8)
    b.cylinder((0, 0, 0.25), height - 0.25, 0.08, 0.04, P["WHITE"], segments=6)
    b.box((0, 0, height + 0.05), (0.14, 0.14, 0.14), P["GOLD"])
    b.box((0.9, 0, height - 0.75), (1.8, 0.03, 1.2), P["NAVY"])
    b.box((0.9, 0.02, height - 0.75), (1.8, 0.03, 0.22), P["GOLD"])
    return b.build(name)


def perimeter_fence_bay(name, P, length=3.0):
    """3 m of the outer perimeter fence: two galvanised posts, three rails.
    Runs along X."""
    b = kit.MeshBuilder()
    for sx in (-1, 1):
        b.box((sx * length * 0.5, 0, 0.9), (0.08, 0.08, 1.8), P["GALV"])
    for z in (0.35, 1.0, 1.72):
        b.box((0, 0, z), (length, 0.05, 0.05), P["GALV"])
    b.box((0, 0, 1.2), (length - 0.08, 0.015, 1.0), P["GALV_DARK"])   # a thin mesh-panel read
    return b.build(name)


def car(name, P, body_hex, seed=0):
    """A parked hatchback: body, cabin and four wheels. Faces -Y."""
    body = kit.material("Car_" + name, body_hex, roughness=0.4)
    b = kit.MeshBuilder()
    b.box((0, 0, 0.55), (1.78, 4.2, 0.62), body)
    b.box((0, 0.2, 1.1), (1.62, 2.3, 0.55), body)
    b.box((0, 0.2, 1.1), (1.66, 2.1, 0.4), P["WINDOW"])
    b.box((0, 1.1, 1.1), (1.62, 0.06, 0.5), body)
    for sx in (-1, 1):
        for y in (-1.35, 1.35):
            b.cylinder((0.95 - 0.26 if sx > 0 else -0.95, y, 0.33), 0.26, 0.33, 0.33, P["BLACK"],
                       segments=8, tilt=(0, math.radians(90), 0))
    return b.build(name)


# ── Draw calls: one surface per flat-coloured prop (2026-12-23) ─────
# Every material slot of a mesh is one draw call per pass in Godot (and per shadow
# split), and these props were cut into 2-7 colours each: an oak 4, a gum 6, a stand
# bay 7. A MultiMesh of 100 oaks was 4 draws; the layout as a whole ~200 surfaces.
# So any mesh whose materials are all plain diffuse (opaque, not emissive, not
# metallic) is collapsed to ONE material, "RegVertexColour", a white Principled fed by
# a colour attribute, with each face's old base colour baked into that attribute. The
# glTF exporter writes it as COLOR_0 and Godot's importer multiplies it into the albedo,
# so the look is the same and an oak is one draw. Glass, lamps, the signs and flags
# (emissive or alpha) keep their slots. Linked library meshes are copied first (the
# shared park_props.blend is not edited, so Field 1 and 2 are untouched).
def _flat_colour(mat):
    """The base colour if `mat` is a plain opaque diffuse material, else None."""
    if mat is None or mat.node_tree is None:
        return None
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf is None or bsdf.inputs["Base Color"].is_linked:
        return None
    if bsdf.inputs["Alpha"].default_value < 0.999 or bsdf.inputs["Metallic"].default_value > 0.05:
        return None
    if bsdf.inputs["Emission Strength"].default_value > 0.0:
        return None
    return tuple(bsdf.inputs["Base Color"].default_value)


def _vertex_colour_material():
    m = bpy.data.materials.get("RegVertexColour") or bpy.data.materials.new("RegVertexColour")
    m.use_nodes = True
    nodes, links = m.node_tree.nodes, m.node_tree.links
    nodes.clear()
    bsdf = nodes.new("ShaderNodeBsdfPrincipled")
    out = nodes.new("ShaderNodeOutputMaterial")
    attr = nodes.new("ShaderNodeVertexColor")
    attr.layer_name = "Col"
    links.new(attr.outputs["Color"], bsdf.inputs["Base Color"])
    links.new(bsdf.outputs[0], out.inputs[0])
    bsdf.inputs["Roughness"].default_value = 0.9
    return m


def merge_flat_meshes(objects):
    vc = _vertex_colour_material()
    done, before, after = {}, 0, 0
    for obj in objects:
        mesh = obj.data
        if mesh.name in done:
            obj.data = done[mesh.name]
            continue
        slots = [s.material for s in obj.material_slots]
        before += len(slots)
        colours = [_flat_colour(m) for m in slots]
        if len(slots) < 2 or any(c is None for c in colours):
            done[mesh.name] = mesh
            after += len(slots)
            continue
        local = mesh.copy()
        local.name = mesh.name + "_vc" if mesh.library else mesh.name
        attr = local.color_attributes.new("Col", "FLOAT_COLOR", "CORNER")
        for poly in local.polygons:
            for li in poly.loop_indices:
                attr.data[li].color = colours[poly.material_index]
            poly.material_index = 0
        local.materials.clear()
        local.materials.append(vc)
        obj.data = local
        done[mesh.name] = local
        after += 1
    print("surface merge: %d -> %d material slots over %d meshes" % (before, after, len(done)))
