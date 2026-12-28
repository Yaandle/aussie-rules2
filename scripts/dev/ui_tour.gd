extends Control

## Dev-only (not on any menu): a windowed tour for a visual audit. Opens every
## screen under scenes/ui one at a time and writes the game window to a PNG
## (the viewport's own texture, nothing else on the desktop), then, with
## --match=N, plays an all-AI Full Game (--flow=0|1 sets the AI off-ball flow,
## --matchups=0|1 its matchups, --seed=N the random seed, --top=1 a camera straight above the ball, 113 m wide, to
## read the teams' shapes instead of the broadcast view) and writes N stills of it, one every
## --every seconds. Headless has no renderer to read back, so run it WINDOWED:
##
##   godot --path . res://scenes/dev/ui_tour.tscn -- --out=C:/tmp/tour
##   godot --path . res://scenes/dev/ui_tour.tscn --resolution 1280x720 -- --out=C:/tmp/tour --match=6 --every=15
##   godot --path . res://scenes/dev/ui_tour.tscn -- --out=C:/tmp/tour --only=main_menu,settings_screen
##   godot --path . res://scenes/dev/ui_tour.tscn -- --out=C:/tmp/tour --only=settings_screen --press=ui_down:10
##
## --career=new|mid|season_promoted|season_stay|country9|retired builds that Career
## state in memory first (scripts/dev/career_fixtures.gd), so the Career screens
## can be shot in every state without the real save: nothing is written.
##
## --moments=1 puts one made-up Highlights moment on record, so the full-time screens show
## the WATCH HIGHLIGHTS button they only offer after a match that produced some.
##
## --press=action:count[,action:count] sends those input actions to every screen
## it shows before the picture (down ten rows to see the bottom of a long list).
## Never press ui_accept on a screen that saves or leaves when it is accepted.
##
## The project stretches a 1280x720 canvas to the window (canvas_items), so the
## layout a screen has at that size is the layout it has everywhere; 1600x900 is
## the project's window default. A screen is shown as it opens, with whatever
## its autoloads hold (a Career screen with no season started shows its empty
## state). Nothing is saved: the screens that write settings are not touched,
## only looked at. A screen that changes scene on its own in _ready ends the
## tour; name the others with --only.

const SCREEN_DIR := "res://scenes/ui/"
## Pieces of other screens, not screens.
const SKIP := ["character_backdrop", "menu_backdrop", "debug_hud", "scoreboard"]
const FULL_GAME := "res://scenes/modes/full_game.tscn"

var _out := ""
var _only: Array = []
var _press: Array = []
var _match_stills := 0
var _top := false
var _every := 15.0


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"out": _out = kv[1]
			"only": _only = Array(kv[1].split(","))
			"press": _press = Array(kv[1].split(","))
			"match": _match_stills = int(kv[1])
			"every": _every = float(kv[1])
			"flow": AIBrain.offball_flow = kv[1] != "0"
			"matchups": AIBrain.flow_matchups = kv[1] != "0"
			"top": _top = kv[1] != "0"
			"seed": seed(int(kv[1]))
			"moments":
				if kv[1] != "0":
					Highlights.moments.append({"type": "goal", "keep": true})
			"career":
				# A known Career state (CareerFixtures.SCENARIOS), built in memory:
				# the real save is never read back or written.
				if not CareerFixtures.apply(kv[1]):
					push_error("ui_tour: unknown --career=%s (try %s)" % [
						kv[1], ", ".join(CareerFixtures.SCENARIOS)])
	if _out == "":
		push_error("ui_tour: pass --out=<directory>")
		get_tree().quit(1)
		return
	DirAccess.make_dir_recursive_absolute(_out)
	_tour.call_deferred()


func _tour() -> void:
	await get_tree().process_frame
	# A screen that sends the player elsewhere (change_scene_to_file in _ready:
	# the Career screens do it when no season is under way) frees the CURRENT
	# scene, which would be this tour. With no current scene the screen it
	# loads is simply added beside the tour, and _shoot_screen frees it.
	get_tree().current_scene = null
	var names: Array[String] = []
	for f in DirAccess.get_files_at(SCREEN_DIR):
		if f.ends_with(".tscn"):
			var n := f.get_basename()
			if not SKIP.has(n) and (_only.is_empty() or _only.has(n)):
				names.append(n)
	names.sort()
	for n in names:
		await _shoot_screen(n)
	if _match_stills > 0:
		await _match()
	print("ui_tour: done, %d screens" % names.size())
	get_tree().quit()


func _shoot_screen(screen_name: String) -> void:
	var scene := load(SCREEN_DIR + screen_name + ".tscn") as PackedScene
	if scene == null:
		push_error("ui_tour: cannot load %s" % screen_name)
		return
	var inst := scene.instantiate()
	add_child(inst)
	# Menus build part of themselves in _ready and settle over a few frames.
	for _i in 6:
		await get_tree().process_frame
	# A screen that leaves through SceneWipe (the Career screens with no
	# season to show) has a black panel sweeping across; wait for it to be
	# done, or the next screen's picture has the end of this one's wipe on it.
	var waited := 0
	while waited < 120 and SceneWipe._tween != null and SceneWipe._tween.is_valid() \
			and SceneWipe._tween.is_running():
		await get_tree().process_frame
		waited += 1
	for _i in 3:
		await get_tree().process_frame
	for entry: String in _press:
		var parts := entry.split(":")
		for _n in (int(parts[1]) if parts.size() > 1 else 1):
			for pressed in [true, false]:
				var event := InputEventAction.new()
				event.action = StringName(parts[0])
				event.pressed = pressed
				Input.parse_input_event(event)
				await get_tree().process_frame
		for _i in 8:
			await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var elsewhere := get_tree().current_scene
	if elsewhere != null:
		print("ui_tour: %s changed the scene to %s on its own; that is what is on screen" % [
			screen_name, elsewhere.scene_file_path])
		_save(screen_name + "__redirect")
		elsewhere.queue_free()
		get_tree().current_scene = null
	else:
		_save(screen_name)
	inst.queue_free()
	await get_tree().process_frame


func _match() -> void:
	HighlightPrefs.transient = true
	GameState.career_active = false
	Settings.player_control_mode = Settings.PlayerControlMode.SINGLE_PLAYER
	var game := (load(FULL_GAME) as PackedScene).instantiate()
	add_child(game)
	var human := ControlMode.controlled_player(Tuning.Team.HOME)
	if human != null:
		var slot: int = (game.get("_home_players") as Array).find(human)
		human.set_brain(game.call("_configure_ai_brain", AIBrain.new(), Tuning.Team.HOME, 1.0,
			game.call("_kickoff_slot", slot, 1.0, Tuning.Team.HOME)))
		ControlMode.set_controlled_player(Tuning.Team.HOME, null)
	var top_cam: Camera3D = null
	if _top:
		top_cam = Camera3D.new()
		top_cam.fov = 60.0
		top_cam.far = 300.0
		add_child(top_cam)
	var ball := game.get("_ball") as Node3D
	for i in _match_stills:
		var t := 0.0
		while t < _every:
			await get_tree().physics_frame
			t += get_physics_process_delta_time()
		if top_cam != null and ball != null:
			var c := ball.global_position
			top_cam.make_current()
			top_cam.look_at_from_position(Vector3(c.x, 55.0, c.z), Vector3(c.x, 0.0, c.z), Vector3(0.0, 0.0, -1.0))
		await RenderingServer.frame_post_draw
		_save("match_%02d" % i)


func _save(shot_name: String) -> void:
	var path := _out.path_join(shot_name + ".png")
	var err := get_viewport().get_texture().get_image().save_png(path)
	print("ui_tour: %s%s" % [path, "" if err == OK else " FAILED %d" % err])
