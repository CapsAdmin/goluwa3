local Vec3 = import("goluwa/structs/vec3.lua")
local common = import("lua/examples/render3d/segments/grime/common.lua")
return {
	title = "Placed",
	lines = {
		"an old floor and wall, with a block, a planter and a leaning slab that have stood there for 0 to 1",
		"grime and moss only gather against what has been in place a while, and the objects themselves age with it",
	},
	size = Vec3(common.WIDTH, 3.2, 4),
	build = function(seg)
		common.Ages(seg, "placed", function(add, _, age)
			common.Floor(add, nil)

			add(
				"wall",
				"plaster_cream",
				function(mesh)
					mesh:Box(0, 1.4, -1.2, common.SPACING - 0.2, 2.6, 0.2, 0.01, 2)
				end,
				"main",
				1
			)

			add(
				"planter",
				"concrete_grey",
				function(mesh)
					mesh:Box(-0.8, 0.35, -0.85, 0.5, 0.5, 0.5, 0.02, 2)
				end,
				"planter",
				age
			)

			add(
				"block",
				"concrete_grey",
				function(mesh)
					mesh:Box(0.4, 0.2, 0.3, 0.6, 0.2, 0.3, 0.01, 2)
				end,
				"block",
				age
			)

			add(
				"slab",
				"concrete_grey",
				function(mesh)
					mesh:Box(1.0, 0.7, -0.95, 0.5, 1.2, 0.05, 0.005, 2)
				end,
				"slab",
				age
			)
		end)
	end,
}
