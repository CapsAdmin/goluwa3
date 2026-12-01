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
return household
