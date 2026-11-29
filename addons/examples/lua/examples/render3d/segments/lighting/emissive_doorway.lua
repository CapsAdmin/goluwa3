local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
return {
	title = "Emissive doorway",
	lines = {"a room lined with emissive panels on every inner wall", "its light spills through the doorway onto a sphere outside"},
	size = Vec3(9, 5.4, 15),
	center = Vec3(0, 0, 2.8),
	build = function(seg)
		local grey = gallery.Material(Color(0.35, 0.35, 0.35, 1), 0.9)
		local lamp = gallery.Emissive(Color(1, 0.72, 0.42, 1), 6)
		local t = 0.4
		seg:Box("back", Vec3(0, 2.5, -4.2), Vec3(8.8, 5, t), grey)
		seg:Box("left", Vec3(-4.2, 2.5, 0), Vec3(t, 5, 8.8), grey)
		seg:Box("right", Vec3(4.2, 2.5, 0), Vec3(t, 5, 8.8), grey)
		seg:Box("ceiling", Vec3(0, 5.2, 0), Vec3(8.8, t, 8.8), grey)
		seg:Box("front_left", Vec3(-2.6, 2.5, 4.2), Vec3(3.6, 5, t), grey)
		seg:Box("front_right", Vec3(2.6, 2.5, 4.2), Vec3(3.6, 5, t), grey)
		seg:Box("front_top", Vec3(0, 4.1, 4.2), Vec3(1.6, 2.2, t), grey)
		seg:Box("lamp_back", Vec3(0, 2.5, -3.9), Vec3(7, 4, 0.1), lamp)
		seg:Box("lamp_left", Vec3(-3.9, 2.5, 0), Vec3(0.1, 4, 7), lamp)
		seg:Box("lamp_right", Vec3(3.9, 2.5, 0), Vec3(0.1, 4, 7), lamp)
		seg:Box("lamp_ceiling", Vec3(0, 4.9, 0), Vec3(7, 0.1, 7), lamp)
		seg:Box("occluder", Vec3(1.3, 1.1, 1.6), Vec3(1.2, 2.2, 1.2), grey)
		seg:Sphere("spill_sphere", Vec3(-2.5, 1, 9), 1, gallery.Material(Color(0.8, 0.8, 0.8, 1), 0.9))
	end,
}
