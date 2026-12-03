local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local mesh

return {
	name = "box",
	kind = "procedural_model",
	create_primitives = function(options)
		if not mesh then
			local builder = MeshBuilder.New()
			builder:Box(0, 0, 0, 1, 1, 1, 0, 1)
			mesh = builder:Build{name = "box", static = true}
		end

		return {{mesh = mesh, scale = options.size or Vec3(1, 1, 1)}}
	end,
}
