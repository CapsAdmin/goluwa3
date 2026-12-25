-- the source of the script that sets the pitch and volume of a pac3 sound part from its proxy parts
return [=[
local objects = import("goluwa/objects/objects.lua")
local pac_part = import("lua/pac3/part.lua")
local META = objects.CreateTemplate("pac_sound_proxy")
META:StartStorable()
-- of the sound emitter component on the node: {how many times the sound's own speed a pitch of 1 is, the most
-- its volume is}
META:GetSet("Limits", nil, {type = "table"})
pac_part.DeclareProxies(META, {"pitch", "volume"})
META:EndStorable()

function META:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

function META:OnLateUpdate(dt)
	if not self.Proxies or self.Owner.visibility_hidden then return end

	local values = pac_part.RunProxies(self, dt)
	local emitter = self.Limits and self.Owner.sound_emitter

	if emitter then
		if values.pitch then emitter:SetPitch(values.pitch[1] * self.Limits[1]) end

		if values.volume then
			emitter:SetVolume(math.min(math.max(values.volume[1], 0), self.Limits[2]))
		end
	end
end

-- the proxies of a hidden part do not run, as in pac3
function META:OnShow()
	self:OnLateUpdate()
end

return META:Register()
]=]
