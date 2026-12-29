class_name Inventory
extends RefCounted
## Ten-slot survival inventory. Each slot holds one stack: {"id": String, "count": int}
## or {} when empty. The player selects a slot to see what can be done with it.

signal changed

const SLOT_COUNT := 10

var slots: Array[Dictionary] = []
## Currently selected slot index, or -1 when nothing is selected.
var selected: int = -1


func _init() -> void:
	slots.resize(SLOT_COUNT)
	for i in SLOT_COUNT:
		slots[i] = {}


## Item id in a slot, or "" when the slot is empty.
func item_at(index: int) -> String:
	if index < 0 or index >= SLOT_COUNT:
		return ""
	return str(slots[index].get("id", ""))


func count_at(index: int) -> int:
	if index < 0 or index >= SLOT_COUNT:
		return 0
	return int(slots[index].get("count", 0))


## Definition of the selected item, or {} when the selection is empty.
func selected_item() -> Dictionary:
	var id := item_at(selected)
	return ItemDB.get_item(id) if not id.is_empty() else {}


func select(index: int) -> void:
	var next := index if index >= 0 and index < SLOT_COUNT and not slots[index].is_empty() else -1
	if next != selected:
		selected = next
		changed.emit()


func clear_selection() -> void:
	select(-1)


func count_of(id: String) -> int:
	var total := 0
	for slot in slots:
		if slot.get("id", "") == id:
			total += int(slot.get("count", 0))
	return total


func used_slots() -> int:
	var n := 0
	for slot in slots:
		if not slot.is_empty():
			n += 1
	return n


func free_slots() -> int:
	return SLOT_COUNT - used_slots()


## True when `count` more of `id` would fit (into existing stacks or empty slots).
func can_add(id: String, count: int = 1) -> bool:
	if not ItemDB.has_item(id) or count <= 0:
		return false
	var stack := ItemDB.stack_of(id)
	var room := 0
	for slot in slots:
		if slot.is_empty():
			room += stack
		elif slot.get("id", "") == id:
			room += stack - int(slot.get("count", 0))
		if room >= count:
			return true
	return room >= count


## Adds up to `count` items; returns how many did NOT fit (0 = everything stored).
func add(id: String, count: int = 1) -> int:
	if not ItemDB.has_item(id) or count <= 0:
		return count
	var stack := ItemDB.stack_of(id)
	var left := count
	for slot in slots:
		if left <= 0:
			break
		if slot.get("id", "") == id and int(slot.get("count", 0)) < stack:
			var take := mini(stack - int(slot.get("count", 0)), left)
			slot["count"] = int(slot.get("count", 0)) + take
			left -= take
	for i in SLOT_COUNT:
		if left <= 0:
			break
		if slots[i].is_empty():
			var take := mini(stack, left)
			slots[i] = {"id": id, "count": take}
			left -= take
	if left != count:
		changed.emit()
	return left


## Removes `count` of `id` from anywhere in the bag; returns false (and changes nothing) if there are not enough.
func remove(id: String, count: int = 1) -> bool:
	if count <= 0:
		return true
	if count_of(id) < count:
		return false
	var left := count
	for i in range(SLOT_COUNT - 1, -1, -1):
		if left <= 0:
			break
		if slots[i].get("id", "") != id:
			continue
		var take := mini(int(slots[i].get("count", 0)), left)
		slots[i]["count"] = int(slots[i].get("count", 0)) - take
		left -= take
		if int(slots[i]["count"]) <= 0:
			slots[i] = {}
			if selected == i:
				selected = -1
	changed.emit()
	return true


## Uses one item from the selected slot. Returns the item definition that was
## used (plus {"used_slot": index}) or {} when the selected item is not usable.
func use_selected() -> Dictionary:
	var def := selected_item()
	if def.is_empty() or not def.has("action"):
		return {}
	var index := selected
	var id := str(def["id"])
	if not remove(id, 1):
		return {}
	var result := def.duplicate()
	result["used_slot"] = index
	var returns := str(def.get("returns", ""))
	if not returns.is_empty():
		add(returns, 1)
	return result


## First slot holding an item whose kind matches `kind` for the given part item
## check, choosing the lowest condition tier available. Returns {"slot", "id", "tier"} or {}.
func lowest_part_for_kind(kind: String) -> Dictionary:
	var best := {}
	for i in SLOT_COUNT:
		var id := item_at(i)
		if not ItemDB.is_part_item(id):
			continue
		var def := ItemDB.get_item(id)
		if str(def.get("part", "")) != kind:
			continue
		var tier := int(def.get("tier", 0))
		if best.is_empty() or tier < int(best["tier"]):
			best = {"slot": i, "id": id, "tier": tier}
	return best
