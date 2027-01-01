local worker = import("goluwa/physics/worker.lua")
local get_time = import("goluwa/bindings/time.lua")
local RigidBody = import("goluwa/physics/rigid_body.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local KINDS = {
	grid = import("goluwa/navigation/grid_nav.lua"),
	volume = import("goluwa/navigation/volume_nav.lua"),
}
-- the searches of search_queue.lua, run inside the physics state after the steps of a job. They take turns, so a short one
-- does not wait for a long one
local search_worker = {}
local SLICE = 0.0005
local searches = {}
local turn = 1

local function start(config)
	for i = 1, #searches do
		if searches[i].id == config.replaces then
			table.remove(searches, i)

			break
		end
	end

	local nav = KINDS[config.kind].Get(unpack(config.agent, 1, 4))
	local blocked

	if config.blocked then
		blocked = {}

		for i = 1, #config.blocked do
			blocked[config.blocked[i]] = true
		end
	end

	local from, to = config.from, config.to
	local search = nav:BeginSearch(
		Vec3(from[1], from[2], from[3]),
		Vec3(to[1], to[2], to[3]),
		config.ignore,
		blocked
	)
	search.id = config.id
	searches[#searches + 1] = search
end

local function pack(search)
	local path = search.path
	local points = {}

	for i, point in ipairs(path.points) do
		points[i * 3 - 2], points[i * 3 - 1], points[i * 3] = point.x, point.y, point.z
	end

	return {
		id = search.id,
		points = points,
		complete = path.complete,
		exhausted = path.exhausted,
		expanded = path.expanded,
		length = path.length,
		seconds = path.seconds,
	}
end

function search_worker.Run(_, started, static_version, seconds)
	local begin = get_time()
	RigidBody.StaticVersion = static_version

	for i = 1, #started do
		start(started[i])
	end

	local finished = {}

	repeat
		if turn > #searches then turn = 1 end

		local search = searches[turn]

		if not search then break end

		if search.nav:Step(search, SLICE) then
			table.remove(searches, turn)
			finished[#finished + 1] = pack(search)
		else
			turn = turn + 1
		end	
	until get_time() - begin > seconds or worker.IsWanted()

	worker.SpareTime = worker.SpareTime + get_time() - begin
	return finished
end

-- the ground probed by each grid that has more or less of it than counts says, as x, y, z after x, y, z
function search_worker.GetGround(_, counts, max_cells)
	local out = {}

	for key, nav in pairs(KINDS.grid.GetAll()) do
		local count = table.count(nav.ground)

		if counts[key] ~= count then
			local cells = {}

			for ground_key, y in pairs(nav.ground) do
				if y then
					local column = math.floor(ground_key / 512)
					cells[#cells + 1] = (math.floor(column / 16384) - 8192) * nav.cell
					cells[#cells + 1] = y
					cells[#cells + 1] = (column % 16384 - 8192) * nav.cell

					if #cells >= max_cells * 3 then break end
				end
			end

			out[key] = {count = count, cell = nav.cell, cells = cells}
		end
	end

	return out
end

return search_worker
