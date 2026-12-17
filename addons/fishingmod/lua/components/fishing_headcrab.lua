local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local npcs = import("lua/npcs.lua")
-- a headcrab that drowns on the hook and comes alive once it has been on dry land off the hook for a moment:
-- the item turns into the headcrab NPC. Without an NPC it stays a headcrab that sits where it lands
local META = objects.CreateTemplate("fishing_headcrab")
META:StartStorable()
META:GetSet("NPC", "headcrab")
META:GetSet("LandTime", 1)
META:EndStorable()

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.landed_at = math.huge
	self:AddGlobalEvent("Update")
end

function META:GetItem()
	return self.Owner.fishing_item
end

function META:IsLanded()
	local item = self:GetItem()
	return not item:IsInWater() and item.Hook == "" and not item:IsDead()
end

function META:OnUpdate()
	local landed = self:IsLanded()

	if RENDER_3D then self:Animate(landed) end

	if not network.HasAuthority() or self.NPC == "" then return end

	local now = system.GetElapsedTime()

	if not landed then
		self.landed_at = math.huge
		return
	end

	if self.landed_at == math.huge then self.landed_at = now end

	if now - self.landed_at >= self.LandTime then self:ComeAlive() end
end

function META:Animate(landed)
	local animator = self.Owner.prefab:GetNode("model").animator
	local sequence = landed and "Idle01" or "Drown"

	if animator:GetSequence() ~= sequence then animator:SetSequence(sequence) end
end

function META:ComeAlive()
	local item = self:GetItem()
	local forward = self.Owner.transform:GetRotation():GetForward()
	local npc = npcs.Spawn(
		self.NPC,
		item:GetPosition() + Vec3(0, 0.05, 0),
		math.atan2(-forward.x, -forward.z),
		{Scale = item.Size}
	)
	self.Owner:Remove()
	return npc
end

return META:Register()
