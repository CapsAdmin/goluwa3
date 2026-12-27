local ffi = require("ffi")
local weld = import("lua/body/weld.lua")
local sqrt, abs = math.sqrt, math.abs
-- how much a cloth is pressed together at each of its vertices, for the wrinkle map of its material
-- (goluwa/render3d/material/wrinkles.lua): along u, between u and v, along v and between v and -u
local wrinkles = {}
local DIAGONAL = sqrt(0.5)
-- how far from where two panels meet the cloth folds as much as it can
local SEAM = 0.022

-- where u and v go in the space of a mesh, evened out over the triangles of each vertex
local function get_axes(mesh)
	local vertices, indices, count = mesh.vertices, mesh.indices, mesh:GetVertexCount()
	local along_u, along_v = ffi.new("double[?]", count * 3), ffi.new("double[?]", count * 3)

	for t = 0, mesh:GetIndexCount() - 1, 3 do
		local a, b, c = vertices[indices[t]], vertices[indices[t + 1]], vertices[indices[t + 2]]
		local u1, v1 = b.uv[0] - a.uv[0], b.uv[1] - a.uv[1]
		local u2, v2 = c.uv[0] - a.uv[0], c.uv[1] - a.uv[1]
		local sign = u1 * v2 - u2 * v1 < 0 and -1 or 1

		for k = 0, 2 do
			local d1, d2 = b.position[k] - a.position[k], c.position[k] - a.position[k]
			local u, v = (d1 * v2 - d2 * v1) * sign, (d2 * u1 - d1 * u2) * sign

			for n = 0, 2 do
				local o = indices[t + n] * 3 + k
				along_u[o] = along_u[o] + u
				along_v[o] = along_v[o] + v
			end
		end
	end

	return along_u, along_v
end

local function normalize(x, y, z)
	local length = sqrt(x * x + y * y + z * z)

	if length < 1e-20 then return 0, 0, 0 end

	return x / length, y / length, z / length
end

-- from 0 where two panels of the texture meet to 1 away from there. Their wrinkles do not go on into each other, and a
-- seam does hold the cloth
local function get_give(mesh)
	local vertices, indices, count = mesh.vertices, mesh.indices, mesh:GetVertexCount()
	local positions, away = ffi.new("double[?]", count * 3), ffi.new("float[?]", count)

	for i = 0, count - 1 do
		local p = vertices[i].position
		positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2] = p[0], p[1], p[2]
		away[i] = SEAM
	end

	local same = weld(positions, count, 1e-5)

	for i = 0, count - 1 do
		local a, b = vertices[i].uv, vertices[same[i]].uv

		if abs(a[0] - b[0]) + abs(a[1] - b[1]) > 1e-3 then away[same[i]] = 0 end
	end

	-- along the edges, until nothing is nearer than was known
	local changed = true

	while changed do
		changed = false

		for first = 0, mesh:GetIndexCount() - 1, 3 do
			for k = 0, 2 do
				local a, b = same[indices[first + k]], same[indices[first + (k + 1) % 3]]
				local x, y, z = positions[a * 3] - positions[b * 3],
				positions[a * 3 + 1] - positions[b * 3 + 1],
				positions[a * 3 + 2] - positions[b * 3 + 2]
				local length = sqrt(x * x + y * y + z * z)

				if away[a] + length < away[b] - 1e-6 then
					away[b], changed = away[a] + length, true
				elseif away[b] + length < away[a] - 1e-6 then
					away[a], changed = away[b] + length, true
				end
			end
		end
	end

	local give = ffi.new("float[?]", count)

	for i = 0, count - 1 do
		local share = away[same[i]] / SEAM
		give[i] = share * share * (3 - 2 * share)
	end

	return give
end

local function set_flat(mesh)
	for i = 0, mesh:GetVertexCount() - 1 do
		local color = mesh.vertices[i].vertex_color
		color[0], color[1], color[2], color[3] = 0, 0, 0, 0
	end
end

-- for a piece that is stiffened, which lies flat whatever the pose. Returns the same as Apply
function wrinkles.Flatten(mesh)
	set_flat(mesh)
	return ffi.new("float[?]", mesh:GetVertexCount())
end

-- mesh is a MeshBuilder. get(x, y, side, nx, ny, nz, add) calls add(amount, dx, dy, dz) for all that presses the cloth
-- together at a place, on the right side of the body, where the last three are the direction. nil for cloth that has no
-- wrinkles at rest, whose vertices have to say so too. Returns how much each vertex gives way when it is pressed, 0 to 1
function wrinkles.Apply(mesh, get)
	local vertices, count = mesh.vertices, mesh:GetVertexCount()
	local give = get_give(mesh)

	if not get then
		set_flat(mesh)
		return give
	end

	local along_u, along_v = get_axes(mesh)
	-- what is added up is a tensor, so that it does not matter how the texture lies
	local xx, yy, zz, xy, xz, yz

	local function add(amount, x, y, z)
		xx, yy, zz = xx + amount * x * x, yy + amount * y * y, zz + amount * z * z
		xy, xz, yz = xy + amount * x * y, xz + amount * x * z, yz + amount * y * z
	end

	local function read(x, y, z)
		return xx * x * x + yy * y * y + zz * z * z + 2 * (xy * x * y + xz * x * z + yz * y * z)
	end

	for i = 0, count - 1 do
		local vertex, o = vertices[i], i * 3
		local p, n, color = vertex.position, vertex.normal, vertex.vertex_color
		local mirror = p[2] < 0 and -1 or 1
		xx, yy, zz, xy, xz, yz = 0, 0, 0, 0, 0, 0
		get(p[0], p[1], abs(p[2]), n[0], n[1], n[2] * mirror, add)
		local ux, uy, uz = normalize(along_u[o], along_u[o + 1], along_u[o + 2] * mirror)
		local vx, vy, vz = along_v[o], along_v[o + 1], along_v[o + 2] * mirror
		-- the shader has them at a right angle too
		local skew = vx * ux + vy * uy + vz * uz
		vx, vy, vz = normalize(vx - ux * skew, vy - uy * skew, vz - uz * skew)
		color[0] = read(ux, uy, uz) * give[i]
		color[1] = read((ux + vx) * DIAGONAL, (uy + vy) * DIAGONAL, (uz + vz) * DIAGONAL) * give[i]
		color[2] = read(vx, vy, vz) * give[i]
		color[3] = read((vx - ux) * DIAGONAL, (vy - uy) * DIAGONAL, (vz - uz) * DIAGONAL) * give[i]
	end

	return give
end

return wrinkles
