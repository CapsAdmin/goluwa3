local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local packed_file = import("lua/body/packed_file.lua")
local teeth = import("lua/body/teeth.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local head_reshape = import("lua/body/head_reshape.lua")
local eyes = import("lua/body/eyes.lua")
local head_forms = import("lua/body/head_forms.lua")
local eye_shader = import("goluwa/render3d/material/eye.lua")
local flex_rules = import("goluwa/render3d/animation/flex_rules.lua")
local max, min, abs = math.max, math.min, math.abs
-- what moves in the face of the makehuman bodies: its expressions, which are flexes as those of source models, its teeth and tongue,
-- and its eyes. Made by models/body/source/makehuman.py in goluwa-assets, like the body, whose vertices it goes on from: the
-- mouth has the numbers after them
local face = {}
face.Path = "models/body/makehuman_face.bin"
-- the meshes of the mouth: which parts of the file are in them
local MOUTH = {upper_teeth = "teeth", lower_teeth = "teeth", tongue = "tongue"}
-- the lids of a blink do not go further apart or together than this many times what makehuman has, where they hardly move
local LEAST_BLINK, MOST_BLINK = 0.3, 1.9
-- from what is above the edge of the upper lid to what is far from it, in meters: how far around it is moved with it
local LID_NEAR, LID_FAR = 0.004, 0.016
-- how far down a place of the lids goes when it is one that closes, in meters
local LID_CLOSES = 0.0015
-- how far off the eyeball the skin is that slides around it as the lids open
local LID_SLIDES = 0.014
-- how far the lids stay off the eye as they close over it, in meters, and how far through the blink they get a shape for that, as
-- they go straight from open to closed and the eye is round
local LID_ROOM, LID_MIDDLE = 0.0005, 0.5
-- and how much further in the middle of that, where the cornea is below them and other shapes are there as well
local LID_ROOM_MIDDLE = 0.0008
-- when a shape is there, by the amount of the expression: from the first number to the second it comes, from the third to the fourth it
-- goes
local WHOLE, MIDDLE = {0, 1, 10, 11}, {0, LID_MIDDLE, LID_MIDDLE, 1}
-- the same as the first, for what only goes along with the eyes
local GAZE = {0, 1, 10, 11}
-- what an expression moves less than this is left out, in meters
local LEAST_MOVE = 2e-5
-- how often the stretch of the skin is made even with what is around it
local STRETCH_EVEN = 2
-- the same for how far the shapes of the mouth move the middle of the lips
local LIPS_EVEN = 4
-- lips that are pressed together have the blood pushed out of them and of what is around them, as if they were stretched by this much
local PRESSED = 0.5
local ZERO = Vec3()
-- how far up the inner and the outer end of the brows go, in decimeters as the file is. Those of the people of half-life alyx go up by 13
-- to 19 millimeters at the inner end and 10 to 15 at the outer one
local BROW_RAISE = {0.165, 0.12}
-- from where to where the skin above the eye goes over into that of the brow, in millimeters above the middle of the eye
local BROW_SKIN = {9, 16}
-- the lips lie on the teeth in a smile, which they do not in makehuman: how far back its shape for both sides pulls the lower and the
-- upper one, in the middle and towards the corners, in meters. The vertices are where they meet in the middle
local LOWER_BACK, UPPER_BACK = {0.0036, 0.003}, {0.0005, 0.0024}
local UPPER_MIDDLE, LOWER_MIDDLE = 399, 678
local LIP_FRONT = 0.0045
-- the cheeks of makehuman only slide up, but there is more of them where they are pushed together, and they bulge. For each shape, how far
-- out and below the eye the middle of that is, how wide it is around it and how far it comes out, in meters
local CHEEK_BULGES = {
	mouthSmile = {out = 0.005, down = 0.038, size = 0.034, front = 0.0025},
}
-- the same for how far a smile takes the cheek up and out with it, which makehuman hardly does further up than the mouth
local CHEEK_LIFTS = {
	mouthSmile = {out = 0.026, down = 0.04, size = 0.042, up = 0.0055, aside = 0.002},
}
-- A squint of the cheek is the muscle around the eye: it draws the skin below it together, up and towards the nose, where it bunches up
-- below the outer half of the eye. That of makehuman slides all of the cheek up and out, down to the mouth, and leaves the lower lid where it is.
-- How far that goes in meters, up, in and forwards, and the share of each by how many millimeters it is below the middle of the eye and out from
-- it, as with those of half-life alyx
local SQUINT_FAR = {0.0031, 0.0022, 0.0037}
local SQUINT_DOWN = {
	{9, 1, 1, 1},
	{18, 1, 1, 1},
	{28, 0.78, 0.8, 0.68},
	{35, 0.52, 0.55, 0.4},
	{43, 0.34, 0.28, 0.18},
	{52, 0.2, 0.1, 0.06},
	{62, 0.1, 0, 0},
	{75, 0, 0, 0},
}
local SQUINT_OUT = {
	{-26, 0, 0, 0},
	{-18, 0.2, 0.2, 0},
	{-10, 0.6, 0.7, 0.05},
	{0, 1, 1, 0.5},
	{10, 0.95, 1, 0.85},
	{20, 0.65, 1, 1},
	{30, 0.2, 0.45, 0.7},
	{40, 0, 0.15, 0.25},
	{52, 0, 0, 0},
}
-- from where to where below the eye the lid goes over into the cheek, in millimeters. It is a shape of its own, as a lid that closes has to meet it
local SQUINT_LID = {6, 13}
-- Cheeks full of air. Those of makehuman swell up beside the mouth and above it but not below, and hardly next to its corners, which makes an edge
-- there. The skin goes outwards from an axis this far behind the eyes, and how far depends on the angle around that and the height from the
-- mouth, as with those of half-life alyx: {angle in degrees, share of PUFF_OUT, how far up and down that goes}, in meters
local PUFF_AXIS, PUFF_OUT = 0.06, 0.015
local PUFF = {
	{0, 0.24, 0.02, 0.03},
	{8, 0.35, 0.026, 0.034},
	{16, 0.65, 0.038, 0.046},
	{24, 0.96, 0.046, 0.054},
	{31, 1, 0.047, 0.055},
	{40, 0.82, 0.045, 0.052},
	{50, 0.5, 0.044, 0.046},
	{60, 0.24, 0.044, 0.04},
	{76, 0, 0.044, 0.04},
}
-- how much of that goes up above the mouth and down below it
local PUFF_SPREAD = 0.3
-- from which angle to which it goes over from forwards to outwards, as the mouth does not get wider
local PUFF_ASIDE = {10, 34}
-- how far from the middle of the face a shape of both sides goes over into the half of a side, in meters
local HALF = 0.007
-- how much of the shape that closes the lips over an open jaw a face at rest has, as they are a little apart in makehuman
local REST_CLOSED = 0.15
-- how far down the teeth and the tongue go from where they are in makehuman, in meters. Those would hide the upper teeth behind the lip, however
-- far it is up. The edge of the upper ones is about where the lip ends
local TEETH_DOWN = 0.0022
-- the tongue of makehuman goes from cheek to cheek. How much of its width is left, and how far up it lies, in meters
local TONGUE_WIDE, TONGUE_UP = 0.72, 0.001
-- how far up or down the eyes look when their lids have followed them all the way, in radians
local LID_FOLLOW = 0.5
-- the shape makehuman has for looking up hardly takes the upper lid along, the one for eyes that are wide open does the rest. Both are all
-- there when they look this far up
local LID_WIDE = 0.35
-- and they go on like that until this many times as far, as some faces need a part of it when they look straight ahead
local LID_MORE = 1.5
-- how far up the eyes look before lids that are raised all the way go along, in radians
local LID_RAISED = 0.15
-- and how far down they would have to look for the lids to be closed
local LID_DOWN = 1.05
-- as far as the eyes turn up or down and to a side, in radians
local GAZE_PITCH, GAZE_YAW = math.rad(25), math.rad(35)
-- how much of the shape that squints, which pushes the lower lid up, is taken back when they look all the way down
local LOWER_LID_DOWN = 0.9
-- The flexes are the shapes of makehuman, which have the names of ARKit: every one is a single thing that a face does, and none has to know
-- about another. What it takes for them to get along is in the rules below. Those that ARKit has for both sides at once but which move
-- on their own are split, as browInnerUpRight, and browOuterDown is one that it does not have. Sliders of source models become these in source_flexes.lua.
-- Each line is a rule that is worked out from left to right, on a stack. %name is what a rule before it came to, and a line with $ or &
-- is there for both sides: as R and Right, and as L and Left. The numbers after AU are those of the facial action coding system, the
-- creases of the skin come from them (goluwa/render3d/animation/face_map.lua)
-- A mouth only goes so far. What pulls its corners apart shares spread, of which there is less the further the jaw is down as the skin is
-- stretched by that already, and what lifts the upper lip shares lift
local UNITS = [[
wide$ = mouthSmile& mouthDimple& 0.7 * + mouthPress& 0.1 * + mouthStretch& 0.7 * +
room = 1.25 jawOpen 0.45 * -
spread$ = %room %room %wide$ max /
lift$ = 1.2 1.2 mouthUpperUp& mouthShrugUpper& + max /
AU1$ = browInnerUp& %brow_up$ 0.4 * max 1 browDown& 0.3 * - *
AU2$ = browOuterUp& %brow_up$ 0.4 * max 1 browDown& 0.3 * - *
AU4$ = browDown&
AU6$ = cheekSquint&
AU9$ = noseSneer&
AU10$ = mouthUpperUp& noseSneer& mouthSmile& + 0.4 * - 0 max
AU12$ = mouthSmile& %spread$ *
AU15$ = mouthFrown& 0.9 /
AU17$ = mouthShrugLower& mouthPress& 0.6 * max
closed$ = eyeBlink& %blink$ max
dropped$ = %gaze_down$ 1 %closed$ - *
AU5$ = eyeWide& 1 %closed$ - *
lifted$ = %AU1$ %AU2$ + 0.15 * 1 %closed$ 4 * - 0 max * 1 %AU5$ - *
raised$ = cheekSquint& 2 * eyeSquint& min
lips$ = 1 1 mouthPucker& mouthFunnel& + max /
AU18$ = mouthPucker& %lips$ *
AU22$ = mouthFunnel& %lips$ * 1.25 *
corners$ = 1.5 1.5 mouthSmile& mouthFrown& + mouthStretch& + mouthPucker& + max /
shut = mouthClose jawOpen min
apart = jawOpen %shut -
raise$ = mouthUpperUp& noseSneer& 0.4 * - 0 max
parted = mouthLowerDownRight mouthLowerDownLeft + %raiseR %raiseL + 0.5 * + 0.5 * %apart 0.42 / + 3 * 1 min
]]
-- how much there is of each shape, in the same way. One without a side that is made for one, with R or L after it, is only half of it.
-- lipBack is what a smile does to the lower lip, which is on the teeth then but not when those go down with the jaw,
-- and lipFront keeps it before them when it does.
-- The lower lip of makehuman goes down further than the teeth behind it when the jaw opens, so a part of mouthClose keeps it on them.
-- restOpen is none of makehuman either but takes back REST_CLOSED, which would hold the middle of the lips together when they part. All of
-- it is gone as soon as they do, or they would stay closed for a while.
-- That of makehuman for pressed lips is a smirk: it pulls the corners out and up and leaves the lips as full as they are. Pressed ones
-- are thin as they are rolled in, and the chin pushes against them.
-- The lower lip takes the upper one along when it is pushed up far, or it would go through it
-- Both squints push the same skin, so there is less of the one of the lids when that of the cheek is there
-- The air goes out of the cheeks when the lips part
local SHAPES = [[
browInnerUp$ = %AU1$
browOuterUp& = %AU2$
browInnerTuck& = %AU1$ 1 %closed$ 3 * - 0 max * 1 %gaze_down$ 2 * - 0 max *
browOuterTuck& = %AU2$ 1 %closed$ 3 * - 0 max * 1 %gaze_down$ 2 * - 0 max *
browKnit& = %AU4$ %brow_down$ 0.2 * max
browInnerDown& = %browKnit& 1 %AU1$ 0.9 * - *
browOuterDown& = %browKnit& 1 %AU2$ 0.9 * - * browOuterDown& + 1.4 min
cheekSquint& = cheekSquint&
cheekLid& = cheekSquint& 1 %closed$ - *
eyeSquint& = eyeSquint& 1 %closed$ - * %raised$ max 1 cheekSquint& 0.4 * - *
eyeWide& = %AU5$ %lifted$ +
eyeBlink& = %closed$
noseSneer& = noseSneer&
restOpen = %parted
mouthUpperUp& = mouthUpperUp& %lift$ *
mouthLowerDown& = mouthLowerDown&
mouthSmile& = mouthSmile& %corners$ * %spread$ *
lipBack& = %mouthSmile& 1 jawOpen 4 * - 0 max *
lipFront& = %mouthSmile& jawOpen 0.2 - 2 * 0 max 1 min *
mouthFrown& = mouthFrown& %corners$ *
mouthStretch& = mouthStretch& %corners$ * %spread$ *
mouthPress& = mouthPress& 0.1 * %spread$ *
mouthDimple& = mouthDimple& %spread$ *
mouthPucker$ = mouthPucker& %lips$ *
mouthFunnel$ = mouthFunnel& %lips$ *
mouthShrugLower$ = mouthShrugLower& mouthPress& 0.12 * + 1 min
mouthShrugUpper$ = mouthShrugUpper& %lift$ * mouthShrugLower& 0.5 - max
mouthRollLower$ = mouthRollLower mouthPress& 0.6 * + 1 min
mouthRollUpper$ = mouthRollUpper mouthPress& 0.55 * + 1 min
jawOpen = jawOpen
mouthClose = %shut 0.9 * jawOpen 0.1 * +
jawForward = jawForward
jawLeft = jawLeft
jawRight = jawRight
mouthLeft = mouthLeft
mouthRight = mouthRight
cheekPuff$ = cheekPuff& 1 %parted 0.8 * - *
tongueOut = tongueOut
]]
-- shapes that go through the eye when they are there together, though each of them alone does not: how much there is of each then, and
-- by which rule that is. What moves the skin back out for the first is there for the others too
local TOGETHER = {
	{
		rule = "raisedCheek& = %raised$",
		shapes = {cheekSquint = 0.5, cheekLid = 0.5, eyeSquint = 0.8},
	},
	{
		rule = "raisedSmile& = %mouthSmile& 0.8 / 1 min %raised$ min",
		shapes = {cheekSquint = 0.5, cheekLid = 0.5, eyeSquint = 0.8, mouthSmile = 0.8},
	},
	-- further than source models go
	{
		rule = "raisedFar& = cheekSquint& 2 * 1 - 0 max eyeSquint& min",
		shapes = {cheekSquint = 1, cheekLid = 1, eyeSquint = 0.6},
	},
}
local SIDES = {{"R", "Right"}, {"L", "Left"}}
-- the shapes that move: their index in the Flex of the skeleton from 0, the name in the file and which side of it is there
local EXPRESSIONS = {}
-- what a skeleton has as Flex, all have the same
local flex = flex_rules.New()

do
	local descs = flex.descs

	-- where the eyes look and how far the brows have followed them, which the rig says, as it does how far they
	-- are closed for a blink
	for _, side in ipairs(SIDES) do
		for _, name in ipairs{"gaze_down", "gaze_left", "gaze_right", "brow_up", "brow_down", "blink"} do
			face[name .. side[1]] = flex:AddDesc(name .. side[1])
		end
	end

	flex_rules.EachRule(UNITS, function(name, text)
		flex:AddRule(name, text)
	end)

	flex_rules.EachRule(SHAPES, function(name, text)
		local index = flex:AddRule(name, text)
		local both, half = name:match("^(.-%l)([RL])$")
		table.insert(EXPRESSIONS, {desc = index, name = both or name, half = half, targets = WHOLE})
	end)

	for _, info in ipairs(TOGETHER) do
		info.descs = {}

		flex_rules.EachRule(info.rule, function(name, text)
			info.descs[name:match("%u%l+$")] = flex:AddRule(name, text)
		end)
	end

	-- the lids follow the eyes. The rig writes how far those look up to these after the rules
	for _, side in ipairs(SIDES) do
		face["LookUp" .. side[1]] = flex:AddDesc("look_up" .. side[1])
		face["LookDown" .. side[1]] = flex:AddDesc("look_down" .. side[1])
		face["Closed" .. side[1]] = descs["closed" .. side[1]]
		face["Raised" .. side[1]] = descs["AU5" .. side[1]]
		table.insert(
			EXPRESSIONS,
			{
				desc = face["LookUp" .. side[1]],
				name = "eyeLookUp" .. side[2],
				targets = {0, LID_WIDE * LID_MORE, 10, 11},
				middle = {
					0,
					LID_WIDE * LID_MORE * LID_MIDDLE,
					LID_WIDE * LID_MORE * LID_MIDDLE,
					LID_WIDE * LID_MORE,
				},
				more = LID_MORE,
			}
		)
		table.insert(
			EXPRESSIONS,
			{
				desc = face["LookUp" .. side[1]],
				name = "eyeWide" .. side[2],
				targets = {0, LID_WIDE * LID_MORE, 10, 11},
				middle = {
					0,
					LID_WIDE * LID_MORE * LID_MIDDLE,
					LID_WIDE * LID_MORE * LID_MIDDLE,
					LID_WIDE * LID_MORE,
				},
				more = LID_MORE,
			}
		)
		-- they hardly go down in what makehuman has for this, those of source models do as far as the pupil
		table.insert(
			EXPRESSIONS,
			{
				desc = face["LookDown" .. side[1]],
				name = "eyeBlink" .. side[2],
				targets = {-11, -10, -LID_DOWN, 0},
				middle = {-LID_DOWN, -LID_DOWN * LID_MIDDLE, -LID_DOWN * LID_MIDDLE, 0},
			}
		)
		-- the lower lid makes room for the eye, which makehuman does not have
		table.insert(
			EXPRESSIONS,
			{
				desc = descs["dropped" .. side[1]],
				name = "eyeSquint" .. side[2],
				targets = GAZE,
				middle = MIDDLE,
				more = -LOWER_LID_DOWN,
			}
		)
		local is_left = side[1] == "L"

		for _, info in ipairs{
			{"eyeLookIn", is_left and
			"right" or
			"left"},
			{"eyeLookOut", is_left and
			"left" or
			"right"},
		} do
			table.insert(
				EXPRESSIONS,
				{
					desc = face["gaze_" .. info[2] .. side[1]],
					name = info[1] .. side[2],
					targets = GAZE,
				}
			)
		end
	end
end

function face.GetFlex()
	return flex
end

-- how the lids of an eye follow it, for what is in Eyes of a skeleton. side is "R" or "L". The more they are closed the less they do
function face.AddLids(eye, side)
	local closed = face["Closed" .. side]
	eye.upper_lid_desc = face["LookUp" .. side]
	-- lids that are raised already do not go up as far again
	eye.upper_descs = {closed, face["Raised" .. side], closed}
	eye.upper_targets = {-2 * LID_FOLLOW, -LID_RAISED, 0}
	eye.lower_lid_desc = face["LookDown" .. side]
	eye.lower_descs = {closed, closed, closed}
	eye.lower_targets = {2 * LID_FOLLOW, 0, 0}
	eye.gaze_descs = {
		down = face["gaze_down" .. side],
		left = face["gaze_left" .. side],
		right = face["gaze_right" .. side],
		brow_up = face["brow_up" .. side],
		brow_down = face["brow_down" .. side],
		blink = face["blink" .. side],
		far_pitch = GAZE_PITCH,
		far_yaw = GAZE_YAW,
	}
	return eye
end

local function smoothstep(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

-- body is the header of the file of the body
function face.Read(data, body)
	local file = packed_file.Open(data, 3)
	local header = file.Header
	assert(
		header.body_vertices == body.vertices and #header.shapes == #body.shapes,
		"the face is not for this body"
	)
	header.body_points = body.vertices + #body.joints
	local self = {
		header = header,
		positions = {},
		shapes = {},
		expressions = {},
		face_shapes = {},
	}

	for _, name in ipairs(header.bodies) do
		self.positions[name] = file:Take("int16_t", header.vertices * 3)
	end

	local face_count = 0

	for _, part in ipairs(header.parts) do
		face_count = face_count + part.faces
	end

	self.uvs = file:Take("uint16_t", header.uvs * 2)
	self.faces = file:TakeDifferences(face_count * 4)
	self.face_uvs = file:TakeDifferences(face_count * 4)

	for i, count in ipairs(header.shapes) do
		self.shapes[i] = file:TakeShape(count)
	end

	for _, info in ipairs(header.expressions) do
		self.expressions[info.name] = file:TakeShape(info.points)
	end

	for i, info in ipairs(header.faces) do
		self.face_shapes[i] = file:TakeShape(info.points)
	end

	file:Close()
	return self
end

-- adds the face of a build to the values of its body (all x, then all y, then all z), or with is_mouth to those of the mouth. weights has
-- how much there is of each weight of a shape that has one
function face.AddShape(source, build, weights, values, is_mouth)
	local header = source.header
	local first, last = 0, header.body_vertices - 1
	local stride = is_mouth and header.vertices or header.body_points

	if is_mouth then first, last = last + 1, last + header.vertices end

	local function add(shape, amount)
		local points, vectors, count = shape.points, shape.vectors, shape.count
		amount = amount * header.shape_scale

		for k = 0, count - 1 do
			local at = points[k]

			if at >= first and at <= last then
				at = at - first
				values[at] = values[at] + vectors[k] * amount
				values[stride + at] = values[stride + at] + vectors[count + k] * amount
				values[stride * 2 + at] = values[stride * 2 + at] + vectors[count * 2 + k] * amount
			end
		end
	end

	add(source.expressions.mouthClose, REST_CLOSED)

	for i, info in ipairs(header.faces) do
		if not info.body or info.body == build.body then
			local amount = max(face_shapes.Get(build, info.slider) * info.side, 0)

			if info.weight then amount = amount * weights[info.weight] end

			-- what is only there with both
			if info.second then
				amount = amount * max(face_shapes.Get(build, info.second), 0)
			end

			if amount > 0 then add(source.face_shapes[i], amount) end
		end
	end
end

-- the vertices of the mouth, in what the file is in. amounts has how much there is of each shape of the body
local function get_mouth(source, build, amounts, weights)
	local header, count = source.header, source.header.vertices
	local values, positions = ffi.new("double[?]", count * 3), source.positions[build.body]

	for i = 0, count * 3 - 1 do
		values[i] = positions[i] * header.position_scale
	end

	for i, shape in ipairs(source.shapes) do
		local amount = amounts[i] * header.shape_scale

		if amount ~= 0 then
			for k = 0, shape.count - 1 do
				for axis = 0, 2 do
					local at = count * axis + shape.points[k]
					values[at] = values[at] + shape.vectors[shape.count * axis + k] * amount
				end
			end
		end
	end

	face.AddShape(source, build, weights, values, true)
	return values
end

-- the ways an expression goes at 1, as {[vertex] = Vec3}. half is "R" or "L" for only that side of it
local function get_ways(source, name, scale, positions, half)
	local shape, ways = source.expressions[name], {}
	scale = scale * source.header.shape_scale

	for k = 0, shape.count - 1 do
		local i, share = shape.points[k], scale

		if half then
			-- their right is where z is above 0
			local z = positions[i].z
			share = scale * smoothstep(-HALF, HALF, half == "R" and z or -z)
		end

		if share > 0 then
			ways[i] = Vec3(
				shape.vectors[shape.count * 2 + k] * share,
				shape.vectors[shape.count + k] * share,
				-shape.vectors[k] * share
			)
		end
	end

	return ways
end

-- How the brows move. The shapes of makehuman that raise them pull at their two ends, with a step before the outer one, and leave
-- the forehead as it is a little above them. Both are parts of one that lifts all of the brow evenly here, and the skin above it gathers up to the hair. The one that
-- lowers them is taken apart, as somebody who is worried pulls them together and their inner ends up. A list of {vertex, how far the inner
-- and the outer part of it go up, x, y and z of the one that lowers them, how much of it is of the outer end, which way is up there} for each side, in the units of the file
local function get_brows(source, body_source)
	if source.brows then return source.brows end

	local header, out = source.header, {}
	local values, count = body_source.positions.male, body_source.point_count
	-- to millimeters
	local size, scale = body_source.header.position_scale * 100, header.shape_scale

	local function get_vectors(name)
		local shape, vectors = source.expressions[name], {}

		for k = 0, shape.count - 1 do
			vectors[shape.points[k]] = Vec3(shape.vectors[k], shape.vectors[shape.count + k], shape.vectors[shape.count * 2 + k]) * scale
		end

		return vectors
	end

	local inner = get_vectors("browInnerUp")
	-- how much of each vertex the lids take along as they open: they slide in below the skin of the brows
	out.under = {}

	for _, side in ipairs{"Left", "Right"} do
		local outer, down = get_vectors("browOuterUp" .. side), get_vectors("browDown" .. side)
		local points, middle, list = header.lids[side:lower()].edge.points, 0, {}

		for _, i in ipairs(points) do
			middle = middle + values[count + i] * size / #points
		end

		for i = 0, header.body_vertices - 1 do
			local x, up, front = values[i] * size, values[count + i] * size - middle, values[count * 2 + i] * size
			local is_side = side == "Left" and x > -8 or side == "Right" and x < 8
			x = abs(x)

			if is_side then out.under[i] = 1 - smoothstep(BROW_SKIN[1], BROW_SKIN[2], up) end

			if is_side and up > -12 and up < 80 and x < 84 and (front > 60 or down[i]) then
				-- as makehuman has it at the fold above the eye, where the skin is laid in
				local fold = (inner[i] and inner[i].y or 0) + (outer[i] and outer[i].y or 0)
				local beside = smoothstep(46, 58, x)
				-- beside the nose there is no lid, and the skin goes along further down, but not the corner of the eye
				local inside = 1 - smoothstep(13, 26, x)
				local above = smoothstep(7 - 11 * beside - 6 * inside, 14 + beside - 5 * inside, up)
				local even = (
						BROW_RAISE[1] + (
							BROW_RAISE[2] - BROW_RAISE[1]
						) * smoothstep(20, 54, x)
					) * (
						0.9 + 0.1 * smoothstep(0, 14, x)
					) * (
						1 - smoothstep(50, 88, x)
					) * (
						1 - smoothstep(18, 68, up)
					)
				local raise = max(fold * (1 - above) * 1.2 + even * above, 0)
				local share = smoothstep(12, 54, x)
				local lowered = down[i]

				if raise > 1e-5 or lowered then
					-- it slides over the skull, which goes back above the brows and beside them. What is laid in at the fold goes the same
					-- way as what lies over it
					local back = 0.1 + 0.4 * smoothstep(20, 70, up) + 0.2 * smoothstep(35, 60, x)
					list[#list + 1] = {
						i,
						raise * (
							1 - share
						),
						raise * share,
						lowered,
						share,
						Vec3(-back, 1, 0):GetNormalized(),
					}
				end
			end
		end

		out[side] = list
	end

	source.brows = out
	return out
end

local BROW_SHAPES = {
	browInnerUp = function(entry)
		return entry[6] * entry[2]
	end,
	browOuterUp = function(entry)
		return entry[6] * entry[3]
	end,
	browKnit = function(entry)
		return entry[4] and Vec3(0, 0, -entry[4].x)
	end,
	browInnerDown = function(entry)
		return entry[4] and Vec3(entry[4].z, entry[4].y, 0) * (1 - entry[5])
	end,
	browOuterDown = function(entry)
		return entry[4] and Vec3(entry[4].z, entry[4].y, 0) * entry[5]
	end,
}

-- the ways of one of those for a side of the face
local function get_brow_ways(source, body_source, name, side, scale, positions)
	local ways, shape = {}, BROW_SHAPES[name]

	for _, entry in ipairs(get_brows(source, body_source)[side]) do
		local i = entry[1]
		local way = shape(entry)

		if way then
			local z = positions[i].z
			way = way * (scale * smoothstep(-HALF, HALF, side == "Right" and z or -z))

			if way:GetLength() > 0 then ways[i] = way end
		end
	end

	return ways
end

-- adds how far back a smile pulls the upper or the lower lip to the ways of one side of it. count is how many vertices there are without
-- the mouth
local function pull_lip(positions, count, ways, side, is_lower)
	local middle = (positions[UPPER_MIDDLE] + positions[LOWER_MIDDLE]) / 2

	for i = 0, count - 1 do
		local p = positions[i]
		local up, far = p.y - middle.y, abs(p.z)

		if far < 0.036 and up > -0.024 and up < 0.018 and p.x > middle.x - 0.035 then
			local corner = smoothstep(0.006, 0.016, far)
			local lower = LOWER_BACK[1] + (LOWER_BACK[2] - LOWER_BACK[1]) * corner
			local upper = UPPER_BACK[1] + (UPPER_BACK[2] - UPPER_BACK[1]) * corner
			local share = smoothstep(-0.0008, 0.0004, up)
			local back = is_lower and lower * (1 - share) or upper * share
			back = back * smoothstep(-0.024, -0.012, up) * (
					1 - smoothstep(0.007, 0.018, up)
				) * (
					1 - smoothstep(0.024, 0.036, far)
				)
			back = back * smoothstep(-0.02, 0.02, side == "Right" and p.z or -p.z)

			if back > 0 then ways[i] = (ways[i] or ZERO) - Vec3(back, 0, 0) end
		end
	end
end

-- the lower lip and what is below it come out as far as LIP_FRONT, on one side of the face
local function push_lip(positions, count, ways, side)
	local middle = (positions[UPPER_MIDDLE] + positions[LOWER_MIDDLE]) / 2

	for i = 0, count - 1 do
		local p = positions[i]
		local up, far = p.y - middle.y, abs(p.z)

		if far < 0.036 and up > -0.04 and up < 0.0004 and p.x > middle.x - 0.035 then
			local front = LIP_FRONT * smoothstep(-0.04, -0.022, up) * (
					1 - smoothstep(-0.0008, 0.0004, up)
				) * (
					1 - smoothstep(0.014, 0.036, far)
				) * smoothstep(-0.02, 0.02, side == "Right" and p.z or -p.z)

			if front > 0 then ways[i] = (ways[i] or ZERO) + Vec3(front, 0, 0) end
		end
	end
end

-- what a column of a list is at a place, which is the first column, without a corner where one entry goes over into the next
local function get_curve(list, at, column)
	local last = #list
	at = max(at, list[1][1])

	for k = 1, last - 1 do
		local a, b = list[k], list[k + 1]

		if at < b[1] then
			local before, after = list[max(k - 1, 1)], list[min(k + 2, last)]
			local wide, t = b[1] - a[1], (at - a[1]) / (b[1] - a[1])
			-- it is flat at both ends
			local from = k > 1 and (b[column] - before[column]) / (b[1] - before[1]) * wide or 0
			local to = k < last - 1 and (after[column] - a[column]) / (after[1] - a[1]) * wide or 0
			return (
					2 * t ^ 3 - 3 * t ^ 2 + 1
				) * a[column] + (
					t ^ 3 - 2 * t ^ 2 + t
				) * from + (
					3 * t ^ 2 - 2 * t ^ 3
				) * b[column] + (
					t ^ 3 - t ^ 2
				) * to
		end
	end

	return list[last][column]
end

-- the ways of a cheek full of air, for the half of the face that is "R" or "L", see PUFF
local function get_puff_ways(eye, positions, count, half)
	local middle, ways = (positions[UPPER_MIDDLE] + positions[LOWER_MIDDLE]) / 2, {}
	local axis = eye.position.x - PUFF_AXIS

	for i = 0, count - 1 do
		local p = positions[i]
		local front, up = p.x - axis, p.y - middle.y
		local far = math.sqrt(front ^ 2 + p.z ^ 2)

		if front > 0 and abs(up) < 0.06 and far > 0.035 then
			local angle = math.deg(math.atan2(abs(p.z), front))
			local amount = PUFF_OUT * get_curve(PUFF, angle, 2) * (
					1 - smoothstep(0, get_curve(PUFF, angle, up > 0 and 3 or 4), abs(up))
				)
			-- not the throat behind the jaw
			amount = amount * smoothstep(0.035, 0.06, far) * smoothstep(-HALF, HALF, half == "R" and p.z or -p.z)

			if amount > 0 then
				local aside = p.z / far * smoothstep(PUFF_ASIDE[1], PUFF_ASIDE[2], angle)
				ways[i] = Vec3(math.sqrt(1 - aside ^ 2), PUFF_SPREAD * max(min(up / 0.02, 1), -1), aside) * amount
			end
		end
	end

	return ways
end

-- the ways of the skin below an eye that squints with the cheek, or those of the edge of the lid with is_lid, see SQUINT_FAR
local function get_squint_ways(eye, positions, count, is_lid)
	local sign, ways = eye.position.z < 0 and -1 or 1, {}

	for i = 0, count - 1 do
		local from = positions[i] - eye.position
		-- in millimeters
		local out, down = from.z * sign * 1000, -from.y * 1000

		if from.x > -0.02 and out > -26 and out < 52 and down > -8 and down < 75 then
			local beside = smoothstep(14, 22, abs(out))
			-- not the upper lid, but beside the eye there is none
			local share = smoothstep(-1 - 7 * beside, 4 + 2 * beside, down)
			local lid = (1 - smoothstep(SQUINT_LID[1], SQUINT_LID[2], down)) * (1 - beside)
			share = share * (is_lid and lid or 1 - lid)

			if share > 0 then
				local far = {}

				for k = 1, 3 do
					far[k] = SQUINT_FAR[k] * share * get_curve(SQUINT_DOWN, down, k + 1) * get_curve(SQUINT_OUT, out, k + 1)
				end

				ways[i] = Vec3(far[3], far[1], -far[2] * sign)
			end
		end
	end

	return ways
end

-- the cheek is taken up and out, see CHEEK_LIFTS
local function lift_cheek(eye, positions, count, ways, lift)
	local sign = eye.position.z < 0 and -1 or 1

	for i = 0, count - 1 do
		local from = positions[i] - eye.position
		local out, down = from.z * sign - lift.out, -from.y

		if from.x > -0.05 then
			local share = (
					1 - smoothstep(0, lift.size, math.sqrt(out ^ 2 + (down - lift.down) ^ 2))
				) * smoothstep(0.004, 0.014, down)

			if share > 0 then
				ways[i] = (ways[i] or ZERO) + Vec3(0, lift.up, lift.aside * sign) * share
			end
		end
	end
end

-- the cheek below an eye comes out, see CHEEK_BULGES
local function push_cheek(eye, positions, normals, count, ways, bulge)
	local sign = eye.position.z < 0 and -1 or 1

	for i = 0, count - 1 do
		local p = positions[i]
		local out = (p.z - eye.position.z) * sign - bulge.out
		local down = eye.position.y - p.y

		if p.x > eye.position.x - 0.03 then
			local far = math.sqrt(out ^ 2 + (down - bulge.down) ^ 2)
			-- the lids stay on the eye
			local amount = bulge.front * (
					1 - smoothstep(0, bulge.size, far)
				) * smoothstep(0.004, 0.012, down)

			if amount > 0 then ways[i] = (ways[i] or ZERO) + normals[i] * amount end
		end
	end
end

-- where the lower lid is at a place from side to side, with what the blink does to it. points goes from corner to corner
local function get_lower(points, z)
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]

		if (z - a.z) * (z - b.z) <= 0 and a.z ~= b.z then
			return a + (b - a) * ((z - a.z) / (b.z - a.z))
		end
	end

	-- beside it
	return abs(points[1].z - z) < abs(points[#points].z - z) and
		points[1] or
		points[#points]
end

-- makehuman made its blink for the face it has without a body, and on another one the lids stop too early or go through each
-- other. How far each place of the upper one goes is changed so that its edge ends on that of the lower one, and what is
-- around it goes along
local function fit_blink(lids, positions, ways)
	local ring, upper = lids.edge.points, lids.edge.upper
	local lower, fixes = {}, {}

	local function get_end(i)
		return ways[i] and positions[i] + ways[i] or positions[i]
	end

	for k = upper + 1, #ring do
		table.insert(lower, get_end(ring[k]))
	end

	table.insert(lower, get_end(ring[1]))

	for k = 2, upper do
		local i = ring[k]
		local from, way = positions[i], ways[i]

		if way and way.y < 0 then
			local share = 1

			-- the place below it changes a little as it goes further
			for _ = 1, 4 do
				local at = from + way * share
				share = max(min((get_lower(lower, at.z).y - from.y) / way.y, MOST_BLINK), LEAST_BLINK)
			end

			local at = from + way * share
			local goal = get_lower(lower, at.z)
			table.insert(
				fixes,
				{
					position = from,
					share = share,
					-- it lies on the lower one, not in front of it or behind it
					rest = goal - at,
					length = way:GetLength(),
				}
			)
		end
	end

	table.sort(fixes, function(a, b)
		return a.position.z < b.position.z
	end)

	if not fixes[1] then return end

	local is_lower = {}

	for _, name in ipairs{"edge", "inner"} do
		for k = lids[name].upper + 2, #lids[name].points do
			is_lower[lids[name].points[k]] = true
		end
	end

	for i, way in pairs(ways) do
		-- the lower lid goes up or stays
		if way.y < 0 and not is_lower[i] then
			local position = positions[i]
			local a, b, t = fixes[1], fixes[1], 0

			for k = 1, #fixes do
				if fixes[k].position.z <= position.z then
					a, b = fixes[k], fixes[k + 1] or fixes[k]
				end
			end

			if a ~= b then
				t = (position.z - a.position.z) / (b.position.z - a.position.z)
			end

			local share = a.share + (b.share - a.share) * t
			local rest = a.rest + (b.rest - a.rest) * t
			local length = a.length + (b.length - a.length) * t
			local near = 1 - smoothstep(
					LID_NEAR,
					LID_FAR,
					(position - (a.position + (b.position - a.position) * t)):GetLength()
				)
			ways[i] = way * share + rest * (near * min(way:GetLength() / max(length, 1e-6), 1))
		end
	end
end

-- how thick the lid is on the eyeball, in meters
local LID_THICK = 0.0014
-- the radius of an eyeball of usual size. The faces of the mesh are further apart on larger ones and need more room, as a share of what
-- they are larger
local USUAL_BALL, MORE_ROOM = 0.0122, 0.45

-- how far from the middle of the eye the skin on it is
local function get_lid_radius(eye)
	local ball = face.GetBall(eye)
	return ball + LID_THICK + max(ball - USUAL_BALL, 0) * MORE_ROOM
end

-- where the edge of the fold above the eye ends up when the brow is all the way up: on an arc around the eyeball, this wide to each side and
-- this high in its radius with the lid on it
local FOLD_ARC = {0.98, 0.64}
-- how far above that edge the skin still goes along with it, and how far below, in pixels of the texture, which are 0.43 mm
local FOLD_ABOVE, FOLD_BELOW, PIXEL = 18, 7, 0.00043
-- how far to the side it is evened out, in meters
local FOLD_EVEN = 0.003
-- how much further than makehuman has it that edge goes at most, up or down, in meters: there is only so much skin
local FOLD_MOST = 0.003

-- raises is a list of the ways of the shapes that raise a brow together, and is changed so that the edge of the fold gets to that arc. places
-- is where the vertices are on the texture, off the middle of the face and down it
local function steer_fold(eye, positions, places, raises)
	local radius = get_lid_radius(eye)
	local width, height = radius * FOLD_ARC[1], radius * FOLD_ARC[2]
	local above, all, off = {}, {}, {}

	for _, ways in ipairs(raises) do
		for i, way in pairs(ways) do
			local place = places[i]

			if place and place[1] > head_forms.FoldFrom - 8 and place[1] < head_forms.FoldTo then
				local line = head_forms.GetFoldLine(max(place[1], head_forms.FoldFrom))
				all[i] = (all[i] or 0) + way.y
				above[i] = line - place[2]
			end
		end
	end

	-- how much is missing at those next to the edge
	for i, raise in pairs(all) do
		local from = positions[i] - eye.position

		if abs(above[i]) < 6 and abs(from.z) < width then
			local arc = height * math.sqrt(1 - (from.z / width) ^ 2)
			off[#off + 1] = {
				from.z,
				arc + above[i] * PIXEL - from.y - raise,
				1 - abs(above[i]) / 8,
			}
		end
	end

	for i, raise in pairs(all) do
		local z = positions[i].z - eye.position.z
		local share = above[i] > 0 and
			1 - smoothstep(4, FOLD_ABOVE, above[i])
			or
			1 - smoothstep(0, FOLD_BELOW, -above[i])
		share = share * (1 - smoothstep(width * 0.8, width * 1.1, abs(z)))

		-- what hardly moves below it is next to the edge of the lid
		if above[i] < -1.5 then share = share * smoothstep(0, 0.002, raise) end

		local sum, weight = 0, 0

		for _, at in ipairs(share > 0 and off or {}) do
			local near = math.exp(-((z - at[1]) / FOLD_EVEN) ^ 2) * at[3]
			sum, weight = sum + at[2] * near, weight + near
		end

		if weight > 1e-4 and raise > 1e-5 then
			local more = max(raise + min(max(sum / weight, -FOLD_MOST), FOLD_MOST) * share, 0) / raise

			for _, ways in ipairs(raises) do
				if ways[i] then ways[i] = ways[i] * more end
			end
		end
	end
end

-- the part of a raised brow that lays the skin it pulls out of the fold on the eyeball, and which shape it goes with. It is none of
-- makehuman, and goes away as the lid closes over the eye
local TUCKS = {browInnerTuck = "browInnerUp", browOuterTuck = "browOuterUp"}
-- how far off the middle of the eyeball, seen from the front and in its radius, the skin still lies on it, and where it is that of the
-- brow again. Between those is the dent around the eyeball
local BALL_EDGE = {0.7, 1.9}
-- how much of the way to the eyeball the skin goes, which has something below it there
local TUCKED = 0.55
-- how far around it the skin is evened out as it comes out of the fold, in pixels of the texture. What hung over the lid would stay a step
-- in it
local TUCK_EVEN = 7

-- what the values of the points around a place are there, by the plane that fits them best: a list of {to the side, down, value, value},
-- which all count less the further away they are
local function fit_plane(points, u, v, reach)
	local n, su, sv, uu, uv, vv = 0, 0, 0, 0, 0, 0
	local a, b = {0, 0, 0}, {0, 0, 0}

	for _, point in ipairs(points) do
		local x, y = point[1] - u, point[2] - v
		local near = math.exp(-(x * x + y * y) / (reach * reach))

		if near > 1e-4 then
			n, su, sv = n + near, su + near * x, sv + near * y
			uu, uv, vv = uu + near * x * x, uv + near * x * y, vv + near * y * y

			for k, sums in ipairs({a, b}) do
				local value = near * point[2 + k]
				sums[1], sums[2], sums[3] = sums[1] + value, sums[2] + value * x, sums[3] + value * y
			end
		end
	end

	-- the first row of the inverse
	local c1, c2, c3 = uu * vv - uv * uv, uv * sv - su * vv, su * uv - uu * sv
	local whole = n * c1 + su * c2 + sv * c3

	-- too few around it
	if whole < 1e-3 * n * reach ^ 4 then return end

	return (a[1] * c1 + a[2] * c2 + a[3] * c3) / whole,
	(b[1] * c1 + b[2] * c2 + b[3] * c3) / whole
end

-- under is how much of a vertex is of the lid and not of the brow, places is where they are on the texture
local function tuck_lid(eye, positions, places, ways, all, under)
	local radius = get_lid_radius(eye)
	local points, skin, out = {}, {}, {}

	for i, way in pairs(all) do
		local offset = positions[i] + way - eye.position
		local off = math.sqrt(offset.y * offset.y + offset.z * offset.z) / radius

		if places[i] and offset.x > 0 and offset.y > 0 and off < BALL_EDGE[2] then
			local surface = radius * math.sqrt(1 - min(off, BALL_EDGE[1]) ^ 2)
			local share = smoothstep(0, 0.003, way.y) * smoothstep(0.2, 0.75, offset.y / (off * radius)) * (
					under[i] or
					0
				)
			local behind = max(offset.x - surface, 0) * (
					1 - smoothstep(BALL_EDGE[1], BALL_EDGE[2], off)
				) * share * TUCKED
			points[#points + 1] = {places[i][1], places[i][2], offset.x - behind, offset.y}

			if ways[i] and share > 0 then
				skin[#skin + 1] = {i, points[#points], share, offset, surface}
			end
		end
	end

	for _, at in ipairs(skin) do
		local i, point, share, offset, surface = at[1], at[2], at[3], at[4], at[5]
		local x, y = fit_plane(points, point[1], point[2], TUCK_EVEN)
		x = point[3] + ((x or point[3]) - point[3]) * share
		y = point[4] + ((y or point[4]) - point[4]) * share
		-- never into the eyeball, and as much of it as of the raise
		out[i] = Vec3(max(x, min(point[3], surface)) - offset.x, y - offset.y, 0) * (
				ways[i].y / max(all[i].y, 1e-6)
			)
	end

	return out
end

-- those that open and close the upper lid
local OF_LIDS = {eyeBlink = true, eyeWide = true, eyeLookUp = true}
-- the shapes that lift what is around the eye and would go through it
local AROUND_EYE = {
	mouthSmile = true,
	cheekSquint = true,
	cheekLid = true,
	eyeSquint = true,
	eyeBlink = true,
	eyeWide = true,
	eyeLookUp = true,
}
-- what goes a little further on one side in a random face. The mouth stays closed as far as it is, and so do the eyes
local IS_UNEVEN = {
	browInnerUp = true,
	browOuterUp = true,
	browKnit = true,
	browInnerDown = true,
	browOuterDown = true,
	noseSneer = true,
	mouthSmile = true,
	mouthFrown = true,
	mouthDimple = true,
	mouthUpperUp = true,
	mouthLowerDown = true,
}
-- how far that of makehuman reaches out of the eyeball that is drawn, on which the lids lie
local BALL_SHARE = 1.012

-- the radius of the eyeball that is drawn, without its cornea, which stands further out than that of makehuman
function face.GetBall(eye)
	return eye.reach / BALL_SHARE
end

-- moves the skin off the eye where a shape would have it in there at its end, and returns the ways for what is still in it in the
-- middle of that. What is in it from the start is never seen, and gets no further in
local function clear_eye(eye, positions, ways)
	local middle = {}
	local reach = max(eye.reach, face.GetBall(eye) * (1 + eye_shader.GetCornea(0, eye.iris))) + LID_ROOM

	local function get_depth(position)
		local offset = position - eye.position
		-- the eye turns, so all of it is as large as where it bulges. Only what is in front of it counts
		return offset.x > 0 and reach - offset:GetLength() or -1, offset
	end

	for i, way in pairs(ways) do
		local position = positions[i]
		-- the lids can stay as deep as they are, but for what comes down over the eye
		local allowed = max(get_depth(position), 0) * (1 - smoothstep(0, LID_CLOSES, -way.y))

		local function get_push(share, room)
			local depth, offset = get_depth(position + ways[i] * share)
			depth = depth + room

			if depth > allowed then return offset:GetNormalized() * (depth - allowed) end
		end

		local push = get_push(1, 0)

		if push then ways[i] = way + push end

		middle[i] = get_push(LID_MIDDLE, way.y < 0 and LID_ROOM_MIDDLE or 0)
	end

	return middle
end

-- an upper lid that opens goes back around the eyeball and in below the skin under the brow, but makehuman moves it straight up, which would
-- take it out through that skin. before has what another shape does that is there at the same time
local function slide_lid(eye, positions, ways, before)
	local radius = face.GetBall(eye)

	for i, way in pairs(ways) do
		local from = positions[i] - eye.position
		local distance = from:GetLength()
		local near = 1 - smoothstep(LID_SLIDES * 0.5, LID_SLIDES, distance - radius)

		if way.y > 0 and from.x > 0 and near > 0 then
			local to = from + way + (before and before[i] or ZERO)
			local out = to:GetLength() - distance

			if out > 0 then ways[i] = way - to:GetNormalized() * (out * near) end
		end
	end
end

local tongues = setmetatable({}, {__mode = "k"})

-- which vertices of the mouth are those of the tongue
local function get_tongue(source)
	if not tongues[source] then
		local found, corner = {}, 0

		for _, part in ipairs(source.header.parts) do
			if part.name == "tongue" then
				for k = corner, corner + part.faces * 4 - 1 do
					found[source.faces[k]] = true
				end
			end

			corner = corner + part.faces * 4
		end

		tongues[source] = found
	end

	return tongues[source]
end

-- adds the face to a shape (makehuman.GetShape): the mouth to its positions, normals and skins, eyes, and flexes, the expressions
-- as a list of {desc, ways, turns, targets}, where turns are what is added to the normals. placement has amounts, low and scale of the body
-- places (makehuman.GetFacePlaces) and the function head, which moves its head, faces are those of the body, and head_bone is the index of that.
-- is_still is without flexes
function face.AddTo(shape, source, body_source, placement, head_bone, is_still)
	local header, first = source.header, source.header.body_vertices
	local build = placement.build
	local values, count = get_mouth(source, build, placement.amounts, placement.weights), header.vertices
	local positions, normals, scale = shape.positions, shape.normals, placement.scale
	local is_tongue = get_tongue(source)

	for i = 0, count - 1 do
		positions[first + i] = placement.head(
			Vec3(
				values[count * 2 + i] * scale,
				(
						values[count + i] - placement.low
					) * scale - TEETH_DOWN + (
						is_tongue[i] and
						TONGUE_UP or
						0
					),
				-values[i] * scale * (is_tongue[i] and TONGUE_WIDE or 1)
			)
		)
		shape.skins[first + i] = {{head_bone, 1}}
	end

	-- where all of them are without head_reshape.lua and what is done to the lids below, as x, y and z
	local before, total = ffi.new("double[?]", (first + count) * 3), first + count
	shape.before = before

	for i = 0, total - 1 do
		local p = positions[i]
		before[i * 3], before[i * 3 + 1], before[i * 3 + 2] = p.x, p.y, p.z
	end

	local growth

	if head_reshape.IsNeeded(build) then
		local points = ffi.new("double[?]", total * 3)
		ffi.copy(points, before, ffi.sizeof(before))
		growth = ffi.new("double[?]", total)

		for i = 0, total - 1 do
			growth[i] = 1
		end

		head_reshape.Apply(
			head_reshape.GetPlan(body_source, shape.skins, head_bone, placement.places),
			points,
			total,
			build,
			growth
		)

		for i = 0, total - 1 do
			positions[i] = Vec3(points[i * 3], points[i * 3 + 1], points[i * 3 + 2])
		end
	end

	-- every face there is, by the vertices it has
	local body_corners = ffi.sizeof(body_source.faces) / 2
	local mouth_corners = ffi.sizeof(source.faces) / 2

	local function get_corners(corner)
		if corner < body_corners then
			local faces = body_source.faces
			return faces[corner], faces[corner + 1], faces[corner + 2], faces[corner + 3]
		end

		local faces = source.faces
		corner = corner - body_corners
		return first + faces[corner],
		first + faces[corner + 1],
		first + faces[corner + 2],
		first + faces[corner + 3]
	end

	-- the normals of the vertices of the faces that start at these corners, a set
	local function get_normals(corners, at)
		local sums = {}

		for corner in pairs(corners) do
			local a, b, c, d = get_corners(corner)
			local normal = (at(c) - at(a)):GetCross(at(d) - at(b))
			sums[a] = sums[a] and sums[a] + normal or normal
			sums[b] = sums[b] and sums[b] + normal or normal
			sums[c] = sums[c] and sums[c] + normal or normal
			sums[d] = sums[d] and sums[d] + normal or normal
		end

		for i, sum in pairs(sums) do
			sums[i] = sum:GetNormalized()
		end

		return sums
	end

	local corners_of, changed = {}, {}

	for corner = 0, body_corners + mouth_corners - 1, 4 do
		if growth or corner >= body_corners then changed[corner] = true end

		for _, i in ipairs{get_corners(corner)} do
			corners_of[i] = corners_of[i] or {}
			table.insert(corners_of[i], corner)
		end
	end

	for i, normal in pairs(get_normals(changed, function(i)
		return positions[i]
	end)) do
		normals[i] = normal
	end

	-- where the eyes are: in the middle of the balls
	shape.eyes = {}

	for index, group in ipairs{"helper-l-eye", "helper-r-eye"} do
		local corner = 0

		for _, name in ipairs{"body", "helper-l-eye", "helper-r-eye"} do
			if name == group then break end

			corner = corner + body_source.header.faces[name] * 4
		end

		local low, high = Vec3(math.huge, math.huge, math.huge), Vec3(-math.huge, -math.huge, -math.huge)

		for k = corner, corner + body_source.header.faces[group] * 4 - 1 do
			local p = positions[body_source.faces[k]]
			low = Vec3(min(low.x, p.x), min(low.y, p.y), min(low.z, p.z))
			high = Vec3(max(high.x, p.x), max(high.y, p.y), max(high.z, p.z))
		end

		shape.eyes[index] = {
			position = (low + high) / 2,
			-- from side to side, as the front of it bulges
			radius = (high.z - low.z) / 2,
			reach = 0,
			-- how large its iris is, in radii of it
			iris = eyes.GetIrisSize(build),
			first = body_source.faces[corner],
			last = body_source.faces[corner],
			-- where the lids lie on it and where their edges are, as vertices from the inner corner over the upper lid
			lids = header.lids[index == 1 and "left" or "right"],
		}
		local iris, front = header.iris[index == 1 and "left" or "right"], Vec3(0, 0, 0)

		for _, i in ipairs(iris) do
			front = front + positions[i] - shape.eyes[index].position
		end

		-- how far up the eye of makehuman looks, which its lids are for. That of the man looks down
		shape.eyes[index].looks_up = math.atan2(front.y, front.x)

		for k = corner, corner + body_source.header.faces[group] * 4 - 1 do
			local eye = shape.eyes[index]
			eye.first, eye.last = min(eye.first, body_source.faces[k]), max(eye.last, body_source.faces[k])
			eye.reach = max(eye.reach, (positions[body_source.faces[k]] - eye.position):GetLength())
		end
	end

	-- some shapes of the face have the edges of the lids a little in the eye
	for _, eye in ipairs(shape.eyes) do
		for _, i in ipairs(eye.lids.edge.points) do
			local offset = positions[i] - eye.position
			local depth = eye.reach - offset:GetLength()

			if depth > 0 then
				positions[i] = positions[i] + offset:GetNormalized() * depth
			end
		end
	end

	if is_still then return end

	shape.flexes = {}
	local ways_of = {}
	-- how much longer or shorter the edges around each vertex get, for the blood in the skin (skin_detail.lua). It is even over a few of
	-- them, as skin is
	local neighbors, lengths = {}, {}

	-- the vertices at the other ends of the edges of one
	local function get_neighbors(i)
		local found = neighbors[i]

		if found then return found end

		local is_there, length = {[i] = true}, 0
		found = {}

		for _, corner in ipairs(corners_of[i] or {}) do
			local a, b, c, d = get_corners(corner)

			for _, vertex in ipairs{a, b, c, d} do
				-- not the one across the face
				if (vertex == a or vertex == c) ~= (i == a or i == c) and not is_there[vertex] then
					is_there[vertex] = true
					found[#found + 1] = vertex
					length = length + (positions[vertex] - positions[i]):GetLengthSquared()
				end
			end
		end

		neighbors[i], lengths[i] = found, length
		return found
	end

	-- the shapes of makehuman move the middle of the lips further than what is next to it, which makes a corner there
	local function get_even(ways)
		for _ = 1, LIPS_EVEN do
			local new = {}

			for i, way in pairs(ways) do
				local place = i < header.body_vertices and placement.places[i]
				local share = place and
					smoothstep(505, 520, place[2]) * (
						1 - smoothstep(575, 595, place[2])
					) * (
						1 - smoothstep(12, 26, place[1])
					)
					or
					0

				if share > 0 then
					local around, sum = get_neighbors(i), way

					for _, k in ipairs(around) do
						sum = sum + (ways[k] or ZERO)
					end

					way = way + (sum / (#around + 1) - way) * share
				end

				new[i] = way
			end

			ways = new
		end

		return ways
	end

	local function get_stretch(ways, pressed)
		local places, stretch, most = {}, {}, 0

		for i, way in pairs(ways) do
			if i < header.body_vertices then
				places[i] = true

				for _, k in ipairs(get_neighbors(i)) do
					places[k] = true
				end

				if pressed then most = max(most, way:GetLength()) end
			end
		end

		for i in pairs(places) do
			local from, way, longer = positions[i], ways[i] or ZERO, 0

			for _, k in ipairs(get_neighbors(i)) do
				local to, other = positions[k], ways[k] or ZERO
				longer = longer + (
						to.x - from.x
					) * (
						other.x - way.x
					) + (
						to.y - from.y
					) * (
						other.y - way.y
					) + (
						to.z - from.z
					) * (
						other.z - way.z
					)
			end

			local amount = lengths[i] > 0 and max(min(longer / lengths[i], 1), -1) or 0

			if most > 0 and ways[i] then
				amount = amount + pressed * min(way:GetLength() / most * 2, 1)
			end

			stretch[i] = amount
		end

		for _ = 1, STRETCH_EVEN do
			local even = {}

			for i, amount in pairs(stretch) do
				local sum, around = amount * 2, neighbors[i]

				for _, k in ipairs(around) do
					sum = sum + (stretch[k] or 0)
				end

				even[i] = sum / (#around + 2)
			end

			stretch = even
		end

		return stretch
	end

	local function add_flex(index, ways, targets, of_lids, pressed)
		local corners = {}

		for i in pairs(ways) do
			for _, corner in ipairs(corners_of[i] or {}) do
				corners[corner] = true
			end
		end

		local moved = get_normals(corners, function(i)
			return ways[i] and positions[i] + ways[i] or positions[i]
		end)
		local turns = {}

		for i in pairs(moved) do
			-- what is next to it only turns by the faces that move
			if ways[i] then turns[i] = moved[i] - normals[i] end
		end

		table.insert(
			shape.flexes,
			{
				desc = index,
				ways = ways,
				turns = turns,
				stretch = get_stretch(ways, pressed),
				targets = targets,
				of_lids = of_lids,
			}
		)
	end

	local looked_up, raised = {}, {}

	-- the ways of the shapes that raise the brow of a side
	local function get_raised(side)
		if raised[side] then return raised[side] end

		local out, under = {}, get_brows(source, body_source).under

		for _, name in pairs(TUCKS) do
			out[name] = get_brow_ways(source, body_source, name, side, scale, positions)

			for i, way in pairs(out[name]) do
				way = way * (growth and growth[i] or 1)
				-- not back into the eye. The tuck does that, as long as the lid is open
				out[name][i] = Vec3(way.x * (1 - (under[i] or 0)), way.y, way.z)
			end
		end

		steer_fold(
			shape.eyes[side == "Left" and 1 or 2],
			positions,
			placement.places,
			{out.browInnerUp, out.browOuterUp}
		)
		raised[side] = out
		return out
	end

	for _, info in ipairs(EXPRESSIONS) do
		local ways

		if info.name == "restOpen" then
			ways = get_ways(source, "mouthClose", scale, positions)

			for i, way in pairs(ways) do
				ways[i] = way * -REST_CLOSED
			end
		elseif info.name:find("^lipBack") then
			ways = {}
			pull_lip(positions, header.body_vertices, ways, info.name:match("%u%l+$"), true)
		elseif info.name:find("^lipFront") then
			ways = {}
			push_lip(positions, header.body_vertices, ways, info.name:match("Front(%u%l+)$"))
		elseif info.name == "browInnerUp" then
			ways = get_raised(info.half == "R" and "Right" or "Left").browInnerUp
		elseif info.name:find("^browOuterUp") then
			ways = get_raised(info.name:match("%u%l+$")).browOuterUp
		elseif TUCKS[info.name:match("^(.-)%u%l+$")] then
			local name, side = info.name:match("^(.-)(%u%l+)$")
			local raised, all = get_raised(side), {}
			ways = raised[TUCKS[name]]

			for _, part in pairs(TUCKS) do
				for i, way in pairs(raised[part]) do
					all[i] = (all[i] or ZERO) + way
				end
			end

			ways = tuck_lid(
				shape.eyes[side == "Left" and 1 or 2],
				positions,
				placement.places,
				ways,
				all,
				get_brows(source, body_source).under
			)
		elseif BROW_SHAPES[info.name:match("^(.-)%u%l+$")] then
			local name, side = info.name:match("^(.-)(%u%l+)$")
			ways = get_brow_ways(source, body_source, name, side, scale, positions)
		elseif info.name == "cheekPuff" then
			ways = get_puff_ways(shape.eyes[1], positions, header.body_vertices, info.half)
		elseif info.name:find("^cheekSquint") or info.name:find("^cheekLid") then
			ways = get_squint_ways(
				shape.eyes[info.name:find("Left$") and 1 or 2],
				positions,
				header.body_vertices,
				info.name:find("^cheekLid") ~= nil
			)
		else
			ways = get_ways(source, info.name, scale * (info.more or 1), positions, info.half)
		end

		local shape_name, side = info.name:match("^(.-)(%u%l+)$")
		local middle

		if growth and not TUCKS[shape_name] and not info.name:find("^brow%u%l+Up") then
			for i, way in pairs(ways) do
				ways[i] = way * growth[i]
			end
		end

		if shape_name == "mouthSmile" then
			pull_lip(positions, header.body_vertices, ways, side, false)
		end

		if CHEEK_BULGES[shape_name] then
			push_cheek(
				shape.eyes[side == "Left" and 1 or 2],
				positions,
				normals,
				header.body_vertices,
				ways,
				CHEEK_BULGES[shape_name]
			)
		end

		if CHEEK_LIFTS[shape_name] then
			lift_cheek(
				shape.eyes[side == "Left" and 1 or 2],
				positions,
				header.body_vertices,
				ways,
				CHEEK_LIFTS[shape_name]
			)
		end

		if AROUND_EYE[shape_name] then
			if shape_name == "eyeBlink" then
				fit_blink(header.lids[side:lower()], positions, ways)
			end

			local around = shape.eyes[side == "Left" and 1 or 2]

			if shape_name == "eyeLookUp" or shape_name == "eyeWide" then
				local under = get_brows(source, body_source).under

				for i, way in pairs(ways) do
					if way.y > 0 and under[i] then ways[i] = way * under[i] end
				end
			end

			if shape_name == "eyeLookUp" then
				looked_up[side] = ways
				slide_lid(around, positions, ways)
			elseif shape_name == "eyeWide" then
				slide_lid(around, positions, ways, info.targets ~= WHOLE and looked_up[side])
			end

			middle = clear_eye(around, positions, ways)
		end

		if IS_UNEVEN[shape_name or info.name] or TUCKS[shape_name] then
			local name = TUCKS[shape_name] or shape_name or info.name

			-- the parts of one
			if name == "browKnit" or name == "browInnerDown" or name == "browOuterDown" then
				name = "browDown"
			end

			local bias = face_shapes.GetBias(build, name, info.half or side:sub(1, 1))
			local biased = {}

			for i, way in pairs(ways) do
				biased[i] = way * bias
			end

			ways = biased
		end

		if info.name:find("^mouth") or info.name == "jawOpen" or info.name == "restOpen" then
			ways = get_even(ways)
		end

		add_flex(
			info.desc,
			ways,
			info.targets,
			OF_LIDS[shape_name],
			info.name:find("^mouthRoll") and PRESSED
		)

		if TUCKS[shape_name] then
			shape.flexes[#shape.flexes].unfolds = shape.eyes[side == "Left" and 1 or 2].position.z
		end

		if shape_name == "eyeBlink" then
			-- which side of the face it closes, for the fold above the lid
			shape.flexes[#shape.flexes].closes = shape.eyes[side == "Left" and 1 or 2].position.z
		end

		if info.targets == WHOLE then ways_of[info.name] = ways end

		if middle and next(middle) and (info.middle or info.targets == WHOLE) then
			add_flex(info.desc, middle, info.middle or MIDDLE, OF_LIDS[shape_name])
		end
	end

	for index, side in ipairs{"Left", "Right"} do
		local first = {}

		for k, info in ipairs(TOGETHER) do
			local sum, out = {}, {}

			for i, way in pairs(first) do
				sum[i] = way
			end

			for name, amount in pairs(info.shapes) do
				for i, way in pairs(ways_of[name .. side]) do
					sum[i] = (sum[i] or ZERO) + way * amount
				end
			end

			local cleared = table.shallow_copy(sum)
			local middle = clear_eye(shape.eyes[index], positions, cleared)

			for i, way in pairs(cleared) do
				if way ~= sum[i] then out[i] = way - sum[i] end
			end

			if k == 1 then first = out end

			for targets, list in pairs{[WHOLE] = out, [MIDDLE] = middle} do
				if next(list) then add_flex(info.descs[side], list, targets) end
			end
		end
	end
end

-- the faces of the mouth by the mesh they are in, for makehuman.GetLayout
function face.GetLayout(source)
	local meshes, bands, made, corner = {teeth = {}, tongue = {}}, {}, {}, 0
	local uvs = source.header.uvs
	-- where they are on one body, so that the teeth are made of the same shares of them on all. Its units do not matter
	local values, count = source.positions[source.header.bodies[1]], source.header.vertices

	local function get_vertex(corner)
		local i, uv = source.faces[corner], source.face_uvs[corner]
		local key = i * 65536 + uv

		if not made[key] then
			local a = source.header.body_vertices + i
			made[key] = {
				a = a,
				position = Vec3(values[count * 2 + i], values[count + i], -values[i]),
				u = source.uvs[uv] / 65535,
				v = source.uvs[uvs + uv] / 65535,
			}
		end

		return made[key]
	end

	for _, part in ipairs(source.header.parts) do
		local faces, band = meshes[MOUTH[part.name]], {}
		bands[part.name] = band

		for i = 1, part.faces do
			band[i] = {
				get_vertex(corner),
				get_vertex(corner + 1),
				get_vertex(corner + 2),
				get_vertex(corner + 3),
			}
			faces[#faces + 1] = band[i]
			corner = corner + 4
		end
	end

	meshes.teeth = teeth.Build(bands.upper_teeth, bands.lower_teeth)
	return meshes
end

-- how much of the fold above a lid is gone when the eye is closed
local UNFOLDED = 0.85
-- the same for when the inner or the outer end of the brow above it is up
local RAISED_UNFOLDED = 0.48

-- the Flexes of the skin of a mesh. order has its vertices, as those of a layout, and scale is that of the model. finer is what
-- head_forms.Refine returned, if it is the head
function face.GetFlexes(shape, order, scale, finer)
	local out, count = {}, #order
	-- which vertices of the mesh go along with one of the shape: {index, share, index, share, ...}
	local followers = {}
	-- the same for its normals
	local turned = {}

	local function follow(index, vertex, share, is_stiff)
		if vertex.edge then return end

		-- between others (head_forms.lua)
		if vertex.mix then
			for i, other in ipairs(vertex.mix) do
				follow(
					index,
					other,
					vertex.shares and
						vertex.shares[i] or
						vertex.parts and
						share * vertex.parts[i] or
						share / #vertex.mix,
					vertex.shares ~= nil
				)
			end

			return
		end

		local function add(id, share)
			local list = followers[id]

			if not list then
				list = {}
				followers[id] = list
			end

			list[#list + 1] = index
			list[#list + 1] = share

			-- those of teeth are not made of the ones they are between
			if is_stiff then return end

			list = turned[id]

			if not list then
				list = {}
				turned[id] = list
			end

			list[#list + 1] = index
			list[#list + 1] = share
		end

		add(vertex.a, vertex.b and share * (1 - vertex.t) or share)

		if vertex.b then add(vertex.b, share * vertex.t) end
	end

	for i, vertex in ipairs(order) do
		follow(i - 1, vertex, 1)
	end

	local sums, is_touched = ffi.new("double[?]", count * 6), ffi.new("bool[?]", count)
	local stretched = ffi.new("double[?]", count)

	for _, flex in ipairs(shape.flexes) do
		local touched, found = {}, {}

		local function add(list, offset, followers)
			for id, way in pairs(list) do
				local followers = followers[id]

				if followers then
					local x, y, z = way.x, way.y, way.z

					for k = 1, #followers, 2 do
						local index, share = followers[k], followers[k + 1]

						if not is_touched[index] then
							is_touched[index] = true
							touched[#touched + 1] = index
						end

						local at = index * 6 + offset
						sums[at] = sums[at] + x * share
						sums[at + 1] = sums[at + 1] + y * share
						sums[at + 2] = sums[at + 2] + z * share
					end
				end
			end
		end

		add(flex.ways, 0, followers)
		add(flex.turns, 3, turned)

		for id, amount in pairs(flex.stretch) do
			local followers = followers[id] or {}

			for k = 1, #followers, 2 do
				if is_touched[followers[k]] then
					stretched[followers[k]] = stretched[followers[k]] + amount * followers[k + 1]
				end
			end
		end

		-- what was below the fold is pulled out of it
		if flex.unfolds and finer then
			for i, vertex in ipairs(order) do
				local place, index = finer[vertex], i - 1
				local _, above = head_forms.GetFoldPlace(vertex)

				-- further down it is what makes the edge of the lid round
				if above and place[3] and place[1].z * flex.unfolds > 0 then
					local share = RAISED_UNFOLDED * smoothstep(-5.5, -3.5, above)

					if share > 0 and not is_touched[index] then
						is_touched[index] = true
						touched[#touched + 1] = index
					end

					for k, way in ipairs{place[3], place[4] or ZERO} do
						local at = index * 6 + (k - 1) * 3
						sums[at] = sums[at] - way.x * share
						sums[at + 1] = sums[at + 1] - way.y * share
						sums[at + 2] = sums[at + 2] - way.z * share
					end
				end
			end
		end

		if flex.closes and finer then
			for i, vertex in ipairs(order) do
				local place, index = finer[vertex], i - 1

				if place[3] and place[1].z * flex.closes > 0 then
					if not is_touched[index] then
						is_touched[index] = true
						touched[#touched + 1] = index
					end

					for k, way in ipairs{place[3], place[4] or ZERO} do
						local at = index * 6 + (k - 1) * 3
						sums[at] = sums[at] - way.x * UNFOLDED
						sums[at + 1] = sums[at + 1] - way.y * UNFOLDED
						sums[at + 2] = sums[at + 2] - way.z * UNFOLDED
					end
				end
			end
		end

		table.sort(touched)

		for _, index in ipairs(touched) do
			local at = index * 6
			local way = Vec3(sums[at], sums[at + 1], sums[at + 2])

			if way:GetLength() > LEAST_MOVE then
				found[#found + 1] = {
					index,
					way * scale,
					Vec3(sums[at + 3], sums[at + 4], sums[at + 5]),
					stretched[index],
				}
			end

			is_touched[index] = false
			ffi.fill(sums + at, 48)
			stretched[index] = 0
		end

		if found[1] then
			local new = {
				Desc = flex.desc,
				-- the skin slides below the brows for these
				OfLids = flex.of_lids,
				Pair = 0,
				Targets = flex.targets,
				Count = #found,
				Indices = ffi.new("uint32_t[?]", #found),
				Deltas = ffi.new("float[?]", #found * 6),
				Sides = ffi.new("uint8_t[?]", #found),
				Wrinkles = ffi.new("float[?]", #found),
			}

			for k, entry in ipairs(found) do
				local way, turn, o = entry[2], entry[3], (k - 1) * 6
				new.Indices[k - 1] = entry[1]
				new.Wrinkles[k - 1] = entry[4]
				new.Deltas[o], new.Deltas[o + 1], new.Deltas[o + 2] = way.x, way.y, way.z
				new.Deltas[o + 3], new.Deltas[o + 4], new.Deltas[o + 5] = turn.x, turn.y, turn.z
			end

			out[#out + 1] = new
		end
	end

	return out
end

return face
