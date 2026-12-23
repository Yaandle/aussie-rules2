class_name CareerStatsScreen
extends CanvasLayer

## Career mode's VIEW STATS page — reached from the Dashboard. One stat at
## a time (← / → or a click on its tab cycles STATS below), as a
## leaderboard: PLAYER | TOTAL | AVERAGE | GAMES PLAYED (the playtest's own
## words, spelled out rather than AVG / GP), highest total first, your row
## tinted. The card on the left is your own line for that stat, this season
## and across the whole career (CareerProfile.season_stats / career_stats).
## LAST MATCH (Enter/A) opens the full-time card for the most recent match,
## which comes back here.
##
## Two scopes (↑ / ↓ or a click on MY TEAM / LEAGUE):
##   MY TEAM  your squad this season, everyone listed.
##   LEAGUE   the top LEAGUE_ROWS players in the league for the selected stat,
##            across every club (CareerProfile.league_player_rows(): the
##            other clubs' numbers are generated from their results, see
##            CareerLeagueStats). Your player shows only in relation to that
##            top 18: in it, your row is tinted; outside it, your row sits under
##            a divider with your true league rank, and the card says how far
##            behind 18th you are.
##
## A real match adds a box score and a dev-simmed round adds a simulated one
## (F8 on the Dashboard), so the page moves with the ladder either way; every
## player who played gets the game, since there's no interchange bench yet.
## Left-anchored and in CareerTheme, like the Dashboard.

## Tab order. "disposals" is kicks + handballs (CareerProfile.stat_total).
const STATS := [
	{"key": "disposals", "label": "DISPOSALS"},
	{"key": "kicks", "label": "KICKS"},
	{"key": "handballs", "label": "HANDBALLS"},
	{"key": "marks", "label": "MARKS"},
	{"key": "tackles", "label": "TACKLES"},
	{"key": "goals", "label": "GOALS"},
	{"key": "behinds", "label": "BEHINDS"},
	{"key": "hitouts", "label": "HIT-OUTS"},
]

## Widths fit the spelled-out headings: CareerTable clips a cell to its
## column, and the table has ~800 px beside the side column to give.
const COLUMNS := [
	{"label": "", "width": 22.0, "align": HORIZONTAL_ALIGNMENT_RIGHT},
	{"label": "PLAYER", "width": 0.0, "align": HORIZONTAL_ALIGNMENT_LEFT},
	{"label": "TOTAL", "width": 72.0, "align": HORIZONTAL_ALIGNMENT_RIGHT},
	{"label": "AVERAGE", "width": 104.0, "align": HORIZONTAL_ALIGNMENT_RIGHT},
	{"label": "GAMES PLAYED", "width": 148.0, "align": HORIZONTAL_ALIGNMENT_RIGHT},
]

## The league table adds the club column, so PLAYER gives up some width: the
## right-hand column is ~657 px on the 1280 design width, ~580 of it for cells,
## and PLAYER needs ~150 for the longest generated names.
const LEAGUE_COLUMNS := [
	{"label": "", "width": 34.0, "align": HORIZONTAL_ALIGNMENT_RIGHT},
	{"label": "PLAYER", "width": 0.0, "align": HORIZONTAL_ALIGNMENT_LEFT},
	{"label": "TEAM", "width": 136.0, "align": HORIZONTAL_ALIGNMENT_LEFT},
	{"label": "TOTAL", "width": 54.0, "align": HORIZONTAL_ALIGNMENT_RIGHT},
	{"label": "AVERAGE", "width": 78.0, "align": HORIZONTAL_ALIGNMENT_RIGHT},
	{"label": "GAMES PLAYED", "width": 112.0, "align": HORIZONTAL_ALIGNMENT_RIGHT},
]

## The league leaderboard's length: the user's "top 18 players around the
## league for each stats option".
const LEAGUE_ROWS := 18

enum Scope { TEAM, LEAGUE }
const SCOPES := [
	{"scope": Scope.TEAM, "label": "MY TEAM"},
	{"scope": Scope.LEAGUE, "label": "LEAGUE"},
]

const SCREEN_MARGIN_X := SoftBrutalist.SPACE_6
const SCREEN_MARGIN_Y := SoftBrutalist.SPACE_4
const BAND_GAP := SoftBrutalist.SPACE_4
const SIDE_WIDTH := 360.0
## 18 rows have to fit the 720 design height under the tabs.
const ROW_HEIGHT := 26.0
const TAB_HEIGHT := 32.0
const BUTTON_HEIGHT := 44.0

const DASHBOARD_SCENE := "res://scenes/ui/career_dashboard_screen.tscn"
const STATS_SCENE := "res://scenes/ui/career_stats_screen.tscn"
const MATCH_END_SCENE := "res://scenes/ui/career_match_end_screen.tscn"

## Remembered across visits so coming back from LAST MATCH lands on the
## same tab.
static var _stat_index := 0
static var _scope: Scope = Scope.TEAM

var _tabs: Array[PanelContainer] = []
var _scope_tabs: Array[PanelContainer] = []
var _subtitle: Label
var _you_holder: Control
var _table_holder: Control
var _busy := false


func _ready() -> void:
	_build()
	_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if _busy:
		return
	if event.is_action_pressed(&"move_left") or event.is_action_pressed(&"ui_left"):
		_select(_stat_index - 1)
	elif event.is_action_pressed(&"move_right") or event.is_action_pressed(&"ui_right"):
		_select(_stat_index + 1)
	elif event.is_action_pressed(&"move_forward") or event.is_action_pressed(&"ui_up") \
			or event.is_action_pressed(&"move_back") or event.is_action_pressed(&"ui_down"):
		# Two scopes: up or down is the same flip.
		_select_scope(Scope.LEAGUE if _scope == Scope.TEAM else Scope.TEAM)
	elif event.is_action_pressed(&"ui_accept") or event.is_action_pressed(&"confirm"):
		_open_last_match()
	elif event.is_action_pressed(&"pause") or event.is_action_pressed(&"decline"):
		_leave(DASHBOARD_SCENE)


func _select(index: int) -> void:
	_stat_index = posmod(index, STATS.size())
	_refresh()


func _select_scope(scope: Scope) -> void:
	if scope == _scope:
		return
	_scope = scope
	_refresh()


func _open_last_match() -> void:
	if CareerProfile.last_result.is_empty():
		return
	CareerMatchEndScreen.return_scene = STATS_SCENE
	_leave(MATCH_END_SCENE)


func _leave(scene: String) -> void:
	if _busy:
		return
	_busy = true
	SceneWipe.change_scene(scene)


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

	var body := HBoxContainer.new()
	body.add_theme_constant_override(&"separation", int(BAND_GAP))
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(body)
	body.add_child(_build_side_column())

	var right := VBoxContainer.new()
	right.add_theme_constant_override(&"separation", 12)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(right)
	right.add_child(_build_tabs())
	_table_holder = MarginContainer.new()
	_table_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_child(_table_holder)


func _build_side_column() -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 14)
	column.custom_minimum_size.x = SIDE_WIDTH
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE

	column.add_child(CareerTheme.label("SEASON %d · %s" % [CareerProfile.season_index + 1,
		CareerSeason.league_name(CareerProfile.league_index)], SoftBrutalist.SIZE_LABEL,
		CareerTheme.TEXT_MUTED, SoftBrutalist.WEIGHT_BOLD, 1))
	column.add_child(CareerTheme.label("Season Stats", SoftBrutalist.SIZE_TITLE, CareerTheme.TEXT,
		SoftBrutalist.WEIGHT_HEAVY))
	_subtitle = CareerTheme.label("", SoftBrutalist.SIZE_BODY, CareerTheme.TEXT_MUTED)
	column.add_child(_subtitle)

	var scope_row := HBoxContainer.new()
	scope_row.add_theme_constant_override(&"separation", 6)
	scope_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(scope_row)
	for option: Dictionary in SCOPES:
		var tab := _build_tab(String(option["label"]), _select_scope.bind(option["scope"]))
		scope_row.add_child(tab)
		_scope_tabs.append(tab)

	_you_holder = MarginContainer.new()
	_you_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_you_holder)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override(&"separation", 12)
	actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(actions)
	actions.add_child(_build_button("LAST MATCH", not CareerProfile.last_result.is_empty(),
		_open_last_match))
	actions.add_child(_build_button("BACK", true, _leave.bind(DASHBOARD_SCENE)))

	var hints := DeviceHintBar.new()
	# The default label colour is for cream panels; this screen's ground is dark.
	hints.label_colour = CareerTheme.TEXT_MUTED
	column.add_child(hints)
	hints.set_hint_sets({
		InputManager.Device.KEYBOARD: [
			{"keys": "← / →", "label": "Stat"},
			{"keys": "↑ / ↓", "label": "Team / League"},
			{"keys": "Enter", "label": "Last match"},
			{"keys": "Esc", "label": "Back"},
		],
		InputManager.Device.GAMEPAD: [
			{"keys": "D-Pad ↔", "label": "Stat"},
			{"keys": "D-Pad ↕", "label": "Team / League"},
			{"keys": "A", "label": "Last match"},
			{"keys": "B", "label": "Back"},
		],
	})
	return column


## One clickable tab per STATS entry; _refresh() styles the selected one.
func _build_tabs() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 6)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for i in STATS.size():
		var tab := _build_tab(String(STATS[i]["label"]), _select.bind(i))
		row.add_child(tab)
		_tabs.append(tab)
	return row


## A clickable tab: the stat tabs along the top and the MY TEAM / LEAGUE pair
## in the side column. _refresh() styles whichever is selected.
func _build_tab(text: String, on_click: Callable) -> PanelContainer:
	var tab := PanelContainer.new()
	tab.custom_minimum_size.y = TAB_HEIGHT
	tab.mouse_filter = Control.MOUSE_FILTER_STOP
	tab.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tab.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed \
				and event.button_index == MOUSE_BUTTON_LEFT:
			on_click.call())
	var inner := MarginContainer.new()
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right"]:
		inner.add_theme_constant_override(StringName("margin_" + side), 10)
	tab.add_child(inner)
	var label := CareerTheme.label(text, SoftBrutalist.SIZE_CAPTION,
		CareerTheme.TEXT, SoftBrutalist.WEIGHT_BOLD, 1)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	inner.add_child(label)
	return tab


static func _style_tab(tab: PanelContainer, selected: bool) -> void:
	tab.add_theme_stylebox_override(&"panel", CareerTheme.panel_style(
		CareerTheme.PANEL if selected else Color(CareerTheme.PANEL, 0.0), CareerTheme.PANEL, 2))
	var label := tab.get_child(0).get_child(0) as Label
	label.add_theme_color_override(&"font_color",
		CareerTheme.PANEL_TEXT if selected else CareerTheme.TEXT_MUTED)


## A tan tile with a centred label, mouse-clickable when `enabled` — the
## same shape as the Dashboard's action buttons, sized for this column.
func _build_button(text: String, enabled: bool, on_pressed: Callable) -> Control:
	var panel := Panel.new()
	panel.custom_minimum_size = Vector2((SIDE_WIDTH - 12.0) * 0.5, BUTTON_HEIGHT)
	var fill := CareerTheme.PANEL if enabled else CareerTheme.PANEL.darkened(0.35)
	var idle := CareerTheme.panel_style(fill)
	panel.add_theme_stylebox_override(&"panel", idle)
	if enabled:
		var hover := CareerTheme.panel_style(fill.lightened(0.12), CareerTheme.POSITIVE, 2)
		panel.mouse_filter = Control.MOUSE_FILTER_STOP
		panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		panel.gui_input.connect(func(event: InputEvent) -> void:
			if event is InputEventMouseButton and event.pressed \
					and event.button_index == MOUSE_BUTTON_LEFT:
				on_pressed.call())
		panel.mouse_entered.connect(func() -> void: panel.add_theme_stylebox_override(&"panel", hover))
		panel.mouse_exited.connect(func() -> void: panel.add_theme_stylebox_override(&"panel", idle))
	else:
		panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(centre)
	centre.add_child(CareerTheme.label(text, SoftBrutalist.SIZE_LABEL,
		CareerTheme.PANEL_TEXT if enabled else Color(CareerTheme.PANEL_TEXT, 0.5),
		SoftBrutalist.WEIGHT_BOLD, 1))
	return panel


# ── Refresh ──────────────────────────────────────────────────────────

func _refresh() -> void:
	for i in _tabs.size():
		_style_tab(_tabs[i], i == _stat_index)
	for i in _scope_tabs.size():
		_style_tab(_scope_tabs[i], int(SCOPES[i]["scope"]) == _scope)
	var ranking := _ranking()
	_subtitle.text = CareerProfile.team_name if _scope == Scope.TEAM else "%s · %d teams" % [
		CareerSeason.league_name(CareerProfile.league_index), CareerProfile.league_teams.size() + 1]
	_replace(_you_holder, _build_you_card(ranking))
	if _scope == Scope.TEAM:
		_replace(_table_holder, CareerTable.build(COLUMNS, _team_rows(ranking), 0.0, 0, ROW_HEIGHT))
	else:
		_replace(_table_holder, CareerTable.build(LEAGUE_COLUMNS, _league_rows(ranking), 0.0, 0,
			ROW_HEIGHT))


func _replace(holder: Control, content: Control) -> void:
	for child in holder.get_children():
		child.queue_free()
	holder.add_child(content)


func _stat_key() -> String:
	return String(STATS[_stat_index]["key"])


## Your line for the selected stat: this season and the whole career, each
## as total / average / games.
func _build_you_card(ranking: Array) -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override(&"panel", CareerTheme.panel_style())
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var inner := MarginContainer.new()
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		inner.add_theme_constant_override(StringName("margin_" + side), 18)
	card.add_child(inner)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 12)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(column)

	column.add_child(CareerTheme.label("%s — %s" % [CareerProfile.player_name,
		String(STATS[_stat_index]["label"])], SoftBrutalist.SIZE_LABEL, CareerTheme.PANEL_TEXT,
		SoftBrutalist.WEIGHT_BOLD, 1))
	column.add_child(CareerTheme.label(_rank_text(ranking), SoftBrutalist.SIZE_BODY,
		CareerTheme.PANEL_TEXT, SoftBrutalist.WEIGHT_BOLD))
	column.add_child(_line_row("THIS SEASON", CareerProfile.season_line(CareerProfile.player_id)))
	column.add_child(CareerTable.rule(Color(CareerTheme.PANEL_TEXT, 0.25), 1.0))
	column.add_child(_line_row("CAREER", CareerProfile.career_stats))
	return card


## "THIS SEASON" over three big figures: total, average and games.
func _line_row(title: String, line: Dictionary) -> Control:
	var block := VBoxContainer.new()
	block.add_theme_constant_override(&"separation", 2)
	block.mouse_filter = Control.MOUSE_FILTER_IGNORE
	block.add_child(CareerTheme.label(title, SoftBrutalist.SIZE_CAPTION,
		CareerTheme.PANEL_TEXT.lightened(0.3), SoftBrutalist.WEIGHT_BOLD, 1))
	var figures := HBoxContainer.new()
	figures.add_theme_constant_override(&"separation", 24)
	figures.mouse_filter = Control.MOUSE_FILTER_IGNORE
	block.add_child(figures)
	var games := CareerProfile.stat_total(line, "games")
	var total := CareerProfile.stat_total(line, _stat_key())
	for pair: Array in [["TOTAL", "%d" % total], ["AVERAGE", _average(total, games)],
			["GAMES PLAYED", "%d" % games]]:
		var cell := VBoxContainer.new()
		cell.add_theme_constant_override(&"separation", 0)
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(SoftBrutalist.numeric_label(pair[1], SoftBrutalist.SIZE_TITLE,
			CareerTheme.PANEL_TEXT))
		cell.add_child(CareerTheme.label(pair[0], SoftBrutalist.SIZE_CAPTION,
			CareerTheme.PANEL_TEXT.lightened(0.3), SoftBrutalist.WEIGHT_BOLD, 1))
		figures.add_child(cell)
	return block


## Everyone in the selected scope for the selected stat, best first: [{name,
## team, you, total, games, avg}], ties on average, then name. MY TEAM is the
## squad (everyone listed, games or not); LEAGUE is every player in the league,
## so the true rank of anyone is their index here.
func _ranking() -> Array:
	var entries: Array = []
	for row: Dictionary in CareerProfile.league_player_rows():
		if _scope == Scope.TEAM and not bool(row["mine"]):
			continue
		var line: Dictionary = row["line"]
		var games := CareerProfile.stat_total(line, "games")
		var total := CareerProfile.stat_total(line, _stat_key())
		entries.append({"name": String(row["name"]), "team": String(row["team"]),
			"you": bool(row["you"]), "total": total, "games": games,
			"avg": float(total) / games if games > 0 else -1.0})
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["total"] != b["total"]:
			return a["total"] > b["total"]
		if not is_equal_approx(a["avg"], b["avg"]):
			return a["avg"] > b["avg"]
		return String(a["name"]) < String(b["name"]))
	return entries


func _team_rows(ranking: Array) -> Array:
	var rows: Array = []
	for i in ranking.size():
		var e: Dictionary = ranking[i]
		rows.append({"you": e["you"], "cells": ["%d" % (i + 1), e["name"], "%d" % e["total"],
			_average(e["total"], e["games"]), "%d" % e["games"]]})
	return rows


## The top LEAGUE_ROWS players. If you are not one of them your row follows
## under a divider, with your real rank, so you can see where you stand
## without the table growing to the whole league.
func _league_rows(ranking: Array) -> Array:
	var rows: Array = []
	var shown := mini(LEAGUE_ROWS, ranking.size())
	var you_rank := _you_rank(ranking)
	for i in shown:
		rows.append(_league_row(ranking[i], i + 1))
	if you_rank > shown:
		rows.append({"divider": "YOUR PLACE IN THE LEAGUE", "colour": CareerTheme.POSITIVE})
		rows.append(_league_row(ranking[you_rank - 1], you_rank))
	return rows


func _league_row(e: Dictionary, rank: int) -> Dictionary:
	return {"you": e["you"], "cells": ["%d" % rank, e["name"], e["team"], "%d" % e["total"],
		_average(e["total"], e["games"]), "%d" % e["games"]]}


## 1-based place of your player in `ranking` (0 if not in it).
func _you_rank(ranking: Array) -> int:
	for i in ranking.size():
		if bool(ranking[i]["you"]):
			return i + 1
	return 0


## "League rank 14th · 3 behind 18th" / "Team rank 2nd". Outside the top 18 the
## gap is in the stat itself, to the player holding 18th.
func _rank_text(ranking: Array) -> String:
	var rank := _you_rank(ranking)
	if rank == 0:
		return ""
	if _scope == Scope.TEAM:
		return "Team rank %s of %d" % [CareerSeason.ordinal(rank), ranking.size()]
	if rank == 1:
		return "Leading the league"
	if rank <= LEAGUE_ROWS:
		return "League rank %s" % CareerSeason.ordinal(rank)
	var gap := int(ranking[LEAGUE_ROWS - 1]["total"]) - int(ranking[rank - 1]["total"])
	return "League rank %s  ·  %d behind %s" % [CareerSeason.ordinal(rank), maxi(gap, 0),
		CareerSeason.ordinal(LEAGUE_ROWS)]


static func _average(total: int, games: int) -> String:
	return "%.1f" % (float(total) / games) if games > 0 else "—"
