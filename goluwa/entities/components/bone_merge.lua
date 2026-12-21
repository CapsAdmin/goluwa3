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
BoneMerge:EndStorable()
local bone = Matrix44()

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

		for _, name in ipairs(rig:GetBoneNames()) do
			if source_rig.bone_indices[name:lower()] then
				self.shared[#self.shared + 1] = name
			end
		end
	end

	for _, name in ipairs(self.shared) do
		rig:SetBone(name, source_rig:GetBone(name, bone), "model")
	end

	animator:Refresh()
end

function BoneMerge:OnRemove()
	if self.rig and self.shared then
		for _, name in ipairs(self.shared) do
			self.rig:ClearBone(name)
		end
	end
end

return BoneMerge:Register()
