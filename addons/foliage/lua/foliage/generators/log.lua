local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local plants = import("lua/foliage/plants.lua")
local cos, sin, pi = math.cos, math.sin, math.pi

local function build(config, rng)
	local wood = MeshBuilder.New()
	local ends = MeshBuilder.New()
	local log_rng = rng:Fork("log")
	local length = log_rng:Pick(config.length)
	local radius = log_rng:Pick(config.radius)
	local yaw = log_rng:Next() * pi
	local dir = Vec3(cos(yaw), log_rng:Range(-0.03, 0.03), sin(yaw))
	local start = dir * (-length * 0.5) + Vec3(0, radius * (1 - config.sink), 0)
	local points = trees.Grow(log_rng, start, dir, length, radius, {taper = 0.25, curve = 0, noise = 3}, 10)

	local function stiff()
		return 1
	end

	trees.AddTube(wood, points, 12, config.bark_tile, 0, stiff, false)
	local first, last = points[1], points[#points]
	plants.AddEnd(ends, first.pos, first.dir * -1, first.radius * 0.98, 12)
	plants.AddEnd(ends, last.pos, last.dir, last.radius * 0.98, 12)

	for _ = 1, log_rng:Int(config.stubs[1], config.stubs[2]) do
		local pos, branch_dir, branch_radius = trees.Sample(points, log_rng:Range(0.15, 0.85))
		local out = trees.perpendicular(branch_dir):GetRotated(branch_dir, log_rng:Next() * pi * 2)

		if out.y < -0.2 then out = out * -1 end

		local stub = trees.Grow(
			log_rng,
			pos,
			(out + branch_dir * 0.4):GetNormalized(),
			log_rng:Range(0.3, 0.8),
			branch_radius * 0.3,
			{taper = 0.6, noise = 10},
			3
		)
		trees.AddTube(wood, stub, 6, config.bark_tile, 0, stiff, true)
	end

	return {
		{
			mesh = wood:Build{name = "foliage_log"},
			material = foliage.GetMaterial(config.bark),
		},
		{
			mesh = ends:Build{name = "foliage_log_ends"},
			material = foliage.GetMaterial("end_grain"),
		},
	}
end

foliage.AddGenerator("log", {category = "plants", defaults = {
		length = {3, 5},
		radius = {0.18, 0.3},
		sink = 0.2,
		stubs = {2, 4},
		bark = "oak_bark",
		bark_tile = 0.7,
	}, build = build})
foliage.AddPreset("plants", "log_a", "log", {seed = 1})
foliage.AddPreset("plants", "log_b", "log", {seed = 2})
foliage.AddPreset(
	"plants",
	"birch_log_a",
	"log",
	{seed = 3, bark = "birch_bark", bark_tile = 0.5, radius = {0.12, 0.18}}
)
foliage.AddPreset("plants", "pine_log_a", "log", {seed = 4, bark = "pine_bark", length = {5, 7}})
