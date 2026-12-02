local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local Collision = import("lua/procedural/collision.lua")
local props = import("lua/props/props.lua")
local furniture = {}
furniture.MARGIN = 0.004
local sin, cos, sqrt, pi = math.sin, math.cos, math.sqrt, math.pi

function furniture.AxisRotation(ux, uy, uz, angle)
	local c, sn = cos(angle), sin(angle)
	local t = 1 - c
	return {t * ux * ux + c, t * ux * uy + sn * uz, t * ux * uz - sn * uy},
	{t * ux * uy - sn * uz, t * uy * uy + c, t * uy * uz + sn * ux},
	{t * ux * uz + sn * uy, t * uy * uz - sn * ux, t * uz * uz + c}
end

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
			age = 0,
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
			mass = 0.9,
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
			local collision = Collision.New()
			local maps, corners = {}, {}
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

				collision:Region(map, -half_length, half_length, window_top, wall_top, config.wall)
				collision:Region(map, -half_length, half_length, config.gap, window_bottom, config.wall)
				maps[side], corners[side] = map, corner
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

			for side = 0, 3 do
				local here, nxt = maps[side], maps[(side + 1) % 4]
				local column = {}

				for _, y in ipairs{0, wall_top} do
					for _, w in ipairs{0, config.wall} do
						for _, u in ipairs{half_length - leg, half_length} do
							column[#column + 1] = {here(u, y, w)}
						end

						for _, u in ipairs{-half_length, -half_length + leg} do
							column[#column + 1] = {nxt(u, y, w)}
						end

						for _, theta in ipairs{pi / 6, pi / 3} do
							column[#column + 1] = {corners[side](theta, y, w)}
						end
					end
				end

				collision:Points(column)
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

			collision:Box(
				0,
				config.height - (config.seat_thickness + config.sag) / 2,
				0,
				config.seat,
				config.seat_thickness + config.sag,
				config.seat
			)
			return {
				{
					mesh = mesh:Build{name = "props_stool", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build{
					Mass = config.mass,
					AutomaticMass = false,
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					Restitution = 0.1,
					SurfaceType = "plastic",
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
			age = 0,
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
			local collision = Collision.New()
			collision:Box(0, h - apron / 2, 0, config.length, apron, config.width)
			collision:Path(left, r)
			collision:Path((leg(x_top, -x_foot, za)), r)
			local arch_hull = {}

			for i = 0, 6 do
				local theta = i / 6 * pi
				local x, z = x_top + sin(theta) * za * 0.9, -cos(theta) * za
				arch_hull[#arch_hull + 1] = {x, attach - r, z}
				arch_hull[#arch_hull + 1] = {x, attach + r, z}
			end

			collision:Points(arch_hull)
			local foot_b

			for _, sz in ipairs{-1, 1} do
				local points
				points, foot_b = leg(-x_top, x_foot, sz * zb)
				pipe(frame, MeshBuilder.RoundCorners(points, 0.07, 6), r, 12, false)
				collision:Path(points, r)
				frame:Box(-x_top, attach + r * 0.5, sz * zb, 0.05, apron * 0.5, 0.045, 0.002, config.tile)
			end

			for _, y in ipairs{config.knee + 0.02, config.knee + 0.1} do
				local x = leg_x(-x_top, x_foot, y)
				pipe(frame, {{x, y, -zb}, {x, y, zb}}, config.bar, 10, false)
				collision:Tube({x, y, -zb}, {x, y, zb}, config.bar)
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
				collision:Tube({foot[1], 0, foot[2]}, {foot[1], fh, foot[2]}, fr)
			end

			return {
				{
					mesh = top:Build{name = "props_table_top", static = true},
					material = props.GetMaterial(config.top_material, config.age),
				},
				{
					mesh = frame:Build{name = "props_table_frame", static = true},
					material = props.GetMaterial(config.frame_material, config.age),
				},
				{
					mesh = feet:Build{name = "props_table_feet", static = true},
					material = props.GetMaterial(config.foot_material, config.age),
				},
				physics = collision:Build{
					Mass = 7.5 * config.length,
					AutomaticMass = false,
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					Restitution = 0.1,
					SurfaceType = "metal",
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
			age = 0,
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
			local mesh, collision = MeshBuilder.New(), Collision.New()

			local function box(x, y, z, sx, sy, sz, bevel)
				mesh:Box(x, y, z, sx, sy, sz, bevel, config.tile)
				collision:Box(x, y, z, sx, sy, sz)
			end

			local h = config.height - config.plank_thickness
			local plank_depth = (config.depth - config.gap * (config.planks - 1)) / config.planks
			local leg = config.leg

			for i = 0, config.planks - 1 do
				local z = -config.depth / 2 + plank_depth / 2 + i * (plank_depth + config.gap)
				local sag = rng:Range(-0.002, 0.002)
				box(
					rng:Range(-0.01, 0.01),
					h + config.plank_thickness / 2 + sag,
					z,
					config.length - rng:Range(0, 0.015),
					config.plank_thickness,
					plank_depth,
					0.003
				)
			end

			local x = config.length / 2 - config.overhang
			local leg_z = config.depth / 2 - leg / 2 - 0.01

			for _, sx in ipairs{-1, 1} do
				for _, sz in ipairs{-1, 1} do
					box(sx * x, h / 2, sz * leg_z, leg, h, leg, 0.004)
				end

				box(
					sx * x,
					h - leg * 0.6,
					0,
					leg * 0.8,
					leg * 1.2,
					config.depth - 0.02,
					0.003
				)
				box(sx * x, 0.1, 0, leg * 0.6, leg * 0.8, leg_z * 2, 0.003)
			end

			box(0, 0.1, 0, x * 2, leg * 0.8, leg * 0.6, 0.003)
			return {
				{
					mesh = mesh:Build{name = "props_bench", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build{
					Mass = 18,
					AutomaticMass = false,
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					Restitution = 0.1,
					SurfaceType = "wood_furniture",
				},
			}
		end,
	}
)
props.AddGenerator(
	"stone_bench",
	{
		category = "furniture",
		defaults = {
			age = 0,
			length = 1.3,
			depth = 0.38,
			seat_height = 0.42,
			seat_thickness = 0.045,
			lip = 0.062,
			lip_depth = 0.035,
			nose = 0.035,
			back_height = 0.27,
			back_thickness = 0.045,
			back_gap = 0.08,
			back_tilt = 12,
			ends = 0.24,
			stripe = 0.018,
			white_stripe = 0.022,
			legs = "curved",
			leg_inset = 0.2,
			leg_width = 0.06,
			leg_thickness = 0.065,
			flare = 0.045,
			flare_height = 0.14,
			main_material = "terrazzo_red",
			end_material = "terrazzo_yellow",
			stripe_material = "terrazzo_white",
			leg_material = "terrazzo_grey",
			mass = 120,
			tile = 0.6,
		},
		build = function(config)
			local builders, order = {}, {}

			local function builder(material)
				if not builders[material] then
					builders[material] = MeshBuilder.New()
					order[#order + 1] = material
				end

				return builders[material]
			end

			local function arc(out, cx, cy, rx, ry, from, to, steps)
				for i = 0, steps do
					local angle = math.rad(from + (to - from) * i / steps)
					out[#out + 1] = {cx + cos(angle) * rx, cy + sin(angle) * ry}
				end
			end

			local half_depth = config.depth / 2
			local top = config.seat_height
			local t = config.seat_thickness
			local seat = {}
			arc(seat, -half_depth + 0.01, top - 0.01, 0.01, 0.01, 180, 90, 3)
			arc(
				seat,
				half_depth - config.nose,
				top - config.nose,
				config.nose,
				config.nose,
				90,
				0,
				8
			)
			arc(seat, half_depth - 0.012, top - config.lip + 0.012, 0.012, 0.012, 0, -90, 4)
			seat[#seat + 1] = {half_depth - config.lip_depth, top - config.lip}
			seat[#seat + 1] = {half_depth - config.lip_depth, top - t}
			seat[#seat + 1] = {-half_depth, top - t}
			local tilt = math.rad(config.back_tilt)
			local post_z = -half_depth

			local function post_front(y)
				return post_z - math.tan(tilt) * math.max(y - top, 0)
			end

			local up_z, up_y = -math.sin(tilt), math.cos(tilt)
			local front_z, front_y = math.cos(tilt), math.sin(tilt)
			local back_bottom = top + config.back_gap
			local origin_z = post_front(back_bottom) + front_z * config.back_thickness
			local origin_y = back_bottom + front_y * config.back_thickness
			local bt, bh = config.back_thickness, config.back_height
			local back = {{0, 0}}
			arc(back, -0.03, bh - 0.03, 0.03, 0.03, 0, 90, 6)
			arc(back, -bt + 0.008, bh - 0.008, 0.008, 0.008, 90, 180, 3)
			back[#back + 1] = {-bt, 0}

			local function back_map(x0)
				return function(u, v, w)
					return x0 + w,
					origin_y + front_y * u + up_y * v,
					origin_z + front_z * u + up_z * v
				end
			end

			local function seat_map(x0)
				return function(u, v, w)
					return x0 + w, v, u
				end
			end

			local half_length = config.length / 2
			local sections = {
				{config.ends, config.end_material},
				{config.stripe, config.main_material},
				{config.white_stripe, config.stripe_material},
				{
					config.length - 2 * (
						config.ends + config.stripe + config.white_stripe
					),
					config.main_material,
				},
				{config.white_stripe, config.stripe_material},
				{config.stripe, config.main_material},
				{config.ends, config.end_material},
			}
			local x = -half_length

			for i, section in ipairs(sections) do
				local options = {start_cap = i == 1, end_cap = i == #sections, u_offset = x + half_length}
				local mesh = builder(section[2])
				mesh:Slab({seat}, section[1], seat_map(x), config.tile, options)
				mesh:Slab({back}, section[1], back_map(x), config.tile, options)
				x = x + section[1]
			end

			local collision = Collision.New()

			local function outline_hull(outline, map, depth)
				local points = {}

				for _, p in ipairs(outline) do
					for _, w in ipairs{0, depth} do
						points[#points + 1] = {map(p[1], p[2], w)}
					end
				end

				collision:Points(points)
			end

			outline_hull(seat, seat_map(-half_length), config.length)
			outline_hull(back, back_map(-half_length), config.length)
			local legs = builder(config.leg_material)
			local w, lt = config.leg_width, config.leg_thickness
			local under = top - t
			local back_top_y = origin_y + up_y * bh - 0.03

			for _, side in ipairs{-1, 1} do
				local x0 = side * (half_length - config.leg_inset) - lt / 2

				local function map(u, v, depth)
					return x0 + depth, v, u
				end

				if config.legs == "curved" then
					local front_z = half_depth - config.lip_depth - 0.01
					local front = {{front_z - w, under}, {front_z - w, 0}}
					arc(
						front,
						front_z + config.flare,
						config.flare_height,
						config.flare,
						config.flare_height,
						270,
						180,
						6
					)
					front[#front + 1] = {front_z, under}
					legs:Slab({front}, lt, map, config.tile)
					outline_hull(front, map, lt)
					local rear = {
						{post_z, 0},
						{post_z, top},
						{post_front(back_top_y), back_top_y},
						{post_front(back_top_y) - w, back_top_y},
						{post_z - w, top},
					}
					arc(
						rear,
						post_z - w - config.flare,
						config.flare_height,
						config.flare,
						config.flare_height,
						0,
						-90,
						6
					)
					legs:Slab({rear}, lt, map, config.tile)
					local lower = {{post_z, 0}, {post_z, top}, {post_z - w, top}}

					for k = 6, #rear do
						lower[#lower + 1] = rear[k]
					end

					outline_hull(lower, map, lt)
					outline_hull({rear[2], rear[3], rear[4], rear[5]}, map, lt)
					collision:Box(x0 + lt / 2, under - 0.03, (post_z + front_z) / 2, lt, 0.06, front_z - post_z)
					legs:Box(
						x0 + lt / 2,
						under - 0.03,
						(post_z + front_z) / 2,
						lt,
						0.06,
						front_z - post_z,
						0.004,
						config.tile
					)
				else
					local front_z = half_depth - config.lip_depth - 0.05
					legs:Box(x0 + lt / 2, under / 2, front_z, lt, under, lt, 0.005, config.tile)
					collision:Box(x0 + lt / 2, under / 2, front_z, lt, under, lt)
					local rear = {
						{post_z, 0},
						{post_z, top},
						{post_front(back_top_y), back_top_y},
						{post_front(back_top_y) - lt, back_top_y},
						{post_z - lt, top},
						{post_z - lt, 0},
					}
					legs:Slab({rear}, lt, map, config.tile)
					outline_hull({rear[1], rear[2], rear[5], rear[6]}, map, lt)
					outline_hull({rear[2], rear[3], rear[4], rear[5]}, map, lt)
				end
			end

			local parts = {}

			for _, material in ipairs(order) do
				parts[#parts + 1] = {
					mesh = builders[material]:Build{name = "props_stone_bench", static = true},
					material = props.GetMaterial(material, config.age),
				}
			end

			parts.physics = collision:Build{
				Mass = config.mass,
				AutomaticMass = false,
				CollisionMargin = furniture.MARGIN,
				Friction = 0.6,
				Restitution = 0.1,
				SurfaceType = "concrete",
			}
			return parts
		end,
	}
)
props.AddGenerator(
	"round_stool",
	{
		category = "furniture",
		defaults = {
			age = 0,
			height = 0.45,
			radius = 0.15,
			rim = 0.032,
			sheet = 0.0015,
			leg_radius = 0.0105,
			splay = 0.012,
			ring_out = 0.035,
			sleeves = 0.05,
			sides = 48,
			mass = 1.6,
			top_material = "metal_knurled",
			material = "metal_polished",
			foot_material = "rubber_black",
			tile = 0.4,
		},
		build = function(config)
			local top, steel, feet = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local h, R, rim, sheet = config.height, config.radius, config.rim, config.sheet
			local inner = R - 0.008
			local circle = {}

			for i = 0, config.sides - 1 do
				local angle = i / config.sides * pi * 2
				circle[#circle + 1] = {cos(angle) * inner, sin(angle) * inner}
			end

			top:Slab(
				{circle},
				sheet,
				function(u, v, w)
					return u, h - w, v
				end,
				config.tile,
				{
					joined = function()
						return true
					end,
				}
			)

			steel:Lathe(
				{
					{inner, h - sheet},
					{R - 0.004 - sheet, h - sheet - 0.002},
					{R - 0.004 - sheet, h - rim + 0.004},
					{R - 0.004, h - rim},
					{R, h - rim + 0.006},
					{R, h - 0.01},
					{R - 0.003, h - 0.002},
					{inner, h},
				},
				config.sides,
				config.tile
			)
			local r = config.leg_radius
			local sleeve = r + 0.004
			local ring_y = sleeve
			local leg_top = R - 0.014
			local leg_foot = leg_top + config.splay
			local ring_radius = leg_foot + config.ring_out

			local function pipe(mesh, path, radii, sides)
				local ring = {}

				for i, p in ipairs(path) do
					ring[i] = {p[1], p[2], p[3], type(radii) == "table" and radii[i] or radii, 0, 0, 1}
				end

				mesh:Tube(ring, {sides = sides, u_repeat = 1, v_length = config.tile})
			end

			local collision = Collision.New()
			local seat_hull = {}

			for i = 0, 15 do
				local angle = i / 16 * pi * 2
				seat_hull[#seat_hull + 1] = {cos(angle) * R, h, sin(angle) * R}
				seat_hull[#seat_hull + 1] = {cos(angle) * R, h - rim, sin(angle) * R}
			end

			collision:Points(seat_hull)

			for k = 0, 3 do
				local angle = k * pi / 2 + pi / 4
				local c, s = cos(angle), sin(angle)
				local points = {
					{c * leg_top, h - sheet - 0.004, s * leg_top},
					{c * leg_top, h - rim - 0.01, s * leg_top},
					{c * leg_foot, ring_y, s * leg_foot},
					{c * ring_radius, ring_y, s * ring_radius},
				}
				pipe(steel, MeshBuilder.RoundCorners(points, 0.04, 8), r, 12)
				collision:Path({points[1], points[2], points[3]}, r)
			end

			for k = 0, 7 do
				local a0, a1 = k * pi / 4, (k + 1) * pi / 4
				collision:Tube(
					{cos(a0) * ring_radius, ring_y, sin(a0) * ring_radius},
					{cos(a1) * ring_radius, ring_y, sin(a1) * ring_radius},
					sleeve
				)
			end

			local base = {}

			for i = 0, config.sides do
				local angle = i / config.sides * pi * 2
				base[#base + 1] = {cos(angle) * ring_radius, ring_y, sin(angle) * ring_radius}
			end

			pipe(steel, base, r, 12)
			local half = config.sleeves / 2 / ring_radius

			for k = 0, 3 do
				local path, radii = {}, {}
				local steps = 14

				for i = 0, steps do
					local angle = k * pi / 2 + (i / steps * 2 - 1) * half
					path[#path + 1] = {cos(angle) * ring_radius, ring_y, sin(angle) * ring_radius}
					radii[#radii + 1] = (
							i == 0 or
							i == steps
						)
						and
						r + 0.0015 or
						(
							i % 2 == 0 and
							sleeve or
							sleeve - 0.0015
						)
				end

				pipe(feet, path, radii, 12)
			end

			return {
				{
					mesh = top:Build{name = "props_round_stool_top", static = true},
					material = props.GetMaterial(config.top_material, config.age),
				},
				{
					mesh = steel:Build{name = "props_round_stool", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = feet:Build{name = "props_round_stool_feet", static = true},
					material = props.GetMaterial(config.foot_material, config.age),
				},
				physics = collision:Build{
					Mass = config.mass,
					AutomaticMass = false,
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					Restitution = 0.1,
					SurfaceType = "metal",
				},
			}
		end,
	}
)
props.AddGenerator(
	"market_umbrella",
	{
		category = "furniture",
		defaults = {
			canopy = true,
			radius = 1.2,
			apex = 2.35,
			drop = 0.38,
			ribs = 8,
			sag = 0.04,
			valance = 0.12,
			tilt = 0,
			lean = 2,
			hinge = 0.3,
			runner = 0.42,
			stub = 0.6,
			pole_radius = 0.019,
			rib_radius = 0.0055,
			base = "bucket",
			bucket_radius = 0.15,
			bucket_height = 0.28,
			age = 0.6,
			fabric = "canvas_white",
			fabric2 = "canvas_white",
			frame_material = "metal_steel",
			bucket_material = "plastic_white",
			concrete_material = "concrete",
			mass = 28,
		},
		build = function(config, rng)
			local age = config.age
			local fabric = {MeshBuilder.New(), MeshBuilder.New()}
			local frame, bucket, concrete = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local br, bh = config.bucket_radius, config.bucket_height
			local bottom_r = br * 0.86
			local r = config.rib_radius

			local function wall(y)
				return bottom_r + (br - bottom_r) * y / bh
			end

			local function pipe(mesh, path, radius, sides)
				local ring = {}

				for i, p in ipairs(path) do
					ring[i] = {p[1], p[2], p[3], radius, 0, 0, 1}
				end

				mesh:Tube(ring, {sides = sides, u_repeat = 1, v_length = 0.5, cap = true})
			end

			local fill_y

			if config.base == "bucket" then
				fill_y = bh - 0.04
				local profile = {{0, 0.004}, {bottom_r - 0.012, 0}, {bottom_r, 0.012}}

				for _, ridge in ipairs{bh - 0.1, bh - 0.065} do
					profile[#profile + 1] = {wall(ridge - 0.006), ridge - 0.006}
					profile[#profile + 1] = {wall(ridge) + 0.004, ridge}
					profile[#profile + 1] = {wall(ridge + 0.006), ridge + 0.006}
				end

				for _, p in ipairs{
					{wall(bh - 0.014) + 0.002, bh - 0.014},
					{br + 0.007, bh - 0.01},
					{br + 0.007, bh},
					{br - 0.003, bh + 0.002},
					{wall(bh - 0.01) - 0.004, bh - 0.01},
					{wall(fill_y) - 0.004, fill_y},
				} do
					profile[#profile + 1] = p
				end

				bucket:Lathe(profile, 28, 0.5)
				concrete:Lathe(
					{{wall(fill_y) - 0.004, fill_y}, {br * 0.5, fill_y + 0.004}, {0, fill_y + 0.008}},
					28,
					0.5
				)
				local ear_y = bh - 0.035

				for _, side in ipairs{-1, 1} do
					bucket:Box(side * (wall(ear_y) + 0.004), ear_y, 0, 0.008, 0.03, 0.026, 0.002, 0.5)
				end

				local bail = {}
				local hang = rng:Range(0.08, 0.14)

				for i = 0, 24 do
					local phi = i / 24 * pi
					local y = ear_y - math.sin(phi) * hang
					local rr = wall(y) + 0.01
					bail[#bail + 1] = {cos(phi) * rr, y, math.sin(phi) * rr}
				end

				pipe(frame, bail, 0.0022, 6)
			else
				fill_y = bh - 0.02
				local profile = {{0, 0.003}, {bottom_r - 0.01, 0}, {bottom_r, 0.01}}

				for _, ridge in ipairs{bh - 0.1, bh - 0.065} do
					profile[#profile + 1] = {wall(ridge - 0.006), ridge - 0.006}
					profile[#profile + 1] = {wall(ridge) - 0.003, ridge}
					profile[#profile + 1] = {wall(ridge + 0.006), ridge + 0.006}
				end

				for _, p in ipairs{
					{wall(fill_y - 0.01), fill_y - 0.01},
					{wall(fill_y) - 0.012, fill_y},
					{br * 0.5, fill_y + 0.008},
					{0, fill_y + 0.012},
				} do
					profile[#profile + 1] = p
				end

				concrete:Lathe(profile, 28, 0.5)
			end

			collision:Tube({0, 0, 0}, {0, bh, 0}, br)
			local lean_angle = math.rad(config.lean * (0.4 + age) * rng:Range(0.4, 1))
			local lean_dir = rng:Next() * pi * 2
			local lx, ly, lz = furniture.AxisRotation(cos(lean_dir), 0, sin(lean_dir), lean_angle)
			local lean_origin = {-fill_y * ly[1], fill_y - fill_y * ly[2], -fill_y * ly[3]}

			local function lean(x, y, z)
				return lx[1] * x + ly[1] * y + lz[1] * z + lean_origin[1],
				lx[2] * x + ly[2] * y + lz[2] * z + lean_origin[2],
				lx[3] * x + ly[3] * y + lz[3] * z + lean_origin[3]
			end

			local pole_first = frame:GetVertexCount()

			if not config.canopy then
				local top = fill_y + config.stub
				pipe(frame, {{0, fill_y - 0.1, 0}, {0, top, 0}}, config.pole_radius, 12)
				frame:Transform(pole_first, lx, ly, lz, lean_origin)
				collision:Tube({lean(0, fill_y, 0)}, {lean(0, top, 0)}, config.pole_radius)
				local parts = {
					{
						mesh = frame:Build{name = "props_umbrella_pole", static = true},
						material = props.GetMaterial(config.frame_material, age),
					},
					{
						mesh = concrete:Build{name = "props_umbrella_concrete", static = true},
						material = props.GetMaterial(config.concrete_material, age),
					},
				}

				if not bucket:IsEmpty() then
					parts[#parts + 1] = {
						mesh = bucket:Build{name = "props_umbrella_bucket", static = true},
						material = props.GetMaterial(config.bucket_material, age),
					}
				end

				parts.physics = collision:Build{
					Mass = config.mass - 3,
					AutomaticMass = false,
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					Restitution = 0.1,
					SurfaceType = "concrete",
				}
				return parts
			end

			local R, drop, ribs = config.radius, config.drop, config.ribs
			local apex_y = config.apex
			local hinge_y = apex_y - config.hinge
			local span = pi * 2 / ribs
			local tilt = math.rad(config.tilt)
			local ax = {math.cos(tilt), -math.sin(tilt), 0}
			local ay = {math.sin(tilt), math.cos(tilt), 0}
			local az = {0, 0, 1}
			local sag = config.sag * (1 + 1.5 * age)
			local droop = {}

			for k = 0, ribs - 1 do
				droop[k] = rng:Range(-1, 1) * (0.008 + 0.035 * age)
			end

			droop[ribs] = droop[0]

			local function rotate(x, y, z)
				y = y - hinge_y
				return ax[1] * x + ay[1] * y + az[1] * z,
				hinge_y + ax[2] * x + ay[2] * y + az[2] * z,
				ax[3] * x + ay[3] * y + az[3] * z
			end

			local function rib_height(k, s)
				return apex_y - drop * s ^ 1.6 - droop[k] * s ^ 2
			end

			local function canopy(k, t, s)
				local across = math.sin(pi * t)
				local radius = s * R * (1 - (1 - math.cos(span / 2)) * across)
				local theta = (k + t) * span
				local height = rib_height(k, s) + (rib_height(k + 1, s) - rib_height(k, s)) * t
				return cos(theta) * radius, height - sag * across * s ^ 2, sin(theta) * radius
			end

			for k = 0, ribs - 1 do
				local mesh = fabric[k % 2 + 1]

				mesh:Patch(10, 16, function(t, s)
					local x, y, z = canopy(k, t, s)
					return x, y, z, t, s * 0.96
				end)

				if config.valance > 0 then
					mesh:Patch(10, 2, function(t, v)
						local x, y, z = canopy(k, t, 1)
						local flare = 1 + v * 0.02
						return x * flare, y - v * config.valance, z * flare, t, 0.96 + v * 0.04
					end)
				end
			end

			local canopy_first = frame:GetVertexCount()
			local runner_y = apex_y - config.runner

			for k = 0, ribs - 1 do
				local c, s = cos(k * span), sin(k * span)
				local path = {}

				for i = 0, 10 do
					local f = 0.03 + i / 10 * 0.97
					path[#path + 1] = {c * f * R, rib_height(k, f) - r * 1.5, s * f * R}
				end

				pipe(frame, path, r, 6)
				local m = 0.45
				pipe(
					frame,
					{
						{c * 0.03, runner_y, s * 0.03},
						{c * m * R, rib_height(k, m) - r * 2, s * m * R},
					},
					r * 0.8,
					6
				)
			end

			pipe(frame, {{0, hinge_y, 0}, {0, apex_y + 0.06, 0}}, config.pole_radius, 12)
			frame:Lathe(
				{
					{0, runner_y - 0.04},
					{0.032, runner_y - 0.04},
					{0.032, runner_y + 0.04},
					{0, runner_y + 0.04},
				},
				12,
				0.5
			)
			frame:Lathe(
				{
					{0, apex_y + 0.02},
					{0.05, apex_y + 0.02},
					{0.03, apex_y + 0.07},
					{0, apex_y + 0.09},
				},
				12,
				0.5
			)
			local pivot = {-hinge_y * ay[1], hinge_y - hinge_y * ay[2], -hinge_y * ay[3]}

			for _, mesh in ipairs(fabric) do
				mesh:Transform(0, ax, ay, az, pivot)
				mesh:Transform(0, lx, ly, lz, lean_origin)
			end

			frame:Transform(canopy_first, ax, ay, az, pivot)
			pipe(frame, {{0, fill_y - 0.1, 0}, {0, hinge_y + 0.002, 0}}, config.pole_radius, 12)
			frame:Transform(canopy_first, lx, ly, lz, lean_origin)
			collision:Tube({lean(0, fill_y, 0)}, {lean(0, hinge_y, 0)}, config.pole_radius)
			local hull = {{lean(rotate(0, apex_y + 0.09, 0))}}

			for k = 0, ribs - 1 do
				local c, s = cos(k * span), sin(k * span)
				hull[#hull + 1] = {lean(rotate(c * R, rib_height(k, 1) - config.valance, s * R))}
			end

			collision:Points(hull)
			collision:Tube({lean(rotate(0, hinge_y, 0))}, {lean(rotate(0, apex_y, 0))}, config.pole_radius)
			local parts = {}

			for i, mesh in ipairs(fabric) do
				parts[#parts + 1] = {
					mesh = mesh:Build{name = "props_umbrella_fabric", static = true},
					material = props.GetMaterial(i == 1 and config.fabric or config.fabric2, age),
				}
			end

			parts[#parts + 1] = {
				mesh = frame:Build{name = "props_umbrella_frame", static = true},
				material = props.GetMaterial(config.frame_material, age),
			}
			parts[#parts + 1] = {
				mesh = concrete:Build{name = "props_umbrella_concrete", static = true},
				material = props.GetMaterial(config.concrete_material, age),
			}

			if not bucket:IsEmpty() then
				parts[#parts + 1] = {
					mesh = bucket:Build{name = "props_umbrella_bucket", static = true},
					material = props.GetMaterial(config.bucket_material, age),
				}
			end

			parts.physics = collision:Build{
				Mass = config.mass,
				AutomaticMass = false,
				CollisionMargin = furniture.MARGIN,
				Friction = 0.6,
				Restitution = 0.1,
				SurfaceType = "metal",
			}
			return parts
		end,
	}
)
props.AddGenerator(
	"plastic_table",
	{
		category = "furniture",
		defaults = {
			age = 0,
			width = 0.635,
			depth = 0.435,
			height = 0.5,
			splay = 0.035,
			top_thickness = 0.005,
			wall = 0.004,
			corner = 0.03,
			apron = 0.045,
			leg_top = 0.075,
			leg_foot = 0.045,
			arch = 0.07,
			mass = 2.2,
			material = "plastic_periwinkle",
			top_material = "plastic_periwinkle_embossed",
			tile = 0.25,
		},
		build = function(config)
			local body, top = MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local wall_top = config.height - config.top_thickness
			local r = config.corner
			local halves = {config.width / 2 - 0.004, config.depth / 2 - 0.004}

			local function half(axis, y)
				return halves[axis] + config.splay * (1 - y / wall_top)
			end

			local apron_bottom = wall_top - config.apron
			local maps, corners = {}, {}
			local offset = 0

			for side = 0, 3 do
				local c, sn = cos(side * pi / 2), sin(side * pi / 2)
				local normal_axis = side % 2 + 1
				local along_axis = 3 - normal_axis
				local length = (halves[along_axis] + config.splay / 2) - r

				local function map(u, v, w)
					local along = u * (half(along_axis, v) - r) / length
					local out = half(normal_axis, v) - w
					return c * out - sn * along, v, sn * out + c * along
				end

				local inner_top = -length + config.leg_top
				local inner_foot = -length + config.leg_foot
				local outline = {{-length, 0}, {inner_foot, 0}}
				local ar = config.arch

				for i = 0, 10 do
					local angle = pi - i / 10 * pi / 2
					outline[#outline + 1] = {inner_top + ar + cos(angle) * ar, apron_bottom - ar + sin(angle) * ar}
				end

				for i = 0, 10 do
					local angle = pi / 2 - i / 10 * pi / 2
					outline[#outline + 1] = {-inner_top - ar + cos(angle) * ar, apron_bottom - ar + sin(angle) * ar}
				end

				outline[#outline + 1] = {-inner_foot, 0}
				outline[#outline + 1] = {length, 0}
				outline[#outline + 1] = {length, wall_top}
				outline[#outline + 1] = {-length, wall_top}
				local step = wall_top / math.ceil(wall_top / 0.01)
				body:Slab(
					{MeshBuilder.Subdivide(outline, step * 1.0001)},
					config.wall,
					map,
					config.tile,
					{
						u_offset = offset + length,
						joined = function(a, b)
							return math.abs(a[1]) == length and math.abs(b[1]) == length
						end,
					}
				)
				collision:Region(map, -length, length, apron_bottom, wall_top, config.wall)
				local next_axis = along_axis
				local nc, ns = -sn, c

				local function corner(theta, y, w)
					local radius = r - w
					local dx, dz = c * cos(theta) + nc * sin(theta), sn * cos(theta) + ns * sin(theta)
					local a, b = half(normal_axis, y) - r, half(next_axis, y) - r
					return c * a + nc * b + dx * radius, y, sn * a + ns * b + dz * radius
				end

				maps[side], corners[side] = {map, length, inner_foot, inner_top}, corner
				local rows = math.floor(wall_top / step + 0.5)
				local arc = r * pi / 2

				for _, w in ipairs{0, config.wall} do
					body:Patch(rows, 12, function(t, s)
						local x, y, z = corner(s * pi / 2, t * wall_top, w)
						return x,
						y,
						z,
						(offset + 2 * length + s * arc) / config.tile,
						t * wall_top / config.tile
					end)
				end

				body:Patch(12, 1, function(s, t)
					local x, y, z = corner(s * pi / 2, 0, t * config.wall)
					return x, y, z, s * arc / config.tile, t * config.wall / config.tile
				end)

				offset = offset + 2 * length + arc
			end

			for side = 0, 3 do
				local here, nxt = maps[side], maps[(side + 1) % 4]
				local column = {}

				for _, y in ipairs{0, apron_bottom} do
					for _, w in ipairs{0, config.wall} do
						local foot_here = y == 0 and here[3] or here[4]
						local foot_next = y == 0 and nxt[3] or nxt[4]
						column[#column + 1] = {here[1](-foot_here, y, w)}
						column[#column + 1] = {here[1](here[2], y, w)}
						column[#column + 1] = {nxt[1](-nxt[2], y, w)}
						column[#column + 1] = {nxt[1](foot_next, y, w)}
						column[#column + 1] = {corners[side](pi / 4, y, w)}
					end
				end

				collision:Points(column)
			end

			local outline = MeshBuilder.Subdivide(furniture.RoundedRect(halves[1], halves[2], r, 8), 0.03)

			top:Slab(
				{outline},
				config.top_thickness,
				function(u, v, w)
					return u, config.height - w, v
				end,
				config.tile
			)

			collision:Box(
				0,
				config.height - config.top_thickness / 2,
				0,
				halves[1] * 2,
				config.top_thickness,
				halves[2] * 2
			)
			return {
				{
					mesh = body:Build{name = "props_plastic_table", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = top:Build{name = "props_plastic_table_top", static = true},
					material = props.GetMaterial(config.top_material, config.age),
				},
				physics = collision:Build{
					Mass = config.mass,
					AutomaticMass = false,
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					Restitution = 0.1,
					SurfaceType = "plastic",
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
		mass = 1.3,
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
props.AddPreset("furniture", "stool_inox", "round_stool", {seed = 1})
props.AddPreset(
	"furniture",
	"stool_inox_low",
	"round_stool",
	{seed = 2, height = 0.32, mass = 1.3}
)
props.AddPreset(
	"furniture",
	"umbrella_white",
	"market_umbrella",
	{seed = 1, tilt = 8, age = 0.75}
)
props.AddPreset(
	"furniture",
	"umbrella_magenta",
	"market_umbrella",
	{
		seed = 4,
		fabric = "canvas_magenta",
		fabric2 = "canvas_magenta",
		valance = 0,
		sag = 0.07,
		drop = 0.42,
		age = 0.75,
	}
)
props.AddPreset(
	"furniture",
	"umbrella_rose",
	"market_umbrella",
	{
		seed = 5,
		fabric = "canvas_rose",
		fabric2 = "canvas_rose",
		valance = 0,
		drop = 0.5,
		radius = 1.1,
		tilt = 5,
		age = 1,
	}
)
props.AddPreset(
	"furniture",
	"umbrella_olive",
	"market_umbrella",
	{
		seed = 6,
		fabric = "canvas_olive",
		fabric2 = "canvas_dark_green",
		drop = 0.26,
		age = 0.75,
	}
)
props.AddPreset(
	"furniture",
	"umbrella_red_stripes",
	"market_umbrella",
	{seed = 2, fabric = "canvas_red", fabric2 = "canvas_white", tilt = 14, age = 0.5}
)
props.AddPreset(
	"furniture",
	"umbrella_blue",
	"market_umbrella",
	{
		seed = 3,
		fabric = "canvas_blue",
		fabric2 = "canvas_blue",
		valance = 0,
		radius = 1.0,
		apex = 2.2,
		base = "cast",
		age = 0.5,
	}
)
props.AddPreset(
	"furniture",
	"umbrella_base_cast",
	"market_umbrella",
	{seed = 7, canopy = false, base = "cast", age = 1}
)
props.AddPreset(
	"furniture",
	"umbrella_base_bucket",
	"market_umbrella",
	{seed = 8, canopy = false, age = 0.75}
)
props.AddPreset("furniture", "table_plastic_blue", "plastic_table", {seed = 1})
props.AddGenerator(
	"plastic_chair",
	{
		category = "furniture",
		defaults = {
			age = 0,
			seat_height = 0.348,
			width = 0.44,
			front = -0.18,
			back = 0.165,
			bend = 0.2,
			flare = 0.12,
			recline = 13,
			wall = 0.0045,
			skirt = 0.022,
			droop = 0.05,
			arm_height = 0.17,
			back_height = 0.3,
			arm_width = 0.042,
			rim_width = 0.03,
			rim_thickness = 0.005,
			lip = 0.014,
			rail = 0.018,
			opening = {0.15, 0.07},
			dish = 0.012,
			roll = 0.02,
			slots = 3,
			slot_width = 0.018,
			slot_spacing = 0.062,
			leg = 0.032,
			leg_foot = 0.022,
			leg_radius = 0.008,
			splay = 0.025,
			rear_splay = 0.05,
			rear_leg = {0.03, 0.018},
			arch = {0.05, 0.07},
			dent = {0.006, 0.018},
			mass = 2,
			material = "plastic_blue",
			tile = 0.25,
		},
		build = function(config)
			local mesh = MeshBuilder.New()
			local collision = Collision.New()
			local half_width, front, back, bend = config.width / 2, config.front, config.back, config.bend
			local wall, skirt, rc = config.wall, config.skirt, config.leg_radius
			local y0 = config.seat_height - skirt
			local seat_v = skirt + 0.005
			local arm_v, back_v = skirt + config.arm_height, skirt + config.back_height
			local rim_t = config.rim_thickness
			local lean = math.tan(math.rad(config.recline))
			local samples = {{0, 0, back, 0, 1}}

			for i = 1, 48 do
				local phi = pi / 2 * (1 - i / 48)
				local x, z = half_width * cos(phi), back - bend + bend * sin(phi)
				local nx, nz = cos(phi) / half_width, sin(phi) / bend
				local length = sqrt(nx * nx + nz * nz)
				local last = samples[#samples]
				samples[#samples + 1] = {
					last[1] + sqrt((x - last[2]) ^ 2 + (z - last[3]) ^ 2),
					x,
					z,
					nx / length,
					nz / length,
				}
			end

			local bend_length = samples[#samples][1]
			local u_end = bend_length + back - bend - front

			local function plan(u)
				local side = u < 0 and -1 or 1
				u = math.abs(u)

				if u >= bend_length then
					return side * half_width, back - bend - (u - bend_length), side, 0
				end

				local i = 1

				while samples[i + 1][1] < u do
					i = i + 1
				end

				local a, b = samples[i], samples[i + 1]
				local t = (u - a[1]) / (b[1] - a[1])
				local nx, nz = math.lerp(t, a[4], b[4]), math.lerp(t, a[5], b[5])
				local length = sqrt(nx * nx + nz * nz)
				return side * math.lerp(t, a[2], b[2]),
				math.lerp(t, a[3], b[3]),
				side * nx / length,
				nz / length
			end

			local top_from, top_to = bend_length * 0.1, bend_length + 0.1

			local function top(u)
				local t = math.clamp((math.abs(u) - top_from) / (top_to - top_from), 0, 1)
				return arm_v + (back_v - arm_v) * (1 + cos(t * pi)) / 2
			end

			local function hinge(v)
				return v > 0.04 and v or v < -0.04 and 0 or (v + 0.04) ^ 2 / 0.16
			end

			local rear_u = 0

			while samples[rear_u + 2] and samples[rear_u + 2][4] < samples[rear_u + 2][5] do
				rear_u = rear_u + 1
			end

			rear_u = samples[rear_u + 1][1]
			local bottom

			local function shell(u, v, w)
				local x, z, nx, nz = plan(u)
				local out = hinge(v) * (
						lean * math.max(nz, 0) + config.flare * math.abs(nx)
					) + hinge(-v) * config.rear_splay / y0 - w
				local dent = config.dent

				if v < 0 then
					out = out - dent[1] * cos(pi / 2 * math.min(1, math.abs(math.abs(u) - rear_u) / dent[2])) ^ 2 * math.clamp((bottom(rear_u) - v) / 0.05, 0, 1)
				end

				return x + nx * out, y0 + v, z + nz * out
			end

			local u_shell = u_end - rc - config.leg

			function bottom(u)
				return -config.droop * cos(math.min(1, math.abs(u) / u_shell) * pi / 2) ^ 2
			end

			local function rail_line(u)
				return top(u) - rim_t - config.rail
			end

			local open_radius = config.opening[2]
			local open_u = config.opening[1] + open_radius
			local rear_leg, arch = config.rear_leg, config.arch

			local function leg_half(v)
				local t = (v + y0) / (bottom(rear_u) + y0)
				local s = math.clamp(1 - (bottom(rear_u) - v) / arch[2], 0, 1)
				return rear_leg[2] + (rear_leg[1] - rear_leg[2]) * t + arch[1] * s * s
			end

			local leg_top = leg_half(bottom(rear_u))
			local right = {}
			local steps = math.ceil(u_shell / 0.01)
			local bottom_us = {rear_u - leg_top, rear_u + leg_top}

			for i = 0, steps do
				bottom_us[#bottom_us + 1] = u_shell * i / steps
			end

			table.sort(bottom_us)

			for _, u in ipairs(bottom_us) do
				if right[#right] == nil or u - right[#right][1] > 1e-6 then
					right[#right + 1] = {u, bottom(u)}
				end
			end

			for _, side in ipairs{-1, 1} do
				local leg_outline = {}
				local count = 24

				for i = 0, count - 1 do
					local v = -y0 + (bottom(rear_u + leg_top) + y0) * i / count
					leg_outline[#leg_outline + 1] = {side * (rear_u + math.min(leg_half(v), leg_top)), v}
				end

				for _, u in ipairs(bottom_us) do
					if u >= rear_u - leg_top - 1e-6 and u <= rear_u + leg_top + 1e-6 then
						table.insert(leg_outline, count + 1, {side * u, bottom(u)})
					end
				end

				for i = count - 1, 0, -1 do
					local v = -y0 + (bottom(rear_u - leg_top) + y0) * i / count
					leg_outline[#leg_outline + 1] = {side * (rear_u - math.min(leg_half(v), leg_top)), v}
				end

				mesh:Slab(
					{leg_outline},
					wall,
					shell,
					config.tile,
					{
						grid = {0.006, 0.03},
						joined = function(a, b)
							return a[2] > -y0 + 1e-6 and
								math.abs(a[2] - bottom(a[1])) < 1e-6 and
								math.abs(b[2] - bottom(b[1])) < 1e-6
						end,
					}
				)
				local hull = {}

				for _, v in ipairs{-y0, bottom(rear_u) - arch[2]} do
					for _, du in ipairs{-1, 0, 1} do
						for _, w in ipairs{0, wall} do
							hull[#hull + 1] = {shell(side * (rear_u + du * leg_half(v)), v, w)}
						end
					end
				end

				collision:Points(hull)
			end

			right[#right + 1] = {u_shell, seat_v}
			local low, high = seat_v, rail_line(open_u)

			for i = 0, 15 do
				local angle = -pi / 2 - i / 16 * pi
				right[#right + 1] = {
					open_u + cos(angle) * open_radius,
					(
						low + high
					) / 2 + sin(angle) * (
						high - low
					) / 2,
				}
			end

			for i = 0, steps do
				local u = open_u + (u_shell - open_u) * i / steps
				right[#right + 1] = {u, rail_line(u)}
			end

			for i = 0, steps - 1 do
				local u = u_shell * (1 - i / steps)
				right[#right + 1] = {u, top(u) - rim_t}
			end

			local outline = {}

			for _, p in ipairs(right) do
				outline[#outline + 1] = p
			end

			outline[#outline + 1] = {0, top(0) - rim_t}

			for i = #right, 2, -1 do
				outline[#outline + 1] = {-right[i][1], right[i][2]}
			end

			local contours = {MeshBuilder.Subdivide(outline, 0.02)}

			for i = 1, config.slots do
				local offset = i - (config.slots + 1) / 2
				local cu = offset * config.slot_spacing
				local r = config.slot_width / 2
				local v_low, v_high = skirt + 0.05 + 0.015 * math.abs(offset), top(cu) - rim_t - 0.04
				local slot = {}

				for k = 0, 8 do
					local angle = k / 8 * pi
					slot[#slot + 1] = {cu + cos(angle) * r, v_high + sin(angle) * r}
				end

				for k = 0, 8 do
					local angle = pi + k / 8 * pi
					slot[#slot + 1] = {cu + cos(angle) * r, v_low + sin(angle) * r}
				end

				contours[#contours + 1] = MeshBuilder.Subdivide(slot, 0.02)
			end

			local function on_top(p)
				return math.abs(p[2] - (top(p[1]) - rim_t)) < 1e-4 or
					(
						math.abs(p[2] - bottom(p[1])) < 1e-6 and
						math.abs(math.abs(p[1]) - rear_u) <= leg_top + 1e-6
					)
			end

			mesh:Slab(
				contours,
				wall,
				shell,
				config.tile,
				{
					grid = 0.025,
					joined = function(a, b)
						return on_top(a) and on_top(b)
					end,
				}
			)

			local function rim_width(u)
				local t = math.clamp((math.abs(u) - top_from) / (top_to - top_from), 0, 1)
				return config.rim_width + (config.arm_width - config.rim_width) * (1 - cos(t * pi)) / 2
			end

			local function rim(u, s, w)
				local x, z, nx, nz = plan(u)
				local v = top(u)
				local out = v * (lean * math.max(nz, 0) + config.flare * math.abs(nx)) - s
				return x + nx * out, y0 + v - w - 0.006 * (s / rim_width(u)) ^ 2, z + nz * out
			end

			local rim_outline = {}
			steps = math.ceil(u_end / 0.01)
			local tip = config.arm_width / 2
			local rim_end = u_end - tip

			for i = -steps, steps do
				rim_outline[#rim_outline + 1] = {i / steps * rim_end, 0}
			end

			for i = 1, 7 do
				local angle = -pi / 2 + i / 8 * pi
				rim_outline[#rim_outline + 1] = {rim_end + cos(angle) * tip, tip + sin(angle) * tip}
			end

			for i = steps, -steps, -1 do
				local u = i / steps * rim_end
				rim_outline[#rim_outline + 1] = {u, rim_width(u)}
			end

			for i = 1, 7 do
				local angle = pi / 2 + i / 8 * pi
				rim_outline[#rim_outline + 1] = {-rim_end + cos(angle) * tip, tip + sin(angle) * tip}
			end

			mesh:Slab({rim_outline}, rim_t, rim, config.tile)
			local lip_outline = {}

			for i = -steps, steps do
				lip_outline[#lip_outline + 1] = {i / steps * rim_end, 0}
			end

			for i = steps, -steps, -1 do
				lip_outline[#lip_outline + 1] = {i / steps * rim_end, config.lip}
			end

			mesh:Slab(
				{lip_outline},
				wall,
				function(u, h, w)
					local x, y, z = rim(u, rim_width(u) - w, rim_t)
					return x, y - h, z
				end,
				config.tile
			)

			local panel = config.opening[1]

			for i = 0, 5 do
				local u0, u1 = -panel + i / 6 * panel * 2, -panel + (i + 1) / 6 * panel * 2
				local hull = {}

				for _, u in ipairs{u0, (u0 + u1) / 2, u1} do
					for _, w in ipairs{0, wall} do
						hull[#hull + 1] = {shell(u, bottom(u), w)}
						hull[#hull + 1] = {shell(u, top(u), w)}
					end

					hull[#hull + 1] = {rim(u, rim_width(u), 0)}
				end

				collision:Points(hull)
			end

			for _, side in ipairs{-1, 1} do
				for k = 0, 3 do
					local u0 = panel + k / 4 * (u_end - panel)
					local u1 = panel + (k + 1) / 4 * (u_end - panel)
					local hull = {}

					for _, u in ipairs{u0, (u0 + u1) / 2, u1} do
						hull[#hull + 1] = {shell(side * u, rail_line(u), 0)}
						hull[#hull + 1] = {rim(side * u, 0, 0)}
						hull[#hull + 1] = {rim(side * u, rim_width(u), 0)}
						hull[#hull + 1] = {rim(side * u, rim_width(u), rim_t)}
					end

					collision:Points(hull)
				end
			end

			local arc = rc * pi / 4
			local legs = {
				{-1, -1, -half_width, front, y0 + arm_v - rim_t, config.splay},
				{1, -1, half_width, front, y0 + arm_v - rim_t, config.splay},
			}

			for _, leg in ipairs(legs) do
				local sx, sz, kx, kz, leg_top, splay = leg[1], leg[2], leg[3], leg[4], leg[5], leg[6]
				local front_leg = sz < 0

				local function flange(y)
					return config.leg_foot + (config.leg - config.leg_foot) * math.min(1, y / y0)
				end

				local function map(s, y, w)
					local spread = splay * math.max(0, 1 - y / y0)
					local x = kx + sx * (spread + (front_leg and config.flare * math.max(0, y - y0) or 0))
					local f = flange(y)
					local cx, cz = x - sx * f, kz + sz * spread - sz * f
					local r = rc - w

					if s < -arc then
						return cx - sx * r, y, cz + sz * (-arc - s)
					elseif s > arc then
						return cx + sx * (s - arc), y, cz - sz * r
					end

					local theta = (s + arc) / rc
					return cx - sx * cos(theta) * r, y, cz - sz * sin(theta) * r
				end

				local leg_outline = {}

				for i = 0, 20 do
					local y = leg_top * i / 20
					leg_outline[#leg_outline + 1] = {arc + flange(y), y}
				end

				for i = 20, 0, -1 do
					local y = leg_top * i / 20
					leg_outline[#leg_outline + 1] = {-arc - flange(y), y}
				end

				mesh:Slab({leg_outline}, wall, map, config.tile, {grid = {0.005, 0.04}})
				local hull = {}

				for _, y in ipairs{0, leg_top} do
					for _, s in ipairs{-arc - flange(y), 0, arc + flange(y)} do
						hull[#hull + 1] = {map(s, y, 0)}
						hull[#hull + 1] = {map(s, y, wall)}
					end
				end

				collision:Points(hull)
			end

			local seat = {}
			steps = math.ceil(u_shell / 0.015)

			for i = -steps, steps do
				local x, _, z = shell(i / steps * u_shell, skirt, wall)
				seat[#seat + 1] = {x, z}
			end

			local seat_x = shell(u_shell, skirt, wall)
			seat[#seat + 1] = {seat_x, front + wall}
			table.insert(seat, 1, {-seat_x, front + wall})
			local sh, depth = config.seat_height, back - front

			local function drop(x, z)
				local t = math.clamp((z - front) / depth, 0, 1)
				return config.dish * (
						1 - (
							x / half_width
						) ^ 2
					) * sin(t * pi) + config.roll * (
						1 - math.min(1, t / 0.15)
					) ^ 2
			end

			mesh:Slab(
				{MeshBuilder.Subdivide(seat, 0.02)},
				wall,
				function(x, z, w)
					return x, sh - drop(x, z) - w, z
				end,
				config.tile,
				{grid = 0.025}
			)

			local apron = half_width - rc - config.leg + 0.004

			mesh:Slab(
				{
					{
						{-apron, 0},
						{apron, 0},
						{apron, skirt - config.roll},
						{-apron, skirt - config.roll},
					},
				},
				wall,
				function(x, v, w)
					return x, y0 + v, front + w
				end,
				config.tile
			)

			collision:Box(0, y0 + skirt / 2, (front + back) / 2, half_width * 2, skirt, depth)
			return {
				{
					mesh = mesh:Build{name = "props_plastic_chair", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				physics = collision:Build{
					Mass = config.mass,
					AutomaticMass = false,
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					Restitution = 0.1,
					SurfaceType = "plastic",
				},
			}
		end,
	}
)
props.AddPreset("furniture", "chair_plastic_blue", "plastic_chair", {seed = 1})
props.AddPreset(
	"furniture",
	"chair_plastic_red",
	"plastic_chair",
	{seed = 2, material = "plastic_red", age = 0.5}
)
props.AddPreset(
	"furniture",
	"chair_plastic_periwinkle",
	"plastic_chair",
	{seed = 3, material = "plastic_periwinkle", age = 0.25}
)
return furniture
