local ffi = require("ffi")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local body_shape = import("lua/body/shape.lua")
local steps = import("lua/body/garment_steps.lua")
local min, max, floor, sqrt = math.min, math.max, math.floor, math.sqrt
-- shoes are drawn for a foot that points straight ahead. They are fitted to the foot of the body they are made on, and then go along with
-- that of whoever wears them, but do not bend with the skin as other clothes do
local shoes = {}
-- how much room there is in a shoe behind the heel, in front of the toes, and between the outside of the leather and the skin
local HEEL, TOES, ROOM = 0.011, 0.014, 0.005
-- a foot is measured at so many places along it, up to this height. The outline is what is lower than the second one
local PLACES, HIGH, LOW = 24, 0.2, 0.05
-- the ends of a foot are round, how wide and high it is there says nothing
local FIRST, LAST = 0.1, 0.9
-- from there on a foot is in the shoe whatever its toes are like, so the shoe is as it is drawn
local INSIDE = 0.64
-- the sides of a shoe around the ankle are not higher than this
local OPEN = 0.075
-- how far along the foot the leg ends and the instep begins
local OPENING = 0.4

local function read(list, at)
	at = min(max(at, 0), 1) * (PLACES - 1)
	local i = min(floor(at), PLACES - 2)
	return list[i + 1] + (list[i + 2] - list[i + 1]) * (at - i)
end

local function even_out(list)
	for _ = 1, 2 do
		local before = {unpack(list)}

		for i = 2, PLACES - 1 do
			list[i] = (before[i - 1] + before[i] * 2 + before[i + 1]) / 4
		end
	end
end

-- the right foot of a body with these points: from and to along x, and lists along it of where its middle is, half its width,
-- its height and where it is that high
local function measure(points, count)
	local foot = {
		from = math.huge,
		to = -math.huge,
		middle = {},
		half = {},
		height = {},
		ridge = {},
		slices = {},
	}

	for i = 0, count - 1 do
		local p = points[i]

		if p.y < LOW and p.z > 0 then
			foot.from, foot.to = min(foot.from, p.x), max(foot.to, p.x)
		end
	end

	local lows, highs = {}, {}

	for i = 1, PLACES do
		lows[i], highs[i], foot.height[i], foot.slices[i] = math.huge, -math.huge, 0, {}
	end

	for i = 0, count - 1 do
		local p = points[i]

		if p.y < HIGH and p.z > 0 then
			local at = (p.x - foot.from) / (foot.to - foot.from) * (PLACES - 1)

			for k = max(math.ceil(at - 0.5), 0), min(floor(at + 0.5), PLACES - 1) do
				local slice = foot.slices[k + 1]
				slice[#slice + 1] = p

				if p.y > foot.height[k + 1] then
					foot.height[k + 1], foot.ridge[k + 1] = p.y, p.z
				end

				if p.y < LOW then
					lows[k + 1], highs[k + 1] = min(lows[k + 1], p.z), max(highs[k + 1], p.z)
				end
			end
		end
	end

	local first, last = math.ceil(FIRST * (PLACES - 1)), floor(LAST * (PLACES - 1))

	for i = 1, PLACES do
		local k = min(max(i, first + 1), last + 1)
		foot.middle[i], foot.half[i] = (lows[k] + highs[k]) / 2, (highs[k] - lows[k]) / 2
		foot.height[i], foot.ridge[i] = foot.height[k], foot.ridge[k]
	end

	even_out(foot.middle)
	even_out(foot.half)
	even_out(foot.height)
	even_out(foot.ridge)
	return foot
end

local feet = setmetatable({}, {__mode = "k"})

-- body is one of bodies.lua
local function get_foot(body)
	feet[body] = feet[body] or measure(body.Base.positions, body.Places.count)
	return feet[body]
end

-- how wide a shoe is to that side of its ridge, and how round, see "last" in garment_steps.lua
local function get_side(off, inner, outer)
	if off > 0 then return outer, steps.GetShoePower(inner, outer) end

	return inner, 2
end

-- how high the top of a shoe has to be so that what is lower than top of a slice of a foot is under it
local function get_height(slice, middle, inner, outer, top, widest)
	local height, base = 0, steps.SHOE_MIDDLE

	for _, p in ipairs(slice) do
		if p.y < top then
			local half, power = get_side(p.z - middle, inner, outer)
			local across = min(math.abs(p.z - middle) / half, widest)
			height = max(height, (p.y + ROOM - base) / (1 - across ^ power) ^ (1 / power) + base)
		end
	end

	return height
end

-- and how wide on both sides with that height
local function get_halves(slice, middle, inner, outer, height, top)
	local base = steps.SHOE_MIDDLE
	local new_inner, new_outer = 0, 0

	for _, p in ipairs(slice) do
		if p.y < top then
			local off = p.z - middle
			local _, power = get_side(off, inner, outer)
			local up = min(max(p.y + ROOM / 2 - base, 0) / (height - base), 0.8)
			local half = (math.abs(off) + ROOM * 0.8) / (1 - up ^ power) ^ (1 / power)

			if off > 0 then
				new_outer = max(new_outer, half)
			else
				new_inner = max(new_inner, half)
			end
		end
	end

	return new_inner, new_outer
end

-- the pieces of a garment of shoes with all that is drawn along a foot moved to where it is on the foot of a body
function shoes.Fit(pieces, body)
	local foot = get_foot(body)
	pieces = table.copy(pieces)
	local from, to = math.huge, -math.huge

	for _, piece in ipairs(pieces) do
		for _, rod in ipairs(piece.outline or {}) do
			from = min(from, rod.from[1] - rod.radius[1])
			to = max(to, rod.to[1] + rod.radius[2])
		end
	end

	if from == math.huge then return pieces end

	local along = (foot.to + TOES - foot.from + HEEL) / (to - from)

	local function move(x)
		return foot.from - HEEL + (x - from) * along
	end

	local function get_place(x)
		return (x - foot.from) / (foot.to - foot.from)
	end

	-- as wide as it has to be where there is the least room, so that it keeps its shape
	local across = 0

	for _, piece in ipairs(pieces) do
		for _, step in ipairs(piece.foot or {}) do
			if step.kind == "last" then
				for _, station in ipairs(step.stations) do
					local at = get_place(move(station[1]))

					if at > FIRST and at < INSIDE then
						across = max(across, (read(foot.half, at) + ROOM) / station[3])
					end
				end
			end
		end
	end

	if across == 0 then across = 1 end

	for _, piece in ipairs(pieces) do
		for _, rod in ipairs(piece.outline or {}) do
			for i, point in ipairs{rod.from, rod.to} do
				point[1] = move(point[1])
				point[2] = read(foot.middle, get_place(point[1]))
				rod.radius[i] = rod.radius[i] * across
				local at = get_place(point[1])

				-- the leather ends a bit further in than the sole
				if at > FIRST and at < INSIDE then
					rod.radius[i] = max(rod.radius[i], read(foot.half, at) + ROOM + 0.004)
				end
			end
		end

		for _, step in ipairs(piece.foot or {}) do
			if step.kind == "last" then
				for _, station in ipairs(step.stations) do
					station[1] = move(station[1])
					local at = get_place(station[1])
					station[2], station[3] = read(foot.middle, at), station[3] * across
					-- the instep is not above the middle of a foot, but further in
					local share = min(max((at - 0.3) / 0.15, 0), 1) * min(max((1 - at) / 0.2, 0), 1)
					local off = (read(foot.ridge, max(at, 0.45)) - station[2]) * share
					local inner, outer = station[3] + off, station[3] - off
					station[2] = station[2] + off

					-- the toes are thin and there is room above them
					if at < LAST then
						-- behind that is the leg, and the shoe is open
						local is_open = at < OPENING
						local top = is_open and OPEN or HIGH
						local heights = {}

						for i, slice in ipairs(foot.slices) do
							heights[i] = get_height(slice, station[2], inner, outer, top, is_open and 0.92 or 0.8)
						end

						local least = read(heights, at)
						local drawn = max(station[4], least)
						-- it lies on the instep however high it is drawn, and is as drawn towards the toes
						local free = is_open and 1 or min(max((at - 0.6) / 0.25, 0), 1)
						station[4] = least + (drawn - least) * free
						local inners, outers = {}, {}

						for i, slice in ipairs(foot.slices) do
							inners[i], outers[i] = get_halves(slice, station[2], inner, outer, station[4], top)
						end

						inner, outer = max(inner, read(inners, at)), max(outer, read(outers, at))
					end

					station[3], station[5] = inner, outer
				end
			end

			for _, point in ipairs(step.kind == "panel" and step.line or {}) do
				point[2] = move(point[2])
			end
		end

		for _, step in ipairs(piece.steps or {}) do
			for _, station in ipairs(step.kind == "opening" and step.stations or {}) do
				station[1] = move(station[1])
			end
		end

		if piece.kind == "soles" and piece.heel then piece.heel = move(piece.heel) end

		if piece.kind == "laces" then
			piece.from, piece.to = move(piece.from), move(piece.to)
		end
	end

	return pieces
end

-- how far the outside of any shoe is from the skin, and how high it is at most behind the instep
local AROUND, LEG = 0.009, 0.1

-- about how far a place is from the shoe on the right foot of a body, for what falls on it. Whatever shoe it is, as trousers are
-- not made again for each
function shoes.GetDistance(body)
	local foot = get_foot(body)
	return function(x, y, side)
		local at = (x - foot.from) / (foot.to - foot.from)
		local half = read(foot.half, at) + AROUND
		local high = min(read(foot.height, at), LEG) + AROUND - steps.SHOE_MIDDLE
		local across = (side - read(foot.middle, at)) / half
		local up = max(y - steps.SHOE_MIDDLE, 0) / high
		local d = (sqrt(across * across + up * up) - 1) * min(half, high)
		local past = max(foot.from - AROUND - x, x - foot.to - AROUND)

		if past > 0 then return sqrt(max(d, 0) ^ 2 + past * past) end

		return max(d, past)
	end
end

-- if a place on the skin of a body is where nothing is seen of a foot in shoes
function shoes.IsInside(body, x, y, z)
	local foot = get_foot(body)
	return y < 0.02 or y < HIGH / 2 and x > foot.from + (foot.to - foot.from) * INSIDE
end

-- a mesh of shoes that are made on a body, on the feet of somebody with these points
function shoes.Move(mesh, body, positions, count)
	local from, to = get_foot(body), measure(positions, count)
	local packed, scale = mesh.packed, body_shape.Scale
	local vertices = vertex_layout.ArrayType(packed.vertex_count)
	ffi.copy(vertices, packed.vertices, packed.vertex_count * vertex_layout.Stride)
	local along = (to.to - to.from) / (from.to - from.from)

	for i = 0, packed.vertex_count - 1 do
		local vertex = vertices[i]
		local p, n, t = vertex.position, vertex.normal, vertex.tangent
		local side = p[2] < 0 and -1 or 1
		local x = p[0] / scale
		local at = (x - from.from) / (from.to - from.from)
		local across = read(to.half, at) / read(from.half, at)
		-- only the instep, the rest is as high as the shoe is made
		local share = min(max((at - 0.4) / 0.2, 0), 1)
		local up = 1 + (read(to.height, max(at, 0.6)) / read(from.height, max(at, 0.6)) - 1) * share
		p[0] = (to.from + (x - from.from) * along) * scale
		p[1] = p[1] * up
		p[2] = (
				read(to.middle, at) + (
					p[2] * side / scale - read(from.middle, at)
				) * across
			) * side * scale
		local nx, ny, nz = n[0] / along, n[1] / up, n[2] / across
		local length = sqrt(nx * nx + ny * ny + nz * nz)
		n[0], n[1], n[2] = nx / length, ny / length, nz / length
		nx, ny, nz = t[0] * along, t[1] * up, t[2] * across
		length = sqrt(nx * nx + ny * ny + nz * nz)
		t[0], t[1], t[2] = nx / length, ny / length, nz / length
	end

	local out = Polygon3D.New()
	out:UploadVertexArray(vertices, packed.vertex_count, packed.indices, packed.index_count, true)
	out:SetLODLevel(mesh:GetLODLevel())
	out:SetLODDistance(mesh:GetLODDistance())
	out:SetName(mesh:GetName())
	out.Skin = mesh.Skin
	return out
end

return shoes
