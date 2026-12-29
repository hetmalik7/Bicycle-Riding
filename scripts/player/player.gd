class_name Player
extends CharacterBody3D
## First-person player. Walks around on foot with nothing of the character ever
## drawn (no mesh, no shadow: only the CollisionShape3D and the eye camera), and
## mounts / dismounts the bike when allowed. All movement input arrives through
## the shared InputMap actions (accelerate = forward, brake = back,
## steer_left/right = strafe left/right, interact = contextual action,
## reset = back to spawn), whichever source it came from (keyboard, joystick or
## touch buttons). Turning on foot is done by looking around (mouse / drag).
##
## v0.2: owns the ten-slot inventory and the survival needs, wades slower in
## stream water and resolves the single contextual Interact action (Mount,
## Dismount, Collect, Pick Berries, Fill Bottle, Drink, Rest until Sunrise).

@export_group("Walk")
## Walking speed on foot, in m/s.
@export var walk_speed: float = 3.2
## How quickly walking speed builds up or drops, in m/s^2.
@export var ground_accel: float = 24.0
## Downward acceleration in m/s^2.
@export var gravity: float = 20.0

@export_group("Look")
## Radians of view turn per pixel dragged (or per mouse count).
@export var look_sensitivity: float = 0.0026
## How far up or down the player can look, in degrees.
@export var max_pitch_deg: float = 75.0

@export_group("Water")
## Walk speed multiplier when wading at least `wade_slow_depth` deep.
@export_range(0.1, 1.0, 0.01) var wade_slow_factor: float = 0.45
## Water depth (m) at which wading is slowest.
@export var wade_slow_depth: float = 0.55
## How far (m) from the player water can still be reached for Fill / Drink.
@export var water_reach: float = 1.8

@export_group("Bike")
## How close (metres from the player to the bike's outline) the Interact prompt
## appears.
@export var interact_range: float = 1.5
## Where the player steps off, in the bike's local space (+X = bike's right,
## away from the chain side).
@export var dismount_offset: Vector3 = Vector3(0.85, 0.0, 0.12)

@onready var _head: Node3D = $Head
@onready var _camera: Camera3D = $Head/Camera3D
@onready var _shape: CollisionShape3D = $CollisionShape3D

## Ten-slot bag (no saving; starts empty, filled by loot in the world).
var inventory: Inventory = Inventory.new()
## Stamina / hydration / hunger, each 0..1.
var survival: Survival = Survival.new()

var _bike: Bike
var _terrain: TerrainGenerator
var _on_bike: bool = false
var _pitch: float = 0.0
var _look_finger: int = -1
var _mouse_look: bool = true
var _spawn_transform: Transform3D


func _enter_tree() -> void:
	add_to_group("player")


func _ready() -> void:
	_spawn_transform = global_transform
	# Mouse look is for desktop only; on phones the emulated mouse events from
	# touches would double up with the screen-drag look below.
	_mouse_look = not DisplayServer.is_touchscreen_available()
	_bike = get_tree().get_first_node_in_group("bike") as Bike
	assert(_bike != null, "Player needs a Bike in the scene (group 'bike').")
	_terrain = get_tree().get_first_node_in_group("terrain_generator") as TerrainGenerator
	_camera.current = true


## True while the player is riding the bike.
func is_on_bike() -> bool:
	return _on_bike


## True when the parked bike is close enough on foot to mount or inspect.
func is_near_bike() -> bool:
	return _bike.is_parked() and _bike_in_reach()


## True when the contextual Interact button should be offered.
func can_interact() -> bool:
	return not current_interaction().is_empty()


## Contextual Interact action right now, or {} when there is none.
## On the bike it is only Dismount. On foot the nearest valid candidate wins:
## Mount, an interactable node in group "interactables" (loot, berries,
## shelter rest), or a stream (Fill Bottle / Drink).
func current_interaction() -> Dictionary:
	if _on_bike:
		if _bike.can_dismount():
			return {"id": "dismount", "label": "Dismount", "distance": 0.0}
		return {}
	var best := {}
	if is_near_bike():
		best = {"id": "mount", "label": "Mount", "distance": _bike_gap()}
	if is_inside_tree():
		for node in get_tree().get_nodes_in_group("interactables"):
			if not node.has_method("interaction_offer"):
				continue
			var offer: Dictionary = node.interaction_offer(self)
			if offer.is_empty():
				continue
			if best.is_empty() or float(offer.get("distance", INF)) < float(best["distance"]):
				best = offer
	var water_d := nearest_water_distance()
	if water_d <= water_reach:
		var water_offer := _water_interaction(water_d)
		if not water_offer.is_empty() and (best.is_empty() or water_d < float(best["distance"])):
			best = water_offer
	return best


## Runs the given interaction (from current_interaction()). Returns true when
## something was done.
func perform_interaction(action: Dictionary) -> bool:
	if action.is_empty():
		return false
	match str(action.get("id", "")):
		"mount":
			_mount()
			return _on_bike
		"dismount":
			_dismount()
			return not _on_bike
		"fill_bottle":
			return fill_bottle()
		"drink":
			return use_inventory_item("water_bottle")
		_:
			var node: Object = action.get("node")
			if node != null and is_instance_valid(node) and node.has_method("interact"):
				return bool(node.interact(str(action["id"]), self))
	return false


## Back to the on-foot spawn point (only on foot; while riding the bike's own
## reset sends the bike to its spawn).
func reset_to_spawn() -> void:
	global_position = _spawn_transform.origin
	rotation = _spawn_transform.basis.get_euler()
	velocity = Vector3.ZERO
	_reset_pitch()


## Depth of stream water at the player's feet, in metres (0 on dry ground).
func water_depth_here() -> float:
	if _terrain == null or not is_instance_valid(_terrain):
		return 0.0
	return _terrain.water_depth_at(global_position.x, global_position.z)


## Rough distance to the nearest reachable stream water: 0 when wading, the
## ring radius when water touches a nearby sample point, INF when none.
func nearest_water_distance() -> float:
	if _terrain == null or not is_instance_valid(_terrain) or _on_bike:
		return INF
	if water_depth_here() > 0.03:
		return 0.0
	for r: float in [0.9, 1.7]:
		for i in 8:
			var ang := TAU * float(i) / 8.0
			var p: Vector3 = global_position + Vector3(cos(ang), 0.0, sin(ang)) * r
			if _terrain.water_depth_at(p.x, p.z) > 0.03:
				return r
	return INF


## True when the player is at water and carries an empty bottle to fill.
func can_fill_bottle() -> bool:
	return inventory.count_of("empty_bottle") > 0 and nearest_water_distance() <= water_reach


## Fills one Empty Bottle at a stream: Empty Bottle -> Water Bottle.
func fill_bottle() -> bool:
	if not can_fill_bottle():
		return false
	if not inventory.remove("empty_bottle", 1):
		return false
	inventory.add("water_bottle", 1)
	return true


## Eats / drinks one item of `id` from the bag (only consumables). Water
## Bottle comes back as an Empty Bottle so bottles are reusable.
func use_inventory_item(id: String) -> bool:
	if inventory.count_of(id) <= 0:
		return false
	var def := ItemDB.get_item(id)
	var action := str(def.get("action", ""))
	if action != "Eat" and action != "Drink":
		return false
	if not inventory.remove(id, 1):
		return false
	survival.consume(def)
	var returns := str(def.get("returns", ""))
	if not returns.is_empty():
		inventory.add(returns, 1)
	return true


## True while the player stands inside any shelter zone (group "shelter_zones").
func is_in_shelter() -> bool:
	if not is_inside_tree():
		return false
	for zone in get_tree().get_nodes_in_group("shelter_zones"):
		if zone.has_method("contains_point") and zone.contains_point(global_position):
			return true
	return false


func _water_interaction(distance: float) -> Dictionary:
	if inventory.count_of("empty_bottle") > 0:
		return {"id": "fill_bottle", "label": "Fill Bottle", "distance": distance}
	if inventory.count_of("water_bottle") > 0:
		return {"id": "drink", "label": "Drink", "distance": distance}
	return {}


func _physics_process(delta: float) -> void:
	_tick_survival(delta)

	if _on_bike:
		# On the bike the E key is Shift Up, so only a plain Interact press
		# (Enter or the touch Interact button) dismounts.
		if Input.is_action_just_pressed("interact") and not Input.is_action_just_pressed("shift_up") \
				and _bike.can_dismount():
			_dismount()
		return

	if Input.is_action_just_pressed("interact"):
		var action := current_interaction()
		if not action.is_empty() and str(action["id"]) == "mount":
			_mount()
			return
		if not action.is_empty():
			perform_interaction(action)
			return
	if Input.is_action_just_pressed("reset"):
		reset_to_spawn()
		return

	# Move relative to where the player is facing: forward/back plus strafe.
	# Turning is done by looking around, not by the movement stick. Wading in
	# stream water slows the walk the deeper it gets.
	var walk := Input.get_action_strength("accelerate") - Input.get_action_strength("brake")
	var strafe := Input.get_action_strength("steer_right") - Input.get_action_strength("steer_left")
	var move := Vector2(strafe, walk)
	if move.length() > 1.0:
		move = move.normalized()
	var basis := global_transform.basis
	var depth := water_depth_here()
	var slow := lerpf(1.0, wade_slow_factor, clampf(depth / maxf(wade_slow_depth, 0.01), 0.0, 1.0))
	var target := (-basis.z * move.y + basis.x * move.x) * walk_speed * slow
	var planar := Vector3(velocity.x, 0.0, velocity.z).move_toward(target, ground_accel * delta)
	velocity.x = planar.x
	velocity.z = planar.z
	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y -= gravity * delta
	move_and_slide()


func _tick_survival(delta: float) -> void:
	var can_pedal := survival.can_pedal()
	var pedaling := _on_bike and can_pedal and Input.get_action_strength("accelerate") > 0.05
	var planar_speed := Vector2(velocity.x, velocity.z).length()
	var moving_on_foot := not _on_bike and planar_speed > 0.4
	survival.tick(delta, pedaling, moving_on_foot, is_in_shelter())
	_bike.pedal_blocked = not survival.can_pedal()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			if _look_finger == -1 and not _look_blocked(touch.position):
				_look_finger = touch.index
		elif touch.index == _look_finger:
			_look_finger = -1
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _look_finger:
			_apply_look(drag.relative)
	elif _mouse_look:
		if event is InputEventMouseMotion:
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				_apply_look((event as InputEventMouseMotion).relative)
		elif event is InputEventMouseButton:
			var button := event as InputEventMouseButton
			if button.button_index == MOUSE_BUTTON_LEFT and button.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _apply_look(relative: Vector2) -> void:
	# Swipe / move right turns right; swipe / move up looks up.
	var yaw_delta := -relative.x * look_sensitivity
	var pitch_delta := -relative.y * look_sensitivity
	if _on_bike:
		_bike.add_look(yaw_delta, pitch_delta)
	else:
		rotate_y(yaw_delta)
		var limit := deg_to_rad(max_pitch_deg)
		_pitch = clampf(_pitch + pitch_delta, -limit, limit)
		_head.rotation.x = _pitch


func _look_blocked(point: Vector2) -> bool:
	var controls := get_tree().get_first_node_in_group("touch_controls") as TouchControls
	return controls != null and controls.blocks_look(point)


func _reset_pitch() -> void:
	_pitch = 0.0
	_head.rotation.x = 0.0


## Gap in metres between the player and the bike's rectangular outline.
func _bike_gap() -> float:
	var local := _bike.global_transform.affine_inverse() * global_position
	var gap_x := maxf(absf(local.x) - 0.25, 0.0)
	var gap_z := maxf(absf(local.z) - 0.85, 0.0)
	if absf(local.y) >= 1.6:
		return INF
	return Vector2(gap_x, gap_z).length()


func _bike_in_reach() -> bool:
	return _bike_gap() <= interact_range


func _mount() -> void:
	if not _bike.mount():
		return
	_on_bike = true
	velocity = Vector3.ZERO
	_look_finger = -1
	_shape.set_deferred("disabled", true)
	_camera.current = false


func _dismount() -> void:
	# Step off to the side, on the first bit of ground under that spot.
	var bike_xform := _bike.global_transform
	var spot := bike_xform * dismount_offset
	var query := PhysicsRayQueryParameters3D.create(spot + Vector3.UP * 1.0, spot + Vector3.DOWN * 2.5, 1)
	query.exclude = [_bike.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		push_error("Player: no ground under the dismount spot %s." % str(spot))
		return
	global_position = Vector3(spot.x, (hit["position"] as Vector3).y + 0.02, spot.z)
	rotation = Vector3(0.0, bike_xform.basis.get_euler().y, 0.0)
	velocity = Vector3.ZERO
	_reset_pitch()
	_look_finger = -1
	_on_bike = false
	_shape.set_deferred("disabled", false)
	_bike.park()
	_camera.current = true
