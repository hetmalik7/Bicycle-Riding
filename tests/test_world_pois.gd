extends SceneTree
## Headless check for Phase B world POIs: deterministic garages / shacks / wild
## berry bushes streamed with the terrain chunks, loot rolls, interactions,
## session state persistence across chunk rebuilds, shelter rest and the rare
## clean garage bike swap. Run from the project folder:
##   godot --headless --path . -s res://tests/test_world_pois.gd

const WORLD_SCENE := "res://scenes/world/world.tscn"
const SEED := 424242

var _world: Node
var _terrain: TerrainGenerator
var _pois: WorldPOIs
var _props: ForestProps
var _bike: Bike
var _player: Player
var _hud: Hud
var _cycle: DayNightCycle
var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1280, 720)
	_world = (load(WORLD_SCENE) as PackedScene).instantiate()
	_terrain = _world.get_node("TerrainGenerator") as TerrainGenerator
	_terrain.terrain_seed = SEED
	root.add_child(_world)
	_pois = _world.get_node_or_null("WorldPOIs") as WorldPOIs
	_props = _world.get_node("ForestProps") as ForestProps
	_bike = _world.get_node("Bike") as Bike
	_player = _world.get_node("Player") as Player
	_hud = _world.get_node("HUD/Hud") as Hud
	_cycle = _world.get_node("DayNightCycle") as DayNightCycle
	_cycle.auto_advance = false
	_cycle.set_time_of_day(0.5)
	_check(_hud.choose_bike(BikeVariants.MTB), "world starts with the picker; choosing MTB closes it")
	var streamed := await _wait_until(func() -> bool:
		return _terrain.chunk_count() == 25 and _pois.is_caught_up(), 900)
	_check(streamed, "terrain chunks (25) and their POI chunks stream in")

	_test_scene_and_layout()
	_test_placement_rules()
	await _test_streaming_nodes()
	_test_loot_rolls_and_batch_fit()
	await _test_berry_bushes()
	await _test_shack_and_shelter()
	await _test_garage_wreck()
	await _test_console_clean_bike_garage()
	await _test_shelter_rest()

	_world.queue_free()
	await process_frame
	_finished()


# ---------------------------------------------------------------------------
# Static layout / determinism / placement rules
# ---------------------------------------------------------------------------
func _test_scene_and_layout() -> void:
	_check(_pois != null and _pois.is_in_group("world_pois"), "world has a WorldPOIs node in group 'world_pois'")
	_check(_pois.enabled and _pois._terrain == _terrain, "WorldPOIs streams from the world TerrainGenerator")
	_check(_props._pois == _pois, "ForestProps is wired to WorldPOIs for prop clearance")
	_check(_pois.clean_bike_chance > 0.0 and _pois.clean_bike_chance <= 0.08,
		"clean garage bikes are rare (chance %.2f)" % _pois.clean_bike_chance)
	var per_chunk := _pois.garage_chunk_chance + _pois.shack_chunk_chance
	var metres_per_structure := _terrain.chunk_size / per_chunk
	_check(metres_per_structure >= 185.0 and metres_per_structure <= 230.0,
		"structures spawn roughly every 200 m of travel (%.0f m per structure)" % metres_per_structure)
	_check(_pois.berry_candidates_per_chunk >= 1 and _pois.berry_candidates_per_chunk <= 2,
		"berry bushes are sparse (%d candidates per chunk)" % _pois.berry_candidates_per_chunk)

	# Determinism: same seed + chunk key reproduces the exact layout, even for a
	# chunk that has never streamed in; engine RNG instances reproduce too.
	var probe := WorldPOIs.new()
	probe.enabled = false
	probe._terrain = _terrain
	var keys_to_check: Array[Vector2i] = [Vector2i(0, 0), Vector2i(-1, 1), Vector2i(2, -2), Vector2i(4, 4)]
	var det_ok := true
	for key in keys_to_check:
		var sig_a := _layout_signature(_pois.layout_for(key))
		var sig_b := _layout_signature(probe.layout_for(key))
		if sig_a != sig_b:
			det_ok = false
	print("  sample chunk (0,0) layout kinds: ", _kinds_of(_pois.layout_for(Vector2i(0, 0))))
	_check(det_ok, "layout_for(key) is deterministic and independent of streaming state")
	var r1 := probe.make_rng(Vector2i(3, 7), 101)
	var r2 := probe.make_rng(Vector2i(3, 7), 101)
	var r3 := probe.make_rng(Vector2i(3, 7), 102)
	var r4 := probe.make_rng(Vector2i(4, 7), 101)
	_check(r1.seed == r2.seed and r1.randi() == r2.randi()
		and r1.randi() != r3.randi() and r3.seed != r4.seed,
		"POI RNGs are seeded by world seed + chunk key + salt")

	# Distribution across the 25 loaded chunks near spawn.
	var totals := {"garage": 0, "shack": 0, "berries": 0, "clean": 0, "wreck": 0}
	for key in _terrain.loaded_chunk_keys():
		for item in _pois.layout_for(key):
			var kind := str(item["kind"])
			totals[kind] = int(totals.get(kind, 0)) + 1
			if kind == "garage":
				if bool(item.get("clean", false)):
					totals["clean"] += 1
				else:
					totals["wreck"] += 1
	print("  layout totals in 25 chunks: ", totals)
	_check(int(totals["garage"]) >= 2 and int(totals["shack"]) >= 2 and int(totals["berries"]) >= 8,
		"near-spawn chunks contain garages, shacks and sparse berry bushes")
	_check(int(totals["clean"]) + int(totals["wreck"]) == int(totals["garage"]),
		"every garage layout is either a clean bike or a wreck")

	probe.free()

	# Clean-chance overrides on fresh detached probes: guaranteed clean garages
	# have a valid bike variant and no wreck loot; chance 0 makes every garage a
	# wreck with valid Broken/Rusted parts + scrap.
	var probe_clean := WorldPOIs.new()
	probe_clean.enabled = false
	probe_clean._terrain = _terrain
	probe_clean.clean_bike_chance = 1.0
	var clean_ok := true
	var clean_seen := 0
	for key in _terrain.loaded_chunk_keys():
		for item in probe_clean.layout_for(key):
			if str(item["kind"]) != "garage":
				continue
			clean_seen += 1
			if not bool(item.get("clean", false)) or not BikeVariants.has_variant(str(item.get("variant", ""))) \
					or not (item.get("loot", {}) as Dictionary).is_empty():
				clean_ok = false
	_check(clean_seen > 0 and clean_ok, "clean garage rolls (%d) pick a valid bike variant and carry no wreck loot" % clean_seen)
	probe_clean.free()
	var probe_wreck := WorldPOIs.new()
	probe_wreck.enabled = false
	probe_wreck._terrain = _terrain
	probe_wreck.clean_bike_chance = 0.0
	var wreck_ok := true
	var wreck_seen := 0
	for key in _terrain.loaded_chunk_keys():
		for item in probe_wreck.layout_for(key):
			if str(item["kind"]) != "garage":
				continue
			wreck_seen += 1
			if bool(item.get("clean", false)) or not _valid_wreck_loot(item.get("loot", {})):
				wreck_ok = false
	_check(wreck_seen > 0 and wreck_ok, "chance 0 garages (%d) are all wrecks with valid Broken/Rusted parts + scrap" % wreck_seen)
	probe_wreck.free()


func _test_placement_rules() -> void:
	var cs := _terrain.chunk_size
	var bad_bounds := 0
	var bad_structure := 0
	var bad_berry := 0
	var bad_spacing := 0
	var bad_clear := 0
	var structure_count := 0
	var berry_count := 0
	for key in _terrain.loaded_chunk_keys():
		var ox := float(key.x) * cs
		var oz := float(key.y) * cs
		var layout := _pois.layout_for(key)
		for i in layout.size():
			var item: Dictionary = layout[i]
			var p: Vector3 = item["pos"]
			var kind := str(item["kind"])
			var lx := p.x - ox
			var lz := p.z - oz
			var radius := float(item["radius"])
			if kind == "berries":
				berry_count += 1
				if lx < _pois.BERRY_EDGE_MARGIN - 0.001 or lz < _pois.BERRY_EDGE_MARGIN - 0.001 \
						or lx > cs - _pois.BERRY_EDGE_MARGIN + 0.001 or lz > cs - _pois.BERRY_EDGE_MARGIN + 0.001:
					bad_bounds += 1
				if Vector2(p.x, p.z).length() < _pois.berry_spawn_clearance - 0.001:
					bad_berry += 1
				if _terrain.road_distance(p.x, p.z) < _terrain.road_half_width + radius - 0.001:
					bad_berry += 1
				if _terrain.trail_distance(p.x, p.z) < _terrain.trail_half_width + radius - 0.001:
					bad_berry += 1
				if _terrain.shore_distance_at(p.x, p.z) < radius + _pois.berry_shore_clearance - 0.001:
					bad_berry += 1
				if _terrain.height_at(p.x, p.z) > _pois.max_berry_height + 0.001:
					bad_berry += 1
				if _terrain.normal_at(p.x, p.z).y < _pois.berry_min_normal_y - 0.001:
					bad_berry += 1
				if not is_finite(float(item["yaw"])):
					bad_berry += 1
				# Grounded: sits at the lowest terrain point under its footprint
				# (never floats on a slope) and footprint variation stays small.
				var fp := _pois._berry_footprint_radius(int(item.get("variant", 0)), float(item.get("scale", 1.0)))
				var fb := _pois._footprint_height_bounds(p.x, p.z, fp)
				if absf(p.y - fb.x) > 0.002 or fb.y - fb.x > _pois.berry_max_height_variation + 0.001:
					bad_berry += 1
				for j in i:
					var other: Dictionary = layout[j]
					if str(other["kind"]) != "berries":
						continue
					var d := Vector2(p.x - other["pos"].x, p.z - other["pos"].z).length()
					if d < _pois.min_berry_spacing - 0.001:
						bad_spacing += 1
				for j in layout.size():
					var other2: Dictionary = layout[j]
					if str(other2["kind"]) == "berries":
						continue
					var d2 := Vector2(p.x - other2["pos"].x, p.z - other2["pos"].z).length()
					if d2 < float(other2["radius"]) + radius + 1.2 - 0.001:
						bad_berry += 1
			else:
				structure_count += 1
				if lx < _pois.STRUCTURE_EDGE_MARGIN - 0.001 or lz < _pois.STRUCTURE_EDGE_MARGIN - 0.001 \
						or lx > cs - _pois.STRUCTURE_EDGE_MARGIN + 0.001 or lz > cs - _pois.STRUCTURE_EDGE_MARGIN + 0.001:
					bad_bounds += 1
				if Vector2(p.x, p.z).length() < _pois.spawn_clearance + radius - 0.001:
					bad_structure += 1
				var rd := _terrain.road_distance(p.x, p.z)
				var trail := _terrain.trail_distance(p.x, p.z)
				if rd < radius + _terrain.road_half_width + _pois.structure_road_clearance - 0.001:
					bad_structure += 1
				if not is_inf(rd) and rd > 26.0 + 0.001:
					bad_structure += 1
				if trail < radius + _terrain.trail_half_width + _pois.structure_trail_clearance - 0.001:
					bad_structure += 1
				if _terrain.shore_distance_at(p.x, p.z) < radius + _pois.structure_shore_clearance - 0.001:
					bad_structure += 1
				if not is_finite(float(item["yaw"])):
					bad_structure += 1
				# Footprint placement: structure floor sits just above the
				# highest rendered terrain under its building footprint (no
				# terrain clipping inside), and its front entrance apron stays
				# embedded (not floating above the ground).
				var garage := kind == "garage"
				var yaw := float(item["yaw"])
				var body := _pois._oriented_rect_bounds(p.x, p.z, yaw,
					-3.1 if garage else -2.56, 3.1 if garage else 2.42,
					-2.6 if garage else -3.79, 2.6 if garage else 2.18)
				if absf(body.y + _pois.structure_floor_clearance - p.y) > 0.002:
					bad_structure += 1
				if body.y > p.y - _pois.structure_floor_clearance + 0.001:
					bad_structure += 1
				var apron := _pois._oriented_rect_bounds(p.x, p.z, yaw,
					-1.92 if garage else -1.35, 1.92 if garage else 1.35,
					-3.35 if garage else -4.0, -2.6 if garage else -3.79)
				var embed := _pois.garage_apron_embed if garage else _pois.shack_apron_embed
				if apron.x < p.y - embed - 0.001:
					bad_structure += 1
				for j in i:
					var other: Dictionary = layout[j]
					if str(other["kind"]) == "berries":
						continue
					var d := Vector2(p.x - other["pos"].x, p.z - other["pos"].z).length()
					if d < _pois.min_structure_spacing - 0.001:
						bad_spacing += 1
			if _pois.is_clear(p.x, p.z, 0.0):
				bad_clear += 1
			if not _props._poi_blocked(p.x, p.z, 0.0):
				bad_clear += 1
	print("  placement checked: %d structures, %d berry bushes" % [structure_count, berry_count])
	_check(bad_bounds == 0, "all POIs stay inside their chunk's edge margin (%d bad)" % bad_bounds)
	_check(bad_structure == 0, "garages/shacks clear roads/trails/water, floors above terrain, entrances seated (%d bad)" % bad_structure)
	_check(bad_berry == 0, "berry bushes grounded on dry gentle ground clear of roads/trails/water/structures (%d bad)" % bad_berry)
	_check(bad_spacing == 0, "POIs keep their minimum spacing (%d bad)" % bad_spacing)
	_check(bad_clear == 0, "is_clear / ForestProps clearance reject every POI footprint (%d bad)" % bad_clear)
	_check(_pois.is_clear(0.0, 0.0, 0.5), "spawn pad is clear of all POIs so ForestProps can place props there")

	# Garages and shacks face their open bay / porch (local -Z) toward the road.
	var facing_bad := 0
	var facing_checked := 0
	for key in _terrain.loaded_chunk_keys():
		for item: Dictionary in _pois.layout_for(key):
			var kind := str(item["kind"])
			if kind != "garage" and kind != "shack":
				continue
			facing_checked += 1
			var p: Vector3 = item["pos"]
			var yaw := float(item["yaw"])
			var front := Vector3(-sin(yaw), 0.0, -cos(yaw))
			var here := _terrain.road_distance(p.x, p.z)
			var ahead := _terrain.road_distance(p.x + front.x * 2.0, p.z + front.z * 2.0)
			if ahead > here + 0.001:
				facing_bad += 1
	_check(facing_checked > 0 and facing_bad == 0,
		"every garage/shack faces its open front toward the road (%d checked, %d bad)" % [facing_checked, facing_bad])


# ---------------------------------------------------------------------------
# Streaming nodes and state persistence
# ---------------------------------------------------------------------------
func _test_streaming_nodes() -> void:
	_check(_pois.loaded_chunk_count() == 25 and _pois.is_caught_up(), "all 25 loaded chunks have POI nodes")
	_check(_pois.get_poi_chunk(Vector2i(4, 4)) == null, "unloaded chunk (4,4) has no POI node yet")
	var layout_count := 0
	var node_count := 0
	var bad_nodes := 0
	for key in _terrain.loaded_chunk_keys():
		var layout := _pois.layout_for(key)
		layout_count += layout.size()
		var chunk := _pois.get_poi_chunk(key)
		if chunk == null:
			bad_nodes += 1
			continue
		if chunk.name != "PoiChunk_%d_%d" % [key.x, key.y]:
			bad_nodes += 1
		if chunk.position.distance_to(Vector3(float(key.x) * _terrain.chunk_size, 0.0, float(key.y) * _terrain.chunk_size)) > 0.01:
			bad_nodes += 1
		node_count += chunk.get_child_count()
		if chunk.get_child_count() != layout.size():
			bad_nodes += 1
		for child in chunk.get_children():
			var id := str(child.get("poi_id"))
			var found := false
			for item in layout:
				if str(item["id"]) == id:
					found = true
					if child.global_position.distance_to(item["pos"]) > 0.05:
						bad_nodes += 1
					break
			if not found or not (child is Node3D):
				bad_nodes += 1
			if child is GaragePOI:
				if not child.is_in_group("interactables") or not child.is_in_group("poi_garages"):
					bad_nodes += 1
				var model := child.get_node_or_null("Model")
				var zone := child.get_node_or_null("ShelterZone") as ShelterZone
				if model == null or zone == null or not zone.is_in_group("shelter_zones") \
						or not zone.is_in_group("interactables"):
					bad_nodes += 1
				if child.get("state") != _pois.poi_state(id):
					bad_nodes += 1
			elif child is ShackPOI:
				if not child.is_in_group("interactables") or not child.is_in_group("poi_shacks"):
					bad_nodes += 1
				if child.get_node_or_null("Model") == null or child.get_node_or_null("ShelterZone") == null:
					bad_nodes += 1
				if child.get("state") != _pois.poi_state(id):
					bad_nodes += 1
			elif child is BerryBush:
				if not child.is_in_group("interactables") or not child.is_in_group("poi_berries"):
					bad_nodes += 1
				var visual := child.get_node_or_null("Visual")
				if visual == null or visual.get_node_or_null("Bush") is not MeshInstance3D \
						or visual.get_node_or_null("Berries") is not MultiMeshInstance3D:
					bad_nodes += 1
			else:
				bad_nodes += 1
	_check(layout_count > 0 and node_count == layout_count,
		"POI nodes built for every layout entry (%d nodes / %d entries)" % [node_count, layout_count])
	_check(bad_nodes == 0, "chunk nodes, ids, transforms, groups, models and shared state are wired (%d bad)" % bad_nodes)
	var garages := get_nodes_in_group("poi_garages")
	var shacks := get_nodes_in_group("poi_shacks")
	var bushes := get_nodes_in_group("poi_berries")
	var zones := get_nodes_in_group("shelter_zones")
	var garage_total := 0
	var shack_total := 0
	var berry_total := 0
	for key in _terrain.loaded_chunk_keys():
		for item in _pois.layout_for(key):
			match str(item["kind"]):
				"garage": garage_total += 1
				"shack": shack_total += 1
				"berries": berry_total += 1
	_check(garages.size() == garage_total and shacks.size() == shack_total and bushes.size() == berry_total,
		"world groups match layout counts (garages %d, shacks %d, bushes %d)" % [garages.size(), shacks.size(), bushes.size()])
	_check(zones.size() == garage_total + shack_total,
		"every garage and shack has a shelter zone (%d zones)" % zones.size())
	var expected_pickups := 0
	for key in _terrain.loaded_chunk_keys():
		for item in _pois.layout_for(key):
			if str(item["kind"]) == "garage" or str(item["kind"]) == "shack":
				expected_pickups += (item.get("loot", {}) as Dictionary).size()
	_check(expected_pickups > 0 and get_nodes_in_group("item_pickups").size() == expected_pickups,
		"every loot stack has a pickable ItemPickup node (%d)" % expected_pickups)

	# Rebuild one chunk: old nodes are dropped, fresh nodes come back with the
	# same deterministic layout and share the same session state dictionaries.
	var key := Vector2i(0, 0)
	var old_root := _pois.get_poi_chunk(key)
	if old_root != null and old_root.get_child_count() > 0:
		var before_ids: Array[String] = []
		for c in old_root.get_children():
			before_ids.append(str(c.get("poi_id")))
		var first_id := before_ids[0]
		var state_ref: Dictionary = _pois.poi_state(first_id)
		_pois.rebuild_chunk(key)
		await process_frame
		var new_root := _pois.get_poi_chunk(key)
		_check(new_root != null and new_root != old_root and not is_instance_valid(old_root),
			"rebuild_chunk replaces the chunk root node")
		var after_ids: Array[String] = []
		var state_same := false
		if new_root != null:
			for c in new_root.get_children():
				after_ids.append(str(c.get("poi_id")))
				if str(c.get("poi_id")) == first_id and c.get("state") == state_ref:
					state_same = true
		_check(after_ids == before_ids and state_same,
			"rebuilt chunk has the same POI ids and shares the persisted state")


# ---------------------------------------------------------------------------
# Loot rolls + all-or-nothing batch add
# ---------------------------------------------------------------------------
func _test_loot_rolls_and_batch_fit() -> void:
	var wreck_stats := {"parts_min": 99, "parts_max": 0, "scrap_min": 99, "scrap_max": 0, "bad": 0}
	var tiers := {}
	for seed_value in 40:
		var rng := RandomNumberGenerator.new()
		rng.seed = 9000 + seed_value
		var loot := PoiLoot.roll_garage_wreck(rng)
		var rng2 := RandomNumberGenerator.new()
		rng2.seed = 9000 + seed_value
		if PoiLoot.roll_garage_wreck(rng2) != loot:
			wreck_stats["bad"] += 1
		if not _valid_wreck_loot(loot):
			wreck_stats["bad"] += 1
		var parts := 0
		for id: String in loot.keys():
			if id == "scrap":
				wreck_stats["scrap_min"] = mini(int(wreck_stats["scrap_min"]), int(loot[id]))
				wreck_stats["scrap_max"] = maxi(int(wreck_stats["scrap_max"]), int(loot[id]))
			else:
				parts += int(loot[id])
				tiers[int(ItemDB.get_item(id).get("tier", -1))] = true
		wreck_stats["parts_min"] = mini(int(wreck_stats["parts_min"]), parts)
		wreck_stats["parts_max"] = maxi(int(wreck_stats["parts_max"]), parts)
	_check(int(wreck_stats["bad"]) == 0, "garage wreck rolls are deterministic with 1..2 parts + 1..3 scrap")
	_check(int(wreck_stats["parts_min"]) == 1 and int(wreck_stats["parts_max"]) == 2
		and int(wreck_stats["scrap_min"]) == 1 and int(wreck_stats["scrap_max"]) == 3,
		"wreck roll ranges hold across 40 seeds (parts %d..%d, scrap %d..%d)" % [
			wreck_stats["parts_min"], wreck_stats["parts_max"], wreck_stats["scrap_min"], wreck_stats["scrap_max"]])
	_check(tiers.has(ItemDB.Tier.BROKEN) and tiers.has(ItemDB.Tier.RUSTED) and not tiers.has(ItemDB.Tier.OLD),
		"wreck parts are Broken or Rusted only")
	var wreck_loot_sample := PoiLoot.roll_garage_wreck(_seeded_rng(1))

	var shack_keys_seen := {}
	var shack_bad := 0
	for seed_value in 60:
		var rng := RandomNumberGenerator.new()
		rng.seed = 500 + seed_value
		var loot := PoiLoot.roll_shack(rng)
		var rng2 := RandomNumberGenerator.new()
		rng2.seed = 500 + seed_value
		if PoiLoot.roll_shack(rng2) != loot:
			shack_bad += 1
		if loot.is_empty():
			shack_bad += 1
		for id: String in loot.keys():
			if id not in ["canned_food", "water_bottle", "empty_bottle", "berries"]:
				shack_bad += 1
				continue
			shack_keys_seen[id] = true
			var max_count := 3 if id == "berries" else 2
			var count := int(loot[id])
			if count < 1 or count > max_count:
				shack_bad += 1
	_check(shack_bad == 0 and shack_keys_seen.size() == 4,
		"shack rolls are deterministic, non-empty and use food/water/bottle/berries stacks (%s)" % str(shack_keys_seen))
	var shack_loot_sample := PoiLoot.roll_shack(_seeded_rng(2))

	# Batch fit: add_all is all-or-nothing.
	var inv := Inventory.new()
	_check(PoiLoot.can_fit_all(inv, wreck_loot_sample) and PoiLoot.add_all(inv, wreck_loot_sample),
		"empty bag accepts the whole garage wreck loot")
	var inv_copy := _inv_snapshot(inv)
	_check(PoiLoot.add_all(inv, wreck_loot_sample), "second copy still fits / stacks in the bag")
	var full := Inventory.new()
	_fill_inv(full, "scrap", 10)
	var full_before := _inv_snapshot(full)
	_check(not PoiLoot.can_fit_all(full, shack_loot_sample)
		and not PoiLoot.add_all(full, shack_loot_sample) and _inv_snapshot(full) == full_before,
		"full bag rejects a shack cache atomically (no partial loot)")
	var almost := Inventory.new()
	_fill_inv(almost, "scrap", 9)
	almost.slots[9] = {"id": "scrap", "count": 1}
	var almost_before := _inv_snapshot(almost)
	_check(not PoiLoot.add_all(almost, {"canned_food": 1, "water_bottle": 1})
		and _inv_snapshot(almost) == almost_before,
		"one remaining slot rejects a two-slot cache without adding either item")
	almost.slots[9] = {"id": "scrap", "count": 5}
	_check(PoiLoot.add_all(almost, {"scrap": 5}) and almost.count_of("scrap") == 9 * 10 + 10,
		"partial scrap stack merges existing stack before needing a new slot")
	_check(not PoiLoot.can_fit_all(null, wreck_loot_sample), "null inventory is rejected safely")
	_check(not PoiLoot.add_all(Inventory.new(), {"not_an_item": 1}), "unknown loot ids are rejected")
	_check(inv_copy.size() == Inventory.SLOT_COUNT, "inventory snapshots copy all 10 slots")


# ---------------------------------------------------------------------------
# Berry bushes
# ---------------------------------------------------------------------------
func _test_berry_bushes() -> void:
	await _park_bike_far()
	_cycle.set_time_of_day(0.5)
	var bush := _first_unpicked_bush()
	_check(bush != null, "found an unpicked wild berry bush")
	if bush == null:
		return
	var bush_id := str(bush.poi_id)
	var chunk_key := _chunk_key_of(bush)
	var state: Dictionary = _pois.poi_state(bush_id)
	_check(bush.state == state and not bush.is_picked(), "bush starts unpicked and reads the shared state")
	var berries_mm := bush.get_node("Visual/Berries") as MultiMeshInstance3D
	_check(berries_mm != null and berries_mm.visible and berries_mm.multimesh.instance_count > 0,
		"unpicked bush shows its berry cluster")

	var bush_target := bush.global_position + Vector3(0.0, 0.4, 0.0)
	# On the bike: no offer even when aimed at.
	await _mount_at_spawn()
	_place_player(Vector3(bush.global_position.x + 1.5, bush.global_position.y + 0.02, bush.global_position.z))
	_aim_at(bush_target)
	_check(bush.interaction_offer(_player).is_empty() and not bush.interact("pick_berries", _player),
		"berries cannot be picked from the bike")
	await _dismount_at_spawn()

	# Range: too far horizontally / vertically (aimed at the bush).
	_place_player(Vector3(bush.global_position.x + 5.0, bush.global_position.y, bush.global_position.z))
	_aim_at(bush_target)
	_check(bush.interaction_offer(_player).is_empty() and _player.current_interaction().is_empty(),
		"berries are out of reach from 5 m away")
	_place_player(Vector3(bush.global_position.x, bush.global_position.y + 4.0, bush.global_position.z))
	_aim_at(bush_target)
	_check(bush.interaction_offer(_player).is_empty(),
		"berries are out of reach from 4 m above")

	# In reach on foot: looking away offers nothing, aiming at the bush does.
	_place_player(Vector3(bush.global_position.x + 1.6, bush.global_position.y + 0.02, bush.global_position.z + 0.6))
	_aim_away_from(bush_target)
	_check(bush.interaction_offer(_player).is_empty() and _player.current_interaction().is_empty(),
		"looking away from the bush offers no Pick Berries")
	_aim_at(bush_target)
	var offer := bush.interaction_offer(_player)
	_check(str(offer.get("id", "")) == "pick_berries" and str(offer.get("label", "")) == "Pick Berries"
		and offer.get("node") == bush and float(offer.get("distance", 99.0)) <= _player.aim_range,
		"aiming at the bush in reach offers Pick Berries (%s)" % str(offer))
	_check(str(_player.current_interaction().get("id", "")) == "pick_berries",
		"player's contextual interaction picks the aimed bush")

	# Full bag: cannot pick, stays unpicked.
	var inv_snap := _inv_snapshot(_player.inventory)
	_fill_inv(_player.inventory, "scrap", 10)
	_check(bush.interact("pick_berries", _player) == false and not bush.is_picked(),
		"full bag blocks picking and leaves the bush unpicked")
	_restore_inv(_player.inventory, inv_snap)
	_check(_player.inventory.count_of("berries") == 0, "test bag reset before picking")

	# Successful pick via perform_interaction.
	_check(str(_player.current_interaction().get("id", "")) == "pick_berries"
		and _player.perform_interaction(_player.current_interaction()),
		"performing Pick Berries succeeds")
	_check(bush.is_picked() and bool(state.get("picked", false)),
		"picking marks the bush and shared state as picked")
	_check(_player.inventory.count_of("berries") == BerryBush.BERRY_YIELD,
		"picking gives %d Berries (bag has %d)" % [BerryBush.BERRY_YIELD, _player.inventory.count_of("berries")])
	_check(not berries_mm.visible, "picked bush hides its berry cluster")
	_check(bush.interaction_offer(_player).is_empty() and not bush.interact("pick_berries", _player),
		"picked bush offers no interaction and cannot be picked again")

	# Persistence across chunk rebuild.
	_place_player(Vector3.ZERO)
	_pois.rebuild_chunk(chunk_key)
	await process_frame
	var rebuilt := _find_poi_by_id(bush_id)
	_check(rebuilt is BerryBush and rebuilt != bush, "rebuilding the chunk recreates the bush node")
	if rebuilt is BerryBush:
		var b2 := rebuilt as BerryBush
		_check(b2.is_picked() and not (b2.get_node("Visual/Berries") as MultiMeshInstance3D).visible
			and b2.interaction_offer(_player).is_empty() and not b2.interact("pick_berries", _player),
			"rebuilt bush stays picked (session state survives chunk reload)")

	# A second bush is independent.
	var second := _first_unpicked_bush()
	_check(second != null and second.poi_id != bush_id and not second.is_picked(),
		"another wild bush remains unpicked")


# ---------------------------------------------------------------------------
# Shack + shelter zone (day/night offer, loot, priority, persistence)
# ---------------------------------------------------------------------------
func _test_shack_and_shelter() -> void:
	await _park_bike_far()
	var shacks := get_nodes_in_group("poi_shacks")
	var shack: ShackPOI = null
	for s in shacks:
		var sp := s as ShackPOI
		if sp != null and not sp.is_looted():
			shack = sp
			break
	_check(shack != null, "found an unlooted roadside shack")
	if shack == null:
		return
	var shack_id := shack.poi_id
	var chunk_key := _chunk_key_of(shack)
	var loot: Dictionary = shack.loot
	_check(not loot.is_empty() and _valid_shack_loot(loot), "shack has a valid food/water cache (%s)" % str(loot))
	var zone := shack.get_node("ShelterZone") as ShelterZone
	_check(zone != null and zone.radius > 0.0 and zone.vertical_range > 0.0, "shack has a ShelterZone child")

	# Every loot stack is physically present as a visible pickup in the shack.
	var pickups := _pickups_of(shack)
	_check(pickups.size() == loot.size(),
		"shack shows one pickable item per loot stack (%d items)" % pickups.size())
	var pickup_ok := pickups.size() > 0
	for p in pickups:
		if not p.is_in_group("item_pickups") or not p.is_in_group("interactables") \
				or not p.visible or p.is_queued_for_deletion() or p.is_picked() \
				or p.state != shack.state or int(loot.get(p.item_id, -1)) != p.count:
			pickup_ok = false
		var visual := p.get_node_or_null("Visual")
		if visual == null or visual.get_child_count() == 0:
			pickup_ok = false
		# Sits on the porch/crate inside the shack footprint.
		var lp := shack.to_local(p.global_position)
		if lp.x < -2.5 or lp.x > 2.4 or lp.z < -3.9 or lp.z > 2.1 \
				or lp.y < -0.01 or lp.y > 0.6:
			pickup_ok = false
	_check(pickup_ok, "shack items are visible passable pickups inside the porch footprint")

	var first := pickups[0]
	# Out of reach / on bike.
	_place_player(first.global_position + Vector3(0.0, 0.0, 5.0))
	_aim_at(_pickup_aim_point(first))
	_check(first.interaction_offer(_player).is_empty(), "shack item cannot be picked from 5 m away")
	await _mount_at_spawn()
	_place_player(first.global_position + Vector3(0.8, 0.02, 0.8))
	_aim_at(_pickup_aim_point(first))
	_check(first.interaction_offer(_player).is_empty(), "shack item cannot be picked from the bike")
	await _dismount_at_spawn()

	# Looking away offers nothing; aiming at it offers Pick Up.
	_place_player(first.global_position + Vector3(0.8, 0.02, 0.8))
	_aim_away_from(_pickup_aim_point(first))
	_check(first.interaction_offer(_player).is_empty() and _player.current_interaction().is_empty(),
		"looking away from a shack item offers no Pick Up")
	_aim_at(_pickup_aim_point(first))
	# Full bag rejects the item and leaves it in place.
	var offer := first.interaction_offer(_player)
	_check(str(offer.get("id", "")) == "pickup"
		and str(offer.get("label", "")) == "Pick Up %s" % ItemDB.name_of(first.item_id)
		and offer.get("node") == first,
		"on-foot aiming at a shack item offers Pick Up (%s)" % str(offer))
	_check(_player.is_in_shelter() == false or zone.contains_point(_player.global_position),
		"shelter test point is inside the shack's shelter zone")
	var inv_snap := _inv_snapshot(_player.inventory)
	_fill_inv(_player.inventory, "scrap", 10)
	_check(first.interact("pickup", _player) == false and not first.is_picked()
		and _pickups_of(shack).size() == pickups.size() and not shack.is_looted(),
		"full bag rejects a shack item without removing it or looting the shack")
	_restore_inv(_player.inventory, inv_snap)

	# Daytime: hand-pick every item one at a time; each pops a toast.
	_cycle.set_time_of_day(0.5)
	_check(zone.interaction_offer(_player).is_empty(), "no Rest offer in daytime")
	var toast := _hud.get_node_or_null("Toast") as Toast
	_check(toast != null and toast.theme != null
		and toast.theme.resource_path == "res://assets/ui/alto_theme.tres",
		"Hud has a node-based Toast using the shared Alto theme")
	var before := _item_counts(_player.inventory, loot.keys())
	var total_pickups := _pickups_of(shack).size()
	var picked_count := 0
	var manual_ok := true
	var toast_ok := toast != null
	for p in pickups:
		if p.is_queued_for_deletion():
			continue
		_place_for_pickup(p)
		var action := _player.current_interaction()
		if str(action.get("id", "")) != "pickup" or action.get("node") != p:
			manual_ok = false
			break
		if not _player.perform_interaction(action):
			manual_ok = false
			break
		picked_count += 1
		if _pickups_of(shack).size() != total_pickups - picked_count:
			manual_ok = false
		if not p.is_picked() or p.visible or p.is_in_group("interactables"):
			manual_ok = false
		if toast != null:
			var expected_msg := "+%d %s added to inventory" % [p.count, ItemDB.name_of(p.item_id)]
			if not toast.visible or not toast.is_showing() or toast.current_message() != expected_msg:
				toast_ok = false
		await process_frame
	_check(manual_ok, "every shack item is hand-picked one at a time and leaves the rest")
	_check(toast_ok, "each shack pickup pops a toast naming the item added to inventory")
	var after := _item_counts(_player.inventory, loot.keys())
	var gained_ok := true
	for id: String in loot.keys():
		if int(after[id]) - int(before[id]) != int(loot[id]):
			gained_ok = false
	_check(gained_ok and shack.is_looted() and bool(shack.state.get("looted", false)),
		"picking every item adds the whole shack cache to the bag and marks it looted")
	_check(_pickups_of(shack).is_empty(), "looted shack has no pickups left on the porch")
	_place_player(shack.interact_point())
	_aim_flat(0.0, 0.0)
	var stale := _player.current_interaction()
	_check(stale.is_empty() or str(stale.get("id", "")) != "search_shack",
		"looted shack offers no bulk search action")

	# Shelter zone membership through the Player.
	_place_player(zone.global_position)
	_check(zone.contains_point(_player.global_position) and _player.is_in_shelter(),
		"player inside the shack's shelter zone reports is_in_shelter()")
	_place_player(Vector3.ZERO)
	_check(not _player.is_in_shelter(), "player on the spawn pad is not sheltered")

	# Night-time inside the zone: Rest until Sunrise.
	_place_player(zone.global_position)
	_aim_flat(0.0, 0.0)
	_cycle.set_time_of_day(0.85)
	_check(_cycle.is_night(), "cycle at 0.85 is night")
	offer = zone.interaction_offer(_player)
	_check(str(offer.get("id", "")) == "rest" and str(offer.get("label", "")) == "Rest until Sunrise",
		"in-shelter at night offers Rest until Sunrise (%s)" % str(offer))
	_check(str(_player.current_interaction().get("id", "")) == "rest",
		"player's contextual interaction offers Rest at night inside the shelter")
	# Daytime/wrong id/on-bike do not rest.
	_check(zone.interact("wrong_id", _player) == false and _cycle.is_night(),
		"unknown rest id is ignored")
	# Outside at night: aiming away offers nothing; aiming into the shelter volume does.
	_place_player(zone.global_position + Vector3(zone.radius + 1.0, 0.0, 0.0))
	_aim_away_from(zone.global_position)
	_check(zone.interaction_offer(_player).is_empty() and not zone.interact("rest", _player),
		"outside the shelter and aiming away, Rest is not offered or allowed")
	_aim_at(zone.global_position + Vector3(0.0, 1.0, 0.0))
	_check(str(zone.interaction_offer(_player).get("id", "")) == "rest",
		"from outside, aiming into the shelter volume at night offers Rest")
	_check(str(_player.current_interaction().get("id", "")) == "rest",
		"player's contextual interaction offers Rest when aiming into the shelter")
	_place_player(zone.global_position)
	await _mount_at_spawn()
	_place_player(zone.global_position + Vector3(0.0, 0.0, 1.5))
	_aim_at(zone.global_position + Vector3(0.0, 1.0, 0.0))
	_check(zone.interaction_offer(_player).is_empty() and not zone.interact("rest", _player),
		"Rest is not offered or allowed from the bike")
	await _dismount_at_spawn()
	_place_player(zone.global_position)
	_aim_flat(0.0, 0.0)
	_player.survival.stamina = 0.15
	offer = zone.interaction_offer(_player)
	_check(_player.perform_interaction(offer),
		"performing Rest until Sunrise succeeds")
	_check(absf(_cycle.time_of_day - 0.25) < 0.001 and not _cycle.is_night(),
		"Rest jumps the cycle to sunrise (time %.3f)" % _cycle.time_of_day)
	_check(is_equal_approx(_player.survival.stamina, 1.0),
		"Rest refills stamina to full (%.2f)" % _player.survival.stamina)
	_check(zone.interaction_offer(_player).is_empty(), "after sunrise Rest is no longer offered")

	# Looted shack stays looted across a chunk rebuild.
	_place_player(Vector3.ZERO)
	_pois.rebuild_chunk(chunk_key)
	await process_frame
	var rebuilt := _find_poi_by_id(shack_id) as ShackPOI
	_check(rebuilt != null and rebuilt != shack, "rebuilding the chunk recreates the shack node")
	if rebuilt != null:
		_place_player(rebuilt.interact_point())
		_aim_flat(0.0, 0.0)
		_check(rebuilt.is_looted() and _pickups_of(rebuilt).is_empty()
			and rebuilt.get_node_or_null("ShelterZone") != null,
			"rebuilt shack keeps its looted state, respawns no items and keeps its shelter")


# ---------------------------------------------------------------------------
# Garage wreck
# ---------------------------------------------------------------------------
func _test_garage_wreck() -> void:
	await _park_bike_far()
	var garages := get_nodes_in_group("poi_garages")
	var garage: GaragePOI = null
	for g in garages:
		var gp := g as GaragePOI
		if gp != null and not gp.clean_bike and not gp.is_looted():
			garage = gp
			break
	_check(garage != null, "found an unlooted wrecked-bike garage")
	if garage == null:
		return
	var garage_id := garage.poi_id
	var chunk_key := _chunk_key_of(garage)
	var loot: Dictionary = garage.loot
	_check(_valid_wreck_loot(loot), "wreck garage loot is Broken/Rusted parts + scrap (%s)" % str(loot))
	var display := garage.get_node_or_null("WreckedBike") as Node3D
	_check(display != null, "wreck garage displays a wrecked bike")
	if display != null:
		await _test_display_clear(garage, display, "wrecked bike")

	var pickups := _pickups_of(garage)
	_check(pickups.size() == loot.size(),
		"wreck garage lays out one pickable item per loot stack (%d items)" % pickups.size())
	var items_ok := pickups.size() > 0
	for p in pickups:
		if not p.is_in_group("item_pickups") or not p.is_in_group("interactables") \
				or not p.visible or p.is_queued_for_deletion() or p.is_picked() \
				or p.state != garage.state or int(loot.get(p.item_id, -1)) != p.count:
			items_ok = false
		var visual := p.get_node_or_null("Visual")
		if visual == null or visual.get_child_count() == 0:
			items_ok = false
		# Rests on the clear garage floor slab inside the bay.
		var lp := garage.to_local(p.global_position)
		if lp.x < -2.6 or lp.x > 2.6 or lp.z < -2.4 or lp.z > 1.7 \
				or lp.y < -0.01 or lp.y > 0.02:
			items_ok = false
	_check(items_ok, "wreck parts and scrap are visible pickups resting on the garage floor")
	if pickups.is_empty():
		return

	var first := pickups[0]
	_place_player(first.global_position + Vector3(0.0, 0.0, 5.0))
	_aim_at(_pickup_aim_point(first))
	_check(first.interaction_offer(_player).is_empty(), "wreck item cannot be picked from 5 m away")
	await _mount_at_spawn()
	_place_player(first.global_position + Vector3(0.8, 0.02, 0.8))
	_aim_at(_pickup_aim_point(first))
	_check(first.interaction_offer(_player).is_empty(), "wreck item cannot be picked from the bike")
	await _dismount_at_spawn()

	_place_for_pickup(first)
	var offer := first.interaction_offer(_player)
	_check(str(offer.get("id", "")) == "pickup"
		and str(offer.get("label", "")) == "Pick Up %s" % ItemDB.name_of(first.item_id)
		and offer.get("node") == first,
		"on-foot aiming at a wreck item offers Pick Up (%s)" % str(offer))
	_check(str(_player.current_interaction().get("id", "")) == "pickup"
		and _player.current_interaction().get("node") == first,
		"player's contextual interaction is the aimed wreck item, not a bulk search")
	await process_frame
	await process_frame
	var controls := _world.get_node("HUD/TouchControls") as TouchControls
	var hint := controls.get_node("ActionHint") as Label
	var view_w := controls.size.x
	_check(hint.visible and hint.text == "Pick Up %s" % ItemDB.name_of(first.item_id)
		and hint.position.x >= -0.5 and hint.position.x + hint.size.x <= view_w + 0.5
		and hint.size.x + 0.5 >= hint.get_minimum_size().x,
		"long pickup prompt fits on screen above the Interact button")
	var inv_snap := _inv_snapshot(_player.inventory)
	_fill_inv(_player.inventory, "berries", 10)
	_check(first.interact("pickup", _player) == false and not first.is_picked()
		and _pickups_of(garage).size() == pickups.size() and not garage.is_looted(),
		"full bag rejects a wreck item and leaves it on the garage floor")
	_restore_inv(_player.inventory, inv_snap)

	var toast := _hud.get_node("Toast") as Toast
	var before := _item_counts(_player.inventory, loot.keys())
	var picked_id := first.item_id
	_place_for_pickup(first)
	_check(_player.perform_interaction(_player.current_interaction())
		and first.is_picked() and not garage.is_looted(),
		"hand-picking the first wreck item removes only that item")
	var expected_first := "+%d %s added to inventory" % [first.count, ItemDB.name_of(picked_id)]
	_check(toast != null and toast.visible and toast.current_message() == expected_first,
		"picking a wreck item pops a toast naming the item added to inventory")
	await process_frame

	# Rebuild the chunk: the picked item stays gone, the rest respawn untouched.
	_place_player(Vector3.ZERO)
	_pois.rebuild_chunk(chunk_key)
	await process_frame
	var rebuilt := _find_poi_by_id(garage_id) as GaragePOI
	_check(rebuilt != null and rebuilt != garage, "rebuilding the chunk recreates the wreck garage")
	if rebuilt == null:
		return
	garage = rebuilt
	var remaining := _pickups_of(garage)
	var picked_gone := true
	for p in remaining:
		if p.item_id == picked_id:
			picked_gone = false
	_check(remaining.size() == loot.size() - 1 and picked_gone and not garage.is_looted(),
		"rebuilt wreck garage keeps the picked item gone and respawns the rest")
	_check(garage.get_node_or_null("WreckedBike") != null,
		"rebuilt wreck garage still displays its wrecked bike")

	var manual_ok := true
	var toast_ok := toast != null
	for p in remaining:
		if p.is_queued_for_deletion():
			continue
		_place_for_pickup(p)
		var action := _player.current_interaction()
		if str(action.get("id", "")) != "pickup" or action.get("node") != p:
			manual_ok = false
			break
		if not _player.perform_interaction(action):
			manual_ok = false
			break
		if toast != null:
			var expected_msg := "+%d %s added to inventory" % [p.count, ItemDB.name_of(p.item_id)]
			if not toast.visible or toast.current_message() != expected_msg:
				toast_ok = false
		await process_frame
	_check(manual_ok, "remaining wreck items are hand-picked one at a time")
	_check(toast_ok, "every wreck pickup pops a toast naming the item added to inventory")
	var after := _item_counts(_player.inventory, loot.keys())
	var gained_ok := true
	for id: String in loot.keys():
		if int(after[id]) - int(before[id]) != int(loot[id]):
			gained_ok = false
	_check(gained_ok and garage.is_looted() and bool(garage.state.get("looted", false))
		and _pickups_of(garage).is_empty(),
		"picking every item adds all wreck parts + scrap to the bag and empties the garage")
	_check(garage.get_node_or_null("WreckedBike") != null,
		"stripped wreck garage still displays the wrecked bike")
	_stand_for_garage_bike(garage)
	_check(garage.interaction_offer(_player).is_empty() and _player.current_interaction().is_empty(),
		"wreck garage offers no bulk search interaction")

	_place_player(Vector3.ZERO)
	_pois.rebuild_chunk(chunk_key)
	await process_frame
	rebuilt = _find_poi_by_id(garage_id) as GaragePOI
	_check(rebuilt != null and rebuilt != garage and rebuilt.is_looted()
		and rebuilt.get_node_or_null("WreckedBike") != null
		and _pickups_of(rebuilt).is_empty() and rebuilt.interaction_offer(_player).is_empty(),
		"rebuilt wreck garage stays looted with no items left and no bulk search")
	if rebuilt != null:
		var looted_zone := rebuilt.get_node_or_null("ShelterZone") as ShelterZone
		_cycle.set_time_of_day(0.85)
		_place_player(looted_zone.global_position)
		_aim_flat(0.0, 0.0)
		_check(looted_zone.interaction_offer(_player).get("id", "") == "rest"
			and str(_player.current_interaction().get("id", "")) == "rest",
			"looted wreck garage shelter also offers Rest at night")
		_cycle.set_time_of_day(0.5)


# ---------------------------------------------------------------------------
# Clean-bike garage (manual garages on the flat spawn pad; layout chance tested above)
# ---------------------------------------------------------------------------
func _test_console_clean_bike_garage() -> void:
	await _park_bike_far()
	_cycle.set_time_of_day(0.5)
	_bike.set_variant(BikeVariants.MTB)
	var state: Dictionary = {}
	var garage := GaragePOI.new()
	garage.name = "TestCleanGarage"
	garage.poi_id = "test:clean"
	garage.state = state
	garage.clean_bike = true
	garage.bike_variant = BikeVariants.GRAVEL
	_pois.add_child(garage)
	await process_frame
	var clean_display := garage.get_node_or_null("CleanBike") as Node3D
	_check(clean_display != null, "clean-bike garage displays the clean bike model")
	if clean_display != null:
		await _test_display_clear(garage, clean_display, "clean gravel bike")
	_check(garage.has_clean_bike() and not garage.is_bike_taken() and not garage.is_looted(),
		"clean garage reports an untaken clean bike")
	_check(_pickups_of(garage).is_empty(), "clean-bike garage spawns no loot pickups")
	_stand_for_garage_bike(garage)
	_aim_away_from(garage.interact_point() + Vector3.UP * 0.3)
	_check(garage.interaction_offer(_player).is_empty() and _player.current_interaction().is_empty(),
		"looking away from the clean bike offers no action")
	_aim_at(garage.interact_point() + Vector3.UP * 0.3)
	var offer := garage.interaction_offer(_player)
	_check(str(offer.get("id", "")) == "take_bike" and str(offer.get("label", "")) == "Swap Bike",
		"on foot aiming at the clean bike offers Swap Bike (%s)" % str(offer))
	_check(str(_player.current_interaction().get("id", "")) == "take_bike",
		"player's contextual interaction offers the aimed clean bike")
	await _mount_at_spawn()
	_place_player(garage.interact_point() + garage.global_transform.basis.z.normalized() * 1.4)
	_aim_at(garage.interact_point() + Vector3.UP * 0.3)
	_check(garage.interaction_offer(_player).is_empty(), "clean bike cannot be swapped from the bike")
	await _dismount_at_spawn()
	_place_player(garage.interact_point() + garage.global_transform.basis.z.normalized() * 4.0)
	_aim_at(garage.interact_point() + Vector3.UP * 0.3)
	_check(garage.interaction_offer(_player).is_empty(), "clean bike cannot be taken from 4 m away")
	_stand_for_garage_bike(garage)
	_bike.set_variant(BikeVariants.MTB)
	var old_bike_pos := _bike.global_position
	_check(garage.interact("take_bike", _player) and _bike.get_variant_id() == BikeVariants.GRAVEL,
		"Swap Bike switches the player's bike to the garage's gravel variant")
	_check(_bike._rig.model_scene_path().ends_with("gravel_bike.glb"),
		"garage swap binds the green gravel model")
	_check(bool(state.get("taken", false)) and garage.is_bike_taken(), "garage marks the clean bike as taken")
	var spot := garage.interact_point()
	_check(_bike.is_parked() and Vector2(_bike.global_position.x - spot.x, _bike.global_position.z - spot.z).length() < 0.1
		and _bike.global_position.distance_to(old_bike_pos) > 0.2,
		"swapped bike is parked at the garage workbench")
	_check(garage.get_node_or_null("CleanBike") == null and garage.interaction_offer(_player).is_empty()
		and not garage.interact("take_bike", _player),
		"taken clean garage removes its display and cannot be taken again")

	# A second clean garage with the bike already on the matching variant says Take Bike.
	var state2: Dictionary = {}
	var garage2 := GaragePOI.new()
	garage2.name = "TestCleanGarageSame"
	garage2.poi_id = "test:clean_same"
	garage2.state = state2
	garage2.clean_bike = true
	garage2.bike_variant = BikeVariants.GRAVEL
	garage2.position = Vector3(4.0, _terrain.height_at(4.0, 0.0), 0.0)
	_pois.add_child(garage2)
	await process_frame
	_stand_for_garage_bike(garage2)
	offer = garage2.interaction_offer(_player)
	_check(str(offer.get("id", "")) == "take_bike" and str(offer.get("label", "")) == "Take Bike",
		"matching clean bike offers Take Bike (%s)" % str(offer))
	_check(garage2.interact("take_bike", _player) and bool(state2.get("taken", false)),
		"Take Bike takes the matching clean bike")

	# Rebuild of a taken clean garage (fresh node with the same persisted state).
	_pois.remove_child(garage)
	garage.queue_free()
	await process_frame
	var rebuilt := GaragePOI.new()
	rebuilt.name = "TestCleanGarageTaken"
	rebuilt.poi_id = "test:clean"
	rebuilt.state = state
	rebuilt.clean_bike = true
	rebuilt.bike_variant = BikeVariants.GRAVEL
	_pois.add_child(rebuilt)
	await process_frame
	_stand_for_garage_bike(rebuilt)
	_check(rebuilt.is_bike_taken() and rebuilt.get_node_or_null("CleanBike") == null
		and rebuilt.interaction_offer(_player).is_empty(),
		"recreated clean garage stays taken (no display, no offer)")
	rebuilt.queue_free()
	garage2.queue_free()
	await process_frame
	_bike.set_variant(BikeVariants.MTB)
	await _park_bike_far()


# ---------------------------------------------------------------------------
# Shelter rest priority at night + cycle advancement
# ---------------------------------------------------------------------------
func _test_shelter_rest() -> void:
	await _park_bike_far()
	var sheds: Array = []
	for group in ["poi_shacks", "poi_garages"]:
		for n in get_nodes_in_group(group):
			var poi := n as Node3D
			if poi != null and _pickups_of(poi).size() > 0:
				sheds.append(poi)
	if sheds.is_empty():
		for group in ["poi_shacks", "poi_garages"]:
			for n in get_nodes_in_group(group):
				sheds.append(n)
	_check(not sheds.is_empty(), "found a shelter POI for night priority")
	if sheds.is_empty():
		return
	var poi: Node3D = sheds[0]
	var zone := poi.get_node("ShelterZone") as ShelterZone
	_cycle.set_time_of_day(0.85)
	_check(_cycle.is_night(), "night is active for priority test")
	var pickups := _pickups_of(poi)
	if not pickups.is_empty():
		var first := pickups[0]
		_place_for_pickup(first)
		var action := _player.current_interaction()
		_check(str(action.get("id", "")) == "pickup" and action.get("node") == first,
			"at night an aimed pickup item beats Rest until Sunrise (%s)" % str(action))
		for p in pickups:
			if p.is_queued_for_deletion():
				continue
			_place_for_pickup(p)
			var a := _player.current_interaction()
			if not a.is_empty():
				_player.perform_interaction(a)
			await process_frame
	_place_player(zone.global_position)
	_aim_flat(0.0, 0.0)
	var action2 := _player.current_interaction()
	_check(str(action2.get("id", "")) == "rest" and str(action2.get("label", "")) == "Rest until Sunrise",
		"after the shelter's items are picked, the night interaction is Rest until Sunrise (%s)" % str(action2))
	_check(action2.get("node") == zone, "Rest offer points at the ShelterZone node")
	_place_player(zone.global_position)
	_aim_flat(0.0, 0.0)
	_player.survival.stamina = 0.05
	_check(zone.interact("rest", _player), "shelter Rest succeeds at night")
	_check(absf(_cycle.time_of_day - 0.25) < 0.001 and not _cycle.is_night()
		and is_equal_approx(_player.survival.stamina, 1.0),
		"Rest until Sunrise advances to 0.25, ends night and refills stamina")
	_cycle.set_time_of_day(0.5)


## Verifies a bike display inside a garage rests on the floor and does not
## intersect any garage mesh (bench, shelves, crates, walls, tyre stacks).
func _test_display_clear(garage: GaragePOI, display: Node3D, label: String) -> void:
	var inv := garage.global_transform.affine_inverse()
	var bmin := Vector3(INF, INF, INF)
	var bmax := Vector3(-INF, -INF, -INF)
	var stack: Array[Node] = [display]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh == null:
				continue
			var xf := inv * mi.global_transform
			for surf in mi.mesh.get_surface_count():
				var verts: PackedVector3Array = mi.mesh.surface_get_arrays(surf)[Mesh.ARRAY_VERTEX]
				for v in verts:
					var p := xf * v
					bmin = bmin.min(p)
					bmax = bmax.max(p)
	_check(bmin.y >= 0.003 and bmin.y <= 0.03,
		"%s rests on the garage floor without sinking (gap %.3f m)" % [label, bmin.y])
	_check(bmin.x > -2.4 and bmax.x < 2.5 and bmin.z > -2.5 and bmax.z < 1.7,
		"%s sits in the clear garage bay (x %.2f..%.2f, z %.2f..%.2f)" % [label, bmin.x, bmax.x, bmin.z, bmax.z])

	# Exact triangle overlap test: build the garage mesh as a concave shape and
	# query the display's bounding box against it.
	var faces := PackedVector3Array()
	var model := garage.get_node("Model")
	stack = [model]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh == null:
				continue
			var xf := inv * mi.global_transform
			var f := mi.mesh.get_faces()
			for i in range(0, f.size(), 3):
				faces.append(xf * f[i])
				faces.append(xf * f[i + 1])
				faces.append(xf * f[i + 2])
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	var body := StaticBody3D.new()
	var probe_layer := 1 << 19
	body.collision_layer = probe_layer
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	garage.add_child(body)
	await physics_frame
	await physics_frame
	var box := BoxShape3D.new()
	var margin := 0.006
	box.size = (bmax - bmin) - Vector3.ONE * margin * 2.0
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = box
	params.transform = garage.global_transform * Transform3D(Basis.IDENTITY, (bmin + bmax) * 0.5)
	params.collision_mask = probe_layer
	var hits := garage.get_world_3d().direct_space_state.intersect_shape(params, 8)
	_check(hits.is_empty(),
		"%s does not clip any garage geometry (%d overlapping triangles)" % [label, hits.size()])
	garage.remove_child(body)
	body.queue_free()
	await process_frame


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
func _wait_until(cond: Callable, max_frames: int) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await process_frame
	return cond.call()


func _seeded_rng(seed_value: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return rng


func _layout_signature(layout: Array) -> Array:
	var out: Array = []
	for item: Dictionary in layout:
		out.append([item["id"], item["kind"], item["pos"], item["yaw"], item["radius"],
			bool(item.get("clean", false)), str(item.get("variant", "")), str(item.get("loot", {})),
			float(item.get("scale", 1.0)), int(item.get("variant", -1)) if item["kind"] == "berries" else -1])
	return out


func _kinds_of(layout: Array) -> Dictionary:
	var out := {}
	for item: Dictionary in layout:
		out[str(item["kind"])] = int(out.get(str(item["kind"]), 0)) + 1
	return out


func _valid_wreck_loot(loot: Variant) -> bool:
	if not (loot is Dictionary):
		return false
	var d := loot as Dictionary
	if d.is_empty():
		return false
	var parts := 0
	for id: String in d.keys():
		var count := int(d[id])
		if id == "scrap":
			if count < 1 or count > 3:
				return false
		elif ItemDB.is_part_item(id):
			var tier := int(ItemDB.get_item(id).get("tier", -1))
			if tier != ItemDB.Tier.BROKEN and tier != ItemDB.Tier.RUSTED:
				return false
			parts += count
		else:
			return false
	return parts >= 1 and parts <= 2


func _valid_shack_loot(loot: Dictionary) -> bool:
	var allowed := {"canned_food": 2, "water_bottle": 2, "empty_bottle": 2, "berries": 3}
	for id: String in loot.keys():
		if not allowed.has(id):
			return false
		var count := int(loot[id])
		if count < 1 or count > int(allowed[id]):
			return false
	return not loot.is_empty()


func _inv_snapshot(inv: Inventory) -> Array:
	var out: Array = []
	for slot in inv.slots:
		out.append(slot.duplicate())
	return out


func _restore_inv(inv: Inventory, snap: Array) -> void:
	for i in Inventory.SLOT_COUNT:
		inv.slots[i] = (snap[i] as Dictionary).duplicate()


func _fill_inv(inv: Inventory, id: String, stacks: int) -> void:
	var stack := ItemDB.stack_of(id)
	for i in Inventory.SLOT_COUNT:
		inv.slots[i] = {}
	for i in mini(stacks, Inventory.SLOT_COUNT):
		inv.slots[i] = {"id": id, "count": stack}


func _item_counts(inv: Inventory, ids: Array) -> Dictionary:
	var out := {}
	for id in ids:
		out[str(id)] = inv.count_of(str(id))
	return out


func _pickups_of(node: Node) -> Array[ItemPickup]:
	var out: Array[ItemPickup] = []
	for c in node.get_children():
		if c is ItemPickup and not c.is_queued_for_deletion():
			out.append(c as ItemPickup)
	return out


func _first_unpicked_bush() -> BerryBush:
	for b in get_nodes_in_group("poi_berries"):
		var bush := b as BerryBush
		if bush != null and not bush.is_picked():
			return bush
	return null


func _find_poi_by_id(poi_id: String) -> Node:
	for group in ["poi_berries", "poi_shacks", "poi_garages"]:
		for n in get_nodes_in_group(group):
			if str(n.get("poi_id")) == poi_id:
				return n
	return null


func _chunk_key_of(node: Node) -> Vector2i:
	var p := node.get_parent()
	while p != null and p != _pois:
		p = p.get_parent()
	if p == null:
		return Vector2i.ZERO
	var cs := _terrain.chunk_size
	return Vector2i(roundi(node.get_parent().position.x / cs), roundi(node.get_parent().position.z / cs))


func _place_player(pos: Vector3) -> void:
	_player.global_position = pos
	_player.velocity = Vector3.ZERO


func _aim_flat(yaw: float, pitch: float = 0.0) -> void:
	_player.rotation.y = yaw
	_player._pitch = pitch
	_player._head.rotation.x = pitch


func _aim_at(point: Vector3) -> void:
	var eye := _player.global_position + Vector3.UP * 1.6
	var d := point - eye
	_player.rotation.y = atan2(-d.x, -d.z)
	var flat := Vector2(d.x, d.z).length()
	var limit := deg_to_rad(_player.max_pitch_deg)
	_player._pitch = clampf(atan2(d.y, maxf(flat, 0.0001)), -limit, limit)
	_player._head.rotation.x = _player._pitch


func _aim_away_from(point: Vector3) -> void:
	var eye := _player.global_position + Vector3.UP * 1.6
	var d := point - eye
	_aim_flat(atan2(-d.x, -d.z) + PI, 0.0)


func _pickup_aim_point(p: ItemPickup) -> Vector3:
	return p.global_position + Vector3(0.0, 0.1, 0.0)


func _place_for_pickup(p: ItemPickup) -> void:
	_place_player(p.global_position + Vector3(0.8, 0.02, 0.8))
	_aim_at(_pickup_aim_point(p))


func _stand_for_garage_bike(garage: GaragePOI) -> void:
	var target := garage.interact_point() + Vector3.UP * 0.3
	var stand := garage.interact_point() + garage.global_transform.basis.z.normalized() * 1.4
	_place_player(stand)
	_aim_at(target)


func _park_bike_far() -> void:
	_cycle.set_time_of_day(0.5)
	if _player.is_on_bike():
		_cycle.set_time_of_day(0.5)
		_player._dismount()
	_bike.reset_to_spawn(Transform3D(Basis.IDENTITY, Vector3(5000.0, 0.0, 5000.0)))
	_bike.park()
	_place_player(Vector3(0.0, _terrain.height_at(0.0, 0.0) + 0.1, 0.0))


func _mount_at_spawn() -> void:
	_bike.reset_to_spawn(Transform3D(Basis.IDENTITY, Vector3(0.0, _terrain.height_at(0.0, 0.0) + 0.25, 0.0)))
	_bike.park()
	_place_player(_bike.global_position + Vector3(0.0, 0.1, 0.4))
	await process_frame
	if not _player.is_on_bike():
		_player._mount()
	await process_frame


func _dismount_at_spawn() -> void:
	if _player.is_on_bike():
		_player._dismount()
	await process_frame
	_place_player(Vector3(0.0, _terrain.height_at(0.0, 0.0) + 0.1, 0.0))


func _check(ok: bool, message: String) -> void:
	_checks += 1
	if ok:
		print("  ok   %s" % message)
	else:
		_failed.append(message)
		print("  FAIL %s" % message)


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
