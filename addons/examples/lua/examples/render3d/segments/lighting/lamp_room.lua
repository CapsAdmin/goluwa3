local Vec3 = import("goluwa/structs/vec3.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Lamp room",
	lines = {"one shadowed ceiling point light in a furnished room"},
	size = Vec3(10, 4, 10),
	build = function(seg)
		local h = 4
		seg:Room(10, h, 10, m.white)
		seg:Box("table", Vec3(-1.5, 0.45, -1), Vec3(2.5, 0.9, 1.4), m.orange)
		seg:Box("cabinet", Vec3(3.8, 1.25, -3.5), Vec3(1.2, 2.5, 2), m.blue)
		seg:Box("shelf", Vec3(-4.2, 1, 2), Vec3(0.8, 2, 3), m.green)
		seg:Sphere("ball", Vec3(1.5, 0.8, 1.5), 0.8, m.white)
		seg:PointLight("light", Vec3(0, h - 0.5, 0), gallery.colors.warm, 1600, 14)
	end,
}
