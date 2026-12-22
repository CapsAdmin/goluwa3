local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
return {
	name = "capsule",
	kind = "procedural_model",
	-- what it is made from, for whoever edits it
	options = {
		{key = "radius", type = "number", default = 0.25, min = 0},
		{key = "height", type = "number", default = 1, min = 0},
		{key = "segments", type = "integer", default = 20, min = 3},
		{key = "rings", type = "integer", default = 8, min = 1},
	},
	create_primitives = function(options)
		local radius = options.radius or 0.25
		local half = math.max(math.max(options.height or 1, radius * 2) / 2 - radius, 0)
		local rings = options.rings or 8
		local profile = {}

		for ring = 0, rings do
			local angle = ring / rings * math.pi / 2
			profile[#profile + 1] = {math.sin(angle) * radius, -half - math.cos(angle) * radius}
		end

		for ring = 0, rings do
			local angle = ring / rings * math.pi / 2
			profile[#profile + 1] = {math.cos(angle) * radius, half + math.sin(angle) * radius}
		end

		local builder = MeshBuilder.New()
		builder:Lathe(profile, options.segments or 20, 1)
		return {{mesh = builder:Build{name = "capsule", static = true}}}
	end,
}
