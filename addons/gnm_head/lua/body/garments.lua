local ffi = require("ffi")
local iso = import("goluwa/render3d/model/iso_surface.lua")
local body_mesh = import("lua/body/mesh.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local lapels = import("lua/body/lapels.lua")
local shape = import("lua/body/shape.lua")
local steps = import("lua/body/garment_steps.lua")
local bodies = import("lua/body/bodies.lua")
local wrinkles = import("lua/body/wrinkles.lua")
local heads = import("lua/body/heads.lua")
local shoes = import("lua/body/shoes.lua")
local draping = import("lua/body/draping.lua")
local sewing = import("lua/body/sewing.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local strips = import("lua/body/strips.lua")
local scarf = import("lua/body/scarf.lua")
local tie = import("lua/body/tie.lua")
local skirt = import("lua/body/skirt.lua")
local shirt_collar = import("lua/body/shirt_collar.lua")
local trace_break = import("goluwa/jit/tracebreak.lua")
local lua_program = import("goluwa/render/lua_program.lua")
-- makes what a body wears out of data. An outfit lists garments from the inside out, a garment is a list of pieces and a
-- piece a list of steps (garment_steps.lua). Each garment is described whole and fitted over what is under it, then what
-- can not be seen is left out and the rest becomes one mesh per material
local garments = {}
local abs, sqrt, min, max, atan2, floor, exp = math.abs, math.sqrt, math.min, math.max, math.atan2, math.floor, math.exp
local union, cone = iso.SmoothUnion, iso.Cone
local smoothstep = steps.Smoothstep
-- how far behind the edge of a garment what is under it is left out
local MARGIN = 0.03
-- it is more where one can look under an open front (seen of halves), from how far above the button that is
local OPEN_ABOVE = 0.03
-- and how far from its edges its inside can be seen: from the hem, in front, in the slit at the back and at the seam over that
local SEEN_HEM, SEEN_EDGE, SEEN_SLIT, SEEN_SEAM = 0.1, 0.07, 0.02, 0.005
-- how much deeper a seam is, how much further out the sleeve is next to it, and how far from it that ends
local SEWN_DEPTH, SEWN_FULL, SEWN_REACH = 0.0016, 0.0022, 0.07
-- over how much of the cloth next to an armhole it goes from the arm to the chest
local STILL_OVER = 0.04
-- the sides go in with a lowered arm: between which heights that begins and is all of it, from the lower end of the
-- armhole, and the same for how far out it is from there
local TUCK_FROM, TUCK_TO, TUCK_IN, TUCK_OUT = -0.26, 0.02, -0.057, -0.007
-- how deep under a garment and how far through it something is pushed back in
local DEPTH, REACH = 0.004, 0.03
-- cloth does not follow the edge of what is under it at once: how much closer it gets for each meter away from that
local SPAN = 0.2
-- between which heights a collar presses, from where the neck starts
local COLLAR, NAPE = -0.105, 0.035
-- stiff is for what keeps its shape on any body, as a shoe does, see fitting.lua
local GARMENT = {
	-- the body that one of nobody's outfit was cut on, see wardrobe.GetChoices
	body = {},
	-- what it is worn as, see wardrobe.lua
	slot = {},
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
		-- how thick it is where one can look into it, as in a shoe. 0 is closed there
		wall = 0,
		-- panels that are sewn together and fall on what is under them, see SEWN. The lists of steps then only say where the cloth
		-- is about, for what is under it and what lies on it
		sewn = {},
		-- how close to the neck a collar presses what is under it, 0 for not at all
		grip = 0,
		armhole = {},
		-- where jeans are sewn together, see get_leg_seams
		seams = {},
		-- the threads along those, see SEWN_STITCHES
		stitches = {},
		-- what keeps the legs apart, and the sleeves from the trunk, see APART
		crotch = {},
		armpit = {},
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
		thickness = 0.0055,
		roll = 0.004,
		notch = {0.57, 0.008},
		collar_fold = false,
		collar_edge = false,
		lapel_fold = false,
		lapel_edge = false,
	},
	patch = {
		name = false,
		-- on the back instead, and how much further down it goes in the middle
		behind = {},
		point = 0,
		material = {},
		cell = 0.0036,
		smoothing = 4,
		at = false,
		size = false,
		tilt = 0,
		thickness = 0.0045,
		mirror = {},
		-- what it is sewn on with, see SEWN_STITCHES
		stitches = {},
	},
	buttons = {
		name = false,
		material = {},
		cell = 0.0016,
		smoothing = 0,
		radius = 0.0105,
		-- how far off the cloth, for one on a band
		lift = 0,
		places = false,
	},
	-- see strips.lua
	band = {
		name = false,
		material = {},
		smoothing = 4,
		y = false,
		height = 0.04,
		thickness = 0.0025,
		lap = 0.022,
	},
	loops = {
		name = false,
		material = {},
		smoothing = 4,
		y = false,
		height = 0.052,
		width = 0.011,
		thickness = 0.0018,
		lift = 0.0045,
		places = false,
	},
	fly = {
		name = false,
		material = {},
		smoothing = 4,
		top = false,
		bottom = false,
		width = 0.036,
		lap = 0.004,
		thickness = 0.0022,
	},
	stitches = {
		name = false,
		material = {},
		smoothing = 4,
		-- "front", "back", "outside" or "inside" of a leg
		on = "front",
		points = false,
		length = 0.0032,
		gap = 0.0016,
		thickness = 0.0009,
		-- how many next to each other, and how far apart
		rows = 1,
		apart = 0.0055,
		-- how far off the cloth, for those on a pocket
		lift = 0,
		-- off is only on the side that the points say
		mirror = true,
	},
	-- of a shoe that is on a "last"
	soles = {
		name = false,
		material = {},
		smoothing = 4,
		-- how far up it goes at the ball and at the heel, and how thick it is between them
		height = {0.016, 0.025},
		thickness = 0.013,
		-- how far it stands out
		welt = 0.004,
		-- how far forward the heel goes
		heel = -0.018,
	},
	laces = {
		name = false,
		material = {},
		smoothing = 4,
		-- how far forward the first and the last of the holes are, and how far they are from the middle
		from = false,
		to = false,
		rows = 4,
		apart = 0.012,
		thickness = 0.0028,
		-- how long a loop of the bow is, 0 for no bow
		bow = 0.032,
	},
	buttonholes = {
		name = false,
		material = {},
		smoothing = 2,
		width = 0.022,
		thickness = 0.0009,
		places = false,
	},
	-- what is folded down over the band around the neck of a shirt, see shirt_collar.lua. Lines are from the nape to the front
	shirt_collar = {
		name = false,
		material = {},
		smoothing = 4,
		fold = false,
		edge = false,
		thickness = 0.0018,
		-- how far it stands off in front, where there can be a tie under it
		lift = 0.004,
	},
	-- the lower part of a long coat, sewn to the lower edge of the shell and simulated, see skirt.lua
	skirt = {
		name = false,
		material = {},
		smoothing = 4,
		-- where that edge is
		y = false,
		length = 0.5,
		-- how much further out it is for each meter down
		flare = 0.2,
		-- how far down it still goes along with what it is sewn to, less and less
		hold = 0.24,
		cell = 0.022,
		-- how much of the air it feels, less is heavier
		air = 0.4,
	},
	-- see tie.lua
	tie = {
		name = false,
		material = {},
		smoothing = 6,
		-- the height of the knot, and its size: width at the top, at the bottom, height and depth
		y = false,
		knot = {0.038, 0.026, 0.04, 0.018},
		-- from the nape to the front, how wide it is there, and the length and the width of what hangs down
		path = false,
		width = 0.03,
		length = 0.42,
		blade = 0.085,
		cell = 0.015,
		air = 0.4,
	},
	-- around the neck, over all that is worn under it. Its ends hang down and are simulated, see scarf.lua
	scarf = {
		name = false,
		material = {},
		smoothing = 6,
		-- how many times it goes around, and how thick it is there
		turns = 2,
		thickness = 0.03,
		-- how far off the neck it is, and how much more in front
		room = 0.004,
		slack = 0.02,
		-- the depth of its folds, as a share of the thickness
		folds = 0.2,
		cell = 0.024,
		-- {degrees around the neck, length, width}, 0 is in front and more is to the right
		tails = {},
	},
}
garments.Pieces = PIECES
-- the threads along the edge of a patch, all but its upper one, or along the seams of jeans: how many next to each other
-- (0 is none) and how far the first is from the edge or the seam. The others are further away from it
local SEWN_STITCHES = {
	material = "thread_ochre",
	rows = 0,
	inset = 0.004,
	apart = 0.0055,
	length = PIECES.stitches.length,
	gap = PIECES.stitches.gap,
	thickness = PIECES.stitches.thickness,
}
garments.SewnStitches = SEWN_STITCHES
-- cell: how fine the cloth is that falls. fabric: its weight (kg for a square meter), how much an edge gives way when it is pulled
-- and pressed together (meters for a newton), how hard it is to bend (newton meters) and how much harder a band is.
-- panels: flat, with edges that go around counterclockwise, each begins where the last ended, {name, points}. Two points are a straight edge, more
-- of them a round one. on is what the panel is put around first, "front", "back" or "arm": the height of one for the front or
-- the back is that on the body, one for an arm goes down from the shoulder. Of a panel with mirror there is only the right half, of one for
-- an arm there are two. A panel with around has no edges: it is a band that is sewn to those edges of others, share of its length
-- is how tight it is, and top the same for its upper edge. With snug it lies on the body, also in the hollow of a back.
-- squash of a panel is instead of that of the fabric. fuller is a list of {at, radius, more, angle}: around there it is longer than
-- it is drawn by that share, in that direction (degrees, 90 is up), so it creases across it. One that is basted holds others together
-- while they fall, as the two sides of an open front, and is not there after that. An edge with joined has no hem, as a skirt goes on from it. turn = {height, lift}: where the panel ends it is turned up so far, and lies that much further out there.
-- seams: {panel.edge, panel.edge}, on both sides of the body. An edge that is sewn to itself is in the middle.
-- lines are drawn on the panels: {panel, points or edge (the name of one of its edges)}, seam if it looks sewn together there, and what else
-- SEWN_STITCHES has. The threads are to the left of where the line goes, which is inside for an edge. side is 1 or -1 for only the right
-- or the left one of two panels.
-- patches lie on them: {panel, at, size = {width, height}, point (how much longer it is in the middle), tilt (radians), lift}.
-- side is 1 or -1 for only one. With degrees, a list of directions around the body, it is on a band, and at is how high up that. rows and so on are for its stitches.
-- ribs are knitted into panels that are a rectangle or a band: {panel, width, depth, from and to (0 to 1 of its height), lift}. More than one
-- are layers of a collar that is folded over.
-- tuck: {panels, line, y, squeeze}, the part of those panels below a line (from the middle to the side) is tucked into what is worn below
-- it, whose edge is at the height y. squeeze is how much closer to the middle it is there. With around
-- it is instead of that on the waist all around, for front and back panels.
-- pads: {from, to, radius = {at the one, at the other}}, what is stuffed under the cloth, on both sides, as at the shoulders of a jacket.
-- studs: {panel, degrees or at, y, side, radius, height, lift}, buttons on a panel, stud_material is what those are made of.
-- A panel for an arm with pushed is a sleeve that is pushed up, and goes only as far down as that, with its folds from pushed_from on. The cuff has hold, and stays where it is.
-- thread is the material of all of those. moving is false for what is too tight to move by itself
local SEWN = {
	cell = 0.009,
	thickness = 0.0014,
	fabric = {},
	panels = false,
	seams = false,
	lines = {},
	patches = {},
	ribs = {},
	tuck = {},
	pads = {},
	studs = {},
	thread = "thread_ochre",
	stud_material = "brass_old",
	moving = {},
}
local SEWN_PATCH = {point = 0, tilt = 0, lift = 0.002}
-- damping: how soon it stops moving on the body when it is worn, 1/s. What is thin and light does at once
local FABRIC = {
	weight = 0.19,
	stretch = 2.5e-3,
	squash = 5e-3,
	-- how thick the air between the cloth and what it lies on is
	gap = 0.0035,
	bend = 1.5e-5,
	band = 2,
	damping = 20,
}
garments.Sewn, garments.Fabric = SEWN, FABRIC
-- how far one can look into it
local SEWN_SEEN = 0.07
-- what is this far below the line that it is tucked in along is not there
local TUCK_SEEN = 0.0005
-- parts of a cloth melt into each other where they are close, down to here: how far that is under the crotch and the
-- armpit of the body, how much room there is between them from there on (0 leaves them as they are), and how round the
-- cloth is along that, or how softly a sleeve still goes over into the trunk where they are close
local APART = {
	crotch = {drop = 0.02, gap = 0.008, blend = 0.012},
	armpit = {drop = 0.03, gap = 0.01, blend = 0.01},
}
garments.Apart = APART
-- how round a sleeve and the trunk are where they are cut apart, and from how far above that on they get to how softly they
-- join there
local ROUND, FADE = 0.008, 0.05

local function corner(a, b, k)
	return -union(-a, -b, k)
end

-- a slit in a solid below a height. away is how far a place is from the middle of it, half how wide it is to each side
local function slit(d, away, y, top, half, k)
	if y > top then away = sqrt(away * away + (y - top) * (y - top)) end

	return corner(d, half - away, k)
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

-- two lines at once: as far from 0 as the nearer one, and less than 0 between them
local function cross(a, b)
	return a * b / sqrt(a * a + b * b + 1e-12)
end

-- how far a place is from where the panels of jeans are sewn together, less than 0 on every other one: down both sides of
-- how high the yoke is at a place to the side
function garments.GetYoke(yoke, side)
	return yoke[1] + (yoke[2] - yoke[1]) * side / 0.15
end

-- the height and side of a place on the edge of a pocket in front, or as far away from it: 0 is next to the fly, 1 at the
-- outside
function garments.GetPocket(pocket, share, away)
	local angle = (3 + 71 * share) / 180 * math.pi
	return pocket[1] - (pocket[3] + away) * math.sin(angle),
	pocket[2] - (pocket[4] + away) * math.cos(angle)
end

-- the legs, in the middle, and the yoke behind and the edges of the pockets in front (seams of a shell)
local function get_leg_seams(seams, body)
	local J, crotch = body.Joints, body.Crotch
	local thigh, shin, length = body.Thigh, body.Shin, distance(J.hip, J.knee)
	local yoke, get_yoke = seams.yoke, garments.GetYoke
	local pocket_y, pocket_z, high, wide = seams.pocket[1], seams.pocket[2], seams.pocket[3], seams.pocket[4]
	return function(x, y, z)
		local side = abs(z)
		local _, forward = along(thigh, shin, length, x, y, side)
		local across

		if forward > 0 then
			across = (
					sqrt(((y - pocket_y) / high) ^ 2 + ((side - pocket_z) / wide) ^ 2) - 1
				) * min(high, wide)
		else
			across = y - get_yoke(yoke, side)
		end

		-- the one in the middle ends where the legs part
		local middle = side + max(crotch - y, 0) * 2
		return cross(cross(forward, across), z < 0 and -middle or middle)
	end
end

-- how the edge that a step cuts is finished, nil for one that is only cut off: a band as wide as band is on top of the rest by
-- lift, like a cuff that is folded up, and the end is round by roll instead of flat. Returns what that adds to the distance
-- to the cloth, and how far a place is from the upper edge of the band, more than 0 on it
local function get_edge(list, kind, context)
	for _, step in ipairs(list) do
		if step.kind == kind and not step.off then
			local band, lift, roll = step.band or 0, step.lift or 0, step.roll or 0

			if band == 0 and roll == 0 then return end

			local past = steps.Compile({step}, context).cut

			local function get_band(x, y, side)
				return past(x, y, side, side) + band
			end

			return function(x, y, side)
				local on = get_band(x, y, side)

				if on < -0.03 then return 0 end

				local d = 0

				if band > 0 then
					d = SEWN_DEPTH * exp(-abs(on) / 0.003) - lift * smoothstep(-0.001, 0.004, on)
				end

				if roll > 0 then
					local t = min(max(1 + (on - band) / roll, 0), 1)
					d = d + roll * (1 - sqrt(1 - t * t * 0.95))
				end

				return d
			end,
			band > 0 and get_band or nil
		end
	end
end

-- the solid of a shell: Solid is it before its edges are cut, Cut how far a place is past them, and Field both
local function compile_shell(piece, worn, body)
	local context = {Body = body, Worn = worn, Outline = get_outline(piece.outline)}
	-- what is worn under it, as it is before the shell itself is put over that
	local shell = {
		piece = piece,
		Under = worn.trunk,
		Body = body,
		Worn = {trunk = worn.trunk, arm = worn.arm, leg = worn.leg, neck = worn.neck},
	}
	local trunk = steps.Compile(piece.trunk, context)
	local arm = steps.Compile(piece.arm, context)
	local leg = steps.Compile(piece.leg, context)
	local foot = steps.Compile(piece.foot, context)
	local whole = steps.Compile(piece.steps, context)
	local cut = whole.cut or nothing
	local arm_cut = arm.cut
	local armhole = piece.armhole.high and piece.armhole
	shell.trunk, shell.arm, shell.leg = trunk.shape, arm.shape, leg.shape
	shell.Last, shell.Outline = context.Last, context.Outline
	shell.Relief, shell.Sharp, shell.Leather = context.Relief, context.Sharp, context.Leather
	local pressed = {}

	for _, made in ipairs{trunk, arm, leg, foot, whole} do
		pressed[#pressed + 1] = made.wrinkle
	end

	shell.Wrinkles = steps.CombineWrinkles(pressed)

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
	local first, inner, last, outer, crown, round, blend_low, blend_high

	if armhole then
		first, inner, last, outer = armhole.low[1], armhole.low[2], armhole.high[1], armhole.high[2]
		crown, round = armhole.crown, armhole.round or 0.008
		blend_low, blend_high = armhole.blend[1], armhole.blend[2]

		function shell.Armhole(y)
			return inner + (outer - inner) * smoothstep(first, last, y)
		end
	end

	local trunk_shape, arm_shape, leg_shape, foot_shape = trunk.shape, arm.shape, leg.shape, foot.shape
	local whole_shape, halves = whole.shape, whole.halves
	local crotch = steps.Resolve("crotch", piece.crotch, APART.crotch)
	local armpit = steps.Resolve("armpit", piece.armpit, APART.armpit)
	local crotch_y, crotch_half, crotch_blend = body.Crotch - crotch.drop, crotch.gap / 2, crotch.blend
	local armpit_y, armpit_half, armpit_blend = body.Armpit[2] - armpit.drop, armpit.gap / 2, armpit.blend
	local body_arm, body_trunk = body.Arm, body.Trunk
	local legs_part = leg_shape ~= nil and crotch_half > 0
	local arms_part = arm_shape ~= nil and trunk_shape ~= nil and armpit_half > 0
	-- it is thinner than the mesh is fine, which has to have corners in the middle of it then
	shell.IsSlit = legs_part
	local sewn = armhole and armhole.seam == true
	local leg_seams = piece.seams.yoke and get_leg_seams(piece.seams, body)
	-- a collar that is sewn on: more than 0 on it, which is where it is further out than the rest of the trunk
	local get_collar

	for i, step in ipairs(piece.trunk) do
		if step.kind == "collar" and step.seam == true and not step.off then
			local rest = {}

			for k, other in ipairs(piece.trunk) do
				if k ~= i then rest[#rest + 1] = other end
			end

			local collar, others = steps.Compile({step}, context).shape, steps.Compile(rest, context).shape
			local bottom = step.bottom

			function get_collar(x, y, side)
				-- it lies on the chest for a bit in front, where neither of them is further out
				local up = y - bottom - 0.025 - (x + 0.05) * 0.12

				if up < -SEWN_REACH or side > 0.14 then return -1 end

				return min(others(1, x, y, side, side) - collar(1, x, y, side, side), up) * 0.7
			end

			break
		end
	end

	local finish_hem, get_hem = get_edge(piece.steps, "hem", context)
	local finish_cuff, get_cuff = get_edge(piece.arm, "cuff", context)
	local steps_by_part = {trunk = trunk_shape, arm = arm_shape, leg = leg_shape, foot = foot_shape}

	local function get_solid(x, y, z, arm_cut)
		trace_break()
		local side = abs(z)
		local d = 1

		if trunk_shape then d = trunk_shape(d, x, y, side, side) end

		if arm_shape and y > 0.95 then
			if d > 0.3 and side < 0.3 then return d - 0.08 end

			local own, softness = arm_shape(1, x, y, side, side), 0.03
			local seam = 1

			-- see shell.Seam
			if sewn and y > 1.2 and side > 0.1 then
				local out = d - own + 0.2 * smoothstep(first, last - 0.03, y)
				seam = union(side - shell.Armhole(y), out * 0.7, 0.1)
			end

			if finish_cuff then own = own + finish_cuff(x, y, side) end

			if arm_cut then own = max(own, arm_cut(x, y, side, side)) end

			if armhole then
				local up = smoothstep(first - 0.02, first + 0.03, y)
				d = corner(d, side - shell.Armhole(y) - 0.1 * (1 - up), 0.003)
				-- the sleeve falls in a straight line from the corner of the shoulder
				local ahead = x + 0.055
				own = corner(own, (side - outer) * 0.77 + (y - crown) * 0.64 + ahead * ahead * 1.9, round)
				-- in one line with the shoulder at the top, and gathered at the armpit
				softness = blend_low + (blend_high - blend_low) * smoothstep(first, last - 0.035, y)
			end

			if arms_part and y < armpit_y + FADE then
				-- along where it is as far to the arm as to the trunk. They join less softly there, where that would
				-- only fill the room between them again
				local away = abs(body_arm(x, y, side) - body_trunk(x, y, side)) / 2
				d = slit(d, away, y, armpit_y, armpit_half, ROUND)
				own = slit(own, away, y, armpit_y, armpit_half, ROUND)
				softness = armpit_blend + (
						softness - armpit_blend
					) * smoothstep(armpit_y, armpit_y + FADE, y)
			end

			d = union(d, own, softness)

			-- the sleeve is fuller next to where it is sewn on, and both go down to there
			if seam < SEWN_REACH and seam > -SEWN_REACH then
				d = d + SEWN_DEPTH * exp(-abs(seam) / 0.006)

				if seam > 0 then d = d - SEWN_FULL * seam / 0.012 * exp(1 - seam / 0.012) end
			end
		end

		if get_collar then
			local seam = get_collar(x, y, side)

			if seam > -SEWN_REACH and seam < SEWN_REACH then
				d = d + SEWN_DEPTH * exp(-abs(seam) / 0.005)
			end
		end

		if leg_shape and y < 1.1 then
			d = union(leg_shape(1, x, y, side, side), d, 0.035)
		end

		if foot_shape then d = min(d, foot_shape(1, x, y, side, side)) end

		if whole_shape then d = whole_shape(d, x, y, side, z) end

		if finish_hem then d = d + finish_hem(x, y, side) end

		if leg_seams then d = d + SEWN_DEPTH * exp(-abs(leg_seams(x, y, z)) / 0.004) end

		if legs_part then d = slit(d, side, y, crotch_y, crotch_half, crotch_blend) end

		return d
	end

	function shell.Solid(x, y, z)
		return get_solid(x, y, z, arm_cut)
	end

	-- with sleeves that go on
	function shell.Whole(x, y, z)
		return get_solid(x, y, z)
	end

	function shell.Field(x, y, z)
		return max(shell.Solid(x, y, z), cut(x, y, abs(z), z))
	end

	function shell.Cut(x, y, z)
		local side = abs(z)
		local d = cut(x, y, side, z)

		if arm_cut and y > 0.8 and side > 0.15 then
			local own = arm_cut(x, y, side, z)

			if own > d and body.Arm(x, y, side) < body.Trunk(x, y, side) then
				d = own
			end
		end

		return d
	end

	if halves then
		local common, solid = shell.Cut, shell.Whole

		local function get_layer(half, turn)
			local own_cut, change = half.Cut, half.Change

			local function past(x, y, z)
				return max(common(x, y, z), own_cut(x, y, z * turn))
			end

			local function uncut(x, y, z)
				return change(solid(x, y, z), x, y, z * turn)
			end

			return {
				turn = turn,
				rim = past,
				uncut = uncut,
				field = function(x, y, z)
					return max(uncut(x, y, z), past(x, y, z))
				end,
			}
		end

		-- the left one is on top
		local over, under = get_layer(halves.Over, -1), get_layer(halves.Under, 1)
		local cut_over, cut_under = over.rim, under.rim
		local field_over, field_under = over.field, under.field
		shell.Halves, shell.Layers = halves, {over, under}

		function shell.Cut(x, y, z)
			return min(cut_over(x, y, z), cut_under(x, y, z))
		end

		function shell.Field(x, y, z)
			return min(field_over(x, y, z), field_under(x, y, z))
		end
	end

	function shell.Surface(y, z, behind)
		local facing = behind and -1 or 1
		local x = behind and -0.26 or 0.22

		for _ = 1, 40 do
			x = x - shell.Solid(x, y, z) * 0.7 * facing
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

	if leg_seams then shell.Seam = leg_seams end

	if context.Panels then
		function shell.Seam(x, y, z)
			local side, found = abs(z), 1

			for i = 1, #context.Panels do
				found = cross(found, context.Panels[i](x, y, side))
			end

			return found
		end
	end

	if get_collar then
		function shell.Seam(x, y, z)
			return get_collar(x, y, abs(z))
		end

		shell.Collar = get_collar
	end

	if armhole then
		-- more than 0 on the sleeve. It is sewn on at the armhole, and below that where it comes out of the trunk
		local function get_sleeve(x, y, side)
			if y < 1.2 or side < 0.1 then return -1 end

			local own = arm_shape(1, x, y, side, side)
			local out = trunk_shape(1, x, y, side, side) - own + 0.2 * smoothstep(first, last - 0.03, y)
			return union(side - shell.Armhole(y), out * 0.7, 0.1)
		end

		if armhole.seam then
			local slit_y = halves and halves.Slit

			function shell.Seam(x, y, z)
				local side = abs(z)

				-- the one at the back is between the two halves
				if slit_y and side < 0.05 then
					return x < -0.05 and y > slit_y and -side or -1
				end

				local sleeve = get_sleeve(x, y, side)

				-- they are far from each other
				if get_collar then return max(sleeve, get_collar(x, y, side)) end

				return sleeve
			end

			shell.Sleeve = get_sleeve
		end

		local still, tuck = armhole.still or 0, armhole.tuck or 0

		-- how much of what goes with the arm there goes with the chest instead, and how much then goes with the arm on
		-- top of that, see skin.lua
		if still > 0 or tuck > 0 then
			function shell.Hold(x, y, z)
				local side = abs(z)
				local trunk = smoothstep(0, STILL_OVER, -get_sleeve(x, y, side))
				return still * trunk,
				tuck * trunk * smoothstep(first + TUCK_FROM, first + TUCK_TO, y) * smoothstep(inner + TUCK_IN, inner + TUCK_OUT, side)
			end
		end
	end

	-- the upper edges of the bands as well
	for _, get_band in ipairs{get_hem or false, get_cuff or false} do
		if get_band then
			local others = shell.Seam

			function shell.Seam(x, y, z)
				local side = abs(z)
				local on = get_band(x, y, side)

				if get_band == get_cuff and (y < 0.95 or side < 0.15) then on = -1 end

				return others and cross(others(x, y, z), on) or on
			end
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

			return min(under(x, y, side), max(own(1, x, y, side, side), past * SPAN))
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
-- each panel starts somewhere else on the texture, by whole repeats of it. The weave does not show that, but the wrinkles
-- are not the same on both arms and legs then, as they repeat after another distance
local PANELS = {}

for i, name in ipairs{
	"back",
	"sleeve",
	"under_sleeve",
	"leg_front",
	"leg_back",
	"collar",
	"collar_back",
} do
	PANELS[name] = {name, i * 2, i * 3}
	PANELS[name .. "_left"] = {name, i * 2 + 5, i * 3 + 8}
end

PANELS.front = {"front", 0, 0}
local LEFT = {
	sleeve = "sleeve_left",
	under_sleeve = "under_sleeve_left",
	leg_front = "leg_front_left",
	leg_back = "leg_back_left",
}

-- the cloth is cut in panels, and the weave runs along each: a front and a back, two along a sleeve and a leg. The ribs
-- of a knitted one go straight up the chest and around the neck
local function get_weave(weave, shell, body, tile)
	if not weave.kind then return end

	weave = steps.Resolve("weave", weave, WEAVE)
	local around = arc(weave.width, weave.depth, weave.square)
	local ribs = weave.kind == "ribs"
	local arm, trunk, armhole = shell.arm, shell.trunk, shell.Armhole
	local J = body.Joints
	local upper_arm, lower_arm, arm_length = body.UpperArm, body.LowerArm, distance(J.shoulder, J.elbow)
	local thigh, shin, thigh_length = body.Thigh, body.Shin, distance(J.hip, J.knee)
	local neck, neck_y, armpit = body.NeckMiddle, J.neck[2], body.Armpit

	local function get_middle(y)
		local middle = shell.Middle(min(y, 1.46))

		if ribs then
			local leaning = neck[1] + 0.18 * (y - neck[2])
			middle = middle + (leaning - middle) * smoothstep(armpit[2] - 0.1, neck_y - 0.06, y)
		end

		return middle
	end

	local function get_panel(x, y, z)
		local side = abs(z)

		if shell.leg then
			local _, u = along(thigh, shin, thigh_length, x, y, z)
			return u > 0 and "leg_front" or "leg_back"
		end

		local on_sleeve

		if shell.Collar and shell.Collar(x, y, side) > 0 then
			return x > get_middle(y) and "collar" or "collar_back"
		end

		if shell.Sleeve and y > 1.2 then
			on_sleeve = shell.Sleeve(x, y, side) > 0
		else
			on_sleeve = arm and
				y > 0.9 and
				side > (
					y > armpit[2] - 0.02 and
					(
						armhole and
						armhole(y) or
						armpit[3] + 0.019
					)
					or
					armpit[3] - 0.026
				)
				and
				arm(1, x, y, side, side) < trunk(1, x, y, side, side) + 0.03 * smoothstep(1.34, 1.4, y)
		end

		if on_sleeve then
			local _, u, v = along(upper_arm, lower_arm, arm_length, x, y, z)
			return abs(atan2(u, v)) < 2.1 and "sleeve" or "under_sleeve"
		end

		return x > (
				y > 1.46 and
				(
					not ribs or
					shell.Collar
				)
				and
				SHOULDER_X or
				get_middle(y)
			)
			and
			"front" or
			"back"
	end

	local function lay_out(name, x, y, z)
		if name == "leg_front" or name == "leg_back" then
			local s, u, v = along(thigh, shin, thigh_length, x, y, z)
			local across, down = weave.leg * atan2(v, name == "leg_front" and u or -u), -s
			-- up there it goes around the hips, from the seam in the middle
			local up = smoothstep(body.Crotch - 0.03, body.Crotch + 0.07, y)

			if up > 0 then
				local forward = x - get_middle(y)
				local angle = atan2(abs(z), name == "leg_front" and forward or -forward)
				across = across + (around(angle) - J.hip[3] - across) * up
				down = down + (y - J.hip[2] - down) * up
			end

			return across, down
		end

		if name == "sleeve" or name == "under_sleeve" then
			local s, u, v = along(upper_arm, lower_arm, arm_length, x, y, z)
			return weave.arm * atan2(u, name == "sleeve" and v or -v), -s
		end

		local forward = x - get_middle(y)

		if name == "collar" or name == "collar_back" then
			return weave.neck * atan2(z, max(name == "collar" and forward or -forward, 0.001)),
			y
		end

		if name == "back" then forward = -forward end

		local angle = atan2(z, max(forward, 0.001))
		local u = around(angle)

		if ribs and not shell.Collar then
			-- they come closer to each other from the chest to the neck, and run along the top of the shoulder
			return u + (weave.neck * angle - u) * smoothstep(armpit[2] - 0.1, neck_y - 0.015, y),
			y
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

	local function chart(x, y, z)
		local name = get_panel(x, y, z)
		return z < 0 and LEFT[name] or name
	end

	local function uv(name, x, y, z)
		local panel = PANELS[name]
		local u, v = lay_out(panel[1], x, y, z)
		return u + panel[2] * tile, v + panel[3] * tile
	end

	return chart, uv
end

-- a collar is lower in front
local function get_neck_share(low, high, x, y)
	return smoothstep(low, high, y + (x + 0.056) * 0.4)
end

local FOLLOW = {padding = 0, hang = {}, neck = {}, span = 0}
-- what a skirt that hangs goes with instead of the legs, and between which heights it does so more and more. The skin does
-- that within a few centimeters of the hip, and cloth that is further out would turn over there when a leg goes back
local HANGS = {
	Pelvis = true,
	Spine = true,
	Spine1 = true,
	L_Thigh = true,
	R_Thigh = true,
	L_Calf = true,
	R_Calf = true,
}
local HANG_FROM, HANG_TO = 1.05, 0.86

-- which bones it goes with, if not those of the skin there. padding: the shoulders go with the chest this much further
-- out than the skin under them. hang: below the hips it hangs instead of being stretched over the legs. neck: between
-- these heights it goes over from the chest to the neck, which it only does like the skin without this. The function has how much of a place hangs with the right
-- leg, if that is not from where it is
local function get_follow(data)
	local info = steps.Resolve("follow", data, FOLLOW)
	local padding, hang = info.padding, info.hang == true
	local low, high = info.neck[1], info.neck[2]

	if padding == 0 and not hang and not low then return end

	-- those of the place it is at, as this is made once and not for every place
	local add_bone, rest, hanging, hung = nil, 1, 0, 0

	local function add_skin(name, weight)
		weight = weight * rest

		if hang and HANGS[name] then
			hung = hung + weight * hanging
			weight = weight * (1 - hanging)

			-- the rest of it stays with the hips
			if name:find("^[LR]_") then name = "Pelvis" end
		end

		add_bone(name, weight)
	end

	return function(place, add, x, y, z, right)
		local side = abs(z)
		side = side - padding * smoothstep(1.46, 1.53, y) * smoothstep(0.1, 0.15, side)
		local neck = low and get_neck_share(low, high, x, y) or 0

		if neck > 0 then add("Neck1", neck) end

		add_bone, rest, hung = add, 1 - neck, 0
		hanging = 1 - smoothstep(HANG_TO, HANG_FROM, y)
		place(add_skin, x, y, z < 0 and -side or side)

		if hung > 0 then
			local front = smoothstep(-0.05, 0.05, x)
			right = right or smoothstep(-0.06, 0.06, z)
			add("Skirt_Front_R", hung * front * right)
			add("Skirt_Back_R", hung * (1 - front) * right)
			add("Skirt_Front_L", hung * front * (1 - right))
			add("Skirt_Back_L", hung * (1 - front) * (1 - right))
		end
	end
end

-- over how much of its height a half that is cut open goes over to its own leg
local APART_OVER = 0.04

-- the same for the parts of a shell that is cut in two: each half hangs with its own leg from where it is open
local function get_half_follow(follow, halves)
	if not follow then return end

	return function(place, add, x, y, z, turn)
		local from = x > 0 and halves.Button or halves.Slit
		local apart = 1 - smoothstep(from - APART_OVER, from, y)
		local right = smoothstep(-0.06, 0.06, z)
		turn = turn or (z < 0 and -1 or 1)
		return follow(place, add, x, y, z, right + ((turn > 0 and 1 or 0) - right) * apart)
	end
end

-- a surface under others: it stays below them where they cover it. outer are the shells over it
local function tuck(field, outer, body)
	local functions = {}
	local neck, low, high = body.Neck, body.Joints.neck[2] + COLLAR, body.Joints.neck[2] + NAPE

	for i, shell in ipairs(outer) do
		local cut, solid = shell.Cut, shell.Solid
		local hold, grip = shell.piece.hold, shell.piece.grip
		functions[i] = function(d, x, y, z)
			-- at the sides and the back. It lets go little by little to the front, which may be open
			if grip > 0 and y > low and y < high then
				local side = abs(z)
				local loose = 0.12 * smoothstep(-0.04, 0.07, x) * (1 - smoothstep(0.05, 0.12, side))
				d = max(d, min(neck(x, y, side) - grip - loose, y - low, high - y))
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
local function get_visible(outer)
	local hides, hides_all = {}, {}

	for i, shell in ipairs(outer) do
		local cut, solid = shell.Cut, shell.Solid
		local open_margin, open_from = 0, -1
		-- the cloth of a sewn one is not where its solid is, as under the arms
		local slack = shell.sewn and 0.03 or 0.002

		if shell.Halves then
			open_margin, open_from = shell.Halves.Seen - MARGIN, shell.Halves.Button + OPEN_ABOVE
		end

		hides[i] = function(x, y, z)
			local behind = MARGIN + open_margin * (1 - smoothstep(open_from, open_from + 0.02, y))
			return cut(x, y, z) < -behind and solid(x, y, z) < slack
		end
		hides_all[i] = function(x, y, z, reach, d)
			local behind = MARGIN + open_margin * (1 - smoothstep(open_from, open_from + 0.02, y - reach))
			return cut(x, y, z) < -behind - reach and solid(x, y, z) < d + 0.01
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

-- between a hull and the end of where the solid is looked for
local ROOM = 0.02

local function get_bounds(piece)
	local low, high, wide = piece.trunk[1] and 0.7 or 0, 1.7, 0.3

	if piece.foot[1] then
		return body_mesh.Sides({-0.14, -0.02, 0.004}, {0.22, 0.14, 0.2})
	end

	for _, step in ipairs(piece.steps) do
		if step.kind == "hem" then low = step.y - 0.03 end

		if step.kind == "top" then high = step.y + 0.05 end
	end

	local back, front = -0.24, 0.2

	-- one that is made wider than any of ours is
	for _, step in ipairs(piece.trunk) do
		if step.kind == "profile" then
			for _, station in ipairs(step.stations) do
				front = max(front, station[2] + station[4] + ROOM)
				back = min(back, station[2] - station[5] - ROOM)
				wide = max(wide, station[3] + ROOM)
			end
		end
	end

	if piece.arm[1] then wide = 0.62 end

	return {{{back, low, -wide}, {front, high, wide}}}
end

local make = {}
local cover

-- what of a cloth moves when it is worn, for body_mesh.Sheet
local function get_moving(cloth, id, data, made_of, placed, count)
	local fabric = data.fabric
	local sheet = cloth.sheet
	local points, shares = sewing.Locate(sheet, cloth)
	local triangles = ffi.new("uint16_t[?]", sheet.triangle_count * 3)

	for i = 0, sheet.triangle_count * 3 - 1 do
		triangles[i] = sheet.point[sheet.triangles[i]]
	end

	-- the vertex that is the most of it
	local anchors, best = ffi.new("uint32_t[?]", sheet.point_count), ffi.new("double[?]", sheet.point_count)

	for i = 0, cloth.count * 3 - 1 do
		local point = points[i]

		if shares[i] > best[point] then
			best[point], anchors[point] = shares[i], floor(i / 3)
		end
	end

	-- what is turned up goes with what it lies on
	local all_points, all_shares = ffi.new("int32_t[?]", count * 3), ffi.new("double[?]", count * 3)

	for i = 0, count - 1 do
		local from = made_of[i] or i

		for k = 0, 2 do
			all_points[i * 3 + k], all_shares[i * 3 + k] = points[from * 3 + k], shares[from * 3 + k]
		end
	end

	-- what is between the vertices of the cloth moves by where it is
	local ids = {}

	for i in pairs(placed) do
		ids[#ids + 1] = i
	end

	if ids[1] then
		local own = {
			count = #ids,
			panels = cloth.panels,
			X = ffi.new("double[?]", #ids),
			Y = ffi.new("double[?]", #ids),
			panel = ffi.new("int32_t[?]", #ids),
		}

		for n, i in ipairs(ids) do
			own.panel[n - 1], own.X[n - 1], own.Y[n - 1] = unpack(placed[i])
		end

		local points, shares = sewing.Locate(sheet, own)

		for n, i in ipairs(ids) do
			for k = 0, 2 do
				all_points[i * 3 + k], all_shares[i * 3 + k] = points[n * 3 - 3 + k], shares[n * 3 - 3 + k]
			end
		end
	end

	-- what is tucked in does not move, and less so close to there
	local moves

	if data.tuck.panels then
		moves = ffi.new("double[?]", count)

		for i = 0, count - 1 do
			local from = made_of[i] or i
			local deep = sewing.GetTucked(
				data.tuck,
				cloth.panels[cloth.panel[from]].name,
				placed[i] and placed[i][2] or cloth.X[from],
				placed[i] and placed[i][3] or cloth.Y[from]
			)
			moves[i] = deep and max(min(-deep / 0.05, 1), 0) or 1
		end
	end

	return {
		id = id,
		damping = fabric.damping,
		bend = fabric.bend,
		count = sheet.point_count,
		triangles = triangles,
		behind = sheet.behind,
		anchors = anchors,
		points = all_points,
		shares = all_shares,
		moves = moves,
	}
end

-- the part of a panel that is turned up where it ends is one more layer on it, with a round edge at both ends. Returns which vertex each
-- new one lies on
local TURN_STEPS = 5

local function turn_up(mesh, cloth, tile)
	local made_of, copies = {}, {}
	local s, point = cloth.from_open, cloth.point
	local P, N = cloth.P, {}
	local triangles, faces, sides = cloth.triangles, {}, {}

	for i = 0, cloth.count - 1 do
		local n = mesh.vertices[i].normal
		N[i] = {n[0], n[1], n[2]}
	end

	local heights = {}

	for index, panel in ipairs(cloth.panels) do
		if panel.turn then
			-- up to a row of corners
			local best = 0

			for i = 0, cloth.count - 1 do
				if
					cloth.panel[i] == index and
					abs(s[i] - panel.turn.height) < abs(best - panel.turn.height)
				then
					best = s[i]
				end
			end

			heights[index] = best
		end
	end

	for t = 0, cloth.triangle_count - 1 do
		local a, b, c = triangles[t * 3], triangles[t * 3 + 1], triangles[t * 3 + 2]
		local height = heights[cloth.panel[a]]

		if height and max(s[a], s[b], s[c]) < height + 1e-4 then
			faces[#faces + 1] = {a, b, c}

			for k, v in ipairs{{a, b}, {b, c}, {c, a}} do
				sides[point[v[1]] * cloth.point_count + point[v[2]]] = true
			end
		end
	end

	-- which way is out of the turned part at its two ends, for each point there
	local out, ends = {}, {}

	for _, face in ipairs(faces) do
		for k = 1, 3 do
			local a, b, c = face[k], face[k % 3 + 1], face[(k + 1) % 3 + 1]

			if not sides[point[b] * cloth.point_count + point[a]] then
				ends[#ends + 1] = {a, b}
				local pa, pb, pc = point[a] * 3, point[b] * 3, point[c] * 3
				local bx, by, bz = P[pb] - P[pa], P[pb + 1] - P[pa + 1], P[pb + 2] - P[pa + 2]
				local cx, cy, cz = P[pc] - P[pa], P[pc + 1] - P[pa + 1], P[pc + 2] - P[pa + 2]
				local along = (bx * cx + by * cy + bz * cz) / max(bx * bx + by * by + bz * bz, 1e-12)
				local x, y, z = bx * along - cx, by * along - cy, bz * along - cz
				local length = max(sqrt(x * x + y * y + z * z), 1e-9)

				for _, i in ipairs{point[a], point[b]} do
					local o = out[i] or {0, 0, 0}
					out[i] = o
					o[1], o[2], o[3] = o[1] + x / length, o[2] + y / length, o[3] + z / length
				end
			end
		end
	end

	local function add(i, turn, around)
		local p, n, o = point[i] * 3, N[i], out[point[i]] or {0, 0, 0}
		local lift = turn.lift
		-- from on top around the edge down to the cloth it lies on
		local angle = around * math.pi
		local up, away = lift / 2 * (1 + math.cos(angle)), lift / 2 * math.sin(angle)
		local length = max(sqrt(o[1] ^ 2 + o[2] ^ 2 + o[3] ^ 2), 1e-9)
		local nx, ny, nz = n[1] * math.cos(angle) + o[1] / length * math.sin(angle),
		n[2] * math.cos(angle) + o[2] / length * math.sin(angle),
		n[3] * math.cos(angle) + o[3] / length * math.sin(angle)
		-- the weave goes on around the edge
		local panel = cloth.panel[i]
		local back = cloth.panels[panel].band and 1 or -1
		local further = s[i] < 1e-4 and -1 or 1
		local id = mesh:Vertex(
			P[p] + n[1] * up + o[1] / length * away,
			P[p + 1] + n[2] * up + o[2] / length * away,
			P[p + 2] + n[3] * up + o[3] / length * away,
			nx,
			ny,
			nz,
			cloth.X[i] / tile + panel * 2,
			(cloth.Y[i] + back * (2 * s[i] + further * around * lift * 1.5)) / tile + panel * 3
		)
		mesh:SetVertexTextureBlend(id, 0)
		made_of[id] = i
		return id
	end

	local function get(i, k)
		copies[i] = copies[i] or {}
		copies[i][k] = copies[i][k] or add(i, cloth.panels[cloth.panel[i]].turn, k / TURN_STEPS)
		return copies[i][k]
	end

	for _, face in ipairs(faces) do
		mesh:Triangle(get(face[1], 0), get(face[2], 0), get(face[3], 0))
	end

	for _, side in ipairs(ends) do
		local a, b = side[1], side[2]

		for k = 1, TURN_STEPS do
			local a0, b0, a1, b1 = get(a, k - 1), get(b, k - 1), get(a, k), get(b, k)
			mesh:Triangle(b0, a0, a1)
			mesh:Triangle(b0, a1, b1)
		end
	end

	return made_of
end

-- a shell that is sewn out of panels. The cloth falls once, and what is seen from further away has fewer corners in the same places
local PATCH_CELL = 0.006

local function get_patch_place(patch, x, y)
	local c, s = math.cos(patch.tilt), math.sin(patch.tilt)
	return patch.at[1] + x * c - y * s, patch.at[2] + x * s + y * c
end

-- pockets and loops, which are on the cloth where its folds put it
local function add_patch(mesh, surface, patch, side, tile, detail, made_of)
	local half, height = patch.size[1] / 2, patch.size[2]
	local columns = max(floor(half * 2 / PATCH_CELL * detail / 2 + 0.5), 1) * 2
	local rows = max(floor(height / PATCH_CELL * detail + 0.5), 2)
	local panel = surface.GetPanel(patch.panel, side)
	local lift = patch.lift

	-- out_x and out_y: which way is out of its edge, around: from on top (0) down to the cloth (1)
	local function add(i, k, out_x, out_y, around)
		local across = i / columns * 2 - 1
		local x, y = across * half, height / 2 - k / rows * (height + patch.point * (1 - abs(across)))
		local angle = around * math.pi / 2
		local away = math.sin(angle) * lift * 0.5
		local px, py = get_patch_place(patch, x + out_x * away, y + out_y * away)
		local p, vertex = surface.At(patch.panel, side, px, py, lift * math.cos(angle) - 0.0004 * around)
		local nx, ny, nz = p[4], p[5], p[6]

		if around > 0 then
			local qx, qy = get_patch_place(patch, x + out_x * 0.004, y + out_y * 0.004)
			local rx, ry = get_patch_place(patch, x, y)
			local q, r = surface.At(patch.panel, side, qx, qy, 0), surface.At(patch.panel, side, rx, ry, 0)
			local dx, dy, dz = q[1] - r[1], q[2] - r[2], q[3] - r[3]
			local length = max(sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
			local c, s = math.cos(angle), math.sin(angle)
			nx, ny, nz = nx * c + dx / length * s, ny * c + dy / length * s, nz * c + dz / length * s
			length = max(sqrt(nx * nx + ny * ny + nz * nz), 1e-9)
			nx, ny, nz = nx / length, ny / length, nz / length
		end

		-- another part of the weave than what is beside it
		local id = mesh:Vertex(
			p[1],
			p[2],
			p[3],
			nx,
			ny,
			nz,
			px / tile + panel * 2 + 0.37,
			py / tile + panel * 3 + 0.21
		)
		-- shade where it is sewn on
		mesh:SetVertexTextureBlend(id, around)
		made_of[id] = vertex or 0
		return id, p
	end

	local ids, places = {}, {}

	for i = 0, columns do
		ids[i], places[i] = {}, {}

		for k = 0, rows do
			ids[i][k], places[i][k] = add(i, k, 0, 0, 0)
		end
	end

	-- which way around is out
	local a, b, c = places[0][0], places[0][1], places[1][0]
	local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
	local vx, vy, vz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
	local out = (
			uy * vz - uz * vy
		) * a[4] + (
			uz * vx - ux * vz
		) * a[5] + (
			ux * vy - uy * vx
		) * a[6] > 0

	local function quad(p, q, r, s)
		if not out then q, s = s, q end

		mesh:Triangle(p, q, r)
		mesh:Triangle(p, r, s)
	end

	for i = 1, columns do
		for k = 1, rows do
			quad(ids[i - 1][k - 1], ids[i - 1][k], ids[i][k], ids[i][k - 1])
		end
	end

	-- its edge, around once
	local ring = {}

	for k = 0, rows - 1 do
		ring[#ring + 1] = {0, k, -1, k == 0 and 1 or 0}
	end

	for i = 0, columns - 1 do
		ring[#ring + 1] = {i, rows, i == 0 and -1 or 0, -1}
	end

	for k = rows, 1, -1 do
		ring[#ring + 1] = {columns, k, 1, k == rows and -1 or 0}
	end

	for i = columns, 1, -1 do
		ring[#ring + 1] = {i, 0, i == columns and 1 or 0, 1}
	end

	local before = {}

	for i, at in ipairs(ring) do
		before[i] = ids[at[1]][at[2]]
	end

	for _, around in ipairs{0.5, 1} do
		local now = {}

		for i, at in ipairs(ring) do
			now[i] = add(at[1], at[2], at[3], at[4], around)
		end

		for i = 1, #ring do
			local other = i % #ring + 1
			quad(before[i], now[i], now[other], before[other])
		end

		before = now
	end
end

local surfaces = setmetatable({}, {__mode = "k"})

local function get_surface(cloth)
	surfaces[cloth] = surfaces[cloth] or sewing.GetSurface(cloth)
	return surfaces[cloth]
end

local function resolve_sewn(data)
	data = steps.Resolve("sewn", data, SEWN)
	data.fabric = steps.Resolve("fabric", data.fabric, FABRIC)
	return data
end

-- only what the cloth falls by, so that a pocket can be moved without that
local function get_cut(data)
	return {
		cell = data.cell,
		thickness = data.thickness,
		fabric = data.fabric,
		panels = data.panels,
		seams = data.seams,
		pads = data.pads[1] and data.pads or nil,
		tuck = data.tuck.panels and
			{
				panels = data.tuck.panels,
				line = data.tuck.line,
				y = data.tuck.y,
				squeeze = data.tuck.squeeze,
				around = data.tuck.around,
			} or
			nil,
	}
end

-- how far ribs are apart along them
local RIB_ROW = 0.007

-- the ribs of a cuff as they are, not only in the texture. Each vertex is remembered in placed as {panel, x, y}
local function add_ribs(mesh, surface, cloth, rib, side, tuck, tile, detail, made_of, placed)
	local panel = surface.GetPanel(rib.panel, side)
	local low, high = {math.huge, math.huge}, {-math.huge, -math.huge}

	for i = 0, cloth.count - 1 do
		if cloth.panel[i] == panel then
			low[1], high[1] = min(low[1], cloth.X[i]), max(high[1], cloth.X[i])
			low[2], high[2] = min(low[2], cloth.Y[i]), max(high[2], cloth.Y[i])
		end
	end

	local wide, tall = high[1] - low[1], high[2] - low[2]
	local count = floor(wide / rib.width + 0.5)
	local each = max(floor(6 * detail + 0.5), 2)
	local columns = count * each
	local bottom, top = low[2] + tall * (rib.from or 0), low[2] + tall * (rib.to or 1)
	local lift = rib.lift or 0
	local round = min(lift + rib.depth, (top - bottom) * 0.4)
	local rows, middle = {}, max(math.ceil((top - bottom - round * 2) / RIB_ROW * detail), 1)

	-- both ends are round
	for _, t in ipairs{0, 0.1, 0.4} do
		rows[#rows + 1] = {bottom + round * t, sqrt(1 - (1 - t) ^ 2)}
	end

	for k = 0, middle do
		rows[#rows + 1] = {bottom + round + (top - bottom - round * 2) * k / middle, 1}
	end

	for _, t in ipairs{0.4, 0.1, 0} do
		rows[#rows + 1] = {top - round * t, sqrt(1 - (1 - t) ^ 2)}
	end

	local grid, normals, ids, hidden = {}, {}, {}, {}

	for i = 0, columns do
		grid[i], ids[i], hidden[i] = {}, {}, {}
		local start = low[1] + wide * i / columns
		local across = (i % each) / each * 2 - 1
		local height = sqrt(1 - across * across * 0.94)

		for k, row in ipairs(rows) do
			local x = start
			local deep = sewing.GetTucked(tuck, rib.panel, x, row[1])
			hidden[i][k] = deep and deep > TUCK_SEEN

			-- up to the line that it is tucked in along
			if hidden[i][k] then
				local from, to = abs(x), max(abs(low[1]), abs(high[1]))

				for _ = 1, 16 do
					local middle = (from + to) / 2

					if (sewing.GetTucked(tuck, rib.panel, middle, row[1]) or -1) > 0 then
						from = middle
					else
						to = middle
					end
				end

				x = x < 0 and -to or to
			end

			local p, vertex = surface.At(rib.panel, side, x, row[1], 0.0003 + (lift + rib.depth * height) * row[2])
			p.x, p.y, p.vertex, p.valley = x, row[1], vertex or 0, (1 - height) / 0.755
			grid[i][k] = p
		end
	end

	-- the ends meet, but for a panel that is sewn to another one at its sides
	local first, last = grid[0][4], grid[columns][4]
	local closed = (
			first[1] - last[1]
		) ^ 2 + (
			first[2] - last[2]
		) ^ 2 + (
			first[3] - last[3]
		) ^ 2 < 0.004 ^ 2
	local out = 1

	for i = 0, columns do
		for k = 1, #rows do
			local p = grid[i][k]
			local a = grid[i > 0 and i - 1 or closed and columns - 1 or i][k]
			local b = grid[i < columns and i + 1 or closed and 1 or i][k]
			local c, d = grid[i][max(k - 1, 1)], grid[i][min(k + 1, #rows)]
			local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
			local vx, vy, vz = d[1] - c[1], d[2] - c[2], d[3] - c[3]
			local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
			local length = max(sqrt(nx * nx + ny * ny + nz * nz), 1e-12)

			if nx * p[4] + ny * p[5] + nz * p[6] < 0 then
				length = -length

				if k == 5 and i == 2 then out = -1 end
			end

			local id = mesh:Vertex(
				p[1],
				p[2],
				p[3],
				nx / length,
				ny / length,
				nz / length,
				p.x / tile + panel * 2,
				p.y / tile + panel * 3
			)
			-- dark between them
			mesh:SetVertexTextureBlend(id, 0.8 + 0.2 * p.valley * (rib.shade or 0.8))
			made_of[id], placed[id] = p.vertex, {panel, p.x, p.y}
			ids[i][k] = id
		end
	end

	for i = 1, columns do
		for k = 2, #rows do
			if
				not (
					hidden[i][k] and
					hidden[i - 1][k] and
					hidden[i][k - 1] and
					hidden[i - 1][k - 1]
				)
			then
				local a, b, c, d = ids[i - 1][k - 1], ids[i][k - 1], ids[i][k], ids[i - 1][k]

				if out < 0 then b, d = d, b end

				mesh:Triangle(a, b, c)
				mesh:Triangle(a, c, d)
			end
		end
	end
end

local function make_sewn(piece, common)
	local shell, body = common.shell, common.body
	local data = resolve_sewn(piece.sewn)
	local cloth = shell.GetCloth(data, common.detail)
	local lines = {}

	for _, line in ipairs(data.lines) do
		if line.seam then
			lines[line.panel] = lines[line.panel] or {}
			table.insert(lines[line.panel], {line = sewing.GetLine(data, line), side = line.side})
		end
	end

	local mesh = MeshBuilder.New()
	local from_open = cloth.from_open

	for i = 0, cloth.count - 1 do
		local p, panel = cloth.point[i] * 3, cloth.panel[i]
		mesh:Vertex(
			cloth.P[p],
			cloth.P[p + 1],
			cloth.P[p + 2],
			0,
			0,
			0,
			cloth.X[i] / common.tile + panel * 2,
			cloth.Y[i] / common.tile + panel * 3
		)
		local off = cloth.from_seam[i]

		if not cloth.panels[panel].band then
			off = cloth.panels[panel].turn and off or min(off, abs(from_open[i] - sewing.Hem))
		end

		for _, line in ipairs(lines[cloth.panels[panel].name] or {}) do
			if not line.side or line.side == cloth.panels[panel].side then
				off = min(off, sewing.GetDistance(line.line, cloth.X[i], cloth.Y[i]))
			end
		end

		mesh:SetVertexTextureBlend(i, max(1 - off / body_mesh.SeamReach, 0))
	end

	local function get_deep(i)
		return sewing.GetTucked(data.tuck, cloth.panels[cloth.panel[i]].name, cloth.X[i], cloth.Y[i]) or
			-1
	end

	-- the vertices along the cut: which one of the cloth each is next to, and where it is
	local cuts, placed, by_edge = {}, {}, {}

	local function cut_edge(a, b, share)
		if a > b then a, b, share = b, a, 1 - share end

		local key = a * cloth.count + b

		if not by_edge[key] then
			local p, q = cloth.point[a] * 3, cloth.point[b] * 3
			local x, y = cloth.X[a] + (cloth.X[b] - cloth.X[a]) * share,
			cloth.Y[a] + (cloth.Y[b] - cloth.Y[a]) * share
			local panel = cloth.panel[a]
			local id = mesh:Vertex(
				cloth.P[p] + (cloth.P[q] - cloth.P[p]) * share,
				cloth.P[p + 1] + (cloth.P[q + 1] - cloth.P[p + 1]) * share,
				cloth.P[p + 2] + (cloth.P[q + 2] - cloth.P[p + 2]) * share,
				0,
				0,
				0,
				x / common.tile + panel * 2,
				y / common.tile + panel * 3
			)
			mesh:SetVertexTextureBlend(id, 0)
			by_edge[key], cuts[id], placed[id] = id, share < 0.5 and a or b, {panel, x, y}
		end

		return by_edge[key]
	end

	for t = 0, cloth.triangle_count - 1 do
		local a, b, c = cloth.triangles[t * 3], cloth.triangles[t * 3 + 1], cloth.triangles[t * 3 + 2]
		local deep_a, deep_b, deep_c = get_deep(a), get_deep(b), get_deep(c)

		-- what is tucked in would only come through what it is tucked into, so it is cut there
		if cloth.panels[cloth.panel[a]].basted then

		-- it only held the others together while they fell
		elseif max(deep_a, deep_b, deep_c) < TUCK_SEEN then
			mesh:Triangle(a, b, c)
		elseif min(deep_a, deep_b, deep_c) < -TUCK_SEEN then
			local corners, deep, left = {a, b, c}, {deep_a, deep_b, deep_c}, {}

			for k = 1, 3 do
				local other = k % 3 + 1

				if deep[k] <= 0 then left[#left + 1] = corners[k] end

				if deep[k] * deep[other] < 0 then
					left[#left + 1] = cut_edge(corners[k], corners[other], deep[k] / (deep[k] - deep[other]))
				end
			end

			for k = 3, #left do
				mesh:Triangle(left[1], left[k - 1], left[k])
			end
		end
	end

	mesh:BuildNormals()
	mesh:WeldNormals()
	local made_of = turn_up(mesh, cloth, common.tile)

	for id, from in pairs(cuts) do
		made_of[id] = from
	end

	for _, rib in ipairs(data.ribs) do
		local surface = get_surface(cloth)
		local both = surface.GetPanel(rib.panel, 1) ~= surface.GetPanel(rib.panel, -1)

		for _, side in ipairs(both and {1, -1} or {1}) do
			add_ribs(
				mesh,
				surface,
				cloth,
				rib,
				side,
				data.tuck,
				common.tile,
				common.detail,
				made_of,
				placed
			)
		end
	end

	for _, patch in ipairs(data.patches) do
		patch = setmetatable(table.shallow_copy(patch), {__index = SEWN_PATCH})
		local surface = get_surface(cloth)

		if patch.degrees then
			for _, degrees in ipairs(patch.degrees) do
				patch.at = {surface.GetAlong(patch.panel, degrees), patch.y}
				local p = surface.At(patch.panel, 1, patch.at[1], patch.at[2], 0)

				-- one under something else would only come through that when it is bent
				if not common.keep or common.keep(p[1], p[2], p[3]) then
					add_patch(mesh, surface, patch, 1, common.tile, common.detail, made_of)
				end
			end
		else
			for _, side in ipairs(patch.side and {patch.side} or {1, -1}) do
				add_patch(mesh, surface, patch, side, common.tile, common.detail, made_of)
			end
		end
	end

	local out = body_mesh.Sheet(
		mesh,
		{
			material = common.material,
			smoothing = piece.smoothing,
			follow = common.follow,
			thickness = data.thickness,
			is_seen = function(_, _, _, i)
				-- a turned edge has no other side
				if cuts[i] then return SEWN_SEEN end

				if made_of[i] or cloth.panels[cloth.panel[i]].turn then return -1 end

				return SEWN_SEEN - from_open[i]
			end,
			-- what lies on it would hold it, and it would come out through that
			moving = data.moving ~= false and
				not (
					common.outer and
					common.outer[1]
				)
				and
				get_moving(cloth, common.index, data, made_of, placed, mesh:GetVertexCount()) or
				nil,
		}
	)

	if common.keep then cover(out.mesh, common.outer, common.keep) end

	return out
end

function make.shell(piece, common)
	if piece.sewn.panels then return make_sewn(piece, common) end

	local shell = common.shell
	local chart, uv = get_weave(common.weave, shell, common.body, common.tile)
	local cell, bounds = piece.cell / common.detail, common.bounds
	local layers, is_seen

	if shell.Halves then
		local box, rim = common.bounds[1], shell.Cut
		local hem, slit = shell.Halves.Bottom + SEEN_HEM, shell.Halves.Slit
		layers = {}

		for i, layer in ipairs(shell.Layers) do
			local low, high = {unpack(box[1])}, {unpack(box[2])}

			if layer.turn == 1 then low[3] = -0.06 else high[3] = 0.06 end

			layers[i] = {
				field = tuck(layer.field, common.outer, common.body),
				rim = layer.rim,
				uncut = layer.uncut,
				bounds = {{low, high}},
			}
		end

		-- only near the edges, by how far it is to where it is not seen anymore. At the seam at the back it is only that
		-- down to where the slit begins
		is_seen = function(x, y, z)
			local reach = SEEN_EDGE

			if x < -0.05 and abs(z) < 0.1 then
				reach = y < slit and SEEN_SLIT or SEEN_SEAM
			end

			return max(hem - y, rim(x, y, z) + reach)
		end
	end

	if piece.wall > 0 then
		-- open, and one sees that far down, also from behind below the instep, where a foot does not fill it
		layers = {{field = common.field, rim = shell.Cut, uncut = shell.Whole, bounds = bounds}}
		is_seen = function(x, y, z)
			return shell.Cut(x, y, z) + 0.075
		end
	end

	if shell.IsSlit then
		bounds = {}

		for i, box in ipairs(common.bounds) do
			local low, high = box[1], box[2]
			bounds[i] = {{low[1], low[2], -math.ceil(-low[3] / cell) * cell}, high}
		end
	end

	return body_mesh.Piece{
		material = common.material,
		cell = cell,
		smoothing = piece.smoothing,
		tile = common.tile,
		field = common.field,
		keep = common.keep,
		skip = common.skip,
		seam = shell.Seam,
		wrinkles = shell.Wrinkles,
		rim = shell.Cut,
		uncut = shell.Whole,
		chart = chart,
		uv = uv,
		follow = common.follow,
		bounds = bounds,
		layers = layers,
		is_seen = is_seen,
		thickness = shell.Halves and shell.Halves.Thickness or piece.wall,
	}
end

-- how far over what is worn under the jacket the lapels lie at least, and how softly they go over from one to the other
local CLEAR, CLEAR_BLEND = 0.002, 0.01

-- what a collar lies on
local function get_ground(common)
	local shell = common.shell

	if not shell.sewn then return shell.Solid end

	return draping.GetField(shell.Solid, shell.GetCloth(shell.sewn, common.detail))
end

function make.lapels(piece, common)
	local solid, under = get_ground(common), common.shell.Under
	local mesh = lapels{
		-- near its edge the jacket may be further in than that, and they would be under it as well
		field = function(x, y, z)
			return union(solid(x, y, z), under(x, y, abs(z)) - CLEAR, CLEAR_BLEND)
		end,
		tile = common.tile,
		detail = common.detail,
		lift = piece.lift,
		thickness = piece.thickness,
		roll = piece.roll,
		notch = piece.notch,
		collar_fold = piece.collar_fold,
		collar_edge = piece.collar_edge,
		lapel_fold = piece.lapel_fold,
		lapel_edge = piece.lapel_edge,
		lift_left = common.shell.Halves and common.shell.Halves.Lift,
	}
	return {
		give = wrinkles.Flatten(mesh),
		material = common.material,
		smoothing = piece.smoothing,
		follow = common.follow,
		mesh = mesh,
	}
end

-- a layer of cloth on the front of the shell: from a little inside of it to its thickness, within a flat shape
local function get_sewn(info, on, lines, lift, mirror)
	return setmetatable(
		{
			material = info.material,
			on = on,
			lines = lines,
			length = info.length,
			gap = info.gap,
			thickness = info.thickness,
			lift = lift,
			mirror = mirror,
		},
		{__index = PIECES.stitches}
	)
end

-- the stitches of a patch as a piece of their own (strips.stitches), nil if it has none
local function get_patch_stitches(patch)
	local info = steps.Resolve("stitches", patch.stitches, SEWN_STITCHES)

	if info.rows < 1 then return end

	local height, half = patch.size[1] / 2, patch.size[2] / 2
	local y, side, point = patch.at[1], patch.at[2], patch.point
	local lines = {}

	for row = 1, info.rows do
		local inset = info.inset + (row - 1) * info.apart
		local wide = half - inset
		-- as far from the lower edge, which leans if it is pointed
		local middle = -height - point + inset * sqrt(1 + (point / half) ^ 2)
		local low = middle + point * wide / half

		if wide > 0 and middle < height and low < height then
			local line = {}

			for i, at in ipairs{{height, -wide}, {low, -wide}, {middle, 0}, {low, wide}, {height, wide}} do
				local z = side + at[2]
				line[i] = {y + at[1] + (abs(z) - abs(side)) * patch.tilt, z}
			end

			lines[#lines + 1] = line
		end
	end

	return get_sewn(
		info,
		patch.behind == true and "back" or "front",
		lines,
		patch.thickness,
		patch.mirror == true
	)
end

-- the same for the yoke and the pockets of a shell that has them, see get_leg_seams: those behind and those in front
local function get_seam_stitches(shell)
	local info = steps.Resolve("stitches", shell.stitches, SEWN_STITCHES)
	local seams = shell.seams

	if info.rows < 1 or not seams.yoke then return end

	local yoke, pockets = {}, {}

	for row = 1, info.rows do
		local away = info.inset + (row - 1) * info.apart
		local pocket = {}
		yoke[row] = {}

		-- close enough to each other to lie on the cloth
		for i = 0, 4 do
			local side = 0.004 + 0.131 * i / 4
			yoke[row][i + 1] = {garments.GetYoke(seams.yoke, side) - away, side}
		end

		for i = 0, 8 do
			pocket[i + 1] = {garments.GetPocket(seams.pocket, i / 8, away)}
		end

		pockets[row] = pocket
	end

	return get_sewn(info, "back", yoke, 0, true),
	get_sewn(info, "front", pockets, 0, true)
end

-- the threads of cloth that is sewn out of panels, along its lines and around its patches
local function get_panel_stitches(shell)
	local data, lines = resolve_sewn(shell.sewn), {}
	local info

	local function add(line, own, side)
		info = steps.Resolve(
			"stitches",
			{rows = own.rows, inset = own.inset, apart = own.apart},
			SEWN_STITCHES
		)

		for row = 1, info.rows do
			lines[#lines + 1] = {
				own.panel,
				strips.GetBeside(line, info.inset + (row - 1) * info.apart),
				side = side,
			}
		end
	end

	for _, line in ipairs(data.lines) do
		add(sewing.GetLine(data, line), line, line.side)
	end

	for _, patch in ipairs(data.patches) do
		if (patch.rows or 0) > 0 then
			patch = setmetatable(table.shallow_copy(patch), {__index = SEWN_PATCH})
			local half, top = patch.size[1] / 2, patch.size[2] / 2

			for row = 1, patch.rows do
				local inset = (patch.inset or SEWN_STITCHES.inset) + (row - 1) * (patch.apart or SEWN_STITCHES.apart)
				local wide = half - inset
				local middle = -top - patch.point + inset * sqrt(1 + (patch.point / half) ^ 2)
				local low = middle + patch.point * wide / half
				local line, before = {}

				for _, at in ipairs{{-wide, top}, {-wide, low}, {0, middle}, {wide, low}, {wide, top}} do
					if before then
						local count = math.ceil(sqrt((at[1] - before[1]) ^ 2 + (at[2] - before[2]) ^ 2) / 0.005)

						for k = 1, count do
							line[#line + 1] = {
								get_patch_place(
									patch,
									before[1] + (at[1] - before[1]) * k / count,
									before[2] + (at[2] - before[2]) * k / count
								),
							}
						end
					end

					before = at
				end

				lines[#lines + 1] = {patch.panel, line, lift = patch.lift}
			end
		end
	end

	if not lines[1] then return end

	local out = get_sewn(info or SEWN_STITCHES, "panels", lines, 0, true)
	out.sewn, out.material = data, data.thread
	return out
end

-- the metal buttons of sewn cloth
local function get_studs(shell)
	local data = resolve_sewn(shell.sewn)

	if not data.studs[1] then return end

	return {
		kind = "studs",
		studs = data.studs,
		sewn = data,
		material = data.stud_material,
		smoothing = 1,
	}
end

-- the edge that a foot goes into a shoe by
local function get_mouth(shell)
	for _, step in ipairs(shell.steps) do
		if step.kind == "opening" then
			return {kind = "mouth", stations = step.stations, smoothing = 4}
		end
	end
end

-- the edges of the leather of a shoe that is really that thick, and what they are sewn on with
local function get_leather(shell)
	local is_cut, is_sewn = false, false

	for _, step in ipairs(shell.foot) do
		if step.kind == "panel" and (step.thickness or 0) > 0 then
			is_cut, is_sewn = true, is_sewn or (step.thread or 0) > 0
		end
	end

	return is_cut and {kind = "leather", smoothing = 0} or nil,
	is_sewn and
		{kind = "leather_threads", smoothing = 0, material = "lace_black"} or
		nil
end

-- the holes along the panels of a shoe
local function get_holes(shell)
	local lines = {}

	for _, step in ipairs(shell.foot) do
		if step.kind == "panel" and ((step.holes or 0) > 0 or (step.slot or 0) > 0) then
			lines[#lines + 1] = {
				step.line,
				step.holes or
				0,
				step.ahead == true and
				1 or
				-1,
				step.width or
				0,
				step.slot or
				0,
			}
		end
	end

	if lines[1] then
		return {kind = "holes", lines = lines, material = "lace_black", smoothing = 4}
	end
end

function make.shirt_collar(piece, common)
	local mesh = shirt_collar{
		field = get_ground(common),
		tile = common.tile,
		detail = common.detail,
		fold = piece.fold,
		edge = piece.edge,
		thickness = piece.thickness,
		lift = piece.lift,
	}
	return {
		give = wrinkles.Flatten(mesh),
		material = common.material,
		smoothing = piece.smoothing,
		follow = common.follow,
		mesh = mesh,
	}
end

function make.patch(piece, common)
	local solid, thickness, tilt = common.shell.Solid, piece.thickness, piece.tilt
	local point, facing = piece.point, piece.behind == true and -1 or 1
	local cy, height, half = piece.at[1], piece.size[1] / 2, piece.size[2] / 2
	local chart, uv = get_weave(common.weave, common.shell, common.body, common.tile)
	local right = piece.at[2]
	local left = piece.mirror == true and -right or nil
	local bounds = {}

	for i, cz in ipairs{right, left} do
		local up = height + abs(tilt) * half + 0.015
		bounds[i] = {
			{facing == 1 and
			0 or
			-0.22, cy - up - point, cz - half - 0.015},
			{facing == 1 and
			0.18 or
			0, cy + up, cz + half + 0.015},
		}
	end

	return body_mesh.Piece{
		material = common.material,
		cell = piece.cell / common.detail,
		smoothing = piece.smoothing,
		tile = common.tile,
		field = function(x, y, z)
			if x * facing < 0 then return 1 end

			local off = abs(z - right)

			if left then off = min(off, abs(z - left)) end

			local up = y - cy - (abs(z) - abs(right)) * tilt
			local flat = max(off - half, up - height, -up - height - point * (1 - min(off / half, 1)))
			local d = solid(x, y, z)
			return max(corner(d - thickness, flat, 0.004), -d - 0.004)
		end,
		chart = chart,
		uv = uv,
		follow = common.follow,
		bounds = bounds,
	}
end

-- leaves out what is hidden by the shells over it, and pushes the rest in where they cover it
function cover(mesh, outer, keep)
	local vertices, indices, count = mesh.vertices, mesh.indices, mesh:GetVertexCount()
	local kept = {}

	for i = 0, count - 1 do
		local p = vertices[i].position
		local x, y, z = p[0], p[1], p[2]
		kept[i] = keep(x, y, z)

		for _, shell in ipairs(outer) do
			local thickness = shell.Halves and shell.Halves.Thickness or 0

			if kept[i] and shell.Cut(x, y, z) < -shell.piece.hold then
				local over = shell.Solid(x, y, z) + DEPTH + thickness

				-- to the middle of the body, as it lies on that
				if over > 0 and over < REACH then
					local middle = shell.Middle(y)
					local length = max(sqrt((x - middle) ^ 2 + z * z), 1e-3)
					x, z = x - (x - middle) / length * over, z - z / length * over
				end
			end
		end

		p[0], p[2] = x, z
	end

	local index_count = 0

	for first = 0, mesh:GetIndexCount() - 1, 3 do
		local a, b, c = indices[first], indices[first + 1], indices[first + 2]

		if kept[a] or kept[b] or kept[c] then
			indices[index_count], indices[index_count + 1], indices[index_count + 2] = a, b, c
			index_count = index_count + 3
		end
	end

	mesh.index_count = index_count
end

for kind, build in pairs(strips) do
	make[kind] = function(piece, common)
		local _, weave = get_weave(common.weave, common.shell, common.body, common.tile)
		local mesh = build(piece, common.shell, common.tile, common.detail, weave)

		if common.keep then cover(mesh, common.outer, common.keep) end

		return {
			give = wrinkles.Flatten(mesh),
			material = common.material,
			smoothing = piece.smoothing,
			follow = common.follow,
			mesh = mesh,
		}
	end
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

		x = x + piece.lift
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

-- what does not lie on one cloth but on all that is worn under it, which Plan gives it as shell
local ON_ALL = {scarf = true, tie = true}
-- how many particles that is of each kind of piece that is simulated, or has a part that is
local COUNTS = {scarf = scarf.Count, tie = tie.CountBlade, skirt = skirt.Count}
-- how many there can be in an outfit, some less than solver.MAX_PARTICLES
local MOST_PARTICLES = 1950

for kind, build in pairs{
	scarf = scarf.scarf,
	tails = scarf.tails,
	tie = tie.tie,
	blade = tie.blade,
	skirt = skirt.skirt,
} do
	make[kind] = function(piece, common)
		local mesh, cloth = build(piece, common.shell, common.tile, common.detail)
		return {
			give = wrinkles.Flatten(mesh),
			material = common.material,
			smoothing = piece.smoothing,
			follow = common.follow,
			mesh = mesh,
			-- what hangs does not lie on it
			on_top = true,
			cloth = cloth,
		}
	end
end

local EVERYWHERE = {{{-10, -10, -10}, {10, 10, 10}}}

-- the surface of what is worn so far, with the parts of a shell that pieces on it need
local function get_worn(worn, below, body)
	local trunk, arm, leg, neck = worn.trunk, worn.arm, worn.leg, worn.neck
	local keys = {}
	local sewn, on_cloth

	for i, shell in ipairs(below) do
		keys[i] = shell.key

		if shell.sewn then
			keys[i] = keys[i] .. table.serialize_sorted(get_cut(shell.sewn))

			for _, panel in ipairs(shell.sewn.panels) do
				-- the outermost one
				if panel.on == "front" then sewn = shell end
			end
		end
	end

	local function on_solid(x, y, z)
		local side = abs(z)
		return min(trunk(x, y, side), arm(x, y, side), leg(x, y, side), neck(x, y, side))
	end

	local function solid(x, y, z)
		-- it lies on the cloth, which goes on across an open neck where it is basted
		if sewn then
			on_cloth = on_cloth or draping.GetField(on_solid, sewn.GetCloth(sewn.sewn, 1))
			return on_cloth(x, y, z)
		end

		return on_solid(x, y, z)
	end

	return {
		Solid = solid,
		Surface = function(y, z, behind)
			local facing = behind and -1 or 1
			local x = 0.26 * facing

			for _ = 1, 40 do
				x = x - solid(x, y, z) * 0.7 * facing
			end

			return x
		end,
		Body = body,
		key = table.concat(keys, "\n"),
		own = "",
		bounds = EVERYWHERE,
	}
end

-- head is a name of heads.List, or that of the body itself
local SKIN = {material = false, head = "own"}
garments.Skin = SKIN

-- is what is under a shell near enough to it to be pushed or hidden by it, somewhere in some boxes
local function is_near(shell, boxes)
	for _, a in ipairs(shell.bounds) do
		for _, b in ipairs(boxes) do
			local apart = false

			for axis = 1, 3 do
				local high = a[2][axis]

				if axis == 2 and shell.piece.grip > 0 then high = high + 0.1 end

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

-- without wrinkles, which do not change where the cloth is
local function get_solid_steps(list)
	local out = {}

	for _, step in ipairs(list) do
		if steps.Kinds[step.kind].stage ~= "wrinkle" then out[#out + 1] = step end
	end

	return out
end

-- what the solid of a shell is made of, with what it lies on
local function get_shell_key(piece, below)
	local own = table.serialize_sorted{
		get_solid_steps(piece.trunk),
		get_solid_steps(piece.arm),
		get_solid_steps(piece.leg),
		get_solid_steps(piece.foot),
		get_solid_steps(piece.steps),
		piece.outline,
		piece.armhole,
		piece.crotch,
		piece.armpit,
		piece.hold,
		piece.grip,
		piece.wall,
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

-- outfit = {body, skin, layers}, where body is the name of one (bodies.lua) and the layers are the tables of garments. Returns the
-- pieces it is made of from the inside out, the bones it needs on top of those of the body, and the body itself.
-- A piece has
-- id: which one it is, the same when its numbers change
-- own: its own numbers and those of the shell it is on, as a string
-- key: all that its shape depends on. Two pieces with one key are the same
-- material, and build(detail), which makes what body_mesh.Finish takes. The skin has none of the two, see dressing.lua
-- surface(y, z, behind): how far forward the cloth it is or lies on is there, in front or behind
-- where(x, y, z), if it is a shell: in which of its lists what is there is made
-- The last thing returned is for GetVisible
function garments.Plan(outfit)
	local body = bodies.Get(outfit.body)
	local worn = {trunk = body.Trunk, neck = body.Neck, arm = body.Arm, leg = body.Leg}
	local layers, below, extra = {}, {}
	local particles, simulated = 0, {}

	for i, data in ipairs(outfit.layers) do
		local garment = steps.Resolve("garment", data, GARMENT)

		if garment.stiff == true then
			garment.pieces = shoes.Fit(garment.pieces, body)
		end

		local layer = {garment = garment, pieces = {}, shells = {}}
		local shell
		layers[i] = layer

		if garment.follow.hang == true then extra = body_skeleton.SkirtBones end

		for n, piece in ipairs(garment.pieces) do
			local kind = PIECES[piece.kind] or error("unknown piece " .. tostring(piece.kind), 0)
			local resolved = steps.Resolve(piece.kind, piece, kind)
			-- what sews it on is one more piece or two. The cloth does not change with them
			local sewn = {}

			if piece.kind == "patch" then
				sewn[1] = get_patch_stitches(resolved)
			elseif piece.kind == "shell" then
				if resolved.sewn.panels then
					sewn[1] = get_panel_stitches(resolved)
					sewn[#sewn + 1] = get_studs(resolved)
				else
					sewn[1], sewn[2] = get_seam_stitches(resolved)
				end

				local foot = get_active(resolved.foot)

				for _, step in ipairs(foot) do
					if step.kind == "last" then
						sewn[#sewn + 1] = get_holes{foot = foot}
						sewn[#sewn + 1] = get_mouth{steps = get_active(resolved.steps)}
						local leather, threads = get_leather{foot = foot}
						sewn[#sewn + 1] = leather
						sewn[#sewn + 1] = threads

						break
					end
				end
			end

			if PIECES[piece.kind].stitches then resolved.stitches = nil end

			local on = shell

			if ON_ALL[piece.kind] then on = get_worn(worn, below, body) end

			if piece.kind == "tie" or piece.kind == "scarf" and resolved.tails[1] then
				sewn[1] = table.shallow_copy(resolved)
				sewn[1].kind = piece.kind == "tie" and "blade" or "tails"
			end

			if piece.kind == "shell" then
				for _, name in ipairs(LISTS) do
					resolved[name] = get_active(resolved[name])
				end

				shell = compile_shell(resolved, worn, body)
				shell.key = get_shell_key(resolved, below)
				shell.own = table.serialize_sorted(resolved)
				local own, sewn_below = shell, {}

				if resolved.sewn.panels then own.sewn = resolve_sewn(resolved.sewn) end

				for _, other in ipairs(below) do
					if other.sewn then
						sewn_below[#sewn_below + 1] = other
						-- it falls differently when that changes
						own.key = own.key .. "\n" .. table.serialize_sorted(get_cut(other.sewn)) .. other.key
					end
				end

				function own.GetCloth(data, detail)
					local worn = table.shallow_copy(own.Worn)

					function worn.get_cloths()
						local cloths = {}

						for i, other in ipairs(sewn_below) do
							cloths[i] = other.GetCloth(other.sewn, detail)
						end

						return cloths
					end

					return draping.Get(get_cut(data), worn, body, own.key, detail)
				end

				function own.GetSurface(data, detail)
					return get_surface(own.GetCloth(data, detail))
				end

				shell.bounds = get_bounds(resolved)
				layer.shells[#layer.shells + 1] = shell
				on = shell
			end

			if on == nil then error("a garment starts with a shell", 0) end

			if on then
				layer.pieces[#layer.pieces + 1] = {index = n, kind = piece.kind, data = resolved, shell = on}

				if COUNTS[piece.kind] then
					particles = particles + COUNTS[piece.kind](resolved, on)
					simulated[#simulated + 1] = sewn[1] or resolved
				end

				for i, stitches in ipairs(sewn) do
					layer.pieces[#layer.pieces + 1] = {
						index = n .. "/stitches" .. i,
						kind = stitches.kind or "stitches",
						data = stitches,
						shell = on,
					}
				end
			end
		end

		for _, made in ipairs(layer.shells) do
			made.Cover()
			below[#below + 1] = made
		end
	end

	-- coarser if it is too many together
	for _, data in ipairs(particles > MOST_PARTICLES and simulated or {}) do
		data.cell = data.cell * sqrt(particles / MOST_PARTICLES)
	end

	local pieces = {}

	if outfit.skin then
		local resolved = steps.Resolve("skin", outfit.skin, SKIN)
		-- an error for one that there is not
		heads.Get(resolved.head)
		local own = table.serialize_sorted(resolved)
		local _, keys = get_outer(layers, 1, EVERYWHERE)

		for i, part in ipairs{"skin", "head", "eyes"} do
			pieces[i] = {
				id = "skin/" .. part,
				own = own,
				key = table.concat({part, body.Name, own, keys}, "\n"),
				skin = part,
				-- the same for all of them
				skin_key = own .. "\n" .. keys,
			}
		end
	end

	for i, layer in ipairs(layers) do
		local garment = layer.garment
		local follow = get_follow(garment.follow)
		local lies = table.serialize_sorted{garment.tile, garment.weave, garment.follow}

		for _, piece in ipairs(layer.pieces) do
			local shell, data = piece.shell, piece.data
			local material = type(data.material) == "string" and data.material or garment.material
			local own = table.serialize_sorted(data)
			local field, keep, skip, outer
			local keys = ""

			if garment.stiff == true then
				-- shoes do not give way to the trousers over them, and what is cut out of them there would be seen when those move
				outer, field = {}, shell.Field
			elseif piece.kind == "shell" then
				outer, keys = get_outer(layers, i + 1, shell.bounds)
				field = tuck(shell.Field, outer, body)
				keep, skip = get_visible(outer)
			elseif strips[piece.kind] then
				outer, keys = get_outer(layers, i + 1, shell.bounds)
				keep = get_visible(outer)
			end

			pieces[#pieces + 1] = {
				id = i .. "/" .. piece.index,
				layer = i,
				-- which one of the garment it is, or is sewn on with
				piece = tonumber(tostring(piece.index):match("^%d+")),
				own = table.concat({own, shell.own, lies}, "\n"),
				key = table.concat({own, lies, shell.key, tostring(extra ~= nil), keys, body.Name}, "\n"),
				material = material,
				where = piece.kind == "shell" and shell.Where or nil,
				surface = shell.Surface,
				stiff = garment.stiff == true,
				build = function(detail)
					local made = make[piece.kind](
						data,
						{
							shell = shell,
							body = body,
							material = material,
							tile = garment.tile,
							weave = garment.weave,
							follow = shell.Halves and get_half_follow(follow, shell.Halves) or follow,
							detail = detail,
							index = i,
							field = field,
							outer = outer,
							keep = keep,
							skip = skip,
							bounds = shell.bounds,
						}
					)
					made.hold = shell.Hold
					local info = steps.Resolve("follow", garment.follow, FOLLOW)
					local low, high = unpack(info.neck)

					-- span: how much it is stretched over the hollows of the trunk instead of going into them, as something
					-- thick is, from 0 to 1. fitting.lua does it
					if low or info.span > 0 then
						made.hold = function(x, y, z)
							local still, tuck = 0, 0

							if shell.Hold then still, tuck = shell.Hold(x, y, z) end

							return still, tuck, low and get_neck_share(low, high, x, y) or -1, info.span
						end
					end

					return made
				end,
			}
		end
	end

	return pieces, extra, body, layers
end

-- the skin comes through the edge of what is tight a bit
local EDGE, SKIN_SLACK = 0.006, 0.006
-- cloth with less room than the first between it and the skin is tight, and loose from the second on
local TIGHT, LOOSE = 0.009, 0.016
-- one can look into a loose sleeve or leg: this many times as far as there is room, up to the second further than into a tight one
local LOOK, MOST_LOOK = 9, 0.14

local function is_everywhere()
	return true
end

local function get_nothing()
	return 0
end

-- how far the end of a sewn leg is from the ankle, by how wide it is cut, and up to which height. Its solid says nothing about that
local ANKLE = 0.037

local function get_leg_room(shell)
	local around, low = 0, math.huge

	for _, panel in ipairs(shell.sewn and shell.sewn.panels or {}) do
		if panel.on == "leg_front" or panel.on == "leg_back" then
			for _, edge in ipairs(panel.edges) do
				if edge.name == "hem" then
					local a, b = edge.points[1], edge.points[#edge.points]
					around, low = around + abs(b[1] - a[1]), min(low, a[2])
				end
			end
		end
	end

	return max(around / (2 * math.pi) - ANKLE, 0), low + 0.25
end

-- the solid of a shell for what is below it, with that
local function get_roomy(shell)
	local solid = shell.Solid
	local room, high = get_leg_room(shell)

	if room == 0 then return solid end

	return function(x, y, z)
		local d = solid(x, y, z)

		if y < high then return min(d, -room) end

		return d
	end
end

local function get_skin_visible(outer, margin)
	local hides = {}

	for i, shell in ipairs(outer) do
		local cut, solid = shell.Cut, get_roomy(shell)
		local open_margin, open_from = 0, -1

		if shell.Halves and margin == MARGIN then
			open_margin, open_from = shell.Halves.Seen - MARGIN, shell.Halves.Button + OPEN_ABOVE
		end

		hides[i] = function(x, y, z)
			local behind = -cut(x, y, z) - margin - open_margin * (
					1 - smoothstep(open_from, open_from + 0.02, y)
				)

			if behind <= 0 then return false end

			local d = solid(x, y, z)
			return d < SKIN_SLACK and behind > min(max(-d - TIGHT, 0) * LOOK, MOST_LOOK)
		end
	end

	return steps.Unroll(hides, "x, y, z", "", "if f(x, y, z) then return false end", "return true")
end

local function get_skin_pressed(outer)
	local presses = {}

	for i, shell in ipairs(outer) do
		local cut, solid = shell.Cut, get_roomy(shell)
		presses[i] = function(x, y, z)
			if cut(x, y, z) >= -EDGE then return 0 end

			local d = solid(x, y, z)

			if d >= SKIN_SLACK then return 0 end

			return 1 - smoothstep(TIGHT, LOOSE, -d)
		end
	end

	return steps.Unroll(
		presses,
		"x, y, z",
		"local most = 0",
		"do local share = f(x, y, z) if share > most then most = share end end",
		"return most"
	)
end

-- two functions(x, y, z) for a place on the skin: the first is false where it can not be seen because of the layers of a plan, the second is how much of
-- it has to be pushed in to stay below them, from right behind their edges on, 0 to 1. margin is how far behind the edge of something tight the first is, MARGIN
-- without it
function garments.GetVisible(layers, margin)
	local outer = get_outer(layers, 1, EVERYWHERE)

	-- nothing is worn
	if not outer[1] then return is_everywhere, get_nothing end

	return get_skin_visible(outer, margin or MARGIN), get_skin_pressed(outer)
end

-- the last pieces, as when one garment is changed most of the others stay as they are
local remembered, remembered_order = {}, {}
local MOST_REMEMBERED = 160

local function remember(key, made)
	remembered[key] = made
	remembered_order[#remembered_order + 1] = key

	if #remembered_order > MOST_REMEMBERED then
		remembered[table.remove(remembered_order, 1)] = nil
	end
end

-- what an outfit is made of as it is on the body it was made on, one mesh for each material (body_mesh.Finish), and the bones it needs on top of those
-- of the body. wait is called between the pieces, for one that is made while the game goes on. options can have IsDraft, for
-- one that is made again and again with something changed, and IsRough for only a look at it
function garments.Build(outfit, name, wait, options)
	options = options or {}
	local plan, extra, body = garments.Plan{body = outfit.body, layers = outfit.layers}

	local function get_pieces(detail)
		local pieces = {}

		for i, piece in ipairs(plan) do
			local key = table.concat({piece.key, piece.material, piece.layer, detail, extra and "skirt" or ""}, "\n")
			local made = remembered[key]

			if not made then
				made = piece.build(detail)
				made.stiff, made.layer, made.piece = piece.stiff, piece.layer, piece.piece

				-- what hangs is changed when it is put together
				if options.IsDraft and not made.cloth then remember(key, made) end
			end

			pieces[i] = made

			if wait then wait() end
		end

		return pieces
	end

	local function get_material(name)
		return name
	end

	return body_mesh.Finish(get_pieces, get_material, name, body, extra, options.IsRough),
	extra
end

return garments
