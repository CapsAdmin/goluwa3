local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Lamp hall",
	lines = {"a long hall lit by an emissive back wall", "staggered pillars cast soft emissive shadows"},
	size = Vec3(8, 5, 22),
	build = function(seg)
		local w, h, d, t = 8, 5, 22, 0.5
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.white)
		seg:Box("roof", Vec3(0, h, 0), Vec3(w, t, d), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("lamp_wall", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), gallery.Emissive(Color(1, 0.35, 0.15, 1), 10))
		seg:Box("front_top", Vec3(0, h - 0.75, d / 2), Vec3(w, 1.5, t), m.white)
		seg:Box("front_left", Vec3(-3, 1.25, d / 2), Vec3(2, 2.5, t), m.white)
		seg:Box("front_right", Vec3(3, 1.25, d / 2), Vec3(2, 2.5, t), m.white)

		for i, z in ipairs{-7, -2.5, 2, 6.5} do
			seg:Box("pillar_" .. i, Vec3(i % 2 == 0 and 2 or -2, 1.5, z), Vec3(1, 3, 1), m.grey)
		end
	end,
}
