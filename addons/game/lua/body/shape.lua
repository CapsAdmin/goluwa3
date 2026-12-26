local iso = import("goluwa/render3d/model/iso_surface.lua")
local trace_break = import("goluwa/jit/tracebreak.lua")
local abs, sqrt, exp, min, max, cos, sin = math.abs, math.sqrt, math.exp, math.min, math.max, math.cos, math.sin
local ellipsoid, cone, union, cut = iso.Ellipsoid, iso.Cone, iso.SmoothUnion, iso.SmoothCut
-- a male body as a distance field, in the meters of a person of 1.83 m standing with the arms half down: x is forward,
-- y up, and z the right side, which the left mirrors. The joints are those of the skeleton
local shape = {}
-- the characters are this much of the size of a person
shape.Scale = 0.75
local J = {
	hip = {0.0136, 0.9796, 0.0988},
	knee = {-0.01, 0.527, 0.1012},
	ankle = {-0.046, 0.1087, 0.1033},
	ball = {0.0996, 0.0123, 0.111},
	shoulder = {-0.05, 1.4855, 0.196},
	elbow = {-0.0636, 1.259, 0.3877},
	wrist = {-0.0597, 1.0363, 0.576},
}
shape.Joints = J
-- the joints of each finger, how far it is spread from how the skeleton has it, and how thick it is
local FINGERS = {
	{
		bone = "Finger1",
		spread = 0.13,
		r = 0.0094,
		{-0.0289, 0.9652, 0.6451},
		{-0.0284, 0.9232, 0.6569},
		{-0.0315, 0.8955, 0.6552},
		tip = 0.023,
	},
	{
		bone = "Finger2",
		spread = 0.03,
		r = 0.0096,
		{-0.0519, 0.9671, 0.6467},
		{-0.054, 0.9245, 0.6561},
		{-0.0564, 0.8941, 0.6517},
		tip = 0.025,
	},
	{
		bone = "Finger3",
		spread = -0.07,
		r = 0.0091,
		{-0.0737, 0.9683, 0.6489},
		{-0.0776, 0.9293, 0.6488},
		{-0.0793, 0.9, 0.6413},
		tip = 0.023,
	},
	{
		bone = "Finger4",
		spread = -0.18,
		r = 0.0081,
		{-0.0931, 0.9668, 0.6439},
		{-0.0988, 0.934, 0.6413},
		{-0.0983, 0.9175, 0.6331},
		tip = 0.02,
	},
	{
		bone = "Finger0",
		spread = 0.1,
		r = 0.0118,
		{-0.0269, 1.0149, 0.5853},
		{0.0008, 0.9788, 0.5864},
		{0.0137, 0.9512, 0.5895},
		tip = 0.026,
	},
}

local function normalize(x, y, z)
	local l = sqrt(x * x + y * y + z * z)
	return x / l, y / l, z / l
end

local function cross(ax, ay, az, bx, by, bz)
	return ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
end

-- out of the back of the hand
local palm_x, palm_y, palm_z = 0, 0.714, 0.7

-- a point turned around the first joint of a finger in the plane of the palm: the fingers are made spread, so that the
-- skin between them has room, and put back by the weights of the skin
function shape.Spread(finger, x, y, z, back)
	local a = back and -finger.spread or finger.spread
	local o = finger[1]
	local c, s = cos(a), sin(a)
	local dx, dy, dz = x - o[1], y - o[2], z - o[3]
	local kx, ky, kz = palm_x, palm_y, palm_z
	local along = (dx * kx + dy * ky + dz * kz) * (1 - c)
	local cx, cy, cz = cross(kx, ky, kz, dx, dy, dz)
	return o[1] + dx * c + cx * s + kx * along,
	o[2] + dy * c + cy * s + ky * along,
	o[3] + dz * c + cz * s + kz * along
end

for _, finger in ipairs(FINGERS) do
	local a, b = finger[2], finger[3]
	local dx, dy, dz = normalize(b[1] - a[1], b[2] - a[2], b[3] - a[3])
	finger[4] = {b[1] + dx * finger.tip, b[2] + dy * finger.tip, b[3] + dz * finger.tip}
	finger.spread_joints = {}

	for i = 1, 4 do
		finger.spread_joints[i] = {shape.Spread(finger, finger[i][1], finger[i][2], finger[i][3])}
	end
end

shape.Fingers = FINGERS

-- values at stations along an axis, read back smoothly
local function profile(stations)
	local count = #stations
	local columns = #stations[1] - 1
	local slopes = {}

	for i = 1, count do
		slopes[i] = {}
		local a, b = stations[max(i - 1, 1)], stations[min(i + 1, count)]

		for c = 1, columns do
			slopes[i][c] = (b[c + 1] - a[c + 1]) / (b[1] - a[1])
		end
	end

	local from, step = stations[1][1], 0.004
	local steps = math.ceil((stations[count][1] - from) / step)
	local tables = {}

	for c = 1, columns do
		local values = {}
		local i = 1

		for n = 0, steps do
			local s = min(from + n * step, stations[count][1])

			while i < count - 1 and s > stations[i + 1][1] do
				i = i + 1
			end

			local a, b = stations[i], stations[i + 1]
			local h = b[1] - a[1]
			local t = (s - a[1]) / h
			local t2, t3 = t * t, t * t * t
			values[n] = (
					2 * t3 - 3 * t2 + 1
				) * a[c + 1] + (
					t3 - 2 * t2 + t
				) * h * slopes[i][c] + (
					3 * t2 - 2 * t3
				) * b[c + 1] + (
					t3 - t2
				) * h * slopes[i + 1][c]
		end

		values[steps + 1] = values[steps]
		tables[c] = values
	end

	return function(column, s)
		local n = (s - from) / step

		if n <= 0 then return tables[column][0] end

		if n >= steps then return tables[column][steps] end

		local i = n - n % 1
		local values = tables[column]
		return values[i] + (values[i + 1] - values[i]) * (n - i)
	end
end

-- how far a point is out of an ellipse, by the steepness of the field there
local function ellipse(u, v, ru, rv)
	local k0 = sqrt((u / ru) ^ 2 + (v / rv) ^ 2)
	local k1 = sqrt((u / (ru * ru)) ^ 2 + (v / (rv * rv)) ^ 2)

	if k1 < 1e-9 then return -min(ru, rv) end

	return k0 * (k0 - 1) / k1
end

-- something with a side at distance d and an end at distance over
local function ended(d, over)
	if d > 0 and over > 0 then return sqrt(d * d + over * over) end

	return max(d, over)
end

-- a limb along a line from a towards b: stations of {along, forward offset, outward offset, forward radius, outward radius}
local function limb(a, b, stations)
	local dx, dy, dz = normalize(b[1] - a[1], b[2] - a[2], b[3] - a[3])
	-- forward is x, square to the line, and outward is square to both
	local ux, uy, uz = normalize(1 - dx * dx, -dx * dy, -dx * dz)
	local vx, vy, vz = cross(ux, uy, uz, dx, dy, dz)

	if vz < 0 then vx, vy, vz = -vx, -vy, -vz end

	local read = profile(stations)
	local first, last = stations[1][1], stations[#stations][1]
	local self = {}

	function self.Local(x, y, z)
		x, y, z = x - a[1], y - a[2], z - a[3]
		return x * dx + y * dy + z * dz,
		x * ux + y * uy + z * uz,
		x * vx + y * vy + z * vz
	end

	function self.World(s, u, v)
		return a[1] + dx * s + ux * u + vx * v,
		a[2] + dy * s + uy * u + vy * v,
		a[3] + dz * s + uz * u + vz * v
	end

	function self.Distance(x, y, z)
		local s, u, v = self.Local(x, y, z)
		local d = ellipse(u - read(1, s), v - read(2, s), read(3, s), read(4, s))
		return ended(d, max(first - s, s - last))
	end

	return self
end

local upper_arm = limb(
	J.shoulder,
	J.elbow,
	{
		{-0.045, 0, -0.004, 0.02, 0.02},
		{-0.015, 0, -0.002, 0.037, 0.035},
		{0.03, 0, -0.002, 0.047, 0.037},
		{0.08, 0, -0.001, 0.048, 0.038},
		{0.14, 0.001, 0, 0.046, 0.037},
		{0.2, 0.001, 0, 0.044, 0.038},
		{0.255, 0, 0, 0.038, 0.036},
		{0.297, 0, 0, 0.036, 0.036},
		{0.32, 0, 0, 0.034, 0.034},
	}
)
local lower_arm = limb(
	J.elbow,
	J.wrist,
	{
		{-0.025, 0, 0, 0.034, 0.034},
		{0, 0, 0, 0.038, 0.036},
		{0.04, 0.004, 0.002, 0.045, 0.038},
		{0.08, 0.004, 0.002, 0.045, 0.037},
		{0.14, 0.002, 0.001, 0.039, 0.032},
		{0.2, 0, 0, 0.032, 0.026},
		{0.25, 0, 0, 0.0285, 0.0215},
		{0.292, 0, 0, 0.029, 0.0195},
		{0.31, 0, 0, 0.03, 0.018},
	}
)
local thigh = limb(
	J.hip,
	J.knee,
	{
		{-0.09, -0.012, -0.03, 0.03, 0.025},
		{-0.04, -0.012, -0.016, 0.07, 0.06},
		{0.02, -0.01, -0.006, 0.089, 0.079},
		{0.07, -0.008, -0.002, 0.092, 0.082},
		{0.15, -0.002, 0, 0.087, 0.079},
		{0.25, 0.004, 0, 0.076, 0.069},
		{0.35, 0.004, 0, 0.063, 0.058},
		{0.41, 0.002, 0, 0.056, 0.053},
		{0.453, 0, 0, 0.053, 0.05},
		{0.48, -0.002, 0, 0.05, 0.048},
	}
)
local shin = limb(
	J.knee,
	J.ankle,
	{
		{-0.025, 0, 0, 0.05, 0.049},
		{0.02, -0.003, 0, 0.05, 0.049},
		{0.06, -0.008, 0, 0.05, 0.049},
		{0.11, -0.012, 0.001, 0.053, 0.05},
		{0.16, -0.012, 0.001, 0.051, 0.048},
		{0.22, -0.008, 0, 0.044, 0.041},
		{0.29, -0.002, 0, 0.036, 0.033},
		{0.36, 0.002, 0, 0.033, 0.028},
		{0.42, 0.004, 0, 0.037, 0.03},
		{0.44, 0.004, 0, 0.037, 0.03},
	}
)
-- over the height: the middle, how far it goes to the side, forward and back, and how square it is
local torso = profile{
	{0.88, 0, 0.09, 0.06, 0.07, 2},
	{0.93, 0, 0.145, 0.086, 0.1, 2.1},
	{0.98, 0, 0.163, 0.099, 0.114, 2.2},
	{1.04, 0, 0.158, 0.105, 0.105, 2.3},
	{1.1, -0.005, 0.151, 0.107, 0.098, 2.3},
	{1.16, -0.01, 0.147, 0.108, 0.094, 2.3},
	{1.22, -0.013, 0.147, 0.11, 0.097, 2.3},
	{1.3, -0.018, 0.151, 0.111, 0.106, 2.3},
	{1.38, -0.022, 0.157, 0.112, 0.108, 2.3},
	{1.44, -0.028, 0.15, 0.105, 0.104, 2.2},
	{1.49, -0.04, 0.125, 0.088, 0.082, 2.1},
	{1.53, -0.05, 0.085, 0.076, 0.064, 2},
	{1.56, -0.055, 0.06, 0.066, 0.055, 2},
}

local function torso_distance(x, y, z)
	local w, n = torso(2, y), torso(5, y)
	local dx = x - torso(1, y)
	local d = dx > 0 and torso(3, y) or torso(4, y)
	local q = ((abs(dx) / d) ^ n + (z / w) ^ n) ^ (1 / n)

	if q < 1e-6 then return -min(w, d) end

	local r = sqrt(dx * dx + z * z)
	local out = r - r / q
	return ended(out, max(0.88 - y, y - 1.56))
end

shape.TorsoDistance = torso_distance

-- 1 at a height and 0 further from it than a reach
local function window(y, at, reach)
	local t = 1 - ((y - at) / reach) ^ 2
	return t > 0 and t * t or 0
end

local function groove(z, width)
	return exp(-(z / width) ^ 2)
end

-- an ellipsoid along a limb
local function muscle(d, part, x, y, z, s, u, v, rs, ru, rv, k)
	local ps, pu, pv = part.Local(x, y, z)
	return union(d, ellipsoid(ps - s, pu - u, pv - v, rs, ru, rv), k)
end

local function trunk(x, y, z)
	trace_break()
	local d = torso_distance(x, y, z)

	if d > 0.25 then return d - 0.06 end

	-- chest, back and seat
	d = union(d, ellipsoid(x - 0.022, y - 1.396, z - 0.072, 0.06, 0.075, 0.092), 0.04)
	d = union(d, ellipsoid(x + 0.055, y - 1.33, z - 0.105, 0.058, 0.115, 0.046), 0.04)
	d = union(d, ellipsoid(x + 0.09, y - 1.41, z - 0.08, 0.034, 0.085, 0.058), 0.04)
	d = union(d, ellipsoid(x + 0.045, y - 0.95, z - 0.078, 0.07, 0.1, 0.074), 0.05)
	d = union(d, ellipsoid(x - 0.05, y - 1.17, z - 0.032, 0.036, 0.15, 0.04), 0.04)
	d = union(d, ellipsoid(x + 0.055, y - 1.15, z - 0.04, 0.036, 0.15, 0.036), 0.04)
	-- the shoulders go up into the neck
	d = union(d, cone(x, y, z, -0.066, 1.585, 0.024, -0.055, 1.487, 0.165, 0.036, 0.032), 0.05)
	d = union(d, cone(x, y, z, 0.036, 1.5, 0.018, -0.016, 1.52, 0.16, 0.008, 0.009), 0.025)

	if x < -0.02 then
		d = d + 0.011 * groove(z, 0.013) * window(y, 1.23, 0.24) + 0.022 * groove(z, 0.014) * window(y, 0.93, 0.08)
	else
		d = d + 0.003 * groove(z, 0.016) * window(y, 1.39, 0.09) + 0.0012 * groove(z, 0.014) * window(y, 1.2, 0.09)
		d = d + 0.006 * exp(-(z * z + (y - 1.105) ^ 2) / 0.00006)
	end

	return d
end

local function neck(x, y, z)
	trace_break()
	local d = cone(x, y, z, -0.056, 1.48, 0, -0.018, 1.69, 0, 0.063, 0.057)
	d = union(d, cone(x, y, z, 0.016, 1.505, 0.014, -0.028, 1.67, 0.056, 0.009, 0.013), 0.02)
	return union(d, ellipsoid(x - 0.028, y - 1.585, z, 0.012, 0.018, 0.011), 0.02)
end

local function arm(x, y, z)
	trace_break()
	local d = union(upper_arm.Distance(x, y, z), lower_arm.Distance(x, y, z), 0.02)
	d = muscle(d, upper_arm, x, y, z, 0.065, 0, 0.007, 0.08, 0.047, 0.034, 0.03)
	d = muscle(d, upper_arm, x, y, z, 0.165, 0.022, -0.004, 0.08, 0.03, 0.031, 0.025)
	d = muscle(d, upper_arm, x, y, z, 0.13, -0.02, 0.002, 0.1, 0.032, 0.034, 0.025)
	d = muscle(d, lower_arm, x, y, z, 0.06, 0.02, 0.006, 0.09, 0.028, 0.03, 0.025)
	return muscle(d, lower_arm, x, y, z, -0.006, -0.026, 0.006, 0.02, 0.014, 0.014, 0.02)
end

local function leg(x, y, z)
	trace_break()
	local d = union(thigh.Distance(x, y, z), shin.Distance(x, y, z), 0.02)
	d = muscle(d, thigh, x, y, z, 0.2, 0.03, 0.022, 0.19, 0.058, 0.055, 0.03)
	d = muscle(d, thigh, x, y, z, 0.385, 0.026, -0.028, 0.06, 0.028, 0.026, 0.025)
	d = muscle(d, thigh, x, y, z, 0.37, 0.024, 0.027, 0.07, 0.028, 0.024, 0.025)
	d = muscle(d, thigh, x, y, z, 0.24, -0.03, 0.004, 0.18, 0.05, 0.05, 0.03)
	d = muscle(d, thigh, x, y, z, 0.448, 0.043, 0, 0.026, 0.015, 0.022, 0.02)
	d = muscle(d, shin, x, y, z, 0.12, -0.033, -0.018, 0.085, 0.03, 0.028, 0.02)
	d = muscle(d, shin, x, y, z, 0.105, -0.031, 0.02, 0.08, 0.029, 0.027, 0.02)
	d = muscle(d, shin, x, y, z, 0.05, 0.034, 0, 0.022, 0.014, 0.014, 0.02)
	d = muscle(d, shin, x, y, z, 0.33, -0.034, 0, 0.09, 0.011, 0.009, 0.02)
	return d
end

local TOES = {
	{0.105, 0.019, 0.086, 0.151, 0.0145, 0.086, 0.0165, 0.0135},
	{0.105, 0.017, 0.107, 0.149, 0.011, 0.107, 0.0115, 0.0095},
	{0.099, 0.016, 0.122, 0.139, 0.01, 0.124, 0.011, 0.009},
	{0.09, 0.015, 0.136, 0.126, 0.0095, 0.139, 0.0105, 0.0085},
	{0.078, 0.014, 0.148, 0.11, 0.009, 0.152, 0.01, 0.0085},
}

local function foot(x, y, z)
	trace_break()
	local d = ellipsoid(x + 0.078, y - 0.034, z - 0.102, 0.036, 0.038, 0.031)
	d = union(d, cone(x, y, z, -0.045, 0.085, 0.102, 0.045, 0.045, 0.106, 0.036, 0.026), 0.035)
	d = union(d, cone(x, y, z, -0.06, 0.028, 0.112, 0.055, 0.022, 0.126, 0.026, 0.022), 0.03)
	d = union(d, ellipsoid(x - 0.077, y - 0.022, z - 0.112, 0.045, 0.024, 0.044), 0.025)
	d = union(d, ellipsoid(x + 0.036, y - 0.118, z - 0.077, 0.013, 0.016, 0.008), 0.015)
	d = union(d, ellipsoid(x + 0.045, y - 0.108, z - 0.13, 0.013, 0.016, 0.008), 0.015)
	local toes = 1

	for i = 1, #TOES do
		local t = TOES[i]
		toes = union(toes, cone(x, y, z, t[1], t[2], t[3], t[4], t[5], t[6], t[7], t[8]), 0.004)
	end

	d = union(d, toes, 0.012)
	-- flat below
	return cut(d, y - 0.0015, 0.008)
end

local function hand(x, y, z)
	trace_break()
	local w = J.wrist
	local d = 1

	for i = 1, 4 do
		local finger = FINGERS[i]
		local j = finger.spread_joints
		local a, b, c, e, r = j[1], j[2], j[3], j[4], finger.r
		-- the bones of the palm lie over the middle of it
		local px, py, pz = w[1] + (a[1] - w[1]) * 0.25,
		w[2] + (a[2] - w[2]) * 0.12,
		w[3] + (a[3] - w[3]) * 0.12
		d = union(d, cone(x, y, z, px, py, pz, a[1], a[2], a[3], 0.0155, r + 0.0025), 0.014)
		local f = cone(x, y, z, a[1], a[2], a[3], b[1], b[2], b[3], r + 0.0008, r)
		f = union(f, cone(x, y, z, b[1], b[2], b[3], c[1], c[2], c[3], r, r * 0.9), 0.003)
		f = union(f, cone(x, y, z, c[1], c[2], c[3], e[1], e[2], e[3], r * 0.9, r * 0.74), 0.003)
		d = union(d, f, 0.006)
	end

	local thumb = FINGERS[5]
	local j, r = thumb.spread_joints, thumb.r
	local a, b, c, e = j[1], j[2], j[3], j[4]
	d = union(
		d,
		cone(
			x,
			y,
			z,
			w[1] + 0.012,
			w[2] - 0.008,
			w[3] + 0.004,
			a[1],
			a[2],
			a[3],
			0.016,
			0.0165
		),
		0.02
	)
	d = union(d, cone(x, y, z, a[1], a[2], a[3], b[1], b[2], b[3], 0.0165, r), 0.018)
	d = union(d, cone(x, y, z, b[1], b[2], b[3], c[1], c[2], c[3], r, r * 0.95), 0.004)
	d = union(d, cone(x, y, z, c[1], c[2], c[3], e[1], e[2], e[3], r * 0.95, r * 0.74), 0.004)
	-- the pads of the palm, at the thumb and at the outer edge
	d = union(d, ellipsoid(x + 0.036, y - 0.993, z - 0.594, 0.018, 0.026, 0.022), 0.02)
	return union(d, ellipsoid(x + 0.082, y - 0.996, z - 0.604, 0.013, 0.028, 0.026), 0.02)
end

local function head(x, y, z)
	trace_break()
	local d = ellipsoid(x + 0.008, y - 1.742, z, 0.1, 0.09, 0.077)
	d = union(d, ellipsoid(x - 0.036, y - 1.685, z, 0.062, 0.088, 0.06), 0.04)
	d = union(d, cone(x, y, z, 0.075, 1.612, 0.01, 0, 1.655, 0.052, 0.014, 0.014), 0.03)
	d = union(d, ellipsoid(x - 0.083, y - 1.612, z, 0.014, 0.015, 0.02), 0.02)
	-- brows, sockets and the closed shapes of the eyes, cheeks
	d = union(d, cone(x, y, z, 0.097, 1.733, 0.012, 0.074, 1.735, 0.05, 0.007, 0.006), 0.02)
	d = cut(d, ellipsoid(x - 0.105, y - 1.713, z - 0.034, 0.018, 0.013, 0.021), 0.024)
	d = union(d, iso.Sphere(x - 0.078, y - 1.712, z - 0.032, 0.0145), 0.006)
	d = union(d, ellipsoid(x - 0.066, y - 1.683, z - 0.042, 0.016, 0.014, 0.016), 0.025)
	-- nose
	d = union(d, cone(x, y, z, 0.094, 1.722, 0, 0.114, 1.68, 0, 0.006, 0.0095), 0.014)
	d = union(d, ellipsoid(x - 0.103, y - 1.676, z - 0.011, 0.01, 0.0075, 0.007), 0.007)
	-- mouth
	d = union(d, ellipsoid(x - 0.083, y - 1.645, z, 0.016, 0.022, 0.03), 0.02)
	d = union(d, ellipsoid(x - 0.096, y - 1.6495, z, 0.0065, 0.0055, 0.022), 0.008)
	d = union(d, ellipsoid(x - 0.095, y - 1.6395, z, 0.007, 0.006, 0.019), 0.008)
	d = d + 0.0025 * groove(y - 1.6447, 0.0018) * groove(z, 0.02) * (x > 0.07 and 1 or 0)
	-- ears
	local ex, ey = x + 0.012, y - 1.702
	ex, ey = ex * 0.97 + ey * 0.24, ey * 0.97 - ex * 0.24
	local ear = ellipsoid(ex, ey, z - 0.081 + ex * 0.35, 0.018, 0.031, 0.0065)
	ear = cut(ear, ellipsoid(ex - 0.003, ey - 0.002, z - 0.09, 0.01, 0.019, 0.007), 0.006)
	return union(d, ear, 0.008)
end

-- the distance and which limbs it is made of. Parts further away than any blend reaches are left out
function shape.Distance(x, y, z)
	z = abs(z)
	local d = 1

	if y > 0.76 and y < 1.72 and z < 0.4 then d = trunk(x, y, z) end

	if y > 1.4 then
		d = union(d, neck(x, y, z), 0.035)

		if y > 1.54 then d = union(d, head(x, y, z), 0.022) end
	end

	if z > 0.05 and y > 0.8 then
		if z < 0.68 and y > 0.98 then d = union(d, arm(x, y, z), 0.05) end

		if z > 0.45 and y < 1.2 then d = union(d, hand(x, y, z), 0.016) end
	end

	if y < 1.15 then
		d = union(d, leg(x, y, z), 0.03)

		if y < 0.25 then d = union(d, foot(x, y, z), 0.02) end
	end

	return d
end

-- for what is worn: the parts, and what they are made with
shape.Profile = profile
shape.Limb = limb
shape.Ended = ended
shape.Trunk = trunk
shape.Neck = neck
shape.Arm = arm
shape.Leg = leg
shape.UpperArm = upper_arm
shape.LowerArm = lower_arm
shape.Thigh = thigh
shape.Shin = shin
return shape
