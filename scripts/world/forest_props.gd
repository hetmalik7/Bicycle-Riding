class_name ForestProps
extends Node3D
## Streams CC0 forest props (Quaternius Ultimate Nature pines, rocks, bushes
## and grass) as MultiMeshes that follow TerrainGenerator's loaded chunks,
## batched into small culling cells so off-screen and far props stay cheap.
## Placement is deterministic per chunk + world seed. Candidate points
## sample the terrain chunk's cached placement grid (heights, slope, road /
## mud / stream distance, water depth) instead of re-evaluating terrain noise,
## so a whole chunk of props builds in a few milliseconds. Props stay off
## roads, mud trails, streams and the spawn pad while lining the street with
## pines, bushes and grass tufts.

const PROP_DIR := "res://assets/cc0/quaternius_nature/"
const TEX_DIR := "res://assets/cc0/quaternius_nature/tex/"
const PINE_NAMES: Array[String] = ["PineTree_1", "PineTree_2", "PineTree_3", "PineTree_4", "PineTree_5"]
# Weighted pick table for the 5 pine variants (PineTree_3..5 dominate).
const PINE_WEIGHTS: Array[int] = [0, 0, 0, 1, 2, 2, 3, 3, 4, 4, 4]
const ROCK_NAMES: Array[String] = ["Rock_1", "Rock_2", "Rock_3", "Rock_4", "Rock_5"]
const BUSH_NAMES: Array[String] = ["Bush", "Bush_Large", "Bush_Small"]
const BUSH_WEIGHTS: Array[int] = [0, 0, 1, 1, 2, 2]

@export var terrain_path: NodePath = ^"../TerrainGenerator"
## Optional WorldPOIs node; props keep clear of garages, shacks and berry bushes.
@export var pois_path: NodePath = ^"../WorldPOIs"
@export var enabled: bool = true
## Max chunks built per frame so streaming props never cause a hitch.
@export var builds_per_frame: int = 1

@export_group("Density")
## Spacing of the jittered placement lattices (metres).
@export var tree_cell: float = 7.2
@export var rock_cell: float = 10.5
@export var bush_cell: float = 6.4
## Spacing of the roadside grass cluster lattice (metres).
@export var grass_cluster_cell: float = 5.2

@export_group("Rules")
## Clearance kept from a street centreline (road half width is 3.0 m).
@export var tree_road_clearance: float = 4.9
## Roadside pines are boosted in this band either side of the street.
@export var road_corridor_outer: float = 22.0
## Clearance kept from a mud-trail centreline.
@export var trail_clearance: float = 2.6
## Clearance kept from a stream centreline.
@export var stream_clearance: float = 7.2
## No props inside this radius around the spawn pad.
@export var spawn_clearance: float = 8.5

@export_group("View")
## Prop draw distance (metres); terrain keeps streaming beyond this.
@export var pine_view_range: float = 120.0
@export var bush_view_range: float = 90.0
@export var grass_view_range: float = 52.0
@export var rock_view_range: float = 110.0
## Side length (m) of the cells each chunk's props are batched into, so the
## renderer frustum- and distance-culls cells instead of whole 96 m chunks.
@export var prop_cell_size: float = 32.0

var _terrain: TerrainGenerator
var _pois: WorldPOIs = null
var _grove: FastNoiseLite
var _meadow: FastNoiseLite
var _pine_meshes: Array[Mesh] = []
var _rock_meshes: Array[Mesh] = []
var _bush_meshes: Array[Mesh] = []
var _grass_mesh: Mesh
## Horizontal bounding radius (metres at scale 1) of each prop mesh, so POI
## clearance accounts for the actual prop size + scale instead of a guess.
var _pine_radii: Array[float] = []
var _rock_radii: Array[float] = []
var _bush_radii: Array[float] = []
var _grass_radius: float = 0.0
## chunk key -> Node3D holding the MultiMeshInstance3D children for that chunk.
var _chunks: Dictionary = {}
## chunk key -> MultiMesh instance count, so stats stay exact after unloads.
var _chunk_counts: Dictionary = {}
var _prop_count: int = 0
## Reusable sample buffer: [height, normal_y, road_dist, mud_dist, stream_dist, water_depth].
var _sample: PackedFloat32Array = PackedFloat32Array([0.0, 1.0, 0.0, 0.0, 0.0, 0.0])
## Shadow-casting cells for the distance-based cast_shadow toggle; entries are
## [chunk_key, cell_node, [MultiMeshInstance3D casters], enabled].
var _shadow_entries: Array = []
var _sun: DirectionalLight3D
var _shadow_dirty: bool = true
var _shadow_cam_pos: Vector3 = Vector3(INF, INF, INF)


func _ready() -> void:
	_terrain = get_node_or_null(terrain_path) as TerrainGenerator
	if _terrain == null:
		_terrain = get_tree().get_first_node_in_group("terrain_generator") as TerrainGenerator
	assert(_terrain != null, "ForestProps: no TerrainGenerator found at %s." % terrain_path)
	_pois = get_node_or_null(pois_path) as WorldPOIs
	_sun = get_node_or_null("../Sun") as DirectionalLight3D
	add_to_group("forest_props")
	_init_noise()
	_load_meshes()


func _process(_delta: float) -> void:
	if not enabled or _terrain == null:
		return
	# Drop props whose terrain chunk has been unloaded.
	for key: Vector2i in _chunks.keys():
		if not _terrain.is_chunk_loaded(key):
			var old: Node3D = _chunks[key]
			_chunks.erase(key)
			_prop_count -= int(_chunk_counts.get(key, 0))
			_chunk_counts.erase(key)
			_remove_shadow_entries(key)
			old.queue_free()
	# Build props for freshly loaded terrain chunks.
	var built := 0
	for key in _terrain.loaded_chunk_keys():
		if built >= builds_per_frame:
			break
		if _chunks.has(key):
			continue
		_build_chunk(key)
		built += 1
	# Only cells near the camera cast sun shadows; beyond the Sun's shadow
	# distance nothing is drawn, so this trims the shadow pass for free.
	if _sun != null and _sun.shadow_enabled:
		_update_shadow_casting()


## Toggles cast_shadow per prop cell from its horizontal distance to the active
## camera. With hysteresis: on below the Sun's shadow distance, off a margin
## past it, so no visible shadow ever pops.
func _update_shadow_casting() -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null or _shadow_entries.is_empty():
		return
	var cpos := cam.global_position
	if not _shadow_dirty and cpos.distance_squared_to(_shadow_cam_pos) < 9.0:
		return
	_shadow_dirty = false
	_shadow_cam_pos = cpos
	var on_reach := _sun.directional_shadow_max_distance
	var off_reach := on_reach + 10.0
	var size := prop_cell_size
	var half := size * 0.5
	for e: Array in _shadow_entries:
		var cell: Node3D = e[1]
		var bx := cell.global_position.x - half - cpos.x
		var bz := cell.global_position.z - half - cpos.z
		# Nearest horizontal distance from the camera to the cell's bounds.
		var dx := maxf(maxf(bx, -(bx + size)), 0.0)
		var dz := maxf(maxf(bz, -(bz + size)), 0.0)
		var d2 := dx * dx + dz * dz
		var cast: bool = e[3]
		if cast and d2 > off_reach * off_reach:
			cast = false
		elif not cast and d2 < on_reach * on_reach:
			cast = true
		if cast == bool(e[3]):
			continue
		e[3] = cast
		var setting := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for mmi: MultiMeshInstance3D in (e[2] as Array):
			mmi.cast_shadow = setting


func _remove_shadow_entries(key: Vector2i) -> void:
	var kept: Array = []
	for e: Array in _shadow_entries:
		if e[0] != key:
			kept.append(e)
	_shadow_entries = kept
	_shadow_dirty = true


## Number of terrain chunks that currently have props.
func prop_chunk_count() -> int:
	return _chunks.size()


## Total MultiMesh instances across all loaded prop chunks.
func instance_count() -> int:
	return _prop_count


## True once every loaded terrain chunk has its prop chunk.
func is_caught_up() -> bool:
	for key in _terrain.loaded_chunk_keys():
		if not _chunks.has(key):
			return false
	return true


## Prop node for a chunk key (for tests), or null.
func get_prop_chunk(key: Vector2i) -> Node3D:
	return _chunks.get(key) as Node3D


## Rebuilds one loaded chunk's props right now on the calling thread.
func rebuild_chunk(key: Vector2i) -> void:
	if not _terrain.is_chunk_loaded(key):
		return
	if _chunks.has(key):
		var old: Node3D = _chunks[key]
		_chunks.erase(key)
		_prop_count -= int(_chunk_counts.get(key, 0))
		_chunk_counts.erase(key)
		_remove_shadow_entries(key)
		remove_child(old)
		old.queue_free()
	_build_chunk(key)


## Deterministic RNG for one scatter pass of a chunk. The world seed comes from
## the terrain so every prop chunk is reproducible from (seed, chunk, salt).
func make_rng(key: Vector2i, salt: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(_terrain.active_seed) * 73856093 ^ key.x * 19349663 ^ key.y * 83492791 ^ salt * 2654435761
	return rng


## True when a prop at world (wx, wz) would sit inside / hug a POI footprint.
func _poi_blocked(wx: float, wz: float, margin: float) -> bool:
	return _pois != null and not _pois.is_clear(wx, wz, margin)


func _init_noise() -> void:
	_grove = FastNoiseLite.new()
	_grove.seed = _terrain.active_seed + 7717
	_grove.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_grove.frequency = 0.0085
	_grove.fractal_type = FastNoiseLite.FRACTAL_FBM
	_grove.fractal_octaves = 2
	_meadow = FastNoiseLite.new()
	_meadow.seed = _terrain.active_seed + 9931
	_meadow.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_meadow.frequency = 0.04


## 0 (open meadow) .. 1 (dense grove) mask built from low-frequency noise.
func grove_at(x: float, z: float) -> float:
	return smoothstep(-0.10, 0.38, _grove.get_noise_2d(x, z))


## Samples the chunk placement grid at local chunk coordinates (lx, lz) and
## fills `out` (see `_sample`). Every channel is interpolated linearly on the
## rendered mesh's triangles, so heights, slopes and the road / mud distances
## (|field| / |gradient|, exactly as the terrain shader computes them) match
## what the terrain mesh and shader show at that point.
func sample_local(key: Vector2i, lx: float, lz: float, out: PackedFloat32Array) -> bool:
	var grid: Dictionary = _terrain.get_chunk_prop_grid(key)
	if grid.is_empty():
		return false
	_sample_grid(grid, lx, lz, out)
	return true


func _sample_grid(grid: Dictionary, lx: float, lz: float, out: PackedFloat32Array) -> void:
	var res: int = grid["res"]
	var cell: float = grid["cell"]
	var fx: float = clampf(lx / cell, 0.0, float(res - 1))
	var fz: float = clampf(lz / cell, 0.0, float(res - 1))
	var ix: int = mini(int(fx), res - 2)
	var iz: int = mini(int(fz), res - 2)
	var tx: float = fx - float(ix)
	var tz: float = fz - float(iz)
	var i00 := iz * res + ix
	var i10 := i00 + 1
	var i01 := i00 + res
	var i11 := i01 + 1
	# Triangle weights on the chunk's index-buffer diagonal (v10 <-> v01).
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
	var heights: PackedFloat32Array = grid["heights"]
	var normal_y: PackedFloat32Array = grid["normal_y"]
	var road_f: PackedFloat32Array = grid["road_f"]
	var road_g: PackedFloat32Array = grid["road_g"]
	var mud_f: PackedFloat32Array = grid["mud_f"]
	var mud_g: PackedFloat32Array = grid["mud_g"]
	var stream_h: PackedFloat32Array = grid["stream_h"]
	var stream_d: PackedFloat32Array = grid["stream_d"]
	out[0] = heights[i00] * w00 + heights[i10] * w10 + heights[i01] * w01 + heights[i11] * w11
	out[1] = normal_y[i00] * w00 + normal_y[i10] * w10 + normal_y[i01] * w01 + normal_y[i11] * w11
	var rf := road_f[i00] * w00 + road_f[i10] * w10 + road_f[i01] * w01 + road_f[i11] * w11
	var rg := road_g[i00] * w00 + road_g[i10] * w10 + road_g[i01] * w01 + road_g[i11] * w11
	var mf := mud_f[i00] * w00 + mud_f[i10] * w10 + mud_f[i01] * w01 + mud_f[i11] * w11
	var mg := mud_g[i00] * w00 + mud_g[i10] * w10 + mud_g[i01] * w01 + mud_g[i11] * w11
	out[2] = absf(rf) / maxf(rg, 0.0001)
	out[3] = absf(mf) / maxf(mg, 0.0001)
	out[4] = stream_d[i00] * w00 + stream_d[i10] * w10 + stream_d[i01] * w01 + stream_d[i11] * w11
	# Water level minus ground height (positive under water, -50 on dry land).
	out[5] = stream_h[i00] * w00 + stream_h[i10] * w10 + stream_h[i01] * w01 + stream_h[i11] * w11


func _load_meshes() -> void:
	var bark := _make_std_material(TEX_DIR + "pinetree_bark.png", 0.95, true)
	bark.albedo_color = Color(0.88, 0.82, 0.76)
	# Soft warm-green backlight so sunlit needles glow gently at golden hour
	# without blowing out into neon lime.
	var needles := _make_foliage_material(TEX_DIR + "pinetree_leaves.png", Color(0.12, 0.17, 0.07))
	needles.albedo_color = Color(0.80, 0.88, 0.78)
	var bush_mat := _make_foliage_material(TEX_DIR + "bush_leaves.png", Color(0.09, 0.14, 0.05))
	bush_mat.albedo_color = Color(0.84, 0.92, 0.80)
	var grass_mat := _make_std_material(TEX_DIR + "grass.png", 0.92, true)
	grass_mat.albedo_color = Color(0.94, 1.0, 0.80)
	var rock_mat := _make_std_material(TEX_DIR + "rocks.png", 0.94, true)
	rock_mat.albedo_color = Color(0.92, 0.92, 0.90)

	var pine_mats := {"PineTree_Bark": bark, "PineTree_Leaves": needles}
	for tree_name in PINE_NAMES:
		var m := _extract_mesh(PROP_DIR + tree_name + ".fbx", pine_mats)
		assert(m != null, "ForestProps: missing mesh %s." % tree_name)
		_pine_meshes.append(m)
		_pine_radii.append(_mesh_horizontal_radius(m))

	var rock_mats := {"Rock": rock_mat}
	for rock_name in ROCK_NAMES:
		var m := _extract_mesh(PROP_DIR + rock_name + ".fbx", rock_mats)
		assert(m != null, "ForestProps: missing mesh %s." % rock_name)
		_rock_meshes.append(m)
		_rock_radii.append(_mesh_horizontal_radius(m))

	var bush_mats := {"Bush_Leaves": bush_mat}
	for bush_name in BUSH_NAMES:
		var m := _extract_mesh(PROP_DIR + bush_name + ".fbx", bush_mats)
		assert(m != null, "ForestProps: missing mesh %s." % bush_name)
		_bush_meshes.append(m)
		_bush_radii.append(_mesh_horizontal_radius(m))

	var grass_mats := {"Grass": grass_mat}
	_grass_mesh = _extract_mesh(PROP_DIR + "Grass_Small.fbx", grass_mats)
	assert(_grass_mesh != null, "ForestProps: missing Grass_Small mesh.")
	_grass_radius = _mesh_horizontal_radius(_grass_mesh)
	if _grass_radius <= 0.0:
		_grass_radius = 0.25


## Largest horizontal (XZ) vertex distance from a mesh's origin, in metres.
func _mesh_horizontal_radius(mesh: Mesh) -> float:
	var r2 := 0.0
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for v in verts:
			r2 = maxf(r2, v.x * v.x + v.z * v.z)
	return sqrt(r2)


func _make_std_material(tex_path: String, roughness: float, vertex_tint: bool) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = load(tex_path) as Texture2D
	mat.roughness = roughness
	mat.metallic_specular = 0.25
	mat.vertex_color_use_as_albedo = vertex_tint
	return mat


func _make_foliage_material(tex_path: String, backlight: Color) -> StandardMaterial3D:
	var mat := _make_std_material(tex_path, 0.90, true)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	mat.alpha_scissor_threshold = 0.45
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.backlight_enabled = true
	mat.backlight = backlight
	return mat


func _extract_mesh(scene_path: String, material_map: Dictionary) -> Mesh:
	var packed := load(scene_path) as PackedScene
	if packed == null:
		return null
	var inst := packed.instantiate()
	var mi := _first_mesh_instance(inst)
	var mesh: Mesh = mi.mesh.duplicate()
	for i in mesh.get_surface_count():
		var src := mesh.surface_get_material(i)
		var key := src.resource_name if src != null else ""
		if material_map.has(key):
			mesh.surface_set_material(i, material_map[key])
	inst.free()
	return mesh


func _first_mesh_instance(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return node as MeshInstance3D
	for child in node.get_children():
		var found := _first_mesh_instance(child)
		if found != null:
			return found
	return null


## Scatters one loaded chunk's props (transforms + tints) without creating any
## nodes. `_build_chunk` turns the result into MultiMeshes; tests call this
## directly because headless Godot's dummy renderer keeps no MultiMesh buffer.
## Returns {"pines": [xforms, colors], "rocks": [...], "bushes": [...],
## "grass": [...]}, where the first three are arrays indexed by variant.
func collect_placements(key: Vector2i) -> Dictionary:
	var grid: Dictionary = _terrain.get_chunk_prop_grid(key)
	assert(not grid.is_empty(), "ForestProps: no placement grid cached for chunk %s." % str(key))
	var cs := _terrain.chunk_size
	var origin := Vector3(float(key.x) * cs, 0.0, float(key.y) * cs)

	var pines: Array = [[], [], [], [], []]
	var pine_cols: Array = [[], [], [], [], []]
	var rocks: Array = [[], [], [], [], []]
	var rock_cols: Array = [[], [], [], [], []]
	var bushes: Array = [[], [], []]
	var bush_cols: Array = [[], [], []]
	var grasses: Array[Transform3D] = []
	var grass_cols: Array[Color] = []

	_scatter_trees(key, grid, origin, pines, pine_cols, grasses, grass_cols)
	_scatter_rocks(key, grid, origin, rocks, rock_cols)
	_scatter_bushes(key, grid, origin, bushes, bush_cols)
	_scatter_roadside_grass(key, grid, origin, grasses, grass_cols)
	return {
		"pines": [pines, pine_cols],
		"rocks": [rocks, rock_cols],
		"bushes": [bushes, bush_cols],
		"grass": [[grasses], [grass_cols]],
	}


func _build_chunk(key: Vector2i) -> void:
	var placed := collect_placements(key)
	var cs := _terrain.chunk_size
	var root := Node3D.new()
	root.name = "PropChunk_%d_%d" % [key.x, key.y]
	root.position = Vector3(float(key.x) * cs, 0.0, float(key.y) * cs)
	add_child(root)

	# Split every layer into prop_cell_size cells so frustum culling, the view
	# ranges and the shadow pass work per cell instead of per 96 m chunk.
	var buckets: Dictionary = {}
	for v in PINE_NAMES.size():
		_bucket_layer(buckets, "Pines_" + PINE_NAMES[v], placed["pines"][0][v], placed["pines"][1][v],
			_pine_meshes[v], true, pine_view_range)
	for v in ROCK_NAMES.size():
		_bucket_layer(buckets, "Rocks_" + ROCK_NAMES[v], placed["rocks"][0][v], placed["rocks"][1][v],
			_rock_meshes[v], true, rock_view_range)
	for v in BUSH_NAMES.size():
		_bucket_layer(buckets, "Bushes_" + BUSH_NAMES[v], placed["bushes"][0][v], placed["bushes"][1][v],
			_bush_meshes[v], false, bush_view_range)
	_bucket_layer(buckets, "Grass", placed["grass"][0][0], placed["grass"][1][0],
		_grass_mesh, false, grass_view_range)

	var before := _prop_count
	var cell_keys: Array[Vector2i] = []
	for ck: Vector2i in buckets.keys():
		cell_keys.append(ck)
	cell_keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return a.x < b.x if a.x != b.x else a.y < b.y)
	for ck in cell_keys:
		var bucket: Dictionary = buckets[ck]
		var cell := Node3D.new()
		cell.name = "Cell_%d_%d" % [ck.x, ck.y]
		cell.position = Vector3(float(ck.x) * prop_cell_size, 0.0, float(ck.y) * prop_cell_size)
		root.add_child(cell)
		var casters: Array = []
		for kind: String in bucket.keys():
			var layer: Dictionary = bucket[kind]
			var mmi := _add_multimesh(cell, kind, layer["mesh"], layer["xforms"], layer["colors"],
				layer["shadow"], layer["range"])
			if mmi != null and bool(layer["shadow"]):
				casters.append(mmi)
		if not casters.is_empty():
			_shadow_entries.append([key, cell, casters, true])

	_shadow_dirty = true
	_chunks[key] = root
	_chunk_counts[key] = _prop_count - before


## Moves one layer's chunk-local transforms into per-cell buckets, rebased to
## their cell origin so each MultiMesh covers one prop_cell_size square.
func _bucket_layer(buckets: Dictionary, kind: String, xforms: Array, colors: Array,
		mesh: Mesh, cast_shadow: bool, view_range: float) -> void:
	if xforms.is_empty() or mesh == null:
		return
	var cell := prop_cell_size
	var tinted := colors.size() == xforms.size()
	for i in xforms.size():
		var xf: Transform3D = xforms[i]
		var ci := int(xf.origin.x / cell)
		var cj := int(xf.origin.z / cell)
		var ck := Vector2i(ci, cj)
		if not buckets.has(ck):
			buckets[ck] = {}
		var bucket: Dictionary = buckets[ck]
		if not bucket.has(kind):
			bucket[kind] = {"mesh": mesh, "shadow": cast_shadow, "range": view_range,
				"xforms": [], "colors": []}
		var layer: Dictionary = bucket[kind]
		(layer["xforms"] as Array).append(Transform3D(xf.basis, Vector3(
			xf.origin.x - float(ci) * cell, xf.origin.y, xf.origin.z - float(cj) * cell)))
		if tinted:
			(layer["colors"] as Array).append(colors[i])


func _scatter_trees(key: Vector2i, grid: Dictionary, origin: Vector3, pines: Array, pine_cols: Array,
		grasses: Array[Transform3D], grass_cols: Array[Color]) -> void:
	var rng := make_rng(key, 11)
	var tuft_rng := make_rng(key, 12)
	var cs := _terrain.chunk_size
	var n := int(ceil(cs / tree_cell))
	var s := _sample
	for iz in n:
		for ix in n:
			var lx := (float(ix) + rng.randf()) * tree_cell
			var lz := (float(iz) + rng.randf()) * tree_cell
			if lx >= cs or lz >= cs:
				continue
			var roll := rng.randf()
			var variant: int = PINE_WEIGHTS[rng.randi_range(0, PINE_WEIGHTS.size() - 1)]
			var scale := rng.randf_range(0.80, 1.30)
			if variant == 2:
				scale = rng.randf_range(1.0, 1.60)
			var yaw := rng.randf_range(0.0, TAU)
			var stretch := rng.randf_range(0.92, 1.14)
			var wx := origin.x + lx
			var wz := origin.z + lz
			if wx * wx + wz * wz < spawn_clearance * spawn_clearance:
				continue
			if _poi_blocked(wx, wz, _pine_radii[variant] * scale + 0.35):
				continue
			var grove := grove_at(wx, wz)
			# Dense groves plus a steady scrim of lone pines and loose pairs
			# across the open hills, gently patched by the meadow noise.
			var p := 0.66 + 0.14 * grove + 0.06 * _meadow.get_noise_2d(wx, wz)
			_sample_grid(grid, lx, lz, s)
			var rd := s[2]
			if rd < tree_road_clearance:
				continue
			# Tree-lined street: near-road pines are boosted into a corridor.
			if rd < road_corridor_outer:
				var corridor := 1.0 - smoothstep(tree_road_clearance, road_corridor_outer, rd)
				p = maxf(p, 0.26 + 0.52 * corridor)
			if roll > p:
				continue
			if s[3] < trail_clearance or s[4] < stream_clearance or s[5] > 0.0:
				continue
			# Trees stop below the bare high ridges (snow line starts at 9 m).
			if s[0] > 8.0 or s[1] < 0.88:
				continue
			var basis := Basis(Vector3.UP, yaw).scaled(Vector3(scale, scale * stretch, scale))
			var pos := Vector3(lx, s[0] - 0.10, lz)
			pines[variant].append(Transform3D(basis, pos))
			pine_cols[variant].append(Color(
				rng.randf_range(0.84, 1.04), rng.randf_range(0.88, 1.06), rng.randf_range(0.78, 0.98)))
			# Tufts of grass around the trunk base.
			if tuft_rng.randf() < 0.62:
				var tufts := tuft_rng.randi_range(2, 4)
				for k in tufts:
					var a := tuft_rng.randf_range(0.0, TAU)
					var r := tuft_rng.randf_range(0.5, 2.1)
					var tlx := lx + cos(a) * r
					var tlz := lz + sin(a) * r
					if tlx < 0.0 or tlz < 0.0 or tlx > cs or tlz > cs:
						continue
					var gs := tuft_rng.randf_range(1.0, 1.8)
					var twx := origin.x + tlx
					var twz := origin.z + tlz
					var grass_keep_out := spawn_clearance - 3.0
					if twx * twx + twz * twz < grass_keep_out * grass_keep_out:
						continue
					if _poi_blocked(twx, twz, _grass_radius * gs + 0.2):
						continue
					_sample_grid(grid, tlx, tlz, s)
					if s[5] > 0.0 or s[2] < 4.4 or s[3] < 1.9 or s[4] < 5.2 or s[1] < 0.855:
						continue
					grasses.append(Transform3D(Basis(Vector3.UP, tuft_rng.randf_range(0.0, TAU)).scaled(Vector3(gs, gs, gs)),
						Vector3(tlx, s[0] - 0.02, tlz)))
					grass_cols.append(_grass_tint(tuft_rng))


func _scatter_rocks(key: Vector2i, grid: Dictionary, origin: Vector3, rocks: Array, rock_cols: Array) -> void:
	var rng := make_rng(key, 21)
	var cs := _terrain.chunk_size
	var n := int(ceil(cs / rock_cell))
	var s := _sample
	for iz in n:
		for ix in n:
			var lx := (float(ix) + rng.randf()) * rock_cell
			var lz := (float(iz) + rng.randf()) * rock_cell
			if lx >= cs or lz >= cs:
				continue
			var roll := rng.randf()
			var variant := rng.randi_range(0, ROCK_NAMES.size() - 1)
			var big := rng.randf() < 0.12
			var jitter := rng.randf_range(0.55, 1.35)
			var scale: float = rng.randf_range(1.7, 2.3) if big else jitter
			var wx := origin.x + lx
			var wz := origin.z + lz
			var keep_out := spawn_clearance - 2.5
			if wx * wx + wz * wz < keep_out * keep_out:
				continue
			if _poi_blocked(wx, wz, _rock_radii[variant] * scale + 0.3):
				continue
			if roll > 0.42:
				continue
			_sample_grid(grid, lx, lz, s)
			var rd := s[2]
			if rd < 4.4 or s[3] < 2.1 or s[4] < 5.4 or s[5] > 0.0:
				continue
			var p := 0.04
			if s[4] < 13.0:
				p += 0.30 * (1.0 - (s[4] - 5.4) / 7.6)
			if grove_at(wx, wz) > 0.45:
				p += 0.06
			if s[1] < 0.84:
				p += 0.22
			if roll > p:
				continue
			var yaw := rng.randf_range(0.0, TAU)
			var basis := Basis(Vector3.UP, yaw).scaled(Vector3(scale, scale * rng.randf_range(0.85, 1.15), scale))
			rocks[variant].append(Transform3D(basis, Vector3(lx, s[0] - 0.16 * scale, lz)))
			var g := rng.randf_range(0.86, 1.04)
			rock_cols[variant].append(Color(g * 1.02, g, g * 0.94))


func _scatter_bushes(key: Vector2i, grid: Dictionary, origin: Vector3, bushes: Array, bush_cols: Array) -> void:
	var rng := make_rng(key, 31)
	var cs := _terrain.chunk_size
	var n := int(ceil(cs / bush_cell))
	var s := _sample
	for iz in n:
		for ix in n:
			var lx := (float(ix) + rng.randf()) * bush_cell
			var lz := (float(iz) + rng.randf()) * bush_cell
			if lx >= cs or lz >= cs:
				continue
			var roll := rng.randf()
			var variant: int = BUSH_WEIGHTS[rng.randi_range(0, BUSH_WEIGHTS.size() - 1)]
			var jitter_a := rng.randf_range(0.65, 1.15)
			var jitter_b := rng.randf_range(0.85, 1.10)
			var yaw_jitter := rng.randf_range(0.0, TAU)
			var tint := Color(rng.randf_range(0.82, 1.02), rng.randf_range(0.86, 1.04), rng.randf_range(0.76, 0.96))
			var wx := origin.x + lx
			var wz := origin.z + lz
			var keep_out := spawn_clearance - 1.5
			if wx * wx + wz * wz < keep_out * keep_out:
				continue
			if _poi_blocked(wx, wz, _bush_radii[variant] * jitter_a + 0.25):
				continue
			var grove := grove_at(wx, wz)
			var p := 0.025 + 0.13 * grove + 0.05 * smoothstep(0.25, 0.70, _meadow.get_noise_2d(wx, wz))
			# The road-verge boost below tops out at 0.32; reject cheaply above that.
			if roll > maxf(p, 0.32):
				continue
			_sample_grid(grid, lx, lz, s)
			if s[2] < 4.2:
				continue
			# Low shrubs hug the road verge (kept off the asphalt shoulder).
			if s[2] < 10.0:
				p = maxf(p, 0.20 + 0.10 * grove)
			if roll > p:
				continue
			if s[3] < 1.9 or s[4] < stream_clearance - 0.4 or s[5] > 0.0:
				continue
			if s[0] > 7.6 or s[1] < 0.87:
				continue
			var basis := Basis(Vector3.UP, yaw_jitter).scaled(Vector3(jitter_a, jitter_a * jitter_b, jitter_a))
			bushes[variant].append(Transform3D(basis, Vector3(lx, s[0] - 0.04, lz)))
			bush_cols[variant].append(tint)


func _scatter_roadside_grass(key: Vector2i, grid: Dictionary, origin: Vector3, grasses: Array[Transform3D], grass_cols: Array[Color]) -> void:
	# Grass clusters along both verges: candidates only pay for the grid sample
	# when near the street, so the rest of the chunk stays cheap.
	var rng := make_rng(key, 41)
	var cs := _terrain.chunk_size
	var n := int(ceil(cs / grass_cluster_cell))
	var s := _sample
	for iz in n:
		for ix in n:
			var lx := (float(ix) + rng.randf()) * grass_cluster_cell
			var lz := (float(iz) + rng.randf()) * grass_cluster_cell
			if lx >= cs or lz >= cs:
				continue
			var roll := rng.randf()
			var tuft_count := rng.randi_range(2, 4)
			var wx := origin.x + lx
			var wz := origin.z + lz
			var keep_out := spawn_clearance - 3.0
			if wx * wx + wz * wz < keep_out * keep_out:
				continue
			if _poi_blocked(wx, wz, _grass_radius * 2.0 + 0.2):
				continue
			_sample_grid(grid, lx, lz, s)
			var rd := s[2]
			if rd < 4.6 or rd > 11.5:
				continue
			if roll > 0.80 - 0.35 * smoothstep(4.6, 11.5, rd):
				continue
			if s[3] < 2.0 or s[4] < stream_clearance - 0.8 or s[5] > 0.0 or s[0] > 7.0:
				continue
			for k in tuft_count:
				var a := rng.randf_range(0.0, TAU)
				var r := rng.randf_range(0.0, 1.3)
				var tlx := lx + cos(a) * r
				var tlz := lz + sin(a) * r
				if tlx < 0.0 or tlz < 0.0 or tlx > cs or tlz > cs:
					continue
				var gs := rng.randf_range(1.1, 2.0)
				var twx := origin.x + tlx
				var twz := origin.z + tlz
				if twx * twx + twz * twz < keep_out * keep_out:
					continue
				if _poi_blocked(twx, twz, _grass_radius * gs + 0.2):
					continue
				_sample_grid(grid, tlx, tlz, s)
				if s[2] < 4.4 or s[3] < 1.9 or s[4] < 5.2 or s[5] > 0.0 or s[1] < 0.855:
					continue
				grasses.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)).scaled(Vector3(gs, gs, gs)),
					Vector3(tlx, s[0] - 0.02, tlz)))
				grass_cols.append(_grass_tint(rng))


func _grass_tint(rng: RandomNumberGenerator) -> Color:
	return Color(rng.randf_range(0.88, 1.10), rng.randf_range(0.92, 1.10), rng.randf_range(0.70, 0.92))


func _add_multimesh(root: Node3D, node_name: String, mesh: Mesh, xforms: Array, colors: Array,
		cast_shadow: bool, view_range: float) -> MultiMeshInstance3D:
	if xforms.is_empty() or mesh == null:
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = colors.size() == xforms.size()
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
		if mm.use_colors:
			mm.set_instance_color(i, colors[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow \
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.visibility_range_end = view_range
	mmi.visibility_range_end_margin = 12.0
	mmi.extra_cull_margin = 1.5
	root.add_child(mmi)
	_prop_count += xforms.size()
	return mmi
