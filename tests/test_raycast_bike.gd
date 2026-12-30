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
	# Baseline handling suite: measure undamaged physics without slow distance
	# wear (wear, impacts and broken parts are covered by tests/test_repair.gd).
	_bike.wheel_wear_per_m = 0.0
	_bike.fork_wear_per_m = 0.0
	_bike.chain_wear_per_m = 0.0
	_bike.brake_wear_per_m = 0.0
	await _wait(0.1)
	_spawn_tf = _bike.global_transform
	_bike.mount()

	await _test_settle_sag()
	await _test_gear_shifts_and_acceleration()
	await _test_steer_input_shape()
	await _test_steer_right_yaw_and_lean()
	await _test_high_speed_cornering_and_front_brake()
	await _test_air_control_and_landing()
	await _test_brake_turn_stability()
	await _test_brake_no_reverse_no_jitter()
	await _test_brake_dive()
	await _test_split_brake_rear_grip()
	await _test_action_brake_channels()
	await _test_chase_camera()
	await _test_pedal_pulse_and_coast()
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
	# 180 ticks (3 s) from mount (0.1 s already elapsed in _run).
	await _wait(2.9)
	var tel := _bike.get_telemetry()
	var sag: float = float(tel.get("sag", 0.0))
	var front_sag: float = float(tel.get("front_comp", 0.0))
	var rear_sag: float = float(tel.get("rear_comp", 0.0))
	var rest_y := _bike.global_position.y
	print("[raycast] rest height y=%.4f m, sag avg=%.4f m (front=%.4f rear=%.4f)" % [rest_y, sag, front_sag, rear_sag])
	_check(absf(_bike.front_damper - 500.0) < 0.01 and absf(_bike.rear_damper - 600.0) < 0.01,
		"plush dampers tuned (front %.0f, rear %.0f)" % [_bike.front_damper, _bike.rear_damper])
	_check(absf(_bike.tire_force_height_blend - 0.35) < 0.001,
		"tire force height blend lowered to 0.35 (%.2f)" % _bike.tire_force_height_blend)
	_check(_bike.use_sphere_cast and absf(_bike.cast_sphere_radius - 0.14) < 0.001,
		"sphere-cast suspension enabled (radius %.2f m)" % _bike.cast_sphere_radius)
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
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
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


func _select_gear(index: int) -> void:
	while _bike.current_gear() - 1 < index:
		_bike.shift_gear(1)
	while _bike.current_gear() - 1 > index:
		_bike.shift_gear(-1)


func _test_steer_input_shape() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
	_bike.set_inputs(0.0, 0.0, 0.0)
	_select_gear(3)
	_bike.reset_to_spawn()
	await _wait(0.2)
	_bike.set_inputs(0.04, 0.0, 0.0)
	await _wait(0.4)
	var dead := absf(float(_bike.get_telemetry().get("steer_rad", 0.0)))
	_check(dead < 0.002, "steer deadzone ignores 0.04 input (%.4f rad)" % dead)
	_bike.set_inputs(0.5, 0.0, 0.0)
	await _wait(0.5)
	var half := absf(float(_bike.get_telemetry().get("steer_rad", 0.0)))
	_bike.set_inputs(1.0, 0.0, 0.0)
	await _wait(0.5)
	var full := absf(float(_bike.get_telemetry().get("steer_rad", 0.0)))
	_check(half > 0.06 and half < full * 0.45,
		"steer expo 1.8 softens mid input (0.5 -> %.1f deg vs full %.1f deg)" % [rad_to_deg(half), rad_to_deg(full)])
	_check(full > 0.5 and full <= deg_to_rad(36.0) + 0.001,
		"low-speed full lock is ~36 deg (%.1f deg)" % rad_to_deg(full))
	_check(_bike.counter_steer_enabled, "counter-steer onset flick is enabled")
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.2)


func _test_steer_right_yaw_and_lean() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
	_bike.set_inputs(0.0, 0.0, 0.0)
	_select_gear(3)
	_bike.reset_to_spawn()
	await _wait(0.2)
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(1.9)
	var yaw0 := _yaw_deg()
	_bike.set_inputs(1.0, 1.0, 0.0)
	await _wait(0.15)
	var lean_early := float(_bike.get_telemetry().get("lean_deg", 0.0))
	await _wait(1.35)
	var yaw1 := _yaw_deg()
	var turned := rad_to_deg(angle_difference(deg_to_rad(yaw0), deg_to_rad(yaw1)))
	var tel := _bike.get_telemetry()
	var lean: float = float(tel.get("lean_deg", 0.0))
	var visual_lean: float = (_bike.get_node("VisualPivot") as Node3D).rotation.z
	print("[raycast] steer right G4 1.5 s: yaw change %.1f deg, lean %.1f deg (0.15 s: %.1f deg), speed %.2f" % [
		turned, lean, lean_early, _bike.forward_speed()])
	_check(absf(_bike.lean_response - 2.0) < 0.001, "lean_response is ~2.0 (%.2f)" % _bike.lean_response)
	_check(_bike.forward_speed() > 5.0 and _bike.forward_speed() < 10.0,
		"turn setup: G4 speed ~7 m/s (%.2f m/s)" % _bike.forward_speed())
	_check(turned < -10.0, "steer +1 (right) turns right (negative yaw %.1f deg)" % turned)
	_check(lean > 28.0, "steer +1 (right) leans right over ~1.5 s (positive lean %+.1f deg)" % lean)
	_check(lean_early < 12.0, "lean-in is gradual, not instant (%.1f deg at 0.15 s)" % lean_early)
	_check(visual_lean < -0.03, "visual pivot leans right (z=%.3f)" % visual_lean)
	_check(_tilt_deg() < 12.0, "body stays upright during the turn (tilt %.2f deg)" % _tilt_deg())
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(2.0)
	_check(absf(float(_bike.get_telemetry().get("lean_deg", 0.0))) < 2.0, "lean returns upright after releasing steer (~2 s)")
	_bike.set_inputs(0.0, 0.0, 0.0)


func _launch_at_speed(speed: float) -> void:
	_bike.set_inputs(0.0, 0.0, 0.0)
	_select_gear(6)
	_bike.reset_to_spawn()
	await _wait(0.2)
	var fwd := -_bike.global_transform.basis.z
	_bike.linear_velocity = fwd * speed
	_bike.angular_velocity = Vector3.ZERO
	await _wait(0.05)


func _test_high_speed_cornering_and_front_brake() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
	# High-speed coasting turn: the bike must hold its speed and stay hooked up
	# (no sideways slide) just like coasting straight.
	await _launch_at_speed(15.0)
	var straight0 := _bike.forward_speed()
	_bike.set_inputs(0.0, 0.0, 0.0)
	await _wait(0.6)
	var straight_loss := straight0 - _bike.forward_speed()

	await _launch_at_speed(15.0)
	var turn0 := _bike.forward_speed()
	var yaw0 := _yaw_deg()
	_bike.set_inputs(1.0, 0.0, 0.0)
	var max_lat := 0.0
	var max_tilt := 0.0
	var max_yaw_rate := 0.0
	for i in 36:
		await physics_frame
		var b := _bike.global_transform.basis
		max_lat = maxf(max_lat, absf(_bike.linear_velocity.dot(b.x)))
		max_tilt = maxf(max_tilt, rad_to_deg(b.y.angle_to(Vector3.UP)))
		max_yaw_rate = maxf(max_yaw_rate, absf(_bike.angular_velocity.dot(Vector3.UP)))
	var turn_loss := turn0 - _bike.forward_speed()
	var turn_yaw := absf(rad_to_deg(angle_difference(deg_to_rad(yaw0), deg_to_rad(_yaw_deg()))))
	var turn_tel := _bike.get_telemetry()
	print("[raycast] 15 m/s turn 0.6 s: yaw %.1f deg, speed loss %.2f vs straight %.2f, side slip %.2f m/s, lean %.1f deg, tilt %.1f deg" % [
		turn_yaw, turn_loss, straight_loss, max_lat, float(turn_tel.lean_deg), max_tilt])
	_check(turn0 > 14.0, "high-speed turn setup: %.2f m/s" % turn0)
	_check(turn_yaw > 8.0, "holding turn at 15 m/s turns the bike (%.1f deg in 0.6 s)" % turn_yaw)
	_check(max_lat < 0.5, "15 m/s turn stays hooked up, no sideways slide (max %.2f m/s)" % max_lat)
	_check(turn_loss - straight_loss < 0.35,
		"15 m/s turn keeps its speed (loss %.2f vs straight %.2f m/s)" % [turn_loss, straight_loss])
	_check(max_tilt < 8.0 and max_yaw_rate < 1.5,
		"15 m/s turn stays upright and settled (tilt %.1f deg, yaw rate %.2f rad/s)" % [max_tilt, max_yaw_rate])
	_check(_bike.front_grounded and _bike.rear_grounded, "both wheels stay grounded through the fast turn")

	# Full front brake at 15 m/s: strong but not a brick-wall stop, and straight.
	await _launch_at_speed(15.0)
	var fb0 := _bike.forward_speed()
	_bike.set_inputs_split(0.0, 0.0, 1.0, 0.0)
	var fb_lat := 0.0
	var fb_tilt := 0.0
	for i in 24:
		await physics_frame
		var b := _bike.global_transform.basis
		fb_lat = maxf(fb_lat, absf(_bike.linear_velocity.dot(b.x)))
		fb_tilt = maxf(fb_tilt, rad_to_deg(b.y.angle_to(Vector3.UP)))
	var fb_loss := fb0 - _bike.forward_speed()
	print("[raycast] front brake 0.4 s from %.2f m/s: loss %.2f m/s, side %.2f m/s, tilt %.1f deg" % [
		fb0, fb_loss, fb_lat, fb_tilt])
	_check(fb_loss > 1.5 and fb_loss < 3.4,
		"front brake at speed slows firmly without slamming (loss %.2f m/s in 0.4 s)" % fb_loss)
	_check(fb_lat < 0.2, "front brake at speed tracks straight (side %.2f m/s)" % fb_lat)
	_check(fb_tilt < 6.0, "front brake at speed dives gently (tilt %.1f deg)" % fb_tilt)

	# Front brake while turning at 15 m/s: still steers into the corner, no
	# sideways wash-out and no spin.
	await _launch_at_speed(15.0)
	var ft_yaw0 := _yaw_deg()
	_bike.set_inputs_split(1.0, 0.0, 1.0, 0.0)
	var ft_lat := 0.0
	var ft_yaw_rate := 0.0
	for i in 36:
		await physics_frame
		var b := _bike.global_transform.basis
		ft_lat = maxf(ft_lat, absf(_bike.linear_velocity.dot(b.x)))
		ft_yaw_rate = maxf(ft_yaw_rate, absf(_bike.angular_velocity.dot(Vector3.UP)))
	var ft_yaw := absf(rad_to_deg(angle_difference(deg_to_rad(ft_yaw0), deg_to_rad(_yaw_deg()))))
	print("[raycast] 15 m/s front-brake turn 0.6 s: yaw %.1f deg, side slip %.2f m/s, yaw rate %.2f rad/s" % [
		ft_yaw, ft_lat, ft_yaw_rate])
	_check(ft_yaw > 4.0, "front brake in a fast turn still steers the bike (%.1f deg in 0.6 s)" % ft_yaw)
	_check(ft_lat < 0.5, "front brake in a fast turn does not wash out sideways (max %.2f m/s)" % ft_lat)
	_check(ft_yaw_rate < 1.5, "front brake in a fast turn does not spin the bike (%.2f rad/s)" % ft_yaw_rate)
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.2)


func _test_air_control_and_landing() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
	_bike.set_inputs(0.0, 0.0, 0.0)
	_select_gear(3)
	_bike.reset_to_spawn()
	await _wait(0.3)
	# Jump while holding a right turn: 7 m/s forward, 2.5 m/s sideways, from
	# 2.5 m up. Steering must centre in the air and landing must scrub the
	# sideways slide without killing forward speed.
	var fwd0 := -_bike.global_transform.basis.z
	var right0 := _bike.global_transform.basis.x
	var yaw0 := _yaw_deg()
	_bike.global_position += Vector3(0.0, 2.5, 0.0)
	_bike.linear_velocity = fwd0 * 7.0 + right0 * 2.5 + Vector3.UP * 1.0
	_bike.angular_velocity = Vector3.ZERO
	_bike.set_inputs(1.0, 0.0, 0.0)
	await _wait(0.35)
	var air_tel := _bike.get_telemetry()
	var air_time := float(air_tel.get("air_time", 0.0))
	var steer_air := absf(float(air_tel.get("steer_rad", 0.0)))
	var yaw_air := absf(rad_to_deg(angle_difference(deg_to_rad(yaw0), deg_to_rad(_yaw_deg()))))
	print("[raycast] jump while turning: air %.2f s, steer centred to %.2f deg, yaw drift %.1f deg" % [
		air_time, rad_to_deg(steer_air), yaw_air])
	_check(not bool(air_tel.get("grounded", true)) and air_time > 0.2,
		"bike is airborne at the jump apex (air time %.2f s)" % air_time)
	_check(steer_air < deg_to_rad(1.5),
		"holding turn in the air centres the steering (%.2f deg)" % rad_to_deg(steer_air))
	_check(yaw_air < 5.0, "holding turn in the air does not spin the bike (yaw drift %.1f deg)" % yaw_air)

	var landed := false
	for i in 240:
		await physics_frame
		if _bike.front_grounded or _bike.rear_grounded:
			landed = true
			break
	var landing_tel := _bike.get_telemetry()
	var assist_on_touchdown := float(landing_tel.get("landing_assist", 0.0))
	_check(landed and assist_on_touchdown > 0.0,
		"touchdown starts the landing assist window (%.2f s left)" % assist_on_touchdown)
	await _wait(0.35)
	var fwd1 := -_bike.global_transform.basis.z
	var right1 := _bike.global_transform.basis.x
	var flat_fwd := Vector3(fwd1.x, 0.0, fwd1.z)
	flat_fwd = flat_fwd.normalized() if flat_fwd.length_squared() > 0.0001 else fwd1
	var flat_right := Vector3(right1.x, 0.0, right1.z)
	flat_right = flat_right.normalized() if flat_right.length_squared() > 0.0001 else right1
	var fwd_speed := _bike.linear_velocity.dot(flat_fwd)
	var lat_speed := absf(_bike.linear_velocity.dot(flat_right))
	var yaw_rate := absf(_bike.angular_velocity.dot(Vector3.UP))
	print("[raycast] jump landing 0.35 s later: forward %.2f m/s, sideways %.2f m/s, yaw rate %.2f rad/s, grounded %s" % [
		fwd_speed, lat_speed, yaw_rate, str(_bike.front_grounded or _bike.rear_grounded)])
	_check(_bike.front_grounded or _bike.rear_grounded, "bike is back on the ground after the jump")
	_check(fwd_speed > 4.2, "landing keeps most forward speed (%.2f of 7.00 m/s)" % fwd_speed)
	_check(lat_speed < 0.8, "landing scrubs the sideways slide (%.2f m/s was 2.50)" % lat_speed)
	_check(_tilt_deg() < 12.0, "landing stays upright while turning (tilt %.1f deg)" % _tilt_deg())
	_check(yaw_rate < 2.2, "landing does not spin the bike out (yaw rate %.2f rad/s)" % yaw_rate)
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.3)


func _measure_turn_braking(mode: String) -> Dictionary:
	_bike.set_inputs(0.0, 0.0, 0.0)
	_select_gear(3)
	_bike.reset_to_spawn()
	await _wait(0.2)
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(1.9)
	var speed0 := _bike.forward_speed()
	var yaw0 := _yaw_deg()
	match mode:
		"coast":
			_bike.set_inputs(1.0, 0.0, 0.0)
		"combined":
			_bike.set_inputs(1.0, 0.0, 1.0)
		"rear":
			_bike.set_inputs_split(1.0, 0.0, 0.0, 1.0)
	var prev_yaw := yaw0
	var max_step_yaw := 0.0
	var lean_mid := 0.0
	for step in 6:
		await _wait(0.1)
		var now_yaw := _yaw_deg()
		var step_yaw := absf(rad_to_deg(angle_difference(deg_to_rad(prev_yaw), deg_to_rad(now_yaw))))
		max_step_yaw = maxf(max_step_yaw, step_yaw)
		prev_yaw = now_yaw
		if step == 2:
			lean_mid = float(_bike.get_telemetry().get("lean_deg", 0.0))
	var yaw1 := _yaw_deg()
	return {
		"speed0": speed0,
		"speed1": _bike.forward_speed(),
		"yaw": rad_to_deg(angle_difference(deg_to_rad(yaw0), deg_to_rad(yaw1))),
		"lean": float(_bike.get_telemetry().get("lean_deg", 0.0)),
		"lean_mid": lean_mid,
		"max_step_yaw": max_step_yaw,
	}


func _test_brake_turn_stability() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
	var coast_turn: Dictionary = await _measure_turn_braking("coast")
	var brake_turn: Dictionary = await _measure_turn_braking("combined")
	var rear_turn: Dictionary = await _measure_turn_braking("rear")
	print("[raycast] turn 0.6 s: coast yaw %.1f deg speed %.2f lean %.1f/%.1f, brake yaw %.1f speed %.2f lean %.1f/%.1f, rear yaw %.1f speed %.2f lean %.1f/%.1f (mid/final)" % [
		float(coast_turn.yaw), float(coast_turn.speed1), float(coast_turn.lean_mid), float(coast_turn.lean),
		float(brake_turn.yaw), float(brake_turn.speed1), float(brake_turn.lean_mid), float(brake_turn.lean),
		float(rear_turn.yaw), float(rear_turn.speed1), float(rear_turn.lean_mid), float(rear_turn.lean)])
	_check(float(brake_turn.speed0) > 5.0 and float(coast_turn.speed0) > 5.0,
		"brake-turn setup: riding at speed (%.2f / %.2f m/s)" % [float(brake_turn.speed0), float(coast_turn.speed0)])
	_check(float(brake_turn.speed1) < float(coast_turn.speed1) - 1.5,
		"combined braking slows the bike (%.2f vs coast %.2f m/s)" % [float(brake_turn.speed1), float(coast_turn.speed1)])
	_check(absf(float(brake_turn.yaw)) < absf(float(coast_turn.yaw)) * 0.45,
		"combined braking in a turn does not carve tighter (yaw %.1f vs coast %.1f deg)" % [
			float(brake_turn.yaw), float(coast_turn.yaw)])
	_check(absf(float(brake_turn.lean_mid)) > absf(float(coast_turn.lean_mid)) * 0.6,
		"combined braking stays leaned mid-corner (%.1f vs coast %.1f deg)" % [
			float(brake_turn.lean_mid), float(coast_turn.lean_mid)])
	_check(float(rear_turn.speed1) < float(coast_turn.speed1) - 1.5,
		"rear brake slows the bike in a turn (%.2f vs coast %.2f m/s)" % [
			float(rear_turn.speed1), float(coast_turn.speed1)])
	_check(absf(float(rear_turn.yaw)) < absf(float(coast_turn.yaw)) * 0.6,
		"rear brake in a turn does not carve tighter (yaw %.1f vs coast %.1f deg)" % [
			float(rear_turn.yaw), float(coast_turn.yaw)])
	_check(absf(float(rear_turn.lean)) > absf(float(coast_turn.lean)) * 0.65,
		"rear brake in a turn stays leaned, no sudden stand-up (%.1f vs coast %.1f deg)" % [
			float(rear_turn.lean), float(coast_turn.lean)])
	_check(float(rear_turn.max_step_yaw) < float(coast_turn.max_step_yaw) * 0.75,
		"rear brake in a turn has no sudden yaw spike (max %.1f vs coast %.1f deg/0.1 s)" % [
			float(rear_turn.max_step_yaw), float(coast_turn.max_step_yaw)])
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.2)


func _test_brake_no_reverse_no_jitter() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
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
	_bike.set_inputs(0.0, 0.0, 1.0)
	_check(absf(_bike._ext_brake_front - 0.6) < 0.0001 and absf(_bike._ext_brake_rear - 0.4) < 0.0001,
		"set_inputs single brake splits 60%% front / 40%% rear (%.2f / %.2f)" % [_bike._ext_brake_front, _bike._ext_brake_rear])
	var tel_hook := _bike.get_telemetry()
	_check(tel_hook.has("rear_lat_slip") and tel_hook.has("front_comp_vel"),
		"telemetry exposes rear_lat_slip and front_comp_vel hooks")
	_bike.set_inputs(0.0, 0.0, 0.0)


func _test_brake_dive() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
	_bike.set_inputs(0.0, 0.0, 0.0)
	_select_gear(3)
	_bike.reset_to_spawn()
	await _wait(0.25)
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(2.0)
	var speed0 := _bike.forward_speed()
	_bike.set_inputs(0.0, 0.0, 1.0)
	var peak_comp := 0.0
	var peak_vel := 0.0
	for i in 45:
		await physics_frame
		var tel := _bike.get_telemetry()
		peak_comp = maxf(peak_comp, float(tel.get("front_comp", 0.0)))
		peak_vel = maxf(peak_vel, float(tel.get("front_comp_vel", 0.0)))
	print("[raycast] brake dive from %.2f m/s: front comp %.4f m, comp vel %.3f m/s" % [speed0, peak_comp, peak_vel])
	_check(speed0 > 5.0, "dive setup: riding at speed (%.2f m/s)" % speed0)
	_check(peak_vel > 0.03 and peak_comp > 0.062,
		"front braking compresses the fork (comp %.4f m, vel %.3f m/s)" % [peak_comp, peak_vel])
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.2)


func _measure_braking_rear_slip(front_brake: float, rear_brake: float) -> float:
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.25)
	# Launch with a forward + sideways velocity so the rear tire has lateral
	# slip to resist while the brakes act.
	_bike.linear_velocity = Vector3(1.5, 0.0, -6.0)
	_bike.angular_velocity = Vector3.ZERO
	_bike.set_inputs_split(0.0, 0.0, front_brake, rear_brake)
	await _wait(0.10)
	var tel := _bike.get_telemetry()
	return absf(float(tel.get("rear_lat_slip", 0.0)))


func _test_split_brake_rear_grip() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
	var front_only := await _measure_braking_rear_slip(0.6, 0.0)
	var split_rear := await _measure_braking_rear_slip(0.6, 0.4)
	print("[raycast] rear lateral slip after 0.10 s brake: front-only %.3f m/s, split rear %.3f m/s" % [front_only, split_rear])
	_check(split_rear > front_only * 1.03,
		"rear brake lowers rear lateral grip: slip %.3f > front-only %.3f m/s" % [split_rear, front_only])
	_check(front_only > 0.01 and split_rear > 0.01, "split brake test actually produced rear lateral slip")
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.2)


func _test_action_brake_channels() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.2)
	_bike.clear_external_inputs()
	Input.action_press("accelerate")
	await _wait(1.5)
	Input.action_release("accelerate")
	Input.action_press("brake_front")
	await _wait(0.15)
	var tel := _bike.get_telemetry()
	_check(float(tel.get("front_brake", 0.0)) > 0.9 and float(tel.get("rear_brake", 0.0)) < 0.05,
		"brake_front action drives only the front brake (%.2f / %.2f)" % [
			float(tel.get("front_brake", 0.0)), float(tel.get("rear_brake", 0.0))])
	var s0 := _bike.forward_speed()
	await _wait(0.3)
	var s1 := _bike.forward_speed()
	_check(s1 < s0 - 1.0, "front brake action slows the bike (%.2f -> %.2f m/s)" % [s0, s1])
	Input.action_release("brake_front")
	Input.action_press("brake_rear")
	await _wait(0.15)
	tel = _bike.get_telemetry()
	_check(float(tel.get("rear_brake", 0.0)) > 0.9 and float(tel.get("front_brake", 0.0)) < 0.05,
		"brake_rear action drives only the rear brake (%.2f / %.2f)" % [
			float(tel.get("front_brake", 0.0)), float(tel.get("rear_brake", 0.0))])
	Input.action_release("brake_rear")
	Input.action_press("brake")
	await _wait(0.15)
	tel = _bike.get_telemetry()
	_check(absf(float(tel.get("front_brake", 0.0)) - _bike.front_brake_bias) < 0.05
		and absf(float(tel.get("rear_brake", 0.0)) - (1.0 - _bike.front_brake_bias)) < 0.05,
		"combined brake action still splits front/rear 60/40 (%.2f / %.2f)" % [
			float(tel.get("front_brake", 0.0)), float(tel.get("rear_brake", 0.0))])
	Input.action_release("brake")
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.2)


func _test_chase_camera() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.2)
	var chase := _bike.get_node("ChaseCamera") as Camera3D
	var rider := _bike.get_node("VisualPivot/RiderCamera") as Camera3D
	_check(_bike.is_chase_camera(), "riding starts in the third-person chase view")
	_check(chase.current and not rider.current, "chase camera is active, first-person camera off")
	_check(chase.top_level, "chase camera is top-level (does not lean with VisualPivot)")
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(1.5)
	_bike.set_inputs(0.0, 0.0, 0.0)
	await _wait(0.2)
	var rel := _bike.global_transform.affine_inverse() * chase.global_position
	print("[raycast] chase camera offset behind bike: (%.2f, %.2f, %.2f) m" % [rel.x, rel.y, rel.z])
	_check(rel.z > 2.5 and rel.z < 7.5, "chase camera trails behind the bike (+Z %.2f m)" % rel.z)
	_check(rel.y > 0.8 and rel.y < 3.2, "chase camera stays above the bike (%.2f m)" % rel.y)
	_check(absf(rel.x) < 1.5, "chase camera follows the bike's line (x %.2f m)" % rel.x)
	Input.action_press("toggle_camera")
	await _wait(0.1)
	Input.action_release("toggle_camera")
	_check(not _bike.is_chase_camera(), "toggle_camera action switches to first-person")
	_check(rider.current and not chase.current, "first-person RiderCamera becomes active")
	Input.action_press("toggle_camera")
	await _wait(0.1)
	Input.action_release("toggle_camera")
	_check(_bike.is_chase_camera() and chase.current and not rider.current,
		"toggle_camera action switches back to chase")
	var before := chase.global_position
	_bike.add_look(PI * 0.5, 0.0)
	await _wait(0.5)
	_check(chase.global_position.distance_to(before) > 1.0,
		"add_look orbits the chase camera around the bike (%.2f m)" % chase.global_position.distance_to(before))
	_bike.add_look(-PI * 0.5, 0.0)
	await _wait(0.5)
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()
	await _wait(0.2)
	rel = _bike.global_transform.affine_inverse() * chase.global_position
	_check(rel.z > 2.5, "reset snaps the chase camera back behind the bike (%.2f m)" % rel.z)
	_bike.set_inputs(0.0, 0.0, 0.0)
	await _wait(0.1)


func _test_pedal_pulse_and_coast() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
	_bike.set_inputs(0.0, 0.0, 0.0)
	_select_gear(2)
	_bike.reset_to_spawn()
	await _wait(0.25)
	_bike.set_inputs(0.0, 1.0, 0.0)
	var min_pulse := 999.0
	var max_pulse := -999.0
	var min_drive := 999999.0
	var max_drive := -999999.0
	for i in 90:
		await physics_frame
		var tel := _bike.get_telemetry()
		var pulse := float(tel.get("pedal_pulse", 1.0))
		var drive := float(tel.get("drive_force", 0.0))
		min_pulse = minf(min_pulse, pulse)
		max_pulse = maxf(max_pulse, pulse)
		min_drive = minf(min_drive, drive)
		max_drive = maxf(max_drive, drive)
	var g2_speed := _bike.forward_speed()
	var g2_range := max_drive - min_drive
	print("[raycast] pedal pulse G3: drive %.1f..%.1f N, pulse %.3f..%.3f, speed %.2f m/s" % [
		min_drive, max_drive, min_pulse, max_pulse, g2_speed])
	_check(max_pulse - min_pulse > 0.20, "G3 pedal stroke pulse is visible (pulse spread %.3f)" % (max_pulse - min_pulse))
	_check(g2_range > 25.0, "pedal drive torque varies over the stroke (spread %.1f N)" % g2_range)
	_check(g2_range < 260.0, "pedal pulse stays subtle (spread %.1f N < 260)" % g2_range)
	_check(g2_speed > 2.2, "pulsed pedalling still accelerates smoothly (%.2f m/s)" % g2_speed)
	_check(min_drive > 0.0, "drive never drops to zero mid-stroke (min %.1f N)" % min_drive)

	# Higher gears soften the pulse.
	_bike.set_inputs(0.0, 0.0, 0.0)
	_select_gear(6)
	_bike.reset_to_spawn()
	await _wait(0.25)
	_bike.set_inputs(0.0, 1.0, 0.0)
	var hi_min := 999.0
	var hi_max := -999.0
	for i in 90:
		await physics_frame
		var pulse_hi := float(_bike.get_telemetry().get("pedal_pulse", 1.0))
		hi_min = minf(hi_min, pulse_hi)
		hi_max = maxf(hi_max, pulse_hi)
	_check(hi_max - hi_min < max_pulse - min_pulse,
		"high gear smooths the pulse (G7 spread %.3f < G3 %.3f)" % [hi_max - hi_min, max_pulse - min_pulse])

	# Coasting is clean freewheeling with zero drive force.
	_bike.set_inputs(0.0, 0.0, 0.0)
	await _wait(0.1)
	var coast_drive := absf(float(_bike.get_telemetry().get("drive_force", 0.0)))
	_check(coast_drive < 0.0001, "coasting has zero drive force (%.4f N)" % coast_drive)
	_bike.set_inputs(0.0, 0.0, 0.0)


func _test_reset_to_spawn() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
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
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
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


func _run_stress_ticks(use_split: bool) -> bool:
	for i in 600:
		var t := float(i)
		var steer := sin(t * 0.07) * 0.8
		var throttle := 1.0 if int(t / 90.0) % 2 == 0 else 0.0
		var brake := 1.0 if int(t) % 240 > 190 else 0.0
		if use_split and brake > 0.0:
			_bike.set_inputs_split(steer, throttle, 0.6, 0.4)
		else:
			_bike.set_inputs(steer, throttle, brake)
		if i % 150 == 0:
			_bike.shift_gear(1 if int(t / 150.0) % 2 == 0 else -1)
		await physics_frame
		var p := _bike.global_position
		var lv := _bike.linear_velocity
		var av := _bike.angular_velocity
		if not (_is_finite_vec(p) and _is_finite_vec(lv) and _is_finite_vec(av)):
			return false
	return true


func _test_600_ticks_finite() -> void:
	# Baseline handling tests start from a healthy bike (wear/impact in earlier scenarios would otherwise carry over).
	_bike.reset_parts()
	_bike.clear_external_inputs()
	_bike.use_sphere_cast = true
	_bike.reset_to_spawn()
	await _wait(0.2)
	_spawn_tf = _bike.global_transform
	var all_finite := await _run_stress_ticks(false)
	_check(all_finite, "600 varied-input ticks stay finite (no NaN/Inf, sphere cast)")
	_bike.clear_external_inputs()
	_bike.set_inputs(0.0, 0.0, 1.0)
	await _wait(2.0)
	_bike.set_inputs(0.0, 0.0, 0.0)
	await _wait(0.2)
	_bike.reset_to_spawn()
	await _wait(0.2)
	_check(_is_finite_vec(_bike.global_position) and _bike.front_grounded and _bike.rear_grounded,
		"bike still settles normally after the 600-tick stress run")

	# Same stress run with the fallback raycast suspension.
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.use_sphere_cast = false
	_bike.reset_to_spawn()
	await _wait(0.4)
	var ray_finite := await _run_stress_ticks(true)
	_check(ray_finite, "600 varied-input ticks stay finite with use_sphere_cast = false (ray fallback)")
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.use_sphere_cast = true
	_bike.reset_to_spawn()
	await _wait(0.5)
	var tel := _bike.get_telemetry()
	var sag := float(tel.get("sag", 0.0))
	_check(_is_finite_vec(_bike.global_position) and _bike.front_grounded and _bike.rear_grounded
		and sag > 0.04 and sag < 0.09,
		"ray fallback settles on both wheels (sag %.4f m)" % sag)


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
