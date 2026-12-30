extends SceneTree
## Headless check for the v0.2 in-world wiring: contextual Interact (Mount /
## Dismount / Fill Bottle / Drink), stream water & wading/riding slowdown,
## survival -> bike.pedal_blocked, HUD (bars, compass, bag button, bag panel
## with Eat / Drink / Fill), and the TouchControls Status button + hint label.
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_interact.gd
## Exits with code 0 when every check passes, 1 otherwise.

const SCENE_PATH := "res://scenes/world/world.tscn"
const BAG_BUTTON := "HUD/Hud/BagButton"

var _world: Node3D
var _terrain: TerrainGenerator
var _bike: Bike
var _player: Player
var _hud: Hud
var _controls: TouchControls
var _panel: InventoryPanel
var _bars: SurvivalBars
var _compass: Compass
var _crosshair: Crosshair
var _wet := Vector3.ZERO
var _stream_dir := Vector3(0.0, 0.0, -1.0)
var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1440, 648)
	_world = (load(SCENE_PATH) as PackedScene).instantiate()
	# Fixed seed: the tests below search for dry land / water around spawn, so a
	# random world seed occasionally puts the river on a slope too steep to
	# pedal up in water. Pinning the seed makes those searches reproducible.
	(_world.get_node("TerrainGenerator") as TerrainGenerator).terrain_seed = 424242
	root.add_child(_world)
	await _frames(3)
	_terrain = _world.get_node("TerrainGenerator") as TerrainGenerator
	_bike = _world.get_node("Bike") as Bike
	_player = _world.get_node("Player") as Player
	_hud = _world.get_node("HUD/Hud") as Hud
	_controls = _world.get_node("HUD/TouchControls") as TouchControls
	_panel = _hud.get_node("InventoryPanel") as InventoryPanel
	_bars = _hud.get_node("SurvivalBars") as SurvivalBars
	_compass = _hud.get_node("Compass") as Compass
	_crosshair = _hud.get_node("Crosshair") as Crosshair
	await _wait(0.4)

	await _test_bike_picker()
	_test_hud_nodes()
	await _test_hud_live()
	_test_compass()
	await _test_bag_panel()
	await _test_touch_interact_mount()
	await _test_gear_hud_and_actions()
	await _test_water_actions()
	await _test_pedal_block_and_drain()
	await _test_water_slowdown()
	await _test_wading()

	_world.queue_free()
	await _frames(3)
	_finished()


func _test_bike_picker() -> void:
	var picker := _hud.get_node_or_null("BikePicker") as BikePicker
	_check(picker != null and picker is Control, "Hud instances the node-based BikePicker overlay")
	if picker == null:
		return
	_check(picker.visible and _hud.is_bike_picker_open() and _hud.is_modal_open(),
		"opening bike picker is shown and modal at launch")
	_check(picker.theme != null and picker.theme.resource_path == "res://assets/ui/alto_theme.tres",
		"BikePicker uses the shared Alto theme")
	var mtb_card := picker.get_node("Center/Panel/VBox/Cards/CardMtb")
	var gravel_card := picker.get_node("Center/Panel/VBox/Cards/CardGravel")
	_check((mtb_card.get_node("VBox/Name") as Label).text == BikeVariants.name_of(BikeVariants.MTB)
		and (gravel_card.get_node("VBox/Name") as Label).text == BikeVariants.name_of(BikeVariants.GRAVEL),
		"picker cards show both bike names")
	var bars_ok := true
	for card in [mtb_card, gravel_card]:
		for row in ["SpeedRow", "AccelRow", "SuspensionRow"]:
			var bar := card.get_node_or_null("VBox/Stats/%s/Bar" % row) as TextureProgressBar
			if bar == null or bar.texture_under == null or bar.texture_progress == null:
				bars_ok = false
	_check(bars_ok, "each bike card has three texture progress stat bars")
	var mtb_stats := BikeVariants.stats_of(BikeVariants.MTB)
	var speed_bar := mtb_card.get_node("VBox/Stats/SpeedRow/Bar") as TextureProgressBar
	_check(is_equal_approx(speed_bar.value, float(mtb_stats["speed"])),
		"MTB speed bar matches the variant stats")
	await _frames(2)
	_check(not _controls.get_node("Joystick").visible and not _controls.get_node("Interact").visible,
		"touch controls hide while the opening picker is modal")
	_check(not _crosshair.visible, "the crosshair hides while the opening picker is modal")
	_hud.open_inventory()
	_check(not _panel.visible, "bag stays closed while the picker is open")
	(gravel_card.get_node("VBox/Select") as Button).pressed.emit()
	await _frames(1)
	_check(picker.selected_variant == BikeVariants.GRAVEL
		and (gravel_card.get_node("VBox/Select") as Button).disabled
		and not (mtb_card.get_node("VBox/Select") as Button).disabled,
		"tapping a card's Select button highlights that bike")
	(picker.get_node("Center/Panel/VBox/Confirm") as Button).pressed.emit()
	await _frames(2)
	_check(not picker.visible and not _hud.is_modal_open() and not _hud.is_bike_picker_open(),
		"Confirm closes the picker and clears the modal state")
	_check(_bike.get_variant_id() == BikeVariants.GRAVEL
		and _bike._rig.model_scene_path().ends_with("gravel_bike.glb"),
		"chosen bike preset is applied to the Bike (green gravel model)")
	_check(not _hud.choose_bike(BikeVariants.MTB), "choose_bike does nothing once the picker is closed")
	await _frames(1)
	_check(_controls.get_node("Joystick").visible, "touch controls return after the picker closes")
	_check(_crosshair.visible, "the crosshair returns on foot after the picker closes")
	# Return to the default red MTB so the rest of this suite uses the baseline tuning.
	_bike.set_variant(BikeVariants.MTB)
	await _frames(2)
	_check(_bike.get_variant_id() == BikeVariants.MTB
		and _bike._rig.model_scene_path().ends_with("red_bicycle.glb"),
		"set_variant swaps the rig back to the red MTB")


func _test_hud_nodes() -> void:
	_check(_hud != null and _hud.is_in_group("hud"), "Hud overlay exists in group 'hud'")
	_check(_hud.theme != null and _hud.theme.resource_path == "res://assets/ui/alto_theme.tres",
		"Hud uses the shared Alto theme")
	var bar_nodes: Array = [_bars.get_node("StaminaRow/Bar"), _bars.get_node("HydrationRow/Bar"),
		_bars.get_node("HungerRow/Bar")]
	var bars_ok := true
	for b in bar_nodes:
		if not (b is TextureProgressBar):
			bars_ok = false
		else:
			var tb := b as TextureProgressBar
			if tb.texture_under == null or tb.texture_progress == null:
				bars_ok = false
	_check(bars_ok, "survival bars are three TextureProgressBars with PNG textures")
	_check(absf((bar_nodes[0] as TextureProgressBar).value - _player.survival.stamina) < 0.002
		and absf((bar_nodes[1] as TextureProgressBar).value - _player.survival.hydration) < 0.002
		and absf((bar_nodes[2] as TextureProgressBar).value - _player.survival.hunger) < 0.002,
		"bars are bound to the player's survival values")
	_check(_bars.get_parent() == _hud and _hud.get_node_or_null("Compass") == _compass,
		"survival bars + compass are instanced in Hud")
	_check(is_equal_approx(_bars.anchor_left, 0.0) and is_equal_approx(_bars.anchor_top, 0.0),
		"survival bars are anchored top-left")
	_check(is_equal_approx(_compass.anchor_left, 0.5) and is_equal_approx(_compass.anchor_right, 0.5),
		"compass is anchored top-centre")
	var bag := _hud.get_node("BagButton") as TextureButton
	_check(bag != null and bag.texture_normal != null and bag.texture_pressed != null,
		"bag button is a TextureButton with normal/pressed PNGs")
	_check(is_equal_approx(bag.anchor_left, 1.0) and is_equal_approx(bag.anchor_right, 1.0)
		and is_equal_approx(bag.anchor_top, 0.0), "bag button is anchored top-right")
	_check(_panel != null and not _panel.visible, "bag panel exists and starts hidden")
	var slots_ok := _panel.get_node("Center/Panel/VBox/Row/Grid").get_child_count() == 10
	for i in 10:
		if _panel.get_node_or_null("Center/Panel/VBox/Row/Grid/Slot%d" % i) == null:
			slots_ok = false
	_check(slots_ok, "bag panel has 10 real InventorySlot instances (5 x 2 grid)")
	_check(_controls.get_node_or_null("Status") is TouchScreenButton
		and _controls.get_node_or_null("ActionHint") is Label,
		"TouchControls has the Status button and ActionHint label")
	_check(_crosshair != null and _crosshair is Control and _crosshair.theme != null
		and _crosshair.theme.resource_path == "res://assets/ui/alto_theme.tres",
		"Hud instances the node-based Crosshair using the shared Alto theme")
	var dot := _crosshair.get_node_or_null("Center/Dot") as TextureRect
	_check(dot != null and dot.texture != null and _crosshair.normal_texture != null
		and _crosshair.active_texture != null
		and _crosshair.normal_texture.resource_path.ends_with("crosshair_dot.png")
		and _crosshair.active_texture.resource_path.ends_with("crosshair_dot_active.png"),
		"crosshair is a real TextureRect dot with white + amber PNG textures")
	var toast := _hud.get_node_or_null("Toast") as Toast
	_check(toast != null and toast is Control and not toast.visible
		and toast.theme != null and toast.theme.resource_path == "res://assets/ui/alto_theme.tres",
		"Hud has a hidden node-based Toast using the shared Alto theme")
	if toast != null:
		toast.show_message("+1 Scrap added to inventory")
		_check(toast.visible and toast.is_showing()
			and toast.current_message() == "+1 Scrap added to inventory",
			"Toast shows a pickup message immediately")
		toast.visible = false
		toast.modulate.a = 0.0
	var buttons := ["SteerLeft", "SteerRight", "FrontBrake", "RearBrake", "Camera", "Pedal",
		"Reset", "Interact", "Status", "ShiftUp", "ShiftDown"]
	for id in buttons:
		var b := _controls.get_node_or_null(id) as TouchScreenButton
		if b == null or b.passby_press:
			_check(false, "button %s must exist and not pass by presses" % id)
			return
	_check(true, "all %d TouchScreenButtons have passby_press = false" % buttons.size())


func _test_hud_live() -> void:
	_player.survival.hunger = 0.42
	_player.survival.hydration = 0.17
	_player.survival.stamina = 0.63
	_player.survival.changed.emit()
	await _frames(1)
	_check(absf((_bars.get_node("HungerRow/Bar") as TextureProgressBar).value - _player.survival.hunger) < 0.003
		and absf((_bars.get_node("HydrationRow/Bar") as TextureProgressBar).value - _player.survival.hydration) < 0.003
		and absf((_bars.get_node("StaminaRow/Bar") as TextureProgressBar).value - _player.survival.stamina) < 0.003,
		"bars follow survival changes live (%.3f/%.3f/%.3f)" % [_player.survival.stamina, _player.survival.hydration, _player.survival.hunger])
	_player.survival.hydration = 0.0
	_player.survival.changed.emit()
	await _frames(1)
	_check((_bars.get_node("HydrationRow/Icon") as TextureRect).modulate.a < 0.6,
		"empty-need icon dims on the HUD")
	_player.survival.hunger = 1.0
	_player.survival.hydration = 1.0
	_player.survival.stamina = 1.0
	_player.survival.changed.emit()
	await _frames(1)
	_check((_bars.get_node("HydrationRow/Icon") as TextureRect).modulate.a > 0.9, "icon brightens again when refilled")


func _test_compass() -> void:
	_check(_compass.is_in_group("compass"), "compass is in group 'compass'")
	var n_label := _compass.get_node("N") as Label
	var e_label := _compass.get_node("E") as Label
	var s_label := _compass.get_node("S") as Label
	var w_label := _compass.get_node("W") as Label
	_check(n_label.text == "N" and e_label.text == "E" and s_label.text == "S" and w_label.text == "W",
		"compass strip shows plain N / E / S / W labels")
	_check(_compass.get_node_or_null("StripMarker") == null and _compass.get_child_count() == 5,
		"compass has no extra marker nodes (plain N/E/S/W strip only)")
	# Explicit headings: rotation.y = -heading (north = -Z).
	var headings := {0.0: "N", 90.0: "E", 180.0: "S", 270.0: "W"}
	for heading: float in headings:
		_player.rotation.y = -deg_to_rad(heading)
		_compass.refresh()
		var label := _compass.get_node(str(headings[heading])) as Label
		var expected_x := _compass.size.x * 0.5 - 18.0
		_check(label.visible and absf(label.position.x - expected_x) < 1.0,
			"facing %s (%.0f deg) puts %s at the centre of the strip" % [headings[heading], heading, headings[heading]])
	_player.rotation.y = 0.0
	_compass.refresh()
	_check(not s_label.visible, "the opposite cardinal is hidden outside the strip span")


func _test_bag_panel() -> void:
	var bag := _hud.get_node("BagButton") as TextureButton
	bag.pressed.emit()
	await _frames(1)
	_check(_panel.visible and _hud.is_inventory_open() and _hud.is_modal_open(),
		"tapping the bag button opens the bag panel")
	_check(not _controls.get_node("Interact").visible and not _controls.get_node("Joystick").visible
		and not _controls.get_node("Status").visible,
		"world buttons hide while the bag is open")
	_check(not _crosshair.visible, "the crosshair hides while the bag panel is open")
	bag.pressed.emit()
	await _frames(1)
	_check(not _panel.visible and not _hud.is_modal_open(), "tapping the bag button again closes the bag")
	_check(_crosshair.visible, "the crosshair returns when the bag panel closes")

	# Fill the bag with a few stacks and drive the panel through real slots/buttons.
	_player.inventory.add("berries", 4)
	_player.inventory.add("canned_food", 2)
	_player.inventory.add("water_bottle", 1)
	_player.inventory.add("empty_bottle", 2)
	_player.inventory.add("scrap", 7)
	_hud.open_inventory()
	await _frames(1)
	var slot0 := _panel.get_node("Center/Panel/VBox/Row/Grid/Slot0") as InventorySlot
	var eat := _panel.get_node("Center/Panel/VBox/Row/Actions/Eat") as Button
	var drink := _panel.get_node("Center/Panel/VBox/Row/Actions/Drink") as Button
	var fill := _panel.get_node("Center/Panel/VBox/Row/Actions/Fill") as Button
	var hint := _panel.get_node("Center/Panel/VBox/Row/Actions/Hint") as Label
	_check(slot0.item_id == "berries", "slot 0 shows the Berries stack")
	_check((slot0.get_node("Icon") as TextureRect).texture != null and (slot0.get_node("Count") as Label).text == "x4",
		"slot shows item icon + stack count")
	_check(hint.visible and not eat.visible and not drink.visible and not fill.visible,
		"no action buttons until an item is selected")

	slot0.pressed.emit()
	await _frames(1)
	_check(_player.inventory.selected == 0 and slot0.button_pressed, "tapping a slot selects the item")
	_check(eat.visible and not drink.visible and not fill.visible and not hint.visible,
		"selecting Berries shows only the Eat button")

	_player.survival.hunger = 0.5
	_player.survival.hydration = 0.5
	eat.pressed.emit()
	_check(_player.inventory.count_of("berries") == 3 and _player.survival.hunger > 0.595,
		"Eat consumes one Berries and raises hunger")
	_check(_player.survival.hydration > 0.615 and _player.survival.hydration < 0.625,
		"Berries also restore a little hydration")

	# Water bottle -> Drink -> Empty Bottle.
	var inv := _player.inventory
	var water_slot := -1
	for i in inv.SLOT_COUNT:
		if inv.item_at(i) == "water_bottle":
			water_slot = i
	_panel.get_node("Center/Panel/VBox/Row/Grid/Slot%d" % water_slot).pressed.emit()
	await _frames(1)
	_check(drink.visible and not eat.visible and not fill.visible, "selecting Water Bottle shows only Drink")
	_player.survival.hydration = 0.3
	drink.pressed.emit()
	_check(inv.count_of("water_bottle") == 0 and inv.count_of("empty_bottle") == 3,
		"Drink uses the Water Bottle and returns an Empty Bottle")
	_check(absf(_player.survival.hydration - 0.7) < 0.01, "Drinking restores 40% hydration")

	# Empty bottle -> Fill button, disabled away from a stream.
	var empty_slot := -1
	for i in inv.SLOT_COUNT:
		if inv.item_at(i) == "empty_bottle":
			empty_slot = i
	# Find a dry spot well away from the new rivers/ponds (fixed points can
	# land in water depending on the random world seed).
	var dry := Vector3(80.0, 20.0, 80.0)
	for ring in range(0, 60):
		var found := false
		for i in range(-ring, ring + 1):
			for p in [Vector2(i, -ring), Vector2(i, ring), Vector2(-ring, i), Vector2(ring, i)]:
				var wp: Vector2 = Vector2(80.0, 80.0) + p * 4.0
				if _terrain.water_depth_at(wp.x, wp.y) <= 0.0 and _terrain.stream_distance(wp.x, wp.y) > 12.0:
					dry = Vector3(wp.x, _terrain.height_at(wp.x, wp.y) + 0.1, wp.y)
					found = true
					break
			if found:
				break
		if found:
			break
	_player.global_position = dry
	_panel.get_node("Center/Panel/VBox/Row/Grid/Slot%d" % empty_slot).pressed.emit()
	await _frames(2)
	_check(fill.visible and not eat.visible and not drink.visible, "selecting Empty Bottle shows only Fill")
	_test_no_stream_here()
	_check(fill.disabled, "Fill is disabled away from a stream")

	# Scrap shows no action buttons.
	var scrap_slot := -1
	for i in inv.SLOT_COUNT:
		if inv.item_at(i) == "scrap":
			scrap_slot = i
	_panel.get_node("Center/Panel/VBox/Row/Grid/Slot%d" % scrap_slot).pressed.emit()
	await _frames(1)
	_check(not eat.visible and not drink.visible and not fill.visible and not hint.visible,
		"selecting Scrap shows no action buttons")

	# Close button closes the panel.
	(_panel.get_node("Center/Panel/VBox/Close") as Button).pressed.emit()
	await _frames(1)
	_check(not _panel.visible, "Close button closes the bag panel")


func _test_no_stream_here() -> void:
	# The player may coincidentally stand near water; only assert when dry.
	if _player.water_depth_here() <= 0.03:
		_check(_player.water_aim_distance() > _player.water_reach,
			"far from any stream there is no water interaction")


func _test_touch_interact_mount() -> void:
	# Park the bike on the flat spawn pad and stand beside it.
	_bike.reset_to_spawn()
	_bike.park()
	_player.reset_to_spawn()
	await _wait(0.5)
	_check(_bike.is_parked(), "bike is parked at spawn")
	var gap := _player._bike_gap()
	_check(gap <= _player.interact_range, "player spawns within reach of the parked bike (gap %.2f m)" % gap)
	var interact := _controls.get_node("Interact") as TouchScreenButton
	var status := _controls.get_node("Status") as TouchScreenButton
	var hint := _controls.get_node("ActionHint") as Label
	# On foot the interact offer is aim-based: looking away shows nothing,
	# aiming the crosshair at the parked bike offers Mount.
	_aim_flat(0.0, 0.0)
	await _frames(2)
	_check(_player.current_interaction().is_empty() and not interact.visible and not hint.visible,
		"on foot with nothing aimed at, no Interact offer is shown")
	_check(_crosshair.visible and not _crosshair.is_target_active(),
		"crosshair is visible as an inactive white dot when no target is aimed")
	_aim_at(_bike.global_position + Vector3(0.0, 0.7, 0.0))
	await _frames(2)
	var action := _player.current_interaction()
	_check(str(action.get("id", "")) == "mount" and str(action.get("label", "")) == "Mount",
		"aiming at the parked bike the contextual action is Mount (%s)" % str(action))
	_check(interact.visible and hint.visible and hint.text == "Mount",
		"Interact button is shown with the 'Mount' hint")
	_check(_crosshair.visible and _crosshair.is_target_active(),
		"crosshair turns active (amber) while aiming at the bike")
	_check(_controls.get_node("Joystick").visible and not _controls.get_node("Pedal").visible
		and not _controls.get_node("FrontBrake").visible and not _controls.get_node("RearBrake").visible
		and not _controls.get_node("Camera").visible,
		"on foot: walk stick + Interact shown, drive buttons hidden")
	_check(status.visible, "Status button is shown near the parked bike")

	# Status button emits status_pressed.
	var got := [false]
	var cb := func() -> void: got[0] = true
	_controls.status_pressed.connect(cb)
	status.pressed.emit()
	await _frames(1)
	_controls.status_pressed.disconnect(cb)
	_check(got[0], "Status button emits status_pressed")
	var repair_view := _hud.get_node_or_null("RepairView") as RepairView
	await _frames(1)
	_check(repair_view != null and repair_view.visible and _hud.is_modal_open(),
		"Status button opens the RepairView modal")
	_check(not _controls.get_node("Joystick").visible and not status.visible,
		"touch controls hide while the RepairView is open")
	_check(not _crosshair.visible, "the crosshair hides while the RepairView is open")
	if repair_view != null:
		(repair_view.get_node("Center/Panel/VBox/Close") as Button).pressed.emit()
		await _frames(1)
		_check(not repair_view.visible and not _hud.is_modal_open(),
			"RepairView Close button closes the modal")
		_check(_controls.get_node("Joystick").visible and status.visible and _crosshair.visible,
			"touch controls, Status and crosshair return after RepairView closes")
		# ui_cancel also closes it.
		status.pressed.emit()
		await _frames(1)
		_check(repair_view.visible, "Status button reopens the RepairView")
		var cancel := InputEventAction.new()
		cancel.action = "ui_cancel"
		cancel.pressed = true
		_hud._unhandled_input(cancel)
		await _frames(1)
		_check(not repair_view.visible and not _hud.is_modal_open(),
			"ui_cancel closes the RepairView modal")

	# Interact via the touch button's action (the button drives the InputMap
	# action; the player reacts to just_pressed). Use the action press path.
	Input.action_press("interact")
	await _frames(2)
	Input.action_release("interact")
	await _wait(0.2)
	_check(_player.is_on_bike(), "pressing Interact near the bike mounts it")
	await _frames(2)
	_check(_controls.get_node("Pedal").visible and _controls.get_node("FrontBrake").visible
		and _controls.get_node("RearBrake").visible and _controls.get_node("Camera").visible
		and not _controls.get_node("Joystick").visible and not _controls.get_node("Status").visible,
		"on the bike: drive buttons shown, stick + Status hidden")
	_check(not _crosshair.visible, "the crosshair hides while riding the bike")
	var on_bike_action := _player.current_interaction()
	_check(str(on_bike_action.get("id", "")) == "dismount" and str(on_bike_action.get("label", "")) == "Dismount",
		"while riding the only contextual action is Dismount (%s)" % str(on_bike_action))
	_check(hint.text == "Dismount", "Interact hint reads 'Dismount' on the bike")
	_check(_bike.mount() == false, "bike cannot be mounted twice")

	Input.action_press("interact")
	await _frames(2)
	Input.action_release("interact")
	await _wait(0.2)
	_check(not _player.is_on_bike() and _bike.is_parked(), "pressing Interact while stopped dismounts and parks the bike")
	await _frames(2)
	_check(_crosshair.visible and not _crosshair.is_target_active(),
		"crosshair returns as an inactive dot when dismounting")
	_aim_at(_bike.global_position + Vector3(0.0, 0.7, 0.0))
	await _frames(2)
	_check(str(_player.current_interaction().get("id", "")) == "mount",
		"after dismounting and aiming at the bike the action is Mount again")


func _test_gear_hud_and_actions() -> void:
	var indicator := _hud.get_node_or_null("GearIndicator") as GearIndicator
	_check(indicator != null and indicator is PanelContainer, "Hud has a node-based GearIndicator panel")
	_check(indicator.theme != null and indicator.theme.resource_path == "res://assets/ui/alto_theme.tres",
		"GearIndicator uses the shared Alto theme")
	var gear_label := indicator.get_node_or_null("Row/GearLabel") as Label
	var cadence_label := indicator.get_node_or_null("Row/CadenceLabel") as Label
	_check(gear_label != null and cadence_label != null, "GearIndicator has gear + cadence Labels")

	# On foot the indicator and the shift buttons are hidden.
	_bike.reset_to_spawn()
	_bike.park()
	_player.reset_to_spawn()
	await _wait(0.4)
	await _frames(2)
	_check(not indicator.visible, "gear indicator is hidden on foot")
	_check(not _controls.get_node("ShiftUp").visible and not _controls.get_node("ShiftDown").visible,
		"shift buttons are hidden on foot")

	# Mounting shows the indicator with the default gear and cadence readout.
	_player._mount()
	await _frames(3)
	_check(indicator.visible, "gear indicator shows while riding")
	_check(_controls.get_node("ShiftUp").visible and _controls.get_node("ShiftDown").visible,
		"shift buttons show while riding")
	_check(gear_label.text == "GEAR 4", "indicator shows the default gear (%s)" % gear_label.text)
	_check(cadence_label.text.ends_with(" RPM"), "indicator shows cadence in RPM (%s)" % cadence_label.text)

	Input.action_press("shift_up")
	await _wait(0.1)
	Input.action_release("shift_up")
	await _wait(0.1)
	_check(_bike.current_gear() == 5, "shift_up action shifts the bike to G5")
	_check(gear_label.text == "GEAR 5", "indicator follows gear_changed live (%s)" % gear_label.text)

	# The bag overlay hides the indicator until it closes.
	_hud.open_inventory()
	await _frames(2)
	_check(_hud.is_modal_open() and not indicator.visible, "gear indicator hides while the bag overlay is open")
	_hud.close_inventory()
	await _frames(2)
	_check(indicator.visible, "gear indicator returns when the modal closes")

	# E is Shift Up on the bike and also bound to Interact: it must shift, not dismount.
	Input.action_press("interact")
	Input.action_press("shift_up")
	await _wait(0.1)
	Input.action_release("shift_up")
	Input.action_release("interact")
	await _wait(0.1)
	_check(_player.is_on_bike() and _bike.current_gear() == 6,
		"pressing E (Interact + Shift Up) on the bike shifts to G6 without dismounting (G%d)" % _bike.current_gear())

	for i in 2:
		Input.action_press("shift_down")
		await _wait(0.1)
		Input.action_release("shift_down")
		await _wait(0.1)
	_check(_bike.current_gear() == 4 and gear_label.text == "GEAR 4",
		"shift_down actions return to G4 and update the indicator (%s)" % gear_label.text)

	Input.action_press("interact")
	await _wait(0.1)
	Input.action_release("interact")
	await _wait(0.2)
	await _frames(2)
	_check(not _player.is_on_bike() and _bike.is_parked(), "plain Interact still dismounts")
	_check(not indicator.visible, "gear indicator hides again after dismounting")


func _find_wet(min_depth: float) -> Vector3:
	# Prefer a river channel (long, steady depth along its tangent) over a pond
	# so the riding and wading checks run on a consistent straight course.
	var best := Vector3.ZERO
	var best_d := INF
	for ring in range(1, 70):
		for i in range(-ring, ring + 1):
			for p in [Vector2(i, -ring), Vector2(i, ring), Vector2(-ring, i), Vector2(ring, i)]:
				var wp: Vector2 = p * 2.5
				var d := _terrain.water_depth_at(wp.x, wp.y)
				if d >= min_depth and _terrain.water_kind_at(wp.x, wp.y) == "river":
					var r := wp.length()
					if r < best_d:
						best_d = r
						best = Vector3(wp.x, 0.0, wp.y)
		if best != Vector3.ZERO and best_d < float(ring) * 2.5 + 6.0:
			break
	if best == Vector3.ZERO:
		return best
	best.y = _terrain.height_at(best.x, best.z)
	return best


func _teleport_player(pos: Vector3) -> void:
	_player.global_position = Vector3(pos.x, pos.y + 0.05, pos.z)
	_player.velocity = Vector3.ZERO
	var key := _terrain.chunk_coords_at(_player.global_position)
	await _wait_until(func() -> bool: return _terrain.is_chunk_loaded(key), 700)
	await _wait(0.25)


func _test_water_actions() -> void:
	if _player.is_on_bike():
		_player._dismount()
	await _frames(2)

	_wet = _find_wet(0.3)
	_check(_wet != Vector3.ZERO, "found a stream spot with >= 0.3 m water near spawn (%s)" % str(_wet))
	if _wet == Vector3.ZERO:
		return
	# Keep the bike far away so Mount never competes with water actions.
	_bike.global_position = Vector3(_wet.x + 40.0, 0.5, _wet.z + 40.0)
	_bike.park()
	await _teleport_player(_wet)
	var depth := _player.water_depth_here()
	_check(depth > 0.2, "player stands in stream water (depth %.2f m)" % depth)
	_check(not _bike.pedal_blocked, "player starts with pedalling allowed")

	var inv := _player.inventory
	# No bottles at all -> no water action even when aiming at water.
	inv.remove("empty_bottle", inv.count_of("empty_bottle"))
	inv.remove("water_bottle", inv.count_of("water_bottle"))
	_check(_aim_at_water(), "aimed the camera down at nearby stream water")
	_check(_player.current_interaction().is_empty(), "at a stream with no bottles there is no water action")
	_check(not _player.can_fill_bottle(), "cannot fill without an Empty Bottle")

	# Empty bottle in hand but looking level (not at the water surface) -> no action.
	inv.add("empty_bottle", 1)
	_aim_flat(0.0, 0.0)
	_check(_player.water_aim_distance() > _player.water_reach
		and _player.current_interaction().is_empty() and not _player.can_fill_bottle(),
		"carrying an Empty Bottle but not aiming at water offers no Fill action")
	# Aim at the water surface -> Fill Bottle.
	_check(_aim_at_water(), "aimed at the stream water surface within reach")
	_check(_player.water_aim_distance() <= _player.water_reach, "stream water is within aim reach on foot")
	var act := _player.current_interaction()
	_check(str(act.get("id", "")) == "fill_bottle" and str(act.get("label", "")) == "Fill Bottle",
		"with an Empty Bottle aiming at a stream the action is Fill Bottle (%s)" % str(act))
	_check(_player.can_fill_bottle(), "can_fill_bottle() is true")
	await _frames(2)
	var hint := _controls.get_node("ActionHint") as Label
	var interact := _controls.get_node("Interact") as TouchScreenButton
	_check(interact.visible and hint.visible and hint.text == "Fill Bottle",
		"Interact button shows the 'Fill Bottle' hint")
	_check(_crosshair.visible and _crosshair.is_target_active(),
		"crosshair turns active while aiming at water with a bottle")
	_check(_player.perform_interaction(act), "performing Fill Bottle succeeds")
	_check(inv.count_of("empty_bottle") == 0 and inv.count_of("water_bottle") == 1,
		"Fill Bottle turns the Empty Bottle into a Water Bottle")
	_check(not _player.can_fill_bottle(), "no empty bottle left to fill")

	# Only a full bottle -> Drink from the stream.
	act = _player.current_interaction()
	_check(str(act.get("id", "")) == "drink" and str(act.get("label", "")) == "Drink",
		"with only a Water Bottle at a stream the action is Drink (%s)" % str(act))
	_player.survival.hydration = 0.25
	_check(_player.perform_interaction(act), "performing Drink succeeds")
	_check(inv.count_of("water_bottle") == 0 and inv.count_of("empty_bottle") == 1,
		"Drink at the stream empties the bottle (reusable: Empty Bottle returns)")
	_check(absf(_player.survival.hydration - 0.65) < 0.01, "Drink restores hydration")

	# Both bottle kinds -> Fill Bottle (top up the empty one first).
	inv.add("water_bottle", 1)
	act = _player.current_interaction()
	_check(str(act.get("id", "")) == "fill_bottle", "with both bottles the empty one is filled first")
	_check(_player.perform_interaction(act), "second Fill Bottle works")
	_check(inv.count_of("empty_bottle") == 0 and inv.count_of("water_bottle") == 2, "two Water Bottles now carried")

	# Outside water reach there is no water action even with bottles. Pick a dry
	# spot ~30 m from the stream (another river/pond can sit near the offset).
	var away := Vector3(_wet.x + 30.0, 0.0, _wet.z)
	for ring in range(0, 30):
		var found := false
		for i in range(-ring, ring + 1):
			for p in [Vector2(i, -ring), Vector2(i, ring), Vector2(-ring, i), Vector2(ring, i)]:
				var wp: Vector2 = Vector2(_wet.x + 30.0, _wet.z) + p * 3.0
				if _terrain.water_depth_at(wp.x, wp.y) <= 0.0 and _terrain.stream_distance(wp.x, wp.y) > 8.0:
					away = Vector3(wp.x, _terrain.height_at(wp.x, wp.y) + 0.05, wp.y)
					found = true
					break
			if found:
				break
		if found:
			break
	_player.global_position = away
	await _frames(2)
	_check(_player.current_interaction().is_empty(), "away from the stream there is no Fill/Drink action")

	# Player does not wade while on the bike: no Fill/Drink while riding.
	_bike.global_position = Vector3(_wet.x, _wet.y + 0.9, _wet.z)
	_bike.park()
	await _teleport_player(Vector3(_wet.x + 1.0, _wet.y, _wet.z))
	_player._mount()
	await _frames(2)
	_check(_player.is_on_bike(), "mounted in the stream")
	var riding := _player.current_interaction()
	_check(riding.is_empty() or str(riding.get("id", "")) != "fill_bottle",
		"no bottle filling while riding the bike")
	_check(str(riding.get("id", "")) == "dismount" or riding.is_empty(), "while riding in water only Dismount is offered")
	_check(_bike.water_depth() > 0.2, "bike reports stream depth under it (%.2f m)" % _bike.water_depth())
	_check(_bike.current_speed_cap() < _bike.max_forward_speed * 0.8,
		"top speed is capped in water (%.2f vs %.2f m/s)" % [_bike.current_speed_cap(), _bike.max_forward_speed])
	_check(_player.survival.can_pedal(), "rider can still pedal in water")
	_player._dismount()
	await _wait(0.3)
	_bike.reset_to_spawn()
	_bike.park()


func _test_pedal_block_and_drain() -> void:
	_bike.reset_to_spawn()
	_bike.park()
	_player.reset_to_spawn()
	await _wait(0.4)
	_player._mount()
	await _wait(0.2)
	_check(_player.is_on_bike() and not _bike.pedal_blocked, "mounted at spawn with pedalling allowed")

	# Normal pedalling: accelerate on the flat spawn pad, stamina drains.
	_player.survival.stamina = 0.8
	_player.survival.hydration = 0.8
	_player.survival.hunger = 0.8
	var before_stamina := _player.survival.stamina
	Input.action_press("accelerate")
	await _wait(1.0)
	Input.action_release("accelerate")
	_check(_player.survival.stamina < before_stamina - 0.002,
		"pedalling drains stamina slowly (%.4f -> %.4f)" % [before_stamina, _player.survival.stamina])
	_check(_bike.forward_speed() > 0.3 or _bike.linear_velocity.length() > 0.3,
		"bike moves when pedalling with stamina (%.2f m/s)" % _bike.forward_speed())
	var after_pedal := _player.survival.stamina
	await _wait(0.6)
	_check(_player.survival.stamina > after_pedal + 0.03,
		"releasing the pedals lets stamina refill while coasting/resting (%.3f -> %.3f)" % [after_pedal, _player.survival.stamina])

	# Any need at zero blocks pedalling.
	_bike.reset_to_spawn()
	_bike.park()
	await _wait(0.4)
	_player._mount()
	await _wait(0.2)
	for need in ["hunger", "hydration"]:
		_player.survival.set(need, 0.0)
		await _wait(0.05)
		_check(_bike.pedal_blocked and not _player.survival.can_pedal(),
			"zero %s blocks pedalling in-world" % need)
		Input.action_press("accelerate")
		await _wait(0.5)
		_check(_bike.engine_force == 0.0, "no pedal force is applied while %s is zero" % need)
		Input.action_release("accelerate")
		_check(absf(_bike.forward_speed()) < 0.5, "bike does not drive away while %s is zero (%.2f m/s)" % [need, _bike.forward_speed()])
		_player.survival.set(need, 1.0)
		await _wait(0.1)
	# Stamina: pedalling drains it to zero, which locks further pedalling.
	_bike.reset_to_spawn()
	await _wait(0.3)
	_player.survival.stamina = 0.005
	_player.survival.hydration = 1.0
	_player.survival.hunger = 1.0
	Input.action_press("accelerate")
	var blocked_after := -1
	for i in 150:
		await physics_frame
		if _player.survival.is_blocked():
			blocked_after = i
			break
	_check(blocked_after >= 0 and _player.survival.stamina == 0.0,
		"long pedalling empties stamina and locks it (%.3f, after %d frames)" % [_player.survival.stamina, blocked_after])
	await physics_frame
	_check(_bike.pedal_blocked and _player.survival.is_blocked(), "empty stamina locks pedalling in-world")
	_check(_bike.engine_force == 0.0, "no pedal force is applied while stamina is empty")
	Input.action_release("accelerate")
	await _wait(0.15)
	_bike.park()
	await _wait(0.2)
	_check(_bike.pedal_blocked, "stamina stays locked while recovering below 20%")
	_player.survival.set("stamina", 0.8)
	await _wait(0.15)
	_check(not _bike.pedal_blocked, "restoring stamina above 20% unlocks pedalling")

	# Eat / drink from the bag unblocks pedalling.
	var inv := _player.inventory
	inv.remove("canned_food", inv.count_of("canned_food"))
	inv.remove("water_bottle", inv.count_of("water_bottle"))
	inv.remove("empty_bottle", inv.count_of("empty_bottle"))
	inv.add("canned_food", 1)
	inv.add("water_bottle", 1)
	_player._mount()
	_player.survival.hunger = 0.0
	await _wait(0.1)
	_check(_bike.pedal_blocked, "hunger at zero blocks pedalling on the bike")
	_check(_player.use_inventory_item("canned_food"), "Eat canned food from the bag works")
	await _wait(0.1)
	_check(not _bike.pedal_blocked and _player.survival.hunger > 0.34, "eating unblocks pedalling")
	_player.survival.hydration = 0.0
	await _wait(0.1)
	_check(_bike.pedal_blocked, "hydration at zero blocks pedalling on the bike")
	_check(_player.use_inventory_item("water_bottle") and inv.count_of("empty_bottle") == 1,
		"Drinking from the bag uses the Water Bottle and returns an Empty Bottle")
	await _wait(0.1)
	_check(not _bike.pedal_blocked, "drinking unblocks pedalling")
	_player._dismount()
	await _wait(0.2)
	_bike.reset_to_spawn()
	_bike.park()

	# Not consumable / absent items are refused.
	_check(not _player.use_inventory_item("scrap"), "Scrap cannot be eaten/drunk")
	_check(not _player.use_inventory_item("water_bottle"), "using an item that is not in the bag fails")
	_check(not _player.use_inventory_item("wheel_old"), "bike parts are not consumables")

	# Water slowing factors (pure maths on the bike).
	_check(is_equal_approx(_bike.speed_cap_for_water(0.0), _bike.max_forward_speed), "dry ground keeps full top speed")
	_check(is_equal_approx(_bike.speed_cap_for_water(_bike.water_slow_depth),
		_bike.max_forward_speed * _bike.water_top_speed_factor), "deep water cuts top speed to the water factor")
	_check(is_equal_approx(_bike.speed_cap_for_water(5.0), _bike.speed_cap_for_water(_bike.water_slow_depth)),
		"slower water factor clamps at full flood")
	var mid := _bike.speed_cap_for_water(_bike.water_slow_depth * 0.5)
	_check(mid < _bike.max_forward_speed and mid > _bike.speed_cap_for_water(_bike.water_slow_depth),
		"water slowdown grows with depth")
	_bike.reset_parts()
	_bike.frame_speed_factor = 0.5
	_check(is_equal_approx(_bike.current_speed_cap(), _bike.max_forward_speed * 0.5),
		"frame damage factor caps top speed")
	_bike.reset_parts()


func _test_water_slowdown() -> void:
	# Ride along the stream channel: the bike is parked broadside/anywhere by
	# the player, so first orient it along the stream tangent (deepest side).
	_bike.reset_to_spawn()
	_bike.park()
	await _teleport_player(_wet + Vector3(1.2, 0.35, 0.0))
	await _wait(0.2)
	var gx := _terrain.stream_distance(_wet.x + 1.5, _wet.z) - _terrain.stream_distance(_wet.x - 1.5, _wet.z)
	var gz := _terrain.stream_distance(_wet.x, _wet.z + 1.5) - _terrain.stream_distance(_wet.x, _wet.z - 1.5)
	var tangent := Vector2(-gz, gx).normalized()
	# Start from whichever point along the tangent has the deepest water.
	var start := Vector2(_wet.x, _wet.z)
	var best_depth := -1.0
	for d in [-2.0, -1.0, 0.0, 1.0, 2.0]:
		var p: Vector2 = Vector2(_wet.x, _wet.z) + tangent * float(d)
		var dp := _terrain.water_depth_at(p.x, p.y)
		if dp > best_depth:
			best_depth = dp
			start = p
	var ahead := tangent
	var depth_back := _terrain.water_depth_at(start.x - tangent.x * 4.0, start.y - tangent.y * 4.0)
	var depth_fwd := _terrain.water_depth_at(start.x + tangent.x * 4.0, start.y + tangent.y * 4.0)
	if depth_back > depth_fwd:
		ahead = -tangent
	_stream_dir = Vector3(ahead.x, 0.0, ahead.y)
	_bike.global_position = Vector3(start.x, _terrain.height_at(start.x, start.y) + 0.05, start.y)
	_bike.rotation = Vector3(0.0, atan2(-ahead.x, -ahead.y), 0.0)
	await _wait(0.4)
	_bike.mount()
	await _wait(0.05)
	var depth := _bike.water_depth()
	_check(depth > 0.2, "bike sits in stream water (%.2f m deep)" % depth)
	var cap := _bike.current_speed_cap()
	_check(cap < _bike.max_forward_speed * 0.85, "in-water speed cap (%.2f) is below the dry cap (%.2f)" % [cap, _bike.max_forward_speed])
	Input.action_press("accelerate")
	await _wait(1.5)
	Input.action_release("accelerate")
	var speed := _bike.forward_speed()
	_check(speed > 0.3, "bike still rides through water (%.2f m/s)" % speed)
	_check(speed < _bike.max_forward_speed * 0.5,
		"water drag holds the bike far below dry top speed (%.2f vs max %.2f m/s)" % [speed, _bike.max_forward_speed])
	_check(absf(speed) < _bike.max_forward_speed * 0.6, "in-water speed stays far under the dry top speed")
	_check(cap > 0.0, "in-water cap is positive (bike still rides)")
	# On dry ground the same 1.5 s of pedalling gets much faster than in water.
	_bike.park()
	_bike.reset_to_spawn()
	_bike.park()
	await _wait(0.4)
	_bike.mount()
	await _wait(0.2)
	Input.action_press("accelerate")
	await _wait(1.5)
	Input.action_release("accelerate")
	var dry_speed := _bike.forward_speed()
	_check(dry_speed > speed + 0.5, "dry pedalling is clearly faster than in water (%.2f vs %.2f m/s)" % [dry_speed, speed])
	_bike.park()
	_bike.reset_to_spawn()
	_bike.park()
	await _wait(0.2)


func _test_wading() -> void:
	# Dry ground: walking speed reaches the normal walk speed.
	_player.reset_to_spawn()
	await _wait(0.4)
	_player.rotation.y = 0.0
	Input.action_press("accelerate")
	await _wait(0.8)
	var dry_speed := Vector2(_player.velocity.x, _player.velocity.z).length()
	Input.action_release("accelerate")
	_check(dry_speed > _player.walk_speed * 0.75, "on dry ground the player walks at walk speed (%.2f m/s)" % dry_speed)
	await _wait(0.2)

	# In the stream: wading is slower the deeper it is.
	_bike.global_position = Vector3(_wet.x + 60.0, 5.0, _wet.z + 60.0)
	_bike.park()
	await _teleport_player(_wet)
	# Walk along the stream channel so the water depth stays about the same.
	_player.rotation.y = atan2(-_stream_dir.x, -_stream_dir.z)
	var depth := _player.water_depth_here()
	var expected := _player.walk_speed * lerpf(1.0, _player.wade_slow_factor,
		clampf(depth / _player.wade_slow_depth, 0.0, 1.0))
	Input.action_press("accelerate")
	await _wait(0.8)
	var wet_speed := Vector2(_player.velocity.x, _player.velocity.z).length()
	Input.action_release("accelerate")
	_check(wet_speed <= expected + 0.4, "wading speed is cut by water depth (%.2f m/s, target %.2f, depth %.2f m)" % [wet_speed, expected, depth])
	_check(wet_speed < dry_speed - 0.2 or depth < 0.1, "wading is clearly slower than walking on dry ground (%.2f vs %.2f)" % [wet_speed, dry_speed])


func _aim_at(point: Vector3) -> void:
	var eye := _player.global_position + Vector3.UP * 1.6
	var d := point - eye
	_player.rotation.y = atan2(-d.x, -d.z)
	var flat := Vector2(d.x, d.z).length()
	var limit := deg_to_rad(_player.max_pitch_deg)
	_player._pitch = clampf(atan2(d.y, maxf(flat, 0.0001)), -limit, limit)
	_player._head.rotation.x = _player._pitch


func _aim_flat(yaw: float, pitch: float) -> void:
	_player.rotation.y = yaw
	_player._pitch = pitch
	_player._head.rotation.x = pitch


## Looks for water within aim reach around the player and aims at its surface.
func _aim_at_water() -> bool:
	for r: float in [0.7, 1.0, 1.4, 1.8, 2.2, 2.6]:
		for i in 16:
			var ang := TAU * float(i) / 16.0
			var p: Vector3 = _player.global_position + Vector3(cos(ang), 0.0, sin(ang)) * r
			if _terrain.water_depth_at(p.x, p.z) > 0.08:
				var level := _terrain.stream_water_level_at(p.x, p.z)
				_aim_at(Vector3(p.x, level, p.z))
				if _player.water_aim_distance() <= _player.water_reach:
					return true
	return false


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _wait(seconds: float) -> void:
	for i in int(round(seconds * float(Engine.physics_ticks_per_second))):
		await physics_frame


func _wait_until(cond: Callable, max_frames: int) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await process_frame
	return cond.call()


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
