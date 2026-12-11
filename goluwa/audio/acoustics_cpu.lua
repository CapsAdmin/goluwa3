local Vec3 = import("goluwa/structs/vec3.lua")
local physics = import("goluwa/physics.lua")
local AABB = import("goluwa/structs/aabb.lua")
local acoustics = import("goluwa/audio/acoustics.lua")
local dsp = import("goluwa/audio/dsp.lua")
local acoustics_cpu = {}
local MAX_CANDIDATES = 64
local OPTIONS = {IncludeRigidBodies = true, IgnoreKinematicBodies = false}
local LISTED_OPTIONS = {IncludeRigidBodies = true, IgnoreKinematicBodies = false}
local candidate_bounds = AABB(0, 0, 0, 0, 0, 0)
local candidate_list = {}

local function is_occluder(entity)
	local body = entity.rigid_body
	return not body or acoustics.IsOccluder(body)
end

local META = {}
META.__index = META

local function read_hit_material(record, hit)
	local material = physics.GetHitMaterial(hit)

	if material then
		acoustics.ReadMaterial(material, record)
		return record
	end

	local default = acoustics.DEFAULT_MATERIAL

	for b = 1, 3 do
		record.absorption[b] = default.absorption[b]
		record.scattering[b] = default.scattering[b]
		record.rain[b] = default.rain[b]
		record.wind[b] = default.wind[b]
	end

	record.density = default.density
	record.surface_mass = default.surface_mass
	return record
end

function META:Trace(ox, oy, oz, dx, dy, dz, tmin, tmax)
	if tmax <= tmin then return nil end

	if self.candidates_stale then self:CollectCandidates() end

	local options = OPTIONS
	local candidates = self.candidates

	if candidates then
		LISTED_OPTIONS.Candidates = candidates
		options = LISTED_OPTIONS
	end

	local hit = physics.RayCast(
		Vec3(ox + dx * tmin, oy + dy * tmin, oz + dz * tmin),
		Vec3(dx, dy, dz),
		tmax - tmin,
		nil,
		is_occluder,
		options
	)

	if not hit then return nil end

	local n = hit.normal
	local nx, ny, nz = n.x, n.y, n.z

	if nx * dx + ny * dy + nz * dz > 0 then nx, ny, nz = -nx, -ny, -nz end

	return hit.distance + tmin,
	nx,
	ny,
	nz,
	read_hit_material(self.material, hit),
	hit.front_face,
	hit.exit_distance and hit.exit_distance + tmin
end

-- traces made while the physics thread steps would wait for it, so the acoustics keep what they have until it is idle
function META:IsReady()
	return physics.IsIdle()
end

function META:Submit(job)
	local result = acoustics.NewResult(job)
	acoustics.PathTrace(self, job, result)
	acoustics.RunQueries(self, job, result)
	self.done[#self.done + 1] = {job = job, result = result}
end

function META:Collect()
	local done = self.done

	if #done == 0 then return done end

	self.done = {}
	return done
end

function META:CollectCandidates()
	local listener, source, reach = self.region_listener, self.region_source, self.region_reach
	candidate_bounds.min_x = math.min(listener.x, source.x) - reach
	candidate_bounds.min_y = math.min(listener.y, source.y) - reach
	candidate_bounds.min_z = math.min(listener.z, source.z) - reach
	candidate_bounds.max_x = math.max(listener.x, source.x) + reach
	candidate_bounds.max_y = math.max(listener.y, source.y) + reach
	candidate_bounds.max_z = math.max(listener.z, source.z) + reach
	table.clear(candidate_list)
	physics.CollectRayCandidates(candidate_bounds, nil, is_occluder, OPTIONS, candidate_list)
	self.candidates = #candidate_list <= MAX_CANDIDATES and candidate_list or nil
	self.candidates_stale = false
end

function META:SetRegion(listener, source, reach)
	self.region_listener, self.region_source, self.region_reach = listener, source, reach
	self.candidates = nil
	self.candidates_stale = true
end

-- a sound started while the physics thread steps plays unprobed until the next acoustics job reaches it
local PROBE_SOURCE = "return import(\"goluwa/audio/acoustics_probe.lua\").Run(...)"

-- a tracer that defers probes sends the probe of a starting sound to the physics thread and returns nothing; CollectProbes hands the result back a job later
function META:Probe(listener, source, speed, sound)
	if self.DeferProbes and sound then
		local pending = physics.ExecDeferred(PROBE_SOURCE, listener, source, speed)
		pending.sound = sound
		pending.listener = listener:Copy()
		pending.source = source:Copy()
		pending.speed = speed
		self.probes[#self.probes + 1] = pending
		return nil
	end

	local distance = (source - listener):GetLength()
	self:SetRegion(
		listener,
		source,
		acoustics.FRESNEL_CLEARANCE * math.sqrt(speed / dsp.BAND_CENTERS[1] * 0.25 * distance) + 0.01
	)
	local visibility = acoustics.FresnelProbe(self, listener, source, speed, 4)
	local transmission = acoustics.ProbeTransmission(self, listener, source, speed)
	self:SetRegion(
		listener,
		source,
		math.max(acoustics.DETOUR_MAX_RADIUS * distance, acoustics.DETOUR_MIN_REACH) + 0.01
	)
	local detour = acoustics.DetourProbe(self, listener, source, 24)
	self.candidates = nil
	self.candidates_stale = false
	return visibility, transmission, detour
end

do
	-- replays the transmission walk the physics state made, reading the materials of its hits here
	local replay = {}

	function replay:Trace(ox, oy, oz, dx, dy, dz, tmin, tmax)
		if tmax <= tmin then return nil end

		self.index = self.index + 1
		local entry = self.walk[self.index]

		if not entry then return nil end

		return entry[1],
		entry[2],
		entry[3],
		entry[4],
		read_hit_material(self.material, physics.UnpackHit(entry[7])),
		entry[5],
		entry[6]
	end

	function META:CollectProbes()
		local finished = {}
		local probes = self.probes

		for i = #probes, 1, -1 do
			local pending = probes[i]

			if pending.done then
				table.remove(probes, i)
				local result = pending.result
				replay.walk, replay.index, replay.material = result.walk, 0, self.material
				finished[#finished + 1] = {
					sound = pending.sound,
					visibility = result.visibility,
					transmission = acoustics.ProbeTransmission(replay, pending.listener, pending.source, pending.speed),
					detour = result.detour,
				}
			end
		end

		return finished
	end
end

-- defer_probes is for the tracer that traces the game world: its probes run on the physics thread
function acoustics_cpu.New(budget, defer_probes)
	local default = acoustics.DEFAULT_MATERIAL
	return setmetatable(
		{
			DeferProbes = defer_probes,
			probes = {},
			done = {},
			material = acoustics.NewMaterial(
				default.absorption,
				default.scattering,
				default.density,
				default.surface_mass,
				default.rain,
				default.wind
			),
			budget = budget or
				{
					rays = 16,
					bounces = 4,
					samples = 16,
					sources = 3,
					fresnel = 1,
					reflection_sources = 1,
				},
		},
		META
	)
end

return acoustics_cpu
