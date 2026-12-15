extends Node

## Mode and phase singleton — the role Prototype 1's GameState played,
## minus everything that belongs in the scene tree.
##
## P1's game_state.py grew to 16k because it owned the phase machine AND
## input AND the update loop AND possession AND rendering hand-off. The
## split it eventually took (formations / menu / outcomes / gameplay) is
## the lesson; this autoload keeps only the part that genuinely has to be
## global — which mode is running and which phase it is in. Everything
## else lives on nodes.
##
## Milestone 1 only ever sits in Mode.SANDBOX / Phase.PLAY. The rest is
## declared because the shape is known from P1, not because it is wired.

signal mode_changed(mode: Mode)
signal phase_changed(phase: Phase)

enum Mode {
	SANDBOX,      ## the milestone-1 harness: one player, one ball, one oval
	FULL_GAME,    ## §7 priority 1
	SCENARIO,     ## §7 priority 2
	GOAL_KICKING, ## §7 priority 4
	KICK_TO_KICK, ## solo free-roam practice, reached via the character screen
}

enum Phase {
	MENU,
	CENTRE_BOUNCE,
	PLAY,
	SET_SHOT,     ## a mark or free kick being taken
	STOPPAGE,     ## ball-up / boundary throw-in
	SCORE,
	FINISHED,
}

var mode: Mode = Mode.SANDBOX:
	set(value):
		if mode == value:
			return
		mode = value
		mode_changed.emit(mode)

var phase: Phase = Phase.PLAY:
	set(value):
		if phase == value:
			return
		phase = value
		phase_changed.emit(phase)

## True from the moment the teams are set for a centre bounce until the umpire
## throws the ball up (FullGame._prepare_centre_bounce to _release_ruck_contest):
## the centre square is closed to everyone but the four on-ballers a side
## (Tuning.CENTRE_SQUARE_CLOSED). AIBrain reads it to keep the others on their
## slots; FullGame is the only writer and clears it when the node leaves the
## tree, so no other mode inherits it.
var centre_square_closed := false

## Set by career_pregame_screen.gd's START MATCH, read once by full_game.gd
## at spawn time to pull rosters from CareerProfile/the generated opponent
## instead of the generic Settings-driven spawn, and again at full time to
## write the result back into the season. Plain bool, no signal — nothing
## needs to react live to this changing, only read it at those two fixed
## points. Reset to false by career_match_end_screen.gd before returning
## to the Dashboard, so a quick-play Full Game started afterwards never
## mistakes itself for a Career match.
var career_active := false


func mode_name() -> String:
	return Mode.keys()[mode]


func phase_name() -> String:
	return Phase.keys()[phase]
