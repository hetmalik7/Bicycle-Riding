class_name ShackPOI
extends Node3D
## Roadside shack point of interest: a one-time food/water cache (canned food,
## water bottle, empty bottle, berries) searched at the porch, plus a shelter
## zone (Rest until Sunrise on foot inside at night via its ShelterZone child).

const SHACK_MODEL := "res://assets/structures/roadside_shack.glb"
## Local spots for the food/water cache items: the crate beside the porch
## marker and clear spots on the porch deck. Sorted by item id for determinism.
const LOOT_SLOTS: Array[Vector3] = [
	Vector3(-1.32, 0.49, -2.26),
	Vector3(-0.72, 0.015, -2.85),
	Vector3(-0.06, 0.015, -2.98),
	Vector3(0.62, 0.015, -2.82),
]
## Shelter volume on the porch.
@export var shelter_radius: float = 3.0
@export var shelter_height: float = 4.0

## Set by WorldPOIs before add_child.
var poi_id: String = ""
var state: Dictionary = {}
var loot: Dictionary = {}

var _interact_point: Vector3 = Vector3.ZERO


func _enter_tree() -> void:
	add_to_group("interactables")
	add_to_group("poi_shacks")


func _ready() -> void:
	var packed := load(SHACK_MODEL) as PackedScene
	assert(packed != null, "ShackPOI: cannot load %s." % SHACK_MODEL)
	var model := packed.instantiate() as Node3D
	model.name = "Model"
	add_child(model)

	var marker := model.find_child("LootSpawn_Porch", true, false) as Node3D
	assert(marker != null, "ShackPOI: shack model has no LootSpawn_Porch marker.")
	var world_spot := global_transform * marker.position
	# Anchor the search point to the shack's porch/floor slab (local y = 0),
	# which WorldPOIs seats just above the rendered terrain.
	_interact_point = Vector3(world_spot.x, global_position.y, world_spot.z)

	var center := model.find_child("ShelterCenter", true, false) as Node3D
	assert(center != null, "ShackPOI: shack model has no ShelterCenter marker.")
	var zone := ShelterZone.new()
	zone.name = "ShelterZone"
	zone.radius = shelter_radius
	zone.vertical_range = shelter_height
	zone.position = center.position
	add_child(zone)

	_spawn_loot_pickups()


func is_looted() -> bool:
	return bool(state.get("looted", false))


func interact_point() -> Vector3:
	return _interact_point


## Spawns one pickable item per loot stack on the porch/crate (skipping items
## already picked this session).
func _spawn_loot_pickups() -> void:
	if loot.is_empty() or is_looted():
		return
	var keys: Array = loot.keys()
	keys.sort()
	assert(keys.size() <= LOOT_SLOTS.size(), "ShackPOI: more loot stacks than loot slots.")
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
		pickup.rotation.y = float(i) * 0.7
		pickup.picked.connect(_on_pickup_picked)
		add_child(pickup)
	_refresh_looted()


func _is_item_picked(item_id: String) -> bool:
	var picked_items: Dictionary = state.get("picked_items", {})
	return bool(picked_items.get(item_id, false))


func _on_pickup_picked(_item_id: String, _count: int) -> void:
	_refresh_looted()


func _refresh_looted() -> void:
	if loot.is_empty():
		return
	var picked_items: Dictionary = state.get("picked_items", {})
	for id: String in loot.keys():
		if not bool(picked_items.get(id, false)):
			return
	state["looted"] = true
