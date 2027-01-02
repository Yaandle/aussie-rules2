class_name PassLead
extends RefCounted

## Where to aim a disposal at a receiver who is running (2026-12-09, FIFA's
## lead pass). Pure maths, no nodes: the human's assists (PlayerController),
## the AI's passes (AIBrain) and the dev checks all call these, so a lead
## means the same thing everywhere and the board's "completion" number
## measures the same aim the player is given.
##
## The ball takes time to arrive, and the receiver keeps running while it
## does, so the point to aim at is `receiver_pos + receiver_vel * t` where t
## is how long the ball takes to cover the distance to *that* point. That
## depends on itself, so it's iterated three times (it converges: the lead is
## short next to the distance). `delay` is the time before the ball is
## released: the action's wind-up for a human's press, the turn + charge +
## wind-up for an AI kick.
##
## It banks on the receiver holding their current velocity, which is the bet
## a real lead makes: it is capped (PASS_LEAD_MAX_TIME, PASS_LEAD_MAX_DISTANCE),
## it ignores a receiver slower than PASS_LEAD_MIN_SPEED (a standing player is
## passed to where they stand) and it never leads off the ground.

const ITERATIONS := 3

## Tuning.PASS_LEAD_ENABLED and PASS_ASSIST_HANDBALL_BLEND as statics, so a
## dev check can flip them for one run without editing the constants (the
## same shape as AIBrain.use_mark_cue_model). Nothing else writes them.
static var lead_enabled := Tuning.PASS_LEAD_ENABLED
static var handball_blend := Tuning.PASS_ASSIST_HANDBALL_BLEND


## `time_for_distance` takes a flat distance in metres from `from` and
## returns the seconds the ball takes to cover it (handball_time or
## kick_time below). Returns a flat (y = receiver's y) point.
static func lead_point(from: Vector3, receiver_pos: Vector3, receiver_vel: Vector3,
		time_for_distance: Callable, delay := 0.0) -> Vector3:
	var vel := Vector3(receiver_vel.x, 0.0, receiver_vel.z)
	if not lead_enabled or vel.length() < Tuning.PASS_LEAD_MIN_SPEED:
		return receiver_pos
	var point := receiver_pos
	for i in ITERATIONS:
		var flat := Vector3(point.x - from.x, 0.0, point.z - from.z).length()
		var t := minf(delay + float(time_for_distance.call(flat)), Tuning.PASS_LEAD_MAX_TIME)
		point = receiver_pos + vel * t
	var lead := point - receiver_pos
	if lead.length() > Tuning.PASS_LEAD_MAX_DISTANCE:
		point = receiver_pos + lead.normalized() * Tuning.PASS_LEAD_MAX_DISTANCE
	point.x = clampf(point.x, -Tuning.FIELD_HALF_LENGTH, Tuning.FIELD_HALF_LENGTH)
	point.z = clampf(point.z, -Tuning.FIELD_HALF_WIDTH, Tuning.FIELD_HALF_WIDTH)
	return point


## Seconds for a handball to cover `distance` metres along `dir`, thrown by
## a body moving at `carried` (the velocity the throw inherits,
## DISPOSAL_MOMENTUM_TRANSFER of the carrier's). Flat and fast, so drag is
## ignored.
static func handball_time(distance: float, dir: Vector3, carried: Vector3,
		speed := Tuning.HANDBALL_SPEED, angle := Tuning.HANDBALL_ANGLE) -> float:
	var along := speed * cos(deg_to_rad(angle)) \
		+ carried.dot(Vector3(dir.x, 0.0, dir.z).normalized())
	return distance / maxf(along, 4.0)


## Seconds for a kick's flight (`points` from KickTrajectory._simulate, one
## every SIM_STEP_TIME from `origin`) to cover `distance` metres on the
## flat. A kick that comes down short of it reports its whole flight, so the
## lead for a target beyond the kick's reach is the lead it would need at
## the place the ball does come down.
static func kick_time(points: Array[Vector3], origin: Vector3, distance: float) -> float:
	var step := KickTrajectory.SIM_STEP_TIME
	var prev_d := 0.0
	for i in points.size():
		var d := Vector3(points[i].x - origin.x, 0.0, points[i].z - origin.z).length()
		if d >= distance:
			var span := d - prev_d
			var f := 0.0 if span <= 0.0001 else (distance - prev_d) / span
			return (float(i) + f) * step
		prev_d = d
	return float(points.size()) * step
