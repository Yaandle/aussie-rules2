"""Venue parts for Field 4, the small stadium (tier 4 of the ground ladder; docs/
FIELD_TIERS.md): a 12-row grandstand of individual blue seats with a cantilever roof over
its middle, a player's race into the stand, a walkway along the top with a coaches' box and
a camera deck, a modern two-storey clubhouse, a modern scoreboard, amenities, and the
picket fence. Modelled on the Blacktown International Sports Stadium (the user's reference
photos, 2026-12-23): yellow and navy trim on charcoal cladding, white roof trusses, blue
seats, a glazed upper level behind the top row.

Imported by build_small_stadium_oval.py, never run on its own. Same conventions as
stand_kit.py: one mesh per prop named Prop_*, origin on the ground, front facing -Y
(kit.place turns it toward the oval), one material slot per colour (the build script
collapses them to vertex colours, see stand_kit.merge_flat_meshes), so a layout of copies
batches into one MultiMesh per mesh.

The stand's local frame: x across the bay, y back from the front edge of the seating (the
stand rises toward +Y), z up, origin on the ground at the front-centre of the bay. All the
stand props share the ROWS/DECK/RISE/BASE numbers below, so changing the stand's size is
one edit. 12 rows x 11 seats x 13 bays is ~1,700 seats.

Names: don't put a plant word (Oak, Bush, Gum, Tree...) in a venue prop's name, and a
layout object named Far* is treated as no-shadow (OvalEnvironment).
"""

import math

import bpy
from mathutils import Vector

import field_kit as kit
import stand_kit as sk


# ── The stand's numbers ──────────────────────────────────────────────
ROWS = 12
DECK = 0.80          # row depth
RISE = 0.42          # row rise
BASE = 0.60          # front wall / first footboard height
F = [BASE + RISE * i for i in range(ROWS)]    # footboard tops
TOP = F[-1]          # 5.22 m: the walkway level
DEPTH = ROWS * DECK  # 9.6 m of seating
WALK = 3.0           # the walkway behind the top row

# The roof: a cantilever from the rear columns, its front edge over the front apron.
ROOF_FRONT_Y, ROOF_BACK_Y = -1.8, DEPTH + WALK + 0.6
ROOF_FRONT_Z, ROOF_BACK_Z = TOP + 4.1, TOP + 5.7


def roof_z(y):
    """Height of the roof sheet's top surface at depth y."""
    return ROOF_FRONT_Z + (ROOF_BACK_Z - ROOF_FRONT_Z) * (y - ROOF_FRONT_Y) / (ROOF_BACK_Y - ROOF_FRONT_Y)


def palette():
    """stand_kit's palette plus the small-stadium trim."""
    P = sk.palette()
    m = kit.material
    P.update({
        "CLAD": m("GsClad", "#3C4247", roughness=0.7),
        "CLAD_DARK": m("GsCladDark", "#2A2E32", roughness=0.7),
        "YELLOW": m("GsYellow", "#F0B90B", roughness=0.6),
        "SEAT": m("GsSeat", "#2A57A6", roughness=0.6),
        "SEAT_DARK": m("GsSeatDark", "#1C3E7A", roughness=0.6),
        "GLASS_DARK": m("GsGlass", "#44667A", roughness=0.15),
        "TRUSS": m("GsTruss", "#E8EBEC", roughness=0.5),
        "PICKET": m("GsPicket", "#F2F0EA", roughness=0.7),
        "TUNNEL": m("GsTunnel", "#0E0F10", roughness=0.9),
        "PAVER": m("GsPaver", "#B9B4A8", roughness=0.95),
        "SKYLIGHT": m("GsSkylight", "#9DB8C6", roughness=0.2),
    })
    return P


# ── Pieces shared by the stand props ─────────────────────────────────

def _walkway(b, P, w, rail=True):
    """The deck behind the top row, its rear skirt and (optionally) a rear rail."""
    b.box((0, DEPTH + WALK * 0.5, TOP - 0.125), (w, WALK, 0.25), P["CONC_DARK"])
    # Rear skirt down to the ground: charcoal cladding with a yellow band under the deck.
    b.box((0, DEPTH + WALK + 0.06, TOP * 0.5 - 0.1), (w, 0.12, TOP - 0.2), P["CLAD"])
    b.box((0, DEPTH + WALK + 0.13, TOP - 0.55), (w, 0.03, 0.4), P["YELLOW"])
    if w > 4.0:
        # Doorways in the rear skirt, one each side of the bay's middle.
        for x in (-w * 0.27, w * 0.27):
            b.box((x, DEPTH + WALK + 0.13, 1.05), (1.5, 0.05, 2.1), P["CLAD_DARK"])
            b.box((x, DEPTH + WALK + 0.14, 2.2), (1.7, 0.04, 0.12), P["YELLOW"])
    if rail:
        y = DEPTH + WALK - 0.05
        for x in (-w * 0.5 + 0.05, 0.0, w * 0.5 - 0.05):
            b.box((x, y, TOP + 0.55), (0.05, 0.05, 1.1), P["GALV"])
        for z in (TOP + 0.55, TOP + 1.05):
            b.box((0, y, z), (w, 0.04, 0.04), P["GALV"])


def _front_rail(b, P, w, z0, y=-0.15):
    """The spectator barrier along the front: galvanised posts and two rails."""
    for x in (-w * 0.5 + 0.05, -w * 0.17, w * 0.17, w * 0.5 - 0.05):
        b.box((x, y, z0 + 0.5), (0.05, 0.05, 1.0), P["GALV"])
    for z in (z0 + 0.55, z0 + 1.0):
        b.box((0, y, z), (w, 0.04, 0.04), P["GALV"])


def _seats(b, P, w, first_row):
    """Rows of moulded seats: a continuous pan and one backrest per seat."""
    n = max(2, round((w - 0.2) / 0.54))
    pitch = (w - 0.2) / n
    for i in range(first_row, ROWS):
        y0, z = i * DECK, F[i]
        b.box((0, y0 + 0.50, z + 0.19), (w - 0.2, 0.10, 0.38), P["SEAT_DARK"])     # the pedestal
        b.box((0, y0 + 0.45, z + 0.41), (w - 0.2, 0.44, 0.06), P["SEAT"])           # the pan
        for k in range(n):
            x = -w * 0.5 + 0.1 + (k + 0.5) * pitch
            b.box((x, y0 + 0.66, z + 0.62), (pitch - 0.1, 0.06, 0.40), P["SEAT"])  # the backrest


# ── The stand ────────────────────────────────────────────────────────

def flare(me, radius):
    """Turns a straight bay into a wedge for a curved stand. The stand sits on the fence
    ellipse, so its back is further out than its front and the rear edges of neighbouring
    straight bays fan apart (a 0.8 m gap across the glazing, seen in a capture). Scaling x
    by (1 + y / radius) widens each bay in step with the ring, radius being the ring's
    radius of curvature there (A^2 / B at the top of the ellipse, ~112 m)."""
    for v in me.vertices:
        v.co.x *= 1.0 + v.co.y / radius
    me.update()
    return me


def gs_bay(name, P, width=6.0, tunnel=False):
    """One bay of seating: concrete terraces, a charcoal front wall with a yellow band and
    a galvanised barrier, rows of blue seats, and the walkway behind the top row. With
    tunnel=True the first five rows are one solid podium and the front carries the
    player's race: a covered concrete tunnel (projecting 2.2 m, so 1.0 m inside the
    fence it reaches) into a dark portal."""
    b = kit.MeshBuilder()
    w = width
    first = 5 if tunnel else 0
    if tunnel:
        podium = F[5]
        b.box((0, 5 * DECK * 0.5, podium * 0.5), (w - 0.04, 5 * DECK, podium), P["CONC"])
        b.box((0, -0.06, podium * 0.5), (w, 0.12, podium), P["CLAD"])
        b.box((0, -0.075, podium - 0.45), (w, 0.03, 0.5), P["YELLOW"])
        # The portal in the face of the podium, and the race running out of it.
        b.box((0, -0.14, 1.25), (3.0, 0.04, 2.5), P["TUNNEL"])
        for sx in (-1, 1):
            b.box((sx * 1.55, -0.13, 1.3), (0.28, 0.1, 2.6), P["CONC_DARK"])
        b.box((0, -0.13, 2.65), (3.4, 0.1, 0.3), P["CONC_DARK"])
        for sx in (-1, 1):
            b.box((sx * 1.7, -1.2, 1.4), (0.25, 2.2, 2.8), P["CONC"])
            b.box((sx * 1.7, -1.2, 0.1), (0.3, 2.25, 0.2), P["CONC_DARK"])
        b.box((0, -1.2, 2.9), (3.9, 2.4, 0.22), P["CLAD"])
        b.box((0, -2.33, 2.78), (3.9, 0.08, 0.34), P["YELLOW"])
        b.box((0, -1.2, 0.04), (3.0, 2.2, 0.06), P["CONC_DARK"])
        # The race's roof deck is a podium for the stand's front barrier too.
        _front_rail(b, P, w, podium, y=-0.04)
    else:
        b.box((0, -0.06, BASE * 0.5), (w, 0.12, BASE), P["CLAD"])
        b.box((0, -0.075, BASE - 0.2), (w, 0.03, 0.14), P["YELLOW"])
        _front_rail(b, P, w, BASE)
    for i in range(first, ROWS):
        y0, h = i * DECK, F[i]
        b.box((0, y0 + DECK * 0.5, h * 0.5), (w - 0.04, DECK, h), P["CONC"])
        b.box((0, y0 + 0.02, h - 0.03), (w - 0.04, 0.06, 0.06), P["CONC_DARK"])
    _seats(b, P, w, first)
    _walkway(b, P, w)
    return b.build(name)


def gs_stair(name, P, width=2.4):
    """The aisle between bays: concrete steps from the apron to the walkway, with a rail
    each side and the same walkway deck behind."""
    b = kit.MeshBuilder()
    n = ROWS * 2
    run, step = DEPTH / n, TOP / n
    for k in range(1, n + 1):
        b.box((0, (k - 0.5) * run, step * k * 0.5), (width - 0.3, run, step * k), P["CONC"])
    length = math.hypot(DEPTH, TOP)
    for sx in (-1, 1):
        x = sx * (width * 0.5 - 0.08)
        b.box((x, DEPTH * 0.5, 0.95 + TOP * 0.5), (0.05, length, 0.05), P["GALV"], rot=(math.atan2(TOP, DEPTH), 0, 0))
        for t in (0.0, 0.34, 0.67, 1.0):
            hz = 0.95 + TOP * t
            b.box((x, DEPTH * t, hz * 0.5), (0.05, 0.05, hz), P["GALV"])
    _walkway(b, P, width)
    return b.build(name)


def gs_cheek(name, P):
    """The stepped end wall of the stand: charcoal, 0.3 m thick so it stands proud of the
    concrete terraces beside it (a thin grey one left a bare grey wedge at the unroofed
    wing's end), with a yellow line along the steps. Same both ends."""
    b = kit.MeshBuilder()
    for i in range(ROWS):
        h = F[i] + 0.45
        b.box((0, (i + 0.5) * DECK, h * 0.5), (0.3, DECK, h), P["CLAD"])
        b.box((0, (i + 0.5) * DECK, h + 0.02), (0.32, DECK, 0.05), P["YELLOW"])
    b.box((0, -0.06, (BASE + 0.1) * 0.5), (0.3, 0.12, BASE + 0.1), P["CLAD"])
    b.box((0, DEPTH + WALK * 0.5, TOP * 0.5 - 0.1), (0.3, WALK, TOP - 0.2), P["CLAD"])
    return b.build(name)


def gs_roof(name, P, width=6.0, columns=True):
    """The cantilever roof over a bay (or an aisle): a charcoal sheet rising to the back
    on three steel beams, a yellow fascia on its front edge with the white lattice truss
    on top (as in the reference), and across the back a glazed upper level: dark glass
    over the walkway under a yellow band and cladding, behind it two steel columns."""
    b = kit.MeshBuilder()
    w = width
    y0, y1, z0, z1 = ROOF_FRONT_Y, ROOF_BACK_Y, ROOF_FRONT_Z, ROOF_BACK_Z
    run = y1 - y0
    phi = math.atan2(z1 - z0, run)
    length = math.hypot(run, z1 - z0)
    ym, zm = (y0 + y1) * 0.5, (z0 + z1) * 0.5
    b.box((0, ym, zm), (w + 0.02, length, 0.16), P["CLAD_DARK"], rot=(phi, 0, 0))
    for x in (-w * 0.5 + 0.2, 0.0, w * 0.5 - 0.2):
        b.box((x, ym, zm - 0.36), (0.16, length, 0.5), P["GALV_DARK"], rot=(phi, 0, 0))
    # Two skylight strips down each bay's sheet (the reference's roof has them), so the
    # roof isn't one dark slab from above.
    if w > 4.0:
        ya, yb = y0 + 3.5, y1 - 1.5
        yc = (ya + yb) * 0.5
        for x in (-w * 0.25, w * 0.25):
            b.box((x, yc, roof_z(yc) + 0.09), (1.1, (yb - ya) / math.cos(phi), 0.04), P["SKYLIGHT"], rot=(phi, 0, 0))
    # Fascia and truss on the front edge.
    b.box((0, y0 - 0.02, z0 - 0.1), (w + 0.02, 0.22, 0.85), P["YELLOW"])
    zb, zt = z0 + 0.35, z0 + 1.2
    for z in (zb, zt):
        b.box((0, y0, z), (w + 0.02, 0.09, 0.09), P["TRUSS"])
    cells = max(2, round(w / 1.5))
    step = w / cells
    for k in range(cells + 1):
        b.box((-w * 0.5 + k * step, y0, (zb + zt) * 0.5), (0.07, 0.07, zt - zb), P["TRUSS"])
    for k in range(cells):
        x = -w * 0.5 + (k + 0.5) * step
        ang = math.atan2(zt - zb, step) * (1 if k % 2 == 0 else -1)
        b.box((x, y0, (zb + zt) * 0.5), (math.hypot(step, zt - zb), 0.06, 0.06), P["TRUSS"], rot=(0, -ang, 0))
    # The glazed upper level across the back of the walkway.
    yg = DEPTH + WALK + 0.02
    gz0, gz1 = TOP + 0.15, TOP + 2.9
    b.box((0, yg, (gz0 + gz1) * 0.5), (w, 0.08, gz1 - gz0), P["GLASS_DARK"])
    mull = max(2, round(w / 2.0))
    for k in range(mull + 1):
        b.box((-w * 0.5 + k * w / mull, yg - 0.05, (gz0 + gz1) * 0.5), (0.07, 0.07, gz1 - gz0), P["BLACK"])
    b.box((0, yg - 0.03, gz1 + 0.25), (w, 0.1, 0.5), P["YELLOW"])
    top_clad = roof_z(yg) - 0.45
    b.box((0, yg, (gz1 + 0.5 + top_clad) * 0.5), (w, 0.1, top_clad - gz1 - 0.5), P["CLAD"])
    if columns:
        yc = DEPTH + WALK + 0.45
        for sx in (-1, 1):
            b.box((sx * (w * 0.5 - 0.17), yc, (roof_z(yc) - 0.3) * 0.5), (0.34, 0.34, roof_z(yc) - 0.3), P["STEEL_DARK"])
    return b.build(name)


def gs_media(name, P):
    """Sits on the centre bay: the coaches' box (a glazed cabin on the walkway, over the
    top row) and, on the roof above it, an open camera deck with a rail and a camera on a
    tripod. Origin as the bay's."""
    b = kit.MeshBuilder()
    cw, y0, y1 = 5.2, DEPTH + 0.3, DEPTH + 2.3
    h = 2.55
    zf = TOP
    b.box((0, y0 + 0.05, zf + 0.45), (cw, 0.12, 0.9), P["CLAD"])                     # the sill wall
    b.box((0, y0 + 0.02, zf + 1.6), (cw - 0.2, 0.06, 1.4), P["GLASS_DARK"])           # the glass
    for k in range(5):
        b.box((-cw * 0.5 + 0.1 + k * (cw - 0.2) / 4, y0 - 0.02, zf + 1.6), (0.07, 0.07, 1.4), P["BLACK"])
    b.box((0, y0, zf + h - 0.1), (cw, 0.12, 0.25), P["YELLOW"])
    for sx in (-1, 1):
        b.box((sx * (cw * 0.5 - 0.06), (y0 + y1) * 0.5, zf + h * 0.5), (0.12, y1 - y0, h), P["CLAD"])
    b.box((0, y1, zf + h * 0.5), (cw, 0.12, h), P["CLAD"])
    b.box((0, (y0 + y1) * 0.5 - 0.05, zf + h + 0.1), (cw + 0.5, y1 - y0 + 0.5, 0.18), P["CLAD_DARK"])
    # The camera deck on the roof: posts, a grating, a rail on three sides.
    yd = DEPTH + 1.1
    zr = roof_z(yd)
    zp = zr + 0.9
    for sx in (-1, 1):
        for dy in (-1.0, 1.0):
            b.box((sx * 1.8, yd + dy, (zr + zp) * 0.5), (0.12, 0.12, zp - zr), P["GALV_DARK"])
    b.box((0, yd, zp), (4.0, 2.6, 0.1), P["GALV_DARK"])
    for z in (zp + 0.55, zp + 1.05):
        b.box((0, yd + 1.25, z), (4.0, 0.04, 0.04), P["GALV"])
        for sx in (-1, 1):
            b.box((sx * 1.98, yd, z), (0.04, 2.6, 0.04), P["GALV"])
    for x in (-1.98, 0.0, 1.98):
        b.box((x, yd + 1.25, zp + 0.55), (0.05, 0.05, 1.1), P["GALV"])
    for sx in (-1, 1):
        b.box((sx * 1.98, yd - 1.25, zp + 0.55), (0.05, 0.05, 1.1), P["GALV"])
    # A broadcast camera on a tripod, lens toward the field.
    cz = zp + 1.25
    for ang in (0.0, 2.1, 4.2):
        lx, ly = math.cos(ang) * 0.45, math.sin(ang) * 0.45
        b.box((lx * 0.5, yd + ly * 0.5, zp + 0.6), (0.04, 0.04, 1.2), P["STEEL_DARK"],
              rot=(math.atan2(ly, 1.2) * -1.0, math.atan2(lx, 1.2), 0))
    b.box((0, yd, cz), (0.42, 0.85, 0.4), P["CLAD_DARK"])
    b.cylinder((0, yd - 0.4, cz), 0.55, 0.15, 0.12, P["BLACK"], segments=8, tilt=(math.pi / 2, 0, 0))
    return b.build(name)


# ── The clubhouse ────────────────────────────────────────────────────

def clubhouse(name, P, w=34.0, d=14.0):
    """A modern two-storey clubhouse, charcoal cladding with a yellow feature panel and
    long glazing (the reference's end building): a glass ground floor under the overhang
    of the upper level, carried on steel columns, a ribbon window and yellow band on the
    upper floor, a flat roof with a deep fascia and plant, entry steps. Origin at the
    front-centre of the ground floor; the overhang reaches 3 m past it. Front faces -Y."""
    b = kit.MeshBuilder()
    g_h, u_h = 3.6, 4.0
    slab_z = g_h + 0.1
    top = g_h + 0.2 + u_h
    over = 3.0
    # Ground floor: a glass wall behind the columns, a plinth, a solid service block at the end.
    b.box((0, d * 0.5, g_h * 0.5), (w, d, g_h), P["CLAD"])
    b.box((0, 0.03, 0.15), (w + 0.1, 0.2, 0.3), P["CONC_DARK"])
    for x0, x1 in ((-w * 0.5 + 6.0, w * 0.5 - 1.0),):
        b.box(((x0 + x1) * 0.5, -0.04, 0.3 + (g_h - 0.4) * 0.5), (x1 - x0, 0.08, g_h - 0.4), P["GLASS_DARK"])
        panes = int((x1 - x0) / 1.9)
        for k in range(panes + 1):
            b.box((x0 + k * (x1 - x0) / panes, -0.09, 0.3 + (g_h - 0.4) * 0.5), (0.08, 0.08, g_h - 0.4), P["BLACK"])
        for z in (0.3, g_h - 0.1):
            b.box(((x0 + x1) * 0.5, -0.09, z), (x1 - x0, 0.08, 0.08), P["BLACK"])
    # The double doors in the middle of the glass.
    b.box((0, -0.12, 1.15), (3.0, 0.06, 2.3), P["WHITE"])
    b.box((0, -0.16, 1.15), (2.7, 0.05, 2.1), P["WINDOW"])
    # The yellow feature panel and the service end at the west end, full height.
    b.box((-w * 0.5 + 2.88, -0.7, (g_h + 0.2 + u_h) * 0.5), (5.8, 1.2, g_h + 0.2 + u_h), P["YELLOW"])
    b.box((-w * 0.5 + 2.9, -1.32, 1.1), (1.4, 0.05, 2.2), P["CLAD_DARK"])
    # Upper floor, overhanging.
    b.box((0, (d - over) * 0.5, g_h + 0.2 + u_h * 0.5), (w, d + over, u_h), P["CLAD"])
    b.box((0, (d - over) * 0.5, slab_z), (w + 0.3, d + over + 0.3, 0.2), P["CONC"])
    yf = -over
    # The ribbon window: dark glass with mullions, over a yellow band.
    wz = g_h + 0.2 + u_h * 0.5 + 0.1
    gx0, gx1 = -w * 0.5 + 7.0, w * 0.5 - 1.2
    b.box(((gx0 + gx1) * 0.5, yf - 0.03, wz), (gx1 - gx0, 0.08, 1.7), P["GLASS_DARK"])
    panes = int((gx1 - gx0) / 2.1)
    for k in range(panes + 1):
        b.box((gx0 + k * (gx1 - gx0) / panes, yf - 0.08, wz), (0.07, 0.07, 1.7), P["BLACK"])
    b.box(((gx0 + gx1) * 0.5, yf - 0.05, wz - 1.2), (gx1 - gx0 + 1.0, 0.1, 0.5), P["YELLOW"])
    # Roof: slab, deep fascia, plant.
    b.box((0, (d - over) * 0.5, top + 0.15), (w + 1.2, d + over + 1.2, 0.3), P["CLAD_DARK"])
    # Proud of the slab by 3 cm: flush faces z-fought (the yellow trim flickered up close).
    b.box((0, yf - 0.53, top + 0.1), (w + 1.26, 0.2, 0.7), P["YELLOW"])
    for x in (4.0, 8.0):
        b.box((x, d * 0.5, top + 0.95), (2.6, 2.0, 1.3), P["GALV_DARK"])
    # Columns under the overhang.
    for i in range(7):
        x = -w * 0.5 + 6.0 + i * (w - 7.0) / 6
        b.box((x, yf + 0.3, (g_h + 0.1) * 0.5), (0.28, 0.28, g_h + 0.1), P["STEEL_DARK"])
    # A paved apron under the overhang and three entry steps.
    b.box((0, -over * 0.5, 0.05), (w - 1.0, over, 0.1), P["PAVER"])
    for k in range(3):
        b.box((0, -over - 0.25 - k * 0.3, 0.05 + (2 - k) * 0.0), (3.4, 0.3, 0.1 + 0.0), P["CONC"])
    # A rear roller door and a stack of windows on the back.
    b.box((-8.0, d + 0.03, 1.4), (3.0, 0.06, 2.6), P["CLAD_DARK"])
    for x in (-2.0, 3.0, 8.0, 12.0):
        b.box((x, d + 0.03, g_h + 0.2 + u_h * 0.5 + 0.1), (2.2, 0.06, 1.2), P["GLASS_DARK"])
    return b.build(name)


def amenities(name, P, w=9.0, d=4.2, h=2.9, with_hatch=False):
    """A cladded block, toilets or a canteen, flat roof with a yellow edge. Front -Y."""
    b = kit.MeshBuilder()
    b.box((0, 0, h * 0.5), (w, d, h), P["CLAD"])
    b.box((0, 0, h + 0.1), (w + 0.5, d + 0.5, 0.2), P["CLAD_DARK"])
    b.box((0, -d * 0.5 - 0.22, h + 0.05), (w + 0.5, 0.08, 0.3), P["YELLOW"])
    yf = -d * 0.5
    if with_hatch:
        b.box((-1.2, yf - 0.03, 1.5), (3.0, 0.06, 1.2), P["WHITE"])
        b.box((-1.2, yf - 0.06, 1.5), (2.8, 0.04, 1.0), P["WINDOW"])
        b.box((-1.2, yf - 0.7, 2.3), (3.4, 1.4, 0.06), P["YELLOW"], rot=(math.radians(-12), 0, 0))
        b.box((2.6, yf - 0.04, 1.05), (1.0, 0.06, 2.1), P["CLAD_DARK"])
    else:
        for x in (-w * 0.22, w * 0.22):
            b.box((x, yf - 0.04, 1.05), (1.0, 0.06, 2.1), P["CLAD_DARK"])
            b.box((x, yf - 0.1, 2.35), (0.7, 0.04, 0.3), P["YELLOW"])
    return b.build(name)


def modern_scoreboard(name, P):
    """Field 4's board: the same painted-face position as the brick and timber ones
    (8.0 x 3.3 m centred 5.25 m up, face 0.30 m forward of the origin: FieldScoreboard's
    RETRO_FACE_*) in a charcoal steel frame on two columns, with a yellow cap. Front -Y."""
    b = kit.MeshBuilder()
    fw, fh, fz, fy = 8.0, 3.3, 5.25, -0.30
    for sx in (-1, 1):
        b.box((sx * 4.9, 0, 3.6), (0.5, 0.6, 7.2), P["STEEL_DARK"])
        b.box((sx * 4.9, 0, 0.15), (0.9, 1.0, 0.3), P["CONC_DARK"])
    b.box((0, 0, fz), (fw + 0.7, 0.4, fh + 0.7), P["CLAD_DARK"])
    b.box((0, fy + 0.05, fz), (fw, 0.1, fh), P["BOARD_GREEN"])
    b.box((0, -0.05, fz + fh * 0.5 + 0.55), (fw + 0.9, 0.5, 0.3), P["YELLOW"])
    b.box((0, 0.3, 2.4), (1.5, 1.2, 4.8), P["CLAD"])     # a service cabinet behind
    for sx in (-1, 1):
        b.box((sx * 4.9, 1.6, 3.2), (0.16, 0.16, 6.9), P["STEEL_DARK"], rot=(-math.atan2(2.4, 6.4), 0, 0))
    return b.build(name)


# ── The picket fence ─────────────────────────────────────────────────

def picket_ring(P, ring, arcs, spacing=3.0):
    """Builds the white picket fence along `ring`: posts every `spacing`, two rails and
    pointed flat pickets (a double-sided pentagon each, 6 tris, so the whole ring is a
    few tens of thousands of triangles). `arcs` are (s0, s1) runs between the gates.
    Returns the MeshBuilder."""
    b = kit.MeshBuilder()
    for a0, a1 in arcs:
        n = max(1, round((a1 - a0) / spacing))
        step = (a1 - a0) / n
        for i in range(n + 1):
            pa = ring.at(a0 + i * step)[0]
            b.box((pa.x, pa.y, 0.58), (0.1, 0.1, 1.16), P["PICKET"])
            b.box((pa.x, pa.y, 1.2), (0.14, 0.14, 0.05), P["PICKET"])
        for i in range(n):
            pa = ring.at(a0 + i * step)[0]
            pb = ring.at(a0 + (i + 1) * step)[0]
            pm, _, nrm, _ = ring.at(a0 + (i + 0.5) * step)
            yaw = math.atan2(pb.y - pa.y, pb.x - pa.x)
            length = (pb - pa).length
            for z in (0.28, 0.78):
                b.box((pm.x, pm.y, z), (length, 0.05, 0.07), P["PICKET"], rot=(0, 0, yaw))
            along = Vector((math.cos(yaw), math.sin(yaw)))
            count = max(2, int(length / 0.19))
            for k in range(count):
                c = pa + (pb - pa) * ((k + 0.5) / count) + nrm * 0.04
                hw = 0.035
                pts = [(c.x - along.x * hw, c.y - along.y * hw, 0.05), (c.x + along.x * hw, c.y + along.y * hw, 0.05),
                       (c.x + along.x * hw, c.y + along.y * hw, 0.93), (c.x, c.y, 1.0),
                       (c.x - along.x * hw, c.y - along.y * hw, 0.93)]
                b.poly(pts, P["PICKET"], (nrm.x, nrm.y, 0.0))
                b.poly(list(reversed(pts)), P["PICKET"], (-nrm.x, -nrm.y, 0.0))
    return b


# ── The big gums ─────────────────────────────────────────────────────
# The park props' Prop_Gum is a 12 m street tree. A real oval has a few river red gums or
# ghost gums that are two or three times the height of the grandstand: a thick pale trunk
# that forks high, heavy limbs, a wide ragged crown with the sky showing through. These are
# the landmark trees (user request 2026-12-23: "some large gum trees"). Three seeds, so a
# stand of them is not one tree stamped out.
def big_gum(name, seed):
    import random
    rng = random.Random(seed)
    m = kit.material
    base_m = m("GumGreatBase", "#A39A88", roughness=1.0)
    trunk_m = m("GumGreatTrunk", "#E6E0CC", roughness=1.0)
    leaves = (m("GumGreatLeafA", "#6AA043"), m("GumGreatLeafB", "#82B45A"),
              m("GumGreatLeafC", "#58903C"), m("GumGreatLeafD", "#98C468"))
    b = kit.MeshBuilder()
    # Flared rough butt, then a long smooth pale trunk with a gentle lean (a first version had ochre scar boxes; they read as paper tags).
    lean0 = math.radians(rng.uniform(2.0, 5.0))
    az0 = rng.uniform(0, math.tau)
    b.cylinder((0, 0, 0), 2.2, 1.35, 0.92, base_m, segments=8)
    trunk_h = rng.uniform(9.0, 11.0)
    b.cylinder((0, 0, 2.1), trunk_h, 0.92, 0.62, trunk_m, segments=8, tilt=(0.0, lean0, az0))
    top = Vector((math.sin(lean0) * math.cos(az0), math.sin(lean0) * math.sin(az0), math.cos(lean0))) \
        * trunk_h + Vector((0, 0, 2.1))

    def limb(origin, lean, az, length, r0, depth):
        r1 = r0 * 0.55
        b.cylinder(origin, length, r0, r1, trunk_m, segments=6, tilt=(0.0, lean, az))
        tip = origin + Vector((math.sin(lean) * math.cos(az), math.sin(lean) * math.sin(az), math.cos(lean))) * length
        if depth > 0:
            for _ in range(rng.randint(2, 3)):
                limb(tip, min(math.radians(80.0), lean + math.radians(rng.uniform(12.0, 28.0))),
                     az + rng.uniform(-1.3, 1.3), length * rng.uniform(0.62, 0.8), r1 * 0.85, depth - 1)
            # a leafy knot where the limb forks, so the crown is not just ends
            b.blob(tip + Vector((0, 0, 0.5)), rng.uniform(2.2, 3.0), rng.choice(leaves),
                   squash=(1.15, 1.15, 0.55), rng=rng, jitter=0.2)
        else:
            for _ in range(rng.randint(2, 3)):
                off = Vector((rng.uniform(-2.2, 2.2), rng.uniform(-2.2, 2.2), rng.uniform(-1.0, 1.4)))
                b.blob(tip + off, rng.uniform(2.8, 4.4), rng.choice(leaves), squash=(1.2, 1.2, 0.55),
                       rng=rng, jitter=0.2)
            # a drooping clump under the end, the weeping look of a gum
            b.blob(tip + Vector((rng.uniform(-1.2, 1.2), rng.uniform(-1.2, 1.2), -1.8)), rng.uniform(1.8, 2.6),
                   rng.choice(leaves), squash=(1.0, 1.0, 0.8), rng=rng, jitter=0.2)

    primaries = rng.randint(4, 5)
    for k in range(primaries):
        az = math.tau * k / primaries + rng.uniform(-0.5, 0.5)
        limb(top, math.radians(rng.uniform(26.0, 44.0)), az, rng.uniform(9.0, 12.5), 0.5, 1)
    return b.build(name)
