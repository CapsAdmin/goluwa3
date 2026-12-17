local Vec3 = import("goluwa/structs/vec3.lua")
local npc_motor = import("lua/npc_motor.lua")
-- flies a dynamic body, or every body of a ragdoll, with no gravity: it goes where the npc steers, up to
-- FlyAcceleration, and is held by FlyDamping. Once the npc dies it falls
local hover = {Physical = true, CruiseFraction = 0}
local impulse = Vec3()

function hover.Place(definition, origin, radius)
	return origin.x + math.randomf(-radius, radius),
	origin.y + math.randomf(definition.HeightMin, definition.HeightMax),
	origin.z + math.randomf(-radius, radius)
end

function hover.Init(agent)
	agent.power = agent.power or 1
end

hover.Sync = npc_motor.SyncBody

local function get_bodies(agent)
	local ragdoll = agent.Owner.source_ragdoll
	return ragdoll and ragdoll.bodies[1] and ragdoll.bodies or {agent.body}
end

function hover.Step(agent, definition, dt)
	if agent.paused then return end

	local ax, ay, az = agent.ax, agent.ay, agent.az
	local length = math.sqrt(ax * ax + ay * ay + az * az)
	local limit = definition.FlyAcceleration * agent.power

	if length > limit then
		local scale = limit / length
		ax, ay, az = ax * scale, ay * scale, az * scale
	end

	local damping = math.min(definition.FlyDamping * dt, 1)

	for _, body in ipairs(get_bodies(agent)) do
		if body.GravityScale ~= 0 then body:SetGravityScale(0) end

		local mass = body:GetMass()
		local velocity = body:GetVelocity()
		impulse.x = ax * mass * dt - velocity.x * mass * damping
		impulse.y = ay * mass * dt - velocity.y * mass * damping
		impulse.z = az * mass * dt - velocity.z * mass * damping
		body:ApplyImpulse(impulse)
	end
end

function hover.Release(agent)
	for _, body in ipairs(get_bodies(agent)) do
		if body:IsValid() then body:SetGravityScale(1) end
	end
end

return npc_motor.Register("hover", hover)
