local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
return {
	title = "Cornell box reference",
	lines = {"the original Cornell box dimensions, colours and area light, sealed"},
	size = Vec3(7.5, 7, 7.5),
	build = function(seg)
		local k, t = 0.012, 0.4
		local w, h, d = 552.8 * k, 548.8 * k, 559.2 * k
		local white = gallery.Material(Color(0.725, 0.71, 0.68, 1), 1)
		local red = gallery.Material(Color(0.63, 0.065, 0.05, 1), 1)
		local green = gallery.Material(Color(0.14, 0.45, 0.091, 1), 1)
		seg:Box("floor", Vec3(0, -t / 2 + 0.1, 0), Vec3(w + 2 * t, t, d + 2 * t), white)
		seg:Box("ceiling", Vec3(0, h + 0.1 + t / 2, 0), Vec3(w + 2 * t, t, d + 2 * t), white)
		seg:Box("back", Vec3(0, h / 2 + 0.1, -d / 2 - t / 2), Vec3(w, h, t), white)
		seg:Box("front", Vec3(0, h / 2 + 0.1, d / 2 + t / 2), Vec3(w, h, t), white)
		seg:Box("left", Vec3(-w / 2 - t / 2, h / 2 + 0.1, 0), Vec3(t, h, d), red)
		seg:Box("right", Vec3(w / 2 + t / 2, h / 2 + 0.1, 0), Vec3(t, h, d), green)
		seg:Box("light", Vec3(0, h + 0.1 - 0.01, 0.5 * k), Vec3(130 * k, 0.02, 105 * k), gallery.Emissive(Color(1, 0.83, 0.58, 1), 15))
		seg:Box("short_block", Vec3(90 * k, 0.1 + 82.5 * k, 65 * k), Vec3(165, 165, 165) * k, white, QuatDeg3(0, -18, 0))
		seg:Box("tall_block", Vec3(-85 * k, 0.1 + 165 * k, -90 * k), Vec3(165, 330, 165) * k, white, QuatDeg3(0, 17, 0))
	end,
}
