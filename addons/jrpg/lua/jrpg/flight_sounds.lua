local ffi = require("ffi")
local synth = import("goluwa/audio/synth.lua")
local generated = import("goluwa/audio/generated.lua")
local sounds = import("lua/sounds.lua")
-- what a spell sounds like while it flies: one hum that all of them share, and over it what its element adds, which is
-- either a loop or short sounds it lets go of on its way
local flight_sounds = {}
flight_sounds.Elements = {}
local float_array = ffi.typeof("float[?]")
local RATE = synth.SAMPLE_RATE
local HUM = "sounds/jrpg/magic/magic_loop.wav"
-- dB SPL at 1 m
local HUM_LEVEL = 88
local LEVEL = 94
-- the hum swells for most of a second, longer than most orbs fly, so it begins somewhere in this part of it
local HUM_FROM, HUM_TO = 0.36, 0.55
local FADE = 0.05
-- the seconds of a loop, how long its end lies over its start, what is thrown away before it (voices and rooms that are still
-- swelling up) and after it (where they let go)
local LOOP, OVERLAP, SKIP, MARGIN = 3, 0.7, 1.2, 0.25
local TOTAL = SKIP + LOOP + OVERLAP + MARGIN

-- the end runs on into the start, both as loud together as either is alone
local function close_loop(data)
	local skip, frames, overlap = math.floor(SKIP * RATE), math.floor(LOOP * RATE), math.floor(OVERLAP * RATE)
	local out = float_array(frames * 2)

	for i = 0, frames - 1 do
		generated.Tick()
		local fade = math.min(i / overlap, 1) * math.pi / 2
		local new, old = math.sin(fade), i < overlap and math.cos(fade) or 0

		for channel = 0, 1 do
			local at = (skip + i) * 2 + channel
			out[i * 2 + channel] = data[at] * new + (old > 0 and data[at + frames * 2] * old or 0)
		end
	end

	return out, frames
end

local function register(element, variants, seconds, make)
	local info = {Paths = {}, Ready = {}, Level = LEVEL}

	for variant = 1, variants do
		info.Paths[variant] = generated.Register(
			("generated/flight/%s_%d.lua"):format(element, variant),
			{
				seed = #element * 131 + element:byte(1) * 17 + variant * 977,
				channels = 2,
				sample_rate = RATE,
				sources = {generated.SourceOf(close_loop), generated.SourceOf(synth.New)},
				make = function(seed)
					return make(synth.New(seconds, seed))
				end,
			}
		)
	end

	flight_sounds.Elements[element] = info
	return info
end

local function loop(element, make)
	register(
		element,
		1,
		TOTAL,
		function(s)
			make(s)
			return close_loop((s:Finish{Drive = 1.1, Fade = 0.01}))
		end
	)
end

-- Every = {shortest, longest} seconds between two
local function emit(element, variants, seconds, every, make)
	register(element, variants, seconds, make).Every = every
end

-- air that neither comes nor goes
local function steady(s, options)
	options.Time = TOTAL
	options.From, options.To = options.Through, options.Through
	options.Sharpness = 0
	s:Whoosh(options)
end

-- grains all the way through. A layer of them thins out towards its end, so the next begins halfway through it
local function keep_on(s, layer, options)
	local time = 0.5

	for i = 0, math.ceil(TOTAL / time * 2) - 2 do
		local part = table.copy(options)
		part.At = i * time / 2
		part.Time = time
		part.Early = 1
		s[layer](s, part)
	end
end

loop("fire", function(s)
	steady(s, {Through = 240, Q = 0.6, Flutter = 0.9})
	steady(s, {Through = 1100, Q = 0.6, Flutter = 1, Gain = -8})
	keep_on(s, "Crackle", {Count = 9, Low = 900, High = 5000, Length = {0.4, 4}, Gain = -13})
end)

loop("ice", function(s)
	steady(s, {Through = 5200, Q = 0.7, Flutter = 0.4, Gain = -4})
	keep_on(
		s,
		"Crackle",
		{Count = 22, Low = 3500, High = 12000, Length = {0.15, 1.2}, Gain = -6}
	)
end)

loop("poison", function(s)
	steady(s, {Through = 6200, Q = 0.7, Flutter = 0.7, Gain = -13})
	keep_on(s, "Bubbles", {Count = 14, Low = 240, High = 1500, Gain = -3})
end)

loop("wind", function(s)
	steady(s, {Through = 900, Q = 0.8, Flutter = 1})
	steady(s, {Through = 3600, Q = 0.6, Flutter = 1, Gain = -9})
end)

loop("water", function(s)
	steady(s, {Through = 520, Q = 0.6, Flutter = 0.8})
	keep_on(
		s,
		"Crackle",
		{
			Count = 300,
			Low = 450,
			High = 2600,
			Length = {6, 26},
			Attack = 5,
			Q = 0.7,
			Gain = -6,
		}
	)
	keep_on(s, "Bubbles", {Count = 8, Low = 350, High = 1500, Gain = -11})
	s:Equalize{{4000, -9}}
end)

-- the notes of holy_chord and dark_chord (blade_sounds.lua), which is what they end in when they hit
loop("holy", function(s)
	s:Choir{
		Notes = {261.63, 392},
		Time = TOTAL,
		Attack = 0.3,
		Release = 0.1,
		Breath = 0.9,
		Gain = -4,
	}
	s:Choir{
		Notes = {523.25, 587.33, 659.26, 783.99, 987.77, 1318.51},
		Time = TOTAL,
		Attack = 0.3,
		Release = 0.1,
		Breath = 0.9,
		Singers = 4,
		Gain = -1,
	}
	s:Reverb{T60 = {1.7, 1.5, 0.8}, Predelay = 0.03, Scale = 2.5, Gain = -4}
	s:Equalize{{900, -6, 0.6}, {2500, 5}}
end)

loop("dark", function(s)
	s:Choir{
		Notes = {65.41, 92.5, 130.81, 138.59, 196, 246.94, 261.63, 369.99},
		Time = TOTAL,
		Attack = 0.3,
		Release = 0.1,
		Breath = 0.7,
		Singers = 3,
		Gain = -2,
	}
	s:Air{
		Time = TOTAL,
		Notes = {350, 372, 514.5},
		Overtones = 2,
		Bandwidth = 5,
		Sharpness = 0,
		Gain = -12,
	}
	s:Equalize{{300, -2, 0.7}, {3800, -7}}
	s:Reverb{T60 = {0.8, 1.1, 0.6}, Gain = -12}
end)

-- arcs that jump off it
emit(
	"lightning",
	8,
	0.16,
	{0.03, 0.12},
	function(s)
		local time = s:Random(0.025, 0.09)
		s:Crackle{
			Time = time,
			Count = math.floor(1500 * time),
			Early = 1.3,
			Low = 4000,
			High = 11000,
			Length = {0.4, 3},
			Q = 0.7,
		}
		return s:Finish{Drive = 1.5, Fade = 0.3}
	end
)

-- a few packets at a time
emit(
	"tech",
	8,
	0.12,
	{0.05, 0.14},
	function(s)
		s:Data{
			Time = s:Random(0.03, 0.09),
			Section = {0.002, 0.02},
			Gaps = 0.25,
			Sharpness = 0,
		}
		s:Equalize{{350, -4, 0.7}, {12000, -4}}
		return s:Finish{Drive = 1.1, Fade = 0.2}
	end
)

-- the loudness measure takes hiss for louder than it is
flight_sounds.Elements.tech.Level = LEVEL + 4.5

if AUDIO and CLIENT then
	sounds.Preload(HUM)

	for _, info in pairs(flight_sounds.Elements) do
		for _, path in ipairs(info.Paths) do
			generated.Queue(path, function()
				local key = path:sub(#"sound/" + 1)
				sounds.Preload(key)
				info.Ready[#info.Ready + 1] = key
			end)
		end
	end
end

local META = {}
META.__index = META

local function start_loop(path, level, pitch, from, position)
	local source = sounds.CreateSource(path)

	if not source then return end

	source:SetLooping(true)
	source:SetGain(sounds.SPLToVolume(level))
	source:SetPitch(pitch)
	source:SetFadeIn(FADE)
	source:SetPosition(position:Copy())
	source:Play(from, "fraction")
	return source
end

-- types are the damage types it carries. Update it as it flies and Stop it where it ends
function flight_sounds.New(types, position)
	local self = setmetatable({loops = {}, emitting = {}}, META)

	if not (AUDIO and CLIENT) then return self end

	self.loops[1] = start_loop(
		HUM,
		HUM_LEVEL,
		math.randomf(0.95, 1.05),
		math.randomf(HUM_FROM, HUM_TO),
		position
	)

	for _, type_name in ipairs(types) do
		local info = flight_sounds.Elements[type_name]

		-- what is still being made has nothing ready yet
		if info and info.Ready[1] then
			if info.Every then
				self.emitting[#self.emitting + 1] = {info = info, wait = 0}
			else
				-- at its own pitch, the chords have to fit those of the hits
				self.loops[#self.loops + 1] = start_loop(info.Ready[1], info.Level, 1, math.random(), position)
			end
		end
	end

	return self
end

function META:Update(dt, position)
	for _, source in ipairs(self.loops) do
		source:SetPosition(position:Copy())
	end

	for _, emitting in ipairs(self.emitting) do
		emitting.wait = emitting.wait - dt

		if emitting.wait <= 0 then
			local info = emitting.info
			emitting.wait = math.randomf(info.Every[1], info.Every[2])
			sounds.Play(
				info.Ready[math.random(#info.Ready)],
				position,
				sounds.SPLToVolume(info.Level) * math.randomf(0.6, 1),
				math.randomf(0.85, 1.2)
			)
		end
	end
end

function META:Stop()
	for _, source in ipairs(self.loops) do
		source:Stop()
	end
end

return flight_sounds
