extends SceneTree
## Headless gameplay check for gear shifting, climb torque and high-gear speed.
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_gears.gd
## Exits with code 0 when every check passes, 1 otherwise.

const SCENE_PATH := "res://scenes/dev/test_ground.tscn"
const RAMP_X := 100.0
const RAMP_Y := 5.0
const RAMP_DEG := 20.0

var _world: Node
var _bike: Bike
var _rig: BikeRig
var _player: Player
var _ramp: StaticBody3D
var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	_world = packed.instantiate()
	root.add_child(_world)
	_bike = _world.get_node("Bike") as Bike
	_rig = _bike.get_node("VisualPivot/Rig") as BikeRig
	_player = _world.get_node("Player") as Player
	_build_ramp()
	_bike.mount()
	await _wait(1.0)

	_test_gear_setup()
	await _test_cadence_and_telemetry()
	await _test_shift_actions_and_keys()
	await _test_climb_and_torque()
	await _test_high_gear_speeds_and_steering()
	_finished()


func _build_ramp() -> void:
	_ramp = StaticBody3D.new()
	_ramp.name = "Ramp20"
	_ramp.collision_layer = 1
	_ramp.collision_mask = 0
	_ramp.set_meta("surface_type", "road")
	_ramp.set_meta("surface_grip", 1.0)
	_ramp.position = Vector3(RAMP_X, RAMP_Y, 0.0)
	_ramp.rotation = Vector3(deg_to_rad(RAMP_DEG), 0.0, 0.0)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(6.0, 1.0, 40.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	_ramp.add_child(shape)
	_world.add_child(_ramp)


func _ramp_tf() -> Transform3D:
	var basis := Basis(Vector3.RIGHT, deg_to_rad(RAMP_DEG))
	return Transform3D(basis, Vector3(RAMP_X, RAMP_Y, 0.0))


func _select_gear(index: int) -> void:
	while _bike.current_gear() - 1 < index:
		_bike.shift_gear(1)
	while _bike.current_gear() - 1 > index:
		_bike.shift_gear(-1)


func _reset_flat() -> void:
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn()


func _physical_keys(action: StringName) -> Array:
	var keys := []
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			keys.append((ev as InputEventKey).physical_keycode)
	return keys


func _test_gear_setup() -> void:
	_check(_bike.gear_ratios.size() == 7 and _bike.gear_max_speeds.size() == 7
		and _bike.gear_drive_forces.size() == 7,
		"7 gears configured (ratios, max speeds, drive forces)")
	var rising := true
	for i in range(1, 7):
		if _bike.gear_ratios[i] <= _bike.gear_ratios[i - 1] \
				or _bike.gear_max_speeds[i] <= _bike.gear_max_speeds[i - 1]:
			rising = false
	_check(rising, "gear ratios and max speeds rise from G1 to G7")
	_check(_rig.gear_ratios == _bike.gear_ratios,
		"Bike.gear_ratios is the source of truth synced to the rig")
	_check(_bike.gear_max_speeds[6] >= 15.0
		and _bike.gear_max_speeds[6] > _bike.gear_max_speeds[3] * 1.5,
		"G7 speed cap is high and clearly above G4 (%.1f vs %.1f m/s)" % [
			_bike.gear_max_speeds[6], _bike.gear_max_speeds[3]])
	_check(_bike.max_forward_speed >= _bike.gear_max_speeds[6],
		"global speed cap does not clamp top gear (%.1f >= %.1f)" % [
			_bike.max_forward_speed, _bike.gear_max_speeds[6]])


func _test_cadence_and_telemetry() -> void:
	var c1 := _bike.cadence_rpm_for(4.0, 0)
	var c4 := _bike.cadence_rpm_for(4.0, 3)
	var c7 := _bike.cadence_rpm_for(4.0, 6)
	_check(c1 > 100.0 and c1 > c4 * 1.5 and c4 > c7 * 2.0,
		"same speed spins cranks much faster in low gears (G1 %.0f > G4 %.0f > G7 %.0f rpm at 4 m/s)" % [c1, c4, c7])

	_select_gear(0)
	_reset_flat()
	await _wait(0.4)
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(1.0)
	var tel := _bike.get_telemetry()
	var ratio := float(tel.get("gear_ratio", 0.0))
	var wheel_rpm := float(tel.get("wheel_rpm", 0.0))
	var cadence_rpm := float(tel.get("cadence_rpm", 0.0))
	var speed := float(tel.get("forward_speed", 0.0))
	print("[gears] G1 after 1 s: speed %.2f m/s, wheel %.0f rpm, cadence %.0f rpm" % [speed, wheel_rpm, cadence_rpm])
	_check(absf(ratio - _bike.gear_ratios[0]) < 0.001,
		"telemetry reports the current gear ratio (%.2f)" % ratio)
	_check(wheel_rpm > 20.0 and cadence_rpm > 30.0,
		"telemetry reports wheel + cadence rpm while pedalling (%.0f / %.0f)" % [wheel_rpm, cadence_rpm])
	_check(absf(cadence_rpm - _bike.cadence_rpm_for(speed, 0)) < 0.5,
		"telemetry cadence matches speed / gear ratio (%.1f rpm)" % cadence_rpm)
	_bike.set_inputs(0.0, 0.0, 0.0)
	await _wait(0.2)
	_check(is_zero_approx(float(_bike.get_telemetry().get("cadence_rpm", -1.0))),
		"coasting shows 0 cadence rpm")


func _test_shift_actions_and_keys() -> void:
	for action in ["shift_up", "shift_down"]:
		_check(InputMap.has_action(action), "input action '%s' is defined" % action)
	var up_keys := _physical_keys(&"shift_up")
	var down_keys := _physical_keys(&"shift_down")
	_check(KEY_E in up_keys and KEY_BRACKETRIGHT in up_keys,
		"shift_up is bound to E and ] (%s)" % str(up_keys))
	_check(KEY_Q in down_keys and KEY_BRACKETLEFT in down_keys,
		"shift_down is bound to Q and [ (%s)" % str(down_keys))

	_select_gear(3)
	_reset_flat()
	await _wait(0.4)
	Input.action_press("shift_up")
	await _wait(0.2)
	_check(_bike.current_gear() == 5, "shift_up action shifts up one gear to G5 (got G%d)" % _bike.current_gear())
	await _wait(0.2)
	_check(_bike.current_gear() == 5, "holding shift_up does not auto-repeat (G%d)" % _bike.current_gear())
	Input.action_release("shift_up")
	await _wait(0.1)
	Input.action_press("shift_down")
	await _wait(0.1)
	Input.action_release("shift_down")
	await _wait(0.1)
	_check(_bike.current_gear() == 4, "shift_down action shifts back down to G4 (got G%d)" % _bike.current_gear())

	# E is both Interact and Shift Up: on the bike it must shift, not dismount.
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.park()
	_player.reset_to_spawn()
	await _wait(0.4)
	_player._mount()
	await _wait(0.2)
	_check(_player.is_on_bike() and _bike.current_gear() == 4, "player mounted at G4 for the E-key check")
	Input.action_press("interact")
	Input.action_press("shift_up")
	await _wait(0.1)
	Input.action_release("shift_up")
	Input.action_release("interact")
	await _wait(0.1)
	_check(_player.is_on_bike() and _bike.current_gear() == 5,
		"E on the bike (Interact + Shift Up) upshifts without dismounting (G%d)" % _bike.current_gear())
	Input.action_press("shift_down")
	await _wait(0.1)
	Input.action_release("shift_down")
	await _wait(0.1)
	_check(_bike.current_gear() == 4, "shift_down returns the bike to G4")
	Input.action_press("interact")
	await _wait(0.1)
	Input.action_release("interact")
	await _wait(0.2)
	_check(not _player.is_on_bike() and _bike.is_parked(), "plain Interact while stopped still dismounts")
	_player.reset_to_spawn()
	_bike.mount()
	await _wait(0.3)


func _test_climb_and_torque() -> void:
	var tf := _ramp_tf()
	var up_dir := tf.basis * Vector3(0.0, 0.0, -1.0)

	# G1 is the climbing gear: it pulls the bike up a 20 deg slope.
	_select_gear(0)
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn(tf)
	await _wait(0.6)
	_bike.set_inputs(0.0, 1.0, 0.0)
	var start := _bike.global_position
	await _wait(3.0)
	var climbed := (_bike.global_position - start).dot(up_dir)
	var v_g1 := _bike.forward_speed()
	print("[gears] 20 deg ramp G1: speed %.2f m/s, climbed %.2f m, dy %.2f m" % [
		v_g1, climbed, _bike.global_position.y - start.y])
	_check(_bike.front_grounded and _bike.rear_grounded, "20 deg ramp: both wheels stay on the slope")
	_check(v_g1 > 1.0, "20 deg ramp: G1 climbs (%.2f m/s)" % v_g1)
	_check(climbed > 1.5, "20 deg ramp: G1 gains ground uphill (%.2f m in 3 s)" % climbed)
	_check(_bike.global_position.y > start.y + 0.5,
		"20 deg ramp: G1 gains height (%.2f m)" % (_bike.global_position.y - start.y))
	_bike.set_inputs(0.0, 0.0, 0.0)

	# G4 is too tall for the same climb: it stalls and loses ground.
	_select_gear(3)
	_bike.reset_to_spawn(tf)
	await _wait(0.6)
	_bike.set_inputs(0.0, 1.0, 0.0)
	start = _bike.global_position
	await _wait(3.0)
	var gained := (_bike.global_position - start).dot(up_dir)
	var v_g4 := _bike.forward_speed()
	print("[gears] 20 deg ramp G4: speed %.2f m/s, uphill %.2f m" % [v_g4, gained])
	_check(v_g4 < 0.4, "20 deg ramp: G4 cannot hold speed on the climb (%.2f m/s)" % v_g4)
	_check(gained < 0.5, "20 deg ramp: G4 does not climb the slope (%.2f m gained)" % gained)
	_bike.set_inputs(0.0, 0.0, 0.0)

	# On the flat, the low gear pulls harder from rest than the top gear.
	_select_gear(0)
	_reset_flat()
	await _wait(0.4)
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(1.0)
	var v1 := _bike.forward_speed()
	_bike.set_inputs(0.0, 0.0, 0.0)

	_select_gear(6)
	_reset_flat()
	await _wait(0.4)
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(1.0)
	var v7 := _bike.forward_speed()
	_bike.set_inputs(0.0, 0.0, 0.0)
	_check(v1 > v7 + 0.5,
		"low gear pulls harder from rest (G1 %.2f vs G7 %.2f m/s after 1 s)" % [v1, v7])


func _test_high_gear_speeds_and_steering() -> void:
	_select_gear(3)
	_reset_flat()
	await _wait(0.4)
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(6.0)
	var v4 := _bike.forward_speed()
	print("[gears] flat G4 after 6 s: %.2f m/s" % v4)
	_check(v4 > 7.8 and v4 <= 9.1, "G4 cruises near its 8.8 m/s cap (%.2f m/s)" % v4)

	Input.action_press("shift_up")
	await _wait(0.06)
	Input.action_release("shift_up")
	await _wait(0.1)
	_check(_bike.current_gear() == 5, "shifting up under throttle reaches G5")
	await _wait(3.5)
	var v5 := _bike.forward_speed()
	print("[gears] flat G5: %.2f m/s" % v5)
	_check(v5 > 10.0 and v5 <= 11.2, "G5 goes faster than G4 (%.2f m/s)" % v5)

	Input.action_press("shift_up")
	await _wait(0.06)
	Input.action_release("shift_up")
	await _wait(0.1)
	_check(_bike.current_gear() == 6, "shifting up under throttle reaches G6")
	await _wait(3.5)
	var v6 := _bike.forward_speed()
	print("[gears] flat G6: %.2f m/s" % v6)
	_check(v6 > 12.0 and v6 <= 13.4, "G6 goes faster than G5 (%.2f m/s)" % v6)

	Input.action_press("shift_up")
	await _wait(0.06)
	Input.action_release("shift_up")
	await _wait(0.1)
	_check(_bike.current_gear() == 7, "shifting up under throttle reaches G7")
	await _wait(4.5)
	var v7 := _bike.forward_speed()
	print("[gears] flat G7: %.2f m/s (%.0f km/h)" % [v7, v7 * 3.6])
	_check(v7 > 14.2 and v7 <= 15.9, "G7 reaches a high cruising speed (%.2f m/s = %.0f km/h)" % [v7, v7 * 3.6])
	_check(v7 > v4 * 1.5, "top gear is clearly faster than G4 (%.2f vs %.2f m/s)" % [v7, v4])

	# High speed steering lock is a small fraction of the low-speed lock.
	_bike.set_inputs(1.0, 1.0, 0.0)
	await _wait(0.5)
	var steer_high := absf(float(_bike.get_telemetry().get("steer_rad", 0.0)))
	var v_high := _bike.forward_speed()
	_bike.set_inputs(0.0, 1.0, 0.0)
	_check(v_high > 12.0, "high-speed steering check runs at speed (%.2f m/s)" % v_high)
	_check(steer_high > 0.0 and steer_high < 0.08,
		"at high speed the steering lock is tiny (%.1f deg at %.1f m/s)" % [rad_to_deg(steer_high), v_high])

	# Downshifting at speed selects the lower gear but carries the speed.
	var v_before := _bike.forward_speed()
	for i in 3:
		Input.action_press("shift_down")
		await _wait(0.06)
		Input.action_release("shift_down")
		await _wait(0.06)
	_check(_bike.current_gear() == 4, "three shift_downs from G7 land on G4")
	var v_after := _bike.forward_speed()
	_check(v_after > 9.5 and v_before - v_after < 3.0,
		"downshifting at speed does not slam the brakes (%.2f -> %.2f m/s)" % [v_before, v_after])

	# Low-speed steering has a generous lock (compared with steer_high).
	_select_gear(0)
	_reset_flat()
	await _wait(0.4)
	_bike.set_inputs(1.0, 1.0, 0.0)
	await _wait(0.6)
	var steer_low := absf(float(_bike.get_telemetry().get("steer_rad", 0.0)))
	_bike.set_inputs(0.0, 0.0, 0.0)
	_check(steer_low > 0.35, "low-speed steering has a generous lock (%.0f deg)" % rad_to_deg(steer_low))
	_check(steer_low > steer_high * 5.0,
		"high-speed lock is far smaller than low-speed (%.1f vs %.1f deg)" % [
			rad_to_deg(steer_high), rad_to_deg(steer_low)])


func _wait(seconds: float) -> void:
	var frames := int(round(seconds * float(Engine.physics_ticks_per_second)))
	for i in frames:
		await physics_frame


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
