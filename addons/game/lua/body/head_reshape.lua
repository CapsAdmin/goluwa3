local ffi = require("ffi")
local body_shape = import("lua/body/shape.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local head_forms = import("lua/body/head_forms.lua")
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
-- how far an eyeball goes away from the nose behind its lids, or towards it, where it soon no longer fills the outer corner, in meters
local BALL_APART, BALL_TOGETHER = 0.004, 0.0012
-- how far the slider turns an eye with its lids, in radians, and how far from the middle of the ball the skin does all of it and nothing any more, in
-- meters. That is at the bridge of the nose, and this many times closer above it, or the brow would go along
local EYE_TURN, TURN_FULL, TURN_REACH, TURN_ABOVE = math.rad(16), 0.016, 0.032, 1.5
-- the outline of the eyes. The outer corner gets long and narrow: how far out and up it goes, in meters, from where on between the corners,
-- and how much closer the lids are next to it, in shares
local TAPER_OUT, TAPER_UP, TAPER_FROM, TAPER_NARROW = 0.003, 0.0018, 0.5, 0.6
-- the few points of a lid around that corner stand above each other, which makes it blunt. To be sharp they go onto two lines that meet: how many
-- of them on each side, how round those lines still are, in shares of their length, and how much further out and up they meet, in meters
local SHARP_COUNT, SHARP_ROUND, SHARP_OUT, SHARP_UP = 5, 0.04, 0.0014, -0.0004
-- how full the curve of a lid is towards the corners, as a power of how high it is there, and how far around the outline the skin comes
-- along, in meters
local ROUND, OUTLINE_REACH = 2.8, 0.011
-- how far down the outer half of the lower lid is pulled, and how far up, in meters, how much rounder it then is next to a sharp corner, as
-- SHARP_ROUND. The opening goes along with the lashes, or what is between them would turn to the front and look thick
local PULL_DOWN, PULL_UP, PULL_ROUND = 0.0014, 0.002, 0.25
-- a lid with such a corner would hang between it and the middle. It curves at least this much everywhere, in shares of an even arch as high as it
local ARCH, ARCH_ROUNDS = 0.8, 150
-- how much wider the strip between the lashes and the eye gets, in meters: all of it at the outer corner, and less and less along the
-- outer half of the lower lid. It gets narrower by a share of what it is
-- And how far it comes off the eye there, or it would only go further around it
local RIM_MORE, RIM_LESS, RIM_OFF = 0.0028, 0.6, 0.0028
-- the same strip along the upper lid, which is how thick that looks: how much wider, in meters, and how much narrower, in shares
local UPPER_MORE, UPPER_LESS = 0.0014, 0.85
-- and along the lower one
local LOWER_MORE, LOWER_LESS = 0.0014, 0.75
-- how much of the upper lid is seen, from the lashes to the fold: how much more and less, in shares of that. The skin above the fold goes
-- along, up to this many times as far off the lashes as the fold, which is at least so many pixels. It ends past the outer corner, in widths
-- of the eye from the inner one
local SEEN_MORE, SEEN_LESS, SEEN_REACH, SEEN_LEAST, SEEN_OUTER = 0.6, 0.65, 2.2, 6, 1.6
-- the nostrils on the texture of the head, as the forms of head_forms.lua: how far off the middle, how far down, how wide and how high
local NOSTRIL = {17, 486.5, 9, 7}
local NOSTRIL_MORE, NOSTRIL_LESS = 0.4, 0.5
-- what stays as it is when a face gets smooth, in the same way: the eyes, the mouth and the nostrils
local KEPT = {{70, 405, 40, 26}, {0, 552, 64, 26}, {17, 488, 20, 14}}
-- where the face ends: off the middle, up and down, and how wide the edge of that is
local FACE_SIDE, FACE_TOP, FACE_BOTTOM, FACE_EDGE = 165, 200, 660, 30
-- it is made smooth and then the other way a little further, which keeps how large it is
local SMOOTH_ROUNDS, SMOOTH_IN, SMOOTH_OUT = 10, 0.5, -0.52
-- the shapes of the fold of the lids pull one row of points so far in that the skin goes through itself. None of the rows around an eye, this many
-- from its edge, gets further off the middle of those next to it than it is without any shape and this much more, in shares of how far they are
-- from each other. All of that is there as soon as those shapes are at FOLD_ALL
local FOLD_ROWS, FOLD_ROOM, FOLD_ROUNDS, FOLD_ALL = 6, 0.04, 40, 0.3
-- the sliders that move a part of the head as a whole. at says how far each vertex goes with all of it, in meters, forward, up and away from
-- the middle, by where it is on the head without any shape, from between the eyes in meters: forward, up and how far off the middle. place is
-- that on the texture of the head, as those of head_forms.lua
local MOVES
-- how far off the middle the corners of the mouth are, there
local LIPS_SIDE = 36
local EYES_APART = 0.064
-- how much narrower the lowest of what is in the mouth gets with chin_jaw_taper, in shares
local MOUTH_NARROW = 0.38
local KEYS = {
	"eyes_fold",
	"eyes_fold_height",
	"eyes_fold_angle",
	"head_size",
	"head_smooth",
	"eyes_ball_size",
	"eyes_ball_apart",
	"eyes_turn",
	"eyes_lid_thickness",
	"eyes_corner_taper",
	"eyes_corner_sharp",
	"eyes_upper_round",
	"eyes_lower_round",
	"eyes_rim_width",
	"eyes_upper_rim",
	"eyes_lower_rim",
	"eyes_lower_outer",
	"eyes_lid_height",
	"nose_nostrils_size",
}

local function smoothstep(from, to, x)
	local t = min(max((x - from) / (to - from), 0), 1)
	return t * t * (3 - 2 * t)
end

-- 1 at the middle of a bump, which can be longer below it (or in front) than above it
local function bump(x, before, after)
	return exp(-(x / (x < 0 and before or after)) ^ 2)
end

-- how much of the root of the nose a place has, without the corners of the eyes
local function get_root(place)
	return bump(place[2] - 384, 34, 24) * (
			1 - smoothstep(26, 44, place[1]) * smoothstep(384, 398, place[2])
		)
end

MOVES = {
	{
		key = "nose_root_forward",
		at = function(x, y, z, place)
			if not place or place[1] > 90 then return end

			return 0.008 * get_root(place) * bump(place[1], 1, 27)
		end,
	},
	{
		key = "nose_root_width",
		at = function(x, y, z, place)
			if not place or place[1] > 90 then return end

			return 0.005 * get_root(place) * bump(place[1] - 24, 11, 12)
		end,
	},
	{
		key = "head_top_width",
		at = function(x, y, z)
			-- the same on all of the side, and nothing in the middle. It starts above the lids, and lower at the temples
			local from = -0.005 + 0.017 * smoothstep(-0.05, -0.028, x)
			return 0, 0, 0.012 * smoothstep(from, 0.07, y) * z / sqrt(z * z + 0.0009)
		end,
	},
	{
		key = "chin_jaw_taper",
		at = function(x, y, z)
			-- not the chin itself, which would get an edge in the middle. The inside of the mouth goes along
			return 0,
			0,
			-0.013 * smoothstep(-0.045, -0.09, y) * smoothstep(-0.15, -0.12, y) * smoothstep(-0.095, -0.06, x) * smoothstep(0.006, 0.042, z)
		end,
	},
	{
		-- the line where the lips meet goes up in the middle or down, between edges and corners that stay where they are
		key = "mouth_line",
		at = function(x, y, z, place)
			if not place or place[1] > LIPS_SIDE then return end

			return 0,
			0.0035 * smoothstep(515, 531, place[2]) * (
					1 - smoothstep(567, 583, place[2])
				) * (
					1 - smoothstep(12, LIPS_SIDE, place[1])
				)
		end,
	},
	{
		-- the upper lip stands out at its edge and goes back to where it meets the lower one. The other way would open the mouth
		key = "mouth_upper_slant",
		at = function(x, y, z, place)
			if not place or place[1] > LIPS_SIDE + 12 or place[2] > 551 then return end

			return (
					0.003 * bump(place[2] - 517, 13, 9) - 0.003 * smoothstep(524, 535, place[2])
				) * (
					1 - smoothstep(20, LIPS_SIDE + 12, place[1])
				)
		end,
	},
	{
		-- the edge of the upper lip turns up and to the front, or down, around what is behind it. Where it meets the lower one stays
		key = "mouth_upper_turn",
		at = function(x, y, z, place)
			if not place or place[1] > LIPS_SIDE then return end

			local share = 0.3 * smoothstep(503, 519, place[2]) * (
					1 - smoothstep(525, 537, place[2])
				) * (
					1 - smoothstep(12, LIPS_SIDE, place[1])
				)
			return share * (-0.054 - y), share * (x - 0.029)
		end,
	},
	{
		-- the tip of the nose turns up or down, around the middle of the nose between the nostrils and without them
		key = "nose_tip_turn",
		at = function(x, y, z, place)
			if not place or place[2] > 500 or place[1] > 34 then return end

			local share = 0.28 * smoothstep(0.037, 0.051, x) * smoothstep(-0.008, -0.024, y)
			return share * (-0.027 - y), share * (x - 0.036)
		end,
	},
	{
		-- between the chin and the side of the jaw
		key = "chin_sides",
		at = function(x, y, z, place)
			if not place then return end

			return 0.006 * bump(y + 0.088, 0.016, 0.015) * bump(z - 0.034, 0.01, 0.014)
		end,
	},
	{
		-- how flat the chin is below, where it hangs down behind its front
		key = "chin_flat",
		at = function(x, y, z)
			return 0,
			0.004 * bump(x + 0.0055, 0.0065, 0.009) * bump(z, 1, 0.022) * smoothstep(-0.08, -0.098, y) * smoothstep(-0.125, -0.112, y)
		end,
	},
	{
		-- how sharply the jaw is set off from the neck: the skin below it goes up on both sides of the middle, right before the neck
		key = "chin_jaw_edge",
		at = function(x, y, z)
			return 0,
			0.01 * bump(x + 0.044, 0.014, 0.014) * bump(z - 0.021, 0.013, 0.015) * bump(y + 0.108, 0.022, 0.016)
		end,
	},
	{
		-- how wide the neck is at its top, behind the jaw and below the ears
		key = "head_neck_top",
		at = function(x, y, z)
			return 0,
			0,
			0.008 * smoothstep(-0.05, -0.095, x) * bump(y + 0.066, 0.042, 0.026) * bump(x + 0.105, 0.035, 0.04) * smoothstep(0.02, 0.045, z)
		end,
	},
	{
		-- how broad the front of the neck is, from a round one to a flat one
		key = "head_neck_front",
		at = function(x, y, z)
			return 0,
			0,
			0.016 * smoothstep(-0.104, -0.122, y) * smoothstep(-0.195, -0.15, y) * bump(x + 0.068, 0.024, 0.015) * smoothstep(0.004, 0.024, z)
		end,
	},
	{
		key = "head_nape",
		at = function(x, y, z)
			return -0.016 * smoothstep(-0.1, -0.135, x) * bump(y + 0.045, 0.04, 0.035) * bump(z, 1, 0.045)
		end,
	},
}

for _, move in ipairs(MOVES) do
	table.insert(KEYS, move.key)
end

-- from -1 to 1 to a share that is added
local function get_share(value, more, less)
	return value > 0 and value * more or value * less
end

-- how far the slider moves the eyeballs apart, in meters
function head_reshape.GetBallShift(build)
	return get_share(face_shapes.Get(build, "eyes_ball_apart"), BALL_APART, BALL_TOGETHER)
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
		lids = {},
		moves = {},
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
			inner = source.face.header.lids[index == 1 and "left" or "right"].inner.points,
			upper = source.face.header.lids[index == 1 and "left" or "right"].edge.upper,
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

	-- the skin around the eyes, without what is between the edge and the ball
	local base, count = source.positions.female, source.point_count
	local is_known, rows = {}, {}

	for _, ball in ipairs(plan.balls) do
		for _, i in ipairs(ball.inner) do
			is_known[i] = true
		end

		for _, i in ipairs(ball.edge) do
			is_known[i] = true
			rows[#rows + 1] = i
		end
	end

	for _ = 1, FOLD_ROWS do
		local new = {}

		for _, i in ipairs(rows) do
			for other in pairs(near[i]) do
				if not is_known[other] then
					is_known[other] = true
					new[#new + 1] = other
				end
			end
		end

		-- in the same order each time
		table.sort(new)
		rows = new

		for _, i in ipairs(new) do
			local list = {}

			for other in pairs(near[i]) do
				list[#list + 1] = other
			end

			table.sort(list)
			local x, y, z, length = 0, 0, 0, 0

			for _, other in ipairs(list) do
				local dx, dy, dz = base[other] - base[i],
				base[count + other] - base[count + i],
				base[count * 2 + other] - base[count * 2 + i]
				x, y, z = x + dx, y + dy, z + dz
				length = length + sqrt(dx * dx + dy * dy + dz * dz)
			end

			table.insert(plan.lids, {i, sqrt(x * x + y * y + z * z) / length + FOLD_ROOM, list})
		end
	end

	-- what is above the lashes of each eye: between which two points of the edge, how much of what the fold moves it does, and how much of that
	-- is not only up and down
	for _, ball in ipairs(plan.balls) do
		local inner, outer = places[ball.edge[1]], places[ball.edge[ball.upper + 1]]
		local first, last = 1, ball.upper + 1

		if inner[1] > outer[1] then
			inner, outer, first, last = outer, inner, last, first
		end

		local direction = last > first and 1 or -1
		ball.above = {}

		for i = 0, plan.first_mouth - 1 do
			local place = places[i]

			if
				place and
				near[i] and
				base[i] * base[ball.first] > 0 and
				place[2] > 330 and
				place[2] < 425
			then
				local along = (place[1] - inner[1]) / (outer[1] - inner[1])

				if along > 0 and along < SEEN_OUTER then
					local a, b, share = ball.edge[last], ball.edge[last], 0

					for k = first, last - direction, direction do
						local from, to = places[ball.edge[k]], places[ball.edge[k + direction]]

						if place[1] >= from[1] and place[1] < to[1] then
							a, b = ball.edge[k], ball.edge[k + direction]
							share = (place[1] - from[1]) / (to[1] - from[1])

							break
						end
					end

					local edge = places[a][2] + (places[b][2] - places[a][2]) * share
					local room = max(edge - (head_forms.GetFoldLine(place[1])), SEEN_LEAST)
					local t = (edge - place[2]) / room

					if t > 0.01 and t < SEEN_REACH then
						local weight = smoothstep(0, 0.3, along) * (1 - smoothstep(0.75, SEEN_OUTER, along))
						weight = weight * (1 - smoothstep(1, SEEN_REACH, t)) / max(t, 1)
						table.insert(ball.above, {i, a, b, share, weight, 1 - smoothstep(0.7, 1, along)})
					end
				end
			end
		end
	end

	-- from between the eyes, by how far those are from each other
	local middle_x, middle_y, apart = 0, 0, 0

	for _, ball in ipairs(plan.balls) do
		local side, up, forward, n = 0, 0, 0, ball.last - ball.first + 1

		for i = ball.first, ball.last do
			side, up, forward = side + base[i] / n, up + base[count + i] / n, forward + base[count * 2 + i] / n
		end

		middle_x, middle_y, apart = middle_x + forward / 2, middle_y + up / 2, apart + abs(side)
	end

	local unit = EYES_APART / apart

	for k, move in ipairs(MOVES) do
		local list = {}

		for i = 0, plan.first_mouth - 1 do
			local x, y, z = (base[count * 2 + i] - middle_x) * unit,
			(base[count + i] - middle_y) * unit,
			base[i] * unit

			if y > -0.2 and abs(z) < 0.12 then
				local forward, up, out = move.at(x, y, abs(z), places[i])
				forward, up, out = forward or 0, up or 0, out or 0

				if abs(forward) + abs(up) + abs(out) > 0.00002 then
					-- the left of the file is on the other side
					table.insert(list, {i, forward, up, z > 0 and -out or out})
				end
			end
		end

		plan.moves[k] = {move.key, list}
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

local function straighten_lids(plan, points, amount)
	local before = {}

	for k, entry in ipairs(plan.lids) do
		local at = entry[1] * 3
		before[k] = {points[at], points[at + 1], points[at + 2]}
	end

	for _ = 1, FOLD_ROUNDS do
		for _, entry in ipairs(plan.lids) do
			local at, list = entry[1] * 3, entry[3]
			local px, py, pz = points[at], points[at + 1], points[at + 2]
			local x, y, z, length = 0, 0, 0, 0

			for n = 1, #list do
				local other = list[n] * 3
				local dx, dy, dz = points[other] - px, points[other + 1] - py, points[other + 2] - pz
				x, y, z = x + dx, y + dy, z + dz
				length = length + sqrt(dx * dx + dy * dy + dz * dz)
			end

			local off = sqrt(x * x + y * y + z * z)
			local most = length * entry[2]

			if off > most then
				local by = (1 - most / off) / #list
				points[at], points[at + 1], points[at + 2] = px + x * by, py + y * by, pz + z * by
			end
		end
	end

	for k, entry in ipairs(plan.lids) do
		local at, old = entry[1] * 3, before[k]

		for axis = 1, 3 do
			local i = at + axis - 1
			points[i] = old[axis] + (points[i] - old[axis]) * amount
		end
	end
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

-- brings the fold of the lid closer to the lashes or further off them
local function move_fold(plan, points, ball, share)
	local x, y, z, _, reach = get_ball(points, ball)

	for _, entry in ipairs(ball.above) do
		local at, a, b, t, by = entry[1] * 3, entry[2] * 3, entry[3] * 3, entry[4], entry[5] * share
		local level = by * entry[6]
		local px, py, pz = points[at], points[at + 1], points[at + 2]
		px = px + (px - (points[a] + (points[b] - points[a]) * t)) * level
		py = py + (py - (points[a + 1] + (points[b + 1] - points[a + 1]) * t)) * by
		pz = pz + (pz - (points[a + 2] + (points[b + 2] - points[a + 2]) * t)) * level
		-- not into the eye
		local dx, dy, dz = px - x, py - y, pz - z
		local out = max((reach + LID_LEAST) / sqrt(dx * dx + dy * dy + dz * dz), 1)
		points[at], points[at + 1], points[at + 2] = x + dx * out, y + dy * out, z + dz * out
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

-- moves a ball sideways behind its lids. Those stay where they are as seen from the front, and lie on it as they did
local function shift_ball(ball, plan, points, by)
	local x, y, z = get_ball(points, ball)
	by = z > 0 and by or -by
	local ways, back = {}, 0

	for _, ring in ipairs{ball.edge, ball.inner} do
		for _, i in ipairs(ring) do
			local at = i * 3
			local dx, dy, dz = points[at] - x, points[at + 1] - y, points[at + 2] - z
			local forward = sqrt(max(dx * dx + dz * dz - (dz - by) ^ 2, 0)) - dx
			ways[#ways + 1] = {points[at], points[at + 1], points[at + 2], forward}
			back = back + forward
		end
	end

	-- the ball goes back instead of all of them forward
	back = back / #ways

	for _, entry in ipairs(plan.heads) do
		local i = entry[1]
		local at = i * 3
		local px, py, pz = points[at], points[at + 1], points[at + 2]

		if
			(
				i < ball.first or
				i > ball.last
			)
			and
			px > x and
			(
				px - x
			) ^ 2 + (
				py - y
			) ^ 2 + (
				pz - z
			) ^ 2 < 0.0016
		then
			local nearest, sum, forward = math.huge, 0, 0

			for _, way in ipairs(ways) do
				local d = (px - way[1]) ^ 2 + (py - way[2]) ^ 2 + (pz - way[3]) ^ 2
				local weight = 1 / (d + 1e-9) ^ 2
				nearest, sum, forward = min(nearest, d), sum + weight, forward + (way[4] - back) * weight
			end

			points[at] = px + forward / sum * (1 - smoothstep(0, OUTLINE_REACH, sqrt(nearest)))
		end
	end

	for i = ball.first, ball.last do
		points[i * 3], points[i * 3 + 2] = points[i * 3] - back, points[i * 3 + 2] + by
	end
end

-- the lids slide over the ball
-- turns what is around a ball about the way it looks, up at the outer end. The skin stays as far from the middle of the ball as it was, so the lids
-- still lie on it
local function turn_eye(ball, plan, points, amount)
	local x, y, z = get_ball(points, ball)
	-- the outer end is on the other side for the other eye
	local angle = (z > 0 and 1 or -1) * amount * EYE_TURN

	for _, entry in ipairs(plan.heads) do
		local i = entry[1]
		local at = i * 3
		local dy, dz = points[at + 1] - y, points[at + 2] - z
		local far = (dy > 0 and dy * TURN_ABOVE or dy) ^ 2 + dz * dz

		if
			(
				i < ball.first or
				i > ball.last
			)
			and
			far < TURN_REACH ^ 2 and
			points[at] > x - TURN_FULL
		then
			local by = angle * (
					1 - smoothstep(TURN_FULL, TURN_REACH, sqrt(far))
				) * smoothstep(x - TURN_FULL, x, points[at])
			local sin, cos = math.sin(by), math.cos(by)
			points[at + 1], points[at + 2] = y + dy * cos + dz * sin, z + dz * cos - dy * sin
		end
	end
end

local function shape_outline(
	plan,
	points,
	ball,
	taper,
	sharp,
	upper_round,
	lower_round,
	rim,
	upper_rim,
	lower_rim,
	lower_outer
)
	local x, y, z, _, reach = get_ball(points, ball)
	local side = z > 0 and 1 or -1
	local ways = {}

	for _, ring in ipairs{ball.edge, ball.inner} do
		local count = #ring

		-- out is away from the nose
		local function get(k)
			local at = ring[k] * 3
			return (points[at + 2] - z) * side, points[at + 1] - y
		end

		local first, last = 1, 1

		for k = 1, count do
			if get(k) < get(first) then first = k end

			if get(k) > get(last) then last = k end
		end

		local from_out, from_up = get(first)
		local to_out, to_up = get(last)
		local width = to_out - from_out
		local highest, lowest = 0, 0

		local function get_place(k)
			local out, up = get(k)
			local t = min(max((out - from_out) / width, 0), 1)
			return t, up - (from_up + (to_up - from_up) * t)
		end

		for k = 1, count do
			local _, height = get_place(k)
			highest, lowest = max(highest, height), min(lowest, height)
		end

		for k = 1, count do
			local t, height = get_place(k)
			local most = height > 0 and highest or lowest
			local round = height > 0 and upper_round or lower_round
			local share = most ~= 0 and height / most or 0
			local new = most * share ^ (ROUND ^ -round)
			local near = smoothstep(TAPER_FROM, 1, t)
			new = new * (1 - TAPER_NARROW * taper * near)
			local pull = 0

			if height < 0 then
				pull = -get_share(lower_outer, PULL_DOWN, PULL_UP) * smoothstep(0.25, 0.7, t) * (
						1 - smoothstep(0.85, 1, t)
					)
			end

			local at = ring[k] * 3
			table.insert(
				ways,
				{
					points[at],
					points[at + 1],
					points[at + 2],
					new - height + taper * near * near * TAPER_UP + pull,
					taper * near * near * TAPER_OUT * side,
					0,
					0,
				}
			)
		end
	end

	if upper_rim ~= 0 then
		local count, last = #ball.edge, ball.upper + 1

		for k = 1, last do
			local edge, inner = ways[k], ways[count + k]
			local up, out = edge[2] - inner[2], edge[3] - inner[3]
			local by = upper_rim > 0 and
				upper_rim * UPPER_MORE / max(sqrt(up * up + out * out), 1e-6)
				or
				upper_rim * UPPER_LESS
			-- the corners stay
			local t = (k - 1) / (last - 1)
			by = by * smoothstep(0, 0.2, t) * (1 - smoothstep(0.8, 1, t))
			edge[4], edge[5] = edge[4] + up * by, edge[5] + out * by
		end
	end

	if lower_rim ~= 0 then
		local count, last = #ball.edge, ball.upper + 1

		for k = last + 1, count do
			local edge, inner = ways[k], ways[count + k]
			local up, out = edge[2] - inner[2], edge[3] - inner[3]
			local by = lower_rim > 0 and
				lower_rim * LOWER_MORE / max(sqrt(up * up + out * out), 1e-6)
				or
				lower_rim * LOWER_LESS
			-- from the outer corner to the inner one
			local t = (k - last) / (count + 1 - last)
			by = by * smoothstep(0, 0.35, t) * (1 - smoothstep(0.85, 1, t))
			edge[4], edge[5] = edge[4] + up * by, edge[5] + out * by
		end
	end

	-- the lashes go away from where the lids touch the eye
	if rim ~= 0 then
		local count = #ball.edge
		local low, high = math.huge, -math.huge

		for k = 1, count do
			local out = ways[k][3] * side
			low, high = min(low, out), max(high, out)
		end

		for k = 1, count do
			local edge, inner = ways[k], ways[count + k]
			local up, out = edge[2] - inner[2], edge[3] - inner[3]
			local length = sqrt(up * up + out * out)
			local t = (edge[3] * side - low) / (high - low)
			local share = smoothstep(0.7, 1, t)

			if k > ball.upper + 1 then
				share = max(share, smoothstep(0.45, 0.95, t))
			end

			local by = rim > 0 and rim * RIM_MORE / max(length, 1e-6) or rim * RIM_LESS
			edge[4], edge[5] = edge[4] + up * by * share, edge[5] + out * by * share

			if rim > 0 then
				local off = sqrt((edge[1] - x) ^ 2 + (edge[2] - y) ^ 2 + (edge[3] - z) ^ 2) - reach
				edge[6] = max(RIM_OFF - off, 0) * rim * smoothstep(0.55, 0.95, t)
			end
		end
	end

	if sharp > 0 then
		local count = #ball.edge
		local tip = 1

		for k = 1, count do
			if ways[k][3] * side > ways[tip][3] * side then tip = k end
		end

		-- the same points of both rings, so that what is between them gets a corner too
		for first = 0, count, count do
			local places = {}

			-- where they get to by the others: out, up, and how far off the middle of the ball
			for k = tip - SHARP_COUNT, tip + SHARP_COUNT do
				local way = ways[first + k]
				local dx, dy, dz = way[1] - x, way[2] - y, way[3] - z
				local far = sqrt(dx * dx + dy * dy + dz * dz) + way[6]
				dy, dz = dy + way[4], dz + way[5]
				local by = far / sqrt(dx * dx + dy * dy + dz * dz)
				places[k] = {dz * by * side, dy * by, far}
			end

			local tip_out, tip_up = places[tip][1] + SHARP_OUT, places[tip][2] + SHARP_UP

			-- how far along its line each is, as they were along the lid, from the end of it to the tip
			for direction = -1, 1, 2 do
				local length = 0

				for step = SHARP_COUNT, 0, -1 do
					local place, last = places[tip + step * direction], places[tip + (step + 1) * direction]

					if last and step < SHARP_COUNT then
						length = length + sqrt((place[1] - last[1]) ^ 2 + (place[2] - last[2]) ^ 2)
					end

					place[4] = length
				end

				for step = SHARP_COUNT, 1, -1 do
					local place = places[tip + step * direction]
					place[4] = place[4] / length
				end
			end

			places[tip][4] = 1

			for k = tip - SHARP_COUNT + 1, tip + SHARP_COUNT - 1 do
				local direction = k < tip and -1 or 1
				local from, place, way = places[tip + SHARP_COUNT * direction], places[k], ways[first + k]
				local along_out, along_up = tip_out - from[1], tip_up - from[2]
				local t = place[4]
				local round = 4 * t * (1 - t) * SHARP_ROUND
				-- only down, or it would get past the corner
				local pull = direction > 0 and
					4 * t * (
						1 - t
					) * max(lower_outer, 0) * PULL_ROUND or
					0
				local out = from[1] + along_out * t + abs(along_up) * round
				local up = from[2] + along_up * t - along_out * (round + pull) * direction
				out, up = place[1] + (out - place[1]) * sharp, place[2] + (up - place[2]) * sharp
				local forward = sqrt(max(place[3] ^ 2 - out * out - up * up, 0))
				way[4], way[5], way[7] = up - (way[2] - y), (out - (way[3] - z) * side) * side, forward - (way[1] - x)
			end
		end
	end

	local arch = min(max(taper, sharp, abs(lower_outer)), 1)

	-- down is -1 for the lower lid, which curves the other way. list has the points of a lid from corner to corner
	local function curve(list, down)
		local places, last, highest = {}, #list, 0

		for k, i in ipairs(list) do
			local way = ways[i]
			places[k] = {(way[3] + way[5]) * side, (way[2] + way[4]) * down}
		end

		local from, to = places[1], places[last]
		local width = to[1] - from[1]
		local direction = width > 0 and 1 or -1

		for k = 2, last - 1 do
			local line = from[2] + (to[2] - from[2]) * (places[k][1] - from[1]) / width
			highest = max(highest, places[k][2] - line)
		end

		local bend = 4 * highest / width ^ 2 * ARCH

		for _ = 1, ARCH_ROUNDS do
			for k = 2, last - 1 do
				local a, b, c = places[k - 1], places[k], places[k + 1]
				local before, after = (b[1] - a[1]) * direction, (c[1] - b[1]) * direction

				if before > 0 and after > 0 then
					local up = (a[2] * after + c[2] * before) / (before + after) + bend * before * after
					b[2] = max(b[2], up)
				end
			end
		end

		for k = 2, last - 1 do
			local way = ways[list[k]]
			way[4] = way[4] + (places[k][2] * down - way[2] - way[4]) * arch
		end
	end

	if arch > 0 then
		local count, last = #ball.edge, ball.upper + 1

		for first = 0, count, count do
			local upper, lower = {}, {}

			for k = 1, last do
				upper[k] = first + k
			end

			for k = last, count do
				lower[#lower + 1] = first + k
			end

			lower[#lower + 1] = first + 1
			curve(upper, 1)
			curve(lower, -1)
		end

		-- they stay as far off the middle of the ball, which has to come from how far forward they are, or those that moved far would end up
		-- inside of the curve
		for _, way in ipairs(ways) do
			local dx, dy, dz = way[1] - x, way[2] - y, way[3] - z
			local far = sqrt(dx * dx + dy * dy + dz * dz) + way[6]
			local forward = sqrt(max(far ^ 2 - (dy + way[4]) ^ 2 - (dz + way[5]) ^ 2, 0)) - dx
			way[7] = way[7] + (forward - way[7]) * arch
		end
	end

	for _, entry in ipairs(plan.heads) do
		local i = entry[1]
		local at = i * 3
		local px, py, pz = points[at], points[at + 1], points[at + 2]
		local dx, dy, dz = px - x, py - y, pz - z

		if
			(
				i < ball.first or
				i > ball.last
			)
			and
			dx > 0 and
			dx * dx + dy * dy + dz * dz < 0.0016
		then
			local nearest, sum, up, out, off, forward = math.huge, 0, 0, 0, 0, 0

			for _, way in ipairs(ways) do
				local d = (px - way[1]) ^ 2 + (py - way[2]) ^ 2 + (pz - way[3]) ^ 2
				local weight = 1 / (d + 1e-9) ^ 2
				nearest, sum = min(nearest, d), sum + weight
				up, out, off = up + way[4] * weight, out + way[5] * weight, off + way[6] * weight
				forward = forward + way[7] * weight
			end

			local share = (1 - smoothstep(0, OUTLINE_REACH, sqrt(nearest))) / sum

			if share > 0 then
				local goal = sqrt(dx * dx + dy * dy + dz * dz) + off * share
				dx, dy, dz = dx + forward * share, dy + up * share, dz + out * share
				-- as far from the middle of the ball as it was, but for the rim
				local by = goal / sqrt(dx * dx + dy * dy + dz * dz)
				points[at], points[at + 1], points[at + 2] = x + dx * by, y + dy * by, z + dz * by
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

-- the gums and the teeth are narrower too where the jaw is, or they would come out of it
local function narrow_mouth(plan, points, share, total)
	local low, high = math.huge, -math.huge

	for i = plan.first_mouth, total - 1 do
		local y = points[i * 3 + 1]
		low, high = min(low, y), max(high, y)
	end

	for i = plan.first_mouth, total - 1 do
		local at = i * 3
		points[at + 2] = points[at + 2] * (
				1 - max(share, 0) * MOUTH_NARROW * smoothstep(high, low, points[at + 1])
			)
	end
end

-- points has x, y and z of each vertex of the body and then of the mouth, total of them, in meters. growth is how much larger what is around
-- each of them became, for how far expressions go there, and can be missing
function head_reshape.Apply(plan, points, total, build, growth)
	local function get(key)
		return face_shapes.Get(build, key)
	end

	local fold = max(abs(get("eyes_fold")), abs(get("eyes_fold_height")), abs(get("eyes_fold_angle")))

	if fold > 0 then straighten_lids(plan, points, smoothstep(0, FOLD_ALL, fold)) end

	if get("head_smooth") > 0 then smooth(plan, points, get("head_smooth")) end

	for _, move in ipairs(plan.moves) do
		local share = get(move[1])

		if share ~= 0 then
			for _, entry in ipairs(move[2]) do
				local at = entry[1] * 3
				points[at] = points[at] + entry[2] * share
				points[at + 1] = points[at + 1] + entry[3] * share
				points[at + 2] = points[at + 2] + entry[4] * share
			end
		end
	end

	if get("chin_jaw_taper") > 0 then
		narrow_mouth(plan, points, get("chin_jaw_taper"), total)
	end

	if get("nose_nostrils_size") ~= 0 then
		resize_nostrils(plan, points, get_share(get("nose_nostrils_size"), NOSTRIL_MORE, NOSTRIL_LESS))
	end

	local taper, upper_round, lower_round = get("eyes_corner_taper"), get("eyes_upper_round"), get("eyes_lower_round")
	local rim, sharp, upper_rim = get("eyes_rim_width"), get("eyes_corner_sharp"), get("eyes_upper_rim")
	local lower_rim, lower_outer = get("eyes_lower_rim"), get("eyes_lower_outer")

	for _, ball in ipairs(plan.balls) do
		if get("eyes_ball_apart") ~= 0 then
			shift_ball(ball, plan, points, head_reshape.GetBallShift(build))
		end

		if
			rim ~= 0 or
			upper_rim ~= 0 or
			lower_rim ~= 0 or
			lower_outer ~= 0 or
			sharp ~= 0 or
			taper ~= 0 or
			upper_round ~= 0 or
			lower_round ~= 0
		then
			shape_outline(
				plan,
				points,
				ball,
				taper,
				sharp,
				upper_round,
				lower_round,
				rim,
				upper_rim,
				lower_rim,
				lower_outer
			)
		end

		if get("eyes_lid_thickness") ~= 0 then
			resize_lids(plan, points, ball, get_share(get("eyes_lid_thickness"), LID_MORE, LID_LESS))
		end

		if get("eyes_lid_height") ~= 0 then
			move_fold(plan, points, ball, get_share(get("eyes_lid_height"), SEEN_MORE, SEEN_LESS))
		end

		if get("eyes_turn") ~= 0 then turn_eye(ball, plan, points, get("eyes_turn")) end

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
