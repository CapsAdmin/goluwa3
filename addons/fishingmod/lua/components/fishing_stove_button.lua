local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
-- a touch button on the stove's glass: an undrawn box with a prompt, passing the touch to the stove it sits on
local META = objects.CreateTemplate("fishing_stove_button")
META:StartStorable()
META:GetSet("Button", "")
-- the zone it sets, 0 for the lock key
META:GetSet("Zone", 0)
META:EndStorable()

function META:Initialize()
	self:AddGlobalEvent("Update")
end

-- unseen once its box is built, but still in the way of the use trace
function META:OnUpdate()
	local visual = self.Owner.visual

	if not visual then return end

	visual:SetViewHidden(true)
	visual:SetCastShadows(false)
	visual:SetInSceneBVH(false)
	self:RemoveEvent("Update")
end

function META:OnUsed(user)
	if network.HasAuthority() then
		self.Owner:GetParent().fishing_stove:Press(user, self.Button, self.Zone)
	end

	return true
end

return META:Register()
