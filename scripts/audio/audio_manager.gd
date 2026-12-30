class_name AudioManager
extends Node
## Global Phase D audio (autoload `Audio`): pooled one-shot SFX, looping bike
## layers driven by Bike telemetry/signals, day/night/picker music crossfades,
## CC0 world ambience beds and stream proximity. All streams are cached and all
## players are pre-built, so playing an effect never allocates a node.

## Emitted whenever a named one-shot SFX is started (tests and HUD feedback).
signal sfx_played(sfx_name: String)

const SFX_DIR := "res://assets/audio/sfx/"
const MUSIC_DIR := "res://assets/audio/music/"
const AMBIENCE_DIR := "res://assets/audio/ambience/"

const SFX_FILES := {
	"ui_tap": "ui_tap.wav",
	"pickup": "pickup.wav",
	"toast": "toast.wav",
	"bike_select": "bike_select.wav",
	"bike_swap": "bike_swap.wav",
	"eat": "eat.wav",
	"drink": "drink.wav",
	"bottle_fill": "bottle_fill.wav",
	"repair_success": "repair_success.wav",
	"repair_fail": "repair_fail.wav",
	"rest": "rest.wav",
	"mount": "mount.wav",
	"dismount": "dismount.wav",
	"wade_splash": "wade_splash.wav",
	"gear_click": "gear_click.wav",
	"impact": "impact.wav",
}
const SFX_VARIANTS := {
	"footstep_grass": ["footstep_grass_1.wav", "footstep_grass_2.wav", "footstep_grass_3.wav"],
	"footstep_road": ["footstep_road_1.wav", "footstep_road_2.wav", "footstep_road_3.wav"],
	"footstep_mud": ["footstep_mud_1.wav", "footstep_mud_2.wav", "footstep_mud_3.wav"],
}
const LOOP_FILES := {
	"tire_grass": "tire_grass.wav",
	"tire_road": "tire_road.wav",
	"tire_mud": "tire_mud.wav",
	"chain": "chain_whir.wav",
	"wind": "wind_loop.wav",
	"brake": "brake_scrub.wav",
}
const MUSIC_FILES := {
	"day": "music_day.ogg",
	"night": "music_night.ogg",
	"picker": "music_picker.ogg",
}
const AMBIENCE_FILES := {
	"birds": "day_birds.ogg",
	"wind": "day_wind.ogg",
	"crickets": "night_crickets.ogg",
	"stream": "stream_water.ogg",
}

## Loop keys in a fixed order for the bike audio dictionary.
const LOOP_KEYS: Array[String] = ["tire_grass", "tire_road", "tire_mud", "chain", "wind", "brake"]
const MUSIC_KEYS: Array[String] = ["day", "night", "picker"]
const AMBIENCE_KEYS: Array[String] = ["birds", "wind", "crickets", "stream"]

const SFX_POOL_SIZE := 12
const BUS_MUSIC := "Music"
const BUS_SFX := "SFX"
const BUS_AMBIENT := "Ambient"
## Base linear levels so the mixed layers sit well below full scale.
const MUSIC_LEVELS := {"day": 0.62, "night": 0.62, "picker": 0.55}
const AMBIENCE_LEVELS := {"birds": 0.72, "wind": 0.58, "crickets": 0.82, "stream": 0.9}
const MUSIC_FADE_SECONDS := 2.5
const AMBIENCE_FADE_SECONDS := 1.8
const STREAM_FADE_SECONDS := 1.0
const BIKE_FADE_SECONDS := 0.14
## How far (m) from a stream the water loop can still be heard.
const STREAM_HEAR_DISTANCE := 15.0

var _streams: Dictionary = {}
var _pool: Array[AudioStreamPlayer] = []
var _pool_index: int = 0
var _rng := RandomNumberGenerator.new()

var _music_players: Dictionary = {}
var _ambience_players: Dictionary = {}
var _loop_players: Dictionary = {}

var _music_gain: Dictionary = {}
var _ambience_gain: Dictionary = {}
var _loop_gain: Dictionary = {}
var _loop_pitch: Dictionary = {}
## Reused target tables for the per-frame bike loop update (no per-frame dicts).
var _target_gains: Dictionary = {}
var _target_pitches: Dictionary = {}
var _stream_gain: float = 0.0
var _mode: String = "day"

var _bike: Bike


## Static facade for game scripts. The autoload node itself lives at /root/Audio
## in normal runs and in `godot -s` tests; address it through the AudioManager
## class because `-s` scripts do not register autoload identifiers at parse time.
static func instance() -> AudioManager:
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		return (loop as SceneTree).root.get_node_or_null("Audio") as AudioManager
	return null


## Plays a one-shot SFX through the autoload (no-op if it is not in the tree).
static func sfx(sfx_name: String, volume_db: float = 0.0, pitch: float = 1.0, pitch_jitter: float = 0.0) -> bool:
	var manager := instance()
	if manager == null:
		return false
	return manager.play_sfx(sfx_name, volume_db, pitch, pitch_jitter)


## Plays a footstep / wading one-shot through the autoload.
static func footstep(surface: String, wading: bool = false) -> bool:
	var manager := instance()
	if manager == null:
		return false
	return manager.play_footstep(surface, wading)


func _ready() -> void:
	# Fail loudly if the project bus layout did not load instead of silently
	# sending every sound to Master.
	for bus_name: String in [BUS_MUSIC, BUS_SFX, BUS_AMBIENT]:
		assert(AudioServer.get_bus_index(bus_name) >= 0,
			"AudioManager: missing audio bus '%s' (assets/audio/default_bus_layout.tres)." % bus_name)
	_rng.randomize()
	get_tree().node_added.connect(_on_ui_node_added)
	for i in SFX_POOL_SIZE:
		var p := _make_player(BUS_SFX, "Sfx%02d" % i)
		_pool.append(p)
	for key: String in MUSIC_KEYS:
		_music_players[key] = _make_player(BUS_MUSIC, "Music_" + key)
		_music_gain[key] = 0.0
	for key: String in AMBIENCE_KEYS:
		_ambience_players[key] = _make_player(BUS_AMBIENT, "Ambience_" + key)
		_ambience_gain[key] = 0.0
	for key: String in LOOP_KEYS:
		_loop_players[key] = _make_player(BUS_SFX, "Bike_" + key)
		_loop_gain[key] = 0.0
		_loop_pitch[key] = 1.0
		_target_gains[key] = 0.0
		_target_pitches[key] = 1.0


func _process(delta: float) -> void:
	advance_audio(delta)


## Advances every continuous layer by `delta` seconds. Tests call this directly
## with a large step for deterministic fades; _process calls it every frame.
func advance_audio(delta: float) -> void:
	if delta <= 0.0:
		return
	_sync_bike()
	_advance_music_and_ambience(delta)
	_advance_stream(delta)
	if _bike != null and is_instance_valid(_bike):
		update_bike_audio_from_bike(delta)
	else:
		_fill_bike_targets(_target_gains, _target_pitches, false, 0.0, false, "", 0.0, 0.0)
		_apply_bike_targets(delta)


# ---------------------------------------------------------------------------
# One-shot SFX
# ---------------------------------------------------------------------------
## True when `sfx_name` maps to a one-shot or variant set.
func has_sfx(sfx_name: String) -> bool:
	return SFX_FILES.has(sfx_name) or SFX_VARIANTS.has(sfx_name)


## Plays a pooled one-shot SFX (`pitch_jitter` adds a small random detune).
## Returns false for an unknown name.
func play_sfx(sfx_name: String, volume_db: float = 0.0, pitch: float = 1.0, pitch_jitter: float = 0.0) -> bool:
	var stream := _sfx_stream(sfx_name)
	if stream == null:
		return false
	var player := _pool[_pool_index]
	_pool_index = (_pool_index + 1) % _pool.size()
	player.stream = stream
	player.volume_db = clampf(volume_db, -80.0, 6.0)
	var jitter := _rng.randf_range(-pitch_jitter, pitch_jitter) if pitch_jitter > 0.0 else 0.0
	player.pitch_scale = maxf(0.05, pitch + jitter)
	player.play()
	sfx_played.emit(sfx_name)
	return true


## Footstep / wading one-shot for a terrain surface ("grass", "road", "mud").
func play_footstep(surface: String, wading: bool = false) -> bool:
	if wading:
		return play_sfx("wade_splash", -4.0, 1.0, 0.06)
	var key := "footstep_mud" if surface == "mud" else ("footstep_road" if surface == "road" else "footstep_grass")
	return play_sfx(key, -3.0, 1.0, 0.05)


func _sfx_stream(sfx_name: String) -> AudioStream:
	if SFX_FILES.has(sfx_name):
		return _stream(str(SFX_FILES[sfx_name]))
	if SFX_VARIANTS.has(sfx_name):
		var files: Array = SFX_VARIANTS[sfx_name]
		var pick: Variant = files[_rng.randi_range(0, files.size() - 1)]
		return _stream(str(pick))
	return null


# ---------------------------------------------------------------------------
# Bike loops driven by telemetry (and gear / impact signals)
# ---------------------------------------------------------------------------
## Pure mapping from Bike telemetry to loop targets. Returns
## {"gains": {loop_key: 0..1}, "pitches": {loop_key: scale}}.
func bike_audio_targets(telemetry: Dictionary) -> Dictionary:
	var gains: Dictionary = {}
	var pitches: Dictionary = {}
	_fill_bike_targets(gains, pitches,
		bool(telemetry.get("ridden", false)),
		absf(float(telemetry.get("forward_speed", 0.0))),
		bool(telemetry.get("grounded", false)),
		str(telemetry.get("surface", "ground")),
		maxf(float(telemetry.get("cadence_rpm", 0.0)), 0.0),
		clampf(maxf(float(telemetry.get("front_brake", 0.0)),
			float(telemetry.get("rear_brake", 0.0))), 0.0, 1.0))
	return {"gains": gains, "pitches": pitches}


## Writes the loop target gains/pitches for one telemetry sample into the given
## dictionaries (reused by the per-frame update so nothing is allocated).
func _fill_bike_targets(gains: Dictionary, pitches: Dictionary, ridden: bool, speed: float,
		ground: bool, surface: String, cadence: float, brake_in: float) -> void:
	for key: String in LOOP_KEYS:
		gains[key] = 0.0
		pitches[key] = 1.0
	if not ridden:
		return
	var speed01 := clampf(speed / 12.0, 0.0, 1.0)
	# Tire roll: one surface layer at a time, only while a wheel is grounded.
	var tire_key := "tire_grass"
	var tire_factor := 0.42
	if surface == "road":
		tire_key = "tire_road"
		tire_factor = 0.34
	elif surface == "mud":
		tire_key = "tire_mud"
		tire_factor = 0.58
	if ground:
		gains[tire_key] = clampf(speed01 * tire_factor, 0.0, 1.0)
		# Keep tire hiss in a natural bicycle range (no low drone / chipmunk squeal).
		pitches[tire_key] = lerpf(0.88, 1.35, speed01)
	# Wind grows with speed whether rolling or airborne.
	gains["wind"] = clampf(pow(speed / 14.0, 1.45), 0.0, 1.0) * 0.62
	pitches["wind"] = lerpf(0.88, 1.25, clampf(speed / 15.0, 0.0, 1.0))
	# Freewheel/link ticking follows pedalling cadence; coasting (cadence 0) is silent.
	if cadence > 4.0:
		gains["chain"] = clampf(cadence / 110.0, 0.0, 1.0) * 0.4
		pitches["chain"] = clampf(0.9 + cadence / 180.0, 0.9, 1.55)
	# Brake scrub needs both brake pressure and rolling speed.
	var brake_speed := clampf((speed - 0.35) / 4.0, 0.0, 1.0)
	if brake_in > 0.02 and brake_speed > 0.0:
		gains["brake"] = brake_speed * brake_in * 0.56
		pitches["brake"] = 1.0 + 0.18 * brake_in


## Updates the looping bike layers from `telemetry` and smooths their gains.
func update_bike_audio(telemetry: Dictionary, delta: float) -> void:
	_fill_bike_targets(_target_gains, _target_pitches,
		bool(telemetry.get("ridden", false)),
		absf(float(telemetry.get("forward_speed", 0.0))),
		bool(telemetry.get("grounded", false)),
		str(telemetry.get("surface", "ground")),
		maxf(float(telemetry.get("cadence_rpm", 0.0)), 0.0),
		clampf(maxf(float(telemetry.get("front_brake", 0.0)),
			float(telemetry.get("rear_brake", 0.0))), 0.0, 1.0))
	_apply_bike_targets(delta)


## Per-frame production path: reads the Bike's lightweight audio getters
## directly instead of allocating a full telemetry dictionary.
func update_bike_audio_from_bike(delta: float) -> void:
	var b := _bike
	_fill_bike_targets(_target_gains, _target_pitches,
		b.is_ridden(), b.audio_forward_speed(), b.audio_grounded(),
		b.surface_type, b.audio_cadence_rpm(), b.audio_brake())
	_apply_bike_targets(delta)


func _apply_bike_targets(delta: float) -> void:
	var step := delta / BIKE_FADE_SECONDS if BIKE_FADE_SECONDS > 0.0 else 1.0
	for key: String in LOOP_KEYS:
		var gain := move_toward(float(_loop_gain[key]), float(_target_gains[key]), step)
		_loop_gain[key] = clampf(gain, 0.0, 1.0)
		# Pitch follows directly when the layer is audible; don't jump it at silence.
		if float(_loop_gain[key]) > 0.001:
			_loop_pitch[key] = float(_target_pitches[key])
		_apply_loop_player(key)


func _on_bike_gear_changed(gear: int) -> void:
	play_sfx("gear_click", -4.0, 0.92 + 0.025 * float(gear))


func _on_bike_hard_impact(impact_speed: float) -> void:
	var excess := maxf(impact_speed - 4.5, 0.0)
	var volume := clampf(-7.0 + excess * 1.1, -7.0, 0.0)
	var pitch := clampf(1.06 - excess * 0.035, 0.78, 1.06)
	play_sfx("impact", volume, pitch, 0.03)


func _sync_bike() -> void:
	var current: Bike = null
	if is_inside_tree():
		current = get_tree().get_first_node_in_group("bike") as Bike
	if current == _bike and (current == null or is_instance_valid(current)):
		return
	if _bike != null and is_instance_valid(_bike):
		if _bike.gear_changed.is_connected(_on_bike_gear_changed):
			_bike.gear_changed.disconnect(_on_bike_gear_changed)
		if _bike.hard_impact.is_connected(_on_bike_hard_impact):
			_bike.hard_impact.disconnect(_on_bike_hard_impact)
	_bike = current
	if _bike != null:
		if not _bike.gear_changed.is_connected(_on_bike_gear_changed):
			_bike.gear_changed.connect(_on_bike_gear_changed)
		if not _bike.hard_impact.is_connected(_on_bike_hard_impact):
			_bike.hard_impact.connect(_on_bike_hard_impact)


# ---------------------------------------------------------------------------
# Music and world ambience (CC0 beds) crossfaded by day/night/picker
# ---------------------------------------------------------------------------
func music_mode() -> String:
	return _mode


func music_gains() -> Dictionary:
	return _music_gain.duplicate()


func ambience_gains() -> Dictionary:
	return _ambience_gain.duplicate()


func bike_loop_gains() -> Dictionary:
	return _loop_gain.duplicate()


func bike_loop_pitches() -> Dictionary:
	return _loop_pitch.duplicate()


## Current stream layer gain (0..1) after fading, from the player's proximity.
func stream_gain() -> float:
	return _stream_gain


## Proximity curve for the stream loop: 1 at the water edge, 0 at
## `hear_distance` metres and beyond.
static func stream_gain_for_distance(distance: float, hear_distance: float = STREAM_HEAR_DISTANCE) -> float:
	if is_inf(distance) or distance >= hear_distance or hear_distance <= 0.0:
		return 0.0
	var t := clampf(1.0 - distance / hear_distance, 0.0, 1.0)
	return t * t


func _advance_music_and_ambience(delta: float) -> void:
	var hud := get_tree().get_first_node_in_group("hud") as Hud
	var picker_open := hud != null and hud.is_bike_picker_open()
	var cycle := get_tree().get_first_node_in_group("day_night_cycle") as DayNightCycle
	var night := 0.0
	if cycle != null and is_instance_valid(cycle):
		night = clampf(cycle.night, 0.0, 1.0)
	_mode = "picker" if picker_open else ("night" if night > 0.5 else "day")

	var music_step := delta / MUSIC_FADE_SECONDS
	for key: String in MUSIC_KEYS:
		var target := 0.0
		if key == "day":
			target = 0.0 if picker_open else 1.0 - night
		elif key == "night":
			target = 0.0 if picker_open else night
		elif picker_open:
			target = 1.0
		var gain := move_toward(float(_music_gain[key]), target, music_step)
		_music_gain[key] = clampf(gain, 0.0, 1.0)
		var file: String = MUSIC_FILES[key]
		_apply_bed_player(_music_players[key], file, float(_music_gain[key]),
			float(MUSIC_LEVELS[key]), target)

	var amb_step := delta / AMBIENCE_FADE_SECONDS
	for key: String in AMBIENCE_KEYS:
		if key == "stream":
			continue
		var target := night if key == "crickets" else 1.0 - night
		var gain := move_toward(float(_ambience_gain[key]), target, amb_step)
		_ambience_gain[key] = clampf(gain, 0.0, 1.0)
		var file: String = AMBIENCE_FILES[key]
		_apply_bed_player(_ambience_players[key], file, float(_ambience_gain[key]),
			float(AMBIENCE_LEVELS[key]), target)


func _advance_stream(delta: float) -> void:
	var target := _stream_gain_from_world()
	_stream_gain = clampf(move_toward(_stream_gain, target, delta / STREAM_FADE_SECONDS), 0.0, 1.0)
	var stream_file: String = AMBIENCE_FILES["stream"]
	_apply_bed_player(_ambience_players["stream"], stream_file,
		_stream_gain, float(AMBIENCE_LEVELS["stream"]), target)


func _stream_gain_from_world() -> float:
	if not is_inside_tree():
		return 0.0
	var player := get_tree().get_first_node_in_group("player") as Player
	var terrain := get_tree().get_first_node_in_group("terrain_generator") as TerrainGenerator
	if player == null or terrain == null or not is_instance_valid(player) or not is_instance_valid(terrain):
		return 0.0
	return stream_gain_for_distance(terrain.stream_distance(player.global_position.x, player.global_position.z))


# ---------------------------------------------------------------------------
# UI taps (all BaseButton + TouchScreenButton nodes get the shared tap sound)
# ---------------------------------------------------------------------------
func _on_ui_node_added(node: Node) -> void:
	if node is BaseButton or node is TouchScreenButton:
		var button := node as Node
		if not button.is_connected("pressed", _on_ui_button_pressed):
			button.connect("pressed", _on_ui_button_pressed)


func _on_ui_button_pressed() -> void:
	play_sfx("ui_tap", -9.0, 1.0, 0.04)


# ---------------------------------------------------------------------------
# Player helpers
# ---------------------------------------------------------------------------
func _make_player(bus: String, node_name: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = node_name
	p.bus = bus
	p.volume_db = -80.0
	add_child(p)
	return p


func _stream(file_name: String, looping: bool = false) -> AudioStream:
	var cache_key := file_name + (":loop" if looping else "")
	if _streams.has(cache_key):
		return _streams[cache_key]
	var path := ""
	if SFX_FILES.values().has(file_name) or file_name.begins_with("footstep_") \
			or LOOP_FILES.values().has(file_name):
		path = SFX_DIR + file_name
	elif MUSIC_FILES.values().has(file_name):
		path = MUSIC_DIR + file_name
	elif AMBIENCE_FILES.values().has(file_name):
		path = AMBIENCE_DIR + file_name
	if path.is_empty() or not ResourceLoader.exists(path):
		push_error("AudioManager: missing audio stream %s" % file_name)
		_streams[cache_key] = null
		return null
	var loaded := load(path) as AudioStream
	assert(loaded != null, "AudioManager: could not load %s" % path)
	if looping:
		_prepare_loop(loaded)
	_streams[cache_key] = loaded
	return loaded


## Configures imported streams to loop continuously. Import metadata is never
## edited; loop flags are set on the loaded resource at runtime.
func _prepare_loop(stream: AudioStream) -> void:
	if stream is AudioStreamWAV:
		var wav := stream as AudioStreamWAV
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = int(round(wav.get_length() * float(wav.mix_rate)))
	elif stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true


func _apply_bed_player(player: AudioStreamPlayer, file: String, gain: float, level: float, target: float) -> void:
	var audible := gain > 0.0005
	if audible:
		if player.stream == null:
			player.stream = _stream(file, true)
		if player.stream != null and not player.playing:
			player.play()
		player.volume_db = linear_to_db(maxf(gain * level, 0.0001))
	elif player.playing and target <= 0.0005:
		player.stop()
	if not audible:
		player.volume_db = -80.0


func _apply_loop_player(key: String) -> void:
	var player: AudioStreamPlayer = _loop_players[key]
	var gain := float(_loop_gain[key])
	if gain > 0.001:
		if player.stream == null:
			var file: String = LOOP_FILES[key]
			player.stream = _stream(file, true)
		if player.stream != null and not player.playing:
			player.play()
		player.volume_db = linear_to_db(gain)
		player.pitch_scale = float(_loop_pitch[key])
	else:
		if player.playing:
			player.stop()
		player.volume_db = -80.0
