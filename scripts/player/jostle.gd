class_name Jostle
extends RefCounted

## LT in a marking contest (playtest 2027-01-02: "it should sort of gravitate to
## opposition player like they are fighting for position, so shoulder to shoulder,
## or ... putting hands in back of player, or ... back up into it and push back,
## similar to posting up on 2k").
##
## Pure maths, no state and no nodes moved: where the fight is, who it is with,
## which side of him this body is on, where it wants to stand, and which of the
## two is winning the push. PlayerController owns the state and moves the bodies.
## Nothing here rolls a die (RULES_REFERENCE.md §3): the stronger drive moves the
## pair, and the marking contest that follows reads where the bodies ended up.

## Where this body is on the man it is wrestling. FRONT: between him and the ball,
## backing into him. BEHIND: him between this body and the ball, hands in his back.
enum Spot { NONE, SIDE, BEHIND, FRONT }


## The other body's spot in the same pairing.
static func mirror(spot: Spot) -> Spot:
	match spot:
		Spot.FRONT:
			return Spot.BEHIND
		Spot.BEHIND:
			return Spot.FRONT
		_:
			return spot


## The point the two are fighting for, flat, or null when there's no marking
## contest: a kick in the air coming down near `me`, or a kick being lined up far
## enough away that it will be a mark.
static func contest_point(me: Vector3, ball: Ball, carrier: PlayerController) -> Variant:
	if ball == null:
		return null
	if ball.is_kick_flight():
		var drop := ball.predicted_landing_position(Tuning.JOSTLE_CONTEST_HEIGHT)
		drop.y = 0.0
		if _flat(drop - me).length() <= Tuning.JOSTLE_BALL_RADIUS:
			return drop
		return null
	if carrier != null and carrier.is_kick_aiming():
		var from := carrier.global_position
		from.y = 0.0
		if _flat(from - me).length() >= Tuning.JOSTLE_KICK_MIN_RANGE:
			return from
	return null


## The man to wrestle: the nearest opponent on their feet within reach of `me`,
## the one already held kept until he gets clear.
static func pick_partner(me: PlayerController, held: PlayerController) -> PlayerController:
	if usable(held, me) and _flat(held.global_position - me.global_position).length() \
			<= Tuning.JOSTLE_BREAK_RANGE:
		return held
	var best: PlayerController = null
	var best_distance := Tuning.JOSTLE_ENGAGE_RANGE
	for other in PlayerRegistry.all():
		if not usable(other, me):
			continue
		var distance := _flat(other.global_position - me.global_position).length()
		if distance < best_distance:
			best_distance = distance
			best = other
	return best


static func usable(other: PlayerController, me: PlayerController) -> bool:
	return is_instance_valid(other) and other != me and other.team != me.team \
		and not other.is_ragdolled() and not other.is_carrying()


## Which side of `them` the body at `me` is on, looking toward the contest point.
## `held` keeps the last answer until the new one is clearly true, so a pair
## standing on the line between two spots doesn't flicker.
static func classify(me: Vector3, them: Vector3, point: Vector3, held: Spot) -> Spot:
	var to_ball := _flat(point - them)
	var rel := _flat(me - them)
	if to_ball.length_squared() < 0.01 or rel.length_squared() < 0.0001:
		return Spot.SIDE if held == Spot.NONE else held
	var along := rel.normalized().dot(to_ball.normalized())
	var margin := Tuning.JOSTLE_SPOT_HYSTERESIS
	var front := Tuning.JOSTLE_FRONT_DOT - (margin if held == Spot.FRONT else -margin)
	var behind := Tuning.JOSTLE_FRONT_DOT - (margin if held == Spot.BEHIND else -margin)
	if held == Spot.NONE:
		front = Tuning.JOSTLE_FRONT_DOT
		behind = Tuning.JOSTLE_FRONT_DOT
	if along >= front:
		return Spot.FRONT
	if along <= -behind:
		return Spot.BEHIND
	return Spot.SIDE


## Where a body in `spot` wants to stand: touching, on its side of him.
static func stand_at(me: Vector3, them: Vector3, point: Vector3, spot: Spot) -> Vector3:
	var to_ball := _flat(point - them)
	to_ball = to_ball.normalized() if to_ball.length_squared() > 0.01 else _flat(them - me).normalized()
	match spot:
		Spot.FRONT:
			return them + to_ball * Tuning.JOSTLE_BODY_GAP
		Spot.BEHIND:
			return them - to_ball * Tuning.JOSTLE_BODY_GAP
		_:
			var side := _flat(me - them)
			side -= to_ball * side.dot(to_ball)
			if side.length_squared() < 0.0001:
				side = to_ball.cross(Vector3.UP)
			return them + side.normalized() * Tuning.JOSTLE_SHOULDER_GAP


## How hard a body drives into the other along `line` (toward him): weight, what
## its legs have left, how much it's pushing that way, and how it is set. Backed
## in, low and wide, is harder to move than reaching with the hands.
static func drive(body: PlayerController, push: Vector3, line: Vector3, spot: Spot) -> float:
	var lean := clampf(_flat(push).dot(line), -Tuning.JOSTLE_GIVE, 1.0)
	var set_up := 1.0
	match spot:
		Spot.FRONT:
			set_up = Tuning.JOSTLE_FRONT_LEVERAGE
		Spot.BEHIND:
			set_up = Tuning.JOSTLE_BEHIND_LEVERAGE
	return body.body_mass * (1.0 + Tuning.JOSTLE_STICK_DRIVE * lean) * body.stamina_tone() * set_up


## -1..1: how far the first drive is winning.
static func winning(mine: float, theirs: float) -> float:
	return (mine - theirs) / maxf(mine + theirs, 0.001)


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)
