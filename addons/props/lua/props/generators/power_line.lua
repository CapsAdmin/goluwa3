local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local utility = {}
local sin, cos, pi, sqrt = math.sin, math.cos, math.pi, math.sqrt
local CABLE_TOLERANCE = 0.002
local CABLE_SEGMENT = 1
local POLE_SIDES = 12

local function pole_face(radius, angle)
	local step = pi * 2 / POLE_SIDES
	return radius * cos(step / 2) / cos(angle % step - step / 2)
end

local function cable_tube(mesh, points, cap, v_length)
	return mesh:Tube(
		MeshBuilder.SimplifyPath(points, CABLE_TOLERANCE, CABLE_SEGMENT),
		{sides = 3, u_repeat = 1, v_length = v_length or 0.5, cap = cap}
	)
end

local function add_cable(mesh, a, b, config, sag, wobble, radius, phase, pinned)
	local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
	local span = sqrt(dx * dx + dy * dy + dz * dz)
	local hx, hz = dx, dz
	local hl = sqrt(hx * hx + hz * hz)
	local sx, sz = 0, 0

	if hl > 0.001 then sx, sz = -hz / hl, hx / hl end

	local steps = math.max(6, math.floor(span / config.segment))
	local ring = {}

	for i = 0, steps do
		local t = i / steps
		local bow = 4 * t * (1 - t)
		ring[#ring + 1] = {
			a[1] + dx * t + sx * wobble * bow,
			a[2] + dy * t - sag * bow,
			a[3] + dz * t + sz * wobble * bow,
			radius,
			0,
			phase,
			1 - config.sway * sin(pi * t) * (
				pinned and
				math.min(1, (1 - t) * 4) or
				1
			),
		}
	end

	mesh:SetChain(
		a[1],
		a[2],
		a[3],
		(a[1] + b[1]) / 2,
		(a[2] + b[2]) / 2 - sag,
		(a[3] + b[3]) / 2,
		b[1],
		b[2],
		b[3]
	)
	cable_tube(mesh, ring)
	mesh:ClearChain()
	return ring
end

props.AddGenerator(
	"power_line",
	{
		category = "street",
		defaults = {
			age = 0,
			points = {{-6, 0, 0}, {6, 0, 0}},
			drops = {},
			height = 8.5,
			base_radius = 0.16,
			top_radius = 0.095,
			cables = 30,
			sag = 0.03,
			sway = 0.9,
			tied = 0.34,
			tie_spacing = 0.12,
			cut = {1, 4},
			segment = 0.4,
			face = 1,
			boxes = {0, 2},
			meters = {0, 9},
			bundle = {0, 0},
			lamp = 0,
			flyers = {0, 0},
			coils = {1, 3},
			drop_cables = {2, 5},
			material = "concrete_grey",
			arm_material = "metal_rusty",
			box_material = "plastic_white",
			meter_material = "plastic_meter",
			band_material = "metal_polished",
			lamp_material = "aluminium_white",
			lens_material = "lamp_lens",
			window_material = "glass_dark",
			cable_material = "cable_black",
		},
		build = function(config, rng)
			local pole, arms, boxes = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local cable_builders, cable_order = {}, {}

			-- one mesh per pole and per span, so each gets its own tight bounds in the ray traced scene
			local function cable_builder(key)
				if not cable_builders[key] then
					cable_builders[key] = MeshBuilder.New()
					cable_order[#cable_order + 1] = key
				end

				return cable_builders[key]
			end

			local meter_mesh, windows, bands = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local lamps, lens = MeshBuilder.New(), MeshBuilder.New()
			local meters_at = {}
			local flyers, flyer_order = {}, {}

			local function flyer(material)
				if not flyers[material] then
					flyers[material] = MeshBuilder.New()
					flyer_order[#flyer_order + 1] = material
				end

				return flyers[material]
			end

			local collision = Collision.New()
			local h = config.height
			local lines = {}
			local line_rng = rng:Fork("lines")

			for k = 1, config.cables do
				lines[k] = {
					angle = line_rng:Range(0, pi * 2),
					spread = line_rng:Range(-1.3, 1.3),
					tail = line_rng:Range(0.25, 0.9),
					height = line_rng:Range(h - 2.4, h - 0.5),
					slack = line_rng:Range(0.4, 3.2),
					radius = line_rng:Range(0.004, 0.011),
					wobble = line_rng:Range(-0.35, 0.35),
					phase = line_rng:Next(),
				}
			end

			local function surface_radius(height)
				return config.base_radius + (config.top_radius - config.base_radius) * height / h
			end

			local function anchor(p, line, other)
				local angle = math.atan2(other[3] - p[3], other[1] - p[1]) + line.spread
				local rr = pole_face(surface_radius(line.height), angle) + line.radius * 0.4
				return {p[1] + cos(angle) * rr, p[2] + line.height, p[3] + sin(angle) * rr}
			end

			for index, p in ipairs(config.points) do
				local cables = cable_builder("pole" .. index)
				local x, y, z = p[1], p[2], p[3]
				local first = pole:Lathe(
					{
						{0, 0},
						{config.base_radius, 0},
						{config.top_radius, h - 0.03},
						{config.top_radius - 0.02, h},
						{0, h},
					},
					POLE_SIDES,
					0.6
				)
				pole:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {x, y, z})
				collision:Tube({x, y, z}, {x, y + h, z}, config.base_radius)
				local before, after = config.points[math.max(index - 1, 1)], config.points[math.min(index + 1, #config.points)]
				local dx, dz = after[1] - before[1], after[3] - before[3]
				local length = sqrt(dx * dx + dz * dz)
				local px, pz = dx / length, dz / length
				local fx, fz = config.face * pz, -config.face * px
				local lamp_rng = rng:Fork("lamp" .. index)

				if lamp_rng:Next() < config.lamp then
					local base = h - lamp_rng:Range(2.2, 2.8)
					local reach = lamp_rng:Range(1.2, 1.7)
					local r0 = config.base_radius + (config.top_radius - config.base_radius) * base / h + 0.03

					local function out(d, up)
						return {x + fx * d, y + up, z + fz * d}
					end

					local path = MeshBuilder.RoundCorners(
						{
							out(r0, base),
							out(r0 - 0.012, h - 0.9),
							out(r0 + reach * 0.3, h - 0.26),
							out(r0 + reach, h - 0.16),
						},
						0.5,
						8
					)

					for _, point in ipairs(path) do
						point[4], point[5], point[6], point[7] = 0.028, 0, 0, 1
					end

					lamps:Tube(path, {sides = 10, u_repeat = 1, v_length = 0.5, cap = true})

					for _, clamp_y in ipairs{base + 0.1, base + 0.7, h - 1.0} do
						local ring = {}

						for i = 0, 14 do
							local angle = i / 14 * pi * 2
							local rr = config.base_radius + (
									config.top_radius - config.base_radius
								) * clamp_y / h + 0.01
							ring[#ring + 1] = {x + cos(angle) * rr, y + clamp_y, z + sin(angle) * rr, 0.012, 0, 0, 1}
						end

						arms:Tube(ring, {sides = 4, u_repeat = 1, v_length = 0.3})
						arms:Tube(
							{
								{
									x + fx * (
										r0 - 0.03
									),
									y + clamp_y,
									z + fz * (
										r0 - 0.03
									),
									0.02,
									0,
									0,
									1,
								},
								{
									x + fx * (
										r0 + 0.02
									),
									y + clamp_y,
									z + fz * (
										r0 + 0.02
									),
									0.02,
									0,
									0,
									1,
								},
							},
							{sides = 6, u_repeat = 1, v_length = 0.3}
						)
					end

					local tip = out(r0 + reach, h - 0.16)
					local tilt = math.rad(lamp_rng:Range(8, 16))
					local ax = {fx * cos(tilt), -sin(tilt), fz * cos(tilt)}
					local ay = {fx * sin(tilt), cos(tilt), fz * sin(tilt)}
					local az = {-fz, 0, fx}
					local first = lamps.vertex_count
					lamps:Box(0.2, 0.02, 0, 0.52, 0.11, 0.24, 0.04, 0.3)
					lamps:Box(0.24, 0.085, 0, 0.36, 0.04, 0.16, 0.02, 0.3)
					lamps:Transform(first, ax, ay, az, tip)
					first = lens.vertex_count
					lens:Box(0.24, -0.04, 0, 0.36, 0.02, 0.17, 0.008, 0.3)
					lens:Transform(first, ax, ay, az, tip)
					collision:Tube(out(r0, base), out(r0, h - 0.9), 0.03)
					collision:Tube(out(r0, h - 0.9), tip, 0.03)
					collision:Tube(tip, {tip[1] + fx * 0.45, tip[2] - 0.05, tip[3] + fz * 0.45}, 0.06)
				end

				local function radius_at(at)
					return config.base_radius + (config.top_radius - config.base_radius) * (at - y) / h
				end

				local tail_rng = rng:Fork("tails" .. index)
				local tail_low = h

				for _, other in ipairs{config.points[index - 1], config.points[index + 1]} do
					for _, line in ipairs(lines) do
						local start = anchor(p, line, other)
						local angle = math.atan2(start[3] - z, start[1] - x)
						local twist = tail_rng:Range(-0.6, 0.6)
						local length = line.tail * tail_rng:Range(0.7, 1.3)
						local path = {}

						for k = 0, 8 do
							local t = k / 8
							local height = line.height - length * t
							local a = angle + twist * t * t
							local rr = pole_face(surface_radius(height), a) + line.radius * 0.4
							path[#path + 1] = {x + cos(a) * rr, y + height, z + sin(a) * rr, line.radius, 0, 0, 1}
						end

						path[#path][4] = line.radius * 0.6
						cable_tube(cables, path, true)
						tail_low = math.min(tail_low, line.height - length)
					end
				end

				for band_y = tail_low + 0.15, h - 0.4, tail_rng:Range(0.35, 0.55) do
					local ring = {}
					local rr = radius_at(y + band_y) + 0.002

					for i = 0, POLE_SIDES do
						local angle = i / POLE_SIDES * pi * 2
						ring[#ring + 1] = {x + cos(angle) * rr, y + band_y, z + sin(angle) * rr, 0.004, 0, 0, 1}
					end

					bands:Tube(ring, {sides = 4, u_repeat = 1, v_length = 0.3})
				end

				local gear = rng:Fork("gear" .. index)
				local hx, hz = -fx, -fz
				meters_at[index] = {}
				local items = {}

				for _ = 1, gear:Int(config.boxes[1], config.boxes[2]) do
					items[#items + 1] = "cabinet"
				end

				for _ = 1, gear:Int(config.meters[1], config.meters[2]) do
					local pick = gear:Next()
					items[#items + 1] = pick < 0.5 and "single" or pick < 0.75 and "quad" or "splice"
				end

				local SIZES = {
					single = {0.2, 0.42, 0.12},
					quad = {0.3, 0.46, 0.13},
					splice = {0.22, 0.3, 0.08},
					cabinet = {0.4, 0.52, 0.26},
				}
				local sectors = {
					{0, y + gear:Range(1.7, 2.1)},
					{-1.35, y + gear:Range(1.9, 2.5)},
					{1.35, y + gear:Range(1.9, 2.5)},
				}
				local cabinet_y = y + gear:Range(4.1, 4.6)
				local band_heights = {}

				for _, kind in ipairs(items) do
					local size = SIZES[kind]
					local w, bh, d = size[1] * gear:Range(0.9, 1.1), size[2] * gear:Range(0.9, 1.1), size[3]
					local angle, by

					if kind == "cabinet" then
						angle, by = gear:Range(-0.5, 0.5), cabinet_y
						cabinet_y = cabinet_y + bh + 0.15
					else
						local sector = sectors[gear:Int(1, #sectors)]

						if sector[2] + bh > y + 3.95 then sector = sectors[1] end

						angle, by = sector[1] + gear:Range(-0.2, 0.2), sector[2]
						sector[2] = sector[2] + bh + gear:Range(0.02, 0.12)
					end

					if by + bh < y + h - 2.6 then
						local ox, oz = cos(angle) * hx - sin(angle) * hz, sin(angle) * hx + cos(angle) * hz
						local tx, tz = oz, -ox
						local out = radius_at(by) + (kind == "cabinet" and 0.12 or 0.06)
						local origin = {x + ox * out, by, z + oz * out}
						local ax, ay, az = {tx, 0, tz}, {0, 1, 0}, {ox, 0, oz}
						local lean = gear:Range(-0.04, 0.04)

						local function place(builder, first)
							builder:Transform(first, ax, {tx * lean, 1, tz * lean}, az, origin)
						end

						local function point(lx, ly, lz)
							return {
								origin[1] + tx * (
									lx + ly * lean
								) + ox * lz,
								origin[2] + ly,
								origin[3] + tz * (
									lx + ly * lean
								) + oz * lz,
							}
						end

						local body = kind == "cabinet" and boxes or meter_mesh
						local first = body.vertex_count
						body:Box(0, bh / 2, d / 2, w, bh, d, 0.008, 0.3)
						place(body, first)
						first = windows.vertex_count

						if kind == "single" then
							windows:Box(0, bh * 0.8, d + 0.001, w * 0.45, bh * 0.14, 0.004, 0.002, 0.3)
							windows:Box(0, bh * 0.3, d + 0.001, w * 0.9, 0.004, 0.003, 0, 0.3)
						elseif kind == "quad" then
							for _, wx in ipairs{-w * 0.22, w * 0.22} do
								for _, wy in ipairs{bh * 0.82, bh * 0.55} do
									windows:Box(wx, wy, d + 0.001, w * 0.3, bh * 0.1, 0.004, 0.002, 0.3)
								end
							end

							windows:Box(0, bh * 0.3, d + 0.001, w * 0.92, 0.004, 0.003, 0, 0.3)
						elseif kind == "cabinet" then
							for k = 0, 3 do
								windows:Box(w * 0.25, bh * (0.55 + k * 0.08), d + 0.001, w * 0.3, 0.012, 0.003, 0, 0.3)
							end

							windows:Box(-w * 0.38, bh * 0.5, d + 0.004, 0.02, 0.05, 0.008, 0.002, 0.3)
						end

						place(windows, first)

						if kind ~= "cabinet" and gear:Next() < 0.35 then
							local open = gear:Range(1.6, 2.3)
							local hinge = point(-w / 2, 0, d)
							local lx, lz = cos(open), sin(open)
							local dx, dz = tx * lx + ox * lz, tz * lx + oz * lz
							first = meter_mesh.vertex_count
							meter_mesh:Box(w / 2 - 0.006, bh * 0.15, 0, w + 0.012, bh * 0.3, 0.008, 0.002, 0.3)
							meter_mesh:Transform(first, {dx, 0, dz}, {0, 1, 0}, {-dz, 0, dx}, hinge)
						end

						local pole_r = radius_at(by)

						if kind == "cabinet" then
							for _, side in ipairs{-1, 1} do
								local inner = point(side * pole_r * 0.4, -0.008, pole_r * 0.3 - out)
								local outer = point(side * w * 0.4, -0.008, d)
								arms:Tube(
									{
										{inner[1], inner[2], inner[3], 0.015, 0, 0, 1},
										{outer[1], outer[2], outer[3], 0.015, 0, 0, 1},
									},
									{sides = 4, u_repeat = 1, v_length = 0.3, cap = true}
								)
							end
						end

						if kind ~= "cabinet" then
							local inner = point(0, bh * 0.5, pole_r * 0.5 - out)
							local outer = point(0, bh * 0.5, 0.01)
							arms:Tube(
								{
									{inner[1], inner[2], inner[3], 0.012, 0, 0, 1},
									{outer[1], outer[2], outer[3], 0.012, 0, 0, 1},
								},
								{sides = 4, u_repeat = 1, v_length = 0.3, cap = true}
							)
						end

						collision:Points{
							point(-w / 2, 0, 0),
							point(w / 2, 0, 0),
							point(-w / 2, bh, 0),
							point(w / 2, bh, d),
							point(-w / 2, 0, d),
							point(w / 2, bh, 0),
						}
						band_heights[#band_heights + 1] = by + bh * gear:Range(0.3, 0.7)
						meters_at[index][#meters_at[index] + 1] = point(0, 0.01, d / 2)
						meters_at[index][#meters_at[index]].top = point(0, bh, d * 0.3)
					end
				end

				for band_y = y + 1.1, y + h - 2.2, gear:Range(0.8, 1.1) do
					band_heights[#band_heights + 1] = band_y + gear:Range(-0.08, 0.08)
				end

				table.sort(band_heights)
				local last_band = -math.huge

				for _, band_y in ipairs(band_heights) do
					if band_y - last_band < 0.25 then goto next_band end

					last_band = band_y
					local ring = {}
					local rr = radius_at(band_y) + 0.002

					for i = 0, POLE_SIDES do
						local angle = i / POLE_SIDES * pi * 2
						ring[#ring + 1] = {x + cos(angle) * rr, band_y, z + sin(angle) * rr, 0.004, 0, 0, 1}
					end

					bands:Tube(ring, {sides = 4, u_repeat = 1, v_length = 0.3})

					::next_band::
				end

				local top_y = y + h - 2.1
				local face_angle = math.atan2(hz, hx)

				for _ = 1, gear:Int(config.bundle[1], config.bundle[2]) do
					local a0 = gear:Range(0, pi * 2)
					local drift, drift_phase = gear:Range(-0.6, 0.6), gear:Range(0, pi * 2)
					local lift = gear:Range(0.002, 0.018)
					local thickness = gear:Range(0.006, 0.012)
					local ending = gear:Next()
					local target = meters_at[index][1] and ending < 0.55 and gear:Choose(meters_at[index])
					local bottom = target and
						(
							gear:Next() < 0.5 and
							target.top[2] + 0.05 or
							target[2] - 0.05
						)
						or
						ending < 0.8 and
						y + 0.02 or
						y + gear:Range(1.2, 3)
					local loop_from, loop_to, loop_out, loop_drop

					if gear:Next() < 0.3 then
						loop_from = gear:Range(bottom + 0.2, top_y - 0.8)
						loop_to = loop_from + gear:Range(0.3, 0.9)
						loop_out, loop_drop = gear:Range(0.08, 0.3), gear:Range(0.05, 0.3)
					end

					local path = {}
					local count = math.max(4, math.floor((top_y - bottom) / 0.12))

					for i = 0, count do
						local py = top_y - (top_y - bottom) * i / count
						local angle = a0 + drift * sin((py - y) * 0.6 + drift_phase)
						local rr = pole_face(radius_at(py), angle) + thickness * 0.4 + lift * math.abs(sin((py - y) * 5.5 + drift_phase))
						local sag = 0

						if loop_from and py >= loop_from and py <= loop_to then
							local u = (py - loop_from) / (loop_to - loop_from)
							rr = rr + loop_out * sin(pi * u)
							sag = loop_drop * sin(pi * u)
						end

						path[#path + 1] = {x + cos(angle) * rr, py - sag, z + sin(angle) * rr, thickness, 0, 0, 1}
					end

					table.insert(
						path,
						1,
						{x + cos(a0) * 0.22, top_y + 0.15, z + sin(a0) * 0.22, thickness, 0, 0, 1}
					)

					if target then
						local goal = bottom > target[2] and target.top or target
						path[#path + 1] = {goal[1], goal[2], goal[3], thickness, 0, 0, 1}
					end

					local smooth = MeshBuilder.RoundCorners(path, 0.05, 2)

					for _, p in ipairs(smooth) do
						p[4], p[5], p[6], p[7] = thickness, 0, 0, 1
					end

					cable_tube(cables, smooth)
				end

				for _ = 1, config.bundle[2] > 0 and gear:Int(4, 10) or 0 do
					local around = {}
					local start = gear:Range(0, pi * 2)
					local thickness = gear:Range(0.004, 0.008)
					local level = y + h - gear:Range(1.5, 2.4)

					for k = 0, gear:Int(5, 10) do
						local angle = start + k * gear:Range(0.4, 1.6)
						local rr = gear:Range(0.1, 0.45)
						local py = level + gear:Range(-0.35, 0.35)

						if k == 0 then rr = pole_face(radius_at(py), angle) + thickness * 0.4 end

						local point = {x + cos(angle) * rr, py, z + sin(angle) * rr}
						local a, b = around[#around - 1], around[#around]

						if a then
							local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
							local vx, vy, vz = point[1] - b[1], point[2] - b[2], point[3] - b[3]

							if
								ux * vx + uy * vy + uz * vz < -0.7 * sqrt((ux * ux + uy * uy + uz * uz) * (vx * vx + vy * vy + vz * vz))
							then
								point = nil
							end
						end

						around[#around + 1] = point
					end

					local smooth = MeshBuilder.RoundCorners(around, 0.2, 6)

					for _, p in ipairs(smooth) do
						p[4], p[5], p[6], p[7] = thickness, 0, 0, 1
					end

					cable_tube(cables, smooth)
				end

				for _ = 1, gear:Int(config.flyers[1], config.flyers[2]) do
					local strip = gear:Next() < 0.3
					local fw, fh = strip and 0.22 or gear:Range(0.15, 0.21), strip and 0.07 or gear:Range(0.2, 0.3)
					local fy = y + gear:Range(0.8, 1.6)
					local angle = face_angle + gear:Range(-1.6, 1.6)
					local material = strip and
						"flyer_yellow" or
						gear:Choose{"flyer_white", "flyer_orange", "flyer_red", "flyer_yellow"}
					local builder = flyer(material)
					local tilt = gear:Range(-0.06, 0.06)
					local torn = gear:Next() < 0.3 and gear:Range(0.4, 0.8) or 1
					local offset = gear:Range(0.0015, 0.004)

					builder:Patch(6, 4, function(s, t)
						local a = angle + (s - 0.5) * fw / radius_at(fy)
						local rr = pole_face(radius_at(fy), a) + offset * t
						local ty = fy + (0.5 - t) * fh * torn + (s - 0.5) * fw * tilt
						return x + cos(a) * rr, ty, z + sin(a) * rr, 1 - s, t * torn
					end)
				end

				local coil_rng = rng:Fork("coils" .. index)

				for _ = 1, coil_rng:Int(config.coils[1], config.coils[2]) do
					local coil_y = y + coil_rng:Range(3.8, h - 2.6)
					local turns = coil_rng:Range(1.5, 4)
					local steps = math.floor(turns * 18)
					local coil = {}
					local thickness = coil_rng:Range(0.005, 0.009)

					if coil_rng:Next() < 0.5 then
						local rr = radius_at(coil_y) + coil_rng:Range(0.03, 0.18)
						local tilt = coil_rng:Range(-0.25, 0.25)
						local phase = coil_rng:Range(0, pi * 2)
						local shift = rr - radius_at(coil_y) + 0.02

						for i = 0, steps do
							local angle = phase + i / steps * pi * 2 * turns
							local wobble = rr + coil_rng:Range(-0.04, 0.04)
							local cx, cz = cos(angle) * wobble, sin(angle) * wobble
							coil[#coil + 1] = {
								x + cx + fx * shift,
								coil_y + (
									cx * px + cz * pz
								) * tilt + i / steps * 0.12 + coil_rng:Range(-0.02, 0.02),
								z + cz + fz * shift,
								thickness,
								0,
								0,
								1,
							}
						end
					else
						local side = coil_rng:Sign()
						local rr = coil_rng:Range(0.15, 0.35)
						local front = pole_face(radius_at(coil_y), math.atan2(fz, fx))
						local cx, cz = x + fx * front + px * side * 0.1, z + fz * front + pz * side * 0.1
						local droop = coil_rng:Range(0.1, 0.5)

						for i = 0, steps do
							local angle = i / steps * pi * 2 * turns
							local rk = rr * (0.9 + 0.2 * i / steps) + coil_rng:Range(-0.01, 0.01)
							local lift = math.max(0, sin(angle))
							coil[#coil + 1] = {
								cx + px * cos(angle) * rk + fx * i / steps * 0.04,
								coil_y - rk + sin(angle) * rk * (
									1 - droop * (
										1 - lift
									)
								) - droop * rk * 0.5,
								cz + pz * cos(angle) * rk + fz * i / steps * 0.04,
								thickness,
								0,
								0,
								1,
							}
						end
					end

					cable_tube(cables, coil)
				end
			end

			local span_rng = rng:Fork("spans")
			local mean_height = 0

			for _, line in ipairs(lines) do
				mean_height = mean_height + line.height / #lines
			end

			for index = 1, #config.points - 1 do
				local cables = cable_builder("span" .. index)
				local a, b = config.points[index], config.points[index + 1]
				local span = sqrt((b[1] - a[1]) ^ 2 + (b[3] - a[3]) ^ 2)
				local samples = {}

				if span_rng:Next() < config.tied then
					local ca = {a[1], a[2] + mean_height, a[3]}
					local cb = {b[1], b[2] + mean_height, b[3]}
					local bundle_sag = span * config.sag * 1.3
					local ties = {}

					for t = config.tie_spacing, 1 - config.tie_spacing * 0.5, config.tie_spacing do
						ties[#ties + 1] = t + span_rng:Range(-0.03, 0.03)
					end

					local steps = math.max(8, math.floor(span / config.segment))

					local function center(t)
						local bow = 4 * t * (1 - t)
						return ca[1] + (cb[1] - ca[1]) * t,
						ca[2] + (cb[2] - ca[2]) * t - bundle_sag * bow,
						ca[3] + (cb[3] - ca[3]) * t
					end

					local function spread(t)
						local d = math.min(t, 1 - t) * 4

						for _, tie in ipairs(ties) do
							d = math.min(d, math.abs(t - tie) / 0.05)
						end

						d = math.min(d, 1)
						return 0.12 + 0.88 * d * d * (3 - 2 * d)
					end

					local samples_t = {}

					for i = 0, steps do
						samples_t[#samples_t + 1] = i / steps
					end

					for _, tie in ipairs(ties) do
						for k = -8, 8 do
							samples_t[#samples_t + 1] = tie + k * 0.008
						end
					end

					for k = 1, 16 do
						samples_t[#samples_t + 1] = k * 0.01
						samples_t[#samples_t + 1] = 1 - k * 0.01
					end

					table.sort(samples_t)
					local unique_t = {}

					for _, t in ipairs(samples_t) do
						if t >= 0 and t <= 1 and (not unique_t[1] or t - unique_t[#unique_t] > 0.002) then
							unique_t[#unique_t + 1] = t
						end
					end

					for k, line in ipairs(lines) do
						local pa, pb = anchor(a, line, b), anchor(b, line, a)
						local oa = {pa[1] - ca[1], pa[2] - ca[2], pa[3] - ca[3]}
						local ob = {pb[1] - cb[1], pb[2] - cb[2], pb[3] - cb[3]}
						local scale = 0.25
						local ring = {}

						for _, t in ipairs(unique_t) do
							local x, y, z = center(t)
							local f = spread(t)
							local e = math.min(math.min(t, 1 - t) / 0.12, 1)
							local near = 1 + (scale - 1) * e * e * (3 - 2 * e)
							local k2 = f * near
							ring[#ring + 1] = {
								x + (
									oa[1] + (
										ob[1] - oa[1]
									) * t
								) * k2,
								y + (
									oa[2] + (
										ob[2] - oa[2]
									) * t
								) * k2,
								z + (
									oa[3] + (
										ob[3] - oa[3]
									) * t
								) * k2,
								line.radius,
								0,
								line.phase,
								1 - config.sway * sin(pi * t),
							}
						end

						cables:SetChain(
							ca[1],
							ca[2],
							ca[3],
							(ca[1] + cb[1]) / 2,
							(ca[2] + cb[2]) / 2 - bundle_sag,
							(ca[3] + cb[3]) / 2,
							cb[1],
							cb[2],
							cb[3]
						)
						cable_tube(cables, ring)
						cables:ClearChain()
						samples[k] = ring
					end

					for _, tie in ipairs(ties) do
						local x, y, z = center(tie)
						local dx, dz = cb[1] - ca[1], cb[3] - ca[3]
						local l = sqrt(dx * dx + dz * dz)
						local ux, uz = dx / l, dz / l
						local band = {}

						for i = 0, 10 do
							local angle = i / 10 * pi * 2
							band[#band + 1] = {
								x - uz * cos(angle) * 0.035,
								y + sin(angle) * 0.035,
								z + ux * cos(angle) * 0.035,
								0.004,
								0,
								0,
								1 - config.sway * sin(pi * tie),
							}
						end

						cable_tube(cables, band, false, 0.2)
					end
				else
					for k, line in ipairs(lines) do
						samples[k] = add_cable(
							cables,
							anchor(a, line, b),
							anchor(b, line, a),
							config,
							span * config.sag * line.slack,
							line.wobble,
							line.radius,
							line.phase
						)
					end
				end

				for _ = 1, span_rng:Int(config.cut[1], config.cut[2]) do
					local ring = samples[span_rng:Int(1, #samples)]
					local start = ring[span_rng:Int(2, #ring - 1)]
					local length = span_rng:Range(0.8, 4)
					local steps = math.max(6, math.floor(length / 0.2))
					local drift_x, drift_z = span_rng:Range(-0.6, 0.6), span_rng:Range(-0.6, 0.6)
					local curl = span_rng:Range(-0.3, 0.3)
					local hang = {}

					for i = 0, steps do
						local t = i / steps
						hang[#hang + 1] = {
							start[1] + drift_x * t * t + curl * sin(t * pi * 2) * t,
							start[2] - length * t,
							start[3] + drift_z * t * t,
							start[4],
							0,
							start[6],
							1 - t,
						}
					end

					cables:SetChain(
						start[1],
						start[2],
						start[3],
						start[1],
						start[2] - length / 2,
						start[3],
						start[1] + drift_x,
						start[2] - length,
						start[3] + drift_z
					)
					cable_tube(cables, hang, true)
					cables:ClearChain()
				end
			end

			local drop_rng = rng:Fork("drops")

			for _, drop in ipairs(config.drops) do
				local p = config.points[drop[1]]
				local cables = cable_builder("pole" .. drop[1])
				local meters = meters_at[drop[1]]

				for _ = 1, drop_rng:Int(config.drop_cables[1], config.drop_cables[2]) do
					local from = meters[1] and
						drop_rng:Choose(meters) or
						{
							p[1] + drop_rng:Range(-0.15, 0.15),
							p[2] + h - drop_rng:Range(1.4, 2.4),
							p[3] + drop_rng:Range(-0.15, 0.15),
						}
					local wrap = drop[5]
					local to

					if wrap then
						local angle = math.atan2(from[3] - wrap[2], from[1] - wrap[1]) + drop_rng:Range(-0.5, 0.5)
						local rr = wrap[3] + 0.008
						to = {
							wrap[1] + cos(angle) * rr,
							drop[3] + drop_rng:Range(-0.1, 0.1),
							wrap[2] + sin(angle) * rr,
						}
						local turns = drop_rng:Range(1.2, 2.6)
						local spin = drop_rng:Sign()
						local lashing = {}
						local steps = math.floor(turns * 24)

						for k = 0, steps do
							local a = angle + spin * k / steps * pi * 2 * turns
							lashing[#lashing + 1] = {
								wrap[1] + cos(a) * rr,
								to[2] - k / steps * drop_rng:Range(0.03, 0.05) * turns,
								wrap[2] + sin(a) * rr,
								0.006,
								0,
								0,
								1,
							}
						end

						local last = lashing[#lashing]
						local a = angle + spin * pi * 2 * turns + spin * 0.3
						lashing[#lashing + 1] = {
							wrap[1] + cos(a) * (
								rr + 0.04
							),
							last[2] - 0.08,
							wrap[2] + sin(a) * (
								rr + 0.04
							),
							0.006,
							0,
							0,
							1,
						}
						cable_tube(cables, lashing, true)
					else
						to = {
							drop[2] + drop_rng:Range(-0.3, 0.3),
							drop[3] + drop_rng:Range(-0.2, 0.2),
							drop[4],
						}
					end

					local span = sqrt((to[1] - from[1]) ^ 2 + (to[3] - from[3]) ^ 2)
					add_cable(
						cables,
						from,
						to,
						config,
						span * config.sag * drop_rng:Range(1, 3),
						drop_rng:Range(-0.2, 0.2),
						0.006,
						drop_rng:Next(),
						wrap and 1
					)
				end
			end

			local parts = {}

			for _, entry in ipairs{
				{pole, "props_power_pole", config.material, true},
				{arms, "props_power_arms", config.arm_material, true},
				{boxes, "props_power_boxes", config.box_material, true},
				{meter_mesh, "props_power_meters", config.meter_material, true},
				{windows, "props_power_meter_windows", config.window_material, true},
				{bands, "props_power_bands", config.band_material, true},
				{lamps, "props_power_lamps", config.lamp_material, true},
				{lens, "props_power_lens", config.lens_material, true},
			} do
				if not entry[1]:IsEmpty() then
					parts[#parts + 1] = {
						mesh = entry[1]:Build{name = entry[2], static = entry[4]},
						material = props.GetMaterial(entry[3], config.age),
					}
				end
			end

			for _, key in ipairs(cable_order) do
				if not cable_builders[key]:IsEmpty() then
					parts[#parts + 1] = {
						mesh = cable_builders[key]:Build{name = "props_power_cables", static = false},
						material = props.GetMaterial(config.cable_material, config.age),
					}
				end
			end

			for _, material in ipairs(flyer_order) do
				parts[#parts + 1] = {
					mesh = flyers[material]:Build{name = "props_power_flyers", static = true},
					material = props.GetMaterial(material, config.age),
				}
			end

			parts.physics = collision:Build{
				MotionType = "static",
				CollisionMargin = furniture.MARGIN,
				Friction = 0.6,
				SurfaceType = "concrete",
			}
			return parts
		end,
	}
)
props.AddPreset("street", "power_line", "power_line", {seed = 1})
props.AddPreset(
	"street",
	"power_pole_meters",
	"power_line",
	{
		seed = 4,
		points = {{0, 0, 0}, {12, 0, 0}},
		meters = {5, 8},
		boxes = {1, 2},
		bundle = {24, 40},
		lamp = 1,
		flyers = {2, 5},
		coils = {1, 3},
		drops = {{1, 3, 4, 4}, {1, -2, 3.5, 5}},
		drop_cables = {4, 7},
		age = 0.6,
	}
)
return utility
