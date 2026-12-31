local ffi = require("ffi")
local bit = require("bit")
local distance = import("lua/gnm/hair/distance.lua")
local sin, cos, sqrt, exp, floor, abs = math.sin, math.cos, math.sqrt, math.exp, math.floor, math.abs
local min, max, atan2, acos, pi = math.min, math.max, math.atan2, math.acos, math.pi
-- grows the hair on a head, hair by hair. Where it grows is measured on the average head, which has the same points as all others, and how it lies
-- on the one that it is for. Hairs next to each other are drawn together to tufts and those to locks, and each tuft or lock has a curl of its
-- own. How it is combed and the numbers of the hairline come from photohuman (MIT, https://github.com/xl0/photohuman), which has the same mesh.
-- All of it is in meters of life size, x to their left, y up and z to the front
local scalp_groom = {}
local Floats, Ints = ffi.typeof("float[?]"), ffi.typeof("int32_t[?]")
-- between the eyes of the average head, in the place where the numbers here are for
local EYES = {1.6044, 0.1125}
-- the middle of the angles on the scalp: how far to the side from the front, and how far down from the top
local MIDDLE_Y, MIDDLE_Z = 1.61, 0.02
-- how far down the hair begins, by how far to the side, in degrees
local HAIRLINE = {
	0,
	55.5,
	10,
	55.8,
	20,
	56.4,
	28,
	56.6,
	35,
	55.6,
	40,
	56.5,
	44,
	60.5,
	49,
	70,
	53,
	80,
	57,
	90,
	61,
	100,
	64,
	107,
	67.5,
	112,
	71,
	112,
	74,
	101,
	78,
	93.5,
	86,
	92.5,
	93,
	96,
	98,
	106,
	104,
	117,
	114,
	128,
	130,
	139,
	150,
	146.5,
	165,
	151,
	180,
	151.5,
}
-- the one that the hair turns around at the crown
local CROWN = {0.006, 1.712, -0.034}
local BEHIND = {0.008, 0.018, 0.03, 0.045, 0.065, 0.09, 0.12}
local MOST_STEPS = 90
-- how far to each side the parting can be
local PART = 0.045

local function clamp01(x)
	return x < 0 and 0 or x > 1 and 1 or x
end

local function smooth(a, b, x)
	local t = clamp01((x - a) / (b - a))
	return t * t * (3 - 2 * t)
end

local function mix(a, b, t)
	return a + (b - a) * t
end

local RANDOM = ffi.new("double[4096]")

do
	local state = 12345

	for i = 0, 4095 do
		state = state * 48271 % 2147483647
		RANDOM[i] = state / 2147483647
	end
end

-- a number from 0 to 1 that is always the same for a whole one
local function hash(i)
	return (RANDOM[i % 4096] + RANDOM[floor(i / 4096 + i * 7) % 4096]) % 1
end

local function corner(x, y, z)
	return RANDOM[bit.band(
			bit.bxor(bit.tobit(x * 73856093), bit.tobit(y * 19349663), bit.tobit(z * 83492791)),
			4095
		)] * 2 - 1
end

-- from -1 to 1
local function noise(x, y, z)
	local i, j, k = floor(x), floor(y), floor(z)
	x, y, z = x - i, y - j, z - k
	local u, v, w = x * x * (3 - 2 * x), y * y * (3 - 2 * y), z * z * (3 - 2 * z)
	local a, b = corner(i, j, k), corner(i + 1, j, k)
	local c, d = corner(i, j + 1, k), corner(i + 1, j + 1, k)
	local e, f = corner(i, j, k + 1), corner(i + 1, j, k + 1)
	local g, h = corner(i, j + 1, k + 1), corner(i + 1, j + 1, k + 1)
	local p, q = a + (b - a) * u, c + (d - c) * u
	local r, s = e + (f - e) * u, g + (h - g) * u
	local m, n = p + (q - p) * v, r + (s - r) * v
	return m + (n - m) * w
end

-- a smooth line through HAIRLINE, for each half of a degree
local LINE = ffi.new("double[362]")

do
	local count = #HAIRLINE / 2

	local function get_slope(i)
		local a, b = max(i - 1, 1), min(i + 1, count)
		return (HAIRLINE[b * 2] - HAIRLINE[a * 2]) / (HAIRLINE[b * 2 - 1] - HAIRLINE[a * 2 - 1])
	end

	local i = 1

	for at = 0, 361 do
		local x = min(at / 2, 180)

		while i < count - 1 and x > HAIRLINE[i * 2 + 1] do
			i = i + 1
		end

		local wide = HAIRLINE[i * 2 + 1] - HAIRLINE[i * 2 - 1]
		local u = (x - HAIRLINE[i * 2 - 1]) / wide
		local u2, u3 = u * u, u * u * u
		LINE[at] = (
				2 * u3 - 3 * u2 + 1
			) * HAIRLINE[i * 2] + (
				u3 - 2 * u2 + u
			) * wide * get_slope(i) + (
				3 * u2 - 2 * u3
			) * HAIRLINE[i * 2 + 2] + (
				u3 - u2
			) * wide * get_slope(i + 1)
	end
end

local function get_line(angle)
	local at = min(max(angle, 0), 180) * 2
	local i = floor(at)
	return LINE[i] + (LINE[i + 1] - LINE[i]) * (at - i)
end

local function get_angles(x, y, z)
	y, z = y - MIDDLE_Y, z - MIDDLE_Z
	local r = sqrt(x * x + y * y + z * z)
	return math.deg(atan2(abs(x), z)), math.deg(acos(y / r)), r
end

-- how far inside of the hairline a place of the average head is, and its angles
local function get_inside(x, y, z)
	local around, down, r = get_angles(x, y, z)
	local slope = (
			get_line(around + 1) - get_line(around - 1)
		) * 0.5 / max(0.3, sin(math.rad(down)))
	local inside = math.rad(get_line(around) - down) * r / sqrt(1 + slope * slope)
	inside = inside + 0.003 * noise(x * 42 + 17, y * 42, z * 42) + 0.0024 * noise(x * 110, y * 110, z * 110) + 0.0014 * noise(x * 300 + 9, y * 300, z * 300)
	return inside, around, down
end

local function new_random(seed)
	local state = (seed * 7919 + 12345) % 2147483646 + 1
	return function()
		state = state * 48271 % 2147483647
		return state / 2147483647
	end
end

local zones = table.weak("k")

-- the triangles of a model that hair can grow on, and where its average head is
local function get_zone(model)
	if zones[model] then return zones[model] end

	local mean, left = model.mean, model.left_eye * 3
	local off_y, off_z = EYES[1] - mean[left + 1], EYES[2] - mean[left + 2]
	local is_ear = {}

	for _, point in ipairs(model.ears) do
		is_ear[point] = true
	end

	local triangles, points, seen = {}, {}, {}
	local all = model.triangles

	for i = 0, (model.head_index_count or model.index_count) - 1, 3 do
		local a, b, c = all[i], all[i + 1], all[i + 2]
		local y = (mean[a * 3 + 1] + mean[b * 3 + 1] + mean[c * 3 + 1]) / 3 + off_y
		local z = (mean[a * 3 + 2] + mean[b * 3 + 2] + mean[c * 3 + 2]) / 3 + off_z

		if
			y > 1.49 and
			(
				y > 1.655 or
				z < 0.09
			)
			and
			not (
				is_ear[a] or
				is_ear[b] or
				is_ear[c]
			)
		then
			triangles[#triangles + 1] = {a, b, c}

			for _, point in ipairs{a, b, c} do
				if not seen[point] then
					seen[point] = true
					points[#points + 1] = point
				end
			end
		end
	end

	zones[model] = {
		triangles = triangles,
		points = points,
		is_ear = is_ear,
		off_y = off_y,
		off_z = off_z,
	}
	return zones[model]
end

-- how large somebody's skull is and where, as what the places of the average head are multiplied by and moved
local function get_fit(zone, mean, points)
	local a, b = {0, 0, 0}, {0, 0, 0}
	local count = #zone.points

	for _, point in ipairs(zone.points) do
		for k = 0, 2 do
			a[k + 1] = a[k + 1] + points[point * 3 + k] / count
			b[k + 1] = b[k + 1] + mean[point * 3 + k] / count
		end
	end

	b[2], b[3] = b[2] + zone.off_y, b[3] + zone.off_z
	local ours, theirs = 0, 0

	for _, point in ipairs(zone.points) do
		local o = point * 3
		ours = ours + sqrt((points[o] - a[1]) ^ 2 + (points[o + 1] - a[2]) ^ 2 + (points[o + 2] - a[3]) ^ 2)
		theirs = theirs + sqrt(
				(
						mean[o] - b[1]
					) ^ 2 + (
						mean[o + 1] + zone.off_y - b[2]
					) ^ 2 + (
						mean[o + 2] + zone.off_z - b[3]
					) ^ 2
			)
	end

	local scale = ours / theirs
	return scale, a[1] - b[1] * scale, a[2] - b[2] * scale, a[3] - b[3] * scale
end

-- which of the first `most` places is the nearest of each one after those, on the same side, or -1
local function find_nearest(places, side, count, most, size, pause)
	local cells, out, wide = {}, Ints(count), size * 1.6

	local function get_key(x, y, z, s)
		return ((x + 512) * 1024 + y + 512) * 2048 + (z + 512) * 2 + s
	end

	for i = 0, most - 1 do
		local key = get_key(
			floor(places[i * 3] / wide),
			floor(places[i * 3 + 1] / wide),
			floor(places[i * 3 + 2] / wide),
			side[i]
		)
		local cell = cells[key] or {}
		cells[key] = cell
		cell[#cell + 1] = i
		out[i] = -1
	end

	for i = most, count - 1 do
		if i % 512 == 0 then pause() end

		local px, py, pz = places[i * 3], places[i * 3 + 1], places[i * 3 + 2]
		local cx, cy, cz = floor(px / wide), floor(py / wide), floor(pz / wide)
		local best, nearest = -1, math.huge

		for z = cz - 1, cz + 1 do
			for y = cy - 1, cy + 1 do
				for x = cx - 1, cx + 1 do
					local cell = cells[get_key(x, y, z, side[i])]

					if cell then
						for k = 1, #cell do
							local j = cell[k]
							local d = (
									px - places[j * 3]
								) ^ 2 + (
									py - places[j * 3 + 1]
								) ^ 2 + (
									pz - places[j * 3 + 2]
								) ^ 2

							if d < nearest then best, nearest = j, d end
						end
					end
				end
			end
		end

		out[i] = best
	end

	return out
end

-- how high the neck, the shoulders and what is worn there are below any place, so that hair that falls goes around them
local function new_ground(field, low_x, low_z, chin, pause)
	local STEP = 0.008
	local wide, deep = 64, 56
	local heights = Floats(wide * deep)

	for k = 0, deep - 1 do
		pause()

		for i = 0, wide - 1 do
			local x, z = low_x + i * STEP, low_z + k * STEP
			local y = chin + 0.01

			while y > field.y + 0.012 and field:Get(x, y, z) > 0.002 do
				y = y - 0.005
			end

			heights[i + wide * k] = y > field.y + 0.012 and y or -9
		end
	end

	return function(x, z)
		local u = min(max((x - low_x) / STEP, 0), wide - 1.001)
		local v = min(max((z - low_z) / STEP, 0), deep - 1.001)
		local i, k = floor(u), floor(v)
		local a, b, at = u - i, v - k, i + wide * k
		return (
				heights[at] * (
					1 - a
				) + heights[at + 1] * a
			) * (
				1 - b
			) + (
				heights[at + wide] * (
					1 - a
				) + heights[at + wide + 1] * a
			) * b
	end
end

-- how much of the skin at a point of a model is seen as hair below the hair of a style, from 0 to 1
function scalp_groom.GetCover(style, model, point)
	local zone = get_zone(model)
	local mean, o = model.mean, point * 3
	local x, y, z = mean[o], mean[o + 1] + zone.off_y, mean[o + 2] + zone.off_z

	if y < 1.49 or zone.is_ear[point] or not (y > 1.655 or z < 0.09) then
		return 0
	end

	local cover = smooth(-0.002, 0.014, (get_inside(x, y, z))) * style.cover

	if style.flow == "part" then
		local part = (style.part or 0) * PART * smooth(-0.075, -0.02, z)
		cover = cover * (1 - 0.6 * exp(-((x - part) / 0.005) ^ 2) * smooth(-0.035, 0.01, z))
	end

	return cover
end

-- a head without a body ends below the shoulders. This goes on straight down from there, for hair that is longer
function scalp_groom.GetSkirt(model, points, normals)
	local DOWN = 0.25
	local triangles, seen, edges = model.triangles, {}, {}

	for i = 0, model.index_count - 1, 3 do
		for k = 0, 2 do
			local a, b = triangles[i + k], triangles[i + (k + 1) % 3]
			local key = math.min(a, b) * 65536 + math.max(a, b)
			seen[key] = not seen[key] and {a, b} or false
		end
	end

	for _, edge in pairs(seen) do
		-- the other openings are those of the eyes and the mouth
		if edge and points[edge[1] * 3 + 1] < points[model.left_eye * 3 + 1] - 0.13 then
			edges[#edges + 1] = edge
		end
	end

	local out, ways, indices = Floats(#edges * 12), Floats(#edges * 12), Ints(#edges * 6)

	for i, edge in ipairs(edges) do
		for k = 0, 3 do
			local from, to = edge[k % 2 + 1] * 3, ((i - 1) * 4 + k) * 3
			local nx, nz = normals[from], normals[from + 2]
			local length = 1 / sqrt(nx * nx + nz * nz + 1e-12)
			out[to], out[to + 1], out[to + 2] = points[from], points[from + 1] - (k > 1 and DOWN or 0), points[from + 2]
			ways[to], ways[to + 1], ways[to + 2] = nx * length, 0, nz * length
		end

		for k, corner in ipairs{0, 1, 2, 1, 3, 2} do
			indices[(i - 1) * 6 + k - 1] = (i - 1) * 4 + corner
		end
	end

	return {points = out, normals = ways, triangles = indices, count = #edges * 6}
end

-- capsules in the neck, the shoulders and the chest that hair does not fall into, as large as what is measured there. Each goes along with a bone
local BODY = {
	-- bone, and both ends: to the left, and how far below the chin
	{"Neck1", 0, -0.02, 0, 0.06},
	{"L_Clavicle", 0.045, 0.085, 0.15, 0.1},
	{"R_Clavicle", -0.045, 0.085, -0.15, 0.1},
}
-- those of the chest are right below its surface, at the back and at the front: bone, and how far below the chin
local CHEST = {
	{"Spine4", 0.11},
	{"Spine4", 0.145},
	{"Spine4", 0.18},
	{"Spine4", 0.215},
	{"Spine2", 0.25},
	{"Spine2", 0.285},
	{"Spine2", 0.32},
	{"Spine2", 0.355},
}
local CHEST_SIDE, CHEST_RADIUS = 0.085, 0.05

local function get_body(field, chin, scale, org_x, org_z)
	local out = {}
	local step = 0.004

	-- the deepest place there
	for _, info in ipairs(BODY) do
		local capsule = {bone = info[1]}

		for k = 0, 1 do
			local x, y = org_x + info[2 + k * 2] * scale, chin - info[3 + k * 2] * scale
			local deepest, at = 0, nil

			for i = 0, 76 do
				local z = org_z - 0.16 + i * step
				local height = field:Get(x, y, z)

				if height < deepest then deepest, at = height, z end
			end

			if at then capsule[k + 1] = {x, y, at, -deepest} end
		end

		if capsule[1] and capsule[2] then out[#out + 1] = capsule end
	end

	for _, info in ipairs(CHEST) do
		for way = 1, -1, -2 do
			local capsule = {bone = info[1]}

			for k = 0, 1 do
				local x, y = org_x + (k * 2 - 1) * CHEST_SIDE * scale, chin - info[2] * scale
				-- from the back or the front until it is that deep, or as deep as it gets
				local deepest, at = 0, nil

				for i = 0, 100 do
					local z = org_z + (0.21 - i * step) * -way
					local height = field:Get(x, y, z)

					if height < deepest then deepest, at = height, z end

					if deepest < -CHEST_RADIUS * scale or at and height > deepest + 0.01 then
						break
					end
				end

				if at then capsule[k + 1] = {x, y, at, -deepest} end
			end

			if capsule[1] and capsule[2] then out[#out + 1] = capsule end
		end
	end

	return out
end

-- model and points are of a face (face.lua), surfaces what the hair lies on (distance.lua). Returns the hairs: `count` of them with `points` places
-- each (pause is called all the time while it works, to do it bit by bit), their normals at the root, widths, tones and lengths, which lock each belongs to, get_height(x, y, z), and what is in the body (BODY)
function scalp_groom.Grow(style, model, points, normals, surfaces, seed, pause)
	local zone = get_zone(model)
	local scale, org_x, org_y, org_z = get_fit(zone, model.mean, points)
	local mean, off_y, off_z = model.mean, zone.off_y, zone.off_z
	local random = new_random(seed)
	local K = style.points
	local is_part, is_crop, is_coils = style.flow == "part", style.flow == "crop", style.flow == "coils"
	local is_long = style.hem ~= nil
	local field

	if is_long then
		field = distance.New(
			surfaces,
			{org_x - 0.25, org_y + 1.13 * scale, org_z - 0.21},
			{org_x + 0.25, org_y + 1.76 * scale, org_z + 0.22},
			0.0062,
			pause
		)
	else
		field = distance.New(
			surfaces,
			{org_x - 0.115, org_y + 1.44 * scale, org_z - 0.13},
			{org_x + 0.115, org_y + 1.755 * scale, org_z + 0.18},
			0.004,
			pause
		)
	end

	local part_x = (style.part or 0) * PART

	local function get_part(z)
		return part_x * smooth(-0.075, -0.02, z)
	end

	-- where it falls to more than one side there have to be more of them, or the skin is seen
	local function get_gap(x, z)
		local crown = exp(-((x - CROWN[1]) / 0.015) ^ 2 - ((z - CROWN[3]) / 0.017) ^ 2)

		if not is_part then return crown end

		return max(exp(-((x - get_part(z)) / 0.0065) ^ 2) * smooth(-0.055, -0.025, z), crown)
	end

	pause()
	-- the roots
	local more = is_part and 1.5 or is_crop and 0.7 or 0
	local areas, total = {}, 0

	for i, t in ipairs(zone.triangles) do
		local a, b, c = t[1] * 3, t[2] * 3, t[3] * 3
		local ux, uy, uz = points[b] - points[a], points[b + 1] - points[a + 1], points[b + 2] - points[a + 2]
		local vx, vy, vz = points[c] - points[a], points[c + 1] - points[a + 1], points[c + 2] - points[a + 2]
		total = total + 0.5 * sqrt((uy * vz - uz * vy) ^ 2 + (uz * vx - ux * vz) ^ 2 + (ux * vy - uy * vx) ^ 2)
		areas[i] = total
	end

	local tries = floor(total * 1e4 * style.hairs * (1 + more))
	local found = Floats(tries * 9)
	local count, at = 0, 1

	for i = 0, tries - 1 do
		if i % 2048 == 0 then pause() end

		local wanted = (i + random()) / tries * total

		while at < #areas and areas[at] < wanted do
			at = at + 1
		end

		local v = (i * 0.7548776662 + random() * 0.35) % 1
		local w = (i * 0.569840291 + random() * 0.35) % 1

		if v + w > 1 then v, w = 1 - v, 1 - w end

		local u = 1 - v - w
		local t = zone.triangles[at]
		local a, b, c = t[1] * 3, t[2] * 3, t[3] * 3
		local x = mean[a] * u + mean[b] * v + mean[c] * w
		local y = mean[a + 1] * u + mean[b + 1] * v + mean[c + 1] * w + off_y
		local z = mean[a + 2] * u + mean[b + 2] * v + mean[c + 2] * w + off_z
		local inside, around, down = get_inside(x, y, z)

		if inside > -0.004 then
			-- at the nape the line is not crisp
			local nape = is_long and 0 or 0.016 * smooth(120, 145, around) * smooth(118, 130, down)
			local share = smooth(-0.004, 0.009 + nape, inside) ^ 1.35 * mix(0.72, 1, smooth(0.002, 0.02, inside))
			share = share * (1 + more * (y > 1.66 and get_gap(x, z) or 0)) / (1 + more)

			if random() < share then
				local o = count * 9
				found[o], found[o + 1], found[o + 2] = x, y, z

				for k = 0, 2 do
					found[o + 3 + k] = points[a + k] * u + points[b + k] * v + points[c + k] * w
					found[o + 6 + k] = normals[a + k] * u + normals[b + k] * v + normals[c + k] * w
				end

				count = count + 1
			end
		end
	end

	-- in any order, so that the first ones of them are all over the head
	local order = Ints(count)

	for i = 0, count - 1 do
		order[i] = i
	end

	for i = count - 1, 1, -1 do
		local k = floor(random() * (i + 1))
		order[i], order[k] = order[k], order[i]
	end

	pause()
	local own, roots, ups = Floats(count * 3), Floats(count * 3), Floats(count * 3)

	for i = 0, count - 1 do
		local o = order[i] * 9

		for k = 0, 2 do
			own[i * 3 + k], roots[i * 3 + k], ups[i * 3 + k] = found[o + k], found[o + 3 + k], found[o + 6 + k]
		end
	end

	local area = count / style.hairs * 1e-4
	local locks = min(count, max(floor(area / style.lock[1] ^ 2), 4))
	local tufts = min(count, max(floor(area / style.tuft[1] ^ 2), locks))
	local side, front, bias = Ints(count), Ints(count), Floats(count)

	for i = 0, count - 1 do
		if i % 1024 == 0 then pause() end

		local x, y, z = own[i * 3], own[i * 3 + 1], own[i * 3 + 2]
		local edge = get_part(z) + 0.0016 * noise(z * 75, 1, 5) + (
				random() - 0.5
			) * (
				hash(i * 3 + 1) < 0.2 and
				0.008 or
				0.0014
			)
		edge = edge + 0.05 * smooth(-0.012, -0.04, z) * noise(x * 60, y * 60, z * 60 + 7)
		side[i] = x > edge and 1 or 0
		front[i] = 1
		bias[i] = get_angles(x, y, z) - (
				side[i] == 1 and
				104 or
				92
			) - 10 * noise(x * 28, y * 28, z * 28)
	end

	local lock_of = find_nearest(roots, side, tufts, locks, style.lock[1], pause)
	local tuft_of = find_nearest(roots, side, count, tufts, style.tuft[1], pause)
	local lock_id, tuft_id = Ints(count), Ints(count)

	for i = 0, count - 1 do
		local t = tuft_of[i] < 0 and i or tuft_of[i]
		tuft_id[i] = t
		lock_id[i] = t < tufts and lock_of[t] >= 0 and lock_of[t] or t
	end

	if is_long then
		for i = 0, count - 1 do
			front[i] = bias[lock_id[i]] < 0 and 1 or 0
		end
	end

	pause()
	-- the chin
	local chin = math.huge

	for i = 0, (model.head_index_count or model.index_count) - 1 do
		local o = model.triangles[i] * 3

		if
			abs(mean[o]) < 0.012 and
			mean[o + 2] + off_z > 0.125 and
			mean[o + 1] + off_y < 1.51 and
			mean[o + 1] + off_y > 1.45
		then
			chin = min(chin, points[o + 1])
		end
	end

	local hem = is_long and chin - style.hem or -9
	local get_ground = is_long and new_ground(field, org_x - 0.25, org_z - 0.21, chin, pause)
	local bottom = field.y + 0.02
	local places = Floats(count * K * 3)
	local widths, lengths, lies, strays = Floats(count), Floats(count), Floats(count), Ints(count)
	local path = Floats((MOST_STEPS + 1) * 3)

	-- which way the hair is combed at a place of the average head, on skin that goes up by ny
	local function get_comb(x, y, z, ny, k)
		if is_part then
			local back, top = smooth(0.012, -0.04, z), clamp01(ny * 1.25)
			local cx = mix(k * (0.25 + top), -x * (is_long and 1.2 or 5) * smooth(-0.03, -0.075, z), back)
			local cy = -mix(0.12 + 0.95 * (1 - top), 1, back)
			local cz = mix(-(style.back or 0.3) * (1 + 0.5 * smooth(0.05, 0.1, z)), -0.1, back) * (
					is_long and
					1 - 0.55 * (
						1 - top
					)
					or
					1
				)

			if style.frame then
				local frame = style.frame * smooth(0.03, 0.075, z)
				cz = cz + frame * (0.9 - 0.5 * top)
				cy = cy - frame * 0.5 * (1 - top)
			end

			-- where the parting ends it is swept back over the crown
			local ends = top * exp(-((x - get_part(z)) / 0.017) ^ 2) * smooth(0.045, 0.008, z) * smooth(-0.07, -0.045, z)
			return cx * (1 - 0.85 * ends), cy, cz - 1.3 * ends
		elseif is_crop then
			local top = smooth(0.45, 0.85, ny) * smooth(-0.07, 0, z)
			local dx = x - CROWN[1]
			local cx = mix(dx, dx * 1.2 + 0.012 * noise(x * 40, 3, z * 40), top) * 9 + 0.32 * top * smooth(0.03, 0.08, z)
			return cx,
			mix(y - CROWN[2], 0, top) * 9,
			mix(z - CROWN[3], 0.11 - 0.05 * smooth(0.045, 0.085, z), top) * 9
		end

		local cx, cy, cz = x - CROWN[1], y - CROWN[2], z - CROWN[3]
		local turn = 0.9 * exp(-sqrt(cx * cx + cz * cz) / 0.02)
		return (cx - cz * turn) * 9, cy * 9, (cz + cx * turn) * 9
	end

	-- the same on the person, turned around the crown
	local function comb(px, py, pz, nx, ny, nz, k)
		local x, y, z = (px - org_x) / scale, (py - org_y) / scale, (pz - org_z) / scale
		local cx, cy, cz = get_comb(x, y, z, ny, k)

		if is_crop then
			local whorl = 1.25 * exp(-((x - CROWN[1]) / 0.034) ^ 2 - ((z - CROWN[3]) / 0.034) ^ 2) * smooth(1.62, 1.665, y)

			if whorl > 0.02 then
				local d = cx * nx + cy * ny + cz * nz
				local c, s = cos(whorl), sin(whorl)
				local a, b, e = cx - d * nx, cy - d * ny, cz - d * nz
				cx = a * c + (ny * e - nz * b) * s
				cy = b * c + (nz * a - nx * e) * s
				cz = e * c + (nx * b - ny * a) * s
			end
		end

		return cx, cy, cz
	end

	-- the line a hair goes along, without its curl
	local function grow(i)
		local rx, ry, rz = roots[i * 3], roots[i * 3 + 1], roots[i * 3 + 2]
		local nx, ny, nz = ups[i * 3], ups[i * 3 + 1], ups[i * 3 + 2]
		local tx, ty, tz = own[i * 3], own[i * 3 + 1], own[i * 3 + 2]
		local inside, around, down = get_inside(tx, ty, tz)
		local lock, k = lock_id[i], side[i] == 1 and 1 or -1
		local snug = style.snug or 0
		local top = 1 - smooth(snug > 0 and 40 or 46, snug > 0 and 82 or 76, down)
		local length = mix(
			mix(style.length[2], style.length[3], smooth(100, 135, around)),
			style.length[1],
			top
		)

		-- shorter from the crown down, so that nothing stands over the back
		if style.crown then
			length = mix(
				length,
				mix(style.crown, style.length[3], smooth(28, 100, down)),
				smooth(75, 125, around) * smooth(6, 26, down)
			)
		end

		local fade, baby = style.fade or 0, 1 - smooth(-0.002, 0.01, inside)
		length = length * mix(
				1,
				0.2 + 0.8 * smooth(0, 0.055, inside),
				min(fade * smooth(80, 92, down) * 0.7, 1)
			)
		length = length * (0.3 + 0.7 * smooth(-0.004, 0.013, inside))
		length = length * mix(1, 0.5, baby * random()) * mix(1, 0.7 + 0.45 * random(), is_long and 0.25 or 1) * (
				random() < 0.06 and
				0.6 or
				1
			)

		if is_crop then length = length * (1 + 0.35 * noise(tx * 75, 7, tz * 75)) end

		local is_stray = random() < (style.stray or 0) * style.frizz * 5

		if is_stray then
			local r = random()
			length = min(length * (0.12 + 0.6 * r ^ 1.5), 0.02 + 0.045 * r)
		end

		local reach = max(0.0012, length * style.along)
		widths[i] = style.width * 1e-6 * mix(1, 0.62, baby) * (
				0.8 + 0.4 * random()
			) * (
				is_stray and
				0.7 or
				1
			)
		strays[i] = is_stray and
			2 or
			random() < 0.05 * style.frizz * (
				is_long and
				0.6 or
				1
			)
			and
			1 or
			0
		-- across the skin the way it is combed, and turned a bit so that hairs cross each other
		local cx, cy, cz = comb(rx, ry, rz, nx, ny, nz, k)
		local d = cx * nx + cy * ny + cz * nz
		local ux, uy, uz = cx - d * nx, cy - d * ny, cz - d * nz
		local l = 1 / (sqrt(ux * ux + uy * uy + uz * uz) + 1e-9)
		ux, uy, uz = ux * l, uy * l, uz * l
		local turn = (
				is_stray and
				(
					random() - 0.5
				) * 1.6 or
				0
			) + (
				style.mess or
				0
			) * 2.4 * (
				noise(tx * 70 + 5, ty * 70, tz * 70) + 0.5 * noise(tx * 190, ty * 190, tz * 190 + 3)
			)
		local cross = 0.12 + 0.5 * style.frizz * (style.mess or 0.1)

		if is_crop then
			cross = cross + 3 * exp(-((tx - CROWN[1]) / 0.024) ^ 2 - ((tz - CROWN[3]) / 0.024) ^ 2) * top
		elseif is_part then
			cross = cross + 2.6 * exp(-((tx - 0.006) / 0.02) ^ 2 - ((tz + 0.022) / 0.022) ^ 2)
		end

		turn = turn + (random() - 0.5) * cross
		local c, s = cos(turn), sin(turn)
		local wx, wy, wz = ny * uz - nz * uy, nz * ux - nx * uz, nx * uy - ny * ux
		ux, uy, uz = ux * c + wx * s, uy * c + wy * s, uz * c + wz * s
		-- the front of a crop stands up
		local brow = is_crop and top * smooth(0.025, 0.075, tz) or 0
		local to_part = is_part and abs(tx - get_part(tz)) or 1
		-- hair next to the parting lies over the skin there and only opens at the front
		local bridge = is_part and smooth(0.05, 0.012, tz) or 0
		local seam = bridge * exp(-(to_part / 0.022) ^ 2)
		local flat = is_part and
			mix(0.6, 1, min(1, smooth(0, 0.03, to_part) + max(smooth(-0.02, -0.06, tz), bridge))) or
			1
		local rise = (style.rise or 0.035) * mix(1, 0.3, seam)
		local lift = style.lift

		if is_part then
			lift = lift * (
					1 - (
						style.lean or
						0.6
					) * (
						1 - 2.5 * bridge
					) * exp(-(to_part / 0.016) ^ 2) * smooth(-0.06, -0.03, tz)
				) + 0.75 * seam
		end

		lift = lift * 0.95 + (
				random() - 0.5
			) * 0.3 + (
				is_stray and
				0.25 * random()
				or
				0
			) + 0.4 * brow
		lift = min(1.5, lift) * mix(1, 0.75, baby) * (1 - 0.6 * snug * (1 - top))
		c, s = cos(lift), sin(lift)
		local dx, dy, dz = ux * c + nx * s, uy * c + ny * s, uz * c + nz * s

		if is_coils then
			local tilt = (style.tilt or 0.4) + 0.25 * style.frizz
			dx, dy, dz = dx + (random() - 0.5) * tilt,
			dy + (random() - 0.5) * tilt,
			dz + (random() - 0.5) * tilt
			l = 1 / sqrt(dx * dx + dy * dy + dz * dz)
			dx, dy, dz = dx * l, dy * l, dz * l
		end

		local steps = min(MOST_STEPS - 1, max(K - 1, math.ceil(reach / (is_long and 0.011 or 0.005))))
		local step = reach / steps
		local follow = 1 - exp(-step / (style.bend * (1 + brow) * (1 - 0.5 * seam)))

		if is_stray then follow = follow * 0.6 end

		local layer = is_long and 0.45 * random() + 0.55 * hash(lock * 41 + 1) or random()
		local is_front = front[i] == 1
		local lead = 0.03 + 0.05 * hash(lock * 43 + 9)
		local spread = is_front and
			0.05 + 0.096 * clamp01(smooth(20, 100, around) * 0.75 + 0.5 * hash(lock * 47 + 5) - 0.12)
			or
			0
		local outer = (is_front and 0.118 or 0.088) + 0.03 * hash(lock * 53 + 5)
		local off = style.volume * (
				1 - snug * (
					1 - top
				)
			) * min(1, flat) * (
				0.2 + 0.8 * layer
			) + (
				is_stray and
				0.002 + 0.009 * random() ^ 2 or
				0
			)
		local ends = -9

		if is_long then
			ends = hem + (
					random() - 0.5
				) * (
					random() < 0.3 and
					0.05 or
					0.018
				) * 1.6 + 0.03 * noise(tx * 24, ty * 24, tz * 24) + 0.016 * noise(tx * 60, ty * 60, tz * 60)
			ends = ends + 0.06 * hash(lock * 67 + 1) ^ 2

			if is_front then
				ends = ends + style.layers * smooth(70, 30, around) * smooth(0.035, 0.012, inside) * smooth(0.25, 0.8, hash(lock * 61 + 3))
			end
		end

		local x, y, z = rx, ry, rz
		local used, last = steps, 1
		path[0], path[1], path[2] = x, y, z

		for step_i = 1, steps do
			local along = step_i * step
			local px, py, pz = dx, dy, dz
			local down_pull = style.fall * smooth(0, 0.1, along) * 1.3

			if not is_coils then
				local height
				height, nx, ny, nz = field:Get(x, y, z, true)
				local exact = field:Get(x, y, z)
				cx, cy, cz = comb(x, y, z, nx, ny, nz, k)
				local on = smooth(0.045, 0.012, exact) * (1 - 0.82 * brow)
				d = cx * nx + cy * ny + cz * nz
				px, py, pz = (cx - d * nx) * on, (cy - d * ny) * on, (cz - d * nz) * on
				local q = 1 / (sqrt(px * px + py * py + pz * pz) + 0.15)
				-- to where it lies above the skin
				local pull = off * (
						1 - exp(-along / rise)
					) * (
						is_part and
						mix(1, style.crown_volume or 0.62, smooth(0.45, 0.95, ny)) or
						1
					)
				pull = (pull + 0.0006 - exact) * (is_stray and 26 or 55) * on
				px, py, pz = px * q + nx * pull, py * q + ny * pull, pz * q + nz * pull
				down_pull = down_pull * mix(1, 0.35, on * clamp01(ny + 0.2))

				-- nothing combs it below the ear: it hangs, goes around the shoulder in front or behind, and slides down what it lands on
				if is_long and y < chin + (is_front and 0.11 or 0.15) then
					local free = is_front and smooth(0.11, 0.03, y - chin) or smooth(0.15, 0.06, y - chin)
					local clear = 0.0012 + off * 0.4
					local near = smooth(0.011, 0.001, exact - clear)
					local to_side = k * (x - org_x)
					local slide = min(0, -ny) * near * 1.02
					px, py, pz = px * (1 - free) - slide * nx * 0.12 * free,
					py * (1 - free) - slide * ny * down_pull * free,
					pz * (1 - free) - slide * nz * down_pull * free
					local steep = 0

					if is_front then
						local ground = get_ground(x, z)
						pz = pz + free * smooth(lead, 0.004, y - ground) * smooth(hem + 0.01, hem + 0.07, ground) * 1.35
						px = px + k * free * (
								max(-0.4, min(0.6, (spread - to_side) * 12)) * smooth(-0.03, 0.05, chin - y) - 1.6 * smooth(outer - 0.012, outer + 0.02, to_side)
							)
					else
						local above = 0.2

						for e = 1, #BEHIND do
							local ground = get_ground(x, z - BEHIND[e])
							local v = y - ground - clear
							local t = ground > bottom and
								BEHIND[e] / max(0.6 * BEHIND[e], v) * smooth(hem - 0.01, hem + 0.05, ground)
								or
								0

							if t > steep then steep, above = t, max(0.02, v) end
						end

						pz = pz - steep * down_pull * free * mix(mix(0.5, 1.2, smooth(0.15, 0.6, layer)), 1.2, smooth(0.16, 0.04, above))
						local wide = to_side - outer

						if wide > -0.02 then
							px = px - k * free * down_pull * min(1, max(0, wide + 0.008) / max(0.03, above) * 1.3)
						end
					end

					-- it would end up on the arm
					if to_side > 0.16 and near > 0.3 and ny > 0.6 and step_i > 4 then
						widths[i], used = 0, step_i
						path[step_i * 3], path[step_i * 3 + 1], path[step_i * 3 + 2] = x, y, z

						break
					end

					local up = max(
							(clear - exact) * 45 * smooth(0.02, 0.004, exact - clear),
							min(0, 2.4 * steep - 0.4)
						) * free

					if up > 0 or ny > -0.1 then
						px, py, pz = px + nx * up, py + ny * up, pz + nz * up
					end
				end
			end

			py = py - down_pull
			l = 1 / (sqrt(px * px + py * py + pz * pz) + 1e-6)
			dx, dy, dz = dx + (px * l - dx) * follow,
			dy + (py * l - dy) * follow,
			dz + (pz * l - dz) * follow
			l = 1 / (sqrt(dx * dx + dy * dy + dz * dz) + 1e-9)
			dx, dy, dz = dx * l, dy * l, dz * l
			local X, Y, Z = x + dx * step, y + dy * step, z + dz * step

			if not is_coils then
				local clear = min(0.0012, along * 0.5) + (
						is_long and
						off * 0.35 * (
							1 - exp(-along / 0.05)
						)
						or
						0
					)
				local height, ox, oy, oz = field:Get(X, Y, Z)

				if height < clear then
					local by = clear - height
					X, Y, Z = X + ox * by, Y + oy * by, Z + oz * by
					dx, dy, dz = X - x, Y - y, Z - z
					l = 1 / (sqrt(dx * dx + dy * dy + dz * dz) + 1e-9)
					dx, dy, dz = dx * l, dy * l, dz * l
				end
			end

			path[step_i * 3], path[step_i * 3 + 1], path[step_i * 3 + 2] = X, Y, Z

			if Y < ends and along > 0.015 then
				last = y < ends and 1 or (y - ends) / (y - Y + 1e-9)
				used = step_i

				break
			end

			x, y, z = X, Y, Z
		end

		local total = used - 1 + last
		lengths[i] = total * step
		lies[i] = 1 - (
				snug > 0 and
				0.7 * smooth(52, 92, down)
				or
				0.6 * fade * smooth(78, 112, down)
			)

		for point = 0, K - 1 do
			local u = total * point / (K - 1)
			local a = min(used - 1, floor(u))
			local w, o = u - a, (i * K + point) * 3

			for e = 0, 2 do
				places[o + e] = path[a * 3 + e] + (path[a * 3 + 3 + e] - path[a * 3 + e]) * w
			end
		end
	end

	for i = 0, count - 1 do
		if i % 32 == 0 then pause() end

		grow(i)
	end

	-- hairs come together to their tuft, and before that tufts to their lock. Those that fall to different sides of the neck do not
	local function gather(from, to, of, amount, get_share)
		local far = style.lock[1] * 2 + 0.02

		for i = from, to - 1 do
			local j = of[i]

			if i % 512 == 0 then pause() end

			if j >= 0 and widths[j] > 0 then
				local share, near = amount * (get_share and get_share(i) or 1), 1
				local is_same = side[i] == side[j] and front[i] == front[j]

				for k = 1, K - 1 do
					local o, q = (i * K + k) * 3, (j * K + k) * 3
					local t = k / (K - 1)
					local w = share * (t < 0.12 and t * 2.5 or 0.3 + 0.7 * ((t - 0.12) / 0.88) ^ 0.8)

					if not is_same then
						local d = sqrt(
							(
									places[o] - places[q]
								) ^ 2 + (
									places[o + 1] - places[q + 1]
								) ^ 2 + (
									places[o + 2] - places[q + 2]
								) ^ 2
						)
						near = min(near, smooth(far * 1.8, far, d))
						w = w * near
					end

					for e = 0, 2 do
						places[o + e] = places[o + e] + (places[q + e] - places[o + e]) * w
					end
				end
			end
		end
	end

	gather(locks, tufts, lock_of, style.lock[2])

	gather(
		tufts,
		count,
		tuft_of,
		style.tuft[2],
		function(i)
			local loose = strays[i] == 2 and
				0.05 or
				strays[i] == 1 and
				(
					is_long and
					0.55 or
					0.25
				)
				or
				1 - 0.35 * hash(i * 11 + 5)
			return loose * lies[i]
		end
	)

	-- winds the hairs around those lines
	local radius, together, is_wave = style.radius, style.together, style.is_wave
	local around = sqrt(max(0, 1 - style.along * style.along)) / radius
	local is_wavy = is_wave or style.along > 0.8
	local squash = style.flat or is_wavy and 0.45 or 1
	local is_tight = around > 150
	local curled = Floats(K * 3)
	local top_y = org_y + 1.7

	for i = 0, count - 1 do
		if i % 64 == 0 then pause() end

		local tuft = tuft_id[i]
		local j = is_wave and lock_id[i] or tuft
		local even = is_wave and
			noise(roots[j * 3] * 19, roots[j * 3 + 1] * 19, roots[j * 3 + 2] * 19) or
			0
		local phase = is_wave and
			0.5 + 0.55 * even + (
				hash(j * 5 + 2) - 0.5
			) * 0.42 + (
				hash(tuft * 5 + 2) - 0.5
			) * 0.09 or
			hash(j * 5 + 2)
		local h1, h2, h3 = hash(i * 7 + 3),
		is_wave and 0.5 + 0.5 * even or hash(j * 13 + 1),
		hash(i * 17 + 9)
		local length, stray = lengths[i], strays[i]
		local speed = around * (
				is_wave and
				0.97 + 0.06 * h2 or
				0.84 + 0.32 * h2
			) * (
				1 + (
					h3 - 0.5
				) * 0.5 * (
					1 - together
				)
			)
		local r = min(
			length * 0.15,
			radius * (
					0.72 + 0.56 * hash(j * 3 + 7)
				) * (
					1 + (
						h1 - 0.5
					) * 0.7 * (
						1 - together * 0.6
					)
				) * (
					stray == 1 and
					1.7 or
					1
				)
		)
		local start = 2 * pi * (phase + (h1 - 0.5) * (1 - together))
		local way = (is_wave or hash(j * 19 + 4) > 0.5) and 1 or -1
		local step = mix(length, lengths[tuft], together * together) / (K - 1)
		local longer = around > 1 and 1 / sqrt(max(0.02, 1 - min(0.94, around * radius) ^ 2)) or 1
		local grows, wobble = 1.3 / max(around, 1), is_tight and 2.6 or 0.25
		-- long hairs have a point every two centimeters, what is finer than that would be kinks
		local often = is_long and 13 or is_wavy and 24 or 55
		local often_tuft = is_long and 11 or 19
		local amp = style.frizz * (is_long and 0.013 or 0.0095)
		local own_amp = amp * (
				stray == 1 and
				2.6 or
				stray == 2 and
				1.2 or
				(
					0.5 + h3
				) * (
					is_wavy and
					0.45 or
					1
				)
			)
		local c0, s0 = cos(start), sin(start)
		local seed_tuft, seed_own = tuft * 5.3 % 997, i * 3.7 % 991
		local ax, ay, az = 0, 0, 0

		for k = 0, K - 1 do
			local o = (i * K + k) * 3
			local a, b = (i * K + max(0, k - 1)) * 3, (i * K + min(K - 1, k + 1)) * 3
			local tx, ty, tz = places[b] - places[a], places[b + 1] - places[a + 1], places[b + 2] - places[a + 2]
			local l = 1 / (sqrt(tx * tx + ty * ty + tz * tz) + 1e-12)
			tx, ty, tz = tx * l, ty * l, tz * l

			if k == 0 then
				local nx, ny, nz = ups[i * 3], ups[i * 3 + 1], ups[i * 3 + 2]
				ax, ay, az = ty * nz - tz * ny, tz * nx - tx * nz, tx * ny - ty * nx

				if ax * ax + ay * ay + az * az < 0.04 then ax, ay, az = ty, -tx, 0.01 end
			end

			local d = ax * tx + ay * ty + az * tz
			ax, ay, az = ax - d * tx, ay - d * ty, az - d * tz
			l = 1 / (sqrt(ax * ax + ay * ay + az * az) + 1e-12)
			ax, ay, az = ax * l, ay * l, az * l
			local bx, by, bz = ty * az - tz * ay, tz * ax - tx * az, tx * ay - ty * ax
			local along = k * step * longer
			local wander = noise(along * around * 0.4 + phase * 90, 4.1, h2 * 60 + (1 - together) * h1)
			local size = r * (
					is_wave and
					(
						0.25 + 0.75 * smooth(0.03, 0.2, along)
					) * (
						0.55 + 0.9 * hash(j * 3 + 7)
					)
					or
					smooth(0, grows * 2, along)
				)
			size = size * (is_tight and max(0.15, 0.85 + 1.3 * wander) or 1 + 0.55 * wander)
			local angle = (
					speed * (
						is_wave and
						0.25 * along + 0.85 * (
							top_y - places[o + 1]
						)
						or
						along
					) + wobble * wander
				) * way + start
			local u, v = size * (cos(angle) - c0), size * (sin(angle) - s0) * squash
			local grown = 1 - exp(-along / 0.035)
			u = u + own_amp * grown * noise(along * often + seed_own, 1.3, seed_own * 0.7)
			v = v + own_amp * grown * noise(along * often + seed_own, 7.7, seed_own * 0.7)

			if is_wavy then
				u = u + amp * 1.1 * grown * noise(along * often_tuft + seed_tuft, 1.3, seed_tuft * 0.7)
				v = v + amp * 1.1 * grown * noise(along * often_tuft + seed_tuft, 7.7, seed_tuft * 0.7)
			end

			curled[k * 3] = places[o] + ax * u + bx * v
			curled[k * 3 + 1] = places[o + 1] + ay * u + by * v
			curled[k * 3 + 2] = places[o + 2] + az * u + bz * v
		end

		for k = 1, K - 1 do
			local x, y, z = curled[k * 3], curled[k * 3 + 1], curled[k * 3 + 2]
			local height, nx, ny, nz = field:Get(x, y, z)
			local clear = min(is_long and 0.0009 or 0.0005, k * 0.0004)

			if height < clear then
				local by = clear - height
				x, y, z = x + nx * by, y + ny * by, z + nz * by
			end

			local o = (i * K + k) * 3
			places[o], places[o + 1], places[o + 2] = x, y, z
		end
	end

	local tones = Floats(count)

	for i = 0, count - 1 do
		tones[i] = clamp01(
			0.5 + (
					hash(lock_id[i] * 31 + 7) - 0.5
				) * 0.3 + (
					hash(tuft_id[i] * 37 + 3) - 0.5
				) * 0.3 + (
					hash(i * 29 + 11) - 0.5
				) * 0.4
		)
	end

	return {
		count = count,
		points = K,
		places = places,
		ups = ups,
		widths = widths,
		lengths = lengths,
		tones = tones,
		lock_id = lock_id,
		locks = locks,
		tufts = tufts,
		tuft_id = tuft_id,
		body = is_long and get_body(field, chin, scale, org_x, org_z) or nil,
		middle = {org_x, org_y + 1.62 * scale, org_z + 0.02},
		get_height = function(x, y, z)
			return (field:Get(x, y, z))
		end,
	}
end

return scalp_groom
