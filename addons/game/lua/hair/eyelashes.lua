local ffi = require("ffi")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local model_file = import("goluwa/render3d/model/file.lua")
local hair = import("lua/hair/hair.lua")
local sqrt, min, max, abs, pi = math.sqrt, math.min, math.max, math.abs, math.pi
local eyelashes = {}
-- `length`s are shares of the width of the eye. `out`, `up` (away from the opening) and `sweep` (to the outer
-- corner) are where a lash goes, `curl` how much of `up` comes only toward its tip, `from` and `to` where on the
-- lid the lashes grow, from the inner corner to the outer. `droop` is how many times further than the lid they turn as
-- it closes
eyelashes.Styles = {
	natural = {
		material = "eyelashes",
		upper = {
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
	-- short, straight and sparse, for a man
	short = {
		material = "eyelashes_short",
		upper = {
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
local LAYERS = {{length = 1, up = 1, out = 1, sweep = 1}, {length = 0.86, up = 0.45, out = 1.1, sweep = 0.6}}
local WELD = 1e5
local LID_THICKNESS = 0.0025

local function add_material(name, config)
	hair.AddMaterial(
		name,
		{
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
	)
end

add_material("eyelashes", {thickness = 1.45})
add_material("eyelashes_short", {color = {0.17, 0.125, 0.1}, upper = 46, lower = 20, upper_clumps = 13, lower_clumps = 7, gather = 0.6})

local function smoothstep(low, high, x)
	x = min(max((x - low) / (high - low), 0), 1)
	return x * x * (3 - 2 * x)
end

local function add(a, b, s)
	return {a[1] + b[1] * s, a[2] + b[2] * s, a[3] + b[3] * s}
end

local function dot(a, b)
	return a[1] * b[1] + a[2] * b[2] + a[3] * b[3]
end

local function cross(a, b)
	return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]}
end

local function normalize(a)
	local length = max(sqrt(dot(a, a)), 1e-12)
	return {a[1] / length, a[2] / length, a[3] / length}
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

-- where a bone is in the model as it is bound
local function get_bone_position(skeleton, name)
	for i, other in ipairs(skeleton.BoneNames) do
		if other == name then
			local m = skeleton.InverseBind + (i - 1) * 12
			local x, y, z = m[3], m[7], m[11]
			return {
				-(m[0] * x + m[4] * y + m[8] * z),
				-(m[1] * x + m[5] * y + m[9] * z),
				-(m[2] * x + m[6] * y + m[10] * z),
			}
		end
	end
end

-- the holes of a mesh: rings of {position, vertices}, the vertices being all that are in that place
local function get_rings(geometry)
	local places, place_of, by_key = {}, {}, {}

	for i = 0, geometry.vertex_count - 1 do
		local p = geometry.vertices[i].position
		local key = math.floor(p[0] * WELD + 0.5) .. "," .. math.floor(p[1] * WELD + 0.5) .. "," .. math.floor(p[2] * WELD + 0.5)
		local place = by_key[key]

		if not place then
			place = {position = {p[0], p[1], p[2]}, vertices = {}, next = {}, near = {}}
			by_key[key] = place
			places[#places + 1] = place
			place.id = #places
		end

		place.vertices[#place.vertices + 1] = i
		place_of[i] = place
	end

	local edges = {}

	for i = 0, geometry.index_count - 3, 3 do
		for k = 0, 2 do
			local a = place_of[geometry.indices[i + k]]
			local b = place_of[geometry.indices[i + (k + 1) % 3]]

			if a ~= b then
				local key = min(a.id, b.id) * 1048576 + max(a.id, b.id)
				local edge = edges[key]

				if edge then edge.count = edge.count + 1 else edges[key] = {a = a, b = b, count = 1} end
			end
		end
	end

	for _, edge in pairs(edges) do
		table.insert(edge.a.near, edge.b)
		table.insert(edge.b.near, edge.a)

		if edge.count == 1 then
			table.insert(edge.a.next, edge.b)
			table.insert(edge.b.next, edge.a)
		end
	end

	local rings = {}
	local seen = {}

	for _, start in ipairs(places) do
		if #start.next == 2 and not seen[start] then
			local ring = {}
			local current = start

			while current and not seen[current] and #current.next == 2 do
				seen[current] = true
				ring[#ring + 1] = current
				local a, b = current.next[1], current.next[2]
				current = not seen[a] and a or b
			end

			local last = ring[#ring]

			if #ring > 2 and (last.next[1] == start or last.next[2] == start) then
				rings[#rings + 1] = ring
			end
		end
	end

	return rings
end

-- the hole is the edge of the lid that lies against the eyeball. The one that is seen is a row further out, across
-- the thickness of the lid
local function get_lip(place)
	local best, best_distance = place, LID_THICKNESS

	for _, other in ipairs(place.near) do
		if #other.next == 0 then
			local d = add(other.position, place.position, -1)
			local distance = sqrt(dot(d, d))

			if distance < best_distance then best, best_distance = other, distance end
		end
	end

	return best
end

local function get_lips(path)
	local lips = {}

	for _, place in ipairs(path) do
		local lip = get_lip(place)

		if lip ~= lips[#lips] then lips[#lips + 1] = lip end
	end

	return lips
end

local function get_center(ring)
	local center = {0, 0, 0}

	for _, place in ipairs(ring) do
		center = add(center, place.position, 1 / #ring)
	end

	return center
end

-- the edge of the eyelids: the hole in the face around an eyeball that expressions move
local function find_lids(polygons, eye)
	local best, best_distance, best_polygon

	for _, polygon in ipairs(polygons) do
		for _, ring in ipairs(polygon.rings) do
			local center = get_center(ring)
			local d = add(center, eye, -1)
			local distance = sqrt(dot(d, d))
			local moves = false

			for _, place in ipairs(ring) do
				moves = moves or polygon.moving[place.vertices[1]]
			end

			if moves and #ring >= 6 and distance < 0.02 and (not best or distance < best_distance) then
				best, best_distance, best_polygon = ring, distance, polygon
			end
		end
	end

	return best, best_polygon
end

-- `polygons` are the skinned meshes of a model. Returns a mesh with the skin and the flexes of the edge of the lids it
-- grows from, or nil when the model has no lids to grow them from
function eyelashes.Build(polygons, skeleton, style)
	if not skeleton.Eyes or not skeleton.Flex then return end

	style = eyelashes.Styles[style]
	local faces = {}

	for _, polygon in ipairs(polygons) do
		if polygon.Skin.Flexes[1] and polygon:GetLODLevel() == 0 then
			local geometry = model_file.GetGeometry(polygon)
			local moving = {}

			for _, flex in ipairs(polygon.Skin.Flexes) do
				for k = 0, flex.Count - 1 do
					moving[flex.Indices[k]] = true
				end
			end

			faces[#faces + 1] = {rings = get_rings(geometry), moving = moving, skin = polygon.Skin}
		end
	end

	local eyes = {}
	local middle = {0, 0, 0}

	for i, eye in ipairs(skeleton.Eyes) do
		eyes[i] = get_bone_position(skeleton, eye.name)
		middle = add(middle, eyes[i], 1 / #skeleton.Eyes)
	end

	local mesh = MeshBuilder.New()
	-- per vertex of the lashes: the two places it grows between, how far along, the way from its root and the eye
	local grown = {}
	local skin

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
				grown[#grown + 1] = {a = a, b = b, t = t, root = root, offset = offset, normal = n, eye = eye, droop = settings.droop}
			end

			if i > 0 then
				for j = 0, ROWS - 1 do
					local n = grown[#grown].normal
					mesh:OrientedTriangle(rows[i - 1][j], rows[i][j], rows[i][j + 1], n[1], n[2], n[3])
					mesh:OrientedTriangle(rows[i - 1][j], rows[i][j + 1], rows[i - 1][j + 1], n[1], n[2], n[3])
				end
			end
		end
	end

	for _, eye in ipairs(eyes) do
		local ring, face = find_lids(faces, eye)

		if ring and (not skin or skin == face.skin) then
			skin = face.skin
			local up = {0, 1, 0}
			local out = normalize(add(get_center(ring), eye, -1))
			local side = normalize(cross(up, out))

			if dot(side, add(eye, middle, -1)) < 0 then side = {-side[1], -side[2], -side[3]} end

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

			if paths[1].height < paths[2].height then paths[1], paths[2] = paths[2], paths[1] end

			for layer = 1, #LAYERS do
				add_lid(get_lips(paths[1].path), eye, side, up, style.upper, 0, layer)
				add_lid(get_lips(paths[2].path), eye, side, {0, -1, 0}, style.lower, 1, layer)
			end
		end
	end

	if not skin then return end

	local count = #grown
	local bones, weights = ffi.new("uint8_t[?]", count * 4), ffi.new("float[?]", count * 4)

	for i, vertex in ipairs(grown) do
		local sums, sorted, total = {}, {}, 0

		for place, share in pairs{[vertex.a] = 1 - vertex.t, [vertex.b] = vertex.t} do
			local first = place.vertices[1] * 4

			for k = first, first + 3 do
				local weight = skin.BoneWeights[k] * share

				if weight > 0 then
					local bone = skin.BoneIndices[k]
					sums[bone] = (sums[bone] or 0) + weight
				end
			end
		end

		for bone, weight in pairs(sums) do
			sorted[#sorted + 1] = {bone, weight}
		end

		table.sort(sorted, function(a, b)
			return a[2] > b[2]
		end)

		for k = 1, min(#sorted, 4) do
			total = total + sorted[k][2]
		end

		for k = 1, min(#sorted, 4) do
			bones[(i - 1) * 4 + k - 1] = sorted[k][1]
			weights[(i - 1) * 4 + k - 1] = sorted[k][2] / total
		end
	end

	-- a flex moves a lash with the edge it grows from, and turns it around the eyeball as the lid slides over it
	local flexes = {}

	for _, flex in ipairs(skin.Flexes) do
		local entry_of = {}

		for k = 0, flex.Count - 1 do
			entry_of[flex.Indices[k]] = k
		end

		local function read(place)
			-- only one of the vertices in this place: the meshes that meet there list the same flex once each
			local k = entry_of[place.vertices[1]]

			if k then
				return {flex.Deltas[k * 6], flex.Deltas[k * 6 + 1], flex.Deltas[k * 6 + 2]}, flex.Sides[k]
			end
		end

		local moved = {}

		for i, vertex in ipairs(grown) do
			local a, side_a = read(vertex.a)
			local b, side_b = read(vertex.b)

			if a or b then
				local delta = add(add({0, 0, 0}, a or {0, 0, 0}, 1 - vertex.t), b or {0, 0, 0}, vertex.t)
				local from = normalize(add(vertex.root, vertex.eye, -1))
				local to = normalize(add(add(vertex.root, delta, 1), vertex.eye, -1))
				local offset, normal = vertex.offset, vertex.normal

				for _ = 1, delta[2] < 0 and vertex.droop or 1 do
					offset = turn(offset, from, to)
					normal = turn(normal, from, to)
				end

				offset = add(offset, vertex.offset, -1)
				normal = add(normal, vertex.normal, -1)
				side_a, side_b = side_a or side_b, side_b or side_a
				moved[#moved + 1] = {
					index = i - 1,
					side = math.floor(side_a + (side_b - side_a) * vertex.t + 0.5),
					delta = add(delta, offset, 1),
					normal = normal,
				}
			end
		end

		if moved[1] then
			local out = {
				Desc = flex.Desc,
				Pair = flex.Pair,
				Targets = flex.Targets,
				Count = #moved,
				Indices = ffi.new("uint32_t[?]", #moved),
				Deltas = ffi.new("float[?]", #moved * 6),
				Sides = ffi.new("uint8_t[?]", #moved),
			}

			for k, entry in ipairs(moved) do
				out.Indices[k - 1] = entry.index
				out.Sides[k - 1] = entry.side

				for c = 1, 3 do
					out.Deltas[(k - 1) * 6 + c - 1] = entry.delta[c]
					out.Deltas[(k - 1) * 6 + c + 2] = entry.normal[c]
				end
			end

			flexes[#flexes + 1] = out
		end
	end

	local polygon = mesh:Build{static = true}
	polygon:SetName("eyelashes")
	polygon.Skin = {BoneIndices = bones, BoneWeights = weights, Flexes = flexes}
	return polygon, hair.GetMaterial(style.material)
end

return eyelashes
