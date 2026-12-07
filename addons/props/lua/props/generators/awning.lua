local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local building = import("lua/props/building.lua")
local sin, pi, floor = math.sin, math.pi, math.floor
props.AddGenerator(
	"awning",
	{
		category = "building",
		mounts = {"-y", "+z"},
		defaults = {
			age = 0,
			style = "canvas",
			width = 3.6,
			projection = 1.6,
			slope = 0.6,
			valance = 0.25,
			front = 2.5,
			stripe = 0.3,
			material = "canvas_red",
			material2 = "canvas_white",
			frame_material = "aluminium_white",
		},
		build = function(config, rng)
			local fabric, fabric2, frame = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local W, P, S = config.width, config.projection, config.slope
			local edge = config.style == "canvas" and config.valance or config.front
			local back = edge + S
			local hull = {}

			for _, x in ipairs{-W / 2, W / 2} do
				for _, p in ipairs{{back, 0}, {edge, -P}} do
					hull[#hull + 1] = {x, p[1], p[2]}
					hull[#hull + 1] = {x, p[1] - 0.03, p[2]}
				end

				if config.style == "canvas" then hull[#hull + 1] = {x, 0, -P} end
			end

			collision:Points(hull)

			if config.style == "canvas" then
				local count = math.max(1, floor(W / config.stripe + 0.5))
				local stripe = W / count
				local sag = rng:Range(0.02, 0.05)

				for i = 0, count - 1 do
					local mesh = i % 2 == 0 and fabric or fabric2
					local x0 = -W / 2 + i * stripe

					mesh:Patch(2, 8, function(s, t)
						local x = x0 + s * stripe
						return x,
						back + (edge - back) * t - sag * math.sin(pi * t),
						-P * t,
						x / 1.5,
						t * P / 1.5
					end)

					mesh:Patch(2, 3, function(s, t)
						local x = x0 + s * stripe
						local scallop = 0.05 * math.abs(sin((x + W / 2) / stripe * pi))
						return x, edge - (edge - scallop) * t, -P, x / 1.5, t * edge / 1.5
					end)
				end

				frame:Box(0, back + 0.07, -0.07, W + 0.06, 0.14, 0.14, 0.02, 0.5)
				building.Pipe(frame, {-W / 2, edge, -P + 0.02}, {W / 2, edge, -P + 0.02}, 0.02, 8)

				for _, side in ipairs{-1, 1} do
					local x = side * (W / 2 - 0.15)
					building.Pipe(frame, {x, back - 0.7, -0.01}, {x, edge + 0.01, -P + 0.03}, 0.015, 6)
					frame:Box(x, back - 0.7, -0.02, 0.08, 0.12, 0.04, 0.005, 0.5)
				end
			else
				local count = math.max(2, floor(W / 1.2) + 1)

				for i = 0, count - 1 do
					local x = -W / 2 + 0.05 + i * (W - 0.1) / (count - 1)
					building.Pipe(frame, {x, back - 0.03, 0}, {x, edge - 0.03, -P}, 0.025, 4)
				end

				building.Pipe(frame, {-W / 2, edge - 0.06, -P + 0.03}, {W / 2, edge - 0.06, -P + 0.03}, 0.03, 4)

				for _, side in ipairs{-1, 1} do
					local x = side * (W / 2 - 0.05)
					building.Pipe(frame, {x, 0, -P + 0.03}, {x, edge - 0.03, -P + 0.03}, 0.03, 8)
					collision:Tube({x, 0, -P + 0.03}, {x, edge - 0.03, -P + 0.03}, 0.03)
				end
			end

			local parts = building.Collect(
				{
					{fabric, config.material},
					{
						fabric2,
						config.style == "canvas" and
						config.material2 or
						config.material,
					},
					{frame, config.frame_material},
				},
				"props_awning",
				config.age
			)

			if config.style == "sheet" then
				props.AddCorrugatedSheet(
					parts,
					"props_awning_sheet",
					config.material,
					config.age,
					W,
					function(s, t)
						local x = (s - 0.5) * W
						return x,
						back + (edge - back) * t,
						-P * t - 0.05 * t,
						x,
						t * P
					end
				)
			end

			parts.physics = collision:Build(building.WallBody(config.style == "canvas" and "carpet" or "metal"))
			return parts
		end,
	}
)
props.AddPreset("building", "awning_red_stripes", "awning", {seed = 1})
props.AddPreset(
	"building",
	"awning_green_stripes",
	"awning",
	{seed = 2, material = "canvas_green", age = 0.5, width = 3}
)
props.AddPreset(
	"building",
	"awning_sheet_red",
	"awning",
	{
		seed = 3,
		style = "sheet",
		projection = 2.6,
		slope = 0.5,
		material = "metal_sheet_red",
		frame_material = "metal_rusty",
		age = 0.5,
	}
)
props.AddPreset(
	"building",
	"awning_sheet_blue",
	"awning",
	{
		seed = 4,
		style = "sheet",
		projection = 2.2,
		material = "metal_sheet_blue",
		frame_material = "metal_painted_green",
		age = 0.25,
	}
)
