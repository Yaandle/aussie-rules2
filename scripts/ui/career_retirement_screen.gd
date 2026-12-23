class_name CareerRetirementScreen
extends Node

## The end of a Career: reached from the Season Summary's RETIRE (and from the
## main menu's CAREER card while the saved career is retired). Congratulates
## the player and looks back over the whole career, over b-roll.
##
## The b-roll is the Edit Player screen's backdrop (CharacterBackdrop: the
## player standing idle on the turf) cut like a montage instead of held on
## one framing. The grounds are the ones the career visited, in order (the
## park oval for Juniors, the bush oval for Representative, the regional oval
## from the Academy up — CareerSeason.LEAGUES), so a career that climbed the
## whole pathway replays it; one that stayed put gets the same ground from
## different angles. Each shot is a slow camera move (SHOT_KINDS) for
## SHOT_SECONDS, then a dip to black, where the ground is swapped and the next
## move starts; the reel loops. The camera is aimed a little to the LEFT of the
## player so they sit in the right third of the frame, clear of the card
## column (the same job subject_screen_x does for the fixed Edit framing).
## Ground, light and fog are the backdrop's own dress, as on the Edit screen.
##
## Left column, in CareerTheme over a dark fade (so the text reads on a
## bright pitch): CONGRATULATIONS, the career in numbers (CareerProfile.
## career_summary()), the seasons one by one, then START A NEW CAREER, MAIN
## MENU and a locked WANT TO START COACHING?: a placeholder for the coaching
## mode planned next (a team-management and tactics dashboard), pressing it
## only says so.
##
## Only a retired career has anything to show; any other state goes back to
## the Dashboard (or the menu with no career at all).

const MARGIN_X := SoftBrutalist.SPACE_6
const MARGIN_Y := SoftBrutalist.SPACE_4
const COLUMN_WIDTH := 640.0
## How much of the screen the dark fade behind the text covers, left to right.
const SCRIM_WIDTH_SHARE := 0.62
const BUTTON_HEIGHT := 50.0
const HISTORY_STEP := 44
const HISTORY_MIN_HEIGHT := 56.0

const SHOT_SECONDS := 7.5
const DIP_IN := 0.7
const DIP_OUT := 0.5
## Where the player sits across the frame (0 left edge, 1 right edge).
const SUBJECT_SCREEN_X := 0.8
const CHEST_HEIGHT := 1.15
## Camera moves, cycled through the whole reel: azimuth (degrees round the
## player, 0 straight in front), distance (m) and height (m), start to end.
const SHOT_KINDS := [
	{"name": "orbit", "azimuth": [-42.0, 12.0], "distance": [3.7, 3.4], "height": [0.8, 1.15]},
	{"name": "push", "azimuth": [-14.0, -3.0], "distance": [5.0, 3.1], "height": [1.0, 1.2]},
	{"name": "crane", "azimuth": [-10.0, 6.0], "distance": [3.2, 5.4], "height": [0.3, 2.0]},
	{"name": "wide", "azimuth": [-24.0, -12.0], "distance": [11.0, 9.0], "height": [1.7, 2.6]},
]

const DASHBOARD_SCENE := "res://scenes/ui/career_dashboard_screen.tscn"
const MENU_SCENE := "res://scenes/ui/main_menu.tscn"
const CREATE_SCENE := "res://scenes/ui/career_character_screen.tscn"

@onready var _backdrop: CharacterBackdrop = $CharacterBackdrop

var _busy := false
var _summary := {}
var _dip: ColorRect
var _playlist: Array[Dictionary] = []
var _shot_index := 0
var _shot: Dictionary = {}
var _shot_time := 0.0
var _start_button: Control
var _menu_button: Control
var _coaching_button: Control
var _history_scroll: ScrollContainer
var _coaching_note: Label
var _note_tween: Tween


func _ready() -> void:
	if not CareerProfile.retired:
		SceneWipe.change_scene.call_deferred(DASHBOARD_SCENE if CareerProfile.has_career()
			else MENU_SCENE)
		return
	_summary = CareerProfile.career_summary()
	_backdrop.set_model(CareerProfile.model_id)
	_backdrop.set_kit_colors(_hex(CareerProfile.skin_color), _hex(CareerProfile.jersey_color),
		_hex(CareerProfile.shorts_color), _hex(CareerProfile.boot_color),
		_hex(CareerProfile.socks_color))
	_backdrop.set_ring_visible(false)
	_build_reel()
	_build_ui()
	_next_shot()


func _process(delta: float) -> void:
	if _shot.is_empty():
		return
	_shot_time += delta
	_aim_camera(clampf(_shot_time / SHOT_SECONDS, 0.0, 1.0))


func _unhandled_input(event: InputEvent) -> void:
	if _busy or _shot.is_empty():
		return
	if event.is_action_pressed(&"pause") or event.is_action_pressed(&"decline"):
		_go(MENU_SCENE)
	elif (event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"confirm")) \
			and get_viewport().gui_get_focus_owner() == null:
		_go(CREATE_SCENE)


func _go(scene: String) -> void:
	if _busy:
		return
	_busy = true
	SceneWipe.change_scene(scene)


static func _hex(hex: String) -> Color:
	return Color(hex) if not hex.is_empty() else Color(0.0, 0.0, 0.0, 0.0)


# ── The reel ─────────────────────────────────────────────────────────

## The playlist: two shots on each ground the career visited, in order of
## league; a career on a single ground gets four, so the reel is never one
## framing. Backdrop ground numbers are field style + 1 (0 is the generated
## field).
func _build_reel() -> void:
	var grounds: Array[int] = []
	for league: int in _summary.get("leagues", []):
		var ground := CareerSeason.LEAGUES[league]["field"] as int + 1
		if not ground in grounds:
			grounds.append(ground)
	if grounds.is_empty():
		grounds.append(CareerProfile.field_style() + 1)
	var shots_per_ground := 4 if grounds.size() == 1 else 2
	var kind_index := 0
	for ground in grounds:
		for _i in shots_per_ground:
			var kind: Dictionary = SHOT_KINDS[kind_index % SHOT_KINDS.size()]
			kind_index += 1
			_playlist.append({"ground": ground, "kind": kind})


## Cuts to the next shot under a dip to black: swap the ground while it is
## dark, then fade up, hold, and fade out into the next call.
func _next_shot() -> void:
	_shot = _playlist[_shot_index % _playlist.size()]
	_shot_index += 1
	_dip.color.a = 1.0
	_backdrop.redress(int(_shot["ground"]))
	_shot_time = 0.0
	_aim_camera(0.0)
	var tween := create_tween()
	tween.tween_property(_dip, "color:a", 0.0, DIP_IN)
	tween.tween_interval(maxf(SHOT_SECONDS - DIP_IN - DIP_OUT, 0.1))
	tween.tween_property(_dip, "color:a", 1.0, DIP_OUT)
	tween.tween_callback(_next_shot)


## The camera at `progress` (0 to 1) through the current shot: eased between
## the kind's start and end, on a circle round the player, aimed a little to
## the left of their chest so they stand in the right third of the frame.
func _aim_camera(progress: float) -> void:
	var kind: Dictionary = _shot["kind"]
	var u := smoothstep(0.0, 1.0, progress)
	var azimuth := deg_to_rad(lerpf(kind["azimuth"][0], kind["azimuth"][1], u))
	var distance := lerpf(kind["distance"][0], kind["distance"][1], u)
	var height := lerpf(kind["height"][0], kind["height"][1], u)
	var chest := CharacterBackdrop.STAND_ON + Vector3(0.0, CHEST_HEIGHT, 0.0)
	var position := CharacterBackdrop.STAND_ON + Vector3(
		sin(azimuth) * distance, height, cos(azimuth) * distance)
	var camera := _backdrop.camera()
	var forward := (chest - position).normalized()
	var right := forward.cross(Vector3.UP).normalized()
	var view := get_viewport().get_visible_rect().size
	var half_width := tan(deg_to_rad(camera.fov) * 0.5) * (view.x / maxf(view.y, 1.0)) \
		* chest.distance_to(position)
	var aim := chest - right * ((SUBJECT_SCREEN_X * 2.0 - 1.0) * half_width)
	camera.look_at_from_position(position, aim, Vector3.UP)


# ── Screen ───────────────────────────────────────────────────────────

func _build_ui() -> void:
	# Under the UI layer, over the 3D: the dip between shots.
	var dip_layer := CanvasLayer.new()
	dip_layer.layer = -1
	add_child(dip_layer)
	_dip = ColorRect.new()
	_dip.color = Color(0.0, 0.0, 0.0, 1.0)
	_dip.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dip_layer.add_child(_dip)

	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(_build_scrim())

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right"]:
		margin.add_theme_constant_override(StringName("margin_" + side), int(MARGIN_X))
	for side in ["top", "bottom"]:
		margin.add_theme_constant_override(StringName("margin_" + side), int(MARGIN_Y))
	layer.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 12)
	column.custom_minimum_size.x = COLUMN_WIDTH
	column.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(column)

	column.add_child(CareerTheme.label("CAREER COMPLETE", SoftBrutalist.SIZE_LABEL,
		CareerTheme.TEXT_MUTED, SoftBrutalist.WEIGHT_BOLD, 2))
	var title := CareerTheme.label("Congratulations, %s" % _summary["name"], SoftBrutalist.SIZE_DISPLAY,
		CareerTheme.TEXT, SoftBrutalist.WEIGHT_HEAVY)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.custom_minimum_size.x = COLUMN_WIDTH
	column.add_child(title)
	var story := CareerTheme.label(_story_text(), SoftBrutalist.SIZE_BODY, CareerTheme.TEXT_MUTED)
	story.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	story.custom_minimum_size.x = COLUMN_WIDTH
	column.add_child(story)

	column.add_child(_build_card())

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override(&"separation", 12)
	buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(buttons)
	var half := (COLUMN_WIDTH - 12.0) * 0.5
	_start_button = CareerButton.build("START A NEW CAREER", &"figure", _go.bind(CREATE_SCENE),
		Vector2(half, BUTTON_HEIGHT), CareerButton.Kind.GREEN)
	buttons.add_child(_start_button)
	_menu_button = CareerButton.build("MAIN MENU", &"arrow_left", _go.bind(MENU_SCENE),
		Vector2(half, BUTTON_HEIGHT))
	buttons.add_child(_menu_button)

	_coaching_button = CareerButton.build("Want to start coaching?", &"clipboard", _coaching_pressed,
		Vector2(COLUMN_WIDTH, BUTTON_HEIGHT - 6.0), CareerButton.Kind.LOCKED)
	_coaching_note = CareerTheme.label("COMING SOON", SoftBrutalist.SIZE_CAPTION,
		Color(CareerTheme.PANEL_TEXT, 0.62), SoftBrutalist.WEIGHT_BOLD, 2)
	(_coaching_button.get_child(0) as Control).add_child(_coaching_note)
	column.add_child(_coaching_button)

	var hints := DeviceHintBar.new()
	hints.label_colour = CareerTheme.TEXT_MUTED
	column.add_child(hints)
	hints.set_hint_sets({
		InputManager.Device.KEYBOARD: [
			{"keys": "Arrows", "label": "Select"},
			{"keys": "Enter", "label": "Confirm"},
			{"keys": "Esc", "label": "Main menu"},
		],
		InputManager.Device.GAMEPAD: [
			{"keys": "D-Pad", "label": "Select"},
			{"keys": "A", "label": "Confirm"},
			{"keys": "B", "label": "Main menu"},
		],
	})

	_wire_focus()
	_start_button.grab_focus.call_deferred()


## A dark fade from the left edge, so the text reads whatever ground is behind.
func _build_scrim() -> Control:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.7, 1.0])
	gradient.colors = PackedColorArray([
		Color(CareerTheme.BACKGROUND, 0.94), Color(CareerTheme.BACKGROUND, 0.72),
		Color(CareerTheme.BACKGROUND, 0.0)])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill_from = Vector2(0.0, 0.0)
	texture.fill_to = Vector2(1.0, 0.0)
	texture.width = 256
	texture.height = 4
	var rect := TextureRect.new()
	rect.texture = texture
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	rect.anchor_right = SCRIM_WIDTH_SHARE
	rect.offset_right = 0.0
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect


## What the career amounted to, in words: the pathway climbed and the
## first-place finishes.
func _story_text() -> String:
	var seasons := int(_summary["seasons"])
	var text := "%d season%s, %d game%s and %d club%s." % [seasons, "" if seasons == 1 else "s",
		_summary["games"], "" if int(_summary["games"]) == 1 else "s", _summary["clubs"].size(),
		"" if _summary["clubs"].size() == 1 else "s"]
	if int(_summary["top_league"]) > 0:
		text += " You climbed all the way to %s." % _summary["top_league_name"]
	else:
		text += " You played it all in %s." % _summary["top_league_name"]
	var titles := int(_summary["titles"])
	if titles > 0:
		text += " %d time%s on top of the ladder." % [titles, "" if titles == 1 else "s"]
	return text


## The career figures and the seasons, on one tan card.
func _build_card() -> Control:
	var card := PanelContainer.new()
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override(&"panel", CareerTheme.panel_style())
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var inner := MarginContainer.new()
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		inner.add_theme_constant_override(StringName("margin_" + side), 18)
	card.add_child(inner)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 10)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(column)

	column.add_child(_figure_row([
		["SEASONS", "%d" % _summary["seasons"]],
		["GAMES", "%d" % _summary["games"]],
		["WIN – LOSS", "%d – %d" % [_summary["wins"], _summary["losses"]]],
		["TOP OF THE LADDER", "%d" % _summary["titles"]],
		["PROMOTIONS", "%d" % _summary["promotions"]],
	]))
	column.add_child(_figure_row([
		["DISPOSALS", "%d" % _summary["disposals"]],
		["MARKS", "%d" % _summary["marks"]],
		["TACKLES", "%d" % _summary["tackles"]],
		["GOALS", "%d" % _summary["goals"]],
		["BEST FINISH", CareerSeason.ordinal(int(_summary["best_place"]))
			if int(_summary["best_place"]) > 0 else "—"],
	]))
	column.add_child(CareerTable.rule(Color(CareerTheme.PANEL_TEXT, 0.25), 1.0))
	column.add_child(CareerTheme.label("SEASON BY SEASON", SoftBrutalist.SIZE_CAPTION,
		CareerTheme.PANEL_TEXT.lightened(0.3), SoftBrutalist.WEIGHT_BOLD, 1))
	column.add_child(_build_history())
	return card


## Big numbers over small captions, evenly spread.
func _figure_row(pairs: Array) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 18)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for pair: Array in pairs:
		var cell := VBoxContainer.new()
		cell.add_theme_constant_override(&"separation", 0)
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var value := SoftBrutalist.numeric_label(String(pair[1]), SoftBrutalist.SIZE_HEADING,
			CareerTheme.PANEL_TEXT)
		value.clip_text = true
		cell.add_child(value)
		cell.add_child(CareerTheme.label(String(pair[0]), SoftBrutalist.SIZE_CAPTION,
			CareerTheme.PANEL_TEXT.lightened(0.3), SoftBrutalist.WEIGHT_BOLD, 1))
		row.add_child(cell)
	return row


## One line a season, oldest first, in a scroll area that takes the card's spare
## height (a long career scrolls instead of pushing the buttons off screen).
func _build_history() -> Control:
	_history_scroll = ScrollContainer.new()
	_history_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_history_scroll.custom_minimum_size.y = HISTORY_MIN_HEIGHT
	_history_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_history_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_history_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	_history_scroll.focus_mode = Control.FOCUS_ALL
	_history_scroll.add_theme_stylebox_override(&"focus",
		CareerTheme.panel_style(Color(0.0, 0.0, 0.0, 0.0), CareerTheme.POSITIVE, 2))
	_history_scroll.gui_input.connect(_on_history_input)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override(&"separation", 3)
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_history_scroll.add_child(rows)
	for entry: Dictionary in CareerProfile.season_history:
		var text := "Season %d  ·  %s  ·  %s  ·  %s  ·  W%d L%d" % [entry["season"],
			entry["league"], entry.get("team", ""), CareerSeason.ordinal(int(entry["position"])),
			entry["won"], entry["lost"]]
		if bool(entry.get("moved_up", false)):
			text += "  ·  moved up"
		var label := CareerTheme.label(text, SoftBrutalist.SIZE_BODY, CareerTheme.PANEL_TEXT)
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size.x = 10.0
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rows.add_child(label)
	return _history_scroll


## Up/down scroll the list while it has focus; once it has run out of list the
## press falls through to the focus neighbour (the buttons below).
func _on_history_input(event: InputEvent) -> void:
	var down := event.is_action_pressed(&"ui_down")
	var up := event.is_action_pressed(&"ui_up")
	if not (down or up):
		return
	var bar := _history_scroll.get_v_scroll_bar()
	var limit := maxi(0, int(bar.max_value - _history_scroll.size.y))
	if down and _history_scroll.scroll_vertical < limit:
		_history_scroll.scroll_vertical = mini(limit, _history_scroll.scroll_vertical + HISTORY_STEP)
		_history_scroll.accept_event()
	elif up and _history_scroll.scroll_vertical > 0:
		_history_scroll.scroll_vertical = maxi(0, _history_scroll.scroll_vertical - HISTORY_STEP)
		_history_scroll.accept_event()


## Seasons list, then START | MAIN MENU side by side, then the locked coaching
## button. Ends are pinned so a pad cannot wander off the column.
func _wire_focus() -> void:
	var here := _history_scroll
	here.focus_neighbor_left = here.get_path_to(here)
	here.focus_neighbor_right = here.get_path_to(here)
	here.focus_neighbor_top = here.get_path_to(here)
	here.focus_neighbor_bottom = here.get_path_to(_start_button)
	for pair: Array in [[_start_button, _menu_button], [_menu_button, _start_button]]:
		var button: Control = pair[0]
		var other: Control = pair[1]
		button.focus_neighbor_left = button.get_path_to(other)
		button.focus_neighbor_right = button.get_path_to(other)
		button.focus_neighbor_top = button.get_path_to(_history_scroll)
		button.focus_neighbor_bottom = button.get_path_to(_coaching_button)
	_coaching_button.focus_neighbor_left = _coaching_button.get_path_to(_coaching_button)
	_coaching_button.focus_neighbor_right = _coaching_button.get_path_to(_coaching_button)
	_coaching_button.focus_neighbor_bottom = _coaching_button.get_path_to(_coaching_button)
	_coaching_button.focus_neighbor_top = _coaching_button.get_path_to(_start_button)


## The locked button: says what it is for a few seconds, does nothing else.
func _coaching_pressed() -> void:
	_coaching_note.text = "COACHING IS COMING IN A FUTURE UPDATE"
	if _note_tween != null and _note_tween.is_valid():
		_note_tween.kill()
	_note_tween = create_tween()
	_note_tween.tween_interval(2.5)
	_note_tween.tween_callback(func() -> void: _coaching_note.text = "COMING SOON")
