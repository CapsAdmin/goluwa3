# Particles

GPU particle pools simulated by one compute pass and drawn through the translucent passes. Rain and snow are low level systems; `particle_emitter_gpu` and `particle_emitter_cpu` are the editor facing components.

Start from `goluwa/render3d/vfx/particles.lua` (the system; the `Register{...}` fields are documented at its top), `passes/particles.lua`, `precipitation.lua` (rain and snow), `particle_emitter.lua` (shared emitter properties and their lists), `particle_emitter_gpu.lua`, `particle_emitter_cpu.lua`, `particle_shaders.lua`, `medium_lighting.lua`.

## How it fits together

- A system is a pool of `Particle`s in one device local buffer, created when it first has something to show. Its behaviour is glsl bodies (`spawn`, `update`, optional `visibility`, `collide`, `should_spawn`, `shade`) and its own uniform block. Systems are matched by name, so a reloaded module takes over its slot and pool.
- `particles_simulate` is one dispatch over all active pools: dead slots spawn, live ones age, update, collide and get their light. It runs before `translucent`.
- Drawing is the `particles` entry of `translucent_extras.lua`: vertex pulling from the pools by device address; a particle is a capsule along its velocity (never thinner than about a pixel, fading instead) or a camera facing sprite. A system can shape its capsules as motion blurred drops: `streak_fade` (0..1) makes the head bright and the tail fade, `streak_ripple` wobbles brightness and width along the length with a per particle period; both keep the mean coverage. `streak_opacity` is how much of what is behind a capsule it hides while it still adds all its own light: a clear drop passes most of the background on, so an unlit drop fades out instead of drawing a dark rod. Rain, splash droplets and drips use all three.
- Light is computed per particle every few frames and stored, so the draws only read it: the sun through the same chain the froxel fog uses, local lights and DDGI or sky ambient. `medium_lighting.lua` is what fog and particles share; use it for any new medium. A system registers a `medium` (a `media.presets` name) for its phase function and albedo.
- Per slot random numbers come from the generation counter, so respawns differ.

## Precipitation

Rain and snow fill a box around the camera that wraps on every side, so density is constant and teleports cost nothing; each drawn particle stands for several real ones. Rain draws a fixed floor of drops for light rain and one per 16 real drops above it (`RAIN_DRAWN_FLOOR`, `RAIN_DRAWN_PER`), so a downpour gets more streaks rather than only heavier ones. Both collide with the sky columns, and a box wrap is not treated as a fall. `r_feature_precipitation` turns both off. Rain is drawn after TAA (`after_aa`): every frame shows other drops, each streak already is that frame's motion blur, and its motion vectors made TAA drag the background down along the drops.

The droplets splashes throw up are their own system (`rain_splash`): spawned on the first surface under a random point near the camera (the sky columns), kept where that column's rain rate (rain map times `rain_motion`) allows, thrown up and falling back. No raindrop hits anything. Slots come in groups (`SPLASH_GROUP`) that share one impact per `SPLASH_WINDOW`, each droplet thrown its own way, mostly low and slow, a few higher, so a splash is a small irregular cluster rather than every droplet on the same arc from its own point; the count follows the rain rate (one drawn per `SPLASH_DRAWN_PER` real droplets) up to the cap. They spawn in a disc that thins out toward its rim and fades by it, only on flat ground (slanted rain also meets walls, where they would hang in the air). Each drawn droplet stands for a few (`SPLASH_STANDS_FOR`) and is lit like the rain. The columns are read unfiltered (the nearest one): a filtered height at a roof edge blends roof and ground into a height in the air.

Drips off roof and overhang edges are `rain_drip`: a slot tries a random point near the camera and keeps it when the surface the rain meets (the sky columns) drops more than `DRIP_DROP` within `DRIP_REACH` and is flat just inside (with slanted rain the columns also meet walls, whose height changes everywhere), finds the lip by halving, and moves it to the drip point of its `DRIP_SPACING` stretch of edge, placed and weighted by a hash of the stretch: some points drip steadily, most now and then, about a third not at all, and the strength sets the drop's width and how often it falls, so an edge drips unevenly but each spot keeps its own behaviour. A slot that found a lip keeps it for `DRIP_STAY` seconds and lets drops go from it one after another at the local rain rate, so an edge runs in strands; each drawn drip is a wide, long streak standing for `DRIP_STRAND` drops. Drops land at the ground height found next to the lip, not by sky collision: with slanted rain the columns count the fall under the lip as sheltered and never sees them land. Misses retry within a tenth of a second. The sky columns, not the air grid: they follow the rain's own slant and edges are height jumps between them. Look up from 10 m over the camera, not far above it, or the lookup leaves the map's depth range.

## Collision

A system sets `collision = "sky" | "scene_depth" | "rays"` (switchable at runtime) plus a `collide` body that tests the step from the previous position. Helpers from `particles.GetCollisionGLSL`: `particle_stick`, `particle_bounce`, or set `p.life = 0.0` to die.

- `sky`: the topmost surface along the fall from the sky columns (`weather/sky_columns.lua`, nearest column of the finest cascade); only sees tops of things, and only while the weather builds the columns.
- `scene_depth`: the view's depth and normals; only sees what is on screen.
- `rays`: a short ray query per particle against the scene; needs ray tracing, ignores alpha, keep counts modest.

## Emitter components

Plain `GetSet` properties (storable, prefab friendly). `particle_emitter.Step` decides how many particles to spawn per frame for both types, and the editor shows only what each type supports.

- `particle_emitter_gpu`: lit or emissive blended particles; all gpu emitters share one system (`emitters`) with a ring allocated range per emitter and a fixed number of emitter slots. A gpu emitter that finds no free slot or range draws nothing until room frees up instead of erroring, because an error in the pass listener would remove the particle pass for the rest of the session.
- `particle_emitter_cpu`: solid meshes simulated in Lua over ffi arrays and drawn through gbuffer instancing (lit like models). Transparent materials are drawn by single draws in the translucent passes instead. Collision is `none` or budgeted scene `rays`.
- The two backends run different code: a shape or force change that belongs in both has to be made in the glsl of `particle_emitter_gpu.lua` and in `particle_emitter_cpu.lua`.
- The `sphere` shape throws its particles away from its middle and ignores the direction and `Spread`. Use `disc` or `point` for something that has to go a certain way.
- `emitter:BurstAt(count, position, direction)` queues a burst with its own origin, so one shared emitter can serve many bursts; its last argument `side` (`Side` of a clip event) turns the burst around its direction, e.g. along a cut; `Burst(count)` spawns at the emitter's transform. `RatePerMeter` spawns along the path the emitter moved since the last frame, so fast sweeps leave no gaps. Such an emitter throws its particles backwards while it moves, except with the `box` shape, which keeps its own orientation (the clip layer option `Along = {from, to}` lays one between two points). `PathTaper` makes what it leaves thinner over that part of the path (0.3 is 30%) at both ends; the end is where the emitter is now, so nothing has to know where the path will stop. `BurstAt` takes the velocity of what bursts, of which particles get `InheritVelocity`. With `Attach = 1` particles are carried along with the emitter wherever it turns, with the right motion vectors; `Speed`, `Drag` and the like are then relative to it.
- Properties flagged `range` in `particle_emitter.lua` take a number or `{min, max}` (`particle_emitter.GetRange`); each particle draws its own value. Ranges are opt in per property because each costs space in the gpu emitter block; to add one, flag it in the list, read it with `GetRange` in both backends, and give the field `Range = true` in `effects_schema.lua`.
- Band properties (`Size`, `Color`, `Emissive`) are values over the particle's life: a constant, a range, or a curve (optionally a band between two curves, so a particle that is big stays big). The third value of a key is how it gets to the next one: linear without it, `smooth`, `step` or any name of `goluwa/math/easing.lua`. They are baked into sample tables (`particle_emitter.BakeScalar`, `BakeColor`) that the gpu shaders read by device address and the cpu emitter samples directly.
- Damage types can list `Debris` (cpu mesh bursts) for impacts and projectile trails.

## Shaders

A gpu emitter has a `Shader` (default `glow`) and `ShaderParams`. `goluwa/render3d/vfx/particle_shaders.lua` is the registry: `Register(name, {Params, Sprite, Source})`. Numeric params are packed into a fixed number of floats per emitter (16); texture params are looked up by name (vfx textures and flipbooks, then asset paths).

- `Source` is glsl with up to four optional functions, `spawn`, `update` (before drag and integration), `visibility` (multiplied into alpha) and `shade` (after the common shading), compiled into the shared `emitters` system after the common code. The compiler finds them by name, renames them per shader and dispatches by `e.shader`. Every param is a preprocessor name for its slot in `e.params`, so a function that reads a param needs `e` in scope and a local cannot reuse a param name.
- `Sprite` names the texture param: those particles are textured camera facing quads instead of capsules. Flipbooks play at `FlipbookFps` (0 plays once over the life); each starts turned at random unless `Upright`; `Stretch` draws a streak along screen space velocity, as long as the particle moves in that many seconds and trailing behind it; `Length` (meters, or `{first, last}` over the particle's life) draws one of that length whatever the speed, reaching ahead of the particle (particle flag 16, the length in `sprite.x`); `Orientation = "ground"` lays sprites flat. The `sprite` shader draws any texture with no hooks; `puff` is the flipbook smoke and fire look.
- A sprite texture may be a `.vtf` with a Source sprite sheet (`goluwa/render3d/vfx/sprite_sheets.lua`), drawn through a lookup of frame rectangles; the `Sequence` property picks each particle's sequence. Source images have row 0 on top, so their rectangles are flipped for the sprite quad's v.
- A shader's `spawn` can call `particle_make_flake(p, seed, angle)`: the particle becomes a flat piece (flag 32) that tumbles as `update` turns `sprite.x`, smears into a streak with its speed, dims instead of getting thinner than a pixel and skips the system's fade in, which would hide the first frames of a burst. `AfterAA = true` in the definition draws flakes after TAA, which averages glints of a frame away; the layer is only on while something of such a shader is alive. `spark` is built on it: jets per burst, glints, and a flow that takes hold of slow sparks and gathers them into threads (curl noise alone does not gather, it only swirls).
- `Stretch` does nothing for a shader without a `Sprite`: those are capsules, smeared over the system's `streak_time`.
- The glsl is compiled when the passes are built. After registering or changing a shader call `particles.Recompile()`: it rebuilds only `particles_simulate` and throws the compile error while the old pipeline keeps running (`particle_shaders.ParseError` maps it to a source line). Undo a bad shader before recompiling again.
- The game side is `addons/game/lua/particle_shader_library.lua` (data files in `addons/game/lua/particle_shaders/`), edited in the effects editor, see [data-driven-effects.md](data-driven-effects.md).

## Pitfalls

- A block layout table must nest sub layouts as an element; `unpack(...)` in the middle of a table constructor only yields one value (Lua semantics).
- A pass that reads a storage buffer from the vertex stage by address needs barriers by hand: compute to vertex after the dispatch, vertex to compute before it (see `particles_simulate`'s `OnDraw`).
- Systems that depend on ray queries must still work with `GOLUWA_NO_RAY_TRACING=1`.
- `after_aa = true` draws a system after TAA (see [vfx.md](vfx.md), Effects after TAA).

## Feathers and leaves

Things that fall like a leaf or a feather: `Glide` (meters to either side) on a cpu mesh emitter swings them like a pendulum, tilted up to `RockAngle`, `SwayRate` swings a second, tumbling until they have lost their first speed and lying flat once `OnHit = "stick"` caught them. Lying too flat they are only edges from eye height, so they bank as well. Meshes have no opacity of their own: `WearAway` (the last part of their life) raises the cutoff of an `AlphaTest` material, so the alpha of the texture says what goes first. `Curl` (degrees a second around the up axis) turns the way they fly, so a burst goes out as a spiral.

## Verifying

`test/tests/render3d/particles.lua` reads pools back (`particles.Download(system)`) and covers the box, motion, lighting, spawning, collision modes and cpu emitters; also `particle_emitter_gpu.lua` and `particle_emitters.lua` there. `particles_demo.lua` (addons/examples) cycles collision modes. Measure gpu time with the `particles_simulate` scope and the particle draws inside the translucent passes.
