local ffi = require("ffi")
local skinning = import("goluwa/render3d/animation/skinning.lua")
local Cloth = import("goluwa/render3d/animation/cloth.lua")
local WornSheets = import("goluwa/render3d/animation/worn_sheet.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Quat = import("goluwa/structs/quat.lua")
local pose_version = import("goluwa/entities/pose_version.lua")
local max, min = math.max, math.min
local Rig = {}
Rig.__index = Rig
-- a flex is there from the first of its four targets on, all of it from the second to the third, and nothing of it from the last on
local ramps = setmetatable({}, {__mode = "k"})

local function get_ramps(flexes)
	local found = ramps[flexes]

	if found then return found end

	local count = #flexes
	found = {
		count = count,
		first = ffi.new("int32_t[?]", count),
		second = ffi.new("int32_t[?]", count),
		from = ffi.new("double[?]", count),
		rise = ffi.new("double[?]", count),
		to = ffi.new("double[?]", count),
		fall = ffi.new("double[?]", count),
	}

	for i, flex in ipairs(flexes) do
		local t = flex.Targets
		found.first[i - 1] = flex.Desc
		found.second[i - 1] = flex.Pair ~= 0 and flex.Pair or flex.Desc
		found.from[i - 1], found.to[i - 1] = t[1], t[4]
		-- a step where two are the same
		found.rise[i - 1] = t[2] > t[1] and 1 / (t[2] - t[1]) or 1e30
		found.fall[i - 1] = t[4] > t[3] and 1 / (t[4] - t[3]) or 1e30
	end

	ramps[flexes] = found
	return found
end

-- how much there is of each flex of a skin, two for each. Returns if there is any
local function write_weights(list, descriptors, scale, weights, offset)
	local first, second, from, rise, to, fall = list.first, list.second, list.from, list.rise, list.to, list.fall
	local sum = 0

	for i = 0, list.count - 1 do
		local a, b = descriptors[first[i]], descriptors[second[i]]
		a = max(min((a - from[i]) * rise[i], (to[i] - a) * fall[i], 1), 0)
		b = max(min((b - from[i]) * rise[i], (to[i] - b) * fall[i], 1), 0)
		weights[offset + i * 2] = a * scale
		weights[offset + i * 2 + 1] = b * scale
		sum = sum + a + b
	end

	return sum > 0
end

local function lid_position(descriptors, descs, targets, pitch)
	return pitch + descriptors[descs[1]] * targets[1] + descriptors[descs[2]] * targets[2] + descriptors[descs[3]] * targets[3]
end

local function write_matrix(m, out, o)
	out[o], out[o + 1], out[o + 2], out[o + 3] = m.m00, m.m10, m.m20, m.m30
	out[o + 4], out[o + 5], out[o + 6], out[o + 7] = m.m01, m.m11, m.m21, m.m31
	out[o + 8], out[o + 9], out[o + 10], out[o + 11] = m.m02, m.m12, m.m22, m.m32
end

function Rig.New(skeleton, parts)
	local self = setmetatable({}, Rig)
	self.skeleton = skeleton
	self.pose = skeleton:NewPose()
	self.matrices = skeleton:CreateMatrices()
	self.world = skeleton:CreateMatrices()
	self.overrides = skeleton:CreateBoneOverrides()
	self.bone_indices = {}
	self.version = 0
	-- something is to be computed again, and whether the bones are too: a face can move without them
	self.dirty = true
	self.bones_dirty = true
	-- how often the bones were computed, and how often they were said to be somewhere else
	self.bones_version = 0
	self.changes = 0
	self.needs_skin = false
	self.removed = false
	self.snap = 0

	for i, name in ipairs(skeleton.BoneNames) do
		self.bone_indices[name:lower()] = i - 1
	end

	self.skinned = {}
	self.cloth = skeleton.Cloth and Cloth.New(skeleton)
	self.sheets = WornSheets.New(parts)
	local weight_count = 0

	for _, part in ipairs(parts) do
		local count = part.vertex_buffer:GetVertexCount()
		local slopes = skinning.GetSlopeBuffer(part.skin, count)
		local sheet = self.sheets and skinning.GetSheetBuffer(part.skin)
		local skinned = {
			vertex_buffer = part.vertex_buffer,
			bind_vertex_buffer = part.bind_vertex_buffer,
			count = count,
			bind_address = part.bind_vertex_buffer:GetBuffer():GetDeviceAddress(),
			destination_address = part.vertex_buffer:GetBuffer():GetDeviceAddress(),
			previous_address = part.vertex_buffer.previous_positions:GetDeviceAddress(),
			bones_address = skinning.GetBoneBuffer(part.skin, count):GetDeviceAddress(),
			slopes_address = slopes and slopes:GetDeviceAddress(),
			sheet = sheet and part.skin.Sheet.Id,
			sheet_vertices = sheet and sheet:GetDeviceAddress(),
			skin = part.skin,
		}
		local morph = skeleton.Flex and skinning.GetMorphData(part.skin, count)

		if morph then
			skinned.morph = morph
			skinned.morph_active = false
			skinned.weight_offset = weight_count
			weight_count = weight_count + morph.entry_count * 2
		end

		self.skinned[#self.skinned + 1] = skinned
	end

	self.morph_weights = ffi.new("float[?]", math.max(weight_count, 1))
	self.morph_weight_count = weight_count
	local flex = skeleton.Flex

	if flex then
		self.flex_indices = {}
		self.flex_controllers = ffi.new("float[?]", #flex.ControllerNames)
		self.flex_descriptors = ffi.new("float[?]", flex.DescCount)

		for i, name in ipairs(flex.ControllerNames) do
			self.flex_indices[name] = i - 1
		end

		self.flex_dirty = true
	end

	self.flex_scale = 1
	self.eye_pitch = {}
	-- what of the gaze the rules of the flexes start from, by descriptor
	self.flex_inputs = {}
	local eyes = skeleton.Eyes

	-- how the lids are lifted by the cornea that is below them (skinning.lua)
	if eyes and eyes[2] and not eyes[3] and eyes[1].cornea and eyes[2].cornea then
		self.eye_floats = ffi.new("float[?]", skinning.EYE_FLOATS)

		for index, eye in ipairs(eyes) do
			local o = (index - 1) * 12

			for c = 1, 3 do
				self.eye_floats[o + c - 1] = eye.position[c]
				self.eye_floats[o + c + 3] = eye.forward[c]
				self.eye_floats[o + c + 7] = eye.forward[c]
			end

			self.eye_floats[o + 3] = eye.ball
			self.eye_floats[o + 7] = eye.cornea.height
			self.eye_floats[o + 11] = eye.cornea.reach
		end
	end

	for index, eye in ipairs(eyes or {}) do
		if eye.sliders and not self.moved_controllers then
			self.moved_controllers = ffi.new("float[?]", #flex.ControllerNames)
			self.eye_yaw = {}
			self.blink = 0
		end

		if eye.unturn or eye.outward then self:SetEyeAngles(index, 0, 0) end
	end

	return self
end

-- the bones are to be computed again
function Rig:Invalidate()
	self.dirty = true
	self.bones_dirty = true
	self.changes = self.changes + 1
	pose_version.value = pose_version.value + 1
end

function Rig:Remove()
	self.removed = true

	if self.cloth then self.cloth:Remove() end

	if self.sheets then self.sheets:Remove() end
end

function Rig:SetHeld(held)
	if held then
		self:Update()
		self.held = true
		-- skinned once more where it already is, or it goes on being blurred by how it moved last
		self.settling = true
		skinning.Queue(self)
	else
		self.held = nil
		self:Invalidate()
	end
end

function Rig:IsHeld()
	return self.held == true
end

function Rig:SetPose(pose)
	if self.held then return end

	self.pose:Copy(pose)
	self:Invalidate()
end

do
	local function get_index(self, name)
		return self.bone_indices[name:lower()] or error("unknown bone " .. name, 3)
	end

	local function set_flag(overrides, flags, index, on)
		local was = overrides.local_set[index] ~= 0 or
			overrides.model_set[index] ~= 0 or
			overrides.scale_set[index] ~= 0
		flags[index] = on and 1 or 0
		local now = overrides.local_set[index] ~= 0 or
			overrides.model_set[index] ~= 0 or
			overrides.scale_set[index] ~= 0
		overrides.count = overrides.count + (now and 1 or 0) - (was and 1 or 0)
	end

	function Rig:GetBoneNames()
		return self.skeleton.BoneNames
	end

	function Rig:SetBone(name, matrix, space)
		if self.held then return end

		local index = get_index(self, name)
		local overrides = self.overrides

		if space == "local" then
			write_matrix(matrix, overrides.local_data, index * 12)
			set_flag(overrides, overrides.local_set, index, true)
		elseif space == "model" then
			write_matrix(matrix, overrides.model_data, index * 12)
			set_flag(overrides, overrides.model_set, index, true)
		else
			error("space is \"local\" or \"model\", got " .. tostring(space), 2)
		end

		self:Invalidate()
	end

	-- sizes what is skinned to a bone along the bone's own axes; nil or ones to stop
	function Rig:SetBoneScale(name, x, y, z)
		if self.held then return end

		local index = get_index(self, name)
		local overrides = self.overrides
		local on = x ~= nil and not (x == 1 and y == 1 and z == 1)

		if on then
			local data = overrides.scale_data + index * 3
			data[0], data[1], data[2] = x, y, z
		end

		set_flag(overrides, overrides.scale_set, index, on)
		self:Invalidate()
	end

	-- the size SetBoneScale gave a bone (x, y, z), or nil for one that has none
	function Rig:GetBoneScale(name)
		local index = get_index(self, name)
		local overrides = self.overrides

		if overrides.scale_set[index] == 0 then return nil end

		local data = overrides.scale_data + index * 3
		return data[0], data[1], data[2]
	end

	function Rig:ClearBone(name)
		if self.held then return end

		local index = get_index(self, name)
		local overrides = self.overrides
		set_flag(overrides, overrides.local_set, index, false)
		set_flag(overrides, overrides.model_set, index, false)
		self:Invalidate()
	end

	function Rig:ClearBones()
		if self.held then return end

		local overrides = self.overrides
		ffi.fill(overrides.local_set, self.skeleton.BoneCount)
		ffi.fill(overrides.model_set, self.skeleton.BoneCount)
		ffi.fill(overrides.scale_set, self.skeleton.BoneCount)
		overrides.count = 0
		self:Invalidate()
	end

	function Rig:GetBonePosition(name)
		local index = get_index(self, name)

		if self.dirty then self:Compute() end

		local w = self.world
		local o = index * 12
		return w[o + 3], w[o + 7], w[o + 11]
	end

	function Rig:GetBone(name, out)
		local index = get_index(self, name)

		if self.dirty then self:Compute() end

		local w = self.world
		local o = index * 12
		local m = out or Matrix44()
		m.m03, m.m13, m.m23, m.m33 = 0, 0, 0, 1
		m.m00, m.m10, m.m20, m.m30 = w[o], w[o + 1], w[o + 2], w[o + 3]
		m.m01, m.m11, m.m21, m.m31 = w[o + 4], w[o + 5], w[o + 6], w[o + 7]
		m.m02, m.m12, m.m22, m.m32 = w[o + 8], w[o + 9], w[o + 10], w[o + 11]
		return m
	end
end

function Rig:GetFlexNames()
	return self.skeleton.Flex and self.skeleton.Flex.ControllerNames or {}
end

function Rig:HasFlex(name)
	return self.flex_indices ~= nil and self.flex_indices[name] ~= nil
end

function Rig:GetFlexRange(name)
	local flex = self.skeleton.Flex
	local index = self.flex_indices[name] or error("unknown flex " .. name, 2)
	return flex.ControllerMin[index + 1], flex.ControllerMax[index + 1]
end

function Rig:GetFlex(name)
	return self.flex_controllers[self.flex_indices[name] or
	error("unknown flex " .. name, 2)]
end

-- how much there is of a descriptor of the flexes, as of the last time the rig was computed
function Rig:GetFlexAmount(desc)
	return self.flex_descriptors[desc] * self.flex_scale
end

function Rig:SetFlexScale(scale)
	if self.held then return end

	self.flex_scale = scale
	self.flex_dirty = true
	self.dirty = true
end

function Rig:GetFlexScale()
	return self.flex_scale
end

function Rig:SetFlex(name, value)
	if self.held then return end

	self.flex_controllers[self.flex_indices[name] or
	error("unknown flex " .. name, 2)] = value
	self.flex_dirty = true
	self.dirty = true
end

do
	local yaw_rotation = Quat()
	local pitch_rotation = Quat()
	local unturn = Quat()
	local eye_matrix = Matrix44()

	function Rig:SetEyeAngles(index, yaw, pitch)
		if self.held then return end

		local eye = self.skeleton.Eyes[index]
		local f, u = eye.forward, eye.up
		-- where it is seen to look and where its middle points are not the same
		local looks = yaw
		yaw = yaw + (eye.outward or 0)
		local s = math.sin(yaw * 0.5)
		yaw_rotation.x, yaw_rotation.y, yaw_rotation.z, yaw_rotation.w = u[1] * s, u[2] * s, u[3] * s, math.cos(yaw * 0.5)
		s = math.sin(pitch * 0.5)
		pitch_rotation.x = (f[2] * u[3] - f[3] * u[2]) * s
		pitch_rotation.y = (f[3] * u[1] - f[1] * u[3]) * s
		pitch_rotation.z = (f[1] * u[2] - f[2] * u[1]) * s
		pitch_rotation.w = math.cos(pitch * 0.5)
		Quat.SetMul(yaw_rotation, yaw_rotation, pitch_rotation)

		-- the axes of its bone are not those of the model
		if eye.unturn then
			local q = eye.unturn
			unturn.x, unturn.y, unturn.z, unturn.w = q[1], q[2], q[3], q[4]
			Quat.SetMul(yaw_rotation, unturn, yaw_rotation)
		end

		self:SetBone(eye.name, eye_matrix:SetRotation(yaw_rotation), "local")
		self.eye_pitch[index] = pitch

		if self.eye_yaw then self.eye_yaw[index] = looks end

		if self.eye_floats then
			local o = (index - 1) * 12 + 4
			local side, up, forward = math.sin(yaw) * math.cos(pitch), math.sin(pitch), math.cos(yaw) * math.cos(pitch)
			self.eyes_turned = true
			self.eye_floats[o] = (u[2] * f[3] - u[3] * f[2]) * side + u[1] * up + f[1] * forward
			self.eye_floats[o + 1] = (u[3] * f[1] - u[1] * f[3]) * side + u[2] * up + f[2] * forward
			self.eye_floats[o + 2] = (u[1] * f[2] - u[2] * f[1]) * side + u[3] * up + f[3] * forward
		end

		local gaze = eye.gaze_descs

		-- how far it looks each way, as a share of as far as it can
		if gaze then
			local inputs = self.flex_inputs
			inputs[gaze.down] = math.min(math.max(-pitch / gaze.far_pitch, 0), 1)
			inputs[gaze.left] = math.min(math.max(looks / gaze.far_yaw, 0), 1)
			inputs[gaze.right] = math.min(math.max(-looks / gaze.far_yaw, 0), 1)
		end

		if self.skeleton.Flex then
			self.flex_dirty = true
			self.dirty = true
		end
	end
end

-- how far the brow above an eye has followed it up, 0 to 1, or down, below 0. It is slower than the eye, so this is not a part of
-- SetEyeAngles
function Rig:SetBrowGaze(index, amount)
	local gaze = self.skeleton.Eyes[index].gaze_descs

	if self.held or not gaze then return end

	self.flex_inputs[gaze.brow_up] = math.max(amount, 0)
	self.flex_inputs[gaze.brow_down] = math.max(-amount, 0)
	self.flex_dirty = true
	self.dirty = true
end

-- how far the lids are closed over the eyes, 0 to 1, on top of what the face does. Source models have a slider for it
function Rig:SetBlink(amount)
	if self.held or not self.flex_controllers then return end

	local is_input = false

	for _, eye in ipairs(self.skeleton.Eyes or {}) do
		if eye.gaze_descs then
			self.flex_inputs[eye.gaze_descs.blink] = amount
			is_input = true
		end
	end

	if self.moved_controllers then
		self.blink = amount
		is_input = true
	end

	if is_input then
		self.flex_dirty = true
		self.dirty = true
	elseif self:HasFlex("blink") then
		self:SetFlex("blink", amount)
	end
end

-- the sliders with what the gaze and a blink do to them, for faces whose lids are moved by those: `sliders` of an eye has which they are,
-- and how far they go for a radian to a side, up and down. They go from -1 to 1, and -1 of `lid` is closed
local function move_controllers(self)
	local out = self.moved_controllers
	ffi.copy(out, self.flex_controllers, #self.skeleton.Flex.ControllerNames * 4)

	for index, eye in ipairs(self.skeleton.Eyes) do
		local sliders = eye.sliders
		local pitch, yaw = self.eye_pitch[index] or 0, self.eye_yaw[index] or 0
		pitch = out[sliders.pitch] + pitch * (pitch > 0 and sliders.up or sliders.down)
		out[sliders.pitch] = math.min(math.max(pitch, -1), 1)
		out[sliders.yaw] = math.min(math.max(out[sliders.yaw] + yaw * sliders.side, -1), 1)
		out[sliders.lid] = out[sliders.lid] + (-1 - out[sliders.lid]) * self.blink
	end

	return out
end

function Rig:ComputeFlex()
	self.flex_dirty = false
	self.skeleton.Flex:Compute(
		self.moved_controllers and move_controllers(self) or self.flex_controllers,
		self.flex_descriptors,
		self.flex_inputs
	)
	local descriptors = self.flex_descriptors

	for index, eye in ipairs(self.skeleton.Eyes or {}) do
		-- the lids of an eye that did not look straight ahead when it was made are lid_rest away from where they belong
		local pitch = (self.eye_pitch[index] or 0) + (eye.lid_rest or 0)

		if eye.upper_lid_desc >= 0 then
			descriptors[eye.upper_lid_desc] = lid_position(descriptors, eye.upper_descs, eye.upper_targets, pitch)
		end

		if eye.lower_lid_desc >= 0 then
			descriptors[eye.lower_lid_desc] = lid_position(descriptors, eye.lower_descs, eye.lower_targets, pitch)
		end
	end

	for _, skinned in ipairs(self.skinned) do
		if skinned.morph then
			-- those of a level of detail that is not seen can wait
			skinned.has_old_weights = true

			if skinned.is_shown ~= false then self:UpdateWeights(skinned) end
		end
	end
end

-- the weights of one of its skins as of when it was computed the last time. It is for whoever reads morph_weights
function Rig:UpdateWeights(skinned)
	if not skinned.has_old_weights then return end

	skinned.has_old_weights = false
	skinned.morph_active = write_weights(
		get_ramps(skinned.skin.Flexes),
		self.flex_descriptors,
		self.flex_scale,
		self.morph_weights,
		skinned.weight_offset
	)
end

-- what is computed again says which of its skins are to be skinned again (skinning.lua)
function Rig:Compute()
	if self.flex_dirty then
		self:ComputeFlex()
		self.moved_flexes = true
	end

	if self.bones_dirty then
		self.skeleton:ComputeSkinMatrices(
			self.pose.data,
			self.matrices,
			self.world,
			self.overrides.count > 0 and self.overrides or nil
		)

		if self.cloth then self.cloth:Apply(self) end

		self.bones_dirty = false
		self.bones_version = self.bones_version + 1
		self.moved_bones = true
	end

	if self.sheets and self.sheets:Apply(self) then self.moved_sheets = true end

	self.dirty = false
	self.needs_skin = true
end

-- distance is how far it is from who sees it
function Rig:SimulateCloth(dt, matrix, owner, distance)
	local sheets = self.sheets
	local shown = sheets and sheets.share > 0

	if self.cloth then self.cloth:Advance(dt, matrix, owner) end

	if sheets then sheets:Advance(dt, matrix, distance) end

	-- nothing of it moves that far away
	if not self.cloth and not shown and sheets.share == 0 then return false end

	if self.cloth then self:Invalidate() else self.dirty = true end

	return true
end

-- where the vertices of a skin are before they are posed when that is not where its model has them, as something with GetVertexPosition
-- (skinned.source, see lua/body/live_face.lua), or nil
function Rig:GetVertexSource(skin)
	for _, skinned in ipairs(self.skinned) do
		if skinned.skin == skin then return skinned.source end
	end
end

-- the weights of the flexes of one of its skins, two for each of them, or nil if it has none
function Rig:GetMorphWeights(skin)
	for _, skinned in ipairs(self.skinned) do
		if skinned.skin == skin then
			if not skinned.morph then return end

			self:UpdateWeights(skinned)
			return self.morph_weights + skinned.weight_offset
		end
	end
end

function Rig:Skin()
	self.needs_skin = false
	self.version = self.version + 1
	skinning.Queue(self, true)
end

function Rig:Update()
	if self.held then return end

	if self.dirty then self:Compute() end

	if self.needs_skin then self:Skin() end
end

return Rig
