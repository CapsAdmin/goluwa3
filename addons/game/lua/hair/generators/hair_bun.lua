local Color = import("goluwa/structs/color.lua")
local Random = import("goluwa/math/random.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local hair = import("lua/hair/hair.lua")
local strips = import("lua/hair/strips.lua")
local skull = import("lua/hair/skull.lua")
local sin, cos, rad, exp, floor, sqrt, abs, pi = math.sin, math.cos, math.rad, math.exp, math.floor, math.sqrt, math.abs, math.pi
local min, max = math.min, math.max
-- Mossman's head with the hair modelled on it and without the ears and the clip, in millimeters from CENTER. A row
-- per 5 degrees of pitch from -60 to 90 (up), a column per 5 degrees of yaw from the face (-z) over her right (x)
local CENTER = {0, 0.045, -0.010}
local HEAD = [[
	105 105 103 101 99 97 95 93 91 89 86 85 83 81 79 78 78 79 80 82 84 86 86 85 85 86 83 81 81 80 83 83 82 82 81 81 81 78 81 82 81 81 79 76 74 73 80 77 76 78 79 78 78 76 75 73 73 74 75 76 78 81 83 85 88 91 93 95 97 99 102 103
	110 109 108 106 103 101 98 95 93 89 86 84 82 79 76 75 73 72 72 73 75 76 77 76 72 75 78 79 81 83 84 84 82 81 78 77 77 78 81 82 83 83 81 81 79 75 71 68 67 66 69 68 69 69 67 68 69 70 72 75 79 81 83 86 89 93 95 99 101 105 106 109
	118 118 117 115 110 105 101 97 94 90 87 84 81 79 74 71 70 68 67 68 68 69 65 67 72 76 80 83 85 87 87 86 86 85 80 77 77 81 85 86 87 87 85 83 81 78 75 73 69 65 63 61 64 63 63 64 65 66 69 74 78 81 83 86 89 93 97 102 106 111 116 117
	123 123 121 117 112 107 101 96 92 88 84 81 78 76 71 68 66 65 64 64 64 63 65 70 75 79 83 85 88 89 89 89 88 86 83 78 80 83 86 87 88 87 86 84 83 80 77 73 70 66 62 60 60 60 60 60 63 63 67 71 74 77 80 82 86 90 96 102 108 113 119 122
	122 121 120 115 108 103 98 92 87 83 80 77 75 73 69 66 67 67 66 61 60 61 68 73 78 81 85 86 88 89 89 89 89 87 84 81 83 86 86 88 88 88 88 86 83 81 78 76 71 68 65 59 57 57 65 65 64 63 63 67 70 72 75 78 81 86 92 100 105 110 117 121
	113 113 111 107 103 100 94 89 84 80 77 74 71 69 66 65 66 66 68 59 59 65 71 77 80 82 84 86 87 89 89 89 89 88 84 84 86 89 88 88 88 89 89 88 85 82 78 76 73 70 66 62 55 66 65 63 62 62 62 64 66 68 71 75 80 84 88 96 102 105 109 112
	110 109 107 104 101 97 92 87 83 79 75 71 69 67 64 62 60 63 66 68 61 68 75 78 81 81 83 85 85 86 88 89 89 87 83 84 87 89 88 87 88 89 88 87 85 82 78 76 73 71 68 62 56 64 61 59 58 58 60 62 64 66 70 74 78 82 87 93 98 101 105 108
	107 107 102 97 97 95 92 87 82 78 74 70 67 65 62 60 58 59 61 67 69 72 76 79 80 79 80 81 82 83 85 85 85 84 83 85 87 89 88 86 87 87 87 85 83 81 79 75 72 71 70 65 64 59 58 56 55 56 58 60 62 66 70 74 78 82 87 92 95 96 99 105
	102 101 99 94 94 93 91 87 82 78 73 70 66 64 61 59 68 68 68 69 71 74 78 78 78 78 78 78 79 80 81 79 78 77 79 85 86 84 84 81 82 82 82 82 81 79 78 75 72 71 69 68 64 59 56 55 53 55 57 59 61 65 69 73 78 83 87 90 92 93 93 101
	112 111 92 90 89 89 89 86 82 77 73 73 65 70 61 69 69 69 70 71 74 76 77 77 76 76 75 75 76 76 75 72 71 75 77 84 84 78 74 74 75 78 79 80 78 76 75 75 72 70 68 68 67 64 63 62 61 60 60 59 61 62 68 72 77 82 86 87 88 88 90 105
	104 100 90 86 86 86 85 83 80 76 76 73 73 72 71 71 71 71 72 73 75 76 76 76 75 74 74 74 73 70 69 69 70 74 79 83 84 78 70 70 71 74 77 78 78 76 73 72 71 70 68 67 66 66 64 63 62 62 62 64 65 68 70 71 75 80 82 83 84 84 87 95
	97 95 84 82 83 83 81 80 77 77 76 74 73 73 72 72 71 72 72 73 73 74 74 74 73 73 73 72 69 69 67 68 71 76 82 86 86 79 72 70 70 72 74 76 76 76 73 71 70 69 67 66 66 66 66 65 65 65 66 67 68 70 72 76 80 81 79 81 82 82 81 88
	90 89 79 82 83 83 80 81 80 79 77 76 74 73 72 72 71 71 71 72 72 72 72 70 70 71 71 70 69 68 68 69 72 78 85 88 88 82 74 71 71 71 73 75 75 74 73 71 69 68 67 66 65 65 66 67 67 66 68 70 72 73 74 78 82 86 89 89 82 82 80 86
	91 91 90 89 82 82 85 81 82 80 78 76 74 73 72 72 71 70 70 70 70 69 69 69 70 70 70 70 70 70 70 71 75 81 87 91 90 84 75 73 73 73 73 75 75 74 72 71 68 66 65 65 65 65 65 66 67 68 69 71 73 76 78 80 84 88 91 94 95 88 88 87
	92 92 92 90 90 88 84 86 84 82 79 76 75 73 71 69 68 68 69 69 68 68 68 69 70 71 71 72 73 73 73 74 78 85 90 95 94 87 76 74 75 75 75 75 75 74 72 71 69 67 65 65 64 64 64 64 65 67 69 72 74 77 80 83 87 90 93 96 98 99 102 92
	92 92 92 91 90 88 87 87 86 83 80 78 76 72 69 67 66 66 67 67 67 68 69 70 70 71 72 74 75 77 77 77 81 88 92 96 95 89 75 76 78 78 77 76 75 74 72 71 69 68 66 65 64 64 64 65 66 67 69 72 75 77 80 83 87 92 96 98 101 102 104 104
	107 92 92 91 90 88 90 90 89 85 82 80 77 73 70 69 67 67 67 67 68 69 71 71 72 74 75 77 78 79 80 79 81 86 87 90 89 81 80 81 82 81 79 76 74 74 73 71 70 69 68 67 66 65 65 66 67 68 70 73 75 78 81 85 89 94 97 100 103 104 106 107
	108 108 93 92 91 88 93 93 91 87 85 82 78 75 72 70 69 69 69 70 70 72 72 73 74 76 78 80 81 82 83 82 82 82 82 83 83 84 83 84 84 83 80 78 75 73 73 72 71 70 70 69 68 67 67 67 68 70 72 73 76 79 82 86 91 95 98 102 104 106 108 108
	107 107 94 93 93 89 96 96 93 90 87 83 80 77 74 73 72 71 72 72 73 74 74 75 76 78 80 82 83 85 85 85 84 85 84 84 85 85 85 85 85 84 82 80 77 76 74 73 72 72 71 71 70 69 69 69 70 72 73 74 77 79 83 87 91 95 99 102 105 108 108 108
	107 106 106 94 96 100 100 97 95 92 88 85 82 79 77 76 75 75 75 75 75 75 76 77 78 80 83 84 85 86 86 85 86 86 85 85 85 85 85 85 85 84 83 81 79 78 76 75 75 74 73 74 74 73 72 72 73 74 76 77 79 82 84 87 91 95 98 102 105 108 108 107
	106 104 103 97 98 101 100 98 96 93 89 86 84 82 80 79 78 77 77 78 78 78 78 79 81 83 86 86 86 88 88 87 88 88 87 86 86 86 86 85 84 83 82 82 80 79 78 77 77 76 76 76 76 76 75 75 76 77 79 80 81 83 85 88 91 95 98 101 104 106 106 107
	105 103 101 97 97 99 100 98 96 93 90 88 86 84 83 82 81 80 80 80 80 80 81 82 83 85 87 87 88 89 89 88 89 88 87 87 86 86 86 85 85 84 83 82 81 80 79 79 79 79 78 78 78 79 79 78 79 79 80 82 84 86 87 89 91 94 97 100 103 103 104 105
	102 102 99 96 94 97 98 98 96 93 90 89 87 86 85 84 83 83 82 82 82 82 83 84 86 87 89 89 90 90 90 90 90 89 88 88 87 87 86 86 85 84 84 83 82 81 80 80 80 80 80 80 80 80 81 81 81 82 83 84 85 86 88 89 91 93 95 98 100 101 101 102
	99 99 98 96 93 94 96 96 95 93 91 89 88 87 86 85 85 85 85 84 84 85 86 87 88 90 90 90 90 91 91 92 92 90 90 89 88 88 87 87 86 85 85 85 83 82 82 82 82 82 82 82 82 82 83 83 83 83 84 85 86 87 88 89 90 92 94 95 96 97 99 99
	96 96 96 95 93 90 92 94 93 92 91 90 89 88 87 87 86 86 86 86 87 87 88 89 90 91 91 91 91 91 92 92 92 91 90 90 89 88 88 88 87 87 87 86 85 84 83 83 83 83 83 83 83 83 83 84 85 85 85 86 86 87 88 89 90 92 92 93 94 95 96 96
	94 95 94 94 93 91 89 89 90 91 90 89 89 88 88 88 88 88 88 89 89 89 89 90 90 91 91 91 90 91 92 92 91 91 90 90 89 89 89 88 88 88 88 88 87 86 85 85 85 85 85 85 85 85 85 85 86 86 86 87 87 88 88 89 90 91 91 92 93 94 94 94
	93 93 93 93 92 91 90 88 87 87 88 89 89 89 88 88 88 88 88 89 89 89 89 89 90 90 90 88 87 88 90 91 90 90 90 89 89 89 89 89 89 89 88 88 87 87 87 87 87 87 87 87 87 86 86 87 87 87 88 88 88 88 88 89 89 90 90 91 92 92 93 93
	91 91 92 92 91 91 91 90 90 89 88 87 86 86 86 86 86 87 87 87 86 86 86 85 85 86 87 88 89 89 90 89 89 89 89 89 89 89 89 89 89 89 89 88 88 88 88 88 88 88 88 88 88 87 87 87 87 88 88 88 88 88 89 89 89 90 90 90 91 91 91 91
	90 91 91 91 91 91 91 90 90 90 90 90 89 89 89 89 88 88 88 88 88 88 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 90 90 90 90 90 90 90 90 90
	90 90 90 90 90 90 90 90 90 90 90 90 90 90 90 90 90 90 90 90 90 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 90 90 90 90 90
	89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89 89
]]
local COLUMNS, LOWEST = 72, -60
local radii = {}

for value in HEAD:gmatch("%d+") do
	radii[#radii + 1] = tonumber(value) / 1000
end

local ROWS = #radii / COLUMNS
-- cells of the strand texture
local CELLS = 8
local DENSE, THIN, LOOSE, SCALP = 0, 4, 6, 7

local function clamp(x, low, high)
	return x < low and low or x > high and high or x
end

local function smoothstep(low, high, x)
	x = clamp((x - low) / (high - low), 0, 1)
	return x * x * (3 - 2 * x)
end

local function lerp(a, b, t)
	return a + (b - a) * t
end

local function bump(x, center, width)
	x = (x - center) / width
	return exp(-x * x)
end

local function add(a, b, s)
	return {a[1] + b[1] * s, a[2] + b[2] * s, a[3] + b[3] * s}
end

local function dot(a, b)
	return a[1] * b[1] + a[2] * b[2] + a[3] * b[3]
end

local function cross(a, b)
	return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]}
end

local function normalize(a)
	local length = max(sqrt(dot(a, a)), 1e-9)
	return {a[1] / length, a[2] / length, a[3] / length}
end

local function mix(a, b, t)
	return {lerp(a[1], b[1], t), lerp(a[2], b[2], t), lerp(a[3], b[3], t)}
end

local function catmull(a, b, c, d, t)
	return 0.5 * (
			2 * b + (
				c - a
			) * t + (
				2 * a - 5 * b + 4 * c - d
			) * t * t + (
				3 * b - a - 3 * c + d
			) * t * t * t
		)
end

-- the point at `t` (0 to 1) of a smooth curve through `points`
local function curve(points, t)
	local count = #points
	t = clamp(t, 0, 1) * (count - 1)
	local i = min(floor(t), count - 2)
	t = t - i
	local a, b, c, d = points[max(i, 1)], points[i + 1], points[i + 2], points[min(i + 3, count)]
	return {
		catmull(a[1], b[1], c[1], d[1], t),
		catmull(a[2], b[2], c[2], d[2], t),
		catmull(a[3], b[3], c[3], d[3], t),
	}
end

local function get_head_radius(d)
	local column = (math.deg(math.atan2(d[1], -d[3])) % 360) / 5
	local row = clamp((math.deg(math.asin(clamp(d[2], -1, 1))) - LOWEST) / 5, 0, ROWS - 1.001)
	local r, c = floor(row), floor(column)
	local fr, fc = row - r, column - c
	local c1 = (c + 1) % COLUMNS
	c = c % COLUMNS
	local a, b = r * COLUMNS + 1, (r + 1) * COLUMNS + 1
	return lerp(lerp(radii[a + c], radii[a + c1], fc), lerp(radii[b + c], radii[b + c1], fc), fr)
end

hair.Skulls.hair_bun = skull.New(CENTER, {0.0016, 0.0424, -0.0789}, function(x, y, z)
	return get_head_radius{x, y, z}
end)

-- moves a point onto the head, `height` above it. With `free` only when it is below that
local function rest(p, height, free)
	local d = add(p, CENTER, -1)
	local length = sqrt(dot(d, d))
	d = {d[1] / length, d[2] / length, d[3] / length}
	local radius = get_head_radius(d) + height

	if free then radius = max(radius, length) end

	return add(CENTER, d, radius), d
end

-- how the hair is combed, in millimeters: curves from the parting or the hairline to the bun, from the first to the
-- last of a side
local RIGHT = {
	{
		{19, 98, -80},
		{40, 72, -77},
		{57, 44, -56},
		{66, 30, -18},
		{62, 32, 18},
		{36, 26, 52},
	},
	{
		{21, 118, -72},
		{42, 100, -64},
		{60, 74, -38},
		{68, 54, -4},
		{60, 42, 28},
		{38, 36, 56},
	},
	{
		{21, 131, -48},
		{46, 114, -42},
		{62, 90, -20},
		{66, 70, 8},
		{56, 56, 36},
		{36, 52, 58},
	},
	{
		{21, 133, -14},
		{42, 122, -10},
		{56, 104, 6},
		{56, 84, 28},
		{44, 72, 46},
		{28, 66, 60},
	},
	{
		{20, 132, 18},
		{18, 126, 32},
		{13, 115, 46},
		{8, 102, 57},
		{4, 90, 62},
		{0, 80, 66},
	},
}
local LEFT = {
	{
		{19, 100, -82},
		{4, 91, -105},
		{-26, 71, -100},
		{-52, 45, -65},
		{-68, 34, -18},
		{-62, 27, 20},
		{-36, 24, 52},
	},
	{
		{21, 118, -72},
		{-4, 112, -84},
		{-36, 88, -76},
		{-58, 62, -48},
		{-68, 50, -8},
		{-60, 40, 28},
		{-38, 36, 56},
	},
	{
		{21, 131, -48},
		{-8, 126, -52},
		{-38, 108, -46},
		{-58, 84, -24},
		{-66, 68, 8},
		{-56, 56, 36},
		{-36, 52, 58},
	},
	{
		{21, 133, -14},
		{-4, 131, -14},
		{-32, 120, -6},
		{-52, 102, 10},
		{-54, 84, 30},
		{-44, 72, 46},
		{-28, 66, 60},
	},
	{
		{21, 132, 18},
		{19, 128, 26},
		{15, 120, 38},
		{11, 110, 49},
		{7, 99, 57},
		{4, 89, 62},
		{2, 80, 66},
	},
}
local NAPE = {
	{{62, 27, -2}, {62, 25, 12}, {56, 22, 28}, {48, 22, 40}, {38, 24, 50}},
	{{55, 0, 8}, {55, 3, 24}, {50, 8, 38}, {42, 12, 48}, {32, 18, 54}},
	{{30, -21, 32}, {33, -17, 44}, {30, -8, 54}, {26, 2, 60}, {20, 12, 62}},
	{{0, -25, 40}, {0, -20, 54}, {0, -9, 63}, {0, 2, 66}, {0, 12, 66}},
	{{-30, -21, 32}, {-33, -17, 44}, {-30, -8, 54}, {-26, 2, 60}, {-20, 12, 62}},
	{{-55, 0, 8}, {-55, 3, 24}, {-50, 8, 38}, {-42, 12, 48}, {-32, 18, 54}},
	{{-62, 27, -2}, {-62, 25, 12}, {-56, 22, 28}, {-48, 22, 40}, {-38, 24, 50}},
}

for _, side in ipairs{RIGHT, LEFT, NAPE} do
	for _, points in ipairs(side) do
		for i, p in ipairs(points) do
			points[i] = {p[1] / 1000, p[2] / 1000, p[3] / 1000}
		end
	end
end

local function comb(side, across, along)
	local points = {}

	for i, line in ipairs(side) do
		points[i] = curve(line, along)
	end

	return curve(points, across)
end

-- the bun: a flattened ball behind the head around the hair clip, with AXIS its way out and UP the top of its face
local BUN = {0, 0.050, 0.080}
local AXIS = normalize{0, 0.22, 1}
local SIDE = {1, 0, 0}
local UP = cross(AXIS, SIDE)
local BUN_RADIUS, BUN_DEPTH = 0.049, 0.043

local function get_on_bun(angle, from_axis, height)
	local s, c = sin(from_axis), cos(from_axis)
	local x, y, z = cos(angle) * s, sin(angle) * s, c
	local n = {}
	local p = {}

	for i = 1, 3 do
		p[i] = BUN[i] + (
				SIDE[i] * x + UP[i] * y
			) * BUN_RADIUS + AXIS[i] * z * BUN_DEPTH
		n[i] = (SIDE[i] * x + UP[i] * y) / BUN_RADIUS + AXIS[i] * z / BUN_DEPTH
	end

	n = normalize(n)
	return add(p, n, height), n
end

local function on_bun_face(x, y, z)
	return {
		BUN[1] + SIDE[1] * x + UP[1] * y + AXIS[1] * z,
		BUN[2] + SIDE[2] * x + UP[2] * y + AXIS[2] * z,
		BUN[3] + SIDE[3] * x + UP[3] * y + AXIS[3] * z,
	}
end

-- the cards of a lock, from the inside out. `side` and `width` are in widths of the lock, `height` in thicknesses
local LOCK = {
	{
		cell = DENSE,
		cells = 4,
		side = 0,
		width = 1.15,
		height = 0,
		tone = 0.5,
		edge = 0.35,
		loose = 0,
	},
	{
		cell = DENSE,
		cells = 4,
		side = -0.24,
		width = 0.75,
		height = 0.35,
		tone = 0.8,
		edge = 0.3,
		loose = 0.4,
	},
	{
		cell = DENSE,
		cells = 4,
		side = 0.24,
		width = 0.75,
		height = 0.45,
		tone = 0.84,
		edge = 0.3,
		loose = 0.4,
	},
	{
		cell = DENSE,
		cells = 4,
		side = 0,
		width = 0.8,
		height = 0.7,
		tone = 1,
		edge = 0.3,
		loose = 0.4,
	},
	{
		cell = THIN,
		cells = 2,
		side = 0.1,
		width = 1.2,
		height = 0.85,
		tone = 1,
		edge = 0,
		loose = 0.8,
	},
}
local WISP = {
	{
		cell = DENSE,
		cells = 4,
		side = 0,
		width = 0.8,
		height = 0,
		tone = 0.85,
		edge = 0.3,
		loose = 0.3,
	},
	{
		cell = DENSE,
		cells = 4,
		side = 0.1,
		width = 0.55,
		height = 0.4,
		tone = 1,
		edge = 0.2,
		loose = 0.5,
	},
	{
		cell = THIN,
		cells = 2,
		side = 0,
		width = 1.3,
		height = 0.5,
		tone = 1,
		edge = 0,
		loose = 1.2,
	},
}
local STRAND = {
	{
		cell = THIN,
		cells = 2,
		side = 0,
		width = 1,
		height = 0,
		tone = 1,
		edge = 0,
		loose = 0.5,
	},
}
local FLYAWAY = {
	{
		cell = LOOSE,
		cells = 1,
		side = 0,
		width = 1,
		height = 0,
		tone = 1,
		edge = 0,
		loose = 1,
	},
}
-- what the brown of the texture is multiplied by: most of the hair and the sunlit streaks in it
local BROWN = {0.42, 0.38, 0.38}
local STREAK = {0.95, 0.95, 0.85}

local function pulled(t)
	return lerp(0.55, 1, smoothstep(0, 0.3, t)) * lerp(1, 0.7, smoothstep(0.6, 1, t))
end

local function pointed(t)
	return lerp(0.5, 1, smoothstep(0, 0.25, t)) * (1 - 0.88 * smoothstep(0.4, 1, t))
end

local function swept(t)
	return lerp(0.12, 1, smoothstep(0, 0.35, t)) * (1 - 0.88 * smoothstep(0.45, 1, t))
end

local function rooted(t)
	return lerp(0.2, 1, smoothstep(0, 0.4, t))
end

local function tapered(t)
	return 1 - 0.85 * t
end

local function even()
	return 1
end

hair.AddMaterial(
	"chestnut",
	{
		textures = (function()
			local config = {
				color = {0.54, 0.265, 0.13},
				color_root = {0.4, 0.185, 0.095},
				depth = 0.62,
				roughness = 0.44,
			}
			return {
				albedo = {"hair_strands", config},
				normal = {"hair_strands", config},
				roughness = {"hair_strands", config},
			}
		end)(),
		material = hair.GetMaterialConfig{
			StrandScatter = 0.7,
			TransmissionColor = Color(1, 0.7, 0.45, 1),
		},
	}
)

local function add_ornament_material(name, material)
	hair.AddMaterial(name, {textures = {}, material = material})
end

add_ornament_material(
	"ornament_gold",
	{
		ColorMultiplier = Color(1, 0.7, 0.3, 1),
		MetallicMultiplier = 1,
		RoughnessMultiplier = 0.27,
		DoubleSided = true,
	}
)
add_ornament_material(
	"ornament_lacquer",
	{
		ColorMultiplier = Color(0.012, 0.016, 0.045, 1),
		MetallicMultiplier = 0,
		RoughnessMultiplier = 0.12,
	}
)
add_ornament_material(
	"ornament_enamel",
	{
		MetallicMultiplier = 0,
		RoughnessMultiplier = 0.3,
		SpecularMultiplier = 0.7,
		DoubleSided = true,
		VertexTint = true,
	}
)
add_ornament_material(
	"ornament_jewel",
	{
		ColorMultiplier = Color(0.012, 0.3, 0.36, 1),
		MetallicMultiplier = 0,
		RoughnessMultiplier = 0.06,
		AlbedoAlphaIsEmissive = true,
		EmissiveMultiplier = Color(1, 1, 1, 0.35),
		EmitsLight = false,
	}
)

-- the ornaments: `meshes` has a builder for gold, lacquer, enamel and jewel
local function add_ball(mesh, center, radius, sides)
	local first = mesh:GetVertexCount()
	local profile = {}
	sides = sides or 12

	for i = 0, sides / 2 do
		local a = i / (sides / 2) * pi
		profile[i + 1] = {sin(a) * radius, -cos(a) * radius}
	end

	mesh:Lathe(profile, sides, 0.1)
	mesh:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, center)
end

local function add_tube(mesh, points, radius, sides)
	local out = {}

	for i, p in ipairs(points) do
		out[i] = {
			p[1],
			p[2],
			p[3],
			type(radius) == "function" and
			radius((i - 1) / (#points - 1)) or
			radius,
		}
	end

	mesh:Tube(out, {sides = sides or 6, cap = true})
end

-- a flower facing `axis`, with rings of enamel petals rimmed with gold around a jewel
local function add_flower(meshes, center, axis, size, rng)
	local side = normalize(cross({0.13, 1, 0.21}, axis))
	local up = cross(axis, side)

	local function place(x, y, z)
		return {
			center[1] + (
				side[1] * x + up[1] * y + axis[1] * z
			) * size,
			center[2] + (
				side[2] * x + up[2] * y + axis[2] * z
			) * size,
			center[3] + (
				side[3] * x + up[3] * y + axis[3] * z
			) * size,
		}
	end

	for ring, info in ipairs{
		{count = 8, length = 1, width = 0.36, lift = 0.15, curl = 0.28, base = 0},
		{count = 8, length = 0.8, width = 0.31, lift = 0.5, curl = 0.2, base = 0.05},
		{count = 6, length = 0.55, width = 0.25, lift = 1.05, curl = 0.05, base = 0.1},
	} do
		for i = 0, info.count - 1 do
			local angle = (i + ring * 0.5) / info.count * pi * 2 + rng:Range(-0.05, 0.05)
			local lift = info.lift + rng:Range(-0.06, 0.06)
			local ca, sa = cos(angle), sin(angle)

			local function petal(s, t)
				local x = s * 2 - 1
				local along = 0.08 + t * info.length
				-- a lotus petal: narrow at the base, wide past the middle, with a drawn out tip
				local w = info.width * sin(pi * min(t ^ 0.75, 1)) ^ 0.72 * (
						1 - 0.35 * smoothstep(0.75, 1, t)
					)
				local out = along * cos(lift * (1 - 0.25 * t)) - 0.02
				local height = info.base + along * sin(lift) - info.curl * t * t * info.length + x * x * w * 0.7
				local across = x * w
				return place(ca * out - sa * across, sa * out + ca * across, height)
			end

			meshes.enamel:Patch(
				8,
				14,
				function(s, t)
					local p = petal(s, t)
					return p[1], p[2], p[3], s, t
				end,
				function(s, t)
					local x = abs(s * 2 - 1)
					local k = smoothstep(0, 0.6, t + 0.12 * x)
					local vein = 1 - 0.25 * bump(x, 0, 0.12)
					return lerp(0.35, 0.004, k) * vein,
					lerp(0.6, 0.022, k) * vein,
					lerp(0.75, 0.22, k) * vein
				end
			)

			local rim = {}

			for j = 0, 18 do
				rim[#rim + 1] = petal(0, 0.12 + j / 18 * 0.875)
			end

			for j = 18, 0, -1 do
				rim[#rim + 1] = petal(1, 0.12 + j / 18 * 0.875)
			end

			add_tube(meshes.gold, rim, 0.016 * size, 5)
		end
	end

	add_ball(meshes.jewel, place(0, 0, 0.3), 0.17 * size, 14)

	for i = 0, 13 do
		local angle = i / 14 * pi * 2
		local ca, sa = cos(angle), sin(angle)
		add_tube(
			meshes.gold,
			{
				place(ca * 0.12, sa * 0.12, 0.1),
				place(ca * 0.22, sa * 0.22, 0.32),
				place(ca * 0.27, sa * 0.27, 0.5),
			},
			0.011 * size,
			4
		)
		add_ball(meshes.gold, place(ca * 0.27, sa * 0.27, 0.52), 0.032 * size, 6)
	end

	add_tube(meshes.gold, {place(0, 0, -0.25), place(0, 0, 0.2)}, 0.14 * size, 10)
end

-- a crescent open to `up`, thick in the middle and pointed at the horns, holding a jewel
local function add_moon(meshes, center, side, up, radius)
	local points = {}

	for i = 0, 28 do
		local a = lerp(-0.80, 0.80, i / 28) * pi
		points[i + 1] = add(add(center, side, sin(a) * radius), up, -cos(a) * radius)
	end

	add_tube(
		meshes.gold,
		points,
		function(t)
			return radius * (0.035 + 0.2 * sin(pi * t) ^ 1.4)
		end,
		10
	)

	local jewel = add(center, up, radius * 0.12)
	add_ball(meshes.jewel, jewel, radius * 0.42, 16)

	for _, a in ipairs{-1, 0, 1} do
		local d = add({side[1] * sin(a), side[2] * sin(a), side[3] * sin(a)}, up, -cos(a))
		add_tube(
			meshes.gold,
			{add(jewel, d, radius * 0.38), add(center, d, radius * 0.98)},
			radius * 0.045,
			5
		)
	end
end

-- a jewel in gold flames that rise along `up`
local function add_flame(meshes, center, side, up, radius)
	local front = cross(side, up)
	add_ball(meshes.jewel, center, radius * 0.55, 16)

	for i = 0, 4 do
		local angle = i / 5 * pi * 2 + 0.3
		local out = add(
			{side[1] * cos(angle), side[2] * cos(angle), side[3] * cos(angle)},
			front,
			sin(angle)
		)
		local turn = cross(up, out)
		local points = {}

		for j = 0, 14 do
			local t = j / 14
			local p = add(center, up, radius * (-0.75 + 2.6 * t))
			p = add(p, out, radius * 0.72 * sin(pi * min(t * 1.15, 1)) ^ 0.8)
			points[j + 1] = add(p, turn, radius * 0.35 * sin(t * 5))
		end

		add_tube(
			meshes.gold,
			points,
			function(t)
				return radius * (0.02 + 0.13 * sin(pi * min(t * 0.9 + 0.1, 1)))
			end,
			6
		)
	end
end

-- a pin of lacquered wood through the bun, from its point to its head
local function add_pin(meshes, from, to)
	local direction = normalize(add(to, from, -1))
	local points = {}

	for i = 0, 10 do
		points[i + 1] = mix(from, to, i / 10)
	end

	add_tube(
		meshes.lacquer,
		points,
		function(t)
			return lerp(0.0009, 0.0027, smoothstep(0, 0.35, t))
		end,
		10
	)

	local length = sqrt(dot(add(to, from, -1), add(to, from, -1)))

	for _, ring in ipairs{{0, 0.0038, 0.004}, {-0.007, 0.0033, 0.0014}, {-0.011, 0.0033, 0.0014}} do
		local a = add(from, direction, length + ring[1] - ring[3])
		add_tube(meshes.gold, {a, add(a, direction, ring[3] * 2)}, ring[2], 12)
	end

	return direction
end

-- a hanging chain with small enamel leaves and a drop at its end
local function add_chain(meshes, from, out, length)
	local side = normalize(cross(out, {0, 1, 0}))
	local links = floor(length / 0.0042)

	for i = 0, links - 1 do
		local p = add(add(from, {0, -1, 0}, i * 0.0042 + 0.002), out, 0.002 * sin(i / links * pi))
		local across = i % 2 == 0 and side or out
		local ring = {}

		for j = 0, 8 do
			local a = j / 8 * pi * 2
			ring[j + 1] = add(add(p, across, cos(a) * 0.0014), {0, 1, 0}, sin(a) * 0.0026)
		end

		add_tube(meshes.gold, ring, 0.00042, 4)

		if i % 4 == 3 then
			for _, s in ipairs{-1, 1} do
				meshes.enamel:Patch(
					4,
					4,
					function(u, t)
						local x = (u * 2 - 1) * 0.0026 * sin(pi * (0.04 + 0.96 * t) ^ 0.7)
						local q = add(add(p, side, s * (0.001 + t * 0.0062)), {0, 1, 0}, -t * 0.0052 + x * 0.6)
						q = add(q, out, 0.001 + x * 0.8)
						return q[1], q[2], q[3], u, t
					end,
					function(_, t)
						return lerp(0.3, 0.004, t), lerp(0.5, 0.025, t), lerp(0.65, 0.22, t)
					end
				)
			end
		end
	end

	local tip = add(from, {0, -1, 0}, links * 0.0042 + 0.004)
	local first = meshes.jewel:GetVertexCount()
	meshes.jewel:Lathe(
		{
			{0, -0.0062},
			{0.0022, -0.0052},
			{0.0032, -0.003},
			{0.0026, 0},
			{0.0012, 0.0032},
			{0, 0.0048},
		},
		12,
		0.1
	)
	meshes.jewel:Transform(first, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, tip)
	add_ball(meshes.gold, add(tip, {0, 1, 0}, 0.0046), 0.0015, 8)
end

hair.AddGenerator(
	"hair_bun",
	{
		category = "mossman",
		defaults = {
			volume = 0.0014,
			width = 0.021,
			thickness = 0.0028,
			ornaments = true,
			wisps = true,
			-- how many triangles a lock has along and across it
			detail = 1,
			material = "chestnut",
		},
		build = function(config, record)
			local rng = Random.New(config.seed)
			local mesh = MeshBuilder.New()
			local strands = rng:Fork("strands")
			local W, T = config.width, config.thickness

			local function quad(a, b, c, d, n)
				mesh:OrientedTriangle(a, b, c, n[1], n[2], n[3])
				mesh:OrientedTriangle(a, c, d, n[1], n[2], n[3])
			end

			-- `path(t)` gives a point and the way out of the hair there
			local function get_frames(path, steps)
				local rows = {}

				for i = 0, steps do
					local p, o = path(i / steps)
					rows[i] = {p = p, o = o}
				end

				for i = 0, steps do
					local row = rows[i]
					local t = normalize(add(rows[min(i + 1, steps)].p, rows[max(i - 1, 0)].p, -1))
					row.o = normalize(add(row.o, t, -dot(row.o, t)))
					row.w = cross(t, row.o)
				end

				return rows
			end

			local function get_tint(streak)
				local k = strands:Range(0.72, 1.16)
				local tint = mix(BROWN, STREAK, streak or 0)
				return {tint[1] * k, tint[2] * k, tint[3] * k}
			end

			local function add_lock(path, width, thickness, options)
				local steps = max(math.floor((options.steps or 20) * config.detail), 4)
				local rows = get_frames(path, steps)
				local shape = options.shape or pulled
				local dome = options.dome or 0.55
				local tint = get_tint(options.streak)
				local v0, v1 = options.v0 or 0, options.v1 or 1
				local across = options.across or config.detail < 0.75 and 2 or 4

				for _, card in ipairs(options.cards or LOCK) do
					local cell = card.cell + strands:Int(0, card.cells - 1)
					local flip = strands:Sign()
					local lateral = (card.side + strands:Range(-0.12, 0.12)) * width
					local spread = strands:Range(-0.3, 0.3) * width * card.loose * (options.spread or 1)
					local rise = strands:Range(0, 0.6) * thickness * card.loose * (options.spread or 1)
					local tone = card.tone * strands:Range(0.93, 1)
					local previous
					local strip = record and
						{
							cell = not options.is_loose and card.cell < 4 and 8 or cell,
							is_fixed = not options.is_loose,
							is_wound = steps > 30,
							tone = (options.streak or 0) * 0.35,
						}

					for i = 0, steps do
						local t = i / steps
						local row = rows[i]
						local p, w, o = row.p, row.w, row.o
						local size = shape(t)
						local half = width * 0.5 * card.width * size
						local offset = lateral * size + spread * t * t
						local up = thickness * card.height * size + rise * t * t
						local current = {}

						for j = 0, across do
							local x = j / across * 2 - 1
							local shade = tone * (1 - card.edge * x * x)
							mesh:SetColor(min(tint[1] * shade, 1), min(tint[2] * shade, 1), min(tint[3] * shade, 1))
							local s = offset + half * x
							local h = up + thickness * dome * size * (1 - x * x)
							local bend = x * 0.55 + card.side * 0.5
							current[j] = mesh:Vertex(
								p[1] + w[1] * s + o[1] * h,
								p[2] + w[2] * s + o[2] * h,
								p[3] + w[3] * s + o[3] * h,
								o[1] + w[1] * bend,
								o[2] + w[2] * bend,
								o[3] + w[3] * bend,
								(cell + 0.5 + flip * 0.49 * x) / CELLS,
								lerp(v0, v1, t)
							)
						end

						if previous then
							for j = 0, across - 1 do
								quad(previous[j], previous[j + 1], current[j + 1], current[j], o)
							end
						end

						if strip then
							strip[i + 1] = strips.GetRow(mesh, current[0], current[across / 2], current[across], t)
						end

						previous = current
					end

					if strip then record[#record + 1] = strip end
				end
			end

			-- a closed roll of hair for `path` to run through, oval across. Its texture runs back and forth
			-- between the ends of the closed strands
			local function add_roll(path, width, thickness, options)
				local steps, sides = options.steps or 40, options.sides or 12
				local rows = get_frames(path, steps)
				local shape = options.shape or even
				local tint = get_tint(options.streak)
				local tone = options.tone or 0.8
				local length = 0
				local previous
				local columns = {}

				for j = 0, sides do
					columns[j] = {}
				end

				for i = 0, steps do
					local row = rows[i]
					local p, w, o = row.p, row.w, row.o

					if i > 0 then
						local d = add(p, rows[i - 1].p, -1)
						length = length + sqrt(dot(d, d))
					end

					local size = shape(i / steps)
					local v = 0.2 + 0.55 * abs((length / 0.1 + 1) % 2 - 1)
					local current = {}

					for j = 0, sides do
						local a = j / sides * pi * 2
						local c, s = cos(a), sin(a)
						local shade = tone * lerp(0.45, 1, smoothstep(-0.3, 0.9, s))
						mesh:SetColor(tint[1] * shade, tint[2] * shade, tint[3] * shade)
						local n = normalize{
							w[1] * c / width + o[1] * s / thickness,
							w[2] * c / width + o[2] * s / thickness,
							w[3] * c / width + o[3] * s / thickness,
						}
						local x, y = c * width * 0.5 * size, s * thickness * 0.5 * size
						current[j] = mesh:Vertex(
							p[1] + w[1] * x + o[1] * y,
							p[2] + w[2] * x + o[2] * y,
							p[3] + w[3] * x + o[3] * y,
							n[1],
							n[2],
							n[3],
							(SCALP + 0.03 + 0.94 * abs((j / sides * 2) % 2 - 1)) / CELLS,
							v
						)
					end

					if previous then
						for j = 0, sides - 1 do
							local a = (j + 0.5) / sides * pi * 2
							local c, s = cos(a), sin(a)
							quad(
								previous[j],
								previous[j + 1],
								current[j + 1],
								current[j],
								{w[1] * c + o[1] * s, w[2] * c + o[2] * s, w[3] * c + o[3] * s}
							)
						end
					end

					for j = 0, sides do
						columns[j][i] = current[j]
					end

					previous = current
				end

				if record then
					strips.AddSheet(
						record,
						mesh,
						columns,
						sides,
						0,
						steps,
						{tone = (options.streak or 0) * 0.35, is_wound = true}
					)
				end
			end

			-- how high the combed hair stands over her own
			-- (less at the edge over the face, which would hide the eyes)
			local function get_height(across, along, lift)
				local edge = lerp(0.2, 1, smoothstep(0, 0.35, across))
				return 0.0013 + (
						config.volume + (
							lift or
							0
						)
					) * edge * smoothstep(0, 0.28, along) * lerp(1, 0.55, smoothstep(0.55, 1, along))
			end

			-- the closed hair under the locks
			local function add_sheet(side, columns, rows, volume)
				local tint = BROWN
				local previous
				local sheet = {}

				for i = 0, columns do
					local across = i / columns
					local current = {}

					for j = 0, rows do
						local along = j / rows
						local p, d = rest(
							comb(side, across, along),
							volume and
								0.0012 + volume * smoothstep(0, 0.2, along)
								or
								get_height(across, along) * 0.75
						)
						local shade = 0.62 * lerp(0.75, 1, smoothstep(0, 0.2, along))
						mesh:SetColor(tint[1] * shade, tint[2] * shade, tint[3] * shade)
						current[j] = mesh:Vertex(
							p[1],
							p[2],
							p[3],
							d[1],
							d[2],
							d[3],
							(SCALP + 0.02 + 0.96 * abs((i / 5) % 2 - 1)) / CELLS,
							0.035 + along * 0.8
						)
						current.d = d
					end

					if previous then
						for j = 0, rows - 1 do
							local _, d = rest(comb(side, across, j / rows), 0)
							quad(previous[j], previous[j + 1], current[j + 1], current[j], d)
						end
					end

					previous, sheet[i] = current, current
				end

				if record then strips.AddSheet(record, mesh, sheet, columns, 0, rows) end
			end

			add_sheet(RIGHT, 40, 28)
			add_sheet(LEFT, 50, 32)
			add_sheet(NAPE, 40, 16, 0.0015)

			-- from the edge over the face and the ears back in to the skin, so that one does not look in under the hair
			for _, side in ipairs{RIGHT, LEFT} do
				local previous

				for j = 0, 40 do
					local along = j / 40
					local current = {}
					local edge = rest(comb(side, 0, along), get_height(0, along) * 0.75)

					for k = 0, 5 do
						local inward = k / 5
						local p = rest(
							comb(side, 0.07 * sin(inward * pi * 0.5), along),
							lerp(get_height(0, along) * 0.75, -0.02, inward ^ 1.5)
						)
						local n = normalize(add(edge, rest(comb(side, 0.12, along), 0), -1))
						local shade = lerp(0.55, 0.3, inward)
						mesh:SetColor(BROWN[1] * shade, BROWN[2] * shade, BROWN[3] * shade)
						current[k] = mesh:Vertex(
							p[1],
							p[2],
							p[3],
							n[1],
							n[2],
							n[3],
							(SCALP + 0.05 + 0.4 * inward) / CELLS,
							0.15 + along * 0.65
						)
						current.n = n
					end

					if previous then
						for k = 0, 4 do
							quad(previous[k], previous[k + 1], current[k + 1], current[k], current.n)
						end
					end

					previous = current
				end
			end

			local function get_combed(side, across, drift, lift, from, to)
				return function(t)
					local along = lerp(from or 0, to or 1, t)
					local k = clamp(across + drift * sin(along * pi), 0, 1)
					return rest(comb(side, k, along), get_height(k, along, lift))
				end
			end

			-- the hair from the parting and the forehead back to the bun, in overlapping locks
			for index, side in ipairs{RIGHT, LEFT} do
				local combed = rng:Fork("combed" .. index)
				local count = index == 1 and 13 or 15

				for i = 0, count - 1 do
					local big = i % 3 == 1
					add_lock(
						get_combed(
							side,
							lerp(0.045, 1, i / (count - 1)),
							combed:Range(-0.02, 0.02),
							big and 0.0014 or combed:Range(-0.0006, 0.0006)
						),
						W * (big and combed:Range(1.15, 1.35) or combed:Range(0.85, 1.05)),
						T * (big and 1.15 or 0.85),
						{steps = 26, v1 = 0.8, streak = combed:Range(0, 0.12)}
					)
				end

				for _ = 1, 44 do
					local from = combed:Range(0, 0.25)
					add_lock(
						get_combed(
							side,
							combed:Range(0, 1),
							combed:Range(-0.04, 0.04),
							0.0026 + combed:Range(0, 0.0014),
							from,
							1
						),
						W * combed:Range(0.3, 0.65),
						0.0015,
						{steps = 20, cards = STRAND, v1 = 0.85, streak = combed:Range(0, 1) ^ 2 * 0.9}
					)
				end

				for i = 0, 30 do
					local across = i / 30
					add_lock(
						get_combed(side, across, 0, -0.0015, 0, 0.3),
						0.011,
						0.0015,
						{steps = 8, cards = STRAND, v0 = 0.05, streak = combed:Range(0, 0.2)}
					)
				end
			end

			local nape = rng:Fork("nape")

			for i = 0, 14 do
				local across = i / 14

				add_lock(
					function(t)
						return rest(comb(NAPE, across, t), 0.0002 + 0.0035 * smoothstep(0, 0.4, t))
					end,
					W * nape:Range(0.7, 0.95),
					T * 0.55,
					{steps = 14, v1 = 0.75, shape = rooted, streak = nape:Range(0, 0.1)}
				)
			end

			for i = 0, 40 do
				local across = clamp(i / 40 + nape:Range(-0.012, 0.012), 0, 1)
				local from = nape:Range(0, 0.06)

				add_lock(
					function(t)
						return rest(comb(NAPE, across, from + t * 0.6), 0.0004 + 0.002 * t)
					end,
					nape:Range(0.007, 0.011),
					0.001,
					{steps = 8, cards = STRAND, streak = nape:Range(0, 0.15)}
				)
			end

			-- the fringe swept over the forehead, in layers that end in points at the temple
			local fringe = rng:Fork("fringe")

			for _, lock in ipairs{
				{
					1.2,
					1,
					0.003,
					{
						{20, 116, -73},
						{6, 106, -98},
						{-20, 86, -107},
						{-44, 60, -87},
						{-61, 42, -50},
						{-68, 32, -16},
					},
				},
				{
					1.1,
					1.1,
					0.006,
					{
						{21, 124, -64},
						{2, 116, -90},
						{-26, 97, -100},
						{-50, 72, -76},
						{-65, 53, -38},
						{-71, 42, -4},
					},
				},
				{
					0.55,
					0.8,
					0.005,
					{
						{20, 110, -78},
						{10, 102, -98},
						{-8, 86, -108},
						{-28, 68, -102},
						{-46, 50, -84},
						{-59, 40, -62},
					},
				},
				{
					0.4,
					0.6,
					0.008,
					{
						{21, 118, -72},
						{12, 110, -96},
						{-2, 95, -109},
						{-20, 79, -107},
						{-38, 63, -93},
						{-54, 53, -72},
					},
				},
				{
					0.85,
					0.9,
					0.006,
					{
						{22, 118, -70},
						{36, 102, -76},
						{50, 78, -64},
						{58, 56, -42},
						{64, 42, -16},
						{66, 34, 6},
					},
				},
			} do
				for _, p in ipairs(lock[4]) do
					p[1], p[2], p[3] = p[1] / 1000, p[2] / 1000, p[3] / 1000
				end

				add_lock(
					function(t)
						return rest(
							curve(lock[4], t),
							-0.002 + 0.004 * smoothstep(0, 0.12, t) + lock[3] * 0.45 * sin(pi * min(t * 0.8 + 0.05, 1))
						)
					end,
					W * lock[1],
					T * lock[2],
					{steps = 26, shape = swept, streak = fringe:Range(0.12, 0.35)}
				)
			end

			-- the strands left out in front of the ears
			local function add_wisp(points, width, streak, cards)
				for _, p in ipairs(points) do
					p[1], p[2], p[3] = p[1] / 1000, p[2] / 1000, p[3] / 1000
				end

				add_lock(
					function(t)
						local p, d = rest(curve(points, t), 0.0035, true)
						return p, d
					end,
					width,
					width * 0.35,
					{
						steps = 24,
						shape = pointed,
						cards = cards or WISP,
						streak = streak,
						is_loose = true,
					}
				)
			end

			if config.wisps then
				add_wisp(
					{
						{34, 100, -70},
						{50, 74, -68},
						{63, 46, -62},
						{67, 18, -56},
						{61, -10, -55},
						{56, -34, -61},
						{60, -54, -68},
						{69, -62, -66},
					},
					0.0095,
					0.25
				)
				add_wisp(
					{
						{38, 96, -66},
						{54, 70, -63},
						{67, 42, -54},
						{71, 16, -47},
						{67, -6, -46},
						{62, -22, -50},
						{65, -36, -54},
					},
					0.006,
					0.5
				)
				add_wisp(
					{
						{40, 92, -72},
						{54, 64, -68},
						{64, 38, -62},
						{64, 14, -61},
						{58, -8, -62},
						{56, -24, -66},
					},
					0.004,
					0.7,
					STRAND
				)
				add_wisp(
					{
						{-30, 84, -98},
						{-50, 58, -80},
						{-65, 34, -66},
						{-70, 8, -58},
						{-63, -18, -57},
						{-57, -40, -63},
						{-61, -58, -69},
						{-70, -66, -66},
					},
					0.0105,
					0.3
				)
				add_wisp(
					{
						{-38, 78, -86},
						{-56, 54, -70},
						{-70, 28, -56},
						{-74, 4, -49},
						{-69, -14, -49},
						{-64, -28, -53},
						{-68, -42, -56},
					},
					0.006,
					0.55
				)
				add_wisp(
					{
						{-36, 76, -92},
						{-54, 48, -76},
						{-66, 26, -66},
						{-66, 2, -63},
						{-59, -18, -64},
						{-58, -32, -68},
					},
					0.004,
					0.75,
					STRAND
				)
				-- at the nape
				add_wisp({{34, -14, 34}, {38, -24, 38}, {36, -34, 38}, {30, -42, 36}}, 0.007, 0.1)
				add_wisp({{-26, -18, 38}, {-30, -28, 44}, {-28, -38, 44}, {-34, -46, 42}}, 0.007, 0.1)
			end

			-- the bun: a dark core, three rolls that coil into its middle and a braid around its foot
			local bun = rng:Fork("bun")

			do
				local tint = BROWN
				local previous

				for i = 0, 14 do
					local current = {}

					for j = 0, 32 do
						local p, n = get_on_bun(j / 32 * pi * 2, i / 14 * pi * 0.72, 0)
						mesh:SetColor(tint[1] * 0.45, tint[2] * 0.45, tint[3] * 0.45)
						current[j] = mesh:Vertex(
							p[1],
							p[2],
							p[3],
							n[1],
							n[2],
							n[3],
							(SCALP + 0.03 + 0.94 * abs((j / 4) % 2 - 1)) / CELLS,
							0.2 + 0.55 * i / 14
						)
					end

					if previous then
						for j = 0, 31 do
							local _, n = get_on_bun((j + 0.5) / 32 * pi * 2, (i - 0.5) / 14 * pi * 0.72, 0)
							quad(previous[j], previous[j + 1], current[j + 1], current[j], n)
						end
					end

					previous = current
				end
			end

			for arm = 0, 2 do
				local start = arm / 3 * pi * 2 + 0.5
				local turns = 1.05 * pi * 2

				local function coil(shift, height)
					return function(t)
						local from_axis = lerp(1.95, 0.1, t ^ 0.85) + shift * (1 - 0.6 * t)
						return get_on_bun(start + t * turns, max(from_axis, 0.03), height)
					end
				end

				local function shape(t)
					return lerp(0.15, 1, smoothstep(0, 0.12, t)) * lerp(1, 0.5, smoothstep(0.35, 1, t))
				end

				add_roll(
					coil(0, 0.0005),
					0.031,
					0.017,
					{steps = 56, shape = shape, tone = 0.72, streak = 0.04 * arm}
				)

				for i = -2, 2 do
					add_lock(
						coil(i * 0.115, 0.0062 - abs(i) * 0.0016),
						0.0135,
						0.0035,
						{
							steps = 34,
							shape = shape,
							v0 = 0.12,
							v1 = 0.62,
							streak = bun:Range(0, 0.22),
							spread = 0.4,
						}
					)
				end

				for _ = 1, 5 do
					add_lock(
						coil(bun:Range(-0.26, 0.26), 0.0095),
						0.011,
						0.0015,
						{
							steps = 32,
							cards = STRAND,
							shape = shape,
							v0 = 0.1,
							v1 = 0.8,
							streak = bun:Range(0.3, 0.8),
							spread = 0.6,
						}
					)
				end
			end

			local RING = BUN_RADIUS + 0.006
			local CROSSINGS = 9

			for strand = 0, 2 do
				local function braid(t)
					local angle = t * pi * 2 + pi * 0.5
					local phase = t * CROSSINGS * pi * 2 / 1.5 + strand * pi * 2 / 3
					local out = {
						SIDE[1] * cos(angle) + UP[1] * sin(angle),
						SIDE[2] * cos(angle) + UP[2] * sin(angle),
						SIDE[3] * cos(angle) + UP[3] * sin(angle),
					}
					-- the braid faces out and back
					local face = normalize(add(out, AXIS, 0.55))
					local flat = normalize(add(AXIS, out, -0.55))
					local p = on_bun_face(0, 0, -0.012)
					p = add(p, out, RING)
					p = add(p, flat, sin(phase) * 0.0075)
					p = add(p, face, sin(phase * 2) * 0.0032)
					return p, normalize(add(face, flat, sin(phase) * 0.35))
				end

				add_roll(braid, 0.0135, 0.0088, {steps = 150, sides = 10, tone = 0.95, streak = 0.1})

				for i = -1, 1 do
					for part = 0, 3 do
						add_lock(
							function(t)
								local p, o = braid((part + t * 1.08) / 4)
								return add(p, o, 0.0036 - abs(i) * 0.0008), o
							end,
							0.0075,
							0.0014,
							{
								steps = 42,
								cards = WISP,
								shape = even,
								v0 = 0.14,
								v1 = 0.6,
								streak = bun:Range(0.05, 0.35),
								spread = 0.15,
								across = 2,
							}
						)
					end
				end
			end

			-- the ends that stick out over the bun, as they did over her clip
			for i = 0, 15 do
				local a = lerp(-0.85, 0.85, i / 15) + bun:Range(-0.1, 0.1)
				local reach = bun:Range(0.016, 0.046)
				local bend = bun:Range(-0.02, 0.02)
				local points = {
					on_bun_face(sin(a) * 0.022, 0.026, 0.024),
					on_bun_face(sin(a) * 0.038, 0.046, 0.026),
					on_bun_face(sin(a) * (0.042 + reach * 0.6), 0.050 + reach * 0.55, 0.024 + reach * 0.15),
					on_bun_face(sin(a) * (0.046 + reach) + bend * 0.4, 0.050 + reach * 0.85, 0.026 + reach * 0.55),
					on_bun_face(sin(a) * (0.048 + reach * 1.2) + bend, 0.050 + reach * 0.82, 0.030 + reach * 1.1),
				}

				add_lock(
					function(t)
						local p = curve(points, t)
						return p, normalize(add(add(p, BUN, -1), AXIS, 0.02))
					end,
					bun:Range(0.006, 0.0095),
					0.002,
					{
						steps = 18,
						cards = WISP,
						shape = tapered,
						v1 = 0.85,
						streak = bun:Range(0, 0.4),
						spread = 2.2,
						is_loose = true,
					}
				)
			end

			local loose = rng:Fork("loose")

			for _ = 1, 26 do
				local side = loose:Sign() > 0 and RIGHT or LEFT
				local across, from = loose:Range(0.15, 1), loose:Range(0.05, 0.5)
				local drift = loose:Range(-0.12, 0.12)

				add_lock(
					function(t)
						local along = lerp(from, min(from + 0.45, 1), t)
						return rest(
							comb(side, clamp(across + drift * t, 0, 1), along),
							get_height(across, along, 0.004) + 0.005 * t * t
						)
					end,
					loose:Range(0.01, 0.022),
					0.002,
					{steps = 12, cards = FLYAWAY, streak = loose:Range(0.1, 0.5), is_loose = true}
				)
			end

			local parts = {
				{mesh = mesh:Build{static = true}, material = hair.GetMaterial(config.material)},
			}

			if config.ornaments then
				local meshes = {
					gold = MeshBuilder.New(),
					lacquer = MeshBuilder.New(),
					enamel = MeshBuilder.New(),
					jewel = MeshBuilder.New(),
				}
				local ornament = rng:Fork("ornament")
				-- two pins crossed through the bun
				local a, b = on_bun_face(-0.060, -0.052, 0.022), on_bun_face(0.074, 0.074, 0.010)
				local d = add_pin(meshes, a, b)
				add_moon(meshes, add(b, d, 0.0175), normalize(cross(d, AXIS)), d, 0.015)
				a, b = on_bun_face(0.060, -0.050, 0.032), on_bun_face(-0.072, 0.070, 0.020)
				d = add_pin(meshes, a, b)
				add_flame(meshes, add(b, d, 0.012), normalize(cross(d, AXIS)), d, 0.0105)
				-- the lotus on her right with a bud beside it, and what hangs from them
				local out = normalize{0.85, 0.18, 0.55}
				local flower = on_bun_face(0.052, 0.014, 0.026)
				add_flower(meshes, flower, out, 0.026, ornament)
				local small = on_bun_face(0.024, 0.036, 0.038)
				add_flower(meshes, small, normalize{0.35, 0.55, 0.8}, 0.0145, ornament)

				for i, chain in ipairs{{-0.011, 0.046}, {0, 0.062}, {0.011, 0.05}} do
					add_chain(
						meshes,
						add(add(flower, {0, 1, 0}, -0.012), {-0.55, 0, 0.85}, chain[1]),
						normalize{0.85, 0, 0.55},
						chain[2]
					)
				end

				for _, name in ipairs{"gold", "lacquer", "enamel", "jewel"} do
					parts[#parts + 1] = {
						mesh = meshes[name]:Build{static = true},
						material = hair.GetMaterial("ornament_" .. name),
					}
				end
			end

			return parts
		end,
	}
)
hair.AddPreset("mossman", "hair_bun", "hair_bun", {})
hair.Strips.hair_bun = function(config)
	local record = {}
	hair.generators.hair_bun.build(config, record)
	return record
end
