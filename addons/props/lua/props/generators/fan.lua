local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Collision = import("goluwa/physics/collision_builder.lua")
local props = import("lua/props/props.lua")
local furniture = import("lua/props/furniture.lua")
local sin, cos, sqrt, pi = math.sin, math.cos, math.sqrt, math.pi
props.AddGenerator(
	"fan",
	{
		category = "appliance",
		articulation = {tilt = {-15, 15}},
		defaults = {
			age = 0,
			mount = "stand",
			radius = 0.33,
			rim = 0.004,
			front_guard = true,
			front_depth = 0.06,
			back_depth = 0.09,
			back_hole = 0.3,
			badge = 0.055,
			blades = 3,
			blade_length = 0.3,
			blade_width = 0.095,
			blade_root = 0.022,
			blade_sweep = 0.03,
			blade_pitch = 28,
			blade_thickness = 0.003,
			blade_z = 0.02,
			hub = 0.045,
			motor = {0.085, 0.05, 0.2},
			head_y = 1.15,
			tilt = 0,
			pole = 0.018,
			base = 0.38,
			mass = 9,
			guard_material = "fan_guard_weave_black",
			back_guard_material = "fan_guard_back_black",
			frame_material = "metal_painted_black",
			blade_material = "metal_painted_black",
			hub_material = "metal_painted_black",
			badge_material = "plastic_brown",
			foot_material = "rubber_black",
			tile = 0.25,
		},
		build = function(config)
			local builders, order = {}, {}

			local function part(material)
				if not builders[material] then
					builders[material] = MeshBuilder.New()
					order[#order + 1] = material
				end

				return builders[material]
			end

			local collision = Collision.New()
			local radius, tile = config.radius, config.tile
			local frame = part(config.frame_material)
			local motor_r, motor_from, motor_to = config.motor[1], config.motor[2], config.motor[3]

			local function facing(builder, first, sign, z)
				builder:Transform(first, {1, 0, 0}, {0, 0, sign}, {0, -sign, 0}, {0, 0, z})
			end

			local rim = {}

			for i = 0, 64 do
				local angle = i / 64 * pi * 2
				rim[#rim + 1] = {cos(angle) * radius, sin(angle) * radius, 0, config.rim}
			end

			frame:Tube(rim, {sides = 6, v_length = tile})

			local function guard(builder, inner, depth)
				builder:Patch(64, 12, function(s, t)
					local angle = s * pi * 2
					local r = inner + (radius - inner) * t
					local x, y = cos(angle) * r, sin(angle) * r
					return x,
					y,
					depth * cos(pi / 2 * (r / radius) ^ 2),
					0.5 + x / (2 * radius),
					0.5 - y / (2 * radius)
				end)
			end

			if config.front_guard then
				guard(part(config.guard_material), config.badge * 0.85, -config.front_depth)
				local badge = part(config.badge_material)
				local first = badge.vertex_count
				local b = config.badge
				badge:Lathe({{b, 0}, {b, 0.006}, {b - 0.004, 0.01}, {0.0005, 0.01}}, 32, tile)
				facing(badge, first, -1, -config.front_depth + 0.004)
			end

			guard(part(config.back_guard_material), config.back_hole * radius, config.back_depth)
			local hub = part(config.hub_material)
			local first = hub.vertex_count
			local h = config.hub
			hub:Lathe(
				{
					{0.0005, -0.012},
					{h, -0.012},
					{h, 0.012},
					{h * 0.85, 0.028},
					{h * 0.5, 0.038},
					{0.0005, 0.04},
				},
				24,
				tile
			)
			facing(hub, first, -1, config.blade_z)
			first = frame.vertex_count
			frame:Lathe(
				{
					{0.0005, motor_from},
					{motor_r * 0.45, motor_from},
					{motor_r * 0.75, motor_from + 0.02},
					{motor_r, motor_from + 0.045},
					{motor_r, motor_to - 0.02},
					{motor_r * 0.92, motor_to - 0.003},
					{motor_r * 0.6, motor_to},
					{0.0005, motor_to},
				},
				32,
				tile
			)
			facing(frame, first, 1, 0)
			first = frame.vertex_count
			local inner, z0 = config.back_hole * radius, config.back_depth * cos(pi / 2 * config.back_hole ^ 2)
			frame:Lathe(
				{
					{motor_r * 0.5, z0 - 0.003},
					{inner + 0.004, z0 - 0.003},
					{inner + 0.004, z0 + 0.003},
					{motor_r * 0.5, z0 + 0.003},
				},
				32,
				tile
			)
			facing(frame, first, 1, 0)
			frame:Tube(
				{{0, 0, config.blade_z, 0.008}, {0, 0, motor_from + 0.005, 0.008}},
				{sides = 10, v_length = tile}
			)
			local blade = part(config.blade_material)
			local root, tip = h * 0.7, config.blade_length

			local function half(r)
				local t = (r - root) / (tip - root)
				local w = config.blade_root / 2 + (
						config.blade_width - config.blade_root
					) / 2 * sin(math.min(1, t / 0.7) * pi / 2)

				if t > 0.75 then w = w * sqrt(math.max(0, 1 - ((t - 0.75) / 0.25) ^ 2)) end

				return w
			end

			local function center(r)
				return config.blade_sweep * ((r - root) / (tip - root)) ^ 2
			end

			local outline = {}

			for i = 0, 24 do
				local r = root + (tip - root) * i / 24
				outline[#outline + 1] = {r, center(r) + half(r)}
			end

			for i = 23, 0, -1 do
				local r = root + (tip - root) * i / 24
				outline[#outline + 1] = {r, center(r) - half(r)}
			end

			outline = MeshBuilder.Subdivide(outline, 0.015)

			for k = 0, config.blades - 1 do
				local a0 = k / config.blades * pi * 2

				blade:Slab(
					{outline},
					config.blade_thickness,
					function(r, c, w)
						local pitch = math.rad(config.blade_pitch) * (0.6 + 0.4 * root / r)
						local angle = a0 + c * cos(pitch) / r
						return cos(angle) * r, sin(angle) * r, config.blade_z + c * sin(pitch) + w
					end,
					tile,
					{grid = 0.02}
				)
			end

			local tilt = math.rad(config.tilt)
			local ay, az = {0, cos(tilt), sin(tilt)}, {0, -sin(tilt), cos(tilt)}
			local pivot = config.mount == "stand" and motor_to - 0.04 or 0
			local head = {0, config.head_y - pivot * az[2], -pivot * az[3]}

			for _, material in ipairs(order) do
				builders[material]:Transform(0, {1, 0, 0}, ay, az, head)
			end

			local function place(x, y, z)
				return {x, y * ay[2] + z * az[2] + head[2], y * ay[3] + z * az[3] + head[3]}
			end

			local hull = {place(0, 0, -config.front_depth), place(0, 0, motor_to)}

			for i = 0, 15 do
				local angle = i / 16 * pi * 2
				hull[#hull + 1] = place(cos(angle) * radius, sin(angle) * radius, 0)
			end

			collision:Points(hull)

			if config.mount == "stand" then
				local reach = config.base
				local arm = {
					{0, -0.035},
					{reach - 0.03, -0.028},
					{reach, -0.02},
					{reach, 0.02},
					{reach - 0.03, 0.028},
					{0, 0.035},
				}
				local foot = part(config.foot_material)

				for k = 0, 3 do
					local angle = pi / 4 + k * pi / 2
					local c, s = cos(angle), sin(angle)
					first = frame.vertex_count
					frame:Extrude(arm, 0.035, 0.006, tile)
					frame:Transform(first, {c, 0, -s}, {0, 1, 0}, {s, 0, c}, {0, 0.012, 0})
					first = foot.vertex_count
					foot:Box(reach - 0.03, 0.006, 0, 0.05, 0.012, 0.045, 0.003, tile)
					foot:Transform(first, {c, 0, -s}, {0, 1, 0}, {s, 0, c}, {0, 0, 0})
					local points = {}

					for _, p in ipairs(arm) do
						for _, y in ipairs{0, 0.047} do
							points[#points + 1] = {p[1] * c + p[2] * s, y, -p[1] * s + p[2] * c}
						end
					end

					collision:Points(points)
				end

				frame:Lathe(
					{{0.085, 0.012}, {0.08, 0.04}, {0.05, 0.065}, {0.03, 0.07}, {0.0005, 0.07}},
					32,
					tile
				)
				local neck = config.head_y - motor_r - 0.03
				local joint = 0.07 + (neck - 0.07) * 0.55
				local pole = config.pole
				frame:Tube({{0, 0.06, 0, pole}, {0, joint, 0, pole}}, {sides = 16, v_length = tile})
				frame:Lathe(
					{
						{pole * 0.9, joint - 0.012},
						{pole * 1.25, joint - 0.012},
						{pole * 1.25, joint + 0.01},
						{pole * 0.65, joint + 0.014},
					},
					16,
					tile
				)
				frame:Tube(
					{{0, joint, 0, pole * 0.7}, {0, neck, 0, pole * 0.7}},
					{sides = 12, v_length = tile}
				)
				frame:Box(0, neck + 0.015, 0, 0.045, 0.04, 0.06, 0.006, tile)
				collision:Tube({0, 0.06, 0}, {0, neck + 0.03, 0}, pole)
			elseif config.mount == "floor" then
				local x, hy, tube = radius + 0.03, config.head_y, 0.011
				local corners = {
					{-x, hy, 0},
					{-x, tube, 0.06},
					{-x, tube, 0.2},
					{x, tube, 0.2},
					{x, tube, 0.06},
					{x, hy, 0},
				}
				local path = MeshBuilder.RoundCorners(corners, 0.04, 6)

				for _, p in ipairs(path) do
					p[4] = tube
				end

				frame:Tube(path, {sides = 10, v_length = tile})

				for i = 1, #corners - 1 do
					collision:Tube(corners[i], corners[i + 1], tube)
				end

				local foot = part(config.foot_material)

				for _, side in ipairs{-1, 1} do
					frame:Tube(
						{{side * x, tube, 0.06, tube}, {side * x, tube, -0.13, tube}},
						{sides = 10, v_length = tile}
					)
					foot:Box(side * x, tube, -0.14, 0.03, tube * 2, 0.03, 0.006, tile)
					collision:Tube({side * x, tube, 0.06}, {side * x, tube, -0.15}, tube)
					frame:Tube(
						{{side * (radius - 0.002), hy, 0, 0.006}, {side * x, hy, 0, 0.006}},
						{sides = 8, v_length = tile}
					)
					first = frame.vertex_count
					frame:Lathe(
						{{0.012, 0}, {0.022, 0.004}, {0.022, 0.02}, {0.016, 0.026}, {0.0005, 0.027}},
						16,
						tile
					)
					frame:Transform(first, {0, 1, 0}, {side, 0, 0}, {0, 0, -side}, {side * (x + tube - 0.002), hy, 0})
				end
			elseif config.mount == "wall" then
				local center = (motor_from + motor_to) / 2
				local low = place(0, -motor_r, center)
				local plate_z = motor_to + 0.08
				local arm_y = low[2] - 0.07
				frame:Box(low[1], low[2] - 0.015, low[3], 0.04, 0.04, 0.04, 0.006, tile)
				local path = MeshBuilder.RoundCorners({{0, low[2] - 0.02, low[3]}, {0, arm_y, low[3]}, {0, arm_y, plate_z}}, 0.03, 6)

				for _, p in ipairs(path) do
					p[4] = 0.012
				end

				frame:Tube(path, {sides = 10, v_length = tile})
				frame:Box(0, arm_y, plate_z + 0.01, 0.08, 0.14, 0.02, 0.005, tile)
				collision:Box(0, arm_y, plate_z + 0.01, 0.08, 0.14, 0.02)
				collision:Tube({0, low[2], low[3]}, {0, arm_y, low[3]}, 0.012)
				collision:Tube({0, arm_y, low[3]}, {0, arm_y, plate_z}, 0.012)
				local cord = part(config.badge_material)

				for _, dx in ipairs{0.02, 0.045} do
					local top = place(dx, -motor_r * 0.9, center + 0.02)
					cord:Tube(
						{{top[1], top[2], top[3], 0.0012}, {top[1], 0.035, top[3], 0.0012}},
						{sides = 5, v_length = tile}
					)
					first = cord.vertex_count
					cord:Lathe({{0.009, 0}, {0.009, 0.025}, {0.005, 0.035}, {0.0005, 0.036}}, 12, tile)
					cord:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {top[1], 0, top[3]})
					collision:Box(top[1], 0.018, top[3], 0.018, 0.036, 0.018)
				end
			end

			local parts = {}

			for _, material in ipairs(order) do
				parts[#parts + 1] = {
					mesh = builders[material]:Build{name = "props_fan", static = true},
					material = props.GetMaterial(material, config.age),
				}
			end

			parts.physics = collision:Build{
				Mass = config.mass,
				AutomaticMass = false,
				CollisionMargin = furniture.MARGIN,
				Friction = 0.6,
				Restitution = 0.1,
				SurfaceType = "metal",
				MotionType = config.mount == "wall" and "static" or nil,
			}
			return parts
		end,
	}
)
props.AddPreset("appliance", "fan_stand_industrial", "fan", {seed = 1})
props.AddPreset(
	"appliance",
	"fan_stand_industrial_open",
	"fan",
	{seed = 2, front_guard = false, tilt = 8}
)
local FLOOR = {
	mount = "floor",
	radius = 0.225,
	front_depth = 0.04,
	back_depth = 0.06,
	back_hole = 0.36,
	badge = 0.05,
	blade_length = 0.2,
	blade_width = 0.13,
	blade_root = 0.04,
	blade_sweep = 0.05,
	blade_pitch = 24,
	blade_z = 0.01,
	hub = 0.04,
	motor = {0.07, 0.04, 0.15},
	head_y = 0.3,
	tilt = 6,
	mass = 4,
	guard_material = "fan_guard_rings_black",
	back_guard_material = "fan_guard_back_rings_black",
	blade_material = "plastic_silver",
	hub_material = "plastic_silver",
	badge_material = "plastic_black",
}
props.AddPreset("appliance", "fan_floor", "fan", table.merge({seed = 3}, FLOOR))
props.AddPreset(
	"appliance",
	"fan_floor_open",
	"fan",
	table.merge({seed = 4, front_guard = false}, FLOOR)
)
local WALL = {
	mount = "wall",
	radius = 0.25,
	front_depth = 0.05,
	back_depth = 0.07,
	badge = 0.05,
	blades = 5,
	blade_length = 0.22,
	blade_width = 0.11,
	blade_root = 0.03,
	blade_sweep = 0.05,
	blade_pitch = 22,
	hub = 0.042,
	motor = {0.075, 0.04, 0.16},
	head_y = 0.42,
	tilt = -12,
	mass = 3.5,
	guard_material = "fan_guard_net_black",
	blade_material = "plastic_orange",
	hub_material = "plastic_black",
	badge_material = "plastic_black",
}
props.AddPreset("appliance", "fan_wall_orange", "fan", table.merge({seed = 5}, WALL))
props.AddPreset(
	"appliance",
	"fan_wall_orange_open",
	"fan",
	table.merge({seed = 6, front_guard = false}, WALL)
)
return {}
