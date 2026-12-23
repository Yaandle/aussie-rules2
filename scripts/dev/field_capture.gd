extends Node

## Dev tool (2026-12-22, written for Field 3, the regional oval): the real Full
## Game on a chosen ground, AI against AI, seen through the real broadcast rig's
## FULL_SIDE or CHASE (third-person) camera, with the frame cost printed. It is
## how a new ground is checked against "the stands must not cover the play":
## the lens, the scoreboard, the HUD and the ground are exactly what a player gets.
##
##   Godot_console.exe --path . res://scenes/dev/field_capture.tscn -- \
##       [--field=park|bush|regional|state] [--mode=side|chase] [--seconds=60] [--seed=1] \
##       [--out=res://highlights/captures/field] [--shots=6,14,22,...] [--teleport=x,z] \
##       [--views="cx,cy,cz,lx,ly,lz[,fov];..." [--nohud]]
##   (windowed: it needs a GPU; --headless has no renderer.)
##
## --views swaps the rig for a fixed lens: one PNG per view (cx,cy,cz the lens,
## lx,ly,lz what it looks at), named view_NN, for looking at a prop up close.
## Frames can come from Godot's movie writer (`--write-movie <dir>/f.png --fixed-fps
## 30`, every frame) or from --shots (a PNG of the main viewport at each listed
## second of game time into --out). --teleport=x,z moves the ball there at the
## 4 s mark (a loose-ball drop: the AI converges on it), to put the lens on a
## particular wing. At the end it prints FIELD_CAPTURE with the mean draw calls,
## primitives and objects per frame (RenderingServer's counters) and the CPU and
## GPU render time of the main viewport, over the second half of the run.
## Settings are changed in memory only, never saved.

const FULL_GAME := "res://scenes/modes/full_game.tscn"
const WARM := 4.0

var _args := {}
var _game: Node
var _camera: BroadcastCamera
var _player: PlayerController
var _mode := BroadcastCamera.Mode.FULL_SIDE
var _sim := 0.0
var _seconds := 60.0
var _out := ""
var _shots: Array[float] = []
var _teleport := Vector2.INF
var _done_teleport := false
var _views: Array[PackedFloat32Array] = []
var _view_cam: Camera3D
var _view_index := 0
var _view_at := 2.0
## Per-lens render cost, sampled while a --views lens settles (the 0.2 s before
## its screenshot), printed as FIELD_BENCH. A fixed lens makes this repeatable;
## the live-match means below move with where the ball is.
var _bench_draws: Array[float] = []
var _bench_prims: Array[float] = []
var _bench_gpu: Array[float] = []
var _draws: Array[float] = []
var _prims: Array[float] = []
var _objs: Array[float] = []
var _cpu: Array[float] = []
var _gpu: Array[float] = []


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	seed(int(_args.get("seed", "1")))
	_seconds = float(_args.get("seconds", "60"))
	_mode = BroadcastCamera.Mode.CHASE if String(_args.get("mode", "side")) == "chase" \
		else BroadcastCamera.Mode.FULL_SIDE
	match String(_args.get("field", "regional")):
		"park":
			Settings.field_style = Settings.FieldStyle.CLASSIC
		"bush":
			Settings.field_style = Settings.FieldStyle.OVAL_1
		"state":
			Settings.field_style = Settings.FieldStyle.SMALL_STADIUM
		_:
			Settings.field_style = Settings.FieldStyle.REGIONAL
	if _args.has("shots"):
		for s in String(_args.shots).split(","):
			_shots.append(float(s))
	if _args.has("teleport"):
		var xz := String(_args.teleport).split(",")
		_teleport = Vector2(float(xz[0]), float(xz[1]))
	_out = ProjectSettings.globalize_path(String(_args.get("out", "res://highlights/captures/field")))
	DirAccess.make_dir_recursive_absolute(_out)
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	_game = (load(FULL_GAME) as PackedScene).instantiate()
	add_child(_game)
	_player = ControlMode.controlled_player(Tuning.Team.HOME)
	var slot: int = (_game.get("_home_players") as Array).find(_player)
	_player.set_brain(_game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
		_game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
	_camera = _game.get("_camera") as BroadcastCamera
	_camera.set_mode(_mode)
	if _args.has("views"):
		for v in String(_args.views).split(";", false):
			_views.append(PackedFloat32Array(Array(v.split(",")).map(func(x): return float(x))))
		_view_cam = Camera3D.new()
		_view_cam.far = 1500.0
		add_child(_view_cam)
	if _args.has("nohud"):
		for layer in _game.find_children("*", "CanvasLayer", true, false):
			(layer as CanvasLayer).visible = false
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)


func _process(delta: float) -> void:
	_sim += delta
	if _camera.mode != _mode:
		_camera.set_mode(_mode)
	if _mode == BroadcastCamera.Mode.CHASE and _camera.target != _player:
		_camera.target = _player
	if _view_cam != null and _view_index < _views.size() and _sim >= _view_at:
		var v := _views[_view_index]
		_view_cam.fov = v[6] if v.size() > 6 else 60.0
		_view_cam.global_position = Vector3(v[0], v[1], v[2])
		_view_cam.look_at(Vector3(v[3], v[4], v[5]))
		_view_cam.make_current()
		if _sim >= _view_at + 0.3:
			var vrid := get_viewport().get_viewport_rid()
			_bench_draws.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
			_bench_prims.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
			_bench_gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(vrid))
		if _sim >= _view_at + 0.5:
			print("FIELD_BENCH view=%d draws=%.0f prims=%.0f gpu_ms=%.2f" % [_view_index,
				_mean(_bench_draws), _mean(_bench_prims), _mean(_bench_gpu)])
			_bench_draws.clear()
			_bench_prims.clear()
			_bench_gpu.clear()
			var path := _out.path_join("view_%02d.png" % _view_index)
			get_viewport().get_texture().get_image().save_png(path)
			print("view ", path)
			_view_index += 1
			_view_at = _sim + 0.1
	elif _view_cam != null and _view_index >= _views.size():
		get_tree().quit()
	if _teleport != Vector2.INF and not _done_teleport and _sim > WARM:
		_done_teleport = true
		var ball := _camera.ball
		if ball != null:
			ball.global_position = Vector3(_teleport.x, 1.0, _teleport.y)
			ball.linear_velocity = Vector3.ZERO
	if _sim > _seconds * 0.5:
		var rid := get_viewport().get_viewport_rid()
		_draws.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		_prims.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
		_objs.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME))
		_cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
		_gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	while not _shots.is_empty() and _sim >= _shots[0]:
		var t := _shots.pop_front() as float
		var path := _out.path_join("%s_%s_t%03d.png" % [_args.get("field", "regional"),
			"chase" if _mode == BroadcastCamera.Mode.CHASE else "side", int(t)])
		get_viewport().get_texture().get_image().save_png(path)
		print("shot ", path, " ball ", _camera.ball.global_position if _camera.ball != null else "-")
	if _sim >= _seconds:
		print("FIELD_CAPTURE field=%s mode=%s frames=%d draw_calls=%.0f primitives=%.0f objects=%.0f cpu_ms=%.2f gpu_ms=%.2f" % [
			_args.get("field", "regional"), "chase" if _mode == BroadcastCamera.Mode.CHASE else "side",
			_draws.size(), _mean(_draws), _mean(_prims), _mean(_objs), _mean(_cpu), _mean(_gpu)])
		get_tree().quit()


func _mean(a: Array[float]) -> float:
	if a.is_empty():
		return 0.0
	var s := 0.0
	for v in a:
		s += v
	return s / a.size()
