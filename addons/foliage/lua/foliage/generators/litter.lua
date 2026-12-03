local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local cos, sin, rad, sqrt, pi = math.cos, math.sin, math.rad, math.sqrt, math.pi
local UP = Vec3(0, 1, 0)

local function build(config, rng)
	local mesh = MeshBuilder.New()
	local leaf_rng = rng:Fork("leaves")

	for i = 1, config.leaves do
		local angle = leaf_rng:Next() * pi * 2
		local center = Vec3(cos(angle), 0, sin(angle)) * (sqrt(leaf_rng:Next()) * config.radius)
		center.y = 0.004 + i * 0.0004 + leaf_rng:Next() * 0.01
		local size = leaf_rng:Pick(config.size)
		local yaw = leaf_rng:Next() * pi * 2
		local tilt = rad(leaf_rng:Range(0, config.tilt))
		local forward = Vec3(cos(yaw), sin(tilt), sin(yaw)):GetNormalized()
		local normal = UP:GetRotated(trees.perpendicular(forward), leaf_rng:Range(-tilt, tilt))
		local side = forward:GetCross(normal):GetNormalized()
		normal = side:GetCross(forward)
		local tile = leaf_rng:Int(0, config.atlas - 1)
		mesh:SetColor(0, 0, 1)
		local r, u = side * (size * 0.5), forward * (size * 0.5)
		mesh:Card(
			center.x,
			center.y,
			center.z,
			r.x,
			r.y,
			r.z,
			u.x,
			u.y,
			u.z,
			normal.x,
			normal.y,
			normal.z,
			{tile / config.atlas, 0, (tile + 1) / config.atlas, 1}
		)
	end

	return {
		{
			mesh = mesh:Build{name = "foliage_litter"},
			material = foliage.GetMaterial(config.material),
		},
	}
end

foliage.AddGenerator("leaf_litter", {category = "plants", defaults = {
		leaves = 45,
		radius = 0.5,
		size = {0.07, 0.12},
		tilt = 20,
		atlas = 4,
		material = "litter_leaves",
	}, build = build})
foliage.AddPreset("plants", "leaf_litter_a", "leaf_litter", {seed = 1})
foliage.AddPreset("plants", "leaf_litter_b", "leaf_litter", {seed = 2})
