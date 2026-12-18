local Vec3 = import("goluwa/structs/vec3.lua")
local npc_motor = import("lua/npc_motor.lua")
local fins = {Physical = true, Aquatic = true, Medium = "water", CruiseFraction = 0.3}
local SURFACE_MARGIN = 0.3
local SURFACE_PUSH = 4
local force = Vec3()

function fins.Place(definition, origin, radius)
	return origin.x + math.randomf(-radius, radius),
	origin.y - math.randomf(0, radius),
	origin.z + math.randomf(-radius, radius)
end

function fins.Init(agent)
	agent.power = agent.power or 1
end

fins.Sync = npc_motor.SyncBody

-- swims only in water, by how it feels: wandering when calm, going for something when hungry or angry and fighting
-- its way out when afraid. The tuning is the definition's, or agent.tuning's when something sets it per npc
function fins.Step(agent, definition, dt)
	if agent.paused then return end

	local water = npc_motor.GetWaterLevel(agent)

	if not water or agent.y > water then return end

	local tuning = agent.tuning or definition
	local mood = agent.Mood
	local limit, damping

	if mood == "afraid" then
		limit, damping = tuning.FightAcceleration * agent.power, tuning.LinearDamping
	elseif mood == "calm" then
		limit, damping = tuning.IdleAcceleration, tuning.IdleDamping
	else
		limit, damping = tuning.BiteAcceleration, tuning.BiteDamping
	end

	local ax, ay, az = agent.ax, agent.ay * tuning.IdleVertical, agent.az

	if mood ~= "calm" then ay = agent.ay end

	local length = math.sqrt(ax * ax + ay * ay + az * az)

	if length > 0.0001 then
		local scale = limit / length
		ax, ay, az = ax * scale, ay * scale, az * scale
	end

	if agent.y > water - SURFACE_MARGIN then ay = ay - SURFACE_PUSH end

	local body = agent.body
	local mass = body:GetMass()
	local drag = mass * math.min(damping * dt, 1)
	force.x = ax * mass * dt - agent.vx * drag
	force.y = ay * mass * dt - agent.vy * drag
	force.z = az * mass * dt - agent.vz * drag
	body:ApplyImpulse(force)
end

return npc_motor.Register("fins", fins)
