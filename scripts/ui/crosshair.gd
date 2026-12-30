class_name Crosshair
extends Control
## Screen-centre aim reticle on foot: a tiny white dot with a subtle dark rim
## that grows and turns amber while the aim ray is on an Interact target. Thin
## controller: Hud toggles visibility (hidden on the bike and while modals are
## open) and calls `set_target_active`; the dot itself is a TextureRect node.

@export var normal_texture: Texture2D
@export var active_texture: Texture2D

@onready var _dot: TextureRect = $Center/Dot

var _active: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_apply()


## True while the aim dot is showing the amber, slightly larger active state.
func is_target_active() -> bool:
	return _active


## Switches between the normal white dot and the amber active dot.
func set_target_active(active: bool) -> void:
	if active == _active and _dot.texture != null:
		return
	_active = active
	_apply()


func _apply() -> void:
	_dot.texture = active_texture if _active else normal_texture
