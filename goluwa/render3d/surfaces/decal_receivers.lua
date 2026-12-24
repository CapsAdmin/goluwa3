local Visual = import("goluwa/entities/components/visual.lua")
local AABB = import("goluwa/structs/aabb.lua")
local decal_receivers = {}

local function visit_polygon(
	polygon,
	matrix,
	mirrored,
	min_x,
	min_y,
	min_z,
	max_x,
	max_y,
	max_z,
	callback,
	context
)
	if polygon.packed then polygon:GetVertices() end

	local vertices, indices = polygon.Vertices, polygon.indices
	local m00, m01, m02, m10, m11, m12, m20, m21, m22 = matrix.m00,
	matrix.m01,
	matrix.m02,
	matrix.m10,
	matrix.m11,
	matrix.m12,
	matrix.m20,
	matrix.m21,
	matrix.m22
	local m30, m31, m32 = matrix.m30, matrix.m31, matrix.m32

	for i = 1, indices and #indices or #vertices, 3 do
		local va, vb, vc

		if indices then
			va, vb, vc = vertices[indices[i]], vertices[indices[i + 1]], vertices[indices[i + 2]]
		else
			va, vb, vc = vertices[i], vertices[i + 1], vertices[i + 2]
		end

		local pa, pb, pc = va.pos, vb.pos, vc.pos
		local ax = pa.x * m00 + pa.y * m10 + pa.z * m20 + m30
		local ay = pa.x * m01 + pa.y * m11 + pa.z * m21 + m31
		local az = pa.x * m02 + pa.y * m12 + pa.z * m22 + m32
		local bx = pb.x * m00 + pb.y * m10 + pb.z * m20 + m30
		local by = pb.x * m01 + pb.y * m11 + pb.z * m21 + m31
		local bz = pb.x * m02 + pb.y * m12 + pb.z * m22 + m32
		local cx = pc.x * m00 + pc.y * m10 + pc.z * m20 + m30
		local cy = pc.x * m01 + pc.y * m11 + pc.z * m21 + m31
		local cz = pc.x * m02 + pc.y * m12 + pc.z * m22 + m32

		if
			not (
				(
					ax < min_x and
					bx < min_x and
					cx < min_x
				)
				or
				(
					ax > max_x and
					bx > max_x and
					cx > max_x
				)
				or
				(
					ay < min_y and
					by < min_y and
					cy < min_y
				)
				or
				(
					ay > max_y and
					by > max_y and
					cy > max_y
				)
				or
				(
					az < min_z and
					bz < min_z and
					cz < min_z
				)
				or
				(
					az > max_z and
					bz > max_z and
					cz > max_z
				)
			)
		then
			local ex1, ey1, ez1 = bx - ax, by - ay, bz - az
			local ex2, ey2, ez2 = cx - ax, cy - ay, cz - az
			local nx, ny, nz = ey1 * ez2 - ez1 * ey2, ez1 * ex2 - ex1 * ez2, ex1 * ey2 - ey1 * ex2
			local length = math.sqrt(nx * nx + ny * ny + nz * nz)

			if length > 1e-12 then
				nx, ny, nz = nx / length, ny / length, nz / length
				local na, nb, nc = va.normal, vb.normal, vc.normal
				local sx, sy, sz = na.x + nb.x + nc.x, na.y + nb.y + nc.y, na.z + nb.z + nc.z
				local vertex_nx = sx * m00 + sy * m10 + sz * m20
				local vertex_ny = sx * m01 + sy * m11 + sz * m21
				local vertex_nz = sx * m02 + sy * m12 + sz * m22

				if nx * vertex_nx + ny * vertex_ny + nz * vertex_nz < 0 then
					nx, ny, nz = -nx, -ny, -nz
				end

				if mirrored then
					callback(context, ax, ay, az, cx, cy, cz, bx, by, bz, nx, ny, nz)
				else
					callback(context, ax, ay, az, bx, by, bz, cx, cy, cz, nx, ny, nz)
				end
			end
		end
	end
end

local function visit_component(component, min_x, min_y, min_z, max_x, max_y, max_z, callback, context)
	local aabb = component:GetWorldAABB()

	if
		not aabb or
		aabb.max_x < min_x or
		aabb.min_x > max_x or
		aabb.max_y < min_y or
		aabb.min_y > max_y or
		aabb.max_z < min_z or
		aabb.min_z > max_z
	then
		return
	end

	local world = component:GetWorldMatrix()

	for _, entry in ipairs(component:GetRenderEntries()) do
		local material = component:GetResolvedMaterial(entry)

		if not material:IsTransparent() and not material:GetAlphaTest() then
			local matrix = entry.local_matrix and (entry.local_matrix * world) or world
			local mirrored = matrix.m00 * (
					matrix.m11 * matrix.m22 - matrix.m12 * matrix.m21
				) - matrix.m01 * (
					matrix.m10 * matrix.m22 - matrix.m12 * matrix.m20
				) + matrix.m02 * (
					matrix.m10 * matrix.m21 - matrix.m11 * matrix.m20
				) < 0
			visit_polygon(
				entry.polygon3d,
				matrix,
				mirrored,
				min_x,
				min_y,
				min_z,
				max_x,
				max_y,
				max_z,
				callback,
				context
			)
		end
	end
end

local query_aabb = AABB(0, 0, 0, 0, 0, 0)
local found = {}

local function find_receiver(component)
	if component.ReceivesDecals and not component.Loading then
		found[#found + 1] = component
	end
end

-- extra are visuals that do not receive decals but are to be visited too (the piles below one)
function decal_receivers.ForEachTriangle(min_x, min_y, min_z, max_x, max_y, max_z, callback, context, extra)
	query_aabb.min_x, query_aabb.min_y, query_aabb.min_z = min_x, min_y, min_z
	query_aabb.max_x, query_aabb.max_y, query_aabb.max_z = max_x, max_y, max_z
	table.clear(found)
	Visual.Library.VisitBox(query_aabb, find_receiver)

	-- the triangles are looked at after the search, inside of it the jit makes them half as fast
	for _, component in ipairs(found) do
		visit_component(component, min_x, min_y, min_z, max_x, max_y, max_z, callback, context)
	end

	if extra then
		for _, component in ipairs(extra) do
			visit_component(component, min_x, min_y, min_z, max_x, max_y, max_z, callback, context)
		end
	end
end

return decal_receivers
