local mesh_surface_contact = import("goluwa/physics/mesh_surface_contact.lua")
local sweep_candidates = import("goluwa/physics/sweep_candidates.lua")
local collider_index = import("goluwa/physics/collider_index.lua")
local stats = import("goluwa/physics/stats.lua")
local BVH = import("goluwa/physics/bvh.lua")
local AABB = import("goluwa/structs/aabb.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local trace = {}
local EMPTY_OPTIONS = {}
local get_candidate_aabb = sweep_candidates.GetRigidBodyCandidateAABB

local function normalize_query_options(options)
	if options == nil then return EMPTY_OPTIONS end

	if options.IncludeRigidBodies ~= nil and options.IgnoreRigidBodies == nil then
		options.IgnoreRigidBodies = not options.IncludeRigidBodies
	end

	if options.IncludeKinematicBodies ~= nil and options.IgnoreKinematicBodies == nil then
		options.IgnoreKinematicBodies = not options.IncludeKinematicBodies
	end

	if options.IncludeWorld ~= nil and options.IgnoreWorld == nil then
		options.IgnoreWorld = not options.IncludeWorld
	end

	return options
end

-- an endless ray still gets a length: shapes multiply by it
local MAX_RAY_EXTENT = 1e6
local MIN_DIRECTION_LENGTH = 0.00001
-- stands in for the inverse of a direction of 0: endless times nothing would not be a number
local PARALLEL = 1e30
local ray_aabb = AABB(0, 0, 0, 0, 0, 0)
local ray_bodies = {}
local ray_colliders = {}

local function get_inverse(direction)
	return direction ~= 0 and 1 / direction or PARALLEL
end

local function trace_collider(collider, query, limit)
	stats:Count("traced_colliders")
	local best_hit = query.best_hit
	local hit = collider:GetPhysicsShape():TraceAgainstBody(collider, query.origin, query.direction, limit, query.trace_radius)

	if hit and (not best_hit or hit.distance < best_hit.distance) then
		query.best_hit = hit
		return hit.distance
	end

	return limit
end

local function trace_body(body, query, limit)
	return collider_index.WalkRay(body, query.ray, limit, trace_collider, query)
end

-- a ray with a radius reaches what lies next to it, so it goes by the box around all of it
local function trace_wide(physics, query, limit, ignore_entity, filter_fn, options)
	local origin, direction, radius = query.ray.origin, query.ray.direction, query.trace_radius
	local end_x = origin.x + direction.x * limit
	local end_y = origin.y + direction.y * limit
	local end_z = origin.z + direction.z * limit
	ray_aabb.min_x = math.min(origin.x, end_x) - radius
	ray_aabb.min_y = math.min(origin.y, end_y) - radius
	ray_aabb.min_z = math.min(origin.z, end_z) - radius
	ray_aabb.max_x = math.max(origin.x, end_x) + radius
	ray_aabb.max_y = math.max(origin.y, end_y) + radius
	ray_aabb.max_z = math.max(origin.z, end_z) + radius
	local bodies = options.Candidates

	if not bodies then
		table.clear(ray_bodies)
		bodies = sweep_candidates.CollectRigidBodyCandidates(physics, ray_aabb, ignore_entity, filter_fn, options, ray_bodies)
	end

	for i = 1, #bodies do
		local body = bodies[i]
		local bounds = get_candidate_aabb(body)

		if
			bounds and
			AABB.IsBoxIntersecting(ray_aabb, bounds) and
			not (
				options.IgnoreWorld == true and
				body.WorldGeometry == true
			)
		then
			local colliders, count = collider_index.Query(body, ray_aabb, ray_colliders)

			for j = 1, count do
				limit = trace_collider(colliders[j], query, limit)
			end
		end
	end
end

local function trace_candidates(candidates, query, limit, options)
	for i = 1, #candidates do
		local body = candidates[i]
		local bounds = get_candidate_aabb(body)

		if bounds and not (options.IgnoreWorld == true and body.WorldGeometry == true) then
			local touches, distance = BVH.RayAABBIntersection(query.ray, bounds)

			if touches and distance <= limit then limit = trace_body(body, query, limit) end
		end
	end
end

function trace.RayCast(physics, origin, direction, max_distance, ignore_entity, filter_fn, options)
	stats:PushTime("trace")
	stats:Count("traces")
	options = normalize_query_options(options)
	local dx, dy, dz = direction.x, direction.y, direction.z
	local length = math.sqrt(dx * dx + dy * dy + dz * dz)
	local best_hit = nil

	if length > MIN_DIRECTION_LENGTH then
		dx, dy, dz = dx / length, dy / length, dz / length
		local limit = math.min(max_distance or math.huge, MAX_RAY_EXTENT)
		local query = {
			ray = {
				origin = origin,
				direction = Vec3(dx, dy, dz),
				inv_direction = Vec3(get_inverse(dx), get_inverse(dy), get_inverse(dz)),
				max_distance = limit,
			},
			origin = origin,
			direction = direction,
			trace_radius = options.TraceRadius or 0,
			best_hit = nil,
		}

		if query.trace_radius > 0 then
			trace_wide(physics, query, limit, ignore_entity, filter_fn, options)
		elseif options.Candidates then
			trace_candidates(options.Candidates, query, limit, options)
		else
			sweep_candidates.WalkRay(physics, query.ray, limit, ignore_entity, filter_fn, options, trace_body, query)
		end

		best_hit = query.best_hit
	end

	stats:PopTime()
	return best_hit
end

function trace.GetHitNormal(hit, reference_point)
	local contact = trace.GetHitSurfaceContact(hit, reference_point)
	local normal = contact and contact.normal or nil

	if not normal then return nil end

	if hit and hit.normal then
		if normal:Dot(hit.normal) < 0 then normal = normal * -1 end
	elseif reference_point and hit and hit.position then
		if (reference_point - hit.position):Dot(normal) < 0 then normal = normal * -1 end
	end

	return normal
end

function trace.GetHitSurfaceContact(hit, reference_point)
	return mesh_surface_contact.GetHitSurfaceContact(hit, reference_point)
end

return trace
