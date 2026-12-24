import("lua/blades/textures.lua")
local Color = import("goluwa/structs/color.lua")
local blades = import("goluwa/render3d/procedural/library.lua").New("blades")
import.loaded["lua/blades/blades.lua"] = blades

local function add(name, kind, config, material)
	material.Color = material.Color or Color(1, 1, 1, 1)
	blades.AddMaterial(
		name,
		{
			textures = {albedo = {kind, config}, normal = {kind, config}, roughness = {kind, config}},
			material = material,
		}
	)
end

add(
	"steel",
	"blade_alloy",
	{
		color = {0.46, 0.5, 0.58},
		color_deep = {0.16, 0.19, 0.25},
		roughness = 0.27,
		circuits = 0.8,
	},
	{MetallicMultiplier = 1}
)
add(
	"plate",
	"blade_alloy",
	{
		color = {0.085, 0.095, 0.115},
		color_deep = {0.045, 0.05, 0.062},
		roughness = 0.34,
		brushed = 0.4,
		panels = 1,
	},
	{MetallicMultiplier = 0.85}
)
add(
	"ceramic",
	"blade_alloy",
	{
		color = {0.5, 0.52, 0.56},
		color_deep = {0.3, 0.32, 0.36},
		roughness = 0.3,
		brushed = 0.1,
		panels = 0.7,
		scratches = 0.6,
	},
	{MetallicMultiplier = 0.1}
)
add(
	"gold",
	"blade_alloy",
	{
		color = {0.72, 0.47, 0.2},
		color_deep = {0.3, 0.17, 0.07},
		roughness = 0.3,
		circuits = 0.5,
	},
	{MetallicMultiplier = 1}
)
add(
	"tempered",
	"blade_alloy",
	{color = {0.36, 0.36, 0.42}, roughness = 0.25, heat = 0.6, circuits = 0.5},
	{MetallicMultiplier = 1}
)
add("grip", "blade_grip", {}, {MetallicMultiplier = 0})
blades.AddMaterial(
	"energy",
	{
		textures = {},
		material = {
			Color = Color(0.05, 0.05, 0.05, 1),
			Roughness = 0.35,
			MetallicMultiplier = 0,
			AlbedoAlphaIsEmissive = true,
			EmissiveMultiplier = Color(1, 1, 1, 6),
			EmitsLight = false,
		},
	}
)

-- the parts of a blade that glow are a model of their own, which the weapon colours and pulses
function blades.Finish(config, energy, parts)
	if config.part == "energy" then
		return {{mesh = energy:Build(), material = blades.GetMaterial("energy")}}
	end

	local out = {}

	for _, part in ipairs(parts) do
		if not part[1]:IsEmpty() then
			out[#out + 1] = {mesh = part[1]:Build(), material = blades.GetMaterial(part[2])}
		end
	end

	return out
end

import("lua/blades/generators/sword.lua")
import("lua/blades/generators/greatsword.lua")
import("lua/blades/generators/rapier.lua")
import("lua/blades/generators/reaper.lua")
import("lua/blades/generators/shovel.lua")
import("lua/blades/generators/staff.lua")
import("lua/blades/generators/shield.lua")
blades.RegisterAll()
return blades
