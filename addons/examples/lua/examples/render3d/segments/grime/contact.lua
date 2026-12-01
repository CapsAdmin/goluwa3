local Vec3 = import("goluwa/structs/vec3.lua")
local common = import("lua/examples/render3d/segments/grime/common.lua")
return {
	title = "Contact",
	lines = {
		"separate objects against a wall and on the floor: a planter, a pipe, a block and a leaning slab",
		"each is its own object, so the dirt in the seams comes from the cache seeing them together",
	},
	size = Vec3(common.WIDTH, 3.2, 4),
	build = function(seg)
		common.Ages(seg, "contact", function(add)
			common.Floor(add)

			add("wall", "plaster_yellow", function(mesh)
				mesh:Box(0, 1.4, -1.2, common.SPACING - 0.2, 2.6, 0.2, 0.01, 2)
			end)

			add(
				"planter",
				"concrete_grey",
				function(mesh)
					mesh:Box(-0.8, 0.35, -0.85, 0.5, 0.5, 0.5, 0.02, 2)
				end,
				"planter"
			)

			add(
				"pipe",
				"concrete_grey",
				function(mesh)
					mesh:Box(0.2, 1.4, -1.06, 0.08, 2.6, 0.08, 0.01, 2)
				end,
				"pipe"
			)

			add(
				"block",
				"concrete_grey",
				function(mesh)
					mesh:Box(0.4, 0.2, 0.3, 0.6, 0.2, 0.3, 0.01, 2)
				end,
				"block"
			)

			add(
				"slab",
				"concrete_grey",
				function(mesh)
					mesh:Box(1.0, 0.7, -0.95, 0.5, 1.2, 0.05, 0.005, 2)
				end,
				"slab"
			)
		end)
	end,
}
