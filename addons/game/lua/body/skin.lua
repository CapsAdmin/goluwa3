local ffi = require("ffi")
local shape = import("lua/body/shape.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local weld = import("lua/body/weld.lua")
local max = math.max
-- which bones what is worn follows: those of the skin under it, evened out over the surface so that it stretches instead of
-- folding
local skin = {}

-- the place of each vertex, counted from 1, how many there are, and three numbers for each of them. The same place is a tenth of
-- a micrometer
local function get_places(mesh, count)
	local positions = ffi.new("double[?]", count * 3)

	for i = 0, count - 1 do
		positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2] = mesh:GetPosition(i)
	end

	local same = weld(positions, count, 1e-7)
	local place_of, points, point_count = ffi.new("int32_t[?]", count), ffi.new("double[?]", (count + 1) * 3), 0

	for i = 0, count - 1 do
		if same[i] == i then
			point_count = point_count + 1
			local from, to = i * 3, point_count * 3
			points[to], points[to + 1], points[to + 2] = positions[from], positions[from + 1], positions[from + 2]
			place_of[i] = point_count
		else
			place_of[i] = place_of[same[i]]
		end
	end

	return place_of, point_count, points
end

-- the places that share a triangle with each, in order: those of one are in the list from starts[place] up to starts[place + 1]
local function get_neighbours(mesh, place_of, point_count)
	local indices, index_count = mesh.indices, mesh.index_count
	local starts = ffi.new("int32_t[?]", point_count + 2)

	for i = 0, index_count - 1 do
		local p = place_of[indices[i]]
		starts[p + 1] = starts[p + 1] + 2
	end

	for p = 1, point_count + 1 do
		starts[p] = starts[p] + starts[p - 1]
	end

	local list, ends = ffi.new("int32_t[?]", index_count * 2), ffi.new("int32_t[?]", point_count + 2)
	ffi.copy(ends, starts, (point_count + 2) * 4)

	-- where it goes in order, unless it is there already
	local function connect(p, other)
		local first, at = starts[p], ends[p]

		while at > first and list[at - 1] > other do
			at = at - 1
		end

		if at > first and list[at - 1] == other then return end

		for i = ends[p], at + 1, -1 do
			list[i] = list[i - 1]
		end

		list[at] = other
		ends[p] = ends[p] + 1
	end

	for i = 0, index_count - 1, 3 do
		local a, b, c = place_of[indices[i]], place_of[indices[i + 1]], place_of[indices[i + 2]]
		connect(a, b)
		connect(b, a)
		connect(b, c)
		connect(c, b)
		connect(c, a)
		connect(a, c)
	end

	return starts, ends, list
end

-- weights for the vertices of a piece (body_mesh.Piece), whose mesh it also makes as small as the characters are. Its
-- follow(place, add, x, y, z, turn) can change which bones a place follows: place(add, x, y, z) is what the skin there does, turn is
-- 1 or -1 on the right and left half of what is cut in two (the turns of the piece). extra has
-- the bones on top of those of the body, body is that (bodies.lua). Returns what a polygon has as its Skin, with the
-- give of the piece (wrinkles.lua) for the slopes of the weights. Hold has four numbers for each vertex, from
-- hold(x, y, z) of the piece: how much of what goes with an upper arm goes with the chest instead, as the front of a jacket
-- stays where it is when an arm is lowered and skin does not, how much goes with that arm after that, how
-- much goes with the neck, which is -1 where that is up to the skin, and how much it spans the hollows of the body. fitting.lua does
-- it, as it finds the weights again
function skin.Bind(piece, smoothing, extra, body)
	local mesh, follow = piece.mesh, piece.follow
	local indices = body_skeleton.GetIndices(extra)
	local bones = 0

	for _ in pairs(indices) do
		bones = bones + 1
	end

	local count = mesh:GetVertexCount()
	-- vertices at one place are one, whatever their uv
	local place_of, point_count, points = get_places(mesh, count)
	local weights = ffi.new("float[?]", (point_count + 1) * bones)
	local row

	local function add(name, weight)
		local o = row + assert(indices[name], name)
		weights[o] = weights[o] + weight
	end

	-- of which half of the cloth it is, for one that is cut in two
	local turns = {}

	for _, half in ipairs(piece.turns or {}) do
		for i = half[1], half[1] + half[2] - 1 do
			turns[place_of[i]] = half[3]
		end
	end

	for p = 1, point_count do
		row = p * bones
		local x, y, z = points[p * 3], points[p * 3 + 1], points[p * 3 + 2]

		if follow then
			follow(body.AddWeights, add, x, y, z, turns[p])
		else
			body.AddWeights(add, x, y, z)
		end
	end

	-- a piece goes with few of the bones, the others are left out from here on
	local used = {}

	for bone = 0, bones - 1 do
		for p = 1, point_count do
			if weights[p * bones + bone] ~= 0 then
				used[#used + 1] = bone

				break
			end
		end
	end

	do
		local few = ffi.new("float[?]", (point_count + 1) * #used)

		for column, bone in ipairs(used) do
			for p = 1, point_count do
				few[p * #used + column - 1] = weights[p * bones + bone]
			end
		end

		weights, bones = few, #used
	end

	local starts, ends, neighbours = get_neighbours(mesh, place_of, point_count)

	for _ = 1, smoothing do
		local out = ffi.new("float[?]", (point_count + 1) * bones)

		for p = 1, point_count do
			local from, to = starts[p], ends[p] - 1
			local share = 0.5 / max(to - from + 1, 1)

			for bone = 0, bones - 1 do
				local sum = 0

				for i = from, to do
					sum = sum + weights[neighbours[i] * bones + bone]
				end

				out[p * bones + bone] = weights[p * bones + bone] * 0.5 + sum * share
			end
		end

		weights = out
	end

	local bone_indices = ffi.new("uint8_t[?]", count * 4)
	local bone_weights = ffi.new("float[?]", count * 4)
	local hold = ffi.new("float[?]", count * 4)

	for i = 0, count - 1 do
		local o = place_of[i] * bones
		local total = 0

		-- the four that count the most, the largest first
		for column = 0, bones - 1 do
			local weight, bone = weights[o + column], used[column + 1]

			for slot = i * 4, i * 4 + 3 do
				if weight > bone_weights[slot] then
					bone_indices[slot], bone = bone, bone_indices[slot]
					bone_weights[slot], weight = weight, bone_weights[slot]
				end
			end
		end

		for slot = i * 4, i * 4 + 3 do
			total = total + bone_weights[slot]
		end

		for slot = i * 4, i * 4 + 3 do
			bone_weights[slot] = bone_weights[slot] / total
		end

		local x, y, z = mesh:GetPosition(i)
		hold[i * 4 + 2] = -1

		if piece.hold then
			local still, tuck, neck, span = piece.hold(x, y, z)
			hold[i * 4], hold[i * 4 + 1], hold[i * 4 + 2], hold[i * 4 + 3] = still, tuck, neck or -1, span or 0
		end

		mesh:SetPosition(i, x * shape.Scale, y * shape.Scale, z * shape.Scale)
	end

	return {
		BoneIndices = bone_indices,
		BoneWeights = bone_weights,
		Flexes = {},
		Give = piece.give,
		Hold = hold,
	}
end

return skin
