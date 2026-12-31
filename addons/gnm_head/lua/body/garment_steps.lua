local iso = import("goluwa/render3d/model/iso_surface.lua")
local shape = import("lua/body/shape.lua")
local lua_program = import("goluwa/render/lua_program.lua")
local abs, sqrt, min, max, exp, atan2 = math.abs, math.sqrt, math.min, math.max, math.exp, math.atan2
local union, cut, cone, ellipsoid = iso.SmoothUnion, iso.SmoothCut, iso.Cone, iso.Ellipsoid
-- what the steps of a garment can be. Data names a kind and has its numbers, the kind is what they do. All is in the
-- meters of shape.lua, and both sides are the same: side is how far a place is from the middle, z tells left from right
local steps = {}
local kinds = {}
steps.Kinds = kinds

-- info: stage, defaults (every key a step may have, false for one that has to be given) and
-- build(step, context), which returns what the step does by its stage:
-- "shape": (d, x, y, side, z) returns the distance with the step added. What lies on the cloth lies on this
-- "cut": (x, y, side, z) returns how far a place is past the edge that it cuts, less than 0 where there is cloth
-- "halves": what cuts it into two halves, the last one counts
-- "wrinkle": (x, y, side, nx, ny, nz, add) calls add for how much the cloth is pressed together, see wrinkles.lua. The
-- shape does not change
-- a step with off = true is left out, a name is what it is called in the editor, and a note says something to whoever edits it
-- context has Body (bodies.lua), Worn (the parts of what is under the garment) and Outline (of the piece)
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

local function get_limb(context, name)
	return assert(context.Body.Limbs[name], "unknown limb " .. tostring(name))
end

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
	function(step, context)
		local info = get_limb(context, step.limb)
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
	function(step, context)
		local axes = get_limb(context, step.limb)[1].Local
		local at, reach, amount = step.at, step.reach, step.amount
		return function(d, x, y, side)
			local s, u, v = axes(x, y, side)
			local near = 1 - ((s - at) / reach) ^ 2

			if near <= 0 then return d end

			return d + amount * near * iso.Noise(s * 38 + u * 9, u * 11, v * 11 + s * 6)
		end
	end
)

-- a pressed line down the front and the back of a limb, or down its sides, where a seam is
add(
	"crease",
	"shape",
	{limb = "shin", width = 0.006, amount = 0.0035, sides = {}},
	function(step, context)
		local axes, width, amount = get_limb(context, step.limb)[1].Local, step.width, step.amount
		local sides = step.sides == true
		return function(d, x, y, side)
			local _, u, v = axes(x, y, side)

			if sides then u, v = v, u end

			return d - amount * exp(-(v / width) ^ 2) * smoothstep(0.02, 0.05, abs(u))
		end
	end
)

-- a button draws the cloth in: dent is how far, and folds of amount run from it to the sides, more down to the hips than
-- up to the chest
add(
	"pull",
	"shape",
	{y = 1.135, reach = 0.16, amount = 0.004, dent = 0.005},
	function(step)
		local at, reach, amount, dent = step.y, step.reach, step.amount, step.dent
		return function(d, x, y, side, z)
			if x <= 0 then return d end

			local up = y - at
			local r = sqrt(up * up + side * side)

			if r > reach * 1.8 then return d end

			local angle = atan2(up, side + 0.002)
			local near = exp(-(r / reach) ^ 2) * smoothstep(0, 0.04, x)
			local fan = smoothstep(0.012, 0.05, r) * (
					1 - smoothstep(0.35, 1.1, angle)
				) * smoothstep(-1.5, -1.1, angle)
			-- not the same on both sides
			local fold = iso.Noise(angle * 3.4 + (z < 0 and 7.3 or 0), r * 6, 3.3)
			return d + dent * exp(-(r / (reach * 0.45)) ^ 2) + amount * near * fan * fold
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

-- a tube around the neck, folded over once: gap is how far it is from that, top is where it ends in the middle of the neck, higher at the nape by slope
add(
	"collar",
	"shape",
	{
		gap = 0.007,
		bottom = 1.47,
		top = 1.636,
		slope = 0.46,
		fold = 0.05,
		amount = 0.004,
		blend = 0.012,
		-- it is cut as a piece of its own and sewn on where it comes out of the rest, see garments.lua
		seam = {},
	},
	function(step, context)
		local neck, gap, bottom, k = context.Body.Neck, step.gap, step.bottom, step.blend
		local height, slope, fold, amount = step.top, step.slope, step.fold, step.amount
		return function(d, x, y, side)
			if y < bottom - 0.1 then return d end

			local top = height - (x + 0.05) * slope
			local r = gap + amount * smoothstep(top - fold, top - fold + 0.007, y) - 0.003 * smoothstep(top - 0.006, top, y)
			return union(d, max(neck(x, y, side) - r, bottom - y), k)
		end
	end
)

-- what is tucked into something puffs out over the edge of it, and gathers there: y is the height of that
add(
	"tucked",
	"shape",
	{y = 1.025, reach = 0.04, amount = 0.006},
	function(step)
		local at, reach, amount = step.y, step.reach, step.amount
		return function(d, x, y, side, z)
			if y <= at or y > at + reach * 5 then return d end

			local up = (y - at) / reach
			-- it comes out of there at once and is gone little by little
			local near = up * exp(1 - up) * (1 - smoothstep(2, 5, up))
			local fold = iso.Noise(atan2(z, x + 0.01) * 7, y * 9, 5.1)
			return d - amount * near * (1 + 0.6 * fold)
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

-- how round the outer side of a shoe is, by how wide it is on both sides of its ridge: 2 is a circle, 1 would be flat. A foot is high on its inner side and falls off from there
function steps.GetShoePower(inner, outer)
	return 2 - 0.55 * smoothstep(1, 1.7, outer / inner)
end

-- the upper of a shoe around the form it is made on: stations along it of how far to the side its middle is, half its width
-- and its height, and what shoes.Fit adds: half the width of the outer side, when that is not the same. It ends at the outline,
-- less inset, and at the heel it leans in from there by lean. What is after it finds a place by how far forward it is and the
-- angle around the middle, see get_around
add(
	"last",
	"shape",
	{stations = false, inset = 0.004, lean = 0.15, round = 0.024},
	function(step, context)
		local outline, read = context.Outline, shape.Profile(step.stations)
		local inset, lean, round, floor = step.inset, step.lean, step.round, steps.SHOE_MIDDLE
		context.Last = read
		-- only one that is fitted to a foot has the fifth
		local is_uneven = step.stations[1][5] ~= nil
		return function(d, x, y, side)
			local wide, high = read(2, x), read(3, x) - floor
			local across, power = side - read(1, x), 2

			if is_uneven and across > 0 then
				wide = read(4, x)
				-- no more than it is wider there
				power = steps.GetShoePower(read(2, x), wide)
			end

			across = abs(across) / wide
			local up = max(y - floor, 0) / high
			local far = (across ^ power + up ^ power + 1e-9) ^ (1 / power)
			-- by how steep it is there
			local own = (
					far - 1
				) * far ^ (
					power - 1
				) / sqrt((across ^ (power - 1) / wide) ^ 2 + (up ^ (power - 1) / high) ^ 2 + 1e-6)
			own = cut(
				own,
				-(
					outline(x, side) + inset + max(y - floor, 0) * lean * smoothstep(0.03, 0.1, -x)
				),
				round
			)
			return min(d, own)
		end
	end
)

-- how high the middle of a shoe is that the angles are around
steps.SHOE_MIDDLE = 0.02

-- a piece of leather on top of the upper, from a line on: that has {angle, how far forward} from the top down to both sides.
-- Its edge has holes every so often (0 for none), at gap from the middle it ends as well, for what is laced.
-- With a width it is a strap that ends so far behind the line, slot is how long the hole across its middle is.
-- With a thickness, which is instead of amount, the edge is a mesh of its own (strips.leather) and really that thick. The solid only rises further in, below
-- that. thread is how far from the edge it is sewn on, 0 for no thread
add(
	"panel",
	"shape",
	{
		line = false,
		ahead = {},
		amount = 0.0012,
		width = 0,
		gap = 0,
		holes = 0,
		slot = 0,
		thickness = 0,
		thread = 0,
	},
	function(step, context)
		local middle = context.Last

		-- it is only for a shoe
		if not middle then return function(d)
			return d
		end end

		local read, floor = shape.Profile(step.line), steps.SHOE_MIDDLE
		local facing, amount, gap = step.ahead == true and 1 or -1, step.amount, step.gap
		local width, is_cut = step.width, step.thickness > 0
		local from, to = -0.0015, 0.0015
		local RADIUS = 0.05

		if is_cut then amount, from, to = step.thickness, 0.003, 0.009 end

		local function get_past(x, y, side)
			local angle = abs(atan2(side - middle(1, x), y - floor)) * 57.29578
			-- by the length along the leather, about RADIUS from the middle
			local slope = (read(1, angle + 2) - read(1, angle - 2)) / (4 / 57.29578 * RADIUS)
			return (x - read(1, angle)) * facing / sqrt(1 + slope * slope)
		end

		context.Panels = context.Panels or {}

		-- the mesh of the shell needs no corners along an edge that is another mesh
		if not is_cut then table.insert(context.Panels, get_past) end

		if width > 0 and not is_cut then
			table.insert(context.Panels, function(x, y, side)
				return get_past(x, y, side) - width
			end)
		end

		-- what is under a strap does not show on it
		local under = context.Relief or function()
			return 0
		end

		-- how far inside of all its edges a place is
		local function get_inside(x, y, side)
			local past = get_past(x, y, side)

			if width > 0 then past = min(past, width - past) end

			if gap > 0 and y > floor then
				past = min(past, abs(side - middle(1, x)) - gap)
			end

			return past
		end

		-- the same with sharp edges
		local under_sharp = context.Sharp or under
		context.Sharp = function(x, y, side)
			local inside = smoothstep(is_cut and -0.0003 or from, is_cut and 0.0003 or to, get_inside(x, y, side))
			local before = under_sharp(x, y, side)

			if width > 0 then before = before * (1 - inside) end

			return before + amount * inside
		end

		if is_cut then
			context.Leather = context.Leather or {}
			table.insert(
				context.Leather,
				{
					step = step,
					read = read,
					facing = facing,
					under = under_sharp,
					get_inside = get_inside,
				}
			)
		end

		local function get_relief(x, y, side)
			local past = get_inside(x, y, side)
			local inside = smoothstep(from, to, past)
			local before = under(x, y, side)

			if width > 0 then before = before * (1 - inside) end

			if is_cut then return before + amount * inside end

			-- a groove in front of the edge, and it goes down to the rest further in
			return before + amount * inside - amount * 0.4 * exp(-((past + 0.002) / 0.002) ^ 2)
		end

		context.Relief = get_relief
		return function(d, x, y, side)
			if d > 0.03 or d < -0.03 then return d end

			return d - get_relief(x, y, side) + under(x, y, side)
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

-- cuts
-- the lower edge, higher in front by slope from the place x on. band, lift and roll are how this edge and that of a sleeve
-- are finished, see get_edge in garments.lua
add(
	"hem",
	"cut",
	{y = false, slope = 0, x = 0, band = 0, lift = 0, roll = 0},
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

-- where a foot goes into a shoe: how high the edge is by how far forward
add(
	"opening",
	"cut",
	{stations = false},
	function(step)
		local read = shape.Profile(step.stations)
		return function(x, y)
			local slope = (read(1, x + 0.002) - read(1, x - 0.002)) / 0.004
			return (y - read(1, x)) / sqrt(1 + slope * slope)
		end
	end
)

-- the edge around the neck of a shirt, by how far it is from the middle of the neck
add(
	"neckline",
	"cut",
	{front = 0.115, side = 0.085, back = 0.088},
	function(step, context)
		local front, at_side, back = step.front, step.side, step.back
		local mx, my = unpack(context.Body.NeckMiddle)
		return function(x, y, side)
			local ahead = x - mx
			local across = ahead * ahead / (ahead * ahead + side * side + 1e-6)
			local radius = at_side + ((ahead > 0 and front or back) - at_side) * across
			return max(radius - sqrt(ahead * ahead + side * side + (y - my) ^ 2), y - my + 0.02)
		end
	end
)

-- where a sleeve or a leg ends, how far down the limb
add(
	"cuff",
	"cut",
	{limb = false, at = false, band = 0, lift = 0, roll = 0},
	function(step, context)
		local axes, at = get_limb(context, step.limb)[1].Local, step.at
		return function(x, y, side)
			return axes(x, y, side) - at
		end
	end
)

-- the front is open: the cloth is two halves, each cut out of the whole, and the left one lies over the right by lift.
-- Both go past the middle by lap, down from y to a button, and are thickness thick.
-- They part above y by slope, where in_fold = {low, high} is how much further the edge is under the lapels, and below the
-- button by swing = {slope, curve} down to a corner that is round. Below there they also hang away from the body. Behind they
-- are sewn together down to slit, and part from there on until each is vent from the middle at the bottom
add(
	"halves",
	"halves",
	{
		y = 1.155,
		slope = 0.23,
		in_fold = {0.005, 0.007},
		button = 1.135,
		lap = 0.015,
		swing = {0.35, 0.1},
		bottom = 0.835,
		round = 0.07,
		away = 0.01,
		slit = 1.05,
		vent = 0.022,
		lift = 0.0045,
		thickness = 0.0035,
		-- how far behind the edges one can see what is worn under it
		seen = 0.14,
	},
	function(step)
		local from, slope, low, high = step.y, step.slope, step.in_fold[1], step.in_fold[2]
		local button, lap, swing, curve = step.button, step.lap, step.swing[1], step.swing[2]
		local bottom, round, away = step.bottom, step.round, step.away
		local slit, vent, lift = step.slit, step.vent, step.lift

		-- how far to its own side the edge of a half is at a height, less than 0 is past the middle
		local function get_edge(y)
			if y > from then
				return (
						y - from
					) * slope - lap + low * smoothstep(from, from + 0.02, y) + high * smoothstep(1.47, 1.53, y)
			end

			local down = max(button - y, 0)
			-- it starts little by little
			down = down * down / (down + 0.012)
			return down * swing + down * down * curve - lap
		end

		-- how much higher the half that is on top lies
		local function get_lift(y, own)
			return lift * (1 - smoothstep(0.03, 0.12, own)) * (1 - smoothstep(from, from + 0.12, y))
		end

		-- own is how far a place is to the side of the half
		local function hang(d, x, y, own)
			if x <= 0 or y > button then return d end

			return d - away * smoothstep(0, button - bottom, button - y) * (
					1 - smoothstep(0.02, 0.14, own - get_edge(y))
				)
		end

		local function cut_corner(across, down, round)
			if across > -round and down > -round then
				return sqrt((across + round) ^ 2 + (down + round) ^ 2) - round
			end

			return max(across, down)
		end

		local function cut_front(x, y, own)
			return cut_corner((get_edge(y) - own) / 1.05, bottom - y, round)
		end

		-- where they are sewn together one lies under the other by sewn
		local function cut_back(y, own, sewn)
			local down = max(slit - y, 0) / (slit - bottom)
			-- it opens at once and then hangs nearly straight
			local across = vent * down * (
					1.6 - 0.6 * down
				) - sewn * smoothstep(slit - 0.004, slit + 0.004, y)
			return cut_corner(across - own, bottom - y, 0.014)
		end

		-- both go down to where they are sewn together
		local function sink(y, own)
			return 0.0016 * smoothstep(slit - 0.03, slit + 0.02, y) * exp(-max(own, 0) / 0.007)
		end

		return {
			Edge = get_edge,
			Lift = get_lift,
			Thickness = step.thickness,
			Bottom = bottom,
			Slit = slit,
			Button = button,
			Seen = step.seen,
			-- how far a place is past the edges of each half, and what is changed about the shape of it
			Over = {
				Cut = function(x, y, own)
					if x <= -0.05 then return cut_back(y, own, 0) end

					return cut_front(x, y, own)
				end,
				Change = function(d, x, y, own)
					if x <= 0 then return d + sink(y, own) end

					return hang(d, x, y, own) - get_lift(y, own)
				end,
			},
			Under = {
				Cut = function(x, y, own)
					if x <= -0.05 then return cut_back(y, own, 0.008) end

					return cut_front(x, y, own)
				end,
				Change = function(d, x, y, own)
					if x > 0 then return hang(d, x, y, own) end

					return d + sink(y, own) + 0.0006 * smoothstep(slit - 0.02, slit, y) * (
							1 - smoothstep(0, 0.02, own)
						)
				end,
			},
		}
	end
)

-- a hole around the neck, wider at the nape by back and in front by front. Everything above top (at the nape, falling
-- forward by slope) goes too, that is nearer to the neck than gap and rim
add(
	"neck",
	"cut",
	{gap = 0.015, back = 0, front = 0, top = 2, slope = 0.52, rim = 0.0125},
	function(step, context)
		local neck, gap, back, front = context.Body.Neck, step.gap, step.back, step.front
		local top, slope, rim = step.top, step.slope, step.rim
		return function(x, y, side)
			if y <= 1.4 then return -1 end

			local r = neck(x, y, side)
			local hole = gap + back * smoothstep(1.48, 1.52, y) * smoothstep(-0.09, -0.06, x) + front * smoothstep(-0.06, 0.02, x)
			local ahead = max(x + 0.1, 0)
			return max(hole - r, min(y - top + ahead * slope, gap + rim - r))
		end
	end
)

-- wrinkles
-- how far around a limb its own cloth is at most, and from where on it is less and less of that
local WIDE, NARROW = 0.17, 0.11

-- in rings around a limb, or the trunk, where at is a height. turn is how many degrees they are turned from that, 90 runs
-- along it. ahead is how much more there are of them in front than behind, from -1 to 1
add(
	"wrinkles",
	"wrinkle",
	{limb = false, at = 0, reach = 0.1, amount = 0.08, turn = 0, ahead = 0},
	function(step, context)
		local at, reach, amount, ahead = step.at, step.reach, step.amount, step.ahead
		local along, around = math.cos(math.rad(step.turn)), math.sin(math.rad(step.turn))
		local axes, dx, dy, dz = nil, 0, 1, 0

		if step.limb ~= "trunk" then
			axes = get_limb(context, step.limb)[1]
			local x, y, z = axes.World(0, 0, 0)
			dx, dy, dz = axes.World(1, 0, 0)
			dx, dy, dz = dx - x, dy - y, dz - z
			axes = axes.Local
		end

		return function(x, y, side, nx, ny, nz, add)
			local s, near = y, 1

			if axes then
				local u, v
				s, u, v = axes(x, y, side)
				near = 1 - smoothstep(NARROW, WIDE, sqrt(u * u + v * v))
			end

			local t = 1 - ((s - at) / reach) ^ 2

			if t <= 0 or near <= 0 then return end

			near = near * t * t * (
					1 - abs(ahead) * (
						1 - smoothstep(-0.7, 0.7, ahead > 0 and nx or -nx)
					)
				)
			-- down the limb on the cloth
			local lean = dx * nx + dy * ny + dz * nz
			local ax, ay, az = dx - nx * lean, dy - ny * lean, dz - nz * lean
			local length = sqrt(ax * ax + ay * ay + az * az)

			if length < 0.05 then return end

			ax, ay, az = ax / length, ay / length, az / length
			add(
				amount * near,
				ax * along + (ny * az - nz * ay) * around,
				ay * along + (nz * ax - nx * az) * around,
				az * along + (nx * ay - ny * ax) * around
			)
		end
	end
)

-- towards a place that holds the cloth, as a button, the crotch or an armpit
add(
	"drawn",
	"wrinkle",
	{at = false, reach = 0.12, amount = 0.08},
	function(step)
		local at, reach, amount = step.at, step.reach, step.amount
		return function(x, y, side, nx, ny, nz, add)
			x, y, side = x - at[1], y - at[2], side - at[3]
			local r = sqrt(x * x + y * y + side * side) / reach

			if r >= 1 then return end

			-- around the place on the cloth
			local ax, ay, az = ny * side - nz * y, nz * x - nx * side, nx * y - ny * x
			local length = sqrt(ax * ax + ay * ay + az * az)

			if length < 1e-4 then return end

			local near = 1 - r * r
			add(amount * near * near, ax / length, ay / length, az / length)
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

-- several of what a step for wrinkles does as one
function steps.CombineWrinkles(functions)
	local arguments = "x, y, side, nx, ny, nz, add"
	return steps.Unroll(functions, arguments, "", "f(" .. arguments .. ")", "")
end

-- a list of steps as {shape, cut, halves, wrinkle}, each a function or nil, but for halves, which is what the step returns
function steps.Compile(list, context)
	local by_stage = {shape = {}, cut = {}, halves = {}, wrinkle = {}}

	for _, step in ipairs(list or {}) do
		local info = kinds[step.kind] or error("unknown step " .. tostring(step.kind), 0)
		table.insert(
			by_stage[info.stage],
			info.build(steps.Resolve(step.kind, step, info.defaults), context)
		)
	end

	return {
		shape = steps.Unroll(by_stage.shape, "d, x, y, side, z", "", "d = f(d, x, y, side, z)", "return d"),
		halves = by_stage.halves[#by_stage.halves],
		cut = steps.Unroll(
			by_stage.cut,
			"x, y, side, z",
			"local d = -1",
			"d = max(d, f(x, y, side, z))",
			"return d"
		),
		wrinkle = steps.CombineWrinkles(by_stage.wrinkle),
	}
end

return steps
