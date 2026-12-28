class_name HumanBrain
extends PlayerBrain

## The human input source. This is the old input_handling() gather block, moved
## verbatim from player_behavior.gd and translated into a BrainIntent — not
## rewritten. Humans and AI share one pipeline through BrainIntent, so the AI
## can't secretly get unfair advantages or bugs.

func decide(_delta: float) -> BrainIntent:
	var intent := BrainIntent.new()
	# Gathering input data (verbatim from player_behavior.gd input_handling())
	intent.move_left_right = Input.get_axis(player.player_input_left, player.player_input_right) # D-pad & L-stick X axis
	intent.move_up_down = Input.get_axis(player.player_input_down, player.player_input_up) # D-pad & L-stick Y axis
	intent.up_hold = Input.is_action_pressed(player.player_input_up) # D-pad & L-stick Up button hold - for variable_gravity()
	intent.aim_left_right = Input.get_joy_axis(player.player_index, JOY_AXIS_RIGHT_X) # Right Joystick X
	intent.aim_up_down = Input.get_joy_axis(player.player_index, JOY_AXIS_RIGHT_Y) # Right Joystick Y
	intent.jump_pressed = Input.is_action_just_pressed(player.player_input_A) # A button pulse - for jumps
	intent.jump_held = Input.is_action_pressed(player.player_input_A) # A button hold - for slides and meteors
	intent.jump_released = Input.is_action_just_released(player.player_input_A) # A button release - for variable jump height, resetting after meteor
	intent.attack_pressed = Input.is_action_just_pressed(player.player_input_X) # X Button
	intent.block_pressed = Input.is_action_just_pressed(player.player_input_B) # B button
	intent.special_held = Input.is_action_pressed(player.player_input_Y) # Y button
	# NOTE: input_attack_hold / input_block_hold were gathered here too, but are
	# never consumed downstream (dead vars). BrainIntent omits them on purpose.
	return intent