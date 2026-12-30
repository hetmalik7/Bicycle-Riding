class_name DayNightCycle
extends Node
## Automatic slow day-to-night-to-day cycle (8-minute loop by default:
## 5 minutes of daylight, 3 minutes of night).
##
## Drives the warm Sun and soft cool Moon (two DirectionalLight3Ds), the
## procedural sky shader (day/night gradient, warm sun, soft moon, stars and
## dynamic horizon haze), the WorldEnvironment (ambient light, horizon-matched
## depth fog, ground-hugging height fog and volumetric fog) and a FogVolume
## that follows the active camera to hug the ground with low fog.

@export_group("Cycle")
## Seconds of daylight per loop (sunrise 0.25 -> noon -> sunset 0.75).
@export var day_duration: float = 300.0
## Seconds of night per loop (sunset 0.75 -> midnight -> sunrise 0.25).
@export var night_duration: float = 180.0
## Time of day at start: 0 = midnight, 0.25 = sunrise, 0.5 = noon, 0.75 = sunset.
@export_range(0.0, 1.0, 0.001) var start_time: float = 0.70
## Advance the cycle automatically in _process.
@export var auto_advance: bool = true
## Orbit tilt in degrees: noon sun elevation = 90 - tilt.
@export var orbit_tilt_deg: float = 32.0

@export_group("Nodes")
@export var sun_path: NodePath = ^"../Sun"
@export var moon_path: NodePath = ^"../Moon"
@export var world_environment_path: NodePath = ^"../WorldEnvironment"
## Optional ground-hugging FogVolume repositioned under the active camera.
@export var ground_fog_path: NodePath = ^"../GroundFog"

@export_group("Lights")
@export var max_sun_energy: float = 1.46
@export var sun_day_color: Color = Color(1.0, 0.85, 0.66)
@export var sun_horizon_color: Color = Color(1.0, 0.48, 0.20)
@export var max_moon_energy: float = 0.34
@export var moon_light_color: Color = Color(0.62, 0.74, 1.0)
## Brightness of the moon disc and halo in the sky shader.
@export var moon_sky_color: Color = Color(0.80, 0.87, 1.0)

@export_group("Sky")
@export var zenith_day_color: Color = Color(0.18, 0.40, 0.72)
@export var zenith_dusk_color: Color = Color(0.34, 0.27, 0.50)
@export var zenith_night_color: Color = Color(0.012, 0.022, 0.06)
@export var horizon_day_color: Color = Color(0.88, 0.82, 0.74)
@export var horizon_dusk_color: Color = Color(0.92, 0.52, 0.36)
@export var horizon_night_color: Color = Color(0.045, 0.07, 0.14)
@export var haze_day_color: Color = Color(0.99, 0.89, 0.74)
@export var haze_dusk_color: Color = Color(1.0, 0.66, 0.40)
@export var haze_night_color: Color = Color(0.10, 0.14, 0.25)
@export var sun_glow_day_color: Color = Color(1.0, 0.82, 0.58)
@export var sun_glow_dusk_color: Color = Color(1.0, 0.44, 0.18)

@export_group("Ambient")
@export var ambient_day_color: Color = Color(0.80, 0.78, 0.86)
@export var ambient_night_color: Color = Color(0.20, 0.28, 0.50)
@export var ambient_day_energy: float = 0.86
@export var ambient_night_energy: float = 0.98
## Minimum ambient energy held through sunset/sunrise so unlit hill faces keep shading.
@export var ambient_dusk_min_energy: float = 0.32
## Warm purple-orange tint mixed into ambient light at twilight.
@export var ambient_dusk_color: Color = Color(0.95, 0.58, 0.62)

@export_group("Fog")
@export var fog_day_energy: float = 1.0
@export var fog_night_energy: float = 0.55
## Daytime depth-fog start/end (metres): pushed out so trails and mid-ground hills stay sharp.
@export var fog_day_depth_begin: float = 44.0
@export var fog_day_depth_end: float = 200.0
@export var volumetric_fog_day_density: float = 0.006
@export var volumetric_fog_twilight_density: float = 0.010
@export var volumetric_fog_night_density: float = 0.010
@export var ground_fog_day_density: float = 0.018
@export var ground_fog_twilight_density: float = 0.022
@export var ground_fog_night_density: float = 0.030

## Total loop length in seconds (day + night).
var cycle_duration: float:
	get:
		return day_duration + night_duration

## Normalised time of day in [0, 1): 0 = midnight, 0.25 = sunrise, 0.5 = noon,
## 0.75 = sunset.
var time_of_day: float = 0.0
## Unit vector pointing from the ground toward the sun.
var sun_direction: Vector3 = Vector3.UP
## Unit vector pointing from the ground toward the moon.
var moon_direction: Vector3 = Vector3.UP
## 0 at night .. 1 in full day.
var daylight: float = 1.0
## 0 away from sunrise/sunset .. 1 at the horizon.
var twilight: float = 0.0
## 0 in daytime .. 1 in deep night.
var night: float = 0.0
## Star field visibility in the sky shader (0 day .. 1 night).
var star_intensity: float = 0.0
## Current sun light energy.
var sun_energy: float = 0.0
## Current moon light energy.
var moon_energy: float = 0.0
## Current horizon haze colour (also drives fog colour).
var haze_color: Color = Color.WHITE
## Current horizon sky colour.
var horizon_color: Color = Color.WHITE

var _sun: DirectionalLight3D
var _moon: DirectionalLight3D
var _env: Environment
var _sky_mat: ShaderMaterial
var _fog_volume: FogVolume
var _fog_mat: FogMaterial


func _ready() -> void:
	add_to_group("day_night_cycle")
	_sun = get_node(sun_path) as DirectionalLight3D
	_moon = get_node(moon_path) as DirectionalLight3D
	var world_env := get_node(world_environment_path) as WorldEnvironment
	_env = world_env.environment
	_sky_mat = _env.sky.sky_material as ShaderMaterial
	assert(_sun != null and _moon != null and _env != null and _sky_mat != null,
		"DayNightCycle: Sun/Moon must be DirectionalLight3Ds and the sky must use a ShaderMaterial.")
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	if not ground_fog_path.is_empty():
		_fog_volume = get_node_or_null(ground_fog_path) as FogVolume
		if _fog_volume != null:
			_fog_mat = _fog_volume.material as FogMaterial
	time_of_day = wrapf(start_time, 0.0, 1.0)
	_apply()


func _process(delta: float) -> void:
	if auto_advance:
		advance(delta)
	else:
		_follow_ground_fog()


## Advances the cycle by `seconds` of game time and applies the new state.
## The time-of-day phase (sunrise 0.25, noon 0.5, sunset 0.75) is traversed at
## a different rate by day and by night so the day lasts `day_duration` and the
## night lasts `night_duration`.
func advance(seconds: float) -> void:
	if seconds <= 0.0 or day_duration <= 0.0 or night_duration <= 0.0:
		return
	var remaining := seconds
	# The day occupies phase 0.25..0.75 and the night 0.75..1.25 (wrapped), so
	# each step is linear up to the next sunrise/sunset boundary.
	var day_rate := 0.5 / day_duration
	var night_rate := 0.5 / night_duration
	var guard := 0
	while remaining > 0.0 and guard < 64:
		guard += 1
		var t := time_of_day
		var is_day := t >= 0.25 and t < 0.75
		var rate := day_rate if is_day else night_rate
		var boundary := 0.75 if is_day else (1.25 if t >= 0.75 else 0.25)
		var need := (boundary - t) / rate
		if remaining < need:
			time_of_day = fposmod(t + remaining * rate, 1.0)
			remaining = 0.0
		else:
			time_of_day = fposmod(boundary, 1.0)
			remaining -= need
	_apply()


## Jumps to a normalised time of day (0 midnight, 0.25 sunrise, 0.5 noon, 0.75 sunset).
func set_time_of_day(t: float) -> void:
	time_of_day = fposmod(t, 1.0)
	_apply()


## True once the night phase has properly set in (dusk has faded).
func is_night() -> bool:
	return night > 0.5


## Jumps straight to sunrise (used by "Rest until Sunrise" in a shelter).
func skip_to_sunrise() -> void:
	set_time_of_day(0.25)


## Current sun elevation above the horizon in degrees (negative at night).
func sun_altitude_deg() -> float:
	return rad_to_deg(asin(clampf(sun_direction.y, -1.0, 1.0)))


## Current moon elevation above the horizon in degrees (negative by day).
func moon_altitude_deg() -> float:
	return rad_to_deg(asin(clampf(moon_direction.y, -1.0, 1.0)))


func _apply() -> void:
	# Clamp tilts so neither orbit passes straight overhead (keeps look_at's up stable).
	var tilt := deg_to_rad(clampf(orbit_tilt_deg, 5.0, 75.0))
	var moon_tilt := deg_to_rad(clampf(orbit_tilt_deg - 14.0, 2.0, 45.0))
	var sun_angle := (time_of_day - 0.25) * TAU
	sun_direction = _orbit_dir(sun_angle, tilt)
	moon_direction = _orbit_dir(sun_angle + PI, moon_tilt)
	var sy := sun_direction.y
	var my := moon_direction.y

	daylight = smoothstep(-0.08, 0.24, sy)
	twilight = exp(-pow((sy - 0.02) / 0.16, 2.0))
	night = 1.0 - smoothstep(-0.24, -0.02, sy)
	star_intensity = 1.0 - smoothstep(-0.22, -0.04, sy)

	_apply_lights(sy, my)
	_apply_sky(sy, my)
	_apply_environment()
	_follow_ground_fog()


func _apply_lights(sy: float, my: float) -> void:
	_aim_light(_sun, sun_direction)
	sun_energy = max_sun_energy * smoothstep(-0.03, 0.20, sy) * lerpf(0.86, 1.0, smoothstep(0.10, 0.55, sy))
	_sun.light_energy = sun_energy
	_sun.light_color = sun_horizon_color.lerp(sun_day_color, smoothstep(0.02, 0.42, sy))
	_sun.visible = sun_energy > 0.002
	_sun.shadow_enabled = sun_energy > 0.05

	_aim_light(_moon, moon_direction)
	moon_energy = max_moon_energy * smoothstep(-0.03, 0.18, my)
	_moon.light_energy = moon_energy
	_moon.light_color = moon_light_color
	_moon.visible = moon_energy > 0.002
	_moon.shadow_enabled = moon_energy > 0.04


func _apply_sky(sy: float, my: float) -> void:
	var zenith := _blend_phase(zenith_night_color, zenith_day_color, zenith_dusk_color, 0.7)
	horizon_color = _blend_phase(horizon_night_color, horizon_day_color, horizon_dusk_color, 0.8)
	haze_color = _blend_phase(haze_night_color, haze_day_color, haze_dusk_color, 0.9)
	var ground := Color(horizon_color.r * 0.55, horizon_color.g * 0.56, horizon_color.b * 0.6)
	var sun_col := sun_glow_day_color.lerp(sun_glow_dusk_color, twilight)

	_sky_mat.set_shader_parameter("sun_dir", sun_direction)
	_sky_mat.set_shader_parameter("moon_dir", moon_direction)
	_sky_mat.set_shader_parameter("zenith_color", _v3(zenith))
	_sky_mat.set_shader_parameter("horizon_color", _v3(horizon_color))
	_sky_mat.set_shader_parameter("ground_color", _v3(ground))
	_sky_mat.set_shader_parameter("haze_color", _v3(haze_color))
	_sky_mat.set_shader_parameter("sun_haze_color", _v3(sun_col))
	_sky_mat.set_shader_parameter("sun_color", _v3(sun_col))
	_sky_mat.set_shader_parameter("moon_color", _v3(moon_sky_color))
	_sky_mat.set_shader_parameter("haze_strength", clampf(lerpf(0.40, 0.58, daylight) + 0.35 * twilight, 0.0, 1.0))
	_sky_mat.set_shader_parameter("sun_haze", smoothstep(-0.12, 0.06, sy))
	_sky_mat.set_shader_parameter("sun_intensity", smoothstep(-0.12, 0.01, sy))
	_sky_mat.set_shader_parameter("moon_intensity", smoothstep(-0.04, 0.12, my) * (0.35 + 0.65 * night))
	_sky_mat.set_shader_parameter("star_intensity", star_intensity)


func _apply_environment() -> void:
	var amb := ambient_night_color.lerp(ambient_day_color, daylight)
	amb = amb.lerp(ambient_dusk_color, twilight * 0.35)
	_env.ambient_light_color = amb
	# Keep a dusk floor so unlit hill faces stay shaded instead of turning solid black.
	var amb_energy := lerpf(ambient_night_energy, ambient_day_energy, daylight)
	amb_energy = maxf(amb_energy, ambient_dusk_min_energy * clampf(twilight * 1.25, 0.0, 1.0))
	_env.ambient_light_energy = amb_energy

	# Depth fog matches the dynamic horizon haze; pushed far out by day, closer by night.
	_env.fog_light_color = haze_color
	_env.fog_light_energy = lerpf(fog_night_energy, fog_day_energy, daylight)
	_env.fog_depth_begin = lerpf(16.0, fog_day_depth_begin, daylight)
	_env.fog_depth_end = lerpf(100.0, fog_day_depth_end, daylight)
	_env.fog_height_density = lerpf(0.18, 0.09, daylight) + 0.04 * twilight

	# Volumetric fog (Forward+ only; ignored by the Mobile/Compatibility renderers).
	_env.volumetric_fog_density = lerpf(volumetric_fog_night_density, volumetric_fog_day_density, daylight) \
		+ volumetric_fog_twilight_density * twilight
	_env.volumetric_fog_albedo = haze_color.lerp(Color(1.0, 1.0, 1.0), 0.35)
	_env.volumetric_fog_emission = haze_color
	_env.volumetric_fog_emission_energy = lerpf(0.22, 0.04, daylight)

	if _fog_mat != null:
		_fog_mat.density = lerpf(ground_fog_night_density, ground_fog_day_density, daylight) \
			+ ground_fog_twilight_density * twilight
		_fog_mat.albedo = haze_color
		_fog_mat.emission = Color(haze_color.r * 0.12, haze_color.g * 0.12, haze_color.b * 0.12)


func _follow_ground_fog() -> void:
	if _fog_volume == null or not is_inside_tree():
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var p := cam.global_position
	_fog_volume.global_position = Vector3(p.x, p.y - 1.15, p.z)


func _aim_light(light: DirectionalLight3D, toward_light: Vector3) -> void:
	# DirectionalLight3D shines along its local -Z axis, so +Z points at the body.
	light.basis = Basis.looking_at(-toward_light, Vector3.UP)


func _orbit_dir(angle: float, tilt: float) -> Vector3:
	return Vector3(cos(angle), sin(angle) * cos(tilt), sin(angle) * sin(tilt)).normalized()


func _blend_phase(night_c: Color, day_c: Color, dusk_c: Color, dusk_weight: float) -> Color:
	var base := night_c.lerp(day_c, daylight)
	return base.lerp(dusk_c, clampf(twilight * dusk_weight, 0.0, 1.0))


static func _v3(c: Color) -> Vector3:
	return Vector3(c.r, c.g, c.b)
