local npc_motor = import("lua/npc_motor.lua")
local hop = {Flat = true, Holds = true, CruiseFraction = 0}
local GRAVITY = 10
local MIN_REST_TIME = 2
local MAX_REST_TIME = 7
local SPAWN_HEIGHT = 5
local STEP_HEIGHT = 0.5
hop.Paths, hop.StepHeight, hop.DropHeight = true, STEP_HEIGHT, 1.5
local OBSTACLE_RETRIES = 4
local AIM_JITTER = 0.4

local function land(agent, definition)
	agent.on_ground = true
	agent.speed = 0
	agent.vx, agent.vy, agent.vz = 0, 0, 0
	agent.hop_wait = math.randomf(MIN_REST_TIME, MAX_REST_TIME)
	npc_motor.PlayIdle(agent, definition)
end

function hop.Place(definition, origin, radius)
	local angle = math.randomf(0, math.pi * 2)
	local distance = math.sqrt(math.random()) * radius
	local x, z = origin.x + math.cos(angle) * distance, origin.z + math.sin(angle) * distance
	local y = npc_motor.FindGround(x, origin.y + SPAWN_HEIGHT, z, SPAWN_HEIGHT * 2)

	if not y then return end

	return x, y, z
end

function hop.Init(agent, definition)
	land(agent, definition)
	agent.hop_wait = math.randomf(0, MAX_REST_TIME)
end

local function jump(agent, definition)
	local hx, hz = agent.ax, agent.az
	local length = math.sqrt(hx * hx + hz * hz)

	if length < 0.0001 then hx, hz, length = agent.hx, agent.hz, 1 end

	hx, hz = hx / length + math.randomf(-AIM_JITTER, AIM_JITTER),
	hz / length + math.randomf(-AIM_JITTER, AIM_JITTER)

	for _ = 1, OBSTACLE_RETRIES do
		if
			not definition.ObstacleAvoidance or
			not npc_motor.TraceAhead(agent.x, agent.y + definition.Size.y, agent.z, hx, 0, hz, definition.Size.z * 5)
		then
			break
		end

		local angle = math.randomf(0, math.pi * 2)
		hx, hz = math.cos(angle), math.sin(angle)
	end

	local up = 0.5 + math.randomf(0, 0.6)
	length = math.sqrt(hx * hx + up * up + hz * hz)
	local speed = math.lerp(
		agent.Fear,
		math.randomf(definition.MinSpeed, definition.MaxSpeed),
		definition.MaxSpeed
	)
	agent.vx, agent.vy, agent.vz = hx / length * speed, up / length * speed, hz / length * speed
	local horizontal = math.sqrt(hx * hx + hz * hz)
	agent.hx, agent.hy, agent.hz = hx / horizontal, 0, hz / horizontal
	agent.speed = speed
	agent.on_ground = false
	npc_motor.Play(agent, definition.WalkClip, definition.AnimSpeed, false)
end

function hop.Step(agent, definition, dt)
	if agent.on_ground then
		agent.hop_wait = agent.hop_wait - dt
		agent.pausing = agent.hop_wait > 0

		if
			agent.Mood == "afraid" or
			(
				agent.hop_wait <= 0 and
				not agent.resting
			)
		then
			jump(agent, definition)
		end

		return
	end

	local x, y, z = agent.x, agent.y, agent.z
	agent.vy = agent.vy - GRAVITY * dt
	local nx, ny, nz = x + agent.vx * dt, y + agent.vy * dt, z + agent.vz * dt

	if
		npc_motor.TraceAhead(
			x,
			y + definition.Size.y,
			z,
			agent.vx,
			0,
			agent.vz,
			math.sqrt(agent.vx * agent.vx + agent.vz * agent.vz) * dt + definition.Size.z * 0.5
		)
	then
		nx, nz = x, z
		agent.vx, agent.vz = 0, 0
	end

	local ground = npc_motor.FindGround(nx, math.max(y, ny) + STEP_HEIGHT, nz, STEP_HEIGHT + math.max(y - ny, 0) + 1)
	agent.x, agent.y, agent.z = nx, ny, nz

	if ground and ny <= ground then
		agent.y = ground
		land(agent, definition)
	elseif not ground and ny < y - 50 then
		agent.x, agent.y, agent.z = x, y, z
		land(agent, definition)
	end

	npc_motor.SetPose(agent, 0)
end

return npc_motor.Register("hop", hop)
