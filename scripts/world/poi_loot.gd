class_name PoiLoot
extends RefCounted
## Deterministic loot rolls for garages and shacks, plus a batch inventory
## fit check so a container is only marked looted when everything fits.


## Wrecked bike in a garage: 1..2 Broken/Rusted part items plus scrap.
static func roll_garage_wreck(rng: RandomNumberGenerator) -> Dictionary:
	var loot := {}
	var parts := rng.randi_range(1, 2)
	for i in parts:
		var kind: String = ItemDB.PART_KINDS[rng.randi_range(0, ItemDB.PART_KINDS.size() - 1)]
		# Most spare parts in a wreck are broken; the rest are rusted.
		var tier: int = ItemDB.Tier.RUSTED if rng.randf() < 0.4 else ItemDB.Tier.BROKEN
		var id := ItemDB.part_item_id(kind, tier)
		loot[id] = int(loot.get(id, 0)) + 1
	loot["scrap"] = rng.randi_range(1, 3)
	return loot


## Roadside shack cache: canned food, water bottle, empty bottle, berries.
## Rolls are kept sparse so a shack feels worth finding but not guaranteed.
static func roll_shack(rng: RandomNumberGenerator) -> Dictionary:
	var loot := {}
	if rng.randf() < 0.45:
		loot["canned_food"] = rng.randi_range(1, 2)
	if rng.randf() < 0.50:
		loot["water_bottle"] = rng.randi_range(1, 2)
	if rng.randf() < 0.30:
		loot["empty_bottle"] = rng.randi_range(1, 2)
	if rng.randf() < 0.35:
		loot["berries"] = rng.randi_range(1, 3)
	if loot.is_empty():
		loot["canned_food"] = 1
	return loot


## True when every stack in `loot` fits into `inv` at once.
static func can_fit_all(inv: Inventory, loot: Dictionary) -> bool:
	if inv == null:
		return false
	var slots: Array = []
	for s in inv.slots:
		slots.append(s.duplicate())
	for id: String in loot.keys():
		var left := int(loot[id])
		if left <= 0:
			continue
		if not ItemDB.has_item(id):
			return false
		var stack := ItemDB.stack_of(id)
		for s: Dictionary in slots:
			if left <= 0:
				break
			if str(s.get("id", "")) == id and int(s.get("count", 0)) < stack:
				var take := mini(stack - int(s.get("count", 0)), left)
				s["count"] = int(s.get("count", 0)) + take
				left -= take
		for i in slots.size():
			if left <= 0:
				break
			if (slots[i] as Dictionary).is_empty():
				var take2 := mini(stack, left)
				slots[i] = {"id": id, "count": take2}
				left -= take2
		if left > 0:
			return false
	return true


## Adds the whole loot batch if it all fits; leaves the bag untouched on failure.
static func add_all(inv: Inventory, loot: Dictionary) -> bool:
	if not can_fit_all(inv, loot):
		return false
	for id: String in loot.keys():
		if inv.add(id, int(loot[id])) != 0:
			return false
	return true
