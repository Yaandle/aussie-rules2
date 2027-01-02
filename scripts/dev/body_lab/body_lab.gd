class_name BodyLab
extends Node3D

## The Body Lab (docs/MOTOR_CONTROL_AUDIT.md, Phase 1): one place to put a real
## player in a game situation, watch it, stop it, step it a tick at a time and
## read what its body did. It replaces the Viewer's CONTESTS tab and the Ragdoll
## Lab; those stay until this has been played (CLAUDE.md, MOTOR_CONTROL_AUDIT).
##
## What it shows is the game's own code: a Scenario (data/scenarios/*.json, the
## same cases `scenario_batch.tscn` checks headless) goes through ScenarioRunner,
## so real PlayerControllers run in at pace and the real connect resolves the
## hit. The lab adds only a camera, a transport, overlays and a panel; nothing it
## does reaches back into a match. Numbers are BodyTelemetry's: the centre of
## mass, the extrapolated centre of mass (where it is heading: the point the
## body must step to or lean back from to stop), the support polygon under the
## planted feet and the margin of stability between them.
##
## Reading the overlay (ink = carrier's, blue = tackler's):
##   cross + drop line   the centre of mass and its place on the turf
##   diamond             the extrapolated centre of mass on the turf; a line to it
##                       from the centre's own spot is the way the body is heading
##   green / red plate   the support polygon; red once the diamond is outside it:
##                       the body can no longer stop without a step or a fall
##   thin lines          limb velocities (LIMBS), 0.12 s ahead, blue slow to red fast
##   orange frame        the 14 segment centres joined (FRAME)
## For a body that is running the margin is negative by nature: the extrapolated
## centre is metres ahead of the feet and the next step is what catches it. Read
## the change at the contact, and a standing body's margin as stability.
##
## Transport. Space plays and pauses (the tree pauses; the lab's own nodes keep
## running). `.` steps one physics tick, exactly: the Gate node lets one tick
## through and stops at the start of the next. `,` goes back by reviewing the
## recorded ticks: the skin, the overlays, the numbers and the plots go back to
## that tick (bone poses and transforms are recorded each tick). The bodies'
## physics can't be rewound, so Space or `.` carries on from the live end.
## 0.1x / 0.25x run the game clock slow (Engine.time_scale); 60 / 120 / 240 Hz
## run the physics at that rate, for the divergence check. The window is held to
## 60 frames a second, so each frame is one tick at 60 Hz and a run repeats.
##
## Not on any menu: the animation viewer's BODY LAB button, or F6 on
## scenes/dev/body_lab.tscn. Esc / C goes back to the viewer.

const SETS_DIR := "res://data/scenarios"
const VIEWER_SCENE := "res://scenes/dev/animation_viewer.tscn"
const DEFAULT_SCENARIO := "lunge_run_090"
const FRAME_RATE := 60

const MODELS := [["BUILD 6", "6thbuild"], ["BUILD 7", "7thbuild"], ["BUILD 8", "8thbuild"], ["BUILD 9", "9thbuild"], ["BUILD 10", "10thbuild"]]
const EVENT_BUTTONS := [["LUNGE", &"lunge"], ["SLING", &"sling"], ["BUMP", &"bump"],
	["MISS", &"bump_miss"], ["POKE", &"poke"]]
const RATES := [["60 HZ", 60], ["120", 120], ["240", 240]]
const SPEEDS := [["0.1×", 0.1], ["0.25×", 0.25], ["1×", 1.0]]
const POKE_BONES := [["HEAD", "head"], ["CHEST", "Chest"], ["HIPS", "Hips"], ["THIGH", "LeftUpperLeg"]]

const CAMERA_DISTANCE := 4.0
const CAMERA_YAW := 62.0
const CAMERA_PITCH := -12.0
const CAMERA_FOLLOW_RATE := 4.0
## Frustum shift (m): right of the menu panel, above the plot strip.
const CAMERA_SHIFT := Vector2(0.55, -0.45)
const GRID_HALF_EXTENT := 12.0
const GRID_STEP := 0.5
const GRID_COLOUR := Color(0.72, 0.75, 0.79)

const MENU_POSITION := Vector2(UIStyle.DEV_EDGE, UIStyle.DEV_EDGE)
const MENU_WIDTH := 340.0
const READOUT_WIDTH := 372.0
const PLOT_HEIGHT := 190.0

## Overlay colours. The carrier is ink and rust, the tackler blue, on the
## studio's white; green and red are the support plate's.
const INK := Color(0.10, 0.11, 0.13)
const CARRIER_COLOUR := Color(0.85, 0.30, 0.15)
const TACKLER_COLOUR := Color(0.12, 0.40, 0.78)
const PLATE_OK := Color(0.10, 0.60, 0.28, 0.55)
const PLATE_OUT := Color(0.88, 0.14, 0.10, 0.55)
const GHOST_COLOUR := Color(1.0, 0.55, 0.05)
const GROUND_LIFT := 0.012

## Segment pairs the orange frame joins.
const BONES := [
	[&"Hips", &"Spine"], [&"Spine", &"Chest"], [&"Chest", &"head"],
	[&"Chest", &"LeftUpperArm"], [&"LeftUpperArm", &"LeftLowerArm"],
	[&"Chest", &"RightUpperArm"], [&"RightUpperArm", &"RightLowerArm"],
	[&"Hips", &"LeftUpperLeg"], [&"LeftUpperLeg", &"LeftLowerLeg"], [&"LeftLowerLeg", &"LeftFoot"],
	[&"Hips", &"RightUpperLeg"], [&"RightUpperLeg", &"RightLowerLeg"], [&"RightLowerLeg", &"RightFoot"],
]


## Lets one tick through, or stops at a tick boundary, before any other node
## has run that tick: it is first in the tree and always processes.
class Gate extends Node:
	var lab: BodyLab

	func _physics_process(_delta: float) -> void:
		lab.gate_tick()


## Last in the tree: a step's frame is finished when this sees it.
class Stepper extends Node:
	var lab: BodyLab

	func _process(_delta: float) -> void:
		lab.end_of_frame()


@onready var _camera: Camera3D = $Camera3D
@onready var _ui: Control = $Overlay/UI

var _world: Node3D
var _runner: ScenarioRunner
var _run: ScenarioRunner.Run
var _scenario: Scenario
## [{"set": name, "scenario": Scenario}], every scenario in every set file.
var _catalog: Array[Dictionary] = []

var _hz := 60
var _speed := 1.0
var _review := -1
var _live_pose := {}
var _pause_at_contact := false
var _contact_tripped := false
var _step_pending := 0
var _stepping := false
var _step_frame := 0
var _restart_at := 0
var _syncing := false

var _show_support := true
var _show_com := true
var _show_limbs := false
var _show_bones := false

var _cam_yaw := CAMERA_YAW
var _cam_pitch := CAMERA_PITCH
var _cam_distance := CAMERA_DISTANCE
var _cam_target := Vector3(0.0, 1.0, 0.0)

var _lines: ImmediateMesh
var _plates: ImmediateMesh
var _line_v := PackedVector3Array()
var _line_c := PackedColorArray()
var _plate_v := PackedVector3Array()
var _plate_c := PackedColorArray()

var _original := {}

var _menu_panel: PanelContainer
var _menu_scroll: ScrollContainer
var _menu_root: VBoxContainer
var _first_focus: Control
var _scenario_pick: OptionButton
var _event_row: HBoxContainer
var _model_row: HBoxContainer
var _poke_bone_row: HBoxContainer
var _poke_section: VBoxContainer
var _param_rows := {}
var _play_button: Button
var _state_label: Label
var _time_label: Label
var _margin_c_label: Label
var _margin_t_label: Label
var _readout: Label
var _hints: KeyHintBar
var _plot: LabPlot
var _reference := {}
var _notice: Label


func _ready() -> void:
	_original = {"hz": Engine.physics_ticks_per_second, "scale": Engine.time_scale, "fps": Engine.max_fps}
	Engine.max_fps = FRAME_RATE
	# The lab's nodes keep running while the world is paused: the root and the
	# overlay are always on, and only the world is pausable.
	process_mode = Node.PROCESS_MODE_ALWAYS
	var gate := Gate.new()
	gate.name = "Gate"
	gate.lab = self
	add_child(gate)
	move_child(gate, 0)

	_world = Node3D.new()
	_world.name = "World"
	_world.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(_world)
	_world.add_child(_build_ground_plane())
	_world.add_child(_build_grid())
	_world.add_child(_build_fill_light())
	_build_overlay_meshes()

	var stepper := Stepper.new()
	stepper.name = "Stepper"
	stepper.lab = self
	add_child(stepper)

	_load_catalog()
	_build_ui()
	_pick_scenario(_default_index())
	_update_camera(1.0)


func _exit_tree() -> void:
	Engine.physics_ticks_per_second = int(_original.get("hz", 60))
	Engine.time_scale = float(_original.get("scale", 1.0))
	Engine.max_fps = int(_original.get("fps", 0))
	if is_inside_tree():
		get_tree().paused = false


# ── Scenarios ────────────────────────────────────────────────────────

func _load_catalog() -> void:
	var files := PackedStringArray()
	for file in DirAccess.get_files_at(SETS_DIR):
		if file.ends_with(".json"):
			files.append(file)
	files.sort()
	for file in files:
		var loaded := Scenario.load_set("%s/%s" % [SETS_DIR, file])
		for scenario: Scenario in loaded.scenarios:
			_catalog.append({"set": String(loaded.name), "scenario": scenario})


## `--scenario=ID` after the `--` opens that one (a capture run's way in).
func _default_index() -> int:
	var wanted := DEFAULT_SCENARIO
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--scenario="):
			wanted = arg.get_slice("=", 1)
	for i in _catalog.size():
		if (_catalog[i].scenario as Scenario).id() == wanted:
			return i
	return 0


func _pick_scenario(index: int) -> void:
	if _catalog.is_empty():
		return
	_scenario_pick.select(index)
	_scenario = (_catalog[index].scenario as Scenario).duplicate_scenario()
	_sync_panel()
	_restart()
	_frame_camera()


## Side-on to the line the two meet along, a little behind it, so neither
## body hides the other. The scenario's bearings give the line before anyone
## has moved.
func _frame_camera() -> void:
	if _run == null:
		return
	var along := -_run.from
	var side := along.rotated(Vector3.UP, deg_to_rad(90.0))
	var offset := (side - along * 0.35).normalized()
	_cam_yaw = rad_to_deg(atan2(offset.x, offset.z))
	_cam_pitch = CAMERA_PITCH
	_cam_distance = CAMERA_DISTANCE


## Starts the scenario over, playing, in a fresh runner. A restart is cheap
## enough to do on every change of a number; the panel waits a beat (_queue_restart)
## so a drag of a slider does one.
func _restart() -> void:
	_restart_at = 0
	if _runner != null:
		_world.remove_child(_runner)
		_runner.queue_free()
		_runner = null
	_review = -1
	_live_pose.clear()
	_contact_tripped = false
	_stepping = false
	_step_pending = 0
	get_tree().paused = false
	Engine.physics_ticks_per_second = _hz
	_runner = ScenarioRunner.new()
	_runner.name = "Runner"
	var list: Array[Scenario] = [_scenario]
	_runner.scenarios = list
	_runner.live = true
	_runner.staged = true
	_runner.keep_hulls = true
	_runner.keep_centres = true
	_runner.keep_poses = true
	_world.add_child(_runner)
	_run = _runner.runs[0] if not _runner.runs.is_empty() else null
	_cam_target = Vector3(0.0, 1.0, 0.0)
	_on_run_started()


## What listens to the run: the plot strip.
func _on_run_started() -> void:
	if _plot != null:
		_plot.run = _run
		_plot.cursor = -1


func _queue_restart() -> void:
	_restart_at = Time.get_ticks_msec() + 250


func run() -> ScenarioRunner.Run:
	return _run


# ── Transport ────────────────────────────────────────────────────────

func is_playing() -> bool:
	return not get_tree().paused


func live_ticks() -> int:
	return (_run.telemetry[&"c"] as BodyTelemetry).ticks if _run != null else 0


## The tick the overlays and numbers show: the review cursor, or the latest.
func display_tick() -> int:
	return _review if _review >= 0 else live_ticks() - 1


func toggle_play() -> void:
	if get_tree().paused:
		_set_review(-1)
		get_tree().paused = false
	else:
		get_tree().paused = true


func pause() -> void:
	get_tree().paused = true


## One physics tick, exactly. Behind the live end it just moves the review
## cursor on; at the live end, paused, it lets one tick through.
func step() -> void:
	if _run == null:
		return
	if _review >= 0 and _review < live_ticks() - 1:
		_set_review(_review + 1)
		return
	_set_review(-1)
	if not get_tree().paused:
		get_tree().paused = true
	_step_pending += 1


func step_back() -> void:
	if _run == null or live_ticks() == 0:
		return
	var from := _review if _review >= 0 else live_ticks() - 1
	get_tree().paused = true
	_set_review(maxi(from - 1, 0))


func scrub_to(tick: int) -> void:
	if _run == null or live_ticks() == 0:
		return
	get_tree().paused = true
	_set_review(clampi(tick, 0, live_ticks() - 1))


## Moves the review cursor (-1 = the live end) and puts the skin where it was
## at that tick: the recorded bone poses and player transforms go back on, and
## the live ones are kept to go back to. Only the skin is rewound; the bodies'
## physics isn't, so a step or Play always carries on from the live end.
func _set_review(value: int) -> void:
	if _run == null:
		_review = -1
		return
	if value == _review:
		return
	if value >= 0 and _review < 0:
		_live_pose.clear()
		for tag: StringName in _run.actors():
			var tel := _run.telemetry[tag] as BodyTelemetry
			_live_pose[tag] = [tel.capture_pose(), tel.player.global_transform]
	_review = value
	for tag: StringName in _run.actors():
		var tel := _run.telemetry[tag] as BodyTelemetry
		if value >= 0 and value < tel.poses.size():
			tel.apply_pose(tel.poses[value], tel.roots[value])
		elif value < 0 and _live_pose.has(tag):
			tel.apply_pose(_live_pose[tag][0], _live_pose[tag][1])
	if value < 0:
		_live_pose.clear()


## Called by the Gate at the start of every physics tick, before the world's
## nodes: the one place a tick can be let through or held back whole.
func gate_tick() -> void:
	var tree := get_tree()
	if _stepping:
		tree.paused = true
		_stepping = false
		return
	if tree.paused:
		if _step_pending > 0:
			_step_pending -= 1
			_stepping = true
			_step_frame = Engine.get_physics_frames()
			tree.paused = false
		return
	if _pause_at_contact and not _contact_tripped and _runner != null and _runner.hit_frame() > 0 \
			and _runner.frame >= _runner.hit_frame() - 1:
		_contact_tripped = true
		tree.paused = true


## Called by the Stepper at the end of every frame: if the tick a step let
## through has finished, stop before a second frame of animation runs.
func end_of_frame() -> void:
	if _stepping and Engine.get_physics_frames() > _step_frame:
		get_tree().paused = true
		_stepping = false


func set_speed(value: float) -> void:
	_speed = value
	Engine.time_scale = value


func set_rate(hz: int) -> void:
	_hz = hz
	_restart()


# ── Frame ────────────────────────────────────────────────────────────

func _process(delta: float) -> void:
	if _restart_at > 0 and Time.get_ticks_msec() >= _restart_at:
		_restart()
	_update_camera(delta)
	_draw_overlays()
	_update_panel()
	if _plot != null:
		_plot.cursor = _review
		_plot.queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause") or event.is_action_pressed(&"character_menu"):
		_back()
		return
	if UIStyle.dev_focus_entry(get_viewport(), event, _first_focus):
		return
	if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_RIGHT):
		var motion := event as InputEventMouseMotion
		_cam_yaw -= motion.relative.x * 0.3
		_cam_pitch = clampf(_cam_pitch - motion.relative.y * 0.3, -80.0, 10.0)
	elif event is InputEventMouseButton and event.pressed:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_WHEEL_UP:
			_cam_distance = maxf(_cam_distance - 0.4, 1.5)
		elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_cam_distance = minf(_cam_distance + 0.4, 20.0)
	elif event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).physical_keycode:
			KEY_SPACE: toggle_play()
			KEY_PERIOD, KEY_RIGHT: step()
			KEY_COMMA, KEY_LEFT: step_back()
			KEY_R: _restart()
			KEY_F: _frame_camera()


func _back() -> void:
	get_tree().paused = false
	Engine.time_scale = 1.0
	SceneWipe.change_scene(VIEWER_SCENE)


# ── Camera ───────────────────────────────────────────────────────────

## Orbit camera on the pair: the mid-point of both centres of mass once
## there is one, else the contact point.
func _update_camera(delta: float) -> void:
	var goal := Vector3(0.0, 1.0, 0.0)
	if _run != null:
		var points: Array[Vector3] = []
		for tag: StringName in _run.actors():
			var s := _sample((_run.telemetry[tag] as BodyTelemetry), display_tick())
			if not s.is_empty():
				points.append(s.com)
		if not points.is_empty():
			goal = Vector3.ZERO
			for p in points:
				goal += p
			goal /= float(points.size())
			goal.y = maxf(goal.y, 0.6)
	# The panel covers the left and the plots the bottom: the pair sits in the
	# clear part of the window.
	_camera.h_offset = CAMERA_SHIFT.x
	_camera.v_offset = CAMERA_SHIFT.y
	_cam_target = _cam_target.lerp(goal, clampf(delta * CAMERA_FOLLOW_RATE, 0.0, 1.0))
	var orbit := Basis.from_euler(Vector3(deg_to_rad(_cam_pitch), deg_to_rad(_cam_yaw), 0.0))
	_camera.global_position = _cam_target + orbit * Vector3(0.0, 0.0, _cam_distance)
	_camera.look_at(_cam_target)


# ── Overlays ─────────────────────────────────────────────────────────

func _build_overlay_meshes() -> void:
	_lines = ImmediateMesh.new()
	var line_instance := MeshInstance3D.new()
	line_instance.name = "OverlayLines"
	line_instance.mesh = _lines
	line_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var line_material := StandardMaterial3D.new()
	line_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	line_material.vertex_color_use_as_albedo = true
	line_material.no_depth_test = true
	line_material.render_priority = 2
	line_instance.material_override = line_material
	add_child(line_instance)

	_plates = ImmediateMesh.new()
	var plate_instance := MeshInstance3D.new()
	plate_instance.name = "OverlayPlates"
	plate_instance.mesh = _plates
	plate_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var plate_material := StandardMaterial3D.new()
	plate_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	plate_material.vertex_color_use_as_albedo = true
	plate_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	plate_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	plate_material.render_priority = 1
	plate_instance.material_override = plate_material
	add_child(plate_instance)


func _line(a: Vector3, b: Vector3, colour: Color) -> void:
	_line_v.append(a)
	_line_v.append(b)
	_line_c.append(colour)
	_line_c.append(colour)


func _cross(at: Vector3, radius: float, colour: Color) -> void:
	_line(at - Vector3(radius, 0.0, 0.0), at + Vector3(radius, 0.0, 0.0), colour)
	_line(at - Vector3(0.0, radius, 0.0), at + Vector3(0.0, radius, 0.0), colour)
	_line(at - Vector3(0.0, 0.0, radius), at + Vector3(0.0, 0.0, radius), colour)


func _diamond(at: Vector3, radius: float, colour: Color) -> void:
	var corners := [at + Vector3(radius, 0.0, 0.0), at + Vector3(0.0, 0.0, radius),
		at - Vector3(radius, 0.0, 0.0), at - Vector3(0.0, 0.0, radius)]
	for i in 4:
		_line(corners[i], corners[(i + 1) % 4], colour)


func _draw_overlays() -> void:
	_lines.clear_surfaces()
	_plates.clear_surfaces()
	_line_v.clear()
	_line_c.clear()
	_plate_v.clear()
	_plate_c.clear()
	if _run != null:
		var tick := display_tick()
		for tag: StringName in _run.actors():
			var tel := _run.telemetry[tag] as BodyTelemetry
			var s := _sample(tel, tick)
			if s.is_empty():
				continue
			var accent := CARRIER_COLOUR if tag == &"c" else TACKLER_COLOUR
			if _show_support:
				_draw_support(s, accent)
			if _show_com:
				_draw_com(s, accent)
			if _show_limbs:
				_draw_limbs(tel, tick)
			if _show_bones:
				_draw_bones(s)
		_draw_contact(tick)
	_flush(_lines, Mesh.PRIMITIVE_LINES, _line_v, _line_c)
	_flush(_plates, Mesh.PRIMITIVE_TRIANGLES, _plate_v, _plate_c)


func _flush(mesh: ImmediateMesh, type: Mesh.PrimitiveType, vertices: PackedVector3Array,
		colours: PackedColorArray) -> void:
	if vertices.is_empty():
		return
	mesh.surface_begin(type)
	for i in vertices.size():
		mesh.surface_set_color(colours[i])
		mesh.surface_add_vertex(vertices[i])
	mesh.surface_end()


func _draw_com(s: Dictionary, accent: Color) -> void:
	var com: Vector3 = s.com
	var ground := float(s.ground) + GROUND_LIFT
	var under := Vector3(com.x, ground, com.z)
	_cross(com, 0.09, INK)
	_line(com, under, Color(INK, 0.55))
	_cross(under, 0.05, Color(INK, 0.7))
	if not _show_support:
		return
	var xcom: Vector3 = s.xcom
	_diamond(Vector3(xcom.x, ground, xcom.z), 0.08, accent)
	_line(under, Vector3(xcom.x, ground, xcom.z), accent)


func _draw_support(s: Dictionary, accent: Color) -> void:
	var hull: PackedVector2Array = s.hull
	var ground := float(s.ground) + GROUND_LIFT * 0.5
	var margin := float(s.margin)
	var plate := PLATE_OK if (not is_nan(margin) and margin >= 0.0) else PLATE_OUT
	var n := hull.size()
	for i in n:
		var a := hull[i]
		var b := hull[(i + 1) % n]
		if n >= 2:
			_line(Vector3(a.x, ground, a.y), Vector3(b.x, ground, b.y), accent)
	if n >= 3:
		for i in range(1, n - 1):
			for point: Vector2 in [hull[0], hull[i], hull[i + 1]]:
				_plate_v.append(Vector3(point.x, ground, point.y))
				_plate_c.append(plate)
	elif n == 1:
		_cross(Vector3(hull[0].x, ground, hull[0].y), 0.05, accent)
	# A short line from the diamond to the nearest edge shows the margin as a length.
	if n >= 2 and not is_nan(margin):
		var xcom: Vector3 = s.xcom
		var nearest := _nearest_on_hull(Vector2(xcom.x, xcom.z), hull)
		_line(Vector3(xcom.x, ground, xcom.z), Vector3(nearest.x, ground, nearest.y), Color(plate, 0.9))


static func _nearest_on_hull(point: Vector2, hull: PackedVector2Array) -> Vector2:
	var best := hull[0]
	var best_d := INF
	var n := hull.size()
	for i in n:
		var a := hull[i]
		var b := hull[(i + 1) % n]
		var edge := b - a
		var length_sq := edge.length_squared()
		var p := a if length_sq < 1e-12 else a + edge * clampf((point - a).dot(edge) / length_sq, 0.0, 1.0)
		var d := point.distance_squared_to(p)
		if d < best_d:
			best_d = d
			best = p
	return best


func _draw_limbs(tel: BodyTelemetry, tick: int) -> void:
	if tick < 1 or tick >= tel.centres.size():
		return
	var now := tel.centres[tick]
	var before := tel.centres[tick - 1]
	for i in now.size():
		var v := (now[i] - before[i]) / tel.dt
		var speed := v.length()
		if speed < 0.15:
			continue
		var heat := clampf(speed / 8.0, 0.0, 1.0)
		_line(now[i], now[i] + v * 0.12, Color(0.15, 0.45, 0.85).lerp(Color(0.9, 0.15, 0.1), heat))


func _draw_bones(s: Dictionary) -> void:
	var at: Dictionary = s.centres
	if at.is_empty():
		return
	for pair: Array in BONES:
		if at.has(pair[0]) and at.has(pair[1]):
			_line(at[pair[0]], at[pair[1]], GHOST_COLOUR)
	for bone: StringName in at:
		_cross(at[bone], 0.025, GHOST_COLOUR)


## The hit's line and size at the contact point, for a second and a half after it.
func _draw_contact(tick: int) -> void:
	var dt := (_run.telemetry[&"c"] as BodyTelemetry).dt
	if _run.hit_tick < 0 or tick < _run.hit_tick or tick > _run.hit_tick + int(1.5 / dt):
		return
	var length := 0.5
	var outcome := _run.outcome()
	if outcome.has("impulse"):
		length = clampf((outcome.impulse as Vector3).length() / 400.0, 0.25, 1.4)
	elif _run.scenario.event() == &"poke":
		length = clampf(float(_run.scenario.actor(&"poke").impulse) / 400.0, 0.25, 1.4)
	var tip := _run.contact + Vector3(0.0, 1.0, 0.0)
	var direction := _run.direction.normalized()
	var tail := tip - direction * length
	var side := direction.cross(Vector3.UP) * 0.08
	_line(tail, tip, INK)
	_line(tip, tip - direction * 0.16 + side, INK)
	_line(tip, tip - direction * 0.16 - side, INK)


## What the overlays and readout need at `tick`, in one shape for a live tick
## (BodyTelemetry.last) and a recorded one. Empty before the first reading.
func _sample(tel: BodyTelemetry, tick: int) -> Dictionary:
	if tel.ticks == 0:
		return {}
	if tick < 0 or tick >= tel.ticks - 1:
		return tel.last
	var at := {}
	if tick < tel.centres.size():
		var packed := tel.centres[tick]
		for i in BodyTelemetry.SEGMENTS.size():
			at[BodyTelemetry.SEGMENTS[i]] = packed[i]
	return {"com": Vector3(_at(tel, "com_x", tick), _at(tel, "com_y", tick), _at(tel, "com_z", tick)),
		"xcom": Vector3(_at(tel, "xcom_x", tick), 0.0, _at(tel, "xcom_z", tick)),
		"margin": _at(tel, "margin", tick),
		"hull": tel.hulls[tick] if tick < tel.hulls.size() else PackedVector2Array(),
		"centres": at, "ground": 0.0}


static func _at(tel: BodyTelemetry, channel: String, tick: int) -> float:
	return tel.value_at(channel, tick)


# ── Studio ───────────────────────────────────────────────────────────
# The animation viewer's white cove (animation_viewer.gd _build_ground_plane).
# The floor to stand on is ScenarioRunner's.

func _build_ground_plane() -> MeshInstance3D:
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(120.0, 120.0)
	var instance := MeshInstance3D.new()
	instance.name = "StudioGround"
	instance.mesh = mesh
	instance.position.y = -0.004
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.95, 0.95, 0.944)
	material.roughness = 1.0
	instance.material_override = material
	return instance


func _build_grid() -> MeshInstance3D:
	var mesh := ImmediateMesh.new()
	var half_steps := int(floor(GRID_HALF_EXTENT / GRID_STEP))
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for step_index in range(-half_steps, half_steps + 1):
		var x := step_index * GRID_STEP
		mesh.surface_set_color(GRID_COLOUR)
		mesh.surface_add_vertex(Vector3(x, 0.0, -GRID_HALF_EXTENT))
		mesh.surface_add_vertex(Vector3(x, 0.0, GRID_HALF_EXTENT))
		mesh.surface_add_vertex(Vector3(-GRID_HALF_EXTENT, 0.0, x))
		mesh.surface_add_vertex(Vector3(GRID_HALF_EXTENT, 0.0, x))
	mesh.surface_end()
	var instance := MeshInstance3D.new()
	instance.name = "StudioGrid"
	instance.mesh = mesh
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	instance.material_override = material
	return instance


func _build_fill_light() -> DirectionalLight3D:
	var light := DirectionalLight3D.new()
	light.name = "Fill"
	light.rotation_degrees = Vector3(-28.0, -46.0, 0.0)
	light.light_energy = 0.28
	light.shadow_enabled = false
	return light


# ── Panel ────────────────────────────────────────────────────────────

func _build_ui() -> void:
	$Overlay.process_mode = Node.PROCESS_MODE_ALWAYS
	var root := VBoxContainer.new()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_theme_constant_override(&"separation", UIStyle.DEV_GAP)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_menu_panel = UIStyle.dev_panel()
	_menu_panel.position = MENU_POSITION
	_menu_panel.custom_minimum_size.x = MENU_WIDTH
	_menu_scroll = ScrollContainer.new()
	_menu_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_menu_scroll.add_child(root)
	_menu_panel.add_child(_menu_scroll)
	_ui.add_child(_menu_panel)
	_menu_root = root

	root.add_child(UIStyle.label("BODY LAB", UIStyle.SIZE_TITLE,
		UIStyle.TEXT_PRIMARY, UIStyle.WEIGHT_HEAVY, UIStyle.TRACK_TITLE))

	var metrics := GridContainer.new()
	metrics.columns = 2
	metrics.add_theme_constant_override(&"h_separation", UIStyle.DEV_GAP)
	metrics.add_theme_constant_override(&"v_separation", UIStyle.DEV_GAP)
	root.add_child(metrics)
	_state_label = _add_metric(metrics, "STATE")
	_time_label = _add_metric(metrics, "TICK")
	_margin_c_label = _add_metric(metrics, "MARGIN C")
	_margin_t_label = _add_metric(metrics, "MARGIN T")

	var scenario := _section(root, "Scenario")
	_scenario_pick = OptionButton.new()
	_scenario_pick.clip_text = true
	_scenario_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for entry in _catalog:
		_scenario_pick.add_item("%s · %s" % [entry.set, (entry.scenario as Scenario).id()])
	_scenario_pick.item_selected.connect(_pick_scenario)
	UIStyle.dev_drop_mouse_focus(_scenario_pick)
	scenario.add_child(_scenario_pick)
	_first_focus = _scenario_pick

	var events := []
	for entry: Array in EVENT_BUTTONS:
		var event: StringName = entry[1]
		events.append([entry[0], func() -> void: _on_event(event)])
	_event_row = UIStyle.dev_button_row(events, ButtonGroup.new(), 0)
	scenario.add_child(_event_row)
	var models := []
	for entry: Array in MODELS:
		var model: String = entry[1]
		models.append([entry[0], func() -> void: _on_model(model)])
	_model_row = UIStyle.dev_button_row(models, ButtonGroup.new(), 0)
	scenario.add_child(_model_row)

	var setup := _section(root, "Setup")
	for entry: Array in Scenario.PARAMS:
		var path: String = entry[0]
		var row := UIStyle.dev_slider_row(entry[1], entry[2], entry[3], entry[4], entry[2],
			func(v: float) -> void: _on_param(path, v), _format_for(entry[5]))
		_param_rows[path] = row
		setup.add_child(row.node)
	_poke_section = VBoxContainer.new()
	_poke_section.add_theme_constant_override(&"separation", UIStyle.DEV_ROW_GAP)
	var bones := []
	for entry: Array in POKE_BONES:
		var bone: String = entry[1]
		bones.append([entry[0], func() -> void: _on_poke_bone(bone)])
	_poke_bone_row = UIStyle.dev_button_row(bones, ButtonGroup.new(), 1)
	_poke_section.add_child(_poke_bone_row)
	var fall := UIStyle.dev_button("WHOLE-BODY FALL", true)
	fall.toggled.connect(func(on: bool) -> void:
		if not _syncing:
			_scenario.set_param("poke.fall", on)
			_queue_restart())
	fall.name = "PokeFall"
	_poke_section.add_child(fall)
	setup.add_child(_poke_section)

	var transport := _section(root, "Transport")
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override(&"separation", 6)
	for entry: Array in [["BACK", step_back], ["PLAY", toggle_play], ["STEP", step], ["RESTART", _restart]]:
		var b := UIStyle.dev_button(entry[0])
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(entry[1])
		buttons.add_child(b)
		if entry[0] == "PLAY":
			_play_button = b
	transport.add_child(buttons)
	var speeds := []
	for entry: Array in SPEEDS:
		var value: float = entry[1]
		speeds.append([entry[0], func() -> void: set_speed(value)])
	transport.add_child(UIStyle.dev_button_row(speeds, ButtonGroup.new(), 2))
	var rates := []
	for entry: Array in RATES:
		var hz: int = entry[1]
		rates.append([entry[0], func() -> void: set_rate(hz)])
	transport.add_child(UIStyle.dev_button_row(rates, ButtonGroup.new(), 0))
	transport.add_child(_toggle("STOP BEFORE CONTACT", _pause_at_contact, func(on: bool) -> void:
		_pause_at_contact = on
		_contact_tripped = false))

	var overlay := _section(root, "Overlay")
	var toggles := HBoxContainer.new()
	toggles.add_theme_constant_override(&"separation", 6)
	toggles.add_child(_toggle("SUPPORT", _show_support, func(on: bool) -> void: _show_support = on))
	toggles.add_child(_toggle("COM", _show_com, func(on: bool) -> void: _show_com = on))
	toggles.add_child(_toggle("LIMBS", _show_limbs, func(on: bool) -> void: _show_limbs = on))
	toggles.add_child(_toggle("FRAME", _show_bones, func(on: bool) -> void: _show_bones = on))
	overlay.add_child(toggles)

	var reference := _section(root, "Reference")
	var reference_row := HBoxContainer.new()
	reference_row.add_theme_constant_override(&"separation", 6)
	for entry: Array in [["PIN RUN", _pin_reference], ["CLEAR", _clear_reference], ["EXPORT", _export_run]]:
		var b := UIStyle.dev_button(entry[0])
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(entry[1])
		reference_row.add_child(b)
	reference.add_child(reference_row)
	_notice = UIStyle.dev_caption("", true)
	reference.add_child(_notice)

	_build_readout_panel()
	_plot = LabPlot.new()
	_plot.scrubbed.connect(scrub_to)
	_ui.add_child(_plot)
	_hints = KeyHintBar.new()
	_hints.set_hints([
		{"keys": "Space", "label": "Play"},
		{"keys": ". / ,", "label": "Step / back"},
		{"keys": "R", "label": "Restart"},
		{"keys": "F", "label": "Frame"},
		{"keys": "Right-drag / Wheel", "label": "Orbit / zoom"},
		{"keys": "Esc / C", "label": "Back"},
	])
	_ui.add_child(_hints)
	get_viewport().size_changed.connect(_on_resized)
	_on_resized.call_deferred()


func _toggle(text: String, on: bool, callback: Callable) -> Button:
	var b := UIStyle.dev_button(text, true)
	b.button_pressed = on
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.toggled.connect(callback)
	return b


func _section(parent: Control, title: String) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", UIStyle.DEV_ROW_GAP)
	col.add_child(UIStyle.dev_heading(title))
	parent.add_child(col)
	return col


func _add_metric(grid: GridContainer, caption: String) -> Label:
	var card := UIStyle.dev_metric_card(caption)
	grid.add_child(card.node)
	return card.value_label


func _format_for(unit: String) -> Callable:
	match unit:
		"bearing": return UIStyle.dev_bearing
		"kg": return func(v: float) -> String: return "%.0f kg" % v
		"N·s": return func(v: float) -> String: return "%.0f N·s" % v
		_: return func(v: float) -> String: return "%.2f" % v


func _build_readout_panel() -> void:
	var panel := UIStyle.dev_panel()
	panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.offset_left = -READOUT_WIDTH - MENU_POSITION.x
	panel.offset_right = -MENU_POSITION.x
	panel.offset_top = MENU_POSITION.y
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", UIStyle.DEV_ROW_GAP)
	panel.add_child(col)
	col.add_child(UIStyle.dev_heading("Readout"))
	_readout = UIStyle.dev_readout("")
	_readout.custom_minimum_size.x = READOUT_WIDTH - UIStyle.DEV_PAD * 2.0
	col.add_child(_readout)
	_ui.add_child(panel)


func _on_resized() -> void:
	if _menu_scroll != null:
		UIStyle.dev_fit_scroll(_menu_panel, _menu_scroll, _menu_root)
	var window := get_viewport().get_visible_rect().size
	if _hints != null:
		_hints.position = Vector2(24.0, window.y - 40.0)
	if _plot != null:
		var left := MENU_POSITION.x * 2.0 + MENU_WIDTH + 12.0
		_plot.position = Vector2(left, window.y - UIStyle.DEV_HINT_CLEARANCE - PLOT_HEIGHT)
		_plot.size = Vector2(window.x - left - MENU_POSITION.x, PLOT_HEIGHT)


## Puts the panel's controls on the working scenario's values, without
## restarting (the controls' own signals are held).
func _sync_panel() -> void:
	_syncing = true
	for i in EVENT_BUTTONS.size():
		(_event_row.get_child(i) as Button).set_pressed_no_signal(EVENT_BUTTONS[i][1] == _scenario.event())
	for i in MODELS.size():
		(_model_row.get_child(i) as Button).set_pressed_no_signal(MODELS[i][1] == _scenario.model())
	for entry: Array in Scenario.PARAMS:
		var path: String = entry[0]
		var row: Dictionary = _param_rows[path]
		var value := float(_scenario.get_param(path))
		if path.ends_with(".mass") and value <= 0.0:
			value = Tuning.PLAYER_DEFAULT_MASS_KG
		(row.slider as HSlider).value = value
		(row.node as Control).visible = _scenario.applies(path)
	_poke_section.visible = _scenario.event() == &"poke"
	var bone := String(_scenario.get_param("poke.bone"))
	for i in POKE_BONES.size():
		(_poke_bone_row.get_child(i) as Button).set_pressed_no_signal(POKE_BONES[i][1] == bone)
	(_poke_section.get_node("PokeFall") as Button).set_pressed_no_signal(bool(_scenario.get_param("poke.fall")))
	_syncing = false
	UIStyle.dev_fit_scroll.call_deferred(_menu_panel, _menu_scroll, _menu_root)


func _on_event(event: StringName) -> void:
	_scenario.data.event = String(event)
	_sync_panel()
	_restart()


func _on_model(model: String) -> void:
	_scenario.data.model = model
	_restart()


func _on_param(path: String, value: float) -> void:
	if _syncing:
		return
	_scenario.set_param(path, value)
	_queue_restart()


func _on_poke_bone(bone: String) -> void:
	_scenario.set_param("poke.bone", bone)
	_restart()


## Keeps the plotted channels of this run, to lie under the next one.
func _pin_reference() -> void:
	if _run == null:
		return
	_reference = LabPlot.capture(_run, "%s, %d Hz" % [_run.scenario.label(), _hz])
	_plot.reference = _reference
	_notice.text = "Pinned: %s." % _reference.label


func _clear_reference() -> void:
	_reference = {}
	_plot.reference = _reference
	_notice.text = ""


## The run's numbers and every channel, to user://body_lab/, for a diff or a
## script to read. The file is the batch baseline's shape plus the channels.
func _export_run() -> void:
	if _run == null:
		return
	var path := "user://body_lab/%s_%dhz.json" % [_scenario.id(), _hz]
	var data := {"scenario": _scenario.data, "hz": _hz, "summary": _run.summary(), "telemetry": {}}
	for tag: StringName in _run.actors():
		data.telemetry[String(tag)] = (_run.telemetry[tag] as BodyTelemetry).to_json()
	var error := ScenarioReport.write_json(path, data)
	_notice.text = "Wrote %s" % ProjectSettings.globalize_path(path) if error == OK 		else "Couldn't write the file (error %d)." % error


func _update_panel() -> void:
	if _run == null or _state_label == null:
		return
	var tick := display_tick()
	var dt := (_run.telemetry[&"c"] as BodyTelemetry).dt
	_state_label.text = "REVIEW" if _review >= 0 else ("PLAYING" if is_playing() else "PAUSED")
	_time_label.text = "%d · %.2f s" % [maxi(tick, 0), maxi(tick, 0) * dt]
	_play_button.text = "PAUSE" if is_playing() else "PLAY"
	_margin_c_label.text = _fmt(_at(_run.telemetry[&"c"], "margin", tick), "%+.2f m")
	_margin_t_label.text = _fmt(_at(_run.telemetry[&"t"], "margin", tick), "%+.2f m") \
		if _run.telemetry.has(&"t") else "—"
	_readout.text = _readout_text(tick, dt)


func _readout_text(tick: int, dt: float) -> String:
	var lines := PackedStringArray()
	var contact := ""
	if _run.hit_tick >= 0:
		contact = "   contact %+.2f s" % ((tick - _run.hit_tick) * dt)
	lines.append(_run.scenario.label())
	lines.append("tick %d  %.2f s  %d Hz%s" % [maxi(tick, 0), maxi(tick, 0) * dt, roundi(1.0 / dt), contact])
	var outcome := _run.outcome()
	if not outcome.is_empty() and _run.hit_tick >= 0 and tick >= _run.hit_tick:
		lines.append("%s -> %s  drive %+.1f  b %.2f" % [_run.scenario.event(), outcome.get("outcome", "-"),
			float(outcome.get("drive", NAN)), float(outcome.get("b", NAN))])
	lines.append("")
	lines.append("%-12s %10s %10s" % ["", "CARRIER", "TACKLER"])
	var tels: Array = [_run.telemetry[&"c"], _run.telemetry.get(&"t")]
	var rows := [
		["state", "", func(t: BodyTelemetry) -> String: return _state_of(t, tick)],
		["margin", "%+.2f m", "margin"],
		["lean", "%.1f°", "lean"],
		["hips", "%.2f m", "hips"],
		["feet down", "%.0f", "support"],
		["foot slip", "%.2f m/s", "slip"],
		["speed", "%.1f m/s", "speed_c"],
		["motor", "%.0f%%", "strength"],
		["spin", "%.0f rad/s", "spin"],
	]
	for row: Array in rows:
		var cells := PackedStringArray()
		for tel: Variant in tels:
			if tel == null:
				cells.append("—")
			elif row[2] is Callable:
				cells.append((row[2] as Callable).call(tel))
			else:
				var v := _at(tel as BodyTelemetry, row[2], tick)
				cells.append(_fmt(v * 100.0 if row[2] == "strength" else v, row[1]))
		lines.append("%-12s %10s %10s" % [row[0], cells[0], cells[1]])
	return "\n".join(lines)


static func _state_of(tel: BodyTelemetry, tick: int) -> String:
	var phase := int(_at(tel, "phase", tick))
	if phase <= 0:
		return "ON FEET"
	return String(PlayerRagdoll.Phase.keys()[phase]).replace("_", " ")


static func _fmt(value: float, pattern: String) -> String:
	return "—" if is_nan(value) else pattern % value
