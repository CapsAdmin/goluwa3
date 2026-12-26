local sqrt, min, max, cos, sin = math.sqrt, math.min, math.max, math.cos, math.sin
-- where the joints of a body are, which are those of the skeleton, and what shapes around them are made with. All is in the
-- meters of a person of 1.83 m standing with the arms half down: x is forward, y up, and z the right side, which the left
-- mirrors. The bodies themselves are data, see bodies.lua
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

-- the joints of a finger as it is made, spread, and its end, which is tip further than the last one
function shape.GetFingerJoints(finger, tip)
	local a, b = finger[2], finger[3]
	local dx, dy, dz = normalize(b[1] - a[1], b[2] - a[2], b[3] - a[3])
	local joints = {finger[1], a, b, {b[1] + dx * tip, b[2] + dy * tip, b[3] + dz * tip}}

	for i, joint in ipairs(joints) do
		joints[i] = {shape.Spread(finger, joint[1], joint[2], joint[3])}
	end

	return joints
end

for _, finger in ipairs(FINGERS) do
	finger.spread_joints = shape.GetFingerJoints(finger, finger.tip)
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

-- the axes of the limbs, whatever is around them
local function axes(a, b)
	return limb(a, b, {{0, 0, 0, 1, 1}, {1, 0, 0, 1, 1}})
end

-- for bodies and what they wear
shape.Profile = profile
shape.Limb = limb
shape.Ended = ended
shape.UpperArm = axes(J.shoulder, J.elbow)
shape.LowerArm = axes(J.elbow, J.wrist)
shape.Thigh = axes(J.hip, J.knee)
shape.Shin = axes(J.knee, J.ankle)
return shape
