local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local garden = {}
local sin, cos, pi = math.sin, math.cos, math.pi
local SHAPES = {
	urn = function(h, r, b)
		return {
			{b, 0},
			{r * 1.02, h * 0.28},
			{r * 1.1, h * 0.48},
			{r * 0.98, h * 0.72},
			{r * 0.86, h * 0.84},
		}
	end,
	cylinder = function(h, r, b)
		return {{b, 0}, {r * 0.97, h * 0.86}}
	end,
	bowl = function(h, r, b)
		return {{b, 0}, {b + (r - b) * 0.6, h * 0.22}, {r * 0.9, h * 0.55}}
	end,
}
props.AddGenerator(
	"pot",
	{
		category = "garden",
		defaults = {
			age = 0,
			shape = "urn",
			height = 0.45,
			radius = 0.22,
			base = 0.14,
			wall = 0.012,
			lip = 0.015,
			lip_height = 0.03,
			soil = 0.05,
			filled = true,
			sides = 32,
			mass = 1,
			material = "ceramic_blue_white",
			soil_material = "soil",
			tile = 0.5,
		},
		build = function(config)
			local mesh, soil = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local h, r, wall = config.height, config.radius, config.wall
			local lip_y = h - config.lip_height
			local floor_y = config.filled and h - config.soil or wall

			if config.shape == "square" then
				local half = r

				for _, side in ipairs{-1, 1} do
					mesh:Box(side * (half - wall / 2), h / 2, 0, wall, h, half * 2, 0.006, config.tile)
					mesh:Box(
						0,
						h / 2,
						side * (half - wall / 2),
						half * 2 - wall * 2,
						h,
						wall,
						0.006,
						config.tile
					)
				end

				mesh:Box(
					0,
					floor_y / 2,
					0,
					half * 2 - wall * 2,
					floor_y,
					half * 2 - wall * 2,
					0,
					config.tile
				)

				if config.filled then
					local inner = half - wall

					soil:Patch(8, 8, function(a, b)
						local x, z = (b * 2 - 1) * inner, (a * 2 - 1) * inner
						return x,
						floor_y + (1 - (x / inner) ^ 2) * (1 - (z / inner) ^ 2) * 0.02,
						z,
						x / 0.5,
						z / 0.5
					end)
				end

				collision:Box(0, h / 2, 0, half * 2, h, half * 2)
			else
				local shape = SHAPES[config.shape](lip_y, r, config.base)
				shape[#shape + 1] = {r, lip_y}

				local function radius_at(y)
					for i = 2, #shape do
						local a, b = shape[i - 1], shape[i]

						if y <= b[2] then
							return a[1] + (b[1] - a[1]) * (y - a[2]) / (b[2] - a[2])
						end
					end

					return r
				end

				local profile = {{0, 0}, {config.base - 0.008, 0}}

				for i, p in ipairs(shape) do
					if i == 1 then
						profile[#profile + 1] = {p[1], 0.008}
					else
						profile[#profile + 1] = p
					end
				end

				local lip = r + config.lip
				profile[#profile + 1] = {lip, lip_y}
				profile[#profile + 1] = {lip, lip_y}
				profile[#profile + 1] = {lip, h}
				profile[#profile + 1] = {lip, h}
				profile[#profile + 1] = {r - wall, h}
				profile[#profile + 1] = {r - wall, h}

				for i = #shape, 1, -1 do
					if shape[i][2] > floor_y then
						profile[#profile + 1] = {shape[i][1] - wall, shape[i][2]}
					end
				end

				local floor_r = radius_at(floor_y) - wall
				profile[#profile + 1] = {floor_r, floor_y}

				if config.filled then
					soil:Lathe(
						{{floor_r, floor_y}, {floor_r * 0.6, floor_y + 0.012}, {0, floor_y + 0.018}},
						config.sides,
						0.5
					)
				else
					profile[#profile + 1] = {floor_r, floor_y}
					profile[#profile + 1] = {0, floor_y}
				end

				mesh:Lathe(profile, config.sides, config.tile)
				local points = {}

				for i = 0, 11 do
					local angle = i / 12 * pi * 2

					for _, p in ipairs(profile) do
						points[#points + 1] = {cos(angle) * p[1], p[2], sin(angle) * p[1]}
					end
				end

				collision:Points(points)
			end

			local parts = {
				{
					mesh = mesh:Build{name = "props_pot", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
			}

			if not soil:IsEmpty() then
				parts[2] = {
					mesh = soil:Build{name = "props_pot_soil", static = true},
					material = props.GetMaterial(config.soil_material, config.age),
				}
			end

			local surface = props.materials[config.material].material.SurfaceType
			parts.physics = collision:Build(
				config.filled and
					{
						MotionType = "static",
						CollisionMargin = furniture.MARGIN,
						Friction = 0.7,
						SurfaceType = surface,
					} or
					{
						Mass = config.mass,
						AutomaticMass = false,
						CollisionMargin = furniture.MARGIN,
						Friction = 0.6,
						Restitution = 0.1,
						SurfaceType = surface,
					}
			)
			return parts
		end,
	}
)
props.AddPreset("garden", "pot_urn_blue", "pot", {seed = 1})
props.AddPreset(
	"garden",
	"pot_urn_celadon",
	"pot",
	{seed = 2, height = 0.7, radius = 0.3, base = 0.2, material = "ceramic_celadon"}
)
props.AddPreset(
	"garden",
	"pot_urn_brown",
	"pot",
	{seed = 3, height = 0.38, radius = 0.2, base = 0.13, material = "ceramic_brown"}
)
props.AddPreset(
	"garden",
	"pot_terracotta",
	"pot",
	{
		seed = 4,
		shape = "cylinder",
		height = 0.32,
		radius = 0.18,
		base = 0.12,
		wall = 0.014,
		material = "terracotta",
	}
)
props.AddPreset(
	"garden",
	"pot_terracotta_large",
	"pot",
	{
		seed = 5,
		shape = "cylinder",
		height = 0.55,
		radius = 0.3,
		base = 0.2,
		wall = 0.02,
		lip = 0.025,
		lip_height = 0.06,
		material = "terracotta",
		age = 0.5,
	}
)
props.AddPreset(
	"garden",
	"pot_bowl_bonsai",
	"pot",
	{
		seed = 6,
		shape = "bowl",
		height = 0.2,
		radius = 0.36,
		base = 0.24,
		lip = 0.012,
		lip_height = 0.02,
		soil = 0.03,
		material = "ceramic_cobalt",
	}
)
props.AddPreset(
	"garden",
	"pot_bowl_terracotta",
	"pot",
	{
		seed = 7,
		shape = "bowl",
		height = 0.28,
		radius = 0.42,
		base = 0.24,
		wall = 0.018,
		lip = 0.03,
		lip_height = 0.04,
		material = "terracotta",
		age = 0.25,
	}
)
props.AddPreset(
	"garden",
	"pot_plastic_black",
	"pot",
	{
		seed = 8,
		shape = "cylinder",
		height = 0.24,
		radius = 0.13,
		base = 0.1,
		wall = 0.004,
		lip = 0.01,
		lip_height = 0.015,
		material = "rubber_black",
		age = 0.5,
	}
)
props.AddPreset(
	"garden",
	"planter_square_concrete",
	"pot",
	{
		seed = 9,
		shape = "square",
		height = 0.45,
		radius = 0.25,
		wall = 0.05,
		material = "concrete_grey",
		age = 0.5,
	}
)
props.AddPreset(
	"garden",
	"bed_brick",
	"tree_planter",
	{
		seed = 10,
		width = 2.4,
		depth = 0.9,
		height = 0.14,
		stone_width = 0.1,
		stone_length = 0.22,
		soil = 0.03,
		material = "brick",
		age = 0.5,
	}
)
props.AddPreset(
	"household",
	"basin_red",
	"pot",
	{
		seed = 11,
		shape = "bowl",
		filled = false,
		height = 0.16,
		radius = 0.3,
		base = 0.2,
		wall = 0.004,
		lip = 0.014,
		lip_height = 0.012,
		mass = 0.4,
		material = "plastic_red",
	}
)
props.AddPreset(
	"household",
	"bucket_white",
	"pot",
	{
		seed = 12,
		shape = "cylinder",
		filled = false,
		height = 0.33,
		radius = 0.15,
		base = 0.125,
		wall = 0.004,
		lip = 0.01,
		lip_height = 0.03,
		mass = 0.6,
		material = "plastic_white",
		age = 0.5,
	}
)
return garden
