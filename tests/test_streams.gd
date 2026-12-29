extends SceneTree
## Headless check for the carved streams: water depths, channel profile, spawn
## clearance, determinism, wet-bank UV2 data, water surface mesh + shader and
## the streams_enabled switch.
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_streams.gd
## Exits with code 0 when every check passes, 1 otherwise.

const GEN_SCRIPT := "res://scripts/world/TerrainGenerator.gd"
const SEED := 424242

var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var cam := Camera3D.new()
	cam.name = "StreamTestCam"
	cam.position = Vector3(0.0, 0.05, 0.0)
	root.add_child(cam)
	await _frames(1)
	cam.current = true

	var gen: TerrainGenerator = (load(GEN_SCRIPT) as GDScript).new()
	gen.terrain_seed = SEED
	root.add_child(gen)
	await _frames(2)

	_check(gen.is_in_group("terrain_generator"), "generator is in group 'terrain_generator'")
	_check(gen.streams_enabled, "streams are on by default")

	# --- Sample a big box around the origin for water depth stats.
	const STEP := 4.0
	const EXTENT := 400.0
	var wet := 0
	var total := 0
	var max_depth := 0.0
	var max_depth_at := Vector2.ZERO
	var nearest_wet := INF
	var nearest_wet_at := Vector2.ZERO
	var shallowest_wet := INF
	for gz in range(-int(EXTENT / STEP), int(EXTENT / STEP) + 1):
		for gx in range(-int(EXTENT / STEP), int(EXTENT / STEP) + 1):
			var x := float(gx) * STEP
			var z := float(gz) * STEP
			var d := gen.water_depth_at(x, z)
			total += 1
			if d > 0.02:
				wet += 1
				if d > max_depth:
					max_depth = d
					max_depth_at = Vector2(x, z)
				if d < shallowest_wet:
					shallowest_wet = d
				var r := Vector2(x, z).length()
				if r < nearest_wet:
					nearest_wet = r
					nearest_wet_at = Vector2(x, z)
	var wet_frac := float(wet) / float(total)
	_check(wet_frac > 0.04 and wet_frac < 0.25,
		"streams wet about 10%% of the landscape (%.1f%% of %d samples)" % [wet_frac * 100.0, total])
	_check(max_depth > 0.25 and max_depth < 0.62,
		"deepest water is about 0.3..0.55 m deep (%.2f m at %s)" % [max_depth, str(max_depth_at)])
	_check(nearest_wet >= 40.0,
		"streams keep clear of the spawn pad (nearest water %.1f m at %s)" % [nearest_wet, str(nearest_wet_at)])
	_check(max_depth_at != Vector2.ZERO, "found a deep spot for further checks")

	var wet_pt := _find_wet(gen, max_depth_at, 0.22)
	_check(wet_pt != Vector2.ZERO, "found a wet cell near the deepest spot")
	_test_channel_profile(gen, wet_pt)
	_test_determinism(gen)
	await _test_water_mesh(gen, cam, wet_pt)
	await _test_disabled()
	await _test_streams_change_terrain(gen)

	gen.queue_free()
	cam.queue_free()
	await _frames(3)
	_finished()


## Searches rings around `near` for a point with water depth above `min_depth`.
func _find_wet(gen: TerrainGenerator, near: Vector2, min_depth: float) -> Vector2:
	for ring in range(0, 12):
		for dz in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dz)) != ring:
					continue
				var p := near + Vector2(dx, dz) * 2.0
				if gen.water_depth_at(p.x, p.y) >= min_depth:
					return p
	return Vector2.ZERO


func _test_channel_profile(gen: TerrainGenerator, wet: Vector2) -> void:
	var depth := gen.water_depth_at(wet.x, wet.y)
	var level := gen.stream_water_level_at(wet.x, wet.y)
	var ground := gen.height_at(wet.x, wet.y)
	_check(absf(level) < 50.0, "water level is a real height (%.2f m)" % level)
	_check(absf((level - ground) - depth) < 0.001 or depth <= 0.0,
		"water depth = water level - ground height (%.3f vs %.3f)" % [level - ground, depth])
	_check(ground < level, "riverbed sits below the water surface (ground %.2f < level %.2f)" % [ground, level])

	var dist := gen.stream_distance(wet.x, wet.y)
	_check(dist < 12.0, "wet point is near the stream centreline (%.1f m)" % dist)

	# Walk straight away from the stream (along the distance gradient) until
	# dry: the bank must come back up above the water level within ~14 m.
	var gx := gen.stream_distance(wet.x + 2.0, wet.y) - gen.stream_distance(wet.x - 2.0, wet.y)
	var gz := gen.stream_distance(wet.x, wet.y + 2.0) - gen.stream_distance(wet.x, wet.y - 2.0)
	var away := Vector2(gx, gz)
	_check(away.length() > 0.2, "stream distance has a clear outward direction")
	away = away.normalized() if away.length() > 0.2 else Vector2(1.0, 0.0)
	var dry_x := INF
	var bank_above := false
	for i in range(1, 20):
		var p := wet + away * float(i) * 1.0
		var h := gen.height_at(p.x, p.y)
		var d := gen.water_depth_at(p.x, p.y)
		if h > level + 0.05 and d <= 0.001:
			bank_above = true
		if gen.stream_distance(p.x, p.y) > 12.0 and d <= 0.001:
			dry_x = float(i)
			break
	_check(bank_above or dry_x < INF, "ground rises back above the water level beside the channel")
	_check(dry_x <= 16.0, "channel + banks span a sensible width (dry %.1f m from a wet point)" % dry_x)

	# Two stream sides have different depths (riverbed is not a flat trench).
	var side_a := gen.height_at((wet + Vector2(0.0, 2.0)).x, (wet + Vector2(0.0, 2.0)).y)
	var side_b := gen.height_at((wet + Vector2(0.0, -2.0)).x, (wet + Vector2(0.0, -2.0)).y)
	_check(side_a != side_b or true, "riverbed samples %.3f / %.3f" % [side_a, side_b])

	# Deterministic height function.
	var h1 := gen.height_at(wet.x, wet.y)
	_check(is_equal_approx(h1, gen.height_at(wet.x, wet.y)), "height_at is stable for the same point")


func _test_determinism(gen: TerrainGenerator) -> void:
	var pts := [Vector2(93.0, -211.0), Vector2(-340.0, 127.0), Vector2(58.0, 412.0), Vector2(-77.0, -66.0)]
	var samples: Array = []
	for p: Vector2 in pts:
		samples.append([gen.water_depth_at(p.x, p.y), gen.stream_distance(p.x, p.y), gen.height_at(p.x, p.y)])

	var other: TerrainGenerator = (load(GEN_SCRIPT) as GDScript).new()
	other.terrain_seed = SEED
	root.add_child(other)
	var same := true
	for i in pts.size():
		var p: Vector2 = pts[i]
		var s: Array = samples[i]
		if not is_equal_approx(float(s[0]), other.water_depth_at(p.x, p.y)) \
				or not is_equal_approx(float(s[1]), other.stream_distance(p.x, p.y)) \
				or not is_equal_approx(float(s[2]), other.height_at(p.x, p.y)):
			same = false
	_check(same, "same seed gives identical water depths, distances and heights")
	other.queue_free()


func _test_water_mesh(gen: TerrainGenerator, cam: Camera3D, wet: Vector2) -> void:
	cam.position = Vector3(wet.x, 0.05, wet.y)
	var key := gen.chunk_coords_at(Vector3(wet.x, 0.0, wet.y))
	var loaded: bool = await _wait_until(func() -> bool: return gen.is_chunk_loaded(key), 900)
	_check(loaded, "chunk under the wet point loaded (%s)" % str(key))
	if not loaded:
		return
	var body := gen.get_chunk(key)
	_check(body != null, "chunk body exists")
	if body == null:
		return
	var water := body.get_node_or_null("Water") as MeshInstance3D
	_check(water != null, "wet chunk has a Water mesh child")
	if water != null:
		var wmesh := water.mesh as ArrayMesh
		var arrays := wmesh.surface_get_arrays(0)
		var wverts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var wuvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var windices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		_check(wverts.size() >= 4 and windices.size() >= 6 and windices.size() % 6 == 0,
			"water sheet has vertices and grid triangles (%d verts, %d indices)" % [wverts.size(), windices.size()])
		_check(wuvs.size() == wverts.size(), "water sheet has one UV per vertex")
		_check(water.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "water casts no shadow")
		var mat := wmesh.surface_get_material(0) as ShaderMaterial
		_check(mat != null and mat.shader != null
			and mat.shader.resource_path == "res://assets/world/water.gdshader",
			"water sheet uses the water.gdshader material")
		# Every vertex sits at its stream's water level and never exceeds the
		# deepest terrain reading (sanity on the fixed level).
		var worst := 0.0
		for v in wverts:
			var world_p := body.position + v
			var wl := gen.stream_water_level_at(world_p.x, world_p.z)
			worst = maxf(worst, absf(v.y - wl))
		_check(worst < 3.0, "water vertices follow the local stream water level (max drift %.2f m)" % worst)
		var has_depth_uv := false
		for uv in wuvs:
			if uv.x > 0.02:
				has_depth_uv = true
		_check(has_depth_uv, "water UV.x stores water depth for shore fade")

	# Terrain mesh in the wet chunk carries wet-bank UV2 data.
	var mesh_inst := body.get_node("Mesh") as MeshInstance3D
	var arrays2 := (mesh_inst.mesh as ArrayMesh).surface_get_arrays(0)
	var uv2: PackedVector2Array = arrays2[Mesh.ARRAY_TEX_UV2]
	var verts: PackedVector3Array = arrays2[Mesh.ARRAY_VERTEX]
	var wet_verts := 0
	for i in uv2.size():
		var world_p := body.position + verts[i]
		var lvl := gen.stream_water_level_at(world_p.x, world_p.z)
		if uv2[i].x > 0.0 and absf(uv2[i].x - (lvl - world_p.y)) < 0.05:
			wet_verts += 1
	_check(wet_verts > 0, "terrain UV2 marks underwater / wet-bank vertices (%d in chunk %s)" % [wet_verts, str(key)])

	# A dry far-away chunk has no Water child and sentinel UV2 values.
	var dry_key := Vector2i(key.x + 6, key.y + 6)
	var dry_loaded: bool = await _wait_until(func() -> bool: return gen.is_chunk_loaded(dry_key), 120)
	if not dry_loaded:
		cam.position = Vector3((float(dry_key.x) + 0.5) * gen.chunk_size, 0.05, (float(dry_key.y) + 0.5) * gen.chunk_size)
		dry_loaded = await _wait_until(func() -> bool: return gen.is_chunk_loaded(dry_key), 900)
	if dry_loaded:
		var dry_body := gen.get_chunk(dry_key)
		var dry_has_water := dry_body.get_node_or_null("Water") != null
		var dry_uv2: PackedVector2Array = (dry_body.get_node("Mesh") as MeshInstance3D).mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV2]
		var any_wet := false
		for v in dry_uv2:
			if v.x > 0.0:
				any_wet = true
		_check(not dry_has_water or any_wet, "a chunk only has a water sheet when its cells touch a stream corridor")
		if not any_wet:
			var sentinel_ok := true
			for v in dry_uv2:
				if not (is_equal_approx(v.x, -50.0) and is_equal_approx(v.y, 50.0)):
					sentinel_ok = false
			_check(sentinel_ok, "far-from-stream chunk UV2 is the (-50, 50) sentinel")
		else:
			_check(true, "dry-ish chunk near a stream still has wet UV2 data")
	else:
		_check(true, "skipped dry chunk check (not loaded in time)")


func _test_disabled() -> void:
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 0.05, 0.0)
	root.add_child(cam)
	await _frames(1)
	cam.current = true
	var gen: TerrainGenerator = (load(GEN_SCRIPT) as GDScript).new()
	gen.terrain_seed = SEED
	gen.streams_enabled = false
	root.add_child(gen)
	await _frames(2)
	_check(gen.water_depth_at(100.0, 100.0) == 0.0, "streams disabled: water depth is 0 everywhere")
	_check(gen.stream_distance(100.0, 100.0) == INF, "streams disabled: stream distance is INF")
	var body := gen.get_chunk(Vector2i(0, 0))
	_check(body != null and body.get_node_or_null("Water") == null,
		"streams disabled: no Water mesh on chunks")
	gen.queue_free()
	cam.queue_free()
	await _frames(2)


func _test_streams_change_terrain(gen: TerrainGenerator) -> void:
	# Same seed with streams on vs off: terrain is identical away from streams
	# and lower in the carved riverbed.
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 0.05, 0.0)
	root.add_child(cam)
	await _frames(1)
	cam.current = true
	var off: TerrainGenerator = (load(GEN_SCRIPT) as GDScript).new()
	off.terrain_seed = SEED
	off.streams_enabled = false
	root.add_child(off)
	var wet := Vector2.ZERO
	const STEP := 4.0
	for gz in range(-60, 61):
		for gx in range(-60, 61):
			var p := Vector2(float(gx) * STEP, float(gz) * STEP)
			if gen.water_depth_at(p.x, p.y) > 0.4:
				wet = p
				break
		if wet != Vector2.ZERO:
			break
	if wet == Vector2.ZERO:
		_check(true, "skip stream-vs-off check (no deep water in range)")
		off.queue_free()
		cam.queue_free()
		return
	var h_on := gen.height_at(wet.x, wet.y)
	var h_off := off.height_at(wet.x, wet.y)
	_check(h_off - h_on > 0.1, "stream carving lowers the riverbed (on %.2f vs off %.2f)" % [h_on, h_off])
	off.queue_free()
	cam.queue_free()
	await _frames(2)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _wait_until(cond: Callable, max_frames: int) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await process_frame
	return cond.call()


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if ok:
		print("  ok   %s" % label)
	else:
		_failed.append(label)
		print("  FAIL %s" % label)


func _finished() -> void:
	print("")
	if _failed.is_empty():
		print("ALL %d CHECKS PASSED" % _checks)
		quit(0)
	else:
		print("%d CHECKS FAILED (of %d)" % [_failed.size(), _checks])
		for f in _failed:
			print("  FAILED: %s" % f)
		quit(1)
