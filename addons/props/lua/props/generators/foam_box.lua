local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local household = import("lua/props/household.lua")
local sin, cos, pi = math.sin, math.cos, math.pi
props.AddGenerator(
	"foam_box",
	{
		category = "household",
		defaults = {
			age = 0,
			size = {0.52, 0.3, 0.34},
			wall = 0.022,
			bottom = 0.025,
			lid = true,
			lid_height = 0.03,
			lid_skew = 0,
			soil = 0,
			holes = 0,
			chips = {0, 3},
			corner_break = 0,
			tapes = {2, 3},
			tape_width = {0.045, 0.05},
			tape_colors = {
				"tape_yellow",
				"tape_yellow",
				"tape_yellow",
				"tape_orange",
				"tape_red",
				"tape_blue",
			},
			torn = 0.2,
			mass = 0.35,
			material = "foam_white",
			soil_material = "soil",
			tile = 0.25,
		},
		build = function(config, rng)
			local builders, order = {}, {}

			local function part(material)
				if not builders[material] then
					builders[material] = MeshBuilder.New()
					order[#order + 1] = material
				end

				return builders[material]
			end

			local foam = part(config.material)
			local collision = Collision.New()
			local length, height, depth = config.size[1], config.size[2], config.size[3]
			local hx, hz, t = length / 2, depth / 2, config.wall
			local wear = rng:Fork("wear")
			local breaks = {}

			for corner = 1, 4 do
				if wear:Next() < config.corner_break then
					breaks[corner] = {wear:Range(0.02, 0.06), wear:Range(0.04, 0.09)}
				end
			end

			local walls = {
				{
					length,
					function(u, v, w)
						return u, v, -hz + w
					end,
					1,
					2,
				},
				{
					depth - 2 * t,
					function(u, v, w)
						return hx - w, v, u
					end,
					2,
					3,
				},
				{
					length,
					function(u, v, w)
						return -u, v, hz - w
					end,
					3,
					4,
				},
				{
					depth - 2 * t,
					function(u, v, w)
						return -hx + w, v, -u
					end,
					4,
					1,
				},
			}

			for _, wall in ipairs(walls) do
				local span, map = wall[1], wall[2]
				local half = span / 2
				local dips = {}

				for _ = 1, wear:Int(config.chips[1], config.chips[2]) do
					dips[#dips + 1] = {
						wear:Range(-half + 0.03, half - 0.03),
						wear:Range(0.015, 0.05),
						wear:Range(0.004, 0.015),
					}
				end

				local function top(u)
					local v = height

					for _, dip in ipairs(dips) do
						local k = 1 - ((u - dip[1]) / dip[2]) ^ 2

						if k > 0 then v = math.min(v, height - dip[3] * k ^ 0.6) end
					end

					for side, corner in ipairs{wall[3], wall[4]} do
						local chunk = breaks[corner]

						if chunk then
							local from_end = side == 1 and u + half or half - u
							local k = 1 - from_end / chunk[2]

							if k > 0 then v = math.min(v, height - chunk[1] * k ^ 1.5) end
						end
					end

					return v
				end

				local outline = {{-half, 0}, {half, 0}}
				local steps = math.ceil(span / 0.008)

				for i = steps, 0, -1 do
					local u = -half + span * i / steps
					outline[#outline + 1] = {
						u,
						top(u) - (
							top(u) < height and
							wear:Range(0, 0.004) or
							wear:Range(-0.0004, 0.0008)
						),
					}
				end

				local contours = {outline}

				if span > depth then
					for i = 1, config.holes do
						local cu = -half + span * i / (config.holes + 1)
						local hole = {}

						for k = 0, 11 do
							local angle = k / 12 * pi * 2
							hole[#hole + 1] = {cu + cos(angle) * 0.006, 0.05 + sin(angle) * 0.006}
						end

						contours[#contours + 1] = hole
					end
				end

				foam:Slab(contours, t, map, config.tile, {grid = {0.05, 0.08}})
				local ax, ay, az = map(-half, 0, 0)
				local bx, by, bz = map(half, height, t)
				collision:Box(
					(ax + bx) / 2,
					height / 2,
					(az + bz) / 2,
					math.abs(bx - ax),
					height,
					math.abs(bz - az)
				)
			end

			foam:Box(
				0,
				config.bottom / 2,
				0,
				length - 2 * t,
				config.bottom,
				depth - 2 * t,
				0,
				config.tile
			)
			collision:Box(0, config.bottom / 2, 0, length - 2 * t, config.bottom, depth - 2 * t)
			local top_y = height

			if config.lid then
				local lid = config.lid_height
				local first = foam.vertex_count
				foam:Box(0, height + lid / 2, 0, length, lid, depth, 0.004, config.tile)
				foam:Box(
					0,
					height - 0.008,
					0,
					length - 2 * t,
					0.016,
					depth - 2 * t,
					0.002,
					config.tile
				)
				local angle = math.rad(config.lid_skew)
				local c, s = cos(angle), sin(angle)
				foam:Transform(first, {c, 0, -s}, {0, 1, 0}, {s, 0, c}, {0, 0, 0})
				collision:Box(0, height + lid / 2, 0, length, lid, depth)
				top_y = height + lid
			end

			if config.soil > 0 then
				local soil = part(config.soil_material)
				local level = height - config.soil
				local mound = rng:Fork("soil")

				soil:Patch(8, 6, function(a, b)
					local x, z = (a - 0.5) * (length - 2 * t), (0.5 - b) * (depth - 2 * t)
					local hump = sin(a * pi) * sin(b * pi) * 0.012 + mound:Range(-0.003, 0.003) * sin(a * pi) * sin(b * pi)
					return x, level + hump, z, x / config.tile, z / config.tile
				end)

				collision:Box(
					0,
					(config.bottom + level) / 2,
					0,
					length - 2 * t,
					level - config.bottom,
					depth - 2 * t
				)
			end

			local tape_rng = rng:Fork("tape")
			local layer = 0

			local function strip(path, across, width, material)
				layer = layer + 1
				local offset = 0.0003 * layer
				local lengths = {0}

				for i = 2, #path do
					local a, b = path[i - 1], path[i]
					lengths[i] = lengths[i - 1] + math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2 + (b[3] - a[3]) ^ 2)
				end

				local total = lengths[#lengths]

				local function map(s, h, w)
					local i = 2

					while i < #lengths and lengths[i] < s do
						i = i + 1
					end

					local a, b = path[i - 1], path[i]
					local k = math.clamp((s - lengths[i - 1]) / (lengths[i] - lengths[i - 1]), 0, 1)
					local n = a[4]

					if k >= 1 and path[i + 1] then
						n = {(a[4][1] + b[4][1]) / 2, (a[4][2] + b[4][2]) / 2, (a[4][3] + b[4][3]) / 2}
					elseif k <= 0 and i > 2 then
						local p = path[i - 2]
						n = {(a[4][1] + p[4][1]) / 2, (a[4][2] + p[4][2]) / 2, (a[4][3] + p[4][3]) / 2}
					end

					local out = w - 0.0002
					return a[1] + (b[1] - a[1]) * k + across[1] * h + n[1] * out,
					a[2] + (b[2] - a[2]) * k + across[2] * h + n[2] * out,
					a[3] + (b[3] - a[3]) * k + across[3] * h + n[3] * out
				end

				local function edge(side)
					local out = {}
					local phase, wave = tape_rng:Range(0, pi * 2), tape_rng:Range(15, 40)

					for i = 1, #lengths - 1 do
						local from, to = lengths[i], lengths[i + 1]
						local steps = math.max(1, math.ceil((to - from) / 0.02))

						for k = 0, steps - 1 do
							local s = from + (to - from) * k / steps
							out[#out + 1] = {s, side * width / 2 + sin(s * wave + phase) * 0.0005}
						end
					end

					out[#out + 1] = {total, side * width / 2}
					return out
				end

				local outline = edge(-1)

				for k = 1, 3 do
					outline[#outline + 1] = {total - tape_rng:Range(0, 0.006), -width / 2 + width * k / 4}
				end

				local upper = edge(1)

				for i = #upper, 1, -1 do
					outline[#outline + 1] = upper[i]
				end

				for k = 3, 1, -1 do
					outline[#outline + 1] = {tape_rng:Range(0, 0.006), -width / 2 + width * k / 4}
				end

				part(material):Slab({outline}, offset + 0.0002, map, config.tile)
				return total
			end

			local function around(y, torn, width, material)
				local corners = {{-hx, -hz}, {hx, -hz}, {hx, hz}, {-hx, hz}}
				local normals = {{0, 0, -1}, {1, 0, 0}, {0, 0, 1}, {-1, 0, 0}}
				local start = tape_rng:Int(0, 3)
				local count = torn and tape_rng:Int(1, 3) or 4
				local path = {}

				for i = 0, count do
					local corner = corners[(start + i) % 4 + 1]
					local wander = (i == count and not torn) and path[1][2] or y + tape_rng:Range(-0.015, 0.015)
					path[#path + 1] = {corner[1], wander, corner[2], normals[(start + i) % 4 + 1]}
				end

				if torn then
					local last, before = path[#path], path[#path - 1]
					local k = tape_rng:Range(0.2, 0.8)
					last[1], last[3] = before[1] + (last[1] - before[1]) * k, before[3] + (last[3] - before[3]) * k
				end

				strip(path, {0, 1, 0}, width, material)
			end

			for band = 1, tape_rng:Int(config.tapes[1], config.tapes[2]) do
				local material = tape_rng:Choose(config.tape_colors)
				local width = tape_rng:Pick(config.tape_width)
				local torn = tape_rng:Next() < config.torn
				local pick = tape_rng:Next()

				if config.lid and band == 1 then
					around(height, torn, width, material)
				elseif pick < 0.4 then
					around(tape_rng:Range(0.25, 0.75) * height, torn, width, material)
				elseif config.lid then
					local x = tape_rng:Range(-hx * 0.5, hx * 0.5)
					local down = torn and tape_rng:Range(0.03, height * 0.6) or height * tape_rng:Range(0.5, 0.9)
					local lean = tape_rng:Range(-0.04, 0.04)
					strip(
						{
							{x - lean, top_y - down, -hz, {0, 0, -1}},
							{x, top_y, -hz, {0, 1, 0}},
							{x + tape_rng:Range(-0.03, 0.03), top_y, hz, {0, 0, 1}},
							{
								x + lean + tape_rng:Range(-0.02, 0.02),
								top_y - height * tape_rng:Range(0.4, 0.9),
								hz,
								{0, 0, 1},
							},
						},
						{1, 0, 0},
						width,
						material
					)
				elseif pick < 0.7 then
					local x = tape_rng:Range(-hx * 0.6, hx * 0.6)

					for _, side in ipairs{-1, 1} do
						if not torn or tape_rng:Next() < 0.6 then
							strip(
								{
									{
										x + tape_rng:Range(-0.02, 0.02),
										height - tape_rng:Range(0.03, 0.12),
										side * hz,
										{0, 0, side},
									},
									{x, height, side * hz, {0, 0, side}},
								},
								{1, 0, 0},
								width,
								material
							)
						end
					end
				else
					around(height - width / 2 - tape_rng:Range(0, 0.02), torn, width, material)
				end
			end

			local parts = {}

			for _, material in ipairs(order) do
				parts[#parts + 1] = {
					mesh = builders[material]:Build{name = "props_foam_box", static = true},
					material = props.GetMaterial(material, config.age),
				}
			end

			parts.physics = collision:Build(household.BodySettings(config.mass + (config.soil > 0 and 12 or 0), "plastic"))
			return parts
		end,
	}
)
props.AddPreset("household", "foam_box", "foam_box", {seed = 1, age = 0.25})
props.AddPreset(
	"household",
	"foam_box_loose_lid",
	"foam_box",
	{seed = 8, age = 0.5, tapes = {0, 0}, lid_skew = 6}
)
props.AddPreset("household", "foam_box_taped", "foam_box", {seed = 7, age = 0.5, tapes = {3, 4}})
props.AddPreset(
	"household",
	"foam_box_open",
	"foam_box",
	{
		seed = 3,
		age = 0.5,
		lid = false,
		holes = 3,
		chips = {2, 5},
		tape_colors = {"tape_red"},
	}
)
props.AddPreset(
	"household",
	"foam_box_planter",
	"foam_box",
	{
		seed = 4,
		age = 1,
		lid = false,
		soil = 0.05,
		chips = {1, 4},
		corner_break = 0.35,
		tapes = {0, 1},
	}
)
props.AddPreset(
	"household",
	"foam_box_small",
	"foam_box",
	{
		seed = 5,
		age = 0.75,
		size = {0.38, 0.22, 0.26},
		tape_colors = {"tape_blue", "tape_green", "tape_yellow"},
	}
)
