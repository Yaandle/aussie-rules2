extends Node3D

## Dev-only (not on any menu): the arms against the body as the game shows
## them. One real player (player.tscn: the AnimationTree's blends, lean,
## idle life, the stance pose, the foot planter) on a scripted brain through
## MOVES; every SAMPLE_EVERY frames of each move's steady part the body mesh
## is skinned on the CPU, exactly as the GPU does it (skeleton x bone pose x
## bind pose, weights), and written out for tools/blender/arm_clearance.py to
## measure with the same inside test it uses on the clips:
##   godot --headless --path . res://scenes/dev/arm_clearance.tscn --fixed-fps 60 -- --model=9thbuild --out=<dir> [--only=sprint,weave]
##   blender --background --python tools/blender/arm_clearance.py -- --posed=<dir> [--max-depth=0.015]
## <dir>: mesh.json (triangles, per-vertex arm weight and main bone, rest
## positions, shoulder joints) and <move>.bin (float32 x,y,z per vertex per
## frame). Nothing else is saved; CharacterProfile.model_id is set in memory.

const PLAYER_SCENE := preload("res://scenes/player/player.tscn")
const SAMPLE_EVERY := 4
## Godot bone -> the Blender vertex-group name arm_clearance.py groups by.
const GROUP := {&"Hips": "pelvis", &"Spine": "spine1", &"Chest": "spine2", &"Neck": "neck", &"head": "head",
	&"Head": "head", &"LeftShoulder": "shoulder.l", &"LeftUpperArm": "upperarm.l", &"LeftLowerArm": "lowerarm.l",
	&"LeftHand": "hand.l", &"RightShoulder": "shoulder.r", &"RightUpperArm": "upperarm.r",
	&"RightLowerArm": "lowerarm.r", &"RightHand": "hand.r", &"LeftUpperLeg": "upperleg.l",
	&"LeftLowerLeg": "lowerleg.l", &"LeftFoot": "foot.l", &"RightUpperLeg": "upperleg.r",
	&"RightLowerLeg": "lowerleg.r", &"RightFoot": "foot.r"}

## [name, seconds, steady from (s), fn(t) -> [wish (world), gait, facing or null]].
var MOVES := [
	["idle", 4.0, 0.5, func(_t): return [Vector3.ZERO, 0.0]],
	["walk", 4.0, 1.5, func(_t): return [Vector3.FORWARD, Tuning.GAIT_WALK]],
	["jog", 4.0, 1.5, func(_t): return [Vector3.FORWARD, Tuning.GAIT_JOG]],
	["sprint", 4.0, 2.0, func(_t): return [Vector3.FORWARD, 1.0]],
	["start_stop", 4.0, 0.3, func(t): return [Vector3.FORWARD, 1.0 if t < 2.0 else 0.0]],
	["cut90", 4.0, 1.5, func(t): return [Vector3.FORWARD if t < 2.0 else Vector3.RIGHT, 1.0]],
	["weave", 5.0, 1.0, func(t): return [Vector3(sin(t * 2.4) * 0.8, 0.0, -1.0).normalized(), Tuning.GAIT_JOG]],
	["backpedal", 3.0, 0.6, func(_t): return [Vector3.BACK, 0.6, Vector3.FORWARD]],
	["strafe_l", 3.0, 0.6, func(_t): return [Vector3.LEFT, 0.6, Vector3.FORWARD]],
	["strafe_r", 3.0, 0.6, func(_t): return [Vector3.RIGHT, 0.6, Vector3.FORWARD]],
]


class ScriptBrain extends PlayerBrain:
	var wish := Vector3.ZERO
	var gait_value := 0.0

	func wish_direction(_controller: PlayerController) -> Vector3:
		return wish

	func gait() -> float:
		return gait_value


var model := "9thbuild"
var out_dir := ""
var _player: PlayerController
var _brain: ScriptBrain
var _skeleton: Skeleton3D
var _mesh: MeshInstance3D
var _move := 0
var _t := 0.0
var _frame := 0
var _file: FileAccess
## Per vertex: [[bind index, weight], ...]; the mesh's surfaces joined.
var _verts := PackedVector3Array()
var _influence: Array = []
var _started := false
var _guard_max := 0.0
var _guard_left := 0.0
## Build 10's corrective and finger bones are only posed inside the skeleton's
## modifier pass, so its frames are taken from there.
var _correctives: BodyCorrectives
var _due := false


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() == 2 and kv[0] == "model":
			model = kv[1]
		elif kv.size() == 2 and kv[0] == "out":
			out_dir = kv[1]
		elif kv.size() == 2 and kv[0] == "only":
			var keep := Array(kv[1].split(","))
			MOVES = MOVES.filter(func(m: Array) -> bool: return keep.has(m[0]))
	if out_dir == "":
		push_error("arm_clearance: --out=<dir> is required")
		get_tree().quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	CharacterProfile.model_id = model
	process_priority = 1000   # after the AnimationTree and PlayerAnimation
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 1.0, 400.0)
	shape.shape = box
	shape.position.y = -0.5
	floor_body.add_child(shape)
	add_child(floor_body)
	for i in 3:
		var throwaway := PLAYER_SCENE.instantiate()
		add_child(throwaway)
		throwaway.queue_free()
	_next_move.call_deferred()


## The rig's skinned mesh.
func _find_body(node: Node) -> MeshInstance3D:
	for child in node.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		if mi.skin != null:
			return mi   # export_build.py joins the body and hair into one mesh
	return null


func _next_move() -> void:
	if _file != null:
		_file.close()
		_file = null
	if _player != null:
		_player.queue_free()
		_player = null
	if _move >= MOVES.size():
		print("ARM_CLEARANCE done -> ", out_dir)
		get_tree().quit()
		return
	await get_tree().physics_frame
	await get_tree().physics_frame
	_player = PLAYER_SCENE.instantiate() as PlayerController
	_player.team = Tuning.Team.HOME
	_player.position = Vector3(0.0, 0.05, 0.0)
	add_child(_player)
	_brain = ScriptBrain.new()
	_player.set_brain(_brain)
	_skeleton = (_player.get_node("Rig") as HumanoidRig).skeleton()
	_correctives = _skeleton.get_node_or_null(^"BodyCorrectives") as BodyCorrectives
	if _correctives != null:
		_correctives.modification_processed.connect(_write_due)
	_mesh = _find_body(_player.get_node("Rig"))
	if _mesh == null:
		push_error("arm_clearance: no skinned Body mesh on " + model)
		get_tree().quit(1)
		return
	if _verts.is_empty():
		_read_mesh()
	_file = FileAccess.open(out_dir.path_join(String(MOVES[_move][0]) + ".bin"), FileAccess.WRITE)
	_t = 0.0
	_frame = 0
	_started = true


## The mesh's vertices, influences and triangles; mesh.json.
func _read_mesh() -> void:
	var mesh := _mesh.mesh
	var skin := _mesh.skin
	var bind_bone: Array[int] = []
	for b in skin.get_bind_count():
		var bone := skin.get_bind_bone(b)
		if bone < 0:
			bone = _skeleton.find_bone(skin.get_bind_name(b))
		bind_bone.append(bone)
	var tris: Array = []
	var arm_w: Array = []
	var dom: Array = []
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var per := bones.size() / verts.size()
		var base := _verts.size()
		for i in verts.size():
			_verts.append(verts[i])
			var inf: Array = []
			var arm := 0.0
			var best := ""
			var best_w := -1.0
			for k in per:
				var w := weights[i * per + k]
				if w <= 0.0:
					continue
				var bind := bones[i * per + k]
				inf.append([bind, w])
				var bone_name := _skeleton.get_bone_name(bind_bone[bind])
				var group := _group_of(bone_name)
				if group.begins_with("upperarm") or group.begins_with("lowerarm") or group.begins_with("hand"):
					arm += w
				if w > best_w:
					best_w = w
					best = group
			_influence.append(inf)
			arm_w.append(arm)
			dom.append(best)
		var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for k in range(0, index.size(), 3):
			tris.append([base + index[k], base + index[k + 1], base + index[k + 2]])
	_bind_bone = bind_bone
	var rest := _skin(true)
	var rest_list: Array = []
	for p in rest:
		rest_list.append([p.x, p.y, p.z])
	var shoulders := {}
	for side: Array in [["l", &"LeftUpperArm"], ["r", &"RightUpperArm"]]:
		var p := _skeleton.global_transform * _skeleton.get_bone_global_rest(_skeleton.find_bone(side[1])).origin
		shoulders[side[0]] = [p.x, p.y, p.z]
	var moves: Array = []
	for m: Array in MOVES:
		moves.append(m[0])
	var f := FileAccess.open(out_dir.path_join("mesh.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"tris": tris, "arm_w": arm_w, "dom": dom, "rest": rest_list,
		"shoulders": shoulders, "moves": moves, "model": model}))
	f.close()


var _bind_bone: Array[int] = []


## Each vertex where the GPU draws it (world space): the weighted sum of
## skeleton x bone global pose x bind pose. With rest, the bones' rests.
func _skin(rest := false) -> PackedVector3Array:
	var skin := _mesh.skin
	var mats: Array[Transform3D] = []
	for b in skin.get_bind_count():
		var pose := _skeleton.get_bone_global_rest(_bind_bone[b]) if rest else _skeleton.get_bone_global_pose(_bind_bone[b])
		mats.append(_skeleton.global_transform * pose * skin.get_bind_pose(b))
	var out := PackedVector3Array()
	out.resize(_verts.size())
	for i in _verts.size():
		var p := Vector3.ZERO
		var total := 0.0
		for inf: Array in _influence[i]:
			p += (mats[int(inf[0])] * _verts[i]) * float(inf[1])
			total += float(inf[1])
		out[i] = p / total if total > 0.0 else _verts[i]
	return out


func _process(delta: float) -> void:
	if not _started or _player == null:
		return
	var move: Array = MOVES[_move]
	var cmd: Array = (move[3] as Callable).call(_t)
	_brain.wish = cmd[0]
	_brain.gait_value = cmd[1]
	if cmd.size() > 2 and cmd[2] != null:
		var want := atan2(-cmd[2].x, -cmd[2].z)
		var yaw := rotate_toward(_player.rotation.y, want, deg_to_rad(Tuning.FACING_TURN_RATE) * delta)
		_player._fall_toward(Vector3(-sin(yaw), 0.0, -cos(yaw)))
	if _t >= float(move[2]):
		var anim := _player.get_node("PlayerAnimation") as PlayerAnimation
		_guard_max = maxf(_guard_max, anim.arm_guard_depth)
		_guard_left = maxf(_guard_left, anim.arm_guard_left)
		_frame += 1
		if _frame % SAMPLE_EVERY == 0:
			_due = true
			if _correctives == null:
				_write_due()
	_t += delta
	if _t >= float(move[1]):
		print("ARM_GUARD %-10s deepest the guard pushed out: %.1f mm, left in: %.1f mm" % [move[0], _guard_max * 1000.0, _guard_left * 1000.0])
		_guard_max = 0.0
		_guard_left = 0.0
		_started = false
		_move += 1
		_next_move.call_deferred()


func _write_due() -> void:
	if not _due or _file == null:
		return
	_due = false
	for p in _skin():
		_file.store_float(p.x)
		_file.store_float(p.y)
		_file.store_float(p.z)


## GROUP's name for a bone. Build 10's extra bones count as the part of the arm
## they sit on.
func _group_of(bone_name: String) -> String:
	for side: Array in [["Left", ".l"], ["Right", ".r"]]:
		if not bone_name.begins_with(side[0]):
			continue
		var part := bone_name.trim_prefix(side[0])
		if part == "Biceps":
			return "upperarm" + String(side[1])
		if part == "ElbowFix" or part == "ForearmTwist":
			return "lowerarm" + String(side[1])
		for finger: String in ["Thumb", "Index", "Middle", "Ring", "Pinky"]:
			if part.begins_with(finger):
				return "hand" + String(side[1])
	return GROUP.get(StringName(bone_name), bone_name)
