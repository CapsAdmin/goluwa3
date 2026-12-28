local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local studio = import("lua/props/studio.lua")
local ROWS = 8
props.AddGenerator(
	"softbox_shell",
	{
		category = "studio",
		keep = 32,
		choices = {
			shape = function()
				return {"rectangle", "octagon"}
			end,
		},
		defaults = {
			shape = "rectangle",
			width = 1,
			height = 1,
			depth = 0.45,
			lip = 0.05,
			mount = 0.08,
			bulge = 0.35,
			material = "studio_black_fabric",
			frame_material = "metal_iron_black",
		},
		build = function(config)
			local fabric, frame = MeshBuilder.New(), MeshBuilder.New()
			local front = studio.Outline(config.shape, config.width, config.height)
			local back = studio.Outline(config.shape, config.mount * 2, config.mount * 2)

			for i, a in ipairs(front) do
				local j = i % #front + 1
				local b, back_a, back_b = front[j], back[i], back[j]

				fabric:Patch(1, 1, function(s, t)
					return a[1] + (b[1] - a[1]) * s,
					a[2] + (b[2] - a[2]) * s,
					(t - 1) * config.lip,
					s,
					t
				end)

				fabric:Patch(1, ROWS, function(s, t)
					local narrowing = t + (t * t - t) * config.bulge
					local fx, fy = a[1] + (b[1] - a[1]) * s, a[2] + (b[2] - a[2]) * s
					local bx, by = back_a[1] + (back_b[1] - back_a[1]) * s, back_a[2] + (back_b[2] - back_a[2]) * s
					return fx + (bx - fx) * narrowing,
					fy + (by - fy) * narrowing,
					t * config.depth,
					s,
					t
				end)
			end

			local first = frame.vertex_count
			frame:Lathe(
				{
					{config.mount * 0.5, 0},
					{config.mount * 1.45, 0},
					{config.mount * 1.45, 0.03},
					{config.mount * 0.5, 0.03},
				},
				24,
				0.3
			)
			frame:Transform(first, {1, 0, 0}, {0, 0, 1}, {0, -1, 0}, {0, 0, config.depth - 0.01})
			return {
				{
					mesh = fabric:Build{name = "props_softbox_shell", static = true},
					material = props.GetMaterial(config.material),
				},
				{
					mesh = frame:Build{name = "props_softbox_ring", static = true},
					material = props.GetMaterial(config.frame_material),
				},
			}
		end,
	}
)
