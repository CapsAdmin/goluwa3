local event = import("goluwa/event.lua")
local physics = import("goluwa/physics.lua")
local fluid = import("goluwa/physics/fluid.lua")
local Health = import("lua/components/health.lua")
local spatial = import("goluwa/entities/spatial.lua")
local perception = {}
local NOISE_TIME = 3
local NOISE_RADIUS = 10
local SPLASH_INTERVAL = 0.25
local SPLASH_DEPTH = 1
local SPLASH_SPEED = 0.4
local SPLASH_LOUDEST = 3
local SPLASH_RADIUS = 30
local GUNSHOT_RADIUS = 60
local stamp
perception.Time = 0
local clocks = setmetatable({}, {__mode = "k"})

function perception.Advance(clock, dt)
	local time = (clocks[clock] or perception.Time) + dt
	clocks[clock] = time

	if time > perception.Time then perception.Time = time end
end

local next_splash = 0

-- anything alive moving through the water near its surface splashes, as loud as it is fast
local function listen_for_splashes()
	if perception.Time < next_splash then return end

	next_splash = perception.Time + SPLASH_INTERVAL

	for _, health in ipairs(Health.Instances) do
		local entity = health.Owner
		local body = entity.rigid_body

		if body and not health:IsDead() and entity.transform then
			local position = entity.transform:GetPosition()
			local depth = fluid.GetDepth(position.x, position.y, position.z)

			if depth and depth > 0 and depth < SPLASH_DEPTH then
				local speed = body:GetVelocity():GetLength()

				if speed > SPLASH_SPEED then
					perception.MakeNoise(
						position,
						SPLASH_RADIUS * math.min(speed / SPLASH_LOUDEST, 1),
						nil,
						entity,
						"splash",
						SPLASH_INTERVAL * 2
					)
				end
			end
		end
	end
end

function perception.Refresh()
	local step = physics.instance.StepIndex

	if stamp == step then return end

	stamp = step
	listen_for_splashes()
end

-- everything alive within radius of (x, z) at any height, as the entity and its x, y and z
function perception.Gather(x, z, radius)
	perception.Refresh()
	local items, found = spatial.Gather("health", x, z, radius)
	local count = 0

	for i = 1, found, 4 do
		local health = items[i]

		if not health:IsDead() then
			items[count + 1] = health.Owner
			items[count + 2] = items[i + 1]
			items[count + 3] = items[i + 2]
			items[count + 4] = items[i + 3]
			count = count + 4
		end
	end

	return items, count
end

do
	local NOISE_STRIDE = 9
	local noises = {}
	local noise_count = 0
	local serial = 0
	perception.NoiseStride = NOISE_STRIDE

	-- kind is what made it: "hurt", "death", "gunshot" or "splash"; each kind of npc reacts to kinds as it likes
	function perception.MakeNoise(position, radius, victim, attacker, kind, duration)
		local now = perception.Time
		local i = 1

		while i <= noise_count do
			if noises[i + 4] < now then
				for j = 0, NOISE_STRIDE - 1 do
					noises[i + j] = noises[noise_count - NOISE_STRIDE + 1 + j]
				end

				noise_count = noise_count - NOISE_STRIDE
			else
				i = i + NOISE_STRIDE
			end
		end

		serial = serial + 1
		noises[noise_count + 1] = position.x
		noises[noise_count + 2] = position.y
		noises[noise_count + 3] = position.z
		noises[noise_count + 4] = radius or NOISE_RADIUS
		noises[noise_count + 5] = now + (duration or NOISE_TIME)
		noises[noise_count + 6] = victim or false
		noises[noise_count + 7] = attacker or false
		noises[noise_count + 8] = kind or "hurt"
		noises[noise_count + 9] = serial
		noise_count = noise_count + NOISE_STRIDE
	end

	function perception.GetLastNoise()
		return serial
	end

	function perception.GetNoises()
		return noises, noise_count
	end
end

event.AddListener("WeaponFired", "npc_perception", function(_, shooter)
	perception.MakeNoise(shooter.transform:GetPosition(), GUNSHOT_RADIUS, nil, shooter, "gunshot")
end)

event.AddListener("HealthDamaged", "npc_perception", function(entity, _, _, info)
	perception.MakeNoise(entity.transform:GetPosition(), nil, entity, info.Attacker)
end)

event.AddListener("EntityKilled", "npc_perception", function(entity, info)
	perception.MakeNoise(entity.transform:GetPosition(), nil, entity, info and info.Attacker, "death")
end)

return perception
