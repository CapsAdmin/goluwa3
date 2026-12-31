local Vec3 = import("goluwa/structs/vec3.lua")
local MeshBuilder = import("goluwa/render3d/model/mesh_builder.lua")
local ffi = require("ffi")
local body_skeleton = import("lua/body/skeleton.lua")
local body_shape = import("lua/body/shape.lua")
-- sews the skin of a body to the head of another model (lua/body/heads.lua), which ends in an open edge under the jaw
local neck = {}
-- how far under the edge the neck is bent to meet it, and takes on its color
local JOIN_REACH, TINT_REACH = 0.045, 0.06
-- how far it goes on behind that edge, up and in, or light comes through between the two
local TUCK_UP, TUCK_IN = 0.004, 0.002
local WHITE = {1, 1, 1}

local function smoothstep(from, to, x)
	local t = math.max(math.min((x - from) / (to - from), 1), 0)
	return t * t * (3 - 2 * t)
end

local function to_vec(p)
	return Vec3(p.x, p.y, p.z)
end

-- a vertex of a layout: a place between the points a and b of the body
local function mix_vertices(a, b, t)
	return {
		a = a.a,
		b = b.a,
		t = t,
		position = a.position + (b.position - a.position) * t,
		u = a.u + (b.u - a.u) * t,
		v = a.v + (b.v - a.v) * t,
	}
end

local function by_weight(a, b)
	return a[2] > b[2]
end

-- the four that count the most
local function limit_weights(weights)
	local out, total = {}, 0

	for bone, weight in pairs(weights) do
		out[#out + 1] = {bone, weight}
	end

	table.sort(out, by_weight)

	for i = #out, 5, -1 do
		out[i] = nil
	end

	for _, entry in ipairs(out) do
		total = total + entry[2]
	end

	for _, entry in ipairs(out) do
		entry[2] = entry[2] / total
	end

	return out
end

local function mix_weights(a, b, t)
	local weights = {}

	for _, entry in ipairs(a) do
		weights[entry[1]] = entry[2] * (1 - t)
	end

	for _, entry in ipairs(b) do
		weights[entry[1]] = (weights[entry[1]] or 0) + entry[2] * t
	end

	return limit_weights(weights)
end

-- the part of faces where distance(p) is above 0, and the new vertices on the cut
local function split(faces, distance)
	local cuts, distances, fresh = {}, {}, {}

	local function get_distance(vertex)
		distances[vertex] = distances[vertex] or distance(vertex.position)
		return distances[vertex]
	end

	-- both faces at an edge get the same vertex
	local function cut(a, b)
		if cuts[b] and cuts[b][a] then return cuts[b][a] end

		cuts[a] = cuts[a] or {}

		if not cuts[a][b] then
			local from, to = get_distance(a), get_distance(b)
			cuts[a][b] = mix_vertices(a, b, from / (from - to))
			fresh[#fresh + 1] = cuts[a][b]
		end

		return cuts[a][b]
	end

	local kept = {}

	for _, face in ipairs(faces) do
		local inside = {}

		for i, vertex in ipairs(face) do
			local other = face[i % #face + 1]
			local is_inside = get_distance(vertex) > 0

			if is_inside then table.insert(inside, vertex) end

			if is_inside ~= (get_distance(other) > 0) then
				table.insert(inside, cut(vertex, other))
			end
		end

		if inside[3] then kept[#kept + 1] = inside end
	end

	return kept, fresh
end

-- a vertex on a shape (figure.lua), before anything is done to it
local function get_place(vertex, shape, sunk)
	local positions, normals = shape.positions, shape.normals
	local p, n = to_vec(positions[vertex.a]), to_vec(normals[vertex.a])
	local sink = sunk and sunk[vertex.a]

	if sink then p = p - n * sink end

	if vertex.b then
		p = p + (to_vec(positions[vertex.b]) - p) * vertex.t
		n = n + (to_vec(normals[vertex.b]) - n) * vertex.t
	end

	return p, n
end

-- faces are lists of vertices {a = the point, position, u, v}, and end at the edge of a head (heads.Get) after this. The vertices there have edge, which is where they go
-- whoever it is. Returns what Build takes
function neck.Join(faces, head)
	local function get_depth(p)
		return p.y < head.Low - TINT_REACH and 1 or head:GetPlace(p.x, p.z).position[2] - p.y
	end

	local kept, vertices = split(faces, get_depth)

	for _, vertex in ipairs(vertices) do
		local p = vertex.position
		vertex.edge, vertex.angle = head:GetPlace(p.x, p.z), head:GetAngle(p.x, p.z)
	end

	table.sort(vertices, function(a, b)
		return a.angle < b.angle
	end)

	local near, tucked, strips = {}, {}, {}

	local function tuck(vertex)
		if not tucked[vertex] then
			local at, out = vertex.edge.position, vertex.edge.normal
			tucked[vertex] = {
				a = vertex.a,
				edge = {
					position = {
						at[1] - out[1] * TUCK_IN,
						at[2] - out[2] * TUCK_IN + TUCK_UP,
						at[3] - out[3] * TUCK_IN,
					},
					normal = out,
					tint = vertex.edge.tint,
				},
				u = vertex.u,
				v = vertex.v,
			}
		end

		return tucked[vertex]
	end

	-- the two vertices of the cut that are left and right above it, and how far it is from the first to the second
	local function follow(vertex)
		local depth = get_depth(vertex.position)

		if depth >= TINT_REACH then return false end

		local angle = head:GetAngle(vertex.position.x, vertex.position.z)
		local a, b = vertices[#vertices], vertices[1]

		for i = 2, #vertices do
			if angle >= vertices[i - 1].angle and angle < vertices[i].angle then
				a, b = vertices[i - 1], vertices[i]

				break
			end
		end

		local way = (b.angle - a.angle) % (math.pi * 2)
		return {
			a = a,
			b = b,
			t = way > 0 and ((angle - a.angle) % (math.pi * 2)) / way or 0,
			share = smoothstep(JOIN_REACH, 0, depth),
			tint = smoothstep(TINT_REACH, 0, depth),
		}
	end

	for i, face in ipairs(kept) do
		local first, out = 1, {}

		for k, vertex in ipairs(face) do
			local other = face[k % #face + 1]
			out[#out + 1] = vertex

			if vertex.edge and other.edge then
				local from, to = vertex.position, other.position
				local corners = head:GetBetween(from.x, from.z, to.x, to.z)

				for n, corner in ipairs(corners) do
					local t = n / (#corners + 1)
					out[#out + 1] = {
						a = vertex.a,
						edge = corner,
						u = vertex.u + (other.u - vertex.u) * t,
						v = vertex.v + (other.v - vertex.v) * t,
					}
				end
			elseif not vertex.edge then
				first = #out

				if near[vertex] == nil then near[vertex] = follow(vertex) end
			end
		end

		-- its triangles start at a corner that is not on the edge
		kept[i] = {}

		for k = 1, #out do
			local vertex, other = out[(first + k - 2) % #out + 1], out[(first + k - 1) % #out + 1]
			kept[i][k] = vertex

			if vertex.edge and other.edge then
				strips[#strips + 1] = {other, vertex, tuck(vertex), tuck(other)}
			end
		end
	end

	table.add(kept, strips)
	local bones, indices = {}, body_skeleton.GetIndices()

	for bone, weight in pairs(head.Bones) do
		bones[#bones + 1] = {indices[bone], weight}
	end

	return {faces = kept, vertices = vertices, near = near, bones = bones, body = head.Body}
end

-- how far the neck of a shape is from the edge of the head, at each vertex of the cut: {[vertex] = {the way, that of the normal}}
local function get_gaps(joint, shape)
	local ours, theirs = body_shape.Get(shape.body).Joints.head, body_shape.Get(joint.body).Joints.head
	-- the head goes with the bones of who wears it
	local shift = Vec3(unpack(ours)) - Vec3(unpack(theirs))
	local gaps = {}

	for _, vertex in ipairs(joint.vertices) do
		local p, n = get_place(vertex, shape)
		gaps[vertex] = {
			Vec3(unpack(vertex.edge.position)) + shift - p,
			Vec3(unpack(vertex.edge.normal)) - n,
		}
	end

	return gaps, shift
end

-- returns a function for where the vertices of a mesh are on a shape: position, normal, tint
local function get_placer(joint, shape, sunk)
	local gaps, shift = get_gaps(joint, shape)
	return function(vertex)
		local p, n = get_place(vertex, shape, sunk)
		local near, tint = joint.near[vertex], WHITE

		if vertex.edge then
			p = Vec3(unpack(vertex.edge.position)) + shift
			n = Vec3(unpack(vertex.edge.normal))
			tint = vertex.edge.tint
		elseif near then
			local a, b, from, to = gaps[near.a], gaps[near.b], near.a.edge.tint, near.b.edge.tint
			p = p + (a[1] + (b[1] - a[1]) * near.t) * near.share
			n = n + (a[2] + (b[2] - a[2]) * near.t) * near.share
			tint = {}

			for i = 1, 3 do
				tint[i] = 1 + (from[i] + (to[i] - from[i]) * near.t - 1) * near.tint
			end
		end

		return p * body_shape.Scale, n, tint
	end
end

-- the mesh of what Join returned on a shape, sunk has how far some of its points are pushed in. The second is a function that moves its vertices to where
-- they are after the shape was changed (figure.Update)
function neck.Build(joint, shape, sunk)
	local builder, ids, order = MeshBuilder.New(), {}, {}
	local skins = shape.skins
	local place = get_placer(joint, shape, sunk)

	local function add(vertex)
		if ids[vertex] then return ids[vertex] end

		local p, n, tint = place(vertex)
		builder:SetColor(tint[1], tint[2], tint[3])
		ids[vertex] = builder:Vertex(p.x, p.y, p.z, n.x, n.y, n.z, vertex.u, vertex.v)
		order[#order + 1] = vertex
		return ids[vertex]
	end

	for _, face in ipairs(joint.faces) do
		for i = 3, #face do
			builder:Triangle(add(face[1]), add(face[i - 1]), add(face[i]))
		end
	end

	local bone_indices = ffi.new("uint8_t[?]", #order * 4)
	local bone_weights = ffi.new("float[?]", #order * 4)

	for i, vertex in ipairs(order) do
		local weights = skins[vertex.a]

		if vertex.edge then
			weights = joint.bones
		elseif vertex.b then
			weights = mix_weights(skins[vertex.a], skins[vertex.b], vertex.t)
		elseif joint.near[vertex] then
			weights = mix_weights(weights, joint.bones, joint.near[vertex].share)
		end

		for slot, entry in ipairs(weights) do
			bone_indices[(i - 1) * 4 + slot - 1] = entry[1]
			bone_weights[(i - 1) * 4 + slot - 1] = entry[2]
		end
	end

	local polygon = builder:Build{static = true, name = "person_skin"}
	polygon.Skin = {BoneIndices = bone_indices, BoneWeights = bone_weights, Flexes = {}}
	return polygon,
	function()
		local place, vertices = get_placer(joint, shape, sunk), polygon.packed.vertices

		for i, vertex in ipairs(order) do
			local p, n = place(vertex)
			local length = n:GetLength()
			local to = vertices[i - 1]
			to.position[0], to.position[1], to.position[2] = p.x, p.y, p.z

			if length > 0 then
				to.normal[0], to.normal[1], to.normal[2] = n.x / length, n.y / length, n.z / length
			end
		end
	end
end

return neck
