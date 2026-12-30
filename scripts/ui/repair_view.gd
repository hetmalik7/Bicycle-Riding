class_name RepairView
extends Control
## 3D bike repair modal: a showcase copy of the active bike model (drag to
## rotate, slow auto-turn) beside the five damageable parts with condition bars,
## the repair recipe for the selected part and a Repair button, plus Close.
## Thin controller: reads/writes the Bike's part conditions and the Player's
## inventory; all layout lives in scenes/ui/repair_view.tscn.

const ROW_PATHS := {
	"wheel_front": "Center/Panel/VBox/Body/Parts/WheelFrontRow",
	"wheel_rear": "Center/Panel/VBox/Body/Parts/WheelRearRow",
	"chain": "Center/Panel/VBox/Body/Parts/ChainRow",
	"brakes": "Center/Panel/VBox/Body/Parts/BrakesRow",
	"fork": "Center/Panel/VBox/Body/Parts/ForkRow",
}
## Degrees per second of the slow showcase turn while open and not dragged.
const AUTO_SPIN_SPEED := 0.45
## Radians of showcase rotation per pixel dragged.
const DRAG_ROTATE_SPEED := 0.012

@onready var _pivot: Node3D = $Center/Panel/VBox/Body/Left/Showcase/Viewport/Pivot
@onready var _camera: Camera3D = $Center/Panel/VBox/Body/Left/Showcase/Viewport/Camera
@onready var _selected_name: Label = $Center/Panel/VBox/Body/Left/SelectedName
@onready var _selected_status: Label = $Center/Panel/VBox/Body/Left/SelectedStatus
@onready var _recipe: Label = $Center/Panel/VBox/Body/Left/Recipe
@onready var _repair: Button = $Center/Panel/VBox/Body/Left/Repair

var _player: Player
var _bike: Bike
var _selected_part: String = "wheel_front"
var _model: Node3D
var _model_path: String = ""
var _dragging: bool = false


func _ready() -> void:
	visible = false
	_dragging = false


func _process(delta: float) -> void:
	if visible and not _dragging and _model != null:
		_pivot.rotate_y(AUTO_SPIN_SPEED * delta)


## Wires the view to the player's bag and the active bike.
func bind(player: Player, bike: Bike) -> void:
	if _bike != null and _bike.condition_changed.is_connected(_on_condition_changed):
		_bike.condition_changed.disconnect(_on_condition_changed)
	if _player != null and _player.inventory.changed.is_connected(_on_inventory_changed):
		_player.inventory.changed.disconnect(_on_inventory_changed)
	_player = player
	_bike = bike
	if _bike != null:
		_bike.condition_changed.connect(_on_condition_changed)
	if _player != null:
		_player.inventory.changed.connect(_on_inventory_changed)
	if visible:
		_refresh_all()


## Opens the repair view (loading the active bike model and choosing a damaged
## part first). Returns false when the view is not bound to a bike/player.
func open() -> bool:
	if _bike == null or _player == null:
		return false
	if visible:
		return true
	visible = true
	_dragging = false
	_load_showcase()
	_select_initial_part()
	_refresh_all()
	return true


func close() -> void:
	_dragging = false
	visible = false


func is_open() -> bool:
	return visible


## Currently selected part id (one of ItemDB.BIKE_PARTS).
func selected_part() -> String:
	return _selected_part


## Model scene path currently shown in the 3D showcase ("" before first open).
func showcase_model_path() -> String:
	return _model_path


## Highlights `part` and refreshes its condition + recipe details.
func select_part(part: String) -> void:
	if not ItemDB.BIKE_PARTS.has(part):
		return
	_selected_part = part
	_refresh_rows()
	_refresh_detail()


func _select_initial_part() -> void:
	for part in ItemDB.BIKE_PARTS:
		if _bike.condition_of(part) < 1.0:
			_selected_part = part
			return
	_selected_part = "wheel_front"


func _load_showcase() -> void:
	var path := BikeVariants.model_path(_bike.get_variant_id())
	if path == _model_path and _model != null:
		return
	if _model != null:
		_pivot.remove_child(_model)
		_model.queue_free()
		_model = null
	_model_path = path
	var packed := load(path) as PackedScene
	assert(packed != null, "RepairView: cannot load bike model %s." % path)
	_model = packed.instantiate() as Node3D
	assert(_model != null, "RepairView: bike model %s has no 3D root." % path)
	_model.name = "Model"
	_pivot.add_child(_model)
	_pivot.rotation = Vector3.ZERO
	_frame_camera()


## Frames the whole showcase model in the SubViewport camera (three-quarter
## side view) using its local-space mesh bounds.
func _frame_camera() -> void:
	var box := _model_bounds()
	var center := box.get_center()
	var radius := maxf(box.size.length() * 0.5, 0.3)
	var half_fov := deg_to_rad(_camera.fov * 0.5)
	var distance := radius / maxf(sin(half_fov), 0.05) * 0.82
	var view_dir := Vector3(1.0, 0.34, 0.48).normalized()
	_camera.look_at_from_position(center + view_dir * distance, center, Vector3.UP)


func _model_bounds() -> AABB:
	var box := AABB()
	var has_box := false
	var stack: Array[Node] = [_model]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh == null:
				continue
			var local_xf := _pivot.global_transform.affine_inverse() * mi.global_transform
			var mesh_box := local_xf * mi.get_aabb()
			if not has_box:
				box = mesh_box
				has_box = true
			else:
				box = box.merge(mesh_box)
	return box if has_box else AABB(Vector3(-0.9, 0.0, -0.3), Vector3(1.8, 1.1, 0.6))


func _refresh_all() -> void:
	_refresh_rows()
	_refresh_detail()


func _refresh_rows() -> void:
	if _bike == null:
		return
	for part in ItemDB.BIKE_PARTS:
		var base := str(ROW_PATHS[part])
		var row := get_node(base) as Button
		var bar := get_node(base + "/Row/Bar") as TextureProgressBar
		var value := get_node(base + "/Row/Value") as Label
		var condition := _bike.condition_of(part)
		bar.value = condition
		value.text = "%d%%" % roundi(condition * 100.0)
		row.set_pressed_no_signal(part == _selected_part)


func _refresh_detail() -> void:
	if _bike == null or _player == null:
		return
	var part := _selected_part
	var condition := _bike.condition_of(part)
	var inventory := _player.inventory
	_selected_name.text = str(ItemDB.BIKE_PART_NAMES.get(part, part))
	_selected_status.text = "%s (%d%%)" % [ItemDB.condition_name(condition), roundi(condition * 100.0)]
	var kind := str(ItemDB.PART_ITEM_KIND.get(part, ""))
	var cost := ItemDB.SCRAP_COST_PER_REPAIR
	var scrap := inventory.count_of("scrap")
	var pick := inventory.lowest_part_for_kind(kind) if not kind.is_empty() else {}
	if condition >= 1.0:
		_recipe.text = "At full condition"
	elif pick.is_empty():
		var missing := "Need a %s part + %d Scrap" % [ItemDB.PART_KIND_NAMES.get(kind, kind), cost]
		if scrap < cost:
			missing += " (have %d Scrap)" % scrap
		_recipe.text = missing
	else:
		var tier := clampi(int(pick.get("tier", 0)), 0, ItemDB.TIER_REPAIR.size() - 1)
		var item_text := "%s (+%d%%)" % [
			ItemDB.repair_cost_text(str(pick.get("id", ""))),
			roundi(float(ItemDB.TIER_REPAIR[tier]) * 100.0),
		]
		if scrap < cost:
			item_text += " (have %d Scrap)" % scrap
		_recipe.text = item_text
	_repair.disabled = not _bike.can_repair(part, inventory)


func _on_condition_changed(_part: String, _condition: float) -> void:
	if visible:
		_refresh_all()


func _on_inventory_changed() -> void:
	if visible:
		_refresh_detail()


func _rotate_showcase(delta_x: float) -> void:
	_pivot.rotate_y(delta_x * DRAG_ROTATE_SPEED)


func _on_showcase_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
		_rotate_showcase((event as InputEventMouseMotion).relative.x)
		accept_event()
	elif event is InputEventScreenTouch:
		_dragging = (event as InputEventScreenTouch).pressed
		accept_event()
	elif event is InputEventScreenDrag and _dragging:
		_rotate_showcase((event as InputEventScreenDrag).relative.x)
		accept_event()


func _on_wheel_front_pressed() -> void:
	select_part("wheel_front")


func _on_wheel_rear_pressed() -> void:
	select_part("wheel_rear")


func _on_chain_pressed() -> void:
	select_part("chain")


func _on_brakes_pressed() -> void:
	select_part("brakes")


func _on_fork_pressed() -> void:
	select_part("fork")


func _on_repair_pressed() -> void:
	if _bike == null or _player == null:
		return
	if _bike.repair_part(_selected_part, _player.inventory):
		AudioManager.sfx("repair_success", -2.0)
		_refresh_all()
	else:
		AudioManager.sfx("repair_fail", -4.0)


func _on_close_pressed() -> void:
	close()
