local ffi = require("ffi")
local sqrt, floor, ceil, max, min, abs = math.sqrt, math.floor, math.ceil, math.max, math.min, math.abs
local clock = os.clock
local CLUSTER_TRIS = 128
local GROUP_CLUSTERS = 16
local ERROR_SCALE = 1.25
local MAX_GROUP_TRIS = GROUP_CLUSTERS * CLUSTER_TRIS
local hierarchy = {}

local function select_nth(ids, key, lo, hi, nth)
	hi = hi - 1

	while lo < hi do
		local pivot = key[ids[floor((lo + hi) / 2)]]
		local i, j = lo, hi

		while i <= j do
			while key[ids[i]] < pivot do
				i = i + 1
			end

			while key[ids[j]] > pivot do
				j = j - 1
			end

			if i <= j then
				ids[i], ids[j] = ids[j], ids[i]
				i = i + 1
				j = j - 1
			end
		end

		if nth <= j then
			hi = j
		elseif nth >= i then
			lo = i
		else
			return
		end
	end
end

local function kd_split(ids, kx, ky, kz, lo, hi, max_items, runs)
	local count = hi - lo
	local k = ceil(count / max_items)

	if k <= 1 then
		runs[#runs + 1] = lo
		runs[#runs + 1] = hi
		return
	end

	local x0, y0, z0, x1, y1, z1 = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge

	for i = lo, hi - 1 do
		local id = ids[i]
		local x, y, z = kx[id], ky[id], kz[id]

		if x < x0 then x0 = x end

		if x > x1 then x1 = x end

		if y < y0 then y0 = y end

		if y > y1 then y1 = y end

		if z < z0 then z0 = z end

		if z > z1 then z1 = z end
	end

	local dx, dy, dz = x1 - x0, y1 - y0, z1 - z0
	local key = dx >= dy and dx >= dz and kx or (dy >= dz and ky or kz)
	local left = floor(count * floor(k / 2) / k + 0.5)
	local nth = lo + left
	select_nth(ids, key, lo, hi, nth)
	kd_split(ids, kx, ky, kz, lo, nth, max_items, runs)
	kd_split(ids, kx, ky, kz, nth, hi, max_items, runs)
end

local function bounding_sphere(mesh, tris, n)
	local mx, my, mz = mesh.x, mesh.y, mesh.z
	local count = n * 3
	local p0 = tris[0]
	local best, p1 = -1, p0

	for i = 0, count - 1 do
		local v = tris[i]
		local dx, dy, dz = mx[v] - mx[p0], my[v] - my[p0], mz[v] - mz[p0]
		local d = dx * dx + dy * dy + dz * dz

		if d > best then best, p1 = d, v end
	end

	best = -1
	local p2 = p1

	for i = 0, count - 1 do
		local v = tris[i]
		local dx, dy, dz = mx[v] - mx[p1], my[v] - my[p1], mz[v] - mz[p1]
		local d = dx * dx + dy * dy + dz * dz

		if d > best then best, p2 = d, v end
	end

	local cx, cy, cz = (mx[p1] + mx[p2]) / 2, (my[p1] + my[p2]) / 2, (mz[p1] + mz[p2]) / 2
	local r = sqrt(best) / 2

	for _ = 1, 2 do
		for i = 0, count - 1 do
			local v = tris[i]
			local dx, dy, dz = mx[v] - cx, my[v] - cy, mz[v] - cz
			local d = sqrt(dx * dx + dy * dy + dz * dz)

			if d > r then
				local new_r = (r + d) / 2
				local t = (new_r - r) / d
				cx, cy, cz, r = cx + dx * t, cy + dy * t, cz + dz * t, new_r
			end
		end
	end

	return {cx, cy, cz, r * (1 + 1e-9) + 1e-12}
end

local function make_clusters(mesh, tris, n, level, out, isl)
	local cx, cy, cz = ffi.new("double[?]", n), ffi.new("double[?]", n), ffi.new("double[?]", n)
	local ids = ffi.new("int32_t[?]", n)
	local mx, my, mz = mesh.x, mesh.y, mesh.z

	for t = 0, n - 1 do
		local a, b, c = tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]
		cx[t] = (mx[a] + mx[b] + mx[c]) / 3
		cy[t] = (my[a] + my[b] + my[c]) / 3
		cz[t] = (mz[a] + mz[b] + mz[c]) / 3
		ids[t] = t
	end

	local runs = {}
	kd_split(ids, cx, cy, cz, 0, n, CLUSTER_TRIS, runs)
	local made = {}

	for r = 1, #runs, 2 do
		local lo, hi = runs[r], runs[r + 1]
		local count = hi - lo
		local ctris = ffi.new("uint32_t[?]", count * 3)

		for i = 0, count - 1 do
			local t = ids[lo + i]
			ctris[i * 3], ctris[i * 3 + 1], ctris[i * 3 + 2] = tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]
		end

		local cisl

		if isl then
			cisl = ffi.new("uint32_t[?]", count)

			for i = 0, count - 1 do
				cisl[i] = isl[ids[lo + i]]
			end
		end

		local cluster = {
			n = count,
			tris = ctris,
			isl = cisl,
			level = level,
			id = #out + 1,
			err_self = 0,
			err_parent = math.huge,
		}
		out[#out + 1] = cluster
		made[#made + 1] = cluster
	end

	return made
end

-- 0 if x is 0 or less and 1 if it is more, without a branch
local function above(x)
	return min(max(x, 0) * 1e300 * 1e300, 1)
end

-- the squared distance of p from a triangle and the closest place on it. All that it can be closest to is worked out, and the
-- first that it is gets a share of 1 and the others of 0, as the loops around it do not compile with branches
-- ("register coalescing too complex")
local function point_tri_dist2(px, py, pz, ax, ay, az, bx, by, bz, cx, cy, cz)
	local abx, aby, abz = bx - ax, by - ay, bz - az
	local acx, acy, acz = cx - ax, cy - ay, cz - az
	local apx, apy, apz = px - ax, py - ay, pz - az
	local d1, d2 = abx * apx + aby * apy + abz * apz, acx * apx + acy * apy + acz * apz
	local bpx, bpy, bpz = px - bx, py - by, pz - bz
	local d3, d4 = abx * bpx + aby * bpy + abz * bpz, acx * bpx + acy * bpy + acz * bpz
	local cpx, cpy, cpz = px - cx, py - cy, pz - cz
	local d5, d6 = abx * cpx + aby * cpy + abz * cpz, acx * cpx + acy * cpy + acz * cpz
	local va, vb, vc = d3 * d6 - d5 * d4, d5 * d2 - d1 * d6, d1 * d4 - d3 * d2
	-- the corners a and b, the edge ab, the corner c, the edges ac and bc, and what is left is inside
	local left = above(max(d1, d2))
	local is_a = 1 - left
	local other = above(max(-d3, d4 - d3))
	local is_b = left * (1 - other)
	left = left * other
	other = above(max(vc, -d1, d3))
	local is_ab = left * (1 - other)
	left = left * other
	other = above(max(-d6, d5 - d6))
	local is_c = left * (1 - other)
	left = left * other
	other = above(max(vb, -d2, d6))
	local is_ac = left * (1 - other)
	left = left * other
	other = above(max(va, d3 - d4, d6 - d5))
	local is_bc = left * (1 - other)
	left = left * other
	-- how far along the edges, where a length of 0 is taken for 1
	local length = d1 - d3
	local v = d1 / (length + (1 - above(abs(length)))) * is_ab
	length = d2 - d6
	local w = d2 / (length + (1 - above(abs(length)))) * is_ac
	length = (d4 - d3) + (d5 - d6)
	local u = (d4 - d3) / (length + (1 - above(abs(length)))) * is_bc
	length = va + vb + vc
	local denom = 1 / (length + (1 - above(abs(length)))) * left
	v, w = v + vb * denom, w + vc * denom
	local from_b = is_b + is_bc
	local from_a = 1 - from_b - is_c
	local qx = ax * from_a + bx * from_b + cx * is_c + abx * v + acx * w + (cx - bx) * u
	local qy = ay * from_a + by * from_b + cy * is_c + aby * v + acy * w + (cy - by) * u
	local qz = az * from_a + bz * from_b + cz * is_c + abz * v + acz * w + (cz - bz) * u
	local dx, dy, dz = px - qx, py - qy, pz - qz
	return dx * dx + dy * dy + dz * dz, qx, qy, qz
end

local MAXT = MAX_GROUP_TRIS + 64
local MAXV = MAXT * 3
local SLOTS = MAXT * 16
local HEAP = 1 << 18
local S = {
	gid = ffi.new("int32_t[?]", MAXV),
	lock = ffi.new("uint8_t[?]", MAXV),
	valive = ffi.new("uint8_t[?]", MAXV),
	q = ffi.new("double[?]", MAXV * 10),
	qw = ffi.new("double[?]", MAXV),
	ver = ffi.new("int32_t[?]", MAXV),
	dev = ffi.new("double[?]", MAXV),
	vhead = ffi.new("int32_t[?]", MAXV),
	slot_next = ffi.new("int32_t[?]", SLOTS),
	slot_tri = ffi.new("int32_t[?]", SLOTS),
	ta = ffi.new("int32_t[?]", MAXT),
	tb = ffi.new("int32_t[?]", MAXT),
	tc = ffi.new("int32_t[?]", MAXT),
	talive = ffi.new("uint8_t[?]", MAXT),
	tseen = ffi.new("int32_t[?]", MAXT),
	mark1 = ffi.new("int32_t[?]", MAXV),
	mark2 = ffi.new("int32_t[?]", MAXV),
	mark3 = ffi.new("int32_t[?]", MAXV),
	scratch = ffi.new("int32_t[?]", 4096),
	scratch2 = ffi.new("int32_t[?]", 4096),
	tisl = ffi.new("int32_t[?]", MAXT),
	vi = ffi.new("int32_t[?]", MAXV * 4),
	vw = ffi.new("int32_t[?]", MAXV * 4),
	vic = ffi.new("uint8_t[?]", MAXV),
	udev = ffi.new("double[?]", MAXV),
	bdev = ffi.new("double[?]", MAXV),
	bb = ffi.new("double[24]"),
	ndev = ffi.new("double[?]", MAXV),
	bd = ffi.new("double[4]"),
	bu = ffi.new("double[4]"),
	bv = ffi.new("double[4]"),
	bnx = ffi.new("double[4]"),
	bny = ffi.new("double[4]"),
	bnz = ffi.new("double[4]"),
	bok = ffi.new("uint8_t[4]"),
	hcost = ffi.new("double[?]", HEAP),
	hfrom = ffi.new("int32_t[?]", HEAP),
	hto = ffi.new("int32_t[?]", HEAP),
	hvf = ffi.new("int32_t[?]", HEAP),
	hvt = ffi.new("int32_t[?]", HEAP),
}
local stamp = 0
local vdev, vdev_new
local tstamp = 0
local local_of
local UV_TOL = 0.01
local NORMAL_TOL = 0.35
local BEND_TOL = 0.15
local BEND_VALUES = 6
local SWEEP_STEPS = 4
local vuv, vuv_new, vnd, vnd_new, vbd, vbd_new
local vshared, vowner, vfrozen

local function simplify(mesh, tris, isl, nt, target, stats, mode)
	assert(nt <= MAXT, "group too big")
	mode = mode or 0
	local hardlock = mesh.hardlock
	local uv_tol = mode == 0 and UV_TOL or UV_TOL * 4
	local normal_tol = mode == 0 and NORMAL_TOL or NORMAL_TOL * 2
	local attrs = mesh.wlookup ~= nil
	local nisl = mesh.nisl
	local wlookup = mesh.wlookup
	local wu, wv, wnx, wny, wnz = mesh.wu, mesh.wv, mesh.wnx, mesh.wny, mesh.wnz
	local lockpos = mesh.lockpos
	local mx, my, mz = mesh.x, mesh.y, mesh.z
	local gid, lock, valive, q, qw, ver, vhead, dev = S.gid, S.lock, S.valive, S.q, S.qw, S.ver, S.vhead, S.dev
	local slot_next, slot_tri, ta, tb, tc, talive, tseen = S.slot_next, S.slot_tri, S.ta, S.tb, S.tc, S.talive, S.tseen
	local mark1, mark2, mark3, scratch, scratch2 = S.mark1, S.mark2, S.mark3, S.scratch, S.scratch2
	local hcost, hfrom, hto, hvf, hvt = S.hcost, S.hfrom, S.hto, S.hvf, S.hvt
	local tisl, vi, vw, vic, udev, ndev = S.tisl, S.vi, S.vw, S.vic, S.udev, S.ndev
	local bd, bu, bv, bnx, bny, bnz, bok = S.bd, S.bu, S.bv, S.bnx, S.bny, S.bnz, S.bok
	local bdev, bb, wbend = S.bdev, S.bb, mesh.wbend
	local nv = 0
	local slots = 0

	for t = 0, nt - 1 do
		local ti = attrs and isl[t] or 0
		tisl[t] = ti

		for k = 0, 2 do
			local g = tris[t * 3 + k]
			local l = local_of[g]

			if l < 0 then
				l = nv
				nv = nv + 1
				local_of[g] = l
				gid[l] = g
				valive[l] = 1
				lock[l] = (
						(
							hardlock and
							hardlock[g] == 1
						)
						or
						(
							mode < 2 and
							lockpos and
							lockpos[g]
						)
					)
					and
					1 or
					0
				ver[l] = 0
				vhead[l] = -1
				qw[l] = 0
				dev[l] = vdev[g]
				udev[l] = vuv[g]
				bdev[l] = vbd[g]
				ndev[l] = vnd[g]
				vic[l] = 0

				for c = 0, 9 do
					q[l * 10 + c] = 0
				end
			end

			if attrs then
				local count = vic[l]
				local found = false

				for j = 0, count - 1 do
					if vi[l * 4 + j] == ti then
						found = true

						break
					end
				end

				if not found then
					if count < 4 then
						vi[l * 4 + count] = ti
						vw[l * 4 + count] = wlookup[g * nisl + ti] or -1
						vic[l] = count + 1
					elseif mode < 2 then
						lock[l] = 1
					end
				end
			end

			if k == 0 then ta[t] = l elseif k == 1 then tb[t] = l else tc[t] = l end
		end

		talive[t] = 1
		tseen[t] = 0
	end

	for t = 0, nt - 1 do
		for k = 0, 2 do
			local v = k == 0 and ta[t] or (k == 1 and tb[t] or tc[t])
			slot_tri[slots] = t
			slot_next[slots] = vhead[v]
			vhead[v] = slots
			slots = slots + 1
		end
	end

	local edges, edge_tri = {}, {}

	for t = 0, nt - 1 do
		local a, b, c = ta[t], tb[t], tc[t]
		local pa, pb, pc = gid[a], gid[b], gid[c]
		local e1x, e1y, e1z = mx[pb] - mx[pa], my[pb] - my[pa], mz[pb] - mz[pa]
		local e2x, e2y, e2z = mx[pc] - mx[pa], my[pc] - my[pa], mz[pc] - mz[pa]
		local nx, ny, nz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x
		local len = sqrt(nx * nx + ny * ny + nz * nz)

		if len > 0 then
			local area = len * 0.5
			nx, ny, nz = nx / len, ny / len, nz / len
			local d = -(nx * mx[pa] + ny * my[pa] + nz * mz[pa])

			for k = 0, 2 do
				local v = k == 0 and a or (k == 1 and b or c)
				local o = v * 10
				q[o] = q[o] + area * nx * nx
				q[o + 1] = q[o + 1] + area * nx * ny
				q[o + 2] = q[o + 2] + area * nx * nz
				q[o + 3] = q[o + 3] + area * ny * ny
				q[o + 4] = q[o + 4] + area * ny * nz
				q[o + 5] = q[o + 5] + area * nz * nz
				q[o + 6] = q[o + 6] + area * d * nx
				q[o + 7] = q[o + 7] + area * d * ny
				q[o + 8] = q[o + 8] + area * d * nz
				q[o + 9] = q[o + 9] + area * d * d
				qw[v] = qw[v] + area
			end
		end

		for k = 0, 2 do
			local u = k == 0 and a or (k == 1 and b or c)
			local w = k == 0 and b or (k == 1 and c or a)
			local key = min(u, w) * 8192 + max(u, w)
			edges[key] = (edges[key] or 0) + 1
			edge_tri[key] = t
		end
	end

	-- an open edge adds the plane through it at a right angle to its triangle, so sliding along the edge is free and
	-- pulling it inward costs: without it the plane quadrics let a strip fold across its width at no cost
	for key, count in pairs(edges) do
		if count == 1 then
			local u, w = floor(key / 8192), key % 8192
			local t = edge_tri[key]
			local pa, pb, pc = gid[ta[t]], gid[tb[t]], gid[tc[t]]
			local e1x, e1y, e1z = mx[pb] - mx[pa], my[pb] - my[pa], mz[pb] - mz[pa]
			local e2x, e2y, e2z = mx[pc] - mx[pa], my[pc] - my[pa], mz[pc] - mz[pa]
			local nx, ny, nz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x
			local pu, pw = gid[u], gid[w]
			local ex, ey, ez = mx[pw] - mx[pu], my[pw] - my[pu], mz[pw] - mz[pu]
			local bx, by, bz = ey * nz - ez * ny, ez * nx - ex * nz, ex * ny - ey * nx
			local len = sqrt(bx * bx + by * by + bz * bz)

			if len > 0 then
				bx, by, bz = bx / len, by / len, bz / len
				local d = -(bx * mx[pu] + by * my[pu] + bz * mz[pu])
				local weight = ex * ex + ey * ey + ez * ez

				for _, v in ipairs{u, w} do
					local o = v * 10
					q[o] = q[o] + weight * bx * bx
					q[o + 1] = q[o + 1] + weight * bx * by
					q[o + 2] = q[o + 2] + weight * bx * bz
					q[o + 3] = q[o + 3] + weight * by * by
					q[o + 4] = q[o + 4] + weight * by * bz
					q[o + 5] = q[o + 5] + weight * bz * bz
					q[o + 6] = q[o + 6] + weight * d * bx
					q[o + 7] = q[o + 7] + weight * d * by
					q[o + 8] = q[o + 8] + weight * d * bz
					q[o + 9] = q[o + 9] + weight * d * d
				end
			end
		end
	end

	for key, count in pairs(edges) do
		if count ~= 2 then
			local u, w = floor(key / 8192), key % 8192

			if mode == 0 or count > 2 then
				lock[u] = 1
				lock[w] = 1
			else
				if vshared[gid[u]] == 1 then lock[u] = 1 end

				if vshared[gid[w]] == 1 then lock[w] = 1 end
			end
		end
	end

	local heap_size = 0

	local function heap_push(cost, from, to)
		assert(heap_size < HEAP - 1, "heap full")
		local i = heap_size
		heap_size = heap_size + 1

		while i > 0 do
			local p = floor((i - 1) / 2)

			if hcost[p] <= cost then break end

			hcost[i], hfrom[i], hto[i], hvf[i], hvt[i] = hcost[p], hfrom[p], hto[p], hvf[p], hvt[p]
			i = p
		end

		hcost[i], hfrom[i], hto[i], hvf[i], hvt[i] = cost, from, to, ver[from], ver[to]
	end

	local function heap_pop()
		local cost, from, to, vf, vt = hcost[0], hfrom[0], hto[0], hvf[0], hvt[0]
		heap_size = heap_size - 1
		local last_cost, last_from, last_to, last_vf, last_vt = hcost[heap_size], hfrom[heap_size], hto[heap_size], hvf[heap_size], hvt[heap_size]
		local i = 0

		while true do
			local c = i * 2 + 1

			if c >= heap_size then break end

			if c + 1 < heap_size and hcost[c + 1] < hcost[c] then c = c + 1 end

			if hcost[c] >= last_cost then break end

			hcost[i], hfrom[i], hto[i], hvf[i], hvt[i] = hcost[c], hfrom[c], hto[c], hvf[c], hvt[c]
			i = c
		end

		if heap_size > 0 then
			hcost[i], hfrom[i], hto[i], hvf[i], hvt[i] = last_cost, last_from, last_to, last_vf, last_vt
		end

		return cost, from, to, vf, vt
	end

	local function eval(a, b, p)
		local oa, ob = a * 10, b * 10
		local px, py, pz = mx[gid[p]], my[gid[p]], mz[gid[p]]
		local a00, a01, a02 = q[oa] + q[ob], q[oa + 1] + q[ob + 1], q[oa + 2] + q[ob + 2]
		local a11, a12, a22 = q[oa + 3] + q[ob + 3], q[oa + 4] + q[ob + 4], q[oa + 5] + q[ob + 5]
		local b0, b1, b2, c = q[oa + 6] + q[ob + 6],
		q[oa + 7] + q[ob + 7],
		q[oa + 8] + q[ob + 8],
		q[oa + 9] + q[ob + 9]
		local e = a00 * px * px + 2 * a01 * px * py + 2 * a02 * px * pz + a11 * py * py + 2 * a12 * py * pz + a22 * pz * pz + 2 * (
				b0 * px + b1 * py + b2 * pz
			) + c
		local w = qw[a] + qw[b]
		return w > 0 and max(e, 0) / w or 0
	end

	local function push_edge(a, b)
		local best, from, to = math.huge
		local lock_a, lock_b = lock[a] == 1, lock[b] == 1

		if lock_a and lock_b then return end

		if not lock_a then best, from, to = eval(a, b, b), a, b end

		if not lock_b then
			local c = eval(a, b, a)

			if c < best then best, from, to = c, b, a end
		end

		heap_push(best, from, to)
	end

	local function gather(v, out)
		tstamp = tstamp + 1
		local count = 0
		local s = vhead[v]

		while s >= 0 do
			local t = slot_tri[s]

			if
				talive[t] == 1 and
				tseen[t] ~= tstamp and
				(
					ta[t] == v or
					tb[t] == v or
					tc[t] == v
				)
			then
				tseen[t] = tstamp
				out[count] = t
				count = count + 1
			end

			s = slot_next[s]
		end

		return count
	end

	local function wedge_in(l, island)
		for j = 0, vic[l] - 1 do
			if vi[l * 4 + j] == island then return vw[l * 4 + j] end
		end

		return -1
	end

	local fx, fy, fz, pe_d2, pe_from

	local function consider(a, b, c, island)
		local pa, pb, pc = gid[a], gid[b], gid[c]
		local ax, ay, az, bx, by, bz, cx, cy, cz = mx[pa], my[pa], mz[pa], mx[pb], my[pb], mz[pb], mx[pc], my[pc], mz[pc]
		local dd, qx, qy, qz = point_tri_dist2(fx, fy, fz, ax, ay, az, bx, by, bz, cx, cy, cz)

		if dd < pe_d2 then pe_d2 = dd end

		if not attrs then return end

		for j = 0, vic[pe_from] - 1 do
			if vi[pe_from * 4 + j] == island and dd < bd[j] then
				bd[j] = dd
				local v0x, v0y, v0z = bx - ax, by - ay, bz - az
				local v1x, v1y, v1z = cx - ax, cy - ay, cz - az
				local v2x, v2y, v2z = qx - ax, qy - ay, qz - az
				local d00, d01, d11 = v0x * v0x + v0y * v0y + v0z * v0z,
				v0x * v1x + v0y * v1y + v0z * v1z,
				v1x * v1x + v1y * v1y + v1z * v1z
				local d20, d21 = v2x * v0x + v2y * v0y + v2z * v0z, v2x * v1x + v2y * v1y + v2z * v1z
				local denom = d00 * d11 - d01 * d01
				local u1, w1 = 0, 0

				if abs(denom) > 1e-30 then
					u1 = (d11 * d20 - d01 * d21) / denom
					w1 = (d00 * d21 - d01 * d20) / denom
				end

				local u0 = 1 - u1 - w1
				local wa, wb, wc = wedge_in(a, island), wedge_in(b, island), wedge_in(c, island)

				if wa >= 0 and wb >= 0 and wc >= 0 then
					bok[j] = 1
					bu[j] = u0 * wu[wa] + u1 * wu[wb] + w1 * wu[wc]
					bv[j] = u0 * wv[wa] + u1 * wv[wb] + w1 * wv[wc]
					bnx[j] = u0 * wnx[wa] + u1 * wnx[wb] + w1 * wnx[wc]
					bny[j] = u0 * wny[wa] + u1 * wny[wb] + w1 * wny[wc]
					bnz[j] = u0 * wnz[wa] + u1 * wnz[wb] + w1 * wnz[wc]

					if wbend then
						for k = 0, BEND_VALUES - 1 do
							bb[j * BEND_VALUES + k] = u0 * wbend[wa * BEND_VALUES + k] + u1 * wbend[wb * BEND_VALUES + k] + w1 * wbend[wc * BEND_VALUES + k]
						end
					end
				else
					bok[j] = 0
				end
			end
		end
	end

	local function nearest_old(px, py, pz, count_from, count_to, enough)
		local best = math.huge

		for list = 1, 2 do
			local tris_of, count = list == 1 and scratch or scratch2, list == 1 and count_from or count_to

			for i = 0, count - 1 do
				local t = tris_of[i]
				local p0, p1, p2 = gid[ta[t]], gid[tb[t]], gid[tc[t]]
				local d = point_tri_dist2(
					px,
					py,
					pz,
					mx[p0],
					my[p0],
					mz[p0],
					mx[p1],
					my[p1],
					mz[p1],
					mx[p2],
					my[p2],
					mz[p2]
				)

				if d < best then
					best = d

					if best <= enough then return best end
				end
			end
		end

		return best
	end

	-- points of the moved triangles can cross what the old surface left open (a hole, a gap), which the removed vertex's own distance never sees
	local function sweep(count_from, count_to, to, from)
		local worst = 0
		local tx, ty, tz = mx[gid[to]], my[gid[to]], mz[gid[to]]

		for i = 0, count_from - 1 do
			local t = scratch[i]
			local a, b, c = ta[t], tb[t], tc[t]

			if a ~= to and b ~= to and c ~= to then
				local o1, o2 = b, c

				if b == from then o1, o2 = c, a elseif c == from then o1, o2 = a, b end

				local p1, p2 = gid[o1], gid[o2]
				local x1, y1, z1, x2, y2, z2 = mx[p1], my[p1], mz[p1], mx[p2], my[p2], mz[p2]

				for s1 = 0, SWEEP_STEPS do
					for s2 = 0, SWEEP_STEPS - s1 do
						local w1, w2 = s1 / SWEEP_STEPS, s2 / SWEEP_STEPS
						local w0 = 1 - w1 - w2

						if w0 > 0 and w0 < 1 then
							local px, py, pz = tx * w0 + x1 * w1 + x2 * w2,
							ty * w0 + y1 * w1 + y2 * w2,
							tz * w0 + z1 * w1 + z2 * w2

							if point_tri_dist2(px, py, pz, fx, fy, fz, x1, y1, z1, x2, y2, z2) > worst then
								local d = nearest_old(px, py, pz, count_from, count_to, worst)

								if d > worst then worst = d end
							end
						end
					end
				end
			end
		end

		return worst
	end

	for t = 0, nt - 1 do
		local a, b, c = ta[t], tb[t], tc[t]

		if a < b then push_edge(a, b) end

		if b < c then push_edge(b, c) end

		if c < a then push_edge(c, a) end
	end

	local tri_count = nt
	local err_max = 0
	local collapses, rejected, attr_rejected, seam_collapses, thin_rejected = 0, 0, 0, 0, 0
	local clearance = mesh.clearance

	while tri_count > target and heap_size > 0 do
		local cost, from, to, vf, vt = heap_pop()

		if valive[from] == 1 and valive[to] == 1 and ver[from] == vf and ver[to] == vt then
			local ok = true
			stamp = stamp + 1
			local count_to = gather(to, scratch2)

			for i = 0, count_to - 1 do
				local t = scratch2[i]
				mark1[ta[t]], mark1[tb[t]], mark1[tc[t]] = stamp, stamp, stamp
			end

			local count_from = gather(from, scratch)
			local shared, both = 0, 0
			local new_locked_edge = false

			for i = 0, count_from - 1 do
				local t = scratch[i]
				local a, b, c = ta[t], tb[t], tc[t]

				if a == to or b == to or c == to then both = both + 1 end

				for k = 0, 2 do
					local v = k == 0 and a or (k == 1 and b or c)

					if v ~= from and v ~= to and mark1[v] == stamp and mark2[v] ~= stamp then
						mark2[v] = stamp
						shared = shared + 1
					end

					if v ~= from and v ~= to and mark1[v] ~= stamp and lock[v] == 1 and lock[to] == 1 then
						new_locked_edge = true
					end
				end
			end

			if shared ~= both or new_locked_edge then ok = false end

			if ok and attrs and mode < 2 then
				for j = 0, vic[from] - 1 do
					if wedge_in(to, vi[from * 4 + j]) < 0 then
						ok = false

						break
					end
				end
			end

			local tx, ty, tz = mx[gid[to]], my[gid[to]], mz[gid[to]]
			fx, fy, fz = mx[gid[from]], my[gid[from]], mz[gid[from]]

			if ok then
				for i = 0, count_from - 1 do
					local t = scratch[i]
					local a, b, c = ta[t], tb[t], tc[t]

					if a ~= to and b ~= to and c ~= to then
						local p0, p1, p2 = gid[a], gid[b], gid[c]
						local ax, ay, az = mx[p0], my[p0], mz[p0]
						local bx, by, bz = mx[p1], my[p1], mz[p1]
						local cx, cy, cz = mx[p2], my[p2], mz[p2]
						local nx0 = (by - ay) * (cz - az) - (bz - az) * (cy - ay)
						local ny0 = (bz - az) * (cx - ax) - (bx - ax) * (cz - az)
						local nz0 = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)

						if a == from then
							ax, ay, az = tx, ty, tz
						elseif b == from then
							bx, by, bz = tx, ty, tz
						else
							cx, cy, cz = tx, ty, tz
						end

						local nx1 = (by - ay) * (cz - az) - (bz - az) * (cy - ay)
						local ny1 = (bz - az) * (cx - ax) - (bx - ax) * (cz - az)
						local nz1 = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
						local l0 = sqrt(nx0 * nx0 + ny0 * ny0 + nz0 * nz0)
						local l1 = sqrt(nx1 * nx1 + ny1 * ny1 + nz1 * nz1)

						if l1 < 1e-12 * max(l0, 1e-30) or nx0 * nx1 + ny0 * ny1 + nz0 * nz1 < 0.2 * l0 * l1 then
							ok = false

							break
						end
					end
				end
			end

			local new_dev, new_u, new_n, new_b = 0, 0, 0, 0

			if ok then
				pe_d2, pe_from = math.huge, from

				for j = 0, 3 do
					bd[j] = math.huge
					bok[j] = 0
				end

				for i = 0, count_to - 1 do
					local t = scratch2[i]

					if ta[t] ~= from and tb[t] ~= from and tc[t] ~= from then
						consider(ta[t], tb[t], tc[t], tisl[t])
					end
				end

				for i = 0, count_from - 1 do
					local t = scratch[i]
					local a, b, c = ta[t], tb[t], tc[t]

					if a ~= to and b ~= to and c ~= to then
						if a == from then a = to elseif b == from then b = to else c = to end

						consider(a, b, c, tisl[t])
					end
				end

				if pe_d2 == math.huge then
					local dx, dy, dz = tx - fx, ty - fy, tz - fz
					pe_d2 = dx * dx + dy * dy + dz * dz
				end

				new_dev = dev[from] + sqrt(max(pe_d2, sweep(count_from, count_to, to, from)))

				if new_dev > 0.5 * min(clearance[gid[from]], clearance[gid[to]]) then
					ok = false
					thin_rejected = thin_rejected + 1
				end

				if attrs then
					local worst_uv, worst_n, worst_b = 0, 0, 0

					for j = 0, vic[from] - 1 do
						local w = vw[from * 4 + j]

						if bok[j] == 1 and w >= 0 then
							local du, dv = wu[w] - bu[j], wv[w] - bv[j]
							local nx, ny, nz = bnx[j], bny[j], bnz[j]
							local nl = sqrt(nx * nx + ny * ny + nz * nz)

							if nl > 1e-9 then nx, ny, nz = nx / nl, ny / nl, nz / nl end

							local dnx, dny, dnz = wnx[w] - nx, wny[w] - ny, wnz[w] - nz
							worst_uv = max(worst_uv, sqrt(du * du + dv * dv))
							worst_n = max(worst_n, sqrt(dnx * dnx + dny * dny + dnz * dnz))

							if wbend then
								for k = 0, BEND_VALUES - 1 do
									worst_b = max(worst_b, abs(wbend[w * BEND_VALUES + k] - bb[j * BEND_VALUES + k]))
								end
							end
						end
					end

					new_u, new_n, new_b = udev[from] + worst_uv, ndev[from] + worst_n, bdev[from] + worst_b

					if mode < 2 and (new_u > uv_tol or new_n > normal_tol or new_b > BEND_TOL) then
						ok = false
						attr_rejected = attr_rejected + 1
					end
				end
			end

			if ok then
				if attrs and vic[from] > 1 then seam_collapses = seam_collapses + 1 end

				for i = 0, count_from - 1 do
					local t = scratch[i]

					if ta[t] == to or tb[t] == to or tc[t] == to then
						talive[t] = 0
						tri_count = tri_count - 1
					else
						if ta[t] == from then
							ta[t] = to
						elseif tb[t] == from then
							tb[t] = to
						else
							tc[t] = to
						end

						assert(slots < SLOTS, "slots full")
						slot_tri[slots] = t
						slot_next[slots] = vhead[to]
						vhead[to] = slots
						slots = slots + 1
					end
				end

				for c = 0, 9 do
					q[to * 10 + c] = q[to * 10 + c] + q[from * 10 + c]
				end

				qw[to] = qw[to] + qw[from]
				valive[from] = 0
				ver[to] = ver[to] + 1
				collapses = collapses + 1

				if new_dev > dev[to] then dev[to] = new_dev end

				if new_u > udev[to] then udev[to] = new_u end

				if new_n > ndev[to] then ndev[to] = new_n end

				if new_b > bdev[to] then bdev[to] = new_b end

				stamp = stamp + 1
				local count = gather(to, scratch)
				local list = {}

				for i = 0, count - 1 do
					list[#list + 1] = scratch[i]
				end

				for _, t in ipairs(list) do
					for k = 0, 2 do
						local v = k == 0 and ta[t] or (k == 1 and tb[t] or tc[t])

						if v ~= to and mark3[v] ~= stamp then
							mark3[v] = stamp
							push_edge(to, v)
						end
					end
				end
			else
				rejected = rejected + 1
			end
		end
	end

	local out, out_isl = {}, {}

	for t = 0, nt - 1 do
		if talive[t] == 1 then
			out[#out + 1] = gid[ta[t]]
			out[#out + 1] = gid[tb[t]]
			out[#out + 1] = gid[tc[t]]
			out_isl[#out_isl + 1] = tisl[t]
		end
	end

	err_max = 0

	for l = 0, nv - 1 do
		if valive[l] == 1 then
			err_max = max(err_max, dev[l])
			local g = gid[l]

			if dev[l] > vdev_new[g] then vdev_new[g] = dev[l] end

			if udev[l] > vuv_new[g] then vuv_new[g] = udev[l] end

			if ndev[l] > vnd_new[g] then vnd_new[g] = ndev[l] end

			if bdev[l] > vbd_new[g] then vbd_new[g] = bdev[l] end
		end

		local_of[gid[l]] = -1
		mark1[l], mark2[l], mark3[l] = 0, 0, 0
	end

	stats.collapses = stats.collapses + collapses
	stats.rejected = stats.rejected + rejected
	stats.attr_rejected = (stats.attr_rejected or 0) + attr_rejected
	stats.seam_collapses = (stats.seam_collapses or 0) + seam_collapses
	stats.thin_rejected = (stats.thin_rejected or 0) + thin_rejected
	local result = ffi.new("uint32_t[?]", #out)
	local result_isl = ffi.new("uint32_t[?]", #out_isl)

	for i = 1, #out do
		result[i - 1] = out[i]
	end

	for i = 1, #out_isl do
		result_isl[i - 1] = out_isl[i]
	end

	return result, result_isl, #out / 3, err_max
end

-- a group of separate small pieces (leaf cards, petals, crossed strips) has no edges between them to collapse; it is
-- reduced by leaving pieces out instead, smallest loss first, where the loss of a piece is how far its points lie from
-- the nearest piece that stays. pieces holding a vertex another group shares stay, so cuts stay watertight
local remove_pieces

do
	local GRID = 12
	local GROWTH_AREA_LIMIT = 4
	local MAX_GROWTH_SCALE = sqrt(1 + GROWTH_AREA_LIMIT)
	local COVERED_REACH = 0.1
	local LOSS_POINTS = 32
	local COVERED_FACING = -0.9

	local function find(parent, v)
		while parent[v] ~= v do
			parent[v] = parent[parent[v]]
			v = parent[v]
		end

		return v
	end

	function remove_pieces(mesh, tris, isl, nt, target)
		local mx, my, mz = mesh.x, mesh.y, mesh.z
		local hardlock = mesh.hardlock
		local parent = {}

		for k = 0, nt * 3 - 1 do
			local g = tris[k]
			parent[g] = parent[g] or g
		end

		for t = 0, nt - 1 do
			local a, b, c = find(parent, tris[t * 3]),
			find(parent, tris[t * 3 + 1]),
			find(parent, tris[t * 3 + 2])

			if a ~= b then parent[b] = a end

			c = find(parent, c)
			a = find(parent, a)

			if a ~= c then parent[c] = a end
		end

		local pieces, piece_of_root = {}, {}
		local x0, y0, z0, x1, y1, z1 = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge

		for t = 0, nt - 1 do
			local root = find(parent, tris[t * 3])
			local piece = piece_of_root[root]

			if not piece then
				piece = {tris = {}, points = {}, seen = {}, keep = false, err = 0, alive = true}
				piece_of_root[root] = piece
				pieces[#pieces + 1] = piece
			end

			piece.tris[#piece.tris + 1] = t

			for k = 0, 2 do
				local g = tris[t * 3 + k]

				if not piece.seen[g] then
					piece.seen[g] = true
					piece.points[#piece.points + 1] = g
					x0, y0, z0 = min(x0, mx[g]), min(y0, my[g]), min(z0, mz[g])
					x1, y1, z1 = max(x1, mx[g]), max(y1, my[g]), max(z1, mz[g])

					if vshared[g] == 1 or hardlock and hardlock[g] == 1 then piece.keep = true end

					if vdev[g] > piece.err then piece.err = vdev[g] end
				end
			end
		end

		if #pieces < 2 then return nil end

		for _, piece in ipairs(pieces) do
			local points = piece.points
			piece.all = points

			if #points > LOSS_POINTS then
				local picks = {}

				for axis = 1, 3 do
					local coordinate = axis == 1 and mx or axis == 2 and my or mz
					local lo, hi = points[1], points[1]

					for _, g in ipairs(points) do
						if coordinate[g] < coordinate[lo] then lo = g end

						if coordinate[g] > coordinate[hi] then hi = g end
					end

					picks[lo], picks[hi] = true, true
				end

				-- the extremes alone miss a long piece whose ends touch others while its middle stands free (a lattice strand)
				local step = #points / (LOSS_POINTS - 6)

				for k = 0, LOSS_POINTS - 7 do
					picks[points[floor(k * step) + 1]] = true
				end

				local reduced = {}

				for g in pairs(picks) do
					reduced[#reduced + 1] = g
				end

				piece.points = reduced
			end
		end

		local cell = max(x1 - x0, y1 - y0, z1 - z0) / GRID + 1e-9
		local grid = {}

		for i, piece in ipairs(pieces) do
			for _, t in ipairs(piece.tris) do
				local a, b, c = tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]
				local cx0, cy0, cz0 = floor((min(mx[a], mx[b], mx[c]) - x0) / cell),
				floor((min(my[a], my[b], my[c]) - y0) / cell),
				floor((min(mz[a], mz[b], mz[c]) - z0) / cell)
				local cx1, cy1, cz1 = floor((max(mx[a], mx[b], mx[c]) - x0) / cell),
				floor((max(my[a], my[b], my[c]) - y0) / cell),
				floor((max(mz[a], mz[b], mz[c]) - z0) / cell)

				for gx = cx0, cx1 do
					for gy = cy0, cy1 do
						for gz = cz0, cz1 do
							local k = (gx * 64 + gy) * 64 + gz
							local list = grid[k]

							if not list then
								list = {}
								grid[k] = list
							end

							list[#list + 1] = t
							list[#list + 1] = i
						end
					end
				end
			end
		end

		local tsx, tsy, tsz, tsr = {}, {}, {}, {}
		local tnx, tny, tnz, tarea = {}, {}, {}, {}

		for t = 0, nt - 1 do
			local a, b, c = tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]
			local cx, cy, cz = (mx[a] + mx[b] + mx[c]) / 3,
			(my[a] + my[b] + my[c]) / 3,
			(mz[a] + mz[b] + mz[c]) / 3
			tsx[t], tsy[t], tsz[t] = cx, cy, cz
			local e1x, e1y, e1z = mx[b] - mx[a], my[b] - my[a], mz[b] - mz[a]
			local e2x, e2y, e2z = mx[c] - mx[a], my[c] - my[a], mz[c] - mz[a]
			local nx, ny, nz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x
			local length = sqrt(nx * nx + ny * ny + nz * nz)
			tarea[t] = 0.5 * length

			if length > 0 then
				tnx[t], tny[t], tnz[t] = nx / length, ny / length, nz / length
			else
				tnx[t], tny[t], tnz[t] = 0, 0, 0
			end

			tsr[t] = sqrt(
				max(
					(mx[a] - cx) ^ 2 + (my[a] - cy) ^ 2 + (mz[a] - cz) ^ 2,
					(mx[b] - cx) ^ 2 + (my[b] - cy) ^ 2 + (mz[b] - cz) ^ 2,
					(mx[c] - cx) ^ 2 + (my[c] - cy) ^ 2 + (mz[c] - cz) ^ 2
				)
			)
		end

		for _, piece in ipairs(pieces) do
			local area, cx, cy, cz = 0, 0, 0, 0

			for _, t in ipairs(piece.tris) do
				area = area + tarea[t]
				cx, cy, cz = cx + tarea[t] * tsx[t], cy + tarea[t] * tsy[t], cz + tarea[t] * tsz[t]
			end

			piece.area = area
			local radius = 0

			if area > 0 then
				piece.cx, piece.cy, piece.cz = cx / area, cy / area, cz / area

				for _, g in ipairs(piece.all) do
					radius = max(radius, (mx[g] - piece.cx) ^ 2 + (my[g] - piece.cy) ^ 2 + (mz[g] - piece.cz) ^ 2)
				end
			end

			piece.radius = sqrt(radius)
		end

		local stamp, visited = 0, {}

		-- the farthest the piece's points are from every other living piece, searching a few cells around each point;
		-- a point stops looking once it finds something nearer than the farthest point so far, which cannot raise it
		local function loss(index)
			local piece = pieces[index]
			local worst = 0

			for _, g in ipairs(piece.points) do
				local px, py, pz = mx[g], my[g], mz[g]
				local gx, gy, gz = floor((px - x0) / cell), floor((py - y0) / cell), floor((pz - z0) / cell)
				local best = math.huge
				stamp = stamp + 1

				for ring = 0, 2 do
					for dx = -ring, ring do
						for dy = -ring, ring do
							for dz = -ring, ring do
								if best > worst and max(abs(dx), abs(dy), abs(dz)) == ring then
									local list = grid[((gx + dx) * 64 + gy + dy) * 64 + gz + dz]

									if list then
										for j = 1, #list, 2 do
											local t, owner = list[j], list[j + 1]

											if owner ~= index and pieces[owner].alive and visited[t] ~= stamp then
												visited[t] = stamp
												local reach = sqrt((px - tsx[t]) ^ 2 + (py - tsy[t]) ^ 2 + (pz - tsz[t]) ^ 2) - tsr[t]

												if reach <= 0 or reach * reach < best then
													local a, b, c = tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]
													local d = point_tri_dist2(px, py, pz, mx[a], my[a], mz[a], mx[b], my[b], mz[b], mx[c], my[c], mz[c])

													if d < best then
														best = d

														if best <= worst then break end
													end
												end
											end
										end
									end
								end
							end
						end
					end

					-- a nearer point than this could only lie past cell * ring
					if best <= worst or best <= (cell * ring) ^ 2 then break end
				end

				if best == math.huge then return math.huge end

				if best > worst then worst = best end
			end

			-- a piece that nothing grows to replace vanishes, which is a deviation of its own size whatever lies near it
			if not mesh.grow_pieces then worst = max(worst, piece.radius * piece.radius) end

			return sqrt(worst) + piece.err
		end

		local remaining = nt
		local heap_loss, heap_piece, size = {}, {}, 0

		local function push(value, index)
			size = size + 1
			local i = size

			while i > 1 do
				local up = floor(i / 2)

				if heap_loss[up] <= value then break end

				heap_loss[i], heap_piece[i] = heap_loss[up], heap_piece[up]
				i = up
			end

			heap_loss[i], heap_piece[i] = value, index
		end

		local function pop()
			local value, index = heap_loss[1], heap_piece[1]
			local last_loss, last_piece = heap_loss[size], heap_piece[size]
			heap_loss[size], heap_piece[size] = nil, nil
			size = size - 1
			local i = 1

			while true do
				local child = i * 2

				if child > size then break end

				if child < size and heap_loss[child + 1] < heap_loss[child] then
					child = child + 1
				end

				if heap_loss[child] >= last_loss then break end

				heap_loss[i], heap_piece[i] = heap_loss[child], heap_piece[child]
				i = child
			end

			if size > 0 then heap_loss[i], heap_piece[i] = last_loss, last_piece end

			return value, index
		end

		for i, piece in ipairs(pieces) do
			if not piece.keep then
				local value = loss(i)

				if value < math.huge then push(value, i) end
			end
		end

		local err_max = 0

		while remaining > target and size > 0 do
			local measured, index = pop()
			local fresh = loss(index)

			-- what it lies near may have been left out since its loss was measured
			if fresh > measured then
				if fresh < math.huge then push(fresh, index) end
			else
				pieces[index].alive = false
				remaining = remaining - #pieces[index].tris
				err_max = max(err_max, fresh)
			end
		end

		if remaining > nt * 0.9 then return nil end

		local grown

		if mesh.grow_pieces then
			local function covered(t, index, reach)
				local px, py, pz = tsx[t], tsy[t], tsz[t]
				local nx, ny, nz = tnx[t], tny[t], tnz[t]
				local gx, gy, gz = floor((px - x0) / cell), floor((py - y0) / cell), floor((pz - z0) / cell)
				local rings = min(2, ceil(reach / cell))

				for dx = -rings, rings do
					for dy = -rings, rings do
						for dz = -rings, rings do
							local list = grid[((gx + dx) * 64 + gy + dy) * 64 + gz + dz]

							if list then
								for j = 1, #list, 2 do
									local u, owner = list[j], list[j + 1]

									if
										owner ~= index and
										pieces[owner].alive and
										nx * tnx[u] + ny * tny[u] + nz * tnz[u] <= COVERED_FACING and
										sqrt((px - tsx[u]) ^ 2 + (py - tsy[u]) ^ 2 + (pz - tsz[u]) ^ 2) - tsr[u] <= reach
									then
										local a, b, c = tris[u * 3], tris[u * 3 + 1], tris[u * 3 + 2]
										local d = point_tri_dist2(px, py, pz, mx[a], my[a], mz[a], mx[b], my[b], mz[b], mx[c], my[c], mz[c])

										if d <= reach * reach then return true end
									end
								end
							end
						end
					end
				end

				return false
			end

			local removed_area, alive_area = 0, 0

			for index, piece in ipairs(pieces) do
				if piece.alive then
					alive_area = alive_area + piece.area
				elseif piece.area > 0 then
					for _, t in ipairs(piece.tris) do
						if not covered(t, index, COVERED_REACH * piece.radius) then
							removed_area = removed_area + tarea[t]
						end
					end
				end
			end

			if removed_area > 0 and removed_area <= GROWTH_AREA_LIMIT * alive_area then
				local pinned = {}
				grown = {pieces = {}, pinned = pinned}

				for _, piece in ipairs(pieces) do
					if piece.alive and piece.area > 0 then
						if piece.keep then
							for _, g in ipairs(piece.all) do
								if vshared[g] == 1 or hardlock and hardlock[g] == 1 then pinned[g] = true end
							end
						end

						grown.pieces[#grown.pieces + 1] = piece
					end
				end

				local target = alive_area + removed_area
				local scale = sqrt(target / alive_area)

				for _ = 1, 4 do
					local area = 0

					for _, piece in ipairs(grown.pieces) do
						local cx, cy, cz = piece.cx, piece.cy, piece.cz

						for _, t in ipairs(piece.tris) do
							local a, b, c = tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]
							local ax, ay, az, bx, by, bz, qx, qy, qz = mx[a], my[a], mz[a], mx[b], my[b], mz[b], mx[c], my[c], mz[c]

							if not pinned[a] then
								ax, ay, az = cx + (ax - cx) * scale, cy + (ay - cy) * scale, cz + (az - cz) * scale
							end

							if not pinned[b] then
								bx, by, bz = cx + (bx - cx) * scale, cy + (by - cy) * scale, cz + (bz - cz) * scale
							end

							if not pinned[c] then
								qx, qy, qz = cx + (qx - cx) * scale, cy + (qy - cy) * scale, cz + (qz - cz) * scale
							end

							local e1x, e1y, e1z = bx - ax, by - ay, bz - az
							local e2x, e2y, e2z = qx - ax, qy - ay, qz - az
							local nx, ny, nz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x
							area = area + 0.5 * sqrt(nx * nx + ny * ny + nz * nz)
						end
					end

					scale = min(scale * sqrt(target / area), MAX_GROWTH_SCALE)
				end

				grown.scale = scale
			end
		end

		local out = ffi.new("uint32_t[?]", remaining * 3)
		local out_isl = ffi.new("uint32_t[?]", remaining)
		local n = 0

		for _, piece in ipairs(pieces) do
			if piece.alive then
				for _, t in ipairs(piece.tris) do
					out[n * 3], out[n * 3 + 1], out[n * 3 + 2] = tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]
					out_isl[n] = isl[t]
					n = n + 1
				end
			end
		end

		return out, out_isl, n, err_max, grown
	end
end

local function union_sphere(spheres)
	table.sort(spheres, function(a, b)
		return a[4] > b[4]
	end)

	local cx, cy, cz, r = spheres[1][1], spheres[1][2], spheres[1][3], spheres[1][4]

	for pass = 1, 2 do
		for i = 1, #spheres do
			local s = spheres[i]
			local dx, dy, dz = s[1] - cx, s[2] - cy, s[3] - cz
			local d = sqrt(dx * dx + dy * dy + dz * dz)

			if d + s[4] > r then
				local new_r = (d + s[4] + r) / 2
				local t = d > 0 and (new_r - r) / d or 0
				cx, cy, cz, r = cx + dx * t, cy + dy * t, cz + dz * t, new_r
			end
		end
	end

	return {cx, cy, cz, r * (1 + 1e-9) + 1e-12}
end

hierarchy.BoundingSphere = bounding_sphere
hierarchy.KdSplit = kd_split

-- the two sides of a thin shell are simplified apart, so once either moves by more than half the gap between them they cross and the inner side shadows the outer one
local function compute_clearance(mesh)
	local nv, nt, tris = mesh.nv, mesh.nt, mesh.tris
	local mx, my, mz = mesh.x, mesh.y, mesh.z
	local clearance = ffi.new("double[?]", nv)
	local vnx, vny, vnz = ffi.new("double[?]", nv), ffi.new("double[?]", nv), ffi.new("double[?]", nv)
	local fnx, fny, fnz = ffi.new("double[?]", nt), ffi.new("double[?]", nt), ffi.new("double[?]", nt)
	local min_x, min_y, min_z, max_x, max_y, max_z = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge
	local area = 0

	for v = 0, nv - 1 do
		clearance[v] = math.huge
		min_x, min_y, min_z = min(min_x, mx[v]), min(min_y, my[v]), min(min_z, mz[v])
		max_x, max_y, max_z = max(max_x, mx[v]), max(max_y, my[v]), max(max_z, mz[v])
	end

	for t = 0, nt - 1 do
		local a, b, c = tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]
		local e1x, e1y, e1z = mx[b] - mx[a], my[b] - my[a], mz[b] - mz[a]
		local e2x, e2y, e2z = mx[c] - mx[a], my[c] - my[a], mz[c] - mz[a]
		local nx, ny, nz = e1y * e2z - e1z * e2y, e1z * e2x - e1x * e2z, e1x * e2y - e1y * e2x

		for k = 0, 2 do
			local v = tris[t * 3 + k]
			vnx[v], vny[v], vnz[v] = vnx[v] + nx, vny[v] + ny, vnz[v] + nz
		end

		local len = sqrt(nx * nx + ny * ny + nz * nz)
		area = area + 0.5 * len

		if len > 0 then fnx[t], fny[t], fnz[t] = nx / len, ny / len, nz / len end
	end

	local sx, sy, sz = max_x - min_x, max_y - min_y, max_z - min_z

	if max(sx, max(sy, sz)) <= 0 then return clearance end

	-- cells about two triangles wide, but never more than a few per triangle
	local h = max(
		2 * sqrt(area / nt),
		((sx + 1e-9) * (sy + 1e-9) * (sz + 1e-9) / (4 * nt)) ^ (1 / 3)
	)
	local gx, gy, gz = floor((max_x - min_x) / h) + 1,
	floor((max_y - min_y) / h) + 1,
	floor((max_z - min_z) / h) + 1
	local cell_count = gx * gy * gz
	local starts = ffi.new("int32_t[?]", cell_count + 1)

	local function cell_range(t)
		local a, b, c = tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]
		return floor((min(mx[a], mx[b], mx[c]) - min_x) / h),
		floor((min(my[a], my[b], my[c]) - min_y) / h),
		floor((min(mz[a], mz[b], mz[c]) - min_z) / h),
		floor((max(mx[a], mx[b], mx[c]) - min_x) / h),
		floor((max(my[a], my[b], my[c]) - min_y) / h),
		floor((max(mz[a], mz[b], mz[c]) - min_z) / h)
	end

	for t = 0, nt - 1 do
		local x0, y0, z0, x1, y1, z1 = cell_range(t)

		for z = z0, z1 do
			for y = y0, y1 do
				for x = x0, x1 do
					local cell = (z * gy + y) * gx + x + 1
					starts[cell] = starts[cell] + 1
				end
			end
		end
	end

	for i = 1, cell_count do
		starts[i] = starts[i] + starts[i - 1]
	end

	local fill = ffi.new("int32_t[?]", cell_count)
	local items = ffi.new("int32_t[?]", starts[cell_count])

	for t = 0, nt - 1 do
		local x0, y0, z0, x1, y1, z1 = cell_range(t)

		for z = z0, z1 do
			for y = y0, y1 do
				for x = x0, x1 do
					local cell = (z * gy + y) * gx + x
					items[starts[cell] + fill[cell]] = t
					fill[cell] = fill[cell] + 1
				end
			end
		end
	end

	local seen = ffi.new("int32_t[?]", nt)
	local ray = 0
	local reach = 8 * h

	for v = 0, nv - 1 do
		local nx, ny, nz = vnx[v], vny[v], vnz[v]
		local len = sqrt(nx * nx + ny * ny + nz * nz)

		if len > 0 then
			nx, ny, nz = nx / len, ny / len, nz / len

			for side = -1, 1, 2 do
				local dx, dy, dz = nx * side, ny * side, nz * side
				local ox, oy, oz = mx[v], my[v], mz[v]
				local best = min(clearance[v], reach)
				ray = ray + 1
				local cx, cy, cz = floor((ox - min_x) / h), floor((oy - min_y) / h), floor((oz - min_z) / h)
				local sx, sy, sz = dx > 0 and 1 or -1, dy > 0 and 1 or -1, dz > 0 and 1 or -1
				local tdx, tdy, tdz = dx ~= 0 and h / abs(dx) or math.huge,
				dy ~= 0 and h / abs(dy) or math.huge,
				dz ~= 0 and h / abs(dz) or math.huge
				local tx = dx ~= 0 and ((min_x + (cx + (sx > 0 and 1 or 0)) * h) - ox) / dx or math.huge
				local ty = dy ~= 0 and ((min_y + (cy + (sy > 0 and 1 or 0)) * h) - oy) / dy or math.huge
				local tz = dz ~= 0 and ((min_z + (cz + (sz > 0 and 1 or 0)) * h) - oz) / dz or math.huge
				local entered = 0

				while
					cx >= 0 and
					cy >= 0 and
					cz >= 0 and
					cx < gx and
					cy < gy and
					cz < gz and
					entered < best
				do
					local cell = (cz * gy + cy) * gx + cx

					for i = starts[cell], starts[cell + 1] - 1 do
						local t = items[i]

						if seen[t] ~= ray then
							seen[t] = ray

							-- only a surface facing the other way can be crossed into
							if fnx[t] * nx + fny[t] * ny + fnz[t] * nz < -0.5 then
								local a, b, c = tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]

								if a ~= v and b ~= v and c ~= v then
									local e1x, e1y, e1z = mx[b] - mx[a], my[b] - my[a], mz[b] - mz[a]
									local e2x, e2y, e2z = mx[c] - mx[a], my[c] - my[a], mz[c] - mz[a]
									local px, py, pz = dy * e2z - dz * e2y, dz * e2x - dx * e2z, dx * e2y - dy * e2x
									local det = e1x * px + e1y * py + e1z * pz
									-- without a branch, see point_tri_dist2: 1 if it goes past it and 0 if it hits
									local is_flat = 1 - above(abs(det) - 1e-20)
									local inv = 1 / (det * (1 - is_flat) + is_flat)
									local qx, qy, qz = ox - mx[a], oy - my[a], oz - mz[a]
									local u = (qx * px + qy * py + qz * pz) * inv
									local rx, ry, rz = qy * e1z - qz * e1y, qz * e1x - qx * e1z, qx * e1y - qy * e1x
									local w = (dx * rx + dy * ry + dz * rz) * inv
									local dist = (e2x * rx + e2y * ry + e2z * rz) * inv
									local is_past = above(max(is_flat, -u, u - 1, -w, u + w - 1, 1e-300 - dist))
									best = min(best, dist * (1 - is_past) + reach * is_past)
								end
							end
						end
					end

					if tx < ty and tx < tz then
						entered, tx, cx = tx, tx + tdx, cx + sx
					elseif ty < tz then
						entered, ty, cy = ty, ty + tdy, cy + sy
					else
						entered, tz, cz = tz, tz + tdz, cz + sz
					end
				end

				if best < reach then clearance[v] = best end
			end
		end
	end

	return clearance
end

local function reserve_positions(mesh, count)
	if count <= mesh.capacity then return end

	local capacity = max(count, floor(mesh.capacity * 1.5))
	local nv = mesh.nv

	local function resize(array, ctype, size)
		local resized = ffi.new(ctype, capacity)
		ffi.copy(resized, array, nv * size)
		return resized
	end

	mesh.x = resize(mesh.x, "double[?]", 8)
	mesh.y = resize(mesh.y, "double[?]", 8)
	mesh.z = resize(mesh.z, "double[?]", 8)
	mesh.clearance = resize(mesh.clearance, "double[?]", 8)

	if mesh.hardlock then mesh.hardlock = resize(mesh.hardlock, "uint8_t[?]", 1) end

	if mesh.first_wedge then
		mesh.first_wedge = resize(mesh.first_wedge, "int32_t[?]", 4)
	end

	local_of = resize(local_of, "int32_t[?]", 4)
	vdev, vdev_new = resize(vdev, "double[?]", 8), resize(vdev_new, "double[?]", 8)
	vuv, vuv_new = resize(vuv, "double[?]", 8), resize(vuv_new, "double[?]", 8)
	vnd, vnd_new = resize(vnd, "double[?]", 8), resize(vnd_new, "double[?]", 8)
	vbd, vbd_new = resize(vbd, "double[?]", 8), resize(vbd_new, "double[?]", 8)
	vshared, vowner = resize(vshared, "uint8_t[?]", 1), resize(vowner, "int32_t[?]", 4)
	vfrozen = resize(vfrozen, "uint8_t[?]", 1)
	mesh.capacity = capacity
end

local function grow_pieces(mesh, out, out_isl, out_n, grown)
	local total = mesh.nv

	for _, piece in ipairs(grown.pieces) do
		total = total + #piece.all
	end

	reserve_positions(mesh, total)
	local mx, my, mz = mesh.x, mesh.y, mesh.z
	local clearance, hardlock, lockpos = mesh.clearance, mesh.hardlock, mesh.lockpos
	local scale, pinned = grown.scale, grown.pinned
	local moved = {}

	for _, piece in ipairs(grown.pieces) do
		local cx, cy, cz = piece.cx, piece.cy, piece.cz

		for _, g in ipairs(piece.all) do
			if pinned[g] then goto continue end

			local n = mesh.nv
			mesh.nv = n + 1
			moved[g] = n
			mx[n], my[n], mz[n] = cx + (mx[g] - cx) * scale, cy + (my[g] - cy) * scale, cz + (mz[g] - cz) * scale
			clearance[n] = clearance[g]

			if hardlock then hardlock[n] = 0 end

			if lockpos then lockpos[n] = lockpos[g] end

			local_of[n] = -1
			-- a grown piece stands in for the ones left out, so its growth is not counted as deviation
			vdev[n], vdev_new[n] = vdev_new[g], vdev_new[g]
			vuv[n], vuv_new[n] = vuv_new[g], vuv_new[g]
			vnd[n], vnd_new[n] = vnd_new[g], vnd_new[g]
			vbd[n], vbd_new[n] = vbd_new[g], vbd_new[g]
			vshared[n], vowner[n], vfrozen[n] = 0, -1, 0

			::continue::
		end
	end

	local wlookup, first_wedge, nisl = mesh.wlookup, mesh.first_wedge, mesh.nisl

	if wlookup then
		for g, n in pairs(moved) do
			first_wedge[n] = first_wedge[g]
		end
	end

	for t = 0, out_n - 1 do
		for k = t * 3, t * 3 + 2 do
			local g = out[k]
			local n = moved[g]

			if n then
				out[k] = n

				if wlookup then
					local island = out_isl[t]
					wlookup[n * nisl + island] = wlookup[g * nisl + island] or first_wedge[g]
				end
			end
		end
	end
end

function hierarchy.Build(mesh)
	mesh.clearance = compute_clearance(mesh)
	mesh.capacity = mesh.nv
	local_of = ffi.new("int32_t[?]", mesh.nv)

	for i = 0, mesh.nv - 1 do
		local_of[i] = -1
	end

	vdev, vdev_new = ffi.new("double[?]", mesh.nv), ffi.new("double[?]", mesh.nv)
	vuv, vuv_new = ffi.new("double[?]", mesh.nv), ffi.new("double[?]", mesh.nv)
	vnd, vnd_new = ffi.new("double[?]", mesh.nv), ffi.new("double[?]", mesh.nv)
	vbd, vbd_new = ffi.new("double[?]", mesh.nv), ffi.new("double[?]", mesh.nv)
	vshared, vowner = ffi.new("uint8_t[?]", mesh.nv), ffi.new("int32_t[?]", mesh.nv)
	vfrozen = ffi.new("uint8_t[?]", mesh.nv)
	local clusters = {}
	local group_list = {}
	local result = {
		mesh = mesh,
		clusters = clusters,
		levels = {},
		time = {},
		group_list = group_list,
	}
	local t0 = clock()
	local current = make_clusters(mesh, mesh.tris, mesh.nt, 0, clusters, mesh.isl)
	result.time.cluster = clock() - t0

	for _, c in ipairs(current) do
		c.sph_self = bounding_sphere(mesh, c.tris, c.n)
	end

	local stats = {collapses = 0, rejected = 0}
	local level = 0
	result.levels[1] = {clusters = #current, tris = mesh.nt}
	local group_time, simplify_time, recluster_time = 0, 0, 0
	local groups = 0
	local stuck_groups, stuck_tris = 0, 0

	while #current > 1 do
		level = level + 1
		local t1 = clock()
		local gx, gy, gz = ffi.new("double[?]", #current),
		ffi.new("double[?]", #current),
		ffi.new("double[?]", #current)
		local ids = ffi.new("int32_t[?]", #current)

		for i, c in ipairs(current) do
			local geo = bounding_sphere(mesh, c.tris, c.n)
			gx[i - 1], gy[i - 1], gz[i - 1] = geo[1], geo[2], geo[3]
			ids[i - 1] = i - 1
		end

		local runs = {}
		kd_split(ids, gx, gy, gz, 0, #current, GROUP_CLUSTERS, runs)
		group_time = group_time + clock() - t1
		local next_level = {}
		local tri_total = 0
		ffi.copy(vshared, vfrozen, mesh.nv)
		ffi.fill(vowner, mesh.nv * 4, 0xFF)

		for r = 1, #runs, 2 do
			for i = runs[r], runs[r + 1] - 1 do
				local c = current[ids[i] + 1]
				local ct = c.tris

				for k = 0, c.n * 3 - 1 do
					local v = ct[k]
					local owner = vowner[v]

					if owner < 0 then
						vowner[v] = r
					elseif owner ~= r then
						vshared[v] = 1
					end
				end
			end
		end

		for r = 1, #runs, 2 do
			local members = {}
			local total = 0

			for i = runs[r], runs[r + 1] - 1 do
				local c = current[ids[i] + 1]
				members[#members + 1] = c
				total = total + c.n
			end

			local flat = ffi.new("uint32_t[?]", total * 3)
			local flat_isl = ffi.new("uint32_t[?]", total)
			local at = 0
			local spheres, child_err = {}, 0

			for _, c in ipairs(members) do
				ffi.copy(flat + at * 3, c.tris, c.n * 3 * 4)

				if c.isl then ffi.copy(flat_isl + at, c.isl, c.n * 4) end

				at = at + c.n
				spheres[#spheres + 1] = c.sph_self
				child_err = max(child_err, c.err_self)
			end

			local t2 = clock()
			local out, out_isl, out_n, local_err
			local saved = {}

			for k = 0, total * 3 - 1 do
				local g = flat[k]

				if not saved[g] then
					saved[g] = {vdev_new[g], vuv_new[g], vnd_new[g], vbd_new[g]}
				end
			end

			for mode = 0, 2 do
				out, out_isl, out_n, local_err = simplify(mesh, flat, flat_isl, total, floor(total / 2), stats, mode)

				if out_n <= total * 0.9 then break end
			end

			local piece_out, piece_isl, piece_n, piece_err, grown = remove_pieces(mesh, flat, flat_isl, total, floor(total / 2))
			local grew = false

			if piece_out and (out_n > total * 0.9 or piece_err < local_err) then
				out, out_isl, out_n, local_err = piece_out, piece_isl, piece_n, piece_err
				stats.piece_groups = (stats.piece_groups or 0) + 1

				-- the survivors did not move, so they keep what they carried before the collapse attempts
				for g, values in pairs(saved) do
					vdev_new[g], vuv_new[g], vnd_new[g], vbd_new[g] = values[1], values[2], values[3], values[4]
				end

				if grown then
					grow_pieces(mesh, out, out_isl, out_n, grown)
					grew = true
					stats.grown_groups = (stats.grown_groups or 0) + 1
				end
			end

			simplify_time = simplify_time + clock() - t2
			groups = groups + 1
			local stuck = out_n > total * 0.9

			if stuck then
				stuck_groups = stuck_groups + 1
				stuck_tris = stuck_tris + total

				for k = 0, total * 3 - 1 do
					vfrozen[flat[k]] = 1
				end
			end

			spheres[#spheres + 1] = bounding_sphere(mesh, flat, total)

			if grew then spheres[#spheres + 1] = bounding_sphere(mesh, out, out_n) end

			local sphere = union_sphere(spheres)
			local err = max(local_err * ERROR_SCALE, child_err) + 1e-7
			local group = {members = members, level = level - 1, stuck = stuck, err = err, sphere = sphere}
			group_list[#group_list + 1] = group

			for _, c in ipairs(members) do
				c.group = group
			end

			if not stuck then
				for _, c in ipairs(members) do
					c.err_parent = err
					c.sph_parent = sphere
				end
			end

			local t3 = clock()

			if out_n > 0 and not stuck then
				for _, c in ipairs(make_clusters(mesh, out, out_n, level, clusters, mesh.wlookup and out_isl or nil)) do
					c.err_self = err
					c.sph_self = sphere
					c.gen = group
					next_level[#next_level + 1] = c
					tri_total = tri_total + c.n
				end
			end

			recluster_time = recluster_time + clock() - t3
		end

		result.levels[level + 1] = {clusters = #next_level, tris = tri_total}
		vdev, vdev_new = vdev_new, vdev
		ffi.copy(vdev_new, vdev, mesh.nv * 8)
		vuv, vuv_new = vuv_new, vuv
		ffi.copy(vuv_new, vuv, mesh.nv * 8)
		vnd, vnd_new = vnd_new, vnd
		ffi.copy(vnd_new, vnd, mesh.nv * 8)
		vbd, vbd_new = vbd_new, vbd
		ffi.copy(vbd_new, vbd, mesh.nv * 8)
		current = next_level

		if #next_level == 0 then break end
	end

	result.time.group = group_time
	result.time.simplify = simplify_time
	result.time.recluster = recluster_time
	result.time.total = clock() - t0
	result.groups = groups
	result.stuck_groups, result.stuck_tris = stuck_groups, stuck_tris
	result.stats = stats
	return result
end

function hierarchy.Select(result, cam_x, cam_y, cam_z, k, threshold, out)
	local count, tris = 0, 0

	for _, c in ipairs(result.clusters) do
		local s = c.sph_self
		local dx, dy, dz = s[1] - cam_x, s[2] - cam_y, s[3] - cam_z
		local d = max(sqrt(dx * dx + dy * dy + dz * dz) - s[4], 1e-9)
		local own = c.err_self * k / d
		local draw = own <= threshold

		if draw and c.err_parent < math.huge then
			local p = c.sph_parent
			local px, py, pz = p[1] - cam_x, p[2] - cam_y, p[3] - cam_z
			local pd = max(sqrt(px * px + py * py + pz * pz) - p[4], 1e-9)
			draw = c.err_parent * k / pd > threshold
		end

		if draw then
			count = count + 1
			tris = tris + c.n

			if out then out[count] = c end
		end
	end

	return count, tris
end

return hierarchy
