# Roadmap — v0.1

Locked scope until v0.1 exports and runs smoothly on the Poco M6 5G.

1. **Physics shell** — `VehicleBody3D` bike, upright with machinery locked, visual lean, placeholder boxes. **Done.**
2. **Mobile touch controls** — transparent on-screen pedal, brake, steer, reset on the same InputMap actions as keyboard. **Done.**
3. **Bike rig** — own Prisma3D low-poly frame + generated wheels, brakes, chain, cranks, levers under `VisualPivot` (no rider, no brake cables). **Done.**
4. **Endless procedural terrain world** — 64 m low-poly chunks (16 × 16 vertices) streamed around the player, seamless edges, background-thread collision shapes, despawn far chunks, procedural dirt trails following valleys (carved graded grooves + shader dirt ribbon), grass/dirt/rock/grain shader, random seed each launch, flat spawn pad with player + parked bike, automatic 10-minute day-night cycle (procedural sky shader, warm sun, soft moon, stars, horizon haze, volumetric + ground-hugging fog) (`scenes/world/world.tscn`). **Done.**
5. **Android export** — export build, run on the Poco, check touch feel, cutout/safe area and FPS. **Next.**

Paused (user chose terrain first): one track with start/finish line, run timer and restart button.

Out of scope until v0.1 ships: traffic, shops, upgrades, water, props, seed UI.
