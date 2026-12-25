class_name CareerSeasonSummaryScreen
extends CanvasLayer

## End of a Career season — reached from the Dashboard's SEASON COMPLETE
## card (once the finals, if the league has them, are played too: the
## premiership, or how your finals went, sits under the title and a flag
## earns the move up whatever the ladder said). Left-anchored like the
## Dashboard: where you finished, what it means, your record, the final
## ladder, and the seasons before this one.
##
## What happens next is the player's choice (docs/CAREER_AUDIT.md, "Season
## choices"):
##   * the outcome chip(s) under the title are real buttons. A promotion
##     earned (top places AND a winning record, CareerProfile.promotion_
##     earned()) shows two — "PROMOTED TO X" moves you up to a new club, and
##     "ANOTHER SEASON IN Y" stays put. A finish that did not earn it shows
##     the stay chip alone: you play the grade again.
##   * START SEASON N takes the first path on offer (the move up, if you
##     earned it), the same as pressing the first chip.
##   * RETIRE ends the career (after a confirm) and cuts to the Retirement
##     screen. It is always on offer at a season's end, not only at the top.
## Esc/B goes back without doing any of it, so the summary can be read again.
##
## The right column never runs off the bottom: the seasons-so-far list is a
## scroll area that takes whatever height is left, so a long career (nine
## seasons in the playtest that found this) scrolls instead of clipping, and
## the hint bar stays pinned under it. The list is focusable so a pad can
## scroll it with up/down once it has run through the buttons above.

const SCREEN_MARGIN_X := SoftBrutalist.SPACE_6
const SCREEN_MARGIN_Y := SoftBrutalist.SPACE_4
const BAND_GAP := SoftBrutalist.SPACE_4
const LADDER_WIDTH := 560.0
const SIDE_WIDTH := 420.0
const BUTTON_HEIGHT := 50.0
const HISTORY_STEP := 44
const HISTORY_MIN_HEIGHT := 70.0
const DASHBOARD_SCENE := "res://scenes/ui/career_dashboard_screen.tscn"
const RETIREMENT_SCENE := "res://scenes/ui/career_retirement_screen.tscn"

var _busy := false
## Chips along the title, in focus order (left to right).
var _chips: Array[Control] = []
var _start_button: Control
var _retire_button: Control
var _history_scroll: ScrollContainer
var _confirm_overlay: Control
var _confirm_cancel_button: Control


func _ready() -> void:
	if CareerProfile.retired:
		SceneWipe.change_scene.call_deferred(RETIREMENT_SCENE)
		return
	if not CareerProfile.season_over():
		# Nothing to summarise (reached by hand mid-season, or the finals are still to be
		# played) — go home.
		SceneWipe.change_scene.call_deferred(DASHBOARD_SCENE)
		return
	_build()


func _unhandled_input(event: InputEvent) -> void:
	if _busy:
		return
	if event.is_action_pressed(&"pause") or event.is_action_pressed(&"decline"):
		if is_instance_valid(_confirm_overlay) and _confirm_overlay.visible:
			_close_retire_confirm()
		else:
			_go(DASHBOARD_SCENE)
	elif (event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"confirm")) \
			and get_viewport().gui_get_focus_owner() == null \
			and not (is_instance_valid(_confirm_overlay) and _confirm_overlay.visible):
		# Nothing focused (a click on the background dropped it): Enter still
		# starts the season rather than doing nothing.
		_start_season(_default_move_up())


func _go(scene: String) -> void:
	if _busy:
		return
	_busy = true
	SceneWipe.change_scene(scene)


## `move_up` is honoured only when a promotion was earned; the profile
## makes the same check, so a stale chip can never skip a grade unearned.
func _start_season(move_up: bool) -> void:
	if _busy:
		return
	CareerProfile.start_next_season(move_up)
	_go(DASHBOARD_SCENE)


func _default_move_up() -> bool:
	return CareerProfile.season_outcome() == CareerProfile.OUTCOME_PROMOTED


func _retire() -> void:
	if _busy:
		return
	CareerProfile.retire()
	_go(RETIREMENT_SCENE)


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

	column.add_child(_build_header())

	var body := HBoxContainer.new()
	body.add_theme_constant_override(&"separation", int(BAND_GAP))
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(body)

	var cut := 1 if CareerSeason.is_top_league(CareerProfile.league_index) \
		else Tuning.CAREER_PROMOTION_PLACES
	var ladder := CareerLadderTable.build(CareerProfile.ladder(), LADDER_WIDTH, cut)
	ladder.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	body.add_child(ladder)
	body.add_child(_build_side_column())

	_wire_focus()
	_start_button.grab_focus.call_deferred()


## "SEASON 1 · JUNIORS U18s · Club" over "Finished 2nd" and the outcome chips,
## your record, and one line on why it came out that way.
func _build_header() -> Control:
	var header := VBoxContainer.new()
	header.add_theme_constant_override(&"separation", 8)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE

	header.add_child(CareerTheme.label("SEASON %d · %s · %s" % [CareerProfile.season_index + 1,
		CareerSeason.league_name(CareerProfile.league_index), CareerProfile.team_name],
		SoftBrutalist.SIZE_LABEL, CareerTheme.TEXT_MUTED, SoftBrutalist.WEIGHT_BOLD, 1))

	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override(&"separation", int(SoftBrutalist.SPACE_3))
	title_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(title_row)
	var title := "Premiers!" if CareerProfile.is_premier() \
		else "Finished %s" % CareerSeason.ordinal(CareerProfile.ladder_position())
	title_row.add_child(CareerTheme.label(title, SoftBrutalist.SIZE_TITLE, CareerTheme.TEXT,
		SoftBrutalist.WEIGHT_HEAVY))
	var chip_row := HBoxContainer.new()
	chip_row.add_theme_constant_override(&"separation", 10)
	chip_row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	chip_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_row.add_child(chip_row)
	for option: Dictionary in _outcome_options():
		var chip := CareerButton.chip(String(option["text"]),
			_start_season.bind(bool(option["move_up"])), bool(option["good"]))
		chip_row.add_child(chip)
		_chips.append(chip)

	var row: Dictionary = CareerProfile.ladder()[CareerProfile.ladder_position() - 1]
	var record := "W%d  ·  L%d  ·  D%d  ·  %.1f%%  ·  %d points" % [
		row["won"], row["lost"], row["drawn"], row["percentage"], row["points"]]
	if CareerProfile.finals_size() >= 2:
		record = "Finished %s  ·  %s" % [CareerSeason.ordinal(CareerProfile.ladder_position()), record] \
			if CareerProfile.is_premier() else record
	header.add_child(CareerTheme.label(record, SoftBrutalist.SIZE_BODY, CareerTheme.TEXT_MUTED))
	var finals_line := _finals_text()
	if not finals_line.is_empty():
		header.add_child(CareerTheme.label(finals_line, SoftBrutalist.SIZE_BODY, CareerTheme.TEXT,
			SoftBrutalist.WEIGHT_BOLD))
	header.add_child(CareerTheme.label(_verdict_text(row), SoftBrutalist.SIZE_BODY,
		CareerTheme.TEXT_MUTED))
	return header


## The paths on offer as chips: [{text, move_up, good}], the one START takes
## first. A promotion earned offers the move and staying; anything else
## offers staying (the champions of the top league get a green chip, since
## there is only one road and it is a good one).
func _outcome_options() -> Array[Dictionary]:
	var league := CareerProfile.league_index
	var options: Array[Dictionary] = []
	match CareerProfile.season_outcome():
		CareerProfile.OUTCOME_PROMOTED:
			options.append({"text": CareerProfile.season_outcome_text(), "move_up": true, "good": true})
			options.append({"text": "Another season in %s" % CareerSeason.league_name(league),
				"move_up": false, "good": false})
		CareerProfile.OUTCOME_CHAMPIONS:
			options.append({"text": CareerProfile.season_outcome_text(), "move_up": false, "good": true})
		_:
			options.append({"text": CareerProfile.season_outcome_text(), "move_up": false, "good": false})
	return options


## How the finals went, in one line ("" for a league with none).
static func _finals_text() -> String:
	var result: Dictionary = CareerProfile.finals_result()
	match String(result["result"]):
		"premiers":
			return "Finals: you won the Grand Final"
		"runner_up":
			return "Finals: lost the Grand Final"
		"eliminated":
			return "Finals: knocked out in the %s" % result["round"]
		"missed":
			return "Finals: missed out, the top %d play" % CareerProfile.finals_size()
	return ""


## Why the season came out the way it did, in one line.
func _verdict_text(row: Dictionary) -> String:
	var league := CareerProfile.league_index
	match CareerProfile.season_outcome():
		CareerProfile.OUTCOME_PROMOTED:
			if CareerProfile.is_premier():
				return "The flag earns a move up. Take it, or stay and defend it in %s." \
					% CareerSeason.league_name(league)
			return "You earned a move up. Take it, or stay and play another season in %s." \
				% CareerSeason.league_name(league)
		CareerProfile.OUTCOME_CHAMPIONS:
			return "You are at the top of the pathway. Defend it, or hang up the boots."
	if CareerSeason.is_top_league(league):
		return "%s Another season, another go." % CareerProfile.promotion_rule_text()
	var won := int(row["won"])
	var played := maxi(1, int(row["played"]))
	if CareerProfile.ladder_position() <= Tuning.CAREER_PROMOTION_PLACES:
		return "Top %d, but %d wins from %d is not a winning record, so it is another season in %s." % [
			Tuning.CAREER_PROMOTION_PLACES, won, played, CareerSeason.league_name(league)]
	return "%s Another season to earn it." % CareerProfile.promotion_rule_text()


## What next season is, the buttons, past seasons and the hint bar.
func _build_side_column() -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 12)
	column.custom_minimum_size.x = SIDE_WIDTH
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE

	column.add_child(CareerTheme.label("YOUR SEASON", SoftBrutalist.SIZE_LABEL, CareerTheme.TEXT,
		SoftBrutalist.WEIGHT_BOLD, 1))
	column.add_child(_wrapped(_your_season_text()))

	column.add_child(CareerTheme.label("NEXT SEASON", SoftBrutalist.SIZE_LABEL, CareerTheme.TEXT,
		SoftBrutalist.WEIGHT_BOLD, 1))
	column.add_child(_wrapped(_next_season_text()))

	_start_button = CareerButton.build(_start_text(), &"play", _start_season.bind(_default_move_up()),
		Vector2(SIDE_WIDTH, BUTTON_HEIGHT), CareerButton.Kind.GREEN)
	column.add_child(_start_button)
	_retire_button = CareerButton.build("RETIRE FROM FOOTBALL", &"exit", _open_retire_confirm,
		Vector2(SIDE_WIDTH, BUTTON_HEIGHT - 8.0), CareerButton.Kind.GHOST)
	column.add_child(_retire_button)

	if not CareerProfile.season_history.is_empty():
		var gap := Control.new()
		gap.custom_minimum_size.y = 2.0
		gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(gap)
		column.add_child(CareerTheme.label("CAREER SO FAR", SoftBrutalist.SIZE_LABEL, CareerTheme.TEXT,
			SoftBrutalist.WEIGHT_BOLD, 1))
		column.add_child(_build_history())
	else:
		# Keeps the hint bar pinned to the bottom with nothing to scroll.
		var spacer := Control.new()
		spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(spacer)

	var hints := DeviceHintBar.new()
	# The default label colour is for cream panels; this screen's ground is dark.
	hints.label_colour = CareerTheme.TEXT_MUTED
	column.add_child(hints)
	hints.set_hint_sets({
		InputManager.Device.KEYBOARD: [
			{"keys": "Arrows", "label": "Select"},
			{"keys": "Enter", "label": "Confirm"},
			{"keys": "Esc", "label": "Back"},
		],
		InputManager.Device.GAMEPAD: [
			{"keys": "D-Pad", "label": "Select"},
			{"keys": "A", "label": "Confirm"},
			{"keys": "B", "label": "Back"},
		],
	})
	return column


static func _wrapped(text: String) -> Label:
	var label := CareerTheme.label(text, SoftBrutalist.SIZE_BODY, CareerTheme.TEXT_MUTED)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = 10.0
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


## The seasons so far, newest first, in a scroll area that takes the height
## the column has left (so it can never push the hint bar off the bottom).
func _build_history() -> Control:
	_history_scroll = ScrollContainer.new()
	_history_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_history_scroll.custom_minimum_size.y = HISTORY_MIN_HEIGHT
	_history_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# Hidden bar, as on the roster page: the wheel and up/down scroll it.
	_history_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_history_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	_history_scroll.focus_mode = Control.FOCUS_ALL
	_history_scroll.add_theme_stylebox_override(&"focus",
		CareerTheme.panel_style(Color(0.0, 0.0, 0.0, 0.0), CareerTheme.TEXT_MUTED, 1))
	_history_scroll.gui_input.connect(_on_history_input)

	var rows := VBoxContainer.new()
	rows.add_theme_constant_override(&"separation", 4)
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_history_scroll.add_child(rows)
	for i in range(CareerProfile.season_history.size() - 1, -1, -1):
		var entry: Dictionary = CareerProfile.season_history[i]
		rows.add_child(_wrapped(_history_text(entry)))
	return _history_scroll


static func _history_text(entry: Dictionary) -> String:
	var text := "Season %d  ·  %s  ·  %s  ·  W%d L%d" % [
		entry["season"], entry["league"], CareerSeason.ordinal(int(entry["position"])),
		entry["won"], entry["lost"]]
	if bool(entry.get("premier", false)):
		text += "  ·  premiers"
	if bool(entry.get("moved_up", false)):
		text += "  ·  moved up"
	return text


## Up/down scroll the list while it has focus, handing focus back up the
## column at the top (and stopping at the bottom).
func _on_history_input(event: InputEvent) -> void:
	var down := event.is_action_pressed(&"ui_down")
	var up := event.is_action_pressed(&"ui_up")
	if not (down or up):
		return
	var bar := _history_scroll.get_v_scroll_bar()
	var limit := maxi(0, int(bar.max_value - _history_scroll.size.y))
	if down:
		_history_scroll.scroll_vertical = mini(limit, _history_scroll.scroll_vertical + HISTORY_STEP)
		_history_scroll.accept_event()
	elif _history_scroll.scroll_vertical > 0:
		_history_scroll.scroll_vertical = maxi(0, _history_scroll.scroll_vertical - HISTORY_STEP)
		_history_scroll.accept_event()


## Chips left/right, then down through START and RETIRE to the history list.
func _wire_focus() -> void:
	for i in _chips.size():
		var chip: Control = _chips[i]
		chip.focus_neighbor_left = chip.get_path_to(_chips[maxi(i - 1, 0)])
		chip.focus_neighbor_right = chip.get_path_to(_chips[mini(i + 1, _chips.size() - 1)])
		chip.focus_neighbor_top = chip.get_path_to(chip)
		chip.focus_neighbor_bottom = chip.get_path_to(_start_button)
	var stack: Array = [_start_button, _retire_button]
	if _history_scroll != null:
		stack.append(_history_scroll)
	for i in stack.size():
		var control: Control = stack[i]
		control.focus_neighbor_left = control.get_path_to(control)
		control.focus_neighbor_right = control.get_path_to(control)
		control.focus_neighbor_top = control.get_path_to(stack[i - 1] if i > 0
			else (_chips[0] if not _chips.is_empty() else control))
		control.focus_neighbor_bottom = control.get_path_to(stack[mini(i + 1, stack.size() - 1)])


func _start_text() -> String:
	var text := "START SEASON %d" % (CareerProfile.season_index + 2)
	if CareerProfile.season_outcome() == CareerProfile.OUTCOME_PROMOTED:
		text += "  ·  MOVE UP"
	return text


## Games, disposals (and a game), goals and tackles from your season_stats
## line. A dev-simmed season carries simulated numbers (CareerLeagueStats),
## so this reads like a played one; a season with no line at all says so.
func _your_season_text() -> String:
	var line := CareerProfile.season_line(CareerProfile.player_id)
	var games := CareerProfile.stat_total(line, "games")
	if games == 0:
		return "No matches played this season."
	var disposals := CareerProfile.stat_total(line, "disposals")
	return "%s  ·  %s (%.1f a game)  ·  %s  ·  %s" % [_count(games, "game"),
		_count(disposals, "disposal"), float(disposals) / games,
		_count(CareerProfile.stat_total(line, "goals"), "goal"),
		_count(CareerProfile.stat_total(line, "tackles"), "tackle")]


static func _count(n: int, word: String) -> String:
	return "%d %s%s" % [n, word, "" if n == 1 else "s"]


func _next_season_text() -> String:
	var league := CareerProfile.league_index
	match CareerProfile.season_outcome():
		CareerProfile.OUTCOME_PROMOTED:
			return ("Move up to %s with a new club and a stronger league, or stay with %s and go " \
				+ "again. Your choice.") % [CareerSeason.league_name(league + 1), CareerProfile.team_name]
		CareerProfile.OUTCOME_CHAMPIONS:
			return "Top of the pathway. Same club, same league: defend it."
	return "Same club, same league, a fresh draw. %s" % CareerProfile.promotion_rule_text()


# ── Retire confirm ───────────────────────────────────────────────────

func _open_retire_confirm() -> void:
	if _confirm_overlay == null:
		_confirm_overlay = _build_retire_confirm()
		add_child(_confirm_overlay)
	move_child(_confirm_overlay, get_child_count() - 1)
	_confirm_overlay.visible = true
	_confirm_cancel_button.grab_focus.call_deferred()


func _close_retire_confirm() -> void:
	_confirm_overlay.visible = false
	if is_instance_valid(_retire_button):
		_retire_button.grab_focus.call_deferred()


## "Retire?" over a near-opaque scrim, CANCEL focused by default so a stray A
## cannot end a career. Focus is pinned to the two buttons (the focus search
## ignores the scrim and would otherwise walk onto the page behind).
func _build_retire_confirm() -> Control:
	var scrim := Panel.new()
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.add_theme_stylebox_override(&"panel",
		CareerTheme.panel_style(Color(CareerTheme.BACKGROUND, 0.94)))
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP

	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scrim.add_child(centre)

	var card := PanelContainer.new()
	card.add_theme_stylebox_override(&"panel",
		CareerTheme.panel_style(CareerTheme.BACKGROUND, CareerTheme.PANEL, 2))
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	centre.add_child(card)

	var inner := MarginContainer.new()
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		inner.add_theme_constant_override(StringName("margin_" + side), 28)
	card.add_child(inner)

	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 16)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(column)

	column.add_child(CareerTheme.label("RETIRE FROM FOOTBALL?", SoftBrutalist.SIZE_LABEL,
		CareerTheme.TEXT, SoftBrutalist.WEIGHT_BOLD, 1))
	var seasons := CareerProfile.season_history.size() + 1
	var body := CareerTheme.label(
		"%s's career ends here, after %d season%s. You can look back over it, then start a new career." \
			% [CareerProfile.player_name, seasons, "" if seasons == 1 else "s"],
		SoftBrutalist.SIZE_BODY, CareerTheme.TEXT_MUTED)
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size.x = 420.0
	column.add_child(body)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override(&"separation", int(SoftBrutalist.SPACE_2))
	actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(actions)
	_confirm_cancel_button = CareerButton.build("Cancel", &"arrow_left", _close_retire_confirm,
		Vector2(200.0, 48.0))
	actions.add_child(_confirm_cancel_button)
	var retire_button := CareerButton.build("Retire", &"exit", _retire, Vector2(200.0, 48.0),
		CareerButton.Kind.GHOST)
	actions.add_child(retire_button)
	for pair: Array in [[_confirm_cancel_button, retire_button], [retire_button, _confirm_cancel_button]]:
		var button: Control = pair[0]
		var other: NodePath = button.get_path_to(pair[1])
		var own: NodePath = button.get_path_to(button)
		button.focus_neighbor_left = other
		button.focus_neighbor_right = other
		button.focus_neighbor_top = own
		button.focus_neighbor_bottom = own
		button.focus_next = other
		button.focus_previous = other
	return scrim
