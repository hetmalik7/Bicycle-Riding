class_name BikePicker
extends Control
## Opening bike chooser: a full-screen modal with one card per playable bike
## (name, blurb and stat bars) and a confirm button. Thin controller: reads the
## cards' contents from BikeVariants, tracks the highlighted bike and emits
## bike_chosen when the player confirms. Hud applies the choice to the Bike.

signal bike_chosen(variant_id: String)

const CARD_NODES := {
	BikeVariants.MTB: {
		"card": "Center/Panel/VBox/Cards/CardMtb",
		"name": "Center/Panel/VBox/Cards/CardMtb/VBox/Name",
		"blurb": "Center/Panel/VBox/Cards/CardMtb/VBox/Blurb",
		"speed": "Center/Panel/VBox/Cards/CardMtb/VBox/Stats/SpeedRow/Bar",
		"accel": "Center/Panel/VBox/Cards/CardMtb/VBox/Stats/AccelRow/Bar",
		"suspension": "Center/Panel/VBox/Cards/CardMtb/VBox/Stats/SuspensionRow/Bar",
		"button": "Center/Panel/VBox/Cards/CardMtb/VBox/Select",
	},
	BikeVariants.GRAVEL: {
		"card": "Center/Panel/VBox/Cards/CardGravel",
		"name": "Center/Panel/VBox/Cards/CardGravel/VBox/Name",
		"blurb": "Center/Panel/VBox/Cards/CardGravel/VBox/Blurb",
		"speed": "Center/Panel/VBox/Cards/CardGravel/VBox/Stats/SpeedRow/Bar",
		"accel": "Center/Panel/VBox/Cards/CardGravel/VBox/Stats/AccelRow/Bar",
		"suspension": "Center/Panel/VBox/Cards/CardGravel/VBox/Stats/SuspensionRow/Bar",
		"button": "Center/Panel/VBox/Cards/CardGravel/VBox/Select",
	},
}

## Currently highlighted bike id (one of BikeVariants.ORDER).
var selected_variant: String = BikeVariants.DEFAULT


func _ready() -> void:
	visible = true
	for id: String in BikeVariants.ORDER:
		_fill_card(id)
	select_variant(BikeVariants.DEFAULT)


func _fill_card(id: String) -> void:
	var nodes: Dictionary = CARD_NODES[id]
	(get_node(str(nodes["name"])) as Label).text = BikeVariants.name_of(id)
	(get_node(str(nodes["blurb"])) as Label).text = BikeVariants.blurb_of(id)
	var stats: Dictionary = BikeVariants.stats_of(id)
	for key: String in ["speed", "accel", "suspension"]:
		var bar := get_node(str(nodes[key])) as TextureProgressBar
		bar.value = float(stats.get(key, 0.0))


## Highlights a bike card without confirming. Unknown ids are ignored.
func select_variant(id: String) -> void:
	if not BikeVariants.has_variant(id):
		return
	selected_variant = id
	for card_id: String in BikeVariants.ORDER:
		var nodes: Dictionary = CARD_NODES[card_id]
		var card := get_node(str(nodes["card"])) as Control
		var button := get_node(str(nodes["button"])) as Button
		var chosen := card_id == selected_variant
		button.text = "Selected" if chosen else "Select"
		button.disabled = chosen
		card.modulate = Color(1.0, 1.0, 1.0, 1.0) if chosen else Color(0.80, 0.82, 0.86, 1.0)


## Confirms the highlighted bike, closes the picker and announces the choice.
## Returns false when the picker is already closed.
func confirm() -> bool:
	if not visible:
		return false
	visible = false
	bike_chosen.emit(selected_variant)
	return true


## True while the player is still choosing (used by Hud.is_modal_open).
func is_open() -> bool:
	return visible


func _on_select_mtb_pressed() -> void:
	select_variant(BikeVariants.MTB)


func _on_select_gravel_pressed() -> void:
	select_variant(BikeVariants.GRAVEL)


func _on_confirm_pressed() -> void:
	confirm()
