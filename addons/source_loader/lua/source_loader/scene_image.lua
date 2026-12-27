-- the choreographed scenes (.vcd) of a Source 1 game, which it ships compiled in scenes/scenes.image: what actors say,
-- the gestures and sequences they play over time, where they look and go and the curves of their faces.
-- What a time in a scene means is worked out as in the Source SDK (choreoevent.cpp, c_baseflex.cpp)
local ffi = require("ffi")
local bit = require("bit")
local vfs = import("goluwa/filesystem/vfs.lua")
local crypto = import("goluwa/crypto.lua")
local lzma = import("goluwa/codecs/lzma.lua")
local scene_image = {}
local U8 = ffi.typeof("const uint8_t*")
local I16 = ffi.typeof("const int16_t*")
local U16 = ffi.typeof("const uint16_t*")
local I32 = ffi.typeof("const int32_t*")
local U32 = ffi.typeof("const uint32_t*")
local F32 = ffi.typeof("const float*")
local PATH = "scenes/scenes.image"
local IMAGE_VERSION = 2
local SCENE_VERSION = 4
local TRACK_ACTIVE = 1
local TRACK_COMBO = 2
local EVENT_TYPES = {
	[0] = "unspecified",
	"section",
	"expression",
	"look",
	"move",
	"speak",
	"gesture",
	"sequence",
	"face",
	"trigger",
	"flex",
	"subscene",
	"loop",
	"interrupt",
	"stop",
	"permit_responses",
	"generic",
}

do
	local Reader = {}
	Reader.__index = Reader

	local function take(self, size)
		local position = self.position
		self.position = position + size

		if self.position > self.size then error("the scene ends too early", 3) end

		return self.data + position
	end

	function Reader:Byte()
		return take(self, 1)[0]
	end

	function Reader:Short()
		return ffi.cast(U16, take(self, 2))[0]
	end

	function Reader:Float()
		return ffi.cast(F32, take(self, 4))[0]
	end

	function Reader:Skip(size)
		take(self, size)
	end

	function Reader:String()
		return self.image:GetString(ffi.cast(I16, take(self, 2))[0])
	end

	-- {time, value from 0 to 1}, in seconds from the start of the event
	local function read_samples(reader, count, has_curve)
		local out = {}

		for i = 1, count do
			local time = reader:Float()
			out[i] = {time, reader:Byte() / 255}

			-- which curve goes through it. All of Valve's have the default one
			if has_curve then reader:Skip(2) end
		end

		return out
	end

	local function read_tags(reader, scale)
		local out = {}

		for i = 1, reader:Byte() do
			reader:Skip(2)
			out[i] = (scale == 255 and reader:Byte() or reader:Short()) / scale
		end

		return out
	end

	local function read_event(reader)
		local kind = reader:Byte()
		local event = {
			Type = EVENT_TYPES[kind] or error("unknown scene event " .. kind),
			Name = reader:String(),
			Start = reader:Float(),
			End = reader:Float(),
			Parameter = reader:String(),
			Parameter2 = reader:String(),
			Parameter3 = reader:String(),
			Ramp = read_samples(reader, reader:Byte()),
			Tracks = {},
		}
		-- flags and the distance to the target
		reader:Skip(5)
		read_tags(reader, 255)
		read_tags(reader, 255)
		-- where the parts of a gesture are in the scene, and where they are in its sequence
		event.PlaybackTags = read_tags(reader, 4096)
		event.OriginalTags = read_tags(reader, 4096)

		if event.Type == "gesture" then reader:Skip(4) end

		if reader:Byte() ~= 0 then reader:Skip(4) end

		for i = 1, reader:Byte() do
			local track = {Name = reader:String()}
			local flags = reader:Byte()
			track.Active = bit.band(flags, TRACK_ACTIVE) ~= 0
			track.Min = reader:Float()
			track.Max = reader:Float()
			track.Samples = read_samples(reader, reader:Short(), true)

			-- of a pair of controllers, one on each side of the face
			if bit.band(flags, TRACK_COMBO) ~= 0 then
				track.Balance = read_samples(reader, reader:Short(), true)
			end

			event.Tracks[i] = track
		end

		if event.Type == "loop" then
			reader:Skip(1)
		elseif event.Type == "speak" then
			reader:Skip(4)
		end

		-- an event without an end is a moment
		if event.End < event.Start then event.End = event.Start end

		return event
	end

	local function read_events(reader, out)
		for _ = 1, reader:Byte() do
			out[#out + 1] = read_event(reader)
		end

		return out
	end

	local function read_scene(image, data, size)
		if ffi.string(data, 4) ~= "bvcd" or data[4] ~= SCENE_VERSION then
			error("not a compiled scene of version " .. SCENE_VERSION)
		end

		local reader = setmetatable({image = image, data = data, size = size, position = 9}, Reader)
		local scene = {Events = read_events(reader, {}), Actors = {}, Duration = 0}

		for i = 1, reader:Byte() do
			local actor = {Name = reader:String():lower(), Events = {}}

			for _ = 1, reader:Byte() do
				reader:Skip(2)
				local events = read_events(reader, {})

				-- a channel can be turned off
				if reader:Byte() ~= 0 then table.add(actor.Events, events) end
			end

			reader:Skip(1)
			scene.Actors[i] = actor

			for _, event in ipairs(actor.Events) do
				scene.Duration = math.max(scene.Duration, event.End)
			end
		end

		return scene
	end

	local Image = {}
	Image.__index = Image

	function Image:GetString(index)
		if index < 0 or index >= self.string_count then
			error("the scene has a string that is not there")
		end

		return ffi.string(self.data + self.string_offsets[index])
	end

	-- the scene of a path such as scenes/citadel/br_mock01.vcd, nil when the game does not have it
	function Image:GetScene(path)
		path = path:lower():gsub("/", "\\")
		local scene = self.scenes[path]

		if scene then return scene end

		local entry = self.entries[tonumber(crypto.CRC32(path)) % 2 ^ 32]

		if not entry then return end

		local data, size = self.data + entry[1], entry[2]
		local keep

		if ffi.string(data, 4) == "LZMA" then
			keep, size = lzma.DecodeToArray(ffi.string(data, size))
			data = ffi.cast(U8, keep)
		end

		scene = read_scene(self, data, size)
		self.scenes[path] = scene
		return scene
	end

	function scene_image.Decode(str)
		local data = ffi.cast(U8, str)
		local header = ffi.cast(I32, data)

		if str:sub(1, 4) ~= "VSIF" or header[1] ~= IMAGE_VERSION then
			error("not a scene image of version " .. IMAGE_VERSION)
		end

		local image = setmetatable(
			{
				str = str,
				data = data,
				string_count = header[3],
				string_offsets = header + 5,
				entries = {},
				scenes = {},
			},
			Image
		)

		for i = 0, header[2] - 1 do
			local entry = ffi.cast(I32, data + header[4] + i * 16)
			image.entries[ffi.cast(U32, entry)[0]] = {entry[1], entry[2]}
		end

		return image
	end
end

do
	local image, generation

	-- a scene of the games that are mounted
	function scene_image.Load(path)
		if generation ~= vfs.mount_generation then
			generation = vfs.mount_generation
			image = vfs.IsFile(PATH) and scene_image.Decode(vfs.Read(PATH)) or nil
		end

		return image and image:GetScene(path)
	end
end

do
	local function catmull_rom(a, b, c, d, t)
		return b + 0.5 * t * (
				c - a + t * (
					2 * a - 5 * b + 4 * c - d + t * (
						3 * (
							b - c
						) + d - a
					)
				)
			)
	end

	-- the curve through samples at a time. It comes from zero at 0 and goes back there at the duration
	local function sample_curve(samples, time, duration, zero)
		local count = #samples

		if count == 0 then return zero end

		local next_index = count + 1

		for i = 1, count do
			if time < samples[i][1] then
				next_index = i

				break
			end
		end

		local function get(i)
			if i < 1 then return 0, zero end

			if i > count then return math.max(duration, samples[count][1]), zero end

			return samples[i][1], samples[i][2]
		end

		local x0, y0 = get(next_index - 2)
		local x1, y1 = get(next_index - 1)
		local x2, y2 = get(next_index)
		local x3, y3 = get(next_index + 1)
		local length = x2 - x1

		if length <= 0 then return y2 end

		-- the ones further out are moved as if all were as far apart as the two it is between
		if x1 > x0 then y0 = y1 + (y0 - y1) * length / (x1 - x0) end

		if x3 > x2 then y3 = y2 + (y3 - y2) * length / (x3 - x2) end

		return math.clamp(catmull_rom(y0, y1, y2, y3, math.clamp((time - x1) / length, 0, 1)), 0, 1)
	end

	-- how strong an event is at a time of its scene
	function scene_image.GetIntensity(event, time)
		if not event.Ramp[1] then return 1 end

		return sample_curve(event.Ramp, time - event.Start, event.End - event.Start, 0)
	end

	-- what a track of a flex event sets its controller to: one value, or of a pair the right and the left one
	function scene_image.GetTrackValue(event, track, time)
		local min, max = track.Min, track.Max
		local zero = min ~= max and math.clamp(-min / (max - min), 0, 1) or 0
		time = time - event.Start
		local duration = event.End - event.Start
		local value = min + (max - min) * sample_curve(track.Samples, time, duration, zero)

		if not track.Balance then return value end

		local balance = sample_curve(track.Balance, time, duration, 0.5)
		return value * math.min((1 - balance) / 0.5, 1),
		value * math.min(balance / 0.5, 1)
	end
end

-- where in its sequence a gesture is, 0 to 1. Its parts are stretched to where the scene has them
function scene_image.GetGestureCycle(event, time)
	local length = event.End - event.Start
	local fraction = length > 0 and math.clamp((time - event.Start) / length, 0, 1) or 0
	local playback, original = event.PlaybackTags, event.OriginalTags

	if #playback ~= #original then return fraction end

	local from, from_original = 0, 0

	for i = 1, #playback + 1 do
		local to, to_original = playback[i] or 1, original[i] or 1

		if fraction <= to then
			if to <= from then return to_original end

			return from_original + (to_original - from_original) * (fraction - from) / (to - from)
		end

		from, from_original = to, to_original
	end

	return 1
end

return scene_image
