local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local players = import("goluwa/network/players.lua")
local fishing = import("lua/fishing.lua")
-- the merchant himself: using him opens his rod upgrades for whoever used him
local META = objects.CreateTemplate("fishing_merchant_talk")

function META:OnUsed(user)
	if network.HasAuthority() then fishing.SendStats(user) end

	if RENDER_2D and players.IsLocal(user) then
		import("lua/fishing/upgrade_menu.lua").Open(self.Owner)
	end

	return true
end

return META:Register()
