local nodes = import("lua/weapon_nodes.lua")
local Color = import("goluwa/structs/color.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local camera = import("lua/weapons/camera.lua")
local PLACEHOLDER = {Color = Color(0.3, 0.3, 0.32, 1), Roughness = 0.4, Metallic = 0.5}
-- the camera, held in the hand (lua/handheld.lua): same model, zoom and roll
return {
	Values = table.merge(table.copy(camera.Values), {DisplayName = "Camcorder", Handheld = true}),
	Nodes = {
		nodes.Replacement(Vec3(0.33, 0.25, 0.36), Vec3(-0.05, 0.04, -0.06), PLACEHOLDER),
		nodes.Marker("muzzle", Vec3(-0.055, 0.02, -0.25)),
	},
	Source = camera.Source,
}
