# Performance measurement and optimization

Re-measure before trusting any number, including numbers in commit messages or earlier sessions; run-to-run variance is large.

## Measuring correctly

- Never benchmark with `--vulkan-validate`. Always pass `--background`. A stray engine process skews GPU numbers: check `pgrep -af "[l]uajit glw"` first.
- The JIT profiler (`PROF`, see debugging-and-profiling.md) only samples Lua CPU time on the main thread. Time blocked in fence waits does not show up, so a slow frame with an idle profile means a GPU sync. It also attributes C/FFI time to the wrong line, so confirm a hotspot with direct timing before optimizing.
- To see the cpu cost in the frame time, set `r_upscale_height` to 64 so the gpu hardly costs anything. Scale `r_wind_still_pixels` by the same factor (`64 / 1080`), or the plants stand still and their ray traced copies are gone.
- Time with `system.GetTime()`, never `os.clock()` (CPU time summed over all threads).
- A non-zero swapchain acquire / frame fence wait means GPU bound. A near-zero wait with a bimodal frame-time histogram means a mid-frame CPU-GPU drain. The first `render.SubmitAndWait` of a frame blocks until the GPU finishes earlier frames.
- `goluwa/render/gpu_timing.lua` records GPU timestamps per pass plus `gpu_frame` (the time the GPU was busy with the frame, overlapping graphics and async compute counted once). `SetInfo` attaches what a pass worked on; `BeginCapture`/`EndCapture` average scopes over a window. Passes on the async compute queue overlap the frame and run slower than alone, so compare async compute on/off (`GOLUWA_ASYNC_COMPUTE=0`) by `gpu_frame` or wall time per frame, never by pass scopes. The world cache and the air cache were tried on that queue: half a millisecond for ordering rules that are easy to break, so they stay on the graphics queue. Shadow maps record into their own command buffers, which `gpu_frame` leaves out: compare wall time for them.
- Identical code varies between processes (scenes can land in different states, e.g. by draw count). Compare variants alternating inside one process with a throwaway first run, or take medians over several processes, and compare draws per frame to see whether runs are in the same state. Do not measure before the ray tracing scene is ready and loading has finished.
- Every engine start rewrites `storage/userdata/<USER>/pvars.txt`, so runs started at the same time can reset the user's settings. Give each its own folder through the `USER` env variable, with a copy of `pvars.txt`, and delete it afterwards.
- `test/benchmarks/jrpg_arena.lua` (48 npcs fighting) does not replay the same fight for the same seed, as models load on background threads. Three seeds once showed 30 percent fewer hits for no reason, and a calmer fight is a faster one: compare about 18 fights, and the hits and damage along with the frame time. `physics_stress` is exact, but only with a fixed step count (`WARMUP=100 STEPS=60`): a change that only avoids work must leave its `state:` line as it was.
- `test/benchmarks/character_crowd.lua` is 24 dressed people that stand, move their faces, their bones, or both. The CPU and the GPU take about as long, `r_upscale_height 64` shows the CPU alone. How fast the machine is changes by up to 20 percent within an hour, so run HEAD and the change in turn.
- `test/benchmarks/level_play.lua` is Crysis island or the hotel street being played in: npcs walk, fight and are replaced, things come and go, the camera flies (`PLAY_LEVEL=island PLAY_LINES=64 luajit glw bench level_play`, the other settings are at its top). It prints the costliest listeners of each phase and what every long frame was spent on. It is not the same fight each time either.
- Env vars set to `""` are truthy in Lua. Build-time pvars must be set through `GOLUWA_PVARS` (`goluwa/cli/pvars.lua`), see agent-notes/index.md.
- A change to shared GLSL makes the driver recompile every pipeline using it on the next run (see Caches): run twice.
- A/B against HEAD with a worktree: `git worktree add --detach <scratchpad>/base HEAD`, symlink `storage` (remove the empty dir first) and the content addons (`addons/__assets`, `__pbr_assets`, `local`) into it, and run both alternately. Single runs are too noisy for small differences. With a shared `storage` they overwrite the generated models of each other, so each builds some of them again in the background and has a frame or two of 100 to 250 ms when they arrive: compare medians, not averages.
- The first run after a shader edit captures frames while the changed pipelines still compile: GI passes are missing, shots come out near black (tiny PNGs) and probe readbacks read 0, which looks like a fix. Run shader variants twice and use the warm run; measure lighting after it has settled, not in the first seconds.
- Rooms with GI can reach a different settled state per run (seam leaks show up after ~10 s): A/B by switching a runtime value back and forth inside one run (A,B,A,B), not across runs.
- Raw ReSTIR (reuse off) is so heavy tailed that a sampler with a lower cosine share reads darker over a few hundred frames even when unbiased: compare against a sampler that wastes the same share of rays.
- Freezing elapsed time blocks `Shot.WaitLoaded`: unfreeze while a view loads. Starting `jit.log` flushes all traces, so the first seconds are inflated. Per frame GPU readback probes (`store.Download`) serialize the GPU and can hide timing bugs: check free-running too.
- Never `pkill -f` a pattern that matches the calling shell. Other sessions' engines share the GPU: concurrent runs fail with `failed to allocate memory for small buffers`, rerun that file alone before judging.
- Splitting a spilling shader into passes helps when the stalls are memory or spills, not when they are ray core stalls (`long_scoreboard_rtcore`). Check `[pipeline] ... spills` (`GOLUWA_PIPELINE_STATS=1`) and the Nsight stall reasons before tuning math or splitting.
- On a Mac time passes with `xctrace`, see "GPU time and counters on a Mac" in [debugging-and-profiling.md](debugging-and-profiling.md).

## Screenshot A/B

Freeze time-driven effects (`system.SetElapsedTime` from a high priority Update listener), lock exposure with `ExposureLock`, and compare with ImageMagick `compare -metric PSNR`. Establish the noise floor first by comparing two identical runs (in one process and across processes); look at an amplified difference image when a pair falls below it. Banding in smooth gradients is often a viewer artifact; crop at full resolution before chasing it. See screenshots-and-cameras.md for `Shot` and `FrameRecorder`.

## Benchmarks

- `luajit glw bench` lists `test/benchmarks/*.lua`; `luajit glw bench <name part|all>` runs those whose first line is `-- glw: <flags>`, one process each (`goluwa/cli/bench.lua`). A benchmark must end its own process (`--cli` scripts need `os.exit(0)`).
- `goluwa/render3d/core/frame_benchmark.lua` `Run{...}` is the scene benchmark harness: it waits until the scene is ready and stable, measures phases (static, spin, move) and prints frame stats, allocation rate, `gpu_frame` and the top GPU scopes. New scene benchmarks should use it. It records draws per frame and warns when a run is in a different scene state than the baseline.
- `goluwa/benchmark_results.lua` writes results with their noise to `storage/logs/bench/<name>/latest.json`; `--baseline` also saves `baseline.json`, later runs print `[COMPARE]` lines for moves beyond the noise, `--no-compare` skips that.
- Micro benchmarks: `goluwa/benchmark.lua` (`Run`, `Compare` interleaved with a paired ratio, `Finish`).

## LuaJIT

- Trace aborts and how to fix them: jit-trace-aborts.md. Judge hot code changes by abort and exit counts and steady-state step time over several alternating runs, not one timing.
- Objects of one class must share one hash layout. A compiled field read guards on the hash node the key was found in (`HREFK`); instances whose keys were inserted in a different order or set fail the guard and get their own side traces at every read site, which can overflow the trace table and flush the whole JIT cache. `META.FieldLayout = {...}` on an `objects` template lists every field an instance may get beyond its `GetSet` properties, and `CreateObject` inserts them all in one order first. Add new instance fields to that list.
- Avoid short nested inner loops in hot solver code: LuaJIT unrolls them into the outer trace until it runs out of spill slots and blacklists the loop. Prefer one flat task list.
- JIT options (`loopunroll`, `tryside`, ...) live in `goluwa/jit/options.lua`.
- Type punning through cdata is not safe under the JIT: alias analysis treats accesses of different types as independent, so writing through `uint8_t *` and reading the same memory as `int16_t` or `float` in one trace can return stale values (the interpreter is correct, so it only shows once compiled). Assemble numbers with arithmetic instead.
- `array[i]` on an ffi struct array creates a reference cdata. The compiler sinks it inside one trace, but passing it to a function that is not inlined allocates it every time. Hot loops that pass struct array elements to helpers can keep a Lua table of the references instead.
- A function that looks slow may just be a trace abort; fix that before adding caches.

## Lua heap and GC

- `objects.CheckRemovedObjects` drains removed objects on the next Update, so a leak census in the same frame as `Remove()` reports everything removed. Wait some frames and run `collectgarbage` several times; compare heaps after full collections only.
- `Remove()` what you create. Objects dropped without it are finalized in bulk by the collector, and Vulkan buffers keep their memory until then.
- `assets.GetModel(path)` caches the model forever. `Texture.New{path = ...}` pins the decoded texture in `texture_cache` by config key: give previews a unique `cache_key` and `Remove()` them, and never remove a texture whose `image` is the fallback's.
- Long hitches inside arbitrary passes are usually the collector. Its cost follows the number of live and dead objects (small tables, Vec3s, cdata), not their bytes. Read `log.gc_counters()` from the jit.log fork per frame (after `log.gc_watch(true)`) to tell a collector hitch from a slow frame and to measure allocation rates, and `log.heap()` to see what is live and who holds it. The `alloc` sampler of jit.log lists the allocating lines.
- While a collection runs, every megabyte allocated costs about 2 ms in its mark phase and 20 ms in its sweep phase (700 MB heap), so a one-off that builds megabytes of strings hitches far more in some runs than in others. Calling `collectgarbage("restart")` some frames before the thing you time starts a collection and makes that worst case repeatable.
- During play `goluwa/render3d/core/play_collector.lua` stops the collector within a frame and gives it `gc_frame_time` (1.5 ms) after each one, so allocations no longer pay for it. `play_collector.Start()` begins a collection (`collectgarbage("restart")` is undone at the end of the frame) and `gc_frame_time 0` gives it back to LuaJIT. The end of the mark phase is one step that cannot be split, 10 to 25 ms once per collection.
- Allocations that differ several times between identical runs are struct accesses (`array[i].field.field`) that the compiler removes only when a trace turns out well. A sampling profile flushes the traces and so hides them: count with `log.gc_counters()` around functions instead, and keep the references in tables.
- A full `collectgarbage()` walks the whole heap; on a big level (gigabytes of Lua heap) one costs seconds, so code that can run during play must not call it.
- During scene load `r_loading_gc_pause` (`goluwa/render3d/core/startup_ready.lua`) raises the GC pause. When the load ends the garbage is collected, in one go with `load_maps_at_once` (the default, the load itself follows it too) and otherwise in slices of 0.1 s per frame with the collector stopped in between, and the pause is restored before that cycle ends: a new pause only applies when a cycle ends.
- Worker jobs nothing waits for go through `thread_pool.RunInBackground`. The cluster LOD builds of a big level are about a second each and keep the workers busy for a minute after the load, in the normal queue every model and texture asked for in that time waits behind them.
- Background jobs are held while a map loads (`loading_mode.Begin`, `thread_pool.HoldBackground`), as the load waits for the same workers.
- Replacing a file (`os.rename` over an existing one) waits for the disk on ext4: usually 0.2 ms, hundreds while a level streams in. Files saved during play are written by a worker (`pipeline_manifest.SaveInBackground`).
- Loaders with threaded decoders call `model_loader.Preload(model_loader.GetScenePaths(scene_data))` before spawning, so models decode on all workers instead of one at a time as the spawning reaches them.
- Workers read and inflate files themselves through `goluwa/filesystem/file_source.lua` (`Get` on the main thread, `Read` on any), so file contents don't pass through the Lua heap of the main thread. Textures read only the mips that are used (`mips_job` of a codec).
- The sampling profiler counts CPU time: time the main thread waits for workers or the GPU is a gap before the next sample, not samples.
- A `hotexit` above 255 never compiles side traces (the exit counter is a byte).
- `table.clear` costs as much as the most the table ever held. For a list that can get huge once and is emptied often, make a new table.
- Memory the collector cannot see piles up: `malloc`ed blobs wrapped in `ffi.gc` count as one pointer, and worker states allocate through big ffi buffers that do not trigger collector steps. Free decoded images once uploaded (`codec.ReleaseBlob(img)`). Check with `mallinfo2` and `/proc/self/smaps_rollup`.
- `Polygon3D:GetVertices()` unpacks a packed (threaded decoder) mesh permanently; code that only needs positions uses `GetVertexCount`/`GetVertexPosition`.

## GPU syncs during play

- `Texture:Upload` and any `render.SubmitAndWait` wait for everything queued on the GPU. Creating an empty sampled texture or `Texture:Shade` does one unless given a `cmd` to record into.
- Work a frame needs first goes into its own command buffer submitted with `render.SubmitDetached(cmd, keep)` (no wait). Data that changes at runtime goes through `Texture:UploadAsync` into a texture no in-flight frame samples (double buffer, swap once `IsUploadDone`).
- Spread big Lua jobs over frames as a coroutine resumed once per frame, and keep using the previous result until the new one is done.

## General rules for GPU and CPU cost

- Shaders: reject cheap cases (brightness, facing away, occlusion) before expensive ones (shadow maps, screen-space marches, ray queries).
- The driver inlines every GLSL function at every call site. A heavy function called from several sites multiplies compile time and instruction cache pressure: call it from one loop marked `[[dont_unroll]]` (`GL_EXT_control_flow_attributes`; inside a Lua long string splice it as `"[[dont_unroll]]"`), or compute it once into a global in `main`. Duplicated code also makes the feature that owns it look more expensive when toggled.
- A storage buffer read word by word costs one memory operation per word: a pass that streams records stalls on `lg_throttle`, a tree walk on `long_scoreboard`. Read records as `uint4` through a second view of the same buffer (`emitter_vectors`, `node_vectors` in `scene/emitters.lua`), keeping record sizes and bases multiples of four words.
- A value every light of a pixel asks for (`get_exposure()`, a 1x1 texture) is fetched per call unless it is kept in a `static` after the first read. The same trick for a ray (`scene_escape_tessellation`) made `lighting_direct` slower: measure each one.
- A dispatch whose threads have very uneven work is latency bound, the GPU sits idle while the longest thread finishes (near 0% SM use in the `ngfx` rows). Share the long sums over the workgroup through `groupshared` (`light_occlusion_mips`).
- Per function GPU cost: dump every sampled line of a pipeline from `trace:GetSourceProfile(pipeline).lines` and sum by the function each line is in; the report's eight hottest lines hide costs spread over many lines (the optical volume loops were a fifth of the reflection trace).
- CPU: rewrite batch records and caches only when their source changed (version counters such as `property_version`, not a broad scene version), never build strings per draw. Call `Material:Touch()` after changing a vector or color in place.
- Setting `r_feature_culling` to false (gpu_culling.lua) disables visibility culling for the worst case; LOD selection is separate.

## Ray traced GI cost

Screen GI traces from every pixel, but what a ray costs depends on the scene it leaves into, not on what is on screen or on triangle counts (traversal is logarithmic; tens of millions of instanced or unique triangles cost about the same). Per ray cost grows with: how many instance boxes its origin sits in (a mesh spread around an empty middle, like one material of a skybox ring, puts its box over everything inside), non opaque instances along it (alpha tests without a built micromap, media, glass), the local lights in its hit's light grid cell, the size of the emitter tree, and whether it hits anything at all (enclosed scenes shade every ray, open ones lose many to the sky). Probe grids are capped by their reach. Compare scenes by these numbers before blaming geometry.

## Texture memory

Measure with `vulkan_memory.Instances` grouped by `debug_name` (`vram_dump`) and compare with `nvidia-smi` for the process.

- `r_max_texture_size` drops mips above that size at upload, for `path` textures only.
- Streaming (`Texture.New{stream = true}`, `r_texture_streaming`, `r_texture_stream_budget`) is driven by `goluwa/render3d/model/texture_streaming.lua`; decoding runs on workers and the main thread never waits on a stream. Test it by teleporting a `View` around and printing frame times, with `r_texture_streaming=0` as the control.
- A driver allocation or free costs about a millisecond of cpu time. Textures made from data and images created with `pooled = true` share 68 MiB blocks (`goluwa/render/vulkan/internal/image_pool.lua`, best fit, "pooled images memory" in `vram_dump`), and stream uploads reuse mapped staging buffers. The pixels are copied into them by a `thread_pool` job. Shared memory holds what was there before, unlike a fresh allocation, which is zeroed: only pool what is written as a whole before it is read.
- Past the budget the streamed textures that went unneeded the longest shrink first. Shrinking (`Texture:ShrinkStreamLevel`) copies the smaller mips from the resident image instead of reading the file. The async compute queue may be reading that image, so streamed textures stay in the `general` layout.

## Caches and the slow first start

1. `storage/cache/shaders/` (`goluwa/render/vulkan/internal/spirv_cache.lua`): shader source to SPIR-V, keyed by the exact source and the Slang build. Misses compile on `thread_pool` workers (each with its own Slang session) and log `[shader] slang compiled ...` with the worker's wall time; the driver compile starts once every stage has its SPIR-V. A pipeline is usable when `IsReady()`, and a compile error surfaces from `Wait()` (binding waits), not from the constructor: code that needs the error up front (`render3d.RebuildPipeline`, `Texture:Shade`, editor previews) calls `pipeline:Wait()` right after creating it.
2. `storage/cache/vulkan_pipeline_cache/<layout version>_<vendor>_<device>_<driver uuid>/` (`pipeline_cache.lua`, `pipeline_cache_job.lua`): one small file per pipeline, read or written by the worker that creates it, so nothing big is ever loaded and the main thread never touches the data. A driver update gets a fresh directory. It is the only cache of compiled pipelines, so every pipeline is stored, one-off ones (`Texture:Shade`) too. Tests use their own directory (`pipeline_cache_name` in `test/test_render.lua`).
   - With `VK_KHR_pipeline_binary` a file holds the binaries of one pipeline and is named `<kind>_<crc of its SPIR-V files>_<the driver's key>.bin`. With validation on buffers are robust (`device.lua`), so the driver compiles other pipelines with other keys. NVIDIA's key of a ray tracing pipeline is always 0, so `RayTracingPipeline` passes what else tells them apart. Don't ask the NVIDIA driver (620.85) for the key of the device (`vkGetPipelineKeyKHR` without a create info): it overwrites its stack and the process crashes.
   - Without the extension (or with `GOLUWA_NO_PIPELINE_BINARIES=1`) a file is a `VkPipelineCache`, `<kind>_<crc>.bin`, with an entry for each pipeline made of those shaders.
   - NVIDIA's own disk cache (`~/.cache/nvidia/GLCache`) is turned off in `vulkan_instance.lua` (`__GL_SHADER_DISK_CACHE=0`). While it is on, the driver compresses what we store with a zstd dictionary trained on that cache, and adds the dictionary (2 MB, `_NVDICT_`) to every pipeline. Once it has another one it can't read the older files anymore, and a `VkPipelineCache` with such an entry is never repaired.
   - With its disk cache off the driver still trains a dictionary after some 40 MB of pipelines in one process, and no setting or extension stops it (`disableInternalCache` does not either). It refuses binaries made with one, even next to their dictionary, so `remove_dictionary` stores them as uncompressed zstd frames, which are about 3 times larger.
3. What makes a cold start slow is the driver: it compiles the big lighting shaders and does not scale across threads. `[pipeline] the driver compiled ...` logs slow pipeline creations. Pipelines are created on `thread_pool` workers and waited for at first use.

4. `storage/cache/vulkan_pipeline_cache_manifest.lua` (`goluwa/render/pipeline_manifest.lua`): every pipeline the driver has compiled, by name, with its SPIR-V files, compile time and how to build it again (a recipe). The `Pipelines` desktop window (`addons/debug`, command `pipelines`) lists it next to `goluwa/render/pipeline_registry.lua` and compiles rows up front.

Pipelines built lazily during play (weather, surfaces, fluids, cloth) are created through `pipeline_registry.Register{Name, Group, Create}` and `entry:Create()`, so the window can build them while their feature is off; `Create` returns one pipeline or a table of them and must not depend on state only its caller sets up. Render3d pass pipelines register themselves, and `render3d.RegisterPipelineVariants` builders take `save`/`load` so material variants seen in earlier runs can be rebuilt. One-off pipelines (procedural assets, bakes, tools) stay unregistered.

Cold start: `rm -rf storage/cache/shaders storage/cache/vulkan_pipeline_cache`. If something renders wrong only with one machine's cache state, clear the pipeline cache first: the engine cannot validate what the driver puts in it.

## Startup time

- `goluwa/startup.lua` is imported first. `startup.Begin(name)`/`End(name)` record spans; `local t = startup.Start() ... startup.Add(name, t)` accumulates repeated work (`group: item` names group in the tab). Name tasks (`task:SetName`) or they show as `task: unknown`.
- Readiness is decided by `goluwa/render3d/core/startup_ready.lua` (ray tracing scene built, nothing loading or spawning, the instance set unchanged for a quiet period). It does not wait for GI or exposure convergence. `GOLUWA_STARTUP_REPORT=1` prints the report; the STARTUP tab of PERF shows it.
- Measure by loading a map from a script, exiting when `startup.IsReady()` and printing `startup.GetReport()`; compare several runs.
- Threaded model decoders: `model_loader.AddThreadedDecoder(id, {Gather, job, Finish})`. `Gather` and `Finish` run on the main thread (workers have no vfs mounts), `job` on a worker. Meshes made this way are packed until `GetVertices()`. `model_loader.Preload(paths)` starts jobs ahead of the loads that consume them. See animation-and-source.md "Threaded codecs" for `thread_pool`.
- `goluwa/loading_mode.lua` raises the GC pause and makes the JIT compile later, from launch until the first frames are through and during each scene load. Code that loads runs only a few times, so compiling it eagerly costs more than it gains.
- A load ends with a full collection, whose time follows the number of live objects. Keep what a level has thousands of packed in cdata or strings until it is read: convex hulls do (`convex_hull.Deserialize`), as do the vertices of meshes.
- When comparing two checkouts that share `storage`, run all of one before the other. Cached procedural models are keyed by the source that makes them (the list in `goluwa/render3d/procedural/library.lua`), so taking turns rebuilds them on every start, and so does the first start after editing one of those files: 2 to 6 s in the first frame.

## Device lost

See debugging-and-profiling.md.
