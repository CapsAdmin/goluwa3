local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local plants = import("lua/foliage/plants.lua")
local cos, sin, pi = math.cos, math.sin, math.pi
local UP = Vec3(0, 1, 0)

local function build(config, rng)
	local wood = MeshBuilder.New()
	local ends = MeshBuilder.New()
	local stump_rng = rng:Fork("stump")
	local radius = stump_rng:Pick(config.radius)
	local height = stump_rng:Pick(config.height)
	local points = trees.Grow(
		stump_rng,
		Vec3(0, -0.2, 0),
		UP,
		height + 0.2,
		radius,
		{taper = 0.1, noise = 2},
		5
	)

	for _, point in ipairs(points) do
		point.radius = point.radius * (1 + 0.5 * math.exp(-(point.pos.y + 0.2) / 0.25))
	end

	local function stiff()
		return 1
	end

	trees.AddTube(wood, points, 14, config.bark_tile, 0, stiff, false)
	local top = points[#points]
	plants.AddEnd(ends, top.pos, top.dir, top.radius * 0.97, 14)
	local roots = stump_rng:Int(config.roots[1], config.roots[2])

	for i = 1, roots do
		local angle = (i - 1) / roots * pi * 2 + stump_rng:Range(-0.3, 0.3)
		local out = Vec3(cos(angle), -0.12, sin(angle)):GetNormalized()
		local root = trees.Grow(
			stump_rng,
			Vec3(cos(angle) * radius * 0.4, 0.12, sin(angle) * radius * 0.4),
			out,
			stump_rng:Range(0.7, 1.2),
			radius * 0.38,
			{taper = 0.8, noise = 8, gravity = 0.35},
			7
		)
		trees.AddTube(wood, root, 7, config.bark_tile, 0, stiff, true)
	end

	return {
		{
			mesh = wood:Build{name = "foliage_stump"},
			material = foliage.GetMaterial(config.bark),
		},
		{
			mesh = ends:Build{name = "foliage_stump_top"},
			material = foliage.GetMaterial("end_grain"),
		},
	}
end

foliage.AddGenerator("stump", {category = "plants", defaults = {
		radius = {0.25, 0.4},
		height = {0.3, 0.6},
		roots = {4, 6},
		bark = "oak_bark",
		bark_tile = 0.7,
	}, build = build})
foliage.AddPreset("plants", "stump_a", "stump", {seed = 1})
foliage.AddPreset("plants", "stump_b", "stump", {seed = 2})
