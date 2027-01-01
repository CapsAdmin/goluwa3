-- where the lids of a face touch its eyeballs, for the eye shader (material/eye.lua), which draws the tears that stand
-- there. It follows the expression, and how the eyes are turned in the head. Only for eyes that know their lids and have a `ball`,
-- the radius of the eyeball that is drawn (see get_known_lids in face.lua), and `rim` when the edges of the lids are round: how far those
-- stand out toward each other
local eye = import("goluwa/render3d/material/eye.lua")
local face = import("goluwa/render3d/animation/face.lua")
local add, dot, cross, normalize = face.Add, face.Dot, face.Cross, face.Normalize
local sin, cos, sqrt, min, max, pi = math.sin, math.cos, math.sqrt, math.min, math.max, math.pi
local tear_line = {}
-- steps across the thickness of a lid in which the place where it leaves the eyeball is looked for
local STEPS = 24
local lines = table.weak("k")

-- how far to the side and up places of the lid are from the middle of the eye, in radii of the eyeball, and what moves them up
local function build(found, skeleton)
	local out = {skin = found.skin}
	local wanted = {}

	for _, info in ipairs(found.eyes) do
		local known = skeleton.Eyes[info.index]

		if not known.ball then return end

		local ball, center = known.ball, info.position
		local up, forward = known.up, known.forward
		local side = cross(up, forward)
		local upper, lower = face.GetLidPaths(info)
		local samples = {}

		local function get_places(path, rim)
			local places = {}

			for i, place in ipairs(path) do
				local inner, lip = add(place.position, center, -1), add(place.lip.position, center, -1)
				local best, share = inner, 0
				local highest = -math.huge

				-- where it goes through the surface of the eyeball
				for k = 0, STEPS do
					local p = add(add(inner, add(lip, inner, -1), k / STEPS), up, sin(k / STEPS * pi) * rim)

					if highest == -math.huge then best, share = p, k / STEPS end

					if dot(p, p) >= ball * ball then
						highest = max(highest, dot(p, up) / ball)

						if rim <= 0 then break end
					end
				end

				best = normalize(best)
				places[i] = {
					x = dot(best, side),
					-- a round lower lid hides the place from the front, where the tears are seen above it
					y = rim > 0 and max(dot(best, up), highest + 0.01) or dot(best, up),
					by = {{place.vertices[1], 1 - share}, {place.lip.vertices[1], share}},
				}
			end

			table.sort(places, function(a, b)
				return a.x < b.x
			end)

			return places
		end

		lower, upper = get_places(lower, known.rim or 0), get_places(upper, -(known.rim or 0))
		local first, last = lower[1].x, lower[#lower].x

		for _, places in ipairs{lower, upper} do
			for i = 1, eye.TEAR_SAMPLES do
				local x = first + (last - first) * (i - 1) / (eye.TEAR_SAMPLES - 1)
				local k = 1

				while k < #places - 1 and places[k + 1].x < x do
					k = k + 1
				end

				local a, b = places[k], places[k + 1]
				local t = min(max((x - a.x) / max(b.x - a.x, 1e-6), 0), 1)
				local sample = {y = a.y + (b.y - a.y) * t, moves = {}}
				samples[#samples + 1] = sample

				for _, entry in ipairs{{a, 1 - t}, {b, t}} do
					for _, by in ipairs(entry[1].by) do
						local list = wanted[by[1]] or {}
						wanted[by[1]] = list
						list[#list + 1] = {sample = sample, share = by[2] * entry[2] / ball, up = up}
					end
				end
			end
		end

		-- which end of it is at the nose
		local other = found.eyes[info == found.eyes[1] and 2 or 1]
		local inner = dot(add(other.position, center, -1), side) > 0 and 1 or -1
		out[info.index] = {first = first, last = last, inner = inner, samples = samples}
	end

	for i, flex in ipairs(found.skin.Flexes) do
		local moves = {}

		for k = 0, flex.Count - 1 do
			for _, entry in ipairs(wanted[flex.Indices[k]] or {}) do
				local d = flex.Deltas + k * 6
				local amount = (d[0] * entry.up[1] + d[1] * entry.up[2] + d[2] * entry.up[3]) * entry.share
				local move = moves[entry.sample]

				if not move then
					move = {i * 2 - 2, 0, 0}
					moves[entry.sample] = move
					table.insert(entry.sample.moves, move)
				end

				local side = flex.Sides[k] / 255
				move[2] = move[2] + amount * (1 - side)
				move[3] = move[3] + amount * side
			end
		end
	end

	return out
end

-- the lines of the face of a visual, nil when its eyes do not know their lids
function tear_line.Get(visual, skeleton)
	if lines[skeleton] == nil then
		local found = skeleton.Flex and skeleton.Eyes[1].ball and face.Find(visual, skeleton)
		lines[skeleton] = found and build(found, skeleton) or false
	end

	return lines[skeleton] or nil
end

-- writes them into the params of the eye shader. angles has the yaw and the pitch of each eye (Rig:SetEyeAngles)
function tear_line.Write(line, rig, angles, floats)
	local weights, offset = rig.morph_weights, nil

	for _, skinned in ipairs(rig.skinned) do
		if skinned.skin == line.skin and skinned.morph then
			rig:UpdateWeights(skinned)
			offset = skinned.weight_offset
		end
	end

	for index, info in ipairs(line) do
		local o = eye.GetTearOffset(index)
		local yaw, pitch = angles[index] and angles[index][1] or 0, angles[index] and angles[index][2] or 0
		local sy, cy, sp, cp = sin(yaw), cos(yaw), sin(pitch), cos(pitch)
		floats[o], floats[o + 1], floats[o + 2], floats[o + 3] = info.first, info.last, 1, info.inner
		-- the axes of the eye in those of the head: to the side, up and forward
		floats[o + 4], floats[o + 5], floats[o + 6] = cy, 0, -sy
		floats[o + 8], floats[o + 9], floats[o + 10] = -sy * sp, cp, -cy * sp
		floats[o + 12], floats[o + 13], floats[o + 14] = sy * cp, sp, cy * cp

		for i, sample in ipairs(info.samples) do
			local y = sample.y

			if offset then
				for _, move in ipairs(sample.moves) do
					y = y + weights[offset + move[1]] * move[2] + weights[offset + move[1] + 1] * move[3]
				end
			end

			floats[o + 15 + i] = y
		end
	end
end

return tear_line
