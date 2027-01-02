"""Build 10, step 3: keep the arms out of the body in every exported clip,
with Build 9's own method (fix_9thbuild_arm_clearance.py). Run after
build_10thbuild_mesh.py and before export_build.py.

    blender assets/blender/10thbuild.blend --background --python tools/blender/fix_10thbuild_arm_clearance.py [-- --only=idle,walk]

What differs from Build 9's run:
  * the body is B10_Body, and its finger and corrective bones count as the
    arm they sit on;
  * the deepest-point search only asks the winding number of candidates from
    the deepest down (Build 10's body is four times the triangles: testing
    every candidate took over an hour), which gives the same answer;
  * the file is saved after each clip, and a clip already done is skipped, so
    a stopped run carries on;
  * getup_face_down and getup_roll are left as authored. A man pushing himself
    off the turf has his arms under his chest, and the method only turns the
    upper arm: on the face-down one it swung them 61 degrees and cleared
    nothing (120 mm in before and after).
"""

import os
import sys

import bpy

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import arm_clearance as ac                  # noqa: E402
import fix_9thbuild_arm_clearance as fix    # noqa: E402

PART_OF = {"forearmtwist": "lowerarm", "elbowfix": "lowerarm", "biceps": "upperarm"}
for finger in ("thumb", "index", "middle", "ring", "pinky"):
	PART_OF[finger + "1"] = "hand"
	PART_OF[finger + "2"] = "hand"
LEFT_AS_AUTHORED = {"getup_face_down", "getup_roll"}
CHUNK = 16


def _part(name):
	base = name.split(".")[0]
	base = PART_OF.get(base, base)
	return base if base in ac.ARM_GROUPS else None


def _deepest(self, side):
	co = ac.evaluated_co(self.ob)
	bvh = ac.BVHTree.FromPolygons(co, self.body, all_triangles=True)
	near = []
	for i in self.test[side]:
		hit = bvh.find_nearest(co[i], ac.SEARCH)
		if hit[0] is not None and (co[i] - hit[0]).dot(hit[1]) < 0.0:
			near.append((i, hit))
	if not near:
		return None
	near.sort(key=lambda n: -n[1][3])
	arr = ac.np.array([tuple(v) for v in co])
	tris = arr[ac.np.array(self.body)]
	for start in range(0, len(near), CHUNK):
		part = near[start:start + CHUNK]
		wn = ac.winding(arr[[i for i, _ in part]], tris)
		for (i, (loc, normal, _face, dist)), w in zip(part, wn):
			if abs(w) >= 0.5:
				return (dist, co[i].copy(), normal.copy())
	return None


ac._part = _part
fix.BODY = "B10_Body"
fix.Body.deepest = _deepest


def main(argv):
	only = []
	for a in argv:
		if a.startswith("--only="):
			only = a.split("=", 1)[1].split(",")
	for clip in only or [c for c in fix.CLIPS if c not in LEFT_AS_AUTHORED]:
		act = bpy.data.actions.get(clip)
		if act is None or act.get(fix.DONE_MARK):
			continue
		fix.main(["--only=" + clip, "--save"])


if __name__ == "__main__":
	main(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
