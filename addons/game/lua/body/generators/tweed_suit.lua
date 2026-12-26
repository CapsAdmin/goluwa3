local iso = import("goluwa/render3d/model/iso_surface.lua")
local body = import("lua/body/body.lua")
local body_mesh = import("lua/body/mesh.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local lapels = import("lua/body/lapels.lua")
local shape = import("lua/body/shape.lua")
local abs, sqrt, min, max, exp, atan2 = math.abs, math.sqrt, math.min, math.max, math.exp, math.atan2
local union, cone, ellipsoid = iso.SmoothUnion, iso.Cone, iso.Ellipsoid
local J = shape.Joints
-- a jacket with lapels over a turtleneck, trousers and shoes, all of them solids around the body: what is worn over
-- something else is further from the skin than that, so it follows the body when its shape changes
local BUTTONS = {1.275, 1.135, 0.995}
-- where the lapels meet, how fast they open above that, and the lower edge
local OPENING, OPENING_SLOPE, HEM = 1.298, 0.32, 0.835
local SLEEVE = 0.262
local TILE = 0.11

local function smoothstep(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

-- cloth gathers in rings around a limb, uneven and in few places
local function folds(s, u, v, at, reach, amount)
	local near = 1 - ((s - at) / reach) ^ 2

	if near <= 0 then return 0 end

	return amount * near * iso.Noise(s * 38 + u * 9, u * 11, v * 11 + s * 6)
end

local sleeve_upper = shape.Limb(
	J.shoulder,
	J.elbow,
	{
		{-0.05, 0, -0.012, 0.03, 0.03},
		{-0.015, 0, -0.01, 0.058, 0.052},
		{0.04, 0, -0.011, 0.068, 0.06},
		{0.12, 0, -0.014, 0.068, 0.06},
		{0.22, 0, -0.012, 0.062, 0.057},
		{0.297, 0, -0.01, 0.058, 0.054},
		{0.33, 0, -0.01, 0.054, 0.05},
	}
)
local sleeve_lower = shape.Limb(
	J.elbow,
	J.wrist,
	{
		{-0.03, 0, -0.01, 0.054, 0.05},
		{0.02, 0, -0.01, 0.058, 0.053},
		{0.1, 0.002, -0.009, 0.056, 0.051},
		{0.2, 0, -0.006, 0.05, 0.045},
		{SLEEVE, 0, -0.004, 0.047, 0.042},
	}
)
local SLEEVE_TOP = {}

for i = 1, 3 do
	SLEEVE_TOP[i] = J.shoulder[i] + (J.elbow[i] - J.shoulder[i]) * 0.55
end

local function sleeve(x, y, z)
	local d = union(sleeve_upper.Distance(x, y, z), sleeve_lower.Distance(x, y, z), 0.03)
	d = union(d, shape.Arm(x, y, z) - 0.007, 0.02)
	-- its top starts at the square end of the shoulder
	local half = abs(x + 0.055)
	d = union(
		d,
		cone(half, y, z, 0.028, 1.51, 0.198, 0.008, SLEEVE_TOP[2], SLEEVE_TOP[3], 0.038, 0.05),
		0.03
	)
	local s, u, v = sleeve_upper.Local(x, y, z)
	d = d + folds(s, u, v, 0.27, 0.11, 0.0045) + folds(s, u, v, 0.03, 0.07, 0.003)
	s, u, v = sleeve_lower.Local(x, y, z)
	d = d + folds(s, u, v, 0.21, 0.08, 0.0025)
	return max(d, s - SLEEVE)
end

-- over the height: the middle, how far it goes to the side, forward and back, and how square it is
local coat = shape.Profile{
	{0.8, 0, 0.207, 0.15, 0.153, 2.4},
	{0.9, 0, 0.202, 0.149, 0.152, 2.4},
	{1, -0.002, 0.19, 0.143, 0.146, 2.4},
	{1.1, -0.006, 0.175, 0.137, 0.133, 2.4},
	{1.18, -0.012, 0.171, 0.137, 0.129, 2.4},
	{1.3, -0.018, 0.174, 0.142, 0.134, 2.4},
	{1.4, -0.024, 0.176, 0.136, 0.134, 2.4},
	{1.46, -0.032, 0.17, 0.117, 0.124, 2.3},
	{1.5, -0.042, 0.148, 0.102, 0.112, 2.2},
	{1.54, -0.05, 0.096, 0.084, 0.093, 2},
	{1.58, -0.045, 0.07, 0.05, 0.04, 2},
}

local function coat_distance(x, y, z)
	local w, n = coat(2, y), coat(5, y)
	local dx = x - coat(1, y)
	local d = dx > 0 and coat(3, y) or coat(4, y)
	local q = ((abs(dx) / d) ^ n + (abs(z) / w) ^ n) ^ (1 / n)

	if q < 1e-6 then return -min(w, d) end

	local r = sqrt(dx * dx + z * z)
	return shape.Ended(r - r / q, max(0.8 - y, y - 1.58))
end

-- how far from the line through the neck
local function neck_distance(x, y, z)
	local t = (y - 1.48) / 0.21
	local dx = x + 0.056 - 0.038 * t
	-- the nape is flatter than the throat
	dx = dx - 0.0096 * smoothstep(1.52, 1.59, y) * smoothstep(0.01, 0.06, -dx)
	return sqrt(dx * dx + (z * 1.02) ^ 2)
end

-- the jacket ends under the collar
local function jacket_top(x)
	return 1.584 - max(x + 0.1, 0) * 0.52
end

local function corner(a, b, k)
	return -union(-a, -b, k)
end

-- the shoulders of the jacket are its own, whatever is under them: they slope down from the neck, round to the front
-- and the back
local function padding(x, y, side)
	local ahead = (x + 0.055) * (0.42 + 0.08 * smoothstep(0.1, 0.2, side))
	return cone(ahead, y, side, 0, 1.529, 0.08, 0, 1.508, 0.25, 0.034, 0.035)
end

-- how far out the seam of the sleeve is: from the corner of the shoulder in and straight down to the armpit
local function armhole(y)
	return 0.166 + 0.048 * smoothstep(1.42, 1.535, y)
end

-- the sleeve falls in a straight line from that corner
local function sleeve_top(x, y, side)
	local ahead = x + 0.055
	return (side - 0.214) * 0.77 + (y - 1.546) * 0.64 + ahead * ahead * 1.9
end

local function armhole_seam(x, y, z)
	if y < 1.392 or sleeve(x, y, abs(z)) > 0.03 then return 1 end

	return abs(z) - armhole(y)
end

-- the jacket before anything is cut out of it
local function jacket_solid(x, y, z)
	local side = abs(z)
	local d = coat_distance(x, y, z)

	if d > 0.3 and side < 0.3 then return d - 0.08 end

	if y > 0.95 then
		-- the muscles beside the neck are under the collar
		d = union(d, shape.Trunk(x, y, side) - 0.007 + 0.05 * smoothstep(1.45, 1.52, y), 0.03)
		d = union(d, padding(x, y, side), 0.03)
		d = corner(d, side - armhole(y) - 0.1 * (1 - smoothstep(1.4, 1.45, y)), 0.003)
		local arm = corner(sleeve(x, y, side), sleeve_top(x, y, side), 0.008)
		-- in one line with the shoulder at the top, and gathered at the armpit
		d = union(d, arm, 0.03 - 0.025 * smoothstep(1.42, 1.5, y))
	end

	-- the cloth hangs from the chest and is drawn together at the button
	local pull = exp(-((y - 1.265) / 0.05) ^ 2) * smoothstep(0, 0.05, x)
	return d + 0.0016 * pull * iso.Noise(z * 14, y * 55 + abs(z) * 60, 3.3) + 0.0022 * iso.Noise(x * 9 + 4, y * 6, z * 9)
end

local function opening(y)
	return (y - OPENING) * OPENING_SLOPE
end

local function jacket(x, y, z)
	local side = abs(z)
	local d = jacket_solid(x, y, z)

	if x > 0.02 and y < OPENING + 0.02 then
		-- one side lies over the other
		d = d - 0.004 * (1 - smoothstep(0.009, 0.013, z)) * smoothstep(-0.12, -0.02, z)
		-- and they part below the last button
		d = max(d, ((0.96 - y) * 0.13 - abs(z - 0.011)) / 1.02)
	elseif x < -0.05 then
		-- a slit at the back
		d = d + 0.005 * exp(-(z / 0.004) ^ 2) * (1 - smoothstep(1.02, 1.05, y))
	end

	if x > -0.05 and y > OPENING - 0.02 then
		-- under the fold of the lapel
		local back = 0.005 * smoothstep(OPENING, OPENING + 0.02, y) + 0.007 * smoothstep(1.47, 1.53, y)
		d = max(d, (opening(y) + back - side) / 1.03)
	end

	-- its edge is under the collar
	if y > 1.4 then
		local r = neck_distance(x, y, z)
		d = max(
			d,
			0.0755 + 0.008 * smoothstep(1.48, 1.52, y) * smoothstep(-0.09, -0.06, x) - r,
			min(y - jacket_top(x), 0.088 - r)
		)
	end

	return max(d, HEM - y)
end

-- what is inside of both, with a round edge
local function round(a, b)
	return -union(-a, -b, 0.004)
end

-- a layer of cloth on the jacket: from a little inside of it to its thickness, within a flat shape
local function layer(d, outline, thickness)
	return max(round(d - thickness, outline), -d - 0.004)
end

-- from the nape to the front, and from the button up. See lapels.lua
local COLLAR_FOLD = {
	{-0.107, 1.598, 0},
	{-0.092, 1.592, 0.05},
	{-0.045, 1.576, 0.078},
	{0.005, 1.545, 0.08},
	{0.04, 1.51, 0.071},
}
local COLLAR_EDGE = {
	{-0.132, 1.556, 0},
	{-0.112, 1.553, 0.064},
	{-0.055, 1.55, 0.106},
	{-0.01, 1.54, 0.114},
	{0.028, 1.511, 0.1185},
}
local LAPEL_FOLD = {{1.296, 0.0005}, {1.355, 0.0182}, {1.415, 0.0374}, {1.474, 0.0563}}
local LAPEL_EDGE = {{1.294, 0.002}, {1.348, 0.046}, {1.404, 0.082}, {1.457, 0.112}}

local function pocket(cy, cz, half, height, tilt)
	return function(x, y, z)
		local ly = y - cy - (abs(z) - abs(cz)) * tilt
		return max(abs(z - cz) - half, abs(ly) - height)
	end
end

local flap_right, flap_left = pocket(1.065, 0.112, 0.05, 0.0115, 0.04),
pocket(1.065, -0.112, 0.05, 0.0115, 0.04)
local welt = pocket(1.325, -0.105, 0.038, 0.0075, 0.12)

local function pockets(x, y, z)
	if x < 0 then return 1 end

	local flat = y > 1.2 and welt(x, y, z) or min(flap_right(x, y, z), flap_left(x, y, z))
	return layer(jacket_solid(x, y, z), flat, 0.0045)
end

local function sweater(x, y, z)
	local side = abs(z)
	local d = shape.Trunk(x, y, side)
	-- the chest slopes up into the neck where the jacket is open. Only a tube is left at the shoulders and the back
	local covered = max(smoothstep(0.075, 0.115, side), 1 - smoothstep(-0.045, -0.005, x))
	d = union(d, shape.Neck(x, y, side), 0.03) - 0.006 + 0.06 * smoothstep(1.46, 1.53, y) * covered
	local r = neck_distance(x, y, z)
	-- the collar is folded once
	local top = 1.636 - (x + 0.05) * 0.46
	local roll = 0.0675 + 0.004 * smoothstep(top - 0.05, top - 0.043, y) - 0.003 * smoothstep(top - 0.006, top, y)
	d = union(d, max(r - roll, 1.47 - y), 0.012)
	return max(d, (y - top) / 1.1)
end

local function cuff(x, y, z)
	z = abs(z)
	local s = shape.LowerArm.Local(x, y, z)
	return max(shape.Arm(x, y, z) - 0.0065, s - 0.281, 0.2 - s)
end

local thigh = shape.Limb(
	J.hip,
	J.knee,
	{
		{-0.09, -0.01, -0.03, 0.04, 0.035},
		{-0.03, -0.01, -0.012, 0.09, 0.075},
		{0.05, -0.006, -0.004, 0.1, 0.086},
		{0.15, 0, 0, 0.097, 0.085},
		{0.3, 0.002, 0, 0.084, 0.077},
		{0.453, 0, 0, 0.073, 0.069},
		{0.5, 0, 0, 0.072, 0.068},
	}
)
local shin = shape.Limb(
	J.knee,
	J.ankle,
	{
		{-0.04, 0, 0, 0.072, 0.068},
		{0.05, -0.002, 0, 0.071, 0.067},
		{0.2, 0.002, 0, 0.069, 0.063},
		{0.35, 0.012, 0, 0.071, 0.061},
		{0.42, 0.018, 0, 0.074, 0.061},
		{0.5, 0.022, 0, 0.076, 0.061},
	}
)

local function trousers(x, y, z)
	z = abs(z)
	local d = union(thigh.Distance(x, y, z), shin.Distance(x, y, z), 0.03)
	d = union(d, shape.Leg(x, y, z) - 0.009, 0.02)

	if y > 0.78 then d = union(d, shape.Trunk(x, y, z) - 0.009, 0.035) end

	local s, u, v = shin.Local(x, y, z)
	-- the pressed crease, and where the cloth rests on the shoe
	d = d - 0.0035 * exp(-(v / 0.006) ^ 2) * smoothstep(0.02, 0.05, abs(u))
	d = d + folds(s, u, v, 0.4, 0.1, 0.006) + folds(s, u, v, 0, 0.1, 0.004)
	return max(d, (0.036 + max(x + 0.03, 0) * 0.35 - y) / 1.06)
end

local function shoe(x, y, z)
	z = abs(z)
	local plan = min(
		cone(x, 0, z, -0.07, 0, 0.102, -0.02, 0, 0.106, 0.043, 0.036),
		cone(x, 0, z, 0.075, 0, 0.114, 0.142, 0, 0.113, 0.053, 0.043)
	)
	plan = union(plan, cone(x, 0, z, -0.03, 0, 0.105, 0.07, 0, 0.113, 0.037, 0.05), 0.02)
	local d = ellipsoid(x + 0.066, y - 0.06, z - 0.102, 0.046, 0.07, 0.038)
	d = union(d, cone(x, y, z, -0.04, 0.09, 0.103, 0.07, 0.045, 0.112, 0.044, 0.035), 0.03)
	d = union(d, ellipsoid(x - 0.085, y - 0.034, z - 0.114, 0.066, 0.035, 0.05), 0.03)
	d = union(d, ellipsoid(x - 0.14, y - 0.026, z - 0.113, 0.05, 0.026, 0.042), 0.03)
	-- the heel goes straight up from the sole
	d = union(d, max(plan + 0.005, y - 0.07, x - 0.02), 0.03)
	d = max(d, 0.012 - y)
	-- the cap of the toe
	d = d + 0.0014 * exp(-((x - 0.105 + (z - 0.113) ^ 2 * 9) / 0.005) ^ 2) * smoothstep(0.02, 0.03, y)
	local sole = max(plan, abs(y - 0.0105) - 0.0105)

	-- no sole under the arch
	if x > -0.03 and x < 0.05 then sole = max(sole, 0.008 - y) end

	return min(d, sole)
end

-- discs on the cloth: {y, z}
local function buttons(places)
	for _, place in ipairs(places) do
		local x = 0.2

		for _ = 1, 40 do
			x = x - jacket(x, place[1], place[2]) * 0.7
		end

		place.x = x + 0.0015
	end

	return function(x, y, z)
		local d = 1

		for _, place in ipairs(places) do
			local r = sqrt((y - place[1]) ^ 2 + (z - place[2]) ^ 2)
			local rim = max(r - 0.0105, abs(x - place.x) - 0.0032)
			d = min(d, max(rim, 0.0075 - r - (place.x + 0.0012 - x) * 4) * 0.7)
		end

		return d
	end
end

-- how far along a rounded oval an angle from its front is
local function arc(w, d, n)
	local COUNT = 64
	local lengths = {[0] = 0}
	local px, pz = d, 0

	for i = 1, COUNT do
		local a = i / COUNT * math.pi
		local c, s = math.cos(a), math.sin(a)
		local r = ((abs(c) / d) ^ n + (abs(s) / w) ^ n) ^ (-1 / n)
		lengths[i] = lengths[i - 1] + sqrt((c * r - px) ^ 2 + (s * r - pz) ^ 2)
		px, pz = c * r, s * r
	end

	return function(angle)
		local at = min(abs(angle) / math.pi * COUNT, COUNT - 1e-6)
		local i = math.floor(at)
		local length = lengths[i] + (lengths[i + 1] - lengths[i]) * (at - i)
		return angle < 0 and -length or length
	end
end

-- the cloth is cut in panels, and the weave runs along each: a front and a back, two along a sleeve and a leg
local coat_arc = arc(0.18, 0.122, 2.4)
local SHOULDER_X = -0.057

local function trunk_uv(chart, x, y, z)
	local forward = x - coat(1, min(y, 1.46))
	local over = 0.15

	if chart == "back" then forward, over = -forward, 0.13 end

	local v = y

	-- over the shoulder to its seam
	if y > 1.4 then
		local away = chart == "back" and SHOULDER_X - x or x - SHOULDER_X
		v = 1.4 + over * atan2(y - 1.4, max(away, 0))
	end

	local u = coat_arc(atan2(z, max(forward, 0.001)))
	-- up there it is flat to the side
	return u + (z * 1.05 - u) * smoothstep(1.36, 1.46, y), v
end

-- along two parts of a limb: how far down it, and across it forward and outward
local function along(upper, lower, length, x, y, z)
	z = abs(z)
	local s, u, v = upper.Local(x, y, z)
	local t = smoothstep(-0.05, 0.05, s - length)

	if t > 0 then
		local s2, u2, v2 = lower.Local(x, y, z)
		s, u, v = s + (length + s2 - s) * t, u + (u2 - u) * t, v + (v2 - v) * t
	end

	return s, u, v
end

local function distance(a, b)
	return sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
end

local ARM, THIGH = distance(J.shoulder, J.elbow), distance(J.hip, J.knee)

local function jacket_chart(x, y, z)
	local side = abs(z)

	if
		y > 0.9 and
		side > (
			y > 1.36 and
			armhole(y) or
			0.145
		)
		and
		sleeve(x, y, side) < coat_distance(x, y, z) + 0.03 * smoothstep(1.34, 1.4, y)
	then
		local _, u, v = along(sleeve_upper, sleeve_lower, ARM, x, y, z)
		return abs(atan2(u, v)) < 2.1 and "sleeve" or "under_sleeve"
	end

	return x > (y > 1.46 and SHOULDER_X or coat(1, y)) and "front" or "back"
end

local function jacket_uv(chart, x, y, z)
	if chart == "front" or chart == "back" then return trunk_uv(chart, x, y, z) end

	local s, u, v = along(sleeve_upper, sleeve_lower, ARM, x, y, z)
	return 0.055 * atan2(u, chart == "sleeve" and v or -v), -s
end

local function trousers_chart(x, y, z)
	local _, u = along(thigh, shin, THIGH, x, y, z)
	return u > 0 and "front" or "back"
end

local function trousers_uv(chart, x, y, z)
	local s, u, v = along(thigh, shin, THIGH, x, y, z)
	return 0.082 * atan2(v, chart == "front" and u or -u), -s
end

local function sweater_chart(x, y)
	return x > -0.056 + 0.038 * (y - 1.48) / 0.21 and "front" or "back"
end

-- the ribs go straight up, and around the neck
local function sweater_uv(chart, x, y, z)
	local forward = x + 0.056 - 0.038 * (y - 1.48) / 0.21
	local around = 0.068 * atan2(z, max(chart == "front" and forward or -forward, 0.001))
	return z + (around - z) * smoothstep(1.47, 1.54, y), y
end

local function cuff_chart(x, y, z)
	local _, _, v = shape.LowerArm.Local(x, y, abs(z))
	return v > 0 and "outer" or "inner"
end

local function cuff_uv(chart, x, y, z)
	local s, u, v = shape.LowerArm.Local(x, y, abs(z))
	return 0.036 * atan2(u, chart == "outer" and v or -v), -s
end

-- the padding of the shoulders goes with the chest further out than the skin under it, and below the hips the jacket
-- hangs instead of being stretched over the legs
local function jacket_follow(place, add, x, y, z)
	local side = abs(z)
	side = side - 0.024 * smoothstep(1.46, 1.53, y) * smoothstep(0.1, 0.15, side)
	local front = smoothstep(-0.05, 0.05, x)

	place(
		function(name, weight)
			local leg = name:match("^(%a)_Thigh$")

			if leg then
				add("Skirt_Front_" .. leg, weight * front)
				add("Skirt_Back_" .. leg, weight * (1 - front))
			else
				add(name, weight)
			end
		end,
		x,
		y,
		z < 0 and -side or side
	)
end

-- the top of the turtleneck goes with the head, as the neck in it does
local function sweater_follow(place, add, x, y, z)
	local head = smoothstep(1.55, 1.615, y + (x + 0.056) * 0.4)
	add("Head1", head)

	place(function(name, weight)
		add(name, weight * (1 - head))
	end, x, y, z)
end

local function build(config)
	local places, button_bounds = {}, {}

	for i, y in ipairs(BUTTONS) do
		places[i] = {y, -0.004}
		button_bounds[i] = {{0.06, y - 0.02, -0.02}, {0.17, y + 0.02, 0.012}}
	end

	local function neckline(x, y, z)
		return max(
			min(y - 1.46, 0.081 - neck_distance(x, y, z)),
			min(x + 0.02, y - 1.25, opening(y) + 0.03 - abs(z))
		)
	end

	local button_field = buttons(places)
	return body_mesh.Finish(
		function(detail)
			return {
				body_mesh.Piece{
					material = "tweed_brown_sewn",
					cell = 0.0078 / detail,
					smoothing = 6,
					tile = TILE,
					field = jacket,
					seam = armhole_seam,
					chart = jacket_chart,
					uv = jacket_uv,
					follow = jacket_follow,
					bounds = {{{-0.24, HEM - 0.03, -0.62}, {0.2, 1.63, 0.62}}},
				},
				{
					material = "tweed_brown",
					smoothing = 4,
					follow = jacket_follow,
					mesh = lapels{
						field = jacket_solid,
						tile = TILE,
						detail = detail,
						lift = 0.013,
						notch = {0.57, 0.008},
						collar_fold = COLLAR_FOLD,
						collar_edge = COLLAR_EDGE,
						lapel_fold = LAPEL_FOLD,
						lapel_edge = LAPEL_EDGE,
					},
				},
				body_mesh.Piece{
					material = "tweed_brown",
					cell = 0.0036 / detail,
					tile = TILE,
					field = pockets,
					chart = jacket_chart,
					uv = jacket_uv,
					follow = jacket_follow,
					bounds = {
						{{0, 1.03, 0.04}, {0.17, 1.1, 0.18}},
						{{0, 1.03, -0.18}, {0.17, 1.1, -0.04}},
						{{0, 1.3, -0.16}, {0.17, 1.35, -0.05}},
					},
				},
				body_mesh.Piece{
					material = "button_horn",
					cell = 0.0016 / detail,
					smoothing = 0,
					field = button_field,
					follow = jacket_follow,
					bounds = button_bounds,
				},
				body_mesh.Piece{
					material = "knit_charcoal",
					cell = 0.0055 / detail,
					tile = TILE,
					field = sweater,
					chart = sweater_chart,
					uv = sweater_uv,
					follow = sweater_follow,
					edge = neckline,
					bounds = {{{-0.17, 1.22, -0.15}, {0.16, 1.68, 0.15}}},
				},
				body_mesh.Piece{
					material = "knit_charcoal",
					cell = 0.0045 / detail,
					tile = TILE,
					field = cuff,
					chart = cuff_chart,
					uv = cuff_uv,
					edge = function(x, y, z)
						return shape.LowerArm.Local(x, y, abs(z)) - 0.22
					end,
					bounds = body_mesh.Sides({-0.13, 0.98, 0.46}, {0.02, 1.16, 0.64}),
				},
				body_mesh.Piece{
					material = "tweed_brown",
					cell = 0.0085 / detail,
					smoothing = 6,
					tile = TILE,
					field = trousers,
					chart = trousers_chart,
					uv = trousers_uv,
					edge = function(x, y, z)
						return 0.9 - y
					end,
					bounds = {{{-0.19, 0, -0.24}, {0.17, 0.93, 0.24}}},
				},
				body_mesh.Piece{
					material = "shoe_leather",
					cell = 0.0045 / detail,
					field = shoe,
					edge = function(x, y, z)
						return 0.12 - y
					end,
					bounds = body_mesh.Sides({-0.14, -0.02, 0.03}, {0.22, 0.14, 0.2}),
				},
				body_mesh.Hands("skin_breen", 0.0034 / detail, 0.25),
			}
		end,
		config.detail,
		body.GetMaterial,
		"tweed_suit",
		body_skeleton.SkirtBones
	)
end

body.AddGenerator(
	"tweed_suit",
	{
		category = "clothes",
		defaults = {detail = 1},
		build = function(config)
			return build(config)
		end,
	}
)
body.AddPreset("clothes", "tweed_suit", "tweed_suit", {})
