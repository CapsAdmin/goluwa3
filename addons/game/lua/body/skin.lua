local ffi = require("ffi")
local shape = import("lua/body/shape.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local max = math.max
-- which bones what is worn follows: those of the skin under it, evened out over the surface so that it stretches instead of
-- folding
local skin = {}

-- the different places of vertices to a tenth of a micrometer: the place of each vertex, and {x, y, z} of each place
local function get_places(mesh, count)
	local place_of, points, point_count = {}, {}, 0
	local size = 2 ^ math.ceil(math.log(count * 2 + 2) / math.log(2))
	-- where to find a place by its numbers, or at the next free one after that
	local slots, rounded = ffi.new("int32_t[?]", size), ffi.new("int32_t[?]", (count + 1) * 3)

	for i = 0, count - 1 do
		local x, y, z = mesh:GetPosition(i)
		local a, b, c = math.floor(x * 1e7 + 0.5), math.floor(y * 1e7 + 0.5), math.floor(z * 1e7 + 0.5)
		local slot = (a * 7919 + b * 104729 + c * 1299709) % size
		local found = slots[slot]

		while
			found ~= 0 and
			(
				rounded[found * 3] ~= a or
				rounded[found * 3 + 1] ~= b or
				rounded[found * 3 + 2] ~= c
			)
		do
			slot = (slot + 1) % size
			found = slots[slot]
		end

		if found == 0 then
			point_count = point_count + 1
			found = point_count
			slots[slot] = found
			rounded[found * 3], rounded[found * 3 + 1], rounded[found * 3 + 2] = a, b, c
			points[found] = {x, y, z}
		end

		place_of[i] = found
	end

	return place_of, points
end

-- weights for the vertices of a mesh builder, which it also makes as small as the characters are. follow(place, add, x, y, z)
-- can change which bones a place follows: place(add, x, y, z) is what the skin there does. extra has the bones on top of those of the
-- body, body is that (bodies.lua). Returns what a polygon has as its Skin
function skin.Bind(mesh, smoothing, follow, extra, body)
	local indices = body_skeleton.GetIndices(extra)
	local bones = 0

	for _ in pairs(indices) do
		bones = bones + 1
	end

	local count = mesh:GetVertexCount()
	-- vertices at one place are one, whatever their uv
	local place_of, points = get_places(mesh, count)
	local weights = ffi.new("float[?]", (#points + 1) * bones)
	local row

	local function add(name, weight)
		local o = row + assert(indices[name], name)
		weights[o] = weights[o] + weight
	end

	for p, point in ipairs(points) do
		row = p * bones

		if follow then
			follow(body.AddWeights, add, point[1], point[2], point[3])
		else
			body.AddWeights(add, point[1], point[2], point[3])
		end
	end

	-- a piece goes with few of the bones, the others are left out from here on
	local used = {}

	for bone = 0, bones - 1 do
		for p = 1, #points do
			if weights[p * bones + bone] ~= 0 then
				used[#used + 1] = bone

				break
			end
		end
	end

	do
		local few = ffi.new("float[?]", (#points + 1) * #used)

		for column, bone in ipairs(used) do
			for p = 1, #points do
				few[p * #used + column - 1] = weights[p * bones + bone]
			end
		end

		weights, bones = few, #used
	end

	local neighbours = {}

	for p = 1, #points do
		neighbours[p] = {}
	end

	for i = 0, mesh.index_count - 1, 3 do
		local a, b, c = place_of[mesh.indices[i]], place_of[mesh.indices[i + 1]], place_of[mesh.indices[i + 2]]
		neighbours[a][b], neighbours[b][a] = true, true
		neighbours[b][c], neighbours[c][b] = true, true
		neighbours[c][a], neighbours[a][c] = true, true
	end

	for p = 1, #points do
		local list = {}

		for other in pairs(neighbours[p]) do
			list[#list + 1] = other
		end

		table.sort(list)
		neighbours[p] = list
	end

	for _ = 1, smoothing do
		local out = ffi.new("float[?]", (#points + 1) * bones)

		for p = 1, #points do
			local list = neighbours[p]
			local share = 0.5 / max(#list, 1)

			for bone = 0, bones - 1 do
				local sum = 0

				for i = 1, #list do
					sum = sum + weights[list[i] * bones + bone]
				end

				out[p * bones + bone] = weights[p * bones + bone] * 0.5 + sum * share
			end
		end

		weights = out
	end

	local bone_indices = ffi.new("uint8_t[?]", count * 4)
	local bone_weights = ffi.new("float[?]", count * 4)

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
		mesh:SetPosition(i, x * shape.Scale, y * shape.Scale, z * shape.Scale)
	end

	return {BoneIndices = bone_indices, BoneWeights = bone_weights, Flexes = {}}
end

return skin
