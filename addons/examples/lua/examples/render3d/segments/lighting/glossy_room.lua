local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Glossy room",
	lines = {"a glossy metal floor reflecting coloured boxes and an emissive panel", "sun enters through a window strip on the right"},
	size = Vec3(12, 4, 12),
	build = function(seg)
		local w, h, d, t = 12, 4, 12, 0.3
		local door_w, door_h = 1.6, 2.4
		local side = (w - door_w) / 2
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), gallery.Material(Color(0.95, 0.95, 0.95, 1), 0.25, 1))
		seg:Box("roof", Vec3(0, h + t / 2, 0), Vec3(w, t, d), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.red)
		seg:Box("right_low", Vec3(w / 2, 0.75, 0), Vec3(t, 1.5, d), m.white)
		seg:Box("right_high", Vec3(w / 2, 3.5, 0), Vec3(t, 1, d), m.white)
		seg:Box("right_a", Vec3(w / 2, 2.25, -3.5), Vec3(t, 1.5, 5), m.white)
		seg:Box("right_b", Vec3(w / 2, 2.25, 3.5), Vec3(t, 1.5, 5), m.white)
		seg:Box("front_left", Vec3(-w / 2 + side / 2, h / 2, d / 2), Vec3(side, h, t), m.white)
		seg:Box("front_right", Vec3(w / 2 - side / 2, h / 2, d / 2), Vec3(side, h, t), m.white)
		seg:Box("front_top", Vec3(0, (h + door_h) / 2, d / 2), Vec3(door_w, h - door_h, t), m.white)
		seg:Box("box_a", Vec3(-2, 0.7, -2), Vec3(1.2, 1.2, 1.2), gallery.Material(Color(0.1, 0.3, 0.9, 1), 0.9))
		seg:Box("box_b", Vec3(0.5, 0.5, -3), Vec3(0.8, 0.8, 0.8), gallery.Material(Color(0.9, 0.8, 0.1, 1), 0.9))
		seg:Box("box_c", Vec3(2.5, 1.1, -1.5), Vec3(0.5, 2, 0.5), gallery.Material(Color(0.1, 0.8, 0.2, 1), 0.9))
		seg:Box("panel", Vec3(-1, 2.6, -d / 2 + 0.2), Vec3(1.5, 0.4, 0.05), gallery.Emissive(Color(1, 0.9, 0.8, 1), 30))
	end,
}
