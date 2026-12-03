local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local sin, cos, sqrt, pi = math.sin, math.cos, math.sqrt, math.pi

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
