local MeshBuilder = import("lua/procedural/mesh_builder.lua")
local foliage = import("lua/foliage/foliage.lua")
local fairy_lights = {}
fairy_lights.DEFAULTS = {
	style = "bulbs",
	material = "fairy_bulb_cool",
	plastic = "fairy_plastic",
	start = 0.3,
	top = 3.5,
	wire_length = 40,
	pitch = 0.12,
	pitch_jitter = 0.5,
	loops = 0.06,
	hug = 1.4,
	spacing = 0.1,
	wire_radius = 0.0025,
	standoff = 0.006,
	bulb_size = 1,
}

function fairy_lights.Config(overrides)
	local out = {}

	for key, value in pairs(fairy_lights.DEFAULTS) do
		out[key] = value
	end

	for key, value in pairs(overrides) do
		assert(fairy_lights.DEFAULTS[key] ~= nil, "unknown fairy lights key " .. tostring(key))
		out[key] = value
	end

	return out
end

function fairy_lights.AddParts(parts, wood, axis, chain, config, rng, build)
	local plastic, glow = fairy_lights.Wrap(wood, axis, chain, config, rng)

	if not plastic:IsEmpty() then
		parts[#parts + 1] = {mesh = plastic:Build(build), material = foliage.GetMaterial(config.plastic)}
	end

	parts[#parts + 1] = {mesh = glow:Build(build), material = foliage.GetMaterial(config.material)}
end

local sin, cos, sqrt, floor, max, min, pi = math.sin, math.cos, math.sqrt, math.floor, math.max, math.min, math.pi
local TAU = pi * 2
local BINS = 48
local SLAB = 0.1

local function build_frames(axis)
	local frames = {}
	local s = 0
	local nx, ny, nz

	for i = 1, #axis - 1 do
		local a, b = axis[i].pos, axis[i + 1].pos
		local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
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
			x = a.x,
			y = a.y,
			z = a.z,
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
			ra = axis[i].radius,
			rb = axis[i + 1].radius,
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

local function wrap_path(frames, profile, slabs, from, to, config, rng)
	local path = {}
	local angle = rng:Next() * TAU
	local spin = rng:Next() < 0.5 and -1 or 1
	local s = from
	local length = 0
	local step = TAU / 40
	local turn_pitch = config.pitch
	local loop = 0
	local offset = config.wire_radius + config.standoff
	local turns = 0

	local function place(a, at)
		local cx, cy, cz, f = frame_at(frames, at)
		local r = profile_radius(profile, slabs, from, at, a) + offset
		local c, sn = cos(a), sin(a)
		local ux, uy, uz = f.nx * c + f.bx * sn, f.ny * c + f.by * sn, f.nz * c + f.bz * sn
		return {x = cx + ux * r, y = cy + uy * r, z = cz + uz * r, ox = ux, oy = uy, oz = uz}
	end

	local first = place(angle, s)
	path[1] = {
		x = first.x + first.ox * 0.08,
		y = 0.02,
		z = first.z + first.oz * 0.08,
		ox = first.ox,
		oy = first.oy,
		oz = first.oz,
	}
	local prev = path[1]

	while length < config.wire_length and s < to do
		local point = place(angle, s)
		local dx, dy, dz = point.x - prev.x, point.y - prev.y, point.z - prev.z
		length = length + sqrt(dx * dx + dy * dy + dz * dz)
		path[#path + 1] = point
		prev = point
		angle = angle + step * spin
		turns = turns + step / TAU

		if turns >= 1 then
			turns = turns - 1
			turn_pitch = config.pitch * (1 + config.pitch_jitter * (rng:Next() * 2 - 1))

			if rng:Next() < config.loops then loop = 0.5 end
		end

		local pitch = turn_pitch

		if loop > 0 then
			pitch = -config.pitch * 0.6
			loop = loop - step / TAU
		end

		s = max(s + pitch * step / TAU, from)
	end

	return path
end

local function add_bulb(plastic, glow, pos, dir, size, phase)
	local socket = 0.012 * size
	local r = 0.006 * size
	local x, y, z = pos.x, pos.y, pos.z
	local dx, dy, dz = dir[1], dir[2], dir[3]
	plastic:Tube(
		{
			{x, y, z, r * 0.9, 0, phase, 1},
			{x + dx * socket, y + dy * socket, z + dz * socket, r, 0, phase, 1},
		},
		{sides = 5}
	)
	local bx, by, bz = x + dx * socket, y + dy * socket, z + dz * socket
	glow:Tube(
		{
			{bx, by, bz, r * 1.05, 0, phase, 1},
			{bx + dx * r * 0.9, by + dy * r * 0.9, bz + dz * r * 0.9, r * 0.85, 0, phase, 1},
		},
		{sides = 5, cap = true}
	)
end

function fairy_lights.Wrap(wood, axis, chain, config, rng)
	local frames, ground = build_frames(axis)
	local from, to = ground + config.start, ground + config.top
	local profile, slabs = build_profile(wood, frames, from, to, config.hug)
	local path = wrap_path(frames, profile, slabs, from, to, config, rng:Fork("path"))
	local plastic, glow = MeshBuilder.New(), MeshBuilder.New()
	plastic:SetChain(unpack(chain))
	glow:SetChain(unpack(chain))
	local wire = config.style == "rope" and glow or plastic
	local ring = {}

	for i, point in ipairs(path) do
		ring[i] = {point.x, point.y, point.z, config.wire_radius, 0, 0, 1}
	end

	wire:Tube(ring, {sides = config.style == "rope" and 6 or 4})

	if config.style == "bulbs" then
		local bulb_rng = rng:Fork("bulbs")
		local next_at = config.spacing * bulb_rng:Next()
		local travelled = 0

		for i = 2, #path do
			local a, b = path[i - 1], path[i]
			local tx, ty, tz = b.x - a.x, b.y - a.y, b.z - a.z
			local segment = sqrt(tx * tx + ty * ty + tz * tz)

			if segment > 0 then
				tx, ty, tz = tx / segment, ty / segment, tz / segment

				while next_at <= travelled + segment do
					local k = (next_at - travelled) / segment
					local pos = {
						x = a.x + tx * segment * k,
						y = a.y + ty * segment * k,
						z = a.z + tz * segment * k,
					}
					local swing = bulb_rng:Range(-0.7, 0.7)
					local lift = bulb_rng:Range(-0.35, 0.35)
					local dx, dy, dz = b.ox + tx * swing, b.oy + lift + ty * swing, b.oz + tz * swing
					local dlen = sqrt(dx * dx + dy * dy + dz * dz)
					add_bulb(
						plastic,
						glow,
						pos,
						{dx / dlen, dy / dlen, dz / dlen},
						config.bulb_size,
						bulb_rng:Next()
					)
					next_at = next_at + config.spacing * bulb_rng:Range(0.85, 1.15)
				end
			end

			travelled = travelled + segment
		end
	end

	return plastic, glow
end

return fairy_lights
