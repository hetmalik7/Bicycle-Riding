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
## Dismount, Take/Swap Bike, Pick Up, Pick Berries, Fill Bottle, Drink, Rest
## until Sunrise). On foot the action is chosen by aiming the screen-centre
## crosshair at a target within reach.

## Emitted when `add_item` moves items into the bag (Hud toast listens).
signal item_added(item_id: String, count: int)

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
## How far (m) along the aim ray water can be reached for Fill / Drink.
@export var water_reach: float = 3.5

@export_group("Aim")
## How far (m) the screen-centre aim ray can reach a target on foot.
@export var aim_range: float = 3.5
## Extra slack (m) added around a target's aim bounds to make aiming forgiving.
@export var aim_assist: float = 0.15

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
var _step_accum: float = 0.0

## Metres walked between on-foot footstep sounds.
const FOOTSTEP_STRIDE := 1.45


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


## Adds `count` of `id` to the bag when all of it fits, emitting `item_added`
## so the HUD can show a pickup message. Returns false (bag untouched) when it
## does not fit or the item is unknown.
func add_item(id: String, count: int = 1) -> bool:
	if id.is_empty() or count <= 0 or not inventory.can_add(id, count):
		return false
	if inventory.add(id, count) != 0:
		return false
	item_added.emit(id, count)
	return true


## True when the contextual Interact button should be offered.
func can_interact() -> bool:
	return not current_interaction().is_empty()


## World-space origin of the on-foot aim ray (the active eye camera).
func aim_origin() -> Vector3:
	return _camera.global_position


## Unit forward direction of the on-foot aim ray (screen centre).
func aim_direction() -> Vector3:
	return (-_camera.global_transform.basis.z).normalized()


## Distance along the aim ray to `target`'s bounds, or INF when not aimed at /
## out of reach / on the bike. Targets expose `aim_test(origin, dir, assist,
## max_dist)` using the math bounds in Aim.
func aim_distance_to(target: Node) -> float:
	if _on_bike or not is_inside_tree() or target == null or not is_instance_valid(target):
		return INF
	if not target.has_method("aim_test"):
		return INF
	return float(target.call("aim_test", aim_origin(), aim_direction(), aim_assist, aim_range))


## Contextual Interact action right now, or {} when there is none.
## On the bike it is only Dismount. On foot the aimed target within reach wins:
## Mount, an interactable node in group "interactables" (loot, berries, clean
## garage bike, shelter rest), or water (Fill Bottle / Drink). Specific targets
## outrank the shelter Rest fallback when both are aimed at.
func current_interaction() -> Dictionary:
	if _on_bike:
		if _bike.can_dismount():
			return {"id": "dismount", "label": "Dismount", "distance": 0.0}
		return {}
	var best := {}
	if _bike.is_parked():
		var bike_hit := _bike_aim_distance()
		if bike_hit <= aim_range:
			best = {"id": "mount", "label": "Mount", "distance": bike_hit}
	var rest_best := {}
	if is_inside_tree():
		for node in get_tree().get_nodes_in_group("interactables"):
			if not node.has_method("interaction_offer"):
				continue
			var offer: Dictionary = node.interaction_offer(self)
			if offer.is_empty():
				continue
			var offer_dist := float(offer.get("distance", INF))
			if str(offer.get("id", "")) == "rest":
				if rest_best.is_empty() or offer_dist < float(rest_best["distance"]):
					rest_best = offer
			elif best.is_empty() or offer_dist < float(best["distance"]):
				best = offer
	if inventory.count_of("empty_bottle") > 0 or inventory.count_of("water_bottle") > 0:
		var water_d := water_aim_distance()
		if water_d <= water_reach:
			var water_offer := _water_interaction(water_d)
			if not water_offer.is_empty() and (best.is_empty() or water_d < float(best["distance"])):
				best = water_offer
	if best.is_empty():
		best = rest_best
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


## Distance along the aim ray to stream/pond water at or below its surface,
## or INF when not aiming at water within `water_reach`. Sampled in small steps
## against the terrain generator's water field (no water physics bodies).
func water_aim_distance() -> float:
	if _terrain == null or not is_instance_valid(_terrain) or _on_bike:
		return INF
	var origin := aim_origin()
	var dir := aim_direction()
	var step := 0.1
	var t := 0.0
	while t <= water_reach + 0.0001:
		var p := origin + dir * t
		if _terrain.water_depth_at(p.x, p.z) > 0.03:
			var level := _terrain.stream_water_level_at(p.x, p.z)
			if p.y <= level + 0.02:
				return t
		t += step
	return INF


## True when the player aims at water and carries an empty bottle to fill.
func can_fill_bottle() -> bool:
	return inventory.count_of("empty_bottle") > 0 and water_aim_distance() <= water_reach


## Fills one Empty Bottle at a stream: Empty Bottle -> Water Bottle.
func fill_bottle() -> bool:
	if not can_fill_bottle():
		return false
	if not inventory.remove("empty_bottle", 1):
		return false
	inventory.add("water_bottle", 1)
	AudioManager.sfx("bottle_fill", -4.0)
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
	AudioManager.sfx("drink" if action == "Drink" else "eat", -4.0)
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
	_tick_footsteps(delta)


## Plays a surface-appropriate footstep every FOOTSTEP_STRIDE metres walked;
## wading in stream water splashes instead.
func _tick_footsteps(delta: float) -> void:
	var planar := Vector2(velocity.x, velocity.z).length()
	if planar < 0.6 or not is_on_floor():
		_step_accum = minf(_step_accum, FOOTSTEP_STRIDE * 0.5)
		return
	_step_accum += planar * delta
	if _step_accum < FOOTSTEP_STRIDE:
		return
	_step_accum = 0.0
	var surface := "grass"
	if _terrain != null and is_instance_valid(_terrain):
		surface = _terrain.surface_at(global_position.x, global_position.z)
	AudioManager.footstep(surface, water_depth_here() > 0.08)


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


## Distance along the aim ray to the parked bike's body box, or INF.
func _bike_aim_distance() -> float:
	var box := AABB(Vector3(-0.35, 0.0, -0.95), Vector3(0.7, 1.45, 1.9)).grow(aim_assist)
	return Aim.ray_aabb_local(_bike, aim_origin(), aim_direction(), box, aim_range)


func _mount() -> void:
	if not _bike.mount():
		return
	_on_bike = true
	velocity = Vector3.ZERO
	_step_accum = 0.0
	_look_finger = -1
	_shape.set_deferred("disabled", true)
	_camera.current = false
	AudioManager.sfx("mount", -3.0)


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
	_step_accum = 0.0
	_shape.set_deferred("disabled", false)
	_bike.park()
	_camera.current = true
	AudioManager.sfx("dismount", -3.0)
