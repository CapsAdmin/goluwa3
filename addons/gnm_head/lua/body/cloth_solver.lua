local ffi = require("ffi")
local threads = import("goluwa/bindings/threads.lua")
local floor, max, min, sqrt, abs = math.floor, math.max, math.min, math.sqrt, math.abs
-- moves the points of a cloth, for draping.lua. The points are split into blocks of those that are close to each other, and a thread
-- works on what is inside of its blocks without looking at the others. What holds two blocks together comes after that, split into other
-- blocks, whose borders are elsewhere. How many blocks there are does not depend on how many threads there are, so that the
-- same comes out of it everywhere. There are only numbers in here, as every thread has a Lua of its own
local cloth_solver = {}
-- blocks that lie differently, for what is on the borders of those before. The few that are left after that are not split
local LAYOUTS = 3
local MOST_BLOCKS = 16
-- the parts of a body are made thinner where they meet, for a smooth union of this much (bodies.lua)
cloth_solver.Soft = 0.032
-- how far a band that lies on the body is pulled there each time
local SNUG = 0.0004
cloth_solver.Snug = SNUG
-- pairs of points that are close to each other, for each point
local MOST_PAIRS = 8
local HASH = 2 ^ 16
-- numbers of a thread are this far apart, so that they are not on the same line of the cache
local APART = 32
-- numbers of an edge: its length, how much both ends move, and how much it gives where it is too long and too short
local EDGE = 5
-- of two triangles: how much each corner counts, and how much it moves
local BEND = 8
local Grid = ffi.typeof[[
	struct {
		float *data;
		int32_t nx, ny, nz;
		double x, y, z, cell;
	}
]]
local Job = ffi.typeof(
	[[
	struct {
		$ grids[2];
		double shoulder_y, shoulder_z, gap;
		int32_t count, blocks, rounds, every, touch, has_lowest, holds, pins, threads;
		double dt, gravity, keep, rub, fastest, thickness;
		double *x, *v, *last, *planes, *heavy, *snug, *lowest;
		int32_t *first;
		int32_t *edge_first, *edges;
		double *edge_data;
		int32_t *bend_first, *bends;
		double *bend_data;
		int32_t *near_first, *near;
		int32_t *cell, *cell_first, *cell_points;
		int32_t *pairs, *pair_count, *cross, *cross_count;
		double *turn;
		int32_t *hold_first, *hold_points, *hold_sides;
		double *hold_along, *hold_axes, *hold_slack;
		double hold_upper;
		int32_t *pin_first, *pin_points;
		double *pin_places;
		volatile int32_t *arrived;
		volatile int32_t *failed;
	}
]],
	Grid
)
cloth_solver.Job = Job
local JobPointer = ffi.typeof("$*", Job)
local GridPointer = ffi.typeof("$*", Grid)

function cloth_solver.NewGrid(data, nx, ny, nz, low, cell)
	return Grid(data, nx, ny, nz, low[1], low[2], low[3], cell)
end

-- the distance at a place, and which way it gets larger
local function read_grid(grid, x, y, z)
	local cell, nx, ny = grid.cell, grid.nx, grid.ny
	x, y, z = (x - grid.x) / cell, (y - grid.y) / cell, (z - grid.z) / cell
	local ix, iy, iz = floor(x), floor(y), floor(z)

	if
		ix < 0 or
		iy < 0 or
		iz < 0 or
		ix > nx - 2 or
		iy > ny - 2 or
		iz > grid.nz - 2
	then
		return 1, 0, 0, 0
	end

	local data = grid.data
	local fx, fy, fz = x - ix, y - iy, z - iz
	local i = (iz * ny + iy) * nx + ix
	local j = i + nx * ny
	local a, b, c, d = data[i], data[i + 1], data[i + nx], data[i + nx + 1]
	local e, f, g, h = data[j], data[j + 1], data[j + nx], data[j + nx + 1]
	local ab, cd, ef, gh = a + (b - a) * fx, c + (d - c) * fx, e + (f - e) * fx, g + (h - g) * fx
	local low_z, high_z = ab + (cd - ab) * fy, ef + (gh - ef) * fy
	local gx = (
			(
				b - a
			) * (
				1 - fy
			) + (
				d - c
			) * fy
		) * (
			1 - fz
		) + (
			(
				f - e
			) * (
				1 - fy
			) + (
				h - g
			) * fy
		) * fz
	local gy = (cd - ab) * (1 - fz) + (gh - ef) * fz
	return low_z + (high_z - low_z) * fz,
	gx / cell,
	gy / cell,
	(high_z - low_z) / cell
end

cloth_solver.ReadGrid = read_grid

-- how far a place is from a trunk and an arm that is turned up around the shoulder, c and s are the cosine and sine of that, and
-- which way is out. The grids are only of one side
local function get_contact(trunk, arm, shoulder_y, shoulder_z, c, s, x, y, z)
	local SOFT = cloth_solver.Soft
	local side, turn = abs(z), z < 0 and -1 or 1
	local d, nx, ny, nz = read_grid(trunk, x, y, side)
	-- back to where the arm was
	local dy, dz = y - shoulder_y, side - shoulder_z
	local e, ex, ey, ez = read_grid(arm, x, shoulder_y + dy * c - dz * s, shoulder_z + dz * c + dy * s)
	ey, ez = ey * c + ez * s, ez * c - ey * s
	local h = max(SOFT - abs(d - e), 0) / SOFT
	local share = d < e and h / 2 or 1 - h / 2
	nx, ny, nz = nx + (ex - nx) * share, ny + (ey - ny) * share, nz + (ez - nz) * share
	local length = max(sqrt(nx * nx + ny * ny + nz * nz), 1e-6)
	return min(d, e) - h * h * SOFT / 4, nx / length, ny / length, nz / length * turn
end

cloth_solver.GetContact = get_contact
local nothing = ffi.new("int32_t[1]")

-- waits until all threads are here
local function meet(job, me, count)
	local arrived = job.arrived
	local now = arrived[me * APART] + 1
	arrived[me * APART] = now

	for other = 0, count - 1 do
		local tries = 0

		while arrived[other * APART] < now do
			tries = tries + 1

			if tries > 2000 then
				if job.failed[0] ~= 0 then error("another thread failed", 0) end

				threads.yield()
				tries = 0
			end
		end
	end

	-- the compiler does not know about other threads. After this it reads again what it has read before
	ffi.fill(nothing, 4)
end

local function move_points(job, from, to)
	local x, v, last, heavy = job.x, job.v, job.last, job.heavy
	local fall, keep, dt = job.gravity * job.dt, job.keep, job.dt

	for i = from, to - 1 do
		local o = i * 3
		local vx, vy, vz = v[o] * keep, (v[o + 1] - fall * heavy[i]) * keep, v[o + 2] * keep
		local px, py, pz = x[o], x[o + 1], x[o + 2]
		last[o], last[o + 1], last[o + 2] = px, py, pz
		x[o], x[o + 1], x[o + 2] = px + vx * dt, py + vy * dt, pz + vz * dt
	end
end

local function solve_edges(job, from, to)
	local x, edges, data = job.x, job.edges, job.edge_data

	for i = from, to - 1 do
		local a, b, o = edges[i * 2], edges[i * 2 + 1], i * EDGE
		local ax, ay, az, bx, by, bz = x[a], x[a + 1], x[a + 2], x[b], x[b + 1], x[b + 2]
		local dx, dy, dz = ax - bx, ay - by, az - bz
		local length = sqrt(dx * dx + dy * dy + dz * dz) + 1e-12
		local over = length - data[o]
		local wp, wq = data[o + 1], data[o + 2]
		-- 1 if it is too long, otherwise 0, without a branch as either is as likely
		local is_long = min(max(over, 0) * 1e300 * 1e300, 1)
		local s = -over * (data[o + 4] + (data[o + 3] - data[o + 4]) * is_long) / length
		wp, wq = wp * s, wq * s
		x[a], x[a + 1], x[a + 2] = ax + dx * wp, ay + dy * wp, az + dz * wp
		x[b], x[b + 1], x[b + 2] = bx - dx * wq, by - dy * wq, bz - dz * wq
	end
end

local function solve_bends(job, from, to)
	local x, bends, data = job.x, job.bends, job.bend_data

	for i = from, to - 1 do
		local n, o = i * 4, i * BEND
		local a, b, c, d = bends[n], bends[n + 1], bends[n + 2], bends[n + 3]
		local kp, kq, kr, kt = data[o], data[o + 1], data[o + 2], data[o + 3]
		local wp, wq, wr, wt = data[o + 4], data[o + 5], data[o + 6], data[o + 7]
		local pa, pb, pc, pd = x[a], x[b], x[c], x[d]
		local bent = kp * pa + kq * pb + kr * pc + kt * pd
		x[a], x[b], x[c], x[d] = pa + wp * bent, pb + wq * bent, pc + wr * bent, pd + wt * bent
		pa, pb, pc, pd = x[a + 1], x[b + 1], x[c + 1], x[d + 1]
		bent = kp * pa + kq * pb + kr * pc + kt * pd
		x[a + 1], x[b + 1], x[c + 1], x[d + 1] = pa + wp * bent, pb + wq * bent, pc + wr * bent, pd + wt * bent
		pa, pb, pc, pd = x[a + 2], x[b + 2], x[c + 2], x[d + 2]
		bent = kp * pa + kq * pb + kr * pc + kt * pd
		x[a + 2], x[b + 2], x[c + 2], x[d + 2] = pa + wp * bent, pb + wq * bent, pc + wr * bent, pd + wt * bent
	end
end

-- points of the cloth that touch each other
local function solve_pairs(job, pairs_, from, count)
	local x, thickness = job.x, job.thickness
	local squared_thickness = thickness * thickness

	for i = from, from + count - 1 do
		local a, b = pairs_[i * 2], pairs_[i * 2 + 1]
		local dx, dy, dz = x[a] - x[b], x[a + 1] - x[b + 1], x[a + 2] - x[b + 2]
		local squared = dx * dx + dy * dy + dz * dz

		if squared < squared_thickness then
			local length = sqrt(squared) + 1e-9
			local s = (thickness - length) / length * 0.25
			x[a], x[a + 1], x[a + 2] = x[a] + dx * s, x[a + 1] + dy * s, x[a + 2] + dz * s
			x[b], x[b + 1], x[b + 2] = x[b] - dx * s, x[b + 1] - dy * s, x[b + 2] - dz * s
		end
	end
end

-- out of what it lies on, and how fast it is after all that
local function solve_contact(job, from, to)
	local x, v, last, planes, snug, lowest = job.x, job.v, job.last, job.planes, job.snug, job.lowest
	local rub, fastest, has_lowest = job.rub, job.fastest, job.has_lowest == 1
	local rate = 1 / job.dt

	for i = from, to - 1 do
		local o, p = i * 3, i * 4
		local nx, ny, nz = planes[p], planes[p + 1], planes[p + 2]
		local px, py, pz = x[o], x[o + 1], x[o + 2]
		local lx, ly, lz = last[o], last[o + 1], last[o + 2]
		local deep = planes[p + 3] - px * nx - py * ny - pz * nz

		if deep > 0 then
			-- not all at once
			local out = min(deep, 0.004)
			px, py, pz = px + nx * out, py + ny * out, pz + nz * out
			local tx, ty, tz = px - lx, py - ly, pz - lz
			local along = tx * nx + ty * ny + tz * nz
			tx, ty, tz = tx - nx * along, ty - ny * along, tz - nz * along
			local held = min(rub * deep / (sqrt(tx * tx + ty * ty + tz * tz) + 1e-12), 1)
			px, py, pz = px - tx * held, py - ty * held, pz - tz * held
		elseif snug[i] > 0 then
			local out = max(deep, -SNUG) * snug[i]
			px, py, pz = px + nx * out, py + ny * out, pz + nz * out
		end

		if has_lowest then py = max(py, lowest[i]) end

		local vx, vy, vz = (px - lx) * rate, (py - ly) * rate, (pz - lz) * rate
		local slower = min(fastest / (sqrt(vx * vx + vy * vy + vz * vz) + 1e-12), 1)
		x[o], x[o + 1], x[o + 2] = px, py, pz
		v[o], v[o + 1], v[o + 2] = vx * slower, vy * slower, vz * slower
	end
end

-- keeps sleeves as far down the arm as they are to be
local function solve_holds(job, from, to, round)
	local x, points, sides, all, axes = job.x, job.hold_points, job.hold_sides, job.hold_along, job.hold_axes
	local slack, upper = job.hold_slack[round], job.hold_upper

	for i = from, to - 1 do
		local o, a, h = points[i], round * 18 + sides[i] * 9, i * 5
		local far, loose = all[h] + all[h + 1] * slack, all[h + 2]
		-- down the arm, which bends at the elbow little by little
		local p, q = all[h + 3], all[h + 4]
		local ux, uy, uz, lx, ly, lz = axes[a], axes[a + 1], axes[a + 2], axes[a + 3], axes[a + 4], axes[a + 5]
		local ax, ay, az = ux * p + lx * q, uy * p + ly * q, uz * p + lz * q
		local above, below = min(far, upper), max(far - upper, 0)
		local off = (axes[a + 6] + ux * above + lx * below - x[o]) * ax
		off = off + (axes[a + 7] + uy * above + ly * below - x[o + 1]) * ay
		off = off + (axes[a + 8] + uz * above + lz * below - x[o + 2]) * az
		off = off > 0 and max(off - loose, 0) or min(off + loose, 0)
		x[o], x[o + 1], x[o + 2] = x[o] + ax * off, x[o + 1] + ay * off, x[o + 2] + az * off
	end
end

local function put_pins(job, from, to)
	local x, v, points, places = job.x, job.v, job.pin_points, job.pin_places

	for i = from, to - 1 do
		local o, p = points[i], i * 3
		x[o], x[o + 1], x[o + 2] = places[p], places[p + 1], places[p + 2]
		v[o], v[o + 1], v[o + 2] = 0, 0, 0
	end
end

-- planes has for each point the way out of what it lies on, and how far that way it has to be
local function find_planes(job, from, to, round)
	local x, planes, gap = job.x, job.planes, job.gap
	local trunk, arm = ffi.cast(GridPointer, job.grids), ffi.cast(GridPointer, job.grids) + 1
	local c, s, shoulder_y, shoulder_z = job.turn[round * 2], job.turn[round * 2 + 1], job.shoulder_y, job.shoulder_z

	for i = from, to - 1 do
		local px, py, pz = x[i * 3], x[i * 3 + 1], x[i * 3 + 2]
		local d, nx, ny, nz = get_contact(trunk, arm, shoulder_y, shoulder_z, c, s, px, py, pz)
		local o = i * 4
		planes[o], planes[o + 1], planes[o + 2] = nx, ny, nz
		planes[o + 3] = px * nx + py * ny + pz * nz - d + gap
	end
end

local function hash(a, b, c)
	return (a * 7919 + b * 104729 + c * 1299709) % HASH
end

local REACH = 1.8
cloth_solver.Reach = REACH

local function find_cells(job, from, to)
	local x, cell, reach = job.x, job.cell, job.thickness * REACH

	for i = from, to - 1 do
		cell[i] = hash(floor(x[i * 3] / reach), floor(x[i * 3 + 1] / reach), floor(x[i * 3 + 2] / reach))
	end
end

-- puts the points of each cell after each other
local function sort_cells(job)
	local count, cell, first, points = job.count, job.cell, job.cell_first, job.cell_points
	ffi.fill(first, (HASH + 1) * 4)

	for i = 0, count - 1 do
		first[cell[i] + 1] = first[cell[i] + 1] + 1
	end

	for i = 1, HASH do
		first[i] = first[i] + first[i - 1]
	end

	-- each cell ends where the next one starts after that, so from the back
	for i = count - 1, 0, -1 do
		local to = first[cell[i] + 1] - 1
		first[cell[i] + 1] = to
		points[to] = i
	end
end

-- the pairs of points of a block that could touch, other than those that are next to each other anyway. Those with a point of another
-- block are on their own
local function find_pairs(job, block, stamps)
	local x, first, points, reach = job.x, job.cell_first, job.cell_points, job.thickness * REACH
	local near_first, near = job.near_first, job.near
	local from, to = job.first[block], job.first[block + 1]
	local inside, cross, most = job.pairs, job.cross, (to - from) * MOST_PAIRS
	local start = from * MOST_PAIRS
	local inside_count, cross_count = 0, 0
	local squared_reach = reach * reach

	for i = from, to - 1 do
		local px, py, pz = x[i * 3], x[i * 3 + 1], x[i * 3 + 2]
		local a, b, c = floor(px / reach), floor(py / reach), floor(pz / reach)

		for k = near_first[i], near_first[i + 1] - 1 do
			stamps[near[k]] = i + 1
		end

		for n = 0, 26 do
			-- the cell after this one starts where it ends
			local slot = hash(a + n % 3 - 1, b + floor(n / 3) % 3 - 1, c + floor(n / 9) - 1) + 1
			local k = first[slot]
			local ends = slot == HASH and job.count or first[slot + 1]

			while k < ends do
				local other = points[k]
				k = k + 1

				if other < i then
					local dx, dy, dz = px - x[other * 3], py - x[other * 3 + 1], pz - x[other * 3 + 2]

					if dx * dx + dy * dy + dz * dz < squared_reach and stamps[other] ~= i + 1 then
						if other >= from then
							if inside_count < most then
								local o = (start + inside_count) * 2
								inside[o], inside[o + 1] = other * 3, i * 3
								inside_count = inside_count + 1
							end
						elseif cross_count < most then
							local o = (start + cross_count) * 2
							cross[o], cross[o + 1] = other * 3, i * 3
							cross_count = cross_count + 1
						end
					end
				end
			end
		end
	end

	job.pair_count[block], job.cross_count[block] = inside_count, cross_count
end

local function solve_layout(job, layout, block)
	local o = layout * MOST_BLOCKS + block
	solve_edges(job, job.edge_first[o], job.edge_first[o + 1])
	solve_bends(job, job.bend_first[o], job.bend_first[o + 1])
end

local function solve(job, me, count)
	local first, blocks = job.first, job.blocks
	local from, to = floor(me * blocks / count), floor((me + 1) * blocks / count) - 1
	local stamps = ffi.new("int32_t[?]", job.count)

	for round = 0, job.rounds - 1 do
		local touch = job.touch == 1 and round % 3 == 0
		find_planes(job, first[from], first[to + 1], round)

		if touch then
			find_cells(job, first[from], first[to + 1])
			meet(job, me, count)

			if me == 0 then sort_cells(job) end

			meet(job, me, count)

			for block = from, to do
				find_pairs(job, block, stamps)
			end
		end

		meet(job, me, count)

		for _ = 1, job.every do
			for block = from, to do
				move_points(job, first[block], first[block + 1])
				solve_layout(job, 0, block)
			end

			for layout = 1, LAYOUTS - 1 do
				meet(job, me, count)

				for block = from, to do
					solve_layout(job, layout, block)
				end
			end

			meet(job, me, count)

			if me == 0 then
				solve_layout(job, LAYOUTS, 0)

				if job.touch == 1 then
					for block = 0, blocks - 1 do
						solve_pairs(job, job.cross, first[block] * MOST_PAIRS, job.cross_count[block])
					end
				end
			end

			meet(job, me, count)

			for block = from, to do
				if job.touch == 1 then
					solve_pairs(job, job.pairs, first[block] * MOST_PAIRS, job.pair_count[block])
				end

				solve_contact(job, first[block], first[block + 1])

				if job.holds > 0 then
					solve_holds(job, job.hold_first[block], job.hold_first[block + 1], round)
				end

				if job.pins > 0 then
					put_pins(job, job.pin_first[block], job.pin_first[block + 1])
				end
			end
		end
	end

	meet(job, me, count)
end

-- what one of count threads does of a job
function cloth_solver.Work(address, me, count)
	local job = ffi.cast(JobPointer, ffi.cast("uintptr_t", address))
	local ok, err = xpcall(solve, debug.traceback, job, me, count)

	if not ok then
		job.failed[0] = 1
		error(err, 0)
	end
end

-- splits what is at count places into blocks of as many each, half and half again. turn is how the blocks lie. Returns a function(x, y, z)
-- for which block a place is in
local function get_blocks(places, count, blocks, turn)
	local c, s = math.cos(turn), math.sin(turn)
	-- three directions that are square to each other
	local axes = {
		{c * c, s, c * s},
		{-s * c, c, -s * s},
		{-s, 0, c},
	}
	local order = {}

	for i = 1, count do
		order[i] = i - 1
	end

	local next_block = 0

	local function split(order, blocks)
		if blocks == 1 then
			next_block = next_block + 1
			return next_block - 1
		end

		local best, axis = -1, axes[1]

		for _, a in ipairs(axes) do
			local low, high = math.huge, -math.huge

			for _, i in ipairs(order) do
				local far = places[i * 3] * a[1] + places[i * 3 + 1] * a[2] + places[i * 3 + 2] * a[3]
				low, high = min(low, far), max(high, far)
			end

			if high - low > best then best, axis = high - low, a end
		end

		local far = {}

		for n, i in ipairs(order) do
			far[n] = places[i * 3] * axis[1] + places[i * 3 + 1] * axis[2] + places[i * 3 + 2] * axis[3]
		end

		local sorted = table.shallow_copy(far)
		table.sort(sorted)
		local at = sorted[floor(#sorted / 2) + 1] or 0
		local before, after = {}, {}

		for n, i in ipairs(order) do
			if far[n] < at then before[#before + 1] = i else after[#after + 1] = i end
		end

		return {axis = axis, at = at, split(before, blocks / 2), split(after, blocks / 2)}
	end

	local tree = split(order, blocks)
	return function(x, y, z)
		local node = tree

		while type(node) == "table" do
			local a = node.axis
			node = x * a[1] + y * a[2] + z * a[3] < node.at and node[1] or node[2]
		end

		return node
	end
end

-- what does not change while a cloth moves. made: count, P (the places), inverse (of the mass of each point), edge_count, edges, lengths, bend_count,
-- bends (four points of each), weights, and near_first and near, the points that are next to each other
function cloth_solver.Split(made)
	local count, P = made.count, made.P
	local blocks = count < 2400 and 4 or count < 6000 and 8 or MOST_BLOCKS
	local layouts = {}
	local places = P
	local edges, bends = made.edges, made.bends
	local edge_layout, bend_layout = ffi.new("int32_t[?]", made.edge_count), ffi.new("int32_t[?]", made.bend_count)
	ffi.fill(edge_layout, made.edge_count * 4, 0xff)
	ffi.fill(bend_layout, made.bend_count * 4, 0xff)
	local place_count = count

	for layout = 0, LAYOUTS - 1 do
		local block_of = ffi.new("int32_t[?]", count)

		if place_count > 0 then
			local get = get_blocks(places, place_count, blocks, layout * 0.9)

			for i = 0, count - 1 do
				block_of[i] = get(P[i * 3], P[i * 3 + 1], P[i * 3 + 2])
			end
		end

		layouts[layout] = block_of
		-- the next one is split by where what is left is
		local left = ffi.new("double[?]", (made.edge_count + made.bend_count) * 3)
		place_count = 0

		local function leave(p)
			for k = 0, 2 do
				left[place_count * 3 + k] = P[p * 3 + k]
			end

			place_count = place_count + 1
		end

		for i = 0, made.edge_count - 1 do
			if edge_layout[i] < 0 then
				local p, q = edges[i * 2], edges[i * 2 + 1]

				if block_of[p] == block_of[q] then
					edge_layout[i] = layout * MOST_BLOCKS + block_of[p]
				else
					leave(p)
				end
			end
		end

		for i = 0, made.bend_count - 1 do
			if bend_layout[i] < 0 then
				local p, q, r, t = bends[i * 4], bends[i * 4 + 1], bends[i * 4 + 2], bends[i * 4 + 3]
				local block = block_of[p]

				if block == block_of[q] and block == block_of[r] and block == block_of[t] then
					bend_layout[i] = layout * MOST_BLOCKS + block
				else
					leave(p)
				end
			end
		end

		places = left
	end

	-- what is given a number for the block it is in, in the order of those
	local function sort(size, get, keys)
		local first, order = ffi.new("int32_t[?]", keys + 1), ffi.new("int32_t[?]", size)

		for i = 0, size - 1 do
			first[get(i) + 1] = first[get(i) + 1] + 1
		end

		for key = 1, keys do
			first[key] = first[key] + first[key - 1]
		end

		local at = ffi.new("int32_t[?]", keys + 1)
		ffi.copy(at, first, (keys + 1) * 4)

		for i = 0, size - 1 do
			local key = get(i)
			order[at[key]] = i
			at[key] = at[key] + 1
		end

		return first, order
	end

	local block_of = layouts[0]
	local first, order = sort(count, function(i)
		return block_of[i]
	end, blocks)
	-- where each point went
	local new = ffi.new("int32_t[?]", count)

	for i = 0, count - 1 do
		new[order[i]] = i
	end

	local keys = LAYOUTS * MOST_BLOCKS + 1

	local function get_key(layout)
		return function(i)
			return layout[i] < 0 and keys - 1 or layout[i]
		end
	end

	local edge_first, edge_order = sort(made.edge_count, get_key(edge_layout), keys)
	local bend_first, bend_order = sort(made.bend_count, get_key(bend_layout), keys)
	local new_edges, new_bends = ffi.new("int32_t[?]", made.edge_count * 2),
	ffi.new("int32_t[?]", made.bend_count * 4)

	for i = 0, made.edge_count - 1 do
		for k = 0, 1 do
			new_edges[i * 2 + k] = new[edges[edge_order[i] * 2 + k]] * 3
		end
	end

	for i = 0, made.bend_count - 1 do
		for k = 0, 3 do
			new_bends[i * 4 + k] = new[bends[bend_order[i] * 4 + k]] * 3
		end
	end

	local near_first, near = ffi.new("int32_t[?]", count + 1), ffi.new("int32_t[?]", made.near_first[count])

	for i = 0, count - 1 do
		local from, to = made.near_first[order[i]], made.near_first[order[i] + 1]
		near_first[i + 1] = near_first[i] + to - from

		for k = 0, to - from - 1 do
			near[near_first[i] + k] = new[made.near[from + k]]
		end
	end

	return {
		blocks = blocks,
		first = first,
		order = order,
		new = new,
		edge_first = edge_first,
		edge_order = edge_order,
		edges = new_edges,
		bend_first = bend_first,
		bend_order = bend_order,
		bends = new_bends,
		near_first = near_first,
		near = near,
		sort = sort,
	}
end

return cloth_solver
