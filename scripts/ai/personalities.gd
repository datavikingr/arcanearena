class_name Personalities
extends RefCounted

## The personality weight registry. A personality is NOTHING but a Dictionary of
## behavioral weights — it changes WHAT a brain wants (job selection, engagement
## ranges), never HOW the body works (run_speed/jump_speed/hp are untouchable;
## invariant #7). Adding a personality later = adding one dictionary entry.
##
## Weights:
##   ball_pull   — urgency of CHASE_BALL job
##   goal_guard  — urgency of DEFEND job (guard own goal line)
##   enemy_hunt  — urgency of HUNT_ENEMY job (pressure the nearest enemy)
##   range_play  — urgency of RANGE_PLAY job (stand-off missile artistry)
##   lane_drive  — urgency of PUSH job (M4a: organize ball->goal lane pushes)
##   presence    — PROBE floor participation (M4a: "non-idle idle" hovering)
##   chaos       — probability of random job re-rolls (all zero in v1; hook lives)
##   power       — attack aggression: scales melee engagement range
##
## M4a BALANCE NOTE: Midfielder is the user-validated playable baseline — the
## other five modulate FROM it. Keeper/Defender ball_pull raised (v1 passivity
## complaint); Killer gains ball discipline via hunt gating in ReactiveBrain
## (weights alone can't express "hunt only when the ball is quiet").
##
## Team modes will need quota-weighted rolls (no 3 Keepers per team) — backlog.

const REGISTRY := {
	"Striker": { "ball_pull": 1.0, "goal_guard": 0.2, "enemy_hunt": 0.1, "range_play": 0.0, "lane_drive": 1.0, "presence": 0.4, "chaos": 0.0, "power": 1.0 },
	"Defender": { "ball_pull": 0.55, "goal_guard": 1.0, "enemy_hunt": 0.1, "range_play": 0.0, "lane_drive": 0.4, "presence": 0.7, "chaos": 0.0, "power": 0.5 },
	"Midfielder": { "ball_pull": 0.7, "goal_guard": 0.7, "enemy_hunt": 0.1, "range_play": 0.0, "lane_drive": 0.8, "presence": 0.6, "chaos": 0.0, "power": 0.5 },
	"Keeper": { "ball_pull": 0.45, "goal_guard": 1.0, "enemy_hunt": 0.0, "range_play": 0.0, "lane_drive": 0.3, "presence": 0.8, "chaos": 0.0, "power": 0.5 },
	"Killer": { "ball_pull": 0.5, "goal_guard": 0.4, "enemy_hunt": 1.0, "range_play": 0.3, "lane_drive": 0.5, "presence": 0.5, "chaos": 0.0, "power": 0.7 },
	"Sniper": { "ball_pull": 0.4, "goal_guard": 0.3, "enemy_hunt": 0.4, "range_play": 1.0, "lane_drive": 0.6, "presence": 0.6, "chaos": 0.0, "power": 0.2 },
}

## All registry names, for inspector dropdowns / validation.
static func names() -> PackedStringArray:
	return PackedStringArray(REGISTRY.keys())

## Uniform roll across the registry. Returns the weights WITH a "name" key added
## (on a duplicate — the registry itself is never mutated).
static func roll_random(rng: RandomNumberGenerator) -> Dictionary:
	var keys := names()
	var personality_name: String = keys[rng.randi_range(0, keys.size() - 1)]
	return _named(personality_name)

## Exact-name lookup. Returns {} when unknown — callers decide the fallback.
static func get_named(personality_name: String) -> Dictionary:
	if REGISTRY.has(personality_name):
		return _named(personality_name)
	return {}

static func _named(personality_name: String) -> Dictionary:
	var weights: Dictionary = REGISTRY[personality_name].duplicate() # explicit type: const-Dictionary access is Variant
	weights["name"] = personality_name
	return weights
