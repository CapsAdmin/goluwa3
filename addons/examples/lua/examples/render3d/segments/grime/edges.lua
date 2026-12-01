local Vec3 = import("goluwa/structs/vec3.lua")
local common = import("lua/examples/render3d/segments/grime/common.lua")
return {
	title = "Edges",
	lines = {
		"steps and a pillar with hard edges",
		"convex edges wear lighter and chip first, inside corners of the treads collect dirt",
	},
	size = Vec3(common.WIDTH, 3.2, 4),
	build = function(seg)
		common.Ages(seg, "edges", function(add)
			common.Floor(add)

			add("steps", "plaster_grey", function(mesh)
				for k = 0, 3 do
					mesh:Box(-0.4, 0.1 + 0.1 + k * 0.15, -0.6 - k * 0.15, 1.4, 0.15, 1.2 - k * 0.3, 0.005, 2)
				end
			end)

			add("pillar", "plaster_pink", function(mesh)
				mesh:Box(0.95, 1.4, 0.2, 0.4, 2.6, 0.4, 0.01, 2)
			end)
		end)
	end,
}
