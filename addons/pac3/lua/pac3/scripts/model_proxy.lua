-- the source of the script that sets the size and colour of a pac3 part's model from its proxy parts
return [=[
local objects = import("goluwa/objects/objects.lua")
local pac_part = import("lua/pac3/part.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local units = import("goluwa/static_world/units.lua")
local META = objects.CreateTemplate("pac_model_proxy")
META:StartStorable()
-- what the size and scale proxies size: the prefab node that has the model's size, whether the model is an obj
-- (sized in Source units, its Scale not turned), and the part's own {Size, Scale x, y, z}
META:GetSet("ScaleNode", "")
META:GetSet("ScaleObj", false)
META:GetSet("ScaleBase", nil, {type = "table"})
-- what the color, alpha and brightness proxies start from: the part's own {red, green, blue (0 to 255), Alpha,
-- Brightness} and the red, green, blue its material tints it by
META:GetSet("TintBase", nil, {type = "table"})
pac_part.DeclareProxies(META, {"size", "scale", "color", "alpha", "brightness"})
META:EndStorable()

function META:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

function META:OnLateUpdate(dt)
	if not self.Proxies or self.Owner.visibility_hidden then return end

	local values = pac_part.RunProxies(self, dt)
	self:ApplyScale(values)
	self:ApplyTint(values)
end

-- the size of the model
function META:ApplyScale(values)
	if (values.size or values.scale) and self.ScaleNode ~= "" then
		local node = pac_part.FindNode(self.Owner, self.ScaleNode)
		local base = self.ScaleBase
		local size = values.size and values.size[1] or base[1]
		local scale = values.scale or {base[2], base[3], base[4]}

		if node then
			if self.ScaleObj then
				size = size * units.meters
				node.transform:SetScale(Vec3(scale[1] * size, scale[2] * size, scale[3] * size))
			else
				node.transform:SetScale(units.ScaleToEngine(Vec3(scale[1], scale[2], scale[3])) * size)
			end
		end
	end
end

-- the colour of the model, and whether it is there at all
function META:ApplyTint(values)
	if (values.color or values.alpha or values.brightness) and self.TintBase then
		local node = pac_part.FindModel(self.Owner)
		local base = self.TintBase
		local color = values.color or base
		local alpha = values.alpha and values.alpha[1] or base[4]
		local brightness = values.brightness and values.brightness[1] or base[5]

		if node and node.visual then
			-- a colour is in gamma terms, the tint is linear. It is taken in steps: every tint is a copy of the
			-- material
			local tint = {}

			for i = 1, 3 do
				local linear = math.min(math.max(color[i] / 255 * base[5 + i] * brightness, 0) ^ 2.2, 1)
				tint[i] = math.floor(linear * 32 + 0.5) / 32
			end

			local key = tint[1] .. "," .. tint[2] .. "," .. tint[3]

			if key ~= self.tint_key then
				self.tint_key = key
				local old = node.visual:GetTint() or {}
				tint[4] = old[4] or 1
				tint.DoubleSided, tint.Unlit = old.DoubleSided, old.Unlit
				node.visual:SetTint(tint)
			end

			-- nothing here is drawn see through: a model with no opacity is not drawn
			local hide = alpha <= 0

			if hide ~= self.alpha_hidden and node.visibility then
				self.alpha_hidden = hide

				if hide then
					node.visibility:AddHider("pac_alpha")
				else
					node.visibility:RemoveHider("pac_alpha")
				end
			end
		end
	end
end

-- the proxies of a hidden part do not run, as in pac3
function META:OnShow()
	self:OnLateUpdate()
end

return META:Register()
]=]
