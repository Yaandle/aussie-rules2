"""Build 9 ("9thbuild"), step 1 of 2: a new .blend with the modelling guides
and a skeleton fitted to the reference turnaround. build_9thbuild_mesh.py
(step 2) models the body on it. See docs/BUILD9_MODEL.md.

Build 9 is the 2026-12-17 rebuild from the beginning: a new file, a new
mesh and a new skeleton whose proportions come from the reference
(docs/review/8thbuild/reference_turnaround.webp), not from Build 6. Builds
6, 7 and 8 matched the reference's shapes on Build 6's skeleton, and their
docs say plainly what that couldn't fix: the reference has shorter thighs
and arms, a higher knee and a bigger head. This file fixes that.

What it makes, in a NEW file (nothing else is opened for writing):

* Collection "Guides": the proportion guide (a head-sized cube arrayed
  eight times down -Z, wireframe, unselectable) and the three reference
  panels as image empties standing behind, beside and in front of the
  figure at the scale the skeleton was measured at, so the front, side and
  back ortho views show the model over its reference.
* Collection "Character": "Armature", appended from 8thbuild.blend (so it
  keeps every clip and every bone's orientation and roll) and then moved
  joint by joint to JOINTS below, each bone along its own old direction.
  A bone's rotation keys are in its own rest frame, so a bone that keeps
  its direction plays every clip exactly as before on a body of different
  lengths; the legs are IK-driven (iktarget/ikpole), so the feet still
  land where the clips put them. Plus a real neck: "neck" is split off the
  bottom of 6thbuild's long "head" bone, and every clip's head turn is
  shared half and half between the two (see split_head_turns).
* Limit Rotation constraints on the deform bones, as a posing aid in
  Blender (the export bakes visual keys and drops constraints; the game's
  limits are the ragdoll's, scripts/player/body_profile_9thbuild.json).

    blender --background --factory-startup --python tools/blender/build_9thbuild_rig.py -- --save
    blender assets/blender/9thbuild.blend --background --python tools/blender/build_9thbuild_mesh.py -- --save

Where the numbers come from: tools/blender/measure_reference.py prints the
silhouette of each reference panel per row (the figure is 907 px from the
hair to the soles in the front panel; 2.20 m here, Build 8's height, so a
player is the same size in the game and keeps its hitbox). Landmarks read
off it: chin 1.89 m, shoulder joint 1.72, elbow 1.39, wrist 1.13, crotch
1.00, knee 0.65, ankle 0.105, the hair's top 2.20.
"""

import math
import os
import sys

import bpy
from mathutils import Euler, Quaternion, Vector

REPO = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
SOURCE_BLEND = os.path.join(REPO, "assets", "blender", "8thbuild.blend")
OUT_BLEND = os.path.join(REPO, "assets", "blender", "9thbuild.blend")
REFERENCE = os.path.join(REPO, "docs", "review", "8thbuild", "reference_turnaround.webp")
PANEL_DIR = os.path.join(REPO, "docs", "review", "9thbuild")

## Height of the figure (soles to the top of the hair), metres. Build 8's.
HEIGHT = 2.20
## The reference's front panel: hair top and soles (px, of 1024), and the
## body's centre line (px, of the 512-wide panel). Side and back panels
## the same way. Used for the image empties only.
PANELS = {
	"front": {"index": 0, "top": 35.0, "ground": 942.0, "centre": 275.0},
	"side": {"index": 1, "top": 35.0, "ground": 945.0, "centre": 250.0},
	"back": {"index": 2, "top": 35.0, "ground": 942.0, "centre": 255.0},
}

## Joint positions (Blender: +X is the body's left, -Y forward, +Z up), for
## the left side; the right side mirrors them. Each bone is placed from its
## head (the joint), along its 8thbuild direction, to the next joint's
## distance; see fit_skeleton. Read off the reference (header).
JOINTS = {
	"pelvis": Vector((0.0, 0.020, 1.140)),
	"spine1": Vector((0.0, -0.010, 1.360)),
	"spine2": Vector((0.0, -0.005, 1.615)),
	"neck": Vector((0.0, 0.0, 1.800)),       # neck base, between the collarbones
	"head": Vector((0.0, 0.0, 1.905)),       # top of the neck (atlas), behind the jaw
	"head_tip": Vector((0.0, 0.0, 2.150)),
	"shoulder.l": Vector((0.085, 0.0, 1.765)),
	"upperarm.l": Vector((0.245, 0.0, 1.717)),
	"upperleg.l": Vector((0.120, 0.0, 1.080)),
}
## Bone lengths (m) where they're not set by the next joint.
LENGTHS = {
	"upperarm.l": 0.345,    # shoulder 1.72 to elbow 1.39 (the reference's arm hangs 14° out)
	"lowerarm.l": 0.258,    # elbow to wrist 1.13
	"hand.l": 0.130,        # wrist to knuckles; fingertips at 0.18
	"upperleg.l": 0.432,    # hip 1.08 to knee 0.65
	"foot.l": 0.270,        # ankle to the ball of the foot / toe box
}
## The shin reaches down to this height (the ankle joint).
ANKLE_Z = 0.105

## Limit Rotation (degrees, local X / Y / Z min-max) per deform bone: a
## posing aid only. Same ranges as the ragdoll's joints where it has one.
LIMITS = {
	"spine1": ((-35, 20), (-25, 25), (-20, 20)),
	"spine2": ((-35, 20), (-25, 25), (-20, 20)),
	"neck": ((-30, 40), (-40, 40), (-25, 25)),
	"head": ((-30, 30), (-40, 40), (-20, 20)),
	"lowerarm.l": ((-5, 140), (-80, 80), (0, 0)),
	"lowerleg.l": ((-135, 5), (0, 0), (0, 0)),
	"foot.l": ((-45, 35), (-15, 15), (-10, 10)),
}


def mirror_name(n):
	return n[:-2] + ".r" if n.endswith(".l") else n


def mirror_vec(v):
	return Vector((-v.x, v.y, v.z))


# ── scene ──────────────────────────────────────────────────────────────

def new_file():
	bpy.ops.wm.read_homefile(use_empty=True)
	sc = bpy.context.scene
	sc.unit_settings.system = 'METRIC'
	sc.unit_settings.length_unit = 'METERS'
	sc.render.fps = 30
	for name in ("Guides", "Character"):
		col = bpy.data.collections.new(name)
		sc.collection.children.link(col)
	return sc


def proportion_guide():
	"""A head-sized cube arrayed eight times down -Z: 8 heads to HEIGHT.
	The reference is ~7.5 heads (its head and hair are big); the guide
	shows the classic 8 against it, as the modelling brief asks."""
	head = HEIGHT / 8.0
	me = bpy.data.meshes.new("ProportionGuide")
	h = head * 0.5
	verts = [(x, y, z) for x in (-h, h) for y in (-h, h) for z in (-h, h)]
	faces = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
	me.from_pydata(verts, [], faces)
	ob = bpy.data.objects.new("ProportionGuide", me)
	bpy.data.collections["Guides"].objects.link(ob)
	ob.location = (0.0, 0.0, HEIGHT - h)
	arr = ob.modifiers.new("Heads", 'ARRAY')
	arr.count = 8
	arr.use_relative_offset = True
	arr.relative_offset_displace = (0.0, 0.0, -1.0)
	ob.display_type = 'WIRE'
	ob.hide_select = True
	ob.hide_render = True
	return ob


def reference_panels():
	"""The three reference panels as image empties at the figure's scale:
	front behind the body (seen from -Y), side to its right (seen from +X),
	back in front of it (seen from +Y)."""
	if not os.path.exists(REFERENCE):
		print("build_9thbuild_rig: no reference image at", REFERENCE)
		return
	os.makedirs(PANEL_DIR, exist_ok=True)
	img = bpy.data.images.load(REFERENCE, check_existing=True)
	w, h = img.size
	px = list(img.pixels)
	for name, p in PANELS.items():
		path = os.path.join(PANEL_DIR, "ref_%s.png" % name)
		if not os.path.exists(path):
			panel = bpy.data.images.new("ref_" + name, w // 3, h, alpha=False)
			x0 = p["index"] * (w // 3)
			out = [0.0] * ((w // 3) * h * 4)
			for y in range(h):
				src = (y * w + x0) * 4
				dst = y * (w // 3) * 4
				out[dst:dst + (w // 3) * 4] = px[src:src + (w // 3) * 4]
			panel.pixels = out
			panel.filepath_raw = path
			panel.file_format = 'PNG'
			panel.save()
			bpy.data.images.remove(panel)
		pim = bpy.data.images.load(path, check_existing=True)
		scale = HEIGHT / (p["ground"] - p["top"])        # m per px
		size = h * scale                                 # the panel's height in m (its long side)
		cz = (p["ground"] - h * 0.5) * scale             # the panel's centre, above the ground
		cx = ((w // 3) * 0.5 - p["centre"]) * scale      # and across
		e = bpy.data.objects.new("Ref_" + name, None)
		e.empty_display_type = 'IMAGE'
		e.data = pim
		e.empty_display_size = size
		e.empty_image_depth = 'BACK'
		e.show_empty_image_perspective = False
		e.color[3] = 0.5
		e.use_empty_image_alpha = True
		e.hide_select = True
		e.hide_render = True
		if name == "front":
			e.location = (cx, 1.2, cz)
			e.rotation_euler = (math.radians(90), 0.0, 0.0)
		elif name == "back":
			e.location = (-cx, -1.2, cz)
			e.rotation_euler = (math.radians(90), 0.0, math.radians(180))
		else:
			# Side panel: the figure faces the viewer's left; seen from +X,
			# the body's front (-Y) is on the viewer's left too.
			e.location = (-1.2, -cx, cz)
			e.rotation_euler = (math.radians(90), 0.0, math.radians(-90))
		bpy.data.collections["Guides"].objects.link(e)


# ── skeleton ───────────────────────────────────────────────────────────

def append_armature():
	with bpy.data.libraries.load(SOURCE_BLEND, link=False) as (src, dst):
		dst.objects = ["Armature"]
		dst.actions = list(src.actions)
	arm = dst.objects[0]
	bpy.data.collections["Character"].objects.link(arm)
	arm.animation_data_clear()
	return arm, dst.actions


def set_mode(ob, mode):
	"""mode_set with an explicit context: after read_homefile (and under
	the MCP server) the window context has no active object."""
	vl = bpy.context.view_layer
	vl.objects.active = ob
	ob.select_set(True)
	win = bpy.context.window_manager.windows[0] if bpy.context.window_manager.windows else None
	if win is not None:
		with bpy.context.temp_override(window=win, active_object=ob, object=ob, view_layer=vl):
			bpy.ops.object.mode_set(mode=mode)
	else:
		bpy.ops.object.mode_set(mode=mode)


def fit_skeleton(arm):
	"""Moves every bone to JOINTS/LENGTHS along its own 8thbuild direction
	(roll kept), splits a neck off the head, drops the stray pelvis.001."""
	set_mode(arm, 'EDIT')
	eb = arm.data.edit_bones

	# Every direction and roll is read before anything moves: moving a bone
	# drags its connected children's heads, which would turn them.
	rest = {b.name: ((b.tail - b.head).normalized(), b.roll) for b in eb}

	def dir_of(name):
		return rest[name]

	def place(name, head, length=None, tail=None):
		b = eb[name]
		d, roll = dir_of(name)
		b.use_connect = False
		b.head = head
		b.tail = tail if tail is not None else head + d * length
		b.roll = roll

	place("pelvis", JOINTS["pelvis"], tail=JOINTS["spine1"])
	place("spine1", JOINTS["spine1"], tail=JOINTS["spine2"])
	place("spine2", JOINTS["spine2"], tail=JOINTS["neck"])
	# The neck: a copy of the head bone's frame from the neck base to the
	# atlas, so the head's rest is the neck's rest turned by nothing.
	head = eb["head"]
	roll = head.roll
	neck = eb.new("neck")
	neck.head = JOINTS["neck"]
	neck.tail = JOINTS["head"]
	neck.roll = roll
	neck.parent = eb["spine2"]
	neck.use_deform = True
	head.use_connect = False
	head.parent = neck
	head.head = JOINTS["head"]
	head.tail = JOINTS["head_tip"]
	head.roll = roll

	for side in (".l", ".r"):
		m = (lambda v: v) if side == ".l" else mirror_vec
		n = lambda s: s[:-2] + side
		place(n("shoulder.l"), m(JOINTS["shoulder.l"]), tail=m(JOINTS["upperarm.l"]))
		place(n("upperarm.l"), m(JOINTS["upperarm.l"]), LENGTHS["upperarm.l"])
		place(n("lowerarm.l"), eb[n("upperarm.l")].tail.copy(), LENGTHS["lowerarm.l"])
		place(n("hand.l"), eb[n("lowerarm.l")].tail.copy(), LENGTHS["hand.l"])
		place(n("upperleg.l"), m(JOINTS["upperleg.l"]), LENGTHS["upperleg.l"])
		knee = eb[n("upperleg.l")].tail.copy()
		d, _ = dir_of(n("lowerleg.l"))
		place(n("lowerleg.l"), knee, (knee.z - ANKLE_Z) / -d.z)
		ankle = eb[n("lowerleg.l")].tail.copy()
		place(n("foot.l"), ankle, LENGTHS["foot.l"])
		# The IK helpers keep their offsets from the joints they serve.
		tgt = eb["iktarget" + side]
		off = tgt.tail - tgt.head
		tgt.head = ankle
		tgt.tail = ankle + off
		pole = eb["ikpole" + side]
		off = pole.tail - pole.head
		pole.head = Vector((knee.x, pole.head.y, knee.z))
		pole.tail = pole.head + off

	stray = eb.get("pelvis.001")
	if stray is not None:
		eb.remove(stray)
	set_mode(arm, 'OBJECT')
	arm.pose.bones["neck"].rotation_mode = arm.pose.bones["head"].rotation_mode


def fcurves_of(action):
	"""Blender 4.4+ keeps an action's curves in layered channelbags."""
	try:
		return list(action.fcurves)
	except AttributeError:
		out = []
		for layer in action.layers:
			for strip in layer.strips:
				for cb in strip.channelbags:
					out += list(cb.fcurves)
		return out


def channelbag(action, arm):
	try:
		return action.fcurves, None
	except AttributeError:
		pass
	from bpy_extras import anim_utils
	slot = action.slots[0] if len(action.slots) else action.slots.new(id_type='OBJECT', name=arm.name)
	cb = anim_utils.action_ensure_channelbag_for_slot(action, slot)
	return cb.fcurves, cb


def split_head_turns(arm, actions):
	"""6thbuild's head bone turned from the base of the neck. Build 9 has a
	neck, and the same head turn is now shared: the neck takes half the
	rotation and the head the other half about its own (identical) frame,
	so the face ends up pointing exactly where the clip pointed it but the
	neck bends instead of the skull swinging on a stiff post. Keyed per
	frame over each clip's range (the clips are 8-73 frames)."""
	for act in actions:
		curves = [fc for fc in fcurves_of(act) if fc.data_path == 'pose.bones["head"].rotation_euler']
		if not curves:
			continue
		f0, f1 = int(act.frame_range[0]), int(act.frame_range[1])
		by_axis = {fc.array_index: fc for fc in curves}
		frames = list(range(f0, f1 + 1))
		turns = []
		for f in frames:
			e = Euler((by_axis[i].evaluate(f) if i in by_axis else 0.0 for i in range(3)), 'XYZ')
			q = e.to_quaternion()
			half = Quaternion().slerp(q, 0.5)
			turns.append(half.to_euler('XYZ'))
		fcs, _ = channelbag(act, arm)
		for fc in curves:
			fcs.remove(fc)
		for bone in ("neck", "head"):
			path = 'pose.bones["%s"].rotation_euler' % bone
			for i in range(3):
				fc = fcs.new(path, index=i, group_name=bone) if _supports_group(fcs) else fcs.new(path, index=i)
				fc.keyframe_points.add(len(frames))
				for k, (f, e) in enumerate(zip(frames, turns)):
					kp = fc.keyframe_points[k]
					kp.co = (f, e[i])
					kp.interpolation = 'LINEAR'
				fc.update()


def _supports_group(fcs):
	try:
		fcs.new.__doc__
		return "group_name" in (fcs.new.__doc__ or "")
	except Exception:
		return False


def drop_stray_curves(arm, actions):
	for act in actions:
		fcs, _ = channelbag(act, arm)
		for fc in [fc for fc in fcurves_of(act) if '"pelvis.001"' in fc.data_path]:
			fcs.remove(fc)


def stash_actions(arm, actions):
	"""Each clip on its own NLA track, as 8thbuild has them, so the
	exporter (and Blender's action editor) sees them all."""
	ad = arm.animation_data_create()
	for act in sorted(actions, key=lambda a: a.name):
		act.use_fake_user = True
		tr = ad.nla_tracks.new()
		tr.name = act.name
		st = tr.strips.new(act.name, int(act.frame_range[0]), act)
		tr.mute = True
		try:
			if len(act.slots):
				st.action_slot = act.slots[0]
		except AttributeError:
			pass
	ad.action = None


def limit_constraints(arm):
	for base, axes in LIMITS.items():
		for name in {base, mirror_name(base)}:
			pb = arm.pose.bones.get(name)
			if pb is None:
				continue
			c = pb.constraints.new('LIMIT_ROTATION')
			c.name = "Limit (posing aid)"
			c.owner_space = 'LOCAL'
			for ax, (lo, hi) in zip("xyz", axes):
				setattr(c, "use_limit_" + ax, True)
				setattr(c, "min_" + ax, math.radians(lo))
				setattr(c, "max_" + ax, math.radians(hi))


def build():
	new_file()
	proportion_guide()
	reference_panels()
	arm, actions = append_armature()
	fit_skeleton(arm)
	drop_stray_curves(arm, actions)
	split_head_turns(arm, actions)
	stash_actions(arm, actions)
	limit_constraints(arm)
	return arm


if __name__ == "__main__":
	build()
	argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	if "--save" in argv:
		bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
		print("build_9thbuild_rig: saved", OUT_BLEND)
