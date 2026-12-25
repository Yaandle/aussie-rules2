"""Build 9's review renders: the model front, side and back at the
reference turnaround's own scale and framing, in the reference's kit
colours, and its silhouette in white for build_9thbuild_check.py's
overlap score. See docs/BUILD9_MODEL.md.

    blender assets/blender/9thbuild.blend --background --python tools/blender/render_9thbuild_review.py -- OUT_DIR [--clip=idle --frame=20] [--rest]

Writes OUT_DIR/{front,side,back}.png (shaded) and OUT_DIR/{front,side,back}_mask.png
(silhouette). Orthographic: the reference's own camera is a long lens, so
the only thing ortho misses is its feet looking a little bigger (they're
nearer the lens).
"""

import math
import os
import sys

import bpy
from mathutils import Vector

## As build_9thbuild_rig.PANELS: px of the 512 x 1024 panel.
PANELS = {
	"front": {"top": 35.0, "ground": 942.0, "centre": 275.0, "yaw": 0.0},
	"side": {"top": 35.0, "ground": 945.0, "centre": 272.0, "yaw": 90.0},
	"back": {"top": 35.0, "ground": 942.0, "centre": 255.0, "yaw": 180.0},
}
HEIGHT = 2.20
W, H = 512, 1024


def pose(clip, frame):
	arm = bpy.data.objects["Armature"]
	ad = arm.animation_data_create()
	for tr in ad.nla_tracks:
		tr.mute = True
	if clip is None:
		ad.action = None
		for pb in arm.pose.bones:
			pb.location = (0, 0, 0)
			pb.rotation_euler = (0, 0, 0)
			pb.rotation_quaternion = (1, 0, 0, 0)
		bpy.context.scene.frame_set(1)
		return
	act = bpy.data.actions[clip]
	ad.action = act
	try:
		if len(act.slots):
			ad.action_slot = act.slots[0]
	except AttributeError:
		pass
	bpy.context.scene.frame_set(frame)


## The reference's stance on top of a clip frame: arms a little further
## out from the body, feet a little apart. Degrees about the forward axis.
## The upper arms took 12 here until the idle itself held them off the body
## (fix_9thbuild_arm_clearance.py pushes them clear of the hem), which is
## the reference's gap already.
STANCE = {"upperarm": 0.0, "lowerarm": 4.0, "upperleg": 3.5}
## Each foot this much further out (m): the reference stands with its
## ankles ~0.42 m apart, the idle ~0.27.
STANCE_FEET = 0.07


def reference_stance(clip, frame):
	"""Freeze a clip frame into the pose (no action, so a render doesn't
	re-evaluate it away), then open the arms and feet to the reference's
	stance."""
	pose(clip, frame)
	arm = bpy.data.objects["Armature"]
	bpy.context.view_layer.update()
	held = {pb.name: (pb.location.copy(), pb.rotation_euler.copy(), pb.rotation_quaternion.copy()) for pb in arm.pose.bones}
	arm.animation_data.action = None
	for pb in arm.pose.bones:
		pb.location, pb.rotation_euler, pb.rotation_quaternion = held[pb.name]
	bpy.context.view_layer.update()
	from mathutils import Matrix
	for base, deg in STANCE.items():
		for side, sign in (("l", -1.0), ("r", 1.0)):
			pb = arm.pose.bones["%s.%s" % (base, side)]
			pivot = pb.head.copy()
			R = Matrix.Translation(pivot) @ Matrix.Rotation(math.radians(sign * deg), 4, 'Y') @ Matrix.Translation(-pivot)
			pb.matrix = R @ pb.matrix
			bpy.context.view_layer.update()
	# The IK targets move with the feet so the legs don't snap back.
	for side, sign in (("l", 1.0), ("r", -1.0)):
		for helper in ("iktarget.", "ikpole."):
			t = arm.pose.bones[helper + side]
			t.location.x += sign * STANCE_FEET
	bpy.context.view_layer.update()


def camera(name):
	p = PANELS[name]
	s = HEIGHT / (p["ground"] - p["top"])
	cam = bpy.data.objects.get("ReviewCam")
	if cam is None:
		cam = bpy.data.objects.new("ReviewCam", bpy.data.cameras.new("ReviewCam"))
		bpy.context.scene.collection.objects.link(cam)
	cam.data.type = 'ORTHO'
	cam.data.ortho_scale = H * s
	cz = (p["ground"] - H * 0.5) * s
	cx = -(p["centre"] - W * 0.5) * s       # the body sits this far right of the frame's centre
	yaw = math.radians(p["yaw"])
	# Front: the camera at -Y looking +Y; side: at +X looking -X (the body
	# faces the viewer's left); back: at +Y.
	dist = 6.0
	if name == "front":
		cam.location = (cx, -dist, cz)
		cam.rotation_euler = (math.radians(90), 0.0, 0.0)
	elif name == "side":
		cam.location = (dist, -cx, cz)
		cam.rotation_euler = (math.radians(90), 0.0, math.radians(90))
	else:
		cam.location = (-cx, dist, cz)
		cam.rotation_euler = (math.radians(90), 0.0, math.radians(180))
	bpy.context.scene.camera = cam
	return cam


def setup(mask):
	sc = bpy.context.scene
	sc.render.engine = 'BLENDER_WORKBENCH'
	sc.render.resolution_x = W
	sc.render.resolution_y = H
	sc.render.resolution_percentage = 100
	sc.render.film_transparent = False
	sh = sc.display.shading
	if mask:
		sh.light = 'FLAT'
		sh.color_type = 'SINGLE'
		sh.single_color = (1.0, 1.0, 1.0)
		sh.background_type = 'VIEWPORT'
		sh.background_color = (0.0, 0.0, 0.0)
		sh.show_shadows = False
		sh.show_cavity = False
		sh.show_object_outline = False
	else:
		eevee(sc)
	sc.view_settings.view_transform = 'Standard'
	for ob in bpy.data.objects:
		if ob.type == 'MESH':
			show = ob.name in ("B9_Body", "B9_Hair")
			ob.hide_render = not show


def eevee(sc):
	"""A warm low sun from the front-left and a sky fill, like the
	reference's light."""
	for eng in ('BLENDER_EEVEE', 'BLENDER_EEVEE_NEXT'):
		try:
			sc.render.engine = eng
			break
		except TypeError:
			continue
	world = bpy.data.worlds.get("ReviewWorld") or bpy.data.worlds.new("ReviewWorld")
	world.use_nodes = True
	bg = world.node_tree.nodes.get("Background")
	bg.inputs["Color"].default_value = (0.42, 0.58, 0.80, 1.0)
	bg.inputs["Strength"].default_value = 0.9
	sc.world = world
	sun = bpy.data.objects.get("ReviewSun")
	if sun is None:
		sun = bpy.data.objects.new("ReviewSun", bpy.data.lights.new("ReviewSun", 'SUN'))
		sc.collection.objects.link(sun)
	sun.data.energy = 3.2
	sun.data.color = (1.0, 0.93, 0.82)
	sun.data.angle = math.radians(3.0)
	sun.rotation_euler = (math.radians(55), 0.0, math.radians(-35))
	sc.view_settings.view_transform = 'AgX'


def closeups(out_dir):
	"""A three-quarter view of the whole figure and one of the head, in
	perspective, for detail (hands, face, boots) that the ortho panels
	don't show."""
	sc = bpy.context.scene
	cam = bpy.data.objects.get("ReviewCam")
	cam.data.type = 'PERSP'
	eevee(sc)
	for name, loc, target, lens, res in (
		("three_quarter", (1.9, -3.4, 1.35), (0.0, 0.0, 1.08), 50, (900, 1400)),
		("head", (0.55, -1.05, 2.07), (0.0, 0.0, 2.0), 85, (900, 900)),
		("profile", (1.2, -0.02, 2.02), (0.0, -0.02, 2.0), 85, (900, 900)),
		("hand", (1.0, -0.9, 1.15), (0.36, 0.0, 1.08), 85, (900, 900)),
		("boot", (0.75, -0.9, 0.35), (0.12, -0.08, 0.10), 70, (900, 900)),
		("boot_side", (1.55, -0.06, 0.30), (0.10, -0.06, 0.15), 70, (900, 700)),
		("boot_front", (0.10, -1.5, 0.40), (0.0, -0.05, 0.15), 70, (900, 700)),
		("head_34", (0.62, -0.86, 2.08), (0.0, 0.0, 2.03), 85, (900, 900)),
		("legs", (0.9, -2.7, 0.75), (0.0, 0.0, 0.62), 60, (900, 1200)),
	):
		cam.location = loc
		d = Vector(target) - Vector(loc)
		cam.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
		cam.data.lens = lens
		sc.render.resolution_x, sc.render.resolution_y = res
		sc.render.filepath = os.path.join(out_dir, name + ".png")
		bpy.ops.render.render(write_still=True)
	sc.render.resolution_x, sc.render.resolution_y = W, H


## The deformation sheet: poses that bend the joints hardest, each from
## two sides, framed on the posed body's bounds.
SHEET = [("run_fwd_l", 9), ("run_back_l", 5), ("knocked_back", 24), ("hit_out", 7),
	("smothered", 4), ("getup_face_down", 14), ("mark_aggressive", 12), ("tackled", 16),
	("kick", 15), ("smother_dive", 11)]


def pose_sheet(out_dir, poses=SHEET):
	"""One EEVEE render per pose and side (front-left, back-right), for
	judging the knees, armpits, crotch and shoulders by eye; the strain
	numbers in build_9thbuild_check.py say where to look."""
	os.makedirs(out_dir, exist_ok=True)
	sc = bpy.context.scene
	camera("front")
	setup(False)
	cam = bpy.data.objects.get("ReviewCam")
	cam.data.type = 'PERSP'
	cam.data.lens = 50
	body = bpy.data.objects["B9_Body"]
	for clip, frame in poses:
		pose(clip, frame)
		dg = bpy.context.evaluated_depsgraph_get()
		ev = body.evaluated_get(dg)
		me = ev.to_mesh()
		lo = Vector((min(v.co[i] for v in me.vertices) for i in range(3)))
		hi = Vector((max(v.co[i] for v in me.vertices) for i in range(3)))
		ev.to_mesh_clear()
		mid = (lo + hi) / 2
		size = max((hi - lo).length, 1.0)
		for side, d in (("a", Vector((0.55, -1.0, 0.25))), ("b", Vector((-0.6, 1.0, 0.3)))):
			cam.location = mid + d.normalized() * size * 1.25
			cam.rotation_euler = (mid - cam.location).to_track_quat('-Z', 'Y').to_euler()
			sc.render.resolution_x, sc.render.resolution_y = 700, 700
			sc.render.filepath = os.path.join(out_dir, "%s_%d_%s.png" % (clip, frame, side))
			bpy.ops.render.render(write_still=True)
	sc.render.resolution_x, sc.render.resolution_y = W, H


def render_all(out_dir, clip, frame, close=False):
	os.makedirs(out_dir, exist_ok=True)
	if clip is None:
		pose(None, 1)
	else:
		reference_stance(clip, frame)
	for name in PANELS:
		camera(name)
		for mask in (False, True):
			setup(mask)
			bpy.context.scene.render.filepath = os.path.join(out_dir, name + ("_mask" if mask else "") + ".png")
			bpy.ops.render.render(write_still=True)
	if close:
		closeups(out_dir)


if __name__ == "__main__":
	argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	out = argv[0] if argv else os.path.join(os.path.dirname(bpy.data.filepath), "..", "..", "docs", "review", "9thbuild")
	clip, frame = "idle", 20
	for a in argv[1:]:
		if a.startswith("--clip="):
			clip = a.split("=", 1)[1]
		if a.startswith("--frame="):
			frame = int(a.split("=", 1)[1])
		if a == "--rest":
			clip = None
	render_all(os.path.abspath(out), clip, frame, close="--close" in argv)
