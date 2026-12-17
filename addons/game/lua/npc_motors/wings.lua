local physics = import("goluwa/physics.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local npc_motor = import("lua/npc_motor.lua")
local wings = {Physical = true, CruiseFraction = 0.5}
local GROUND_INTERVAL = 0.1
local GROUND_PROBE = 0.2
local GROUND_TRACE = {IgnoreRigidBodies = false}
local DOWN = Vec3(0, -1, 0)
local ACTIVE_LIFT = 0.2
local FLEE_LIFT = 1
local CARRY_LIFT_GAIN = 0.1
local CARRY_LIFT_LIMIT = 0.25
local CARRY_VERTICAL_DAMPING = 0.05
local impulse = Vec3()
local probe = Vec3()
local ignored

local function not_ignored(entity)
	return entity ~= ignored
end

function wings.Place(definition, origin, radius)
	return origin.x + math.randomf(-radius, radius),
	origin.y + math.randomf(definition.HeightMin, definition.HeightMax),
	origin.z + math.randomf(-radius, radius)
end

function wings.Init(agent, definition)
	agent.on_ground = false
	agent.ground_time = 0
	agent.radius = agent.radius or 0
	agent.power = agent.power or 1
end

function wings.Sync(agent)
	local body = agent.Owner.rigid_body

	if not body or not body:IsValid() then return false end

	local position = agent.Owner.transform:GetPosition()
	local velocity = body:GetVelocity()
	local speed = velocity:GetLength()
	agent.body = body
	agent.x, agent.y, agent.z = position.x, position.y, position.z
	agent.vx, agent.vy, agent.vz = velocity.x, velocity.y, velocity.z
	agent.speed = speed

	if speed > 0.05 then
		agent.hx, agent.hy, agent.hz = velocity.x / speed, velocity.y / speed, velocity.z / speed
	end

	return true
end

function wings.IsOnGround(agent, dt)
	agent.ground_time = agent.ground_time - dt

	if agent.ground_time > 0 then return agent.on_ground end

	agent.ground_time = GROUND_INTERVAL
	local carrying = agent.carrying
	ignored = carrying and carrying.Owner
	probe.x, probe.y, probe.z = agent.x, agent.y - agent.radius + 0.02, agent.z
	agent.on_ground = physics.RayCast(
			probe,
			DOWN,
			GROUND_PROBE * agent.power,
			agent.Owner,
			ignored and not_ignored,
			GROUND_TRACE
		) ~= nil
	ignored = nil
	return agent.on_ground
end

function wings.Step(agent, definition, dt)
	local body = agent.body
	local power = agent.power
	local carrying = agent.carrying
	local ax, ay, az = agent.ax * definition.Agility,
	agent.ay * definition.Agility,
	agent.az * definition.Agility
	local damping

	if wings.IsOnGround(agent, dt) and not carrying and agent.Mood == "calm" then
		local length = math.sqrt(ax * ax + az * az)
		local limit = definition.WalkAcceleration * power

		if length > limit then ax, az = ax / length * limit, az / length * limit end

		ay = 0
		damping = agent.speed < definition.StopSpeed * power and
			definition.StopDamping or
			definition.WalkDamping
	else
		local length = math.sqrt(ax * ax + ay * ay + az * az)
		local limit = definition.FlyAcceleration * power

		if length > limit then
			ax, ay, az = ax / length * limit, ay / length * limit, az / length * limit
		end

		local jitter = definition.FlyJitter
		ax = ax + math.randomf(-jitter, jitter)
		ay = ay + math.randomf(-jitter, jitter)
		az = az + math.randomf(-jitter, jitter)
		damping = definition.FlyDamping
		local lift = 0

		if carrying then
			local below = agent.hold_height - agent.y
			lift = 1 + math.clamp(below * CARRY_LIFT_GAIN, -CARRY_LIFT_LIMIT, CARRY_LIFT_LIMIT) - agent.vy * CARRY_VERTICAL_DAMPING
		elseif agent.Mood == "afraid" then
			lift = 1 + FLEE_LIFT
		elseif agent.Mood ~= "calm" then
			lift = 1 + ACTIVE_LIFT
		end

		if lift ~= 0 then
			local gravity = body:GetPhysics().Gravity
			ax, ay, az = ax - gravity.x * lift, ay - gravity.y * lift, az - gravity.z * lift
		end
	end

	local water = npc_motor.GetWaterLevel(agent)

	if water and agent.y - agent.radius < water then
		ay = ay + definition.WaterLift
	end

	local mass = body:GetMass()

	if carrying then mass = mass + carrying:GetMass() end

	local drag = mass * math.min(damping * dt, 1)
	impulse.x = ax * mass * dt - agent.vx * drag
	impulse.y = ay * mass * dt - agent.vy * drag
	impulse.z = az * mass * dt - agent.vz * drag
	body:ApplyImpulse(impulse)
end

return npc_motor.Register("wings", wings)
