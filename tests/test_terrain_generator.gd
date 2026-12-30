extends SceneTree
## Headless check for the endless chunked TerrainGenerator (streaming, stitching,
## background-thread collision building, despawn, teleport, determinism).
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_terrain_generator.gd
## Exits with code 0 when every check passes, 1 otherwise.

const GEN_SCRIPT := "res://scripts/world/TerrainGenerator.gd"
const SEED := 424242

var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var cam := Camera3D.new()
	cam.name = "StreamCam"
	root.add_child(cam)
	await _frames(1)
	cam.current = true
	cam.position = Vector3(0.0, 0.05, 0.0)

	var gen: TerrainGenerator = (load(GEN_SCRIPT) as GDScript).new()
	gen.terrain_seed = SEED
	root.add_child(gen)

	# The chunk under the spawn point exists straight away (built synchronously).
	_check(gen.chunk_count() == 1 and gen.is_chunk_loaded(Vector2i(0, 0)),
		"spawn chunk is built synchronously in _ready (count %d)" % gen.chunk_count())
	_check(gen.active_seed == SEED, "fixed seed is used (%d)" % gen.active_seed)
	_check(gen.chunk_resolution == 25 and is_equal_approx(gen.chunk_size, 96.0),
		"chunk defaults are 96 m / 25x25 vertices (150%% of the old world)")

	# Streaming fills the 5x5 grid around the target.
	var filled: bool = await _wait_until(func() -> bool: return gen.chunk_count() == 25, 1800)
	_check(filled, "streams a 5x5 chunk grid around the target (%d loaded)" % gen.chunk_count())
	var grid_ok := true
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			if not gen.is_chunk_loaded(Vector2i(dx, dz)):
				grid_ok = false
	_check(grid_ok, "all chunks within load_radius 2 are loaded")
	_check(gen.chunks_built_on_worker() == 24,
		"remaining 24 chunks (incl. collision shapes) came from the worker thread (%d)" % gen.chunks_built_on_worker())
	_check(gen.chunk_count() - gen.chunks_built_on_worker() == 1,
		"only the spawn chunk was built on the main thread")

	_test_chunk_structure(gen)
	_test_edges(gen)
	_test_heights_and_pad(gen)
	await _test_trails(gen)
	_test_roads(gen)
	await _test_collision(gen)
	await _test_streaming_and_despawn(gen, cam)
	await _test_determinism(gen, cam)
	await _test_follow_target(cam)

	gen.queue_free()
	cam.queue_free()
	await _frames(3)
	_finished()


func _test_chunk_structure(gen: TerrainGenerator) -> void:
	var body := gen.get_chunk(Vector2i(0, 0))
	_check(body != null and body.position.is_equal_approx(Vector3.ZERO),
		"chunk body sits at its world origin")
	if body == null:
		return
	var mesh_inst := body.get_node("Mesh") as MeshInstance3D
	var collider := body.get_node("Collision") as CollisionShape3D
	_check(mesh_inst != null and collider != null, "chunk has Mesh and Collision children")
	var mesh := mesh_inst.mesh as ArrayMesh
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	_check(verts.size() == 625, "chunk mesh has 25x25 = 625 vertices (%d)" % verts.size())
	_check(normals.size() == 625, "chunk mesh has one normal per vertex (%d)" % normals.size())
	_check(indices.size() == 3456, "chunk mesh has 24x24x2 = 1152 triangles (%d indices)" % indices.size())
	_check(is_equal_approx(verts[24].x, 96.0) and is_equal_approx(verts[24 * 25].z, 96.0),
		"chunk spans exactly 96 m (last vertex at %.4f, %.4f)" % [verts[24].x, verts[24 * 25].z])
	var shape := collider.shape as ConcavePolygonShape3D
	_check(shape != null and shape.get_faces().size() == 3456,
		"ConcavePolygonShape3D has the same 1152 triangles (%s faces)" % str(shape.get_faces().size() if shape != null else -1))
	var custom0: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	_check(custom0.size() == 625 * 4, "chunk mesh carries the road field in CUSTOM0 RGBA float (%d floats)" % custom0.size())
	_check(body.collision_layer == 1 and body.collision_mask == 0, "chunk body is on collision layer 1")
	var mat := mesh.surface_get_material(0) as ShaderMaterial
	_check(mat != null and mat.shader != null
		and mat.shader.resource_path == "res://assets/world/terrain.gdshader",
		"chunk uses the terrain spatial shader")


func _test_edges(gen: TerrainGenerator) -> void:
	var b00 := gen.get_chunk(Vector2i(0, 0))
	var b10 := gen.get_chunk(Vector2i(1, 0))
	var b01 := gen.get_chunk(Vector2i(0, 1))
	var b11 := gen.get_chunk(Vector2i(1, 1))
	if b00 == null or b10 == null or b01 == null or b11 == null:
		_check(false, "neighbouring chunks exist for the edge test")
		return
	var v00 := _verts(b00)
	var n00 := _normals(b00)
	var v10 := _verts(b10)
	var n10 := _normals(b10)
	var v01 := _verts(b01)
	var n01 := _normals(b01)
	var v11 := _verts(b11)
	var res := 25

	# Shared X edge: last column of chunk (0,0) vs first column of chunk (1,0).
	var gap_x := 0.0
	var norm_x := 0.0
	for iz in res:
		var a := b00.position + v00[iz * res + res - 1]
		var b := b10.position + v10[iz * res]
		gap_x = maxf(gap_x, a.distance_to(b))
		norm_x = maxf(norm_x, n00[iz * res + res - 1].distance_to(n10[iz * res]))
	# Shared Z edge: last row of chunk (0,0) vs first row of chunk (0,1).
	var gap_z := 0.0
	var norm_z := 0.0
	for ix in res:
		var a := b00.position + v00[(res - 1) * res + ix]
		var b := b01.position + v01[ix]
		gap_z = maxf(gap_z, a.distance_to(b))
		norm_z = maxf(norm_z, n00[(res - 1) * res + ix].distance_to(n01[ix]))
	_check(gap_x < 0.0001, "X edge vertices/heights match across chunks (max gap %.6f m)" % gap_x)
	_check(gap_z < 0.0001, "Z edge vertices/heights match across chunks (max gap %.6f m)" % gap_z)
	_check(norm_x < 0.0001 and norm_z < 0.0001,
		"edge normals match across chunks (max diff %.6f / %.6f)" % [norm_x, norm_z])

	# Diagonal corner shared by four chunks.
	var c00 := b00.position + v00[(res - 1) * res + res - 1]
	var c10 := b10.position + v10[(res - 1) * res]
	var c01 := b01.position + v01[res - 1]
	var c11 := b11.position + v11[0]
	var corner_gap := maxf(maxf(c00.distance_to(c10), c00.distance_to(c01)), c00.distance_to(c11))
	_check(corner_gap < 0.0001, "chunk corners meet exactly (max gap %.6f m)" % corner_gap)


func _test_heights_and_pad(gen: TerrainGenerator) -> void:
	# Mesh vertices sample the same height function.
	var body := gen.get_chunk(Vector2i(0, 0))
	var verts := _verts(body)
	var mesh_match := true
	for idx in [0, 10, 24, 25 * 5 + 3, 624]:
		var world := body.position + verts[idx]
		if absf(world.y - gen.height_at(world.x, world.z)) > 0.0001:
			mesh_match = false
	_check(mesh_match, "mesh vertex heights equal height_at(world x, z)")

	# Flat spawn pad around the origin.
	var pad_ok := true
	for z in range(-8, 9):
		for x in range(-8, 9):
			if Vector2(x, z).length() <= gen.flat_radius:
				if absf(gen.height_at(float(x), float(z))) > 0.0001:
					pad_ok = false
	_check(pad_ok, "spawn pad is flat at y = 0 inside radius %.1f m" % gen.flat_radius)

	# Range, relief, normals.
	var lo := INF
	var hi := -INF
	var range_ok := true
	var normals_ok := true
	for i in 400:
		var x := -300.0 + fmod(float(i) * 23.37, 600.0)
		var z := -300.0 + fmod(float(i) * 67.19, 600.0)
		var h := gen.height_at(x, z)
		lo = minf(lo, h)
		hi = maxf(hi, h)
		if h < gen.min_height - 0.001 or h > gen.max_height + 0.001:
			range_ok = false
		var n := gen.normal_at(x, z)
		if absf(n.length() - 1.0) > 0.001 or n.y <= 0.0:
			normals_ok = false
	print("  height range sampled: %.2f .. %.2f m" % [lo, hi])
	_check(range_ok, "sampled heights stay inside [%.1f, %.1f] m" % [gen.min_height, gen.max_height])
	_check(hi - lo > 2.5, "terrain has gentle real relief (%.1f m between low and high samples)" % (hi - lo))
	_check(normals_ok, "normals are unit length and face up")


func _test_trails(gen: TerrainGenerator) -> void:
	_check(gen.trails_enabled, "procedural trails are enabled by default")
	var body := gen.get_chunk(Vector2i(0, 0))
	var mat := ((body.get_node("Mesh") as MeshInstance3D).mesh as ArrayMesh).surface_get_material(0) as ShaderMaterial
	var mat_w: float = float(mat.get_shader_parameter("trail_half_width"))
	_check(is_equal_approx(mat_w, gen.trail_half_width) and mat_w > 0.5,
		"shader gets the trail half width (%.2f m)" % mat_w)

	# Same seed with trails disabled = raw hills to compare against.
	var base: TerrainGenerator = (load(GEN_SCRIPT) as GDScript).new()
	base.terrain_seed = SEED
	base.trails_enabled = false
	base.streams_enabled = false
	base.load_radius = 0
	base.unload_radius = 0
	root.add_child(base)
	await _frames(1)
	_check(base.trail_distance(12.0, -7.0) == INF, "trails_enabled = false reports no trail distance")
	var base_body := base.get_chunk(Vector2i(0, 0))
	var base_mat := ((base_body.get_node("Mesh") as MeshInstance3D).mesh as ArrayMesh).surface_get_material(0) as ShaderMaterial
	_check(is_equal_approx(float(base_mat.get_shader_parameter("trail_half_width")), 0.0),
		"trails_enabled = false switches the shader dirt ribbon off")

	# Sample a region around the origin for trail points.
	var span := 132.0
	var step := 4.0
	var n := int(span * 2.0 / step) + 1
	var all_base: Array[float] = []
	var trail_pts: Array[Vector2] = []
	for iz in n:
		var z := -span + float(iz) * step
		for ix in n:
			var x := -span + float(ix) * step
			all_base.append(base.height_at(x, z))
			if gen.trail_distance(x, z) < 0.9:
				trail_pts.append(Vector2(x, z))
	all_base.sort()
	var count := trail_pts.size()
	var coverage := 100.0 * float(count) / float(all_base.size())
	_check(count >= 60, "a trail network exists around the origin (%d samples, %.1f%% of area)" % [count, coverage])
	_check(coverage > 1.5 and coverage < 15.0,
		"trail coverage is a single-track network, not a blanket (%.1f%% of area)" % coverage)

	var mean_base := 0.0
	for h in all_base:
		mean_base += h
	mean_base /= float(all_base.size())
	var p75 := all_base[int(all_base.size() * 0.75)]
	var trail_base_sum := 0.0
	var above_p75 := 0
	var lowered := 0
	var carve_pts := 0
	var slopes: Array[float] = []
	for p in trail_pts:
		var hb := base.height_at(p.x, p.y)
		var hc := gen.height_at(p.x, p.y)
		trail_base_sum += hb
		if hb > p75:
			above_p75 += 1
		# Where a street road runs over the trail the road grade wins, so
		# only judge the mud carve away from road shoulders.
		if gen.road_distance(p.x, p.y) > gen.road_shoulder:
			carve_pts += 1
			if hc < hb - 0.2:
				lowered += 1
		var nn := gen.normal_at(p.x, p.y)
		slopes.append(sqrt(maxf(0.0, 1.0 - nn.y * nn.y)) / maxf(nn.y, 0.001))
	slopes.sort()
	var trail_base_mean := trail_base_sum / float(count)
	var p90s := slopes[int((count - 1) * 0.9)]
	var maxs := slopes[count - 1]
	print("  trails: base mean %.2f m at trails vs %.2f m overall, >p75 %.0f%%, lowered %.0f%% (%d away from roads), slope p90 %.0f deg max %.0f deg" % [
		trail_base_mean, mean_base, 100.0 * float(above_p75) / float(count),
		100.0 * float(lowered) / float(maxi(carve_pts, 1)), carve_pts,
		rad_to_deg(atan(p90s)), rad_to_deg(atan(maxs))])
	_check(trail_base_mean < mean_base - 0.3,
		"trails follow valleys and lowlands (raw ground mean %.2f m at trails vs %.2f m overall)" % [trail_base_mean, mean_base])
	_check(float(above_p75) / float(count) < 0.25,
		"the network mostly stays off high ridges (%.0f%% above the 75th height percentile)" % (100.0 * float(above_p75) / float(count)))
	_check(carve_pts > 40 and lowered >= int(carve_pts * 0.9),
		"trails are carved below the surrounding ground (%.0f%% of %d lowered)" % [100.0 * float(lowered) / float(maxi(carve_pts, 1)), carve_pts])
	_check(p90s < 0.95 and maxs < 1.6,
		"trails stay rideable with no cliff faces (slope p90 %.0f deg, max %.0f deg)" % [
			rad_to_deg(atan(p90s)), rad_to_deg(atan(maxs))])

	# Trail UVs stored for the shader match the route field and its gradient.
	var arrays := ((body.get_node("Mesh") as MeshInstance3D).mesh as ArrayMesh).surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var uv_ok := uvs.size() == 625
	var e := gen._cell_size()
	for idx in [0, 37, 90, 138, 624]:
		var wp := body.position + verts[idx]
		var f := gen._route_at(wp.x, wp.z, gen._main_noise)
		var gx := (gen._route_at(wp.x + e, wp.z, gen._main_noise) - gen._route_at(wp.x - e, wp.z, gen._main_noise)) / (2.0 * e)
		var gz := (gen._route_at(wp.x, wp.z + e, gen._main_noise) - gen._route_at(wp.x, wp.z - e, gen._main_noise)) / (2.0 * e)
		if absf(uvs[idx].x - f) > 0.002 or absf(uvs[idx].y - sqrt(gx * gx + gz * gz)) > 0.01:
			uv_ok = false
	_check(uv_ok, "vertex UVs carry the trail field and gradient for the shader ribbon")
	base.queue_free()
	await _frames(2)


func _test_roads(gen: TerrainGenerator) -> void:
	_check(gen.roads_enabled, "procedural street roads are enabled by default")
	var body := gen.get_chunk(Vector2i(0, 0))
	var mat := ((body.get_node("Mesh") as MeshInstance3D).mesh as ArrayMesh).surface_get_material(0) as ShaderMaterial
	var rw: float = float(mat.get_shader_parameter("road_half_width"))
	_check(is_equal_approx(rw, gen.road_half_width) and rw > 2.0,
		"shader gets the road half width (%.2f m)" % rw)
	_check(mat.get_shader_parameter("road_color") != null
		and mat.get_shader_parameter("road_line_color") != null
		and mat.get_shader_parameter("mud_color") != null,
		"shader gets road, worn-line and mud colors")
	_check(gen.road_distance(0.0, 0.0) <= 0.5,
		"a street passes right by spawn (road distance %.2f m)" % gen.road_distance(0.0, 0.0))
	_check(gen.surface_at(0.0, 0.0) == "road", "spawn pad surface is the street road")

	# CUSTOM0 carries the road route field and gradient for the shader ribbon.
	var arrays := ((body.get_node("Mesh") as MeshInstance3D).mesh as ArrayMesh).surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var custom0: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	var custom_ok := custom0.size() == 625 * 4
	var e := gen._cell_size()
	for idx in [0, 37, 90, 138, 624]:
		var wp := body.position + verts[idx]
		var f := gen._road_at(wp.x, wp.z, gen._main_noise, gen._road_anchor)
		var gx := (gen._road_at(wp.x + e, wp.z, gen._main_noise, gen._road_anchor) - gen._road_at(wp.x - e, wp.z, gen._main_noise, gen._road_anchor)) / (2.0 * e)
		var gz := (gen._road_at(wp.x, wp.z + e, gen._main_noise, gen._road_anchor) - gen._road_at(wp.x, wp.z - e, gen._main_noise, gen._road_anchor)) / (2.0 * e)
		if absf(custom0[idx * 4] - f) > 0.002 or absf(custom0[idx * 4 + 1] - sqrt(gx * gx + gz * gz)) > 0.01:
			custom_ok = false
	_check(custom_ok, "mesh CUSTOM0 carries the road field and gradient for the shader ribbon")

	# Scan a region for road coverage, rideable grade, dry stream crossings
	# and a mud/grass sample away from roads.
	const SPAN := 160.0
	const STEP := 5.0
	var total := 0
	var road_pts := 0
	var mud_pt := Vector2.ZERO
	var grass_pt := Vector2.ZERO
	var crossing := Vector2.ZERO
	var slopes: Array[float] = []
	for iz in int(SPAN * 2.0 / STEP) + 1:
		var z := -SPAN + float(iz) * STEP
		for ix in int(SPAN * 2.0 / STEP) + 1:
			var x := -SPAN + float(ix) * STEP
			total += 1
			var rd := gen.road_distance(x, z)
			if rd <= gen.road_half_width:
				road_pts += 1
				var nn := gen.normal_at(x, z)
				slopes.append(sqrt(maxf(0.0, 1.0 - nn.y * nn.y)) / maxf(nn.y, 0.001))
				if crossing == Vector2.ZERO and gen.stream_distance(x, z) < gen.stream_half_width:
					crossing = Vector2(x, z)
				continue
			if mud_pt == Vector2.ZERO and rd > gen.road_shoulder \
					and gen.trail_distance(x, z) < gen.trail_half_width * 0.5:
				mud_pt = Vector2(x, z)
			if grass_pt == Vector2.ZERO and rd > gen.road_shoulder + 12.0 \
					and gen.trail_distance(x, z) > gen.trail_shoulder + 8.0:
				grass_pt = Vector2(x, z)
	slopes.sort()
	var coverage := 100.0 * float(road_pts) / float(total)
	_check(road_pts >= 30, "a street network crosses the loaded region (%d samples, %.1f%% of area)" % [road_pts, coverage])
	_check(coverage > 0.5 and coverage < 20.0, "streets are long wide routes, not a grid blanket (%.1f%% of area)" % coverage)
	if not slopes.is_empty():
		var p90s := slopes[int((slopes.size() - 1) * 0.9)]
		var maxs := slopes[slopes.size() - 1]
		print("  roads: %d samples, grade p90 %.1f deg max %.1f deg" % [
			road_pts, rad_to_deg(atan(p90s)), rad_to_deg(atan(maxs))])
		_check(p90s < 0.32 and maxs < 0.65,
			"streets are graded gently (slope p90 %.0f deg, max %.0f deg)" % [
				rad_to_deg(atan(p90s)), rad_to_deg(atan(maxs))])
	else:
		_check(false, "found road slope samples")
	_check(mud_pt != Vector2.ZERO and gen.surface_at(mud_pt.x, mud_pt.y) == "mud",
		"a trail point away from roads reports the mud surface (%s)" % str(mud_pt))
	_check(grass_pt != Vector2.ZERO and gen.surface_at(grass_pt.x, grass_pt.y) == "grass",
		"off-road, off-trail ground reports the grass surface (%s)" % str(grass_pt))
	if crossing != Vector2.ZERO:
		var h := gen.height_at(crossing.x, crossing.y)
		var wl := gen.stream_water_level_at(crossing.x, crossing.y)
		_check(gen.water_depth_at(crossing.x, crossing.y) == 0.0 and h >= wl + 0.05,
			"a street crossing a stream stays dry above the water (ground %.2f vs water %.2f)" % [h, wl])
	else:
		_check(false, "found a street crossing a stream channel in the scan")


func _test_collision(gen: TerrainGenerator) -> void:
	await _wait(0.2)
	var space := gen.get_world_3d().direct_space_state
	var samples := [
		[Vector2i(0, 0), 3, 4],
		[Vector2i(1, 0), 7, 10],
		[Vector2i(-1, -2), 2, 13],
		[Vector2i(2, 1), 13, 2],
		[Vector2i(-2, 2), 8, 8],
	]
	var hits := 0
	for s in samples:
		var body := gen.get_chunk(s[0] as Vector2i)
		if body == null:
			continue
		var verts := _verts(body)
		var wp := body.position + verts[(s[2] as int) * 25 + (s[1] as int)]
		var query := PhysicsRayQueryParameters3D.create(
			Vector3(wp.x, 80.0, wp.z), Vector3(wp.x, -80.0, wp.z), 1)
		var hit := space.intersect_ray(query)
		if not hit.is_empty() and absf((hit["position"] as Vector3).y - wp.y) < 0.03:
			hits += 1
		else:
			print("  ray miss at chunk %s vertex (%d,%d): expected y %.3f got %s" % [
				str(s[0]), s[1], s[2], wp.y, str(hit.get("position", "miss"))])
	_check(hits == samples.size(), "collision matches the mesh height at chunk vertices (%d/%d)" % [hits, samples.size()])


func _test_streaming_and_despawn(gen: TerrainGenerator, cam: Camera3D) -> void:
	# Move one chunk over: chunks within unload_radius (3) stay loaded (hysteresis).
	cam.position = Vector3(96.0, 0.05, 96.0)  # chunk (1, 1)
	var arrived := func() -> bool:
		return gen.is_chunk_loaded(Vector2i(3, 3)) and gen.is_chunk_loaded(Vector2i(3, -1)) \
			and gen.is_chunk_loaded(Vector2i(-1, 3))
	var loaded_new: bool = await _wait_until(arrived, 1800)
	_check(loaded_new, "moving one chunk loads the new chunks around it")
	_check(gen.is_chunk_loaded(Vector2i(-2, -2)),
		"old chunk at distance 3 is kept (unload hysteresis)")
	_check(gen.chunk_count() == 34, "loaded set grows to 34 chunks with hysteresis (%d)" % gen.chunk_count())

	# Move another chunk over: chunk (-2,-2) is now distance 4 -> despawned.
	cam.position = Vector3(224.0, 0.05, 224.0)  # chunk (2, 2)
	var settled := func() -> bool:
		return not gen.is_chunk_loaded(Vector2i(-2, -2)) and _all_around(gen, Vector2i(2, 2), 2)
	var settled_ok: bool = await _wait_until(settled, 1800)
	_check(settled_ok, "chunk far behind the player is despawned and new area streams in")
	var inside_ok := true
	for key in gen.loaded_chunk_keys():
		if maxi(absi(key.x - 2), absi(key.y - 2)) > gen.unload_radius:
			inside_ok = false
			print("  leaked chunk %s" % str(key))
	_check(inside_ok, "no loaded chunk is further than unload_radius from the player")
	_check(_all_around(gen, Vector2i(2, 2), 2), "all 25 chunks around the new position are loaded")

	# Long teleport: target chunk is built synchronously, old chunks are dropped.
	var before_worker := gen.chunks_built_on_worker()
	cam.position = Vector3(970.0, 0.05, -662.0)  # chunk (10, -7)
	gen._process(0.0)
	_check(gen.is_chunk_loaded(Vector2i(10, -7)),
		"teleport builds the target chunk immediately (no falling through)")
	_check(gen.chunks_built_on_worker() == before_worker,
		"teleport chunk is built synchronously on the main thread, before the worker")
	var old_gone := not gen.is_chunk_loaded(Vector2i(2, 2)) and not gen.is_chunk_loaded(Vector2i(0, 0))
	_check(old_gone, "chunks around the old position are despawned after a teleport")
	var refilled: bool = await _wait_until(func() -> bool: return gen.chunk_count() == 25, 1800)
	_check(refilled, "streams 5x5 chunks around the teleported position (%d)" % gen.chunk_count())
	var new_center_ok := true
	for key in gen.loaded_chunk_keys():
		if maxi(absi(key.x - 10), absi(key.y + 7)) > 2:
			new_center_ok = false
	_check(new_center_ok, "loaded chunks are exactly the 5x5 around chunk (10, -7)")


func _test_determinism(base: TerrainGenerator, cam: Camera3D) -> void:
	var script: GDScript = load(GEN_SCRIPT)
	var same: TerrainGenerator = script.new()
	same.terrain_seed = SEED
	same.load_radius = 0
	same.unload_radius = 0
	root.add_child(same)
	var other: TerrainGenerator = script.new()
	other.terrain_seed = SEED + 99
	other.load_radius = 0
	other.unload_radius = 0
	root.add_child(other)
	await _frames(1)

	# Move base back to origin so both sample the same chunk.
	cam.position = Vector3(0.0, 0.05, 0.0)
	await _frames(2)

	var heights_same := true
	var mesh_same := true
	var vb := _verts(base.get_chunk(Vector2i(0, 0)))
	var vs := _verts(same.get_chunk(Vector2i(0, 0)))
	for i in 625:
		if absf(vb[i].y - vs[i].y) > 0.0001:
			mesh_same = false
	for i in 100:
		var x := -150.0 + fmod(float(i) * 31.7, 300.0)
		var z := -150.0 + fmod(float(i) * 47.3, 300.0)
		if absf(base.height_at(x, z) - same.height_at(x, z)) > 0.0001:
			heights_same = false
	_check(heights_same, "same seed reproduces identical heights")
	_check(mesh_same, "same seed reproduces identical chunk vertex heights")
	var diff := 0
	for i in 100:
		var x := -150.0 + fmod(float(i) * 31.7, 300.0)
		var z := -150.0 + fmod(float(i) * 47.3, 300.0)
		if absf(base.height_at(x, z) - other.height_at(x, z)) > 0.05:
			diff += 1
	_check(diff > 20, "different seeds give different terrain (%d/100 samples differ)" % diff)
	same.queue_free()
	other.queue_free()
	await _frames(2)


func _test_follow_target(cam: Camera3D) -> void:
	var target := Node3D.new()
	target.name = "FollowTarget"
	root.add_child(target)
	target.position = Vector3(96.0 * 3.0 + 5.0, 0.0, 96.0 * -2.0 + 5.0)  # chunk (3, -2)
	var gen: TerrainGenerator = (load(GEN_SCRIPT) as GDScript).new()
	gen.terrain_seed = SEED
	gen.follow_target = target.get_path()  # absolute NodePath
	root.add_child(gen)
	_check(gen.is_chunk_loaded(Vector2i(3, -2)),
		"follow_target NodePath centres the spawn chunk on that node")
	var filled: bool = await _wait_until(func() -> bool: return gen.chunk_count() == 25, 1800)
	var centered := filled and gen.is_chunk_loaded(Vector2i(3 - 2, -2 - 2)) and gen.is_chunk_loaded(Vector2i(3 + 2, -2 + 2))
	_check(centered, "follow_target streams chunks around the given node")
	gen.queue_free()
	target.queue_free()
	await _frames(2)


func _all_around(gen: TerrainGenerator, center: Vector2i, radius: int) -> bool:
	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			if not gen.is_chunk_loaded(center + Vector2i(dx, dz)):
				return false
	return true


func _verts(body: StaticBody3D) -> PackedVector3Array:
	var mesh := (body.get_node("Mesh") as MeshInstance3D).mesh as ArrayMesh
	var arrays := mesh.surface_get_arrays(0)
	return arrays[Mesh.ARRAY_VERTEX]


func _normals(body: StaticBody3D) -> PackedVector3Array:
	var mesh := (body.get_node("Mesh") as MeshInstance3D).mesh as ArrayMesh
	var arrays := mesh.surface_get_arrays(0)
	return arrays[Mesh.ARRAY_NORMAL]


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
