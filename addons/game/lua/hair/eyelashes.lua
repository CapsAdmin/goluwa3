local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local hair = import("lua/hair/hair.lua")
local face = import("goluwa/render3d/animation/face.lua")
local strands = import("goluwa/render3d/strands/strands.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local head_reshape = import("lua/body/head_reshape.lua")
local body_shape = import("lua/body/shape.lua")
local add, dot, cross, normalize = face.Add, face.Dot, face.Cross, face.Normalize
local sqrt, min, max = math.sqrt, math.min, math.max
local eyelashes = {}
-- every lash is a narrow curved card of its own with a single hair on it, or two on some. The sizes are shares of the width of the eye, about
-- 30 mm. A lash leaves the edge of the lid at the angle `start` and has bent to `finish` at its tip, in degrees from straight away from the
-- eyeball: above 0 is away from the opening. `uneven` is how much those differ. `count` is how many there are, `short` the share of them
-- that still grow, `inner` how long those at the inner corner are compared to the others and `sweep` how far they go to the outer corner.
-- `gather` is how many of them lean together at their tips. `from` and `to` are where on the lid they grow, from the inner corner to the
-- outer, `rim` how far across its thickness, and those with `on_edge` come out of its rounded edge there and not of what is below it. `droop` is how much of the turn of the lid around the eyeball they follow as it closes: with
-- all of it they would end up in the cheek
eyelashes.Styles = {
	natural = {
		material = "eyelashes",
		upper = {
			count = 140,
			rim = 0.92,
			on_edge = true,
			length = 0.29,
			width = 0.0125,
			droop = 0.35,
			inner = 0.5,
			start = -4,
			finish = 98,
			uneven = 9,
			sweep = 0.4,
			gather = 0.6,
			short = 0.15,
			from = 0.1,
			to = 0.955,
		},
		lower = {
			count = 56,
			rim = 0.6,
			on_edge = true,
			length = 0.17,
			width = 0.0105,
			droop = 1,
			inner = 0.6,
			start = 8,
			finish = 84,
			uneven = 12,
			sweep = 0.35,
			gather = 0.6,
			short = 0.2,
			from = 0.2,
			to = 0.97,
		},
	},
	-- as natural, on the larger eyes of makehuman
	woman = {
		material = "eyelashes",
		upper = {
			count = 160,
			rim = 0.92,
			on_edge = true,
			length = 0.28,
			width = 0.0125,
			droop = 0.35,
			inner = 0.5,
			start = -4,
			finish = 105,
			uneven = 9,
			sweep = 0.42,
			gather = 0.6,
			short = 0.12,
			from = 0.1,
			to = 0.955,
		},
		lower = {
			count = 60,
			rim = 0.6,
			on_edge = true,
			length = 0.17,
			width = 0.01,
			droop = 1,
			inner = 0.6,
			start = 8,
			finish = 88,
			uneven = 12,
			sweep = 0.35,
			gather = 0.6,
			short = 0.2,
			from = 0.18,
			to = 0.97,
		},
	},
	-- shorter, straighter and fewer, for a man
	short = {
		material = "eyelashes_short",
		upper = {
			count = 125,
			rim = 0.92,
			on_edge = true,
			length = 0.235,
			width = 0.0115,
			droop = 0.35,
			inner = 0.55,
			start = -6,
			finish = 78,
			uneven = 11,
			sweep = 0.3,
			gather = 0.65,
			short = 0.2,
			from = 0.12,
			to = 0.94,
		},
		lower = {
			count = 42,
			rim = 0.6,
			on_edge = true,
			length = 0.15,
			width = 0.0095,
			droop = 1,
			inner = 0.65,
			start = 10,
			finish = 74,
			uneven = 14,
			sweep = 0.3,
			gather = 0.65,
			short = 0.25,
			from = 0.22,
			to = 0.95,
		},
	},
}
-- what the sliders of the lashes do at 1 and at -1: how long they are and how many there are, compared to the style, and how many degrees
-- further their tips are bent. lower is how much of that those of the lower lid do. raised and lowered are how many degrees those of the
-- upper lid are turned as a whole, at their root
eyelashes.Reach = {
	longer = 1.6,
	shorter = 0.5,
	denser = 1.8,
	sparser = 0.35,
	bent = 45,
	straight = 85,
	lower = 0.6,
	raised = 35,
	lowered = 45,
}
-- those that are not there are this long, so that a style always has the same vertices, which can be moved while the sliders are
-- (live_face_job.lua)
local HIDDEN = 0.004
local GOLDEN = 0.6180339887
-- the vertices across a lash, two for each of its cards
local ACROSS = 4
-- how many pieces a lash of the upper and of the lower lid has along it
local UPPER_ROWS, LOWER_ROWS = 9, 6
-- the pieces are shorter to the tip, where it bends the most
local SHORTER = 1.35
-- they are nearly straight at the root and bend more and more to the tip
local BEND = 2.1
-- they do not all come out at the same place across the edge of the lid
local RIMS = {-0.16, 0, 0.16}
-- the cells of the texture
local CELLS = 8
-- those of them that have a second, finer hair, and what the texture has as its colors, for the hairs that are drawn one by one
local DOUBLES = 3
local COLOR, COLOR_TIP = {0.05, 0.034, 0.027}, {0.12, 0.08, 0.06}
local SHORT_COLOR, SHORT_COLOR_TIP = {0.075, 0.052, 0.04}, {0.17, 0.12, 0.09}
-- by name, also for the models that have them in them
eyelashes.Materials = {}

local function add_material(name, config)
	eyelashes.Materials[name] = {
		textures = {
			albedo = {"eyelashes", config},
			normal = {"eyelashes", config},
			roughness = {"eyelashes", config},
		},
		material = {
			MetallicMultiplier = 0,
			AlphaTest = true,
			AlphaCoverage = true,
			DoubleSided = true,
			BentNormals = true,
			Strand = 1,
			-- a long hair across a large lamp would be gray all along
			SpecularMultiplier = 0.2,
			-- they stand on their own, no light goes around between them
			StrandScatter = 0.05,
		},
	}
	hair.AddMaterial(name, eyelashes.Materials[name])
end

add_material("eyelashes", {color = COLOR, color_tip = COLOR_TIP, doubles = DOUBLES})
add_material(
	"eyelashes_short",
	{color = SHORT_COLOR, color_tip = SHORT_COLOR_TIP, doubles = DOUBLES}
)
-- wet lashes stick together in spikes, from this far apart on the lid to so much further
local CLUMP, CLUMP_MORE = 0.03, 0.03

-- where the end of piece j is along a lash, from 0 at its root to 1 at its tip
local function get_along(j, count)
	return 1 - (1 - j / count) ^ SHORTER
end

-- how much of its bend a lash has at t, from 0 at its root to 1 at its tip
local function get_bend(t)
	return (math.exp(BEND * t) - 1) / (math.exp(BEND) - 1)
end

local function smoothstep(low, high, x)
	x = min(max((x - low) / (high - low), 0), 1)
	return x * x * (3 - 2 * x)
end

-- numbers from 0 to 1 that are the same every time
local function new_random(seed)
	local state = seed
	return function()
		state = (state * 16807) % 2147483647
		return state / 2147483647
	end
end

-- turns v by the smallest turn that takes the direction a to the direction b
local function turn(v, a, b)
	local axis = cross(a, b)
	local c = dot(a, b)
	local side = cross(axis, v)
	local along = dot(axis, v) / (1 + c)
	return {
		v[1] * c + side[1] + axis[1] * along,
		v[2] * c + side[2] + axis[2] * along,
		v[3] * c + side[3] + axis[3] * along,
	}
end

-- the sliders of a build, {[name] = value}, and how far apart they moved the eyeballs
function eyelashes.GetForm(build)
	return {
		length = face_shapes.Get(build, "eyes_lash_length"),
		density = face_shapes.Get(build, "eyes_lash_density"),
		curl = face_shapes.Get(build, "eyes_lash_curl"),
		angle = face_shapes.Get(build, "eyes_lash_angle"),
		apart = head_reshape.GetBallShift(build) * body_shape.Scale,
	}
end

local function get_extra(settings)
	return math.ceil(settings.count * (eyelashes.Reach.denser - 1))
end

-- how long lash i of a lid is compared to the style. After those of the style come the ones that are only there when it is denser
local function get_length(settings, form, i)
	local reach, count = eyelashes.Reach, settings.count
	local share = 1 + form.density * (
			form.density > 0 and
			reach.denser - 1 or
			1 - reach.sparser
		)
	-- they go one after the other
	local rank = i > count and i - 1 or i * GOLDEN % 1 * count
	local there = min(max(share * (count + 1) - rank, 0), 1)

	if i > count and share <= 1 then there = 0 end

	return (
			HIDDEN + (
				1 - HIDDEN
			) * there
		) * (
			1 + form.length * (
				form.length > 0 and
				reach.longer - 1 or
				1 - reach.shorter
			)
		)
end

-- how many degrees further the tips of a lid are bent
local function get_curl(form, is_lower)
	local reach = eyelashes.Reach
	return form.curl * (
			form.curl > 0 and
			reach.bent or
			reach.straight
		) * (
			is_lower and
			reach.lower or
			1
		)
end

-- how many degrees the lashes of a lid are turned at their root, up is more
local function get_tilt(form, is_lower)
	if is_lower then return 0 end

	local reach = eyelashes.Reach
	return form.angle * (form.angle > 0 and reach.raised or reach.lowered)
end

-- what a form does to each lash of a mesh of BuildOn, in the order they are in: {rows, length, curl, tilt}. Each has ACROSS vertices for each
-- of its rows, from the root
function eyelashes.GetLashes(style, form)
	style = eyelashes.Styles[style]
	local out = {}

	for _ = 1, 2 do
		for _, lid in ipairs{"upper", "lower"} do
			local settings, is_lower = style[lid], lid == "lower"
			local curl, tilt = get_curl(form, is_lower), get_tilt(form, is_lower)

			for i = 1, settings.count + get_extra(settings) do
				out[#out + 1] = {
					rows = (is_lower and LOWER_ROWS or UPPER_ROWS) + 1,
					length = get_length(settings, form, i),
					curl = curl,
					tilt = tilt,
				}
			end
		end
	end

	return out
end

local function rotate(v, axis, angle)
	local c, s = math.cos(angle), math.sin(angle)
	local side, along = cross(axis, v), dot(axis, v) * (1 - c)
	return {
		v[1] * c + side[1] * s + axis[1] * along,
		v[2] * c + side[2] * s + axis[2] * along,
		v[3] * c + side[3] * s + axis[3] * along,
	}
end

-- makes a lash longer, bends it and turns all of it by tilt degrees around its root. points has ACROSS of them for each row, from the root, which stays. out is the way from the eyeball to
-- the root and normal that of the lash, which is turned from it the way that it bends
function eyelashes.Reshape(points, rows, length, curl, tilt, out, normal)
	local axis = normalize(add(points[2], points[1], -1))

	if dot(cross(out, normal), axis) < 0 then
		axis = {-axis[1], -axis[2], -axis[3]}
	end

	local before, center

	for j = 0, rows - 1 do
		local at = j * ACROSS
		local old = add(add({0, 0, 0}, points[at + 1], 0.5), points[at + 2], 0.5)

		if j == 0 then
			center = old
		else
			local angle = math.rad(tilt + curl * get_bend((get_along(j, rows - 1) + get_along(j - 1, rows - 1)) / 2))
			center = add(center, rotate(add(old, before, -1), axis, angle), length)
		end

		local angle = math.rad(tilt + curl * get_bend(get_along(j, rows - 1)))

		for i = at + 1, at + ACROSS do
			points[i] = add(center, rotate(add(points[i], old, -1), axis, angle), 1)
		end

		before = old
	end

	return points
end

-- how far the edge of a lid can be off the line across it, and how deep in the skin the lashes start, in meters
local EDGE_REACH, EDGE_DEPTH = 0.002, 0.00005

-- the triangles of a face that are close to an eye
local function get_near(geometry, eye)
	local out = {}
	local vertices, indices, eye_x, eye_y, eye_z = geometry.vertices, geometry.indices, eye[1], eye[2], eye[3]

	for i = 0, geometry.index_count - 3, 3 do
		local a = vertices[indices[i]].position
		local x, y, z = a[0] - eye_x, a[1] - eye_y, a[2] - eye_z

		if x * x + y * y + z * z < 0.0009 then
			local b, c = vertices[indices[i + 1]].position, vertices[indices[i + 2]].position
			out[#out + 1] = {{a[0], a[1], a[2]}, {b[0], b[1], b[2]}, {c[0], c[1], c[2]}}
		end
	end

	return out
end

-- how far it is from a place to a triangle, nil if it is not in that direction
local function get_hit(triangle, position, way)
	local a = triangle[1]
	local u, v = add(triangle[2], a, -1), add(triangle[3], a, -1)
	local p = cross(way, v)
	local det = dot(u, p)

	if math.abs(det) < 1e-16 then return end

	local d = add(position, a, -1)
	local x = dot(d, p) / det

	if x < -1e-6 or x > 1 + 1e-6 then return end

	local q = cross(d, u)
	local y = dot(way, q) / det

	if y < -1e-6 or x + y > 1 + 1e-6 then return end

	return dot(v, q) / det
end

-- moves a path of face.GetLips, which goes straight through the lid, to where the edge is. path is that of the hole and opening the way to the
-- other lid
local function put_on_edge(places, path, lips, near, eye, opening)
	for i, place in ipairs(places) do
		local across = normalize(add(lips[i].position, path[i].position, -1))
		local way = add(normalize(add(place.position, eye, -1)), opening, 1)
		way = normalize(add(way, across, -dot(way, across)))
		local best

		for _, triangle in ipairs(near) do
			local distance = get_hit(triangle, place.position, way)

			if distance and distance > 0 and distance < (best or EDGE_REACH) then
				best = distance
			end
		end

		if best then
			place.position = add(place.position, way, best - EDGE_DEPTH)
		end
	end
end

-- returns a mesh for a face (face.Find) with the skin and the flexes of the edge of the lids it grows from. form is from GetForm, or nil for
-- the style as it is
function eyelashes.BuildOn(found, style, _, form)
	style = eyelashes.Styles[style]
	local mesh = MeshBuilder.New()
	local grown = {}
	local is_short = style.material == "eyelashes_short"
	local hairs = strands.New{
		Color = is_short and SHORT_COLOR or COLOR,
		ColorTip = is_short and SHORT_COLOR_TIP or COLOR_TIP,
		Roughness = 0.45,
	}

	-- the points a lash goes through, from its root, and what it needs to be put there
	local function grow(path, info, up, settings, s, random, count)
		local eye, side = info.position, info.side

		local function vary()
			return random() + random() + random() - 1.5
		end

		local width = path.lengths[#path]
		local k = 1

		while k < #path - 1 and path.lengths[k + 1] < s * width do
			k = k + 1
		end

		local a, b = path[k], path[k + 1]
		local t = (s * width - path.lengths[k]) / max(path.lengths[k + 1] - path.lengths[k], 1e-9)
		t = min(max(t, 0), 1)
		local root = add(add({0, 0, 0}, a.position, 1 - t), b.position, t)
		local out = normalize(add(root, info.middle, -1))
		local rise = normalize(add(up, out, -dot(up, out)))
		local across = normalize(add(add(side, out, -dot(side, out)), rise, -dot(side, rise)))
		local small = random() < settings.short
		local size = settings.length * width * (
				settings.inner + (
					1 - settings.inner
				) * smoothstep(0, 0.6, s)
			) * (
				1 - 0.25 * smoothstep(0.88, 1, s)
			) * (
				0.72 + 0.36 * random()
			) * (
				small and
				0.45 + 0.3 * random()
				or
				1
			)
		local start = math.rad(settings.start + vary() * settings.uneven)
		local finish = math.rad(settings.finish + vary() * settings.uneven * 1.4)
		local sweep = settings.sweep * (s * 1.6 - 0.55) + vary() * 0.16
		local bow = vary() * 0.2
		local lash = {
			root = root,
			eye = eye,
			out = out,
			rise = rise,
			across = across,
			width = settings.width * width * (small and 0.7 or 0.85 + 0.3 * random()),
			droop = settings.droop,
			by = {{a.vertices[1], 1 - t}, {b.vertices[1], t}},
			cell = math.floor(random() * CELLS) % CELLS,
			points = {},
			s = s,
			small = small,
		}
		local bent = {0, 0, 0}

		for j = 0, count do
			local v = get_along(j, count)

			if j > 0 then
				local before = get_along(j - 1, count)
				local angle = start + (finish - start) * get_bend((v + before) / 2)
				bent = add(bent, out, size * math.cos(angle) * (v - before))
				bent = add(bent, rise, size * math.sin(angle) * (v - before))
			end

			lash.points[j] = add(bent, across, size * (sweep * v ^ 1.1 + bow * v * v))
		end

		return lash
	end

	local function add_lash(lash, count, length, curl, tilt)
		local rows, points = {}, {}
		local first_point, last_point
		local n = normalize(add(lash.out, lash.rise, 0.5))

		for j = 0, count do
			local along = normalize(add(lash.points[min(j + 1, count)], lash.points[max(j - 1, 0)], -1))
			local wide = normalize(add(lash.across, along, -dot(lash.across, along)))
			local p = add(lash.root, lash.points[j], 1)
			-- the second card stands across the first, for when they are seen from the side
			local ways = {wide, normalize(cross(along, wide))}

			for card = 1, 2 do
				for i = 0, 1 do
					points[#points + 1] = add(p, ways[card], lash.width * (i - 0.5))
				end
			end
		end

		if length then
			eyelashes.Reshape(points, count + 1, length, curl, tilt, lash.out, n)
		end

		for j = 0, count do
			local first = j * ACROSS
			local center = add(add({0, 0, 0}, points[first + 1], 0.5), points[first + 2], 0.5)
			local offset = add(center, lash.root, -1)
			local held = {lash.by[1], lash.by[2]}

			-- it turns around the eyeball as the lid slides over it
			function held.Move(delta)
				local from = normalize(add(lash.root, lash.eye, -1))
				local to = normalize(add(add(lash.root, delta, 1), lash.eye, -1))

				if delta[2] < 0 then
					to = normalize(add(from, add(to, from, -1), lash.droop))
				end

				return add(delta, add(turn(offset, from, to), offset, -1), 1),
				add(turn(n, from, to), n, -1)
			end

			rows[j] = {}

			for card = 1, 2 do
				for i = 0, 1 do
					local q = points[first + card * 2 + i - 1]
					rows[j][card * 2 + i - 1] = mesh:Vertex(
						q[1],
						q[2],
						q[3],
						n[1],
						n[2],
						n[3],
						(lash.cell + 0.02 + 0.96 * i) / CELLS,
						0.004 + 0.992 * get_along(j, count)
					)
					grown[#grown + 1] = held
				end
			end
		end

		-- as the texture has them
		local share = lash.width / (0.0125 * 0.03)
		local tone = 0.35 + 0.3 * (lash.cell + 0.5) / CELLS

		for hair = 1, lash.cell >= CELLS - DOUBLES and 2 or 1 do
			local reach = hair == 1 and 1 or 0.5 + 0.05 * lash.cell
			local side = lash.cell % 2 == 0 and 1 or -1

			for k = 0, count do
				local t = get_along(k, count)
				local at = t * reach
				local j = 0

				while j < count - 1 and get_along(j + 1, count) <= at do
					j = j + 1
				end

				local low, high = get_along(j, count), get_along(j + 1, count)
				local thick = (
						hair == 1 and
						1 or
						0.65
					) * (
						1 - 0.94 * t ^ 1.35
					) * (
						0.75 + 0.25 * smoothstep(0, 0.12, t)
					)
				last_point = hairs:Add(
					rows[j][1],
					4,
					0.5 + (hair == 1 and 0 or side * (0.2 - 0.44 * t ^ 1.4)),
					min((at - low) / (high - low), 0.9999),
					0.045 / 1000 * share * thick,
					t * reach,
					tone,
					k == count
				)
				first_point = first_point or last_point
			end
		end

		for j = 0, count - 1 do
			for i = 1, 3, 2 do
				local a, b = rows[j], rows[j + 1]
				mesh:OrientedTriangle(a[i], a[i + 1], b[i + 1], n[1], n[2], n[3])
				mesh:OrientedTriangle(a[i], b[i + 1], b[i], n[1], n[2], n[3])
			end
		end

		return {
			first = first_point,
			last = last_point,
			own = rows[0][1],
			rows = count,
			s = lash.s,
		}
	end

	-- lashes next to each other go to the one among them that is there with the fewest
	local function add_clumps(lashes, seed)
		local random = new_random(seed)

		table.sort(lashes, function(a, b)
			return a.s < b.s
		end)

		local i = 1

		while i <= #lashes do
			local to, leader, last = lashes[i].s + CLUMP + CLUMP_MORE * random(), lashes[i], i

			while last < #lashes and lashes[last + 1].s < to do
				last = last + 1

				if lashes[last].rank < leader.rank then leader = lashes[last] end
			end

			for k = i, last do
				local lash = lashes[k]
				hairs:SetClump(lash.first, lash.last, lash.own, lash.rows, leader.own)
			end

			i = last + 1
		end
	end

	local function add_lid(path, info, up, settings, seed, count, is_lower)
		local random = new_random(seed)
		local paths = {}
		local near = settings.on_edge and get_near(found.geometry, info.position)

		for i, shift in ipairs(RIMS) do
			paths[i] = face.GetLips(path, min(settings.rim + shift, 0.999))

			if settings.on_edge then
				put_on_edge(
					paths[i],
					path,
					face.GetLips(path, 0.999),
					near,
					info.middle,
					{-up[1], -up[2], -up[3]}
				)
			end

			local lengths = {0}

			for k = 2, #paths[i] do
				local d = add(paths[i][k].position, paths[i][k - 1].position, -1)
				lengths[k] = lengths[k - 1] + sqrt(dot(d, d))
			end

			paths[i].lengths = lengths
		end

		local made = {}
		-- where the lashes that lean together meet, and how many are left of them
		local tip, left, pull

		for i = 1, settings.count do
			-- close to each other in some places and further apart in others
			local at = (
					i - 0.5 + (
						random() - 0.5
					) * 1.1 + 0.8 * math.sin(i * 0.9 + 2 * math.sin(i * 0.37) + seed)
				) / settings.count
			local s = settings.from + (settings.to - settings.from) * min(max(at, 0), 1)
			local lash = grow(paths[math.floor(random() * #RIMS) + 1], info, up, settings, s, random, count)
			local last = add(lash.root, lash.points[count], 1)

			if left and left > 0 then
				left = left - 1
				local way = add(tip, last, -1)

				for j = 1, count do
					lash.points[j] = add(lash.points[j], way, pull * get_along(j, count) ^ 1.6)
				end
			else
				tip = last
				left = random() < settings.gather and 1 + math.floor(random() * 3) or 0
				pull = 0.35 + 0.5 * random()
			end

			made[i] = add_lash(
				lash,
				count,
				form and get_length(settings, form, i),
				form and get_curl(form, is_lower),
				form and get_tilt(form, is_lower)
			)
			-- in the order they are left out in, see get_length
			made[i].rank = i * GOLDEN % 1 + (lash.small and 1 or 0)
		end

		if not form then
			add_clumps(made, seed + 2)
			return
		end

		-- with numbers of their own, so that the others stay the same
		random = new_random(seed + 1)

		for i = 1, get_extra(settings) do
			local s = settings.from + (settings.to - settings.from) * (i * GOLDEN % 1)
			local extra = add_lash(
				grow(paths[math.floor(random() * #RIMS) + 1], info, up, settings, s, random, count),
				count,
				get_length(settings, form, settings.count + i),
				get_curl(form, is_lower),
				get_tilt(form, is_lower)
			)
			extra.rank = 2 + i
			made[#made + 1] = extra
		end

		add_clumps(made, seed + 2)
	end

	for index, info in ipairs(found.eyes) do
		local upper, lower = face.GetLidPaths(info)
		local x, y, z = unpack(info.position)
		-- the lids stay where they are when an eyeball moves behind them, so their lashes go on pointing away from where it was
		info.middle = {x, y, z - (form and form.apart or 0) * (z > 0 and 1 or -1)}
		add_lid(upper, info, info.up, style.upper, index * 7919, UPPER_ROWS)
		add_lid(lower, info, {0, -1, 0}, style.lower, index * 104729, LOWER_ROWS, true)
	end

	local polygon = face.BuildPolygon("eyelashes", mesh, found.skin, grown)
	polygon.Strands = hairs
	return polygon
end

-- the same for the model of a visual, and the material
function eyelashes.Build(visual, skeleton, style)
	local found = face.Find(visual, skeleton)

	if not found then return end

	return eyelashes.BuildOn(found, style),
	hair.GetMaterial(eyelashes.Styles[style].material)
end

return eyelashes
