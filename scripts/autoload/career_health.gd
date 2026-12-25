class_name CareerHealth
extends RefCounted

## Career mode's body: a health %, injuries and the recovery treatments that
## manage them — stateless, same "static helper" shape as CareerSeason
## (CareerProfile owns the numbers and calls in). 2026-12-25.
##
## The loop, once a week (a round):
##   1. In a match, your player's body_hit signal (PlayerController) feeds a
##      Load: every fall to the turf (sized by the hit's impulse) and every
##      knock taken on the feet (sized by the balance it took out, 0-1).
##   2. At full time resolve_match() turns the Load into health lost (a base
##      for playing at all + the hits, capped) and, only for a worn-out body or
##      a really big hit, an injury roll. The roll is seeded off the career,
##      round and body, so a match always gives the same injury (CareerSeason.
##      sim_match works the same way) and it never touches a contest inside a
##      match (RULES_REFERENCE §3).
##   3. In the week after, you have Tuning.CAREER_RECOVERY_HOURS hours of
##      recovery time to spend on TREATMENTS: ice bath and massage for a little
##      and a lot of health, physio for a lot plus a game off an injury, an
##      injection to play through a minor or moderate injury (it will cost you),
##      surgery to shorten a major one. The same treatment twice in a week gives
##      half as much the second time.
##   4. An injury keeps you out for `games_out` rounds: those rounds are
##      simulated (CareerProfile.sim_current_round(true)) and you don't play.
##   5. Health below Tuning.CAREER_HEALTH_FIT scales your player's attributes
##      down before the whistle (performance_scale()); at 0 % that is
##      CAREER_HEALTH_MAX_PENALTY.
## Every number is a Tuning.CAREER_* guess marked unplaytested.

const MAX_HEALTH := 100.0

const MINOR := 1
const MODERATE := 2
const MAJOR := 3
const SEVERITY_NAMES := {MINOR: "MINOR", MODERATE: "MODERATE", MAJOR: "MAJOR"}

## What a worn body picks up, by severity: name and games out. A major injury's
## games come from Tuning (an untreated knee is a long time; surgery halves it).
const INJURIES := {
	MINOR: [
		{"name": "Corked thigh", "games": 1}, {"name": "Rolled ankle", "games": 1},
		{"name": "Calf tightness", "games": 1}, {"name": "Bruised ribs", "games": 1},
	],
	MODERATE: [
		{"name": "Hamstring strain", "games": 3}, {"name": "Shoulder sprain", "games": 2},
		{"name": "Groin strain", "games": 2}, {"name": "Concussion", "games": 2},
	],
	MAJOR: [
		{"name": "Knee reconstruction", "games": 0}, {"name": "Broken collarbone", "games": 0},
		{"name": "Ruptured Achilles", "games": 0},
	],
}

## The recovery menu. `hours` come out of the week's time, `gain` is health
## given back (halved for each earlier use of the same treatment this week).
## `injury` lists the severities a treatment is for ([] = anyone), `heals` the
## games it takes off an injury, `play_hurt` lets you play this round with the
## injury still on you, `surgery` shortens a major injury to the post-surgery
## layoff.
const TREATMENTS := [
	{"id": "ice_bath", "name": "ICE BATH", "icon": &"ice", "hours": 1, "gain": 6.0,
		"injury": [], "heals": 0, "play_hurt": false, "surgery": false,
		"blurb": "Quick. A little health back for an hour."},
	{"id": "massage", "name": "MASSAGE", "icon": &"massage", "hours": 2, "gain": 13.0,
		"injury": [], "heals": 0, "play_hurt": false, "surgery": false,
		"blurb": "Takes longer, gives back more."},
	{"id": "physio", "name": "PHYSIO SESSION", "icon": &"physio", "hours": 3, "gain": 20.0,
		"injury": [], "heals": 1, "play_hurt": false, "surgery": false,
		"blurb": "A proper rehab session. Also takes a game off a minor or moderate injury."},
	{"id": "injection", "name": "INJECTION", "icon": &"syringe", "hours": 2, "gain": 25.0,
		"injury": [MINOR, MODERATE], "heals": 0, "play_hurt": true, "surgery": false,
		"blurb": "Plays you through a minor or moderate injury this round. It will flare up: a game longer and a hit to your health."},
	{"id": "surgery", "name": "SURGERY", "icon": &"scalpel", "hours": 6, "gain": 0.0,
		"injury": [MAJOR], "heals": 0, "play_hurt": false, "surgery": true,
		"blurb": "A major injury only. Takes the whole week and halves the layoff."},
]


# ── The body in a match ─────────────────────────────────────────────

## What one match did to your body: PlayerController.body_hit events, tallied.
class Load extends RefCounted:
	## Falls to the turf (ragdolls) and the sum of their severities (1.0 is a
	## "reference" fall: Tuning.CAREER_BODY_FALL_REF_IMPULSE of impulse).
	var falls := 0
	var fall_sum := 0.0
	## Knocks absorbed on the feet and the sum of their balance loss (0-1 each).
	var contacts := 0
	var contact_sum := 0.0
	## The hardest single fall, in reference falls.
	var worst := 0.0

	func add(kind: StringName, severity: float) -> void:
		if kind == &"fall":
			falls += 1
			fall_sum += severity
			worst = maxf(worst, severity)
		elif kind == &"contact" and severity >= CareerHealth.MIN_CONTACT:
			contacts += 1
			contact_sum += severity

	func hits() -> int:
		return falls + contacts

	func to_dict() -> Dictionary:
		return {"falls": falls, "fall_sum": fall_sum, "contacts": contacts,
			"contact_sum": contact_sum, "worst": worst}

	static func from_dict(data: Dictionary) -> Load:
		var load := Load.new()
		load.falls = int(data.get("falls", 0))
		load.fall_sum = float(data.get("fall_sum", 0.0))
		load.contacts = int(data.get("contacts", 0))
		load.contact_sum = float(data.get("contact_sum", 0.0))
		load.worst = float(data.get("worst", 0.0))
		return load

## A knock that took less balance than this out of the player is a brush, not a
## hit, and isn't counted.
const MIN_CONTACT := 0.08


## A fall's severity from its impulse (N·s): 1.0 at the reference, clamped so a
## ragdoll glitch can't be a 10-fall hit.
static func fall_severity(impulse: float) -> float:
	return clampf(impulse / Tuning.CAREER_BODY_FALL_REF_IMPULSE, 0.25, 2.5)


## Health points a match costs for this Load: wear for playing, plus the hits.
static func match_damage(load: Dictionary) -> float:
	var damage := Tuning.CAREER_BODY_MATCH_WEAR \
		+ Tuning.CAREER_BODY_FALL_COST * float(load.get("fall_sum", 0.0)) \
		+ Tuning.CAREER_BODY_CONTACT_COST * float(load.get("contact_sum", 0.0))
	return clampf(damage, Tuning.CAREER_BODY_MATCH_WEAR, Tuning.CAREER_BODY_MATCH_MAX)


## Chance (0-1) the match leaves an injury: nothing while the body is above
## CAREER_INJURY_RISK_BELOW after the match, then rising to CAREER_INJURY_RISK_MAX
## at 0 %, plus a flat bit for a single big hit.
static func injury_risk(health_after: float, load: Dictionary) -> float:
	var worn := clampf((Tuning.CAREER_INJURY_RISK_BELOW - health_after) / Tuning.CAREER_INJURY_RISK_BELOW,
		0.0, 1.0) * Tuning.CAREER_INJURY_RISK_MAX
	var big := Tuning.CAREER_INJURY_BIG_HIT_RISK \
		if float(load.get("worst", 0.0)) >= Tuning.CAREER_INJURY_BIG_HIT else 0.0
	return clampf(worn + big, 0.0, 1.0)


## The match's whole result: {damage, health_before, health_after, risk,
## injury}. `injury` is {} for none, else {name, severity, games_out}. Seeded by
## `seed_key` (career, season, round), so it never changes once played.
static func resolve_match(load: Dictionary, health_before: float, seed_key: String) -> Dictionary:
	var damage := match_damage(load)
	var after := clampf(health_before - damage, 0.0, MAX_HEALTH)
	var risk := injury_risk(after, load)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(seed_key)
	var roll := rng.randf()
	var injury := {}
	if roll < risk:
		var worn := clampf((Tuning.CAREER_INJURY_RISK_BELOW - after) / Tuning.CAREER_INJURY_RISK_BELOW, 0.0, 1.0)
		if float(load.get("worst", 0.0)) >= Tuning.CAREER_INJURY_BIG_HIT:
			worn = minf(worn + 0.5, 1.0)
		injury = new_injury(severity_for(worn, rng.randf()), rng)
	return {"damage": damage, "health_before": health_before, "health_after": after,
		"risk": risk, "injury": injury}


## The severity a roll `r` (0-1) gives a body this `worn` (0-1): mostly minor
## for a healthy one, more serious as it wears out.
static func severity_for(worn: float, r: float) -> int:
	var major := 0.05 + 0.25 * worn
	var moderate := major + 0.35
	if r < major:
		return MAJOR
	if r < moderate:
		return MODERATE
	return MINOR


static func new_injury(severity: int, rng: RandomNumberGenerator) -> Dictionary:
	var options: Array = INJURIES[clampi(severity, MINOR, MAJOR)]
	var pick: Dictionary = options[rng.randi_range(0, options.size() - 1)]
	var games := int(pick["games"])
	if severity == MAJOR:
		games = Tuning.CAREER_INJURY_MAJOR_GAMES
	return {"name": String(pick["name"]), "severity": severity, "games_out": games}


# ── What health does ────────────────────────────────────────────────

## Multiplier on speed, agility, jump and kicking for a body at `health`
## (effective: see effective_health()): 1 at or above CAREER_HEALTH_FIT, down to
## 1 - CAREER_HEALTH_MAX_PENALTY at 0.
static func performance_scale(health: float) -> float:
	if health >= Tuning.CAREER_HEALTH_FIT:
		return 1.0
	var short := 1.0 - clampf(health / Tuning.CAREER_HEALTH_FIT, 0.0, 1.0)
	return 1.0 - Tuning.CAREER_HEALTH_MAX_PENALTY * short


## Playing through an injury (an injection) caps how well the body plays.
static func effective_health(health: float, played_hurt: bool) -> float:
	return minf(health, Tuning.CAREER_HEALTH_HURT_CAP) if played_hurt else health


## A word for the health %, for the dashboard and the Edit Player page.
static func label(health: float) -> String:
	if health >= 85.0:
		return "FRESH"
	if health >= Tuning.CAREER_HEALTH_FIT:
		return "FIT"
	if health >= 45.0:
		return "SORE"
	if health >= 20.0:
		return "BATTERED"
	return "EXHAUSTED"


# ── Treatments ──────────────────────────────────────────────────────

static func treatment(id: String) -> Dictionary:
	for entry: Dictionary in TREATMENTS:
		if String(entry["id"]) == id:
			return entry
	return {}


## Why `entry` can't be used right now, or "" if it can. `injury` is the
## career's injury ({} for none).
static func unavailable_reason(entry: Dictionary, health: float, injury: Dictionary,
		hours_left: int, played_hurt: bool) -> String:
	var needs: Array = entry["injury"]
	if not needs.is_empty():
		if injury.is_empty():
			return "No injury to treat"
		if not int(injury["severity"]) in needs:
			return "Not for a %s injury" % String(SEVERITY_NAMES[int(injury["severity"])]).to_lower()
	if bool(entry["surgery"]) and bool(injury.get("operated", false)):
		return "Already had surgery"
	if bool(entry["play_hurt"]) and played_hurt:
		return "Already numbed for this round"
	if int(entry["hours"]) > hours_left:
		return "Not enough time this week"
	if needs.is_empty() and health >= MAX_HEALTH - 0.5:
		# Nothing to give a body at 100 %, unless a physio can still take a game off.
		var heals_injury := int(entry["heals"]) > 0 and not injury.is_empty() \
			and int(injury["severity"]) < MAJOR
		if not heals_injury:
			return "Already at full health"
	return ""


## Health a treatment gives back the `used`th time this week (0 the first).
static func gain_for(entry: Dictionary, used: int) -> float:
	return float(entry["gain"]) * pow(0.5, float(used))


## A short line saying what treatment `entry` will do right now, for the menu.
static func effect_text(entry: Dictionary, used: int, injury: Dictionary) -> String:
	var parts: Array[String] = []
	var gain := gain_for(entry, used)
	if gain > 0.0:
		parts.append("+%.0f%%" % gain)
	if int(entry["heals"]) > 0 and not injury.is_empty() and int(injury["severity"]) < MAJOR:
		parts.append("-%d game" % int(entry["heals"]))
	if bool(entry["play_hurt"]):
		parts.append("play hurt")
	if bool(entry["surgery"]):
		parts.append("%d games" % Tuning.CAREER_INJURY_SURGERY_GAMES)
	return " · ".join(parts)
