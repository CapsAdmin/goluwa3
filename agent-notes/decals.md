# Decals

Both kinds are drawn by `goluwa/render3d/surfaces/projected_decals.lua`: a compute pass over the gbuffer and the same GLSL on ray hits. A surface takes them only when its material sets `DecalReceiver` (`RECEIVE_TERRAIN`, `RECEIVE_STATIC`); the default is none.

- Placed decals: the `decal` component, saved with the scene. Any change rebuilds the whole buffer and its grid, so do not spawn them while playing.
- Marks made while playing: `goluwa/render3d/surfaces/runtime_decals.lua` (`Add`, `Remove`, `Clear`, `Query`). A fixed pool where the oldest gives way, also per cell of a 3d hash, which bounds the cost of a pixel. A change writes only its record and buckets into staged tables.
- Marks are world space boxes drawn over the placed decals: they do not follow moving things, are not saved or replicated, have no terrain relief, and are off with `r_projected_decals`.

- Source maps opt in their world geometry shaders, not model ones. Bullet holes (`weapon_effects`) are marks where the surface takes decals and does not move, and sprites everywhere else.

Tests: `test/tests/render3d/runtime_decals.lua`, `addons/game/tests/render3d/weapon_hit.lua`.
