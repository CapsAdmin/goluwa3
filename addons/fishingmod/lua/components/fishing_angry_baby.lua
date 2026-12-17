local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local sounds = import("lua/sounds.lua")
-- an angry baby is an npc (kind "angry_baby", lua/fishing/prefabs/angry_baby.lua); this cries when it dies
local META = objects.CreateTemplate("fishing_angry_baby")

function META:GetItem()
	return self.Owner.fishing_item
end

function META:OnDeath()
	if network.HasAuthority() then
		sounds.Emit(
			self.Owner,
			"ambient/creatures/teddy.wav",
			100,
			math.randomf(0.9, 1.1) / self:GetItem().Size
		)
	end
end

return META:Register()
