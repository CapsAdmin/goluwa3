local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local cycad = {}
local cos, sin, rad, max = math.cos, math.sin, math.rad, math.max
local UP = Vec3(0, 1, 0)

local function lerp_range(range, k)
	return range[1] + (range[2] - range[1]) * k
end

function cycad.BuildCycad(config, rng)
	local maturity = config.maturity
	local size = 0.45 + 0.55 * maturity
	local trunk_rng = rng:Fork("trunk")
	local wood = MeshBuilder.New()
	local wool = MeshBuilder.New()
	local meshes = {}
	local order = {}

	local function frond_mesh(material)
		if not meshes[material] then
			meshes[material] = MeshBuilder.New()
			order[#order + 1] = material
		end

		return meshes[material]
	end

	local trunk_height = max(trunk_rng:Pick(config.trunk_height) * maturity ^ 1.5, 0.12)
	local azimuth = trunk_rng:Next() * math.pi * 2
	local lean = rad(trunk_rng:Pick(config.lean))
	local points = trees.Grow(
		trunk_rng,
		Vec3(0, -0.15, 0),
		Vec3(sin(lean) * cos(azimuth), cos(lean), sin(lean) * sin(azimuth)),
		trunk_height + 0.15,
		config.trunk_radius * size,
		{taper = config.trunk_taper, curve = trunk_rng:Pick(config.curve), noise = 1.5},
		max(6, math.floor(trunk_height / 0.08))
	)
	local band_phase = trunk_rng:Next() * math.pi * 2

	for _, point in ipairs(points) do
		local band = 0.5 + 0.5 * sin(point.pos.y / config.band_spacing * math.pi * 2 + band_phase)
		point.radius = point.radius * (
				1 + config.band_bulge * band * band
			) * (
				1 + 0.25 * math.exp(-(point.pos.y + 0.15) / 0.2)
			)
	end

	trees.AddTube(
		wood,
		points,
		14,
		config.bark_tile,
		0,
		function()
			return 1
		end,
		false
	)

	local top = points[#points]
	wool:SetChain(unpack(trees.Chain(points)))
	trees.AddBall(
		wool,
		top.pos + top.dir * (top.radius * 0.15),
		top.radius * config.wool,
		5,
		12,
		0,
		1
	)
	local frond_rng = rng:Fork("fronds")
	local flushes = max(
		1,
		math.floor(
			frond_rng:Int(config.flushes[1], config.flushes[2]) * (
					0.5 + 0.5 * maturity
				) + 0.5
		)
	)
	local tallest = top.pos.y
	local spin = frond_rng:Next() * math.pi * 2
	local golden = rad(137.5)
	local index = 0

	for flush = 1, flushes do
		local age = flushes > 1 and (flush - 1) / (flushes - 1) or 0
		local count = max(4, math.floor(frond_rng:Int(config.fronds[1], config.fronds[2]) * size + 0.5))

		for _ = 1, count do
			index = index + 1
			local yaw = spin + index * golden
			local out = Vec3(cos(yaw), 0, sin(yaw))
			local pitch = rad(lerp_range(config.pitch, age) + frond_rng:Range(-8, 8))
			local dir = (top.dir * cos(pitch) + out * sin(pitch)):GetNormalized()
			local base = top.pos + out * (top.radius * 0.55) - top.dir * (config.flush_drop * size * age)
			local length = frond_rng:Pick(config.frond_length) * size * (1 - 0.1 * age)
			local material = age > config.old_age and config.old_material or config.frond_material
			local points = trees.AddFrond(
				frond_mesh(material),
				frond_rng,
				base,
				dir,
				length,
				config.frond_width,
				config.fold,
				lerp_range(config.droop, age),
				config.curve_fronds,
				10,
				frond_rng:Next(),
				config.frond_flex,
				top.pos,
				config.frond_bend
			)
			tallest = max(tallest, points[#points].pos.y, points[math.floor(#points / 2)].pos.y)
		end
	end

	for _ = 1, math.floor(
		frond_rng:Int(config.dead_fronds[1], config.dead_fronds[2]) * (
				1 - config.tidy
			) * maturity + 0.5
	) do
		local yaw = frond_rng:Next() * math.pi * 2
		local out = Vec3(cos(yaw), 0, sin(yaw))
		local pitch = rad(frond_rng:Range(110, 150))
		trees.AddFrond(
			frond_mesh(config.dry_material),
			frond_rng,
			top.pos + out * (top.radius * 0.8) - top.dir * (config.flush_drop * size * 1.3),
			(top.dir * cos(pitch) + out * sin(pitch)):GetNormalized(),
			frond_rng:Pick(config.frond_length) * size * 0.8,
			config.frond_width * 0.7,
			config.fold + 15,
			0.1,
			0,
			8,
			frond_rng:Next(),
			config.frond_flex,
			top.pos,
			config.frond_bend
		)
	end

	local root = trees.RootChain(points)
	local parts = {
		{
			mesh = wood:Build{bend_height = tallest, name = "foliage_cycad_trunk", root_chain = root},
			material = foliage.GetMaterial(config.bark),
		},
		{
			mesh = wool:Build{bend_height = tallest, name = "foliage_cycad_wool", root_chain = root},
			material = foliage.GetMaterial(config.wool_material),
		},
	}

	for _, material in ipairs(order) do
		parts[#parts + 1] = {
			mesh = meshes[material]:Build{bend_height = tallest, name = "foliage_" .. material, root_chain = root},
			material = foliage.GetMaterial(material),
		}
	end

	return parts
end

foliage.AddGenerator(
	"cycad",
	{
		category = "trees",
		defaults = {
			maturity = 1,
			trunk_height = {0.6, 2.4},
			trunk_radius = 0.2,
			trunk_taper = 0.12,
			lean = {0, 10},
			curve = {0, 14},
			band_spacing = 0.35,
			band_bulge = 0.12,
			bark = "cycad_bark",
			bark_tile = 0.5,
			wool = 0.5,
			wool_material = "cycad_wool",
			flushes = {2, 4},
			fronds = {16, 24},
			flush_drop = 0.12,
			pitch = {58, 110},
			frond_length = {0.9, 1.4},
			frond_width = 0.32,
			fold = 30,
			droop = {0.12, 0.4},
			curve_fronds = -6,
			frond_flex = 0.25,
			frond_bend = 0.35,
			old_age = 0.75,
			dead_fronds = {2, 6},
			tidy = 0.6,
			frond_material = "cycad_frond",
			old_material = "cycad_frond_old",
			dry_material = "cycad_frond_dry",
		},
		build = cycad.BuildCycad,
	}
)
foliage.AddPreset("trees", "cycad_a", "cycad", {seed = 1})
foliage.AddPreset("trees", "cycad_b", "cycad", {seed = 2, maturity = 0.35})
foliage.AddPreset("trees", "cycad_c", "cycad", {seed = 3, trunk_height = {2, 3}})
return cycad
