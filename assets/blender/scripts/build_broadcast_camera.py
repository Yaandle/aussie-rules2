"""The broadcast camera for the stands: a box-lens studio camera on a two-stage
tripod with a fluid head, and the level deck it stands on over the regional
north stand's roof. Exports assets/imported/broadcast_camera.glb and
camera_deck.glb.

    blender -b --python assets/blender/scripts/build_broadcast_camera.py

The build is a list of named parts (TRIPOD_PARTS, HEAD_PARTS) so it can be
stepped through one part at a time (the CV video's capture does that); run as
a script it builds them all, joins them and exports.

Axes as field_kit: the lens points to -Y (Godot +Z), origin on the floor under
the tripod. The head is its own object with its origin on the pan axis, so the
game can turn it, and everything above the fluid head is a child of it with its
origin on the tilt drum, so the game can tip it.
"""

import math
import os
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import field_kit as kit  # noqa: E402

PAN_Z = 1.27                  # pan axis height on the tripod
TILT_Z = PAN_Z + 0.13         # the tilt drum of the fluid head
LENS = Vector((0.0, -0.92, 1.66))   # just ahead of the hood: where the game puts its camera
LEG_ANGLES = (-90.0, 30.0, 150.0)   # one leg forward, the operator stands behind
FOOT_R, CROWN_R, CROWN_Z = 0.64, 0.11, 1.17

# Deck over the regional stand roof: floor height above the ground, and the legs
# down to the roof sheet at the deck's front and back edges (stand_kit.stand_roof:
# 4.45 m at y = -0.7 rising to 5.65 m at y = 4.7, deck centred on y = 2.0).
DECK_Z = 7.0
DECK_W, DECK_D = 2.4, 1.9
DECK_LEG_FRONT, DECK_LEG_BACK = 2.06, 1.64


def mats():
    m = kit.material
    return {
        "BLACK": m("CamBlack", "#2E3137", roughness=0.55),
        "GRAPHITE": m("CamGraphite", "#50565F", roughness=0.5),
        "BODY": m("CamBody", "#77808C", roughness=0.45),
        "SILVER": m("CamSilver", "#B9BEC3", roughness=0.35),
        "RUBBER": m("CamRubber", "#34363B", roughness=0.9),
        "FOAM": m("CamFoam", "#454850", roughness=1.0),
        "RED": m("CamTally", "#E5362B", roughness=0.4, emission=1.2),
        "GLASS": m("CamGlass", "#2B5577", roughness=0.06),
        "SCREEN": m("CamScreen", "#1E3A52", roughness=0.15, emission=0.4),
        "GOLD": m("CamGold", "#D8A82E", roughness=0.35),
        "WHITE": m("CamWhite", "#EEEAE0", roughness=0.6),
        "ALU": m("VenueAlu", "#C9CED1", roughness=0.45),
        "GALV": m("VenueGalv", "#A4A9A8", roughness=0.6),
        "STEEL": m("VenueSteelDark", "#4B5052", roughness=0.6),
    }


def tube(b, a, z, radius, mat, segments=14, radius_end=None):
    """A cylinder from point a to point z."""
    a, z = Vector(a), Vector(z)
    d = z - a
    tilt = Vector((0, 0, 1)).rotation_difference(d.normalized()).to_euler()
    b.cylinder(a, d.length, radius, radius if radius_end is None else radius_end, mat, segments=segments, tilt=tilt)


def leg_point(angle, t):
    """Along one leg: t = 0 at the foot, 1 at the crown."""
    a = math.radians(angle)
    foot = Vector((FOOT_R * math.cos(a), FOOT_R * math.sin(a), 0.04))
    top = Vector((CROWN_R * math.cos(a), CROWN_R * math.sin(a), CROWN_Z))
    return foot.lerp(top, t)


def side(angle):
    a = math.radians(angle)
    return Vector((-math.sin(a), math.cos(a), 0.0))


# ── Tripod ───────────────────────────────────────────────────────────

def feet(b, P):
    for ang in LEG_ANGLES:
        p = leg_point(ang, 0.0)
        b.cylinder((p.x, p.y, 0.0), 0.028, 0.062, 0.050, P["RUBBER"], segments=16)
        tube(b, (p.x, p.y, 0.02), leg_point(ang, 0.03), 0.026, P["SILVER"])


def lower_legs(b, P):
    for ang in LEG_ANGLES:
        tube(b, leg_point(ang, 0.02), leg_point(ang, 0.52), 0.021, P["SILVER"])


def upper_legs(b, P):
    for ang in LEG_ANGLES:
        s = side(ang) * 0.040
        for k in (-1, 1):
            tube(b, leg_point(ang, 0.42) + s * k, leg_point(ang, 0.97) + s * k * 0.8, 0.017, P["BLACK"])
        clamp = leg_point(ang, 0.44)
        rz = math.radians(ang)
        b.box(clamp, (0.055, 0.135, 0.055), P["GRAPHITE"], rot=(0, 0, rz))
        b.box(clamp + Vector((math.cos(rz) * 0.036, math.sin(rz) * 0.036, 0)), (0.022, 0.06, 0.03), P["GOLD"], rot=(0, 0, rz))


def spreader(b, P):
    hub = Vector((0, 0, 0.40))
    for ang in LEG_ANGLES:
        end = leg_point(ang, 0.36)
        tube(b, hub, end, 0.013, P["GRAPHITE"], segments=10)
        b.box(end, (0.05, 0.06, 0.05), P["BLACK"], rot=(0, 0, math.radians(ang)))
    b.cylinder((0, 0, 0.375), 0.05, 0.055, 0.055, P["BLACK"], segments=18)


def bowl(b, P):
    b.cylinder((0, 0, CROWN_Z - 0.04), 0.075, 0.125, 0.135, P["GRAPHITE"], segments=24)
    b.cylinder((0, 0, CROWN_Z + 0.035), 0.022, 0.142, 0.142, P["SILVER"], segments=24)
    for ang in LEG_ANGLES:
        b.box(leg_point(ang, 0.97), (0.075, 0.12, 0.07), P["GRAPHITE"], rot=(0, 0, math.radians(ang)))
    tube(b, (0, 0, CROWN_Z - 0.16), (0, 0, CROWN_Z - 0.04), 0.022, P["BLACK"])
    b.cylinder((0, 0, CROWN_Z - 0.20), 0.045, 0.05, 0.05, P["RUBBER"], segments=16)


# ── Head and camera ──────────────────────────────────────────────────

def fluid_head(b, P):
    b.cylinder((0, 0, PAN_Z - 0.04), 0.085, 0.108, 0.100, P["BLACK"], segments=28)
    b.cylinder((0, 0, PAN_Z + 0.045), 0.012, 0.104, 0.104, P["GOLD"], segments=28)
    b.box((0, 0.0, PAN_Z + 0.095), (0.17, 0.15, 0.08), P["GRAPHITE"])
    tube(b, (-0.125, 0, PAN_Z + 0.13), (0.125, 0, PAN_Z + 0.13), 0.072, P["BLACK"], segments=28)
    for sx in (-1, 1):
        tube(b, (sx * 0.125, 0, PAN_Z + 0.13), (sx * 0.150, 0, PAN_Z + 0.13), 0.046, P["SILVER"], segments=24)
        tube(b, (sx * 0.150, 0, PAN_Z + 0.13), (sx * 0.172, 0, PAN_Z + 0.13), 0.030, P["RUBBER"], segments=18)


def camera_plate(b, P):
    b.box((0, 0.0, PAN_Z + 0.205), (0.15, 0.30, 0.035), P["SILVER"])
    b.box((0, -0.04, PAN_Z + 0.232), (0.12, 0.40, 0.022), P["GRAPHITE"])


def pan_handles(b, P):
    for sx in (-1, 1):
        a = Vector((sx * 0.16, 0.0, PAN_Z + 0.12))
        m = Vector((sx * 0.22, 0.30, PAN_Z + 0.06))
        e = Vector((sx * 0.25, 0.50, PAN_Z - 0.01))
        tube(b, a, m, 0.015, P["SILVER"])
        tube(b, m, e, 0.015, P["SILVER"])
        tube(b, m.lerp(e, 0.35), e + (e - m) * 0.30, 0.025, P["RUBBER"], segments=16)
        # zoom demand on the right bar, focus demand on the left
        c = m.lerp(e, 0.15)
        b.box(c + Vector((0, 0, 0.025)), (0.06, 0.075, 0.05), P["BLACK"])
        b.box(c + Vector((0, 0, 0.055)), (0.022, 0.05, 0.012), P["RED" if sx > 0 else "SILVER"])


def camera_body(b, P):
    b.box((0, 0.04, 1.665), (0.22, 0.44, 0.25), P["BODY"])
    b.box((0, -0.19, 1.665), (0.20, 0.04, 0.23), P["GRAPHITE"])
    b.box((0, 0.265, 1.655), (0.20, 0.03, 0.22), P["BLACK"])
    b.box((0, 0.04, 1.535), (0.18, 0.36, 0.018), P["BLACK"])


def side_panels(b, P):
    for sx in (-1, 1):
        x = sx * 0.113
        b.box((x, 0.05, 1.67), (0.008, 0.36, 0.19), P["GRAPHITE"])
        for i in range(6):
            b.box((x + sx * 0.004, 0.12 + i * 0.022, 1.70), (0.004, 0.008, 0.10), P["BLACK"])
        for i in range(4):
            tube(b, (x, -0.07 + i * 0.03, 1.615), (x + sx * 0.014, -0.07 + i * 0.03, 1.615), 0.008, P["SILVER"], segments=10)
        b.box((x + sx * 0.003, 0.05, 1.772), (0.004, 0.34, 0.012), P["GOLD"])


def top_fittings(b, P):
    # carry handle
    for y in (-0.10, 0.16):
        b.box((0.035, y, 1.82), (0.035, 0.03, 0.065), P["BLACK"])
    b.box((0.035, 0.03, 1.862), (0.045, 0.34, 0.03), P["RUBBER"])
    # tally light
    b.box((0.035, -0.13, 1.892), (0.04, 0.05, 0.03), P["RED"])
    # microphone in its windscreen
    tube(b, (0.10, -0.06, 1.815), (0.10, -0.40, 1.815), 0.014, P["BLACK"])
    tube(b, (0.10, -0.24, 1.815), (0.10, -0.43, 1.815), 0.032, P["FOAM"], segments=18)
    b.box((0.085, -0.07, 1.80), (0.04, 0.05, 0.03), P["GRAPHITE"])


def viewfinder(b, P):
    tube(b, (-0.11, -0.05, 1.76), (-0.19, -0.02, 1.83), 0.014, P["BLACK"])
    b.box((-0.215, 0.02, 1.855), (0.20, 0.09, 0.13), P["BLACK"])
    b.box((-0.215, 0.068, 1.855), (0.165, 0.008, 0.10), P["SCREEN"])
    for dz in (-0.062, 0.062):
        b.box((-0.215, 0.095, 1.855 + dz), (0.19, 0.055, 0.008), P["RUBBER"])
    for dx in (-0.092, 0.092):
        b.box((-0.215 + dx, 0.095, 1.855), (0.008, 0.055, 0.13), P["RUBBER"])
    b.box((-0.135, -0.027, 1.905), (0.018, 0.012, 0.018), P["RED"])


def battery(b, P):
    b.box((0, 0.315, 1.665), (0.15, 0.072, 0.19), P["BLACK"])
    b.box((0, 0.353, 1.72), (0.11, 0.006, 0.025), P["GOLD"])
    for i in range(4):
        b.box((-0.036 + i * 0.024, 0.353, 1.615), (0.012, 0.006, 0.012), P["RED" if i == 0 else "SILVER"])
    tube(b, (0.07, 0.29, 1.76), (0.07, 0.33, 1.80), 0.010, P["SILVER"], segments=8)


def lens(b, P):
    tube(b, (0, -0.21, 1.66), (0, -0.30, 1.66), 0.092, P["SILVER"], segments=32)
    b.box((0, -0.43, 1.66), (0.245, 0.27, 0.225), P["BLACK"])
    b.box((0, -0.43, 1.66), (0.253, 0.06, 0.233), P["GRAPHITE"])
    b.box((0.135, -0.43, 1.63), (0.035, 0.20, 0.09), P["GRAPHITE"])     # servo housing
    tube(b, (0, -0.565, 1.66), (0, -0.66, 1.66), 0.105, P["BLACK"], segments=32)
    for y, r in ((-0.585, 0.112), (-0.63, 0.112)):
        for i in range(36):
            a = math.tau * i / 36
            b.box((math.cos(a) * r, y, 1.66 + math.sin(a) * r), (0.007, 0.028, 0.007), P["RUBBER"], rot=(0, -a, 0))
        tube(b, (0, y + 0.017, 1.66), (0, y - 0.017, 1.66), 0.109, P["GRAPHITE"], segments=36)
    tube(b, (0, -0.66, 1.66), (0, -0.70, 1.66), 0.118, P["BLACK"], segments=36)
    tube(b, (0, -0.695, 1.66), (0, -0.712, 1.66), 0.098, P["GLASS"], segments=36)
    tube(b, (0, -0.711, 1.66), (0, -0.714, 1.66), 0.045, P["BLACK"], segments=28)
    b.box((-0.028, -0.716, 1.70), (0.022, 0.002, 0.012), P["WHITE"], rot=(0, math.radians(35), 0))


def lens_hood(b, P):
    y0, y1 = -0.70, -0.86
    w0, h0, w1, h1 = 0.26, 0.23, 0.34, 0.27
    z = 1.66
    def quad(p, mat):
        verts = [b.bm.verts.new(v) for v in p]
        b.bm.faces.new(verts)
        b._tag(verts, mat)
    c0 = [(-w0 / 2, y0, z - h0 / 2), (w0 / 2, y0, z - h0 / 2), (w0 / 2, y0, z + h0 / 2), (-w0 / 2, y0, z + h0 / 2)]
    c1 = [(-w1 / 2, y1, z - h1 / 2), (w1 / 2, y1, z - h1 / 2), (w1 / 2, y1, z + h1 / 2), (-w1 / 2, y1, z + h1 / 2)]
    for i in range(4):
        j = (i + 1) % 4
        quad([c0[i], c0[j], c1[j], c1[i]], P["BLACK"])
        inner = lambda v: (v[0] * 0.96, v[1], z + (v[2] - z) * 0.96)
        quad([inner(c1[i]), inner(c1[j]), inner(c0[j]), inner(c0[i])], P["RUBBER"])
        tube(b, c1[i], c1[j], 0.007, P["GRAPHITE"], segments=8)
    b.box((0, -0.775, z + 0.128), (0.30, 0.15, 0.008), P["GRAPHITE"], rot=(math.radians(-8), 0, 0))


def cable(b, P):
    pts = [(-0.06, 0.34, 1.57), (-0.09, 0.40, 1.42), (-0.06, 0.22, 1.20), (-0.07, 0.06, 1.05),
           (-0.19, 0.11, 0.80), (-0.35, 0.21, 0.45), (-0.50, 0.30, 0.14), (-0.56, 0.40, 0.02), (-0.50, 0.72, 0.015)]
    for p, q in zip(pts, pts[1:]):
        tube(b, p, q, 0.011, P["RUBBER"], segments=8)


TRIPOD_PARTS = [("Feet", feet), ("LowerLegs", lower_legs), ("UpperLegs", upper_legs),
                ("Spreader", spreader), ("Bowl", bowl)]
HEAD_PARTS = [("FluidHead", fluid_head), ("CameraPlate", camera_plate), ("PanHandles", pan_handles), ("CameraBody", camera_body),
              ("SidePanels", side_panels), ("TopHandle_Mic", top_fittings), ("Viewfinder", viewfinder),
              ("Battery", battery), ("BoxLens", lens), ("LensHood", lens_hood), ("Cable", cable)]
BEVELLED = {"CameraBody": 0.012, "BoxLens": 0.008, "Viewfinder": 0.006, "Battery": 0.008, "FluidHead": 0.004}


def deck(b, P):
    z = DECK_Z
    w, d = DECK_W, DECK_D
    planks = 9
    pw = d / planks
    for i in range(planks):
        b.box((0, -d / 2 + pw * (i + 0.5), z - 0.02), (w, pw - 0.012, 0.04), P["ALU"])
    for sx in (-1, 1):
        b.box((sx * w / 2, 0, z - 0.05), (0.06, d + 0.06, 0.10), P["STEEL"])
    for sy in (-1, 1):
        b.box((0, sy * d / 2, z - 0.05), (w, 0.06, 0.10), P["STEEL"])
    for sx in (-1, 1):
        x = sx * (w / 2 - 0.08)
        for y, leg in ((-d / 2 + 0.08, DECK_LEG_FRONT), (d / 2 - 0.08, DECK_LEG_BACK)):
            b.box((x, y, z - 0.05 - leg / 2), (0.09, 0.09, leg), P["GALV"])
            b.box((x, y, z - 0.04 - leg), (0.24, 0.24, 0.03), P["STEEL"])
        tube(b, (x, -d / 2 + 0.08, z - DECK_LEG_FRONT), (x, d / 2 - 0.08, z - 0.12), 0.025, P["GALV"], segments=8)
    # hand rail: posts, top and knee rail; a gap at the back for the ladder
    posts = [(-w / 2, -d / 2), (0, -d / 2), (w / 2, -d / 2), (w / 2, 0), (w / 2, d / 2),
             (0.45, d / 2), (-0.45, d / 2), (-w / 2, d / 2), (-w / 2, 0)]
    for x, y in posts:
        b.box((x, y, z + 0.52), (0.045, 0.045, 1.05), P["STEEL"])
    runs = [((-w / 2, -d / 2), (w / 2, -d / 2)), ((w / 2, -d / 2), (w / 2, d / 2)), ((w / 2, d / 2), (0.45, d / 2)),
            ((-0.45, d / 2), (-w / 2, d / 2)), ((-w / 2, d / 2), (-w / 2, -d / 2))]
    for (ax, ay), (bx, by) in runs:
        for h, r in ((1.04, 0.028), (0.55, 0.018)):
            tube(b, (ax, ay, z + h), (bx, by, z + h), r, P["ALU"], segments=10)
        tube(b, (ax, ay, z + 0.06), (bx, by, z + 0.06), 0.022, P["GALV"], segments=6)


def make_part(name, fn, collection):
    """One part as its own object in `collection`."""
    b = kit.MeshBuilder()
    fn(b, mats())
    obj = bpy.data.objects.new(name, b.build("Mesh_" + name))
    collection.objects.link(obj)
    if name in BEVELLED:
        mod = obj.modifiers.new("Bevel", "BEVEL")
        mod.width, mod.segments, mod.limit_method = BEVELLED[name], 2, "ANGLE"
    return obj


def cam_number(collection):
    """CAM 1 on both side panels."""
    out = []
    for sx, name in ((1, "Label_R"), (-1, "Label_L")):
        curve = bpy.data.curves.new(name, type="FONT")
        curve.body, curve.size, curve.align_x, curve.align_y = "CAM 1", 0.055, "CENTER", "CENTER"
        curve.materials.append(mats()["WHITE"])
        obj = bpy.data.objects.new(name, curve)
        obj.location = (sx * 0.1195, -0.045, 1.71)
        obj.rotation_euler = (math.radians(90), 0, math.radians(90 * sx))
        collection.objects.link(obj)
        out.append(obj)
    return out


def join(objects, name, origin=(0, 0, 0)):
    """Bake the parts (modifiers and text too) into one mesh object."""
    dg = bpy.context.evaluated_depsgraph_get()
    builder = kit.MeshBuilder()
    for o in objects:
        me = bpy.data.meshes.new_from_object(o.evaluated_get(dg))
        me.transform(o.matrix_world)
        slot_to_mat = list(me.materials)
        before_v, before_f = len(builder.bm.verts), len(builder.bm.faces)
        builder.bm.from_mesh(me)
        builder.bm.faces.ensure_lookup_table()
        for f in list(builder.bm.faces)[before_f:]:
            mat = slot_to_mat[f.material_index] if slot_to_mat else None
            if mat not in builder.materials:
                builder.materials.append(mat)
            f.material_index = builder.materials.index(mat)
        bpy.data.meshes.remove(me)
    me = builder.build(name)
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    if any(origin):
        me.transform(__import__("mathutils").Matrix.Translation(-Vector(origin)))
        obj.location = origin
    return obj


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    col = bpy.data.collections.new("BroadcastCamera")
    bpy.context.scene.collection.children.link(col)
    tripod = [make_part(n, f, col) for n, f in TRIPOD_PARTS]
    head = [make_part(n, f, col) for n, f in HEAD_PARTS if n != "Cable"]
    tipped = [o for o in head if o.name != "FluidHead"] + cam_number(col)
    head = [o for o in head if o.name == "FluidHead"]
    tripod += [make_part("Cable", cable, col)]
    bpy.context.view_layer.update()
    t = join(tripod, "BroadcastTripod")
    h = join(head, "BroadcastCameraHead", origin=(0, 0, PAN_Z))
    h.parent = t
    tilt = join(tipped, "BroadcastCameraTilt", origin=(0, 0, TILT_Z))
    tilt.parent = h
    tilt.location = (0, 0, TILT_Z - PAN_Z)
    kit.export_glb([t, h, tilt], "broadcast_camera.glb")
    d = make_part("CameraDeck", deck, col)
    kit.export_glb([d], "camera_deck.glb")


if __name__ == "__main__":
    main()
