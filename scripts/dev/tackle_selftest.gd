extends SceneTree

## Headless checks for the tackle-model sandbox: the model/experiment/fitter
## (`_model_check`) and the GA (`_ga_check`). Run with:
##   godot --headless --path . --script res://scripts/dev/tackle_selftest.gd
## Always ends in quit(): a --script run hangs forever without it.

const Model = preload("res://scripts/dev/tackle_model.gd")
const Exp = preload("res://scripts/dev/tackle_experiment.gd")
const GA = preload("res://scripts/dev/tackle_ga.gd")


func _init() -> void:
	_model_check()
	_ga_check()
	quit()


func _model_check() -> void:
	var m := Model.new()  # defaults = worked example
	# docs/ML_AI_AUDIT.md §2(a): this used to read "(expect 0.7858)",
	# which is what you get from raw un-normalised weights (0.8, 0.2,
	# 0.5, -1.0) applied directly with no normalisation step at all — a
	# pre-normalisation version of this model, never updated when the
	# weights were rescaled to the current (6, 4, 2, -5.6) configuration.
	print("p_break(2,1,1) = %.4f  (expect 0.9168)" % m.p_break(2.0, 1.0, 1.0))

	var inputs := {"dspeed": 0.0, "angle": 0.5, "stamina": 0.5}
	var rows: Array = Exp.sweep(m, "w_angle", [0.0, 0.2, 0.4, 0.6, 0.8], inputs, 2000)
	for r in rows:
		print("w2=%.1f  success %.1f%% [%.1f-%.1f]  expected %.1f%%" % [
			r.value, r.rate, r.lo, r.hi, r.expected])
	print("two-point 0.2->0.8: %.1f pp/unit" % Exp.sensitivity(rows, 1, 4))
	print("full-range 0.0->0.8: %.1f pp/unit" % Exp.sensitivity(rows, 0, 4))
	print("least-squares slope: %.1f pp/unit" % Exp.slope(rows))

	# Fitter recovery: generate data from the known model, refit, compare.
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var data: Array = []
	for _i in 4000:
		var s := {"dspeed": rng.randf_range(-2.0, 2.0), "angle": rng.randf(), "stamina": rng.randf()}
		s["broke"] = 1 if m.roll_break(rng, s.dspeed, s.angle, s.stamina) else 0
		data.append(s)
	var f = Exp.fit(data)
	# docs/ML_AI_AUDIT.md §2(a): this used to claim "(true 0.80, 0.20,
	# 0.50, -1.00)", but `m` above (the model that actually generated
	# `data`) uses the class's real defaults — 6.0/4.0/2.0/-5.6, not
	# 0.8/0.2/0.5/-1.0. Also see §2(b): Exp.fit() fits on raw,
	# un-normalised feature values while m.p_break() always normalises
	# internally, so even against the correct true weights this recovery
	# is approximate, not exact — expect "close to 6/4/2/-5.6", not a
	# precise match.
	print("fit w=(%.2f, %.2f, %.2f) b=%.2f  (true ~6.0, ~4.0, ~2.0, ~-5.6 — approximate, see comment above)" % [
		f.w_speed, f.w_angle, f.w_stamina, f.bias])


func _ga_check() -> void:
	var target := 0.55

	# A deliberately bad starting point: zero weights means every ladder
	# scenario gets the exact same P(BREAK) = sigmoid(bias) regardless of
	# input — zero spread, a textbook "dominant strategy" genome.
	var flat_genome := {"w_speed": 0.0, "w_angle": 0.0, "w_stamina": 0.0}
	var flat_fitness := GA.evaluate(flat_genome, GA.default_bias(), target)
	print("flat genome   score=%.3f  success=%.1f%%  spread=%.3f  (expect spread ≈ 0)" % [
		flat_fitness.score, flat_fitness.mean_success * 100.0, flat_fitness.spread])

	var result := GA.run({"seed": 7})
	var best: Dictionary = result.best_genome
	var f: Dictionary = result.best_fitness
	print("best genome   w_speed=%.2f  w_angle=%.2f  w_stamina=%.2f" % [
		best.w_speed, best.w_angle, best.w_stamina])
	print("best fitness  score=%.3f  success=%.1f%% (target %.0f%%)  ladder spread=%.3f  balance=%.3f  ladder sensitivity=%.3f  axis sensitivity=%.3f" % [
		f.score, f.mean_success * 100.0, target * 100.0, f.spread, f.balance_score, f.sensitivity_score, f.axis_sensitivity_score])
	print("per-axis spread (holding the other two at their midpoint): dspeed=%.3f  angle=%.3f  stamina=%.3f" % [
		f.axis_spreads.dspeed, f.axis_spreads.angle, f.axis_spreads.stamina])

	var line := ""
	for i in GA.LADDER.size():
		line += "%s=%.1f%%  " % [GA.LADDER[i].name, f.p_breaks[i] * 100.0]
	print(line)

	var improved: bool = f.score > flat_fitness.score
	var balanced: bool = absf(f.mean_success - target) < 0.10
	var sensitive: bool = f.spread > 0.3
	var every_axis_used: bool = f.axis_sensitivity_score > 0.2
	print("PASS improved over flat genome: %s" % improved)
	print("PASS within 10pp of target success: %s" % balanced)
	print("PASS ladder spread > 0.3 (not a dominant strategy): %s" % sensitive)
	print("PASS every axis spread > 0.2 (no neglected input): %s" % every_axis_used)

	print("generations run: %d  final avg fitness: %.3f" % [
		result.history.size(), result.history[-1].avg])
