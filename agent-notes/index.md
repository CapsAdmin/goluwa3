# Goluwa
Goluwa is a game engine written entirely in LuaJIT and ffi, without any third party dependencies except for Vulkan and OS. There is no C code, everything is LuaJIT.

`goluwa/*` is the engine's source code

`addons/*` is the place for examples, experimental scripts, and sub projects that don't fit in the core engine. For example the love2d wrapper, garrysmod wrapper, ui gallery and more exist there. Addons are implicitly loaded once the engine starts from autorun directories. It works similar to how garrysmod addons work.

`storage/*` is for logs, caches, settings and other dynamic data.

`test/*` is the test suite.

# Running
Use luajit installed on the system. `glw` is a lua script without a .lua extension that simply calls into `goluwa/main.lua` with the remaining arguments. Optional engine flags come first, then a command, followed by the command's arguments. `main.lua` sets up a default global environment globals, but scripts mostly uses import statements, ie `local Vec3 = import("goluwa/structs/vec3.lua")`

- The file watcher is off by default, pass --hot-reload to reload lua files on change while developing
- `--exit-on-error` makes the engine exit on a Lua error (and on a Vulkan validation message when the layers are on) instead of running forever. `--vulkan-validate` enables the Vulkan validation layers (off by default), which roughly triples CPU frame time, so never benchmark with it

- Always pass `--background` and `--exit-on-error` when launching the engine with a window (`--2d`, `--3d`, `shot`, `test`, screenshots, ad hoc scripts). `--background` opens the window minimized so it does not steal the user's focus (Wayland), and `--exit-on-error` makes errors exit instead of hanging. Add `--vulkan-validate` when the change touches rendering or Vulkan usage, so validation messages are reported (and exit, with `--exit-on-error`). Example: `luajit glw --2d --background --exit-on-error --screenshot lua "./tmp/script.lua"`. Performance measurement keeps `--background` and leaves `--vulkan-validate` off (it triples CPU frame time).

- The engine in --3d mode starts in about 2 seconds, --2d is less than one second, and --cli/--headless is instant. Therefore, using `timeout` for more than 20 seconds is most likely not needed.

- If you need to write a temporary script to run, write it in `./tmp/`

- Run a single lua script: `luajit glw --2d --one-frame lua "./tmp/path/to/file.lua"`

- Run a single test file with name pattern: `luajit glw test render2d/render2d.lua --name-pattern="Graphics render2d blend modes visual"`

- Run all test files in a directory: `luajit glw test render2d/`

- Running the whole test suite is expensive and may cause vram errors due to the constrained environment. Prefer not to run the whole test suite.

- Run inline lua: `luajit glw --2d --one-frame lua "print('hello')"`. For scripts that span multiple lines, prefer the cycle of writing the script in ./tmp/, run, edit, run again, etc

- When running the engine without the `--one-frame` or `--screenshot` flag, it will run forever. In which case you must use the timeout command or call `system.ShutDown()` manually at some point

- `--cli` scripts keep the engine running after the script finishes (`--exit-on-error` only ends it on a Lua error). End scratch scripts run with `--cli` with `os.exit(0)`, or use `--one-frame` in 2d/3d mode. A hung run blocks the call until its timeout.

- Scratch scripts that flip a pvar must use `pvars.SetSession`; `pvars.Set` writes the user's `pvars.txt` for good. Pvars that shaders and passes are built from ("build time" ones like `r_rt_hit_*`) are read when the passes are made, before a script runs, so a script's `SetSession` comes too late for them: put `GOLUWA_PVARS="key=value key=value"` in the environment instead.


# Git and testing

- Never commit, stage, stash, reset, checkout, branch or push unless the user explicitly asks for it in their latest message, and don't ask whether to. Permission is per request and never carries over: being asked to commit earlier in the conversation, or having committed before, is not a reason to commit again after new work. Finish the work, leave it uncommitted in the working tree, and list what changed. Do not undo or rewrite commits that already exist unless told to. Read-only inspection (`git status`, `git diff`, `git log`) is fine. Never `git stash` for a baseline, use a copy or worktree.
- When asked to commit: no git identity is configured, use `git -c user.name=CapsAdmin -c user.email=eliashogstvedt@gmail.com commit`. To split mixed files, stage hunks with `git diff -U0` and `git apply --cached --unidiff-zero`, and `luajit -bl` each staged file first.
- Commit as several single-purpose, independent commits, never one commit for everything. Each commit covers one concern (a fix, a feature, a theme, a test change) with the tests that go with it, and must stand on its own: no commit may rely on a hunk from a later one. Order them so dependencies come first. When one file carries changes for several commits (a shared theme or base file), split it by hunk, or rebuild each intermediate file state from the final version, so every commit contains only its own lines. Afterwards check that the working tree is clean, that it equals the final state from before the split, and that the suite still passes. Write a short lowercase imperative message per commit and no attribution lines.
- By default, verify changes: run the relevant tests, and for visual or in-game work take a screenshot or run the real scene. Report failures with their output and say what was skipped.
- Keep verification short, about 30 seconds: one relevant test file or one harness shot, not long benchmark loops or full suites. The user tests in the real game and reports back, so report numbers honestly and hand over what to test.
- If told not to test, that only means no harnesses, screenshots or in-game checks. Still run the relevant existing tests and make sure the changed scripts compile (`luajit -bl file.lua`).

# Coding rules

"Hot code" is anything called every frame in the update/render loop, or any function invoked in a tight loop.
If you see code that does the below, consider refactoring if relevant to the task at hand.

- Do not worry about whitespace as the formatter will take care of it.

- Never use camelCase. use snake_case for locals and private fields, PascalCase for methods and globals.

- Favor fixing underlying issues rather than patching symptoms.
- Prefer code simplicity and one shared path (e.g. one deformation path for scatter and skinning) over small performance wins. When a change trades performance between scenes (visibility buffer routing, shadow resolution), report it and leave the choice to the user rather than flipping defaults; they test in game and decide perf tradeoffs.

- Do not write comments by default. The code is the source of truth; name things so it reads on its own. A comment is allowed only for a hack or workaround (driver/GLSL/Vulkan quirk, ordering constraint, a non-obvious invariant that looks wrong but is required), kept to a line or two, right where the hack is. Never write comments that restate code, narrate a change, record history or measurements, or explain how a system works. If it is generally useful to know about a system, put it in `agent-notes/` instead.

- Do not write backwards-compatible code unless asked to. This repository is the only consumer of the APIs you write, so if you change an API, update every consumer in this repository, don't preserve the old signature or add shims.

- Do not normalize arguments. If a function takes in a texture object, then you must assume that the caller will always pass a valid texture object.

- Favor errors over silent failures, but beware of complex error handling in hot functions. In hot functions it is favorable to just let luajit error naturally in case of the wrong type passed.

- Don't call `obj:IsValid()` defensively/speculatively, only call it when you already know that the object's validity can genuinely be in question

- Do not write defensive code like "if obj.SetFoo then obj:SetFoo() end". assume the function exist. If obj is an object that you feel is missing a helper function, add the function at the object's source.

- Never create functions (closures) inside hot code. This allocates a new closure per call and causes jit to abort tracing. Hoist them to module level or an outer scope that is evaluated once. 

- Prefer long functions. Do not extract code into a local function unless the same logic is used elsewhere.

- If you do need a local helper function or a cache variable that's only consumed by one function, place it as close to the caller as possible and limit its scope with a `do...end` block:

```lua
do
    local function compute(str) return #str * #str end
    local cache = {}

    function mylib.Hash(str)
        if cache[str] then return cache[str] end
        local x = compute(str) + compute(str)
        cache[str] = x
        return x
    end
end

function mylib.SomethingElse() end
```
- Avoid creating local variables that are just used in one place.
```lua
local this_is_a_variable = x + y
compute(this_is_a_variable)

```
do this instead
```lua
compute(x + y)
```

- Prefer using `import` at the top of the script. In case of circular dependency, see how import.loaded is used

- If you are using a library like render2d, and it's missing functionality, AND the functionality is generally useful, add it to render2d. The same can be applied for standard lua libraries like string, table, math, etc functions. see for example goluwa/string/* for string library extensions.

- Use functions like table.merge, math.clamp, math.lerp, etc, over creating local functions that duplicate existing functionality

- Prefer using ffi.cdef and ffi.typeof at the module level, never adhoc inside of a hot function.

- When declaring ffi types, prefer using ffi.typeof to create anonymous localized types rather than ffi.cdef, as ffi.cdef creates global type definitions.

# Notes
System specific notes live in `agent-notes/`. Read the relevant file before working in that area.

- [agent-notes/testing.md](agent-notes/testing.md): how the test runner runs files, the timing report, the `--slow` tier, keeping tests fast and independent
- [agent-notes/screenshots-and-cameras.md](agent-notes/screenshots-and-cameras.md): `Screenshot`, `Shot`, moving the camera, saved views (named camera/time/climate per scene: check `views` before asking for a view), recording frames for analysis (`FrameRecorder`: gpu passes over a clip, sheets, video)
- [agent-notes/debugging-and-profiling.md](agent-notes/debugging-and-profiling.md): print helpers, the JIT profiler, optimization notes
- [agent-notes/mcp.md](agent-notes/mcp.md): the always-on MCP server in every instance, probing a running client and server (`addons/mcp/mcp`)
- [agent-notes/jit-trace-aborts.md](agent-notes/jit-trace-aborts.md): reading trace aborts from `jit.log`, side trace register failures and how to restructure code, retries and `tryside`
- [agent-notes/performance.md](agent-notes/performance.md): measuring CPU/GPU time correctly, benchmarks, JIT pitfalls, startup time (the STARTUP tab and the `startup` timers)
- [agent-notes/render3d-lighting.md](agent-notes/render3d-lighting.md): the surface light cache (`world_cache`), the air cache for media (`air_cache`), the screen GI (`radiance`, ReSTIR), the path traced reference (`r_pass_path_trace`), caustics (`r_pass_caustics`), fog, sky, clouds, water, shadows, exposure, the camera lens (ghosts, sunstar, vignetting, `lens.*` presets), material and shading pitfalls
- [agent-notes/shaders.md](agent-notes/shaders.md): shaders are plain Slang (no glsl module), with engine helpers in a shared prelude: static globals, single bracket attributes, buffers and pointers, the generated entry points and what Slang drops or renumbers
- [agent-notes/render3d-pipeline.md](agent-notes/render3d-pipeline.md): surface features and the auto packed gbuffer, Vulkan/GLSL pitfalls, GPU culling, instancing, LOD, scene view, Test3D
- [agent-notes/particles.md](agent-notes/particles.md): the particle system (gpu pools, one compute pass, lit by the sun, local lights and DDGI or the sky), the particle_emitter_gpu and particle_emitter_cpu (gbuffer instancing) components, rain, snow, collision, measuring
- [agent-notes/gpu-scene.md](agent-notes/gpu-scene.md): the scene store (`goluwa/render3d/scene/`), the gpu side description of the world that ray queries trace against and the main view and shadow maps cull and draw from
- [agent-notes/cluster-lod.md](agent-notes/cluster-lod.md): cluster hierarchy for large static models, the per frame cluster cull and draw, the ray traced cuts, pitfalls
- [agent-notes/tessellation.md](agent-notes/tessellation.md): height mapped materials drawn as displaced geometry (`HeightTessellate`, `r_tessellation*`): the compute cull and rates, the vertex stage, the rules that keep it watertight across seams, what it does not do
- [agent-notes/vfx.md](agent-notes/vfx.md): sprite batches, ribbon trails, bursts, flash lights and timelines (the engine side of effects)
- [agent-notes/surface-conditions.md](agent-notes/surface-conditions.md): fire, frost, water (and game kinds like poison) on patches of the static world: pinned surface cache cells simulated on the GPU and read by the gbuffer, async queries, flame sheets, smoke/ember particles, adding a kind, exposure (what touching a condition does to a moving thing)
- [agent-notes/fluid-volumes.md](agent-notes/fluid-volumes.md): simulated and procedural gas volumes (smoke, fire, poison, steam, fog banks): the grid solver, combustion and blackbody emission, emitters and splats, the light atlas, raymarched versus froxel rendering, stats readback
- [agent-notes/led-screens.md](agent-notes/led-screens.md): animated LED matrix signs (`led_screen` component): render2d layers drawn live into a small framebuffer, quantized and expanded into an emissive dot texture that lights the scene
- [agent-notes/decals.md](agent-notes/decals.md): placed decals versus marks made while playing (`runtime_decals`), which surfaces take them, limits
- [agent-notes/surface-overlays.md](agent-notes/surface-overlays.md): timed, animated or lasting looks on one visual (magic looks, status looks, charred): layers, kinds, the gpu evaluation
- [agent-notes/scatter.md](agent-notes/scatter.md): scatter sets, models (grass, rocks, trees) grown on surfaces on the gpu: set rules, passes, pitfalls
- [agent-notes/procedural.md](agent-notes/procedural.md): the procedural asset core (engine: libraries, gpu texture kinds, mesh builder with hard surface pieces, model configs; addon: editor, gallery) and the props addon (furniture)
- [agent-notes/foliage.md](agent-notes/foliage.md): procedural trees, grass, rocks and plants (addons/foliage), their textures, model assets and scatter sets
- [agent-notes/terrain-streaming.md](agent-notes/terrain-streaming.md): the Limcore Terrain project (heightmap clipmap, tessellation) and what was taken from it for tiles
- [agent-notes/crysis.md](agent-notes/crysis.md): Crysis level loading, terrain, vegetation, water, performance
- [agent-notes/unreal.md](agent-notes/unreal.md): Unreal editor projects (UE4/UE5 packages, Oodle payloads, material graph baking, units)
- [agent-notes/ut2004.md](agent-notes/ut2004.md): Unreal Tournament 2004 maps (UE2 packages, BSP, static meshes, terrain layers, material chains, units)
- [agent-notes/navigation-and-npcs.md](agent-notes/navigation-and-npcs.md): probed-grid pathfinding, NPC prefabs that walk with Source animations, simulation LOD
- [agent-notes/cloth.md](agent-notes/cloth.md): the gpu cloth solver shared by props (flags, flag strings, `parts.cloth`) and Source 2 character cloth: constraints, wind pressure, colliders and pushers, pins, ropes and stitches
- [agent-notes/physics.md](agent-notes/physics.md): solver, stress testing, impacts and contacts, buoyancy, Source props, physgun, toolgun and constraint entities, game undo history
- [agent-notes/boids.md](agent-notes/boids.md): ambient animal flocks from Crysis models (walking, hopping, flying, swimming), the behaviours ported from CryEngine, spawning on Crysis levels
- [agent-notes/vehicles.md](agent-notes/vehicles.md): car, motorbike, boat and plane (wheel joints, balance, buoyant hull, aerodynamic surfaces), seats, sitting and steering poses, the seat camera
- [agent-notes/characters.md](agent-notes/characters.md): the shared character (controller, pose state, biped skeleton, drivers, sockets)
- [agent-notes/weapons.md](agent-notes/weapons.md): weapons in the right and left hand and on body mounts, button routing, selection, posing both hands
- [agent-notes/fishingmod.md](agent-notes/fishingmod.md): the fishing building blocks ported from the Garry's Mod addon (rod, hook, bait, fish, seagulls, spawning) and pac3 outfits as prefabs
- [agent-notes/animation-and-source.md](agent-notes/animation-and-source.md): skeletal animation, Source content, threaded codecs
- [agent-notes/pac3.md](agent-notes/pac3.md): the pac3 addon, which turns Garry's Mod pac3 outfits into prefabs
- [agent-notes/scene-export.md](agent-notes/scene-export.md): saving a scene as a directory with its materials, textures and models, the `.mesh` model file
- [agent-notes/blur.md](agent-notes/blur.md): the shared linear blur (Gaussian pyramid with exact level widths, cascade weights for any radial PSF, far Gaussians, edge modes), what does not belong there
- [agent-notes/texture-compression.md](agent-notes/texture-compression.md): the gpu block compressor (bc7 mode 6, bc5, bc4, mips) that writes dds files, how it is verified, limits
- [agent-notes/moondust.md](agent-notes/moondust.md): the runtime x86-64 assembler (`goluwa/moondust.lua`): operands and sizes, absolute addresses and r11, keeping data alive, breakpoints, checking encodings with LuaJIT's disassembler
- [agent-notes/material-baking.md](agent-notes/material-baking.md): baking flag derived roughness, metallic, normals and tints into cached compressed textures (`r_bake_materials`), what is not baked yet
- [agent-notes/networking.md](agent-notes/networking.md): server/client, replication, players, visibility, ownership and permissions
- [agent-notes/examples.md](agent-notes/examples.md): example galleries made of segments (small local space scenes), stations, `GALLERY_SEGMENT`, anchored saved views
- [agent-notes/addons.md](agent-notes/addons.md): how addons mount, depend on each other and autorun; the `game` base and the `sandbox` and `jrpg` gamemode addons; where binary files go (the goluwa-assets repository, never this one), how they are downloaded and published
- [agent-notes/hot-reload.md](agent-notes/hot-reload.md): how `--hot-reload` reloads modules, the import graph, state that survives, pipeline rebuilds, limits
- [agent-notes/prefabs-and-scripts.md](agent-notes/prefabs-and-scripts.md): prefabs, the script component, the use system, finding entities by where they are (`spatial.lua`)
- [agent-notes/ui.md](agent-notes/ui.md): render2d/ui widgets, entity construction, input history, autocomplete, undo, icons, asset browser
- [agent-notes/wrappers.md](agent-notes/wrappers.md): macos notes, Love2D and Garrysmod wrappers
- [agent-notes/android.md](agent-notes/android.md): the NativeActivity shim, building and deploying the APK, the emulator, bionic and platform layer differences
- [agent-notes/vulkan-raytrace.md](agent-notes/vulkan-raytrace.md): hardware ray tracing facts and gotchas
- [agent-notes/dlss.md](agent-notes/dlss.md): NVIDIA DLSS super resolution and ray reconstruction through NGX (`r_aa dlss`, `dlss_rr`): setup on Linux, the passes, NGX pitfalls
- [agent-notes/frame-generation.md](agent-notes/frame-generation.md): generated frames between rendered ones, the ui layer, the frame pacer's present thread, what not to change at runtime
- [agent-notes/data-driven-effects.md](agent-notes/data-driven-effects.md): effects, damage types and status effects as pure data files, clip expressions and scripts, particle shaders with glsl hooks, the effects editor
- [agent-notes/jrpg.md](agent-notes/jrpg.md): `!rpg` mode, damage types, status effects, magic, effect pools, pose actions
- [agent-notes/wind.md](agent-notes/wind.md): the shared wind field (mean, gust fronts, carried swirls) that rain, snow, cloth, vegetation, fluids and the wind audio sample on the GPU and CPU, and its `wind_debug` view
- [agent-notes/audio.md](agent-notes/audio.md): the physically based mixer (delay lines, doppler, ears, reverb buses, loudness normalization, voice stealing), traced acoustics (reverb, occlusion, reflections, materials), impact and contact events (footsteps, physics impacts, scraping, rolling) and their sounds, offline measuring

Harnesses, benchmarks and repro scripts for one specific purpose go in `./tmp/` (git-ignored), never in the repo. Promote only generic, reusable parts into the engine or `test/`.

Notes in `agent-notes/` are for LLMs: keep them short, general and timeless (concepts, durable pitfalls as rules, how to measure). No diary entries, dated findings, session measurements or per-function summaries; the source is the source of truth.

Only rules that apply to everything belong in this file.
