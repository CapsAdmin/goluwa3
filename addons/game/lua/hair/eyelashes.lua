local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local hair = import("lua/hair/hair.lua")
local face = import("goluwa/render3d/animation/face.lua")
local add, dot, cross, normalize = face.Add, face.Dot, face.Cross, face.Normalize
local sqrt, min, max = math.sqrt, math.min, math.max
local eyelashes = {}
-- `length`s are shares of the width of the eye. `out`, `up` (away from the opening) and `sweep` (to the outer
-- corner) are where a lash goes, `curl` how much of `up` comes only toward its tip, `from` and `to` where on the
-- lid the lashes grow, from the inner corner to the outer, `rim` how far across its thickness. `droop` is how many times further than the lid they turn as
-- it closes
eyelashes.Styles = {
	natural = {
		material = "eyelashes",
		upper = {
			rim = 0.75,
			length = 0.33,
			droop = 2,
			inner = 0.5,
			out = 0.8,
			up = 0.62,
			curl = 1.8,
			sweep = 0.5,
			from = 0.08,
			to = 0.99,
		},
		lower = {
			rim = 0.4,
			length = 0.165,
			droop = 1,
			inner = 0.45,
			out = 0.75,
			up = 0.6,
			curl = 1.3,
			sweep = 0.4,
			from = 0.24,
			to = 0.97,
		},
	},
	-- as natural, on the larger eyes of makehuman
	woman = {
		material = "eyelashes",
		upper = {
			rim = 0.75,
			length = 0.25,
			droop = 2,
			inner = 0.5,
			out = 0.8,
			up = 0.5,
			curl = 1.8,
			sweep = 0.5,
			from = 0.08,
			to = 0.99,
		},
		lower = {
			rim = 0.4,
			length = 0.11,
			droop = 1,
			inner = 0.45,
			out = 0.75,
			up = 0.6,
			curl = 1.3,
			sweep = 0.4,
			from = 0.24,
			to = 0.97,
		},
	},
	-- short, straight and sparse, for a man
	short = {
		material = "eyelashes_short",
		upper = {
			rim = 0.75,
			length = 0.19,
			droop = 2,
			inner = 0.6,
			out = 0.95,
			up = 0.3,
			curl = 1.5,
			sweep = 0.35,
			from = 0.1,
			to = 0.97,
		},
		lower = {
			rim = 0.4,
			length = 0.1,
			droop = 1,
			inner = 0.6,
			out = 0.8,
			up = 0.45,
			curl = 1.2,
			sweep = 0.3,
			from = 0.3,
			to = 0.95,
		},
	},
}
local COLUMNS, ROWS = 40, 6
-- each lid has two sheets of lashes, one lying lower and shorter than the other, so that they cross in depth
local LAYERS = {
	{length = 1, up = 1, out = 1, sweep = 1},
	{length = 0.86, up = 0.45, out = 1.1, sweep = 0.6},
}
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
			SpecularMultiplier = 0.5,
			AlphaTest = true,
			AlphaCoverage = true,
			DoubleSided = true,
			BentNormals = true,
		},
	}
	hair.AddMaterial(name, eyelashes.Materials[name])
end

add_material("eyelashes", {thickness = 1.45})
add_material(
	"eyelashes_short",
	{
		color = {0.17, 0.125, 0.1},
		upper = 46,
		lower = 20,
		upper_clumps = 13,
		lower_clumps = 7,
		gather = 0.6,
	}
)

local function smoothstep(low, high, x)
	x = min(max((x - low) / (high - low), 0), 1)
	return x * x * (3 - 2 * x)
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
	local grown, normals = {}, {}

	local function add_lid(path, eye, side, up, settings, atlas, layer)
		local lengths = {0}

		for i = 2, #path do
			local d = add(path[i].position, path[i - 1].position, -1)
			lengths[i] = lengths[i - 1] + sqrt(dot(d, d))
		end

		local width = lengths[#path]
		local rows = {}
		local sheet = LAYERS[layer]

		for i = 0, COLUMNS do
			local s = settings.from + (settings.to - settings.from) * i / COLUMNS
			local k = 1

			while k < #path - 1 and lengths[k + 1] < s * width do
				k = k + 1
			end

			local a, b = path[k], path[k + 1]
			local t = min(max((s * width - lengths[k]) / max(lengths[k + 1] - lengths[k], 1e-9), 0), 1)
			local root = add(add({0, 0, 0}, a.position, 1 - t), b.position, t)
			local out = normalize(add(root, eye, -1))
			local rise = normalize(add(up, out, -dot(up, out)))
			local across = normalize(add(add(side, out, -dot(side, out)), rise, -dot(side, rise)))
			local size = settings.length * width * (
					settings.inner + (
						1 - settings.inner
					) * smoothstep(0, 0.6, s)
				) * (
					1 - 0.25 * smoothstep(0.88, 1, s)
				)
			-- the sheet is not even either: some lashes are lifted more than those beside them
			local wave = math.sin(i * 1.13 + layer * 2.1) * 0.6 + math.sin(i * 2.37 + layer * 4.7 + atlas) * 0.4
			local lift = settings.up * sheet.up * (1 + 0.3 * wave)
			local sweep = settings.sweep * sheet.sweep * (s * 1.6 - 0.45)
			size = size * sheet.length
			rows[i] = {}

			for j = 0, ROWS do
				local v = j / ROWS
				local offset = {0, 0, 0}
				offset = add(offset, out, size * settings.out * sheet.out * (v - 0.18 * v * v))
				offset = add(offset, rise, size * lift * (v ^ settings.curl))
				offset = add(offset, across, size * sweep * (v ^ 1.2))
				local p = add(root, offset, 1)
				local n = normalize(add(out, rise, 0.5))
				local u = (atlas + 0.005 + 0.99 * i / COLUMNS) / 2
				rows[i][j] = mesh:Vertex(p[1], p[2], p[3], n[1], n[2], n[3], u, (layer - 1 + 0.01 + v * 0.97) / 2)
				local held = {
					{a.vertices[1], 1 - t},
					{b.vertices[1], t},
				}

				-- it turns around the eyeball as the lid slides over it
				function held.Move(delta)
					local from = normalize(add(root, eye, -1))
					local to = normalize(add(add(root, delta, 1), eye, -1))
					local moved, normal = offset, n

					for _ = 1, delta[2] < 0 and settings.droop or 1 do
						moved = turn(moved, from, to)
						normal = turn(normal, from, to)
					end

					return add(delta, add(moved, offset, -1), 1), add(normal, n, -1)
				end

				grown[#grown + 1] = held
				normals[#grown] = n
			end

			if i > 0 then
				for j = 0, ROWS - 1 do
					local n = normals[#grown]
					mesh:OrientedTriangle(rows[i - 1][j], rows[i][j], rows[i][j + 1], n[1], n[2], n[3])
					mesh:OrientedTriangle(rows[i - 1][j], rows[i][j + 1], rows[i - 1][j + 1], n[1], n[2], n[3])
				end
			end
		end
	end

	for _, info in ipairs(found.eyes) do
		local ring, eye, side, up = info.ring, info.position, info.side, info.up
		local inner, outer = 1, 1

		for i, place in ipairs(ring) do
			if dot(place.position, side) < dot(ring[inner].position, side) then inner = i end

			if dot(place.position, side) > dot(ring[outer].position, side) then outer = i end
		end

		local paths = {}

		for index, step in ipairs{1, -1} do
			local path = {ring[inner]}
			local height, i = 0, inner

			while i ~= outer do
				i = (i - 1 + step) % #ring + 1
				path[#path + 1] = ring[i]
				height = height + ring[i].position[2]
			end

			paths[index] = {path = path, height = height / (#path - 1)}
		end

		if paths[1].height < paths[2].height then
			paths[1], paths[2] = paths[2], paths[1]
		end

		for layer = 1, #LAYERS do
			add_lid(face.GetLips(paths[1].path, style.upper.rim), eye, side, up, style.upper, 0, layer)
			add_lid(
				face.GetLips(paths[2].path, style.lower.rim),
				eye,
				side,
				{0, -1, 0},
				style.lower,
				1,
				layer
			)
		end
	end

	return face.BuildPolygon("eyelashes", mesh, found.skin, grown)
end

-- the same for the model of a visual, and the material
function eyelashes.Build(visual, skeleton, style)
	local found = face.Find(visual, skeleton)

	if not found then return end

	return eyelashes.BuildOn(found, style),
	hair.GetMaterial(eyelashes.Styles[style].material)
end

return eyelashes
