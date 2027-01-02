extends Node

## Dev tool (2026-12-24): the real Full Game on the regional oval seen through
## CAM 1, the broadcast camera on the deck over the north stand (StandCamera).
##
##   Godot_console.exe --path . --resolution 1920x1080 res://scenes/dev/stand_cam.tscn -- [mode=view|place|play|show] [seed=3] [seconds=40]
##   (add --write-movie <file>.avi --fixed-fps 30 before the scene to record it)
##
## view (default): AI against AI, no HUD: only the camera's picture.
## place: a free lens shows the camera on its deck, goes round behind it and into
##        the lens; from there it is the camera's picture.
## play: you play, and the stick is read the way the camera sees the ground.
## show: 7 s to get play going, then 10 s looking back at the camera from the
##       field side while its head pans and tips, then its own picture zooming.

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const MARKERS: Array[StringName] = [&"SwitchTargetMarker", &"PassTargetMarker", &"ControlledPlayerRing"]

var _args := {}
var _mode := "view"
var _game: Node
var _rig: BroadcastCamera
var _cam: StandCamera
var _free: Camera3D
var _pivot := Vector3.ZERO
var _seconds := 0.0
var _time := 0.0


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	_mode = String(_args.get("mode", "view"))
	_seconds = float(_args.get("seconds", "0"))
	seed(int(_args.get("seed", "3")))
	process_priority = 100
	process_physics_priority = 100
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.field_style = Settings.FieldStyle.REGIONAL
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	Settings.full_game_camera_mode = Settings.FullGameCameraMode.THIRD_PERSON
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	_rig = _game.get("_camera") as BroadcastCamera
	_rig.set_mode(BroadcastCamera.Mode.CHASE)
	if _mode != "play":
		var player := ControlMode.controlled_player(Tuning.Team.HOME)
		var slot: int = (_game.get("_home_players") as Array).find(player)
		player.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
			_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
		for layer in _game.find_children("*", "CanvasLayer", true, false):
			(layer as CanvasLayer).visible = false
	var axis := _game.find_child("PanAxis", true, false) as Node3D
	assert(axis != null, "regional_environment.tscn has no StandCamera/PanAxis")
	_pivot = axis.global_position
	_cam = StandCamera.new()
	add_child(_cam)
	_cam.setup(_pivot)
	_cam.head = _game.find_child("BroadcastCameraHead", true, false) as Node3D
	_cam.tilt = _game.find_child("BroadcastCameraTilt", true, false) as Node3D
	_free = Camera3D.new()
	_free.far = 1500.0
	_free.near = 0.15
	add_child(_free)


func _process(delta: float) -> void:
	_time += delta
	_cam.ball = _rig.ball
	_cam.operate(delta)
	if _mode != "play":
		for node in _game.find_children("*", "Node3D", true, false):
			var script := node.get_script() as Script
			if script != null and script.get_global_name() in MARKERS:
				(node as Node3D).visible = false
	if _mode == "place" and _time < PUSH_END:
		_fly(_time)
		_free.make_current()
	elif _mode == "show" and _time < SHOW_LENS:
		_showcase(_time - SHOW_START)
		_free.make_current()
	elif _mode == "show":
		_zoom(_time - SHOW_LENS)
		_cam.make_current()
	else:
		_cam.make_current()
	_hold_stick()
	if _seconds > 0.0 and _time >= _seconds:
		get_tree().quit()


func _physics_process(_delta: float) -> void:
	_hold_stick()


## In play mode the stick's "up" is away from this lens (+Z), not from the chase rig.
func _hold_stick() -> void:
	if _mode == "play":
		_rig.set("_steer_yaw", PI)


# The showcase, seconds of game time.
const SHOW_START := 7.0
const SHOW_LENS := 17.0


## From the field side, looking back at the camera on its deck: the lens pushes
## in and pulls out while the head is swung and tipped by hand.
func _showcase(t: float) -> void:
	var near_in := _smooth((t - 1.2) / 3.0) * (1.0 - _smooth((t - 7.4) / 2.4))
	var drift := _smooth(t / 10.0)
	_free.global_position = _around(lerpf(34.0, 14.0, drift), lerpf(9.0, 6.2, near_in), lerpf(3.0, 1.9, near_in))
	_free.look_at(_pivot + Vector3(0.0, lerpf(-0.45, 0.25, near_in), 0.0))
	_free.fov = lerpf(42.0, 24.0, near_in)
	var swing := _smooth(t / 1.0) * (1.0 - _smooth((t - 9.0) / 1.0))
	if _cam.head != null:
		_cam.head.global_rotation = Vector3(0.0, deg_to_rad(40.0) * sin(t * TAU / 5.5) * swing, 0.0)
	if _cam.tilt != null:
		_cam.tilt.rotation.x = deg_to_rad(13.0) * sin(t * TAU / 3.6) * swing


## The camera's own picture, pushed well in on the play and back out again (on
## top of whatever the operator's zoom is doing).
func _zoom(t: float) -> void:
	var k := _smooth((t - 1.6) / 2.6) * (1.0 - _smooth((t - 6.0) / 2.4))
	_cam.fov = rad_to_deg(2.0 * atan(tan(deg_to_rad(_cam.fov) * 0.5) * lerpf(1.0, 0.36, k)))


# The place flight, seconds: a crane in, a half circle round to the operator's
# side, then over the top of the camera and into the lens.
const CRANE_END := 3.2
const ROUND_END := 7.0
const PUSH_END := 9.0


func _smooth(x: float) -> float:
	var v := clampf(x, 0.0, 1.0)
	return v * v * (3.0 - 2.0 * v)


## angle 0 is in front of the lens (+Z, the field side), 180 behind it.
func _around(angle: float, radius: float, height: float) -> Vector3:
	var a := deg_to_rad(angle)
	return _pivot + Vector3(sin(a) * radius, height, cos(a) * radius)


func _fly(t: float) -> void:
	var deck := _pivot + Vector3(0.0, 0.0, 0.0)
	if t < CRANE_END:
		var u := _smooth(t / CRANE_END)
		_free.global_position = _around(38.0, 46.0, 17.0).lerp(_around(48.0, 7.5, 2.6), u)
		_free.look_at((deck + Vector3(0, -3.5, 2.0)).lerp(deck + Vector3(0, 0.2, 0), u))
		_free.fov = lerpf(48.0, 42.0, u)
	elif t < ROUND_END:
		var u := _smooth((t - CRANE_END) / (ROUND_END - CRANE_END))
		_free.global_position = _around(lerpf(48.0, 180.0, u), lerpf(7.5, 2.9, u), lerpf(2.6, 1.25, u))
		_free.look_at(deck + Vector3(0, lerpf(0.2, 0.35, u), lerpf(0.0, 1.2, u)))
		_free.fov = lerpf(42.0, 50.0, u)
	else:
		var u := _smooth((t - ROUND_END) / (PUSH_END - ROUND_END))
		var from := _around(180.0, 2.9, 1.25)
		var over := _pivot + Vector3(0.0, 1.9, 0.1)
		_free.global_position = from.lerp(over, u).lerp(over.lerp(_cam.global_position, u), u)
		var from_look := Transform3D(Basis.IDENTITY, from).looking_at(deck + Vector3(0, 0.35, 1.2))
		_free.global_basis = Basis(from_look.basis.get_rotation_quaternion().slerp(
			_cam.global_basis.get_rotation_quaternion(), _smooth(u)))
		_free.fov = lerpf(50.0, _cam.fov, u)
