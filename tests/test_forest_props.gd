extends SceneTree
## Headless check for the CC0 forest props (scripts/world/forest_props.gd) and
## the textured terrain shader in scenes/world/world.tscn.
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_forest_props.gd
## Exits with code 0 when every check passes, 1 otherwise.
##
## Headless Godot uses the dummy renderer, which keeps no MultiMesh buffer, so
## placement rules are verified on ForestProps.collect_placements() (the exact
## data that _build_chunk feeds into the MultiMeshes) while the MultiMesh nodes
## themselves are checked for instance counts, materials and view ranges.

const WORLD_SCENE := "res://scenes/world/world.tscn"
const SAMPLE: PackedFloat32Array = [0.0, 1.0, 0.0, 0.0, 0.0, 0.0]

var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var world: Node = (load(WORLD_SCENE) as PackedScene).instantiate()
	(world.get_node("TerrainGenerator") as TerrainGenerator).terrain_seed = 2718281
	root.add_child(world)
	await _frames(1)
	var terrain := world.get_node_or_null("TerrainGenerator") as TerrainGenerator
	var props := world.get_node_or_null("ForestProps") as ForestProps
	_check(terrain != null, "world has a TerrainGenerator node")
	_check(props != null and props.is_in_group("forest_props"), "world has a ForestProps node in the forest_props group")
	if terrain == null or props == null:
		_finished()
		return

	_test_terrain_textures(terrain)
	var streamed: bool = await _wait_until(func() -> bool:
		return terrain.chunk_count() == 25 and props.prop_chunk_count() == 25 and props.is_caught_up(), 1200)
	_check(streamed, "props follow all 25 streamed terrain chunks (%d chunks, %d prop chunks)" % [
		terrain.chunk_count(), props.prop_chunk_count()])

	var counts := _count_by_type(props)
	print("  instances: %d  pines=%d rocks=%d bushes=%d grass=%d" % [
		props.instance_count(), counts["pines"], counts["rocks"], counts["bushes"], counts["grass"]])
	_check(props.instance_count() == counts["pines"] + counts["rocks"] + counts["bushes"] + counts["grass"],
		"instance_count matches the MultiMesh instances (%d)" % props.instance_count())
	_check(counts["pines"] >= 150 and counts["pines"] <= 2600, "pine forest has a mobile-friendly count (%d pines, %.0f per chunk)" % [
		counts["pines"], float(counts["pines"]) / 25.0])
	_check(counts["rocks"] >= 20, "rocks are scattered (%d)" % counts["rocks"])
	_check(counts["bushes"] >= 60, "bushes are scattered (%d)" % counts["bushes"])
	_check(counts["grass"] >= 400, "grass tufts line the road and tree bases (%d)" % counts["grass"])

	_test_grid_sampling(terrain, props)
	_test_multimeshes_match_placements(props)
	_test_placement_rules(terrain, props)
	_test_materials_and_ranges(props)
	_test_roadside_corridor(terrain, props)
	_test_determinism_and_speed(props)
	await _test_streaming_follows_camera(terrain, props)

	world.queue_free()
	await _frames(3)
	_finished()


func _test_terrain_textures(terrain: TerrainGenerator) -> void:
	var body := terrain.get_chunk(Vector2i(0, 0))
	var mat := (body.get_node("Mesh") as MeshInstance3D).mesh.surface_get_material(0) as ShaderMaterial
	_check(mat != null and mat.shader != null and mat.shader.resource_path == "res://assets/world/terrain.gdshader",
		"terrain still uses the spatial terrain shader")
	if mat == null:
		return
	var slots: Array[String] = ["grass_tex", "dirt_tex", "rock_tex", "mud_tex", "wet_tex", "asphalt_tex"]
	var bound := 0
	for slot in slots:
		var tex := mat.get_shader_parameter(slot) as Texture2D
		if tex != null and tex.resource_path.begins_with("res://assets/cc0/polyhaven/tex/"):
			bound += 1
	_check(bound == slots.size(), "terrain shader has all 6 CC0 PolyHaven ground textures bound (%d/%d)" % [bound, slots.size()])
	var raw_amount: Variant = mat.get_shader_parameter("tex_amount")
	var amount: float = 1.0 if raw_amount == null else float(raw_amount)
	_check(amount > 0.5, "terrain shader texture blending is on (tex_amount %.2f)" % amount)


func _test_grid_sampling(terrain: TerrainGenerator, props: ForestProps) -> void:
	var max_corner_diff := 0.0
	var max_tri_diff := 0.0
	var max_ny_diff := 0.0
	var max_dist_diff := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 90210
	var buf := SAMPLE.duplicate()
	var tried := 0
	for key in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, -1), Vector2i(0, 1), Vector2i(1, 1)]:
		if not terrain.is_chunk_loaded(key):
			continue
		var origin := Vector3(float(key.x) * terrain.chunk_size, 0.0, float(key.y) * terrain.chunk_size)
		var grid: Dictionary = terrain.get_chunk_prop_grid(key)
		var heights: PackedFloat32Array = grid["heights"]
		var res: int = grid["res"]
		# Cached corner heights must equal the rendered mesh's vertex heights.
		var body := terrain.get_chunk(key)
		var mesh := (body.get_node("Mesh") as MeshInstance3D).mesh as ArrayMesh
		var mesh_arrays: Array = mesh.surface_get_arrays(0)
		var mesh_verts: PackedVector3Array = mesh_arrays[Mesh.ARRAY_VERTEX]
		var mesh_normals: PackedVector3Array = mesh_arrays[Mesh.ARRAY_NORMAL]
		var mesh_uv: PackedVector2Array = mesh_arrays[Mesh.ARRAY_TEX_UV]
		var mesh_custom: PackedFloat32Array = mesh_arrays[Mesh.ARRAY_CUSTOM0]
		for v in res * res:
			max_corner_diff = maxf(max_corner_diff, absf(heights[v] - mesh_verts[v].y))
		for i in 12:
			var lx := rng.randf_range(0.0, terrain.chunk_size)
			var lz := rng.randf_range(0.0, terrain.chunk_size)
			var sampled: bool = props.sample_local(key, lx, lz, buf)
			if tried == 0:
				_check(sampled, "placement grid samples chunk %s" % str(key))
			tried += 1
			# Independent triangle interpolation directly from the chunk mesh.
			var cell := terrain.chunk_size / float(res - 1)
			var ix := mini(int(lx / cell), res - 2)
			var iz := mini(int(lz / cell), res - 2)
			var tx := lx / cell - float(ix)
			var tz := lz / cell - float(iz)
			var h00 := mesh_verts[iz * res + ix].y
			var h10 := mesh_verts[iz * res + ix + 1].y
			var h01 := mesh_verts[(iz + 1) * res + ix].y
			var h11 := mesh_verts[(iz + 1) * res + ix + 1].y
			var tri_h: float
			if tx + tz <= 1.0:
				tri_h = h00 + (h10 - h00) * tx + (h01 - h00) * tz
			else:
				tri_h = h11 + (h01 - h11) * (1.0 - tx) + (h10 - h11) * (1.0 - tz)
			max_tri_diff = maxf(max_tri_diff, absf(buf[0] - tri_h))
			# Road / mud distance the shader sees: interpolated raw field / gradient.
			var w00: float
			var w10: float
			var w01: float
			var w11: float
			if tx + tz <= 1.0:
				w00 = 1.0 - tx - tz
				w10 = tx
				w01 = tz
				w11 = 0.0
			else:
				w00 = 0.0
				w10 = 1.0 - tz
				w01 = 1.0 - tx
				w11 = tx + tz - 1.0
			var ids := [iz * res + ix, iz * res + ix + 1, (iz + 1) * res + ix, (iz + 1) * res + ix + 1]
			var ws := [w00, w10, w01, w11]
			var rf := 0.0
			var rg := 0.0
			var mf := 0.0
			var mg := 0.0
			for q in 4:
				var id: int = ids[q]
				var w: float = ws[q]
				rf += mesh_custom[id * 4] * w
				rg += mesh_custom[id * 4 + 1] * w
				mf += mesh_uv[id].x * w
				mg += mesh_uv[id].y * w
			var shader_road := absf(rf) / maxf(rg, 0.0001)
			var shader_mud := absf(mf) / maxf(mg, 0.0001)
			max_dist_diff = maxf(max_dist_diff, absf(buf[2] - shader_road))
			max_dist_diff = maxf(max_dist_diff, absf(buf[3] - shader_mud))
			var ny := 0.0
			for q in 4:
				ny += mesh_normals[ids[q]].y * ws[q]
			max_ny_diff = maxf(max_ny_diff, absf(buf[1] - ny))
	_check(tried >= 40, "sampled %d points across loaded chunk grids" % tried)
	_check(max_corner_diff < 1e-4, "cached grid heights equal the rendered mesh vertex heights (max diff %.5f m)" % max_corner_diff)
	_check(max_tri_diff < 1e-3, "sample_local matches the rendered mesh triangle surface (max diff %.5f m)" % max_tri_diff)
	_check(max_ny_diff < 0.005, "cached grid slope equals the rendered mesh normals (max diff %.5f)" % max_ny_diff)
	_check(max_dist_diff < 0.01, "road/mud distance sample equals the shader's |field|/|gradient| on the mesh (max diff %.5f m)" % max_dist_diff)


func _test_multimeshes_match_placements(props: ForestProps) -> void:
	var mismatches := 0
	var cell_size := props.prop_cell_size
	var max_cells := int(ceil(props._terrain.chunk_size / cell_size)) ** 2
	var cell_total := 0
	for key in props._chunks.keys():
		var root: Node3D = props._chunks[key]
		var placed := props.collect_placements(key)
		var expected := {}
		for v in ForestProps.PINE_NAMES.size():
			expected["Pines_" + ForestProps.PINE_NAMES[v]] = (placed["pines"][0][v] as Array).size()
		for v in ForestProps.ROCK_NAMES.size():
			expected["Rocks_" + ForestProps.ROCK_NAMES[v]] = (placed["rocks"][0][v] as Array).size()
		for v in ForestProps.BUSH_NAMES.size():
			expected["Bushes_" + ForestProps.BUSH_NAMES[v]] = (placed["bushes"][0][v] as Array).size()
		expected["Grass"] = (placed["grass"][0][0] as Array).size()
		var counts := {}
		var cells := 0
		for cell_node in root.get_children():
			var cell := cell_node as Node3D
			if cell == null or cell is MultiMeshInstance3D:
				mismatches += 1
				continue
			cells += 1
			var gx := cell.position.x / cell_size
			var gz := cell.position.z / cell_size
			if not is_equal_approx(gx, roundf(gx)) or not is_equal_approx(gz, roundf(gz)) \
					or gx < -0.01 or gz < -0.01:
				mismatches += 1
			for child in cell.get_children():
				var mmi := child as MultiMeshInstance3D
				if mmi == null or mmi.multimesh == null:
					mismatches += 1
					continue
				var kind := String(mmi.name)
				if not expected.has(kind) or mmi.multimesh.instance_count <= 0:
					mismatches += 1
					continue
				if mmi.multimesh.transform_format != MultiMesh.TRANSFORM_3D \
						or not mmi.multimesh.use_colors or mmi.multimesh.mesh == null:
					mismatches += 1
				counts[kind] = int(counts.get(kind, 0)) + mmi.multimesh.instance_count
		cell_total += cells
		if cells < 2 or cells > max_cells:
			mismatches += 1
		for kind in expected.keys():
			if int(counts.get(kind, 0)) != int(expected[kind]):
				mismatches += 1
	_check(mismatches == 0, "every chunk batches props into per-cell MultiMeshes (%d cells, %.0f m) whose counts match the collected placements and use transform + colour buffers (%d mismatches)" % [
		cell_total, cell_size, mismatches])


func _test_placement_rules(_terrain: TerrainGenerator, props: ForestProps) -> void:
	var buf := SAMPLE.duplicate()
	var bad_water := 0
	var bad_road := 0
	var bad_trail := 0
	var bad_stream := 0
	var bad_spawn := 0
	var bad_slope := 0
	var bad_ground := 0
	var total := 0
	var min_pine_road := INF
	for key in props._chunks.keys():
		var placed := props.collect_placements(key)
		var origin := Vector3(float(key.x) * _terrain.chunk_size, 0.0, float(key.y) * _terrain.chunk_size)
		var groups := [
			["pines", placed["pines"][0], placed["pines"][1]],
			["rocks", placed["rocks"][0], placed["rocks"][1]],
			["bushes", placed["bushes"][0], placed["bushes"][1]],
			["grass", placed["grass"][0], placed["grass"][1]],
		]
		for group in groups:
			var kind: String = group[0]
			var xforms: Array = group[1]
			for xf_list in xforms:
				for xf: Transform3D in (xf_list as Array):
					var lx := xf.origin.x
					var lz := xf.origin.z
					if lx < -0.01 or lz < -0.01 or lx > _terrain.chunk_size + 0.01 or lz > _terrain.chunk_size + 0.01:
						bad_ground += 1
						continue
					var wx := origin.x + lx
					var wz := origin.z + lz
					props.sample_local(key, lx, lz, buf)
					total += 1
					if buf[5] > 0.001:
						bad_water += 1
					var spawn_d := Vector2(wx, wz).length()
					var ground_y := buf[0]
					var expected_y := ground_y
					if kind == "pines":
						min_pine_road = minf(min_pine_road, buf[2])
						if buf[2] < props.tree_road_clearance - 0.01:
							bad_road += 1
						if buf[3] < props.trail_clearance - 0.01:
							bad_trail += 1
						if buf[4] < props.stream_clearance - 0.01:
							bad_stream += 1
						if spawn_d < props.spawn_clearance - 0.01:
							bad_spawn += 1
						if buf[1] < 0.88 - 0.001:
							bad_slope += 1
						expected_y = ground_y - 0.10
					elif kind == "rocks":
						if buf[2] < 4.4 - 0.01:
							bad_road += 1
						if buf[3] < 2.1 - 0.01:
							bad_trail += 1
						if buf[4] < 5.4 - 0.01:
							bad_stream += 1
						if spawn_d < props.spawn_clearance - 2.5 - 0.01:
							bad_spawn += 1
						expected_y = ground_y - 0.16 * xf.basis.get_scale().x
					elif kind == "bushes":
						if buf[2] < 4.2 - 0.01:
							bad_road += 1
						if buf[3] < 1.9 - 0.01:
							bad_trail += 1
						if buf[4] < props.stream_clearance - 0.4 - 0.01:
							bad_stream += 1
						if spawn_d < props.spawn_clearance - 1.5 - 0.01:
							bad_spawn += 1
						if buf[1] < 0.87 - 0.001:
							bad_slope += 1
						expected_y = ground_y - 0.04
					else:
						if buf[2] < 4.4 - 0.01:
							bad_road += 1
						if buf[3] < 1.9 - 0.01:
							bad_trail += 1
						if buf[4] < 5.2 - 0.01:
							bad_stream += 1
						if spawn_d < props.spawn_clearance - 3.0 - 0.01:
							bad_spawn += 1
						if buf[1] < 0.855 - 0.001:
							bad_slope += 1
						expected_y = ground_y - 0.02
					if absf(xf.origin.y - expected_y) > 0.01:
						bad_ground += 1
	print("  checked %d prop placements across %d chunks (closest pine to a road centreline: %.1f m)" % [
		total, props._chunks.size(), min_pine_road])
	_check(total == props.instance_count(), "every prop placement is accounted for (%d)" % total)
	_check(bad_road == 0, "no props on the street or its shoulders (%d violations)" % bad_road)
	_check(bad_trail == 0, "no props on mud trails (%d violations)" % bad_trail)
	_check(bad_stream == 0, "no props in or hugging streams (%d violations)" % bad_stream)
	_check(bad_water == 0, "no props on water (%d violations)" % bad_water)
	_check(bad_spawn == 0, "spawn pad stays clear of props (%d violations)" % bad_spawn)
	_check(bad_slope == 0, "trees, bushes and grass avoid steep slopes; rocks may dot cliffs (%d violations)" % bad_slope)
	_check(bad_ground == 0, "every prop sits on the rendered terrain surface (%d violations)" % bad_ground)


func _test_materials_and_ranges(props: ForestProps) -> void:
	var root: Node3D = props._chunks.values()[0]
	var checked_pine := false
	var checked_bush := false
	var checked_rock := false
	var all_textured := true
	var pine_scissor := false
	var node_issues := 0
	var max_cells := int(ceil(props._terrain.chunk_size / props.prop_cell_size)) ** 2
	var sun := props.get_node_or_null("../Sun") as DirectionalLight3D
	var cam := root.get_viewport().get_camera_3d()
	var reach := sun.directional_shadow_max_distance if sun != null else 48.0
	var cell_size := props.prop_cell_size
	var cells := 0
	var near_cast := 0
	var far_off := 0
	for cell_node in root.get_children():
		var cell := cell_node as Node3D
		if cell == null or cell is MultiMeshInstance3D:
			node_issues += 1
			continue
		cells += 1
		var dist := 0.0
		if cam != null:
			var bx := cell.global_position.x - cell_size * 0.5 - cam.global_position.x
			var bz := cell.global_position.z - cell_size * 0.5 - cam.global_position.z
			var ddx := maxf(maxf(bx, -(bx + cell_size)), 0.0)
			var ddz := maxf(maxf(bz, -(bz + cell_size)), 0.0)
			dist = sqrt(ddx * ddx + ddz * ddz)
		for child in cell.get_children():
			var mmi := child as MultiMeshInstance3D
			if mmi == null or mmi.multimesh == null:
				node_issues += 1
				continue
			var kind := String(mmi.name)
			if kind.begins_with("Pines_"):
				var casting := mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				if cam == null:
					if not casting:
						node_issues += 1
				elif dist < reach:
					if not casting:
						node_issues += 1
					else:
						near_cast += 1
				elif dist > reach + 10.0:
					if casting:
						node_issues += 1
					else:
						far_off += 1
				if not is_equal_approx(mmi.visibility_range_end, props.pine_view_range):
					node_issues += 1
				if not checked_pine:
					checked_pine = true
					var mesh := mmi.multimesh.mesh
					if mesh.get_surface_count() < 2:
						all_textured = false
					for s in mesh.get_surface_count():
						var mat := mesh.surface_get_material(s) as StandardMaterial3D
						if mat == null or mat.albedo_texture == null \
								or not mat.albedo_texture.resource_path.begins_with("res://assets/cc0/quaternius_nature/tex/"):
							all_textured = false
						elif mat.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
							pine_scissor = true
			elif kind.begins_with("Rocks_"):
				var rock_casts := mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
				if cam == null:
					if not rock_casts:
						node_issues += 1
				elif dist < reach:
					if not rock_casts:
						node_issues += 1
					else:
						near_cast += 1
				elif dist > reach + 10.0:
					if rock_casts:
						node_issues += 1
					else:
						far_off += 1
				if not is_equal_approx(mmi.visibility_range_end, props.rock_view_range):
					node_issues += 1
				if not checked_rock:
					checked_rock = true
					var mat := mmi.multimesh.mesh.surface_get_material(0) as StandardMaterial3D
					if mat == null or mat.albedo_texture == null \
							or not mat.albedo_texture.resource_path.begins_with("res://assets/cc0/quaternius_nature/tex/"):
						all_textured = false
			elif kind.begins_with("Bushes_"):
				if mmi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
					node_issues += 1
				if not is_equal_approx(mmi.visibility_range_end, props.bush_view_range):
					node_issues += 1
				if not checked_bush:
					checked_bush = true
					var mat := mmi.multimesh.mesh.surface_get_material(0) as StandardMaterial3D
					if mat == null or mat.albedo_texture == null or mat.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
						all_textured = false
			elif kind == "Grass":
				if mmi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
					node_issues += 1
				if not is_equal_approx(mmi.visibility_range_end, props.grass_view_range):
					node_issues += 1
				var mat := mmi.multimesh.mesh.surface_get_material(0) as StandardMaterial3D
				if mat == null or mat.albedo_texture == null:
					all_textured = false
			else:
				node_issues += 1
	_check(checked_pine and checked_rock and checked_bush, "chunk has pines, rocks and bushes")
	_check(cells >= 2 and cells <= max_cells, "chunk props are split into %d culling cells of at most %.0f m" % [cells, props.prop_cell_size])
	_check(node_issues == 0, "pines/rocks cast shadows only near the camera, bushes/grass never, and view ranges match the exports (%d issues)" % node_issues)
	_check(near_cast > 0 and far_off > 0, "shadow casting is split by cell distance (%d near casters on, %d far nodes off)" % [near_cast, far_off])
	_check(all_textured, "props use the CC0 Quaternius textures (alpha-scissor foliage, tinted materials)")
	_check(pine_scissor, "pine needles use alpha-scissor cutout foliage")


func _test_roadside_corridor(terrain: TerrainGenerator, props: ForestProps) -> void:
	# Trees should line the street: compare the share of pines within 22 m of a
	# road centreline with the share of land that lies in that corridor.
	var near_road := 0
	var total_pines := 0
	var corridor_area := 0.0
	for key in props._chunks.keys():
		var placed := props.collect_placements(key)
		var origin := Vector3(float(key.x) * terrain.chunk_size, 0.0, float(key.y) * terrain.chunk_size)
		for variant_list in (placed["pines"][0] as Array):
			for xf: Transform3D in (variant_list as Array):
				total_pines += 1
				if terrain.road_distance(origin.x + xf.origin.x, origin.z + xf.origin.z) < 22.0:
					near_road += 1
		for iz in 10:
			for ix in 10:
				var x := origin.x + (float(ix) + 0.5) * terrain.chunk_size / 10.0
				var z := origin.z + (float(iz) + 0.5) * terrain.chunk_size / 10.0
				if terrain.road_distance(x, z) < 22.0:
					corridor_area += 1.0
	var corridor_share := corridor_area / float(props._chunks.size() * 100)
	var pine_share := float(near_road) / float(maxi(1, total_pines))
	var open_pines := total_pines - near_road
	print("  road corridor: %.0f%% of land lies within 22 m of a street and holds %.0f%% of pines (%d/%d); %d pines scatter across the open hills" % [
		corridor_share * 100.0, pine_share * 100.0, near_road, total_pines, open_pines])
	_check(corridor_share > 0.02, "streets cross the loaded chunks (corridor share %.1f%%)" % (corridor_share * 100.0))
	_check(pine_share > 0.30, "a third or more of the pines line the street corridor (%.0f%%)" % (pine_share * 100.0))
	_check(open_pines >= 250, "sparse pines dot the open hills beyond the street corridor (%d)" % open_pines)


func _test_determinism_and_speed(props: ForestProps) -> void:
	var key := Vector2i(2, 2)
	if not props._chunks.has(key):
		key = props._chunks.keys()[0] as Vector2i
	var before := _placement_signature(props, key)
	var total_before := props.instance_count()
	var t0 := Time.get_ticks_usec()
	props.rebuild_chunk(key)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var after := _placement_signature(props, key)
	var same := before.size() == after.size() and before.size() > 0
	if same:
		for i in before.size():
			if absf(before[i] - after[i]) > 1e-4:
				same = false
				break
	print("  chunk %s rebuilt in %.1f ms; %d transforms + tints scattered" % [str(key), ms, before.size()])
	_check(same, "rebuilding a chunk reproduces identical prop transforms (deterministic seed)")
	_check(props.instance_count() == total_before, "rebuild keeps the total instance count stable (%d)" % props.instance_count())
	_check(ms < 80.0, "one chunk of props builds in a few milliseconds (%.1f ms)" % ms)
	var count_mismatch := 0
	var root := props.get_prop_chunk(key)
	var placed := props.collect_placements(key)
	var pines_total := 0
	for variant_list in (placed["pines"][0] as Array):
		pines_total += (variant_list as Array).size()
	var mmi_pines := 0
	if root != null:
		for cell_node in root.get_children():
			for child in cell_node.get_children():
				var mmi := child as MultiMeshInstance3D
				if String(mmi.name).begins_with("Pines_"):
					mmi_pines += mmi.multimesh.instance_count
	if pines_total != mmi_pines:
		count_mismatch += 1
	_check(count_mismatch == 0 and mmi_pines > 0, "rebuilt MultiMeshes carry the collected pine placements (%d)" % mmi_pines)


func _test_streaming_follows_camera(terrain: TerrainGenerator, props: ForestProps) -> void:
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.global_position = Vector3(640.0, 60.0, 640.0)
	cam.make_current()
	var streamed: bool = await _wait_until(func() -> bool:
		return terrain.chunk_count() == 25 and props.is_caught_up() \
			and props.prop_chunk_count() == 25 and not props._chunks.has(Vector2i(0, 0)), 1200)
	_check(streamed, "props stream to the camera's new area (%d prop chunks)" % props.prop_chunk_count())
	var sum := 0
	var keys_match := true
	for key in props._chunks.keys():
		if not terrain.is_chunk_loaded(key):
			keys_match = false
		for cell_node in (props._chunks[key] as Node3D).get_children():
			for child in cell_node.get_children():
				sum += (child as MultiMeshInstance3D).multimesh.instance_count
	_check(keys_match and props.prop_chunk_count() == terrain.chunk_count(),
		"prop chunks match the loaded terrain chunks after streaming")
	_check(props.instance_count() == sum and sum > 0,
		"instance_count stays exact after chunks unload (%d = %d)" % [props.instance_count(), sum])
	cam.queue_free()


func _placement_signature(props: ForestProps, key: Vector2i) -> Array[float]:
	var out: Array[float] = []
	var placed := props.collect_placements(key)
	var groups := ["pines", "rocks", "bushes", "grass"]
	for group in groups:
		var xforms: Array = placed[group][0]
		var colors: Array = placed[group][1]
		for v in xforms.size():
			var xf_list: Array = xforms[v]
			var col_list: Array = colors[v]
			for i in xf_list.size():
				var xf: Transform3D = xf_list[i]
				var c: Color = col_list[i]
				out.append(xf.origin.x)
				out.append(xf.origin.y)
				out.append(xf.origin.z)
				out.append(xf.basis.x.x)
				out.append(xf.basis.y.y)
				out.append(xf.basis.z.z)
				out.append(xf.basis.z.x)
				out.append(c.r)
				out.append(c.g)
				out.append(c.b)
	return out


func _count_by_type(props: ForestProps) -> Dictionary:
	var counts := {"pines": 0, "rocks": 0, "bushes": 0, "grass": 0}
	for key in props._chunks.keys():
		var root: Node3D = props._chunks[key]
		for cell_node in root.get_children():
			for child in cell_node.get_children():
				var mmi := child as MultiMeshInstance3D
				var n := mmi.multimesh.instance_count
				var kind := String(mmi.name)
				if kind.begins_with("Pines_"):
					counts["pines"] += n
				elif kind.begins_with("Rocks_"):
					counts["rocks"] += n
				elif kind.begins_with("Bushes_"):
					counts["bushes"] += n
				elif kind == "Grass":
					counts["grass"] += n
	return counts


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
