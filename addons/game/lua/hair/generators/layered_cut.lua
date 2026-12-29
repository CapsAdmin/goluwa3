local Color = import("goluwa/structs/color.lua")
local Random = import("goluwa/math/random.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local hair = import("lua/hair/hair.lua")
local strips = import("lua/hair/strips.lua")
local skull = import("lua/hair/skull.lua")
local sin, cos, rad, deg, atan2, floor, sqrt, abs = math.sin, math.cos, math.rad, math.deg, math.atan2, math.floor, math.sqrt, math.abs
local min, max = math.min, math.max
-- Kleiner's head with its ears, in millimeters from CENTER. A row per 5 degrees of pitch from -60 to 90 (up), a column
-- per 5 degrees of yaw from the face (-z) over his right (x). Everything here is in millimeters until it is in the mesh
local CENTER = {0, 75, -10}
local HEAD = [[
	138 137 135 131 127 124 121 117 113 108 104 101 98 96 95 93 93 93 93 94 96 98 99 99 98 99 99 100 100 99 98 98 97 96 95 95 95 95 96 96 98 99 100 101 102 102 102 102 102 101 99 98 97 97 98 98 97 97 98 100 102 104 107 110 114 117 121 125 130 133 136 137
	139 138 136 131 127 122 118 114 109 104 100 97 94 92 90 89 89 89 90 91 92 94 94 94 94 94 95 95 96 95 94 94 93 91 91 91 92 92 92 92 93 95 96 97 98 98 98 97 96 95 93 92 92 93 93 93 93 93 93 95 98 100 104 108 112 116 121 125 130 134 137 139
	140 138 134 129 123 119 114 108 103 98 94 91 88 86 83 83 83 84 85 86 87 88 88 88 88 89 89 90 90 90 89 88 87 87 87 87 88 88 88 88 88 89 90 92 93 93 92 91 90 88 86 86 87 88 88 87 86 86 87 89 92 95 98 102 107 113 118 123 128 133 137 139
	135 133 128 122 117 113 108 102 97 93 90 86 83 81 78 77 77 78 80 82 83 84 84 83 83 84 85 86 86 86 85 84 84 84 84 85 86 86 85 85 85 85 86 88 88 89 88 86 84 82 82 84 85 84 83 82 81 81 82 84 87 90 93 96 101 106 112 117 122 127 132 135
	126 124 119 114 110 107 103 98 93 89 86 82 79 76 74 73 72 73 74 77 79 81 81 80 79 80 82 83 84 83 82 82 82 82 82 83 84 84 84 84 83 83 83 84 85 85 84 82 79 79 81 83 82 80 78 77 76 76 78 80 82 86 89 92 96 101 106 110 113 118 123 126
	118 115 111 107 104 101 98 95 90 86 82 78 75 72 70 69 69 69 71 73 76 79 79 77 77 78 79 81 81 81 80 80 81 81 81 82 82 83 83 83 82 82 82 82 83 83 81 79 76 77 80 81 79 76 74 73 73 74 75 76 79 82 85 89 93 97 100 103 106 109 114 117
	113 110 105 101 98 96 94 91 87 82 78 74 71 69 67 66 66 67 68 70 73 76 77 75 75 76 77 79 80 80 79 80 80 81 81 81 82 82 82 82 82 81 81 81 82 81 79 77 75 77 79 79 76 73 72 71 71 71 72 73 75 78 81 85 89 93 96 98 99 102 107 112
	112 107 100 94 91 90 88 86 83 78 74 70 68 66 65 64 64 64 66 69 72 75 75 74 73 74 76 78 79 79 79 79 80 80 80 80 81 81 81 81 81 81 81 81 81 80 78 76 76 77 78 77 74 72 70 69 69 68 68 69 71 74 77 81 85 88 90 92 93 96 103 110
	108 101 92 87 84 83 82 80 78 75 71 67 65 63 62 62 62 63 65 68 70 73 73 72 73 74 76 78 79 79 79 79 80 80 79 80 80 80 80 80 81 81 81 81 81 80 78 77 76 76 75 75 73 71 69 67 66 65 65 66 68 71 74 77 80 83 85 86 87 89 96 106
	99 93 86 82 81 80 79 77 75 72 68 65 63 61 61 60 61 62 64 66 68 71 71 72 73 75 77 79 80 80 80 79 79 79 79 79 80 80 80 80 81 81 81 82 82 81 79 77 76 74 72 72 71 69 67 65 64 63 63 64 66 69 72 75 78 80 81 83 83 85 90 97
	91 88 85 83 82 81 79 77 74 70 67 64 62 60 59 59 60 62 63 65 67 69 71 72 74 76 78 80 81 81 80 79 79 78 78 78 79 79 79 79 80 81 82 82 83 82 80 79 77 74 72 71 70 68 67 64 63 62 62 63 65 67 70 74 77 80 81 83 83 85 88 91
	87 86 85 84 83 82 80 77 73 69 66 63 61 60 59 59 59 61 63 65 67 69 71 74 76 77 79 80 81 81 79 78 78 77 76 76 76 76 76 77 78 80 81 82 83 82 81 80 78 76 74 71 70 68 66 64 62 61 62 63 64 66 69 73 76 80 82 84 85 86 88 88
	86 86 85 85 84 82 79 76 72 68 65 63 61 59 58 58 59 60 62 65 67 70 72 74 76 78 79 79 80 79 78 76 75 74 73 73 73 73 73 74 76 77 79 80 81 81 81 80 78 76 74 72 70 67 65 63 62 61 61 62 64 66 68 71 75 79 82 84 85 86 87 86
	85 85 85 84 82 80 78 74 71 67 65 62 60 59 58 58 59 60 62 64 67 69 72 74 76 77 78 78 78 77 76 74 73 72 71 71 71 71 71 72 73 75 77 78 80 80 80 80 78 76 74 72 70 67 64 63 61 61 61 62 63 65 67 70 73 77 81 83 84 85 86 86
	85 84 84 83 81 79 76 73 70 67 64 62 60 59 58 58 59 60 61 64 67 69 71 74 76 77 77 77 76 76 74 73 72 71 70 70 70 70 71 71 72 74 75 77 78 79 79 79 78 76 74 72 69 66 64 62 61 61 61 62 63 65 67 70 73 76 79 81 83 84 85 85
	84 84 83 82 81 78 75 72 69 66 64 62 61 59 59 58 59 60 61 63 66 69 71 73 75 76 76 76 75 75 73 72 71 70 69 69 69 70 70 71 72 73 74 76 77 78 78 78 77 76 74 71 69 66 64 62 61 61 62 62 64 65 67 69 72 75 79 81 82 83 84 84
	83 83 83 82 80 78 75 72 69 66 64 63 61 60 59 59 59 60 61 63 66 68 70 72 74 75 75 75 74 73 72 71 70 69 68 68 68 69 69 70 70 71 73 74 75 76 77 77 76 75 73 71 68 66 64 63 62 62 62 63 64 66 67 69 72 75 78 80 82 83 83 84
	82 82 81 81 79 77 75 72 69 66 65 63 62 61 60 59 59 60 61 63 65 67 69 71 73 73 73 73 72 72 71 70 69 68 67 67 68 68 68 68 69 70 71 73 73 74 75 75 75 73 72 70 68 66 64 63 62 62 63 64 65 66 68 70 72 75 78 80 81 82 82 82
	81 80 80 79 78 77 74 71 69 66 65 64 62 61 60 60 60 60 61 63 65 66 68 70 71 72 72 71 71 70 70 69 68 67 67 67 67 67 67 68 68 69 70 71 72 72 73 73 73 71 70 69 67 65 64 63 63 63 63 64 65 66 68 70 72 75 77 79 80 80 81 81
	79 79 78 77 76 75 73 71 68 66 65 63 62 61 60 60 60 60 61 62 64 65 67 68 69 70 70 70 69 69 68 67 66 66 66 66 66 66 66 66 67 67 68 69 70 71 71 71 71 70 68 67 66 64 63 62 62 63 63 64 65 66 67 69 71 74 76 77 78 78 79 79
	77 76 76 75 74 73 71 69 67 65 64 63 62 61 60 60 60 60 60 61 63 64 65 66 67 68 68 68 68 67 66 65 65 65 65 65 66 66 65 65 65 66 67 68 69 69 70 70 69 68 67 66 65 64 63 62 62 62 63 64 65 66 67 68 70 72 73 74 75 76 77 77
	74 74 73 73 72 71 70 68 66 65 64 63 62 61 60 60 60 60 60 61 62 63 64 64 65 66 67 67 66 65 64 64 63 64 64 65 65 65 65 64 64 65 66 67 67 68 68 68 67 66 65 65 64 63 62 62 62 62 63 63 64 65 66 67 69 70 71 72 73 74 74 75
	72 72 71 70 70 69 68 67 65 64 63 62 61 61 60 60 59 59 60 60 61 62 62 63 64 65 65 66 65 64 64 63 63 63 64 64 65 65 64 64 64 64 65 66 66 66 67 67 66 65 64 64 63 62 62 62 62 62 62 63 64 64 65 66 68 68 69 70 71 71 72 72
	70 70 69 69 68 67 66 65 64 63 62 62 61 60 60 60 59 59 60 60 60 61 61 62 62 63 64 64 63 63 63 62 62 62 63 63 63 63 63 63 63 63 64 64 64 65 65 65 64 64 63 63 62 62 62 62 62 62 62 63 63 64 65 66 66 67 68 68 69 69 70 70
	68 68 67 67 66 66 65 64 64 63 62 61 61 60 60 60 60 60 60 60 60 60 60 61 61 62 62 62 62 62 62 61 61 61 62 62 62 62 62 62 62 62 62 63 63 63 63 63 63 62 62 62 62 62 62 62 62 62 62 62 63 63 64 65 66 66 66 67 67 68 68 68
	66 66 66 65 65 65 64 64 63 62 62 61 61 60 60 60 60 60 59 59 59 59 60 60 60 61 61 61 61 61 61 61 61 61 61 61 61 62 61 61 61 61 61 61 62 62 62 62 61 61 61 61 61 61 61 61 61 62 62 62 63 63 63 64 65 65 65 65 66 66 66 66
	65 64 64 64 64 64 63 63 62 62 61 61 61 60 60 60 60 60 59 59 59 59 59 59 60 60 60 60 60 60 60 60 60 60 60 61 61 61 61 61 60 60 60 60 61 61 61 61 60 60 60 60 60 61 61 61 61 61 62 62 62 63 63 63 64 64 64 64 64 65 65 65
	63 63 63 63 63 63 62 62 62 61 61 61 60 60 60 60 60 59 59 59 59 59 59 59 59 59 59 59 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 61 61 61 61 62 62 62 63 63 63 63 63 63 63 63
	62 62 62 62 62 62 61 61 61 61 61 60 60 60 60 60 60 59 59 59 59 59 59 59 59 59 59 59 59 59 59 60 60 60 60 60 60 60 60 60 60 60 60 60 59 59 59 59 59 59 59 59 60 60 60 60 60 60 60 60 61 61 61 61 62 62 62 62 62 62 62 62
	61 61 61 61 61 61 61 61 60 60 60 60 60 60 60 60 60 60 60 60 60 60 59 59 59 59 59 59 59 59 59 59 59 59 59 59 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 61 61 61 61 61 61 61 61
	60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60 60
]]
local COLUMNS, LOWEST = 72, -60
local radii = {}

for value in HEAD:gmatch("%d+") do
	radii[#radii + 1] = tonumber(value)
end

local ROWS = #radii / COLUMNS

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

local function get_direction(yaw, pitch)
	yaw, pitch = rad(yaw), rad(pitch)
	return {sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)}
end

local function get_radius(d)
	local column = (deg(atan2(d[1], -d[3])) % 360) / 5
	local row = clamp((deg(math.asin(clamp(d[2], -1, 1))) - LOWEST) / 5, 0, ROWS - 1.001)
	local r, c = floor(row), floor(column)
	local fr, fc = row - r, column - c
	local after = (c + 1) % COLUMNS
	c = c % COLUMNS
	local a, b = r * COLUMNS + 1, (r + 1) * COLUMNS + 1
	return lerp(
		lerp(radii[a + c], radii[a + after], fc),
		lerp(radii[b + c], radii[b + after], fc),
		fr
	)
end

hair.Skulls.layered_cut = skull.New({CENTER[1] / 1000, CENTER[2] / 1000, CENTER[3] / 1000}, {-0.0019, 0.0565, -0.0695}, function(x, y, z)
	return get_radius{x, y, z} / 1000
end)

local function place(d, height)
	return add(CENTER, d, get_radius(d) + height)
end

-- a value of a list of {yaw, value} that is the same on both sides, for a yaw of -180 to 180
local function look_up(list, yaw)
	yaw = abs(yaw)

	for i = 2, #list do
		local a, b = list[i - 1], list[i]

		if yaw <= b[1] then return lerp(a[2], b[2], smoothstep(a[1], b[1], yaw)) end
	end

	return list[#list][2]
end

-- the pitch that hair starts to grow at
local HAIRLINE = {
	{0, 42},
	{24, 34},
	{45, 22},
	{66, -4},
	{78, -14},
	{92, 0},
	{102, -8},
	{114, -28},
	{140, -44},
	{180, -50},
}
-- cells of the strand texture
local CELLS = 8
local DENSE, THIN, LOOSE, SCALP = 0, 4, 6, 7
-- the cards of a lock from the inside out. `side` and `width` are in widths of the lock, `height` in thicknesses
local LOCK = {
	{
		cell = DENSE,
		cells = 4,
		side = 0,
		width = 1.15,
		height = 0,
		tone = 0.55,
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
		loose = 0.5,
	},
	{
		cell = DENSE,
		cells = 4,
		side = 0.24,
		width = 0.75,
		height = 0.45,
		tone = 0.84,
		edge = 0.3,
		loose = 0.5,
	},
	{
		cell = DENSE,
		cells = 4,
		side = 0,
		width = 0.8,
		height = 0.7,
		tone = 1,
		edge = 0.3,
		loose = 0.5,
	},
	{
		cell = THIN,
		cells = 2,
		side = 0.1,
		width = 1.3,
		height = 0.85,
		tone = 1,
		edge = 0,
		loose = 1.1,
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
		cell = THIN,
		cells = 2,
		side = 0,
		width = 1.4,
		height = 0.5,
		tone = 1,
		edge = 0,
		loose = 1.2,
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
-- how the hair is combed: lines of {yaw, pitch, height over the head} from the root to the tip, from the first to the last
-- of a part. It parts low at the front, a little to his left, and from there back to the crown
local COMBS = {
	-- over the forehead to his right, the last ones fall in front of the ear
	right = {
		{{-11, 50, 1}, {-12, 43, 12}, {-13, 24, 13}, {-14, 5, 10}, {-7, -14, 6}},
		{{-11, 53, 1}, {-3, 51, 16}, {4, 28, 18}, {8, 5, 13}, {16, -16, 7}},
		{{-11, 58, 2}, {14, 59, 20}, {34, 35, 21}, {42, 7, 16}, {37, -21, 8}},
		{{-11, 65, 5}, {34, 63, 21}, {54, 36, 22}, {61, -1, 17}, {51, -39, 9}},
		{{-11, 72, 10}, {52, 65, 21}, {67, 38, 22}, {73, -5, 17}, {58, -52, 10}},
	},
	-- and to his left, which leaves a little of the forehead over that eye free
	left = {
		{{-13, 50, 1}, {-13, 44, 12}, {-16, 26, 14}, {-26, 4, 12}, {-39, -16, 6}},
		{{-13, 53, 1}, {-22, 51, 17}, {-34, 28, 19}, {-47, 2, 14}, {-52, -27, 7}},
		{{-13, 60, 5}, {-40, 57, 20}, {-55, 32, 22}, {-65, -3, 16}, {-54, -41, 9}},
		{{-13, 70, 10}, {-56, 63, 21}, {-69, 36, 22}, {-74, -5, 17}, {-59, -52, 10}},
	},
	-- over the upper half of the ear and a little back, {x, y, z} in millimeters
	ear = {
		{
			{0, 74, 11},
			{56, 56, 20},
			{x = 73, y = 76, z = -25},
			{x = 78, y = 56, z = -10},
			{x = 79, y = 39, z = 2},
			{x = 75, y = 24, z = 12},
			{x = 72, y = 11, z = 17},
		},
		{
			{20, 80, 11},
			{76, 60, 22},
			{x = 78, y = 92, z = -6},
			{x = 83, y = 68, z = 8},
			{x = 80, y = 45, z = 20},
			{x = 73, y = 22, z = 30},
			{x = 71, y = 3, z = 37},
		},
		{
			{120, 84, 11},
			{98, 60, 22},
			{x = 76, y = 96, z = 16},
			{x = 77, y = 70, z = 36},
			{x = 71, y = 42, z = 47},
			{x = 62, y = 12, z = 50},
			{x = 61, y = -14, z = 54},
		},
	},
	-- the full layer over the back, whose tips turn out
	side = {
		{{180, 84, 11}, {104, 60, 22}, {112, 34, 22}, {120, 0, 18}, {121, -46, 26}},
		{{180, 78, 11}, {136, 57, 23}, {140, 28, 24}, {143, -10, 18}, {139, -50, 27}},
		{{180, 72, 11}, {180, 52, 23}, {180, 20, 24}, {180, -16, 18}, {180, -52, 27}},
	},
	-- close to the neck under it, down to the collar
	nape = {
		{{122, 10, 2}, {124, -14, 6}, {124, -38, 7}, {122, -52, 10}, {114, -63, 38}},
		{{136, 10, 2}, {139, -18, 8}, {140, -42, 9}, {139, -54, 13}, {131, -62, 46}},
		{{156, 8, 2}, {158, -20, 9}, {159, -44, 9}, {159, -54, 14}, {153, -62, 49}},
		{{180, 8, 2}, {180, -20, 9}, {180, -45, 9}, {180, -54, 14}, {180, -62, 49}},
	},
}
-- where the hair parts, from the front to the crown
local PARTING = {{-12, 50}, {-11, 62}, {-10, 76}, {-120, 85}, {-170, 74}, {180, 63}}
-- which part of it the locks of a comb grow from, from its first to its last line
local ROOTS = {
	right = {0, 0.5},
	left = {0, 0.5},
	ear = {0.4, 0.8},
	other_ear = {0.4, 0.8},
	side = {0.72, 1},
	other_side = {0.72, 1},
}
-- wide locks in front of the ears that reach onto the cheeks
local FACE = {
	{
		{0, 70, 16},
		{54, 58, 23},
		{66, 30, 24},
		{71, -4, 19},
		{63, -34, 12},
		{47, -51, 8},
	},
	{
		{-4, 66, 14},
		{42, 55, 23},
		{57, 30, 24},
		{63, 0, 18},
		{57, -26, 12},
		{43, -42, 8},
	},
	{
		{20, 74, 16},
		{62, 58, 23},
		{74, 30, 24},
		{79, -6, 19},
		{72, -38, 13},
		{57, -56, 9},
	},
	{
		{-18, 70, 16},
		{-55, 58, 23},
		{-67, 30, 24},
		{-72, -4, 19},
		{-63, -35, 12},
		{-46, -52, 8},
	},
	{
		{-16, 66, 14},
		{-44, 55, 23},
		{-58, 30, 24},
		{-64, 0, 18},
		{-58, -27, 12},
		{-44, -43, 8},
	},
	{
		{-34, 74, 16},
		{-63, 58, 23},
		{-75, 30, 24},
		{-80, -6, 19},
		{-73, -39, 13},
		{-58, -56, 9},
	},
}
-- large strands that lie over the rest and stand off it, which give the hair its shape: where on the parting they grow
-- from, how wide they are, how many points they end in, and their line of {yaw, pitch, height over the head}
local STRANDS = {
	-- from the parting over the forehead to his right temple, where it turns out
	{
		root = 0.12,
		width = 34,
		tips = 2,
		{14, 60, 15},
		{34, 46, 18},
		{51, 28, 18},
		{62, 13, 19},
		{76, 6, 31},
	},
	-- two over it that lift off the head
	{
		root = 0.28,
		width = 24,
		tips = 1,
		{36, 70, 14},
		{58, 54, 19},
		{73, 42, 25},
		{82, 34, 41},
	},
	{
		root = 0.42,
		width = 28,
		tips = 2,
		{64, 66, 13},
		{88, 42, 14},
		{96, 18, 16},
		{88, -2, 18},
		{73, -12, 24},
	},
	-- down in front of his right ear to the jaw
	{
		root = 0.22,
		width = 36,
		tips = 2,
		{46, 62, 11},
		{66, 36, 12},
		{74, 6, 15},
		{71, -26, 15},
		{58, -52, 11},
	},
	-- the largest, over his left temple and forward onto the cheek
	{
		root = 0.24,
		width = 52,
		tips = 3,
		{-40, 64, 14},
		{-60, 42, 16},
		{-72, 14, 18},
		{-71, -14, 17},
		{-55, -38, 10},
	},
	-- from the crown to behind the ears, where they turn out
	{
		root = 0.58,
		width = 46,
		tips = 3,
		{-84, 66, 11},
		{-101, 42, 9},
		{-112, 12, 10},
		{-114, -16, 13},
		{-105, -39, 25},
	},
	{
		root = 0.64,
		width = 44,
		tips = 2,
		{92, 66, 11},
		{106, 42, 9},
		{114, 12, 10},
		{115, -18, 13},
		{106, -41, 25},
	},
	-- over the back
	{
		root = 0.78,
		width = 40,
		tips = 2,
		{-126, 62, 13},
		{-131, 38, 13},
		{-142, 10, 15},
		{-146, -18, 15},
		{-138, -42, 25},
	},
	{
		root = 0.82,
		width = 44,
		tips = 3,
		{124, 62, 13},
		{134, 36, 13},
		{138, 4, 14},
		{148, -26, 16},
		{144, -50, 27},
	},
	{
		root = 1,
		width = 46,
		tips = 3,
		{-172, 50, 15},
		{-164, 26, 17},
		{-168, 0, 16},
		{177, -26, 17},
		{172, -46, 27},
	},
}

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

-- how much of its height the hair has in a direction: it is flat on the upper sides of the head and highest on the
-- crown, so that it gets narrower towards the top
local function get_fullness(d)
	local side = smoothstep(0.25, 0.7, abs(d[1])) * smoothstep(-0.05, 0.35, d[2])
	return (1 - 0.6 * side) * (1 + 0.3 * smoothstep(0.85, 1, d[2]))
end

-- pulls a point of the finished hair in towards the sides of the head, with its waves and thickness, so that from behind
-- the hair goes almost straight down from the corners of the crown. `amount` is how much of its height it loses there
local function slim(p, amount)
	local d = add(p, CENTER, -1)
	local radius = sqrt(dot(d, d))
	d = {d[1] / radius, d[2] / radius, d[3] / radius}
	local height = radius - get_radius(d)

	if height <= 0 then return p end

	local side = smoothstep(0.38, 0.76, abs(d[1])) * smoothstep(-0.8, -0.45, d[2])
	-- the head itself is round there, so more of the hair is left under the corners
	side = side * (1 - 0.75 * smoothstep(0.35, 0.7, d[2]))
	return add(p, d, -height * amount * side)
end

-- a smooth curve through points that are not evenly apart, as a function of how far along it is (0 to 1)
local function get_path(points)
	local at, slopes, tangents = {0}, {}, {}

	for i = 2, #points do
		local d = add(points[i], points[i - 1], -1)
		local length = max(sqrt(dot(d, d)), 0.01)
		at[i] = at[i - 1] + length
		slopes[i - 1] = {d[1] / length, d[2] / length, d[3] / length}
	end

	tangents[1], tangents[#points] = slopes[1], slopes[#points - 1]

	for i = 2, #points - 1 do
		local before, after = at[i] - at[i - 1], at[i + 1] - at[i]
		tangents[i] = add(slopes[i - 1], add(slopes[i], slopes[i - 1], -1), before / (before + after))
	end

	return function(t)
		local x = clamp(t, 0, 1) * at[#points]
		local i = 1

		while i < #points - 1 and x > at[i + 1] do
			i = i + 1
		end

		local length = at[i + 1] - at[i]
		local u = (x - at[i]) / length
		local v = 1 - u
		local p = add({0, 0, 0}, points[i], (1 + 2 * u) * v * v)
		p = add(p, tangents[i], u * v * v * length)
		p = add(p, points[i + 1], u * u * (3 - 2 * u))
		return add(p, tangents[i + 1], -u * u * v * length)
	end
end

local function to_points(line, lift)
	local points = {}

	for i, p in ipairs(line) do
		if p.x then
			points[i] = {p.x, p.y, p.z}
		else
			local d = get_direction(p[1], p[2])
			points[i] = place(d, p[3] * (lift and lift * get_fullness(d) or 1))
		end
	end

	return points
end

-- a point of the line of a lock, the direction across the lock there and the one off the head
local function get_frame(rows, i, last)
	local tangent = normalize(add(rows[min(i + 1, last)], rows[max(i - 1, 0)], -1))
	-- under the widest part of the head it is off the neck and not off the middle of the head
	local p = rows[i]
	local out = {p[1], max(p[2] - CENTER[2], 0), p[3] - CENTER[3]}
	out = normalize(add(out, tangent, -dot(out, tangent)))
	return {p, cross(tangent, out), out}
end

-- the line at `across` (0 to 1) of a comb, `lift` of its height over the head
local function comb(lines, across, lift)
	local points = {}

	for i = 1, #lines[1] do
		local row = {}

		for j, line in ipairs(lines) do
			row[j] = line[i]
		end

		local p = curve(row, across)
		local out = add(p, CENTER, -1)
		local radius = sqrt(dot(out, out))
		out = {out[1] / radius, out[2] / radius, out[3] / radius}
		local ground = get_radius(out)
		points[i] = add(CENTER, out, ground + max((radius - ground) * lift * get_fullness(out), 1))
	end

	return points
end

for _, lines in pairs(COMBS) do
	for i, line in ipairs(lines) do
		lines[i] = to_points(line)
	end
end

local function mirror(lines)
	local out = {}

	for i, line in ipairs(lines) do
		out[i] = {}

		for j, p in ipairs(line) do
			out[i][j] = {-p[1], p[2], p[3]}
		end
	end

	return out
end

for i, p in ipairs(PARTING) do
	PARTING[i] = place(get_direction(p[1], p[2]), 0)
end

-- the point at `t` of the parting, which is not a straight line but jumps from side to side
local function get_parting(t)
	local p = curve(PARTING, t)
	local step = t * 9
	local i = floor(step)
	local from, to = (i * 0.618) % 1 - 0.5, ((i + 1) * 0.618) % 1 - 0.5
	-- none at the front, where the two halves of the fringe leave each other
	p[1] = p[1] + lerp(from, to, smoothstep(0.55, 1, step - i)) * 11 * smoothstep(0, 0.12, t)
	return p
end

-- makes a lock grow out of the parting: up from it, and over to its side
local function root_at_parting(points, t, height)
	local p = get_parting(t)
	local out = normalize(add(p, CENTER, -1))
	local to = add(points[2], p, -1)

	-- a line that begins next to the parting goes on from its next point
	while #points > 3 and dot(to, to) < 32 * 32 do
		table.remove(points, 2)
		to = add(points[2], p, -1)
	end

	to = normalize(add(to, out, -dot(to, out)))
	points[1] = add(p, out, -0.5)
	-- as far from the root as the hair is high, so it stands up before it lies down
	table.insert(points, 2, add(add(p, to, 6), out, height * 0.8))
	table.insert(
		points,
		3,
		add(
			add(p, to, 19),
			add(p, CENTER, -1),
			height * 1.05 / sqrt(dot(add(p, CENTER, -1), add(p, CENTER, -1)))
		)
	)
	return points
end

COMBS.other_ear = mirror(COMBS.ear)
COMBS.other_side = mirror(COMBS.side)
COMBS.other_nape = mirror(COMBS.nape)
hair.AddMaterial(
	"salt_and_pepper",
	{
		textures = (function()
			local config = {
				color = {0.72, 0.72, 0.73},
				color_root = {0.5, 0.5, 0.51},
				color_dark = {0.035, 0.033, 0.034},
				dark = 0.93,
				-- the last of the dense locks is a white streak
				dark_streak = 0.5,
				fine = 2.2,
				depth = 0.5,
				roughness = 0.44,
			}
			return {
				albedo = {"hair_strands", config},
				normal = {"hair_strands", config},
				roughness = {"hair_strands", config},
			}
		end)(),
		material = hair.GetMaterialConfig{
			StrandScatter = 0.5,
			TransmissionColor = Color(1, 0.95, 0.88, 1),
		},
	}
)
hair.AddGenerator(
	"layered_cut",
	{
		category = "kleiner",
		defaults = {
			-- how far the hair is off the head, and how far its waves go to a side, in
			-- millimeters
			volume = 0.62,
			-- how much closer to the head it is on the sides
			slim = 0.65,
			-- how high it rises out of the parting
			parting = 11,
			wave = 5.5,
			wavelength = 62,
			-- how many of the locks are white streaks
			streaks = 0.08,
			wisps = true,
			-- how many triangles a lock has along and across it
			detail = 1,
			material = "salt_and_pepper",
		},
		build = function(config, record)
			local rng = Random.New(config.seed)
			local mesh = MeshBuilder.New()
			local strands = rng:Fork("strands")
			local ACROSS = config.detail < 0.75 and 2 or 4

			local function add_lock(points, width, thickness, options)
				options = options or {}
				local steps = max(floor((options.steps or 32) * config.detail), 4)
				local rows = {}
				local path = get_path(points)

				for i = 0, steps do
					rows[i] = path(i / steps * (options.length or 1))
				end

				-- waves that neighbours share, more of them towards the tip
				local waved, length = {}, 0
				local phase = (options.phase or 0) + strands:Range(-0.5, 0.5) * (options.wave or 1)
				local wave = config.wave * (options.wave or 1) * strands:Range(0.8, 1.2)

				for i = 0, steps do
					local frame = get_frame(rows, i, steps)

					if i > 0 then
						local step = add(rows[i], rows[i - 1], -1)
						length = length + sqrt(dot(step, step))
					end

					local angle = length / config.wavelength * 2 * math.pi + phase
					local size = wave * smoothstep(10, 75, length)
					waved[i] = add(
						add(frame[1], frame[2], size * sin(angle)),
						frame[3],
						size * 0.45 * (
								1 + math.cos(angle)
							) * get_fullness(normalize(add(frame[1], CENTER, -1)))
					)
				end

				rows = waved
				local frames = {}

				for i = 0, steps do
					frames[i] = get_frame(rows, i, steps)
				end

				local tone = options.tone or strands:Range(0.7, 1)
				local streak = strands:Range(0, 1) < (options.streaks or config.streaks)

				for _, card in ipairs(options.cards or LOCK) do
					local cell = card.cell + strands:Int(0, card.cell == DENSE and 2 or card.cells - 1)

					if streak and card.cell == DENSE and card.tone > 0.7 then cell = 3 end

					local flip = strands:Sign()
					local lateral = (card.side + strands:Range(-0.12, 0.12)) * width
					local spread = strands:Range(-0.35, 0.35) * width * card.loose
					local rise = strands:Range(0, 0.6) * thickness * card.loose
					local roll = strands:Range(-0.25, 0.25) * card.loose
					local shade = card.tone * tone * strands:Range(0.92, 1)
					local previous
					local strip = record and {cell = cell}

					for i = 0, steps do
						local t = i / steps
						local p, across, out = frames[i][1], frames[i][2], frames[i][3]
						local shape = lerp(0.3, 1, smoothstep(0, 0.3, t)) * (1 - 0.93 * smoothstep(0.55, 1, t) ^ 1.4)
						local w = width * 0.5 * card.width * shape
						local grown = smoothstep(0, 0.3, t)
						local side = lateral * shape + spread * t * t
						local up = thickness * card.height * grown * (1 - 0.5 * t) + rise * t * t
						local current = {}

						for j = 0, ACROSS do
							local x = j / ACROSS * 2 - 1
							local s = side + w * x
							local h = up + thickness * 0.55 * shape * grown * (1 - x * x) + roll * w * x
							local lit = shade * (1 - card.edge * x * x) * lerp(0.8, 1, smoothstep(0, 0.3, t))
							mesh:SetColor(lit, lit, lit)
							local q = slim(add(add(p, across, s), out, h), options.slim or config.slim)
							local n = add(out, across, x * 0.55 + card.side * 0.5)
							current[j] = mesh:Vertex(
								q[1] / 1000,
								q[2] / 1000,
								q[3] / 1000,
								n[1],
								n[2],
								n[3],
								(cell + 0.5 + flip * 0.49 * x) / CELLS,
								-- short of where the hairs of the texture end, as the lock itself comes to a point
								t * (card.cell == DENSE and 0.8 or 1)
							)
						end

						if previous then
							for j = 0, ACROSS - 1 do
								mesh:Quad(previous[j], previous[j + 1], current[j + 1], current[j])
							end
						end

						if strip then
							strip[i + 1] = strips.GetRow(mesh, current[0], current[ACROSS / 2], current[ACROSS], t)
						end

						previous = current
					end

					if strip then record[#record + 1] = strip end
				end
			end

			-- the hair under the locks, so that no scalp shows between them
			do
				local AROUND, UP = 96, 40
				local rows = {}

				for i = 0, AROUND do
					local yaw = i / AROUND * 360 - 180
					local line = look_up(HAIRLINE, yaw)
					rows[i] = {}

					for j = 0, UP do
						local t = j / UP
						local d = get_direction(yaw, lerp(line, 90, t))
						local p = place(d, 0)
						local nearest = 1000

						for k = 0, 40 do
							local step = add(p, get_parting(k / 40), -1)
							nearest = min(nearest, dot(step, step))
						end

						local open = smoothstep(2, 14, sqrt(nearest))
						p = place(
							d,
							lerp(
								-0.6,
								config.volume * lerp(4, 11, t) * get_fullness(d),
								smoothstep(0, 0.3, t) * open
							)
						)
						p = slim(p, config.slim)
						local shade = lerp(0.2, 0.42, open)
						mesh:SetColor(shade, shade, shade)
						rows[i][j] = mesh:Vertex(
							p[1] / 1000,
							p[2] / 1000,
							p[3] / 1000,
							d[1],
							d[2],
							d[3],
							(SCALP + 0.02 + 0.96 * abs((i / 8) % 2 - 1)) / CELLS,
							0.8 - 0.75 * t
						)
					end
				end

				if record then strips.AddSheet(record, mesh, rows, AROUND, UP, 0) end

				for i = 0, AROUND - 1 do
					for j = 0, UP - 1 do
						mesh:Quad(rows[i][j], rows[i][j + 1], rows[i + 1][j + 1], rows[i + 1][j])
					end
				end
			end

			-- the locks of a comb in layers from the inside out: how many, how much of its height, how wide and how long
			local function add_layers(name, layers)
				local rng = rng:Fork(name)
				local lines = COMBS[name]

				for depth, layer in ipairs(layers) do
					for i = 1, layer.count do
						local across = clamp((i - 0.5 + rng:Range(-0.3, 0.3)) / layer.count, 0, 1)
						local points = comb(lines, across, layer.lift * config.volume * rng:Range(0.92, 1.1))
						-- the tips of neighbours come together or leave a gap
						local other = comb(lines, clamp(across + rng:Range(-0.13, 0.13), 0, 1), layer.lift * config.volume)
						points[#points] = add(points[#points], add(other[#other], points[#points], -1), 0.8)

						if ROOTS[name] then
							root_at_parting(
								points,
								lerp(ROOTS[name][1], ROOTS[name][2], across),
								config.parting * lerp(0.45, 1, min(layer.lift, 1)) * rng:Range(0.9, 1.1)
							)
						end

						add_lock(
							points,
							layer.width * rng:Range(0.75, 1.25),
							layer.width * 0.17,
							{
								length = layer.length * rng:Range(0.86, 1.03),
								phase = across * 3 + depth * 1.1,
								wave = layer.wave,
							}
						)
					end
				end
			end

			for _, name in ipairs{"nape", "other_nape"} do
				add_layers(
					name,
					{
						{count = 8, lift = 0.6, width = 17, length = 0.9},
						{count = 7, lift = 1, width = 20, length = 1},
					}
				)
			end

			for _, name in ipairs{"ear", "other_ear"} do
				add_layers(
					name,
					{
						{count = 9, lift = 0.6, width = 18, length = 1, wave = 0.4},
						{count = 9, lift = 0.95, width = 21, length = 0.97, wave = 0.5},
						{count = 8, lift = 1.2, width = 23, length = 0.82, wave = 0.6},
					}
				)
			end

			for _, name in ipairs{"side", "other_side"} do
				add_layers(
					name,
					{
						{count = 10, lift = 0.4, width = 24, length = 1},
						{count = 9, lift = 0.72, width = 27, length = 1},
						{count = 8, lift = 1, width = 31, length = 0.93},
						{count = 7, lift = 1.05, width = 28, length = 0.72},
					}
				)
			end

			add_layers(
				"left",
				{
					{count = 9, lift = 0.45, width = 19, length = 0.93},
					{count = 8, lift = 0.75, width = 23, length = 0.93},
					{count = 7, lift = 1, width = 26, length = 0.902},
				}
			)
			add_layers(
				"right",
				{
					{count = 10, lift = 0.45, width = 18, length = 0.93},
					{count = 9, lift = 0.75, width = 22, length = 0.93},
					{count = 8, lift = 1, width = 26, length = 0.883},
				}
			)

			for i, line in ipairs(FACE) do
				add_lock(
					root_at_parting(to_points(line, config.volume), 0.2 + 0.05 * (i % 3), config.parting),
					25,
					4,
					{streaks = 0, phase = i * 0.8}
				)
			end

			-- a large strand is a row of locks that stay next to each other, and come together in its tips
			local function add_strand(strand)
				local LAST = 12
				local width = strand.width
				local path = get_path(root_at_parting(to_points(strand), strand.root, config.parting * 1.15))
				local rows, frames = {}, {}

				for i = 0, LAST do
					rows[i] = path(i / LAST)
				end

				for i = 0, LAST do
					frames[i] = get_frame(rows, i, LAST)
				end

				local count = floor(width / 6 + 0.5)
				local tone, phase = strands:Range(0.86, 1), strands:Range(0, 6)
				local lengths = {}

				for i = 1, strand.tips do
					lengths[i] = strands:Range(0.86, 1)
				end

				-- the one under them fills the strand, the others lie over it like tiles
				for layer = 1, 2 do
					for i = 1, count do
						local across = (i - 0.5) / count
						local tip = min(floor(across * strand.tips), strand.tips - 1)
						local center = (tip + 0.5) / strand.tips
						local points = {}

						for j = 0, LAST do
							local t = j / LAST
							local frame = frames[j]
							local x = lerp(across, lerp(across, center, 0.85), smoothstep(0.6, 1, t)) * 2 - 1
							local wide = width * 0.42 * lerp(0.3, 1, smoothstep(0, 0.45, t)) * lerp(1, 0.6, smoothstep(0.6, 1, t))
							-- round over its width, so that it is a body of its own with a shadow under its edges
							local dome = (1 - x * x) * width * 0.13 * smoothstep(0.05, 0.4, t) + (layer - 2) * 3
							points[j + 1] = add(add(frame[1], frame[2], x * wide), frame[3], dome)
						end

						add_lock(
							points,
							width / count * 2.1 * strands:Range(0.9, 1.15),
							2.6,
							{
								length = lengths[tip + 1] * strands:Range(0.93, 1),
								phase = phase,
								wave = 0.75,
								streaks = 0,
								tone = tone * (layer == 1 and 0.6 or strands:Range(0.88, 1)),
								slim = 0,
							}
						)
					end
				end
			end

			for _, strand in ipairs(STRANDS) do
				add_strand(strand)
			end

			if config.wisps then
				local loose = rng:Fork("loose")
				local names = {"left", "right", "ear", "other_ear", "side", "other_side", "nape", "other_nape"}

				for i = 1, 110 do
					local name = names[i % #names + 1]
					local lines = COMBS[name]
					local across = loose:Range(0, 1)
					local points = comb(lines, across, config.volume * loose:Range(0.9, 1.3))
					local other = comb(
						lines,
						clamp(across + loose:Range(-0.3, 0.3), 0, 1),
						config.volume * loose:Range(1, 1.6)
					)
					points[#points] = other[#other]

					if ROOTS[name] then
						root_at_parting(
							points,
							lerp(ROOTS[name][1], ROOTS[name][2], across),
							config.parting * loose:Range(1, 1.3)
						)
					end

					add_lock(
						points,
						loose:Range(8, 20),
						2.5,
						{
							cards = i % 3 == 0 and WISP or FLYAWAY,
							length = loose:Range(0.7, 1.05),
							streaks = 0.25,
						}
					)
				end
			end

			return {
				{mesh = mesh:Build{static = true}, material = hair.GetMaterial(config.material)},
			}
		end,
	}
)
hair.AddPreset("kleiner", "layered_cut", "layered_cut", {})
hair.Strips.layered_cut = function(config)
	local record = {}
	hair.generators.layered_cut.build(config, record)
	return record
end
