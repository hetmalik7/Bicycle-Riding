extends SceneTree
## Headless check for the on-screen touch controls.
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_touch_controls.gd
## Exits with code 0 when every check passes, 1 otherwise.
##
## Note: Input.parse_input_event() is buffered and dispatched at the start of a
## later frame, so the _touch/_drag/_mouse helpers wait two process frames
## before anything is asserted.

const SCENE_PATH := "res://scenes/dev/test_ground.tscn"
const VIEW_SIZE := Vector2i(1440, 648)  # typical 20:9 landscape phone canvas
const SPAWN := Vector3(0, 0.55, 0)
const BUTTONS := {
	&"left": {"node": "SteerLeft", "action": &"steer_left"},
	&"right": {"node": "SteerRight", "action": &"steer_right"},
	&"brake_front": {"node": "FrontBrake", "action": &"brake_front"},
	&"brake_rear": {"node": "RearBrake", "action": &"brake_rear"},
	&"camera": {"node": "Camera", "action": &"toggle_camera"},
	&"pedal": {"node": "Pedal", "action": &"accelerate"},
	&"reset": {"node": "Reset", "action": &"reset"},
	&"shift_up": {"node": "ShiftUp", "action": &"shift_up"},
	&"shift_down": {"node": "ShiftDown", "action": &"shift_down"},
	&"interact": {"node": "Interact", "action": &"interact"},
}

var _bike: Bike
var _pivot: Node3D
var _controls: TouchControls
var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = VIEW_SIZE
	var packed: PackedScene = load(SCENE_PATH)
	var world: Node = packed.instantiate()
	root.add_child(world)

	_bike = world.get_node("Bike") as Bike
	_pivot = _bike.get_node("VisualPivot") as Node3D
	# Mount through the player: it mounts the bike, switches to the rider camera
	# and puts the touch controls into bike mode (drive buttons visible).
	var _player: Player = world.get_node("Player") as Player
	_player._mount()
	_controls = world.get_node("HUD/TouchControls") as TouchControls

	await _frames(2)
	await _wait(0.5)

	_check(_controls.size.is_equal_approx(Vector2(VIEW_SIZE)),
		"controls fill the screen (size %s)" % str(_controls.size))
	_check(_controls.theme != null and _controls.theme.resource_path == "res://assets/ui/alto_theme.tres",
		"controls use the shared theme")
	_check(_controls.get_node_or_null("Pedal") is TouchScreenButton,
		"buttons are real TouchScreenButton nodes, not code-drawn")
	for id in BUTTONS:
		var spec: Dictionary = BUTTONS[id]
		var button := _button(id)
		_check(button.action == spec["action"],
			"button '%s' drives action '%s'" % [id, spec["action"]])
		_check(button.texture_normal != null and button.texture_pressed != null,
			"button '%s' has normal + pressed PNG textures" % id)
		_check(button.shape is CircleShape2D, "button '%s' has a round touch area" % id)
		var c := _button_center(id)
		_check(c.x > 0.0 and c.x < _controls.size.x and c.y > 0.0 and c.y < _controls.size.y,
			"button '%s' is on screen at (%.0f, %.0f)" % [id, c.x, c.y])

	var pedal := _button_center(&"pedal")
	var left := _button_center(&"left")
	var right := _button_center(&"right")
	var brake_front := _button_center(&"brake_front")
	var brake_rear := _button_center(&"brake_rear")
	var camera := _button_center(&"camera")
	var reset := _button_center(&"reset")
	var shift_up := _button_center(&"shift_up")
	var shift_down := _button_center(&"shift_down")

	# No two visible buttons may overlap their touch areas.
	var overlap := ""
	var ids := ["left", "right", "brake_front", "brake_rear", "camera", "pedal", "reset",
		"interact", "shift_up", "shift_down"]
	for i in ids.size():
		for j in range(i + 1, ids.size()):
			var a := _button(StringName(ids[i]))
			var b := _button(StringName(ids[j]))
			var ca := _button_center(StringName(ids[i]))
			var cb := _button_center(StringName(ids[j]))
			var ra := (a.shape as CircleShape2D).radius * a.scale.x
			var rb := (b.shape as CircleShape2D).radius * b.scale.x
			if ca.distance_to(cb) < ra + rb:
				overlap = "%s/%s" % [ids[i], ids[j]]
	_check(overlap == "", "visible drive buttons do not overlap (%s)" % overlap)
	_check(not shift_up.is_equal_approx(pedal) and not shift_up.is_equal_approx(reset),
		"shift buttons sit clear of pedal and reset")
	_check(not brake_front.is_equal_approx(brake_rear) and not brake_rear.is_equal_approx(pedal),
		"front and rear brake buttons are separate and clear of the pedal")
	_check(_bike.is_chase_camera(), "mount starts in the third-person chase camera")

	# Touch on empty space does nothing.
	var empty := Vector2(_controls.size.x * 0.5, _controls.size.y * 0.2)
	await _touch(9, empty, true)
	_check(not _any_drive_action_pressed(), "touch on empty space presses nothing")
	await _touch(9, empty, false)

	# Finger 1: pedal.
	await _touch(1, pedal, true)
	_check(Input.is_action_pressed("accelerate"), "pedal touch presses 'accelerate'")
	await _wait(1.5)
	var speed_1 := _bike.forward_speed()
	_check(speed_1 > 2.0, "pedal: bike accelerated to %.1f m/s" % speed_1)

	# Finger 2 on steer-left while finger 1 is still on the pedal.
	var yaw_0 := _yaw_deg()
	await _touch(2, left, true)
	_check(Input.is_action_pressed("steer_left") and Input.is_action_pressed("accelerate"),
		"multi-touch: steer left and pedal held at the same time")
	await _wait(1.2)
	var turned_left := rad_to_deg(angle_difference(deg_to_rad(yaw_0), deg_to_rad(_yaw_deg())))
	_check(turned_left > 12.0, "multi-touch: turned left %.0f deg while still pedalling" % turned_left)
	_check(_pivot.rotation.z > 0.15, "multi-touch: mesh leans left (%.2f rad)" % _pivot.rotation.z)
	_check(_bike.forward_speed() > speed_1, "multi-touch: kept accelerating (%.1f -> %.1f m/s)" % [speed_1, _bike.forward_speed()])

	# Drag finger 2 off the left button onto the right one (passby_press is off):
	# the held button keeps the touch and the right button does not steal it.
	var yaw_before_slide := _yaw_deg()
	await _drag(2, right)
	_check(Input.is_action_pressed("steer_left") and not Input.is_action_pressed("steer_right")
		and Input.is_action_pressed("accelerate"),
		"slide off steering button: no jump to the right button, pedal untouched")

	# Lifting finger 2 recentres steering while the pedal is still held.
	await _touch(2, right, false)
	_check(not Input.is_action_pressed("steer_left") and not Input.is_action_pressed("steer_right")
		and Input.is_action_pressed("accelerate"),
		"lift steering finger: steering released, pedal still held")
	await _wait(2.0)
	_check(absf(_bike.steering) < 0.02 and absf(_pivot.rotation.z) < 0.03,
		"lift steering finger: steering and lean return to centre (~2 s, %.3f / %.3f)" % [_bike.steering, _pivot.rotation.z])

	# Press the right button fresh with finger 2 while the pedal is still held.
	await _touch(2, right, true)
	_check(Input.is_action_pressed("steer_right") and Input.is_action_pressed("accelerate"),
		"press right: steering right and pedal held at the same time")
	await _wait(1.5)
	var turned_right := rad_to_deg(angle_difference(deg_to_rad(yaw_before_slide), deg_to_rad(_yaw_deg())))
	_check(turned_right < -10.0, "press right: turned right %.0f deg" % turned_right)
	_check(_pivot.rotation.z < -0.15, "press right: mesh leans right (%.2f rad)" % _pivot.rotation.z)

	# Lift finger 2 again: steering recentres, pedal is still held.
	await _touch(2, right, false)
	await _wait(0.5)
	_check(absf(_bike.steering) < 0.02, "lift right finger: steering returns to centre (%.3f)" % _bike.steering)

	# Lift finger 1, brake with finger 3.
	await _touch(1, pedal, false)
	_check(not Input.is_action_pressed("accelerate"), "lift pedal finger: 'accelerate' released")
	var speed_before_brake := _bike.forward_speed()
	await _touch(3, brake_front, true)
	_check(Input.is_action_pressed("brake_front") and not Input.is_action_pressed("brake_rear"),
		"front brake touch presses only 'brake_front'")
	await _wait(0.3)
	var brake_tel := _bike.get_telemetry()
	_check(float(brake_tel.get("front_brake", 0.0)) > 0.9 and float(brake_tel.get("rear_brake", 0.0)) < 0.05,
		"front brake drives the front wheel only (%.2f / %.2f)" % [
			float(brake_tel.get("front_brake", 0.0)), float(brake_tel.get("rear_brake", 0.0))])
	await _wait(0.7)
	var speed_after_brake := _bike.forward_speed()
	_check(speed_after_brake < speed_before_brake - 2.0,
		"front brake: %.1f -> %.1f m/s in 1 s" % [speed_before_brake, speed_after_brake])
	await _touch(3, brake_front, false)
	_check(not Input.is_action_pressed("brake_front"), "front brake finger lifted: released")
	await _touch(3, brake_rear, true)
	_check(Input.is_action_pressed("brake_rear") and not Input.is_action_pressed("brake_front"),
		"rear brake touch presses only 'brake_rear'")
	await _wait(0.3)
	brake_tel = _bike.get_telemetry()
	_check(float(brake_tel.get("rear_brake", 0.0)) > 0.9 and float(brake_tel.get("front_brake", 0.0)) < 0.05,
		"rear brake drives the rear wheel only (%.2f / %.2f)" % [
			float(brake_tel.get("front_brake", 0.0)), float(brake_tel.get("rear_brake", 0.0))])
	await _touch(3, brake_rear, false)
	_check(not Input.is_action_pressed("brake_rear"), "rear brake finger lifted: released")

	# Camera toggle button switches chase <-> first-person.
	await _touch(12, camera, true)
	_check(Input.is_action_pressed("toggle_camera"), "camera touch presses 'toggle_camera'")
	await _wait(0.1)
	_check(not _bike.is_chase_camera(), "camera button switches to first-person view")
	await _touch(12, camera, false)
	_check(not Input.is_action_pressed("toggle_camera"), "camera finger lifted: released")
	await _touch(12, camera, true)
	await _wait(0.1)
	_check(_bike.is_chase_camera(), "camera button switches back to the chase view")
	await _touch(12, camera, false)

	# Reset button while still rolling.
	await _touch(4, reset, true)
	_check(Input.is_action_pressed("reset"), "reset touch presses 'reset'")
	await _touch(4, reset, false)
	await _wait(0.3)
	_check(_bike.global_position.distance_to(SPAWN) < 1.0,
		"reset button: back at spawn (pos %s)" % str(_bike.global_position))
	_check(not Input.is_action_pressed("reset"), "reset finger lifted: 'reset' released")

	# Gear shift buttons: one gear per tap, holding does not auto-repeat.
	await _touch(11, shift_up, true)
	_check(Input.is_action_pressed("shift_up"), "shift up touch presses 'shift_up'")
	await _wait(0.2)
	_check(_bike.current_gear() == 5, "shift up tap shifts one gear to G%d" % _bike.current_gear())
	await _wait(0.2)
	_check(_bike.current_gear() == 5, "holding shift up does not auto-repeat (G%d)" % _bike.current_gear())
	await _touch(11, shift_up, false)
	_check(not Input.is_action_pressed("shift_up"), "shift up finger lifted: action released")
	await _touch(12, shift_down, true)
	await _wait(0.1)
	await _touch(12, shift_down, false)
	_check(not Input.is_action_pressed("shift_down"), "shift down finger lifted: action released")
	_check(_bike.current_gear() == 4, "shift down tap shifts back to G%d" % _bike.current_gear())

	# Android also sends an emulated mouse event for each touch. TouchScreenButton
	# only listens to screen-touch events, so that duplicate must do nothing.
	await _mouse(pedal, true, InputEvent.DEVICE_ID_EMULATION)
	_check(not Input.is_action_pressed("accelerate"), "emulated mouse from touch is ignored")
	await _mouse(pedal, false, InputEvent.DEVICE_ID_EMULATION)
	_check(not Input.is_action_pressed("accelerate"), "emulated mouse release does nothing")

	# Two fingers on two buttons at once; lifting one must not affect the other.
	await _touch(5, pedal, true)
	await _touch(6, brake_rear, true)
	_check(Input.is_action_pressed("accelerate") and Input.is_action_pressed("brake_rear"),
		"two separate buttons at once work (pedal + rear brake)")
	await _touch(5, pedal, false)
	_check(not Input.is_action_pressed("accelerate") and Input.is_action_pressed("brake_rear"),
		"lifting pedal leaves rear brake held")
	await _touch(6, brake_rear, false)
	_check(not Input.is_action_pressed("brake_rear"), "lifting rear brake releases it")

	# Focus loss / app pause with a finger down must not leave an action stuck.
	await _touch(7, pedal, true)
	_check(Input.is_action_pressed("accelerate"), "pedal held before focus loss")
	_controls.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
	_check(not Input.is_action_pressed("accelerate"), "focus loss releases held buttons")
	await _touch(7, pedal, false)  # late/duplicate release must be harmless
	await _touch(8, pedal, true)
	_check(Input.is_action_pressed("accelerate"), "pedal works again after focus returns")
	await _touch(8, pedal, false)
	_check(not Input.is_action_pressed("accelerate"), "pedal released at the end")

	# The same must hold when the app is paused (notification shade / app switch).
	await _touch(9, left, true)
	_check(Input.is_action_pressed("steer_left"), "steer held before pause")
	_controls.notification(NOTIFICATION_APPLICATION_PAUSED)
	_check(not Input.is_action_pressed("steer_left"), "app pause releases held buttons")
	await _touch(9, left, false)
	await _frames(2)
	await _touch(10, left, true)
	_check(Input.is_action_pressed("steer_left"), "steer works again after pause")
	await _touch(10, left, false)

	# Stepping off the bike hides the shift buttons and brings the stick back.
	_bike.reset_to_spawn()
	await _wait(0.3)
	_player._dismount()
	await _frames(3)
	_check(not _player.is_on_bike(), "dismounted at the end of the touch test")
	_check(not _controls.get_node("ShiftUp").visible and not _controls.get_node("ShiftDown").visible,
		"shift buttons hide on foot")
	_check(_controls.get_node("Joystick").visible and not _controls.get_node("Pedal").visible,
		"on foot again: stick returns and drive buttons hide")
	_check(not _controls.get_node("FrontBrake").visible and not _controls.get_node("RearBrake").visible
		and not _controls.get_node("Camera").visible,
		"on foot: both brake buttons and camera toggle hide")
	_check(not Input.is_action_pressed("shift_up") and not Input.is_action_pressed("shift_down"),
		"no shift action left held after dismount")

	_finished()


func _button(id: StringName) -> TouchScreenButton:
	return _controls.get_node(String(BUTTONS[id]["node"])) as TouchScreenButton


func _button_center(id: StringName) -> Vector2:
	# TouchScreenButton places its texture from the node origin (top-left);
	# the touch circle is centred in the texture.
	var button := _button(id)
	return button.global_position + button.texture_normal.get_size() * button.scale * 0.5


func _any_drive_action_pressed() -> bool:
	for action in ["accelerate", "brake", "brake_front", "brake_rear", "steer_left", "steer_right",
			"reset", "shift_up", "shift_down", "toggle_camera"]:
		if Input.is_action_pressed(action):
			return true
	return false


func _touch(index: int, position: Vector2, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.position = position
	event.pressed = pressed
	Input.parse_input_event(event)
	await _frames(2)


func _drag(index: int, position: Vector2) -> void:
	var event := InputEventScreenDrag.new()
	event.index = index
	event.position = position
	Input.parse_input_event(event)
	await _frames(2)


func _mouse(position: Vector2, pressed: bool, device: int) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = position
	event.global_position = position
	event.device = device
	Input.parse_input_event(event)
	await _frames(2)


func _frames(count: int) -> void:
	for i in count:
		await process_frame


func _wait(seconds: float) -> void:
	var frames := int(round(seconds * float(Engine.physics_ticks_per_second)))
	for i in frames:
		await physics_frame


func _yaw_deg() -> float:
	# 0 deg = facing -Z, positive = turned left.
	var fwd := -_bike.global_transform.basis.z
	return rad_to_deg(atan2(-fwd.x, -fwd.z))


func _check(ok: bool, message: String) -> void:
	_checks += 1
	if ok:
		print("  PASS  ", message)
	else:
		_failed.append(message)
		print("  FAIL  ", message)


func _finished() -> void:
	print("")
	if _failed.is_empty():
		print("ALL %d CHECKS PASSED" % _checks)
		quit(0)
	else:
		print("%d of %d CHECKS FAILED:" % [_failed.size(), _checks])
		for message in _failed:
			print("  - ", message)
		quit(1)
