"""Build 10 ("10thbuild"), step 1: a new .blend with the guides and the
skeleton. build_10thbuild_mesh.py (step 2) models the body on it. See
docs/BUILD10_MODEL.md.

The armature and every clip come from 8thbuild.blend and are refitted with
Build 9's own functions (build_9thbuild_rig.fit_skeleton and friends) to
Build 10's joints (build10_common.py). On top of that it adds:

* ten finger bones per hand (thumb to pinky, two each), each rolled so its
  local Z is the palm's normal: +X curls it into the palm on both hands;
* corrective bones, posed at runtime by scripts/player/body_correctives.gd:
  "elbowfix" and "kneefix" turn half as far as the joint, which keeps the
  point of a bent elbow or knee and its volume; "forearmtwist" takes half the
  wrist's twist; "biceps" swells as the arm bends. No clip keys them.

    blender --background --factory-startup --python tools/blender/build_10thbuild_rig.py -- --save
    blender assets/blender/10thbuild.blend --background --python tools/blender/build_10thbuild_mesh.py -- --save
"""

import os
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build10_common as common          # noqa: E402
import build_9thbuild_rig as rig9        # noqa: E402

REPO = rig9.REPO
OUT_BLEND = os.path.join(REPO, "assets", "blender", "10thbuild.blend")

rig9.JOINTS = common.JOINTS
rig9.LENGTHS = common.LENGTHS
rig9.ANKLE_Z = common.ANKLE_Z
rig9.HEIGHT = common.HEIGHT
## No reference turnaround of its own: no image panels.
rig9.REFERENCE = os.path.join(REPO, "none")


def add_extra_bones(arm):
	rig9.set_mode(arm, 'EDIT')
	eb = arm.data.edit_bones

	def add(name, head, tail, parent, roll=0.0, normal=None):
		b = eb.new(name)
		b.head = head
		b.tail = tail
		b.parent = eb[parent]
		b.use_connect = False
		b.use_deform = True
		if normal is not None:
			b.align_roll(normal)
		else:
			b.roll = roll
		return b

	for side in (".l", ".r"):
		upper, lower, hand = eb["upperarm" + side], eb["lowerarm" + side], eb["hand" + side]
		thigh, shin = eb["upperleg" + side], eb["lowerleg" + side]
		wrist, tip = hand.head.copy(), hand.tail.copy()
		_h, _t, n = common.hand_frame(wrist, tip)
		for name in ("thumb",) + common.FINGERS:
			chain = common.finger_chain(wrist, tip, name)
			# Two bones: the first segment, then the rest of the finger.
			add(name + "1" + side, chain[0], chain[1], "hand" + side, normal=n)
			add(name + "2" + side, chain[1], chain[3], name + "1" + side, normal=n)
		d = (lower.tail - lower.head).normalized()
		add("elbowfix" + side, lower.head.copy(), lower.head + d * 0.08, "upperarm" + side, roll=lower.roll)
		add("forearmtwist" + side, lower.head.lerp(lower.tail, 0.55), lower.tail.copy(),
			"lowerarm" + side, roll=lower.roll)
		d = (shin.tail - shin.head).normalized()
		add("kneefix" + side, shin.head.copy(), shin.head + d * 0.10, "upperleg" + side, roll=shin.roll)
		d = upper.tail - upper.head
		add("biceps" + side, upper.head + d * 0.55, upper.head + d * 0.85, "upperarm" + side, roll=upper.roll)
	rig9.set_mode(arm, 'OBJECT')
	for pb in arm.pose.bones:
		if pb.name.split(".")[0].rstrip("12") in ("thumb", "index", "middle", "ring", "pinky"):
			pb.rotation_mode = 'XYZ'


def build():
	rig9.new_file()
	arm, actions = rig9.append_armature()
	rig9.fit_skeleton(arm)
	rig9.drop_stray_curves(arm, actions)
	rig9.split_head_turns(arm, actions)
	add_extra_bones(arm)
	rig9.stash_actions(arm, actions)
	rig9.limit_constraints(arm)
	return arm


if __name__ == "__main__":
	arm = build()
	b = arm.data.bones
	for n in ("pelvis", "spine1", "spine2", "neck", "head", "shoulder.l", "upperarm.l", "lowerarm.l",
			"hand.l", "upperleg.l", "lowerleg.l", "foot.l"):
		h, t = b[n].head_local, b[n].tail_local
		print("JOINT %-11s head %7.3f %7.3f %7.3f  tail %7.3f %7.3f %7.3f" % (n, *h, *t))
	argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
	if "--save" in argv:
		bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
		print("build_10thbuild_rig: saved", OUT_BLEND)
