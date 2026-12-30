class_name BerryBush
extends Node3D
## Wild berry bush: a CC0 Quaternius bush with red berry clusters that can be
## picked once per session for Berries. Picked state lives in the shared POI
## state dictionary so it survives chunk streaming.

const BUSH_DIR := "res://assets/cc0/quaternius_nature/"
const BUSH_TEX := "res://assets/cc0/quaternius_nature/tex/bush_leaves.png"
const BUSH_NAMES: Array[String] = ["Bush", "Bush_Large", "Bush_Small"]
## Berries given per pick.
const BERRY_YIELD := 3

## Shared POI descriptor / state, set by WorldPOIs before add_child.
var poi_id: String = ""
var state: Dictionary = {}
var bush_scale: float = 1.0
var bush_variant: int = 0

static var _mesh_cache: Dictionary = {}
static var _leaf_material: StandardMaterial3D
static var _berry_mesh: SphereMesh
static var _berry_material: StandardMaterial3D

var _berries: MultiMeshInstance3D
var _aim_box: AABB = AABB()


func _enter_tree() -> void:
	add_to_group("interactables")
	add_to_group("poi_berries")


func _ready() -> void:
	var visual := Node3D.new()
	visual.name = "Visual"
	visual.scale = Vector3.ONE * maxf(bush_scale, 0.2)
	add_child(visual)

	var bush := MeshInstance3D.new()
	bush.name = "Bush"
	bush.mesh = _bush_mesh(bush_variant)
	bush.material_override = _get_leaf_material()
	visual.add_child(bush)

	_berries = _build_berry_cluster()
	_berries.visible = not bool(state.get("picked", false))
	visual.add_child(_berries)

	# Aim bounds: the scaled bush mesh merged with the berry cluster span.
	var s := maxf(bush_scale, 0.2)
	var leaf_box := _bush_mesh(bush_variant).get_aabb()
	var berry_box := AABB(Vector3(-0.42, 0.2, -0.42), Vector3(0.84, 0.62, 0.84))
	var local_box := leaf_box.merge(berry_box)
	_aim_box = AABB(local_box.position * s, local_box.size * s)


func is_picked() -> bool:
	return bool(state.get("picked", false))


## Offers "Pick Berries" when unpicked, on foot and aimed at in reach.
func interaction_offer(player: Node) -> Dictionary:
	if is_picked():
		return {}
	var p := player as Player
	if p == null or p.is_on_bike():
		return {}
	var hit := p.aim_distance_to(self)
	if hit > p.aim_range:
		return {}
	return {"id": "pick_berries", "label": "Pick Berries", "distance": hit, "node": self}


## Distance along the aim ray to the bush bounds (plus assist).
func aim_test(origin: Vector3, dir: Vector3, assist: float, max_dist: float) -> float:
	return Aim.ray_aabb_local(self, origin, dir, _aim_box.grow(assist), max_dist)


## Picks the bush: adds Berries to the player's bag and persists the state.
func interact(id: String, player: Node) -> bool:
	if id != "pick_berries" or is_picked():
		return false
	var player_script := player as Player
	if player_script == null or player_script.is_on_bike():
		return false
	if not player_script.add_item("berries", BERRY_YIELD):
		return false
	state["picked"] = true
	if _berries != null:
		_berries.visible = false
	return true


static func _get_leaf_material() -> StandardMaterial3D:
	if _leaf_material == null:
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = load(BUSH_TEX) as Texture2D
		mat.albedo_color = Color(0.84, 0.92, 0.80)
		mat.roughness = 0.90
		mat.metallic_specular = 0.25
		mat.vertex_color_use_as_albedo = true
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		mat.alpha_scissor_threshold = 0.45
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.backlight_enabled = true
		mat.backlight = Color(0.09, 0.14, 0.05)
		_leaf_material = mat
	return _leaf_material


static func _bush_mesh(variant: int) -> Mesh:
	var idx := clampi(variant, 0, BUSH_NAMES.size() - 1)
	if _mesh_cache.has(idx):
		return _mesh_cache[idx]
	var path := BUSH_DIR + BUSH_NAMES[idx] + ".fbx"
	var packed := load(path) as PackedScene
	assert(packed != null, "BerryBush: cannot load %s." % path)
	var inst := packed.instantiate()
	var mi := _first_mesh(inst)
	var mesh: Mesh = mi.mesh
	inst.free()
	_mesh_cache[idx] = mesh
	return mesh


static func _first_mesh(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return node as MeshInstance3D
	for child in node.get_children():
		var found := _first_mesh(child)
		if found != null:
			return found
	return null


static func _get_berry_mesh() -> SphereMesh:
	if _berry_mesh == null:
		var m := SphereMesh.new()
		m.radius = 0.045
		m.height = 0.09
		m.radial_segments = 6
		m.rings = 4
		_berry_mesh = m
	return _berry_mesh


static func _get_berry_material() -> StandardMaterial3D:
	if _berry_material == null:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.72, 0.04, 0.09)
		mat.roughness = 0.45
		_berry_material = mat
	return _berry_material


func _build_berry_cluster() -> MultiMeshInstance3D:
	var count := 14
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _get_berry_mesh()
	mm.instance_count = count
	for i in count:
		var t := (float(i) + 0.5) / float(count)
		var ang := float(i) * 2.399963
		var step := fposmod(t * 3.0, 1.0)
		var y := lerpf(0.30, 0.72, step)
		var r := 0.26 + 0.10 * fposmod(t * 5.0, 1.0)
		var s := 0.75 + 0.55 * fposmod(t * 7.0, 1.0)
		var pos := Vector3(cos(ang) * r, y, sin(ang) * r)
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * s), pos))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Berries"
	mmi.multimesh = mm
	mmi.material_override = _get_berry_material()
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mmi
