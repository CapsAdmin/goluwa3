local Color = import("goluwa/structs/color.lua")
local prefab = import("goluwa/entities/prefab.lua")
local surface_overlays = import("goluwa/render3d/surfaces/overlays.lua")
local blade = import("lua/weapons/blade.lua")
-- the light that runs through the energy part of a weapon made by blade.Nodes. One without such a part has none
local EnergyGlow = {}
EnergyGlow.__index = EnergyGlow
local RISE = 14
local FALL = 3.5

function EnergyGlow.New(instance)
	return setmetatable({node = instance:GetNode("blade_energy"), level = 0}, EnergyGlow)
end

-- elemental when the color is not the one the weapon was made with
function EnergyGlow:SetColor(color, elemental)
	if not self.node then return end

	if elemental then
		prefab.Suppress()
		self.node.model:SetMaterialConfig(blade.GetEnergyMaterial(color))
		prefab.Unsuppress()
	end

	if self.overlay then self.overlay:Remove(0.1) end

	self.overlay = surface_overlays.Add(
		self.node.visual,
		"blade_energy",
		{
			ColorA = color,
			ColorB = Color(1, 1, 1, 1),
			UVScale = {1, 1},
			Intensity = 0,
		}
	)
end

-- jumps to a level that Update then fades from
function EnergyGlow:Flash(level)
	self.level = level
end

-- fall is how fast it fades, when that is not the usual
function EnergyGlow:Update(dt, target, fall)
	local rate = target > self.level and RISE or fall or FALL
	self.level = self.level + (target - self.level) * (1 - math.exp(-rate * dt))

	if not self.overlay then return end

	self.overlay:SetIntensity(math.floor(self.level * 128 + 0.5) / 128)
end

return EnergyGlow
