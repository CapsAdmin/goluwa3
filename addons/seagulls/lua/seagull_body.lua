local ffi = require("ffi")
local Entity = import("goluwa/entities/entity.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local Material = import("goluwa/render3d/material/material.lua")
local Texture = import("goluwa/render/texture.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local body = {}
local sqrt, sin, cos, pi, floor = math.sqrt, math.sin, math.cos, math.pi, math.floor
local ATLAS = 512
-- where each part's uvs land in the plumage atlas, in pixels
local REGIONS = {
	body = {0, 0, 256, 256},
	head = {256, 0, 128, 128},
	neck = {384, 0, 128, 128},
	bill_upper = {256, 128, 64, 64},
	bill_lower = {320, 128, 64, 64},
	leg = {384, 128, 64, 64},
	foot = {448, 128, 64, 64},
	wing_inner = {0, 256, 256, 128},
	wing_outer = {256, 256, 256, 128},
}
-- plumage by age: a chick's down, first year brown, second and third year mixed, adult grey and white
body.Stages = {-1, 0, 0.35, 0.7, 1}
-- younger than this (in years, about six weeks) a bird is a downy chick that cannot fly
body.ChickAge = 0.12
body.HipHeight = 0.15
body.Shoulder = {0.045, 0.045, -0.06}
body.Hip = {0.03, -0.045, 0.02}
body.NeckBase = {0, 0.035, -0.1}
body.Tibia = 0.075
body.Tarsus = 0.07
body.InnerSpan = 0.27
body.BillTip = 0.095
-- where the bill sits on the head, and the eyes along the head's length (0 at the nape, 1 at the bill)
body.BillBase = -0.045
body.HeadBack = 0.03
body.HeadFront = -0.056
body.EyeZ = -0.014

do -- meshes
	local function loft(builder, axis, sections, sides, region, wing, mirror)
		local first = builder:GetVertexCount()
		local first_index = builder:GetIndexCount()
		local s0, s1 = sections[1][1], sections[#sections][1]
		local rx0, ry0, rw, rh = region[1] + 1, region[2] + 1, region[3] - 2, region[4] - 2
		local rings = #sections
		local flip = mirror and -1 or 1
		local positions = {}

		for i, section in ipairs(sections) do
			local s, rx, ry, cx, cy = section[1], section[2], section[3], section[4], section[5]
			local along = (s - s0) / (s1 - s0)

			for j = 0, sides do
				local angle = j / sides * 2 * pi
				local a, b = cx + rx * cos(angle), cy + ry * sin(angle)

				-- a wing's section: thick and blunt at the leading edge, thin at the trailing edge, arched
				if wing then
					local c = cos(angle)
					b = cy + ry * sin(angle) * (
							1 + 0.9 * math.max(-c, 0)
						) * (
							1 - 0.5 * math.max(c, 0)
						) + ry * 0.9 * (
							1 - c * c
						)
				end

				local x, y, z

				if axis == "z" then
					x, y, z = a, b, s
				elseif axis == "y" then
					x, y, z = a, s, b
				else
					x, y, z = s, b, a
				end

				x = x * flip
				local u, v

				if wing then
					u, v = along, (1 + cos(angle)) / 2
				else
					u, v = j / sides, along
				end

				builder:Vertex(x, y, z, 0, 1, 0, (rx0 + u * rw) / ATLAS, (ry0 + v * rh) / ATLAS)
				positions[#positions + 1] = {x, y, z}
			end
		end

		-- the winding that faces away from the axis, found on a ring in the middle
		local middle = floor(rings / 2) - 1
		local a = positions[middle * (sides + 1) + 1]
		local b = positions[middle * (sides + 1) + 2]
		local c = positions[(middle + 1) * (sides + 1) + 1]
		local nx = (b[2] - a[2]) * (c[3] - a[3]) - (b[3] - a[3]) * (c[2] - a[2])
		local ny = (b[3] - a[3]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[3] - a[3])
		local nz = (b[1] - a[1]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[1] - a[1])
		local section = sections[middle + 1]
		local ox, oy, oz

		if axis == "z" then
			ox, oy, oz = a[1] - section[4] * flip, a[2] - section[5], 0
		elseif axis == "y" then
			ox, oy, oz = a[1] - section[4] * flip, 0, a[3] - section[5]
		else
			ox, oy, oz = 0, a[2] - section[5], a[3] - section[4]
		end

		local outward = nx * ox + ny * oy + nz * oz > 0

		for i = 0, rings - 2 do
			for j = 0, sides - 1 do
				local p = first + i * (sides + 1) + j
				local q = p + sides + 1

				if outward then
					builder:Triangle(p, p + 1, q)
					builder:Triangle(p + 1, q + 1, q)
				else
					builder:Triangle(p, q, p + 1)
					builder:Triangle(p + 1, q, q + 1)
				end
			end
		end

		builder:BuildNormals(first, first_index)
		builder:WeldNormals(first)
	end

	local function build(axis, sections, sides, region, wing, mirror)
		local builder = MeshBuilder.New()
		loft(builder, axis, sections, sides, region, wing, mirror)
		return builder:Build{static = true}
	end

	local SHAPES = {
		body = {
			"z",
			{
				{-0.14, 0, 0, 0, 0.004},
				{-0.137, 0.022, 0.026, 0, 0.004},
				{-0.128, 0.042, 0.05, 0, 0.003},
				{-0.11, 0.06, 0.068, 0, 0.001},
				{-0.08, 0.074, 0.079, 0, -0.002},
				{-0.04, 0.081, 0.082, 0, -0.002},
				{0, 0.08, 0.077, 0, 0.001},
				{0.04, 0.073, 0.066, 0, 0.006},
				{0.08, 0.062, 0.052, 0, 0.012},
				{0.115, 0.052, 0.038, 0, 0.018},
				{0.15, 0.046, 0.024, 0, 0.023},
				{0.185, 0.043, 0.013, 0, 0.026},
				{0.22, 0.042, 0.008, 0, 0.028},
				{0.248, 0.041, 0.006, 0, 0.029},
				{0.256, 0.034, 0.005, 0, 0.029},
				{0.259, 0, 0, 0, 0.029},
			},
			28,
		},
		head = {
			"z",
			{
				{0.03, 0, 0, 0, 0.003},
				{0.026, 0.013, 0.015, 0, 0.004},
				{0.016, 0.023, 0.026, 0, 0.005},
				{0.002, 0.027, 0.03, 0, 0.005},
				{-0.014, 0.026, 0.028, 0, 0.003},
				{-0.03, 0.021, 0.022, 0, -0.001},
				{-0.042, 0.015, 0.015, 0, -0.005},
				{-0.051, 0.01, 0.009, 0, -0.007},
				{-0.055, 0.005, 0.004, 0, -0.008},
				{-0.056, 0, 0, 0, -0.008},
			},
			20,
		},
		neck = {
			"y",
			{
				{-0.3, 0.034, 0.034, 0, 0},
				{0, 0.034, 0.035, 0, 0},
				{0.5, 0.03, 0.031, 0, 0},
				{0.95, 0.026, 0.028, 0, 0},
				{1.06, 0.02, 0.022, 0, 0},
				{1.1, 0, 0, 0, 0},
			},
			16,
		},
		bill_upper = {
			"z",
			{
				{0.005, 0.0095, 0.007, 0, 0.002},
				{0, 0.009, 0.0065, 0, 0.0015},
				{-0.02, 0.0065, 0.0055, 0, 0},
				{-0.04, 0.0052, 0.0048, 0, -0.0005},
				{-0.05, 0.0045, 0.0045, 0, -0.002},
				{-0.056, 0.0032, 0.0035, 0, -0.0045},
				{-0.059, 0.0015, 0.002, 0, -0.007},
				{-0.0595, 0, 0, 0, -0.0075},
			},
			10,
		},
		bill_lower = {
			"z",
			{
				{0.005, 0.008, 0.005, 0, 0},
				{-0.02, 0.0065, 0.0045, 0, -0.001},
				{-0.035, 0.005, 0.0055, 0, -0.0025},
				{-0.045, 0.0035, 0.0035, 0, -0.0005},
				{-0.05, 0.0015, 0.0015, 0, 0},
				{-0.051, 0, 0, 0, 0},
			},
			10,
		},
		tibia = {
			"y",
			{
				{0.12, 0, 0, 0, 0},
				{0.1, 0.012, 0.012, 0, 0},
				{0, 0.011, 0.011, 0, 0},
				{-0.6, 0.008, 0.008, 0, 0},
				{-1.05, 0.006, 0.006, 0, 0},
				{-1.08, 0, 0, 0, 0},
			},
			8,
		},
		tarsus = {
			"y",
			{
				{0.05, 0, 0, 0, 0},
				{0.03, 0.0062, 0.0062, 0, 0},
				{-1, 0.0052, 0.0052, 0, 0},
				{-1.06, 0, 0, 0, 0},
			},
			6,
		},
		foot = {
			"z",
			{
				{0.012, 0, 0, 0, 0.003},
				{0.008, 0.007, 0.004, 0, 0.003},
				{-0.02, 0.016, 0.003, 0, 0.003},
				{-0.045, 0.026, 0.0025, 0, 0.003},
				{-0.058, 0.02, 0.002, 0, 0.003},
				{-0.064, 0, 0, 0, 0.003},
			},
			10,
		},
		wing_inner = {
			"x",
			{
				{0, 0, 0, 0.045, 0},
				{0, 0.05, 0.006, 0.05, 0},
				{0.025, 0.075, 0.008, 0.046, 0},
				{0.06, 0.086, 0.0075, 0.05, 0.001},
				{0.14, 0.088, 0.0065, 0.052, 0.001},
				{0.22, 0.084, 0.006, 0.05, 0.001},
				{0.27, 0.08, 0.0055, 0.048, 0},
				{0.29, 0.074, 0.0045, 0.05, 0},
				{0.292, 0, 0, 0.05, 0},
			},
			16,
		},
		wing_outer = {
			"x",
			{
				{-0.002, 0, 0, 0.048, 0},
				{0, 0.08, 0.0055, 0.048, 0},
				{0.08, 0.075, 0.0048, 0.055, 0},
				{0.16, 0.066, 0.0042, 0.064, 0},
				{0.24, 0.053, 0.0035, 0.075, 0},
				{0.3, 0.039, 0.003, 0.086, 0},
				{0.34, 0.024, 0.0025, 0.096, 0},
				{0.358, 0.01, 0.002, 0.102, 0},
				{0.362, 0, 0, 0.104, 0},
			},
			16,
		},
	}
	local REGION_OF = {tibia = "leg", tarsus = "leg"}
	local meshes

	function body.GetMeshes()
		if meshes then return meshes end

		meshes = {}

		for name, shape in pairs(SHAPES) do
			local region = REGIONS[REGION_OF[name] or name]
			local wing = name:starts_with("wing")

			if wing then
				meshes[name .. "_r"] = build(shape[1], shape[2], shape[3], region, true, false)
				meshes[name .. "_l"] = build(shape[1], shape[2], shape[3], region, true, true)
			else
				meshes[name] = build(shape[1], shape[2], shape[3], region, false, false)
			end
		end

		return meshes
	end
end

do -- plumage
	local WHITE = {0.93, 0.93, 0.91}
	local GREY = {0.55, 0.6, 0.66}
	local BLACK = {0.07, 0.07, 0.08}
	local JUV_BASE = {0.47, 0.4, 0.32}
	local JUV_DARK = {0.27, 0.22, 0.17}
	local JUV_PALE = {0.8, 0.74, 0.64}
	local JUV_HEAD = {0.66, 0.61, 0.54}
	local STREAK = {0.55, 0.52, 0.48}
	local BILL_YELLOW = {0.93, 0.78, 0.22}
	local BILL_RED = {0.82, 0.13, 0.08}
	local BILL_DARK = {0.13, 0.12, 0.12}
	local BILL_PINK = {0.8, 0.62, 0.55}
	local LEG_PINK = {0.88, 0.66, 0.64}
	local LEG_DULL = {0.62, 0.52, 0.5}
	local IRIS_PALE = {0.93, 0.86, 0.55}
	local IRIS_DARK = {0.14, 0.11, 0.09}
	local ORBITAL = {0.93, 0.62, 0.2}
	local WORN = {0.66, 0.6, 0.52}
	local UNDER_JUV = {0.6, 0.53, 0.45}
	local BILL_TIP = {0.85, 0.8, 0.68}
	local r, g, b

	local function set(color)
		r, g, b = color[1], color[2], color[3]
	end

	local function mix(color, t)
		r, g, b = r + (color[1] - r) * t, g + (color[2] - g) * t, b + (color[3] - b) * t
	end

	local function smooth(e0, e1, x)
		local t = math.clamp((x - e0) / (e1 - e0), 0, 1)
		return t * t * (3 - 2 * t)
	end

	local function hash(x, y, seed)
		return (sin(x * 127.1 + y * 311.7 + seed * 74.7) * 43758.5453) % 1
	end

	-- overlapping rounded feathers in rows, tips toward +v, each lying over the tip of the row behind it: the
	-- topmost feather at a point, and where in it the point is: across (-1..1), from base to tip (0..1), and how far
	-- out from its middle toward its edge (0..1)
	local function scale(u, v, columns, rows, seed)
		local fv = v * rows
		local base = floor(fv)

		for row = base - 1, base do
			local offset = (row % 2) * 0.5 + (hash(row, 0, seed + 2) - 0.5) * 0.35
			local fu = u * columns - offset
			local column = floor(fu)
			local dx = fu - column - 0.5 - (hash(column % columns, row, seed + 3) - 0.5) * 0.25
			local dy = fv - row - 0.25 - (hash(column % columns, row, seed + 4) - 0.5) * 0.3
			local edge = sqrt(dx * dx * 1.6 + dy * dy) / 0.85

			if edge < 1 or row == base then
				local cell = hash(column % columns, row, seed)
				return cell, dx * 2, math.clamp((fv - row + 0.6) / 1.7, 0, 1), math.min(edge, 1)
			end
		end
	end

	-- smooth noise, for washes and the grain of feathers
	local function grain(u, v, a, b, seed)
		local x, y = u * a, v * b
		local x0, y0 = floor(x), floor(y)
		local fx, fy = x - x0, y - y0
		fx, fy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)
		local a0 = hash(x0 % a, y0, seed) + (
				hash((x0 + 1) % a, y0, seed) - hash(x0 % a, y0, seed)
			) * fx
		local a1 = hash(x0 % a, y0 + 1, seed) + (
				hash((x0 + 1) % a, y0 + 1, seed) - hash(x0 % a, y0 + 1, seed)
			) * fx
		return a0 + (a1 - a0) * fy - 0.5
	end

	-- a young bird's feather: brown with a dark centre and a pale notched fringe, paler with wear as it ages
	local function juvenile_feather(cell, lx, ly, edge, stage, contrast)
		set(JUV_BASE)
		mix(JUV_DARK, smooth(0.8, 0.25, edge) * 0.55 * contrast)
		local notch = 0.55 + 0.45 * sin(lx * 5.5 + cell * 6)
		mix(
			JUV_PALE,
			smooth(0.62, 0.92, edge) * smooth(0.35, 0.75, ly) * notch * 0.75 * contrast
		)
		mix(WORN, stage * 0.7)
		local tint = (cell - 0.5) * 0.07
		r, g, b = r + tint, g + tint, b + tint * 0.8
	end

	-- an adult's grey feather: barely visible edges, so the grey reads as smooth but not flat
	local function adult_feather(color, edge, cell)
		set(color)
		local shade = -0.01 * smooth(0.75, 1, edge) + (cell - 0.5) * 0.008
		r, g, b = r + shade, g + shade, b + shade
	end

	-- how far a feather at a given age has moulted into adult plumage: each area turns at its own age, with the
	-- feathers in it going one by one around that age
	local function grown(stage, threshold, cell)
		local t = threshold + (cell - 0.5) * 0.2
		return smooth(t - 0.04, t + 0.04, stage)
	end

	local PAINTERS = {}

	function PAINTERS.body(u, v, stage)
		local top = cos(2 * pi * (u - 0.25))
		local side = math.abs(sin(2 * pi * (u - 0.25)))
		local cell, lx, ly, edge = scale(u, v, 34, 30, 1)

		-- the tail, from under the folded wings to its square end
		if v > 0.74 then
			local t = (v - 0.74) / 0.26
			set(WHITE)
			local band = smooth(0.48, 0.56, t) * smooth(0.97, 0.9, t)
			local bars = smooth(0.2, 0.5, t) * (0.5 + 0.5 * sin(t * 60 + lx)) * 0.6
			local young = 1 - smooth(0.45, 0.85, stage)
			mix(JUV_DARK, (band + bars * (1 - band)) * young)
			mix(JUV_BASE, 0.3 * smooth(0.1, 0.3, top) * young * (1 - band))
			return
		end

		-- the upperparts: mantle, scapulars and the folded wing painted on the flank
		-- the grey reaches the neck only along the back: the breast below it is white
		local front = 0.65 * smooth(0.24, 0.06, v)
		local upper = smooth(-0.05 + front, 0.12 + front, top)
		local threshold = 0.3 + 0.35 * smooth(0.2, 0.62, v) * smooth(0.95, 0.4, top)

		if upper > 0 then
			local adult = grown(stage, threshold, cell)
			juvenile_feather(cell, lx, ly, edge, stage, 1)
			local jr, jg, jb = r, g, b
			adult_feather(GREY, edge, cell)
			-- the white trailing edge of the folded secondaries and the white crescent of the tertials
			local skirt = smooth(0.02, 0.06, top) * smooth(0.12, 0.08, top) * smooth(0.3, 0.42, v)
			local crescent = smooth(0.55, 0.6, v) * smooth(0.68, 0.64, v) * smooth(0.35, 0.55, top)
			mix(WHITE, math.max(skirt, crescent) * 0.9)
			r, g, b = jr + (r - jr) * adult, jg + (g - jg) * adult, jb + (b - jb) * adult
			local ur, ug, ub = r, g, b
			-- below the folded wing the flank is like the underparts
			PAINTERS.underparts(u, v, stage, cell, edge, side)
			r, g, b = r + (ur - r) * upper, g + (ug - g) * upper, b + (ub - b) * upper
			return
		end

		PAINTERS.underparts(u, v, stage, cell, edge, side)
	end

	-- white below in an adult; in a young bird mottled grey brown, whitening first on the breast
	function PAINTERS.underparts(u, v, stage, cell, edge, side)
		set(UNDER_JUV)
		-- soft mottling rather than crisp scales, fading out at the breast's tip where the rows crowd together
		local mottle = (0.1 + 0.12 * smooth(0.55, 1, edge)) * (0.4 + cell) * smooth(0.02, 0.1, v)
		mix(JUV_DARK, mottle)
		mix(WORN, stage * 0.5)
		local whiten = smooth(0.12, 0.7, stage + (0.35 - v) * 0.35 + grain(u, v, 24, 20, 8) * 0.12)
		local fr, fg, fb = r, g, b
		set(WHITE)
		r, g, b = fr + (r - fr) * whiten, fg + (g - fg) * whiten, fb + (b - fb) * whiten
		local shade = grain(u, v, 90, 60, 7) * 0.03
		r, g, b = r + shade, g + shade, b + shade
	end

	-- the eyes, as a point on the head's surface: around it from its side, and along it from the nape
	local HEAD_LENGTH = body.HeadBack - body.HeadFront
	local EYE_V = (body.HeadBack - body.EyeZ) / HEAD_LENGTH
	local EYE_U = {0.32 / (2 * pi), (pi - 0.32) / (2 * pi)}
	local EYE_RADIUS = 0.028

	local function eye_distance(u, v, eye_u)
		local dx, dy = (u - eye_u) * 2 * pi * EYE_RADIUS, (v - EYE_V) * HEAD_LENGTH
		return sqrt(dx * dx + dy * dy), dy
	end

	-- fine dark streaks running back along the head and neck, densest on the nape and around the eye
	local function streaks(u, v, columns, rows, seed)
		local fu = u * columns
		local column = floor(fu)
		local x = fu - column - 0.5
		local fv = v * rows + hash(column, 0, seed) * 3
		local t = fv - floor(fv)
		local cell = hash(column, floor(fv), seed)
		return smooth(0.32, 0.05, math.abs(x)) * smooth(0.45, 0.9, cell) * smooth(0, 0.3, t) * smooth(1, 0.6, t)
	end

	function PAINTERS.head(u, v, stage, streaked)
		local top = sin(2 * pi * u)
		local streak = streaks(u, v, 80, 9, 3) * smooth(0.04, 0.25, v)
		set(JUV_HEAD)
		mix(JUV_DARK, 0.45 * streak * smooth(-0.6, 0.5, top))
		mix(WHITE, smooth(0.25, 0.75, stage))

		if stage >= 0.5 and (streaked or stage < 0.85) then
			mix(STREAK, 0.6 * streak * smooth(-0.4, 0.4, top) * smooth(0.8, 0.35, v))
		end

		for _, eye_u in ipairs(EYE_U) do
			local distance, dy = eye_distance(u, v, eye_u)
			-- a young bird's dark smudge around and behind the eye
			mix(
				JUV_DARK,
				smooth(0.014, 0.004, distance + math.max(dy, 0) * 0.4) * 0.35 * (
						1 - smooth(0.3, 0.8, stage)
					)
			)
			-- edges softened over about a pixel, so the small eye stays round
			local pixel = 0.0007
			mix(ORBITAL, smooth(0.0058 + pixel, 0.0058 - pixel, distance) * smooth(0.8, 1, stage))
			local iris = {IRIS_DARK[1], IRIS_DARK[2], IRIS_DARK[3]}
			local pale = smooth(0.45, 0.95, stage)

			for i = 1, 3 do
				iris[i] = iris[i] + (IRIS_PALE[i] - iris[i]) * pale
			end

			mix(iris, smooth(0.0043 + pixel, 0.0043 - pixel, distance))
			mix(BLACK, smooth(0.0022 + pixel, 0.0022 - pixel, distance))
			-- a glint
			local gx, gy = (u - eye_u) * 2 * pi * EYE_RADIUS - 0.0009, dy + 0.0009
			mix(WHITE, smooth(0.0011, 0.0004, sqrt(gx * gx + gy * gy)) * 0.55)
		end
	end

	function PAINTERS.neck(u, v, stage, streaked)
		local back = sin(2 * pi * u)
		local streak = streaks(u, v, 60, 6, 4)
		set(JUV_HEAD)
		mix(JUV_DARK, 0.35 * streak)
		mix(UNDER_JUV, smooth(0.2, -0.6, back) * 0.5)
		mix(WHITE, smooth(0.25, 0.75, stage))

		if stage >= 0.5 and (streaked or stage < 0.85) then
			mix(STREAK, 0.65 * streak * smooth(-0.3, 0.6, back))
		end
	end

	local function bill(v, stage)
		if stage < 0.25 then
			set(BILL_DARK)
			mix(BILL_PINK, 0.35 * smooth(0.45, 0, v))
		elseif stage < 0.85 then
			set(BILL_PINK)
			mix(BILL_YELLOW, smooth(0.5, 0.85, stage))
			mix(
				BILL_DARK,
				smooth(0.58, 0.68, v) * smooth(0.96, 0.88, v) * smooth(0.85, 0.45, stage)
			)
		else
			set(BILL_YELLOW)
		end

		-- a paler horn tip
		mix(BILL_TIP, smooth(0.9, 1, v) * 0.5)
	end

	function PAINTERS.bill_upper(u, v, stage)
		bill(v, stage)
	end

	function PAINTERS.bill_lower(u, v, stage)
		bill(v, stage)
		local bottom = -sin(2 * pi * u)
		mix(
			BILL_RED,
			smooth(0.7, 1, stage) * smooth(0.45, 0.6, v) * smooth(0.85, 0.72, v) * smooth(-0.2, 0.4, bottom)
		)
	end

	function PAINTERS.leg(u, v, stage)
		set(LEG_DULL)
		mix(LEG_PINK, stage)
		-- scaled skin
		local shade = smooth(0.3, 0.5, (v * 40) % 1) * 0.04
		r, g, b = r - shade, g - shade, b - shade
	end

	PAINTERS.foot = PAINTERS.leg

	-- the arm: rows of coverts over the secondaries, which end in a white trailing edge
	function PAINTERS.wing_inner(span, chord, stage)
		local cell, lx, ly, edge = scale(span, chord * 0.62, 14, 6, 5)

		if chord > 0.62 then
			-- the secondaries: long feathers side by side across the span
			local fu = span * 18
			local x = fu - floor(fu) - 0.5
			cell = hash(floor(fu), 9, 5)
			edge = math.abs(x) * 2
			lx, ly = x * 2, (chord - 0.62) / 0.38
		end

		local adult = grown(stage, 0.45 + 0.25 * smooth(0.5, 0.7, chord), cell)
		juvenile_feather(cell, lx, ly, edge, stage, 1)

		if chord > 0.62 then mix(JUV_DARK, 0.5 * smooth(0.6, 0.8, chord)) end

		local jr, jg, jb = r, g, b
		adult_feather(GREY, edge, cell)
		mix(WHITE, smooth(0.86, 0.92, chord))
		r, g, b = jr + (r - jr) * adult, jg + (g - jg) * adult, jb + (b - jb) * adult
	end

	-- the hand: the primaries, black toward the tip in an adult with white spots, dark brown in a young bird with a
	-- paler window on the inner ones
	function PAINTERS.wing_outer(span, chord, stage)
		local fu = span * 10 + chord * 1.5
		local feather_index = floor(fu)
		local x = fu - feather_index - 0.5
		local cell = hash(feather_index, 0, 6)
		local tip = smooth(0.4, 0.55, span - 0.18 * chord)
		local adult = grown(stage, 0.6 + 0.2 * span, cell)
		-- young
		set(JUV_BASE)
		mix(JUV_DARK, 0.4 + 0.6 * tip)
		mix(WORN, smooth(0.35, 0.1, span) * (0.3 + stage * 0.6))
		mix(JUV_PALE, smooth(0.94, 0.99, chord) * smooth(0.6, 0.3, span) * 0.6)
		mix(BLACK, smooth(0.42, 0.5, math.abs(x)) * 0.25)
		local jr, jg, jb = r, g, b
		-- adult
		set(GREY)
		mix(BLACK, tip)
		local mx, my = (span - 0.905) / 0.045, (chord - 0.45) / 0.16

		if mx * mx + my * my < 1 then mix(WHITE, smooth(0.6, 0.9, stage)) end

		if chord > 0.93 and span < 0.9 and x > -0.3 then mix(WHITE, 0.85) end

		mix(BLACK, smooth(0.44, 0.5, math.abs(x)) * 0.2 * tip)
		r, g, b = jr + (r - jr) * adult, jg + (g - jg) * adult, jb + (b - jb) * adult
	end

	-- a chick's down: buff grey, paler below, blotched dark above, the bill dark with a pale tip
	local DOWN = {0.6, 0.56, 0.48}
	local DOWN_PALE = {0.78, 0.74, 0.66}
	local DOWN_DARK = {0.22, 0.2, 0.18}
	local CHICK = {}

	local function down(u, v, top, columns, rows, seed)
		set(DOWN)
		mix(DOWN_PALE, smooth(0.1, -0.7, top))
		local fu, fv = u * columns, v * rows
		local cu, cv = floor(fu), floor(fv)
		local cell = hash(cu % columns, cv, seed)
		local size = 0.12 + 0.2 * hash(cu % columns, cv, seed + 1)
		local dx = (
				fu - cu - 0.5 - (
					cell - 0.5
				) * 0.5
			) * (
				0.7 + hash(cu % columns, cv, seed + 2) * 0.8
			)
		local dy = fv - cv - 0.5 - (hash(cu % columns, cv, seed + 4) - 0.5) * 0.4
		local ragged = (hash(floor(u * 60), floor(v * 40), seed + 5) - 0.5) * 0.12
		local blot = smooth(size + 0.1, size - 0.04, sqrt(dx * dx + dy * dy) + ragged) * (
				cell > 0.55 and
				1 or
				0
			)
		mix(DOWN_DARK, blot * 0.6 * smooth(-0.2, 0.5, top))
		local fuzz = (hash(floor(u * 90), floor(v * 70), seed + 3) - 0.5) * 0.07
		r, g, b = r + fuzz, g + fuzz, b + fuzz
	end

	function CHICK.body(u, v)
		down(u, v, cos(2 * pi * (u - 0.25)), 12, 8, 11)
	end

	function CHICK.neck(u, v)
		down(u, v, sin(2 * pi * u), 8, 3, 12)
	end

	function CHICK.head(u, v)
		down(u, v, cos(2 * pi * (u - 0.25)), 10, 6, 13)

		for _, eye_u in ipairs(EYE_U) do
			local distance = eye_distance(u, v, eye_u)

			if distance < 0.0055 then set(distance < 0.0045 and BLACK or DOWN_DARK) end
		end
	end

	function CHICK.bill_upper(u, v)
		set(BILL_DARK)
		mix(BILL_PINK, smooth(0.8, 0.95, v) * 0.8)
	end

	CHICK.bill_lower = CHICK.bill_upper

	function CHICK.leg(u, v)
		set(LEG_DULL)
		mix(DOWN, 0.3)
	end

	CHICK.foot = CHICK.leg

	function CHICK.wing_inner(span, chord)
		down(span, chord, 1 - chord, 6, 4, 14)
	end

	function CHICK.wing_outer(span, chord)
		down(span, chord, 1 - chord, 6, 4, 15)
	end

	local textures = {}

	function body.GetPlumage(stage, streaked)
		local key = stage .. (streaked and "s" or "")

		if textures[key] then return textures[key] end

		local buffer = ffi.new("uint8_t[?]", ATLAS * ATLAS * 4)

		for name, region in pairs(REGIONS) do
			local painter = stage < 0 and CHICK[name] or PAINTERS[name]
			local x0, y0, w, h = region[1], region[2], region[3], region[4]

			for y = 0, h - 1 do
				for x = 0, w - 1 do
					painter((x + 0.5) / w, (y + 0.5) / h, stage, streaked)
					local index = ((y0 + y) * ATLAS + x0 + x) * 4
					buffer[index] = math.clamp(r, 0, 1) * 255
					buffer[index + 1] = math.clamp(g, 0, 1) * 255
					buffer[index + 2] = math.clamp(b, 0, 1) * 255
					buffer[index + 3] = 255
				end
			end
		end

		local texture = Texture.New{
			width = ATLAS,
			height = ATLAS,
			format = "r8g8b8a8_unorm",
			srgb = true,
			buffer = buffer,
			mip_map_levels = "auto",
			sampler = {
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "clamp_to_edge",
				wrap_t = "clamp_to_edge",
			},
		}
		local material = Material.New{AlbedoTexture = texture, Roughness = 0.85, Metallic = 0, SurfaceType = "flesh"}
		material:SetName("seagull_real/plumage_" .. key)
		textures[key] = material
		return material
	end
end

function body.GetStage(age)
	if age < body.ChickAge then return 1 end

	if age < 1 then return 2 end

	if age < 2 then return 3 end

	if age < 3.5 then return 4 end

	return 5
end

do -- the rig: one entity per rigid part, posed by setting their transforms
	local PARTS = {
		{"body", "body"},
		{"neck", "neck"},
		{"head", "head"},
		{"bill_upper", "bill_upper", "head"},
		{"bill_lower", "bill_lower", "head"},
		{"wing_inner_r", "wing_inner_r"},
		{"wing_outer_r", "wing_outer_r"},
		{"wing_inner_l", "wing_inner_l"},
		{"wing_outer_l", "wing_outer_l"},
		{"tibia_r", "tibia"},
		{"tarsus_r", "tarsus"},
		{"foot_r", "foot"},
		{"tibia_l", "tibia"},
		{"tarsus_l", "tarsus"},
		{"foot_l", "foot"},
	}

	function body.CreateRig(parent, traits)
		local meshes = body.GetMeshes()
		local material = body.GetPlumage(body.Stages[body.GetStage(traits.age)], traits.streaked)
		local rig = Entity.New{Name = "seagull_rig", Parent = parent, Transient = true}
		rig:AddComponent("transform")
		local parts = {entity = rig, traits = traits}

		for _, info in ipairs(PARTS) do
			local name, mesh, under = info[1], info[2], info[3]
			local part = Entity.New{Name = name, Parent = under and parts[under] or rig, Transient = true}
			part:AddComponent("transform")
			local visual = part:AddComponent("visual")
			visual:SetCullDistance(200)
			local primitive = Entity.New{Name = name .. "_mesh", Parent = part, Transient = true}
			primitive:AddComponent("transform")
			local visual_primitive = primitive:AddComponent("visual_primitive")
			visual_primitive:SetPolygon3D(meshes[mesh])
			visual_primitive:SetMaterial(material)
			visual:BuildAABB()
			parts[name] = part
		end

		parts.bill_upper.transform:SetPosition(Vec3(0, -0.005, body.BillBase))
		parts.bill_upper.transform:SetScale(Vec3(traits.bill_depth, traits.bill_depth, traits.bill_length))
		parts.bill_lower.transform:SetScale(Vec3(traits.bill_depth, traits.bill_depth, traits.bill_length))
		parts.head.transform:SetScale(Vec3(1, 1, 1) * traits.head)
		return parts
	end
end

do -- forward kinematics from pose parameters
	local q = {}

	-- the rotation whose x axis is x and whose y axis is closest to y
	local function frame_x(xx, xy, xz, yx, yy, yz)
		local length = sqrt(xx * xx + xy * xy + xz * xz)
		xx, xy, xz = xx / length, xy / length, xz / length
		local dot = yx * xx + yy * xy + yz * xz
		yx, yy, yz = yx - xx * dot, yy - xy * dot, yz - xz * dot
		length = sqrt(yx * yx + yy * yy + yz * yz)
		yx, yy, yz = yx / length, yy / length, yz / length
		local zx, zy, zz = xy * yz - xz * yy, xz * yx - xx * yz, xx * yy - xy * yx
		local m00, m01, m02 = xx, yx, zx
		local m10, m11, m12 = xy, yy, zy
		local m20, m21, m22 = xz, yz, zz
		local trace = m00 + m11 + m22

		if trace > 0 then
			local s = 0.5 / sqrt(trace + 1)
			return Quat((m21 - m12) * s, (m02 - m20) * s, (m10 - m01) * s, 0.25 / s)
		elseif m00 > m11 and m00 > m22 then
			local s = 2 * sqrt(1 + m00 - m11 - m22)
			return Quat(0.25 * s, (m01 + m10) / s, (m02 + m20) / s, (m21 - m12) / s)
		elseif m11 > m22 then
			local s = 2 * sqrt(1 + m11 - m00 - m22)
			return Quat((m01 + m10) / s, 0.25 * s, (m12 + m21) / s, (m02 - m20) / s)
		end

		local s = 2 * sqrt(1 + m22 - m00 - m11)
		return Quat((m02 + m20) / s, (m12 + m21) / s, 0.25 * s, (m10 - m01) / s)
	end

	-- the rotation whose y axis is y and whose x axis is closest to x
	local function frame_y(yx, yy, yz, xx, xy, xz)
		local length = sqrt(yx * yx + yy * yy + yz * yz)
		yx, yy, yz = yx / length, yy / length, yz / length
		local dot = xx * yx + xy * yy + xz * yz
		xx, xy, xz = xx - yx * dot, xy - yy * dot, xz - yz * dot
		return frame_x(xx, xy, xz, yx, yy, yz)
	end

	local function axis_angle(angle, x, y, z)
		local s = sin(angle / 2)
		return Quat(x * s, y * s, z * s, cos(angle / 2))
	end

	body.FrameX = frame_x
	body.AxisAngle = axis_angle

	local function place(part, x, y, z, rotation, mirror)
		if mirror then
			part.transform:SetPosition(Vec3(-x, y, z))
			part.transform:SetRotation(Quat(rotation.x, -rotation.y, -rotation.z, rotation.w))
		else
			part.transform:SetPosition(Vec3(x, y, z))
			part.transform:SetRotation(rotation)
		end
	end

	local function slerp(a, b, t)
		if t <= 0 then return a end

		if t >= 1 then return b end

		return a:Interpolate(b, t)
	end

	local function wing(parts, side, p, body_position, body_rotation, traits)
		local mirror = side == "l"
		local fold = p["fold_" .. side]
		local lift = p["lift_" .. side]
		local stretch = p["stretch_" .. side]
		local flap = p.flap + lift
		local span = traits.wing
		-- folded: the arm draws in under the flank feathers, which show the folded wing painted on them, and the
		-- hand lies over the back, its tip crossing the other's over the tail, the left one on top
		local elbow = body_position + body_rotation:VecMul(Vec3(0.036, 0.03, -0.035))
		local inner_folded = body_rotation * frame_x(-0.12, -0.05, 1, -1, 0, 0)
		local wrist_folded = body_position + body_rotation:VecMul(Vec3(0.04 * traits.girth, (0.052 + (mirror and 0.003 or 0)) * traits.girth, 0.01))
		local outer_folded = body_rotation * frame_x(-0.13, -0.03, 1, 0.3, 1, 0)
		-- open: spread from the shoulder, flapped about the body's long axis and swept back
		local shoulder = body_position + body_rotation:VecMul(
				Vec3(
					body.Shoulder[1] * traits.girth,
					body.Shoulder[2] * traits.girth,
					body.Shoulder[3] * (traits.length or 1)
				)
			)
		local sweep = p.sweep + stretch * 0.9
		local inner_open = body_rotation * axis_angle(flap, 0, 0, 1) * axis_angle(-sweep, 0, 1, 0) * axis_angle(-stretch * 0.5, 1, 0, 0)
		local wrist_open = shoulder + inner_open:VecMul(Vec3(body.InnerSpan * span, 0, 0))
		local outer_open = inner_open * axis_angle(p.flex, 0, 0, 1) * axis_angle(-p.sweep * 0.8 - stretch * 0.3, 0, 1, 0)
		local inner_position = elbow:GetLerped(fold, shoulder)
		local inner_rotation = slerp(inner_folded, inner_open, fold)
		local outer_position = wrist_folded:GetLerped(fold, wrist_open)
		local outer_rotation = slerp(outer_folded, outer_open, fold)
		local inner = parts["wing_inner_" .. side]
		local outer = parts["wing_outer_" .. side]
		place(
			inner,
			inner_position.x,
			inner_position.y,
			inner_position.z,
			inner_rotation,
			mirror
		)
		inner.transform:SetScale(Vec3(span * (0.4 + 0.6 * fold), 0.6 + 0.4 * fold, 0.3 + 0.7 * fold))
		place(
			outer,
			outer_position.x,
			outer_position.y,
			outer_position.z,
			outer_rotation,
			mirror
		)
		outer.transform:SetScale(Vec3(span * (0.88 + 0.12 * fold), 1, span * (0.32 + 0.68 * fold)))
	end

	local function leg(parts, side, p, body_position, body_rotation, traits)
		local mirror = side == "l"
		local hip = body_position + body_rotation:VecMul(
				Vec3(
					body.Hip[1] * traits.girth,
					body.Hip[2] * traits.girth,
					body.Hip[3] * (traits.length or 1)
				)
			)
		local fx, fy, fz = p["foot_x_" .. side], p["foot_y_" .. side], p["foot_z_" .. side]

		if mirror then fx = -fx end

		local l1, l2 = body.Tibia * traits.leg, body.Tarsus * traits.leg
		local dx, dy, dz = fx - hip.x, fy - hip.y, fz - hip.z
		local d = sqrt(dx * dx + dy * dy + dz * dz)
		local reach = math.clamp(d, math.abs(l1 - l2) + 0.002, l1 + l2 - 0.0005)
		local ux, uy, uz = dx / d, dy / d, dz / d
		fx, fy, fz = hip.x + ux * reach, hip.y + uy * reach, hip.z + uz * reach
		local a = (l1 * l1 - l2 * l2 + reach * reach) / (2 * reach)
		local h = sqrt(math.max(l1 * l1 - a * a, 0))
		-- the heel bends backwards
		local bx, by, bz = 0, 0, 1
		local dot = bx * ux + by * uy + bz * uz
		bx, by, bz = bx - ux * dot, by - uy * dot, bz - uz * dot
		local length = sqrt(bx * bx + by * by + bz * bz)

		if length < 1e-5 then
			bx, by, bz = 0, 1, 0
		else
			bx, by, bz = bx / length, by / length, bz / length
		end

		local jx, jy, jz = hip.x + ux * a + bx * h, hip.y + uy * a + by * h, hip.z + uz * a + bz * h
		local tibia, tarsus, foot = parts["tibia_" .. side], parts["tarsus_" .. side], parts["foot_" .. side]
		local px, py, pz = mirror and -hip.x or hip.x, hip.y, hip.z
		local qx, qy, qz = mirror and -jx or jx, jy, jz
		local rx, ry, rz = mirror and -fx or fx, fy, fz
		tibia.transform:SetPosition(Vec3(px, py, pz))
		tibia.transform:SetRotation(frame_y(px - qx, py - qy, pz - qz, 1, 0, 0))
		tibia.transform:SetScale(Vec3(traits.leg, l1, traits.leg))
		tarsus.transform:SetPosition(Vec3(qx, qy, qz))
		tarsus.transform:SetRotation(frame_y(qx - rx, qy - ry, qz - rz, 1, 0, 0))
		tarsus.transform:SetScale(Vec3(traits.leg, l2, traits.leg))
		foot.transform:SetPosition(Vec3(rx, ry, rz))
		foot.transform:SetRotation(axis_angle(p["toe_" .. side], 1, 0, 0))
		foot.transform:SetScale(Vec3(traits.leg, traits.leg, traits.leg))
	end

	-- p holds the pose in the rig's frame: the rig stands on the ground facing -z
	function body.Pose(parts, p)
		local traits = parts.traits
		local body_rotation = axis_angle(-p.pitch, 1, 0, 0) * axis_angle(p.roll, 0, 0, 1)
		local body_position = Vec3(
			0,
			p.height + (traits.leg - 1) * (body.Tibia + body.Tarsus) * 0.75 * p.stance,
			p.shift
		)
		local part = parts.body
		part.transform:SetPosition(body_position)
		part.transform:SetRotation(body_rotation)
		part.transform:SetScale(Vec3(p.fluff * traits.girth, p.fluff * traits.girth, traits.length or 1))
		local neck_base = body_position + body_rotation:VecMul(
				Vec3(body.NeckBase[1], body.NeckBase[2] * traits.girth, body.NeckBase[3] * (traits.length or 1))
			)
		local neck_yaw = p.head_yaw * 0.45
		local s = sin(p.neck_pitch)
		local dx, dy, dz = -s * sin(neck_yaw), cos(p.neck_pitch), -s * cos(neck_yaw)
		local length = p.neck_length * traits.neck
		local neck = parts.neck
		neck.transform:SetPosition(neck_base)
		neck.transform:SetRotation(frame_y(dx, dy, dz, cos(neck_yaw), 0, -sin(neck_yaw)))
		neck.transform:SetScale(Vec3(p.fluff, length, p.fluff))
		local head = parts.head
		head.transform:SetPosition(neck_base + Vec3(dx, dy, dz) * length)
		head.transform:SetRotation(
			axis_angle(p.head_yaw, 0, 1, 0) * axis_angle(-p.head_pitch, 1, 0, 0) * axis_angle(p.head_roll, 0, 0, 1)
		)
		local lower = parts.bill_lower
		lower.transform:SetPosition(Vec3(0, -0.01, body.BillBase + 0.005))
		lower.transform:SetRotation(axis_angle(-p.gape, 1, 0, 0))
		wing(parts, "r", p, body_position, body_rotation, traits)
		wing(parts, "l", p, body_position, body_rotation, traits)
		leg(parts, "r", p, body_position, body_rotation, traits)
		leg(parts, "l", p, body_position, body_rotation, traits)
	end

	-- where the bill's tip is in the rig's frame, for carrying things
	function body.GetBillTip(parts)
		local head = parts.head.transform
		local tip = head:GetRotation():VecMul(
			Vec3(0, -0.011, body.BillBase - body.BillTip * parts.traits.bill_length) * parts.traits.head
		)
		return head:GetPosition() + tip
	end
end

return body
