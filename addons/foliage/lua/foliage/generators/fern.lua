local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local cos, sin, rad, max, pi = math.cos, math.sin, math.rad, math.max, math.pi
local UP = Vec3(0, 1, 0)

local function build(config, rng)
	local mesh = MeshBuilder.New()
	local frond_rng = rng:Fork("fronds")
	local count = frond_rng:Int(config.fronds[1], config.fronds[2])
	local spin = frond_rng:Next() * pi * 2
	local tallest = 0

	for i = 1, count do
		local k = (i - 1) / max(count - 1, 1)
		local pitch = rad(
			config.pitch[1] + (
					config.pitch[2] - config.pitch[1]
				) * k + (
					frond_rng:Next() - 0.5
				) * 10
		)
		local yaw = spin + i * rad(137.5)
		local out = Vec3(cos(yaw), 0, sin(yaw))
		local length = frond_rng:Pick(config.length)
		local points = trees.AddFrond(
			mesh,
			frond_rng,
			out * 0.03 - UP * 0.02,
			(UP * cos(pitch) + out * sin(pitch)):GetNormalized(),
			length,
			config.width,
			config.fold,
			config.droop,
			-15,
			10,
			frond_rng:Next(),
			config.flex,
			Vec3(0, 0, 0),
			config.bend
		)

		for _, point in ipairs(points) do
			tallest = max(tallest, point.pos.y)
		end
	end

	return {
		{
			mesh = mesh:Build{bend_height = max(tallest, 0.1), name = "foliage_fern"},
			material = foliage.GetMaterial(config.material),
		},
	}
end

foliage.AddGenerator("fern", {category = "plants", defaults = {
		fronds = {9, 14},
		pitch = {20, 70},
		length = {0.7, 1.1},
		width = 0.4,
		fold = 12,
		droop = 0.9,
		flex = 0.6,
		bend = 0.3,
		material = "fern_frond",
	}, build = build})
foliage.AddPreset("plants", "fern_a", "fern", {seed = 1})
foliage.AddPreset("plants", "fern_b", "fern", {seed = 2})
