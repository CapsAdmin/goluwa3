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

local function new_model(file, body)
	local self = setmetatable({body = body}, META)

	for key, value in pairs(file) do
		self[key] = value
	end

	local info = assert(file.header.bodies[body], "no body " .. body)
	self.pose = get_joints(info)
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
	self.unposed = ffi.new("float[?]", file.all_count * 3)
	self.anchor_shares = ffi.new("double[16]")
	-- the bones of the game are fewer
	self.bones = file.header.bones
	self.mean = ffi.new("float[?]", file.point_count * 3)
	self:GetPoints(ffi.new("double[?]", file.count), self.mean)
	return self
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

function META:GetPoints(weights, out)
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

	for point = self.mouth.first, self.mouth.last do
		out[point * 3], out[point * 3 + 1], out[point * 3 + 2] = move(point, head, 1)
	end

	for i = self.radii * 3, self.radii * 3 + 2 do
		out[i] = unposed[i]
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

-- what one of each weight does to a point, along x, y or z (axis is 0 to 2): added to out, times a share
function META:AddRow(point, axis, share, out)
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
