local ffi = require("ffi")
-- how the scalp slides over the skull and how the ears move, which GNM has no expressions for. Both are made for the face of somebody: the skin goes
-- around the middle of the skull, and an ear stays as it is and takes the skin around it along. All sizes are in meters of life size
local scalp_flexes = {}
-- how far the scalp goes forward and back at the most
local FORWARD, BACK = 0.006, 0.008
-- between which heights it starts to go along, from the top of the ears: in front of the head, at its sides, and behind it
local FROM, TO = {0.03, -0.004, -0.05}, {0.072, 0.03, -0.008}
-- what the muscles behind and above an ear do: how far back, up and toward the middle it goes, and how far its top turns back
local EAR = {
	ear_back = {back = 0.004, up = 0.0008, inward = 0.0006, turn = math.rad(4)},
	ear_up = {back = 0.0006, up = 0.004, inward = 0.0003, turn = math.rad(-2)},
}
-- how far from an ear the skin still goes along
local AROUND = 0.022
-- the back of the skull is looked for this far above the eyes
local ABOVE_EYES = 0.03
local min, max, sqrt, abs = math.min, math.max, math.sqrt, math.abs

local function smooth(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

local function mix(list, along)
	local i = along < 0.5 and 1 or 2
	return list[i] + (list[i + 1] - list[i]) * (along * 2 - i + 1)
end

-- the middle of the skull that the scalp goes around: how high it is, how far forward, and the radius
function scalp_flexes.GetSkull(face)
	local model, points = face.model, face.points
	local eye = points[model.left_eye * 3 + 1] + ABOVE_EYES
	local top, back, front = -math.huge, math.huge, -math.huge

	for point = 0, model.skin_count - 1 do
		local y, z = points[point * 3 + 1], points[point * 3 + 2]
		top = max(top, y)

		if abs(y - eye) < 0.01 then back, front = min(back, z), max(front, z) end
	end

	local radius = (front - back) / 2
	return {y = top - radius, z = (front + back) / 2, radius = radius}
end

-- how far the scalp turns around that, in radians
function scalp_flexes.GetTurns(skull)
	return FORWARD / skull.radius, BACK / skull.radius
end

local function new_ways(count)
	return {
		count = 0,
		points = ffi.new("uint16_t[?]", count),
		moves = ffi.new("float[?]", count * 3),
	}
end

local function add(ways, point, x, y, z)
	local i = ways.count
	ways.points[i] = point
	ways.moves[i * 3], ways.moves[i * 3 + 1], ways.moves[i * 3 + 2] = x, y, z
	ways.count = i + 1
end

-- count, points and moves by name, as those of the expressions of a model: scalp_forward, scalp_back, and ear_back and ear_up with _l and _r
function scalp_flexes.GetWays(face)
	local model, points, normals = face.model, face.points, face.normals
	local count = model.skin_count
	local skull = scalp_flexes.GetSkull(face)
	local out = {scalp_forward = new_ways(count), scalp_back = new_ways(count)}
	local is_ear, ears = {}, {}

	for _, side in ipairs{1, -1} do
		local ear = {
			points = {},
			side = side,
			name = side == 1 and "_l" or "_r",
			x = 0,
			z = 0,
			low = math.huge,
			top = -math.huge,
		}

		for _, point in ipairs(model.ears) do
			if points[point * 3] * side > 0 then
				local o = point * 3
				is_ear[point] = true
				table.insert(ear.points, point)
				ear.x, ear.z = ear.x + points[o], ear.z + points[o + 2]
				ear.low, ear.top = min(ear.low, points[o + 1]), max(ear.top, points[o + 1])
			end
		end

		ear.x, ear.z = ear.x / #ear.points, ear.z / #ear.points

		for name in pairs(EAR) do
			out[name .. ear.name] = new_ways(count)
		end

		ears[#ears + 1] = ear
	end

	local ear_top = (ears[1].top + ears[2].top) / 2
	local forward, back = scalp_flexes.GetTurns(skull)
	local turns = {scalp_forward = forward, scalp_back = -back}

	for point = 0, count - 1 do
		local o = point * 3
		local x, y, z = points[o], points[o + 1], points[o + 2]

		if y > skull.y - 0.1 then
			local nx, ny, nz = normals[o], normals[o + 1], normals[o + 2]
			local with_ear = 0

			for _, ear in ipairs(ears) do
				-- not further than the skin around it reaches
				if
					x * ear.side > 0 and
					abs(z - ear.z) < 0.03 + AROUND and
					y > ear.low - AROUND and
					y < ear.top + AROUND
				then
					local share = is_ear[point] and 1 or 0

					if share == 0 then
						local near = AROUND * AROUND

						for _, other in ipairs(ear.points) do
							local p = other * 3
							near = min(near, (x - points[p]) ^ 2 + (y - points[p + 1]) ^ 2 + (z - points[p + 2]) ^ 2)
						end

						share = 1 - smooth(0, AROUND, sqrt(near))
					end

					if share > 0.001 then
						with_ear = share
						local middle = (ear.low + ear.top) / 2

						for name, way in pairs(EAR) do
							local sin, cos = math.sin(way.turn), math.cos(way.turn)
							local up, forward = y - middle, z - ear.z
							local mx = -way.inward * ear.side
							local my = way.up + up * cos + forward * sin - up
							local mz = -way.back + forward * cos - up * sin - forward

							-- the skin around it slides on the skull
							if not is_ear[point] then
								local off = (mx * nx + my * ny + mz * nz) * (1 - share)
								mx, my, mz = mx - nx * off, my - ny * off, mz - nz * off
							end

							add(out[name .. ear.name], point, mx * share, my * share, mz * share)
						end
					end
				end
			end

			-- 0 in front of the head, 1 behind it
			local along = abs(math.atan2(x, z - skull.z)) / math.pi
			local share = smooth(mix(FROM, along), mix(TO, along), y - ear_top) * (1 - with_ear)

			if share > 0.001 then
				for name, turn in pairs(turns) do
					local sin, cos = math.sin(turn), math.cos(turn)
					local up, forward = y - skull.y, z - skull.z
					local my, mz = up * cos - forward * sin - up, forward * cos + up * sin - forward
					-- the skull does not go along where it is not round
					local off = my * ny + mz * nz
					add(
						out[name],
						point,
						-nx * off * share,
						(my - ny * off) * share,
						(mz - nz * off) * share
					)
				end
			end
		end
	end

	return out
end

return scalp_flexes
