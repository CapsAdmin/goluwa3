local system = import("goluwa/system.lua")
local physics = import("goluwa/physics.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local clouds = import("goluwa/render3d/sky/clouds.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
-- how much the light that falls into the eyes of somebody blinds them: 0 to 1, from the sun and the lamps in front of
-- the face that nothing is in the way of, against how bright it has lately been where they are. All in lux
local glare = {}
-- how often it is worked out
glare.Interval = 0.2
glare.MaxDistance = 15
glare.MaxLights = 3
-- how much of the sun comes from the sky as well, what is left of that under a roof, and the darkest it gets
glare.SkyShare = 0.12
glare.IndoorShare = 0.03
glare.Darkness = 3
-- how much of the light in the eyes they get used to, and the seconds that takes in the light and in the dark
glare.Adapted = 0.25
glare.LightTime = 6
glare.DarkTime = 20
-- light this many times what they are used to has them squint as hard as they can
glare.Strongest = 90
-- light from further to the side does not blind, and the brow is in the way of light from above
local SIDE_NONE, SIDE_FULL = math.cos(math.rad(70)), math.cos(math.rad(20))
local ABOVE_FULL, ABOVE_NONE = math.sin(math.rad(30)), math.sin(math.rad(62))
local WORTH_A_RAY = 0.05
local SUN_DISTANCE = 1000
local SKY_DISTANCE = 100
-- a lamp is inside of something: a housing, or the head of who holds it
local LAMP_GAP = 0.5
local UP = Vec3(0, 1, 0)
local OPTIONS = {IncludeRigidBodies = true}
local states = table.weak("k")
local direction, origin = Vec3(), Vec3()

-- how much of the light from a direction gets into eyes that look along g with u up
function glare.GetFacing(dx, dy, dz, gx, gy, gz, ux, uy, uz)
	local above = dx * ux + dy * uy + dz * uz
	return math.smoothstep(SIDE_NONE, SIDE_FULL, dx * gx + dy * gy + dz * gz) * (
			1 - math.smoothstep(ABOVE_FULL, ABOVE_NONE, above)
		)
end

-- 0 to 1 for light on eyes that are used to another amount of it
function glare.GetLevel(lux, used_to)
	return math.min(math.log(1 + lux / used_to) / math.log(1 + glare.Strongest), 1)
end

-- what is known of a light wherever it shines: {light, illuminance or candela, the place, the way back along its beam}
local gathered, gathered_count, gathered_time = {}, 0, -math.huge

local function gather()
	local now = system.GetElapsedTime()

	-- all that ask within this time share it
	if now - gathered_time < glare.Interval / 2 then return end

	gathered_time = now
	local count = 0

	for _, light in ipairs(render3d.GetLights()) do
		local kind = light.Type
		local sun = kind == "light_sun"
		local amount = sun and
			light.Lux * light.Color:GetLuminance() or
			(
				kind == "light_point" or
				kind == "light_spot"
			)
			and
			light.Lumen * light:GetInverseEmissionSolidAngle() or
			0

		if amount > 0 then
			local m = light.Owner.transform:GetWorldMatrix()
			local length = math.sqrt(m.m20 * m.m20 + m.m21 * m.m21 + m.m22 * m.m22)
			count = count + 1
			local entry = gathered[count] or {}
			gathered[count] = entry
			entry.light, entry.sun = light, sun
			entry.x, entry.y, entry.z = m.m30, m.m31, m.m32
			entry.bx, entry.by, entry.bz = m.m20 / length, m.m21 / length, m.m22 / length

			if sun then
				entry.amount = amount * clouds.GetMaxTransmittance(direction:Set(entry.bx, entry.by, entry.bz))
			else
				entry.amount = amount
				entry.range = light.Range > 0 and light.Range or math.huge
				entry.constant = light.SourceRadius ^ 2 + light.ConstantFalloff
				entry.linear, entry.quadratic = light.LinearFalloff, light.QuadraticFalloff
				entry.spot = kind == "light_spot"

				if entry.spot then
					entry.outer = math.cos(math.rad(light.OuterCone))
					entry.inner = math.cos(math.rad(light.InnerCone))
				end
			end
		end
	end

	for i = #gathered, count + 1, -1 do
		gathered[i] = nil
	end

	gathered_count = count
end

-- the illuminance of a light at a place, the direction to it and how far it is. 0 for less than is worth it
local function get_light(entry, x, y, z, least)
	if entry.sun then return entry.amount, entry.bx, entry.by, entry.bz, SUN_DISTANCE end

	local dx, dy, dz = entry.x - x, entry.y - y, entry.z - z
	local distance = math.sqrt(dx * dx + dy * dy + dz * dz)

	if distance < 1e-3 or distance > entry.range then return 0 end

	local lux = entry.amount / (entry.constant + entry.linear * distance + entry.quadratic * distance * distance)

	if lux <= least then return 0 end

	dx, dy, dz = dx / distance, dy / distance, dz / distance

	if entry.spot then
		lux = lux * math.smoothstep(entry.outer, entry.inner, dx * entry.bx + dy * entry.by + dz * entry.bz)
	end

	return lux, dx, dy, dz, distance
end

local function is_free(state, key, ignore, distance)
	local query = state.queries[key]

	if not query then
		query = {free = false}
		state.queries[key] = query
	end

	-- the answer to the one before, when the last has not come yet
	if query.done then query.free = query.result == nil end

	physics.QueueRayCast(query, origin, direction, distance, ignore, nil, OPTIONS)

	if query.done then query.free = query.result == nil end

	return query.free
end

local function brightest_first(a, b)
	return a.lux > b.lux
end

function glare.Measure(state, entity, x, y, z, gx, gy, gz, ux, uy, uz, dt)
	local found, count = state.found, 0
	local sky = 0
	local used_to = state.used_to or 0

	local least = math.max(used_to, glare.Darkness) * WORTH_A_RAY
	gather()

	for i = 1, gathered_count do
		local source = gathered[i]
		local lux, dx, dy, dz, distance = get_light(source, x, y, z, least)

		if lux > 0 then
			if source.sun then sky = sky + lux * glare.SkyShare end

			lux = lux * glare.GetFacing(dx, dy, dz, gx, gy, gz, ux, uy, uz)

			if lux > least then
				count = count + 1
				local entry = found[count] or {}
				found[count] = entry
				entry.light, entry.lux, entry.sun = source.light, lux, source.sun
				entry.x, entry.y, entry.z, entry.distance = dx, dy, dz, distance
			end
		end
	end

	for i = #found, count + 1, -1 do
		found[i] = nil
	end

	if count > glare.MaxLights then table.sort(found, brightest_first) end

	origin:Set(x, y, z)
	local direct = 0

	for i = 1, math.min(count, glare.MaxLights) do
		local entry = found[i]
		local reach = entry.sun and entry.distance or entry.distance - LAMP_GAP
		direction:Set(entry.x, entry.y, entry.z)

		if reach <= 0 or is_free(state, entry.light, entity, reach) then direct = direct + entry.lux end
	end

	if sky > 0 then
		direction:CopyFrom(UP)

		if not is_free(state, "sky", entity, SKY_DISTANCE) then sky = sky * glare.IndoorShare end
	end

	local target = glare.Darkness + sky + direct * glare.Adapted
	used_to = state.used_to or target
	-- in steps of how many times brighter, as eyes do
	local time = target > used_to and glare.LightTime or glare.DarkTime
	state.used_to = used_to * (target / used_to) ^ (1 - math.exp(-dt / time))
	state.lux = direct
	return glare.GetLevel(direct, used_to)
end

function glare.Get(entity, dt)
	local eyes = entity.eyes

	if not eyes then return 0 end

	local state = states[entity]

	if not state then
		state = {
			-- not all of them in the same frame
			time = math.random() * glare.Interval,
			level = 0,
			found = {},
			queries = table.weak("k"),
		}
		states[entity] = state
	end

	state.time = state.time + dt

	if state.time < glare.Interval then return state.level end

	local step = state.time
	state.time = 0
	local x, y, z, gx, gy, gz, ux, uy, uz = eyes:GetView()
	local camera = render3d.GetCamera():GetPosition()

	if
		not x or
		(
			camera.x - x
		) ^ 2 + (
			camera.y - y
		) ^ 2 + (
			camera.z - z
		) ^ 2 > glare.MaxDistance ^ 2
	then
		state.level = 0
		-- it looks like it has been there all along when somebody comes near
		state.used_to = nil
		return 0
	end

	state.level = glare.Measure(state, entity, x, y, z, gx, gy, gz, ux, uy, uz, step)
	return state.level
end

function glare.GetState(entity)
	return states[entity]
end

return glare
