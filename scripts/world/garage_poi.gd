class_name GaragePOI
extends Node3D
## Roadside garage point of interest. Either a rare clean rideable bike (taken
## or swapped in for the player's current bike) or a wrecked/rusty bike whose
## Broken/Rusted part items and Scrap lie visibly on the garage floor to be
## picked up one by one by hand. Also a shelter zone (Rest until Sunrise on
## foot inside at night via its ShelterZone child).

const GARAGE_MODEL := "res://assets/structures/abandoned_garage.glb"
## Local floor spots in front of the workbench where wreck loot sits, one per
## item stack, sorted by item id so placement is deterministic on every reload.
const LOOT_SLOTS: Array[Vector3] = [
	Vector3(-1.15, 0.0, 1.32),
	Vector3(-0.42, 0.0, 1.38),
	Vector3(0.62, 0.0, 1.38),
	Vector3(1.32, 0.0, 1.32),
]
## Size of the shelter volume created at the model's ShelterCenter marker.
@export var shelter_radius: float = 3.8
@export var shelter_height: float = 4.5
## Clear floor spot where the bike display sits: metres in front (toward the
## open bay) of the LootSpawn_Workbench marker, clear of the bench and shelves.
@export var bike_spot_offset: float = 1.55

## Set by WorldPOIs before add_child.
var poi_id: String = ""
var state: Dictionary = {}
var clean_bike: bool = false
var bike_variant: String = ""
var loot: Dictionary = {}

var _interact_point: Vector3 = Vector3.ZERO
var _display: Node3D = null
var _rust_material: StandardMaterial3D = null


func _enter_tree() -> void:
	add_to_group("interactables")
	add_to_group("poi_garages")


func _ready() -> void:
	var packed := load(GARAGE_MODEL) as PackedScene
	assert(packed != null, "GaragePOI: cannot load %s." % GARAGE_MODEL)
	var model := packed.instantiate() as Node3D
	model.name = "Model"
	add_child(model)

	var marker := model.find_child("LootSpawn_Workbench", true, false) as Node3D
	assert(marker != null, "GaragePOI: garage model has no LootSpawn_Workbench marker.")
	# Park the bike on the clear floor in front of the workbench (the marker is
	# on the bench itself, so placing the display there would clip the bench).
	var bench_local := to_local(marker.global_position)
	var bike_local := Vector3(bench_local.x, 0.0, bench_local.z - bike_spot_offset)
	# The display and a swapped-in bike both stand on the garage floor slab
	# (local y = 0), which WorldPOIs sits just above the rendered terrain.
	_interact_point = global_transform * bike_local

	var center := model.find_child("ShelterCenter", true, false) as Node3D
	assert(center != null, "GaragePOI: garage model has no ShelterCenter marker.")
	var zone := ShelterZone.new()
	zone.name = "ShelterZone"
	zone.radius = shelter_radius
	zone.vertical_range = shelter_height
	zone.position = to_local(center.global_position)
	add_child(zone)

	_build_display()
	_spawn_loot_pickups()


## True when this garage holds a clean rideable bike that is still there.
func has_clean_bike() -> bool:
	return clean_bike


## True once the clean bike was taken / swapped in.
func is_bike_taken() -> bool:
	return bool(state.get("taken", false))


## True once the wrecked bike was searched.
func is_looted() -> bool:
	return bool(state.get("looted", false))


## World-space point where the bike sits.
func interact_point() -> Vector3:
	return _interact_point


func interaction_offer(player: Node) -> Dictionary:
	if not clean_bike or is_bike_taken():
		return {}
	var p := player as Player
	if p == null or p.is_on_bike():
		return {}
	var hit := p.aim_distance_to(self)
	if hit > p.aim_range:
		return {}
	var same := false
	if is_inside_tree():
		var bike := get_tree().get_first_node_in_group("bike") as Bike
		same = bike != null and bike.get_variant_id() == bike_variant
	var label := "Take Bike" if same else "Swap Bike"
	return {"id": "take_bike", "label": label, "distance": hit, "node": self}


## Distance along the aim ray to the clean bike display's bounds (plus assist).
func aim_test(origin: Vector3, dir: Vector3, assist: float, max_dist: float) -> float:
	var spot := to_local(_interact_point)
	# The clean display lies side-on along local X in front of the workbench.
	var box := AABB(Vector3(spot.x - 0.95, -0.15, spot.z - 0.45),
		Vector3(1.9, 1.55, 0.9)).grow(assist)
	return Aim.ray_aabb_local(self, origin, dir, box, max_dist)


func interact(id: String, player: Node) -> bool:
	if id == "take_bike":
		return _take_bike()
	return false


## Spawns one pickable item per loot stack on the garage floor (skipping items
## already picked in this session so a rebuilt chunk never respawns them).
func _spawn_loot_pickups() -> void:
	if clean_bike or loot.is_empty() or is_looted():
		return
	var keys: Array = loot.keys()
	keys.sort()
	assert(keys.size() <= LOOT_SLOTS.size(), "GaragePOI: more loot stacks than loot slots.")
	for i in mini(keys.size(), LOOT_SLOTS.size()):
		var item_id := str(keys[i])
		if _is_item_picked(item_id):
			continue
		var pickup := ItemPickup.new()
		pickup.name = "Loot_%s" % item_id
		pickup.item_id = item_id
		pickup.count = int(loot[item_id])
		pickup.pickup_key = item_id
		pickup.state = state
		pickup.position = LOOT_SLOTS[i]
		pickup.rotation.y = float(i) * 0.55
		pickup.picked.connect(_on_pickup_picked)
		add_child(pickup)
	_refresh_looted()


func _is_item_picked(item_id: String) -> bool:
	var picked_items: Dictionary = state.get("picked_items", {})
	return bool(picked_items.get(item_id, false))


func _on_pickup_picked(_item_id: String, _count: int) -> void:
	_refresh_looted()


func _refresh_looted() -> void:
	if clean_bike or loot.is_empty():
		return
	var picked_items: Dictionary = state.get("picked_items", {})
	for id: String in loot.keys():
		if not bool(picked_items.get(id, false)):
			return
	state["looted"] = true


func _take_bike() -> bool:
	if not clean_bike or is_bike_taken():
		return false
	if not is_inside_tree():
		return false
	var bike := get_tree().get_first_node_in_group("bike") as Bike
	if bike == null:
		return false
	if not bike.set_variant(bike_variant):
		return false
	# The clean bike replaces the active one right here at the garage, ready
	# to mount; the player's old bike is swapped away.
	bike.park()
	var spot := Vector3(_interact_point.x, _interact_point.y + 0.05, _interact_point.z)
	var yaw := global_rotation.y + PI
	bike.reset_to_spawn(Transform3D(Basis(Vector3.UP, yaw), spot))
	state["taken"] = true
	_clear_display()
	AudioManager.sfx("bike_swap", -2.0)
	return true


func _build_display() -> void:
	if clean_bike:
		if is_bike_taken():
			return
		var path := BikeVariants.model_path(bike_variant)
		_display = _make_bike_model(path)
		_display.name = "CleanBike"
		# Side profile faces the open bay (local -Z), so the bike reads clearly from the road.
		_display.rotation.y = PI * 0.5
		_place_display(_display, 0.005)
	else:
		# The wrecked bike stays in the bay even after its loose parts are taken.
		_display = _make_bike_model(BikeVariants.model_path(BikeVariants.DEFAULT))
		_display.name = "WreckedBike"
		_apply_override(_display, _get_rust_material())
		_display.rotation_degrees = Vector3(6.0, 84.0, 78.0)
		_place_display(_display, 0.012)


## Places `display` at the bike spot and lifts it so its lowest vertex rests
## exactly on the garage floor (local y = 0), never sinking into it.
func _place_display(display: Node3D, clearance: float) -> void:
	var local := to_local(_interact_point)
	local.y = 0.0
	display.position = local
	add_child(display)
	display.position.y += clearance - _lowest_local_y(display)


## Lowest vertex of every mesh under `node`, in this garage's local space.
func _lowest_local_y(node: Node3D) -> float:
	var lowest := INF
	var inv := global_transform.affine_inverse()
	var stack: Array[Node] = [node]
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
				var arrays := mi.mesh.surface_get_arrays(surf)
				var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				for v in verts:
					lowest = minf(lowest, (xf * v).y)
	return lowest


func _make_bike_model(path: String) -> Node3D:
	var packed := load(path) as PackedScene
	assert(packed != null, "GaragePOI: cannot load bike model %s." % path)
	return packed.instantiate() as Node3D


func _clear_display() -> void:
	if _display != null and is_instance_valid(_display):
		if _display.get_parent() == self:
			remove_child(_display)
		_display.queue_free()
	_display = null


func _get_rust_material() -> StandardMaterial3D:
	if _rust_material == null:
		_rust_material = StandardMaterial3D.new()
		_rust_material.albedo_color = Color(0.36, 0.22, 0.14)
		_rust_material.roughness = 0.95
		_rust_material.metallic = 0.15
	return _rust_material


func _apply_override(node: Node, mat: Material) -> void:
	if node is MeshInstance3D:
		(node as MeshInstance3D).material_override = mat
	for child in node.get_children():
		_apply_override(child, mat)
