local ffi = require("ffi")
local body_shape = import("lua/body/shape.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local min, max, sqrt, exp, abs = math.min, math.max, math.sqrt, math.exp, math.abs
-- the sliders of a face that are no shape to add, but change what all others came to: how large the head and the eyeballs are, how thick the
-- lids are, how large the nostrils are, and how smooth it is. It works on plain lists of points, so that live_face_job.lua does the same
local head_reshape = {}
-- how much larger and smaller each gets, in shares
local HEAD, BALL_MORE, BALL_LESS = 0.16, 0.3, 0.16
-- how much of what an eyeball grows it goes back, or it would come out of the face, in shares of that
local BALL_BACK = 0.75
-- in radii of the ball: as far as it reaches with all of it, and where it ends
local BALL_NEAR, BALL_FAR = 1.15, 2.05
-- how much further off the eye the edges of the lids are, in shares, the least that they are, how much of it counts, as they are far off it
-- at the inner corner, and how far around them the skin comes along, in meters
local LID_MORE, LID_LESS, LID_LEAST, LID_MOST, LID_REACH = 1.3, 0.8, 0.0003, 0.0017, 0.008
-- the nostrils on the texture of the head, as the forms of head_forms.lua: how far off the middle, how far down, how wide and how high
local NOSTRIL = {17, 486.5, 9, 7}
local NOSTRIL_MORE, NOSTRIL_LESS = 0.4, 0.5
-- what stays as it is when a face gets smooth, in the same way: the eyes, the mouth and the nostrils
local KEPT = {{70, 405, 40, 26}, {0, 552, 64, 26}, {17, 488, 20, 14}}
-- where the face ends: off the middle, up and down, and how wide the edge of that is
local FACE_SIDE, FACE_TOP, FACE_BOTTOM, FACE_EDGE = 165, 200, 660, 30
-- it is made smooth and then the other way a little further, which keeps how large it is
local SMOOTH_ROUNDS, SMOOTH_IN, SMOOTH_OUT = 10, 0.5, -0.52
local KEYS = {
	"head_size",
	"head_smooth",
	"eyes_ball_size",
	"eyes_lid_thickness",
	"nose_nostrils_size",
}

local function smoothstep(from, to, x)
	local t = min(max((x - from) / (to - from), 0), 1)
	return t * t * (3 - 2 * t)
end

-- from -1 to 1 to a share that is added
local function get_share(value, more, less)
	return value > 0 and value * more or value * less
end

function head_reshape.IsNeeded(build)
	for _, key in ipairs(KEYS) do
		if face_shapes.Get(build, key) ~= 0 then return true end
	end

	return false
end

-- what is the same for all faces, by the source
local plans = setmetatable({}, {__mode = "k"})

local function get_kept(place)
	local share = 1

	for _, kept in ipairs(KEPT) do
		local x, y = (place[1] - kept[1]) / kept[3], (place[2] - kept[2]) / kept[4]
		share = share * smoothstep(0.75, 1.35, sqrt(x * x + y * y))
	end

	return share * (
			1 - smoothstep(FACE_SIDE - FACE_EDGE, FACE_SIDE, place[1])
		) * smoothstep(FACE_TOP, FACE_TOP + FACE_EDGE, place[2]) * (
			1 - smoothstep(FACE_BOTTOM - FACE_EDGE, FACE_BOTTOM, place[2])
		)
end

-- skins are those of any build, and head_bone the index of its head. places are makehuman.GetFacePlaces
function head_reshape.GetPlan(source, skins, head_bone, places)
	if plans[source] then return plans[source] end

	local counts = source.header.faces
	local plan = {
		heads = {},
		balls = {},
		smooth = {},
		nostrils = {},
		first_mouth = source.face.header.body_vertices,
	}

	for i = 0, plan.first_mouth - 1 do
		local weight = 0

		for _, entry in ipairs(skins[i]) do
			if entry[1] == head_bone then weight = weight + entry[2] end
		end

		if weight > 0.001 then table.insert(plan.heads, {i, weight}) end
	end

	-- the balls of makehuman are after the faces of the body
	for index, group in ipairs{"helper-l-eye", "helper-r-eye"} do
		local corner = 0

		for _, name in ipairs{"body", "helper-l-eye", "helper-r-eye"} do
			if name == group then break end

			corner = corner + counts[name] * 4
		end

		local first, last = math.huge, 0

		for k = corner, corner + counts[group] * 4 - 1 do
			first, last = min(first, source.faces[k]), max(last, source.faces[k])
		end

		plan.balls[index] = {
			first = first,
			last = last,
			edge = source.face.header.lids[index == 1 and "left" or "right"].edge.points,
		}
	end

	local near = {}

	for corner = 0, counts.body * 4 - 1, 4 do
		for k = 0, 3 do
			local a, b = source.faces[corner + k], source.faces[corner + (k + 1) % 4]
			near[a], near[b] = near[a] or {}, near[b] or {}
			near[a][b], near[b][a] = true, true
		end
	end

	for i = 0, plan.first_mouth - 1 do
		local place = places[i]

		if place then
			local share = get_kept(place)

			if share > 0.001 and near[i] then
				local list = {}

				for other in pairs(near[i]) do
					list[#list + 1] = other
				end

				-- in the same order each time
				table.sort(list)
				table.insert(plan.smooth, {i, share, list})
			end

			local x, y = (place[1] - NOSTRIL[1]) / NOSTRIL[3], (place[2] - NOSTRIL[2]) / NOSTRIL[4]
			local d = x * x + y * y

			if d < 6 then table.insert(plan.nostrils, {i, exp(-d)}) end
		end
	end

	plans[source] = plan
	return plan
end

-- the middle of a ball and how large it is, as face.AddTo has it
local function get_ball(points, ball)
	local low, high = {math.huge, math.huge, math.huge}, {-math.huge, -math.huge, -math.huge}

	for i = ball.first, ball.last do
		for axis = 1, 3 do
			local value = points[i * 3 + axis - 1]
			low[axis], high[axis] = min(low[axis], value), max(high[axis], value)
		end
	end

	local x, y, z = (low[1] + high[1]) / 2, (low[2] + high[2]) / 2, (low[3] + high[3]) / 2
	local reach = 0

	for i = ball.first, ball.last do
		local dx, dy, dz = points[i * 3] - x, points[i * 3 + 1] - y, points[i * 3 + 2] - z
		reach = max(reach, sqrt(dx * dx + dy * dy + dz * dz))
	end

	return x, y, z, (high[3] - low[3]) / 2, reach
end

local function smooth(plan, points, amount)
	local new = ffi.new("double[?]", #plan.smooth * 3)

	for round = 1, SMOOTH_ROUNDS * 2 do
		local by = (round % 2 == 1 and SMOOTH_IN or SMOOTH_OUT) * amount

		for k, entry in ipairs(plan.smooth) do
			local at, list = entry[1] * 3, entry[3]
			local x, y, z = 0, 0, 0

			for n = 1, #list do
				local other = list[n] * 3
				x, y, z = x + points[other], y + points[other + 1], z + points[other + 2]
			end

			local share, count = by * entry[2], #list
			new[k * 3 - 3] = points[at] + (x / count - points[at]) * share
			new[k * 3 - 2] = points[at + 1] + (y / count - points[at + 1]) * share
			new[k * 3 - 1] = points[at + 2] + (z / count - points[at + 2]) * share
		end

		for k, entry in ipairs(plan.smooth) do
			local at = entry[1] * 3
			points[at], points[at + 1], points[at + 2] = new[k * 3 - 3], new[k * 3 - 2], new[k * 3 - 1]
		end
	end
end

local function resize_nostrils(plan, points, share)
	for side = -1, 1, 2 do
		local x, y, z, sum = 0, 0, 0, 0

		for _, entry in ipairs(plan.nostrils) do
			local at = entry[1] * 3

			if points[at + 2] * side > 0 then
				local weight = entry[2] ^ 3
				x, y, z = x + points[at] * weight, y + points[at + 1] * weight, z + points[at + 2] * weight
				sum = sum + weight
			end
		end

		x, y, z = x / sum, y / sum, z / sum

		for _, entry in ipairs(plan.nostrils) do
			local at = entry[1] * 3

			if points[at + 2] * side > 0 then
				local by = share * entry[2]
				-- the hole is seen from below: across and forward
				points[at] = points[at] + (points[at] - x) * by
				points[at + 1] = points[at + 1] + (points[at + 1] - y) * by * 0.4
				points[at + 2] = points[at + 2] + (points[at + 2] - z) * by
			end
		end
	end
end

local function resize_ball(plan, points, growth, ball, share)
	local x, y, z, radius = get_ball(points, ball)
	local back = share * radius * BALL_BACK
	local near, far = radius * BALL_NEAR, radius * BALL_FAR

	local function move(i, weight)
		local at, by = i * 3, share * weight
		points[at] = points[at] + (points[at] - x) * by - back * weight
		points[at + 1] = points[at + 1] + (points[at + 1] - y) * by
		points[at + 2] = points[at + 2] + (points[at + 2] - z) * by

		if growth then growth[i] = growth[i] * (1 + by) end
	end

	for _, entry in ipairs(plan.heads) do
		local i = entry[1]
		local at = i * 3

		-- the balls themselves go as a whole
		if i < ball.first or i > ball.last then
			local dx, dy, dz = points[at] - x, points[at + 1] - y, points[at + 2] - z
			local distance = sqrt(dx * dx + dy * dy + dz * dz)

			if distance < far and points[at + 2] * z > 0 then
				move(i, 1 - smoothstep(near, far, distance))
			end
		end
	end

	for i = ball.first, ball.last do
		move(i, 1)
	end
end

local function resize_lids(plan, points, ball, share)
	local x, y, z, _, reach = get_ball(points, ball)
	local edge = {}

	for k, i in ipairs(ball.edge) do
		local at = i * 3
		local px, py, pz = points[at], points[at + 1], points[at + 2]
		local distance = sqrt((px - x) ^ 2 + (py - y) ^ 2 + (pz - z) ^ 2)
		local off = distance - reach
		local way = off > LID_LEAST and max(share * min(off, LID_MOST), LID_LEAST - off) or 0
		edge[k] = {px, py, pz, way}
	end

	for _, entry in ipairs(plan.heads) do
		local at = entry[1] * 3
		local px, py, pz = points[at], points[at + 1], points[at + 2]
		local dx, dy, dz = px - x, py - y, pz - z
		local distance = sqrt(dx * dx + dy * dy + dz * dz)

		-- what is behind the edge lies on the eye already
		if distance > reach + LID_LEAST and distance < reach * 2 and dx > 0 then
			local nearest, sum, way = math.huge, 0, 0

			for _, other in ipairs(edge) do
				local d = (px - other[1]) ^ 2 + (py - other[2]) ^ 2 + (pz - other[3]) ^ 2
				local weight = 1 / (d + 1e-8) ^ 2
				nearest, sum, way = min(nearest, d), sum + weight, way + other[4] * weight
			end

			nearest = sqrt(nearest)

			if nearest < LID_REACH then
				way = way / sum * (1 - smoothstep(0, LID_REACH, nearest))
				way = max(way, reach + LID_LEAST - distance)
				local by = way / distance
				points[at], points[at + 1], points[at + 2] = px + dx * by, py + dy * by, pz + dz * by
			end
		end
	end
end

local function resize_head(plan, points, growth, build, share, total)
	local joint = body_shape.Get(build.body).Joints.head

	local function move(i, weight)
		local at, by = i * 3, share * weight
		points[at] = points[at] + (points[at] - joint[1]) * by
		points[at + 1] = points[at + 1] + (points[at + 1] - joint[2]) * by
		points[at + 2] = points[at + 2] + (points[at + 2] - joint[3]) * by

		if growth then growth[i] = growth[i] * (1 + by) end
	end

	for _, entry in ipairs(plan.heads) do
		move(entry[1], entry[2])
	end

	for i = plan.first_mouth, total - 1 do
		move(i, 1)
	end
end

-- points has x, y and z of each vertex of the body and then of the mouth, total of them, in meters. growth is how much larger what is around
-- each of them became, for how far expressions go there, and can be missing
function head_reshape.Apply(plan, points, total, build, growth)
	local function get(key)
		return face_shapes.Get(build, key)
	end

	if get("head_smooth") > 0 then smooth(plan, points, get("head_smooth")) end

	if get("nose_nostrils_size") ~= 0 then
		resize_nostrils(plan, points, get_share(get("nose_nostrils_size"), NOSTRIL_MORE, NOSTRIL_LESS))
	end

	for _, ball in ipairs(plan.balls) do
		if get("eyes_lid_thickness") ~= 0 then
			resize_lids(plan, points, ball, get_share(get("eyes_lid_thickness"), LID_MORE, LID_LESS))
		end

		if get("eyes_ball_size") ~= 0 then
			resize_ball(
				plan,
				points,
				growth,
				ball,
				get_share(get("eyes_ball_size"), BALL_MORE, BALL_LESS)
			)
		end
	end

	if get("head_size") ~= 0 then
		resize_head(plan, points, growth, build, get("head_size") * HEAD, total)
	end
end

return head_reshape
