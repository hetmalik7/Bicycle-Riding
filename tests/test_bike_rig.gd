extends SceneTree
## Headless visual-rig check for the red bicycle GLB (wheels, steering, cranks,
## shifters, suspension lift). Run from the project folder:
##   godot --headless --path . -s res://tests/test_bike_rig.gd
## Exits with code 0 when every check passes, 1 otherwise.

const SCENE_PATH := "res://scenes/dev/test_ground.tscn"
const TRI_BUDGET := 12000

var _bike: Bike
var _rig: BikeRig
var _pivot_rest: Transform3D
var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	var world: Node = packed.instantiate()
	root.add_child(world)
	_bike = world.get_node("Bike") as Bike
	_rig = _bike.get_node("VisualPivot/Rig") as BikeRig
	await process_frame
	var pivot: Node3D = _rig.get_node("Model/Bicycle/SteeringPivot") as Node3D
	_pivot_rest = pivot.transform
	_bike.mount()
	await _wait(1.0)

	_test_structure()
	_test_rest_contact()
	await _test_pedal_and_roll()
	await _test_coast()
	await _test_steer()
	await _test_shifters()
	await _test_reset()
	_finished()


func _test_structure() -> void:
	_check(_rig != null, "rig exists under VisualPivot")
	_check(_rig.get_node_or_null("Model/Bicycle/Frame") is MeshInstance3D, "GLB frame is present")
	var pivot: Node3D = _rig.get_node("Model/Bicycle/SteeringPivot") as Node3D
	_check(absf(pivot.rotation_degrees.x - 24.0) < 0.01,
		"steering pivot keeps its 24 deg head-tube rake (%.2f)" % pivot.rotation_degrees.x)
	_check(pivot.get_node_or_null("ForkAndBars") is MeshInstance3D, "fork and bars exist under the steering pivot")
	_check(_rig.get_node_or_null("Model/Bicycle/SteeringPivot/FrontWheel") is MeshInstance3D,
		"front wheel is a child of the steering pivot")
	_check(_rig.get_node_or_null("Model/Bicycle/RearWheel") is MeshInstance3D, "rear wheel exists")
	_check(_rig.get_node_or_null("Model/Bicycle/Crankset/PedalRight") is Node3D
		and _rig.get_node_or_null("Model/Bicycle/Crankset/PedalLeft") is Node3D,
		"crankset has both pedals")
	_check(pivot.get_node_or_null("ShifterRightPaddle") is MeshInstance3D
		and pivot.get_node_or_null("ShifterRightTrigger") is MeshInstance3D
		and pivot.get_node_or_null("ShifterLeftPaddle") is MeshInstance3D,
		"handlebar shifters exist (right paddle, right trigger, left paddle)")

	var tris := _count_tris(_rig)
	_check(tris > 4000 and tris <= TRI_BUDGET, "rig triangle count %d is within budget (<= %d)" % [tris, TRI_BUDGET])
	print("  (rig triangles: %d)" % tris)


func _test_rest_contact() -> void:
	var front_wheel: MeshInstance3D = _rig.get_node("Model/Bicycle/SteeringPivot/FrontWheel") as MeshInstance3D
	var rear_wheel: MeshInstance3D = _rig.get_node("Model/Bicycle/RearWheel") as MeshInstance3D
	var front_radius: float = front_wheel.mesh.get_aabb().size.y * 0.5
	var rear_radius: float = rear_wheel.mesh.get_aabb().size.y * 0.5
	_check(absf(front_radius - _rig.wheel_radius) < 0.005,
		"front wheel mesh radius matches rig (%.3f vs %.3f)" % [front_radius, _rig.wheel_radius])
	_check(absf(rear_radius - _rig.wheel_radius) < 0.005,
		"rear wheel mesh radius matches rig (%.3f vs %.3f)" % [rear_radius, _rig.wheel_radius])
	var front_bottom := front_wheel.global_position.y - front_radius
	var rear_bottom := rear_wheel.global_position.y - rear_radius
	_check(absf(front_bottom) < 0.03, "front tire touches the ground at rest (bottom y %.3f)" % front_bottom)
	_check(absf(rear_bottom) < 0.03, "rear tire touches the ground at rest (bottom y %.3f)" % rear_bottom)
	_check(absf(front_wheel.global_position.y - _rig.wheel_radius) < 0.03,
		"front axle height matches wheel radius (%.3f vs %.3f)" % [front_wheel.global_position.y, _rig.wheel_radius])
	_check(absf(rear_wheel.global_position.y - _rig.wheel_radius) < 0.03,
		"rear axle height matches wheel radius (%.3f vs %.3f)" % [rear_wheel.global_position.y, _rig.wheel_radius])
	# Visual wheel positions are set by bike.gd from raycast suspension.
	var front_z := front_wheel.global_position.z - _bike.global_position.z
	var rear_z := rear_wheel.global_position.z - _bike.global_position.z
	_check(absf(front_z - (-0.59)) < 0.02, "front visual axle z matches mount (-0.59, got %.3f)" % front_z)
	_check(absf(rear_z - 0.56) < 0.02, "rear visual axle z matches mount (0.56, got %.3f)" % rear_z)
	_check(absf(front_wheel.global_position.x - _bike.global_position.x) < 0.005,
		"front wheel sits on the centre line at rest")


func _test_pedal_and_roll() -> void:
	var crank0: float = _rig._crank_angle
	var spin_front0: float = _rig._front_spin
	var spin_rear0: float = _rig._rear_spin
	var start_pos := _bike.global_position
	var front_wheel: MeshInstance3D = _rig.get_node("Model/Bicycle/SteeringPivot/FrontWheel") as MeshInstance3D
	var rear_wheel: MeshInstance3D = _rig.get_node("Model/Bicycle/RearWheel") as MeshInstance3D
	var pedal_left: Node3D = _rig.get_node("Model/Bicycle/Crankset/PedalLeft") as Node3D
	var pedal_right: Node3D = _rig.get_node("Model/Bicycle/Crankset/PedalRight") as Node3D

	Input.action_press("accelerate")
	await _wait(1.0)
	var speed := _bike.forward_speed()
	var distance := start_pos.distance_to(_bike.global_position)
	_check(speed > 2.0, "pedalling: bike accelerates to %.1f m/s" % speed)

	var crank_delta: float = _rig._crank_angle - crank0
	_check(crank_delta < -1.0, "pedalling: cranks turn forward, same sign as wheels (%.2f rad)" % crank_delta)
	var left_up := (pedal_left.global_transform.basis * Vector3.UP).dot(Vector3.UP)
	var right_up := (pedal_right.global_transform.basis * Vector3.UP).dot(Vector3.UP)
	_check(left_up > 0.999 and right_up > 0.999, "pedals stay level while the cranks turn (up %.3f / %.3f)" % [left_up, right_up])

	var front_delta: float = _rig._front_spin - spin_front0
	var rear_delta: float = _rig._rear_spin - spin_rear0
	_check(front_delta < -1.0 and rear_delta < -1.0, "wheels roll forward (front %.2f, rear %.2f rad)" % [front_delta, rear_delta])
	_check(absf(front_delta - rear_delta) < 0.05, "front and rear wheels spin together (%.2f vs %.2f rad)" % [front_delta, rear_delta])
	# Rolled distance from wheel angle should roughly match the distance ridden.
	var rolled := -rear_delta * _rig.wheel_radius
	_check(absf(rolled - distance) < maxf(0.25 * distance, 0.3),
		"wheel spin matches distance travelled (%.2f m rolled vs %.2f m ridden)" % [rolled, distance])
	_check(front_wheel.global_position.y > 0.25 and rear_wheel.global_position.y > 0.25, "wheels stay on the ground while riding")
	# Suspension lift should move the visual wheel off its GLB rest height.
	var front_lift: float = _bike._front_comp - _bike._front_sag_ref
	var rear_lift: float = _bike._rear_comp - _bike._rear_sag_ref
	var pivot: Node3D = _rig.get_node("Model/Bicycle/SteeringPivot") as Node3D
	_check(pivot.position.is_equal_approx(_pivot_rest.origin), "steering pivot stays on its head-tube origin")
	_check(absf(front_wheel.position.y - (-0.5537 + front_lift / cos(deg_to_rad(_rig.head_rake_deg)))) < 0.002,
		"front wheel slides along the fork with suspension travel")
	_check(absf(rear_wheel.position.y - (0.36 + rear_lift)) < 0.002,
		"rear wheel moves vertically with suspension travel")


func _test_coast() -> void:
	Input.action_release("accelerate")
	await _wait(0.7)
	var speed := _bike.forward_speed()
	_check(speed > 1.0, "coasting: still rolling at %.1f m/s" % speed)
	var crank0: float = _rig._crank_angle
	var spin0: float = _rig._rear_spin
	await _wait(0.5)
	_check(absf(_rig._crank_angle - crank0) < 0.01, "coasting: cranks stop (%.4f rad drift)" % absf(_rig._crank_angle - crank0))
	_check(absf(_rig._crank_speed) < 0.02, "coasting: crank speed decays to zero (%.3f rad/s)" % _rig._crank_speed)
	var spin_delta: float = _rig._rear_spin - spin0
	_check(spin_delta < -0.3, "coasting: wheels keep freewheeling (%.2f rad)" % spin_delta)


func _test_steer() -> void:
	var pivot: Node3D = _rig.get_node("Model/Bicycle/SteeringPivot") as Node3D
	var fork_bars: MeshInstance3D = _rig.get_node("Model/Bicycle/SteeringPivot/ForkAndBars") as MeshInstance3D
	var front_wheel: MeshInstance3D = _rig.get_node("Model/Bicycle/SteeringPivot/FrontWheel") as MeshInstance3D
	var rake := deg_to_rad(_rig.head_rake_deg)
	_rig.force_update_transform()
	var to_rig := _rig.global_transform.affine_inverse()
	var fork_probe_rest: Vector3 = to_rig * (fork_bars.global_transform * Vector3(0.36, 0.55, 0.0))
	var front_rig_rest: Vector3 = to_rig * front_wheel.global_position

	Input.action_press("accelerate")
	Input.action_press("steer_left")
	await _wait(0.8)
	var physics_steer: float = _bike._steering
	_check(physics_steer < -0.1, "turning left: physics steering (right-positive) is %.2f rad" % physics_steer)
	# The rig keeps + = left, so physics steer is negated for it.
	var steer := -physics_steer
	var base_basis := _pivot_rest.basis.orthonormalized()
	var expected_basis := base_basis * Basis(Vector3.UP, steer)
	var rel := base_basis.inverse() * pivot.transform.basis
	var expected_rel := Basis(Vector3.UP, steer)
	var rel_err := maxf((rel * Vector3.RIGHT).distance_to(expected_rel * Vector3.RIGHT),
		(rel * Vector3.FORWARD).distance_to(expected_rel * Vector3.FORWARD))
	_check(rel_err < 0.002, "steering rotates the pivot around its local head-tube Y axis (err %.4f)" % rel_err)
	_check(pivot.position.is_equal_approx(_pivot_rest.origin), "pivot stays anchored at the head tube while steering")
	_check(fork_bars.global_transform.basis.is_equal_approx(pivot.global_transform.basis),
		"fork and handlebars follow the steering pivot")

	# Pivot axis is the raked head-tube axis in rig space.
	_rig.force_update_transform()
	var pivot_axis_rig: Vector3 = (_rig.global_transform.basis.inverse() * pivot.global_transform.basis.y).normalized()
	var expected_axis_rig: Vector3 = (Basis(Vector3.RIGHT, rake) * Vector3.UP).normalized()
	_check(pivot_axis_rig.dot(expected_axis_rig) > 0.999,
		"steering axis stays on the raked head-tube axis (dot %.4f)" % pivot_axis_rig.dot(expected_axis_rig))

	var axle_rig: Vector3 = (_rig.global_transform.basis.inverse() * front_wheel.global_transform.basis.x).normalized()
	_check(absf(axle_rig.dot(pivot_axis_rig)) < 0.002,
		"front wheel axle stays square to the steering axis (dot %.4f)" % axle_rig.dot(pivot_axis_rig))

	# The steered wheel pivots around the head tube at its current suspension lift.
	_rig.force_update_transform()
	to_rig = _rig.global_transform.affine_inverse()
	var fork_probe_now: Vector3 = to_rig * (fork_bars.global_transform * Vector3(0.36, 0.55, 0.0))
	_check(fork_probe_now.x - fork_probe_rest.x < -0.01,
		"bar-end moves left when steering left (dx %.3f)" % (fork_probe_now.x - fork_probe_rest.x))
	var front_rig_now: Vector3 = to_rig * front_wheel.global_position
	_check(front_rig_now.x - front_rig_rest.x < -0.004,
		"front wheel swings left around the head tube (dx %.4f)" % (front_rig_now.x - front_rig_rest.x))
	var front_lift: float = _bike._front_comp - _bike._front_sag_ref
	var wheel_local_expected := Vector3(0.0, -0.5537 + front_lift / maxf(cos(rake), 0.2), -0.042)
	var front_rig_expected := _pivot_rest.origin + expected_basis * wheel_local_expected
	var front_rig_actual: Vector3 = to_rig * front_wheel.global_position
	_check(front_rig_actual.distance_to(front_rig_expected) < 0.003,
		"steered wheel pivots around the head tube (off by %.4f m)" % front_rig_actual.distance_to(front_rig_expected))

	Input.action_release("steer_left")
	await _wait(0.9)
	_check(absf(_bike._steering) < 0.02, "steering recentres when released (%.3f rad)" % _bike._steering)
	_rig.force_update_transform()
	to_rig = _rig.global_transform.affine_inverse()
	var front_rig_back: Vector3 = to_rig * front_wheel.global_position
	_check(absf(front_rig_back.x - front_rig_rest.x) < 0.003,
		"front wheel returns to straight ahead (rig x %.4f vs %.4f)" % [front_rig_back.x, front_rig_rest.x])
	var rel_back := base_basis.inverse() * pivot.transform.basis
	_check((rel_back * Vector3.FORWARD).distance_to(Vector3.FORWARD) < 0.003, "steering pivot returns to its rest basis")
	Input.action_release("accelerate")


func _test_shifters() -> void:
	_bike.reset_to_spawn()
	await _wait(0.4)
	var paddle: Node3D = _rig.get_node("Model/Bicycle/SteeringPivot/ShifterRightPaddle") as Node3D
	var trigger: Node3D = _rig.get_node("Model/Bicycle/SteeringPivot/ShifterRightTrigger") as Node3D
	var left_paddle: Node3D = _rig.get_node("Model/Bicycle/SteeringPivot/ShifterLeftPaddle") as Node3D
	var base_paddle: Transform3D = paddle.transform
	var base_trigger: Transform3D = trigger.transform
	var base_left: Transform3D = left_paddle.transform
	_check(_bike.current_gear() == 4, "shifter test starts in G4 (got G%d)" % _bike.current_gear())

	# Downshift: right paddle clicks to negative rotation.y.
	_bike.shift_gear(-1)
	await physics_frame
	var down_pulse: float = _rig._down_pulse
	_check(down_pulse > 0.5, "downshift: right paddle click pulse is active (%.2f)" % down_pulse)
	_check(_rig._up_pulse == 0.0, "downshift: upshift trigger stays still")
	_check(paddle.position.is_equal_approx(base_paddle.origin), "downshift: shifter pivots in place")
	var paddle_dir_expected := (base_paddle.basis * Basis(Vector3.UP, -0.48 * down_pulse) * Vector3.RIGHT).normalized()
	var paddle_dir_actual := (paddle.transform.basis * Vector3.RIGHT).normalized()
	_check(paddle_dir_actual.distance_to(paddle_dir_expected) < 0.002,
		"downshift: paddle swings to negative rotation.y (err %.4f)" % paddle_dir_actual.distance_to(paddle_dir_expected))
	_check((trigger.transform.basis * Vector3.RIGHT).distance_to(base_trigger.basis * Vector3.RIGHT) < 0.001,
		"downshift: trigger is untouched")
	_check(not left_paddle.transform.is_equal_approx(base_left), "downshift: left paddle trims with the shift")
	await _wait(0.5)
	_check(_rig._down_pulse < 0.01, "downshift: paddle springs back (%.3f)" % _rig._down_pulse)
	_check((paddle.transform.basis * Vector3.RIGHT).distance_to(base_paddle.basis * Vector3.RIGHT) < 0.001,
		"downshift: paddle returns to rest")

	# Upshift: right trigger clicks to positive rotation.y.
	_bike.shift_gear(1)
	await physics_frame
	var up_pulse: float = _rig._up_pulse
	_check(up_pulse > 0.5, "upshift: trigger click pulse is active (%.2f)" % up_pulse)
	_check(_rig._down_pulse == 0.0, "upshift: downshift paddle stays still")
	var trigger_dir_expected := (base_trigger.basis * Basis(Vector3.UP, 0.42 * up_pulse) * Vector3.RIGHT).normalized()
	var trigger_dir_actual := (trigger.transform.basis * Vector3.RIGHT).normalized()
	_check(trigger_dir_actual.distance_to(trigger_dir_expected) < 0.002,
		"upshift: trigger swings to positive rotation.y (err %.4f)" % trigger_dir_actual.distance_to(trigger_dir_expected))
	_check((paddle.transform.basis * Vector3.RIGHT).distance_to(base_paddle.basis * Vector3.RIGHT) < 0.001,
		"upshift: paddle is untouched")
	await _wait(0.5)
	_check(_rig._up_pulse < 0.01, "upshift: trigger springs back (%.3f)" % _rig._up_pulse)
	_check((trigger.transform.basis * Vector3.RIGHT).distance_to(base_trigger.basis * Vector3.RIGHT) < 0.001,
		"upshift: trigger returns to rest")


func _test_reset() -> void:
	Input.action_press("accelerate")
	await _wait(0.5)
	_check(_rig._crank_speed > 1.0, "reset setup: cranks are turning (%.2f rad/s)" % _rig._crank_speed)
	_bike.reset_to_spawn()
	Input.action_release("accelerate")
	_check(is_zero_approx(_rig._crank_speed), "reset: cranks stop immediately")
	_check(is_zero_approx(_rig._down_pulse) and is_zero_approx(_rig._up_pulse), "reset: shifter pulses clear")
	_check(_bike.linear_velocity.length() < 0.01, "reset: bike is stationary")
	await _wait(0.05)
	var angle0: float = _rig._crank_angle
	var spin0: float = _rig._rear_spin
	await _wait(0.3)
	_check(absf(_rig._crank_angle - angle0) < 0.001, "reset: cranks stay still after reset")
	_check(absf(_rig._rear_spin - spin0) < 0.01, "reset: wheels are still after reset")
	_check(absf(_bike.forward_speed()) < 0.01, "reset: bike stays stationary after reset")


func _count_tris(n: Node) -> int:
	var total := 0
	if n is MeshInstance3D:
		total += _mesh_tris((n as MeshInstance3D).mesh)
	elif n is MultiMeshInstance3D:
		var mm := (n as MultiMeshInstance3D).multimesh
		if mm != null and mm.mesh != null:
			total += _mesh_tris(mm.mesh) * mm.instance_count
	for c in n.get_children():
		total += _count_tris(c)
	return total


func _mesh_tris(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var total := 0
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var idx = arr[Mesh.ARRAY_INDEX]
		if idx != null:
			total += (idx as PackedInt32Array).size() / 3
		else:
			total += (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	return total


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
