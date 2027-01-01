local npc_motor = import("lua/npc_motor.lua")
local fly = {Medium = "air", CruiseFraction = 0.5}
local PROBE_INTERVAL = 0.2
local PROBE_DISTANCE = 10
local GROUND_INTERVAL = 0.5
local MAX_CLIMB = math.sin(math.pi / 4)
local BANK_RATE = 10
local ALTITUDE_CHANGE_RATE = 0.1

function fly.Place(definition, origin, radius)
	return origin.x + math.randomf(-radius, radius),
	origin.y + math.randomf(definition.HeightMin, definition.HeightMax),
	origin.z + math.randomf(-radius, radius)
end

function fly.Init(agent, definition)
	agent.speed = math.randomf(definition.MinSpeed, definition.MaxSpeed)
	agent.desired_height = math.randomf(definition.HeightMin, definition.HeightMax)
	agent.bank = 0
	agent.ground_y = -math.huge
	agent.ground_time = 0
	agent.probe_time = math.randomf(0, PROBE_INTERVAL)
	agent.ahead, agent.below = {}, {}
	agent.avoid_x, agent.avoid_y, agent.avoid_z = 0, 0, 0
end

function fly.Step(agent, definition, dt)
	if math.random() < dt * ALTITUDE_CHANGE_RATE then
		agent.desired_height = math.randomf(definition.HeightMin, definition.HeightMax)
	end

	local floor_y = math.max(agent.ground_y, agent.home_y)
	local height = agent.y - floor_y
	local dh = agent.desired_height - height
	local ax, ay, az = agent.ax, agent.ay, agent.az
	ay = ay + math.exp(-(dh * dh) / 9) * definition.KeepHeight * (dh > 0 and 1 or -1)

	if height < definition.HeightMin then
		local v = 1 - height / math.max(definition.HeightMin, 0.0001)
		ay = ay + v * v * definition.AvoidLand
	elseif height > definition.HeightMax then
		ay = ay - (height - definition.HeightMax) * 0.1
	else
		ay = ay - agent.hy * agent.hy * agent.hy * 100
	end

	if definition.ObstacleAvoidance then
		agent.probe_time = agent.probe_time - dt

		if agent.probe_time <= 0 then
			agent.probe_time = PROBE_INTERVAL
			npc_motor.AskAhead(
				agent.ahead,
				agent.x,
				agent.y,
				agent.z,
				agent.hx,
				agent.hy,
				agent.hz,
				PROBE_DISTANCE,
				true
			)
		end

		if agent.ahead.done then
			agent.ahead.done = false
			local hit = agent.ahead.result
			agent.avoid_x, agent.avoid_y, agent.avoid_z = 0, 0, 0

			if hit then
				local w = 1 - hit.distance / PROBE_DISTANCE
				w = w * w * definition.AvoidLand
				agent.avoid_x, agent.avoid_y, agent.avoid_z = hit.normal.x * w, hit.normal.y * w, hit.normal.z * w
			end
		end

		ax, ay, az = ax + agent.avoid_x, ay + agent.avoid_y, az + agent.avoid_z
	end

	npc_motor.Integrate(agent, definition, ax, ay, az, dt)

	if agent.hy > MAX_CLIMB then
		local horizontal = math.sqrt(agent.hx * agent.hx + agent.hz * agent.hz)
		local scale = math.cos(math.pi / 4) / math.max(horizontal, 0.0001)
		agent.hx, agent.hy, agent.hz = agent.hx * scale, MAX_CLIMB, agent.hz * scale
	end

	agent.ground_time = agent.ground_time - dt

	if agent.ground_time <= 0 then
		agent.ground_time = GROUND_INTERVAL
		npc_motor.AskDown(agent.below, agent.x, agent.y + 1, agent.z, definition.HeightMax * 2 + 50, true)
	end

	if agent.below.done then
		agent.below.done = false
		local hit = agent.below.result
		agent.ground_y = hit and hit.position.y or -math.huge
	end

	local floor = math.max(agent.ground_y, npc_motor.GetWaterLevel(agent) or -math.huge) - 0.2

	if agent.y < floor then agent.y = floor end

	local side_x, side_z = -agent.hz, agent.hx
	local side_length = math.sqrt(side_x * side_x + side_z * side_z)
	local accel_length = math.sqrt(ax * ax + az * az)
	local bank_target = 0

	if side_length > 0.0001 and accel_length > 0.0001 then
		bank_target = (ax * side_x + az * side_z) / (side_length * accel_length)
	end

	agent.bank = agent.bank + (bank_target - agent.bank) * math.min(dt * BANK_RATE, 1)
	npc_motor.Play(agent, definition.WalkClip, npc_motor.GetClipRate(agent, definition))
	npc_motor.SetPose(agent, -agent.bank * 0.5)
end

return npc_motor.Register("fly", fly)
