local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Tiny emitter room",
	lines = {"a sealed room lit only by a 10 cm, very bright emissive cube"},
	size = Vec3(10, 5, 10),
	build = function(seg)
		local w, h, d, t = 10, 5, 10, 0.4
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.white)
		seg:Box("roof", Vec3(0, h, 0), Vec3(w, t, d), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("front", Vec3(0, h / 2, d / 2), Vec3(w, h, t), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("pillar", Vec3(-1.5, 1.25, -1), Vec3(1, 2.5, 1), m.blue)
		seg:Box("crate", Vec3(2, 0.5, 1.5), Vec3(1, 1, 1), m.orange)
		seg:Sphere("ball", Vec3(1.5, 0.8, -2), 0.8, gallery.Material(Color(0.95, 0.95, 0.95, 1), 0.05, 1))
		seg:Box("emitter", Vec3(0, h - t / 2 - 0.05, 0), Vec3(0.1, 0.1, 0.1), gallery.Emissive(Color(1, 0.9, 0.75, 1), 800))
	end,
}
