local T = import("test/environment.lua")
local ffi = require("ffi")
local audio = import("goluwa/audio.lua")
local mix = import("goluwa/audio/mix.lua")
local spatial = import("goluwa/audio/spatial.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local FS = 44100
local SURFACE = 0

local function db(x)
	return 20 * math.log10(x)
end

-- water below y = SURFACE everywhere, rendered offline with nothing traced
local function with_water(cb)
	local saved = {
		audio.state,
		audio.active_sounds,
		audio.clock,
		audio.listener_motion,
		audio.acoustics,
		audio.listener_position,
		audio.listener_forward,
		audio.listener_up,
		audio.GetWaterDepth,
		audio.turbulence,
		audio.temperature_gradient,
		spatial.TURBULENCE_WIND,
		spatial.WIND_GRADIENT,
	}
	audio.turbulence, audio.temperature_gradient, spatial.TURBULENCE_WIND, spatial.WIND_GRADIENT = 0, 0, 0, 0
	local ctx = {time = 0}
	audio.state = audio.CreateMixerState()
	audio.state.ear_threshold = 100
	audio.state.output_mode = 1
	audio.active_sounds = {}
	audio.listener_motion = {}
	audio.acoustics = nil
	audio.clock = function()
		return ctx.time
	end
	audio.GetWaterDepth = function(position)
		return SURFACE - position.y
	end
	ctx.mixer = mix.CreateMixer(audio.state, FS, 512)
	ctx.mixer.clock = audio.clock
	audio.SetListenerOrientation(Vec3(0, 0, -1), Vec3(0, 1, 0))

	-- rms per channel over the last half of seconds
	function ctx.Render(seconds)
		local total = math.floor(seconds * FS)
		local out = ffi.new("float[?]", total * 2)
		local done = 0
		local next_update = 0

		while done < total do
			local frames = math.min(512, total - done)
			local now = ctx.mixer.frames_done / FS

			while now >= next_update do
				ctx.time = next_update
				audio.Update()
				next_update = next_update + 1 / 60
			end

			ctx.time = now
			mix.MixOutputBuffer(ctx.mixer, out + done * 2, frames * 2)
			done = done + frames
		end

		local left, right = 0, 0

		for i = math.floor(total / 2), total - 1 do
			left = left + out[i * 2] ^ 2
			right = right + out[i * 2 + 1] ^ 2
		end

		local n = total - math.floor(total / 2)
		return math.sqrt(left / n), math.sqrt(right / n)
	end

	local ok, err = pcall(cb, ctx)

	for _, sound in pairs(audio.active_sounds) do
		sound:Stop()
	end

	audio.state, audio.active_sounds, audio.clock, audio.listener_motion, audio.acoustics, audio.listener_position, audio.listener_forward, audio.listener_up, audio.GetWaterDepth, audio.turbulence, audio.temperature_gradient, spatial.TURBULENCE_WIND, spatial.WIND_GRADIENT = unpack(saved)

	if not ok then error(err, 0) end
end

local function sine(frequency, channels, side)
	local count = FS
	local data = ffi.new("float[?]", count * channels)

	for i = 0, count - 1 do
		local v = 0.1 * math.sin(2 * math.pi * frequency * i / FS)

		if channels == 2 then
			data[i * 2] = v
			data[i * 2 + 1] = side and -v or v
		else
			data[i] = v
		end
	end

	local sound = audio.CreateSource{data = data, samples = count, channels = channels, sample_rate = FS}
	sound:SetLooping(true)
	return sound
end

-- level of a sound with the listener at height y, against the same sound in air
local function level_change(make, y)
	local levels = {}

	for i, height in ipairs({1, y}) do
		with_water(function(ctx)
			audio.SetListenerPosition(Vec3(0, height, 0))
			local sound = make(height)
			sound:Play()
			local left, right = ctx.Render(0.5)
			levels[i] = {left, right}
		end)
	end

	return db(levels[2][1] / levels[1][1]), db(levels[2][2] / levels[1][2])
end

T.Test("audio the water surface passes sound inside the Snell window and only an evanescent bass outside it", function()
	local c = audio.speed_of_sound
	local critical = c / spatial.WATER_SPEED_OF_SOUND
	T(spatial.SurfaceTransmission(8000, 0, 2, c))["=="](2)
	T(spatial.SurfaceTransmission(8000, critical * 0.99, 2, c))["=="](2)
	-- 30 degrees off vertical, a meter down: k = 2 pi f sqrt(0.25 / c^2 - 1 / c_w^2)
	local k = 2 * math.pi * 250 * math.sqrt(0.25 / (c * c) - 1 / spatial.WATER_SPEED_OF_SOUND ^ 2)
	T(math.abs(spatial.SurfaceTransmission(250, 0.5, 1, c) - 2 * math.exp(-k)))["<"](1e-9)
	T(db(spatial.SurfaceTransmission(250, 0.5, 1, c) / 2))["<"](-15)
	T(db(spatial.SurfaceTransmission(1500, 0.5, 1, c) / 2))["<"](-90)
	T(spatial.SurfaceTransmission(250, 0.5, 0.1, c))[">"](spatial.SurfaceTransmission(250, 0.5, 1, c))
end)

T.Test("audio a submerged ear hears world sounds muffled and nearly mono, and leaves UI sounds alone", function()
	local hearing = spatial.UNDERWATER_HEARING

	local function expected(frequency)
		return hearing.gain_db - 10 * math.log10(1 + (frequency / hearing.cutoff) ^ 2)
	end

	local function world(frequency, side)
		return function()
			local sound = sine(frequency, 2, side)
			sound:SetSpatial(false)
			sound:SetWorldSound(true)
			return sound
		end
	end

	local low = level_change(world(125), -1)
	local high = level_change(world(1000), -1)
	print(
		(
			"world sound 125 Hz %.1f dB (expected %.1f), 1 kHz %.1f dB (expected %.1f)"
		):format(low, expected(125), high, expected(1000))
	)
	T(math.abs(low - expected(125)))["<"](1)
	T(math.abs(high - expected(1000)))["<"](1)
	local side = level_change(world(125, true), -1)
	print(("a difference between the ears at 125 Hz %.1f dB"):format(side))
	T(math.abs(side - (expected(125) + db(hearing.crossfeed))))["<"](1)
	local ui = level_change(
		function()
			local sound = sine(1000, 2)
			sound:SetSpatial(false)
			return sound
		end,
		-1
	)
	T(math.abs(ui))["<"](0.1)
end)

T.Test("audio a sound in the air reaches a submerged listener from overhead and barely from the side", function()
	local function overhead_source(height)
		local sound = sine(250, 1)
		sound:SetPosition(Vec3(0, height + 5, 0))
		return sound
	end

	-- a 5 m path in each case: listener a meter down (a meter up in the reference)
	local overhead = level_change(overhead_source, -1)
	local side_level
	local levels = {}

	for i, height in ipairs({1, -1}) do
		with_water(function(ctx)
			audio.SetListenerPosition(Vec3(0, height, 0))
			local sound = sine(250, 1)
			sound:SetPosition(Vec3(5, 1.5, 0))
			sound:Play()
			levels[i] = ctx.Render(0.5)
		end)
	end

	side_level = db(levels[2] / levels[1])
	print(
		(
			"250 Hz from overhead %.1f dB, from the side %.1f dB"
		):format(overhead, side_level)
	)
	-- overhead: doubled at the surface, then the ear's loss at 250 Hz
	local hearing = spatial.UNDERWATER_HEARING
	local ear = hearing.gain_db - 10 * math.log10(1 + (250 / hearing.cutoff) ^ 2)
	T(math.abs(overhead - (6.02 + ear)))["<"](2)
	T(side_level)["<"](overhead - 30)
end)

T.Test("audio a sound under water is heard from the air muffled, more so the deeper it is", function()
	local function level(frequency, source_y, surface, x)
		local result

		with_water(function(ctx)
			SURFACE = surface
			audio.SetListenerPosition(Vec3(0, 1, 0))
			local sound = sine(frequency, 1)
			sound:SetPosition(Vec3(x or 0, source_y, 0))
			sound:Play()
			result = ctx.Render(0.5)
		end)

		SURFACE = 0
		return result
	end

	local function change(frequency, source_y, x)
		return db(level(frequency, source_y, 0, x) / level(frequency, source_y, -100, x))
	end

	local low, high = change(250, -1), change(4000, -1)
	local deep_low = change(250, -4)
	local side = change(250, -1, 6)
	local shallow = change(250, -0.02)
	print(
		(
			"a meter down: 250 Hz %.1f dB, 4 kHz %.1f dB; four meters down 250 Hz %.1f dB; a meter down to the side 250 Hz %.1f dB; 2 cm down %.1f dB"
		):format(low, high, deep_low, side, shallow)
	)
	-- heard, not silenced
	T(low)[">"](-25)
	T(high)["<"](low - 10)
	T(deep_low)["<"](low)
	-- the same from any direction
	T(math.abs(side - low))["<"](1)
	T(shallow)[">"](-3)
end)
