local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local flags = import("lua/props/flags.lua")
local sin, pi, sqrt = math.sin, math.pi, math.sqrt
props.AddGenerator(
	"flag_string",
	{
		category = "street",
		hangs = true,
		defaults = {
			age = 0,
			points = {{-3, 3, 0}, {3, 3, 0}},
			sag = 0.1,
			size = {0.2, 0.3},
			spacing = 0.4,
			droop = 0.012,
			materials = {"flag_vietnam_tall", "flag_party_tall"},
			rope = 0.0025,
			sway = 0.9,
			folds = 1.5,
			fold_depth = 0.012,
			rope_material = "rope_flags",
			tile = 0.25,
		},
		build = function(config, rng)
			local a, b = config.points[1], config.points[2]
			local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
			local span = sqrt(dx * dx + dy * dy + dz * dz)
			local flat = sqrt(dx * dx + dz * dz)
			local nx, nz = -dz / flat, dx / flat
			local phase = rng:Range(0, 1)

			local function rope(t)
				return a[1] + dx * t,
				a[2] + dy * t - config.sag * span * 4 * t * (1 - t),
				a[3] + dz * t
			end

			local function stiffness(t)
				return 1 - config.sway * sin(pi * t)
			end

			local builders, order = {}, {}

			local function part(material)
				if not builders[material] then
					builders[material] = MeshBuilder.New()
					order[#order + 1] = material
				end

				return builders[material]
			end

			local path = {}
			local steps = math.max(8, math.floor(span / 0.2))

			for i = 0, steps do
				local t = i / steps
				local x, y, z = rope(t)
				path[#path + 1] = {x, y, z, config.rope, 0, phase, stiffness(t)}
			end

			part(config.rope_material):Tube(path, {sides = 4, v_length = config.tile})
			local width, height = config.size[1], config.size[2]
			local count = math.floor((span - width) / config.spacing) + 1
			local along = width / span
			local start = (1 - (count - 1) * config.spacing / span - along) / 2

			for i = 0, count - 1 do
				local t0 = start + i * config.spacing / span
				local shift = rng:Range(0, pi * 2)

				part(config.materials[i % #config.materials + 1]):Patch(
					8,
					6,
					function(s, t)
						local x, y, z = rope(t0 + along * s)
						local fold = config.fold_depth * sin(pi * 2 * config.folds * s + shift) * t
						return x + nx * fold,
						y - config.rope - config.droop * 4 * s * (1 - s) - t * height,
						z + nz * fold,
						s,
						t
					end,
					function(s, t)
						return t ^ 1.2, phase, stiffness(t0 + along * s) * (1 - 0.5 * t)
					end
				)
			end

			local collision = Collision.New()
			local mx, my, mz = rope(0.5)
			local hull = {}

			for _, side in ipairs{-0.01, 0.01} do
				hull[#hull + 1] = {a[1] + nx * side, a[2], a[3] + nz * side}
				hull[#hull + 1] = {b[1] + nx * side, b[2], b[3] + nz * side}
				hull[#hull + 1] = {mx + nx * side, my - height, mz + nz * side}
			end

			collision:Points(hull)
			local parts = {}

			for _, material in ipairs(order) do
				parts[#parts + 1] = {
					mesh = builders[material]:Build{name = "props_flag_string"},
					material = props.GetMaterial(material, config.age),
				}
			end

			parts.physics = collision:Build(flags.CLOTH)
			return parts
		end,
	}
)
props.AddPreset(
	"street",
	"flag_string_vietnam",
	"flag_string",
	{seed = 3, materials = {"flag_vietnam_tall"}}
)
props.AddPreset("street", "flag_string_mixed", "flag_string", {seed = 4})
