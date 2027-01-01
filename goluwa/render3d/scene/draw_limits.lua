local ffi = require("ffi")
local render = import("goluwa/render/render.lua")
local vulkan = import("goluwa/render/vulkan/internal/vulkan.lua")
-- KosmicKrisp walks every command an indirect draw may have, used or not, and 30000 unused ones in each set of draws took
-- 4 ms of an M2. This keeps the most a draw may have near what the gpu counted a few frames ago. Anything that could make
-- the count jump (a turn, a scene that changed) gets the full room back until the counts have caught up, since a draw
-- past the limit would be missing from the picture
local draw_limits = {}
local RING = 4
local GROWTH = 2
local ROOM = 2048
local APPLE = 0x106B
-- how far the camera may have gone since the count was taken
local MOVE = 2
local TURN = math.cos(math.rad(10))
local copy = ffi.new(ffi.typeof("$[1]", vulkan.vk.VkBufferCopy))
local active

-- shadow maps are drawn before the first frame has begun
local function get_serial()
	return render.frame_serial or 0
end

function draw_limits.IsActive()
	if active == nil then
		active = render.GetPhysicalDevice():GetProperties().vendorID == APPLE
	end

	return active
end

local META = {}
META.__index = META

-- for a buffer of so many counts
function draw_limits.New(size, label)
	return setmetatable({size = size, label = label, ring = {}, full_until = 0}, META)
end

-- once per frame, before the limits are asked for. scene is anything that changes with the scene
function META:Update(scene, position, forward)
	local serial = get_serial()

	if self.scene ~= scene or serial - (self.serial or -1) > 1 then
		self.full_until = serial + RING + 1
	end

	self.scene = scene
	self.serial = serial
	self.position = position:Copy()
	self.forward = forward:Copy()
end

-- after the counts of this frame are written, outside of a render pass
function META:Record(cmd, buffer)
	local index = get_serial() % RING + 1
	local entry = self.ring[index]

	if not entry then
		local host = render.CreateBuffer{
			byte_size = self.size * 4,
			buffer_usage = {"transfer_dst"},
			memory_property = {"host_visible", "host_coherent", "host_cached"},
			label = self.label,
		}
		entry = {
			buffer = host,
			pointer = ffi.cast("uint32_t *", host:Map()),
			counts = ffi.new("uint32_t[?]", self.size),
		}
		self.ring[index] = entry
	elseif entry.serial == get_serial() - RING then
		-- what the frame that used this buffer last counted, before this one writes over it
		ffi.copy(entry.counts, entry.pointer, self.size * 4)
		entry.known = entry.serial
		entry.is_near = (
				self.position - entry.position
			):GetLength() < MOVE and
			self.forward:GetDot(entry.forward) > TURN
	end

	cmd:PipelineBarrier{srcStage = "compute", dstStage = "transfer", memoryBarrier = true}
	copy[0].size = self.size * 4
	cmd:CopyBuffer(buffer, entry.buffer, copy, 1)
	entry.serial = get_serial()
	entry.position = self.position
	entry.forward = self.forward
	self.newest = entry
end

function META:Get(index, full)
	local entry = self.newest

	if
		not entry or
		entry.serial ~= get_serial()
		or
		entry.known ~= get_serial() - RING or
		not entry.is_near or
		get_serial() < self.full_until
	then
		return full
	end

	return math.min(full, entry.counts[index] * GROWTH + ROOM)
end

return draw_limits
