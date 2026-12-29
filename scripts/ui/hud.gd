class_name Hud
extends Control
## In-game HUD overlay (v0.2): top-left survival bars, top-centre compass,
## top-right bag button, the bag panel and the on-bike gear indicator. Sits
## behind the TouchControls in the HUD CanvasLayer. Thin controller: binds the
## player's bag / survival state and the bike's gears to the child scenes and
## opens/closes the bag or the bike status view.

@onready var _bars: SurvivalBars = $SurvivalBars
@onready var _compass: Compass = $Compass
@onready var _bag_button: TextureButton = $BagButton
@onready var _inventory_panel: InventoryPanel = $InventoryPanel
@onready var _gear_indicator: GearIndicator = $GearIndicator

var _player: Player
var _bike: Bike
var _repair_view: Control = null


func _ready() -> void:
	add_to_group("hud")
	_player = get_tree().get_first_node_in_group("player") as Player
	assert(_player != null, "Hud needs a Player in the scene (group 'player').")
	_bike = get_tree().get_first_node_in_group("bike") as Bike
	assert(_bike != null, "Hud needs a Bike in the scene (group 'bike').")
	_inventory_panel.bind(_player)
	_bars.bind(_player.survival)
	_gear_indicator.bind(_bike)
	_repair_view = get_node_or_null("RepairView") as Control
	_wire_touch_controls.call_deferred()


func _process(_delta: float) -> void:
	_gear_indicator.visible = _player.is_on_bike() and not is_modal_open()


## True while the bag panel is open.
func is_inventory_open() -> bool:
	return _inventory_panel.visible


## True while any overlay that should swallow world input is open.
func is_modal_open() -> bool:
	return is_inventory_open() or (_repair_view != null and _repair_view.visible)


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
	if _repair_view != null and not is_inventory_open():
		_repair_view.call("open")


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and _inventory_panel.visible:
		_inventory_panel.close()
		get_viewport().set_input_as_handled()
