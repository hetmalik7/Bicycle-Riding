extends SceneTree
## Headless check for the endless terrain world scene (scenes/world/world.tscn).
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_terrain.gd
## Exits with code 0 when every check passes, 1 otherwise.

const WORLD_SCENE := "res://scenes/world/world.tscn"

var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var world := await _test_world_scene()
	if world != null:
		await _test_spawn_on_pad(world)
		await _test_ride_on_terrain(world)
		world.queue_free()
		await _frames(3)
	_finished()


func _test_world_scene() -> Node:
	var packed: PackedScene = load(WORLD_SCENE)
	_check(packed != null, "world scene loads")
	if packed == null:
		return null
	var world: Node = packed.instantiate()
	root.add_child(world)
	var terrain := world.get_node_or_null("TerrainGenerator") as TerrainGenerator
	_check(terrain != null, "world has a TerrainGenerator node")
	if terrain == null:
		return world
	print("  world seed: %d" % terrain.active_seed)
	_check(terrain.active_seed != 0, "terrain picks a non-zero random seed (%d)" % terrain.active_seed)
	_check(terrain.is_chunk_loaded(Vector2i(0, 0)), "spawn chunk is ready on the first frame")
	await _frames(2)
	var streamed: bool = await _wait_until(func() -> bool: return terrain.chunk_count() == 25, 600)
	_check(streamed, "world streams a 5x5 chunk grid around the player (%d chunks)" % terrain.chunk_count())

	var body := terrain.get_chunk(Vector2i(0, 0))
	var mesh_inst: MeshInstance3D = body.get_node("Mesh") as MeshInstance3D
	var mat: Material = mesh_inst.mesh.surface_get_material(0)
	_check(mat is ShaderMaterial and (mat as ShaderMaterial).shader != null
		and (mat as ShaderMaterial).shader.resource_path == "res://assets/world/terrain.gdshader",
		"chunks use the grass/dirt/rock/grain spatial shader")
	_check(terrain.trails_enabled and terrain.trail_half_width > 0.5,
		"world terrain has procedural mud trails enabled (half width %.1f m)" % terrain.trail_half_width)
	var mat_w: float = float((mat as ShaderMaterial).get_shader_parameter("trail_half_width"))
	_check(is_equal_approx(mat_w, terrain.trail_half_width), "terrain shader gets the trail half width (%.2f m)" % mat_w)
	_check(terrain.roads_enabled and terrain.road_half_width > 2.0,
		"world terrain has street roads enabled (half width %.1f m)" % terrain.road_half_width)
	var road_w: float = float((mat as ShaderMaterial).get_shader_parameter("road_half_width"))
	_check(is_equal_approx(road_w, terrain.road_half_width), "terrain shader gets the road half width (%.2f m)" % road_w)
	_check(terrain.road_distance(0.0, 0.0) <= 0.5 and terrain.surface_at(0.0, 0.0) == "road",
		"a street road passes by the spawn pad (road distance %.2f m)" % terrain.road_distance(0.0, 0.0))
	var road_samples := 0
	for iz in 65:
		for ix in 65:
			var x := -160.0 + float(ix) * 5.0
			var z := -160.0 + float(iz) * 5.0
			if terrain.road_distance(x, z) <= terrain.road_half_width:
				road_samples += 1
	_check(road_samples >= 30, "a winding street network crosses the loaded chunks (%d road samples)" % road_samples)
	# A trail passes through the streamed 5x5 chunk grid around spawn.
	var trail_samples := 0
	for iz in 65:
		for ix in 65:
			var x := -160.0 + float(ix) * 5.0
			var z := -160.0 + float(iz) * 5.0
			if terrain.trail_distance(x, z) < 0.9:
				trail_samples += 1
	_check(trail_samples >= 30, "a winding trail network crosses the loaded chunks (%d trail samples)" % trail_samples)
	_check(world.get_node_or_null("WorldEnvironment") != null, "world has a WorldEnvironment")
	_check(world.get_node_or_null("Sun") is DirectionalLight3D, "world has a DirectionalLight3D sun")
	_check(world.get_node_or_null("Bike") is Bike, "world has the Bike")
	_check(world.get_node_or_null("Player") is Player, "world has the Player")
	_check(world.get_node_or_null("HUD/TouchControls") is TouchControls, "world has the touch controls")
	return world


func _test_spawn_on_pad(world: Node) -> void:
	var terrain := world.get_node("TerrainGenerator") as TerrainGenerator
	var bike := world.get_node("Bike") as Bike
	var player := world.get_node("Player") as Player

	# The flat pad around origin.
	var pad_ok := true
	for z in range(-8, 9):
		for x in range(-8, 9):
			if Vector2(x, z).length() <= terrain.flat_radius:
				if absf(terrain.height_at(float(x), float(z))) > 0.0001:
					pad_ok = false
	_check(pad_ok, "spawn pad is flat at y = 0 inside radius %.1f m" % terrain.flat_radius)

	# Heights stay inside the configured range and the normals are unit length.
	var lo := INF
	var hi := -INF
	var range_ok := true
	var normals_ok := true
	# Broader, smoother hills need a wider sample window to capture full relief.
	for i in 400:
		var x := -120.0 + fmod(float(i) * 12.37, 240.0)
		var z := -120.0 + fmod(float(i) * 37.19, 240.0)
		var h := terrain.height_at(x, z)
		lo = minf(lo, h)
		hi = maxf(hi, h)
		if h < terrain.min_height - 0.001 or h > terrain.max_height + 0.001:
			range_ok = false
		var n := terrain.normal_at(x, z)
		if absf(n.length() - 1.0) > 0.001 or n.y <= 0.0:
			normals_ok = false
	print("  height range sampled: %.2f .. %.2f m" % [lo, hi])
	_check(range_ok, "all sampled heights stay inside [%.1f, %.1f] m" % [terrain.min_height, terrain.max_height])
	_check(hi - lo > 4.0, "terrain has real relief (%.1f m between low and high samples)" % (hi - lo))
	_check(normals_ok, "terrain normals are unit length and face up")

	# Collision matches the visual mesh at chunk vertices.
	await physics_frame
	await physics_frame
	var space := terrain.get_world_3d().direct_space_state
	var rays := [
		[Vector2i(0, 0), 4, 4], [Vector2i(1, 0), 6, 9], [Vector2i(-1, 1), 11, 3],
		[Vector2i(1, 1), 2, 13], [Vector2i(-1, -1), 13, 5], [Vector2i(0, -1), 7, 2],
	]
	var mismatches := 0
	for sample in rays:
		var body := terrain.get_chunk(sample[0] as Vector2i)
		if body == null:
			mismatches += 1
			continue
		var arrays := ((body.get_node("Mesh") as MeshInstance3D).mesh as ArrayMesh).surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var wp := body.position + verts[(sample[2] as int) * 25 + (sample[1] as int)]
		var query := PhysicsRayQueryParameters3D.create(
			Vector3(wp.x, 80.0, wp.z), Vector3(wp.x, -80.0, wp.z), 1)
		query.exclude = [bike.get_rid()]
		var hit := space.intersect_ray(query)
		if hit.is_empty() or absf((hit["position"] as Vector3).y - wp.y) > 0.03:
			mismatches += 1
	_check(mismatches == 0, "terrain collision matches mesh heights %d/6 rays off" % mismatches)

	# Player and parked bike rest on the pad.
	await _wait(1.0)
	_check(absf(terrain.height_at(bike.global_position.x, bike.global_position.z)) < 0.001,
		"bike spawns on the flat pad")
	_check(bike.global_position.y > -0.06 and bike.global_position.y < 0.12,
		"bike root rests at ground height on the pad (y = %.2f m)" % bike.global_position.y)
	_check(bike.is_parked() and absf(bike.forward_speed()) < 0.05,
		"bike stays parked on the pad (speed %.2f m/s)" % bike.forward_speed())
	_check(player.is_on_floor(), "player is grounded on the pad")
	_check(absf(player.global_position.y - 0.05) < 0.08,
		"player rests at spawn height (y = %.2f m)" % player.global_position.y)
	_check(player.global_position.distance_to(Vector3(1.2, 0.05, 1.7)) < 0.2,
		"player stays near the spawn point (%s)" % str(player.global_position))


func _test_ride_on_terrain(world: Node) -> void:
	var terrain := world.get_node("TerrainGenerator") as TerrainGenerator
	var bike := world.get_node("Bike") as Bike
	var player := world.get_node("Player") as Player
	var start := bike.global_position

	player._mount()
	_check(player.is_on_bike() and bike.is_ridden(), "player can still mount the bike in the world")
	await _wait(0.3)
	_check(bike.surface_type == "road" and absf(bike.surface_grip - bike.road_grip) < 0.001,
		"bike on the spawn street reports road surface (surface %s, grip %.2f)" % [bike.surface_type, bike.surface_grip])
	Input.action_press("accelerate")
	await _wait(2.0)
	Input.action_release("accelerate")
	var moved := bike.global_position - start
	_check(Vector2(moved.x, moved.z).length() > 3.0,
		"bike rides on terrain collision (moved %.1f m)" % Vector2(moved.x, moved.z).length())
	await _wait(1.0)
	_check(bike.global_position.y > -3.0, "bike stays on the terrain surface (y = %.2f m)" % bike.global_position.y)
	# Streaming follows the active rider camera, so ground stays loaded while riding.
	var cam := root.get_viewport().get_camera_3d()
	var cam_chunk := terrain.chunk_coords_at(cam.global_position)
	_check(terrain.is_chunk_loaded(cam_chunk), "chunk under the rider camera is loaded (%s)" % str(cam_chunk))


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _wait(seconds: float) -> void:
	for i in int(round(seconds * float(Engine.physics_ticks_per_second))):
		await physics_frame


func _wait_until(cond: Callable, max_frames: int) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await process_frame
	return cond.call()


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
