local body = import("lua/body/body.lua")
local body_mesh = import("lua/body/mesh.lua")
local shape = import("lua/body/shape.lua")
-- where the pieces meet: along the forearm, on the neck and on the shin
local CUFF, COLLAR, SOCK = 0.17, 1.535, 0.2

-- higher at the nape and at the sides
local function collar(x, y, z)
	return (y - COLLAR - math.abs(z) * 0.6 + (x + 0.05) * 0.3) / 1.2
end

local function build(config)
	return body_mesh.Finish(
		function(detail)
			return {
				body_mesh.Piece{
					material = "suit",
					cell = 0.0115 / detail,
					smoothing = 6,
					edge = function(x, y, z)
						z = math.abs(z)
						local cuff = z > 0.3 and shape.LowerArm.Local(x, y, z) - CUFF or -1
						return math.min(y - SOCK, -collar(x, y, z), -cuff)
					end,
					bounds = {{{-0.21, SOCK - 0.03, -0.56}, {0.17, 1.65, 0.56}}},
				},
				body_mesh.Hands("skin", 0.0032 / detail, CUFF),
				body_mesh.Piece{
					material = "skin",
					cell = 0.0045 / detail,
					edge = collar,
					deep = true,
					bounds = {{{-0.15, 1.45, -0.16}, {0.15, 1.86, 0.16}}},
				},
				body_mesh.Piece{
					material = "suit",
					cell = 0.0048 / detail,
					edge = function(x, y, z)
						return SOCK - y
					end,
					deep = true,
					bounds = body_mesh.Sides({-0.14, -0.02, 0.03}, {0.2, SOCK + 0.04, 0.19}),
				},
			}
		end,
		config.detail,
		body.GetMaterial,
		"human"
	)
end

body.AddGenerator(
	"human",
	{
		category = "characters",
		defaults = {detail = 1},
		build = function(config)
			return build(config)
		end,
	}
)
body.AddPreset("characters", "male", "human", {})
