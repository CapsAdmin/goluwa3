local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local building = import("lua/props/building.lua")
props.AddGenerator(
	"corrugated_sheet",
	{
		category = "building",
		defaults = {age = 0, width = 3, length = 4, rise = 0.25, material = "metal_sheet_zinc"},
		build = function(config)
			local W, L, rise = config.width, config.length, config.rise
			local depth = props.corrugations[config.material].depth
			local parts = props.AddCorrugatedSheet(
				{},
				"props_corrugated_sheet",
				config.material,
				config.age,
				W,
				function(s, t)
					local x, z = (s - 0.5) * W, (0.5 - t) * L
					return x, depth + t * rise, z, x, z
				end
			)
			local collision = Collision.New()
			collision:Box(0, depth + rise / 2, 0, W, rise + 2 * depth, L)
			parts.physics = collision:Build{
				MotionType = "static",
				CollisionMargin = furniture.MARGIN,
				Friction = 0.6,
				SurfaceType = "metal",
			}
			return parts
		end,
	}
)
props.AddPreset("building", "corrugated_sheet", "corrugated_sheet", {})
