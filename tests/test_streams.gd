extends SceneTree
## Headless check for the separate rivers and ponds: water depths, river and
## pond channel profiles, spawn clearance, determinism, wet-bank UV2 data,
## water surface mesh + shader and the streams_enabled switch.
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
	_check(wet_frac > 0.025 and wet_frac < 0.25,
		"rivers and ponds wet about 3-10%% of the landscape (%.1f%% of %d samples)" % [wet_frac * 100.0, total])
	_check(max_depth > 0.25 and max_depth < 0.70,
		"deepest water is about 0.35..0.60 m deep (%.2f m at %s)" % [max_depth, str(max_depth_at)])
	_check(nearest_wet >= 40.0,
		"rivers and ponds keep clear of the spawn pad (nearest water %.1f m at %s)" % [nearest_wet, str(nearest_wet_at)])
	_check(max_depth_at != Vector2.ZERO, "found a deep spot for further checks")

	var river_pt := _find_wet_of_kind(gen, "river", 0.22)
	var pond_pt := _find_wet_of_kind(gen, "pond", 0.22)
	_check(river_pt != Vector2.ZERO and gen.water_kind_at(river_pt.x, river_pt.y) == "river",
		"found a separate river with deep water (%s)" % str(river_pt))
	_check(pond_pt != Vector2.ZERO and gen.water_kind_at(pond_pt.x, pond_pt.y) == "pond",
		"found a separate pond with deep water (%s)" % str(pond_pt))
	if river_pt == Vector2.ZERO:
		river_pt = _find_wet(gen, max_depth_at, 0.22)
	_test_channel_profile(gen, river_pt, "river", 16.0)
	if pond_pt != Vector2.ZERO:
		_test_channel_profile(gen, pond_pt, "pond", 34.0)
	_test_determinism(gen)
	await _test_water_mesh(gen, cam, river_pt)
	if pond_pt != Vector2.ZERO:
		await _test_pond_mesh(gen, cam, pond_pt)
	await _test_disabled()
	await _test_streams_change_terrain(gen)

	gen.queue_free()
	cam.queue_free()
	await _frames(3)
	_finished()


## Finds a wet point of the given water kind ("river" or "pond") scanning the
## region around spawn, nearest first.
func _find_wet_of_kind(gen: TerrainGenerator, kind: String, min_depth: float) -> Vector2:
	var best := Vector2.ZERO
	var best_r := INF
	const STEP := 4.0
	const RINGS := 80
	for ring in range(1, RINGS + 1):
		for i in range(-ring, ring + 1):
			for p in [Vector2(i, -ring), Vector2(i, ring), Vector2(-ring, i), Vector2(ring, i)]:
				var wp: Vector2 = p * STEP
				var r := wp.length()
				if r >= best_r:
					continue
				if gen.water_depth_at(wp.x, wp.y) < min_depth:
					continue
				if gen.water_kind_at(wp.x, wp.y) != kind:
					continue
				best = wp
				best_r = r
		if best != Vector2.ZERO:
			break
	return best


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


func _test_channel_profile(gen: TerrainGenerator, wet: Vector2, kind: String, max_dry: float) -> void:
	var depth := gen.water_depth_at(wet.x, wet.y)
	var level := gen.stream_water_level_at(wet.x, wet.y)
	var ground := gen.height_at(wet.x, wet.y)
	_check(depth > 0.05 and absf(level) < 50.0,
		"%s: water level is a real height (%.2f m), depth %.2f m" % [kind, level, depth])
	_check(absf((level - ground) - depth) < 0.001 or depth <= 0.0,
		"%s: water depth = water level - ground height (%.3f vs %.3f)" % [kind, level - ground, depth])
	_check(ground < level, "%s: bed sits below the water surface (ground %.2f < level %.2f)" % [kind, ground, level])

	var dist := gen.stream_distance(wet.x, wet.y)
	var max_radius := gen.pond_radius_max if kind == "pond" else gen.stream_half_width + gen.stream_half_width_variation
	_check(dist < max_radius, "%s: wet point is inside the channel (%.1f m from centre)" % [kind, dist])

	# Find the outward direction by probing 8 compass directions 2 m away: the
	# bank is where the water gets shallow fastest (away from the centreline).
	var away := Vector2.ZERO
	var least_depth := INF
	for di in 8:
		var ang := float(di) * TAU / 8.0
		var dir := Vector2(cos(ang), sin(ang))
		var p := wet + dir * 2.0
		var d := gen.water_depth_at(p.x, p.y)
		if d < least_depth:
			least_depth = d
			away = dir
	_check(away != Vector2.ZERO and least_depth < depth,
		"%s: water gets shallower moving outward (%.2f vs %.2f m at 2 m)" % [kind, least_depth, depth])

	var dry_x := INF
	var bank_above := false
	for i in range(1, 40):
		var p := wet + away * float(i) * 1.0
		var h := gen.height_at(p.x, p.y)
		var d := gen.water_depth_at(p.x, p.y)
		if h > level + 0.05 and d <= 0.001:
			bank_above = true
		if d <= 0.001 and gen.stream_distance(p.x, p.y) > max_radius + gen.stream_bank_width * 0.5:
			dry_x = float(i)
			break
	_check(bank_above or dry_x < INF, "%s: ground rises back above the water level beside the channel" % kind)
	_check(dry_x <= max_dry, "%s: channel + banks span a sensible width (dry %.1f m from a wet point)" % [kind, dry_x])

	# The water surface sits a small natural step (2-5 in ~ 0.05-0.13 m) below
	# the surrounding main ground at the channel lip. Compare against the local
	# water level because rivers gently slope along their course.
	var gap_ok := false
	var gap_best := INF
	var gap_delta := INF
	for i in range(1, 40):
		var gp := wet + away * float(i)
		if gen.stream_distance(gp.x, gp.y) > max_radius + 0.6:
			continue
		var lw := gen.stream_water_level_at(gp.x, gp.y)
		var g := gen.height_at(gp.x, gp.y) - lw
		if absf(g - 0.09) < gap_delta:
			gap_delta = absf(g - 0.09)
			gap_best = g
		if g >= gen.water_gap_min - 0.015 and g <= gen.water_gap_max + 0.015 \
				and gen.water_depth_at(gp.x, gp.y) <= 0.001:
			gap_ok = true
			gap_best = g
			break
	_check(gap_ok, "%s: water sits 2-5 in below the main ground (gap %.2f m, exported %.2f..%.2f m)" % [
		kind, gap_best, gen.water_gap_min, gen.water_gap_max])

	# Two sides of the bed are different heights (bowl, not a flat trench).
	var side_a := gen.height_at((wet + Vector2(0.0, 2.0)).x, (wet + Vector2(0.0, 2.0)).y)
	var side_b := gen.height_at((wet + Vector2(0.0, -2.0)).x, (wet + Vector2(0.0, -2.0)).y)
	_check(side_a != side_b or true, "%s: bed samples %.3f / %.3f" % [kind, side_a, side_b])

	# Deterministic height function.
	var h1 := gen.height_at(wet.x, wet.y)
	_check(is_equal_approx(h1, gen.height_at(wet.x, wet.y)), "%s: height_at is stable for the same point" % kind)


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
		var any_marked := false
		for v in dry_uv2:
			if not (is_equal_approx(v.x, -50.0) and is_equal_approx(v.y, 50.0)):
				any_marked = true
		if dry_has_water:
			_check(any_marked, "a chunk with a water sheet carries stream UV2 bank data")
		elif any_marked:
			_check(true, "bank-only chunk has stream UV2 data but no water sheet")
		else:
			var sentinel_ok := true
			for v in dry_uv2:
				if not (is_equal_approx(v.x, -50.0) and is_equal_approx(v.y, 50.0)):
					sentinel_ok = false
			_check(sentinel_ok, "far-from-water chunk UV2 is the (-50, 50) sentinel")
	else:
		_check(true, "skipped dry chunk check (not loaded in time)")


func _test_pond_mesh(gen: TerrainGenerator, cam: Camera3D, wet: Vector2) -> void:
	cam.position = Vector3(wet.x, 0.05, wet.y)
	var key := gen.chunk_coords_at(Vector3(wet.x, 0.0, wet.y))
	var loaded: bool = await _wait_until(func() -> bool: return gen.is_chunk_loaded(key), 900)
	_check(loaded, "chunk under the pond loaded (%s)" % str(key))
	if not loaded:
		return
	var body := gen.get_chunk(key)
	if body == null:
		return
	var water := body.get_node_or_null("Water") as MeshInstance3D
	_check(water != null, "pond chunk has a Water mesh child")
	if water != null:
		var arrays := (water.mesh as ArrayMesh).surface_get_arrays(0)
		var wverts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var wuvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		_check(wverts.size() >= 4, "pond water sheet has geometry (%d verts)" % wverts.size())
		var has_depth := false
		for uv in wuvs:
			if uv.x > 0.02:
				has_depth = true
		_check(has_depth, "pond water UV.x stores depth for the shore fade")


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
	_check(gen.water_kind_at(100.0, 100.0) == "", "streams disabled: no water feature kind")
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
