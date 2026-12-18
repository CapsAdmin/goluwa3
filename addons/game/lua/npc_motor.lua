local physics = import("goluwa/physics.lua")
local fluid = import("goluwa/physics/fluid.lua")
local perception = import("lua/npc_perception.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local npc_motor = {}
local DOWN = Vec3(0, -1, 0)
local GROUND_OPTIONS = {IgnoreRigidBodies = false}
local WATER_INTERVAL = 1
local SEEK_FORCE = 4
local SEEK_REACH = 1
npc_motor.MinGroundNormalY = 0.6
npc_motor.Motors = {}

-- a kinematic motor makes for a spot by steering at it, flat when the motor is, and is there within options.radius
function npc_motor.Seek(agent, definition, tx, ty, tz, options)
	local dx, dy, dz = tx - agent.x, agent.motor.Flat and 0 or ty - agent.y, tz - agent.z
	local distance = math.sqrt(dx * dx + dy * dy + dz * dz)

	if distance < (options and options.radius or SEEK_REACH) then
		return 0, 0, 0, true
	end

	agent.feel_reach = distance
	return dx / distance * SEEK_FORCE,
	dy / distance * SEEK_FORCE,
	dz / distance * SEEK_FORCE,
	false
end

-- a motor that Holds stands still while resting; the others keep moving
function npc_motor.Hold(agent, definition)
	agent.held = true
	agent.resting = true
	return 0, 0, 0
end

-- what a motor can do: Flat (moves on the ground plane), Holds (can stand still), Aquatic (lives in water, never
-- thirsty), Rests (pauses between walks), Physical (moves a dynamic body made by something else)
function npc_motor.Register(name, motor)
	motor.Seek = motor.Seek or npc_motor.Seek
	motor.Hold = motor.Hold or npc_motor.Hold
	npc_motor.Motors[name] = motor
	return motor
end

function npc_motor.Get(name)
	return assert(npc_motor.Motors[name], "unknown npc motor " .. name)
end

local function is_ground(entity)
	local body = entity.rigid_body
	return body ~= nil and (body.WorldGeometry or body:IsStatic())
end

-- world only traces skip props and are much cheaper on levels with many rigid bodies
function npc_motor.TraceDown(x, y, z, drop, world_only)
	if world_only then return physics.RayCast(Vec3(x, y, z), DOWN, drop) end

	return physics.RayCast(Vec3(x, y, z), DOWN, drop, nil, is_ground, GROUND_OPTIONS)
end

function npc_motor.FindGround(x, y, z, drop)
	local hit = npc_motor.TraceDown(x, y, z, drop)

	if not hit or hit.normal.y < npc_motor.MinGroundNormalY then return end

	return hit.position.y
end

function npc_motor.TraceAhead(x, y, z, dx, dy, dz, length, world_only)
	if world_only then
		return physics.RayCast(Vec3(x, y, z), Vec3(dx, dy, dz), length)
	end

	return physics.RayCast(Vec3(x, y, z), Vec3(dx, dy, dz), length, nil, is_ground, GROUND_OPTIONS)
end

function npc_motor.GetWaterLevelAt(x, y, z)
	local depth = fluid.HasRegions() and fluid.GetDepth(x, y, z)
	return depth and y + depth or nil
end

function npc_motor.GetWaterLevel(agent)
	local now = perception.Time

	if now >= agent.next_water then
		agent.next_water = now + WATER_INTERVAL * math.randomf(0.8, 1.2)
		agent.water_level = npc_motor.GetWaterLevelAt(agent.x, agent.y, agent.z)
	end

	return agent.water_level
end

function npc_motor.Play(agent, clip, rate, loop)
	local animator = agent.Owner.animator

	if not animator then return end

	if agent.clip ~= clip then
		agent.clip = clip
		animator:SetLoop(loop ~= false)
		animator:SetSequence(clip)
	end

	animator:SetSpeed(rate)
end

function npc_motor.PlayIdle(agent, definition)
	npc_motor.Play(agent, definition.IdleClips[math.random(#definition.IdleClips)], 1)
end

function npc_motor.GetClipRate(agent, definition)
	if definition.ClipSpeed then
		return math.min(agent.speed / definition.ClipSpeed, definition.MaxClipRate)
	end

	local range = math.max(definition.MaxSpeed - definition.MinSpeed, 0.0001)
	return math.min(
		((agent.speed - definition.MinSpeed) / range * 0.6 + 0.4) * definition.AnimSpeed,
		definition.MaxClipRate
	)
end

function npc_motor.SetPose(agent, roll)
	local transform = agent.Owner.transform
	transform:SetPosition(Vec3(agent.x, agent.y, agent.z))
	local direction = Vec3(agent.hx, agent.hy, agent.hz)
	local rotation = Quat():SetLookDirection(direction)

	if roll ~= 0 then rotation = QuatFromAxis(roll, direction) * rotation end

	transform:SetRotation(rotation)
end

-- for motors that move a dynamic body: the agent's position, velocity, speed and heading from its body
function npc_motor.SyncBody(agent)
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

function npc_motor.Integrate(agent, definition, ax, ay, az, dt, max_turn)
	agent.x = agent.x + agent.hx * agent.speed * dt
	agent.y = agent.y + agent.hy * agent.speed * dt
	agent.z = agent.z + agent.hz * agent.speed * dt
	local vx = agent.hx * agent.speed + ax * dt
	local vy = agent.hy * agent.speed + ay * dt
	local vz = agent.hz * agent.speed + az * dt
	local speed = math.sqrt(vx * vx + vy * vy + vz * vz)

	if speed > 0.0001 then
		local nx, ny, nz = vx / speed, vy / speed, vz / speed

		if max_turn then
			local angle = math.acos(math.clamp(agent.hx * nx + agent.hy * ny + agent.hz * nz, -1, 1))
			local step = max_turn * dt

			if angle > step then
				local t = step / angle
				nx, ny, nz = agent.hx + (nx - agent.hx) * t,
				agent.hy + (ny - agent.hy) * t,
				agent.hz + (nz - agent.hz) * t
				local length = math.sqrt(nx * nx + ny * ny + nz * nz)

				if length > 0.0001 then
					nx, ny, nz = nx / length, ny / length, nz / length
				else
					nx, ny, nz = -agent.hz, agent.hy, agent.hx
				end
			end
		end

		agent.hx, agent.hy, agent.hz = nx, ny, nz
	end

	agent.speed = math.clamp(speed, definition.MinSpeed, definition.MaxSpeed)
end

return npc_motor
