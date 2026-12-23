local Vec3 = import("goluwa/structs/vec3.lua")
local AABB = import("goluwa/structs/aabb.lua")
local physics_constants = import("goluwa/physics/constants.lua")
local contact_resolution = import("goluwa/physics/contact_resolution.lua")
local toi = import("goluwa/physics/toi.lua")
local gjk_epa = import("goluwa/physics/gjk_epa.lua")
local polyhedron_cache = import("goluwa/physics/polyhedron/cache.lua")
local stats = import("goluwa/physics/stats.lua")
local collider_index = import("goluwa/physics/collider_index.lua")
-- a builtin LuaJIT cannot record ends the trace so the side traces of a pair handler do not inherit the dispatch loop locals
local trace_break = import("goluwa/jit/tracebreak.lua")
local pair_solver_helpers = {}
local EPSILON = physics_constants.EPSILON
local axis_data = {
	{"x", Vec3(-1, 0, 0), Vec3(1, 0, 0)},
	{"y", Vec3(0, -1, 0), Vec3(0, 1, 0)},
	{"z", Vec3(0, 0, -1), Vec3(0, 0, 1)},
}
local CCD_MIN_SAMPLE_STEPS = 12
local CCD_MAX_SAMPLE_STEPS = 96
local CCD_REFINE_STEPS = 14
local TEMPORAL_TOI_MIN_SAMPLE_STEPS = 10
local TEMPORAL_TOI_MAX_SAMPLE_STEPS = 48
local TEMPORAL_TOI_REFINE_STEPS = 7
local MOTION_SCALE_AABB = AABB(0, 0, 0, 0, 0, 0)

local function normalize_candidate(vec)
	if not vec then return nil, 0 end

	local length = vec:GetLength()

	if length <= EPSILON then return nil, 0 end

	return vec / length, length
end

function pair_solver_helpers.IsSolverImmovable(body)
	return body:IsSolverImmovable()
end

function pair_solver_helpers.HasSolverMass(body)
	return body:HasSolverMass()
end

local function get_body_ccd_motion_scales(body)
	local min_scale = nil
	local max_scale = nil
	local radius = body:GetSphereRadius()

	if radius and radius > EPSILON then
		min_scale = radius
		max_scale = radius
	end

	local half_extents = body:GetHalfExtents()

	if half_extents then
		local hx = math.abs(half_extents.x or 0)
		local hy = math.abs(half_extents.y or 0)
		local hz = math.abs(half_extents.z or 0)
		local local_min = math.min(hx, hy, hz)
		local local_max = math.max(hx, hy, hz)

		if local_min > EPSILON then
			min_scale = min_scale and math.min(min_scale, local_min) or local_min
		end

		if local_max > EPSILON then
			max_scale = max_scale and math.max(max_scale, local_max) or local_max
		end
	end

	local margin = body:GetCollisionMargin() or 0
	local fallback_scale = math.max(margin * 2, 0.05)
	return min_scale or max_scale or fallback_scale,
	max_scale or min_scale or fallback_scale
end

local function get_ccd_motion(body)
	local position = body:GetPosition()
	local previous_position = body:GetPreviousPosition()
	local dx = position.x - previous_position.x
	local dy = position.y - previous_position.y
	local dz = position.z - previous_position.z
	local linear_motion = math.sqrt(dx * dx + dy * dy + dz * dz)
	local min_scale, max_scale = get_body_ccd_motion_scales(body)
	local current_rotation = body:GetRotation()
	local previous_rotation = body:GetPreviousRotation()
	local dot = math.min(1, math.max(-1, math.abs(previous_rotation:Dot(current_rotation))))
	local angle = math.acos(dot) * 2
	return math.max(linear_motion, angle * max_scale), min_scale
end

local function should_use_auto_ccd(body)
	if body:GetAutoCCD() ~= true then return false end

	if body:IsStatic() then return false end

	local motion, min_scale = get_ccd_motion(body)
	local threshold_ratio = body:GetAutoCCDThreshold() or 0.5
	local threshold = math.max(
		min_scale * math.max(threshold_ratio, 0),
		(body:GetCollisionMargin() or 0) * 2,
		0.05
	)
	return motion > threshold
end

function pair_solver_helpers.ShouldUseCCD(body)
	if body:GetCCD() == true then return true end

	return should_use_auto_ccd(body)
end

local FORCED_CCD_SIZE_RATIO = 0.25

function pair_solver_helpers.ShouldSweepBody(body)
	if body:GetCCD() ~= true then return should_use_auto_ccd(body) end

	if body:IsStatic() then return false end

	local motion, min_scale = get_ccd_motion(body)
	return motion > math.max(min_scale * FORCED_CCD_SIZE_RATIO, 0.01)
end

function pair_solver_helpers.ShouldUsePairCCD(body_a, body_b)
	if body_a:HasSolverMass() and pair_solver_helpers.ShouldUseCCD(body_a) then
		return true
	end

	if body_b:HasSolverMass() and pair_solver_helpers.ShouldUseCCD(body_b) then
		return true
	end

	return false
end

function pair_solver_helpers.IsSimpleBody(collider_list)
	collider_list = collider_list or {}

	if #collider_list ~= 1 then return false end

	local collider = collider_list[1]
	local local_position = collider:GetLocalPosition()
	local local_rotation = collider:GetLocalRotation()
	return local_position:GetLength() <= EPSILON and
		math.abs(local_rotation.x) <= EPSILON and
		math.abs(local_rotation.y) <= EPSILON and
		math.abs(local_rotation.z) <= EPSILON and
		math.abs(local_rotation.w - 1) <= EPSILON
end

function pair_solver_helpers.TryInvokePairHandler(solver, body_a, body_b, entry_a, entry_b, dt)
	local shape_a = body_a:GetShapeType()
	local shape_b = body_b:GetShapeType()
	local handler = solver:GetPairHandler(shape_a, shape_b)

	if handler then
		stats:Count(handler.name)
		trace_break()
		return handler.callback(body_a, body_b, entry_a, entry_b, dt), true
	end

	stats:Count("pairs_missing")
	solver:WarnMissingPairHandler(shape_a, shape_b)
	return false, false
end

local DISPATCH_QUERY_AABB = AABB(0, 0, 0, 0, 0, 0)
local DISPATCH_COLLIDERS_A = {}
local DISPATCH_COLLIDERS_B = {}
local RECYCLE_POSE_THRESHOLD = 0.005
local RECYCLE_ROTATION_DOT = 0.99995
local STEP_REUSE_POSE_THRESHOLD = 0.05
local STEP_REUSE_ROTATION_DOT = 0.995
local RECYCLE_SQUARED = RECYCLE_POSE_THRESHOLD * RECYCLE_POSE_THRESHOLD
local REUSE_SQUARED = STEP_REUSE_POSE_THRESHOLD * STEP_REUSE_POSE_THRESHOLD

function pair_solver_helpers.IsPoseInvalidated(body, cached_pose, squared_threshold, min_rotation_dot)
	if not cached_pose then return false end

	local position = body:GetPosition()

	if
		(
			position.x - cached_pose.px
		) ^ 2 + (
			position.y - cached_pose.py
		) ^ 2 + (
			position.z - cached_pose.pz
		) ^ 2 > squared_threshold
	then
		return true
	end

	local rotation = body:GetRotation()
	return math.abs(
			rotation.x * cached_pose.rx + rotation.y * cached_pose.ry + rotation.z * cached_pose.rz + rotation.w * cached_pose.rw
		) < min_rotation_dot
end

local function build_dispatch_query_aabb(body, other_body, bounds)
	local pad = math.max(
		(
				body:GetCollisionMargin() or
				0
			) + (
				body:GetCollisionProbeDistance() or
				0
			) + (
				other_body:GetCollisionMargin() or
				0
			) + (
				other_body:GetCollisionProbeDistance() or
				0
			),
		physics_constants.DEFAULT_COLLISION_MARGIN,
		physics_constants.EPSILON
	)
	local query = DISPATCH_QUERY_AABB
	query.min_x = bounds.min_x - pad
	query.min_y = bounds.min_y - pad
	query.min_z = bounds.min_z - pad
	query.max_x = bounds.max_x + pad
	query.max_y = bounds.max_y + pad
	query.max_z = bounds.max_z + pad
	return query
end

-- the colliders of two compound bodies are only paired when their own bounds come close, not every collider of one with every collider of the other
local COLLIDER_BOUNDS_A = {}
local COLLIDER_BOUNDS_B = {}
local COLLIDER_PAIR_PAD = 0.02

local function fill_collider_bounds(list, count, out, pad)
	for i = 1, count do
		local bounds = out[i]

		if not bounds then
			bounds = AABB(0, 0, 0, 0, 0, 0)
			out[i] = bounds
		end

		list[i]:GetBroadphaseAABB(nil, nil, bounds)
		bounds.min_x = bounds.min_x - pad
		bounds.min_y = bounds.min_y - pad
		bounds.min_z = bounds.min_z - pad
		bounds.max_x = bounds.max_x + pad
		bounds.max_y = bounds.max_y + pad
		bounds.max_z = bounds.max_z + pad
	end
end

-- a pair with a manifold still close to the pose it was built at only has that solved again
local function solve_usable_manifold(solver, manifold)
	if not manifold or manifold.last_rebuild_step < 0 then return false end

	local recycled = manifold.last_rebuild_step < solver.CollideStamp
	local squared = recycled and RECYCLE_SQUARED or REUSE_SQUARED
	local rotation_dot = recycled and RECYCLE_ROTATION_DOT or STEP_REUSE_ROTATION_DOT

	if
		pair_solver_helpers.IsPoseInvalidated(manifold.solve_a, manifold.rebuild_pose_a, squared, rotation_dot) or
		pair_solver_helpers.IsPoseInvalidated(manifold.solve_b, manifold.rebuild_pose_b, squared, rotation_dot)
	then
		return false
	end

	manifold.last_seen_step = solver.StepStamp
	stats:Count("collider_pairs_reused")
	contact_resolution.EnqueueManifold(manifold.solve_a, manifold.solve_b, manifold)
	return true
end

local function get_solved_manifold(solver, collider_a, collider_b)
	local manifold = contact_resolution.GetPairManifold(solver.PersistentManifolds, collider_a, collider_b)
	return manifold and manifold.solve_a and manifold or nil
end

-- later substeps make no new collider pairs, so they only visit the ones that had a manifold after the collide substep
local function reuse_collider_pairs(solver, pair, dt)
	local contacts_a, contacts_b = pair.contacts_a, pair.contacts_b
	local handled = false

	for i = 1, pair.contact_count do
		local collider_a, collider_b = contacts_a[i], contacts_b[i]
		local manifold = get_solved_manifold(solver, collider_a, collider_b)

		if solve_usable_manifold(solver, manifold) then
			handled = true
		elseif manifold then
			stats:Count("collider_pairs_rebuilt")
			local result, found = pair_solver_helpers.TryInvokePairHandler(solver, collider_a, collider_b, pair.entry_a, pair.entry_b, dt)

			if found and result then handled = true end
		end
	end

	return handled
end

local function begin_contact_list(solver, pair)
	if not pair.contacts_a then
		pair.contacts_a = {}
		pair.contacts_b = {}
	end

	for i = pair.contact_count or 0, 1, -1 do
		pair.contacts_a[i] = nil
		pair.contacts_b[i] = nil
	end

	pair.contact_count = 0
	pair.contact_stamp = solver.CollideStamp
end

function pair_solver_helpers.DispatchColliderPairs(solver, pair, dt, mode)
	if mode ~= "collide" then
		if pair.contact_stamp ~= solver.CollideStamp then return false end

		return reuse_collider_pairs(solver, pair, dt)
	end

	local handled = false
	local list_a, count_a, list_b, count_b
	begin_contact_list(solver, pair)

	do
		local entry_a = pair.entry_a
		local entry_b = pair.entry_b
		local body_a = entry_a.body
		local body_b = entry_b.body

		if collider_index.IsIndexed(body_a) then
			list_a, count_a = collider_index.Query(
				body_a,
				build_dispatch_query_aabb(body_a, body_b, entry_b.bounds),
				DISPATCH_COLLIDERS_A
			)
		else
			list_a = body_a:GetColliders()
			count_a = #list_a
		end

		if collider_index.IsIndexed(body_b) then
			list_b, count_b = collider_index.Query(
				body_b,
				build_dispatch_query_aabb(body_b, body_a, entry_a.bounds),
				DISPATCH_COLLIDERS_B
			)
		else
			list_b = body_b:GetColliders()
			count_b = #list_b
		end

		if not body_a:ShouldCollide(body_b) then return false end
	end

	local filter = count_a * count_b > 1

	if filter then
		local body_a = pair.entry_a.body
		local body_b = pair.entry_b.body
		local va, vb = body_a.Velocity, body_b.Velocity
		local dx, dy, dz = va.x - vb.x, va.y - vb.y, va.z - vb.z
		local pad = math.max(
				(
						body_a:GetCollisionMargin() or
						0
					) + (
						body_a:GetCollisionProbeDistance() or
						0
					) + (
						body_b:GetCollisionMargin() or
						0
					) + (
						body_b:GetCollisionProbeDistance() or
						0
					),
				physics_constants.DEFAULT_COLLISION_MARGIN
			) + math.sqrt(dx * dx + dy * dy + dz * dz) * dt + COLLIDER_PAIR_PAD
		fill_collider_bounds(list_a, count_a, COLLIDER_BOUNDS_A, pad)
		fill_collider_bounds(list_b, count_b, COLLIDER_BOUNDS_B, 0)
	end

	for i = 1, count_a do
		for j = 1, count_b do
			local collider_a, collider_b = list_a[i], list_b[j]
			local manifold = get_solved_manifold(solver, collider_a, collider_b)

			if
				filter and
				not manifold and
				not AABB.IsBoxIntersecting(COLLIDER_BOUNDS_A[i], COLLIDER_BOUNDS_B[j])
			then
				stats:Count("collider_pairs_culled")

				goto continue
			end

			if solve_usable_manifold(solver, manifold) then
				handled = true
			else
				stats:Count("collider_pairs_rebuilt")
				local result, found = pair_solver_helpers.TryInvokePairHandler(solver, collider_a, collider_b, pair.entry_a, pair.entry_b, dt)

				if found and result then handled = true end

				manifold = get_solved_manifold(solver, collider_a, collider_b)
			end

			if manifold then
				local count = pair.contact_count + 1
				pair.contact_count = count
				pair.contacts_a[count] = collider_a
				pair.contacts_b[count] = collider_b
			end

			::continue::
		end
	end

	return handled
end

function pair_solver_helpers.GetStaticDynamicPair(body_a, body_b)
	if
		pair_solver_helpers.IsSolverImmovable(body_a) and
		pair_solver_helpers.HasSolverMass(body_b)
	then
		return body_a, body_b
	end

	if
		pair_solver_helpers.IsSolverImmovable(body_b) and
		pair_solver_helpers.HasSolverMass(body_a)
	then
		return body_b, body_a
	end

	return nil, nil
end

function pair_solver_helpers.GetCachedPairNormal(body_a, body_b)
	if not (body_a and body_b) then return nil end

	local physics = body_a:GetPhysics()
	local collision_pairs = physics.collision_pairs

	if not collision_pairs then return nil end

	local pair, swapped = collision_pairs:GetCachedPair(body_a, body_b)

	if not (pair and pair.normal) then return nil end

	local normal = swapped and pair.normal * -1 or pair.normal
	return normalize_candidate(normal)
end

function pair_solver_helpers.GetSafeCollisionNormal(delta, relative_velocity, fallback_delta, fallback_normal)
	local normal, distance = normalize_candidate(delta)

	if normal then return normal, distance end

	normal = normalize_candidate(fallback_delta)

	if normal then return normal, 0 end

	normal = normalize_candidate(fallback_normal)

	if normal then return normal, 0 end

	normal = normalize_candidate(relative_velocity)

	if normal then return normal, 0 end

	return nil, 0
end

local POINT_SWEEP_START = Vec3()
local POINT_SWEEP_END = Vec3()

function pair_solver_helpers.FindEarliestBodyPointSweepHit(
	body,
	previous_position,
	previous_rotation,
	current_position,
	current_rotation,
	local_points,
	evaluate_hit,
	best_hit,
	evaluate_context
)
	local_points = local_points or body:GetCollisionLocalPoints() or {}
	current_position = current_position or body:GetPosition()
	current_rotation = current_rotation or body:GetRotation()

	for _, local_point in ipairs(local_points) do
		local start_world = body:GeometryLocalToWorld(local_point, previous_position, previous_rotation, POINT_SWEEP_START)
		local end_world = body:GeometryLocalToWorld(local_point, current_position, current_rotation, POINT_SWEEP_END)
		local hit = evaluate_hit(evaluate_context, start_world, end_world, local_point)

		if hit and (not best_hit or hit.t < best_hit.t) then best_hit = hit end
	end

	return best_hit
end

function pair_solver_helpers.GetBodySweepMotion(body)
	local out = body._SweepMotion

	if not out then
		out = {}
		body._SweepMotion = out
	end

	out.previous_position = body:GetPreviousPosition()
	out.previous_rotation = body:GetPreviousRotation()
	out.current_position = body:GetPosition()
	out.current_rotation = body:GetRotation()
	out.movement = Vec3.SetSub(out.movement or Vec3(), out.current_position, out.previous_position)
	return out
end

function pair_solver_helpers.GetBodyMotionScale(body)
	local linear = (body:GetPosition() - body:GetPreviousPosition()):GetLength()
	local dot = math.min(1, math.max(-1, math.abs(body:GetPreviousRotation():Dot(body:GetRotation()))))
	local angular = math.acos(dot) * 2
	local bounds = body:GetBroadphaseAABB(nil, nil, MOTION_SCALE_AABB)
	local extent = Vec3(
			bounds.max_x - bounds.min_x,
			bounds.max_y - bounds.min_y,
			bounds.max_z - bounds.min_z
		):GetLength() * 0.5
	return linear + extent * angular
end

function pair_solver_helpers.GetTemporalTOISampleSteps(body_a, body_b, distance_scale, min_steps, max_steps)
	distance_scale = distance_scale or 0.25
	min_steps = min_steps or TEMPORAL_TOI_MIN_SAMPLE_STEPS
	max_steps = max_steps or TEMPORAL_TOI_MAX_SAMPLE_STEPS
	local motion_scale = math.max(pair_solver_helpers.GetBodyMotionScale(body_a), pair_solver_helpers.GetBodyMotionScale(body_b))
	return math.max(min_steps, math.min(max_steps, math.ceil(motion_scale / distance_scale) * 2))
end

function pair_solver_helpers.FindSampledTemporalHit(evaluate, sample_steps, refine_steps, evaluate_context)
	local hit_t, result = toi.FindSampledHit(
		evaluate,
		evaluate_context,
		1,
		sample_steps,
		refine_steps or TEMPORAL_TOI_REFINE_STEPS
	)

	if not result or hit_t == 0 then return nil end

	result.t = hit_t
	return result
end

function pair_solver_helpers.GetCCDSampleSteps(path_length, distance_scale)
	distance_scale = math.max(distance_scale or 0.25, 0.05)
	return math.max(
		CCD_MIN_SAMPLE_STEPS,
		math.min(CCD_MAX_SAMPLE_STEPS, math.ceil(path_length / distance_scale) * 2)
	)
end

local function call_evaluate(evaluate, evaluate_context, t)
	if evaluate_context ~= nil then return evaluate(evaluate_context, t) end

	return evaluate(t)
end

function pair_solver_helpers.RefineDistanceSweepHit(evaluate, hit_distance, low, high, evaluate_context)
	local best_t = high
	local best_result = call_evaluate(evaluate, evaluate_context, high)

	for _ = 1, CCD_REFINE_STEPS do
		local mid = (low + high) * 0.5
		local result = call_evaluate(evaluate, evaluate_context, mid)

		if result.distance <= hit_distance then
			best_t = mid
			best_result = result
			high = mid
		else
			low = mid
		end
	end

	best_result.t = best_t
	return best_result
end

function pair_solver_helpers.FindDistanceTimeOfImpact(evaluate, hit_distance, relative_velocity, path_length, evaluate_context)
	local start_result = call_evaluate(evaluate, evaluate_context, 0)

	if start_result.distance <= hit_distance then return nil end

	local sample_steps = pair_solver_helpers.GetCCDSampleSteps(path_length, hit_distance)
	local t = 0
	local current = start_result

	for _ = 1, sample_steps do
		local normal = pair_solver_helpers.GetSafeCollisionNormal(current.delta, relative_velocity)
		local approach_speed = math.max(0, -(relative_velocity or Vec3(0, 0, 0)):Dot(normal))
		local next_t

		if approach_speed > EPSILON then
			next_t = math.min(
				1,
				t + math.max((current.distance - hit_distance) / approach_speed, 1 / sample_steps)
			)
		else
			next_t = math.min(1, t + (1 / sample_steps))
		end

		if next_t <= t + EPSILON then break end

		local next_result = call_evaluate(evaluate, evaluate_context, next_t)

		if next_result.distance <= hit_distance then
			return pair_solver_helpers.RefineDistanceSweepHit(evaluate, hit_distance, t, next_t, evaluate_context)
		end

		local midpoint_t = (t + next_t) * 0.5
		local midpoint_result = call_evaluate(evaluate, evaluate_context, midpoint_t)

		if midpoint_result.distance <= hit_distance then
			return pair_solver_helpers.RefineDistanceSweepHit(evaluate, hit_distance, t, midpoint_t, evaluate_context)
		end

		t = next_t
		current = next_result

		if t >= 1 - EPSILON then break end
	end

	local previous_t = 0

	for i = 1, sample_steps do
		local sample_t = i / sample_steps
		local result = call_evaluate(evaluate, evaluate_context, sample_t)

		if result.distance <= hit_distance then
			return pair_solver_helpers.RefineDistanceSweepHit(evaluate, hit_distance, previous_t, sample_t, evaluate_context)
		end

		previous_t = sample_t
	end

	return nil
end

function pair_solver_helpers.FindSampledDistanceThresholdHit(evaluate, hit_distance, sample_steps, evaluate_context)
	sample_steps = sample_steps or 12
	local previous_t = 0

	for i = 1, sample_steps do
		local sample_t = i / sample_steps
		local result = call_evaluate(evaluate, evaluate_context, sample_t)

		if result.distance <= hit_distance then
			return pair_solver_helpers.RefineDistanceSweepHit(evaluate, hit_distance, previous_t, sample_t, evaluate_context)
		end

		previous_t = sample_t
	end

	return nil
end

function pair_solver_helpers.FindDistanceSweepHit(
	evaluate,
	hit_distance,
	relative_velocity,
	path_length,
	sample_steps,
	evaluate_context
)
	local hit = pair_solver_helpers.FindDistanceTimeOfImpact(evaluate, hit_distance, relative_velocity, path_length, evaluate_context)

	if hit then return hit end

	return pair_solver_helpers.FindSampledDistanceThresholdHit(evaluate, hit_distance, sample_steps, evaluate_context)
end

do
	local MAX_ADVANCEMENTS = 32
	-- how far inside the hit distance an advancement aims, so touching it is not a matter of rounding
	local AIM_FRACTION = 0.98
	local START_CONTACT_T = 1 / 12

	-- a convex shape that only translates: the plane across the closest points bounds the distance over the whole remaining path, so a miss is certain as soon as moving towards that plane cannot close the gap in time and nothing has to be sampled; the evaluated delta points from the moving shape to the other one
	function pair_solver_helpers.FindTranslationSweepHit(evaluate, hit_distance, relative_movement, evaluate_context)
		local current = call_evaluate(evaluate, evaluate_context, 0)

		if current.distance <= hit_distance then
			-- a shape that starts in contact only hits when it does not leave
			if call_evaluate(evaluate, evaluate_context, START_CONTACT_T).distance > hit_distance then
				return nil
			end

			current = call_evaluate(evaluate, evaluate_context, 0)
			current.t = 0
			return current
		end

		local t = 0

		for _ = 1, MAX_ADVANCEMENTS do
			local gap = current.gap

			-- the distance search ended without a plane that separates the shapes, there is no bound to advance by
			if gap <= hit_distance then break end

			local approach = relative_movement:Dot(current.delta) / current.distance

			if approach <= EPSILON or t + (gap - hit_distance) / approach > 1 then
				return nil
			end

			t = math.min(1, t + (gap - hit_distance * AIM_FRACTION) / approach)
			current = call_evaluate(evaluate, evaluate_context, t)

			if current.distance <= hit_distance then
				current.t = t
				return current
			end

			if t >= 1 and current.gap > hit_distance then return nil end
		end

		return pair_solver_helpers.FindDistanceSweepHit(evaluate, hit_distance, relative_movement, relative_movement:GetLength(), nil, evaluate_context)
	end
end

function pair_solver_helpers.SweepPointAgainstBox(box_body, start_world, end_world, extra_radius)
	local movement_world = end_world - start_world

	if movement_world:GetLength() <= EPSILON then return nil end

	local start_local = box_body:WorldToLocal(start_world)
	local end_local = box_body:WorldToLocal(end_world)
	local movement_local = end_local - start_local
	local extents = box_body:GetPhysicsShape():GetExtents()
	extra_radius = math.max(extra_radius or 0, 0)
	local t_enter = 0
	local t_exit = 1
	local hit_normal_local = nil

	for _, axis in ipairs(axis_data) do
		local name = axis[1]
		local s = start_local[name]
		local d = movement_local[name]
		local min_value = -extents[name] - extra_radius
		local max_value = extents[name] + extra_radius

		if math.abs(d) <= EPSILON then
			if s < min_value or s > max_value then return nil end
		else
			local enter_t
			local exit_t
			local enter_normal

			if d > 0 then
				enter_t = (min_value - s) / d
				exit_t = (max_value - s) / d
				enter_normal = axis[2]
			else
				enter_t = (max_value - s) / d
				exit_t = (min_value - s) / d
				enter_normal = axis[3]
			end

			if enter_t > t_enter then
				t_enter = enter_t
				hit_normal_local = enter_normal
			end

			if exit_t < t_exit then t_exit = exit_t end

			if t_enter > t_exit then return nil end
		end
	end

	if not hit_normal_local or t_enter < 0 or t_enter > 1 then return nil end

	return {
		t = t_enter,
		normal_local = hit_normal_local,
		normal = box_body:GetRotation():VecMul(hit_normal_local):GetNormalized(),
	}
end

do
	local function get_best_candidate(local_point, movement_local, extents)
		local candidates = {
			{
				name = "x",
				axis = Vec3(1, 0, 0),
				center = local_point.x,
				movement = movement_local and movement_local.x or 0,
				overlap = extents.x - math.abs(local_point.x),
			},
			{
				name = "y",
				axis = Vec3(0, 1, 0),
				center = local_point.y,
				movement = movement_local and movement_local.y or 0,
				overlap = extents.y - math.abs(local_point.y),
			},
			{
				name = "z",
				axis = Vec3(0, 0, 1),
				center = local_point.z,
				movement = movement_local and movement_local.z or 0,
				overlap = extents.z - math.abs(local_point.z),
			},
		}
		local best

		for _, candidate in ipairs(candidates) do
			local sign = math.sign(candidate.center)

			if sign == 0 then
				if math.abs(candidate.movement) > EPSILON then
					sign = math.sign(-candidate.movement)
				else
					sign = 1
				end
			end

			candidate.axis = candidate.axis * sign
			candidate.motion_weight = math.abs(candidate.movement)

			if
				not best or
				candidate.overlap < best.overlap - EPSILON or
				(
					math.abs(candidate.overlap - best.overlap) <= EPSILON and
					candidate.motion_weight > best.motion_weight + EPSILON
				)
			then
				best = candidate
			end
		end

		local closest_local

		if best.name == "x" then
			closest_local = Vec3(best.axis.x * extents.x, local_point.y, local_point.z)
		elseif best.name == "y" then
			closest_local = Vec3(local_point.x, best.axis.y * extents.y, local_point.z)
		else
			closest_local = Vec3(local_point.x, local_point.y, best.axis.z * extents.z)
		end

		return closest_local, best.axis, best.overlap
	end

	function pair_solver_helpers.GetBoxContactForPoint(box_body, point, radius, movement_local)
		local local_point = box_body:WorldToLocal(point)
		local extents = box_body:GetPhysicsShape():GetExtents()
		local closest_world = box_body:LocalToWorld(
			Vec3(
				math.clamp(local_point.x, -extents.x, extents.x),
				math.clamp(local_point.y, -extents.y, extents.y),
				math.clamp(local_point.z, -extents.z, extents.z)
			)
		)
		local delta = point - closest_world
		local distance = delta:GetLength()

		if distance > EPSILON then
			local normal = delta / distance
			local overlap = radius - distance

			if overlap <= 0 then return nil end

			return {
				normal = normal,
				overlap = overlap,
				point_a = closest_world,
				point_b = point - normal * radius,
			}
		elseif
			math.abs(local_point.x) <= extents.x and
			math.abs(local_point.y) <= extents.y and
			math.abs(local_point.z) <= extents.z
		then
			local closest_local, best_axis, best_overlap = get_best_candidate(local_point, movement_local, extents)
			local overlap = radius + best_overlap

			if overlap <= 0 then return nil end

			local normal = box_body:GetRotation():VecMul(best_axis):GetNormalized()
			return {
				normal = normal,
				overlap = overlap,
				point_a = box_body:LocalToWorld(closest_local),
				point_b = point - normal * radius,
			}
		end

		return nil
	end
end

local function point_sweep_set_proxy_vertices(scratch, t)
	local point = scratch.start_world + scratch.movement_world * t
	local proxy_radius = scratch.proxy_radius
	scratch.point_vertices[1] = point + Vec3(proxy_radius, proxy_radius, proxy_radius)
	scratch.point_vertices[2] = point + Vec3(-proxy_radius, -proxy_radius, proxy_radius)
	scratch.point_vertices[3] = point + Vec3(-proxy_radius, proxy_radius, -proxy_radius)
	scratch.point_vertices[4] = point + Vec3(proxy_radius, -proxy_radius, -proxy_radius)
end

local function point_sweep_is_intersecting(scratch, t)
	point_sweep_set_proxy_vertices(scratch, t)
	local point = scratch.start_world + scratch.movement_world * t
	local result = gjk_epa.Intersect(
		scratch.point_vertices,
		scratch.world_vertices,
		scratch.last_normal or (scratch.position - point),
		scratch.intersect_simplex
	)

	if result and result.intersect then return true end

	local distance = gjk_epa.Distance(
		scratch.point_vertices,
		scratch.world_vertices,
		scratch.last_normal or (scratch.position - point),
		scratch.distance_simplex
	)

	if distance and (distance.intersect or (distance.distance or math.huge) <= EPSILON) then
		return true
	end

	return nil
end

local POINT_SWEEP_EXACT_RADIUS = 0.0005

function pair_solver_helpers.ClipSegmentAgainstPolyhedron(polyhedron, start_world, movement_world, position, rotation, inflate, max_t)
	local sx, sy, sz, dx, dy, dz

	do
		local qx, qy, qz, qw = -rotation.x, -rotation.y, -rotation.z, rotation.w
		local px, py, pz = start_world.x - position.x, start_world.y - position.y, start_world.z - position.z
		local tx = 2 * (qy * pz - qz * py)
		local ty = 2 * (qz * px - qx * pz)
		local tz = 2 * (qx * py - qy * px)
		sx, sy, sz = px + qw * tx + (qy * tz - qz * ty),
		py + qw * ty + (qz * tx - qx * tz),
		pz + qw * tz + (qx * ty - qy * tx)
		px, py, pz = movement_world.x, movement_world.y, movement_world.z
		tx = 2 * (qy * pz - qz * py)
		ty = 2 * (qz * px - qx * pz)
		tz = 2 * (qx * py - qy * px)
		dx, dy, dz = px + qw * tx + (qy * tz - qz * ty),
		py + qw * ty + (qz * tx - qx * tz),
		pz + qw * tz + (qx * ty - qy * tx)
	end

	local vertices = polyhedron.vertices
	local faces = polyhedron.faces
	local t_enter, t_exit = -math.huge, math.huge
	local enter_face
	local deepest_face, deepest_distance = nil, -math.huge

	for i = 1, #faces do
		local face = faces[i]
		local normal = face.normal
		local offset = face.plane_offset

		if not offset then
			local origin = vertices[face.indices[1]]
			offset = normal.x * origin.x + normal.y * origin.y + normal.z * origin.z
			face.plane_offset = offset
		end

		local distance = normal.x * sx + normal.y * sy + normal.z * sz - offset - inflate
		local speed = normal.x * dx + normal.y * dy + normal.z * dz

		if distance > deepest_distance then
			deepest_distance = distance
			deepest_face = face
		end

		if speed > -1e-12 and speed < 1e-12 then
			if distance > 0 then return nil end
		else
			local t = -distance / speed

			if speed < 0 then
				if t > t_enter then
					t_enter = t
					enter_face = face
				end
			elseif t < t_exit then
				t_exit = t
			end

			if t_enter > t_exit or t_enter > max_t or t_exit < 0 then return nil end
		end
	end

	if t_enter < 0 then
		if deepest_distance > 0 then return nil end

		return 0, deepest_face
	end

	return t_enter, enter_face
end

local function sweep_point_against_polyhedron_exact(polyhedron, start_world, movement_world, position, rotation)
	local hit_t, hit_face = pair_solver_helpers.ClipSegmentAgainstPolyhedron(
		polyhedron,
		start_world,
		movement_world,
		position,
		rotation,
		POINT_SWEEP_EXACT_RADIUS,
		1
	)

	if not hit_face then return nil end

	local normal = rotation:VecMul(hit_face.normal):GetNormalized()
	local point = start_world + movement_world * hit_t
	return {
		t = hit_t,
		normal = normal,
		point = point,
		position = point - normal * POINT_SWEEP_EXACT_RADIUS,
	}
end

function pair_solver_helpers.SweepPointAgainstPolyhedron(static_body, polyhedron, start_world, end_world, extra_radius, position, rotation)
	local movement_world = end_world - start_world

	if movement_world:GetLength() <= EPSILON then return nil end

	position = position or static_body:GetPosition()
	rotation = rotation or static_body:GetRotation()

	if not extra_radius or extra_radius <= 0 then
		return sweep_point_against_polyhedron_exact(polyhedron, start_world, movement_world, position, rotation)
	end

	extra_radius = math.max(extra_radius or 0, 0)
	local scratch = static_body._PhysicsPointSweepGJK or {
		point_vertices = {},
	}
	static_body._PhysicsPointSweepGJK = scratch
	scratch.proxy_radius = math.max(extra_radius, 0.0005)
	scratch.start_world = start_world
	scratch.movement_world = movement_world
	scratch.position = position
	scratch.world_vertices = polyhedron_cache.FillPolyhedronWorldVertices(polyhedron, position, rotation, static_body._PhysicsPointSweepPolyVertices)
	static_body._PhysicsPointSweepPolyVertices = scratch.world_vertices
	local sample_steps = math.max(
		32,
		pair_solver_helpers.GetCCDSampleSteps(movement_world:GetLength(), math.max(scratch.proxy_radius, 0.0625)) * 2
	)
	local hit_t = nil
	local previous_t = 0

	for i = 1, sample_steps do
		local sample_t = i / sample_steps

		if point_sweep_is_intersecting(scratch, sample_t) then
			hit_t = toi.RefineHit(point_sweep_is_intersecting, scratch, previous_t, sample_t, 12)

			break
		end

		previous_t = sample_t
	end

	if not hit_t then return nil end

	point_sweep_set_proxy_vertices(scratch, hit_t)
	local hit = gjk_epa.Penetration(
		scratch.point_vertices,
		scratch.world_vertices,
		scratch.last_normal or (position - (start_world + movement_world * hit_t)),
		scratch.penetr_simplex
	)

	if not (hit and hit.intersect) then return nil end

	local normal = hit.normal and hit.normal * -1 or nil

	if not normal then
		normal = pair_solver_helpers.GetSafeCollisionNormal(
			hit.point_a and hit.point_b and (hit.point_a - hit.point_b) or nil,
			movement_world,
			scratch.last_normal
		)
	end

	if not normal then return nil end

	scratch.last_normal = normal
	return {
		t = hit_t,
		normal = normal,
		point = hit.point_a,
		position = hit.point_b,
	}
end

function pair_solver_helpers.ResolveSweptHit(
	static_body,
	dynamic_body,
	start_world,
	movement_world,
	hit,
	dt,
	allow_remaining_motion
)
	local hit_fraction = math.max(0, math.min(1, hit.t))
	local normal = hit.normal
	local physics = static_body:GetPhysics()
	dynamic_body:MovePosition(start_world + movement_world * math.max(0, hit_fraction - EPSILON))
	local speed = contact_resolution.ApplyPairImpulse(static_body, dynamic_body, normal, dt)
	contact_resolution.MarkPairGrounding(static_body, dynamic_body, normal)
	physics.collision_pairs:RecordCollisionPair(static_body, dynamic_body, normal, 0, speed)

	if allow_remaining_motion then
		local remaining_fraction = 1 - hit_fraction

		if remaining_fraction > EPSILON then
			local post_velocity = dynamic_body:GetVelocity()
			dynamic_body:MovePosition(dynamic_body.Position + post_velocity * (dt * remaining_fraction))
			dynamic_body:MovePreviousPosition(dynamic_body.Position - post_velocity * dt)
		end
	end

	dynamic_body:SyncSolverVelocity()
	return true, hit_fraction, normal
end

function pair_solver_helpers.ResolveRelativeSweptPairHit(
	body_a,
	body_b,
	start_a,
	move_a,
	start_b,
	move_b,
	hit,
	dt,
	allow_remaining_motion,
	point_a,
	point_b
)
	local hit_fraction = math.max(0, math.min(1, hit.t))
	local safe_fraction = math.max(0, hit_fraction - EPSILON)
	local normal = hit.normal
	local physics = body_a:GetPhysics()
	body_a:MovePosition(start_a + move_a * safe_fraction)
	body_b:MovePosition(start_b + move_b * safe_fraction)
	local speed = contact_resolution.ApplyPairImpulse(body_a, body_b, normal, dt, point_a, point_b)
	contact_resolution.MarkPairGrounding(body_a, body_b, normal)
	physics.collision_pairs:RecordCollisionPair(body_a, body_b, normal, 0, speed)

	if allow_remaining_motion then
		local remaining_fraction = 1 - hit_fraction

		if remaining_fraction > EPSILON then
			local velocity_a = body_a:GetVelocity()
			local velocity_b = body_b:GetVelocity()
			body_a:MovePosition(body_a.Position + velocity_a * (dt * remaining_fraction))
			body_a:MovePreviousPosition(body_a.Position - velocity_a * dt)
			body_b:MovePosition(body_b.Position + velocity_b * (dt * remaining_fraction))
			body_b:MovePreviousPosition(body_b.Position - velocity_b * dt)
		end
	end

	body_a:SyncSolverVelocity()
	body_b:SyncSolverVelocity()
	return true, hit_fraction, normal
end

return pair_solver_helpers
