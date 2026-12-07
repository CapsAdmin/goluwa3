local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local building = import("lua/props/building.lua")
local sin, cos, pi = math.sin, math.cos, math.pi
props.AddGenerator(
	"lighthouse",
	{
		category = "building",
		defaults = {
			age = 0.4,
			tower_height = 28,
			base_radius = 4,
			top_radius = 2.6,
			bands = 5,
			lantern_radius = 1.9,
			material = "paint_lighthouse_white",
			band_material = "paint_lighthouse_red",
			iron_material = "metal_iron_black",
			plinth_material = "concrete_grey",
			lens_material = "lamp_lens",
		},
		build = function(config)
			local white, red, iron, plinth, lens = MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New()
			local collision = Collision.New()
			local H, rb, rt, rl = config.tower_height, config.base_radius, config.top_radius, config.lantern_radius
			local deck = rt + 1.2
			plinth:Lathe({{0, 0}, {rb + 0.8, 0}, {rb + 0.8, 1.2}, {rb - 0.05, 1.25}}, 48, 2)

			for band = 0, config.bands - 1 do
				local y0 = 1.2 + band / config.bands * (H - 1.2)
				local y1 = 1.2 + (band + 1) / config.bands * (H - 1.2)
				local r0 = rb + (rt - rb) * (y0 - 1.2) / (H - 1.2)
				local r1 = rb + (rt - rb) * (y1 - 1.2) / (H - 1.2)
				local mesh = band % 2 == 0 and white or red
				mesh:Lathe({{r0, y0}, {r1, y1}}, 48, 2)
			end

			iron:Lathe(
				{{rt - 0.1, H - 0.6}, {deck, H - 0.15}, {deck, H + 0.2}, {deck - 0.05, H + 0.2}},
				48,
				1
			)
			iron:Lathe({{deck - 0.05, H + 0.2}, {0, H + 0.2}}, 48, 1)

			for i = 0, 31 do
				local a = i / 32 * pi * 2
				iron:Box(
					cos(a) * (deck - 0.1),
					H + 0.75,
					sin(a) * (deck - 0.1),
					0.06,
					1.1,
					0.06,
					0.005,
					0.5
				)
			end

			local rail = {}

			for i = 0, 48 do
				local a = i / 48 * pi * 2
				rail[#rail + 1] = {cos(a) * (deck - 0.1), H + 1.3, sin(a) * (deck - 0.1), 0.04, 0, 0, 1}
			end

			iron:Tube(rail, {sides = 6, u_repeat = 1, v_length = 0.5})
			red:Lathe({{rl, H + 0.2}, {rl, H + 0.9}, {rl - 0.1, H + 0.95}, {0, H + 0.95}}, 32, 1)

			for i = 0, 7 do
				local a = (i + 0.5) / 8 * pi * 2
				iron:Box(cos(a) * rl, H + 2.3, sin(a) * rl, 0.1, 2.8, 0.1, 0.01, 0.5)
			end

			for _, y in ipairs{H + 0.95, H + 3.7} do
				local ring = {}

				for i = 0, 32 do
					local a = i / 32 * pi * 2
					ring[#ring + 1] = {cos(a) * rl, y, sin(a) * rl, 0.07, 0, 0, 1}
				end

				iron:Tube(ring, {sides = 6, u_repeat = 1, v_length = 0.5})
			end

			iron:Lathe({{0.2, H + 0.9}, {0.2, H + 1.58}, {0, H + 1.58}}, 12, 0.5)
			lens:Lathe(
				{{0, H + 1.5}, {0.55, H + 1.6}, {0.7, H + 2.3}, {0.55, H + 3.0}, {0, H + 3.1}},
				24,
				1
			)
			red:Lathe(
				{
					{rl - 0.1, H + 3.7},
					{rl + 0.4, H + 3.7},
					{rl + 0.25, H + 4.0},
					{rl * 0.55, H + 5.0},
					{0.25, H + 5.6},
					{0, H + 5.7},
				},
				32,
				1
			)
			iron:Lathe(
				{{0, H + 5.6}, {0.18, H + 5.7}, {0.25, H + 5.95}, {0.18, H + 6.2}, {0, H + 6.3}},
				12,
				0.5
			)
			collision:Box(0, 0.6, 0, (rb + 0.8) * 2, 1.2, (rb + 0.8) * 2)
			collision:Tube({0, 1.2, 0}, {0, H, 0}, (rb + rt) / 2)
			collision:Box(0, H, 0, deck * 2, 0.4, deck * 2)
			collision:Tube({0, H + 0.2, 0}, {0, H + 3.7, 0}, rl)
			local parts = building.Collect(
				{
					{white, config.material},
					{red, config.band_material},
					{iron, config.iron_material},
					{plinth, config.plinth_material},
					{lens, config.lens_material},
				},
				"props_lighthouse",
				config.age
			)
			parts.physics = collision:Build(building.WallBody("concrete"))
			return parts
		end,
	}
)
props.AddPreset("building", "lighthouse", "lighthouse", {seed = 1})
