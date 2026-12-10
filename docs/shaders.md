# Shaders

Shaders are Slang compiled by `goluwa/bindings/slang.lua` (located by `render/slang_locator.lua`, cached by `render/vulkan/internal/shader_module.lua`). The pipelines stitch them together from Lua strings. Code is written in Slang with GLSL names: every shader starts with `import glsl;` (the pipeline header, or `glsl_metadata.PRELUDE` for hand built ones), which provides `vec3`, `texelFetch`, `imageStore`, `gl_GlobalInvocationID`, `rayQueryEXT` and so on. `PRELUDE` also adds what the glsl module lacks (`packUint2x32`, `mat4(mat3)`, cluster ids, the opacity micromap ray flag).

## Declarations

- Attributes use single brackets, `[vk::binding(b, set)]`: `]]` ends a Lua long string.
- Globals that are not resources must be `static` (`static const float K = 1.0;`, `static vec2 in_uv;`). A global without it becomes a member of an implicit uniform buffer; the binding refuses such shaders and names the variables.
- Workgroup size is `[numthreads(x, y, z)]` on `main`; the compute pipeline adds it from `LocalSize`. Quad derivatives in compute are `[DerivativeGroupQuad]`.
- In a compute shader the glsl module's `texture()` samples mip 0 even under `[DerivativeGroupQuad]`; use the sampler's `Sample` there (the visibility resolve maps `texture` to it).
- Shared memory is `groupshared`.
- Push constants and uniform buffers are `[vk::push_constant] ConstantBuffer<T>` and `[vk::binding(b, s)] ConstantBuffer<T>`. Buffers are scalar by default; a block that was std140 or std430 says so: `ConstantBuffer<T, Std140DataLayout>`.
- Storage buffers are `RWStructuredBuffer<T>` / `StructuredBuffer<T>` (`.getCount()`, not `.length()`), or `GLSLShaderStorageBuffer<Block>` for a struct with fixed members and an unsized array (it keeps `.length()` and atomics on members). Coherent ones are `globallycoherent`.
- Buffer device addresses are pointers: `struct Words_t { uint v[]; }; typealias Words = Ptr<Words_t>;` keeps the GLSL style `Words(address).v[i]`; `uint64_t(ptr)` gives the address back.
- Images and samplers keep the GLSL form (`layout(set = 0, binding = 1, rgba16f) uniform image2D img;`); `imageLoad`/`imageStore` reject coherent images.
- Stage inputs and outputs keep the GLSL form with `layout(location = n)`; `flat` is `nointerpolation`.

## Pitfalls

- Slang drops inputs a shader never reads and outputs it never writes. The graphics pipeline skips vertex attributes the vertex shader does not consume, and the generated vertex `main` writes zero to every declared output first.
- An entry point parameter makes Slang renumber all global inputs and outputs, ignoring their `layout(location)`. Things that need a parameter (dual source `[vk::index(1)]`, `pervertex`, `SV_DepthLessEqual`) get a generated `main` that wraps the user's (renamed) `main`; for `pervertex` every input becomes a parameter.
- A self referential macro (`#define draw pc.draw`) is expanded again when it is the argument of another macro, so generated aliases point at differently named members.
- A matrix built from one scalar fills every element: `mat4(1.0)` is all ones, not the identity. Write the identity out with columns.
- Slang's matrix layout names are transposed relative to SPIR-V: the binding asks for row major to get GLSL's `ColMajor`.
- `#line 1 <id>` makes errors report `<id>` as the file; `slang.ParseError` reads the first error's file, line and message.
- Ray tracing uses Slang's entry points: payloads and hit attributes are `main` parameters (`inout Payload payload, BuiltInTriangleIntersectionAttributes attributes`), tracing is `TraceRay` with a `RayDesc`, reordering is `HitObject` (NV instructions are selected by the device's capability list in `shader_module.lua`).
