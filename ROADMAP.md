# Roadmap — v0.1

Locked scope until v0.1 exports and runs smoothly on the Poco M6 5G.

1. **Physics shell** — `VehicleBody3D` bike, upright with machinery locked, visual lean, placeholder boxes. **Done.**
2. **Mobile touch controls** — transparent on-screen pedal, brake, steer, reset on the same InputMap actions as keyboard. **Done.**
3. **Bike rig** — own Prisma3D low-poly frame + generated wheels, brakes, chain, cranks, levers under `VisualPivot` (no rider, no brake cables). **Done.**
4. **Endless procedural terrain world** — 64 m low-poly chunks (16 × 16 vertices) streamed around the player, seamless edges, background-thread collision shapes, despawn far chunks, procedural dirt trails following valleys (carved graded grooves + shader dirt ribbon), grass/dirt/rock/grain shader, random seed each launch, flat spawn pad with player + parked bike, automatic 8-minute day-night cycle (5 min day, 3 min night) (procedural sky shader, warm sun, soft moon, stars, horizon haze, volumetric + ground-hugging fog) (`scenes/world/world.tscn`). **Done.**
5. **Phase B — world POIs, loot, two bikes** — deterministic rare roadside garages (~200 m apart; rare clean swappable bike or wrecked bike with loose Broken/Rusted parts + scrap), rare roadside shacks (individual food/water pickups with a toast on pickup), sparse wild berry bushes, night shelter zones with Rest until Sunrise, aim-based Interact on foot (screen-centre crosshair over loot, berries, clean bike, parked bike, shelter volume and stream water), and the opening picker to choose the Trail MTB or Gravel Runner. **Done** (headless + Xvfb renders; on-device feel unverified).
6. **Phase C — bike damage & repair** — condition 0..1 on 5 parts (front/rear wheel, chain, brakes, fork), slow surface-scaled wear, crash/hard-landing damage via `hard_impact`, worn/broken parts scaling or stopping drive/braking/rolling, repair with matching part item + 2 Scrap (Broken/Rusted/Old/Flawless = +25/50/75/100%), and the 3D `RepairView` modal opened from the Status button (rotatable showcase of the active bike, condition bars, recipes). **Done** (headless + Xvfb render; on-device feel unverified).
7. **Phase D — sounds and music** — original generated SFX/loops (bike tires per surface, chain whir, wind, brake scrub, gear/impact, footsteps/wading, mount/dismount, UI/event one-shots including repair and shelter rest) + calm day/night/picker music loops crossfading with the day/night cycle and picker, plus CC0 world ambience beds (day birds/wind, night crickets, stream water). Split `Music` / `SFX` / `Ambient` buses, autoload `Audio` manager, no mute button (phone volume only). **Done** (headless tests + imported assets; on-device mix unverified).
8. **Android export** — release APK built (arm64-v8a, signed, bicycle launcher/adaptive icon, Godot splash disabled, package `com.hetmalik7.bicyclegame`, v0.1.0). Remaining: run on the Poco, check touch feel, cutout/safe area, FPS and audio mix. **Next.**

Paused (user chose terrain first): one track with start/finish line, run timer and restart button.

Out of scope until v0.1 ships: traffic, shops, upgrades, water, props, seed UI.
