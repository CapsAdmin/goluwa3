# Procedural assets

Shared core for assets made in Lua from a seed and a config, with textures drawn on the gpu: `addons/procedural/` (`lua/procedural/`). Libraries built on it: `foliage` ([foliage.md](foliage.md)) and `props` (furniture, `addons/props/`). Nothing is built until an asset is loaded.

## Libraries

- `library.New(namespace)` returns a registry with `AddGenerator(name, {category, defaults, build})`, `Resolve`, `Build`, `AddMaterial`, `GetMaterial`, `AddPreset`, `RegisterModel`, `RegisterAll`, `GetModelPaths`. The namespace names the asset paths (`models/<namespace>/<category>/<preset>.lua`, `materials/<namespace>/...`, `textures/<namespace>/...`) and materials (`<namespace>/<name>`). `Build(name, config)` returns parts `{mesh, material}` and caches per resolved config. A config only holds keys that differ from the defaults; unknown keys are errors. A library module sets `import.loaded[...]` to itself before importing its generators, which import it back.
- **Model assets** are `procedural_model` descriptors loaded through `assets.GetModel`/`model_loader.LoadModel`, so the paths work wherever a model path does (visuals, the model component, scatter prototypes, billboards). A generator with `lods = n` gets its builds with `lod = 1..n` appended as LOD polygons.
- **Reproducible**: all randomness comes from `random.lua` (exact 32 bit hashing). A part of an asset takes a named fork (`rng:Fork("legs")`) so adding a draw to one part does not move the others. Texture glsl uses integer hashes, never `fract(sin())`, so every gpu draws the same picture.
- `editor.lua` (`editor(library, generator)`) is a live preview with the generator's config as editable properties; `gallery.lua` (`gallery.Spawn(library, blocks, parent, origin)`) lays out a library's presets by category.

## Textures and materials

- `textures.lua` is the framework; libraries add kinds (`textures.AddKind(name, {glsl, defaults, wrap, cutout})`) from their own module. A kind's glsl defines `Surface surface_at(vec2 uv)` with the noise helpers of the framework; config keys are shader constants (`color*` keys are sRGB colours), so a config is a shader compiled once and cached. A request's config merges over the registered one (`assets.GetTexture(path, {config = {...}})`).
- Channels: `albedo`, `normal` (from the surface height and `bump`), `roughness`, `transmission`, and `blend` (a kind that defines `vec2 blend_at(vec2 uv)`, the modulate texture of a second texture layer). `AddMaterial(name, {textures = {channel = {kind, config}}, material = {...}, back = name})`: a material has either no maps or at least albedo, normal and roughness; `albedo2`/`normal2` fill the second layer.
- **Storage**: every texture is block compressed (see [texture-compression.md](texture-compression.md)) and cached as dds under `storage/cache/procedural_textures/`, keyed by a hash of the glsl, the channel and the framework sources (so editing the framework rebuilds every texture once). Cutouts (`cutout = true`) are painted premultiplied and go through `goluwa/render/cutout_texture.lua`, which keeps alpha-test coverage per mip. A compressed texture cannot be `Download`ed; `textures.BuildData` returns the dds for tests.

## Meshes

- `mesh_builder.lua` writes the packed vertex layout. Give triangles counter clockwise from the side the normal faces; the builder converts to the engine winding. `Build{static = true}` skips the vegetation skeleton pass for things that never bend.
- Organic pieces: `Tube` (rings along a path, optional tip cap), `Card`, `BuildNormals`/`WeldNormals`, `Transform`.
- Hard surface pieces: `Polygon(points, uv, inside)` is one flat face that orients itself away from the `inside` point, so solids are built without tracking winding; `Box(x, y, z, sx, sy, sz, bevel, tile)` is a chamfered box; `Extrude(outline, depth, bevel, tile)` turns a convex outline in xz into a slab with chamfered edges; `Lathe(profile, sides, tile)` spins `{radius, y}` points around y with smooth normals. `Slab(contours, depth, map, tile, options)` is a 2D outline with holes (`Triangulate`: ear clipping with holes bridged in, then Delaunay edge flips that keep the outline edges; orientation is fixed up) given a thickness through `map(u, v, w)`, which places panel space in 3D (tapered walls, a sagging seat); face normals come from the map, so a curved map shades smoothly over long triangles, and side walls are smooth around rounded outlines and split at sharp corners. `options.joined(a, b)` leaves out the side wall of an outline edge that meets another piece (a cap left inside a joint shows up in lighting), `options.u_offset` continues the texture from the piece before it. Engine tangents are averaged per triangle without weighting by size, so sliver triangles give bad tangents and a dark strip along the edge they fan from: keep triangulations well shaped. `Subdivide` splits long outline edges so a curved map bends them. `Patch(columns, rows, surface)` is a smooth parametric grid (rounded corners), facing `cross(d/du, d/dv)`. Flat faces get box projected uvs in meters over `tile` (`MeshBuilder.BoxUV(1 / tile, grain_axis)`); a box puts its longest axis along u, so wood grain follows the plank.

## Props

`addons/props/`: kinds `plastic`, `wood` (grain along u, knots, weathering), `metal` (brushed or painted, scratches, stains) in `textures.lua`; materials in `materials.lua`; generators `plastic_stool`, `street_table`, `bench` in `furniture.lua`. Presets are `models/props/furniture/<preset>.lua`. Example: `addons/props/lua/examples/props_gallery.lua`; editor: the `Props` desktop program or `props_editor <generator>`. Props are visual only so far: they have no collision shapes.

## Tests

`addons/procedural/tests/procedural.lua` (random streams, mesh builder chains, boxes, triangulation), `addons/props/tests/props.lua` (every preset builds, stands at its height), `addons/foliage/tests/foliage.lua`.
