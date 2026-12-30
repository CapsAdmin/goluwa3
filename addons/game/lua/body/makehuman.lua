local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local eye = import("goluwa/render3d/material/eye.lua")
local shape = import("lua/body/shape.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local packed_file = import("lua/body/packed_file.lua")
local head_forms = import("lua/body/head_forms.lua")
local body_face = import("lua/body/face.lua")
local teeth = import("lua/body/teeth.lua")
local eyes = import("lua/body/eyes.lua")
local max, min, abs = math.max, math.min, math.abs
-- the body of makehuman, packed by models/body/source/makehuman.py in goluwa-assets, moved onto the bones of our bodies
local makehuman = {}
-- in place of an index of BARE
local OF_HEAD = 7
makehuman.Path = "models/body/makehuman.bin"
local HEIGHT = {male = 1.83, female = 1.79}
-- how much of the way the trunk is moved forward or back to where our joints are, all of it leans too much
local LEAN = 0.7
-- our head joint is this much further down in the head than theirs. With it their face is where those of breen and mossman are
-- on the same bones
local HEAD_LOWER = 0.022
-- how far under the edge of a head that is not theirs (heads.lua) the neck is bent to meet it, and takes on its color
local JOIN_REACH, TINT_REACH = 0.045, 0.06
-- how far it goes on behind that edge, up and in, or light comes through between the two
local TUCK_UP, TUCK_IN = 0.004, 0.002
-- their shoulder bone lies between the collarbone and the arm, which it is shared between: up to so much goes with the arm,
-- from nothing at the neck, or the skin there folds over when the arm goes up. How far they are from the middle
local SHOULDER_SHARE = 0.5
local SHOULDER_FROM, SHOULDER_TO = 0.09, 0.2
local SIDES = {
	{suffix = ".R", side = "R_", mirror = 1},
	{suffix = ".L", side = "L_", mirror = -1},
}
-- each has a muscle and a weight of its own on top of those of the whole body. The rest is the head
local REGIONS = {"arms", "torso", "legs"}
makehuman.Regions = REGIONS
local REGION_BONES = {
	arms = {"upperarm", "lowerarm", "wrist", "metacarpal", "finger"},
	legs = {"upperleg", "lowerleg", "foot", "toe"},
	torso = {"root", "spine", "pelvis", "breast", "clavicle", "shoulder"},
}
-- what makes a part thinner or thicker, from top to bottom. Each has two shapes in the file, for -1 and for 1
makehuman.Sliders = {
	"torso_neck",
	"torso_shoulders",
	"torso_v_shape",
	"torso_back",
	"torso_chest",
	"torso_breasts",
	"torso_lift",
	"torso_pectorals",
	"torso_ribs",
	"torso_waist",
	"torso_width",
	"torso_belly",
	"torso_tone",
	"torso_hips",
	"torso_buttocks",
	"arms_upper",
	"arms_wrists",
	"legs_thighs",
	"legs_knees",
	"legs_calves",
	"arms_hands",
}
-- how much larger the hands are at 1. There are no shapes for that, they grow out of the wrist, and the joints of the fingers stay
-- where the bones are
local HAND_GROWTH = 0.2
-- torso_breasts has no shapes either: it is on the way from a chest that is stretched flat between what is around it to the one there
-- is, and on beyond that. How far it goes at 1, and how many times the points of a flat one are put between their neighbours
local BREAST_GROWTH, FLAT_ROUNDS = 0.8, 300
-- nor has torso_lift, from 0 to 1, how much a bra holds the female one: the breasts of makehuman hang, the fullest at the lower
-- ribs. They go flat instead, and there are cups on the chest: their middle as {y, z}, how far they go up, down, in and out
-- from there, how far they are forward, and that much more at 1 of torso_breasts
local CUP, CUP_SIZE, CUP_DEPTH, CUP_GROWTH = {1.315, 0.082}, {0.1, 0.072, 0.075, 0.066}, 0.036, 0.018
-- nor has torso_width: how much wider the trunk is at 1, from side to side only. The others hardly change that, as the hips are where
-- the bones have them. It starts above the knees, is all there from the hips to the waist and ends at the chest
local TRUNK_GROWTH, TRUNK_HEIGHTS = 0.25, {0.55, 0.95, 1.2, 1.36}
-- the tips of the female one are rounded as if by a bra, as all that is worn is made to fit the body: this far around them, in the
-- decimeters of the file
local TIP_NEAR, TIP_FAR, TIP_ROUNDS = 0.3, 0.9, 60
-- how far the joints of a finger go from where the bones have them to where makehuman has them on a hand that is as long: the
-- knuckle, and the two after it. The bones of the game start inside the palm, which would make it short and the fingers long.
-- They still bend at the bones, so what is far from one bends less well
local KNUCKLE_SHARE, JOINT_SHARE = 1, 0.5
-- what there is of the skin on its texture (body.SkinTextures), out of the one that the uvs of makehuman are for: x, y, width and
-- height there and x and y on ours, in pixels from the top left, the same as in models/body/source/skins.py of goluwa-assets.
-- They are of the right side. mirror and down say where the left one has it: at mirror - x and y + down
local SOURCE_SIZE, SKIN_WIDTH, SKIN_HEIGHT = 2048, 1024, 512
local BARE = {
	-- a hand
	{728, 1632, 416, 416, 0, 0, mirror = 2302.8, down = 1},
	-- a forearm
	{0, 248, 264, 272, 432, 0, mirror = 1558.5, down = 0},
	-- half of the neck
	{548, 36, 232, 280, 712, 0, mirror = 1558.5, down = 0},
	-- the lower end of a leg
	{246, 1606, 224, 172, 432, 296, mirror = 1558.65, down = 0, is_leg = true},
	-- a foot around the ankle
	{50, 1690, 256, 216, 664, 288, mirror = 797.6, down = 0, is_leg = true},
}
-- where nothing is on it, for the rest
local PLAIN = {x = 992, y = 480}
-- the head has a texture of its own, a square with sides this long in the pixels of theirs. Each part of it is
-- {x and y there, width, height, x and y on ours}: the outside, what is in the mouth and what is behind the lids of each eye
local HEAD_SIZE = 1372
local HEAD = {
	{1313, 373, 722, 1370, 1, 1},
	{1552, 1769, 340, 255, 745, 1},
	{176, 752, 134, 175, 745, 280},
	{24, 752, 133, 175, 745, 480},
}
-- what is lower than this on the same part of theirs belongs to the body
local HEAD_LOWEST = 1.4
local EYE_RINGS, EYE_SEGMENTS, EYE_ANGLE = 40, 48, math.rad(100)
-- how often the shares of the regions are evened out over the surface, so that a thick arm goes over into a thin trunk
local REGION_SMOOTHING = 12

local function smoothstep(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

local function get_region(bone)
	for region, prefixes in pairs(REGION_BONES) do
		for _, prefix in ipairs(prefixes) do
			if bone:sub(1, #prefix) == prefix then return region end
		end
	end
end

-- how much of each point belongs to each region
local function get_regions(source)
	local header, regions, at = source.header, {}, 0
	local vertices, bones = header.vertices, {}

	for _, region in ipairs(REGIONS) do
		regions[region] = ffi.new("float[?]", source.point_count)
	end

	for i, bone in ipairs(header.bones) do
		bones[i - 1] = regions[get_region(bone)]
	end

	for i = 0, vertices - 1 do
		local total = 0

		for k = at, at + source.counts[i] - 1 do
			total = total + source.weights[k]
		end

		for k = at, at + source.counts[i] - 1 do
			local shares = bones[source.bones[k]]

			if shares then shares[i] = shares[i] + source.weights[k] / total end
		end

		at = at + source.counts[i]
	end

	local corners = ffi.sizeof(source.faces) / 2
	local count = ffi.new("float[?]", vertices)

	for corner = 0, corners - 1 do
		count[source.faces[corner]] = count[source.faces[corner]] + 1
	end

	for _, region in ipairs(REGIONS) do
		local shares = regions[region]

		for _ = 1, REGION_SMOOTHING do
			local sums = ffi.new("float[?]", vertices)

			for corner = 0, corners - 1, 4 do
				local a, b = source.faces[corner], source.faces[corner + 1]
				local c, d = source.faces[corner + 2], source.faces[corner + 3]
				local middle = (shares[a] + shares[b] + shares[c] + shares[d]) / 4
				sums[a], sums[b] = sums[a] + middle, sums[b] + middle
				sums[c], sums[d] = sums[c] + middle, sums[d] + middle
			end

			for i = 0, vertices - 1 do
				if count[i] > 0 then shares[i] = sums[i] / count[i] end
			end
		end
	end

	for i, joint in ipairs(header.joints) do
		local region = get_region(joint)

		if region then
			-- the first joint of a limb is where it meets the trunk
			local is_first = joint:find("^upper%a+01.*/head$") ~= nil
			regions[region][vertices + i - 1] = is_first and 0.5 or 1

			if is_first then regions.torso[vertices + i - 1] = 0.5 end
		end
	end

	return regions
end

-- the points around the breasts: a list, by point what is next to it, how much of each round of even_out it takes part in to
-- make them flat, and the same for the tips
local function get_breasts(source)
	local header, share, at = source.header, {}, 0

	for i = 0, header.vertices - 1 do
		local own, total = 0, 0

		for _ = 1, source.counts[i] do
			local weight = source.weights[at]
			total = total + weight

			if header.bones[source.bones[at] + 1]:find("^breast") then own = own + weight end

			at = at + 1
		end

		if own > 0 then share[i] = smoothstep(0, 0.6, own / total) end
	end

	local neighbours = {}

	for corner = 0, header.faces.body * 4 - 1 do
		local a = source.faces[corner]
		local b = source.faces[corner % 4 == 3 and corner - 3 or corner + 1]

		for _ = 1, 2 do
			if share[a] then
				neighbours[a] = neighbours[a] or {}
				neighbours[a][b] = true
			end

			a, b = b, a
		end
	end

	local count, positions = source.point_count, source.positions.female
	local list, around, tips, tip = {}, {}, {}, {}

	for i in pairs(share) do
		if neighbours[i] then
			list[#list + 1] = i
			local side = positions[i] > 0 and 1 or -1

			if not tip[side] or positions[count * 2 + i] > positions[count * 2 + tip[side]] then
				tip[side] = i
			end
		end
	end

	table.sort(list)

	for _, i in ipairs(list) do
		around[i] = {}

		for k in pairs(neighbours[i]) do
			table.insert(around[i], k)
		end

		table.sort(around[i])
		local middle, distance = tip[positions[i] > 0 and 1 or -1], 0

		for axis = 0, 2 do
			distance = distance + (
					(
						positions[count * axis + i] - positions[count * axis + middle]
					) * header.position_scale
				) ^ 2
		end

		tips[i] = 1 - smoothstep(TIP_NEAR, TIP_FAR, math.sqrt(distance))
	end

	return {list = list, around = around, share = share, tips = tips}
end

-- face is the file at body_face.Path, which can be left out: the face does not move then, and has no teeth
function makehuman.Read(data, face)
	local file = packed_file.Open(data, 3)
	local header = file.Header
	local face_count = 0

	for _, count in pairs(header.faces) do
		face_count = face_count + count
	end

	local points = header.vertices + #header.joints
	local positions = {}

	for _, body in ipairs(header.bodies) do
		positions[body] = file:Take("int16_t", points * 3)
	end

	local self = {
		header = header,
		point_count = points,
		positions = positions,
		uvs = file:Take("uint16_t", header.uvs * 2),
		faces = file:TakeDifferences(face_count * 4),
		face_uvs = file:TakeDifferences(face_count * 4),
		counts = file:Take("uint8_t", header.vertices),
		bones = file:Take("uint8_t", header.influences),
		weights = file:Take("uint8_t", header.influences),
		shapes = {},
	}

	for i, info in ipairs(header.shapes) do
		self.shapes[i] = file:TakeShape(info.points)
	end

	file:Close()
	self.regions = get_regions(self)
	self.breasts = get_breasts(self)
	self.face = face and body_face.Read(face, header)
	return self
end

-- the shares of min, average and max for an amount from 0 to 1
-- values of the points of the breasts, as {[point] = value}, after they went to the middle of their neighbours some times
local function even_out_breasts(breasts, values, offset, shares, rounds)
	local now = {}

	for _, i in ipairs(breasts.list) do
		now[i] = values[offset + i]
	end

	for _ = 1, rounds do
		local new = {}

		for _, i in ipairs(breasts.list) do
			local around, sum = breasts.around[i], 0

			for _, k in ipairs(around) do
				sum = sum + (now[k] or values[offset + k])
			end

			new[i] = now[i] + (sum / #around - now[i]) * shares[i] * 0.5
		end

		now = new
	end

	return now
end

local function shape_breasts(source, values, amount, is_rounded)
	local breasts, count = source.breasts, source.point_count

	for axis = 0, 2 do
		if amount ~= 0 then
			local flat = even_out_breasts(breasts, values, count * axis, breasts.share, FLAT_ROUNDS)

			for i, value in pairs(flat) do
				local own = values[count * axis + i]
				values[count * axis + i] = own + (own - value) * amount * BREAST_GROWTH
			end
		end

		if is_rounded then
			for i, value in pairs(even_out_breasts(breasts, values, count * axis, breasts.tips, TIP_ROUNDS)) do
				values[count * axis + i] = value
			end
		end
	end
end

local function get_shares(amount)
	local low, high = max(1 - amount * 2, 0), max(amount * 2 - 1, 0)
	return {min = low, average = 1 - low - high, max = high}
end

-- how much of each shape a build has, without those of the sliders
local function get_amounts(shapes, body, muscle, weight)
	local muscles = get_shares(max(min(muscle, 1), 0))
	local weights = get_shares(max(min(weight, 1), 0))
	local amounts = {}

	for i, info in ipairs(shapes) do
		amounts[i] = info.body == body and muscles[info.muscle] * weights[info.weight] or 0
	end

	return amounts
end

local function get_lift(build)
	return build.body == "female" and max(min(build.torso_lift or 0, 1), 0) or 0
end

-- the vertices and the joints by name of a person with this build, see makehuman.GetShape, standing on the ground, and
-- {how much there is of each shape on the head, the height that is the ground in the file, the scale}
local function get_points(source, build)
	local header, count = source.header, source.point_count
	local values, positions = ffi.new("double[?]", count * 3), source.positions[build.body]

	for i = 0, count * 3 - 1 do
		values[i] = positions[i] * header.position_scale
	end

	local whole = get_amounts(header.shapes, build.body, build.muscle, build.weight)
	local parts = {}

	for i, region in ipairs(REGIONS) do
		parts[i] = get_amounts(
			header.shapes,
			build.body,
			build.muscle + (build[region .. "_muscle"] or 0),
			build.weight + (build[region .. "_weight"] or 0)
		)
	end

	local amounts = {}
	local arms, torso, legs = source.regions.arms, source.regions.torso, source.regions.legs

	for shape_index, added in ipairs(source.shapes) do
		local info = header.shapes[shape_index]
		local base, arms_more, torso_more, legs_more = whole[shape_index], 0, 0, 0

		if info.slider then
			base = max(min((build[info.slider] or 0) * info.side, 1), 0)
		else
			arms_more = parts[1][shape_index] - base
			torso_more = parts[2][shape_index] - base
			legs_more = parts[3][shape_index] - base
		end

		amounts[shape_index] = base

		if base ~= 0 or arms_more ~= 0 or torso_more ~= 0 or legs_more ~= 0 then
			local points, vectors, moved = added.points, added.vectors, info.points

			for k = 0, moved - 1 do
				local i = points[k]
				local amount = (
						base + arms[i] * arms_more + torso[i] * torso_more + legs[i] * legs_more
					) * header.shape_scale
				values[i] = values[i] + vectors[k] * amount
				values[count + i] = values[count + i] + vectors[moved + k] * amount
				values[count * 2 + i] = values[count * 2 + i] + vectors[moved * 2 + k] * amount
			end
		end
	end

	local breasts, lift = max(min(build.torso_breasts or 0, 1), -1), get_lift(build)
	shape_breasts(source, values, breasts + (-1 - breasts) * lift, build.body == "female")
	local low, high = math.huge, -math.huge

	for i = count, count + header.vertices - 1 do
		low, high = min(low, values[i]), max(high, values[i])
	end

	local scale = HEIGHT[build.body] / (high - low)
	local weights = get_shares(max(min(build.weight, 1), 0))

	-- after the size is known, or the body would get smaller below a higher head
	if source.face then body_face.AddShape(source.face, build, weights, values) end

	local vertices, joints = {}, {}

	for i = 0, count - 1 do
		local point = Vec3(
			values[count * 2 + i] * scale,
			(values[count + i] - low) * scale,
			-values[i] * scale
		)

		if i < header.vertices then
			vertices[i] = point
		else
			joints[header.joints[i - header.vertices + 1]] = point
		end
	end

	return vertices,
	joints,
	{amounts = amounts, low = low, scale = scale, build = build, weights = weights}
end

local function rotation_between(a, b)
	a, b = a:GetNormalized(), b:GetNormalized()
	local axis = a:GetCross(b)
	return Quat(axis.x, axis.y, axis.z, 1 + a:Dot(b)):Normalize()
end

-- moves what is around one piece of a limb: from its ends to ours, longer or shorter along itself, and thick (1) times as thick
-- as it was
local function move_limb(from, to, our_from, our_to, rotation, thick)
	thick = thick or 1
	local along = (to - from):GetNormalized()
	local stretch = (our_to - our_from):GetLength() / (to - from):GetLength() - thick
	return function(point)
		local offset = point - from
		return rotation:VecMul(offset * thick + along * (offset:Dot(along) * stretch)) + our_from
	end
end

-- moves the trunk and the neck by their height, from their joints to ours. The second function returned is for the head,
-- which moves as a whole: the chin is as low as the neck
local function move_trunk(joints, J)
	local stations = {}

	for i, pair in ipairs{
		{joints["upperleg01.R/head"], Vec3(unpack(J.hip))},
		{joints["upperarm01.R/head"], Vec3(unpack(J.shoulder))},
		{joints["neck01/head"], Vec3(unpack(J.neck))},
		{joints["head/head"], Vec3(J.head[1], J.head[2] + HEAD_LOWER, J.head[3])},
	} do
		local from, to = pair[1], pair[2]
		stations[i] = {y = from.y, offset = Vec3((to.x - from.x) * LEAN, to.y - from.y, 0)}
	end

	return function(point)
		if point.y <= stations[1].y then return point + stations[1].offset end

		for i = 1, #stations - 1 do
			local a, b = stations[i], stations[i + 1]

			if point.y < b.y then
				return point + a.offset + (b.offset - a.offset) * smoothstep(a.y, b.y, point.y)
			end
		end

		return point + stations[#stations].offset
	end,
	function(point)
		return point + stations[#stations].offset
	end
end

-- where the joints of a finger are on our hand, and its tip: along the line through its bones. All are lists from the wrist to the tip
local function place_finger(theirs, ours)
	local function measure(points)
		local distances = {0}

		for i = 2, #points do
			distances[i] = distances[i - 1] + (points[i] - points[i - 1]):GetLength()
		end

		return distances
	end

	local from, to = measure(theirs), measure(ours)
	local scale = to[5] / from[5]
	local placed = {}

	for i = 2, 4 do
		local at = to[i] + (from[i] * scale - to[i]) * (i == 2 and KNUCKLE_SHARE or JOINT_SHARE)
		local k = 1

		while k < 4 and at > to[k + 1] do
			k = k + 1
		end

		placed[i - 1] = ours[k] + (ours[k + 1] - ours[k]) * ((at - to[k]) / (to[k + 1] - to[k]))
	end

	placed[4] = ours[5]
	return placed
end

-- for each of their bones what it does to its skin, nil if that is what the trunk does, and which of ours it is, nil for those
-- of the head
local function get_bones(joints, figure, hands)
	local moves, targets = {},
	{
		root = {Pelvis = 1},
		spine05 = {Pelvis = 1},
		spine04 = {Spine = 1},
		spine03 = {Spine1 = 1},
		spine02 = {Spine2 = 1},
		spine01 = {Spine4 = 1},
		neck01 = {Neck1 = 1},
		neck02 = {Neck1 = 1},
		neck03 = {Neck1 = 1},
	}

	for _, info in ipairs(SIDES) do
		local suffix, side = info.suffix, info.side

		local function theirs(name)
			return joints[name .. suffix .. "/head"]
		end

		local function ours(joint)
			return Vec3(joint[1], joint[2], joint[3] * info.mirror)
		end

		local function set(names, bone, move)
			for _, name in ipairs(names) do
				moves[name .. suffix] = move
				targets[name .. suffix] = {[side .. bone] = 1}
			end
		end

		local J, F = figure.Joints, figure.Fingers
		local shoulder, elbow, wrist = theirs("upperarm01"), theirs("lowerarm01"), theirs("wrist")
		local our_shoulder, our_elbow, our_wrist = ours(J.shoulder), ours(J.elbow), ours(J.wrist)
		local upper = rotation_between(elbow - shoulder, our_elbow - our_shoulder)
		set(
			{"upperarm01", "upperarm02"},
			"UpperArm",
			move_limb(shoulder, elbow, our_shoulder, our_elbow, upper)
		)
		-- the hand points to the middle finger, and lies flat across the first and the last
		local fingers = {}

		for i, finger in ipairs(F) do
			local a, b, c = ours(finger[1]), ours(finger[2]), ours(finger[3])
			local name = "finger" .. i .. "-"
			fingers[i] = place_finger(
				{
					wrist,
					theirs(name .. 1),
					theirs(name .. 2),
					theirs(name .. 3),
					joints[name .. 3 .. suffix .. "/tail"],
				},
				{our_wrist, a, b, c, c + (c - b):GetNormalized() * finger.tip}
			)
		end

		local middle, our_middle = theirs("finger3-1"), fingers[3][1]
		local flat = (middle - wrist):GetCross(theirs("finger5-1") - theirs("finger2-1"))
		local our_flat = (our_middle - our_wrist):GetCross(fingers[5][1] - fingers[2][1])
		local hand = rotation_between(middle - wrist, our_middle - our_wrist)
		hand = rotation_between(hand:VecMul(flat), our_flat) * hand
		-- where a hand is shorter on our bones it is thinner too, or it would be a chubby one
		local thick = 1

		do
			local length, our_length, last = 0, 0, wrist
			local our_last = our_wrist

			for joint = 1, 3 do
				local at, our_at = theirs("finger3-" .. joint), fingers[3][joint]
				length, our_length = length + (at - last):GetLength(), our_length + (our_at - our_last):GetLength()
				last, our_last = at, our_at
			end

			thick = min(our_length / length, 1)
		end

		local growth = 1 + HAND_GROWTH * max(min(hands, 1), -1)

		local function grow(move)
			return function(point)
				return our_wrist + (move(point) - our_wrist) * growth
			end
		end

		set(
			{"wrist", "metacarpal1", "metacarpal2", "metacarpal3", "metacarpal4"},
			"Hand",
			grow(move_limb(wrist, middle, our_wrist, our_middle, hand, thick))
		)

		-- the forearm is turned with the upper arm at the elbow and with the hand at the wrist
		do
			local fore = rotation_between(upper:VecMul(wrist - elbow), our_wrist - our_elbow) * upper
			local turned = rotation_between(hand:VecMul(wrist - elbow), our_wrist - our_elbow) * hand

			for name, share in pairs{lowerarm01 = 0.2, lowerarm02 = 0.7} do
				local rotation = fore:Interpolate(turned, share)
				set({name}, "Forearm", move_limb(elbow, wrist, our_elbow, our_wrist, rotation))
			end
		end

		for i, finger in ipairs(F) do
			local rotation, ends = hand, fingers[i]

			for joint = 1, 3 do
				local name = "finger" .. i .. "-" .. joint
				local from = theirs(name)
				local to = joint < 3 and
					theirs("finger" .. i .. "-" .. joint + 1) or
					joints[name .. suffix .. "/tail"]
				local our_from, our_to = ends[joint], ends[joint + 1]
				rotation = rotation_between(rotation:VecMul(to - from), our_to - our_from) * rotation
				set(
					{name},
					finger.bone .. (joint == 1 and "" or joint - 1),
					grow(move_limb(from, to, our_from, our_to, rotation, thick))
				)
			end
		end

		local hip, knee, ankle, ball = theirs("upperleg01"), theirs("lowerleg01"), theirs("foot"), theirs("toe2-1")
		local our_hip, our_knee, our_ankle, our_ball = ours(J.hip), ours(J.knee), ours(J.ankle), ours(J.ball)
		-- the sole stays on the ground
		our_ankle.y = ankle.y
		set(
			{"upperleg01", "upperleg02"},
			"Thigh",
			move_limb(hip, knee, our_hip, our_knee, rotation_between(knee - hip, our_knee - our_hip))
		)
		set(
			{"lowerleg01", "lowerleg02"},
			"Calf",
			move_limb(
				knee,
				ankle,
				our_knee,
				our_ankle,
				rotation_between(ankle - knee, our_ankle - our_knee)
			)
		)
		local length = (our_ball.x - our_ankle.x) / (ball.x - ankle.x)

		local function move_foot(point)
			return Vec3(
				our_ankle.x + (point.x - ankle.x) * length,
				point.y,
				point.z - ankle.z + our_ankle.z
			)
		end

		set({"foot"}, "Foot", move_foot)

		for toe = 1, 5 do
			for joint = 1, 3 do
				set({"toe" .. toe .. "-" .. joint}, "Toe0", move_foot)
			end
		end

		set({"clavicle"}, "Clavicle")
		set({"shoulder01"}, "Clavicle")
		targets["pelvis" .. suffix] = {Pelvis = 1}
		targets["breast" .. suffix] = {Spine4 = 0.5, Spine2 = 0.5}
	end

	return moves, targets
end

local function by_weight(a, b)
	if a[2] == b[2] then return a[1] < b[1] end

	return a[2] > b[2]
end

-- the four bones that count the most out of {[bone] = weight}, as a list of {bone, weight}
local function limit_weights(weights)
	local list, total = {}, 0

	for bone, weight in pairs(weights) do
		if weight > 0 then list[#list + 1] = {bone, weight} end
	end

	table.sort(list, by_weight)

	for i = #list, 5, -1 do
		list[i] = nil
	end

	for _, entry in ipairs(list) do
		total = total + entry[2]
	end

	for _, entry in ipairs(list) do
		entry[2] = entry[2] / total
	end

	return list
end

-- returns the skins, and what moves the head
local function fit(source, vertices, joints, figure, hands)
	local moves, targets = get_bones(joints, figure, hands)
	local trunk, head = move_trunk(joints, figure.Joints)
	local indices = body_skeleton.GetIndices()
	local bones = {}

	for i, name in ipairs(source.header.bones) do
		local ours = {}

		-- what is not listed is in the face
		for bone, share in pairs(targets[name] or {Head1 = 1}) do
			ours[assert(indices[bone], bone)] = share
		end

		local side = name:match("^shoulder01%.(.)$")
		bones[i - 1] = {
			move = moves[name] or targets[name] and trunk or head,
			ours = ours,
			arm = side and indices[side .. "_UpperArm"],
		}
	end

	local skins, at = {}, 0

	for i = 0, source.header.vertices - 1 do
		local position, total, weights = Vec3(), 0, {}

		for _ = 1, source.counts[i] do
			local bone, weight = bones[source.bones[at]], source.weights[at]
			at = at + 1
			position = position + bone.move(vertices[i]) * weight
			total = total + weight

			if bone.arm then
				local share = SHOULDER_SHARE * smoothstep(SHOULDER_FROM, SHOULDER_TO, math.abs(vertices[i].z))
				weights[bone.arm] = (weights[bone.arm] or 0) + weight * share
				weight = weight * (1 - share)
			end

			for index, share in pairs(bone.ours) do
				weights[index] = (weights[index] or 0) + weight * share
			end
		end

		vertices[i], skins[i] = position / total, limit_weights(weights)
	end

	return skins, head
end

local function get_normals(source, positions)
	local normals = {}

	for i = 0, source.header.vertices - 1 do
		normals[i] = Vec3()
	end

	for corner = 0, ffi.sizeof(source.faces) / 2 - 1, 4 do
		local a, b = source.faces[corner], source.faces[corner + 1]
		local c, d = source.faces[corner + 2], source.faces[corner + 3]
		local normal = (positions[c] - positions[a]):GetCross(positions[d] - positions[b])
		normals[a], normals[b] = normals[a] + normal, normals[b] + normal
		normals[c], normals[d] = normals[c] + normal, normals[d] + normal
	end

	for i = 0, source.header.vertices - 1 do
		normals[i] = normals[i]:GetNormalized()
	end

	return normals
end

-- a vertex of a layout: a place between the vertices a and b of the body
local function mix_vertices(a, b, t)
	return {
		a = a.a,
		b = b.a,
		t = t,
		position = a.position + (b.position - a.position) * t,
		u = a.u + (b.u - a.u) * t,
		v = a.v + (b.v - a.v) * t,
	}
end

local function mix_weights(a, b, t)
	local weights = {}

	for _, entry in ipairs(a) do
		weights[entry[1]] = entry[2] * (1 - t)
	end

	for _, entry in ipairs(b) do
		weights[entry[1]] = (weights[entry[1]] or 0) + entry[2] * t
	end

	return limit_weights(weights)
end

-- cuts faces along where distance(x, y, z) is 0, returns those where it is above that, the others, and the vertices on the cut
local function split(faces, distance)
	local cuts, distances, fresh = {}, {}, {}

	local function get_distance(vertex)
		local d = distances[vertex]

		if not d then
			local p = vertex.position
			d = distance(p.x, p.y, p.z)
			distances[vertex] = d
		end

		return d
	end

	-- both faces at an edge get the same vertex
	local function cut(a, b)
		if cuts[b] and cuts[b][a] then return cuts[b][a] end

		cuts[a] = cuts[a] or {}

		if not cuts[a][b] then
			local from, to = get_distance(a), get_distance(b)
			cuts[a][b] = mix_vertices(a, b, from / (from - to))
			fresh[#fresh + 1] = cuts[a][b]
		end

		return cuts[a][b]
	end

	local above, below = {}, {}

	for _, face in ipairs(faces) do
		local inside, outside = {}, {}

		for i, vertex in ipairs(face) do
			local other = face[i % #face + 1]
			local is_inside = get_distance(vertex) > 0
			table.insert(is_inside and inside or outside, vertex)

			if is_inside ~= (get_distance(other) > 0) then
				local between = cut(vertex, other)
				table.insert(inside, between)
				table.insert(outside, between)
			end
		end

		if inside[3] then above[#above + 1] = inside end

		if outside[3] then below[#below + 1] = outside end
	end

	return above, below, fresh
end

-- a vertex of a layout on a build, before anything is done to it
local function get_place(vertex, build, sunk)
	if vertex.shares then return teeth.GetPlace(vertex, build.positions) end

	local positions, normals = build.positions, build.normals
	local p, n = positions[vertex.a], normals[vertex.a]
	local sink = sunk and sunk[vertex.a]

	if sink then p = p - n * sink end

	if vertex.b then
		p = p + (positions[vertex.b] - p) * vertex.t
		n = n + (normals[vertex.b] - n) * vertex.t
	end

	return p, n
end

-- ends faces at the edge of a head (heads.Get). The vertices there have edge, which is where they go whatever the build is. Returns the
-- faces and {vertices: those of the cut by their angle, near: which of the others follow them}
local function join(faces, head)
	local function get_depth(p)
		return p.y < head.Low - TINT_REACH and 1 or head:GetPlace(p.x, p.z).position[2] - p.y
	end

	local kept, _, vertices = split(faces, function(x, y, z)
		return get_depth{x = x, y = y, z = z}
	end)

	for _, vertex in ipairs(vertices) do
		local p = vertex.position
		vertex.edge, vertex.angle = head:GetPlace(p.x, p.z), head:GetAngle(p.x, p.z)
	end

	table.sort(vertices, function(a, b)
		return a.angle < b.angle
	end)

	local near, tucked, strips = {}, {}, {}

	local function tuck(vertex)
		if not tucked[vertex] then
			local at, out = vertex.edge.position, vertex.edge.normal
			tucked[vertex] = {
				a = vertex.a,
				edge = {
					position = {
						at[1] - out[1] * TUCK_IN,
						at[2] - out[2] * TUCK_IN + TUCK_UP,
						at[3] - out[3] * TUCK_IN,
					},
					normal = out,
					tint = vertex.edge.tint,
				},
				u = vertex.u,
				v = vertex.v,
			}
		end

		return tucked[vertex]
	end

	-- the two vertices of the cut that are left and right above it, and how far it is from the first to the second
	local function follow(vertex)
		local depth = get_depth(vertex.position)

		if depth >= TINT_REACH then return false end

		local angle = head:GetAngle(vertex.position.x, vertex.position.z)
		local a, b = vertices[#vertices], vertices[1]

		for i = 2, #vertices do
			if angle >= vertices[i - 1].angle and angle < vertices[i].angle then
				a, b = vertices[i - 1], vertices[i]

				break
			end
		end

		local way = (b.angle - a.angle) % (math.pi * 2)
		return {
			a = a,
			b = b,
			t = way > 0 and ((angle - a.angle) % (math.pi * 2)) / way or 0,
			share = smoothstep(JOIN_REACH, 0, depth),
			tint = smoothstep(TINT_REACH, 0, depth),
		}
	end

	for i, face in ipairs(kept) do
		local first, out = 1, {}

		for k, vertex in ipairs(face) do
			local other = face[k % #face + 1]
			out[#out + 1] = vertex

			if vertex.edge and other.edge then
				local from, to = vertex.position, other.position
				local corners = head:GetBetween(from.x, from.z, to.x, to.z)

				for n, corner in ipairs(corners) do
					local t = n / (#corners + 1)
					out[#out + 1] = {
						a = vertex.a,
						edge = corner,
						u = vertex.u + (other.u - vertex.u) * t,
						v = vertex.v + (other.v - vertex.v) * t,
					}
				end
			elseif not vertex.edge then
				first = #out

				if near[vertex] == nil then near[vertex] = follow(vertex) end
			end
		end

		-- its triangles start at a corner that is not on the edge
		kept[i] = {}

		for k = 1, #out do
			local vertex, other = out[(first + k - 2) % #out + 1], out[(first + k - 1) % #out + 1]
			kept[i][k] = vertex

			if vertex.edge and other.edge then
				strips[#strips + 1] = {other, vertex, tuck(vertex), tuck(other)}
			end
		end
	end

	for _, strip in ipairs(strips) do
		kept[#kept + 1] = strip
	end

	local bones, indices = {}, body_skeleton.GetIndices()

	for bone, weight in pairs(head.Bones) do
		bones[#bones + 1] = {indices[bone], weight}
	end

	return kept, {vertices = vertices, near = near, bones = bones, body = head.Body}
end

-- how far the neck of a build is from the edge of the head, at each vertex of the cut: {[vertex] = {the way, that of the normal}}
local function get_gaps(joint, build)
	local ours, theirs = shape.Get(build.body).Joints.head, shape.Get(joint.body).Joints.head
	-- the head goes with the bones of who wears it
	local shift = Vec3(unpack(ours)) - Vec3(unpack(theirs))
	local gaps = {}

	for _, vertex in ipairs(joint.vertices) do
		local p, n = get_place(vertex, build)
		gaps[vertex] = {
			Vec3(unpack(vertex.edge.position)) + shift - p,
			Vec3(unpack(vertex.edge.normal)) - n,
		}
	end

	return gaps, shift
end

local WHITE = {1, 1, 1}

local function get_vertex_weights(skins, vertex)
	if vertex.shares then return skins[vertex.a] end

	local mix = vertex.mix

	if vertex.parts then
		local weights = {}

		for i, other in ipairs(mix) do
			for _, entry in ipairs(get_vertex_weights(skins, other)) do
				weights[entry[1]] = (weights[entry[1]] or 0) + entry[2] * vertex.parts[i]
			end
		end

		return limit_weights(weights)
	end

	if mix then
		local half = mix_weights(get_vertex_weights(skins, mix[1]), get_vertex_weights(skins, mix[2]), 0.5)

		if not mix[3] then return half end

		local other = mix[4] and
			mix_weights(get_vertex_weights(skins, mix[3]), get_vertex_weights(skins, mix[4]), 0.5) or
			get_vertex_weights(skins, mix[3])
		return mix_weights(half, other, mix[4] and 0.5 or 1 / 3)
	end

	if vertex.b then
		return mix_weights(skins[vertex.a], skins[vertex.b], vertex.t)
	end

	return skins[vertex.a]
end

-- joint is what join returned, for a mesh that a head is on
local function build_mesh(faces, name, build, sunk, joint, eye_bone, is_coarse)
	local builder, ids, order = MeshBuilder.New(), {}, {}
	local skins = build.skins
	local gaps, shift
	local finer

	if joint then
		gaps, shift = get_gaps(joint, build)
	elseif name == "makehuman_head" and not is_coarse then
		faces, finer = head_forms.Refine(
			faces,
			function(vertex)
				return get_place(vertex, build, sunk)
			end,
			build.placement.build
		)
	end

	local function add(vertex)
		if not ids[vertex] then
			local p, n

			if finer then
				p, n = finer[vertex][1], finer[vertex][2]
			else
				p, n = get_place(vertex, build, sunk)
			end

			local near = joint and joint.near[vertex]
			local tint = WHITE

			if vertex.edge then
				p = Vec3(unpack(vertex.edge.position)) + shift
				n = Vec3(unpack(vertex.edge.normal))
				tint = vertex.edge.tint
			elseif near then
				local a, b, from, to = gaps[near.a], gaps[near.b], near.a.edge.tint, near.b.edge.tint
				p = p + (a[1] + (b[1] - a[1]) * near.t) * near.share
				n = n + (a[2] + (b[2] - a[2]) * near.t) * near.share
				tint = {}

				for i = 1, 3 do
					tint[i] = 1 + (from[i] + (to[i] - from[i]) * near.t - 1) * near.tint
				end
			end

			p = p * shape.Scale

			if build.origin then p = p - build.origin end

			builder:SetColor(tint[1], tint[2], tint[3])
			ids[vertex] = builder:Vertex(p.x, p.y, p.z, n.x, n.y, n.z, vertex.u, vertex.v)
			order[#order + 1] = vertex
		end

		return ids[vertex]
	end

	for _, face in ipairs(faces) do
		for i = 3, #face do
			builder:Triangle(add(face[1]), add(face[i - 1]), add(face[i]))
		end
	end

	local bone_indices = ffi.new("uint8_t[?]", #order * 4)
	local bone_weights = ffi.new("float[?]", #order * 4)

	for i, vertex in ipairs(order) do
		local weights = skins[vertex.a]

		if vertex.edge then
			weights = joint.bones
		elseif vertex.b or vertex.mix then
			weights = get_vertex_weights(skins, vertex)
		elseif joint and joint.near[vertex] then
			weights = mix_weights(weights, joint.bones, joint.near[vertex].share)
		end

		if eye_bone and vertex.a then
			for index, eye in ipairs(build.eyes) do
				if vertex.a >= eye.first and vertex.a <= eye.last then
					weights = {{eye_bone + index - 1, 1}}
				end
			end
		end

		for slot, entry in ipairs(weights) do
			bone_indices[(i - 1) * 4 + slot - 1] = entry[1]
			bone_weights[(i - 1) * 4 + slot - 1] = entry[2]
		end
	end

	local polygon = builder:Build{static = true, name = name}
	polygon.Skin = {
		BoneIndices = bone_indices,
		BoneWeights = bone_weights,
		-- the head of another model has its own
		Flexes = build.flexes and
			not joint and
			body_face.GetFlexes(build, order, shape.Scale, finer) or
			{},
	}
	return polygon
end

-- the balls that the eye shader (render3d/material/eye.lua) draws all of
local function build_eyes(build, eye_bone)
	local count = (EYE_RINGS + 1) * (EYE_SEGMENTS + 1)
	local index_count = EYE_RINGS * EYE_SEGMENTS * 6
	local vertices = vertex_math.VertexType(count * #build.eyes)
	local indices = ffi.new("uint16_t[?]", index_count * #build.eyes)
	local bone_indices = ffi.new("uint8_t[?]", count * #build.eyes * 4)
	local bone_weights = ffi.new("float[?]", count * #build.eyes * 4)

	for index, info in ipairs(build.eyes) do
		local p, first = info.position * shape.Scale, (index - 1) * count

		if build.origin then p = p - build.origin end

		local size = info.iris
		local ball, _, triangles = eye.BuildSphere(
			vertex_math,
			{origin = {p.x, p.y, p.z}, forward = {1, 0, 0}, up = {0, 1, 0}},
			body_face.GetBall(info) * shape.Scale,
			EYE_RINGS,
			EYE_SEGMENTS,
			EYE_ANGLE,
			1,
			0.5,
			size,
			true
		)

		-- how the shader knows which of them it is
		for i = 0, count - 1 do
			ball[i].uv[0] = ball[i].uv[0] + (index - 1) * 2
		end

		ffi.copy(vertices + first, ball, ffi.sizeof(ball))

		for i = 0, index_count - 1 do
			indices[(index - 1) * index_count + i] = triangles[i] + first
		end

		for i = first, first + count - 1 do
			if eye_bone then
				bone_indices[i * 4], bone_weights[i * 4] = eye_bone + index - 1, 1
			else
				for slot, entry in ipairs(build.skins[info.first]) do
					bone_indices[i * 4 + slot - 1], bone_weights[i * 4 + slot - 1] = entry[1], entry[2]
				end
			end
		end
	end

	local polygon = Polygon3D.New()
	polygon:UploadVertexArray(vertices, count * #build.eyes, indices, index_count * #build.eyes, true)
	polygon:SetName("makehuman_eyes")
	polygon.Skin = {BoneIndices = bone_indices, BoneWeights = bone_weights, Flexes = {}}
	return polygon
end

-- a texture that is seen from the front, over the whole of the eye
local function map_eye(faces)
	local middle, count, seen, radius = Vec3(), 0, {}, 0

	for _, face in ipairs(faces) do
		for _, vertex in ipairs(face) do
			if not seen[vertex] then
				seen[vertex] = true
				middle, count = middle + vertex.position, count + 1
			end
		end
	end

	middle = middle / count

	for vertex in pairs(seen) do
		radius = max(radius, (vertex.position - middle):GetLength())
	end

	for vertex in pairs(seen) do
		local offset = (vertex.position - middle) / (radius * 2)
		vertex.u, vertex.v = 0.5 + offset.z, 0.5 - offset.y
	end
end

-- only what goes with the bones of the trunk and the thighs, not the arms next to it
local function widen_trunk(positions, skins, count, amount)
	local indices, is_trunk = body_skeleton.GetIndices(), {}
	local heights = TRUNK_HEIGHTS

	for name, index in pairs(indices) do
		is_trunk[index] = name:find("^Spine") or
			name == "Pelvis" or
			name:find("_Thigh$") or
			name:find("_Calf$")
	end

	for i = 0, count - 1 do
		local position, share = positions[i], 0

		for _, pair in ipairs(skins[i]) do
			if is_trunk[pair[1]] then share = share + pair[2] end
		end

		share = share * smoothstep(heights[1], heights[2], position.y) * (
				1 - smoothstep(heights[3], heights[4], position.y)
			)
		position.z = position.z * (1 + TRUNK_GROWTH * amount * share)
	end
end

local function add_cups(positions, skins, count, depth)
	local indices = body_skeleton.GetIndices()

	for i = 0, count - 1 do
		local position = positions[i]
		local up, out = position.y - CUP[1], abs(position.z) - CUP[2]
		up = up / (up > 0 and CUP_SIZE[1] or CUP_SIZE[2])
		out = out / (out < 0 and CUP_SIZE[3] or CUP_SIZE[4])
		local squared = up * up + out * out

		if squared < 1 and position.x > 0 then
			local arm = 0

			for _, pair in ipairs(skins[i]) do
				if pair[1] == indices.L_UpperArm or pair[1] == indices.R_UpperArm then
					arm = arm + pair[2]
				end
			end

			position.x = position.x + depth * (
					1 - squared
				) ^ 1.3 * (
					1 - arm
				) * smoothstep(0, 0.04, position.x)
		end
	end
end

-- where the vertices of the face are on its texture: {how far off its middle, how far down}, in pixels
function makehuman.GetFacePlaces(source)
	if not source.face_places then
		local places, box = {}, HEAD[1]

		for corner = 0, source.header.faces.body * 4 - 1 do
			local uv = source.face_uvs[corner]
			local x = source.uvs[uv] / 65535 * SOURCE_SIZE - box[1] + box[5]
			local y = (1 - source.uvs[source.header.uvs + uv] / 65535) * SOURCE_SIZE - box[2] + box[6]

			if x > 0 and y > 0 and x < box[3] and y < box[4] then
				places[source.faces[corner]] = {math.abs(HEAD_SIZE - y - 685.5), x}
			end
		end

		source.face_places = places
	end

	return source.face_places
end

-- source is what Read returned. build has body ("male" or "female"), muscle and weight, both from 0 to 1, and what a region has more or less of them,
-- such as arms_muscle, and makehuman.Sliders, all from -1 to 1. Returns the vertices as they are bound: positions and normals (Vec3, from 0) and skins (lists of {bone, weight}). They
-- are the same places on the body whatever the build is. With a face it has eyes and flexes too, see face.AddTo.
-- is_still leaves out the flexes, which take the longest
function makehuman.GetShape(source, build, is_still)
	local positions, joints, placement = get_points(source, build)
	local skins, head = fit(source, positions, joints, shape.Get(build.body), build.arms_hands or 0)
	local width, lift = max(min(build.torso_width or 0, 1), -1), get_lift(build)

	if lift > 0 then
		local depth = CUP_DEPTH + CUP_GROWTH * max(min(build.torso_breasts or 0, 1), -1)
		add_cups(positions, skins, source.header.vertices, depth * lift)
	end

	if width ~= 0 then
		widen_trunk(positions, skins, source.header.vertices, width)
	end

	local normals = get_normals(source, positions)

	if source.face then
		head_forms.Sculpt(positions, normals, makehuman.GetFacePlaces(source), build)
		head_forms.RoundLips(positions, makehuman.GetFacePlaces(source))
		head_forms.CloseLips(positions, makehuman.GetFacePlaces(source))
		normals = get_normals(source, positions)
	end

	local made = {
		body = build.body,
		positions = positions,
		skins = skins,
		normals = normals,
	}

	if source.face then
		placement.head = head
		placement.places = makehuman.GetFacePlaces(source)
		made.placement = placement
		body_face.AddTo(made, source.face, source, placement, body_skeleton.GetIndices().Head1, is_still)
	end

	return made
end

-- the faces of each mesh, made once with any build (GetShape), so that the meshes of all others have the same triangles
-- and only their vertices differ. options: is_suit(x, y, z) is above 0 where the body is covered, hidden has true for the vertices
-- that something is worn over: the faces between those are left out. head is one of heads.Get that is there instead of its own. A
-- mesh can be missing
function makehuman.GetLayout(source, build, options)
	options = options or {}
	local is_suit, head, hidden = options.is_suit, options.head, options.hidden
	local made, uv_count, corner = {}, source.header.uvs, 0

	-- the pixel of a corner of a face, on the texture of makehuman
	local function get_pixel(corner)
		local uv = source.face_uvs[corner]
		return source.uvs[uv] / 65535 * SOURCE_SIZE,
		(1 - source.uvs[uv_count + uv] / 65535) * SOURCE_SIZE
	end

	-- which of BARE a face is on, less than 0 for the left side, and 0 for none
	local function get_part(corner)
		-- the left leg is where the box of the right hand is
		local is_leg = build.positions[source.faces[corner]].y < 0.5

		for i, part in ipairs(BARE) do
			for side = 1, -1, -2 do
				local is_inside = is_leg == (part.is_leg == true)

				for k = corner, corner + 3 do
					local x, y = get_pixel(k)

					if side == -1 then x, y = part.mirror - x, y - part.down end

					x, y = x - part[1], y - part[2]
					is_inside = is_inside and x >= 0 and y >= 0 and x <= part[3] and y <= part[4]
				end

				if is_inside then return i * side end
			end
		end

		return 0
	end

	-- the one of HEAD that a face is on
	local function get_head_part(corner)
		if build.positions[source.faces[corner]].y < HEAD_LOWEST then return end

		for _, part in ipairs(HEAD) do
			local is_inside = true

			for k = corner, corner + 3 do
				local x, y = get_pixel(k)
				x, y = x - part[1], y - part[2]
				is_inside = is_inside and x > -1 and y > -1 and x < part[3] + 1 and y < part[4] + 1
			end

			if is_inside then return part end
		end
	end

	-- a place has more than one vertex where the uvs are apart
	local function get_vertex(corner, index, head_part)
		local i, uv = source.faces[corner], source.face_uvs[corner]
		local key = (i * 65536 + uv) * 16 + index + 8

		if not made[key] then
			local x, y = PLAIN.x, PLAIN.y

			if index ~= 0 and not head_part then
				local part = BARE[math.abs(index)]
				x, y = get_pixel(corner)

				if index < 0 then x, y = part.mirror - x, y - part.down end

				x, y = x - part[1] + part[5], y - part[2] + part[6]
			end

			made[key] = {
				a = i,
				position = build.positions[i],
				u = x / SKIN_WIDTH,
				v = 1 - y / SKIN_HEIGHT,
			}

			if head_part then
				x, y = get_pixel(corner)
				made[key].u = (x - head_part[1] + head_part[5]) / HEAD_SIZE
				made[key].v = 1 - (y - head_part[2] + head_part[6]) / HEAD_SIZE
			end
		end

		return made[key]
	end

	local function take(group)
		local faces, head_faces = {}, {}

		for _ = 1, source.header.faces[group] do
			local is_seen = not hidden

			for k = corner, corner + 3 do
				is_seen = is_seen or not hidden[source.faces[k]]
			end

			if is_seen then
				local head_part = group == "body" and not head and get_head_part(corner)
				local part = head_part and OF_HEAD or group == "body" and get_part(corner) or 0
				table.insert(
					head_part and head_faces or faces,
					{
						get_vertex(corner, part, head_part),
						get_vertex(corner + 1, part, head_part),
						get_vertex(corner + 2, part, head_part),
						get_vertex(corner + 3, part, head_part),
					}
				)
			end

			corner = corner + 4
		end

		return faces, head_faces
	end

	local bare, own_head = take("body")
	local covered = {}
	local joint

	if head then bare, joint = join(bare, head) end

	if is_suit then
		local covered_head
		covered, bare = split(bare, is_suit)
		covered_head, own_head = split(own_head, is_suit)
		table.add(covered, covered_head)
	end

	local eyes = take("helper-l-eye")
	local other = take("helper-r-eye")
	map_eye(eyes)
	map_eye(other)

	for _, face in ipairs(other) do
		eyes[#eyes + 1] = face
	end

	local layout = {suit = covered, skin = bare, head = own_head, eyes = head and {} or eyes}

	if source.face and not head then
		table.merge(layout, body_face.GetLayout(source.face))
	end

	return layout, joint
end

-- the meshes of a layout for a build. sunk has how far some of its vertices are pushed in, joint is the second value of GetLayout,
-- eye_bone is the index of the bone of the first eye, the head has them without it. The origin of a build is what is at 0 in the meshes,
-- in the size of the model
function makehuman.Build(layout, build, sunk, joint, eye_bone, is_coarse)
	local meshes = {}

	for name, faces in pairs(layout) do
		if name == "eyes" and faces[1] and build.eyes then
			meshes[name] = build_eyes(build, eye_bone)
		elseif faces[1] then
			meshes[name] = build_mesh(faces, "makehuman_" .. name, build, sunk, joint, eye_bone, is_coarse)
		end
	end

	return meshes
end

return makehuman
