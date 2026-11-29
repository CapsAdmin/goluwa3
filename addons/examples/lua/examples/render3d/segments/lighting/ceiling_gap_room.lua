local Vec3 = import("goluwa/structs/vec3.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Ceiling gap room",
	lines = {"a closed room lit only by sky and sun through a 20 cm cross shaped roof gap"},
	size = Vec3(10, 5, 10),
	build = function(seg)
		local w, h, d, t, gap = 10, 5, 10, 0.4, 0.2
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("front", Vec3(0, h / 2, d / 2), Vec3(w, h, t), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		local seg_x, seg_z = (w - gap) / 2, (d - gap) / 2
		local off_x, off_z = w / 2 - seg_x / 2, d / 2 - seg_z / 2
		seg:Box("roof_back", Vec3(0, h, -off_z), Vec3(w, t, seg_z), m.white)
		seg:Box("roof_front", Vec3(0, h, off_z), Vec3(w, t, seg_z), m.white)
		seg:Box("roof_left", Vec3(-off_x, h, 0), Vec3(seg_x, t, gap), m.white)
		seg:Box("roof_right", Vec3(off_x, h, 0), Vec3(seg_x, t, gap), m.white)
		seg:Box("pillar", Vec3(-2, 1.25, -1), Vec3(1, 2.5, 1), m.blue)
		seg:Box("crate", Vec3(2, 0.5, 1.5), Vec3(1, 1, 1), m.orange)
		seg:Sphere("ball", Vec3(1.5, 0.8, -2), 0.8, m.white)
	end,
}
