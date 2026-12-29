class_name ItemDB
extends RefCounted
## Item definitions for the survival inventory, loot and bike repair parts.
##
## Part items carry a condition tier in their name ("Broken" / "Rusted" / "Old" /
## "Flawless"); a better tier repairs more of the bike part's condition when held
## on the repair button.

enum Tier { BROKEN = 0, RUSTED = 1, OLD = 2, FLAWLESS = 3 }

const TIER_NAMES: Array[String] = ["Broken", "Rusted", "Old", "Flawless"]
## Fraction of a bike part's condition restored by each tier.
const TIER_REPAIR: Array[float] = [0.25, 0.5, 0.75, 1.0]
## Condition thresholds (lower bound) for each tier name: Broken < Rusted < Old < Flawless.
const CONDITION_TIER_FLOORS: Array[float] = [0.0, 0.25, 0.55, 0.85]

## Bike damageable parts and the part-item kind that repairs each of them.
const BIKE_PARTS: Array[String] = ["wheel_front", "wheel_rear", "chain", "brakes", "fork"]
const PART_ITEM_KIND := {
	"wheel_front": "wheel",
	"wheel_rear": "wheel",
	"chain": "chain",
	"brakes": "brakes",
	"fork": "fork",
}
const BIKE_PART_NAMES := {
	"wheel_front": "Front Wheel",
	"wheel_rear": "Rear Wheel",
	"chain": "Chain & Cranks",
	"brakes": "Brakes",
	"fork": "Fork & Frame",
}
const PART_KINDS: Array[String] = ["wheel", "chain", "brakes", "fork"]
const PART_KIND_NAMES := {
	"wheel": "Wheel",
	"chain": "Chain",
	"brakes": "Brakes",
	"fork": "Fork",
}

const SCRAP_COST_PER_REPAIR := 2

const _ICON_BASE := "res://assets/ui/item_%s.png"

static var _cache: Dictionary = {}


## Full item definition for an item id, or {} when unknown.
static func get_item(id: String) -> Dictionary:
	if _cache.is_empty():
		_build_cache()
	return _cache.get(id, {})


static func has_item(id: String) -> bool:
	return not get_item(id).is_empty()


static func name_of(id: String) -> String:
	return str(get_item(id).get("name", id))


static func icon_of(id: String) -> Texture2D:
	var path := str(get_item(id).get("icon", ""))
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D


static func stack_of(id: String) -> int:
	return int(get_item(id).get("stack", 1))


## Condition tier index (0..3) for a 0..1 condition value.
static func condition_tier(condition: float) -> int:
	var tier := 0
	for i in CONDITION_TIER_FLOORS.size():
		if condition >= CONDITION_TIER_FLOORS[i]:
			tier = i
	return tier


static func condition_name(condition: float) -> String:
	return TIER_NAMES[condition_tier(condition)]


## Part item id for a part kind + tier, e.g. ("wheel", Tier.OLD) -> "wheel_old".
static func part_item_id(kind: String, tier: int) -> String:
	return "%s_%s" % [kind, TIER_NAMES[tier].to_lower()]


static func is_part_item(id: String) -> bool:
	return str(get_item(id).get("type", "")) == "part"


## Repair recipe text for a bike part using the given part item: "Old Wheel + 2 Scrap".
static func repair_cost_text(item_id: String) -> String:
	return "%s + %d Scrap" % [name_of(item_id), SCRAP_COST_PER_REPAIR]


static func _build_cache() -> void:
	_cache = {}
	_add("scrap", "Scrap", "res://assets/ui/item_scrap.png", 10, {"type": "scrap"})
	_add("berries", "Berries", "res://assets/ui/item_berries.png", 5,
		{"type": "food", "hunger": 10.0, "hydration": 12.0, "action": "Eat"})
	_add("canned_food", "Canned Food", "res://assets/ui/item_canned_food.png", 3,
		{"type": "food", "hunger": 35.0, "hydration": 0.0, "action": "Eat"})
	_add("water_bottle", "Water Bottle", "res://assets/ui/item_water_bottle.png", 3,
		{"type": "drink", "hunger": 0.0, "hydration": 40.0, "action": "Drink", "returns": "empty_bottle"})
	_add("empty_bottle", "Empty Bottle", "res://assets/ui/item_empty_bottle.png", 3, {"type": "bottle"})
	var icons := {
		"wheel": "res://assets/ui/item_part_wheel.png",
		"chain": "res://assets/ui/item_part_chain.png",
		"brakes": "res://assets/ui/item_part_brakes.png",
		"fork": "res://assets/ui/item_part_fork.png",
	}
	for kind in PART_KINDS:
		for tier in TIER_NAMES.size():
			var id := part_item_id(kind, tier)
			_add(id, "%s %s" % [TIER_NAMES[tier], PART_KIND_NAMES[kind]], icons[kind], 3,
				{"type": "part", "part": kind, "tier": tier})


static func _add(id: String, display_name: String, icon: String, stack: int, extra: Dictionary) -> void:
	var def := {"id": id, "name": display_name, "icon": icon, "stack": stack}
	def.merge(extra)
	_cache[id] = def
