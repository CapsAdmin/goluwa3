local body_skeleton = import("lua/body/skeleton.lua")
local sqrt, min, max = math.sqrt, math.min, math.max
-- where the joints of the bodies are, which are those of the skeleton, and what shapes around them are made with. All is in
-- the meters of a person of 1.83 m standing with the arms half down: x is forward, y up, and z the right side, which the
-- left mirrors
local shape = {}
-- the characters are this much of the size of a person
shape.Scale = 0.75

local function normalize(x, y, z)
	local l = sqrt(x * x + y * y + z * z)
	return x / l, y / l, z / l
end

local function cross(ax, ay, az, bx, by, bz)
	return ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
end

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

-- for what is worn
shape.Profile = profile
shape.Limb = limb
shape.Ended = ended
-- the names of the bodies there are
shape.Bodies = {"male", "female"}
-- from the thumb to the little finger, as the bones are numbered, and how far they go on after the last joint on each body
local FINGERS = {
	{bone = "Finger0", tip = {male = 0.031, female = 0.026}},
	{bone = "Finger1", tip = {male = 0.028, female = 0.023}},
	{bone = "Finger2", tip = {male = 0.03, female = 0.025}},
	{bone = "Finger3", tip = {male = 0.028, female = 0.023}},
	{bone = "Finger4", tip = {male = 0.024, female = 0.02}},
}
-- the shoulder is around a place that is lower and further out than its bone, as it is on the models of the game, or the
-- head sinks between the shoulders: how much, and an outfit with numbers of its own for its shoulders has to fit that
local SHOULDER = {male = {0.023, 0}, female = {0.044, 0.015}}
local figures = {}

-- the joints and the axes of the limbs of a body
function shape.Get(name)
	if figures[name] then return figures[name] end

	local places = {}

	for _, bone in ipairs(body_skeleton.GetModelBones(name)) do
		places[bone[1]:gsub("^ValveBiped%.Bip01_", "")] = {bone[3] / shape.Scale, bone[4] / shape.Scale, bone[5] / shape.Scale}
	end

	local lower, out = unpack(SHOULDER[name])
	local shoulder = places.R_UpperArm
	local J = {
		neck = places.Neck1,
		head = places.Head1,
		hip = places.R_Thigh,
		knee = places.R_Calf,
		ankle = places.R_Foot,
		ball = places.R_Toe0,
		shoulder = {shoulder[1], shoulder[2] - lower, shoulder[3] + out},
		elbow = places.R_Forearm,
		wrist = places.R_Hand,
	}
	local fingers = {}

	for i, info in ipairs(FINGERS) do
		local bone = "R_" .. info.bone
		fingers[i] = {
			bone = info.bone,
			tip = info.tip[name],
			places[bone],
			places[bone .. "1"],
			places[bone .. "2"],
		}
	end

	-- whatever is around them
	local function axes(a, b)
		return limb(a, b, {{0, 0, 0, 1, 1}, {1, 0, 0, 1, 1}})
	end

	local self = {
		Name = name,
		Joints = J,
		-- halfway up, where it is thinnest. Its bones are at the back of it
		NeckMiddle = {J.neck[1] + 0.045, J.neck[2] + 0.025},
		Fingers = fingers,
		UpperArm = axes(J.shoulder, J.elbow),
		LowerArm = axes(J.elbow, J.wrist),
		Thigh = axes(J.hip, J.knee),
		Shin = axes(J.knee, J.ankle),
	}
	-- as steps name them: the axes, and where it is from and to
	self.Limbs = {
		upper_arm = {self.UpperArm, J.shoulder, J.elbow},
		lower_arm = {self.LowerArm, J.elbow, J.wrist},
		thigh = {self.Thigh, J.hip, J.knee},
		shin = {self.Shin, J.knee, J.ankle},
	}
	figures[name] = self
	return self
end

return shape
