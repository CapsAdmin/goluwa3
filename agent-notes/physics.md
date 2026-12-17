# Physics

The rigid body solver lives in `goluwa/physics/` (`physics.lua` the world and its config, `world_step.lua`/`solver.lua` the step, `contact_solver.lua`/`contact_store.lua` contacts, `shapes/`, `constraints/`, `pair_solvers/`, `broadphase.lua`, `islands.lua`). Gameplay on top of it (characters, props, tools) lives in the addons.

## The physics state

The simulation runs in its own LuaJIT `lua_State` (`goluwa/physics/worker.lua`) on its own OS thread, booted headless by `physics.Initialize` (`goluwa/physics/remote.lua`): it loads the global environment and the physics modules only, no entities, window or render code. Nothing is shared but plain data and ffi memory.

- Two kinds of work enter the physics state. Jobs (queued commands and steps, `remote.Submit`) run on the physics thread. Calls (queries, constraint reads, `ExecInWorker`, stats, hot reload: `remote.Request`) run on the main thread, inside the physics state, while the physics thread is idle. A mutex decides who is inside (`wire.ThreadControl`): the main state holds it whenever no job runs, and a call made while one runs first waits for it (`remote.Sync`). The thread waits on its condition from a `jit.off` function: a callback into a state whose thread blocks in a C call made from a trace aborts the process.
- `phys_async` (default on): the `Update` listener takes the job the last frame queued (`physics.TakeSteps`, without waiting when it is still running), and a last `LateUpdate` listener fires `PhysicsUpdate` for the steps the frame owes and submits them (`physics.QueueSteps`), so the steps run during the render and the game sees them one frame later. A frame that finds the job still running only adds its time, at most one step's worth (the simulation slows down instead of the next job growing). A call made by a `PhysicsUpdate` listener while steps of the same frame are queued runs those steps on the physics thread first and waits for them, so per step listeners that query (character movement) serialize a multi-step frame. Off (tests, `test/environment.lua`) waits for every step in `UpdateFixed`, as do `physics.Step`, `physics.Update` and `physics.FinishSteps`.
- Queries block: a call made while a job runs waits for it. `physics.RayCastAsync`, `SweepAsync` and `SweepColliderAsync` (also on the instance) take a key first and never wait: they answer at once when the physics thread is idle and no steps are queued, otherwise with the last answer for that key while the query rides the next job and runs after its steps. Use them where an answer from the last frame is fine (foot planting); per step gameplay queries stay blocking. `physics.IsIdle()` says whether a blocking call would wait; systems that can skip a frame check it (the CPU acoustics tracer). To find the calls that wait, wrap `remote.Sync` and record the caller whenever it blocks.

- Main side: `goluwa/physics.lua` (stepping, queries, events), the `rigid_body` component (`goluwa/entities/components/rigid_body.lua`) and constraint proxies (`goluwa/physics/constraints.lua`). Physics side: `worker.lua` and everything it imports. `goluwa/physics/wire.lua` is the plain-data format between them (vectors, shapes, body and constraint references).
- Body data is a struct row (`goluwa/physics/body_rows.lua`): pose, velocities, previous and step start pose, solver velocities, accumulated force, kinematic and pending poses, ground support vectors and the inertia tensors. The fields on a body are views into its row. The main state allocates the rows the physics state simulates in chunks (`remote.GetRow`) and reads them only while no job runs; any other body (mirrors, tests, helpers) gets a row of its own (`body_rows.BindMissing` in `OnCreate`).
- The component is a mirror of the physics body (`Base = physics/rigid_body.lua`) with its own row, properties, colliders and mass, so geometry questions are answered locally. Writes (`SetVelocity`, `SetPosition`, `Teleport`, `SetPreviousPosition`, `SynchronizeFromTransform`, impulses, waking, sleeping, grounded) change the mirror and queue a command; forces are only commands. A job answers with the handles of the bodies it moved or changed: their Lua flags (awake, grounded, ground body, submerged, sleep timer) are written into the simulated row and `ApplyState` copies the row into the mirror and writes the transform, except the fields the mirror wrote that the physics state has not received yet (`WrittenFields`).
- One job reply covers all its steps: the final states, then the events of every step.
- Handles are reused once the job that let go of the removed body has been taken (`remote.RecycleHandles`), so a removed component's simulated row may belong to another body later.
- Commands are queued and sent with the next job or call, transforms that changed since the last one first. A call into the physics state costs tens of nanoseconds when no job runs; the cost is the encoding.
- Never assign a body's vector fields (`body.Velocity = v`): that unbinds them from the row. On a mirror use the setters (`SetVelocity`, `SetPreviousPosition`, `Teleport`, ...): an in place write only changes the mirror until the next job overwrites it. Solver code that may hold a collider instead of a body moves it with `MovePosition`/`MoveRotation`/`MovePreviousPosition`/`MovePreviousRotation` (a collider moves its body by the same amount). In place writes in hot code go field by field, not `CopyFrom`. Plain fields kept in Lua (`body.TraceOwner = e`) only change the mirror: use `SetTraceOwner`. A shape edited in place (a crouching capsule) is sent again by `body:OnGeometryChanged()`.
- Colliders delegate missing keys to their body, object lifecycle hooks included: a collider defines its own `OnCreate` and `OnRemove` so creating or collecting one does not run the body's.
- Constraints are proxies: methods and PascalCase fields go to the physics constraint (a field read returns a copy, so assign instead of mutating), snake_case fields stay on the proxy for the game's own bookkeeping.
- Impacts, contacts and collision events come back as ffi records (`wire.EventRecord`, `wire.CollisionRecord`, with a `wire.HitRecord` inside); the main state builds the event tables, a collision only when its owner has a handler.
- Entities never reach the physics state. Bodies carry an owner id (`remote.GetOwnerId`); hits, events, `GroundEntity` and `TraceOwner` are translated back. Lua filter functions run in the main state: a filtered query is asked again with the rejected owner excluded until a hit passes, so the result is exact. Inside the step use `FilterMask` (bodies whose `CollisionGroup` is outside it are skipped by CCD and support sweeps).
- Water reaches the physics state as data: the main state builds the fluid regions (`fluid.Refresh`) and sends them with the ocean waves (`goluwa/physics/ocean.lua` samples them) before each step.
- Tests and debug tools that need solver internals run code in the physics state with `physics.ExecInWorker(source, ...)` (`fn(worker, ...)`, bodies in the arguments and results are translated). The step stats are behind `physics.stats`.
- `physics.ExecDeferred(source, ...)` runs the same kind of code on the physics thread after the steps of the next job and returns a record whose `done` and `result` are set when that job is taken: for work on the physics world that can wait a frame and should not run on the main thread (the acoustic probe of a starting sound).

## Testing and measuring

- Tests: `luajit glw test physics/` (or a single file such as `physics/impacts.lua`, `physics/contacts.lua`, `physics/buoyancy.lua`, `physics/wheel.lua`). A flaky physics test is a real nondeterminism bug.
- Benchmarks: `luajit glw bench physics_stress` (zones of stacks, mixed shapes, chains, CCD, ragdolls, characters; `ZONES=a,b` picks some, `QUICK=10 luajit glw --cli --physics lua test/benchmarks/physics_stress.lua` is one short run that prints per zone timings and stats), `physics_synthetic_map` (no assets), `physics_map_stack` (needs a gmod map).
- The solver's traces, profile samples and garbage are in the physics state: measure them there with `physics.ExecInWorker` (the stress benchmark reports garbage of both states). Time the main state spends on a step (commands, applying body states, events) is in `physics.QueueSteps`/`TakeSteps` (or `UpdateFixed` with `phys_async` off); time it waits for the physics thread is in `remote.Sync` (calls made while a job runs) and in `UpdateFixed`.
- JIT variance between processes is large: compare several alternating runs against a copy or worktree of the old code, and compare trajectories (the simulation is chaotic) before trusting a timing difference. See [performance.md](performance.md).
- The physics debug (`N`, `addons/debug/lua/autorun/physics/`) shows bodies, shapes, joints and character parts. The PHYSICS tab of PERF (`perf physics`; `physics_stats` prints it) shows `goluwa/physics/stats.lua` snapshots taken in the physics state (`physics.stats`). `autorun/physics/` only loads with `--3d` or `--physics`.

## Step layout

- Collide once per step, solve soft contacts per substep: broadphase, islands and narrow phase run on the first substep with velocity look-ahead bounds, later substeps reuse the manifolds while both poses stay within the recycle thresholds in `solver.lua`, CCD runs every substep.
- Per substep: integrate (snapshots `SolverVelocity0`) -> one biased soft solve -> `ApplySolverVelocityDelta` moves bodies by the velocity change -> rigid relax sweeps. Substep, iteration and relax counts are config in `physics.lua`.
- World support contacts (`shapes/support_contacts.lua`) sweep on the collide substep and re-apply the cached contacts on later substeps. They only act on mesh and heightmap surfaces.
- Joints are soft velocity constraints solved after contacts in the main solve and before contacts in the relax pass, so contacts (friction included) get the last word.
- Pairs are solved top-down along gravity (`solve_order.lua`).
- Slow ticks (`slow_step.lua`): over `SlowStepTime` a tick logs a `[physics] slow tick` warning split into listeners and step, and the island holding most of the time is put to sleep (never one that cannot sleep). `MaxFrameStepTime` stops a frame's stepping early so slow ticks cannot snowball.

## Engine integration

- The `Update` and `LateUpdate` listeners step the world and fire `PhysicsUpdate` before each fixed step (see the physics state above); `physics.Update` is the manual variable-dt stepper for tests. Do not add your own step.
- Rendering interpolates from `StepStartPosition/Rotation` with `InterpolationAlpha`. Anything reading the interpolated transform must run after physics and before `Render` (`LateUpdate`: camera, ui layout) or it jitters. Use the frame phases in `main.lua`, not `AddGlobalEvent` priorities, since a component global event takes its priority from the first component that registers it.
- Drive kinematic bodies through their entity's `transform`, not `body.Position` (bodies are synced from the transform every step).
- Removed bodies become NULL on the next update: check `body:IsValid()`.
- `Sky` marks collision that closes a level where the sky is seen (UE2 fake backdrop surfaces): it blocks like any wall, and queries that ask whether a point sees the sky pass a filter that skips it.
- Mark world bodies with `SetWorldGeometry(true)` so `RigidBody.WorldGeometryBodies` stays correct; `physics.RayCast` only sees world geometry unless `{IncludeRigidBodies = true}`.
- A `rigid_body` is saved with a scene unless its `Shape`/`Shapes` were set from code (objects a scene cannot store).
- A body built from a model (`ShapeModelPath`) has its entity at the model origin, like the visual: decoded hulls come around the model's `physics.center_of_mass` and the body takes that as its `CenterOffset`. Nothing offsets the visual or places the entity at the center of mass.
- Automatic mass is bounding box volume times `Density` (default 1, in kg/m^3), so content that gives no mass has to set `Density` (wood is about 500).

## Invariants and pitfalls

- Anything that moves a body AND changes its velocity (swept CCD hits, `motion.ApplyBodyMotionDelta`, support push-out) must call `body:SyncSolverVelocity()`, otherwise delta integration moves it twice.
- Never iterate `pairs()` in order-sensitive code: body keyed tables follow ASLR and string keys a per-process hash seed. Use ordered arrays (`island.bodies`, `dynamic_bodies`, a list of names).
- Kinematic bodies: use `HasSolverMass()`, not `not IsStatic()`, for CCD pair decisions.
- `RigidBody.ActivityEpoch` changes when a non-static body wakes, sleeps, changes motion type or is added or removed; static bodies streaming in and out (terrain colliders) do not change it.
- `RigidBody.Instances` (of the component, `goluwa/entities/components/rigid_body.lua`) is every body including each static prop and world collider; outside physics internals and debug tools ask a narrower question instead:
  - `RigidBody.GetActiveBodies()`: what the solver moves this step (awake, kinematic or controller driven). Kept from the activity queue; it does not refresh while a step runs, so callbacks inside the step see the step's list.
  - `RigidBody.GetMovableBodies()`: every non-static body, asleep ones too (colliders that must exist under a resting body, cloth colliders).
  - `physics.QueryBodies(aabb, out)` / `physics.QueryBodiesInRadius(center, radius, out)`: collidable bodies whose fat broadphase bounds touch the box, world geometry included; callers do their own exact test and filter. Bodies made since the last step are found through the dirty and synced lists.
- Big bodies that span too many broadphase cells go to the overflow list; queries find the static ones through a coarse grid (`Broadphase:QueryOverflowAABB`), so never scan `OverflowEntries` per query.
- Per-tick queries must go through the broadphase (`sweep_candidates.CollectRigidBodyCandidates`, `collider_index` for big static bodies), never loop all bodies and colliders. Many rays in one region can share a candidate list (`physics.CollectRayCandidates`, passed as `options.Candidates`). Broadphase entry bounds are fat, so `entry.bounds` includes a margin.
- Rays use each shape's `TraceAgainstBody`; a shape without it can only be hit by sweeps. `body.TraceOwner` makes a trace that ignores an entity ignore the body too.
- Sampled sweeps alias on long distances and step over thin geometry; thin shapes need an analytic point sweep.
- `Vec3` is float32: fixed epsilons fail far from the origin, scale them with coordinate magnitude (`get_sweep_epsilon` in `sweep_mesh.lua`).
- Soft bias selection in the contact solver is branch free; branches there cause trace aborts. `ffi.copy` of a vector followed by reads of it can miscompile in a trace, write fields one by one. Avoid allocation in per-pair code. See [jit-trace-aborts.md](jit-trace-aborts.md).
- `triangle_scalar.SegmentToTriangleSq` has a moondust x86-64 version (`segment_triangle_x64.lua`, see [moondust.md](moondust.md)), used on non-Windows x64 unless `phys_asm_kernels` is off (read at load, set it with `GOLUWA_PVARS`). It must give bit-identical results to `SegmentToTriangleSqLua`: same operation order, no fused multiply-add, compares written so an unordered result fails like Lua's. Change both together; `test/tests/physics/segment_triangle_x64.lua` compares them.
- Inverse inertia singularity tests must be relative to the matrix scale, otherwise very light bodies get zero inverse inertia and cannot rotate.
- Per-pass stamps must be compared with `== stamp`, not truthiness, or sleepers wake forever.
- Velocity heuristics for free grounded bodies (`OnGroundedVelocityUpdate`) must skip jointed bodies; they fight the joint solver.
- Joint accumulators stored as world vectors must drop their component along the free axis before each warm start (`rows.RemoveAxis`): the frame turns between substeps and the leftover would be reapplied unsolved every step.
- A body with `SpinAxis` (wheels) integrates its spin about that axis first, so its axle follows its joint.
- Hinge and ragdoll joints take an optional spring (`joint:SetSpring(neutral, hertz, limit_hertz, damping, zone)`, `rows.SpringRow`) that stiffens near the limits so limbs land on them softly. It is not solved in the relax pass (which would damp it dead) and only sees inertia about the body centres.
- Mesh contacts: every contact path must agree on the same rest gap (collision margin plus slop), or a body gets two resting states and rocks awake. Contacts against meshes are grouped by normal into several manifolds (`ResolvePairClusters`) and reduced to points spanning the footprint. The relax pass treats every contact as touching, so open contacts must be filtered at creation.

- Trace-only bodies (hitboxes that bullets and rays should hit but nothing collides with) use `CollisionMask = 0` and `MotionType = "kinematic"`. The broadphase indexes them for queries but skips pair evaluation when they only move. Every other moving body is tested against all overflow entries each step, and large levels have thousands of those (1700 on Crysis Island).
- Rays and sweeps with `IgnoreRigidBodies = false` visit every overflow entry, while the default (world geometry only) visits just the world bodies. On big levels, use world-only traces where props don't matter.

## Impacts and contacts

- `PhysicsImpact` (global event, after each step) reports collisions above `CollisionPairs.ImpactSpeed`, at most one per entity pair per step. Every path that removes approach velocity (manifolds, CCD and penetration impulses, support contacts, grounding) must record it, or that kind of hit goes silent.
- `PhysicsContact` reports touching pairs that slide (`slip`) or roll (`roll`, `roller`) above `CollisionPairs.ContactSpeed`.
- Positions come from the dynamic body, since world side contact points can be polygon vertices.
- Both events carry `hit_a` and `hit_b`: the surface under each static or kinematic side (with its mesh primitive), traced in the physics state when the event is recorded so the main state never traces for it. A dynamic side has none.
- Tests: `physics/impacts.lua`, `physics/contacts.lua`. Sounds built on these events are in [audio.md](audio.md).

## Source content and maps

- Source `.phy` props: the engine has no centre of mass offset (body origin = centre of mass), so hulls are shifted by the `.phy` mass centre and the visual is a child with `PhysicsNoCollision`. Colliders are handed to the solver as if they were bodies: lever arms and inertia use `body:GetBody()`.
- Models with `ragdollconstraint` blocks load as `physics.ragdoll` and spawn through the `prop_ragdoll` prefab with the `source_ragdoll` component (`addons/game/lua/components/source_ragdoll.lua`): one body per solid, hinges from the constraints, the visual rig driven from the bodies. Only the authority builds the limbs. Test: `luajit glw test addons/sandbox/tests/entities/source_ragdoll.lua`.
- BSP collision (`addons/source_loader/lua/source_loader/bsp.lua`, `bsp_collision.lua`): displacements become triangle meshes, world brushes come from the world model's node tree. `scene_loading.IsLoading()` goes false before the BSP collision body exists: wait for a rigid body whose owner has `static_world`.
- Source units: `units.meters` in `goluwa/static_world/units.lua` (0.75 inch, not 1 inch, per unit).

## Character movement

`addons/game/lua/components/character_movement.lua`, shared by players and npcs (see [characters.md](characters.md)): Source style friction and acceleration applied as one impulse per fixed step on a rotation locked capsule that never sleeps, velocity logic in `OnPhysicsUpdate`. Ground is Source's check (`FindGround` sweeps down), not the contact flag; `TryStepUp` steps onto ledges a rigid capsule cannot roll over, while walkable slopes are followed by velocity.

## Buoyancy and water

`goluwa/physics/buoyancy.lua` applies a per-body grid of cells each substep. Fluid regions come from `goluwa/physics/fluid.lua`: every `water_volume` and the ocean (`fluid.GetOceanLevel`, which render3d overrides; a headless server needs `fluid.SetOceanLevel`). `water.SampleOcean` evaluates the same waves as the shader; feed it `water.GetWaveTime()`, never raw elapsed time. Test: `physics/buoyancy.lua`.

Bodies disturbing the water: `goluwa/render3d/water/impacts.lua` watches `SubmergedFraction` and velocity of the main state's bodies and puts sources on the water where one enters, leaves, bobs against it or moves along it (volume pushed aside, plus a few percent of a slam's kinetic energy). The water pass draws each source as a deep water ring (Cauchy-Poisson: dispersive, filtered by the source's size): the near and mid wave cascades carry what their texels hold, `get_ocean_surface` adds the finer ripples per pixel, the nearshore patch adds them on top of its own surface, and water volumes get them per pixel. Fresh white water goes into the cascades' foam history (drawn as it settles under the nearshore patch), and `surf_spray.lua` throws a crown and a jet of the surf's drops (`water_splash_drops`). Sources live in a ring buffer of 128 for 14 s. Test: `physics/water_impacts.lua`.

## Physgun

`addons/game/lua/weapons/physgun.lua`: right click freezes the held body (a ragdoll part freezes only that limb), reload thaws what this physgun froze. World geometry is never grabbed. On a character with a `BoxRagdoll` it carries the box instead of a limb. Ownership is not checked.

## Vehicles

See [vehicles.md](vehicles.md): wheel joints, the roll mode of keep upright, buoyant hulls with `FluidDrag`, aerodynamic surfaces.

## Toolgun and constraint entities

- Toolgun: `addons/sandbox/lua/toolgun.lua`, one file per tool in `addons/sandbox/lua/tools/`, the weapon in `addons/sandbox/lua/weapons/toolgun.lua`. A tool is a table passed to `toolgun.Register`; `toolgun.ConstraintTool` makes two click constraint tools. Tools run on the authority and push undo entries (`game_history`, through `sandbox_history` on a server, see [networking.md](networking.md)).
- Tool constraints are entities with the `constraint` component (`addons/sandbox/lua/components/constraint.lua`) referencing two entities by GUID (`""` is the world). The physics constraint is built lazily once both bodies exist (scene load order, undo, paste), and it saves, replicates and undoes like any entity.
- `addons/sandbox/lua/game_history.lua` resolves entities by GUID each time and restores bodies before their constraints. Restored and pasted bodies start asleep.
