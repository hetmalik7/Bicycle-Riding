class_name InventoryPanel
extends Control
## Bag overlay: ten real slots in a 5 x 2 grid, plus an action column beside the
## grid for the selected item (Eat / Drink / Fill). Tapping a slot selects the
## item; its usable actions appear next to the grid. Fill (Empty Bottle) only
## works while standing at a stream, so it stays disabled elsewhere.

@onready var _slots: Array[InventorySlot] = [
	$Center/Panel/VBox/Row/Grid/Slot0, $Center/Panel/VBox/Row/Grid/Slot1,
	$Center/Panel/VBox/Row/Grid/Slot2, $Center/Panel/VBox/Row/Grid/Slot3,
	$Center/Panel/VBox/Row/Grid/Slot4, $Center/Panel/VBox/Row/Grid/Slot5,
	$Center/Panel/VBox/Row/Grid/Slot6, $Center/Panel/VBox/Row/Grid/Slot7,
	$Center/Panel/VBox/Row/Grid/Slot8, $Center/Panel/VBox/Row/Grid/Slot9,
]
@onready var _selected_name: Label = $Center/Panel/VBox/Row/Actions/SelectedName
@onready var _hint: Label = $Center/Panel/VBox/Row/Actions/Hint
@onready var _eat: Button = $Center/Panel/VBox/Row/Actions/Eat
@onready var _drink: Button = $Center/Panel/VBox/Row/Actions/Drink
@onready var _fill: Button = $Center/Panel/VBox/Row/Actions/Fill
@onready var _fill_hint: Label = $Center/Panel/VBox/Row/Actions/FillHint

var _player: Player
var _inventory: Inventory


func _ready() -> void:
	visible = false
	for slot in _slots:
		slot.slot_clicked.connect(_on_slot_clicked)


## Wires the panel to the player's bag.
func bind(player: Player) -> void:
	_player = player
	_inventory = player.inventory
	_inventory.changed.connect(_refresh)
	_refresh()


func open() -> void:
	visible = true
	_refresh()


func close() -> void:
	visible = false
	if _inventory != null:
		_inventory.clear_selection()


func toggle() -> void:
	if visible:
		close()
	else:
		open()


func _process(_delta: float) -> void:
	if visible and _fill.visible:
		_update_fill_state()


func _on_slot_clicked(index: int) -> void:
	if _inventory == null:
		return
	if _inventory.selected == index:
		_inventory.select(-1)
	else:
		_inventory.select(index)


func _refresh() -> void:
	if _inventory == null:
		return
	for i in _slots.size():
		_slots[i].set_slot(i, _inventory.item_at(i), _inventory.count_at(i), _inventory.selected == i)
	var def := _inventory.selected_item()
	if def.is_empty():
		_selected_name.text = "Nothing selected"
		_hint.visible = true
		_eat.visible = false
		_drink.visible = false
		_fill.visible = false
		_fill_hint.visible = false
		return
	_selected_name.text = "%s  x%d" % [str(def["name"]), _inventory.count_at(_inventory.selected)]
	_hint.visible = false
	var action := str(def.get("action", ""))
	_eat.visible = action == "Eat"
	_drink.visible = action == "Drink"
	_fill.visible = str(def.get("type", "")) == "bottle"
	_fill_hint.visible = _fill.visible
	if _fill.visible:
		_update_fill_state()


func _update_fill_state() -> void:
	var can_fill := _player != null and _player.can_fill_bottle()
	_fill.disabled = not can_fill
	_fill_hint.text = "Aim at a stream" if not can_fill else "At a stream"


func _on_eat() -> void:
	_use_selected()


func _on_drink() -> void:
	_use_selected()


func _use_selected() -> void:
	if _player == null or _inventory == null:
		return
	var id := _inventory.item_at(_inventory.selected)
	if id.is_empty():
		return
	_player.use_inventory_item(id)


func _on_fill() -> void:
	if _player == null:
		return
	_player.fill_bottle()
