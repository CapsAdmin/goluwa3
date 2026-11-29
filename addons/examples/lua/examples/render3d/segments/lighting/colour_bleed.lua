local Vec3 = import("goluwa/structs/vec3.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Colour bleed",
	lines = {"magenta, orange and cyan walls around a white sphere", "sunlight enters through a slot in the roof"},
	size = Vec3(8, 6, 8),
	build = function(seg)
		local w, h, d, t = 8, 6, 8, 0.5
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.magenta)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.orange)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.cyan)
		seg:Box("roof_back", Vec3(0, h, -d / 4 - 1), Vec3(w, t, d / 2 - 2), m.white)
		seg:Box("roof_front", Vec3(0, h, d / 4 + 1), Vec3(w, t, d / 2 - 2), m.white)
		seg:Sphere("sphere", Vec3(0, 1.5, 0), 1.5, m.white)
	end,
}
