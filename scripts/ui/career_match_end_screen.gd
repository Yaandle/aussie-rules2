class_name CareerMatchEndScreen
extends CanvasLayer

## Career mode's full-time screen — full_game.gd's _show_match_end_screen()
## routes here instead of the generic match_end_screen.gd whenever
## GameState.career_active is true. Same data source for the scoreline
## (MatchState.scoreline(), fresh — nothing resets MatchState between
## full_game.gd's _finish_match() and this screen loading, see match_end_
## screen.gd's own header note) plus the two leaderboards MatchState.
## top_goalkickers()/top_disposals() now track per Career match (see
## match_state.gd and full_game.gd's _on_player_disposed/_on_scored).
##
## RETURN TO MENU clears GameState.career_active — the one place that
## actually happens (see GameState.gd's own header note on why it isn't
## cleared any earlier) — then goes back to the Dashboard, which by now
## shows the next round (or SEASON COMPLETE) and the updated ladder.
##
## 2026-10-24 playtest ("still cannot see the stats page at end of career
## or game"): the screen worked, but it closed on the first A/Enter/B with
## no delay, so a button already being pressed at the siren skipped it,
## and nothing could reopen it. Now:
## * it reads CareerProfile.last_result, the persisted snapshot full_game.gd
##   records at full time, so the Dashboard's VIEW STATS opens this same
##   screen later;
## * input is ignored for INPUT_GRACE seconds after it appears;
## * layout per the playtest: your team left, the opposition right, each
##   score underneath, a rule, top 3 goalkickers, a rule, top 3 disposals.
##
## 2026-12-28 playtest: "the highlights option on the full-time screen is easy to
## miss in career mode". It was only a "Y Highlights" entry in the hint bar, so
## when the match produced moments the screen now has a WATCH HIGHLIGHTS button
## of its own (the green accent, at the top of the list); the cursor still starts
## on RETURN TO MENU so a mashed A leaves as it always did, and Y / H still open it.
##
## 2026-12-25: a final says what it settled (through to the next round,
## knocked out, premiers: the result's `finals` note), and a match says what it
## did to your body (the result's `body` note: falls and knocks taken, health
## before and after, an injury, an injury made worse by playing on).

const LEADERBOARD_SIZE := 3
const CARD_WIDTH := 520.0
## Seconds after the screen appears before a key/button press can leave it.
## Covers a press still in flight from the last seconds of play plus the
## scene wipe (Tuning.CHARACTER_TRANSITION_TIME).
const INPUT_GRACE := 1.0

const DASHBOARD_SCENE := "res://scenes/ui/career_dashboard_screen.tscn"

## Where RETURN TO MENU goes: the Dashboard after a match, or the season
## stats page when its LAST MATCH opened this card (it sets this first).
## Put back to the Dashboard on the way out, so the next full time can't
## inherit it.
static var return_scene := DASHBOARD_SCENE

var _busy := false
var _elapsed := 0.0
var _result: Dictionary = {}
## The selectable buttons, top to bottom: [{panel, action}]. EXPORT MATCH DATA and
## OPEN FOLDER sit above RETURN TO MENU when MatchRecorder kept this match
## (only straight after it: not when LAST MATCH reopens an older result).
var _buttons: Array[Dictionary] = []
var _selected := 0
var _status_label: Label
var _awaiting_export := false


func _ready() -> void:
	_result = CareerProfile.last_result
	var bg := ColorRect.new()
	bg.color = CareerTheme.BACKGROUND
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(centre)

	# PanelContainer, not Panel: a plain Panel doesn't grow to fit its
	# children, so inside the CenterContainer the card got zero height, its
	# tan backing never drew, and the dark PANEL_TEXT sat invisible on the
	# dark page with the button pushed off-screen. That blank screen is
	# what the playtest reported as "cannot see the stats page".
	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(CARD_WIDTH, 0.0)
	card.add_theme_stylebox_override(&"panel", CareerTheme.panel_style())
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	centre.add_child(card)

	var inner := MarginContainer.new()
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		inner.add_theme_constant_override(StringName("margin_" + side), 28)
	card.add_child(inner)

	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 18)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(column)

	column.add_child(CareerTheme.label("FULL TIME", SoftBrutalist.SIZE_TITLE,
		CareerTheme.PANEL_TEXT, SoftBrutalist.WEIGHT_HEAVY, 1))
	column.add_child(_build_scoreline())
	# What the match earned (CareerProfile.record_result() notes it on the
	# result); absent on a result from before upgrades existed. Only straight
	# after the match: reopened from the stats page's LAST MATCH, the upgrades
	# may be spent already, and "+5 UPGRADES" would read as five more
	# (Career review finding 4).
	var upgrades := int(_result.get("upgrades", 0))
	if upgrades > 0 and return_scene == DASHBOARD_SCENE:
		column.add_child(CareerTheme.label("+%d UPGRADES — spend them in Edit Player" % upgrades,
			SoftBrutalist.SIZE_LABEL, CareerTheme.POSITIVE, SoftBrutalist.WEIGHT_BOLD, 1))
	for line: Dictionary in _verdict_lines():
		var label := CareerTheme.label(String(line["text"]), line.get("size", SoftBrutalist.SIZE_LABEL),
			line["colour"], line.get("weight", SoftBrutalist.WEIGHT_BOLD), line.get("tracking", 1))
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size.x = CARD_WIDTH - 56.0
		column.add_child(label)
	column.add_child(_build_rule())
	column.add_child(_build_leaderboard("TOP GOALKICKERS", _entries("goals")))
	column.add_child(_build_rule())
	column.add_child(_build_leaderboard("TOP DISPOSALS", _entries("disposals")))
	var offer_export := MatchRecorder.has_match() and return_scene == DASHBOARD_SCENE
	var offer_highlights := Highlights.has_moments() and return_scene == DASHBOARD_SCENE
	if offer_highlights:
		column.add_child(_build_button("WATCH HIGHLIGHTS", _open_highlights, true))
	if offer_export:
		column.add_child(_build_button("EXPORT MATCH DATA", _export))
		column.add_child(_build_button("OPEN FOLDER", MatchRecorder.open_folder))
	column.add_child(_build_button("RETURN TO MENU", _return_to_dashboard))
	_selected = _buttons.size() - 1
	_refresh_buttons()
	if offer_export:
		_status_label = CareerTheme.label("", SoftBrutalist.SIZE_CAPTION, CareerTheme.PANEL_TEXT)
		_status_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		_status_label.custom_minimum_size = Vector2(0.0, 48.0)
		column.add_child(_status_label)
		_update_status()

	# Control legend (hint bar).
	var hints := DeviceHintBar.new()
	# The default label colour is for cream panels; this screen's ground is dark.
	hints.label_colour = CareerTheme.TEXT_MUTED
	column.add_child(hints)
	var choose: Array = [{"keys": "Up / Down", "label": "Move"}] if _buttons.size() > 1 else []
	var choose_pad: Array = [{"keys": "D-pad", "label": "Move"}] if _buttons.size() > 1 else []
	hints.add_theme_constant_override(&"separation", 14)
	hints.set_hint_sets({
		InputManager.Device.KEYBOARD: choose + [{"keys": "Enter", "label": "Select"},
			{"keys": "Esc", "label": "Menu"}]
			+ HighlightsScreen.offer_hints(InputManager.Device.KEYBOARD),
		InputManager.Device.GAMEPAD: choose_pad + [{"keys": "A", "label": "Select"},
			{"keys": "B", "label": "Menu"}]
			+ HighlightsScreen.offer_hints(InputManager.Device.GAMEPAD),
	})


## What the match settled and what it cost: [{text, colour, ...}] under the
## scoreline. Nothing for a plain home-and-away match that left no mark.
func _verdict_lines() -> Array[Dictionary]:
	var lines: Array[Dictionary] = []
	var finals: Dictionary = _result.get("finals", {})
	if not finals.is_empty():
		var round_name := String(finals["round"]).to_upper()
		match String(finals["outcome"]):
			"premiers":
				lines.append({"text": "PREMIERS! YOU WON THE GRAND FINAL", "colour": CareerTheme.POSITIVE})
			"advance":
				lines.append({"text": "THROUGH TO THE %s" % String(finals["next"]).to_upper(),
					"colour": CareerTheme.POSITIVE})
			"runner_up":
				lines.append({"text": "LOST THE GRAND FINAL", "colour": CareerTheme.NEGATIVE})
			_:
				lines.append({"text": "KNOCKED OUT IN THE %s" % round_name, "colour": CareerTheme.NEGATIVE})
		if bool(finals.get("level", false)):
			lines.append({"text": "Level at full time: the higher seed goes through.",
				"colour": CareerTheme.PANEL_TEXT.lightened(0.3), "size": SoftBrutalist.SIZE_CAPTION,
				"weight": SoftBrutalist.WEIGHT_REGULAR, "tracking": 0})
	var body: Dictionary = _result.get("body", {})
	if not body.is_empty():
		if bool(body.get("sat_out", false)):
			var back := String(body.get("recovered", ""))
			lines.append({"text": "YOU SAT THIS ONE OUT, INJURED", "colour": CareerTheme.NEGATIVE})
			if not back.is_empty():
				lines.append({"text": "Your %s has healed: you are back next week." % back.to_lower(),
					"colour": CareerTheme.PANEL_TEXT.lightened(0.3), "size": SoftBrutalist.SIZE_CAPTION,
					"weight": SoftBrutalist.WEIGHT_REGULAR, "tracking": 0})
		else:
			lines.append({"text": "BODY  ·  %d falls, %d knocks  ·  HEALTH %.0f%% → %.0f%%" % [
				int(body.get("falls", 0)), int(body.get("contacts", 0)), float(body.get("health_before", 100.0)),
				float(body.get("health_after", 100.0))],
				"colour": CareerTheme.PANEL_TEXT, "size": SoftBrutalist.SIZE_CAPTION})
			var injury: Dictionary = body.get("injury", {})
			if not injury.is_empty():
				var out := int(injury["games_out"])
				lines.append({"text": "INJURED: %s, out %d game%s" % [String(injury["name"]), out,
					"" if out == 1 else "s"], "colour": CareerTheme.NEGATIVE})
				lines.append({"text": "Open Edit Player and use Recovery to treat it.",
					"colour": CareerTheme.PANEL_TEXT.lightened(0.3), "size": SoftBrutalist.SIZE_CAPTION,
					"weight": SoftBrutalist.WEIGHT_REGULAR, "tracking": 0})
			if bool(body.get("aggravated", false)):
				lines.append({"text": "Playing on made the injury worse.", "colour": CareerTheme.NEGATIVE,
					"size": SoftBrutalist.SIZE_CAPTION})
	return lines


func _build_scoreline() -> Control:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE

	row.add_child(_build_side(CareerProfile.team_name,
		String(_result.get("home_score", "-")), HORIZONTAL_ALIGNMENT_LEFT))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(spacer)
	row.add_child(_build_side(String(_result.get("opponent", "OPPONENT")),
		String(_result.get("away_score", "-")), HORIZONTAL_ALIGNMENT_RIGHT))
	return row


## One team's name over its score, aligned to its own edge of the card.
func _build_side(team: String, score: String, align: HorizontalAlignment) -> Control:
	var side := VBoxContainer.new()
	side.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var name_label := CareerTheme.label(team, SoftBrutalist.SIZE_LABEL,
		CareerTheme.PANEL_TEXT, SoftBrutalist.WEIGHT_BOLD, 1)
	name_label.horizontal_alignment = align
	side.add_child(name_label)
	var score_label := SoftBrutalist.numeric_label(score, SoftBrutalist.SIZE_TITLE,
		CareerTheme.PANEL_TEXT)
	score_label.horizontal_alignment = align
	side.add_child(score_label)
	return side


## The line break between sections: a thin rule in the card's text ink.
func _build_rule() -> Control:
	var rule := ColorRect.new()
	rule.color = Color(CareerTheme.PANEL_TEXT, 0.35)
	rule.custom_minimum_size = Vector2(0.0, 2.0)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rule


func _entries(key: String) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var raw: Variant = _result.get(key, [])
	if raw is Array:
		for entry: Variant in raw:
			if entry is Dictionary:
				entries.append(entry)
	return entries


## `entries` is the saved MatchState.top_goalkickers()/top_disposals()
## {name, value} list — empty for a goalless/disposal-less tally (a
## short headless match, or a side that genuinely never scored), shown
## as a single muted placeholder line rather than an empty-looking gap.
func _build_leaderboard(title: String, entries: Array[Dictionary]) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 4)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE

	column.add_child(CareerTheme.label(title, SoftBrutalist.SIZE_LABEL,
		CareerTheme.PANEL_TEXT, SoftBrutalist.WEIGHT_BOLD, 1))

	if entries.is_empty():
		column.add_child(CareerTheme.label("—", SoftBrutalist.SIZE_BODY,
			CareerTheme.PANEL_TEXT.lightened(0.3)))
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var name_label := CareerTheme.label("%d. %s" % [i + 1, entry["name"]],
			SoftBrutalist.SIZE_BODY, CareerTheme.PANEL_TEXT)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_label)
		row.add_child(CareerTheme.label(str(entry["value"]), SoftBrutalist.SIZE_BODY,
			CareerTheme.PANEL_TEXT, SoftBrutalist.WEIGHT_BOLD))
		column.add_child(row)

	return column


## One full-width button; the selected one is drawn lighter, as the old single
## return button was on hover. `action` runs on a click or on accept.
func _build_button(text: String, action: Callable, accent := false) -> Control:
	var index := _buttons.size()
	var panel := Panel.new()
	panel.custom_minimum_size = Vector2(0.0, 48.0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	panel.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT \
				and _input_ready() and not _busy:
			_selected = index
			_refresh_buttons()
			_press())
	panel.mouse_entered.connect(func() -> void:
		_selected = index
		_refresh_buttons())
	_buttons.append({"panel": panel, "action": action, "accent": accent})

	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(centre)
	centre.add_child(CareerTheme.label(text, SoftBrutalist.SIZE_BODY,
		CareerTheme.TEXT, SoftBrutalist.WEIGHT_BOLD, 1))
	return panel


func _refresh_buttons() -> void:
	for i in _buttons.size():
		# The accent button (WATCH HIGHLIGHTS) is the card's pale ink with a green
		# frame, so it reads as a different kind of button from the three green ones.
		var accent: bool = bool(_buttons[i].get("accent", false))
		var style := CareerTheme.panel_style(CareerTheme.POSITIVE.lightened(0.15), Color.BLACK, 2) \
			if i == _selected else CareerTheme.panel_style(CareerTheme.POSITIVE)
		if accent:
			style = CareerTheme.panel_style(CareerTheme.PANEL_TEXT, CareerTheme.POSITIVE, 3) \
				if i == _selected else CareerTheme.panel_style(CareerTheme.PANEL_TEXT.lightened(0.15),
					CareerTheme.POSITIVE, 2)
		(_buttons[i]["panel"] as Panel).add_theme_stylebox_override(&"panel", style)


func _press() -> void:
	(_buttons[_selected]["action"] as Callable).call()


func _open_highlights() -> void:
	_busy = HighlightsScreen.open_from(scene_file_path)


func _export() -> void:
	MatchRecorder.export_last()
	_awaiting_export = true
	_update_status()


func _update_status() -> void:
	if _status_label != null:
		_status_label.text = MatchRecorder.status_line()
	if _awaiting_export and not MatchRecorder.is_busy():
		_awaiting_export = false
		ExportToast.show_on(self, "MATCH DATA EXPORTED" if MatchRecorder.last_error == OK
			else "EXPORT FAILED")


func _process(delta: float) -> void:
	_elapsed += delta
	_update_status()


func _input_ready() -> bool:
	return _elapsed >= INPUT_GRACE


func _unhandled_input(event: InputEvent) -> void:
	if _busy or not _input_ready():
		return
	if HighlightsScreen.is_open_request(event):
		_busy = HighlightsScreen.open_from(scene_file_path)
		return
	if event.is_action_pressed(&"ui_up") or event.is_action_pressed(&"move_forward"):
		_selected = maxi(_selected - 1, 0)
		_refresh_buttons()
	elif event.is_action_pressed(&"ui_down") or event.is_action_pressed(&"move_back"):
		_selected = mini(_selected + 1, _buttons.size() - 1)
		_refresh_buttons()
	elif is_accept_press(event):
		_press()
	elif event.is_action_pressed(&"pause") or event.is_action_pressed(&"decline") \
			or event.is_action_pressed(&"ui_cancel"):
		_return_to_dashboard()


## A / Enter on any device. 2026-12-28 playtest: "I couldn't ... return to menu at
## end of game" on a controller. ui_accept alone doesn't fire for a pad's A here
## (main_menu.gd and remap_screen.gd already say so), and this screen listened
## to nothing else, so only B / Start (which don't press the highlighted button)
## did anything. `confirm` is the pad's A in project.godot, and the raw A
## press is read too, the way the main menu does.
static func is_accept_press(event: InputEvent) -> bool:
	if event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"confirm"):
		return true
	return event is InputEventJoypadButton and event.is_pressed() \
		and (event as InputEventJoypadButton).button_index == JOY_BUTTON_A


func _return_to_dashboard() -> void:
	if _busy:
		return
	_busy = true
	GameState.career_active = false
	var destination := return_scene
	return_scene = DASHBOARD_SCENE
	SceneWipe.change_scene(destination)
