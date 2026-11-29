local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Lamp tunnel",
	lines = {"a closed tunnel lit by one emissive strip", "only a small doorway lets the sky in"},
	size = Vec3(6, 4, 14),
	build = function(seg)
		local w, h, d, t = 6, 4, 14, 0.5
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.white)
		seg:Box("roof", Vec3(0, h, 0), Vec3(w, t, d), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("front_top", Vec3(0, h - 0.75, d / 2), Vec3(w, 1.5, t), m.white)
		seg:Box("front_left", Vec3(-2.25, 1.25, d / 2), Vec3(1.5, 2.5, t), m.white)
		seg:Box("front_right", Vec3(2.25, 1.25, d / 2), Vec3(1.5, 2.5, t), m.white)
		seg:Box("lamp", Vec3(0, h - 0.6, -3), Vec3(4, 0.3, 0.6), gallery.Emissive(Color(1, 0.55, 0.2, 1), 8))
		seg:Sphere("sphere", Vec3(-1.5, 1, -3), 1, m.white)
		seg:Box("pillar", Vec3(1.5, 1.25, -1), Vec3(1, 2.5, 1), m.blue)
	end,
}
