class_name TestDummyBrain
extends PlayerBrain

## M2 verification harness: polls each possible input in a fixed, labeled
## sequence, looping forever. Deterministic by design — every move is a named
## pattern applied for a known duration, so the whole moveset is observable on
## demand: run, jump, squat, stretch, slide, meteor, melee, missile (all aim
## signs), block, platform, special. Prints each move transition to the console.
##
## Edge fields (jump_pressed, jump_released, attack_pressed, block_pressed) are
## derived from hold LEVELS through pulse()/pulse_release(), so the wizard never
## hovers (invariant #5). Levels are "is the button down this frame"; edges are
## the 1-frame transitions, exactly like the InputMap's just_pressed/just_released.
##
## Sequence (durations in seconds; attack moves spaced >= 1.0s = AttackCooldown):
##   IDLE -> RUN_RIGHT -> RUN_LEFT -> SQUAT -> STRETCH -> JUMP -> METEOR ->
##   A_RELEASE -> SLIDE -> MELEE -> MISSILE_RIGHT -> MISSILE_UP ->
##   MISSILE_DIAG -> BLOCK_GROUND -> JUMP_PLATFORM -> SPECIAL -> (loop)
##
## AIM-SIGN VERIFICATION: MISSILE_* moves aim at known world directions
## (right, up, up-right). If missiles fly exactly those directions, the
## aim_left_right=dir.x / aim_up_down=dir.y convention (world space, Godot
## Y-down) is confirmed. If MISSILE_UP flies DOWN instead of up, flip the sign
## of intent.aim_up_down in _build_intent() — one line.

const PRESS_WINDOW := 0.05 # seconds an attack/block hold-level stays true (fires one pulse)
const PLATFORM_BLOCK_AT := 0.35 # seconds into JUMP_PLATFORM when the mid-air B press fires

var _sequence: Array = [] # [{name: String, duration: float, apply: Callable}]
var _move_index := 0
var _move_t := 0.0
# Plan fields — written by the move functions, read by _build_intent()
var _plan_move_x := 0.0
var _plan_move_y := 0.0 # +1 up, -1 down (BrainIntent convention)
var _plan_aim := Vector2.ZERO # world-space aim direction; zero = melee-only
var _plan_jump := false # A hold level
var _plan_attack := false # X hold level
var _plan_block := false # B hold level
var _plan_special := false # Y hold level
var _plan_up := false # Up hold level (variable_gravity floaty jumps)

func _ready() -> void:
	_sequence = [
		{"name": "IDLE", "duration": 0.8, "apply": Callable(self, "_mv_idle")},
		{"name": "RUN_RIGHT", "duration": 0.8, "apply": Callable(self, "_mv_run_right")},
		{"name": "RUN_LEFT", "duration": 0.8, "apply": Callable(self, "_mv_run_left")},
		{"name": "SQUAT", "duration": 0.6, "apply": Callable(self, "_mv_squat")},
		{"name": "STRETCH", "duration": 0.6, "apply": Callable(self, "_mv_stretch")},
		{"name": "JUMP", "duration": 0.6, "apply": Callable(self, "_mv_jump")},
		{"name": "METEOR", "duration": 0.8, "apply": Callable(self, "_mv_meteor")},
		{"name": "A_RELEASE", "duration": 0.4, "apply": Callable(self, "_mv_a_release")},
		{"name": "SLIDE", "duration": 0.8, "apply": Callable(self, "_mv_slide")},
		{"name": "MELEE", "duration": 1.2, "apply": Callable(self, "_mv_melee")},
		{"name": "MISSILE_RIGHT", "duration": 1.2, "apply": Callable(self, "_mv_missile_right")},
		{"name": "MISSILE_UP", "duration": 1.2, "apply": Callable(self, "_mv_missile_up")},
		{"name": "MISSILE_DIAG", "duration": 1.2, "apply": Callable(self, "_mv_missile_diag")},
		{"name": "BLOCK_GROUND", "duration": 0.8, "apply": Callable(self, "_mv_block_ground")},
		{"name": "JUMP_PLATFORM", "duration": 1.2, "apply": Callable(self, "_mv_jump_platform")},
		{"name": "SPECIAL", "duration": 0.8, "apply": Callable(self, "_mv_special")},
	]
	print("TestDummyBrain: %d-move sequence, %s" % [_sequence.size(), _move_names()])

func decide(delta: float) -> BrainIntent:
	_move_t += delta
	while _move_t >= float(_sequence[_move_index]["duration"]):
		_move_t -= float(_sequence[_move_index]["duration"])
		_move_index = (_move_index + 1) % _sequence.size()
		print("TestDummyBrain [%d/%d]: %s" % [_move_index + 1, _sequence.size(), _sequence[_move_index]["name"]])
	_sequence[_move_index]["apply"].call(_move_t)
	return _build_intent()

## Contract -> BrainIntent. Edge fields are 1-frame pulses derived from the
## hold levels via pulse()/pulse_release() — the invariant #5 machinery.
func _build_intent() -> BrainIntent:
	var intent := BrainIntent.new()
	intent.move_left_right = _plan_move_x
	intent.move_up_down = _plan_move_y
	# Aim convention (verify in-play via MISSILE_* moves): aim_left_right = dir.x,
	# aim_up_down = dir.y (world direction, Godot Y-down) makes missiles fly at
	# exactly dir — the double rotation in player_aim()/player_missile() cancels.
	intent.aim_left_right = _plan_aim.x
	intent.aim_up_down = _plan_aim.y
	intent.up_hold = _plan_up
	intent.special_held = _plan_special
	intent.jump_pressed = pulse("jump", _plan_jump)
	intent.jump_released = pulse_release("jump", _plan_jump)
	intent.jump_held = _plan_jump # A hold LEVEL: gates the A+Down SLIDE/METEOR branch in _apply_intent()
	intent.attack_pressed = pulse("attack", _plan_attack)
	intent.block_pressed = pulse("block", _plan_block)
	return intent

func _set_plan(move_x: float, move_y: float, aim: Vector2, jump: bool, attack: bool, block: bool, special: bool, up: bool) -> void:
	_plan_move_x = move_x
	_plan_move_y = move_y # +1 up, -1 down
	_plan_aim = aim
	_plan_jump = jump
	_plan_attack = attack
	_plan_block = block
	_plan_special = special
	_plan_up = up

func _move_names() -> String:
	var names: PackedStringArray = []
	for move in _sequence:
		names.append(move["name"])
	return ", ".join(names)

#######################################################################################################################################################
## MOVES — each sets the full plan, explicitly. No carry-over surprises.
#######################################################################################################################################################
func _mv_idle(_t: float) -> void:
	_set_plan(0.0, 0.0, Vector2.ZERO, false, false, false, false, false)

func _mv_run_right(_t: float) -> void:
	_set_plan(1.0, 0.0, Vector2.ZERO, false, false, false, false, false)

func _mv_run_left(_t: float) -> void:
	_set_plan(-1.0, 0.0, Vector2.ZERO, false, false, false, false, false)

func _mv_squat(_t: float) -> void:
	_set_plan(0.0, -1.0, Vector2.ZERO, false, false, false, false, false)

func _mv_stretch(_t: float) -> void:
	_set_plan(0.0, 1.0, Vector2.ZERO, false, false, false, false, true)

func _mv_jump(_t: float) -> void:
	_set_plan(0.0, 0.0, Vector2.ZERO, true, false, false, false, true)

func _mv_meteor(_t: float) -> void:
	# A held + Down while in the air = METEOR (we're airborne from JUMP move).
	_set_plan(0.0, -1.0, Vector2.ZERO, true, false, false, false, false)

func _mv_a_release(_t: float) -> void:
	# A released: falling-edge pulse resets from_meteor, re-enables the raycast,
	# and cuts upward velocity. Lands us on the floor for SLIDE.
	_set_plan(0.0, 0.0, Vector2.ZERO, false, false, false, false, false)

func _mv_slide(_t: float) -> void:
	# A held + Down on the floor = SLIDE (2x push force).
	_set_plan(0.0, -1.0, Vector2.ZERO, true, false, false, false, false)

func _mv_melee(t: float) -> void:
	# X pressed, no aim = melee. Level true only for PRESS_WINDOW so the next
	# attack move gets a fresh rising edge (and respects the 1s cooldown).
	_set_plan(0.0, 0.0, Vector2.ZERO, false, t < PRESS_WINDOW, false, false, false)

func _mv_missile_right(t: float) -> void:
	# X pressed while aiming right = missile, world direction (1, 0).
	_set_plan(0.0, 0.0, Vector2(1.0, 0.0), false, t < PRESS_WINDOW, false, false, false)

func _mv_missile_up(t: float) -> void:
	# The aim-sign test: world up is -Y in Godot. If the missile flies UP, the
	# convention holds; if it flies DOWN, flip aim_up_down's sign in _build_intent().
	_set_plan(0.0, 0.0, Vector2(0.0, -1.0), false, t < PRESS_WINDOW, false, false, false)

func _mv_missile_diag(t: float) -> void:
	# Up-right diagonal: aims both signs at once.
	_set_plan(0.0, 0.0, Vector2(1.0, -1.0).normalized(), false, t < PRESS_WINDOW, false, false, false)

func _mv_block_ground(t: float) -> void:
	# B pressed on the floor = BLOCK (magic wall in front).
	_set_plan(0.0, 0.0, Vector2.ZERO, false, false, t < PRESS_WINDOW, false, false)

func _mv_jump_platform(t: float) -> void:
	# A at t=0 (jump pulse), then B mid-air = PLATFORM (magic floor below us).
	var block_pulse := t >= PLATFORM_BLOCK_AT and t < PLATFORM_BLOCK_AT + PRESS_WINDOW
	_set_plan(0.0, 0.0, Vector2.ZERO, true, false, block_pulse, false, false)

func _mv_special(_t: float) -> void:
	# Y held = SPECIAL state (animation only; player_special() is a TODO pass).
	_set_plan(0.0, 0.0, Vector2.ZERO, false, false, false, true, false)