local Vec3 = import("goluwa/structs/vec3.lua")
local npc_motor = import("lua/npc_motor.lua")
-- flies a dynamic body, or a ragdoll, with no gravity: it goes where the npc steers, up to FlyAcceleration, and is held
-- by FlyDamping. A ragdoll is pulled only by the parts whose bone names match a pattern in PullParts (as if dragged
-- by its head and hands), with the force that moves all of it, and its joints bring the rest; with no PullParts, or
-- none that match, every part is pushed. Once the npc dies it falls
local hover = {Physical = true, Medium = "air", CruiseFraction = 0}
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

-- the bodies the steering pulls, and how much more they are pulled for the mass that only follows them
local function get_pulled(agent, definition, bodies)
	if agent.pulled_from == bodies[#bodies] then
		return agent.pulled, agent.pull_scale
	end

	local ragdoll = agent.Owner.source_ragdoll
	local solids = ragdoll and ragdoll.ragdoll and ragdoll.ragdoll.solids
	local patterns = definition.PullParts
	local pulled = {}
	local total, pulled_mass = 0, 0

	for i, body in ipairs(bodies) do
		local name = solids and solids[i] and solids[i].name:lower()
		local mass = body:GetMass()
		total = total + mass

		if name and patterns then
			for _, pattern in ipairs(patterns) do
				if name:find(pattern, 1, true) then
					pulled[#pulled + 1] = body
					pulled_mass = pulled_mass + mass

					break
				end
			end
		end
	end

	if not pulled[1] then pulled, pulled_mass = bodies, total end

	agent.pulled_from = bodies[#bodies]
	agent.pulled = pulled
	agent.pull_scale = total / pulled_mass
	return pulled, agent.pull_scale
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
	local bodies = get_bodies(agent)

	for _, body in ipairs(bodies) do
		if body.GravityScale ~= 0 then body:SetGravityScale(0) end

		local mass = body:GetMass()
		local velocity = body:GetVelocity()
		impulse.x = -velocity.x * mass * damping
		impulse.y = -velocity.y * mass * damping
		impulse.z = -velocity.z * mass * damping
		body:ApplyImpulse(impulse)
	end

	local pulled, scale = get_pulled(agent, definition, bodies)

	for _, body in ipairs(pulled) do
		local mass = body:GetMass() * scale * dt
		impulse.x, impulse.y, impulse.z = ax * mass, ay * mass, az * mass
		body:ApplyImpulse(impulse)
	end
end

function hover.Release(agent)
	for _, body in ipairs(get_bodies(agent)) do
		if body:IsValid() then body:SetGravityScale(1) end
	end
end

return npc_motor.Register("hover", hover)
