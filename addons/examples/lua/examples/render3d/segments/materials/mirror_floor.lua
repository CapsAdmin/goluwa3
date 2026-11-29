local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
return {
	title = "Mirror floor",
	lines = {"left half a perfect mirror, right half rough metal (0.3)", "coloured blocks and spheres in front of a red wall"},
	size = Vec3(24, 6, 25),
	build = function(seg)
		seg:Box("floor_mirror", Vec3(-6, -0.09, 0), Vec3(12, 0.2, 24), gallery.Material(Color(0.9, 0.9, 0.9, 1), 0, 1))
		seg:Box("floor_rough", Vec3(6, -0.09, 0), Vec3(12, 0.2, 24), gallery.Material(Color(0.9, 0.9, 0.9, 1), 0.3, 1))
		seg:Box("wall", Vec3(0, 3, -12), Vec3(24, 6, 1), gallery.Material(Color(0.8, 0.3, 0.2, 1), 0.8))
		seg:Box("blue_block", Vec3(-4, 1.5, -4), Vec3(3, 3, 3), gallery.Material(Color(0.2, 0.4, 0.9, 1), 0.6))
		seg:Sphere("yellow_sphere", Vec3(-1, 1.5, -1), 1.5, gallery.Material(Color(0.9, 0.8, 0.2, 1), 0.4))
		seg:Box("green_block", Vec3(4, 2, -5), Vec3(2, 4, 2), gallery.Material(Color(0.2, 0.8, 0.3, 1), 0.5))
		seg:Sphere("metal_sphere", Vec3(6, 1, 0), 1, gallery.Material(Color(1, 1, 1, 1), 0.1, 1))
		seg:Box("magenta_cube", Vec3(0, 0.5, 4), Vec3(1, 1, 1), gallery.Material(Color(0.9, 0.2, 0.8, 1), 0.3))
	end,
}
