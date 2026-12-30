class_name ItemPickup
extends Node3D
## One visible loot item sitting inside a garage or shack. Aim the crosshair
## at it on foot and press Interact to pick it up by hand: the item moves into
## the player's bag, a HUD toast confirms the pickup, and the shared POI state
## remembers that it was taken so it never returns after a chunk reload.

signal picked(item_id: String, count: int)

## Set by the owning structure before add_child.
var item_id: String = ""
var count: int = 1
var pickup_key: String = ""
var state: Dictionary = {}

static var _materials: Dictionary = {}
static var _meshes: Dictionary = {}
var _aim_box: AABB = AABB()


func _enter_tree() -> void:
	add_to_group("interactables")
	add_to_group("item_pickups")


func _ready() -> void:
	assert(ItemDB.has_item(item_id), "ItemPickup: unknown item id %s." % item_id)
	assert(count > 0, "ItemPickup: count must be positive.")
	if pickup_key.is_empty():
		pickup_key = item_id
	_build_visual()
	_aim_box = _local_visual_box()


## True once this item has been picked up (state persists across chunk reloads).
func is_picked() -> bool:
	var picked_items: Dictionary = state.get("picked_items", {})
	return bool(picked_items.get(pickup_key, false))


## Prompt shown when the player is on foot and aiming at the item in reach.
func interaction_offer(player: Node) -> Dictionary:
	if is_picked():
		return {}
	var p := player as Player
	if p == null or p.is_on_bike():
		return {}
	var hit := p.aim_distance_to(self)
	if hit > p.aim_range:
		return {}
	return {"id": "pickup", "label": "Pick Up %s" % ItemDB.name_of(item_id),
		"distance": hit, "node": self}


## Distance along the aim ray to this item's visual bounds (plus assist).
func aim_test(origin: Vector3, dir: Vector3, assist: float, max_dist: float) -> float:
	return Aim.ray_aabb_local(self, origin, dir, _aim_box.grow(assist), max_dist)


## Picks up this item into the player's bag and marks it gone in shared state.
func interact(id: String, player: Node) -> bool:
	if id != "pickup" or is_picked():
		return false
	var p := player as Player
	if p == null or p.is_on_bike():
		return false
	if not p.add_item(item_id, count):
		return false
	if not state.has("picked_items"):
		state["picked_items"] = {}
	(state["picked_items"] as Dictionary)[pickup_key] = true
	remove_from_group("interactables")
	picked.emit(item_id, count)
	visible = false
	queue_free()
	return true


## Local-space AABB enclosing every mesh under the Visual child.
func _local_visual_box() -> AABB:
	var visual := get_node_or_null("Visual") as Node3D
	if visual == null:
		return AABB(Vector3(-0.15, 0.0, -0.15), Vector3(0.3, 0.3, 0.3))
	var box := AABB()
	var has_box := false
	var stack: Array[Node] = [visual]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			var mi := n as MeshInstance3D
			var local_xf := visual.transform * mi.transform
			var mesh_box: AABB = local_xf * mi.get_aabb()
			if not has_box:
				box = mesh_box
				has_box = true
			else:
				box = box.merge(mesh_box)
	return box if has_box else AABB(Vector3(-0.15, 0.0, -0.15), Vector3(0.3, 0.3, 0.3))


# ---------------------------------------------------------------------------
# Procedural visual (small primitive-mesh props, project-owned geometry)
# ---------------------------------------------------------------------------
func _build_visual() -> void:
	var root := Node3D.new()
	root.name = "Visual"
	add_child(root)
	var def := ItemDB.get_item(item_id)
	var kind := str(def.get("part", "")) if ItemDB.is_part_item(item_id) else item_id
	match kind:
		"canned_food":
			_build_canned_food(root)
		"water_bottle":
			_build_bottle(root, true)
		"empty_bottle":
			_build_bottle(root, false)
		"berries":
			_build_berries(root)
		"scrap":
			_build_scrap(root)
		"wheel":
			_build_wheel(root)
		"chain":
			_build_chain(root)
		"brakes":
			_build_brakes(root)
		"fork":
			_build_fork(root)
		_:
			_build_fallback(root)


func _build_canned_food(root: Node3D) -> void:
	var tin := _mat(Color(0.72, 0.74, 0.77), 0.75, 0.35)
	var label := _mat(Color(0.78, 0.27, 0.15), 0.05, 0.6)
	var lid := _mat(Color(0.46, 0.48, 0.51), 0.8, 0.35)
	_add(root, _cyl(0.058, 0.115), tin, Vector3(0.0, 0.0575, 0.0))
	_add(root, _cyl(0.061, 0.05), label, Vector3(0.0, 0.062, 0.0))
	_add(root, _cyl(0.052, 0.008), lid, Vector3(0.0, 0.118, 0.0))


func _build_bottle(root: Node3D, full: bool) -> void:
	var body_mat := _mat(Color(0.22, 0.55, 0.82), 0.05, 0.25) if full \
		else _mat(Color(0.72, 0.82, 0.88), 0.05, 0.2)
	var cap_mat := _mat(Color(0.92, 0.94, 0.96), 0.1, 0.4)
	var label_mat := _mat(Color(0.94, 0.96, 0.98), 0.0, 0.55)
	_add(root, _cyl(0.045, 0.15), body_mat, Vector3(0.0, 0.075, 0.0))
	if full:
		_add(root, _cyl(0.048, 0.055), label_mat, Vector3(0.0, 0.075, 0.0))
	_add(root, _cyl(0.018, 0.025), body_mat, Vector3(0.0, 0.162, 0.0))
	if full:
		_add(root, _cyl(0.023, 0.026), cap_mat, Vector3(0.0, 0.187, 0.0))
	else:
		_add(root, _torus(0.016, 0.024), body_mat, Vector3(0.0, 0.175, 0.0))


func _build_berries(root: Node3D) -> void:
	var berry := _mat(Color(0.72, 0.04, 0.09), 0.0, 0.42)
	for i in 8:
		var ang := float(i) * 2.399963
		var rr := 0.0 if i == 0 else 0.045 + 0.02 * float(i % 2)
		var y := 0.032 + 0.014 * float(i % 3)
		_add(root, _sphere(0.032), berry,
			Vector3(cos(ang) * rr, y, sin(ang) * rr))


func _build_scrap(root: Node3D) -> void:
	var rust := _mat(Color(0.42, 0.24, 0.14), 0.35, 0.85)
	var steel := _mat(Color(0.48, 0.5, 0.53), 0.8, 0.45)
	var dark := _mat(Color(0.22, 0.23, 0.25), 0.6, 0.55)
	_add(root, _box(Vector3(0.16, 0.022, 0.09)), rust, Vector3(0.0, 0.012, 0.0),
		Vector3(0.0, 20.0, 0.0))
	_add(root, _box(Vector3(0.12, 0.02, 0.07)), steel, Vector3(0.03, 0.033, 0.02),
		Vector3(0.0, -35.0, 6.0))
	_add(root, _box(Vector3(0.06, 0.06, 0.06)), dark, Vector3(-0.04, 0.04, -0.02),
		Vector3(12.0, 10.0, 0.0))


func _build_wheel(root: Node3D) -> void:
	var tyre := _mat(Color(0.075, 0.078, 0.085), 0.0, 0.9)
	var rim := _mat(Color(0.46, 0.48, 0.51), 0.8, 0.35)
	_add(root, _torus(0.105, 0.16), tyre, Vector3(0.0, 0.16, 0.0), Vector3(90.0, 0.0, 0.0))
	_add(root, _torus(0.09, 0.108), rim, Vector3(0.0, 0.16, 0.0), Vector3(90.0, 0.0, 0.0))
	_add(root, _cyl(0.028, 0.06), rim, Vector3(0.0, 0.16, 0.0), Vector3(90.0, 0.0, 0.0))
	_add(root, _box(Vector3(0.20, 0.008, 0.008)), rim, Vector3(0.0, 0.16, 0.0))
	_add(root, _box(Vector3(0.008, 0.20, 0.008)), rim, Vector3(0.0, 0.16, 0.0))
	_add(root, _box(Vector3(0.14, 0.008, 0.008)), rim, Vector3(0.0, 0.16, 0.0), Vector3(0.0, 0.0, 45.0))
	_add(root, _box(Vector3(0.14, 0.008, 0.008)), rim, Vector3(0.0, 0.16, 0.0), Vector3(0.0, 0.0, -45.0))


func _build_chain(root: Node3D) -> void:
	var steel := _mat(Color(0.42, 0.44, 0.47), 0.85, 0.35)
	for i in 5:
		var rot := Vector3(0.0, 90.0 if i % 2 == 0 else 0.0, 0.0)
		_add(root, _torus(0.018, 0.032), steel,
			Vector3(-0.10 + float(i) * 0.05, 0.016, 0.0), rot)


func _build_brakes(root: Node3D) -> void:
	var rotor := _mat(Color(0.68, 0.70, 0.73), 0.9, 0.28)
	var caliper := _mat(Color(0.18, 0.18, 0.2), 0.4, 0.6)
	var hub := _mat(Color(0.36, 0.37, 0.4), 0.75, 0.4)
	_add(root, _cyl(0.095, 0.012), rotor, Vector3(0.0, 0.007, 0.0))
	_add(root, _cyl(0.03, 0.02), hub, Vector3(0.0, 0.011, 0.0))
	_add(root, _box(Vector3(0.06, 0.045, 0.05)), caliper, Vector3(0.085, 0.024, 0.0))


func _build_fork(root: Node3D) -> void:
	var steel := _mat(Color(0.6, 0.62, 0.65), 0.85, 0.3)
	var dark := _mat(Color(0.16, 0.16, 0.18), 0.5, 0.5)
	var side := Vector3(0.0, 0.0, 90.0)
	_add(root, _cyl(0.018, 0.42), steel, Vector3(0.0, 0.036, -0.045), side)
	_add(root, _cyl(0.018, 0.42), steel, Vector3(0.0, 0.036, 0.045), side)
	_add(root, _box(Vector3(0.05, 0.04, 0.15)), dark, Vector3(-0.21, 0.036, 0.0))
	_add(root, _cyl(0.014, 0.12), steel, Vector3(-0.27, 0.036, 0.0), side)


func _build_fallback(root: Node3D) -> void:
	var mat := _mat(Color(0.6, 0.6, 0.62), 0.2, 0.6)
	_add(root, _box(Vector3(0.12, 0.08, 0.1)), mat, Vector3(0.0, 0.04, 0.0))


func _add(root: Node3D, mesh: Mesh, mat: Material, pos: Vector3,
		rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	root.add_child(mi)
	return mi


static func _mat(color: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var key := "%s|%.2f|%.2f" % [color.to_html(), metallic, roughness]
	if not _materials.has(key):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		mat.metallic = metallic
		mat.roughness = roughness
		_materials[key] = mat
	return _materials[key] as StandardMaterial3D


static func _box(size: Vector3) -> BoxMesh:
	var key := "box|%.4f|%.4f|%.4f" % [size.x, size.y, size.z]
	if not _meshes.has(key):
		var mesh := BoxMesh.new()
		mesh.size = size
		_meshes[key] = mesh
	return _meshes[key] as BoxMesh


static func _cyl(radius: float, height: float) -> CylinderMesh:
	var key := "cyl|%.4f|%.4f" % [radius, height]
	if not _meshes.has(key):
		var mesh := CylinderMesh.new()
		mesh.top_radius = radius
		mesh.bottom_radius = radius
		mesh.height = height
		mesh.radial_segments = 12
		mesh.rings = 1
		_meshes[key] = mesh
	return _meshes[key] as CylinderMesh


static func _sphere(radius: float) -> SphereMesh:
	var key := "sphere|%.4f" % radius
	if not _meshes.has(key):
		var mesh := SphereMesh.new()
		mesh.radius = radius
		mesh.height = radius * 2.0
		mesh.radial_segments = 10
		mesh.rings = 5
		_meshes[key] = mesh
	return _meshes[key] as SphereMesh


static func _torus(inner_radius: float, outer_radius: float) -> TorusMesh:
	var key := "torus|%.4f|%.4f" % [inner_radius, outer_radius]
	if not _meshes.has(key):
		var mesh := TorusMesh.new()
		mesh.inner_radius = inner_radius
		mesh.outer_radius = outer_radius
		mesh.rings = 16
		mesh.ring_segments = 8
		_meshes[key] = mesh
	return _meshes[key] as TorusMesh
