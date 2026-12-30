class_name WorldPOIs
extends Node3D
## Deterministic points of interest streamed with TerrainGenerator's chunks:
## roadside garages (rare clean bike to take/swap, or a searchable wreck),
## roadside shacks (food/water cache), and wild berry bushes. Placement is a
## pure function of (world seed, chunk key), so layouts and loot rolls are
## reproducible and independent of streaming order. Interaction state (picked
## bushes, searched wrecks/shacks, taken bikes) is kept for the whole session
## even while a chunk is unloaded and later streamed back in.

## Kept free around the spawn pad for structures (metres).
## Structures keep this far inside a chunk; with >= 24 m centre spacing this
## also keeps footprints clear across chunk borders.
const STRUCTURE_EDGE_MARGIN := 12.0
const BERRY_EDGE_MARGIN := 3.0
## Horizontal footprint radius (at scale 1) of the three berry bush meshes:
## Bush 0.58 m, Bush_Large 0.96 m, Bush_Small 0.96 m (plus a small margin).
const BERRY_FOOTPRINT_RADII: Array[float] = [0.60, 0.99, 0.99]
## Perimeter samples used to trace a POI footprint on the rendered terrain.
const FOOTPRINT_SAMPLES := 32

@export var terrain_path: NodePath = ^"../TerrainGenerator"
@export var enabled: bool = true
## Max chunks built per frame so streaming POIs never cause a hitch.
@export var builds_per_frame: int = 1

@export_group("Density")
## Chance a chunk has a garage (rolled once per chunk). With 96 m chunks,
## garage + shack ~0.46/chunk puts a structure roughly every 200 m travelled.
@export_range(0.0, 1.0, 0.01) var garage_chunk_chance: float = 0.20
## Chance a chunk has a roadside shack (rolled once per chunk).
@export_range(0.0, 1.0, 0.01) var shack_chunk_chance: float = 0.26
## Berry bush placement attempts per chunk.
@export var berry_candidates_per_chunk: int = 2
## Chance a garage's bike is clean and rideable instead of a wreck.
@export_range(0.0, 1.0, 0.01) var clean_bike_chance: float = 0.06

@export_group("Placement")
## No structures within this radius of the origin (metres).
@export var spawn_clearance: float = 16.0
## No berry bushes within this radius of the origin (metres).
@export var berry_spawn_clearance: float = 10.0
## Road-centreline distance band for garages (metres), measured from the
## road centreline to the structure centre. Must stay above footprint radius +
## road half width (enforced independently below).
@export var garage_road_min: float = 8.8
@export var garage_road_max: float = 13.5
## Road-centreline distance band for shacks (metres).
@export var shack_road_min: float = 8.6
@export var shack_road_max: float = 12.5
## Extra clearance kept between a structure footprint and the road asphalt or
## mud trail ribbon (metres).
@export var structure_road_clearance: float = 0.5
@export var structure_trail_clearance: float = 0.5
## Dry-land clearance beyond the water shoreline for a structure footprint and
## a berry bush footprint (metres).
@export var structure_shore_clearance: float = 1.5
@export var berry_shore_clearance: float = 0.5
## Maximum terrain height variation across a berry bush footprint (metres).
@export var berry_max_height_variation: float = 0.12
## Height of a structure's floor above the highest rendered terrain point
## under its footprint (metres). The deep foundation skirt hides side/back
## gaps; the front apron must stay seated in the ground (checked below).
@export var structure_floor_clearance: float = 0.02
## Highest the terrain may sit above the bottom edge of the front entrance
## apron/steps (metres) for garage / shack. The apron outer edge is at local
## y = -0.22 (garage) / -0.16 (shack); keep 2 cm margin so it embeds.
@export var garage_apron_embed: float = 0.20
@export var shack_apron_embed: float = 0.14
## Minimum terrain normal.y (flatness) under a structure / berry bush.
@export var structure_min_normal_y: float = 0.94
@export var berry_min_normal_y: float = 0.86
## Highest ground (metres) where a structure / berry bush may sit.
@export var max_structure_height: float = 8.0
@export var max_berry_height: float = 7.5
## Minimum distance between two structures in the same chunk (metres).
@export var min_structure_spacing: float = 24.0
## Minimum distance between two berry bushes in the same chunk (metres).
@export var min_berry_spacing: float = 7.0
## Footprint radii used for spacing / road / trail / prop clearance (metres).
## Garage mesh corner radius 4.66 m, shack mesh corner radius 4.75 m; berries
## (largest variant at max scale 1.3) 1.25 m.
@export var garage_radius: float = 4.8
@export var shack_radius: float = 4.9
@export var berry_radius: float = 1.6

var _terrain: TerrainGenerator
var _seed: int = 0
## chunk key -> Array[Dictionary] layout entries (cached for the session).
var _layouts: Dictionary = {}
## chunk key -> Node3D root holding that chunk's POI nodes.
var _chunks: Dictionary = {}
## poi id -> Dictionary interaction state (persists across chunk unloads).
var _state: Dictionary = {}
## Terrain-grid vertex heights (Vector2i grid index -> height) cached while
## generating layouts for the current seed, so footprint tracing is cheap.
var _grid_heights: Dictionary = {}
var _height_cache_seed: int = -1
var _layouts_seed: int = -1


func _ready() -> void:
	add_to_group("world_pois")
	_terrain = get_node_or_null(terrain_path) as TerrainGenerator
	if _terrain == null:
		_terrain = get_tree().get_first_node_in_group("terrain_generator") as TerrainGenerator
	assert(_terrain != null, "WorldPOIs: no TerrainGenerator found at %s." % terrain_path)
	_seed = _terrain.active_seed


func _process(_delta: float) -> void:
	if not enabled or _terrain == null:
		return
	if _terrain.active_seed != _seed:
		_reset_for_seed(_terrain.active_seed)
	# Drop POI nodes whose terrain chunk unloaded; their state stays in _state.
	for key: Vector2i in _chunks.keys():
		if not _terrain.is_chunk_loaded(key):
			var old: Node3D = _chunks[key]
			_chunks.erase(key)
			old.queue_free()
	# Build POIs for freshly loaded terrain chunks.
	var built := 0
	for key in _terrain.loaded_chunk_keys():
		if built >= builds_per_frame:
			break
		if _chunks.has(key):
			continue
		_build_chunk(key)
		built += 1


func _reset_for_seed(new_seed: int) -> void:
	for key: Vector2i in _chunks.keys():
		var old: Node3D = _chunks[key]
		remove_child(old)
		old.queue_free()
	_chunks.clear()
	_layouts.clear()
	_grid_heights.clear()
	_state.clear()
	_seed = new_seed
	_layouts_seed = new_seed
	_height_cache_seed = new_seed


## Deterministic RNG for one POI pass of a chunk: depends on (world seed,
## chunk key, salt) so layouts reproduce across chunk reloads and launches.
func make_rng(key: Vector2i, salt: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(_terrain.active_seed) * 83492791 ^ key.x * 19349663 ^ key.y * 73856093 ^ salt * 2654435761
	return rng


## Layout entries for a chunk (deterministic from the world seed + key).
## Each entry is a Dictionary with at least: id, kind, pos (world Vector3),
## yaw, radius; garages also carry clean/variant/loot, shacks carry loot,
## berry bushes carry scale/variant.
func layout_for(key: Vector2i) -> Array:
	if _terrain == null:
		return []
	var terrain_seed := int(_terrain.active_seed)
	if _layouts_seed != terrain_seed:
		if _layouts_seed != -1:
			_layouts.clear()
		_layouts_seed = terrain_seed
	if _height_cache_seed != terrain_seed:
		_grid_heights.clear()
		_height_cache_seed = terrain_seed
	if _layouts.has(key):
		return _layouts[key]
	var items: Array = []
	var cs := _terrain.chunk_size
	var ox := float(key.x) * cs
	var oz := float(key.y) * cs

	# Garages.
	var rng_g := make_rng(key, 101)
	if rng_g.randf() < garage_chunk_chance:
		var site := _find_structure_site(rng_g, ox, oz, cs, garage_road_min, garage_road_max,
			garage_radius, items, true)
		if is_finite(site.x):
			var clean := rng_g.randf() < clean_bike_chance
			var variant := ""
			var loot := {}
			if clean:
				variant = BikeVariants.ORDER[rng_g.randi_range(0, BikeVariants.ORDER.size() - 1)]
			else:
				loot = PoiLoot.roll_garage_wreck(rng_g)
			items.append({
				"id": "garage:%d:%d" % [key.x, key.y],
				"kind": "garage",
				"pos": site,
				"yaw": _face_road_yaw(site.x, site.z, false),
				"radius": garage_radius,
				"clean": clean,
				"variant": variant,
				"loot": loot,
			})

	# Shacks.
	var rng_s := make_rng(key, 102)
	if rng_s.randf() < shack_chunk_chance:
		var site := _find_structure_site(rng_s, ox, oz, cs, shack_road_min, shack_road_max,
			shack_radius, items, false)
		if is_finite(site.x):
			items.append({
				"id": "shack:%d:%d" % [key.x, key.y],
				"kind": "shack",
				"pos": site,
				"yaw": _face_road_yaw(site.x, site.z, false),
				"radius": shack_radius,
				"loot": PoiLoot.roll_shack(rng_s),
			})

	# Wild berry bushes.
	var rng_b := make_rng(key, 103)
	var berry_index := 0
	for i in berry_candidates_per_chunk:
		var lx := rng_b.randf_range(BERRY_EDGE_MARGIN, cs - BERRY_EDGE_MARGIN)
		var lz := rng_b.randf_range(BERRY_EDGE_MARGIN, cs - BERRY_EDGE_MARGIN)
		var yaw := rng_b.randf_range(0.0, TAU)
		var bscale := rng_b.randf_range(0.85, 1.30)
		var variant := rng_b.randi_range(0, 2)
		var wx := ox + lx
		var wz := oz + lz
		if not _berry_site_ok(wx, wz, items):
			continue
		var fp_radius := _berry_footprint_radius(variant, bscale)
		var bounds := _footprint_height_bounds(wx, wz, fp_radius)
		if bounds.y - bounds.x > berry_max_height_variation or bounds.y > max_berry_height:
			continue
		items.append({
			"id": "berries:%d:%d:%d" % [key.x, key.y, berry_index],
			"kind": "berries",
			"pos": Vector3(wx, bounds.x, wz),
			"yaw": yaw,
			"scale": bscale,
			"variant": variant,
			"radius": berry_radius,
		})
		berry_index += 1

	_layouts[key] = items
	return items


func _find_structure_site(rng: RandomNumberGenerator, ox: float, oz: float, cs: float,
		road_min: float, road_max: float, radius: float, existing: Array, garage: bool) -> Vector3:
	# First try the roadside band, then fall back to any flat dry spot near a road.
	for require_band in [true, false]:
		var attempts := 48 if require_band else 32
		for attempt in attempts:
			var wx := ox + rng.randf_range(STRUCTURE_EDGE_MARGIN, cs - STRUCTURE_EDGE_MARGIN)
			var wz := oz + rng.randf_range(STRUCTURE_EDGE_MARGIN, cs - STRUCTURE_EDGE_MARGIN)
			if not _structure_site_ok(wx, wz, road_min, road_max, radius, existing, require_band):
				continue
			# Sample the real structure footprint (oriented with the entrance
			# facing the road): terrain must never rise above the floor slab
			# inside the building, and the front apron edge must stay embedded
			# in the terrain instead of floating.
			var yaw := _face_road_yaw(wx, wz, false)
			var body := _oriented_rect_bounds(wx, wz, yaw,
				-3.1 if garage else -2.56, 3.1 if garage else 2.42,
				-2.6 if garage else -3.79, 2.6 if garage else 2.18)
			if body.y > max_structure_height:
				continue
			var floor_y := body.y + structure_floor_clearance
			var apron := _oriented_rect_bounds(wx, wz, yaw,
				-1.92 if garage else -1.35, 1.92 if garage else 1.35,
				-3.35 if garage else -4.0, -2.6 if garage else -3.79)
			var embed := garage_apron_embed if garage else shack_apron_embed
			if apron.x < floor_y - embed:
				continue
			return Vector3(wx, floor_y, wz)
	return Vector3(INF, INF, INF)


func _structure_site_ok(wx: float, wz: float, road_min: float, road_max: float, radius: float,
		existing: Array, require_band: bool) -> bool:
	if Vector2(wx, wz).length() < spawn_clearance + radius:
		return false
	# Circle clearance around the chosen centre keeps the whole footprint off
	# the asphalt, mud trails and water by the triangle inequality.
	var rd := _terrain.road_distance(wx, wz)
	if rd < radius + _terrain.road_half_width + structure_road_clearance:
		return false
	if require_band:
		if rd < road_min or rd > road_max:
			return false
	elif not is_inf(rd) and rd > 26.0:
		return false
	if _terrain.trail_distance(wx, wz) < radius + _terrain.trail_half_width + structure_trail_clearance:
		return false
	if _terrain.shore_distance_at(wx, wz) < radius + structure_shore_clearance:
		return false
	if _terrain.normal_at(wx, wz).y < structure_min_normal_y:
		return false
	for item: Dictionary in existing:
		if str(item["kind"]) == "berries":
			continue
		var p: Vector3 = item["pos"]
		if Vector2(wx - p.x, wz - p.z).length() < min_structure_spacing:
			return false
	return true


func _berry_site_ok(wx: float, wz: float, existing: Array) -> bool:
	if Vector2(wx, wz).length() < berry_spawn_clearance:
		return false
	if _terrain.road_distance(wx, wz) < _terrain.road_half_width + berry_radius:
		return false
	if _terrain.trail_distance(wx, wz) < _terrain.trail_half_width + berry_radius:
		return false
	if _terrain.shore_distance_at(wx, wz) < berry_radius + berry_shore_clearance:
		return false
	if _terrain.height_at(wx, wz) > max_berry_height:
		return false
	if _terrain.normal_at(wx, wz).y < berry_min_normal_y:
		return false
	for item: Dictionary in existing:
		var p: Vector3 = item["pos"]
		var d := Vector2(wx - p.x, wz - p.z).length()
		if str(item["kind"]) == "berries":
			if d < min_berry_spacing:
				return false
		elif d < float(item["radius"]) + berry_radius + 1.2:
			return false
	return true


## Horizontal footprint radius of a berry bush mesh at `bush_scale`.
func _berry_footprint_radius(variant: int, bush_scale: float) -> float:
	var idx := clampi(variant, 0, BERRY_FOOTPRINT_RADII.size() - 1)
	return BERRY_FOOTPRINT_RADII[idx] * bush_scale


## Grid cell size of the rendered terrain mesh (metres).
func _mesh_cell() -> float:
	return _terrain.chunk_size / float(maxi(2, _terrain.chunk_resolution) - 1)


## Rendered terrain mesh vertex height at terrain grid index (gx, gz).
func _grid_height(gx: int, gz: int) -> float:
	var key := Vector2i(gx, gz)
	if not _grid_heights.has(key):
		var cell := _mesh_cell()
		_grid_heights[key] = _terrain.height_at(float(gx) * cell, float(gz) * cell)
	return float(_grid_heights[key])


## Height of the rendered terrain mesh at world (x, z), interpolated on the
## same triangle diagonal the terrain mesh uses.
func _mesh_height(wx: float, wz: float) -> float:
	var cell := _mesh_cell()
	var fx := wx / cell
	var fz := wz / cell
	var ix := floori(fx)
	var iz := floori(fz)
	var tx := fx - float(ix)
	var tz := fz - float(iz)
	var h00 := _grid_height(ix, iz)
	var h10 := _grid_height(ix + 1, iz)
	var h01 := _grid_height(ix, iz + 1)
	var h11 := _grid_height(ix + 1, iz + 1)
	if tx + tz <= 1.0:
		return h00 + (h10 - h00) * tx + (h01 - h00) * tz
	return h11 + (h01 - h11) * (1.0 - tx) + (h10 - h11) * (1.0 - tz)


## Minimum and maximum height of the rendered terrain mesh inside a disk
## footprint of `radius` around (wx, wz). Checks every grid vertex inside the
## disk plus a ring along the perimeter, so linear mesh maxima cannot hide
## between samples (boundary sagitta is covered by structure_floor_clearance).
func _footprint_height_bounds(wx: float, wz: float, radius: float) -> Vector2:
	var hmin := _mesh_height(wx, wz)
	var hmax := hmin
	var cell := _mesh_cell()
	var gx0 := floori((wx - radius) / cell)
	var gx1 := floori((wx + radius) / cell)
	var gz0 := floori((wz - radius) / cell)
	var gz1 := floori((wz + radius) / cell)
	var r2 := radius * radius
	for gz in range(gz0, gz1 + 1):
		for gx in range(gx0, gx1 + 1):
			var dx := float(gx) * cell - wx
			var dz := float(gz) * cell - wz
			if dx * dx + dz * dz <= r2:
				var h := _grid_height(gx, gz)
				hmin = minf(hmin, h)
				hmax = maxf(hmax, h)
	for i in FOOTPRINT_SAMPLES:
		var a := TAU * float(i) / float(FOOTPRINT_SAMPLES)
		var h := _mesh_height(wx + cos(a) * radius, wz + sin(a) * radius)
		hmin = minf(hmin, h)
		hmax = maxf(hmax, h)
	return Vector2(hmin, hmax)


## Min/max rendered terrain height inside an oriented local rectangle
## (x0..x1, z0..z1 rotated by `yaw` around wx/wz). Checks terrain grid
## vertices inside the rectangle plus dense samples along its perimeter, so
## the whole footprint is covered, not just its centre.
func _oriented_rect_bounds(wx: float, wz: float, yaw: float, x0: float, x1: float,
		z0: float, z1: float) -> Vector2:
	var c := cos(yaw)
	var s := sin(yaw)
	var corners: Array[Vector2] = []
	for lx in [x0, x1]:
		for lz in [z0, z1]:
			corners.append(Vector2(wx + c * lx + s * lz, wz - s * lx + c * lz))
	var wminx := corners[0].x
	var wmaxx := corners[0].x
	var wminz := corners[0].y
	var wmaxz := corners[0].y
	for p in corners:
		wminx = minf(wminx, p.x)
		wmaxx = maxf(wmaxx, p.x)
		wminz = minf(wminz, p.y)
		wmaxz = maxf(wmaxz, p.y)
	var hmin := INF
	var hmax := -INF
	var cell := _mesh_cell()
	for gz in range(floori(wminz / cell) - 1, floori(wmaxz / cell) + 2):
		for gx in range(floori(wminx / cell) - 1, floori(wmaxx / cell) + 2):
			var wxg := float(gx) * cell
			var wzg := float(gz) * cell
			var lx := c * (wxg - wx) - s * (wzg - wz)
			var lz := s * (wxg - wx) + c * (wzg - wz)
			if lx >= x0 and lx <= x1 and lz >= z0 and lz <= z1:
				var h := _grid_height(gx, gz)
				hmin = minf(hmin, h)
				hmax = maxf(hmax, h)
	var perim := 2.0 * ((x1 - x0) + (z1 - z0))
	var steps := maxi(2, ceili(perim / 0.35))
	for i in steps:
		var t := float(i) / float(steps) * perim
		var lx := 0.0
		var lz := 0.0
		var dx := x1 - x0
		var dz := z1 - z0
		if t < dx:
			lx = x0 + t
			lz = z0
		elif t < dx + dz:
			lx = x1
			lz = z0 + (t - dx)
		elif t < 2.0 * dx + dz:
			lx = x1 - (t - dx - dz)
			lz = z1
		else:
			lx = x0
			lz = z1 - (t - 2.0 * dx - dz)
		var h := _mesh_height(wx + c * lx + s * lz, wz - s * lx + c * lz)
		hmin = minf(hmin, h)
		hmax = maxf(hmax, h)
	return Vector2(hmin, hmax)


## Yaw that turns a structure's entrance toward the nearest road.
## Both garage models (open bay + workbench) and shack models (porch) face local -Z.
func _face_road_yaw(wx: float, wz: float, front_is_positive_z: bool) -> float:
	# Probe 8 compass directions 2 m out and pick the one that gets closest to
	# the road. Using road_distance directly works both on the road shoulder
	# and for fallback sites far from a bend, where the local road-field
	# tangent is not the true direction to the nearest road.
	var here := _terrain.road_distance(wx, wz)
	var best := here
	var to_road := Vector2.ZERO
	for i in 8:
		var a := TAU * float(i) / 8.0
		var dir := Vector2(cos(a), sin(a))
		var d := _terrain.road_distance(wx + dir.x * 2.0, wz + dir.y * 2.0)
		if d < best:
			best = d
			to_road = dir
	if to_road == Vector2.ZERO:
		var t := _terrain.road_direction_at(wx, wz)
		if t.length_squared() < 0.000001:
			t = Vector2(1.0, 0.0)
		var perp := Vector2(t.y, -t.x).normalized()
		var d_pos := _terrain.road_distance(wx + perp.x * 2.0, wz + perp.y * 2.0)
		var d_neg := _terrain.road_distance(wx - perp.x * 2.0, wz - perp.y * 2.0)
		to_road = perp if d_pos <= d_neg else -perp
	# Structure entrances face local -Z.
	var toward := to_road
	if not front_is_positive_z:
		toward = -toward
	return atan2(toward.x, toward.y)


## True when no POI in the neighbouring chunks overlaps a circle of `radius`
## around world (wx, wz). Used by ForestProps to keep trees/rocks/grass out of
## buildings and berry bushes.
func is_clear(wx: float, wz: float, margin: float = 1.5) -> bool:
	if _terrain == null:
		return true
	var cs := _terrain.chunk_size
	var cx := floori(wx / cs)
	var cz := floori(wz / cs)
	var local_x := wx - float(cx) * cs
	var local_z := wz - float(cz) * cs
	var reach := maxf(garage_radius, maxf(shack_radius, berry_radius)) + margin
	var i0 := -1 if local_x < reach else 0
	var i1 := 1 if local_x > cs - reach else 0
	var j0 := -1 if local_z < reach else 0
	var j1 := 1 if local_z > cs - reach else 0
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			var layout := layout_for(Vector2i(cx + i, cz + j))
			for item: Dictionary in layout:
				var p: Vector3 = item["pos"]
				if Vector2(wx - p.x, wz - p.z).length() < float(item["radius"]) + margin:
					return false
	return true


## Number of chunks that currently have POI nodes.
func loaded_chunk_count() -> int:
	return _chunks.size()


## True once every loaded terrain chunk has its POI chunk built.
func is_caught_up() -> bool:
	for key in _terrain.loaded_chunk_keys():
		if not _chunks.has(key):
			return false
	return true


## POI chunk root for `key`, or null.
func get_poi_chunk(key: Vector2i) -> Node3D:
	return _chunks.get(key) as Node3D


## Shared state dictionary for a POI id (created on first access).
func poi_state(poi_id: String) -> Dictionary:
	if not _state.has(poi_id):
		_state[poi_id] = {}
	return _state[poi_id]


## Rebuilds one loaded chunk's POI nodes right now on the calling thread.
func rebuild_chunk(key: Vector2i) -> void:
	if not _terrain.is_chunk_loaded(key):
		return
	if _chunks.has(key):
		var old: Node3D = _chunks[key]
		_chunks.erase(key)
		remove_child(old)
		old.queue_free()
	_build_chunk(key)


func _build_chunk(key: Vector2i) -> void:
	var cs := _terrain.chunk_size
	var origin := Vector3(float(key.x) * cs, 0.0, float(key.y) * cs)
	var root := Node3D.new()
	root.name = "PoiChunk_%d_%d" % [key.x, key.y]
	root.position = origin
	add_child(root)
	for item: Dictionary in layout_for(key):
		var kind := str(item["kind"])
		var pos: Vector3 = item["pos"]
		var local_pos := pos - origin
		var yaw := float(item["yaw"])
		match kind:
			"garage":
				var g := GaragePOI.new()
				g.name = "Garage"
				g.poi_id = str(item["id"])
				g.state = poi_state(g.poi_id)
				g.clean_bike = bool(item.get("clean", false))
				g.bike_variant = str(item.get("variant", ""))
				g.loot = (item.get("loot", {}) as Dictionary).duplicate()
				g.position = local_pos
				g.rotation.y = yaw
				root.add_child(g)
			"shack":
				var s := ShackPOI.new()
				s.name = "Shack"
				s.poi_id = str(item["id"])
				s.state = poi_state(s.poi_id)
				s.loot = (item.get("loot", {}) as Dictionary).duplicate()
				s.position = local_pos
				s.rotation.y = yaw
				root.add_child(s)
			"berries":
				var b := BerryBush.new()
				b.name = "BerryBush"
				b.poi_id = str(item["id"])
				b.state = poi_state(b.poi_id)
				b.bush_scale = float(item.get("scale", 1.0))
				b.bush_variant = int(item.get("variant", 0))
				b.position = local_pos
				b.rotation.y = yaw
				root.add_child(b)
	_chunks[key] = root
