-- what is put on the face of a model that is moved by flexes: where its eyes and the edges of its eyelids are, and the
-- skin and the flexes of a mesh that is held by it
local ffi = require("ffi")
local model_file = import("goluwa/render3d/model/file.lua")
local sqrt, min, max, abs, floor = math.sqrt, math.min, math.max, math.abs, math.floor
local face = {}
local WELD = 1e5
local LID_THICKNESS = 0.0025
-- vertices this near to each other are in the same place
local SAME = 2e-5
-- the edges of the eyelids are looked for this near to the middle of an eye
local REACH = 0.03

function face.Add(a, b, s)
	return {a[1] + b[1] * s, a[2] + b[2] * s, a[3] + b[3] * s}
end

function face.Dot(a, b)
	return a[1] * b[1] + a[2] * b[2] + a[3] * b[3]
end

function face.Cross(a, b)
	return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]}
end

function face.Normalize(a)
	local length = max(sqrt(face.Dot(a, a)), 1e-12)
	return {a[1] / length, a[2] / length, a[3] / length}
end

local add, dot, cross, normalize = face.Add, face.Dot, face.Cross, face.Normalize

-- where a bone is in the model as it is bound
local function get_bone_position(skeleton, name)
	name = name:lower()

	for i, other in ipairs(skeleton.BoneNames) do
		if other:lower() == name then
			local m = skeleton.InverseBind + (i - 1) * 12
			local x, y, z = m[3], m[7], m[11]
			return {
				-(
					m[0] * x + m[4] * y + m[8] * z
				),
				-(
					m[1] * x + m[5] * y + m[9] * z
				),
				-(
					m[2] * x + m[6] * y + m[10] * z
				),
			}
		end
	end
end

-- the holes of a mesh: rings of {position, vertices}, the vertices being all that are in that place
local function get_rings(geometry, eyes)
	local places, place_of, by_key = {}, {}, {}

	for i = 0, geometry.vertex_count - 1 do
		local p = geometry.vertices[i].position
		local near = false

		for _, eye in ipairs(eyes) do
			local x, y, z = p[0] - eye[1], p[1] - eye[2], p[2] - eye[3]
			near = near or x * x + y * y + z * z < REACH * REACH
		end

		if near then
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
	end

	local edges = {}

	for i = 0, geometry.index_count - 3, 3 do
		local x, y, z = place_of[geometry.indices[i]],
		place_of[geometry.indices[i + 1]],
		place_of[geometry.indices[i + 2]]

		-- also those that are only partly near, or where the search ends would look like the edge of a hole
		for k = 0, 2 do
			local a, b

			if k == 0 then
				a, b = x, y
			elseif k == 1 then
				a, b = y, z
			else
				a, b = z, x
			end

			if a and b and a ~= b then
				local key = min(a.id, b.id) * 1048576 + max(a.id, b.id)
				local edge = edges[key]

				if edge then
					edge.count = edge.count + 1
				else
					edges[key] = {a = a, b = b, count = 1}
				end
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
	if place.lip then return place.lip end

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

-- the edge of a lid that is seen, along a path of the hole. `share` is how far across the thickness of the lid it is, 1
-- when left out
function face.GetLips(path, share)
	local lips = {}
	share = share or 1

	for _, place in ipairs(path) do
		local lip = get_lip(place)

		if share < 1 then
			lips[#lips + 1] = {
				position = add(place.position, add(lip.position, place.position, -1), share),
				vertices = lip.vertices,
			}
		elseif lip ~= lips[#lips] then
			lips[#lips + 1] = lip
		end
	end

	return lips
end

-- the places of the ring of an eye along the upper lid and along the lower one, both from the inner corner to the outer
function face.GetLidPaths(eye)
	local ring, side = eye.ring, eye.side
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

	return paths[1].path, paths[2].path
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

			if
				moves and
				#ring >= 6 and
				distance < 0.02 and
				(
					not best or
					distance < best_distance
				)
			then
				best, best_distance, best_polygon = ring, distance, polygon
			end
		end
	end

	return best, best_polygon
end

-- the lids of a skeleton that knows where they are, in the mesh that has them. The mesh goes on into the eye there, so it has
-- no hole. The ring is where they touch the eyeball, and each place of it has its `lip` out on the edge
local function get_known_lids(polygons, lids)
	local wanted = {}

	for _, list in ipairs{lids.inner, lids.edge} do
		for _, p in ipairs(list) do
			wanted[#wanted + 1] = p
		end
	end

	for _, polygon in ipairs(polygons) do
		local geometry, places = polygon.geometry, {}
		local count = 0

		for i = 0, geometry.vertex_count - 1 do
			local q = geometry.vertices[i].position

			for k, p in ipairs(wanted) do
				if max(abs(q[0] - p[1]), abs(q[1] - p[2]), abs(q[2] - p[3])) < SAME then
					if not places[k] then
						places[k] = {position = {q[0], q[1], q[2]}, vertices = {}}
						count = count + 1
					end

					table.insert(places[k].vertices, i)
				end
			end
		end

		if count == #wanted then
			local ring = {}

			for i = 1, #lids.inner do
				ring[i] = places[i]
				ring[i].lip = places[#lids.inner + i]
			end

			return ring, polygon
		end
	end
end

-- Returns {skin, geometry, slot, eyes}, slot being the material slot of the face, or nil when the model has no eyelids
-- that expressions move. An eye has its `position`, the `ring` of the edge of its lids and which way is `side` (to the
-- outer corner), `up` and `out`
-- `is_closed` when the mesh goes on behind the lids. In Eyes of the skeleton `lids` can have where they are, see get_known_lids
local function find(polygons, skeleton, is_still)
	if not skeleton.Eyes or not skeleton.Flex then return end

	local positions = {}
	local middle = {0, 0, 0}

	for i, eye in ipairs(skeleton.Eyes) do
		positions[i] = get_bone_position(skeleton, eye.name)
		middle = add(middle, positions[i], 1 / #skeleton.Eyes)
	end

	local faces = {}

	for _, polygon in ipairs(polygons) do
		if (is_still or polygon.Skin.Flexes[1]) and polygon:GetLODLevel() == 0 then
			local geometry = model_file.GetGeometry(polygon)
			local moving = {}

			for _, flex in ipairs(polygon.Skin.Flexes) do
				for k = 0, flex.Count - 1 do
					moving[flex.Indices[k]] = true
				end
			end

			faces[#faces + 1] = {
				rings = not skeleton.Eyes[1].lids and get_rings(geometry, positions) or {},
				moving = moving,
				skin = polygon.Skin,
				geometry = geometry,
				slot = polygon:GetMaterialSlot(),
			}
		end
	end

	local found = {eyes = {}}

	for i, position in ipairs(positions) do
		local lids = skeleton.Eyes[i].lids
		local ring, owner

		if lids then
			ring, owner = get_known_lids(faces, lids)
			found.is_closed = true
		else
			ring, owner = find_lids(faces, position)
		end

		if ring and (not found.skin or found.skin == owner.skin) then
			found.skin = owner.skin
			found.geometry = owner.geometry
			found.slot = owner.slot
			local up = {0, 1, 0}
			local out = normalize(add(get_center(ring), position, -1))
			local side = normalize(cross(up, out))

			if dot(side, add(position, middle, -1)) < 0 then
				side = {-side[1], -side[2], -side[3]}
			end

			found.eyes[#found.eyes + 1] = {
				index = i,
				position = position,
				radius = skeleton.Eyes[i].radius,
				ring = ring,
				up = up,
				out = out,
				side = side,
			}
		end
	end

	return found.skin and found
end

local found_faces = table.weak("k")
local face_meshes = table.weak("k")

-- the same for the meshes of a model that is still being made. is_still is for a face without flexes, whose skeleton says where the lids are
function face.FindIn(polygons, skeleton, is_still)
	return find(polygons, skeleton, is_still)
end

-- finds it ahead for Find, as it takes a while, from the meshes that the visuals with this skeleton will have
function face.Prepare(polygons, skeleton)
	local skinned = {}

	for _, polygon in ipairs(polygons) do
		if polygon.Skin then skinned[#skinned + 1] = polygon end
	end

	found_faces[skeleton] = find(skinned, skeleton) or false
end

-- the face of a visual with this skeleton, found once for all that have the same model
function face.Find(visual, skeleton)
	if found_faces[skeleton] == nil then
		local polygons = {}

		for _, primitive in ipairs(visual.ModelPrimitives) do
			local polygon = primitive:IsValid() and primitive:GetPolygon3D()

			if polygon and polygon.Skin and not face_meshes[polygon] then
				polygons[#polygons + 1] = polygon
			end
		end

		found_faces[skeleton] = find(polygons, skeleton) or false
	end

	return found_faces[skeleton] or nil
end

-- builds the polygon of what `mesh`, a MeshBuilder, holds, see BuildSkin
function face.BuildPolygon(name, mesh, skin, held, get_mover)
	local polygon = mesh:Build{static = true}
	polygon:SetName(name)
	polygon.Skin = face.BuildSkin(skin, held, get_mover)
	face_meshes[polygon] = true
	return polygon
end

-- the flexes of BuildSkin
local function build_flexes(from, held, get_mover)
	local count, total, last = #held, 0, 0

	for i = 1, count do
		if held[i] ~= held[i - 1] then total = total + #held[i] end
	end

	-- what holds vertex i is from starts[i] up to starts[i + 1], nothing when it is held by the same place as the one before it
	local starts, holders, shares = ffi.new("int32_t[?]", count + 2),
	ffi.new("int32_t[?]", total + 1),
	ffi.new("double[?]", total + 1)
	local at = 0

	for i = 1, count do
		starts[i] = at

		if held[i] ~= held[i - 1] then
			for _, by in ipairs(held[i]) do
				holders[at], shares[at] = by[1], by[2]
				last = max(last, by[1])
				at = at + 1
			end
		end
	end

	starts[count + 1] = at
	-- which entry of a flex a vertex of the face is, and of which flex that is
	local entries, entry_flex = ffi.new("int32_t[?]", last + 1), ffi.new("int32_t[?]", last + 1)
	local indices, sides, deltas = ffi.new("uint32_t[?]", count),
	ffi.new("uint8_t[?]", count),
	ffi.new("float[?]", count * 6)
	local flexes = {}

	for number, flex in ipairs(from) do
		local flex_indices, flex_deltas, flex_sides = flex.Indices, flex.Deltas, flex.Sides

		for k = 0, flex.Count - 1 do
			local i = flex_indices[k]

			if i <= last then entries[i], entry_flex[i] = k, number end
		end

		local mover = get_mover and get_mover(flex)
		local moved = 0
		local x, y, z, normal_x, normal_y, normal_z, side, share = 0, 0, 0, 0, 0, 0, 0, 0

		for i = 1, count do
			local same = held[i] == held[i - 1]

			if not same then
				x, y, z, normal_x, normal_y, normal_z, side, share = 0, 0, 0, 0, 0, 0, 0, 0
			end

			for at = starts[i], starts[i + 1] - 1 do
				local vertex, by = holders[at], shares[at]

				if entry_flex[vertex] == number and by > 0 then
					local k = entries[vertex]
					x = x + flex_deltas[k * 6] * by
					y = y + flex_deltas[k * 6 + 1] * by
					z = z + flex_deltas[k * 6 + 2] * by
					normal_x = normal_x + flex_deltas[k * 6 + 3] * by
					normal_y = normal_y + flex_deltas[k * 6 + 4] * by
					normal_z = normal_z + flex_deltas[k * 6 + 5] * by
					side = side + flex_sides[k] * by
					share = share + by
				end
			end

			local is_moved = share > 0

			if is_moved and not same and held[i].Move then
				local delta, normal = held[i].Move{x, y, z}
				x, y, z, normal_x, normal_y, normal_z = delta[1], delta[2], delta[3], normal[1], normal[2], normal[3]
			end

			if mover then
				local delta, normal = mover(i, {x, y, z}, is_moved)

				if delta then
					x, y, z, normal_x, normal_y, normal_z = delta[1], delta[2], delta[3], normal[1], normal[2], normal[3]
					is_moved = true
				end
			end

			if is_moved then
				local to = moved * 6
				indices[moved] = i - 1
				sides[moved] = share > 0 and floor(side / share + 0.5) or 0
				deltas[to], deltas[to + 1], deltas[to + 2] = x, y, z
				deltas[to + 3], deltas[to + 4], deltas[to + 5] = normal_x, normal_y, normal_z
				moved = moved + 1
			end
		end

		if moved > 0 then
			local out = {
				Desc = flex.Desc,
				Pair = flex.Pair,
				Targets = flex.Targets,
				Count = moved,
				Indices = ffi.new("uint32_t[?]", moved),
				Deltas = ffi.new("float[?]", moved * 6),
				Sides = ffi.new("uint8_t[?]", moved),
			}
			ffi.copy(out.Indices, indices, moved * 4)
			ffi.copy(out.Deltas, deltas, moved * 24)
			ffi.copy(out.Sides, sides, moved)
			flexes[#flexes + 1] = out
		end
	end

	return flexes
end

-- the skin of a mesh that is held by the face. For every vertex `held` has the vertices of the face it is held by as
-- {vertex, share} and, when it does more than move along with them, `Move(delta)`, which returns the change of its
-- position and of its normal for a move of the face. get_mover(flex) returns nil, or a function that has the last word on those changes, for
-- the number of a vertex, how it would move and whether it does, or nil
function face.BuildSkin(skin, held, get_mover)
	local count = #held
	local bones, weights = ffi.new("uint8_t[?]", count * 4), ffi.new("float[?]", count * 4)

	for i, vertex in ipairs(held) do
		if vertex == held[i - 1] then
			-- held by the same place as the one before it
			for k = (i - 1) * 4, (i - 1) * 4 + 3 do
				bones[k], weights[k] = bones[k - 4], weights[k - 4]
			end

			goto next_vertex
		end

		local sums, sorted, total = {}, {}, 0

		for _, by in ipairs(vertex) do
			for k = by[1] * 4, by[1] * 4 + 3 do
				local weight = skin.BoneWeights[k] * by[2]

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

		::next_vertex::
	end

	return {
		BoneIndices = bones,
		BoneWeights = weights,
		Flexes = build_flexes(skin.Flexes, held, get_mover),
	}
end

return face
