class_name DqlPolicy
extends RefCounted

## How an off-ball AIBrain picks one of DqlState's choices (docs/DQL_PLAN.md).
## One policy is shared by every brain that has one; the brain keeps its own
## current choice and when it next decides.
##
## Its dice are its own. The match's global random numbers must not move because
## a player is thinking: with `forced` = KEEP a match has to play out exactly as
## it does with no policy at all (scenes/dev/dql_check.tscn shows that).

## A player has just decided, from `state`. The training harness logs these;
## nothing in the game listens.
signal decided(controller: PlayerController, state: PackedFloat32Array, choice: int)

var net: DqlNet = null
## Share of decisions taken at random (training only).
var epsilon := 0.0
## Every decision is this choice, or -1 for none (dev checks).
var forced := -1
## How much better than KEEP the network must rate a choice before it is used.
## 0 takes its favourite however slight the lead.
var margin := 0.0
## Leading runs only: asked just while a teammate has the ball and the player is
## near enough to be kicked to. False asks for every off-ball run, defending too.
var leading := false
## Physics frames between one player's decisions.
var interval_frames := roundi(Tuning.AI_DQL_INTERVAL * Engine.physics_ticks_per_second)
var rng := RandomNumberGenerator.new()


## The choice for `controller` now. With no net and no exploring it is KEEP, and
## so is a tie, so an untrained network (all zeros out) plays like today's AI.
func choose(controller: PlayerController, state: PackedFloat32Array) -> int:
	var choice := DqlState.Choice.KEEP as int
	if forced >= 0:
		choice = forced
	elif epsilon > 0.0 and rng.randf() < epsilon:
		choice = rng.randi_range(0, DqlState.CHOICES - 1)
	elif net != null:
		var values := net.forward(state)
		for i in values.size():
			if values[i] > values[choice]:
				choice = i
		if values[choice] - values[DqlState.Choice.KEEP] <= margin:
			choice = DqlState.Choice.KEEP
	decided.emit(controller, state, choice)
	return choice
