local iso = import("goluwa/render3d/model/iso_surface.lua")
local shape = import("lua/body/shape.lua")
local lua_program = import("goluwa/render/lua_program.lua")
local abs, sqrt, min, max, exp = math.abs, math.sqrt, math.min, math.max, math.exp
local union, cut, cone, ellipsoid = iso.SmoothUnion, iso.SmoothCut, iso.Cone, iso.Ellipsoid
-- what the steps of a garment can be. Data names a kind and has its numbers, the kind is what they do. All is in the
-- meters of shape.lua, and both sides are the same: side is how far a place is from the middle, z tells left from right
local steps = {}
local kinds = {}
steps.Kinds = kinds

-- info: stage, defaults (every key a step may have, false for one that has to be given) and
-- build(step, context), which returns what the step does by its stage:
-- "shape": (d, x, y, side, z) returns the distance with the step added. What lies on the cloth lies on this
-- "detail": the same, but what lies on the cloth does not notice
-- "cut": (x, y, side, z) returns how far a place is past the edge that it cuts, less than 0 where there is cloth
-- a step with off = true is left out, a name is what it is called in the editor, and a note says something to whoever edits it
-- context has Worn (the parts of what is under the garment) and Outline (of the piece)
local function add(kind, stage, defaults, build)
	kinds[kind] = {stage = stage, defaults = defaults, build = build}
end

local function smoothstep(from, to, x)
	local t = max(min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

steps.Smoothstep = smoothstep
lua_program.SetNative(smoothstep, "smoothstep")

local function blend(a, b, k)
	if k > 0 then return union(a, b, k) end

	return min(a, b)
end

steps.Blend = blend
local LIMBS = {
	upper_arm = {shape.UpperArm, shape.Joints.shoulder, shape.Joints.elbow},
	lower_arm = {shape.LowerArm, shape.Joints.elbow, shape.Joints.wrist},
	thigh = {shape.Thigh, shape.Joints.hip, shape.Joints.knee},
	shin = {shape.Shin, shape.Joints.knee, shape.Joints.ankle},
}

local function get_limb(name)
	return assert(LIMBS[name], "unknown limb " .. tostring(name))
end

steps.GetLimb = get_limb

-- how far from the line through the neck
function steps.NeckDistance(x, y, z)
	local t = (y - 1.48) / 0.21
	local dx = x + 0.056 - 0.038 * t
	-- the nape is flatter than the throat
	dx = dx - 0.0096 * smoothstep(1.52, 1.59, y) * smoothstep(0.01, 0.06, -dx)
	return sqrt(dx * dx + (z * 1.02) ^ 2)
end

local neck_distance = steps.NeckDistance

-- shapes
-- follows what is worn under it: gap is how far the outside of the cloth is from that. neck blends the neck in, and
-- fade = {from, to, amount} sinks it by the height
add(
	"over",
	"shape",
	{part = false, gap = 0.005, blend = 0, above = -1, neck = 0, fade = {0, 0, 0}},
	function(step, context)
		local under = assert(context.Worn[step.part], "unknown part " .. tostring(step.part))
		local neck = context.Worn.neck
		local gap, k, above, neck_blend = step.gap, step.blend, step.above, step.neck
		local from, to, amount = step.fade[1], step.fade[2], step.fade[3]
		return function(d, x, y, side)
			if y <= above then return d end

			local own = under(x, y, side)

			if neck_blend > 0 and y > 1.3 then
				own = union(own, neck(x, y, side), neck_blend)
			end

			own = own - gap

			if amount ~= 0 then own = own + amount * smoothstep(from, to, y) end

			return blend(d, own, k)
		end
	end
)

-- a hull around the trunk. Each station: the height, the middle, how far it goes to the side, forward and back, and how
-- square it is (2 is round)
add(
	"profile",
	"shape",
	{stations = false, blend = 0},
	function(step)
		local read = shape.Profile(step.stations)
		local bottom, top, k = step.stations[1][1], step.stations[#step.stations][1], step.blend
		return function(d, x, y, side)
			local w, n = read(2, y), read(5, y)
			local dx = x - read(1, y)
			local depth = dx > 0 and read(3, y) or read(4, y)
			local q = ((abs(dx) / depth) ^ n + (side / w) ^ n) ^ (1 / n)
			local own

			if q < 1e-6 then
				own = -min(w, depth)
			else
				local r = sqrt(dx * dx + side * side)
				own = shape.Ended(r - r / q, max(bottom - y, y - top))
			end

			return blend(d, own, k)
		end
	end
)

-- a tube around a limb. Each station: how far down it, forward and outward offset, forward and outward radius
add(
	"limb",
	"shape",
	{limb = false, stations = false, blend = 0},
	function(step)
		local info = get_limb(step.limb)
		local distance, k = shape.Limb(info[2], info[3], step.stations).Distance, step.blend
		return function(d, x, y, side)
			return blend(d, distance(x, y, side), k)
		end
	end
)

-- a rod with round ends. With across it is at both sides of that x
add(
	"capsule",
	"shape",
	{from = false, to = false, radius = false, blend = 0, across = {}},
	function(step)
		local a, b, r, k, across = step.from, step.to, step.radius, step.blend, step.across[1]
		return function(d, x, y, side)
			if across then x = abs(x - across) end

			return blend(d, cone(x, y, side, a[1], a[2], a[3], b[1], b[2], b[3], r[1], r[2]), k)
		end
	end
)

add(
	"ball",
	"shape",
	{at = false, size = false, blend = 0},
	function(step)
		local at, size, k = step.at, step.size, step.blend
		return function(d, x, y, side)
			return blend(d, ellipsoid(x - at[1], y - at[2], side - at[3], size[1], size[2], size[3]), k)
		end
	end
)

-- the shoulders of a jacket are its own, whatever is under them: they slope down from the neck to the side, round to the
-- front and the back. inner and outer are {y, side, radius}, depth is how flat it is there from front to back
add(
	"padding",
	"shape",
	{
		inner = {1.529, 0.08, 0.034},
		outer = {1.508, 0.25, 0.035},
		middle = -0.055,
		depth = {0.42, 0.5},
		blend = 0.03,
	},
	function(step)
		local a, b, middle, k = step.inner, step.outer, step.middle, step.blend
		local flat, more = step.depth[1], step.depth[2] - step.depth[1]
		return function(d, x, y, side)
			if y < 1.3 then return d end

			local ahead = (x - middle) * (flat + more * smoothstep(0.1, 0.2, side))
			return union(d, cone(ahead, y, side, 0, a[1], a[2], 0, b[1], b[2], a[3], b[3]), k)
		end
	end
)

-- cloth gathers in rings around a limb, uneven and in few places
add(
	"folds",
	"shape",
	{limb = false, at = 0, reach = 0.1, amount = 0.004},
	function(step)
		local axes = get_limb(step.limb)[1].Local
		local at, reach, amount = step.at, step.reach, step.amount
		return function(d, x, y, side)
			local s, u, v = axes(x, y, side)
			local near = 1 - ((s - at) / reach) ^ 2

			if near <= 0 then return d end

			return d + amount * near * iso.Noise(s * 38 + u * 9, u * 11, v * 11 + s * 6)
		end
	end
)

-- a pressed line down the front and the back of a limb
add(
	"crease",
	"shape",
	{limb = "shin", width = 0.006, amount = 0.0035},
	function(step)
		local axes, width, amount = get_limb(step.limb)[1].Local, step.width, step.amount
		return function(d, x, y, side)
			local _, u, v = axes(x, y, side)
			return d - amount * exp(-(v / width) ^ 2) * smoothstep(0.02, 0.05, abs(u))
		end
	end
)

-- the cloth hangs from the chest and is drawn together at a button
add(
	"pull",
	"shape",
	{y = 1.265, height = 0.05, amount = 0.0016},
	function(step)
		local at, height, amount = step.y, step.height, step.amount
		return function(d, x, y, side, z)
			if x <= 0 then return d end

			local pull = exp(-((y - at) / height) ^ 2) * smoothstep(0, 0.05, x)
			return d + amount * pull * iso.Noise(z * 14, y * 55 + side * 60, 3.3)
		end
	end
)

add(
	"noise",
	"shape",
	{amount = 0.002, scale = {9, 6, 9}, offset = 4},
	function(step)
		local amount, scale, offset = step.amount, step.scale, step.offset
		return function(d, x, y, side, z)
			return d + amount * iso.Noise(x * scale[1] + offset, y * scale[2], z * scale[3])
		end
	end
)

-- a tube around the neck, folded over once: top is where it ends in the middle of the neck, higher at the nape by slope
add(
	"collar",
	"shape",
	{
		radius = 0.0675,
		bottom = 1.47,
		top = 1.636,
		slope = 0.46,
		fold = 0.05,
		amount = 0.004,
		blend = 0.012,
	},
	function(step)
		local radius, bottom, k = step.radius, step.bottom, step.blend
		local height, slope, fold, amount = step.top, step.slope, step.fold, step.amount
		return function(d, x, y, side)
			if y < bottom - 0.1 then return d end

			local top = height - (x + 0.05) * slope
			local r = radius + amount * smoothstep(top - fold, top - fold + 0.007, y) - 0.003 * smoothstep(top - 0.006, top, y)
			return union(d, max(neck_distance(x, y, side) - r, bottom - y), k)
		end
	end
)

-- parts of a shoe: they follow the outline of the piece
add(
	"heel",
	"shape",
	{x = 0.02, height = 0.07, inset = 0.005, blend = 0.03},
	function(step, context)
		local outline = context.Outline
		return function(d, x, y, side)
			return union(d, max(outline(x, side) + step.inset, y - step.height, x - step.x), step.blend)
		end
	end
)

add(
	"sole",
	"shape",
	{height = 0.021, arch = {-0.03, 0.05, 0.008}},
	function(step, context)
		local outline, half, arch = context.Outline, step.height / 2, step.arch
		return function(d, x, y, side)
			local sole = max(outline(x, side), abs(y - half) - half)

			if x > arch[1] and x < arch[2] then sole = max(sole, arch[3] - y) end

			return min(d, sole)
		end
	end
)

-- nothing below a height
add(
	"floor",
	"shape",
	{y = 0.012, blend = 0},
	function(step)
		local height, k = step.y, step.blend
		return function(d, x, y)
			if k > 0 then return cut(d, y - height, k) end

			return max(d, height - y)
		end
	end
)

-- shapes of a body
-- a ball along a limb: at and size are {down, forward, outward}
add(
	"muscle",
	"shape",
	{limb = false, at = false, size = false, blend = 0.025},
	function(step)
		local axes, at, size, k = get_limb(step.limb)[1].Local, step.at, step.size, step.blend
		return function(d, x, y, side)
			local s, u, v = axes(x, y, side)
			return blend(d, ellipsoid(s - at[1], u - at[2], v - at[3], size[1], size[2], size[3]), k)
		end
	end
)

-- a ball that is taken away
add(
	"hollow",
	"shape",
	{at = false, size = false, blend = 0.01},
	function(step)
		local at, size, k = step.at, step.size, step.blend
		return function(d, x, y, side)
			return cut(d, ellipsoid(x - at[1], y - at[2], side - at[3], size[1], size[2], size[3]), k)
		end
	end
)

-- down the middle, in front or behind, fading out as far as reach from the height
add(
	"furrow",
	"shape",
	{behind = {}, y = 1.2, reach = 0.1, width = 0.014, amount = 0.003},
	function(step)
		local behind, at, reach, width, amount = step.behind == true, step.y, step.reach, step.width, step.amount
		return function(d, x, y, side)
			if behind ~= (x < -0.02) then return d end

			local near = 1 - ((y - at) / reach) ^ 2

			if near <= 0 then return d end

			return d + amount * exp(-(side / width) ^ 2) * (near * near)
		end
	end
)

-- a round one in front
add(
	"dent",
	"shape",
	{y = 1.105, radius = 0.0077, amount = 0.006},
	function(step)
		local at, size, amount = step.y, step.radius * step.radius, step.amount
		return function(d, x, y, side)
			if x < -0.02 then return d end

			return d + amount * exp(-(side * side + (y - at) ^ 2) / size)
		end
	end
)

-- across the front, further forward than x
add(
	"line",
	"shape",
	{y = 1.6447, x = 0.07, width = 0.0018, length = 0.02, amount = 0.0025},
	function(step)
		local at, from, width, length, amount = step.y, step.x, step.width, step.length, step.amount
		return function(d, x, y, side)
			if x <= from then return d end

			return d + amount * exp(-((y - at) / width) ^ 2) * exp(-(side / length) ^ 2)
		end
	end
)

-- leaning back and out, hollow by a ball of the size inner
add(
	"ear",
	"shape",
	{
		at = {-0.012, 1.702, 0.081},
		size = {0.018, 0.031, 0.0065},
		inner = {0.01, 0.019, 0.007},
		blend = 0.008,
	},
	function(step)
		local at, size, inner, k = step.at, step.size, step.inner, step.blend
		return function(d, x, y, side)
			local ex, ey = x - at[1], y - at[2]
			ex, ey = ex * 0.97 + ey * 0.24, ey * 0.97 - ex * 0.24
			local ear = ellipsoid(ex, ey, side - at[3] + ex * 0.35, size[1], size[2], size[3])
			ear = cut(
				ear,
				ellipsoid(ex - 0.003, ey - 0.002, side - (at[3] + 0.009), inner[1], inner[2], inner[3]),
				0.006
			)
			return blend(d, ear, k)
		end
	end
)

-- rods of {forward, height, side, forward, height, side, radius, radius}, softness is between them
add(
	"toes",
	"shape",
	{rods = false, softness = 0.004, blend = 0.012},
	function(step)
		local rods, softness, k = step.rods, step.softness, step.blend
		return function(d, x, y, side)
			local toes = 1

			for i = 1, #rods do
				local t = rods[i]
				toes = blend(
					toes,
					cone(x, y, side, t[1], t[2], t[3], t[4], t[5], t[6], t[7], t[8]),
					softness
				)
			end

			return blend(d, toes, k)
		end
	end
)

local FINGERS = {index = 1, middle = 2, ring = 3, little = 4, thumb = 5}
steps.Fingers = FINGERS

-- one finger with its bone in the palm. Its joints are those of the skeleton, tip is how far it goes on after the last
-- and palm how thick it is at the wrist
add(
	"finger",
	"shape",
	{finger = false, radius = 0.0092, tip = 0.023, palm = 0.0155},
	function(step)
		local index = assert(FINGERS[step.finger], "unknown finger " .. tostring(step.finger))
		local w, r, palm = shape.Joints.wrist, step.radius, step.palm
		local j = shape.GetFingerJoints(shape.Fingers[index], step.tip)
		local a, b, c, e = j[1], j[2], j[3], j[4]

		if index == 5 then
			local px, py, pz = w[1] + 0.012, w[2] - 0.008, w[3] + 0.004
			return function(d, x, y, side)
				d = union(d, cone(x, y, side, px, py, pz, a[1], a[2], a[3], palm, 0.0165), 0.02)
				d = union(d, cone(x, y, side, a[1], a[2], a[3], b[1], b[2], b[3], 0.0165, r), 0.018)
				d = union(d, cone(x, y, side, b[1], b[2], b[3], c[1], c[2], c[3], r, r * 0.95), 0.004)
				return union(
					d,
					cone(x, y, side, c[1], c[2], c[3], e[1], e[2], e[3], r * 0.95, r * 0.74),
					0.004
				)
			end
		end

		-- the bones of the palm lie over the middle of it
		local px, py, pz = w[1] + (a[1] - w[1]) * 0.25,
		w[2] + (a[2] - w[2]) * 0.12,
		w[3] + (a[3] - w[3]) * 0.12
		return function(d, x, y, side)
			d = union(d, cone(x, y, side, px, py, pz, a[1], a[2], a[3], palm, r + 0.0025), 0.014)
			local f = cone(x, y, side, a[1], a[2], a[3], b[1], b[2], b[3], r + 0.0008, r)
			f = union(f, cone(x, y, side, b[1], b[2], b[3], c[1], c[2], c[3], r, r * 0.9), 0.003)
			f = union(f, cone(x, y, side, c[1], c[2], c[3], e[1], e[2], e[3], r * 0.9, r * 0.74), 0.003)
			return union(d, f, 0.006)
		end
	end
)

add(
	"toe_cap",
	"shape",
	{at = {0.105, 0.113}, curve = 9, width = 0.005, amount = 0.0014},
	function(step)
		local at = step.at
		return function(d, x, y, side)
			return d + step.amount * exp(-((x - at[1] + (side - at[2]) ^ 2 * step.curve) / step.width) ^ 2) * smoothstep(0.02, 0.03, y)
		end
	end
)

-- details
-- one side lies over the other in front, up to a height
add(
	"overlap",
	"detail",
	{z = 0.011, top = 1.318, amount = 0.004},
	function(step)
		return function(d, x, y, side, z)
			if x <= 0.02 or y >= step.top then return d end

			return d - step.amount * (
					1 - smoothstep(step.z - 0.002, step.z + 0.002, z)
				) * smoothstep(-0.12, -0.02, z)
		end
	end
)

-- a slit at the back, up to a height
add(
	"slit",
	"detail",
	{top = 1.05, amount = 0.005},
	function(step)
		return function(d, x, y, side, z)
			if x >= -0.05 then return d end

			return d + step.amount * exp(-(z / 0.004) ^ 2) * (
					1 - smoothstep(step.top - 0.03, step.top, y)
				)
		end
	end
)

-- cuts
-- the lower edge, higher in front by slope from the place x on
add(
	"hem",
	"cut",
	{y = false, slope = 0, x = 0},
	function(step)
		local height, slope, from = step.y, step.slope, step.x
		local steep = sqrt(1 + slope * slope)
		return function(x, y)
			return (height + max(x - from, 0) * slope - y) / steep
		end
	end
)

-- the upper edge, lower in front by slope. y is its height in the middle of the neck
add(
	"top",
	"cut",
	{y = false, slope = 0},
	function(step)
		local height, slope = step.y, step.slope
		local steep = sqrt(1 + slope * slope)
		return function(x, y)
			return (y - height + (x + 0.05) * slope) / steep
		end
	end
)

-- the edge around the neck of a shirt, by its heights
add(
	"neckline",
	"cut",
	{front = 1.48, side = 1.53, back = 1.55},
	function(step)
		local front, at_side, back = step.front, step.side, step.back
		return function(x, y, side)
			local ahead = x + 0.06
			local across = ahead * ahead / (ahead * ahead + side * side + 1e-6)
			return (y - at_side - ((ahead > 0 and front or back) - at_side) * across) / 1.2
		end
	end
)

-- where a sleeve or a leg ends, how far down the limb
add(
	"cuff",
	"cut",
	{limb = false, at = false},
	function(step)
		local axes, at = get_limb(step.limb)[1].Local, step.at
		return function(x, y, side)
			return axes(x, y, side) - at
		end
	end
)

-- a jacket is open above y, wider by slope. in_fold = {low, high} is how much further its edge is under the lapels
add(
	"opening",
	"cut",
	{y = 1.298, slope = 0.32, in_fold = {0.005, 0.007}},
	function(step)
		local from, slope, low, high = step.y, step.slope, step.in_fold[1], step.in_fold[2]
		return function(x, y, side)
			if x <= -0.05 then return -1 end

			if y <= from then return -sqrt((from - y) ^ 2 + side * side) end

			local back = low * smoothstep(from, from + 0.02, y) + high * smoothstep(1.47, 1.53, y)
			return ((y - from) * slope + back - side) / 1.03
		end
	end
)

-- and its sides part below y
add(
	"parting",
	"cut",
	{y = 0.96, z = 0.011, slope = 0.13},
	function(step)
		return function(x, y, side, z)
			if x <= 0.02 then return -1 end

			z = z - step.z

			if y >= step.y then return -sqrt((y - step.y) ^ 2 + z * z) end

			return ((step.y - y) * step.slope - abs(z)) / 1.02
		end
	end
)

-- a hole around the neck, wider at the nape by back and in front by front. Everything above top (at the nape, falling
-- forward by slope) goes too, that is nearer to the neck than radius and rim
add(
	"neck",
	"cut",
	{radius = 0.0755, back = 0, front = 0, top = 2, slope = 0.52, rim = 0.0125},
	function(step)
		local radius, back, front = step.radius, step.back, step.front
		local top, slope, rim = step.top, step.slope, step.rim
		return function(x, y, side)
			if y <= 1.4 then return -1 end

			local r = neck_distance(x, y, side)
			local hole = radius + back * smoothstep(1.48, 1.52, y) * smoothstep(-0.09, -0.06, x) + front * smoothstep(-0.06, 0.02, x)
			local ahead = max(x + 0.1, 0)
			return max(hole - r, min(y - top + ahead * slope, radius + rim - r))
		end
	end
)

-- one function that runs several in a row, nil for none. It is written out instead of a loop over them: the compiler
-- gives up on a short loop inside of a long one, and on all that is called from there. line is what is done with each,
-- where f is the function, first what comes before and last what comes after
function steps.Unroll(functions, arguments, first, line, last)
	if not functions[1] then return end

	local names, lines = {}, {}

	for i in ipairs(functions) do
		names[i] = "f" .. i
		lines[i] = line:gsub("%f[%w]f%f[%W]", names[i])
	end

	return loadstring(
		(
			"local max = math.max local %s = ... return function(%s) %s %s %s end"
		):format(table.concat(names, ", "), arguments, first, table.concat(lines, " "), last)
	)(unpack(functions))
end

-- what every table may have
local ANYWHERE = {kind = true, off = true, note = true, name = true}

-- fills in what a table does not say, and refuses what nothing would read
function steps.Resolve(name, data, defaults)
	local out = {}

	for key, value in pairs(defaults) do
		out[key] = value
	end

	for key, value in pairs(data) do
		if not ANYWHERE[key] and defaults[key] == nil then
			error(("unknown key %s of %s"):format(tostring(key), name), 0)
		end

		out[key] = value
	end

	for key, value in pairs(defaults) do
		if value == false and not out[key] then error(name .. " needs " .. key, 0) end
	end

	return out
end

-- a list of steps as {shape, detail, cut}, each a function or nil
function steps.Compile(list, context)
	local by_stage = {shape = {}, detail = {}, cut = {}}

	for _, step in ipairs(list or {}) do
		local info = kinds[step.kind] or error("unknown step " .. tostring(step.kind), 0)
		table.insert(
			by_stage[info.stage],
			info.build(steps.Resolve(step.kind, step, info.defaults), context)
		)
	end

	local function change(functions)
		return steps.Unroll(functions, "d, x, y, side, z", "", "d = f(d, x, y, side, z)", "return d")
	end

	return {
		shape = change(by_stage.shape),
		detail = change(by_stage.detail),
		cut = steps.Unroll(
			by_stage.cut,
			"x, y, side, z",
			"local d = -1",
			"d = max(d, f(x, y, side, z))",
			"return d"
		),
	}
end

return steps
