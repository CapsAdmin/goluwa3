local Vec3 = import("goluwa/structs/vec3.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Spot room",
	lines = {"a downlight over a red rug and a cool wash onto a green panel"},
	size = Vec3(12, 5, 10),
	build = function(seg)
		local h, d = 5, 10
		seg:Room(12, h, d, m.grey)
		seg:Box("rug", Vec3(-3, 0.12, 0), Vec3(3, 0.04, 3), m.red)
		seg:Box("panel", Vec3(3, 2.5, -d / 2 + 0.25), Vec3(4, 3, 0.1), m.green)
		seg:Sphere("ball", Vec3(-3, 0.6, 0), 0.5, m.white)
		seg:SpotLight("down", Vec3(-3, h - 0.4, 0), -90, 0, gallery.colors.neutral, 3000, 12, 15, 25)
		seg:SpotLight("wash", Vec3(3, h - 0.5, 2), -35, 0, gallery.colors.cool, 3000, 14, 20, 35)
	end,
}
