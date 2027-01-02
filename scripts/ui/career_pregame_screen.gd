class_name CareerPregameScreen
extends CanvasLayer

## Career mode's pregame screen, reached from the Dashboard's NEXT GAME card. A
## trimmed, re-skinned relative of full_game_pregame_screen.gd: the same match-feel
## settings (CAMERA, FORMATION, BALL MOVEMENT, DEFENSIVE PRESSURE) through the same
## Settings fields and SettingsScreen.Row cycling class, since a Career match is
## still just a Full Game match underneath. No PLAYER CONTROL (Career is
## single-player only; full_game.gd's _full_team_control() is false in Career), no
## decorative locked cards, no two-level card cursor: this is a season fixture you
## glance at and start, so a plain vertical list (the same keyboard-driven
## StatRow-style cursor character_screen.gd/career_character_screen.gd use, styled
## with CareerTheme instead of RetroWindow) is the simpler fit.
##
## CAMERA and CAMERA ZOOM change what the left-hand preview panel shows: selecting
## either swaps the formation whiteboard for one live CameraModePreview of the
## selected mode (a real render, not a screenshot), headed with that mode's name,
## with ZOOM and its % right underneath. Zoom is a normal row (left/right steps it,
## clamped, no wrap) so a controller can change it; the chevrons stay for the mouse.
##
## No YOUR POSITION: your position is part of your player, set on the Edit Player
## page (docs/CAREER_AUDIT.md Phase 7), and full_game.gd puts the human on your own
## roster entry. The whiteboard still rings your slot.
##
## START MATCH sets GameState.career_active so full_game.gd pulls rosters from
## CareerProfile/the generated opponent instead of the generic spawn, and launches
## the same full_game.tscn Full Game does.
##
## 2026-12-25: a final says so in the header (FINALS · SEMI FINAL) and in the
## stakes line, and the match-up card shows your body (health, how much slower
## it makes you, an injury). With an injury that rules you out the button reads
## SIT THIS ROUND OUT and the round is simulated without you
## (CareerProfile.sim_current_round(true)); treat it first from Edit Player's
## Recovery and the same button is START MATCH again.
##
## 2026-12-28: CAMERA ANGLE (Settings.camera_angle, CameraAngle's steps) sits under
## CAMERA ZOOM, and the camera panel shows it as a second ‹ 100% › row. The
## preview is a native-resolution render (CameraModePreview), the left card takes
## the whole height of the column, and the formation board uses all of it, with its
## crowded centre markers spread apart (FormationWhiteboard.spread_markers).

const CAMERA_ROW := 0
const CAMERA_ZOOM_ROW := 1
const CAMERA_ANGLE_ROW := 2

const SCREEN_MARGIN_X := SoftBrutalist.SPACE_6
const SCREEN_MARGIN_Y := SoftBrutalist.SPACE_4
const BAND_GAP := SoftBrutalist.SPACE_4
const ROW_HEIGHT := 44.0
const ROW_PAD := 16.0
const SUB_ROW_INDENT := 28.0
## 340 wide (it was 380) to leave the match-up card room: the three columns
## have 1168 px on the 1280 design width, and the middle one is as wide as its
## hint bar (~450 px), so the other two share what is left.
## 340 wide: the three columns fill the 1168 px exactly (the settings column is as
## wide as its hint bar, ~448, the match-up card is 316, two 32 px gaps), so the
## card cannot grow sideways. 2026-12-28: it takes the column's whole height instead
## (460 is only its minimum) and PREVIEW_PAD is slimmer, so the formation board is
## about as wide as it can be and its 18 markers do not sit on each other.
const PREVIEW_SIZE := Vector2(340.0, 460.0)
const PREVIEW_PAD := 10
const CAMERA_FIELD_HEIGHT := 205.0
## Room the board keeps round the oval: sides tight, top and bottom for the
## ATTACK / DEFEND captions.
const BOARD_MARGIN := Vector2(6.0, 44.0)
## A real camera's own aspect, not this panel's own wide/short rect — see
## the AspectRatioContainer each live preview is wrapped in, in
## _build_camera_panel().
const CAMERA_PREVIEW_ASPECT := 16.0 / 9.0
const SELECTED_BORDER_WIDTH := 3
## The match-up card beside the settings (CareerPregameScreen._build_matchup_card()).
const MATCHUP_WIDTH := 316.0
## TeamFormation.Line (BACK, HALF_BACK, CENTRE, HALF_FORWARD, FORWARD, FOLLOWERS)
## to the three areas the card rates.
const AREA_OF_LINE := ["DEFENCE", "DEFENCE", "MIDFIELD", "ATTACK", "ATTACK", "MIDFIELD"]

var _settings: Array[SettingsScreen.Row] = []
var _row_panels: Array[Panel] = []
var _row_title_labels: Array[Label] = []
var _row_value_labels: Array[Label] = []
var _start_panel: Panel
var _start_label: Label
var _whiteboard: FormationWhiteboard
var _camera_container: Control
var _camera_panel: PanelContainer
var _camera_heading: Label
var _camera_preview: CameraModePreview
var _zoom_value_label: Label
var _angle_value_label: Label

var _selected := 0
var _busy := false


func _ready() -> void:
	GameState.phase = GameState.Phase.MENU

	_settings = [
		SettingsScreen.Row.new("CAMERA", ["3RD PERSON", "FULL-SIDE"],
			Settings.full_game_camera_mode, _set_camera_mode),
		SettingsScreen.Row.new("CAMERA ZOOM", _zoom_options(),
			_zoom_index(Settings.camera_zoom), _set_camera_zoom),
		SettingsScreen.Row.new("CAMERA ANGLE", CameraAngle.labels(),
			CameraAngle.index_of(Settings.camera_angle), _set_camera_angle),
		SettingsScreen.Row.new("FORMATION", _formation_options(),
			Settings.home_formation_index, _set_formation),
		SettingsScreen.Row.new("BALL MOVEMENT", ["CORRIDOR", "MUTUAL", "BOUNDARY"],
			Settings.home_ball_movement, _set_ball_movement),
		SettingsScreen.Row.new("DEFENSIVE PRESSURE", ["LOOSE", "BALANCED", "TIGHT"],
			Settings.home_defensive_pressure, _set_defensive_pressure),
	]

	_build()
	_sync_preview()
	_refresh()


func _formation_options() -> Array[String]:
	var options: Array[String] = []
	for preset: Dictionary in Settings.FORMATION_PRESETS:
		options.append(String(preset["name"]))
	return options


## CAMERA ZOOM's steps (CameraZoom.STEPS, shared with Full Game's pregame
## screen and the pause menu), labelled with their preset names.
func _zoom_options() -> Array[String]:
	return CameraZoom.labels()


func _zoom_index(zoom: float) -> int:
	return CameraZoom.index_of(zoom)


func _unhandled_input(event: InputEvent) -> void:
	if _busy:
		return
	if event.is_action_pressed(&"move_forward") or event.is_action_pressed(&"ui_up"):
		_move(-1)
	elif event.is_action_pressed(&"move_back") or event.is_action_pressed(&"ui_down"):
		_move(1)
	elif event.is_action_pressed(&"move_left") or event.is_action_pressed(&"ui_left"):
		_nudge(-1)
	elif event.is_action_pressed(&"move_right") or event.is_action_pressed(&"ui_right"):
		_nudge(1)
	elif event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"confirm"):
		_activate()
	elif event.is_action_pressed(&"pause") or event.is_action_pressed(&"decline"):
		_exit_to_dashboard()


func _row_count() -> int:
	return _settings.size() + 1   # + START MATCH


func _move(step: int) -> void:
	_selected = (_selected + step + _row_count()) % _row_count()
	_refresh()


func _nudge(direction: int) -> void:
	if _selected >= _settings.size():
		return
	if _selected == CAMERA_ZOOM_ROW or _selected == CAMERA_ANGLE_ROW:
		# Clamped, not wrapped: stepping past 300% shouldn't jump to 50%.
		var row := _settings[_selected]
		if row.index + direction < 0 or row.index + direction >= row.options.size():
			return
	_settings[_selected].cycle(direction)
	_refresh_row(_selected)
	_sync_preview()


func _activate() -> void:
	if _selected == _settings.size():
		if CareerProfile.is_sidelined():
			_sit_out()
		else:
			_start_match()


func _set_camera_mode(index: int) -> void:
	Settings.full_game_camera_mode = index as Settings.FullGameCameraMode
	Settings.save()


func _set_camera_zoom(index: int) -> void:
	Settings.camera_zoom = float(CameraZoom.STEPS[clampi(index, 0, CameraZoom.STEPS.size() - 1)])
	Settings.save()


func _set_camera_angle(index: int) -> void:
	Settings.camera_angle = float(CameraAngle.STEPS[clampi(index, 0, CameraAngle.STEPS.size() - 1)])
	Settings.save()


func _set_formation(index: int) -> void:
	Settings.home_formation_index = index
	Settings.save()


func _set_ball_movement(index: int) -> void:
	Settings.home_ball_movement = index as Settings.BallMovementPreference
	Settings.save()


func _set_defensive_pressure(index: int) -> void:
	Settings.home_defensive_pressure = index as Settings.DefensivePressure
	Settings.save()


func _start_match() -> void:
	if _busy:
		return
	_busy = true
	GameState.career_active = true
	SceneWipe.change_scene("res://scenes/modes/full_game.tscn")


## An injured player's round: simulated without you, then back to the Dashboard.
func _sit_out() -> void:
	if _busy:
		return
	CareerProfile.sim_current_round(true)
	_exit_to_dashboard()


func _exit_to_dashboard() -> void:
	if _busy:
		return
	_busy = true
	SceneWipe.change_scene("res://scenes/ui/career_dashboard_screen.tscn")


# ── Build ────────────────────────────────────────────────────────────

func _build() -> void:
	var bg := ColorRect.new()
	bg.color = CareerTheme.BACKGROUND
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		var value := SCREEN_MARGIN_Y if side in ["top", "bottom"] else SCREEN_MARGIN_X
		margin.add_theme_constant_override(StringName("margin_" + side), int(value))
	add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", int(BAND_GAP))
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(column)

	var header := VBoxContainer.new()
	header.add_theme_constant_override(&"separation", 4)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var opponent := "SEASON COMPLETE" if CareerProfile.season_over() \
		else CareerProfile.current_fixture()
	header.add_child(CareerTheme.label(opponent, SoftBrutalist.SIZE_TITLE,
		CareerTheme.TEXT, SoftBrutalist.WEIGHT_HEAVY))
	var round_text := "FINALS · %s" % CareerProfile.finals_round_name().to_upper() \
		if CareerProfile.is_finals_match() else "ROUND %d OF %d" % [
			mini(CareerProfile.games_played + 1, CareerProfile.season_length()),
			CareerProfile.season_length()]
	header.add_child(CareerTheme.label("%s — %s · %s" % [round_text, CareerProfile.team_name,
		CareerProfile.ground_name()], SoftBrutalist.SIZE_BODY, CareerTheme.TEXT_MUTED))
	column.add_child(header)

	var body := HBoxContainer.new()
	body.add_theme_constant_override(&"separation", int(BAND_GAP))
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(body)

	body.add_child(_build_preview_panel())
	body.add_child(_build_settings_column())
	if not CareerProfile.season_over():
		body.add_child(_build_matchup_card())


func _build_preview_panel() -> Control:
	var panel := Panel.new()
	panel.custom_minimum_size = PREVIEW_SIZE
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override(&"panel", CareerTheme.panel_style())
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var inner := MarginContainer.new()
	inner.set_anchors_preset(Control.PRESET_FULL_RECT)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		inner.add_theme_constant_override(StringName("margin_" + side), PREVIEW_PAD)
	panel.add_child(inner)

	_whiteboard = FormationWhiteboard.new()
	_whiteboard.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_whiteboard.margin = BOARD_MARGIN
	_whiteboard.spread_markers = true
	_whiteboard.show_defend_caption = true
	inner.add_child(_whiteboard)

	# Same full-rect inset as _whiteboard above — MarginContainer gives
	# every child the same inset rect, so the two can share this one
	# container and just toggle `visible` rather than needing a second
	# margin wrapper.
	_camera_container = VBoxContainer.new()
	_camera_container.add_theme_constant_override(&"separation", 12)
	_camera_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_camera_container.alignment = BoxContainer.ALIGNMENT_CENTER
	_camera_container.visible = false
	inner.add_child(_camera_container)

	_build_camera_panel(_camera_container)

	return panel


## THE MATCH-UP: what this fixture is before you start it. The ground, where you
## and your opponent sit on the ladder, the two squads' ratings by area of the
## ground, your player's rating, and what finishing here is worth. A card, not
## a row: nothing on it can be changed (the settings stay in the middle
## column), so it takes no cursor. The ratings are CareerSeason.team_ovr(), the
## same numbers that decide the other clubs' results, so "they are ahead of
## us" here means the same thing it does on the ladder.
func _build_matchup_card() -> Control:
	var card := PanelContainer.new()
	card.custom_minimum_size.x = MATCHUP_WIDTH
	card.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	card.add_theme_stylebox_override(&"panel", CareerTheme.panel_style())
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var inner := MarginContainer.new()
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		inner.add_theme_constant_override(StringName("margin_" + side), 18)
	card.add_child(inner)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 8)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(column)

	column.add_child(_caption("THE MATCH-UP"))

	var venue := HBoxContainer.new()
	venue.add_theme_constant_override(&"separation", 8)
	venue.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pin := UIIcon.new()
	pin.icon_name = &"pitch"
	pin.custom_minimum_size = Vector2(20.0, 20.0)
	pin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pin.line_colour = CareerTheme.PANEL_TEXT
	venue.add_child(pin)
	venue.add_child(CareerTheme.label("%s  ·  %s" % [CareerProfile.ground_name(),
		CareerSeason.league_name(CareerProfile.league_index)], SoftBrutalist.SIZE_LABEL,
		CareerTheme.PANEL_TEXT, SoftBrutalist.WEIGHT_BOLD))
	column.add_child(venue)

	var opponent := CareerProfile.current_fixture()
	column.add_child(_standing_row(CareerProfile.team_name, true))
	column.add_child(_standing_row(opponent, false))
	column.add_child(CareerTable.rule(Color(CareerTheme.PANEL_TEXT, 0.25), 1.0))

	column.add_child(_ratings_header())
	var mine := _area_ratings(CareerProfile.roster)
	var theirs := _area_ratings(CareerProfile.opponent_roster())
	for area: String in ["OVERALL", "DEFENCE", "MIDFIELD", "ATTACK"]:
		column.add_child(_rating_row(area, float(mine[area]), float(theirs[area])))
	column.add_child(CareerTable.rule(Color(CareerTheme.PANEL_TEXT, 0.25), 1.0))

	var player_index := CareerProfile.player_roster_index()
	if player_index >= 0:
		var entry: Dictionary = CareerProfile.roster[player_index]
		column.add_child(_caption("YOUR PLAYER"))
		column.add_child(CareerTheme.label("%s  ·  #%d  ·  %s  ·  OVR %d" % [CareerProfile.player_name,
			CareerProfile.number, TeamFormation.position_label(TeamFormation.roster_slot(player_index)),
			RosterGenerator.overall(entry)], SoftBrutalist.SIZE_LABEL, CareerTheme.PANEL_TEXT,
			SoftBrutalist.WEIGHT_BOLD))
	if CareerProfile.upgrades_available > 0:
		var upgrades := CareerTheme.label("%d upgrade%s waiting on Edit Player" % [
			CareerProfile.upgrades_available, "" if CareerProfile.upgrades_available == 1 else "s"],
			SoftBrutalist.SIZE_LABEL, CareerTheme.NEGATIVE, SoftBrutalist.WEIGHT_BOLD)
		column.add_child(upgrades)
	column.add_child(_build_body_lines())
	var stakes := CareerTheme.label(_stakes_text(), SoftBrutalist.SIZE_CAPTION,
		CareerTheme.PANEL_TEXT.lightened(0.3))
	stakes.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stakes.custom_minimum_size.x = MATCHUP_WIDTH - 36.0
	column.add_child(stakes)
	return card


## What is on the line: a final is a knockout, a round is the ladder and the
## way up.
func _stakes_text() -> String:
	if not CareerProfile.is_finals_match():
		return CareerProfile.promotion_rule_text()
	if CareerProfile.finals_round_name() == CareerSeason.finals_round_name(2, 1):
		return "Win the Grand Final and the premiership is yours, and with it a move up."
	return "A knockout final: win and you play on, lose and the season is over."


## Your body going in: "BODY  SORE · 52%", what it costs you, and an injury.
func _build_body_lines() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 2)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var injured := not CareerProfile.injury.is_empty()
	var colour := CareerTheme.NEGATIVE if injured else CareerTheme.PANEL_TEXT
	var headline := CareerTheme.label("BODY  ·  %s" % CareerProfile.health_text(), SoftBrutalist.SIZE_LABEL,
		colour, SoftBrutalist.WEIGHT_BOLD)
	headline.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	headline.custom_minimum_size.x = MATCHUP_WIDTH - 36.0
	box.add_child(headline)
	var note := ""
	if CareerProfile.is_sidelined():
		note = "Out this round: it will be simulated without you. Treat it from Edit Player."
	elif CareerProfile.played_hurt:
		note = "Numbed for this round. You can play, but it will flare up."
	else:
		var slower := 1.0 - CareerHealth.performance_scale(CareerProfile.match_health())
		if slower > 0.005:
			note = "A worn body: you will play about %.0f%% slower. Recovery in Edit Player helps." \
				% (slower * 100.0)
	if not note.is_empty():
		var label := CareerTheme.label(note, SoftBrutalist.SIZE_CAPTION, CareerTheme.PANEL_TEXT.lightened(0.3))
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size.x = MATCHUP_WIDTH - 36.0
		box.add_child(label)
	return box


func _caption(text: String) -> Label:
	return CareerTheme.label(text, SoftBrutalist.SIZE_CAPTION, CareerTheme.PANEL_TEXT.lightened(0.3),
		SoftBrutalist.WEIGHT_BOLD, 1)


## "Carrum Demons        1st  ·  W5 L0" — a club's place and record on this
## season's ladder (yours in bold).
func _standing_row(team: String, you: bool) -> Control:
	var ladder := CareerProfile.ladder()
	var place := 0
	var record := "no games yet"
	for i in ladder.size():
		if String(ladder[i]["team"]) == team:
			place = i + 1
			var row: Dictionary = ladder[i]
			record = "W%d L%d" % [row["won"], row["lost"]] if int(row["drawn"]) == 0 \
				else "W%d L%d D%d" % [row["won"], row["lost"], row["drawn"]]
			break
	var row_box := HBoxContainer.new()
	row_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var weight := SoftBrutalist.WEIGHT_BOLD if you else SoftBrutalist.WEIGHT_REGULAR
	var name_label := CareerTheme.label(team, SoftBrutalist.SIZE_BODY, CareerTheme.PANEL_TEXT, weight)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	row_box.add_child(name_label)
	row_box.add_child(CareerTheme.label("%s  ·  %s" % [CareerSeason.ordinal(place) if place > 0 else "—",
		record], SoftBrutalist.SIZE_LABEL, CareerTheme.PANEL_TEXT, weight))
	return row_box


func _ratings_header() -> Control:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var title := _caption("RATINGS")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(title)
	for text in ["YOU", "THEM"]:
		var cell := _caption(text)
		cell.custom_minimum_size.x = 52.0
		cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(cell)
	return row


## The stronger side's number in bold and full ink, the other's lighter.
func _rating_row(area: String, mine: float, theirs: float) -> Control:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var title := CareerTheme.label(area, SoftBrutalist.SIZE_LABEL, CareerTheme.PANEL_TEXT,
		SoftBrutalist.WEIGHT_BOLD if area == "OVERALL" else SoftBrutalist.WEIGHT_REGULAR, 1)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(title)
	for pair: Array in [[mine, mine >= theirs], [theirs, theirs >= mine]]:
		var cell := CareerTheme.label("%.0f" % pair[0], SoftBrutalist.SIZE_BODY,
			CareerTheme.PANEL_TEXT if pair[1] else CareerTheme.PANEL_TEXT.lightened(0.4),
			SoftBrutalist.WEIGHT_BOLD if pair[1] else SoftBrutalist.WEIGHT_REGULAR)
		cell.custom_minimum_size.x = 52.0
		cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(cell)
	return row


## A squad's average OVERALL, whole and by area of the ground (the six
## formation lines folded into three): {OVERALL, DEFENCE, MIDFIELD, ATTACK}.
## A roster index maps to its formation slot through TeamFormation.roster_slot().
static func _area_ratings(roster: Array[Dictionary]) -> Dictionary:
	var totals := {"OVERALL": 0.0, "DEFENCE": 0.0, "MIDFIELD": 0.0, "ATTACK": 0.0}
	var counts := {"OVERALL": 0, "DEFENCE": 0, "MIDFIELD": 0, "ATTACK": 0}
	for i in roster.size():
		var overall := float(RosterGenerator.overall(roster[i]))
		var area: String = AREA_OF_LINE[int(TeamFormation.roster_slot(i)["line"])]
		for key: String in ["OVERALL", area]:
			totals[key] += overall
			counts[key] += 1
	for key: String in totals:
		totals[key] = totals[key] / maxf(float(counts[key]), 1.0)
	return totals


## "ZOOM" + "‹  100%  ›" (and, under it, "ANGLE") along the bottom of the camera
## panel, in the tan panel's own dark ink (PANEL_TEXT) rather than the grey
## TEXT_MUTED it used to sit in on the page background.
func _build_step_row(parent: Control, title: String, row_index: int) -> Label:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override(&"separation", 10)
	parent.add_child(row)

	row.add_child(CareerTheme.label(title, SoftBrutalist.SIZE_LABEL,
		CareerTheme.PANEL_TEXT, SoftBrutalist.WEIGHT_BOLD, 1))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(spacer)

	row.add_child(_build_step_arrow("‹", -1, row_index))
	var value := CareerTheme.label("", SoftBrutalist.SIZE_BODY, CareerTheme.PANEL_TEXT,
		SoftBrutalist.WEIGHT_BOLD)
	value.custom_minimum_size.x = 112.0
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(value)
	row.add_child(_build_step_arrow("›", 1, row_index))
	return value


## One clickable chevron, same "a plain Control with gui_input, not a real
## Button" shape every interactive element on this screen already uses
## (_on_next_game_gui_input and friends over in career_dashboard_screen.gd
## follow the identical pattern).
## Mouse only: keyboard and controller step zoom and angle through their own
## rows in the settings column instead (see this file's header).
func _build_step_arrow(glyph: String, step: int, row_index: int) -> Control:
	var hit := Control.new()
	hit.custom_minimum_size = Vector2(28.0, 28.0)
	hit.mouse_filter = Control.MOUSE_FILTER_STOP
	hit.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	hit.gui_input.connect(_on_step_arrow_input.bind(step, row_index))

	var label := CareerTheme.label(glyph, SoftBrutalist.SIZE_BODY, CareerTheme.PANEL_TEXT,
		SoftBrutalist.WEIGHT_BOLD)
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hit.add_child(label)
	return hit


func _on_step_arrow_input(event: InputEvent, step: int, row_index: int) -> void:
	if not (event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT):
		return
	var row := _settings[row_index]
	var index := clampi(row.index + step, 0, row.options.size() - 1)
	if index == row.index:
		return
	row.index = index
	row.on_change.call(index)
	_refresh_row(row_index)
	_sync_camera_preview()


## The one camera panel: the selected mode's name, its live render, and
## ZOOM underneath. A PanelContainer so it sizes to its contents (a plain
## Panel in a container collapses to zero height; see career_match_end_
## screen.gd's card).
func _build_camera_panel(parent: Control) -> void:
	_camera_panel = PanelContainer.new()
	_camera_panel.add_theme_stylebox_override(&"panel", CareerTheme.panel_style())
	_camera_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(_camera_panel)

	var inner := MarginContainer.new()
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		inner.add_theme_constant_override(StringName("margin_" + side), 12)
	_camera_panel.add_child(inner)

	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", 10)
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(col)
	_camera_heading = CareerTheme.label("", SoftBrutalist.SIZE_LABEL,
		CareerTheme.PANEL_TEXT, SoftBrutalist.WEIGHT_BOLD, 1)
	col.add_child(_camera_heading)

	# Wrapped in an AspectRatioContainer rather than stretched to fill the
	# panel's own rect (user report: "scale the resolution but maintain
	# aspect ratio").
	var aspect := AspectRatioContainer.new()
	aspect.custom_minimum_size = Vector2(0.0, CAMERA_FIELD_HEIGHT)
	aspect.ratio = CAMERA_PREVIEW_ASPECT
	aspect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(aspect)

	_camera_preview = CameraModePreview.new()
	_camera_preview.zoom = Settings.camera_zoom
	_camera_preview.angle = Settings.camera_angle
	_camera_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	aspect.add_child(_camera_preview)

	_zoom_value_label = _build_step_row(col, "ZOOM", CAMERA_ZOOM_ROW)
	_angle_value_label = _build_step_row(col, "ANGLE", CAMERA_ANGLE_ROW)


func _build_settings_column() -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 10)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.custom_minimum_size = Vector2(380.0, 0.0)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE

	for i in _settings.size():
		var row_panel := _build_setting_row(_settings[i])
		if i == CAMERA_ZOOM_ROW or i == CAMERA_ANGLE_ROW:
			column.add_child(_indent_sub_row(row_panel, i))
		else:
			column.add_child(row_panel)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(spacer)

	column.add_child(_build_start_row())

	# DeviceHintBar, not a static caption (this
	# line never changed with the last-used device, and used a KEY/A-style
	# label — "A / D" — which means two different things on the two devices
	# the project otherwise treats as equivalent: the A/D *keys*, not the
	# gamepad's A *button*).
	var hints := DeviceHintBar.new()
	# The default label colour is for cream panels; this screen's ground is dark.
	hints.label_colour = CareerTheme.TEXT_MUTED
	column.add_child(hints)
	hints.set_hint_sets({
		InputManager.Device.KEYBOARD: [
			{"keys": "W / S", "label": "Select"},
			{"keys": "A / D", "label": "Adjust"},
			{"keys": "Enter", "label": "Confirm"},
			{"keys": "Esc", "label": "Back"},
		],
		InputManager.Device.GAMEPAD: [
			{"keys": "D-Pad ↕", "label": "Select"},
			{"keys": "D-Pad ↔", "label": "Adjust"},
			{"keys": "A", "label": "Confirm"},
			{"keys": "B", "label": "Back"},
		],
	})

	return column


func _build_setting_row(row: SettingsScreen.Row) -> Panel:
	var panel := Panel.new()
	panel.custom_minimum_size = Vector2(0.0, ROW_HEIGHT)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override(&"panel", CareerTheme.panel_style())

	var inner := MarginContainer.new()
	inner.set_anchors_preset(Control.PRESET_FULL_RECT)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right"]:
		inner.add_theme_constant_override(StringName("margin_" + side), int(ROW_PAD))
	panel.add_child(inner)

	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(hb)

	var title_label := CareerTheme.label(row.title, SoftBrutalist.SIZE_LABEL,
		CareerTheme.PANEL_TEXT, SoftBrutalist.WEIGHT_BOLD, 1)
	hb.add_child(title_label)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(spacer)

	var value_label := CareerTheme.label(row.value(), SoftBrutalist.SIZE_LABEL,
		CareerTheme.PANEL_TEXT, SoftBrutalist.WEIGHT_BOLD)
	hb.add_child(value_label)

	_row_panels.append(panel)
	_row_title_labels.append(title_label)
	_row_value_labels.append(value_label)
	return panel


## ZOOM and ANGLE read as sub-options of CAMERA (playtest: "an indented smaller
## option under camera, like a smaller sub header... as large as the other
## buttons"): same row height, inset by SUB_ROW_INDENT, with a smaller
## title. Navigation is unchanged — it's still an ordinary row index.
func _indent_sub_row(row_panel: Panel, index: int) -> Control:
	var title := _row_title_labels[index]
	title.text = _settings[index].title.trim_prefix("CAMERA ")
	title.add_theme_font_size_override(&"font_size", SoftBrutalist.SIZE_CAPTION)
	var indent := MarginContainer.new()
	indent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	indent.add_theme_constant_override(&"margin_left", int(SUB_ROW_INDENT))
	indent.add_child(row_panel)
	return indent


func _start_text() -> String:
	return "SIT THIS ROUND OUT (INJURED)" if CareerProfile.is_sidelined() else "START MATCH"


func _start_fill() -> Color:
	return CareerTheme.NEGATIVE if CareerProfile.is_sidelined() else CareerTheme.POSITIVE


func _build_start_row() -> Panel:
	_start_panel = Panel.new()
	_start_panel.custom_minimum_size = Vector2(0.0, ROW_HEIGHT + 8.0)
	_start_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_start_panel.add_theme_stylebox_override(&"panel", CareerTheme.panel_style(_start_fill()))

	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_start_panel.add_child(centre)

	_start_label = CareerTheme.label(_start_text(), SoftBrutalist.SIZE_LABEL,
		CareerTheme.TEXT, SoftBrutalist.WEIGHT_BOLD, 1)
	centre.add_child(_start_label)

	return _start_panel


# ── Refresh ──────────────────────────────────────────────────────────

func _sync_preview() -> void:
	if is_instance_valid(_whiteboard):
		_whiteboard.formation_index = Settings.home_formation_index
		_whiteboard.ball_movement = Settings.home_ball_movement
		_whiteboard.defensive_pressure = Settings.home_defensive_pressure
		# See full_game_pregame_screen.gd's own _sync_preview() comment — your
		# roster index is a ROSTER index, FormationWhiteboard.highlighted_
		# slot wants a raw TeamFormation.SLOTS index, resolved through
		# ROSTER_ORDER exactly the same way.
		_whiteboard.highlighted_slot = TeamFormation.ROSTER_ORDER[
			maxi(CareerProfile.player_roster_index(), 0)]
	_sync_camera_preview()


## The camera panel follows Settings: heading and render for the selected
## mode, zoom on both the render and the % readout. The panel takes the
## selected-row stroke while CAMERA or CAMERA ZOOM has the cursor.
func _sync_camera_preview() -> void:
	if not is_instance_valid(_camera_panel):
		return
	var full_side := Settings.full_game_camera_mode == Settings.FullGameCameraMode.FULL_SIDE
	_camera_heading.text = "FULL-SIDE" if full_side else "3RD PERSON"
	_camera_preview.mode = BroadcastCamera.Mode.FULL_SIDE if full_side else BroadcastCamera.Mode.CHASE
	_camera_preview.zoom = Settings.camera_zoom
	_camera_preview.angle = Settings.camera_angle
	_zoom_value_label.text = CameraZoom.label(Settings.camera_zoom)
	_angle_value_label.text = CameraAngle.label(Settings.camera_angle)
	var zoom_selected := _selected == CAMERA_ZOOM_ROW
	_zoom_value_label.add_theme_color_override(&"font_color",
		CareerTheme.POSITIVE if zoom_selected else CareerTheme.PANEL_TEXT)
	var angle_selected := _selected == CAMERA_ANGLE_ROW
	_angle_value_label.add_theme_color_override(&"font_color",
		CareerTheme.POSITIVE if angle_selected else CareerTheme.PANEL_TEXT)
	_camera_panel.add_theme_stylebox_override(&"panel",
		CareerTheme.panel_style(CareerTheme.PANEL, CareerTheme.POSITIVE, SELECTED_BORDER_WIDTH))


## Swaps the left-hand panel to the camera panel while CAMERA, CAMERA ZOOM or
## CAMERA ANGLE holds the cursor, and back to the formation whiteboard otherwise
## — same swap full_game_pregame_screen.gd's own _set_camera_preview_
## active() does.
func _set_camera_preview_active(active: bool) -> void:
	if is_instance_valid(_whiteboard):
		_whiteboard.visible = not active
	if is_instance_valid(_camera_container):
		_camera_container.visible = active


func _refresh() -> void:
	for i in _settings.size():
		_refresh_row(i)
	var start_selected := _selected == _settings.size()
	_start_panel.add_theme_stylebox_override(&"panel",
		CareerTheme.panel_style(_start_fill(), Color.BLACK,
			SELECTED_BORDER_WIDTH if start_selected else 0))
	_set_camera_preview_active(_selected == CAMERA_ROW or _selected == CAMERA_ZOOM_ROW
		or _selected == CAMERA_ANGLE_ROW)
	_sync_camera_preview()


func _refresh_row(i: int) -> void:
	var selected := i == _selected
	_row_panels[i].add_theme_stylebox_override(&"panel",
		CareerTheme.panel_style(CareerTheme.PANEL, CareerTheme.POSITIVE,
			SELECTED_BORDER_WIDTH if selected else 0))
	_row_value_labels[i].text = _settings[i].value()
