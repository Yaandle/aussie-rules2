class_name PassTargetMarker
extends Node3D

## FIFA's pass target (2026-12-09): while the controlled HOME player carries
## the ball, a ring on the turf under the teammate his next handball (the left
## stick) or kick (the aim, in stance) is going to, and when that teammate is
## running a small diamond on the point it is aimed at, joined by a line, so
## the lead is something you can see before you press. Reads
## PlayerController.pass_target() / pass_lead_point() (the same pick the
## assist uses, so the ring never shows a receiver the ball won't go to).
## Display only: it changes nothing about a disposal.
##
## Built like SwitchTargetMarker and ControlledPlayerRing: real meshes with
## depth testing, not a CanvasLayer overlay. Settings > HUD STYLE > PASS TARGET
## switches it off and picks its colour.

const RADIUS := 0.95             ## m, outer edge of the ring
const THICKNESS := 0.17          ## m
const SEGMENTS := 40
const LIFT := 0.04               ## m, above the other markers' LIFTs
const DIAMOND_RADIUS := 0.7     ## m, corner to centre
const LINE_WIDTH := 0.10         ## m
const MIN_LEAD_SHOWN := 1.2      ## m: a lead shorter than this is just the ring
const PULSE_SPEED := 4.0
const PULSE_AMOUNT := 0.18

var _ring: MeshInstance3D
var _diamond: MeshInstance3D
var _line: MeshInstance3D
var _material: StandardMaterial3D
var _time := 0.0


func _ready() -> void:
	_material = StandardMaterial3D.new()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_ring = _mesh_node(_build_ring())
	_diamond = _mesh_node(_build_diamond())
	var box := BoxMesh.new()
	box.size = Vector3(LINE_WIDTH, 0.01, 1.0)
	_line = _mesh_node(box)
	Settings.hud_changed.connect(func(_key: StringName) -> void: _apply_style())
	_apply_style()
	_hide_all()


func _process(delta: float) -> void:
	_time += delta
	var target := _target()
	if target == null:
		_hide_all()
		return
	var pulse := 1.0 + sin(_time * PULSE_SPEED) * PULSE_AMOUNT * 0.5
	_ring.visible = true
	_ring.global_position = Vector3(target.global_position.x, LIFT, target.global_position.z)
	_ring.scale = Vector3(pulse, 1.0, pulse)
	var carrier := ControlMode.controlled_player(Tuning.Team.HOME)
	var lead := carrier.pass_lead_point()
	var at := Vector3(target.global_position.x, LIFT, target.global_position.z)
	var to := Vector3(lead.x, LIFT, lead.z)
	if at.distance_to(to) < MIN_LEAD_SHOWN:
		_diamond.visible = false
		_line.visible = false
		return
	_diamond.visible = true
	_diamond.global_position = to
	_line.visible = true
	var span := at.distance_to(to) - RADIUS - DIAMOND_RADIUS * 0.5
	if span <= 0.05:
		_line.visible = false
		return
	var dir := (to - at).normalized()
	_line.global_position = at + dir * (RADIUS + span * 0.5)
	_line.scale = Vector3(1.0, 1.0, span)
	_line.look_at(_line.global_position + dir, Vector3.UP)


## The teammate to ring: the human carrier's pass target, if the option is on.
func _target() -> PlayerController:
	if not Settings.hud_on(&"pass_target"):
		return null
	var carrier := ControlMode.controlled_player(Tuning.Team.HOME)
	if carrier == null or not carrier.is_carrying():
		return null
	return carrier.pass_target()


func _apply_style() -> void:
	var colour := Settings.hud_colour(&"pass_target_colour")
	colour.a = 0.85
	_material.albedo_color = colour


func _hide_all() -> void:
	_ring.visible = false
	_diamond.visible = false
	_line.visible = false


func _mesh_node(mesh: Mesh) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.top_level = true   # world-space placement, whatever this node's parent does
	add_child(node)
	return node


func _build_ring() -> ArrayMesh:
	var inner := RADIUS - THICKNESS
	var verts := PackedVector3Array()
	var indices := PackedInt32Array()
	for i in SEGMENTS:
		var a := TAU * float(i) / float(SEGMENTS)
		verts.append(Vector3(cos(a) * RADIUS, 0.0, sin(a) * RADIUS))
		verts.append(Vector3(cos(a) * inner, 0.0, sin(a) * inner))
	for i in SEGMENTS:
		var o0 := i * 2
		var i0 := i * 2 + 1
		var o1 := ((i + 1) % SEGMENTS) * 2
		var i1 := ((i + 1) % SEGMENTS) * 2 + 1
		indices.append_array([o0, o1, i0, i0, o1, i1])
	return _surface(verts, indices)


## A flat diamond: the lead point, drawn as a filled kite so it reads as a
## target rather than a second ring.
func _build_diamond() -> ArrayMesh:
	var verts := PackedVector3Array([
		Vector3(0.0, 0.0, -DIAMOND_RADIUS), Vector3(DIAMOND_RADIUS * 0.7, 0.0, 0.0),
		Vector3(0.0, 0.0, DIAMOND_RADIUS), Vector3(-DIAMOND_RADIUS * 0.7, 0.0, 0.0)])
	return _surface(verts, PackedInt32Array([0, 1, 2, 0, 2, 3]))


func _surface(verts: PackedVector3Array, indices: PackedInt32Array) -> ArrayMesh:
	var surface := Array()
	surface.resize(Mesh.ARRAY_MAX)
	surface[Mesh.ARRAY_VERTEX] = verts
	surface[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	return mesh
