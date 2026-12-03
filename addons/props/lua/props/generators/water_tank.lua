local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local building = import("lua/props/building.lua")
local sin, cos, pi = math.sin, math.cos, math.pi
props.AddGenerator(
	"water_tank",
	{
		category = "building",
		defaults = {
			age = 0,
			style = "horizontal",
			radius = 0.45,
			length = 1.5,
			stand = 0.25,
			material = "metal_polished",
			stand_material = "metal_rusty",
		},
		build = function(config)
			local tank, stand = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local R, L = config.radius, config.length
			local profile = {
				{0, 0},
				{R * 0.55, 0.03},
				{R * 0.9, 0.1},
				{R, 0.18},
				{R, L - 0.18},
				{R * 0.9, L - 0.1},
				{R * 0.55, L - 0.03},
				{0, L},
			}

			if config.style == "horizontal" then
				local cy = config.stand + R
				local first = tank:Lathe(profile, 32, 1)
				tank:Transform(first, {0, 1, 0}, {1, 0, 0}, {0, 0, -1}, {-L / 2, cy, 0})

				for _, x in ipairs{-L / 3, L / 3} do
					local loop = {}

					for i = 0, 32 do
						local angle = i / 32 * pi * 2
						loop[#loop + 1] = {x, cy + cos(angle) * (R + 0.006), sin(angle) * (R + 0.006), 0.012, 0, 0, 1}
					end

					tank:Tube(loop, {sides = 4, u_repeat = 1, v_length = 0.5})
					stand:Box(x, config.stand - 0.02, 0, 0.05, 0.05, R * 1.6, 0.004, 0.5)

					for _, z in ipairs{-R * 0.75, R * 0.75} do
						stand:Box(x, (config.stand - 0.02) / 2, z, 0.05, config.stand - 0.02, 0.05, 0.004, 0.5)
					end
				end

				first = tank:Lathe({{0.04, 0}, {0.04, 0.12}, {0.06, 0.12}, {0.06, 0.18}, {0, 0.18}}, 12, 0.3)
				tank:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {L * 0.2, cy + R - 0.02, 0})
				building.Pipe(stand, {-L * 0.3, cy - R + 0.02, 0}, {-L * 0.3, 0.05, 0}, 0.02, 8)
				collision:Box(0, cy, 0, L, R * 2, R * 2)
				collision:Box(0, config.stand / 2, 0, L * 0.7, config.stand, R * 1.6)
			else
				local first = tank:Lathe(
					{
						{0, 0},
						{R * 0.97, 0},
						{R, 0.04},
						{R, L - 0.08},
						{R * 0.7, L},
						{0.18, L + 0.04},
						{0.18, L + 0.1},
						{0, L + 0.11},
					},
					32,
					1
				)
				tank:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {0, config.stand, 0})

				for _, y in ipairs{L * 0.3, L * 0.7} do
					local loop = {}

					for i = 0, 32 do
						local angle = i / 32 * pi * 2
						loop[#loop + 1] = {
							cos(angle) * (
								R + 0.006
							),
							config.stand + y,
							sin(angle) * (
								R + 0.006
							),
							0.012,
							0,
							0,
							1,
						}
					end

					tank:Tube(loop, {sides = 4, u_repeat = 1, v_length = 0.5})
				end

				for i = 0, 3 do
					local angle = i / 4 * pi * 2 + pi / 4
					local x, z = cos(angle) * R * 0.75, sin(angle) * R * 0.75
					stand:Box(x, config.stand / 2, z, 0.05, config.stand, 0.05, 0.004, 0.5)
				end

				stand:Box(0, config.stand - 0.025, 0, R * 1.3, 0.05, 0.05, 0.004, 0.5)
				stand:Box(0, config.stand - 0.025, 0, 0.05, 0.05, R * 1.3, 0.004, 0.5)
				collision:Box(0, config.stand + (L + 0.11) / 2, 0, R * 2, L + 0.11, R * 2)
				collision:Box(0, config.stand / 2, 0, R * 1.5, config.stand, R * 1.5)
			end

			local parts = building.Collect(
				{{tank, config.material}, {stand, config.stand_material}},
				"props_water_tank",
				config.age
			)
			parts.physics = collision:Build(building.WallBody("metal"))
			return parts
		end,
	}
)
props.AddPreset("building", "water_tank", "water_tank", {seed = 1})
props.AddPreset(
	"building",
	"water_tank_upright",
	"water_tank",
	{seed = 2, style = "vertical", radius = 0.5, length = 1.3, age = 0.5}
)
