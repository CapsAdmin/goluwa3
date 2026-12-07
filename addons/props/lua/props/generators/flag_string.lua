local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local flags = import("lua/props/flags.lua")
local cloth_solver = import("goluwa/render3d/cloth/solver.lua")
local sqrt = math.sqrt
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
			rope_spacing = 0.1,
			columns = 6,
			rows = 8,
			rope_material = "rope_flags",
			tile = 0.25,
		},
		build = function(config, rng)
			local a, b = config.points[1], config.points[2]
			local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
			local span = sqrt(dx * dx + dy * dy + dz * dz)

			local function rope(t)
				return a[1] + dx * t,
				a[2] + dy * t - config.sag * span * 4 * t * (1 - t),
				a[3] + dz * t
			end

			local builders, order = {}, {}

			local function part(material)
				if not builders[material] then
					builders[material] = MeshBuilder.New()
					order[#order + 1] = material
				end

				return builders[material]
			end

			local path, points, hull = {}, {}, {}
			local steps = math.max(8, math.floor(span / config.rope_spacing))

			for i = 0, steps do
				local x, y, z = rope(i / steps)
				path[#path + 1] = {x, y, z, config.rope}
				points[#points + 1] = {x, y, z}
			end

			for i = 0, 8 do
				hull[#hull + 1] = {rope(i / 8)}
			end

			part(config.rope_material):Tube(path, {sides = 4, v_length = config.tile})
			local width, height = config.size[1], config.size[2]
			local count = math.floor((span - width) / config.spacing) + 1
			local along = width / span
			local start = (1 - (count - 1) * config.spacing / span - along) / 2
			local stitches = {}
			local columns, rows = config.columns, config.rows
			local budget = (cloth_solver.MAX_PARTICLES - #points) / count

			while (columns + 1) * (rows + 1) > budget do
				columns, rows = math.max(columns - 1, 1), math.max(rows - 1, 1)
			end

			for i = 0, count - 1 do
				local t0 = start + i * config.spacing / span

				part(config.materials[i % #config.materials + 1]):Patch(columns, rows, function(s, t)
					local x, y, z = rope(t0 + along * s)
					return x, y - config.droop * 4 * s * (1 - s) - t * height, z, s, t
				end)

				for c = 0, columns do
					local s = c / columns
					local x, y, z = rope(t0 + along * s)
					stitches[#stitches + 1] = {x, y - config.droop * 4 * s * (1 - s), z}
				end
			end

			local collision = Collision.New()
			collision:Path(hull, 0.01)
			local parts = {}
			local sheets = {}

			for i, material in ipairs(order) do
				parts[i] = {
					mesh = builders[material]:Build{name = "props_flag_string", static = true},
					material = props.GetMaterial(material, config.age),
				}

				if i > 1 then sheets[#sheets + 1] = i end
			end

			parts.physics = collision:Build(flags.CLOTH)
			parts.cloth = {
				sheets = sheets,
				ropes = {{part = 1, points = points, radius = config.rope}},
				pins = {{a[1], a[2], a[3]}, {b[1], b[2], b[3]}},
				stitches = stitches,
			}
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
