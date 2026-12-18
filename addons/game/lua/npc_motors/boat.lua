local Vec3 = import("goluwa/structs/vec3.lua")
local npc_motor = import("lua/npc_motor.lua")
-- rows a floating dynamic body along the water surface: flat, only while afloat (no more than Draft above the water),
-- up to RowAcceleration times agent.power and held by RowDamping. Turning it to face where it goes is the body's own
local boat = {Physical = true, Flat = true, Aquatic = true, CruiseFraction = 0.4}
local impulse = Vec3()

function boat.Place(definition, origin, radius)
	return origin.x + math.randomf(-radius, radius),
	origin.y,
	origin.z + math.randomf(-radius, radius)
end

function boat.Init(agent)
	agent.power = agent.power or 1
end

boat.Sync = npc_motor.SyncBody

function boat.Step(agent, definition, dt)
	if agent.paused then return end

	local water = npc_motor.GetWaterLevel(agent)

	if not water or agent.y > water + definition.Draft then return end

	local ax, az = agent.ax, agent.az
	local length = math.sqrt(ax * ax + az * az)
	local limit = definition.RowAcceleration * agent.power

	if length > limit then
		local scale = limit / length
		ax, az = ax * scale, az * scale
	end

	local body = agent.body
	local mass = body:GetMass()
	local drag = mass * math.min(definition.RowDamping * dt, 1)
	impulse.x = ax * mass * dt - agent.vx * drag
	impulse.y = 0
	impulse.z = az * mass * dt - agent.vz * drag
	body:ApplyImpulse(impulse)
end

return npc_motor.Register("boat", boat)
