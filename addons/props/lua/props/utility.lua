local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local Collision = import("lua/procedural/collision.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local utility = {}
local sin, cos, pi, sqrt = math.sin, math.cos, math.pi, math.sqrt

local function add_cable(mesh, a, b, config, sag, wobble, radius, phase)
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
			1 - config.sway * sin(pi * t),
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
	mesh:Tube(ring, {sides = 4, u_repeat = 1, v_length = 0.5})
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
			boxes = {1, 3},
			material = "concrete_grey",
			arm_material = "metal_rusty",
			box_material = "plastic_white",
			cable_material = "cable_black",
		},
		build = function(config, rng)
			local pole, arms, boxes, cables = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
			local collision = Collision.New()
			local h = config.height
			local lines = {}
			local line_rng = rng:Fork("lines")

			for k = 1, config.cables do
				lines[k] = {
					angle = line_rng:Range(0, pi * 2),
					reach = line_rng:Range(0.12, 0.32),
					height = line_rng:Range(h - 2.4, h - 0.5),
					slack = line_rng:Range(0.4, 3.2),
					radius = line_rng:Range(0.004, 0.011),
					wobble = line_rng:Range(-0.35, 0.35),
					phase = line_rng:Next(),
				}
			end

			local function anchor(p, line)
				return {
					p[1] + cos(line.angle) * line.reach,
					p[2] + line.height,
					p[3] + sin(line.angle) * line.reach,
				}
			end

			for index, p in ipairs(config.points) do
				local x, y, z = p[1], p[2], p[3]
				local first = pole:Lathe(
					{
						{0, 0},
						{config.base_radius, 0},
						{config.top_radius, h - 0.03},
						{config.top_radius - 0.02, h},
						{0, h},
					},
					12,
					0.6
				)
				pole:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {x, y, z})
				collision:Tube({x, y, z}, {x, y + h, z}, config.base_radius)
				local before, after = config.points[math.max(index - 1, 1)], config.points[math.min(index + 1, #config.points)]
				local dx, dz = after[1] - before[1], after[3] - before[3]
				local length = sqrt(dx * dx + dz * dz)
				local px, pz = dx / length, dz / length
				local fx, fz = config.face * pz, -config.face * px

				for _, arm_y in ipairs{h - 0.35, h - 0.9} do
					arms:Tube(
						{
							{x - px * 0.58, y + arm_y, z - pz * 0.58, 0.042, 0, 0, 1},
							{x + px * 0.58, y + arm_y, z + pz * 0.58, 0.042, 0, 0, 1},
						},
						{sides = 4, u_repeat = 1, v_length = 0.5, cap = true}
					)

					for _, side in ipairs{-0.45, -0.15, 0.15, 0.45} do
						local first_insulator = boxes:Lathe(
							{{0, 0}, {0.035, 0.01}, {0.02, 0.05}, {0.035, 0.07}, {0.015, 0.1}, {0, 0.1}},
							8,
							0.3
						)
						boxes:Transform(
							first_insulator,
							{1, 0, 0},
							{0, 1, 0},
							{0, 0, 1},
							{x + px * side, y + arm_y + 0.03, z + pz * side}
						)
					end
				end

				local box_rng = rng:Fork("boxes" .. index)

				for b = 1, box_rng:Int(config.boxes[1], config.boxes[2]) do
					local by = y + 3.4 + (b - 1) * 0.65 + box_rng:Range(-0.1, 0.1)
					local side = box_rng:Range(-0.6, 0.6)
					local ox, oz = cos(side) * fx - sin(side) * fz, sin(side) * fx + cos(side) * fz
					local r = config.base_radius + (
							config.top_radius - config.base_radius
						) * (
							by - y
						) / h + 0.09
					local bx, bz = x + ox * r, z + oz * r
					boxes:Box(bx, by, bz, 0.26, 0.44, 0.26, 0.012, 0.3)
					add_cable(
						cables,
						{bx, by + 0.22, bz},
						{x + ox * 0.15, y + h - 2.2, z + oz * 0.15},
						config,
						0.05,
						0.02,
						0.006,
						box_rng:Next()
					)

					for _, sy in ipairs{-0.15, 0.15} do
						local ring = {}

						for i = 0, 12 do
							local angle = i / 12 * pi * 2
							ring[#ring + 1] = {
								x + cos(angle) * (
									r - 0.05
								),
								by + sy,
								z + sin(angle) * (
									r - 0.05
								),
								0.006,
								0,
								0,
								1,
							}
						end

						arms:Tube(ring, {sides = 4, u_repeat = 1, v_length = 0.3})
					end
				end

				local coil_y = y + 5.2
				local coil = {}

				for i = 0, 40 do
					local angle = i / 40 * pi * 2 * 2.6
					local r = 0.28 + i / 40 * 0.04
					coil[#coil + 1] = {
						x + fx * 0.25 + px * cos(angle) * r,
						coil_y + sin(angle) * r,
						z + fz * 0.25 + pz * cos(angle) * r,
						0.007,
						0,
						0,
						1,
					}
				end

				cables:Tube(coil, {sides = 4, u_repeat = 1, v_length = 0.5})
			end

			local span_rng = rng:Fork("spans")
			local mean_height = 0

			for _, line in ipairs(lines) do
				mean_height = mean_height + line.height / #lines
			end

			for index = 1, #config.points - 1 do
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

						return 0.12 + 0.88 * math.min(d, 1) ^ 0.7
					end

					for k, line in ipairs(lines) do
						local pa, pb = anchor(a, line), anchor(b, line)
						local oa = {pa[1] - ca[1], pa[2] - ca[2], pa[3] - ca[3]}
						local ob = {pb[1] - cb[1], pb[2] - cb[2], pb[3] - cb[3]}
						local scale = 0.25
						local ring = {}

						for i = 0, steps do
							local t = i / steps
							local x, y, z = center(t)
							local f = spread(t)
							local near = math.min(t, 1 - t) < 0.12 and 1 or scale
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
						cables:Tube(ring, {sides = 4, u_repeat = 1, v_length = 0.5})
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

						cables:Tube(band, {sides = 4, u_repeat = 1, v_length = 0.2})
					end
				else
					for k, line in ipairs(lines) do
						samples[k] = add_cable(
							cables,
							anchor(a, line),
							anchor(b, line),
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
					cables:Tube(hang, {sides = 4, u_repeat = 1, v_length = 0.5, cap = true})
					cables:ClearChain()
				end
			end

			local drop_rng = rng:Fork("drops")

			for _, drop in ipairs(config.drops) do
				local p = config.points[drop[1]]

				for _ = 1, drop_rng:Int(2, 5) do
					local from = {
						p[1] + drop_rng:Range(-0.15, 0.15),
						p[2] + h - drop_rng:Range(1.4, 2.4),
						p[3] + drop_rng:Range(-0.15, 0.15),
					}
					local to = {
						drop[2] + drop_rng:Range(-0.3, 0.3),
						drop[3] + drop_rng:Range(-0.2, 0.2),
						drop[4],
					}
					local span = sqrt((to[1] - from[1]) ^ 2 + (to[3] - from[3]) ^ 2)
					add_cable(
						cables,
						from,
						to,
						config,
						span * config.sag * drop_rng:Range(1, 3),
						drop_rng:Range(-0.2, 0.2),
						0.006,
						drop_rng:Next()
					)
				end
			end

			return {
				{
					mesh = pole:Build{name = "props_power_pole", static = true},
					material = props.GetMaterial(config.material, config.age),
				},
				{
					mesh = arms:Build{name = "props_power_arms", static = true},
					material = props.GetMaterial(config.arm_material, config.age),
				},
				{
					mesh = boxes:Build{name = "props_power_boxes", static = true},
					material = props.GetMaterial(config.box_material, config.age),
				},
				{
					mesh = cables:Build{name = "props_power_cables"},
					material = props.GetMaterial(config.cable_material, config.age),
				},
				physics = collision:Build{
					MotionType = "static",
					CollisionMargin = furniture.MARGIN,
					Friction = 0.6,
					SurfaceType = "concrete",
				},
			}
		end,
	}
)
props.AddPreset("street", "power_line", "power_line", {seed = 1})
return utility
