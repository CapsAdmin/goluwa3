local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Metal stage",
	lines = {"a mirror floor and gold spheres from smooth to rough", "a chrome ball and a glossy dielectric in front"},
	size = Vec3(14, 6, 12),
	build = function(seg)
		local w, d = 14, 12
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), gallery.Material(Color(0.9, 0.9, 0.9, 1), 0.05, 1))
		seg:Box("back", Vec3(0, 3, -d / 2), Vec3(w, 6, 0.5), m.blue)
		seg:Box("right", Vec3(w / 2, 3, 0), Vec3(0.5, 6, d), m.yellow)
		seg:Box("left", Vec3(-w / 2, 3, 0), Vec3(0.5, 6, d), m.red)

		for i = 0, 4 do
			seg:Sphere("metal_" .. i, Vec3(-5 + i * 2.5, 1.2, -2), 1.2, gallery.Material(Color(0.95, 0.75, 0.4, 1), i / 4, 1))
		end

		seg:Sphere("chrome", Vec3(0, 2, 3), 2, m.chrome)
		seg:Sphere("dielectric", Vec3(-5, 1, 3), 1, gallery.Material(Color(0.9, 0.9, 0.9, 1), 0.15, 0))
	end,
}
