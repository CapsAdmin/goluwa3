local Vec3 = import("goluwa/structs/vec3.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Cornell box",
	lines = {"red and green walls bleed onto a white box and sphere", "sky and sun enter through a slot in the roof"},
	size = Vec3(12, 8, 12),
	build = function(seg)
		local w, h, d, t = 12, 8, 12, 0.5
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.red)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.green)
		seg:Box("roof_back", Vec3(0, h, -d / 4 - 1), Vec3(w, t, d / 2 - 2), m.white)
		seg:Box("roof_front", Vec3(0, h, d / 4 + 1), Vec3(w, t, d / 2 - 2), m.white)
		seg:Box("box", Vec3(-2.5, 1.5, -2), Vec3(3, 3, 3), m.white)
		seg:Sphere("sphere", Vec3(2.5, 1.5, 1.5), 1.5, m.white)
	end,
}
