local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local event = import("goluwa/event.lua")
local system = import("goluwa/system.lua")
local physics = import("goluwa/physics.lua")
local AABB = import("goluwa/structs/aabb.lua")
local skinning = import("goluwa/render3d/animation/skinning.lua")
local Rig = import("goluwa/render3d/animation/rig.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local Animator = objects.CreateTemplate("animator")
Animator.Is3D = true
local BOUNDS_MARGIN = 0.5
local MODEL_BOUNDS_MARGIN = 0.1
local SYNC_SNAP = 0.25
local SYNC_FOLLOW = 10
Animator.LOD_NEAR = 15
Animator.LOD_FAR = 80
Animator.LOD_MIN_RATE = 5
Animator.LOD_SETTLE_INTERVAL = 0.04

function Animator.GetUpdateInterval(distance)
	local t = math.clamp((distance - Animator.LOD_NEAR) / (Animator.LOD_FAR - Animator.LOD_NEAR), 0, 1)
	return t / Animator.LOD_MIN_RATE
end

Animator:StartStorable()
Animator:GetSet(
	"Sequence",
	"",
	{
		get_enums = function(self)
			return self:GetSequenceNames()
		end,
	}
)
Animator:GetSet("Playing", true)
Animator:GetSet("Speed", 1)
Animator:GetSet("Loop", true)
Animator:GetSet("BlendTime", 0.2)
Animator:GetSet(
	"PoseParameter",
	"",
	{
		get_enums = function(self)
			return self:GetPoseParameterNames()
		end,
	}
)
Animator:GetSet("PoseParameterValue", 0)
Animator:EndStorable()
Animator:GetSet("ViewHiddenBones", {})

function Animator:Initialize()
	self.targets = {}
	self.time = 0
	self.pose_parameters = self.pose_parameters or {}
	self.dirty = true
	self.phase = math.random()
end

function Animator:GetSequenceNames()
	local names = {""}

	if self.skeleton then
		for _, clip in ipairs(self.skeleton.Clips) do
			names[#names + 1] = clip.Name
		end
	end

	return names
end

function Animator:SetSequence(name)
	local is_other = name ~= self.Sequence
	objects.CommitProperty(self, "Sequence", name)
	self.clip_dirty = true

	-- one that plays is cut as it stood when it was loaded
	if is_other and not self.Playing then self:InvalidateClips() end
end

-- at rest the rig is in its bind pose and no sequence plays, until it is turned off again
function Animator:SetRest(rest)
	rest = rest or false

	if self.rest == rest then return end

	self.rest = rest
	self.clip_dirty = true
	self.dirty = true
end

function Animator:IsRest()
	return self.rest or false
end

function Animator:SetPlaying(playing)
	objects.CommitProperty(self, "Playing", playing)
	self.dirty = true
end

function Animator:Restart()
	self.time = 0
	self.dirty = true
end

function Animator:SetBlendClip(name, seconds, weight)
	self.blend_sequence = name
	self.blend_time = seconds
	self.blend_weight = weight
	self.dirty = true
end

-- a clip held at a cycle (0 to 1) on a bone and those under it, over whatever sequence plays. nil takes it off. The
-- bone faces in the model as it does in the clip, so a layer on the upper body does not turn with the hips.
-- A delta clip is added to the sequence instead, on the bones it has a weight for
function Animator:SetLayer(name, cycle, weight, root)
	if not name and not self.layer_sequence then return end

	self.layer_sequence = name
	self.layer_cycle = cycle
	self.layer_weight = weight

	if root and (self.layer_root ~= root or self.layer_skeleton ~= self.skeleton) then
		self.layer_root = root
		self.layer_skeleton = self.skeleton
		self.layer_bone = self.skeleton:GetBoneIndex(root)
		self.layer_mask = self.skeleton:CreateBoneMask({root}, 1)
	end

	self.dirty = true
end

-- clips played on top of the sequence, the grip and under the layer, each over the ones before it: a list of
-- {Clip = see Skeleton:GetLayerClip, Cycle = 0 to 1, Weight = 0 to 1}. It is read each time the model is posed. nil takes
-- them off
function Animator:SetGestures(gestures)
	if self.gestures or gestures then self.dirty = true end

	self.gestures = gestures
end

-- the bones under some bones (the fingers of hands) held as they are at the start of a clip, over whatever sequence
-- plays and under the layer. weights has how much of it each of the bones has. nil takes it off
function Animator:SetGrip(name, roots, weights)
	if not name then
		if self.grip_sequence then self.dirty = true end

		self.grip_sequence = nil
		return
	end

	local skeleton = self.skeleton

	if self.grip_skeleton ~= skeleton then
		self.grip_skeleton = skeleton
		self.grip_sequence = nil
		self.grip_pose = skeleton:NewPose()
		self.grip_mix = skeleton:NewPose()
		self.grip_masks = {}
		self.grip_weights = {}

		for i, root in ipairs(roots) do
			local bone = skeleton:GetBoneIndex(root)
			self.grip_masks[i] = skeleton:CreateBoneMask({root}, 1)
			self.grip_masks[i][bone] = 0
			self.grip_weights[i] = 0
		end

		self.grip_mask = skeleton:CreateBoneMask({}, 0)
	end

	if self.grip_sequence ~= name then
		self.grip_sequence = name
		self.grip_pose:Sample(skeleton:GetClip(name), 0, self.pose_parameters)
		self.dirty = true
	end

	local changed = false

	for i = 1, #roots do
		changed = changed or self.grip_weights[i] ~= weights[i]
		self.grip_weights[i] = weights[i]
	end

	if not changed then return end

	self.dirty = true

	for bone = 0, skeleton.BoneCount - 1 do
		local weight = 0

		for i = 1, #roots do
			weight = math.max(weight, self.grip_masks[i][bone] * weights[i])
		end

		self.grip_mask[bone] = weight
	end
end

function Animator:SetTime(seconds)
	self.time = seconds
	self.seek_time = self.clip_dirty and seconds or nil
	self.dirty = true
end

function Animator:GetTime()
	return self.time
end

function Animator:GetPoseParameterNames()
	local names = {""}

	if self.skeleton then
		for _, name in ipairs(self.skeleton.PoseParameterNames) do
			names[#names + 1] = name
		end
	end

	return names
end

function Animator:SetPoseParameterByName(name, value)
	self.pose_parameters = self.pose_parameters or {}
	self.pose_parameters[name] = value
	self.dirty = true
end

function Animator:GetPoseParameterByName(name)
	return self.pose_parameters[name] or 0
end

function Animator:SetPoseParameter(name)
	objects.CommitProperty(self, "PoseParameter", name)
	self.pose_parameters = self.pose_parameters or {}
	self.PoseParameterValue = self.pose_parameters[name] or 0
end

function Animator:SetPoseParameterValue(value)
	objects.CommitProperty(self, "PoseParameterValue", value)

	if self.PoseParameter ~= "" then
		self.pose_parameters = self.pose_parameters or {}
		self.pose_parameters[self.PoseParameter] = value
		self.dirty = true
	end
end

function Animator:GetClip()
	return self.clip
end

function Animator:GetRig()
	return self.rig
end

local ATTACHMENT_BONE = Matrix44()

-- a bone or attachment of the posed model, in the model's space; nil before the model is loaded or for an unknown name
function Animator:GetBoneMatrix(name, out)
	local rig = self.rig

	if not rig then return nil end

	if rig.bone_indices[name:lower()] then return rig:GetBone(name, out) end

	local attachment = self.skeleton.Attachments and self.skeleton.Attachments[name:lower()]

	if not attachment then return nil end

	return attachment.matrix:GetMultiplied(rig:GetBone(attachment.bone, ATTACHMENT_BONE), out)
end

function Animator:Unbind()
	if self.rig then self.rig:Remove() end

	for _, target in ipairs(self.targets) do
		if target.primitive:IsValid() then
			target.primitive:SetPolygon3D(target.original)
		end
	end

	self.targets = {}
	self.rig = nil
	self.bone_bounds = nil
	self.bound_bones = nil
	self.core_bones = nil
	self.skeleton = nil
	self.clip = nil
end

-- a mesh under a model of its own further down belongs to that model and its skeleton. Skinning it here would
-- pose it by the wrong bones and read bones this skeleton does not have
local function is_under_nested_visual(entity, owner)
	local current = entity:GetParent()

	while current and current:IsValid() and current ~= owner do
		if current.visual then return true end

		current = current:GetParent()
	end

	return false
end

local new_bounds, get_bone_bounds

do
	local by_polygon = table.weak("k")

	function new_bounds(count)
		local bounds = ffi.new("double[?]", count * 6)

		for o = 0, count * 6 - 1, 6 do
			bounds[o], bounds[o + 1], bounds[o + 2] = math.huge, math.huge, math.huge
			bounds[o + 3], bounds[o + 4], bounds[o + 5] = -math.huge, -math.huge, -math.huge
		end

		return bounds
	end

	-- the box around the vertices of a mesh that each bone moves the most, the same for everybody with that mesh
	function get_bone_bounds(polygon, count)
		if by_polygon[polygon] then return by_polygon[polygon] end

		local bounds = new_bounds(count)
		local indices, weights = polygon.Skin.BoneIndices, polygon.Skin.BoneWeights

		for i = 1, polygon:GetVertexCount() do
			local first = (i - 1) * 4
			local bone, best_weight = indices[first], weights[first]

			for j = first + 1, first + 3 do
				if weights[j] > best_weight then bone, best_weight = indices[j], weights[j] end
			end

			local o = bone * 6
			local x, y, z = polygon:GetVertexPosition(i)

			if x < bounds[o] then bounds[o] = x end

			if y < bounds[o + 1] then bounds[o + 1] = y end

			if z < bounds[o + 2] then bounds[o + 2] = z end

			if x > bounds[o + 3] then bounds[o + 3] = x end

			if y > bounds[o + 4] then bounds[o + 4] = y end

			if z > bounds[o + 5] then bounds[o + 5] = z end
		end

		by_polygon[polygon] = bounds
		return bounds
	end
end

function Animator:Bind(skeleton)
	self:Unbind()

	-- a component can add skinned meshes of its own here, they are posed with the rest of the model
	if skeleton then self.Owner:CallLocalEvent("OnAnimatorBind", skeleton) end

	self.skeleton = skeleton
	self.clip_dirty = true
	self.dirty = true

	if not skeleton then return end

	self.posed = nil
	self.pose = skeleton:NewPose()
	self.clip_pose = skeleton:NewPose()
	self.fade_pose = skeleton:NewPose()
	self.blend_pose = skeleton:NewPose()
	self.mix_pose = skeleton:NewPose()
	local parts = {}
	local by_skin = {}
	-- a pose can put any mesh anywhere the body reaches (a head where the chest was), so they all have the bounds of all
	local min_x, min_y, min_z, max_x, max_y, max_z = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge

	for _, child in ipairs(self.Owner:GetChildrenList()) do
		local primitive = not is_under_nested_visual(child, self.Owner) and child.visual_primitive
		local polygon = primitive and primitive:GetPolygon3D()

		if polygon and polygon.Skin then
			local aabb = polygon.AABB
			min_x, min_y, min_z = math.min(min_x, aabb.min_x), math.min(min_y, aabb.min_y), math.min(min_z, aabb.min_z)
			max_x, max_y, max_z = math.max(max_x, aabb.max_x), math.max(max_y, aabb.max_y), math.max(max_z, aabb.max_z)
		end
	end

	local size_x, size_y, size_z = max_x - min_x, max_y - min_y, max_z - min_z
	local min_margin = math.max(size_x, size_y, size_z) * MODEL_BOUNDS_MARGIN
	local margin_x = math.max(size_x * BOUNDS_MARGIN, min_margin)
	local margin_y = math.max(size_y * BOUNDS_MARGIN, min_margin)
	local margin_z = math.max(size_z * BOUNDS_MARGIN, min_margin)

	for _, child in ipairs(self.Owner:GetChildrenList()) do
		local primitive = not is_under_nested_visual(child, self.Owner) and child.visual_primitive
		local polygon = primitive and primitive:GetPolygon3D()

		if polygon and polygon.Skin then
			local shared = by_skin[polygon.Skin]
			local clone = polygon:CloneDynamic(shared)
			clone:SetAABB(
				AABB(
					min_x - margin_x,
					min_y - margin_y,
					min_z - margin_z,
					max_x + margin_x,
					max_y + margin_y,
					max_z + margin_z
				)
			)
			primitive:SetPolygon3D(clone)
			self.targets[#self.targets + 1] = {primitive = primitive, original = polygon}

			if not shared then
				by_skin[polygon.Skin] = clone.mesh.vertex_buffer
				parts[#parts + 1] = {
					bind_vertex_buffer = polygon.mesh.vertex_buffer,
					vertex_buffer = clone.mesh.vertex_buffer,
					skin = polygon.Skin,
					polygon = polygon,
				}
			end
		end
	end

	self.rig = Rig.New(skeleton, parts)
	self.rig.visual = self.Owner.visual
	local bone_bounds = new_bounds(skeleton.BoneCount)

	for _, target in ipairs(self.targets) do
		local bounds = get_bone_bounds(target.original, skeleton.BoneCount)

		for o = 0, skeleton.BoneCount * 6 - 1, 6 do
			for c = o, o + 2 do
				bone_bounds[c] = math.min(bone_bounds[c], bounds[c])
				bone_bounds[c + 3] = math.max(bone_bounds[c + 3], bounds[c + 3])
			end
		end
	end

	self.bone_bounds = bone_bounds
	self.bound_bones = {}
	self.core_bones = {}
	local top_bone, top = nil, -math.huge

	for bone = 0, skeleton.BoneCount - 1 do
		local o = bone * 6

		if bone_bounds[o] <= bone_bounds[o + 3] then
			table.insert(self.bound_bones, bone)

			if bone_bounds[o + 4] > top then top_bone, top = bone, bone_bounds[o + 4] end
		end
	end

	local bone = top_bone

	while bone and bone >= 0 do
		if bone_bounds[bone * 6] <= bone_bounds[bone * 6 + 3] then
			table.insert(self.core_bones, bone)
		end

		bone = skeleton.parents[bone]
	end

	for _, target in ipairs(self.targets) do
		target.primitive:GetPolygon3D().SkinRig = self.rig
	end

	self:ApplyViewHiddenBones()
	-- before it is posed for the first time, whoever drives it can give it the clips and the bones it is to have
	self.Owner:CallLocalEvent("OnAnimatorBound", self.rig)
end

function Animator:GetWorldAABB(out, core)
	local rig = self.rig

	if rig.dirty then rig:Compute() end

	local m = self.Owner.transform:GetWorldMatrix()
	local m00, m01, m02 = m.m00, m.m01, m.m02
	local m10, m11, m12 = m.m10, m.m11, m.m12
	local m20, m21, m22 = m.m20, m.m21, m.m22
	local matrices, bounds = rig.matrices, self.bone_bounds
	local min_x, min_y, min_z = math.huge, math.huge, math.huge
	local max_x, max_y, max_z = -math.huge, -math.huge, -math.huge

	for _, bone in ipairs(core and self.core_bones or self.bound_bones) do
		local b, s = bone * 6, bone * 12
		local cx, cy, cz = (bounds[b] + bounds[b + 3]) * 0.5,
		(bounds[b + 1] + bounds[b + 4]) * 0.5,
		(bounds[b + 2] + bounds[b + 5]) * 0.5
		local ex, ey, ez = (bounds[b + 3] - bounds[b]) * 0.5,
		(bounds[b + 4] - bounds[b + 1]) * 0.5,
		(bounds[b + 5] - bounds[b + 2]) * 0.5
		local s00, s01, s02 = matrices[s], matrices[s + 1], matrices[s + 2]
		local s10, s11, s12 = matrices[s + 4], matrices[s + 5], matrices[s + 6]
		local s20, s21, s22 = matrices[s + 8], matrices[s + 9], matrices[s + 10]
		local px = s00 * cx + s01 * cy + s02 * cz + matrices[s + 3]
		local py = s10 * cx + s11 * cy + s12 * cz + matrices[s + 7]
		local pz = s20 * cx + s21 * cy + s22 * cz + matrices[s + 11]
		local wx = m00 * px + m10 * py + m20 * pz + m.m30
		local wy = m01 * px + m11 * py + m21 * pz + m.m31
		local wz = m02 * px + m12 * py + m22 * pz + m.m32
		local extent_x = math.abs(m00 * s00 + m10 * s10 + m20 * s20) * ex + math.abs(m00 * s01 + m10 * s11 + m20 * s21) * ey + math.abs(m00 * s02 + m10 * s12 + m20 * s22) * ez
		local extent_y = math.abs(m01 * s00 + m11 * s10 + m21 * s20) * ex + math.abs(m01 * s01 + m11 * s11 + m21 * s21) * ey + math.abs(m01 * s02 + m11 * s12 + m21 * s22) * ez
		local extent_z = math.abs(m02 * s00 + m12 * s10 + m22 * s20) * ex + math.abs(m02 * s01 + m12 * s11 + m22 * s21) * ey + math.abs(m02 * s02 + m12 * s12 + m22 * s22) * ez
		min_x = math.min(min_x, wx - extent_x)
		min_y = math.min(min_y, wy - extent_y)
		min_z = math.min(min_z, wz - extent_z)
		max_x = math.max(max_x, wx + extent_x)
		max_y = math.max(max_y, wy + extent_y)
		max_z = math.max(max_z, wz + extent_z)
	end

	if min_x > max_x then return nil end

	out.min_x, out.min_y, out.min_z = min_x, min_y, min_z
	out.max_x, out.max_y, out.max_z = max_x, max_y, max_z
	return out
end

function Animator:SetViewHiddenBones(names)
	self.ViewHiddenBones = names
	self:ApplyViewHiddenBones()
end

function Animator:ApplyViewHiddenBones()
	local rig = self.rig

	if not rig then return end

	local roots = {}

	for _, name in ipairs(self.ViewHiddenBones) do
		local bone = rig.bone_indices[name:lower()]

		if bone then roots[bone] = true end
	end

	local parents = self.skeleton.parents
	local subtree = {}
	local any = next(roots) ~= nil

	if any then
		for bone = 0, self.skeleton.BoneCount - 1 do
			local ancestor = bone

			while ancestor >= 0 and not roots[ancestor] do
				ancestor = parents[ancestor]
			end

			subtree[bone] = ancestor >= 0
		end
	end

	for _, target in ipairs(self.targets) do
		local skin = target.original.Skin
		local indices, weights = skin.BoneIndices, skin.BoneWeights
		local seen = {}
		local total, inside = 0, 0

		if any then
			local function count(vertex)
				if seen[vertex] then return end

				seen[vertex] = true
				local first = (vertex - 1) * 4
				local best, best_weight = 0, -1

				for i = first, first + 3 do
					if weights[i] > best_weight then best, best_weight = indices[i], weights[i] end
				end

				total = total + 1

				if subtree[best] then inside = inside + 1 end
			end

			local mesh_indices = target.original:GetIndices()

			if mesh_indices then
				for _, vertex in ipairs(mesh_indices) do
					count(vertex)
				end
			else
				-- a mesh with no index list has its vertices in the order they are drawn
				for vertex = 1, target.original:GetVertexCount() do
					count(vertex)
				end
			end
		end

		target.primitive:SetViewHidden(total > 0 and inside * 2 >= total)
	end
end

function Animator:OnRemove()
	self:Unbind()
end

function Animator:ResolveClip()
	self.clip_dirty = false
	local seek_time = self.seek_time
	self.seek_time = nil
	local skeleton = self.skeleton
	local clip = not self.rest and skeleton:GetClip(self.Sequence) or nil

	if self.Sequence == "" and not clip and not self.rest then
		for _, candidate in ipairs(skeleton.Clips) do
			if candidate.Name:lower():find("idle", 1, true) then
				clip = candidate

				break
			end
		end

		clip = clip or skeleton.Clips[1]

		if clip then objects.CommitProperty(self, "Sequence", clip.Name) end
	end

	if clip == self.clip then return end

	if self.clip then
		self.time = seek_time or 0

		if not clip then
			self.fade = nil
		elseif self.BlendTime > 0 then
			self.fade_pose:Copy(self.pose)
			self.fade = 0
		end
	end

	self.clip = clip
end

function Animator:SyncCycle(cycle, dt)
	if self.clip_dirty then self:ResolveClip() end

	local clip = self.clip

	if not clip or clip.Duration <= 0 then return end

	local current = self.time / clip.Duration % 1
	local error = (cycle - current + 0.5) % 1 - 0.5
	local fraction = math.abs(error) > SYNC_SNAP and 1 or math.min(dt * SYNC_FOLLOW, 1)
	self.time = (current + error * fraction) % 1 * clip.Duration
end

function Animator:Settle()
	if (self.settle or 0) == 0 then return end

	self.settle = 0
	skinning.Queue(self.rig)
end

function Animator:ApplyGrip(pose)
	if not self.grip_sequence or self.rest or self.grip_skeleton ~= self.skeleton then
		return pose
	end

	return self.grip_mix:BlendMasked(pose, self.grip_pose, self.grip_mask)
end

function Animator:ApplyGestures(pose)
	if not self.gestures or not self.gestures[1] or self.rest then return pose end

	if self.gesture_skeleton ~= self.skeleton then
		self.gesture_skeleton = self.skeleton
		self.gesture_pose = self.skeleton:NewPose()
		self.gesture_scratch = self.skeleton:NewPose()
	end

	local out = self.gesture_pose:Copy(pose)

	for _, gesture in ipairs(self.gestures) do
		out:Accumulate(gesture.Clip, gesture.Cycle, gesture.Weight, self.gesture_scratch, self.pose_parameters)
	end

	return out
end

function Animator:ApplyLayer(pose)
	if not self.layer_sequence or self.rest then return pose end

	local delta = self.skeleton.DeltaClips[self.layer_sequence]

	if delta then
		return self.mix_pose:Add(pose, self.blend_pose, delta, self.layer_cycle, self.layer_weight)
	end

	local clip = self.skeleton:GetClip(self.layer_sequence)

	if not clip then return pose end

	self.blend_pose:Sample(clip, self.layer_cycle, self.pose_parameters)
	self.mix_pose:BlendMasked(pose, self.blend_pose, self.layer_mask):FaceBone(self.layer_bone, self.blend_pose)
	return self.blend_pose:Blend(pose, self.mix_pose, self.layer_weight)
end

function Animator:Animate(dt)
	local rig = self.rig

	if rig.held then return end

	if self.clip_dirty then self:ResolveClip() end

	local clip = self.clip
	local pose_changed = false

	if not clip then
		if self.dirty then
			self.pose:Reset()
			pose_changed = true
		end
	else
		local advancing = self.Playing and clip.Duration > 0

		if advancing or self.dirty or self.fade then
			pose_changed = true

			if advancing then self.time = self.time + dt * self.Speed end

			local cycle = 0

			if clip.Duration > 0 then
				cycle = self.time / clip.Duration

				if self.Loop and clip.Loop ~= false then
					cycle = cycle % 1
				else
					cycle = math.clamp(cycle, 0, 1)
				end

				self.time = cycle * clip.Duration
			end

			self.clip_pose:Sample(clip, cycle, self.pose_parameters)
			local blend_clip = self.blend_sequence and self.skeleton:GetClip(self.blend_sequence)

			if blend_clip then
				local blend_cycle = blend_clip.Duration > 0 and
					math.clamp(self.blend_time / blend_clip.Duration, 0, 1) or
					0
				self.blend_pose:Sample(blend_clip, blend_cycle, self.pose_parameters)
				self.mix_pose:Blend(self.clip_pose, self.blend_pose, self.blend_weight)
				self.clip_pose:Copy(self.mix_pose)
			end

			if self.fade then
				self.fade = self.fade + dt / self.BlendTime

				if self.fade >= 1 then
					self.fade = nil
				else
					self.pose:Blend(self.fade_pose, self.clip_pose, self.fade * self.fade * (3 - 2 * self.fade))
				end
			end

			if not self.fade then self.pose:Copy(self.clip_pose) end
		end
	end

	if rig.cloth or rig.sheets then self.cloth_moved = true end

	if not (pose_changed or rig.dirty or rig.needs_skin) then
		return self:Settle()
	end

	self.dirty = false

	if pose_changed then
		rig:SetPose(self:ApplyLayer(self:ApplyGestures(self:ApplyGrip(self.pose))))
	end

	self.posed = self.posed or true
	self:Refresh()
end

-- a model with clip planes has its skinned meshes cut where they are drawn: with the bones as the animator, a
-- bone merge and bone_pose have left them. That is known an update after the model is first posed, the others
-- write their bones after the animator. The meshes are skinned again after the cut
function Animator:CutClips()
	local visual = self.Owner.visual
	local skeleton = self.skeleton
	local matrices = self.rig.matrices
	local planes = visual:ResolveClipPlanes(self.rig)
	self:Unbind()
	visual:CutPendingClips(matrices, planes)
	self:Bind(skeleton)
end

-- the model is held in another pose than the one its meshes were cut in: they are cut again once the bones have been left alone for
-- an update, so not on every step of a drag
function Animator:InvalidateClips()
	local visual = self.Owner.visual

	-- before it is posed the first cut is still to come
	if not visual or visual.Loading or not self.posed then return end

	visual:RecutSkinnedClips()
	self.posed = true
end

function Animator:Refresh()
	self.rig:Update()
	self.settle = 1
	self.skin_version = (self.skin_version or 0) + 1
	self.Owner.visual:NotifyGeometryChanged()
end

-- puts the skinned vertices on a grid with cells of this many meters, 0 for none. It is skinned again by this, held or not
function Animator:SetSnap(size)
	local rig = self.rig

	if not rig or size == 0 and rig.snap == 0 then return end

	rig.snap = size
	skinning.Queue(rig)
	self.settle = 1
	self.skin_version = (self.skin_version or 0) + 1
	self.Owner.visual:NotifyGeometryChanged()
end

function Animator:OnFirstCreated()
	event.AddListener("LateUpdate", "animator_cloth", function()
		local render3d = import("goluwa/render3d/render3d.lua")
		local camera = render3d.GetCamera():GetPosition()
		local view_scale = render3d.GetViewScale()

		for _, animator in ipairs(Animator.Instances) do
			if animator.cloth_moved then
				local time = physics.GetMovedTime()
				local m = animator.Owner.transform:GetWorldMatrix()
				local dx, dy, dz = m.m30 - camera.x, m.m31 - camera.y, m.m32 - camera.z
				local moves = animator.rig:SimulateCloth(
					time - (animator.cloth_time or time),
					m,
					animator.Owner,
					math.sqrt(dx * dx + dy * dy + dz * dz) / view_scale
				)
				animator.cloth_time, animator.cloth_moved = time, nil

				if moves then animator:Refresh() end
			end
		end
	end)

	event.AddListener("Update", "animators", function(dt)
		local render3d = import("goluwa/render3d/render3d.lua")
		local camera = render3d.GetCamera():GetPosition()
		local view_scale = render3d.GetViewScale()
		local now = system.GetElapsedTime()

		for _, animator in ipairs(Animator.Instances) do
			local visual = animator.Owner.visual
			local model = animator.Owner.model

			-- a model that is set not to draw is still animated, what is on its bones follows them. So is one that is hidden without
			-- what is on it
			if
				visual and
				(
					visual.Visible or
					model and
					not model.Visible or
					animator.Owner.visibility_alone
				)
			then
				if visual.Skeleton ~= animator.skeleton then animator:Bind(visual.Skeleton) end

				if animator.skeleton and animator.targets[1] and visual:IsWithinCullDistance() then
					local m = animator.Owner.transform:GetWorldMatrix()
					local dx, dy, dz = m.m30 - camera.x, m.m31 - camera.y, m.m32 - camera.z
					local interval = Animator.GetUpdateInterval(math.sqrt(dx * dx + dy * dy + dz * dz) / view_scale)
					local bucket = interval > 0 and math.floor(now / interval + animator.phase) or nil

					if bucket == nil or bucket ~= animator.update_bucket then
						animator.update_bucket = bucket
						local elapsed = animator.last_update and now - animator.last_update or dt
						animator.last_update = now
						animator:Animate(elapsed)

						if visual.PendingClips then
							if animator.posed == 2 then
								animator:CutClips()
							elseif animator.posed then
								animator.posed = 2
							end
						end
					elseif interval > Animator.LOD_SETTLE_INTERVAL then
						animator:Settle()
					end
				end
			end
		end
	end)
end

function Animator:OnLastRemoved()
	event.RemoveListener("Update", "animators")
	event.RemoveListener("LateUpdate", "animator_cloth")
end

return Animator:Register()
