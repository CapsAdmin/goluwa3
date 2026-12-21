local objects = import("goluwa/objects/objects.lua")
local assets = import("goluwa/assets.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
-- a picture that faces the camera where its entity is, added to what is behind it: a glow, a flare, the halo of a
-- light. It is not drawn while its entity is hidden
local Sprite = objects.CreateTemplate("sprite")
Sprite.Is3D = true
Sprite:StartStorable()
Sprite:GetSet("Enabled", true)
-- the material whose base texture is the picture, the engine's round glow without one
Sprite:GetSet("Material", "", {asset = "materials", callback = "OnMaterialChanged"})
-- how wide and tall it is, in meters
Sprite:GetSet("Size", Vec2(0.25, 0.25))
-- what the picture's colour is multiplied by: above 1 it glows. Alpha does the same to all three
Sprite:GetSet("Color", Color(1, 1, 1, 1))
-- drawn over what is in front of it, which a material can also say
Sprite:GetSet("IgnoreZ", false)
Sprite:EndStorable()
local IGNORE_Z = {IgnoreZ = true}

function Sprite:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

function Sprite:OnMaterialChanged()
	self.material = nil
end

-- the texture to draw with: nil for the engine's glow, false while there is none (the material is not here, or
-- has no base texture)
function Sprite:GetTexture()
	if self.Material == "" then return nil end

	if self.material == nil then
		local ok, material = pcall(assets.GetMaterial, self.Material)
		material = ok and material and (material.value or material)
		self.material = material and material.GetAlbedoTexture and material or false
	end

	return self.material and self.material:GetAlbedoTexture() or false
end

function Sprite:OnLateUpdate()
	if not RENDER_3D or not self.Enabled or self.Owner.visibility_hidden then return end

	local size, color = self.Size, self.Color
	local strength = color.a

	if size.x <= 0 or size.y <= 0 or strength <= 0 then return end

	local texture = self:GetTexture()

	if texture == false then return end

	local x, y, z = self.Owner.transform:GetWorldMatrix():GetTranslation()
	import("goluwa/render3d/vfx/sprites.lua").GetBatch(
		texture,
		(self.IgnoreZ or self.material and self.material:GetIgnoreZ()) and IGNORE_Z or nil
	):Add(
		x,
		y,
		z,
		size.x * 0.5,
		color.r * strength,
		color.g * strength,
		color.b * strength,
		1,
		nil,
		nil,
		size.y * 0.5
	)
end

return Sprite:Register()
