class_name PlayerBrain
extends Node

## Base class for all input sources. A brain is a Node child of its PlayerCharacter,
## freed with it. It is PULL-based: the player calls decide() once per physics frame
## and applies the returned BrainIntent through the exact same pipeline humans use.
## Brains never touch velocity, states, or the InputMap on the player's behalf —
## they only express intent. No hidden AI advantages, no hidden AI bugs.

var player: PlayerCharacter # The wizard we drive. Set by construct_brain() before add_child().
var _prev_pressed := {} # Rising-edge memory for pulse()
var _prev_released := {} # Falling-edge memory for pulse_release()

## Returns true ONLY on the frame a held state transitions false -> true.
## Required because input_jump is is_action_just_pressed (1-frame pulse); an AI
## that holds "want jump" every frame re-triggers State.JUMP every frame and the
## wizard HOVERS (player_jump() resets velocity.y each frame).
func pulse(key: String, now: bool) -> bool:
	var was: bool = _prev_pressed.get(key, false)
	_prev_pressed[key] = now
	return now and not was

## Returns true ONLY on the frame a held state transitions true -> false.
## Mirror of pulse(), with its own memory dict so rising and falling edges never
## clobber each other. Needed for input_jump_released: the variable-jump-height
## cut and the from_meteor/raycast reset in _apply_intent() only fire on release.
func pulse_release(key: String, now: bool) -> bool:
	var was: bool = _prev_released.get(key, false)
	_prev_released[key] = now
	return was and not now

## The contract: produce one BrainIntent per physics frame.
## delta is the physics-tick delta (same value the player's _physics_process gets).
## HumanBrain polls the InputMap; AI brains (M2+) synthesize. The base returns an
## empty intent — a brain-less wizard stands idle. Override in subclasses.
func decide(_delta: float) -> BrainIntent:
	return BrainIntent.new()