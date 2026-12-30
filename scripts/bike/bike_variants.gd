class_name BikeVariants
extends RefCounted
## Playable bike models and their handling presets.
##
## Two bikes share the same physics chassis (Bike) and visual rig (BikeRig):
##  - Trail MTB (red_bicycle.glb): plusher, longer-travel suspension and
##    grippier tires, at a slightly lower top speed and acceleration.
##  - Gravel Runner (gravel_bike.glb): stiffer, shorter suspension and faster
##    acceleration/top speed, with a little less tire grip.
## Tuning values are applied over the Bike's exported defaults; stats are 0..1
## bars shown on the opening picker (speed / acceleration / suspension).

const MTB := "mtb"
const GRAVEL := "gravel"
const DEFAULT := MTB
const ORDER: Array[String] = [MTB, GRAVEL]

const VARIANTS := {
	MTB: {
		"name": "Trail MTB",
		"blurb": "Plush long-travel suspension and grippy tires. Soaks up rough ground, a touch slower flat out.",
		"model": "res://assets/bike/red_bicycle.glb",
		"stats": {"speed": 0.66, "accel": 0.68, "suspension": 0.92},
		"tuning": {
			"rest_length": 0.26,
			"front_spring_stiffness": 6500.0,
			"rear_spring_stiffness": 7200.0,
			"front_damper": 500.0,
			"rear_damper": 600.0,
			"front_mu_lat": 1.35,
			"rear_mu_lat": 1.15,
			"mu_long": 1.35,
			"max_forward_speed": 15.5,
			"gear_max_speeds": [3.6, 5.2, 7.0, 8.8, 10.8, 13.0, 15.5],
			"gear_drive_forces": [560.0, 430.0, 340.0, 270.0, 235.0, 210.0, 190.0],
			"gear_ratios": [0.65, 0.95, 1.35, 1.85, 2.5, 3.25, 4.2],
		},
	},
	GRAVEL: {
		"name": "Gravel Runner",
		"blurb": "Light, stiff and quick. Faster acceleration and top speed, but shorter suspension and thinner tires.",
		"model": "res://assets/bike/gravel_bike.glb",
		"stats": {"speed": 0.93, "accel": 0.88, "suspension": 0.48},
		"tuning": {
			"rest_length": 0.21,
			"front_spring_stiffness": 9000.0,
			"rear_spring_stiffness": 9800.0,
			"front_damper": 620.0,
			"rear_damper": 720.0,
			"front_mu_lat": 1.24,
			"rear_mu_lat": 1.06,
			"mu_long": 1.25,
			"max_forward_speed": 17.8,
			"gear_max_speeds": [4.1, 5.9, 7.9, 10.0, 12.2, 14.9, 17.8],
			"gear_drive_forces": [650.0, 500.0, 395.0, 315.0, 275.0, 245.0, 220.0],
			"gear_ratios": [0.70, 1.02, 1.45, 2.0, 2.7, 3.5, 4.55],
		},
	},
}


static func has_variant(id: String) -> bool:
	return VARIANTS.has(id)


static func get_variant(id: String) -> Dictionary:
	return VARIANTS.get(id, VARIANTS[DEFAULT])


static func name_of(id: String) -> String:
	return str(get_variant(id).get("name", id))


static func blurb_of(id: String) -> String:
	return str(get_variant(id).get("blurb", ""))


static func model_path(id: String) -> String:
	return str(get_variant(id).get("model", ""))


static func stats_of(id: String) -> Dictionary:
	return get_variant(id).get("stats", {})


static func tuning_of(id: String) -> Dictionary:
	return get_variant(id).get("tuning", {})
