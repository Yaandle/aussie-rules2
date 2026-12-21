extends Node

## Dev tool (2026-12-21): a still of live gameplay on the park oval - the player's own
## HOME runner carrying the ball, two team-mates (one close to the lens, one back),
## and an AWAY player chasing - shot from a low side-on lens like the "I made my own
## AFL game from scratch" cover. Real PlayerController bodies, real physics and
## animation, scripted brains (RunBrain); only the camera is staged.
##
##   Godot_console.exe --path . res://scenes/dev/run_with_ball_capture.tscn -- \
##       [--out=res://highlights/captures] [--size=1122x1402] [--field=menu|park|bush] [--kit=default|profile] [--run_z=62] [--run_x=-12] \
##       [--model=9thbuild] [--from=1.4] [--to=3.2] [--every=6] [--fov=40] [--cam=x,y,z] [--look_y=1.0]
##   (windowed: it needs a GPU; --headless has no renderer.)
##
## The lens rides alongside the carrier at a fixed offset, looking across the run at
## the boundary fence. Frames are saved every `--every` physics frames from `--from`
## to `--to` seconds after the start, so the best stride can be picked by eye.
## Players' offsets from the carrier (metres): run direction +x, lens looks +z.
## Nothing is saved to the user's profile (Settings / CharacterProfile in memory only).

const PlayerScene := preload("res://scenes/player/player.tscn")
const BallScene := preload("res://scenes/ball/ball.tscn")
const FIELD_SCENE := preload("res://scenes/field/field.tscn")
const ENVIRONMENT := preload("res://materials/broadcast_environment.tres")

## Offsets in the run frame: x along the run (negative = behind the carrier),
## z across it (positive = away from the lens). Camera sits at z = -CAM_BACK.
const CARRIER_Z := 0.0
const MATES := [Vector3(-1.7, 0.0, -2.3), Vector3(-3.2, 0.0, 1.8)]
const CHASER := Vector3(-1.4, 0.0, 2.2)

class RunBrain extends PlayerBrain:
	var direction := Vector3.RIGHT
	var pace := 1.0

	func wish_direction(_controller: PlayerController) -> Vector3:
		return direction

	func gait() -> float:
		return pace


var _args := {}
var _view: SubViewport
var _camera: Camera3D
var _carrier: PlayerController
var _t0 := 0   ## physics frame the run starts on


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var size := Vector2i(1122, 1402)
	if _args.has("size"):
		var wh := String(_args.size).split("x")
		size = Vector2i(int(wh[0]), int(wh[1]))
	if _args.has("model"):
		CharacterProfile.model_id = String(_args.model)   # in memory only
	# "bush" (default) = Field 2's gums and hedges with the generated white fence swapped in for its
	# brown rails (the cover has a white picket fence); "park" = Field 1; "menu" = the plain generated field.
	var style := String(_args.get("field", "bush"))
	Settings.field_style = Settings.FieldStyle.CLASSIC if style == "park" else Settings.FieldStyle.OVAL_1
	# The cover shows the default kit, not the saved CHARACTER-screen one: blank it in memory
	# (never saved) unless --kit=profile.
	if String(_args.get("kit", "default")) == "default":
		CharacterProfile.jersey_color = ""
		CharacterProfile.shorts_color = ""
		CharacterProfile.socks_color = ""
		CharacterProfile.boot_color = ""
	var out := ProjectSettings.globalize_path(String(_args.get("out", "res://highlights/captures")))
	DirAccess.make_dir_recursive_absolute(out)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	RenderingServer.directional_shadow_atlas_set_size(8192, true)

	_view = SubViewport.new()
	_view.size = size
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_view.msaa_3d = Viewport.MSAA_8X
	_view.positional_shadow_atlas_size = 4096
	add_child(_view)
	var root := Node3D.new()
	_view.add_child(root)
	var environment := WorldEnvironment.new()
	environment.environment = ENVIRONMENT
	root.add_child(environment)
	var sun := DirectionalLight3D.new()
	# ReplayStage's (and so full_game.tscn's) sun.
	sun.transform = Transform3D(Basis(Vector3(0.8637, -0.3627, 0.3499), Vector3(0.0, 0.6943, 0.7197),
		Vector3(-0.5039, -0.6216, 0.5998)).transposed(), Vector3(0.0, 40.0, 0.0))
	sun.light_energy = 1.05
	sun.light_angular_distance = 0.0
	sun.shadow_bias = 0.05
	sun.shadow_normal_bias = 1.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 120.0
	sun.shadow_enabled = true
	sun.shadow_opacity = 0.9
	sun.directional_shadow_blend_splits = true
	root.add_child(sun)
	var field := FIELD_SCENE.instantiate() as Field
	field.follow_field_style = style != "menu"
	root.add_child(field)
	if style == "bush" and not _args.has("rails"):
		var rails := field.get_node_or_null("Oval1Environment/Oval1Fence") as Node3D
		if rails != null:
			rails.visible = false
		field._build_fence()
		# The generated ribbon is cream but the side facing the lens is in shade and reads slate: lift it
		# to the white of the cover's picket fence (a little emission, so it stays white in shadow).
		var ribbon := field.get_node_or_null("Fence") as MeshInstance3D
		if ribbon != null:
			var white := StandardMaterial3D.new()
			white.albedo_color = Color("#f4f2ea")
			white.emission_enabled = true
			white.emission = Color("#f4f2ea")
			white.emission_energy_multiplier = 0.45
			white.roughness = 1.0
			white.cull_mode = BaseMaterial3D.CULL_DISABLED
			ribbon.material_override = white
	if _args.has("dump"):
		for n in field.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			if mi.visible and mi.get_aabb().size.x > 40.0:
				print("MESH ", field.get_path_to(mi), " aabb ", mi.get_aabb().size, " pos ", mi.global_position)
	var umpires := field.get_node_or_null("Umpires") as Node3D
	if umpires != null:
		umpires.visible = false
		umpires.process_mode = Node.PROCESS_MODE_DISABLED
	_camera = Camera3D.new()
	_camera.current = true
	_camera.near = 0.1
	_camera.far = 1500.0
	_camera.fov = float(_args.get("fov", "40"))
	root.add_child(_camera)
	await get_tree().process_frame
	await get_tree().process_frame

	# Start in the half of the ground where the south fence is the backdrop:
	# the run goes +x along z = RUN_Z, the lens sits nearer the middle.
	var run_z := float(_args.get("run_z", "62"))
	var start := Vector3(float(_args.get("run_x", "-12")), 0.0, run_z)
	_carrier = _spawn(root, Tuning.Team.HOME, start + Vector3(0.0, 0.0, CARRIER_Z))
	var ball: Ball = BallScene.instantiate()
	root.add_child(ball)
	ball.global_position = start + Vector3(0.0, 1.0, 0.0)
	for m: Vector3 in MATES:
		_spawn(root, Tuning.Team.HOME, start + m)
	_spawn(root, Tuning.Team.AWAY, start + CHASER, 1.0)
	await get_tree().physics_frame
	_carrier.give_possession(ball)
	_t0 = int(Engine.get_physics_frames())

	var cam_off := Vector3(-1.2, 1.25, -8.0)
	if _args.has("cam"):
		var c := String(_args.cam).split(",")
		cam_off = Vector3(float(c[0]), float(c[1]), float(c[2]))
	var look_y := float(_args.get("look_y", "1.0"))
	var from_f := int(float(_args.get("from", "1.4")) * 60.0)
	var to_f := int(float(_args.get("to", "3.2")) * 60.0)
	var every := int(_args.get("every", "6"))
	# Camera is placed in the render step and the image grabbed by the draw right after it, so no physics
	# tick can move the carrier between the two (an earlier version set it on the physics tick and the
	# group drifted out of frame). Run with --fixed-fps 60 for one tick per rendered frame.
	var next_cap := from_f
	while int(Engine.get_physics_frames()) - _t0 <= to_f:
		await get_tree().process_frame
		var cp := _carrier.global_position
		_camera.global_position = Vector3(cp.x + cam_off.x, cam_off.y, run_z + cam_off.z)
		_camera.look_at(Vector3(cp.x + cam_off.x, look_y, run_z + 20.0), Vector3.UP)
		var tick := int(Engine.get_physics_frames()) - _t0
		if tick >= next_cap:
			next_cap = tick + every
			await RenderingServer.frame_post_draw
			var img := _view.get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			var path := out.path_join("run_with_ball_%03d.png" % tick)
			img.save_png(path)
			print("SAVED ", path, "  carrier speed %.1f" % Vector2(_carrier.velocity.x, _carrier.velocity.z).length())
	get_tree().quit()


## The cover's kits: royal blue guernsey with a gold sash/bands against white with black shorts and a
## red accent. Set on the rig before it is built, so nothing is saved to the profile.
func _spawn(root: Node, team: int, pos: Vector3, pace := 1.0) -> PlayerController:
	var p: PlayerController = PlayerScene.instantiate()
	p.team = team
	var rig := p.get_node("Rig") as HumanoidRig
	rig.away_kit = team == Tuning.Team.AWAY
	if String(_args.get("kit", "default")) == "default":
		if team == Tuning.Team.AWAY:
			rig.kit_torso = Color("#f2efe8")
			rig.kit_shorts = Color("#17171b")
			rig.kit_socks = Color("#f2efe8")
			rig.kit_boot = Color("#f4f4f4")
			rig.kit_accent = Color("#c8202a")
		else:
			rig.kit_torso = Color("#1d3a9e")
			rig.kit_shorts = Color("#15227a")
			rig.kit_socks = Color("#1d3a9e")
			rig.kit_boot = Color("#f4f4f4")
			rig.kit_accent = Color("#e9a825")
	root.add_child(p)
	var brain := RunBrain.new()
	brain.pace = pace
	p.set_brain(brain)
	p.global_position = pos
	p.face_toward(pos + Vector3.RIGHT)
	return p
