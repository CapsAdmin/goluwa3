local ffi = require("ffi")
local sqrt, abs = math.sqrt, math.abs
-- how much a cloth is pressed together at each of its vertices, for the wrinkle map of its material
-- (goluwa/render3d/material/wrinkles.lua): along u, between u and v, along v and between v and -u
local wrinkles = {}
local DIAGONAL = sqrt(0.5)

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

-- mesh is a MeshBuilder. get(x, y, side, nx, ny, nz, add) calls add(amount, dx, dy, dz) for all that presses the cloth
-- together at a place, on the right side of the body, where the last three are the direction. nil for cloth that lies
-- flat, whose vertices have to say so too
function wrinkles.Apply(mesh, get)
	local vertices, count = mesh.vertices, mesh:GetVertexCount()

	if not get then
		for i = 0, count - 1 do
			local color = vertices[i].vertex_color
			color[0], color[1], color[2], color[3] = 0, 0, 0, 0
		end

		return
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
		color[0] = read(ux, uy, uz)
		color[1] = read((ux + vx) * DIAGONAL, (uy + vy) * DIAGONAL, (uz + vz) * DIAGONAL)
		color[2] = read(vx, vy, vz)
		color[3] = read((vx - ux) * DIAGONAL, (vy - uy) * DIAGONAL, (vz - uz) * DIAGONAL)
	end
end

return wrinkles
