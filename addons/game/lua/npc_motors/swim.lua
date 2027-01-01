local npc_motor = import("lua/npc_motor.lua")
local swim = {Aquatic = true, Medium = "water", CruiseFraction = 0.5}
local LOOK_AHEAD = 1
local PROBE_DISTANCE = 2
local OBSTACLE_WEIGHT = 10
local GROUND_INTERVAL = 0.3
local PROBE_INTERVAL = 0.25
local SURFACE_MARGIN = 0.2

function swim.Place(definition, origin, radius)
	local water = npc_motor.GetWaterLevelAt(origin.x, origin.y, origin.z)

	if not water then return end

	local x, z = origin.x + math.randomf(-radius, radius), origin.z + math.randomf(-radius, radius)
	local hit = npc_motor.TraceDown(x, water, z, water - origin.y + radius + definition.HeightMax, true)
	local bottom = hit and hit.position.y or origin.y - radius

	if bottom > water - SURFACE_MARGIN * 2 then return end

	return x, math.randomf(bottom + SURFACE_MARGIN, water - SURFACE_MARGIN), z
end

function swim.Init(agent, definition)
	agent.speed = math.randomf(definition.MinSpeed, definition.MaxSpeed)
	agent.ground_y = agent.y - definition.HeightMax
	agent.ground_time = 0
	agent.probe_time = math.randomf(0, PROBE_INTERVAL)
	agent.avoid_x, agent.avoid_y, agent.avoid_z = 0, 0, 0
	agent.ahead, agent.below = {}, {}
end

function swim.Step(agent, definition, dt)
	local accel = definition.RandomAccel
	local ax = agent.ax + math.randomf(-accel, accel)
	local ay = agent.ay + math.randomf(-accel, accel)
	local az = agent.az + math.randomf(-accel, accel)
	local water = npc_motor.GetWaterLevel(agent) or agent.y + 1

	if agent.y > water - 1 then
		local v = 1 - (water - agent.y)
		ay = ay - v * v * definition.AvoidLand
	end

	agent.ground_time = agent.ground_time - dt

	if agent.ground_time <= 0 then
		agent.ground_time = GROUND_INTERVAL
		npc_motor.AskDown(
			agent.below,
			agent.x,
			water,
			agent.z,
			water - agent.y + definition.HeightMax + 10,
			true
		)
	end

	if agent.below.done then
		agent.below.done = false
		local hit = agent.below.result
		agent.ground_y = hit and hit.position.y or agent.y - definition.HeightMax
	end

	local height = agent.y - agent.ground_y

	if height < definition.HeightMin then
		local v = 1 - height / (definition.HeightMin + 0.01)
		local w = v * v * definition.AvoidLand
		local brake = (agent.speed - 0.1) * w
		ax, ay, az = ax - agent.hx * brake, ay + w - agent.hy * brake, az - agent.hz * brake
	end

	if math.abs(agent.hy) > 0.5 then ay = ay - agent.hy * 0.8 end

	agent.probe_time = agent.probe_time - dt

	if agent.probe_time <= 0 then
		agent.probe_time = PROBE_INTERVAL
		agent.avoid_x, agent.avoid_y, agent.avoid_z = 0, 0, 0

		if definition.ObstacleAvoidance or agent.ground_y >= agent.y - LOOK_AHEAD then
			local dx = agent.hx * PROBE_DISTANCE + math.randomf(-0.8, 0.8)
			local dz = agent.hz * PROBE_DISTANCE + math.randomf(-0.8, 0.8)
			local dy = agent.hy * PROBE_DISTANCE
			local length = math.sqrt(dx * dx + dy * dy + dz * dz)
			agent.ahead.length = length
			npc_motor.AskAhead(agent.ahead, agent.x, agent.y, agent.z, dx, dy, dz, length, true)
		end
	end

	if agent.ahead.done then
		agent.ahead.done = false
		local hit = agent.ahead.result

		if hit and hit.distance > 0 then
			local n = hit.normal
			local dot = agent.hx * n.x + agent.hy * n.y + agent.hz * n.z
			local rx, ry, rz = agent.hx - 2 * dot * n.x, agent.hy - 2 * dot * n.y, agent.hz - 2 * dot * n.z
			local r = math.sqrt(rx * rx + ry * ry + rz * rz)
			local w = 1 - hit.distance / agent.ahead.length
			w = w * w * definition.AvoidLand * OBSTACLE_WEIGHT
			agent.avoid_x, agent.avoid_y, agent.avoid_z = (rx / r + n.x) * w, (ry / r + n.y) * 0.2 * w, (rz / r + n.z) * w
		end
	end

	npc_motor.Integrate(agent, definition, ax + agent.avoid_x, ay + agent.avoid_y, az + agent.avoid_z, dt)

	if agent.y > water - SURFACE_MARGIN then
		agent.y = water - SURFACE_MARGIN
	elseif agent.y < agent.ground_y + SURFACE_MARGIN then
		agent.y = agent.ground_y + SURFACE_MARGIN
	end

	npc_motor.Play(agent, definition.WalkClip, npc_motor.GetClipRate(agent, definition))
	npc_motor.SetPose(agent, 0)
end

return npc_motor.Register("swim", swim)
