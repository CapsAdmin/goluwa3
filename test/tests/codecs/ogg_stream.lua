local T = import("test/environment.lua")
local ffi = require("ffi")
local ogg = import("goluwa/codecs/ogg.lua")
local ogg_stream = import("goluwa/codecs/ogg_stream.lua")
local fs = import("goluwa/filesystem/fs.lua")
local resource = import("goluwa/resource.lua")

local function read_sweep()
	return fs.read_file(
		resource.Download(
			"https://github.com/CapsAdmin/goluwa-assets/raw/refs/heads/master/test/ogg/test_sweep.ogg"
		):Get()
	)
end

local function decode_in_chunks(data, chunk_size)
	local stream = ogg_stream.New(4)
	local dst = ffi.new("float[?]", 2048 * 2)
	local frames = {}
	local total = 0
	local pos = 1

	local function drain()
		while true do
			local starved = stream:Decode(2048, 64)
			local n = stream.info and stream:Read(dst, 2048) or 0

			if n > 0 then
				for i = 0, n * stream.info.channels - 1 do
					frames[total * stream.info.channels + i] = dst[i]
				end

				total = total + n
			end

			if starved and n == 0 then return end
		end
	end

	while pos <= #data do
		stream:Push(data:sub(pos, pos + chunk_size - 1))
		pos = pos + chunk_size
		drain()
	end

	return stream, frames, total
end

T.Test("ogg stream decodes the same samples as the whole file", function()
	local data = read_sweep()
	local res, pcm = assert(ogg.Decode(data))
	local reference = ffi.cast("float*", pcm)

	for _, chunk_size in ipairs({1, 777, 100000}) do
		local stream, frames, total = decode_in_chunks(data, chunk_size)
		T(stream:GetChannels())["=="](res.channels)
		T(stream:GetSampleRate())["=="](res.sample_rate)
		T(total)[">"](res.sample_rate * 0.5)
		local worst = 0

		for i = 0, math.min(total, tonumber(res.samples)) * res.channels - 1 do
			worst = math.max(worst, math.abs(frames[i] - reference[i]))
		end

		T(worst)["=="](0)
	end
end)

T.Test("ogg stream restarts on a chained stream", function()
	local data = read_sweep()
	local _, _, single = decode_in_chunks(data, 4096)
	local _, _, chained = decode_in_chunks(data .. data, 4096)
	T(chained)[">="](single * 2 - 4096)
end)

T.Test("ogg stream rejects data that is not ogg", function()
	local stream = ogg_stream.New(1)
	stream:Push(string.rep("not an ogg page", 4))
	local ok, err = pcall(stream.Decode, stream, 1024, 8)
	T(ok)["=="](false)
	T(tostring(err):find("not an ogg page", 1, true))["~="](nil)
end)
