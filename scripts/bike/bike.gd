class_name Bike
extends RigidBody3D
## Single RigidBody3D bicycle: sphere-cast/raycast suspension, 7-speed
## drivetrain with stroke pulses, lean-first carving, PD lean, combined-slip
## Coulomb tire forces. All physics runs in _integrate_forces().

signal hard_impact(impact_speed: float)
signal gear_changed(new_gear: int)
signal surface_changed(type: String)
## Emitted whenever a damageable part's condition changes (wear, impact or repair).
signal condition_changed(part: String, condition: float)

@export_group("Geometry & Casting")
@export var wheel_radius: float = 0.36
@export var rest_length: float = 0.26
@export var wheelbase: float = 1.15
@export var ground_collision_mask: int = 1
@export var min_ground_normal_y: float = 0.25
@export var ray_extra_length: float = 0.25
@export var use_sphere_cast: bool = true
@export var cast_sphere_radius: float = 0.14

@export_group("Mass & Suspension")
@export var bike_mass: float = 85.0
@export var custom_com_local: Vector3 = Vector3(0.0, 0.55, 0.05)
@export var front_spring_stiffness: float = 6500.0
@export var rear_spring_stiffness: float = 7200.0
@export var front_damper: float = 500.0
@export var rear_damper: float = 600.0
@export var max_bump_force: float = 6000.0
@export var normal_up_blend: float = 0.2
@export var tire_force_height_blend: float = 0.35
@export var ground_gravity: float = 9.8

@export_group("Steering & Lean")
@export var max_steer_low_speed_deg: float = 36.0
@export var steer_input_rate: float = 6.5
@export_range(0.0, 0.3, 0.01) var steer_deadzone: float = 0.06
@export_range(1.0, 3.0, 0.05) var steer_expo: float = 1.8
@export var counter_steer_enabled: bool = true
## Braking fades the steering carve by this fraction so braking in a turn
## scrubs speed gently instead of cranking the bike tighter into the corner.
## Kept moderate (0.35) so the front brake still steers through a corner
## instead of standing the bike up and plowing straight.
@export_range(0.0, 1.0, 0.01) var brake_turn_damp: float = 0.35
## Braking fades the visual lean only this much: the bike stays leaned through
## the corner instead of standing straight up under the brakes.
@export_range(0.0, 1.0, 0.01) var brake_lean_fade: float = 0.18
@export var max_lean_deg: float = 35.0
## Tire grip at which the full `max_lean_deg` cornering lean is allowed. Below
## this grip (e.g. mud) the cornering lean and steering geometry scale down so
## the bike turns a little wider instead of asking for more sideways grip than
## the surface can give (which caused high-speed slides and speed scrub).
@export var grip_lean_ref: float = 0.90
## Lowest fraction of `max_lean_deg` left on a very slippery surface.
@export var min_grip_lean_scale: float = 0.45
## Lean-in/out rate (1/s); 2.0 reaches ~95 % of full lean in ~1.5 s.
@export var lean_response: float = 2.0
@export var lean_stiffness: float = 3500.0
@export var lean_damping: float = 400.0
@export var max_lean_torque: float = 2500.0

@export_group("Tires & Brakes")
@export var front_mu_lat: float = 1.35
@export var rear_mu_lat: float = 1.15
@export var mu_long: float = 1.35
@export var tire_pressure_factor: float = 1.0
@export var grip_response: float = 0.7
@export var max_brake_force: float = 500.0
@export var front_brake_bias: float = 0.6
## Fraction of lateral tire grip kept even under full brake lock. Prevents the
## rear tire from losing all side grip and snapping sideways while braking in
## a corner (0 = pure friction circle, 1 = braking never reduces side grip).
@export_range(0.0, 1.0, 0.01) var brake_lateral_grip_floor: float = 0.72
@export var rolling_resistance_n: float = 14.0
@export var aero_drag: float = 0.22
@export var max_reverse_speed: float = 2.0

@export_group("Drivetrain")
## Top speed (m/s) each gear can pull to, G1..G7.
@export var gear_max_speeds: PackedFloat32Array = PackedFloat32Array([3.6, 5.2, 7.0, 8.8, 10.8, 13.0, 15.5])
## Pedal force (N) each gear puts on the rear wheel, G1..G7. Low gears are
## torquey climbers; high gears trade force for a much higher speed cap.
@export var gear_drive_forces: PackedFloat32Array = PackedFloat32Array([560.0, 430.0, 340.0, 270.0, 235.0, 210.0, 190.0])
## Wheel turns per crank turn for G1..G7 (source of truth, synced to the rig).
## Low gears spin the cranks fast at low speed; high gears are tall and slow.
@export var gear_ratios: PackedFloat32Array = PackedFloat32Array([0.65, 0.95, 1.35, 1.85, 2.5, 3.25, 4.2])
@export var default_gear_index: int = 3
@export var max_forward_speed: float = 15.5
@export_range(0.0, 0.5, 0.01) var pedal_pulse_amp: float = 0.24

@export_group("Air & Landing")
## How quickly the steering centres while both wheels are off the ground (1/s).
@export var air_steer_rate: float = 14.0
## How strongly yaw spin is damped while airborne (1/s); holding turn over a
## jump no longer rotates the bike in the air.
@export var air_yaw_damping: float = 4.0
## Fraction of sideways velocity removed the instant the bike touches down.
@export_range(0.0, 1.0, 0.01) var landing_slide_cancel: float = 0.80
## Seconds of extra landing grip after touchdown while holding a turn.
@export var landing_assist_time: float = 0.35
## Per-second scrub of remaining sideways velocity during landing assist (1/s).
@export var landing_slide_response: float = 12.0
## Per-second damping of yaw spin during landing assist (1/s).
@export var landing_yaw_response: float = 9.0

@export_group("Impact & Surface")
@export var hard_impact_delta_v: float = 4.5
@export var hard_impact_cooldown: float = 0.40
@export var bad_landing_roll_deg: float = 52.0
@export var bad_landing_pitch_deg: float = 55.0

@export_group("Reset")
@export var fall_limit_y: float = -8.0

@export_group("Rider")
@export var max_look_pitch: float = 0.95
@export var dismount_max_speed: float = 1.5

@export_group("Chase Camera")
## Start each ride in the third-person chase view (toggle with C / CAM).
@export var chase_camera_default: bool = true
## Distance the chase camera trails behind the bike's look point, in metres.
@export var chase_distance: float = 3.8
## Height of the chase camera above the bike's origin, in metres.
@export var chase_height: float = 1.75
## Height of the point the chase camera looks at above the bike, in metres.
@export var chase_look_height: float = 0.95
## Chase camera position smoothing rate (1/s); lower trails farther behind.
@export var chase_position_response: float = 5.0
## Chase camera look-point smoothing rate (1/s).
@export var chase_look_response: float = 8.0
## Gap kept to terrain when the camera-to-bike ray hits a hill, in metres.
@export var chase_collision_margin: float = 0.28

@export_group("Water")
@export_range(0.05, 1.0, 0.01) var water_top_speed_factor: float = 0.38
@export_range(0.05, 1.0, 0.01) var water_force_factor: float = 0.6
@export var water_slow_depth: float = 0.55
@export var water_drag: float = 1.6

@export_group("Surface Feel")
## Tire grip multiplier on an asphalt street (fast, grippy).
@export var road_grip: float = 1.05
## Rolling-resistance multiplier on a street.
@export var road_rolling_factor: float = 0.4
## Tire grip multiplier in mud (slippery).
@export var mud_grip: float = 0.74
## Rolling-resistance multiplier in mud (draggy).
@export var mud_rolling_factor: float = 2.2
## Extra speed-proportional drag in mud (1/s); 0.6 drained over half the speed
## per second at high speed, so mud now only drags gently.
@export var mud_drag: float = 0.08

@export_group("Damage")
## Condition (0..1) lost per metre ridden by each wheel.
@export var wheel_wear_per_m: float = 0.00005
## Condition lost per metre ridden by the fork/frame.
@export var fork_wear_per_m: float = 0.00004
## Condition lost per metre pedalled by the chain.
@export var chain_wear_per_m: float = 0.00010
## Condition lost per metre braked at full brake input.
@export var brake_wear_per_m: float = 0.00030
## Wheel/fork wear multipliers on a road and in mud (other ground = 1.0).
@export var road_wear_factor: float = 0.6
@export var mud_wear_factor: float = 1.6
## Condition lost by each wheel on a hard impact; the fork takes 75% of it.
@export var impact_base_damage: float = 0.06
## Extra condition lost per m/s above `hard_impact_delta_v`.
@export var impact_damage_per_mps: float = 0.035
## A part at or below this condition stops working (its factor is 0).
@export_range(0.0, 0.5, 0.01) var part_stop_condition: float = 0.10

@onready var visual_pivot: Node3D = $VisualPivot
@onready var _rig: BikeRig = $VisualPivot/Rig
@onready var _rider_camera: Camera3D = $VisualPivot/RiderCamera
@onready var _chase_camera: Camera3D = $ChaseCamera

var engine_force: float = 0.0
var brake: float = 0.0
var pedal_blocked: bool = false
## Per-part condition 0..1 keyed by ItemDB.BIKE_PARTS (1.0 = like new).
var parts: Dictionary = {}
## Active bike model / handling preset id (see BikeVariants).
var variant_id: String = BikeVariants.DEFAULT
var wheel_front_factor: float = 1.0
var wheel_rear_factor: float = 1.0
var chain_force_factor: float = 1.0
var brake_factor: float = 1.0
var frame_speed_factor: float = 1.0
var stamina_factor: float = 1.0
var condition_factor: float = 1.0

var front_grounded: bool = false
var rear_grounded: bool = false
var surface_type: String = "ground"
var surface_grip: float = 1.0
var surface_roll_factor: float = 1.0
var surface_mud_drag: float = 0.0
var lean_angle_rad: float = 0.0
var pitch_angle_rad: float = 0.0

var _front_mount: Node3D
var _rear_mount: Node3D
var _ray_query: PhysicsRayQueryParameters3D
var _sphere_shape: SphereShape3D
var _shape_query: PhysicsShapeQueryParameters3D
var _terrain: TerrainGenerator = null
## Terrain surface lookups cached per 1 m cell so both wheels share one query.
var _surface_cache: Dictionary = {}

var steering: float = 0.0
var _steering: float = 0.0
var _steer_angle_rad: float = 0.0
var _target_lean_rad: float = 0.0
var _lean: float = 0.0
var _cam_lean: float = 0.0
var _spawn_transform: Transform3D
var _ridden: bool = false
var _view_pitch: float = 0.0
var _view_yaw: float = 0.0
var _base_pitch: float = 0.0
var _needs_spawn_snap: bool = true

var _gear_index: int = 3
var _front_ext: float = 0.26
var _rear_ext: float = 0.26
var _front_comp: float = 0.0
var _rear_comp: float = 0.0
var _front_sag_ref: float = 0.06
var _rear_sag_ref: float = 0.06
var _applied_throttle: float = 0.0
var _applied_brake: float = 0.0

var _use_external_inputs: bool = false
var _ext_steer: float = 0.0
var _ext_throttle: float = 0.0
var _ext_brake_front: float = 0.0
var _ext_brake_rear: float = 0.0
var _front_brake_applied: float = 0.0
var _rear_brake_applied: float = 0.0

var _chase_view: bool = false
var _chase_pos: Vector3 = Vector3.ZERO
var _chase_look: Vector3 = Vector3.ZERO
var _chase_initialized: bool = false
var _chase_needs_snap: bool = true

var _crank_angle_rad: float = 0.0
var _front_comp_vel: float = 0.0
var _rear_lat_slip: float = 0.0
var _pedal_pulse_value: float = 1.0
var _rear_drive_force: float = 0.0
var _counter_steer_timer: float = 0.0
var _counter_steer_sign: float = 0.0
var _prev_curved_input: float = 0.0
## Speed at brake onset; steering geometry holds this while braking so slowing
## down does not make the low-speed steer cap grow and snap the bike around.
var _brake_speed_hold: float = 0.0

var _any_grounded_prev: bool = false
var _air_time: float = 0.0
var _landing_assist_timer: float = 0.0
var _impact_cd_timer: float = 0.0
var _surface_initialized: bool = false
var _pending_reset: bool = false
var _pending_reset_transform: Transform3D = Transform3D.IDENTITY

const TAU: float = 6.28318530718
const COUNTER_STEER_DEG: float = 2.5
const COUNTER_STEER_TIME: float = 0.10
const LEAN_BLEND_LOW_SPEED: float = 1.0
const LEAN_BLEND_HIGH_SPEED: float = 3.0


func _ready() -> void:
	add_to_group("bike")
	mass = bike_mass
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = custom_com_local
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.0
	can_sleep = false
	contact_monitor = true
	max_contacts_reported = 4

	_spawn_transform = global_transform
	_front_ext = rest_length
	_rear_ext = rest_length

	_front_mount = get_node_or_null("FrontWheelMount") as Node3D
	_rear_mount = get_node_or_null("RearWheelMount") as Node3D
	if _front_mount and _rear_mount:
		var dz := absf(_rear_mount.position.z - _front_mount.position.z)
		if dz > 0.2:
			wheelbase = dz
		_front_sag_ref = rest_length + wheel_radius - _front_mount.position.y
		_rear_sag_ref = rest_length + wheel_radius - _rear_mount.position.y

	_ray_query = PhysicsRayQueryParameters3D.new()
	_ray_query.exclude = [get_rid()]
	_ray_query.collision_mask = ground_collision_mask
	_ray_query.hit_from_inside = false
	_ray_query.hit_back_faces = false

	_sphere_shape = SphereShape3D.new()
	_sphere_shape.radius = cast_sphere_radius
	_shape_query = PhysicsShapeQueryParameters3D.new()
	_shape_query.shape = _sphere_shape
	_shape_query.exclude = [get_rid()]
	_shape_query.collision_mask = ground_collision_mask

	_terrain = get_tree().get_first_node_in_group("terrain_generator") as TerrainGenerator
	_gear_index = clampi(default_gear_index, 0, gear_max_speeds.size() - 1)
	if _rig != null:
		_rig.gear_ratios = gear_ratios
		_apply_model_geometry()
	_base_pitch = _rider_camera.rotation.x
	_chase_camera.top_level = true
	reset_parts()
	hard_impact.connect(_on_hard_impact)
	park()


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------
func set_inputs(steer: float, throttle: float, brake_input: float) -> void:
	_use_external_inputs = true
	_ext_steer = clampf(steer, -1.0, 1.0)
	_ext_throttle = clampf(throttle, -1.0, 1.0)
	var single_brake := clampf(brake_input, 0.0, 1.0)
	_ext_brake_front = single_brake * front_brake_bias
	_ext_brake_rear = single_brake * (1.0 - front_brake_bias)


## Explicit independent front/rear brake channels (0..1 each). Keeps the
## generic set_inputs() split 60/40 for the touch/keyboard single brake.
func set_inputs_split(steer: float, throttle: float, front_brake: float, rear_brake: float) -> void:
	_use_external_inputs = true
	_ext_steer = clampf(steer, -1.0, 1.0)
	_ext_throttle = clampf(throttle, -1.0, 1.0)
	_ext_brake_front = clampf(front_brake, 0.0, 1.0)
	_ext_brake_rear = clampf(rear_brake, 0.0, 1.0)


func clear_external_inputs() -> void:
	_use_external_inputs = false
	_ext_steer = 0.0
	_ext_throttle = 0.0
	_ext_brake_front = 0.0
	_ext_brake_rear = 0.0


func shift_gear(delta: int) -> int:
	var next := clampi(_gear_index + delta, 0, gear_max_speeds.size() - 1)
	if next != _gear_index:
		_gear_index = next
		gear_changed.emit(_gear_index + 1)
	return _gear_index + 1


func current_gear() -> int:
	return _gear_index + 1


## Id of the active bike preset ("mtb" or "gravel").
func get_variant_id() -> String:
	return variant_id


## Swaps to a playable bike preset: applies its handling tuning, swaps the
## visual model, and re-aligns the wheel mounts / tire radius to that model's
## axles. Returns false for an unknown id.
func set_variant(id: String) -> bool:
	if not BikeVariants.has_variant(id):
		return false
	var v: Dictionary = BikeVariants.get_variant(id)
	variant_id = id
	var tuning: Dictionary = v.get("tuning", {})
	for key: String in tuning.keys():
		var value: Variant = tuning[key]
		if value is Array and get(key) is PackedFloat32Array:
			value = PackedFloat32Array(value)
		set(key, value)
	_gear_index = clampi(_gear_index, 0, gear_max_speeds.size() - 1)
	if _rig != null:
		_rig.set_model(str(v.get("model", "")))
		_rig.gear_ratios = gear_ratios
		_apply_model_geometry()
	_surface_cache.clear()
	if is_node_ready() and not _ridden:
		park()
	return true


## Aligns wheel mounts, wheelbase and tire radius with the bound model's rest
## axle positions so whichever bike is shown rests on the ground correctly.
func _apply_model_geometry() -> void:
	if _rig == null or _front_mount == null or _rear_mount == null:
		return
	var axles := _rig.model_axle_points()
	var front: Vector3 = axles["front"]
	var rear: Vector3 = axles["rear"]
	wheel_radius = clampf(0.5 * (absf(front.y) + absf(rear.y)), 0.1, 0.6)
	_front_mount.position = Vector3(0.0, rest_length + wheel_radius - _front_sag_ref, front.z)
	_rear_mount.position = Vector3(0.0, rest_length + wheel_radius - _rear_sag_ref, rear.z)
	var dz := absf(rear.z - front.z)
	if dz > 0.2:
		wheelbase = dz


## Wheel turns per crank turn for a gear index (0..6; -1 = current gear).
func gear_ratio_for(gear_index: int = -1) -> float:
	var i := _gear_index if gear_index < 0 else clampi(gear_index, 0, gear_ratios.size() - 1)
	return maxf(gear_ratios[i], 0.05)


## Crank rpm needed to pedal at `speed` m/s in a gear (0..6; -1 = current).
## Lower gears spin the cranks much faster at the same speed.
func cadence_rpm_for(speed: float, gear_index: int = -1) -> float:
	return absf(speed) / maxf(wheel_radius, 0.05) / gear_ratio_for(gear_index) * 60.0 / TAU


## Lightweight audio inputs (read by AudioManager every frame without building
## the full get_telemetry() dictionary).
func audio_forward_speed() -> float:
	return absf(forward_speed())


func audio_grounded() -> bool:
	return front_grounded or rear_grounded


func audio_cadence_rpm() -> float:
	return maxf(cadence_rpm_for(forward_speed()) * _applied_throttle, 0.0)


func audio_brake() -> float:
	return clampf(maxf(_front_brake_applied, _rear_brake_applied), 0.0, 1.0)


func get_telemetry() -> Dictionary:
	var fwd := -global_transform.basis.z
	var fwd_speed := linear_velocity.dot(fwd)
	var ratio := gear_ratio_for()
	return {
		"variant": variant_id,
		"speed": linear_velocity.length(),
		"forward_speed": fwd_speed,
		"gear": _gear_index + 1,
		"gear_index": _gear_index,
		"gear_max_speed": gear_max_speeds[_gear_index],
		"gear_ratio": ratio,
		"wheel_rpm": fwd_speed / maxf(wheel_radius, 0.05) * 60.0 / TAU,
		"cadence_rpm": cadence_rpm_for(fwd_speed) * _applied_throttle,
		"steer_rad": _steer_angle_rad,
		"steer_input": _applied_steer_input(),
		"lean_rad": lean_angle_rad,
		"lean_deg": rad_to_deg(lean_angle_rad),
		"pitch_deg": rad_to_deg(pitch_angle_rad),
		"front_grounded": front_grounded,
		"rear_grounded": rear_grounded,
		"grounded": front_grounded or rear_grounded,
		"air_time": _air_time,
		"landing_assist": _landing_assist_timer,
		"front_comp": _front_comp,
		"rear_comp": _rear_comp,
		"front_ext": _front_ext,
		"rear_ext": _rear_ext,
		"sag": 0.5 * (_front_comp + _rear_comp),
		"surface": surface_type,
		"surface_grip": surface_grip,
		"surface_roll_factor": surface_roll_factor,
		"surface_mud_drag": surface_mud_drag,
		"water_depth": water_depth(),
		"ridden": _ridden,
		"frozen": freeze,
		"rear_lat_slip": _rear_lat_slip,
		"front_comp_vel": _front_comp_vel,
		"pedal_pulse": _pedal_pulse_value,
		"drive_force": _rear_drive_force,
		"front_brake": _front_brake_applied,
		"rear_brake": _rear_brake_applied,
		"parts": parts.duplicate(),
		"camera": "chase" if _chase_view else "first_person",
	}


## Resets every damageable part to condition 1.0 (like new) and updates factors.
func reset_parts() -> void:
	parts.clear()
	for part in ItemDB.BIKE_PARTS:
		parts[part] = 1.0
	_update_part_factors()


## Condition (0..1) of a damageable part, or 0.0 for an unknown part.
func condition_of(part: String) -> float:
	return float(parts.get(part, 0.0))


## Working factor 0..1 for a part condition: 0 at/below `part_stop_condition`,
## rising linearly to 1.0 at full condition.
func part_factor_for(condition: float) -> float:
	if condition <= part_stop_condition:
		return 0.0
	return clampf((condition - part_stop_condition) / maxf(1.0 - part_stop_condition, 0.001), 0.0, 1.0)


## Sets a part's condition (clamped 0..1), updates the riding factors and emits
## `condition_changed`. Returns true when the value changed.
func set_part_condition(part: String, value: float) -> bool:
	if not parts.has(part):
		return false
	var next := clampf(value, 0.0, 1.0)
	if next == float(parts[part]):
		return false
	parts[part] = next
	_update_part_factors()
	condition_changed.emit(part, next)
	return true


## Removes `amount` condition from a part (wear or crash damage).
func apply_part_damage(part: String, amount: float) -> void:
	if amount <= 0.0 or not parts.has(part):
		return
	set_part_condition(part, float(parts[part]) - amount)


## True when the bag holds a matching part item + Scrap and `part` is not full.
func can_repair(part: String, inventory: Inventory) -> bool:
	if inventory == null or not parts.has(part):
		return false
	if condition_of(part) >= 1.0:
		return false
	var kind := str(ItemDB.PART_ITEM_KIND.get(part, ""))
	if kind.is_empty() or inventory.lowest_part_for_kind(kind).is_empty():
		return false
	return inventory.count_of("scrap") >= ItemDB.SCRAP_COST_PER_REPAIR


## Repairs `part` using the lowest-tier matching part item in `inventory` plus
## 2 Scrap, restoring that tier's fraction of condition (capped at 1.0). The
## items are only consumed when the repair succeeds.
func repair_part(part: String, inventory: Inventory) -> bool:
	if not can_repair(part, inventory):
		return false
	var kind := str(ItemDB.PART_ITEM_KIND[part])
	var pick := inventory.lowest_part_for_kind(kind)
	var item_id := str(pick.get("id", ""))
	var tier := clampi(int(pick.get("tier", 0)), 0, ItemDB.TIER_REPAIR.size() - 1)
	if not inventory.remove("scrap", ItemDB.SCRAP_COST_PER_REPAIR):
		return false
	if not inventory.remove(item_id, 1):
		inventory.add("scrap", ItemDB.SCRAP_COST_PER_REPAIR)
		return false
	var restore := float(ItemDB.TIER_REPAIR[tier])
	set_part_condition(part, condition_of(part) + restore)
	return true


func _update_part_factors() -> void:
	wheel_front_factor = part_factor_for(condition_of("wheel_front"))
	wheel_rear_factor = part_factor_for(condition_of("wheel_rear"))
	chain_force_factor = part_factor_for(condition_of("chain"))
	brake_factor = part_factor_for(condition_of("brakes"))
	frame_speed_factor = part_factor_for(condition_of("fork"))


func _on_hard_impact(impact_speed: float) -> void:
	var excess := maxf(impact_speed - hard_impact_delta_v, 0.0)
	var damage := impact_base_damage + impact_damage_per_mps * excess
	apply_part_damage("wheel_front", damage)
	apply_part_damage("wheel_rear", damage)
	apply_part_damage("fork", damage * 0.75)


func _surface_wear_factor() -> float:
	if surface_type == "road":
		return road_wear_factor
	if surface_type == "mud":
		return mud_wear_factor
	return 1.0


## Applies riding wear per physics tick: distance (scaled by surface roughness)
## on wheels + fork, distance pedalled on chain, distance braked on brakes.
func _tick_parts_wear(dt: float, fwd_speed: float, grounded: bool, brake_input: float) -> void:
	if not grounded or dt <= 0.0:
		return
	var distance := absf(fwd_speed) * dt
	if distance <= 0.0:
		return
	var rough := _surface_wear_factor()
	apply_part_damage("wheel_front", distance * wheel_wear_per_m * rough)
	apply_part_damage("wheel_rear", distance * wheel_wear_per_m * rough)
	apply_part_damage("fork", distance * fork_wear_per_m * rough)
	if _applied_throttle > 0.02 and not pedal_blocked and fwd_speed > -0.1:
		apply_part_damage("chain", distance * chain_wear_per_m * _applied_throttle)
	if brake_input > 0.02:
		apply_part_damage("brakes", distance * brake_wear_per_m * clampf(brake_input, 0.0, 1.0))


func _applied_steer_input() -> float:
	if _use_external_inputs:
		return _ext_steer
	return Input.get_axis("steer_left", "steer_right")


func water_depth() -> float:
	if _terrain == null or not is_instance_valid(_terrain):
		return 0.0
	return _terrain.water_depth_at_pos(global_position)


## Terrain surface under a contact point from the terrain generator's analytic
## fields, mapped to grip, rolling-resistance multiplier and extra mud drag.
func _terrain_surface_info(pos: Vector3) -> Dictionary:
	var terrain := _terrain
	if terrain == null or not is_instance_valid(terrain):
		terrain = get_tree().get_first_node_in_group("terrain_generator") as TerrainGenerator
		_terrain = terrain
	if terrain == null:
		return {"surface": "ground", "grip": 1.0, "roll_factor": 1.0, "extra_drag": 0.0}
	var key := Vector2i(int(floor(pos.x)), int(floor(pos.z)))
	if _surface_cache.has(key):
		return _surface_cache[key]
	var surf := terrain.surface_at(pos.x, pos.z)
	var info := {"surface": surf, "grip": 1.0, "roll_factor": 1.0, "extra_drag": 0.0}
	if surf == "road":
		info.grip = road_grip
		info.roll_factor = road_rolling_factor
	elif surf == "mud":
		info.grip = mud_grip
		info.roll_factor = mud_rolling_factor
		info.extra_drag = mud_drag
	if _surface_cache.size() > 512:
		_surface_cache.clear()
	_surface_cache[key] = info
	return info


func speed_cap_for_water(depth: float) -> float:
	var flood := clampf(depth / maxf(water_slow_depth, 0.01), 0.0, 1.0)
	return max_forward_speed * lerpf(1.0, water_top_speed_factor, flood)


func current_speed_cap() -> float:
	var min_wheel := minf(wheel_front_factor, wheel_rear_factor)
	if min_wheel <= 0.0 or frame_speed_factor <= 0.0:
		# A badly broken wheel or fork/frame stops the bike from rolling.
		return 0.0
	var wheel_cap := lerpf(0.4, 1.0, clampf(min_wheel, 0.0, 1.0))
	var damage_cap := max_forward_speed * wheel_cap * clampf(frame_speed_factor, 0.0, 1.0)
	return minf(damage_cap, speed_cap_for_water(water_depth()))


func forward_speed() -> float:
	return linear_velocity.dot(-global_transform.basis.z)


func is_ridden() -> bool:
	return _ridden


func is_parked() -> bool:
	return not _ridden


## True while the third-person chase camera is the active riding view.
func is_chase_camera() -> bool:
	return _chase_view


## Switches between the chase camera and the first-person RiderCamera.
func toggle_camera() -> bool:
	if not _ridden:
		return _chase_view
	_chase_view = not _chase_view
	_view_yaw = 0.0
	_view_pitch = 0.0
	_apply_view()
	_apply_camera_mode()
	if _chase_view:
		_snap_chase_camera()
	return _chase_view


func can_dismount() -> bool:
	return _ridden and absf(forward_speed()) < dismount_max_speed


func mount() -> bool:
	if _ridden:
		return false
	_ridden = true
	freeze = false
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	clear_external_inputs()
	_steering = 0.0
	steering = 0.0
	_steer_angle_rad = 0.0
	_applied_throttle = 0.0
	_applied_brake = 0.0
	_front_brake_applied = 0.0
	_rear_brake_applied = 0.0
	_target_lean_rad = 0.0
	_lean = 0.0
	_cam_lean = 0.0
	lean_angle_rad = 0.0
	pitch_angle_rad = 0.0
	_view_yaw = 0.0
	_view_pitch = 0.0
	_crank_angle_rad = 0.0
	_front_comp_vel = 0.0
	_rear_lat_slip = 0.0
	_pedal_pulse_value = 1.0
	_rear_drive_force = 0.0
	_counter_steer_timer = 0.0
	_counter_steer_sign = 0.0
	_prev_curved_input = 0.0
	_brake_speed_hold = 0.0
	_any_grounded_prev = false
	_air_time = 0.0
	_landing_assist_timer = 0.0
	_impact_cd_timer = 0.0
	_chase_view = chase_camera_default
	_chase_initialized = false
	_chase_needs_snap = true
	_apply_view()
	_rig.reset_rig()
	_apply_camera_mode()
	if _chase_view:
		_snap_chase_camera()
	reset_physics_interpolation()
	return true


func park() -> void:
	_ridden = false
	_steering = 0.0
	steering = 0.0
	_steer_angle_rad = 0.0
	_target_lean_rad = 0.0
	_applied_throttle = 0.0
	_applied_brake = 0.0
	_front_brake_applied = 0.0
	_rear_brake_applied = 0.0
	lean_angle_rad = 0.0
	pitch_angle_rad = 0.0
	_view_yaw = 0.0
	_view_pitch = 0.0
	_any_grounded_prev = false
	_air_time = 0.0
	_landing_assist_timer = 0.0
	_impact_cd_timer = 0.0
	_counter_steer_timer = 0.0
	_counter_steer_sign = 0.0
	_prev_curved_input = 0.0
	_brake_speed_hold = 0.0
	_crank_angle_rad = 0.0
	_front_comp_vel = 0.0
	_rear_lat_slip = 0.0
	_pedal_pulse_value = 1.0
	_rear_drive_force = 0.0
	_chase_view = false
	_chase_initialized = false
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	freeze = true
	_apply_view()
	_rig.reset_rig()
	_rig.update_rig(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, _gear_index + 1)
	_apply_camera_mode()


func reset_to_spawn(spawn_tf: Variant = null) -> void:
	if spawn_tf is Transform3D:
		_pending_reset_transform = spawn_tf as Transform3D
	else:
		_pending_reset_transform = _spawn_transform
	_pending_reset = true
	_chase_needs_snap = true
	_needs_spawn_snap = false
	# Apply immediately too, so callers see a settled transform/velocity at once.
	if not _ridden:
		global_transform = _pending_reset_transform
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_clear_motion_state()
	_rig.reset_rig()
	if not _ridden:
		reset_physics_interpolation()


func add_look(yaw_delta: float, pitch_delta: float) -> void:
	_view_yaw = wrapf(_view_yaw + yaw_delta, -PI, PI)
	_view_pitch = clampf(_view_pitch + pitch_delta, -max_look_pitch, max_look_pitch)
	_apply_view()


func _apply_view() -> void:
	_rider_camera.rotation = Vector3(_base_pitch + _view_pitch, _view_yaw, _cam_lean)


func _apply_camera_mode() -> void:
	var chase_active := _ridden and _chase_view
	_chase_camera.current = chase_active
	_rider_camera.current = _ridden and not _chase_view


func _snap_chase_camera() -> void:
	_chase_initialized = false
	_chase_needs_snap = true
	if _ridden and _chase_view:
		_update_chase_camera(0.0, true)


func _chase_targets() -> Dictionary:
	var origin := global_position
	var fwd := -global_transform.basis.z
	var flat_fwd := Vector3(fwd.x, 0.0, fwd.z)
	if flat_fwd.length_squared() < 0.0001:
		flat_fwd = Vector3.FORWARD
	var view_basis := Basis(Vector3.UP, _view_yaw) * Basis.looking_at(flat_fwd.normalized(), Vector3.UP)
	var look_target := origin + Vector3.UP * chase_look_height
	var desired_pos := origin + view_basis * Vector3(0.0, chase_height, chase_distance)
	if is_inside_tree():
		var space := get_world_3d().direct_space_state
		var query := PhysicsRayQueryParameters3D.create(
			look_target, desired_pos, ground_collision_mask, [get_rid()])
		query.hit_from_inside = false
		query.hit_back_faces = false
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			var hit_pos := hit.position as Vector3
			var hit_normal := hit.normal as Vector3
			desired_pos = hit_pos + hit_normal * chase_collision_margin
	return {"position": desired_pos, "look": look_target}


func _update_chase_camera(delta: float, force_snap: bool = false) -> void:
	var targets := _chase_targets()
	var desired_pos: Vector3 = targets["position"]
	var look_target: Vector3 = targets["look"]
	var snap := force_snap or not _chase_initialized or _chase_needs_snap
	if snap:
		_chase_pos = desired_pos
		_chase_look = look_target
		_chase_initialized = true
		_chase_needs_snap = false
	else:
		var pos_alpha := 1.0 - exp(-maxf(chase_position_response, 0.01) * delta)
		var look_alpha := 1.0 - exp(-maxf(chase_look_response, 0.01) * delta)
		_chase_pos = _chase_pos.lerp(desired_pos, pos_alpha)
		_chase_look = _chase_look.lerp(look_target, look_alpha)
	_chase_camera.global_position = _chase_pos
	if _chase_pos.distance_squared_to(_chase_look) > 0.0001:
		_chase_camera.look_at(_chase_look, Vector3.UP)


func _clear_motion_state() -> void:
	_steering = 0.0
	steering = 0.0
	_steer_angle_rad = 0.0
	_chase_needs_snap = true
	_applied_throttle = 0.0
	_applied_brake = 0.0
	_front_brake_applied = 0.0
	_rear_brake_applied = 0.0
	_target_lean_rad = 0.0
	_lean = 0.0
	_cam_lean = 0.0
	_front_comp = clampf(_front_sag_ref, 0.0, rest_length)
	_rear_comp = clampf(_rear_sag_ref, 0.0, rest_length)
	_front_ext = rest_length - _front_comp
	_rear_ext = rest_length - _rear_comp
	_target_lean_rad = 0.0
	_lean = 0.0
	lean_angle_rad = 0.0
	pitch_angle_rad = 0.0
	_crank_angle_rad = 0.0
	_front_comp_vel = 0.0
	_rear_lat_slip = 0.0
	_pedal_pulse_value = 1.0
	_rear_drive_force = 0.0
	_counter_steer_timer = 0.0
	_counter_steer_sign = 0.0
	_prev_curved_input = 0.0
	_brake_speed_hold = 0.0
	_any_grounded_prev = false
	_air_time = 0.0
	_landing_assist_timer = 0.0
	_impact_cd_timer = 0.0
	front_grounded = false
	rear_grounded = false
	_surface_cache.clear()


# ---------------------------------------------------------------------------
# Visuals + non-physics housekeeping
# ---------------------------------------------------------------------------
func _physics_process(delta: float) -> void:
	if _needs_spawn_snap and not _ridden:
		_needs_spawn_snap = false
		_snap_spawn_to_ground()

	if _pending_reset and not _ridden:
		_apply_pending_reset_frozen()

	if not _ridden:
		return

	if Input.is_action_just_pressed("reset") or global_position.y < fall_limit_y:
		reset_to_spawn()
		return

	# Gear shift actions (keyboard E/Q, ]/[ and the touch shift buttons). One
	# gear per press; the rig's shifter click fires from the gear_changed signal.
	if Input.is_action_just_pressed("shift_up"):
		shift_gear(1)
	if Input.is_action_just_pressed("shift_down"):
		shift_gear(-1)
	if Input.is_action_just_pressed("toggle_camera"):
		toggle_camera()

	visual_pivot.rotation.z = -_lean
	_cam_lean = lerpf(_cam_lean, _lean * 0.75, 1.0 - exp(-6.0 * delta))
	_apply_view()


func _process(delta: float) -> void:
	if _ridden and _chase_view and delta > 0.0:
		_update_chase_camera(delta)


func _snap_spawn_to_ground() -> void:
	var from := global_position + Vector3.UP * 2.0
	var to := global_position + Vector3.DOWN * 5.0
	var query := PhysicsRayQueryParameters3D.create(from, to, ground_collision_mask)
	query.exclude = [get_rid()]
	query.hit_from_inside = false
	query.hit_back_faces = false
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var p := hit.position as Vector3
		global_transform.origin.y = p.y
		reset_physics_interpolation()
	_spawn_transform = global_transform


func _apply_pending_reset_frozen() -> void:
	_pending_reset = false
	global_transform = _pending_reset_transform
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_clear_motion_state()
	_rig.reset_rig()
	_apply_camera_mode()
	reset_physics_interpolation()


# ---------------------------------------------------------------------------
# Physics
# ---------------------------------------------------------------------------
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _pending_reset:
		_pending_reset = false
		state.transform = _pending_reset_transform
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		_clear_motion_state()
		_rig.reset_rig()
		call_deferred("reset_physics_interpolation")
		return
	if not _ridden:
		return
	var dt := state.step
	if dt <= 0.0:
		return

	var xf := state.transform
	var origin := xf.origin
	var basis := xf.basis.orthonormalized()
	var fwd := -basis.z
	var right := basis.x
	var up := basis.y
	var com_world := origin + basis * center_of_mass
	var lin := state.linear_velocity
	var ang := state.angular_velocity

	var steer_in := 0.0
	var throttle := 0.0
	var front_brake_in := 0.0
	var rear_brake_in := 0.0
	if _use_external_inputs:
		steer_in = _ext_steer
		throttle = _ext_throttle
		front_brake_in = _ext_brake_front
		rear_brake_in = _ext_brake_rear
	else:
		throttle = Input.get_action_strength("accelerate")
		steer_in = Input.get_axis("steer_left", "steer_right")
		# Separate front/rear brake actions from the touch buttons and F/V keys;
		# the single `brake` action (S / Down) stays as a 60/40 combined fallback.
		var combined_brake := clampf(Input.get_action_strength("brake"), 0.0, 1.0)
		front_brake_in = maxf(clampf(Input.get_action_strength("brake_front"), 0.0, 1.0),
			combined_brake * front_brake_bias)
		rear_brake_in = maxf(clampf(Input.get_action_strength("brake_rear"), 0.0, 1.0),
			combined_brake * (1.0 - front_brake_bias))

	var fwd_speed := lin.dot(fwd)
	var abs_speed := absf(fwd_speed)
	# Previous tick's wheel state: both off the ground = airborne (ignore the
	# very first mount tick before the rays have reported ground).
	var airborne := not (front_grounded or rear_grounded) and _air_time > 0.0
	var curved_input := _shape_steer_input(steer_in)
	var brake_total := clampf(front_brake_in + rear_brake_in, 0.0, 1.0)
	var carve_input := curved_input * (1.0 - brake_turn_damp * brake_total)
	var lean_input := curved_input * (1.0 - brake_lean_fade * brake_total)

	# Steering: non-linear input, low-speed direct lock, lean-first carving at
	# riding speed (+ = right). The physical cap scales lock down with speed.
	# While braking, geometry uses the speed at brake onset so slowing down
	# cannot inflate the low-speed lock and whip the bike into the corner.
	var steer_speed := abs_speed
	if brake_total > 0.05:
		if _brake_speed_hold < 0.01:
			_brake_speed_hold = abs_speed
		steer_speed = maxf(abs_speed, _brake_speed_hold)
	else:
		_brake_speed_hold = 0.0
	# Less grip = less cornering lean (and matching steering geometry), so the
	# bike asks for less sideways force on slippery ground instead of sliding.
	var grip_lean_scale := clampf(surface_grip / maxf(grip_lean_ref, 0.01), min_grip_lean_scale, 1.0)
	var max_lean_rad := deg_to_rad(max_lean_deg) * grip_lean_scale
	var max_lat_accel := ground_gravity * tan(max_lean_rad)
	var phys_cap := atan(max_lat_accel * wheelbase / maxf(steer_speed * steer_speed, 1.0))
	var max_steer_rad := minf(deg_to_rad(max_steer_low_speed_deg), phys_cap)
	var lean_blend := smoothstep(LEAN_BLEND_LOW_SPEED, LEAN_BLEND_HIGH_SPEED, fwd_speed)
	var direct_steer := carve_input * max_steer_rad
	var desired_lean := clampf(lean_input * max_lean_rad * lean_blend, -max_lean_rad, max_lean_rad)
	var steer_lean := clampf(carve_input * max_lean_rad * lean_blend, -max_lean_rad, max_lean_rad)
	var desired_steer := direct_steer
	if lean_blend > 0.001:
		var eq_steer := atan(ground_gravity * wheelbase * tan(steer_lean)
			/ maxf(steer_speed * steer_speed, 1.0))
		eq_steer = clampf(eq_steer, -max_steer_rad, max_steer_rad)
		desired_steer = lerpf(direct_steer, eq_steer, lean_blend)
	if airborne:
		# In the air the bars centre quickly and ignore turn input, so holding
		# a turn over a jump cannot land with the front wheel hooked sideways.
		desired_steer = 0.0
		_counter_steer_timer = 0.0
		_prev_curved_input = curved_input
	else:
		# Optional counter-steer flick only on sharp turn onset; steady holding
		# still tracks the lean direction after the short decay.
		if counter_steer_enabled and lean_blend > 0.5 and absf(carve_input) > 0.5:
			if absf(_prev_curved_input) < 0.35 or signf(curved_input) != signf(_prev_curved_input):
				_counter_steer_timer = COUNTER_STEER_TIME
				_counter_steer_sign = -signf(curved_input)
		if _counter_steer_timer > 0.0:
			_counter_steer_timer = maxf(_counter_steer_timer - dt, 0.0)
			var flick_decay := clampf(_counter_steer_timer / COUNTER_STEER_TIME, 0.0, 1.0)
			desired_steer += _counter_steer_sign * deg_to_rad(COUNTER_STEER_DEG) * flick_decay
		_prev_curved_input = curved_input
	desired_steer = clampf(desired_steer, -max_steer_rad, max_steer_rad)
	var steer_rate := air_steer_rate if airborne else steer_input_rate
	_steer_angle_rad = lerpf(_steer_angle_rad, desired_steer, 1.0 - exp(-steer_rate * dt))
	_steer_angle_rad = clampf(_steer_angle_rad, -max_steer_rad, max_steer_rad)
	_steering = _steer_angle_rad
	steering = _steer_angle_rad
	_applied_throttle = clampf(maxf(throttle, 0.0), 0.0, 1.0)
	_applied_brake = brake_total
	_front_brake_applied = clampf(front_brake_in, 0.0, 1.0)
	_rear_brake_applied = clampf(rear_brake_in, 0.0, 1.0)
	if pedal_blocked or chain_force_factor <= 0.0 or wheel_rear_factor <= 0.0:
		engine_force = 0.0
	else:
		engine_force = _applied_throttle * gear_drive_forces[_gear_index]
	brake = _applied_brake * max_brake_force

	# Crank phase advances with the visual cadence while pedalling. The drive
	# force gets a zero-mean stroke pulse, softened in tall gears/high speed.
	var pedal_pulse := 1.0
	if throttle > 0.02 and not pedal_blocked and fwd_speed > -0.1:
		var gear_fade := clampf(1.0 - 0.11 * float(_gear_index), 0.4, 1.0)
		var speed_fade := clampf(1.0 - 0.035 * maxf(fwd_speed - 4.0, 0.0), 0.45, 1.0)
		var pulse_amp := pedal_pulse_amp * gear_fade * speed_fade
		pedal_pulse = 1.0 - pulse_amp * cos(2.0 * _crank_angle_rad)
		var crank_omega := maxf(fwd_speed, 0.0) / maxf(wheel_radius, 0.05) / gear_ratio_for()
		_crank_angle_rad = fposmod(_crank_angle_rad + crank_omega * dt, TAU)
	_pedal_pulse_value = pedal_pulse

	var depth_w := water_depth()
	var flood := clampf(depth_w / maxf(water_slow_depth, 0.01), 0.0, 1.0)

	var front_local := _front_mount.position if _front_mount else Vector3(0.0, 0.54, -wheelbase * 0.5)
	var rear_local := _rear_mount.position if _rear_mount else Vector3(0.0, 0.54, wheelbase * 0.5)
	var space := state.get_space_state()
	var front := _wheel_step(space, origin, basis, com_world, fwd, right, up, lin, ang,
		front_local, true, throttle, front_brake_in, pedal_pulse, flood, dt)
	var rear := _wheel_step(space, origin, basis, com_world, fwd, right, up, lin, ang,
		rear_local, false, throttle, rear_brake_in, pedal_pulse, flood, dt)

	if front.grounded:
		state.apply_force(front.susp as Vector3, (front.susp_point as Vector3) - origin)
		state.apply_force(front.tire as Vector3, (front.tire_point as Vector3) - origin)
	if rear.grounded:
		state.apply_force(rear.susp as Vector3, (rear.susp_point as Vector3) - origin)
		state.apply_force(rear.tire as Vector3, (rear.tire_point as Vector3) - origin)

	front_grounded = front.grounded
	rear_grounded = rear.grounded
	_front_ext = front.ext
	_rear_ext = rear.ext
	_front_comp = front.comp
	_rear_comp = rear.comp
	_front_comp_vel = float(front.comp_vel)
	_rear_lat_slip = float(rear.lat_slip)
	_rear_drive_force = float(rear.drive)
	var any_grounded: bool = front.grounded or rear.grounded

	# Water and aero drag.
	if flood > 0.001:
		var planar := Vector3(lin.x, 0.0, lin.z)
		state.apply_central_force(-planar * mass * water_drag * flood)
	var speed_sq := lin.length_squared()
	if speed_sq > 1.0:
		state.apply_central_force(-lin * sqrt(speed_sq) * aero_drag)

	# Air & landing stability: in the air damp yaw so bumps/ramps cannot turn
	# the bike out; on touchdown scrub sideways velocity (keeping forward
	# speed) and hold a short lateral-grip window so holding a turn through a
	# jump does not slide the bike out.
	var right_flat := Vector3(right.x, 0.0, right.z)
	if right_flat.length_squared() > 0.0001:
		right_flat = right_flat.normalized()
	else:
		right_flat = right
	if not any_grounded:
		if _air_time > 0.0:
			var air_yaw_vel := ang.dot(Vector3.UP)
			var air_yaw_cancel := 1.0 - exp(-air_yaw_damping * dt)
			state.angular_velocity = ang - Vector3.UP * air_yaw_vel * air_yaw_cancel
		_landing_assist_timer = 0.0
	else:
		var just_landed := not _any_grounded_prev and _air_time > 0.04
		if just_landed:
			_landing_assist_timer = landing_assist_time
		if _landing_assist_timer > 0.0:
			var cur_lin := state.linear_velocity
			var v_lat := cur_lin.dot(right_flat)
			if just_landed:
				cur_lin -= right_flat * v_lat * clampf(landing_slide_cancel, 0.0, 1.0)
			else:
				cur_lin -= right_flat * v_lat * (1.0 - exp(-landing_slide_response * dt))
			state.linear_velocity = cur_lin
			var cur_ang := state.angular_velocity
			var yaw_vel := cur_ang.dot(Vector3.UP)
			state.angular_velocity = cur_ang - Vector3.UP * yaw_vel * (1.0 - exp(-landing_yaw_response * dt))
			_landing_assist_timer = maxf(_landing_assist_timer - dt, 0.0)

	# Lean: the body is held upright by a PD stabiliser while the visual lean
	# angle follows the lean-first target (positive = lean RIGHT).
	var body_roll := _compute_roll_rad(basis)
	pitch_angle_rad = asin(clampf(fwd.y, -1.0, 1.0))
	var target_lean := desired_lean if any_grounded else 0.0
	_target_lean_rad = target_lean
	_lean = lerpf(_lean, _target_lean_rad, 1.0 - exp(-lean_response * dt))
	lean_angle_rad = _lean
	var roll_vel := ang.dot(fwd)
	var roll_torque := (0.0 - body_roll) * lean_stiffness - roll_vel * lean_damping
	roll_torque = clampf(roll_torque, -max_lean_torque, max_lean_torque)
	state.apply_torque(fwd * roll_torque)

	# Surface tracking.
	var wheel_for_surface: Dictionary = rear if rear.grounded else front
	if wheel_for_surface.grounded:
		var surf := str(wheel_for_surface.surface)
		surface_grip = float(wheel_for_surface.grip)
		surface_roll_factor = float(wheel_for_surface.roll_factor)
		surface_mud_drag = float(wheel_for_surface.extra_drag)
		if surf != "" and (not _surface_initialized or surf != surface_type):
			surface_type = surf
			_surface_initialized = true
			surface_changed.emit(surface_type)

	# Riding wear on parts (crashes add bigger hits via hard_impact).
	_tick_parts_wear(dt, fwd_speed, any_grounded, _applied_brake)

	# Impact detection.
	if _impact_cd_timer > 0.0:
		_impact_cd_timer -= dt
	if any_grounded and not _any_grounded_prev:
		var down_speed := -lin.y
		var bad_attitude := rad_to_deg(absf(lean_angle_rad)) > bad_landing_roll_deg \
			or rad_to_deg(absf(pitch_angle_rad)) > bad_landing_pitch_deg
		if _impact_cd_timer <= 0.0 and (down_speed >= hard_impact_delta_v or bad_attitude):
			_impact_cd_timer = hard_impact_cooldown
			hard_impact.emit(down_speed)
	_any_grounded_prev = any_grounded
	if any_grounded:
		_air_time = 0.0
	else:
		_air_time += dt

	# Keep the visual rig in lockstep with the physics state computed this tick.
	# The rig rolls forward with negative wheel rpm; cranks follow gear_ratios.
	var rig_wheel_rpm := -fwd_speed / maxf(wheel_radius, 0.05) * 60.0 / TAU
	_rig.update_rig(
		dt, fwd_speed, -_steer_angle_rad, _applied_throttle, _applied_brake,
		rig_wheel_rpm, rig_wheel_rpm, _front_comp - _front_sag_ref, _rear_comp - _rear_sag_ref,
		_gear_index + 1,
	)


func _shape_steer_input(raw: float) -> float:
	var magnitude := absf(clampf(raw, -1.0, 1.0))
	if magnitude <= steer_deadzone:
		return 0.0
	var span := maxf(1.0 - steer_deadzone, 0.001)
	var t := clampf((magnitude - steer_deadzone) / span, 0.0, 1.0)
	return signf(raw) * pow(t, maxf(steer_expo, 0.1))


func _wheel_step(space: PhysicsDirectSpaceState3D, origin: Vector3, basis: Basis, com_world: Vector3,
	fwd: Vector3, right: Vector3, up: Vector3, lin: Vector3, ang: Vector3,
	mount_local: Vector3, is_front: bool, throttle: float, brake_wheel: float,
	pedal_pulse: float, flood: float, dt: float) -> Dictionary:

	var mount_world := origin + basis * mount_local
	var miss := {
		"grounded": false, "ext": rest_length, "comp": 0.0,
		"susp": Vector3.ZERO, "susp_point": mount_world,
		"tire": Vector3.ZERO, "tire_point": mount_world,
		"surface": "", "grip": 1.0,
		"roll_factor": 1.0, "extra_drag": 0.0,
		"comp_vel": 0.0, "lat_slip": 0.0, "drive": 0.0,
	}

	var contact_found := false
	var hit_n := Vector3.UP
	var hit_p := mount_world
	var ext := 0.0
	var collider = null

	if use_sphere_cast:
		var sphere_cast_len := rest_length + wheel_radius - cast_sphere_radius
		_sphere_shape.radius = cast_sphere_radius
		_shape_query.collision_mask = ground_collision_mask
		_shape_query.transform = Transform3D(Basis.IDENTITY, mount_world)
		_shape_query.motion = -up * sphere_cast_len
		var frac := space.cast_motion(_shape_query)
		if frac.size() > 1:
			var safe_frac := frac[1]
			if safe_frac < 1.0 and safe_frac > 0.001:
				var q_xf := _shape_query.transform
				q_xf.origin += _shape_query.motion * safe_frac
				_shape_query.transform = q_xf
				var rest := space.get_rest_info(_shape_query)
				if not rest.is_empty():
					var rest_n := rest.get("normal", Vector3.ZERO) as Vector3
					if rest_n.y >= min_ground_normal_y:
						hit_n = rest_n
						hit_p = rest.get("point", Vector3.ZERO) as Vector3
						if rest.has("collider"):
							collider = rest.get("collider")
						else:
							var collider_id := int(rest.get("collider_id", 0))
							if collider_id != 0:
								collider = instance_from_id(collider_id)
						ext = clampf((sphere_cast_len * safe_frac) - (wheel_radius - cast_sphere_radius),
							0.0, rest_length)
						contact_found = true

	if not contact_found:
		var ray_cast_len := rest_length + wheel_radius + ray_extra_length
		_ray_query.from = mount_world
		_ray_query.to = mount_world - up * ray_cast_len
		var hit := space.intersect_ray(_ray_query)
		if hit.is_empty():
			return miss
		var ray_n := hit.normal as Vector3
		if ray_n.y < min_ground_normal_y:
			return miss
		var ray_p := hit.position as Vector3
		var hit_dist := (mount_world - ray_p).dot(up)
		if hit_dist > ray_cast_len:
			return miss
		hit_n = ray_n
		hit_p = ray_p
		collider = hit.get("collider")
		ext = clampf(hit_dist - wheel_radius, 0.0, rest_length)

	var comp := rest_length - ext
	var wheel_center := mount_world - up * ext

	var surface := "ground"
	var grip := 1.0
	var roll_factor := 1.0
	var extra_drag := 0.0
	if collider != null and is_instance_valid(collider):
		if collider.has_meta("surface_type"):
			surface = str(collider.get_meta("surface_type"))
		if collider.has_meta("surface_grip"):
			grip = float(collider.get_meta("surface_grip"))
		elif collider.has_meta("terrain_chunk"):
			var info := _terrain_surface_info(hit_p)
			surface = str(info.surface)
			grip = float(info.grip)
			roll_factor = float(info.roll_factor)
			extra_drag = float(info.extra_drag)
	grip = clampf(grip, 0.05, 2.0)

	var r_contact := hit_p - com_world
	var point_vel := lin + ang.cross(r_contact)
	var comp_vel := -point_vel.dot(hit_n)
	var spring_k := front_spring_stiffness if is_front else rear_spring_stiffness
	var damper_c := front_damper if is_front else rear_damper
	var spring := clampf(comp * spring_k + comp_vel * damper_c, 0.0, max_bump_force)
	var susp_dir := hit_n.lerp(up, normal_up_blend)
	if susp_dir.length_squared() < 0.0001:
		susp_dir = hit_n
	else:
		susp_dir = susp_dir.normalized()
	var f_susp := susp_dir * spring

	# Tire frame on the contact plane. +steer = right.
	var raw_fwd := fwd.rotated(up, -_steer_angle_rad) if is_front else fwd
	var w_fwd := raw_fwd - hit_n * raw_fwd.dot(hit_n)
	if w_fwd.length_squared() < 0.0001:
		w_fwd = fwd
	else:
		w_fwd = w_fwd.normalized()
	var w_right := w_fwd.cross(hit_n)
	if w_right.length_squared() < 0.0001:
		w_right = right
	else:
		w_right = w_right.normalized()
	var v_lat := point_vel.dot(w_right)
	var v_long := point_vel.dot(w_fwd)
	var wheel_mass: float = mass * (0.45 if is_front else 0.55)
	var load := maxf(spring, 0.0)

	# Longitudinal: rolling resistance, drive (rear, pulsed), brake (per wheel).
	var f_long := 0.0
	var drive_force := 0.0
	if absf(v_long) > 0.05:
		var resist := rolling_resistance_n * roll_factor
		if extra_drag > 0.0:
			resist += absf(v_long) * wheel_mass * extra_drag
		f_long -= signf(v_long) * resist
	if not is_front:
		if throttle > 0.02 and not pedal_blocked:
			var speed_cap := minf(gear_max_speeds[_gear_index], current_speed_cap())
			speed_cap = maxf(speed_cap, 0.0)
			var drive := gear_drive_forces[_gear_index] * clampf(chain_force_factor, 0.0, 2.0)
			drive *= clampf(stamina_factor, 0.0, 2.0) * clampf(condition_factor, 0.0, 2.0)
			drive *= clampf(wheel_rear_factor, 0.0, 2.0)
			drive *= lerpf(1.0, water_force_factor, flood) * throttle
			if v_long >= speed_cap:
				drive = 0.0
			else:
				drive *= clampf((speed_cap - v_long) / 1.5, 0.0, 1.0) * pedal_pulse
				var cap_stop := (speed_cap - v_long) * wheel_mass / dt
				drive = minf(drive, cap_stop)
			f_long += drive
			drive_force = drive
		elif throttle < -0.02 and not pedal_blocked:
			if v_long > -max_reverse_speed:
				f_long += clampf(throttle, -1.0, 0.0) * gear_drive_forces[_gear_index] * 0.3 * chain_force_factor
	if brake_wheel > 0.02:
		var wheel_factor := wheel_front_factor if is_front else wheel_rear_factor
		var max_brake := brake_wheel * max_brake_force * clampf(brake_factor, 0.0, 2.0) * clampf(wheel_factor, 0.0, 2.0)
		var stop_f := absf(v_long) * wheel_mass / dt
		var brake_mag := minf(max_brake, stop_f)
		f_long -= signf(v_long) * brake_mag

	var long_limit := mu_long * grip * maxf(load, 1.0)
	f_long = clampf(f_long, -long_limit, long_limit)
	if absf(v_long) < 0.03 and brake_wheel > 0.02 and throttle <= 0.02:
		# Settled at a standstill under brake: no creeping or jitter.
		f_long = 0.0

	# Lateral Coulomb with friction-circle reduction from longitudinal load
	# (braking/throttling the rear trades away rear lateral grip).
	var base_mu := (front_mu_lat if is_front else rear_mu_lat) * clampf(tire_pressure_factor, 0.65, 1.05) * grip
	var long_use := clampf(absf(f_long) / maxf(long_limit, 1.0), 0.0, 1.0)
	# Keep a floor of lateral grip under braking so a braked tire (especially the
	# rear) breaks away gently instead of losing all side grip and snapping.
	var max_lat_use := sqrt(maxf(1.0 - brake_lateral_grip_floor * brake_lateral_grip_floor, 0.0))
	var lat_use := minf(long_use, max_lat_use)
	var lat_cap := base_mu * load * sqrt(maxf(1.0 - lat_use * lat_use, 0.0))
	var lat_stop := absf(v_lat) * (wheel_mass / dt) * grip_response
	var lat_mag := minf(lat_stop, lat_cap)
	var f_lat := -w_right * signf(v_lat) * lat_mag

	var tire_force := w_fwd * f_long + f_lat
	var tire_point := hit_p.lerp(wheel_center, tire_force_height_blend)

	return {
		"grounded": true, "ext": ext, "comp": comp,
		"susp": f_susp, "susp_point": hit_p,
		"tire": tire_force, "tire_point": tire_point,
		"surface": surface, "grip": grip,
		"roll_factor": roll_factor, "extra_drag": extra_drag,
		"comp_vel": comp_vel, "lat_slip": v_lat, "drive": drive_force if not is_front else 0.0,
	}


func _compute_roll_rad(basis: Basis) -> float:
	# Positive = leaning RIGHT (right vector dips below the horizon).
	return atan2(-basis.x.y, basis.y.y)
