# Surface conditions

Fire, frost and water (and game kinds such as poison) that cover patches of the static world: cells of the surface cache simulated on the GPU and read by the gbuffer (char, embers, frost, wet film), plus particles (smoke, embers, mist, steam), procedural flame sheets and pooled point lights. Things that move are not part of the field; they react through exposure.

Start from `goluwa/render3d/surfaces/conditions.lua` (records, apply and step passes, readbacks, gbuffer GLSL, lights), `surfaces/conditions/*.lua` (the engine kinds), `surfaces/condition_particles.lua` and `surfaces/condition_sheets.lua`. Example: `addons/examples/lua/examples/render3d/surface_conditions_demo.lua`.

## The field

- A cell is a cell of the surface cache (`surfaces/surface_cache.lua`) at `PIN_LEVEL` (0.4 m with the default cell size), one per axis a surface faces, so the two sides of a wall are separate cells. A cell with conditions is pinned to a record: pinned cells are never swept out or given up, and the gbuffer finds them with a lookup that never claims. A pass pins a cell with `surface_cache_pin` (`GetPinGLSL`), which claims the slot when needed and hands the record to make to one thread; the others get -1 for that step.
- A record holds where the ray found the surface, its normal, the material's flammability (the `effect_response` feature, from a table per scene material row), whether it is thin fuel (alpha tested or bending) and whether it is open to the sky along the precipitation, then every kind's channels (public: the gbuffer and `Query` read them) and state (private), as floats.
- Kinds are GLSL. Each cell steps on its own and only writes itself; what it does to a neighbour goes through the neighbour's inbox (`send_<message>`, added or maxed in fixed point) and is taken in at the start of the neighbour's next step. Reading a neighbour (`sim_load`) sees it as it is, mid step.
- `surface_conditions.Apply(kind, position, radius, amount, normal)` and `Set(field, position, radius, value, normal)` queue operations; the apply pass casts a grid of rays along `-normal` and a sphere of rays around the point, pins what they hit and sends the kind's `apply` message (or writes the field). The step pass runs at `TICK` over every record. Rays skip instances that move (`instances.SetDynamic`, written by the scene bridge), so the field only exists on static geometry, and the gbuffer skips the field for dynamic instances.
- `Query(position, radius, channel)` reads a CPU mirror of the records copied back a few frames late, only while someone asked in the last two seconds. `Step(dt)` and `Simulate(seconds)` run the queued applies and steps at once and read back before returning, for tests and tools; the frames step the field by themselves. `Clear()` unpins every cell. Remaking the cache (its cell size) drops the field.
- The surface cache pass runs the field (`surface_cache.AddUpdater`), so with `surface_cache` off or without ray queries nothing simulates.
- Weather: a cell open to the sky takes wetness and snow from `surface_weather`, so a fire under a roof keeps burning in the rain. Openness is traced once per precipitation direction.

## GPU side

- The gbuffer blends the four pinned cells around a point, warped along the surface like the cache's other cells, renormalised over the cells that exist so the edges stay soft, and only inside the bounds of the field (read back, grown by every apply).
- In the gbuffer: sample the field, let kinds' `glsl.weather` adjust the weather (heat melts snow, frost removes the rain film), then `apply_surface_conditions`. It returns how much of an alpha tested surface is consumed, which the gbuffer discards with a dither (burnt leaves disappear; their shadows do not). Wet looks use `apply_surface_wetness` (the same function rain uses) and films `add_surface_film`. Snippets must take noise from the effect position `e.P`/`e.N` (object local), not from world position.
- Looks come from a procedural tileable noise texture (`GetNoiseTexture`, triplanar), never from per pixel hashing.
- Sites: each step, the cells whose kind's `site` returns something write a site (position, normal, four values) into that kind's range of the site buffer, with counts and value sums in the header. Particles spawn from them (rates from the read back sums), the sheet renderer draws flame sheets per site over the kind's whole range and drops the ones past the live count, and lights cluster the read back sites of kinds with a `light`.
- Flame sheets are camera facing quads along world up with a soft depth fade. They are partly opaque OIT layers plus a smaller additive share: purely additive sheets wash out where many overlap. Anything noise adds to the flame shape must still go to zero inside the quad or the edges show.

## Media

Optical constants come from `media.presets`: frost is `ice` (diffuse reflectance of a semi infinite body), char and ash use the `charcoal` and `ash` reflectances, flame sheet opacity is `media.GetOpacity("flame", ...)`, the wet film's F0 is water's. Embers and flames are blackbody emission; smoke, mist and steam are particles of the shared `conditions` medium.

## Adding a kind

Engine kinds are in `goluwa/render3d/surfaces/conditions/` (listed in `surface_conditions.kinds`); game kinds are files in any addon's `lua/surface_conditions/` (poison is `addons/jrpg/lua/surface_conditions/poison.lua`), found when `conditions.lua` loads, before addon autorun, because the passes are built from the kind list. Kinds cannot be added after the passes are built. A kind has `name`, `channels`, optional `state` and `inbox` (`{message = "add" | "max"}`), and GLSL bodies over `SurfaceCell c`: `init`, `apply` (`amount`), `receive` (`SurfaceInbox m`), `step` (`dt`, returns whether anything is going on) and `site` (returns a vec4); optional `exposure`, `particles`, `sheet`, `light` (`value` is the site value that drives it) and `glsl.common` / `glsl.weather` / `glsl.surface` snippets. Steps use `sim_random`, `sim_random_tangent`, `sim_reach`, `sim_above`, `sim_load`, `sim_weather_wetness`, `sim_wind` and `sim_temperature`. Copy an existing kind.

## Exposure

What touching a condition does to a moving thing. A kind's optional `exposure` list (in the kind file or `surface_conditions.SetExposure(kind, entries)`; jrpg sets the engine kinds' in `addons/jrpg/lua/autorun/render_3d/surface_exposure.lua`) maps a channel to a surface overlay kind ([surface-overlays.md](surface-overlays.md)) with a threshold and intensity.

- The `surface_exposure` component samples `Query` around the bottom of its entity's visuals and drives the overlay's intensity from the level. With `Latch` the level only rises and stays, which is how things stay `charred` after a fire.
- NPCs, the local player rig and sandbox props carry the component; an entity opts in with `surface_exposure = {}`.

## Trying it

Nothing in the game applies the field by itself. Console: `surface_condition <kind> [radius] [amount]` (at the crosshair) and `surface_condition_clear`. The `surface_test` weapon (`addons/game/lua/weapons/surface_test.lua`) applies, cycles kinds and clears by hand; stand an NPC or prop in the result to see exposure.

## Verifying

`test/tests/render3d/surface_conditions.lua` (discovery, spreading, interactions, rain against a roofed fire, the gbuffer change, dynamic visuals left alone, exposure; they step with `Simulate`, the test harness has no surface cache pass) and `addons/jrpg/tests/render3d/surface_exposure.lua`. Judge looks with `Shot` both at a locked EV in daylight and at night with auto exposure: flames are emissive in absolute units and read very differently at the two.
