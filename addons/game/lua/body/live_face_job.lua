local ffi = require("ffi")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local body_shape = import("lua/body/shape.lua")
local body_skeleton = import("lua/body/skeleton.lua")
local bodies = import("lua/body/bodies.lua")
local body_face = import("lua/body/face.lua")
local dressing = import("lua/body/dressing.lua")
local heads = import("lua/body/heads.lua")
local makehuman = import("lua/body/makehuman.lua")
local head_forms = import("lua/body/head_forms.lua")
local head_reshape = import("lua/body/head_reshape.lua")
local teeth = import("lua/body/teeth.lua")
local face_shapes = import("lua/body/face_shapes.lua")
local eyebrows = import("lua/hair/eyebrows.lua")
local eyelashes = import("lua/hair/eyelashes.lua")
-- the side of live_face.lua on its thread: moves the vertices of a model that is there to where they are on another face or body. What moves is
-- the vertices of makehuman, and those of the meshes go along with the ones closest to them. Clothes are moved as when the model is made
local live_face_job = {}
local STRIDE = vertex_layout.CoreStride
local WORDS = STRIDE / 4
local POSITION = vertex_layout.Get("position").group_float_offset
local NORMAL = vertex_layout.Get("normal").group_float_offset
-- how many vertices one of a mesh follows, and how large the cells are that they are looked up in, in meters
local NEAR, CELL = 4, 0.012
-- which vertices of makehuman a mesh follows, by its name
local FOLLOWS = {
	makehuman_skin = "body",
	makehuman_head = "body",
	makehuman_teeth = "mouth",
	makehuman_tongue = "mouth",
	makehuman_eyes = "eyes",
	eyelashes = "body",
	eyebrows = "body",
	eyebrow_paint = "body",
	beard = "body",
	eye_edge = "body",
}
-- what those follow is the same on every face, as it is where they are. Hairs are not at the same places on each
local STAYS = {
	makehuman_skin = true,
	makehuman_head = true,
	makehuman_teeth = true,
	makehuman_tongue = true,
	makehuman_eyes = true,
}
-- hair is fitted to the skull this far above the eyes, where there are no ears
local ABOVE_EARS = 0.045
-- the vertices of the head, as far as eyebrows.Place needs them
local HeadVertices = ffi.typeof("struct { float position[3]; float normal[3]; }[?]")
local state
-- what the vertices of those that stay follow: {key, parts by their index}
local followed

-- all that the brows of a build are made by, as a string
local function get_brows_key(build)
	local values = {build.body}

	for _, info in ipairs(face_shapes.Sliders) do
		if info.is_hair and info.part == "brows" then
			values[#values + 1] = face_shapes.Get(build, info.key)
		end
	end

	return table.concat(values, " ")
end

-- all of a build but its face, as a string
local function get_body_key(build)
	return table.serialize_sorted(face_shapes.Remove(build))
end

local function get_key(x, y, z)
	return (x + 512) * 1048576 + (y + 512) * 1024 + z + 512
end

-- the cells of points from first to last - 1 that are above low
local function make_grid(points, first, last, low)
	local cells = {}

	for i = first, last - 1 do
		local x, y, z = points[i * 3], points[i * 3 + 1], points[i * 3 + 2]

		if y > low then
			local key = get_key(math.floor(x / CELL), math.floor(y / CELL), math.floor(z / CELL))
			cells[key] = cells[key] or {}
			table.insert(cells[key], i)
		end
	end

	return cells
end

-- the closest so far, 0 to NEAR - 1
local found, distances = ffi.new("int32_t[?]", NEAR), ffi.new("double[?]", NEAR)

-- writes the vertices next to a place and how much each counts, which is nothing if there are none. Returns true if it is on one of them
local function find(points, cells, x, y, z, ids, shares, at)
	local cx, cy, cz = math.floor(x / CELL), math.floor(y / CELL), math.floor(z / CELL)
	local count = 0

	for reach = 1, 2 do
		for ix = cx - reach, cx + reach do
			for iy = cy - reach, cy + reach do
				for iz = cz - reach, cz + reach do
					local cell = cells[get_key(ix, iy, iz)]

					for k = 1, cell and #cell or 0 do
						local i = cell[k]
						local dx, dy, dz = points[i * 3] - x, points[i * 3 + 1] - y, points[i * 3 + 2] - z
						local distance = dx * dx + dy * dy + dz * dz

						if count < NEAR or distance < distances[NEAR - 1] then
							local slot = math.min(count, NEAR - 1)
							count = math.min(count + 1, NEAR)

							while slot > 0 and distances[slot - 1] > distance do
								found[slot], distances[slot] = found[slot - 1], distances[slot - 1]
								slot = slot - 1
							end

							found[slot], distances[slot] = i, distance
						end
					end
				end
			end
		end

		if count > 0 then break end
	end

	if count == 0 then return end

	-- on one of them
	if distances[0] < 1e-9 then
		ids[at], shares[at] = found[0], 1
		return true
	end

	local sum = 0

	for k = 0, count - 1 do
		sum = sum + 1 / (distances[k] + 1e-7)
	end

	for k = 0, count - 1 do
		ids[at + k], shares[at + k] = found[k], 1 / (distances[k] + 1e-7) / sum
	end
end

-- how far a vertex can be from where it is looked for, in meters
local SAME = 0.00002

-- the vertices that are between others, by where they are: head has those of head_forms.lua and mouth those of teeth.lua, as
-- {[key] = {{x, y, z, vertex}, ...}}
local function get_between(source, shape)
	local layout = makehuman.GetLayout(source, shape, {})
	local _, places = head_forms.Refine(
		layout.head,
		function(vertex)
			return shape.positions[vertex.a], shape.normals[vertex.a]
		end,
		shape.placement.build
	)
	local head, mouth = {}, {}

	for _, corners in ipairs(layout.teeth) do
		for _, vertex in ipairs(corners) do
			places[vertex] = places[vertex] or {teeth.GetPlace(vertex, shape.positions)}
		end
	end

	for vertex, place in pairs(places) do
		-- the fold of a lid moves some that are of makehuman
		if vertex.mix or place[3] then
			local out = vertex.shares and mouth or head
			local p = place[1]
			local key = get_key(math.floor(p.x / CELL), math.floor(p.y / CELL), math.floor(p.z / CELL))
			out[key] = out[key] or {}
			table.insert(out[key], {p.x, p.y, p.z, vertex})
		end
	end

	return {head = head, mouth = mouth}
end

-- writes the vertices that one is between, and returns true if there is one at that place
local function find_between(between, x, y, z, ids, shares, at)
	for ix = math.floor((x - SAME) / CELL), math.floor((x + SAME) / CELL) do
		for iy = math.floor((y - SAME) / CELL), math.floor((y + SAME) / CELL) do
			for iz = math.floor((z - SAME) / CELL), math.floor((z + SAME) / CELL) do
				for _, entry in ipairs(between[get_key(ix, iy, iz)] or {}) do
					if
						math.abs(entry[1] - x) < SAME and
						math.abs(entry[2] - y) < SAME and
						math.abs(entry[3] - z) < SAME
					then
						local mix, parts = entry[4].mix or {entry[4]}, entry[4].shares or entry[4].parts

						for k, vertex in ipairs(mix) do
							ids[at + k - 1], shares[at + k - 1] = vertex.a, parts and parts[k] or 1 / #mix
						end

						return true
					end
				end
			end
		end
	end

	return false
end

-- the vertices of a list of faces, four for each
local function get_normals(corners, count, points, out)
	ffi.fill(out, ffi.sizeof(out))

	for k = 0, count - 1, 4 do
		local a, b, c, d = corners[k] * 3, corners[k + 1] * 3, corners[k + 2] * 3, corners[k + 3] * 3
		local ux, uy, uz = points[c] - points[a], points[c + 1] - points[a + 1], points[c + 2] - points[a + 2]
		local vx, vy, vz = points[d] - points[b], points[d + 1] - points[b + 1], points[d + 2] - points[b + 2]
		local x, y, z = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx

		for j = 0, 3 do
			local at = corners[k + j] * 3
			out[at], out[at + 1], out[at + 2] = out[at] + x, out[at + 1] + y, out[at + 2] + z
		end
	end

	for k = 0, count - 1 do
		local at = corners[k] * 3
		local x, y, z = out[at], out[at + 1], out[at + 2]
		local length = math.sqrt(x * x + y * y + z * z)

		if length > 0 then
			out[at], out[at + 1], out[at + 2] = x / length, y / length, z / length
		end
	end
end

-- what the sliders of the face add to the vertices of the body and of the mouth, in what the file is in
local function add_shape(self, build)
	ffi.fill(self.body_values, ffi.sizeof(self.body_values))
	ffi.fill(self.mouth_values, ffi.sizeof(self.mouth_values))
	body_face.AddShape(self.source.face, build, self.weights, self.body_values)
	body_face.AddShape(self.source.face, build, self.weights, self.mouth_values, true)
end

local function get_offsets(self, build, out)
	local header = self.source.face.header
	local first, mouth, stride, scale = header.body_vertices, header.vertices, header.body_points, self.scale
	add_shape(self, build)
	local values = self.body_values

	for i = 0, first - 1 do
		out[i * 3] = values[stride * 2 + i] * scale
		out[i * 3 + 1] = values[stride + i] * scale
		out[i * 3 + 2] = -values[i] * scale
	end

	for i, height in pairs(head_forms.GetHeights(makehuman.GetFacePlaces(self.source), build)) do
		if i < first then
			local normal = self.form_normals[i]
			out[i * 3] = out[i * 3] + normal.x * height
			out[i * 3 + 1] = out[i * 3 + 1] + normal.y * height
			out[i * 3 + 2] = out[i * 3 + 2] + normal.z * height
		end
	end

	values = self.mouth_values

	for i = 0, mouth - 1 do
		local at = (first + i) * 3
		out[at] = values[mouth * 2 + i] * scale
		out[at + 1] = values[mouth + i] * scale
		out[at + 2] = -values[i] * scale
	end
end

-- the middle of a ball and how far its surface is
local function get_ball(points, eye)
	local low, high = {math.huge, math.huge, math.huge}, {-math.huge, -math.huge, -math.huge}

	for i = eye.first, eye.last do
		for axis = 1, 3 do
			local value = points[i * 3 + axis - 1]
			low[axis], high[axis] = math.min(low[axis], value), math.max(high[axis], value)
		end
	end

	local x, y, z = (low[1] + high[1]) / 2, (low[2] + high[2]) / 2, (low[3] + high[3]) / 2
	local reach = 0

	for i = eye.first, eye.last do
		local dx, dy, dz = points[i * 3] - x, points[i * 3 + 1] - y, points[i * 3 + 2] - z
		reach = math.max(reach, math.sqrt(dx * dx + dy * dy + dz * dz))
	end

	return x, y, z, reach
end

-- how large the skull is, for the axes of the hair on it (skull.lua): from side to side, up and back
local function get_skull(self, points)
	local low = {math.huge, 0, math.huge}
	local high = {-math.huge, -math.huge, -math.huge}
	local _, eye_y = get_ball(points, self.eyes[1])
	low[2] = eye_y

	for _, i in ipairs(self.skull) do
		local x, y, z = points[i * 3], points[i * 3 + 1], points[i * 3 + 2]
		low[1], high[1] = math.min(low[1], z), math.max(high[1], z)
		low[3], high[3] = math.min(low[3], -x), math.max(high[3], -x)
		high[2] = math.max(high[2], y)
	end

	return low, high
end

-- the vertices of a list of Vec3 from 0
local function to_array(list, count)
	local out = ffi.new("double[?]", count * 3)

	for i = 0, count - 1 do
		local v = list[i]

		if v then out[i * 3], out[i * 3 + 1], out[i * 3 + 2] = v.x, v.y, v.z end
	end

	return out
end

-- how far one vertex of a part and its normal go along with those that it follows. balls are how far the eyes go, see move
local function get_shift(part, i, points, moved, before, after, balls)
	local x, y, z, nx, ny, nz = 0, 0, 0, 0, 0, 0
	local id = part.ids[i * NEAR]

	if id < -1 then
		local by, scale = balls[-1 - id], body_shape.Scale
		local p, larger, middle = part.vertices[i].position, by[4], by[5]
		x = by[1] + (p[0] / scale - middle.x) * larger
		y = by[2] + (p[1] / scale - middle.y) * larger
		z = by[3] + (p[2] / scale - middle.z) * larger
	elseif id >= 0 then
		for k = i * NEAR, i * NEAR + NEAR - 1 do
			id = part.ids[k]

			if id < 0 then break end

			local share = part.shares[k]
			id = id * 3
			x = x + (moved[id] - points[id]) * share
			y = y + (moved[id + 1] - points[id + 1]) * share
			z = z + (moved[id + 2] - points[id + 2]) * share
			nx = nx + (after[id] - before[id]) * share
			ny = ny + (after[id + 1] - before[id + 1]) * share
			nz = nz + (after[id + 2] - before[id + 2]) * share
		end
	end

	if part.is_stiff then nx, ny, nz = 0, 0, 0 end

	return x, y, z, nx, ny, nz
end

-- the same model on the body of another build, with the face it was made with, for move
local function get_body(self, build)
	local key = get_body_key(build)

	if key == self.body_key then return self end

	if self.other_body and self.other_body.body_key == key then
		return self.other_body
	end

	local out = {}

	for name, value in pairs(self) do
		out[name] = value
	end

	local total, scale = self.total, body_shape.Scale
	out.build = face_shapes.Remove(build)

	for name, value in pairs(self.build) do
		if out.build[name] == nil and face_shapes.Remove{[name] = value}[name] == nil then
			out.build[name] = value
		end
	end

	local shape = makehuman.GetShape(self.source, out.build, true)
	out.body_key, out.shape, out.clothes, out.other_body, out.tried = key, shape, nil, nil, nil
	out.form_normals, out.weights, out.scale = shape.normals, shape.placement.weights, shape.placement.scale
	out.eyes, out.before = shape.eyes, shape.before
	out.points, out.shape_normals = to_array(shape.positions, total), to_array(shape.normals, total)
	out.offsets, out.normals = ffi.new("double[?]", total * 3), ffi.new("double[?]", total * 3)
	get_offsets(out, out.build, out.offsets)
	get_normals(out.corners, out.corner_count, out.points, out.normals)
	local balls = {}

	for index, eye in ipairs(shape.eyes) do
		local old = self.eyes[index]
		local a, b = eye.position, old.position
		balls[index] = {a.x - b.x, a.y - b.y, a.z - b.z, eye.reach / old.reach - 1, b}
	end

	out.parts = {}

	for index, part in ipairs(self.parts) do
		local copy = {}

		for name, value in pairs(part) do
			copy[name] = value
		end

		local vertices = vertex_layout.ArrayType(part.count)
		ffi.copy(vertices, part.vertices, part.count * vertex_layout.Stride)

		for i = 0, part.count - 1 do
			local x, y, z, nx, ny, nz = get_shift(part, i, self.points, out.points, self.shape_normals, out.shape_normals, balls)
			local p, n = vertices[i].position, vertices[i].normal
			p[0], p[1], p[2] = p[0] + x * scale, p[1] + y * scale, p[2] + z * scale
			nx, ny, nz = n[0] + nx, n[1] + ny, n[2] + nz
			local length = math.sqrt(nx * nx + ny * ny + nz * nz)

			if length > 0 then n[0], n[1], n[2] = nx / length, ny / length, nz / length end
		end

		copy.vertices, copy.core = vertices, vertex_layout.Split(vertices, part.count)
		out.parts[index] = copy
	end

	self.other_body = out
	return out
end

-- the clothes on the body of get_body, {index, count, core} for each, and worn for what hangs from them (dressing.GetClothesMover)
local function get_clothes(first, self, data)
	if self.clothes then return self.clothes end

	if not first.move_clothes then
		first.clothes_count, first.move_clothes = dressing.GetClothesMover(dressing.Resolve(data))
	end

	self.shape = self.shape or makehuman.GetShape(self.source, self.build, true)
	local skins = {}

	for _, part in ipairs(self.parts) do
		if part.is_solid then
			skins[#skins + 1] = {
				packed = {vertices = part.vertices, vertex_count = part.count},
				Skin = part.skin,
			}
		end
	end

	local meshes, worn = first.move_clothes(self.build, self.shape, skins)
	self.clothes = {worn = worn}

	for i, mesh in pairs(meshes) do
		local packed = mesh.packed
		table.insert(
			self.clothes,
			{
				index = first.part_count - first.clothes_count + i,
				count = packed.vertex_count,
				core = vertex_layout.Split(packed.vertices, packed.vertex_count),
			}
		)
	end

	return self.clothes
end

-- build is that of the model
local function start(input)
	local body = import("lua/body/body.lua")

	if body.GetVersion(input.generator) ~= input.version then return nil end

	local source = bodies.GetSource()
	local build = dressing.GetBuild(input.build)
	local shape = makehuman.GetShape(source, build, true)
	local header = source.face.header
	local total = header.body_vertices + header.vertices
	local self = {
		key = input.key,
		build = build,
		body_key = get_body_key(build),
		lashes = dressing.GetLashes(build),
		source = source,
		form_normals = shape.normals,
		weights = shape.placement.weights,
		scale = shape.placement.scale,
		eyes = shape.eyes,
		-- without what head_reshape.lua does to it
		before = shape.before,
		reshape = head_reshape.GetPlan(
			source,
			shape.skins,
			body_skeleton.GetIndices().Head1,
			makehuman.GetFacePlaces(source)
		),
		total = total,
		points = to_array(shape.positions, total),
		shape_normals = to_array(shape.normals, total),
		moved = ffi.new("double[?]", total * 3),
		normals = ffi.new("double[?]", total * 3),
		moved_normals = ffi.new("double[?]", total * 3),
		offsets = ffi.new("double[?]", total * 3),
		other = ffi.new("double[?]", total * 3),
		body_values = ffi.new("double[?]", header.body_points * 3),
		mouth_values = ffi.new("double[?]", header.vertices * 3),
		parts = {},
		skull = {},
	}
	get_offsets(self, build, self.offsets)
	-- the faces with a vertex that some slider moves, the others never change
	local is_moved = {}

	for _, face_shape in ipairs(source.face.face_shapes) do
		for k = 0, face_shape.count - 1 do
			local i = face_shape.points[k]

			if i < total then is_moved[i] = true end
		end
	end

	-- and those that the size of the head moves
	for _, entry in ipairs(self.reshape.heads) do
		is_moved[entry[1]] = true
	end

	local corners = {}

	local function add_faces(faces, first, last, offset)
		for k = first, last - 1, 4 do
			local a, b, c, d = faces[k] + offset, faces[k + 1] + offset, faces[k + 2] + offset, faces[k + 3] + offset

			if is_moved[a] or is_moved[b] or is_moved[c] or is_moved[d] then
				table.add(corners, {a, b, c, d})
			end
		end
	end

	add_faces(source.faces, 0, source.header.faces.body * 4, 0)
	add_faces(source.face.faces, 0, ffi.sizeof(source.face.faces) / 2, header.body_vertices)
	self.corner_count = #corners
	self.corners = ffi.new("int32_t[?]", #corners + 1, corners)
	get_normals(self.corners, self.corner_count, self.points, self.normals)
	-- without what is only there to be measured
	local first_ball = math.min(self.eyes[1].first, self.eyes[2].first)
	local body_vertices = 0

	for k = 0, source.header.faces.body * 4 - 1 do
		body_vertices = math.max(body_vertices, source.faces[k] + 1)
	end

	assert(body_vertices <= first_ball, "the balls of the eyes are not after the body")
	local grids = {
		body = make_grid(self.points, 0, body_vertices, -math.huge),
		mouth = make_grid(self.points, header.body_vertices, total, -math.huge),
	}
	-- where the skin is that is pushed in below clothes
	local sunk = ffi.new("double[?]", body_vertices * 3)

	for o = 0, body_vertices * 3 - 1 do
		sunk[o] = self.points[o] - self.shape_normals[o] * dressing.Sink
	end

	local sunk_grid = make_grid(sunk, 0, body_vertices, -math.huge)
	local _, eye_y = get_ball(self.points, self.eyes[1])

	for i = 0, body_vertices - 1 do
		if self.points[i * 3 + 1] > eye_y + ABOVE_EARS then
			table.insert(self.skull, i)
		end
	end

	self.skull_low, self.skull_high = get_skull(self, self.points)
	local size, between = 0, nil
	local known = followed and followed.key == input.same and followed.parts or {}
	followed = {key = input.same, parts = {}}
	-- one that somebody is still changing is not on the disk, and does not have to be
	local built = body.Build(input.generator, input.config, true)
	self.part_count = #built

	-- a head without a body is somewhere else, and is moved as if it was on one
	if body.generators[input.generator].is_head then
		local origin = dressing.GetHeadOrigin(build.body)
		self.origin = origin

		for _, part in ipairs(built) do
			local packed = part.mesh.packed

			for i = 0, packed.vertex_count - 1 do
				local p = packed.vertices[i].position
				p[0], p[1], p[2] = p[0] + origin.x, p[1] + origin.y, p[2] + origin.z
			end
		end
	end

	for index, part in ipairs(built) do
		local follows = FOLLOWS[part.mesh:GetName()]

		if follows then
			local is_teeth = part.mesh:GetName() == "makehuman_teeth"
			local is_head = is_teeth or part.mesh:GetName() == "makehuman_head"
			local packed = part.mesh.packed
			local count = packed.vertex_count
			local ids, shares
			local same = known[index]

			if same and same.count == count then
				ids, shares = same.ids, same.shares
			else
				if is_head then between = between or get_between(source, shape) end

				ids = ffi.new("int32_t[?]", count * NEAR)
				shares = ffi.new("float[?]", count * NEAR)
				ffi.fill(ids, ffi.sizeof(ids), 0xff)

				for i = 0, count - 1 do
					local p = packed.vertices[i].position
					local x, y, z = p[0] / body_shape.Scale, p[1] / body_shape.Scale, p[2] / body_shape.Scale

					if follows == "eyes" then
						-- a ball goes as a whole
						ids[i * NEAR] = z * self.eyes[1].position.z > 0 and -2 or -3
					elseif
						not (
							is_head and
							find_between(is_teeth and between.mouth or between.head, x, y, z, ids, shares, i * NEAR)
						)
					then
						local at = i * NEAR
						local is_on = part.mesh:GetName() == "makehuman_skin" and
							(
								find(self.points, grids.body, x, y, z, ids, shares, at) or
								find(sunk, sunk_grid, x, y, z, ids, shares, at)
							)

						if not is_on then
							for k = at, at + NEAR - 1 do
								ids[k], shares[k] = -1, 0
							end

							find(self.points, grids[follows], x, y, z, ids, shares, at)
						else
							for k = at + 1, at + NEAR - 1 do
								ids[k] = -1
							end
						end
					end
				end
			end

			if STAYS[part.mesh:GetName()] then
				followed.parts[index] = {count = count, ids = ids, shares = shares}
			end

			-- the finest one is the first
			local is_finest = part.mesh:GetName() == "makehuman_head" and not self.head

			if is_finest then self.head = HeadVertices(count) end

			self.parts[#self.parts + 1] = {
				name = part.mesh:GetName(),
				is_finest = is_finest,
				index = index,
				count = count,
				offset = size,
				ids = ids,
				shares = shares,
				is_stiff = is_teeth,
				-- what cloth can lie on
				is_solid = part.mesh:GetLODLevel() == 0 and
					(
						part.mesh:GetName() == "makehuman_skin" or
						part.mesh:GetName() == "makehuman_head"
					),
				skin = part.mesh.Skin,
				vertices = packed.vertices,
				core = vertex_layout.Split(packed.vertices, count),
			}
			size = size + count * STRIDE
		end
	end

	body.cache = {}
	self.size = size
	return self
end

-- the hairs of the brows are at exact places on the skin. Along with the vertices next to them, it came through where a slider moves it a lot
local function place_brows(self, build, out)
	local key = get_brows_key(build)

	if not self.brows or self.brows.key ~= key then
		self.brows = {key = key, places = dressing.GetBrowPlaces(build)}
	end

	for _, part in ipairs(self.parts) do
		local places = self.brows.places and self.brows.places[part.name]

		if places and self.head and #places.held == part.count then
			local floats = ffi.cast("float *", out + part.offset)
			local words = ffi.cast("uint32_t *", out + part.offset)

			for i = 0, part.count - 1 do
				local position, normal = eyebrows.Place(places, self.head, i + 1)
				local at = i * WORDS
				floats[at + POSITION], floats[at + POSITION + 1], floats[at + POSITION + 2] = position[1], position[2], position[3]
				words[at + NORMAL] = vertex_layout.EncodeNormal(normal[1], normal[2], normal[3])
			end
		end
	end
end

-- they have moved along with the skin, and are now made as long and as bent as they are to be
local function place_lashes(self, build, out)
	local is_same = true

	for _, info in ipairs(face_shapes.Sliders) do
		if
			info.is_hair and
			info.part == "eyes" and
			face_shapes.Get(build, info.key) ~= face_shapes.Get(self.build, info.key)
		then
			is_same = false
		end
	end

	if is_same then return end

	local lashes, count = dressing.GetLashes(build), 0

	for _, lash in ipairs(lashes) do
		count = count + lash.rows * 4
	end

	for _, part in ipairs(self.parts) do
		if part.name == "eyelashes" and part.count == count then
			local floats = ffi.cast("float *", out + part.offset)
			local first = 0

			for i, lash in ipairs(lashes) do
				local old, points = self.lashes[i], {}
				local size = lash.rows * 4

				for k = 1, size do
					local at = (first + k - 1) * WORDS + POSITION
					points[k] = {floats[at], floats[at + 1], floats[at + 2]}
				end

				local vertex = part.vertices[first]
				local eye = self.eyes[vertex.position[2] * self.eyes[1].position.z > 0 and 1 or 2].position
				local scale = body_shape.Scale
				local way = {
					vertex.position[0] - eye.x * scale,
					vertex.position[1] - eye.y * scale,
					vertex.position[2] - eye.z * scale,
				}
				local normal = {vertex.normal[0], vertex.normal[1], vertex.normal[2]}
				eyelashes.Reshape(
					points,
					lash.rows,
					lash.length / old.length,
					lash.curl - old.curl,
					lash.tilt - old.tilt,
					way,
					normal
				)

				for k = 1, size do
					local at = (first + k - 1) * WORDS + POSITION
					floats[at], floats[at + 1], floats[at + 2] = points[k][1], points[k][2], points[k][3]
				end

				first = first + size
			end
		end
	end
end

-- returns the vertices of all parts, with room for more after them
local function move(self, build, more)
	local points, moved, other, offsets = self.points, self.moved, self.other, self.offsets
	local first = self.before
	get_offsets(self, build, other)

	for i = 0, self.total * 3 - 1 do
		moved[i] = first[i] + other[i] - offsets[i]
	end

	if head_reshape.IsNeeded(build) then
		head_reshape.Apply(self.reshape, moved, self.total, build)
	end

	local balls = {}

	for index, eye in ipairs(self.eyes) do
		local x, y, z, reach = get_ball(moved, eye)
		local old = eye.position
		balls[index] = {x - old.x, y - old.y, z - old.z, reach / eye.reach - 1, old}

		-- as face.AddTo does
		for _, i in ipairs(eye.lids.edge.points) do
			local dx, dy, dz = moved[i * 3] - x, moved[i * 3 + 1] - y, moved[i * 3 + 2] - z
			local length = math.sqrt(dx * dx + dy * dy + dz * dz)

			if length < reach then
				local by = reach / length
				moved[i * 3], moved[i * 3 + 1], moved[i * 3 + 2] = x + dx * by, y + dy * by, z + dz * by
			end
		end
	end

	get_normals(self.corners, self.corner_count, moved, self.moved_normals)
	local out = ffi.new("uint8_t[?]", self.size + more)
	local before, after, scale = self.normals, self.moved_normals, body_shape.Scale
	local encode = vertex_layout.EncodeNormal

	for _, part in ipairs(self.parts) do
		local head = part.is_finest and self.head
		ffi.copy(out + part.offset, part.core, part.count * STRIDE)
		local floats = ffi.cast("float *", out + part.offset)
		local words = ffi.cast("uint32_t *", out + part.offset)

		for i = 0, part.count - 1 do
			local x, y, z, nx, ny, nz = get_shift(part, i, points, moved, before, after, balls)

			if head then
				local vertex, to = part.vertices[i], head[i]
				to.position[0], to.position[1], to.position[2] = vertex.position[0] + x * scale, vertex.position[1] + y * scale, vertex.position[2] + z * scale
				to.normal[0], to.normal[1], to.normal[2] = vertex.normal[0] + nx, vertex.normal[1] + ny, vertex.normal[2] + nz
			end

			if x ~= 0 or y ~= 0 or z ~= 0 or nx ~= 0 or ny ~= 0 or nz ~= 0 then
				local at, vertex = i * WORDS, part.vertices[i]
				floats[at + POSITION] = vertex.position[0] + x * scale
				floats[at + POSITION + 1] = vertex.position[1] + y * scale
				floats[at + POSITION + 2] = vertex.position[2] + z * scale
				nx, ny, nz = vertex.normal[0] + nx, vertex.normal[1] + ny, vertex.normal[2] + nz
				local length = math.sqrt(nx * nx + ny * ny + nz * nz)

				if length > 0 then
					words[at + NORMAL] = encode(nx / length, ny / length, nz / length)
				end
			end
		end
	end

	place_brows(self, build, out)
	place_lashes(self, build, out)
	return out
end

-- the hair as it is on the model, made larger along its axes and moved so that it is on the skull as it was
local function fit_hair(self, body)
	local low, high = get_skull(self, self.moved)
	local origin = heads.GetBone(body_skeleton.GetModelBones(body)).position
	origin = {origin[3], origin[2], -origin[1]}
	local size, by = {}, {}

	for axis = 1, 3 do
		size[axis] = (high[axis] - low[axis]) / (self.skull_high[axis] - self.skull_low[axis])
		by[axis] = (
				low[axis] - self.skull_low[axis] * size[axis]
			) * body_shape.Scale + (
				size[axis] - 1
			) * origin[axis]
	end

	return size, by
end

-- those that change the whole head at once, which is not what pulling at one place means
local NOT_PULLED = {
	age = true,
	african = true,
	asian = true,
	head_angle = true,
	head_forms = true,
	head_size = true,
	head_smooth = true,
}
-- how far a slider is moved to see what it does
local TRY = 0.25

-- where the vertices of makehuman are on a build, without what the balls of the eyes do to the lids
local function get_places(self, build)
	local out = ffi.new("double[?]", self.total * 3)
	get_offsets(self, build, self.other)

	for i = 0, self.total * 3 - 1 do
		out[i] = self.before[i] + self.other[i] - self.offsets[i]
	end

	if head_reshape.IsNeeded(build) then
		head_reshape.Apply(self.reshape, out, self.total, build)
	end

	return out
end

-- what each slider of the shape of a face does to the vertices on a build, once for each build: {key, value, low, high, up, down}. The last two are
-- for a value above and below, each can be missing: {ways, most, mean}, how far each vertex goes for 1 in meters, the furthest and all that move on average
local function try_sliders(self, build)
	local key = table.serialize_sorted(build)

	if self.tried and self.tried.key == key then return self.tried end

	local now, tried = get_places(self, build), {key = key}
	local head_count = 0

	for _ in pairs(makehuman.GetFacePlaces(self.source)) do
		head_count = head_count + 1
	end

	local function try(name, value, to)
		if math.abs(to - value) < 0.01 then return end

		local changed = table.copy(build)
		changed[name] = to
		local places, scale = get_places(self, changed), 1 / (to - value)
		local ways, most, sum = ffi.new("float[?]", self.total * 3), 0, 0

		for i = 0, self.total - 1 do
			local o = i * 3
			local x, y, z = places[o] - now[o], places[o + 1] - now[o + 1], places[o + 2] - now[o + 2]
			ways[o], ways[o + 1], ways[o + 2] = x * scale, y * scale, z * scale
			local far = math.sqrt(x * x + y * y + z * z)
			most, sum = math.max(most, far), sum + far
		end

		if most < 1e-6 then return end

		scale = math.abs(scale)
		return {ways = ways, most = most * scale, mean = sum * scale / head_count}
	end

	for _, info in ipairs(face_shapes.Sliders) do
		if
			not (
				info.is_skin or
				info.is_hair or
				info.part == "uneven" or
				NOT_PULLED[info.key]
			)
		then
			local value = build[info.key] or face_shapes.GetDefault(info.key, build.body)
			tried[#tried + 1] = {
				key = info.key,
				value = value,
				low = info.lowest,
				high = 1,
				up = try(info.key, value, math.min(value + TRY, 1)),
				down = try(info.key, value, math.max(value - TRY, info.lowest)),
			}
		end
	end

	self.tried = tried
	return tried
end

-- for some vertices of a part: {key, value, low, high, up, down} for each slider that moves them, where up and down are {ways, most, mean} as
-- above, but with a way {x, y, z} for each of those vertices in the size of the model
local function probe(self, build, index, vertices)
	local part

	for _, other in ipairs(self.parts) do
		if other.index == index then part = other end
	end

	if not part then return {} end

	local scale, out = body_shape.Scale, {}

	local function get(tried)
		if not tried then return end

		local ways, is_moved = {}, false

		for i, vertex in ipairs(vertices) do
			local x, y, z = 0, 0, 0

			for k = vertex * NEAR, vertex * NEAR + NEAR - 1 do
				local id, share = part.ids[k], part.shares[k] * scale

				if id < 0 then break end

				x, y, z = x + tried.ways[id * 3] * share,
				y + tried.ways[id * 3 + 1] * share,
				z + tried.ways[id * 3 + 2] * share
			end

			ways[i] = {x, y, z}
			is_moved = is_moved or x * x + y * y + z * z > 1e-10
		end

		return is_moved and
			{ways = ways, most = tried.most * scale, mean = tried.mean * scale} or
			nil
	end

	for _, slider in ipairs(try_sliders(self, build)) do
		local up, down = get(slider.up), get(slider.down)

		if up or down then
			out[#out + 1] = {
				key = slider.key,
				value = slider.value,
				low = slider.low,
				high = slider.high,
				up = up,
				down = down,
			}
		end
	end

	return out
end

-- input: key, generator, config, version and build are of the model that this starts from, same is the same for all that differ from it
-- only in the sliders of the face and the body, data is the outfit, shown is the build of the model that is seen, and to the one it is to look
-- like. With is_first nobody waits for it. With probe = {index, vertices} nothing is moved, it returns what the sliders do to those of that part
function live_face_job.Run(input)
	if not state or state.key ~= input.key then
		state = nil
		state = start(input)
	end

	if not state then return {is_old = true} end

	-- nothing is moved yet, so there is time for what the brows need the first time
	if input.is_first then dressing.GetBrowPlaces(dressing.GetBuild(input.to)) end

	local build = dressing.GetBuild(input.to)
	local self = get_body(state, build)

	if input.probe then
		return {sliders = probe(self, build, input.probe.index, input.probe.vertices)}
	end

	local clothes, more = {}, 0

	-- on the same body they are where they are
	if
		not state.origin and
		get_body_key(dressing.GetBuild(input.shown)) ~= self.body_key
	then
		clothes = get_clothes(state, self, input.data)

		for _, part in ipairs(clothes) do
			more = more + part.count * STRIDE
		end
	end

	local out = move(self, build, more)
	local parts, origin = {}, state.origin

	if origin then
		local floats = ffi.cast("float *", out)

		for at = POSITION, self.size / 4 - 1, WORDS do
			floats[at], floats[at + 1], floats[at + 2] = floats[at] - origin.x, floats[at + 1] - origin.y, floats[at + 2] - origin.z
		end
	end

	for i, part in ipairs(self.parts) do
		parts[i] = {index = part.index, count = part.count, offset = part.offset}
	end

	local at = self.size

	for _, part in ipairs(clothes) do
		ffi.copy(out + at, part.core, part.count * STRIDE)
		parts[#parts + 1] = {index = part.index, count = part.count, offset = at}
		at = at + part.count * STRIDE
	end

	local size, by = fit_hair(self, input.build.body)
	return {parts = parts, worn = clothes.worn, hair_size = size, hair_offset = by},
	out
end

return live_face_job
