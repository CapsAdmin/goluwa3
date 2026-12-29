-- the lights that faces are judged in, as presets of the photo studio: "Face Front" and "Face Above"
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local studio = import("lua/studio/studio.lua")
-- where the middle between the eyes is
local EYES = Vec3(0, 1.62, 0)

local function piece(prefab, name, position, target, inputs)
	return {
		Prefab = prefab,
		Name = name,
		Position = position,
		Target = target,
		Inputs = inputs,
	}
end

local function add_preset(name, key)
	for _, preset in ipairs(studio.presets) do
		if preset.Name == name then return end
	end

	studio.AddPreset{
		Name = name,
		Exposure = {ISO = 500, Aperture = 4, Shutter = 1 / 60, WhiteBalance = 5600},
		Pieces = {
			piece("backdrop", "Sweep", Vec3(0, 0, -2.2), nil, {Color = Color(0.18, 0.18, 0.18, 1)}),
			key,
			piece("softbox", "Fill", Vec3(1.9, 0, 2), EYES, {Height = 1.7, Lumens = 2600}),
		},
	}
end

add_preset(
	"Face Front",
	piece(
		"softbox",
		"Key",
		Vec3(-0.7, 0, 1.9),
		EYES,
		{Height = 1.9, Lumens = 6000, Shape = "octagon", Width = 0.9, Length = 0.9}
	)
)
add_preset(
	"Face Above",
	piece("hard_light", "Key", Vec3(-0.4, 0, 2.5), EYES, {Height = 2.5, Lumens = 6000})
)
