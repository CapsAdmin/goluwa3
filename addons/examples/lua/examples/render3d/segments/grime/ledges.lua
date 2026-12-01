local Vec3 = import("goluwa/structs/vec3.lua")
local common = import("lua/examples/render3d/segments/grime/common.lua")
return {
	title = "Ledges",
	lines = {
		"a window sill, a balcony slab and a coping on a wall",
		"drip trails and black streaks run down from every edge water falls off, a dark line on each ledge top",
	},
	size = Vec3(common.WIDTH, 4.4, 4),
	build = function(seg)
		common.Ages(seg, "ledges", function(add)
			local w = common.SPACING - 0.2
			common.Floor(add)

			add("wall", "plaster_white", function(mesh)
				mesh:Box(0, 2, -1.2, w, 3.8, 0.2, 0.01, 2)
			end)

			add("trim", "concrete_grey", function(mesh)
				mesh:Box(-0.5, 1.2, -1.04, 1, 0.06, 0.14, 0.01, 2)
				mesh:Box(0, 2.6, -0.7, w, 0.12, 0.8, 0.01, 2)
				mesh:Box(0, 3.94, -1.2, w + 0.1, 0.08, 0.32, 0.01, 2)
			end)
		end)
	end,
}
