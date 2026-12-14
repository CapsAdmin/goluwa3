# Unreal Engine projects

`addons/unreal_loader` loads Unreal editor projects (uncooked `.umap`/`.uasset`, UE 4.0 to 5.x) put under `addons/unreal_loader/scenes/<project>/Content/`. Load a map with `map unreal:<name>` (`SunTemple`, `Elemental`, or the full id `<project dir>/<path under Content>`). Only what matters for rendering is read: static meshes (and instanced components), landscapes, decals, materials, textures, point/spot lights, the sun direction, player starts. Blueprint logic, matinee, particles, skeletal meshes, foliage actor instances (`FoliageInfos`) and BSP are not loaded; the test scenes have no foliage or BSP geometry to check them against.

## Layout

- `package.lua`: package summary, name/import/export tables, tagged properties, UE4 bulk data (zlib chunks) and UE5 payloads (the package trailer's FCompressedBuffers, found by their magic). Version gates follow the package's UE4/UE5 object versions; old (pre 4.8) struct arrays have no inner tag and are parsed by shape.
- `project.lua`: `/Game/...` to files, package cache, import resolution.
- `level.lua`: components with template inheritance (a missing property comes from the component's template export, which may be in a blueprint package), UE transform composition (`AttachParent`), streamed sublevels.
- `static_mesh.lua`: UE4 `FRawMesh` source bulk data; UE5 goes through `mesh_description.lua` (the element/attribute containers up to the triangles) into the same raw layout.
- `landscape.lua`: a landscape component as a grid every few quads (`LANDSCAPE_STEP`) from its heightmap: height is red (high byte) and green (low byte), 32768 is zero, 128 steps a unit; each subsection has its own row of texels (`SubsectionSizeQuads + 1`). Weightmaps are not read: landscape layer nodes take every layer as fully painted.
- Decals: a `DecalComponent`'s box (its component transform scaled by `DecalSize`, old content keeps the size in the scale) becomes a `decal` component with `objects` projection; its material is registered under a path (`Material.RegisterOverride`).
- `oodle.lua`: Oodle Kraken decoder (Huffman, RLE and recursive entropy blocks; TANS and multi array blocks are not implemented and error).
- `material.lua`, `material_graph.lua`: a material graph compiles to one program whose code only depends on the graph's shape: every number is a param slot (`UE_PARAM(i)`), textures are slots (`ue_sample_N`) and uv sets are `UE_UV(k)`, so instances of one parent share a program. It runs live as a surface program (see [render3d-pipeline.md](render3d-pipeline.md), Surface programs) with block compressed copies of its sources (`storage/cache/unreal_textures/`), and is also baked in uv0 space with `texture_compress.Recompress` into `storage/cache/unreal_materials/` as the fallback textures (shadows, ray hits, translucency, while its pipeline compiles). Instance parameters override the parent graph's; static switches change the shape. Constant outputs become material multipliers.
- `texture.lua`, `texture_decode.lua`: texture sources (PNG or raw) are decoded on worker threads into lossless mipped GPU textures that the bakes sample.

## Conventions

- UE is left handed, X forward, Y right, Z up, centimeters: engine = `(y, z, -x) * 0.01`. This is a mirror, so mesh winding is swapped and a mirrored component's determinant goes into `scale.x` (`units.ToEngineTransform`).
- Tangents are rebuilt from uv0 with `vertex_math.BuildTangents`; UE (DirectX) normal maps then need no green flip. Unreal also uses the uv0 tangent frame for normal maps sampled through other uv sets.
- PNG compressed `TSF_BGRA8` sources store the bytes as BGRA: swap red and blue after decoding.
- A normal input that only takes two channels gets its z rebuilt.
- Light intensity: inverse squared lights are lumens. Old unitless lights (`bUseInverseSquaredFalloff = false`) light `Intensity * falloff` lux with no distance term (the x16 unitless multiplier only applies to inverse squared lights); they are matched to an inverse square light at half the attenuation radius, an approximation.
- The source mesh is stored as imported: apply the source model's `BuildSettings.BuildScale3D` (often 0.5 in old content) or meshes come out at the wrong size.
- Unreal triangles wind clockwise around their normal. Meshes without stored normals (`bRecomputeNormals`) get theirs from the winding, which must follow that, or they light from inside.
- Unreal 4 has no dynamic global illumination: emission lights the scene only through baked lighting, and only for components with `bUseEmissiveForStaticLighting`. Materials of UE4 maps only emit light (`EmitsLight`) for such components; UE5 (Lumen) maps keep it on. Landscapes with an emissive material would otherwise put millions of triangles into the emitter tree.
- Material function calls name their inputs (`InputName`) and outputs (`OutputName`); bind by name, `SortPriority` is often unset.
- Per pixel graph nodes (vertex color, world position, camera vector, normals, fresnel, time, tangent/world transforms, landscape layer coordinates) read `UE_*` macros, which the surface program defines from the fragment in unreal space (centimeters, `(-z, x, y)` of the engine's) and the uv space bake as constants of a white surface facing the camera. Common `/Engine` material functions are written out in `ENGINE_FUNCTIONS`; others pass their first input through.
- Static switch and component mask overrides of an instance are tagged `StaticParameters` in newer content and a native set after the properties in older content (`bHasStaticPermutationResource`).
- Vertex paint placed per component (override vertex colors) is not read, so materials that mask layers by vertex color show the mesh's own colors.
- A failing material bake is logged and the material falls back to constants; delete `storage/cache/unreal_materials/` to rebake after changing the compiler.
