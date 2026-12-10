local physics_constants = import("goluwa/physics/constants.lua")
local pair_solver_helpers = import("goluwa/physics/pair_solver_helpers.lua")
local contact_resolution = import("goluwa/physics/contact_resolution.lua")
local stats = import("goluwa/physics/stats.lua")
local convex_manifold = import("goluwa/physics/convex_manifold.lua")
local gjk_epa = import("goluwa/physics/gjk_epa.lua")
local AABB = import("goluwa/structs/aabb.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local polyhedron_face_contacts = import("goluwa/physics/polyhedron/face_contacts.lua")
local polyhedron_cache = import("goluwa/physics/polyhedron/cache.lua")
local polyhedron = {}
local EPSILON = physics_constants.EPSILON
local FACE_CONTACT_SEPARATION_TOLERANCE = 0.08
local FACE_CONTACT_ALIGNMENT_THRESHOLD = 0.5
local POLYHEDRON_FACE_CONTACT_SCRATCH = {}
local POLYHEDRON_SUPPORT_CONTACT_SCRATCH = {}
local POLYHEDRON_CONTACT_OUTPUT_SCRATCH = {
	face_contacts = {},
}
local POLYHEDRON_PAIR_AXIS_CACHE = table.weak("k")
local TEMPORAL_TOI_CONTEXT = {}
local TEMPORAL_TOI_HIT = {t = 0}
local POLYHEDRON_DISTANCE_SWEEP_CONTEXT = {}
local POINT_SWEEP_POLYHEDRON_CONTEXT = {}
local POLYHEDRON_PAIR_PREVIOUS_AABB_A = AABB(0, 0, 0, 0, 0, 0)
local POLYHEDRON_PAIR_PREVIOUS_AABB_B = AABB(0, 0, 0, 0, 0, 0)
local POLYHEDRON_PAIR_PENETRATION_SIMPLEX = {}
local find_distance_swept_polyhedron_pair_hit
local solve_distance_swept_polyhedron_pair_collision
local temporal_toi_intersects
local polyhedron_distance_sweep_evaluate
local point_sweep_against_polyhedron
polyhedron.GetPolyhedronWorldVertices = polyhedron_cache.GetPolyhedronWorldVertices
polyhedron.GetPolyhedronWorldFace = polyhedron_cache.GetPolyhedronWorldFace

local function get_pair_axis_cache_row(body)
	local row = POLYHEDRON_PAIR_AXIS_CACHE[body]

	if row then return row end

	row = table.weak("k")
	POLYHEDRON_PAIR_AXIS_CACHE[body] = row
	return row
end

local function get_cached_pair_axis(body_a, body_b)
	local row = POLYHEDRON_PAIR_AXIS_CACHE[body_a]
	local axis = row and row[body_b] or nil

	if axis and axis:GetLength() > EPSILON then return axis end

	return nil
end

local function set_cached_pair_axis(body_a, body_b, axis)
	if not axis or axis:GetLength() <= EPSILON then return end

	local normalized = axis:GetNormalized()
	get_pair_axis_cache_row(body_a)[body_b] = normalized
	get_pair_axis_cache_row(body_b)[body_a] = normalized * -1
end

local function build_polyhedron_contacts(vertices_a, vertices_b, normal)
	return convex_manifold.BuildAndMergeSupportPairContacts(
		nil,
		vertices_a,
		vertices_b,
		normal,
		{
			scratch = POLYHEDRON_SUPPORT_CONTACT_SCRATCH,
		}
	)
end

local function build_face_contacts_from_features(body_a, poly_a, rotation_a, body_b, poly_b, rotation_b, candidate)
	local reference_is_a = candidate.reference_body == "a"
	local reference_body = reference_is_a and body_a or body_b
	local reference_poly = reference_is_a and poly_a or poly_b
	local incident_body = reference_is_a and body_b or body_a
	local incident_poly = reference_is_a and poly_b or poly_a
	local incident_rotation = reference_is_a and rotation_b or rotation_a
	local reference_normal = reference_is_a and candidate.normal or -candidate.normal
	local reference_face = polyhedron_face_contacts.GetWorldFace(reference_body, reference_poly, candidate.face_index)

	if not reference_face then return {} end

	local incident_face = polyhedron_face_contacts.GetIncidentWorldFace(incident_body, incident_poly, incident_rotation, reference_normal)

	if not incident_face then return {} end

	return polyhedron_face_contacts.BuildClippedPairs(
		reference_face.points,
		reference_normal,
		incident_face.points,
		{
			separation_tolerance = FACE_CONTACT_SEPARATION_TOLERANCE,
			max_contacts = 4,
			scratch = POLYHEDRON_FACE_CONTACT_SCRATCH,
			out = POLYHEDRON_CONTACT_OUTPUT_SCRATCH.face_contacts,
			swap = not reference_is_a,
			merge_distance = 0.1,
		}
	)
end

local function find_best_face_index_for_normal(polyhedron_data, rotation, normal)
	local best_index = nil
	local best_alignment = -math.huge

	for face_index, face in ipairs(polyhedron_data.faces or {}) do
		local world_normal = rotation:VecMul(face.normal):GetNormalized()
		local alignment = world_normal:Dot(normal)

		if alignment > best_alignment then
			best_alignment = alignment
			best_index = face_index
		end
	end

	return best_index, best_alignment
end

local function build_contacts_from_penetration_result(
	body_a,
	poly_a,
	vertices_a,
	rotation_a,
	body_b,
	poly_b,
	vertices_b,
	rotation_b,
	normal
)
	local face_index_a, alignment_a = find_best_face_index_for_normal(poly_a, rotation_a, normal)
	local face_index_b, alignment_b = find_best_face_index_for_normal(poly_b, rotation_b, normal * -1)
	local candidate = nil

	if
		face_index_a and
		alignment_a >= FACE_CONTACT_ALIGNMENT_THRESHOLD and
		alignment_a >= (
			alignment_b or
			-math.huge
		)
	then
		candidate = {
			kind = "face",
			reference_body = "a",
			face_index = face_index_a,
			normal = normal,
		}
	elseif face_index_b and alignment_b >= FACE_CONTACT_ALIGNMENT_THRESHOLD then
		candidate = {
			kind = "face",
			reference_body = "b",
			face_index = face_index_b,
			normal = normal,
		}
	end

	if candidate then
		local contacts = build_face_contacts_from_features(
			body_a,
			poly_a,
			rotation_a,
			body_b,
			poly_b,
			rotation_b,
			candidate
		)

		if contacts[1] then return contacts end
	end

	return build_polyhedron_contacts(vertices_a, vertices_b, normal)
end

local function solve_swept_polyhedron_polyhedron_collision(dynamic_body, dynamic_polyhedron, static_body, static_polyhedron, dt)
	if not pair_solver_helpers.ShouldUsePairCCD(dynamic_body, static_body) then
		return false
	end

	if
		not pair_solver_helpers.IsSolverImmovable(static_body) or
		not pair_solver_helpers.HasSolverMass(dynamic_body)
	then
		return false
	end

	local sweep = pair_solver_helpers.GetBodySweepMotion(dynamic_body)
	local previous_position = sweep.previous_position
	local current_position = sweep.current_position
	local movement = sweep.movement

	if movement:GetLength() <= EPSILON then return false end

	local distance_hit = find_distance_swept_polyhedron_pair_hit(static_body, dynamic_body, static_polyhedron, dynamic_polyhedron)
	local point_context = POINT_SWEEP_POLYHEDRON_CONTEXT
	point_context.target_body = static_body
	point_context.target_polyhedron = static_polyhedron
	point_context.extra_radius = nil
	point_context.target_position = nil
	point_context.target_rotation = nil
	point_context.negate_normal = false
	local earliest_hit = pair_solver_helpers.FindEarliestBodyPointSweepHit(
		dynamic_body,
		previous_position,
		sweep.previous_rotation,
		current_position,
		sweep.current_rotation,
		dynamic_body:GetCollisionLocalPoints(),
		point_sweep_against_polyhedron,
		nil,
		point_context
	)

	if distance_hit and (not earliest_hit or distance_hit.t <= earliest_hit.t) then
		set_cached_pair_axis(static_body, dynamic_body, distance_hit.normal)
		return pair_solver_helpers.ResolveRelativeSweptPairHit(
			static_body,
			dynamic_body,
			static_body:GetPreviousPosition(),
			Vec3(0, 0, 0),
			previous_position,
			movement,
			distance_hit,
			dt,
			false,
			distance_hit.point_a,
			distance_hit.point_b
		)
	end

	if not earliest_hit then return false end

	return pair_solver_helpers.ResolveSweptHit(static_body, dynamic_body, previous_position, movement, earliest_hit, dt)
end

local function evaluate_polyhedron_pair_distance_at_transforms(poly_a, position_a, rotation_a, poly_b, position_b, rotation_b, scratch)
	scratch = scratch or {}
	local vertices_a = polyhedron_cache.FillPolyhedronWorldVertices(poly_a, position_a, rotation_a, scratch.vertices_a)
	local vertices_b = polyhedron_cache.FillPolyhedronWorldVertices(poly_b, position_b, rotation_b, scratch.vertices_b)
	scratch.vertices_a = vertices_a
	scratch.vertices_b = vertices_b
	local result_index = scratch.result_index + 1
	local out = scratch.results[result_index]

	if not out then
		out = {}
		scratch.results[result_index] = out
	end

	scratch.result_index = result_index
	local distance = gjk_epa.Distance(
		vertices_a,
		vertices_b,
		scratch.last_normal or
			Vec3.SetSub(scratch.initial_direction, position_b, position_a),
		scratch.distance_simplex,
		out
	)
	scratch.distance_simplex = distance and distance.simplex or scratch.distance_simplex

	if distance and distance.normal then
		scratch.last_normal = distance.normal
	elseif distance and distance.delta and distance.delta:GetLength() > EPSILON then
		scratch.last_normal = distance.delta:GetNormalized()
	end

	return distance
end

find_distance_swept_polyhedron_pair_hit = function(body_a, body_b, poly_a, poly_b)
	if not pair_solver_helpers.ShouldUsePairCCD(body_a, body_b) then return false end

	local sweep_a = pair_solver_helpers.GetBodySweepMotion(body_a)
	local sweep_b = pair_solver_helpers.GetBodySweepMotion(body_b)
	local previous_position_a = sweep_a.previous_position
	local previous_position_b = sweep_b.previous_position
	local relative_movement = sweep_a.movement - sweep_b.movement

	if relative_movement:GetLength() <= EPSILON then return false end

	local scratch = poly_a._PolyhedronDistanceSweepScratch or
		{
			vertices_a = {},
			vertices_b = {},
			results = {},
			result_index = 0,
			initial_direction = Vec3(),
			position_a = Vec3(),
			position_b = Vec3(),
		}
	poly_a._PolyhedronDistanceSweepScratch = scratch
	scratch.result_index = 0
	scratch.last_normal = get_cached_pair_axis(body_a, body_b)
	local context = POLYHEDRON_DISTANCE_SWEEP_CONTEXT
	context.poly_a = poly_a
	context.poly_b = poly_b
	context.previous_position_a = previous_position_a
	context.movement_a = sweep_a.movement
	context.rotation_a = sweep_a.previous_rotation
	context.previous_position_b = previous_position_b
	context.movement_b = sweep_b.movement
	context.rotation_b = sweep_b.previous_rotation
	context.scratch = scratch
	local hit_distance = math.max(
		body_a.GetCollisionMargin and body_a:GetCollisionMargin() or 0,
		body_b.GetCollisionMargin and body_b:GetCollisionMargin() or 0,
		physics_constants.DEFAULT_COLLISION_MARGIN or 0
	)

	-- the sweep only translates the start poses, so the distance cannot shrink by more than the relative movement
	if
		polyhedron_distance_sweep_evaluate(context, 0).distance > hit_distance + relative_movement:GetLength() + 0.001
	then
		return nil
	end

	local hit = pair_solver_helpers.FindDistanceSweepHit(
		polyhedron_distance_sweep_evaluate,
		hit_distance,
		relative_movement,
		relative_movement:GetLength(),
		nil,
		context
	)

	if not hit or hit.distance > hit_distance + EPSILON then return nil end

	hit.normal = hit.normal or
		(
			pair_solver_helpers.GetSafeCollisionNormal(hit.delta, relative_movement, scratch.last_normal)
		)

	if not hit.normal then return nil end

	return hit
end
solve_distance_swept_polyhedron_pair_collision = function(body_a, body_b, poly_a, poly_b, dt)
	local hit = find_distance_swept_polyhedron_pair_hit(body_a, body_b, poly_a, poly_b)

	if not hit then return false end

	local sweep_a = pair_solver_helpers.GetBodySweepMotion(body_a)
	local sweep_b = pair_solver_helpers.GetBodySweepMotion(body_b)
	set_cached_pair_axis(body_a, body_b, hit.normal)
	return pair_solver_helpers.ResolveRelativeSweptPairHit(
		body_a,
		body_b,
		sweep_a.previous_position,
		sweep_a.movement,
		sweep_b.previous_position,
		sweep_b.movement,
		hit,
		dt,
		false,
		hit.point_a,
		hit.point_b
	)
end

local function evaluate_polyhedron_pair_at_transforms(poly_a, position_a, rotation_a, poly_b, position_b, rotation_b, scratch)
	scratch = scratch or {}
	local vertices_a = polyhedron_cache.FillPolyhedronWorldVertices(poly_a, position_a, rotation_a, scratch.vertices_a)
	local vertices_b = polyhedron_cache.FillPolyhedronWorldVertices(poly_b, position_b, rotation_b, scratch.vertices_b)
	scratch.vertices_a = vertices_a
	scratch.vertices_b = vertices_b
	local initial_direction = scratch.last_normal or (position_b - position_a)
	local penetration = gjk_epa.Penetration(vertices_a, vertices_b, initial_direction, scratch.simplex)
	scratch.simplex = penetration and penetration.gjk and penetration.gjk.simplex or scratch.simplex

	if
		penetration and
		penetration.intersect and
		penetration.normal and
		penetration.depth and
		penetration.depth > 0
	then
		scratch.last_normal = penetration.normal
		return {
			overlap = penetration.depth,
			normal = penetration.normal,
			contacts = nil,
			point_a = penetration.point_a or
				convex_manifold.AverageSupportPoint(vertices_a, penetration.normal, true),
			point_b = penetration.point_b or
				convex_manifold.AverageSupportPoint(vertices_b, penetration.normal, false),
			position_a = position_a,
			position_b = position_b,
			rotation_a = rotation_a,
			rotation_b = rotation_b,
		}
	end

	return nil
end

local function intersects_polyhedron_pair_at_transforms(poly_a, position_a, rotation_a, poly_b, position_b, rotation_b, scratch)
	scratch = scratch or {}
	local vertices_a = polyhedron_cache.FillPolyhedronWorldVertices(poly_a, position_a, rotation_a, scratch.vertices_a)
	local vertices_b = polyhedron_cache.FillPolyhedronWorldVertices(poly_b, position_b, rotation_b, scratch.vertices_b)
	scratch.vertices_a = vertices_a
	scratch.vertices_b = vertices_b
	local initial_direction = scratch.last_normal

	if not initial_direction then
		initial_direction = scratch.direction
		initial_direction.x = position_b.x - position_a.x
		initial_direction.y = position_b.y - position_a.y
		initial_direction.z = position_b.z - position_a.z
	end

	local result = gjk_epa.Intersect(vertices_a, vertices_b, initial_direction, scratch.simplex)
	scratch.simplex = result and result.simplex or scratch.simplex
	return result and result.intersect or false
end

local function nlerp_into(out, q0, q1, t)
	local sx, sy, sz, sw = q1.x, q1.y, q1.z, q1.w

	if q0:Dot(q1) < 0 then sx, sy, sz, sw = -sx, -sy, -sz, -sw end

	local x = q0.x + (sx - q0.x) * t
	local y = q0.y + (sy - q0.y) * t
	local z = q0.z + (sz - q0.z) * t
	local w = q0.w + (sw - q0.w) * t
	local len = math.sqrt(x * x + y * y + z * z + w * w)
	out.x = x / len
	out.y = y / len
	out.z = z / len
	out.w = w / len
	return out
end

local function polyhedron_sphere_radius(poly)
	local r = 0

	for i = 1, #poly.vertices do
		local v = poly.vertices[i]
		local d = v.x * v.x + v.y * v.y + v.z * v.z

		if d > r then r = d end
	end

	return math.sqrt(r)
end

temporal_toi_intersects = function(context, t)
	local scratch = context.scratch
	local prev_a = context.previous_position_a
	local cur_a = context.current_position_a
	local pos_a = scratch.pos_a
	pos_a.x = prev_a.x + (cur_a.x - prev_a.x) * t
	pos_a.y = prev_a.y + (cur_a.y - prev_a.y) * t
	pos_a.z = prev_a.z + (cur_a.z - prev_a.z) * t
	local prev_b = context.previous_position_b
	local cur_b = context.current_position_b
	local pos_b = scratch.pos_b
	pos_b.x = prev_b.x + (cur_b.x - prev_b.x) * t
	pos_b.y = prev_b.y + (cur_b.y - prev_b.y) * t
	pos_b.z = prev_b.z + (cur_b.z - prev_b.z) * t
	local dx = pos_b.x - pos_a.x
	local dy = pos_b.y - pos_a.y
	local dz = pos_b.z - pos_a.z
	local sep = context.radius_a + context.radius_b

	if dx * dx + dy * dy + dz * dz > sep * sep then return nil end

	nlerp_into(scratch.rot_a, context.previous_rotation_a, context.current_rotation_a, t)
	nlerp_into(scratch.rot_b, context.previous_rotation_b, context.current_rotation_b, t)

	if
		intersects_polyhedron_pair_at_transforms(
			context.poly_a,
			pos_a,
			scratch.rot_a,
			context.poly_b,
			pos_b,
			scratch.rot_b,
			scratch
		)
	then
		TEMPORAL_TOI_HIT.t = t
		return TEMPORAL_TOI_HIT
	end

	return nil
end
polyhedron_distance_sweep_evaluate = function(context, t)
	local scratch = context.scratch
	local start_a, movement_a = context.previous_position_a, context.movement_a
	local start_b, movement_b = context.previous_position_b, context.movement_b
	return evaluate_polyhedron_pair_distance_at_transforms(
		context.poly_a,
		scratch.position_a:Set(start_a.x + movement_a.x * t, start_a.y + movement_a.y * t, start_a.z + movement_a.z * t),
		context.rotation_a,
		context.poly_b,
		scratch.position_b:Set(start_b.x + movement_b.x * t, start_b.y + movement_b.y * t, start_b.z + movement_b.z * t),
		context.rotation_b,
		scratch
	)
end
point_sweep_against_polyhedron = function(context, start_world, end_world, local_point)
	local hit = pair_solver_helpers.SweepPointAgainstPolyhedron(
		context.target_body,
		context.target_polyhedron,
		start_world,
		end_world,
		context.extra_radius,
		context.target_position,
		context.target_rotation
	)

	if not hit then return nil end

	if context.negate_normal then hit.normal = hit.normal * -1 end

	return hit
end

local function find_polyhedron_pair_time_of_impact(body_a, poly_a, body_b, poly_b)
	local previous_position_a = body_a:GetPreviousPosition()
	local previous_rotation_a = body_a:GetPreviousRotation()
	local current_position_a = body_a:GetPosition()
	local current_rotation_a = body_a:GetRotation()
	local previous_position_b = body_b:GetPreviousPosition()
	local previous_rotation_b = body_b:GetPreviousRotation()
	local current_position_b = body_b:GetPosition()
	local current_rotation_b = body_b:GetRotation()
	local scratch = poly_a._PolyhedronTemporalScratch or
		{
			vertices_a = {},
			vertices_b = {},
			pos_a = Vec3(0, 0, 0),
			pos_b = Vec3(0, 0, 0),
			rot_a = Quat(0, 0, 0, 1),
			rot_b = Quat(0, 0, 0, 1),
			direction = Vec3(0, 0, 0),
		}
	poly_a._PolyhedronTemporalScratch = scratch
	local radius_a = poly_a._SphereRadius or polyhedron_sphere_radius(poly_a)
	poly_a._SphereRadius = radius_a
	local radius_b = poly_b._SphereRadius or polyhedron_sphere_radius(poly_b)
	poly_b._SphereRadius = radius_b

	do
		local px = previous_position_b.x - previous_position_a.x
		local py = previous_position_b.y - previous_position_a.y
		local pz = previous_position_b.z - previous_position_a.z
		local vx = (current_position_b.x - current_position_a.x) - px
		local vy = (current_position_b.y - current_position_a.y) - py
		local vz = (current_position_b.z - current_position_a.z) - pz
		local sep = radius_a + radius_b
		local a = vx * vx + vy * vy + vz * vz
		local miss = false

		if a <= 1e-12 then
			miss = px * px + py * py + pz * pz > sep * sep
		else
			local tt = -(px * vx + py * vy + pz * vz) / a

			if tt < 0 then tt = 0 elseif tt > 1 then tt = 1 end

			local rx = px + vx * tt
			local ry = py + vy * tt
			local rz = pz + vz * tt
			miss = rx * rx + ry * ry + rz * rz > sep * sep
		end

		if miss then return nil end
	end

	local sample_steps = pair_solver_helpers.GetTemporalTOISampleSteps(body_a, body_b, 0.125, 14, 64)
	local context = TEMPORAL_TOI_CONTEXT
	context.radius_a = radius_a
	context.radius_b = radius_b
	context.poly_a = poly_a
	context.poly_b = poly_b
	context.previous_position_a = previous_position_a
	context.current_position_a = current_position_a
	context.previous_rotation_a = previous_rotation_a
	context.current_rotation_a = current_rotation_a
	context.previous_position_b = previous_position_b
	context.current_position_b = current_position_b
	context.previous_rotation_b = previous_rotation_b
	context.current_rotation_b = current_rotation_b
	context.scratch = scratch
	stats:PushTime("temporal_toi")
	local hit = pair_solver_helpers.FindSampledTemporalHit(temporal_toi_intersects, sample_steps, nil, context)
	stats:PopTime()
	stats:Count("toi_calls")

	if not hit then return nil end

	stats:Count("toi_hits")
	local hit_t = hit.t or 1
	local result = evaluate_polyhedron_pair_at_transforms(
		poly_a,
		previous_position_a:GetLerped(hit_t, current_position_a),
		previous_rotation_a:Interpolate(current_rotation_a, hit_t),
		poly_b,
		previous_position_b:GetLerped(hit_t, current_position_b),
		previous_rotation_b:Interpolate(current_rotation_b, hit_t),
		scratch
	)

	if not result then return nil end

	result.t = hit_t
	local vertices_a = polyhedron_cache.FillPolyhedronWorldVertices(poly_a, result.position_a, result.rotation_a, scratch.vertices_a)
	local vertices_b = polyhedron_cache.FillPolyhedronWorldVertices(poly_b, result.position_b, result.rotation_b, scratch.vertices_b)
	result.contacts = build_contacts_from_penetration_result(
		body_a,
		poly_a,
		vertices_a,
		result.rotation_a,
		body_b,
		poly_b,
		vertices_b,
		result.rotation_b,
		result.normal
	)
	return result
end

local temporal_swept_aabb_a = AABB()
local temporal_swept_aabb_b = AABB()
local temporal_aabb_temp = AABB()

function polyhedron.SolveTemporalPolyhedronPairCollision(body_a, body_b, poly_a, poly_b, dt)
	if not pair_solver_helpers.ShouldUsePairCCD(body_a, body_b) then return false end

	local swept_a = body_a:GetBroadphaseAABB(body_a:GetPreviousPosition(), body_a:GetPreviousRotation(), temporal_swept_aabb_a)
	local swept_b = body_b:GetBroadphaseAABB(body_b:GetPreviousPosition(), body_b:GetPreviousRotation(), temporal_swept_aabb_b)
	AABB.Union(
		temporal_aabb_temp,
		swept_a,
		body_a:GetBroadphaseAABB(nil, nil, temporal_aabb_temp)
	)
	AABB.Union(
		temporal_swept_aabb_b,
		swept_b,
		body_b:GetBroadphaseAABB(nil, nil, temporal_swept_aabb_b)
	)

	if not swept_a:IsBoxIntersecting(temporal_swept_aabb_b) then return false end

	local result = find_polyhedron_pair_time_of_impact(body_a, poly_a, body_b, poly_b)

	if not result then return false end

	if body_a:HasSolverMass() then
		body_a:MovePosition(result.position_a)
		body_a:MoveRotation(result.rotation_a)
	end

	if body_b:HasSolverMass() then
		body_b:MovePosition(result.position_b)
		body_b:MoveRotation(result.rotation_b)
	end

	if result.contacts and result.contacts[1] then
		return contact_resolution.ResolvePairPenetration(body_a, body_b, result.normal, result.overlap, dt, nil, nil, result.contacts)
	end

	return contact_resolution.ResolvePairPenetration(body_a, body_b, result.normal, result.overlap, dt, result.point_a, result.point_b)
end

local function solve_relative_swept_polyhedron_pair_collision(body_a, body_b, poly_a, poly_b, dt)
	if not pair_solver_helpers.ShouldUsePairCCD(body_a, body_b) then return false end

	if
		pair_solver_helpers.IsSolverImmovable(body_a) or
		pair_solver_helpers.IsSolverImmovable(body_b)
	then
		return false
	end

	local sweep_a = pair_solver_helpers.GetBodySweepMotion(body_a)
	local sweep_b = pair_solver_helpers.GetBodySweepMotion(body_b)
	local previous_position_a = sweep_a.previous_position
	local previous_position_b = sweep_b.previous_position
	local movement_a = sweep_a.movement
	local movement_b = sweep_b.movement
	local relative_movement = movement_a - movement_b

	if relative_movement:GetLength() <= EPSILON then return false end

	local distance_hit = solve_distance_swept_polyhedron_pair_collision(body_a, body_b, poly_a, poly_b, dt)

	if distance_hit then return true end

	local point_context = POINT_SWEEP_POLYHEDRON_CONTEXT
	point_context.target_body = body_b
	point_context.target_polyhedron = poly_b
	point_context.extra_radius = 0
	point_context.target_position = sweep_b.previous_position
	point_context.target_rotation = sweep_b.previous_rotation
	point_context.negate_normal = true
	local earliest_hit = pair_solver_helpers.FindEarliestBodyPointSweepHit(
		body_a,
		sweep_a.previous_position,
		sweep_a.previous_rotation,
		sweep_a.previous_position + relative_movement,
		sweep_a.previous_rotation,
		body_a:GetCollisionLocalPoints(),
		point_sweep_against_polyhedron,
		nil,
		point_context
	)
	point_context.target_body = body_a
	point_context.target_polyhedron = poly_a
	point_context.target_position = sweep_a.previous_position
	point_context.target_rotation = sweep_a.previous_rotation
	point_context.negate_normal = false
	earliest_hit = pair_solver_helpers.FindEarliestBodyPointSweepHit(
		body_b,
		sweep_b.previous_position,
		sweep_b.previous_rotation,
		sweep_b.previous_position - relative_movement,
		sweep_b.previous_rotation,
		body_b:GetCollisionLocalPoints(),
		point_sweep_against_polyhedron,
		earliest_hit,
		point_context
	)

	if not earliest_hit then return false end

	return pair_solver_helpers.ResolveRelativeSweptPairHit(
		body_a,
		body_b,
		previous_position_a,
		movement_a,
		previous_position_b,
		movement_b,
		earliest_hit,
		dt
	)
end

local function try_swept_polyhedron_pair_fallback(body_a, body_b, poly_a, poly_b, dt)
	local static_body, dynamic_body = pair_solver_helpers.GetStaticDynamicPair(body_a, body_b)

	if static_body == body_a then
		return solve_swept_polyhedron_polyhedron_collision(dynamic_body, poly_b, static_body, poly_a, dt)
	end

	if static_body == body_b then
		return solve_swept_polyhedron_polyhedron_collision(dynamic_body, poly_a, static_body, poly_b, dt)
	end

	return solve_relative_swept_polyhedron_pair_collision(body_a, body_b, poly_a, poly_b, dt)
end

function polyhedron.SolvePolyhedronPairCollision(body_a, body_b, dt)
	local poly_a = body_a:GetBodyPolyhedron()
	local poly_b = body_b:GetBodyPolyhedron()

	if not (poly_a and poly_b and poly_a.vertices and poly_b.vertices) then
		return false
	end

	if body_a:BodyHasSignificantRotation() or body_b:BodyHasSignificantRotation() then
		local temporal = polyhedron.SolveTemporalPolyhedronPairCollision(body_a, body_b, poly_a, poly_b, dt)

		if temporal then return true end
	end

	if pair_solver_helpers.ShouldUsePairCCD(body_a, body_b) then
		local previous_bounds_a = body_a:GetBroadphaseAABB(
			body_a:GetPreviousPosition(),
			body_a:GetPreviousRotation(),
			POLYHEDRON_PAIR_PREVIOUS_AABB_A
		)
		local previous_bounds_b = body_b:GetBroadphaseAABB(
			body_b:GetPreviousPosition(),
			body_b:GetPreviousRotation(),
			POLYHEDRON_PAIR_PREVIOUS_AABB_B
		)

		if not previous_bounds_a:IsBoxIntersecting(previous_bounds_b) then
			local swept = try_swept_polyhedron_pair_fallback(body_a, body_b, poly_a, poly_b, dt)

			if swept then return true end
		end
	end

	if
		polyhedron_cache.AreWorldBoundsSeparated(body_a, poly_a, body_b, poly_b, EPSILON * 2)
	then
		return try_swept_polyhedron_pair_fallback(body_a, body_b, poly_a, poly_b, dt)
	end

	local center_delta = body_b:GetPosition() - body_a:GetPosition()
	local vertices_a = polyhedron.GetPolyhedronWorldVertices(body_a, poly_a)
	local vertices_b = polyhedron.GetPolyhedronWorldVertices(body_b, poly_b)
	local initial_direction = get_cached_pair_axis(body_a, body_b) or center_delta
	local penetration = gjk_epa.Penetration(
		vertices_a,
		vertices_b,
		initial_direction,
		POLYHEDRON_PAIR_PENETRATION_SIMPLEX
	)

	if
		not (
			penetration and
			penetration.intersect and
			penetration.normal and
			penetration.depth and
			penetration.depth > 0
		)
	then
		return try_swept_polyhedron_pair_fallback(body_a, body_b, poly_a, poly_b, dt)
	end

	local best_normal = penetration.normal
	local best_overlap = penetration.depth
	set_cached_pair_axis(body_a, body_b, best_normal)
	local contacts = build_contacts_from_penetration_result(
		body_a,
		poly_a,
		vertices_a,
		body_a:GetRotation(),
		body_b,
		poly_b,
		vertices_b,
		body_b:GetRotation(),
		best_normal
	)
	local point_a = penetration.point_a or
		convex_manifold.AverageSupportPoint(vertices_a, best_normal, true)
	local point_b = penetration.point_b or
		convex_manifold.AverageSupportPoint(vertices_b, best_normal, false)

	if contacts[1] then
		return contact_resolution.ResolvePairPenetration(body_a, body_b, best_normal, best_overlap, dt, nil, nil, contacts)
	end

	return contact_resolution.ResolvePairPenetration(body_a, body_b, best_normal, best_overlap, dt, point_a, point_b)
end

return polyhedron
