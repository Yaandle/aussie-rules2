class_name MuscleModel
extends RefCounted
## The muscles behind PhysicsRagdoll's joint motors on a model whose
## BodyProfile asks for them (Tuning.MUSCLE_MODEL, MUSCLE_MODEL_MODELS; Build 9
## first). docs/MOTOR_CONTROL_AUDIT.md Phase 2, "strength and stamina become
## physical limits".
##
## Without it every joint motor is capped at one MOTOR_MAX_TORQUE (420 N·m)
## times `strength`, the neck as much as the hips, and `strength` acts the
## instant it's set: a tackle that drops it to 0.3 has the body limp on the
## same tick. With it:
##
## * Muscle groups (GROUPS), each with its own peak torque from adult
##   strength figures (Tuning.MUSCLE_PEAK_*): neck, core, hips, knees,
##   ankles, arms. A joint's motor is capped at its group's peak times the
##   group's activation.
## * Activation, 0-1 per group, follows what the body asks of it (the
##   command: `strength`, or a reflex floor such as the head's protect or the
##   arms' brace) through first-order dynamics: it rises over
##   MUSCLE_RISE_TIME and relaxes over MUSCLE_RELAX_TIME, so a recovery takes
##   a few ticks to come back and a reflex (the arms' brace) a few to build.
##   A knock's trunk (a partial ragdoll) starts at full activation, it was
##   standing on its own legs, and relaxes to what the knock left it: the
##   partial loss of balance between upright and a ragdoll. A whole-body
##   fall starts at the tone the tackle left (its `strength`), since the
##   tackle's balance loss already is that drop.
## * A reserve per group, 1 fresh: holding more than half activation drains
##   it, resting refills it, and activation can't go past
##   lerp(MUSCLE_FATIGUE_FLOOR, 1, reserve). A long wrestle tires the muscles
##   doing it. Stamina (the player's) is already in `strength` when the
##   controller sets it; this is the short-term version on top.
##
## Nothing here moves a body: PhysicsRagdoll asks for caps and activations.

const GROUPS := {
	&"neck": [&"head"],
	&"core": [&"Spine", &"Chest"],
	&"hips": [&"LeftUpperLeg", &"RightUpperLeg"],
	&"knees": [&"LeftLowerLeg", &"RightLowerLeg"],
	&"ankles": [&"LeftFoot", &"RightFoot"],
	&"arms": [&"LeftUpperArm", &"RightUpperArm", &"LeftLowerArm", &"RightLowerArm"],
}

var activation := {}
var reserve := {}
## Peaks scale with the body (mass_scale: a 95 kg player is BODIES x 95/86).
var size := 1.0
var _command := {}
var _group_of := {}


func _init(mass_scale := 1.0) -> void:
	size = mass_scale
	for group: StringName in GROUPS:
		activation[group] = 1.0
		reserve[group] = 1.0
		_command[group] = 0.0
		for bone: StringName in GROUPS[group]:
			_group_of[bone] = group


static func peak(group: StringName) -> float:
	match group:
		&"neck":
			return Tuning.MUSCLE_PEAK_NECK
		&"core":
			return Tuning.MUSCLE_PEAK_CORE
		&"hips":
			return Tuning.MUSCLE_PEAK_HIPS
		&"knees":
			return Tuning.MUSCLE_PEAK_KNEES
		&"ankles":
			return Tuning.MUSCLE_PEAK_ANKLES
		&"arms":
			return Tuning.MUSCLE_PEAK_ARMS
	return 0.0


func group_of(bone: StringName) -> StringName:
	return _group_of.get(bone, &"")


## Every group at `level` (capped by what its reserve allows): a body handed
## to physics from the animation starts as active as it was standing.
func reset(level := 1.0) -> void:
	for group: StringName in GROUPS:
		activation[group] = minf(clampf(level, 0.0, 1.0), ceiling(group))
		_command[group] = 0.0


## Asks `group` for `level` this tick; the highest ask of the tick wins.
func command(group: StringName, level: float) -> void:
	if _command.has(group):
		_command[group] = maxf(float(_command[group]), clampf(level, 0.0, 1.0))


func command_all(level: float) -> void:
	for group: StringName in GROUPS:
		command(group, level)


## Most a group can give now, from its reserve.
func ceiling(group: StringName) -> float:
	return lerpf(Tuning.MUSCLE_FATIGUE_FLOOR, 1.0, float(reserve.get(group, 1.0)))


## One tick: activation toward this tick's commands, the reserves drained or
## refilled, and the commands cleared for the next tick.
func update(delta: float) -> void:
	for group: StringName in GROUPS:
		var target := minf(float(_command[group]), ceiling(group))
		var a: float = activation[group]
		var tau := Tuning.MUSCLE_RISE_TIME if target > a else Tuning.MUSCLE_RELAX_TIME
		a += (target - a) * (1.0 - exp(-delta / maxf(tau, 0.001)))
		activation[group] = a
		var r: float = reserve[group]
		if a > 0.5:
			r -= Tuning.MUSCLE_FATIGUE_RATE * (a - 0.5) * 2.0 * delta
		else:
			r += Tuning.MUSCLE_RECOVER_RATE * (1.0 - a * 2.0) * delta
		reserve[group] = clampf(r, 0.0, 1.0)
		_command[group] = 0.0


func activation_of(bone: StringName) -> float:
	var group: StringName = _group_of.get(bone, &"")
	return float(activation.get(group, 0.0))


## A joint motor's torque cap right now (N·m): its group's peak times its
## activation.
func cap(bone: StringName) -> float:
	var group: StringName = _group_of.get(bone, &"")
	return peak(group) * size * float(activation.get(group, 0.0))


## A whole group's torque right now (N·m) — one leg's worth for the paired
## groups (each joint has its own muscles).
func group_torque(group: StringName) -> float:
	return peak(group) * size * float(activation.get(group, 0.0))
