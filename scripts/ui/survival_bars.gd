class_name SurvivalBars
extends VBoxContainer
## Top-left survival HUD: stamina, hydration and hunger bars. Thin controller
## that mirrors the player's Survival values into three TextureProgressBar nodes.

@onready var _bars: Array[TextureProgressBar] = [
	$StaminaRow/Bar, $HydrationRow/Bar, $HungerRow/Bar,
]
@onready var _icons: Array[TextureRect] = [
	$StaminaRow/Icon, $HydrationRow/Icon, $HungerRow/Icon,
]

var _survival: Survival


func _ready() -> void:
	add_to_group("survival_bars")


## Wires the bars to the survival state and keeps them in sync.
func bind(survival: Survival) -> void:
	_survival = survival
	_survival.changed.connect(_refresh)
	_refresh()


func _refresh() -> void:
	if _survival == null:
		return
	_set_bar(0, _survival.stamina)
	_set_bar(1, _survival.hydration)
	_set_bar(2, _survival.hunger)


func _set_bar(index: int, value: float) -> void:
	_bars[index].value = value
	# Dim the icon when the bar is empty (that need is blocking pedalling).
	_icons[index].modulate = Color(1.0, 1.0, 1.0, 1.0 if value > 0.0 else 0.4)
