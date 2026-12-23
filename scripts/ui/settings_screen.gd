class_name SettingsScreen
extends CanvasLayer

## Settings screen (design brief).
##
## MASTER VOLUME is now real — AudioManager reads Settings.master_volume
## directly on every playback, so this row is live the instant it moves,
## same as every other cycling row below it. SCREEN SHAKE stays an inert
## placeholder: nothing in the project reads a screen-shake setting yet,
## and inventing a value nothing consumes would just be decoration.
## FULL GAME CAMERA and MOUSE KICK BUTTONS are real for the same reason
## MASTER VOLUME now is: they read from and write to the Settings
## autoload, which persists them to user://settings.cfg and applies each
## one live the moment it changes (see settings.gd) — so, unlike the row
## above them, these survive closing and reopening this screen, and even
## take effect immediately if changed while a match is already running.
## CONTROL SCHEME was the last inert row of its kind — it's gone, replaced
## by a real REMAP CONTROLS action row (not a cycling value, see
## _row_count()/_activate() below) that opens RemapScreen.
## SCOREBOARD and UMPIRE BANNER (playtest 2026-10-30) are two of the HUD
## options in Settings.HUD_OPTIONS, surfaced here as plain rows; the rest
## of them, and these two again, live on the HUD STYLE action row's screen
## (hud_style_screen.gd). Action rows are ACTION_ROWS, after the cycling
## rows. Rows went from 56 to 48 px to fit the three new ones in 720.

const CARD_WIDTH := 560.0
const ROW_HEIGHT := 48.0
## The card never grows past this (720 px screen): longer lists scroll.
const MAX_CARD_HEIGHT := 690.0
const ROW_GAP := 10.0
## A row's text sits this far down from its top edge.
const ROW_TEXT_TOP := 12.0

## Trailing rows that open a screen instead of cycling a value.
const ACTION_ROWS := [
	{"title": "HUD STYLE", "scene": "res://scenes/ui/hud_style_screen.tscn"},
	{"title": "REMAP CONTROLS", "scene": "res://scenes/ui/remap_screen.tscn"},
]

const PREVIEW_WIDTH := 320.0
const PREVIEW_HEIGHT := 310.0
const PREVIEW_OFFSET := 80.0
const PREVIEW_GAP := -10.0
const PREVIEW_DURATION := 0.28

class Row:
	var title: String
	var options: Array[String]
	var index: int

	var on_change: Callable

	func _init(
		p_title: String,
		p_options: Array[String],
		p_index := 0,
		p_on_change := Callable()
	) -> void:
		title = p_title
		options = p_options
		index = p_index
		on_change = p_on_change

	func value() -> String:
		return options[index]

	func cycle(step: int) -> void:
		index = (index + step + options.size()) % options.size()

		if on_change.is_valid():
			on_change.call(index)


var _rows: Array[Row] = []
var _index := 0
## Rows scroll when the card would be taller than the screen (_apply_scroll).
var _scroll_y := 0.0
var _row_base_y: Array[float] = []
var _rows_top := 112.0
var _rows_bottom := 0.0
var _busy := false

var _row_panels: Array[Panel] = []
var _title_labels: Array[Label] = []
var _value_labels: Array[Label] = []
var _hints: DeviceHintBar

var _settings_content: Control
var _card_wrapper: Control
var _preview_wrapper: Control

var _preview_window: Control
var _preview_active := false
var _preview_tween: Tween

var _camera_panel_third_person: Panel
var _camera_panel_full_side: Panel

## The side panel's second use (2026-12-09, "define what each one means"):
## with AUTO SWITCH selected it spells out OFF / ASSISTED / FULL instead of
## showing the camera. Settings.AutoSwitch's own comment is the definition;
## these are the same words, shorter.
const AUTO_SWITCH_TEXT := [
	["OFF", "Control never moves by itself. Only your switch button does."],
	["ASSISTED", "Offence: control follows our ball carrier. Your own kick keeps you on the kicker until a teammate has the ball. Defence is by hand."],
	["FULL", "ASSISTED, and ahead of the ball: after any kick, to whoever is best placed to take or contest it; on defence, to whoever is nearest their carrier or the loose ball."],
]
var _preview_title: Label
var _auto_panel: Panel
var _auto_heads: Array[Label] = []
var _auto_row := -1


func _ready() -> void:
	_rows = [
		Row.new(
			"MASTER VOLUME",
			["MUTE", "25%", "50%", "75%", "100%"],
			_volume_index(Settings.master_volume),
			_set_master_volume
		),
		Row.new(
			"SCREEN SHAKE",
			["—", "OFF", "ON"]
		),
		Row.new(
			"FULL GAME CAMERA",
			["3RD PERSON", "FULL-SIDE"],
			Settings.full_game_camera_mode,
			_set_camera_mode
		),
		Row.new(
			"MOUSE KICK BUTTONS",
			["RIGHT AIM · LEFT KICK", "LEFT AIM · RIGHT KICK"],
			1 if Settings.mouse_kick_swapped else 0,
			_set_mouse_kick_swapped
		),
		# Appended last so the FULL GAME CAMERA row keeps index 2, which
		# _refresh() keys the camera preview off.
		Row.new(
			"FIELD",
			["FIELD 1 · PARK", "FIELD 2 · BUSH", "FIELD 3 · REGIONAL", "FIELD 4 · SMALL STADIUM"],
			Settings.field_style,
			_set_field_style
		),
		Row.new(
			"SCOREBOARD",
			["OFF", "ON"],
			Settings.hud_index(&"scoreboard"),
			func(index: int) -> void: Settings.set_hud(&"scoreboard", index)
		),
		Row.new(
			"UMPIRE BANNER",
			["OFF", "ON"],
			Settings.hud_index(&"umpire_banner"),
			func(index: int) -> void: Settings.set_hud(&"umpire_banner", index)
		),
		# Settings.AutoSwitch, in its order (full-team Full Game only).
		Row.new(
			"AUTO SWITCH",
			["OFF", "ASSISTED", "FULL"],
			Settings.auto_switch,
			func(index: int) -> void: Settings.auto_switch = index as Settings.AutoSwitch
		),
		# Display (Settings.apply_display): live the moment they change.
		Row.new(
			"DISPLAY",
			["WINDOWED", "FULLSCREEN"],
			Settings.display_mode,
			func(index: int) -> void: Settings.display_mode = index as Settings.DisplayMode
		),
		Row.new(
			"VSYNC",
			["OFF", "ON", "ADAPTIVE"],
			Settings.vsync_mode,
			func(index: int) -> void: Settings.vsync_mode = index as Settings.VSyncMode
		),
		Row.new(
			"GRAPHICS",
			["LOW", "MEDIUM", "HIGH"],
			Settings.graphics_quality,
			func(index: int) -> void: Settings.graphics_quality = index as Settings.GraphicsQuality
		),
	]

	for i in _rows.size():
		if _rows[i].title == "AUTO SWITCH":
			_auto_row = i

	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	root.add_child(SoftBrutalist.backdrop())

	# +56 below the rows (was +40): the hint bar sits 8px under the last row
	# and is ~32px tall, so 40 left it touching the card's bottom border.
	var card_height := minf(110.0 + _row_count() * (ROW_HEIGHT + ROW_GAP) + 56.0, MAX_CARD_HEIGHT)
	_rows_bottom = card_height - 56.0
	var card_size := Vector2(CARD_WIDTH, card_height)

	_card_wrapper = Control.new()
	_card_wrapper.custom_minimum_size = card_size
	_card_wrapper.position = Vector2(
		(1280.0 - CARD_WIDTH) / 2.0,
		(720.0 - card_height) / 2.0
	)
	_card_wrapper.size = card_size
	root.add_child(_card_wrapper)

	var card := RetroWindow.shell(_card_wrapper, card_size)

	# Keep the content stationary inside the card.
	# The card wrapper itself is animated so the entire window, including
	# its border and shadow, moves together.
	_settings_content = Control.new()
	_settings_content.set_anchors_preset(Control.PRESET_FULL_RECT)
	_settings_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(_settings_content)

	var title := SoftBrutalist.label(
		"SETTINGS",
		SoftBrutalist.SIZE_TITLE,
		RetroWindow.BORDER,
		SoftBrutalist.WEIGHT_HEAVY,
		SoftBrutalist.TRACK_TITLE
	)
	title.position = Vector2(32.0, 28.0)
	_settings_content.add_child(title)

	var top := 112.0

	for i in _rows.size():
		var row := _rows[i]

		var panel := Panel.new()
		panel.add_theme_stylebox_override(
			&"panel",
			RetroWindow.row_style(false)
		)
		panel.position = Vector2(32.0, top)
		panel.size = Vector2(CARD_WIDTH - 64.0, ROW_HEIGHT)
		_settings_content.add_child(panel)
		_row_panels.append(panel)
		_row_base_y.append(top)

		var title_label := SoftBrutalist.label(
			row.title,
			SoftBrutalist.SIZE_BODY,
			RetroWindow.BORDER,
			SoftBrutalist.WEIGHT_BOLD,
			SoftBrutalist.TRACK_LABEL
		)
		title_label.position = Vector2(20.0, ROW_TEXT_TOP)
		panel.add_child(title_label)
		_title_labels.append(title_label)

		var value_label := SoftBrutalist.label(
			row.value(),
			SoftBrutalist.SIZE_BODY,
			RetroWindow.ACCENT,
			SoftBrutalist.WEIGHT_BOLD,
			0
		)
		# Right edge pinned 20px in from the row's own edge (matching the
		# title's 20px on the left), growing leftward. The old fixed 160px
		# box grew rightward instead, so a long value ("LEFT AIM · RIGHT
		# KICK") printed past the row's padding toward the card border.
		value_label.anchor_left = 1.0
		value_label.anchor_right = 1.0
		value_label.offset_left = -300.0
		value_label.offset_right = -20.0
		value_label.offset_top = ROW_TEXT_TOP
		value_label.offset_bottom = ROW_TEXT_TOP + 24.0
		value_label.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		panel.add_child(value_label)
		_value_labels.append(value_label)

		top += ROW_HEIGHT + ROW_GAP

	for action: Dictionary in ACTION_ROWS:
		var action_panel := Panel.new()
		action_panel.add_theme_stylebox_override(
			&"panel",
			RetroWindow.row_style(false)
		)
		action_panel.position = Vector2(32.0, top)
		action_panel.size = Vector2(CARD_WIDTH - 64.0, ROW_HEIGHT)
		_settings_content.add_child(action_panel)
		_row_panels.append(action_panel)
		_row_base_y.append(top)

		var action_label := SoftBrutalist.label(
			String(action.title),
			SoftBrutalist.SIZE_BODY,
			RetroWindow.BORDER,
			SoftBrutalist.WEIGHT_BOLD,
			SoftBrutalist.TRACK_LABEL
		)
		action_label.position = Vector2(20.0, ROW_TEXT_TOP)
		action_panel.add_child(action_label)

		# "OPEN", not "ENTER": the row reads the same on a pad, where Enter
		# means nothing.
		var action_arrow := SoftBrutalist.label(
			"OPEN >",
			SoftBrutalist.SIZE_BODY,
			RetroWindow.ACCENT,
			SoftBrutalist.WEIGHT_BOLD,
			0
		)
		action_arrow.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		action_arrow.position = Vector2(-100.0, ROW_TEXT_TOP)
		action_arrow.size = Vector2(80.0, 24.0)
		action_arrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		action_panel.add_child(action_arrow)

		top += ROW_HEIGHT + ROW_GAP

	# DeviceHintBar, not a static caption (this screen's old line was one
	# combined-device string that never updated).
	_hints = DeviceHintBar.new()
	_hints.position = Vector2(32.0, minf(top + 8.0, card_height - 48.0))
	_settings_content.add_child(_hints)
	_hints.set_hint_sets({
		InputManager.Device.KEYBOARD: [
			{"keys": "↑ / ↓", "label": "Select"},
			{"keys": "← / →", "label": "Change"},
			{"keys": "Enter", "label": "Activate"},
			{"keys": "Esc", "label": "Back"},
		],
		InputManager.Device.GAMEPAD: [
			{"keys": "D-Pad ↕", "label": "Select"},
			{"keys": "D-Pad ↔", "label": "Change"},
			{"keys": "A", "label": "Activate"},
			{"keys": "B", "label": "Back"},
		],
	})

	_create_camera_preview(root, _card_wrapper, card_height)

	_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if _busy:
		return

	if event.is_action_pressed(&"pause") or event.is_action_pressed(&"ui_cancel") \
			or event.is_action_pressed(&"decline"):
		_back()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
		_move(-1)
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_move(1)
	elif event.is_action_pressed(&"move_forward") or event.is_action_pressed(&"ui_up"):
		_move(-1)
	elif event.is_action_pressed(&"move_back") or event.is_action_pressed(&"ui_down"):
		_move(1)
	# `confirm` as well as ui_accept (6AB): ui_accept alone never fired for
	# a pad's (A) here, so a controller couldn't open HUD STYLE or REMAP
	# CONTROLS. pause_screen.gd already reads both.
	elif (event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"confirm")) \
			and _index >= _rows.size():
		_activate()
	elif event.is_action_pressed(&"ui_left") and _index < _rows.size():
		_rows[_index].cycle(-1)
		_refresh()
	elif event.is_action_pressed(&"ui_right") and _index < _rows.size():
		_rows[_index].cycle(1)
		_refresh()


## Real cycling rows plus the trailing ACTION_ROWS.
func _row_count() -> int:
	return _rows.size() + ACTION_ROWS.size()


func _move(step: int) -> void:
	_index = (_index + step + _row_count()) % _row_count()
	_refresh()


func _activate() -> void:
	if _busy:
		return

	_busy = true
	Settings.save()
	SceneWipe.change_scene(String(ACTION_ROWS[_index - _rows.size()].scene))


func _back() -> void:
	if _busy:
		return

	_busy = true
	Settings.save()
	SceneWipe.change_scene("res://scenes/ui/main_menu.tscn")


const VOLUME_STEPS := [0.0, 0.25, 0.5, 0.75, 1.0]


func _volume_index(volume: float) -> int:
	var best := 0
	var best_diff := INF

	for i in VOLUME_STEPS.size():
		var diff := absf(VOLUME_STEPS[i] - volume)

		if diff < best_diff:
			best_diff = diff
			best = i

	return best


func _set_master_volume(index: int) -> void:
	Settings.master_volume = VOLUME_STEPS[index]


func _set_camera_mode(index: int) -> void:
	Settings.full_game_camera_mode = index as Settings.FullGameCameraMode


func _set_mouse_kick_swapped(index: int) -> void:
	Settings.mouse_kick_swapped = index == 1


## Takes effect from the next match/practice load (see Settings.field_style).
func _set_field_style(index: int) -> void:
	Settings.field_style = index as Settings.FieldStyle


func _create_camera_preview(
	root: Control,
	card_wrapper: Control,
	card_height: float
) -> void:
	_preview_wrapper = Control.new()
	_preview_wrapper.custom_minimum_size = Vector2(
		PREVIEW_WIDTH,
		PREVIEW_HEIGHT
	)

	var card_x := card_wrapper.position.x
	var card_y := card_wrapper.position.y

	# Move the preview left enough that its complete border and shadow
	# remain comfortably inside the 1280px-wide viewport.
	_preview_wrapper.position = Vector2(
		card_x + CARD_WIDTH + PREVIEW_GAP,
		card_y + (card_height - PREVIEW_HEIGHT) / 2.0
	)

	_preview_wrapper.size = Vector2(
		PREVIEW_WIDTH,
		PREVIEW_HEIGHT
	)
	_preview_wrapper.modulate.a = 0.0
	_preview_wrapper.scale = Vector2(0.96, 0.96)
	_preview_wrapper.pivot_offset = Vector2(
		PREVIEW_WIDTH / 2.0,
		PREVIEW_HEIGHT / 2.0
	)
	_preview_wrapper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview_wrapper.visible = false
	root.add_child(_preview_wrapper)

	_preview_window = RetroWindow.shell(
		_preview_wrapper,
		Vector2(PREVIEW_WIDTH, PREVIEW_HEIGHT)
	)

	var title := SoftBrutalist.label(
		"CAMERA PREVIEW",
		SoftBrutalist.SIZE_LABEL,
		RetroWindow.BORDER,
		SoftBrutalist.WEIGHT_HEAVY,
		SoftBrutalist.TRACK_TITLE
	)
	title.position = Vector2(20.0, 18.0)
	_preview_window.add_child(title)
	_preview_title = title

	var divider := ColorRect.new()
	divider.color = RetroWindow.BORDER
	divider.position = Vector2(20.0, 48.0)
	divider.size = Vector2(PREVIEW_WIDTH - 40.0, 1.0)
	_preview_window.add_child(divider)

	var panel_size := Vector2(PREVIEW_WIDTH - 32.0, 192.0)
	var panel_pos := Vector2(16.0, 52.0)

	_create_camera_panel(panel_pos, panel_size, "3RD PERSON", false)
	_create_camera_panel(panel_pos, panel_size, "FULL-SIDE", true)
	_create_auto_switch_panel(panel_pos, Vector2(PREVIEW_WIDTH - 32.0, PREVIEW_HEIGHT - 52.0 - 16.0))


## The AUTO SWITCH definitions, one block per mode, the current one in the
## accent colour (_sync_camera_preview).
func _create_auto_switch_panel(panel_position: Vector2, panel_size: Vector2) -> void:
	_auto_panel = Panel.new()
	_auto_panel.position = panel_position
	_auto_panel.size = panel_size
	_auto_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_auto_panel.add_theme_stylebox_override(&"panel", RetroWindow.row_style(false))
	_auto_panel.visible = false
	_preview_window.add_child(_auto_panel)

	var column := VBoxContainer.new()
	column.position = Vector2(12.0, 10.0)
	column.size = Vector2(panel_size.x - 24.0, panel_size.y - 20.0)
	column.add_theme_constant_override(&"separation", 4)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_auto_panel.add_child(column)

	for entry: Array in AUTO_SWITCH_TEXT:
		var head := SoftBrutalist.label(
			String(entry[0]),
			SoftBrutalist.SIZE_CAPTION,
			RetroWindow.BORDER,
			SoftBrutalist.WEIGHT_BOLD,
			SoftBrutalist.TRACK_LABEL
		)
		column.add_child(head)
		_auto_heads.append(head)
		var body := SoftBrutalist.label(
			String(entry[1]),
			SoftBrutalist.SIZE_CAPTION,
			RetroWindow.BORDER,
			SoftBrutalist.WEIGHT_REGULAR,
			0
		)
		body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.custom_minimum_size = Vector2(panel_size.x - 24.0, 0.0)
		column.add_child(body)
		var gap := Control.new()
		gap.custom_minimum_size = Vector2(0.0, 6.0)
		column.add_child(gap)


func _create_camera_panel(
	panel_position: Vector2,
	panel_size: Vector2,
	label_text: String,
	full_side: bool
) -> Panel:
	var panel := Panel.new()
	panel.position = panel_position
	panel.size = panel_size
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override(
		&"panel",
		RetroWindow.row_style(false)
	)
	_preview_window.add_child(panel)

	var label := SoftBrutalist.label(
		label_text,
		SoftBrutalist.SIZE_CAPTION,
		RetroWindow.ACCENT,
		SoftBrutalist.WEIGHT_BOLD,
		SoftBrutalist.TRACK_LABEL
	)
	label.position = Vector2(10.0, 8.0)
	label.size = Vector2(panel_size.x - 20.0, 20.0)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	panel.add_child(label)

	var field := _CameraPreviewField.new()
	field.full_side = full_side
	field.position = Vector2(10.0, 38.0)
	field.size = Vector2(panel_size.x - 20.0, panel_size.y - 50.0)
	field.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(field)

	# Store panel references for visibility toggling
	if full_side:
		_camera_panel_full_side = panel
	else:
		_camera_panel_third_person = panel

	return panel


func _set_preview_active(active: bool) -> void:
	if _preview_wrapper == null or _card_wrapper == null:
		return

	if _preview_active == active:
		return

	_preview_active = active

	if _preview_tween != null:
		_preview_tween.kill()

	_preview_tween = create_tween()
	_preview_tween.set_parallel(true)
	_preview_tween.set_trans(Tween.TRANS_QUAD)
	_preview_tween.set_ease(Tween.EASE_OUT)

	var card_base_x := (1280.0 - CARD_WIDTH) / 2.0
	var card_target_x := card_base_x - PREVIEW_OFFSET

	var preview_base_x := (
		card_base_x +
		CARD_WIDTH +
		PREVIEW_GAP
	)

	if active:
		# Move the complete settings card, not just its content.
		_preview_tween.tween_property(
			_card_wrapper,
			"position:x",
			card_target_x,
			PREVIEW_DURATION
		)

		_preview_wrapper.visible = true
		_preview_wrapper.position.x = preview_base_x + 20.0
		_preview_wrapper.modulate.a = 0.0
		_preview_wrapper.scale = Vector2(0.96, 0.96)

		_preview_tween.tween_property(
			_preview_wrapper,
			"position:x",
			preview_base_x,
			PREVIEW_DURATION
		)

		_preview_tween.tween_property(
			_preview_wrapper,
			"modulate:a",
			1.0,
			PREVIEW_DURATION
		)

		_preview_tween.tween_property(
			_preview_wrapper,
			"scale",
			Vector2.ONE,
			PREVIEW_DURATION
		)
	else:
		_preview_tween.tween_property(
			_card_wrapper,
			"position:x",
			card_base_x,
			PREVIEW_DURATION
		)

		_preview_tween.tween_property(
			_preview_wrapper,
			"position:x",
			preview_base_x + 20.0,
			PREVIEW_DURATION
		)

		_preview_tween.tween_property(
			_preview_wrapper,
			"modulate:a",
			0.0,
			PREVIEW_DURATION
		)

		_preview_tween.tween_property(
			_preview_wrapper,
			"scale",
			Vector2(0.96, 0.96),
			PREVIEW_DURATION
		)

		_preview_tween.chain().tween_callback(_hide_preview)


func _hide_preview() -> void:
	if not _preview_active and _preview_wrapper != null:
		_preview_wrapper.visible = false

		# Explicitly restore the absolute base position so repeated
		# enter/exit cycles can never accumulate offsets.
		_preview_wrapper.position.x = (
			(1280.0 - CARD_WIDTH) / 2.0 +
			CARD_WIDTH +
			PREVIEW_GAP
		)


func _refresh() -> void:
	for i in _row_panels.size():
		var selected := i == _index

		_row_panels[i].add_theme_stylebox_override(
			&"panel",
			RetroWindow.row_style(selected)
		)

		if i < _rows.size():
			_value_labels[i].text = _rows[i].value()

	_apply_scroll()
	_set_preview_active(_index == 2 or _index == _auto_row)
	_sync_camera_preview()


## Slides the rows so the selected one is inside the card; rows outside it
## are hidden rather than drawn over the title and hint bar.
func _apply_scroll() -> void:
	if _row_base_y.is_empty():
		return
	var base := _row_base_y[_index]
	if base - _scroll_y < _rows_top:
		_scroll_y = base - _rows_top
	elif base - _scroll_y + ROW_HEIGHT > _rows_bottom:
		_scroll_y = base + ROW_HEIGHT - _rows_bottom
	_scroll_y = maxf(_scroll_y, 0.0)
	for i in _row_panels.size():
		var y := _row_base_y[i] - _scroll_y
		_row_panels[i].position.y = y
		_row_panels[i].visible = y >= _rows_top - 1.0 and y + ROW_HEIGHT <= _rows_bottom + 1.0


func _sync_camera_preview() -> void:
	if not is_instance_valid(_camera_panel_third_person) 			or not is_instance_valid(_camera_panel_full_side):
		return

	var full_side := Settings.full_game_camera_mode == Settings.FullGameCameraMode.FULL_SIDE
	var on_auto := _auto_row >= 0 and _index == _auto_row

	# Only show the panel matching the current camera mode, and neither of
	# them while the AUTO SWITCH definitions are up.
	_camera_panel_third_person.visible = not full_side and not on_auto
	_camera_panel_full_side.visible = full_side and not on_auto
	if is_instance_valid(_auto_panel):
		_auto_panel.visible = on_auto
		for i in _auto_heads.size():
			_auto_heads[i].add_theme_color_override(&"font_color",
				RetroWindow.ACCENT if i == int(Settings.auto_switch) else RetroWindow.BORDER)
	if is_instance_valid(_preview_title):
		_preview_title.text = "AUTO SWITCH" if on_auto else "CAMERA PREVIEW"


class _CameraPreviewField extends Control:
	var full_side := false
	var _texture_rect: TextureRect

	func _ready() -> void:
		# Create a TextureRect to display the camera screenshot
		_texture_rect = TextureRect.new()
		_texture_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
		_texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_texture_rect.clip_contents = true
		_texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_texture_rect)
		update_texture()

	func update_texture() -> void:
		if _texture_rect == null:
			return
		var image_path := "res://assets/textures/images/fullside.png" if full_side else "res://assets/textures/images/3rdperson.png"
		_texture_rect.texture = load(image_path)
