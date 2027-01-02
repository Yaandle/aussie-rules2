class_name DqlState
extends RefCounted

## What the learned positioning network sees, and what each of its choices means
## (docs/DQL_PLAN.md). Pure reads of the match: nothing here changes anything.
##
## The state is from one player's own view, turned so that his side always
## attacks +x, so both teams and all eighteen players share one network. Only x
## is flipped: formations mirror in depth and keep their side of the ground
## (TeamFormation), so two opposite numbers in the same spot read the same.
##
## The choices are corrections to the spot today's AI would send him to (`base`),
## not a new way of moving: choice 0 is "go where you were going".

enum Choice {
	KEEP,        ## today's AI
	FORWARD,     ## STEP further toward the goal his side attacks
	BACK,
	WIDER,       ## STEP toward the boundary on the side of the base spot
	CORRIDOR,    ## STEP toward the middle
	TO_BALL,     ## offer: up to STEP from where he is, toward the ball
	FIND_SPACE,  ## STEP away from the nearest opponent
	GOAL_SIDE,   ## man up: between the nearest opponent and his own goal end
	DROP,        ## where a ball in the air will come down, else behind the play
}

const CHOICES := 9
const NEAREST := 4
## Numbers in one state. build() asserts it.
const SIZE := 51


static func build(me: PlayerController, ball: Ball, attack_direction: float,
		home_position: Vector3, base: Vector3) -> PackedFloat32Array:
	var s := attack_direction
	var pos := me.global_position
	var vel := me.velocity
	var ball_pos := ball.global_position
	var ball_vel := ball.linear_velocity
	var holder := ball.holder() as PlayerController
	var half_length := Tuning.FIELD_HALF_LENGTH
	var half_width := Tuning.FIELD_HALF_WIDTH

	var out := PackedFloat32Array()
	out.append_array([
		s * pos.x / half_length, pos.z / half_width,
		s * vel.x / 8.0, vel.z / 8.0,
		clampf(s * (ball_pos.x - pos.x) / 50.0, -2.0, 2.0), clampf((ball_pos.z - pos.z) / 50.0, -2.0, 2.0),
		s * ball_pos.x / half_length, ball_pos.z / half_width,
		clampf(ball_pos.y / 10.0, 0.0, 2.0),
		clampf(s * ball_vel.x / 20.0, -2.0, 2.0), clampf(ball_vel.z / 20.0, -2.0, 2.0),
		1.0 if holder != null and holder.team == me.team else 0.0,
		1.0 if holder != null and holder.team != me.team else 0.0,
		1.0 if holder == null else 0.0,
		1.0 if ball.is_airborne() else 0.0,
	])
	if holder != null:
		out.append_array([
			clampf(s * (holder.global_position.x - pos.x) / 50.0, -2.0, 2.0),
			clampf((holder.global_position.z - pos.z) / 50.0, -2.0, 2.0)])
	else:
		out.append_array([0.0, 0.0])
	out.append_array([
		clampf(s * (home_position.x - pos.x) / 50.0, -2.0, 2.0),
		clampf((home_position.z - pos.z) / 50.0, -2.0, 2.0),
		clampf(s * (base.x - pos.x) / 30.0, -2.0, 2.0),
		clampf((base.z - pos.z) / 30.0, -2.0, 2.0),
	])
	# His line: back (and half back), centre, forward (and half forward), follower.
	var line := TeamFormation.Line.CENTRE
	if me.formation_index >= 0:
		line = int(TeamFormation.roster_slot(me.formation_index)["line"])
	out.append_array([
		1.0 if line == TeamFormation.Line.BACK or line == TeamFormation.Line.HALF_BACK else 0.0,
		1.0 if line == TeamFormation.Line.CENTRE else 0.0,
		1.0 if line == TeamFormation.Line.FORWARD or line == TeamFormation.Line.HALF_FORWARD else 0.0,
		1.0 if line == TeamFormation.Line.FOLLOWERS else 0.0,
	])

	var mates: Array[PlayerController] = []
	var opponents: Array[PlayerController] = []
	for other: PlayerController in PlayerRegistry.all():
		if other == me:
			continue
		if other.team == me.team:
			mates.append(other)
		else:
			opponents.append(other)
	var nearer := func(a: PlayerController, b: PlayerController) -> bool:
		return pos.distance_squared_to(a.global_position) < pos.distance_squared_to(b.global_position)
	mates.sort_custom(nearer)
	opponents.sort_custom(nearer)
	for group: Array[PlayerController] in [mates, opponents]:
		for i in NEAREST:
			if i < group.size():
				var at := group[i].global_position
				out.append_array([
					clampf(s * (at.x - pos.x) / 30.0, -2.0, 2.0), clampf((at.z - pos.z) / 30.0, -2.0, 2.0)])
			else:
				out.append_array([2.0, 2.0])
	if opponents.is_empty():
		out.append_array([0.0, 0.0])
	else:
		var theirs := opponents[0].velocity
		out.append_array([s * (theirs.x - vel.x) / 8.0, (theirs.z - vel.z) / 8.0])

	# How he looks to the man with the ball, for leading runs. Zeros when no
	# teammate has it.
	var score := 0.0
	var blocked := 0.0
	var pressure := 0.0
	var protected := 0.0
	var better := 0.0   # teammates the carrier would rather kick to, a fifth each
	if holder != null and holder != me and holder.team == me.team:
		score = pass_score(holder, me, s)
		blocked = 1.0 if SpatialQuery.lane_blocked(holder.global_position, pos,
			Tuning.AI_LANE_BLOCK_RADIUS, me.team) else 0.0
		pressure = clampf(SpatialQuery.nearest_opponent_distance(holder) / 10.0, 0.0, 1.0)
		protected = 1.0 if holder.is_protected() else 0.0
		for mate: PlayerController in mates:
			if mate != holder and pass_score(holder, mate, s) > score:
				better += 0.2
	out.append_array([score, blocked, pressure, protected, minf(better, 2.0)])

	var quarters := float(Tuning.QUARTERS_PER_MATCH)
	var left := (quarters - MatchState.quarter
		+ MatchState.seconds_remaining / maxf(1.0, MatchState.quarter_length)) / quarters
	var other_team := Tuning.Team.AWAY if me.team == Tuning.Team.HOME else Tuning.Team.HOME
	out.append_array([
		clampf(left, 0.0, 1.0),
		clampf((MatchState.points(me.team) - MatchState.points(other_team)) / 36.0, -2.0, 2.0),
		me.stamina,
	])
	assert(out.size() == SIZE)
	return out


## The carrier's own reckoning of `mate` as a kick target, 0 when he wouldn't
## kick there: AIBrain._best_disposal_target's score, for a man in kicking range
## (a handball can't be marked) with a clear lane, and going forward unless the
## carrier is pressed. Keep the two in step.
static func pass_score(holder: PlayerController, mate: PlayerController,
		attack_direction: float) -> float:
	var brain := holder.brain() as AIBrain
	if brain == null:
		return 0.0
	var to := mate.global_position - holder.global_position
	to.y = 0.0
	var d := to.length()
	if d <= brain.handball_max or d > brain.kick_max:
		return 0.0
	var forwardness := to.x * attack_direction / d
	if forwardness < brain.min_forward \
			and SpatialQuery.nearest_opponent_distance(holder) >= Tuning.AI_PRESSURE_RADIUS:
		return 0.0
	if SpatialQuery.lane_blocked(holder.global_position, mate.global_position,
			Tuning.AI_LANE_BLOCK_RADIUS, holder.team):
		return 0.0
	var openness := clampf(SpatialQuery.nearest_opponent_distance(mate)
		/ (Tuning.AI_PRESSURE_RADIUS * 2.0), 0.0, 1.0)
	var near := clampf(1.0 - (d - Tuning.AI_DISPOSAL_MIN)
		/ (brain.kick_max - Tuning.AI_DISPOSAL_MIN), 0.0, 1.0)
	var lean := Tuning.COACH_ATTACK_FORWARD_WEIGHT * maxf(brain.formation_lean, 0.0)
	return (brain.disposal_w_forward + lean) * maxf(forwardness, 0.0) \
		+ (brain.disposal_w_open - lean) * openness + Tuning.AI_DISPOSAL_W_DIST * near


## Where `choice` sends him, given that today's AI would send him to `base`.
## Kept inside the ground. KEEP returns `base`.
static func target_for(choice: int, me: PlayerController, ball: Ball, attack_direction: float,
		base: Vector3) -> Vector3:
	var pos := me.global_position
	var forward := Vector3(attack_direction, 0.0, 0.0)
	var step := Tuning.AI_DQL_STEP
	var out := base
	match choice:
		Choice.FORWARD:
			out = base + forward * step
		Choice.BACK:
			out = base - forward * step
		Choice.WIDER:
			var side := signf(base.z) if absf(base.z) > 0.5 else (signf(pos.z) if absf(pos.z) > 0.5 else 1.0)
			out.z = base.z + side * step
		Choice.CORRIDOR:
			out.z = move_toward(base.z, 0.0, step)
		Choice.TO_BALL:
			var to_ball := ball.global_position - pos
			to_ball.y = 0.0
			out = pos + to_ball.limit_length(step)
		Choice.FIND_SPACE:
			var near := SpatialQuery.nearest_opponent(me)
			if near != null:
				var away := pos - near.global_position
				away.y = 0.0
				out = pos + (away.normalized() if away.length_squared() > 0.01 else forward) * step
		Choice.GOAL_SIDE:
			var man := SpatialQuery.nearest_opponent(me)
			if man != null:
				out = man.global_position - forward * Tuning.AI_DQL_GOAL_SIDE_GAP
		Choice.DROP:
			out = ball.predicted_drop() if ball.is_airborne() else ball.global_position - forward * step
	out.y = 0.0
	return AIBrain._inside_ground(out)
