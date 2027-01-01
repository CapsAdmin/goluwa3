local ffi = require("ffi")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local render = import("goluwa/render/render.lua")
local fluid = import("goluwa/physics/fluid.lua")
local RigidBody = import("goluwa/physics/rigid_body.lua")
local buoyancy = import("goluwa/physics/buoyancy.lua")
-- Rigid bodies disturbing the water. Where a body enters, leaves, bobs in or moves along the surface, a source is put on the
-- water and the surface around it rings as deep water does after an initial hump (Cauchy-Poisson): long waves run ahead of
-- short ones, and the source's size takes away the waves shorter than it. A body moving along the surface leaves a source
-- behind every little while, and their rings add up to its wake. How much water a source stands for is the volume the body
-- pushed aside, and a few percent of its kinetic energy for a slam. Fast entries also throw a crown of drops and a jet, and
-- foam where the water was broken up, through the ocean's own spray and foam.
local impacts = {}
-- sources live in a ring buffer, four float4 each: (x, surface y, z, start time), (volume, radius, ocean, foam),
-- (velocity x, y, z, spray), (the water's bounds: min x, min z, max x, max z; the ocean's are everywhere)
local MAX = 128
local STRIDE = 4
local FLOATS = STRIDE * 4
local LIFE = 14
-- a moving body leaves a source behind this often at most, seconds, and after travelling half its size
local INTERVAL = 0.1
-- share of an entry's kinetic energy that goes into waves
local WAVE_ENERGY = 0.05
local WATER_DENSITY = 1000
local G = 9.81
impacts.MAX = MAX
impacts.STRIDE = STRIDE
impacts.LIFE = LIFE
local buffer
local data
local next_slot = 0
local slot_times = {}
local start_time = system.GetGameTime()
local states = setmetatable({}, {__mode = "k"})
local listeners = {}

local function now()
	return system.GetGameTime() - start_time
end

local function get_data()
	if data then return data end

	if not render.IsInitialized() then return end

	buffer = render.CreateBuffer{
		byte_size = MAX * FLOATS * 4,
		buffer_usage = {"storage_buffer", "shader_device_address"},
		memory_property = {"host_visible", "host_coherent"},
		label = "water impacts",
	}
	data = ffi.cast("float *", buffer:Map())
	ffi.fill(data, MAX * FLOATS * 4)
	return data
end

function impacts.GetBuffer()
	get_data()
	return buffer
end

-- puts a source on the water. volume in cubic metres (negative pulls the surface down), radius of what made it, foam and
-- spray in 0 .. a few, velocity the body's. kind says what made it, for listeners (sounds): "slam" (a body entering), "leave",
-- "wake" (a body moving along or bobbing), "bullet", "blast", "step", "blade", or anything else
function impacts.Add(x, y, z, volume, radius, ocean, foam, spray, vx, vy, vz, kind)
	local d = get_data()
	local info = {
		kind = kind or "slam",
		x = x,
		y = y,
		z = z,
		volume = volume,
		radius = radius,
		ocean = ocean,
		foam = foam or 0,
		spray = spray or 0,
		vx = vx or 0,
		vy = vy or 0,
		vz = vz or 0,
	}
	local min_x, min_z, max_x, max_z = impacts.GetBounds(x, y, z)

	for _, listener in ipairs(listeners) do
		listener(info)
	end

	impacts.ThrowClumps(info)

	if not d then return end

	local o = next_slot * FLOATS
	slot_times[next_slot] = now()
	next_slot = (next_slot + 1) % MAX
	d[o + 0], d[o + 1], d[o + 2], d[o + 3] = x, y, z, now()
	d[o + 4], d[o + 5], d[o + 6], d[o + 7] = volume, math.max(radius, 0.02), ocean and 1 or 0, foam or 0
	d[o + 8], d[o + 9], d[o + 10], d[o + 11] = vx or 0, vy or 0, vz or 0, spray or 0
	d[o + 12], d[o + 13], d[o + 14], d[o + 15] = min_x, min_z, max_x, max_z
end

-- called with every source as it is made (sounds, tests); returns a function that removes it
function impacts.AddListener(callback)
	list.insert(listeners, callback)
	return function()
		for i, other in ipairs(listeners) do
			if other == callback then
				list.remove(listeners, i)
				return
			end
		end
	end
end

function impacts.Clear()
	if data then ffi.fill(data, MAX * FLOATS * 4) end

	slot_times = {}
end

-- the clock the sources are timed by, and the slot written last
function impacts.GetClock()
	return now(), (next_slot - 1) % MAX
end

-- how many of the newest slots are young enough to still be throwing drops
function impacts.GetSprayCount(seconds)
	local time = now()
	local count = 0

	for i = 1, MAX do
		local at = slot_times[(next_slot - i) % MAX]

		if not at or time - at > seconds then break end

		count = i
	end

	return count
end

-- whether any source of the last seconds throws drops
function impacts.IsSpraying(seconds)
	local time = now()
	local d = get_data()

	for i = 1, MAX do
		local slot = (next_slot - i) % MAX
		local at = slot_times[slot]

		if not at or time - at > seconds then break end

		if d[slot * FLOATS + 11] > 0 then return true end
	end

	return false
end

-- how many of the newest slots still ring
function impacts.GetLiveCount()
	local time = now()
	local count = 0

	for i = 1, MAX do
		local at = slot_times[(next_slot - i) % MAX]

		if not at or time - at > LIFE then break end

		count = i
	end

	return count
end

function impacts.GetFields()
	return {
		{"impacts", "uint64_t"},
		{"impact_time", "float"},
		{"impact_newest", "int"},
		{"impact_count", "int"},
	}
end

function impacts.WriteBlock(self, block)
	get_data()
	local count = buffer and impacts.GetLiveCount() or 0
	block.impacts = count > 0 and buffer:GetDeviceAddress() or 0
	block.impact_time = now()
	block.impact_newest = (next_slot - 1) % MAX
	block.impact_count = count
end

-- the water surface over a point: its height and whether it is the ocean's, or nil where there is no water
local OCEAN_SAMPLE = {}

local function surface_at(x, y, z)
	local best_y, ocean, best_region
	local regions = fluid.regions

	for i = 1, #regions do
		local region = regions[i]
		local surface

		if region.ocean then
			surface = region.level + fluid.SampleOcean(x, z, 1, OCEAN_SAMPLE).height
		else
			local lx = x * region.m00 + y * region.m10 + z * region.m20 + region.m30
			local ly = x * region.m01 + y * region.m11 + z * region.m21 + region.m31
			local lz = x * region.m02 + y * region.m12 + z * region.m22 + region.m32

			if
				lx > -region.half_x and
				lx < region.half_x and
				lz > -region.half_z and
				lz < region.half_z and
				ly > -region.depth
			then
				surface = y - ly
			end
		end

		-- the water nearest above or below the body is the one it touches
		if surface and (not best_y or math.abs(surface - y) < math.abs(best_y - y)) then
			best_y, ocean, best_region = surface, region.ocean, region
		end
	end

	return best_y, ocean, best_region
end

local EVERYWHERE = 1e9

-- the water's extent around a point on it, as world x and z bounds: a water volume's top (the box around its corners when
-- it is turned), the ocean's everywhere
function impacts.GetBounds(x, y, z)
	local _, ocean, region = surface_at(x, y, z)

	if not region or ocean or not region.min_x then
		return -EVERYWHERE, -EVERYWHERE, EVERYWHERE, EVERYWHERE
	end

	return region.min_x, region.min_z, region.max_x, region.max_z
end

impacts.SurfaceAt = surface_at

-- where a straight path from a to b first crosses a water surface: x, y, z on the surface, whether it goes in (from the
-- air) and the water's ocean flag, or nil. Samples every step meters and bisects the crossing
function impacts.FindCrossing(ax, ay, az, bx, by, bz, step)
	if not fluid.HasRegions() then return end

	local dx, dy, dz = bx - ax, by - ay, bz - az
	local length = math.sqrt(dx * dx + dy * dy + dz * dz)

	if length < 1e-6 then return end

	step = step or 0.5
	local count = math.max(math.ceil(length / step), 1)
	local before = fluid.GetDepth(ax, ay, az) or -1
	local inside = before > 0

	for i = 1, count do
		local t = i / count
		local depth = fluid.GetDepth(ax + dx * t, ay + dy * t, az + dz * t) or -1

		if (depth > 0) ~= inside then
			local low, high = (i - 1) / count, t

			for _ = 1, 12 do
				local mid = (low + high) * 0.5
				local d = fluid.GetDepth(ax + dx * mid, ay + dy * mid, az + dz * mid) or -1

				if (d > 0) == inside then low = mid else high = mid end
			end

			local x, y, z = ax + dx * high, ay + dy * high, az + dz * high
			local surface_y, ocean = surface_at(x, y, z)
			return x, surface_y or y, z, not inside, ocean
		end
	end
end

local function get_state(body)
	local state = states[body]

	if state then return state end

	local ok, cells = pcall(buoyancy.BuildCells, body)

	if not ok or not cells or not (cells.total_volume > 0) then return end

	local volume = cells.total_volume
	state = {
		volume = volume,
		-- half the width of the body where the water meets it
		radius = math.clamp(volume ^ (1 / 3) * 0.6, 0.03, 6),
		fraction = 0,
		pending = 0,
		-- what a slam already sent out for the plunge that follows it, and until when it is still settling
		credit = 0,
		settle_until = -math.huge,
		last_time = -math.huge,
		last_x = 0,
		last_z = 0,
		wet = false,
	}
	states[body] = state
	return state
end

-- how long after a slam a body's bobbing is mostly the slam ringing down, seconds for a body a bit over half a metre
-- wide, and how much of it then still goes out as rings of its own
local SETTLE = 1.5
local SETTLE_SHARE = 0.3

-- the volume a source must stand for to hold energy as a hump of radius a: E = rho g V^2 / (2 pi a^2)
local function volume_for_energy(energy, radius)
	return math.sqrt(math.max(energy, 0) * 2 * math.pi * radius * radius / (WATER_DENSITY * G))
end

impacts.VolumeForEnergy = volume_for_energy
impacts.WAVE_ENERGY = WAVE_ENERGY

local function update_body(body, time)
	if body.InverseMass == 0 then return end

	local fraction = body.SubmergedFraction or 0
	local state = states[body]

	if fraction <= 0 and not (state and state.wet) then return end

	state = state or get_state(body)

	if not state then return end

	local position = body.Position
	local px, py, pz = position.x, position.y, position.z
	local surface_y, ocean = surface_at(px, py, pz)

	if not surface_y then
		state.wet = false
		state.fraction = 0
		return
	end

	local velocity = body.Velocity
	local vx, vy, vz = velocity.x, velocity.y, velocity.z
	local a = state.radius
	local changed = (fraction - state.fraction) * state.volume

	-- the slam stood for the whole plunge: the water it goes on pushing aside going under is already in its ring
	if changed > 0 and state.credit > 0 then
		local taken = math.min(changed, state.credit)
		state.credit = state.credit - taken
		changed = changed - taken
	end

	state.pending = state.pending + changed
	local entered = state.fraction <= 0 and fraction > 0
	local left = state.fraction > 0 and fraction <= 0
	state.fraction = fraction
	state.wet = fraction > 0

	if entered then
		-- a slam: the water it pushes aside and a share of its energy into rings, a crown of drops and white water
		local mass = 1 / body.InverseMass
		local down = math.max(-vy, 0)
		local speed = math.sqrt(vx * vx + vy * vy + vz * vz)
		local energy = 0.5 * mass * down * down * WAVE_ENERGY
		-- a body coming down fast goes on under, about as deep as it floats and more the faster it came: all of that is
		-- pushed aside at once, so it goes out in this ring, not in the bobbing after it
		local floats = math.clamp(mass / (WATER_DENSITY * state.volume), 0, 1)
		local hard = math.clamp((down - 1) / 2, 0, 1)
		local plunge = state.volume * math.clamp(floats + down / 4, 0, 1) * hard * hard * (3 - 2 * hard)
		local volume = math.sqrt((state.pending + plunge) ^ 2 + volume_for_energy(energy, a) ^ 2)
		state.credit = plunge

		-- the bobbing it is left with afterwards is the slam ringing down, sent out weaker
		if plunge > 0 then
			state.settle_until = math.max(state.settle_until, time + SETTLE * math.sqrt(a / 0.3))
		end

		-- drops come off once the water is hit faster than it can get out of the way
		local spray = math.clamp((down - 1) / 4, 0, 3) * math.clamp(a / 0.3, 0.3, 3)
		local foam = math.clamp(down / 3, 0, 3)
		impacts.Add(px, surface_y, pz, volume, a, ocean, foam, spray, vx, vy, vz, "slam")
		state.pending = 0
		state.last_time, state.last_x, state.last_z = time, px, pz
		return
	end

	if left then
		state.credit = 0
		-- what it lifts out falls back: a hollow filling in, and drips
		impacts.Add(px, surface_y, pz, state.pending, a, ocean, 0, 0, vx, vy, vz, "leave")
		state.pending = 0
		state.last_time, state.last_x, state.last_z = time, px, pz
		return
	end

	-- deep under, it no longer touches the surface
	if fraction >= 0.999 and py - surface_y < -a * 2 then
		state.pending = 0
		return
	end

	local dt = time - state.last_time

	if dt < INTERVAL then return end

	local dx, dz = px - state.last_x, pz - state.last_z
	local moved = math.sqrt(dx * dx + dz * dz)
	local horizontal = math.sqrt(vx * vx + vz * vz)
	-- what it sweeps aside crossing the surface since the last source, through its draft
	local draft = math.min(fraction, 1 - fraction * 0.5) * 2 * a
	local wake = 0.35 * 2 * a * draft * math.min(moved, horizontal * dt + 0.01)
	local volume = state.pending + wake

	if time < state.settle_until then
		volume = state.pending * SETTLE_SHARE + wake
	end

	-- riding the swell it goes up and down with the water and sends out next to nothing, only bobbing against it does
	if
		math.abs(volume) < 2e-4 * a or
		(
			moved < a * 0.5 and
			(
				dt < INTERVAL * 3 or
				math.abs(state.pending) < 0.08 * state.volume
			)
		)
	then
		return
	end

	-- a hull pushed fast enough piles water at its bow and churns it behind
	local foam = math.clamp((horizontal - 1.5) / 4, 0, 1.5)
	local spray = math.clamp((horizontal - 3) / 6, 0, 1) * math.clamp(a / 0.3, 0.3, 2) * 0.5
	impacts.Add(px, surface_y, pz, volume, a, ocean, foam, spray, vx, vy, vz, "wake")
	state.pending = 0
	state.last_time, state.last_x, state.last_z = time, px, pz
end

-- A strong splash also throws a few clumps of water followed here, on the cpu: where one comes down on the water (the
-- real surface, waves and all) it splashes in turn, a little ring and a plink of its own. The drops drawn on the gpu are
-- the thousands of small ones; these are the few big enough to be heard and seen landing
local CLUMP_SPRAY = 1
local MAX_CLUMPS = 256
local CLUMP_LIFE = 8
-- the crown the drops are thrown in (surf_spray.lua's water_splash_drops): over this long, slowed as they are
local CROWN_TIME = 0.2
local DRAG_MIN, DRAG_MAX = 0.3, 1.4
local clumps = {}
local last_clump_time

local function lerp(a, b, t)
	return a + (b - a) * t
end

-- a few of the crown's coarsest drops, thrown as the gpu throws them, so they come down where those do
function impacts.ThrowClumps(info)
	if info.kind == "drop" or info.spray < CLUMP_SPRAY or #clumps >= MAX_CLUMPS then
		return
	end

	local a = info.radius
	local scale = math.clamp(math.sqrt(a / 0.3), 0.6, 1.6)
	local count = math.min(math.floor(2 + 3 * info.spray * scale), 24, MAX_CLUMPS - #clumps)
	local down = math.max(-info.vy, 0)
	local drift_x, drift_z = info.vx, info.vz
	local drift = math.sqrt(drift_x * drift_x + drift_z * drift_z)
	local heading_x, heading_z = 0, 0

	if drift > 0.5 then heading_x, heading_z = drift_x / drift, drift_z / drift end

	for _ = 1, count do
		local angle = math.random() * math.pi * 2
		local out_x, out_z = math.cos(angle), math.sin(angle)
		local delay = math.random() * CROWN_TIME
		local early = 1 - delay / CROWN_TIME
		local speed = (down + drift * 0.5) * lerp(0.25, 0.85, math.random()) * lerp(0.6, 1, early) + 0.6
		local elevation = lerp(0.75, 1.25, math.random())
		local bias = 1 + (out_x * heading_x + out_z * heading_z) * 0.6
		local place = a * lerp(0.9, 1.3, math.random())
		local flat = speed * math.cos(elevation) * bias
		-- the coarsest of the drops: a centimetre or a few
		local big = lerp(0.7, 1, math.random())
		list.insert(
			clumps,
			{
				x = info.x + out_x * place,
				y = info.y + 0.02,
				z = info.z + out_z * place,
				vx = out_x * flat + drift_x * 0.3,
				vy = speed * math.sin(elevation) * bias,
				vz = out_z * flat + drift_z * 0.3,
				radius = (0.005 + 0.012 * big + 0.045 * big ^ 6) * scale * 0.5,
				drag = lerp(DRAG_MIN, DRAG_MAX, math.random()),
				delay = delay,
				from_y = info.y,
				age = 0,
			}
		)
	end
end

local function update_clumps(time)
	local dt = last_clump_time and math.clamp(time - last_clump_time, 0, 0.1) or 0
	last_clump_time = time

	if dt <= 0 or not clumps[1] then return end

	for i = #clumps, 1, -1 do
		local c = clumps[i]

		if c.delay > 0 then
			c.delay = c.delay - dt

			goto continue
		end

		local drag = math.exp(-c.drag * dt)
		c.vy = c.vy - G * dt
		c.vx, c.vy, c.vz = c.vx * drag, c.vy * drag, c.vz * drag
		c.x, c.y, c.z = c.x + c.vx * dt, c.y + c.vy * dt, c.z + c.vz * dt
		c.age = c.age + dt
		local landed = false

		if c.vy < 0 then
			local depth = fluid.GetDepth(c.x, c.y, c.z)

			if depth and depth > 0 then
				local surface_y, ocean = surface_at(c.x, c.y, c.z)
				local r = c.radius
				local mass = WATER_DENSITY * 4 / 3 * math.pi * r * r * r
				local speed_sq = c.vx * c.vx + c.vy * c.vy + c.vz * c.vz
				local volume = mass / WATER_DENSITY + volume_for_energy(0.5 * mass * speed_sq * WAVE_ENERGY, r)
				impacts.Add(
					c.x,
					surface_y or c.y + depth,
					c.z,
					volume,
					r,
					ocean,
					0,
					math.clamp((-c.vy - 2) / 6, 0, 0.5),
					c.vx,
					c.vy,
					c.vz,
					"drop"
				)
				landed = true
			end
		end

		if landed or c.age > CLUMP_LIFE or c.y < c.from_y - 30 then
			list.remove(clumps, i)
		end

		::continue::
	end
end

function impacts.GetClumpCount()
	return #clumps
end

-- time in seconds, the impacts' own clock unless given (tests stepping physics by hand)
function impacts.Update(time)
	time = time or now()
	update_clumps(time)

	if not fluid.HasRegions() then return end

	for _, body in ipairs(RigidBody.GetMovableBodies()) do
		if body.Awake ~= false or (states[body] and states[body].wet) then
			update_body(body, time)
		end
	end
end

event.AddListener("Update", "water_impacts", function()
	impacts.Update()
end)

-- the deep water ring of a source, for shaders: height, slope and how steep its crests are at a point. lowpass is a length
-- below which waves are left out (a texel), highpass one above which they are left out to something else, or 0
function impacts.GetGLSL(block_name)
	return (
		[[
		struct WaterImpacts_t { float4 c[]; }; typealias WaterImpacts = Ptr<WaterImpacts_t>;

		static const float IMPACT_LIFE = ]] .. LIFE .. [[.0;
		static const float IMPACT_G = 9.81;

		// short waves lose their energy to the water's turbulence and the wind's ripples long before viscosity would take it,
		// m^2/s: the trailing ripples of a ring die out within seconds and the long waves carry on
		static const float IMPACT_EDDY_VISCOSITY = 1e-3;

		// sums the rings of every source over a point. ocean picks the sources on the sea, otherwise those within reach of
		// surface_y. band: waves shorter than band.x are left out, and when band.y > 0 those resolved by a texel of band.y.
		// Where band.y > 0 or for water volumes the point is drawn per pixel and gets the fine detail too: the churned water a
		// slam leaves and the pocks of its drops falling back
		float water_impacts(float2 xz, bool ocean, float surface_y, float2 band, out float2 slope, out float crest) {
			slope = float2(0.0);
			crest = 0.0;
			if ($B.impacts == 0) return 0.0;
			float height = 0.0;
			bool fine = (band.y > 0.0 || !ocean) && band.x < 0.15;

			for (int n = 0; n < $B.impact_count; n++) {
				int i = ($B.impact_newest - n + ]] .. MAX .. [[) % ]] .. MAX .. [[;
				float4 c0 = WaterImpacts($B.impacts).c[i * ]] .. STRIDE .. [[];
				float4 c1 = WaterImpacts($B.impacts).c[i * ]] .. STRIDE .. [[ + 1];
				float t = $B.impact_time - c0.w;
				if (c1.x == 0.0 || t <= 0.0 || t > IMPACT_LIFE) continue;
				if ((c1.z > 0.5) != ocean) continue;
				if (!ocean && abs(c0.y - surface_y) > 0.5) continue;

				float a = c1.y;
				float4 c2 = WaterImpacts($B.impacts).c[i * ]] .. STRIDE .. [[ + 2];
				float drift = length(c2.xz);
				float2 heading = drift > 0.05 ? c2.xz / drift : float2(0.0);
				// how slanted it came down: straight down sends out evenly, a glancing hit drives the water on ahead along its path,
				// so its rings are centred further along and run out strongest that way. What only moves along (a wake) has none
				float slant = drift / max(length(c2.xyz), 1e-3) * smoothstep(0.5, 2.0, -c2.y);
				float2 centre = c0.xz + heading * slant * a * 3.0 * (1.0 - exp(-2.0 * t));
				float2 d = xz - centre;
				float r = length(d);
				// the waves about as long as the source run out at about sqrt(g a), longer ones carry little
				if (r > 1.6 * t * sqrt(IMPACT_G * a) + 3.0 * a + 2.0 * a * slant + 0.4 * t) continue;

				float3 rnd = pcg3d_unorm(uint3(uint(i), asuint(c0.w), 977u));
				float2 dir = r > 1e-4 ? d / r : float2(0.0);
				// a body is no point and does not come down square: how much it sends out goes round the ring unevenly, and a
				// body moving along sends more ahead of itself
				float angle = atan2(d.y, d.x);
				float lobes = 1.0 + 0.4 * sin(angle + rnd.x * 6.2831853) + 0.25 * sin(2.0 * angle + rnd.y * 6.2831853) + 0.15 * sin(3.0 * angle + rnd.z * 6.2831853);
				// a slanted hit is mostly the way it went, little of the unevenness is left to show
				lobes = lerp(lobes, 1.0, 0.6 * slant);
				float ahead = max(0.6 * clamp(drift / 3.0, 0.0, 1.0), 1.8 * slant);
				lobes *= 1.0 + ahead * dot(dir, heading);
				lobes = max(lobes, 0.15);
				// the waves already on the water and the currents under them bend and delay a ring as it goes, more the further
				// it has gone, so its crests wander instead of staying circles
				float2 warp_p = xz * 0.21 + rnd.xy * 61.0;
				float warp = (value_noise2(warp_p) - 0.5) + (value_noise2(warp_p * 2.7 + 13.1) - 0.5) * 0.6;
				float re = max(r, 0.5 * a) * (1.0 + 0.2 * warp * smoothstep(0.0, 2.0 * a + 1.0, r));
				// the wavenumber that has arrived here by now, and its phase
				float k = IMPACT_G * t * t / (4.0 * re * re);
				float phase = IMPACT_G * t * t / (4.0 * re);
				// the far form holds once a few waves have passed; ahead of that the water has barely moved yet
				float filter = smoothstep(0.5, 4.0, phase) * exp(-0.25 * k * k * a * a - k * k * band.x * band.x - IMPACT_EDDY_VISCOSITY * k * k * t);
				if (band.y > 0.0) filter *= 1.0 - exp(-k * k * band.y * band.y);
				float fade = 1.0 - smoothstep(0.6 * IMPACT_LIFE, IMPACT_LIFE, t);
				float amplitude = c1.x * IMPACT_G * t * t / (2.828427 * 3.14159265 * re * re * re) * filter * fade * lobes;
				// the near field is no small wave: nothing much taller than the source is wide, though a hard slam (much spray)
				// heaps the water higher
				float tallest = 0.6 * a * (1.0 + 0.6 * min(c2.w, 3.0));
				amplitude = clamp(amplitude, -tallest, tallest);
				float s = sin(phase);
				height += amplitude * cos(phase);
				float steep = amplitude * k;
				slope += dir * clamp(steep * s, -0.9, 0.9);
				crest = max(crest, abs(steep));

				// The above is the far field, which takes a second or so to build. Before it, what a slam does to the water is
				// seen at once: the hollow the body punches with a rim heaped around it, the rim running out as the first crest,
				// and the middle springing back up as the hollow closes
				float h0 = min(c1.x / (3.14159265 * a * a) * 0.5, 0.8 * a) * (1.0 + 0.3 * min(c2.w, 2.0));
				float closes = 0.25 + 0.6 * sqrt(a);

				if (h0 > 1e-4 && t < closes * 4.0) {
					float open = smoothstep(0.0, 0.06, t) * (1.0 - smoothstep(0.3 * closes, closes, t));
					float u2 = r * r / (a * a);
					float hollow = -h0 * exp(-1.5 * u2) * open;
					float hollow_dr = 3.0 * r / (a * a) * -hollow;
					float spring = sin(3.14159265 * clamp((t - 0.6 * closes) / (1.4 * closes), 0.0, 1.0));
					float w = 0.7 * a;
					float column = 0.6 * h0 * exp(-r * r / (w * w)) * spring;
					float column_dr = -2.0 * r / (w * w) * column;
					// the first crest, from the rim outwards at about the speed of waves as long as the hollow is wide, spreading
					// thinner round its growing ring
					float front = 1.2 * a + 1.3 * sqrt(IMPACT_G * a) * t;
					float width = 0.45 * a + 0.2 * t;
					float x = (r - front) / width;
					float ring = 0.8 * h0 * sqrt(1.2 * a / front) * exp(-t / (closes + 1.0)) * smoothstep(0.0, 0.08, t) * lobes;
					float rim = ring * (exp(-x * x) - 0.45 * exp(-(x + 1.6) * (x + 1.6)));
					float rim_dr = ring * (-2.0 * x * exp(-x * x) + 0.9 * (x + 1.6) * exp(-(x + 1.6) * (x + 1.6))) / width;
					height += hollow + column + rim;
					float near = hollow_dr + column_dr + rim_dr;
					slope += dir * clamp(near, -0.9, 0.9);
					crest = max(crest, abs(near));
				}

				if (!fine) continue;

				float resolved = 1.0 - smoothstep(0.02, 0.08, band.x);
				if (resolved <= 0.0) continue;

				// where it went in the water boils for a while, pushed up from below in lumps that come and go
				if (c1.w > 0.0 && t < 4.0) {
					float reach = a * (1.3 + 1.2 * sqrt(t));
					float boil = min(c1.w, 2.0) * 0.18 * exp(-t / 1.3) * (1.0 - smoothstep(reach * 0.6, reach * 1.2, r));

					if (boil > 0.0) {
						float2 p = xz * 6.0 + rnd.yz * 37.0;
						float2 lumps = float2(value_noise2(p + float2(t * 1.7, -t * 0.9)), value_noise2(p * 1.9 + float2(5.2 - t * 1.3, 9.7 + t))) - 0.5;
						slope += lumps * boil * resolved;
					}
				}

				// the drops it threw come back down around it and each leaves a little ring of its own
				if (c2.w > 0.0 && t > 0.2 && t < 2.4) {
					float down = max(-c2.y, 0.0);
					float landing = a + 0.15 * down * down / IMPACT_G + 0.3;

					if (r < landing * 1.2) {
						float density = clamp(c2.w * 0.5, 0.0, 0.9) * (1.0 - smoothstep(landing * 0.7, landing * 1.2, r)) * smoothstep(0.6 * a, a, r);
						const float CELL = 0.1;
						float2 g = xz / CELL - 0.5;

						for (int j = 0; j < 4; j++) {
							float2 cell = floor(g) + float2(float(j & 1), float(j >> 1));
							float3 h = pcg3d_unorm(uint3(uint(int(cell.x) + 65536), uint(int(cell.y) + 65536), uint(i) * 7919u + asuint(c0.w)));
							if (h.z > density) continue;
							float landed = lerp(0.25, 1.5, frac(h.x * 7.13 + h.y * 3.71));
							float age = t - landed;
							if (age <= 0.0 || age > 0.6) continue;
							float2 dd = xz - (cell + 0.2 + 0.6 * h.xy) * CELL;
							float rr = length(dd);
							float x = rr - (0.2 * age + 0.005);
							// a bigger drop, a bigger ring, all of them faint and gone within a moment
							float ring = exp(-x * x * 2500.0) * exp(-age * 5.0) * lerp(0.4, 1.0, h.y);
							slope += (rr > 1e-4 ? dd / rr : float2(0.0)) * cos(x * 110.0) * ring * 0.15 * resolved;
						}
					}
				}
			}

			return height;
		}

		// white water a source leaves at a point: where it broke the surface, fading over decay seconds as it settles and spreads.
		// Fed to a foam history that keeps it, decay is short and this is what is made now; drawn as it is, it is how much is left
		float water_impact_foam(float2 xz, float decay, float window) {
			if ($B.impacts == 0) return 0.0;
			float foam = 0.0;

			for (int n = 0; n < $B.impact_count; n++) {
				int i = ($B.impact_newest - n + ]] .. MAX .. [[) % ]] .. MAX .. [[;
				float4 c0 = WaterImpacts($B.impacts).c[i * ]] .. STRIDE .. [[];
				float4 c1 = WaterImpacts($B.impacts).c[i * ]] .. STRIDE .. [[ + 1];
				float t = $B.impact_time - c0.w;
				if (c1.w <= 0.0 || t <= 0.0 || t > window || c1.z < 0.5) continue;
				float a = c1.y;
				// the broken water is pushed out with the first ring
				float reach = a * (1.2 + 1.5 * sqrt(t));
				float r = length(xz - c0.xz);
				if (r > reach * 1.3) continue;
				foam += c1.w * exp(-t / decay) * (1.0 - smoothstep(reach * 0.5, reach * 1.3, r));
			}

			return foam;
		}
	]]
	):gsub("%$B", block_name)
end

return impacts
