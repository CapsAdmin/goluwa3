local T = import("test/environment.lua")
local ffi = require("ffi")
local audio = import("goluwa/audio.lua")
local radio = import("goluwa/audio/radio.lua")
local fs = import("goluwa/filesystem/fs.lua")
local http = import("goluwa/sockets/http.lua")
local resource = import("goluwa/resource.lua")
local HTTPServer = import("goluwa/sockets/http/http11_server.lua")
local PORT = 5950

local function serve(content_type, body)
	local server = HTTPServer.New()
	assert(server:Host("0.0.0.0", PORT))
	PORT = PORT + 1

	function server:OnReceiveHeader(client)
		client:Send(http.HTTPResponse(200, "OK", {["Content-Type"] = content_type}, body))
	end

	return server, "http://localhost:" .. (PORT - 1) .. "/stream.ogg"
end

local function read_sweep()
	return fs.read_file(
		resource.Download(
			"https://github.com/CapsAdmin/goluwa-assets/raw/refs/heads/master/test/ogg/test_sweep.ogg"
		):Get()
	)
end

T.Test("radio plays an ogg stream from an http server", function()
	local sweep = read_sweep()
	local server, url = serve("application/ogg", sweep .. sweep .. sweep)
	local configured
	local station = radio.New(url, function(sound)
		configured = sound
	end)

	T.WaitUntilReal(function()
		return station:GetSound() ~= nil
	end)

	local sound = station:GetSound()
	T(sound)["=="](configured)
	T(sound:GetSampleRate())["=="](44100)
	T(sound:GetChannels())["=="](2)
	T(station:GetStatus())["=="]("playing")
	local buffer = sound:GetBuffer()
	local peak = 0

	for i = 0, sound:GetBufferLength() * 2 - 1 do
		peak = math.max(peak, math.abs(buffer[i]))
	end

	T(peak)[">"](0.1)
	station:Remove()
	server:Close()
end)

T.Test("radio refuses a stream that is not ogg", function()
	local server, url = serve("audio/mpeg", "ID3")
	local station = radio.New(url, function() end)

	T.WaitUntilReal(function()
		return station.error ~= nil
	end)

	T(station.error:find("unsupported content type", 1, true))["~="](nil)
	T(station:GetSound())["=="](nil)
	station:Remove()
	server:Close()
end)
