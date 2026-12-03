local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local flags = import("lua/props/flags.lua")
local sin, pi = math.sin, math.pi
props.AddGenerator(
	"flag",
	{
		category = "street",
		hangs = true,
		defaults = {
			age = 0,
			size = {1.2, 0.8},
			sag = 0.04,
			folds = 4,
			fold_depth = 0.035,
			cord = 0.003,
			material = "flag_vietnam",
			cord_material = "rope_flags",
			tile = 0.25,
		},
		build = function(config, rng)
			local cloth, cord = MeshBuilder.New(), MeshBuilder.New()
			local width, height = config.size[1], config.size[2]
			local shift = rng:Range(0, pi * 2)
			local phase = rng:Range(0, 1)

			local function top(s)
				return height - config.sag * 4 * s * (1 - s)
			end

			cloth:Patch(
				24,
				16,
				function(s, t)
					local fold = config.fold_depth * sin(pi * 2 * config.folds * s + shift) * (0.2 + 0.8 * t)
					return (s - 0.5) * width, top(s) * (1 - t), fold, s, t
				end,
				function(s, t)
					return t ^ 1.3, phase, 1 - 0.6 * t
				end
			)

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
					0,
					phase,
					1,
				}
			end

			cord:Tube(path, {sides = 5, v_length = config.tile})
			local collision = Collision.New()
			collision:Box(0, height / 2, 0, width, height, 0.03)
			return {
				{
					mesh = cloth:Build{name = "props_flag"},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = cord:Build{name = "props_flag_cord"},
					material = props.GetMaterial(config.cord_material, config.age),
				},
				physics = collision:Build(flags.CLOTH),
			}
		end,
	}
)
props.AddPreset("street", "flag_vietnam_hanging", "flag", {seed = 1})
props.AddPreset("street", "flag_party_hanging", "flag", {seed = 2, material = "flag_party"})
