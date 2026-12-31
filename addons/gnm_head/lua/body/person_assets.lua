local body_model = import("lua/gnm/body_model.lua")
local eyes = import("lua/gnm/eyes.lua")
local skin = import("lua/gnm/skin.lua")
-- the files that people are made from, which may have to be downloaded
local paths = {
	body_model.Path,
	body_model.StylesPath,
	eyes.Textures.fibers,
	eyes.Textures.veins,
	"textures/body/skin_young_male.dds",
	"textures/body/skin_young_female.dds",
	"textures/body/skin_young_normal.dds",
	"textures/gnm/skin_pored.dds",
	"textures/gnm/skin_net.dds",
	"textures/gnm/skin_ways.png",
	"textures/gnm/skin_lips.dds",
}

for _, list in ipairs{skin.Layers, skin.Folds} do
	for _, path in pairs(list) do
		paths[#paths + 1] = path
	end
end

return paths
