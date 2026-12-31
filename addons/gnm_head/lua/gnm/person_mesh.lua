local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local vertex_math = import("goluwa/render3d/gbuffer/vertex_math.lua")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local eye = import("goluwa/render3d/material/eye.lua")
local body_model = import("lua/gnm/body_model.lua")
local face_flexes = import("lua/gnm/face_flexes.lua")
local figure = import("lua/gnm/figure.lua")
local groom = import("lua/gnm/hair/scalp_groom.lua")
local head_hair = import("lua/gnm/head_hair.lua")
local hair_styles = import("lua/gnm/hair/styles.lua")
local neck = import("lua/gnm/neck.lua")
-- the meshes of a person (figure.lua) on the skeleton of the characters. The layout says which triangles there are, and is made once for an outfit, so everybody with the
-- same has the same vertices somewhere else
local person_mesh = {}
local EYE_RINGS, EYE_SEGMENTS, EYE_ANGLE = 40, 48, math.rad(100)
-- the haircut whose edge the scalp is dark up to, see skin_layers.lua: that is the same for all of them
local SCALP = hair_styles[1]
-- where nothing is on the texture of the body, for the part of the neck that has the texture of the head
local PLAIN_U, PLAIN_V = 992 / 1024, 1 - 480 / 512

-- how dark each point of the skin is below hair
local function get_cover(model, point)
	model.scalp_cover = model.scalp_cover or {}
	model.scalp_cover[point] = model.scalp_cover[point] or groom.GetCover(SCALP, model, point)
	return model.scalp_cover[point]
end

-- the triangles between vertices of the skin from first on, without those between points that are hidden
local function get_part(model, first, count, hidden)
	local numbers, used, indices, index_count = {}, {}, ffi.new("uint16_t[?]", count), 0

	for i = first, first + count - 1, 3 do
		local a, b, c = model.triangles[i], model.triangles[i + 1], model.triangles[i + 2]

		if not (hidden[a] and hidden[b] and hidden[c]) then
			for k = i, i + 2 do
				local vertex = model.indices[k]

				if not numbers[vertex] then
					used[#used + 1] = vertex
					numbers[vertex] = #used - 1
				end

				indices[index_count] = numbers[vertex]
				index_count = index_count + 1
			end
		end
	end

	if index_count == 0 then return end

	-- its size says how large an index is
	local kept = ffi.new("uint16_t[?]", index_count)
	ffi.copy(kept, indices, index_count * 2)
	return {
		used = ffi.new("uint16_t[?]", #used, used),
		count = #used,
		indices = kept,
		index_count = index_count,
	}
end

-- options: hidden has true for the points that something is worn over: the triangles between those are left out. head is one of heads.Get that is there
-- instead of its own, is_head leaves out the body, no_head the head
function person_mesh.GetLayout(body, options)
	local model, hidden = body_model.Get(body), options.hidden or {}
	local head_count = model.head_index_count

	if not options.head then
		return {
			model = model,
			head = not options.no_head and get_part(model, 0, head_count, hidden) or nil,
			skin = not options.is_head and
				get_part(model, head_count, model.index_count - head_count, hidden) or
				nil,
		}
	end

	local positions, vertices, faces = figure.GetTypical(body).positions, {}, {}

	for quad = 0, model.header.quads - 1 do
		local face, is_seen = {}, false
		local is_head = quad * 6 < head_count

		for k = 0, 3 do
			local vertex = model.quads[quad * 4 + k]
			local point = model.corners[vertex]
			is_seen = is_seen or not hidden[point]

			if not vertices[vertex] then
				local p = positions[point]
				vertices[vertex] = {
					a = point,
					position = Vec3(p.x, p.y, p.z),
					u = is_head and PLAIN_U or model.skin_uvs[vertex * 2],
					v = is_head and PLAIN_V or model.skin_uvs[vertex * 2 + 1],
				}
			end

			face[k + 1] = vertices[vertex]
		end

		if is_seen then faces[#faces + 1] = face end
	end

	return {model = model, joint = neck.Join(faces, options.head)}
end

-- vertices are in the meters of a person as the model has them, origin is what is at 0 in the mesh, in the size of the characters
local function new_polygon(vertices, count, indices, index_count, name, skin, scale, origin)
	local placed = vertex_layout.ArrayType(count)
	ffi.copy(placed, vertices, count * vertex_layout.Stride)

	local function turn(v, size)
		v[0], v[1], v[2] = v[2] * size, v[1] * size, -v[0] * size
	end

	for i = 0, count - 1 do
		local vertex = placed[i]
		turn(vertex.position, scale)
		turn(vertex.normal, 1)
		turn(vertex.tangent, 1)

		if origin then
			local p = vertex.position
			p[0], p[1], p[2] = p[0] - origin.x, p[1] - origin.y, p[2] - origin.z
		end
	end

	local polygon = Polygon3D.New()
	polygon:UploadVertexArray(placed, count, indices, index_count, true)
	polygon:SetName(name)
	polygon.Skin = skin
	return polygon
end

-- all of it on the bone of the head
local function get_head_skin(count, bone)
	local bones, weights = ffi.new("uint8_t[?]", count * 4), ffi.new("float[?]", count * 4)

	for i = 0, count - 1 do
		bones[i * 4], weights[i * 4] = bone, 1
	end

	return {BoneIndices = bones, BoneWeights = weights, Flexes = {}}
end

-- options of Build: sunk has how far some of the points are pushed in, eye_bone is the index of the bone of the first eye, build is that of looks.lua for
-- the brows and the lashes, is_still is without what the face can do, origin is that of new_polygon, whose skeleton only has a head (NewHead of lua/body/skeleton.lua)
local function build_skin(part, name, shape, options, bones)
	local model, count = shape.person.model, part.count
	local corners, vertices = ffi.new("uint16_t[?]", count), vertex_math.VertexType(count)
	local sunk = ffi.new("float[?]", count)
	local is_head = name == "head"

	for i = 0, count - 1 do
		local vertex, from = vertices[i], part.used[i]
		corners[i] = model.corners[from]
		sunk[i] = options.sunk and options.sunk[corners[i]] or 0
		vertex.uv[0], vertex.uv[1] = model.skin_uvs[from * 2], model.skin_uvs[from * 2 + 1]
		local color = vertex.vertex_color
		color[0], color[1], color[2], color[3] = 1, 1, 1, 1

		if is_head then color[2] = 1 - get_cover(model, corners[i]) end
	end

	local person = shape.person

	local function fill(vertices)
		local points, normals = person.points, person.normals

		for i = 0, count - 1 do
			local vertex, o, sink = vertices[i], corners[i] * 3, sunk[i]
			vertex.position[0] = points[o] - normals[o] * sink
			vertex.position[1] = points[o + 1] - normals[o + 1] * sink
			vertex.position[2] = points[o + 2] - normals[o + 2] * sink
			vertex.normal[0], vertex.normal[1], vertex.normal[2] = normals[o], normals[o + 1], normals[o + 2]
		end
	end

	fill(vertices)
	vertex_math.BuildTangents(vertices, count, part.indices, part.index_count)
	return {
		id = name,
		fill = fill,
		-- the skin of the neck as well, or a crack opens below the jaw when that moves
		has_face = true,
		vertices = vertices,
		count = count,
		polygon = new_polygon(
			vertices,
			count,
			part.indices,
			part.index_count,
			"person_" .. name,
			options.origin and
				get_head_skin(count, 0) or
				model:GetSkin(corners, count, bones),
			model.Scale,
			options.origin
		),
	}
end

-- of an eyeball: the first is the right one
local function get_radius(person, index)
	return person.points[person.model.radii * 3 + (index == 1 and 1 or 0)]
end

-- both eyeballs, on bones of their own
local function build_eyes(shape, options)
	local person, model = shape.person, shape.person.model
	local balls, count, indices, index_count = {}

	for index = 1, 2 do
		balls[index], count, indices, index_count = eye.BuildSphere(
			vertex_math,
			{origin = {0, 0, 0}, forward = {0, 0, 1}, up = {0, 1, 0}},
			1,
			EYE_RINGS,
			EYE_SEGMENTS,
			EYE_ANGLE,
			1,
			0.5,
			shape.iris,
			true
		)
	end

	local vertices, both = vertex_math.VertexType(count * 2), ffi.new("uint16_t[?]", index_count * 2)
	-- around the middle of each ball, whose radius is 1
	local round = ffi.new("float[?]", count * 6)
	local bones, weights = ffi.new("uint8_t[?]", count * 8), ffi.new("float[?]", count * 8)

	for index, ball in ipairs(balls) do
		local first = (index - 1) * count
		ffi.copy(vertices + first, ball, ffi.sizeof(ball))

		for i = 0, index_count - 1 do
			both[(index - 1) * index_count + i] = indices[i] + first
		end

		for i = first, first + count - 1 do
			local vertex = vertices[i]
			bones[i * 4], weights[i * 4] = options.eye_bone + index - 1, 1
			-- how the shader knows which of them it is
			vertex.uv[0] = vertex.uv[0] + (index - 1) * 2

			for axis = 0, 2 do
				round[i * 3 + axis] = vertex.position[axis]
			end
		end
	end

	local function fill(vertices)
		for i = 0, count * 2 - 1 do
			local index = i < count and 1 or 2
			local o = (index == 1 and model.right_eye or model.left_eye) * 3
			local radius = get_radius(person, index)

			for axis = 0, 2 do
				vertices[i].position[axis] = person.points[o + axis] + round[i * 3 + axis] * radius
			end
		end
	end

	fill(vertices)
	local polygon = new_polygon(
		vertices,
		count * 2,
		both,
		index_count * 2,
		"person_eyes",
		{BoneIndices = bones, BoneWeights = weights, Flexes = {}},
		model.Scale,
		options.origin
	)
	polygon:SetKeepDetail(true)
	return {
		id = "eyes",
		polygon = polygon,
		vertices = vertices,
		count = count * 2,
		fill = fill,
	}
end

local function build_mouth(shape, options, bone)
	local person, model, info = shape.person, shape.person.model, shape.person.model.mouth
	local count = info.count * 4
	local vertices, indices = vertex_math.VertexType(count), ffi.new("uint16_t[?]", info.index_count)
	local front = -math.huge

	for i = 0, count - 1 do
		front = math.max(front, model.mean[info.quads[i] * 3 + 2])
	end

	for i = 0, count - 1 do
		vertices[i].uv[0] = info.kinds[math.floor(i / 4)]
		vertices[i].uv[1] = (front - model.mean[info.quads[i] * 3 + 2]) * 1000
		local color = vertices[i].vertex_color
		color[0], color[1], color[2], color[3] = 1, 1, 1, 1
	end

	for quad = 0, info.count - 1 do
		for i, corner in ipairs{0, 2, 1, 0, 3, 2} do
			indices[quad * 6 + i - 1] = quad * 4 + corner
		end
	end

	local function fill(vertices)
		for i = 0, count - 1 do
			local o = info.quads[i] * 3

			for axis = 0, 2 do
				vertices[i].position[axis] = person.points[o + axis]
				vertices[i].normal[axis] = person.normals[o + axis]
			end
		end
	end

	fill(vertices)
	vertex_math.BuildTangents(vertices, count, indices, info.index_count)
	return {
		id = "mouth",
		fill = fill,
		has_face = true,
		vertices = vertices,
		count = count,
		polygon = new_polygon(
			vertices,
			count,
			indices,
			info.index_count,
			"person_mouth",
			get_head_skin(count, bone),
			model.Scale,
			options.origin
		),
	}
end

-- moves the vertices of a part of Build to where they are after its shape was changed (figure.Update). The tangents stay
function person_mesh.Move(part, scale, origin)
	-- one that is sewn to the head of another model
	if part.move then return part.move() end

	local from, to = part.vertices, part.polygon.packed.vertices
	local ox, oy, oz = 0, 0, 0

	if origin then ox, oy, oz = origin.x, origin.y, origin.z end

	part.fill(from)

	for i = 0, part.count - 1 do
		local p, n = from[i].position, from[i].normal
		local q, m = to[i].position, to[i].normal
		q[0], q[1], q[2] = p[2] * scale - ox, p[1] * scale - oy, -p[0] * scale - oz
		m[0], m[1], m[2] = n[2], n[1], -n[0]
	end
end

-- lists of {id, polygon, material}, the last only for the hair on the face, whose materials go by its style. What is there besides that is for Move
function person_mesh.Build(layout, shape, options)
	if layout.joint then
		local polygon, move = neck.Build(layout.joint, shape, options.sunk)
		return {{id = "skin", polygon = polygon, move = move}}
	end

	local bones = import("lua/body/skeleton.lua").GetIndices()
	local head_bone = options.origin and 0 or bones.Head1
	local parts = {}

	if layout.skin then
		parts[#parts + 1] = build_skin(layout.skin, "skin", shape, options, bones)
	end

	if not layout.head then return parts end

	parts[#parts + 1] = build_skin(layout.head, "head", shape, options, bones)
	parts[#parts + 1] = build_eyes(shape, options)
	parts[#parts + 1] = build_mouth(shape, options, head_bone)

	if options.build then
		local model = shape.person.model
		local hair = head_hair.New(shape.person, options.build, function(vertices, count, indices, index_count, name)
			return {
				vertices = vertices,
				count = count,
				polygon = new_polygon(
					vertices,
					count,
					indices,
					index_count,
					name,
					get_head_skin(count, head_bone),
					model.Scale,
					options.origin
				),
			}
		end)

		for _, part in ipairs(hair.parts) do
			parts[#parts + 1] = {
				id = part.name,
				fill = part.Fill,
				has_face = true,
				vertices = part.mesh.vertices,
				count = part.mesh.count,
				polygon = part.mesh.polygon,
				material = part.material,
				is_hair = true,
			}
		end
	end

	if options.is_still then return parts end

	local moving = {}

	for _, part in ipairs(parts) do
		if part.has_face then moving[#moving + 1] = part end
	end

	for i, flexes in ipairs(face_flexes.Measure(shape.person, moving, shape.iris)) do
		moving[i].polygon.Skin.Flexes = flexes
	end

	return parts
end

-- the eyes for lua/body/skeleton.lua: where they are and what their lids do. origin is that of Build
function person_mesh.GetEyes(shape, origin)
	local person, model = shape.person, shape.person.model
	local points = person.points
	local ox, oy, oz = 0, 0, 0

	if origin then ox, oy, oz = origin.x, origin.y, origin.z end

	local function get_place(point)
		local o = point * 3
		return {
			points[o + 2] * model.Scale - ox,
			points[o + 1] * model.Scale - oy,
			-points[o] * model.Scale - oz,
		}
	end

	local reach, height = eye.GetCorneaSize(shape.iris)
	local out = {}

	for index, side in ipairs{"R", "L"} do
		local lids = model.lids[index == 1 and 2 or 1]
		local radius = get_radius(person, index) * model.Scale
		local edges = {inner = {}, edge = {}}

		for name, places in pairs(edges) do
			for i, point in ipairs(lids[name]) do
				places[i] = get_place(point)
			end
		end

		out[index] = {
			"eye_" .. index,
			"ValveBiped.Bip01_Head1",
			position = get_place(index == 1 and model.right_eye or model.left_eye),
			radius = radius,
			ball = radius,
			rim = 0,
			cornea = {reach = reach, height = height},
			lids = face_flexes.GetLids(side),
			edges = edges,
		}
	end

	return out
end

return person_mesh
