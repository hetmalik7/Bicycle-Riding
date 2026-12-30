extends SceneTree
## Headless check for Phase C: bike part condition model, riding wear, hard
## impact damage, broken-part riding lock-outs, the part + 2 Scrap repair rules
## (tier restore, consumption, rejections) and the 3D RepairView modal.
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_repair.gd

const SCENE_PATH := "res://scenes/dev/test_ground.tscn"
const VIEW_PATH := "res://scenes/ui/repair_view.tscn"

var _world: Node3D
var _bike: Bike
var _player: Player
var _view: RepairView
var _inv: Inventory
var _checks: int = 0
var _failed: Array[String] = []
var _condition_events: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1440, 648)
	_world = (load(SCENE_PATH) as PackedScene).instantiate() as Node3D
	root.add_child(_world)
	await _frames(3)
	_bike = _world.get_node("Bike") as Bike
	_player = _world.get_node("Player") as Player
	_inv = _player.inventory
	_bike.condition_changed.connect(_on_condition_changed)

	_test_catalog_and_factors()
	_test_wear_rules()
	_test_hard_impact_formula()
	await _test_broken_parts_block_riding()
	_test_repair_rules()
	await _test_physical_drop_damage()
	await _test_ride_wear()
	await _test_repair_view()

	_world.queue_free()
	await _frames(2)
	_finished()


func _on_condition_changed(part: String, condition: float) -> void:
	_condition_events.append([part, condition])


func _test_catalog_and_factors() -> void:
	_bike.reset_parts()
	var tel := _bike.get_telemetry()
	var parts: Dictionary = tel.get("parts", {})
	_check(parts.size() == ItemDB.BIKE_PARTS.size(), "telemetry exposes all %d bike parts" % ItemDB.BIKE_PARTS.size())
	var all_full := parts.size() == ItemDB.BIKE_PARTS.size()
	for part in ItemDB.BIKE_PARTS:
		all_full = all_full and is_equal_approx(float(parts.get(part, -1.0)), 1.0)
	_check(all_full, "every part starts at condition 1.0")
	_check(is_equal_approx(_bike.wheel_front_factor, 1.0) and is_equal_approx(_bike.wheel_rear_factor, 1.0)
		and is_equal_approx(_bike.chain_force_factor, 1.0) and is_equal_approx(_bike.brake_factor, 1.0)
		and is_equal_approx(_bike.frame_speed_factor, 1.0), "all riding factors start at 1.0")

	# set_part_condition clamps, ignores unknown parts and emits condition_changed.
	_condition_events.clear()
	_check(_bike.set_part_condition("chain", 0.4), "set_part_condition reports a change")
	_check(_condition_events.size() == 1 and _condition_events[0][0] == "chain"
		and is_equal_approx(float(_condition_events[0][1]), 0.4),
		"condition_changed fires with the part and new condition")
	_check(not _bike.set_part_condition("chain", 0.4), "setting the same condition does not emit again")
	_check(not _bike.set_part_condition("pegs", 0.5), "unknown part is ignored")
	_bike.set_part_condition("brakes", 5.0)
	_check(is_equal_approx(_bike.condition_of("brakes"), 1.0), "condition clamps at 1.0")
	_bike.set_part_condition("brakes", -2.0)
	_check(is_equal_approx(_bike.condition_of("brakes"), 0.0), "condition clamps at 0.0")

	# Factor mapping: 1.0 at full, 0 at/below part_stop_condition, linear between.
	var stop := _bike.part_stop_condition
	_check(is_equal_approx(_bike.part_factor_for(1.0), 1.0), "full condition maps to factor 1.0")
	_check(is_equal_approx(_bike.part_factor_for(stop), 0.0) and is_equal_approx(_bike.part_factor_for(stop - 0.05), 0.0),
		"condition at/below the stop threshold maps to factor 0.0")
	var mid := _bike.part_factor_for((1.0 + stop) * 0.5)
	_check(mid > 0.45 and mid < 0.55, "half-way condition maps roughly to factor 0.5 (%.3f)" % mid)
	_bike.set_part_condition("chain", 0.5)
	_check(is_equal_approx(_bike.chain_force_factor, _bike.part_factor_for(0.5)),
		"chain condition drives chain_force_factor")
	_bike.set_part_condition("brakes", 0.5)
	_check(is_equal_approx(_bike.brake_factor, _bike.part_factor_for(0.5)), "brakes condition drives brake_factor")
	_bike.set_part_condition("fork", 0.5)
	_check(is_equal_approx(_bike.frame_speed_factor, _bike.part_factor_for(0.5)),
		"fork condition drives frame_speed_factor")
	_bike.set_part_condition("wheel_front", 0.5)
	_check(is_equal_approx(_bike.wheel_front_factor, _bike.part_factor_for(0.5)),
		"front wheel condition drives wheel_front_factor")
	_bike.set_part_condition("wheel_rear", 0.5)
	_check(is_equal_approx(_bike.wheel_rear_factor, _bike.part_factor_for(0.5)),
		"rear wheel condition drives wheel_rear_factor")
	_bike.reset_parts()


func _test_wear_rules() -> void:
	# Deterministic tick-formula checks (private tick called directly).
	_bike.reset_parts()
	_bike.surface_type = "road"
	_bike._applied_throttle = 0.0
	var before := _bike.parts.duplicate()
	_bike._tick_parts_wear(1.0, 10.0, true, 0.0)
	var wheel_loss := float(before["wheel_front"]) - _bike.condition_of("wheel_front")
	var fork_loss := float(before["fork"]) - _bike.condition_of("fork")
	_check(is_equal_approx(wheel_loss, 10.0 * _bike.wheel_wear_per_m * _bike.road_wear_factor),
		"road wheel wear matches distance x wear x road factor (%.6f)" % wheel_loss)
	_check(is_equal_approx(fork_loss, 10.0 * _bike.fork_wear_per_m * _bike.road_wear_factor),
		"road fork wear matches distance x wear x road factor (%.6f)" % fork_loss)
	_check(is_equal_approx(_bike.condition_of("chain"), 1.0) and is_equal_approx(_bike.condition_of("brakes"), 1.0),
		"coasting on a road wears neither chain nor brakes")

	# Airborne: no wear at all.
	_bike.reset_parts()
	_bike.surface_type = "road"
	_bike._tick_parts_wear(1.0, 10.0, false, 1.0)
	_check(is_equal_approx(_bike.condition_of("wheel_front"), 1.0)
		and is_equal_approx(_bike.condition_of("brakes"), 1.0), "airborne movement adds no wear")

	# Mud is harsher than road; other surfaces are 1.0.
	_bike.reset_parts()
	_bike.surface_type = "mud"
	_bike._applied_throttle = 0.0
	_bike._tick_parts_wear(1.0, 10.0, true, 0.0)
	var mud_loss := 1.0 - _bike.condition_of("wheel_front")
	_bike.reset_parts()
	_bike.surface_type = "grass"
	_bike._tick_parts_wear(1.0, 10.0, true, 0.0)
	var grass_loss := 1.0 - _bike.condition_of("wheel_front")
	_check(mud_loss > grass_loss * _bike.mud_wear_factor * 0.9,
		"mud wears wheels much faster than grass (%.6f vs %.6f)" % [mud_loss, grass_loss])

	# Pedalling wears the chain; braking wears the brakes.
	_bike.reset_parts()
	_bike.surface_type = "grass"
	_bike._applied_throttle = 1.0
	_bike._tick_parts_wear(1.0, 10.0, true, 0.0)
	_check(is_equal_approx(1.0 - _bike.condition_of("chain"), 10.0 * _bike.chain_wear_per_m),
		"pedalling wears the chain by distance")
	_check(is_equal_approx(_bike.condition_of("brakes"), 1.0), "pedalling does not wear brakes")
	var chain_after_pedal := _bike.condition_of("chain")
	_bike._applied_throttle = 0.0
	_bike._tick_parts_wear(1.0, 10.0, true, 0.5)
	_check(is_equal_approx(1.0 - _bike.condition_of("brakes"), 10.0 * _bike.brake_wear_per_m * 0.5),
		"half braking wears brakes by half the full rate")
	_check(is_equal_approx(_bike.condition_of("chain"), chain_after_pedal), "coasting does not wear the chain")

	# Wear is slow: a 10-minute ride at 5 m/s leaves usable parts.
	_bike.reset_parts()
	_bike.surface_type = "grass"
	_bike._applied_throttle = 1.0
	_bike._tick_parts_wear(600.0, 5.0, true, 0.0)
	_check(_bike.condition_of("wheel_front") > 0.7 and _bike.condition_of("fork") > 0.75
		and _bike.condition_of("chain") > 0.5,
		"normal wear stays slow over 10 min of riding (wheel %.2f, fork %.2f, chain %.2f)" % [
			_bike.condition_of("wheel_front"), _bike.condition_of("fork"), _bike.condition_of("chain")])
	_bike._applied_throttle = 0.0
	_bike.reset_parts()


func _test_hard_impact_formula() -> void:
	_bike.reset_parts()
	var speed := _bike.hard_impact_delta_v + 2.0
	var expected := _bike.impact_base_damage + _bike.impact_damage_per_mps * 2.0
	_condition_events.clear()
	_bike.hard_impact.emit(speed)
	_check(is_equal_approx(1.0 - _bike.condition_of("wheel_front"), expected)
		and is_equal_approx(1.0 - _bike.condition_of("wheel_rear"), expected),
		"hard impact damages both wheels by base + per-m/s excess (%.4f)" % expected)
	_check(is_equal_approx(1.0 - _bike.condition_of("fork"), expected * 0.75),
		"hard impact hurts the fork by 75%% of the wheel hit")
	_check(is_equal_approx(_bike.condition_of("chain"), 1.0) and is_equal_approx(_bike.condition_of("brakes"), 1.0),
		"hard impact leaves chain and brakes untouched")
	_check(_condition_events.size() == 3, "hard impact emits condition_changed for the 3 damaged parts")
	_bike.reset_parts()


func _test_broken_parts_block_riding() -> void:
	_bike.reset_parts()
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.mount()
	await _wait(0.15)
	var full_cap := _bike.current_speed_cap()
	_check(full_cap > 0.0, "healthy bike has a positive speed cap")

	# Broken front wheel: zero cap.
	_bike.set_part_condition("wheel_front", _bike.part_stop_condition)
	_check(_bike.current_speed_cap() == 0.0, "a stopped front wheel blocks rolling (speed cap 0)")
	_bike.reset_parts()

	# Broken fork/frame: zero cap.
	_bike.set_part_condition("fork", 0.0)
	_check(_bike.current_speed_cap() == 0.0, "a broken fork/frame blocks rolling (speed cap 0)")
	_bike.reset_parts()

	# Broken chain: no pedal force.
	_bike.surface_type = "grass"
	_bike.set_part_condition("chain", _bike.part_stop_condition)
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _frames(3)
	_check(_bike.engine_force == 0.0, "a broken chain applies no pedal force")
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_parts()

	# Broken rear wheel: no drive force either.
	_bike.set_part_condition("wheel_rear", 0.0)
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _frames(3)
	_check(_bike.engine_force == 0.0, "a broken rear wheel applies no drive force")
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_parts()

	# Slightly worn but above threshold still rides.
	_bike.set_part_condition("wheel_front", 0.5)
	_check(_bike.current_speed_cap() > 0.0 and _bike.current_speed_cap() < full_cap,
		"a worn wheel slows the bike without stopping it (%.2f vs %.2f m/s)" % [_bike.current_speed_cap(), full_cap])
	_bike.reset_parts()
	_bike.park()
	await _wait(0.1)


func _clear_inventory() -> void:
	for i in _inv.SLOT_COUNT:
		var id := _inv.item_at(i)
		if not id.is_empty():
			_inv.remove(id, _inv.count_at(i))


func _test_repair_rules() -> void:
	_clear_inventory()
	_bike.reset_parts()
	_bike.set_part_condition("wheel_front", 0.30)

	# Full part cannot be repaired even with all materials.
	_inv.add("wheel_old", 1)
	_inv.add("scrap", 2)
	_check(_bike.can_repair("wheel_front", _inv), "worn front wheel + Old Wheel + 2 Scrap is repairable")
	_check(not _bike.can_repair("chain", _inv), "full-condition chain is not repairable")
	_check(not _bike.repair_part("chain", _inv), "repair_part refuses a full part")
	_check(_inv.count_of("wheel_old") == 1 and _inv.count_of("scrap") == 2,
		"refused repair consumes nothing")

	# Missing materials.
	_clear_inventory()
	_inv.add("wheel_old", 1)
	_check(not _bike.can_repair("wheel_front", _inv), "missing Scrap blocks repair")
	_check(not _bike.repair_part("wheel_front", _inv) and _inv.count_of("wheel_old") == 1,
		"failed repair without Scrap consumes nothing")
	_clear_inventory()
	_inv.add("scrap", 5)
	_check(not _bike.can_repair("wheel_front", _inv), "missing part item blocks repair")
	_check(not _bike.repair_part("wheel_front", _inv) and _inv.count_of("scrap") == 5,
		"failed repair without part item consumes nothing")
	_clear_inventory()
	_inv.add("chain_old", 1)
	_inv.add("scrap", 2)
	_check(not _bike.can_repair("wheel_front", _inv), "wrong kind of part item does not fix the front wheel")

	# Successful Old repair: +75%, consumes part + exactly 2 Scrap.
	_clear_inventory()
	_inv.add("wheel_old", 1)
	_inv.add("scrap", 2)
	_check(not _bike.can_repair("chain", _inv), "Old Wheel cannot repair a full chain")
	_check(_bike.repair_part("wheel_front", _inv), "Old Wheel + 2 Scrap repairs the front wheel")
	_check(is_equal_approx(_bike.condition_of("wheel_front"), 1.0),
		"Old tier repair adds 75%% (0.30 -> 1.0, capped)")
	_check(_inv.count_of("wheel_old") == 0 and _inv.count_of("scrap") == 0,
		"successful repair consumes the part item and 2 Scrap")

	# Every tier restores its fraction (capped at 1.0) and lowest tier is picked first.
	var expectations := {
		"broken": 0.25,
		"rusted": 0.50,
		"old": 0.75,
		"flawless": 1.00,
	}
	for tier_name: String in expectations:
		_clear_inventory()
		_bike.set_part_condition("chain", 0.10)
		_inv.add("chain_%s" % tier_name, 1)
		_inv.add("scrap", 2)
		_check(_bike.repair_part("chain", _inv), "%s Chain repairs the chain" % tier_name.capitalize())
		var want := minf(1.0, 0.10 + float(expectations[tier_name]))
		_check(is_equal_approx(_bike.condition_of("chain"), want),
			"%s tier restores +%d%% (%.2f -> %.2f)" % [
				tier_name.capitalize(), roundi(float(expectations[tier_name]) * 100.0), 0.10, want])

	# Lowest tier is consumed first, better tiers stay in the bag.
	_clear_inventory()
	_bike.set_part_condition("brakes", 0.20)
	_inv.add("brakes_broken", 1)
	_inv.add("brakes_old", 1)
	_inv.add("scrap", 2)
	_check(_bike.repair_part("brakes", _inv), "repair with mixed tiers succeeds")
	_check(is_equal_approx(_bike.condition_of("brakes"), 0.45), "the lowest tier (Broken, +25%) is consumed first")
	_check(_inv.count_of("brakes_broken") == 0 and _inv.count_of("brakes_old") == 1,
		"the better tier part stays in the bag")

	# Rear wheel uses the same wheel kind; fork uses fork kind.
	_clear_inventory()
	_bike.set_part_condition("wheel_rear", 0.40)
	_bike.set_part_condition("fork", 0.50)
	_inv.add("wheel_rusted", 1)
	_inv.add("fork_flawless", 1)
	_inv.add("scrap", 4)
	_check(_bike.repair_part("wheel_rear", _inv)
		and is_equal_approx(_bike.condition_of("wheel_rear"), 0.90),
		"Rusted Wheel (+50%) repairs the rear wheel to 0.90")
	_check(_bike.repair_part("fork", _inv)
		and is_equal_approx(_bike.condition_of("fork"), 1.0),
		"Flawless Fork repairs the fork to full")
	_check(_inv.count_of("scrap") == 0, "each repair costs exactly 2 Scrap")
	_check(not _bike.repair_part("pegs", _inv), "unknown part cannot be repaired")
	_bike.reset_parts()


func _test_physical_drop_damage() -> void:
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_parts()
	_bike.park()
	await _wait(0.1)
	_bike.reset_to_spawn()
	_bike.mount()
	await physics_frame
	await physics_frame
	# Drop from 1.5 m (like the raycast suite): impact speed is well above threshold.
	_bike.global_position += Vector3(0.0, 1.5, 0.0)
	_bike.linear_velocity = Vector3.ZERO
	for _i in 90:
		await physics_frame
	_bike.set_inputs(0.0, 0.0, 0.0)
	_check(_bike.condition_of("wheel_front") < 0.97 and _bike.condition_of("wheel_rear") < 0.97,
		"a 1.5 m drop damages both wheels (%.3f / %.3f)" % [
			_bike.condition_of("wheel_front"), _bike.condition_of("wheel_rear")])
	_check(_bike.condition_of("fork") < 0.98, "the drop also damages the fork (%.3f)" % _bike.condition_of("fork"))
	_check(_bike.condition_of("chain") > 0.99 and _bike.condition_of("brakes") > 0.99,
		"the drop leaves chain and brakes undamaged")


func _test_ride_wear() -> void:
	_bike.set_inputs(0.0, 0.0, 0.0)
	_bike.reset_parts()
	_bike.reset_to_spawn()
	_bike.park()
	await _wait(0.2)
	_bike.reset_parts()
	_bike.reset_to_spawn()
	await _wait(0.1)
	_bike.mount()
	_bike.surface_type = "grass"
	_bike.set_inputs(0.0, 1.0, 0.0)
	await _wait(0.8)
	var speed := _bike.linear_velocity.length()
	_check(speed > 1.0, "bike accelerates on the test pad (%.2f m/s)" % speed)
	_check(_bike.condition_of("wheel_front") < 1.0 and _bike.condition_of("wheel_rear") < 1.0,
		"riding wears both wheels")
	_check(_bike.condition_of("fork") < 1.0, "riding wears the fork")
	_check(_bike.condition_of("chain") < 1.0, "pedalling wears the chain")
	var chain_before_brake := _bike.condition_of("chain")
	var brakes_before := _bike.condition_of("brakes")
	_bike.set_inputs(0.0, 0.0, 1.0)
	await _wait(0.4)
	_check(_bike.condition_of("brakes") < brakes_before, "braking wears the brakes")
	_check(_bike.condition_of("chain") <= chain_before_brake + 0.00001,
		"coasting/braking does not keep wearing the chain at the pedalling rate")
	_bike.set_inputs(0.0, 0.0, 0.0)
	await _wait(0.2)
	_bike.park()
	await _wait(0.2)
	_bike.reset_parts()


func _test_repair_view() -> void:
	_bike.reset_parts()
	_clear_inventory()
	var packed := load(VIEW_PATH) as PackedScene
	_check(packed != null, "repair_view.tscn loads")
	_view = packed.instantiate() as RepairView
	(_world.get_node("HUD") as CanvasLayer).add_child(_view)
	await _frames(2)
	_check(_view != null and not _view.visible, "RepairView starts hidden")
	_check(_view.theme != null and _view.theme.resource_path == "res://assets/ui/alto_theme.tres",
		"RepairView uses the shared Alto theme")

	# Structure: 5 node-based part rows with a TextureProgressBar each + a 3D showcase.
	var rows_ok := true
	for part in ItemDB.BIKE_PARTS:
		var node_name := {"wheel_front": "WheelFrontRow", "wheel_rear": "WheelRearRow",
			"chain": "ChainRow", "brakes": "BrakesRow", "fork": "ForkRow"}[part] as String
		var row := _view.get_node_or_null("Center/Panel/VBox/Body/Parts/%s" % node_name) as Button
		var bar := _view.get_node_or_null("Center/Panel/VBox/Body/Parts/%s/Row/Bar" % node_name) as TextureProgressBar
		if row == null or bar == null or bar.texture_under == null or bar.texture_progress == null:
			rows_ok = false
	_check(rows_ok, "RepairView has 5 node-based part rows with texture progress bars")
	var showcase := _view.get_node_or_null("Center/Panel/VBox/Body/Left/Showcase") as SubViewportContainer
	var viewport := _view.get_node_or_null("Center/Panel/VBox/Body/Left/Showcase/Viewport") as SubViewport
	_check(showcase != null and viewport != null and viewport.own_world_3d,
		"RepairView embeds an isolated 3D SubViewport showcase")

	# Unbound view refuses to open.
	_check(not _view.open(), "unbound RepairView will not open")

	# Bind + open loads the active bike's showcase model.
	_bike.set_variant(BikeVariants.MTB)
	_bike.set_part_condition("brakes", 0.6)
	_bike.set_part_condition("chain", 0.42)
	_view.bind(_player, _bike)
	_check(_view.open(), "bound RepairView opens")
	await _frames(2)
	_check(_view.visible and _view.is_open(), "RepairView is visible after open()")
	_check(_view.showcase_model_path() == BikeVariants.model_path(BikeVariants.MTB),
		"showcase loads the active bike model (%s)" % _view.showcase_model_path())
	var model := _view.get_node_or_null("Center/Panel/VBox/Body/Left/Showcase/Viewport/Pivot/Model")
	_check(model is Node3D and model.get_child_count() > 0, "showcase model is instanced in the SubViewport")
	_check((_view.get_node("Center/Panel/VBox/Body/Left/Showcase/Viewport/Camera") as Camera3D).current,
		"showcase camera is active")

	# First damaged part in BIKE_PARTS order is selected initially.
	_check(_view.selected_part() == "chain", "opening selects the first damaged part (chain, got %s)" % _view.selected_part())

	# Rows mirror live condition; bars and labels change on condition_changed.
	var chain_row := _view.get_node("Center/Panel/VBox/Body/Parts/ChainRow") as Button
	var chain_bar := _view.get_node("Center/Panel/VBox/Body/Parts/ChainRow/Row/Bar") as TextureProgressBar
	var chain_value := _view.get_node("Center/Panel/VBox/Body/Parts/ChainRow/Row/Value") as Label
	var brakes_bar := _view.get_node("Center/Panel/VBox/Body/Parts/BrakesRow/Row/Bar") as TextureProgressBar
	_check(absf(chain_bar.value - 0.42) < 0.002 and chain_value.text == "42%",
		"chain row shows 42% condition")
	_check(absf(brakes_bar.value - 0.6) < 0.002, "brakes row shows 0.60 condition")
	_check(chain_row.button_pressed, "selected part row is highlighted")
	_check((_view.get_node("Center/Panel/VBox/Body/Left/SelectedName") as Label).text == "Chain & Cranks"
		and (_view.get_node("Center/Panel/VBox/Body/Left/SelectedStatus") as Label).text == "Rusted (42%)",
		"selected detail shows part name, condition tier and percent")
	_bike.set_part_condition("chain", 0.30)
	_check(absf(chain_bar.value - 0.30) < 0.002 and chain_value.text == "30%",
		"row bar updates live on condition_changed")

	# Recipe + Repair button states (missing items -> disabled).
	var recipe := _view.get_node("Center/Panel/VBox/Body/Left/Recipe") as Label
	var repair_btn := _view.get_node("Center/Panel/VBox/Body/Left/Repair") as Button
	_check(repair_btn.disabled, "Repair stays disabled with no part item / Scrap")
	_check(recipe.text.contains("Chain") and recipe.text.contains("2 Scrap"),
		"recipe text names the needed part kind and 2 Scrap (%s)" % recipe.text)

	# Add materials -> inventory change enables Repair and shows the recipe.
	_inv.add("chain_old", 1)
	_inv.add("scrap", 3)
	_check(not repair_btn.disabled, "adding a Chain part + Scrap enables Repair")
	_check(recipe.text.contains("Old Chain + 2 Scrap") and recipe.text.contains("+75%"),
		"recipe shows the tier part + scrap cost + restore percent (%s)" % recipe.text)
	repair_btn.pressed.emit()
	await _frames(1)
	_check(is_equal_approx(_bike.condition_of("chain"), 1.0), "pressing Repair fixes the selected part (0.30 -> 1.0)")
	_check(_inv.count_of("chain_old") == 0 and _inv.count_of("scrap") == 1,
		"pressing Repair consumes the part item and 2 Scrap")
	_check(repair_btn.disabled and recipe.text == "At full condition",
		"Repair disables again once the part is full")
	_check(absf(chain_bar.value - 1.0) < 0.002 and chain_value.text == "100%", "row bar updates after Repair")

	# Tapping another row selects it.
	var brakes_row := _view.get_node("Center/Panel/VBox/Body/Parts/BrakesRow") as Button
	brakes_row.pressed.emit()
	await _frames(1)
	_check(_view.selected_part() == "brakes" and brakes_row.button_pressed and not chain_row.button_pressed,
		"tapping the Brakes row selects it")
	_check((_view.get_node("Center/Panel/VBox/Body/Left/SelectedName") as Label).text == "Brakes",
		"detail switches to the selected part")
	_check(repair_btn.disabled, "Brakes cannot be repaired without a brakes part item")

	# Showcase rotation: drag rotates the pivot; releasing stops dragging.
	var pivot := _view.get_node("Center/Panel/VBox/Body/Left/Showcase/Viewport/Pivot") as Node3D
	var rot_before := pivot.rotation.y
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	_view._on_showcase_gui_input(press)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(80.0, 0.0)
	_view._on_showcase_gui_input(motion)
	_check(_view._dragging and absf(pivot.rotation.y - rot_before) > 0.5,
		"dragging across the showcase rotates the bike model")
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	_view._on_showcase_gui_input(release)
	_check(not _view._dragging, "releasing the drag stops rotating")

	# Close button + variant swap reloads the showcase model.
	(_view.get_node("Center/Panel/VBox/Close") as Button).pressed.emit()
	await _frames(1)
	_check(not _view.visible and not _view.is_open(), "Close button hides the RepairView")
	_bike.set_variant(BikeVariants.GRAVEL)
	_bike.reset_parts()
	_view.open()
	await _frames(2)
	_check(_view.showcase_model_path().ends_with("gravel_bike.glb"),
		"reopening after a bike swap shows the Gravel Runner model")
	_check(_view.selected_part() == "wheel_front", "a healthy bike selects Front Wheel by default")
	_view.close()
	_bike.reset_parts()
	_bike.set_variant(BikeVariants.MTB)
	await _frames(1)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _wait(seconds: float) -> void:
	await create_timer(seconds).timeout


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("  ok   %s" % msg)
	else:
		_failed.append(msg)
		print("  FAIL %s" % msg)


func _finished() -> void:
	if _failed.is_empty():
		print("ALL %d CHECKS PASSED" % _checks)
		quit(0)
	else:
		print("%d CHECKS FAILED (of %d)" % [_failed.size(), _checks])
		for m in _failed:
			print("  FAILED: %s" % m)
		quit(1)
