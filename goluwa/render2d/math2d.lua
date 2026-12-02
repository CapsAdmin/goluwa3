local objects = import("goluwa/objects/objects.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local math2d = {}

function math2d.IsCoordinatesConvex(points)
	local polygons = {}

	for i = 1, #points, 2 do
		list.insert(polygons, Vec2(points[i + 0], points[i + 1]))
	end

	if #polygons < 3 then return false end

	local i = #polygons - 2
	local j = #polygons - 1
	local k = 0
	local p = polygons[j + 1] - polygons[i + 1]
	local q = polygons[k + 1] - polygons[j + 1]
	local winding = p.x * q.y - p.y * q.x

	while k + 1 < #polygons do
		i = j
		j = k
		k = k + 1
		p = polygons[j + 1] - polygons[i + 1]
		q = polygons[k + 1] - polygons[j + 1]

		if (p.x * q.y - p.y * q.x) * winding < 0 then return false end
	end

	return true
end

function math2d.GetPolygonArea(points)
	local area = 0
	local n2 = #points

	if n2 < 6 then return 0 end

	local x1, y1 = points[n2 - 1], points[n2]

	for i = 1, n2, 2 do
		local x2, y2 = points[i], points[i + 1]
		area = area + (x1 * y2 - x2 * y1)
		x1, y1 = x2, y2
	end

	return area / 2
end

function math2d.GetInteriorPoint(points)
	local n = #points / 2
	local sign = math2d.GetPolygonArea(points) > 0 and 1 or -1

	for i = 0, n - 1 do
		local ia, ic = (i - 1) % n, (i + 1) % n
		local ax, ay = points[ia * 2 + 1], points[ia * 2 + 2]
		local bx, by = points[i * 2 + 1], points[i * 2 + 2]
		local cx, cy = points[ic * 2 + 1], points[ic * 2 + 2]

		if ((bx - ax) * (cy - ay) - (by - ay) * (cx - ax)) * sign > 1e-12 then
			local ear = true

			for j = 0, n - 1 do
				if j ~= ia and j ~= i and j ~= ic then
					local px, py = points[j * 2 + 1], points[j * 2 + 2]

					if
						(
							(
								bx - ax
							) * (
								py - ay
							) - (
								by - ay
							) * (
								px - ax
							)
						) * sign >= 0 and
						(
							(
								cx - bx
							) * (
								py - by
							) - (
								cy - by
							) * (
								px - bx
							)
						) * sign >= 0 and
						(
							(
								ax - cx
							) * (
								py - cy
							) - (
								ay - cy
							) * (
								px - cx
							)
						) * sign >= 0
					then
						ear = false

						break
					end
				end
			end

			if ear then return (ax + bx + cx) / 3, (ay + by + cy) / 3 end
		end
	end

	return points[1], points[2]
end

function math2d.IsPolygonCCW(points)
	return math2d.GetPolygonArea(points) > 0
end

function math2d.ReversePolygon(points)
	local reversed = {}

	for i = #points - 1, 1, -2 do
		table.insert(reversed, points[i])
		table.insert(reversed, points[i + 1])
	end

	return reversed
end

function math2d.IsPointInPolygon(x, y, points)
	local inside = false
	local n = #points / 2
	local j = n

	for i = 1, n do
		local xi, yi = points[(i - 1) * 2 + 1], points[(i - 1) * 2 + 2]
		local xj, yj = points[(j - 1) * 2 + 1], points[(j - 1) * 2 + 2]

		if ((yi > y) ~= (yj > y)) and (x < (xj - xi) * (y - yi) / (yj - yi) + xi) then
			inside = not inside
		end

		j = i
	end

	return inside
end

local function segment_intersection(x1, y1, x2, y2, x3, y3, x4, y4)
	local denom = (x1 - x2) * (y3 - y4) - (y1 - y2) * (x3 - x4)

	if math.abs(denom) < 1e-10 then return nil end

	local t = ((x1 - x3) * (y3 - y4) - (y1 - y3) * (x3 - x4)) / denom
	local u = -((x1 - x2) * (y1 - y3) - (y1 - y2) * (x1 - x3)) / denom

	if t > 0.001 and t < 0.999 and u > 0.001 and u < 0.999 then
		local ix = x1 + t * (x2 - x1)
		local iy = y1 + t * (y2 - y1)
		return ix, iy, t, u
	end

	return nil
end

function math2d.SplitSelfIntersectingContour(points)
	local n = #points / 2

	if n < 4 then return {points} end

	for i = 1, n do
		local i_next = i % n + 1
		local x1, y1 = points[(i - 1) * 2 + 1], points[(i - 1) * 2 + 2]
		local x2, y2 = points[(i_next - 1) * 2 + 1], points[(i_next - 1) * 2 + 2]

		for j = i + 2, n do
			local j_next = j % n + 1

			if j_next == i then goto continue end

			local x3, y3 = points[(j - 1) * 2 + 1], points[(j - 1) * 2 + 2]
			local x4, y4 = points[(j_next - 1) * 2 + 1], points[(j_next - 1) * 2 + 2]
			local ix, iy = segment_intersection(x1, y1, x2, y2, x3, y3, x4, y4)

			if ix then
				local contour1 = {}
				local contour2 = {}
				table.insert(contour1, ix)
				table.insert(contour1, iy)

				for k = i_next, j do
					local idx = (k - 1) * 2 + 1
					table.insert(contour1, points[idx])
					table.insert(contour1, points[idx + 1])
				end

				table.insert(contour2, ix)
				table.insert(contour2, iy)

				for k = j_next, n do
					local idx = (k - 1) * 2 + 1
					table.insert(contour2, points[idx])
					table.insert(contour2, points[idx + 1])
				end

				for k = 1, i do
					local idx = (k - 1) * 2 + 1
					table.insert(contour2, points[idx])
					table.insert(contour2, points[idx + 1])
				end

				local result = {}

				for _, contour in ipairs(math2d.SplitSelfIntersectingContour(contour1)) do
					table.insert(result, contour)
				end

				for _, contour in ipairs(math2d.SplitSelfIntersectingContour(contour2)) do
					table.insert(result, contour)
				end

				return result
			end

			::continue::
		end
	end

	return {points}
end

local function sort_contour_info(a, b)
	return math.abs(a.area) > math.abs(b.area)
end

function math2d.GroupContoursEvenOdd(contours)
	local contour_info = {}

	for _, contour in ipairs(contours) do
		local area = math2d.GetPolygonArea(contour)

		if math.abs(area) > 1e-12 then
			local tx, ty = math2d.GetInteriorPoint(contour)
			table.insert(
				contour_info,
				{
					points = contour,
					area = area,
					test_pt = {tx, ty},
				}
			)
		end
	end

	table.sort(contour_info, sort_contour_info)
	local shells = {}

	for i, info in ipairs(contour_info) do
		local nesting = 0

		for j, other in ipairs(contour_info) do
			if i ~= j and math.abs(other.area) > math.abs(info.area) then
				if math2d.IsPointInPolygon(info.test_pt[1], info.test_pt[2], other.points) then
					nesting = nesting + 1
				end
			end
		end

		if nesting % 2 == 0 then
			table.insert(shells, {points = info.points, area = info.area, holes = {}, nesting = nesting})
		else
			for j = #shells, 1, -1 do
				if
					shells[j].nesting == nesting - 1 and
					math2d.IsPointInPolygon(info.test_pt[1], info.test_pt[2], shells[j].points)
				then
					local best_parent = shells[j]
					local hole_points = info.points

					if (info.area > 0) == (best_parent.area > 0) then
						hole_points = math2d.ReversePolygon(hole_points)
					end

					table.insert(best_parent.holes, hole_points)

					break
				end
			end
		end
	end

	return shells
end

function math2d.TriangulateContoursEvenOdd(contours)
	local shells = math2d.GroupContoursEvenOdd(contours)
	local final_triangles = {}

	for _, shell_info in ipairs(shells) do
		if #shell_info.holes == 0 then
			local triangles = math2d.TriangulateCoordinates(shell_info.points)

			for i = 1, #triangles do
				table.insert(final_triangles, triangles[i])
			end
		else
			for _, hole in ipairs(shell_info.holes) do
				local merged = shell_info.points
				local best_dist = math.huge
				local s_vertex_idx, h_vertex_idx = 1, 1

				for si = 1, #merged / 2 do
					for hi = 1, #hole / 2 do
						local si_coord = (si - 1) * 2 + 1
						local hi_coord = (hi - 1) * 2 + 1
						local dx = merged[si_coord] - hole[hi_coord]
						local dy = merged[si_coord + 1] - hole[hi_coord + 1]
						local d = dx * dx + dy * dy

						if d < best_dist then
							best_dist = d
							s_vertex_idx = si
							h_vertex_idx = hi
						end
					end
				end

				local new_points = {}
				local shell_count = #merged / 2
				local hole_count = #hole / 2

				for vi = 1, s_vertex_idx do
					local idx = (vi - 1) * 2 + 1
					table.insert(new_points, merged[idx])
					table.insert(new_points, merged[idx + 1])
				end

				for vi = 0, hole_count - 1 do
					local idx = ((h_vertex_idx - 1 + vi) % hole_count) * 2 + 1
					table.insert(new_points, hole[idx])
					table.insert(new_points, hole[idx + 1])
				end

				local h_coord = (h_vertex_idx - 1) * 2 + 1
				table.insert(new_points, hole[h_coord])
				table.insert(new_points, hole[h_coord + 1])
				local s_coord = (s_vertex_idx - 1) * 2 + 1
				table.insert(new_points, merged[s_coord])
				table.insert(new_points, merged[s_coord + 1])

				for vi = s_vertex_idx + 1, shell_count do
					local idx = (vi - 1) * 2 + 1
					table.insert(new_points, merged[idx])
					table.insert(new_points, merged[idx + 1])
				end

				merged = new_points
				shell_info.points = merged
			end

			local triangles = math2d.TriangulateCoordinates(shell_info.points)

			for i = 1, #triangles do
				table.insert(final_triangles, triangles[i])
			end
		end
	end

	return final_triangles
end

do
	local function is_ear(vertices_x, vertices_y, indices, u, v, w)
		local ax, ay = vertices_x[indices[u]], vertices_y[indices[u]]
		local bx, by = vertices_x[indices[v]], vertices_y[indices[v]]
		local cx, cy = vertices_x[indices[w]], vertices_y[indices[w]]
		local a2 = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)

		if a2 <= 1e-12 then return false end

		for i = 1, #indices do
			if i ~= u and i ~= v and i ~= w then
				local px, py = vertices_x[indices[i]], vertices_y[indices[i]]

				if
					(
						math.abs(px - ax) > 1e-12 or
						math.abs(py - ay) > 1e-12
					)
					and
					(
						math.abs(px - bx) > 1e-12 or
						math.abs(py - by) > 1e-12
					)
					and
					(
						math.abs(px - cx) > 1e-12 or
						math.abs(py - cy) > 1e-12
					)
				then
					local cp1 = (bx - ax) * (py - ay) - (by - ay) * (px - ax)
					local cp2 = (cx - bx) * (py - by) - (cy - by) * (px - bx)
					local cp3 = (ax - cx) * (py - cy) - (ay - cy) * (px - cx)

					if cp1 >= -1e-12 and cp2 >= -1e-12 and cp3 >= -1e-12 then return false end
				end
			end
		end

		return true
	end

	function math2d.TriangulateCoordinates(points)
		local vertices_x = {}
		local vertices_y = {}
		local num_vertices = 0

		for i = 1, #points, 2 do
			local x, y = points[i], points[i + 1]
			local last_x = vertices_x[num_vertices]
			local last_y = vertices_y[num_vertices]

			if
				num_vertices == 0 or
				(
					math.abs(last_x - x) > 1e-12 or
					math.abs(last_y - y) > 1e-12
				)
			then
				num_vertices = num_vertices + 1
				vertices_x[num_vertices] = x
				vertices_y[num_vertices] = y
			end
		end

		if
			num_vertices > 1 and
			math.abs(vertices_x[1] - vertices_x[num_vertices]) < 1e-12 and
			math.abs(vertices_y[1] - vertices_y[num_vertices]) < 1e-12
		then
			num_vertices = num_vertices - 1
		end

		if num_vertices < 3 then return {} end

		local area = 0

		for i = 1, num_vertices do
			local p1x, p1y = vertices_x[i], vertices_y[i]
			local p2_idx = i % num_vertices + 1
			local p2x, p2y = vertices_x[p2_idx], vertices_y[p2_idx]
			area = area + (p1x * p2y - p2x * p1y)
		end

		if math.abs(area) < 1e-12 then return {} end

		if area < 0 then
			local i = 1
			local j = num_vertices

			while i < j do
				vertices_x[i], vertices_x[j] = vertices_x[j], vertices_x[i]
				vertices_y[i], vertices_y[j] = vertices_y[j], vertices_y[i]
				i = i + 1
				j = j - 1
			end
		end

		local triangles = {}
		local num_triangles = 0
		local indices = {}

		for i = 1, num_vertices do
			indices[i] = i
		end

		local num_indices = num_vertices
		local current = 1
		local skipped = 0

		while num_indices > 3 do
			local pi = (current - 2) % num_indices + 1
			local ni = current % num_indices + 1

			if is_ear(vertices_x, vertices_y, indices, pi, current, ni) then
				local ax, ay = vertices_x[indices[pi]], vertices_y[indices[pi]]
				local bx, by = vertices_x[indices[current]], vertices_y[indices[current]]
				local cx, cy = vertices_x[indices[ni]], vertices_y[indices[ni]]
				local base = num_triangles * 6
				triangles[base + 1] = ax
				triangles[base + 2] = ay
				triangles[base + 3] = bx
				triangles[base + 4] = by
				triangles[base + 5] = cx
				triangles[base + 6] = cy
				num_triangles = num_triangles + 1
				table.remove(indices, current)
				num_indices = num_indices - 1

				if current > num_indices then current = 1 end

				skipped = 0
			else
				current = ni
				skipped = skipped + 1

				if skipped > num_indices then
					local best_i = -1
					local best_a2 = -1

					for i = 1, num_indices do
						local p_i = (i - 2) % num_indices + 1
						local n_i = i % num_indices + 1
						local bx, by = vertices_x[indices[i]], vertices_y[indices[i]]
						local ax, ay = vertices_x[indices[p_i]], vertices_y[indices[p_i]]
						local cx, cy = vertices_x[indices[n_i]], vertices_y[indices[n_i]]
						local a2 = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)

						if a2 > best_a2 then
							best_a2 = a2
							best_i = i
						end
					end

					if best_i ~= -1 then
						local i = best_i
						local p_i = (i - 2) % num_indices + 1
						local n_i = i % num_indices + 1
						local ax, ay = vertices_x[indices[p_i]], vertices_y[indices[p_i]]
						local bx, by = vertices_x[indices[i]], vertices_y[indices[i]]
						local cx, cy = vertices_x[indices[n_i]], vertices_y[indices[n_i]]
						local base = num_triangles * 6
						triangles[base + 1] = ax
						triangles[base + 2] = ay
						triangles[base + 3] = bx
						triangles[base + 4] = by
						triangles[base + 5] = cx
						triangles[base + 6] = cy
						num_triangles = num_triangles + 1
						table.remove(indices, i)
						num_indices = num_indices - 1

						if current > num_indices then current = 1 end

						skipped = 0
					else
						break
					end
				end
			end
		end

		if num_indices == 3 then
			local ax, ay = vertices_x[indices[1]], vertices_y[indices[1]]
			local bx, by = vertices_x[indices[2]], vertices_y[indices[2]]
			local cx, cy = vertices_x[indices[3]], vertices_y[indices[3]]
			local base = num_triangles * 6
			triangles[base + 1] = ax
			triangles[base + 2] = ay
			triangles[base + 3] = bx
			triangles[base + 4] = by
			triangles[base + 5] = cx
			triangles[base + 6] = cy
			num_triangles = num_triangles + 1
		end

		return triangles
	end
end

function math2d.RoundedRectangleToCoordinates(x, y, w, h, radius_x, radius_y, resolution)
	radius_x = radius_x or 0
	radius_y = radius_y or radius_x

	if not resolution then
		if math.max(radius_x, radius_y) > 20 then
			resolution = math.ceil(math.max(radius_x, radius_y) / 2)
		else
			resolution = 10
		end
	end

	if w >= 0.02 then radius_x = math.min(radius_x, w / 2 - 0.01) end

	if h >= 0.02 then radius_y = math.min(radius_y, h / 2 - 0.01) end

	local points = math.max(resolution, 1)
	local half_pi = math.pi / 2
	local angle_shift = half_pi / (points + 1)
	local coords = {}
	local phi
	phi = 0

	for i = 0, points + 2 do
		coords[(2 * i + 0) + 1] = x + radius_x * (1 - math.cos(phi))
		coords[(2 * i + 1) + 1] = y + radius_y * (1 - math.sin(phi))
		phi = phi + angle_shift
	end

	phi = half_pi

	for i = points + 2, 2 * (points + 2) do
		coords[(2 * i + 0) + 1] = x + w - radius_x * (1 + math.cos(phi))
		coords[(2 * i + 1) + 1] = y + radius_y * (1 - math.sin(phi))
		phi = phi + angle_shift
	end

	phi = 2 * half_pi

	for i = 2 * (points + 2), 3 * (points + 2) do
		coords[(2 * i + 0) + 1] = x + w - radius_x * (1 + math.cos(phi))
		coords[(2 * i + 1) + 1] = y + h - radius_y * (1 + math.sin(phi))
		phi = phi + angle_shift
	end

	phi = 3 * half_pi

	for i = 3 * (points + 2), 4 * (points + 2) do
		coords[(2 * i + 0) + 1] = x + radius_x * (1 - math.cos(phi))
		coords[(2 * i + 1) + 1] = y + h - radius_y * (1 + math.sin(phi))
		phi = phi + angle_shift
	end

	return coords
end

function math2d.EllipseToCoordinates(x, y, w, h, points)
	if not points then
		if w and h and (w + h) > 30 then
			points = math.ceil((w + h) / 2)
		else
			points = 15
		end
	end

	local two_pi = math.pi * 2

	if points <= 0 then points = 1 end

	local angle_shift = two_pi / points
	local phi = 0
	local coords = {}

	for i = 0, points - 1 do
		coords[(2 * i + 0) + 1] = x + w * math.cos(phi)
		coords[(2 * i + 1) + 1] = y + h * math.sin(phi)
		phi = phi + angle_shift
	end

	coords[(2 * points + 0) + 1] = coords[1]
	coords[(2 * points + 1) + 1] = coords[2]
	return coords
end

do
	local function create_points(coords, points, x, y, radius, phi, angle_shift, offset)
		for i = offset, points - 1 do
			coords[(2 * i + 0) + 1] = x + radius * math.cos(phi)
			coords[(2 * i + 1) + 1] = y + radius * math.sin(phi)
			phi = phi + angle_shift
		end
	end

	function math2d.ArcToCoordinates(arc_mode, x, y, radius, angle1, angle2, points)
		points = points or radius
		local angle = math.abs(angle1 - angle2)

		if angle < math.pi * 2 then points = points * angle / (2 * math.pi) end

		points = math.ceil(points)

		if points <= 0 or angle1 == angle2 then  end

		if math.abs(angle1 - angle2) >= 2 * math.pi then return end

		local angle_shift = (angle2 - angle1) / points

		if angle_shift == 0 then return end

		local phi = angle1
		local coords = {}
		local num_coords = 0

		if arc_mode == "pie" then
			coords[1] = x
			coords[2] = y
			create_points(coords, points + 3, x, y, radius, phi, angle_shift, 1)
			coords[#coords - 1] = x
			coords[#coords - 0] = y
		elseif arc_mode == "open" then
			create_points(coords, points + 1, x, y, radius, phi, angle_shift, 0)
		else
			create_points(coords, points + 2, x, y, radius, phi, angle_shift, 0)
			coords[#coords - 1] = coords[1]
			coords[#coords - 0] = coords[2]
		end

		return coords
	end
end

do
	local function edge(anchors, normals, s, len_s, ns, q, r, half_width, mode)
		if mode == "none" then
			list.insert(anchors, q)
			list.insert(anchors, q)
			list.insert(normals, ns)
			list.insert(normals, -ns)
			s = (r - q)
			len_s = s:GetLength()
			ns = s:GetNormal(half_width / len_s)
			list.insert(anchors, q)
			list.insert(anchors, q)
			list.insert(normals, -ns)
			list.insert(normals, ns)
		elseif mode == "miter" then
			local t = r - q
			local len_t = t:GetLength()
			local nt = t:GetNormal(half_width / len_t)
			list.insert(anchors, q)
			list.insert(anchors, q)
			local det = s:GetCrossed(t)

			if math.abs(det) / (len_s * len_t) < 0.05 and s:GetDot(t) > 0 then
				list.insert(normals, ns)
				list.insert(normals, -ns)
			else
				local lambda = (nt - ns):GetCrossed(t) / det
				local d = ns + s * lambda
				list.insert(normals, d)
				list.insert(normals, -d)
			end

			s = t
			ns = nt
			len_s = len_t
		elseif mode == "bevel" then
			local t = r - q
			local len_t = t:GetLength()
			local det = s:GetCrossed(t)

			if math.abs(det) / (len_s * len_t) < 0.05 and s:GetDot(t) > 0 then
				local n = t:GetNormal(half_width / len_t)
				list.insert(anchors, q)
				list.insert(anchors, q)
				list.insert(normals, n)
				list.insert(normals, -n)
				s = t
				len_s = len_t
				return s, len_s, ns
			end

			local nt = t:GetNormal(half_width / len_t)
			local lambda = (nt - ns):GetCrossed(t) / det

			if not math.isvalid(lambda) then lambda = 0 end

			local d = ns + s * lambda
			list.insert(anchors, q)
			list.insert(anchors, q)
			list.insert(anchors, q)
			list.insert(anchors, q)

			if det > 0 then
				list.insert(normals, d)
				list.insert(normals, -ns)
				list.insert(normals, d)
				list.insert(normals, -nt)
			else
				list.insert(normals, ns)
				list.insert(normals, -d)
				list.insert(normals, nt)
				list.insert(normals, -d)
			end

			s = t
			len_s = len_t
			ns = nt
		end

		return s, len_s, ns
	end

	local function line_(
		mode,
		coords,
		count,
		size_hint,
		half_width,
		pixel_size,
		draw_overdraw,
		draw_mode,
		join
	)
		local overdraw_vertex_count = 0
		local overdraw_vertex_start = 0
		local anchors = table.new(size_hint, 1)
		local normals = table.new(size_hint, 1)

		if draw_overdraw then half_width = half_width - pixel_size * 0.3 end

		if join then
			list.insert(coords, coords[1])
			list.insert(coords, coords[2])
			count = count + 2
		end

		local is_looping = (coords[1] == coords[count - 1]) and (coords[2] == coords[count])
		local s

		if is_looping then
			s = Vec2(coords[1] - coords[count - 3], coords[2] - coords[count - 2])
		else
			s = Vec2(coords[3] - coords[1], coords[4] - coords[2])
		end

		local len_s = s:GetLength()
		local ns = s:GetNormal(half_width / len_s)
		local q
		local r = Vec2(coords[1], coords[2])

		for i = 0, count - 2, 2 do
			q = r

			if i < count - 2 then
				r = Vec2(coords[i + 3], coords[i + 4])
			elseif is_looping then
				r = Vec2(coords[3], coords[4])
			else
				r = r + s
			end

			s, len_s, ns = edge(anchors, normals, s, len_s, ns, q, r, half_width, mode)
		end

		if join then
			list.remove(coords)
			list.remove(coords)
		end

		local vertex_count = #normals
		local extra_vertices = 0

		if draw_overdraw then
			if mode == "none" then
				overdraw_vertex_count = 4 * vertex_count - 2
			else
				overdraw_vertex_count = 2 * vertex_count + (is_looping and 0 or 2)
			end

			if draw_mode == "triangle_strip" then extra_vertices = 2 end
		end

		local vertices = {}

		for i = 1, vertex_count do
			vertices[i] = anchors[i] + normals[i]
		end

		if draw_overdraw then
			local overdraw = vertices
			overdraw_vertex_start = vertex_count + extra_vertices

			if mode == "none" then
				for i = 2, vertex_count + 3 - 1, 4 do
					local s = vertices[i + 1] - vertices[i + 3 + 1]
					local t = vertices[i + 1] - vertices[i + 1 + 1]
					s:Normalize(pixel_size)
					t:Normalize(pixel_size)
					local k = 4 * (-2)
					k = k + overdraw_vertex_start
					k = k + 1
					i = i + 1
					overdraw[k] = vertices[i]
					overdraw[k + 1] = vertices[i] + s + t
					overdraw[k + 2] = vertices[i + 1] + s - t
					overdraw[k + 3] = vertices[i + 1]
					overdraw[k + 4] = vertices[i + 1]
					overdraw[k + 5] = vertices[i + 1] + s - t
					overdraw[k + 6] = vertices[i + 2] - s - t
					overdraw[k + 7] = vertices[i + 2]
					overdraw[k + 8] = vertices[i + 2]
					overdraw[k + 9] = vertices[i + 2] - s - t
					overdraw[k + 10] = vertices[i + 3] - s + t
					overdraw[k + 11] = vertices[i + 3]
					overdraw[k + 12] = vertices[i + 3]
					overdraw[k + 13] = vertices[i + 3] - s + t
					overdraw[k + 14] = vertices[i] + s + t
					overdraw[k + 15] = vertices[i]
				end
			else
				for i = 0, vertex_count - 1 - 1, 2 do
					overdraw[overdraw_vertex_start + i + 1] = vertices[i + 1]
					overdraw[overdraw_vertex_start + i + 1 + 1] = vertices[i + 1] + normals[i + 1] * (pixel_size / normals[i + 1]:GetLength())
				end

				for i = 0, vertex_count - 1 - 1, 2 do
					local k = vertex_count - i - 1
					overdraw[overdraw_vertex_start + vertex_count + i + 1] = vertices[k]
					overdraw[overdraw_vertex_start + vertex_count + i + 1 + 1] = vertices[k + 1] + normals[k + 1] * (pixel_size / normals[i + 1]:GetLength())
				end

				if not is_looping then
					local spacer = (overdraw[overdraw_vertex_start + 1 + 1] - overdraw[overdraw_vertex_start + 3 + 1])
					spacer:Normalize(pixel_size)
					overdraw[overdraw_vertex_start + 1 + 1] = overdraw[overdraw_vertex_start + 1 + 1] + spacer
					spacer = (
							overdraw[overdraw_vertex_start + vertex_count - 1] - overdraw[overdraw_vertex_start + vertex_count - 3]
						)
					spacer:Normalize(pixel_size)
					overdraw[overdraw_vertex_start + vertex_count - 1 + 1] = overdraw[overdraw_vertex_start + vertex_count - 1 + 1] + spacer
					overdraw[overdraw_vertex_start + vertex_count + 1 + 1] = overdraw[overdraw_vertex_start + vertex_count + 1 + 1] + spacer
					overdraw[overdraw_vertex_start + overdraw_vertex_count - 2 + 1] = overdraw[overdraw_vertex_start + 0 + 1]
					overdraw[overdraw_vertex_start + overdraw_vertex_count - 1 + 1] = overdraw[overdraw_vertex_start + 1 + 1]
				end
			end
		end

		if extra_vertices ~= 0 then
			vertices[vertex_count + 0 + 1] = vertices[vertex_count - 1 + 1]
			vertices[vertex_count + 1 + 1] = vertices[overdraw_vertex_start + 1]
		end

		return vertices, overdraw_vertex_start + overdraw_vertex_count
	end

	function math2d.CoordinatesToLines(coords, width, join, mode, pixel_size, draw_overdraw)
		width = width * 0.5
		local draw_mode

		if mode == "none" then
			draw_mode = "triangles"
		else
			draw_mode = "triangle_strip"
		end

		local count = #coords

		if mode == "miter" then
			return draw_mode,
			line_(mode, coords, count, count, width, pixel_size, draw_overdraw, draw_mode, join),
			nil
		elseif mode == "bevel" then
			return draw_mode,
			line_(
				mode,
				coords,
				count,
				2 * count - 4,
				width,
				pixel_size,
				draw_overdraw,
				draw_mode,
				join
			),
			nil
		elseif mode == "none" then
			local vertices, overdraw_count = line_(
				mode,
				coords,
				count,
				2 * count - 4,
				width,
				pixel_size,
				draw_overdraw,
				draw_mode,
				join
			)

			for i = 0, #vertices - 4 - 1 do
				vertices[i + 1] = vertices[i + 2 + 1]
			end

			list.remove(vertices, #vertices)
			local total_vertex_count = #vertices

			if draw_overdraw then total_vertex_count = overdraw_count end

			local num_indices = (total_vertex_count / 4) * 6
			local indices = {}

			for i = 0, (num_indices / 6) - 1 do
				indices[(i * 6 + 0) + 1] = i * 4 + 0
				indices[(i * 6 + 1) + 1] = i * 4 + 1
				indices[(i * 6 + 2) + 1] = i * 4 + 2
				indices[(i * 6 + 3) + 1] = i * 4 + 0
				indices[(i * 6 + 4) + 1] = i * 4 + 2
				indices[(i * 6 + 5) + 1] = i * 4 + 3
			end

			return draw_mode, vertices, indices
		end
	end
end

do
	local META = objects.CreateTemplate("render2d_bezier_curve")

	function math2d.CreateBezierCurve(coordinates)
		local self = META:CreateObject()
		self.polygons = coordinates
		return self
	end

	function META:Translate(t)
		for i, p in ipairs(self.polygons) do
			p.x = p.x + t.x
			p.y = p.y + t.x
		end
	end

	function META:Rotate(phi, center)
		center = center or Vec2(0, 0)
		local c = math.cos(phi)
		local s = math.sin(phi)

		for i, p in ipairs(self.polygons) do
			local vx = p.x - center.x
			local vy = p.y - center.y
			p.x = center.x * vx - s * vy + center.x
			p.y = s * vx + c * vy + center.y
		end
	end

	function META:Scale(scale, center)
		center = center or Vec2(0, 0)

		for i, p in ipairs(self.polygons) do
			p.x = (p.x - center.x) * scale.x + center.x
			p.y = (p.y - center.y) * scale.y + center.y
		end
	end

	function META:SetControlPoint(idx, point)
		self.polygons[idx] = point
	end

	function META:GetControlPoint(idx)
		return self.polygons[idx]
	end

	function META:InsertControlPoint(idx, point)
		list.insert(self.polygons, idx, point)
	end

	function META:RemoveControlPoint(idx)
		list.remove(self.polygons, idx)
	end

	function META:GetControlPointCount()
		return #self.polygons
	end

	function META:GetDegree()
		return #self.polygons
	end

	function META:GetDerivative()
		local diff = {}
		local degree = self:GetDegree()

		for i = 1, #self.polygons - 1 do
			diff[i] = (self.polygons[i + 1] - self.polygons[i]) * degree
		end

		return math2d.CreateBezierCurve(diff)
	end

	function META:Evaluate(t)
		if t < 0 or t > 1 then
			error("Invalid evaluation parameter: must be between 0 and 1", 2)
		end

		if #self.polygons < 2 then
			error("Invalid Bezier curve: Not enough control points.", 2)
		end

		local points = table.copy(self.polygons)

		for step = 2, #points do
			for i = 1, #self.polygons - step do
				points[i] = points[i] * (1 - t) + points[i + 1] * t
			end
		end

		return points[1]
	end

	function META:GetSegment(start, stop)
		local points = table.copy(self.polygons)
		local left = {}
		local right = {}

		for step = 2, #points do
			list.insert(left, points[i])

			for i = 1, #self.polygons - step do
				points[i] = points[i] + (points[i + 1] - points[i]) * stop
			end
		end

		list.insert(left, points[1])
		local s = start / stop

		for step = 2, #left do
			list.insert(right, left[#left - step])

			for i = 1, #self.polygons - step do
				left[i] = left[i] + (left[i + 1] - left[i]) * stop
			end
		end

		list.insert(right, left[1])
		local rev = {}
		local i2 = #right

		for i = 1, #right do
			rev[i2] = right[i]
			i2 = i2 - 1
		end

		return math2d.CreateBezierCurve(rev)
	end

	local function subdivide(polygons, k)
		if k <= 0 then return polygons end

		local left = {}
		local right = {}

		for step = 1, #polygons - 1 do
			list.insert(left, polygons[1])
			list.insert(right, polygons[#polygons - step + 1])

			for i = 0, #polygons - step - 1 do
				i = i + 1
				polygons[i] = (polygons[i] + polygons[i + 1]) * 0.5
			end
		end

		list.insert(left, polygons[1])
		list.insert(right, polygons[1])
		subdivide(left, k - 1)
		subdivide(right, k - 1)

		for i = 1, #left do
			polygons[i] = left[i]
		end

		for i = 1, #right - 1 do
			polygons[(i - 1 + #left) + 1] = right[(#right - i - 1) + 1]
		end

		return polygons
	end

	function META:CreateCoordinates(accuracy, start, stop)
		accuracy = accuracy or 5
		local vertices = table.copy(self.polygons)
		subdivide(vertices, accuracy)

		if not start and not stop then
			local out = {}

			for i, p in ipairs(vertices) do
				list.insert(out, p.x)
				list.insert(out, p.y)
			end

			return out
		end

		if start == stop then
			table.clear(vertices)
			return vertices
		end

		local count = #vertices
		local start_idx
		local stop_idx

		if start < stop then
			start_idx = math.clamp(math.round(start * count), 1, count)
			stop_idx = math.clamp(math.round(stop * count + 0.5), 1, count)
		elseif start > stop then
			start_idx = math.clamp(math.round(stop * count + 0.5), 1, count)
			stop_idx = math.clamp(math.round(start * count), 1, count)
		end

		local out = {}

		for i = start_idx, stop_idx do
			list.insert(out, vertices[i].x)
			list.insert(out, vertices[i].y)
		end

		return out
	end

	META:Register()
end

do
	local ARC_STEP = math.pi / 12
	local EPSILON = 1e-6
	local angles

	local function sort_by_angle(a, b)
		return angles[a] < angles[b]
	end

	local function push(out, x, y)
		local count = #out
		out[count + 1] = x
		out[count + 2] = y
	end

	local function append_arc(out, cx, cy, radius, angle, sweep)
		local steps = math.ceil(math.abs(sweep) / ARC_STEP)

		for i = 1, steps - 1 do
			local a = angle + sweep * i / steps
			push(out, cx + math.cos(a) * radius, cy + math.sin(a) * radius)
		end
	end

	local function append_cap(out, x, y, dx, dy, half, cap)
		if cap == "round" then
			append_arc(out, x, y, half, math.atan2(dx, -dy), -math.pi)
		elseif cap == "square" then
			push(out, x - dy * half + dx * half, y + dx * half + dy * half)
			push(out, x + dy * half + dx * half, y - dx * half + dy * half)
		end
	end

	local function offset_cycle(xs, ys, uturn, n, half, cap, join, miter_limit)
		local out = {}
		local dx, dy, length = {}, {}, {}

		for i = 1, n do
			local j = i % n + 1
			local ex, ey = xs[j] - xs[i], ys[j] - ys[i]
			local len = math.sqrt(ex * ex + ey * ey)
			dx[i] = ex / len
			dy[i] = ey / len
			length[i] = len
		end

		for i = 1, n do
			local a = (i - 2) % n + 1
			local ax, ay, bx, by = dx[a], dy[a], dx[i], dy[i]
			local x, y = xs[i], ys[i]
			local oax, oay, obx, oby = -ay * half, ax * half, -by * half, bx * half

			if uturn[i] then
				push(out, x + oax, y + oay)
				append_cap(out, x, y, ax, ay, half, cap)
				push(out, x + obx, y + oby)
			else
				local cross = ax * by - ay * bx
				local dot = ax * bx + ay * by

				if math.abs(cross) < EPSILON and dot > 0 then
					push(out, x + oax, y + oay)
				elseif cross > 0 then
					if half * cross / (1 + dot) <= math.min(length[a], length[i]) then
						local k = 1 / (1 + dot)
						push(out, x + (oax + obx) * k, y + (oay + oby) * k)
					else
						push(out, x + oax, y + oay)
						push(out, x, y)
						push(out, x + obx, y + oby)
					end
				elseif join == "round" then
					push(out, x + oax, y + oay)
					append_arc(out, x, y, half, math.atan2(oay, oax), -math.abs(math.atan2(cross, dot)))
					push(out, x + obx, y + oby)
				elseif join == "miter" and (1 + dot) * miter_limit * miter_limit >= 2 then
					local k = 1 / (1 + dot)
					push(out, x + (oax + obx) * k, y + (oay + oby) * k)
				else
					push(out, x + oax, y + oay)
					push(out, x + obx, y + oby)
				end
			end
		end

		return out
	end

	local NO_SEGMENTS = {}

	local function segment_cells(out, m, cell, x0, y0, p)
		local q = (p + 1) % m
		local ax, ay, bx, by = out[2 * p + 1], out[2 * p + 2], out[2 * q + 1], out[2 * q + 2]
		return math.floor((math.min(ax, bx) - x0) / cell),
		math.floor((math.min(ay, by) - y0) / cell),
		math.floor((math.max(ax, bx) - x0) / cell),
		math.floor((math.max(ay, by) - y0) / cell)
	end

	local function remove_loop(out)
		local m = #out / 2
		local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
		local length = 0

		for p = 0, m - 1 do
			local q = (p + 1) % m
			local x, y = out[2 * p + 1], out[2 * p + 2]
			x0, y0, x1, y1 = math.min(x0, x), math.min(y0, y), math.max(x1, x), math.max(y1, y)
			length = length + math.abs(out[2 * q + 1] - x) + math.abs(out[2 * q + 2] - y)
		end

		local cell = math.max(length / m * 2, (x1 - x0 + y1 - y0) / 1024, 1e-9)
		local columns = math.floor((x1 - x0) / cell) + 1
		local grid = {}

		for p = 0, m - 1 do
			local cx0, cy0, cx1, cy1 = segment_cells(out, m, cell, x0, y0, p)

			for cy = cy0, cy1 do
				for cx = cx0, cx1 do
					local key = cy * columns + cx
					local list = grid[key]

					if not list then
						list = {}
						grid[key] = list
					end

					list[#list + 1] = p
				end
			end
		end

		for p = 0, m - 1 do
			local q = (p + 1) % m
			local x1, y1, x2, y2 = out[2 * p + 1], out[2 * p + 2], out[2 * q + 1], out[2 * q + 2]
			local best_step, best_t, best_r
			local cx0, cy0, cx1, cy1 = segment_cells(out, m, cell, x0, y0, p)

			for cy = cy0, cy1 do
				for cx = cx0, cx1 do
					for _, r in ipairs(grid[cy * columns + cx] or NO_SEGMENTS) do
						local step = (r - p) % m

						if step >= 2 and step <= m - 2 and (not best_step or step < best_step) then
							local s = (r + 1) % m
							local x3, y3, x4, y4 = out[2 * r + 1], out[2 * r + 2], out[2 * s + 1], out[2 * s + 2]
							local d = (x2 - x1) * (y4 - y3) - (y2 - y1) * (x4 - x3)

							if math.abs(d) > 1e-12 then
								local t = ((x3 - x1) * (y4 - y3) - (y3 - y1) * (x4 - x3)) / d
								local u = ((x3 - x1) * (y2 - y1) - (y3 - y1) * (x2 - x1)) / d

								if t > 1e-6 and t < 1 - 1e-6 and u > 1e-6 and u < 1 - 1e-6 then
									best_step, best_t, best_r = step, t, r
								end
							end
						end
					end
				end
			end

			if best_step then
				local r, s = best_r, (best_r + 1) % m
				local result = {x1 + best_t * (x2 - x1), y1 + best_t * (y2 - y1)}
				local k, last = s, p

				if best_step > m / 2 then k, last = q, r end

				while true do
					push(result, out[2 * k + 1], out[2 * k + 2])

					if k == last then break end

					k = (k + 1) % m
				end

				return result
			end
		end
	end

	function math2d.StrokePolylines(polylines, width, cap, join, miter_limit)
		local half = width / 2
		local vertex_ids, vx, vy, vertex_count = {}, {}, {}, 0
		local seen_edges = {}
		local from, to, half_edge_count = {}, {}, 0

		for _, points in ipairs(polylines) do
			local previous

			for i = 1, #points, 2 do
				local x, y = points[i], points[i + 1]
				local key = math.floor(x * 1000 + 0.5) .. "," .. math.floor(y * 1000 + 0.5)
				local id = vertex_ids[key]

				if not id then
					vertex_count = vertex_count + 1
					id = vertex_count
					vertex_ids[key] = id
					vx[id] = x
					vy[id] = y
				end

				if previous and previous ~= id then
					local edge_key = math.min(previous, id) * 65536 + math.max(previous, id)

					if not seen_edges[edge_key] then
						seen_edges[edge_key] = true
						from[half_edge_count + 1] = previous
						to[half_edge_count + 1] = id
						from[half_edge_count + 2] = id
						to[half_edge_count + 2] = previous
						half_edge_count = half_edge_count + 2
					end
				end

				previous = id
			end
		end

		local outgoing, slot = {}, {}
		angles = {}

		for h = 1, half_edge_count do
			local a, b = from[h], to[h]
			angles[h] = math.atan2(vy[b] - vy[a], vx[b] - vx[a])
			local list = outgoing[a]

			if not list then
				list = {}
				outgoing[a] = list
			end

			list[#list + 1] = h
		end

		for _, list in pairs(outgoing) do
			table.sort(list, sort_by_angle)

			for index, h in ipairs(list) do
				slot[h] = index
			end
		end

		angles = nil
		local contours = {}
		local visited = {}

		for start = 1, half_edge_count do
			if not visited[start] then
				local walk, count = {}, 0
				local h = start

				repeat
					visited[h] = true
					count = count + 1
					walk[count] = h
					local list = outgoing[to[h]]
					h = list[slot[h % 2 == 1 and h + 1 or h - 1] - 1] or list[#list]				
				until h == start

				local xs, ys, uturn = {}, {}, {}

				for i = 1, count do
					local current = walk[i]
					local previous = walk[(i - 2) % count + 1]
					xs[i] = vx[from[current]]
					ys[i] = vy[from[current]]
					uturn[i] = current == (previous % 2 == 1 and previous + 1 or previous - 1)
				end

				local outline = offset_cycle(xs, ys, uturn, count, half, cap, join, miter_limit)

				while true do
					local trimmed = remove_loop(outline)

					if not trimmed then break end

					outline = trimmed
				end

				contours[#contours + 1] = outline
			end
		end

		return contours
	end
end

return math2d
