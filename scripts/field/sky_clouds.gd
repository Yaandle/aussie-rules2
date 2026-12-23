class_name SkyClouds
extends MeshInstance3D

## A few faceted low-poly clouds, one mesh and one unshaded material (one draw
## call). The user's reference image (2026-12-23) has a deep-blue sky with small
## white clouds drawn in the same flat-shaded style as the trees; the procedural
## sky alone is just a gradient, so this is the "something up there".
##
## Placed in a ring round the origin, far and high enough to sit in the horizon
## band the broadcast lenses actually see (elevation 8-32 degrees), each cloud
## about 7-12 degrees wide. Unshaded with a per-face tint (white on top, pale blue
## underneath) so the facets read without depending on the sun, and fog is off so
## the aerial-perspective haze does not grey them. Nothing here casts a shadow and
## nothing collides. Built from a seeded RNG, so every ground gets the same sky.

const COUNT := 16
const RING_NEAR := 700.0
const RING_FAR := 1700.0
const TOP := Color(1.0, 1.0, 1.0)
const BOTTOM := Color(0.74, 0.86, 1.0)


func _ready() -> void:
	name = "SkyClouds"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh = _build()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.disable_fog = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material_override = material
	# The sky does not parallax: never let the culling drop it.
	extra_cull_margin = 4000.0


func _build() -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2312
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in COUNT:
		var yaw := TAU * (float(i) + rng.randf_range(-0.3, 0.3)) / COUNT
		var dist := rng.randf_range(RING_NEAR, RING_FAR)
		var elev := deg_to_rad(rng.randf_range(8.0, 32.0))
		var centre := Vector3(cos(yaw) * dist, tan(elev) * dist, sin(yaw) * dist)
		var width := dist * rng.randf_range(0.10, 0.17)
		_cloud(st, centre, width, rng)
	return st.commit()


## One cloud: a flattened lump of three to five faceted blobs along a line.
func _cloud(st: SurfaceTool, centre: Vector3, width: float, rng: RandomNumberGenerator) -> void:
	var puffs := rng.randi_range(3, 5)
	var across := Vector3(-centre.z, 0.0, centre.x).normalized()   # along the horizon
	for p in puffs:
		var t := float(p) / float(puffs - 1) - 0.5
		var r := width * rng.randf_range(0.16, 0.24) * (1.15 - absf(t))
		var pos := centre + across * t * width + Vector3(0.0, r * rng.randf_range(-0.1, 0.25), 0.0)
		_blob(st, pos, Vector3(r * 1.35, r * 0.62, r * 1.0), rng)


## A faceted ellipsoid: a 4x6 lat-long patch, flat colour per triangle by its normal.
func _blob(st: SurfaceTool, c: Vector3, radii: Vector3, rng: RandomNumberGenerator) -> void:
	var rings := 4
	var segs := 6
	var spin := rng.randf_range(0.0, TAU)
	var grid: Array = []
	for a in rings + 1:
		var row: Array[Vector3] = []
		var phi := PI * float(a) / rings
		for b in segs:
			var theta := spin + TAU * float(b) / segs
			var jitter := 1.0
			if a > 0 and a < rings:
				jitter += rng.randf_range(-0.08, 0.08)
			row.append(c + Vector3(sin(phi) * cos(theta) * radii.x, cos(phi) * radii.y,
				sin(phi) * sin(theta) * radii.z) * jitter)
		grid.append(row)
	for a in rings:
		for b in segs:
			var b2 := (b + 1) % segs
			var p00: Vector3 = grid[a][b]
			var p01: Vector3 = grid[a][b2]
			var p10: Vector3 = grid[a + 1][b]
			var p11: Vector3 = grid[a + 1][b2]
			if a > 0:
				_tri(st, p00, p10, p01)
			if a < rings - 1:
				_tri(st, p01, p10, p11)


func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	var n := (b - a).cross(c - a).normalized()
	var shade := clampf(n.y * 0.5 + 0.5, 0.0, 1.0)
	var col := BOTTOM.lerp(TOP, smoothstep(0.15, 0.75, shade))
	for v: Vector3 in [a, b, c]:
		st.set_color(col)
		st.set_normal(n)
		st.add_vertex(v)
