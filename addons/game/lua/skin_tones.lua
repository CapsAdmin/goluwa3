local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
-- what the color of a face is multiplied with, by its material. Some faces of Half-Life 2 are painted redder than skin is,
-- for the lights of that game. Hair that is painted on the same texture takes the tone too, so a face with gray hair can not
-- have much of it
local skin_tones = {}
skin_tones.List = {
	["materials/models/mossman/mossman_face.vmt"] = {1.1, 1.35, 1.5},
	["materials/models/breen/breen_face.vmt"] = {0.94, 1.07, 1.2},
	["materials/models/kleiner/walter_face.vmt"] = {0.97, 1.14, 1.24},
}

function skin_tones.Get(path)
	return skin_tones.List[path] or {1, 1, 1}
end

Material.RegisterTextureOverride("skin_tones", function(path)
	local tone = skin_tones.List[path]
	return tone and {tint = Color(tone[1], tone[2], tone[3], 1)} or nil
end)

return skin_tones
