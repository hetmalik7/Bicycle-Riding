# 3D Bicycle Game (v0.1, in progress)

Godot 4 (mobile renderer, Jolt physics), target Android (Poco M6 5G).

**v0.1 scope:** physics shell → bike rig (own low-poly frame, wheels, brakes, chain) → procedural terrain world. Track/timer is paused until after the Android export.

## Status

- [x] Step 1: `VehicleBody3D` bike shell (placeholder boxes), drives, steers, brakes, reverses, leans visually, never tips over.
- [x] On-screen touch controls (pedal, brake, steer left/right, reset) on the same InputMap actions as the keyboard.
- [x] Step 2: bike rig — `assets/bike/red_bicycle.glb` (own red trail-bike model with wheels, cranks, pedals and shifter pods) driven by `BikeRig`; 7 gears with working shifter clicks. No rider, no brake cables.
- [x] Player on foot + mount/dismount: first-person walk / strafe / look, press Interact near the parked bike to ride, press again when slow to step off.
- [x] Step 4 (revised): endless procedural terrain world — 96 m chunks streamed around the player (480 m loaded view), gentle rolling hills, winding street roads + mud trails carved into valleys, streams, background-thread collision generation, seamless edges, terrain spatial shader, flat spawn pad, surface-dependent bike grip/rolling/mud drag. Main scene is `scenes/world/world.tscn`.
- [x] Dynamic day-night environment: 10-minute day → night → day loop with a warm sun, soft cool moonlight, starry sky, procedural sky shader, ground-hugging haze and volumetric fog.
- [x] Look pass: golden-hour lighting/sky, CC0 ground textures, CC0 low-poly forest props (pines, rocks, bushes, grass) via MultiMesh.
- [ ] Step 5: Android export and test on the Poco M6 5G.
- Paused: one track with start/finish, timer, restart button.

## Run

- Play the project: it opens `scenes/world/world.tscn` (procedural terrain, player on foot near the parked bike). `scenes/dev/test_ground.tscn` remains the flat test scene used by the older tests.
- Touch on foot: joystick bottom-left to walk/strafe, `Interact` (bike icon) bottom-right to mount the bike. While riding: `PEDAL` (triangle) and `BRAKE` (square) bottom-right, `≪` `≫` steer bottom-left, `⇡` / `⇣` shift up / down above the pedal, `↺` reset top-right, `Interact` to dismount when slow. A HUD pill under the compass shows the current gear and pedalling cadence (`GEAR 4  57 RPM`). Drag anywhere else on screen to look. Hold pedal and steer with two thumbs at once. All buttons are transparent glass circles, so the terrain stays visible.
- Keys: `W`/`↑` pedal, `S`/`↓` brake (never reverses), `A`/`←` `D`/`→` steer, `E`/`]` shift up, `Q`/`[` shift down, `R` reset to spawn. On the bike `E` is Shift Up; `Enter` (or the touch `Interact` button) dismounts when slow.
- Gears: G1–G7 (`gear_max_speeds` 3.6 → 15.5 m/s, `gear_drive_forces` 560 → 190 N, `gear_ratios` 0.65 → 4.2 wheel turns per crank turn). G1 climbs 20° ramps; G4 stalls on them and tops out near 8.6 m/s on the flat; G7 reaches ~15 m/s at low cadence.
- Stamina: pedalling drains 0.0033/s, so a full bar lasts about 5 minutes of continuous pedalling; resting/walking recovers it.
- Desktop editor testing: `TouchScreenButton` listens to touch events, so to click the buttons with a mouse enable `Input Devices > Pointing > Emulate Touch from Mouse` in Project Settings (keyboard works regardless).
- Headless tests (exit 0 on pass):

```
godot --headless --path . -s res://tests/test_bike.gd
godot --headless --path . -s res://tests/test_gears.gd
godot --headless --path . -s res://tests/test_raycast_bike.gd
godot --headless --path . -s res://tests/test_touch_controls.gd
godot --headless --path . -s res://tests/test_bike_rig.gd
godot --headless --path . -s res://tests/test_interact.gd
godot --headless --path . -s res://tests/test_survival_inventory.gd
godot --headless --path . -s res://tests/test_streams.gd
godot --headless --path . -s res://tests/test_terrain.gd
godot --headless --path . -s res://tests/test_terrain_generator.gd
godot --headless --path . -s res://tests/test_surfaces.gd
godot --headless --path . -s res://tests/test_day_night.gd
```

## Touch controls

**Theme: "Alto's Odyssey" dusk glass.** Transparent frosted circles with a thin white rim, crisp white icon glyphs and a soft navy shadow. Pressed buttons fill with dusk amber (pedal, steering) or burnt coral (brake); reset stays plain glass. Only the original PNGs generated for this project are used — nothing is taken from the game.

- `scenes/ui/touch_controls.tscn`: full-screen `Control` (`mouse_filter = IGNORE`, shared `assets/ui/alto_theme.tres`) with real `TouchScreenButton` nodes. Each has normal + pressed PNGs in `assets/ui/touch_*`, a round `CircleShape2D` touch area, `passby_press = false` (a finger sliding off a button does not jump to the button under it), and its InputMap action (`accelerate`, `brake`, `steer_left`, `steer_right`, `shift_up`, `shift_down`, `reset`, `interact`) wired in the scene. No per-frame input code.
- `scripts/ui/touch_controls.gd`: thin controller. It places the buttons and the `WalkStick` joystick from the viewport size, shows joystick + Interact + Status on foot and drive buttons (incl. the two gear shifters above the pedal) + Interact while riding (corner-anchored, adapts to landscape aspect) and releases held presses on focus loss / app pause so no action can stay stuck. `TouchScreenButton` is Node2D-based, so it cannot live in a container.
- `TouchScreenButton` gotcha: its node origin is the texture's **top-left**, and `shape_centered = true` centres the round hit area inside that texture. `_layout()` places each node at `circle_centre - half_texture`, so picture and touch area line up.
- Multi-touch: `TouchScreenButton` tracks finger indices itself, so pedal + steer work together; lifting releases the action (with `passby_press = false`, sliding a thumb off `≪` onto `≫` releases steering instead of switching buttons).
- Android's emulated mouse events from touches do not affect `TouchScreenButton`, so a touch never counts twice.
- `assets/ui/alto_theme.tres`: shared theme for future Control UI — 9-slice `StyleBoxTexture` button states (`button_normal/hover/pressed/disabled.png`) and Label cream + navy outline. Applied on the controls root now and ready for the timer/restart menu later.
- Regenerate UI art: `python3 tools/gen_ui_assets.py` (needs Pillow; writes PNGs to `assets/ui/`, then run `godot --headless --path . --import`).
- Any new scene (the real track later) needs the same two nodes: `HUD (CanvasLayer) → TouchControls (instance)`.
- Not handled yet: display cutout/safe-area insets. Buttons sit ~5–12 % in from the edges, which clears most landscape camera cutouts, but check on the Poco.

## Procedural terrain world

- `scripts/world/TerrainGenerator.gd` (class `TerrainGenerator`, `Node3D`, node `TerrainGenerator` in `scenes/world/world.tscn`): endless chunked heightfield streamed around the player.
- **Chunks:** `chunk_size = 96 m`, `chunk_resolution = 25` (25 × 25 vertices → 24 × 24 quads = 1,152 triangles per chunk, 4 m vertex spacing). `load_radius = 2` chunks (5 × 5 = 25 chunks around the target = 480 m across), `unload_radius = 3` for hysteresis: chunks stay until they are 3 chunks behind, then despawn (freed with `queue_free`).
- **Follow target:** the active camera by default — the player's eye camera on foot and `RiderCamera` while riding — or an explicit `follow_target` NodePath. A long jump (> 1 chunk in a frame, e.g. reset/teleport) builds the target chunk synchronously so the player/bike never drop through while streaming catches up.
- **Seamless edges:** each chunk samples world-space noise at exact world positions (last vertex at local `96.0`, next chunk's first at `0.0` of its origin), and normals come from finite differences of the same global height function, so shared edge vertices, heights and normals match exactly across chunks (tested: 0 gap).
- **Background thread:** the heavy per-chunk work — FastNoiseLite sampling, vertex/normal/index arrays and the `ConcavePolygonShape3D` collision shape — runs on a `Thread` worker with its own noise instances, fed by a Mutex/Semaphore job queue. The main thread only builds the `ArrayMesh` and `StaticBody3D` → `MeshInstance3D` + `CollisionShape3D` when a result arrives. Results for chunks that are already loaded or too far away are discarded; the thread joins cleanly in `_exit_tree`.
- **Heights:** gentle `FastNoiseLite` simplex layers — large rounded hills (5.5 m), rolling hills (1.2 m) and small bumps (0.12 m) — clamped to −2..12 m. `terrain_seed = 0` picks a random seed each launch (printed as `Terrain seed: <n>`); any other value reproduces that terrain exactly. Flat spawn pad: radius 8 m at exactly y = 0, blending out to 18 m.
- **Collision:** each chunk is a `StaticBody3D` on layer 1 with a `ConcavePolygonShape3D` built from the exact same triangles as the rendered mesh (clockwise from above so faces/collision point up) and meta `terrain_chunk` for surface queries. No boundary walls or props.
- **Mud trails:** a warped low-frequency route noise field (`trail_frequency 0.011`, domain warp ±14 m) defines winding off-road single-track contours, with a one-sided valley bias (`trail_valley_bias 0.72`) so they cluster on valley floors. Inside `trail_half_width = 1.7 m` the terrain is lowered (`trail_depth 0.5 m`) onto a graded profile (hills 85 %, rolling 50 %, no bumps) with a smooth `trail_shoulder = 7 m` blend. The field value and gradient go in vertex UVs; `terrain.gdshader` paints dark wet mud with churned wheel ruts and ragged edges (`trail_half_width = 0` disables it; `trails_enabled = false` bakes raw hills).
- **Street roads:** a second warped, lower-frequency contour field (`road_frequency 0.0072`, warp ±10 m, valley bias 0.35) defines long wide street loops, anchored so a street passes through the spawn pad, with `road_half_width = 3 m` (6 m wide), `road_shoulder = 12 m`, graded height (hills 35 %, rolling 12 %, no bumps, sunk 0.25 m) and a stream-avoidance bump. Roads are laid over trails and raised smoothly across stream corridors on a 28 m ramp as dry causeways. Field + gradient go in mesh `CUSTOM0` (RGBA float, Compatibility renderer verified) and the shader paints dark asphalt with grain, darker wheel tracks, a worn broken centre stripe and ragged dirt edges (`road_half_width = 0` disables it; `roads_enabled = false`).
- **Streams:** valley-floor winding channels with gentler banks (`stream_bank_width = 7 m`, depth 0.30–0.55 m, bed bumps 0.06 m), water sheet per chunk with `water.gdshader`, wet-bank data in UV2, and terrain carving that blends back into the banks.
- **Surface query + bike feel:** `TerrainGenerator.surface_at(x, z)` returns `"road"`, `"mud"` or `"grass"` (road wins where paths cross); `road_distance`, `trail_distance`/`mud_distance`, `road_direction_at`. `Bike` queries the terrain per grounded wheel (cached per 1 m cell) and applies: road grip ×1.05, rolling ×0.4; mud grip ×0.62, rolling ×2.2, extra speed-proportional drag 0.6/s; grass neutral. Colliders with `surface_type`/`surface_grip` meta still override (non-terrain colliders fall back to `"ground"`).
- **Environment:** `WorldEnvironment` with the procedural day-night sky shader, ACES tonemap, dynamic depth + height fog and volumetric fog (see below).
- **Tests:** `tests/test_terrain_generator.gd` (66 checks — spawn chunk immediate, worker-thread chunk builds, 96 m/25×25 mesh + CUSTOM0, exact edge/corner stitching, heights/pad/relief, mud and street coverage, valley preference, carving, dry stream crossings, rideable slopes, trail UVs + road CUSTOM0, surface queries, `trails_enabled = false`, raycast collision vs mesh, streaming growth with hysteresis, despawn, teleport sync, determinism, `follow_target`). `tests/test_terrain.gd` (34 checks — world scene wiring, chunk streaming, shader road/mud params, mud + street coverage, spawn road, collision rays, bike + player settled on the pad, road surface + riding on terrain, chunk under rider camera loaded). `tests/test_surfaces.gd` (16 checks — road/mud/grass classification, surface multipliers, road faster than grass faster than mud in a real ride, telemetry + `surface_changed`, road wins over mud at crossings).

## Day-night cycle

- `assets/world/day_night_sky.gdshader` (`shader_type sky`): day/night colour gradient, horizon haze band (warmest toward the sun), warm sun disc with glow, soft moon disc with subtle shading and halo, and a three-layer procedural star field (fades in at night, hidden below the horizon). All colours/intensities are uniforms driven by the cycle script.
- `scripts/world/day_night_cycle.gd` (class `DayNightCycle`, node `DayNightCycle` in `scenes/world/world.tscn`): `cycle_duration = 600 s` (10-minute loop), starts at `start_time = 0.70` (golden hour, sun ~15° up). `time_of_day` 0 = midnight, 0.25 = sunrise, 0.5 = noon, 0.75 = sunset; `advance(seconds)` and `set_time_of_day(t)` are testable directly. `auto_advance` runs it in `_process`.
- **Sun** (`Sun` DirectionalLight3D): warm golden `1.0, 0.72, 0.50` at the start, `1.0, 0.85, 0.66` by day, up to 1.46 energy, turns orange at the horizon and fades out below it; soft shadows, `directional_shadow_max_distance = 48 m`. `orbit_tilt_deg = 32` (noon sun 58° up).
- **Moon** (`Moon` DirectionalLight3D): rides opposite the sun, cool blue `0.62, 0.74, 1.0`, up to 0.34 energy, casts soft shadows only at night. Both lights use `sky_mode = Light Only` — the discs come from the sky shader.
- **Sky:** zenith/horizon/haze colours blend night ↔ day ↔ dusk by sun height (`daylight`, `twilight`, `night`, `star_intensity`). Radiance cubemap is 128 px, `process_mode = Incremental` (not rebuilt every frame).
- **Ambient:** colour-driven (`AMBIENT_SOURCE_COLOR`) with `ambient_light_sky_contribution = 0.6` so the sky adds its own dusk colour; at twilight the ambient picks up a warm purple-orange tint (`ambient_dusk_color`) and holds a floor (`ambient_dusk_min_energy = 0.32`) so unlit hill faces keep their shading instead of turning black. Night energy is 0.95 against the sky blend so effective night brightness stays the same as before.
- **Fog:** depth fog colour always matches the current horizon haze (`haze_color`), `fog_sky_affect = 0.15`. Daytime depth fog runs 44–200 m (trails and mid-ground hills sharp, distant peaks hazy); night pulls in to 16–100 m. Height fog (`fog_height = 1.2 m`, `fog_height_density` 0.09 day → 0.18 night, +0.04 at twilight) keeps haze on the ground. `volumetric_fog_enabled = true` (density 0.006 day → 0.010 night, +0.010 at twilight) plus a `GroundFog` `FogVolume` (box 140 × 18 × 140 m, `FogMaterial` with `height_falloff = 0.8`, `edge_fade = 0.35`, density 0.018 day → 0.022 twilight) that follows the active camera 1.15 m below it.
- **Renderer note:** volumetric fog and fog volumes only render in Forward+; the project's Android renderer is `mobile`, so on the Poco the ground-hugging haze comes from the depth height fog, and the volumetric settings take effect if the project is switched to Forward+.
- **Tests:** `tests/test_day_night.gd` (123 checks — scene wiring, 10-minute loop, wrapping, noon/sunset/sunrise/midnight states, sun & moon energies/colours/orientation/shadows, sky uniform updates, stars, fog colour tracking horizon haze, volumetric/height fog values, GroundFog follow + auto-advance).

## Look pass (CC0 assets, branch `look-cc0`)

- **Forest props:** `scripts/world/forest_props.gd` (`ForestProps` node in `world.tscn`) scatters low-poly pines, rocks, bushes and grass tufts with `MultiMeshInstance3D`. Every terrain chunk is batched into 3 × 3 culling cells (`prop_cell_size = 32 m`): each cell's MultiMeshes carry their own AABB, so frustum culling, the per-type view ranges and the Sun's shadow pass skip off-screen and far cells instead of drawing whole 96 m chunks. Shadow casters (pines, rocks) also toggle `cast_shadow` per cell from camera distance (on within the Sun's `directional_shadow_max_distance`, off 10 m past it), so the shadow pass only draws cells that can produce a visible shadow. Placement samples a cached per-chunk grid from `TerrainGenerator` (`get_chunk_prop_grid`) on the same triangle diagonal as the mesh and shader, keeping roads, mud trails, streams and the spawn pad clear; pines line a 22 m roadside corridor and scatter as sparse lone trees across the open hills. Headless dummy renderer keeps no MultiMesh buffer, so `tests/test_forest_props.gd` checks the exact placements fed to the MultiMeshes plus the cell/MultiMesh hierarchy. Props are built on the main thread per chunk (about 12 ms), 1 chunk per frame at most.
- **Ground shader:** `assets/world/terrain.gdshader` blends six PolyHaven CC0 textures (grass, forest floor, rock, mud trail, wet mud, asphalt) with world-space UVs, mottled macro variation, ruts, a worn centre stripe and wet stream banks; `tex_amount = 0` falls back to the flat painted colours.
- **Lighting:** golden-hour sun/ambient/sky palette in `day_night_cycle.gd` + `day_night_sky.gdshader` (warm sun glow and haze band toward the sun, cooler zenith, softer shadows), ACES tonemap with contrast 1.08 / saturation 1.10.
- **Tests:** `tests/test_forest_props.gd` (42 checks with a fixed terrain seed — counts, per-cell MultiMesh hierarchy and counts, material/texture bindings, view ranges, distance-based shadow casting, road/mud/stream/spawn clearance, roadside corridor share + sparse open-hill pines, mesh/shader grid agreement, determinism, build time, placements reproduced in the MultiMeshes).
- **Assets:** everything under `assets/cc0/` is CC0; sources, licence proof, what changed and re-download scripts are in `LICENSES.md`. Recoloured foliage textures are regenerated with `tools/recolour_foliage.py`.

## How the bike works

- The `Bike` root is a single `RigidBody3D` (mass 85 kg, custom centre of mass), driven entirely from `scripts/bike/bike.gd` `_integrate_forces` — no `VehicleBody3D` and no jointed parts.
- Two raycast wheels (`FrontWheelMount`, `RearWheelMount`) give spring/damper suspension each tick. Coulomb tire forces handle grip, braking and drive; the brake never reverses.
- A PD upright stabiliser holds the body upright; cornering lean is visual only, on `VisualPivot.rotation.z = -lean`. The `RiderCamera` rolls a fraction of the lean to soften turns.
- Parked = frozen static body; mounted = unfrozen and accepts rider/touch input via `set_inputs` / `clear_external_inputs`.
- Surface meta (`surface_type`, `surface_grip`) on colliders sets grip; water depth adds drag and a lower speed cap. Hooks for damage (`wheel_front_factor`, `chain_force_factor`, ...) and `pedal_blocked` are in place for Phase C / survival.

## Scene tree (`scenes/bike/bike.tscn`)

```
Bike (RigidBody3D + bike.gd)          mass 85, custom COM (0, 0.55, 0.05), raycast suspension
├── CollisionShape3D                  BoxShape3D 0.45 x 1.15 x 1.35
├── FrontWheelMount (Marker3D)        front axle ray origin (0, 0.56, -0.59)
├── RearWheelMount (Marker3D)         rear axle ray origin (0, 0.56, 0.56)
└── VisualPivot                       leans on Z; holds the rig + rider camera
    ├── Rig (BikeRig)
    │   └── Model                     assets/bike/red_bicycle.glb (trail bike, 1 unit = 1 m)
    └── RiderCamera (Camera3D)        first-person view (0, 1.42, 0.22), fov 76
```

Forward is `-Z`. The GLB hierarchy is `Bicycle/{Frame, RearWheel, Crankset/{PedalRight, PedalLeft}, SteeringPivot/{ForkAndBars, FrontWheel, ShifterRightPaddle, ShifterRightTrigger, ShifterLeftPaddle}}` with a 24° steering rake and 0.36 m wheels.

## Bike rig

- **Model**: `assets/bike/red_bicycle.glb` (user-provided trail bike with embedded PBR textures). The old Prisma3D frame export, generated wheel scene and their build tools were deleted.
- **`scripts/bike/bike_rig.gd`** (class `BikeRig`) is visual only; `bike.gd` calls `update_rig(delta, forward_speed, steering, throttle, brake, front_rpm, rear_rpm, front_lift, rear_lift, gear)` each physics frame and `reset_rig()` on respawn:
  - Wheels roll forward with negative X rotation; cranks turn while pedalling at `wheel_rpm / gear_ratios[gear-1]`, pedals counter-rotate to stay level.
  - Steering rotates the `SteeringPivot` around its raked local Y axis, preserving its rest transform; the front wheel slides along the fork with suspension travel.
  - Each shift pulses the GLB shifter parts: downshift paddle `rotation.y` negative, upshift trigger positive, left paddle trims; all spring back.
- No rider mesh and no brake cables (per user decision).

## Tuning (Inspector on `Bike`)

| Group | Setting | Value | Effect |
|---|---|---|---|
| Drivetrain | `gear_max_speeds` | 3.6 / 5.2 / 7.0 / 8.8 / 10.8 / 13.0 / 15.5 m/s | top speed per gear, G1..G7 |
| Drivetrain | `gear_drive_forces` | 560 / 430 / 340 / 270 / 235 / 210 / 190 N | low gears pull hard uphill, high gears trade force for speed |
| Drivetrain | `gear_ratios` | 0.65 / 0.95 / 1.35 / 1.85 / 2.5 / 3.25 / 4.2 | wheel turns per crank turn (low gears spin cranks fast) |
| Drivetrain | `max_forward_speed` | 15.5 m/s | global cap, ~56 km/h |
| Drivetrain | `default_gear_index` | 3 (G4) | starting gear |
| Steering | `max_steer_low_speed_deg` | 36° | full lock at rest, shrinks with speed to ~2° at 15 m/s |
| Lean | `max_lean_deg` | 35° | visual lean in corners |

Suspension springs live on `Bike` (`front_spring_stiffness` 6500, `rear_spring_stiffness` 7200, `front_damper` 800, `rear_damper` 850, `rest_length` 0.26): ~0.06 m sag at rest with the root at ground height.

## Engine gotchas found while building this (Jolt, Godot 4.7.2)

- Forward drive is applied along the bike's forward vector (`-Z`), and steering is positive to the right (yaw -Y); the rig mirrors that sign when turning the handlebars.
- Vehicle physics is all custom in `_integrate_forces` (raycast suspension + Coulomb tires), so Godot wheel classes are not involved.
