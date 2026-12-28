-- the hairs of a mesh that are drawn one by one, see passes.lua. A mesh with polygon.Strands (strands.New) keeps its cards for shadows, the
-- ray traced scene and as what moves the hairs: every point of a hair lies somewhere on a card, so it follows the skin and the flexes of it
local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local pvars = import("goluwa/cli/pvars.lua")
local strands = {}
pvars.StartGroup("Rendering", "Strands", {store = false})
strands.enabled = pvars.Setup2{
	key = "r_strands",
	default = true,
	help = "draw the hairs of eyelashes and eyebrows one by one with compute shaders, off draws the cards they lie on",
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
local rows = {}
strands.rows = rows
local STRAND = {}
STRAND.__index = STRAND

-- what the hairs of a mesh are made of. The color is multiplied by that of the material
function strands.New(config)
	return setmetatable(
		{
			Color = config.Color or {1, 1, 1},
			ColorTip = config.ColorTip or config.Color or {1, 1, 1},
			Roughness = config.Roughness or 0.5,
			list = {},
		},
		STRAND
	)
end

-- a point of a hair. It lies on the card whose rows have two vertices, `stride` apart: between the row of `vertex` and the next one by `along`,
-- and from the first of the two to the second by `across`. `radius` is in meters, `at` goes from 0 at the root to 1 at the tip and `tone`,
-- from 0 to 1, is how light this hair is, 0.5 for the color as it is
function STRAND:Add(vertex, stride, across, along, radius, at, tone, is_last)
	self.list[#self.list + 1] = {vertex, stride, across, along, radius, at, tone, is_last}
end

function STRAND:GetCount()
	return self.data and self.count or #self.list
end

-- the points as the shaders read them, after which there can be no more of them
function STRAND:GetData()
	if self.data then return self.data end

	local count = #self.list
	local data = StaticPoints(count)
	local order = 0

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

function STRAND:GetBuffer()
	if self.buffer then return self.buffer end

	local data = self:GetData()
	self.buffer = render.CreateBuffer{
		byte_size = ffi.sizeof(StaticPoint) * self.count,
		buffer_usage = {"storage_buffer", "shader_device_address"},
		memory_property = {"host_visible", "host_coherent"},
		data = data,
		label = "strand points",
	}
	return self.buffer
end

-- for model files (model/file.lua): what is said about the hairs, and add(pointer, bytes), which returns where it put the points
function strands.Serialize(self, add)
	local data = self:GetData()
	return {
		color = self.Color,
		color_tip = self.ColorTip,
		roughness = self.Roughness,
		count = self.count,
		point_size = ffi.sizeof(StaticPoint),
		offset = add(data, ffi.sizeof(StaticPoint) * self.count),
	}
end

-- nil for points of another version, whose model shows its cards
function strands.Deserialize(info, blob)
	if info.point_size ~= ffi.sizeof(StaticPoint) then return end

	local self = strands.New{Color = info.color, ColorTip = info.color_tip, Roughness = info.roughness}
	self.data, self.count, self.list = StaticPoints(info.count), info.count, nil
	ffi.copy(self.data, blob + info.offset, ffi.sizeof(StaticPoint) * info.count)
	return self
end

function strands.Get(polygon3d)
	return polygon3d.Strands or polygon3d.SkinSource and polygon3d.SkinSource.Strands
end

function strands.IsEligible(entry)
	return strands.Get(entry.polygon3d) ~= nil and
		strands.enabled:Get() and
		import("goluwa/render3d/render3d.lua").IsPassEnabled("translucent")
end

function strands.SetRow(id, entry, material)
	local row = rows[id]

	if row and row.entry == entry and row.polygon3d == entry.polygon3d then
		row.material = material
		return
	end

	rows[id] = {
		entry = entry,
		polygon3d = entry.polygon3d,
		material = material,
		last = ffi.new("float[16]"),
		frame = -1,
	}
end

function strands.ClearRow(id)
	rows[id] = nil
end

function strands.HasWork()
	return next(rows) ~= nil
end

return strands
