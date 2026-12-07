local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local flags = import("lua/props/flags.lua")
local sin, pi = math.sin, math.pi
props.AddGenerator(
	"flag_pole",
	{
		category = "street",
		hangs = true,
		defaults = {
			age = 0,
			length = 1.8,
			angle = 40,
			radius = 0.012,
			size = {0.9, 0.6},
			spread = 18,
			folds = 3,
			fold_depth = 0.03,
			material = "flag_vietnam",
			pole_material = "metal_polished",
			bracket_material = "metal_rusty",
			tile = 0.25,
		},
		build = function(config, rng)
			local cloth, pole, bracket = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local a = math.rad(config.angle)
			local up, out = sin(a), math.cos(a)
			local length, r = config.length, config.radius

			local function along(d)
				return 0, d * up, -d * out
			end

			local tx, ty, tz = along(length)
			pole:Tube({{0, 0, -0.008, r}, {tx, ty, tz, r * 0.8}}, {sides = 10, v_length = config.tile})
			local first = pole.vertex_count
			pole:Lathe(
				{
					{0.0005, -0.025},
					{0.022, -0.012},
					{0.025, 0.002},
					{0.018, 0.018},
					{0.0005, 0.026},
				},
				12,
				config.tile
			)
			pole:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {tx, ty + 0.01, tz})
			bracket:Box(0, 0, -0.005, 0.07, 0.12, 0.01, 0.002, config.tile)
			bracket:Tube(
				{{0, 0, -0.01, r * 1.6}, {0, 0.12 * up, -0.12 * out, r * 1.6}},
				{sides = 8, v_length = config.tile}
			)
			collision:Tube({0, 0, -0.02}, {tx, ty, tz}, r * 1.5)
			collision:Box(0, 0, -0.005, 0.07, 0.12, 0.01)
			local width, height = config.size[1], config.size[2]
			local shift = rng:Range(0, pi * 2)
			local phase = rng:Range(0, 1)
			local side = rng:Sign()
			local top = length - 0.04

			cloth:Patch(
				16,
				10,
				function(sv, t)
					local hx, hy, hz = along(top - t * height)
					local fold = config.fold_depth * sin(pi * 2 * config.folds * sv + shift) * (0.2 + 0.8 * sv)
					local angle = math.rad(config.spread) * (1 - 0.4 * sv)
					return hx + side * sv * width * sin(angle),
					hy - sv * width * math.cos(angle),
					hz + fold,
					side > 0 and sv or 1 - sv,
					t
				end,
				function(sv)
					return sv ^ 1.3, phase, 1 - 0.7 * sv
				end
			)

			return {
				{
					mesh = pole:Build{name = "props_flag_pole", static = true},
					material = props.GetMaterial(config.pole_material, config.age),
				},
				{
					mesh = bracket:Build{name = "props_flag_pole_bracket", static = true},
					material = props.GetMaterial(config.bracket_material, config.age),
				},
				{
					mesh = cloth:Build{name = "props_flag_pole_cloth"},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build(flags.CLOTH),
			}
		end,
	}
)
props.AddPreset("street", "flag_pole_vietnam", "flag_pole", {seed = 5})
