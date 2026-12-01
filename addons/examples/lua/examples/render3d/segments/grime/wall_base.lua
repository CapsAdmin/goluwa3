local Vec3 = import("goluwa/structs/vec3.lua")
local common = import("lua/examples/render3d/segments/grime/common.lua")
return {
	title = "Wall base",
	lines = {
		"a plaster wall standing on a concrete floor, from new to fully aged",
		"rising damp and black mould at the foot, splashed soil, green moss only on the floor in the corner",
	},
	size = Vec3(common.WIDTH, 3.2, 4),
	build = function(seg)
		common.Ages(seg, "wall_base", function(add)
			common.Floor(add)

			add("wall", "plaster_cream", function(mesh)
				mesh:Box(0, 1.4, -1.2, common.SPACING - 0.2, 2.6, 0.2, 0.01, 2)
			end)
		end)
	end,
}
