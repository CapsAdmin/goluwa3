local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local household = import("lua/props/household.lua")
local sin, cos, pi = math.sin, math.cos, math.pi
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
					contours[#contours + 1] = household.RoundedSlot(mid - slot / 2, bands[i], mid + slot / 2, bands[i + 1], 3)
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
			local pin = reach - radius(pivot_y) + 0.004

			for _, side in ipairs{-1, 1} do
				local first = handle:Lathe({{0, 0}, {0.008, 0}, {0.008, pin}, {0, pin}}, 10, 0.2)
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
				physics = collision:Build(household.BodySettings(config.mass, "plastic")),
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
