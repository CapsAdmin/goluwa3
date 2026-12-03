local Vec3 = import("goluwa/structs/vec3.lua")
local trees = import("lua/foliage/trees.lua")
local banana = {}
local cos, sin, rad, max, min, ceil, abs = math.cos, math.sin, math.rad, math.max, math.min, math.ceil, math.abs

local function smoothstep(a, b, x)
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

banana.Smoothstep = smoothstep

local function blade_shape(t, exponent, bias)
	return (1 - abs(2 * t ^ bias - 1) ^ exponent) ^ (1 / exponent)
end

local function cuts_for_half(rng, leaf)
	local cuts = {}
	local count = math.floor(leaf.tears * leaf.length * rng:Range(0.6, 1.4) + rng:Next())

	for _ = 1, count do
		cuts[#cuts + 1] = {
			v = rng:Range(0.08, 0.96),
			root = 1 - rng:Range(leaf.tear_depth[1], leaf.tear_depth[2]),
		}
	end

	table.sort(cuts, function(a, b)
		return a.v < b.v
	end)

	local out = {{v = 0, root = 1}}

	for _, cut in ipairs(cuts) do
		if cut.v - out[#out].v > 0.025 then out[#out + 1] = cut end
	end

	if 1 - out[#out].v < 0.025 then out[#out] = nil end

	out[#out + 1] = {v = 1, root = 1}
	return out
end

local function ramp(s, root)
	if root >= 1 then return 0 end

	return math.clamp((s - root) / (1 - root), 0, 1)
end

function banana.AddLeaf(mesh, rng, spine, side0, leaf)
	local first_vertex, first_index = mesh:GetVertexCount(), mesh:GetIndexCount()
	local columns = leaf.columns
	local arc_x, arc_y = {[0] = 0}, {[0] = 0}

	for j = 1, columns do
		local angle = leaf.fold - leaf.curl * (j - 0.5) / columns
		arc_x[j] = arc_x[j - 1] + cos(angle) / columns
		arc_y[j] = arc_y[j - 1] + sin(angle) / columns
	end

	local half_width = leaf.length * leaf.width * 0.5
	local gap = leaf.tear_gap / leaf.length
	local wave_scale = leaf.length / leaf.wave_length * math.pi * 2
	local outer_chain = mesh:GetChain()
	mesh:SetChain(unpack(trees.Chain(spine)))

	for _, sign in ipairs{1, -1} do
		local cuts = cuts_for_half(rng, leaf)
		local wave_phase = rng:Next() * math.pi * 2
		local wave_phase2 = rng:Next() * math.pi * 2
		local warp_phase = {rng:Next() * math.pi * 2, rng:Next() * math.pi * 2}
		local swell_phase = {rng:Next() * math.pi * 2, rng:Next() * math.pi * 2}
		local wave = leaf.edge_wave * (
				1 + leaf.wave_tension * max(1 - (#cuts - 2) / 4, 0)
			) / max(half_width, 0.01)

		for c = 1, #cuts - 1 do
			local low, high = cuts[c], cuts[c + 1]
			local free_root = max(low.root, high.root)
			local strip_phase = rng:Next()
			local strip_angle = rng:Next() < leaf.strip_hang and
				rad(rng:Range(leaf.strip_hang_angle[1], leaf.strip_hang_angle[2])) or
				rad(rng:Next() ^ 2 * leaf.strip_droop)
			local strip_twist = rad(rng:Range(-10, 10))
			local root_j = free_root * columns
			local root_j0 = math.floor(min(root_j, columns - 1))
			local root_k = root_j - root_j0
			local root_x = arc_x[root_j0] + (arc_x[root_j0 + 1] - arc_x[root_j0]) * root_k
			local root_y = arc_y[root_j0] + (arc_y[root_j0 + 1] - arc_y[root_j0]) * root_k
			local rows = max(1, ceil((high.v - low.v) * max(leaf.rows, leaf.length / leaf.wave_length * 6)))
			local max_gap = (high.v - low.v) * 0.3
			local grid = {}

			for r = 0, rows do
				local u = r / rows
				local row = {}
				grid[r] = row

				for j = 0, columns do
					local s = j / columns
					local free = ramp(s, free_root)
					local v_low = low.v + min(gap, max_gap) * ramp(s, low.root)
					local v_high = high.v - min(gap, max_gap) * ramp(s, high.root)
					local t = math.clamp(v_low + (v_high - v_low) * u + leaf.vein_slant * s, 0, 1)
					local pos, dir, _, reach = trees.Sample(spine, leaf.blade_start + t * (1 - leaf.blade_start))
					local side = (side0 - dir * side0:GetDot(dir)):GetNormalized():GetRotated(dir, leaf.twist * t)
					local up = side:GetCross(dir)
					local h = half_width * blade_shape(t, leaf.blade_shape, leaf.blade_bias)
					local phase = t * wave_scale + wave_phase + leaf.wave_warp * (
							sin(t * 5 + warp_phase[1]) + 0.5 * sin(t * 12 + warp_phase[2])
						)
					local swell = math.clamp(
						0.55 + 0.5 * sin(t * 4.4 + swell_phase[1]) + 0.3 * sin(t * 10 + swell_phase[2]),
						0.05,
						1.4
					)
					local y = arc_y[j] + wave * s * s * smoothstep(0, 0.15, t) * swell * (
							sin(phase) + 0.35 * sin(t * wave_scale * 0.55 + wave_phase2)
						)
					local offset = side * (sign * arc_x[j] * h) + up * (y * h)

					if free > 0 then
						local root = side * (sign * root_x * h) + up * (root_y * h)
						offset = root + (
								offset - root
							):GetRotated(dir, sign * free * (strip_angle + strip_twist * (u - 0.5)))
					end

					local p = pos + offset
					local midrib_stiffness = trees.Stiffness(reach, leaf.flex)
					local stiffness = max(trees.StiffnessAlong(midrib_stiffness, offset, leaf.flex) - free * leaf.strip_flex, 0)
					mesh:SetColor(
						min(t * (0.3 + 0.7 * s) + free * 0.5, 1),
						leaf.phase + (strip_phase - leaf.phase) * free,
						stiffness
					)
					row[j] = mesh:Vertex(p.x, p.y, p.z, up.x, up.y, up.z, 0.5 + 0.5 * sign * s, t)
				end
			end

			for r = 0, rows - 1 do
				for j = 0, columns - 1 do
					local a, b, c, d = grid[r][j], grid[r + 1][j], grid[r + 1][j + 1], grid[r][j + 1]

					if sign > 0 then mesh:Quad(a, d, c, b) else mesh:Quad(a, b, c, d) end
				end
			end
		end
	end

	mesh:BuildNormals(first_vertex, first_index)
	mesh:WeldNormals(first_vertex)
	mesh:RestoreChain(outer_chain)
end

local function sub_spine(spine, t_start, t_end, radius_start, radius_end)
	local pos, dir, _, reach = trees.Sample(spine, t_start)
	local points = {{pos = pos, dir = dir, t = t_start, reach = reach}}

	for _, point in ipairs(spine) do
		if point.t >= t_end then break end

		if point.t > t_start then points[#points + 1] = point end
	end

	pos, dir, _, reach = trees.Sample(spine, t_end)
	points[#points + 1] = {pos = pos, dir = dir, t = t_end, reach = reach}
	local out = {}

	for i, point in ipairs(points) do
		local k = (i - 1) / max(#points - 1, 1)
		out[i] = {
			pos = point.pos,
			dir = point.dir,
			t = point.t,
			reach = point.reach,
			radius = radius_start + (radius_end - radius_start) * k,
		}
	end

	return out
end

banana.SubSpine = sub_spine

local function stem_frame(points, t)
	local pos, dir, radius = trees.Sample(points, math.clamp(t, 0, 1))
	local e1 = (Vec3(1, 0, 0) - dir * dir.x):GetNormalized()
	return pos, radius, e1, e1:GetCross(dir)
end

function banana.AddSheath(mesh, rng, points, stem_length, sheath)
	local first_vertex, first_index = mesh:GetVertexCount(), mesh:GetIndexCount()
	local length = (sheath.t1 - sheath.t0) * stem_length
	local strip_span = sheath.span / sheath.strips
	local rows = sheath.rows

	for strip = 1, sheath.strips do
		local a_center = sheath.yaw - sheath.span / 2 + (strip - 0.5) * strip_span
		local half = strip_span * 0.5 * (sheath.strips > 1 and rng:Range(0.75, 0.95) or 1)
		local attach = sheath.strips > 1 and rng:Range(0.6, 0.9) or 1
		local top = sheath.strips > 1 and rng:Range(0.85, 1) or 1
		local hangs = rng:Next() < sheath.hang
		local bend = sheath.peel * rng:Range(0.2, 1) * rad(hangs and 165 or 55)
		local phase = rng:Next()
		local u_offset, v_offset = rng:Next(), rng:Next()
		local grid = {}
		local radial_offset, height = 0, 0

		for r = 0, rows do
			local v = top * r / rows

			if r > 0 then
				local theta = v <= attach and 0 or bend * ((v - attach) / (1 - attach)) ^ 1.5
				local step = length * top / rows
				radial_offset = radial_offset + sin(theta) * step
				height = height + cos(theta) * step
			end

			local open = sheath.collar_span and smoothstep(0.55, 1, v) or 0
			local width = half * (
					1 - 0.75 * smoothstep(top * 0.75, top, v) * (
						sheath.strips > 1 and
						1 or
						0
					)
				) * (
					1 + (
						sheath.strips > 1 and
						rng:Range(-0.12, 0.12) or
						0
					)
				)

			if sheath.collar_span then
				width = width + (sheath.collar_span * 0.5 - width) * open
			end

			local axis, radius, e1, e2 = stem_frame(points, sheath.t0 + height / stem_length)
			radius = radius + sheath.layer + radial_offset + sheath.flare * open * open
			local flex = min(radial_offset / 0.25, 1)
			mesh:SetColor(flex, phase, 1 - 0.85 * flex)
			local row = {}
			grid[r] = row

			for j = 0, sheath.columns do
				local a = a_center + (j / sheath.columns * 2 - 1) * width
				local radial = e1 * cos(a) + e2 * sin(a)
				local p = axis + radial * radius
				row[j] = mesh:Vertex(
					p.x,
					p.y,
					p.z,
					radial.x,
					radial.y,
					radial.z,
					u_offset + (a - a_center) * radius / sheath.tile,
					v_offset + height / sheath.tile
				)
			end
		end

		for r = 0, rows - 1 do
			for j = 0, sheath.columns - 1 do
				mesh:Quad(grid[r][j], grid[r + 1][j], grid[r + 1][j + 1], grid[r][j + 1])
			end
		end
	end

	mesh:BuildNormals(first_vertex, first_index)
	local axis, radius, e1, e2 = stem_frame(points, sheath.t1)
	return axis + (
			e1 * cos(sheath.yaw) + e2 * sin(sheath.yaw)
		) * (
			radius + sheath.layer + sheath.flare
		)
end

return banana
