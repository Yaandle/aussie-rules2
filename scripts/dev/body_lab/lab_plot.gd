class_name LabPlot
extends Control

## The Body Lab's strip of plots (docs/MOTOR_CONTROL_AUDIT.md, Phase 1): the
## channels BodyTelemetry records, one small plot each, time across, with the
## carrier in rust and the tackler in blue. The contact is a vertical rule, a
## landing a small diamond, and the review cursor a dark line you can click or
## drag to move (the lab puts the skin, the overlays and the numbers back to that
## tick). A pinned reference run draws behind in grey, lined up at its contact:
## pin a run, change a number or the tick rate, and the two lie on each other.
##
## Time is in seconds since the run began, not ticks, so a 60 Hz run and a 240 Hz
## one share an axis. It only reads telemetry; the lab owns the cursor.

signal scrubbed(tick: int)

## [caption, unit, channel, zero line?]
const ROWS := [
	["MARGIN", "m", "margin", true],
	["LEAN", "°", "lean", false],
	["HIPS", "m", "hips", false],
	["SPIN", "rad/s", "spin", false],
]
const MIN_SPAN := 4.0
const LABEL_WIDTH := 64.0
const PAD := 8.0
const ROW_GAP := 4.0

var run: ScenarioRunner.Run
var cursor := -1
## {"label", "dt", "hit", "c": {channel: Array}, "t": {...}}, or empty.
var reference := {}

var _span := MIN_SPAN


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(300.0, 150.0)


## What a reference keeps of a run: the plotted channels of each body and where
## its contact was.
static func capture(for_run: ScenarioRunner.Run, label: String) -> Dictionary:
	var out := {"label": label}
	for tag: StringName in for_run.actors():
		var tel := for_run.telemetry[tag] as BodyTelemetry
		var channels := {}
		for row: Array in ROWS:
			channels[row[2]] = (tel.channels[row[2]] as Array).duplicate()
		out[String(tag)] = channels
		out["dt"] = tel.dt
	out["hit"] = for_run.hit_tick
	return out


func _gui_input(event: InputEvent) -> void:
	if run == null:
		return
	var motion := event as InputEventMouseMotion
	var button := event as InputEventMouseButton
	if (button != null and button.button_index == MOUSE_BUTTON_LEFT and button.pressed) \
			or (motion != null and (motion.button_mask & MOUSE_BUTTON_MASK_LEFT)):
		var x := (button.position.x if button != null else motion.position.x)
		var plot_left := PAD + LABEL_WIDTH
		var plot_width := size.x - plot_left - PAD
		var seconds := clampf((x - plot_left) / plot_width, 0.0, 1.0) * _span
		var dt := (run.telemetry[&"c"] as BodyTelemetry).dt
		scrubbed.emit(roundi(seconds / dt))
		accept_event()


func _draw() -> void:
	var back := Color(RetroWindow.PANEL).darkened(0.18)
	draw_rect(Rect2(Vector2.ZERO, size), back)
	draw_rect(Rect2(Vector2.ZERO, size), RetroWindow.BORDER, false, 2.0)
	if run == null:
		return
	var carrier := run.telemetry[&"c"] as BodyTelemetry
	var dt := carrier.dt
	_span = maxf(MIN_SPAN, carrier.ticks * dt)
	var font := UIStyle.dev_mono_font()
	var row_height := (size.y - PAD * 2.0 - ROW_GAP * (ROWS.size() - 1)) / float(ROWS.size())
	var plot_left := PAD + LABEL_WIDTH
	var plot_width := size.x - plot_left - PAD
	var hit_time := run.hit_tick * dt if run.hit_tick >= 0 else -1.0

	for i in ROWS.size():
		var row: Array = ROWS[i]
		var top := PAD + i * (row_height + ROW_GAP)
		var area := Rect2(plot_left, top, plot_width, row_height)
		draw_rect(area, Color(1.0, 1.0, 1.0, 0.35))
		var bounds := _range_of(row[2], row[3])
		draw_string(font, Vector2(PAD, top + 13.0), row[0], HORIZONTAL_ALIGNMENT_LEFT, LABEL_WIDTH, 12,
			UIStyle.TEXT_CAPTION)
		draw_string(font, Vector2(PAD, top + 27.0), row[1], HORIZONTAL_ALIGNMENT_LEFT, LABEL_WIDTH, 11,
			UIStyle.TEXT_CAPTION)
		draw_string(font, Vector2(plot_left + 3.0, top + 11.0), "%.1f" % bounds.y, HORIZONTAL_ALIGNMENT_LEFT, -1, 10,
			Color(UIStyle.TEXT_CAPTION, 0.8))
		draw_string(font, Vector2(plot_left + 3.0, top + row_height - 3.0), "%.1f" % bounds.x,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(UIStyle.TEXT_CAPTION, 0.8))
		if row[3] and bounds.x < 0.0 and bounds.y > 0.0:
			var zero_y := _y_of(0.0, bounds, area)
			draw_line(Vector2(area.position.x, zero_y), Vector2(area.end.x, zero_y), Color(0, 0, 0, 0.35), 1.0)
		if not reference.is_empty():
			_draw_reference(row[2], bounds, area, hit_time)
		_draw_channel(carrier.channels[row[2]], dt, bounds, area, BodyLab.CARRIER_COLOUR)
		if run.telemetry.has(&"t"):
			_draw_channel((run.telemetry[&"t"] as BodyTelemetry).channels[row[2]], dt, bounds, area,
				BodyLab.TACKLER_COLOUR)
		if hit_time >= 0.0:
			var hx := plot_left + hit_time / _span * plot_width
			draw_line(Vector2(hx, top), Vector2(hx, top + row_height), Color(BodyLab.CARRIER_COLOUR, 0.7), 1.0)
		for event in carrier.events:
			if event.kind == "landing":
				var lx := plot_left + float(event.tick) * dt / _span * plot_width
				draw_rect(Rect2(lx - 2.0, top + row_height - 6.0, 4.0, 4.0), BodyLab.CARRIER_COLOUR)
		if cursor >= 0:
			var cx := plot_left + cursor * dt / _span * plot_width
			draw_line(Vector2(cx, top), Vector2(cx, top + row_height), UIStyle.TEXT_PRIMARY, 2.0)
	var live_x := plot_left + (carrier.ticks - 1) * dt / _span * plot_width
	draw_line(Vector2(live_x, PAD), Vector2(live_x, size.y - PAD), Color(0, 0, 0, 0.18), 1.0)
	var caption := "%.1f s" % _span
	draw_string(font, Vector2(size.x - PAD - 40.0, size.y - 2.0), caption, HORIZONTAL_ALIGNMENT_RIGHT, 40.0, 10,
		Color(UIStyle.TEXT_CAPTION, 0.8))
	if not reference.is_empty():
		draw_string(font, Vector2(plot_left + 70.0, size.y - 2.0), "grey: %s" % reference.label,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(UIStyle.TEXT_CAPTION, 0.9))


func _draw_channel(values: Array, dt: float, bounds: Vector2, area: Rect2, colour: Color) -> void:
	var points := PackedVector2Array()
	var last_x := -1000.0
	for i in values.size():
		var v: float = values[i]
		if is_nan(v):
			_flush(points, colour)
			points = PackedVector2Array()
			continue
		var x := area.position.x + float(i) * dt / _span * area.size.x
		if x - last_x < 0.5 and i < values.size() - 1:
			continue
		last_x = x
		points.append(Vector2(x, _y_of(v, bounds, area)))
	_flush(points, colour)


func _draw_reference(channel: String, bounds: Vector2, area: Rect2, hit_time: float) -> void:
	var ref_dt: float = reference.dt
	var shift := 0.0
	if hit_time >= 0.0 and int(reference.hit) >= 0:
		shift = hit_time - float(reference.hit) * ref_dt
	for tag in ["c", "t"]:
		if not reference.has(tag):
			continue
		var values: Array = reference[tag][channel]
		var points := PackedVector2Array()
		for i in values.size():
			var v: float = values[i]
			if is_nan(v):
				_flush(points, Color(0.45, 0.45, 0.45, 0.8))
				points = PackedVector2Array()
				continue
			var x := area.position.x + (float(i) * ref_dt + shift) / _span * area.size.x
			if x < area.position.x or x > area.end.x:
				continue
			points.append(Vector2(x, _y_of(v, bounds, area)))
		_flush(points, Color(0.45, 0.45, 0.45, 0.8))


func _flush(points: PackedVector2Array, colour: Color) -> void:
	if points.size() >= 2:
		draw_polyline(points, colour, 1.5)


static func _y_of(value: float, bounds: Vector2, area: Rect2) -> float:
	var span := maxf(bounds.y - bounds.x, 1e-6)
	return area.end.y - clampf((value - bounds.x) / span, 0.0, 1.0) * area.size.y


## The vertical bounds of one channel over both bodies and the reference,
## padded, and always reaching zero when `include_zero`.
func _range_of(channel: String, include_zero: bool) -> Vector2:
	var low := INF
	var high := -INF
	var sources: Array = [(run.telemetry[&"c"] as BodyTelemetry).channels[channel]]
	if run.telemetry.has(&"t"):
		sources.append((run.telemetry[&"t"] as BodyTelemetry).channels[channel])
	for tag in ["c", "t"]:
		if reference.has(tag):
			sources.append(reference[tag][channel])
	for values: Array in sources:
		for v: float in values:
			if not is_nan(v):
				low = minf(low, v)
				high = maxf(high, v)
	if low == INF:
		return Vector2(0.0, 1.0)
	if include_zero:
		low = minf(low, 0.0)
		high = maxf(high, 0.0)
	var pad := maxf((high - low) * 0.08, 0.05)
	# A channel that can't go negative (a height, a spin, a lean) isn't padded below zero.
	var floor_at := maxf(low - pad, 0.0) if low >= 0.0 else low - pad
	return Vector2(floor_at, high + pad)
