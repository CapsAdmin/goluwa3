local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local meshes = {}

return {
	name = "sphere",
	kind = "procedural_model",
	create_primitives = function(options)
		local segments, rings = options.segments or 64, options.rings or 32
		local key = segments .. "x" .. rings

		if not meshes[key] then
			local profile = {}

			for ring = 0, rings do
				local angle = ring / rings * math.pi
				profile[ring + 1] = {math.sin(angle) * 0.5, -math.cos(angle) * 0.5}
			end

			local builder = MeshBuilder.New()
			builder:Lathe(profile, segments, 1)
			meshes[key] = builder:Build{name = "sphere", static = true}
		end

		local diameter = (options.radius or 0.5) * 2
		return {{mesh = meshes[key], scale = Vec3(diameter, diameter, diameter)}}
	end,
}
