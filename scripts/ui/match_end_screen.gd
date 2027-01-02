class_name MatchEndScreen
extends CanvasLayer

## Read-only full-time scoreline + box-score screen (design brief).
##
## Reads the final score from MatchState.scoreline() — the same call
## full_game.gd's `_finish_match()` uses for the scoreboard flash — and the
## per-team disposal/mark/tackle tallies from MatchState's own stat
## dictionaries, both
## fresh in _ready() rather than passed as scene-change parameters: nothing
## resets MatchState between full_game.gd's _finish_match() and this
## screen loading, so there's nothing to lose crossing the scene swap.
## No replay/rematch wiring; the only action is returning to the main
## menu — and, when MatchRecorder kept the match (Full Game, see its header),
## WATCH ON DASHBOARD, EXPORT MATCH DATA and OPEN FOLDER above it: selectable
## rows, up/down (D-pad, stick, arrows) to move and A / Enter to press, or a click. The match
## was already auto-saved at full time; Export saves it again and the line
## under the rows shows the full path of the file.
##
## RetroWindow shell + a real selectable/hover RETURN TO MENU row + a
## DeviceHintBar, matching this screen's siblings (settings/pause/remap/
## team-list/career_match_end) — this used to be a bare SoftBrutalist cream
## card with a static button and no legend at all (the one screen
## that never got the project's "windowed retro console" pass).

const CARD_WIDTH := 520.0

const HEADER_TOP := 32.0
const SCORE_HOME_LABEL_TOP := 104.0
const SCORE_HOME_VALUE_TOP := 126.0
const SCORE_AWAY_LABEL_TOP := 178.0
const SCORE_AWAY_VALUE_TOP := 200.0

## Per-team box score — key is the matching MatchState dictionary's own
## property name, read dynamically (MatchState.get(key)) so this table is
## the only place that needs to change if another stat gets tracked later.
const STAT_ROWS := [
	{"label": "Kicks", "key": "kicks"},
	{"label": "Handballs", "key": "handballs"},
	{"label": "Marks", "key": "marks"},
	{"label": "Tackles", "key": "tackles"},
]
const STATS_TOP := 256.0
const STATS_HEADER_HEIGHT := 26.0
const STATS_ROW_HEIGHT := 27.0
const STATS_LABEL_X := 32.0
const STATS_COLUMN_WIDTH := 92.0
const STATS_HOME_X := CARD_WIDTH - 64.0 - STATS_COLUMN_WIDTH * 2.0 - 16.0
const STATS_AWAY_X := CARD_WIDTH - 64.0 - STATS_COLUMN_WIDTH

const BUTTON_HEIGHT := 56.0
const BUTTON_GAP := 28.0
const ROW_GAP := 8.0
## With the export rows the card has four rows and must still fit 720 px.
const COMPACT_ROW_HEIGHT := 38.0
## Room for the saved-path line under the rows (up to two wrapped lines).
const STATUS_HEIGHT := 40.0
const HINT_GAP := 16.0
const HINT_HEIGHT := 24.0
const CARD_BOTTOM_MARGIN := 32.0

## Same input grace as CareerMatchEndScreen.INPUT_GRACE (see that file):
## a button still held from the last seconds of play mustn't skip this.
const INPUT_GRACE := CareerMatchEndScreen.INPUT_GRACE

var _busy := false
var _elapsed := 0.0
## One entry per selectable row: {panel, label, action}. Return is last.
var _rows: Array[Dictionary] = []
var _selected := 0
var _status_label: Label
var _awaiting_export := false


func _ready() -> void:
	var export_rows := 3 if MatchRecorder.has_match() else 0
	var stats_bottom := STATS_TOP + STATS_HEADER_HEIGHT + STAT_ROWS.size() * STATS_ROW_HEIGHT
	var button_top := stats_bottom + BUTTON_GAP
	var row_height := COMPACT_ROW_HEIGHT if export_rows > 0 else BUTTON_HEIGHT
	var rows_bottom := button_top + (export_rows + 1) * row_height + export_rows * ROW_GAP
	var status_top := rows_bottom + ROW_GAP
	var hint_top := status_top + (STATUS_HEIGHT if export_rows > 0 else 0.0) + HINT_GAP
	var card_height := hint_top + HINT_HEIGHT + CARD_BOTTOM_MARGIN

	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	root.add_child(_build_broll())

	# RetroWindow shell — this screen was the one sibling left on a plain
	# SoftBrutalist card instead of the "windowed retro console" shell
	# settings/pause/remap/team-list/character already share.
	var card_wrapper := Control.new()
	card_wrapper.custom_minimum_size = Vector2(CARD_WIDTH, card_height)
	card_wrapper.position = Vector2((1280.0 - CARD_WIDTH) / 2.0, (720.0 - card_height) / 2.0)
	root.add_child(card_wrapper)
	var card := RetroWindow.shell(card_wrapper, Vector2(CARD_WIDTH, card_height))

	var title := SoftBrutalist.label("FULL TIME", SoftBrutalist.SIZE_TITLE, RetroWindow.BORDER,
		SoftBrutalist.WEIGHT_HEAVY, SoftBrutalist.TRACK_TITLE)
	title.position = Vector2(32.0, HEADER_TOP)
	card.add_child(title)

	var coach := CoachSeason.played_match
	var home_label := SoftBrutalist.label(String(coach.get("home_name", "HOME")).to_upper(),
		SoftBrutalist.SIZE_LABEL, Scoreboard.COLOUR_HOME,
		SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_LABEL)
	home_label.position = Vector2(32.0, SCORE_HOME_LABEL_TOP)
	card.add_child(home_label)

	var home_score := SoftBrutalist.numeric_label(MatchState.scoreline(Tuning.Team.HOME), SoftBrutalist.SIZE_TITLE,
		RetroWindow.ACCENT)
	home_score.position = Vector2(32.0, SCORE_HOME_VALUE_TOP)
	card.add_child(home_score)

	var away_label := SoftBrutalist.label(String(coach.get("away_name", "AWAY")).to_upper(),
		SoftBrutalist.SIZE_LABEL, Scoreboard.COLOUR_AWAY,
		SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_LABEL)
	away_label.position = Vector2(32.0, SCORE_AWAY_LABEL_TOP)
	card.add_child(away_label)

	var away_score := SoftBrutalist.numeric_label(MatchState.scoreline(Tuning.Team.AWAY), SoftBrutalist.SIZE_TITLE,
		RetroWindow.ACCENT)
	away_score.position = Vector2(32.0, SCORE_AWAY_VALUE_TOP)
	card.add_child(away_score)

	_build_stats(card)

	# Real selectable rows, not buttons permanently stuck in their own "hover"
	# StyleBox regardless of actual hover state (the bug this replaced). Return
	# is selected by default, so Enter / A still leaves as it always did.
	var specs: Array[Dictionary] = []
	if export_rows > 0:
		specs.append({"text": "WATCH ON DASHBOARD", "action": _watch})
		specs.append({"text": "EXPORT MATCH DATA", "action": _export})
		specs.append({"text": "OPEN FOLDER", "action": _open_folder})
	specs.append({"text": "RETURN TO MENU" if coach.is_empty() else "CONTINUE SEASON",
		"action": _return_to_menu})
	for i in specs.size():
		_rows.append(_build_row(card, specs[i], button_top + float(i) * (row_height + ROW_GAP), row_height, i))
	_selected = _rows.size() - 1
	_refresh_rows()

	if export_rows > 0:
		_status_label = SoftBrutalist.label("", SoftBrutalist.SIZE_CAPTION, SoftBrutalist.MUTED,
			SoftBrutalist.WEIGHT_REGULAR, SoftBrutalist.TRACK_NONE)
		_status_label.position = Vector2(32.0, status_top)
		_status_label.size = Vector2(CARD_WIDTH - 64.0, STATUS_HEIGHT)
		_status_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		card.add_child(_status_label)
		_update_status()

	# Control legend (hint bar).
	var hints := DeviceHintBar.new()
	hints.position = Vector2(32.0, hint_top)
	card.add_child(hints)
	var choose: Array = [{"keys": "Up / Down", "label": "Move"}] if export_rows > 0 else []
	var choose_pad: Array = [{"keys": "D-pad", "label": "Move"}] if export_rows > 0 else []
	hints.add_theme_constant_override(&"separation", 14)
	hints.set_hint_sets({
		InputManager.Device.KEYBOARD: choose + [{"keys": "Enter", "label": "Select"},
			{"keys": "Esc", "label": "Menu"}]
			+ HighlightsScreen.offer_hints(InputManager.Device.KEYBOARD),
		InputManager.Device.GAMEPAD: choose_pad + [{"keys": "A", "label": "Select"},
			{"keys": "B", "label": "Menu"}]
			+ HighlightsScreen.offer_hints(InputManager.Device.GAMEPAD),
	})


## The oval montage the main menu runs (menu_backdrop.tscn: slow camera moves
## round the ground), under a dark grade so the card reads.
func _build_broll() -> Control:
	var container := SubViewportContainer.new()
	container.set_anchors_preset(Control.PRESET_FULL_RECT)
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	container.stretch = true
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.handle_input_locally = false
	container.add_child(viewport)
	viewport.add_child((load("res://scenes/ui/menu_backdrop.tscn") as PackedScene).instantiate())
	var grade := ColorRect.new()
	grade.set_anchors_preset(Control.PRESET_FULL_RECT)
	grade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grade.color = Color(0.0, 0.0, 0.0, 0.35)
	container.add_child(grade)
	return container


func _build_row(card: Panel, spec: Dictionary, top: float, height: float, index: int) -> Dictionary:
	var panel := Panel.new()
	panel.position = Vector2(32.0, top)
	panel.size = Vector2(CARD_WIDTH - 64.0, height)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	panel.gui_input.connect(_on_row_gui_input.bind(index))
	panel.mouse_entered.connect(_select.bind(index))
	card.add_child(panel)
	var label := SoftBrutalist.label(String(spec["text"]), SoftBrutalist.SIZE_BODY, RetroWindow.BORDER,
		SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_LABEL)
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	panel.add_child(label)
	return {"panel": panel, "label": label, "action": spec["action"]}


func _on_row_gui_input(event: InputEvent, index: int) -> void:
	if event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT and not _busy and _elapsed >= INPUT_GRACE:
		_selected = index
		_refresh_rows()
		(_rows[index]["action"] as Callable).call()


func _select(index: int) -> void:
	if index != _selected:
		_selected = index
		_refresh_rows()


func _refresh_rows() -> void:
	for i in _rows.size():
		(_rows[i]["panel"] as Panel).add_theme_stylebox_override(&"panel",
			RetroWindow.row_style(i == _selected))


func _export() -> void:
	MatchRecorder.export_last()
	_awaiting_export = true
	_update_status()


func _watch() -> void:
	if MatchRecorder.watch_last() != OK:
		ExportToast.show_on(self, "COULD NOT OPEN DASHBOARD")


func _open_folder() -> void:
	MatchRecorder.open_folder()


func _update_status() -> void:
	if _status_label != null:
		_status_label.text = MatchRecorder.status_line()
	if _awaiting_export and not MatchRecorder.is_busy():
		_awaiting_export = false
		ExportToast.show_on(self, "MATCH DATA EXPORTED" if MatchRecorder.last_error == OK
			else "EXPORT FAILED")


## HOME/AWAY column headers over four right-aligned value rows — the same
## fixed-column-width idea Scoreboard.gd already uses for its own score
## digits, so a stat growing a digit (single- to double-figure disposals)
## can't shove anything else in the row sideways.
func _build_stats(card: Panel) -> void:
	var header_home := SoftBrutalist.label("HOME", SoftBrutalist.SIZE_CAPTION, Scoreboard.COLOUR_HOME,
		SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_LABEL)
	header_home.position = Vector2(STATS_HOME_X, STATS_TOP)
	header_home.size = Vector2(STATS_COLUMN_WIDTH, STATS_HEADER_HEIGHT)
	header_home.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	card.add_child(header_home)

	var header_away := SoftBrutalist.label("AWAY", SoftBrutalist.SIZE_CAPTION, Scoreboard.COLOUR_AWAY,
		SoftBrutalist.WEIGHT_BOLD, SoftBrutalist.TRACK_LABEL)
	header_away.position = Vector2(STATS_AWAY_X, STATS_TOP)
	header_away.size = Vector2(STATS_COLUMN_WIDTH, STATS_HEADER_HEIGHT)
	header_away.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	card.add_child(header_away)

	for i in STAT_ROWS.size():
		var row: Dictionary = STAT_ROWS[i]
		var top := STATS_TOP + STATS_HEADER_HEIGHT + float(i) * STATS_ROW_HEIGHT
		var home_value: int = (MatchState.get(row["key"]) as Dictionary)[Tuning.Team.HOME]
		var away_value: int = (MatchState.get(row["key"]) as Dictionary)[Tuning.Team.AWAY]

		var label := SoftBrutalist.label(row["label"], SoftBrutalist.SIZE_BODY, SoftBrutalist.MUTED,
			SoftBrutalist.WEIGHT_REGULAR, SoftBrutalist.TRACK_NONE)
		label.position = Vector2(STATS_LABEL_X, top)
		card.add_child(label)

		var home_number := SoftBrutalist.numeric_label(str(home_value), SoftBrutalist.SIZE_BODY, SoftBrutalist.INK)
		home_number.position = Vector2(STATS_HOME_X, top)
		home_number.size = Vector2(STATS_COLUMN_WIDTH, STATS_ROW_HEIGHT)
		home_number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		card.add_child(home_number)

		var away_number := SoftBrutalist.numeric_label(str(away_value), SoftBrutalist.SIZE_BODY, SoftBrutalist.INK)
		away_number.position = Vector2(STATS_AWAY_X, top)
		away_number.size = Vector2(STATS_COLUMN_WIDTH, STATS_ROW_HEIGHT)
		away_number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		card.add_child(away_number)


func _process(delta: float) -> void:
	_elapsed += delta
	_update_status()


func _unhandled_input(event: InputEvent) -> void:
	if _busy or _elapsed < INPUT_GRACE:
		return
	if HighlightsScreen.is_open_request(event):
		_busy = HighlightsScreen.open_from(scene_file_path)
		return
	if event.is_action_pressed(&"ui_up") or event.is_action_pressed(&"move_forward"):
		_select(maxi(_selected - 1, 0))
	elif event.is_action_pressed(&"ui_down") or event.is_action_pressed(&"move_back"):
		_select(mini(_selected + 1, _rows.size() - 1))
	elif CareerMatchEndScreen.is_accept_press(event):
		(_rows[_selected]["action"] as Callable).call()
	elif event.is_action_pressed(&"pause") or event.is_action_pressed(&"ui_cancel") \
			or event.is_action_pressed(&"decline"):
		_return_to_menu()


func _return_to_menu() -> void:
	if _busy:
		return
	_busy = true
	var destination := "res://scenes/ui/main_menu.tscn"
	if not CoachSeason.played_match.is_empty():
		CoachSeason.played_match = {}
		destination = CoachScreen.SCENE
	SceneWipe.change_scene(destination)
