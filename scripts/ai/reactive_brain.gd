class_name ReactiveBrain
extends PlayerBrain

## M3/M4a: perception -> job -> intent. The first brain that WANTS things.
##
## Decision flow (per the plan): re-plan every reaction_interval seconds
## (difficulty knob), but derive button edges EVERY frame through pulse()/
## pulse_release() — invariant #5. Axes quantized to {-1, 0, 1} (invariant #2).
## Goals are read from the scene at runtime, never hardcoded (invariant #4):
## arena.gd randomizes goal HEIGHT per match.
##
## Perception (all free, already in the scene graph):
##   - Ball: group "balls" — global_position, linear_velocity.
##   - Everyone: group "players", filtered to PlayerCharacter (the playerN scenes
##     tag their Sprite children with "players" too) and split by team group
##     ("ColdTeam"/"HotTeam", added in construct_X_team()).
##   - Goals: group "goals", matched by name ("HotGoal"/"ColdGoal"). Cold team
##     attacks HotGoal; hot team attacks ColdGoal (confirmed via goal scoring wiring).
##   - Platforms: group "platforms" (M4a — map_platform.tscn root is tagged once;
##     all 7 platformconfigs instance it). Used for lane-blocking tests.
##   - Self: hp, death_state, is_on_floor(), is_in_air(), velocity.
##
## M4a — LANE TACTICS (user field report: "open lane towards the goal"):
##   - Lanes: map height / 3 (top/middle/bottom). Goal Ys [119, 191.5, 264] in a
##     360px map already sit one-per-lane. lane_of() maps y -> 0/1/2.
##   - PUSH job (lane_drive weight): stage BEHIND the ball relative to the enemy
##     goal so body contact shoves it downrange (the "pool cue" accident, made
##     intentional). Method by geometry: aligned+clear lane = walk/slide shove;
##     goal above = jump-juggle route (player_jump() pops a near ball 1.1x —
##     shared pipeline, free for AI); lane blocked by a platform column = juggle
##     OVER it; goal below = stand own-goal-side and knock it down.
##   - PROBE job (presence weight): the "non-idle idle". When every job scores
##     below PRESENCE_FLOOR, hover near the ball on our goal side and poke it —
##     fixes the v1 freeze (Defender/Keeper "do NOTHING" when player stands still).
##   - Shot gating: missiles/melee only when the ball is ON the firing line
##     (perpendicular-distance test) or near the goal — fixes Sniper firing at
##     nothing with the ball behind him.
##   - Stuck detection: grounded + wanted to move + no progress => hop. Covers
##     own walls, enemy bodies, corners — without touching the "walls" group
##     (wallstick physics stays byte-identical for humans).
##
## Remaining backlog (M4b+): B-in-air platform spell as movement tool; own-goal
## impulse audit; team-mode quotas; chaos hook activation.

@export var reaction_interval: float = 0.25 # seconds between re-plans (jittered ±25%)
@export var aim_noise: float = 0.15 # radians of random aim rotation per shot (difficulty knob)
@export var forced_personality: String = "" # "" = uniform roll; else exact registry name

var personality: Dictionary = {}
var personality_name: String = ""

const JUMP_HOLD := 0.2 # seconds the A "press" level stays up per cycle (release-cut trims ascent)
const PRESS_WINDOW := 0.05 # attack/block hold-window per cycle; guarantees a fresh rising edge
const DEADZONE_PX := 10.0 # stop-oscillation band around the target x
const LEAD_TIME := 0.25 # ball intercept lead, seconds
const LEAD_CLAMP := 120.0 # max intercept lead distance, px
const BLOCK_SPEED := 200.0 # ball |vx| above which it counts as "incoming"
const BLOCK_RANGE := 96.0 # px within which an incoming ball gets blocked
const SHOOT_ALIGN_DY := 48.0 # enemy aligned within this dy = shootable lane
const SHOOT_RANGE := 260.0 # max lane distance for enemy-aligned shots
const BALL_AT_GOAL := 90.0 # ball within this of the target goal = clear shot
const SHOT_LINE_TOL := 44.0 # px perpendicular tolerance for "ball is on the firing line"
const DEFEND_OFFSET := 56.0 # px in front of own goal line
const STANDOFF := 170.0 # RANGE_PLAY parking distance from the target goal
const PUSH_STANDOFF := 40.0 # px behind the ball (goal-opposite side) to stage a shove
const JUGGLE_STANDOFF := 28.0 # px beside the ball for jump-juggle pops (near_range.x is 37)
const PRESENCE_FLOOR := 0.35 # all job scores below this => PROBE (non-idle idle)
const PROBE_DIST := 110.0 # hover distance from the ball while PROBE-ing
const STUCK_PX := 8.0 # horizontal progress below this (while grounded+pushing) = stuck
const PLAT_HALF_W := 60.0 # approximate half-width of a map platform (capsule 102 + radii)
const HUNT_GATE := 0.25 # hunt-urgency multiplier while the ball threatens our goal

var _rng := RandomNumberGenerator.new()
var _clock := 0.0
var _next_reroll := 0.0

# Perception cache (refreshed on reroll — see _perceive())
var _ball: RigidBody2D = null
var _own_goal: Node2D = null # the goal WE defend
var _target_goal: Node2D = null # the goal we attack
var _enemies: Array = []
var _teammates: Array = []
var _platforms: Array = [] # M4a: Vector2 positions of group "platforms" bodies
var _map_h := 360.0 # M4a: viewport height, for lane-of-y math

# Stuck detection (M4a): progress between rerolls while grounded+pushing
var _last_x := 0.0
var _last_want_axis := 0.0

# Plan (written on reroll, consumed every frame by _build_intent())
var _job := "IDLE"
var _target := Vector2.ZERO
var _aim := Vector2.ZERO # world-space aim direction; zero = melee-only
var _want_combo := false # A+Down hold level (SLIDE on floor / METEOR in air)
# Windowed levels: open for a short burst each reroll, then CLOSE so the next
# reroll produces a fresh rising edge (the TestDummyBrain PRESS_WINDOW pattern).
var _jump_win_until := 0.0
var _attack_win_until := 0.0
var _block_win_until := 0.0

func _ready() -> void:
	_rng.randomize()
	if forced_personality != "":
		personality = Personalities.get_named(forced_personality)
		if personality.is_empty():
			push_warning("ReactiveBrain: unknown personality '%s' — rolling uniformly instead" % forced_personality)
			personality = Personalities.roll_random(_rng)
	else:
		personality = Personalities.roll_random(_rng)
	personality_name = str(personality.get("name", "?"))
	# Console-only reveal: personalities stay HIDDEN in-game (locked decision).
	print("ReactiveBrain [%s]: personality %s (reaction %.2fs, noise %.2f)" % [player.player_color, personality_name, reaction_interval, aim_noise])

#######################################################################################################################################################
## DECIDE — called every physics frame by the player's input_handling()
#######################################################################################################################################################
func decide(delta: float) -> BrainIntent:
	_clock += delta
	if _clock >= _next_reroll:
		_next_reroll = _clock + reaction_interval * (0.75 + 0.5 * _rng.randf())
		_reroll()
	return _build_intent()

#######################################################################################################################################################
## REROLL — the plan: score jobs, pick one, aim, roll reflex windows
#######################################################################################################################################################
func _reroll() -> void:
	_perceive()
	# Dead wizard: idle everything. The pipeline owns death/respawn; we don't fight it.
	if player.death_state or player.hp <= 0:
		_job = "DEAD"
		_target = player.global_position
		_aim = Vector2.ZERO
		_want_combo = false
		_jump_win_until = 0.0
		_attack_win_until = 0.0
		_block_win_until = 0.0
		_last_x = player.global_position.x
		_last_want_axis = 0.0
		return
	_job = _choose_job()
	_target = _job_target()
	_roll_reflex_windows()
	_stuck_check()

## M4a stuck detection: grounded, wanted to move, didn't move => something is in
## the way (own block wall, enemy body, corner). Open a hop window. Deliberately
## AFTER _roll_reflex_windows() so the hop re-runs pulse exclusivity — the jump
## must not share a cycle with attack/block (last-write-wins cascade).
func _stuck_check() -> void:
	var moved := absf(player.global_position.x - _last_x)
	if player.is_on_floor() and _last_want_axis != 0.0 and moved < STUCK_PX:
		_jump_win_until = maxf(_jump_win_until, _clock + minf(JUMP_HOLD, reaction_interval * 0.8))
		_enforce_pulse_exclusivity()
	_last_x = player.global_position.x
	_last_want_axis = _axis_toward(_target.x)

func _choose_job() -> String:
	var scores := {
		"PUSH": float(personality.get("lane_drive", 0.0)) * _push_urgency(),
		"CHASE_BALL": float(personality.get("ball_pull", 0.0)) * _chase_urgency(),
		"DEFEND": float(personality.get("goal_guard", 0.0)) * _defend_urgency(),
		"HUNT_ENEMY": float(personality.get("enemy_hunt", 0.0)) * _hunt_urgency(),
		"RANGE_PLAY": float(personality.get("range_play", 0.0)) * _range_urgency(),
	}
	# Incumbency hysteresis: a small bonus to the current job keeps it from
	# flip-flopping every 0.25s when scores are close. Readable > optimal.
	if scores.has(_job):
		scores[_job] = float(scores[_job]) + 0.1
	var best := "IDLE"
	var best_score := -1.0
	for job in scores: # Dictionary preserves insertion order: PUSH > CHASE > DEFEND > HUNT > RANGE tie-break
		if float(scores[job]) > best_score:
			best_score = float(scores[job])
			best = job
	# M4a presence floor ("non-idle idle"): every job weak => hover & menace
	# instead of freezing. Exits naturally once proximity raises a real job.
	if best_score < PRESENCE_FLOOR and float(personality.get("presence", 0.0)) > 0.0 and _ball != null:
		best = "PROBE"
	# Chaos hook (dormant in the v1 roster — all weights are 0.0).
	var chaos := float(personality.get("chaos", 0.0))
	if chaos > 0.0 and _rng.randf() < chaos * 0.25:
		var jobs := scores.keys()
		best = str(jobs[_rng.randi_range(0, jobs.size() - 1)])
	return best

func _job_target() -> Vector2:
	match _job:
		"PUSH":
			return _push_standing_point()
		"CHASE_BALL":
			if _ball != null:
				var lead := _ball.linear_velocity * LEAD_TIME
				if lead.length() > LEAD_CLAMP:
					lead = lead.normalized() * LEAD_CLAMP
				return _ball.global_position + lead
			return player.global_position
		"DEFEND":
			# Stand on our goal line, tracking the ball's height.
			if _own_goal != null:
				var toward_center := signf(_target_goal.global_position.x - _own_goal.global_position.x)
				var y: float = _ball.global_position.y if _ball != null else _own_goal.global_position.y
				return Vector2(_own_goal.global_position.x + toward_center * DEFEND_OFFSET, y)
			return player.global_position
		"HUNT_ENEMY":
			var enemy := _nearest_enemy()
			if enemy != null:
				if enemy.death_state:
					# Killer signature: the enemy is a 5s lateral-velocity-frozen
					# statue AND their goal is undefended — converge on the goal.
					return _target_goal.global_position if _target_goal != null else enemy.global_position
				return enemy.global_position + enemy.velocity * 0.2
			return _target_goal.global_position if _target_goal != null else player.global_position
		"RANGE_PLAY":
			# M4a shot gating: park & shell ONLY when the ball is actually on the
			# firing line (or near the goal); otherwise reposition behind the ball
			# to BUILD the line. Fixes "walked past me and fired at my net".
			if _wants_shot() and _target_goal != null:
				var back := signf(_own_goal.global_position.x - _target_goal.global_position.x)
				return Vector2(_target_goal.global_position.x + back * STANDOFF, _target_goal.global_position.y)
			if _ball != null and _target_goal != null:
				return _push_standing_point()
			return player.global_position
		"PROBE":
			# M4a non-idle idle: hover near the ball, on our goal side — visible
			# menace without committing. Exits via the presence floor once a real
			# job's urgency rises above PRESENCE_FLOOR.
			if _ball != null and _own_goal != null:
				var side := signf(_own_goal.global_position.x - _ball.global_position.x)
				var px := clampf(_ball.global_position.x + side * PROBE_DIST, 40.0, 600.0)
				return Vector2(px, _ball.global_position.y)
			return player.global_position
		_: # DEAD / IDLE / anything unexpected
			return player.global_position

## M4a lane tactics: where to stand so the NEXT body contact shoves the ball
## toward the enemy goal. Method chosen by geometry (lane of ball vs lane of
## goal, platform columns between them):
##   - lane blocked by a platform column, or goal ABOVE the ball: stand BESIDE
##     the ball and jump-juggle it (player_jump() pops a near ball 1.1x upward —
##     shared pipeline, so juggling over obstacles comes free);
##   - goal BELOW the ball: stand on the OWN-GOAL side and knock it downrange
##     (melee/missile impulse pushes the ball away from us);
##   - aligned & clear: stand BEHIND the ball (goal-opposite side) and walk /
##     slide-shove it downrange. The "pool cue" accident, made intentional.
func _push_standing_point() -> Vector2:
	if _ball == null or _target_goal == null:
		return player.global_position
	var bp := _ball.global_position
	var gp := _target_goal.global_position
	var toward_goal_x := signf(gp.x - bp.x) # +1 = enemy goal is to the right
	if _lane_blocked(bp.x, gp.x):
		return Vector2(bp.x - toward_goal_x * JUGGLE_STANDOFF, bp.y)
	if lane_of(gp.y) < lane_of(bp.y): # goal lane is ABOVE the ball (Y-down: smaller = higher)
		return Vector2(bp.x - toward_goal_x * JUGGLE_STANDOFF, bp.y)
	if lane_of(gp.y) > lane_of(bp.y): # goal is below: own-goal side, knock it down
		return Vector2(bp.x + toward_goal_x * JUGGLE_STANDOFF, bp.y)
	return Vector2(bp.x - toward_goal_x * PUSH_STANDOFF, bp.y)

#######################################################################################################################################################
## URGENCIES — job scoring. Proximity-normalized, personality-weighted.
#######################################################################################################################################################
func _chase_urgency() -> float:
	if _ball == null:
		return 0.0
	return clampf(1.0 - player.global_position.distance_to(_ball.global_position) / 480.0, 0.05, 1.0)

## M4a lane_drive: want to organize a ball->goal push whenever the ball is
## reachable; bonus when the ball already shares a lane with the enemy goal.
func _push_urgency() -> float:
	if _ball == null or _target_goal == null:
		return 0.0
	var d: float = player.global_position.distance_to(_ball.global_position)
	var reach := clampf(1.0 - d / 420.0, 0.05, 1.0)
	var lane_bonus := 1.25 if lane_of(_ball.global_position.y) == lane_of(_target_goal.global_position.y) else 1.0
	return reach * lane_bonus

func _defend_urgency() -> float:
	# 1.0 while the ball threatens our goal (moving toward it), 0.25 otherwise.
	if _ball == null or _own_goal == null:
		return 0.0
	if _ball_threatens_own_goal():
		return 1.0
	return 0.25

## M4a: the ball is actively bearing down on OUR goal. Shared by DEFEND scoring
## and the Killer hunt gate (stalk the player only while the ball is quiet).
func _ball_threatens_own_goal() -> bool:
	if _ball == null or _own_goal == null:
		return false
	var toward_goal := signf(_own_goal.global_position.x - _ball.global_position.x)
	return toward_goal != 0.0 and absf(_ball.linear_velocity.x) > 120.0 and signf(_ball.linear_velocity.x) == toward_goal

func _hunt_urgency() -> float:
	var enemy := _nearest_enemy()
	if enemy == null:
		return 0.0
	var proximity := clampf(1.0 - player.global_position.distance_to(enemy.global_position) / 480.0, 0.05, 1.0)
	# Killer signature: low-HP enemies double the hunt pull (KO window exploit).
	if enemy.hp <= 1:
		proximity *= 2.0
	# M4a Killer discipline (user: "stabby stalker"): hunt gating — while the
	# ball threatens our goal, the stalker becomes a defender. Lethal when it
	# matters, present when it doesn't.
	if _ball_threatens_own_goal():
		proximity *= HUNT_GATE
	return proximity

func _range_urgency() -> float:
	# High when the ball is FAR (park & shell); collapses when the ball is at our
	# feet (a Sniper must still tackle — CHASE then wins).
	if _ball == null:
		return 0.5
	var proximity := clampf(1.0 - player.global_position.distance_to(_ball.global_position) / 480.0, 0.0, 1.0)
	return 0.25 + 0.75 * (1.0 - proximity)

#######################################################################################################################################################
## REFLEX WINDOWS — set per reroll; levels are read every frame in _build_intent()
#######################################################################################################################################################
func _roll_reflex_windows() -> void:
	_roll_jump_window()
	_roll_combo()
	_roll_attack()
	_roll_block()
	_enforce_pulse_exclusivity()

## ONE pulse button per cycle. _apply_intent()'s state cascade is
## last-write-wins (JUMP < ATTACK/MISSILE < BLOCK < CASTING), so same-frame
## A+X/B pulses silently eat the jump — and the brain rolled attack+jump
## windows on every reroll, suppressing 100% of AI jumps (M3 field test).
## Humans tap buttons in sequence; the brain must too. Priority: jump
## (ball above / stuck / juggle) > block (incoming ball) > attack (shoot).
func _enforce_pulse_exclusivity() -> void:
	if _jump_win_until > _clock:
		_attack_win_until = 0.0
		_block_win_until = 0.0
	elif _block_win_until > _clock:
		_attack_win_until = 0.0

func _roll_jump_window() -> void:
	# Grounded-only keeps the AI from accidentally air-jumping (mashing A
	# mid-air re-triggers player_jump()). Three triggers:
	#  1. Target platform above within jump reach (~81px apex): hop toward it.
	#  2. Ball above & reachable: hop for it (and pop it — jump-juggle).
	#  3. Juggle route: PUSH job needs the ball raised (goal above / lane
	#     blocked) — pop a ball at FEET by jumping near it (is_ball_near()).
	_jump_win_until = 0.0
	if not player.is_on_floor():
		return
	var pp := player.global_position
	# Trigger 1: plan target sits above us, within a single jump's reach.
	var tdy := pp.y - _target.y # positive = target is higher (Y-down)
	if tdy > 20.0 and tdy < 96.0 and abs(_target.x - pp.x) < 56.0:
		_jump_win_until = _clock + minf(JUMP_HOLD, reaction_interval * 0.8)
	if _ball == null:
		return
	var bp := _ball.global_position
	# Trigger 2: ball overhead — hop for it (grounded near_range pops it too).
	if bp.y < pp.y - 8.0 and abs(bp.x - pp.x) < 64.0:
		_jump_win_until = _clock + minf(JUMP_HOLD, reaction_interval * 0.8)
	# Trigger 3: juggle route — pop a ball resting at our feet.
	elif _job == "PUSH" and _needs_juggle() and abs(bp.x - pp.x) < 36.0 and abs(bp.y - pp.y) < 32.0:
		_jump_win_until = _clock + minf(JUMP_HOLD, reaction_interval * 0.8)

## M4a: does the current plan require raising the ball (juggle route)?
func _needs_juggle() -> bool:
	if _ball == null or _target_goal == null:
		return false
	if _lane_blocked(_ball.global_position.x, _target_goal.global_position.x):
		return true
	return lane_of(_target_goal.global_position.y) < lane_of(_ball.global_position.y)

func _roll_combo() -> void:
	# A+Down hold: METEOR in air with the ball below; SLIDE on the floor with the
	# ball at our feet. Sustained level (a HOLD, not a pulse) until the next reroll.
	_want_combo = false
	if _ball == null:
		return
	var bp := _ball.global_position
	var pp := player.global_position
	var dx: float = abs(bp.x - pp.x) # explicit float: abs() infers Variant through := in Godot 4.5
	if player.is_in_air() and bp.y > pp.y + 8.0 and dx < 56.0:
		_want_combo = true # METEOR TIME
	elif player.is_on_floor() and dx < 56.0 and bp.y > pp.y - 24.0:
		_want_combo = true # SLIDE — pushes the ball toward our facing (move axis)

func _roll_attack() -> void:
	# Aim decides melee vs missile: zero aim = melee (spawns at facing), magnitude
	# >= 0.25 = missile (flies at the aim direction — sign convention M2-verified).
	_attack_win_until = 0.0
	_aim = Vector2.ZERO
	if _wants_shot():
		# Noisy aim per shot cycle: difficulty knob orthogonal to personality.
		_aim = _noisy_aim((_target_goal.global_position - player.global_position).normalized())
		_attack_win_until = _clock + PRESS_WINDOW
	elif _enemy_in_engage_range():
		_attack_win_until = _clock + PRESS_WINDOW # aim stays zero -> melee
	elif _job == "PROBE" and _ball != null:
		# M4a poke: while hovering, jab the ball when it's in melee reach. We
		# stand our-goal-side of it, so the jab (aim zero, facing = move axis)
		# impulses the ball TOWARD the enemy goal. Free pressure.
		var d: float = player.global_position.distance_to(_ball.global_position)
		if d < 56.0:
			_attack_win_until = _clock + PRESS_WINDOW

func _roll_block() -> void:
	# Fast ball incoming toward OUR goal & close: B on the floor = magic wall.
	# v1: floor-only (B in air would spawn a PLATFORM — movement tool, M4 material).
	_block_win_until = 0.0
	if _ball == null or _own_goal == null or not player.is_on_floor():
		return
	var bv := _ball.linear_velocity
	var toward_goal := signf(_own_goal.global_position.x - _ball.global_position.x)
	if toward_goal != 0.0 and abs(bv.x) > BLOCK_SPEED and signf(bv.x) == toward_goal:
		if abs(_ball.global_position.x - player.global_position.x) < BLOCK_RANGE:
			_block_win_until = _clock + PRESS_WINDOW

#######################################################################################################################################################
## AIM & TARGETING HELPERS
#######################################################################################################################################################
## M4a shot gating (user: Sniper "walked right past me and fired at my net.
## The ball was behind him"). Fire ONLY when the shot means something:
##   1. Ball is near the target goal (cannon it — can legitimately SCORE), or
##   2. Ball is ON the firing line: goal-side of us AND within SHOT_LINE_TOL of
##      the player->goal ray (missile impulse then redirects it downrange), or
##   3. An enemy is aligned in a shootable lane (the old body-shot fantasy).
func _wants_shot() -> bool:
	if _target_goal == null or _job == "DEAD":
		return false
	# 1. Clear shot: the ball is near the target goal.
	if _ball != null:
		var gp := _target_goal.global_position
		var bp := _ball.global_position
		if abs(bp.x - gp.x) < BALL_AT_GOAL and abs(bp.y - gp.y) < BALL_AT_GOAL:
			return true
		# 2. Ball on the firing line.
		if _ball_on_firing_line():
			return true
	# 3. Enemy aligned in a shootable lane.
	var enemy := _nearest_enemy()
	if enemy != null:
		var dy: float = abs(enemy.global_position.y - player.global_position.y) # explicit float: abs() infers Variant through :=
		var dist := player.global_position.distance_to(enemy.global_position)
		if dy < SHOOT_ALIGN_DY and dist < SHOOT_RANGE:
			return true
	return false

## M4a: is the ball goal-side of us AND within tolerance of the player->goal ray?
## Manual determinant (no Vector2.cross API assumptions): perp = |cross(b-p, g-p)| / |g-p|.
func _ball_on_firing_line() -> bool:
	if _ball == null or _target_goal == null:
		return false
	var p := player.global_position
	var g := _target_goal.global_position
	var b := _ball.global_position
	var lx := g.x - p.x
	var ly := g.y - p.y
	var line_len := sqrt(lx * lx + ly * ly)
	if line_len < 1.0:
		return false
	var bx := b.x - p.x
	var by := b.y - p.y
	var along := (bx * lx + by * ly) / line_len
	if along < 0.0:
		return false # ball is BEHIND us — shooting is pointless (the Sniper fumble)
	var perp := absf(bx * ly - by * lx) / line_len
	return perp < SHOT_LINE_TOL

func _enemy_in_engage_range() -> bool:
	var enemy := _nearest_enemy()
	if enemy == null:
		return false
	# Personality "power" scales melee aggression: Striker (1.0) reaches widest,
	# Sniper (0.2) stays narrow. Weights shape wants, never the body (invariant #7).
	var power := float(personality.get("power", 0.5))
	var ex := 48.0 * (0.5 + power)
	var ey := 40.0 * (0.5 + power)
	var ep := enemy.global_position
	var pp := player.global_position
	return abs(ep.x - pp.x) < ex and abs(ep.y - pp.y) < ey

func _noisy_aim(dir: Vector2) -> Vector2:
	if dir.length() < 0.001:
		return Vector2.ZERO
	return dir.rotated(_rng.randf_range(-aim_noise, aim_noise))

func _nearest_enemy() -> Node2D:
	var best: Node2D = null
	var best_dist := INF
	for e in _enemies:
		if not is_instance_valid(e):
			continue
		var d := player.global_position.distance_to(e.global_position)
		if d < best_dist:
			best_dist = d
			best = e
	return best

#######################################################################################################################################################
## PERCEPTION — cached on reroll; group lookups are cheap and self-healing
#######################################################################################################################################################
func _perceive() -> void:
	if _ball == null or not is_instance_valid(_ball):
		var balls := get_tree().get_nodes_in_group("balls")
		if balls.size() > 0:
			_ball = balls[0]
	# M4a: map height for lane math + platform positions for lane-blocking tests.
	# Platforms are group-tagged once (map_platform.tscn); all 7 platformconfigs
	# instance that scene, so this reads ANY map's geometry with zero hardcoding.
	_map_h = player.get_viewport().get_visible_rect().size.y
	_platforms.clear()
	for p in get_tree().get_nodes_in_group("platforms"):
		if p is Node2D and is_instance_valid(p):
			_platforms.append((p as Node2D).global_position)
	# Goals: matched by NAME (group membership is case-split in this codebase:
	# goals use lowercase "coldteam"/"hotteam", players use CamelCase — preserve).
	var hot: Node2D = null
	var cold: Node2D = null
	for g in get_tree().get_nodes_in_group("goals"):
		if g.name == "HotGoal":
			hot = g
		elif g.name == "ColdGoal":
			cold = g
	var i_am_cold := player.is_in_group("ColdTeam")
	_own_goal = cold if i_am_cold else hot
	_target_goal = hot if i_am_cold else cold
	# Everyone else: filter to real players (the playerN scenes tag their Sprite
	# children with "players" too) and split by team.
	_enemies.clear()
	_teammates.clear()
	for n in get_tree().get_nodes_in_group("players"):
		if n == player or not (n is PlayerCharacter):
			continue
		if n.is_in_group("ColdTeam") == i_am_cold:
			_teammates.append(n)
		else:
			_enemies.append(n)

#######################################################################################################################################################
## LANES (M4a) — user's design: map height / 3 = top/middle/bottom lanes.
## Platform patterns TEND to conform; we test the REAL geometry, not the pattern.
#######################################################################################################################################################
func lane_of(y: float) -> int:
	var band := _map_h / 3.0
	if band <= 0.0:
		return 1
	return clampi(int(y / band), 0, 2)

## M4a: is a map platform sitting in the ball->goal corridor? (x-span overlap
## plus a one-band-height y window around the ball). Used to reroute pushes:
## blocked lane => juggle the ball OVER the column (user: vertical patterns
## "block the ball from advancing" — now they're obstacles to play AROUND).
func _lane_blocked(ball_x: float, goal_x: float) -> bool:
	if _platforms.is_empty():
		return false
	var lo := minf(ball_x, goal_x) - PLAT_HALF_W
	var hi := maxf(ball_x, goal_x) + PLAT_HALF_W
	var band := _map_h / 3.0
	for p in _platforms:
		var pp: Vector2 = p
		if pp.x >= lo and pp.x <= hi and abs(pp.y - _ball_y()) < band:
			return true
	return false

func _ball_y() -> float:
	return _ball.global_position.y if _ball != null else 0.0

## Quantized move axis toward a target x (shared by movement + stuck detection).
func _axis_toward(target_x: float) -> float:
	var dx := target_x - player.global_position.x
	if abs(dx) > DEADZONE_PX:
		return signf(dx)
	return 0.0

#######################################################################################################################################################
## INTENT BUILDING — every frame; edges via pulse()/pulse_release() (invariant #5)
#######################################################################################################################################################
func _build_intent() -> BrainIntent:
	var intent := BrainIntent.new()
	var jump_level := _clock < _jump_win_until
	var attack_level := _clock < _attack_win_until
	var block_level := _clock < _block_win_until

	# Move axis: quantized {-1, 0, 1} toward the job target (invariant #2).
	var axis := _axis_toward(_target.x)
	# Block reflex overrides facing: the wall spawns at player + 16*facing, so we
	# must face the incoming ball for it to land between ball and goal.
	if block_level and _ball != null:
		var bdx := _ball.global_position.x - player.global_position.x
		if abs(bdx) > DEADZONE_PX:
			axis = signf(bdx)
	intent.move_left_right = axis
	intent.move_up_down = -1.0 if _want_combo else 0.0

	# Aim convention (M2-verified in-play): aim_left_right = dir.x,
	# aim_up_down = dir.y (world space, Godot Y-down) => missiles fly at dir.
	intent.aim_left_right = _aim.x
	intent.aim_up_down = _aim.y

	# A button: pulse on window open (jump), release on window close (the
	# variable-jump cut + from_meteor/raycast reset), held level for combos.
	intent.jump_pressed = pulse("jump", jump_level)
	intent.jump_released = pulse_release("jump", jump_level)
	intent.jump_held = jump_level or _want_combo
	intent.up_hold = jump_level # floaty ascent under variable_gravity() * 0.8
	intent.attack_pressed = pulse("attack", attack_level)
	intent.block_pressed = pulse("block", block_level)
	intent.special_held = false # player_special() is a TODO pass; Y stays holstered
	return intent
