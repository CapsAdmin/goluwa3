local Vec3 = import("goluwa/structs/vec3.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Lamp corridor",
	lines = {"six shadowed point lights in a narrow corridor open at both ends"},
	size = Vec3(32, 3, 3),
	build = function(seg)
		local len, w, h, t = 32, 3, 3, 0.4
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(len, 0.1, w), m.white)
		seg:Box("roof", Vec3(0, h, 0), Vec3(len, t, w), m.white)
		seg:Box("back", Vec3(0, h / 2, -w / 2), Vec3(len, h, t), m.yellow)
		seg:Box("front", Vec3(0, h / 2, w / 2), Vec3(len, h, t), m.white)

		for i = 0, 5 do
			local x = -12.5 + i * 5
			seg:PointLight("lamp_" .. i, Vec3(x, h - 0.4, 0), gallery.colors.neutral, 800, 8)
			seg:Box("crate_" .. i, Vec3(x + 2.5, 0.5, -0.7), Vec3(0.8, 1, 0.8), m.grey)
		end

		seg:Station("end", Vec3(-len / 2 - 2, 0, 0), {"walk in from the open end"})
	end,
}
