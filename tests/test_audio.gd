extends SceneTree
## Headless check for Phase D audio: bus layout, audio assets, the AudioManager
## autoload, bike layers driven by telemetry, day/night/picker music and
## ambience crossfades, stream proximity, UI taps and event one-shots.
## Run from the project folder:
##   godot --headless --path . -s res://tests/test_audio.gd
## Exits with code 0 when every check passes, 1 otherwise.

const SCENE_PATH := "res://scenes/world/world.tscn"
const BUS_LAYOUT_PATH := "res://assets/audio/default_bus_layout.tres"

var _audio: AudioManager
var _world: Node3D
var _terrain: TerrainGenerator
var _bike: Bike
var _player: Player
var _hud: Hud
var _cycle: DayNightCycle
var _events: Array[String] = []
var _checks: int = 0
var _failed: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_audio = root.get_node_or_null("Audio") as AudioManager
	_check(_audio != null, "Audio autoload is available")
	if _audio == null:
		_finished()
		return
	_audio.set_process(false)
	_audio.sfx_played.connect(_on_sfx_played)
	_test_buses_and_layout()
	_test_asset_files()
	_test_sfx_api()
	_test_footstep_mapping()
	_test_bike_audio_mapping()
	await _test_world_integration()
	_finished()


func _on_sfx_played(sfx_name: String) -> void:
	_events.append(sfx_name)


# ---------------------------------------------------------------------------
# Buses and assets
# ---------------------------------------------------------------------------
func _test_buses_and_layout() -> void:
	_check(ProjectSettings.get_setting("audio/buses/default_bus_layout", "") == BUS_LAYOUT_PATH,
		"project bus layout points at assets/audio/default_bus_layout.tres")
	_check(ResourceLoader.exists(BUS_LAYOUT_PATH), "audio bus layout resource exists")
	_check(load(BUS_LAYOUT_PATH) is AudioBusLayout, "audio bus layout loads as AudioBusLayout")
	_check(AudioServer.get_bus_index("Master") == 0, "Master bus is bus 0")
	for bus_name: String in ["Music", "SFX", "Ambient"]:
		var idx := AudioServer.get_bus_index(bus_name)
		_check(idx >= 0, "bus '%s' exists" % bus_name)
		if idx >= 0:
			_check(AudioServer.get_bus_send(idx) == &"Master", "bus '%s' sends to Master" % bus_name)
			_check(not AudioServer.is_bus_mute(idx) and not AudioServer.is_bus_solo(idx),
				"bus '%s' is audible (no mute/solo)" % bus_name)
	_check(AudioServer.get_bus_index("Music") != AudioServer.get_bus_index("SFX")
		and AudioServer.get_bus_index("SFX") != AudioServer.get_bus_index("Ambient"),
		"Music, SFX and Ambient are separate buses")
	# No mute button / persistent mute: phone volume controls everything.
	var layout := load(BUS_LAYOUT_PATH) as AudioBusLayout
	_check(layout != null, "bus layout resource loaded")
	_check(AudioServer.is_bus_mute(0) == false, "Master bus is not muted")
	_check(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("SFX")) > -40.0,
		"SFX bus is at a normal listening level")
	# The autoload created one player per named bed/loop.
	for key: String in ["day", "night", "picker"]:
		_check(_audio.get_node_or_null("Music_" + key) is AudioStreamPlayer,
			"pre-built music player Music_%s exists" % key)
	for key: String in ["birds", "wind", "crickets", "stream"]:
		_check(_audio.get_node_or_null("Ambience_" + key) is AudioStreamPlayer,
			"pre-built ambience player Ambience_%s exists" % key)
	for key: String in AudioManager.LOOP_KEYS:
		_check(_audio.get_node_or_null("Bike_" + key) is AudioStreamPlayer,
			"pre-built bike loop player Bike_%s exists" % key)


func _test_asset_files() -> void:
	for sfx_name: String in AudioManager.SFX_FILES:
		var file := str(AudioManager.SFX_FILES[sfx_name])
		var path := AudioManager.SFX_DIR + file
		_check(ResourceLoader.exists(path), "SFX file exists: %s" % file)
		var stream := load(path) as AudioStream
		_check(stream is AudioStreamWAV, "SFX loads as WAV: %s" % file)
		if stream != null:
			_check(stream.get_length() > 0.03, "SFX has audio: %s (%.2fs)" % [file, stream.get_length()])
	for variant_name: String in AudioManager.SFX_VARIANTS:
		var files: Array = AudioManager.SFX_VARIANTS[variant_name]
		_check(files.size() >= 2, "%s has multiple variant samples" % variant_name)
		for file_v: Variant in files:
			var file := str(file_v)
			var path := AudioManager.SFX_DIR + file
			_check(ResourceLoader.exists(path), "SFX variant exists: %s" % file)
			var stream := load(path) as AudioStream
			_check(stream is AudioStreamWAV and stream.get_length() > 0.05,
				"SFX variant loads as WAV: %s" % file)
	for loop_name: String in AudioManager.LOOP_FILES:
		var file := str(AudioManager.LOOP_FILES[loop_name])
		var path := AudioManager.SFX_DIR + file
		_check(ResourceLoader.exists(path), "loop file exists: %s" % file)
		var stream := load(path) as AudioStream
		_check(stream is AudioStreamWAV, "loop loads as WAV: %s" % file)
		if stream != null:
			_check(stream.get_length() >= 1.0, "loop is seam-friendly length: %s (%.2fs)" % [file, stream.get_length()])
	for key: String in AudioManager.MUSIC_FILES:
		var file := str(AudioManager.MUSIC_FILES[key])
		var path := AudioManager.MUSIC_DIR + file
		_check(ResourceLoader.exists(path), "music file exists: %s" % file)
		var stream := load(path) as AudioStreamOggVorbis
		_check(stream != null, "music loads as OGG Vorbis: %s" % file)
		if stream != null:
			_check(stream.get_length() >= 20.0, "music loop is a full phrase: %s (%.1fs)" % [file, stream.get_length()])
	for key: String in AudioManager.AMBIENCE_FILES:
		var file := str(AudioManager.AMBIENCE_FILES[key])
		var path := AudioManager.AMBIENCE_DIR + file
		_check(ResourceLoader.exists(path), "ambience file exists: %s" % file)
		var stream := load(path) as AudioStreamOggVorbis
		_check(stream != null, "ambience loads as OGG Vorbis: %s" % file)
		if stream != null:
			_check(stream.get_length() >= 10.0, "ambience loop is long enough: %s (%.1fs)" % [file, stream.get_length()])


# ---------------------------------------------------------------------------
# One-shot API and loop flags
# ---------------------------------------------------------------------------
func _test_sfx_api() -> void:
	for sfx_name: String in AudioManager.SFX_FILES:
		_check(_audio.has_sfx(sfx_name), "has_sfx('%s')" % sfx_name)
	for variant_name: String in AudioManager.SFX_VARIANTS:
		_check(_audio.has_sfx(variant_name), "has_sfx('%s')" % variant_name)
	_check(not _audio.has_sfx("no_such_sound"), "unknown SFX is rejected")

	_events.clear()
	var p0 := _audio.get_node("Sfx00") as AudioStreamPlayer
	_check(_audio.play_sfx("ui_tap"), "play_sfx('ui_tap') succeeds")
	_check(_events == ["ui_tap"], "play_sfx emits sfx_played once")
	_check(p0.playing, "one-shot player is playing after play_sfx")
	var shot := p0.stream as AudioStreamWAV
	_check(shot != null and shot.loop_mode == AudioStreamWAV.LOOP_DISABLED,
		"one-shot WAV is NOT looped (plays once)")
	_check(p0.bus == &"SFX", "one-shot plays on the SFX bus")

	_events.clear()
	_check(not _audio.play_sfx("no_such_sound"), "play_sfx(unknown) returns false")
	_check(_events.is_empty(), "play_sfx(unknown) does not emit or play")

	# Pool cycles through the pre-built players without allocating new ones.
	var before_children := _audio.get_child_count()
	for i in AudioManager.SFX_POOL_SIZE * 2:
		_audio.play_sfx("gear_click")
	_check(_audio.get_child_count() == before_children, "SFX pool reuses its players (no growth)")
	_check(_events.count("gear_click") == AudioManager.SFX_POOL_SIZE * 2,
		"pooled SFX all emit sfx_played")

	# Loop resources are flagged at runtime, not via hand-edited .import files.
	var loop_stream := _audio._stream("tire_grass.wav", true) as AudioStreamWAV
	_check(loop_stream != null and loop_stream.loop_mode == AudioStreamWAV.LOOP_FORWARD,
		"loop WAV is prepared with LOOP_FORWARD")
	_check(loop_stream != null and loop_stream.loop_end >= 40000,
		"loop WAV loop_end covers the sample (%s)" % (str(loop_stream.loop_end) if loop_stream != null else "null"))
	var music_stream := _audio._stream("music_day.ogg", true) as AudioStreamOggVorbis
	_check(music_stream != null and music_stream.loop, "music OGG is prepared with loop = true")
	var amb_stream := _audio._stream("night_crickets.ogg", true) as AudioStreamOggVorbis
	_check(amb_stream != null and amb_stream.loop, "ambience OGG is prepared with loop = true")
	# Getting the one-shot resource again must not have been flipped to looping.
	var again := _audio._stream("ui_tap.wav") as AudioStreamWAV
	_check(again != null and again.loop_mode == AudioStreamWAV.LOOP_DISABLED,
		"loading the same one-shot again keeps loop disabled")


func _test_footstep_mapping() -> void:
	_events.clear()
	_check(_audio.play_footstep("grass", false), "play_footstep(grass) succeeds")
	_check(_audio.play_footstep("road", false), "play_footstep(road) succeeds")
	_check(_audio.play_footstep("mud", false), "play_footstep(mud) succeeds")
	_check(_audio.play_footstep("other", false), "play_footstep(other) falls back to grass")
	_check(_audio.play_footstep("grass", true), "play_footstep(wading) succeeds")
	_check(_events == ["footstep_grass", "footstep_road", "footstep_mud", "footstep_grass", "wade_splash"],
		"footsteps map surface to variant set and wading to splash (%s)" % str(_events))


# ---------------------------------------------------------------------------
# Bike telemetry -> loop targets (pure mapping)
# ---------------------------------------------------------------------------
func _telemetry(overrides: Dictionary = {}) -> Dictionary:
	var t := {
		"ridden": true,
		"forward_speed": 6.0,
		"speed": 6.0,
		"grounded": true,
		"surface": "grass",
		"cadence_rpm": 60.0,
		"front_brake": 0.0,
		"rear_brake": 0.0,
	}
	for key: Variant in overrides:
		t[key] = overrides[key]
	return t


func _test_bike_audio_mapping() -> void:
	# Parked / not ridden: every layer is silent.
	var parked := _audio.bike_audio_targets(_telemetry({"ridden": false}))
	_check(_all_zero(parked["gains"]), "parked bike has all bike loop gains at zero")

	# Surface picks exactly one tire layer.
	var grass := _audio.bike_audio_targets(_telemetry({"surface": "grass"}))
	var road := _audio.bike_audio_targets(_telemetry({"surface": "road"}))
	var mud := _audio.bike_audio_targets(_telemetry({"surface": "mud"}))
	_check(grass["gains"]["tire_grass"] > 0.0 and grass["gains"]["tire_road"] == 0.0
		and grass["gains"]["tire_mud"] == 0.0, "grass surface drives only the grass tire layer")
	_check(road["gains"]["tire_road"] > 0.0 and road["gains"]["tire_grass"] == 0.0
		and road["gains"]["tire_mud"] == 0.0, "road surface drives only the road tire layer")
	_check(mud["gains"]["tire_mud"] > 0.0 and mud["gains"]["tire_grass"] == 0.0
		and mud["gains"]["tire_road"] == 0.0, "mud surface drives only the mud tire layer")
	_check(mud["gains"]["tire_mud"] > road["gains"]["tire_mud"],
		"mud tire roll is louder than road at the same speed")

	# Speed scaling: faster = louder and higher pitch; stopped = silent.
	var slow := _audio.bike_audio_targets(_telemetry({"speed": 2.0, "forward_speed": 2.0, "cadence_rpm": 0.0}))
	var fast := _audio.bike_audio_targets(_telemetry({"speed": 12.0, "forward_speed": 12.0, "cadence_rpm": 0.0}))
	var stopped := _audio.bike_audio_targets(_telemetry({"speed": 0.0, "forward_speed": 0.0, "cadence_rpm": 0.0}))
	_check(fast["gains"]["tire_grass"] > slow["gains"]["tire_grass"] and fast["gains"]["tire_grass"] > 0.0,
		"tire gain grows with speed")
	_check(fast["pitches"]["tire_grass"] > slow["pitches"]["tire_grass"],
		"tire roll pitch rises with speed")
	_check(fast["gains"]["wind"] > slow["gains"]["wind"] and slow["gains"]["wind"] >= 0.0,
		"wind gain grows with speed (faster than linear near top speed)")
	_check(fast["pitches"]["wind"] > slow["pitches"]["wind"], "wind pitch rises with speed")
	_check(_all_zero(stopped["gains"]), "stopped bike with no pedalling is silent")

	# Airborne: tires stop, wind continues.
	var air := _audio.bike_audio_targets(_telemetry({"grounded": false, "speed": 8.0, "forward_speed": 8.0, "cadence_rpm": 0.0}))
	_check(air["gains"]["tire_grass"] == 0.0 and air["gains"]["tire_road"] == 0.0 and air["gains"]["tire_mud"] == 0.0,
		"airborne bike has no tire roll")
	_check(air["gains"]["wind"] > 0.0, "airborne bike still has wind")

	# Chain whir follows cadence only (coasting is silent).
	var coast := _audio.bike_audio_targets(_telemetry({"cadence_rpm": 0.0}))
	var low_cad := _audio.bike_audio_targets(_telemetry({"cadence_rpm": 35.0}))
	var high_cad := _audio.bike_audio_targets(_telemetry({"cadence_rpm": 100.0}))
	_check(coast["gains"]["chain"] == 0.0, "coasting has no chain whir")
	_check(high_cad["gains"]["chain"] > low_cad["gains"]["chain"] and low_cad["gains"]["chain"] > 0.0,
		"chain whir grows with cadence")
	_check(high_cad["pitches"]["chain"] > low_cad["pitches"]["chain"], "chain pitch rises with cadence")

	# Brakes need pressure and rolling speed.
	var braking := _audio.bike_audio_targets(_telemetry({"front_brake": 0.8, "speed": 5.0, "forward_speed": 5.0}))
	var rear_braking := _audio.bike_audio_targets(_telemetry({"rear_brake": 0.8, "speed": 5.0, "forward_speed": 5.0}))
	var braking_stopped := _audio.bike_audio_targets(_telemetry({"front_brake": 1.0, "speed": 0.1, "forward_speed": 0.1}))
	_check(braking["gains"]["brake"] > 0.0, "front brake at speed drives brake scrub")
	_check(rear_braking["gains"]["brake"] > 0.0, "rear brake at speed drives brake scrub")
	_check(braking["pitches"]["brake"] > 1.0, "brake scrub pitch rises with brake pressure")
	_check(braking_stopped["gains"]["brake"] == 0.0, "brake held at standstill has no scrub")


func _all_zero(dict: Dictionary) -> bool:
	for key: Variant in dict:
		if absf(float(dict[key])) > 1e-6:
			return false
	return true


# ---------------------------------------------------------------------------
# World integration: music/ambience, stream, bike loops, events, UI
# ---------------------------------------------------------------------------
func _test_world_integration() -> void:
	_world = (load(SCENE_PATH) as PackedScene).instantiate()
	(_world.get_node("TerrainGenerator") as TerrainGenerator).terrain_seed = 424242
	root.add_child(_world)
	await _frames(3)
	_terrain = _world.get_node("TerrainGenerator") as TerrainGenerator
	_bike = _world.get_node("Bike") as Bike
	_player = _world.get_node("Player") as Player
	_hud = _world.get_node("HUD/Hud") as Hud
	_cycle = _world.get_node("DayNightCycle") as DayNightCycle
	_cycle.auto_advance = false
	await _wait(0.4)
	_check(_bike.get_tree().get_first_node_in_group("bike") == _bike, "AudioManager finds the world Bike")

	await _test_music_and_ambience()
	_test_bike_audio_in_world()
	await _test_stream_proximity()
	await _test_event_sounds()
	await _test_ui_and_no_mute()

	_world.queue_free()
	await _frames(3)


func _test_music_and_ambience() -> void:
	# Opening picker: softer picker loop only, day/night music silent.
	_cycle.set_time_of_day(0.5)
	_check(_hud.is_bike_picker_open(), "bike picker is open at launch")
	_audio.advance_audio(3.0)
	_check(_audio.music_mode() == "picker", "music mode is picker while choosing a bike")
	var mg := _audio.music_gains()
	_check(mg["picker"] > 0.99 and mg["day"] < 0.01 and mg["night"] < 0.01,
		"picker music is at full gain and day/night loops are silent (%s)" % str(mg))
	var picker_p := _audio.get_node("Music_picker") as AudioStreamPlayer
	var day_p := _audio.get_node("Music_day") as AudioStreamPlayer
	var night_p := _audio.get_node("Music_night") as AudioStreamPlayer
	_check(picker_p.playing and picker_p.bus == &"Music", "picker music plays on the Music bus")
	var picker_stream := picker_p.stream as AudioStreamOggVorbis
	_check(picker_stream != null and picker_stream.loop, "picker music loops seamlessly")
	_check(not day_p.playing and not night_p.playing, "day/night music players stay stopped while picker is open")
	_check(absf(picker_p.volume_db - linear_to_db(AudioManager.MUSIC_LEVELS["picker"])) < 0.05,
		"picker music sits at its softer mix level (%.1f dB)" % picker_p.volume_db)

	# Confirming the picker plays the select cue and hands over to day music.
	_events.clear()
	_check(_hud.choose_bike(BikeVariants.GRAVEL), "bike picker confirms a choice")
	await _frames(1)
	_check(not _hud.is_bike_picker_open(), "picker closes after confirming")
	_check(_events.has("bike_select"), "confirming the picker plays bike_select")
	_check(_bike.get_variant_id() == BikeVariants.GRAVEL, "chosen bike is applied")
	_bike.set_variant(BikeVariants.MTB)
	_events.clear()

	# Day: day music + day ambience beds fade in; night beds stay silent.
	_cycle.set_time_of_day(0.5)
	_audio.advance_audio(3.0)
	_check(_audio.music_mode() == "day", "music mode is day at noon")
	mg = _audio.music_gains()
	_check(mg["day"] > 0.99 and mg["night"] < 0.01 and mg["picker"] < 0.01,
		"noon fades in day music and fades out night/picker (%s)" % str(mg))
	_check(day_p.playing and day_p.bus == &"Music", "day music plays on the Music bus")
	var day_stream := day_p.stream as AudioStreamOggVorbis
	_check(day_stream != null and day_stream.loop, "day music loops")
	_check(not night_p.playing and not picker_p.playing, "night and picker music are stopped during the day")
	var ag := _audio.ambience_gains()
	_check(ag["birds"] > 0.99 and ag["wind"] > 0.99 and ag["crickets"] < 0.01,
		"day ambience plays birds + wind and silences crickets (%s)" % str(ag))
	var birds_p := _audio.get_node("Ambience_birds") as AudioStreamPlayer
	var wind_p := _audio.get_node("Ambience_wind") as AudioStreamPlayer
	var crickets_p := _audio.get_node("Ambience_crickets") as AudioStreamPlayer
	_check(birds_p.playing and birds_p.bus == &"Ambient", "day birds play on the Ambient bus")
	_check(wind_p.playing and wind_p.bus == &"Ambient", "day wind plays on the Ambient bus")
	_check(not crickets_p.playing, "night crickets are stopped during the day")
	var bird_stream := birds_p.stream as AudioStreamOggVorbis
	var wind_stream := wind_p.stream as AudioStreamOggVorbis
	_check(bird_stream != null and bird_stream.loop and wind_stream != null and wind_stream.loop,
		"birds and wind ambience beds loop")

	# Night: night music + crickets, day beds fade out.
	_cycle.set_time_of_day(0.0)
	_check(_cycle.is_night(), "midnight is night")
	_audio.advance_audio(3.0)
	_check(_audio.music_mode() == "night", "music mode is night at midnight")
	mg = _audio.music_gains()
	_check(mg["night"] > 0.99 and mg["day"] < 0.01 and mg["picker"] < 0.01,
		"midnight fades in night music and fades out day/picker (%s)" % str(mg))
	_check(night_p.playing and not day_p.playing, "night music replaces day music")
	var night_stream := night_p.stream as AudioStreamOggVorbis
	_check(night_stream != null and night_stream.loop, "night music loops")
	ag = _audio.ambience_gains()
	_check(ag["crickets"] > 0.99 and ag["birds"] < 0.01 and ag["wind"] < 0.01,
		"night ambience plays crickets only (%s)" % str(ag))
	_check(crickets_p.playing and not birds_p.playing and not wind_p.playing,
		"crickets replace birds and wind at night")
	var cricket_stream := crickets_p.stream as AudioStreamOggVorbis
	_check(cricket_stream != null and cricket_stream.loop, "crickets loop")

	# Seamless crossfade: partway through the dusk transition both loops are audible.
	_cycle.set_time_of_day(0.5)
	_audio.advance_audio(1.25)
	mg = _audio.music_gains()
	_check(mg["day"] > 0.2 and mg["day"] < 0.8 and mg["night"] > 0.2 and mg["night"] < 0.8,
		"day/night music crossfades through an overlap (%s)" % str(mg))
	_check(day_p.playing and night_p.playing, "both music players are running mid-crossfade")
	_audio.advance_audio(3.0)
	_check(_audio.music_gains()["day"] > 0.99 and not night_p.playing,
		"day music completes the crossfade and stops the night loop")


func _test_bike_audio_in_world() -> void:
	# advance_audio connected to the real Bike's gear + hard-impact signals.
	_audio.advance_audio(0.016)
	var gear_before := _bike.current_gear()
	var delta := 1 if gear_before < _bike.gear_max_speeds.size() else -1
	_events.clear()
	var gear_after := _bike.shift_gear(delta)
	_check(gear_after != gear_before, "test shifts to a different gear")
	_check(_events.has("gear_click"), "gear_changed plays the gear click one-shot")
	_bike.shift_gear(-delta)
	_events.clear()
	_bike.hard_impact.emit(8.0)
	_check(_events.has("impact"), "Bike.hard_impact plays the impact thud")
	_bike.reset_parts()

	# Real Bike telemetry dictionary feeds the bike loops through update_bike_audio.
	var fake := _bike.get_telemetry()
	_check(fake.has("surface") and fake.has("cadence_rpm") and fake.has("front_brake")
		and fake.has("forward_speed") and fake.has("ridden"), "Bike telemetry carries the fields audio reads")
	fake["ridden"] = true
	fake["grounded"] = true
	fake["speed"] = 7.0
	fake["forward_speed"] = 7.0
	fake["surface"] = "road"
	fake["cadence_rpm"] = 70.0
	fake["front_brake"] = 0.0
	fake["rear_brake"] = 0.0
	_audio.update_bike_audio(fake, 0.2)
	var gains := _audio.bike_loop_gains()
	_check(gains["tire_road"] > 0.1 and gains["tire_grass"] == 0.0
		and gains["chain"] > 0.0 and gains["wind"] > 0.0 and gains["brake"] == 0.0,
		"riding on road drives road tires, chain and wind but not brakes (%s)" % str(gains))
	var road_p := _audio.get_node("Bike_tire_road") as AudioStreamPlayer
	var grass_p := _audio.get_node("Bike_tire_grass") as AudioStreamPlayer
	_check(road_p.playing and road_p.bus == &"SFX", "road tire loop player is running on SFX bus")
	var road_stream := road_p.stream as AudioStreamWAV
	_check(road_stream != null and road_stream.loop_mode == AudioStreamWAV.LOOP_FORWARD,
		"road tire loop is flagged LOOP_FORWARD")
	_check(absf(road_p.volume_db - linear_to_db(gains["tire_road"])) < 0.05,
		"tire loop volume matches its gain")
	_check(not grass_p.playing, "unused surface layer is silent")

	# Switching to mud + brakes swaps layers and fades out the old one.
	fake["surface"] = "mud"
	fake["front_brake"] = 0.9
	_audio.update_bike_audio(fake, 0.2)
	gains = _audio.bike_loop_gains()
	_check(gains["tire_mud"] > 0.1 and gains["tire_road"] == 0.0 and gains["brake"] > 0.0,
		"mud + brake telemetry swaps road to mud and enables brake scrub (%s)" % str(gains))
	var mud_p := _audio.get_node("Bike_tire_mud") as AudioStreamPlayer
	var brake_p := _audio.get_node("Bike_brake") as AudioStreamPlayer
	var chain_p := _audio.get_node("Bike_chain") as AudioStreamPlayer
	var wind_p := _audio.get_node("Bike_wind") as AudioStreamPlayer
	_check(mud_p.playing and brake_p.playing and chain_p.playing and wind_p.playing,
		"mud, brake, chain and wind loops run while pedalling")
	_check(not road_p.playing, "road tire loop stops after switching surface")

	# Parked: every bike loop fades out and stops.
	fake["ridden"] = false
	_audio.update_bike_audio(fake, 0.2)
	_check(_all_zero(_audio.bike_loop_gains()), "parking fades all bike loops to zero")
	var any_playing := false
	for key: String in AudioManager.LOOP_KEYS:
		if (_audio.get_node("Bike_" + key) as AudioStreamPlayer).playing:
			any_playing = true
	_check(not any_playing, "parking stops every bike loop player")


func _test_stream_proximity() -> void:
	# Pure proximity curve.
	_check(is_equal_approx(AudioManager.stream_gain_for_distance(0.0), 1.0),
		"stream loop is full volume at the water edge")
	_check(AudioManager.stream_gain_for_distance(AudioManager.STREAM_HEAR_DISTANCE) == 0.0,
		"stream loop is silent at the hear distance")
	_check(AudioManager.stream_gain_for_distance(INF) == 0.0, "stream loop is silent at infinite distance")
	var mid := AudioManager.stream_gain_for_distance(AudioManager.STREAM_HEAR_DISTANCE * 0.5)
	_check(absf(mid - 0.25) < 1e-4, "stream curve falls off quadratically at half distance (%.3f)" % mid)
	var near := AudioManager.stream_gain_for_distance(2.0)
	var farther := AudioManager.stream_gain_for_distance(6.0)
	_check(near > farther and farther > 0.0, "stream loop gets quieter with distance")

	# Walk to a stream spot and let the stream bed fade in.
	if _player.is_on_bike():
		_player._dismount()
		await _frames(2)
	var wet := _find_wet(0.3)
	_check(wet != Vector3.ZERO, "found stream water near spawn (%s)" % str(wet))
	if wet == Vector3.ZERO:
		return
	_bike.global_position = Vector3(wet.x + 60.0, 0.5, wet.z + 60.0)
	_bike.park()
	await _teleport_player(wet)
	var dist := _terrain.stream_distance(_player.global_position.x, _player.global_position.z)
	_check(dist < 4.0, "player stands beside stream water (%.2f m)" % dist)
	_audio.advance_audio(1.2)
	var expected := AudioManager.stream_gain_for_distance(dist)
	_check(expected > 0.2 and absf(_audio.stream_gain() - expected) < 0.05,
		"stream bed fades in near water to the proximity curve (%.2f vs %.2f)" % [_audio.stream_gain(), expected])
	var stream_p := _audio.get_node("Ambience_stream") as AudioStreamPlayer
	_check(stream_p.playing and stream_p.bus == &"Ambient", "stream water plays on the Ambient bus")
	var stream_stream := stream_p.stream as AudioStreamOggVorbis
	_check(stream_stream != null and stream_stream.loop, "stream water loop is seamless")

	# Move far from any water and let it fade out.
	var far := _find_dry_far(wet)
	_check(far != Vector3.ZERO, "found dry land far from water (%s)" % str(far))
	if far != Vector3.ZERO:
		_player.global_position = far
		_player.velocity = Vector3.ZERO
		_audio.advance_audio(1.2)
		_check(_audio.stream_gain() < 0.01, "stream bed fades out away from water (%.2f)" % _audio.stream_gain())
		_check(not stream_p.playing, "stream water player stops when out of range")

	# Return to spawn so the later checks use a stable spot.
	_bike.reset_to_spawn()
	_bike.park()
	_player.reset_to_spawn()
	await _wait(0.4)


func _test_event_sounds() -> void:
	var inv := _player.inventory
	# Mount + dismount.
	_player.reset_to_spawn()
	_bike.reset_to_spawn()
	_bike.park()
	await _wait(0.3)
	_events.clear()
	_player._mount()
	await _frames(1)
	_check(_player.is_on_bike() and _events.has("mount"), "mounting the bike plays mount")
	_events.clear()
	_player._dismount()
	await _frames(2)
	_check(not _player.is_on_bike() and _events.has("dismount"), "dismounting plays dismount")

	# Footsteps on dry ground use the terrain surface; wading uses a splash.
	await _wait(0.2)
	if _player.is_on_floor():
		_events.clear()
		_player.velocity = Vector3(3.2, 0.0, 0.0)
		_player._tick_footsteps(0.5)
		_player.velocity = Vector3.ZERO
		_check(_events.size() == 1 and str(_events[0]).begins_with("footstep_"),
			"walking on foot triggers a surface footstep (%s)" % str(_events))
	else:
		_check(false, "player stands on the floor at spawn for footstep check")

	# Pickup plays pickup + toast and shows the toast message.
	_events.clear()
	var inv_before := inv.count_of("berries")
	_check(_player.add_item("berries", 1), "adding an item succeeds")
	await _frames(1)
	_check(_events.has("pickup") and _events.has("toast"), "item pickup plays pickup + toast one-shots (%s)" % str(_events))
	var toast := _hud.get_node("Toast") as Toast
	_check(toast != null and toast.is_showing() and toast.current_message().contains("Berries"),
		"pickup toast is shown with the item name")
	_check(inv.count_of("berries") == inv_before + 1, "picked up berries are in the bag")

	# Eat / drink one-shots.
	_events.clear()
	_check(_player.use_inventory_item("berries"), "eating berries succeeds")
	_check(_events.has("eat"), "eating plays the eat one-shot")
	inv.add("water_bottle", 1)
	_events.clear()
	_check(_player.use_inventory_item("water_bottle"), "drinking water succeeds")
	_check(_events.has("drink"), "drinking plays the drink one-shot")

	# Wading footstep + bottle fill at the stream.
	var wet := _find_wet(0.3)
	if wet != Vector3.ZERO:
		await _teleport_player(wet)
		if _player.is_on_floor():
			_events.clear()
			_player.velocity = Vector3(2.0, 0.0, 0.0)
			_player._tick_footsteps(0.8)
			_player.velocity = Vector3.ZERO
			_check(_events == ["wade_splash"], "walking through stream water plays the wade splash (%s)" % str(_events))
		else:
			_check(false, "player stands on the river bed for wading footstep check")
		inv.add("empty_bottle", 1)
		_check(_aim_at_water(), "aimed at the stream for bottle filling")
		_events.clear()
		_check(_player.fill_bottle(), "filling a bottle at the stream succeeds")
		_check(_events.has("bottle_fill"), "filling a bottle plays bottle_fill")
		_bike.reset_to_spawn()
		_bike.park()
		_player.reset_to_spawn()
		await _wait(0.4)
		_events.clear()

	# Repair success and failure in the RepairView.
	_bike.reset_parts()
	_bike.set_part_condition("chain", 0.5)
	inv.add("chain_old", 1)
	inv.add("scrap", 2)
	var rv := _hud.get_node_or_null("RepairView") as RepairView
	_check(rv != null, "Hud has the RepairView")
	if rv != null:
		_check(rv.open(), "RepairView opens for repair audio check")
		rv.select_part("chain")
		var scrap_before := inv.count_of("scrap")
		_events.clear()
		rv._on_repair_pressed()
		_check(_events.has("repair_success"), "successful repair plays repair_success")
		_check(_bike.condition_of("chain") > 0.5 and inv.count_of("scrap") == scrap_before - 2,
			"repair succeeded and consumed the materials")
		_bike.set_part_condition("chain", 0.5)
		inv.remove("chain_old", inv.count_of("chain_old"))
		_events.clear()
		rv._on_repair_pressed()
		_check(_events.has("repair_fail") and not _events.has("repair_success"),
			"failed repair plays repair_fail")
		rv.close()
	_bike.reset_parts()

	# Shelter rest at night plays the rest chime and ends night.
	_cycle.set_time_of_day(0.85)
	_player.reset_to_spawn()
	await _wait(0.2)
	var zone := ShelterZone.new()
	zone.name = "AudioTestShelter"
	root.add_child(zone)
	zone.global_position = _player.global_position
	_player.survival.stamina = 0.15
	_events.clear()
	var rested := zone.interact("rest", _player)
	_check(rested and _events.has("rest"), "shelter Rest until Sunrise plays the rest one-shot")
	_check(absf(_cycle.time_of_day - 0.25) < 0.001 and not _cycle.is_night(),
		"Rest advances the cycle to sunrise")
	zone.queue_free()
	await _frames(1)
	_cycle.set_time_of_day(0.5)


func _test_ui_and_no_mute() -> void:
	# Any BaseButton or TouchScreenButton added after Audio starts gets the tap.
	var btn := Button.new()
	btn.name = "TestTapButton"
	root.add_child(btn)
	await _frames(1)
	_events.clear()
	btn.pressed.emit()
	_check(_events == ["ui_tap"], "button press plays the shared ui_tap one-shot (%s)" % str(_events))
	btn.queue_free()
	await _frames(1)

	# Opening picker card + confirm buttons also route through the same hook.
	_events.clear()
	_bike.set_variant(BikeVariants.MTB)
	var controls := _world.get_node("HUD/TouchControls") as TouchControls
	var status_btn := controls.get_node("Status") as TouchScreenButton
	# TouchScreenButton hook: emitting its pressed signal triggers ui_tap.
	_events.clear()
	status_btn.pressed.emit()
	await _frames(1)
	_check(_events.has("ui_tap"), "TouchScreenButton press plays ui_tap")
	# Close the RepairView opened by the Status press.
	var rv := _hud.get_node_or_null("RepairView") as RepairView
	if rv != null and rv.visible:
		rv.close()
	await _frames(1)

	# No mute button anywhere in the HUD / touch controls (phone volume only).
	var offenders: Array[String] = []
	for top: Node in [_hud, controls]:
		if top == null:
			continue
		var stack: Array[Node] = [top]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			for c in n.get_children():
				stack.append(c)
			if n is BaseButton:
				var b := n as BaseButton
				var text := ""
				if b is Button:
					text = (b as Button).text
				if b.name.to_lower().contains("mute") or text.to_lower().contains("mute"):
					offenders.append(String(n.get_path()))
			elif n is TouchScreenButton and n.name.to_lower().contains("mute"):
				offenders.append(String(n.get_path()))
	_check(offenders.is_empty(), "no mute button exists in the UI (%s)" % str(offenders))
	for idx in AudioServer.bus_count:
		_check(not AudioServer.is_bus_mute(idx), "bus %d is not muted" % idx)


# ---------------------------------------------------------------------------
# World helpers
# ---------------------------------------------------------------------------
func _find_wet(min_depth: float) -> Vector3:
	var best := Vector3.ZERO
	var best_d := INF
	for ring in range(1, 70):
		for i in range(-ring, ring + 1):
			for p in [Vector2(i, -ring), Vector2(i, ring), Vector2(-ring, i), Vector2(ring, i)]:
				var wp: Vector2 = p * 2.5
				var d := _terrain.water_depth_at(wp.x, wp.y)
				if d >= min_depth and _terrain.water_kind_at(wp.x, wp.y) == "river":
					var r := wp.length()
					if r < best_d:
						best_d = r
						best = Vector3(wp.x, 0.0, wp.y)
		if best != Vector3.ZERO and best_d < float(ring) * 2.5 + 6.0:
			break
	if best == Vector3.ZERO:
		return best
	best.y = _terrain.height_at(best.x, best.z)
	return best


func _find_dry_far(near: Vector3) -> Vector3:
	for ring in range(2, 40):
		for i in range(-ring, ring + 1):
			for p in [Vector2(i, -ring), Vector2(i, ring), Vector2(-ring, i), Vector2(ring, i)]:
				var wp: Vector2 = Vector2(near.x, near.z) + p * 3.0
				if _terrain.water_depth_at(wp.x, wp.y) <= 0.0 \
						and _terrain.stream_distance(wp.x, wp.y) > AudioManager.STREAM_HEAR_DISTANCE + 2.0:
					return Vector3(wp.x, _terrain.height_at(wp.x, wp.y) + 0.05, wp.y)
	return Vector3.ZERO


func _teleport_player(pos: Vector3) -> void:
	_player.global_position = Vector3(pos.x, pos.y + 0.05, pos.z)
	_player.velocity = Vector3.ZERO
	var key := _terrain.chunk_coords_at(_player.global_position)
	await _wait_until(func() -> bool: return _terrain.is_chunk_loaded(key), 700)
	await _wait(0.3)


func _aim_at(point: Vector3) -> void:
	var eye := _player.global_position + Vector3.UP * 1.6
	var d := point - eye
	_player.rotation.y = atan2(-d.x, -d.z)
	var flat := Vector2(d.x, d.z).length()
	var limit := deg_to_rad(_player.max_pitch_deg)
	_player._pitch = clampf(atan2(d.y, maxf(flat, 0.0001)), -limit, limit)
	_player._head.rotation.x = _player._pitch


func _aim_at_water() -> bool:
	for r: float in [0.7, 1.0, 1.4, 1.8, 2.2, 2.6]:
		for i in 16:
			var ang := TAU * float(i) / 16.0
			var p: Vector3 = _player.global_position + Vector3(cos(ang), 0.0, sin(ang)) * r
			if _terrain.water_depth_at(p.x, p.z) > 0.08:
				var level := _terrain.stream_water_level_at(p.x, p.z)
				_aim_at(Vector3(p.x, level, p.z))
				if _player.water_aim_distance() <= _player.water_reach:
					return true
	return false


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _wait(seconds: float) -> void:
	for i in int(round(seconds * float(Engine.physics_ticks_per_second))):
		await physics_frame


func _wait_until(cond: Callable, max_frames: int) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await process_frame
	return cond.call()


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if ok:
		print("  ok   %s" % label)
	else:
		_failed.append(label)
		print("  FAIL %s" % label)


func _finished() -> void:
	print("")
	if _failed.is_empty():
		print("ALL %d CHECKS PASSED" % _checks)
		quit(0)
	else:
		print("%d CHECKS FAILED (of %d)" % [_failed.size(), _checks])
		for f in _failed:
			print("  FAILED: %s" % f)
		quit(1)
