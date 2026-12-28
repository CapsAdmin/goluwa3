local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local hair = import("lua/hair/hair.lua")
local face = import("goluwa/render3d/animation/face.lua")
local strands = import("goluwa/render3d/strands/strands.lua")
local add, dot, cross, normalize = face.Add, face.Dot, face.Cross, face.Normalize
local sqrt, min, max = math.sqrt, math.min, math.max
local eyelashes = {}
-- every lash is a narrow curved card of its own with a single hair on it, or two on some. The sizes are shares of the width of the eye, about
-- 30 mm. A lash leaves the edge of the lid at the angle `start` and has bent to `finish` at its tip, in degrees from straight away from the
-- eyeball: above 0 is away from the opening. `uneven` is how much those differ. `count` is how many there are, `short` the share of them
-- that still grow, `inner` how long those at the inner corner are compared to the others and `sweep` how far they go to the outer corner.
-- `gather` is how many of them lean together at their tips. `from` and `to` are where on the lid they grow, from the inner corner to the
-- outer, `rim` how far across its thickness. `droop` is how much of the turn of the lid around the eyeball they follow as it closes: with
-- all of it they would end up in the cheek
eyelashes.Styles = {
	natural = {
		material = "eyelashes",
		upper = {
			count = 140,
			rim = 0.5,
			length = 0.29,
			width = 0.0125,
			droop = 0.35,
			inner = 0.5,
			start = -22,
			finish = 62,
			uneven = 9,
			sweep = 0.4,
			gather = 0.6,
			short = 0.15,
			from = 0.1,
			to = 0.985,
		},
		lower = {
			count = 56,
			rim = 0.75,
			length = 0.17,
			width = 0.0105,
			droop = 1,
			inner = 0.6,
			start = 30,
			finish = 2,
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
			rim = 0.45,
			length = 0.28,
			width = 0.0125,
			droop = 0.35,
			inner = 0.5,
			start = -24,
			finish = 66,
			uneven = 9,
			sweep = 0.42,
			gather = 0.6,
			short = 0.12,
			from = 0.1,
			to = 0.985,
		},
		lower = {
			count = 60,
			rim = 0.75,
			length = 0.17,
			width = 0.01,
			droop = 1,
			inner = 0.6,
			start = 32,
			finish = 2,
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
			rim = 0.5,
			length = 0.235,
			width = 0.0115,
			droop = 0.35,
			inner = 0.55,
			start = -22,
			finish = 48,
			uneven = 11,
			sweep = 0.3,
			gather = 0.65,
			short = 0.2,
			from = 0.12,
			to = 0.97,
		},
		lower = {
			count = 42,
			rim = 0.8,
			length = 0.15,
			width = 0.0095,
			droop = 1,
			inner = 0.65,
			start = 28,
			finish = -4,
			uneven = 14,
			sweep = 0.3,
			gather = 0.65,
			short = 0.25,
			from = 0.22,
			to = 0.95,
		},
	},
}
-- how many pieces a lash of the upper and of the lower lid has along it
local UPPER_ROWS, LOWER_ROWS = 7, 4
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
			StrandScatter = 0.3,
		},
	}
	hair.AddMaterial(name, eyelashes.Materials[name])
end

add_material("eyelashes", {color = COLOR, color_tip = COLOR_TIP, doubles = DOUBLES})
add_material(
	"eyelashes_short",
	{color = SHORT_COLOR, color_tip = SHORT_COLOR_TIP, doubles = DOUBLES}
)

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

-- returns a mesh for a face (face.Find) with the skin and the flexes of the edge of the lids it grows from
function eyelashes.BuildOn(found, style)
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
		local out = normalize(add(root, eye, -1))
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
		}
		local bent = {0, 0, 0}

		for j = 0, count do
			local v = j / count

			if j > 0 then
				local angle = start + (finish - start) * ((j - 0.5) / count) ^ 0.9
				bent = add(bent, out, size * math.cos(angle) / count)
				bent = add(bent, rise, size * math.sin(angle) / count)
			end

			lash.points[j] = add(bent, across, size * (sweep * v ^ 1.1 + bow * v * v))
		end

		return lash
	end

	local function add_lash(lash, count)
		local rows = {}
		local n = normalize(add(lash.out, lash.rise, 0.5))

		for j = 0, count do
			local offset = lash.points[j]
			local along = normalize(add(lash.points[min(j + 1, count)], lash.points[max(j - 1, 0)], -1))
			local wide = normalize(add(lash.across, along, -dot(lash.across, along)))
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

			local p = add(lash.root, offset, 1)
			-- the second card stands across the first, for when they are seen from the side
			local ways = {wide, normalize(cross(along, wide))}
			rows[j] = {}

			for card = 1, 2 do
				for i = 0, 1 do
					local q = add(p, ways[card], lash.width * (i - 0.5))
					rows[j][card * 2 + i - 1] = mesh:Vertex(
						q[1],
						q[2],
						q[3],
						n[1],
						n[2],
						n[3],
						(lash.cell + 0.02 + 0.96 * i) / CELLS,
						0.004 + 0.992 * j / count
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
				local t = k / count
				local at = min(t * reach * count, count - 1e-4)
				local j = math.floor(at)
				local thick = (
						hair == 1 and
						1 or
						0.65
					) * (
						1 - 0.94 * t ^ 1.35
					) * (
						0.75 + 0.25 * smoothstep(0, 0.12, t)
					)
				hairs:Add(
					rows[j][1],
					4,
					0.5 + (hair == 1 and 0 or side * (0.2 - 0.44 * t ^ 1.4)),
					at - j,
					0.045 / 1000 * share * thick,
					t * reach,
					tone,
					k == count
				)
			end
		end

		for j = 0, count - 1 do
			for i = 1, 3, 2 do
				local a, b = rows[j], rows[j + 1]
				mesh:OrientedTriangle(a[i], a[i + 1], b[i + 1], n[1], n[2], n[3])
				mesh:OrientedTriangle(a[i], b[i + 1], b[i], n[1], n[2], n[3])
			end
		end
	end

	local function add_lid(path, info, up, settings, seed, count)
		local random = new_random(seed)
		local paths = {}

		for i, shift in ipairs(RIMS) do
			paths[i] = face.GetLips(path, settings.rim + shift)
			local lengths = {0}

			for k = 2, #paths[i] do
				local d = add(paths[i][k].position, paths[i][k - 1].position, -1)
				lengths[k] = lengths[k - 1] + sqrt(dot(d, d))
			end

			paths[i].lengths = lengths
		end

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
					lash.points[j] = add(lash.points[j], way, pull * (j / count) ^ 1.6)
				end
			else
				tip = last
				left = random() < settings.gather and 1 + math.floor(random() * 3) or 0
				pull = 0.35 + 0.5 * random()
			end

			add_lash(lash, count)
		end
	end

	for index, info in ipairs(found.eyes) do
		local upper, lower = face.GetLidPaths(info)
		add_lid(upper, info, info.up, style.upper, index * 7919, UPPER_ROWS)
		add_lid(lower, info, {0, -1, 0}, style.lower, index * 104729, LOWER_ROWS)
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
