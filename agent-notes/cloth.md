# Cloth

One GPU solver simulates all cloth: props (flags, flag strings, anything with `parts.cloth`) and the vphys cloth of Source 2 characters. Sources: `goluwa/render3d/cloth/solver.lua` (descriptions, instances, colliders, the compute pass), `cloth/mesh_cloth.lua` (builds a description from a model's meshes), the `cloth` component (`goluwa/entities/components/cloth.lua`), the rig front end `goluwa/render3d/animation/cloth.lua`. Tests: `test/tests/render3d/cloth.lua`.

## Solver

- XPBD with small substeps: verlet integration, then per iteration collisions and distance constraints (`min`/`max` limits and a compliance; compliance 0 is rigid). Constraints are graph coloured on the CPU when a description is built, so a colour solves in parallel without atomics. Pinned particles (`inv_mass` 0) do not count as conflicts.
- One workgroup per cloth (`LOCAL_SIZE` threads, `PER_THREAD` particles each, so at most `MAX_PARTICLES`), positions in shared memory, previous positions in registers. All cloth of a frame is one dispatch; cost is set by the largest cloth, not the count.
- It runs inside `skinning.Dispatch`, after the rig matrices are uploaded and before skinning, so rig cloth can offset its bone matrices on the GPU. Mesh output (positions, normals, tangents, previous positions) goes into a dynamic clone of the mesh and is refit in the ray traced scene like skinned meshes (`skinning.updated`).
- Simulation is in the owner's model space. Each frame the previous positions are moved by the owner's motion (`Instance:Prepare`), so cloth keeps its world position while its owner moves; a jump past `TELEPORT_DISTANCE` resets it. What the owner moves faster than `MAX_OWNER_SPEED`, and the part of a slow frame past `MAX_STEPS`, the cloth goes along with instead of feeling it: after a hitch a body catches up most of a meter in one short frame, which cracked cloth like a whip.
- Cloth steps by `physics.GetMovedTime()`, not by the frame's `dt`: bodies are drawn from steps queued a frame earlier, so with uneven frames their movement over `dt` is not their speed.
- Fixed substep with an accumulator; what is drawn is carried on from the last substep by its speed, so it is not behind its pins. What is pinned goes on from where the last step left it (the shader keeps that) to its target. Colliders and the targets of rig cloth are interpolated to each substep's time: whoever writes them keeps where they are at `instance.blend_end` and starts there in the next frame, otherwise the cloth jitters with frame time.
- Buffer references are assumed 16 byte aligned: every section of a description buffer starts on 16 bytes. A misaligned `uvec2` read hung the GPU.

- Bending is soft, but only down to `FOLD_LIMIT` of the rest distance across an edge. A triangle folded onto its neighbour has all edges at their length, so without the limit whole borders crumple against a body and stay that way. A rest shape must not have creases sharper than that either: spread a fold over several columns.

## Wind

- Particles with triangles get a pressure force along their normal and a smaller tangential drag (`pressure` is about air density / (2 x area density), `skin` the tangential share), from the relative velocity of the wind and the particle. Flutter and travelling waves come out of this with soft bending; nothing is animated by hand.
- Particles without triangles (rig cloth) get isotropic drag.
- The wind is the shared wind field (`wind_at`, [wind.md](wind.md)) at each particle, so trees, rain and flags gust together, plus the cloth's own small advected flutter (`turbulence`), which the field's swirls are far too large for.

## Colliders

- Capsules and rounded boxes in model space, with their start and end of the frame. Rig cloth adds its body capsules; every cloth adds the movable rigid bodies near it (`solver.CollectBodies`, the owner's own bodies skipped). Friction moves the previous position, so a moving collider drags the cloth.
- No world geometry and no self collision.

## Mesh cloth (`parts.cloth`)

A generator returns `parts.cloth = {sheets = {part, ...}, ropes = {{part = i, points = {...}}}, pins = {...}, stitches = {...}, ...settings}`; it is stored in the model cache's `extra`, the loader passes it on and `visual` adds a `cloth` component that binds it to the model's primitives.

- `sheets`: parts whose vertices are welded by position into particles; edges become stretch constraints, the opposite corners across each edge bending constraints.
- `ropes`: a chain of particles at `points` with a `radius`; the part's vertices ride the chain (offset from the nearest particle, turned with the local direction), so a tube mesh follows it. Besides the links between neighbours, links at doubling spans cap the distance at the rest arc length between their ends, which no real rope breaks; without them a long rope carrying flags stretched tens of percent in wind, since one pass moves a correction only a few links.
- `pins`: particles at these rest positions are fixed. One with a `pull` is free but drawn there, by that much of the way in a 60th of a second. `air[part]` is how much of the wind and the drag a sheet feels, less is heavier. `stitches`: sheet particles at these positions are tied to the two nearest rope particles.
- Every free particle gets a tether to its nearest pin, limited to the rest path length through the rigid constraints (long range attachments), which keeps hanging cloth from stretching with few iterations. Tethers do not run through ropes: a rope pinned at both ends that stretches against tethers to either end is held straight from each pin into a v with a cusp in the middle.
- Masses are physical and then scaled so the mean free particle weighs 1 (compliances keep their meaning): sheets by area and `density` (kg/m²), ropes by cross section and `rope_density` (kg/m³). A cord is much heavier per particle than a corner of a small flag, so the flags give way to the rope instead of stretching it. Rope particles get the drag of a cylinder of their radius (the per particle `drag` scale of `pressure`).
- Settings default to `mesh_cloth.DEFAULTS`. Build the rest shape flat; folds come from the simulation, and a folded rest shape is what the bending constraints hold.
- Cloth further than `Cloth.MAX_DISTANCE` (scaled by the view scale) or outside its visual's cull distance stops stepping and keeps its last shape.

## Worn cloth

- With `capsules` in the spec the cloth is worn: `cloth/followers.lua` moves its pins and capsules with the bones of the model it is part of (points are `{x, y, z, bones = {{name, weight}, ...}}`). The component steps in `LateUpdate` after `bone_merge`, as clothes get their bones there.
- The wearer's own bodies (hit capsules, `TraceOwner`) are not colliders, the capsules are. They would fill up `MAX_COLLIDERS`.

## Worn sheets

- `goluwa/render3d/animation/worn_sheet.lua` folds clothes that lie on a body and are skinned with it. A skin with `Sheet` has a coarse cloth whose points are vertices of its finest mesh, so fitting it to another body moves them too. The rig poses them on the CPU, the solver gives how far each point moved and turned from there (`offsets`), and the skinning shader blends that of three points into each vertex. At rest the offset is 0, so the drape of the mesh stays.
- No capsules: each point knows which way is out of the body behind it and how far away that is (`Behind`), and does not go further in. It gets out by `REACH` but along the body only by `SLIDE`. With more than that, folds go through each other and show as black holes, as there is no self collision.
- The cloth is drawn from both sides, or the back of a deep fold is a hole.
- It fades out between `FADE_FROM` and `FADE_TO` meters, where it is only skinned.

## Pitfalls

- A scratch scene that follows a character has to read `transform:GetWorldMatrix()`: `GetPosition()` is that of the last physics tick, and a camera on it jitters by centimeters against what is drawn.

- Fast cloth leaves thin TAA disocclusion trails; they are not wrong motion vectors (the gbuffer reads the per vertex previous positions).
- `prewarm` steps a new cloth forward once, so flags are not flat when they stream in; it costs one long dispatch.
