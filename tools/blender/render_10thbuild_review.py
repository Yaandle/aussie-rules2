"""Build 10's review renders. See docs/BUILD10_MODEL.md.

    blender assets/blender/10thbuild.blend --background --python tools/blender/render_10thbuild_review.py -- OUT_DIR [--views=front,side] [--clip=idle --frame=20]

Views: front, side, back, quarter (full figure); face, face_q, face_side,
hand, torso, legs, boots (close). Without --clip the rest pose. EEVEE, a
three-point light, the Blender preview of the kit.
"""

import math
import os
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from render_9thbuild_review import pose           # noqa: E402

## name: (target, yaw degrees from the front, pitch, ortho height, width px, height px)
VIEWS = {
	"front": ((0.0, 0.0, 1.10), 0, 0, 2.34, 760, 1100),
	"side": ((0.0, 0.0, 1.10), 90, 0, 2.34, 560, 1100),
	"back": ((0.0, 0.0, 1.10), 180, 0, 2.34, 760, 1100),
	"quarter": ((0.0, 0.0, 1.10), 35, 6, 2.34, 760, 1100),
	"face": ((0.0, -0.06, 2.01), 0, 0, 0.40, 800, 800),
	"face_q": ((0.0, -0.04, 2.01), 38, 4, 0.42, 800, 800),
	"face_side": ((0.0, -0.02, 2.01), 90, 0, 0.42, 800, 800),
	"head_back": ((0.0, 0.02, 2.0), 160, 8, 0.48, 800, 800),
	"hand": ((0.70, -0.03, 1.17), 30, 0, 0.34, 800, 800),
	"hand_b": ((0.68, -0.03, 1.17), -60, 0, 0.34, 800, 800),
	"torso": ((0.0, 0.0, 1.52), 28, 4, 0.92, 900, 900),
	"back_torso": ((0.0, 0.0, 1.52), 200, 4, 0.92, 900, 900),
	"legs": ((0.0, 0.0, 0.62), 25, 4, 1.20, 700, 1000),
	"boots": ((0.12, -0.05, 0.09), 50, 14, 0.46, 800, 600),
}


def lights(sc):
	world = bpy.data.worlds.get("Review") or bpy.data.worlds.new("Review")
	sc.world = world
	world.use_nodes = True
	bg = world.node_tree.nodes["Background"]
	bg.inputs[0].default_value = (0.20, 0.215, 0.24, 1.0)
	bg.inputs[1].default_value = 1.0
	for name, energy, colour, rot in (("Key", 2.9, (1.0, 0.95, 0.88), (52, 0, -38)),
			("Fill", 0.9, (0.80, 0.86, 1.0), (70, 0, 55)), ("Rim", 2.2, (0.92, 0.95, 1.0), (58, 0, 158))):
		ob = bpy.data.objects.get("Review" + name)
		if ob is None:
			ob = bpy.data.objects.new("Review" + name, bpy.data.lights.new("Review" + name, 'SUN'))
			sc.collection.objects.link(ob)
		ob.data.energy = energy
		ob.data.color = colour
		ob.data.angle = math.radians(20)
		ob.rotation_euler = [math.radians(a) for a in rot]
	return [bpy.data.objects["Review" + n] for n in ("Key", "Fill", "Rim")]


def render(out_dir, views, clip=None, frame=1, prefix=""):
	sc = bpy.context.scene
	for col in sc.collection.children:
		if col.name == "Guides":
			col.hide_render = True
	for ob in sc.objects:
		if ob.type == 'ARMATURE':
			ob.hide_render = True
	pose(clip, frame)
	for engine in ('BLENDER_EEVEE', 'BLENDER_EEVEE_NEXT'):
		try:
			sc.render.engine = engine
			break
		except TypeError:
			continue
	sc.view_settings.view_transform = 'Standard'
	sc.render.film_transparent = False
	sun = lights(sc)
	cam = bpy.data.objects.get("ReviewCam")
	if cam is None:
		cam = bpy.data.objects.new("ReviewCam", bpy.data.cameras.new("ReviewCam"))
		sc.collection.objects.link(cam)
	cam.data.type = 'ORTHO'
	sc.camera = cam
	os.makedirs(out_dir, exist_ok=True)
	for name in views:
		target, yaw, pitch, height, w, h = VIEWS[name]
		target = Vector(target)
		y, p = math.radians(yaw), math.radians(pitch)
		back = Vector((math.sin(y) * math.cos(p), -math.cos(y) * math.cos(p), math.sin(p)))
		cam.location = target + back * 5.0
		cam.rotation_euler = (math.radians(90) - p, 0.0, y)
		cam.data.ortho_scale = height if h >= w else height * w / h
		# The lights turn with the camera, so every view is lit alike.
		for ob, base in zip(sun, ((52, 0, -38), (70, 0, 55), (58, 0, 158))):
			ob.rotation_euler = (math.radians(base[0]), 0.0, math.radians(base[2]) + y)
		sc.render.resolution_x, sc.render.resolution_y = w, h
		sc.render.filepath = os.path.join(out_dir, prefix + name + ".png")
		bpy.ops.render.render(write_still=True)


if __name__ == "__main__":
	argv = sys.argv[sys.argv.index("--") + 1:]
	opts = dict(a[2:].split("=", 1) for a in argv[1:] if a.startswith("--") and "=" in a)
	render(argv[0], opts.get("views", "front,side,back,quarter").split(","), opts.get("clip"),
		int(opts.get("frame", 1)))
