local objects = import("goluwa/objects/objects.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
-- makes the animated model of its entity follow the bones of the nearest animated model up its parents: every
-- bone the two have by the same name is put where the other's is, the rest keep their place on their parent.
-- This is clothing made as its own model on the same skeleton. The bones are in model space, so the entity is
-- meant to sit where the model it follows does (a child of it with no offset)
local BoneMerge = objects.CreateTemplate("bone_merge")
BoneMerge.Is3D = true
BoneMerge:StartStorable()
BoneMerge:GetSet("Enabled", true)
-- how far the bones the other model does not have sit from the nearest bone it does have, as a share of where
-- the model has them: 1 leaves them in place, a small number draws them in (a merged model made tiny keeps its
-- hair by its head instead of trailing it at full length)
BoneMerge:GetSet("Reach", 1)
BoneMerge:EndStorable()
local bone = Matrix44()
local placed = Matrix44()

-- model space to bone space of a bone as it was bound, and back
local function inverse_bind_matrix(skeleton, index)
	local b = skeleton.InverseBind
	local o = index * 12
	local m = Matrix44()
	m.m00, m.m10, m.m20, m.m30 = b[o], b[o + 1], b[o + 2], b[o + 3]
	m.m01, m.m11, m.m21, m.m31 = b[o + 4], b[o + 5], b[o + 6], b[o + 7]
	m.m02, m.m12, m.m22, m.m32 = b[o + 8], b[o + 9], b[o + 10], b[o + 11]
	return m
end

local function bind_matrix(skeleton, index)
	return inverse_bind_matrix(skeleton, index):GetInverse()
end

function BoneMerge:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

function BoneMerge:GetSource()
	local parent = self.Owner:GetParent()

	while parent:IsValid() do
		if parent.animator then return parent.animator end

		parent = parent:GetParent()
	end
end

function BoneMerge:OnLateUpdate()
	if not self.Enabled then return end

	local animator = self.Owner.animator
	local rig = animator and animator:GetRig()
	local source = self:GetSource()
	local source_rig = source and source:GetRig()

	if not (rig and source_rig) then return end

	-- the names both have, found again when either model is another one
	if self.rig ~= rig or self.source_rig ~= source_rig then
		self.rig, self.source_rig = rig, source_rig
		self.shared = {}
		self.own = {}
		self.sized = {}
		self.source_version = nil
		local skeleton = rig.skeleton
		local is_shared = {}

		for i, name in ipairs(rig:GetBoneNames()) do
			if source_rig.bone_indices[name:lower()] then
				self.shared[#self.shared + 1] = name
				is_shared[i - 1] = true
			end
		end

		-- a bone of its own is kept where it was bound from the nearest bone up its parents that is shared
		for i, name in ipairs(rig:GetBoneNames()) do
			local index = i - 1

			if not is_shared[index] then
				local anchor = skeleton.parents[index]

				while anchor >= 0 and not is_shared[anchor] do
					anchor = skeleton.parents[anchor]
				end

				if anchor >= 0 then
					local offset = bind_matrix(skeleton, index):GetMultiplied(inverse_bind_matrix(skeleton, anchor), Matrix44())
					self.own[#self.own + 1] = {
						name = name,
						anchor = rig:GetBoneNames()[anchor + 1],
						offset = offset,
						x = offset.m30,
						y = offset.m31,
						z = offset.m32,
					}
				end
			end
		end
	end

	if source_rig.dirty then source_rig:Compute() end

	-- neither has moved since the last time
	if
		self.source_version == source_rig.bones_version and
		self.changes == rig.changes and
		self.merged_reach == self.Reach
	then
		return
	end

	local pose = self.Owner.bone_pose
	local sized = self.sized

	for _, name in ipairs(self.shared) do
		rig:SetBone(name, source_rig:GetBone(name, bone), "model")
		-- a bone the other model has sized is that size here too, on top of what size it has of its own: a leg
		-- made nothing on a body is nothing on the clothes merged onto it
		local x, y, z = source_rig:GetBoneScale(name)

		if x or sized[name] then
			local own = pose and pose:GetBoneScale(name)
			local ox, oy, oz = own and own.x or 1, own and own.y or 1, own and own.z or 1
			sized[name] = x ~= nil or nil
			rig:SetBoneScale(name, ox * (x or 1), oy * (y or 1), oz * (z or 1))
		end
	end

	if self.Reach ~= 1 then
		local reach = self.Reach

		for _, own in ipairs(self.own) do
			local offset = own.offset
			offset.m30, offset.m31, offset.m32 = own.x * reach, own.y * reach, own.z * reach
			rig:SetBone(
				own.name,
				offset:GetMultiplied(source_rig:GetBone(own.anchor, bone), placed),
				"model"
			)
		end
	end

	-- the bones only this model has can be placed from the others now
	self.Owner:CallLocalEvent("OnBonesMerged", rig, source_rig)
	self.source_version, self.changes, self.merged_reach = source_rig.bones_version, rig.changes, self.Reach
	animator:Refresh()
end

function BoneMerge:OnRemove()
	if self.rig and self.shared then
		for _, name in ipairs(self.shared) do
			self.rig:ClearBone(name)
		end

		for _, own in ipairs(self.own) do
			self.rig:ClearBone(own.name)
		end
	end
end

return BoneMerge:Register()
