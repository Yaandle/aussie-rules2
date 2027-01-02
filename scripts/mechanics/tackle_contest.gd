class_name TackleContest
extends RefCounted

## A tackle as a short fight that runs over time (2027-01-02 playtest: "every
## tackle is different", "players should try and maintain balance being
## tackled", "some tackles could be broken free"). Until now held or broken,
## and fall or stand, were read off the one tick of contact, so a connected
## tackle looked much the same from any angle and nobody ever wrestled on their
## feet. This starts when the arms go on and ends one of three ways, and the
## ball can leave on the way:
##
##   down     the carrier's balance or knees give: both go to ground
##   held_up  both still standing when the umpire has seen enough
##   broke    the arms lose them: the tackler recoils, stumbles or falls
##   released (a flag on top) the carrier got a handball away with their arms free
##
## Two things are fought over at once. The GRIP (will the arms stay on?) drains
## with the speed of the collision, the carrier's momentum carrying through a
## slower tackler, and their writhing. The BALANCE (will they stay up?) is a
## flat inverted pendulum: the hit throws the trunk off the feet, the tackler
## drags it in the direction their technique drags, and the feet step after it
## as fast and as far as the carrier's legs still can.
##
## Pure maths on what the two bodies are doing: no nodes, and nothing rolled
## (RULES_REFERENCE.md §3). The same inputs always give the same fight, which
## is what scripts/dev/tackle_variety_check.gd sweeps. PlayerController is to
## own one per tackle, step it on the physics tick and move, pose and ragdoll
## the bodies from what it says.
##
## Every constant is in Tuning's "The tackle contest" (TACKLE_CONTEST_*).

const SUBSTEP := 1.0 / 120.0

# ── What was read at contact ──

var zone := &""             ## front / side / behind
var grip := &""             ## high / waist / low
var technique := &""        ## drop / hook / twist / drive / drag
var side := 1.0             ## +1 the tackler is on the carrier's right, -1 left
var bearing_deg := 0.0      ## tackler off the carrier's run, + to the right
var closing_speed := 0.0
var run_direction := Vector3.FORWARD

# ── The fight, as it stands ──

var time := 0.0
var grip_strength := 0.0
var lean := Vector3.ZERO            ## centre of mass off the feet, flat, m
var lean_velocity := Vector3.ZERO
var pull_direction := Vector3.ZERO  ## which way the tackler is dragging the trunk
var bearing := Vector3.BACK         ## carrier -> tackler, flat unit
var pair_velocity := Vector3.ZERO
var travel := 0.0                   ## m the pair has covered
var steps := 0                      ## catch steps started
var stepping := false
var buckle := 0.0                   ## 0-1, knees
var carrier_stamina := 1.0
var tackler_stamina := 1.0

# ── How it ended ──

var result := &""                   ## "" while running: down / held_up / broke
var released := false               ## the ball got away
var down_reason := &""              ## tipped / knees
var tip_direction := Vector3.ZERO   ## which way they were going over
var roll_side := 1.0
var tackler_fate := &""             ## down / recoil / stumble / fall
var carrier_exit_velocity := Vector3.ZERO
var tackler_exit_velocity := Vector3.ZERO
var carrier_stamina_cost := 0.0
var tackler_stamina_cost := 0.0

var _mass_carrier := 80.0
var _mass_tackler := 80.0
var _stamina_carrier_start := 1.0
var _stamina_tackler_start := 1.0
var _speed_factor := 1.0
var _agility := 1.0
var _height := 1.0
var _carrier_velocity := Vector3.ZERO
var _tackler_run := Vector3.ZERO
var _impact_speed := 0.0    # m/s the arms absorb at contact
var _escape_speed := 0.0    # m/s of carrier momentum the tackler has no answer to
var _free_arms := Tuning.TACKLE_CONTEST_LOW_GRIP_FREE_ARMS
var _hold_effort := Tuning.TACKLE_CONTEST_HOLD_X_EFFORT_ENABLED
var _carrier_stick := Tuning.TACKLE_CONTEST_CARRIER_STICK_ENABLED
var _off_balance := 0.0
var _step_clock := 0.0
var _step_event := {}
var _still := 0.0


## What kind of tackle this is, from the geometry and the two paces alone (never
## stamina), so the reach can be posed before the arms land. Keys as _init's.
static func read_contact(p: Dictionary) -> Dictionary:
	var carrier_position: Vector3 = _flat(p.carrier_position)
	var tackler_position: Vector3 = _flat(p.tackler_position)
	var carrier_velocity: Vector3 = _flat(p.carrier_velocity)
	var hit: Vector3 = _flat(p.tackler_velocity)
	var own: Vector3 = _flat(p.get("tackler_run_velocity", hit))
	var run := carrier_velocity
	if run.length() < Tuning.TACKLE_CONTEST_RUN_MIN_SPEED:
		run = _flat(p.get("carrier_facing", Vector3.FORWARD))
	run = run.normalized() if run.length_squared() > 0.0001 else Vector3.FORWARD
	var rel := tackler_position - carrier_position
	rel = rel.normalized() if rel.length_squared() > 0.0001 else -run
	# Positive to the right: a positive turn about UP goes left in Godot.
	var off := -rad_to_deg(run.signed_angle_to(rel, Vector3.UP))
	var out_zone := &"behind"
	if absf(off) < Tuning.TACKLE_CONTEST_FRONT_MAX_DEG:
		out_zone = &"front"
	elif absf(off) <= Tuning.TACKLE_CONTEST_SIDE_MAX_DEG:
		out_zone = &"side"
	var closing: float = TackleBalance.contact_metrics(tackler_position, hit,
		carrier_position, carrier_velocity).closing_speed
	var gap: float = p.get("gap", 1.0)
	var out_grip := &"high"
	var out_technique := &"hook"
	if gap > Tuning.TACKLE_CONTEST_LOW_GAP or closing < Tuning.TACKLE_CONTEST_LOW_CLOSING:
		out_grip = &"low"
		out_technique = &"drag"
	elif out_zone == &"behind":
		var over_arms := gap <= Tuning.TACKLE_CONTEST_HIGH_BEHIND_GAP \
			and own.length() - carrier_velocity.length() > Tuning.TACKLE_CONTEST_HIGH_BEHIND_EDGE
		out_grip = &"high" if over_arms else &"waist"
		out_technique = &"drop"
	elif out_zone == &"front":
		var fast := closing > Tuning.TACKLE_CONTEST_DRIVE_CLOSING
		out_grip = &"waist" if fast else &"high"
		out_technique = &"drive" if fast else &"twist"
	return {"zone": out_zone, "grip": out_grip, "technique": out_technique,
		"side": -1.0 if off < 0.0 else 1.0, "bearing_deg": off, "closing_speed": closing,
		"gap": gap, "run": run, "bearing": rel}


## `p`, everything as it stands at contact, world space, flat:
##   tackler_position, tackler_velocity (what the tackle hits with, the dive's
##   drive included), tackler_run_velocity (their own pace as they arrived,
##   default the former), tackler_mass, tackler_stamina,
##   carrier_position, carrier_velocity, carrier_facing, carrier_mass,
##   carrier_stamina, carrier_speed_scale, carrier_agility,
##   carrier_height_scale,
##   gap (m apart when the tackle was pressed), assist (0-1), fend (the share
##   of the grip a fend leaves, 1 = no fend),
##   free_arms / hold_effort / carrier_stick (override the switches above).
func _init(p: Dictionary) -> void:
	var read := read_contact(p)
	zone = read.zone
	grip = read.grip
	technique = read.technique
	side = read.side
	roll_side = side
	bearing_deg = read.bearing_deg
	bearing = read.bearing
	closing_speed = read.closing_speed
	run_direction = read.run
	_carrier_velocity = _flat(p.carrier_velocity)
	var hit: Vector3 = _flat(p.tackler_velocity)
	_tackler_run = _flat(p.get("tackler_run_velocity", hit))
	_mass_carrier = maxf(float(p.get("carrier_mass", 80.0)), 1.0)
	_mass_tackler = maxf(float(p.get("tackler_mass", 80.0)), 1.0)
	carrier_stamina = clampf(float(p.get("carrier_stamina", 1.0)), 0.0, 1.0)
	tackler_stamina = clampf(float(p.get("tackler_stamina", 1.0)), 0.0, 1.0)
	_stamina_carrier_start = carrier_stamina
	_stamina_tackler_start = tackler_stamina
	_speed_factor = clampf(float(p.get("carrier_speed_scale", 1.0)),
		Tuning.TACKLE_CONTEST_SPEED_STAT_RANGE.x, Tuning.TACKLE_CONTEST_SPEED_STAT_RANGE.y)
	_agility = clampf(float(p.get("carrier_agility", 1.0)), 0.6, 1.6)
	_height = clampf(float(p.get("carrier_height_scale", 1.0)), 0.8, 1.25)
	_free_arms = bool(p.get("free_arms", Tuning.TACKLE_CONTEST_LOW_GRIP_FREE_ARMS))
	_hold_effort = bool(p.get("hold_effort", Tuning.TACKLE_CONTEST_HOLD_X_EFFORT_ENABLED))
	_carrier_stick = bool(p.get("carrier_stick", Tuning.TACKLE_CONTEST_CARRIER_STICK_ENABLED))

	var total := _mass_carrier + _mass_tackler
	var common := (_carrier_velocity * _mass_carrier + hit * _mass_tackler) / total
	pair_velocity = common
	_impact_speed = (hit - _carrier_velocity).length() * _mass_carrier / total
	# What the carrier's run has over the tackler's along the same line: from
	# behind the difference in pace, from in front what their pace does not
	# cancel, from the side all of it.
	var along := absf(_tackler_run.dot(run_direction))
	_escape_speed = maxf(0.0, _carrier_velocity.length() * _mass_carrier / _mass_tackler - along)
	if zone == &"side":
		_escape_speed *= Tuning.TACKLE_CONTEST_ESCAPE_SIDE_SHARE

	# The grip they get.
	var carrier_position: Vector3 = _flat(p.carrier_position)
	var to_carrier := carrier_position - _flat(p.tackler_position)
	var square := 1.0
	if hit.length_squared() > 0.01:
		var u := hit.normalized()
		square = 1.0 - clampf((to_carrier - u * to_carrier.dot(u)).length()
			/ Tuning.TACKLE_CONTEST_GRIP_SQUARE_LATERAL, 0.0, 1.0)
	var gap: float = read.gap
	grip_strength = (Tuning.TACKLE_CONTEST_GRIP_BASE
		+ Tuning.TACKLE_CONTEST_GRIP_CLOSING * clampf(closing_speed / Tuning.TACKLE_CONTEST_GRIP_CLOSING_FULL, 0.0, 1.0)
		+ Tuning.TACKLE_CONTEST_GRIP_SQUARE * square) \
		* lerpf(Tuning.TACKLE_CONTEST_GRIP_TIRED, 1.0, tackler_stamina) * _mass_root() \
		* (1.0 - Tuning.TACKLE_CONTEST_GRIP_REACH_CUT * clampf(gap - Tuning.TACKLE_CONTEST_GRIP_REACH_FROM, 0.0, 1.0)) \
		* (1.0 + Tuning.TACKLE_CONTEST_GRIP_ASSIST * clampf(float(p.get("assist", 0.0)), 0.0, 1.0)) \
		* clampf(float(p.get("fend", 1.0)), 0.0, 1.0)

	# The lurch: the trunk keeps what the feet lose, or the other way about.
	var change := common - _carrier_velocity
	lean_velocity = change.normalized() * maxf(0.0, change.length() - Tuning.TACKLE_CONTEST_IMPACT_ABSORB) \
		* Tuning.TACKLE_CONTEST_IMPACT_TIP * float(Tuning.TACKLE_CONTEST_TIP_BY_GRIP[grip])
	pull_direction = _pull()


func is_running() -> bool:
	return result == &""


## How it came out, for anyone who only wants the headline.
func ending() -> StringName:
	return &"released" if released else result


## Where the capture point is: the feet have to get under this.
func capture_point() -> Vector3:
	return lean + lean_velocity / _omega()


## The trunk's tilt off upright, degrees, toward `lean`.
func lean_degrees() -> float:
	return rad_to_deg(atan(lean.length() / (Tuning.TACKLE_CONTEST_LEG_HEIGHT * _height)))


## A catch step that began since this was last asked, for the feet to show:
## direction (world), length (m) and duration (s). Empty when none did.
func take_step_event() -> Dictionary:
	var out := _step_event
	_step_event = {}
	return out


## Whether the carrier can get a handball away from where they are held.
func can_dispose() -> bool:
	return is_running() and not released and _free_arms and grip == &"low" \
		and time >= Tuning.TACKLE_CONTEST_DISPOSE_AFTER


## A second tackler arriving on the pair: `change` is what of their velocity
## goes into it (world, m/s). More arms on, and the trunk knocked their way.
func add_hit(change: Vector3) -> void:
	if not is_running():
		return
	var flat := _flat(change)
	pair_velocity += flat
	lean_velocity += flat * Tuning.TACKLE_CONTEST_IMPACT_TIP
	grip_strength = minf(grip_strength + 0.2, 1.2)


## The ball has gone. The bodies fight on, but there is nothing left to rule on.
func ball_away() -> void:
	if can_dispose():
		released = true


## The fall's direction off the carrier's run, degrees, + to the right.
func fall_bearing_deg() -> float:
	if tip_direction == Vector3.ZERO:
		return 0.0
	return -rad_to_deg(run_direction.signed_angle_to(tip_direction, Vector3.UP))


## A short name for what this tackle looked like, to count how many differ.
func signature() -> String:
	var octant := posmod(roundi(fall_bearing_deg() / 45.0), 8) if result == &"down" else -1
	return "%s|%s|%s|s%d|t%d|o%d|%s" % [ending(), grip, technique, mini(steps, 9),
		int(time / 0.25), octant, tackler_fate]


## One tick. `tackler_effort` is above 1 while X is held, `spin_pick` -1 / +1
## while the tackler's stick asks for a side, `carrier_drive` the carrier's
## stick in world space. Each only counts with its switch on. Returns `result`.
func step(delta: float, tackler_effort := 1.0, spin_pick := 0,
		carrier_drive := Vector3.ZERO) -> StringName:
	var effort := clampf(tackler_effort, 1.0, Tuning.TACKLE_CONTEST_HOLD_X_EFFORT) if _hold_effort else 1.0
	if _hold_effort and spin_pick != 0 and is_running():
		roll_side = signf(float(spin_pick))
	var stick := _flat(carrier_drive) if _carrier_stick else Vector3.ZERO
	var left := delta
	while left > 0.000001 and is_running():
		var dt := minf(left, SUBSTEP)
		left -= dt
		_substep(dt, effort, stick)
	return result


func _substep(dt: float, effort: float, stick: Vector3) -> void:
	var before := time
	time += dt
	var held := clampf(grip_strength, 0.0, 1.0)
	carrier_stamina = maxf(0.0, carrier_stamina - Tuning.TACKLE_CONTEST_STAMINA_COST_CARRIER * held * dt)
	tackler_stamina = maxf(0.0, tackler_stamina - Tuning.TACKLE_CONTEST_STAMINA_COST_TACKLER * dt)
	var effort_c := lerpf(Tuning.TACKLE_CONTEST_CARRIER_TIRED_EFFORT, 1.0, carrier_stamina) * _speed_factor
	var strength_t := lerpf(Tuning.TACKLE_CONTEST_TACKLER_TIRED_STRENGTH, 1.0, tackler_stamina) * effort
	var arms := _arms(effort)

	# The grip.
	var drain := Tuning.TACKLE_CONTEST_FIGHT_DRAIN * effort_c * dt
	drain += Tuning.TACKLE_CONTEST_IMPACT_DRAIN * _impact_speed * maxf(0.0, minf(time, Tuning.TACKLE_CONTEST_IMPACT_TIME) - before) / Tuning.TACKLE_CONTEST_IMPACT_TIME
	drain += Tuning.TACKLE_CONTEST_ESCAPE_DRAIN * _escape_speed * effort_c \
		* maxf(0.0, minf(time, Tuning.TACKLE_CONTEST_ESCAPE_TIME) - before) / Tuning.TACKLE_CONTEST_ESCAPE_TIME
	grip_strength -= drain / arms

	# The trunk over the feet. The ankles push back as far as the foot reaches.
	var omega := _omega()
	pull_direction = _pull()
	var sunk := 1.0 + float(Tuning.TACKLE_CONTEST_SINK[technique]) * clampf((time - Tuning.TACKLE_CONTEST_SINK_AFTER) / Tuning.TACKLE_CONTEST_SINK_TIME, 0.0, 1.0)
	var pull := pull_direction * Tuning.TACKLE_CONTEST_PULL_ACCEL * minf(maxf(grip_strength, 0.0), 1.2) * strength_t \
		* float(Tuning.TACKLE_CONTEST_LEVER[grip]) * clampf(time / Tuning.TACKLE_CONTEST_PULL_RAMP, 0.0, 1.0) * sunk
	var cop := capture_point().limit_length(Tuning.TACKLE_CONTEST_FOOT_RADIUS)
	lean_velocity += (omega * omega * (lean - cop) + pull) * dt
	lean += lean_velocity * dt
	_step_feet(dt)

	# Knees: the weight hung on them over what tired legs carry.
	var hung := float(Tuning.TACKLE_CONTEST_LOAD[technique]) * (_mass_tackler / _mass_carrier) \
		* lerpf(0.75, 1.0, tackler_stamina) * held * effort \
		* clampf(time / Tuning.TACKLE_CONTEST_LOAD_RAMP, 0.0, 1.0)
	var capacity := lerpf(Tuning.TACKLE_CONTEST_LEG_CAPACITY.x, Tuning.TACKLE_CONTEST_LEG_CAPACITY.y, carrier_stamina)
	buckle += maxf(0.0, hung - capacity) * Tuning.TACKLE_CONTEST_BUCKLE_RATE * dt

	_move_pair(dt, effort_c, strength_t, held, stick)
	_turn_bearing(dt)
	_judge(dt, effort_c, arms)


## Catch steps. Once the carrier has reacted to being thrown off, the feet go
## after the capture point at the pace their legs can still move them, for as
## long as it is away from them. Steps are counted and timed off that movement
## rather than gating it: when each footfall could only start on its own clock,
## a little more stamina now and then landed a step at the wrong moment and
## made the carrier worse off for being fresher.
func _step_feet(dt: float) -> void:
	var capture := capture_point()
	var out := capture.length() - Tuning.TACKLE_CONTEST_FOOT_RADIUS
	if out <= 0.0:
		stepping = false
		return
	if _off_balance < lerpf(Tuning.TACKLE_CONTEST_REACT_TIME.y, Tuning.TACKLE_CONTEST_REACT_TIME.x, carrier_stamina):
		_off_balance += dt
		return
	var reach := _step_reach()
	var duration := Tuning.TACKLE_CONTEST_STEP_TIME * lerpf(Tuning.TACKLE_CONTEST_STEP_TIRED_TIME, 1.0, carrier_stamina) / _agility
	if not stepping or _step_clock >= duration:
		stepping = true
		_step_clock = 0.0
		steps += 1
		_step_event = {"direction": capture.normalized(), "length": minf(capture.length(), reach),
			"duration": duration}
	_step_clock += dt
	lean -= (capture - capture.normalized() * Tuning.TACKLE_CONTEST_FOOT_RADIUS).limit_length(reach / duration * dt)


## How far a foot can go: less at the thighs, less the longer the arms have
## been on, less on tired legs.
func _step_reach() -> float:
	var tied := float(Tuning.TACKLE_CONTEST_TIE[technique]) * clampf(time / Tuning.TACKLE_CONTEST_TIE_TIME, 0.0, 1.0) \
		* clampf(grip_strength, 0.0, 1.0)
	return Tuning.TACKLE_CONTEST_STEP_REACH * float(Tuning.TACKLE_CONTEST_LEGS[grip]) * (1.0 - tied) * _height \
		* lerpf(Tuning.TACKLE_CONTEST_STEP_TIRED_REACH, 1.0, carrier_stamina)


func _move_pair(dt: float, effort_c: float, strength_t: float, held: float, stick: Vector3) -> void:
	var total := _mass_carrier + _mass_tackler
	# A standing carrier can only push back.
	var drive := _carrier_velocity.normalized() \
		if _carrier_velocity.length() >= Tuning.TACKLE_CONTEST_RUN_MIN_SPEED else bearing
	if stick.length_squared() > 0.01:
		var turn := drive.signed_angle_to(stick.normalized(), Vector3.UP)
		var limit := deg_to_rad(Tuning.TACKLE_CONTEST_CARRIER_STICK_MAX_DEG)
		drive = drive.rotated(Vector3.UP, clampf(turn, -limit, limit))
	var accel := -bearing * Tuning.TACKLE_WRESTLE_DRIVE * strength_t * held \
		* float(Tuning.TACKLE_CONTEST_TACKLER_DRIVE[technique]) * _mass_tackler / total
	accel += drive * Tuning.TACKLE_WRESTLE_DRIVE * effort_c * float(Tuning.TACKLE_CONTEST_LEGS[grip]) * _mass_carrier / total
	pair_velocity += (accel - pair_velocity / float(Tuning.TACKLE_CONTEST_PAIR_SETTLE[technique])) * dt
	travel += pair_velocity.length() * dt


## The way the technique drags the trunk, off the feet.
func _pull() -> Vector3:
	var out_side := run_direction.rotated(Vector3.UP, -PI * 0.5) * roll_side
	var back := -run_direction
	match technique:
		&"drop":
			# Sit them back, then roll them aside.
			return _blend(back, out_side, time / 0.6)
		&"hook":
			# Down toward the tackler, then behind: wrap, drop, spin.
			return _blend(out_side, back, time / 0.5)
		&"twist":
			return _blend(-bearing, out_side, (time - Tuning.TACKLE_CONTEST_TURN_AFTER) / 0.3)
		&"drive":
			return -bearing
	# drag: the legs are held and the rest of them carries on.
	return run_direction


## Where the tackler works round to.
func _turn_bearing(dt: float) -> void:
	var rate := float(Tuning.TACKLE_CONTEST_BEARING_RATE[technique])
	if rate <= 0.0 or (technique == &"twist" and time < Tuning.TACKLE_CONTEST_TURN_AFTER):
		return
	var out_side := run_direction.rotated(Vector3.UP, -PI * 0.5) * roll_side
	var want := -run_direction
	if technique == &"drop":
		want = (out_side * 0.8 - run_direction * 0.6).normalized()
	elif technique == &"twist":
		want = out_side
	var angle := bearing.signed_angle_to(want, Vector3.UP)
	bearing = bearing.rotated(Vector3.UP, clampf(angle, -rate * dt, rate * dt)).normalized()


func _judge(dt: float, effort_c: float, arms: float) -> void:
	if time >= Tuning.TACKLE_CONTEST_MIN_FALL_TIME:
		var limit := Tuning.TACKLE_CONTEST_FALL_CAPTURE * _height * lerpf(Tuning.TACKLE_CONTEST_FALL_TIRED, 1.0, carrier_stamina)
		if capture_point().length() > limit:
			down_reason = &"tipped"
			_finish(&"down")
			return
		if buckle >= 1.0:
			down_reason = &"knees"
			_finish(&"down")
			return
	if time < Tuning.TACKLE_CONTEST_MIN_ARMS_ON:
		return
	if grip_strength < Tuning.TACKLE_CONTEST_GRIP_BREAK:
		_finish(&"broke")
		return
	if time >= Tuning.TACKLE_CONTEST_HOLD_TIME - 0.000001:
		_finish(&"held_up")
		return
	if time >= Tuning.TACKLE_CONTEST_EARLY_CALL_TIME and not stepping and pair_velocity.length() < Tuning.TACKLE_CONTEST_EARLY_CALL_SPEED:
		_still += dt
		# Only where the arms would have lasted to the whistle anyway, so that
		# calling it early never takes a break away from a carrier.
		if _still >= Tuning.TACKLE_CONTEST_EARLY_CALL_STILL \
				and grip_strength - Tuning.TACKLE_CONTEST_FIGHT_DRAIN * effort_c / arms * (Tuning.TACKLE_CONTEST_HOLD_TIME - time) > Tuning.TACKLE_CONTEST_GRIP_BREAK:
			_finish(&"held_up")
	else:
		_still = 0.0


func _finish(how: StringName) -> void:
	result = how
	stepping = false
	carrier_stamina_cost = _stamina_carrier_start - carrier_stamina
	tackler_stamina_cost = _stamina_tackler_start - tackler_stamina
	carrier_exit_velocity = pair_velocity
	tackler_exit_velocity = pair_velocity
	match how:
		&"down":
			var capture := capture_point()
			tip_direction = capture.normalized() if capture.length_squared() > 0.0025 \
				else pull_direction
			tackler_fate = &"down"
		&"broke":
			# The sooner they are out, the more of their own run they keep.
			var burst := clampf(1.0 - time / Tuning.TACKLE_CONTEST_BREAK_BURST_TIME, 0.3, 1.0)
			var away := _carrier_velocity * Tuning.TACKLE_BREAK_SPEED_KEEP
			if _carrier_velocity.length() < Tuning.TACKLE_CONTEST_RUN_MIN_SPEED:
				away = -bearing * 1.5
			carrier_exit_velocity = pair_velocity.lerp(away, burst)
			tackler_exit_velocity = pair_velocity \
				+ (_tackler_run - pair_velocity) * exp(-time / Tuning.TACKLE_CONTEST_TACKLER_SHED_TIME)
			# How hard the two were going different ways, the more of it the sooner
			# they parted. Read off the paces at contact, not the live pair: that
			# also carries the carrier's own drive, and a stronger carrier could
			# then leave the tackler better off.
			var mismatch := (away - _tackler_run).length() * burst
			var footing := lerpf(Tuning.TACKLE_CONTEST_TACKLER_FATE_TIRED, 1.0, _stamina_tackler_start)
			# A low tackle was a dive: they are already off their feet.
			if grip == &"low" or mismatch > Tuning.TACKLE_CONTEST_TACKLER_FALL_MISMATCH * footing:
				tackler_fate = &"fall"
			elif mismatch > Tuning.TACKLE_CONTEST_TACKLER_STUMBLE_MISMATCH * footing:
				tackler_fate = &"stumble"
			else:
				tackler_fate = &"recoil"


func _omega() -> float:
	return sqrt(Tuning.GRAVITY / (Tuning.TACKLE_CONTEST_LEG_HEIGHT * _height))


func _mass_root() -> float:
	return clampf(sqrt(_mass_tackler / _mass_carrier), 0.85, 1.15)


## How well the tackler's arms stand up to being pulled at.
func _arms(effort: float) -> float:
	return lerpf(Tuning.TACKLE_CONTEST_ARMS_TIRED, 1.0, tackler_stamina) * _mass_root() * effort


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


static func _blend(from: Vector3, to: Vector3, share: float) -> Vector3:
	var s := clampf(share, 0.0, 1.0)
	var out := from.lerp(to, s)
	return out.normalized() if out.length_squared() > 0.0001 else to
