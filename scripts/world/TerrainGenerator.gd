class_name TerrainGenerator
extends Node3D
## Endless procedural terrain streamed in chunks around the player.
##
## Each chunk is a 96 m x 96 m grid of 25 x 25 vertices (24 x 24 quads, 1,152
## triangles) sampled from FastNoiseLite in world space, so neighbouring chunks
## share exactly the same edge vertices, heights and normals (no seams).
## Chunks are generated on the fly inside `load_radius` chunks of the follow
## target (the active camera by default), giving a 480 m x 480 m world around
## the player, and despawned once they are further than `unload_radius` chunks
## away (hysteresis avoids thrashing at borders).
##
## Terrain shape is gentle rolling hills so open-country riding stays relaxed.
## Two path networks are carved into it:
##  - Mud trails: winding single-track lines from the zero contour of a warped
##    low-frequency noise field (valley-biased), sunk slightly into the ground
##    with a wide shoulder blend; the field and its gradient go in UV for the
##    shader's mud ribbon.
##  - Street roads: long, broader loops from a second, lower-frequency warped
##    contour field, graded much flatter than the hills, with the centreline
##    anchored through the spawn pad, pushed away from streams and laid over
##    them where they still meet (dry causeway). The field and gradient go in
##    CUSTOM0 for the shader's asphalt ribbon.
##
## Height/trail/road fields are evaluated analytically on the main thread for
## `height_at`, `water_depth_at`, `surface_at` and friends, matching the mesh.
##
## The heavy part (noise sampling, mesh arrays and the ConcavePolygonShape3D
## collision shape) runs on a background worker thread; the main thread only
## builds the ArrayMesh and nodes when a chunk result arrives. The chunk under
## the target is built synchronously on start and after a long teleport so the
## player never drops through the world while streaming catches up.

@export_group("Streaming")
## Node to keep chunks centred on. Empty = follow the active camera (works on
## foot and while riding).
@export var follow_target: NodePath
## Side length of one chunk, in metres.
@export var chunk_size: float = 96.0
## Vertices per chunk side (25 -> 24 x 24 quads, 1,152 triangles, 4 m cells).
@export var chunk_resolution: int = 25
## Chunks kept loaded around the target chunk (Chebyshev radius).
@export var load_radius: int = 2
## Chunks further than this from the target chunk are despawned (>= load_radius).
@export var unload_radius: int = 3

@export_group("World")
## Seed for the heightfield. 0 = random every launch (printed to the log).
@export var terrain_seed: int = 0
## Radius of the flat spawn pad around the origin, in metres.
@export var flat_radius: float = 8.0
## Distance at which the pad blends fully into the natural terrain, in metres.
@export var flat_blend: float = 18.0

@export_group("Shape")
## Lowest allowed terrain height (kept above the bike's fall limit).
@export var min_height: float = -2.0
## Highest allowed terrain height.
@export var max_height: float = 12.0
## Amplitude of the large hills (broad, gentle swells).
@export var hill_amplitude: float = 5.0
## Spatial frequency of the large hills.
@export var hill_frequency: float = 0.014
## Amplitude of the gentle rolling hills.
@export var rolling_amplitude: float = 0.45
## Spatial frequency of the rolling hills.
@export var rolling_frequency: float = 0.032
## Amplitude of small surface bumps.
@export var detail_amplitude: float = 0.03
## Spatial frequency of the small surface bumps.
@export var detail_frequency: float = 0.08

@export_group("Trails")
## Generate the winding mud single-track trail network.
@export var trails_enabled: bool = true
## Spatial frequency of the route noise whose zero contour becomes the trails.
@export var trail_frequency: float = 0.0085
## Meander amount of the domain warp, in metres (small = straighter trails).
@export var trail_warp_amount: float = 3.0
## Spatial frequency of the warp noise.
@export var trail_warp_frequency: float = 0.012
## Pulls trails into valleys and lowlands (0 = everywhere equally, larger =
## stronger; negative would favour ridgelines and peaks).
@export var trail_valley_bias: float = 1.4
## Half width of the carved trail and its mud ribbon, in metres.
@export var trail_half_width: float = 1.7
## Distance over which the carve blends back into the hillside, in metres.
@export var trail_shoulder: float = 7.0
## How far the trail is sunk below the surrounding ground, in metres.
@export var trail_depth: float = 0.5

@export_group("Roads")
## Generate the street-road loop network (long, gentle curves).
@export var roads_enabled: bool = true
## Spatial frequency of the road route noise whose zero contour becomes roads.
@export var road_frequency: float = 0.0046
## Meander amount of the road domain warp, in metres (small = straighter roads).
@export var road_warp_amount: float = 2.5
## Spatial frequency of the road warp noise.
@export var road_warp_frequency: float = 0.010
## Pulls roads toward valleys and lowlands (0 = everywhere equally).
@export var road_valley_bias: float = 0.25
## Half width of the carved road and its asphalt ribbon, in metres.
@export var road_half_width: float = 3.0
## Distance over which the road grade blends back into the hillside, in metres.
@export var road_shoulder: float = 16.0
## How far the road surface sits below its graded height, in metres.
@export var road_depth: float = 0.25
## Fraction of the large hills kept in the road's graded height (rest cut/fill).
@export var road_grade_hills: float = 0.16
## Fraction of the rolling hills kept in the road's graded height.
@export var road_grade_rolling: float = 0.04
## A street is anchored to pass through the spawn pad; the road field is pulled
## toward zero at the origin inside roughly this radius, in metres.
@export var road_spawn_anchor_radius: float = 28.0
## Strength of the field bump that pushes roads away from streams.
@export var road_stream_avoid: float = 0.55
## Width of the stream-avoidance bump, in metres.
@export var road_stream_avoid_width: float = 9.0
## Ramp length outside a stream corridor over which a crossing road climbs to
## the dry causeway height (gentle grade instead of a steep hump), in metres.
@export var road_stream_ramp: float = 28.0

@export_group("Water")
## Master switch for all water: separate rivers and isolated ponds.
@export var streams_enabled: bool = true
## Generate long, gently meandering rivers running across the world.
@export var rivers_enabled: bool = true
## Distance between parallel rivers, in metres (spawn sits between two).
@export var river_spacing: float = 190.0
## Mean half width of a river channel, in metres (total width about twice).
@export var stream_half_width: float = 4.1
## Gentle width variation along a river, in metres.
@export var stream_half_width_variation: float = 0.65
## Width of the bank blend from channel edge back to open ground, in metres.
@export var stream_bank_width: float = 7.0
## Shallowest water depth, in metres.
@export var stream_depth_min: float = 0.35
## Deepest water depth, in metres.
@export var stream_depth_max: float = 0.60
## Height of the bumps on the riverbed, in metres (kept below the water surface).
@export var stream_bed_bump: float = 0.06
## Smallest vertical gap from the surrounding main ground down to the water
## surface, in metres (2 in ~ 0.05 m). The water sits slightly recessed below
## the bank instead of flush with the terrain.
@export var water_gap_min: float = 0.05
## Largest vertical gap from the main ground down to the water surface, in
## metres (5 in ~ 0.13 m). Each river/pond picks a value in this range.
@export var water_gap_max: float = 0.13
## Keep water at least this far from the spawn pad, in metres.
@export var stream_spawn_clearance: float = 45.0
## Gentle sideways swing of a river centreline, in metres.
@export var river_meander: float = 12.0
## Spatial frequency of the river meander (small = long lazy bends).
@export var river_meander_frequency: float = 0.005
## Generate separate round ponds scattered between the rivers.
@export var ponds_enabled: bool = true
## Grid cell size for pond placement, in metres (one pond chance per cell).
@export var pond_cell_size: float = 110.0
## Chance a pond cell has a pond, 0..1.
@export_range(0.0, 1.0, 0.01) var pond_chance: float = 0.55
## Smallest pond radius, in metres.
@export var pond_radius_min: float = 7.0
## Largest pond radius, in metres.
@export var pond_radius_max: float = 14.0
## Shallowest pond depth, in metres.
@export var pond_depth_min: float = 0.40
## Deepest pond depth, in metres.
@export var pond_depth_max: float = 0.60
## Keep pond centres at least this far from spawn, in metres.
@export var pond_spawn_clearance: float = 70.0

@export_group("Look")
## Grass on low, flatter ground.
@export var grass_color: Color = Color(0.20, 0.29, 0.12)
## Dirt on higher ground and on the trails.
@export var dirt_color: Color = Color(0.40, 0.34, 0.23)
## Cliff rock on steep slopes.
@export var rock_color: Color = Color(0.42, 0.39, 0.34)
## Thin snow caps on the highest, flatter peaks.
@export var snow_color: Color = Color(0.92, 0.93, 0.96)
## Street asphalt.
@export var road_color: Color = Color(0.19, 0.20, 0.22)
## Worn centre stripe on the street.
@export var road_line_color: Color = Color(0.72, 0.70, 0.62)
## Wet mud on the off-road trails.
@export var mud_color: Color = Color(0.20, 0.14, 0.085)
## Terrain mesh vertex flag on every chunk body (for surface queries).
@export var chunk_meta_key: String = "terrain_chunk"

const TERRAIN_SHADER: Shader = preload("res://assets/world/terrain.gdshader")
const WATER_SHADER: Shader = preload("res://assets/world/water.gdshader")
# CC0 PolyHaven ground textures (assets/cc0/polyhaven/tex, 512 px).
const TEX_GRASS: Texture2D = preload("res://assets/cc0/polyhaven/tex/grass.jpg")
const TEX_DIRT: Texture2D = preload("res://assets/cc0/polyhaven/tex/forest_floor.jpg")
const TEX_ROCK: Texture2D = preload("res://assets/cc0/polyhaven/tex/rock.jpg")
const TEX_MUD: Texture2D = preload("res://assets/cc0/polyhaven/tex/mud_trail.jpg")
const TEX_WET: Texture2D = preload("res://assets/cc0/polyhaven/tex/mud_wet.jpg")
const TEX_ASPHALT: Texture2D = preload("res://assets/cc0/polyhaven/tex/asphalt.jpg")

# Noise set slots (see _make_noise_set).
const _N_ROLLING := 0
const _N_HILLS := 1
const _N_DETAIL := 2
const _N_ROUTE := 3
const _N_WARP_X := 4
const _N_WARP_Z := 5
const _N_ROAD_ROUTE := 6
const _N_ROAD_WARP_X := 7
const _N_ROAD_WARP_Z := 8

## Seed actually used for the terrain (after resolving 0 = random).
var active_seed: int = 0

var _main_noise: Array[FastNoiseLite] = []
## Road field value at the origin without the spawn anchor (subtracted near
## spawn so a street always passes through the flat starting pad).
var _road_anchor: float = 0.0
var _material: ShaderMaterial
var _water_material: ShaderMaterial
var _chunks: Dictionary = {}      # Vector2i -> StaticBody3D
## Vector2i -> per-vertex mesh fields of the loaded chunk (heights, normal_y,
## road/mud/stream distance, water depth) for cheap deterministic prop scatter.
var _prop_grids: Dictionary = {}
var _requested: Dictionary = {}   # Vector2i -> true (queued on worker / in flight)
var _last_target_chunk: Vector2i
var _target: Node3D = null

# Worker thread state (guarded by _mutex; _requests/_results hand off jobs).
var _thread := Thread.new()
var _mutex := Mutex.new()
var _sem := Semaphore.new()
var _requests: Array[Vector2i] = []
var _results: Array[Dictionary] = []
var _quit: bool = false
var _worker_ok: bool = true
var _worker_built: int = 0


func _ready() -> void:
	add_to_group("terrain_generator")
	assert(chunk_size > 0.0 and chunk_resolution >= 2, "TerrainGenerator: chunk_size must be > 0 and chunk_resolution >= 2.")
	unload_radius = maxi(unload_radius, load_radius)
	active_seed = terrain_seed if terrain_seed != 0 else randi_range(1, 2147483646)
	print("Terrain seed: %d" % active_seed)
	_main_noise = _make_noise_set(active_seed)
	_road_anchor = _compute_road_anchor(_main_noise)
	_material = _make_material()
	_water_material = _make_water_material()
	if not follow_target.is_empty():
		_target = get_node_or_null(follow_target)
	_last_target_chunk = _target_chunk()
	_ensure_chunk_now(_last_target_chunk)
	var err := _thread.start(_worker_loop)
	if err != OK:
		push_error("TerrainGenerator: could not start worker thread (error %d)." % err)
		_worker_ok = false


func _exit_tree() -> void:
	if _thread.is_started():
		_mutex.lock()
		_quit = true
		_requests.clear()
		_mutex.unlock()
		_sem.post()
		_thread.wait_to_finish()


func _process(_delta: float) -> void:
	_collect_results()
	var tc := _target_chunk()
	if tc != _last_target_chunk:
		# A long jump (reset / teleport) needs ground under the target right away.
		if maxi(absi(tc.x - _last_target_chunk.x), absi(tc.y - _last_target_chunk.y)) > 1:
			_ensure_chunk_now(tc)
		_last_target_chunk = tc
	_unload_far(tc)
	_request_missing(tc)


## Terrain height at world position (x, z), including trail carving, in metres.
func height_at(x: float, z: float) -> float:
	return _height_at_noise(x, z, _main_noise)


## Heightfield normal at world position (x, z).
func normal_at(x: float, z: float) -> Vector3:
	var e := _cell_size()
	var hl := height_at(x - e, z)
	var hr := height_at(x + e, z)
	var hd := height_at(x, z - e)
	var hu := height_at(x, z + e)
	return Vector3(hl - hr, 2.0 * e, hd - hu).normalized()


## Interpolated height of the rendered terrain mesh at world (x, z): the
## 4 m grid vertex heights (identical to height_at at grid points) sampled on
## the mesh's own triangles. Pure function of the noise, independent of which
## chunks happen to be loaded.
func mesh_height_at(x: float, z: float) -> float:
	var cell := _cell_size()
	var fx := x / cell
	var fz := z / cell
	var ix := floori(fx)
	var iz := floori(fz)
	var tx := fx - float(ix)
	var tz := fz - float(iz)
	var x0 := float(ix) * cell
	var z0 := float(iz) * cell
	var h00 := height_at(x0, z0)
	var h10 := height_at(x0 + cell, z0)
	var h01 := height_at(x0, z0 + cell)
	var h11 := height_at(x0 + cell, z0 + cell)
	if tx + tz <= 1.0:
		return h00 + (h10 - h00) * tx + (h01 - h00) * tz
	return h11 + (h01 - h11) * (1.0 - tx) + (h10 - h11) * (1.0 - tz)


## Rough distance in metres from (x, z) to the nearest mud-trail centreline
## (|route field| / |gradient|). Large when far from any trail.
func trail_distance(x: float, z: float) -> float:
	if not trails_enabled:
		return INF
	return _trail_distance_noise(x, z, _main_noise)


## Alias for trail_distance with the gameplay surface name.
func mud_distance(x: float, z: float) -> float:
	return trail_distance(x, z)


## Rough distance in metres from (x, z) to the nearest street-road centreline
## (|route field| / |gradient|). INF when roads are disabled.
func road_distance(x: float, z: float) -> float:
	if not roads_enabled:
		return INF
	return _road_distance_noise(x, z, _main_noise, _road_anchor)


## Unit tangent (x, z) of the street-road centreline nearest to (x, z), or
## Vector2.ZERO when roads are disabled.
func road_direction_at(x: float, z: float) -> Vector2:
	if not roads_enabled:
		return Vector2.ZERO
	const E := 1.0
	var gx := (_road_at(x + E, z, _main_noise, _road_anchor) - _road_at(x - E, z, _main_noise, _road_anchor)) / (2.0 * E)
	var gz := (_road_at(x, z + E, _main_noise, _road_anchor) - _road_at(x, z - E, _main_noise, _road_anchor)) / (2.0 * E)
	var g := Vector2(gx, gz)
	if g.length_squared() < 0.000001:
		return Vector2.ZERO
	return Vector2(-g.y, g.x).normalized()


## Gameplay surface at (x, z): "road", "mud", or "grass". Roads win where a
## road and a mud trail overlap (the road is laid over the trail).
func surface_at(x: float, z: float) -> String:
	if roads_enabled and road_distance(x, z) <= road_half_width:
		return "road"
	if trails_enabled and trail_distance(x, z) <= trail_half_width:
		return "mud"
	return "grass"


## Distance in metres from (x, z) to the nearest water body: perpendicular
## distance to a river centreline or radial distance to a pond centre.
## INF when all water is disabled.
func stream_distance(x: float, z: float) -> float:
	if not streams_enabled:
		return INF
	return _stream_info(x, z, _hill_smooth_t(x, z, _main_noise), _main_noise).x


## Which water feature is nearest to (x, z): "river", "pond", or "" when
## all water is disabled.
func water_kind_at(x: float, z: float) -> String:
	if not streams_enabled:
		return ""
	var best_signed := 1.0e9
	var kind := ""
	if rivers_enabled:
		var r := _river_info(x, z, _main_noise)
		best_signed = r.x - r.y
		kind = "river"
	if ponds_enabled:
		var p := _pond_info(x, z, _main_noise)
		if p.x < 1.0e8 and p.x - p.y < best_signed:
			kind = "pond"
	return kind


## Signed distance in metres from (x, z) to the nearest water shoreline:
## positive on dry land, negative in the water, INF when water is disabled.
func shore_distance_at(x: float, z: float) -> float:
	if not streams_enabled:
		return INF
	var s := _stream_info(x, z, _hill_smooth_t(x, z, _main_noise), _main_noise)
	if s.x >= 1.0e8:
		return INF
	return s.x - s.y


## Water surface height of the nearest water body at (x, z), in metres.
func stream_water_level_at(x: float, z: float) -> float:
	if not streams_enabled:
		return -INF
	var s := _stream_info(x, z, _hill_smooth_t(x, z, _main_noise), _main_noise)
	if s.x >= 1.0e8:
		return -INF
	return s.w


## Depth of water (metres) at world position (x, z); 0 on dry ground. The
## water surface is the stream's fixed level, the bed is the carved terrain.
func water_depth_at(x: float, z: float) -> float:
	if not streams_enabled:
		return 0.0
	var hill_t := _hill_smooth_t(x, z, _main_noise)
	var s := _stream_info(x, z, hill_t, _main_noise)
	if s.x >= s.y + stream_bank_width:
		return 0.0
	var h := _height_at_noise(x, z, _main_noise)
	return maxf(0.0, s.w - h)


## Depth of water at a world position (uses x/z only).
func water_depth_at_pos(pos: Vector3) -> float:
	return water_depth_at(pos.x, pos.z)


## Chunk grid coordinates containing a world position.
func chunk_coords_at(pos: Vector3) -> Vector2i:
	return Vector2i(floori(pos.x / chunk_size), floori(pos.z / chunk_size))


## Number of chunks currently streamed in.
func chunk_count() -> int:
	return _chunks.size()


## Keys (chunk grid coordinates) of the chunks currently loaded.
func loaded_chunk_keys() -> Array[Vector2i]:
	var keys: Array[Vector2i] = []
	for key in _chunks:
		keys.append(key)
	return keys


## True when the chunk for `key` is currently in the scene.
func is_chunk_loaded(key: Vector2i) -> bool:
	return _chunks.has(key)


## Chunk body (StaticBody3D) for `key`, or null when not loaded.
func get_chunk(key: Vector2i) -> StaticBody3D:
	return _chunks.get(key) as StaticBody3D


## How many chunks have been built on the background worker thread so far.
func chunks_built_on_worker() -> int:
	_mutex.lock()
	var n := _worker_built
	_mutex.unlock()
	return n


func _target_position() -> Vector3:
	if _target != null and is_instance_valid(_target):
		return _target.global_position
	if is_inside_tree():
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			return cam.global_position
	return global_position


func _target_chunk() -> Vector2i:
	return chunk_coords_at(_target_position())


func _collect_results() -> void:
	_mutex.lock()
	var results := _results
	_results = []
	_mutex.unlock()
	if results.is_empty():
		return
	var tc := _target_chunk()
	for data in results:
		var key: Vector2i = data["key"]
		_requested.erase(key)
		if _chunks.has(key):
			continue
		if maxi(absi(key.x - tc.x), absi(key.y - tc.y)) > unload_radius:
			continue
		_instantiate_chunk(data)


func _request_missing(tc: Vector2i) -> void:
	var missing: Array[Vector2i] = []
	for dz in range(-load_radius, load_radius + 1):
		for dx in range(-load_radius, load_radius + 1):
			var key := Vector2i(tc.x + dx, tc.y + dz)
			if _chunks.has(key) or _requested.has(key):
				continue
			missing.append(key)
	if missing.is_empty():
		return
	missing.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - tc).length_squared() < (b - tc).length_squared())
	if not _worker_ok:
		for key in missing:
			_ensure_chunk_now(key)
		return
	_mutex.lock()
	for key in missing:
		_requested[key] = true
		_requests.append(key)
	_mutex.unlock()
	for i in missing.size():
		_sem.post()


func _unload_far(tc: Vector2i) -> void:
	for key: Vector2i in _chunks.keys():
		if maxi(absi(key.x - tc.x), absi(key.y - tc.y)) > unload_radius:
			var body: StaticBody3D = _chunks[key]
			_chunks.erase(key)
			_prop_grids.erase(key)
			remove_child(body)
			body.queue_free()


## Builds and adds the chunk for `key` on the calling (main) thread right now.
func _ensure_chunk_now(key: Vector2i) -> void:
	if _chunks.has(key):
		return
	var data := _build_chunk_data(key.x, key.y, _main_noise, _road_anchor)
	_instantiate_chunk(data)


func _instantiate_chunk(data: Dictionary) -> void:
	var key: Vector2i = data["key"]
	if _chunks.has(key):
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = data["verts"]
	arrays[Mesh.ARRAY_NORMAL] = data["normals"]
	arrays[Mesh.ARRAY_TEX_UV] = data["uvs"]
	arrays[Mesh.ARRAY_TEX_UV2] = data["uv2"]
	arrays[Mesh.ARRAY_CUSTOM0] = data["custom0"]
	arrays[Mesh.ARRAY_INDEX] = data["indices"]
	var mesh := ArrayMesh.new()
	# CUSTOM0 is RGBA float: road route field (x), gradient magnitude (y).
	var mesh_flags := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, mesh_flags)
	mesh.surface_set_material(0, _material)

	var body := StaticBody3D.new()
	body.name = "Chunk_%d_%d" % [key.x, key.y]
	body.position = data["origin"]
	body.collision_layer = 1
	body.collision_mask = 0
	body.set_meta(chunk_meta_key, true)
	add_child(body)

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "Mesh"
	mesh_instance.mesh = mesh
	body.add_child(mesh_instance)

	var water_indices: PackedInt32Array = data["water_indices"]
	if water_indices.size() > 0:
		var water_arrays := []
		water_arrays.resize(Mesh.ARRAY_MAX)
		water_arrays[Mesh.ARRAY_VERTEX] = data["water_verts"]
		water_arrays[Mesh.ARRAY_TEX_UV] = data["water_uvs"]
		water_arrays[Mesh.ARRAY_INDEX] = water_indices
		var water_mesh := ArrayMesh.new()
		water_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, water_arrays)
		water_mesh.surface_set_material(0, _water_material)
		var water_instance := MeshInstance3D.new()
		water_instance.name = "Water"
		water_instance.mesh = water_mesh
		water_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		body.add_child(water_instance)

	var collider := CollisionShape3D.new()
	collider.name = "Collision"
	collider.shape = data["shape"]
	body.add_child(collider)

	_store_prop_grid(key, arrays)
	_chunks[key] = body


## Caches the chunk's per-vertex placement fields (local space, res x res) so
## props can query heights, slope, road / mud / stream distance and water depth
## without re-running the full terrain evaluation per candidate point. Road and
## mud store the raw route field + gradient (absolute) exactly as the terrain
## shader receives them via CUSTOM0 / UV, so sampling can reproduce the shader's
## |field| / |gradient| distance on the rendered triangles.
func _store_prop_grid(key: Vector2i, arrays: Array) -> void:
	var res := maxi(2, chunk_resolution)
	var count := res * res
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var custom0: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	var heights := PackedFloat32Array()
	var normal_y := PackedFloat32Array()
	var road_f := PackedFloat32Array()
	var road_g := PackedFloat32Array()
	var mud_f := PackedFloat32Array()
	var mud_g := PackedFloat32Array()
	var stream_h := PackedFloat32Array()
	var stream_d := PackedFloat32Array()
	for arr: PackedFloat32Array in [heights, normal_y, road_f, road_g, mud_f, mud_g, stream_h, stream_d]:
		arr.resize(count)
	var road_on: bool = roads_enabled and road_half_width > 0.001
	var trail_on: bool = trails_enabled and trail_half_width > 0.001
	for v in count:
		heights[v] = verts[v].y
		normal_y[v] = normals[v].y
		road_f[v] = custom0[v * 4] if road_on else 1e6
		road_g[v] = custom0[v * 4 + 1] if road_on else 1.0
		mud_f[v] = uvs[v].x if trail_on else 1e6
		mud_g[v] = uvs[v].y if trail_on else 1.0
		stream_h[v] = uv2[v].x
		stream_d[v] = uv2[v].y
	_prop_grids[key] = {
		"res": res,
		"cell": chunk_size / float(res - 1),
		"heights": heights,
		"normal_y": normal_y,
		"road_f": road_f,
		"road_g": road_g,
		"mud_f": mud_f,
		"mud_g": mud_g,
		"stream_h": stream_h,
		"stream_d": stream_d,
	}


## Per-vertex placement fields for a loaded chunk, or an empty Dictionary when
## the chunk is not loaded. Read-only: shared with the terrain generator.
func get_chunk_prop_grid(key: Vector2i) -> Dictionary:
	return _prop_grids.get(key, {}) as Dictionary


func _worker_loop() -> void:
	# The worker owns its own noise instances; FastNoiseLite is never shared
	# between threads.
	var noise := _make_noise_set(active_seed)
	var road_anchor := _compute_road_anchor(noise)
	while true:
		_sem.wait()
		_mutex.lock()
		if _quit:
			_requests.clear()
			_mutex.unlock()
			break
		if _requests.is_empty():
			_mutex.unlock()
			continue
		var key: Vector2i = _requests.pop_front()
		_mutex.unlock()
		var data := _build_chunk_data(key.x, key.y, noise, road_anchor)
		_mutex.lock()
		_results.append(data)
		_worker_built += 1
		_mutex.unlock()


## Samples one chunk's mesh arrays and collision shape. Runs on the worker
## thread (or on the main thread for the immediate spawn / teleport chunk).
##
## The height/trail/road fields are sampled on an extended grid with a 2-cell
## border so field gradients and vertex normals are central differences of the
## exact same world-space grid values across chunk borders (seamless edges).
func _build_chunk_data(cx: int, cz: int, noise: Array[FastNoiseLite], road_anchor: float) -> Dictionary:
	var res := maxi(2, chunk_resolution)
	var cells := res - 1
	var cell := chunk_size / float(cells)
	var origin := Vector3(float(cx) * chunk_size, 0.0, float(cz) * chunk_size)

	const PAD := 2
	var gside := res + 4
	var npts := gside * gside
	var hills_h := PackedFloat32Array()
	var rolling_h := PackedFloat32Array()
	var detail_h := PackedFloat32Array()
	var fields := PackedFloat32Array()
	var road_fields := PackedFloat32Array()
	var heights := PackedFloat32Array()
	var grads := PackedFloat32Array()
	var road_grads := PackedFloat32Array()
	var sinfo := PackedVector4Array()  # (stream dist, half width, depth, water level)
	hills_h.resize(npts)
	rolling_h.resize(npts)
	detail_h.resize(npts)
	fields.resize(npts)
	road_fields.resize(npts)
	heights.resize(npts)
	grads.resize(npts)
	grads.fill(1.0)
	road_grads.resize(npts)
	road_grads.fill(1.0)
	sinfo.resize(npts)

	# Pass 1: base terrain components, stream info, mud trail field and road
	# field on the extended grid.
	for gz in gside:
		var wz := origin.z + chunk_size * float(gz - PAD) / float(cells)
		for gx in gside:
			var wx := origin.x + chunk_size * float(gx - PAD) / float(cells)
			var idx := gz * gside + gx
			var hill_t := _hill_smooth_t(wx, wz, noise)
			hills_h[idx] = hill_t * hill_amplitude
			rolling_h[idx] = noise[_N_ROLLING].get_noise_2d(wx, wz) * rolling_amplitude
			detail_h[idx] = noise[_N_DETAIL].get_noise_2d(wx, wz) * detail_amplitude
			fields[idx] = _route_field(wx, wz, hill_t, noise) if trails_enabled else 1.0
			sinfo[idx] = _stream_info(wx, wz, hill_t, noise)
			road_fields[idx] = _road_field(wx, wz, hill_t, sinfo[idx].x, noise, road_anchor) if roads_enabled else 1.0

	# Pass 2: carve the mud trails, then the stream channels, then the roads
	# (roads win over streams = dry causeway), blend the flat spawn pad, and
	# store heights and field gradient magnitudes for every point that has
	# grid neighbours.
	for gz in range(1, gside - 1):
		var wz := origin.z + chunk_size * float(gz - PAD) / float(cells)
		for gx in range(1, gside - 1):
			var wx := origin.x + chunk_size * float(gx - PAD) / float(cells)
			var idx := gz * gside + gx
			var h_raw: float = hills_h[idx] + rolling_h[idx] + detail_h[idx]
			var h := h_raw
			if trails_enabled:
				var fx := (fields[idx + 1] - fields[idx - 1]) / (2.0 * cell)
				var fz := (fields[idx + gside] - fields[idx - gside]) / (2.0 * cell)
				var grad := sqrt(fx * fx + fz * fz)
				grads[idx] = grad
				var dist := absf(fields[idx]) / maxf(grad, 0.0001)
				var carve := 1.0 - smoothstep(trail_half_width, trail_shoulder, dist)
				if carve > 0.0:
					# Graded trail height: hills eased to 85 %, rolling hills to
					# 50 %, no small bumps, sunk by trail_depth. min() keeps the
					# trail below the local ground even inside dips; the wide
					# shoulder blends the cut back in with gentle banks.
					var h_graded := hills_h[idx] * 0.85 + rolling_h[idx] * 0.5
					var target := minf(h_graded - trail_depth, h_raw - trail_depth * 0.5)
					h = lerpf(h_raw, target, carve)
			h = _carve_stream(h, h_raw, detail_h[idx], sinfo[idx])
			if roads_enabled:
				var rfx := (road_fields[idx + 1] - road_fields[idx - 1]) / (2.0 * cell)
				var rfz := (road_fields[idx + gside] - road_fields[idx - gside]) / (2.0 * cell)
				var rgrad := sqrt(rfx * rfx + rfz * rfz)
				road_grads[idx] = rgrad
				var rdist := absf(road_fields[idx]) / maxf(rgrad, 0.0001)
				var rcarve := 1.0 - smoothstep(road_half_width, road_shoulder, rdist)
				if rcarve > 0.0:
					# Roads are graded much flatter than the hills and carry no
					# small bumps; shoulder blends back into trail/stream/raw.
					var road_h := hills_h[idx] * road_grade_hills \
						+ rolling_h[idx] * road_grade_rolling - road_depth
					# Dry causeway: across a stream corridor the road sits above
					# the water level and eases back to its normal grade over a
					# road shoulder on either side of the banks.
					var s_cross: Vector4 = sinfo[idx]
					if streams_enabled:
						var lift_start := s_cross.y + stream_bank_width * 0.9
						var ramp := maxf(road_stream_ramp, road_shoulder)
						if s_cross.x < lift_start + ramp:
							var cross_t := 1.0 - smoothstep(lift_start, lift_start + ramp, s_cross.x)
							road_h = lerpf(road_h, maxf(road_h, s_cross.w + 0.30), cross_t)
					h = lerpf(h, road_h, rcarve)
			var d := Vector2(wx, wz).length()
			if d < flat_blend:
				h *= smoothstep(flat_radius, flat_blend, d)
			heights[idx] = clampf(h, min_height, max_height)

	# Pass 3: build the chunk's own vertices, normals, trail UVs, stream UV2s
	# and the road field in CUSTOM0 (RGBA float).
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var custom0 := PackedFloat32Array()
	verts.resize(res * res)
	normals.resize(res * res)
	uvs.resize(res * res)
	uv2.resize(res * res)
	custom0.resize(res * res * 4)
	for iz in res:
		var gz := iz + PAD
		for ix in res:
			var gx := ix + PAD
			var idx := gz * gside + gx
			var lx := chunk_size * float(ix) / float(cells)
			var lz := chunk_size * float(iz) / float(cells)
			var v := iz * res + ix
			verts[v] = Vector3(lx, heights[idx], lz)
			var hl := heights[idx - 1]
			var hr := heights[idx + 1]
			var hd := heights[idx - gside]
			var hu := heights[idx + gside]
			normals[v] = Vector3(hl - hr, 2.0 * cell, hd - hu).normalized()
			# UV.x = mud trail field value, UV.y = its gradient magnitude (m^-1).
			uvs[v] = Vector2(fields[idx], grads[idx])
			# UV2.x = water level minus ground height (m; positive under water,
			# 0 at the waterline, large negative on dry ground far from streams).
			# UV2.y = distance from the stream centreline in metres.
			var s: Vector4 = sinfo[idx]
			if streams_enabled and s.x < s.y + stream_bank_width + 0.75:
				uv2[v] = Vector2(s.w - heights[idx], s.x)
			else:
				uv2[v] = Vector2(-50.0, 50.0)
			# CUSTOM0 = (road field value, road gradient magnitude, 0, 0).
			custom0[v * 4] = road_fields[idx]
			custom0[v * 4 + 1] = road_grads[idx]

	var indices := PackedInt32Array()
	indices.resize(cells * cells * 6)
	var k := 0
	for iz in cells:
		for ix in cells:
			var v00 := iz * res + ix
			var v10 := v00 + 1
			var v01 := v00 + res
			var v11 := v01 + 1
			# Clockwise seen from above -> front face points up (+Y).
			indices[k] = v00
			indices[k + 1] = v10
			indices[k + 2] = v01
			indices[k + 3] = v10
			indices[k + 4] = v11
			indices[k + 5] = v01
			k += 6

	# Collision shape uses the exact same triangles as the rendered mesh.
	var faces := PackedVector3Array()
	faces.resize(indices.size())
	for i in indices.size():
		faces[i] = verts[indices[i]]
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)

	# Water surface: a sheet at each stream's water level over the grid cells
	# that touch the channel (inside its lip). The bowl terrain rises through
	# the water level inside the lip, so the visible waterline is where the
	# sheet meets the carved bank, a few cm below the surrounding ground.
	# UV.x = water depth (m) for shore fade, UV.y = distance / half width.
	var water_verts := PackedVector3Array()
	var water_uvs := PackedVector2Array()
	var water_indices := PackedInt32Array()
	if streams_enabled:
		var remap := PackedInt32Array()
		remap.resize(res * res)
		remap.fill(-1)
		for iz in cells:
			for ix in cells:
				var corner_x := [ix, ix + 1, ix, ix + 1]
				var corner_z := [iz, iz, iz + 1, iz + 1]
				var touches := false
				for ci in 4:
					var cxi: int = corner_x[ci]
					var czi: int = corner_z[ci]
					var s: Vector4 = sinfo[(czi + PAD) * gside + cxi + PAD]
					if s.x < s.y:
						touches = true
						break
				if not touches:
					continue
				var wv: Array[int] = []
				for ci in 4:
					var cxi: int = corner_x[ci]
					var czi: int = corner_z[ci]
					var lv: int = czi * res + cxi
					if remap[lv] == -1:
						var gi: int = (czi + PAD) * gside + cxi + PAD
						var s: Vector4 = sinfo[gi]
						remap[lv] = water_verts.size()
						water_verts.append(Vector3(
							chunk_size * float(cxi) / float(cells),
							s.w,
							chunk_size * float(czi) / float(cells)))
						water_uvs.append(Vector2(
							maxf(s.w - heights[gi], 0.0),
							s.x / maxf(s.y, 0.01)))
					wv.append(remap[lv])
				water_indices.append_array(PackedInt32Array([
					wv[0], wv[1], wv[2], wv[1], wv[3], wv[2],
				]))

	return {
		"key": Vector2i(cx, cz),
		"origin": origin,
		"verts": verts,
		"normals": normals,
		"uvs": uvs,
		"uv2": uv2,
		"custom0": custom0,
		"indices": indices,
		"shape": shape,
		"water_verts": water_verts,
		"water_uvs": water_uvs,
		"water_indices": water_indices,
	}


func _cell_size() -> float:
	return chunk_size / float(maxi(2, chunk_resolution) - 1)


func _make_noise_set(seed_value: int) -> Array[FastNoiseLite]:
	var rolling := _make_noise(seed_value, rolling_frequency, 2, 0.5)
	var hills := _make_noise(seed_value + 101, hill_frequency, 2, 0.5)
	var detail := _make_noise(seed_value + 211, detail_frequency, 1, 0.5)
	var route := _make_noise(seed_value + 307, trail_frequency, 2, 0.5)
	var warp_x := _make_noise(seed_value + 401, trail_warp_frequency, 1, 0.5)
	var warp_z := _make_noise(seed_value + 503, trail_warp_frequency, 1, 0.5)
	var road_route := _make_noise(seed_value + 1103, road_frequency, 2, 0.5)
	var road_wx := _make_noise(seed_value + 1201, road_warp_frequency, 1, 0.5)
	var road_wz := _make_noise(seed_value + 1307, road_warp_frequency, 1, 0.5)
	return [rolling, hills, detail, route, warp_x, warp_z,
		road_route, road_wx, road_wz]


func _make_noise(seed_value: int, frequency: float, octaves: int, gain: float) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = seed_value
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = frequency
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	n.fractal_gain = gain
	n.fractal_lacunarity = 2.0
	return n


## Smoothed hill elevation indicator in 0..1 (0 = valley floor / lowland, 1 = peak).
func _hill_smooth_t(x: float, z: float, noise: Array[FastNoiseLite]) -> float:
	var t := clampf((noise[_N_HILLS].get_noise_2d(x, z) + 0.15) / 0.85, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## Route field value: warped low-frequency noise plus a one-sided bias toward
## high ground. Zero contours sit on valley floors and lowlands (bias 0 there)
## and only climb onto hills / cross ridgelines at saddles where the route noise
## is strongly negative (never vertical: the mesh heights are graded below).
func _route_field(x: float, z: float, hill_t: float, noise: Array[FastNoiseLite]) -> float:
	var wx := x + noise[_N_WARP_X].get_noise_2d(x, z) * trail_warp_amount
	var wz := z + noise[_N_WARP_Z].get_noise_2d(x, z) * trail_warp_amount
	return noise[_N_ROUTE].get_noise_2d(wx, wz) + trail_valley_bias * hill_t


func _route_at(x: float, z: float, noise: Array[FastNoiseLite]) -> float:
	return _route_field(x, z, _hill_smooth_t(x, z, noise), noise)


## Road route field: warped low-frequency noise plus a valley bias, a bump
## that pushes the zero contour away from streams, and (near spawn) the anchor
## term that pulls the contour through the origin.
func _road_field(x: float, z: float, hill_t: float, stream_dist: float, noise: Array[FastNoiseLite],
		road_anchor: float) -> float:
	var wx := x + noise[_N_ROAD_WARP_X].get_noise_2d(x, z) * road_warp_amount
	var wz := z + noise[_N_ROAD_WARP_Z].get_noise_2d(x, z) * road_warp_amount
	var f := noise[_N_ROAD_ROUTE].get_noise_2d(wx, wz) + road_valley_bias * hill_t
	if streams_enabled and road_stream_avoid > 0.0:
		var aw := maxf(road_stream_avoid_width, 0.5)
		if stream_dist < aw * 4.0:
			f += road_stream_avoid * exp(-(stream_dist * stream_dist) / (aw * aw))
	if road_spawn_anchor_radius > 0.0 and road_anchor != 0.0:
		var r2 := x * x + z * z
		var ar := road_spawn_anchor_radius
		if r2 < ar * ar * 4.0:
			f -= road_anchor * exp(-r2 / (ar * ar))
	return f


## Road field at the origin without the spawn anchor (stored so every thread
## and analytic query subtracts the same value).
func _compute_road_anchor(noise: Array[FastNoiseLite]) -> float:
	if not roads_enabled:
		return 0.0
	var hill_t := _hill_smooth_t(0.0, 0.0, noise)
	var sd := INF
	if streams_enabled:
		sd = _stream_info(0.0, 0.0, hill_t, noise).x
	var wx := noise[_N_ROAD_WARP_X].get_noise_2d(0.0, 0.0) * road_warp_amount
	var wz := noise[_N_ROAD_WARP_Z].get_noise_2d(0.0, 0.0) * road_warp_amount
	var f := noise[_N_ROAD_ROUTE].get_noise_2d(wx, wz) + road_valley_bias * hill_t
	if streams_enabled and road_stream_avoid > 0.0:
		var aw := maxf(road_stream_avoid_width, 0.5)
		if sd < aw * 4.0:
			f += road_stream_avoid * exp(-(sd * sd) / (aw * aw))
	return f


func _road_at(x: float, z: float, noise: Array[FastNoiseLite], road_anchor: float) -> float:
	var hill_t := _hill_smooth_t(x, z, noise)
	var sd := INF
	if streams_enabled:
		sd = _stream_info(x, z, hill_t, noise).x
	return _road_field(x, z, hill_t, sd, noise, road_anchor)


func _road_distance_noise(x: float, z: float, noise: Array[FastNoiseLite], road_anchor: float) -> float:
	var f := _road_at(x, z, noise, road_anchor)
	var e := _cell_size()
	var gx := (_road_at(x + e, z, noise, road_anchor) - _road_at(x - e, z, noise, road_anchor)) / (2.0 * e)
	var gz := (_road_at(x, z + e, noise, road_anchor) - _road_at(x, z - e, noise, road_anchor)) / (2.0 * e)
	var grad := sqrt(gx * gx + gz * gz)
	return absf(f) / maxf(grad, 0.0001)


## Returns (hills, rolling, detail, route field) at a world position.
func _eval_point(x: float, z: float, noise: Array[FastNoiseLite]) -> Vector4:
	var hill_t := _hill_smooth_t(x, z, noise)
	var hills_h := hill_t * hill_amplitude
	var rolling_h := noise[_N_ROLLING].get_noise_2d(x, z) * rolling_amplitude
	var detail_h := noise[_N_DETAIL].get_noise_2d(x, z) * detail_amplitude
	var f := _route_field(x, z, hill_t, noise) if trails_enabled else 1.0
	return Vector4(hills_h, rolling_h, detail_h, f)


## Deterministic 0..1 hash for a grid cell (used for pond placement).
func _hash01(a: int, b: int, salt: int) -> float:
	var h: int = (a * 374761393 + b * 668265263 + salt * 1610612741 + active_seed * 1274126177) & 0x7fffffff
	h = (h ^ (h >> 13)) * 1274126177
	h = (h ^ (h >> 16)) & 0x7fffffff
	return float(h & 0xffff) / 65535.0


## Vertical gap from the flattened corridor ground down to the water surface
## (water_gap_min..water_gap_max, about 2-5 inches), derived from the channel
## half width / pond radius so carving and querying agree without extra data.
func _water_gap(hw: float, is_pond: bool) -> float:
	var t := 0.0
	if is_pond:
		t = clampf(inverse_lerp(pond_radius_min, pond_radius_max, hw), 0.0, 1.0)
	else:
		var lo := stream_half_width - stream_half_width_variation * 0.5
		var hi := stream_half_width + stream_half_width_variation * 0.5
		t = clampf(inverse_lerp(lo, hi, hw), 0.0, 1.0)
	return lerpf(water_gap_min, water_gap_max, t)


## Recover the gap for a stream info vector (pond radii are much larger than
## river half widths, so the two ranges never overlap).
func _gap_for_stream_width(hw: float) -> float:
	var is_pond := hw > stream_half_width + stream_half_width_variation + 0.5
	return _water_gap(hw, is_pond)


## Water surface height for a river/pond: the surrounding smooth main ground
## (hills + rolling, no small detail bumps) at the feature centre lowered by
## `gap` metres. That keeps the water surface a small natural step
## (water_gap_min..water_gap_max, about 2-5 inches) below the surrounding ground
## while staying flat across the channel.
func _stream_water_level(hill_t: float, x: float, z: float, noise: Array[FastNoiseLite], gap: float) -> float:
	var hills_h := hill_t * hill_amplitude
	var rolling_h := noise[_N_ROLLING].get_noise_2d(x, z) * rolling_amplitude
	return hills_h + rolling_h - gap


## Centreline z of river `k` at world x: parallel rivers spaced by
## river_spacing, each with its own deterministic long lazy bend.
func _river_center_z(x: float, k: int) -> float:
	var p1 := _hash01(k, 0, 31) * TAU
	var p2 := _hash01(k, 0, 47) * TAU
	var base := (float(k) + 0.5) * river_spacing
	return base + river_meander * sin(x * river_meander_frequency + p1) \
		+ river_meander * 0.35 * sin(x * river_meander_frequency * 2.3 + p2)


func _river_center_slope(x: float, k: int) -> float:
	var p1 := _hash01(k, 0, 31) * TAU
	var p2 := _hash01(k, 0, 47) * TAU
	var w := river_meander_frequency
	return river_meander * w * cos(x * w + p1) \
		+ river_meander * 0.35 * (w * 2.3) * cos(x * w * 2.3 + p2)


## Vector4(dist to river centreline, half width, depth, water level).
func _river_info(x: float, z: float, noise: Array[FastNoiseLite]) -> Vector4:
	var k := roundi(z / river_spacing - 0.5)
	var zc := _river_center_z(x, k)
	var slope := _river_center_slope(x, k)
	var dist := absf(z - zc) / sqrt(1.0 + slope * slope)
	var p1 := _hash01(k, 0, 31)
	var p2 := _hash01(k, 0, 47)
	var hw := stream_half_width + stream_half_width_variation * 0.5 * sin(x * 0.021 + p1 * TAU)
	var depth := lerpf(stream_depth_min, stream_depth_max, 0.5 + 0.5 * sin(x * 0.017 + p2 * TAU))
	var gap := _water_gap(hw, false)
	var wl := _stream_water_level(_hill_smooth_t(x, zc, noise), x, zc, noise, gap)
	return Vector4(dist, hw, depth, wl)


## Vector4(dist to pond centre scaled by its organic shape, radius, depth,
## water level) for the nearest pond cell, or INF when there is no pond nearby.
func _pond_info(x: float, z: float, noise: Array[FastNoiseLite]) -> Vector4:
	var cell_size := maxf(pond_cell_size, 20.0)
	var cx := floori(x / cell_size)
	var cz := floori(z / cell_size)
	var best := Vector4(1.0e9, 0.0, 0.0, 0.0)
	var best_signed := 1.0e9
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var gx := cx + dx
			var gz := cz + dz
			if _hash01(gx, gz, 3) > pond_chance:
				continue
			var px := (float(gx) + 0.2 + 0.6 * _hash01(gx, gz, 5)) * cell_size
			var pz := (float(gz) + 0.2 + 0.6 * _hash01(gx, gz, 7)) * cell_size
			var radius := lerpf(pond_radius_min, pond_radius_max, _hash01(gx, gz, 9))
			if Vector2(px, pz).length() < pond_spawn_clearance + radius:
				continue
			if rivers_enabled:
				# Keep ponds separate from rivers (no merging into one blob).
				var rk := roundi(pz / river_spacing - 0.5)
				var rz := _river_center_z(px, rk)
				var rslope := _river_center_slope(px, rk)
				var rd := absf(pz - rz) / sqrt(1.0 + rslope * rslope)
				if rd < radius + stream_half_width + stream_half_width_variation + stream_bank_width + 4.0:
					continue
			var ddx := x - px
			var ddz := z - pz
			var rr := sqrt(ddx * ddx + ddz * ddz)
			if rr > radius * 1.16 + stream_bank_width + 1.0:
				continue
			var theta := atan2(ddz, ddx)
			var phase := _hash01(gx, gz, 11) * TAU
			var shape := 1.0 + 0.10 * sin(3.0 * theta + phase) + 0.06 * sin(5.0 * theta + phase * 2.3)
			var dist := rr / shape
			var signed := dist - radius
			if signed < best_signed:
				var depth := lerpf(pond_depth_min, pond_depth_max, _hash01(gx, gz, 13))
				var pcenter_hill := _hill_smooth_t(px, pz, noise)
				var gap := _water_gap(radius, true)
				var wl := _stream_water_level(pcenter_hill, px, pz, noise, gap)
				best = Vector4(dist, radius, depth, wl)
				best_signed = signed
	return best


## Water feature data at (x, z): Vector4(distance to feature, half width /
## radius, depth, water level). Picks the nearest pond or river (smallest
## distance to its shoreline). Distance is INF when all water is disabled.
func _stream_info(x: float, z: float, hill_t: float, noise: Array[FastNoiseLite]) -> Vector4:
	if not streams_enabled:
		return Vector4(INF, 0.0, 0.0, 0.0)
	var best := Vector4(1.0e9, 0.0, 0.0, 0.0)
	var best_signed := 1.0e9
	if rivers_enabled:
		var r := _river_info(x, z, noise)
		best = r
		best_signed = r.x - r.y
	if ponds_enabled:
		var p := _pond_info(x, z, noise)
		if p.x < 1.0e8:
			var ps := p.x - p.y
			if ps < best_signed:
				best = p
				best_signed = ps
	return best


## Applies the stream channel profile on top of an already trail-carved height
## `h` (with `detail` the small bump noise). The corridor ground is the
## feature's smooth surrounding level (`wl + gap`). Inside the half width the
## bowl drops from that lip down to the bumpy riverbed below the water surface,
## so the waterline sits a small natural gap below the surrounding ground. The
## bank then blends back out to the natural terrain over stream_bank_width.
func _carve_stream(h: float, h_raw: float, detail: float, s: Vector4) -> float:
	if not streams_enabled:
		return h
	var dist: float = s.x
	var hw: float = s.y
	if dist >= hw + stream_bank_width:
		return h
	var depth: float = s.z
	var wl: float = s.w
	var gap := _gap_for_stream_width(hw)
	var lip := wl + gap
	var norm_detail := detail / maxf(detail_amplitude, 0.001)
	var bump := norm_detail * stream_bed_bump
	if dist <= hw:
		# Bowl: deepest in the middle, rising to the corridor lip at the
		# channel edge. Water (at wl) crosses the slope inside the lip, so the
		# visible bank is a small recessed step below the surrounding ground.
		var dfrac := clampf(dist / maxf(hw, 0.01), 0.0, 1.0)
		var recess := dfrac * dfrac
		return wl - depth * (1.0 - recess) + gap * recess + bump * (1.0 - dfrac)
	var t := (dist - hw) / stream_bank_width
	var ts := t * t * (3.0 - 2.0 * t)
	# Blend from the flat corridor lip to natural ground, never dipping below
	# the water surface while inside the bank blend.
	var outer := maxf(h, wl + 0.01)
	return lerpf(lip, outer, ts)


func _trail_distance_noise(x: float, z: float, noise: Array[FastNoiseLite]) -> float:
	var f := _route_at(x, z, noise)
	var e := _cell_size()
	var gx := (_route_at(x + e, z, noise) - _route_at(x - e, z, noise)) / (2.0 * e)
	var gz := (_route_at(x, z + e, noise) - _route_at(x, z - e, noise)) / (2.0 * e)
	var grad := sqrt(gx * gx + gz * gz)
	return absf(f) / maxf(grad, 0.0001)


func _height_at_noise(x: float, z: float, noise: Array[FastNoiseLite]) -> float:
	var p := _eval_point(x, z, noise)
	var h_raw: float = p.x + p.y + p.z
	var h := h_raw
	if trails_enabled:
		var e := _cell_size()
		var gx := (_route_at(x + e, z, noise) - _route_at(x - e, z, noise)) / (2.0 * e)
		var gz := (_route_at(x, z + e, noise) - _route_at(x, z - e, noise)) / (2.0 * e)
		var grad := sqrt(gx * gx + gz * gz)
		var dist := absf(p.w) / maxf(grad, 0.0001)
		var carve := 1.0 - smoothstep(trail_half_width, trail_shoulder, dist)
		if carve > 0.0:
			var h_graded := p.x * 0.85 + p.y * 0.5
			var target := minf(h_graded - trail_depth, h_raw - trail_depth * 0.5)
			h = lerpf(h_raw, target, carve)
	var sinfo := Vector4(INF, 0.0, 0.0, 0.0)
	if streams_enabled:
		sinfo = _stream_info(x, z, _hill_smooth_t(x, z, noise), noise)
		h = _carve_stream(h, h_raw, p.z, sinfo)
	if roads_enabled:
		var re := _cell_size()
		var rf := _road_at(x, z, noise, _road_anchor)
		var rfx := (_road_at(x + re, z, noise, _road_anchor) - _road_at(x - re, z, noise, _road_anchor)) / (2.0 * re)
		var rfz := (_road_at(x, z + re, noise, _road_anchor) - _road_at(x, z - re, noise, _road_anchor)) / (2.0 * re)
		var rgrad := sqrt(rfx * rfx + rfz * rfz)
		var rdist := absf(rf) / maxf(rgrad, 0.0001)
		var rcarve := 1.0 - smoothstep(road_half_width, road_shoulder, rdist)
		if rcarve > 0.0:
			var road_h := p.x * road_grade_hills + p.y * road_grade_rolling - road_depth
			if streams_enabled:
				var lift_start := sinfo.y + stream_bank_width * 0.9
				var ramp := maxf(road_stream_ramp, road_shoulder)
				if sinfo.x < lift_start + ramp:
					var cross_t := 1.0 - smoothstep(lift_start, lift_start + ramp, sinfo.x)
					road_h = lerpf(road_h, maxf(road_h, sinfo.w + 0.30), cross_t)
			h = lerpf(h, road_h, rcarve)
	var d := Vector2(x, z).length()
	if d < flat_blend:
		h *= smoothstep(flat_radius, flat_blend, d)
	return clampf(h, min_height, max_height)


func _make_water_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.resource_name = "WaterMaterial"
	mat.shader = WATER_SHADER
	return mat


func _make_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.resource_name = "TerrainMaterial"
	mat.shader = TERRAIN_SHADER
	mat.set_shader_parameter("grass_color", Vector3(grass_color.r, grass_color.g, grass_color.b))
	mat.set_shader_parameter("dirt_color", Vector3(dirt_color.r, dirt_color.g, dirt_color.b))
	mat.set_shader_parameter("rock_color", Vector3(rock_color.r, rock_color.g, rock_color.b))
	mat.set_shader_parameter("snow_color", Vector3(snow_color.r, snow_color.g, snow_color.b))
	mat.set_shader_parameter("mud_color", Vector3(mud_color.r, mud_color.g, mud_color.b))
	mat.set_shader_parameter("trail_half_width", trail_half_width if trails_enabled else 0.0)
	mat.set_shader_parameter("road_half_width", road_half_width if roads_enabled else 0.0)
	mat.set_shader_parameter("road_color", Vector3(road_color.r, road_color.g, road_color.b))
	mat.set_shader_parameter("road_line_color", Vector3(road_line_color.r, road_line_color.g, road_line_color.b))
	mat.set_shader_parameter("grass_tex", TEX_GRASS)
	mat.set_shader_parameter("dirt_tex", TEX_DIRT)
	mat.set_shader_parameter("rock_tex", TEX_ROCK)
	mat.set_shader_parameter("mud_tex", TEX_MUD)
	mat.set_shader_parameter("wet_tex", TEX_WET)
	mat.set_shader_parameter("asphalt_tex", TEX_ASPHALT)
	return mat
