local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local sin, cos, pi = math.sin, math.cos, math.pi
props.AddGenerator(
	"light_stand",
	{
		category = "studio",
		keep = 32,
		defaults = {
			height = 2,
			spread = 0.5,
			hub = 0.55,
			radius = 0.015,
			sections = 3,
			material = "metal_iron_black",
			foot_material = "rubber_black",
		},
		build = function(config)
			local steel, rubber = MeshBuilder.New(), MeshBuilder.New()
			local hub = math.min(config.hub, config.height * 0.5)
			local base = hub * 0.35

			for i = 1, config.sections do
				local from = i == 1 and
					base * 0.6 or
					base + (
						config.height - base
					) * (
						i - 1
					) / config.sections
				local to = base + (config.height - base) * i / config.sections
				local radius = config.radius * (1 - (i - 1) * 0.2)
				steel:Tube(
					{{0, from, 0, radius, 0, 0, 1}, {0, to, 0, radius, 0, 0, 1}},
					{sides = 12, v_length = 0.3}
				)

				if i < config.sections then
					steel:Lathe(
						{
							{radius, to - 0.03},
							{radius * 1.7, to - 0.03},
							{radius * 1.7, to + 0.01},
							{radius * 0.7, to + 0.01},
						},
						12,
						0.3
					)
				end
			end

			steel:Lathe(
				{
					{config.radius, hub - 0.025},
					{config.radius * 2, hub - 0.025},
					{config.radius * 2, hub + 0.025},
					{config.radius, hub + 0.025},
				},
				12,
				0.3
			)

			for i = 0, 2 do
				local angle = i / 3 * pi * 2 + pi / 2
				local x, z = cos(angle), sin(angle)
				local foot = {x * config.spread, 0.012, z * config.spread}
				local joint = {foot[1] * 0.5, (foot[2] + hub) * 0.5, foot[3] * 0.5}
				steel:Tube(
					{{0, hub, 0, 0.009, 0, 0, 1}, {foot[1], foot[2], foot[3], 0.009, 0, 0, 1}},
					{sides = 8, v_length = 0.3}
				)
				steel:Tube(
					{{0, base, 0, 0.006, 0, 0, 1}, {joint[1], joint[2], joint[3], 0.006, 0, 0, 1}},
					{sides = 8, v_length = 0.3}
				)
				rubber:Box(foot[1], 0.012, foot[3], 0.03, 0.024, 0.03, 0.005, 0.3)
			end

			return {
				{
					mesh = steel:Build{name = "props_light_stand", static = true},
					material = props.GetMaterial(config.material),
				},
				{
					mesh = rubber:Build{name = "props_light_stand_feet", static = true},
					material = props.GetMaterial(config.foot_material),
				},
			}
		end,
	}
)
