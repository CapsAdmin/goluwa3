local Vec3 = import("goluwa/structs/vec3.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Desk room",
	lines = {"a desk lamp, a floor lamp in the corner and a cool wall washer"},
	size = Vec3(10, 4, 8),
	build = function(seg)
		local w, d = 10, 8
		local warm = gallery.colors.warm
		seg:Room(w, 4, d, m.white)
		seg:Box("desk", Vec3(-2, 0.4, -2.8), Vec3(3, 0.8, 1.2), m.orange)
		seg:SpotLight("desk_lamp", Vec3(-2, 1.25, -2.8), -90, 0, warm, 450, 6, 30, 50)
		seg:PointLight("floor_lamp", Vec3(w / 2 - 0.5, 0.3, -d / 2 + 0.5), warm, 800, 8)
		seg:SpotLight("washer", Vec3(2, 3.5, 2), -60, 90, gallery.colors.cool, 1500, 8, 25, 40)
		seg:Box("pillar", Vec3(1, 1.5, 0), Vec3(0.6, 3, 0.6), m.magenta)
	end,
}
