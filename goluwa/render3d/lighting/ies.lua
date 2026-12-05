local ffi = require("ffi")
local vfs = import("goluwa/vfs.lua")
local Texture = import("goluwa/render/texture.lua")
local ies = {}
ies.WIDTH = 128
ies.HEIGHT = 180
local FloatArray = ffi.typeof("float[?]")
local FEET = 0.3048
local Profile = {}
Profile.__index = Profile

function ies.Parse(text)
	local lines = {}

	for line in (text .. "\n"):gmatch("([^\r\n]*)\r?\n") do
		lines[#lines + 1] = line
	end

	local tilt_line

	for i, line in ipairs(lines) do
		if line:find("^%s*TILT%s*=") then
			tilt_line = i

			break
		end
	end

	assert(tilt_line, "ies: no TILT line")
	local tilt = lines[tilt_line]:match("TILT%s*=%s*(%S+)")
	local numbers = {}

	for i = tilt_line + 1, #lines do
		for token in lines[i]:gmatch("[^%s,\26]+") do
			numbers[#numbers + 1] = assert(tonumber(token), "ies: not a number: " .. token)
		end
	end

	local cursor = 1

	local function take()
		local value = numbers[cursor]
		assert(value, "ies: the file ends early")
		cursor = cursor + 1
		return value
	end

	if tilt == "INCLUDE" then
		take()

		for _ = 1, take() * 2 do
			take()
		end
	elseif tilt ~= "NONE" then
		error("ies: TILT=" .. tilt .. " (a separate tilt file) is not supported")
	end

	local data = {
		lamps = take(),
		lumens_per_lamp = take(),
		multiplier = take(),
		vertical_count = take(),
		horizontal_count = take(),
		photometric_type = take(),
		units = take(),
		width = take(),
		length = take(),
		height = take(),
		ballast_factor = take(),
		future_use = take(),
		watts = take(),
		vertical = {},
		horizontal = {},
		candela = {},
	}
	assert(data.photometric_type == 1, "ies: only type C photometry is supported")

	for i = 1, data.vertical_count do
		data.vertical[i] = take()
	end

	for i = 1, data.horizontal_count do
		data.horizontal[i] = take()
	end

	local scale = data.multiplier * data.ballast_factor

	for h = 1, data.horizontal_count do
		local row = {}

		for v = 1, data.vertical_count do
			row[v] = take() * scale
		end

		data.candela[h] = row
	end

	return data
end

local function bracket(angles, value)
	local n = #angles

	if n == 1 or value <= angles[1] then return 1, 1, 0 end

	if value >= angles[n] then return n, n, 0 end

	for i = 1, n - 1 do
		if value <= angles[i + 1] then
			return i, i + 1, (value - angles[i]) / (angles[i + 1] - angles[i])
		end
	end
end

local function fold_horizontal(data, c)
	local first, last = data.horizontal[1], data.horizontal[#data.horizontal]
	c = c % 360

	if #data.horizontal == 1 then return first end

	if first == 0 and last == 90 then
		if c > 180 then c = 360 - c end

		if c > 90 then c = 180 - c end

		return c
	end

	if first == 0 and last == 180 then return c > 180 and 360 - c or c end

	if first == 90 and last == 270 then
		if c < 90 then return 180 - c end

		if c > 270 then return 540 - c end

		return c
	end

	return c
end

function ies.Intensity(data, gamma, c)
	local vertical = data.vertical

	if gamma < vertical[1] or gamma > vertical[#vertical] then return 0 end

	local v0, v1, vt = bracket(vertical, gamma)
	local horizontal = data.horizontal
	c = fold_horizontal(data, c)
	local h0, h1, ht

	if
		horizontal[#horizontal] < 360 and
		c > horizontal[#horizontal] and
		horizontal[1] == 0 and
		#horizontal > 1
	then
		h0, h1, ht = #horizontal, 1, (c - horizontal[#horizontal]) / (360 - horizontal[#horizontal])
	else
		h0, h1, ht = bracket(horizontal, c)
	end

	local row0, row1 = data.candela[h0], data.candela[h1]
	local a = row0[v0] + (row0[v1] - row0[v0]) * vt
	local b = row1[v0] + (row1[v1] - row1[v0]) * vt
	return a + (b - a) * ht
end

function ies.Build(data)
	local width, height = ies.WIDTH, ies.HEIGHT
	local values = FloatArray(width * height)
	local peak = 0

	for y = 0, height - 1 do
		local gamma = (y + 0.5) / height * 180

		for x = 0, width - 1 do
			local value = ies.Intensity(data, gamma, (x + 0.5) / width * 360)
			values[y * width + x] = value
			peak = math.max(peak, value)
		end
	end

	assert(peak > 0, "ies: every candela value is zero")
	local integral = 0
	local cell = (math.pi / height) * (2 * math.pi / width)

	for y = 0, height - 1 do
		local sine = math.sin((y + 0.5) / height * math.pi)

		for x = 0, width - 1 do
			local i = y * width + x
			values[i] = values[i] / peak
			integral = integral + values[i] * sine * cell
		end
	end

	local unit = data.units == 1 and FEET or 1
	local w, l = math.abs(data.width) * unit, math.abs(data.length) * unit
	local area

	if data.width < 0 and data.length < 0 then
		area = math.pi * w * w / 4
	elseif w > 0 and l > 0 then
		area = w * l
	end

	return setmetatable(
		{
			width = width,
			height = height,
			values = values,
			peak = peak,
			integral = integral,
			lumens = peak * integral,
			opening_area = area,
		},
		Profile
	)
end

function Profile:Sample(gamma, c)
	local width, height = self.width, self.height
	local y = math.clamp(gamma / 180 * height - 0.5, 0, height - 1)
	local x = (c % 360) / 360 * width - 0.5
	local y0 = math.floor(y)
	local y1 = math.min(y0 + 1, height - 1)
	local x0 = math.floor(x)
	local tx, ty = x - x0, y - y0
	local x1 = (x0 + 1) % width
	x0 = x0 % width
	local values = self.values
	local a = values[y0 * width + x0] + (
			values[y0 * width + x1] - values[y0 * width + x0]
		) * tx
	local b = values[y1 * width + x0] + (
			values[y1 * width + x1] - values[y1 * width + x0]
		) * tx
	return a + (b - a) * ty
end

function Profile:GetTexture()
	if not self.texture then
		self.texture = Texture.New{
			width = self.width,
			height = self.height,
			format = "r32_sfloat",
			buffer = self.values,
			sampler = {
				min_filter = "linear",
				mag_filter = "linear",
				wrap_s = "repeat",
				wrap_t = "clamp_to_edge",
			},
		}
		self.texture:SetDebugName("ies profile")
	end

	return self.texture
end

function Profile:GetTextureIndex(pipeline)
	if not self.texture_index and pipeline then
		self.texture_index = pipeline:GetTextureIndex(self:GetTexture())
	end

	return self.texture_index or -1
end

do
	local cache = {}

	function ies.Define(name, data)
		cache[name] = ies.Build(data)
		return cache[name]
	end

	function ies.Load(path)
		local profile = cache[path]

		if not profile then
			profile = ies.Build(ies.Parse(assert(vfs.Read(path), "ies: cannot read " .. path)))
			cache[path] = profile
		end

		return profile
	end
end

return ies
