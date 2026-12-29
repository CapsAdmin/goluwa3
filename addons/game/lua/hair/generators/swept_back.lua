local Random = import("goluwa/math/random.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local hair = import("lua/hair/hair.lua")
local strips = import("lua/hair/strips.lua")
local skull = import("lua/hair/skull.lua")
local sin, cos, rad, exp, floor, sqrt, abs = math.sin, math.cos, math.rad, math.exp, math.floor, math.sqrt, math.abs
-- Breen's skull without the ears, in millimeters from CENTER. A row per 10 degrees of `side` from -80 (his left
-- ear) to 80, a column per 10 degrees of `around` from -20 (the brow is 0, the top 90, the back 180) to 230
local CENTER = {0.003, 0.06, -0.017}
local SKULL = {
	{
		62.7,
		62.6,
		62.5,
		62.5,
		62.5,
		62.5,
		62.6,
		62.7,
		62.8,
		62.9,
		63,
		62.8,
		62.8,
		62.8,
		63.3,
		63.2,
		63.1,
		63,
		63,
		63,
		63,
		63.1,
		63.1,
		63.1,
		63.1,
		63,
	},
	{
		62.7,
		62.4,
		62.2,
		62.3,
		62.7,
		62.8,
		63,
		63.4,
		63.9,
		64.7,
		65.3,
		65.9,
		66.5,
		66.9,
		66.9,
		67.1,
		67.3,
		65.8,
		65.7,
		63.9,
		63.4,
		61.8,
		62.8,
		64.5,
		64.9,
		64.7,
	},
	{
		63.7,
		64.5,
		64.4,
		64.3,
		64.1,
		64.1,
		64.2,
		64.4,
		64.9,
		66,
		66,
		68.3,
		69.5,
		70.1,
		70.1,
		70,
		69.8,
		69.7,
		69.7,
		69.2,
		67.3,
		67.2,
		67.9,
		68.3,
		69.8,
		70.5,
	},
	{
		69,
		68,
		66.9,
		66.5,
		66.5,
		65.2,
		65,
		66.4,
		67.9,
		70.4,
		71,
		70.6,
		72.7,
		73.9,
		73.9,
		74.2,
		74.5,
		72.9,
		72.4,
		73.1,
		73.3,
		72.1,
		71.5,
		71.2,
		72.7,
		74.4,
	},
	{
		74.1,
		74.9,
		74.4,
		72.1,
		71.7,
		71.3,
		71.7,
		72.1,
		72.4,
		72.6,
		74,
		75.2,
		75.8,
		76.5,
		77.3,
		77.1,
		77.4,
		77.5,
		75.9,
		75.1,
		75.7,
		75.2,
		73.9,
		73.5,
		72.8,
		76.2,
	},
	{
		76.1,
		76.2,
		78.1,
		75.9,
		75.5,
		75.6,
		76.7,
		76.8,
		76.1,
		75.2,
		76.3,
		77.4,
		78.6,
		79.2,
		80.9,
		79.9,
		80,
		78.6,
		78.3,
		76.4,
		76.1,
		75.6,
		75.5,
		75.8,
		79.3,
		84.5,
	},
	{
		75.6,
		74.1,
		79.6,
		78.3,
		77.3,
		77.2,
		79.6,
		80.2,
		79.6,
		77.5,
		77.6,
		78.5,
		79.4,
		79.3,
		80.2,
		81.3,
		81.4,
		80.4,
		79.9,
		78.8,
		77.7,
		76.9,
		76,
		79.4,
		81.6,
		88.1,
	},
	{
		83.4,
		75.3,
		80.4,
		79.4,
		78.7,
		79,
		81.5,
		83,
		81.6,
		79.6,
		78.8,
		78.3,
		78.7,
		78.1,
		78.7,
		79.6,
		81.5,
		81,
		80.5,
		79,
		78.1,
		77.3,
		76.5,
		80.1,
		83.7,
		88.7,
	},
	{
		98.5,
		82,
		81.1,
		80.2,
		79.4,
		79.6,
		83,
		83.9,
		82.1,
		80.3,
		78.7,
		77.5,
		77.8,
		78.4,
		79,
		79.4,
		81.9,
		83,
		81.5,
		78.9,
		77.6,
		75.9,
		75.6,
		80.1,
		84.6,
		88.9,
	},
	{
		79.3,
		73.4,
		79.8,
		79.1,
		78.2,
		78.6,
		81.4,
		82.3,
		80.5,
		79.2,
		78.2,
		78.1,
		78.5,
		78.2,
		78.2,
		79.8,
		81.4,
		80.6,
		80.3,
		78.6,
		77.9,
		76.4,
		76.1,
		78.5,
		84.4,
		89,
	},
	{
		74.9,
		74,
		78.7,
		77.6,
		76.6,
		76.8,
		78.8,
		79.7,
		78.8,
		76.4,
		77.1,
		77.9,
		78.8,
		78.9,
		79.5,
		81.2,
		81.5,
		79.9,
		79.3,
		78.4,
		77.1,
		75.9,
		76,
		78.8,
		79.9,
		85.9,
	},
	{
		75.1,
		75.6,
		77.9,
		75.8,
		74.6,
		74.9,
		76.7,
		76.9,
		75.2,
		74.3,
		75.6,
		76.7,
		78.1,
		78.5,
		79.9,
		78.9,
		79.7,
		78.3,
		78,
		76.3,
		75.5,
		74.6,
		74.8,
		75.3,
		77.5,
		81.8,
	},
	{
		73.4,
		73.2,
		72.2,
		73.7,
		71.1,
		71.4,
		71.1,
		71.2,
		71.7,
		71.9,
		73.3,
		74.5,
		74.2,
		76.2,
		76.6,
		76.7,
		76.9,
		77.3,
		75.7,
		74.6,
		74.8,
		74.4,
		73.6,
		72.9,
		73.3,
		74.8,
	},
	{
		71.1,
		70.1,
		69.4,
		68.9,
		68,
		65.1,
		65.2,
		67.4,
		68.4,
		70,
		70.4,
		70.2,
		72,
		72.7,
		73.3,
		73.7,
		73.9,
		72.4,
		72.1,
		73.3,
		73,
		72.1,
		71.6,
		70.8,
		70.3,
		73.3,
	},
	{
		65.3,
		63.4,
		63.2,
		63.1,
		63.2,
		63.7,
		64.1,
		64.4,
		64.9,
		65.7,
		65.7,
		67.8,
		68.9,
		69.4,
		69.8,
		69.4,
		69.3,
		69.2,
		69.2,
		69,
		67.8,
		66.8,
		67.5,
		68.3,
		68.5,
		69.2,
	},
	{
		66.1,
		62.3,
		61.8,
		61,
		61,
		62.1,
		62.8,
		63.4,
		64,
		64.5,
		64.9,
		65.3,
		65.7,
		66.1,
		66.6,
		66.3,
		66.4,
		66.5,
		65.5,
		64.2,
		63.9,
		62.1,
		63.3,
		65.5,
		65.7,
		65.2,
	},
	{
		62.9,
		62.7,
		62.5,
		62.3,
		62.3,
		62.3,
		62.5,
		62.6,
		62.7,
		62.9,
		63,
		63,
		63.1,
		63.2,
		63.2,
		63.2,
		63.5,
		63.5,
		63.6,
		63.7,
		63.8,
		63.8,
		63.8,
		63.9,
		63.9,
		63.9,
	},
}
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

local function bump(x, center, width)
	x = (x - center) / width
	return exp(-x * x)
end

local function get_direction(side, around)
	side, around = rad(side), rad(around)
	return sin(side), cos(side) * sin(around), -cos(side) * cos(around)
end

local function get_angles(x, y, z)
	local around = math.deg(math.atan2(y, -z))

	if around < -90 then around = around + 360 end

	return math.deg(math.asin(clamp(x, -1, 1))), around
end

local function get_skull_radius(side, around)
	local row = clamp((side + 80) / 10, 0, 15.999)
	local column = clamp((around + 20) / 10, 0, 24.999)
	local r, c = floor(row), floor(column)
	local fr, fc = row - r, column - c
	local a, b = SKULL[r + 1], SKULL[r + 2]
	return (
			(
				a[c + 1] * (
					1 - fc
				) + a[c + 2] * fc
			) * (
				1 - fr
			) + (
				b[c + 1] * (
					1 - fc
				) + b[c + 2] * fc
			) * fr
		) / 1000
end

hair.Skulls.swept_back = skull.New(CENTER, {0.0021, 0.0424, -0.0747}, function(x, y, z)
	return get_skull_radius(get_angles(x, y, z))
end)

local function get_hairline(side)
	return 28 - 4 * bump(side, -4, 9) + 8 * bump(abs(side), 36, 12) - 26 * smoothstep(52, 74, abs(side))
end

local ACROSS = 4
-- the cards of one lock, from the scalp out. `side` and `width` are in widths of the lock, `height` in thicknesses
local LOCK = {
	{
		cell = DENSE,
		cells = 4,
		side = 0,
		width = 1.15,
		height = 0,
		tone = 0.5,
		edge = 0.3,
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
		loose = 0.6,
	},
	{
		cell = THIN,
		cells = 2,
		side = -0.15,
		width = 1.2,
		height = 0.8,
		tone = 1,
		edge = 0,
		loose = 1.4,
	},
	{
		cell = THIN,
		cells = 2,
		side = 0.2,
		width = 1.2,
		height = 0.9,
		tone = 1,
		edge = 0,
		loose = 1.8,
	},
}
local WISP = {
	{
		cell = DENSE,
		cells = 4,
		side = 0,
		width = 0.7,
		height = 0,
		tone = 1,
		edge = 0.3,
		loose = 0.4,
	},
	{
		cell = THIN,
		cells = 2,
		side = 0,
		width = 1.3,
		height = 0.2,
		tone = 1,
		edge = 0,
		loose = 1.5,
	},
	{
		cell = LOOSE,
		cells = 1,
		side = 0,
		width = 2.2,
		height = 0.3,
		tone = 1,
		edge = 0,
		loose = 2.5,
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
local HAIRLINE = {
	{
		cell = THIN,
		cells = 2,
		side = 0,
		width = 1,
		height = 0,
		tone = 1,
		edge = 0,
		loose = 0.6,
	},
	{
		cell = THIN,
		cells = 2,
		side = 0.3,
		width = 1,
		height = 0.2,
		tone = 1,
		edge = 0,
		loose = 1,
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

hair.AddGenerator(
	"swept_back",
	{
		category = "breen",
		defaults = {
			volume = 0.024,
			parting = -24,
			width = 0.021,
			thickness = 0.008,
			wisps = true,
			material = "white",
		},
		build = function(config, record)
			local rng = Random.New(config.seed)
			local mesh = MeshBuilder.New()
			local strands = rng:Fork("strands")
			local parting = config.parting

			-- how high the hair stands over the skull
			local function get_volume(side, around)
				local rise = smoothstep(get_hairline(side) + 5, 78, around)
				local fall = 1 - 0.78 * smoothstep(95, 205, around)
				local top = bump(side, 2, 46) * rise * fall
				local part = 1 - 0.4 * bump(side, parting, 6) * (1 - smoothstep(70, 110, around))
				return 0.004 + config.volume * top * part
			end

			-- `points` are {side, around, height over the hair's volume}, or over the skull with `free`
			local function add_lock(points, width, thickness, options)
				options = options or {}
				local count = #points
				local steps = options.steps or 16
				local controls = {}

				for i, point in ipairs(points) do
					local x, y, z = get_direction(point[1], point[2])
					local height = point[3]

					if not options.free and i > 1 then
						height = height + get_volume(point[1], point[2])
					end

					local radius = get_skull_radius(point[1], point[2]) + height
					controls[i] = {CENTER[1] + x * radius, CENTER[2] + y * radius, CENTER[3] + z * radius}
				end

				local path = {}

				for i = 0, steps do
					local t = i / steps * (count - 1)
					local segment = math.min(floor(t), count - 2)
					t = t - segment
					local a, b, c, d = controls[math.max(segment, 1)],
					controls[segment + 1],
					controls[segment + 2],
					controls[math.min(segment + 3, count)]
					path[i] = {
						catmull(a[1], b[1], c[1], d[1], t),
						catmull(a[2], b[2], c[2], d[2], t),
						catmull(a[3], b[3], c[3], d[3], t),
					}
				end

				local rows = {}

				for i = 0, steps do
					local p, n, q = path[i], path[math.min(i + 1, steps)], path[math.max(i - 1, 0)]
					local tx, ty, tz = n[1] - q[1], n[2] - q[2], n[3] - q[3]
					local l = sqrt(tx * tx + ty * ty + tz * tz)
					tx, ty, tz = tx / l, ty / l, tz / l
					local ox, oy, oz = p[1] - CENTER[1], p[2] - CENTER[2], p[3] - CENTER[3]
					local d = ox * tx + oy * ty + oz * tz
					ox, oy, oz = ox - tx * d, oy - ty * d, oz - tz * d
					l = sqrt(ox * ox + oy * oy + oz * oz)
					ox, oy, oz = ox / l, oy / l, oz / l
					rows[i] = {p, ty * oz - tz * oy, tz * ox - tx * oz, tx * oy - ty * ox, ox, oy, oz}
				end

				local root = options.root or 0.65
				local lock_tone = strands:Range(0.8, 1)

				for _, card in ipairs(options.cards or LOCK) do
					local cell = card.cell + strands:Int(0, card.cells - 1)
					local flip = strands:Sign()
					local lateral = (card.side + strands:Range(-0.12, 0.12)) * width
					local spread = strands:Range(-0.3, 0.3) * width * card.loose
					local rise = strands:Range(0, 0.6) * thickness * card.loose
					local roll = strands:Range(-0.25, 0.25) * card.loose
					local tone = card.tone * lock_tone * strands:Range(0.93, 1)
					local previous
					local strip = record and {cell = cell}

					for i = 0, steps do
						local t = i / steps
						local row = rows[i]
						local p, wx, wy, wz, ox, oy, oz = row[1], row[2], row[3], row[4], row[5], row[6], row[7]
						local shape = (root + (1 - root) * smoothstep(0, 0.3, t)) * (1 - 0.7 * smoothstep(0.35, 1, t))
						local w = width * 0.5 * card.width * shape
						local grown = smoothstep(0, 0.3, t)
						local across = lateral * shape + spread * t * t
						local up = thickness * card.height * grown * (1 - 0.5 * t) + rise * t * t
						local current = {}

						for j = 0, ACROSS do
							local x = j / ACROSS * 2 - 1
							local shade = tone * (1 - card.edge * x * x) * (0.7 + 0.3 * smoothstep(0, 0.3, t))
							mesh:SetColor(shade, shade, shade)
							local s = across + w * x
							local h = up + thickness * 0.55 * shape * grown * (1 - x * x) + roll * w * x
							current[j] = mesh:Vertex(
								p[1] + wx * s + ox * h,
								p[2] + wy * s + oy * h,
								p[3] + wz * s + oz * h,
								ox + wx * (x * 0.55 + card.side * 0.5),
								oy + wy * (x * 0.55 + card.side * 0.5),
								oz + wz * (x * 0.55 + card.side * 0.5),
								(cell + 0.5 + flip * 0.49 * x) / CELLS,
								t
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

			-- the hair under the locks, so no scalp shows between them
			do
				mesh:SetColor(0.45, 0.45, 0.46)
				local rows = {}

				for i = 0, 36 do
					local side = -80 + i / 36 * 160
					local from = get_hairline(side) + 1
					local to = 212 - 14 * smoothstep(30, 70, abs(side))
					rows[i] = {}

					for j = 0, 48 do
						local t = j / 48
						local around = from + (to - from) * t
						local edge = smoothstep(0, 0.1, t) * (
								1 - smoothstep(0.8, 1, t)
							) * (
								1 - 0.6 * smoothstep(64, 80, abs(side))
							)
						local radius = get_skull_radius(side, around) - 0.0015 + (
								get_volume(side, around) * 0.8 + 0.001
							) * edge
						local x, y, z = get_direction(side, around)
						rows[i][j] = mesh:Vertex(
							CENTER[1] + x * radius,
							CENTER[2] + y * radius,
							CENTER[3] + z * radius,
							x,
							y,
							z,
							(SCALP + 0.02 + 0.96 * abs((i / 6) % 2 - 1)) / CELLS,
							t
						)
					end
				end

				for i = 0, 35 do
					for j = 0, 47 do
						mesh:Quad(rows[i][j], rows[i][j + 1], rows[i + 1][j + 1], rows[i + 1][j])
					end
				end

				if record then strips.AddSheet(record, mesh, rows, 36, 0, 48) end

				mesh:BuildNormals()
			end

			local W, T = config.width, config.thickness
			-- down the back of the head to the nape
			local nape = rng:Fork("nape")

			for layer = 0, 2 do
				for i = -4, 4 do
					local side = (i + (layer % 2) * 0.5) * 12.5 + nape:Range(-2, 2)
					local start = 172 - layer * 24 + nape:Range(-5, 5)
					local length = 44 + nape:Range(-6, 8)
					local drift = nape:Range(-7, 7)
					add_lock(
						{
							{side, start, -0.004},
							{side + drift * 0.2, start + length * 0.35, 0.002},
							{side + drift * 0.8, start + length * 0.7, 0.003},
							{side + drift * 1.6, start + length, 0.004 + nape:Range(0, 0.009)},
						},
						W * nape:Range(1, 1.35),
						T * 0.75,
						{steps = 12}
					)
				end
			end

			-- the sides, back over the ears
			local sides = rng:Fork("sides")

			for _, s in ipairs{-1, 1} do
				for i = 0, 4 do
					local k = i / 4
					local lift = sides:Range(0, 0.003)
					add_lock(
						{
							{s * (
								68 - 14 * k
							), 2 + 27 * k, -0.002},
							{s * (
								76 - 15 * k
							), 34 + 14 * k, 0.001 + lift},
							{s * (
								79 - 17 * k
							), 105 - 5 * k, 0.003 + lift},
							{s * (
								67 - 14 * k
							), 165 - 8 * k, 0.004 + lift},
							{
								s * (
									52 - 9 * k + sides:Range(-3, 3)
								),
								190 - 4 * k,
								0.007 + sides:Range(0, 0.008),
							},
						},
						W * sides:Range(0.9, 1.2),
						T * 0.75,
						{root = 0.2}
					)
				end
			end

			-- the crown
			local crown = rng:Fork("crown")

			for layer = 0, 1 do
				for i = -4, 4 do
					local side = (i + layer * 0.5) * 12 + crown:Range(-3, 3)
					local start = 104 - layer * 28 + crown:Range(-6, 6)
					local drift = crown:Range(-10, 10)
					add_lock(
						{
							{side, start, -0.006},
							{side + drift * 0.1, start + 26, 0.003},
							{side + drift * 0.5, start + 56, 0.005},
							{side + drift, start + 82 + crown:Range(-6, 6), 0.007 + crown:Range(0, 0.012)},
						},
						W * crown:Range(1, 1.5),
						T
					)
				end
			end

			-- up from the hairline and back, away from the parting
			local front = rng:Fork("front")

			for i = 0, 11 do
				local side = parting + 3 + i * 7.4 + front:Range(-1.5, 1.5)
				local line = get_hairline(side)
				local big = i % 3 == 0
				local sweep = 13 - i * 0.5 + front:Range(-5, 6)
				local reach = front:Range(-14, 14)
				local lift = big and 0.005 or front:Range(0, 0.002)
				add_lock(
					{
						{side, line - 2, -0.002},
						{side - 1, line + 13, 0.001 + lift},
						{side + sweep * 0.3, 80, 0.003 + lift},
						{side + sweep, 122 + reach * 0.5, 0.004 + lift},
						{side + sweep * 1.8, 154 + reach, 0.007 + lift + front:Range(0, 0.008)},
					},
					W * (big and front:Range(1.4, 1.65) or front:Range(0.75, 1.1)),
					T * (big and 1.25 or 0.9),
					{steps = 22}
				)
			end

			for i = 0, 5 do
				local side = parting - 3 - i * 6.5 + front:Range(-1, 1)
				local line = get_hairline(side)
				local big = i % 2 == 0
				add_lock(
					{
						{side, line - 2, -0.002},
						{side - 4, line + 14, big and
						0.008 or
						0.004},
						{side - 13, 74, big and
						0.008 or
						0.005},
						{side - 17, 116, 0.004},
						{side - 13, 148 + front:Range(-10, 12), 0.008 + front:Range(0, 0.006)},
					},
					W * (big and front:Range(1.25, 1.45) or front:Range(0.75, 0.95)),
					T * (big and 1.2 or 0.9),
					{steps = 22}
				)
			end

			-- where the two sides leave each other behind the parting
			for i = 0, 2 do
				local side = parting - 7 + i * 7
				add_lock(
					{
						{side, 52, -0.004},
						{side, 72, 0.004},
						{side - 2, 110, 0.005},
						{side - 3 + i * 3, 146 + front:Range(-6, 8), 0.007 + front:Range(0, 0.005)},
					},
					W * 1.2,
					T
				)
			end

			if config.wisps then
				-- the strands that fall past the temple on the parting's side
				add_lock(
					{
						{parting + 2, 66, 0.008},
						{parting - 6, 50, 0.022},
						{parting - 19, 32, 0.026},
						{parting - 25, 10, 0.019},
						{parting - 25, -12, 0.013},
						{parting - 20, -34, 0.012},
					},
					0.014,
					0.005,
					{free = true, steps = 18, cards = WISP}
				)
				add_lock(
					{
						{parting + 4, 62, 0.008},
						{parting - 1, 46, 0.018},
						{parting - 9, 30, 0.020},
						{parting - 14, 12, 0.014},
						{parting - 14, -4, 0.010},
					},
					0.006,
					0.003,
					{free = true, steps = 18, cards = WISP}
				)

				-- and the ones that fly off the crown and the back of the head
				for _, wisp in ipairs{
					{0.012, {{-6, 80, 0.018}, {0, 98, 0.040}, {8, 112, 0.056}, {10, 119, 0.078}}},
					{
						0.010,
						{{-30, 74, 0.016}, {-34, 92, 0.036}, {-34, 104, 0.050}, {-28, 109, 0.068}},
					},
					{0.011, {{20, 105, 0.016}, {28, 128, 0.036}, {33, 143, 0.052}, {32, 148, 0.074}}},
					{0.010, {{34, 130, 0.010}, {42, 152, 0.024}, {46, 166, 0.040}, {48, 168, 0.060}}},
					{0.009, {{44, 160, 0.006}, {50, 180, 0.016}, {54, 194, 0.030}, {58, 196, 0.046}}},
					{
						0.009,
						{{-38, 140, 0.010}, {-44, 164, 0.024}, {-46, 178, 0.038}, {-48, 180, 0.054}},
					},
					{0.008, {{8, 165, 0.010}, {12, 186, 0.018}, {10, 200, 0.030}, {4, 203, 0.046}}},
				} do
					add_lock(wisp[2], wisp[1], wisp[1] * 0.45, {free = true, steps = 18, cards = WISP})
				end
			end

			local loose = rng:Fork("loose")

			for i = 0, 34 do
				local side = -56 + i * 3.3 + loose:Range(-1, 1)
				local line = get_hairline(side)
				add_lock(
					{
						{side, line - loose:Range(2, 6), -0.0005},
						{side + loose:Range(-1, 2), line + 10, 0.001},
						{side + loose:Range(-3, 5), line + 26, 0.002},
					},
					0.011,
					0.002,
					{steps = 8, cards = HAIRLINE}
				)
			end

			if config.wisps then
				for _ = 1, 60 do
					local side, around = loose:Range(-62, 62), loose:Range(45, 165)
					local drift, length = loose:Range(-14, 14), loose:Range(30, 62)
					add_lock(
						{
							{side, around, 0.001},
							{side + drift * 0.3, around + length * 0.4, 0.008 + loose:Range(0, 0.004)},
							{side + drift, around + length, 0.009 + loose:Range(0, 0.012)},
						},
						loose:Range(0.012, 0.026),
						0.003,
						{steps = 10, cards = FLYAWAY}
					)
				end
			end

			return {
				{mesh = mesh:Build{static = true}, material = hair.GetMaterial(config.material)},
			}
		end,
	}
)
hair.AddPreset("breen", "swept_back", "swept_back", {})
hair.Strips.swept_back = function(config)
	local record = {}
	hair.generators.swept_back.build(config, record)
	return record
end
