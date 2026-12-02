local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local Collision = import("lua/procedural/collision.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local household = {}
local sin, cos, pi, floor = math.sin, math.cos, math.pi, math.floor

local function body_settings(mass, surface)
	return {
		Mass = mass,
		AutomaticMass = false,
		CollisionMargin = furniture.MARGIN,
		Friction = 0.6,
		Restitution = 0.1,
		SurfaceType = surface,
	}
end

local function rounded_slot(u0, v0, u1, v1, steps)
	local radius = math.min(u1 - u0, v1 - v0) / 2
	local out = {}

	for _, c in ipairs{
		{u1 - radius, v0 + radius, -pi / 2},
		{u1 - radius, v1 - radius, 0},
		{u0 + radius, v1 - radius, pi / 2},
		{u0 + radius, v0 + radius, pi},
	} do
		for i = 0, steps do
			local angle = c[3] + i / steps * pi / 2
			out[#out + 1] = {c[1] + cos(angle) * radius, c[2] + sin(angle) * radius}
		end
	end

	return out
end

props.AddGenerator(
	"slotted_bin",
	{
		category = "household",
		defaults = {
			age = 0,
			height = 0.25,
			top_radius = 0.13,
			bottom_radius = 0.08,
			wall = 0.0025,
			columns = 30,
			slot = 0.55,
			bands = {0.035, 0.105, 0.115, 0.165, 0.175, 0.225},
			handle = 115,
			mass = 0.3,
			material = "plastic_red",
			handle_material = "plastic_white",
			tile = 0.25,
		},
		build = function(config)
			local mesh, handle = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local h = config.height
			local rim = 0.012
			local wall_top = h - rim
			local r0, r1 = config.bottom_radius, config.top_radius

			local function radius(v)
				return r0 + (r1 - r0) * v / h
			end

			local circumference = pi * (r0 + r1)
			local column = circumference / config.columns
			local slot = column * config.slot
			local bands = config.bands

			for k = 0, config.columns - 1 do
				local u0, u1 = k * column, (k + 1) * column
				local contours = {
					MeshBuilder.Subdivide({{u0, 0}, {u1, 0}, {u1, wall_top}, {u0, wall_top}}, 0.012),
				}
				local mid = (u0 + u1) / 2

				for i = 1, #bands, 2 do
					contours[#contours + 1] = rounded_slot(mid - slot / 2, bands[i], mid + slot / 2, bands[i + 1], 3)
				end

				mesh:Slab(
					contours,
					config.wall,
					function(u, v, w)
						local theta = u / circumference * pi * 2
						local rr = radius(v) - w
						return cos(theta) * rr, v, sin(theta) * rr
					end,
					config.tile,
					{
						joined = function(a, b)
							return (a[1] == u0 and b[1] == u0) or (a[1] == u1 and b[1] == u1)
						end,
					}
				)
			end

			local sides = config.columns * 2
			mesh:Lathe(
				{
					{radius(wall_top) - config.wall, wall_top},
					{r1 - config.wall, h - 0.004},
					{r1 + 0.002, h},
					{r1 + 0.007, h - 0.003},
					{r1 + 0.007, h - 0.01},
					{radius(wall_top) + 0.004, wall_top - 0.004},
					{radius(wall_top), wall_top - 0.002},
				},
				sides,
				config.tile
			)
			mesh:Lathe(
				{
					{0, 0.012},
					{r0 - config.wall, 0.012},
					{r0 - config.wall, 0.002},
					{r0 - 0.004, 0},
					{0, 0},
				},
				sides,
				config.tile
			)
			local pivot_y = h - 0.03
			local reach = r1 + 0.012
			local swing = math.rad(config.handle)
			local strap = {}

			for i = 0, 24 do
				local phi = i / 24 * pi
				local y, z = math.sin(phi) * (reach + 0.02), math.cos(phi) * reach
				local yy, xx = y * cos(swing), y * sin(swing)
				strap[#strap + 1] = {xx, pivot_y + yy, z}
			end

			local ring = {}

			for i, p in ipairs(strap) do
				ring[i] = {p[1], p[2], p[3], 0.0035, 0, 0, 1}
			end

			handle:Tube(ring, {sides = 6, u_repeat = 1, v_length = 0.2, cap = true})

			for _, side in ipairs{-1, 1} do
				local first = handle:Lathe({{0, 0}, {0.008, 0}, {0.008, 0.006}, {0, 0.006}}, 10, 0.2)
				handle:Transform(
					first,
					{1, 0, 0},
					{0, 0, side},
					{0, -side, 0},
					{0, pivot_y, side * (radius(pivot_y) - 0.001)}
				)
			end

			for _, band in ipairs{{0, h / 2}, {h / 2, h}} do
				local points = {}

				for i = 0, 11 do
					local theta = i / 12 * pi * 2

					for _, v in ipairs(band) do
						points[#points + 1] = {cos(theta) * radius(v), v, sin(theta) * radius(v)}
					end
				end

				collision:Points(points)
			end

			return {
				{
					mesh = mesh:Build{name = "props_bin", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = handle:Build{name = "props_bin_handle", static = true},
					material = props.GetMaterial(config.handle_material, config.age),
				},
				physics = collision:Build(body_settings(config.mass, "plastic")),
			}
		end,
	}
)
props.AddGenerator(
	"tissue_box",
	{
		category = "household",
		defaults = {
			age = 0,
			size = 0.125,
			height = 0.095,
			lid = 0.028,
			wall = 0.004,
			opening = {0.075, 0.03},
			mass = 0.15,
			material = "rattan_yellow",
			lid_material = "rattan_yellow_twill",
			trim_material = "wood_varnished",
			bead_material = "plastic_red",
			tile = 0.1,
		},
		build = function(config)
			local body, lid, trim = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local s, h, t = config.size, config.height, config.wall
			local inner = s - 0.006
			local body_h = h - config.lid + 0.012

			for _, side in ipairs{-1, 1} do
				body:Box(side * (inner / 2 - t / 2), body_h / 2, 0, t, body_h, inner, 0.001, config.tile)
				body:Box(
					0,
					body_h / 2,
					side * (inner / 2 - t / 2),
					inner - 2 * t,
					body_h,
					t,
					0.001,
					config.tile
				)
			end

			body:Box(0, t / 2, 0, inner - 2 * t, t, inner - 2 * t, 0, config.tile)
			local half = s / 2
			local o = config.opening
			local slot = rounded_slot(-o[1] / 2, -o[2] / 2, o[1] / 2, o[2] / 2, 4)

			lid:Slab(
				{MeshBuilder.Subdivide(furniture.RoundedRect(half, half, 0.006, 3), 0.02), slot},
				t,
				function(u, v, w)
					return u, h - w, v
				end,
				config.tile
			)

			local skirt = config.lid

			for _, side in ipairs{-1, 1} do
				lid:Box(side * (half - t / 2), h - skirt / 2, 0, t, skirt, s, 0.001, config.tile)
				lid:Box(0, h - skirt / 2, side * (half - t / 2), s - 2 * t, skirt, t, 0.001, config.tile)
			end

			local function frame(y, size, radius)
				local path = {}

				for _, p in ipairs(furniture.RoundedRect(size, size, 0.008, 3)) do
					path[#path + 1] = {p[1], y, p[2], radius, 0, 0, 1}
				end

				path[#path + 1] = path[1]
				trim:Tube(path, {sides = 6, u_repeat = 1, v_length = 0.1})
			end

			frame(h - 0.001, half + 0.001, 0.0025)
			frame(h - skirt, half + 0.001, 0.0025)
			frame(0.0025, inner / 2 + 0.001, 0.0025)
			local slot_ring = {}

			for _, p in ipairs(slot) do
				slot_ring[#slot_ring + 1] = {p[1], h + 0.001, p[2], 0.003, 0, 0, 1}
			end

			slot_ring[#slot_ring + 1] = slot_ring[1]
			trim:Tube(slot_ring, {sides = 6, u_repeat = 1, v_length = 0.1})
			local loop = {}

			for i = 0, 12 do
				local phi = i / 12 * pi
				loop[#loop + 1] = {
					cos(phi) * 0.006,
					h - skirt + 0.008 - sin(phi) * 0.02,
					half + 0.003,
					0.0012,
					0,
					0,
					1,
				}
			end

			trim:Tube(loop, {sides = 5, u_repeat = 1, v_length = 0.1})
			local bead = MeshBuilder.New()
			local first = bead:Lathe({{0, -0.006}, {0.004, -0.0045}, {0.006, 0}, {0.004, 0.0045}, {0, 0.006}}, 12, 0.1)
			bead:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {0, h - skirt - 0.014, half + 0.008})
			collision:Box(0, body_h / 2, 0, inner, body_h, inner)
			collision:Box(0, h - skirt / 2, 0, s, skirt, s)
			return {
				{
					mesh = body:Build{name = "props_tissue_box", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = lid:Build{name = "props_tissue_box_lid", static = true},
					material = props.GetMaterial(config.lid_material, config.age),
				},
				{
					mesh = trim:Build{name = "props_tissue_box_trim", static = true},
					material = props.GetMaterial(config.trim_material, config.age),
				},
				{
					mesh = bead:Build{name = "props_tissue_box_bead", static = true},
					material = props.GetMaterial(config.bead_material, config.age),
				},
				physics = collision:Build(body_settings(config.mass, "wood_box")),
			}
		end,
	}
)
props.AddPreset("household", "bin_red", "slotted_bin", {seed = 1})
props.AddPreset(
	"household",
	"bin_blue",
	"slotted_bin",
	{seed = 2, material = "plastic_blue", handle = 150}
)
props.AddPreset("household", "tissue_box_rattan", "tissue_box", {seed = 1})
props.AddGenerator(
	"crate",
	{
		category = "household",
		defaults = {
			age = 0,
			width = 0.5,
			depth = 0.34,
			height = 0.28,
			wall = 0.008,
			columns = 7,
			rows = 2,
			mass = 1.3,
			material = "rubber_black",
			tile = 0.25,
		},
		build = function(config)
			local mesh = MeshBuilder.New()
			local collision = Collision.New()
			local W, D, h, t = config.width, config.depth, config.height, config.wall
			local rim = 0.03

			local function wall(length, map)
				local margin = 0.035
				local columns = math.max(2, floor(config.columns * length / W + 0.5))
				local cell = (length - 2 * margin) / columns
				local band = (h - rim - 0.05) / config.rows
				local edges = {0}

				for i = 0, columns do
					edges[#edges + 1] = margin + i * cell
				end

				edges[#edges + 1] = length

				for k = 1, #edges - 1 do
					local u0, u1 = edges[k], edges[k + 1]
					local contours = {MeshBuilder.Subdivide({{u0, 0}, {u1, 0}, {u1, h - rim}, {u0, h - rim}}, 0.035)}

					if k > 1 and k < #edges - 1 then
						for j = 0, config.rows - 1 do
							local slot = {}
							local hu, hv = cell * 0.3, band * 0.34

							for _, p in ipairs(furniture.RoundedRect(hu, hv, math.min(hu, hv) * 0.6, 1)) do
								slot[#slot + 1] = {p[1] + (u0 + u1) / 2, p[2] + 0.035 + (j + 0.5) * band}
							end

							contours[#contours + 1] = slot
						end
					end

					mesh:Slab(
						contours,
						t,
						map,
						config.tile,
						{
							joined = function(a, b)
								return (
										a[1] == u0 and
										b[1] == u0 and
										k > 1
									)
									or
									(
										a[1] == u1 and
										b[1] == u1 and
										k < #edges - 1
									)
							end,
						}
					)
				end
			end

			for _, side in ipairs{-1, 1} do
				wall(W, function(u, v, w)
					return -W / 2 + u, v, side * (D / 2 - w)
				end)

				wall(D - 2 * t, function(u, v, w)
					return side * (W / 2 - w), v, -D / 2 + t + u
				end)

				mesh:Box(0, h - rim / 2, side * (D / 2 - t), W, rim, t * 2, 0.003, config.tile)
				mesh:Box(side * (W / 2 - t), h - rim / 2, 0, t * 2, rim, D - 4 * t, 0.003, config.tile)
				collision:Box(0, h / 2, side * (D / 2 - t / 2), W, h, t)
				collision:Box(side * (W / 2 - t / 2), h / 2, 0, t, h, D - 2 * t)
			end

			mesh:Box(0, 0.006, 0, W - 2 * t, 0.012, D - 2 * t, 0.002, config.tile)
			collision:Box(0, 0.006, 0, W - 2 * t, 0.012, D - 2 * t)
			return {
				{
					mesh = mesh:Build{name = "props_crate", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build(body_settings(config.mass, "plastic")),
			}
		end,
	}
)
props.AddGenerator(
	"brick",
	{
		category = "household",
		defaults = {age = 0, size = {0.22, 0.065, 0.105}, mass = 2.3, material = "brick"},
		build = function(config)
			local mesh = MeshBuilder.New()
			local collision = Collision.New()
			local s = config.size
			mesh:Box(0, s[2] / 2, 0, s[1], s[2], s[3], 0.006, 0.25)
			collision:Box(0, s[2] / 2, 0, s[1], s[2], s[3])
			return {
				{
					mesh = mesh:Build{name = "props_brick", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build(body_settings(config.mass, "brick")),
			}
		end,
	}
)
props.AddPreset("household", "crate_black", "crate", {seed = 1, age = 0.5})
props.AddPreset(
	"household",
	"crate_red",
	"crate",
	{seed = 2, material = "plastic_red", age = 0.75}
)
props.AddPreset("household", "brick", "brick", {seed = 1, age = 0.75})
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
					outline[#outline + 1] = {u, top(u) - wear:Range(0, top(u) < height and 0.004 or 0.0012)}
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

				foam:Slab(contours, t, map, config.tile)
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
					length - 2 * t - 0.002,
					0.016,
					depth - 2 * t - 0.002,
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
				local offset = 0.0005 * layer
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

					local out = offset + w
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

				part(material):Slab({outline}, 0.0004, map, config.tile)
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

			parts.physics = collision:Build(body_settings(config.mass + (config.soil > 0 and 12 or 0), "plastic"))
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
return household
