local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local studio = import("lua/props/studio.lua")
props.AddGenerator(
	"softbox_grid",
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
			cell = 0.08,
			depth = 0.05,
			material = "studio_black_fabric",
		},
		build = function(config)
			local mesh = MeshBuilder.New()
			local outline = studio.Outline(config.shape, config.width, config.height)

			for axis, size in ipairs{config.width, config.height} do
				local cells = math.max(math.floor(size / config.cell + 0.5), 2)

				for i = 1, cells - 1 do
					local offset = (i / cells - 0.5) * size
					local low, high = studio.GetSpan(outline, axis, offset)

					mesh:Patch(1, 1, function(s, t)
						local along, z = low + (high - low) * s, (t - 0.5) * config.depth

						if axis == 1 then return offset, along, z, s, t end

						return along, offset, z, s, t
					end)
				end
			end

			return {
				{
					mesh = mesh:Build{name = "props_softbox_grid", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
