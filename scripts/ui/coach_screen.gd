class_name CoachScreen
extends CanvasLayer
## Coach mode's one screen (main menu, COACH): start a save, then each round
## set your three tactics and SIMULATE, WATCH or PLAY the next match, with the
## ladder beside it. Everything it shows and does is CoachSeason's.
##
## Up / Down picks a row, Left / Right changes it, Enter / A presses it, Esc / B
## goes back to the main menu; the mouse clicks rows (a row with choices steps
## to the next one). The screen is rebuilt on every change.

const SCENE := "res://scenes/ui/coach_screen.tscn"
const MAIN_MENU := "res://scenes/ui/main_menu.tscn"
const MATCH := "res://scenes/modes/full_game.tscn"
const QUARTERS: Array[float] = [120.0, 180.0, 300.0]
const FORMATIONS := ["Balanced", "Attacking", "Defensive"]
const BALL_MOVEMENTS := ["Corridor", "Mutual", "Boundary"]
const PRESSURES := ["Loose", "Balanced", "Tight"]
const LEFT := 48.0
const ROW_WIDTH := 520.0
const ROW_HEIGHT := 38.0
const LADDER_LEFT := 616.0
const LADDER_WIDTH := 616.0

var _root: Control
## {panel, press: Callable or null, step: Callable or null}
var _rows: Array[Dictionary] = []
var _selected := 0
var _season: CoachSeason
var _creating := false
var _confirm_new := false
var _busy := false
## The new save being chosen: -1 is the retired Career's club.
var _club := 0
var _quarter := 1
var _seed := 1
var _names: Array[String] = []


func _ready() -> void:
	GameState.mode = GameState.Mode.SANDBOX
	GameState.phase = GameState.Phase.MENU
	GameState.career_active = false
	CoachSeason.played_match = {}
	_seed = randi() % 1000000 + 1
	_names = CoachSeason.club_names(_seed)
	_season = CoachSeason.current if CoachSeason.current != null else CoachSeason.load_save()
	_creating = _season == null
	if _creating and CoachSeason.can_start_from_career():
		_club = -1
	var back := ColorRect.new()
	back.color = CareerTheme.BACKGROUND
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(back)
	_rebuild()


func _unhandled_input(event: InputEvent) -> void:
	if _busy or _rows.is_empty():
		return
	if event.is_action_pressed(&"ui_up") or event.is_action_pressed(&"move_forward"):
		_move(-1)
	elif event.is_action_pressed(&"ui_down") or event.is_action_pressed(&"move_back"):
		_move(1)
	elif event.is_action_pressed(&"ui_left") or event.is_action_pressed(&"move_left"):
		_step(-1)
	elif event.is_action_pressed(&"ui_right") or event.is_action_pressed(&"move_right"):
		_step(1)
	elif CareerMatchEndScreen.is_accept_press(event):
		_press()
	elif event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(&"pause") \
			or event.is_action_pressed(&"decline"):
		if _creating and _season != null:
			_creating = false
			_selected = 0
			_rebuild()
		else:
			_leave(MAIN_MENU)
	else:
		return
	get_viewport().set_input_as_handled()


func _move(by: int) -> void:
	_selected = clampi(_selected + by, 0, _rows.size() - 1)
	_confirm_new = false
	_light()


func _step(by: int) -> void:
	var step: Variant = _rows[_selected].step
	if step != null:
		(step as Callable).call(by)
		_rebuild()


func _press() -> void:
	var press: Variant = _rows[_selected].press
	if press != null:
		(press as Callable).call()
	else:
		_step(1)


func _leave(scene: String) -> void:
	_busy = true
	SceneWipe.change_scene(scene)


# ── Build ────────────────────────────────────────────────────────────

func _rebuild() -> void:
	if _root != null:
		_root.queue_free()
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_rows.clear()
	if _creating:
		_build_new()
	else:
		_build_season()
	_build_hints()
	_selected = clampi(_selected, 0, _rows.size() - 1)
	_light()


func _build_hints() -> void:
	var hints := DeviceHintBar.new()
	hints.position = Vector2(LADDER_LEFT, 664.0)
	hints.add_theme_constant_override(&"separation", 14)
	_root.add_child(hints)
	hints.set_hint_sets({
		InputManager.Device.KEYBOARD: [{"keys": "Up / Down", "label": "Move"},
			{"keys": "Left / Right", "label": "Change"}, {"keys": "Enter", "label": "Select"},
			{"keys": "Esc", "label": "Menu"}],
		InputManager.Device.GAMEPAD: [{"keys": "D-pad", "label": "Move / Change"},
			{"keys": "A", "label": "Select"}, {"keys": "B", "label": "Menu"}],
	})


func _text(text: String, at: Vector2, size: int, colour := CareerTheme.TEXT,
		weight := SoftBrutalist.WEIGHT_REGULAR) -> Label:
	var label := CareerTheme.label(text, size, colour, weight)
	label.position = at
	_root.add_child(label)
	return label


func _row(text: String, top: float, press: Variant, step: Variant = null,
		value := "") -> void:
	var index := _rows.size()
	var panel := Panel.new()
	panel.position = Vector2(LEFT, top)
	panel.size = Vector2(ROW_WIDTH, ROW_HEIGHT)
	panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	panel.mouse_entered.connect(func() -> void:
		_selected = index
		_light())
	panel.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed \
				and event.button_index == MOUSE_BUTTON_LEFT and not _busy:
			_selected = index
			_press())
	_root.add_child(panel)
	var label := CareerTheme.label(text, SoftBrutalist.SIZE_LABEL, CareerTheme.PANEL_TEXT,
		SoftBrutalist.WEIGHT_BOLD)
	label.position = Vector2(16.0, 0.0)
	label.size = Vector2(ROW_WIDTH - 32.0, ROW_HEIGHT)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if value == "":
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	panel.add_child(label)
	if value != "":
		var shown := CareerTheme.label("<   %s   >" % value, SoftBrutalist.SIZE_LABEL,
			CareerTheme.PANEL_TEXT, SoftBrutalist.WEIGHT_REGULAR)
		shown.position = Vector2(16.0, 0.0)
		shown.size = Vector2(ROW_WIDTH - 32.0, ROW_HEIGHT)
		shown.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		shown.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		panel.add_child(shown)
	_rows.append({"panel": panel, "press": press, "step": step})


func _light() -> void:
	for i in _rows.size():
		var style := CareerTheme.panel_style(CareerTheme.PANEL.darkened(0.12))
		if i == _selected:
			style = CareerTheme.panel_style(CareerTheme.PANEL.lightened(0.15), CareerTheme.MARKER, 3)
		(_rows[i].panel as Panel).add_theme_stylebox_override(&"panel", style)


# ── A new save ───────────────────────────────────────────────────────

func _build_new() -> void:
	_text("COACH MODE", Vector2(LEFT, 32.0), SoftBrutalist.SIZE_TITLE, CareerTheme.TEXT,
		SoftBrutalist.WEIGHT_HEAVY)
	_text("Pick a club. Simulate your matches, watch them or play them.",
		Vector2(LEFT, 100.0), SoftBrutalist.SIZE_BODY, CareerTheme.TEXT_MUTED)
	var career := _club < 0
	var club := CareerProfile.team_name if career else _names[_club]
	_row("CLUB", 150.0, null, _step_club, "%s (your Career club)" % club if career else club)
	_row("QUARTER LENGTH", 196.0, null, func(by: int) -> void:
		_quarter = posmod(_quarter + by, QUARTERS.size()), "%d minutes" % int(QUARTERS[_quarter] / 60.0))
	_row("START", 262.0, _start)
	_row("BACK", 308.0, func() -> void:
		if _season != null:
			_creating = false
			_selected = 0
			_rebuild()
		else:
			_leave(MAIN_MENU))
	if career:
		_text("Your retired player takes over as coach, with that squad and league.",
			Vector2(LEFT, 370.0), SoftBrutalist.SIZE_CAPTION, CareerTheme.TEXT_MUTED)
	else:
		_text("Their own style: %s" % CoachSeason.style_name(club), Vector2(LEFT, 370.0),
			SoftBrutalist.SIZE_CAPTION, CareerTheme.TEXT_MUTED)
		_text("You set the tactics each round, so the style is only a hint at the squad's past.",
			Vector2(LEFT, 392.0), SoftBrutalist.SIZE_CAPTION, CareerTheme.TEXT_MUTED)
	if _season != null:
		_text("Starting a new save replaces the one with %s." % _season.club,
			Vector2(LEFT, 430.0), SoftBrutalist.SIZE_CAPTION, CareerTheme.MARKER)


func _step_club(by: int) -> void:
	var lowest := -1 if CoachSeason.can_start_from_career() else 0
	_club = wrapi(_club + by, lowest, _names.size())


func _start() -> void:
	if _club < 0:
		_season = CoachSeason.start_from_career(QUARTERS[_quarter], _seed)
	else:
		_season = CoachSeason.start(_names[_club], _names, QUARTERS[_quarter], _seed)
	_creating = false
	_selected = 3
	_rebuild()


# ── The season ───────────────────────────────────────────────────────

func _build_season() -> void:
	var s := _season
	_text(s.club.to_upper(), Vector2(LEFT, 24.0), SoftBrutalist.SIZE_TITLE, CareerTheme.TEXT,
		SoftBrutalist.WEIGHT_HEAVY)
	_text("Coach  ·  Season %d  ·  %s" % [s.season_index + 1, s.next_label()],
		Vector2(LEFT, 88.0), SoftBrutalist.SIZE_BODY, CareerTheme.TEXT_MUTED)
	var opponent := s.next_opponent()
	var top := 128.0
	if opponent != "":
		_text("NEXT: %s" % opponent, Vector2(LEFT, top), SoftBrutalist.SIZE_BODY, CareerTheme.MARKER,
			SoftBrutalist.WEIGHT_BOLD)
		_text("They play: %s.  Squad rating: you %d, them %d." % [CoachSeason.style_name(opponent),
			roundi(CareerSeason.team_ovr(s.roster)), roundi(CareerSeason.team_ovr(s.squad(opponent)))],
			Vector2(LEFT, top + 28.0), SoftBrutalist.SIZE_CAPTION)
		_row("FORMATION", 190.0, null, func(by: int) -> void:
			s.formation = posmod(s.formation + by, 3)
			s.save(), FORMATIONS[s.formation])
		_row("BALL MOVEMENT", 232.0, null, func(by: int) -> void:
			s.ball_movement = posmod(s.ball_movement + by, 3)
			s.save(), BALL_MOVEMENTS[s.ball_movement])
		_row("DEFENSIVE PRESSURE", 274.0, null, func(by: int) -> void:
			s.pressure = posmod(s.pressure + by, 3)
			s.save(), PRESSURES[s.pressure])
		_row("SIMULATE MATCH", 330.0, _simulate)
		_row("WATCH MATCH", 372.0, _engine_match.bind(true))
		_row("PLAY IT YOURSELF", 414.0, _engine_match.bind(false))
		top = 456.0
		_text("Watching or playing takes the real match time: over %d minutes."
			% int(s.quarter_seconds * 4.0 / 60.0), Vector2(LEFT, top),
			SoftBrutalist.SIZE_CAPTION, CareerTheme.TEXT_MUTED)
		top += 30.0
	else:
		var text := "%s are premiers." % s.premier() if s.season_over() else "No match this week."
		if s.premier() == s.club:
			text = "PREMIERS! You have won the Grand Final."
		_text(text, Vector2(LEFT, top), SoftBrutalist.SIZE_BODY, CareerTheme.MARKER,
			SoftBrutalist.WEIGHT_BOLD)
		_row("NEXT SEASON", 190.0, func() -> void:
			s.next_season()
			_selected = 3
			_rebuild())
		top = 250.0
	if not s.last_result.is_empty():
		_build_last_result(top + 6.0)
	_row("NEW SAVE (press twice)" if _confirm_new else "NEW SAVE", 610.0, _new_save)
	_row("MAIN MENU", 652.0, _leave.bind(MAIN_MENU))
	_build_ladder()


func _build_last_result(top: float) -> void:
	var r := _season.last_result
	var mine: int = r.home_points
	var theirs: int = r.away_points
	var outcome := "WON" if mine > theirs else ("LOST" if mine < theirs else "DREW")
	_text("%s: %s v %s" % [r.label, outcome, r.opponent], Vector2(LEFT, top),
		SoftBrutalist.SIZE_BODY, CareerTheme.TEXT, SoftBrutalist.WEIGHT_BOLD)
	_text("%s to %s  (%s)" % [r.home_score, r.away_score,
		"played" if r.watched else "simulated"], Vector2(LEFT, top + 28.0),
		SoftBrutalist.SIZE_CAPTION, CareerTheme.TEXT_MUTED)


func _build_ladder() -> void:
	var table := CareerLadderTable.build(_season.ladder(), LADDER_WIDTH, CoachSeason.FINALS_TEAMS)
	table.position = Vector2(LADDER_LEFT, 24.0)
	_root.add_child(table)
	if _season.finals.is_empty():
		return
	var top := 470.0
	for round_entry: Dictionary in _season.finals.rounds:
		var games := PackedStringArray()
		for game: Dictionary in round_entry.games:
			if bool(game.played):
				var loser: String = game.away if game.winner == game.home else game.home
				games.append("%s beat %s" % [game.winner, loser])
			else:
				games.append("%s v %s" % [game.home, game.away])
		_text(String(round_entry.name), Vector2(LADDER_LEFT, top), SoftBrutalist.SIZE_CAPTION,
			CareerTheme.MARKER, SoftBrutalist.WEIGHT_BOLD)
		_text("   ·   ".join(games), Vector2(LADDER_LEFT, top + 20.0), SoftBrutalist.SIZE_CAPTION)
		top += 46.0


func _simulate() -> void:
	_season.simulate_next()
	# Stay on SIMULATE so a season can be run from one button.
	_rebuild()


func _engine_match(spectate: bool) -> void:
	CoachSeason.pending_match = _season.match_setup(spectate)
	_leave(MATCH)


func _new_save() -> void:
	if not _confirm_new:
		_confirm_new = true
	else:
		_confirm_new = false
		_creating = true
		_selected = 0
	_rebuild()
