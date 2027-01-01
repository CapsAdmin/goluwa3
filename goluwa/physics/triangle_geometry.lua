local convex_manifold = import("goluwa/physics/convex_manifold.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local triangle_geometry = {}

do
	local m = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0}

	function triangle_geometry.RayIntersection(ray, v0, v1, v2)
		local epsilon = 0.0000001
		local f

		do
			m[1], m[2], m[3] = v1.x - v0.x, v1.y - v0.y, v1.z - v0.z
			m[4], m[5], m[6] = v2.x - v0.x, v2.y - v0.y, v2.z - v0.z
			local dx, dy, dz = ray.direction.x, ray.direction.y, ray.direction.z
			local hx = dy * m[6] - dz * m[5]
			local hy = dz * m[4] - dx * m[6]
			local hz = dx * m[5] - dy * m[4]
			local a = m[1] * hx + m[2] * hy + m[3] * hz

			if a > -epsilon and a < epsilon then return false end

			m[7], m[8], m[9] = hx, hy, hz
			m[10], m[11], m[12] = v0.x, v0.y, v0.z
			f = 1.0 / a
		end

		v0, v1, v2 = nil, nil, nil
		local u

		do
			local o = ray.origin
			u = f * ((o.x - m[10]) * m[7] + (o.y - m[11]) * m[8] + (o.z - m[12]) * m[9])

			if u < 0.0 or u > 1.0 then return false end
		end

		local v, t

		do
			local o = ray.origin
			local sx, sy, sz = o.x - m[10], o.y - m[11], o.z - m[12]
			local qx = sy * m[3] - sz * m[2]
			local qy = sz * m[1] - sx * m[3]
			local qz = sx * m[2] - sy * m[1]
			local d = ray.direction
			v = f * (d.x * qx + d.y * qy + d.z * qz)

			if v < 0.0 or u + v > 1.0 then return false end

			t = f * (m[4] * qx + m[5] * qy + m[6] * qz)
		end

		if t > epsilon and t <= ray.max_distance then return true, t, u, v end

		return false
	end
end

function triangle_geometry.GetTriangleNormal(a, b, c)
	return (b - a):GetCross(c - a):GetNormalized()
end

function triangle_geometry.GetTriangleCenter(a, b, c)
	return (a + b + c) / 3
end

function triangle_geometry.GetTriangleEdges(a, b, c, out)
	out = out or {}
	out[1] = b - a
	out[2] = c - b
	out[3] = a - c

	for i = 4, #out do
		out[i] = nil
	end

	return out
end

-- the coordinates of the point of a triangle that is closest to x, y, z. Differences are worked out again where they are needed: more values than there
-- are registers at a branch, and its side traces are not compiled
function triangle_geometry.GetClosestOnTriangle(x, y, z, a, b, c)
	local d1 = (
			b.x - a.x
		) * (
			x - a.x
		) + (
			b.y - a.y
		) * (
			y - a.y
		) + (
			b.z - a.z
		) * (
			z - a.z
		)
	local d2 = (
			c.x - a.x
		) * (
			x - a.x
		) + (
			c.y - a.y
		) * (
			y - a.y
		) + (
			c.z - a.z
		) * (
			z - a.z
		)

	if d1 <= 0 and d2 <= 0 then return a.x, a.y, a.z end

	local d3 = (
			b.x - a.x
		) * (
			x - b.x
		) + (
			b.y - a.y
		) * (
			y - b.y
		) + (
			b.z - a.z
		) * (
			z - b.z
		)
	local d4 = (
			c.x - a.x
		) * (
			x - b.x
		) + (
			c.y - a.y
		) * (
			y - b.y
		) + (
			c.z - a.z
		) * (
			z - b.z
		)

	if d3 >= 0 and d4 <= d3 then return b.x, b.y, b.z end

	local vc = d1 * d4 - d3 * d2

	if vc <= 0 and d1 >= 0 and d3 <= 0 then
		local v = d1 / (d1 - d3)
		return a.x + (b.x - a.x) * v, a.y + (b.y - a.y) * v, a.z + (b.z - a.z) * v
	end

	local d5 = (
			b.x - a.x
		) * (
			x - c.x
		) + (
			b.y - a.y
		) * (
			y - c.y
		) + (
			b.z - a.z
		) * (
			z - c.z
		)
	local d6 = (
			c.x - a.x
		) * (
			x - c.x
		) + (
			c.y - a.y
		) * (
			y - c.y
		) + (
			c.z - a.z
		) * (
			z - c.z
		)

	if d6 >= 0 and d5 <= d6 then return c.x, c.y, c.z end

	local vb = d5 * d2 - d1 * d6

	if vb <= 0 and d2 >= 0 and d6 <= 0 then
		local w = d2 / (d2 - d6)
		return a.x + (c.x - a.x) * w, a.y + (c.y - a.y) * w, a.z + (c.z - a.z) * w
	end

	local va = d3 * d6 - d5 * d4

	if va <= 0 and (d4 - d3) >= 0 and (d5 - d6) >= 0 then
		local u = (d4 - d3) / ((d4 - d3) + (d5 - d6))
		return b.x + (c.x - b.x) * u, b.y + (c.y - b.y) * u, b.z + (c.z - b.z) * u
	end

	local denom = 1 / (va + vb + vc)
	local v, w = vb * denom, vc * denom
	return a.x + (b.x - a.x) * v + (c.x - a.x) * w,
	a.y + (b.y - a.y) * v + (c.y - a.y) * w,
	a.z + (b.z - a.z) * v + (c.z - a.z) * w
end

function triangle_geometry.ClosestPointOnTriangle(point, a, b, c)
	return Vec3(triangle_geometry.GetClosestOnTriangle(point.x, point.y, point.z, a, b, c))
end

do
	local function edge_side(from, to, point, normal)
		local ex, ey, ez = to.x - from.x, to.y - from.y, to.z - from.z
		local px, py, pz = point.x - from.x, point.y - from.y, point.z - from.z
		return (
				ey * pz - ez * py
			) * normal.x + (
				ez * px - ex * pz
			) * normal.y + (
				ex * py - ey * px
			) * normal.z
	end

	function triangle_geometry.PointInTriangle(point, a, b, c, normal, epsilon)
		epsilon = epsilon or 0.00001
		return edge_side(a, b, point, normal) >= -epsilon and
			edge_side(b, c, point, normal) >= -epsilon and
			edge_side(c, a, point, normal) >= -epsilon
	end
end

local function consider_segment_triangle_closest_points(segment_point, triangle_point, best)
	local distance = (segment_point - triangle_point):GetLength()

	if distance < best.distance then
		best.distance = distance
		best.segment = segment_point
		best.triangle = triangle_point
	end
end

function triangle_geometry.ClosestPointsOnSegmentTriangle(start_point, end_point, v0, v1, v2, options)
	options = options or {}
	local epsilon = options.epsilon or 0.00001
	local triangle_normal = options.face_normal or triangle_geometry.GetTriangleNormal(v0, v1, v2)

	if triangle_normal:GetLength() > epsilon then
		local segment_delta = end_point - start_point
		local denominator = triangle_normal:Dot(segment_delta)

		if math.abs(denominator) > epsilon then
			local t = triangle_normal:Dot(v0 - start_point) / denominator

			if t >= 0 and t <= 1 then
				local point = start_point + segment_delta * t

				if triangle_geometry.PointInTriangle(point, v0, v1, v2, triangle_normal, epsilon) then
					return point, point, 0, triangle_normal
				end
			end
		end
	end

	local best = {
		segment = nil,
		triangle = nil,
		distance = math.huge,
	}
	consider_segment_triangle_closest_points(
		start_point,
		triangle_geometry.ClosestPointOnTriangle(start_point, v0, v1, v2),
		best
	)
	consider_segment_triangle_closest_points(end_point, triangle_geometry.ClosestPointOnTriangle(end_point, v0, v1, v2), best)
	local edge_segment, edge_triangle = convex_manifold.ClosestPointsOnSegments(start_point, end_point, v0, v1)
	consider_segment_triangle_closest_points(edge_segment, edge_triangle, best)
	edge_segment, edge_triangle = convex_manifold.ClosestPointsOnSegments(start_point, end_point, v1, v2)
	consider_segment_triangle_closest_points(edge_segment, edge_triangle, best)
	edge_segment, edge_triangle = convex_manifold.ClosestPointsOnSegments(start_point, end_point, v2, v0)
	consider_segment_triangle_closest_points(edge_segment, edge_triangle, best)

	if not (best.segment and best.triangle) then return nil end

	if triangle_normal:GetLength() <= epsilon then
		local delta = best.segment - best.triangle
		triangle_normal = delta:GetLength() > epsilon and
			(
				delta / delta:GetLength()
			)
			or
			options.fallback_normal
	end

	return best.segment, best.triangle, best.distance, triangle_normal
end

function triangle_geometry.GetTriangleArea(a, b, c)
	return (b - a):GetCross(c - a):GetLength() * 0.5
end

function triangle_geometry.GetPolygonArea(points)
	if not (points and points[1] and points[2] and points[3]) then return 0 end

	local origin = points[1]
	local area = 0

	for i = 2, #points - 1 do
		area = area + triangle_geometry.GetTriangleArea(origin, points[i], points[i + 1])
	end

	return area
end

return triangle_geometry
