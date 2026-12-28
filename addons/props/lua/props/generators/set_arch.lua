local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local props = import("lua/props/props.lua")
local ARC = 32
-- an arch that stands on the floor, its back at the origin and its front toward +z
props.AddGenerator(
	"set_arch",
	{
		category = "studio",
		keep = 32,
		defaults = {width = 2, height = 2.2, band = 0.3, depth = 0.25, material = "studio_paper"},
		build = function(config)
			local mesh = MeshBuilder.New()
			local outer = config.width / 2
			local inner = math.max(outer - config.band, 0.01)
			local spring = math.max(config.height - outer, 0)

			local function point(r, i)
				if i == 0 then return r, 0 end

				if i == ARC + 2 then return -r, 0 end

				local angle = (i - 1) / ARC * math.pi
				return math.cos(angle) * r, spring + math.sin(angle) * r
			end

			for i = 0, ARC + 1 do
				local function strip(r0, z0, r1, z1)
					mesh:Patch(1, 1, function(s, t)
						local r = r0 + (r1 - r0) * s
						local ax, ay = point(r, i)
						local bx, by = point(r, i + 1)
						local x, y = ax + (bx - ax) * t, ay + (by - ay) * t
						return x, y, z0 + (z1 - z0) * s, x, y
					end)
				end

				strip(inner, config.depth, outer, config.depth)
				strip(outer, config.depth, outer, 0)
				strip(outer, 0, inner, 0)
				strip(inner, 0, inner, config.depth)
			end

			return {
				{
					mesh = mesh:Build{name = "props_set_arch", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
