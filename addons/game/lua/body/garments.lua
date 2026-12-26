local iso = import("goluwa/render3d/model/iso_surface.lua")
local body_mesh = import("lua/body/mesh.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local lapels = import("lua/body/lapels.lua")
local shape = import("lua/body/shape.lua")
local steps = import("lua/body/garment_steps.lua")
local bodies = import("lua/body/bodies.lua")
local trace_break = import("goluwa/jit/tracebreak.lua")
local lua_program = import("goluwa/render/lua_program.lua")
-- makes what a body wears out of data. An outfit lists garments from the inside out, a garment is a list of pieces and a
-- piece a list of steps (garment_steps.lua). Each garment is described whole and fitted over what is under it, then what
-- can not be seen is left out and the rest becomes one mesh per material
local garments = {}
local abs, sqrt, min, max, atan2, floor = math.abs, math.sqrt, math.min, math.max, math.atan2, math.floor
local union, cone = iso.SmoothUnion, iso.Cone
local smoothstep = steps.Smoothstep
local J = shape.Joints
-- how far behind the edge of a garment what is under it is left out
local MARGIN = 0.03
-- how deep under a garment and how far through it something is pushed back in
local DEPTH, REACH = 0.004, 0.03
-- between which heights a collar presses
local COLLAR, NAPE = 1.46, 1.6
-- stiff is for what keeps its shape on any body, as a shoe does, see fitting.lua
local GARMENT = {
	material = false,
	tile = 0.11,
	weave = {},
	follow = {},
	stiff = {},
	pieces = false,
}
local PIECES = {
	shell = {
		name = false,
		cell = false,
		material = {},
		smoothing = 4,
		-- from how far behind its edges it holds in what is under it
		hold = 0.012,
		-- how close a collar presses what is under it to the neck, 0 for none
		grip = 0,
		armhole = {},
		outline = {},
		trunk = {},
		arm = {},
		leg = {},
		foot = {},
		steps = {},
	},
	lapels = {
		name = false,
		material = {},
		smoothing = 4,
		lift = 0.013,
		notch = {0.57, 0.008},
		collar_fold = false,
		collar_edge = false,
		lapel_fold = false,
		lapel_edge = false,
	},
	patch = {
		name = false,
		material = {},
		cell = 0.0036,
		smoothing = 4,
		at = false,
		size = false,
		tilt = 0,
		thickness = 0.0045,
		mirror = {},
	},
	buttons = {
		name = false,
		material = {},
		cell = 0.0016,
		smoothing = 0,
		radius = 0.0105,
		places = false,
	},
}
garments.Pieces = PIECES

local function corner(a, b, k)
	return -union(-a, -b, k)
end

-- several layers ask about the same place in a row
local function remember(f)
	local lx, ly, lz, value
	return lua_program.SetSource(
		function(x, y, side)
			if x ~= lx or y ~= ly or side ~= lz then
				lx, ly, lz, value = x, y, side, f(x, y, side)
			end

			return value
		end,
		f
	)
end

local function nothing()
	return -1
end

local function get_outline(rods)
	local functions = {}

	for i, rod in ipairs(rods) do
		local a, b, r, k = rod.from, rod.to, rod.radius, rod.blend or 0
		functions[i] = function(d, x, side)
			return steps.Blend(d, cone(x, 0, side, a[1], 0, a[2], b[1], 0, b[2], r[1], r[2]), k)
		end
	end

	return steps.Unroll(functions, "x, side", "local d = 1", "d = f(d, x, side)", "return d")
end

-- the solid of a shell: Solid is it before its edges are cut, Cut how far a place is past them, and Field both
local function compile_shell(piece, worn, shape_of)
	local context = {Worn = worn, Outline = get_outline(piece.outline)}
	local shell = {piece = piece}
	local trunk = steps.Compile(piece.trunk, context)
	local arm = steps.Compile(piece.arm, context)
	local leg = steps.Compile(piece.leg, context)
	local foot = steps.Compile(piece.foot, context)
	local whole = steps.Compile(piece.steps, context)
	local cut = whole.cut or nothing
	local arm_cut = arm.cut
	local armhole = piece.armhole.high and piece.armhole
	shell.trunk, shell.arm, shell.leg = trunk.shape, arm.shape, leg.shape

	for _, step in ipairs(piece.trunk) do
		if step.kind == "profile" then
			local read = shape.Profile(step.stations)
			shell.Middle = function(y)
				return read(1, y)
			end

			break
		end
	end

	shell.Middle = shell.Middle or function(y)
		return -0.045 * smoothstep(0.9, 1.5, y)
	end
	local first, inner, last, outer, crown, blend_low, blend_high

	if armhole then
		first, inner, last, outer = armhole.low[1], armhole.low[2], armhole.high[1], armhole.high[2]
		crown = armhole.crown
		blend_low, blend_high = armhole.blend[1], armhole.blend[2]

		function shell.Armhole(y)
			return inner + (outer - inner) * smoothstep(first, last, y)
		end
	end

	local trunk_shape, arm_shape, leg_shape, foot_shape = trunk.shape, arm.shape, leg.shape, foot.shape
	local whole_shape, detail = whole.shape, whole.detail
	local steps_by_part = {trunk = trunk_shape, arm = arm_shape, leg = leg_shape, foot = foot_shape}

	local function get_solid(x, y, z, arm_cut)
		trace_break()
		local side = abs(z)
		local d = 1

		if trunk_shape then d = trunk_shape(d, x, y, side, side) end

		if arm_shape and y > 0.95 then
			if d > 0.3 and side < 0.3 then return d - 0.08 end

			local own = arm_shape(1, x, y, side, side)

			if arm_cut then own = max(own, arm_cut(x, y, side, side)) end

			if armhole then
				local up = smoothstep(first - 0.02, first + 0.03, y)
				d = corner(d, side - shell.Armhole(y) - 0.1 * (1 - up), 0.003)
				-- the sleeve falls in a straight line from the corner of the shoulder
				local ahead = x + 0.055
				own = corner(own, (side - outer) * 0.77 + (y - crown) * 0.64 + ahead * ahead * 1.9, 0.008)
				-- in one line with the shoulder at the top, and gathered at the armpit
				d = union(
					d,
					own,
					blend_low + (blend_high - blend_low) * smoothstep(first, last - 0.035, y)
				)
			else
				d = union(d, own, 0.03)
			end
		end

		if leg_shape and y < 1.1 then
			d = union(leg_shape(1, x, y, side, side), d, 0.035)
		end

		if foot_shape then d = min(d, foot_shape(1, x, y, side, side)) end

		if whole_shape then d = whole_shape(d, x, y, side, z) end

		return d
	end

	function shell.Solid(x, y, z)
		return get_solid(x, y, z, arm_cut)
	end

	local function add_detail(d, x, y, z)
		if detail then return detail(d, x, y, abs(z), z) end

		return d
	end

	-- with sleeves that go on
	function shell.Whole(x, y, z)
		return add_detail(get_solid(x, y, z), x, y, z)
	end

	function shell.Field(x, y, z)
		return max(add_detail(shell.Solid(x, y, z), x, y, z), cut(x, y, abs(z), z))
	end

	function shell.Cut(x, y, z)
		local side = abs(z)
		local d = cut(x, y, side, z)

		if arm_cut and y > 0.8 and side > 0.15 then
			local own = arm_cut(x, y, side, z)

			if own > d and shape_of.Arm(x, y, side) < shape_of.Trunk(x, y, side) then
				d = own
			end
		end

		return d
	end

	function shell.Surface(y, z)
		local x = 0.22

		for _ = 1, 40 do
			x = x - shell.Solid(x, y, z) * 0.7
		end

		return x
	end

	function shell.Where(x, y, z)
		local side = abs(z)
		local nearest, name = math.huge

		for _, part in ipairs{"trunk", "arm", "leg", "foot"} do
			local own = steps_by_part[part]
			local d = own and own(1, x, y, side, side)

			if d and d < nearest then nearest, name = d, part end
		end

		return name
	end

	if armhole and armhole.seam then
		-- more than 0 on the sleeve. It is sewn on at the armhole, and below that where it comes out of the trunk
		function shell.Seam(x, y, z)
			local side = abs(z)

			if y < 1.2 or side < 0.1 then return -1 end

			local own = arm_shape(1, x, y, side, side)
			local out = trunk_shape(1, x, y, side, side) - own + 0.2 * smoothstep(first, last - 0.03, y)
			return union(side - shell.Armhole(y), out * 0.7, 0.1)
		end
	end

	-- what the next garment lies on
	local function cover(name, own, own_cut)
		if not own then return end

		local under = worn[name]
		worn[name] = remember(function(x, y, side)
			local past = own_cut and
				max(own_cut(x, y, side, side), cut(x, y, side, side)) or
				cut(x, y, side, side)

			if past <= 0 then return own(1, x, y, side, side) end

			return min(under(x, y, side), max(own(1, x, y, side, side), past))
		end)
	end

	shell.Cover = function()
		cover("trunk", trunk_shape)
		cover("arm", arm_shape, arm_cut)
		cover("leg", leg_shape)
	end
	return shell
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
		local i = floor(at)
		local length = lengths[i] + (lengths[i + 1] - lengths[i]) * (at - i)
		return angle < 0 and -length or length
	end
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
local SHOULDER_X = -0.057
local WEAVE = {
	kind = false,
	width = 0.17,
	depth = 0.12,
	square = 2.2,
	neck = 0.068,
	arm = 0.05,
	leg = 0.08,
}

-- the cloth is cut in panels, and the weave runs along each: a front and a back, two along a sleeve and a leg. The ribs
-- of a knitted one go straight up the chest and around the neck
local function get_weave(weave, shell)
	if not weave.kind then return end

	weave = steps.Resolve("weave", weave, WEAVE)
	local around = arc(weave.width, weave.depth, weave.square)
	local ribs = weave.kind == "ribs"
	local arm, trunk, armhole = shell.arm, shell.trunk, shell.Armhole

	local function get_middle(y)
		if ribs and y > 1.4 then return -0.056 + 0.038 * (y - 1.48) / 0.21 end

		return shell.Middle(min(y, 1.46))
	end

	local function chart(x, y, z)
		local side = abs(z)

		if shell.leg then
			local _, u = along(shape.Thigh, shape.Shin, THIGH, x, y, z)
			return u > 0 and "leg_front" or "leg_back"
		end

		local on_sleeve

		if shell.Seam and y > 1.2 then
			on_sleeve = shell.Seam(x, y, z) > 0
		else
			on_sleeve = arm and
				y > 0.9 and
				side > (
					y > 1.36 and
					(
						armhole and
						armhole(y) or
						0.19
					)
					or
					0.145
				)
				and
				arm(1, x, y, side, side) < trunk(1, x, y, side, side) + 0.03 * smoothstep(1.34, 1.4, y)
		end

		if on_sleeve then
			local _, u, v = along(shape.UpperArm, shape.LowerArm, ARM, x, y, z)
			return abs(atan2(u, v)) < 2.1 and "sleeve" or "under_sleeve"
		end

		return x > (y > 1.46 and not ribs and SHOULDER_X or get_middle(y)) and "front" or "back"
	end

	local function uv(name, x, y, z)
		if name == "leg_front" or name == "leg_back" then
			local s, u, v = along(shape.Thigh, shape.Shin, THIGH, x, y, z)
			return weave.leg * atan2(v, name == "leg_front" and u or -u), -s
		end

		if name == "sleeve" or name == "under_sleeve" then
			local s, u, v = along(shape.UpperArm, shape.LowerArm, ARM, x, y, z)
			return weave.arm * atan2(u, name == "sleeve" and v or -v), -s
		end

		local forward = x - get_middle(y)

		if name == "back" then forward = -forward end

		local angle = atan2(z, max(forward, 0.001))
		local u = around(angle)

		if ribs then
			u = u + (z - u) * smoothstep(1.2, 1.3, y)
			return u + (weave.neck * angle - u) * smoothstep(1.47, 1.54, y), y
		end

		local v = y

		-- over the shoulder to its seam
		if y > 1.4 then
			local away = name == "back" and SHOULDER_X - x or x - SHOULDER_X
			v = y + max(0.12 - away, 0) * smoothstep(1.42, 1.54, y)
		end

		-- up there it is flat to the side
		return u + (z * 1.05 - u) * smoothstep(1.2, 1.46, y), v
	end

	return chart, uv
end

local FOLLOW = {padding = 0, hang = {}, head = {}}

-- which bones it goes with, if not those of the skin there. padding: the shoulders go with the chest this much further
-- out than the skin under them. hang: below the hips it hangs instead of being stretched over the legs. head: between
-- these heights it goes over to the head, as the neck in it does
local function get_follow(data)
	local info = steps.Resolve("follow", data, FOLLOW)
	local padding, hang = info.padding, info.hang == true
	local low, high = info.head[1], info.head[2]

	if padding == 0 and not hang and not low then return end

	return function(place, add, x, y, z)
		local side = abs(z)
		side = side - padding * smoothstep(1.46, 1.53, y) * smoothstep(0.1, 0.15, side)
		local front = smoothstep(-0.05, 0.05, x)
		local head = low and smoothstep(low, high, y + (x + 0.056) * 0.4) or 0

		if head > 0 then add("Head1", head) end

		place(
			function(name, weight)
				weight = weight * (1 - head)
				local leg = hang and name:match("^(%a)_Thigh$")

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
end

-- a surface under others: it stays below them where they cover it. outer are the shells over it
local function tuck(field, outer)
	local functions = {}

	for i, shell in ipairs(outer) do
		local cut, solid = shell.Cut, shell.Solid
		local hold, grip = shell.piece.hold, shell.piece.grip
		functions[i] = function(d, x, y, z)
			-- at the sides and the back. It lets go little by little to the front, which may be open
			if grip > 0 and y > COLLAR and y < NAPE then
				local loose = 0.12 * smoothstep(-0.04, 0.07, x) * (1 - smoothstep(0.05, 0.12, abs(z)))
				d = max(d, min(steps.NeckDistance(x, y, z) - grip - loose, y - COLLAR, NAPE - y))
			end

			local past = cut(x, y, z)

			if past >= -hold then return d end

			local over = solid(x, y, z)

			if over >= REACH then return d end

			return max(d, min(over + DEPTH, -past - hold, REACH - over))
		end
	end

	local push = steps.Unroll(functions, "d, x, y, z", "", "d = f(d, x, y, z)", "return d")

	if not push then return field end

	return function(x, y, z)
		local d = field(x, y, z)

		if d > REACH then return d end

		return push(d, x, y, z)
	end
end

-- keep(x, y, z) is whether a place on the surface can be seen, skip(x, y, z, reach, d) whether nothing around it can,
-- where d is how far the surface is
local function get_visible(outer, margin, slack)
	margin, slack = margin or MARGIN, slack or 0.002
	local hides, hides_all = {}, {}

	for i, shell in ipairs(outer) do
		local cut, solid = shell.Cut, shell.Solid
		hides[i] = function(x, y, z)
			return cut(x, y, z) < -margin and solid(x, y, z) < slack
		end
		hides_all[i] = function(x, y, z, reach, d)
			return cut(x, y, z) < -margin - reach and solid(x, y, z) < d + 0.01
		end
	end

	return steps.Unroll(hides, "x, y, z", "", "if f(x, y, z) then return false end", "return true"),
	steps.Unroll(
		hides_all,
		"x, y, z, reach, d",
		"",
		"if f(x, y, z, reach, d) then return true end",
		"return false"
	)
end

local function get_bounds(piece)
	local low, high, wide = piece.trunk[1] and 0.7 or 0, 1.7, 0.3

	if piece.foot[1] then
		return body_mesh.Sides({-0.14, -0.02, 0.03}, {0.22, 0.14, 0.2})
	end

	for _, step in ipairs(piece.steps) do
		if step.kind == "hem" then low = step.y - 0.03 end

		if step.kind == "top" then high = step.y + 0.05 end
	end

	if piece.arm[1] then wide = 0.62 end

	return {{{-0.24, low, -wide}, {0.2, high, wide}}}
end

local make = {}

function make.shell(piece, common)
	local shell = common.shell
	local chart, uv = get_weave(common.weave, shell)
	return body_mesh.Piece{
		material = common.material,
		cell = piece.cell / common.detail,
		smoothing = piece.smoothing,
		tile = common.tile,
		field = common.field,
		keep = common.keep,
		skip = common.skip,
		seam = shell.Seam,
		rim = shell.Cut,
		uncut = shell.Whole,
		chart = chart,
		uv = uv,
		follow = common.follow,
		bounds = common.bounds,
	}
end

function make.lapels(piece, common)
	return {
		material = common.material,
		smoothing = piece.smoothing,
		follow = common.follow,
		mesh = lapels{
			field = common.shell.Solid,
			tile = common.tile,
			detail = common.detail,
			lift = piece.lift,
			notch = piece.notch,
			collar_fold = piece.collar_fold,
			collar_edge = piece.collar_edge,
			lapel_fold = piece.lapel_fold,
			lapel_edge = piece.lapel_edge,
		},
	}
end

-- a layer of cloth on the front of the shell: from a little inside of it to its thickness, within a flat shape
function make.patch(piece, common)
	local solid, thickness, tilt = common.shell.Solid, piece.thickness, piece.tilt
	local cy, height, half = piece.at[1], piece.size[1] / 2, piece.size[2] / 2
	local chart, uv = get_weave(common.weave, common.shell)
	local right = piece.at[2]
	local left = piece.mirror == true and -right or nil
	local bounds = {}

	for i, cz in ipairs{right, left} do
		local up = height + abs(tilt) * half + 0.015
		bounds[i] = {{0, cy - up, cz - half - 0.015}, {0.18, cy + up, cz + half + 0.015}}
	end

	return body_mesh.Piece{
		material = common.material,
		cell = piece.cell / common.detail,
		smoothing = piece.smoothing,
		tile = common.tile,
		field = function(x, y, z)
			if x < 0 then return 1 end

			local off = abs(z - right)

			if left then off = min(off, abs(z - left)) end

			local flat = max(off - half, abs(y - cy - (abs(z) - abs(right)) * tilt) - height)
			local d = solid(x, y, z)
			return max(corner(d - thickness, flat, 0.004), -d - 0.004)
		end,
		chart = chart,
		uv = uv,
		follow = common.follow,
		bounds = bounds,
	}
end

-- discs on the front of the shell, with a rim. places are {height, z}
function make.buttons(piece, common)
	local field, radius = common.shell.Field, piece.radius
	local places, bounds = {}, {}

	for i, place in ipairs(piece.places) do
		local x = 0.2

		for _ = 1, 40 do
			x = x - field(x, place[1], place[2]) * 0.7
		end

		places[i] = {place[1], place[2], x + 0.0015}
		bounds[i] = {
			{x - 0.03, place[1] - radius - 0.0095, place[2] - radius - 0.0055},
			{x + 0.03, place[1] + radius + 0.0095, place[2] + radius + 0.0055},
		}
	end

	return body_mesh.Piece{
		material = common.material,
		cell = piece.cell / common.detail,
		smoothing = piece.smoothing,
		field = function(x, y, z)
			local d = 1

			for i = 1, #places do
				local place = places[i]
				local r = sqrt((y - place[1]) ^ 2 + (z - place[2]) ^ 2)
				local rim = max(r - radius, abs(x - place[3]) - 0.0032)
				d = min(d, max(rim, radius - 0.003 - r - (place[3] + 0.0012 - x) * 4) * 0.7)
			end

			return d
		end,
		follow = common.follow,
		bounds = bounds,
	}
end

-- where the skin is made as fine as a hand, and where it ends: a head has its own neck
local HAND, SKIN = 0.17, {material = false, top = 1.5, cell = 0.0075, hand_cell = 0.0034}
garments.SkinTop = SKIN.top
local HAND_BOUNDS = body_mesh.Sides({-0.17, 0.83, 0.4}, {0.08, 1.2, 0.72})

-- is what is under a shell near enough to it to be pushed or hidden by it, somewhere in some boxes
local function is_near(shell, boxes)
	for _, a in ipairs(shell.bounds) do
		for _, b in ipairs(boxes) do
			local apart = false

			for axis = 1, 3 do
				local high = a[2][axis]

				if axis == 2 and shell.piece.grip > 0 then high = max(high, NAPE) end

				if a[1][axis] - REACH > b[2][axis] or high + REACH < b[1][axis] then
					apart = true
				end
			end

			if not apart then return true end
		end
	end

	return false
end

-- the shells over boxes, from the outside in, and what they are made of
local function get_outer(layers, from, boxes)
	local outer, keys = {}, {}

	for i = #layers, from, -1 do
		for _, shell in ipairs(layers[i].shells) do
			if is_near(shell, boxes) then
				outer[#outer + 1] = shell
				keys[#keys + 1] = shell.key
			end
		end
	end

	return outer, table.concat(keys, "\n")
end

local function add_skin(pieces, data, layers, shape_of)
	local skin = steps.Resolve("skin", data, SKIN)
	local own = table.serialize_sorted(skin) .. "\n" .. shape_of.Key

	local function down_arm(x, y, z)
		z = abs(z)
		return z > 0.3 and shape.LowerArm.Local(x, y, z) - HAND or -1
	end

	local function above_hand(x, y, z)
		return min(-down_arm(x, y, z), skin.top - y - (x + 0.05) * 0.46)
	end

	local function add(name, cell, edge, smoothing, deep, bounds)
		local outer, keys = get_outer(layers, 1, bounds)
		local field = tuck(shape_of.Distance, outer)
		local visible, skip = get_visible(outer)
		pieces[#pieces + 1] = {
			id = "skin/" .. name,
			own = own,
			key = table.concat({name, own, keys}, "\n"),
			material = skin.material,
			where = shape_of.Where,
			build = function(detail)
				return body_mesh.Piece{
					material = skin.material,
					cell = cell / detail,
					field = field,
					smoothing = smoothing,
					edge = edge,
					deep = deep,
					keep = visible,
					skip = skip,
					bounds = bounds,
				}
			end,
		}
	end

	add("hands", skin.hand_cell, down_arm, nil, true, HAND_BOUNDS)
	add(
		"body",
		skin.cell,
		above_hand,
		6,
		nil,
		{{{-0.21, -0.02, -0.56}, {0.22, skin.top + 0.05, 0.56}}}
	)
end

-- what the solid of a shell is made of, with what it lies on
local function get_shell_key(piece, below)
	local own = table.serialize_sorted{
		piece.trunk,
		piece.arm,
		piece.leg,
		piece.foot,
		piece.steps,
		piece.outline,
		piece.armhole,
		piece.hold,
		piece.grip,
	}
	local keys = {own}

	for _, name in ipairs{"trunk", "arm", "leg", "foot", "steps"} do
		for _, step in ipairs(piece[name]) do
			if step.kind == "over" then
				for _, shell in ipairs(below) do
					if shell[step.part] then keys[#keys + 1] = shell.key end
				end
			end
		end
	end

	return table.concat(keys, "\n")
end

local LISTS = {"trunk", "arm", "leg", "foot", "steps", "outline"}

-- without what is switched off, if there is any
local function get_active(list)
	local active = {}

	for _, step in ipairs(list) do
		if not step.off then active[#active + 1] = step end
	end

	return active
end

-- outfit = {body, skin, layers, hidden}, where body is the table of one (the default one if there is none), the layers are the tables of garments and hidden has true for each table of a
-- garment, a piece or the skin that is not worn, which leaves the ids of the others as they are. Returns the pieces it is made of from the inside
-- out, the bones it needs on top of those of the body, and the body itself (bodies.lua). A piece has
-- id: which one it is, the same when its numbers change
-- own: its own numbers and those of the shell it is on, as a string
-- key: all that its shape depends on. Two pieces with one key are the same
-- material, and build(detail), which makes what body_mesh.Finish takes
-- surface(y, z): how far forward the cloth it is or lies on is there
-- where(x, y, z), if it is a shell: in which of its lists what is there is made
-- The last thing returned is for GetVisible
function garments.Plan(outfit)
	local shape_of = bodies.Compile(outfit.body or bodies.Read())
	local worn = {
		trunk = shape_of.Trunk,
		neck = shape_of.Neck,
		arm = shape_of.Arm,
		leg = shape_of.Leg,
	}
	local layers, below, extra = {}, {}
	local hidden = outfit.hidden or {}

	for i, data in ipairs(outfit.layers) do
		local garment = steps.Resolve("garment", data, GARMENT)
		local layer = {garment = garment, pieces = {}, shells = {}}
		local shell
		layers[i] = layer

		if hidden[data] then goto continue end

		if garment.follow.hang == true then extra = body_skeleton.SkirtBones end

		for n, piece in ipairs(garment.pieces) do
			local kind = PIECES[piece.kind] or error("unknown piece " .. tostring(piece.kind), 0)
			local resolved = steps.Resolve(piece.kind, piece, kind)

			if piece.kind == "shell" then
				-- what is on it goes with it
				if hidden[piece] then
					shell = false

					goto continue
				end

				for _, name in ipairs(LISTS) do
					resolved[name] = get_active(resolved[name])
				end

				shell = compile_shell(resolved, worn, shape_of)
				shell.key = get_shell_key(resolved, below)
				shell.own = table.serialize_sorted(resolved)
				shell.bounds = get_bounds(resolved)
				layer.shells[#layer.shells + 1] = shell
			end

			if shell == nil then error("a garment starts with a shell", 0) end

			if shell and not hidden[piece] then
				layer.pieces[#layer.pieces + 1] = {index = n, kind = piece.kind, data = resolved, shell = shell}
			end

			::continue::
		end

		for _, made in ipairs(layer.shells) do
			made.Cover()
			below[#below + 1] = made
		end

		::continue::
	end

	local pieces = {}

	if outfit.skin and not hidden[outfit.skin] then
		add_skin(pieces, outfit.skin, layers, shape_of)
	end

	for i, layer in ipairs(layers) do
		local garment = layer.garment
		local follow = get_follow(garment.follow)
		local lies = table.serialize_sorted{garment.tile, garment.weave, garment.follow}

		for _, piece in ipairs(layer.pieces) do
			local shell, data = piece.shell, piece.data
			local material = type(data.material) == "string" and data.material or garment.material
			local own = table.serialize_sorted(data)
			local field, keep, skip
			local keys = ""

			if piece.kind == "shell" then
				local outer
				outer, keys = get_outer(layers, i + 1, shell.bounds)
				field = tuck(shell.Field, outer)
				keep, skip = get_visible(outer)
			end

			pieces[#pieces + 1] = {
				id = i .. "/" .. piece.index,
				own = table.concat({own, shell.own, lies}, "\n"),
				key = table.concat({own, lies, shell.key, tostring(extra ~= nil), keys, shape_of.Key}, "\n"),
				material = material,
				where = piece.kind == "shell" and shell.Where or nil,
				surface = shell.Surface,
				stiff = garment.stiff == true,
				build = function(detail)
					return make[piece.kind](
						data,
						{
							shell = shell,
							material = material,
							tile = garment.tile,
							weave = garment.weave,
							follow = follow,
							detail = detail,
							field = field,
							keep = keep,
							skip = skip,
							bounds = shell.bounds,
						}
					)
				end,
			}
		end
	end

	return pieces, extra, shape_of, layers
end

-- a tight sweater lies inside of the skin in places, most where the neck goes over into the shoulders
local EDGE, SKIN_SLACK = 0.006, 0.03
local EVERYWHERE = {{{-10, -10, -10}, {10, 10, 10}}}

-- two functions(x, y, z) that are false for a place on the skin that the layers of a plan cover: the first where it can not be seen,
-- the second from right behind the edges of what is worn
function garments.GetVisible(layers)
	local outer = get_outer(layers, 1, EVERYWHERE)
	return (get_visible(outer, MARGIN, SKIN_SLACK)),
	(get_visible(outer, EDGE, SKIN_SLACK))
end

-- the parts of a model of an outfit, baked to one mesh for each material, and the bones it needs on top of those of the body
function garments.Build(outfit, detail, get_material, name)
	local plan, extra, shape_of = garments.Plan(outfit)
	local parts = body_mesh.Finish(
		function(detail)
			local pieces = {}

			for i, piece in ipairs(plan) do
				pieces[i] = piece.build(detail)
				pieces[i].stiff = piece.stiff
			end

			return pieces
		end,
		detail,
		get_material,
		name,
		shape_of,
		extra,
		true
	)
	return parts, extra
end

return garments
