class_name BikeRig
extends Node3D
## Visual rig for the playable bicycle models (assets/bike/red_bicycle.glb and
## assets/bike/gravel_bike.glb, which share the same node hierarchy).
## Animates wheels, steering around the raked head tube, cranks with level
## pedals, and the shifter paddles. No physics lives here.

@export_group("Geometry")
## Fallback wheel radius (metres) used only before a model is bound; Bike
## reads the real radius from the bound model's axle height.
@export var wheel_radius: float = 0.36

@export_group("Cranks")
## Wheel turns per crank turn for each gear (G1..G7). Bike overwrites this
## with its own gear_ratios when the bike scene is ready.
@export var gear_ratios: PackedFloat32Array = PackedFloat32Array([0.65, 0.95, 1.35, 1.85, 2.5, 3.25, 4.2])
@export var cadence_response: float = 9.0

@export_group("Shifters")
## Downshift click: ShifterRightPaddle swings to negative rotation.y.
@export var downshift_click_angle: float = 0.48
## Upshift click: ShifterRightTrigger swings to positive rotation.y.
@export var upshift_click_angle: float = 0.42
## Left paddle trim click on each shift.
@export var left_paddle_click_angle: float = 0.16
@export var shifter_return_speed: float = 12.0

var _model: Node3D
var _model_scene_path: String = ""
var _bicycle: Node3D
var _frame: MeshInstance3D
var _rear_wheel: MeshInstance3D
var _crankset: MeshInstance3D
var _pedal_right: MeshInstance3D
var _pedal_left: MeshInstance3D
var _steering_pivot: Node3D
var _fork_bars: MeshInstance3D
var _front_wheel: MeshInstance3D
var _shifter_right_paddle: MeshInstance3D
var _shifter_right_trigger: MeshInstance3D
var _shifter_left_paddle: MeshInstance3D

var _rake: float = 0.0
## Head-tube rake in degrees derived from the bound model's steering pivot
## (24 deg on the red MTB, ~18.5 deg on the green gravel bike).
var head_rake_deg: float = 24.0
var _pivot_base_basis: Basis = Basis.IDENTITY
var _pivot_base_pos: Vector3 = Vector3.ZERO
var _front_wheel_base_pos: Vector3 = Vector3.ZERO
var _rear_wheel_base_pos: Vector3 = Vector3.ZERO
var _trigger_base_transform: Transform3D = Transform3D.IDENTITY
var _right_paddle_base_transform: Transform3D = Transform3D.IDENTITY
var _left_paddle_base_transform: Transform3D = Transform3D.IDENTITY

var _crank_angle: float = 0.0
var _crank_speed: float = 0.0
var _front_spin: float = 0.0
var _rear_spin: float = 0.0
var _steer: float = 0.0

var _gear: int = 4
var _down_pulse: float = 0.0
var _up_pulse: float = 0.0
var _left_pulse: float = 0.0
var _left_dir: float = 1.0


func _ready() -> void:
	_model = get_node_or_null("Model") as Node3D
	assert(_model != null, "BikeRig: expects a Model node under Rig.")
	_model_scene_path = BikeVariants.model_path(BikeVariants.DEFAULT)
	_bind_model()
	update_rig(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, _gear)


## Swaps the visible bicycle model (e.g. red MTB for the green gravel bike).
## Returns true when a new model instance was loaded; false when `scene_path`
## is already the bound model.
func set_model(scene_path: String) -> bool:
	if scene_path == _model_scene_path and _model != null:
		return false
	var packed := load(scene_path) as PackedScene
	assert(packed != null, "BikeRig: cannot load bicycle model %s." % scene_path)
	if packed == null:
		return false
	var inst := packed.instantiate() as Node3D
	inst.name = "Model"
	if _model != null:
		var idx := _model.get_index()
		remove_child(_model)
		_model.queue_free()
		add_child(inst)
		move_child(inst, idx)
	else:
		add_child(inst)
	_model = inst
	_model_scene_path = scene_path
	_bind_model()
	update_rig(0.0, 0.0, _steer, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, _gear)
	return true


## Rest axle positions of the bound model in the rig's local space
## ({"front": Vector3, "rear": Vector3}), used by Bike to align its wheel
## mounts and tire radius with whichever model is mounted.
func model_axle_points() -> Dictionary:
	var front := _pivot_base_pos + _pivot_base_basis * _front_wheel_base_pos
	return {"front": front, "rear": _rear_wheel_base_pos}


## Current model scene path bound to the rig.
func model_scene_path() -> String:
	return _model_scene_path


func _bind_model() -> void:
	_bicycle = _model.get_node_or_null("Bicycle") as Node3D
	assert(_bicycle != null, "BikeRig: %s has no Bicycle node." % _model_scene_path)
	_frame = _bicycle.get_node_or_null("Frame") as MeshInstance3D
	_rear_wheel = _bicycle.get_node_or_null("RearWheel") as MeshInstance3D
	_crankset = _bicycle.get_node_or_null("Crankset") as MeshInstance3D
	_pedal_right = _bicycle.get_node_or_null("Crankset/PedalRight") as MeshInstance3D
	_pedal_left = _bicycle.get_node_or_null("Crankset/PedalLeft") as MeshInstance3D
	_steering_pivot = _bicycle.get_node_or_null("SteeringPivot") as Node3D
	_fork_bars = _bicycle.get_node_or_null("SteeringPivot/ForkAndBars") as MeshInstance3D
	_front_wheel = _bicycle.get_node_or_null("SteeringPivot/FrontWheel") as MeshInstance3D
	_shifter_right_paddle = _bicycle.get_node_or_null("SteeringPivot/ShifterRightPaddle") as MeshInstance3D
	_shifter_right_trigger = _bicycle.get_node_or_null("SteeringPivot/ShifterRightTrigger") as MeshInstance3D
	_shifter_left_paddle = _bicycle.get_node_or_null("SteeringPivot/ShifterLeftPaddle") as MeshInstance3D
	assert(_frame != null and _rear_wheel != null and _crankset != null \
		and _pedal_right != null and _pedal_left != null and _steering_pivot != null \
		and _fork_bars != null and _front_wheel != null \
		and _shifter_right_paddle != null and _shifter_right_trigger != null \
		and _shifter_left_paddle != null,
		"BikeRig: model %s is missing expected bicycle parts." % _model_scene_path)
	_pivot_base_basis = _steering_pivot.transform.basis.orthonormalized()
	_pivot_base_pos = _steering_pivot.position
	# The head-tube rake comes straight from the model's steering pivot.
	_rake = acos(clampf(_pivot_base_basis.y.dot(Vector3.UP), -1.0, 1.0))
	head_rake_deg = rad_to_deg(_rake)
	_front_wheel_base_pos = _front_wheel.position
	_rear_wheel_base_pos = _rear_wheel.position
	_trigger_base_transform = _shifter_right_trigger.transform
	_right_paddle_base_transform = _shifter_right_paddle.transform
	_left_paddle_base_transform = _shifter_left_paddle.transform
	# Cadence scales with the bound model's tire radius (rest axle height).
	var front_axle_pos := _pivot_base_pos + _pivot_base_basis * _front_wheel_base_pos
	wheel_radius = clampf(0.5 * (absf(front_axle_pos.y) + absf(_rear_wheel_base_pos.y)), 0.1, 0.6)


## Stops the pedals and returns the shifter paddles to rest.
func reset_rig() -> void:
	_crank_speed = 0.0
	_down_pulse = 0.0
	_up_pulse = 0.0
	_left_pulse = 0.0
	_apply_shifters()


## Advances every animated part by one physics step.
## speed is signed m/s along the nose, steer follows the rig convention
## (+ = left) and is already negated by Bike, throttle/brake_input are 0..1,
## rpm values are negative when rolling forward, front_comp/rear_comp are
## suspension lift offsets in metres, and gear is 1..7 for the shifter paddles.
func update_rig(delta: float, speed: float, steer: float, throttle: float, brake_input: float,
	front_rpm: float, rear_rpm: float, front_comp: float = 0.0, rear_comp: float = 0.0,
	gear: int = 4) -> void:
	_steer = steer
	# Steering around the local (raked) head-tube Y axis. steer + turns left (-X).
	_steering_pivot.position = _pivot_base_pos
	_steering_pivot.transform.basis = _pivot_base_basis * Basis(Vector3.UP, steer)

	# Wheels spin about their local X axle. Negative spin rolls forward (-Z).
	_front_spin += front_rpm * TAU / 60.0 * delta
	_rear_spin += rear_rpm * TAU / 60.0 * delta
	var cos_rake := maxf(cos(_rake), 0.2)
	# Front wheel slides along the fork leg (local Y) with suspension travel.
	_front_wheel.transform = Transform3D(
		Basis(Vector3.RIGHT, _front_spin),
		_front_wheel_base_pos + Vector3(0.0, front_comp / cos_rake, 0.0))
	_rear_wheel.transform = Transform3D(
		Basis(Vector3.RIGHT, _rear_spin),
		_rear_wheel_base_pos + Vector3(0.0, rear_comp, 0.0))

	# Cranks turn in the same direction as the wheels (negative = forward),
	# scaled by the selected gear ratio. Coasting lets the cranks freewheel.
	var gear_index := clampi(gear - 1, 0, gear_ratios.size() - 1)
	var gear_ratio := maxf(gear_ratios[gear_index], 0.2)
	var target_cadence := 0.0
	if throttle > 0.01 and speed > -0.1:
		var wheel_omega := absf(speed) / maxf(wheel_radius, 0.05)
		target_cadence = (wheel_omega / gear_ratio) * clampf(throttle, 0.0, 1.0)
	_crank_speed = lerpf(_crank_speed, target_cadence, 1.0 - exp(-cadence_response * delta))
	if target_cadence <= 0.0 and _crank_speed < 0.02:
		_crank_speed = 0.0
	_crank_angle -= _crank_speed * delta
	_crankset.rotation.x = _crank_angle
	_pedal_right.rotation.x = -_crank_angle
	_pedal_left.rotation.x = -_crank_angle

	# Trigger the matching shifter click on a gear change, then let it spring back.
	if gear != _gear:
		var diff := gear - _gear
		if diff < 0:
			_down_pulse = 1.0
		else:
			_up_pulse = 1.0
		_left_dir = signf(float(diff))
		_left_pulse = 1.0
		_gear = gear
	var decay := 1.0 - exp(-shifter_return_speed * delta)
	_down_pulse = lerpf(_down_pulse, 0.0, decay)
	_up_pulse = lerpf(_up_pulse, 0.0, decay)
	_left_pulse = lerpf(_left_pulse, 0.0, decay)
	if _down_pulse < 0.002:
		_down_pulse = 0.0
	if _up_pulse < 0.002:
		_up_pulse = 0.0
	if _left_pulse < 0.002:
		_left_pulse = 0.0
	_apply_shifters()


func _apply_shifters() -> void:
	var right_paddle := _right_paddle_base_transform
	right_paddle.basis = right_paddle.basis * Basis(Vector3.UP, -downshift_click_angle * _down_pulse)
	_shifter_right_paddle.transform = right_paddle
	var trigger := _trigger_base_transform
	trigger.basis = trigger.basis * Basis(Vector3.UP, upshift_click_angle * _up_pulse)
	_shifter_right_trigger.transform = trigger
	var left_paddle := _left_paddle_base_transform
	left_paddle.basis = left_paddle.basis * Basis(Vector3.UP, -left_paddle_click_angle * _left_pulse * _left_dir)
	_shifter_left_paddle.transform = left_paddle
