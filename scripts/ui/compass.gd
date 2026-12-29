class_name Compass
extends Control
## Top-centre compass strip: plain N / E / S / W labels sliding horizontally
## with the direction the player is facing (no markers, no objective icons).
## North is -Z, East is +X. On the bike it follows the rider camera so free-look
## turns the strip.

const SPAN_DEG := 150.0
const CARDINALS := {"N": 0.0, "E": 90.0, "S": 180.0, "W": 270.0}
const LABEL_WIDTH := 36.0

@onready var _labels: Dictionary = {
	"N": $N, "E": $E, "S": $S, "W": $W,
}

var _player: Player


func _ready() -> void:
	add_to_group("compass")
	_player = get_tree().get_first_node_in_group("player") as Player


func _process(_delta: float) -> void:
	refresh()


## Heading in degrees clockwise from north (0..360) for the current view.
func current_heading_deg() -> float:
	if _player == null or not is_instance_valid(_player):
		return 0.0
	var fwd: Vector3
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if _player.is_on_bike() and cam != null:
		fwd = -cam.global_transform.basis.z
	else:
		fwd = -_player.global_transform.basis.z
	return fposmod(rad_to_deg(atan2(fwd.x, -fwd.z)), 360.0)


func refresh() -> void:
	var heading := current_heading_deg()
	for key: String in CARDINALS:
		var label: Label = _labels[key]
		var delta := wrapf(float(CARDINALS[key]) - heading, -180.0, 180.0)
		label.visible = absf(delta) <= SPAN_DEG * 0.5
		if label.visible:
			label.position = Vector2(size.x * 0.5 + delta / SPAN_DEG * size.x - LABEL_WIDTH * 0.5, 1.0)
