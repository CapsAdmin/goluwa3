local ffi = require("ffi")
local audio = import("goluwa/audio.lua")
local event = import("goluwa/event.lua")
local http = import("goluwa/sockets/http.lua")
local ogg_stream = import("goluwa/codecs/ogg_stream.lua")
local radio = {}
radio.__index = radio
local DECODE_SECONDS = 3
local START_SECONDS = 1.5
local RING_SECONDS = 8
local SOUND_SECONDS = 1
local PACKETS_PER_UPDATE = 16
local STALL_SECONDS = 10
local FIRST_RETRY_SECONDS = 1
local LAST_RETRY_SECONDS = 30
local FLOAT_SIZE = ffi.sizeof("float")
local stations = {}

local function accepts(content_type)
	return content_type and
		(
			content_type:find("audio/ogg", 1, true) or
			content_type:find("application/ogg", 1, true)
		)
end

-- Streams an icecast ogg vorbis url as a spatial sound. configure(sound) runs once the first audio is buffered, before
-- the sound plays (position, level, reference distance); the stream reconnects by itself until Remove
function radio.New(url, configure)
	local self = setmetatable(
		{
			url = url,
			configure = configure,
			retry = FIRST_RETRY_SECONDS,
			retry_left = 0,
			silence = 0,
		},
		radio
	)
	stations[self] = true
	return self
end

function radio:Remove()
	stations[self] = nil
	self:Disconnect()

	if self.sound then
		self.sound:Cut()
		self.sound = nil
	end
end

function radio:GetSound()
	return self.sound
end

function radio:GetStatus()
	if self.error then return "error: " .. self.error end

	if self.sound then return "playing" end

	if self.client then return "buffering" end

	return "connecting"
end

function radio:GetTitle()
	local stream = self.stream

	if not stream then return end

	local title = stream:GetComment("title")
	local artist = stream:GetComment("artist")

	if title and artist then return artist .. " - " .. title end

	return title
end

function radio:Disconnect()
	local client = self.client
	self.client = nil

	if client and client:IsValid() then client:Remove() end
end

function radio:Fail(reason)
	if self.error ~= reason then llog("radio ", self.url, ": ", reason) end

	self.error = reason
	self.stream = nil
	self:Disconnect()
end

function radio:Connect()
	self.stream = ogg_stream.New(RING_SECONDS)
	self.silence = 0
	self.error = nil
	self.client = http.Request(
		{
			url = self.url,
			stream = true,
			header = {["Icy-MetaData"] = "0"},
			code_callback = function(code, status)
				self.code = code

				if code ~= 200 and code < 300 or code >= 400 then
					self:Fail("http " .. code .. " " .. status)
					return false
				end
			end,
			header_callback = function(header)
				if self.code == 200 and not accepts(header["content-type"]) then
					self:Fail("unsupported content type " .. tostring(header["content-type"]))
					return false
				end
			end,
			on_chunks = function(chunk)
				self.silence = 0
				self.stream:Push(chunk)
			end,
			error_callback = function(err)
				self:Fail(err)
			end,
		},
		true
	)
end

function radio:CreateSound()
	local stream = self.stream
	local channels = stream:GetChannels()
	local sound = audio.CreateStream(
		function(data, from, count)
			local got = 0
			local current = self.stream

			if current and current.info and current.info.channels == channels then
				got = current:Read(data + from * channels, count)
			end

			if got < count then
				ffi.fill(data + (from + got) * channels, (count - got) * channels * FLOAT_SIZE)
			end
		end,
		SOUND_SECONDS,
		stream:GetSampleRate(),
		channels
	)
	self.configure(sound)
	sound:Play()
	self.sound = sound
end

function radio:Update(dt)
	if self.client then
		if not self.client:IsValid() then
			self.client = nil
		else
			self.silence = self.silence + dt

			if self.silence > STALL_SECONDS then
				self:Fail("no data for " .. STALL_SECONDS .. "s")
			end
		end
	end

	local stream = self.stream
	local starved = true

	if stream then
		local rate = stream:GetSampleRate() or 44100
		local ok, result = pcall(stream.Decode, stream, DECODE_SECONDS * rate, PACKETS_PER_UPDATE)

		if not ok then return self:Fail(tostring(result)) end

		starved = result

		if stream.info then
			if self.sound then
				if
					self.sound:GetSampleRate() ~= stream:GetSampleRate() or
					self.sound:GetChannels() ~= stream:GetChannels()
				then
					self.sound:Cut()
					self.sound = nil
				end
			elseif stream:GetQueuedFrames() >= START_SECONDS * rate then
				self.retry = FIRST_RETRY_SECONDS
				self:CreateSound()
			end
		end
	end

	if not self.client and starved then
		self.retry_left = self.retry_left - dt

		if self.retry_left <= 0 then
			self.retry = math.min(self.retry * 2, LAST_RETRY_SECONDS)
			self.retry_left = self.retry
			self:Connect()
		end
	end
end

event.AddListener("Update", "radio_streams", function(dt)
	for station in pairs(stations) do
		station:Update(dt)
	end
end)

return radio
