local Vec3 = import("goluwa/structs/vec3.lua")
local common = import("lua/examples/render3d/segments/grime/common.lua")
return {
	title = "Shelter",
	lines = {
		"a wall half under a deep canopy",
		"rain washes the open half, the sheltered half keeps its dirt and grows mould",
	},
	size = Vec3(common.WIDTH, 3.6, 4),
	build = function(seg)
		common.Ages(seg, "shelter", function(add)
			local w = common.SPACING - 0.2
			common.Floor(add)

			add("wall", "plaster_blue", function(mesh)
				mesh:Box(0, 1.6, -1.2, w, 3, 0.2, 0.01, 2)
			end)

			add("canopy", "concrete_grey", function(mesh)
				mesh:Box(-w / 4, 2.4, -0.4, w / 2, 0.1, 1.4, 0.01, 2)
			end)
		end)
	end,
}
