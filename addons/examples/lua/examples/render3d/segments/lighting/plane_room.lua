local Vec3 = import("goluwa/structs/vec3.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Plane room",
	lines = {"a closed box of zero thickness one sided planes on the ground", "no light may get in"},
	size = Vec3(8, 5, 8),
	build = function(seg)
		local half, h = 4, 5
		seg:Plane("floor", Vec3(0, 0.01, 0), Vec3(0, 1, 0), half, half, m.grey)
		seg:Plane("ceiling", Vec3(0, h, 0), Vec3(0, -1, 0), half, half, m.grey)
		seg:Plane("back", Vec3(0, h / 2, -half), Vec3(0, 0, 1), half, h / 2, m.grey)
		seg:Plane("front", Vec3(0, h / 2, half), Vec3(0, 0, -1), half, h / 2, m.grey)
		seg:Plane("left", Vec3(-half, h / 2, 0), Vec3(1, 0, 0), half, h / 2, m.grey)
		seg:Plane("right", Vec3(half, h / 2, 0), Vec3(-1, 0, 0), half, h / 2, m.grey)
	end,
}
