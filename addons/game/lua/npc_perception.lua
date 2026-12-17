local event = import("goluwa/event.lua")
local physics = import("goluwa/physics.lua")
local Health = import("lua/components/health.lua")
local perception = {}
local CELL_SIZE = 8
local CELL_OFFSET = 32768
local NOISE_TIME = 3
local NOISE_RADIUS = 10
local cells = {}
local used_cells = {}
local used_count = 0
local stamp
local gathered = {}
perception.Time = 0

function perception.Advance(dt)
	perception.Time = perception.Time + dt
end

local function cell_key(ix, iz)
	return (ix + CELL_OFFSET) * 65536 + iz + CELL_OFFSET
end

function perception.Refresh()
	local step = physics.instance.StepIndex

	if stamp == step then return end

	stamp = step

	for i = 1, used_count do
		used_cells[i].count = 0
		used_cells[i] = nil
	end

	used_count = 0

	for _, health in ipairs(Health.Instances) do
		local entity = health.Owner

		if not health:IsDead() and entity.transform then
			local agent = entity.ai_controller
			local x, y, z

			if agent and agent.kinematic then
				x, y, z = agent.x, agent.y, agent.z
			else
				local position = entity.transform:GetPosition()
				x, y, z = position.x, position.y, position.z
			end

			local key = cell_key(math.floor(x / CELL_SIZE), math.floor(z / CELL_SIZE))
			local cell = cells[key]

			if not cell then
				cell = {count = 0}
				cells[key] = cell
			end

			if cell.count == 0 then
				used_count = used_count + 1
				used_cells[used_count] = cell
			end

			local i = cell.count
			cell[i + 1], cell[i + 2], cell[i + 3], cell[i + 4] = entity, x, y, z
			cell.count = i + 4
		end
	end
end

function perception.Gather(x, z, radius)
	perception.Refresh()
	local count = 0
	local min_x, max_x = math.floor((x - radius) / CELL_SIZE), math.floor((x + radius) / CELL_SIZE)
	local min_z, max_z = math.floor((z - radius) / CELL_SIZE), math.floor((z + radius) / CELL_SIZE)

	for ix = min_x, max_x do
		for iz = min_z, max_z do
			local cell = cells[cell_key(ix, iz)]

			if cell then
				for i = 1, cell.count do
					gathered[count + i] = cell[i]
				end

				count = count + cell.count
			end
		end
	end

	return gathered, count
end

do
	local noises = {}
	local noise_count = 0

	function perception.MakeNoise(position, radius)
		local now = perception.Time
		local i = 1

		while i <= noise_count do
			if noises[i + 4] < now then
				for j = 0, 4 do
					noises[i + j] = noises[noise_count - 4 + j]
				end

				noise_count = noise_count - 5
			else
				i = i + 5
			end
		end

		noises[noise_count + 1] = position.x
		noises[noise_count + 2] = position.y
		noises[noise_count + 3] = position.z
		noises[noise_count + 4] = radius or NOISE_RADIUS
		noises[noise_count + 5] = now + NOISE_TIME
		noise_count = noise_count + 5
	end

	function perception.GetNoises()
		return noises, noise_count
	end
end

event.AddListener("HealthDamaged", "npc_perception", function(entity)
	perception.MakeNoise(entity.transform:GetPosition())
end)

event.AddListener("EntityKilled", "npc_perception", function(entity)
	perception.MakeNoise(entity.transform:GetPosition())
end)

return perception
