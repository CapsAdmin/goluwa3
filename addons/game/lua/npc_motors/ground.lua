local fluid = import("goluwa/physics/fluid.lua")
local npc_motor = import("lua/npc_motor.lua")
local ground = {Flat = true, Rests = true, Holds = true, CruiseFraction = 0}
local OBSTACLE_FORCE = 100
local AVOID_DECAY = 10
local PROBE_INTERVAL = 0.1
local STEP_INTERVAL = 0.1
local STEP_HEIGHT = 0.4
local DROP_HEIGHT = 1.5
local SPAWN_HEIGHT = 5
ground.Paths, ground.StepHeight, ground.DropHeight = true, STEP_HEIGHT, DROP_HEIGHT

function ground.Place(definition, origin, radius)
	local angle = math.randomf(0, math.pi * 2)
	local distance = math.sqrt(math.random()) * radius
	local x, z = origin.x + math.cos(angle) * distance, origin.z + math.sin(angle) * distance
	local bottom = origin.y - SPAWN_HEIGHT
	local hit = npc_motor.TraceDown(x, origin.y + SPAWN_HEIGHT, z, SPAWN_HEIGHT * 2)

	-- look through roofs and shelves above the spawn point
	while hit and hit.position.y > origin.y + STEP_HEIGHT do
		local top = hit.position.y - 0.05
		hit = npc_motor.TraceDown(x, top, z, top - bottom)
	end

	if not hit or hit.normal.y < npc_motor.MinGroundNormalY then return end

	return x, hit.position.y, z
end

function ground.Init(agent)
	agent.avoid_x, agent.avoid_z = 0, 0
	agent.probe_time = math.randomf(0, PROBE_INTERVAL)
	agent.step_time = 0
	agent.ground_y = agent.y
	agent.ahead, agent.wall, agent.floor = {}, {}, {}
end

function ground.Step(agent, definition, dt)
	if agent.resting then
		if not agent.idling then
			agent.idling = true
			agent.speed = 0
			npc_motor.PlayIdle(agent, definition)
		end

		npc_motor.SetPose(agent, 0)
		return
	end

	if agent.idling then
		agent.idling = false
		agent.speed = definition.MinSpeed
	end

	local x, z = agent.x, agent.z
	local decay = math.exp(-dt * AVOID_DECAY)

	if definition.ObstacleAvoidance then
		agent.probe_time = agent.probe_time - dt

		if agent.probe_time <= 0 then
			agent.probe_time = PROBE_INTERVAL
			local reach = definition.Size.z
			local dx, dz = agent.hx * reach + math.randomf(-0.25, 0.25),
			agent.hz * reach + math.randomf(-0.25, 0.25)
			local length = math.sqrt(dx * dx + dz * dz)
			agent.ahead.length = length
			npc_motor.AskAhead(
				agent.ahead,
				x + agent.hx * reach * 0.5,
				agent.y + definition.Center.y,
				z + agent.hz * reach * 0.5,
				dx,
				0,
				dz,
				length
			)
		end

		if agent.ahead.done then
			agent.ahead.done = false
			local hit = agent.ahead.result

			if hit and hit.distance > 0 then
				local nx, nz = hit.normal.x, hit.normal.z
				local dot = agent.hx * nx + agent.hz * nz
				local weight = (1 - hit.distance / agent.ahead.length) * OBSTACLE_FORCE
				agent.avoid_x = agent.avoid_x + (agent.hx - 2 * dot * nx + nx) * weight
				agent.avoid_z = agent.avoid_z + (agent.hz - 2 * dot * nz + nz) * weight
			end
		end
	end

	local ax, az = agent.ax + agent.avoid_x, agent.az + agent.avoid_z
	agent.avoid_x, agent.avoid_z = agent.avoid_x * decay, agent.avoid_z * decay
	agent.step_time = agent.step_time - dt

	-- walls and ground are traced a step ahead, the step the agent covers until the next check
	if agent.step_time <= 0 then
		agent.step_time = STEP_INTERVAL
		local ahead = math.max(agent.speed, definition.MinSpeed) * STEP_INTERVAL
		npc_motor.AskAhead(
			agent.wall,
			x,
			agent.y + definition.Center.y,
			z,
			agent.hx,
			0,
			agent.hz,
			ahead + definition.Size.z * 0.5
		)
		agent.floor_x, agent.floor_z = x + agent.hx * ahead, z + agent.hz * ahead
		npc_motor.AskDown(
			agent.floor,
			agent.floor_x,
			agent.y + STEP_HEIGHT,
			agent.floor_z,
			STEP_HEIGHT + DROP_HEIGHT
		)
	end

	if agent.wall.done and agent.floor.done then
		agent.wall.done, agent.floor.done = false, false
		local hit = agent.floor.result
		local ground_y = not agent.wall.result and
			hit and
			hit.normal.y >= npc_motor.MinGroundNormalY and
			hit.position.y

		if
			ground_y and
			(
				not definition.AvoidWater or
				not fluid.HasRegions()
				or
				(
					fluid.GetDepth(agent.floor_x, ground_y + 0.05, agent.floor_z) or
					0
				) <= 0
			)
		then
			agent.ground_y = ground_y
		else
			agent.hx, agent.hz = -agent.hx, -agent.hz
			agent.ground_y = agent.y
		end
	end

	npc_motor.Integrate(agent, definition, ax, 0, az, dt, definition.TurnRate)
	agent.hy = 0
	agent.y = agent.y + (agent.ground_y - agent.y) * math.min(dt / (agent.step_time + dt), 1)
	npc_motor.Play(agent, definition.WalkClip, npc_motor.GetClipRate(agent, definition))
	npc_motor.SetPose(agent, 0)
end

return npc_motor.Register("ground", ground)
