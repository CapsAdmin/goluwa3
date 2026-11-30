local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local props = import("lua/props/props.lua")
local furniture = {}
local sin, cos, sqrt, pi = math.sin, math.cos, math.sqrt, math.pi

function furniture.RoundedRect(half_x, half_z, radius, steps)
	local outline = {}

	for corner = 0, 3 do
		local sx = (corner == 0 or corner == 3) and 1 or -1
		local sz = corner < 2 and 1 or -1
		local start = corner * pi / 2

		for i = 0, steps do
			local angle = start + i / steps * pi / 2
			outline[#outline + 1] = {
				sx * (
					half_x - radius
				) + cos(angle) * radius,
				sz * (
					half_z - radius
				) + sin(angle) * radius,
			}
		end
	end

	return outline
end

props.AddGenerator(
	"plastic_stool",
	{
		category = "furniture",
		defaults = {
			height = 0.3,
			seat = 0.285,
			base = 0.35,
			seat_thickness = 0.0055,
			wall = 0.004,
			corner = 0.028,
			leg = 0.028,
			band = 0.058,
			rail = 0.028,
			gap = 0.055,
			window_radius = 0.022,
			gap_radius = 0.016,
			foot = 0.006,
			foot_height = 0.03,
			sag = 0.012,
			holes = 5,
			hole_size = {0.006, 0.017},
			back_bar = 0.035,
			material = "plastic_red",
			tile = 0.25,
		},
		build = function(config, rng)
			local mesh = MeshBuilder.New()
			local wall_top = config.height - config.seat_thickness
			local top_half, base_half = config.seat / 2 - 0.004, config.base / 2
			local r = config.corner
			local mid_half = (top_half + base_half) / 2
			local half_length = mid_half - r
			local leg = config.leg
			local window_bottom = config.gap + config.rail
			local window_top = wall_top - config.band

			local function half(y)
				return base_half + (top_half - base_half) * y / wall_top
			end

			local function flare(y)
				return config.foot * math.max(0, 1 - y / config.foot_height) ^ 2
			end

			local function rounded(x0, y0, x1, y1, radius, steps)
				local out = {}
				local corners = {
					{x1 - radius, y0 + radius, -pi / 2},
					{x1 - radius, y1 - radius, 0},
					{x0 + radius, y1 - radius, pi / 2},
					{x0 + radius, y0 + radius, pi},
				}

				for _, c in ipairs(corners) do
					for i = 0, steps do
						local angle = c[3] + i / steps * pi / 2
						out[#out + 1] = {c[1] + cos(angle) * radius, c[2] + sin(angle) * radius}
					end
				end

				return out
			end

			local outline = {{-half_length, 0}, {-half_length + leg, 0}}
			local gr = config.gap_radius

			for i = 0, 8 do
				local angle = pi - i / 8 * pi / 2
				outline[#outline + 1] = {-half_length + leg + gr + cos(angle) * gr, config.gap - gr + sin(angle) * gr}
			end

			for i = 0, 8 do
				local angle = pi / 2 - i / 8 * pi / 2
				outline[#outline + 1] = {half_length - leg - gr + cos(angle) * gr, config.gap - gr + sin(angle) * gr}
			end

			outline[#outline + 1] = {half_length - leg, 0}
			outline[#outline + 1] = {half_length, 0}
			outline[#outline + 1] = {half_length, wall_top}
			outline[#outline + 1] = {-half_length, wall_top}
			local step = wall_top / math.ceil(wall_top / 0.01)
			outline = MeshBuilder.Subdivide(outline, step * 1.0001)
			local wr = config.window_radius
			local window = MeshBuilder.Subdivide(
				rounded(-half_length + leg, window_bottom, half_length - leg, window_top, wr, 8),
				0.02
			)
			local bar = config.back_bar / 2
			local split = {
				MeshBuilder.Subdivide(rounded(-half_length + leg, window_bottom, -bar, window_top, wr, 8), 0.02),
				MeshBuilder.Subdivide(rounded(bar, window_bottom, half_length - leg, window_top, wr, 8), 0.02),
			}
			local quarter = 2 * half_length + r * pi / 2
			local tile = 4 * quarter / math.max(1, math.floor(4 * quarter / config.tile + 0.5))

			for side = 0, 3 do
				local c, sn = cos(side * pi / 2), sin(side * pi / 2)

				local function map(u, v, w)
					local along = u * (half(v) - r) / half_length
					local out = half(v) + flare(v) - w
					return c * out - sn * along, v, sn * out + c * along
				end

				local contours = {outline}

				if side == 2 and config.back_bar > 0 then
					contours[2], contours[3] = split[1], split[2]
				else
					contours[2] = window
				end

				mesh:Slab(
					contours,
					config.wall,
					map,
					tile,
					{
						u_offset = side * quarter + half_length,
						joined = function(a, b)
							return math.abs(a[1]) == half_length and math.abs(b[1]) == half_length
						end,
					}
				)
				local ac, as = -sn, c

				local function corner(theta, y, w)
					local inset = half(y) - r
					local radius = r + flare(y) - w
					local dx, dz = c * cos(theta) + ac * sin(theta), sn * cos(theta) + as * sin(theta)
					return (c + ac) * inset + dx * radius, y, (sn + as) * inset + dz * radius
				end

				local steps = 12
				local rows = math.floor(wall_top / step + 0.5)

				mesh:Patch(rows, steps, function(t, s)
					local x, y, z = corner(s * pi / 2, t * wall_top, 0)
					return x,
					y,
					z,
					(side * quarter + 2 * half_length + s * r * pi / 2) / tile,
					t * wall_top / tile
				end)

				mesh:Patch(steps, rows, function(s, t)
					local x, y, z = corner(s * pi / 2, t * wall_top, config.wall)
					return x,
					y,
					z,
					(side * quarter + 2 * half_length + s * r * pi / 2) / tile,
					t * wall_top / tile
				end)

				mesh:Patch(steps, 1, function(s, t)
					local x, y, z = corner(s * pi / 2, 0, t * config.wall)
					return x,
					y,
					z,
					(side * quarter + 2 * half_length + s * r * pi / 2) / tile,
					t * config.wall / tile
				end)
			end

			local seat_half = config.seat / 2
			local seat = {
				MeshBuilder.Subdivide(furniture.RoundedRect(seat_half, seat_half, r + 0.004, 6), 0.02),
			}
			local inner = seat_half - 0.035
			local cell = inner * 2 / config.holes
			local hole_rng = rng:Fork("holes")

			for i = 0, config.holes - 1 do
				for j = 0, config.holes - 1 do
					if hole_rng:Next() < 0.85 then
						local radius = hole_rng:Pick(config.hole_size)
						local room = math.max(cell / 2 - radius - 0.004, 0)
						local cx = -inner + (i + 0.5) * cell + hole_rng:Range(-room, room)
						local cz = -inner + (j + 0.5) * cell + hole_rng:Range(-room, room)
						local circle = {}

						for k = 0, 19 do
							local angle = k / 20 * pi * 2
							circle[#circle + 1] = {cx + cos(angle) * radius, cz + sin(angle) * radius}
						end

						seat[#seat + 1] = circle
					end
				end
			end

			mesh:Slab(
				seat,
				config.seat_thickness,
				function(u, v, w)
					return u, config.height - config.sag * (1 - (u / seat_half) ^ 2) - w, v
				end,
				config.tile
			)

			return {
				{
					mesh = mesh:Build{name = "props_stool", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
props.AddGenerator(
	"folding_table",
	{
		category = "furniture",
		defaults = {
			length = 1.2,
			width = 0.62,
			height = 0.62,
			apron = 0.035,
			sheet = 0.0012,
			corner_cap = 0.07,
			tube = 0.016,
			bar = 0.0095,
			top_spread = 0.17,
			foot_spread = 0.34,
			knee = 0.13,
			foot_lift = 0.035,
			rib_spacing = 0.3,
			top_material = "metal_polished",
			frame_material = "metal_polished",
			foot_material = "rubber_black",
			tile = 0.5,
		},
		build = function(config)
			local top, frame, feet = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local hl, hw, h = config.length / 2, config.width / 2, config.height
			local sheet, apron = config.sheet, config.apron
			top:Box(0, h - sheet / 2, 0, config.length, sheet, config.width, 0.0006, config.tile)

			for _, s in ipairs{-1, 1} do
				top:Box(
					s * (hl - sheet / 2),
					h - apron / 2,
					0,
					sheet,
					apron,
					config.width,
					0,
					config.tile
				)
				top:Box(
					0,
					h - apron / 2,
					s * (hw - sheet / 2),
					config.length,
					apron,
					sheet,
					0,
					config.tile
				)
				top:Box(
					s * (hl - 0.008),
					h - apron + sheet / 2,
					0,
					0.016,
					sheet,
					config.width,
					0,
					config.tile
				)
				top:Box(
					0,
					h - apron + sheet / 2,
					s * (hw - 0.008),
					config.length,
					sheet,
					0.016,
					0,
					config.tile
				)
				top:Box(
					0,
					h - apron / 2,
					s * hw * 0.35,
					config.length - 0.02,
					apron - 0.004,
					0.025,
					0.001,
					config.tile
				)
			end

			local ribs = math.max(1, math.floor(config.length / config.rib_spacing))

			for i = 1, ribs - 1 do
				local x = -hl + i * config.length / ribs
				top:Box(
					x,
					h - apron / 2,
					0,
					0.025,
					apron - 0.004,
					config.width - 0.02,
					0.001,
					config.tile
				)
			end

			local cap = config.corner_cap

			for _, sx in ipairs{-1, 1} do
				for _, sz in ipairs{-1, 1} do
					local first = top:Extrude({{0, 0}, {-sx * cap, 0}, {0, -sz * cap}}, 0.003, 0.001, config.tile)
					top:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {sx * (hl + 0.002), h, sz * (hw + 0.002)})
					top:Box(
						sx * (hl + 0.001),
						h - apron / 2,
						sz * (hw - 0.025),
						0.004,
						apron + 0.004,
						0.05,
						0.001,
						config.tile
					)
					top:Box(
						sx * (hl - 0.025),
						h - apron / 2,
						sz * (hw + 0.001),
						0.05,
						apron + 0.004,
						0.004,
						0.001,
						config.tile
					)
				end
			end

			local r = config.tube
			local attach = h - apron - r
			local za, zb = hw - 0.09, hw - 0.09 + 2 * r + 0.004
			local x_top, x_foot = config.top_spread, config.foot_spread

			local function pipe(mesh, path, radius, sides, cap_end)
				local ring = {}

				for i, p in ipairs(path) do
					ring[i] = {p[1], p[2], p[3], radius, 0, 0, 1}
				end

				mesh:Tube(ring, {sides = sides, u_repeat = 1, v_length = config.tile, cap = cap_end})
			end

			local function leg_x(top_x, foot_x, y)
				local k = (attach - y) / (attach - config.knee)
				return top_x + (foot_x - top_x) * k * (attach - config.knee) / attach
			end

			local function leg(top_x, foot_x, z)
				local knee_x = leg_x(top_x, foot_x, config.knee)
				local foot_x2 = knee_x + (foot_x - top_x) * 0.18
				return {
					{top_x, attach, z},
					{knee_x, config.knee, z},
					{foot_x2, config.knee * 0.45, z},
					{foot_x2, config.foot_lift, z},
				},
				foot_x2
			end

			local left, foot_a = leg(x_top, -x_foot, -za)
			local arch_path = {}

			for i = #left, 1, -1 do
				arch_path[#arch_path + 1] = left[i]
			end

			for i = 1, 11 do
				local theta = i / 12 * pi
				arch_path[#arch_path + 1] = {x_top + sin(theta) * za * 0.9, attach, -cos(theta) * za}
			end

			for _, p in ipairs((leg(x_top, -x_foot, za))) do
				arch_path[#arch_path + 1] = p
			end

			pipe(frame, MeshBuilder.RoundCorners(arch_path, 0.07, 6), r, 12, false)
			local foot_b

			for _, sz in ipairs{-1, 1} do
				local points
				points, foot_b = leg(-x_top, x_foot, sz * zb)
				pipe(frame, MeshBuilder.RoundCorners(points, 0.07, 6), r, 12, false)
				frame:Box(-x_top, attach + r * 0.5, sz * zb, 0.05, apron * 0.5, 0.045, 0.002, config.tile)
			end

			for _, y in ipairs{config.knee + 0.02, config.knee + 0.1} do
				local x = leg_x(-x_top, x_foot, y)
				pipe(frame, {{x, y, -zb}, {x, y, zb}}, config.bar, 10, false)
			end

			local xa = leg_x(x_top, -x_foot, config.knee + 0.05)
			pipe(
				frame,
				{{xa, config.knee + 0.05, -za}, {xa, config.knee + 0.05, za}},
				config.bar,
				10,
				false
			)
			local cross_y = attach * (1 - x_top / (x_top + x_foot))

			for _, sz in ipairs{-1, 1} do
				pipe(
					frame,
					{{0, cross_y, sz * (za - r)}, {0, cross_y, sz * (zb + r + 0.004)}},
					0.006,
					8,
					true
				)
			end

			local fr, fh = r + 0.003, config.foot_lift + 0.012

			for _, foot in ipairs{{foot_a, -za}, {foot_a, za}, {foot_b, -zb}, {foot_b, zb}} do
				local first = feet:Lathe(
					{
						{0, 0},
						{fr - 0.003, 0},
						{fr, 0.003},
						{fr, fh - 0.004},
						{fr - 0.004, fh},
						{r - 0.001, fh},
					},
					12,
					config.tile
				)
				feet:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {foot[1], 0, foot[2]})
			end

			return {
				{
					mesh = top:Build{name = "props_table_top", static = true},
					material = props.GetMaterial(config.top_material),
				},
				{
					mesh = frame:Build{name = "props_table_frame", static = true},
					material = props.GetMaterial(config.frame_material),
				},
				{
					mesh = feet:Build{name = "props_table_feet", static = true},
					material = props.GetMaterial(config.foot_material),
				},
			}
		end,
	}
)
props.AddGenerator(
	"bench",
	{
		category = "furniture",
		defaults = {
			length = 1.4,
			depth = 0.36,
			height = 0.45,
			planks = 3,
			gap = 0.012,
			plank_thickness = 0.028,
			leg = 0.05,
			overhang = 0.12,
			material = "wood_varnished",
			tile = 0.9,
		},
		build = function(config, rng)
			local mesh = MeshBuilder.New()
			local h = config.height - config.plank_thickness
			local plank_depth = (config.depth - config.gap * (config.planks - 1)) / config.planks
			local leg = config.leg

			for i = 0, config.planks - 1 do
				local z = -config.depth / 2 + plank_depth / 2 + i * (plank_depth + config.gap)
				local sag = rng:Range(-0.002, 0.002)
				mesh:Box(
					rng:Range(-0.01, 0.01),
					h + config.plank_thickness / 2 + sag,
					z,
					config.length - rng:Range(0, 0.015),
					config.plank_thickness,
					plank_depth,
					0.003,
					config.tile
				)
			end

			local x = config.length / 2 - config.overhang
			local leg_z = config.depth / 2 - leg / 2 - 0.01

			for _, sx in ipairs{-1, 1} do
				for _, sz in ipairs{-1, 1} do
					mesh:Box(sx * x, h / 2, sz * leg_z, leg, h, leg, 0.004, config.tile)
				end

				mesh:Box(
					sx * x,
					h - leg * 0.6,
					0,
					leg * 0.8,
					leg * 1.2,
					config.depth - 0.02,
					0.003,
					config.tile
				)
				mesh:Box(sx * x, 0.1, 0, leg * 0.6, leg * 0.8, leg_z * 2, 0.003, config.tile)
			end

			mesh:Box(0, 0.1, 0, x * 2, leg * 0.8, leg * 0.6, 0.003, config.tile)
			return {
				{
					mesh = mesh:Build{name = "props_bench", static = true},
					material = props.GetMaterial(config.material),
				},
			}
		end,
	}
)
props.AddPreset("furniture", "stool_red_low", "plastic_stool", {seed = 1})
props.AddPreset(
	"furniture",
	"stool_blue_low",
	"plastic_stool",
	{seed = 2, material = "plastic_blue"}
)
props.AddPreset(
	"furniture",
	"stool_red_tall",
	"plastic_stool",
	{
		seed = 3,
		height = 0.45,
		seat = 0.3,
		base = 0.38,
		band = 0.07,
		gap = 0.09,
		rail = 0.04,
	}
)
props.AddPreset("furniture", "table_inox_120", "folding_table", {seed = 1})
props.AddPreset(
	"furniture",
	"table_inox_140",
	"folding_table",
	{seed = 2, length = 1.4, width = 0.7}
)
props.AddPreset("furniture", "bench_wood", "bench", {seed = 1})
props.AddPreset(
	"furniture",
	"bench_weathered",
	"bench",
	{seed = 2, material = "wood_weathered", length = 1.8}
)
props.AddPreset("furniture", "stone_bench_red", "stone_bench", {seed = 1})
props.AddPreset(
	"furniture",
	"stone_bench_green",
	"stone_bench",
	{seed = 2, main_material = "terrazzo_green"}
)
props.AddPreset(
	"furniture",
	"stone_bench_square",
	"stone_bench",
	{
		seed = 3,
		main_material = "terrazzo_green",
		end_material = "terrazzo_white",
		legs = "square",
		leg_material = "terrazzo_white",
	}
)
return furniture
