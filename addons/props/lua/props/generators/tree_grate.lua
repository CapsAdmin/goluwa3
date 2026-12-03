local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local sin, cos, pi = math.sin, math.cos, math.pi

props.AddGenerator(
	"tree_grate",
	{
		category = "street",
		defaults = {
			age = 0,
			size = 1,
			thickness = 0.03,
			opening = 0.24,
			band = 0.045,
			border = 0.06,
			slots = 36,
			slot_width = 0.62,
			slot_max = 0.032,
			corner_hole = 0.032,
			material = "cast_iron",
			soil_material = "soil",
		},
		build = function(config)
			local grate, soil = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local half = config.size / 2
			local t = config.thickness
			local inner = half - config.border
			local contours = {
				MeshBuilder.Subdivide({{-half, -half}, {half, -half}, {half, half}, {-half, half}}, 0.05),
			}
			local opening = {}

			for i = 0, 47 do
				local angle = i / 48 * pi * 2
				opening[#opening + 1] = {cos(angle) * config.opening, sin(angle) * config.opening}
			end

			contours[2] = opening
			local corner_distance = (inner - config.corner_hole - 0.01) * math.sqrt(2)

			for k = 0, 3 do
				local angle = pi / 4 + k * pi / 2
				local cx, cz = cos(angle) * corner_distance, sin(angle) * corner_distance
				local hole = {}

				for i = 0, 15 do
					local a = i / 16 * pi * 2
					hole[#hole + 1] = {cx + cos(a) * config.corner_hole, cz + sin(a) * config.corner_hole}
				end

				contours[#contours + 1] = hole
			end

			local r_in = config.opening + config.band
			local stop = corner_distance - config.corner_hole - 0.025

			for k = 0, config.slots - 1 do
				local angle = (k + 0.5) / config.slots * pi * 2
				local c, s = cos(angle), sin(angle)
				local r_out = math.min(inner / math.max(math.abs(c), math.abs(s)), stop)
				local spacing = pi * 2 / config.slots
				local w_in = math.min(spacing * r_in * config.slot_width, config.slot_max) / 2
				local w_out = math.min(spacing * r_out * config.slot_width, config.slot_max) / 2
				local a, b = r_in + w_in, r_out - w_out
				local slot = {}

				for i = 0, 6 do
					local phi = -pi / 2 + i / 6 * pi
					local along, across = b + cos(phi) * w_out, sin(phi) * w_out
					slot[#slot + 1] = {c * along - s * across, s * along + c * across}
				end

				for i = 0, 6 do
					local phi = pi / 2 + i / 6 * pi
					local along, across = a + cos(phi) * w_in, sin(phi) * w_in
					slot[#slot + 1] = {c * along - s * across, s * along + c * across}
				end

				contours[#contours + 1] = slot
			end

			grate:Slab(contours, t, function(u, v, w)
				return u, t - w, v
			end, 0.4)

			soil:Patch(16, 16, function(a, b)
				local x, z = (b - 0.5) * (config.size - 0.02), (a - 0.5) * (config.size - 0.02)
				local r = math.sqrt(x * x + z * z)
				local mound = math.max(0, 1 - r / config.opening) ^ 2 * 0.025
				return x, 0.004 + mound, z, x / 0.5, z / 0.5
			end)

			for _, side in ipairs{-1, 1} do
				collision:Box(0, t / 2, side * half / 2, config.size, t, half)
			end

			return {
				{
					mesh = grate:Build{name = "props_tree_grate", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = soil:Build{name = "props_tree_grate_soil", static = true},
					material = props.GetMaterial(config.soil_material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.8,
					SurfaceType = "metal",
				},
			}
		end,
	}
)
props.AddPreset("street", "tree_grate", "tree_grate", {seed = 1})
