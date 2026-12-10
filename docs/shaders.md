# Shaders

Shaders are Slang compiled by `goluwa/bindings/slang.lua` (located by `render/slang_locator.lua`, cached by `render/vulkan/internal/shader_module.lua`). The pipelines stitch them together from Lua strings. Code is plain Slang with Slang names (`float3`, `float4x4`, `lerp`, `frac`, `asuint`, `ddx`, `select`, `mul`); Slang's glsl module is not used and not shipped. Config blocks and attributes still name types the GLSL way (`"vec3"`, `"mat4"`); generators turn them into Slang names with `glsl_metadata.slang_type`. `glsl_metadata.PRELUDE`, which every shader gets (the pipeline header includes it), holds the engine's helpers: the texture and image helpers, atomics, `floored_mod`, `matrix_inverse`, `outer_product`, `ray_desc`, `packUint2x32`, `float4x4(float3x3)`.

## Entry points

Compute, vertex and fragment code writes a plain `void main()`. `render/shader_entry.lua` renames it and generates the real entry point when the pipeline is created (`ComputePipeline` and `GraphicsPipeline`, so hand built pipelines get it too). The generated `main` takes the builtins the code mentions as parameters, copies them into `static` globals with engine names, calls the user's main and writes the outputs back:

- compute: `thread_id`, `workgroup_id`, `workgroup_thread_id`, `workgroup_thread_index`, `workgroup_count`, `workgroup_size` (from `LocalSize`). A compute pipeline used as ray generation gets `thread_id` from `DispatchRaysIndex()`.
- vertex: `vertex_id`, `instance_id` (GLSL's `gl_InstanceIndex`, base instance included), `draw_id`, and the output `clip_position`.
- fragment: `frag_position` (`gl_FragCoord`), `front_facing`, `primitive_id`, and the output `frag_depth`. A stage's `Depth = "less_equal"` (or `"greater_equal"`) gives `frag_depth` a conservative depth mode.

Attributes on the user's `main` (`[earlydepthstencil]`, `[DerivativeGroupQuad]`) move to the generated one, and compute gets `[numthreads]` from `LocalSize`. Ray tracing stages are written as native entry points (see below).

Varyings are globals: `[vk::location(n)] nointerpolation in uint in_batch;`, `[vk::location(0)] out float4 out_0;`. Code stitched from graphics stages into a compute shader keeps them as plain statics.

## Declarations

- Attributes use single brackets, `[vk::binding(b, set)]`: `]]` ends a Lua long string.
- Globals that are not resources must be `static` (`static const float K = 1.0;`, `static float2 in_uv;`). A global without it becomes a member of an implicit uniform buffer; the binding refuses such shaders and names the variables.
- Quad derivatives in compute are `[DerivativeGroupQuad]` on `main`.
- Shared memory is `groupshared`.
- Push constants and uniform buffers are `[vk::push_constant] ConstantBuffer<T>` and `[vk::binding(b, s)] ConstantBuffer<T>`. Buffers are scalar by default; a block that was std140 or std430 says so: `ConstantBuffer<T, Std140DataLayout>`.
- Storage buffers are `RWStructuredBuffer<T>` / `StructuredBuffer<T>` (`.getCount()`, not `.length()`); a block of fixed members is a one element buffer read through `name[0].member`. A struct with fixed members followed by an unsized array has no structured buffer form; it is `GLSLShaderStorageBuffer<Block, Std430DataLayout>`, a Slang core type despite the name (not part of the glsl module), with `Interlocked*` on its members. Name the layout when the block is not scalar (`RWStructuredBuffer<T, Std430DataLayout>`). Coherent ones are `globallycoherent`.
- Buffer device addresses are pointers: `struct Words_t { uint v[]; }; typealias Words = Ptr<Words_t>;` keeps the GLSL style `Words(address).v[i]`; `uint64_t(ptr)` gives the address back.
- Storage images are `[vk::binding(b, s)] [vk::image_format("rgba16f")] writeonly RWTexture2D<float4> img;`, read and written as `img[p]`. `glsl_metadata.build_storage_image_declaration` makes them from a config's `Format`, `Access` and GLSL named `Type` (`"uimage2D"`). Single channel integer images (`r32ui`, `r32i`) hold scalars and drop the access qualifier, so atomics work on them: `image_atomic_add/max/min(img, p, v)` return the old value. `image_size(img)` returns an int vector like `imageSize`.
- Index a texel's component with a runtime value through `img.Load(p)[i]`: `img[p][i]` takes a texel pointer, which is only valid for scalar images.
- Samplers are combined Slang samplers: `[vk::binding(b, s)] Sampler2D tex;` (`Sampler3D`, `SamplerCube`, `Sampler2DArray`); `glsl_metadata.build_sampler_declaration` makes them from a config's GLSL named `Type`. Explicit reads use the methods (`SampleLevel`, `SampleGrad`, `GatherRed`); `fetch_texel(s, p, lod)`, `texture_size(s, lod)` and `texture_levels(s)` keep GLSL's argument forms.
- `sample_texture(s, uv)` and `sample_texture_bias(s, uv, bias)` sample with the implicit level in fragment shaders (`shader_entry` defines them) and the top mip everywhere else (`PRELUDE`), as GLSL's `texture()` did. A compute shader with quad derivatives redefines them to `Sample` (the visibility resolve does).

## Pitfalls

- Slang drops global inputs a shader never reads and outputs it never writes. The graphics pipeline skips vertex attributes the vertex shader does not consume; the generated vertex `main` writes zero to every vertex output first, so the next stage always finds them. Fragment outputs are not zeroed: a target the code never writes keeps no output, so the attachment is left alone.
- One input varying passed as an entry point parameter makes Slang renumber every global input. Builtin parameters and output parameters do not. `pervertex` inputs only work as parameters, so a stage with one passes all of its inputs as parameters; a dual source output (`[vk::index(1)]`) loses its index as a global, so it is a parameter.
- Processes that miss the shader cache together (test workers, a client and its server) take a lock directory next to the cache file, so one compiles and the others wait for its file; a lock older than a minute is taken over.
- A self referential macro (`#define draw pc.draw`) is expanded again when it is the argument of another macro, so generated aliases point at differently named members.
- `==` and `!=` on vectors compare per component (GLSL's `equal`/`notEqual`). A vector comparison used as one bool is `all(a == b)` or `any(a != b)`. In an `if`, `&&` or a `bool` it fails to compile without them, but a ternary with vector branches silently selects per component: `all(size == gsize) ? a : b`. A per component choice is `select(cond, b, a)` (GLSL's `mix` with a bool blend).
- Atomics are `atomic_add/max/min/or/and/xor/exchange/comp_swap(memory, value)` from `PRELUDE` (`uint`, `int` and 64 bit), returning the old value like GLSL's; they take the memory by `__ref`, so they work on buffer elements, block members and `groupshared`. Barriers are Slang's: `GroupMemoryBarrierWithGroupSync()` for `barrier()`, `DeviceMemoryBarrier()`, `GroupMemoryBarrier()`. GLSL's `mod` is `floored_mod` (the result takes the divisor's sign, unlike `fmod`). Unpacking is core Slang's `unpackHalf2x16ToFloat` and so on; the `pack*` functions keep their names.
- Matrices keep GLSL's memory: a Slang matrix row is what GLSL called a column (`m[i]` is the same vector, `float3x3(a, b, c)` takes the old column vectors, `float4x3` is the old `mat4x3`). So products swap their operands: GLSL `m * v` is `mul(v, m)`, `v * m` is `mul(m, v)`, `a * b` is `mul(b, a)`. `*` between two matrices multiplies per component, it is never a product. `matrix_inverse` and `outer_product(c, r)` (in `PRELUDE`) keep GLSL's meaning; `test/tests/render/shader_matrices.lua` checks all of this on the GPU.
- A matrix built from one scalar fills every element: `float4x4(1.0)` is all ones, not the identity. Write the identity out with its vectors.
- Slang's matrix layout names are transposed relative to SPIR-V: the binding asks for row major to get GLSL's `ColMajor`.
- `#line 1 <id>` makes errors report `<id>` as the file; `slang.ParseError` reads the first error's file, line and message.
- Ray queries are Slang's `RayQuery` with `TraceRayInline` and a `ray_desc(origin, tmin, direction, tmax)` helper; scenes are `[vk::binding(b, s)] RaytracingAccelerationStructure scene;`. The opacity micromap flag is `ray_flag_force_opacity_micromap_2_state()`, which declares the capability Slang's `RAY_FLAG_FORCE_OMM_2_STATE` leaves out. vulkan-raytrace.md covers the software fallback.
- Ray tracing uses Slang's entry points: payloads and hit attributes are `main` parameters (`inout Payload payload, BuiltInTriangleIntersectionAttributes attributes`), tracing is `TraceRay` with a `RayDesc`, reordering is `HitObject` (NV instructions are selected by the device's capability list in `shader_module.lua`).
