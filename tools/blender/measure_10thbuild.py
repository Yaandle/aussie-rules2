"""Build 10's numbers for the game, measured from its mesh at rest:

    blender assets/blender/10thbuild.blend --background --python tools/blender/measure_10thbuild.py

prints ArmGuard.TRUNKS' rings (scripts/player/arm_guard.gd: [height, half
width, front depth, back depth, centre z, squareness] in the skeleton's
rest space, front +Z) and BodyProfile.SPANS' joint lengths
(scripts/player/body_profile.gd).
"""

import bpy
from mathutils import Vector

HEIGHTS = [1.000, 1.045, 1.085, 1.150, 1.250, 1.360, 1.460, 1.555, 1.640]
TRUNK_BONES = {"pelvis", "spine1", "spine2", "neck"}
LEG_BONES = {"upperleg.l", "upperleg.r"}


def main():
	ob = bpy.data.objects["B10_Body"]
	arm = ob.find_armature()
	names = {g.index: g.name for g in ob.vertex_groups}
	verts = []
	for v in ob.data.vertices:
		if not v.groups:
			continue
		best = max(v.groups, key=lambda g: g.weight)
		bone = names[best.group]
		# The hips' outside is weighted to the thighs: it belongs to the
		# trunk here, down to where the shorts' legs part.
		if bone in TRUNK_BONES or (bone in LEG_BONES and v.co.z > 0.985):
			verts.append(ob.matrix_world @ v.co)
	bm_co = verts
	# Ring by ring: the outermost surface within a slice.
	polys = ob.data.polygons
	index_ok = set()
	for i, v in enumerate(ob.data.vertices):
		if v.groups and names[max(v.groups, key=lambda g: g.weight).group] in TRUNK_BONES | LEG_BONES:
			index_ok.add(i)
	edges = [(e.vertices[0], e.vertices[1]) for e in ob.data.edges
		if e.vertices[0] in index_ok and e.vertices[1] in index_ok]
	co = [ob.matrix_world @ v.co for v in ob.data.vertices]
	print("RINGS")
	for h in HEIGHTS:
		cut = []
		for a, b in edges:
			pa, pb = co[a], co[b]
			if (pa.z - h) * (pb.z - h) <= 0.0 and abs(pa.z - pb.z) > 1e-6:
				cut.append(pa.lerp(pb, (h - pa.z) / (pb.z - pa.z)))
		if not cut:
			print("  # nothing at", h)
			continue
		half = max(abs(p.x) for p in cut)
		# Blender front is -Y, the skeleton's rest space front is +Z.
		front = max(-p.y for p in cut)
		back = min(-p.y for p in cut)
		centre = (front + back) * 0.5
		print("		[%.3f, %.3f, %.3f, %.3f, %.3f, 2.6]," % (h, half, front - centre, centre - back, centre))
	bones = arm.data.bones

	def length(a, b):
		return (bones[a].head_local - bones[b].head_local).length

	print("SPANS")
	print("  upperarm %.3f lowerarm %.3f hand->tip %.3f" % (length("upperarm.l", "lowerarm.l"),
		length("lowerarm.l", "hand.l"), length("hand.l", "middle2.l") + 0.056))
	print("  upperleg %.3f lowerleg %.3f" % (length("upperleg.l", "lowerleg.l"), length("lowerleg.l", "foot.l")))
	print("  head bone z %.3f neck z %.3f tip %.3f" % (bones["head"].head_local.z, bones["neck"].head_local.z,
		max((ob.matrix_world @ v.co).z for v in bpy.data.objects["B10_Hair"].data.vertices)))
	print("  spine1 z %.3f spine2 z %.3f pelvis z %.3f" % (bones["spine1"].head_local.z,
		bones["spine2"].head_local.z, bones["pelvis"].head_local.z))


main()
