# Debugging

Temporary print logging and code edits are fine for finding causes; remove them afterwards.

- `table.print(tbl)`, `print_once(...)`, `debug.trace()` (traceback of the caller), `print(x) os.realexit(0)` (print and force exit).
- `--exit-on-error` turns Lua errors (and Vulkan validation messages, when the layers are on) into an exit instead of a hang. `--vulkan-validate` enables the validation layers. `GOLUWA_VALIDATE=1 VK_LAYER_VALIDATE_SYNC=1` runs the layers with sync checks.

## Device lost

`VK_ERROR_DEVICE_LOST` carries no message; the kernel says why: `journalctl -k | grep Xid` (NVIDIA). Xid 13 is a bad compute launch, Xid 109 `CTX SWITCH TIMEOUT` a GPU hang. A run can also hang or produce black/garbage screenshots without reporting device lost.

- On loss the engine prints the `VK_EXT_device_fault` description and recent `NVRM: Xid` lines (`checkpoints.Report`) and writes `storage/logs/device_lost_<time>.txt`. Add state to that report by appending to `checkpoints.state_reporters`; `checkpoints.address_describers` name what a faulting address belongs to (`meshes.DescribeAddress`).
- `Fence:Wait` asserts on a lost device, so the first error is the real one; later validation messages are consequences.
- `GOLUWA_CHECKPOINTS=1` (`goluwa/render/vulkan/internal/checkpoints.lua`, `VK_NV_device_diagnostic_checkpoints`) places markers before named GPU scopes, dispatches, ray launches and acceleration structure builds; on loss the last unfinished marker is printed. Checkpoints change timing and can hide a loss.
- With `GOLUWA_VALIDATE=1` the device enables `robustBufferAccess2` when supported, so out of bounds reads of descriptor bound buffers return zero. A fault that survives it comes from a raw buffer address, a bindless texture or an acceleration structure.
- Bindless slot 0 is the pink/black error texture and negative indices clamp to it; pink where it should not be means a nil or stale texture index. Virtual render textures (`textures/render/*.lua`) must be registered by `assets.RegisterRenderTextures()`; headless tests show a missing registration first.
- Vulkan objects are destroyed through `Device:DeferRelease`, which waits for submissions that may use them. Releases requested between `render.BeginFrame` and `render.EndFrame` are held until that frame is submitted; a release ordered against an older submission shows as a page fault on a destroyed resource, typically right after a setting changes.
- `GOLUWA_PVARS="r_ray_tracing=0"` disables ray tracing, `GOLUWA_ASYNC_COMPUTE=0` uses one queue.
- Losses inside the biggest traces of a frame that come and go with timing are not evidence of a driver bug; get an Aftermath dump before blaming the driver.
- The Aftermath tools (`nv-aftermath-control`, `-monitor`, `-format`) are not on PATH: find them with `ls -d /nix/store/*nsight-graphics*/host/linux-desktop-nomad-x64/`. Killing the monitor needs its `nv-aftermath-monitor.bin` process (pkill -f on the wrapper name misses it). A crash may drop a `ucode.elf` in the repo root.
- Nsight Aftermath names the resource a lost device read and the faulting shader: `nv-aftermath-control --mode Global --debuginfo=1 --resource-tracking=1 --callstacks=0 --shader-error-reporting=1` (every call rewrites all options in `~/.nvidia-aftermath-rc`, so pass them all; `--mode Disabled` afterwards), run `nv-aftermath-monitor --crashdump-dir DIR --debuginfo-dir DIR --prompt-on-crash=0`, reproduce, then `nv-aftermath-format -d DIR -g DIR DIR/*.nv-gpudmp`. If the shader's `Ray Tracing Internal Function Type` is `AS Build or Refit` or `Ray Tracing`, driver code walked a bad acceleration structure: look at what writes BLAS memory. Summarize every dump before trusting one. `--callstacks=1` makes the driver call `backtrace()` through LuaJIT frames, which panics. Pipelines compile much slower with Aftermath on.
- Aftermath may give only "No mapping" PCs for a big compute shader; then a hang (no page fault, warps spread over a range of PCs) is found faster by returning early at points in the shader until it survives. A loop over a count read from a buffer is the usual suspect: check that the buffer is the one bound, since two binding ranges of a pass can overlap (`hit.GetDescriptorSets` takes `hit.BINDING_COUNT` bindings from its base) and the later `UpdateDescriptorSet` wins.
- GPU assisted validation: `VK_LAYER_GPUAV_ENABLE=true VK_LAYER_VALIDATE_CORE=false GOLUWA_VALIDATE=1 GOLUWA_VALIDATE_NO_TRACEBACK=1` (the message callback must not traceback the Lua state from the layer's threads). It instruments every shader, so uber shaders compile very slowly; `GOLUWA_TEST_KILL_SECONDS` and `GOLUWA_TEST_TIMEOUT` raise the test runner's limits.

### Chasing one

1. Make a repro that loads the scene from a script and exits after a fixed time, so each run answers yes or no, and see whether it fails every run or only some.
2. Switch features off to find what is needed: build-time pvars through `GOLUWA_PVARS` (`r_pass_<name>=0`, ...), `GOLUWA_ASYNC_COMPUTE=0`, `GOLUWA_PVARS="r_ray_tracing=0"`. When every subset of the content survives but the whole crashes, suspect timing or counts rather than one bad asset.
3. `GOLUWA_CHECKPOINTS=1` with one queue names the command that did not finish. Repeat runs that survive.
4. Rule out lifetimes and inputs with experiments that cannot be wrong: hold every deferred release forever, give a buffer its own memory, read GPU written address tables back and validate them against live buffers.
5. Take an Aftermath dump; for a page fault on a destroyed resource, find every place that stores that resource's address and when it is refreshed.

# Pixel history

`goluwa/render3d/core/pixel_history.lua` records what every render3d pass leaves at a few pixels, frame after frame: `pixel_history.Start{pixels = {{x, y}, ...}, frames = n, passes = {"gbuffer", ...}, textures = {name = texture or function}, callback = function(history) end}`. After each pass (the `Render3DPassDrawn` event; the gbuffer fires `raster` after its draw and `resolve` after the visibility resolve, every other pass `draw`) it copies the pixel from each attachment of the framebuffer the pass drew into, and from the extra `textures`, into a host buffer inside the frame's command buffer; nothing stalls until the recording ends. Pixels are in render resolution (`render3d.GetInternalRenderSize()`).

- Each sample has `frame`, `pass`, `stage`, `name` (gbuffer targets by their layout name, otherwise `color<i>` and `depth`), `x`, `y`, `format`, `raw` bytes and a decoded `value` (8/16/32 bit unorm, float and uint channels, `b10g11r11`).
- `history:Format(filter)` lists samples; `history:Changes(period)` and `FormatChanges(period)` return the samples whose bytes differ from the same pixel, pass, stage and target `period` frames earlier. With a still camera and the jitter sequence length as the period, these are the values that are not deterministic, and the first pass in frame order that changes is where a flicker starts.
- Through MCP: start it with `run_lua` in a running game and read the result from a global set in the callback; the pass event exists only in processes started with this code.

# Native crashes (PANIC, bad callback, SIGSEGV)

- `PANIC: bad callback` is usually a masked crash: `crash_trace`'s signal handler is an FFI callback, so a SIGSEGV on a worker thread or in JIT code re-enters a busy Lua state. The panic function prints the C stack (the first fault is below the libc signal frame) and ends the process with SIGABRT.
- A segfault inside libstdc++ under the validation layer, while it formats a message, means a loaded library exports its own static libstdc++: `nm -D lib.so | grep ' u '` must be empty, those symbols are shared by the whole process and mix up the locale facets. Linking with `-Wl,--exclude-libs,ALL` hides them.
- Run the same command under `luajit-debug` (assertions on). It is a shell wrapper: run gdb on the `.luajit-debug-wrapped` binary it execs with the wrapper's `LD_LIBRARY_PATH`. Symbol names work without DWARF (`break lj_assert_fail`, `break luaL_openlibs` to collect worker states). Do not call `luaL_traceback` on a state mid-run or mid-GC; add `-joff` when inspecting running states.
- Core dumps are kept: `coredumpctl list`, then `coredumpctl debug <pid> -A "-q -batch -ex bt ..."`. The top frames are the crash handler faulting again inside `luaL_traceback`; the first fault is the frame below `<signal handler called>`. Dump the memory around the object it tripped on (`x/40fg`): values that are the same in every run say whose data was written there (per-bone bounds from the animator were recognisable as min and max triples).
- `LuaJIT ASSERT lj_obj.h: numberVint: tvisnum(o)` from `rec_idx_abc` is the recorder taking a `for` loop's stop value from a stack slot the loop no longer owns: a trace that starts in a loop, leaves it by `break`, and then indexes tables with a copy of the loop variable. The normal build then drops or misplaces the bounds check. `thread_pool.Update` is kept out of the JIT for this. To see what is being recorded, attach `record` and `trace` handlers with `luajit-debug -e "dofile('hook.lua')" glw ...` so they are installed before the engine starts.
- Memory errors look different every run. Bisect by switching subsystems off (`r_codec_threads=0`, `--no-audio`, `-joff`) and count failures over several runs each.
- `lj_cconv_tv_ct: non-canonical NaN passed` means an FFI double read returned an unrepresentable NaN: almost always an out of bounds or freed read (FFI arrays have no bounds checks). Negative indices from `or -1` sentinels are the usual source.

# Profiling

`PROF` (`goluwa/global_environment.lua`) wraps LuaJIT's statistical profiler. `PROF.Start(id, opts)` takes `frames` (stop and shut down after that many frames), `shutdown = false`, `trace_recorder = false`, `skip_frames`, `sampling_rate`. Prefer `PROF.Start(id, {trace_recorder = false, shutdown = false})`, then `PROF.Stop()` and `PROF.Summary(path, {top_n = 20})`: the trace recorder distorts the numbers. It only sees Lua CPU time (see performance.md). Never start it twice in one run.

- Profile N frames then exit: `luajit glw --2d --background lua "PROF.Start('id', {frames = 1000}) import('tmp/script.lua')"`.
- Profile a one-off action: `luajit glw --2d --background lua "PROF.Start('id', {shutdown = false}) work() PROF.Stop() system.ShutDown(0)"`.
- Captures go to `storage/logs/jit_profile_<id>.glwp`. With the trace recorder on, the summary ends with the top aborts by source. "error thrown or hook called during recording" can come from the profiler itself.
- Headless runs: `--cli` and `--server` sleep every Update (`--fps=N`), so wall frame time is meaningless there. For physics use `--headless --fps=60`, call `physics.Initialize()` and time `physics.UpdateFixed`.

# jit.log (streaming trace and profile log)

A LuaJIT fork in `local_stuff/LuaJIT-Profiler` adds `require("jit.log")`, which writes trace start/stop/abort/flush, exits and profiler samples as binary records from C. Run the engine with `local_stuff/LuaJIT-Profiler/src/luajit glw ...`. Build with `nix-shell -p gcc gnumake --run 'make amalg XCFLAGS="-DLUAJIT_ENABLE_LUA52COMPAT" BUILDMODE=static'` (`make clean` when switching between amalg and non-amalg).

- API: `log.start(path, {traces, profile, interval, mode, depth, alloc})`, `log.stop()`, `log.flush()`, `log.status()`, `log.string(s)`, `log.section_ptr()` (set the section id through ffi so traced code does not call C), `log.gc()` (time per collector state, plus `full` for full collections), `log.gc_watch(true)` (time the collector and count allocations of this Lua state without a running log), `log.gc_counters()` (cumulative step ns, allocated bytes, allocations, completed cycles, full collection ns and calls, current heap and threshold, as plain numbers so a harness can read them every frame), `log.heap(limit)` (full collection, then the live heap by type, ctype and metatable, plus what holds what), `log.alloc_kinds(out)` (with `gc_watch`: exact cumulative `{allocations, bytes}` per kind: `table`, `table_part` (array and hash parts), `cdata`, `string`, `function`, `upvalue`, `userdata`, `thread`, `proto`, `trace`, `block`; pass the same `out` every time to keep it allocation free).
- `alloc = bytes` samples allocations with the Lua stack, `alloc_count = n` samples every ~n allocations instead (what the collector's cost follows); both need `profile = true` (use a long `interval` to keep time samples rare). Samples carry the object kind. The interval is jittered, a fixed one phase-locks with trace loops and always hits the same allocation. Allocations made inside compiled code are located from the running trace's snapshot (kind `T` in the reader; frames are the inlined frames of the snapshot, then the interpreter frames below the trace, innermost first; tail calls leave no frame), since the hook only runs after the trace exits and its stack would blame the next interpreted line.
- To attribute allocations exactly to code regions, bracket them with the third value of `log.gc_counters()` (allocation count); patching `cpu_timing.Begin/End` gives it per event listener.
- Measure garbage and collector cost with `gc_watch`/`gc_counters`, not by diffing `collectgarbage("count")`: the heap shrinks while the collector sweeps, so a diff undercounts by whatever was freed in the same span.
- Pause the collector (`collectgarbage("stop")`) when timing listeners: GC steps land in whichever listener allocates. If the fork lacks a counter, add it in C (`lj_gc.c`, `lj_tlog.*`, `lib_jit.c`) and rebuild with `make clean` first, since amalg does not track `lj_tlog.c` edits.
- Starting or stopping a line/function mode profile flushes every trace, so short logs are dominated by recompilation. Log long windows.
- Every sample aborts the trace being recorded, so with a short `interval` big traces that take longer than the interval to record never compile while profiling and the code shows up as interpreted only in the profile. Confirm a high interpreter share with `interval = 10` or with timing before acting on it.
- Samples only interrupt the main thread, unlike stock `jit.profile` (`PROF`), whose process-wide `SIGPROF` also lands on worker threads and can leave the profile hook stuck on.
- For a hitch, set the section to the frame number every frame and read only the slow frame. Samples follow cpu time: when a frame's wall time (`system.GetTime`) is longer than its cpu time (`clock_gettime(3)`), the thread waited, and `strace -T -ttt` on the main thread names the call (a font lookup that started `fc-match` was found that way).
- Read logs with `local_stuff/LuaJIT-Profiler/tools/log_reader.lua` (run it on a `.gljl` for a summary, or `dofile` it for `Reader.New(path)`, `:Poll()`, `:GetLiveTraces()`, `:Summary()`).
- The log follows only the Lua state that started it. To profile `thread_pool` jobs, set `GOLUWA_PVARS="r_codec_threads=0"` so they run inline. The physics solver runs in its own Lua state: start the log, `PROF`, `jit.attach` or `collectgarbage` there with `physics.ExecInWorker` (`test/benchmarks/physics_stress.lua` does this for `PROF`, `ABORTS` and its garbage count).

# Desktop and the PERF window

- `goluwa/render2d/ui/desktop.lua` is the desktop (keys bound in `goluwa/main.lua`; hold `c` for program buttons and a free cursor). Extend it with `desktop.RegisterProgram`, `RegisterMenu`, `RegisterBackdrop`.
- PERF (`h` toggles, `perf <tab>` opens a tab; `addons/debug/lua/autorun/render_2d/perf_window.lua`) is a tabbed window; features add tabs with `perf.RegisterTab(name, order, view)` (`addons/debug/lua/perf.lua`). Only the open tab is mounted, so a tab collects its data on mount. Polled tabs build rows with a plain function passed to `react.UsePoll` and a `StatTable`, so console dump commands (`vram_dump`, `physics_stats`, ...) print the same rows. `render.stats` counting is only on while PERF is open.
- GPU tab: pass groups come from `TimingGroup` on a pipeline config, `Group` on a `RenderPass` or `gpu_timing.BeginScope(cmd, name, group)`. Async compute passes overlap the frame, so slices can add up to more than the frame. The TIMELINE tab draws every scope from its timestamps (`gpu_timing.GetTimeline()`).
- CPU tab: `goluwa/cpu_timing.lua` times event listeners, timers, thinkers and delays exclusively while enabled (`cpu_timing.Enable/Disable`).
- RENDER VIEWS (`addons/debug/lua/autorun/render_3d/render_views.lua`, `gbuffer_view <field|sheet|targets|off>`) shows gbuffer fields and pass debug textures.

# Shaders and GPU traces

- `GOLUWA_DUMP_SHADERS=1` writes every stitched shader stage to `storage/shader_source/<pass name>.<stage ext>`; each compiles standalone with `slangc -lang slang -stage <stage> -entry main -target spirv -matrix-layout-row-major -fvk-use-scalar-layout file`. A compile error writes the source to `storage/logs/last_shader_error.slang`.
- `GOLUWA_SHADER_DEBUG=1` compiles shaders with `NonSemantic.Shader.DebugInfo` for source-level profiling in Nsight Graphics. Do not combine it with `--vulkan-validate` (spirv-val rejects some of the debug info).
- `luajit glw ngfx [trace]` (`goluwa/cli/ngfx.lua`) reports a Nsight Graphics `.ngfx-gputrace` (default: newest in `storage/ngfx_traces/`): GPU time per frame and call group, hardware counters, warp samples per pipeline with stall reasons, and the hottest GLSL lines. `--capture="--3d map ..."` takes the trace itself through the `ngfx` CLI (`NGFX_CLI`) and the Nsight SDK (`goluwa/bindings/ngfx.lua`), `--capture-after=<seconds|event:name>` picks when; `ngfx_capture` triggers one by hand in a game launched that way. The architecture is detected from `nvidia-smi` (`NGFX_ARCHITECTURE` overrides); without it the tool silently drops the shader profiler. Pipeline names need `GOLUWA_DUMP_SHADERS=1` and source lines need `GOLUWA_SHADER_DEBUG=1` in the traced run; `--calibrate` extends the blob keystream (`storage/ngfx_keystream.bin`). The parsers are `goluwa/codecs/ngfx_gputrace.lua` and `ngfx_perfworks.lua`. Warp samples explain why a pipeline is slow; they are not its time. Stall reason ordering (`STALL_REASONS`) was verified on one architecture and may differ on others.
- Nsight Graphics Launch tab Environment field takes `;` separated pairs (`GOLUWA_SHADER_DEBUG=1;GOLUWA_DUMP_SHADERS=1`); prefixing the command line with `/usr/bin/env VAR=1` does not launch. A wrong format silently runs without the variables: check the shader cache (`storage/cache/shaders/*.spv`, key `glslang ...:debug`) for the debug info. Keep `--vulkan-validate` off.
- Never move `storage/shader_source` aside to get a fresh dump: its `pipelines/<pid>.tsv` files name the pipelines of recorded Nsight traces and `codecs/ngfx_gputrace.lua` fails without them. Copy the files out, or diff by modification time.
- Register pressure: on GPUs listed in `pipeline_statistics.GPUS` (`goluwa/render/vulkan/internal/pipeline_statistics.lua`) pipelines that spill log `[pipeline] ... uses n registers ... and spills b bytes`; `GOLUWA_PIPELINE_STATS=1` logs every statistic on any GPU. Code that never runs still costs registers. Ray tracing pipeline register counts are only in `ngfx` traces.

## GPU time and counters on a Mac

Nsight does not exist there and the `gpu_timing` scopes of compute passes read 0 on KosmicKrisp, but `xcrun xctrace` (comes with Xcode) records the GPU from the shell. Use it for anything under about 10%: its times per pass repeat within 0.4 ms, frame times vary by 5 to 15 ms.

- Hold one view still in an engine run (`--3d --background --exit-on-error`, weather time scale 0), wait for the scene and its shaders, then record a second: `xcrun xctrace record --template "Metal System Trace" --attach <pid> --time-limit 1s --output x.trace`. A second is some 600 MB of xml, minutes can't be exported.
- Export: `xcrun xctrace export --input x.trace --xpath '/trace-toc/run/data/table[@schema="metal-gpu-intervals"]'`. Each row is an encoder with its start, duration, channel (Vertex, Fragment, Compute) and label. Values are given once with an `id` and after that as `ref`. Sum the durations per label and divide by the number of frames.
- The driver puts many passes into one encoder and names none. To get one encoder per pass with its name, wrap `gpu_timing.BeginScope` and `EndScope` in the script: after the original call, outside of `BeginRendering`/`EndRendering`, set the name of the command buffer with `device:SetObjectName(cmd.ptr[0], "command_buffer", "P:" .. name)`, then reset two queries of a dummy timestamp pool (`QueryPool.New(device, "timestamp", 2000)`, one for everything, a pool per call runs out of memory), which ends the encoder. Use another prefix in `EndScope`. In a label "X & Y" the work is that of X, and work after a nested scope ended has the name of that nested scope: what is called the end of `light_occlusion` is `lighting_direct`.
- Shader samples and counters (occupancy, limiters, ALU, memory traffic) need a template of your own. Copy `GPU.instrdst/Contents/Templates/Metal System Trace.tracetemplate` out of Instruments (a binary plist, python's `plistlib` reads and writes it) and set `shaderprofiler` and `shaderprofilerinternal` to true and `counterprofile` and `counterprofileinternal` to 3. An M2 takes only 3 and 4. The tables are `metal-gpu-counter-intervals` and `gpu-shader-profiler-sample`; the samples are addresses, which nothing maps to a shader or a line.
- Cost per line exists only in Xcode's window: `MESA_KK_GPU_CAPTURE=1 MTL_CAPTURE_ENABLED=1` and `MESA_KK_GPU_CAPTURE_DIRECTORY` write a `.gputrace`. `MESA_KK_DEBUG=msl` prints the Metal source of pipelines that are not in `storage/cache/vulkan_pipeline_cache`.
- To find what in a shader costs, leave parts of it out and compare the pass's time. `render3d.ReloadPasses` compiles in the background, so wait 7 s before recording, and record the unchanged shader first and last: the machine gets slower as it warms up.
- `MESA_KK_DEBUG=precise_timestamps` makes the scopes readable but hung the GPU on a large scene.

What was slow there and is not on an NVIDIA card:

- Too many live values. Low occupancy, low ALU use and far more memory writes than the targets need mean that registers go through memory. Code behind a branch that is never taken counts too, so take it out of the shader (`lighting/rare_tiles.lua`) or out of the loop.
- `discard`. The GPU shades only what ends up visible, unless the shader holds a discard, taken or not (`SOLID` in `gbuffer/shader_features.lua`).
- Starting a large shader for every pixel to return at once: 4 ms at 1600x900. Dispatch tiles indirectly.
- `maxDrawCount`. KosmicKrisp walks every command an indirect count draw may have, about 13 ns each: 4 ms per frame in bistro before `scene/draw_limits.lua`.

Measure a large glTF scene only once its cluster hierarchies are built (no row of `draw.GetClusterReport()` says "waiting", 10 to 30 s for bistro). Until then everything is drawn at full detail.

# Game speed

- The `time_scale` pvar (`system.SetTimeScale`) scales the game clock: `Update` `dt`, `system.GetFrameTime()` and `system.GetElapsedTime()` follow it. 0 freezes the world (`dt` is 0, so dividing by it is a bug).
- `system.GetUnscaledFrameTime()` / `GetUnscaledElapsedTime()` ignore the scale; use them for anything the person at the keyboard sees rather than the simulated world (UI animation, debounces, stats, profiling).
- `system.SetElapsedTime` moves both clocks.

# LuaJIT optimization notes

See performance.md "LuaJIT" and jit-trace-aborts.md.
