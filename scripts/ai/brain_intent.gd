class_name BrainIntent
extends RefCounted

## The typed input contract between a Brain and a PlayerCharacter.
## A Brain produces one of these every physics frame; the player consumes it and
## nothing else. AI-ness is orthogonal to player color: any wizard, any team,
## any input action set can be driven by any Brain.

# --- Axes ---------------------------------------------------------------
# Human fills these from the InputMap; AI quantizes to {-1, 0, 1}.
var move_left_right: float = 0 # +1 right, -1 left (D-pad & L-stick X axis)
var move_up_down: float = 0 # +1 = up, -1 = down (matches Input.get_axis(negative, positive))
var aim_left_right: float = 0 # Right-stick X; magnitude < 0.25 on both axes = melee, not missile
var aim_up_down: float = 0 # Right-stick Y

# --- Buttons ----------------------------------------------------------------
# Edge fields are PULSES: true for exactly one physics frame, like is_action_just_pressed.
# An AI that holds "want jump" every frame re-triggers State.JUMP every frame and
# the wizard HOVERS (player_jump() resets velocity.y each frame). Use PlayerBrain.pulse().
var jump_pressed: bool = false # A button pulse - for jumps
var jump_held: bool = false # A button hold - for slides and meteors
var jump_released: bool = false # A button release - variable jump height, resetting after meteor
var attack_pressed: bool = false # X button - melee or missile (see aim magnitude)
var block_pressed: bool = false # B button - wall on floor, platform in air
var special_held: bool = false # Y button - special_state (TODO in player_special())
var up_hold: bool = false # D-pad & L-stick Up hold - feeds variable_gravity() floaty jumps

# NOTE: the old input_handling() also gathered input_attack_hold / input_block_hold,
# but they were never consumed (dead vars). BrainIntent deliberately omits them.