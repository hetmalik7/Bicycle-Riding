extends SceneTree
## Headless gameplay check for the terrain surfaces: road / mud / grass query
## API and the real physics difference while riding a bike over each surface.
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_surfaces.gd
## Exits with code 0 when every check passes, 1 otherwise.

const GEN_SCRIPT := "res://scripts/world/TerrainGenerator.gd"
const SCENE_PATH := "res://scenes/dev/test_ground.tscn"
const SEED := 424242

var _checks: int = 0
var _failed: Array[String] = []
var _bike: Bike
var _gen: TerrainGenerator
var _events: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_gen = (load(GEN_SCRIPT) as GDScript).new()
	_gen.terrain_seed = SEED
	_gen.load_radius = 0
	_gen.unload_radius = 0
	root.add_child(_gen)
	_gen.set_process(false)
	for key in _gen.loaded_chunk_keys():
		var chunk := _gen.get_chunk(key)
		if chunk != null:
			chunk.collision_layer = 0

	var packed: PackedScene = load(SCENE_PATH)
	var world: Node = packed.instantiate()
	root.add_child(world)
	var ground := world.get_node("Ground") as StaticBody3D
	ground.collision_layer = 0
	_bike = world.get_node("Bike") as Bike
	_bike.surface_changed.connect(_on_surface_changed)

	var road_pt := Vector2(0.0, 0.0)
	var road_dir := _gen.road_direction_at(road_pt.x, road_pt.y)
	if road_dir == Vector2.ZERO:
		road_dir = Vector2(0.0, -1.0)
	_check(_gen.surface_at(road_pt.x, road_pt.y) == "road", "spawn point is classified as road")

	var mud_pt := Vector2.ZERO
	var mud_dir := Vector2.ZERO
	var grass_pt := Vector2.ZERO
	var grass_dir := Vector2(1.0, 0.0)
	for iz in 81:
		for ix in 81:
			var p := Vector2(-160.0 + float(ix) * 4.0, -160.0 + float(iz) * 4.0)
			if mud_pt == Vector2.ZERO and _gen.surface_at(p.x, p.y) == "mud":
				var td := _trail_dir(p)
				if td != Vector2.ZERO and _line_ok(p, td, 12.0, "mud"):
					mud_pt = p
					mud_dir = td
			if grass_pt == Vector2.ZERO and _gen.surface_at(p.x, p.y) == "grass":
				if _line_ok(p, grass_dir, 12.0, "grass") and _line_ok(p, -grass_dir, 4.0, "grass"):
					grass_pt = p
	_check(mud_pt != Vector2.ZERO, "found a straight mud trail section (%s)" % str(mud_pt))
	_check(grass_pt != Vector2.ZERO, "found an open grass area (%s)" % str(grass_pt))
	if mud_pt == Vector2.ZERO or grass_pt == Vector2.ZERO:
		_finished()
		return

	# Build three flat, long test strips (colliders tagged as terrain chunks so
	# the bike asks the terrain generator what is under each wheel).
	_make_strip(road_pt, road_dir)
	_make_strip(mud_pt, mud_dir)
	var grass_strip_pt := grass_pt - grass_dir * 4.0
	_make_strip(grass_strip_pt, grass_dir)

	_bike.mount()
	await _wait(0.5)

	var road := await _ride(road_pt, road_dir)
	var mud := await _ride(mud_pt, mud_dir)
	var grass := await _ride(grass_strip_pt, grass_dir)

	_check(str(road.surface) == "road", "road strip reports surface 'road' (%s)" % str(road.surface))
	_check(str(mud.surface) == "mud", "mud strip reports surface 'mud' (%s)" % str(mud.surface))
	_check(str(grass.surface) == "grass", "grass strip reports surface 'grass' (%s)" % str(grass.surface))

	_check(absf(float(road.grip) - _bike.road_grip) < 0.001
		and absf(float(road.roll) - _bike.road_rolling_factor) < 0.001
		and absf(float(road.drag)) < 0.001,
		"road grip %.2f / rolling x%.2f / no extra drag" % [float(road.grip), float(road.roll)])
	_check(absf(float(mud.grip) - _bike.mud_grip) < 0.001
		and absf(float(mud.roll) - _bike.mud_rolling_factor) < 0.001
		and absf(float(mud.drag) - _bike.mud_drag) < 0.001,
		"mud grip %.2f / rolling x%.2f / drag %.2f" % [float(mud.grip), float(mud.roll), float(mud.drag)])
	_check(absf(float(grass.grip) - 1.0) < 0.001
		and absf(float(grass.roll) - 1.0) < 0.001
		and absf(float(grass.drag)) < 0.001,
		"grass keeps neutral grip 1.0 / rolling x1.0 / no drag")
	_check(_bike.road_grip > 1.0 and _bike.mud_grip < 0.8
		and _bike.road_rolling_factor < 1.0 and _bike.mud_rolling_factor > 1.5
		and _bike.mud_drag > 0.0,
		"surface tuning: road grippy/fast, mud slippery/draggy, grass in between")

	var vr := float(road.speed)
	var vg := float(grass.speed)
	var vm := float(mud.speed)
	print("[surfaces] after 2.5 s: road %.2f m/s, grass %.2f m/s, mud %.2f m/s" % [vr, vg, vm])
	_check(vr > vg + 0.25, "road is faster than grass (%.2f vs %.2f m/s)" % [vr, vg])
	_check(vg > vm + 0.5, "grass is faster than drag-heavy mud (%.2f vs %.2f m/s)" % [vg, vm])
	_check(road.telemetry_surface == "road" and mud.telemetry_surface == "mud"
		and grass.telemetry_surface == "grass",
		"get_telemetry() reports the surface type")
	_check(road.telemetry_has_fields and mud.telemetry_has_fields and grass.telemetry_has_fields,
		"get_telemetry() reports roll factor and mud drag")
	_check(_events.has("road") and _events.has("mud") and _events.has("grass"),
		"surface_changed fired for road, mud and grass (%s)" % str(_events))

	# Road overrides mud where the two path networks cross.
	var overlap_overridden := false
	var overlap_checked := false
	for iz in 81:
		for ix in 81:
			var p := Vector2(-160.0 + float(ix) * 4.0, -160.0 + float(iz) * 4.0)
			if _gen.road_distance(p.x, p.y) <= _gen.road_half_width \
					and _gen.trail_distance(p.x, p.y) <= _gen.trail_half_width:
				overlap_overridden = _gen.surface_at(p.x, p.y) == "road"
				overlap_checked = true
				break
		if overlap_checked:
			break
	_check(overlap_checked and overlap_overridden,
		"where a street crosses a mud trail the surface is road")

	# High-speed mud cornering: edge-to-edge mud (all terrain is mud) so the
	# bike stays on the real grip 0.74 + drag surface while turning at 12 m/s.
	_gen.roads_enabled = false
	_gen.trail_half_width = 5000.0
	var mud_basis := Basis(Vector3.UP, atan2(-mud_dir.x, -mud_dir.y))
	var mud_spawn := Transform3D(mud_basis, Vector3(mud_pt.x, 0.1, mud_pt.y))
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn(mud_spawn)
	await _wait(0.2)
	var mud_fwd := -_bike.global_transform.basis.z
	_bike.linear_velocity = mud_fwd * 12.0
	_bike.angular_velocity = Vector3.ZERO
	await _wait(0.05)
	var ms0 := _bike.forward_speed()
	_bike.set_inputs(0.0, 0.0, 0.0)
	await _wait(1.0)
	var mud_straight_loss := ms0 - _bike.forward_speed()

	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn(mud_spawn)
	await _wait(0.2)
	while _bike.current_gear() < 7:
		_bike.shift_gear(1)
	mud_fwd = -_bike.global_transform.basis.z
	_bike.linear_velocity = mud_fwd * 12.0
	_bike.angular_velocity = Vector3.ZERO
	await _wait(0.05)
	var mt0 := _bike.forward_speed()
	var mt_yaw0 := rad_to_deg(atan2(-mud_fwd.x, -mud_fwd.z))
	_bike.set_inputs(1.0, 0.0, 0.0)
	var mt_lat := 0.0
	var mt_lean := 0.0
	for i in 60:
		await physics_frame
		var b := _bike.global_transform.basis
		mt_lat = maxf(mt_lat, absf(_bike.linear_velocity.dot(b.x)))
		mt_lean = maxf(mt_lean, absf(float(_bike.get_telemetry().lean_deg)))
	var mt_loss := mt0 - _bike.forward_speed()
	var mt_fwd := -_bike.global_transform.basis.z
	var mt_yaw := absf(rad_to_deg(angle_difference(deg_to_rad(mt_yaw0), deg_to_rad(atan2(-mt_fwd.x, -mt_fwd.z)))))
	print("[surfaces] 12 m/s mud 1 s: straight loss %.2f, turn loss %.2f, yaw %.1f deg, side slip %.2f m/s, lean %.1f deg" % [
		mud_straight_loss, mt_loss, mt_yaw, mt_lat, mt_lean])
	_check(_bike.surface_type == "mud", "high-speed test stays on mud (%s)" % _bike.surface_type)
	_check(mt_yaw > 10.0, "bike turns on mud at 12 m/s (%.1f deg in 1 s)" % mt_yaw)
	_check(mt_lat < 0.6, "mud turn at speed does not slide out (max side slip %.2f m/s)" % mt_lat)
	_check(mt_loss - mud_straight_loss < 0.5,
		"mud turn at speed keeps its speed (loss %.2f vs straight %.2f m/s)" % [mt_loss, mud_straight_loss])
	_check(mt_lean > 10.0 and mt_lean < 30.0,
		"mud cornering lean is scaled down to the available grip (max %.1f deg < 35)" % mt_lean)
	_bike.set_inputs(0.0, 0.0, 0.0)
	_gen.trail_half_width = 2.0
	_gen.roads_enabled = true

	world.queue_free()
	_gen.queue_free()
	await _frames(3)
	_finished()


func _on_surface_changed(type: String) -> void:
	_events.append(type)


func _trail_dir(p: Vector2) -> Vector2:
	var e := 1.0
	var gx := _gen._route_at(p.x + e, p.y, _gen._main_noise) - _gen._route_at(p.x - e, p.y, _gen._main_noise)
	var gz := _gen._route_at(p.x, p.y + e, _gen._main_noise) - _gen._route_at(p.x, p.y - e, _gen._main_noise)
	var g := Vector2(gx, gz)
	if g.length_squared() < 0.0000001:
		return Vector2.ZERO
	return Vector2(-g.y, g.x).normalized()


func _line_ok(start: Vector2, dir: Vector2, length: float, want: String) -> bool:
	var d := 0.0
	while d <= length:
		var p := start + dir * d
		if _gen.surface_at(p.x, p.y) != want:
			return false
		if _gen.water_depth_at(p.x, p.y) > 0.0:
			return false
		d += 1.0
	return true


func _make_strip(pt: Vector2, dir: Vector2) -> void:
	var body := StaticBody3D.new()
	body.name = "Strip_%d_%d" % [int(pt.x), int(pt.y)]
	body.collision_layer = 1
	body.collision_mask = 0
	body.set_meta("terrain_chunk", true)
	body.set_meta("surface_type", "should_not_be_used")
	var yaw := atan2(-dir.x, -dir.y)
	body.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3(pt.x + dir.x * 25.0, -0.5, pt.y + dir.y * 25.0))
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(8.0, 1.0, 60.0)
	shape.shape = box
	body.add_child(shape)
	root.add_child(body)


func _ride(pt: Vector2, dir: Vector2) -> Dictionary:
	var yaw := atan2(-dir.x, -dir.y)
	var spawn := Transform3D(Basis(Vector3.UP, yaw), Vector3(pt.x, 0.15, pt.y))
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_to_spawn(spawn)
	await _wait(0.6)
	var settled := {
		"surface": _bike.surface_type,
		"grip": _bike.surface_grip,
		"roll": _bike.surface_roll_factor,
		"drag": _bike.surface_mud_drag,
	}
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(2.5)
	var tel := _bike.get_telemetry()
	settled["speed"] = float(tel.get("forward_speed", 0.0))
	settled["telemetry_surface"] = str(tel.get("surface", ""))
	settled["telemetry_has_fields"] = tel.has("surface_roll_factor") and tel.has("surface_mud_drag")
	_bike.set_inputs(0.0, 0.0, 1.0)
	await _wait(0.3)
	return settled


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _wait(seconds: float) -> void:
	for i in int(round(seconds * float(Engine.physics_ticks_per_second))):
		await physics_frame


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if ok:
		print("  PASS  %s" % label)
	else:
		print("  FAIL  %s" % label)
		_failed.append(label)


func _finished() -> void:
	print("")
	if _failed.is_empty():
		print("ALL %d CHECKS PASSED" % _checks)
		quit(0)
	else:
		print("%d of %d CHECKS FAILED:" % [_failed.size(), _checks])
		for f in _failed:
			print("  - %s" % f)
		quit(1)
