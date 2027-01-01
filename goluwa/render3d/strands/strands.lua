-- the hairs of a mesh that are drawn one by one, see passes.lua. A mesh with polygon.Strands (strands.New) keeps its cards for shadows, the
-- ray traced scene and as what moves the hairs: every point of a hair lies somewhere on a card, so it follows the skin and the flexes of it.
-- Hair that only goes along with its entity, as that on a head, has points of its own instead (config.IsFree), and moves on its own when it has
-- config.Guides (guides.lua). Hair with config.OnSkin grows out of
-- the triangles of a mesh that is drawn as well, whose material has it as skin_fuzz = {Get = function(polygon), Color = {r, g, b}, Thickness = 1}
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local pvars = import("goluwa/cli/pvars.lua")
local guides = import("goluwa/render3d/strands/guides.lua")
local strands = {}
pvars.StartGroup("Rendering", "Strands", {store = false})
strands.enabled = pvars.Setup2{
	key = "r_strands",
	default = true,
	help = "draw the hairs of eyelashes, eyebrows and some haircuts one by one with compute shaders, off draws the cards they lie on",
	callback = function(value, initial)
		if initial then return end

		import("goluwa/entities/components/visual.lua").Library.InvalidateSceneAcceleration()
	end,
}
pvars.EndGroup()
local StaticPoint = ffi.typeof([[struct {
	uint32_t vertex;
	uint8_t stride;
	uint8_t last;
	uint8_t tone;
	uint8_t order;
	float across;
	float along;
	float radius;
	float at;
}]])
local StaticPoints = ffi.typeof("$[?]", StaticPoint)
-- as large, with last, tone, order and radius at the same places
local FreePoint = ffi.typeof([[struct {
	float x;
	uint8_t at;
	uint8_t last;
	uint8_t tone;
	uint8_t order;
	float y;
	float z;
	float radius;
	uint8_t normal[3];
	uint8_t open;
}]])
local FreePoints = ffi.typeof("$[?]", FreePoint)
assert(ffi.sizeof(FreePoint) == ffi.sizeof(StaticPoint))
-- as large as well, x to z are off the skin in SKIN_REACH / 127 meters
local SkinPoint = ffi.typeof([[struct {
	uint32_t a;
	uint8_t at;
	uint8_t last;
	uint8_t tone;
	uint8_t order;
	uint16_t b;
	uint16_t c;
	uint16_t to_b;
	uint16_t to_c;
	float radius;
	int8_t x;
	int8_t y;
	int8_t z;
	int8_t unused;
}]])
local Uints = ffi.typeof("uint32_t[?]")
local SkinPointer = ffi.typeof("$ *", SkinPoint)
assert(ffi.sizeof(SkinPoint) == ffi.sizeof(StaticPoint))
strands.SKIN_REACH = 0.005
local rows = {}
strands.rows = rows
-- counted up by each row that is another one
strands.version = 0
local STRAND = {}
STRAND.__index = STRAND

-- what the hairs of a mesh are made of. The color is multiplied by that of the material
function strands.New(config)
	return setmetatable(
		{
			Color = config.Color or {1, 1, 1},
			ColorTip = config.ColorTip or config.Color or {1, 1, 1},
			Roughness = config.Roughness or 0.5,
			IsFree = config.IsFree or config.OnSkin or false,
			OnSkin = config.OnSkin or false,
			-- of those on skin, others have what their material says
			Specular = config.Specular or 1,
			Strand = config.Strand or 1,
			Scatter = config.Scatter or 1,
			Transmission = config.Transmission or 0,
			Guides = config.Guides,
			bound = config.Guides and Uints(4096) or nil,
			list = {},
			free = (config.IsFree or config.OnSkin) and FreePoints(4096) or nil,
			free_capacity = 4096,
			free_count = 0,
		},
		STRAND
	)
end

-- a point of a hair. It lies on the card whose rows have two vertices, `stride` apart: between the row of `vertex` and the next one by `along`,
-- and from the first of the two to the second by `across`. `radius` is in meters, `at` goes from 0 at the root to 1 at the tip and `tone`,
-- from 0 to 1, is how light this hair is, 0.5 for the color as it is
function STRAND:Add(vertex, stride, across, along, radius, at, tone, is_last)
	self.list[#self.list + 1] = {vertex, stride, across, along, radius, at, tone, is_last}
	return #self.list
end

-- which hairs stick together when they are wet (StrandWetness of a primitive): the points from first to last are on a card that begins at the vertex
-- own and has its last row of vertices `rows` further, and they go to the one of the same kind that begins at the vertex leader
function STRAND:SetClump(first, last, own, rows, leader)
	self.HasClumps = true

	for i = first, last do
		self.list[i][9], self.list[i][10] = own + rows * 2 ^ 24, leader
	end
end

local function to_byte(value)
	return math.floor(math.min(math.max(value, 0), 1) * 255 + 0.5)
end

local function get_room(self)
	if self.free_count == self.free_capacity then
		local free = FreePoints(self.free_capacity * 2)
		ffi.copy(free, self.free, ffi.sizeof(FreePoint) * self.free_count)
		self.free, self.free_capacity = free, self.free_capacity * 2

		if self.bound then
			local bound = Uints(self.free_capacity)
			ffi.copy(bound, self.bound, 4 * self.free_count)
			self.bound = bound
		end
	end

	if self.bound then self.bound[self.free_count] = guides.NONE end

	self.free_count = self.free_count + 1
	return self.free[self.free_count - 1]
end

-- a point of a hair with IsFree, in the space of the mesh. The normal is the way out of the hair around it, and `open`, from 0 to 1, is how much of
-- the light from all around gets there through the other hairs
function STRAND:AddFree(x, y, z, nx, ny, nz, open, radius, at, tone, is_last)
	local out = get_room(self)
	out.x, out.y, out.z, out.radius = x, y, z, radius
	out.normal[0], out.normal[1], out.normal[2] = to_byte(nx * 0.5 + 0.5), to_byte(ny * 0.5 + 0.5), to_byte(nz * 0.5 + 0.5)
	out.open, out.at, out.tone, out.last = to_byte(open), to_byte(at), to_byte(tone), is_last and 1 or 0
end

-- what the last one that was added goes along with, from GUIDES:At
function STRAND:Bind(at)
	self.bound[self.free_count - 1] = at
end

-- a point of a hair with OnSkin. It grows out of the triangle between the vertices a, b and c, `to_b` and `to_c` of the way to those. x is how far
-- it is from there along the edge from a to b, y across that and z along the cross product of the edges from a to b and to c, up to SKIN_REACH
function STRAND:AddOnSkin(a, b, c, to_b, to_c, x, y, z, radius, at, tone, is_last)
	local out = ffi.cast(SkinPointer, get_room(self))
	local steps = 127 / strands.SKIN_REACH
	out.a, out.b, out.c, out.radius = a, b, c, radius
	out.to_b, out.to_c = math.floor(to_b * 65535 + 0.5), math.floor(to_c * 65535 + 0.5)
	out.x = math.clamp(math.round(x * steps), -127, 127)
	out.y = math.clamp(math.round(y * steps), -127, 127)
	out.z = math.clamp(math.round(z * steps), -127, 127)
	out.at, out.tone, out.last = to_byte(at), to_byte(tone), is_last and 1 or 0
end

-- sets the normals and `open` of what there is by the hairs around it, see openness.lua
function STRAND:BakeOpenness(get_height, own, dense)
	import("goluwa/render3d/strands/openness.lua")(self.free, self.free_count, get_height, own, dense)
end

-- after BakeOpenness: leaves out the hairs that are nowhere as open as this, which others cover from all sides
function STRAND:RemoveHidden(open)
	local points, to, first, most = self.free, 0, 0, 0

	for i = 0, self.free_count - 1 do
		most = math.max(most, points[i].open)

		if points[i].last == 1 then
			if most > open * 255 then
				for k = first, i do
					points[to] = points[k]

					if self.bound then self.bound[to] = self.bound[k] end

					to = to + 1
				end
			end

			first, most = i + 1, 0
		end
	end

	self.free_count = to
end

-- mixed, so that any number of the first of them are spread over all of the hair
local function mix_free(self)
	local count = self.free_count
	local starts, hairs = {}, 0
	local first = 0

	for i = 0, count - 1 do
		if self.free[i].last == 1 then
			hairs = hairs + 1
			starts[hairs] = {first, i - first + 1}
			first = i + 1
		end
	end

	local seed = 1

	for i = hairs, 2, -1 do
		seed = seed * 16807 % 2147483647
		local k = seed % i + 1
		starts[i], starts[k] = starts[k], starts[i]
	end

	local data = FreePoints(count)
	local bound = self.bound and Uints(count)
	local at = 0

	for i = 1, hairs do
		local from, points = starts[i][1], starts[i][2]
		ffi.copy(data + at, self.free + from, ffi.sizeof(FreePoint) * points)

		if bound then ffi.copy(bound + at, self.bound + from, 4 * points) end

		for k = at, at + points - 1 do
			data[k].order = math.floor((i - 1) / hairs * 256)
		end

		at = at + points
	end

	self.bound = bound or nil
	return ffi.cast(ffi.typeof("$ *", StaticPoint), data), at, data
end

function STRAND:GetCount()
	return self.data and self.count or self.IsFree and self.free_count or #self.list
end

-- how many of the points there are when only a share of the hairs is drawn. Only those with IsFree are in the order that they are left out in
function STRAND:GetCountOf(share)
	if not self.IsFree or share >= 1 then return self.count end

	local data = ffi.cast(ffi.typeof("$ *", FreePoint), self.data)
	local limit = share * 255
	local low, high = 0, self.count

	while low < high do
		local middle = math.floor((low + high) / 2)

		if data[middle].order <= limit then low = middle + 1 else high = middle end
	end

	return low
end

-- the points as the shaders read them, after which there can be no more of them
function STRAND:GetData()
	if self.data then return self.data end

	if self.IsFree then
		self.data, self.count, self.anchor = mix_free(self)
		self.free = nil
		return self.data
	end

	local count = #self.list
	local data = StaticPoints(count)
	local order = 0

	if self.HasClumps then
		self.clumps = Uints(count * 2)

		for i, point in ipairs(self.list) do
			self.clumps[i * 2 - 2], self.clumps[i * 2 - 1] = point[9] or 0, point[10] or 0
		end
	end

	for i, point in ipairs(self.list) do
		local out = data[i - 1]
		out.vertex, out.stride = point[1], point[2]
		out.across, out.along, out.radius, out.at = point[3], point[4], point[5], point[6]
		out.tone = math.floor(math.min(math.max(point[7], 0), 1) * 255 + 0.5)
		-- which ones are left out first where they are small
		out.order = math.floor(order * 0.6180339887 % 1 * 255)
		out.last = point[8] and 1 or 0

		if point[8] then order = order + 1 end
	end

	self.data, self.count, self.list = data, count, nil
	return data
end

-- the second one is there the first time, and has what has to be copied to the first
function STRAND:GetBuffer()
	if self.buffer then return self.buffer end

	local data = self:GetData()
	local size = ffi.sizeof(StaticPoint) * self.count
	self.buffer = render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
		memory_property = {"device_local"},
		label = "strand points",
	}
	return self.buffer,
	render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"transfer_src"},
		memory_property = {"host_visible", "host_coherent"},
		data = data,
		label = "strand points upload",
	}
end

-- the same for what the points go along with, for those with Guides
function STRAND:GetBoundBuffer()
	if self.bound_buffer then return self.bound_buffer end

	self:GetData()
	local size = 4 * self.count
	self.bound_buffer = render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
		memory_property = {"device_local"},
		label = "strand guides",
	}
	return self.bound_buffer,
	render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"transfer_src"},
		memory_property = {"host_visible", "host_coherent"},
		data = self.bound,
		label = "strand guides upload",
	}
end

-- the same for what they stick to, for those with HasClumps
function STRAND:GetClumpBuffer()
	if self.clump_buffer then return self.clump_buffer end

	self:GetData()
	local size = 8 * self.count
	self.clump_buffer = render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"storage_buffer", "shader_device_address", "transfer_dst"},
		memory_property = {"device_local"},
		label = "strand clumps",
	}
	return self.clump_buffer,
	render.CreateBuffer{
		byte_size = size,
		buffer_usage = {"transfer_src"},
		memory_property = {"host_visible", "host_coherent"},
		data = self.clumps,
		label = "strand clumps upload",
	}
end

-- for model files (model/file.lua): what is said about the hairs, and add(pointer, bytes), which returns where it put the points
function strands.Serialize(self, add)
	local data = self:GetData()
	return {
		color = self.Color,
		color_tip = self.ColorTip,
		roughness = self.Roughness,
		count = self.count,
		is_free = self.IsFree or nil,
		point_size = ffi.sizeof(StaticPoint),
		offset = add(data, ffi.sizeof(StaticPoint) * self.count),
		guides = self.Guides and self.Guides:Serialize(add) or nil,
		bound = self.Guides and add(self.bound, 4 * self.count) or nil,
		clumps = self.HasClumps and add(self.clumps, 8 * self.count) or nil,
	}
end

-- nil for points of another version, whose model shows its cards
function strands.Deserialize(info, blob)
	if info.point_size ~= ffi.sizeof(StaticPoint) then return end

	local self = strands.New{
		Color = info.color,
		ColorTip = info.color_tip,
		Roughness = info.roughness,
		IsFree = info.is_free,
		Guides = info.guides and guides.Deserialize(info.guides, blob) or nil,
	}
	self.data, self.count, self.list = StaticPoints(info.count), info.count, nil
	self.free = nil
	ffi.copy(self.data, blob + info.offset, ffi.sizeof(StaticPoint) * info.count)

	if info.clumps then
		self.HasClumps = true
		self.clumps = Uints(info.count * 2)
		ffi.copy(self.clumps, blob + info.clumps, 8 * info.count)
	end

	if info.guides then
		self.bound = Uints(info.count)
		ffi.copy(self.bound, blob + info.bound, 4 * info.count)
	end

	return self
end

function strands.Get(polygon3d)
	return polygon3d.Strands or polygon3d.SkinSource and polygon3d.SkinSource.Strands
end

-- a pixel keeps its nearest hairs with 64 bit atomics that return the old value, which apple gpus lack. The cards are drawn there
function strands.IsSupported()
	return render.GetDevice().buffer_int64_atomics_supported
end

function strands.IsAvailable()
	return strands.enabled:Get() and
		strands.IsSupported() and
		import("goluwa/render3d/render3d.lua").IsPassEnabled("translucent")
end

function strands.IsEligible(entry)
	return strands.Get(entry.polygon3d) ~= nil and strands.IsAvailable()
end

-- fuzz is what grows on the skin of the entry, which has a row of its own
function strands.SetRow(id, entry, material, fuzz)
	if fuzz then id = "fuzz" .. id end

	local row = rows[id]

	if row and row.entry == entry and row.polygon3d == entry.polygon3d then
		-- the same model with other vertices
		if row.mesh ~= entry.polygon3d.mesh then
			row.mesh = entry.polygon3d.mesh
			strands.version = strands.version + 1
		end

		row.material, row.fuzz = material, fuzz
		return
	end

	local source

	if fuzz then
		source = fuzz.Get(entry.polygon3d)

		if not source then
			rows[id] = nil
			return
		end
	else
		source = strands.Get(entry.polygon3d)
	end

	strands.version = strands.version + 1
	rows[id] = {
		entry = entry,
		polygon3d = entry.polygon3d,
		mesh = entry.polygon3d.mesh,
		material = material,
		fuzz = fuzz,
		source = source,
		last = ffi.new("float[16]"),
		frame = -1,
	}
end

function strands.ClearRow(id, is_fuzz)
	strands.version = strands.version + 1
	rows[is_fuzz and "fuzz" .. id or id] = nil
end

function strands.HasWork()
	return next(rows) ~= nil
end

return strands
