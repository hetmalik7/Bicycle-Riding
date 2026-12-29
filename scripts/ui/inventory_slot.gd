class_name InventorySlot
extends Button
## One of the ten bag slots: a glass button showing the item icon and stack
## count. The parent InventoryPanel owns the selection; this scene only shows
## the slot's state and reports taps.

signal slot_clicked(index: int)

## Slot index inside the inventory (0..9), assigned by the panel.
var index: int = -1
## Item id currently shown ("" when empty).
var item_id: String = ""

@onready var _icon: TextureRect = $Icon
@onready var _count: Label = $Count


## Fills the slot from inventory data. `selected` shows the amber pressed look.
func set_slot(slot_index: int, id: String, count: int, selected: bool) -> void:
	index = slot_index
	item_id = id
	set_pressed_no_signal(selected)
	if id.is_empty():
		_icon.texture = null
		_count.text = ""
		tooltip_text = ""
	else:
		_icon.texture = ItemDB.icon_of(id)
		_count.text = "x%d" % count if count > 1 else ""
		tooltip_text = ItemDB.name_of(id)


func _on_pressed() -> void:
	slot_clicked.emit(index)
