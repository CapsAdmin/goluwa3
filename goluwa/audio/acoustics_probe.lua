local Vec3 = import("goluwa/structs/vec3.lua")
local acoustics = import("goluwa/audio/acoustics.lua")
-- the occlusion probe of a starting sound, run inside the physics state (physics.ExecDeferred) so its rays never run on the main thread
local acoustics_probe = {}
local OPTIONS = {IncludeRigidBodies = true, IgnoreKinematicBodies = false}
local origin = Vec3()
local direction = Vec3()
local world
local pack_hit
local walk

local function is_occluder(_, body)
	return acoustics.IsOccluder(body)
end

-- materials live in the main state: the transmission walk only steers by geometry, so it runs here with the default material and its hits are sent for the main state to replay with the real ones
local tracer = {}

function tracer:Trace(ox, oy, oz, dx, dy, dz, tmin, tmax)
	if tmax <= tmin then return nil end

	origin.x, origin.y, origin.z = ox + dx * tmin, oy + dy * tmin, oz + dz * tmin
	direction.x, direction.y, direction.z = dx, dy, dz
	local hit = world.RayCast(origin, direction, tmax - tmin, nil, is_occluder, OPTIONS)

	if not hit then
		if walk then walk[#walk + 1] = false end

		return nil
	end

	local n = hit.normal
	local nx, ny, nz = n.x, n.y, n.z

	if nx * dx + ny * dy + nz * dz > 0 then nx, ny, nz = -nx, -ny, -nz end

	local distance = hit.distance + tmin
	local exit = hit.exit_distance and hit.exit_distance + tmin

	if walk then
		walk[#walk + 1] = {distance, nx, ny, nz, hit.front_face, exit, pack_hit(hit)}
	end

	return distance, nx, ny, nz, acoustics.DEFAULT_MATERIAL, hit.front_face, exit
end

function acoustics_probe.Run(worker, listener, source, speed)
	world, pack_hit = worker.physics, worker.PackHit
	walk = nil
	local visibility = acoustics.FresnelProbe(tracer, listener, source, speed, 4)
	local detour = acoustics.DetourProbe(tracer, listener, source, 24)
	walk = {}
	acoustics.ProbeTransmission(tracer, listener, source, speed)
	local transmission_walk = walk
	walk = nil
	return {visibility = visibility, detour = detour, walk = transmission_walk}
end

return acoustics_probe
