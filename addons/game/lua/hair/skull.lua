local ffi = require("ffi")
local vertex_layout = import("goluwa/render3d/gbuffer/vertex_layout.lua")
local Polygon3D = import("goluwa/render3d/model/polygon_3d.lua")
local model_file = import("goluwa/render3d/model/file.lua")
local sqrt, floor, min, max, abs = math.sqrt, math.floor, math.min, math.max, math.abs
-- a head that hair lies on: how far its surface is from a point inside of it in every direction. Hair that was made around one head
-- is moved to another with that (Fit). All of it is in meters with the face to -z, y up and its right side at x
local skull = {}
local META = {}
META.__index = META
-- the grid of directions, in steps of 5 degrees: rows from below to straight up, columns around it from the face over the right side
local STEP, LOWEST = 5, -60
local COLUMNS, ROWS = 360 / STEP, (90 - LOWEST) / STEP + 1
-- the ears are left out of the surface that hair is moved by, as they are not at the same place on every head: between these
-- angles from the face, and up to this one, it goes straight from in front of them to behind them
local EAR_FROM, EAR_TO, EAR_TOP = 65, 125, 20
-- how far around in degrees the difference between two heads is evened out, so that locks do not get the shape of a nose
local EVEN = 9
-- how much of a head that hair hardly gets into there is above the skin
local ROOM = 0.0004

local function get_direction(row, column)
	local yaw, pitch = math.rad(column * STEP), math.rad(LOWEST + row * STEP)
	return math.sin(yaw) * math.cos(pitch),
	math.sin(pitch),
	-math.cos(yaw) * math.cos(pitch)
end

local function look_up(grid, x, y, z)
	local column = (math.deg(math.atan2(x, -z)) % 360) / STEP
	local row = max(min((math.deg(math.asin(max(min(y, 1), -1))) - LOWEST) / STEP, ROWS - 1.001), 0)
	local r, c = floor(row), floor(column)
	local fr, fc = row - r, column - c
	local after = (c + 1) % COLUMNS
	c = c % COLUMNS
	local a, b = r * COLUMNS, (r + 1) * COLUMNS
	local low = grid[a + c] * (1 - fc) + grid[a + after] * fc
	local high = grid[b + c] * (1 - fc) + grid[b + after] * fc
	return low * (1 - fr) + high * fr
end

local function new(center, eyes, surface)
	-- without the ears
	local plain = ffi.new("double[?]", ROWS * COLUMNS)
	ffi.copy(plain, surface, ffi.sizeof(plain))
	local from, to = EAR_FROM / STEP, EAR_TO / STEP

	for row = 0, (EAR_TOP - LOWEST) / STEP do
		for side = -1, 1, 2 do
			local a = surface[row * COLUMNS + (from * side) % COLUMNS]
			local b = surface[row * COLUMNS + (to * side) % COLUMNS]

			for i = from + 1, to - 1 do
				local at = row * COLUMNS + (i * side) % COLUMNS
				local t = (i - from) / (to - from)
				-- not above what is there, which can be a head without ears
				plain[at] = min(a + (b - a) * t, surface[at])
			end
		end
	end

	return setmetatable({center = center, eyes = eyes, surface = surface, plain = plain}, META)
end

-- the one that GetData was called on
function skull.FromData(data)
	local surface = ffi.new("double[?]", ROWS * COLUMNS)

	for i = 0, ROWS * COLUMNS - 1 do
		surface[i] = data.surface[i + 1]
	end

	return new(data.center, data.eyes, surface)
end

function META:GetData()
	local surface = {}

	for i = 0, ROWS * COLUMNS - 1 do
		surface[i + 1] = self.surface[i]
	end

	return {center = self.center, eyes = self.eyes, surface = surface}
end

-- the head that a generator has its hair around: center is the point inside, eyes is between the eyes of that head, and
-- get_radius(x, y, z) how far the surface is in a direction
function skull.New(center, eyes, get_radius)
	local surface = ffi.new("double[?]", ROWS * COLUMNS)

	for row = 0, ROWS - 1 do
		for column = 0, COLUMNS - 1 do
			surface[row * COLUMNS + column] = get_radius(get_direction(row, column))
		end
	end

	return new(center, eyes, surface)
end

-- how far the triangles of a head are from a point in every direction, the outermost of them. geometry is that of model_file, place(x, y,
-- z) returns where one of its points is in the space of the hair
local function measure(points, geometry, center)
	local surface = ffi.new("double[?]", ROWS * COLUMNS)
	local cx, cy, cz = center[1], center[2], center[3]
	local cos_step = math.rad(STEP)

	for i = 0, geometry.index_count - 3, 3 do
		local a, b, c = geometry.indices[i] * 3, geometry.indices[i + 1] * 3, geometry.indices[i + 2] * 3
		local ax, ay, az = points[a] - cx, points[a + 1] - cy, points[a + 2] - cz
		local bx, by, bz = points[b] - cx, points[b + 1] - cy, points[b + 2] - cz
		local px, py, pz = points[c] - cx, points[c + 1] - cy, points[c + 2] - cz
		local mx, my, mz = (ax + bx + px) / 3, (ay + by + py) / 3, (az + bz + pz) / 3
		local far = sqrt(mx * mx + my * my + mz * mz)
		local size = sqrt(
			max(
				(ax - mx) ^ 2 + (ay - my) ^ 2 + (az - mz) ^ 2,
				(bx - mx) ^ 2 + (by - my) ^ 2 + (bz - mz) ^ 2,
				(px - mx) ^ 2 + (py - my) ^ 2 + (pz - mz) ^ 2
			)
		)
		-- the directions around it that can meet it
		local reach = math.deg(math.atan2(size, max(far - size, 0.001)))
		local pitch = math.deg(math.asin(max(min(my / far, 1), -1)))
		local yaw = math.deg(math.atan2(mx, -mz))
		local across = abs(pitch) + reach > 85 and
			180 or
			min(reach / math.cos(math.rad(abs(pitch) + reach)), 180)
		local e1x, e1y, e1z = bx - ax, by - ay, bz - az
		local e2x, e2y, e2z = px - ax, py - ay, pz - az

		for row = max(math.ceil((pitch - reach - LOWEST) / STEP), 0), min(floor((pitch + reach - LOWEST) / STEP), ROWS - 1) do
			local first = math.ceil((yaw - across) / STEP)

			for column = first, min(floor((yaw + across) / STEP), first + COLUMNS - 1) do
				local dx, dy, dz = get_direction(row, column)
				local hx, hy, hz = dy * e2z - dz * e2y, dz * e2x - dx * e2z, dx * e2y - dy * e2x
				local det = e1x * hx + e1y * hy + e1z * hz

				if abs(det) > 1e-12 then
					local u = -(ax * hx + ay * hy + az * hz) / det
					local qx, qy, qz = -ay * e1z + az * e1y, -az * e1x + ax * e1z, -ax * e1y + ay * e1x
					local v = (dx * qx + dy * qy + dz * qz) / det

					if u >= -1e-4 and v >= -1e-4 and u + v <= 1.0001 then
						local at = row * COLUMNS + column % COLUMNS
						surface[at] = max(surface[at], (e2x * qx + e2y * qy + e2z * qz) / det)
					end
				end
			end
		end
	end

	-- below its edge it goes on as it is there
	for column = 0, COLUMNS - 1 do
		local last = 0.06

		for row = ROWS - 1, 0, -1 do
			local at = row * COLUMNS + column

			if surface[at] == 0 then surface[at] = last end

			last = surface[at]
		end
	end

	return surface
end

local function get_size(surface)
	local sum = 0
	local first = -LOWEST / STEP + 2

	-- the upper half, without the face
	for row = first, ROWS - 2 do
		for column = 0, COLUMNS - 1 do
			sum = sum + surface[row * COLUMNS + column]
		end
	end

	return sum / ((ROWS - 1 - first) * COLUMNS)
end

-- the head that these triangles are, with the point inside of it that corresponds to that of another
function skull.FromPoints(points, geometry, eyes, other)
	local center, surface
	local size = 1

	for _ = 1, 3 do
		center = {}

		for i = 1, 3 do
			center[i] = eyes[i] + (other.center[i] - other.eyes[i]) * size
		end

		surface = measure(points, geometry, center)
		size = get_size(surface) / get_size(other.surface)
	end

	return new(center, eyes, surface)
end

-- the head of dressing.GetHead, the same way
function skull.FromHead(head, other)
	local geometry = assert(model_file.GetGeometry(head.mesh))
	local points = ffi.new("double[?]", geometry.vertex_count * 3)

	local function place(x, y, z)
		return z - head.origin[3], y - head.origin[2], head.origin[1] - x
	end

	for i = 0, geometry.vertex_count - 1 do
		local p = geometry.vertices[i].position
		points[i * 3], points[i * 3 + 1], points[i * 3 + 2] = place(p[0], p[1], p[2])
	end

	return skull.FromPoints(points, geometry, {place(unpack(head.eyes))}, other)
end

-- a point on it in a direction, height above the skin
function META:Place(x, y, z, height)
	local length = sqrt(x * x + y * y + z * z)
	x, y, z = x / length, y / length, z / length
	local radius = look_up(self.surface, x, y, z) + height
	return self.center[1] + x * radius,
	self.center[2] + y * radius,
	self.center[3] + z * radius
end

-- a capsule in it from the front to the back, as {ax, ay, az, bx, by, bz, radius, radius}
function META:GetCapsule()
	local center, plain = self.center, self.plain
	local back, front = look_up(plain, 0, 0, 1), look_up(plain, 0, 0, -1)
	local radius = math.min(
		look_up(plain, 0, 1, 0),
		look_up(plain, 1, 0, 0),
		look_up(plain, -1, 0, 0),
		back,
		front
	)
	return {
		center[1],
		center[2],
		center[3] - front + radius,
		center[1],
		center[2],
		center[3] + back - radius,
		radius,
		radius,
	}
end

-- how far a point is above the skin, with as much of the ears as ears, from 0 to 1
function META:GetHeight(x, y, z, ears)
	x, y, z = x - self.center[1], y - self.center[2], z - self.center[3]
	local length = max(sqrt(x * x + y * y + z * z), 1e-6)
	x, y, z = x / length, y / length, z / length
	local radius = look_up(self.plain, x, y, z)
	-- above them the head is rounder than what is put in their place
	ears = max(ears, min((y - 0.12) / 0.09, 1))

	if ears > 0 then
		radius = radius + (look_up(self.surface, x, y, z) - radius) * ears
	end

	return length - radius
end

local function get_difference(from, to)
	local raw, out = ffi.new("double[?]", ROWS * COLUMNS), ffi.new("double[?]", ROWS * COLUMNS)

	for i = 0, ROWS * COLUMNS - 1 do
		raw[i] = to.plain[i] - from.plain[i]
	end

	local reach = math.ceil(EVEN * 2 / STEP)

	for row = 0, ROWS - 1 do
		local cos = max(math.cos(math.rad(LOWEST + row * STEP)), 0.05)
		local around = min(math.ceil(reach / cos), COLUMNS / 2)

		for column = 0, COLUMNS - 1 do
			local x, y, z = get_direction(row, column)
			local sum, total = 0, 0

			for r = max(row - reach, 0), min(row + reach, ROWS - 1) do
				local size = max(math.cos(math.rad(LOWEST + r * STEP)), 0.02)

				for c = column - around, column + around - 1 do
					local ox, oy, oz = get_direction(r, c)
					local angle = math.deg(math.acos(max(min(x * ox + y * oy + z * oz, 1), -1))) / EVEN
					local weight = math.exp(-angle * angle) * size
					sum = sum + raw[r * COLUMNS + c % COLUMNS] * weight
					total = total + weight
				end
			end

			out[row * COLUMNS + column] = sum / total
		end
	end

	return out
end

-- where a point that is next to the head `from` is on this one, as a function of it
function META:GetMove(from)
	self.differences = self.differences or {}
	self.differences[from] = self.differences[from] or get_difference(from, self)
	local difference = self.differences[from]
	local fx, fy, fz = unpack(from.center)
	local cx, cy, cz = unpack(self.center)
	return function(x, y, z)
		x, y, z = x - fx, y - fy, z - fz
		local radius = max(sqrt(x * x + y * y + z * z), 1e-6)
		x, y, z = x / radius, y / radius, z / radius
		-- how high it was, which it is at least as high as again
		local height = radius - look_up(from.surface, x, y, z)
		radius = radius + look_up(difference, x, y, z)

		if height > -ROOM then
			radius = max(radius, look_up(self.surface, x, y, z) + min(height, ROOM))
		end

		return cx + x * radius, cy + y * radius, cz + z * radius
	end
end

-- a mesh that was made around the head `from` as it lies on this one
function META:Fit(polygon, from)
	local move = self:GetMove(from)
	local geometry = assert(model_file.GetGeometry(polygon))
	local count = geometry.vertex_count
	local vertices = vertex_layout.ArrayType(count)
	ffi.copy(vertices, geometry.vertices, count * vertex_layout.Stride)

	for i = 0, count - 1 do
		local p = vertices[i].position
		p[0], p[1], p[2] = move(p[0], p[1], p[2])
	end

	local bytes = ffi.sizeof(geometry.index_type) * geometry.index_count
	local indices = ffi.new(geometry.index_type .. "[?]", geometry.index_count)
	ffi.copy(indices, geometry.indices, bytes)
	local out = Polygon3D.New()
	out:UploadVertexArray(vertices, count, indices, geometry.index_count, true)
	out:SetName(polygon:GetName())
	return out
end

return skull
