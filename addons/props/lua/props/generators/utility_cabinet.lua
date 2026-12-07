local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local building = import("lua/props/building.lua")
local signs = import("lua/props/signs.lua")
local sin, cos, rad = math.sin, math.cos, math.rad
local YELLOW, BLACK = {0.96, 0.76, 0.08}, {0.04, 0.04, 0.04}
local WARNING = {
	size = {0.11, 0.1},
	radius = 0.006,
	color = YELLOW,
	roughness = 0.45,
	layers = {
		{
			shape = "polygon",
			points = {0, 0.038, 0.044, -0.034, -0.044, -0.034},
			color = BLACK,
		},
		{
			shape = "polygon",
			points = {0, 0.024, 0.031, -0.027, -0.031, -0.027},
			color = YELLOW,
		},
		{
			shape = "polygon",
			points = {
				0.006,
				0.018,
				-0.011,
				-0.006,
				-0.001,
				-0.006,
				-0.007,
				-0.024,
				0.011,
				0.002,
				0.001,
				0.002,
			},
			color = BLACK,
		},
	},
}

local function decal(mesh, w, h, x, y, z)
	mesh:Slab(
		{{{0, 0}, {1, 0}, {1, 1}, {0, 1}}},
		0.0005,
		function(u, v, t)
			return x + (u - 0.5) * w, y + (0.5 - v) * h, z - t
		end,
		1
	)
end

props.AddGenerator(
	"utility_cabinet",
	{
		category = "street",
		defaults = {
			age = 0,
			width = 0.42,
			body_height = 0.64,
			depth = 0.22,
			plinth = 0.55,
			hood = 10,
			notice = true,
			material = "metal_painted_white",
			plinth_material = "concrete",
			trim_material = "metal_steel",
			conduit_material = "plastic_black",
			notice_material = "flyer_white",
		},
		build = function(config)
			local body, plinth, trim, conduit, notice = MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New(),
			MeshBuilder.New()
			local sticker = MeshBuilder.New()
			local collision = Collision.New()
			local W, H, D, P = config.width, config.body_height, config.depth, config.plinth
			local y0 = P
			local cy = y0 + H / 2
			local front = -D / 2
			plinth:Box(0, P / 2, 0.01, W - 0.06, P, D - 0.02, 0.01, 0.5)
			plinth:Box(0, 0.03, 0.01, W + 0.02, 0.06, D + 0.06, 0.008, 0.5)
			collision:Box(0, P / 2, 0.01, W - 0.06, P, D - 0.02)
			collision:Box(0, 0.03, 0.01, W + 0.02, 0.06, D + 0.06)
			body:Box(0, cy, 0, W, H, D, 0.006, 0.5)
			body:Box(0, cy, front - 0.005, W - 0.035, H - 0.05, 0.01, 0.003, 0.5)
			collision:Box(0, cy, 0, W, H, D)
			local a = rad(config.hood)
			local c, s, t = cos(a), sin(a), math.tan(a)
			local hood_depth = D + 0.06
			local hood_y = y0 + H + 0.004 + 0.007 * c - t * (-D / 2 + 0.015 - 0.007 * s)
			local first = body:Box(0, 0, 0, W + 0.05, 0.014, hood_depth, 0.003, 0.5)
			body:Transform(first, {1, 0, 0}, {0, c, -s}, {0, s, c}, {0, hood_y, -0.015})
			first = body:Extrude(
				{
					{-D / 2 + 0.005, 0},
					{D / 2 - 0.005, 0},
					{D / 2 - 0.005, 0.007 + t * D},
					{-D / 2 + 0.005, 0.007},
				},
				W - 0.01,
				0,
				0.5
			)
			body:Transform(first, {0, 0, 1}, {1, 0, 0}, {0, 1, 0}, {-(W - 0.01) / 2, y0 + H, 0})
			collision:Box(0, y0 + H + 0.025, 0, W, 0.05, D)

			for _, side in ipairs{-1, 1} do
				for k = 0, 3 do
					local slat = body:Box(0, 0, 0, 0.006, 0.012, D * 0.5, 0.001, 0.5)
					body:Transform(
						slat,
						{1, 0, 0},
						{0, cos(0.6), sin(0.6)},
						{0, -sin(0.6), cos(0.6)},
						{side * (W / 2 + 0.003), y0 + H * 0.62 + k * 0.022, 0}
					)
				end
			end

			for _, y in ipairs{cy - H * 0.3, cy + H * 0.3} do
				building.Pipe(
					trim,
					{W / 2 - 0.012, y - 0.03, front - 0.0065},
					{W / 2 - 0.012, y + 0.03, front - 0.0065},
					0.007,
					8
				)
			end

			trim:Box(-W / 2 + 0.05, cy, front - 0.014, 0.022, 0.09, 0.012, 0.003, 0.3)
			local lock = trim:Lathe({{0, 0}, {0.011, 0}, {0.011, 0.012}, {0.008, 0.016}, {0, 0.016}}, 12, 0.3)
			trim:Transform(lock, {1, 0, 0}, {0, 0, 1}, {0, -1, 0}, {-W / 2 + 0.05, cy + 0.07, front - 0.009})
			building.Pipe(
				conduit,
				{W / 2 - 0.09, y0 + 0.02, D / 2 - 0.035},
				{W / 2 - 0.09, 0, D / 2 - 0.035},
				0.02,
				10
			)
			building.Pipe(
				conduit,
				{-W / 2 + 0.09, y0 + 0.02, D / 2 - 0.035},
				{-W / 2 + 0.09, 0, D / 2 - 0.035},
				0.016,
				10
			)
			decal(sticker, 0.11, 0.1, 0.04, cy + H * 0.26, front - 0.0098)

			if config.notice then
				decal(notice, 0.15, 0.21, 0.03, cy - H * 0.08, front - 0.0098)
			end

			local parts = building.Collect(
				{
					{body, config.material},
					{plinth, config.plinth_material},
					{trim, config.trim_material},
					{conduit, config.conduit_material},
					{notice, config.notice_material},
				},
				"props_utility_cabinet",
				config.age
			)
			parts[#parts + 1] = {
				mesh = sticker:Build{name = "props_utility_cabinet_sticker", static = true},
				material = signs.Material(WARNING),
			}
			parts.physics = collision:Build(building.WallBody("metal"))
			return parts
		end,
	}
)
props.AddPreset("street", "utility_cabinet", "utility_cabinet", {seed = 1, age = 0.5})
