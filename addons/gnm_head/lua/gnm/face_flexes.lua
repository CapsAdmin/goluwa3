local ffi = require("ffi")
local eye_shader = import("goluwa/render3d/material/eye.lua")
local flex_rules = import("goluwa/render3d/animation/flex_rules.lua")
local flex_contact = import("goluwa/render3d/animation/flex_contact.lua")
local teeth_contact = import("lua/gnm/teeth_contact.lua")
local mouth_lining = import("lua/gnm/mouth_lining.lua")
local scalp_flexes = import("lua/gnm/scalp_flexes.lua")
-- the expressions of a person of GNM, as flexes that the renderer has for all characters. They have the names of ARKit, as those of the other
-- characters of the game do, so what moves the faces of those moves these. The shapes are single muscles that GNM has names for
-- (models/gnm/source/gnm_face.py of goluwa-assets), and each is there for one side
local face_flexes = {}
-- how far up or down the eyes look when their lids have followed them all the way, in radians
local LOOK_UP, LOOK_DOWN = 0.4, 0.5
-- how far up they look before lids that are raised already go along, and how much closed lids do not follow them
local LID_RAISED, LID_CLOSED = 0.15, 1
-- as far as the eyes turn up or down and to a side
local GAZE_PITCH, GAZE_YAW = math.rad(25), math.rad(35)
-- how far the lids stay off the eye as they close over it, in meters, and what counts as closing
local LID_ROOM, LID_CLOSES = 0.0004, 0.0015
-- what is deeper in the eye than this from the start is the lining behind the lids, which stays there, in meters
local LINING = {0.0008, 0.002}
-- how much further or less far than for the typical person lids go to meet
local LEAST_CLOSED, MOST_CLOSED = 0.6, 1.4
-- how far from the middle of an eye its lids are looked at for that, in meters
local LID_MIDDLE = 0.004
-- smaller moves than this are left out, in meters, and for normals
local LEAST_MOVE, LEAST_TURN = 0.00001, 0.002
-- from the least to the most of it, and what is above that is as much
local WHOLE = {0, 1, 10, 11}
-- what is there in the middle of the way only
local HALFWAY = {0, 0.5, 0.5, 1}
-- The words are those of flex_rules.lua: every line is worked out from left to right on a stack, %name is what a line before it came to, and one with $
-- or & is there for both sides. The numbers after AU are those of the facial action coding system, and the creases of the skin come from them
-- (goluwa/render3d/animation/face_map.lua)
-- The skin of a mouth only goes so far: what pulls its corners apart shares spread, and what lifts the upper lip shares lift.
-- A mouth that is wide already goes less far to a side
local UNITS = [[
wide$ = mouthSmile& mouthDimple& 0.7 * + mouthStretch& 0.7 * +
room = 1.25 jawOpen 0.45 * -
spread$ = %room %room %wide$ max /
aside = 1 %wideR %wideL + 0.15 * 0.3 min -
lift$ = 1.2 1.2 mouthUpperUp& mouthShrugUpper& + max /
AU1$ = browInnerUp& %brow_up$ 0.4 * max 1 browDown& 0.3 * - *
AU2$ = browOuterUp& %brow_up$ 0.4 * max 1 browDown& 0.3 * - *
AU4$ = browDown&
AU6$ = cheekSquint&
AU9$ = noseSneer&
AU10$ = mouthUpperUp& noseSneer& mouthSmile& + 0.4 * - 0 max
corners$ = 1.5 1.5 mouthSmile& mouthFrown& + mouthStretch& + mouthPucker& + max /
AU12$ = mouthSmile& %spread$ *
AU15$ = mouthFrown& 0.9 /
AU17$ = mouthShrugLower& mouthPress& 0.6 * max
closed$ = eyeBlink& %blink$ max 1 min
AU5$ = eyeWide& 1 %closed$ - *
lifted$ = %AU1$ %AU2$ + 0.15 * 1 %closed$ 4 * - 0 max * 1 %AU5$ - *
lips$ = 1 1 mouthPucker& mouthFunnel& + max /
AU18$ = mouthPucker& %lips$ *
AU22$ = mouthFunnel& %lips$ * 1.25 *
shut = mouthClose jawOpen min
parted = jawOpen %shut - 7 * 1 min
raised = %AU1R %AU1L + %AU2R + %AU2L + 0.25 *
]]
-- how much there is of each shape, whose name has _l or _r at the end for a line with $
-- The two squints push the same skin. Air goes out of the cheeks when the lips part
local SHAPES = [[
inner_brow_raiser$ = %AU1$
outer_brow_raiser$ = %AU2$
brow_lowerer$ = %AU4$ %brow_down$ 0.2 * max browOuterDown& 0.5 * max
cheek_raiser$ = cheekSquint&
lid_tightener$ = eyeSquint& 1 %closed$ - * 1 cheekSquint& 0.4 * - *
upper_lid_raiser$ = %AU5$ %lifted$ +
eyes_closed$ = %closed$
nose_wrinkler$ = noseSneer&
upper_lip_raiser$ = mouthUpperUp& %lift$ *
lower_lip_depressor$ = mouthLowerDown&
lip_corner_puller$ = mouthSmile& %corners$ * %spread$ *
lip_corner_depressor$ = mouthFrown& %corners$ *
lip_stretcher$ = mouthStretch& %corners$ * %spread$ *
lip_pressor$ = mouthPress&
dimpler$ = mouthDimple& %spread$ *
lip_pucker$ = mouthPucker& %lips$ *
lip_funneler_t$ = mouthFunnel& %lips$ *
lip_funneler_b$ = mouthFunnel& %lips$ *
lip_suck_t$ = mouthRollUpper mouthPress& 0.3 * + 1 min
lip_suck_b$ = mouthRollLower mouthPress& 0.3 * + 1 min
chin_raiser_b = mouthShrugLowerRight mouthShrugLowerLeft + 0.5 *
chin_raiser_t = mouthShrugUpperRight mouthShrugUpperLeft + 0.5 * %chin_raiser_b max
jaw_drop = jawOpen
lips_toward = %shut
jaw_thrust = jawForward
jaw_sideways_left = jawLeft
jaw_sideways_right = jawRight
mouth_left = mouthLeft %aside *
mouth_right = mouthRight %aside *
cheek_puff$ = cheekPuff& 1 %parted 0.8 * - *
tongue_out = tongueOut
]]
-- the same for those of scalp_flexes.lua. The muscle that lifts the brows is on the scalp and pulls it forward, and one behind the head pulls it
-- back. The ears have muscles of their own, that go along a little with those and with a smile
local SCALP_SHAPES = [[
scalp_forward = %raised 0.6 * 1 scalpBack - *
scalp_back = scalpBack
ear_back$ = earBack& scalpBack 0.5 * + mouthSmile& 0.35 * + 1 min
ear_up$ = earUp& %raised 0.3 * + 1 min
]]
local SIDES = {"R", "L"}
-- those that bring the lids over the eye, or push them against it
local OF_LIDS = {
	eyes_closed = true,
	eyes_look_down = true,
	eyes_look_up = true,
	lid_tightener = true,
	cheek_raiser = true,
	upper_lid_raiser = true,
}
-- what a push of the skin off the teeth is measured with, in meters, as normals do not turn evenly over all of the way
local PUSH_MEASURED = 0.004
local flex = flex_rules.New()
-- the shapes that move: the index of how much there is of each in Flex, its name in the file and for how much of that it is there
local ENTRIES = {}
-- the first descriptor of what pushes the skin off the teeth
local FIRST_PUSH

local function get_name(name)
	local first, last, side = name:match("^(.-)(_?[tb]?)([RL])$")

	if not side then return name end

	-- the lips have an upper and a lower half of each side
	if last == "_t" or last == "_b" then
		return first .. "_" .. side:lower() .. last:sub(2)
	end

	return first .. last .. "_" .. side:lower()
end

do
	for _, side in ipairs(SIDES) do
		for _, name in ipairs{"gaze_down", "gaze_left", "gaze_right", "brow_up", "brow_down", "blink"} do
			flex:AddDesc(name .. side)
		end
	end

	flex_rules.EachRule(UNITS, function(name, text)
		flex:AddRule(name, text)
	end)

	flex_rules.EachRule(SHAPES, function(name, text)
		table.insert(
			ENTRIES,
			{desc = flex:AddRule(name, text), shape = get_name(name), targets = WHOLE}
		)
	end)

	flex_rules.EachRule(SCALP_SHAPES, function(name, text)
		table.insert(
			ENTRIES,
			{
				desc = flex:AddRule(name, text),
				shape = get_name(name),
				targets = WHOLE,
				is_scalp = true,
			}
		)
	end)

	-- the lids follow the eyes. The rig writes how far those look up to these after the rules
	for _, side in ipairs(SIDES) do
		local on = "_" .. side:lower()
		table.insert(
			ENTRIES,
			{
				desc = flex:AddDesc("look_up" .. side),
				shape = "eyes_look_up" .. on,
				targets = {0, LOOK_UP, 10, 11},
			}
		)
		table.insert(
			ENTRIES,
			{
				desc = flex:AddDesc("look_down" .. side),
				shape = "eyes_look_down" .. on,
				targets = {-11, -10, -LOOK_DOWN, 0},
				halfway = {-LOOK_DOWN, -LOOK_DOWN / 2, -LOOK_DOWN / 2, 0},
			}
		)

		for _, way in ipairs{"left", "right"} do
			table.insert(
				ENTRIES,
				{
					desc = flex.descs["gaze_" .. way .. side],
					shape = "eyes_look_" .. way .. on,
					targets = WHOLE,
				}
			)
		end
	end

	for i = 1, teeth_contact.PushCount * 2 do
		local desc = flex:AddDesc("push" .. i)
		FIRST_PUSH = FIRST_PUSH or desc
	end
end

-- the sliders and rules that all people share
function face_flexes.GetFlex()
	return flex
end

-- how the lids of an eye follow it, for what is in Eyes of a skeleton. side is "R" or "L"
function face_flexes.GetLids(side)
	local descs = flex.descs
	local closed = descs["closed" .. side]
	return {
		upper_lid_desc = descs["look_up" .. side],
		upper_descs = {closed, descs["AU5" .. side], closed},
		upper_targets = {-LID_CLOSED, -LID_RAISED, 0},
		lower_lid_desc = descs["look_down" .. side],
		lower_descs = {closed, closed, closed},
		lower_targets = {LID_CLOSED, 0, 0},
		gaze_descs = {
			down = descs["gaze_down" .. side],
			left = descs["gaze_left" .. side],
			right = descs["gaze_right" .. side],
			brow_up = descs["brow_up" .. side],
			brow_down = descs["brow_down" .. side],
			blink = descs["blink" .. side],
			far_pitch = GAZE_PITCH,
			far_yaw = GAZE_YAW,
		},
	}
end

local function smoothstep(from, to, x)
	local t = math.max(math.min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

-- the ways of a shape as those of this model: count, points and moves
local function get_ways(model, name)
	model.turned_expressions = model.turned_expressions or {}
	local ways = model.turned_expressions[name]

	if ways then return ways end

	local from = model.expressions[name] or error("no expression " .. name)
	ways = {
		count = from.count,
		points = from.points,
		moves = ffi.new("float[?]", from.count * 3),
	}

	for i = 0, from.count * 3 - 1, 3 do
		ways.moves[i], ways.moves[i + 1], ways.moves[i + 2] = model:TurnMove(from.points[i / 3], from.moves[i], from.moves[i + 1], from.moves[i + 2])
	end

	model.turned_expressions[name] = ways
	return ways
end

-- how much of the shape that closes the lids of an eye it takes for this person until they meet
local function get_closed_share(face, index, ways)
	local model, points = face.model, face.points
	local o = (index == 1 and model.left_eye or model.right_eye) * 3
	local down = {}

	for i = 0, ways.count - 1 do
		down[ways.points[i]] = ways.moves[i * 3 + 1]
	end

	local upper, lower, way, upper_count, lower_count = 0, 0, 0, 0, 0

	for _, point in ipairs(model.lids[index].edge) do
		if math.abs(points[point * 3] - points[o]) < LID_MIDDLE then
			local height = points[point * 3 + 1] - points[o + 1]

			if (down[point] or 0) < -LID_CLOSES then
				upper, way, upper_count = upper + height, way - down[point], upper_count + 1
			else
				lower, lower_count = lower + height, lower_count + 1
			end
		end
	end

	if upper_count == 0 or lower_count == 0 then return 1 end

	local share = (upper / upper_count - lower / lower_count) / (way / upper_count)
	return math.max(math.min(share, MOST_CLOSED), LEAST_CLOSED)
end

-- the moves of a shape without what would go into the eye, and what else it takes in the middle of the way, as lids go straight and the eye is round
local function clear_eye(face, index, ways, share, iris)
	local model, points = face.model, face.points
	local o = (index == 1 and model.left_eye or model.right_eye) * 3
	local radius = points[model.radii * 3 + index - 1]
	local moves, middle = ffi.new("float[?]", ways.count * 3), ffi.new("float[?]", ways.count * 3)

	local function get_depth(x, y, z)
		if z <= 0 then return -1, 1 end

		local length = math.sqrt(x * x + y * y + z * z)
		return radius * (
				1 + eye_shader.GetCornea(math.acos(math.min(z / length, 1)), iris)
			) + LID_ROOM - length,
		length
	end

	for i = 0, ways.count * 3 - 1, 3 do
		local p = ways.points[i / 3] * 3
		local x, y, z = points[p] - points[o], points[p + 1] - points[o + 1], points[p + 2] - points[o + 2]
		local mx, my, mz = ways.moves[i] * share, ways.moves[i + 1] * share, ways.moves[i + 2] * share
		-- they can stay as deep as they are, but for what comes down over the eye
		local depth = math.max(get_depth(x, y, z), 0)
		local allowed = depth * math.max(1 - smoothstep(0, LID_CLOSES, -my), smoothstep(LINING[1], LINING[2], depth))

		local function get_push(by)
			local ax, ay, az = x + mx * by, y + my * by, z + mz * by
			local depth, length = get_depth(ax, ay, az)
			local out = math.max(depth - allowed, 0) / length
			return ax * out, ay * out, az * out
		end

		local px, py, pz = get_push(1)
		mx, my, mz = mx + px, my + py, mz + pz
		moves[i], moves[i + 1], moves[i + 2] = mx, my, mz
		middle[i], middle[i + 1], middle[i + 2] = get_push(0.5)
	end

	return moves, middle
end

-- what keeps the skin of a face in front of its teeth, and the ways of the shapes that push it
local function get_contact(face)
	local model, shapes = face.model, {}

	for _, entry in ipairs(ENTRIES) do
		local kind = entry.shape:match("^(.+)_[lr]$") or entry.shape

		if not entry.is_scalp and not OF_LIDS[kind] and not entry.shape:find("^eyes_look") then
			shapes[#shapes + 1] = {desc = entry.desc, ways = get_ways(model, entry.shape)}
		end
	end

	return teeth_contact.New(face, shapes, get_ways(model, "jaw_drop"), FIRST_PUSH)
end

-- what the skeleton of somebody has as Flex, for a face as it is now
function face_flexes.GetFlexOf(face)
	local out = {}

	for key, value in pairs(flex) do
		out[key] = value
	end

	out.contact = get_contact(face)
	local skull = scalp_flexes.GetSkull(face)
	local forward, back = scalp_flexes.GetTurns(skull)
	-- what hair on the head goes along with: around which place of the model, by how much, and the descriptors of how much there is of each
	out.scalp = {
		x = skull.z * face.model.Scale,
		y = skull.y * face.model.Scale,
		forward = forward,
		back = back,
		forward_desc = flex.descs.scalp_forward,
		back_desc = flex.descs.scalp_back,
	}
	return out
end

-- the Flexes of the skins of the meshes that show this face, one list for each. parts are those: fill (writes the vertices for face.points and
-- face.normals), vertices and count. iris is the size of that, see eyes.lua
function face_flexes.Measure(face, parts, iris)
	local model, scale = face.model, face.model.Scale
	local points, normals = face.points, face.normals
	local moved, turned = ffi.new("float[?]", model.point_count * 3),
	ffi.new("float[?]", model.point_count * 3)
	ffi.copy(moved, points, ffi.sizeof(moved))
	local out, bases, scratch = {}, {}, {}

	for i, part in ipairs(parts) do
		out[i] = {}
		bases[i], scratch[i] = ffi.new(ffi.typeof(part.vertices), part.count),
		ffi.new(ffi.typeof(part.vertices), part.count)
		part.fill(bases[i])
	end

	-- by is how much of the moves is measured, if not all
	local function add(entry, targets, ways, moves, by)
		by = by or 1

		for i = 0, ways.count - 1 do
			local p = ways.points[i] * 3

			for axis = 0, 2 do
				moved[p + axis] = points[p + axis] + moves[i * 3 + axis] * by
			end
		end

		model:GetNormals(moved, turned)
		face.points, face.normals = moved, turned

		for i, part in ipairs(parts) do
			local from, to, count = bases[i], scratch[i], 0
			part.fill(to)
			local touched = ffi.new("uint32_t[?]", part.count)

			for k = 0, part.count - 1 do
				local a, b, n, m = from[k].position, to[k].position, from[k].normal, to[k].normal

				if
					math.abs(a[0] - b[0]) + math.abs(a[1] - b[1]) + math.abs(a[2] - b[2]) > LEAST_MOVE or
					math.abs(n[0] - m[0]) + math.abs(n[1] - m[1]) + math.abs(n[2] - m[2]) > LEAST_TURN
				then
					touched[count] = k
					count = count + 1
				end
			end

			if count > 0 then
				local deltas = ffi.new("float[?]", count * 6)

				for k = 0, count - 1 do
					local a, b = from[touched[k]], to[touched[k]]
					local o = k * 6
					-- x is forward on the skeleton and z their right, see person_mesh.lua
					deltas[o] = (b.position[2] - a.position[2]) * scale
					deltas[o + 1] = (b.position[1] - a.position[1]) * scale
					deltas[o + 2] = (a.position[0] - b.position[0]) * scale
					deltas[o + 3] = b.normal[2] - a.normal[2]
					deltas[o + 4] = b.normal[1] - a.normal[1]
					deltas[o + 5] = a.normal[0] - b.normal[0]

					for c = 0, 5 do
						deltas[o + c] = deltas[o + c] / by
					end
				end

				local indices = ffi.new("uint32_t[?]", count)
				ffi.copy(indices, touched, count * 4)
				table.insert(
					out[i],
					{
						Desc = entry.desc,
						Pair = 0,
						Targets = targets,
						Count = count,
						Indices = indices,
						Deltas = deltas,
						Sides = ffi.new("uint8_t[?]", count),
					}
				)
			end
		end

		face.points, face.normals = points, normals

		for i = 0, ways.count - 1 do
			local p = ways.points[i] * 3
			moved[p], moved[p + 1], moved[p + 2] = points[p], points[p + 1], points[p + 2]
		end
	end

	local scalp, lining = scalp_flexes.GetWays(face), {}

	for _, entry in ipairs(ENTRIES) do
		local ways = entry.is_scalp and scalp[entry.shape] or get_ways(model, entry.shape)
		local kind, side = entry.shape:match("^(.+)_([lr])$")

		if OF_LIDS[kind] then
			local index = side == "l" and 1 or 2
			local share = kind == "eyes_closed" and get_closed_share(face, index, ways) or 1
			local moves, middle = clear_eye(face, index, ways, share, iris)
			add(entry, entry.targets, ways, moves)
			add(entry, entry.halfway or HALFWAY, ways, middle)
		else
			add(entry, entry.targets, mouth_lining.Keep(face, ways, lining))
		end
	end

	local _, pushes = get_contact(face)

	for i, ways in ipairs(pushes) do
		for k = 0, ways.count * 3 - 1 do
			ways.moves[k] = ways.moves[k] * flex_contact.PushSize
		end

		add(
			{desc = FIRST_PUSH + i - 1},
			WHOLE,
			ways,
			ways.moves,
			PUSH_MEASURED / flex_contact.PushSize
		)
	end

	return out
end

return face_flexes
