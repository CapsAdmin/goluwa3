local Vec3 = import("goluwa/structs/vec3.lua")
local anchors = {}
local sin, cos, sqrt, floor, max, min, pi = math.sin, math.cos, math.sqrt, math.floor, math.max, math.min, math.pi
local TAU = pi * 2
local BINS = 48
local SLAB = 0.1
anchors.SLAB = SLAB

local function build_frames(axis)
	local frames = {}
	local s = 0
	local nx, ny, nz

	for i = 1, #axis - 1 do
		local a, b = axis[i], axis[i + 1]
		local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
		local length = sqrt(dx * dx + dy * dy + dz * dz)
		local tx, ty, tz = dx / length, dy / length, dz / length

		if not nx then
			nx, ny, nz = tz, 0, -tx

			if nx * nx + nz * nz < 1e-6 then nx, ny, nz = 1, 0, 0 end
		end

		local d = nx * tx + ny * ty + nz * tz
		nx, ny, nz = nx - tx * d, ny - ty * d, nz - tz * d
		local nl = sqrt(nx * nx + ny * ny + nz * nz)
		nx, ny, nz = nx / nl, ny / nl, nz / nl
		frames[i] = {
			s = s,
			length = length,
			x = a[1],
			y = a[2],
			z = a[3],
			dx = dx,
			dy = dy,
			dz = dz,
			tx = tx,
			ty = ty,
			tz = tz,
			nx = nx,
			ny = ny,
			nz = nz,
			bx = ty * nz - tz * ny,
			by = tz * nx - tx * nz,
			bz = tx * ny - ty * nx,
			ra = a[4],
			rb = b[4],
		}
		s = s + length
	end

	local ground = 0

	for _, f in ipairs(frames) do
		if f.y <= 0 and f.y + f.dy > 0 then
			ground = f.s + (0 - f.y) / f.dy * f.length
		end
	end

	return frames, ground
end

local function frame_at(frames, s)
	local f = frames[#frames]

	for i = 1, #frames do
		if s <= frames[i].s + frames[i].length then
			f = frames[i]

			break
		end
	end

	local k = math.clamp((s - f.s) / f.length, 0, 1)
	return f.x + f.dx * k,
	f.y + f.dy * k,
	f.z + f.dz * k,
	f,
	f.ra + (f.rb - f.ra) * k
end

local function hull_radii(points)
	table.sort(points, function(a, b)
		return a[1] < b[1] or (a[1] == b[1] and a[2] < b[2])
	end)

	local function turn(o, a, b)
		return (a[1] - o[1]) * (b[2] - o[2]) - (a[2] - o[2]) * (b[1] - o[1])
	end

	local hull = {}

	for _, p in ipairs(points) do
		while #hull >= 2 and turn(hull[#hull - 1], hull[#hull], p) <= 0 do
			hull[#hull] = nil
		end

		hull[#hull + 1] = p
	end

	local lower = #hull + 1

	for i = #points - 1, 1, -1 do
		local p = points[i]

		while #hull >= lower and turn(hull[#hull - 1], hull[#hull], p) <= 0 do
			hull[#hull] = nil
		end

		hull[#hull + 1] = p
	end

	local radii = {}

	for bin = 0, BINS - 1 do
		local angle = bin / BINS * TAU
		local dx, dz = cos(angle), sin(angle)
		local best = 0

		for i = 1, #hull - 1 do
			local p, q = hull[i], hull[i + 1]
			local ex, ez = q[1] - p[1], q[2] - p[2]
			local denom = dx * ez - dz * ex

			if math.abs(denom) > 1e-9 then
				local t = (p[1] * ez - p[2] * ex) / denom
				local s = (p[1] * dz - p[2] * dx) / denom

				if t > 0 and s >= -1e-6 and s <= 1 + 1e-6 then best = max(best, t) end
			end
		end

		radii[bin] = best
	end

	return radii
end

local function build_profile(wood, frames, from, to, hug)
	local slabs = floor((to - from) / SLAB) + 1
	local reach = {}

	for slab = 0, slabs - 1 do
		reach[slab] = {}
	end

	for i = 0, wood:GetVertexCount() - 1 do
		local x, y, z = wood:GetPosition(i)
		local best, best_s, best_f, ox, oy, oz = math.huge

		for _, f in ipairs(frames) do
			local px, py, pz = x - f.x, y - f.y, z - f.z
			local t = math.clamp((px * f.tx + py * f.ty + pz * f.tz) / f.length, 0, 1)
			local qx, qy, qz = px - f.dx * t, py - f.dy * t, pz - f.dz * t
			local d = qx * qx + qy * qy + qz * qz

			if d < best then
				best, best_s, best_f, ox, oy, oz = d, f.s + t * f.length, f, qx, qy, qz
			end
		end

		local slab = floor((best_s - from) / SLAB + 0.5)

		if slab >= 0 and slab < slabs then
			local r = sqrt(best)
			local k = math.clamp((best_s - best_f.s) / best_f.length, 0, 1)

			if r < (best_f.ra + (best_f.rb - best_f.ra) * k) * hug then
				local u = ox * best_f.nx + oy * best_f.ny + oz * best_f.nz
				local v = ox * best_f.bx + oy * best_f.by + oz * best_f.bz
				local bin = floor((math.atan2(v, u) / TAU) * BINS + 0.5) % BINS
				local bins = reach[slab]

				if not bins[bin] or r > bins[bin] then bins[bin] = r end
			end
		end
	end

	local profile = {}

	for slab = 0, slabs - 1 do
		local points = {}

		for s = max(slab - 1, 0), min(slab + 1, slabs - 1) do
			for bin, r in pairs(reach[s]) do
				local angle = bin / BINS * TAU
				points[#points + 1] = {cos(angle) * r, sin(angle) * r}
			end
		end

		profile[slab] = #points >= 3 and hull_radii(points) or nil
	end

	return profile, slabs
end

local function profile_radius(profile, slabs, from, s, angle)
	local f = math.clamp((s - from) / SLAB, 0, slabs - 1)
	local slab = min(floor(f), max(slabs - 2, 0))
	local k = f - slab
	local b = (angle / TAU % 1) * BINS
	local bin = floor(b)
	local kb = b - bin

	local function at(index, i)
		local radii = profile[math.clamp(index, 0, slabs - 1)]
		return radii and radii[i % BINS] or 0
	end

	local a = at(slab, bin) + (at(slab, bin + 1) - at(slab, bin)) * kb
	local c = at(slab + 1, bin) + (at(slab + 1, bin + 1) - at(slab + 1, bin)) * kb
	return a + (c - a) * k
end

function anchors.Trunk(wood, points, hug)
	local axis = {}

	for i, point in ipairs(points) do
		axis[i] = {point.pos.x, point.pos.y, point.pos.z, point.radius}
	end

	local frames, ground = build_frames(axis)
	local last = frames[#frames]
	local profile, slabs = build_profile(wood, frames, ground, last.s + last.length, hug)
	local radii = {}

	for slab = 0, slabs - 1 do
		for bin = 0, BINS - 1 do
			local r = profile[slab] and profile[slab][bin] or 0
			radii[#radii + 1] = floor(r * 1000 + 0.5) / 1000
		end
	end

	return {axis = axis, from = ground, slabs = slabs, radii = radii}
end

function anchors.Unpack(trunk)
	local frames, ground = build_frames(trunk.axis)
	local profile = {}

	for slab = 0, trunk.slabs - 1 do
		local row = {}

		for bin = 0, BINS - 1 do
			row[bin] = trunk.radii[slab * BINS + bin + 1]
		end

		profile[slab] = row
	end

	return frames, ground, profile
end

anchors.FrameAt = frame_at
anchors.ProfileRadius = profile_radius

-- the point on the trunk's taut outline at `s` meters along the axis from the ground, on the side facing (dx, dz)
function anchors.TrunkPoint(trunk, s, dx, dz, standoff)
	local frames, ground, profile = anchors.Unpack(trunk)
	local at = ground + s
	local cx, cy, cz, f = frame_at(frames, at)
	local angle = math.atan2(dx * f.bx + dz * f.bz, dx * f.nx + dz * f.nz)
	local r = profile_radius(profile, trunk.slabs, trunk.from, at, angle) + (standoff or 0)
	local c, sn = cos(angle), sin(angle)
	local ux, uy, uz = f.nx * c + f.bx * sn, f.ny * c + f.by * sn, f.nz * c + f.bz * sn
	return Vec3(cx + ux * r, cy + uy * r, cz + uz * r),
	Vec3(cx, cy, cz),
	r,
	Vec3(f.tx, f.ty, f.tz)
end

return anchors
