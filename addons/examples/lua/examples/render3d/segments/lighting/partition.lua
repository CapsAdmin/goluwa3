local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Partition",
	lines = {"an emissive wall lights the left half", "no light may leak through the thin wall into the sealed right half"},
	size = Vec3(10, 5, 8),
	build = function(seg)
		local w, h, d, t, pt = 10, 5, 8, 0.5, 0.15
		local half = (w - pt) / 2
		local lit_x = -pt / 2 - half / 2
		local dark_x = pt / 2 + half / 2
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.grey)
		seg:Box("wall", Vec3(0, h / 2, 0), Vec3(pt, h, d), m.grey)
		seg:Box("lit_back", Vec3(lit_x, h / 2, -d / 2), Vec3(half, h, t), m.white)
		seg:Box("lit_left", Vec3(lit_x - half / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("lit_front", Vec3(lit_x, h / 2, d / 2), Vec3(half, h, t), m.white)
		seg:Box("lit_roof_back", Vec3(lit_x, h, -d / 4 - 1), Vec3(half, t, d / 2 - 2), m.white)
		seg:Box("lit_roof_front", Vec3(lit_x, h, d / 4 + 1), Vec3(half, t, d / 2 - 2), m.white)
		seg:Box("lamp", Vec3(lit_x + half / 2 - 0.15, h / 2, 0), Vec3(0.1, h - 1, d - 2), gallery.Emissive(Color(1, 0.9, 0.7, 1), 6))
		seg:Box("dark_back", Vec3(dark_x, h / 2, -d / 2), Vec3(half, h, t), m.grey)
		seg:Box("dark_right", Vec3(dark_x + half / 2, h / 2, 0), Vec3(t, h, d), m.grey)
		seg:Box("dark_front", Vec3(dark_x, h / 2, d / 2), Vec3(half, h, t), m.grey)
		seg:Box("dark_roof", Vec3(dark_x, h, 0), Vec3(half, t, d), m.grey)
	end,
}
