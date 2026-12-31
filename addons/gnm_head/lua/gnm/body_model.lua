local ffi = require("ffi")
local packed_file = import("lua/body/packed_file.lua")
local shape_model = import("lua/gnm/shape_model.lua")
local vfs = import("goluwa/vfs.lua")
-- whole people of GNM (https://github.com/google/GNM) who stand on the skeleton that all characters of the game share (lua/body/skeleton.lua). How long its bones
-- are is up to the body, so what is different between people here is all but that. models/gnm/source/gnm_body.py of goluwa-assets
-- makes the file and says what is in it, and gnm_pose.py there how they get onto the skeleton.
-- All weights at 0 are a typical man or woman. Meters of a person as large as people are, x is their left, y up, z forward
local body_model = {}
body_model.Path = "models/gnm/body.bin"
-- what heads have that nobody could have, as moves of the points (GetStyles): models/gnm/source/gnm_styles.lua of goluwa-assets makes it
body_model.StylesPath = "models/gnm/styles.bin"
-- the same for the muscles of a bodybuilder, by the body: gnm_muscles.lua makes it
body_model.MusclesPath = "models/gnm/muscles.bin"
-- the characters are this much of the size of a person, the same as in lua/body/shape.lua
body_model.Scale = 0.75
local JOINTS = 4
local META = table.copy(shape_model)
META.__index = META
META.Scale = body_model.Scale

local function read(data)
	local file = packed_file.Open(data, 2)
	local header = file.Header
	local points, components = header.points, header.components
	local self = {
		header = header,
		all_count = points,
		-- without the joints, which nobody sees
		point_count = points - #header.joints,
		first_joint = points - #header.joints,
		count = components,
		vertex_count = header.vertices,
		skin_count = header.skin,
		left_eye = header.skin,
		right_eye = header.skin + 1,
		radii = header.skin + 2,
		lids = header.lids,
		ears = header.ears,
		-- of the indices, those before it have the texture of the heads
		head_index_count = header.head_quads * 6,
		mean = file:Take("float", points * 3),
		scales = file:Take("float", components),
		packed = file:Take("int16_t", points * 3 * components),
		mirror = file:Take("uint16_t", points),
		joints = file:Take("uint8_t", header.skin * JOINTS),
		shares = file:Take("uint8_t", header.skin * JOINTS),
		corners = file:Take("uint16_t", header.vertices),
		skin_uvs = file:Take("float", header.vertices * 2),
		quads = file:Take("uint16_t", header.quads * 4),
	}
	shape_model.TakeFace(self, file, header)
	file:Close()
	shape_model.MakeTriangles(self, header.quads)
	return self
end

-- one after the other, as arrays of numbers
local function flatten(rows)
	local out = {}

	for _, row in ipairs(rows) do
		for _, value in ipairs(row) do
			out[#out + 1] = value
		end
	end

	return ffi.new("double[?]", #out, out)
end

-- the people in GNM hold their chin up by this much more than characters of games do, in degrees: their ears are below their eyes
local NOD = math.rad(11)

-- turns what is on the bone of the head forward around it
local function nod(info, bones)
	local c, s, middle = math.cos(NOD), math.sin(NOD), nil
	local out = {turned = {}, final = {}}

	for i, bone in ipairs(bones) do
		local turned, final = info.turned[i], info.final[i]

		if bone == "Head1" then
			middle = middle or final
			local y, z = final[2] - middle[2], final[3] - middle[3]
			final = {final[1], middle[2] + y * c - z * s, middle[3] + y * s + z * c}
			local r = turned
			turned = {r[1], r[2], r[3]}

			for k = 1, 3 do
				turned[k + 3] = r[k + 3] * c - r[k + 6] * s
				turned[k + 6] = r[k + 3] * s + r[k + 6] * c
			end
		end

		out.turned[i], out.final[i] = turned, final
	end

	return setmetatable(out, {__index = info})
end

-- The bone of the ankle is a third higher over the floor than an ankle is. A foot that reaches from there down to the floor is that much too
-- high, so what is on it is as high as it was, and the lower leg is longer instead, where it is little
local function lower_ankles(info, joints)
	local out, index = {}, {}

	for i, name in ipairs(joints) do
		index[name], out[i] = i, info.final[i]
	end

	for _, side in ipairs{"left_", "right_"} do
		local ankle, knee, heel = index[side .. "foot"], index[side .. "knee"], index[side .. "heel"]
		local from, to = info.final[knee], info.final[ankle]
		local height = info.final[heel][2] + info.fitted[ankle][2] - info.fitted[heel][2]
		-- further along the bone
		local t = (height - from[2]) / (to[2] - from[2])
		out[ankle] = {from[1] + (to[1] - from[1]) * t, height, from[3] + (to[3] - from[3]) * t}
	end

	return setmetatable({final = out}, {__index = info})
end

-- how a joint takes places onto the skeleton: turned around it, and then along with its anchors, which are the joint itself and the next ones
local function get_joints(info)
	local out = {}

	for i, anchors in ipairs(info.anchors) do
		local turned, fitted, final = info.turned[i], info.fitted[i], info.final[i]
		local joint = {
			turned = ffi.new("double[9]", turned),
			fitted = ffi.new("double[3]", fitted),
			final = ffi.new("double[3]", final),
			count = #anchors,
			anchors = ffi.new("int32_t[?]", #anchors, anchors),
			ways = flatten(info.ways[i]),
			-- from where turning puts each anchor to where it has to be
			missing = ffi.new("double[?]", #anchors * 3),
		}

		for k, anchor in ipairs(anchors) do
			local a, to = info.fitted[anchor + 1], info.final[anchor + 1]
			local x, y, z = a[1] - fitted[1], a[2] - fitted[2], a[3] - fitted[3]

			for axis = 0, 2 do
				joint.missing[(k - 1) * 3 + axis] = to[axis + 1] - final[axis + 1] - (
						turned[axis * 3 + 1] * x + turned[axis * 3 + 2] * y + turned[axis * 3 + 3] * z
					)
			end
		end

		out[i - 1] = joint
	end

	return out
end

-- how much of each anchor of a joint a place has. It is that of the person who was fitted, so that weights move a place along a line
local function get_anchor_shares(joint, places, point, out)
	local fitted, ways, others, sum = joint.fitted, joint.ways, joint.count - 1, 0
	local x = places[point * 3] - fitted[0]
	local y = places[point * 3 + 1] - fitted[1]
	local z = places[point * 3 + 2] - fitted[2]

	for k = 0, others - 1 do
		out[k + 1] = x * ways[k] + y * ways[others + k] + z * ways[others * 2 + k]
		sum = sum + out[k + 1]
	end

	out[0] = 1 - sum
end

-- how wide the rows of teeth are of what they are in GNM, at the front and from this far behind it on, in meters
local FRONT_WIDTH, BACK_WIDTH, ARCH_DEPTH = 0.97, 0.88, 0.035

-- how much of its width each point of the mouth keeps. The rows of teeth of GNM are as wide as the mouth at the back and went through its corners
-- and the cheeks, while the front teeth have about the size of real ones
local function get_mouth_widths(self)
	local first, last = self.mouth.first, self.mouth.last
	local out, front = ffi.new("float[?]", last - first + 1), -math.huge

	for point = first, last do
		front = math.max(front, self.typical[point * 3 + 2])
	end

	for point = first, last do
		local t = math.clamp((front - self.typical[point * 3 + 2]) / ARCH_DEPTH, 0, 1)
		out[point - first] = FRONT_WIDTH + (BACK_WIDTH - FRONT_WIDTH) * t * (2 - t)
	end

	return out
end

-- Cheeks are closer to the teeth on some people than on others, and come closer when the mouth opens or smiles. What they do then:
local CHEEK_POSES = {
	{},
	{jaw_drop = 0.8},
	{lip_corner_puller = 1, jaw_drop = 0.4, upper_lip_raiser = 0.6},
}
-- the teeth that can touch them, by how far behind the front ones they are, how far from a tooth its cheek is looked for up, down, forward and
-- back, and the room that is left between them, in meters
local CHEEK_FROM, CHEEK_TO, CHEEK_NEAR, CHEEK_ROOM = 0.008, 0.035, 0.004, 0.001
-- how much narrower the rows get for that at most, how much of it the front teeth get, and how evenly all places count: the least counts the most
local MOST_NARROW, NARROW_FRONT, CHEEK_SOFT = 0.16, 0.4, 0.02

-- which place of a cheek is beside which tooth: lists of teeth, cheeks and how far expressions move the cheek away from the tooth to a side
local function get_cheeks(self)
	local points, normals = ffi.new("float[?]", self.point_count * 3), ffi.new("float[?]", self.point_count * 3)
	local teeth, is_listed, front = {}, {}, -math.huge
	local out = {}

	for i = 0, self.mouth.count * 4 - 1 do
		local point = self.mouth.quads[i]

		if self.mouth.kinds[math.floor(i / 4)] == 0 and not is_listed[point] then
			is_listed[point] = true
			teeth[#teeth + 1] = point
			front = math.max(front, self.mean[point * 3 + 2])
		end
	end

	for _, pose in ipairs(CHEEK_POSES) do
		ffi.copy(points, self.mean, ffi.sizeof(points))

		for name, amount in pairs(pose) do
			for _, side in ipairs{"", "_l", "_r"} do
				local shape = self.expressions[name .. side]

				for i = 0, shape and shape.count - 1 or -1 do
					for axis = 0, 2 do
						local o = shape.points[i] * 3 + axis
						points[o] = points[o] + shape.moves[i * 3 + axis] * amount
					end
				end
			end
		end

		self:GetNormals(points, normals)
		local inner = {}

		for point = 0, self.skin_count - 1 do
			local o = point * 3

			if
				normals[o] * points[o] < 0 and
				math.abs(normals[o]) > 0.4 and
				math.abs(points[o]) < 0.05 and
				points[o + 2] > front - CHEEK_TO - CHEEK_NEAR and
				math.abs(points[o + 1] - points[teeth[1] * 3 + 1]) < 0.05
			then
				inner[#inner + 1] = point
			end
		end

		-- enough of them to know
		for i = 1, #teeth, 4 do
			local tooth = teeth[i]
			local t = tooth * 3
			local depth = front - self.mean[t + 2]

			if depth > CHEEK_FROM and depth < CHEEK_TO then
				local least, cheek = CHEEK_NEAR ^ 2

				for _, point in ipairs(inner) do
					local o = point * 3

					if points[o] * points[t] > 0 then
						local distance = (points[o + 1] - points[t + 1]) ^ 2 + (points[o + 2] - points[t + 2]) ^ 2

						if distance < least then least, cheek = distance, point end
					end
				end

				if cheek then
					local side = points[t] > 0 and 1 or -1
					out[#out + 1] = {
						tooth = tooth,
						cheek = cheek,
						side = side,
						move = ((points[cheek * 3] - self.mean[cheek * 3]) - (points[t] - self.mean[t])) * side,
					}
				end
			end
		end
	end

	return out
end

-- how much narrower the rows of teeth of somebody have to be to fit between the cheeks, 0 if they do
local function get_narrowing(self, points, middle)
	local sum, total = 0, 0

	for _, pair in ipairs(self.cheeks or {}) do
		local tooth = (points[pair.tooth * 3] - middle) * pair.side
		local cheek = (points[pair.cheek * 3] - middle) * pair.side + pair.move
		local fits = math.min((cheek - CHEEK_ROOM) / math.max(tooth, 0.001), 1)
		local weight = math.exp((1 - fits) / CHEEK_SOFT)
		sum, total = sum + (1 - fits) * weight, total + weight
	end

	return total > 0 and math.min(sum / total, MOST_NARROW) or 0
end

-- all points and joints before they are on the skeleton
local function add_shapes(self, from, weights, out)
	local packed, count = self.packed, self.count
	local scaled = ffi.new("double[?]", count)

	for k = 0, count - 1 do
		scaled[k] = weights[k] * self.scales[k]
	end

	for row = 0, self.all_count * 3 - 1 do
		local sum, o = from[row], row * count

		for k = 0, count - 1 do
			sum = sum + packed[o + k] * scaled[k]
		end

		out[row] = sum
	end

	return out
end

-- nothing is at the end of the toes that would say how long they have to be, so they get longer by as much as the foot of the typical one
-- does from the ankle to them. Feet of women looked cut short without that
local function stretch_toes(self, info, joints)
	local index = {}

	for i, name in ipairs(joints) do
		index[name] = i - 1
	end

	for _, side in ipairs{"left_", "right_"} do
		local ankle, toes = index[side .. "foot"], index[side .. "toe_base"]
		local a, b = (self.first_joint + ankle) * 3, (self.first_joint + toes) * 3
		local from, to = info.final[ankle + 1], info.final[toes + 1]
		local x, z = to[1] - from[1], to[3] - from[3]
		local length = math.sqrt(x * x + z * z)
		local own = math.sqrt((self.typical[b] - self.typical[a]) ^ 2 + (self.typical[b + 2] - self.typical[a + 2]) ^ 2)
		local more, turned = length / own - 1, self.pose[toes].turned
		x, z = x / length, z / length

		for k = 0, 2 do
			local along = (turned[k] * x + turned[6 + k] * z) * more
			turned[k], turned[6 + k] = turned[k] + along * x, turned[6 + k] + along * z
		end
	end
end

local function new_model(file, body)
	local self = setmetatable({body = body}, META)

	for key, value in pairs(file) do
		self[key] = value
	end

	local info = assert(file.header.bodies[body], "no body " .. body)
	self.fitted = add_shapes(
		self,
		file.mean,
		ffi.new("double[?]", file.count, info.weights),
		ffi.new("float[?]", file.all_count * 3)
	)
	self.typical = add_shapes(
		self,
		file.mean,
		ffi.new("double[?]", file.count, info.typical),
		ffi.new("float[?]", file.all_count * 3)
	)
	self.pose = get_joints(nod(lower_ankles(info, file.header.joints), file.header.bones))
	stretch_toes(self, info, file.header.joints)
	self.mouth_widths = get_mouth_widths(self)
	self.unposed = ffi.new("float[?]", file.all_count * 3)
	self.anchor_shares = ffi.new("double[16]")
	-- the bones of the game are fewer
	self.bones = file.header.bones
	self.mean = ffi.new("float[?]", file.point_count * 3)
	self:GetPoints(ffi.new("double[?]", file.count), self.mean)
	self.cheeks = get_cheeks(self)
	self:GetPoints(ffi.new("double[?]", file.count), self.mean)
	return self
end

local styles

-- by name, "masculine" and "feminine" for heads, "male" and "female" for muscles: how far each of some points moves, on the skeleton and also for the eyeballs and their radii. They fit any person
function body_model.GetStyles()
	if styles then return styles end

	styles = {}

	for _, path in ipairs{body_model.StylesPath, body_model.MusclesPath} do
		local file = packed_file.Open(assert(vfs.Read(path)), 1)

		for _, info in ipairs(file.Header.styles) do
			styles[info.name] = {
				count = info.points,
				scale = info.scale,
				points = file:Take("uint16_t", info.points),
				moves = file:Take("int16_t", info.points * 3),
			}
		end

		file:Close()
	end

	return styles
end

local function add_styles(points, amounts)
	for name, amount in pairs(amounts) do
		local style = body_model.GetStyles()[name]

		if style and amount ~= 0 then
			local by = style.scale * amount

			for i = 0, style.count - 1 do
				local o = style.points[i] * 3
				points[o] = points[o] + style.moves[i * 3] * by
				points[o + 1] = points[o + 1] + style.moves[i * 3 + 1] * by
				points[o + 2] = points[o + 2] + style.moves[i * 3 + 2] * by
			end
		end
	end
end

-- how far under the eyes both sides stop being made the same: under the chin
local NECK_FROM, NECK_TO = 0.12, 0.155

-- how much of it each point takes part in that
local function get_even_shares(self)
	if not self.even_shares then
		local shares, mean = ffi.new("float[?]", self.point_count), self.mean

		for point = 0, self.point_count - 1 do
			local under = mean[self.left_eye * 3 + 1] - mean[point * 3 + 1]
			local t = math.clamp((under - NECK_FROM) / (NECK_TO - NECK_FROM), 0, 1)
			shares[point] = point >= self.skin_count and 1 or 1 - t * t * (3 - 2 * t)
		end

		self.even_shares = shares
	end

	return self.even_shares
end

-- brings the points from first to last this much closer to what is the same on both sides
local function make_even(self, points, amount, first, last)
	local shares, mirror = get_even_shares(self), self.mirror

	for point = first, last do
		local other = mirror[point]
		local share = shares[point] * amount

		if point == self.radii then
			local o = point * 3
			local off = (points[o + 1] - points[o]) / 2 * share
			points[o], points[o + 1] = points[o] + off, points[o + 1] - off
		elseif other >= point and share > 0 then
			local a, b = point * 3, other * 3
			local x = (points[a] + points[b]) / 2 * share
			local y, z = (points[b + 1] - points[a + 1]) / 2 * share, (points[b + 2] - points[a + 2]) / 2 * share
			points[a], points[a + 1], points[a + 2] = points[a] - x, points[a + 1] + y, points[a + 2] + z

			if other ~= point then
				points[b], points[b + 1], points[b + 2] = points[b] - x, points[b + 1] - y, points[b + 2] - z
			end
		end
	end
end

local loaded
local models = {}

function body_model.IsAvailable()
	return loaded ~= nil or vfs.IsFile(body_model.Path)
end

-- the model of a "male" or "female" body, which has to be there (IsAvailable)
function body_model.Get(body)
	if not models[body] then
		loaded = loaded or read(assert(vfs.Read(body_model.Path)))
		models[body] = new_model(loaded, body)
	end

	return models[body]
end

-- style has how much there is of each of GetStyles, and `even`, how much both sides of the head are made the same, or is nil
function META:GetPoints(weights, out, style)
	local unposed, first = add_shapes(self, self.typical, weights, self.unposed), self.first_joint * 3
	local joints, shares, pose, anchor_shares = self.joints, self.shares, self.pose, self.anchor_shares

	-- by how much each joint is not where that of the fitted person is
	for i = first, self.all_count * 3 - 1 do
		unposed[i] = unposed[i] - self.fitted[i]
	end

	local function move(point, joint_index, share)
		local joint, o = pose[joint_index], point * 3
		get_anchor_shares(joint, self.fitted, point, anchor_shares)
		local x, y, z = unposed[o] - joint.fitted[0],
		unposed[o + 1] - joint.fitted[1],
		unposed[o + 2] - joint.fitted[2]
		local mx, my, mz = joint.final[0], joint.final[1], joint.final[2]

		for k = 0, joint.count - 1 do
			local by, a = anchor_shares[k], first + joint.anchors[k] * 3
			x, y, z = x - unposed[a] * by, y - unposed[a + 1] * by, z - unposed[a + 2] * by
			mx, my, mz = mx + joint.missing[k * 3] * by,
			my + joint.missing[k * 3 + 1] * by,
			mz + joint.missing[k * 3 + 2] * by
		end

		local r = joint.turned
		return (r[0] * x + r[1] * y + r[2] * z + mx) * share,
		(r[3] * x + r[4] * y + r[5] * z + my) * share,
		(r[6] * x + r[7] * y + r[8] * z + mz) * share
	end

	for point = 0, self.skin_count - 1 do
		local x, y, z = 0, 0, 0

		for k = point * JOINTS, point * JOINTS + JOINTS - 1 do
			if shares[k] == 0 then break end

			local mx, my, mz = move(point, joints[k], shares[k] / 255)
			x, y, z = x + mx, y + my, z + mz
		end

		out[point * 3], out[point * 3 + 1], out[point * 3 + 2] = x, y, z
	end

	local head = self:GetHeadJoint()

	for _, eye in ipairs{self.left_eye, self.right_eye} do
		out[eye * 3], out[eye * 3 + 1], out[eye * 3 + 2] = move(eye, head, 1)
	end

	for i = self.radii * 3, self.radii * 3 + 2 do
		out[i] = unposed[i]
	end

	-- the teeth go by the cheeks
	local even = style and style.even or 0

	if even > 0 then make_even(self, out, even, 0, self.radii) end

	if style then add_styles(out, style) end

	local first_tooth, last_tooth, middle = self.mouth.first, self.mouth.last, 0

	for point = first_tooth, last_tooth do
		out[point * 3], out[point * 3 + 1], out[point * 3 + 2] = move(point, head, 1)
	end

	if even > 0 then make_even(self, out, even, first_tooth, last_tooth) end

	for point = first_tooth, last_tooth do
		middle = middle + out[point * 3] / (last_tooth - first_tooth + 1)
	end

	for point = first_tooth, last_tooth do
		out[point * 3] = middle + (out[point * 3] - middle) * self.mouth_widths[point - first_tooth]
	end

	local narrow = get_narrowing(self, out, middle)

	if narrow > 0 then
		for point = first_tooth, last_tooth do
			-- 0 at the front and 1 at the back
			local back = (
					FRONT_WIDTH - self.mouth_widths[point - first_tooth]
				) / (
					FRONT_WIDTH - BACK_WIDTH
				)
			out[point * 3] = middle + (
					out[point * 3] - middle
				) * (
					1 - narrow * (
						NARROW_FRONT + (
							1 - NARROW_FRONT
						) * back
					)
				)
		end
	end

	return out
end

function META:GetHeadJoint()
	if not self.head_joint then
		for i, bone in ipairs(self.bones) do
			if bone == "Head1" then
				self.head_joint = i - 1

				break
			end
		end
	end

	return self.head_joint
end

-- what one of each weight does to a point, along x, y or z (axis is 0 to 2): added to out, times a share. even is that of the style it has, if any
function META:AddRow(point, axis, share, out, even)
	local by = even and
		even > 0 and
		point ~= self.radii and
		get_even_shares(self)[point] * even / 2 or
		0

	if by > 0 then
		self:AddRow(self.mirror[point], axis, share * by * (axis == 0 and -1 or 1), out)
		share = share * (1 - by)
	end

	local count, packed, scales, first = self.count, self.packed, self.scales, self.first_joint

	local function add(from, turned, by)
		for along = 0, 2 do
			local size, o = turned[axis * 3 + along] * by, (from * 3 + along) * count

			for k = 0, count - 1 do
				out[k] = out[k] + packed[o + k] * scales[k] * size
			end
		end
	end

	if point == self.radii then
		for k = 0, count - 1 do
			out[k] = out[k] + packed[(point * 3 + axis) * count + k] * scales[k] * share
		end

		return
	end

	local anchor_shares, is_eye = self.anchor_shares, point >= self.skin_count

	for slot = 0, is_eye and 0 or JOINTS - 1 do
		local joint = self.pose[is_eye and self:GetHeadJoint() or self.joints[point * JOINTS + slot]]
		local by = is_eye and share or self.shares[point * JOINTS + slot] / 255 * share

		if by == 0 then break end

		get_anchor_shares(joint, self.fitted, point, anchor_shares)
		add(point, joint.turned, by)

		for k = 0, joint.count - 1 do
			add(first + joint.anchors[k], joint.turned, -by * anchor_shares[k])
		end
	end
end

-- how something at a point moves on the skeleton when it does so in the file
function META:TurnMove(point, x, y, z)
	local is_skin, tx, ty, tz = point < self.skin_count, 0, 0, 0

	for slot = 0, is_skin and JOINTS - 1 or 0 do
		local o = point * JOINTS + slot
		local share = is_skin and self.shares[o] / 255 or 1

		if share == 0 then break end

		local r = self.pose[is_skin and self.joints[o] or self:GetHeadJoint()].turned
		tx = tx + (r[0] * x + r[1] * y + r[2] * z) * share
		ty = ty + (r[3] * x + r[4] * y + r[5] * z) * share
		tz = tz + (r[6] * x + r[7] * y + r[8] * z) * share
	end

	return tx, ty, tz
end

-- the bones of each vertex as the renderer has them, by the names of a skeleton (GetIndices of lua/body/skeleton.lua)
function META:GetSkin(corners, count, indices)
	local bones, weights = ffi.new("uint8_t[?]", count * 4), ffi.new("float[?]", count * 4)

	for i = 0, count - 1 do
		local used = 0

		for k = corners[i] * JOINTS, corners[i] * JOINTS + JOINTS - 1 do
			if self.shares[k] > 0 then
				local bone, slot = indices[self.bones[self.joints[k] + 1]], used

				-- two joints can be the same bone, as the tip of a finger and its last joint
				for other = 0, used - 1 do
					if bones[i * 4 + other] == bone then slot = other end
				end

				bones[i * 4 + slot] = bone
				weights[i * 4 + slot] = weights[i * 4 + slot] + self.shares[k] / 255
				used = math.max(used, slot + 1)
			end
		end
	end

	return {BoneIndices = bones, BoneWeights = weights, Flexes = {}}
end

return body_model
