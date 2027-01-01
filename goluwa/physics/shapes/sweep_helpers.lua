local physics_constants = import("goluwa/physics/constants.lua")
local capsule_geometry = import("goluwa/physics/capsule_geometry.lua")
local convex_manifold = import("goluwa/physics/convex_manifold.lua")
local gjk_epa = import("goluwa/physics/gjk_epa.lua")
local pair_solver_helpers = import("goluwa/physics/pair_solver_helpers.lua")
local polyhedron_cache = import("goluwa/physics/polyhedron/cache.lua")
local segment_geometry = import("goluwa/physics/segment_geometry.lua")
local toi = import("goluwa/physics/toi.lua")
local triangle_geometry = import("goluwa/physics/triangle_geometry.lua")
local Quat = import("goluwa/structs/quat.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local helpers = {}
local EPSILON = physics_constants.EPSILON
local POLYHEDRON_SWEEP_MIN_SAMPLE_STEPS = 4
local POLYHEDRON_SWEEP_MAX_SAMPLE_STEPS = 18
local CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT = {
	radius = 0,
	max_fraction = 0,
	target_state = nil,
	target_collider = nil,
	target_polyhedron = nil,
	start_sample = nil,
	end_sample = nil,
}
local MOVING_TARGET_POINT_SAMPLE_CONTEXT = {
	start_world = nil,
	movement = nil,
	target_state = nil,
	max_fraction = 0,
	evaluate_contact = nil,
	evaluate_contact_context = nil,
	relative_movement = nil,
}

function helpers.GetSweepAlpha(t, max_fraction)
	if not max_fraction or math.abs(max_fraction) <= EPSILON then return 0 end

	return math.clamp(t / max_fraction, 0, 1)
end

local function interpolate_rotation(previous_rotation, current_rotation, t, max_fraction)
	previous_rotation = previous_rotation or current_rotation
	current_rotation = current_rotation or previous_rotation

	if not previous_rotation then return current_rotation end

	return previous_rotation:Interpolate(current_rotation, helpers.GetSweepAlpha(t, max_fraction))
end

local function interpolate_position(previous_position, movement, t)
	return previous_position + movement * t
end

function helpers.GetTargetPose(state, t, max_fraction)
	return interpolate_position(state.previous_position, state.movement, t),
	interpolate_rotation(state.previous_rotation, state.current_rotation, t, max_fraction)
end

function helpers.EnsureNormalFacesMotion(normal, movement)
	if not normal then return nil end

	if movement and normal:Dot(movement) > 0 then return normal * -1 end

	return normal
end

function helpers.NewTargetMotionState()
	return {
		previous_position = nil,
		previous_rotation = nil,
		current_position = nil,
		current_rotation = nil,
		movement = Vec3(),
	}
end

function helpers.FillTargetMotionState(target, out)
	local previous_position = target:GetPreviousPosition()
	local current_position = target:GetPosition()
	out.previous_position = previous_position
	out.previous_rotation = target:GetPreviousRotation()
	out.current_position = current_position
	out.current_rotation = target:GetRotation()
	local movement = out.movement
	movement.x = current_position.x - previous_position.x
	movement.y = current_position.y - previous_position.y
	movement.z = current_position.z - previous_position.z
	return out
end

function helpers.GetSupportPoint(vertices, direction)
	if not (vertices and vertices[1] and direction) then return nil end

	local best_point = vertices[1]
	local best_dot = best_point:Dot(direction)

	for i = 2, #vertices do
		local point = vertices[i]
		local dot = point:Dot(direction)

		if dot > best_dot then
			best_dot = dot
			best_point = point
		end
	end

	return best_point
end

function helpers.GetAverageContactPositions(contacts)
	if not (contacts and contacts[1]) then return nil, nil end

	local point = Vec3(0, 0, 0)
	local position = Vec3(0, 0, 0)
	local count = 0

	for _, pair in ipairs(contacts) do
		if pair.point_a and pair.point_b then
			point = point + pair.point_a
			position = position + pair.point_b
			count = count + 1
		end
	end

	if count == 0 then return nil, nil end

	return point / count, position / count
end

function helpers.GetPolyhedronPairContactPositions(result, scratch)
	if not result then return nil, nil end

	local point, position = helpers.GetAverageContactPositions(result.contacts)

	if point and position then return point, position end

	local normal = result.normal
	local vertices_a = scratch and scratch.vertices_a or nil
	local vertices_b = scratch and scratch.vertices_b or nil
	point = point or helpers.GetSupportPoint(vertices_a, normal * -1)
	position = position or helpers.GetSupportPoint(vertices_b, normal)
	return point, position
end

local function get_polyhedron_extent(polyhedron)
	if not (polyhedron and polyhedron.vertices and polyhedron.vertices[1]) then
		return 1
	end

	local min_x, min_y, min_z = math.huge, math.huge, math.huge
	local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge

	for _, point in ipairs(polyhedron.vertices) do
		min_x = math.min(min_x, point.x)
		min_y = math.min(min_y, point.y)
		min_z = math.min(min_z, point.z)
		max_x = math.max(max_x, point.x)
		max_y = math.max(max_y, point.y)
		max_z = math.max(max_z, point.z)
	end

	return Vec3(max_x - min_x, max_y - min_y, max_z - min_z):GetLength()
end

function helpers.GetPolyhedronSweepSampleSteps(polyhedron, movement_length, max_fraction, min_steps, max_steps)
	min_steps = min_steps or POLYHEDRON_SWEEP_MIN_SAMPLE_STEPS
	max_steps = max_steps or POLYHEDRON_SWEEP_MAX_SAMPLE_STEPS
	local extent = math.max(get_polyhedron_extent(polyhedron), 0.25)
	local scaled_length = math.max(0, movement_length * math.max(0, max_fraction or 1))
	return math.max(min_steps, math.min(max_steps, math.ceil(scaled_length / (extent * 0.35))))
end

local function body_state_has_significant_rotation(state)
	if not (state and state.previous_rotation and state.current_rotation) then
		return false
	end

	return math.abs(state.previous_rotation:Dot(state.current_rotation)) < 0.9995
end

local function is_body_state_rotating(state)
	return math.abs(state.previous_rotation:Dot(state.current_rotation)) < 0.999999
end

local function evaluate_polyhedron_pair_contact(poly_a, position_a, rotation_a, poly_b, position_b, rotation_b, scratch)
	scratch = scratch or {}
	local vertices_a = polyhedron_cache.FillPolyhedronWorldVertices(poly_a, position_a, rotation_a, scratch.vertices_a)
	local vertices_b = polyhedron_cache.FillPolyhedronWorldVertices(poly_b, position_b, rotation_b, scratch.vertices_b)
	scratch.vertices_a = vertices_a
	scratch.vertices_b = vertices_b
	local penetration = gjk_epa.Penetration(
		vertices_a,
		vertices_b,
		scratch.last_normal or (position_b - position_a),
		scratch.simplex
	)
	scratch.simplex = penetration and penetration.gjk and penetration.gjk.simplex or scratch.simplex

	if
		not (
			penetration and
			penetration.intersect and
			penetration.normal and
			penetration.depth and
			penetration.depth > 0
		)
	then
		return nil
	end

	scratch.last_normal = penetration.normal
	return {
		normal = penetration.normal,
		overlap = penetration.depth,
		contacts = convex_manifold.BuildAndMergeSupportPairContacts(
			nil,
			vertices_a,
			vertices_b,
			penetration.normal,
			{
				merge_distance = 0.1,
				max_contacts = 4,
			}
		),
	}
end

local function evaluate_polyhedron_pair_distance(poly_a, position_a, rotation_a, poly_b, position_b, rotation_b, scratch)
	scratch = scratch or {}
	local vertices_a = polyhedron_cache.FillPolyhedronWorldVertices(poly_a, position_a, rotation_a, scratch.vertices_a)
	local vertices_b = polyhedron_cache.FillPolyhedronWorldVertices(poly_b, position_b, rotation_b, scratch.vertices_b)
	scratch.vertices_a = vertices_a
	scratch.vertices_b = vertices_b
	local result = gjk_epa.Distance(
		vertices_a,
		vertices_b,
		scratch.last_normal or (position_b - position_a),
		scratch.distance_simplex
	)
	scratch.distance_simplex = result and result.simplex or scratch.distance_simplex

	if result and result.normal then
		scratch.last_normal = result.normal
	elseif result and result.delta and result.delta:GetLength() > EPSILON then
		scratch.last_normal = result.delta:GetNormalized()
	end

	return result
end

function helpers.GetPointSweepSampleSteps(movement_length, radius, max_fraction)
	local travel = math.max(0, movement_length * math.max(max_fraction or 0, 0))
	return math.max(8, math.min(40, math.ceil(travel / math.max(radius, 0.125)) * 2))
end

helpers.FindFirstSampledHit = toi.FindSampledHit

local function sweep_point_against_rotating_target(start_world, movement, max_fraction, steps, evaluate_contact, context)
	local t, hit = toi.FindSampledHit(evaluate_contact, context, max_fraction, math.max(6, steps or 12))

	if not hit then return nil end

	hit.t = t
	return hit
end

local function evaluate_moving_target_point_contact(context, t)
	if t == nil then
		t = context
		context = MOVING_TARGET_POINT_SAMPLE_CONTEXT
	end

	local point = context.start_world + context.movement * t
	local position, rotation = helpers.GetTargetPose(context.target_state, t, context.max_fraction)
	return context.evaluate_contact(
		context.evaluate_contact_context,
		point,
		position,
		rotation,
		context.relative_movement
	)
end

function helpers.SweepSampledPointAgainstMovingTarget(
	start_world,
	movement,
	radius,
	target_state,
	max_fraction,
	steps,
	evaluate_contact,
	evaluate_contact_context
)
	local relative_movement = movement - target_state.movement
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.start_world = start_world
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.movement = movement
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.target_state = target_state
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.max_fraction = max_fraction
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.evaluate_contact = evaluate_contact
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.evaluate_contact_context = evaluate_contact_context
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.relative_movement = relative_movement
	local hit = sweep_point_against_rotating_target(
		start_world,
		movement,
		max_fraction,
		steps,
		evaluate_moving_target_point_contact,
		MOVING_TARGET_POINT_SAMPLE_CONTEXT
	)
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.start_world = nil
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.movement = nil
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.target_state = nil
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.max_fraction = 0
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.evaluate_contact = nil
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.evaluate_contact_context = nil
	MOVING_TARGET_POINT_SAMPLE_CONTEXT.relative_movement = nil
	return hit
end

local POLYHEDRON_TARGET_SWEEP_CONTEXT = {}

local function evaluate_target_polyhedron_distance(context, alpha)
	local t = alpha * math.max(0, context.max_fraction or 1)
	local target_position_t, target_rotation_t = helpers.GetTargetPose(context.target_state, t, context.max_fraction)
	return evaluate_polyhedron_pair_distance(
		context.query_polyhedron,
		context.start_position + context.movement * t,
		context.rotation,
		context.target_polyhedron,
		target_position_t,
		target_rotation_t,
		context.scratch
	)
end

local function evaluate_target_polyhedron_contact(context, t)
	local target_position_t, target_rotation_t = helpers.GetTargetPose(context.target_state, t, context.max_fraction)
	return evaluate_polyhedron_pair_contact(
		context.query_polyhedron,
		context.start_position + context.movement * t,
		context.rotation,
		context.target_polyhedron,
		target_position_t,
		target_rotation_t,
		context.scratch
	)
end

function helpers.SweepPolyhedronAgainstTargetPolyhedron(
	query_collider,
	query_polyhedron,
	start_position,
	rotation,
	movement,
	target_collider,
	target_polyhedron,
	target_state,
	max_fraction
)
	local scratch = query_collider.polyhedron_body_sweep_scratch or {}
	query_collider.polyhedron_body_sweep_scratch = scratch
	local sampled_hit_t = nil
	local sampled_hit_result = nil
	local relative_movement = (movement - target_state.movement) * math.max(0, max_fraction or 1)
	local hit_distance = math.max(
		query_collider.GetCollisionMargin and query_collider:GetCollisionMargin() or 0,
		target_collider.GetCollisionMargin and target_collider:GetCollisionMargin() or 0,
		physics_constants.DEFAULT_COLLISION_MARGIN or 0
	)
	local context = POLYHEDRON_TARGET_SWEEP_CONTEXT
	context.query_polyhedron = query_polyhedron
	context.start_position = start_position
	context.rotation = rotation
	context.movement = movement
	context.target_polyhedron = target_polyhedron
	context.target_state = target_state
	context.max_fraction = max_fraction
	context.scratch = scratch
	local hit_result

	if is_body_state_rotating(target_state) then
		hit_result = pair_solver_helpers.FindDistanceSweepHit(
			evaluate_target_polyhedron_distance,
			hit_distance,
			relative_movement,
			relative_movement:GetLength(),
			nil,
			context
		)
	else
		hit_result = pair_solver_helpers.FindTranslationSweepHit(evaluate_target_polyhedron_distance, hit_distance, relative_movement, context)
	end

	if body_state_has_significant_rotation(target_state) then
		sampled_hit_t, sampled_hit_result = toi.FindSampledHit(
			evaluate_target_polyhedron_contact,
			context,
			max_fraction,
			helpers.GetPolyhedronSweepSampleSteps(query_polyhedron, movement:GetLength(), max_fraction)
		)
	end

	local distance_hit_t = hit_result and ((hit_result.t or 0) * math.max(0, max_fraction or 1)) or nil

	if sampled_hit_result and (not hit_result or sampled_hit_t <= distance_hit_t) then
		hit_result = sampled_hit_result
		hit_result.t = sampled_hit_t
	end

	if not hit_result then return nil end

	local hit_t = hit_result.t or distance_hit_t or 0
	local target_position_t, target_rotation_t = helpers.GetTargetPose(target_state, hit_t, max_fraction)
	local contact_result = evaluate_polyhedron_pair_contact(
			query_polyhedron,
			start_position + movement * hit_t,
			rotation,
			target_polyhedron,
			target_position_t,
			target_rotation_t,
			scratch
		) or
		hit_result
	local point = hit_result.point_a
	local position = hit_result.point_b

	if not (point and position) then
		point, position = helpers.GetPolyhedronPairContactPositions(contact_result, scratch)
	end

	local normal = pair_solver_helpers.GetSafeCollisionNormal(
		point and position and (point - position) or nil,
		relative_movement,
		hit_result.delta,
		contact_result.normal or scratch.last_normal
	)
	normal = helpers.EnsureNormalFacesMotion(normal and normal * -1 or nil, movement)

	if
		body_state_has_significant_rotation(target_state) and
		movement:GetLength() > EPSILON
	then
		local opposing = (movement * -1):GetNormalized()

		if not normal or normal:Dot(opposing) < 0.7 then normal = opposing end
	end

	return point and
		position and
		{
			t = hit_t,
			point = point,
			position = position,
			normal = normal,
		} or
		nil
end

local function collect_capsule_segment_samples(collider, position, rotation, out)
	local a, b, radius = capsule_geometry.GetSegmentWorld(collider, position, rotation)
	local count = math.max(3, math.min(9, math.ceil((b - a):GetLength() / math.max(radius, 0.25)) + 1))
	out = out or {}

	for i = 0, count - 1 do
		local t = count == 1 and 0 or i / (count - 1)
		local sample = out[i + 1] or Vec3()
		out[i + 1] = sample
		sample:Set(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t)
	end

	for i = count + 1, #out do
		out[i] = nil
	end

	return out, radius
end

function helpers.GetCapsuleMotionSamples(
	collider,
	start_position,
	start_rotation,
	end_position,
	end_rotation,
	previous_cache_key,
	current_cache_key
)
	local previous_samples = collider[previous_cache_key] or {}
	local current_samples = collider[current_cache_key] or {}
	collider[previous_cache_key] = previous_samples
	collider[current_cache_key] = current_samples
	local start_samples, radius = collect_capsule_segment_samples(collider, start_position, start_rotation, previous_samples)
	local end_samples = collect_capsule_segment_samples(collider, end_position, end_rotation, current_samples)
	return start_samples, end_samples, radius
end

local function find_best_capsule_sample_hit(start_samples, end_samples, radius, fallback_delta, select_hit, context)
	local best = nil

	for i, end_sample in ipairs(end_samples) do
		local start_sample = start_samples[i] or (end_sample - fallback_delta)
		local hit = select_hit(context, start_sample, end_sample, radius, i)

		if hit and (not best or hit.t < best.t) then best = hit end
	end

	return best
end

helpers.FindBestCapsuleSampleHit = find_best_capsule_sample_hit
local evaluate_capsule_polyhedron_target_contact

do
	local point = Vec3()
	local movement = Vec3()
	local position = Vec3()
	local rotation = Quat()
	-- a search only keeps the last contact it accepted, which one that is rejected must not write over
	local accepted = {normal = Vec3(), position = Vec3(), point = Vec3()}
	local spare = {normal = Vec3(), position = Vec3(), point = Vec3()}

	function evaluate_capsule_polyhedron_target_contact(context, t)
		if t == nil then
			t = context
			context = CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT
		end

		local start_sample, end_sample = context.start_sample, context.end_sample
		local alpha = helpers.GetSweepAlpha(t, context.max_fraction)
		movement:Set(end_sample.x - start_sample.x, end_sample.y - start_sample.y, end_sample.z - start_sample.z)
		point:Set(
			start_sample.x + movement.x * alpha,
			start_sample.y + movement.y * alpha,
			start_sample.z + movement.z * alpha
		)
		local state = context.target_state
		local start, moved = state.previous_position, state.movement
		position:Set(start.x + moved.x * t, start.y + moved.y * t, start.z + moved.z * t)
		Quat.SetInterpolated(rotation, state.previous_rotation, state.current_rotation, alpha)
		local contact = helpers.GetPolyhedronContactForPointAtPose(
			context.target_collider,
			context.target_polyhedron,
			point,
			context.radius,
			position,
			rotation,
			movement,
			spare
		)

		if not contact or contact.normal:Dot(movement) > EPSILON then return nil end

		accepted, spare = spare, accepted
		return contact
	end
end

local is_path_apart

do
	local APART_MARGIN = 0.01
	local unrotate = Quat()
	local from, to = Vec3(), Vec3()

	-- next to a target that does not turn the path is a straight line, so it stays outside of a face when both of its ends are
	function is_path_apart(context, start_sample, end_sample)
		local state = context.target_state
		local faces = context.target_polyhedron.faces
		local rotation = state.previous_rotation

		if not faces or rotation ~= state.current_rotation then return false end

		local origin, movement, fraction = state.previous_position, state.movement, context.max_fraction
		Quat.SetConjugated(unrotate, rotation)
		from:Set(start_sample.x - origin.x, start_sample.y - origin.y, start_sample.z - origin.z)
		to:Set(
			end_sample.x - origin.x - movement.x * fraction,
			end_sample.y - origin.y - movement.y * fraction,
			end_sample.z - origin.z - movement.z * fraction
		)
		Quat.SetVecMul(from, unrotate, from)
		Quat.SetVecMul(to, unrotate, to)
		local vertices = context.target_polyhedron.vertices
		local limit = context.radius + APART_MARGIN

		for i = 1, #faces do
			local face = faces[i]
			local point, normal = vertices[face.indices[1]], face.normal
			local x, y, z = normal.x, normal.y, normal.z
			local plane = point.x * x + point.y * y + point.z * z + limit * math.sqrt(x * x + y * y + z * z)

			if
				from.x * x + from.y * y + from.z * z > plane and
				to.x * x + to.y * y + to.z * z > plane
			then
				return true
			end
		end

		return false
	end
end

local function select_capsule_polyhedron_body_hit(context, start_sample, end_sample)
	if is_path_apart(context, start_sample, end_sample) then return nil end

	context.start_sample = start_sample
	context.end_sample = end_sample
	local delta = end_sample - start_sample
	local raw_hit = sweep_point_against_rotating_target(
		start_sample,
		delta,
		context.max_fraction,
		helpers.GetPointSweepSampleSteps(delta:GetLength(), context.radius, context.max_fraction),
		evaluate_capsule_polyhedron_target_contact,
		context
	)
	context.start_sample = nil
	context.end_sample = nil

	if not raw_hit then return nil end

	return {
		t = raw_hit.t,
		point = raw_hit.point:Copy(),
		position = raw_hit.position:Copy(),
		normal = raw_hit.normal:Copy(),
	}
end

function helpers.SweepCapsuleAgainstTargetPolyhedron(
	query_collider,
	start_position,
	rotation,
	movement,
	target_collider,
	target_polyhedron,
	target_state,
	max_fraction
)
	local start_points, end_points, radius = helpers.GetCapsuleMotionSamples(
		query_collider,
		start_position,
		rotation,
		start_position + movement * max_fraction,
		rotation,
		"capsule_body_sweep_previous",
		"capsule_body_sweep_current"
	)
	CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT.radius = radius
	CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT.max_fraction = max_fraction
	CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT.target_state = target_state
	CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT.target_collider = target_collider
	CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT.target_polyhedron = target_polyhedron
	local hit = find_best_capsule_sample_hit(
		start_points,
		end_points,
		radius,
		movement * max_fraction,
		select_capsule_polyhedron_body_hit,
		CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT
	)
	CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT.radius = 0
	CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT.max_fraction = 0
	CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT.target_state = nil
	CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT.target_collider = nil
	CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT.target_polyhedron = nil
	CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT.start_sample = nil
	CAPSULE_BODY_POLYHEDRON_SAMPLE_CONTEXT.end_sample = nil
	return hit
end

do
	local PROJECTED_POINT = Vec3()
	local FACE_DISTANCES = {}
	local FACE_NORMAL = Vec3()
	local get_closest_on_triangle = triangle_geometry.GetClosestOnTriangle
	local NORMAL = Vec3()

	-- a sweep evaluates many points against one pose of the target
	local function get_world_vertices(scratch, polyhedron, position, rotation)
		if
			scratch.polyhedron == polyhedron and
			scratch.position == position and
			scratch.rotation == rotation
		then
			return scratch.vertices
		end

		scratch.polyhedron = polyhedron
		scratch.position:CopyFrom(position)
		scratch.rotation:CopyFrom(rotation)
		scratch.vertices = polyhedron_cache.FillPolyhedronWorldVertices(polyhedron, position, rotation, scratch.vertices or nil)
		return scratch.vertices
	end

	-- with out the contact is written into its vectors
	function helpers.GetPolyhedronContactForPointAtPose(collider, polyhedron, point, radius, position, rotation, movement_world, out)
		local scratch = collider.point_polyhedron_contact_scratch

		if not scratch then
			scratch = {polyhedron = false, vertices = false, position = Vec3(), rotation = Quat()}
			collider.point_polyhedron_contact_scratch = scratch
		end

		local vertices = get_world_vertices(scratch, polyhedron, position, rotation)
		local faces = polyhedron.faces
		local best_distance = -math.huge
		local best_normal = nil
		local best_face = nil
		local best_x, best_y, best_z = 0, 0, 0

		if faces then
			local px, py, pz = point.x, point.y, point.z
			local limit = radius + EPSILON

			for i = 1, #faces do
				local face = faces[i]
				local plane_point = vertices[face.indices[1]]
				local normal = rotation.SetVecMul(FACE_NORMAL, rotation, face.normal)
				local length = math.sqrt(normal.x * normal.x + normal.y * normal.y + normal.z * normal.z)
				local distance = (
						(
							px - plane_point.x
						) * normal.x + (
							py - plane_point.y
						) * normal.y + (
							pz - plane_point.z
						) * normal.z
					) / length

				if distance > limit then return nil end

				FACE_DISTANCES[i] = distance

				if distance > best_distance then
					best_distance = distance
					best_face = face
					best_x, best_y, best_z = normal.x / length, normal.y / length, normal.z / length
				end
			end

			if best_face then best_normal = NORMAL:Set(best_x, best_y, best_z) end
		end

		if not best_normal then return nil end

		PROJECTED_POINT:Set(
			point.x - best_x * best_distance,
			point.y - best_y * best_distance,
			point.z - best_z * best_distance
		)

		if best_distance > 0 then
			local indices = best_face.indices
			local first = vertices[indices[1]]
			local over_face = false

			for i = 2, #indices - 1 do
				if
					triangle_geometry.PointInTriangle(
						PROJECTED_POINT,
						first,
						vertices[indices[i]],
						vertices[indices[i + 1]],
						best_normal
					)
				then
					over_face = true

					break
				end
			end

			if not over_face then
				local px, py, pz = point.x, point.y, point.z
				local closest_distance = math.huge
				local x, y, z

				-- what is closest is on a face that the point is in front of
				for i = 1, #faces do
					if FACE_DISTANCES[i] > -EPSILON then
						local face_indices = faces[i].indices
						local face_first = vertices[face_indices[1]]

						for k = 2, #face_indices - 1 do
							local cx, cy, cz = get_closest_on_triangle(px, py, pz, face_first, vertices[face_indices[k]], vertices[face_indices[k + 1]])
							local dx, dy, dz = px - cx, py - cy, pz - cz
							local distance = dx * dx + dy * dy + dz * dz

							if distance < closest_distance then
								closest_distance = distance
								x, y, z = cx, cy, cz
							end
						end
					end
				end

				closest_distance = math.sqrt(closest_distance)

				if closest_distance > radius + EPSILON then return nil end

				PROJECTED_POINT:Set(x, y, z)

				if closest_distance > EPSILON then
					NORMAL:Set(
						(px - x) / closest_distance,
						(py - y) / closest_distance,
						(pz - z) / closest_distance
					)
				end
			end
		end

		if best_normal:GetLength() <= EPSILON then
			best_normal = helpers.EnsureNormalFacesMotion((point - position):GetNormalized(), movement_world)
		end

		if not best_normal then return nil end

		out = out or {normal = Vec3(), position = Vec3(), point = Vec3()}
		out.normal:CopyFrom(best_normal)
		out.position:CopyFrom(PROJECTED_POINT)
		out.point:Set(
			point.x - best_normal.x * radius,
			point.y - best_normal.y * radius,
			point.z - best_normal.z * radius
		)
		return out
	end
end

function helpers.GetCapsuleContactForPointAtPose(collider, point, radius, position, rotation, movement_world)
	local segment_a, segment_b, capsule_radius = capsule_geometry.GetSegmentWorld(collider, position, rotation)
	local closest = segment_geometry.ClosestPointOnSegment(segment_a, segment_b, point, EPSILON)
	local delta = point - closest
	local distance = delta:GetLength()
	local combined_radius = radius + capsule_radius

	if distance > combined_radius then return nil end

	local normal = distance > EPSILON and
		(
			delta / distance
		)
		or
		helpers.EnsureNormalFacesMotion((point - ((segment_a + segment_b) * 0.5)):GetNormalized(), movement_world)

	if not normal then return nil end

	return {
		normal = normal,
		position = closest + normal * capsule_radius,
		point = point - normal * radius,
	}
end

function helpers.TracePointAgainstBody(shape, collider, origin, movement, max_fraction)
	local length = movement:GetLength()

	if length <= EPSILON then return nil end

	local hit = shape:TraceAgainstBody(collider, origin, movement, length * max_fraction, 0)

	if not hit then return nil end

	return {
		t = hit.distance / length,
		position = hit.position,
		point = hit.position,
		normal = hit.normal,
		face_normal = hit.face_normal,
		model = hit.model,
		primitive = hit.primitive,
		primitive_index = hit.primitive_index,
		mesh_entry = hit.mesh_entry,
		triangle_index = hit.triangle_index,
	}
end

do
	local function evaluate_polyhedron_contact(context, point, position, rotation, relative_movement)
		return helpers.GetPolyhedronContactForPointAtPose(
			context.collider,
			context.polyhedron,
			point,
			context.radius,
			position,
			rotation,
			relative_movement
		)
	end

	function helpers.SweepPointAgainstPolyhedronBody(collider, polyhedron, origin, movement, radius, target_state, max_fraction)
		if not (polyhedron and polyhedron.vertices and polyhedron.faces) then
			return nil
		end

		return helpers.SweepSampledPointAgainstMovingTarget(
			origin,
			movement,
			radius,
			target_state,
			max_fraction,
			helpers.GetPointSweepSampleSteps(movement:GetLength(), radius, max_fraction),
			evaluate_polyhedron_contact,
			{
				collider = collider,
				polyhedron = polyhedron,
				radius = radius,
			}
		)
	end
end

return helpers
