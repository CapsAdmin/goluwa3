local objects = import("goluwa/objects/objects.lua")
local players = import("goluwa/network/players.lua")
local prefab_settings = RENDER_3D and import("lua/prefab_settings.lua")
-- on the root of a prefab: use on any part of an instance opens the inputs of that instance in a window
local META = objects.CreateTemplate("prefab_settings")
META:StartStorable()
META:GetSet("Prompt", "adjust")
META:EndStorable()

function META:Initialize()
	self.Owner:EnsureComponent("usable"):SetPrompt(self.Prompt)
end

function META:OnUsed(user)
	if prefab_settings and user == players.GetLocal() then
		prefab_settings.Toggle(self.Owner.prefab)
	end

	return true
end

function META:OnRemove()
	if prefab_settings and prefab_settings.GetShown() == self.Owner.prefab then
		prefab_settings.Close()
	end
end

return META:Register()
