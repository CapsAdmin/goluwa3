local ffi = require("ffi")
local string_buffer = require("string.buffer")
local vorbis = import("goluwa/codecs/internal/vorbis.lua")
local ffi_copy = ffi.copy
local ffi_string = ffi.string
local FLOAT_SIZE = ffi.sizeof("float")
local Floats = ffi.typeof("float[?]")
local UInt8Ptr = ffi.typeof("const uint8_t *")
local PAGE_HEADER_SIZE = 27
local FLAG_CONTINUED = 1
local FLAG_BEGIN = 2
local ogg_stream = {}
ogg_stream.__index = ogg_stream

-- decodes an ogg vorbis stream as it arrives: Push appends bytes, Decode turns whole pages into packets and packets
-- into pcm (a bounded amount per call, so a burst of data does not stall a frame), Read takes interleaved frames out
-- of the ring. A chained stream (a new track after the previous one ended, as icecast does) restarts the decoder
function ogg_stream.New(buffer_seconds)
	return setmetatable(
		{
			buffer_seconds = buffer_seconds,
			pending = string_buffer.new(),
			packets = {},
			packet_head = 1,
			header_count = 0,
			read_at = 0,
			write_at = 0,
		},
		ogg_stream
	)
end

function ogg_stream:Push(data)
	self.pending:put(data)
end

function ogg_stream:GetChannels()
	return self.info and self.info.channels
end

function ogg_stream:GetSampleRate()
	return self.info and self.info.sample_rate
end

function ogg_stream:GetQueuedFrames()
	return self.write_at - self.read_at
end

function ogg_stream:GetComment(key)
	if not self.comments then return end

	local prefix = key:lower() .. "="

	for _, comment in ipairs(self.comments) do
		if comment:sub(1, #prefix):lower() == prefix then
			return comment:sub(#prefix + 1)
		end
	end
end

function ogg_stream:Read(dst, frames)
	local channels = self.info.channels
	local capacity = self.capacity
	frames = math.min(frames, self.write_at - self.read_at)
	local at = self.read_at % capacity
	local first = math.min(frames, capacity - at)
	ffi_copy(dst, self.ring + at * channels, first * channels * FLOAT_SIZE)

	if first < frames then
		ffi_copy(dst + first * channels, self.ring, (frames - first) * channels * FLOAT_SIZE)
	end

	self.read_at = self.read_at + frames
	return frames
end

function ogg_stream:Write(pcm, frames)
	local channels = self.info.channels
	local capacity = self.capacity

	if frames > capacity then error("decoded block is longer than the ring", 2) end

	-- a consumer that stopped reading (a paused sound) must not make the ring hold stale audio forever
	if self.write_at + frames - self.read_at > capacity then
		self.read_at = self.write_at + frames - capacity
	end

	local at = self.write_at % capacity
	local first = math.min(frames, capacity - at)
	ffi_copy(self.ring + at * channels, pcm, first * channels * FLOAT_SIZE)

	if first < frames then
		ffi_copy(self.ring, pcm + first * channels, (frames - first) * channels * FLOAT_SIZE)
	end

	self.write_at = self.write_at + frames
end

-- splits one complete page into packets; false when the pending bytes do not hold a whole page yet
function ogg_stream:ParsePage()
	local pending = self.pending
	local ptr, size = pending:ref()

	if size < PAGE_HEADER_SIZE then return false end

	ptr = ffi.cast(UInt8Ptr, ptr)

	if ptr[0] ~= 0x4F or ptr[1] ~= 0x67 or ptr[2] ~= 0x67 or ptr[3] ~= 0x53 then
		error("not an ogg page", 2)
	end

	local segment_count = ptr[26]
	local header_size = PAGE_HEADER_SIZE + segment_count

	if size < header_size then return false end

	local payload_size = 0

	for i = 0, segment_count - 1 do
		payload_size = payload_size + ptr[PAGE_HEADER_SIZE + i]
	end

	if size < header_size + payload_size then return false end

	local flags = ptr[5]
	local serial = ptr[14] + ptr[15] * 256 + ptr[16] * 65536 + ptr[17] * 16777216

	if bit.band(flags, FLAG_BEGIN) ~= 0 then
		self.serial = serial
		self.header_count = 0
		self.partial = nil
		self.state = {}
	end

	if serial == self.serial then
		local packets = self.packets
		local offset = header_size
		local partial = bit.band(flags, FLAG_CONTINUED) ~= 0 and self.partial or nil
		self.partial = nil

		for i = 0, segment_count - 1 do
			local length = ptr[PAGE_HEADER_SIZE + i]
			local piece = ffi_string(ptr + offset, length)
			offset = offset + length
			partial = partial and partial .. piece or piece

			if length < 255 then
				packets[#packets + 1] = partial
				partial = nil
			end
		end

		self.partial = partial
	end

	pending:skip(header_size + payload_size)
	return true
end

function ogg_stream:NextPacket()
	while self.packet_head > #self.packets do
		if self.packet_head > 1 then
			self.packets = {}
			self.packet_head = 1
		end

		if not self:ParsePage() then return end
	end

	local packet = self.packets[self.packet_head]
	self.packets[self.packet_head] = false
	self.packet_head = self.packet_head + 1
	return packet
end

function ogg_stream:ProcessPacket(packet)
	local count = self.header_count

	if count == 0 then
		local info = assert(vorbis.DecodeIdentification(packet))

		if self.info then
			assert(
				info.channels == self.info.channels and info.sample_rate == self.info.sample_rate,
				"the stream changed its format"
			)
		else
			self.capacity = math.ceil(self.buffer_seconds * info.sample_rate)
			self.ring = Floats(self.capacity * info.channels)
		end

		self.info = info
		self.header_count = 1
	elseif count == 1 then
		self.comments = assert(vorbis.DecodeComment(packet))
		self.header_count = 2
	elseif count == 2 then
		self.setup = assert(vorbis.DecodeSetup(packet, self.info))
		self.header_count = 3
	else
		local pcm, frames = assert(vorbis.DecodePacket(packet, self.info, self.setup, self.state))

		if frames > 0 then self:Write(pcm, frames) end
	end
end

-- decodes until target_frames are queued, the bytes run out or max_packets were decoded; returns whether it stopped
-- because the input ran out
function ogg_stream:Decode(target_frames, max_packets)
	for _ = 1, max_packets do
		if self.info and self.write_at - self.read_at >= target_frames then
			return false
		end

		local packet = self:NextPacket()

		if not packet then return true end

		self:ProcessPacket(packet)
	end

	return false
end

return ogg_stream
