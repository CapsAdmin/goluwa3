local ffi = require("ffi")
local Skeleton = {}
Skeleton.__index = Skeleton
Skeleton.PoseSize = 7
Skeleton.MatrixSize = 12
local Floats = ffi.typeof("float[?]")
local Pose = {}
Pose.__index = Pose

function Skeleton.New(config)
	local self = setmetatable({}, Skeleton)
	self.BoneNames = config.BoneNames
	self.BoneCount = #config.BoneNames
	self.BindLocal = config.BindLocal
	self.InverseBind = config.InverseBind
	self.PoseParameterNames = {}
	self.PoseParameterRanges = {}
	self.Clips = {}
	self.ClipsByName = {}
	self.ClipsByLowerName = {}
	self.DeltaClips = {}
	self.LayeredClips = {}
	self.LayersByLowerName = {}
	self.parents = ffi.new("int32_t[?]", self.BoneCount)

	for i = 1, self.BoneCount do
		self.parents[i - 1] = config.Parents[i]
	end

	return self
end

function Skeleton:NewPose()
	return setmetatable({skeleton = self, data = Floats(self.BoneCount * 7)}, Pose):Reset()
end

function Pose:Reset()
	ffi.copy(self.data, self.skeleton.BindLocal, self.skeleton.BoneCount * 7 * 4)
	return self
end

function Pose:Copy(other)
	ffi.copy(self.data, other.data, self.skeleton.BoneCount * 7 * 4)
	return self
end

function Pose:Sample(clip, cycle, pose_parameters)
	clip:Sample(cycle, pose_parameters, self.data)
	return self
end

function Pose:Blend(a, b, t)
	self.skeleton:BlendPoses(a.data, b.data, t, self.data)
	return self
end

-- a with what a delta clip has at a cycle added to it
function Pose:Add(a, scratch, clip, cycle, t)
	scratch:Sample(clip, cycle)
	self.skeleton:AddPose(a.data, scratch.data, clip.Weights, t, clip.Post, self.data)
	return self
end

-- a clip on top of this pose, of any kind: one with bone weights only has the bones it has a weight for, a delta clip is
-- added and a layered one plays the clips it is made of. scratch is another pose
function Pose:Accumulate(clip, cycle, weight, scratch, pose_parameters)
	if weight <= 0 then return self end

	if clip.Layers then
		for _, layer in ipairs(clip.Layers) do
			local layer_cycle, layer_weight = self.skeleton.GetLayer(layer, cycle, weight)
			local layer_clip = layer_weight > 0 and self.skeleton:GetLayerClip(layer.Name)

			if layer_clip then
				self:Accumulate(layer_clip, layer_cycle, layer_weight, scratch, pose_parameters)
			end
		end

		return self
	end

	if self.skeleton.DeltaClips[clip.Name] == clip then
		return self:Add(self, scratch, clip, cycle, weight)
	end

	scratch:Sample(clip, cycle, pose_parameters)

	if clip.Weights then
		self.skeleton:BlendPosesMasked(self.data, scratch.data, clip.Weights, self.data, weight)
	else
		self.skeleton:BlendPoses(self.data, scratch.data, weight, self.data)
	end

	return self
end

-- a with b over it on the bones of the mask, see Skeleton:CreateBoneMask
function Pose:BlendMasked(a, b, mask)
	self.skeleton:BlendPosesMasked(a.data, b.data, mask, self.data)
	return self
end

do
	local Quat = import("goluwa/structs/quat.lua")
	local ours, theirs, turn = Quat(), Quat(), Quat()

	local function get_model_rotation(skeleton, data, bone, out)
		out:Set(0, 0, 0, 1)

		while bone >= 0 do
			local o = bone * 7
			turn:Set(data[o + 3], data[o + 4], data[o + 5], data[o + 6])
			out:SetMul(turn, out)
			bone = skeleton.parents[bone]
		end

		return out
	end

	-- turns a bone so that it faces in the model as it does in another pose, whatever its parents are doing
	function Pose:FaceBone(bone, other)
		local parent = self.skeleton.parents[bone]
		get_model_rotation(self.skeleton, self.data, parent, ours)
		get_model_rotation(self.skeleton, other.data, bone, theirs)
		ours:Set(-ours.x, -ours.y, -ours.z, ours.w)
		ours:SetMul(ours, theirs)
		local o = bone * 7
		self.data[o + 3], self.data[o + 4], self.data[o + 5], self.data[o + 6] = ours.x, ours.y, ours.z, ours.w
		return self
	end
end

local function get_no_ground_speed()
	return 0
end

function Skeleton:AddClip(clip)
	clip.GetGroundSpeed = clip.GetGroundSpeed or get_no_ground_speed
	self.Clips[#self.Clips + 1] = clip
	self.ClipsByName[clip.Name] = clip
	self.ClipsByLowerName[clip.Name:lower()] = self.ClipsByLowerName[clip.Name:lower()] or clip
end

-- a clip whose pose is what it adds to each bone (Weights, how much of it a bone takes, and Post, see AddPose) is only
-- good on top of another, so it is not among the clips
function Skeleton:AddDeltaClip(clip)
	self.DeltaClips[clip.Name] = clip
	self.LayersByLowerName[clip.Name:lower()] = self.LayersByLowerName[clip.Name:lower()] or clip
end

-- a clip that has nothing of its own and plays others (Layers) at parts of its time, see Skeleton.GetLayer. It is also
-- only good on top of another
function Skeleton:AddLayeredClip(clip)
	self.LayeredClips[clip.Name] = clip
	self.LayersByLowerName[clip.Name:lower()] = clip
end

-- a clip that can be played on top of another, see Pose:Accumulate: a layered one, a delta clip or any other
function Skeleton:GetLayerClip(name)
	return self.LayersByLowerName[name:lower()] or self:GetClip(name)
end

-- where in its clip a layer is and how much there is of it, for the cycle and the weight of the clip it is in. It fades in
-- from Start to Peak and out from Tail to End
function Skeleton.GetLayer(layer, cycle, weight)
	local from, to = layer.Start, layer.End

	if from == to then return cycle, weight end

	if cycle < from or cycle >= to then return 0, 0 end

	local fade = 1

	if cycle < layer.Peak and from ~= layer.Peak then
		fade = (cycle - from) / (layer.Peak - from)
	elseif cycle > layer.Tail and to ~= layer.Tail then
		fade = (to - cycle) / (to - layer.Tail)
	end

	if layer.Smooth then fade = fade * fade * (3 - 2 * fade) end

	if layer.CrossFade and cycle > layer.Tail then
		-- the one that fades in over it is on top, both together have the whole weight
		weight = fade * weight / (1 - weight + fade * weight)
	elseif layer.IgnoreWeight then
		weight = fade
	else
		weight = weight * fade
	end

	return (cycle - from) / (to - from), weight
end

-- the clip of that name; another case of it finds it too, as Source looks sequences up
function Skeleton:GetClip(name)
	return self.ClipsByName[name] or self.ClipsByLowerName[name:lower()]
end

function Skeleton:CreatePose()
	return Floats(self.BoneCount * 7)
end

function Skeleton:CreateMatrices()
	return Floats(self.BoneCount * 12)
end

function Skeleton:CreateBoneOverrides()
	local count = self.BoneCount
	return {
		count = 0,
		local_set = ffi.new("uint8_t[?]", count),
		local_data = Floats(count * 12),
		model_set = ffi.new("uint8_t[?]", count),
		model_data = Floats(count * 12),
		scale_set = ffi.new("uint8_t[?]", count),
		scale_data = Floats(count * 3),
	}
end

function Skeleton:GetBoneIndex(name)
	name = name:lower()

	for i, bone_name in ipairs(self.BoneNames) do
		if bone_name:lower() == name then return i - 1 end
	end
end

local function blend_bone(a, b, t, out, o)
	local s = 1 - t
	out[o] = a[o] * s + b[o] * t
	out[o + 1] = a[o + 1] * s + b[o + 1] * t
	out[o + 2] = a[o + 2] * s + b[o + 2] * t
	local ax, ay, az, aw = a[o + 3], a[o + 4], a[o + 5], a[o + 6]
	local bx, by, bz, bw = b[o + 3], b[o + 4], b[o + 5], b[o + 6]

	if ax * bx + ay * by + az * bz + aw * bw < 0 then
		bx, by, bz, bw = -bx, -by, -bz, -bw
	end

	local x, y, z, w = ax * s + bx * t, ay * s + by * t, az * s + bz * t, aw * s + bw * t
	local inv = 1 / math.sqrt(x * x + y * y + z * z + w * w)
	out[o + 3] = x * inv
	out[o + 4] = y * inv
	out[o + 5] = z * inv
	out[o + 6] = w * inv
end

function Skeleton:BlendPoses(a, b, t, out)
	for i = 0, self.BoneCount - 1 do
		blend_bone(a, b, t, out, i * 7)
	end
end

-- scale is how much of the weights, all of it by default
function Skeleton:BlendPosesMasked(a, b, weights, out, scale)
	scale = scale or 1

	for i = 0, self.BoneCount - 1 do
		local weight = weights[i] * scale

		if weight >= 1 then
			ffi.copy(out + i * 7, b + i * 7, 28)
		elseif weight > 0 then
			blend_bone(a, b, weight, out, i * 7)
		elseif out ~= a then
			ffi.copy(out + i * 7, a + i * 7, 28)
		end
	end
end

-- a pose of a delta clip added to another. The bones turn by it in their own space with post, or else in their parent's
function Skeleton:AddPose(a, delta, weights, t, post, out)
	for i = 0, self.BoneCount - 1 do
		local o = i * 7
		local weight = weights[i] * t

		if weight > 0 then
			local ax, ay, az, aw = a[o + 3], a[o + 4], a[o + 5], a[o + 6]
			local bx, by, bz, bw = delta[o + 3], delta[o + 4], delta[o + 5], delta[o + 6]

			if bw < 0 then bx, by, bz, bw = -bx, -by, -bz, -bw end

			bx, by, bz, bw = bx * weight, by * weight, bz * weight, 1 + (bw - 1) * weight

			if not post then
				ax, ay, az, aw, bx, by, bz, bw = bx, by, bz, bw, ax, ay, az, aw
			end

			local x = aw * bx + ax * bw + ay * bz - az * by
			local y = aw * by - ax * bz + ay * bw + az * bx
			local z = aw * bz + ax * by - ay * bx + az * bw
			local w = aw * bw - ax * bx - ay * by - az * bz
			local inv = 1 / math.sqrt(x * x + y * y + z * z + w * w)
			out[o] = a[o] + delta[o] * weight
			out[o + 1] = a[o + 1] + delta[o + 1] * weight
			out[o + 2] = a[o + 2] + delta[o + 2] * weight
			out[o + 3], out[o + 4], out[o + 5], out[o + 6] = x * inv, y * inv, z * inv, w * inv
		elseif out ~= a then
			ffi.copy(out + o, a + o, 28)
		end
	end
end

function Skeleton:CreateBoneMask(roots, weight)
	local mask = Floats(self.BoneCount)
	local inside = {}

	for _, name in ipairs(roots) do
		inside[assert(self:GetBoneIndex(name), "no bone " .. name)] = true
	end

	for i = 0, self.BoneCount - 1 do
		local parent = self.parents[i]

		if parent >= 0 and inside[parent] then inside[i] = true end

		mask[i] = inside[i] and weight or 0
	end

	return mask
end

do
	local function sample_mix(clip, cycle, params, out)
		local layers = clip.layers
		layers[1].clip:Sample(cycle, params, out)

		for i = 2, #layers do
			local layer = layers[i]
			layer.clip:Sample(cycle, params, layer.scratch)
			clip.skeleton:BlendPosesMasked(out, layer.scratch, layer.weights, out)
		end
	end

	local function get_mix_ground_speed(clip, params)
		return clip.layers[clip.ground_speed_layer].clip:GetGroundSpeed(params)
	end

	function Skeleton:AddMixClip(config)
		local layers = {}

		for i, layer in ipairs(config.Layers) do
			layers[i] = {
				clip = assert(self.ClipsByName[layer.Clip], "no clip " .. layer.Clip),
				scratch = i > 1 and self:CreatePose() or nil,
				weights = i > 1 and
					self:CreateBoneMask(layer.Bones or {self.BoneNames[1]}, layer.Weight or 1) or
					nil,
			}
		end

		self:AddClip{
			Name = config.Name,
			Duration = layers[1].clip.Duration,
			Loop = layers[1].clip.Loop,
			Sample = sample_mix,
			GetGroundSpeed = get_mix_ground_speed,
			skeleton = self,
			layers = layers,
			ground_speed_layer = config.GroundSpeedLayer or 1,
		}
	end
end

do
	local function rotation_from_pose(pose, p)
		local qx, qy, qz, qw = pose[p + 3], pose[p + 4], pose[p + 5], pose[p + 6]
		local xx, yy, zz = qx * qx, qy * qy, qz * qz
		local xy, xz, yz = qx * qy, qx * qz, qy * qz
		local wx, wy, wz = qw * qx, qw * qy, qw * qz
		return 1 - 2 * (yy + zz),
		2 * (xy - wz),
		2 * (xz + wy),
		2 * (xy + wz),
		1 - 2 * (xx + zz),
		2 * (yz - wx),
		2 * (xz - wy),
		2 * (yz + wx),
		1 - 2 * (xx + yy)
	end

	function Skeleton:ComputeSkinMatrices(pose, out, world, overrides)
		local parents = self.parents
		local inverse_bind = self.InverseBind

		for i = 0, self.BoneCount - 1 do
			local p = i * 7
			local r00, r01, r02, r10, r11, r12, r20, r21, r22 = rotation_from_pose(pose, p)
			local tx, ty, tz = pose[p], pose[p + 1], pose[p + 2]
			local w = i * 12
			local parent = parents[i]

			if overrides and overrides.local_set[i] ~= 0 then
				local o = overrides.local_data
				local q00, q01, q02, q03 = o[w], o[w + 1], o[w + 2], o[w + 3]
				local q10, q11, q12, q13 = o[w + 4], o[w + 5], o[w + 6], o[w + 7]
				local q20, q21, q22, q23 = o[w + 8], o[w + 9], o[w + 10], o[w + 11]
				tx, ty, tz = r00 * q03 + r01 * q13 + r02 * q23 + tx,
				r10 * q03 + r11 * q13 + r12 * q23 + ty,
				r20 * q03 + r21 * q13 + r22 * q23 + tz
				r00, r01, r02, r10, r11, r12, r20, r21, r22 = r00 * q00 + r01 * q10 + r02 * q20,
				r00 * q01 + r01 * q11 + r02 * q21,
				r00 * q02 + r01 * q12 + r02 * q22,
				r10 * q00 + r11 * q10 + r12 * q20,
				r10 * q01 + r11 * q11 + r12 * q21,
				r10 * q02 + r11 * q12 + r12 * q22,
				r20 * q00 + r21 * q10 + r22 * q20,
				r20 * q01 + r21 * q11 + r22 * q21,
				r20 * q02 + r21 * q12 + r22 * q22
			end

			if parent < 0 then
				world[w], world[w + 1], world[w + 2], world[w + 3] = r00, r01, r02, tx
				world[w + 4], world[w + 5], world[w + 6], world[w + 7] = r10, r11, r12, ty
				world[w + 8], world[w + 9], world[w + 10], world[w + 11] = r20, r21, r22, tz
			else
				local pw = parent * 12
				local a00, a01, a02, a03 = world[pw], world[pw + 1], world[pw + 2], world[pw + 3]
				local a10, a11, a12, a13 = world[pw + 4], world[pw + 5], world[pw + 6], world[pw + 7]
				local a20, a21, a22, a23 = world[pw + 8], world[pw + 9], world[pw + 10], world[pw + 11]
				world[w] = a00 * r00 + a01 * r10 + a02 * r20
				world[w + 1] = a00 * r01 + a01 * r11 + a02 * r21
				world[w + 2] = a00 * r02 + a01 * r12 + a02 * r22
				world[w + 3] = a00 * tx + a01 * ty + a02 * tz + a03
				world[w + 4] = a10 * r00 + a11 * r10 + a12 * r20
				world[w + 5] = a10 * r01 + a11 * r11 + a12 * r21
				world[w + 6] = a10 * r02 + a11 * r12 + a12 * r22
				world[w + 7] = a10 * tx + a11 * ty + a12 * tz + a13
				world[w + 8] = a20 * r00 + a21 * r10 + a22 * r20
				world[w + 9] = a20 * r01 + a21 * r11 + a22 * r21
				world[w + 10] = a20 * r02 + a21 * r12 + a22 * r22
				world[w + 11] = a20 * tx + a21 * ty + a22 * tz + a23
			end

			if overrides and overrides.model_set[i] ~= 0 then
				ffi.copy(world + w, overrides.model_data + w, 48)
			end

			local a00, a01, a02, a03 = world[w], world[w + 1], world[w + 2], world[w + 3]
			local a10, a11, a12, a13 = world[w + 4], world[w + 5], world[w + 6], world[w + 7]
			local a20, a21, a22, a23 = world[w + 8], world[w + 9], world[w + 10], world[w + 11]

			-- a bone's scale sizes what is skinned to it along the bone's own axes, from where the bone is. The
			-- bones under it stay where they are
			if overrides and overrides.scale_set[i] ~= 0 then
				local s = overrides.scale_data + i * 3
				a00, a10, a20 = a00 * s[0], a10 * s[0], a20 * s[0]
				a01, a11, a21 = a01 * s[1], a11 * s[1], a21 * s[1]
				a02, a12, a22 = a02 * s[2], a12 * s[2], a22 * s[2]
			end

			local b00, b01, b02, b03 = inverse_bind[w], inverse_bind[w + 1], inverse_bind[w + 2], inverse_bind[w + 3]
			local b10, b11, b12, b13 = inverse_bind[w + 4], inverse_bind[w + 5], inverse_bind[w + 6], inverse_bind[w + 7]
			local b20, b21, b22, b23 = inverse_bind[w + 8], inverse_bind[w + 9], inverse_bind[w + 10], inverse_bind[w + 11]
			out[w] = a00 * b00 + a01 * b10 + a02 * b20
			out[w + 1] = a00 * b01 + a01 * b11 + a02 * b21
			out[w + 2] = a00 * b02 + a01 * b12 + a02 * b22
			out[w + 3] = a00 * b03 + a01 * b13 + a02 * b23 + a03
			out[w + 4] = a10 * b00 + a11 * b10 + a12 * b20
			out[w + 5] = a10 * b01 + a11 * b11 + a12 * b21
			out[w + 6] = a10 * b02 + a11 * b12 + a12 * b22
			out[w + 7] = a10 * b03 + a11 * b13 + a12 * b23 + a13
			out[w + 8] = a20 * b00 + a21 * b10 + a22 * b20
			out[w + 9] = a20 * b01 + a21 * b11 + a22 * b21
			out[w + 10] = a20 * b02 + a21 * b12 + a22 * b22
			out[w + 11] = a20 * b03 + a21 * b13 + a22 * b23 + a23
		end
	end
end

return Skeleton
