# Decals

Both kinds are drawn by `goluwa/render3d/surfaces/projected_decals.lua`: a compute pass over the gbuffer and the same GLSL on ray hits. Surfaces take them unless they opt out: a material with `DecalReceiver` 0, or a visual with `ReceivesDecals` false (gbuffer only, ray hits read just the material). Terrain materials set `RECEIVE_TERRAIN`, which keeps object decals off them. Translucent surfaces run the same GLSL in the translucent pass, not on ray hits. A material with `Modulate` (Source `DecalModulate`) multiplies the surface in gamma space, grey changing nothing.

- Placed decals: the `decal` component, saved with the scene. Any change rebuilds the whole buffer and its grid, so do not spawn them while playing.
- Marks made while playing: `goluwa/render3d/surfaces/runtime_decals.lua` (`Add`, `Remove`, `Clear`, `Query`). A fixed pool where the oldest gives way, also per cell of a 3d hash, which bounds the cost of a pixel. A change writes only its record and buckets into staged tables.
- Marks are boxes drawn over the placed decals. `Parent` keeps one on an entity as it moves (not as a skinned mesh bends). They are not saved or replicated, have no terrain relief, and are off with `r_projected_decals`.
- Bullet holes (`addons/game/lua/bullet_impacts.lua`) are marks, their material picked by surface from Garry's Mod's decals (`addons/game/lua/impact_decals.lua`), or a generated one without the game.
- Flesh hits throw cpu particles (`addons/game/lua/blood.lua`) that leave a splat mark on the first still thing they hit. `OnImpact` on a cpu emitter takes a particle away by returning true and lets it fly through by returning false.

Tests: `test/tests/render3d/runtime_decals.lua`, `addons/game/tests/render3d/weapon_hit.lua`.
