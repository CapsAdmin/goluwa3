local ffi = require("ffi")
local sewing = import("lua/body/sewing.lua")
local part_cache = import("lua/body/part_cache.lua")
local cloth_solver = import("lua/body/cloth_solver.lua")
local lua_compute = import("goluwa/render/lua_compute.lua")
local cloth_kernel = import("lua/body/cloth_kernel.lua")
local cloth_threads = import("lua/body/cloth_threads.lua")
local shoes = import("lua/body/shoes.lua")
local abs, floor, max, min, sqrt = math.abs, math.floor, math.max, math.min, math.sqrt
local sin, cos, pi, exp = math.sin, math.cos, math.pi, math.exp
-- lets cloth that is cut out of panels (sewing.lua) fall on a body, once, so that its folds are where they come from by themselves.
-- It is sewn around the raised arms, then they go down to where they are on the body that clothes are made on. That is done with
-- a coarse cloth first and with finer ones after that, which only have to find the smaller folds
local draping = {}
local GRAVITY = 9.8
local SOFT = cloth_solver.Soft
local CELL = 0.008

local function smoothstep(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

local function union(a, b)
	local h = max(SOFT - abs(a - b), 0) / SOFT
	return min(a, b) - h * h * SOFT / 4
end

-- how far from sewn cloth that is worn below it is still known, and how much room there is on top of that for its pockets
local NEAR_CLOTH, ON_SEWN = 0.02, 0.003

-- makes the distances of a grid smaller around sewn cloth, which is not where its solid is. Next to each of its points it is a plane,
-- of which it is the middle, as a step in it shakes the cloth on top
local function add_cloth(data, nx, ny, nz, low, cloth, on_arm, room)
	local P, N, on = cloth.P, ffi.new("double[?]", cloth.point_count * 3), {}
	local triangles, point = cloth.triangles, cloth.point

	for t = 0, cloth.triangle_count - 1 do
		local a, b, c = point[triangles[t * 3]] * 3,
		point[triangles[t * 3 + 1]] * 3,
		point[triangles[t * 3 + 2]] * 3
		local ux, uy, uz = P[b] - P[a], P[b + 1] - P[a + 1], P[b + 2] - P[a + 2]
		local vx, vy, vz = P[c] - P[a], P[c + 1] - P[a + 1], P[c + 2] - P[a + 2]
		local x, y, z = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx

		for k = 0, 2 do
			local o = k == 0 and a or k == 1 and b or c
			N[o], N[o + 1], N[o + 2] = N[o] + x, N[o + 1] + y, N[o + 2] + z
		end
	end

	for i = 0, cloth.count - 1 do
		if (cloth.panels[cloth.panel[i]].on == "arm") == on_arm then
			on[point[i]] = true
		end
	end

	local best, planes = ffi.new("float[?]", nx * ny * nz), ffi.new("float[?]", nx * ny * nz)
	local shares = ffi.new("float[?]", nx * ny * nz)

	for i = 0, nx * ny * nz - 1 do
		best[i] = NEAR_CLOTH * NEAR_CLOTH
	end

	local function add(x, y, z, ax, ay, az)
		for iz = max(floor((z - NEAR_CLOTH - low[3]) / CELL), 0), min(floor((z + NEAR_CLOTH - low[3]) / CELL) + 1, nz - 1) do
			for iy = max(floor((y - NEAR_CLOTH - low[2]) / CELL), 0), min(floor((y + NEAR_CLOTH - low[2]) / CELL) + 1, ny - 1) do
				for ix = max(floor((x - NEAR_CLOTH - low[1]) / CELL), 0), min(floor((x + NEAR_CLOTH - low[1]) / CELL) + 1, nx - 1) do
					local dx, dy, dz = low[1] + ix * CELL - x, low[2] + iy * CELL - y, low[3] + iz * CELL - z
					local squared, at = dx * dx + dy * dy + dz * dz, (iz * ny + iy) * nx + ix

					if squared < NEAR_CLOTH * NEAR_CLOTH then
						local share = exp(-squared / (0.007 * 0.007))
						best[at] = min(best[at], squared)
						shares[at] = shares[at] + share
						planes[at] = planes[at] + (dx * ax + dy * ay + dz * az - room) * share
					end
				end
			end
		end
	end

	for i in pairs(on) do
		local o = i * 3
		local turn = P[o + 2] < 0 and -1 or 1
		local x, y, z = P[o], P[o + 1], P[o + 2] * turn
		local ax, ay, az = N[o], N[o + 1], N[o + 2] * turn
		local length = max(sqrt(ax * ax + ay * ay + az * az), 1e-12)
		ax, ay, az = ax / length, ay / length, az / length
		add(x, y, z, ax, ay, az)

		-- the other side is a mirror image, and in the middle they are the same, or cloth on top is pushed together there
		if z < NEAR_CLOTH * 2 then add(x, y, -z, ax, ay, -az) end
	end

	for i = 0, nx * ny * nz - 1 do
		if shares[i] > 0 then
			local near = 1 - smoothstep(NEAR_CLOTH * 0.5, NEAR_CLOTH, sqrt(best[i]))
			data[i] = data[i] + min(planes[i] / shares[i] - data[i], 0) * near
		end
	end
end

-- the distance f(x, y, side) in a box, to look up quickly
local function make_grid(f, low, high, cloths, on_arm, room)
	local nx, ny, nz = floor((high[1] - low[1]) / CELL) + 2,
	floor((high[2] - low[2]) / CELL) + 2,
	floor((high[3] - low[3]) / CELL) + 2
	local data, o = ffi.new("float[?]", nx * ny * nz), 0

	-- a solid is only there for one side
	local function on_side(x, y, z)
		return f(x, y, abs(z))
	end

	if lua_compute.IsAvailable() then
		lua_compute.RunGrid(on_side, low, CELL, nx, ny, nz, data)
	else
		for iz = 0, nz - 1 do
			for iy = 0, ny - 1 do
				for ix = 0, nx - 1 do
					data[o] = on_side(low[1] + ix * CELL, low[2] + iy * CELL, low[3] + iz * CELL)
					o = o + 1
				end
			end
		end
	end

	for _, cloth in ipairs(cloths) do
		add_cloth(data, nx, ny, nz, low, cloth, on_arm, room or ON_SEWN)
	end

	return {data = data, grid = cloth_solver.NewGrid(data, nx, ny, nz, low, CELL)}
end

-- of each cloth, by the solid
local fields = table.weak("k")

-- how far a place is from sewn cloth on the trunk, or from its solid(x, y, z) where that is further out. For what lies on it
function draping.GetField(solid, cloth)
	fields[cloth] = fields[cloth] or table.weak("k")

	if fields[cloth][solid] then return fields[cloth][solid] end

	local found = make_grid(solid, {-0.3, 0.9, -0.02}, {0.3, 1.66, 0.36}, {cloth}, false, 0.003)

	local function field(x, y, z)
		return (cloth_solver.ReadGrid(found.grid, x, y, abs(z)))
	end

	fields[cloth][solid] = field
	return field
end

-- there are pockets and loops on what is worn under it, which are not in the distance from that
local ON_CLOTH = 0.0055
-- how much room there is for the cloth of both legs from the middle on, under the crotch
local BETWEEN_LEGS = 0.012

local function get_has_legs(data)
	for _, panel in ipairs(data.panels) do
		if panel.on == "leg_front" or panel.on == "leg_back" then return true end
	end

	return false
end

-- what the cloth lies on. raise(angle) turns the arms up at the shoulders, contact(x, y, z) is how far a place is from it and which
-- way is out
local function make_collider(worn, body, data)
	local has_legs = get_has_legs(data)
	-- what is sewn and worn below it
	local cloths = worn.get_cloths and worn.get_cloths() or {}
	local joints = body.Joints
	local crotch = -math.huge

	if has_legs then
		crotch = joints.knee[2]

		while
			crotch < joints.hip[2] and
			union(body.Trunk(0.02, crotch, 0), body.Leg(0.02, crotch, 0)) > 0
		do
			crotch = crotch + 0.002
		end
	end

	local shoe = has_legs and shoes.GetDistance(body)
	local pads = {}

	for i, pad in ipairs(data.pads or {}) do
		local a, b, r = pad.from, pad.to, pad.radius
		local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
		local squared = ux * ux + uy * uy + uz * uz
		pads[i] = function(x, y, side)
			local px, py, pz = x - a[1], y - a[2], side - a[3]
			local t = min(max((px * ux + py * uy + pz * uz) / squared, 0), 1)
			local dx, dy, dz = px - ux * t, py - uy * t, pz - uz * t
			return sqrt(dx * dx + dy * dy + dz * dz) - r[1] - (r[2] - r[1]) * t
		end
	end

	local trunk = make_grid(
		function(x, y, side)
			local d = union(worn.trunk(x, y, side), worn.leg(x, y, side))
			local over = union(body.Trunk(x, y, side), body.Leg(x, y, side)) - d
			d = d - ON_CLOTH * smoothstep(0, 0.002, over)
			d = union(d, worn.neck(x, y, side))

			for i = 1, #pads do
				d = union(d, pads[i](x, y, side))
			end

			-- the thighs almost touch, and cloth that is pinched between them gets knots
			if has_legs then
				d = max(d, min(BETWEEN_LEGS - side, crotch - y))

				if y < 0.2 then d = union(d, shoe(x, y, side)) end
			end

			return d
		end,
		{-0.3, has_legs and 0.04 or 0.6, -0.02},
		{0.3, 1.66, 0.36},
		cloths,
		false
	)
	local arm = make_grid(worn.arm, {-0.24, 0.9, 0.06}, {0.16, 1.62, 0.7}, cloths, true)
	local sy, sz = joints.shoulder[2], joints.shoulder[3]
	local c, s = 1, 0
	local self = {}

	function self.Raise(angle)
		c, s = cos(angle), sin(angle)
	end

	-- a direction along an arm, as it is now
	function self.Turn(x, y, z)
		return x, y * c + z * s, z * c - y * s
	end

	function self.Contact(x, y, z)
		return cloth_solver.GetContact(trunk.grid, arm.grid, sy, sz, c, s, x, y, z)
	end

	function self.Write(settings)
		settings.trunk, settings.arm, settings.shoulder_y, settings.shoulder_z = trunk.grid, arm.grid, sy, sz
	end

	function self.GetTurn()
		return c, s
	end

	return self
end

-- a random order, so that the cloth does not pull into the one it is worked out in
local function shuffle(count)
	local order, state = ffi.new("int32_t[?]", count), 1234567

	for i = 0, count - 1 do
		order[i] = i
	end

	for i = count, 2, -1 do
		state = (state * 16807) % 2147483647
		local k = state % i
		order[i - 1], order[k] = order[k], order[i - 1]
	end

	return order
end

-- what holds a cloth together: edges that keep their length, and pairs of triangles that keep flat
local function make_constraints(cloth, fabric)
	local count = cloth.point_count
	local mass = ffi.new("double[?]", count)
	local X, Y, shorter, triangles, point = cloth.X, cloth.Y, cloth.shorter, cloth.triangles, cloth.point
	local fuller = {}

	for i, panel in ipairs(cloth.panels) do
		fuller[i] = {}

		for k, spot in ipairs(panel.fuller or {}) do
			local angle = math.rad(spot.angle or 90)
			fuller[i][k] = {
				x = spot.at[1],
				y = spot.at[2],
				radius = spot.radius,
				dx = cos(angle),
				dy = sin(angle),
				more = spot.more,
			}
		end
	end

	local function get_length(a, b)
		local x, y = (X[a] - X[b]) * (shorter[a] + shorter[b]) / 2, Y[a] - Y[b]
		local spots = fuller[cloth.panel[a]]

		-- where a panel is fuller it is longer than it was cut, one way
		for i = 1, #spots do
			local spot = spots[i]
			local dx, dy = (X[a] + X[b]) / 2 - spot.x, (Y[a] + Y[b]) / 2 - spot.y
			local share = max(1 - (dx * dx + dy * dy) / (spot.radius * spot.radius), 0)
			local more = (x * spot.dx + y * spot.dy) * spot.more * share * share
			x, y = x + spot.dx * more, y + spot.dy * more
		end

		return sqrt(x * x + y * y)
	end

	local most = cloth.triangle_count * 3
	local edge_count, by_key = 0, {}
	local ends, lengths, met = ffi.new("int32_t[?]", most * 2),
	ffi.new("double[?]", most),
	ffi.new("int32_t[?]", most)
	local panel_of = ffi.new("int32_t[?]", most)
	-- of the two triangles at an edge: the point across from it, how far that is from both ends, and the area
	local across, sides = ffi.new("int32_t[?]", most * 2), ffi.new("double[?]", most * 6)

	local function add_side(from, to, other, length, far_from, far_to, area)
		local p, q = point[from], point[to]
		mass[p] = mass[p] + area * fabric.weight / 3

		if p > q then
			from, to, p, q, far_from, far_to = to, from, q, p, far_to, far_from
		end

		local key = p * count + q
		local edge = by_key[key]

		if not edge then
			edge = edge_count
			edge_count = edge_count + 1
			by_key[key] = edge
			ends[edge * 2], ends[edge * 2 + 1] = p, q
			panel_of[edge] = cloth.panel[from]
		end

		local side = met[edge]
		met[edge] = side + 1
		lengths[edge] = lengths[edge] + length

		if side < 2 then
			local o = edge * 2 + side
			across[o] = point[other]
			sides[o * 3], sides[o * 3 + 1], sides[o * 3 + 2] = far_from, far_to, area
		end
	end

	for t = 0, cloth.triangle_count - 1 do
		local i, j, k = triangles[t * 3], triangles[t * 3 + 1], triangles[t * 3 + 2]
		local a, b, c = get_length(i, j), get_length(j, k), get_length(k, i)
		local half = (a + b + c) / 2
		local area = sqrt(max(half * (half - a) * (half - b) * (half - c), 1e-14))
		add_side(i, j, k, a, c, b, area)
		add_side(j, k, i, b, a, c, area)
		add_side(k, i, j, c, b, a, area)
	end

	local stiffness, squash = {}, {}

	for i, panel in ipairs(cloth.panels) do
		stiffness[i] = panel.band and fabric.band or 1

		-- what is pushed up has to fold
		if panel.pushed then stiffness[i] = min(5 / (fabric.stiffer or 1), 1) end

		squash[i] = panel.squash or fabric.squash
	end

	local made = {
		count = count,
		P = cloth.P,
		edge_count = edge_count,
		edges = ffi.new("int32_t[?]", edge_count * 2),
		lengths = ffi.new("double[?]", edge_count),
		squash = ffi.new("double[?]", edge_count),
		bend_count = 0,
		bends = ffi.new("int32_t[?]", edge_count * 4),
		weights = ffi.new("double[?]", edge_count * 4),
		softness = ffi.new("double[?]", edge_count),
		inverse = ffi.new("double[?]", count),
	}

	for i = 0, count - 1 do
		made.inverse[i] = 1 / mass[i]
	end

	local order = shuffle(edge_count)

	for i = 0, edge_count - 1 do
		local edge = order[i]
		local length = lengths[edge] / met[edge]
		local p, q = ends[edge * 2], ends[edge * 2 + 1]
		made.edges[i * 2], made.edges[i * 2 + 1], made.lengths[i] = p, q, length
		made.squash[i] = squash[panel_of[edge]]

		if met[edge] > 1 then
			local a = edge * 6
			local b = a + 3
			-- how flat the corners at both ends are, in both triangles. Not with ^ 2, which is not the same to the last bit once it
			-- is compiled, and the folds would be others
			local a_more = sides[a] * sides[a] - sides[a + 1] * sides[a + 1]
			local b_more = sides[b] * sides[b] - sides[b + 1] * sides[b + 1]
			local ap = (length * length + a_more) / (4 * sides[a + 2])
			local aq = (length * length - a_more) / (4 * sides[a + 2])
			local bp = (length * length + b_more) / (4 * sides[b + 2])
			local bq = (length * length - b_more) / (4 * sides[b + 2])
			local n = made.bend_count
			local o = n * 4
			made.bends[o], made.bends[o + 1] = p, q
			made.bends[o + 2], made.bends[o + 3] = across[edge * 2], across[edge * 2 + 1]
			made.weights[o], made.weights[o + 1] = aq + bq, ap + bp
			made.weights[o + 2], made.weights[o + 3] = -ap - aq, -bp - bq
			made.softness[n] = (sides[a + 2] + sides[b + 2]) / 3 / (fabric.bend * stiffness[panel_of[edge]])
			made.bend_count = n + 1
		end
	end

	-- what is next to each point, and what is across from it
	local first = ffi.new("int32_t[?]", count + 1)
	local near = ffi.new("int32_t[?]", (made.edge_count + made.bend_count) * 2)

	for step = 1, 2 do
		local function add(p, q)
			if step == 1 then
				first[p + 1], first[q + 1] = first[p + 1] + 1, first[q + 1] + 1
			else
				first[p], first[q] = first[p] - 1, first[q] - 1
				near[first[p]], near[first[q]] = q, p
			end
		end

		for i = 0, made.edge_count - 1 do
			add(made.edges[i * 2], made.edges[i * 2 + 1])
		end

		for i = 0, made.bend_count - 1 do
			add(made.bends[i * 4 + 2], made.bends[i * 4 + 3])
		end

		if step == 1 then
			-- where each of them ends, which goes back to where it starts
			for i = 1, count do
				first[i] = first[i] + first[i - 1]
			end

			for i = 0, count - 1 do
				first[i] = first[i + 1]
			end
		end
	end

	made.near_first, made.near = first, near
	return made
end

-- where things are looked up again
local EVERY = 1 / 500

-- info: seconds, dt, gravity, drag (how fast it comes to rest, 1/s), rub, touch (whether it feels itself), raise(share of the
-- time that has gone), and fastest
local function run(cloth, made, collider, fabric, cell, info)
	local count, x, holds = cloth.point_count, cloth.P, cloth.holds
	cloth.V = cloth.V or ffi.new("double[?]", count * 3)
	local every = max(floor(EVERY / info.dt + 0.5), 1)
	local rounds = floor(info.seconds / info.dt / every + 0.5)
	local soft = 1 / (info.dt * info.dt)
	local settings = {
		-- how often things are looked up again, and how many steps of dt seconds there are each time
		rounds = rounds,
		every = every,
		dt = info.dt,
		-- 1 / dt ^ 2, which how much something gives is multiplied with, and that of an edge that is too long
		soft = soft,
		stretch = fabric.stretch * soft,
		-- how much of its speed is left after a step, and the most it can have
		keep = exp(-info.drag * info.dt),
		fastest = info.fastest or 3,
		gravity = info.gravity or GRAVITY,
		rub = info.rub or 0,
		-- whether it feels itself, how far apart its points are then, and how far it is from what it lies on
		touch = info.touch or false,
		thickness = cell * 0.62,
		gap = fabric.gap,
		-- numbers for each point
		heavy = cloth.heavy,
		snug = cloth.snug,
		lowest = cloth.lowest,
		pins = cloth.pins,
		holds = holds,
		-- for each round: the cosine and sine of how far the arms are up, and for what is held how much of the slack there still is
		-- and which way the arms go
		turn = ffi.new("double[?]", rounds * 2),
		slack = ffi.new("double[?]", rounds),
		axes = ffi.new("double[?]", rounds * 18),
	}
	-- the grids of the distance, and where the shoulders are
	collider.Write(settings)

	for round = 0, rounds - 1 do
		local gone = (round + 1) / rounds

		if info.raise then collider.Raise(info.raise(gone)) end

		settings.turn[round * 2], settings.turn[round * 2 + 1] = collider.GetTurn()

		if holds then
			if info.push then holds.slack = info.push(gone) end

			holds.Turn(collider, settings.axes + round * 18)
			settings.slack[round] = holds.slack
		end
	end

	local solver = cloth_kernel.IsAvailable() and cloth_kernel or cloth_threads
	solver.Run(settings, made, x, cloth.V)

	for i = 0, count * 3 - 1 do
		if x[i] ~= x[i] then error("the cloth was torn apart", 0) end
	end
end

-- a function(panel, x, y) for sewing.Cut: how a panel is put around a body whose arms are raised by an angle. The height in a panel
-- for the front or the back is that on the body, one for an arm goes down from the shoulder
-- how much longer a sleeve is than how far down the arm it goes once it is pushed up
local function get_slack(data)
	local slack = 0

	for _, panel in ipairs(data.panels) do
		if panel.pushed then
			for _, edge in ipairs(panel.edges) do
				for _, p in ipairs(edge.points) do
					slack = max(slack, panel.pushed - p[2])
				end
			end
		end
	end

	return slack
end

local function get_place(data, joints, raised)
	local widths = {}

	for _, panel in ipairs(data.panels) do
		for _, edge in ipairs(panel.edges or {}) do
			for _, p in ipairs(edge.points) do
				widths[panel.name] = max(widths[panel.name] or 0, abs(p[1]))
			end
		end
	end

	local slack = get_slack(data)
	local S, E, W = joints.shoulder, joints.elbow, joints.wrist
	local c, s = cos(raised), sin(raised)

	local function raise(p)
		local dy, dz = p[2] - S[2], p[3] - S[3]
		return {p[1], S[2] + dy * c + dz * s, S[3] + dz * c - dy * s}
	end

	local elbow, wrist = raise(E), raise(W)
	local H, K, F = joints.hip, joints.knee, joints.ankle

	-- around a leg, and from the crotch up around the trunk. x is how far out it is from the middle of the leg, y the height
	local function get_leg_place(panel, x, y)
		local turn = panel.on == "leg_back" and -1 or 1
		local a, b = H, K

		if y < K[2] then a, b = K, F end

		local t = max((a[2] - y) / (a[2] - b[2]), 0)
		local cx, cz = a[1] + (b[1] - a[1]) * t, a[3] + (b[3] - a[3]) * t
		local thick = y < K[2] and 0.055 or 0.055 + 0.04 * smoothstep(K[2], H[2] - 0.1, y)
		local angle = max(min(x / (thick * 1.65), 1.1), -1.1) * pi / 2
		local lx, lz = cx + cos(angle) * thick * turn, cz + sin(angle) * thick
		-- the trunk is an oval around both
		local side = max(x + 0.105, 0)
		local wide, deep = 0.2, 0.135
		angle = min(side / 0.27, 1) * pi / 2
		local up = smoothstep(H[2] - 0.13, H[2] - 0.05, y)
		local tx, tz = 0.01 + cos(angle) * deep * turn, sin(angle) * wide

		-- what goes between the legs
		if x < -0.105 then tx, tz = tx * max(1 + (x + 0.105) / 0.1, 0), 0 end

		return {lx + (tx - lx) * up, y, (lz + (tz - lz) * up) * panel.side},
		{
			(
				lx - cx
			) * (
				1 - up
			) + tx * up,
			0,
			(
				(
					lz - cz
				) * (
					1 - up
				) + tz * up
			) * panel.side,
		}
	end

	return function(panel, x, y)
		local width = widths[panel.name]

		if panel.on == "leg_front" or panel.on == "leg_back" then
			return get_leg_place(panel, x, y)
		end

		if panel.on == "arm" then
			-- it begins as long as it is, and is pushed up later
			if panel.hold then y = y - slack end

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
		-- one of two halves with an open front between them
		local half = panel.side == -1 and -1 or 1
		return {0.02 - 0.05 * up + forward * turn, y + 0.03 + 0.03 * up, side * half},
		{cos(angle) * turn, 0, sin(angle) * half}
	end
end

-- the outline of the body at a height, from the middle of the front to that of the back: at(share, behind) is a place on it and which way
-- is out. share is how far that is from the middle of the front, or of the back, to the side
local function get_waist(body, height)
	local COUNT = 90
	local xs, zs, lengths, side = {}, {}, {[0] = 0}, 0

	for i = 0, COUNT do
		local angle = pi * i / COUNT
		local dx, dz, out = math.cos(angle), math.sin(angle), 0.35

		while out > 0 do
			local d = union(body.Trunk(dx * out, height, dz * out), body.Leg(dx * out, height, dz * out))

			if d < 0.001 then break end

			out = out - max(d * 0.5, 0.0005)
		end

		xs[i], zs[i] = dx * out, dz * out

		if i > 0 then
			lengths[i] = lengths[i - 1] + sqrt((xs[i] - xs[i - 1]) ^ 2 + (zs[i] - zs[i - 1]) ^ 2)
		end

		if zs[i] > zs[side] then side = i end
	end

	return function(share, behind)
		local at = behind and
			lengths[COUNT] - share * (
				lengths[COUNT] - lengths[side]
			)
			or
			share * lengths[side]
		local i = 1

		while i < COUNT and lengths[i] < at do
			i = i + 1
		end

		local f = (at - lengths[i - 1]) / max(lengths[i] - lengths[i - 1], 1e-9)
		local tx, tz = xs[i] - xs[i - 1], zs[i] - zs[i - 1]
		local length = max(sqrt(tx * tx + tz * tz), 1e-9)
		return xs[i - 1] + tx * f, zs[i - 1] + tz * f, tz / length, -tx / length
	end
end

-- what is tucked in stays between the body and what is worn on that: which points, and where they are
local function get_pins(data, cloth, body)
	local places, count = {}, 0
	local widths, waists = {}, {}

	if data.tuck and data.tuck.around then
		for i = 0, cloth.count - 1 do
			local name = cloth.panels[cloth.panel[i]].name
			local deep = sewing.GetTucked(data.tuck, name, cloth.X[i], cloth.Y[i])

			if deep and deep > 0 then
				widths[name] = max(widths[name] or 0, math.abs(cloth.X[i]))
			end
		end
	end

	for i = 0, cloth.count - 1 do
		local x, y = cloth.X[i], cloth.Y[i]
		local deep = sewing.GetTucked(data.tuck, cloth.panels[cloth.panel[i]].name, x, y)

		if deep and deep > 0 and data.tuck.around and not places[cloth.point[i]] then
			local panel = cloth.panels[cloth.panel[i]]
			local row = floor((data.tuck.y - deep) / 0.004 + 0.5)
			waists[row] = waists[row] or get_waist(body, row * 0.004)
			local px, pz, ox, oz = waists[row](min(math.abs(x) / widths[panel.name], 1), panel.on == "back")
			local out = 0.004 * (1 - smoothstep(0, 0.012, deep))
			places[cloth.point[i]] = {px + ox * out, data.tuck.y - deep, (pz + oz * out) * (x < 0 and -1 or 1)}
			count = count + 1
		elseif deep and deep > 0 and not places[cloth.point[i]] then
			local height, side = data.tuck.y - deep, x * data.tuck.squeeze
			local forward = 0.3

			while forward > 0 do
				local d = union(body.Trunk(forward, height, abs(side)), body.Leg(forward, height, abs(side)))

				if d < 0.001 then break end

				forward = forward - max(d * 0.5, 0.0005)
			end

			-- it comes out over the edge
			places[cloth.point[i]] = {forward + 0.004 * (1 - smoothstep(0, 0.012, deep)), height, side}
			count = count + 1
		end
	end

	if count == 0 then return end

	local pins = {
		count = count,
		points = ffi.new("int32_t[?]", count),
		places = ffi.new("double[?]", count * 3),
	}
	local n = 0

	for point, place in pairs(places) do
		pins.points[n] = point

		for k = 0, 2 do
			pins.places[n * 3 + k] = place[k + 1]
		end

		n = n + 1
	end

	return pins
end

-- how far a place of a sleeve that is pushed up can be from where it would be if all of it were as close together
local LOOSE = 0.009
-- how far down the arm the top of a sleeve begins
local DOWN = 0.018

-- a tight cuff stays as far down the arm as it is put. The sleeve that is pushed up behind it holds on to the arm all along, or it would slide
-- over the cuff in one piece instead of folding
local function get_holds(data, cloth, joints)
	local S, E, W = joints.shoulder, joints.elbow, joints.wrist
	local slack, found, count = get_slack(data), {}, 0
	local ux, uy, uz = E[1] - S[1], E[2] - S[2], E[3] - S[3]
	local lx, ly, lz = W[1] - E[1], W[2] - E[2], W[3] - E[3]
	local upper, lower = sqrt(ux * ux + uy * uy + uz * uz), sqrt(lx * lx + ly * ly + lz * lz)
	ux, uy, uz = ux / upper, uy / upper, uz / upper
	lx, ly, lz = lx / lower, ly / lower, lz / lower

	for i = 0, cloth.count - 1 do
		local panel, point, y = cloth.panels[cloth.panel[i]], cloth.point[i], cloth.Y[i]
		local far, own, loose

		if panel.hold then
			far, own, loose = DOWN - y, slack, 0
		elseif panel.pushed and y < panel.pushed_from then
			local lowest = panel.pushed - slack
			far = DOWN - panel.pushed_from + (
					panel.pushed_from - y
				) * (
					panel.pushed_from - panel.pushed
				) / (
					panel.pushed_from - lowest
				)
			-- not level, so that the folds are not rings
			local down, around = (panel.pushed_from - y) / (panel.pushed_from - lowest), cloth.X[i] / 0.13 * pi
			far = far + sin(down * pi) * (
					0.011 * sin(around + 1 + panel.side * 0.9) + 0.006 * sin(around * 2 + down * 7 + panel.side)
				)
			own, loose = DOWN - y - far, LOOSE
		end

		if far and (not found[point] or loose == 0) then
			if not found[point] then count = count + 1 end

			found[point] = {far = far, slack = own, loose = loose, side = panel.side == 1 and 0 or 1}
		end
	end

	if count == 0 then return end

	local holds = {
		count = count,
		points = ffi.new("int32_t[?]", count),
		sides = ffi.new("int32_t[?]", count),
		-- how far down the arm, how much further before it is pushed up, how loose it is, how much of the direction of the upper and of the
		-- lower arm
		along = ffi.new("double[?]", count * 5),
		upper = upper,
		-- how much of the slack there still is
		slack = 1,
	}
	local n = 0

	for point, at in pairs(found) do
		holds.points[n], holds.sides[n] = point, at.side
		local low = smoothstep(upper - 0.09, upper + 0.09, at.far)
		local high = 1 - low
		local length = sqrt(high * high + low * low + 2 * high * low * (ux * lx + uy * ly + uz * lz))
		local h = n * 5
		holds.along[h], holds.along[h + 1], holds.along[h + 2] = at.far, at.slack, at.loose
		holds.along[h + 3], holds.along[h + 4] = high / length, low / length
		n = n + 1
	end

	-- axes gets down the upper arm, down the lower one and the shoulder, for each side
	function holds.Turn(collider, axes)
		local ax, ay, az = collider.Turn(ux, uy, uz)
		local bx, by, bz = collider.Turn(lx, ly, lz)

		for side = 0, 1 do
			local turn, o = side == 0 and 1 or -1, side * 9
			axes[o], axes[o + 1], axes[o + 2] = ax, ay, az * turn
			axes[o + 3], axes[o + 4], axes[o + 5] = bx, by, bz * turn
			axes[o + 6], axes[o + 7], axes[o + 8] = S[1], S[2], S[3] * turn
		end
	end

	return holds
end

-- how far the arms go up to sew it
local RAISED = 0.6
-- how much a waistband can go down, which it does where it lies in the hollow of a back
local SETTLE = 0.006

-- data: see garments.lua, body: that of bodies.lua, rough: only the coarse part of it, collider: what it lies on. before is one of about the same
-- panels that is worn already, which is only pulled to where they are now. Returns the cloth of sewing.Cut
local function drape(data, body, rough, collider, before)
	local joints = body.Joints
	local fabric = data.fabric
	local place = get_place(data, joints, RAISED)
	local cloth, made
	local cell = rough and max(data.cell, 0.018) or data.cell
	local has_legs = get_has_legs(data)
	local pull = has_legs and GRAVITY or GRAVITY * 4

	-- stiffer cloth does not fold over itself, which a coarse one could not undo
	local function refine(size, stiffer)
		local finer = sewing.Cut(data, size, place)

		-- trousers are buttoned around the waist, which holds them about where they are cut to be. Nothing else keeps them from sliding off
		if has_legs then
			finer.lowest = ffi.new("double[?]", finer.point_count)
			ffi.fill(finer.lowest, finer.point_count * 8)

			for i = 0, finer.count - 1 do
				if finer.panels[finer.panel[i]].band then
					local point = finer.point[i]
					finer.lowest[point] = finer.P[point * 3 + 1] - SETTLE
				end
			end
		end

		finer.pins, finer.holds = get_pins(data, finer, body), get_holds(data, finer, joints)
		finer.heavy = ffi.new("double[?]", finer.point_count)

		-- what is pushed up an arm stays there, and does not slide down over the cuff
		for i = 0, finer.count - 1 do
			finer.heavy[finer.point[i]] = finer.panels[finer.panel[i]].pushed and 0.05 or 1
		end

		finer.snug = ffi.new("double[?]", finer.point_count)

		for i = 0, finer.count - 1 do
			if finer.panels[finer.panel[i]].snug then finer.snug[finer.point[i]] = 1 end
		end

		if cloth then sewing.Move(cloth, finer) end

		local own = table.shallow_copy(fabric)
		own.bend, own.stiffer = fabric.bend * stiffer, stiffer
		cloth, made = finer, make_constraints(finer, own)
	end

	refine(max(cell, 0.02), 40)

	if before then
		sewing.Adapt(before, cloth, get_place(data, joints, 0))
		collider.Raise(0)

		if cloth.holds then cloth.holds.slack = 0 end

		run(
			cloth,
			made,
			collider,
			fabric,
			cell,
			{
				seconds = 0.25,
				dt = 1 / 3000,
				gravity = pull,
				drag = 8,
				rub = 0.02,
				touch = true,
			}
		)
		return cloth
	end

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
		{seconds = 0.5, dt = 1 / 2500, gravity = pull, drag = 8, rub = 0.02}
	)
	local lowered = {
		seconds = 0.8,
		dt = 1 / 3000,
		gravity = pull,
		drag = 8,
		rub = 0.02,
		touch = true,
		push = function(t)
			return 1 - smoothstep(0, 0.85, t)
		end,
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

	if cloth.holds then cloth.holds.slack = 0 end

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

-- worn is what it lies on: the distances of garments.lua
function draping.Drape(data, worn, body, rough)
	return drape(data, body, rough, make_collider(worn, body, data))
end

-- what of it goes on moving when it is worn, see goluwa/render3d/animation/worn_sheet.lua: a cloth of the same panels with as many points as
-- that can have. behind has for each of them which way is out of what it lies on, and how far away that is
local SHEET_CELL, SHEET_POINTS = 0.022, 2000

local function get_sheet(data, body, cloth, collider)
	local place = get_place(data, body.Joints, RAISED)
	-- about how large the cells are with as many points
	local size = max(SHEET_CELL, data.cell * sqrt(cloth.point_count / SHEET_POINTS))
	local sheet = sewing.Cut(data, size, place)

	while sheet.point_count > SHEET_POINTS do
		size = size * max(sqrt(sheet.point_count / SHEET_POINTS), 1.02)
		sheet = sewing.Cut(data, size, place)
	end

	sewing.Move(cloth, sheet)
	sheet.V = nil
	local contact, behind = collider.Contact, ffi.new("double[?]", sheet.point_count * 4)

	for i = 0, sheet.point_count - 1 do
		local o = i * 4
		local far
		far, behind[o], behind[o + 1], behind[o + 2] = contact(sheet.P[i * 3], sheet.P[i * 3 + 1], sheet.P[i * 3 + 2])
		behind[o + 3] = max(far - data.fabric.gap, 0)
	end

	sheet.behind = behind
	return sheet
end

local SOURCES = {
	keep = 60,
	sources = {
		"lua/body/draping.lua",
		"lua/body/shoes.lua",
		"lua/body/garments.lua",
		"lua/body/part_cache.lua",
	},
}
-- the last ones, as the same is needed again for what is seen from further away
local remembered, order = {}, {}

-- what the panels of a cloth are called and how many corners they have, those are the same when a slider is moved
local function get_layout(data, body)
	local out = {body.Name}

	for _, panel in ipairs(data.panels) do
		out[#out + 1] = panel.name .. " " .. tostring(panel.on) .. " " .. #(panel.edges or {})

		for _, edge in ipairs(panel.edges or {}) do
			out[#out + 1] = #edge.points
		end
	end

	return table.concat(out, "\n")
end

-- of each cloth, the ones with fewer corners by how much detail they have
local coarser = table.weak("k")

-- the cloth on a body of bodies.lua. key is what else worn depends on, detail is 1 for all of it and less for one with fewer corners
function draping.Get(data, worn, body, key, detail)
	local rough = detail < 1
	key = body.Name .. "\n" .. table.serialize_sorted(data) .. "\n" .. key
	-- both are there while a slider is moved
	local own_key = (rough and "rough\n" or "") .. key
	local cloth = remembered[own_key]

	if not cloth and rough and remembered[key] then
		own_key, cloth = key, remembered[key]
	end

	if not cloth then
		local layout, before = get_layout(data, body), nil

		for i = rough and #order or 0, 1, -1 do
			if remembered[order[i]].layout == layout then
				before = remembered[order[i]]

				break
			end
		end

		local function make()
			local collider = make_collider(worn, body, data)
			local cloth = drape(data, body, rough, collider, before)
			cloth.V, cloth.lowest, cloth.pins, cloth.holds, cloth.heavy, cloth.snug = nil, nil, nil, nil, nil, nil
			cloth.sheet = get_sheet(data, body, cloth, collider)
			return cloth
		end

		-- a look at something that is changed again soon is not written to the disk
		cloth = rough and make() or part_cache.Get("drapes", key, SOURCES, make)
		cloth.layout = layout
		remembered[own_key] = cloth
		order[#order + 1] = own_key

		if #order > 12 then remembered[table.remove(order, 1)] = nil end
	end

	if detail >= 1 then return cloth end

	coarser[cloth] = coarser[cloth] or {}
	local fewer = coarser[cloth][detail]

	if not fewer then
		fewer = sewing.Cut(data, data.cell / detail, get_place(data, body.Joints, RAISED))
		sewing.Move(cloth, fewer)
		fewer.sheet = cloth.sheet
		coarser[cloth][detail] = fewer
	end

	return fewer
end

return draping
