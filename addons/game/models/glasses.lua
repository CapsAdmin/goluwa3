local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Color = import("goluwa/structs/color.lua")
local sin, cos, abs, min, max, sqrt, pi = math.sin, math.cos, math.abs, math.min, math.max, math.sqrt, math.pi
-- half rim glasses: a bar over the top of each lens that ends below the hinge, and only the edge of the lens under that. They face
-- -z with y up, and the origin is in the middle of the bridge, so that they are moved and turned around that. Where they are on a
-- head is in lua/body/heads.lua. The options are in millimeters of a real pair, which our characters are 0.75 of
local SCALE = 0.00075
local OPTIONS = {
	{key = "lens_width", type = "number", default = 53, min = 35, max = 65},
	{key = "lens_height", type = "number", default = 26, min = 15, max = 55},
	-- 2 is an ellipse, and more is closer to a rectangle
	{key = "top_corners", type = "number", default = 4.2, min = 2, max = 12},
	{key = "bottom_corners", type = "number", default = 2.2, min = 2, max = 12},
	-- how much higher the outer end of a lens is than its middle
	{key = "slant", type = "number", default = 0.5, min = -4, max = 6},
	-- between the lenses
	{key = "gap", type = "number", default = 20, min = 10, max = 30},
	-- how far back the hinges are from the bridge
	{key = "wrap", type = "number", default = 14, min = 0, max = 25},
	{key = "bar_height", type = "number", default = 4.4, min = 0.8, max = 8},
	{key = "bar_depth", type = "number", default = 2.6, min = 1, max = 6},
	-- how far down the bar goes: 1 is the top of a lens and -1 all around it
	{key = "bar_end", type = "number", default = -0.15, min = -1, max = 0.3},
	{key = "bridge_height", type = "number", default = 3.4, min = -10, max = 12},
	{key = "arm_height", type = "number", default = 2.6, min = 1, max = 8},
	-- to the top of the ear, how far that is from the middle and how much higher than the hinge
	{key = "arm_length", type = "number", default = 114, min = 80, max = 140},
	{key = "arm_spread", type = "number", default = 88, min = 60, max = 100},
	{key = "arm_rise", type = "number", default = 2, min = -10, max = 15},
	{key = "nose_pads", type = "boolean", default = true},
}

local function normalize(x, y, z)
	local length = sqrt(x * x + y * y + z * z)
	return x / length, y / length, z / length
end

local function signed_power(value, power)
	return (value < 0 and -1 or 1) * abs(value) ^ power
end

local SIDES = 16
-- 1 is a round profile and less is flatter with a rounder edge
local PROFILE = 0.45

-- a bar along points of {x, y, z, height, depth}. facing(tx, ty, tz) is where its depth goes
local function sweep(mesh, points, facing, closed)
	local count, rings = #points, {}

	for i, point in ipairs(points) do
		local a = points[closed and (i - 2) % count + 1 or max(i - 1, 1)]
		local b = points[closed and i % count + 1 or min(i + 1, count)]
		local tx, ty, tz = normalize(b[1] - a[1], b[2] - a[2], b[3] - a[3])
		local ux, uy, uz = facing(tx, ty, tz)
		local along = ux * tx + uy * ty + uz * tz
		ux, uy, uz = normalize(ux - tx * along, uy - ty * along, uz - tz * along)
		local vx, vy, vz = ty * uz - tz * uy, tz * ux - tx * uz, tx * uy - ty * ux
		local ring = {normal = {i == 1 and -tx or tx, i == 1 and -ty or ty, i == 1 and -tz or tz}}
		local height, depth = point[4] / 2, point[5] / 2

		for side = 0, SIDES do
			local c, s = cos(side / SIDES * 2 * pi), sin(side / SIDES * 2 * pi)
			local d, h = signed_power(c, PROFILE) * depth, signed_power(s, PROFILE) * height
			local nd, nh = signed_power(c, 2 - PROFILE) / depth, signed_power(s, 2 - PROFILE) / height
			local nx, ny, nz = normalize(ux * nd + vx * nh, uy * nd + vy * nh, uz * nd + vz * nh)
			ring[side] = mesh:Vertex(
				point[1] + ux * d + vx * h,
				point[2] + uy * d + vy * h,
				point[3] + uz * d + vz * h,
				nx,
				ny,
				nz,
				side / SIDES,
				i / count
			)
		end

		rings[i] = ring
	end

	for i = 1, closed and count or count - 1 do
		local a, b = rings[i], rings[i % count + 1]

		for side = 0, SIDES - 1 do
			mesh:Quad(a[side], a[side + 1], b[side + 1], b[side])
		end
	end

	if closed then return end

	for _, i in ipairs{1, count} do
		local point, ring = points[i], rings[i]
		local nx, ny, nz = ring.normal[1], ring.normal[2], ring.normal[3]
		local middle = mesh:Vertex(point[1], point[2], point[3], nx, ny, nz, 0.5, 0.5)
		local edge = {}

		for side = 0, SIDES do
			local x, y, z = mesh:GetPosition(ring[side])
			edge[side] = mesh:Vertex(x, y, z, nx, ny, nz, 0, 0)
		end

		for side = 0, SIDES - 1 do
			if i == 1 then
				mesh:Triangle(middle, edge[side + 1], edge[side])
			else
				mesh:Triangle(middle, edge[side], edge[side + 1])
			end
		end
	end
end

local function face_front()
	return 0, 0, -1
end

-- level and across, for what goes to the side or back
local function face_across(tx, ty, tz)
	return tz, 0, -tx
end

-- as many places with the same way between them, of a line that is closed. A place is {x, y, up}
local function space_evenly(points, count)
	local lengths, total = {}, 0

	for i, point in ipairs(points) do
		local after = points[i % #points + 1]
		lengths[i] = sqrt((after[1] - point[1]) ^ 2 + (after[2] - point[2]) ^ 2)
		total = total + lengths[i]
	end

	local out, i, passed = {}, 1, 0

	for step = 0, count - 1 do
		local wanted = step / count * total

		while passed + lengths[i] < wanted do
			passed = passed + lengths[i]
			i = i + 1
		end

		local a, b = points[i], points[i % #points + 1]
		local t = lengths[i] > 0 and (wanted - passed) / lengths[i] or 0
		out[#out + 1] = {a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t}
	end

	return out
end

local TILT = 0.06

local function build(o)
	local frame, edge, lens = MeshBuilder.New(), MeshBuilder.New(), MeshBuilder.New()
	local half_width, half_height = o.lens_width / 2, o.lens_height / 2
	local center = o.gap / 2 + half_width
	local wrap = o.wrap / (o.gap / 2 + o.lens_width) ^ 2

	-- how far back the front is
	local function get_front(x, y)
		return x * x * wrap - y * TILT
	end

	-- from the bottom towards the temple and around, on the side that x is more than 0 on
	local outline = {}

	for i = 0, 719 do
		local angle = i / 720 * 2 * pi - pi / 2
		local c, s = cos(angle), sin(angle)
		local power = 2 / max(s < 0 and o.bottom_corners or o.top_corners, 2)
		local out, up = signed_power(c, power), signed_power(s, power)
		outline[#outline + 1] = {center + out * half_width, up * half_height + out * o.slant, up}
	end

	outline = space_evenly(outline, 220)
	-- where the arm starts, a little above the middle
	local hinge = outline[1]

	for _, point in ipairs(outline) do
		if point[1] > center and abs(point[3] - 0.3) < abs(hinge[3] - 0.3) then
			hinge = point
		end
	end

	-- the inner edge at the height of the bridge
	local inner = outline[1]

	for _, point in ipairs(outline) do
		if
			point[1] < center and
			abs(point[2] - o.bridge_height) < abs(inner[2] - o.bridge_height)
		then
			inner = point
		end
	end

	for _, side in ipairs{1, -1} do
		local bar, whole = {}, true

		for _, point in ipairs(outline) do
			if point[3] >= o.bar_end then
				-- thinner from the top down to where it ends
				local t = min(max((point[3] - o.bar_end) / (0.9 - o.bar_end), 0), 1)
				local low = min(1.9, o.bar_height)
				bar[#bar + 1] = {
					point[1] * side,
					point[2],
					get_front(point[1], point[2]),
					low + (
						o.bar_height - low
					) * t * t * (
						3 - 2 * t
					),
					o.bar_depth,
				}
			else
				whole = false
			end
		end

		sweep(frame, bar, face_front, whole)
		local rim = {}

		for i, point in ipairs(outline) do
			rim[i] = {
				point[1] * side,
				point[2],
				get_front(point[1], point[2]),
				0.7,
				min(1.5, o.bar_depth * 0.8),
			}
		end

		sweep(edge, rim, face_front, true)
		-- the lens is a little rounder than the front
		local RINGS = 5
		local rings = {}

		for ring = 0, RINGS do
			rings[ring] = {}

			for i, point in ipairs(outline) do
				local t = ring / RINGS
				local x, y = center + (point[1] - center) * t, point[2] * t
				local dx, dy = x * 2 * wrap + (x - center) * 0.005, y * 0.005 - TILT
				local nx, ny, nz = normalize(dx * side, dy, -1)
				rings[ring][i] = lens:Vertex(x * side, y, get_front(x, y) - 1.2 * (1 - t * t), nx, ny, nz, t, i / #outline)
			end
		end

		for ring = 1, RINGS do
			local a, b = rings[ring - 1], rings[ring]

			for i = 1, #outline do
				local j = i % #outline + 1

				if side == 1 then
					lens:Quad(a[i], a[j], b[j], b[i])
				else
					lens:Quad(a[i], b[i], b[j], a[j])
				end
			end
		end

		-- out from the bar, around the corner, back to the ear and down behind it
		local x, y, z = hinge[1], hinge[2], get_front(hinge[1], hinge[2])
		local height = o.arm_height
		local arm = {
			{x - 0.8, y, z - 0.2, height, o.bar_depth},
			{x + 0.6, y, z, height, 2.2},
			{x + 1.5, y, z + 0.6, height, 1.8},
			{x + 1.9, y, z + 1.6, height, 1.5},
		}
		local from = x + 1.9
		-- a head is wide soon behind the hinges: the narrower the front is, the sooner the arms go out
		local temple = min(max((o.arm_spread - 16 - from) / max(o.arm_spread - from, 1), 0.31), 0.7)
		local curve = math.log(temple) / math.log(0.42)

		for i = 1, 20 do
			local t = i / 20
			local thick = max(t - 0.75, 0) / 0.25
			arm[#arm + 1] = {
				from + (
					o.arm_spread - from
				) * t ^ curve,
				y + o.arm_rise * sin(t * pi / 2),
				z + 1.6 + o.arm_length * t,
				height + thick * 0.9,
				1.5 + thick * 0.7,
			}
		end

		local ear = arm[#arm]

		for i = 1, 12 do
			local angle = i / 12 * 1.25
			arm[#arm + 1] = {
				ear[1] - i / 12 * 1.5,
				ear[2] - (
					1 - cos(angle)
				) * 24,
				ear[3] + sin(angle) * 24,
				ear[4] + i / 12 * 0.6,
				ear[5],
			}
		end

		for _, point in ipairs(arm) do
			point[1] = point[1] * side
		end

		sweep(frame, arm, face_across)

		-- a small screw head on the corner
		sweep(edge, {
			{(
				x - 0.2
			) * side, y, z - 1.2, 1.5, 1.5},
			{(
				x - 0.2
			) * side, y, z - 1.7, 1.5, 1.5},
		}, function()
			return 1, 0, 0
		end)

		if o.nose_pads then
			local px, pz = o.gap / 2 + 1, 2.6
			local pad = {}

			for i = 0, 8 do
				local t = i / 4 - 1
				local size = max(sqrt(1 - t * t), 0.25)
				pad[#pad + 1] = {(px + 0.8 - t * 0.8) * side, -4.5 + t * 3.6, pz + 0.3, 3.4 * size, 1.2}
			end

			sweep(edge, pad, function()
				return side, 0, -0.8
			end)

			sweep(
				edge,
				{
					{inner[1] * side, 0.5, get_front(inner[1], 0), 0.8, 0.8},
					{(
						px - 0.4
					) * side, 0, pz * 0.6, 0.8, 0.8},
					{(
						px + 0.6
					) * side, -2.5, pz - 0.2, 0.8, 0.8},
				},
				face_across
			)
		end
	end

	local bridge = {}

	for i = 0, 16 do
		local t = i / 8 - 1
		local x, bow = t * (inner[1] + 0.3), 1 - t * t
		bridge[#bridge + 1] = {
			x,
			inner[2] + 0.6 * bow,
			get_front(x, inner[2]) - bow ^ 0.7,
			2,
			1.8,
		}
	end

	sweep(frame, bridge, face_front)
	return frame, edge, lens
end

local materials

local function get_materials()
	materials = materials or
		{
			frame = Material.FromConfig{
				Color = Color(0.006, 0.006, 0.008, 1),
				Roughness = 0.35,
				Paintable = true,
			},
			edge = Material.FromConfig{Color = Color(0.12, 0.13, 0.15, 1), Roughness = 0.25},
			lens = Material.FromConfig{
				Color = Color(1, 1, 1, 1),
				Roughness = 0.02,
				Refraction = 1,
				IndexOfRefraction = 1.5,
				RefractionThickness = 0.001,
				DoubleSided = true,
			},
		}
	return materials
end

return {
	name = "glasses",
	kind = "procedural_model",
	options = OPTIONS,
	create_primitives = function(options)
		local o = {}

		for _, option in ipairs(OPTIONS) do
			local value = options[option.key]

			if value == nil then value = option.default end

			o[option.key] = value
		end

		local frame, edge, lens = build(o)
		local out, materials = {}, get_materials()

		for i, part in ipairs{{frame, "frame"}, {edge, "edge"}, {lens, "lens"}} do
			local mesh = part[1]

			for vertex = 0, mesh:GetVertexCount() - 1 do
				local x, y, z = mesh:GetPosition(vertex)
				mesh:SetPosition(vertex, x * SCALE, y * SCALE, z * SCALE)
			end

			out[i] = {
				mesh = mesh:Build{name = "glasses_" .. part[2], static = true},
				material = materials[part[2]],
			}
		end

		return out
	end,
}
