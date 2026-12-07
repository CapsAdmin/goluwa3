local sqrt, floor, min, max, abs = math.sqrt, math.floor, math.min, math.max, math.abs
local lint = {}
local WELD = 1e5
local CELL = 0.1
local CAP_COS = math.cos(math.rad(175))

local function cell_key(ix, iy, iz)
	return ((ix + 4096) * 8192 + (iy + 4096)) * 8192 + (iz + 4096)
end

function lint.Geometry(parts)
	local px, py, pz = {}, {}, {}
	local tris, tri_part, tri_normal = {}, {}, {}
	local weld = {}
	local count = 0

	for part_index, part in ipairs(parts) do
		if not part.planar_card and part.mesh:GetLODLevel() == 0 then
			local packed = part.mesh.packed
			local vertices, indices = packed.vertices, packed.indices
			local map = {}

			for i = 0, packed.vertex_count - 1 do
				local p = vertices[i].position
				local x, y, z = p[0], p[1], p[2]
				local key = floor(x * WELD + 0.5) .. "," .. floor(y * WELD + 0.5) .. "," .. floor(z * WELD + 0.5)
				local id = weld[key]

				if not id then
					count = count + 1
					id = count
					weld[key] = id
					px[id], py[id], pz[id] = x, y, z
				end

				map[i] = id
			end

			for i = 0, packed.index_count - 1, 3 do
				local t = #tri_part + 1
				local a, b, c = indices[i], indices[i + 1], indices[i + 2]
				tris[t * 3 - 2], tris[t * 3 - 1], tris[t * 3] = map[a], map[b], map[c]
				tri_part[t] = part_index
				local na, nb, nc = vertices[a].normal, vertices[b].normal, vertices[c].normal
				tri_normal[t * 3 - 2] = na[0] + nb[0] + nc[0]
				tri_normal[t * 3 - 1] = na[1] + nb[1] + nc[1]
				tri_normal[t * 3] = na[2] + nb[2] + nc[2]
			end
		end
	end

	local parent = {}

	for i = 1, count do
		parent[i] = i
	end

	local function find(i)
		while parent[i] ~= i do
			parent[i] = parent[parent[i]]
			i = parent[i]
		end

		return i
	end

	for t = 1, #tri_part do
		local a, b, c = find(tris[t * 3 - 2]), find(tris[t * 3 - 1]), find(tris[t * 3])
		parent[b] = a
		parent[find(c)] = a
	end

	local island_of, islands = {}, {}

	for i = 1, count do
		local root = find(i)
		local island = island_of[root]

		if not island then
			island = #islands + 1
			island_of[root] = island
			islands[island] = {
				min_x = math.huge,
				min_y = math.huge,
				min_z = math.huge,
				max_x = -math.huge,
				max_y = -math.huge,
				max_z = -math.huge,
				triangles = 0,
			}
		end

		island_of[i] = island
		local s = islands[island]
		s.min_x, s.max_x = min(s.min_x, px[i]), max(s.max_x, px[i])
		s.min_y, s.max_y = min(s.min_y, py[i]), max(s.max_y, py[i])
		s.min_z, s.max_z = min(s.min_z, pz[i]), max(s.max_z, pz[i])
	end

	for t = 1, #tri_part do
		local s = islands[island_of[tris[t * 3 - 2]]]
		s.triangles = s.triangles + 1
		s.part = s.part or tri_part[t]
	end

	return {
		x = px,
		y = py,
		z = pz,
		vertex_count = count,
		triangles = tris,
		triangle_count = #tri_part,
		triangle_part = tri_part,
		triangle_normal = tri_normal,
		island_of = island_of,
		islands = islands,
	}
end

local function triangle_grid(geo, pad)
	local grid = {}
	local x, y, z, tris = geo.x, geo.y, geo.z, geo.triangles

	for t = 1, geo.triangle_count do
		local a, b, c = tris[t * 3 - 2], tris[t * 3 - 1], tris[t * 3]
		local x0 = floor((min(x[a], x[b], x[c]) - pad) / CELL)
		local x1 = floor((max(x[a], x[b], x[c]) + pad) / CELL)
		local y0 = floor((min(y[a], y[b], y[c]) - pad) / CELL)
		local y1 = floor((max(y[a], y[b], y[c]) + pad) / CELL)
		local z0 = floor((min(z[a], z[b], z[c]) - pad) / CELL)
		local z1 = floor((max(z[a], z[b], z[c]) + pad) / CELL)

		for ix = x0, x1 do
			for iy = y0, y1 do
				for iz = z0, z1 do
					local key = cell_key(ix, iy, iz)
					local cell = grid[key]

					if not cell then
						cell = {}
						grid[key] = cell
					end

					cell[#cell + 1] = t
				end
			end
		end
	end

	return grid
end

local function point_triangle_distance_sq(px, py, pz, ax, ay, az, bx, by, bz, cx, cy, cz)
	local abx, aby, abz = bx - ax, by - ay, bz - az
	local acx, acy, acz = cx - ax, cy - ay, cz - az
	local apx, apy, apz = px - ax, py - ay, pz - az
	local d1 = abx * apx + aby * apy + abz * apz
	local d2 = acx * apx + acy * apy + acz * apz
	local qx, qy, qz

	if d1 <= 0 and d2 <= 0 then
		qx, qy, qz = ax, ay, az
	else
		local bpx, bpy, bpz = px - bx, py - by, pz - bz
		local d3 = abx * bpx + aby * bpy + abz * bpz
		local d4 = acx * bpx + acy * bpy + acz * bpz

		if d3 >= 0 and d4 <= d3 then
			qx, qy, qz = bx, by, bz
		else
			local cpx, cpy, cpz = px - cx, py - cy, pz - cz
			local d5 = abx * cpx + aby * cpy + abz * cpz
			local d6 = acx * cpx + acy * cpy + acz * cpz
			local vc = d1 * d4 - d3 * d2
			local vb = d5 * d2 - d1 * d6
			local va = d3 * d6 - d5 * d4

			if d6 >= 0 and d5 <= d6 then
				qx, qy, qz = cx, cy, cz
			elseif vc <= 0 and d1 >= 0 and d3 <= 0 then
				local v = d1 / (d1 - d3)
				qx, qy, qz = ax + abx * v, ay + aby * v, az + abz * v
			elseif vb <= 0 and d2 >= 0 and d6 <= 0 then
				local w = d2 / (d2 - d6)
				qx, qy, qz = ax + acx * w, ay + acy * w, az + acz * w
			elseif va <= 0 and (d4 - d3) >= 0 and (d5 - d6) >= 0 then
				local w = (d4 - d3) / ((d4 - d3) + (d5 - d6))
				qx, qy, qz = bx + (cx - bx) * w, by + (cy - by) * w, bz + (cz - bz) * w
			else
				local denom = va + vb + vc

				if denom == 0 then
					qx, qy, qz = ax, ay, az
				else
					local v, w = vb / denom, vc / denom
					qx, qy, qz = ax + abx * v + acx * w, ay + aby * v + acy * w, az + abz * v + acz * w
				end
			end
		end
	end

	return (px - qx) ^ 2 + (py - qy) ^ 2 + (pz - qz) ^ 2
end

local function segment_crosses_triangle(ox, oy, oz, ex, ey, ez, ax, ay, az, bx, by, bz, cx, cy, cz)
	local dx, dy, dz = ex - ox, ey - oy, ez - oz
	local e1x, e1y, e1z = bx - ax, by - ay, bz - az
	local e2x, e2y, e2z = cx - ax, cy - ay, cz - az
	local hx, hy, hz = dy * e2z - dz * e2y, dz * e2x - dx * e2z, dx * e2y - dy * e2x
	local det = e1x * hx + e1y * hy + e1z * hz
	local scale = sqrt(
		(
				e1x * e1x + e1y * e1y + e1z * e1z
			) * (
				e2x * e2x + e2y * e2y + e2z * e2z
			) * (
				dx * dx + dy * dy + dz * dz
			)
	)

	if abs(det) <= 1e-9 * scale then return false end

	local inv = 1 / det
	local sx, sy, sz = ox - ax, oy - ay, oz - az
	local u = (sx * hx + sy * hy + sz * hz) * inv

	if u <= 1e-6 or u >= 1 - 1e-6 then return false end

	local qx, qy, qz = sy * e1z - sz * e1y, sz * e1x - sx * e1z, sx * e1y - sy * e1x
	local v = (dx * qx + dy * qy + dz * qz) * inv

	if v <= 1e-6 or u + v >= 1 - 1e-6 then return false end

	local t = (e2x * qx + e2y * qy + e2z * qz) * inv
	return t > 1e-6 and t < 1 - 1e-6
end

local function segment_segment_distance_sq(p1x, p1y, p1z, q1x, q1y, q1z, p2x, p2y, p2z, q2x, q2y, q2z)
	local d1x, d1y, d1z = q1x - p1x, q1y - p1y, q1z - p1z
	local d2x, d2y, d2z = q2x - p2x, q2y - p2y, q2z - p2z
	local rx, ry, rz = p1x - p2x, p1y - p2y, p1z - p2z
	local a = d1x * d1x + d1y * d1y + d1z * d1z
	local e = d2x * d2x + d2y * d2y + d2z * d2z
	local f = d2x * rx + d2y * ry + d2z * rz
	local s, t

	if a == 0 and e == 0 then
		s, t = 0, 0
	elseif a == 0 then
		s, t = 0, math.clamp(f / e, 0, 1)
	else
		local c = d1x * rx + d1y * ry + d1z * rz

		if e == 0 then
			s, t = math.clamp(-c / a, 0, 1), 0
		else
			local b = d1x * d2x + d1y * d2y + d1z * d2z
			local denom = a * e - b * b
			s = denom > 0 and math.clamp((b * f - c * e) / denom, 0, 1) or 0
			t = (b * s + f) / e

			if t < 0 then
				s, t = math.clamp(-c / a, 0, 1), 0
			elseif t > 1 then
				s, t = math.clamp((b - c) / a, 0, 1), 1
			end
		end
	end

	return (
			p1x + d1x * s - p2x - d2x * t
		) ^ 2 + (
			p1y + d1y * s - p2y - d2y * t
		) ^ 2 + (
			p1z + d1z * s - p2z - d2z * t
		) ^ 2
end

function lint.Contacts(geo, gap, touch)
	local gap_sq, touch_sq = gap * gap, touch < 0 and -1 or touch * touch
	local grid = triangle_grid(geo, gap)
	local x, y, z, tris, island_of = geo.x, geo.y, geo.z, geo.triangles, geo.island_of
	local island_count = #geo.islands
	local distance_sq, crossing = {}, {}
	local box = {}

	for t = 1, geo.triangle_count do
		local a, b, c = tris[t * 3 - 2], tris[t * 3 - 1], tris[t * 3]
		local o = t * 6
		box[o - 5], box[o - 4] = min(x[a], x[b], x[c]) - gap, max(x[a], x[b], x[c]) + gap
		box[o - 3], box[o - 2] = min(y[a], y[b], y[c]) - gap, max(y[a], y[b], y[c]) + gap
		box[o - 1], box[o] = min(z[a], z[b], z[c]) - gap, max(z[a], z[b], z[c]) + gap
	end

	for i = 1, geo.vertex_count do
		local vx, vy, vz, island = x[i], y[i], z[i], island_of[i]

		for ix = floor((vx - gap) / CELL), floor((vx + gap) / CELL) do
			for iy = floor((vy - gap) / CELL), floor((vy + gap) / CELL) do
				for iz = floor((vz - gap) / CELL), floor((vz + gap) / CELL) do
					local cell = grid[cell_key(ix, iy, iz)]

					if cell then
						for k = 1, #cell do
							local t = cell[k]
							local o = t * 6

							if
								vx >= box[o - 5] and
								vx <= box[o - 4] and
								vy >= box[o - 3] and
								vy <= box[o - 2] and
								vz >= box[o - 1] and
								vz <= box[o]
							then
								local a, b, c = tris[t * 3 - 2], tris[t * 3 - 1], tris[t * 3]
								local other = island_of[a]

								if other ~= island then
									local pair = min(island, other) * island_count + max(island, other)
									local best = distance_sq[pair] or gap_sq

									if best > touch_sq then
										local d = point_triangle_distance_sq(vx, vy, vz, x[a], y[a], z[a], x[b], y[b], z[b], x[c], y[c], z[c])

										if d < best then distance_sq[pair] = d end
									end
								end
							end
						end
					end
				end
			end
		end
	end

	local seen = {}

	for t = 1, geo.triangle_count do
		for e = 0, 2 do
			local i, j = tris[t * 3 - 2 + e], tris[t * 3 - 2 + (e + 1) % 3]
			local edge = min(i, j) * (geo.vertex_count + 1) + max(i, j)

			if not seen[edge] then
				seen[edge] = true
				local island = island_of[i]
				local ox, oy, oz, ex, ey, ez = x[i], y[i], z[i], x[j], y[j], z[j]
				local x0, x1, y0, y1, z0, z1 = min(ox, ex), max(ox, ex), min(oy, ey), max(oy, ey), min(oz, ez), max(oz, ez)

				for ix = floor(x0 / CELL), floor(x1 / CELL) do
					for iy = floor(y0 / CELL), floor(y1 / CELL) do
						for iz = floor(z0 / CELL), floor(z1 / CELL) do
							local cell = grid[cell_key(ix, iy, iz)]

							if cell then
								for k = 1, #cell do
									local s = cell[k]
									local o = s * 6

									if
										x1 >= box[o - 5] and
										x0 <= box[o - 4] and
										y1 >= box[o - 3] and
										y0 <= box[o - 2] and
										z1 >= box[o - 1] and
										z0 <= box[o]
									then
										local a, b, c = tris[s * 3 - 2], tris[s * 3 - 1], tris[s * 3]
										local other = island_of[a]

										if other ~= island then
											local pair = min(island, other) * island_count + max(island, other)
											local best = distance_sq[pair] or gap_sq

											if not crossing[pair] and best > touch_sq then
												local ax, ay, az, bx, by, bz, cx, cy, cz = x[a], y[a], z[a], x[b], y[b], z[b], x[c], y[c], z[c]

												if
													segment_crosses_triangle(ox, oy, oz, ex, ey, ez, ax, ay, az, bx, by, bz, cx, cy, cz)
												then
													crossing[pair] = true
												else
													local d = min(
														segment_segment_distance_sq(ox, oy, oz, ex, ey, ez, ax, ay, az, bx, by, bz),
														segment_segment_distance_sq(ox, oy, oz, ex, ey, ez, bx, by, bz, cx, cy, cz),
														segment_segment_distance_sq(ox, oy, oz, ex, ey, ez, cx, cy, cz, ax, ay, az)
													)

													if d < best then distance_sq[pair] = d end
												end
											end
										end
									end
								end
							end
						end
					end
				end
			end
		end
	end

	local contacts = {}

	for pair, d in pairs(distance_sq) do
		contacts[pair] = sqrt(d)
	end

	for pair in pairs(crossing) do
		contacts[pair] = -1
	end

	return contacts, island_count
end

function lint.Crossings(parts)
	local geo = lint.Geometry(parts)
	local contacts, island_count = lint.Contacts(geo, 0, -1)
	local crossings = {}

	for pair in pairs(contacts) do
		local a, b = floor(pair / island_count), pair % island_count

		if b == 0 then a, b = a - 1, island_count end

		crossings[a .. " " .. b] = geo.islands[a]
	end

	return crossings, geo.islands
end

function lint.Check(parts, options)
	local gap, touch, mounts = options.gap, options.touch, options.mounts
	local geo = lint.Geometry(parts)
	local x, y, z, tris, normals = geo.x, geo.y, geo.z, geo.triangles, geo.triangle_normal
	local findings = {}
	local caps, flipped = {}, {}

	for t = 1, geo.triangle_count do
		local a, b, c = tris[t * 3 - 2], tris[t * 3 - 1], tris[t * 3]
		local abx, aby, abz = x[b] - x[a], y[b] - y[a], z[b] - z[a]
		local acx, acy, acz = x[c] - x[a], y[c] - y[a], z[c] - z[a]
		local bcx, bcy, bcz = x[c] - x[b], y[c] - y[b], z[c] - z[b]
		local ab, ac, bc = abx * abx + aby * aby + abz * abz,
		acx * acx + acy * acy + acz * acz,
		bcx * bcx + bcy * bcy + bcz * bcz
		local part = geo.triangle_part[t]

		if ab == 0 or ac == 0 or bc == 0 then
			caps[part] = (caps[part] or 0) + 1
		else
			local cos_a = (abx * acx + aby * acy + abz * acz) / sqrt(ab * ac)
			local cos_b = -(abx * bcx + aby * bcy + abz * bcz) / sqrt(ab * bc)
			local cos_c = (acx * bcx + acy * bcy + acz * bcz) / sqrt(ac * bc)

			if min(cos_a, cos_b, cos_c) < CAP_COS then
				caps[part] = (caps[part] or 0) + 1
			else
				local nx, ny, nz = acy * abz - acz * aby, acz * abx - acx * abz, acx * aby - acy * abx
				local length = sqrt(nx * nx + ny * ny + nz * nz)
				local sx, sy, sz = normals[t * 3 - 2], normals[t * 3 - 1], normals[t * 3]
				local smooth = sqrt(sx * sx + sy * sy + sz * sz)

				if
					length > 0 and
					smooth > 0 and
					(
						nx * sx + ny * sy + nz * sz
					) / (
						length * smooth
					) < -0.2
				then
					flipped[part] = (flipped[part] or 0) + 1
				end
			end
		end
	end

	local function part_name(part)
		local mesh = parts[part].mesh
		return mesh:GetName() or ("part " .. part)
	end

	for part, count in pairs(caps) do
		findings[#findings + 1] = string.format(
			"%s: %d degenerate or needle triangles (an angle over 175 degrees)",
			part_name(part),
			count
		)
	end

	for part, count in pairs(flipped) do
		findings[#findings + 1] = string.format("%s: %d triangles face away from their normals", part_name(part), count)
	end

	local contacts, island_count = lint.Contacts(geo, gap, touch)
	local islands = geo.islands
	local parent = {}

	for i = 0, #islands do
		parent[i] = i
	end

	local function find(i)
		while parent[i] ~= i do
			parent[i] = parent[parent[i]]
			i = parent[i]
		end

		return i
	end

	for pair, d in pairs(contacts) do
		if d <= touch then
			local a, b = floor(pair / island_count), pair % island_count

			if b == 0 then a, b = a - 1, island_count end

			parent[find(a)] = find(b)
		end
	end

	if mounts[1] then
		local low_x, low_y, low_z, high_x, high_y, high_z = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge

		for _, island in ipairs(islands) do
			low_x, high_x = min(low_x, island.min_x), max(high_x, island.max_x)
			low_y, high_y = min(low_y, island.min_y), max(high_y, island.max_y)
			low_z, high_z = min(low_z, island.min_z), max(high_z, island.max_z)
		end

		for i, island in ipairs(islands) do
			for _, side in ipairs(mounts) do
				if
					side == "-x" and
					island.min_x <= low_x + touch or
					side == "+x" and
					island.max_x >= high_x - touch or
					side == "-y" and
					island.min_y <= low_y + touch or
					side == "+y" and
					island.max_y >= high_y - touch or
					side == "-z" and
					island.min_z <= low_z + touch or
					side == "+z" and
					island.max_z >= high_z - touch
				then
					parent[find(i)] = find(0)
				end
			end
		end
	else
		local largest = 1

		for i, island in ipairs(islands) do
			if island.triangles > islands[largest].triangles then largest = i end
		end

		parent[find(largest)] = find(0)
	end

	local root = find(0)

	for i, island in ipairs(islands) do
		if find(i) ~= root then
			findings[#findings + 1] = string.format(
				"%s: piece of %d triangles at (%.3f %.3f %.3f) is not held by the rest of the model",
				part_name(island.part),
				island.triangles,
				(island.min_x + island.max_x) / 2,
				(island.min_y + island.max_y) / 2,
				(island.min_z + island.max_z) / 2
			)
		end
	end

	for pair, d in pairs(contacts) do
		if d > touch and d <= gap then
			local a, b = floor(pair / island_count), pair % island_count

			if b == 0 then a, b = a - 1, island_count end

			if find(a) ~= root or find(b) ~= root then
				local s, o = islands[a], islands[b]
				findings[#findings + 1] = string.format(
					"%s and %s: pieces at (%.3f %.3f %.3f) and (%.3f %.3f %.3f) are %.2f mm apart",
					part_name(s.part),
					part_name(o.part),
					(s.min_x + s.max_x) / 2,
					(s.min_y + s.max_y) / 2,
					(s.min_z + s.max_z) / 2,
					(o.min_x + o.max_x) / 2,
					(o.min_y + o.max_y) / 2,
					(o.min_z + o.max_z) / 2,
					d * 1000
				)
			end
		end
	end

	table.sort(findings)
	return findings
end

return lint
