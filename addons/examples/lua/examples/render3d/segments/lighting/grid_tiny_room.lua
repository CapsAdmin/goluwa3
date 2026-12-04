local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
local grid_gap_room = import("lua/examples/render3d/segments/lighting/grid_gap_room.lua")
return {
	title = "Grid tiny emitter room",
	lines = {
		"the grid gap room's metal grating, no dividing wall",
		"lit only by a 1 mm, very bright emissive cube at the far end",
	},
	size = grid_gap_room.size,
	build = function(seg)
		grid_gap_room.build_shell(seg)
		seg:Box(
			"emitter",
			Vec3(0, 3.4, grid_gap_room.size.z / 2 - 1),
			Vec3(0.001, 0.001, 0.001),
			gallery.Emissive(Color(1, 0.9, 0.75, 1), 800)
		)
		grid_gap_room.build_grid(seg)
		seg:Station("view", Vec3(0, 1.6, -0.8), {"the grating lit only by the tiny emitter"})
	end,
}
