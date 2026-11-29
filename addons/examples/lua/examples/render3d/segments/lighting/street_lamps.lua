local Vec3 = import("goluwa/structs/vec3.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Street lamps",
	lines = {"shadowed point lights on posts in the open"},
	size = Vec3(38, 4, 4),
	build = function(seg)
		for i = 0, 6 do
			local x = -18 + i * 6
			seg:Box("post_" .. i, Vec3(x, 1.6, 0), Vec3(0.15, 3.2, 0.15), m.grey)
			seg:PointLight("light_" .. i, Vec3(x + 0.4, 3.2, 0), gallery.colors.warm, 1500, 16)
		end
	end,
}
