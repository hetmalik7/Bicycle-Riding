class_name TouchControls
extends Control
## Thin controller for the on-screen controls.
##
## On foot the walk stick (Joystick), the Interact button and (near the parked
## bike) the Status button are shown; on the bike the drive buttons (steer,
## brake, pedal, shift up/down, reset) come back and the stick hides. The drive
## buttons are TouchScreenButton nodes in touch_controls.tscn whose art, pressed
## states and InputMap actions (accelerate, brake, steer_left, steer_right,
## shift_up, shift_down, reset, interact) live in the scene. The stick is mapped onto those same actions
## here, so the player and the bike only ever read the InputMap. This script
## places everything for the current viewport size, follows the player's mode,
## shows the contextual Interact label (Mount, Collect, ...), hides the
## controls while the bag / status overlay is open and releases held input
## when the app pauses or loses focus.

signal status_pressed

# Display radii in canvas units (stick is drawn at this size; button texture
# radius x the buttons' 0.5 scale).
const STEER_RADIUS := 68.0
const BRAKE_RADIUS := 64.0
const PEDAL_RADIUS := 85.0
const RESET_RADIUS := 42.0
const SHIFT_RADIUS := 50.0
const INTERACT_RADIUS := 56.0
const STATUS_RADIUS := 52.0
const JOY_RADIUS := 92.0
# Top-right corner kept free for the bag button (HUD overlay).
const BAG_RESERVED := 112.0

@onready var _joystick: WalkStick = $Joystick
@onready var _steer_left: TouchScreenButton = $SteerLeft
@onready var _steer_right: TouchScreenButton = $SteerRight
@onready var _brake_front: TouchScreenButton = $FrontBrake
@onready var _brake_rear: TouchScreenButton = $RearBrake
@onready var _brake_front_label: Label = $FrontBrakeLabel
@onready var _brake_rear_label: Label = $RearBrakeLabel
@onready var _camera: TouchScreenButton = $Camera
@onready var _pedal: TouchScreenButton = $Pedal
@onready var _reset: TouchScreenButton = $Reset
@onready var _interact: TouchScreenButton = $Interact
@onready var _status: TouchScreenButton = $Status
@onready var _shift_up: TouchScreenButton = $ShiftUp
@onready var _shift_down: TouchScreenButton = $ShiftDown
@onready var _action_hint: Label = $ActionHint
@onready var _drive_buttons: Array[TouchScreenButton] = [
	_steer_left, _steer_right, _brake_front, _brake_rear, _camera, _pedal, _reset, _shift_up, _shift_down,
]
@onready var _all_buttons: Array[TouchScreenButton] = [
	_steer_left, _steer_right, _brake_front, _brake_rear, _camera, _pedal, _reset, _interact, _status,
	_shift_up, _shift_down,
]

var _player: Player
var _on_bike: bool = true
var _modal: bool = false
var _action_label: String = ""
var _has_interaction: bool = false
var _interact_center: Vector2 = Vector2.ZERO
var _joy_strengths: Dictionary = {}


func _ready() -> void:
	add_to_group("touch_controls")
	_player = get_tree().get_first_node_in_group("player") as Player
	assert(_player != null, "TouchControls needs a Player node in the scene (group 'player').")
	_joystick.vector_changed.connect(_on_joystick_vector)
	resized.connect(_layout)
	_refresh()
	_layout()


func _process(_delta: float) -> void:
	_refresh()


func _notification(what: int) -> void:
	if not is_node_ready():
		return
	match what:
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_release_all()


## True when a look-drag starting at `point` should be ignored because it would
## land on the walk stick, a visible button, or an open overlay.
func blocks_look(point: Vector2) -> bool:
	if _is_modal():
		return true
	if _joystick.visible and point.distance_to(_joystick.position + _joystick.size * 0.5) <= JOY_RADIUS * 1.1:
		return true
	for button in _all_buttons:
		if button.visible and _hits(button, point):
			return true
	return false


func _is_modal() -> bool:
	var hud := get_tree().get_first_node_in_group("hud")
	return hud != null and bool(hud.is_modal_open())


func _refresh() -> void:
	var on_bike := _player.is_on_bike()
	var modal := _is_modal()
	if on_bike != _on_bike or modal != _modal:
		_on_bike = on_bike
		_modal = modal
		if _on_bike or _modal:
			_joystick.reset()
			_release_actions()
		_layout()
	_refresh_interaction()
	_apply_visibility()


func _refresh_interaction() -> void:
	var action := _player.current_interaction()
	_has_interaction = not action.is_empty()
	var label := str(action.get("label", ""))
	if label != _action_label:
		_action_label = label
		_action_hint.text = label
		_place_action_hint()


func _apply_visibility() -> void:
	for button in _drive_buttons:
		button.visible = _on_bike and not _modal
	_brake_front_label.visible = _on_bike and not _modal
	_brake_rear_label.visible = _on_bike and not _modal
	_joystick.visible = not _on_bike and not _modal
	var show_interact := not _modal and _has_interaction
	_interact.visible = show_interact
	_action_hint.visible = show_interact and not _action_label.is_empty()
	_status.visible = not _modal and not _on_bike and _player.is_near_bike()


func _layout() -> void:
	# TouchScreenButton is Node2D-based, so it cannot sit in a container;
	# place the controls from the viewport size and anchor them to the corners.
	var w := size.x
	var h := size.y

	# Walk stick, bottom-left of the thumb zone.
	var joy_center := Vector2(JOY_RADIUS + h * 0.10, h - JOY_RADIUS - h * 0.11)
	_joystick.size = Vector2(JOY_RADIUS, JOY_RADIUS) * 2.0
	_joystick.position = joy_center - Vector2(JOY_RADIUS, JOY_RADIUS)

	# Bike controls: steer bottom-left, two brake buttons + pedal bottom-right,
	# camera and reset top-right just left of the bag button.
	var steer_y := h - (STEER_RADIUS + h * 0.11)
	var steer_left_center := Vector2(STEER_RADIUS + h * 0.10, steer_y)
	_place(_steer_left, steer_left_center)
	_place(_steer_right, steer_left_center + Vector2(STEER_RADIUS * 2.25, 0.0))

	var pedal_center := Vector2(w - PEDAL_RADIUS - h * 0.085, h - PEDAL_RADIUS - h * 0.12)
	_place(_pedal, pedal_center)
	var brake_y := h - BRAKE_RADIUS - h * 0.115
	var brake_front_center := Vector2(
		pedal_center.x - PEDAL_RADIUS - BRAKE_RADIUS - h * 0.05, brake_y)
	var brake_rear_center := brake_front_center + Vector2(-(BRAKE_RADIUS * 2.0 + h * 0.03), 0.0)
	_place(_brake_front, brake_front_center)
	_place(_brake_rear, brake_rear_center)
	_place_brake_label(_brake_front_label, brake_front_center)
	_place_brake_label(_brake_rear_label, brake_rear_center)
	_place(_reset, Vector2(w - BAG_RESERVED - RESET_RADIUS, RESET_RADIUS + h * 0.045))
	_place(_camera, Vector2(w - BAG_RESERVED - RESET_RADIUS * 3.0 - 16.0, RESET_RADIUS + h * 0.045))

	# Gear shifters: two stacked-chevron buttons side by side above the pedal,
	# clear of the pedal, brake, reset, bag and Interact buttons.
	var shift_y := pedal_center.y - PEDAL_RADIUS - SHIFT_RADIUS - h * 0.07
	var shift_up_center := Vector2(pedal_center.x + 8.0, shift_y)
	var shift_down_center := shift_up_center + Vector2(-(SHIFT_RADIUS * 2.0 + h * 0.035), 0.0)
	_place(_shift_up, shift_up_center)
	_place(_shift_down, shift_down_center)

	# Interact: bottom-right on foot (where the pedal sits on the bike), and
	# stacked above the rear brake on the bike so it is clear of all drive buttons.
	var interact_center: Vector2
	if _on_bike:
		interact_center = Vector2(brake_rear_center.x,
			brake_rear_center.y - BRAKE_RADIUS - INTERACT_RADIUS - h * 0.025)
	else:
		interact_center = Vector2(w - INTERACT_RADIUS - h * 0.085, h - INTERACT_RADIUS - h * 0.12)
	_place(_interact, interact_center)
	# Status ("3D repair view") sits left of Interact when the bike is in reach.
	_place(_status, interact_center + Vector2(-(INTERACT_RADIUS + STATUS_RADIUS + 14.0), 0.0))

	# Context label above the Interact button.
	_interact_center = interact_center
	_place_action_hint()


## Keeps the prompt above Interact but widens and shifts it left when the text
## is longer than 280 px (e.g. "Pick Up Broken Brakes"), keeping it on screen.
func _place_action_hint() -> void:
	if _interact_center == Vector2.ZERO:
		return
	var w := size.x
	var needed := maxf(280.0, _action_hint.get_minimum_size().x + 24.0)
	var width := minf(needed, maxf(120.0, w - 16.0))
	_action_hint.size = Vector2(width, 34.0)
	var x := clampf(_interact_center.x - width * 0.5, 8.0, maxf(8.0, w - 8.0 - width))
	_action_hint.position = Vector2(x, _interact_center.y - INTERACT_RADIUS - 44.0)


func _place(button: TouchScreenButton, center: Vector2) -> void:
	# A TouchScreenButton draws its texture from the node position (top-left),
	# and shape_centered centres the round touch area inside that texture.
	# Layout works in circle centres, so shift the node back by half the
	# displayed texture to put the circle centre (and touch area) at `center`.
	var half_texture := button.texture_normal.get_size() * button.scale * 0.5
	button.position = center - half_texture


func _place_brake_label(label: Label, center: Vector2) -> void:
	label.size = Vector2(140.0, 24.0)
	label.position = center + Vector2(-70.0, BRAKE_RADIUS + 4.0)


func _hits(button: TouchScreenButton, point: Vector2) -> bool:
	var center := button.position + button.texture_normal.get_size() * button.scale * 0.5
	var shape := button.shape as CircleShape2D
	return shape != null and point.distance_to(center) <= shape.radius * button.scale.x


func _on_status_pressed() -> void:
	status_pressed.emit()


func _on_joystick_vector(v: Vector2) -> void:
	# Stick up = walk forward, left = strafe left; the same InputMap actions the
	# keyboard and the bike buttons use, with analog strength.
	_set_joy_strength(&"accelerate", clampf(-v.y, 0.0, 1.0))
	_set_joy_strength(&"brake", clampf(v.y, 0.0, 1.0))
	_set_joy_strength(&"steer_left", clampf(-v.x, 0.0, 1.0))
	_set_joy_strength(&"steer_right", clampf(v.x, 0.0, 1.0))


func _set_joy_strength(action: StringName, strength: float) -> void:
	if is_equal_approx(float(_joy_strengths.get(action, 0.0)), strength):
		return
	_joy_strengths[action] = strength
	if strength > 0.0:
		Input.action_press(action, strength)
	else:
		Input.action_release(action)


## Releases every joystick-driven action (mode switch, modal overlay).
func _release_actions() -> void:
	for action in [&"accelerate", &"brake", &"steer_left", &"steer_right"]:
		_set_joy_strength(action, 0.0)


func _release_all() -> void:
	# If a finger is down when the app pauses or focus is lost, its release
	# event never arrives and the TouchScreenButton stays pressed (and keeps
	# its InputMap action held). A TouchScreenButton drops its press when it
	# is hidden, so hide the buttons for a frame and show them again. The stick
	# is reset directly.
	_joystick.reset()
	for button in _all_buttons:
		button.visible = false
	_restore_buttons.call_deferred()


func _restore_buttons() -> void:
	_apply_visibility()
