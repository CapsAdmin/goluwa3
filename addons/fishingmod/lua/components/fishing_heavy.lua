local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
-- the can on the hook comes with a heavy (the npc prefab fishing_heavy_npc), and whoever hooks the can is the heavy's
-- leader from then on. The heavy goes when the can does
local META = objects.CreateTemplate("fishing_heavy")
META.Network = {
	Heavy = {"string", 0.5, "reliable"},
}
META:GetSet("Heavy", "")

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self:AddGlobalEvent("Update")
end

function META:GetItem()
	return self.Owner.fishing_item
end

function META:GetHeavy()
	if self.Heavy == "" then return end

	local heavy = objects.GetObjectByGUID(self.Heavy)
	return heavy:IsValid() and heavy or nil
end

function META:OnEntityConstructed()
	if not network.HasAuthority() then return end

	local heavy = Entity.New{
		Name = "heavy",
		transform = {Position = self:GetItem():GetPosition() + Vec3(0, 1, 0)},
		prefab = {Path = "fishing_heavy_npc"},
		network = SERVER and {} or nil,
	}
	self:SetHeavy(heavy:GetGUID())
end

-- the can lies where it is; the heavy flies on its own
function META:OnFishMove()
	return false
end

function META:OnUpdate()
	if not network.HasAuthority() then return end

	local heavy = self:GetHeavy()
	local hook = heavy and self:GetItem():GetHook()
	local player = hook and hook:GetPlayer()
	local ai = heavy and heavy.ai_controller

	if player and ai and ai:GetLeader() ~= player then ai:SetLeader(player) end
end

function META:OnRemove()
	local heavy = network.HasAuthority() and self:GetHeavy()

	if heavy then heavy:Remove() end
end

return META:Register()
