-- where on the face each place of its texture is, so that a shader can put things on any face without anything painted
-- for it, and how much the muscles of a face pull. Places are in distances between the eyes, from the middle between them
local ffi = require("ffi")
local Texture = import("goluwa/render/texture.lua")
local model_file = import("goluwa/render3d/model/file.lua")
local face = import("goluwa/render3d/animation/face.lua")
local floor, ceil, min, max, abs = math.floor, math.ceil, math.min, math.max, math.abs
local face_map = {}
local SIZE = 256
-- how far what is known at the edge of a part of the texture goes on beyond it, in texels
local SPREAD = 3
-- how often it is smoothed. The triangles of a face are large, and lines laid over them would bend at every edge
local SMOOTH = 10
-- what the action units of a flex, which its name is made of, pull at: a group with a right and a left side, and how much
local UNITS = {
	[1] = {{"raise_inner", 1}},
	[2] = {{"raise_outer", 1}},
	[4] = {{"frown", 1}},
	[6] = {{"squint", 1}},
	[9] = {{"sneer", 1}, {"squint", 0.4}},
	[10] = {{"sneer", 0.6}},
	[12] = {{"smile", 1}, {"squint", 0.35}},
	[15] = {{"sad", 1}},
	[17] = {{"chin", 1}},
	[18] = {{"pucker", 1}},
	[22] = {{"pucker", 0.6}},
}
-- the same for flexes that are not made of any, by their name without the side
-- of the eyes that look down, whose lids go along, it is how far in radians
local NAMED = {closed = {{"closed", 1}}, look_down = {{"closed", -1 / 1.05}}}
-- where the floats of a group are, see material/skin_detail.lua
local SLOTS = {
	raise_inner = {8, 9},
	raise_outer = {10, 11},
	frown = {12, 13},
	squint = {14, 15},
	sneer = {16, 17},
	smile = {18, 19},
	sad = {20, 21},
	pucker = {22, 22},
	chin = {23, 23},
	closed = {24, 25},
}
local FIRST_SLOT, LAST_SLOT = 8, 25
-- the flexes that show where the mouth and the brows are: those of Source models and those of our people, which have the names of ARKit
local MOUTH = {AU18 = true, mouthPucker = true}
local BROWS = {AU1 = true, browInnerUp = true}
local maps = table.weak("k")

-- the middle of what the flexes with one of these names move, whichever side they are of
local function get_height(found, names, wanted)
	local sum, total = 0, 0

	for _, flex in ipairs(found.skin.Flexes) do
		local name = names[flex.Desc + 1] or ""

		if wanted[name] or wanted[name:match("^(.*)[RL]$")] then
			for k = 0, flex.Count - 1 do
				local d = flex.Deltas + k * 6
				local weight = math.sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2])
				sum = sum + found.geometry.vertices[flex.Indices[k]].position[1] * weight
				total = total + weight
			end
		end
	end

	return total > 0 and sum / total or nil
end

local function rasterize(pixels, geometry, middle, scale)
	local vertices, indices = geometry.vertices, geometry.indices

	for t = 0, geometry.index_count - 3, 3 do
		local a, b, c = vertices[indices[t]], vertices[indices[t + 1]], vertices[indices[t + 2]]
		local ax, ay = a.uv[0] * SIZE - 0.5, a.uv[1] * SIZE - 0.5
		local bx, by = b.uv[0] * SIZE - 0.5, b.uv[1] * SIZE - 0.5
		local cx, cy = c.uv[0] * SIZE - 0.5, c.uv[1] * SIZE - 0.5
		local area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)

		if abs(area) > 1e-6 then
			local ux, uy, uz = b.position[0] - a.position[0], b.position[1] - a.position[1], b.position[2] - a.position[2]
			local vx, vy, vz = c.position[0] - a.position[0], c.position[1] - a.position[1], c.position[2] - a.position[2]
			local n = a.normal
			local facing = (
					uy * vz - uz * vy
				) * n[0] + (
					uz * vx - ux * vz
				) * n[1] + (
					ux * vy - uy * vx
				) * n[2]
			-- whether the texture is mirrored here
			local hand = (facing > 0) == (area > 0) and 1 or -1

			for y = max(ceil(min(ay, by, cy)), 0), min(floor(max(ay, by, cy)), SIZE - 1) do
				for x = max(ceil(min(ax, bx, cx)), 0), min(floor(max(ax, bx, cx)), SIZE - 1) do
					local s = ((x - ax) * (cy - ay) - (y - ay) * (cx - ax)) / area
					local r = ((bx - ax) * (y - ay) - (by - ay) * (x - ax)) / area

					if s >= -1e-4 and r >= -1e-4 and s + r <= 1.0001 then
						local o = (y * SIZE + x) * 4
						pixels[o] = (a.position[1] + uy * s + vy * r - middle[2]) * scale
						pixels[o + 1] = (a.position[2] + uz * s + vz * r - middle[3]) * scale
						pixels[o + 2] = (a.position[0] + ux * s + vx * r - middle[1]) * scale
						pixels[o + 3] = hand
					end
				end
			end
		end
	end
end

-- goes on in a straight line past the edges, so that the slope at them stays what it is
local function spread(pixels)
	local steps = {{1, 0}, {-1, 0}, {0, 1}, {0, -1}}

	for _ = 1, SPREAD do
		local before = ffi.new("float[?]", SIZE * SIZE * 4)
		ffi.copy(before, pixels, ffi.sizeof(before))

		for y = 0, SIZE - 1 do
			for x = 0, SIZE - 1 do
				local o = (y * SIZE + x) * 4

				if before[o + 3] == 0 then
					local count, hand, sx, sy, sz = 0, 0, 0, 0, 0

					for _, step in ipairs(steps) do
						local x1, y1, x2, y2 = x + step[1], y + step[2], x + step[1] * 2, y + step[2] * 2

						if x2 >= 0 and y2 >= 0 and x2 < SIZE and y2 < SIZE then
							local p, q = (y1 * SIZE + x1) * 4, (y2 * SIZE + x2) * 4

							if before[p + 3] ~= 0 and before[q + 3] == before[p + 3] then
								count, hand = count + 1, before[p + 3]
								sx = sx + before[p] * 2 - before[q]
								sy = sy + before[p + 1] * 2 - before[q + 1]
								sz = sz + before[p + 2] * 2 - before[q + 2]
							end
						end
					end

					if count > 0 then
						pixels[o], pixels[o + 1], pixels[o + 2], pixels[o + 3] = sx / count, sy / count, sz / count, hand
					end
				end
			end
		end
	end
end

-- parts of the texture that touch can be far from each other on the face
local function is_near(pixels, a, b)
	return abs(pixels[a] - pixels[b]) + abs(pixels[a + 1] - pixels[b + 1]) + abs(pixels[a + 2] - pixels[b + 2]) < 0.2
end

-- every texel becomes the middle of itself and those next to it, in pairs that lie opposite, so that nothing is pulled
-- away from an edge
local function smooth(pixels)
	local before = ffi.new("float[?]", SIZE * SIZE * 4)

	for _ = 1, SMOOTH do
		for _, step in ipairs{4, SIZE * 4} do
			ffi.copy(before, pixels, ffi.sizeof(before))

			for y = 1, SIZE - 2 do
				for x = 1, SIZE - 2 do
					local o = (y * SIZE + x) * 4
					local hand = before[o + 3]

					if
						hand ~= 0 and
						before[o - step + 3] == hand and
						before[o + step + 3] == hand and
						is_near(before, o, o - step) and
						is_near(before, o, o + step)
					then
						for c = o, o + 2 do
							pixels[c] = before[c] * 0.5 + (before[c - step] + before[c + step]) * 0.25
						end
					end
				end
			end
		end
	end
end

-- the places where the lips meet in the middle, by where the material has them on its texture, and what moves them up and down
local function get_lips(found, places)
	local out = {skin = found.skin, apart = 0, moves = {}}
	local signs = {}

	for sign, down in pairs{[1] = places[3], [-1] = places[4]} do
		local best, nearest = nil, math.huge

		for i = 0, found.geometry.vertex_count - 1 do
			local uv = found.geometry.vertices[i].uv
			local distance = (uv[0] - down) ^ 2 + (uv[1] - places[1]) ^ 2

			if distance < nearest then best, nearest = i, distance end
		end

		signs[best] = sign
		out.apart = out.apart + found.geometry.vertices[best].position[1] * sign
	end

	for i, flex in ipairs(found.skin.Flexes) do
		local right, left = 0, 0

		for k = 0, flex.Count - 1 do
			local sign = signs[flex.Indices[k]]

			if sign then
				local amount, side = flex.Deltas[k * 6 + 1] * sign, flex.Sides[k] / 255
				right, left = right + amount * (1 - side), left + amount * side
			end
		end

		if right ~= 0 or left ~= 0 then
			out.moves[#out.moves + 1] = {i * 2 - 2, right, left}
		end
	end

	return out
end

-- the texture of the map, once all of the face is on the pixels
local function finish(pixels)
	spread(pixels)
	smooth(pixels)
	return Texture.New{
		width = SIZE,
		height = SIZE,
		format = "r32g32b32a32_sfloat",
		buffer = pixels,
		mip_map_levels = 1,
		sampler = {
			min_filter = "linear",
			mag_filter = "linear",
			wrap_s = "clamp_to_edge",
			wrap_t = "clamp_to_edge",
		},
	}
end

-- the same for a mesh of any kind: geometry has vertices (from 0, with position, normal and uv, x forward and z to their right), indices and index_count
function face_map.MakeTexture(geometry, middle, size)
	local pixels = ffi.new("float[?]", SIZE * SIZE * 4)
	rasterize(pixels, geometry, middle, 1 / size)
	return finish(pixels)
end

-- the floats of a face that are not of its expression, see material/skin_detail.lua. map is as from Get, material has what skin.lua gives it
function face_map.WriteFace(floats, map, material, wrinkles, pores, shine, seed)
	floats[0], floats[1], floats[2], floats[3] = map.brow, map.nose, map.mouth, map.size
	floats[4], floats[5], floats[6], floats[7] = wrinkles * (material.skin_wrinkles or 1), pores, shine, seed
	local fold = material.skin_lid_fold
	floats[26], floats[27] = fold and fold.from or 0, fold and fold.to or 0

	for i = 1, 4 do
		floats[27 + i] = map.lid[i]
	end

	for i = 1, 6 do
		floats[31 + i] = material.skin_corner and material.skin_corner[i] or 0
	end

	floats[38] = material.skin_corner_flesh or 0.5

	for i = 1, 5 do
		floats[47 + i] = material.skin_lips and material.skin_lips[i] or 0
	end

	for i = 1, 8 do
		floats[39 + i] = fold and fold[i] or 0
	end
end

-- every descriptor that pulls at something: its index, the floats it goes to and how much of it. names are DescNames of a Flex
function face_map.GetPulls(names)
	local pulls = {}

	for i, name in ipairs(names) do
		local side = name:match("([RL])$")

		local function add(list)
			for _, pull in ipairs(list or {}) do
				local slots = SLOTS[pull[1]]
				pulls[#pulls + 1] = {
					index = i - 1,
					first = side == "L" and slots[2] or slots[1],
					last = side == "R" and slots[1] or slots[2],
					amount = pull[2],
				}
			end
		end

		for unit in name:gmatch("AU(%d+)") do
			add(UNITS[tonumber(unit)])
		end

		if side then add(NAMED[name:sub(1, -2)]) end
	end

	return pulls
end

local function build(visual, skeleton, found, material)
	local a, b = found.eyes[1].position, found.eyes[2].position
	local size = math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
	local middle = {(a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2}
	local names = skeleton.Flex.DescNames
	local pixels = ffi.new("float[?]", SIZE * SIZE * 4)

	for _, primitive in ipairs(visual.ModelPrimitives) do
		local polygon = primitive:IsValid() and primitive:GetPolygon3D()

		if
			polygon and
			polygon.Skin and
			polygon:GetLODLevel() == 0 and
			primitive:GetMaterial() == material
		then
			local geometry = model_file.GetGeometry(polygon)

			if geometry.indices then rasterize(pixels, geometry, middle, 1 / size) end
		end
	end

	local function to_face(height, default)
		return height and (height - middle[2]) / size or default
	end

	local mouth = to_face(get_height(found, names, MOUTH), -1.03)
	local nose, front = -0.55, -math.huge

	for i = 0, found.geometry.vertex_count - 1 do
		local p = found.geometry.vertices[i].position
		local height = (p[1] - middle[2]) / size

		if
			height < 0 and
			height > mouth and
			abs(p[2] - middle[3]) < size * 0.12 and
			p[0] > front
		then
			nose, front = height, p[0]
		end
	end

	-- the upper lid: how far to the side its inner and outer corners are, how high those are and how high its middle is
	local lid = {math.huge, -math.huge, 0, -math.huge}

	for _, eye in ipairs(found.eyes) do
		for _, place in ipairs(eye.ring) do
			local p = (place.lip or place).position
			local side, height = abs(p[3] - middle[3]) / size, (p[2] - middle[2]) / size

			if side < lid[1] then lid[1], lid.inner = side, height end

			if side > lid[2] then lid[2], lid.outer = side, height end

			lid[4] = max(lid[4], height)
		end
	end

	lid[3] = (lid.inner + lid.outer) / 2
	return {
		texture = finish(pixels),
		size = size,
		brow = to_face(get_height(found, names, BROWS), 0.35),
		nose = nose,
		mouth = mouth,
		lid = lid,
		pulls = face_map.GetPulls(names),
		lips = material.skin_lips and get_lips(found, material.skin_lips),
	}
end

-- the map of the texture of a face, made once for all that have the same model, nil when it has no face that moves
function face_map.Get(visual, skeleton, material)
	if maps[skeleton] == nil then
		local found = skeleton.Flex and face.Find(visual, skeleton)
		maps[skeleton] = found and found.eyes[2] and build(visual, skeleton, found, material) or false
	end

	return maps[skeleton] or nil
end

-- writes how much each muscle pulls, from the descriptors of a rig.
function face_map.WritePulls(map, rig, floats, scratch)
	for i = FIRST_SLOT, LAST_SLOT do
		scratch[i] = 0
	end

	local descriptors, scale = rig.flex_descriptors, rig:GetFlexScale()

	for _, pull in ipairs(map.pulls) do
		local value = min(max(descriptors[pull.index] * pull.amount * scale, 0), 1)

		for i = pull.first, pull.last do
			if value > scratch[i] then scratch[i] = value end
		end
	end

	for i = FIRST_SLOT, LAST_SLOT do
		floats[i] = scratch[i]
	end
end

-- how far apart the lips are in the middle, in millimeters
function face_map.GetLipsApart(map, rig)
	local lips = map.lips

	if not lips then return 0 end

	local apart = lips.apart

	for _, skinned in ipairs(rig.skinned) do
		if skinned.skin == lips.skin and skinned.morph then
			rig:UpdateWeights(skinned)

			for _, move in ipairs(lips.moves) do
				local o = skinned.weight_offset + move[1]
				apart = apart + rig.morph_weights[o] * move[2] + rig.morph_weights[o + 1] * move[3]
			end

			break
		end
	end

	return max(apart, 0) * 1000
end

return face_map
