class_name Bike
extends RigidBody3D
## Single RigidBody3D bicycle: raycast suspension, 7-speed drivetrain, PD lean,
## Coulomb tire forces. All physics runs in _integrate_forces().

signal hard_impact(impact_speed: float)
signal gear_changed(new_gear: int)
signal surface_changed(type: String)

@export_group("Geometry & Casting")
@export var wheel_radius: float = 0.36
@export var rest_length: float = 0.26
@export var wheelbase: float = 1.15
@export var ground_collision_mask: int = 1
@export var min_ground_normal_y: float = 0.25
@export var ray_extra_length: float = 0.25

@export_group("Mass & Suspension")
@export var bike_mass: float = 85.0
@export var custom_com_local: Vector3 = Vector3(0.0, 0.55, 0.05)
@export var front_spring_stiffness: float = 6500.0
@export var rear_spring_stiffness: float = 7200.0
@export var front_damper: float = 800.0
@export var rear_damper: float = 850.0
@export var max_bump_force: float = 6000.0
@export var normal_up_blend: float = 0.2
@export var tire_force_height_blend: float = 0.7
@export var ground_gravity: float = 9.8

@export_group("Steering & Lean")
@export var max_steer_low_speed_deg: float = 36.0
@export var steer_input_rate: float = 6.5
@export var max_lean_deg: float = 35.0
@export var lean_response: float = 8.0
@export var lean_stiffness: float = 3500.0
@export var lean_damping: float = 400.0
@export var max_lean_torque: float = 2500.0

@export_group("Tires & Brakes")
@export var front_mu_lat: float = 1.35
@export var rear_mu_lat: float = 1.15
@export var mu_long: float = 1.35
@export var tire_pressure_factor: float = 1.0
@export var grip_response: float = 0.7
@export var max_brake_force: float = 680.0
@export var front_brake_bias: float = 0.65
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
@export var mud_grip: float = 0.62
## Rolling-resistance multiplier in mud (draggy).
@export var mud_rolling_factor: float = 2.2
## Extra speed-proportional drag in mud (1/s).
@export var mud_drag: float = 0.6

@export_group("Damage")
@export_range(0.05, 1.0, 0.01) var worn_chain_force_factor: float = 0.45

@onready var visual_pivot: Node3D = $VisualPivot
@onready var _rig: BikeRig = $VisualPivot/Rig
@onready var _rider_camera: Camera3D = $VisualPivot/RiderCamera

var engine_force: float = 0.0
var brake: float = 0.0
var pedal_blocked: bool = false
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
var _ext_brake: float = 0.0

var _any_grounded_prev: bool = false
var _air_time: float = 0.0
var _impact_cd_timer: float = 0.0
var _surface_initialized: bool = false
var _pending_reset: bool = false
var _pending_reset_transform: Transform3D = Transform3D.IDENTITY

const TAU: float = 6.28318530718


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

	_terrain = get_tree().get_first_node_in_group("terrain_generator") as TerrainGenerator
	_gear_index = clampi(default_gear_index, 0, gear_max_speeds.size() - 1)
	if _rig != null:
		_rig.gear_ratios = gear_ratios
	_base_pitch = _rider_camera.rotation.x
	park()


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------
func set_inputs(steer: float, throttle: float, brake_input: float) -> void:
	_use_external_inputs = true
	_ext_steer = clampf(steer, -1.0, 1.0)
	_ext_throttle = clampf(throttle, -1.0, 1.0)
	_ext_brake = clampf(brake_input, 0.0, 1.0)


func clear_external_inputs() -> void:
	_use_external_inputs = false
	_ext_steer = 0.0
	_ext_throttle = 0.0
	_ext_brake = 0.0


func shift_gear(delta: int) -> int:
	var next := clampi(_gear_index + delta, 0, gear_max_speeds.size() - 1)
	if next != _gear_index:
		_gear_index = next
		gear_changed.emit(_gear_index + 1)
	return _gear_index + 1


func current_gear() -> int:
	return _gear_index + 1


## Wheel turns per crank turn for a gear index (0..6; -1 = current gear).
func gear_ratio_for(gear_index: int = -1) -> float:
	var i := _gear_index if gear_index < 0 else clampi(gear_index, 0, gear_ratios.size() - 1)
	return maxf(gear_ratios[i], 0.05)


## Crank rpm needed to pedal at `speed` m/s in a gear (0..6; -1 = current).
## Lower gears spin the cranks much faster at the same speed.
func cadence_rpm_for(speed: float, gear_index: int = -1) -> float:
	return absf(speed) / maxf(wheel_radius, 0.05) / gear_ratio_for(gear_index) * 60.0 / TAU


func get_telemetry() -> Dictionary:
	var fwd := -global_transform.basis.z
	var fwd_speed := linear_velocity.dot(fwd)
	var ratio := gear_ratio_for()
	return {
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
	}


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
	var wheel_cap := lerpf(0.4, 1.0, clampf(minf(wheel_front_factor, wheel_rear_factor), 0.0, 1.0))
	var damage_cap := max_forward_speed * wheel_cap * clampf(frame_speed_factor, 0.0, 1.0)
	return minf(damage_cap, speed_cap_for_water(water_depth()))


func forward_speed() -> float:
	return linear_velocity.dot(-global_transform.basis.z)


func is_ridden() -> bool:
	return _ridden


func is_parked() -> bool:
	return not _ridden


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
	_target_lean_rad = 0.0
	_lean = 0.0
	_cam_lean = 0.0
	lean_angle_rad = 0.0
	pitch_angle_rad = 0.0
	_view_yaw = 0.0
	_view_pitch = 0.0
	_apply_view()
	_rig.reset_rig()
	_rider_camera.current = true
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
	lean_angle_rad = 0.0
	pitch_angle_rad = 0.0
	_view_yaw = 0.0
	_view_pitch = 0.0
	_any_grounded_prev = false
	_air_time = 0.0
	_impact_cd_timer = 0.0
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	freeze = true
	_apply_view()
	_rig.reset_rig()
	_rig.update_rig(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, _gear_index + 1)
	_rider_camera.current = false


func reset_to_spawn(spawn_tf: Variant = null) -> void:
	if spawn_tf is Transform3D:
		_pending_reset_transform = spawn_tf as Transform3D
	else:
		_pending_reset_transform = _spawn_transform
	_pending_reset = true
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


func _clear_motion_state() -> void:
	_steering = 0.0
	steering = 0.0
	_steer_angle_rad = 0.0
	_applied_throttle = 0.0
	_applied_brake = 0.0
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
	_any_grounded_prev = false
	_air_time = 0.0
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

	visual_pivot.rotation.z = -_lean
	_cam_lean = lerpf(_cam_lean, _lean * 0.75, 1.0 - exp(-6.0 * delta))
	_apply_view()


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
	_rider_camera.current = false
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
	var brake_in := 0.0
	if _use_external_inputs:
		steer_in = _ext_steer
		throttle = _ext_throttle
		brake_in = _ext_brake
	else:
		throttle = Input.get_action_strength("accelerate")
		brake_in = Input.get_action_strength("brake")
		steer_in = Input.get_axis("steer_left", "steer_right")

	var fwd_speed := lin.dot(fwd)
	var abs_speed := absf(fwd_speed)

	# Steering angle with speed-dependent physical cap (+ = right).
	var max_lean_rad := deg_to_rad(max_lean_deg)
	var max_lat_accel := ground_gravity * tan(max_lean_rad)
	var phys_cap := atan(max_lat_accel * wheelbase / maxf(abs_speed * abs_speed, 1.0))
	var max_steer_rad := minf(deg_to_rad(max_steer_low_speed_deg), phys_cap)
	var desired_steer := clampf(steer_in, -1.0, 1.0) * max_steer_rad
	_steer_angle_rad = lerpf(_steer_angle_rad, desired_steer, 1.0 - exp(-steer_input_rate * dt))
	_steer_angle_rad = clampf(_steer_angle_rad, -max_steer_rad, max_steer_rad)
	_steering = _steer_angle_rad
	steering = _steer_angle_rad
	_applied_throttle = clampf(maxf(throttle, 0.0), 0.0, 1.0)
	_applied_brake = clampf(brake_in, 0.0, 1.0)
	engine_force = 0.0 if pedal_blocked else _applied_throttle * gear_drive_forces[_gear_index]
	brake = _applied_brake * max_brake_force

	var depth_w := water_depth()
	var flood := clampf(depth_w / maxf(water_slow_depth, 0.01), 0.0, 1.0)

	var front_local := _front_mount.position if _front_mount else Vector3(0.0, 0.54, -wheelbase * 0.5)
	var rear_local := _rear_mount.position if _rear_mount else Vector3(0.0, 0.54, wheelbase * 0.5)
	var space := state.get_space_state()
	var front := _wheel_step(space, origin, basis, com_world, fwd, right, up, lin, ang,
		front_local, true, throttle, brake_in, flood, dt)
	var rear := _wheel_step(space, origin, basis, com_world, fwd, right, up, lin, ang,
		rear_local, false, throttle, brake_in, flood, dt)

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
	var any_grounded: bool = front.grounded or rear.grounded

	# Water and aero drag.
	if flood > 0.001:
		var planar := Vector3(lin.x, 0.0, lin.z)
		state.apply_central_force(-planar * mass * water_drag * flood)
	var speed_sq := lin.length_squared()
	if speed_sq > 1.0:
		state.apply_central_force(-lin * sqrt(speed_sq) * aero_drag)

	# Lean: the body is held upright by a PD stabiliser while the visual lean
	# angle follows the geometric target (positive = lean RIGHT).
	var body_roll := _compute_roll_rad(basis)
	pitch_angle_rad = asin(clampf(fwd.y, -1.0, 1.0))
	var target_lean := 0.0
	if any_grounded and abs_speed > 0.5:
		var signed_v2 := fwd_speed * abs_speed
		var curvature := tan(_steer_angle_rad) / maxf(wheelbase, 0.2)
		target_lean = atan(clampf(signed_v2 * curvature / ground_gravity, -0.75, 0.75))
		target_lean = clampf(target_lean, -max_lean_rad, max_lean_rad)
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


func _wheel_step(space: PhysicsDirectSpaceState3D, origin: Vector3, basis: Basis, com_world: Vector3,
	fwd: Vector3, right: Vector3, up: Vector3, lin: Vector3, ang: Vector3,
	mount_local: Vector3, is_front: bool, throttle: float, brake_in: float,
	flood: float, dt: float) -> Dictionary:

	var mount_world := origin + basis * mount_local
	var cast_len := rest_length + wheel_radius + ray_extra_length
	_ray_query.from = mount_world
	_ray_query.to = mount_world - up * cast_len
	var hit := space.intersect_ray(_ray_query)
	var miss := {
		"grounded": false, "ext": rest_length, "comp": 0.0,
		"susp": Vector3.ZERO, "susp_point": mount_world,
		"tire": Vector3.ZERO, "tire_point": mount_world,
		"surface": "", "grip": 1.0,
		"roll_factor": 1.0, "extra_drag": 0.0,
	}
	if hit.is_empty():
		return miss
	var hit_n := hit.normal as Vector3
	if hit_n.y < min_ground_normal_y:
		return miss
	var hit_p := hit.position as Vector3
	var hit_dist := (mount_world - hit_p).dot(up)
	if hit_dist > cast_len:
		return miss

	var ext := clampf(hit_dist - wheel_radius, 0.0, rest_length)
	var comp := rest_length - ext
	var wheel_center := mount_world - up * ext

	var surface := "ground"
	var grip := 1.0
	var roll_factor := 1.0
	var extra_drag := 0.0
	var collider = hit.get("collider")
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

	# Lateral Coulomb with one-tick stop clamp.
	var base_mu := (front_mu_lat if is_front else rear_mu_lat) * clampf(tire_pressure_factor, 0.65, 1.05) * grip
	var lat_stop := absf(v_lat) * (wheel_mass / dt) * grip_response
	var lat_mag := minf(lat_stop, base_mu * load)
	var f_lat := -w_right * signf(v_lat) * lat_mag

	# Longitudinal: rolling resistance, drive (rear), brake (both, never reverses).
	var f_long := 0.0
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
				drive *= clampf((speed_cap - v_long) / 1.5, 0.0, 1.0)
				var cap_stop := (speed_cap - v_long) * wheel_mass / dt
				drive = minf(drive, cap_stop)
			f_long += drive
		elif throttle < -0.02 and not pedal_blocked:
			if v_long > -max_reverse_speed:
				f_long += clampf(throttle, -1.0, 0.0) * gear_drive_forces[_gear_index] * 0.3 * chain_force_factor
	if brake_in > 0.02:
		var share := front_brake_bias if is_front else (1.0 - front_brake_bias)
		var wheel_factor := wheel_front_factor if is_front else wheel_rear_factor
		var max_brake := brake_in * max_brake_force * share * clampf(brake_factor, 0.0, 2.0) * clampf(wheel_factor, 0.0, 2.0)
		var stop_f := absf(v_long) * wheel_mass / dt
		var brake_mag := minf(max_brake, stop_f)
		f_long -= signf(v_long) * brake_mag

	var long_limit := mu_long * grip * maxf(load, 1.0)
	f_long = clampf(f_long, -long_limit, long_limit)
	if absf(v_long) < 0.03 and brake_in > 0.02 and throttle <= 0.02:
		# Settled at a standstill under brake: no creeping or jitter.
		f_long = 0.0

	var tire_force := w_fwd * f_long + f_lat
	var tire_point := hit_p.lerp(wheel_center, tire_force_height_blend)

	return {
		"grounded": true, "ext": ext, "comp": comp,
		"susp": f_susp, "susp_point": hit_p,
		"tire": tire_force, "tire_point": tire_point,
		"surface": surface, "grip": grip,
		"roll_factor": roll_factor, "extra_drag": extra_drag,
	}


func _compute_roll_rad(basis: Basis) -> float:
	# Positive = leaning RIGHT (right vector dips below the horizon).
	return atan2(-basis.x.y, basis.y.y)
