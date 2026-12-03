local street = {}

local exp, floor, sin, cos, pi = math.exp, math.floor, math.sin, math.cos, math.pi

do
	local function hash(ix, iz, seed)
		local h = sin(ix * 127.1 + iz * 311.7 + seed * 74.7) * 43758.5453
		return h - floor(h)
	end

	local function smooth(t)
		return t * t * (3 - 2 * t)
	end

	local function value(x, z, seed)
		local ix, iz = floor(x), floor(z)
		local fx, fz = smooth(x - ix), smooth(z - iz)
		local a, b = hash(ix, iz, seed), hash(ix + 1, iz, seed)
		local c, d = hash(ix, iz + 1, seed), hash(ix + 1, iz + 1, seed)
		return a + (b - a) * fx + (c - a) * fz + (a - b - c + d) * fx * fz
	end

	function street.Noise(x, z, seed)
		return (
				value(x, z, seed) * 0.6 + value(x * 2.3, z * 2.3, seed + 1) * 0.3 + value(x * 5.1, z * 5.1, seed + 2) * 0.1
			) * 2 - 1
	end
end

function street.Dust(config, seed, x, z, edges)
	local edge = 0

	for _, d in ipairs(edges) do
		edge = edge + exp(-d / config.edge_width)
	end

	local tracks = 0

	for _, lane in ipairs(config.lanes) do
		for _, side in ipairs{-1, 1} do
			tracks = tracks + exp(-((z - lane - side * config.track_gauge / 2) / config.track_width) ^ 2)
		end
	end

	local broad = street.Noise(x / config.patch_size, z / config.patch_size, seed)
	return config.dust + edge * config.edge_dust + broad * config.dust_variation - tracks * config.track_clean
end

do
	local Path = {}
	Path.__index = Path

	function street.Path(definition)
		local self = setmetatable({segments = {}, length = 0}, Path)
		local x, z, heading = definition.start[1], definition.start[2], math.rad(definition.heading)

		for _, piece in ipairs(definition) do
			local segment = {s0 = self.length, x = x, z = z, heading = heading}

			if piece.radius then
				assert(math.abs(piece.angle) < 180, "a path arc turns less than 180 degrees")
				segment.radius = piece.radius
				segment.angle = math.rad(piece.angle)
				segment.sign = piece.angle > 0 and 1 or -1
				segment.length = piece.radius * math.abs(segment.angle)
			else
				segment.length = piece.length
			end

			self.segments[#self.segments + 1] = segment
			self.length = self.length + segment.length
			x, z, heading = self:Frame(self.length)
		end

		return self
	end

	function Path:Segment(s)
		for _, segment in ipairs(self.segments) do
			if s <= segment.s0 + segment.length then return segment end
		end

		return self.segments[#self.segments]
	end

	function Path:Frame(s)
		local segment = self:Segment(s)
		local t = s - segment.s0
		local h = segment.heading

		if not segment.radius then
			return segment.x + cos(h) * t, segment.z + sin(h) * t, h
		end

		local r, sign = segment.radius, segment.sign
		local cx, cz = segment.x - sin(h) * r * sign, segment.z + cos(h) * r * sign
		local now = h + sign * t / r
		return cx + sin(now) * r * sign, cz - cos(now) * r * sign, now
	end

	function Path:Point(s, d)
		local x, z, h = self:Frame(s)
		return x - sin(h) * d, z + cos(h) * d, h
	end

	function Path:Corners()
		local out = {{self.segments[1].x, self.segments[1].z}}

		for _, segment in ipairs(self.segments) do
			if segment.radius then
				local reach = segment.radius * math.tan(math.abs(segment.angle) / 2)
				out[#out + 1] = {
					segment.x + cos(segment.heading) * reach,
					segment.z + sin(segment.heading) * reach,
				}
			end
		end

		local x, z = self:Frame(self.length)
		out[#out + 1] = {x, z}
		return out
	end

	function Path:Offset(d)
		local corners = self:Corners()
		local out = {}

		for i, p in ipairs(corners) do
			local a, b = corners[math.max(i - 1, 1)], corners[math.min(i + 1, #corners)]
			local nx, nz = 0, 0

			for _, edge in ipairs{{a, p}, {p, b}} do
				local dx, dz = edge[2][1] - edge[1][1], edge[2][2] - edge[1][2]
				local length = math.sqrt(dx * dx + dz * dz)

				if length > 0 then
					local ex, ez = -dz / length, dx / length

					if nx == 0 and nz == 0 then
						nx, nz = ex, ez
					else
						local k = 1 / (1 + nx * ex + nz * ez)
						nx, nz = (nx + ex) * k, (nz + ez) * k
					end
				end
			end

			out[i] = {p[1] + nx * d, p[2] + nz * d}
		end

		return out
	end

	-- the path coordinates of a world point: the segment whose span holds it with the smallest offset, the ends extended
	function Path:Project(x, z)
		local best_s, best_d

		for i, segment in ipairs(self.segments) do
			local h, t, d = segment.heading

			if segment.radius then
				local r, sign = segment.radius, segment.sign
				local cx, cz = segment.x - sin(h) * r * sign, segment.z + cos(h) * r * sign
				local k = sign * math.sqrt((x - cx) ^ 2 + (z - cz) ^ 2)
				local now = math.atan2((x - cx) / k, -(z - cz) / k)
				local turn = (now - h + pi) % (2 * pi) - pi
				t = turn * r * sign
				d = r * sign - k
			else
				local dx, dz = x - segment.x, z - segment.z
				t = dx * cos(h) + dz * sin(h)
				d = -dx * sin(h) + dz * cos(h)
			end

			local from = i == 1 and -math.huge or 0
			local to = i == #self.segments and math.huge or segment.length

			if t >= from and t <= to and (not best_d or math.abs(d) < math.abs(best_d)) then
				best_s, best_d = segment.s0 + t, d
			end
		end

		return best_s, best_d
	end

	-- how far a ray from the path at s toward a side travels before it crosses a polyline, or fallback when it never does
	function Path:Reach(s, side, polyline, fallback)
		local ox, oz = self:Point(s, 0)
		local rx, rz = self:Point(s, side)
		rx, rz = rx - ox, rz - oz
		local best = math.huge

		for i = 1, #polyline - 1 do
			local a, b = polyline[i], polyline[i + 1]
			local ex, ez = b[1] - a[1], b[2] - a[2]
			local den = rx * ez - rz * ex

			if math.abs(den) > 1e-9 then
				local ax, az = a[1] - ox, a[2] - oz
				local t = (ax * ez - az * ex) / den
				local u = (ax * rz - az * rx) / den

				if t > 0 and u >= 0 and u <= 1 then best = math.min(best, t) end
			end
		end

		return best == math.huge and fallback or best
	end

	function Path:Breaks(spacing, d, arc_spacing, arc_step)
		local out = {}

		for _, segment in ipairs(self.segments) do
			local count

			if segment.radius then
				local length = math.abs(segment.angle) * (segment.radius - segment.sign * d)
				count = math.max(floor(length / arc_spacing + 0.5), math.ceil(math.abs(segment.angle) / arc_step))
			else
				count = floor(segment.length / spacing + 0.5)
			end

			count = math.max(count, 1)

			for k = 0, count - 1 do
				out[#out + 1] = segment.s0 + k / count * segment.length
			end
		end

		out[#out + 1] = self.length
		return out
	end
end

function street.SidewalkBounds(config)
	local back = config.curb == "slanted" and
		config.curb_run + config.curb_top or
		config.curb_width
	local back_d = config.width / 2 + config.gutter + back
	return back_d, back_d + config.sidewalk
end

-- the height a resolved street_strip config gives its sidewalk at a world point relative to the flat top: the settle field sinks broad
-- patches and each heave ({x, z, radius, height}, roots under a tree) lifts a dome
function street.SettleLift(config, x, z)
	local n = street.Noise(x / config.settle_size, z / config.settle_size, config.seed + 17) * 0.5 + 0.5
	local lift = -config.settle * config.age * math.max(n * 1.6 - 0.6, 0) ^ 2

	for _, heave in ipairs(config.heave) do
		local distance = math.sqrt((x - heave[1]) ^ 2 + (z - heave[2]) ^ 2)

		if distance < heave[3] then
			lift = lift + heave[4] * (1 - distance / heave[3]) ^ 2
		end
	end

	return lift
end

-- SettleLift where a point lies on a sidewalk of the street, 0 on the road and past the property lines
function street.GroundLift(config, path, x, z)
	local s, d = path:Project(x, z)
	local back_d, walk_d = street.SidewalkBounds(config)
	local side = d < 0 and -1 or 1

	if
		math.abs(d) < back_d or
		math.abs(d) > path:Reach(s, side, path:Offset(side * walk_d), walk_d)
	then
		return 0
	end

	return street.SettleLift(config, x, z)
end

return street
