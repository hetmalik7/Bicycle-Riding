class_name WalkStick
extends Control
## On-screen thumb stick for walking. Drawn in code on purpose: it is a
## continuous widget whose knob follows the thumb every frame (virtual joystick).
## It only reports a vector; TouchControls maps
## that to InputMap actions.

signal vector_changed(vector: Vector2)

## Distance in canvas units from the centre to the outer edge of the stick.
@export var radius: float = 92.0
## Radius of the moving knob.
@export var knob_radius: float = 36.0
## Fraction of the radius the knob must leave before the stick reports input.
@export var deadzone: float = 0.12

var vector: Vector2 = Vector2.ZERO:
	set(value):
		if value.is_equal_approx(vector):
			return
		vector = value
		vector_changed.emit(vector)

var _tracking: bool = false
var _finger: int = -1
var _knob_offset: Vector2 = Vector2.ZERO


func _ready() -> void:
	size = Vector2(radius, radius) * 2.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process_input(true)


## Drops the current touch and reports a zero vector (mode change, focus loss).
func reset() -> void:
	if _tracking:
		_release()
	else:
		_set_knob(Vector2.ZERO)


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			if not _tracking and _inside(touch.position):
				_tracking = true
				_finger = touch.index
				_update(touch.position)
				get_viewport().set_input_as_handled()
		elif _tracking and touch.index == _finger:
			_release()
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if _tracking and drag.index == _finger and _finger >= 0:
			_update(drag.position)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		# Desktop convenience: mouse drag inside the stick works like a thumb.
		# The press is ignored while a finger is already driving the stick, which
		# also swallows Android's emulated mouse events from that same touch.
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT:
			if button.pressed:
				if not _tracking and _inside(button.position):
					_tracking = true
					_finger = -1
					_update(button.position)
					get_viewport().set_input_as_handled()
			elif _tracking and _finger == -1:
				_release()
				get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion:
		if _tracking and _finger == -1:
			_update((event as InputEventMouseMotion).position)


func _center() -> Vector2:
	return global_position + size * 0.5


func _inside(point: Vector2) -> bool:
	return point.distance_to(_center()) <= radius * 1.1


func _update(point: Vector2) -> void:
	var offset := point - _center()
	if offset.length() > radius:
		offset = offset.normalized() * radius
	_set_knob(offset)
	var v := offset / radius
	if v.length() < deadzone:
		v = Vector2.ZERO
	else:
		# Rescale past the deadzone so walking starts smoothly from zero.
		v = v.normalized() * ((v.length() - deadzone) / (1.0 - deadzone))
	vector = v


func _set_knob(offset: Vector2) -> void:
	if offset.is_equal_approx(_knob_offset):
		return
	_knob_offset = offset
	queue_redraw()


func _release() -> void:
	_tracking = false
	_finger = -1
	vector = Vector2.ZERO
	_set_knob(Vector2.ZERO)


func _draw() -> void:
	var c := size * 0.5
	# Same dusk-glass language as the generated PNG buttons: frosted disc with
	# a thin white rim; the knob turns dusk amber while the thumb is on it.
	draw_circle(c, radius, Color(1.0, 1.0, 1.0, 0.10))
	draw_arc(c, radius - 1.25, 0.0, TAU, 64, Color(1.0, 1.0, 1.0, 0.72), 2.5, true)
	draw_arc(c, radius * 0.52, 0.0, TAU, 48, Color(1.0, 1.0, 1.0, 0.16), 1.5, true)
	var knob := c + _knob_offset
	var fill := Color(0.957, 0.635, 0.38, 0.62) if _tracking else Color(1.0, 1.0, 1.0, 0.26)
	draw_circle(knob, knob_radius, fill)
	draw_arc(knob, knob_radius - 1.25, 0.0, TAU, 48, Color(1.0, 1.0, 1.0, 0.92), 2.5, true)
