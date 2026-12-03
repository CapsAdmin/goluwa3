local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local trees = import("lua/foliage/trees.lua")
local cos, sin, rad, max = math.cos, math.sin, math.rad, math.max
local UP = Vec3(0, 1, 0)

foliage.AddGenerator(
	"palm",
	{
		category = "trees",
		defaults = {
			height = {7, 11},
			trunk_radius = 0.02,
			taper = 0.35,
			flare = 0.6,
			lean = {5, 18},
			curve = {6, 18},
			bark = "palm_bark",
			bark_tile = 0.9,
			fronds = {14, 18},
			pitch = {15, 105},
			frond_length = {3.2, 4.2},
			frond_width = 0.5,
			fold = 22,
			droop = 0.28,
			frond_flex = 0.2,
			frond_bend = 0.35,
			frond_material = "palm_frond",
			dead_fronds = {2, 4},
			dry_material = "palm_frond_dry",
			fruit = {3, 7},
		},
		build = function(config, rng)
			local height = rng:Pick(config.height)
			local trunk_rng = rng:Fork("trunk")
			local wood = MeshBuilder.New()
			local fronds = MeshBuilder.New()
			local dry = MeshBuilder.New()
			local fruit = MeshBuilder.New()
			local azimuth = trunk_rng:Next() * math.pi * 2
			local lean = rad(trunk_rng:Pick(config.lean))
			local dir = Vec3(sin(lean) * cos(azimuth), cos(lean), sin(lean) * sin(azimuth))
			local radius = height * config.trunk_radius
			local points = trees.Grow(
				trunk_rng,
				Vec3(0, -0.3, 0),
				dir,
				height,
				radius,
				{taper = config.taper, curve = trunk_rng:Pick(config.curve), noise = 2},
				16
			)

			for _, point in ipairs(points) do
				point.radius = point.radius * (1 + config.flare * math.exp(-(point.pos.y + 0.3) / 0.6))
			end

			trees.AddTube(
				wood,
				points,
				10,
				config.bark_tile,
				0,
				function()
					return 1
				end,
				true
			)

			local top = points[#points]
			local frond_rng = rng:Fork("fronds")
			local count = frond_rng:Int(config.fronds[1], config.fronds[2])
			local golden = rad(137.5)
			local spin = frond_rng:Next() * math.pi * 2

			for i = 1, count do
				local k = (i - 1) / max(count - 1, 1)
				local pitch = rad(
					config.pitch[1] + (
							config.pitch[2] - config.pitch[1]
						) * k + (
							frond_rng:Next() - 0.5
						) * 12
				)
				local yaw = spin + i * golden
				local out = Vec3(cos(yaw), 0, sin(yaw))
				local frond_dir = (UP * cos(pitch) + out * sin(pitch)):GetNormalized()
				local length = frond_rng:Pick(config.frond_length) * (0.75 + 0.25 * k)
				trees.AddFrond(
					fronds,
					frond_rng,
					top.pos + out * (top.radius * 0.5),
					frond_dir,
					length,
					config.frond_width,
					config.fold,
					config.droop * (0.5 + k),
					-10,
					12,
					frond_rng:Next(),
					config.frond_flex,
					top.pos,
					config.frond_bend
				)
			end

			for _ = 1, frond_rng:Int(config.dead_fronds[1], config.dead_fronds[2]) do
				local yaw = frond_rng:Next() * math.pi * 2
				local out = Vec3(cos(yaw), 0, sin(yaw))
				local frond_dir = (UP * -0.9 + out * 0.35):GetNormalized()
				trees.AddFrond(
					dry,
					frond_rng,
					top.pos - UP * 0.1 + out * top.radius,
					frond_dir,
					frond_rng:Pick(config.frond_length) * 0.6,
					config.frond_width * 0.6,
					10,
					0.05,
					0,
					6,
					frond_rng:Next(),
					config.frond_flex,
					top.pos,
					config.frond_bend
				)
			end

			local fruit_rng = rng:Fork("fruit")

			for _ = 1, fruit_rng:Int(config.fruit[1], config.fruit[2]) do
				local yaw = fruit_rng:Next() * math.pi * 2
				local offset = Vec3(cos(yaw), 0, sin(yaw)) * (
						top.radius + 0.08
					) - UP * fruit_rng:Range(0.1, 0.35)
				local ball = top.pos + offset
				local hang = (top.pos + ball) * 0.5
				fruit:SetChain(top.pos.x, top.pos.y, top.pos.z, hang.x, hang.y, hang.z, ball.x, ball.y, ball.z)
				trees.AddBall(fruit, ball, fruit_rng:Range(0.09, 0.12), 6, 8, 0, 1)
				fruit:ClearChain()
			end

			local root = trees.RootChain(points)
			local parts = {
				{
					mesh = wood:Build{bend_height = height, name = "foliage_palm_trunk", root_chain = root},
					material = foliage.GetMaterial(config.bark),
				},
				{
					mesh = fronds:Build{bend_height = height, name = "foliage_palm_fronds", root_chain = root},
					material = foliage.GetMaterial(config.frond_material),
				},
			}

			if not dry:IsEmpty() then
				parts[#parts + 1] = {
					mesh = dry:Build{bend_height = height, name = "foliage_palm_dry", root_chain = root},
					material = foliage.GetMaterial(config.dry_material),
				}
			end

			if not fruit:IsEmpty() then
				parts[#parts + 1] = {
					mesh = fruit:Build{bend_height = height, name = "foliage_palm_fruit", root_chain = root},
					material = foliage.GetMaterial("coconut"),
				}
			end

			return parts
		end,
	}
)
foliage.AddPreset("trees", "palm_a", "palm", {seed = 1})
foliage.AddPreset("trees", "palm_b", "palm", {seed = 2})
foliage.AddPreset("trees", "palm_c", "palm", {seed = 3, fruit = {0, 0}})
