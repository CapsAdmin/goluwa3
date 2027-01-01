local ffi = require("ffi")
local thread_team = import("goluwa/thread_team.lua")
local cloth_solver = import("lua/body/cloth_solver.lua")
-- runs cloth_solver.lua on several threads, for draping.lua where there is no gpu (cloth_kernel.lua)
local cloth_threads = {}
local team = thread_team.New[[
	local work = ...
	import("lua/body/cloth_solver.lua").Work(work.input, work.me, work.count)
]]

-- moves the points x with the speeds v. made is what holds them together, and what is in settings is explained at run in draping.lua
function cloth_threads.Run(settings, made, x, v)
	local count, rounds = made.count, settings.rounds
	made.split = made.split or cloth_solver.Split(made)
	local split = made.split
	local order, new = split.order, split.new
	local job = cloth_solver.Job()
	-- what the job points to
	local held = {}

	local function new_array(kind, size)
		local array = ffi.new(kind .. "[?]", math.max(size, 1))
		held[#held + 1] = array
		return array
	end

	-- the same numbers in the order of the points of the solver
	local function sorted(from, size)
		local to = new_array("double", count * size)

		for i = 0, count - 1 do
			for k = 0, size - 1 do
				to[i * size + k] = from[order[i] * size + k]
			end
		end

		return to
	end

	job.grids[0], job.grids[1] = settings.trunk, settings.arm
	job.shoulder_y, job.shoulder_z = settings.shoulder_y, settings.shoulder_z
	job.count, job.blocks, job.rounds, job.every = count, split.blocks, rounds, settings.every
	job.touch, job.thickness, job.gap = settings.touch and 1 or 0, settings.thickness, settings.gap
	job.dt, job.gravity, job.keep = settings.dt, settings.gravity, settings.keep
	job.rub, job.fastest = settings.rub, settings.fastest
	job.x, job.v, job.last = sorted(x, 3), sorted(v, 3), new_array("double", count * 3)
	job.planes, job.heavy, job.snug = new_array("double", count * 4),
	sorted(settings.heavy, 1),
	sorted(settings.snug, 1)

	if settings.lowest then
		job.lowest, job.has_lowest = sorted(settings.lowest, 1), 1
	end

	job.first, job.edge_first, job.edges = split.first, split.edge_first, split.edges
	job.bend_first, job.bends = split.bend_first, split.bends
	job.near_first, job.near = split.near_first, split.near
	local soft, inverse = settings.soft, made.inverse

	do
		local data, stretch = new_array("double", made.edge_count * 5), settings.stretch

		for i = 0, made.edge_count - 1 do
			local o, from = i * 5, split.edge_order[i]
			local wp, wq = inverse[made.edges[from * 2]], inverse[made.edges[from * 2 + 1]]
			data[o], data[o + 1], data[o + 2] = made.lengths[from], wp, wq
			data[o + 3], data[o + 4] = 1 / (wp + wq + stretch), 1 / (wp + wq + made.squash[from] * soft)
		end

		job.edge_data = data
	end

	do
		local data, weights = new_array("double", made.bend_count * 8), made.weights

		for i = 0, made.bend_count - 1 do
			local o, from = i * 8, split.bend_order[i]
			local all = made.softness[from] * soft

			for k = 0, 3 do
				local weight = weights[from * 4 + k]
				data[o + k], data[o + 4 + k] = weight, inverse[made.bends[from * 4 + k]] * weight
				all = all + data[o + k] * data[o + 4 + k]
			end

			for k = 4, 7 do
				data[o + k] = -data[o + k] / all
			end
		end

		job.bend_data = data
	end

	if settings.touch then
		job.cell, job.cell_points = new_array("int32_t", count), new_array("int32_t", count)
		job.cell_first = new_array("int32_t", 2 ^ 16 + 1)
		job.pairs, job.cross = new_array("int32_t", count * 16), new_array("int32_t", count * 16)
	end

	job.pair_count, job.cross_count = new_array("int32_t", split.blocks), new_array("int32_t", split.blocks)

	-- those of the points of each block after each other
	local function sort_points(points, size)
		local first, from = split.sort(
			size,
			function(i)
				local block = 0

				while split.first[block + 1] <= new[points[i]] do
					block = block + 1
				end

				return block
			end,
			split.blocks
		)
		held[#held + 1] = first
		return first, from
	end

	local holds, pins = settings.holds, settings.pins
	job.turn = settings.turn

	if holds then
		local first, from = sort_points(holds.points, holds.count)
		job.holds, job.hold_first, job.hold_upper = holds.count, first, holds.upper
		job.hold_points, job.hold_sides = new_array("int32_t", holds.count), new_array("int32_t", holds.count)
		job.hold_along = new_array("double", holds.count * 5)
		job.hold_axes, job.hold_slack = settings.axes, settings.slack

		for i = 0, holds.count - 1 do
			job.hold_points[i], job.hold_sides[i] = new[holds.points[from[i]]] * 3, holds.sides[from[i]]

			for k = 0, 4 do
				job.hold_along[i * 5 + k] = holds.along[from[i] * 5 + k]
			end
		end
	end

	if pins then
		local first, from = sort_points(pins.points, pins.count)
		job.pins, job.pin_first = pins.count, first
		job.pin_points, job.pin_places = new_array("int32_t", pins.count), new_array("double", pins.count * 3)

		for i = 0, pins.count - 1 do
			job.pin_points[i] = new[pins.points[from[i]]] * 3

			for k = 0, 2 do
				job.pin_places[i * 3 + k] = pins.places[from[i] * 3 + k]
			end
		end
	end

	job.failed, job.arrived = new_array("int32_t", 1), new_array("int32_t", 32 * 64)
	local address = tonumber(ffi.cast("uintptr_t", ffi.cast("void *", job)))

	if thread_team.GetCount() > 1 then
		team:Run(address)
	else
		cloth_solver.Work(address, 0, 1)
	end

	for i = 0, count - 1 do
		for k = 0, 2 do
			x[order[i] * 3 + k], v[order[i] * 3 + k] = job.x[i * 3 + k], job.v[i * 3 + k]
		end
	end

	-- the job points to these until here
	table.clear(held)
end

return cloth_threads
