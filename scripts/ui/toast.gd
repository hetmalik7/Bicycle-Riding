class_name Toast
extends Control
## Small transient message pill (node-based, shared Alto theme). Hud shows it
## when the player picks an item up; it fades out on its own after a moment.

const SHOW_SECONDS := 1.8
const FADE_SECONDS := 0.35

@onready var _label: Label = $Bottom/Panel/Label

var _tween: Tween
var _message: String = ""


func _ready() -> void:
	visible = false
	modulate.a = 0.0


## Shows `text` immediately, then fades the pill out after SHOW_SECONDS.
func show_message(text: String) -> void:
	_message = text
	_label.text = text
	if _tween != null and _tween.is_valid():
		_tween.kill()
	visible = true
	modulate.a = 1.0
	_tween = create_tween()
	_tween.tween_interval(SHOW_SECONDS)
	_tween.tween_property(self, "modulate:a", 0.0, FADE_SECONDS)
	_tween.tween_callback(_hide)


## Text of the most recent message.
func current_message() -> String:
	return _message


## True while the message is still visible (including its fade-out).
func is_showing() -> bool:
	return visible and modulate.a > 0.0


func _hide() -> void:
	visible = false
