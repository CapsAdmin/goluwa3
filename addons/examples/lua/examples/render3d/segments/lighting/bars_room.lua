local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Bars room",
	lines = {"thin metal bars in front of a yellow backdrop and a stack of thin shelves", "fine geometry that shadows and GI must resolve"},
	size = Vec3(12, 4, 10),
	build = function(seg)
		local w, h, d, t = 12, 4, 10, 0.4
		seg:Room(w, h, d, m.white)
		seg:Box("backdrop", Vec3(0, h / 2, -d / 2 + t / 2 + 0.02), Vec3(w - 1, h - 0.6, 0.02), m.yellow)
		local bar = gallery.Material(Color(0.2, 0.2, 0.2, 1), 0.4, 1)

		for i = 0, 23 do
			seg:Box("bar_" .. i, Vec3(-4.6 + i * 0.4, 1.4, -1.5), Vec3(0.04, 2.8, 0.04), bar)
		end

		seg:Box("rail", Vec3(0, 2.85, -1.5), Vec3(9.6, 0.08, 0.08), m.grey)

		for i = 0, 9 do
			seg:Box("shelf_" .. i, Vec3(4.5, 0.3 + i * 0.35, 1), Vec3(1.6, 0.03, 3), i % 2 == 0 and m.white or m.cyan)
		end

		seg:PointLight("light", Vec3(0, h - 0.5, -3.5), gallery.colors.neutral, 2000, 12)
	end,
}
