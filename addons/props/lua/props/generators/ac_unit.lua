local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local building = import("lua/props/building.lua")
local sin, cos, pi = math.sin, math.cos, math.pi
props.AddGenerator(
	"ac_unit",
	{
		category = "building",
		defaults = {
			age = 0,
			width = 0.78,
			tall = 0.54,
			deep = 0.26,
			gap = 0.06,
			fan = 0.2,
			material = "plastic_white",
			grille_material = "metal_steel",
			bracket_material = "metal_rusty",
			pipe_material = "rubber_black",
		},
		build = function(config)
			local body, grille, brackets, pipes = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local w, h, d, gap = config.width, config.tall, config.deep, config.gap
			local y0, front = 0.06, -(gap + d)
			body:Box(0, y0 + h / 2, -gap - d / 2, w, h, d, 0.015, 0.3)
			collision:Box(0, y0 + h / 2, -gap - d / 2, w, h, d)
			local fx, fy, r = -w * 0.14, y0 + h / 2, config.fan
			local first = grille:Lathe({{r + 0.01, -0.003}, {r + 0.01, 0.014}, {r - 0.01, 0.006}, {0, 0.004}}, 24, 0.3)
			grille:Transform(first, {1, 0, 0}, {0, 0, -1}, {0, 1, 0}, {fx, fy, front - 0.001})

			for ring = 0.05, r, 0.035 do
				local loop = {}

				for i = 0, 24 do
					local angle = i / 24 * pi * 2
					loop[#loop + 1] = {fx + cos(angle) * ring, fy + sin(angle) * ring, front - 0.014, 0.0025, 0, 0, 1}
				end

				grille:Tube(loop, {sides = 4, u_repeat = 1, v_length = 0.3})
			end

			for _, angle in ipairs{0, pi / 2} do
				building.Pipe(
					grille,
					{fx - cos(angle) * (r + 0.012), fy - sin(angle) * (r + 0.012), front - 0.014},
					{fx + cos(angle) * (r + 0.012), fy + sin(angle) * (r + 0.012), front - 0.014},
					0.003,
					4
				)
			end

			for y = y0 + 0.08, y0 + h - 0.08, 0.035 do
				grille:Box(w * 0.31, y, front - 0.003, w * 0.28, 0.012, 0.008, 0.002, 0.3)
			end

			for _, side in ipairs{-1, 1} do
				local x = side * w * 0.36
				brackets:Box(x, 0.2, -0.015, 0.035, 0.4, 0.03, 0.003, 0.3)
				brackets:Box(x, y0 - 0.015, -(gap + d + 0.04) / 2, 0.035, 0.03, gap + d + 0.04, 0.003, 0.3)
				building.Pipe(brackets, {x, 0.36, -0.03}, {x, y0 - 0.015, -(gap + d) * 0.8}, 0.01, 4)
				collision:Box(x, y0 / 2, -(gap + d + 0.04) / 2, 0.035, y0, gap + d + 0.04)
			end

			local px = w / 2 + 0.04
			pipes:Tube(
				{
					{w / 2 - 0.02, y0 + 0.1, -gap - d * 0.3, 0.012, 0, 0, 1},
					{px, y0 + 0.1, -gap - d * 0.3, 0.012, 0, 0, 1},
					{px, y0 + 0.14, -gap * 0.5, 0.012, 0, 0, 1},
					{px, y0 + 0.5, -0.015, 0.012, 0, 0, 1},
					{px, y0 + 1.2, -0.015, 0.012, 0, 0, 1},
				},
				{sides = 6, u_repeat = 1, v_length = 0.3}
			)
			local parts = building.Collect(
				{
					{body, config.material},
					{grille, config.grille_material},
					{brackets, config.bracket_material},
					{pipes, config.pipe_material},
				},
				"props_ac_unit",
				config.age
			)
			parts.physics = collision:Build(building.WallBody("plastic"))
			return parts
		end,
	}
)
props.AddPreset("building", "ac_unit", "ac_unit", {seed = 1})
props.AddPreset(
	"building",
	"ac_unit_old",
	"ac_unit",
	{seed = 2, age = 1, width = 0.7, tall = 0.5}
)
