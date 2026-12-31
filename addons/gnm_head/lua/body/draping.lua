local ffi = require("ffi")
local sewing = import("lua/body/sewing.lua")
local part_cache = import("lua/body/part_cache.lua")
local abs, floor, max, min, sqrt = math.abs, math.floor, math.max, math.min, math.sqrt
local sin, cos, pi, exp = math.sin, math.cos, math.pi, math.exp
-- lets cloth that is cut out of panels (sewing.lua) fall on a body, once, so that its folds are where they come from by themselves.
-- It is sewn around the raised arms, then they go down to where they are on the body that clothes are made on. That is done with
-- a coarse cloth first and with finer ones after that, which only have to find the smaller folds
local draping = {}
local GRAVITY = 9.8
-- the parts of a body are made thinner where they meet, for a smooth union of this much (bodies.lua)
local SOFT = 0.032
local CELL = 0.008

local function smoothstep(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

local function union(a, b)
	local h = max(SOFT - abs(a - b), 0) / SOFT
	return min(a, b) - h * h * SOFT / 4
end

-- the distance f(x, y, side) in a box, to look up quickly
local function make_grid(f, low, high)
	local nx, ny, nz = floor((high[1] - low[1]) / CELL) + 2,
	floor((high[2] - low[2]) / CELL) + 2,
	floor((high[3] - low[3]) / CELL) + 2
	local data, o = ffi.new("float[?]", nx * ny * nz), 0

	for iz = 0, nz - 1 do
		for iy = 0, ny - 1 do
			for ix = 0, nx - 1 do
				data[o] = f(low[1] + ix * CELL, low[2] + iy * CELL, low[3] + iz * CELL)
				o = o + 1
			end
		end
	end

	-- the distance and which way it gets larger
	return function(x, y, z)
		x, y, z = (x - low[1]) / CELL, (y - low[2]) / CELL, (z - low[3]) / CELL
		local ix, iy, iz = floor(x), floor(y), floor(z)

		if ix < 0 or iy < 0 or iz < 0 or ix > nx - 2 or iy > ny - 2 or iz > nz - 2 then
			return 1, 0, 0, 0
		end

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
		gx / CELL,
		gy / CELL,
		(high_z - low_z) / CELL
	end
end

-- there are pockets and loops on what is worn under it, which are not in the distance from that
local ON_CLOTH = 0.0055

-- what the cloth lies on. raise(angle) turns the arms up at the shoulders, contact(x, y, z) is how far a place is from it and which
-- way is out
local function make_collider(worn, body)
	local joints = body.Joints
	local trunk = make_grid(
		function(x, y, side)
			local d = union(worn.trunk(x, y, side), worn.leg(x, y, side))
			local over = union(body.Trunk(x, y, side), body.Leg(x, y, side)) - d
			d = d - ON_CLOTH * smoothstep(0, 0.002, over)
			return union(d, worn.neck(x, y, side))
		end,
		{-0.3, 0.6, -0.02},
		{0.3, 1.66, 0.36}
	)
	local arm = make_grid(worn.arm, {-0.24, 0.9, 0.06}, {0.16, 1.62, 0.7})
	local sy, sz = joints.shoulder[2], joints.shoulder[3]
	local c, s = 1, 0
	local self = {}

	function self.Raise(angle)
		c, s = cos(angle), sin(angle)
	end

	function self.Contact(x, y, z)
		local side, turn = abs(z), z < 0 and -1 or 1
		local d, nx, ny, nz = trunk(x, y, side)
		-- back to where the arm was
		local dy, dz = y - sy, side - sz
		local e, ex, ey, ez = arm(x, sy + dy * c - dz * s, sz + dz * c + dy * s)
		ey, ez = ey * c + ez * s, ez * c - ey * s
		local h = max(SOFT - abs(d - e), 0) / SOFT
		local share = d < e and h / 2 or 1 - h / 2
		nx, ny, nz = nx + (ex - nx) * share, ny + (ey - ny) * share, nz + (ez - nz) * share
		local length = max(sqrt(nx * nx + ny * ny + nz * nz), 1e-6)
		return min(d, e) - h * h * SOFT / 4, nx / length, ny / length, nz / length * turn
	end

	return self
end

-- a random order, so that the cloth does not pull into the one it is worked out in
local function shuffle(count)
	local order, state = {}, 1234567

	for i = 1, count do
		order[i] = i
	end

	for i = count, 2, -1 do
		state = (state * 16807) % 2147483647
		local k = state % i + 1
		order[i], order[k] = order[k], order[i]
	end

	return order
end

-- what holds a cloth together: edges that keep their length, and pairs of triangles that keep flat
local function make_constraints(cloth, fabric)
	local count = cloth.point_count
	local edges, by_key = {}, {}
	local mass = ffi.new("double[?]", count)
	local X, Y, shorter, triangles, point = cloth.X, cloth.Y, cloth.shorter, cloth.triangles, cloth.point

	local function get_length(a, b)
		local x, y = (X[a] - X[b]) * (shorter[a] + shorter[b]) / 2, Y[a] - Y[b]
		return sqrt(x * x + y * y)
	end

	for t = 0, cloth.triangle_count - 1 do
		local v = {triangles[t * 3], triangles[t * 3 + 1], triangles[t * 3 + 2]}
		local a, b, c = get_length(v[1], v[2]), get_length(v[2], v[3]), get_length(v[3], v[1])
		local half = (a + b + c) / 2
		local area = sqrt(max(half * (half - a) * (half - b) * (half - c), 1e-14))

		for k = 1, 3 do
			local from, to, across = v[k], v[k % 3 + 1], v[(k + 1) % 3 + 1]
			local p, q = point[from], point[to]
			mass[p] = mass[p] + area * fabric.weight / 3

			if p > q then from, to, p, q = to, from, q, p end

			local key = p * count + q
			local edge = by_key[key]

			if not edge then
				edge = {p = p, q = q, length = 0}
				by_key[key] = edge
				edges[#edges + 1] = edge
			end

			edge[#edge + 1] = {
				across = point[across],
				p = get_length(from, across),
				q = get_length(to, across),
				area = area,
				panel = cloth.panel[from],
			}
			edge.length = edge.length + get_length(from, to)
		end
	end

	local function get_stiffness(panel)
		return cloth.panels[panel].band and fabric.band or 1
	end

	local made = {
		edge_count = #edges,
		edges = ffi.new("int32_t[?]", #edges * 2),
		lengths = ffi.new("double[?]", #edges),
		bend_count = 0,
		bends = ffi.new("int32_t[?]", #edges * 4),
		weights = ffi.new("double[?]", #edges * 4),
		softness = ffi.new("double[?]", #edges),
		inverse = ffi.new("double[?]", count),
		near = {},
	}

	for i = 0, count - 1 do
		made.inverse[i] = 1 / mass[i]
	end

	for i, n in ipairs(shuffle(#edges)) do
		local edge = edges[n]
		local length = edge.length / #edge
		made.edges[i * 2 - 2], made.edges[i * 2 - 1], made.lengths[i - 1] = edge.p, edge.q, length
		made.near[edge.p * count + edge.q] = true

		if edge[2] then
			local a, b = edge[1], edge[2]

			local function get_cot(opposite, x, y, area)
				return (x * x + y * y - opposite * opposite) / (4 * area)
			end

			local ap, aq = get_cot(a.q, length, a.p, a.area), get_cot(a.p, length, a.q, a.area)
			local bp, bq = get_cot(b.q, length, b.p, b.area), get_cot(b.p, length, b.q, b.area)
			local o = made.bend_count * 4
			made.bends[o], made.bends[o + 1], made.bends[o + 2], made.bends[o + 3] = edge.p, edge.q, a.across, b.across
			made.weights[o], made.weights[o + 1], made.weights[o + 2], made.weights[o + 3] = aq + bq, ap + bp, -ap - aq, -bp - bq
			made.softness[made.bend_count] = (a.area + b.area) / 3 / (fabric.bend * get_stiffness(a.panel))
			made.bend_count = made.bend_count + 1
			local p, q = min(a.across, b.across), max(a.across, b.across)
			made.near[p * count + q] = true
		end
	end

	return made
end

-- count steps of dt seconds. planes has for each point the way out of what it lies on, and how far that way it has to be
local function step(
	x,
	v,
	last,
	made,
	count,
	planes,
	pairs_,
	pair_count,
	thickness,
	steps,
	dt,
	gravity,
	keep,
	fabric,
	rub,
	fastest
)
	local edges, lengths, inverse = made.edges, made.lengths, made.inverse
	local bends, weights, softness = made.bends, made.weights, made.softness
	local soft = 1 / (dt * dt)
	local stretch, squash = fabric.stretch * soft, fabric.squash * soft

	for _ = 1, steps do
		for i = 0, count - 1 do
			local o = i * 3
			v[o + 1] = v[o + 1] - gravity * dt

			for k = o, o + 2 do
				last[k] = x[k]
				v[k] = v[k] * keep
				x[k] = x[k] + v[k] * dt
			end
		end

		for i = 0, made.edge_count - 1 do
			local p, q = edges[i * 2], edges[i * 2 + 1]
			local a, b = p * 3, q * 3
			local dx, dy, dz = x[a] - x[b], x[a + 1] - x[b + 1], x[a + 2] - x[b + 2]
			local length = sqrt(dx * dx + dy * dy + dz * dz) + 1e-12
			local over = length - lengths[i]
			local wp, wq = inverse[p], inverse[q]
			local s = -over / ((wp + wq + (over > 0 and stretch or squash)) * length)
			x[a], x[a + 1], x[a + 2] = x[a] + dx * s * wp, x[a + 1] + dy * s * wp, x[a + 2] + dz * s * wp
			x[b], x[b + 1], x[b + 2] = x[b] - dx * s * wq, x[b + 1] - dy * s * wq, x[b + 2] - dz * s * wq
		end

		for i = 0, made.bend_count - 1 do
			local o = i * 4
			local p, q, r, t = bends[o], bends[o + 1], bends[o + 2], bends[o + 3]
			local kp, kq, kr, kt = weights[o], weights[o + 1], weights[o + 2], weights[o + 3]
			local a, b, c, d = p * 3, q * 3, r * 3, t * 3
			local wp, wq, wr, wt = inverse[p] * kp, inverse[q] * kq, inverse[r] * kr, inverse[t] * kt
			local s = -1 / (softness[i] * soft + wp * kp + wq * kq + wr * kr + wt * kt)

			for k = 0, 2 do
				local bent = (kp * x[a + k] + kq * x[b + k] + kr * x[c + k] + kt * x[d + k]) * s
				x[a + k], x[b + k] = x[a + k] + wp * bent, x[b + k] + wq * bent
				x[c + k], x[d + k] = x[c + k] + wr * bent, x[d + k] + wt * bent
			end
		end

		for i = 0, pair_count - 1 do
			local a, b = pairs_[i * 2] * 3, pairs_[i * 2 + 1] * 3
			local dx, dy, dz = x[a] - x[b], x[a + 1] - x[b + 1], x[a + 2] - x[b + 2]
			local squared = dx * dx + dy * dy + dz * dz

			if squared < thickness * thickness then
				local length = sqrt(squared) + 1e-9
				local s = (thickness - length) / length * 0.25
				x[a], x[a + 1], x[a + 2] = x[a] + dx * s, x[a + 1] + dy * s, x[a + 2] + dz * s
				x[b], x[b + 1], x[b + 2] = x[b] - dx * s, x[b + 1] - dy * s, x[b + 2] - dz * s
			end
		end

		for i = 0, count - 1 do
			local o, p = i * 3, i * 4
			local nx, ny, nz = planes[p], planes[p + 1], planes[p + 2]
			local deep = planes[p + 3] - x[o] * nx - x[o + 1] * ny - x[o + 2] * nz

			if deep > 0 then
				-- not all at once
				local out = min(deep, 0.004)
				x[o], x[o + 1], x[o + 2] = x[o] + nx * out, x[o + 1] + ny * out, x[o + 2] + nz * out
				local tx, ty, tz = x[o] - last[o], x[o + 1] - last[o + 1], x[o + 2] - last[o + 2]
				local along = tx * nx + ty * ny + tz * nz
				tx, ty, tz = tx - nx * along, ty - ny * along, tz - nz * along
				local held = min(rub * deep / (sqrt(tx * tx + ty * ty + tz * tz) + 1e-12), 1)
				x[o], x[o + 1], x[o + 2] = x[o] - tx * held, x[o + 1] - ty * held, x[o + 2] - tz * held
			end

			local vx, vy, vz = (x[o] - last[o]) / dt, (x[o + 1] - last[o + 1]) / dt, (x[o + 2] - last[o + 2]) / dt
			local speed = sqrt(vx * vx + vy * vy + vz * vz)

			if speed > fastest then
				vx, vy, vz = vx / speed * fastest, vy / speed * fastest, vz / speed * fastest
			end

			v[o], v[o + 1], v[o + 2] = vx, vy, vz
		end
	end
end

-- the pairs of points of a cloth that could touch, other than those that are next to each other anyway
local function find_pairs(cloth, near, thickness)
	local count, x = cloth.point_count, cloth.P
	local reach = thickness * 1.8
	local size = 2 ^ 16
	local first, after = ffi.new("int32_t[?]", size), ffi.new("int32_t[?]", count)
	ffi.fill(first, size * 4, 0xff)
	local found, found_count, most = ffi.new("int32_t[?]", count * 8), 0, count * 4

	local function hash(a, b, c)
		return (a * 7919 + b * 104729 + c * 1299709) % size
	end

	for i = 0, count - 1 do
		local px, py, pz = x[i * 3], x[i * 3 + 1], x[i * 3 + 2]
		local a, b, c = floor(px / reach), floor(py / reach), floor(pz / reach)

		for da = a - 1, a + 1 do
			for db = b - 1, b + 1 do
				for dc = c - 1, c + 1 do
					local other = first[hash(da, db, dc)]

					while other >= 0 do
						local dx, dy, dz = px - x[other * 3], py - x[other * 3 + 1], pz - x[other * 3 + 2]

						if
							dx * dx + dy * dy + dz * dz < reach * reach and
							found_count < most and
							not near[other * count + i]
						then
							found[found_count * 2], found[found_count * 2 + 1] = other, i
							found_count = found_count + 1
						end

						other = after[other]
					end
				end
			end
		end

		local slot = hash(a, b, c)
		after[i] = first[slot]
		first[slot] = i
	end

	return found, found_count
end

-- how thick the air between the cloth and what it lies on is
local GAP = 0.0035
-- where things are looked up again
local EVERY = 1 / 500

-- info: seconds, dt, gravity, drag (how fast it comes to rest, 1/s), rub, touch (whether it feels itself), raise(share of the
-- time that has gone), and fastest
local function run(cloth, made, collider, fabric, cell, info)
	local count, x = cloth.point_count, cloth.P
	cloth.V = cloth.V or ffi.new("double[?]", count * 3)
	local last, planes = ffi.new("double[?]", count * 3), ffi.new("double[?]", count * 4)
	local every = max(floor(EVERY / info.dt + 0.5), 1)
	local rounds = floor(info.seconds / info.dt / every + 0.5)
	local thickness = cell * 0.62
	local pairs_, pair_count = nil, 0

	for round = 1, rounds do
		if info.raise then collider.Raise(info.raise(round / rounds)) end

		for i = 0, count - 1 do
			local px, py, pz = x[i * 3], x[i * 3 + 1], x[i * 3 + 2]
			local d, nx, ny, nz = collider.Contact(px, py, pz)
			local o = i * 4
			planes[o], planes[o + 1], planes[o + 2] = nx, ny, nz
			planes[o + 3] = px * nx + py * ny + pz * nz - d + GAP
		end

		if info.touch and round % 3 == 1 then
			pairs_, pair_count = find_pairs(cloth, made.near, thickness)
		end

		step(
			x,
			cloth.V,
			last,
			made,
			count,
			planes,
			pairs_,
			pair_count,
			thickness,
			every,
			info.dt,
			info.gravity or GRAVITY,
			exp(-info.drag * info.dt),
			fabric,
			info.rub or 0,
			info.fastest or 3
		)
	end

	for i = 0, count * 3 - 1 do
		if x[i] ~= x[i] then error("the cloth was torn apart", 0) end
	end
end

-- a function(panel, x, y) for sewing.Cut: how a panel is put around a body whose arms are raised by an angle. The height in a panel
-- for the front or the back is that on the body, one for an arm goes down from the shoulder
local function get_place(data, joints, raised)
	local widths = {}

	for _, panel in ipairs(data.panels) do
		for _, edge in ipairs(panel.edges or {}) do
			for _, p in ipairs(edge.points) do
				widths[panel.name] = max(widths[panel.name] or 0, abs(p[1]))
			end
		end
	end

	local S, E, W = joints.shoulder, joints.elbow, joints.wrist
	local c, s = cos(raised), sin(raised)

	local function raise(p)
		local dy, dz = p[2] - S[2], p[3] - S[3]
		return {p[1], S[2] + dy * c + dz * s, S[3] + dz * c - dy * s}
	end

	local elbow, wrist = raise(E), raise(W)
	return function(panel, x, y)
		local width = widths[panel.name]

		if panel.on == "arm" then
			local down = 0.05 - y
			local ax, ay, az = elbow[1] - S[1], elbow[2] - S[2], elbow[3] - S[3]
			local length = sqrt(ax * ax + ay * ay + az * az)
			ax, ay, az = ax / length, ay / length, az / length
			local bx, by, bz = S[1] + ax * down, S[2] + ay * down, S[3] + az * down

			if down > length then
				local more = (
						down - length
					) / sqrt((wrist[1] - elbow[1]) ^ 2 + (wrist[2] - elbow[2]) ^ 2 + (wrist[3] - elbow[3]) ^ 2)
				bx, by, bz = elbow[1] + (wrist[1] - elbow[1]) * more,
				elbow[2] + (wrist[2] - elbow[2]) * more,
				elbow[3] + (wrist[3] - elbow[3]) * more
			end

			-- from the top of the arm to the front and to the back
			local angle, radius = x / width * pi, width / pi * 1.15
			local uy, uz = az, -ay
			local scale = 1 / sqrt(uy * uy + uz * uz)
			uy, uz = uy * scale, uz * scale
			local fx, fy, fz = sin(angle), cos(angle) * uy, cos(angle) * uz
			return {bx + fx * radius, by + fy * radius + 0.01, (bz + fz * radius) * panel.side},
			{fx, fy, fz * panel.side}
		end

		-- around an oval, flatter from the armpit up to the shoulder
		local up = smoothstep(S[2] - 0.2, S[2], y)
		local angle = x / width * pi / 2
		local wide, deep = width * 0.78, 0.17 * (1 - 0.35 * up)
		local side = wide * sin(angle) + (x - wide * sin(angle)) * up
		local forward = deep * cos(angle)

		if y > S[2] - 0.06 then
			forward = forward * (1 - smoothstep(S[2] - 0.06, S[2] + 0.05, y))
		end

		local turn = panel.on == "back" and -1 or 1
		return {0.02 - 0.05 * up + forward * turn, y + 0.03 + 0.03 * up, side},
		{cos(angle) * turn, 0, sin(angle)}
	end
end

-- how far the arms go up to sew it
local RAISED = 0.6

-- data: see garments.lua, worn: the distances of what it lies on, body: that of bodies.lua, rough: only the coarse part of it.
-- Returns the cloth of sewing.Cut
function draping.Drape(data, worn, body, rough)
	local joints = body.Joints
	local collider, fabric = make_collider(worn, body), data.fabric
	local place = get_place(data, joints, RAISED)
	local cloth, made
	local cell = rough and max(data.cell, 0.018) or data.cell

	-- stiffer cloth does not fold over itself, which a coarse one could not undo
	local function refine(size, stiffer)
		local finer = sewing.Cut(data, size, place)

		if cloth then sewing.Move(cloth, finer) end

		local own = table.shallow_copy(fabric)
		own.bend = fabric.bend * stiffer
		cloth, made = finer, make_constraints(finer, own)
	end

	refine(max(cell, 0.02), 40)
	collider.Raise(RAISED)
	run(
		cloth,
		made,
		collider,
		fabric,
		0.02,
		{seconds = 0.4, dt = 1 / 1500, gravity = 0, drag = 30, fastest = 1.5}
	)
	-- pulled down, here and while the arms go down, or it stays where it first caught
	run(
		cloth,
		made,
		collider,
		fabric,
		0.02,
		{seconds = 0.5, dt = 1 / 2500, gravity = GRAVITY * 4, drag = 8, rub = 0.02}
	)
	local lowered = {
		seconds = 0.8,
		dt = 1 / 3000,
		gravity = GRAVITY * 4,
		drag = 8,
		rub = 0.02,
		touch = true,
		raise = function(t)
			return RAISED * (1 - smoothstep(0, 0.7, t))
		end,
	}

	if cell >= 0.018 then
		run(cloth, made, collider, fabric, cell, lowered)
		return cloth
	end

	local middle = sqrt(cell * 0.02)
	refine(middle, 6)
	run(cloth, made, collider, fabric, middle, lowered)
	refine(cell, 1)
	run(
		cloth,
		made,
		collider,
		fabric,
		cell,
		{seconds = 0.3, dt = 1 / 5000, drag = 9, rub = 0.3, touch = true}
	)
	run(
		cloth,
		made,
		collider,
		fabric,
		cell,
		{seconds = 0.08, dt = 1 / 6000, drag = 45, rub = 0.7, touch = true}
	)
	return cloth
end

-- what of it goes on moving when it is worn, see goluwa/render3d/animation/worn_sheet.lua: a cloth of the same panels with as many points as
-- that can have. behind has for each of them which way is out of what it lies on, and how far away that is
local SHEET_CELL, SHEET_POINTS = 0.022, 2000

local function get_sheet(data, worn, body, cloth)
	local place, size = get_place(data, body.Joints, RAISED), SHEET_CELL
	local sheet = sewing.Cut(data, size, place)

	while sheet.point_count > SHEET_POINTS do
		size = size * max(sqrt(sheet.point_count / SHEET_POINTS), 1.02)
		sheet = sewing.Cut(data, size, place)
	end

	sewing.Move(cloth, sheet)
	sheet.V = nil
	local contact, behind = make_collider(worn, body).Contact, ffi.new("double[?]", sheet.point_count * 4)

	for i = 0, sheet.point_count - 1 do
		local o = i * 4
		local far
		far, behind[o], behind[o + 1], behind[o + 2] = contact(sheet.P[i * 3], sheet.P[i * 3 + 1], sheet.P[i * 3 + 2])
		behind[o + 3] = max(far - GAP, 0)
	end

	sheet.behind = behind
	return sheet
end

local SOURCES = {
	keep = 60,
	sources = {"lua/body/draping.lua", "lua/body/garments.lua", "lua/body/part_cache.lua"},
}
-- the last ones, as the same is needed again for what is seen from further away
local remembered, order = {}, {}

-- the cloth on a body of bodies.lua. key is what else worn depends on, detail is 1 for all of it and less for one with fewer corners
function draping.Get(data, worn, body, key, detail)
	key = body.Name .. "\n" .. table.serialize_sorted(data) .. "\n" .. key
	local cloth = remembered[key]

	if not cloth then
		local rough = detail < 1

		local function drape()
			local cloth = draping.Drape(data, worn, body, rough)
			cloth.V = nil
			cloth.sheet = get_sheet(data, worn, body, cloth)
			return cloth
		end

		if rough then return drape() end

		cloth = part_cache.Get("drapes", key, SOURCES, drape)
		remembered[key] = cloth
		order[#order + 1] = key

		if #order > 8 then remembered[table.remove(order, 1)] = nil end
	end

	if detail >= 1 then return cloth end

	local fewer = sewing.Cut(data, data.cell / detail, get_place(data, body.Joints, RAISED))
	sewing.Move(cloth, fewer)
	fewer.sheet = cloth.sheet
	return fewer
end

return draping
