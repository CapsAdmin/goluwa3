local objects = import("goluwa/objects/objects.lua")
local prefab = import("goluwa/entities/prefab.lua")
local source_pose = import("lua/components/source_pose.lua")
-- somebody who stands in a pose and is nobody: a figure for a set or a shop window. next to the prefab component of an
-- outfit, whose own driver does nothing without a character
local META = objects.CreateTemplate("still_pose")
META:StartStorable()
META:GetSet("Sequence", "pose_standing_02")
META:EndStorable()

function META:Initialize()
	self:AddGlobalEvent("Update")
end

function META:OnUpdate()
	local outfit = self.Owner.prefab
	local model = outfit and outfit:GetNode("model")
	local animator = model and model.animator
	local skeleton = animator and animator.skeleton

	if not skeleton or (self.posed == skeleton and self.shown == self.Sequence) then
		return
	end

	source_pose.AddDonorClips(model.source_pose, skeleton)
	-- the pose is not a change of the outfit
	prefab.Suppress()
	animator:SetPlaying(false)
	animator:SetSequence(self.Sequence)
	animator:Restart()
	prefab.Unsuppress()
	self.posed, self.shown = skeleton, self.Sequence
end

return META:Register()
