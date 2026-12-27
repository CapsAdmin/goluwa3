local shape = import("lua/body/shape.lua")
local garments = import("lua/body/garments.lua")
local steps = import("lua/body/garment_steps.lua")
-- where the numbers of a step are on the body, for the editor to draw them there and to let them be dragged. Everything
-- is in the meters of shape.lua
local guides = {}
local abs, cos, sin, sqrt, max, pi = math.abs, math.cos, math.sin, math.sqrt, math.max, math.pi
local COUNT = 48
local X, Y, Z = {1, 0, 0}, {0, 1, 0}, {0, 0, 1}
local BACK = {-1, 0, 0}
-- about where the outside of the clothes is, for what has only a height
local TRUNK = {middle = -0.01, forward = 0.17, side = 0.21}
local FOOT = {middle = 0.03, forward = 0.14, side = 0.06, at = 0.11}
local LIMB_RADIUS = {upper_arm = 0.07, lower_arm = 0.06, thigh = 0.1, shin = 0.08}
local NECK_RADIUS = 0.06
local kinds = {}

-- group: only the handles of one group are shown at a time, that of the line that is pointed at
local function add_line(self, points, group, closed)
	self.lines[#self.lines + 1] = {points = points, group = group, closed = closed}
end

-- key: which number of the step it is, axis: where it goes when that gets larger, rate: how much larger for each meter
local function add_handle(self, key, at, axis, group, rate)
	self.handles[#self.handles + 1] = {
		key = self.prefix .. "/" .. key,
		at = at,
		axis = axis,
		group = group,
		rate = rate or 1,
	}
end

local function add_ring(self, group, get)
	local points = {}

	for i = 1, COUNT do
		points[i] = {get(cos(i / COUNT * 2 * pi), sin(i / COUNT * 2 * pi))}
	end

	add_line(self, points, group, true)
end

-- circles around a point in the three directions
local function add_ball(self, at, rx, ry, rz, group)
	local x, y, z = at[1], at[2], at[3]

	add_ring(self, group, function(c, s)
		return x + c * rx, y + s * ry, z
	end)

	add_ring(self, group, function(c, s)
		return x + c * rx, y, z + s * rz
	end)

	add_ring(self, group, function(c, s)
		return x, y + c * ry, z + s * rz
	end)
end

local function add_spot(self, key, at, group)
	add_handle(self, key .. "/1", at, X, group)
	add_handle(self, key .. "/2", at, Y, group)
	add_handle(self, key .. "/3", at, {0, 0, self.side}, group)
end

-- a ring around the body at a height, which may depend on how far forward it is
local function add_level(self, key, get_height, around, group)
	around = around or TRUNK
	local side = around.at and around.at * self.side or 0

	add_ring(self, group, function(c, s)
		local x = around.middle + c * around.forward
		return x, get_height(x), side + s * around.side
	end)

	if key then
		local x = around.middle + around.forward
		add_handle(self, key, {x, get_height(x), side}, Y, group)
	end
end

local function flat(y)
	return function()
		return y
	end
end

local function add_limb_ring(self, name, down, group, key, rate)
	local limb, radius = self.body.Limbs[name][1], LIMB_RADIUS[name]

	add_ring(self, group, function(c, s)
		local x, y, z = limb.World(down, c * radius, s * radius)
		return x, y, z * self.side
	end)

	if key then
		local x, y, z = limb.World(down, 0, radius)
		local x2, y2, z2 = limb.World(down + 1, 0, radius)
		add_handle(
			self,
			key,
			{x, y, z * self.side},
			{x2 - x, y2 - y, (z2 - z) * self.side},
			group,
			rate
		)
	end
end

function kinds.profile(self, step)
	for i, station in ipairs(step.stations) do
		local y, middle, wide, front, back, square = unpack(station)
		local power = 2 / square

		local function get(c, s)
			local x = abs(c) ^ power * (c > 0 and front or -back)
			return middle + x, y, abs(s) ^ power * wide * (s > 0 and 1 or -1)
		end

		local key = "stations/" .. i .. "/"
		add_ring(self, i, get)
		add_handle(self, key .. 1, {get(cos(pi / 4), sin(pi / 4) * self.side)}, Y, i)
		add_handle(self, key .. 2, {middle, y, 0}, X, i)
		add_handle(self, key .. 3, {middle, y, wide * self.side}, {0, 0, self.side}, i)
		add_handle(self, key .. 4, {middle + front, y, 0}, X, i)
		add_handle(self, key .. 5, {middle - back, y, 0}, BACK, i)
	end
end

function kinds.limb(self, step)
	local info = self.body.Limbs[step.limb]
	local limb = shape.Limb(info[2], info[3], step.stations)

	local function world(s, u, v)
		local x, y, z = limb.World(s, u, v)
		return x, y, z * self.side
	end

	local function get_axis(s, u, v)
		local x, y, z = world(0, 0, 0)
		local x2, y2, z2 = world(s, u, v)
		return {x2 - x, y2 - y, z2 - z}
	end

	local down, forward, outward = get_axis(1, 0, 0), get_axis(0, 1, 0), get_axis(0, 0, 1)

	for i, station in ipairs(step.stations) do
		local s, u, v, deep, wide = unpack(station)
		local key = "stations/" .. i .. "/"

		add_ring(self, i, function(c, n)
			return world(s, u + c * deep, v + n * wide)
		end)

		add_handle(self, key .. 1, {world(s, u + deep * 0.707, v - wide * 0.707)}, down, i)
		add_handle(self, key .. 2, {world(s, u, v)}, forward, i)
		add_handle(self, key .. 3, {world(s, u, v)}, outward, i)
		add_handle(self, key .. 4, {world(s, u + deep, v)}, forward, i)
		add_handle(self, key .. 5, {world(s, u, v + wide)}, outward, i)
	end
end

function kinds.over(self, step)
	if step.above > 0 then add_level(self, "above", flat(step.above)) end

	if step.fade[3] ~= 0 then
		add_level(self, "fade/1", flat(step.fade[1]))
		add_level(self, "fade/2", flat(step.fade[2]))
	end
end

local function add_rod(self, a, b, radius)
	add_line(self, {a, b})
	add_ball(self, a, radius[1], radius[1], radius[1])
	add_ball(self, b, radius[2], radius[2], radius[2])
end

function kinds.capsule(self, step)
	local middle = step.across[1] or 0
	local from, to, radius = step.from, step.to, step.radius

	for _, turn in ipairs(step.across[1] and {1, -1} or {1}) do
		local a = {middle + from[1] * turn, from[2], from[3] * self.side}
		local b = {middle + to[1] * turn, to[2], to[3] * self.side}
		add_rod(self, a, b, radius)

		if turn == 1 then
			add_spot(self, "from", a)
			add_spot(self, "to", b)
			add_handle(self, "radius/1", {a[1], a[2] + radius[1], a[3]}, Y)
			add_handle(self, "radius/2", {b[1], b[2] - radius[2], b[3]}, {0, -1, 0})
		end
	end

	if step.across[1] then
		add_handle(self, "across/1", {middle, from[2], from[3] * self.side}, X)
	end
end

function kinds.ball(self, step)
	local at, size = {step.at[1], step.at[2], step.at[3] * self.side}, step.size
	add_ball(self, at, size[1], size[2], size[3])
	add_spot(self, "at", at)
	add_handle(self, "size/1", {at[1] + size[1], at[2], at[3]}, X)
	add_handle(self, "size/2", {at[1], at[2] + size[2], at[3]}, Y)
	add_handle(self, "size/3", {at[1], at[2], at[3] + size[3] * self.side}, {0, 0, self.side})
end

function kinds.padding(self, step)
	local ends = {}

	for i, key in ipairs{"inner", "outer"} do
		local y, side, radius = unpack(step[key])
		local at = {step.middle, y, side * self.side}
		ends[i] = at

		add_ring(self, nil, function(c, s)
			return at[1] + c * radius / step.depth[i], y + s * radius, at[3]
		end)

		add_handle(self, key .. "/1", at, Y)
		add_handle(self, key .. "/2", at, {0, 0, self.side})
		add_handle(self, key .. "/3", {at[1], y - radius, at[3]}, {0, -1, 0})
	end

	add_line(self, ends)
	add_handle(self, "middle", ends[1], X)
end

function kinds.folds(self, step)
	add_limb_ring(self, step.limb, step.at, nil, "at")
	add_limb_ring(self, step.limb, step.at - step.reach)
	add_limb_ring(self, step.limb, step.at + step.reach, nil, "reach")
end

function kinds.wrinkles(self, step)
	if step.limb ~= "trunk" then return kinds.folds(self, step) end

	add_level(self, "at", flat(step.at))
	add_level(self, "reach", flat(step.at + step.reach))
	add_level(self, nil, flat(step.at - step.reach))
end

function kinds.drawn(self, step)
	local at, reach = {step.at[1], step.at[2], step.at[3] * self.side}, step.reach
	add_ball(self, at, reach, reach, reach)
	add_spot(self, "at", at)
	add_handle(self, "reach", {at[1], at[2] + reach, at[3]}, Y)
end

function kinds.cuff(self, step)
	add_limb_ring(self, step.limb, step.at, nil, "at")
end

function kinds.pull(self, step)
	local at = {self.surface(step.y, 0), step.y, 0}

	add_ring(self, nil, function(c, s)
		local y, z = step.y + s * step.reach, c * step.reach
		return self.surface(y, z), y, z
	end)

	add_handle(self, "y", at, Y)
	add_handle(self, "reach", {self.surface(step.y + step.reach, 0), step.y + step.reach, 0}, Y)
end

function kinds.tucked(self, step)
	add_level(self, "y", flat(step.y))
	add_level(self, "reach", flat(step.y + step.reach))
end

-- a ring so far from the neck, leaning as it does
local function add_neck_ring(self, gap, get_height, key, gap_key)
	local neck, radius = self.body.Joints.neck, NECK_RADIUS + gap

	-- the middle of the neck is in front of its bones
	local function get_middle(y)
		return neck[1] + 0.029 + (y - neck[2]) * 0.18
	end

	local function get(c, s)
		local y = neck[2]

		-- the height is where the neck is, which leans with the height
		for _ = 1, 4 do
			y = get_height(get_middle(y) + c * radius)
		end

		return get_middle(y) + c * radius, y, s * radius
	end

	add_ring(self, nil, get)

	if key then add_handle(self, key, {get(1, 0)}, Y) end

	if gap_key then
		add_handle(self, gap_key, {get(0, self.side)}, {0, 0, self.side})
	end
end

function kinds.collar(self, step)
	add_neck_ring(self, step.gap, flat(step.bottom), "bottom", "gap")

	add_neck_ring(
		self,
		step.gap,
		function(x)
			return step.top - (x + 0.05) * step.slope
		end,
		"top"
	)
end

function kinds.neck(self, step)
	add_neck_ring(
		self,
		step.gap,
		function(x)
			return step.top - max(x + 0.1, 0) * step.slope
		end,
		"top",
		"gap"
	)
end

function kinds.neckline(self, step)
	local x, y = unpack(self.body.NeckMiddle)

	-- about as steep as it is from there to where the neck ends
	local function get(c, s)
		local radius = step.side + ((c > 0 and step.front or step.back) - step.side) * c * c
		local down = c > 0 and 0.8 * c * c + 0.35 * s * s or 0.5 * c * c + 0.35 * s * s
		local out = sqrt(1 - down * down)
		return x + c * radius * out, y - radius * down, s * radius * out
	end

	add_ring(self, nil, get)

	for key, at in pairs{front = {get(1, 0)}, side = {get(0, self.side)}, back = {get(-1, 0)}} do
		local radius = step[key]
		add_handle(self, key, at, {(at[1] - x) / radius, (at[2] - y) / radius, at[3] / radius})
	end
end

function kinds.hem(self, step)
	add_level(self, "y", function(x)
		return step.y + max(x - step.x, 0) * step.slope
	end)

	if step.slope ~= 0 then
		add_handle(self, "x", {step.x, step.y, 0.2 * self.side}, X)
	end
end

function kinds.top(self, step)
	add_level(self, "y", function(x)
		return step.y - (x + 0.05) * step.slope
	end)
end

function kinds.floor(self, step)
	add_level(self, "y", flat(step.y), FOOT)
end

function kinds.sole(self, step)
	add_level(self, "height", flat(step.height), FOOT)
	local z = FOOT.at * self.side
	add_line(self, {{step.arch[1], step.arch[3], z}, {step.arch[2], step.arch[3], z}})
	add_handle(self, "arch/1", {step.arch[1], step.arch[3], z}, X)
	add_handle(self, "arch/2", {step.arch[2], step.arch[3], z}, X)
	add_handle(self, "arch/3", {(step.arch[1] + step.arch[2]) / 2, step.arch[3], z}, Y)
end

function kinds.heel(self, step)
	local z = FOOT.at * self.side
	local x, y = step.x, step.height
	add_line(self, {{x, 0, z}, {x, y, z}, {x - 0.1, y, z}})
	add_handle(self, "x", {x, y / 2, z}, X)
	add_handle(self, "height", {x - 0.05, y, z}, Y)
end

function kinds.toe_cap(self, step)
	local points = {}

	for i = -4, 4 do
		local off = i * 0.01
		points[#points + 1] = {step.at[1] - off * off * step.curve, 0.06, (step.at[2] + off) * self.side}
	end

	add_line(self, points)
	add_handle(self, "at/1", {step.at[1], 0.06, step.at[2] * self.side}, X)
	add_handle(self, "at/2", {step.at[1], 0.06, step.at[2] * self.side}, {0, 0, self.side})
end

function kinds.rod(self, step)
	for i, key in ipairs{"from", "to"} do
		local x, z, radius = step[key][1], step[key][2] * self.side, step.radius[i]

		add_ring(self, nil, function(c, s)
			return x + c * radius, 0, z + s * radius
		end)

		add_handle(self, key .. "/1", {x, 0, z}, X)
		add_handle(self, key .. "/2", {x, 0, z}, {0, 0, self.side})
		add_handle(self, "radius/" .. i, {x, 0, z - radius * self.side}, {0, 0, -self.side})
	end

	add_line(
		self,
		{
			{step.from[1], 0, step.from[2] * self.side},
			{step.to[1], 0, step.to[2] * self.side},
		}
	)
end

-- a line down the front, between two heights
local function add_front_line(self, from, to, get_side)
	local points = {}

	for i = 0, 12 do
		local y = from + (to - from) * i / 12
		local z = get_side(y)
		points[i + 1] = {self.surface(y, z), y, z}
	end

	add_line(self, points)
end

function kinds.halves(self, step)
	local edge = steps.Kinds.halves.build(step).Edge

	-- the left one goes the other way, and is on top
	for _, side in ipairs{1, -1} do
		add_front_line(
			self,
			step.bottom + step.round,
			step.y + 0.25,
			function(y)
				return edge(y) * side
			end
		)
	end

	local function add_height(key, y)
		add_handle(self, key, {self.surface(y, 0), y, 0}, Y)
	end

	add_height("y", step.y)
	add_height("button", step.button)
	add_handle(
		self,
		"lap",
		{self.surface(step.button, step.lap), step.button, step.lap},
		Z
	)
	add_level(self, "bottom", flat(step.bottom))
	add_line(self, {{-0.17, step.bottom, 0}, {-0.17, step.slit, 0}})
	add_handle(self, "slit", {-0.17, step.slit, 0}, Y)
end

function kinds.patch(self, step)
	local y, z, half_y, half_z = step.at[1], step.at[2], step.size[1] / 2, step.size[2] / 2
	local behind = step.behind == true
	local out = behind and -0.005 or 0.005

	for _, side in ipairs(step.mirror == true and {1, -1} or {1}) do
		local points = {}

		for i, corner in ipairs{{-1, -1}, {-1, 0}, {-1, 1}, {1, 1}, {1, -1}} do
			local pz = z + corner[2] * half_z
			local py = y + corner[1] * half_y + (abs(pz) - abs(z)) * step.tilt

			if corner[2] == 0 then py = py - step.point end

			points[i] = {self.surface(py, pz, behind) + out, py, pz * side}
		end

		add_line(self, points, nil, true)
	end

	local x = self.surface(y, z, behind) + out
	add_handle(self, "at/1", {x, y, z}, Y)
	add_handle(self, "at/2", {x, y, z}, Z)
	-- it grows to both sides
	add_handle(self, "size/1", {x, y - half_y, z}, {0, -1, 0}, nil, 2)
	add_handle(self, "size/2", {x, y, z + half_z}, Z, nil, 2)
end

-- those along the sides of a leg are only in the table
function kinds.stitches(self, step)
	if step.on ~= "front" and step.on ~= "back" then return end

	local behind = step.on == "back"
	local out = behind and -0.004 or 0.004

	for _, side in ipairs(step.mirror == true and {1, -1} or {1}) do
		local points = {}

		for i, point in ipairs(step.points) do
			local y, z = point[1], point[2] * side
			points[i] = {self.surface(y, z, behind) + out, y, z}

			if side == 1 then
				local at = points[i]

				add_ring(self, i, function(c, s)
					return at[1], y + s * 0.003, z + c * 0.003
				end)

				add_handle(self, "points/" .. i .. "/1", at, Y, i)
				add_handle(self, "points/" .. i .. "/2", at, Z, i)
			end
		end

		add_line(self, points)
	end
end

function kinds.buttons(self, step)
	for i, place in ipairs(step.places) do
		local y, z = place[1], place[2]
		local x = self.surface(y, z) + 0.004

		add_ring(self, i, function(c, s)
			return x, y + s * step.radius, z + c * step.radius
		end)

		add_handle(self, "places/" .. i .. "/1", {x, y, z}, Y, i)
		add_handle(self, "places/" .. i .. "/2", {x, y, z}, Z, i)
	end
end

function kinds.buttonholes(self, step)
	for i, place in ipairs(step.places) do
		local y, z = place[1], place[2]
		local x = self.surface(y, z) + 0.004
		add_line(self, {{x, y, z - step.width / 2}, {x, y, z + step.width / 2}}, i)
		add_handle(self, "places/" .. i .. "/1", {x, y, z}, Y, i)
		add_handle(self, "places/" .. i .. "/2", {x, y, z}, Z, i)
	end
end

function kinds.band(self, step)
	add_level(self, "y", flat(step.y))
	add_level(self, nil, flat(step.y - step.height / 2))
	-- it grows up and down
	local y = step.y + step.height / 2
	add_level(self, nil, flat(y))
	add_handle(self, "height", {TRUNK.middle, y, TRUNK.side * self.side}, Y, nil, 2)
end

function kinds.loops(self, step)
	add_level(self, "y", flat(step.y))

	for _, place in ipairs(step.places) do
		local angle = place[1] / 180 * pi
		local x, z = TRUNK.middle + cos(angle) * TRUNK.forward, sin(angle) * TRUNK.side * self.side
		add_line(self, {{x, step.y - step.height / 2, z}, {x, step.y + step.height / 2, z}})
	end
end

function kinds.fly(self, step)
	local z = -step.width

	add_front_line(self, step.bottom, step.top, function()
		return step.lap
	end)

	add_front_line(
		self,
		step.bottom,
		step.top,
		function(y)
			local down = 1 - (y - step.bottom) / (step.top - step.bottom)
			return z * sqrt(max(1 - down * down, 0))
		end
	)

	add_handle(self, "top", {self.surface(step.top, 0), step.top, 0}, Y)
	add_handle(self, "bottom", {self.surface(step.bottom, 0), step.bottom, 0}, Y)
	add_handle(self, "width", {self.surface(step.top, z), step.top, z}, {0, 0, -1})
end

function kinds.lapels(self, step)
	for _, key in ipairs{"collar_fold", "collar_edge", "lapel_fold", "lapel_edge"} do
		local points = {}

		for i, point in ipairs(step[key]) do
			local group = key .. i
			local at = point[3] and
				{point[1], point[2], point[3] * self.side} or
				{self.surface(point[1], point[2]) + step.lift, point[1], point[2] * self.side}
			local axes = point[3] and {X, Y, {0, 0, self.side}} or {Y, {0, 0, self.side}}
			points[i] = at

			add_ring(self, group, function(c, s)
				return at[1], at[2] + s * 0.004, at[3] + c * 0.004
			end)

			for n, axis in ipairs(axes) do
				add_handle(self, key .. "/" .. i .. "/" .. n, at, axis, group)
			end
		end

		add_line(self, points)
	end
end

-- how far down two parts are one piece, as a line from front to back in the middle between them
local function add_apart(self, step, key, spot)
	local info = steps.Resolve(key, step[key], garments.Apart[key])

	if info.gap <= 0 then return end

	local x, y, z = spot[1], spot[2] - info.drop, spot[3] * self.side
	add_line(self, {{x - 0.13, y, z}, {x + 0.13, y, z}})
	add_handle(self, key .. "/drop", {x + 0.13, y, z}, {0, -1, 0})
end

function kinds.shell(self, step)
	if step.leg[1] then add_apart(self, step, "crotch", {0, self.body.Crotch, 0}) end

	if step.arm[1] and step.trunk[1] then
		add_apart(self, step, "armpit", self.body.Armpit)
	end

	local yoke, pocket = step.seams.yoke, step.seams.pocket

	if yoke then
		local function get(side)
			local y = garments.GetYoke(yoke, abs(side))
			return {self.surface(y, side, true) - 0.005, y, side}
		end

		local points = {}

		for i = -6, 6 do
			points[#points + 1] = get(i / 6 * 0.135)
		end

		add_line(self, points)
		add_handle(self, "seams/yoke/1", get(0), Y)
		-- the number is for a place further out
		add_handle(self, "seams/yoke/2", get(0.12 * self.side), Y, nil, 0.15 / 0.12)
	end

	if pocket then
		local OUT = {0, 0, self.side}

		local function get(share, side)
			local y, z = garments.GetPocket(pocket, share, 0)
			return {self.surface(y, z) + 0.005, y, z * side}
		end

		for side = -1, 1, 2 do
			local points = {}

			for i = 0, 8 do
				points[i + 1] = get(i / 8, side)
			end

			add_line(self, points)
		end

		add_handle(self, "seams/pocket/1", get(0.5, self.side), Y)
		add_handle(self, "seams/pocket/2", get(0.5, self.side), OUT)
		add_handle(self, "seams/pocket/3", get(1, self.side), {0, -1, 0})
		add_handle(self, "seams/pocket/4", get(0, self.side), {0, 0, -self.side})
	end

	local hole = step.armhole

	if not hole.high then return end

	local low = {-0.055, hole.low[1], hole.low[2] * self.side}
	local high = {-0.055, hole.high[1], hole.high[2] * self.side}
	add_line(self, {low, high})

	for name, at in pairs{low = low, high = high} do
		add_handle(self, "armhole/" .. name .. "/1", at, Y)
		add_handle(self, "armhole/" .. name .. "/2", at, {0, 0, self.side})
	end

	add_handle(self, "armhole/crown", {-0.055, hole.crown, high[3]}, Y)
end

-- kind: that of the step or piece, data: its table, defaults: what that leaves out, prefix: of the keys of its numbers,
-- side: 1 or -1, on which one the handles of what is on both are, body: which one it is on (bodies.Get), surface(y, z,
-- behind): how far forward the cloth is there, in front or behind
function guides.Get(kind, data, defaults, prefix, side, body, surface)
	local self = {
		lines = {},
		handles = {},
		prefix = prefix,
		side = side,
		body = body,
		surface = surface or function()
			return 0.14
		end,
	}

	if kinds[kind] then
		kinds[kind](
			self,
			setmetatable(
				{},
				{
					__index = function(_, key)
						local value = data[key]

						if value == nil then return defaults and defaults[key] end

						return value
					end,
				}
			)
		)
	end

	return self
end

return guides
