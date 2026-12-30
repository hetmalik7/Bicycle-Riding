extends SceneTree
## Headless check for the two playable bikes (BikeVariants + Bike.set_variant +
## BikeRig model swap): presets, swapped model/rake/wheel geometry, rest contact,
## faster gravel acceleration and clean restoration of the MTB baseline.
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_bike_variants.gd

const SCENE_PATH := "res://scenes/dev/test_ground.tscn"

var _world: Node
var _bike: Bike
var _rig: BikeRig
var _checks: int = 0
var _failed: Array[String] = []
var _mtb_ref_speed: float = 0.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var packed: PackedScene = load(SCENE_PATH)
	_world = packed.instantiate()
	root.add_child(_world)
	_bike = _world.get_node("Bike") as Bike
	_rig = _bike.get_node("VisualPivot/Rig") as BikeRig
	await process_frame

	_test_catalog()
	var baseline := _capture_baseline()
	_test_defaults(baseline)
	await _test_mtb_reference()
	await _test_swap_to_gravel()
	await _test_gravel_ride_and_acceleration()
	await _test_restore_mtb(baseline)

	_world.queue_free()
	await process_frame
	_finished()


func _test_catalog() -> void:
	_check(BikeVariants.ORDER.size() == 2
		and BikeVariants.has_variant(BikeVariants.MTB) and BikeVariants.has_variant(BikeVariants.GRAVEL),
		"catalog lists exactly the two playable bikes (mtb, gravel)")
	_check(not BikeVariants.has_variant("road") and not BikeVariants.has_variant(""),
		"unknown bike ids are rejected by the catalog")
	var models_ok := true
	var stats_ok := true
	var keys_ok := true
	var prop_names := {}
	for p in _bike.get_property_list():
		prop_names[str(p["name"])] = true
	for id: String in BikeVariants.ORDER:
		_check(not BikeVariants.name_of(id).is_empty() and not BikeVariants.blurb_of(id).is_empty(),
			"%s has a display name and blurb" % id)
		if not ResourceLoader.exists(BikeVariants.model_path(id)):
			models_ok = false
		var stats: Dictionary = BikeVariants.stats_of(id)
		for key: String in ["speed", "accel", "suspension"]:
			var v := float(stats.get(key, -1.0))
			if v < 0.0 or v > 1.0:
				stats_ok = false
		for key: String in BikeVariants.tuning_of(id).keys():
			if not prop_names.has(key):
				keys_ok = false
				print("  missing Bike property for tuning key: ", key)
	_check(models_ok, "both variant models exist on disk")
	_check(stats_ok, "all three stat bars for both bikes are in 0..1")
	_check(keys_ok, "every tuning key maps to an exported Bike property")
	var mtb := BikeVariants.stats_of(BikeVariants.MTB)
	var gravel := BikeVariants.stats_of(BikeVariants.GRAVEL)
	_check(float(gravel["speed"]) > float(mtb["speed"])
		and float(gravel["accel"]) > float(mtb["accel"])
		and float(mtb["suspension"]) > float(gravel["suspension"]),
		"gravel is faster/quicker, MTB has more suspension")
	var mt := BikeVariants.tuning_of(BikeVariants.MTB)
	var gt := BikeVariants.tuning_of(BikeVariants.GRAVEL)
	_check(float(gt["max_forward_speed"]) > float(mt["max_forward_speed"])
		and float(gt["front_spring_stiffness"]) > float(mt["front_spring_stiffness"])
		and float(gt["rest_length"]) < float(mt["rest_length"]),
		"gravel tuning: higher top speed, stiffer and shorter travel than MTB")


func _capture_baseline() -> Dictionary:
	var out := {}
	for p in _bike.get_property_list():
		var name := str(p["name"])
		if (p["usage"] & PROPERTY_USAGE_EDITOR) != 0 and name not in ["variant_id"]:
			var value: Variant = _bike.get(name)
			if value != null and not (value is Object):
				out[name] = value
	return out


func _test_defaults(baseline: Dictionary) -> void:
	_check(_bike.get_variant_id() == BikeVariants.MTB, "bike starts on the MTB variant")
	_check(_bike._rig.model_scene_path().ends_with("red_bicycle.glb"), "default rig model is the red MTB")
	_check(absf(_rig.head_rake_deg - 24.0) < 0.1, "MTB head-tube rake is 24 deg (%.2f)" % _rig.head_rake_deg)
	_check(absf(_bike.wheel_radius - 0.36) < 0.005, "MTB wheel radius is 0.36 m (%.3f)" % _bike.wheel_radius)
	_check(absf(_bike.wheelbase - 1.15) < 0.01, "MTB wheelbase is 1.15 m (%.3f)" % _bike.wheelbase)
	_check(not _bike.set_variant("tricycle"), "set_variant rejects an unknown id")
	_check(_bike.get_variant_id() == BikeVariants.MTB
		and absf(_bike.wheel_radius - 0.36) < 0.005,
		"rejected set_variant leaves the MTB untouched")
	_check(baseline.size() > 30, "baseline captured %d bike properties" % baseline.size())


func _test_mtb_reference() -> void:
	_bike.reset_to_spawn()
	_bike.mount()
	await _wait(1.0)
	Input.action_press("accelerate")
	await _wait(1.0)
	var mtb_speed := _bike.forward_speed()
	Input.action_release("accelerate")
	_check(mtb_speed > 2.0, "MTB accelerates from rest (%.2f m/s after 1 s)" % mtb_speed)
	_bike.park()
	_bike.reset_to_spawn()
	await _wait(0.2)
	_mtb_ref_speed = mtb_speed


func _test_swap_to_gravel() -> void:
	_bike.park()
	_bike.reset_to_spawn()
	var ok := _bike.set_variant(BikeVariants.GRAVEL)
	_check(ok and _bike.get_variant_id() == BikeVariants.GRAVEL, "set_variant switches to the gravel bike")
	_check(_rig.model_scene_path().ends_with("gravel_bike.glb"), "rig swapped to the green gravel model")
	_check(_rig.get_node_or_null("Model/Bicycle/Frame") is MeshInstance3D
		and _rig.get_node_or_null("Model/Bicycle/SteeringPivot/FrontWheel") is MeshInstance3D
		and _rig.get_node_or_null("Model/Bicycle/RearWheel") is MeshInstance3D
		and _rig.get_node_or_null("Model/Bicycle/Crankset/PedalLeft") is MeshInstance3D,
		"swapped model has the expected bicycle parts")
	var pivot := _rig.get_node("Model/Bicycle/SteeringPivot") as Node3D
	_check(absf(pivot.rotation_degrees.x - _rig.head_rake_deg) < 0.05
		and _rig.head_rake_deg > 17.5 and _rig.head_rake_deg < 20.0,
		"gravel head-tube rake follows the model (%.2f deg)" % _rig.head_rake_deg)
	_check(_rig.set_model(_rig.model_scene_path()) == false,
		"set_model is a no-op when the model is already bound")

	var tuning: Dictionary = BikeVariants.tuning_of(BikeVariants.GRAVEL)
	_check(is_equal_approx(_bike.rest_length, float(tuning["rest_length"]))
		and is_equal_approx(_bike.front_spring_stiffness, float(tuning["front_spring_stiffness"]))
		and is_equal_approx(_bike.rear_spring_stiffness, float(tuning["rear_spring_stiffness"]))
		and is_equal_approx(_bike.max_forward_speed, float(tuning["max_forward_speed"])),
		"gravel tuning applied to suspension and top speed")
	_check(is_equal_approx(_bike.front_mu_lat, float(tuning["front_mu_lat"]))
		and is_equal_approx(_bike.rear_mu_lat, float(tuning["rear_mu_lat"]))
		and is_equal_approx(_bike.mu_long, float(tuning["mu_long"])),
		"gravel tire grip tuning applied")
	_check(_bike.gear_ratios.size() == 7 and _bike.gear_max_speeds.size() == 7
		and _bike.gear_drive_forces.size() == 7
		and is_equal_approx(_bike.gear_max_speeds[6], float(tuning["max_forward_speed"]))
		and is_equal_approx(_bike.gear_drive_forces[0], float(tuning["gear_drive_forces"][0])),
		"gravel drivetrain (7 gears, speeds/forces/ratios) applied")
	var arrays_ok := _bike.gear_ratios is PackedFloat32Array
	_check(arrays_ok, "gear arrays stay PackedFloat32Array after applying the preset")

	var front_mount := _bike.get_node("FrontWheelMount") as Node3D
	var rear_mount := _bike.get_node("RearWheelMount") as Node3D
	_check(absf(_bike.wheel_radius - 0.348) < 0.01,
		"gravel wheel radius follows model axle height (%.3f m)" % _bike.wheel_radius)
	_check(absf(_rig.wheel_radius - _bike.wheel_radius) < 0.002,
		"rig cadence wheel radius matches the gravel tire (%.3f)" % _rig.wheel_radius)
	_check(front_mount.position.z < -0.45 and front_mount.position.z > -0.60
		and rear_mount.position.z > 0.45 and rear_mount.position.z < 0.60
		and absf(absf(rear_mount.position.z - front_mount.position.z) - _bike.wheelbase) < 0.01,
		"wheel mounts aligned to gravel axles (z %.3f / %.3f, wheelbase %.3f)" % [
			front_mount.position.z, rear_mount.position.z, _bike.wheelbase])

	# Rest contact with the swapped model.
	_bike.reset_to_spawn()
	_bike.mount()
	await _wait(1.0)
	var front_wheel := _rig.get_node("Model/Bicycle/SteeringPivot/FrontWheel") as MeshInstance3D
	var rear_wheel := _rig.get_node("Model/Bicycle/RearWheel") as MeshInstance3D
	var fr: float = front_wheel.mesh.get_aabb().size.y * 0.5
	var rr: float = rear_wheel.mesh.get_aabb().size.y * 0.5
	_check(absf(fr - _bike.wheel_radius) < 0.005 and absf(rr - _bike.wheel_radius) < 0.005,
		"gravel wheel mesh radii match the physics radius (%.3f/%.3f)" % [fr, rr])
	_check(absf(front_wheel.global_position.y - fr) < 0.04
		and absf(rear_wheel.global_position.y - rr) < 0.04,
		"both gravel tires rest on the ground (front %.3f, rear %.3f)" % [
			front_wheel.global_position.y - fr, rear_wheel.global_position.y - rr])
	_check(absf(front_wheel.global_position.z - _bike.global_position.z - front_mount.position.z) < 0.05
		and absf(rear_wheel.global_position.z - _bike.global_position.z - rear_mount.position.z) < 0.05,
		"gravel visual axles line up with the physics mounts")


func _test_gravel_ride_and_acceleration() -> void:
	var ref_speed: float = _mtb_ref_speed
	_bike.park()
	_bike.reset_to_spawn()
	await _wait(0.2)
	_bike.mount()
	await _wait(0.3)
	Input.action_press("accelerate")
	await _wait(1.0)
	var gravel_speed := _bike.forward_speed()
	var telemetry := _bike.get_telemetry()
	Input.action_release("accelerate")
	_check(gravel_speed > ref_speed * 1.03,
		"gravel accelerates faster than the MTB (%.2f vs %.2f m/s after 1 s)" % [gravel_speed, ref_speed])
	_check(str(telemetry.get("variant", "")) == BikeVariants.GRAVEL,
		"gravel ride telemetry reports the gravel variant")
	_check(_bike.current_gear() == 1 or _bike.current_gear() == 4,
		"gravel starts in a valid gear (G%d)" % _bike.current_gear())
	# Stability check: no NaN state while pedalling the swapped model.
	var pos := _bike.global_position
	var finite := is_finite(pos.x) and is_finite(pos.y) and is_finite(pos.z)
	_check(finite and pos.distance_to(Vector3.ZERO) > 0.5,
		"gravel bike rides forward without physics blow-ups (%.2f m from spawn)" % pos.distance_to(Vector3.ZERO))
	_bike.park()
	_bike.reset_to_spawn()
	await _wait(0.2)


func _test_restore_mtb(baseline: Dictionary) -> void:
	var ok := _bike.set_variant(BikeVariants.MTB)
	await _wait(0.4)
	_check(ok and _bike.get_variant_id() == BikeVariants.MTB, "set_variant switches back to the MTB")
	_check(_rig.model_scene_path().ends_with("red_bicycle.glb")
		and _rig.get_node_or_null("Model/Bicycle/Frame") is MeshInstance3D,
		"rig swapped back to the red MTB model")
	_check(absf(_rig.head_rake_deg - 24.0) < 0.1, "MTB rake restored to 24 deg (%.2f)" % _rig.head_rake_deg)
	var mismatches: Array[String] = []
	for key: String in baseline.keys():
		var before: Variant = baseline[key]
		var after: Variant = _bike.get(key)
		var same := false
		if before is PackedFloat32Array and after is PackedFloat32Array:
			same = before == after
		elif before is float or before is int:
			same = is_equal_approx(float(before), float(after))
		else:
			same = before == after
		if not same:
			mismatches.append("%s: %s -> %s" % [key, str(before), str(after)])
	_check(mismatches.is_empty(),
		"switching back restores every baseline bike property (%s)" % [", ".join(mismatches)])
	_check(absf(_bike.wheel_radius - 0.36) < 0.005
		and absf(_bike.wheelbase - 1.15) < 0.01,
		"MTB wheel geometry restored (r %.3f, wb %.3f)" % [_bike.wheel_radius, _bike.wheelbase])
	var front_mount := _bike.get_node("FrontWheelMount") as Node3D
	var rear_mount := _bike.get_node("RearWheelMount") as Node3D
	_check(absf(front_mount.position.z - (-0.59)) < 0.01
		and absf(rear_mount.position.z - 0.56) < 0.01,
		"MTB wheel mounts restored (z %.3f / %.3f)" % [front_mount.position.z, rear_mount.position.z])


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
