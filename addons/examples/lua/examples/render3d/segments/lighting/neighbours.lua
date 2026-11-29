local Vec3 = import("goluwa/structs/vec3.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Neighbours",
	lines = {"a lamp right next to a thin wall", "the sealed room on the other side must stay black"},
	size = Vec3(12, 4, 8),
	build = function(seg)
		local w, h, d, t, pt = 12, 4, 8, 0.4, 0.2
		local half = (w - pt) / 2
		local lit_x = -pt / 2 - half / 2
		local dark_x = pt / 2 + half / 2
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.white)
		seg:Box("roof", Vec3(0, h, 0), Vec3(w, t, d), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("wall", Vec3(0, h / 2, 0), Vec3(pt, h, d), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		local side = (half - 1.6) / 2
		seg:Box("lit_front_left", Vec3(lit_x - 0.8 - side / 2, h / 2, d / 2), Vec3(side, h, t), m.white)
		seg:Box("lit_front_right", Vec3(lit_x + 0.8 + side / 2, h / 2, d / 2), Vec3(side, h, t), m.white)
		seg:Box("lit_front_top", Vec3(lit_x, (h + 2.4) / 2, d / 2), Vec3(1.6, h - 2.4, t), m.white)
		seg:Box("dark_front", Vec3(dark_x, h / 2, d / 2), Vec3(half, h, t), m.white)
		seg:Sphere("dark_ball", Vec3(dark_x, 0.8, 0), 0.8, m.white)
		seg:PointLight("lamp", Vec3(-pt / 2 - 0.3, 2, -1), gallery.colors.warm, 1500, 12)
	end,
}
