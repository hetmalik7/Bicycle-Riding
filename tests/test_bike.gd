extends SceneTree
## Headless physics check for the bike slice (Option B: RigidBody3D chassis +
## raycast suspension).
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_bike.gd
## Exits with code 0 when every check passes, 1 otherwise.

const SCENE_PATH := "res://scenes/dev/test_ground.tscn"
const SPAWN := Vector3(0, 0.55, 0)
const REST_Y_MIN := -0.06
const REST_Y_MAX := 0.12

var _bike: Bike
var _pivot: Node3D
var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# The actions the bike script reads must exist in the InputMap.
	for action in ["accelerate", "brake", "brake_front", "brake_rear", "steer_left", "steer_right",
			"reset", "shift_up", "shift_down", "toggle_camera"]:
		_check(InputMap.has_action(action), "input action '%s' is defined" % action)

	var packed: PackedScene = load(SCENE_PATH)
	if packed == null:
		_finished()
		return
	var world: Node = packed.instantiate()
	root.add_child(world)
	_check(world.get_node_or_null("Obstacles/Ramp") is StaticBody3D,
		"test scene has a static ramp")
	_check(world.get_node_or_null("Obstacles/Bump1") is StaticBody3D
		and world.get_node_or_null("Obstacles/Bump4") is StaticBody3D,
		"test scene has bumps to ride over")

	_bike = world.get_node("Bike") as Bike
	# Mount the bike so physics checks can drive it.
	_bike.mount()
	_pivot = _bike.get_node("VisualPivot") as Node3D

	await _test_settle()
	await _test_accelerate()
	await _test_turn()
	await _test_brake_no_reverse()
	await _test_reset_impulse_and_drop()
	await _test_top_speed()
	_finished()


func _wheel_on_ground(is_front: bool) -> bool:
	if is_front:
		return _bike.front_grounded
	return _bike.rear_grounded


func _test_settle() -> void:
	await _wait(1.0)
	_snapshot("settled (1 s)")
	_check(_tilt_deg() < 1.0, "settle: upright (tilt %.2f deg)" % _tilt_deg())
	_check(_wheel_on_ground(true) and _wheel_on_ground(false), "settle: both wheels on the ground")
	_check(_bike.global_position.y > REST_Y_MIN and _bike.global_position.y < REST_Y_MAX,
		"settle: rides at ride height (y = %.2f m)" % _bike.global_position.y)
	_check(absf(_bike.forward_speed()) < 0.05, "settle: at rest (%.2f m/s)" % _bike.forward_speed())


func _test_accelerate() -> void:
	Input.action_press("accelerate")
	await _wait(3.0)
	var speed := _bike.forward_speed()
	_snapshot("3 s throttle")
	_check(speed > 6.0, "accelerate: %.1f m/s after 3 s (want > 6)" % speed)
	_check(_bike.global_position.z < -10.0, "accelerate: drives forward along -Z (z = %.1f)" % _bike.global_position.z)
	_check(absf(_bike.global_position.x) < 0.5, "accelerate: tracks straight (x = %.2f)" % _bike.global_position.x)
	_check(_tilt_deg() < 1.5, "accelerate: upright (tilt %.2f deg)" % _tilt_deg())
	_check(absf(_pivot.rotation.z) < 0.01, "accelerate: no lean on a straight line (%.3f rad)" % _pivot.rotation.z)


func _test_turn() -> void:
	# Left turn while still on the throttle.
	var yaw0 := _yaw_deg()
	Input.action_press("steer_left")
	await _wait(1.2)
	var yaw_left := _yaw_deg()
	var lean_left := _pivot.rotation.z
	_snapshot("1.2 s steer left")
	var turned_left := rad_to_deg(angle_difference(deg_to_rad(yaw0), deg_to_rad(yaw_left)))
	_check(turned_left > 15.0, "left turn: yawed %.0f deg left" % turned_left)
	_check(lean_left > 0.15, "left turn: mesh leans left (pivot z = %.2f rad)" % lean_left)
	_check(_tilt_deg() < 5.0, "left turn: physics body stays upright (tilt %.2f deg)" % _tilt_deg())
	_check(_bike.global_position.x < -1.0, "left turn: moved toward -X (x = %.1f)" % _bike.global_position.x)

	# Snap to a right turn at speed: the real tip-over risk.
	Input.action_release("steer_left")
	Input.action_press("steer_right")
	await _wait(1.5)
	var yaw_right := _yaw_deg()
	var lean_right := _pivot.rotation.z
	_snapshot("1.5 s steer right")
	var turned_right := rad_to_deg(angle_difference(deg_to_rad(yaw_left), deg_to_rad(yaw_right)))
	_check(turned_right < -15.0, "right turn: yawed %.0f deg right" % turned_right)
	_check(lean_right < -0.15, "right turn: mesh leans right (pivot z = %.2f rad)" % lean_right)
	_check(_tilt_deg() < 5.0, "right turn: physics body stays upright (tilt %.2f deg)" % _tilt_deg())
	Input.action_release("steer_right")


func _test_brake_no_reverse() -> void:
	Input.action_release("accelerate")
	Input.action_press("brake")
	var speed0 := _bike.forward_speed()
	await _wait(1.0)
	var speed1 := _bike.forward_speed()
	_snapshot("1 s brake")
	_check(speed1 < speed0 - 2.0, "brake: %.1f -> %.1f m/s in 1 s" % [speed0, speed1])
	_check(_tilt_deg() < 7.0, "brake: stays upright with plush dive (tilt %.2f deg < 7)" % _tilt_deg())

	await _wait(2.5)
	var speed2 := _bike.forward_speed()
	_snapshot("3.5 s brake held")
	_check(speed2 < 0.3, "brake: stopped after 3.5 s (%.2f m/s)" % speed2)
	_check(speed2 > -0.3, "brake: never reverses (%.2f m/s)" % speed2)
	_check(absf(_pivot.rotation.z) < 0.05, "lean: back near centre after release (%.3f rad)" % _pivot.rotation.z)
	Input.action_release("brake")


func _test_reset_impulse_and_drop() -> void:
	# Reset via the action (same path as pressing R).
	Input.action_press("reset")
	await _wait(0.1)
	Input.action_release("reset")
	await _wait(0.15)
	_snapshot("after reset")
	_check(_bike.global_position.distance_to(SPAWN) < 0.8,
		"reset: back near spawn (pos %s)" % str(_bike.global_position))
	_check(Vector2(_bike.linear_velocity.x, _bike.linear_velocity.z).length() < 0.2 and _bike.angular_velocity.length() < 0.2,
		"reset: motion cleared (v = %s)" % str(_bike.linear_velocity))

	# Reset while actually moving.
	Input.action_press("accelerate")
	await _wait(2.0)
	Input.action_release("accelerate")
	Input.action_press("reset")
	await _wait(0.1)
	Input.action_release("reset")
	await _wait(0.1)
	_snapshot("mid-ride reset")
	_check(_bike.global_position.distance_to(SPAWN) < 1.5,
		"reset: mid-ride reset returns to spawn (pos %s)" % str(_bike.global_position))

	# Sideways hit big enough to knock a normal rigid body over.
	await _wait(0.8)
	_bike.apply_central_impulse(Vector3(1500, 0, 0))
	await _wait(1.5)
	_snapshot("after sideways impulse")
	_check(_tilt_deg() < 2.0, "impulse: still upright (tilt %.2f deg)" % _tilt_deg())

	# Drop from 2 m up: must land on its wheels and settle.
	_bike.reset_to_spawn()
	_bike.global_position += Vector3(0, 2.0, 0)
	await _wait(2.0)
	_snapshot("after 2 m drop")
	_check(_tilt_deg() < 2.0, "drop: still upright (tilt %.2f deg)" % _tilt_deg())
	_check(_bike.global_position.y > REST_Y_MIN and _bike.global_position.y < REST_Y_MAX,
		"drop: resting at ride height (y = %.2f)" % _bike.global_position.y)
	_check(_wheel_on_ground(true) and _wheel_on_ground(false), "drop: both wheels on the ground")
	_check(absf(_bike.forward_speed()) < 0.2, "drop: settled (%.2f m/s)" % _bike.forward_speed())


func _test_top_speed() -> void:
	_bike.reset_to_spawn()
	await _wait(0.8)
	Input.action_press("accelerate")
	await _wait(10.0)
	var speed := _bike.forward_speed()
	_snapshot("10 s full throttle")
	_check(speed > 7.8 and speed <= 9.0,
		"top speed in default G4: %.1f m/s (gear cap %.1f)" % [speed, _bike.gear_max_speeds[3]])
	_check(_tilt_deg() < 1.0, "top speed: upright (tilt %.2f deg)" % _tilt_deg())
	_check(absf(_bike.global_position.x) < 1.0, "top speed: still tracks straight (x = %.2f)" % _bike.global_position.x)

	# Letting go of the throttle must coast, not slam on the brakes.
	Input.action_release("accelerate")
	await _wait(2.0)
	var coast_speed := _bike.forward_speed()
	_snapshot("2 s coasting")
	_check(coast_speed > 4.0 and coast_speed < speed - 0.2,
		"coast: rolls on gently (%.1f -> %.1f m/s in 2 s)" % [speed, coast_speed])


func _wait(seconds: float) -> void:
	var frames := int(round(seconds * float(Engine.physics_ticks_per_second)))
	for i in frames:
		await physics_frame


func _tilt_deg() -> float:
	return rad_to_deg(_bike.global_transform.basis.y.angle_to(Vector3.UP))


func _yaw_deg() -> float:
	# 0 deg = facing -Z, positive = turned left.
	var fwd := -_bike.global_transform.basis.z
	return rad_to_deg(atan2(-fwd.x, -fwd.z))


func _snapshot(label: String) -> void:
	print("[%s] pos=(%.2f, %.2f, %.2f) speed=%.2f yaw=%.0f tilt=%.2f lean=%.2f steer=%.2f fg=%s rg=%s" % [
		label,
		_bike.global_position.x, _bike.global_position.y, _bike.global_position.z,
		_bike.forward_speed(), _yaw_deg(), _tilt_deg(),
		_pivot.rotation.z, _bike._steering,
		"Y" if _bike.front_grounded else "N",
		"Y" if _bike.rear_grounded else "N",
	])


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
