local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local shapes = {}
local build_plane

do
	local up_axis = Vec3(0, 1, 0)
	local forward_axis = Vec3(0, 0, 1)

	function shapes.BuildPlane(poly, pos, normal, size_x, size_y, texture_scale, segments_x, segments_y, up_hint)
		normal = normal:GetNormalized()
		up_hint = up_hint or up_axis

		if math.abs(up_hint:GetDot(normal)) > 0.999 then up_hint = forward_axis end

		local up = (up_hint - normal * up_hint:GetDot(normal)):GetNormalized()
		local right = up:GetCross(normal)
		build_plane(
			poly,
			pos,
			normal,
			right,
			up,
			size_x,
			size_y,
			texture_scale,
			segments_x,
			segments_y
		)
	end

	function build_plane(
		poly,
		pos,
		normal,
		right,
		up,
		size_x,
		size_y,
		texture_scale,
		segments_x,
		segments_y
	)
		right = right:GetNormalized()
		up = up:GetNormalized()

		if right:GetCross(up):GetDot(normal) <= 0 then
			error("plane right x up must point the same way as its normal", 3)
		end

		local tangent = {
			x = right.x,
			y = right.y,
			z = right.z,
			w = normal:GetCross(right):GetDot(up) < 0 and -1 or 1,
		}
		size_x = size_x or 1
		size_y = size_y or 1
		texture_scale = texture_scale or 1
		segments_x = math.max(math.floor(segments_x or 1), 1)
		segments_y = math.max(math.floor(segments_y or 1), 1)

		for ix = 0, segments_x - 1 do
			local u0 = ix / segments_x
			local u1 = (ix + 1) / segments_x
			local x0 = -size_x + u0 * (size_x * 2)
			local x1 = -size_x + u1 * (size_x * 2)

			for iy = 0, segments_y - 1 do
				local v0 = iy / segments_y
				local v1 = (iy + 1) / segments_y
				local y0 = -size_y + v0 * (size_y * 2)
				local y1 = -size_y + v1 * (size_y * 2)
				local p1 = pos + right * x0 + up * y0
				local p2 = pos + right * x1 + up * y0
				local p3 = pos + right * x1 + up * y1
				local p4 = pos + right * x0 + up * y1
				local uv1 = Vec2(u0 * texture_scale, v0 * texture_scale)
				local uv2 = Vec2(u1 * texture_scale, v0 * texture_scale)
				local uv3 = Vec2(u1 * texture_scale, v1 * texture_scale)
				local uv4 = Vec2(u0 * texture_scale, v1 * texture_scale)
				poly:AddVertex{pos = p1, uv = uv1, normal = normal, tangent = tangent}
				poly:AddVertex{pos = p3, uv = uv3, normal = normal, tangent = tangent}
				poly:AddVertex{pos = p2, uv = uv2, normal = normal, tangent = tangent}
				poly:AddVertex{pos = p1:Copy(), uv = uv1, normal = normal, tangent = tangent}
				poly:AddVertex{pos = p4, uv = uv4, normal = normal, tangent = tangent}
				poly:AddVertex{pos = p3:Copy(), uv = uv3, normal = normal, tangent = tangent}
			end
		end
	end
end

function shapes.BuildLathe(poly, profile, segments, texture_scale, scale)
	segments = math.max(math.floor(segments or 24), 3)
	texture_scale = texture_scale or 1
	scale = scale or Vec3(1, 1, 1)
	local count = #profile
	local lengths = {0}
	local directions = {}

	for i = 2, count do
		local a, b = profile[i - 1], profile[i]
		local dr, dy = b[1] - a[1], b[2] - a[2]
		local length = math.sqrt(dr * dr + dy * dy)
		lengths[i] = lengths[i - 1] + length
		directions[i - 1] = {dr / math.max(length, 1e-9), dy / math.max(length, 1e-9)}
	end

	local total = math.max(lengths[count], 1e-6)
	local smooth_cos = math.cos(math.rad(35))

	local function direction_at(k, at_start)
		local own = directions[k]
		local other = directions[at_start and k - 1 or k + 1]

		if not other or own[1] * other[1] + own[2] * other[2] < smooth_cos then
			return own
		end

		local dr, dy = own[1] + other[1], own[2] + other[2]
		local length = math.max(math.sqrt(dr * dr + dy * dy), 1e-9)
		return {dr / length, dy / length}
	end

	local function vertex(point, k, at_start, j)
		local angle = j / segments * math.pi * 2
		local cos, sin = math.cos(angle), math.sin(angle)
		local radius, y = profile[point][1], profile[point][2]
		local dir = direction_at(k, at_start)
		local dr, dy = dir[1], dir[2]
		local normal = Vec3(dy * cos / scale.x, -dr / scale.y, dy * sin / scale.z):GetNormalized()
		local tangent = Vec3(-sin * scale.x, 0, cos * scale.z):GetNormalized()
		local along = Vec3(dr * cos * scale.x, dy * scale.y, dr * sin * scale.z)
		poly:AddVertex{
			pos = Vec3(radius * cos * scale.x, y * scale.y, radius * sin * scale.z),
			uv = Vec2(j / segments * texture_scale, lengths[point] / total * texture_scale),
			normal = normal,
			tangent = {
				x = tangent.x,
				y = tangent.y,
				z = tangent.z,
				w = normal:GetCross(tangent):GetDot(along) < 0 and -1 or 1,
			},
		}
	end

	for k = 1, count - 1 do
		for j = 0, segments - 1 do
			vertex(k, k, true, j)
			vertex(k, k, true, j + 1)
			vertex(k + 1, k, false, j)
			vertex(k, k, true, j + 1)
			vertex(k + 1, k, false, j + 1)
			vertex(k + 1, k, false, j)
		end
	end
end

function shapes.BuildCube(poly, size, texture_scale, subdivisions)
	size = size or 1
	texture_scale = texture_scale or 1
	local segments_x, segments_y, segments_z = 1, 1, 1

	if type(subdivisions) == "number" then
		local count = math.max(math.floor(subdivisions), 1)
		segments_x, segments_y, segments_z = count, count, count
	elseif type(subdivisions) == "table" then
		segments_x = math.max(math.floor(subdivisions.x or subdivisions[1] or 1), 1)
		segments_y = math.max(math.floor(subdivisions.y or subdivisions[2] or segments_x), 1)
		segments_z = math.max(math.floor(subdivisions.z or subdivisions[3] or segments_x), 1)
	end

	build_plane(
		poly,
		Vec3(0, 0, size),
		Vec3(0, 0, 1),
		Vec3(1, 0, 0),
		Vec3(0, 1, 0),
		size,
		size,
		texture_scale,
		segments_x,
		segments_y
	)
	build_plane(
		poly,
		Vec3(0, 0, -size),
		Vec3(0, 0, -1),
		Vec3(-1, 0, 0),
		Vec3(0, 1, 0),
		size,
		size,
		texture_scale,
		segments_x,
		segments_y
	)
	build_plane(
		poly,
		Vec3(0, size, 0),
		Vec3(0, 1, 0),
		Vec3(1, 0, 0),
		Vec3(0, 0, -1),
		size,
		size,
		texture_scale,
		segments_x,
		segments_z
	)
	build_plane(
		poly,
		Vec3(0, -size, 0),
		Vec3(0, -1, 0),
		Vec3(1, 0, 0),
		Vec3(0, 0, 1),
		size,
		size,
		texture_scale,
		segments_x,
		segments_z
	)
	build_plane(
		poly,
		Vec3(size, 0, 0),
		Vec3(1, 0, 0),
		Vec3(0, 0, -1),
		Vec3(0, 1, 0),
		size,
		size,
		texture_scale,
		segments_z,
		segments_y
	)
	build_plane(
		poly,
		Vec3(-size, 0, 0),
		Vec3(-1, 0, 0),
		Vec3(0, 0, 1),
		Vec3(0, 1, 0),
		size,
		size,
		texture_scale,
		segments_z,
		segments_y
	)
end

do
	local function sphere_tangent(normal)
		local tangent = Vec3(normal.z, 0, -normal.x)

		if tangent:GetLength() <= 0.0001 then tangent = Vec3(1, 0, 0) end

		tangent = tangent:GetNormalized()
		return {x = tangent.x, y = tangent.y, z = tangent.z, w = -1}
	end

	function shapes.BuildSphere(poly, radius, segments, rings, texture_scale)
		radius = radius or 1
		segments = segments or 32
		rings = rings or 16
		texture_scale = texture_scale or 1

		for ring = 0, rings - 1 do
			local theta1 = (ring / rings) * math.pi
			local theta2 = ((ring + 1) / rings) * math.pi

			for seg = 0, segments - 1 do
				local phi1 = (seg / segments) * 2 * math.pi
				local phi2 = ((seg + 1) / segments) * 2 * math.pi
				local x1 = radius * math.sin(theta1) * math.sin(phi1)
				local y1 = radius * math.cos(theta1)
				local z1 = radius * math.sin(theta1) * math.cos(phi1)
				local x2 = radius * math.sin(theta1) * math.sin(phi2)
				local y2 = radius * math.cos(theta1)
				local z2 = radius * math.sin(theta1) * math.cos(phi2)
				local x3 = radius * math.sin(theta2) * math.sin(phi2)
				local y3 = radius * math.cos(theta2)
				local z3 = radius * math.sin(theta2) * math.cos(phi2)
				local x4 = radius * math.sin(theta2) * math.sin(phi1)
				local y4 = radius * math.cos(theta2)
				local z4 = radius * math.sin(theta2) * math.cos(phi1)
				local u1 = (seg / segments) * texture_scale
				local u2 = ((seg + 1) / segments) * texture_scale
				local v1 = (ring / rings) * texture_scale
				local v2 = ((ring + 1) / rings) * texture_scale
				local n1 = Vec3(x1, y1, z1):GetNormalized()
				local n2 = Vec3(x2, y2, z2):GetNormalized()
				local n3 = Vec3(x3, y3, z3):GetNormalized()
				local n4 = Vec3(x4, y4, z4):GetNormalized()
				local t1 = sphere_tangent(n1)
				local t2 = sphere_tangent(n2)
				local t3 = sphere_tangent(n3)
				local t4 = sphere_tangent(n4)

				if ring > 0 then
					poly:AddVertex{pos = Vec3(x1, y1, z1), uv = Vec2(u1, v1), normal = n1, tangent = t1}
					poly:AddVertex{pos = Vec3(x2, y2, z2), uv = Vec2(u2, v1), normal = n2, tangent = t2}
					poly:AddVertex{pos = Vec3(x3, y3, z3), uv = Vec2(u2, v2), normal = n3, tangent = t3}
				end

				if ring < rings - 1 then
					poly:AddVertex{pos = Vec3(x1, y1, z1), uv = Vec2(u1, v1), normal = n1, tangent = t1}
					poly:AddVertex{pos = Vec3(x3, y3, z3), uv = Vec2(u2, v2), normal = n3, tangent = t3}
					poly:AddVertex{pos = Vec3(x4, y4, z4), uv = Vec2(u1, v2), normal = n4, tangent = t4}
				end
			end
		end
	end
end

return shapes
