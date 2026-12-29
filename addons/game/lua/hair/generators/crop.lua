local Random = import("goluwa/math/random.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local hair = import("lua/hair/hair.lua")
local strips = import("lua/hair/strips.lua")
local sin, cos, rad, floor, sqrt, abs = math.sin, math.cos, math.rad, math.floor, math.sqrt, math.abs
local min, max = math.min, math.max
-- short hair: tufts all over the scalp that grow away from the crown and lie on the head as far as they do not stand up. It is made on
-- any head (skull.lua)
local CELLS = 8
local DENSE, THIN, LOOSE, SCALP = 0, 4, 6, 7
-- the pitch that it starts to grow at, by the yaw from the face
local HAIRLINE = {
	{0, 37},
	{18, 37},
	{36, 33},
	{50, 23},
	{60, 6},
	{67, -12},
	{72, -26},
	{80, -26},
	{86, -13},
	{104, -11},
	{116, -20},
	{126, -30},
	{142, -38},
	{180, -43},
}
-- how much further up it starts where it has receded
local RECEDED = {{0, 11}, {20, 17}, {34, 28}, {48, 24}, {62, 8}, {76, 0}, {180, 0}}
-- up to where there is hair around a bald head
local BALD = {{0, -30}, {52, -20}, {66, 12}, {85, 32}, {120, 34}, {180, 26}}
-- where the hair grows from
local CROWN = {yaw = 172, pitch = 60}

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

local function look_up(list, yaw)
	yaw = abs(yaw)

	for i = 2, #list do
		local a, b = list[i - 1], list[i]

		if yaw <= b[1] then return lerp(a[2], b[2], smoothstep(a[1], b[1], yaw)) end
	end

	return list[#list][2]
end

local function normalize(x, y, z)
	local length = max(sqrt(x * x + y * y + z * z), 1e-9)
	return x / length, y / length, z / length
end

local function get_direction(yaw, pitch)
	yaw, pitch = rad(yaw), rad(pitch)
	return sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)
end

-- the meshes from near to far: from how many times the size of the hair, how many of the tufts there are and how much wider. What
-- cluster_lod would simplify it to loses the small ones
local LEVELS = {
	{distance = 0, count = 1, width = 1},
	{distance = 17, count = 0.34, width = 1.7},
	{distance = 60, count = 0.1, width = 2.8},
}
local crown_x, crown_y, crown_z = get_direction(CROWN.yaw, CROWN.pitch)

-- record is a list that gets the strips (strips.lua) that the tufts are
local function build_level(config, head, level, record)
	local rng = Random.New(config.seed)
	local mesh = MeshBuilder.New()
	local center = head.center

	-- where hair starts and ends
	local function get_edges(yaw)
		local low = look_up(HAIRLINE, yaw) + look_up(RECEDED, yaw) * config.recede
		return low, lerp(100, look_up(BALD, yaw), config.bald)
	end

	-- in meters
	local function get_length(yaw, pitch)
		local top = smoothstep(18, 46, pitch - 8 * smoothstep(100, 180, abs(yaw)))
		return lerp(config.sides, config.top, top) / 1000
	end

	-- the way it grows at a direction from the middle of the head
	local function get_way(x, y, z)
		-- away from the crown, down on the sides
		local wx, wy, wz = x - crown_x, y - crown_y, z - crown_z
		wx, wy, wz = normalize(wx, wy, wz)
		local top = smoothstep(0.45, 0.85, y)
		local side = config.part > 0 and (x < -0.36 and -1 or 1) or 1
		local sweep = max(config.sweep, config.part * 1.6) * top
		wx = wx + side * sweep
		wy = wy - 0.55 * (1 - top)
		local along = wx * x + wy * y + wz * z
		return normalize(wx - x * along, wy - y * along, wz - z * along)
	end

	local tufts = rng:Fork("tufts")

	-- a strip of the texture that grows out of a direction, start above the skin. lift is how much of its length goes up
	local function add_card(x, y, z, length, width, cell, lift, shade, start)
		local steps = level.count < 1 and 2 or config.curl > 0 and 5 or length < 0.012 and 2 or 5
		local wx, wy, wz = get_way(x, y, z)
		local turn = tufts:Range(-1, 1) * (0.42 + 0.75 * config.wild + 2.6 * config.curl)
		local bend = config.curl * tufts:Range(0.5, 1.2) * tufts:Sign()
		local flip = tufts:Sign()
		local roll = tufts:Range(-0.35, 0.35)
		local dx, dy, dz = x, y, z
		-- only the ends of the hairs on the texture when it is short, which would be too fine to be seen squeezed together
		local last = cell < THIN and 0.86 or 1
		local first = last - clamp(length / 0.045 + config.curl, 0.2, last - 0.04)
		local previous
		local strip = record and
			{
				cell = cell,
				placed = true,
				is_fixed = true,
				curl = config.curl > 0 and config.curl or nil,
			}
		local height = start

		for i = 0, steps do
			local t = i / steps
			-- how much it stands up here, it falls over toward the tip
			local up = lift * (1 - 0.45 * t)
			local c, s = cos(turn), sin(turn)
			-- turned around the way out of the head
			local ax, ay, az = dy * wz - dz * wy, dz * wx - dx * wz, dx * wy - dy * wx
			local gx, gy, gz = wx * c + ax * s, wy * c + ay * s, wz * c + az * s
			local side_x, side_y, side_z = normalize(dy * gz - dz * gy, dz * gx - dx * gz, dx * gy - dy * gx)
			local px, py, pz = head:Place(dx, dy, dz, height)
			local shape = lerp(0.55, 1, smoothstep(0, 0.3, t)) * (1 - 0.75 * smoothstep(0.6, 1, t) ^ 1.5)
			local half = width * 0.5 * shape
			local lit = shade * lerp(0.62, 1, smoothstep(0, 0.6, t))
			local current = {}
			mesh:SetColor(lit, lit, lit)

			for k = 0, 1 do
				local q = k * 2 - 1
				local rise = roll * half * q
				local nx, ny, nz = normalize(dx + side_x * q * 0.5, dy + side_y * q * 0.5, dz + side_z * q * 0.5)
				current[k] = mesh:Vertex(
					px + side_x * half * q + dx * rise,
					py + side_y * half * q + dy * rise,
					pz + side_z * half * q + dz * rise,
					nx,
					ny,
					nz,
					(cell + 0.5 + flip * 0.49 * q) / CELLS,
					lerp(first, last, t)
				)
			end

			if previous then mesh:Quad(previous[0], previous[1], current[1], current[0]) end

			if strip then
				strip[i + 1] = strips.GetRow(mesh, current[0], nil, current[1], t)
			end

			previous = current
			-- the next place along it
			local radius = sqrt((px - center[1]) ^ 2 + (py - center[2]) ^ 2 + (pz - center[3]) ^ 2)
			local step = length / steps
			local flat = sqrt(max(1 - up * up, 0.05)) * step / radius
			height = height + up * step
			dx, dy, dz = normalize(dx + gx * flat, dy + gy * flat, dz + gz * flat)
			wx, wy, wz = get_way(dx, dy, dz)
			turn = turn + bend
		end

		if strip then record[#record + 1] = strip end
	end

	do
		-- the skin below it is covered by the closed layer, so that none shows between the tufts
		local AROUND, UP = 96, 16
		local rows = {}

		for i = 0, AROUND do
			local yaw = i / AROUND * 360 - 180
			local low, high = get_edges(yaw)
			local is_open = high < 90
			-- the tufts go on above it there
			high = is_open and high - 6 + 3 * sin(i * 2.1) + 2 * sin(i * 5.3) or 90
			rows[i] = {is_there = high > low + 4}

			for j = 0, UP do
				local t = j / UP
				local pitch = lerp(low - 1, high, t)
				local x, y, z = get_direction(yaw, pitch)
				local length = get_length(yaw, pitch)
				local fill = config.curl * length * 0.76 * config.stand
				-- the skin is up to a millimeter above what the head is measured as between its vertices
				local open = smoothstep(0, 0.12, t) * (is_open and 1 - smoothstep(0.85, 1, t) or 1)
				local px, py, pz = head:Place(x, y, z, lerp(-0.0002, 0.0016 + fill, open))
				local shade = lerp(0.34, 0.16, config.curl)
				mesh:SetColor(shade, shade, shade)
				rows[i][j] = mesh:Vertex(
					px,
					py,
					pz,
					x,
					y,
					z,
					(SCALP + 0.02 + 0.96 * abs((i / 8) % 2 - 1)) / CELLS,
					lerp(0.95, is_open and 0.03 or 0.2, t)
				)
			end
		end

		for i = 0, AROUND - 1 do
			if rows[i].is_there and rows[i + 1].is_there then
				for j = 0, UP - 1 do
					mesh:Quad(rows[i][j], rows[i][j + 1], rows[i + 1][j + 1], rows[i + 1][j])
				end
			end
		end
	end

	-- even over the head: a spiral from the top down
	local mean = (config.top + config.sides) / 2
	local width = clamp(4 + mean * 0.26, 5, 14) / 1000
	local count = floor(
		clamp(6200 - mean * 80, 2800, 6000) * config.density * (
				1 + 3.6 * config.curl * smoothstep(5, 40, mean)
			) * level.count
	)

	for i = 1, count do
		local y = 1 - (i - 0.5) / count * 1.75
		local turn = i * 2.39996323 + tufts:Range(-0.3, 0.3)
		local flat = sqrt(max(1 - y * y, 0))
		local x, z = sin(turn) * flat, -cos(turn) * flat
		x, y, z = normalize(
			x + tufts:Range(-0.03, 0.03),
			y + tufts:Range(-0.03, 0.03),
			z + tufts:Range(-0.03, 0.03)
		)
		local yaw, pitch = math.deg(math.atan2(x, -z)), math.deg(math.asin(clamp(y, -1, 1)))
		local low, high = get_edges(yaw)
		local inside = min(pitch - low + tufts:Range(-2.2, 2.2), high - pitch + tufts:Range(-7, 4))

		if inside > 0 then
			-- thinner and shorter at its edges
			local near = smoothstep(0, 12, inside)
			local length = get_length(yaw, pitch)
			local size = lerp(0.5, 1, near) * tufts:Range(0.75, 1.1)
			local pick = tufts:Range(0, 1)
			local cell = pick < 0.66 * lerp(0.4, 1, near)
				and
				DENSE + tufts:Int(0, 3)
				or
				pick < 0.93 and
				THIN + tufts:Int(0, 1)
				or
				LOOSE
			local lift = config.stand * tufts:Range(0.3, 1.1) * lerp(0.35, 1, near)
			-- curls lie on each other
			lift = lift * lerp(1, 0.3, config.curl)
			-- hair of a few millimeters stands on its own
			lift = lerp(max(lift, 0.6), lift, smoothstep(0.006, 0.014, length))
			-- those on curls start anywhere in them, as none of them is long
			local start = config.curl > 0 and
				(
					1 - tufts:Range(0, 1) ^ 2
				) * 0.9 * length * size * config.stand or
				0

			-- only single hairs on the outside of curls
			if start > length * size * 0.45 and cell < THIN then
				cell = THIN + tufts:Int(0, 2)
			end

			length = length * size
			add_card(
				x,
				y,
				z,
				lerp(length, min(length, 0.02), config.curl),
				width * level.width * lerp(1, 0.85, config.curl) * size * tufts:Range(0.8, 1.25) * (
						cell >= THIN and
						1.35 or
						1
					),
				cell,
				lift,
				lerp(0.45, 1, tufts:Range(0, 1)) * lerp(0.75, 1, start / max(length, 0.001)),
				start + lerp(0, 0.0016, near)
			)
		end
	end

	return mesh
end

local function build(config, head)
	local parts = {}

	for i, level in ipairs(LEVELS) do
		local polygon = build_level(config, head, level):Build{static = true, lod_level = i - 1, lod_distance = level.distance}
		polygon:SetKeepDetail(true)
		parts[i] = {mesh = polygon, material = hair.GetMaterial(config.material)}
	end

	return parts
end

hair.AddGenerator(
	"crop",
	{
		category = "short",
		defaults = {
			-- the length of the hair in millimeters
			top = 30,
			sides = 11,
			-- from 0 to 1: how much of it stands up, goes to the right on the top, and parts on the left, how untidy and curly it is,
			-- and how far it has receded and gone from the top
			stand = 0.35,
			sweep = 0,
			part = 0,
			wild = 0,
			curl = 0,
			recede = 0,
			bald = 0,
			density = 1,
			material = "white",
		},
		build = function(config)
			return build(config, hair.Skulls.layered_cut)
		end,
	}
)
hair.AddPreset("short", "crop", "crop", {})
-- on a head of its own instead of being moved to it
hair.OnHead = hair.OnHead or {}
hair.OnHead.crop = build
hair.Strips.crop = function(config, head)
	local record = {}
	build_level(config, head, LEVELS[1], record)
	return record
end
