local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
return {
	name = "cylinder",
	kind = "procedural_model",
	-- what it is made from, for whoever edits it
	options = {
		{key = "radius", type = "number", default = 0.5, min = 0},
		{key = "height", type = "number", default = 1, min = 0},
		{key = "segments", type = "integer", default = 20, min = 3},
	},
	create_primitives = function(options)
		local radius, half = options.radius or 0.5, (options.height or 1) / 2
		local segments = options.segments or 20
		local builder = MeshBuilder.New()
		builder:Lathe({{0, -half}, {radius, -half}}, segments, 1)
		builder:Lathe({{radius, -half}, {radius, half}}, segments, 1)
		builder:Lathe({{radius, half}, {0, half}}, segments, 1)
		return {{mesh = builder:Build{name = "cylinder", static = true}}}
	end,
}
