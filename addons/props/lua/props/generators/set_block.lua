local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local SIDES = 64
-- a solid box or drum that stands on the ground, for things to be put on
props.AddGenerator(
	"set_block",
	{
		category = "studio",
		keep = 32,
		defaults = {
			round = false,
			width = 0.45,
			depth = 0.45,
			height = 0.45,
			material = "studio_object",
		},
		build = function(config)
			local mesh, collision = MeshBuilder.New(), Collision.New()
			local width, depth, height = config.width, config.depth, config.height

			if config.round then
				local radius = width / 2
				mesh:Lathe({{0, 0}, {radius, 0}, {radius, height}, {0, height}}, SIDES, 0.3)
				local points = {}

				for i = 0, SIDES / 2 - 1 do
					local angle = i / SIDES * 4 * math.pi
					local x, z = math.cos(angle) * radius, math.sin(angle) * radius
					points[#points + 1] = {x, 0, z}
					points[#points + 1] = {x, height, z}
				end

				collision:Points(points)
			else
				mesh:Box(0, height / 2, 0, width, height, depth, 0, 1)
				collision:Box(0, height / 2, 0, width, height, depth)
			end

			local parts = {
				{
					mesh = mesh:Build{name = "props_set_block", static = true},
					material = props.GetMaterial(config.material),
				},
			}
			parts.physics = collision:Build{MotionType = "static", Friction = 0.8, SurfaceType = "wood"}
			return parts
		end,
	}
)
