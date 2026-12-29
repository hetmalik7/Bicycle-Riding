extends SceneTree
## Headless verification for the single-RigidBody3D raycast bicycle controller.
## Run: godot --headless --path . -s res://tests/test_raycast_bike.gd

const SPAWN := Vector3(0.0, 0.05, 0.0)

var _bike: Bike
var _world: Node3D
var _checks: int = 0
var _failed: Array[String] = []
var _gear_events: Array[int] = []
var _impact_events: Array[float] = []
var _surface_events: Array[String] = []
var _spawn_tf: Transform3D


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_build_world()
	_build_bike()
	await _wait(0.1)
	_spawn_tf = _bike.global_transform
	_bike.mount()

	await _test_settle_sag()
	await _test_gear_shifts_and_acceleration()
	await _test_steer_right_yaw_and_lean()
	await _test_brake_no_reverse_no_jitter()
	await _test_reset_to_spawn()
	await _test_hard_impact_and_surface()
	await _test_600_ticks_finite()
	_finished()


func _build_world() -> void:
	_world = Node3D.new()
	_world.name = "TestWorld"
	var ground := StaticBody3D.new()
	ground.name = "Ground"
	ground.collision_layer = 1
	ground.collision_mask = 0
	ground.position = Vector3(0.0, -0.5, 0.0)
	ground.set_meta("surface_type", "grass")
	ground.set_meta("surface_grip", 0.9)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(600.0, 1.0, 600.0)
	shape.shape = box
	ground.add_child(shape)
	_world.add_child(ground)


func _build_bike() -> void:
	var packed: PackedScene = load("res://scenes/bike/bike.tscn")
	_bike = packed.instantiate() as Bike
	_bike.position = SPAWN
	_world.add_child(_bike)
	root.add_child(_world)
	_bike.gear_changed.connect(_on_gear_changed)
	_bike.hard_impact.connect(_on_hard_impact)
	_bike.surface_changed.connect(_on_surface_changed)


func _on_gear_changed(new_gear: int) -> void:
	_gear_events.append(new_gear)


func _on_hard_impact(impact_speed: float) -> void:
	_impact_events.append(impact_speed)


func _on_surface_changed(type: String) -> void:
	_surface_events.append(type)


func _test_settle_sag() -> void:
	await _wait(1.5)
	# 180 ticks (3 s) from mount? We have run 1.6 s; run the remainder.
	await _wait(1.4)
	var tel := _bike.get_telemetry()
	var sag: float = float(tel.get("sag", 0.0))
	var front_sag: float = float(tel.get("front_comp", 0.0))
	var rear_sag: float = float(tel.get("rear_comp", 0.0))
	var rest_y := _bike.global_position.y
	print("[raycast] rest height y=%.4f m, sag avg=%.4f m (front=%.4f rear=%.4f)" % [rest_y, sag, front_sag, rear_sag])
	_check(_bike.front_grounded and _bike.rear_grounded, "flat ground: both wheel rays hit the ground")
	_check(sag >= 0.04 and sag <= 0.09, "flat ground: rest sag %.4f m is within 0.04..0.09 m" % sag)
	_check(front_sag >= 0.035 and front_sag <= 0.095, "front sag %.4f m is in range" % front_sag)
	_check(rear_sag >= 0.035 and rear_sag <= 0.095, "rear sag %.4f m is in range" % rear_sag)
	_check(absf(rest_y) < 0.03, "root rides at ground height (y=%.4f)" % rest_y)
	_check(_tilt_deg() < 2.0, "settled upright (tilt %.2f deg)" % _tilt_deg())
	_check(_bike.linear_velocity.length() < 0.08, "settled at rest (|v|=%.3f m/s)" % _bike.linear_velocity.length())
	# No bounce explosion: sample the last second (60 ticks) for height/attitude wobble.
	var min_y := rest_y
	var max_y := rest_y
	var max_tilt := _tilt_deg()
	for i in 60:
		await physics_frame
		min_y = minf(min_y, _bike.global_position.y)
		max_y = maxf(max_y, _bike.global_position.y)
		max_tilt = maxf(max_tilt, _tilt_deg())
	_check(max_y - min_y < 0.015, "no bounce: y stays within %.4f m over 60 ticks" % (max_y - min_y))
	_check(max_tilt < 2.0, "no wobble: tilt stays under 2 deg (max %.2f)" % max_tilt)
	# Surface metadata hook.
	_check(_bike.surface_type == "grass", "collider meta surface_type read as grass (%s)" % _bike.surface_type)
	_check(absf(_bike.surface_grip - 0.9) < 0.001, "collider meta surface_grip read as 0.9 (%.2f)" % _bike.surface_grip)
	_check(_surface_events.size() >= 1 and _surface_events[0] == "grass", "surface_changed emitted for grass")


func _test_gear_shifts_and_acceleration() -> void:
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.2)
	_gear_events.clear()
	_check(_bike.current_gear() == 4, "default gear is G4 (got G%d)" % _bike.current_gear())
	_bike.shift_gear(1)
	_bike.shift_gear(1)
	_bike.shift_gear(1)
	_check(_bike.current_gear() == 7, "shift up reaches G7")
	_check(_bike.shift_gear(1) == 7, "shift up clamps at G7")
	_bike.shift_gear(-1)
	_bike.shift_gear(-1)
	_bike.shift_gear(-1)
	_bike.shift_gear(-1)
	_bike.shift_gear(-1)
	_bike.shift_gear(-1)
	_check(_bike.current_gear() == 1, "shift down reaches G1")
	_check(_bike.shift_gear(-1) == 1, "shift down clamps at G1")
	_check(_gear_events.size() == 9 and _gear_events[0] == 5 and _gear_events[1] == 6 and _gear_events[2] == 7,
		"gear_changed fires for every shift (%s)" % str(_gear_events))
	_check(_bike.gear_max_speeds.size() == 7 and _bike.gear_drive_forces.size() == 7, "7 gears configured")

	# Each gear must pull the bike forward smoothly without exceeding its cap.
	for g in 7:
		while _bike.current_gear() - 1 < g:
			_bike.shift_gear(1)
		while _bike.current_gear() - 1 > g:
			_bike.shift_gear(-1)
		_bike.set_inputs(0.0, 0.0, 0.0)
		_bike.reset_to_spawn()
		await _wait(0.2)
		_bike.set_inputs(0.0, 1.0, 0.0)
		await _wait(1.2)
		var speed := _bike.forward_speed()
		var cap: float = _bike.gear_max_speeds[g]
		_check(speed > 1.2, "G%d accelerates from rest (%.2f m/s after 1.2 s)" % [g + 1, speed])
		_check(speed <= cap + 0.3, "G%d stays under its speed cap (%.2f <= %.2f)" % [g + 1, speed, cap])
		_check(_tilt_deg() < 3.0, "G%d pulls smoothly upright (tilt %.2f deg)" % [g + 1, _tilt_deg()])
	_bike.set_inputs(0.0, 0.0, 0.0)


func _test_steer_right_yaw_and_lean() -> void:
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.shift_gear(-2)
	_bike.reset_to_spawn()
	await _wait(0.2)
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(2.0)
	var yaw0 := _yaw_deg()
	_bike.set_inputs(1.0, 1.0, 0.0)
	await _wait(1.0)
	var yaw1 := _yaw_deg()
	var turned := rad_to_deg(angle_difference(deg_to_rad(yaw0), deg_to_rad(yaw1)))
	var tel := _bike.get_telemetry()
	var lean: float = float(tel.get("lean_deg", 0.0))
	var visual_lean: float = (_bike.get_node("VisualPivot") as Node3D).rotation.z
	print("[raycast] steer right: yaw change %.1f deg, lean %.1f deg, speed %.2f" % [turned, lean, _bike.forward_speed()])
	_check(_bike.forward_speed() > 3.0, "turn setup: moving at speed (%.2f m/s)" % _bike.forward_speed())
	_check(turned < -10.0, "steer +1 (right) turns right (yaw %.1f deg)" % turned)
	_check(lean > 3.0, "steer +1 (right) leans right (lean %+.1f deg)" % lean)
	_check(visual_lean < -0.03, "visual pivot leans right (z=%.3f)" % visual_lean)
	_check(_tilt_deg() < 12.0, "body stays upright during the turn (tilt %.2f deg)" % _tilt_deg())
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(0.8)
	_check(absf(float(_bike.get_telemetry().get("lean_deg", 0.0))) < 2.0, "lean returns upright after releasing steer")


func _test_brake_no_reverse_no_jitter() -> void:
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.shift_gear(3)
	_bike.reset_to_spawn()
	await _wait(0.2)
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(2.0)
	var speed0 := _bike.forward_speed()
	_check(speed0 > 3.0, "brake setup: riding at %.2f m/s" % speed0)
	_bike.set_inputs(0.0, 0.0, 1.0)
	await _wait(1.5)
	var min_speed := 999.0
	var max_speed := -999.0
	for i in 45:
		await physics_frame
		var s := _bike.forward_speed()
		min_speed = minf(min_speed, s)
		max_speed = maxf(max_speed, s)
	print("[raycast] full brake from %.2f m/s: speed after 1.5 s + 45 ticks in [%.4f, %.4f]" % [speed0, min_speed, max_speed])
	_check(max_speed < 0.15, "full brake stops near zero (max %.3f m/s)" % max_speed)
	_check(min_speed > -0.15, "full brake never reverses (min %.3f m/s)" % min_speed)
	_check(max_speed - min_speed < 0.08, "full brake hold is stable, no jitter (spread %.3f)" % (max_speed - min_speed))
	_check(_tilt_deg() < 5.0, "braking stays upright (tilt %.2f deg)" % _tilt_deg())
	_bike.set_inputs(0.0, 0.0, 0.0)


func _test_reset_to_spawn() -> void:
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(1.0)
	_check(_bike.global_position.distance_to(_spawn_tf.origin) > 1.0, "reset setup: moved away from spawn")
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.15)
	_check(_bike.global_position.distance_to(_spawn_tf.origin) < 0.3,
		"reset_to_spawn puts the bike back at spawn (dist %.3f)" % _bike.global_position.distance_to(_spawn_tf.origin))
	_check(_bike.linear_velocity.length() < 0.15, "reset_to_spawn zeroes linear velocity (|v|=%.3f)" % _bike.linear_velocity.length())
	_check(_bike.angular_velocity.length() < 0.15, "reset_to_spawn zeroes angular velocity (|w|=%.3f)" % _bike.angular_velocity.length())
	_check(_bike.front_grounded and _bike.rear_grounded, "reset_to_spawn lands on both wheels")
	# Custom spawn transform argument.
	var custom := Transform3D(Basis.IDENTITY, Vector3(3.0, 0.05, 4.0))
	_bike.reset_to_spawn(custom)
	await _wait(0.2)
	_check(_bike.global_position.distance_to(custom.origin) < 0.3, "reset_to_spawn(tf) uses the given transform")
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.2)


func _test_hard_impact_and_surface() -> void:
	_impact_events.clear()
	_bike.reset_to_spawn()
	await _wait(0.2)
	# Drop from 1.5 m: impact speed well above hard_impact_delta_v.
	_bike.global_position += Vector3(0.0, 1.5, 0.0)
	_bike.linear_velocity = Vector3.ZERO
	await _wait(1.5)
	_check(_impact_events.size() >= 1, "hard_impact fires after a 1.5 m drop (%s)" % str(_impact_events))
	if _impact_events.size() > 0:
		_check(_impact_events[0] >= 4.5, "hard_impact speed %.1f m/s >= 4.5" % _impact_events[0])
	_check(_tilt_deg() < 5.0, "drop landing stays upright (tilt %.2f deg)" % _tilt_deg())
	_check(_bike.front_grounded and _bike.rear_grounded, "drop landing settles on both wheels")


func _test_600_ticks_finite() -> void:
	_bike.clear_external_inputs()
	_bike.reset_to_spawn()
	await _wait(0.2)
	_spawn_tf = _bike.global_transform
	var all_finite := true
	var all_grounded_mostly := true
	for i in 600:
		var t := float(i)
		var steer := sin(t * 0.07) * 0.8
		var throttle := 1.0 if int(t / 90.0) % 2 == 0 else 0.0
		var brake := 1.0 if int(t) % 240 > 190 else 0.0
		_bike.set_inputs(steer, throttle, brake)
		if i % 150 == 0:
			_bike.shift_gear(1 if int(t / 150.0) % 2 == 0 else -1)
		await physics_frame
		var p := _bike.global_position
		var lv := _bike.linear_velocity
		var av := _bike.angular_velocity
		if not (_is_finite_vec(p) and _is_finite_vec(lv) and _is_finite_vec(av)):
			all_finite = false
			break
	_check(all_finite, "600 varied-input ticks stay finite (no NaN/Inf)")
	_bike.clear_external_inputs()
	_bike.set_inputs(0.0, 0.0, 1.0)
	await _wait(2.0)
	_bike.set_inputs(0.0, 0.0, 0.0)
	await _wait(0.2)
	_bike.reset_to_spawn()
	await _wait(0.2)
	_check(_is_finite_vec(_bike.global_position) and _bike.front_grounded and _bike.rear_grounded,
		"bike still settles normally after the 600-tick stress run")


func _is_finite_vec(v: Vector3) -> bool:
	return is_finite(v.x) and is_finite(v.y) and is_finite(v.z)


func _wait(seconds: float) -> void:
	var frames := int(round(seconds * float(Engine.physics_ticks_per_second)))
	for i in frames:
		await physics_frame


func _tilt_deg() -> float:
	return rad_to_deg(_bike.global_transform.basis.y.angle_to(Vector3.UP))


func _yaw_deg() -> float:
	var fwd := -_bike.global_transform.basis.z
	return rad_to_deg(atan2(-fwd.x, -fwd.z))


func _check(ok: bool, message: String) -> void:
	_checks += 1
	if ok:
		print("  PASS  ", message)
	else:
		print("  FAIL  ", message)
		_failed.append(message)


func _finished() -> void:
	print("")
	if _failed.is_empty():
		print("ALL %d CHECKS PASSED" % _checks)
		quit(0)
	else:
		print("%d of %d CHECKS FAILED:" % [_failed.size(), _checks])
		for f in _failed:
			print("  - ", f)
		quit(1)
