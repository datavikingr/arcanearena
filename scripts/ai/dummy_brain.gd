class_name DummyBrain
extends PlayerBrain

## Chaos monkey: random axes, randomized button holds. Holds are levels; the
## edge fields (jump_pressed, jump_released, attack_pressed, block_pressed) are
## derived through pulse()/pulse_release(), so the wizard never hovers
## (invariant #5). M2 exit-test material + the all-AI spectator demo source.
## Not competitive — that's ReactiveBrain's job (M3). No perception, no goals:
## pure noise through the shared pipeline, which is the point.

@export var reaction_interval: float = 0.35 # seconds between re-rolls (jittered ±50%)
@export var move_chance: float = 0.75 # chance of a non-zero move axis per re-roll
@export var aim_chance: float = 0.4 # chance of a random 8-way aim per re-roll
@export var hold_chance: float = 0.3 # chance of starting each button hold per re-roll
@export var hold_min: float = 0.1 # minimum hold duration, seconds
@export var hold_max: float = 0.7 # maximum hold duration, seconds

var _rng := RandomNumberGenerator.new()
var _clock := 0.0
var _reroll := 0.0
var _levels := {"jump": false, "attack": false, "block": false, "special": false, "up": false}
var _hold_until := {} # button -> clock time the current hold expires
var _plan_move := Vector2.ZERO # x: {-1,0,1}, y: +1 up / -1 down (BrainIntent convention)
var _plan_aim := Vector2.ZERO # world-space aim direction; zero = melee-only

func _ready() -> void:
	_rng.randomize()
	for key in _levels.keys():
		_hold_until[key] = 0.0

func decide(delta: float) -> BrainIntent:
	_clock += delta
	_reroll -= delta
	if _reroll <= 0.0:
		_reroll = reaction_interval * (0.5 + _rng.randf())
		_roll_axes()
		_roll_holds()
	# Expire holds against the clock; levels are the truth, edges are derived.
	for key in _levels.keys():
		_levels[key] = _clock < _hold_until[key]
	return _build_intent()

func _build_intent() -> BrainIntent:
	var intent := BrainIntent.new()
	intent.move_left_right = _plan_move.x
	intent.move_up_down = _plan_move.y
	intent.aim_left_right = _plan_aim.x
	intent.aim_up_down = _plan_aim.y
	intent.up_hold = _levels["up"]
	intent.special_held = _levels["special"]
	intent.jump_pressed = pulse("jump", _levels["jump"])
	intent.jump_released = pulse_release("jump", _levels["jump"])
	intent.jump_held = _levels["jump"] # A hold LEVEL: gates the A+Down SLIDE/METEOR branch in _apply_intent()
	intent.attack_pressed = pulse("attack", _levels["attack"])
	intent.block_pressed = pulse("block", _levels["block"])
	return intent

func _roll_axes() -> void:
	if _rng.randf() < move_chance:
		_plan_move = Vector2(float(_rng.randi_range(-1, 1)), float(_rng.randi_range(-1, 1)))
	else:
		_plan_move = Vector2.ZERO
	if _rng.randf() < aim_chance:
		# Quantized 8-way aim, world space (Godot Y-down): legible in-play.
		_plan_aim = Vector2.from_angle(float(_rng.randi_range(0, 7)) * TAU / 8.0)
	else:
		_plan_aim = Vector2.ZERO

func _roll_holds() -> void:
	for key in _levels.keys():
		if _rng.randf() < hold_chance:
			_hold_until[key] = _clock + _rng.randf_range(hold_min, hold_max)