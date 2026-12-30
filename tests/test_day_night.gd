extends SceneTree
## Headless check for the day-night survival environment (scenes/world/world.tscn +
## scripts/world/day_night_cycle.gd + assets/world/day_night_sky.gdshader).
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_day_night.gd
## Exits with code 0 when every check passes, 1 otherwise.

const WORLD_SCENE := "res://scenes/world/world.tscn"

var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var world := await _test_scene_setup()
	if world != null:
		_test_cycle_timing(world)
		_test_noon(world)
		_test_sunset(world)
		_test_midnight(world)
		_test_moon_and_stars(world)
		await _test_ground_fog_follows_camera(world)
		world.queue_free()
		await _frames(2)
	_finished()


func _test_scene_setup() -> Node:
	var packed: PackedScene = load(WORLD_SCENE)
	_check(packed != null, "world scene loads")
	if packed == null:
		return null
	var world: Node = packed.instantiate()
	root.add_child(world)
	await _frames(2)

	var cycle := world.get_node_or_null("DayNightCycle") as DayNightCycle
	_check(cycle != null, "world has a DayNightCycle node")
	if cycle == null:
		return world
	cycle.auto_advance = false

	# 8-minute loop: 5-minute day and 3-minute night.
	_check(is_equal_approx(cycle.day_duration, 300.0),
		"day lasts 5 minutes (%.1f s)" % cycle.day_duration)
	_check(is_equal_approx(cycle.night_duration, 180.0),
		"night lasts 3 minutes (%.1f s)" % cycle.night_duration)
	_check(is_equal_approx(cycle.cycle_duration, 480.0),
		"cycle loops in 8 minutes (%.1f s)" % cycle.cycle_duration)
	_check(cycle.start_time > 0.69 and cycle.start_time < 0.72,
		"world starts in the golden hour (time %.3f)" % cycle.start_time)
	_check(absf(cycle.time_of_day - cycle.start_time) < 0.02,
		"cycle starts at start_time (time %.3f)" % cycle.time_of_day)

	# Sun + Moon lights.
	var sun := world.get_node_or_null("Sun") as DirectionalLight3D
	var moon := world.get_node_or_null("Moon") as DirectionalLight3D
	_check(sun != null, "world has a Sun DirectionalLight3D")
	_check(moon != null and moon != sun, "world has its own Moon DirectionalLight3D")
	if sun == null or moon == null:
		return world
	_check(sun.sky_mode == DirectionalLight3D.SKY_MODE_LIGHT_ONLY
		and moon.sky_mode == DirectionalLight3D.SKY_MODE_LIGHT_ONLY,
		"Sun and Moon only light the scene; sky bodies come from the sky shader")
	_check(sun.shadow_enabled and sun.directional_shadow_max_distance <= 50.0,
		"sun casts shadows within 50 m (%.0f m)" % sun.directional_shadow_max_distance)
	_check(sun.light_color.r > sun.light_color.g and sun.light_color.g > sun.light_color.b,
		"starting sun light is warm (%s)" % str(sun.light_color))

	# WorldEnvironment + procedural sky shader.
	var world_env := world.get_node_or_null("WorldEnvironment") as WorldEnvironment
	_check(world_env != null and world_env.environment != null, "world has a WorldEnvironment")
	if world_env == null or world_env.environment == null:
		return world
	var env := world_env.environment
	_check(env.background_mode == Environment.BG_SKY and env.sky != null, "environment renders the sky background")
	var sky_mat := env.sky.sky_material as ShaderMaterial if env.sky != null else null
	_check(sky_mat != null and sky_mat.shader != null
		and sky_mat.shader.resource_path == "res://assets/world/day_night_sky.gdshader",
		"sky uses the procedural day-night sky shader")
	_check(env.sky != null and env.sky.process_mode != Sky.PROCESS_MODE_REALTIME,
		"sky radiance cubemap is not rebuilt every frame (process_mode %d)" % (env.sky.process_mode if env.sky != null else -1))
	_check(env.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR,
		"ambient light is colour-driven so it can follow the cycle")
	_check(env.ambient_light_sky_contribution >= 0.5 and env.ambient_light_sky_contribution <= 0.7,
		"ambient light blends in the sky at dusk (sky contribution %.2f)" % env.ambient_light_sky_contribution)
	_check(env.background_energy_multiplier == 1.0 or env.background_energy_multiplier > 0.0, "sky background is visible")

	# Fog is disabled so the terrain surface stays fully visible.
	_check(not env.fog_enabled, "depth fog is disabled (surface fully visible)")
	_check(not env.volumetric_fog_enabled, "volumetric fog is disabled")
	_check(env.fog_sky_affect <= 0.2, "fog only lightly tints the sky (sky_affect %.2f)" % env.fog_sky_affect)

	var fog := world.get_node_or_null("GroundFog") as FogVolume
	_check(fog != null, "world has a ground-hugging GroundFog FogVolume")
	if fog != null:
		var fmat := fog.material as FogMaterial
		_check(fmat != null and fmat.height_falloff > 0.0,
			"GroundFog uses a FogMaterial with height falloff (%.2f)" % (fmat.height_falloff if fmat != null else 0.0))
		_check(fog.size.y < fog.size.x * 0.3 and fog.size.x >= 100.0,
			"GroundFog is a wide, low layer (%s m)" % str(fog.size))
		_check(fmat != null and fmat.density > 0.0 and fmat.density < 0.08,
			"GroundFog density stays subtle (%.3f)" % (fmat.density if fmat != null else 0.0))
		_check(fog.shape == RenderingServer.FOG_VOLUME_SHAPE_BOX, "GroundFog is a box volume")

	# The sun starts above the horizon, warm, and the moon is off.
	_check(cycle.sun_altitude_deg() > 5.0 and cycle.sun_altitude_deg() < 20.0,
		"golden-hour sun sits at a warm low angle (%.1f deg)" % cycle.sun_altitude_deg())
	_check(sun.light_energy > 1.0 and sun.visible, "afternoon sun lights the scene (energy %.2f)" % sun.light_energy)
	_check(cycle.moon_energy < 0.001 and not moon.visible, "moon is off in the afternoon")
	_check(cycle.star_intensity < 0.001, "no stars in the afternoon")
	_check(env.fog_light_color.is_equal_approx(cycle.haze_color), "starting fog colour matches the horizon haze")
	return world


func _test_cycle_timing(world: Node) -> void:
	var cycle := world.get_node("DayNightCycle") as DayNightCycle
	cycle.set_time_of_day(0.5)
	cycle.advance(75.0)
	_check(absf(cycle.time_of_day - 0.625) < 1e-4, "75 s of daylight moves noon a quarter way to sunset (%.3f)" % cycle.time_of_day)
	cycle.set_time_of_day(0.5)
	cycle.advance(150.0)
	_check(absf(cycle.time_of_day - 0.75) < 1e-4, "half the day (150 s) moves noon to sunset (%.3f)" % cycle.time_of_day)
	cycle.advance(90.0)
	_check(absf(cycle.time_of_day - 0.0) < 1e-4, "half the night (90 s) moves sunset to midnight (%.3f)" % cycle.time_of_day)
	cycle.advance(90.0)
	_check(absf(cycle.time_of_day - 0.25) < 1e-4, "the 180 s night ends at sunrise (%.3f)" % cycle.time_of_day)
	cycle.advance(300.0)
	_check(absf(cycle.time_of_day - 0.75) < 1e-4, "the 300 s day returns to sunset (%.3f)" % cycle.time_of_day)
	cycle.advance(480.0)
	_check(absf(cycle.time_of_day - 0.75) < 1e-4, "a full 480 s loop returns to the same time (%.3f)" % cycle.time_of_day)
	cycle.set_time_of_day(0.74)
	cycle.advance(60.0)
	_check(cycle.time_of_day > 0.85 and cycle.time_of_day < 0.95,
		"advance crosses sunset into night at the night rate (%.3f)" % cycle.time_of_day)
	cycle.set_time_of_day(0.99)
	cycle.advance(12.0)
	_check(cycle.time_of_day > 0.0 and cycle.time_of_day < 0.05, "advance wraps 0.99 through midnight (%.3f)" % cycle.time_of_day)
	cycle.set_time_of_day(-0.25)
	_check(absf(cycle.time_of_day - 0.75) < 1e-4, "set_time_of_day wraps negative input (%.3f)" % cycle.time_of_day)
	cycle.set_time_of_day(1.5)
	_check(absf(cycle.time_of_day - 0.5) < 1e-4, "set_time_of_day wraps input above 1 (%.3f)" % cycle.time_of_day)


func _test_noon(world: Node) -> void:
	var cycle := world.get_node("DayNightCycle") as DayNightCycle
	var env := (world.get_node("WorldEnvironment") as WorldEnvironment).environment
	var sun := world.get_node("Sun") as DirectionalLight3D
	var moon := world.get_node("Moon") as DirectionalLight3D
	var sky := env.sky.sky_material as ShaderMaterial
	cycle.set_time_of_day(0.5)

	_check(absf(cycle.sun_altitude_deg() - (90.0 - cycle.orbit_tilt_deg)) < 0.1,
		"noon sun is near its highest point (%.1f deg)" % cycle.sun_altitude_deg())
	_check(cycle.sun_direction.y > 0.8 and cycle.sun_direction.x > -0.1 and cycle.sun_direction.x < 0.1,
		"noon sun is high and roughly overhead (%s)" % str(cycle.sun_direction))
	_check(is_equal_approx(cycle.sun_energy, cycle.max_sun_energy),
		"sun reaches full energy at noon (%.2f)" % cycle.sun_energy)
	_check(sun.visible and sun.shadow_enabled and is_equal_approx(sun.light_energy, cycle.sun_energy), "noon sun is lit with shadows")
	_check(sun.light_color.r > sun.light_color.g and sun.light_color.g > sun.light_color.b,
		"noon sun stays warm (%s)" % str(sun.light_color))
	_check(sun.basis.z.dot(cycle.sun_direction) > 0.999, "sun light +Z aims at the sun direction")
	_check(-sun.basis.z.y < -0.8, "sun light shines down from above")
	_check(cycle.moon_altitude_deg() < -40.0 and cycle.moon_energy == 0.0 and not moon.visible,
		"moon is below the horizon and off at noon (%.1f deg)" % cycle.moon_altitude_deg())
	_check(not moon.shadow_enabled, "moon casts no shadows by day")
	_check(cycle.daylight == 1.0 and cycle.night == 0.0 and cycle.twilight < 0.01,
		"noon is full daylight")
	_check(cycle.star_intensity == 0.0, "no stars at noon")
	_check(env.ambient_light_energy > 0.7, "noon ambient light is bright (%.2f)" % env.ambient_light_energy)

	var sun_dir_param: Vector3 = sky.get_shader_parameter("sun_dir")
	var star_param: float = float(sky.get_shader_parameter("star_intensity"))
	_check(sun_dir_param.distance_to(cycle.sun_direction) < 1e-4, "sky shader gets the live sun direction")
	_check(float(sky.get_shader_parameter("sun_intensity")) > 0.99, "sky sun disc is visible at noon")
	_check(float(sky.get_shader_parameter("moon_intensity")) < 0.01, "sky moon disc is hidden at noon")
	_check(star_param < 0.001, "sky shader has no stars at noon")
	_check(env.fog_light_color.is_equal_approx(cycle.haze_color), "noon fog colour tracks the horizon haze")
	_check(env.volumetric_fog_density < cycle.volumetric_fog_twilight_density,
		"volumetric fog is thinner at noon than at twilight")
	_check(env.fog_depth_begin >= 40.0 and env.fog_depth_begin <= 50.0,
		"daytime depth fog starts far out (%.1f m)" % env.fog_depth_begin)
	_check(env.fog_depth_end >= 180.0 and env.fog_depth_end <= 220.0,
		"daytime depth fog ends near the far hills (%.1f m)" % env.fog_depth_end)
	_check(env.fog_depth_begin >= cycle.fog_day_depth_begin - 0.001 and env.fog_depth_end >= cycle.fog_day_depth_end - 0.001,
		"noon uses the full daytime fog range (%.0f-%.0f m)" % [env.fog_depth_begin, env.fog_depth_end])


func _test_sunset(world: Node) -> void:
	var cycle := world.get_node("DayNightCycle") as DayNightCycle
	var env := (world.get_node("WorldEnvironment") as WorldEnvironment).environment
	var sun := world.get_node("Sun") as DirectionalLight3D
	var sky := env.sky.sky_material as ShaderMaterial
	cycle.set_time_of_day(0.5)
	var noon_haze := cycle.haze_color
	var noon_fog := env.fog_light_color
	var noon_sun_col := sun.light_color
	var noon_zenith: Vector3 = sky.get_shader_parameter("zenith_color")

	cycle.set_time_of_day(0.745)
	_check(cycle.sun_altitude_deg() < 3.0 and cycle.sun_altitude_deg() > -3.0,
		"sunset puts the sun on the horizon (%.1f deg)" % cycle.sun_altitude_deg())
	_check(cycle.twilight > 0.8, "twilight peaks at sunset (%.2f)" % cycle.twilight)
	_check(sun.light_color.r >= noon_sun_col.r and sun.light_color.g < noon_sun_col.g
		and sun.light_color.b < noon_sun_col.b - 0.2,
		"sunset sun turns orange (%s)" % str(sun.light_color))
	_check(cycle.haze_color.r / maxf(cycle.haze_color.b, 0.001) > noon_haze.r / maxf(noon_haze.b, 0.001),
		"horizon haze warms up at sunset (%s vs %s)" % [str(cycle.haze_color), str(noon_haze)])
	_check(env.fog_light_color.is_equal_approx(cycle.haze_color),
		"depth fog colour follows the sunset horizon haze")
	_check(env.fog_light_color.r / maxf(env.fog_light_color.b, 0.001) > noon_fog.r / maxf(noon_fog.b, 0.001),
		"fog warms from noon to sunset")
	var dusk_zenith: Vector3 = sky.get_shader_parameter("zenith_color")
	_check(dusk_zenith.x > noon_zenith.x and dusk_zenith.z < noon_zenith.z,
		"sky zenith shifts from blue toward dusk purple")
	_check(float(sky.get_shader_parameter("sun_intensity")) > 0.5, "sun disc still glows at the horizon")
	_check(float(sky.get_shader_parameter("sun_haze")) > 0.3, "sun-side haze is active at sunset")
	_check(float(sky.get_shader_parameter("haze_strength")) >= 0.5, "horizon haze band strengthens at sunset")
	_check(env.fog_height_density > 0.15, "ground-hugging fog thickens at sunset (%.2f)" % env.fog_height_density)
	_check(env.fog_height_density <= 0.24, "sunset fog stays light enough to keep the bike clear (%.2f)" % env.fog_height_density)
	var fmat := (world.get_node("GroundFog") as FogVolume).material as FogMaterial
	_check(fmat.density > cycle.ground_fog_day_density, "ground fog volume is denser at sunset (%.3f)" % fmat.density)
	_check(fmat.density <= 0.05, "ground fog volume stays subtle at sunset (%.3f)" % fmat.density)
	_check(env.volumetric_fog_density > cycle.volumetric_fog_day_density,
		"volumetric fog thickens at sunset/twilight (%.3f)" % env.volumetric_fog_density)
	_check(env.volumetric_fog_density < 0.04, "volumetric fog stays subtle at sunset (%.3f)" % env.volumetric_fog_density)

	# Unlit hill faces keep shading at sunset: ambient holds a floor with a warm purple-orange tint.
	var amb_col := env.ambient_light_color
	var amb_lum: float = (amb_col.r * 0.2126 + amb_col.g * 0.7152 + amb_col.b * 0.0722) * env.ambient_light_energy
	_check(env.ambient_light_energy >= 0.28 and env.ambient_light_energy <= 1.0,
		"sunset ambient energy holds a readable level (%.2f)" % env.ambient_light_energy)
	_check(amb_lum > 0.2, "sunset ambient carries real light onto unlit hills (luminance %.2f)" % amb_lum)
	_check(amb_col.r > amb_col.g + 0.05 and amb_col.b > amb_col.g,
		"sunset ambient tint is warm purple-orange (%s)" % str(amb_col))
	# Even if night ambient is dialled right down, the dusk floor must hold.
	var saved_night_energy := cycle.ambient_night_energy
	cycle.ambient_night_energy = 0.0
	cycle.set_time_of_day(0.75)
	_check(env.ambient_light_energy >= cycle.ambient_dusk_min_energy - 0.0001 and env.ambient_light_energy >= 0.28,
		"dusk ambient never drops below its floor %.2f (%.2f)" % [cycle.ambient_dusk_min_energy, env.ambient_light_energy])
	_check(cycle.ambient_dusk_min_energy >= 0.28 and cycle.ambient_dusk_min_energy <= 0.35,
		"dusk ambient floor sits in 0.28-0.35 (%.2f)" % cycle.ambient_dusk_min_energy)
	cycle.ambient_night_energy = saved_night_energy

	# Sunrise (0.25) is on the opposite side of the sky with a warm low sun.
	cycle.set_time_of_day(0.25)
	_check(absf(cycle.sun_altitude_deg()) < 0.5 and cycle.sun_direction.x > 0.9,
		"sunrise happens on the +X horizon (%.1f deg, dir %s)" % [cycle.sun_altitude_deg(), str(cycle.sun_direction)])
	_check(cycle.twilight > 0.9, "sunrise has full twilight warmth")
	_check(sun.light_energy > 0.0 and sun.light_energy < cycle.max_sun_energy * 0.25,
		"low sun is gentle at sunrise (energy %.2f)" % sun.light_energy)


func _test_midnight(world: Node) -> void:
	var cycle := world.get_node("DayNightCycle") as DayNightCycle
	var env := (world.get_node("WorldEnvironment") as WorldEnvironment).environment
	var sun := world.get_node("Sun") as DirectionalLight3D
	var moon := world.get_node("Moon") as DirectionalLight3D
	var sky := env.sky.sky_material as ShaderMaterial
	cycle.set_time_of_day(0.5)
	var day_ambient_lum := _ambient_luminance(env)
	var day_fog_energy := env.fog_light_energy
	var day_fog_col := env.fog_light_color
	var day_zenith: Vector3 = sky.get_shader_parameter("zenith_color")

	cycle.set_time_of_day(0.0)
	_check(cycle.sun_altitude_deg() < -50.0, "sun is far below the horizon at midnight (%.1f deg)" % cycle.sun_altitude_deg())
	_check(cycle.sun_energy == 0.0 and not sun.visible and not sun.shadow_enabled,
		"sun is off and casts no shadows at midnight")
	_check(cycle.night > 0.99 and cycle.daylight == 0.0 and cycle.twilight < 0.01,
		"midnight is deep night")
	_check(cycle.star_intensity > 0.99, "stars are fully visible at midnight (%.2f)" % cycle.star_intensity)
	_check(absf(float(sky.get_shader_parameter("star_intensity")) - cycle.star_intensity) < 1e-4,
		"sky shader receives the star intensity")
	_check(float(sky.get_shader_parameter("sun_intensity")) < 0.01, "sun disc is hidden at midnight")
	_check(sky.get_shader_parameter("sun_dir") is Vector3
		and (sky.get_shader_parameter("sun_dir") as Vector3).distance_to(cycle.sun_direction) < 1e-4,
		"sky sun direction follows the sun below the horizon")

	var night_zenith: Vector3 = sky.get_shader_parameter("zenith_color")
	_check(night_zenith.length() < day_zenith.length() * 0.25,
		"night sky zenith is much darker than daytime (%s)" % str(night_zenith))
	var night_ambient_lum := _ambient_luminance(env)
	_check(night_ambient_lum < day_ambient_lum * 0.65 and night_ambient_lum > day_ambient_lum * 0.35,
		"night ambient stays at about half daytime brightness for readable riding (%.2f vs %.2f)" % [night_ambient_lum, day_ambient_lum])
	_check(env.ambient_light_color.b > env.ambient_light_color.r,
		"night ambient light is cool blue (%s)" % str(env.ambient_light_color))
	_check(env.ambient_light_energy >= 0.35 and night_ambient_lum > 0.2,
		"night ambient carries enough light to ride (energy %.2f, luminance %.2f)" % [env.ambient_light_energy, night_ambient_lum])
	_check(env.fog_light_energy < day_fog_energy, "fog dims at night (%.2f vs %.2f)" % [env.fog_light_energy, day_fog_energy])
	_check(env.fog_light_color.get_luminance() < day_fog_col.get_luminance(),
		"night fog colour is darker than day fog")
	_check(env.fog_light_color.b > env.fog_light_color.r, "night fog colour is cool blue (%s)" % str(env.fog_light_color))
	_check(env.fog_light_color.is_equal_approx(cycle.haze_color), "night fog colour matches the moonlight haze")
	_check(env.volumetric_fog_emission_energy > 0.1, "volumetric fog keeps a faint moonlit glow at night")
	_check(env.fog_depth_begin <= 20.0 and env.fog_depth_end <= 110.0,
		"night fog range stays close and readable (%.0f-%.0f m)" % [env.fog_depth_begin, env.fog_depth_end])


func _test_moon_and_stars(world: Node) -> void:
	var cycle := world.get_node("DayNightCycle") as DayNightCycle
	var env := (world.get_node("WorldEnvironment") as WorldEnvironment).environment
	var sun := world.get_node("Sun") as DirectionalLight3D
	var moon := world.get_node("Moon") as DirectionalLight3D
	var sky := env.sky.sky_material as ShaderMaterial

	cycle.set_time_of_day(0.0)
	_check(cycle.sun_direction.dot(cycle.moon_direction) < -0.95, "moon rides opposite the sun")
	_check(cycle.moon_altitude_deg() > 40.0, "moon is high at midnight (%.1f deg)" % cycle.moon_altitude_deg())
	_check(is_equal_approx(cycle.moon_energy, cycle.max_moon_energy) and moon.visible,
		"moon reaches full soft energy at midnight (%.2f)" % cycle.moon_energy)
	_check(moon.light_color.b > moon.light_color.r and moon.light_color.b > 0.9,
		"moonlight is cool blue (%s)" % str(moon.light_color))
	_check(cycle.moon_energy < cycle.max_sun_energy * 0.4, "moonlight is much softer than sunlight")
	_check(moon.shadow_enabled and moon.directional_shadow_max_distance <= 40.0,
		"moon casts soft shadows at night (%.0f m)" % moon.directional_shadow_max_distance)
	_check(moon.basis.z.dot(cycle.moon_direction) > 0.999, "moon light +Z aims at the moon direction")
	_check(-moon.basis.z.y < -0.5, "moonlight shines down from above")
	_check((sky.get_shader_parameter("moon_dir") as Vector3).distance_to(cycle.moon_direction) < 1e-4,
		"sky shader gets the live moon direction")
	_check(float(sky.get_shader_parameter("moon_intensity")) > 0.5,
		"moon disc and halo are drawn in the night sky (%.2f)" % float(sky.get_shader_parameter("moon_intensity")))
	var mcol: Vector3 = sky.get_shader_parameter("moon_color")
	_check(mcol.z > mcol.x and mcol.z > 0.9, "sky moon is a soft cool white (%s)" % str(mcol))

	# Stars fade out before sunrise and stay off through the day.
	cycle.set_time_of_day(0.5)
	_check(cycle.star_intensity == 0.0, "stars fade out completely by day")
	cycle.set_time_of_day(0.27)
	_check(cycle.star_intensity == 0.0, "stars are gone shortly after sunrise")
	cycle.set_time_of_day(0.90)
	var late_night_stars := cycle.star_intensity
	cycle.set_time_of_day(0.25)
	_check(late_night_stars > 0.09 and cycle.star_intensity < 0.05,
		"stars fade from night toward sunrise (%.2f -> %.2f)" % [late_night_stars, cycle.star_intensity])

	# Moon fades out as the sun rises; the two lights hand over smoothly.
	cycle.set_time_of_day(0.22)
	var dawn_moon := cycle.moon_energy
	cycle.set_time_of_day(0.26)
	_check(dawn_moon > 0.0 and cycle.moon_energy == 0.0,
		"moonlight hands over to the sun around sunrise (%.2f -> %.2f)" % [dawn_moon, cycle.moon_energy])
	cycle.set_time_of_day(0.7)
	_check(cycle.sun_energy > 0.3 and cycle.moon_energy < 0.02,
		"late-afternoon sun is up while the moon is nearly off (%.2f / %.2f)" % [cycle.sun_energy, cycle.moon_energy])
	_check(sun.visible and cycle.sun_direction.y < 0.3, "late-afternoon sun is low but still lighting")

	# Extreme orbit tilts still produce a valid, upright light basis.
	for tilt in [0.0, 5.0, 90.0]:
		cycle.orbit_tilt_deg = tilt
		cycle.set_time_of_day(0.5)
		var sun_ok := sun.basis.y.length() > 0.99 and not is_nan(sun.basis.z.x) \
			and cycle.sun_direction.y > 0.0 and sun.basis.z.dot(cycle.sun_direction) > 0.999
		cycle.set_time_of_day(0.0)
		var moon_ok := moon.basis.y.length() > 0.99 and not is_nan(moon.basis.z.x) \
			and cycle.moon_direction.y > 0.0 and moon.basis.z.dot(cycle.moon_direction) > 0.999
		_check(sun_ok and moon_ok,
			"orbit tilt %d deg keeps sun/moon directions and light bases valid" % int(tilt))
	cycle.orbit_tilt_deg = 32.0


func _test_ground_fog_follows_camera(world: Node) -> void:
	var cycle := world.get_node("DayNightCycle") as DayNightCycle
	var fog := world.get_node("GroundFog") as FogVolume
	var cam := root.get_viewport().get_camera_3d()
	_check(cam != null, "world has an active camera")
	if cam == null:
		return
	cycle.set_time_of_day(0.64)
	await _frames(2)
	var p := cam.global_position
	var f := fog.global_position
	_check(absf(f.x - p.x) < 0.01 and absf(f.z - p.z) < 0.01,
		"ground fog layer stays centred on the camera (%s vs %s)" % [str(f), str(p)])
	_check(f.y < p.y and p.y - f.y > 0.5 and p.y - f.y < 3.0,
		"ground fog layer sits just below the camera (offset %.2f m)" % (p.y - f.y))
	var top := fog.global_position.y + fog.size.y * 0.5
	_check(top > p.y and top < p.y + 12.0, "ground fog layer reaches a few metres above the camera (top %.2f vs %.2f)" % [top, p.y])

	# Auto-advance moves time forward at 1 / cycle_duration per second.
	cycle.auto_advance = true
	var before := cycle.time_of_day
	for i in 30:
		await process_frame
	cycle.auto_advance = false
	_check(cycle.time_of_day > before and cycle.time_of_day - before < 0.05,
		"auto_advance slowly moves the cycle forward (%.5f -> %.5f)" % [before, cycle.time_of_day])


func _ambient_luminance(env: Environment) -> float:
	var c := env.ambient_light_color
	return (c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722) * env.ambient_light_energy


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if ok:
		print("  PASS  %s" % label)
	else:
		print("  FAIL  %s" % label)
		_failed.append(label)


func _finished() -> void:
	print("")
	if _failed.is_empty():
		print("ALL %d CHECKS PASSED" % _checks)
		quit(0)
	else:
		print("%d of %d CHECKS FAILED:" % [_failed.size(), _checks])
		for f in _failed:
			print("  - %s" % f)
		quit(1)
