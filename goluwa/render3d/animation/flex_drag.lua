-- drags a place on a skin that flexes move: finds which of the sliders of a rig (flex controllers) have to change, and by how much, for
-- that place to get to where it is pulled. Nothing says which place belongs to which slider. Each one is moved a little to see what the
-- place does then, with the rules of the flexes, so it works for every model that has them
local ffi = require("ffi")
local flex_drag = {}
-- how far a slider is moved to see what it does, in shares of its range
local STEP = 0.08
-- one that moves the place less than this all the way is left out, in millimeters
local LEAST_REACH = 0.25
-- what it costs to use a slider at all and to move it far, against the square of the millimeters that are missing. The first makes it use
-- few of them
local USE_COST, FAR_COST = 12, 1.5
-- how much of its range a slider moves at most each time, as what it does changes on the way
local MOST_AT_ONCE = 0.35
-- those that move it less than this share of what the strongest one does stay as they are, or they would all help out where that one ends
local LEAST_SHARE = 0.35
-- the same for those that mostly move it towards the eye or away from it: how much of the way has to be seen
local LEAST_SEEN = 0.5
local ROUNDS = 40

-- the way that a list of columns {x, y, z} has to be mixed to get to x, y, z. now has how much there is of each, low and high how much
-- there may be, and costs how much more it costs to use one than another, if that is not the same for all. Returns the new amounts
function flex_drag.Solve(columns, x, y, z, now, low, high, costs)
	local amounts, squares = {}, {}

	for i, c in ipairs(columns) do
		amounts[i] = now[i]
		squares[i] = c[1] * c[1] + c[2] * c[2] + c[3] * c[3]
	end

	for _ = 1, ROUNDS do
		local most = 0

		for i, c in ipairs(columns) do
			local old = amounts[i]
			local pull = c[1] * x + c[2] * y + c[3] * z + squares[i] * old
			local cost = costs and costs[i] or 1
			local new = math.max(math.abs(pull) - USE_COST * 0.5 * cost, 0) / (
					squares[i] + FAR_COST * cost
				)
			new = math.clamp(pull < 0 and -new or new, low[i], high[i])
			local change = new - old

			if change ~= 0 then
				amounts[i] = new
				x, y, z = x - c[1] * change, y - c[2] * change, z - c[3] * change
				most = math.max(most, math.abs(change))
			end
		end

		if most < 1e-4 then break end
	end

	return amounts
end

-- the same for more than one place at once: the columns and the goal are lists of any length
function flex_drag.SolveMany(columns, goal, now, low, high, costs)
	local amounts, squares, left = {}, {}, {}

	for k, value in ipairs(goal) do
		left[k] = value
	end

	for i, column in ipairs(columns) do
		amounts[i], squares[i] = now[i], 0

		for k = 1, #left do
			squares[i] = squares[i] + column[k] * column[k]
		end
	end

	for _ = 1, ROUNDS do
		local most = 0

		for i, column in ipairs(columns) do
			local old, cost = amounts[i], costs and costs[i] or 1
			local pull = squares[i] * old

			for k = 1, #left do
				pull = pull + column[k] * left[k]
			end

			local new = math.max(math.abs(pull) - USE_COST * 0.5 * cost, 0) / (
					squares[i] + FAR_COST * cost
				)
			new = math.clamp(pull < 0 and -new or new, low[i], high[i])
			local change = new - old

			if change ~= 0 then
				amounts[i] = new

				for k = 1, #left do
					left[k] = left[k] - column[k] * change
				end

				most = math.max(most, math.abs(change))
			end
		end

		if most < 1e-4 then break end
	end

	return amounts
end

-- these move the whole of it to a side, they are not what is on that side
local SIDEWAYS = {jaw = true, mouth = true}

-- what a slider is called without its side, which is before the name on source models and after it on our people, or nil if it has
-- none. The second is whether it is the left one
function flex_drag.GetSide(controller)
	local side, name = controller:match("^(%l+)_(.+)$")

	if side == "right" or side == "left" then return name, side == "left" end

	name = controller:match("^(.+)Right$") or controller:match("^(.+)Left$")

	if name and not SIDEWAYS[name] then return name, controller:ends_with("Left") end
end

-- the sliders that go together: those of both sides as one if is_split is not true. {name, {controller, controller}}
function flex_drag.GetGroups(rig, is_split, skip)
	local groups, by_name = {}, {}

	for _, controller in ipairs(rig:GetFlexNames()) do
		if not (skip and skip[controller]) then
			local name = not is_split and flex_drag.GetSide(controller) or controller
			local group = by_name[name]

			if not group then
				group = {name = name, controllers = {}}
				by_name[name] = group
				groups[#groups + 1] = group
			end

			table.insert(group.controllers, controller)
		end
	end

	return groups
end

local Place = {}
Place.__index = Place

-- a place on a triangle of a skin. corners are the vertices from 0, shares how much of each it is
function flex_drag.NewPlace(rig, skin, source, corners, shares)
	local self = setmetatable({rig = rig, corners = {}}, Place)
	local by_vertex, offset = {}, nil

	for _, skinned in ipairs(rig.skinned) do
		if skinned.skin == skin and skinned.morph then
			offset, self.skinned = skinned.weight_offset, skinned
		end
	end

	for i, vertex in ipairs(corners) do
		local x, y, z = source:GetVertexPosition(vertex + 1)
		local corner = {vertex = vertex, x = x, y = y, z = z, share = shares[i], moves = {}, bones = {}}
		by_vertex[vertex] = corner
		self.corners[i] = corner

		for k = vertex * 4, vertex * 4 + 3 do
			if skin.BoneWeights[k] > 0 then
				table.insert(corner.bones, {skin.BoneIndices[k] * 12, skin.BoneWeights[k]})
			end
		end
	end

	for i, flex in ipairs(offset and skin.Flexes or {}) do
		for k = 0, flex.Count - 1 do
			local corner = by_vertex[flex.Indices[k]]

			if corner then
				local d = k * 6
				self.is_moved = true
				table.insert(
					corner.moves,
					{
						offset + i * 2 - 2,
						flex.Sides[k] / 255,
						flex.Deltas[d],
						flex.Deltas[d + 1],
						flex.Deltas[d + 2],
					}
				)
			end
		end
	end

	return self
end

-- the place that a hit of raycast.lua is on, or nil if that has no flexes, unless is_any is true
function flex_drag.FromHit(hit, is_any)
	local poly = hit.poly
	local rig = poly and poly.SkinRig

	if not rig or not (is_any or rig.flex_controllers) or not poly.raycast_posed then
		return
	end

	local corners, points = {}, {}

	for i = 1, 3 do
		corners[i] = hit.corners[i]
		local o = corners[i] * 3
		points[i] = {
			poly.raycast_posed.positions[o],
			poly.raycast_posed.positions[o + 1],
			poly.raycast_posed.positions[o + 2],
		}
	end

	local a, b, c, p = points[1], points[2], points[3], hit.posed_position
	local e1 = {b[1] - a[1], b[2] - a[2], b[3] - a[3]}
	local e2 = {c[1] - a[1], c[2] - a[2], c[3] - a[3]}
	local to = {p.x - a[1], p.y - a[2], p.z - a[3]}

	local function dot(a, b)
		return a[1] * b[1] + a[2] * b[2] + a[3] * b[3]
	end

	local d11, d12, d22, d1, d2 = dot(e1, e1), dot(e1, e2), dot(e2, e2), dot(to, e1), dot(to, e2)
	local whole = d11 * d22 - d12 * d12

	if whole <= 0 then return end

	local v, w = (d22 * d1 - d12 * d2) / whole, (d11 * d2 - d12 * d1) / whole
	local place = flex_drag.NewPlace(
		rig,
		poly.Skin,
		rig:GetVertexSource(poly.Skin) or poly.SkinSource,
		corners,
		{1 - v - w, v, w}
	)
	return (place.is_moved or is_any) and place or nil
end

-- where it is in the model, as the rig is now
function Place:Get()
	if self.skinned then self.rig:UpdateWeights(self.skinned) end

	local weights, matrices = self.rig.morph_weights, self.rig.matrices
	local px, py, pz = 0, 0, 0

	for _, corner in ipairs(self.corners) do
		local x, y, z = corner.x, corner.y, corner.z

		for _, move in ipairs(corner.moves) do
			local first, second = weights[move[1]], weights[move[1] + 1]
			local weight = first + (second - first) * move[2]
			x, y, z = x + move[3] * weight, y + move[4] * weight, z + move[5] * weight
		end

		for _, bone in ipairs(corner.bones) do
			local o, w = bone[1], bone[2] * corner.share
			px = px + (
					matrices[o] * x + matrices[o + 1] * y + matrices[o + 2] * z + matrices[o + 3]
				) * w
			py = py + (
					matrices[o + 4] * x + matrices[o + 5] * y + matrices[o + 6] * z + matrices[o + 7]
				) * w
			pz = pz + (
					matrices[o + 8] * x + matrices[o + 9] * y + matrices[o + 10] * z + matrices[o + 11]
				) * w
		end
	end

	return px, py, pz
end

-- goes on from where the vertices of a source are, which has another shape of the same mesh
function Place:SetSource(source)
	for _, corner in ipairs(self.corners) do
		corner.x, corner.y, corner.z = source:GetVertexPosition(corner.vertex + 1)
	end
end

-- which way it goes in the model when its corners go this way where they are bound, {x, y, z} for each
function Place:GetWay(ways)
	local matrices = self.rig.matrices
	local px, py, pz = 0, 0, 0

	for i, corner in ipairs(self.corners) do
		local x, y, z = ways[i][1], ways[i][2], ways[i][3]

		for _, bone in ipairs(corner.bones) do
			local o, w = bone[1], bone[2] * corner.share
			px = px + (matrices[o] * x + matrices[o + 1] * y + matrices[o + 2] * z) * w
			py = py + (matrices[o + 4] * x + matrices[o + 5] * y + matrices[o + 6] * z) * w
			pz = pz + (matrices[o + 8] * x + matrices[o + 9] * y + matrices[o + 10] * z) * w
		end
	end

	return px, py, pz
end

-- calls back with a function that sets the sliders and returns where the place is then. Nothing of it stays
local function try(place, callback)
	local rig = place.rig
	local size = #rig:GetFlexNames() * 4
	local before = ffi.new("float[?]", size / 4)
	ffi.copy(before, rig.flex_controllers, size)

	callback(function(values)
		ffi.copy(rig.flex_controllers, before, size)

		for controller, value in pairs(values) do
			rig.flex_controllers[rig.flex_indices[controller]] = value
		end

		rig:ComputeFlex()
		return place:Get()
	end)

	ffi.copy(rig.flex_controllers, before, size)
	rig:ComputeFlex()
	-- the lids and whatever else goes by it
	rig.flex_dirty, rig.dirty = true, true
end

-- the sliders of a group when it is this far from where they started
local function set_group(values, group, amount)
	for i, controller in ipairs(group.controllers) do
		values[controller] = math.clamp(group.start[i] + amount, group.min[i], group.max[i])
	end
end

-- the groups that move the place, those that move it the most first. Each has how far the sliders can still go down and up (low, high),
-- and where that gets the place, in millimeters: way
function Place:GetGroups(is_split, skip)
	local out = {}

	try(self, function(at)
		local x, y, z = at{}

		for _, group in ipairs(flex_drag.GetGroups(self.rig, is_split, skip)) do
			group.start, group.min, group.max, group.low, group.high = {}, {}, {}, 0, 0

			for i, controller in ipairs(group.controllers) do
				local value = self.rig.flex_controllers[self.rig.flex_indices[controller]]
				local min, max = self.rig:GetFlexRange(controller)
				group.start[i], group.min[i], group.max[i] = value, min, max
				group.low, group.high = math.min(group.low, min - value), math.max(group.high, max - value)
			end

			for _, amount in ipairs{group.high, group.low} do
				local values = {}
				set_group(values, group, amount)
				local ax, ay, az = at(values)
				ax, ay, az = (ax - x) * 1000, (ay - y) * 1000, (az - z) * 1000
				local far = math.sqrt(ax * ax + ay * ay + az * az)

				if far > (group.far or LEAST_REACH) then
					group.far, group.way, group.amount = far, {ax, ay, az}, amount
				end
			end

			if group.far then out[#out + 1] = group end
		end
	end)

	table.sort(out, function(a, b)
		return a.far > b.far
	end)

	return out
end

local Drag = {}
Drag.__index = Drag

-- pulls a place from where the sliders are now. Config: Split for the sides on their own, Single for only the slider that gets the
-- closest, Skip = {[controller] = true}
function flex_drag.New(place, config)
	config = config or {}
	local groups = place:GetGroups(config.Split, config.Skip)

	while
		not config.Single and
		groups[2] and
		groups[#groups].far < groups[1].far * LEAST_SHARE
	do
		table.remove(groups)
	end

	return setmetatable(
		{
			place = place,
			is_single = config.Single,
			groups = groups,
			amounts = {},
		},
		Drag
	)
end

-- the values of the sliders, by name, that get the place next to x, y, z in the model. How far it is along the direction dx, dy, dz, which
-- is the one it is seen in, does not matter. Call it again as those change: it gets closer each time. Also returns where the place is then
function Drag:Pull(x, y, z, dx, dy, dz)
	local groups, amounts = self.groups, self.amounts
	local values = {}
	local rx, ry, rz

	-- without what is along the view
	local function flat(x, y, z)
		local along = x * dx + y * dy + z * dz
		return x - dx * along, y - dy * along, z - dz * along
	end

	local function get_values(amounts, index, amount)
		local out = {}

		for i, group in ipairs(groups) do
			set_group(out, group, i == index and amount or amounts[i] or 0)
		end

		return out
	end

	try(self.place, function(at)
		-- how each group moves it from there, and how much is missing
		local function measure(amounts, only)
			local px, py, pz = at(get_values(amounts))
			local columns = {}

			for i, group in ipairs(groups) do
				if not only or only == i then
					local now = amounts[i] or 0
					local step = (group.high - group.low) * STEP

					if now + step > group.high then step = -step end

					local ax, ay, az = at(get_values(amounts, i, now + step))
					local scale = 1000 / step
					local wx, wy, wz = (ax - px) * scale, (ay - py) * scale, (az - pz) * scale
					local cx, cy, cz = flat(wx, wy, wz)

					if cx * cx + cy * cy + cz * cz < (wx * wx + wy * wy + wz * wz) * LEAST_SEEN ^ 2 then
						cx, cy, cz = 0, 0, 0
					end

					columns[i] = {cx, cy, cz}
				end
			end

			return columns, flat((x - px) * 1000, (y - py) * 1000, (z - pz) * 1000)
		end

		if self.is_single then
			local columns, ex, ey, ez = measure({})
			local best, best_left = nil, math.huge

			for i, c in ipairs(columns) do
				local square = c[1] * c[1] + c[2] * c[2] + c[3] * c[3]
				local amount = square > 0 and (c[1] * ex + c[2] * ey + c[3] * ez) / square or 0
				amount = math.clamp(amount, groups[i].low, groups[i].high)
				local lx, ly, lz = ex - c[1] * amount, ey - c[2] * amount, ez - c[3] * amount
				local left = math.sqrt(lx * lx + ly * ly + lz * lz)

				-- stays with the one it has when others are as good
				if i == self.single then left = left * 0.85 - 0.3 end

				if left < best_left then best, best_left = i, left end
			end

			self.single = best
			amounts = {[best or 0] = amounts[best]}

			for _ = 1, best and 3 or 0 do
				local columns, ex, ey, ez = measure(amounts, best)
				local c = columns[best]
				local square = c[1] * c[1] + c[2] * c[2] + c[3] * c[3]

				if square < 1e-6 then break end

				amounts[best] = math.clamp(
					(amounts[best] or 0) + (c[1] * ex + c[2] * ey + c[3] * ez) / square,
					groups[best].low,
					groups[best].high
				)
			end
		else
			for _ = 1, 2 do
				local columns, ex, ey, ez = measure(amounts)
				local now, low, high = {}, {}, {}

				for i, group in ipairs(groups) do
					local most = (group.high - group.low) * MOST_AT_ONCE
					now[i] = amounts[i] or 0
					low[i], high[i] = math.max(group.low, now[i] - most), math.min(group.high, now[i] + most)
				end

				amounts = flex_drag.Solve(columns, ex, ey, ez, now, low, high)
			end
		end

		values = get_values(amounts)
		rx, ry, rz = at(values)
	end)

	self.amounts = amounts
	return values, rx, ry, rz
end

return flex_drag
