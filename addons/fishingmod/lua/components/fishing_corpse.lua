local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local constraints = import("goluwa/physics/constraints.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
-- a ragdoll caught by its head: the item is a small hidden body on the hook and the ragdoll hangs from it
local META = objects.CreateTemplate("fishing_corpse")
META.Network = {
	Ragdoll = {"string", 0.5, "reliable"},
}
META:StartStorable()
META:GetSet("RagdollModel", "models/humans/corpse1.mdl")
META:EndStorable()
META:GetSet("Ragdoll", "")

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self:AddGlobalEvent("Update")
end

function META:GetItem()
	return self.Owner.fishing_item
end

function META:GetRagdoll()
	if self.Ragdoll == "" then return end

	local ragdoll = objects.GetObjectByGUID(self.Ragdoll)
	return ragdoll:IsValid() and ragdoll or nil
end

function META:OnEntityConstructed()
	if not network.HasAuthority() then return end

	local ragdoll = Entity.New{
		Name = "fishing_corpse",
		transform = {
			Position = self:GetItem():GetPosition():Copy(),
			Rotation = self.Owner.transform:GetRotation():Copy(),
		},
		network = SERVER and {} or nil,
		source_ragdoll = {ModelPath = self.RagdollModel},
	}
	self:SetRagdoll(ragdoll:GetGUID())
end

local HANGING_PARTS = {"head", "spine2", "spine"}

-- the part it hangs by: the head when it has one, else as high up the spine as it goes
function META:GetHangingBody()
	local ragdoll = self:GetRagdoll().source_ragdoll

	for _, part in ipairs(HANGING_PARTS) do
		for i, solid in ipairs(ragdoll.ragdoll.solids) do
			if solid.name:lower():find(part, 1, true) then return ragdoll.bodies[i] end
		end
	end

	return ragdoll.bodies[1]
end

function META:OnUpdate()
	local ragdoll = self:GetRagdoll()

	if not ragdoll then return end

	local solids = ragdoll.source_ragdoll.ragdoll and ragdoll.source_ragdoll.ragdoll.solids

	if not (solids and ragdoll.source_ragdoll.bodies[#solids]) then return end

	if RENDER_3D and not self.ragdoll_visual then
		self.ragdoll_visual = Entity.New{
			Name = "visual",
			Parent = ragdoll,
			Transient = true,
			transform = {},
			visual = {ModelPath = self.RagdollModel},
			animator = {Playing = false},
		}
	end

	if network.HasAuthority() and not self.joint then self:Hang() end
end

-- the item goes to the part it hangs by and holds it there
function META:Hang()
	local item_body = self:GetItem():GetBody()
	local part = self:GetHangingBody()
	local position = part:GetPosition():Copy()

	if not self:GetItem():GetHook() then
		item_body:Teleport(position, item_body:GetRotation())
		item_body:SetVelocity(Vec3())
	end

	self.joint = constraints.BallSocket(item_body, part, item_body:GetPosition():Copy())
end

function META:OnRemove()
	if self.joint then self.joint:Remove() end

	local ragdoll = network.HasAuthority() and self:GetRagdoll()

	if ragdoll then ragdoll:Remove() end
end

return META:Register()
