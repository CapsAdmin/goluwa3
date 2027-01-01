local ffi = require("ffi")
local Vec3 = import("goluwa/structs/vec3.lua")
local triangle_mesh = import("goluwa/physics/triangle_mesh.lua")
local convex_hull = {}

local function copy_vec3(vec)
	return Vec3(vec.x, vec.y, vec.z)
end

local function quantize(value, epsilon)
	local scaled = value / epsilon
	return scaled >= 0 and math.floor(scaled + 0.5) or math.ceil(scaled - 0.5)
end

local function vec3_key(vec, epsilon)
	return quantize(vec.x, epsilon) .. ":" .. quantize(vec.y, epsilon) .. ":" .. quantize(vec.z, epsilon)
end

local function get_vertex_position(vertex)
	if vertex.pos then vertex = vertex.pos end

	return Vec3(vertex.x, vertex.y, vertex.z)
end

local function append_source_points(points, source)
	if not source then return end

	local primitives = source.Primitives

	if primitives then
		for _, primitive in ipairs(primitives) do
			append_source_points(points, primitive and primitive.polygon3d)
		end

		return
	end

	if source.Vertices then
		if source.packed then source:GetVertices() end

		for _, vertex in ipairs(source.Vertices) do
			points[#points + 1] = get_vertex_position(vertex)
		end

		return
	end

	for _, vertex in ipairs(source) do
		points[#points + 1] = get_vertex_position(vertex)
	end
end

local function dedupe_points(points, epsilon)
	local out = {}
	local seen = {}

	for _, point in ipairs(points) do
		local key = vec3_key(point, epsilon)

		if not seen[key] then
			seen[key] = true
			out[#out + 1] = copy_vec3(point)
		end
	end

	return out
end

local function get_plane_basis(normal)
	local tangent

	if math.abs(normal.x) < 0.8 then
		tangent = normal:GetCross(Vec3(1, 0, 0))
	else
		tangent = normal:GetCross(Vec3(0, 1, 0))
	end

	if tangent:GetLength() <= 0.000001 then
		tangent = normal:GetCross(Vec3(0, 0, 1))
	end

	tangent = tangent:GetNormalized()
	local bitangent = normal:GetCross(tangent):GetNormalized()
	return tangent, bitangent
end

local function hull2d_cross(a, b, c)
	return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
end

local function build_convex_hull_2d(points, epsilon)
	if #points <= 2 then return points end

	table.sort(points, function(a, b)
		if a.x == b.x then return a.y < b.y end

		return a.x < b.x
	end)

	local unique = {}
	local seen = {}

	for _, point in ipairs(points) do
		local key = quantize(point.x, epsilon) .. ":" .. quantize(point.y, epsilon)

		if not seen[key] then
			seen[key] = true
			unique[#unique + 1] = point
		end
	end

	if #unique <= 2 then return unique end

	local lower = {}

	for _, point in ipairs(unique) do
		while #lower >= 2 and hull2d_cross(lower[#lower - 1], lower[#lower], point) <= epsilon do
			table.remove(lower)
		end

		lower[#lower + 1] = point
	end

	local upper = {}

	for i = #unique, 1, -1 do
		local point = unique[i]

		while #upper >= 2 and hull2d_cross(upper[#upper - 1], upper[#upper], point) <= epsilon do
			table.remove(upper)
		end

		upper[#upper + 1] = point
	end

	table.remove(lower)
	table.remove(upper)

	for _, point in ipairs(upper) do
		lower[#lower + 1] = point
	end

	return lower
end

local function add_unique_edge(edges, seen, a, b)
	local min_index = math.min(a, b)
	local max_index = math.max(a, b)
	local key = min_index .. ":" .. max_index

	if seen[key] then return end

	seen[key] = true
	edges[#edges + 1] = {a = min_index, b = max_index}
end

local function finalize_convex_hull(points, faces, indices, epsilon)
	if not faces[4] then return nil end

	local used = {}
	local remap = {}
	local hull_points = {}
	local hull_faces = {}
	local hull_indices = {}
	local min_bounds = Vec3(math.huge, math.huge, math.huge)
	local max_bounds = Vec3(-math.huge, -math.huge, -math.huge)
	local edges = {}
	local edge_seen = {}

	for _, face in ipairs(faces) do
		for _, index in ipairs(face.indices) do
			used[index] = true
		end
	end

	for index, point in ipairs(points) do
		if used[index] then
			remap[index] = #hull_points + 1
			hull_points[#hull_points + 1] = point
		end
	end

	for _, face in ipairs(faces) do
		local remapped_indices = {}

		for _, index in ipairs(face.indices) do
			remapped_indices[#remapped_indices + 1] = remap[index]
		end

		hull_faces[#hull_faces + 1] = {
			indices = remapped_indices,
			normal = face.normal,
		}
	end

	for i = 1, #indices do
		hull_indices[i] = remap[indices[i]]
	end

	for _, point in ipairs(hull_points) do
		min_bounds.x = math.min(min_bounds.x, point.x)
		min_bounds.y = math.min(min_bounds.y, point.y)
		min_bounds.z = math.min(min_bounds.z, point.z)
		max_bounds.x = math.max(max_bounds.x, point.x)
		max_bounds.y = math.max(max_bounds.y, point.y)
		max_bounds.z = math.max(max_bounds.z, point.z)
	end

	for _, face in ipairs(hull_faces) do
		for i = 1, #face.indices do
			local a = face.indices[i]
			local b = face.indices[i % #face.indices + 1]
			add_unique_edge(edges, edge_seen, a, b)
		end
	end

	return {
		vertices = hull_points,
		faces = hull_faces,
		indices = hull_indices,
		edges = edges,
		bounds_min = min_bounds,
		bounds_max = max_bounds,
		epsilon = epsilon,
		is_finished = true,
	}
end

local function get_indexed_triangles(vertices, indices)
	local triangles = {}

	for tri_idx = 0, math.floor(#indices / 3) - 1 do
		local base = tri_idx * 3
		local a = get_vertex_position(vertices[indices[base + 1] + 1])
		local b = get_vertex_position(vertices[indices[base + 2] + 1])
		local c = get_vertex_position(vertices[indices[base + 3] + 1])

		if a and b and c then triangles[#triangles + 1] = {a, b, c} end
	end

	return triangles
end

local function append_source_triangles(triangles, source)
	if not source then return end

	local primitives = source.Primitives

	if primitives then
		for _, primitive in ipairs(primitives) do
			append_source_triangles(triangles, primitive and primitive.polygon3d)
		end

		return
	end

	if source.Vertices then
		if source.packed then source:GetVertices() end

		local vertices = source.Vertices
		local indices = source.indices and triangle_mesh.GetPolygonIndexBuffer(source)

		if indices and #indices >= 3 then
			local indexed = get_indexed_triangles(vertices, indices)

			for _, triangle in ipairs(indexed) do
				triangles[#triangles + 1] = triangle
			end

			return
		end

		for i = 1, #vertices, 3 do
			triangles[#triangles + 1] = {
				get_vertex_position(vertices[i]),
				get_vertex_position(vertices[i + 1]),
				get_vertex_position(vertices[i + 2]),
			}
		end

		return
	end

	for i = 1, #source, 3 do
		triangles[#triangles + 1] = {
			get_vertex_position(source[i]),
			get_vertex_position(source[i + 1]),
			get_vertex_position(source[i + 2]),
		}
	end
end

local function copy_hull_vertices(vertices)
	local out = {}

	for i, point in ipairs(vertices or {}) do
		out[i] = copy_vec3(point)
	end

	return out
end

local function build_triangle_components(triangles, epsilon)
	epsilon = epsilon or 0.0001
	local vertex_to_triangles = {}
	local visited = {}

	for tri_index, triangle in ipairs(triangles) do
		for _, point in ipairs(triangle) do
			local key = vec3_key(point, epsilon)
			vertex_to_triangles[key] = vertex_to_triangles[key] or {}
			vertex_to_triangles[key][#vertex_to_triangles[key] + 1] = tri_index
		end
	end

	local components = {}

	for tri_index = 1, #triangles do
		if visited[tri_index] then goto continue_component end

		local queue = {tri_index}
		local queue_index = 1
		visited[tri_index] = true
		local component_points = {}

		while queue_index <= #queue do
			local current = queue[queue_index]
			queue_index = queue_index + 1
			local triangle = triangles[current]

			for _, point in ipairs(triangle) do
				component_points[#component_points + 1] = copy_vec3(point)
				local key = vec3_key(point, epsilon)

				for _, linked in ipairs(vertex_to_triangles[key] or {}) do
					if not visited[linked] then
						visited[linked] = true
						queue[#queue + 1] = linked
					end
				end
			end
		end

		components[#components + 1] = dedupe_points(component_points, epsilon)

		::continue_component::
	end

	return components
end

local function build_faces(points, plane_groups, plane_epsilon, epsilon)
	local faces = {}
	local indices = {}

	for _, group in ipairs(plane_groups) do
		local face_indices = group.vertices
		local face_center = Vec3(0, 0, 0)

		for _, index in ipairs(face_indices) do
			face_center = face_center + points[index]
		end

		if #face_indices >= 3 then
			face_center = face_center / #face_indices
			local tangent, bitangent = get_plane_basis(group.normal)
			local projected = {}

			for _, index in ipairs(face_indices) do
				local point = points[index]
				local relative = point - face_center
				projected[#projected + 1] = {
					x = relative:Dot(tangent),
					y = relative:Dot(bitangent),
					index = index,
				}
			end

			local ordered = build_convex_hull_2d(projected, plane_epsilon)

			if #ordered >= 3 then
				local ordered_indices = {}

				for _, point in ipairs(ordered) do
					ordered_indices[#ordered_indices + 1] = point.index
				end

				faces[#faces + 1] = {
					indices = ordered_indices,
					normal = copy_vec3(group.normal),
				}

				for i = 2, #ordered_indices - 1 do
					indices[#indices + 1] = ordered_indices[1]
					indices[#indices + 1] = ordered_indices[i]
					indices[#indices + 1] = ordered_indices[i + 1]
				end
			end
		end
	end

	return finalize_convex_hull(points, faces, indices, epsilon)
end

local function register_plane(
	points,
	xs,
	ys,
	zs,
	centroid,
	plane_groups,
	plane_group_by_key,
	plane_epsilon,
	i,
	nx,
	ny,
	nz
)
	local normal = Vec3(nx, ny, nz)
	local a = points[i]

	if normal:Dot(centroid - a) > 0 then normal = normal * -1 end

	local plane_distance = normal:Dot(a)
	local key = vec3_key(normal, plane_epsilon) .. ":" .. quantize(plane_distance, plane_epsilon)
	local group = plane_group_by_key[key]

	if not group then
		group = {
			normal = normal,
			distance = plane_distance,
			vertices = {},
			vertex_set = {},
		}
		plane_group_by_key[key] = group
		plane_groups[#plane_groups + 1] = group
	end

	for m = 1, #points do
		if
			not group.vertex_set[m] and
			math.abs(
				xs[m] * group.normal.x + ys[m] * group.normal.y + zs[m] * group.normal.z - group.distance
			) <= plane_epsilon
		then
			group.vertex_set[m] = true
			group.vertices[#group.vertices + 1] = m
		end
	end
end

-- incremental hull, returns a flat list of triangle vertex indices on the hull or nil when the points are flat
local function find_hull_triangles(xs, ys, zs, count, epsilon)
	local i1 = 1

	for i = 2, count do
		if xs[i] < xs[i1] then i1 = i end
	end

	local i2, best = nil, 0

	for i = 1, count do
		local dx, dy, dz = xs[i] - xs[i1], ys[i] - ys[i1], zs[i] - zs[i1]
		local distance = dx * dx + dy * dy + dz * dz

		if distance > best then i2, best = i, distance end
	end

	local best_extent = best

	if not i2 or math.sqrt(best) <= epsilon then return nil end

	local dx, dy, dz = xs[i2] - xs[i1], ys[i2] - ys[i1], zs[i2] - zs[i1]
	local i3
	best = 0

	for i = 1, count do
		local px, py, pz = xs[i] - xs[i1], ys[i] - ys[i1], zs[i] - zs[i1]
		local cx, cy, cz = dy * pz - dz * py, dz * px - dx * pz, dx * py - dy * px
		local area = cx * cx + cy * cy + cz * cz

		if area > best then i3, best = i, area end
	end

	if not i3 or math.sqrt(best) / math.sqrt(dx * dx + dy * dy + dz * dz) <= epsilon then
		return nil
	end

	local px, py, pz = xs[i3] - xs[i1], ys[i3] - ys[i1], zs[i3] - zs[i1]
	local bx, by, bz = dy * pz - dz * py, dz * px - dx * pz, dx * py - dy * px
	local base_length = math.sqrt(bx * bx + by * by + bz * bz)
	bx, by, bz = bx / base_length, by / base_length, bz / base_length
	local i4
	best = 0

	for i = 1, count do
		local distance = math.abs((xs[i] - xs[i1]) * bx + (ys[i] - ys[i1]) * by + (zs[i] - zs[i1]) * bz)

		if distance > best then i4, best = i, distance end
	end

	if not i4 or best <= epsilon then return nil end

	local visible_epsilon = epsilon
	local ix = (xs[i1] + xs[i2] + xs[i3] + xs[i4]) / 4
	local iy = (ys[i1] + ys[i2] + ys[i3] + ys[i4]) / 4
	local iz = (zs[i1] + zs[i2] + zs[i3] + zs[i4]) / 4
	local fa, fb, fc, fnx, fny, fnz, fd, alive = {}, {}, {}, {}, {}, {}, {}, {}
	local face_count = 0
	local stride = count + 1
	local edge_face = {}

	-- a face whose corners are (nearly) on one line keeps the normal of the face it replaces: dropping it would leave a hole,
	-- after which horizons stop being loops and faces multiply without bound
	local function add_face(a, b, c, replaced)
		local ux, uy, uz = xs[b] - xs[a], ys[b] - ys[a], zs[b] - zs[a]
		local vx, vy, vz = xs[c] - xs[a], ys[c] - ys[a], zs[c] - zs[a]
		local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
		local length = math.sqrt(nx * nx + ny * ny + nz * nz)

		if replaced and length * length <= epsilon * epsilon * (ux * ux + uy * uy + uz * uz) then
			nx, ny, nz = fnx[replaced], fny[replaced], fnz[replaced]
		else
			nx, ny, nz = nx / length, ny / length, nz / length

			if nx * (ix - xs[a]) + ny * (iy - ys[a]) + nz * (iz - zs[a]) > 0 then
				b, c = c, b
				nx, ny, nz = -nx, -ny, -nz
			end
		end

		face_count = face_count + 1
		fa[face_count], fb[face_count], fc[face_count] = a, b, c
		fnx[face_count], fny[face_count], fnz[face_count] = nx, ny, nz
		fd[face_count] = nx * xs[a] + ny * ys[a] + nz * zs[a]
		alive[face_count] = true
		edge_face[a * stride + b] = face_count
		edge_face[b * stride + c] = face_count
		edge_face[c * stride + a] = face_count
	end

	add_face(i1, i2, i3)
	add_face(i1, i2, i4)
	add_face(i1, i3, i4)
	add_face(i2, i3, i4)
	-- the farthest points from the start go first, so the hull reaches its size early and later points are mostly inside
	local order = {}
	local distances = {}

	for i = 1, count do
		local dx, dy, dz = xs[i] - ix, ys[i] - iy, zs[i] - iz
		order[i] = i
		distances[i] = dx * dx + dy * dy + dz * dz
	end

	table.sort(order, function(a, b)
		return distances[a] > distances[b]
	end)

	local visited = {}
	local visible, horizon = {}, {}

	for _, p in ipairs(order) do
		local x, y, z = xs[p], ys[p], zs[p]
		local start, start_distance = nil, visible_epsilon

		for f = 1, face_count do
			if alive[f] then
				local distance = fnx[f] * x + fny[f] * y + fnz[f] * z - fd[f]

				if distance > start_distance then start, start_distance = f, distance end
			end
		end

		-- the visible faces are grown from the one the point sees best so they stay one connected patch and the
		-- horizon one loop, near coplanar points otherwise split them into overlapping patches
		if start then
			local visible_count = 1
			visible[1] = start
			visited[start] = p
			local n = 1

			while n <= visible_count do
				local f = visible[n]
				n = n + 1

				for e = 0, 2 do
					local u = e == 0 and fa[f] or e == 1 and fb[f] or fc[f]
					local v = e == 0 and fb[f] or e == 1 and fc[f] or fa[f]
					local twin = edge_face[v * stride + u]

					if
						twin and
						alive[twin] and
						visited[twin] ~= p and
						fnx[twin] * x + fny[twin] * y + fnz[twin] * z - fd[twin] > 0
					then
						visited[twin] = p
						visible_count = visible_count + 1
						visible[visible_count] = twin
					end
				end
			end

			local horizon_count = 0

			for i = 1, visible_count do
				local f = visible[i]

				for e = 0, 2 do
					local u = e == 0 and fa[f] or e == 1 and fb[f] or fc[f]
					local v = e == 0 and fb[f] or e == 1 and fc[f] or fa[f]
					local twin = edge_face[v * stride + u]

					if visited[twin] ~= p then
						horizon[horizon_count + 1], horizon[horizon_count + 2], horizon[horizon_count + 3] = u, v, f
						horizon_count = horizon_count + 3
					end
				end
			end

			for i = 1, visible_count do
				alive[visible[i]] = false
			end

			for h = 1, horizon_count, 3 do
				add_face(horizon[h], horizon[h + 1], p, horizon[h + 2])
			end
		end
	end

	local triangles = {}

	for f = 1, face_count do
		if alive[f] then
			triangles[#triangles + 1] = fa[f]
			triangles[#triangles + 1] = fb[f]
			triangles[#triangles + 1] = fc[f]
		end
	end

	return triangles
end

local function build_convex_hull(points, epsilon)
	if not epsilon then
		local extent = 0
		local first = points[1]

		for _, point in ipairs(points) do
			extent = math.max(
				extent,
				math.abs(point.x - first.x),
				math.abs(point.y - first.y),
				math.abs(point.z - first.z)
			)
		end

		epsilon = math.min(0.0001, extent * 1e-4)
	end

	points = dedupe_points(points, epsilon)

	if #points < 4 then return nil end

	local centroid = Vec3(0, 0, 0)

	for _, point in ipairs(points) do
		centroid = centroid + point
	end

	centroid = centroid / #points
	local plane_groups = {}
	local plane_group_by_key = {}
	local plane_epsilon = math.max(epsilon * 4, 0.000000001)
	local count = #points
	local xs, ys, zs = {}, {}, {}

	for i = 1, count do
		xs[i], ys[i], zs[i] = points[i].x, points[i].y, points[i].z
	end

	local triangles = find_hull_triangles(xs, ys, zs, count, plane_epsilon)

	if triangles then
		for t = 1, #triangles, 3 do
			local i, j, k = triangles[t], triangles[t + 1], triangles[t + 2]
			local abx, aby, abz = xs[j] - xs[i], ys[j] - ys[i], zs[j] - zs[i]
			local acx, acy, acz = xs[k] - xs[i], ys[k] - ys[i], zs[k] - zs[i]
			local nx, ny, nz = aby * acz - abz * acy, abz * acx - abx * acz, abx * acy - aby * acx
			local length = math.sqrt(nx * nx + ny * ny + nz * nz)
			register_plane(
				points,
				xs,
				ys,
				zs,
				centroid,
				plane_groups,
				plane_group_by_key,
				plane_epsilon,
				i,
				nx / length,
				ny / length,
				nz / length
			)
		end

		return build_faces(points, plane_groups, plane_epsilon, epsilon)
	end

	for i = 1, count - 2 do
		local ax, ay, az = xs[i], ys[i], zs[i]

		for j = i + 1, count - 1 do
			local abx, aby, abz = xs[j] - ax, ys[j] - ay, zs[j] - az

			for k = j + 1, count do
				local acx, acy, acz = xs[k] - ax, ys[k] - ay, zs[k] - az
				local nx, ny, nz = aby * acz - abz * acy, abz * acx - abx * acz, abx * acy - aby * acx
				local length = math.sqrt(nx * nx + ny * ny + nz * nz)

				if length <= plane_epsilon then goto continue end

				nx, ny, nz = nx / length, ny / length, nz / length
				local positive = false
				local negative = false

				for m = 1, count do
					if m ~= i and m ~= j and m ~= k then
						local distance = (xs[m] - ax) * nx + (ys[m] - ay) * ny + (zs[m] - az) * nz

						if distance > plane_epsilon then
							positive = true
						elseif distance < -plane_epsilon then
							negative = true
						end

						if positive and negative then break end
					end
				end

				if positive and negative then goto continue end

				register_plane(
					points,
					xs,
					ys,
					zs,
					centroid,
					plane_groups,
					plane_group_by_key,
					plane_epsilon,
					i,
					nx,
					ny,
					nz
				)

				::continue::
			end
		end
	end

	return build_faces(points, plane_groups, plane_epsilon, epsilon)
end

-- a finished hull is returned as it is, so many shapes can have the same one: hulls are not edited
function convex_hull.Normalize(hull, epsilon)
	if not hull then return nil end

	if hull.is_finished and (not epsilon or epsilon == hull.epsilon) then
		return hull
	end

	if hull.vertices and hull.faces and hull.indices and hull.edges then
		return finalize_convex_hull(
			dedupe_points(hull.vertices, epsilon or hull.epsilon or 0.0001),
			hull.faces,
			hull.indices,
			epsilon or hull.epsilon or 0.0001
		)
	end

	return build_convex_hull(hull.vertices or hull, epsilon)
end

function convex_hull.ToPlain(hull)
	local vertices = {}
	local faces = {}

	for i, vertex in ipairs(hull.vertices) do
		vertices[i] = {vertex.x, vertex.y, vertex.z}
	end

	for i, face in ipairs(hull.faces) do
		faces[i] = {indices = face.indices, normal = {face.normal.x, face.normal.y, face.normal.z}}
	end

	return {
		vertices = vertices,
		faces = faces,
		indices = hull.indices,
		edges = hull.edges,
		bounds_min = {hull.bounds_min.x, hull.bounds_min.y, hull.bounds_min.z},
		bounds_max = {hull.bounds_max.x, hull.bounds_max.y, hull.bounds_max.z},
		epsilon = hull.epsilon,
	}
end

function convex_hull.FromPlain(plain)
	local vertices = {}
	local faces = {}

	for i, vertex in ipairs(plain.vertices) do
		vertices[i] = Vec3(vertex[1], vertex[2], vertex[3])
	end

	for i, face in ipairs(plain.faces) do
		faces[i] = {
			indices = face.indices,
			normal = Vec3(face.normal[1], face.normal[2], face.normal[3]),
		}
	end

	return {
		vertices = vertices,
		faces = faces,
		indices = plain.indices,
		edges = plain.edges,
		bounds_min = Vec3(plain.bounds_min[1], plain.bounds_min[2], plain.bounds_min[3]),
		bounds_max = Vec3(plain.bounds_max[1], plain.bounds_max[2], plain.bounds_max[3]),
		epsilon = plain.epsilon,
	}
end

do
	local DoublePointer = ffi.typeof("const double *")
	local DoubleArray = ffi.typeof("double[?]")
	local HEADER = 11
	local capacity = 1024
	local numbers = DoubleArray(capacity)

	-- a finished hull as a string of doubles, for other threads: a fraction of the work of encoding and decoding its tables
	function convex_hull.Serialize(hull)
		if hull.serialized then return hull.serialized end

		local vertices, faces, indices, edges = hull.vertices, hull.faces, hull.indices, hull.edges
		local size = HEADER + #vertices * 3 + #indices + #edges * 2

		for i = 1, #faces do
			size = size + 4 + #faces[i].indices
		end

		if size > capacity then
			capacity = size * 2
			numbers = DoubleArray(capacity)
		end

		local min, max = hull.bounds_min, hull.bounds_max
		numbers[0], numbers[1], numbers[2], numbers[3] = #vertices, #faces, #indices, #edges
		numbers[4] = hull.epsilon
		numbers[5], numbers[6], numbers[7] = min.x, min.y, min.z
		numbers[8], numbers[9], numbers[10] = max.x, max.y, max.z
		local at = HEADER

		for i = 1, #vertices do
			local vertex = vertices[i]
			numbers[at], numbers[at + 1], numbers[at + 2] = vertex.x, vertex.y, vertex.z
			at = at + 3
		end

		for i = 1, #faces do
			local normal, face_indices = faces[i].normal, faces[i].indices
			numbers[at], numbers[at + 1], numbers[at + 2] = normal.x, normal.y, normal.z
			numbers[at + 3] = #face_indices
			at = at + 4

			for j = 1, #face_indices do
				numbers[at] = face_indices[j]
				at = at + 1
			end
		end

		for i = 1, #indices do
			numbers[at] = indices[i]
			at = at + 1
		end

		for i = 1, #edges do
			numbers[at], numbers[at + 1] = edges[i].a, edges[i].b
			at = at + 2
		end

		hull.serialized = ffi.string(numbers, size * 8)
		return hull.serialized
	end

	local function unpack_geometry(hull)
		local numbers = ffi.cast(DoublePointer, hull.serialized)
		local vertices, faces, indices, edges = {}, {}, {}, {}
		local at = HEADER

		for i = 1, numbers[0] do
			vertices[i] = Vec3(numbers[at], numbers[at + 1], numbers[at + 2])
			at = at + 3
		end

		for i = 1, numbers[1] do
			local normal, face_indices = Vec3(numbers[at], numbers[at + 1], numbers[at + 2]), {}
			local count = numbers[at + 3]
			at = at + 4

			for j = 1, count do
				face_indices[j] = numbers[at]
				at = at + 1
			end

			faces[i] = {indices = face_indices, normal = normal}
		end

		for i = 1, numbers[2] do
			indices[i] = numbers[at]
			at = at + 1
		end

		for i = 1, numbers[3] do
			edges[i] = {a = numbers[at], b = numbers[at + 1]}
			at = at + 2
		end

		hull.vertices, hull.faces, hull.indices, hull.edges = vertices, faces, indices, edges
	end

	local Packed = {
		__index = function(hull, key)
			setmetatable(hull, nil)
			unpack_geometry(hull)
			return hull[key]
		end,
	}

	-- most hulls of a map are only looked at by the physics state, or for their bounds, so the geometry stays packed until something asks
	-- for it: its many small tables take the collector longer than all else that a map has
	function convex_hull.Deserialize(str)
		local numbers = ffi.cast(DoublePointer, str)
		return setmetatable(
			{
				bounds_min = Vec3(numbers[5], numbers[6], numbers[7]),
				bounds_max = Vec3(numbers[8], numbers[9], numbers[10]),
				epsilon = numbers[4],
				is_finished = true,
				serialized = str,
			},
			Packed
		)
	end
end

function convex_hull.BuildFromPlanes(points, planes, epsilon)
	epsilon = epsilon or 0.0001
	points = dedupe_points(points, epsilon)

	if #points < 4 then return nil end

	local plane_groups = {}
	local plane_group_by_key = {}
	local plane_epsilon = math.max(epsilon * 4, 0.000000001)

	for _, plane in ipairs(planes) do
		local key = vec3_key(plane.normal, plane_epsilon) .. ":" .. quantize(plane.dist, plane_epsilon)

		if not plane_group_by_key[key] then
			local group = {normal = plane.normal, distance = plane.dist, vertices = {}}

			for m = 1, #points do
				if math.abs(points[m]:Dot(plane.normal) - plane.dist) <= plane_epsilon then
					group.vertices[#group.vertices + 1] = m
				end
			end

			plane_group_by_key[key] = group
			plane_groups[#plane_groups + 1] = group
		end
	end

	return build_faces(points, plane_groups, plane_epsilon, epsilon)
end

function convex_hull.BuildFromTriangles(source, epsilon)
	local points = {}
	append_source_points(points, source)
	return build_convex_hull(points, epsilon)
end

do
	local MAX_HULL_POINTS = 64
	local TIE_EPSILON = 0.001
	local DIRECTIONS = {}

	for x = -1, 1 do
		for y = -1, 1 do
			for z = -1, 1 do
				if x ~= 0 or y ~= 0 or z ~= 0 then
					DIRECTIONS[#DIRECTIONS + 1] = Vec3(x, y, z):GetNormalized()
				end
			end
		end
	end

	function convex_hull.FromPolygon3D(polygon)
		local points = {}

		for i, vertex in ipairs(polygon.Vertices) do
			local pos = vertex.pos
			points[i] = Vec3(pos.x, pos.y, pos.z)
		end

		if #points > MAX_HULL_POINTS then
			local extremes = {}
			local added = {}

			for _, direction in ipairs(DIRECTIONS) do
				local best_dot = -math.huge

				for _, point in ipairs(points) do
					best_dot = math.max(best_dot, point:Dot(direction))
				end

				for _, point in ipairs(points) do
					if not added[point] and point:Dot(direction) >= best_dot - TIE_EPSILON then
						added[point] = true
						extremes[#extremes + 1] = point
					end
				end
			end

			points = extremes
		end

		local min = Vec3(math.huge, math.huge, math.huge)
		local max = Vec3(-math.huge, -math.huge, -math.huge)

		for _, point in ipairs(points) do
			min.x, min.y, min.z = math.min(min.x, point.x), math.min(min.y, point.y), math.min(min.z, point.z)
			max.x, max.y, max.z = math.max(max.x, point.x), math.max(max.y, point.y), math.max(max.z, point.z)
		end

		local center = (min + max) * 0.5

		for _, point in ipairs(points) do
			point.x, point.y, point.z = point.x - center.x, point.y - center.y, point.z - center.z
		end

		local hull = build_convex_hull(points)

		if not hull then return nil end

		return {ConvexHull = hull, Position = center}
	end
end

function convex_hull.BuildCompoundShapeFromTriangles(source, epsilon)
	epsilon = epsilon or 0.0001
	local triangles = {}
	append_source_triangles(triangles, source)

	if not triangles[1] then return nil end

	local components = build_triangle_components(triangles, epsilon)
	local children = {}

	for _, points in ipairs(components) do
		local hull = build_convex_hull(points, epsilon)

		if hull and hull.vertices and hull.vertices[1] then
			local center = (hull.bounds_min + hull.bounds_max) * 0.5
			local local_vertices = copy_hull_vertices(hull.vertices)

			for _, point in ipairs(local_vertices) do
				point.x = point.x - center.x
				point.y = point.y - center.y
				point.z = point.z - center.z
			end

			local local_hull = build_convex_hull(local_vertices, epsilon)

			if local_hull then
				children[#children + 1] = {
					Position = center,
					ConvexHull = local_hull,
				}
			end
		end
	end

	if not children[1] then return nil end

	return {
		children = children,
		epsilon = epsilon,
	}
end

return convex_hull
