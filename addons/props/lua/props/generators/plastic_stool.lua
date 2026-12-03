local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local sin, cos, pi = math.sin, math.cos, math.pi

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
