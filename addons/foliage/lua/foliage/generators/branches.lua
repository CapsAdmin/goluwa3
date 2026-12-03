local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local cos, sin, rad, pi = math.cos, math.sin, math.rad, math.pi
local UP = Vec3(0, 1, 0)

local function build(config, rng)
	local wood = MeshBuilder.New()
	local branch_rng = rng:Fork("branches")

	local function stiff()
		return 1
	end

	local function grow(start, dir, length, radius, depth)
		local points = trees.Grow(branch_rng, start, dir, length, radius, {taper = 0.7, noise = 12, curve = 0}, 5)
		trees.AddTube(wood, points, depth == 0 and 5 or 3, config.bark_tile, 0, stiff, true)

		if depth < 2 then
			for _ = 1, branch_rng:Int(1, 3) do
				local t = branch_rng:Range(0.3, 0.8)
				local pos, branch_dir, branch_radius = trees.Sample(points, t)
				local angle = branch_rng:Range(25, 50) * branch_rng:Sign()
				local child = branch_dir:GetRotated(UP, rad(angle))
				child = (child + Vec3(0, branch_rng:Range(-0.05, 0.2), 0)):GetNormalized()
				grow(pos, child, length * branch_rng:Range(0.3, 0.55), branch_radius * 0.6, depth + 1)
			end
		end
	end

	for _ = 1, branch_rng:Int(config.count[1], config.count[2]) do
		local angle = branch_rng:Next() * pi * 2
		local start = Vec3(cos(angle), 0, sin(angle)) * (branch_rng:Next() * config.radius)
		local yaw = branch_rng:Next() * pi * 2
		local radius = branch_rng:Pick(config.thickness)
		start.y = radius * 0.6
		grow(start, Vec3(cos(yaw), 0, sin(yaw)), branch_rng:Pick(config.length), radius, 0)
	end

	return {
		{
			mesh = wood:Build{name = "foliage_branches"},
			material = foliage.GetMaterial(config.bark),
		},
	}
end

foliage.AddGenerator("branches", {category = "plants", defaults = {
		count = {2, 3},
		radius = 0.4,
		length = {0.8, 1.5},
		thickness = {0.015, 0.03},
		bark = "dead_bark",
		bark_tile = 0.4,
	}, build = build})
foliage.AddPreset("plants", "branches_a", "branches", {seed = 1})
foliage.AddPreset("plants", "branches_b", "branches", {seed = 2})
