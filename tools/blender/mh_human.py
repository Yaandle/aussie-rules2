"""MakeHuman's CC0 human, read straight from its data files and fitted to
Build 10's skeleton. No add-on is installed or run.

The source files are not in the repo. Fetch them and point AR2_HUMAN_ASSETS at
the folder (docs/BUILD10_MODEL.md, "Rebuild"):

  mpfb/files/data/...      from add-on-mpfb-v2.0.18.zip (extensions.blender.org)
  system/files/...         from makehuman_system_assets_cc0.zip
  skins02/files/...        from skins02_cc0.zip

Everything here is plain numpy, so it runs inside Blender and out. MakeHuman
works in decimetres with +Y up and +Z forward; what comes out of `to_blender`
is metres, +Z up, -Y forward, as the rest of Build 10.
"""

import gzip
import json
import os

import numpy as np

ASSETS = os.environ.get("AR2_HUMAN_ASSETS", "F:/blender/human_assets")
DATA = ASSETS + "/mpfb/files/data"
SYSTEM = ASSETS + "/system/files"
SKINS = ASSETS + "/skins02/files/skins"

## The body's own vertices; the rest of base.obj is fitting helpers and the
## little cubes that mark the joints.
BODY_VERTS = 13380


def load_obj(path):
    """(verts Nx3, uvs Mx2, faces) with faces as (group, [vi], [ti])."""
    verts, uvs, faces, group = [], [], [], ""
    with open(path) as f:
        for line in f:
            p = line.split()
            if not p:
                continue
            if p[0] == "v":
                verts.append((float(p[1]), float(p[2]), float(p[3])))
            elif p[0] == "vt":
                uvs.append((float(p[1]), float(p[2])))
            elif p[0] == "g":
                group = p[1] if len(p) > 1 else ""
            elif p[0] == "f":
                vi, ti = [], []
                for corner in p[1:]:
                    bits = corner.split("/")
                    vi.append(int(bits[0]) - 1)
                    ti.append(int(bits[1]) - 1 if len(bits) > 1 and bits[1] else -1)
                faces.append((group, vi, ti))
    return np.array(verts), np.array(uvs), faces


def _target(verts, name, factor):
    path = "%s/targets/%s.target.gz" % (DATA, name)
    with gzip.open(path, "rt") as f:
        for line in f:
            p = line.split()
            if len(p) == 4 and not line.startswith("#"):
                verts[int(p[0])] += factor * np.array((float(p[1]), float(p[2]), float(p[3])))


def shaped(muscle=0.78, lean=0.2, ideal=0.6, details=()):
    """base.obj as a young man: `muscle` is the share of the way from average
    to maximum muscle, `lean` from average to minimum weight, `ideal` the
    athletic-proportions target. `details` is ((target, factor), ...).
    Returns (verts in MakeHuman space, uvs, faces)."""
    verts, uvs, faces = load_obj(DATA + "/3dobjs/base.obj")
    _target(verts, "macrodetails/caucasian-male-young", 1.0)
    for m_name, m in (("averagemuscle", 1.0 - muscle), ("maxmuscle", muscle)):
        for w_name, w in (("averageweight", 1.0 - lean), ("minweight", lean)):
            if m * w > 0.0:
                _target(verts, "macrodetails/universal-male-young-%s-%s" % (m_name, w_name), m * w)
                _target(verts, "macrodetails/proportions/male-young-%s-%s-idealproportions" % (m_name, w_name),
                        ideal * m * w)
    for name, factor in details:
        _target(verts, name, factor)
    return verts, uvs, faces


def to_blender(v):
    v = np.asarray(v, dtype=float)
    return np.stack((v[..., 0], -v[..., 2], v[..., 1]), axis=-1) * 0.1


def joints(verts):
    """{bone: (head, tail)} of the game_engine rig, in Blender space."""
    with open(DATA + "/rigs/standard/rig.game_engine.json") as f:
        rig = json.load(f)
    _, _, faces = load_obj(DATA + "/3dobjs/base.obj")
    cubes = {}
    for group, vi, _ in faces:
        if group.startswith("joint-"):
            cubes.setdefault(group, set()).update(vi)

    def point(d):
        if d["strategy"] == "CUBE":
            return to_blender(verts[sorted(cubes[d["cube_name"]])].mean(axis=0))
        if d["strategy"] == "VERTEX":
            return to_blender(verts[d["vertex_index"]])
        return to_blender(verts[d["vertex_indices"]].mean(axis=0))

    return {name: (point(b["head"]), point(b["tail"])) for name, b in rig.items()}


def weights():
    """Per body vertex, {MakeHuman bone: weight}, normalised."""
    with open(DATA + "/rigs/standard/weights.game_engine.json") as f:
        data = json.load(f)["weights"]
    out = [dict() for _ in range(BODY_VERTS)]
    for bone, pairs in data.items():
        for vi, w in pairs:
            if vi < BODY_VERTS and w > 0.0:
                out[vi][bone] = out[vi].get(bone, 0.0) + w
    for d in out:
        total = sum(d.values())
        if total <= 0.0:
            d.clear()
            d["pelvis"] = 1.0
        else:
            for k in d:
                d[k] /= total
    return out


def mhclo(path, verts):
    """An asset fitted to this body: (positions in MakeHuman space, per vertex
    [(base vertex, weight), ...]). The .obj beside it has the same vertex
    order."""
    scales = [1.0, 1.0, 1.0]
    positions, refs = [], []
    reading = False
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            p = line.split()
            if not p or p[0].startswith("#"):
                continue
            if p[0] in ("x_scale", "y_scale", "z_scale"):
                axis = "xyz".index(p[0][0])
                scales[axis] = abs(verts[int(p[1])][axis] - verts[int(p[2])][axis]) / float(p[3])
            elif p[0] == "verts":
                reading = True
            elif reading:
                if len(p) == 1 and p[0].isdigit():
                    i = int(p[0])
                    positions.append(verts[i].copy())
                    refs.append([(i, 1.0)])
                elif len(p) >= 9:
                    ids = [int(x) for x in p[:3]]
                    ws = [float(x) for x in p[3:6]]
                    off = [float(p[6 + k]) * scales[k] for k in range(3)]
                    positions.append(sum(w * verts[i] for i, w in zip(ids, ws)) + np.array(off))
                    refs.append(list(zip(ids, ws)))
                else:
                    reading = False
    return np.array(positions), refs


# ── the fit ────────────────────────────────────────────────────────────

def _align(a, b):
    """The shortest rotation taking unit a to unit b."""
    a = a / np.linalg.norm(a)
    b = b / np.linalg.norm(b)
    v = np.cross(a, b)
    c = float(np.dot(a, b))
    k = np.array(((0.0, -v[2], v[1]), (v[2], 0.0, -v[0]), (-v[1], v[0], 0.0)))
    return np.eye(3) + k + k @ k / (1.0 + c)


class Segment:
    """How one MakeHuman bone's flesh moves onto the target: from (a, b) to
    (c, d), lengthened along the bone and scaled `girth` across it."""

    def __init__(self, a, b, c, d, girth):
        a, b, c, d = (np.asarray(x, dtype=float) for x in (a, b, c, d))
        u = (b - a) / np.linalg.norm(b - a)
        along = np.linalg.norm(d - c) / np.linalg.norm(b - a)
        stretch = girth * np.eye(3) + (along - girth) * np.outer(u, u)
        self.m = _align(b - a, d - c) @ stretch
        self.a = a
        self.c = c

    def __call__(self, p):
        return (p - self.a) @ self.m.T + self.c


class Uniform:
    """A whole part moved and scaled without being stretched (the head)."""

    def __init__(self, a, c, scale, squash=(1.0, 1.0, 1.0)):
        self.a = np.asarray(a, dtype=float)
        self.c = np.asarray(c, dtype=float)
        self.k = scale * np.asarray(squash, dtype=float)

    def __call__(self, p):
        return (p - self.a) * self.k + self.c


def fit(points, point_weights, segments):
    """Linear blend of each point's segments."""
    out = np.zeros_like(points)
    total = np.zeros(len(points))
    bones = {}
    for i, w in enumerate(point_weights):
        for bone, v in w.items():
            bones.setdefault(bone, []).append((i, v))
    for bone, pairs in bones.items():
        idx = np.array([p[0] for p in pairs])
        val = np.array([p[1] for p in pairs])
        out[idx] += segments[bone](points[idx]) * val[:, None]
        total[idx] += val
    return out / total[:, None]
