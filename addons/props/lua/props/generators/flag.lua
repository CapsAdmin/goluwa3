local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local flags = import("lua/props/flags.lua")
props.AddGenerator(
	"flag",
	{
		category = "street",
		hangs = true,
		defaults = {
			age = 0,
			size = {1.2, 0.8},
			sag = 0.04,
			columns = 24,
			rows = 16,
			cord = 0.003,
			material = "flag_vietnam",
			cord_material = "rope_flags",
			tile = 0.25,
		},
		build = function(config, rng)
			local cloth, cord = MeshBuilder.New(), MeshBuilder.New()
			local width, height = config.size[1], config.size[2]

			local function top(s)
				return height - config.sag * 4 * s * (1 - s)
			end

			cloth:Patch(config.columns, config.rows, function(s, t)
				return (s - 0.5) * width, top(s) * (1 - t), 0, s, t
			end)

			local pins = {}

			for i = 0, config.columns do
				local s = i / config.columns
				pins[#pins + 1] = {(s - 0.5) * width, top(s), 0}
			end

			local path = {}

			for i = -2, 22 do
				local s = i / 20
				path[#path + 1] = {
					(
						s - 0.5
					) * width,
					top(math.clamp(s, 0, 1)) + config.cord,
					0,
					config.cord,
				}
			end

			cord:Tube(path, {sides = 5, v_length = config.tile})
			local collision = Collision.New()
			collision:Tube(
				{-0.6 * width, height + config.cord, 0},
				{0.6 * width, height + config.cord, 0},
				0.01
			)
			return {
				{
					mesh = cloth:Build{name = "props_flag", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = cord:Build{name = "props_flag_cord", static = true},
					material = props.GetMaterial(config.cord_material, config.age),
				},
				physics = collision:Build(flags.CLOTH),
				cloth = {sheets = {1}, pins = pins},
			}
		end,
	}
)
props.AddPreset("street", "flag_vietnam_hanging", "flag", {seed = 1})
props.AddPreset("street", "flag_party_hanging", "flag", {seed = 2, material = "flag_party"})
