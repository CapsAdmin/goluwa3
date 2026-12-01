local Vec3 = import("goluwa/structs/vec3.lua")
local common = import("lua/examples/render3d/segments/grime/common.lua")
return {
	title = "Ground",
	lines = {
		"a gutter between curbs, a sunken pit and a low wall on paving",
		"green moss where water stands: the gutter, the pit and the foot of the wall",
	},
	size = Vec3(common.WIDTH, 2, 4),
	build = function(seg)
		common.Ages(seg, "ground", function(add)
			local w = common.SPACING - 0.2

			add("paving", "concrete_grey", function(mesh)
				mesh:Box(0, 0.05, 0.6, w, 0.1, 1.6, 0.01, 2)
				mesh:Box(0, 0.05, -1.05, w, 0.1, 0.7, 0.01, 2)
				mesh:Box(-w / 2 + 0.3, 0.03, -0.35, 0.6, 0.06, 0.7, 0.01, 2)
				mesh:Box(w / 2 - 0.3, 0.03, -0.35, 0.6, 0.06, 0.7, 0.01, 2)
			end)

			add("curbs", "concrete_grey", function(mesh)
				mesh:Box(0, 0.12, -0.25, w - 1.2, 0.08, 0.12, 0.005, 2)
				mesh:Box(0, 0.12, -0.45, w - 1.2, 0.08, 0.12, 0.005, 2)
				mesh:Box(0, 0.01, -0.35, w - 1.2, 0.02, 0.08, 0.002, 2)
			end)

			add("wall", "plaster_cream", function(mesh)
				mesh:Box(0, 0.5, -1.3, w, 0.8, 0.2, 0.01, 2)
			end)
		end)
	end,
}
