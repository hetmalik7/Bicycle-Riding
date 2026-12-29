class_name GearIndicator
extends PanelContainer
## On-bike gear readout: current gear (G1..G7) and pedalling cadence in rpm.
## Thin controller bound to the Bike; Hud shows it only while riding.

@onready var _gear_label: Label = $Row/GearLabel
@onready var _cadence_label: Label = $Row/CadenceLabel

var _bike: Bike


func _ready() -> void:
	add_to_group("gear_indicator")


## Wires the readout to a bike's gear state.
func bind(bike: Bike) -> void:
	assert(bike != null, "GearIndicator needs a Bike to bind.")
	_bike = bike
	_bike.gear_changed.connect(_on_gear_changed)
	_refresh()


func _process(_delta: float) -> void:
	if visible:
		_refresh()


func _on_gear_changed(_new_gear: int) -> void:
	_refresh()


func _refresh() -> void:
	if _bike == null or not is_instance_valid(_bike):
		return
	_gear_label.text = "GEAR %d" % _bike.current_gear()
	var cadence := float(_bike.get_telemetry().get("cadence_rpm", 0.0))
	_cadence_label.text = "%d RPM" % int(round(cadence))
