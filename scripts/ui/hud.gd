class_name Hud
extends Control
## In-game HUD overlay (v0.2): top-left survival bars, top-centre compass,
## top-right bag button, the bag panel, the on-bike gear indicator and the
## opening bike picker. Sits behind the TouchControls in the HUD CanvasLayer.
## Thin controller: binds the player's bag / survival state and the bike's
## gears to the child scenes, opens/closes the bag or the bike status view, and
## applies the opening bike picker's choice to the Bike.

@onready var _bars: SurvivalBars = $SurvivalBars
@onready var _compass: Compass = $Compass
@onready var _bag_button: TextureButton = $BagButton
@onready var _inventory_panel: InventoryPanel = $InventoryPanel
@onready var _gear_indicator: GearIndicator = $GearIndicator
@onready var _toast: Toast = $Toast
@onready var _bike_picker: BikePicker = $BikePicker
@onready var _crosshair: Crosshair = $Crosshair
@onready var _repair_view: RepairView = $RepairView

var _player: Player
var _bike: Bike


func _ready() -> void:
	add_to_group("hud")
	_player = get_tree().get_first_node_in_group("player") as Player
	assert(_player != null, "Hud needs a Player in the scene (group 'player').")
	_bike = get_tree().get_first_node_in_group("bike") as Bike
	assert(_bike != null, "Hud needs a Bike in the scene (group 'bike').")
	_inventory_panel.bind(_player)
	_bars.bind(_player.survival)
	_gear_indicator.bind(_bike)
	_player.item_added.connect(_on_item_added)
	_bike_picker.bike_chosen.connect(_on_bike_chosen)
	_repair_view.bind(_player, _bike)
	_wire_touch_controls.call_deferred()
	_update_crosshair()


func _process(_delta: float) -> void:
	_gear_indicator.visible = _player.is_on_bike() and not is_modal_open()
	_update_crosshair()


## Shows the screen-centre dot only on foot with no modal overlay, amber while
## the aim ray rests on an Interact target.
func _update_crosshair() -> void:
	var show := not _player.is_on_bike() and not is_modal_open()
	_crosshair.visible = show
	_crosshair.set_target_active(show and not _player.current_interaction().is_empty())


## True while the bag panel is open.
func is_inventory_open() -> bool:
	return _inventory_panel.visible


## True while the opening bike picker is waiting for a choice.
func is_bike_picker_open() -> bool:
	return _bike_picker.is_open()


## True while any overlay that should swallow world input is open.
func is_modal_open() -> bool:
	return is_inventory_open() or is_bike_picker_open() or _repair_view.visible


## Confirms the opening bike picker with `variant_id` (or the highlighted bike
## when empty) and applies that preset to the Bike. Returns false if already
## closed or the id is unknown.
func choose_bike(variant_id: String = "") -> bool:
	if not _bike_picker.is_open():
		return false
	if not variant_id.is_empty():
		if not BikeVariants.has_variant(variant_id):
			return false
		_bike_picker.select_variant(variant_id)
	return _bike_picker.confirm()


func _on_bike_chosen(variant_id: String) -> void:
	if _bike.set_variant(variant_id):
		AudioManager.sfx("bike_select", -2.0)


func _on_item_added(item_id: String, count: int) -> void:
	_toast.show_message("+%d %s added to inventory" % [count, ItemDB.name_of(item_id)])
	AudioManager.sfx("pickup", -3.0)
	AudioManager.sfx("toast", -10.0)


func open_inventory() -> void:
	if is_modal_open():
		return
	_inventory_panel.open()


func close_inventory() -> void:
	_inventory_panel.close()


func _on_bag_pressed() -> void:
	if _inventory_panel.visible:
		_inventory_panel.close()
	elif not is_modal_open():
		_inventory_panel.open()


func _wire_touch_controls() -> void:
	var controls := get_tree().get_first_node_in_group("touch_controls") as TouchControls
	if controls != null:
		controls.status_pressed.connect(_on_status_pressed)


func _on_status_pressed() -> void:
	if is_bike_picker_open() or is_inventory_open():
		return
	_repair_view.open()


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel"):
		return
	if _inventory_panel.visible:
		_inventory_panel.close()
		get_viewport().set_input_as_handled()
	elif _repair_view.visible:
		_repair_view.close()
		get_viewport().set_input_as_handled()
