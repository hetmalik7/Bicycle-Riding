extends SceneTree
## Headless check for the v0.2 data layer: ItemDB, the ten-slot Inventory and
## the Survival needs (drain/refill rates, blocking rules, consumables).
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_survival_inventory.gd
## Exits with code 0 when every check passes, 1 otherwise.

var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_item_db()
	_test_inventory()
	_test_survival()
	_finished()


func _test_item_db() -> void:
	_check(ItemDB.name_of("scrap") == "Scrap", "scrap is named 'Scrap'")
	_check(ItemDB.stack_of("scrap") == 10, "scrap stacks x10")
	_check(ItemDB.stack_of("berries") == 5, "berries stack x5")
	_check(ItemDB.stack_of("canned_food") == 3, "canned food stacks x3")
	_check(ItemDB.stack_of("water_bottle") == 3 and ItemDB.stack_of("empty_bottle") == 3,
		"water and empty bottles stack x3")
	_check(ItemDB.get_item("canned_food").get("action", "") == "Eat"
		and ItemDB.get_item("berries").get("action", "") == "Eat",
		"berries and canned food are Eat items")
	_check(ItemDB.get_item("water_bottle").get("action", "") == "Drink"
		and ItemDB.get_item("water_bottle").get("returns", "") == "empty_bottle",
		"water bottle is a Drink item that returns an Empty Bottle")
	_check(ItemDB.get_item("empty_bottle").get("action", "") == "",
		"empty bottle has no use action by itself")
	_check(not ItemDB.has_item("spare") and ItemDB.get_item("spare").is_empty(),
		"there is no 'Spare' item")

	var icons_ok := true
	for id in ["scrap", "berries", "canned_food", "water_bottle", "empty_bottle",
			"wheel_rusted", "chain_old", "brakes_broken", "fork_flawless"]:
		if not ItemDB.has_item(id) or ItemDB.icon_of(id) == null:
			icons_ok = false
	_check(icons_ok, "every basic item and part has a definition and a PNG icon")
	_check(ItemDB.icon_of("does_not_exist") == null, "unknown item has no icon")

	_check(ItemDB.condition_tier(0.0) == ItemDB.Tier.BROKEN and ItemDB.condition_tier(0.24) == ItemDB.Tier.BROKEN,
		"condition < 0.25 is Broken")
	_check(ItemDB.condition_tier(0.25) == ItemDB.Tier.RUSTED and ItemDB.condition_tier(0.54) == ItemDB.Tier.RUSTED,
		"condition 0.25..0.54 is Rusted")
	_check(ItemDB.condition_tier(0.55) == ItemDB.Tier.OLD and ItemDB.condition_tier(0.84) == ItemDB.Tier.OLD,
		"condition 0.55..0.84 is Old")
	_check(ItemDB.condition_tier(0.85) == ItemDB.Tier.FLAWLESS and ItemDB.condition_tier(1.0) == ItemDB.Tier.FLAWLESS,
		"condition >= 0.85 is Flawless")
	_check(ItemDB.condition_name(0.1) == "Broken" and ItemDB.condition_name(0.4) == "Rusted"
		and ItemDB.condition_name(0.7) == "Old" and ItemDB.condition_name(1.0) == "Flawless",
		"condition names are Broken / Rusted / Old / Flawless")
	_check(ItemDB.TIER_REPAIR.size() == 4 and is_equal_approx(ItemDB.TIER_REPAIR[0], 0.25)
		and is_equal_approx(ItemDB.TIER_REPAIR[1], 0.5) and is_equal_approx(ItemDB.TIER_REPAIR[2], 0.75)
		and is_equal_approx(ItemDB.TIER_REPAIR[3], 1.0),
		"repair effectiveness: Broken 25%, Rusted 50%, Old 75%, Flawless 100%")
	_check(ItemDB.SCRAP_COST_PER_REPAIR == 2, "each repair costs 2 Scrap")

	var parts_ok := true
	for kind in ItemDB.PART_KINDS:
		for tier in 4:
			var id := ItemDB.part_item_id(kind, tier)
			if not ItemDB.has_item(id) or not ItemDB.is_part_item(id):
				parts_ok = false
			if ItemDB.stack_of(id) != 3 or ItemDB.icon_of(id) == null:
				parts_ok = false
			if int(ItemDB.get_item(id).get("tier", -1)) != tier or str(ItemDB.get_item(id).get("part", "")) != kind:
				parts_ok = false
	_check(parts_ok, "4 part kinds x 4 tiers exist, stack x3, carry kind + tier")
	_check(ItemDB.part_item_id("wheel", ItemDB.Tier.RUSTED) == "wheel_rusted"
		and ItemDB.name_of("wheel_rusted") == "Rusted Wheel",
		"part item ids are <kind>_<tier>, e.g. wheel_rusted = 'Rusted Wheel'")
	_check(ItemDB.name_of("brakes_broken") == "Broken Brakes" and ItemDB.name_of("fork_flawless") == "Flawless Fork",
		"part display names read '<Tier> <Kind>'")
	_check(not ItemDB.is_part_item("scrap"), "scrap is not a part item")
	_check(ItemDB.repair_cost_text("wheel_old") == "Old Wheel + 2 Scrap",
		"repair recipe text reads 'Old Wheel + 2 Scrap'")
	_check(ItemDB.BIKE_PARTS.size() == 5 and ItemDB.BIKE_PARTS[0] == "wheel_front"
		and ItemDB.BIKE_PARTS[1] == "wheel_rear" and ItemDB.BIKE_PARTS[2] == "chain"
		and ItemDB.BIKE_PARTS[3] == "brakes" and ItemDB.BIKE_PARTS[4] == "fork",
		"five damageable bike parts")
	_check(ItemDB.PART_ITEM_KIND["wheel_front"] == "wheel" and ItemDB.PART_ITEM_KIND["wheel_rear"] == "wheel"
		and ItemDB.PART_ITEM_KIND["fork"] == "fork", "front + rear wheels use Wheel parts; fork uses Fork parts")


func _test_inventory() -> void:
	var inv := Inventory.new()
	_check(inv.slots.size() == 10 and inv.used_slots() == 0 and inv.free_slots() == 10,
		"bag starts with 10 empty real slots")
	_check(inv.selected == -1 and inv.selected_item().is_empty(), "nothing selected at start")
	_check(inv.add("scrap", 13) == 0, "add 13 Scrap fits")
	_check(inv.item_at(0) == "scrap" and inv.count_at(0) == 10, "Scrap fills slot 0 to its stack of 10")
	_check(inv.item_at(1) == "scrap" and inv.count_at(1) == 3, "leftover Scrap spills into slot 1")
	_check(inv.count_of("scrap") == 13 and inv.used_slots() == 2, "count_of / used_slots reflect stacks")
	_check(inv.add("scrap", 8) == 0, "adding 8 more Scrap fits: 7 top up slot 1, 1 starts slot 2")
	_check(inv.count_at(1) == 10 and inv.count_at(2) == 1 and inv.free_slots() == 7,
		"second Scrap stack is full and the third holds 1")

	# No signal on a no-op, signal on change.
	var hits := [0]
	inv.changed.connect(func() -> void: hits[0] += 1)
	inv.remove("canned_food", 1)
	_check(hits[0] == 0, "failed remove does not emit changed")
	inv.add("berries", 2)
	_check(hits[0] == 1, "adding items emits changed once")
	inv.remove("berries", 1)
	_check(hits[0] == 2 and inv.count_of("berries") == 1, "remove takes one off the stack")

	# Selection.
	inv.select(0)
	_check(inv.selected == 0 and str(inv.selected_item().get("id", "")) == "scrap",
		"select(0) selects the Scrap stack")
	inv.select(7)
	_check(inv.selected == -1, "selecting an empty slot clears the selection")
	inv.select(0)
	inv.clear_selection()
	_check(inv.selected == -1, "clear_selection deselects")

	# Fill the bag completely: 7 free slots left -> 7 more item kinds of 1 each.
	for id in ["berries", "canned_food", "water_bottle", "empty_bottle",
			"wheel_broken", "chain_old", "brakes_flawless"]:
		_check(inv.add(id, 1) == 0, "fits %s" % id)
	_check(inv.free_slots() == 0 and inv.used_slots() == 10, "all 10 slots are used")
	_check(not inv.can_add("fork_rusted", 1), "can_add is false for a new item when every slot is full")
	_check(inv.add("fork_rusted", 1) == 1, "adding a new item to a full bag is refused (returns leftover 1)")
	_check(inv.add("scrap", 1) == 0 and inv.count_at(2) == 2, "a full bag still tops up an existing stack with room")
	_check(inv.add("berries", 5) == 2 and inv.count_of("berries") == 5,
		"full bag stores only the 3 that fit on the existing Berries stack, returns 2")
	_check(inv.count_of("fork_rusted") == 0, "refused item was not added anywhere")

	# Removing from a selected slot clears the selection when it empties.
	var slot_b := inv.slots.size()
	var idx_water := -1
	for i in slot_b:
		if inv.item_at(i) == "water_bottle":
			idx_water = i
	_check(idx_water >= 0, "water bottle has a slot")
	inv.select(idx_water)
	_check(inv.remove("water_bottle", 1), "removing the last water bottle works")
	_check(inv.selected == -1, "emptying the selected slot clears the selection")

	# lowest_part_for_kind picks the worst (lowest tier) part in the bag.
	var inv2 := Inventory.new()
	inv2.add("wheel_old", 1)
	inv2.add("wheel_rusted", 1)
	inv2.add("wheel_flawless", 1)
	inv2.add("chain_old", 1)
	var pick := inv2.lowest_part_for_kind("wheel")
	_check(not pick.is_empty() and str(pick["id"]) == "wheel_rusted" and int(pick["tier"]) == 1,
		"lowest_part_for_kind picks the lowest wheel tier (Rusted)")
	_check(str(inv2.lowest_part_for_kind("chain")["id"]) == "chain_old", "chain pick ignores wheels")
	_check(inv2.lowest_part_for_kind("brakes").is_empty(), "no brakes part -> empty pick")

	# Lowest tier part item is stackable up to 3 and add fills the existing stack first.
	_check(inv2.add("wheel_rusted", 2) == 0 and inv2.count_of("wheel_rusted") == 3,
		"part items stack to 3")


func _test_survival() -> void:
	var s := Survival.new()
	_check(s.stamina == 1.0 and s.hydration == 1.0 and s.hunger == 1.0, "needs start full")
	_check(s.can_pedal() and not s.is_blocked(), "full needs allow pedalling")

	# Drain rates: ~20 minutes for a full hydration/hunger bar while idle.
	s.tick(600.0, false, false, false)
	_check(is_equal_approx(s.hydration, 0.5) and is_equal_approx(s.hunger, 0.5),
		"hydration + hunger drain to 50%% after 600 s idle (%.3f, %.3f)" % [s.hydration, s.hunger])
	s.tick(600.0, false, false, false)
	_check(is_equal_approx(s.hydration, 0.0) and is_equal_approx(s.hunger, 0.0),
		"both needs reach zero after 1200 s (%.3f, %.3f)" % [s.hydration, s.hunger])
	_check(is_equal_approx(s.stamina, 1.0), "standing still keeps stamina full")

	# Signal fires for a hydration-only change (regression).
	var hits := [0]
	s.changed.connect(func() -> void: hits[0] += 1)
	s.tick(10.0, false, false, false, true)  # resting: only stamina changes (already full)
	_check(hits[0] == 0, "tick with no value change emits nothing")
	var s2 := Survival.new()
	var s2_hits := [0]
	s2.changed.connect(func() -> void: s2_hits[0] += 1)
	s2.stamina = 0.5
	s2.tick(1.0, false, false, false)
	_check(s2_hits[0] == 1 and s2.stamina > 0.5, "tick that changes no stamina value still emits changed (needs)")

	# Pedalling drains stamina and speeds up the need drain.
	var p := Survival.new()
	p.tick(10.0, true, false, false)
	_check(is_equal_approx(p.stamina, 1.0 - 10.0 * Survival.STAMINA_PEDAL_DRAIN),
		"pedalling 10 s drains stamina at %.4f/s (%.3f)" % [Survival.STAMINA_PEDAL_DRAIN, p.stamina])
	var full_drain_time := 1.0 / Survival.STAMINA_PEDAL_DRAIN
	_check(full_drain_time >= 180.0 and full_drain_time <= 420.0,
		"full stamina lasts 3-7 minutes of pedalling (%.0f s)" % full_drain_time)
	var idle_loss := 1.0 - 0.5
	var ped := Survival.new()
	ped.tick(600.0, true, false, false)
	_check(ped.hydration < idle_loss - 0.001 and is_equal_approx(1.0 - ped.hydration, 600.0 / 1200.0 * (1.0 + Survival.PEDAL_NEED_DRAIN_BONUS)),
		"pedalling drains hydration 1.5x faster (%.3f left)" % ped.hydration)

	# Regen: resting 0.11/s, walking 0.06/s, shelter x4, need drain halved.
	var r := Survival.new()
	r.stamina = 0.2
	r.tick(2.0, false, false, false)
	_check(is_equal_approx(r.stamina, 0.2 + 2.0 * Survival.STAMINA_REST_REGEN), "resting regenerates stamina (%.3f)" % r.stamina)
	r.stamina = 0.2
	r.tick(2.0, false, true, false)
	_check(is_equal_approx(r.stamina, 0.2 + 2.0 * Survival.STAMINA_WALK_REGEN), "walking regenerates stamina slower than resting")
	var sh := Survival.new()
	sh.stamina = 0.0
	sh.tick(0.5, false, false, true)
	_check(is_equal_approx(sh.stamina, 0.5 * Survival.STAMINA_REST_REGEN * Survival.SHELTER_REGEN_MULT),
		"shelter regenerates stamina 4x faster (%.3f in 0.5 s)" % sh.stamina)
	var sh2 := Survival.new()
	sh2.tick(600.0, false, false, true)
	_check(is_equal_approx(sh2.hydration, 0.75), "shelter halves need drain (0.75 left after 600 s)")

	# Any need at zero blocks pedalling.
	for need in ["stamina", "hydration", "hunger"]:
		var b := Survival.new()
		b.set(need, 0.0)
		_check(not b.can_pedal() and b.is_blocked(), "zero %s blocks pedalling" % need)
	var h0 := Survival.new()
	h0.hydration = 0.0
	h0.tick(1.0, false, false, false)
	_check(not h0.can_pedal(), "hydration at zero stays blocking until refilled")
	h0.consume({"hydration": 40.0})
	_check(h0.hydration > 0.39 and h0.can_pedal(), "drinking restores hydration and unblocks pedalling")
	var food := Survival.new()
	food.hunger = 0.0
	_check(not food.can_pedal(), "hunger at zero blocks pedalling")
	food.consume(ItemDB.get_item("canned_food"))
	_check(is_equal_approx(food.hunger, 0.35) and food.can_pedal(), "canned food restores 35%% hunger")

	# Stamina exhaustion has a recovery threshold so pedalling cannot resume at 0.01.
	var e := Survival.new()
	e.tick(310.0, true, false, false)  # 310 * 0.0033 = 1.023 -> hits 0
	_check(e.stamina == 0.0 and not e.can_pedal(), "stamina empties after ~5 min of pedalling and locks pedalling")
	e.tick(1.0, false, false, false)  # +0.11 -> 0.11 < 0.2 threshold
	_check(e.stamina > 0.0 and not e.can_pedal(), "stamina recovery below 20%% keeps pedalling locked (%.3f)" % e.stamina)
	e.set("stamina", 0.19)
	e.tick(0.2, false, false, false)  # +0.022 -> 0.212 >= 0.2
	_check(e.can_pedal(), "pedalling unlocks once stamina recovers past 20%%")

	# Consumables clamp at 1.0 and refill_stamina resets exhaustion.
	var c := Survival.new()
	c.hunger = 0.9
	c.hydration = 0.9
	c.consume(ItemDB.get_item("berries"))
	_check(is_equal_approx(c.hunger, 1.0) and is_equal_approx(c.hydration, 1.0),
		"berries (hunger 10, hydration 12) clamp at full")
	c.hydration = 0.5
	c.consume(ItemDB.get_item("water_bottle"))
	_check(is_equal_approx(c.hydration, 0.9), "water bottle restores 40%% hydration")
	e.stamina = 0.0
	e.refill_stamina()
	_check(e.stamina == 1.0 and e.can_pedal(), "refill_stamina (Rest until Sunrise) refills stamina and unlocks pedalling")


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if ok:
		print("  ok   %s" % label)
	else:
		_failed.append(label)
		print("  FAIL %s" % label)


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
