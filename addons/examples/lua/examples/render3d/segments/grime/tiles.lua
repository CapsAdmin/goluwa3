local Vec3 = import("goluwa/structs/vec3.lua")
local props = import("lua/props/props.lua")
local common = import("lua/examples/render3d/segments/grime/common.lua")
return {
	title = "Tiles",
	lines = {
		"terracotta, pavers and fan cobbles on the floor, a wall of small square tiles and a bluestone clad wall with a sill",
		"dirt and moss settle into the joints and grooves of the texture's own depth, thin stains keep its normals, moss and mud bury them",
	},
	size = Vec3(common.WIDTH, 2.4, 4),
	build = function(seg)
		common.Ages(seg, "tiles", function(add)
			local w = common.SPACING - 0.2

			for i, material in ipairs{"paving_terracotta", "paving_paver", "paving_fan_grey"} do
				add("floor_" .. i, material, function(mesh)
					mesh:Box(0, 0.05, 1.3 - (i - 1) * 0.9, w, 0.1, 0.9, 0.005, props.paving[material])
				end)
			end

			add("square", "paving_square_grey", function(mesh)
				mesh:Box(-w / 4, 1.0, -1.2, w / 2, 1.8, 0.2, 0.01, props.paving.paving_square_grey)
			end)

			add("cladding", "paving_bluestone", function(mesh)
				mesh:Box(w / 4, 1.0, -1.2, w / 2, 1.8, 0.2, 0.01, props.paving.paving_bluestone)
			end)

			add("sill", "concrete_grey", function(mesh)
				mesh:Box(w / 4, 1.3, -1.04, 0.9, 0.06, 0.14, 0.01, 2)
			end)
		end)
	end,
}
