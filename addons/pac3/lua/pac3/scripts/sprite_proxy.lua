-- the source of the script that sets the size and colour of a pac3 sprite part from its proxy parts
return [=[
local objects = import("goluwa/objects/objects.lua")
local pac_part = import("lua/pac3/part.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
local units = import("goluwa/static_world/units.lua")
local META = objects.CreateTemplate("pac_sprite_proxy")
META:StartStorable()
-- what the proxies start from, for the sprite component on the node: {Size, SizeX, SizeY (in Source units),
-- red, green, blue (0 to 255), Alpha, how bright full colour is}
META:GetSet("Base", nil, {type = "table"})
pac_part.DeclareProxies(META, {"size", "size_x", "size_y", "color", "alpha"})
META:EndStorable()

function META:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

function META:OnLateUpdate(dt)
	if not self.Proxies or self.Owner.visibility_hidden then return end

	local values = pac_part.RunProxies(self, dt)
	local sprite = self.Base and self.Owner.sprite

	if sprite then
		local base = self.Base
		local size = values.size and values.size[1] or base[1]
		local color = values.color or {base[4], base[5], base[6]}
		local alpha = values.alpha and values.alpha[1] or base[7]
		sprite:SetSize(
			Vec2(
				units.LengthToEngine(size * (values.size_x and values.size_x[1] or base[2])),
				units.LengthToEngine(size * (values.size_y and values.size_y[1] or base[3]))
			)
		)
		sprite:SetColor(Color(color[1] / 255, color[2] / 255, color[3] / 255, math.max(alpha, 0) * base[8]))
	end
end

-- the proxies of a hidden part do not run, as in pac3
function META:OnShow()
	self:OnLateUpdate()
end

return META:Register()
]=]
