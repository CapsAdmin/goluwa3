local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local floor = math.floor
props.AddGenerator(
	"drain_pipe",
	{
		category = "building",
		hangs = true,
		defaults = {
			age = 0,
			points = {{0, 3, 0}, {0, 0.05, 0}},
			radius = 0.045,
			material = "plastic_white",
			bracket_material = "metal_rusty",
		},
		build = function(config)
			local pipe, brackets = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local path = MeshBuilder.RoundCorners(config.points, 0.15, 4)

			for _, p in ipairs(path) do
				p[4], p[5], p[6], p[7] = config.radius, 0, 0, 1
			end

			pipe:Tube(path, {sides = 10, v_length = 0.5})

			for i = 2, #config.points do
				local a, b = config.points[i - 1], config.points[i]
				local length = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2 + (b[3] - a[3]) ^ 2)
				collision:Tube(a, b, config.radius)

				for t = 0.5 / math.max(1, floor(length / 1.5)), 1, 1 / math.max(1, floor(length / 1.5)) do
					local x, y, z = a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t
					brackets:Box(x, y, z, config.radius * 2.6, 0.03, config.radius * 2.6, 0.004, 0.3)
				end
			end

			local last = config.points[#config.points]
			local first = pipe.vertex_count
			pipe:Lathe(
				{
					{config.radius * 0.95, 0.12},
					{config.radius * 1.3, 0.12},
					{config.radius * 1.3, 0},
					{config.radius * 0.8, -0.02},
				},
				10,
				0.5
			)
			pipe:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {last[1], last[2], last[3]})
			return {
				{
					mesh = pipe:Build{name = "props_drain_pipe", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = brackets:Build{name = "props_drain_pipe_brackets", static = true},
					material = props.GetMaterial(config.bracket_material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					SurfaceType = "plastic",
				},
			}
		end,
	}
)
props.AddPreset("building", "drain_pipe", "drain_pipe", {seed = 1})
