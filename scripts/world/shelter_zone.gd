class_name ShelterZone
extends Node3D
## Shelter volume at a garage or shack. In group "shelter_zones" so the
## player's survival drain drops inside it, and in "interactables" so that on
## foot at night aiming into the shelter volume offers "Rest until Sunrise"
## (jumps the day/night cycle to sunrise and refills stamina).

## Horizontal radius of the sheltered area, in metres.
@export var radius: float = 3.8
## Vertical half-height of the sheltered area, in metres.
@export var vertical_range: float = 4.5


func _enter_tree() -> void:
	add_to_group("shelter_zones")
	add_to_group("interactables")


## True when `point` (world space) is inside this shelter volume.
func contains_point(point: Vector3) -> bool:
	var d := point - global_position
	return Vector2(d.x, d.z).length() <= radius and absf(d.y) <= vertical_range


## Offers "Rest until Sunrise" while on foot at night aiming into the volume.
func interaction_offer(player: Node) -> Dictionary:
	if player == null or not is_inside_tree():
		return {}
	var p := player as Player
	if p == null or p.is_on_bike():
		return {}
	var cycle := _cycle()
	if cycle == null or not cycle.is_night():
		return {}
	var hit := p.aim_distance_to(self)
	if hit > p.aim_range:
		return {}
	return {"id": "rest", "label": "Rest until Sunrise", "distance": hit, "node": self}


## Distance along the aim ray to the shelter cylinder (plus assist). Origin
## inside the volume counts as a hit (0); walls do not occlude the aim.
func aim_test(origin: Vector3, dir: Vector3, assist: float, max_dist: float) -> float:
	return Aim.ray_cylinder(origin, dir, global_position, radius + assist,
		vertical_range + assist, max_dist)


## Runs the rest action: skips the cycle to sunrise and refills stamina.
func interact(id: String, player: Node) -> bool:
	if id != "rest":
		return false
	var p := player as Player
	if p == null or p.is_on_bike():
		return false
	var cycle := _cycle()
	if cycle == null or not cycle.is_night():
		return false
	if p.aim_distance_to(self) > p.aim_range:
		return false
	cycle.skip_to_sunrise()
	p.survival.refill_stamina()
	AudioManager.sfx("rest", -2.0)
	return true


func _cycle() -> DayNightCycle:
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group("day_night_cycle") as DayNightCycle
