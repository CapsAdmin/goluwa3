# Tests

`luajit glw test [path part]` (`goluwa/test.lua`) runs every file in `test/tests/` and `addons/*/tests/` (addons starting with `__` or `.` are disabled and skipped). Each file runs in its own process (`luajit glw test --worker=<path>`, which prints its result as a last line), `--jobs` at once, longest first by the durations in `storage/logs/test_durations.json`.

- The files that run together have to fit in a budget (`goluwa/test_budget.lua`): half of the memory, but 4 GB less than what is free, and the free GPU memory less an eighth. What a file takes is remembered in `storage/logs/test_memory.json` (new files are guessed), and one that does not fit waits while a later one that does starts. `--memory=GB` and `--gpu-memory=GB` set the budget, as for a run next to other work. A file that takes more than 12 GB is killed.
- A file that has to keep up with real time, as with a server and clients of its own, calls `T.RunAlone()` at the top: it runs when nothing else does.

- Files run in separate processes so a crash or Lua error fails only its file. A file that runs past the kill limit (120 seconds, 600 with `--slow`, `GOLUWA_TEST_KILL_SECONDS` sets it) is killed; `GOLUWA_TEST_TIMEOUT` is the per test limit. Waiting for the driver to compile a pipeline does not count, up to 5 minutes per file.
- Validation layers are on in tests; `GOLUWA_VALIDATE=0 luajit glw test` turns them off (faster, but nothing checks Vulkan usage).
- `--slow` also runs tests marked slow (long convergence runs, exhaustive sweeps). Mark one with `T.Slow(T.Test3D, name, cb)` (any test definer), or widen a test with `T.IsSlowRun()`. Without `--slow` they show as skipped. Run the slow tier before committing work in the area those tests cover.
- Every run writes `storage/logs/test_report.txt`: each file's wall time split into load, tests and rest, then the slowest tests; the output ends with the slowest files. When the slowest file is close to the total, split or speed it up; when the average number of running files is close to `--jobs`, the run is bound by total work.
- Times inside a full run are inflated by contention (all cores, the shared GPU); compare with the file run alone before optimizing.

## Keeping tests fast

- A cold pipeline cache (new machine, new driver, edited shaders) makes the first run slower, as the big pipelines take the driver up to two minutes. One worker compiles a pipeline while the others that need it wait for its file. Use the same driver as for the engine. More `--jobs` than the default is not necessarily faster.
- Tests run with `__GL_SHADER_DISK_CACHE=0`, see [performance.md](performance.md) for what NVIDIA's disk cache does to our pipeline files. `storage/cache/vulkan_pipeline_cache_test` is kept below 256 MB, the pipelines of all tests are about 64 MB.
- To find a slow pipeline look for `[pipeline] the driver compiled` in the output, or run one file as the runner does with `luajit glw test --worker=<path>`.
- Tests that need game content (gmod) start with `T.HasGmod()` and return `T.Unavailable(...)` / `T.Skip(...)` without it.
- `Texture:GetPixel` downloads the whole texture on every call. Read many pixels from one `texture:Download()`.
- `render3d.Initialize` rebuilds every pass. Do it at most once per test; nothing after the file needs the old passes.
- Each file pays for a process, a render device and pipeline creation before its first test; tiny render files are cheaper merged into a related file, long files are faster split.
- Tests in a file share one Lua state. A test that leaves entities, pressed buttons, a theme or listeners behind breaks the next one, often only when the first one fails. `T.TestPhysics` clears the world before and after each test.
- Frames in tests go through `event.CallUpdate` (PreUpdate, Update, LateUpdate), not `event.Call("Update")`. `T.WaitUntil` gives up when its time has passed both simulated and for real; wait for real work (downloads, threads) with `T.WaitUntilReal`.
- The meshes of shapes and models are made on threads. `draw` in `T.Test3D` waits for them; a test that casts rays or looks at a visual before it draws calls `T.WaitForScene()` first. Without it the test only fails when the computer is busy.
- `test/environment.lua` replaces the clipboard. A test file that does not import it writes to the one of whoever runs the tests.
