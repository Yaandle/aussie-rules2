extends Node

## Dev-only: drives the real Career menus for screen-recorded b-roll. Run under
## Godot's movie writer, one clip-set per run (user arg `clip=`):
##
##   menu      the main menu, CAREER (loading screen), the Dashboard, View Roster,
##             View Stats (team, then league), View Fixture, Edit Player, Pregame
##   intro     just the first clip of `menu` (re-takes it on its own)
##   summary   a finished season: the Season Summary and its choices, RETIRE, then
##             the retirement reel
##   create    the main menu, CAREER with no player yet (loading screen), then
##             Create Your Player: name typed, the tabs, the rows, the look
##   state     the 8-club State league: Dashboard, Fixture, Pregame
##
##   Godot_console.exe --path . --write-movie <frames>/f.png --fixed-fps 30
##       --scene res://scenes/dev/career_broll.tscn -- clip=menu out=<folder>
##
## The whole thing runs on an in-memory career (CareerFixtures): `persist` is off,
## so nothing reaches the real save. It presses real input actions at the real
## screens, so what is recorded is what a player would see. Taps are slowed to a
## watchable pace. Menu music and the Pregame rows are never changed (a row change
## would save Settings), only moved between.
##
## Segments are named with _begin()/_end(); their start and end seconds in the
## video (30 fps) go to <out>/segments.json, which the cutting step reads. The
## node reparents itself to the window root so it survives the scene changes.

const FPS := 30.0
const MENU_SCENE := "res://scenes/ui/main_menu.tscn"
const SCENE_DIR := "res://scenes/ui/"
## The name the footage shows (a fixture's default is a scratch name).
const PLAYER_NAME := "Riley Hart"

var _clip := "menu"
var _out := ""
var _segments: Array[Dictionary] = []
var _open := {}


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.split("=", true, 1)
		if kv.size() == 2:
			match kv[0]:
				"clip": _clip = kv[1]
				"out": _out = kv[1]
	var scenario := ""
	match _clip:
		"menu", "intro": scenario = "mid"
		"summary": scenario = "pathway_summary"
		"state": scenario = "state_mid"
		"create": scenario = ""
	if scenario != "":
		CareerFixtures.player_name = PLAYER_NAME
		CareerFixtures.apply(scenario)
	else:
		# No player yet: the main menu's CAREER card goes to Create Your Player.
		# In memory only; `persist` is off, so the real save is never touched.
		CareerProfile.persist = false
		CareerProfile.player_name = ""
	_start.call_deferred()


var _cleaned_scene: Node


## Every new screen is cleaned the frame it appears, so the first frames of a
## wipe-in never show a dev-only hint bar.
func _process(_delta: float) -> void:
	var scene := get_tree().current_scene
	if scene != null and scene != _cleaned_scene:
		_cleaned_scene = scene
		_clean_screen()


func _start() -> void:
	# Out of the scene being replaced, so the first change_scene doesn't free us.
	var root := get_tree().root
	get_parent().remove_child(self)
	root.add_child(self)
	get_tree().current_scene = null
	var first := MENU_SCENE
	match _clip:
		"summary", "state": first = SCENE_DIR + "career_dashboard_screen.tscn"
	get_tree().change_scene_to_file(first)
	await _until_scene(first.get_file(), 20.0)
	match _clip:
		"menu": await _clip_menu()
		"intro": await _clip_intro()
		"summary": await _clip_summary()
		"create": await _clip_create()
		"state": await _clip_state()
	_write_segments()
	get_tree().quit()


# ── Clips ────────────────────────────────────────────────────────────

func _clip_intro() -> void:
	await _wait(4.0)
	_begin("01_main_menu_to_career")
	await _menu_to_career()
	await _until_scene("career_dashboard_screen.tscn", 20.0)
	await _wait(3.5)
	_end()


func _clip_menu() -> void:
	await _clip_intro()

	# The Dashboard's own focus: Edit Player, the three buttons, then back.
	_begin("02_dashboard")
	await _wait(1.5)
	for step: StringName in [&"ui_down", &"ui_down", &"ui_right", &"ui_right", &"ui_left", &"ui_left"]:
		await _tap(step)
		await _wait(0.9)
	await _wait(1.0)
	_end()

	# View Roster (focus is on it, two lefts in).
	_begin("03_view_roster")
	await _tap(&"confirm")
	await _wait(2.0)
	for _i in 9:
		await _tap(&"ui_down")
		await _wait(0.45)
	await _wait(1.2)
	for _i in 9:
		await _tap(&"ui_up")
		await _wait(0.2)
	await _wait(1.0)
	_end()
	await _tap(&"decline")
	await _wait(1.0)

	# View Stats: team, then the new league scope.
	await _tap(&"ui_right")
	await _tap(&"confirm")
	await _until_scene("career_stats_screen.tscn", 10.0)
	_begin("04_view_stats")
	await _wait(2.5)
	for _i in 2:
		await _tap(&"ui_right")
		await _wait(1.0)
	await _tap(&"ui_down")      # MY TEAM -> LEAGUE
	await _wait(3.0)
	for _i in 3:
		await _tap(&"ui_right")
		await _wait(1.3)
	await _tap(&"ui_left")
	await _wait(1.6)
	await _tap(&"ui_up")        # back to MY TEAM
	await _wait(2.0)
	_end()
	await _tap(&"decline")
	await _until_scene("career_dashboard_screen.tscn", 10.0)
	await _wait(1.0)

	# View Fixture: the carousel, six rounds.
	for step: StringName in [&"ui_down", &"ui_down", &"ui_right", &"ui_right"]:
		await _tap(step)
		await _wait(0.4)
	await _tap(&"confirm")
	await _until_scene("career_fixture_screen.tscn", 10.0)
	_begin("05_view_fixture")
	await _wait(2.5)
	for _i in 3:
		await _tap(&"ui_right")
		await _wait(1.0)
	for _i in 2:
		await _tap(&"ui_left")
		await _wait(0.9)
	await _wait(1.5)
	_end()
	await _tap(&"decline")
	await _until_scene("career_dashboard_screen.tscn", 10.0)
	await _wait(1.0)

	# Edit Player: PLAYER, ATTRIBUTES, APPEARANCE.
	await _tap(&"ui_down")
	await _tap(&"confirm")
	await _until_scene("career_edit_player_screen.tscn", 10.0)
	_begin("06_edit_player")
	await _wait(3.0)
	for _i in 3:
		await _tap(&"ui_down")
		await _wait(0.8)
	await _tab()
	await _wait(2.2)
	for _i in 4:
		await _tap(&"ui_down")
		await _wait(0.7)
	await _tab()
	await _wait(2.4)       # the camera steps in for APPEARANCE
	await _tap(&"ui_down") # past MODEL
	for count in [2, 3, 2, 2]:
		for _i in count:
			await _tap(&"ui_right")
			await _wait(0.55)
		await _wait(0.5)
		await _tap(&"ui_down")
	await _wait(2.0)
	_end()
	await _tap(&"decline")     # APPEARANCE -> PLAYER
	await _wait(0.8)
	await _tap(&"decline")     # leave without saving
	await _until_scene("career_dashboard_screen.tscn", 10.0)
	await _wait(1.0)

	# Pregame: the match-up card and the match settings.
	await _tap(&"confirm")     # the NEXT GAME card
	await _until_scene("career_pregame_screen.tscn", 10.0)
	_begin("07_pregame")
	await _wait(4.0)
	for _i in 5:
		await _tap(&"ui_down")
		await _wait(1.2)
	await _wait(1.5)
	_end()


func _clip_summary() -> void:
	await _wait(3.0)
	await _tap(&"confirm")                      # the SEASON COMPLETE card
	await _until_scene("career_season_summary_screen.tscn", 10.0)
	_begin("08_season_summary")
	await _wait(4.0)
	await _tap(&"ui_up")                        # the first chip
	await _wait(1.8)
	await _tap(&"ui_right")                     # the second chip
	await _wait(1.8)
	await _tap(&"ui_down")                      # START SEASON
	await _wait(1.6)
	await _tap(&"ui_down")                      # RETIRE
	await _wait(1.6)
	await _tap(&"confirm")                      # RETIRE: the confirm
	await _wait(3.0)
	_end()
	await _tap(&"ui_right")                     # CANCEL -> RETIRE in the confirm
	await _wait(0.6)
	await _tap(&"confirm")
	await _until_scene("career_retirement_screen.tscn", 15.0)
	_begin("09_retirement")
	await _wait(47.0)                           # the reel: six shots over three grounds
	await _tap(&"ui_down")
	await _wait(1.5)
	await _tap(&"ui_down")
	await _wait(1.5)
	await _tap(&"confirm")                      # the locked coaching button
	await _wait(3.0)
	_end()


func _clip_create() -> void:
	await _wait(3.0)
	await _menu_to_career()
	await _until_scene("career_character_screen.tscn", 20.0)
	_begin("10_create_player")
	await _wait(2.5)
	await _tap(&"confirm")          # NAME: type it
	await _wait(0.5)
	await _type_text("Riley Hart")
	await _wait(0.6)
	await _key(KEY_ENTER)
	await _wait(1.0)
	await _tap(&"ui_down")          # POSITION
	await _wait(0.6)
	for _i in 3:
		await _tap(&"ui_right")
		await _wait(0.9)
	await _tap(&"ui_down")          # NUMBER
	for _i in 4:
		await _tap(&"ui_right")
		await _wait(0.5)
	await _tap(&"ui_down")          # KICKING FOOT
	await _tap(&"ui_right")
	await _wait(0.8)
	await _tap(&"ui_down")          # DIFFICULTY
	await _tap(&"ui_right")
	await _wait(1.0)
	await _tap(&"ui_right")
	await _wait(1.2)
	await _tab()
	await _wait(2.6)
	await _tap(&"ui_down")          # past MODEL
	for count in [3, 4, 2, 3]:
		for _i in count:
			await _tap(&"ui_right")
			await _wait(0.55)
		await _wait(0.5)
		await _tap(&"ui_down")
	await _wait(2.5)
	_end()


func _clip_state() -> void:
	await _wait(2.0)
	_begin("11_state_league_dashboard")
	await _wait(3.0)
	for step: StringName in [&"ui_down", &"ui_down", &"ui_right", &"ui_right"]:
		await _tap(step)
		await _wait(0.9)
	await _wait(1.0)
	_end()
	await _tap(&"confirm")                      # VIEW FIXTURE
	await _until_scene("career_fixture_screen.tscn", 10.0)
	_begin("12_state_league_fixture")
	await _wait(2.5)
	for _i in 3:
		await _tap(&"ui_right")
		await _wait(1.0)
	await _wait(1.5)
	_end()
	await _tap(&"decline")
	await _until_scene("career_dashboard_screen.tscn", 10.0)
	await _wait(1.0)
	await _tap(&"confirm")                      # the NEXT GAME card
	await _until_scene("career_pregame_screen.tscn", 10.0)
	_begin("13_state_league_pregame")
	await _wait(5.0)
	for _i in 3:
		await _tap(&"ui_down")
		await _wait(1.2)
	await _wait(1.5)
	_end()


# ── Helpers ──────────────────────────────────────────────────────────

## From the main menu: right to the CAREER card, a beat on it, Enter.
func _menu_to_career() -> void:
	var menu := get_tree().current_scene
	var guard := 0
	while not _on_career_card(menu) and guard < 10:
		await _tap(&"ui_right")
		await _wait(1.0)
		guard += 1
	await _wait(1.4)
	await _tap(&"ui_accept")


func _on_career_card(menu: Node) -> bool:
	var entries: Array = menu.get("_entries")
	var index: int = menu.get("_index")
	return entries != null and index >= 0 and index < entries.size() \
		and String(entries[index].image_key) == "menuscreen_career"


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


## Waits for the current scene to be `file` (a bare file name); gives up after
## `timeout` seconds, with a line in the log, and carries on.
func _until_scene(file: String, timeout: float) -> void:
	var waited := 0.0
	while waited < timeout:
		var current := get_tree().current_scene
		if current != null and current.scene_file_path.get_file() == file:
			# _ready's own building, then the wipe's far side.
			await _wait(1.0)
			_clean_screen()
			return
		await get_tree().process_frame
		waited += 1.0 / FPS
	push_warning("career_broll: never reached %s" % file)


## Footage shows the game as a player has it: the Dashboard's dev-key hints
## (F8/F9 in a debug build) are hidden.
func _clean_screen() -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	for bar: Node in scene.find_children("*", "DeviceHintBar", true, false):
		var sets: Dictionary = bar.get("_hint_sets")
		var dev := false
		for hints: Array in sets.values():
			for hint: Dictionary in hints:
				dev = dev or String(hint.get("label", "")).contains("(dev)")
		if dev:
			(bar as CanvasItem).visible = false


func _tap(action: StringName) -> void:
	for pressed in [true, false]:
		var event := InputEventAction.new()
		event.action = action
		event.pressed = pressed
		Input.parse_input_event(event)
		for _i in 3:
			await get_tree().process_frame


func _key(keycode: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = keycode
		event.physical_keycode = keycode
		event.pressed = pressed
		Input.parse_input_event(event)
		for _i in 3:
			await get_tree().process_frame


## Types into whatever has keyboard focus, a letter at a time.
func _type_text(text: String) -> void:
	for ch in text:
		for pressed in [true, false]:
			var event := InputEventKey.new()
			event.unicode = ch.unicode_at(0)
			event.keycode = OS.find_keycode_from_string(ch.to_upper()) as Key
			if ch == " ":
				event.keycode = KEY_SPACE
			event.physical_keycode = event.keycode
			event.pressed = pressed
			Input.parse_input_event(event)
			for _i in 2:
				await get_tree().process_frame
		await _wait(0.12)


## The Edit/Create screens read Tab as a raw key (their tab switch).
func _tab() -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_TAB
		event.physical_keycode = KEY_TAB
		event.pressed = pressed
		Input.parse_input_event(event)
		for _i in 3:
			await get_tree().process_frame


func _begin(segment: String) -> void:
	_open[segment] = float(Engine.get_frames_drawn()) / FPS


func _end() -> void:
	for segment: String in _open:
		_segments.append({"name": segment, "start": _open[segment],
			"end": float(Engine.get_frames_drawn()) / FPS})
	_open.clear()


func _write_segments() -> void:
	if _out.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(_out)
	var file := FileAccess.open(_out.path_join("segments.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(_segments, "\t"))
	print("career_broll: %d segments" % _segments.size())
	for s in _segments:
		print("  %s  %.1f - %.1f" % [s["name"], s["start"], s["end"]])
