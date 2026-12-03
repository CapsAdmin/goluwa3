# Cluster LOD (`goluwa/render3d/cluster_lod/`)

Large static models are drawn as a per frame cut through a hierarchy of triangle clusters (`r_cluster_lod`, on by default). The hierarchy is built on a worker thread (`build.lua` through `thread_pool`, algorithm in `hierarchy.lua`) the first time a polygon is drawn, from its `packed` vertex data, unless the polygon carries a stored one (below). Building is slow, so models that are loaded often should keep theirs in a file. Only polygons that keep packed data qualify (Source 2 models, `.mesh`, cgf), above `r_cluster_lod_min_triangles`, with a material that is not translucent, not height mapped and not a decal (`cluster_lod.IsMaterialEligible`); alpha tested and bending plants qualify. `r_cluster_lod_error` is the one pixel error budget: the raster, the shadow maps and the ray traced scene all take the cut it gives through the camera's projection (`cluster_lod.SetView` once per frame, `cluster_lod_fine_enough` in every selection pass). A shadow caster or traced surface finer than the drawn one lies above it and shadows it in patches the shape of the coarse triangles, so no consumer may use a finer cut than the raster.

A related path, cluster streaming (`scene/cluster_stream.lua`, `cluster_stream/`, `r_cluster_stream*`), draws meshes baked into cluster stream files from streamed cluster pages as a gbuffer extra; rays and shadow maps see a reduced fallback mesh.

## Stored hierarchies

- A finished build is kept on the polygon as `polygon.ClusterHierarchy` (`version`, `grow_pieces`, the build's `meta` and its blob as a string). `.mesh` files store it per mesh and `reader.Polygon` puts it back when its version matches `cluster_lod.GetBuildVersion()` (a CRC of `build.lua`, `hierarchy.lua`, `format.lua` and `vertex_layout.lua`). `Request` uses a stored hierarchy with the same `grow_pieces` instead of starting a job, and finishes it on the next `Update` like a job, never inside a draw.
- `cluster_lod.OnBuilt(listener)` runs after a fresh build; the procedural library writes the hierarchy back into the model's cache file there.
- The build also picks the cut errors (`build.CutErrors`, sorted on the worker); `BuildCuts` only gathers their index ranges.

## Hierarchy

- Clusters of up to 128 triangles are grouped and simplified to half by quadric edge collapse, regrouped across the old borders each level, until one cluster is left. Cluster triangles index the original vertices, except grown pieces (below), whose vertices the build returns and `finish` appends to the polygon's mesh (`Polygon3D:AppendClusterVertices`); the mesh's own indices stay valid, so every path draws from the one buffer. `polygon3d.packed` keeps only the original vertices.
- Group and mesh borders are locked, and a collapse never creates an edge between two locked vertices, so neighbouring groups always agree on their shared border. Groups that cannot simplify enough stay as roots.
- Error is the propagated vertex deviation, accumulated along the merge chain. A collapse is measured both ways: the removed vertex against the new triangles, and a grid of points on each moved triangle against the old triangles around both ends, since a moved triangle can stretch over a hole or gap the removed vertex never sees (perforated sheets, cable bundles). Parent bounding spheres contain their children's, so the projected error is monotonic and a cluster is drawn when its own error is under the budget and its parent's is over it. UV, normal and bending deviation gate collapses but are not part of the bound.
- UV seams: simplification runs on position topology with a uv island id per triangle; a vertex may only collapse into one that touches all its islands, so every corner keeps a valid wedge.
- Thin shells: the two sides of a sheet are simplified separately, and once either moves by more than half the gap between them they cross, the inner side poking through the outer one and shadowing it in patches. Each vertex's clearance (the nearest surface of the same mesh facing the other way, along its normal, within a few cells of a triangle grid) bounds how far a collapse may move it.
- Open edges add a plane through the edge at a right angle to its triangle to the collapse quadrics, so a strip shortens along its edges instead of folding across its width (plane quadrics alone make an in-plane fold free).
- Separate pieces (leaf cards, petals, crossed strips) share no edges to collapse: each group also tries leaving whole pieces out, the one whose points lie nearest another living piece first, and keeps whichever of that and the collapses reaches half with less error. Pieces holding a vertex another group shares stay. A piece's points are sampled along it, not only at its extremes (a lattice strand touches the frame at its ends). The error is the gap to the nearest living piece where the survivors grow (below), so a canopy only coarsens once its leaf spacing is under the pixel budget; elsewhere a removed piece costs at least its own radius, since it simply vanishes (a gate's bars or a chair's legs stay until they are that small on screen).
- Leaving pieces out would thin a canopy, so for alpha tested materials (`cluster_lod.Request(polygon3d, grow_pieces)`, cutouts such as leaf cards) the survivors grow about their centre until the group's area holds (Unreal's PreserveArea does the same by pushing open edges): coarser foliage has fewer, bigger leaves. Shared and locked vertices stay put. A removed triangle that has a surviving triangle facing the other way close behind it (the back of a thin shell) lost no coverage and is not grown for. Growth is skipped when the loss is over 4x what survives, and is not counted in the error, since the grown pieces stand in for the removed ones.
- Grown positions are new vertices that copy their source vertex's attributes (uv, normal, tangent, bending colour, pivot, chain), so the leaf texture stays whole and wind bends the card from its stem. A grown triangle keeps its source triangle's opacity micromap entry (`cluster_rt` maps it back through the source vertices).
- Area preserved by growth over-covers somewhat: grown cards overlap less than the clumped originals and widen the silhouette. Alpha mips thin distant cutouts on their own, so judge coverage against a high resolution reference, not the error 1 shot at distance.
- A group that cannot simplify is retried with looser rules: first open edges no other group or chunk shares may collapse and attribute tolerances widen, then uv seams are ignored too. The error stays the measured position deviation.

## Cluster streaming

- A group is the unit of residency: its clusters load and unload together and are replaced all at once by the coarser clusters it was simplified into, when its error at its sphere is under the budget. A group links to the groups holding those coarser clusters, which must be resident before it is.
- A cluster carries its own error (from the group it was simplified from, `gen`, or -1 at the finest stored level) besides the bounds it is culled by.
- Every level together with the root groups below it is a whole watertight mesh; the fallback mesh rays and shadow maps see is the finest such level within the fallback triangle budget.
- Groups are split into a node tree of small spatial leaves. A node's sphere bounds its groups' spheres and its error is their largest, so a node whose error projects under the budget has no group that draws, and the per frame cpu walk stops there. The walk emits a superset of candidates and the cull pass decides exactly.

## Raster

- `scene/draw.lua`: a polygon in cluster mode has one group that the row cull skips; `scene_cluster_cull` (one thread per row and cluster) writes one indirect command per visible cluster into the buffers the multi draw already reads. It follows the row cull because it needs the row's seen stamp, and it repeats the row's discrete LOD choice.
- Command space per set is `group_capacity + CLUSTER_COMMANDS`; the cluster pass undoes its count on overflow so the finalize pass cannot write out of its region.
- Shadow maps cast the same cut (`scene_shadow_cluster_cull`, after the shadow finalize, one command per cluster), not the whole mesh. Clusters behind the camera, which only cast shadows or get traced, take the cut by distance. Cascades that are not redrawn every frame keep the cut of the frame they were drawn in.
- Draw streams (scatter) take the same path for parts whose polygon is clustered: the part draws the polygon's own mesh and gets a clustered group. The stream cull places each instance once, as for any part, and lists `(slot, part)` for each clustered part in a list sized by the stream's room (an exact bound). `scene_stream_cluster_cull` runs one workgroup per listed instance over the part's clusters and writes one command per cluster of the cut, all pointing at that one slot, so no matrix is copied. Shadows do the same per cascade (`scene_shadow_stream_cluster_cull`) with the camera's cut. Parts are re-synced in `BeginStreams` when a hierarchy finishes (its mesh may have grown).
- Stream commands share the `CLUSTER_COMMANDS` space with rows; past it clusters are dropped for the frame.

## Ray tracing

- With `VK_NV_cluster_acceleration_structure` (`r_rt_clusters`, `scene/cluster_rt.lua`) every cluster is built once as a cluster acceleration structure, and each frame `cluster_rt_select` picks the raster's cut per instance (the same error test, without the frustum test, since rays come from everywhere) and builds one BLAS per instance from it.
- The cluster id is the cluster's first triangle in the index pool, so `scene_query_primitive` (`hit.lua`) turns a hit into a pool triangle and the instance's cluster mesh row (`meshes.GetClusterRow`). Every place that reads a hit's primitive must use `scene_query_primitive`.
- Without the extension, `cluster_lod.BuildCuts` makes a few uniform-error cuts as index buffers over the same vertices, and `bridge.UpdateVisual` adds a ray only row per cut (`meshes.GetCut`) beside the full detail row, which gets `FLAG_RT_LOD` so raster passes ignore the ray-only level fields. These cuts switch by distance at a reference projection, so they only approximate the raster's cut.
- Bending materials keep the fixed cuts, since their BLAS copies are bent per frame.
- Traced stream rows of a clustered part pick the coarsest fixed cut whose error at the instance's distance is under the budget (the ray part carries the cuts' mesh rows, scene parts and errors), so rays never see a finer surface than the raster draws.

## Inspecting

- `r_cluster_lod_debug 1` tints models drawn through the cluster path green and ones waiting for their hierarchy yellow.
- `cluster_lod_why [name part]` lists why meshes are not clustered (from `draw.GetClusterReport`).
- Test: `test/tests/render3d/cluster_lod.lua` (cpu builder, cull readback, traced BLAS by distance).

## Pitfalls

- A cast pointer into a blob does not keep it alive (`ffi.cast` of a local `ffi.new`): hold the blob.
- Do not call `BuildBoundingBox` on a polygon made with `UploadVertexArray`; it rebuilds from the empty `Vertices` table.
- `os.clock()` in a worker counts process cpu time, so build seconds in the stats are inflated.
- Existing rows do not switch when `r_cluster_lod` changes; set it before loading.
