-- building blocks for sounds that are made ahead of time (audio/generated.lua): each adds a layer to a stereo buffer. A
-- layer is rendered on its own and brought to the same loudness (its loudest 20 ms at an RMS of 1), so its Gain in dB is
-- how it sits in the mix whatever it is made of. Nothing here is a bare oscillator: tones are resonators that noise
-- excites or partials that never line up, which is what tells a struck or blown thing from a synthesizer
local ffi = require("ffi")
local bit = require("bit")
local dsp = import("goluwa/audio/dsp.lua")
local fft = import("goluwa/math/fft.lua")
local generated = import("goluwa/audio/generated.lua")
local synth = {}
synth.SAMPLE_RATE = 44100
local RATE = synth.SAMPLE_RATE
local PI = math.pi
local float_array = ffi.typeof("float[?]")
local int_box = ffi.typeof("int32_t[1]")
local bxor, lshift, rshift = bit.bxor, bit.lshift, bit.rshift
local tick = generated.Tick
local CONTROL = 16
local LOUDNESS_WINDOW = math.floor(0.02 * RATE)

-- white noise from -1 to 1
local function noise(state)
	local x = state[0]
	x = bxor(x, lshift(x, 13))
	x = bxor(x, rshift(x, 17))
	x = bxor(x, lshift(x, 5))
	state[0] = x
	return x * 4.6566128e-10
end

local META = {}
META.__index = META

function synth.New(seconds, seed)
	local frames = math.floor(seconds * RATE)
	local random = int_box(seed * 7919 + 12345)

	for _ = 1, 8 do
		noise(random)
	end

	return setmetatable(
		{
			left = float_array(frames),
			right = float_array(frames),
			frames = frames,
			random = random,
		},
		META
	)
end

function META:Random(from, to)
	return from + (to - from) * (noise(self.random) * 0.5 + 0.5)
end

-- a number, or {from, to} to pick from
function META:Pick(value)
	if type(value) == "table" then return self:Random(value[1], value[2]) end

	return value
end

local function db(gain)
	return 10 ^ (gain / 20)
end

local function pan_gains(pan)
	local angle = (pan + 1) * PI / 4
	return math.cos(angle) * 1.4142, math.sin(angle) * 1.4142
end

-- a bell from 0 through 1 at peak back to 0, sharpness above 1 narrows it
local function bell(t, peak, sharpness)
	local x = t < peak and t / peak or (1 - t) / (1 - peak)
	return (x * x * (3 - 2 * x)) ^ sharpness
end

function META:AddLayer(options, seconds, render)
	local start = math.floor((options.At or 0) * RATE)
	local frames = math.min(math.floor(seconds * RATE), self.frames - start)
	local left, right = float_array(frames), float_array(frames)
	render(left, right, frames)
	local loudest, energy = 0, 0

	for i = 0, frames - 1 do
		tick()
		energy = energy + left[i] * left[i] + right[i] * right[i]

		if i >= LOUDNESS_WINDOW then
			local j = i - LOUDNESS_WINDOW
			energy = energy - left[j] * left[j] - right[j] * right[j]
		end

		if energy > loudest then loudest = energy end
	end

	local gain = db(options.Gain or 0) / math.sqrt(loudest / LOUDNESS_WINDOW / 2)
	local out_left, out_right = self.left, self.right

	for i = 0, frames - 1 do
		tick()
		out_left[start + i] = out_left[start + i] + left[i] * gain
		out_right[start + i] = out_right[start + i] + right[i] * gain
	end
end

-- air moved by something that passes: noise through a band whose middle goes From, Through and To (Hz) as it comes closest
-- Q, Peak (when it is closest, 0 to 1), Sharpness of the pass, Flutter (0 to 1) of the turbulence, Pan = {from, to}
function META:Whoosh(options)
	local random = self.random
	local peak, sharpness = options.Peak or 0.45, options.Sharpness or 1.5
	local from, through, to = math.log(options.From), math.log(options.Through), math.log(options.To)
	local k = 1 / (options.Q or 1)
	local flutter = options.Flutter or 0.3
	local pan = options.Pan or {0, 0}
	local width = options.Width or 0.5

	self:AddLayer(options, options.Time, function(left, right, frames)
		local a1, a2, a3 = 0, 0, 0
		local l1, l2, l3, l4, r1, r2, r3, r4 = 0, 0, 0, 0, 0, 0, 0, 0
		local wobble, wobble_slow = 0, 0
		local wobble_k = 1 - math.exp(-2 * PI * 28 / RATE)
		local amplitude, gain_left, gain_right = 0, 1, 1

		for i = 0, frames - 1 do
			tick()
			wobble = wobble + (noise(random) - wobble) * wobble_k
			wobble_slow = wobble_slow + (wobble - wobble_slow) * wobble_k

			if i % CONTROL == 0 then
				local t = i / frames
				local near = bell(t, peak, 1)
				local side = t < peak and from or to
				local f = math.exp(side + (through - side) * near + wobble_slow * flutter * 14)
				local g = math.tan(PI * math.min(f, RATE * 0.42) / RATE)
				a1 = 1 / (1 + g * (g + k))
				a2 = g * a1
				a3 = g * a2
				amplitude = near ^ sharpness * math.max(1 + wobble_slow * flutter * 22, 0.05)
				gain_left, gain_right = pan_gains(pan[1] + (pan[2] - pan[1]) * t)
			end

			local shared = noise(random)
			local x = (shared + (noise(random) - shared) * width)
			local v3 = x - l2
			local v1 = a1 * l1 + a2 * v3
			local v2 = l2 + a2 * l1 + a3 * v3
			l1, l2 = 2 * v1 - l1, 2 * v2 - l2
			v3 = v1 * k - l4
			local w1 = a1 * l3 + a2 * v3
			local w2 = l4 + a2 * l3 + a3 * v3
			l3, l4 = 2 * w1 - l3, 2 * w2 - l4
			left[i] = w1 * k * amplitude * gain_left
			x = (shared + (noise(random) - shared) * width)
			v3 = x - r2
			v1 = a1 * r1 + a2 * v3
			v2 = r2 + a2 * r1 + a3 * v3
			r1, r2 = 2 * v1 - r1, 2 * v2 - r2
			v3 = v1 * k - r4
			w1 = a1 * r3 + a2 * v3
			w2 = r4 + a2 * r3 + a3 * v3
			r3, r4 = 2 * w1 - r3, 2 * w2 - r4
			right[i] = w1 * k * amplitude * gain_right
		end
	end)
end

local function smooth(x)
	x = math.min(math.max(x, 0), 1)
	return x * x * (3 - 2 * x)
end

local double_array = ffi.typeof("double[?]")

-- a gaussian value of an RMS of about 0.7 at every call
local function gaussian(random)
	local sum = 0

	for _ = 1, 6 do
		sum = sum + noise(random)
	end

	return sum * 0.5
end

-- a smooth random walk around 0 that changes its mind rate times per second
local function drift(random, seconds, rate)
	local points = {}

	for i = 0, math.ceil(seconds * rate) + 1 do
		points[i] = gaussian(random)
	end

	return function(t)
		local x = t * rate
		local i = math.floor(x)
		return points[i] + (points[i + 1] - points[i]) * smooth(x - i)
	end
end

-- measured from a recording of wind, three values for every two octaves from 25 Hz: how loud it is (dB), and how much of it
-- both ears hear alike
local WIND_TONE = {[0] = 26, 26, 28, 29, 27, 24, 23, 18, 12, 7, 2, 0, -4, -14, -24, -30}
local WIND_ALIKE = {
	[0] = 0.8,
	0.8,
	0.78,
	0.7,
	0.5,
	0.35,
	0.3,
	0.32,
	0.26,
	0.15,
	0.35,
	0.42,
	0.4,
	0.4,
	0.4,
	0.4,
}

local function read_curve(curve, frequency)
	local at = math.clamp(math.log(frequency / 25) / math.log(2) * 1.5, 0, #curve - 0.01)
	local i = math.floor(at)
	return curve[i] + (curve[i + 1] - curve[i]) * (at - i)
end

local GUST_WINDOW = 2048
local GUST_HOP = 256
-- what the band of a gust never takes away
local GUST_FLOOR = 0.004
local GUST_TAIL = 0.12

-- the air of one swing: wind through a wide band that opens as it passes. Peak, Decay and Release are seconds, Release is
-- of the quiet end. Scale moves the tone of the wind itself: thin things are high, broad ones low
function META:Gust(options)
	local random = self.random
	local peak, decay, release = options.Peak, options.Decay, options.Release
	local from, through, to = math.log(options.From), math.log(options.Through), math.log(options.To)
	local q = options.Q or 0.6
	local scale = options.Scale or 1
	local pan = options.Pan or {0, 0}
	local seconds = math.min(peak + release * 5, self.frames / RATE - (options.At or 0))

	local function near(t)
		if t < peak then return smooth(t / peak) end

		t = t - peak
		return (
				1 - GUST_TAIL
			) * math.exp(-(t / decay) ^ 1.2) + GUST_TAIL * math.exp(-t / release)
	end

	self:AddLayer(options, seconds, function(left, right, frames)
		local half = GUST_WINDOW / 2
		local slow, middle, quick = drift(random, seconds, 0.7), drift(random, seconds, 2), drift(random, seconds, 5)
		local window = double_array(GUST_WINDOW)

		for i = 0, GUST_WINDOW - 1 do
			window[i] = math.sin(PI * (i + 0.5) / GUST_WINDOW)
		end

		local sources = {}

		for source = 1, 3 do
			sources[source] = double_array(frames)

			for i = 0, frames - 1 do
				tick()
				sources[source][i] = gaussian(random)
			end
		end

		local octaves, tone, alike, own = double_array(half + 1),
		double_array(half + 1),
		double_array(half + 1),
		double_array(half + 1)

		for i = 0, half do
			local f = math.max(i, 0.5) * RATE / GUST_WINDOW
			octaves[i] = math.max(math.log(f / 60) / math.log(2), 0)
			tone[i] = db(read_curve(WIND_TONE, f / scale))
			alike[i] = math.sqrt(read_curve(WIND_ALIKE, f))
			own[i] = math.sqrt(1 - alike[i] ^ 2)
		end

		local re, im = double_array(GUST_WINDOW), double_array(GUST_WINDOW)

		for at = -GUST_WINDOW + GUST_HOP, frames - 1, GUST_HOP do
			local t = math.max(0, (at + half) / RATE)
			local side = t < peak and from or to
			local center = math.exp(side + (through - side) * near(t))
			local wind = slow(math.min(t, seconds)) * 1.7 + middle(math.min(t, seconds)) * 1.2 + quick(math.min(t, seconds)) * 0.72

			-- the first is heard by both ears, the others by one each
			for source = 1, 3 do
				local input = sources[source]

				for i = 0, GUST_WINDOW - 1 do
					local k = at + i
					re[i] = k >= 0 and k < frames and input[k] * window[i] or 0
					im[i] = 0
				end

				fft.Transform(re, im, GUST_WINDOW)

				for i = 0, half do
					tick()
					local f = math.max(i, 0.5) * RATE / GUST_WINDOW
					local off = q * (f / center - center / f)
					local gain = math.sqrt((1 - GUST_FLOOR) / (1 + off * off) + GUST_FLOOR) * tone[i] * db(wind * (0.6 + octaves[i] * 0.16)) * (
							source == 1 and
							alike[i] or
							own[i]
						)
					re[i], im[i] = re[i] * gain, im[i] * gain

					if i > 0 and i < half then
						local mirrored = GUST_WINDOW - i
						re[mirrored], im[mirrored] = re[mirrored] * gain, im[mirrored] * gain
					end
				end

				fft.Transform(re, im, GUST_WINDOW, true)

				for i = math.max(-at, 0), math.min(GUST_WINDOW, frames - at) - 1 do
					tick()
					local value = re[i] * window[i]

					if source ~= 3 then left[at + i] = left[at + i] + value end

					if source ~= 2 then right[at + i] = right[at + i] + value end
				end
			end
		end

		-- the lows of any noise pulse by themselves, which is heard as several swings: most of that is levelled out first
		local reach = math.floor(0.024 * RATE)
		local energy = double_array(frames + 1)

		for _ = 1, 2 do
			for i = 0, frames - 1 do
				tick()
				energy[i + 1] = energy[i] + left[i] * left[i] + right[i] * right[i]
			end

			for i = 0, frames - 1 do
				tick()
				local first, last = math.max(0, i - reach), math.min(frames, i + reach)
				local gain = ((energy[last] - energy[first]) / (last - first) + 1e-12) ^ -0.47
				left[i], right[i] = left[i] * gain, right[i] * gain
			end
		end

		for i = 0, frames - 1 do
			tick()
			local t = i / RATE
			local amplitude = near(t) * smooth((seconds - t) / (seconds * 0.35))
			local gain_left, gain_right = pan_gains(pan[1] + (pan[2] - pan[1]) * i / frames)
			left[i], right[i] = left[i] * amplitude * gain_left, right[i] * amplitude * gain_right
		end
	end)
end

-- bursts of noise in a wide band that run into each other, for things that scrape, tear or thud without a note: each is
-- {seconds from the start, pitch in Hz, decay in seconds, dB}. Fall is how many octaves the pitch of a burst sinks
function META:Bursts(options)
	local random = self.random
	local attack, fall = options.Attack, options.Fall or 0
	local k = 1 / (options.Q or 0.5)
	local seconds = 0

	for _, burst in ipairs(options) do
		seconds = math.max(seconds, burst[1] + burst[3] * 7)
	end

	self:AddLayer(options, seconds, function(left, right, frames)
		for _, burst in ipairs(options) do
			local start = math.floor(burst[1] * RATE)
			local pitch, decay = burst[2], burst[3]
			local gain = db(burst[4]) / math.sqrt(pitch)
			local spread = options.Spread or 0.3
			local gain_left, gain_right = pan_gains(self:Random(-spread, spread))
			local l1, l2, r1, r2, a1, a2, a3 = 0, 0, 0, 0, 0, 0, 0

			for i = 0, math.min(frames - start, math.floor(decay * 7 * RATE)) - 1 do
				tick()
				local t = i / RATE

				if i % CONTROL == 0 then
					local g = math.tan(PI * math.min(pitch * 2 ^ (-fall * (1 - math.exp(-t / decay))), 16000) / RATE)
					a1 = 1 / (1 + g * (g + k))
					a2 = g * a1
					a3 = g * a2
				end

				local amplitude = smooth(t / attack) * math.exp(-(t / decay) ^ 1.15) * gain
				local shared = gaussian(random)
				local v3 = shared + gaussian(random) * 0.5 - l2
				local v1 = a1 * l1 + a2 * v3
				local v2 = l2 + a2 * l1 + a3 * v3
				l1, l2 = 2 * v1 - l1, 2 * v2 - l2
				left[start + i] = left[start + i] + v1 * amplitude * gain_left
				v3 = shared + gaussian(random) * 0.5 - r2
				v1 = a1 * r1 + a2 * v3
				v2 = r2 + a2 * r1 + a3 * v3
				r1, r2 = 2 * v1 - r1, 2 * v2 - r2
				right[start + i] = right[start + i] + v1 * amplitude * gain_right
			end
		end
	end)
end

-- what makes a free bar of metal sound like one: how its modes stand to the lowest
synth.BAR = {1, 2.756, 5.404, 8.933, 13.344, 18.64, 24.81}
synth.PLATE = {1, 1.52, 2.09, 2.68, 3.39, 4.11, 4.98, 5.72, 6.81, 7.93, 9.36, 11.1}
synth.GLASS = {1, 2.32, 4.25, 6.63, 9.38, 12.9}

-- something struck: resonators set off by a few milliseconds of noise. Ratios of Frequency, each mode a beating pair,
-- Decay (seconds to -60 dB of the lowest), Damping (how much faster the high ones die), Strike (ms), Bright (0 to 1), Bend
-- (how much higher it starts)
function META:Struck(options)
	local random = self.random
	local frequency = self:Pick(options.Frequency)
	local decay = options.Decay
	local bend = options.Bend or 0
	local strike = math.floor((options.Strike or 2) * 0.001 * RATE)
	local bright = options.Bright or 0.6
	local damping = options.Damping or 0.6
	local ratios = options.Ratios or synth.BAR
	local spread = options.Spread or 0.6

	self:AddLayer(options, options.Time or decay * 1.1, function(left, right, frames)
		local burst = float_array(strike)

		for i = 0, strike - 1 do
			burst[i] = noise(random) * math.sin(PI * (i + 0.5) / strike)
		end

		for index, ratio in ipairs(ratios) do
			for pair = 1, 2 do
				local f = frequency * ratio * (
						1 + self:Random(-0.012, 0.012) + (
							pair - 1
						) * self:Random(0.0006, 0.004)
					)

				if f < RATE * 0.42 then
					local seconds = decay / ratio ^ damping * self:Random(0.7, 1.25)
					local r = 10 ^ (-3 / (seconds * RATE))
					local gain = bright ^ (index - 1) * self:Random(0.5, 1) * (1 - r * r) ^ 0.25
					local gain_left, gain_right = pan_gains(self:Random(-spread, spread))
					local length = math.min(frames, math.floor(seconds * 1.15 * RATE) + strike)
					local x, y = 0, 0
					local c, s = 0, 0

					for i = 0, length - 1 do
						tick()

						if i % CONTROL == 0 then
							local w = 2 * PI * f * (1 + bend * math.exp(-i / (0.03 * RATE))) / RATE
							c, s = r * math.cos(w), r * math.sin(w)
						end

						local nx = x * c - y * s
						y = x * s + y * c
						x = nx

						if i < strike then x = x + burst[i] * gain end

						left[i] = left[i] + y * gain_left
						right[i] = right[i] + y * gain_right
					end
				end
			end
		end
	end)
end

-- a breath through pipes of glass: noise through very narrow bands at Notes (Hz), swelling to Peak and gone at the end.
-- Bandwidth in Hz, Glide (how much they rise to the end, 0.1 is 10 percent), Overtones each note has
function META:Air(options)
	local random = self.random
	local peak, sharpness = options.Peak or 0.4, options.Sharpness or 1.3
	local glide = options.Glide or 0
	local bandwidth = options.Bandwidth or 9

	self:AddLayer(options, options.Time, function(left, right, frames)
		for _, note in ipairs(options.Notes) do
			for overtone = 1, options.Overtones or 3 do
				for side = 1, 2 do
					local out = side == 1 and left or right
					local f = note * overtone * (1 + self:Random(-0.005, 0.005))

					if f < RATE * 0.4 then
						local r = math.exp(-PI * bandwidth * overtone ^ 0.5 / RATE)
						local gain = overtone ^ -1.1 * math.sqrt(1 - r) * self:Random(0.6, 1)
						local drift, drift_rate = self:Random(0, 6.28), self:Random(2, 5.5)
						local x, y = 0, 0
						local c, s, amplitude = 0, 0, 0

						for i = 0, frames - 1 do
							tick()

							if i % CONTROL == 0 then
								local t = i / frames
								local w = 2 * PI * f * (
										1 + glide * t + 0.003 * math.sin(drift + drift_rate * i / RATE * 6.28)
									) / RATE
								c, s = r * math.cos(w), r * math.sin(w)
								amplitude = bell(t, peak, sharpness) * gain
							end

							local nx = x * c - y * s + noise(random)
							y = x * s + y * c
							x = nx
							out[i] = out[i] + y * amplitude
						end
					end
				end
			end
		end
	end)
end

-- a cloud of tiny chimes: Count of them over Time, most of them early when Early is above 1, at Notes in any octave between
-- Low and High (Hz), Ring = {shortest, longest} seconds each, Rise = how much higher the late ones are
function META:Shimmer(options)
	local notes = options.Notes
	local ring = options.Ring or {0.08, 0.5}
	local low, high = options.Low or 1500, options.High or 9000
	local rise = options.Rise or 0

	self:AddLayer(options, options.Time + ring[2], function(left, right, frames)
		for _ = 1, options.Count do
			local at = self:Random(0, 1) ^ (options.Early or 1)
			local target = low * (high / low) ^ self:Random(0, 1) * 2 ^ (rise * (at - 0.5))
			local note = notes[math.floor(self:Random(1, #notes + 0.999))]
			local f = note * 2 ^ math.floor(math.log(target / note) / math.log(2) + 0.5) * (
					1 + self:Random(-0.008, 0.008)
				)
			local start = math.floor(at * options.Time * RATE)
			local seconds = ring[1] * (ring[2] / ring[1]) ^ self:Random(0, 1)
			local level = self:Random(0.15, 1) ^ 1.5 * (low / f) ^ 0.35
			local gain_left, gain_right = pan_gains(self:Random(-0.9, 0.9))
			local onset = math.floor(self:Random(0.0008, 0.006) * RATE)

			for index, ratio in ipairs(synth.GLASS) do
				local partial = f * ratio * (1 + self:Random(-0.01, 0.01))

				if index <= 4 and partial < RATE * 0.42 then
					local length = math.min(math.floor(seconds / index ^ 0.8 * RATE), frames - start)
					local r = 10 ^ (-3 / math.max(length, 1))
					local w = 2 * PI * partial / RATE
					local c, s = r * math.cos(w), r * math.sin(w)
					local phase = self:Random(0, 6.28)
					local x, y = math.cos(phase) * level * 0.42 ^ (index - 1),
					math.sin(phase) * level * 0.42 ^ (index - 1)

					for i = 0, length - 1 do
						tick()
						local nx = x * c - y * s
						y = x * s + y * c
						x = nx
						local value = i < onset and y * i / onset or y
						left[start + i] = left[start + i] + value * gain_left
						right[start + i] = right[start + i] + value * gain_right
					end
				end
			end
		end
	end)
end

-- weight: a membrane whose pitch falls From to To (Hz) in Drop seconds, driven into saturation, over the low noise of what
-- it moves
function META:Thump(options)
	local random = self.random
	local decay, drop = options.Decay or 0.3, options.Drop or 0.05
	local drive, dirt = options.Drive or 2, options.Dirt or 0.5

	self:AddLayer(options, options.Time or decay * 3, function(left, right, frames)
		local phase = 0
		local low, lower = 0, 0
		local cut = 1 - math.exp(-2 * PI * (options.From * 1.8) / RATE)

		for i = 0, frames - 1 do
			tick()
			local t = i / RATE
			phase = phase + 2 * PI * (
					options.To + (
						options.From - options.To
					) * math.exp(-t / drop)
				) / RATE
			low = low + (noise(random) - low) * cut
			lower = lower + (low - lower) * cut
			local envelope = (1 - math.exp(-t / 0.0015)) * math.exp(-t / decay)
			local rough = lower * dirt * 7 * math.exp(-t / (decay * 0.6))
			local value = math.tanh((math.sin(phase) * (1 - dirt * 0.4) + rough) * envelope * drive) * envelope ^ 0.3
			left[i], right[i] = value, value
		end
	end)
end

-- things that snap: Count bursts of noise over Time, Early like Shimmer's, each of Length = {shortest, longest} ms in a band
-- of its own between Low and High (Hz)
function META:Crackle(options)
	local random = self.random
	local length = options.Length or {0.3, 3}
	local low, high = options.Low or 1500, options.High or 9000
	local k = 1 / (options.Q or 1.5)
	-- how long a grain takes to come in, milliseconds: next to nothing is a click, a few are something soft or wet
	local attack = math.max((options.Attack or 0) * 0.001 * RATE, 6)

	self:AddLayer(options, options.Time + length[2] * 0.008, function(left, right, frames)
		for _ = 1, options.Count do
			local at = self:Random(0, 1) ^ (options.Early or 2)
			local start = math.floor(at * options.Time * RATE)
			local decay = length[1] * (length[2] / length[1]) ^ self:Random(0, 1) * 0.001 * RATE
			local f = low * (high / low) ^ self:Random(0, 1)
			local g = math.tan(PI * f / RATE)
			local a1 = 1 / (1 + g * (g + k))
			local a2 = g * a1
			local a3 = g * a2
			local level = self:Random(0, 1) ^ 2.5 * (1 - at * 0.6)
			local gain_left, gain_right = pan_gains(self:Random(-0.8, 0.8))
			local s1, s2 = 0, 0

			for i = 0, math.min(math.floor(decay * 7), frames - start) - 1 do
				tick()
				local x = noise(random) * math.exp(-i / decay) * math.min(i / attack, 1)
				local v3 = x - s2
				local v1 = a1 * s1 + a2 * v3
				local v2 = s2 + a2 * s1 + a3 * v3
				s1, s2 = 2 * v1 - s1, 2 * v2 - s2
				left[start + i] = left[start + i] + v1 * k * level * gain_left
				right[start + i] = right[start + i] + v1 * k * level * gain_right
			end
		end
	end)
end

-- a file that is no sound played as one, at full rate: every four bytes are a sample for the left and one for the right, in
-- sections Section = {shortest, longest} seconds long, each of another kind: code (records that repeat with some of their bytes
-- changed), tables whose entries count up ever faster, padding with a mark now and then, packed data and pictures. Decay in
-- seconds, or a swell to Peak without it
function META:Data(options)
	local random = self.random
	local section = options.Section or {0.004, 0.05}
	local peak, sharpness = options.Peak or 0.4, options.Sharpness or 1.3
	local gaps = options.Gaps or 0.12
	local bytes = ffi.new("uint8_t[4]")
	local samples = ffi.cast("int16_t *", bytes)
	local records = ffi.new("uint8_t[1024]")

	self:AddLayer(options, options.Time, function(left, right, frames)
		local at = 0

		while at < frames do
			local length = math.floor(section[1] * (section[2] / section[1]) ^ self:Random(0, 1) * RATE)
			length = math.max(math.min(length, frames - at), 1)
			local kind = self:Random(0, 1)
			local record = math.floor(self:Random(5, 256))
			local step, faster = self:Random(300, 30000), self:Random(-14, 14)
			local shift = math.floor(self:Random(1, 9))
			local level = self:Random(0, 1) < gaps and 0 or self:Random(0.4, 1)
			local mark = 0

			for i = 0, 1023 do
				records[i] = (noise(random) * 0.5 + 0.5) * 255
			end

			for i = 0, length - 1 do
				tick()

				if kind < 0.3 then
					local place = i % record * 4

					if noise(random) > 0.5 then
						records[place + bit.band(i, 3)] = (noise(random) * 0.5 + 0.5) * 255
					end

					ffi.copy(bytes, records + place, 4)
				elseif kind < 0.55 then
					samples[0] = (i * step + i * i * faster) % 65536 - 32768
					samples[1] = (i * step * 1.5 - i * i * faster) % 65536 - 32768
				elseif kind < 0.65 then
					if noise(random) > 0.985 then mark = noise(random) * 32767 end

					samples[0], samples[1] = mark, -mark
					mark = mark * -0.7
				elseif kind < 0.85 then
					samples[0], samples[1] = noise(random) * 32767, noise(random) * 32767
				else
					local value = bit.bxor(i * record, bit.rshift(i * i, shift))
					samples[0] = bit.band(value * 257, 65535) - 32768
					samples[1] = bit.band(bit.bxor(value, i) * 263, 65535) - 32768
				end

				local amplitude = options.Decay and
					math.exp(-(at + i) / RATE / options.Decay) or
					bell((at + i) / frames, peak, sharpness)
				amplitude = amplitude * level * math.min(i, length - 1 - i, 8) / 8 / 32768
				left[at + i] = samples[0] * amplitude
				right[at + i] = samples[1] * amplitude
			end

			at = at + length
		end
	end)
end

-- hangs: the Length seconds from At on are played Count times over, in place of what came after them
function META:Stutter(options)
	local start, length = math.floor(options.At * RATE), math.floor(options.Length * RATE)

	for i = start + length, math.min(start + length * options.Count, self.frames) - 1 do
		tick()
		local ramp = math.min((i - start) % length, length - 1 - (i - start) % length, 30) / 30
		self.left[i] = self.left[i - length] * (i < start + length * 2 and ramp or 1)
		self.right[i] = self.right[i - length] * (i < start + length * 2 and ramp or 1)
	end
end

-- lightning as heard from Distance (m) next to it. A crooked channel Height (m) tall is only used for when its sound arrives
-- and from where: it runs one way for a while and then another, and a stretch that lies across the way to the listener is
-- heard all at once, which is a clap. Branches fill what is between the claps, with too few of them it sounds chopped. What
-- is heard is noise, for the air and the ground break up every shock wave on the way: the highs are gone after Air (m) more to go, the mids after some more, and the lows swell up after the crack by Boom
-- (seconds). Strokes strike the same channel again, Gap = {from, to} seconds apart. Tail (dB) of it comes back from all around
-- and takes Ring seconds to die, Low and High (dB) are how loud those bands are
function META:Thunder(options)
	local SOUND_SPEED = 343
	local random = self.random
	local distance, height = options.Distance or 12, options.Height or 300
	local air = options.Air or 40
	local gap = options.Gap or {0.035, 0.09}
	local tail, ring = db(options.Tail or -16) ^ 2, options.Ring or 0.5
	local low_gain, high_gain = db(options.Low or 0), db(options.High or 0)

	self:AddLayer(options, options.Time, function(left, right, frames)
		local blocks = math.floor(frames / CONTROL) + 2
		local arrived = {}

		for i = 1, 6 do
			arrived[i] = float_array(blocks)
		end

		local arrivals, count, nearest = {}, 0, math.huge
		local step = height / 700
		local trunk = {{distance, 0, 0}}

		for channel = 0, options.Branches or 14 do
			local from = trunk[channel == 0 and 1 or math.floor(self:Random(1, #trunk + 0.999))]
			local x, y, z = from[1], from[2], from[3]
			local left_to_go = channel == 0 and height * 1.5 or height * self:Random(0.1, 0.5)
			local share = channel == 0 and 1 or self:Random(0.15, 0.7)

			while left_to_go > 0 do
				local lean, turn = self:Random(0, 1.25), self:Random(0, 2 * PI)
				local dx, dy, dz = math.sin(lean) * math.cos(turn), math.cos(lean), math.sin(lean) * math.sin(turn)
				local loud = share * self:Random(0.35, 1) ^ 2
				local run = self:Random(0.01, 0.07) * height
				left_to_go = left_to_go - run

				if channel == 0 then trunk[#trunk + 1] = {x, y, z} end

				for _ = 1, math.ceil(run / step) do
					x, y, z = x + dx * step, y + dy * step, z + dz * step
					local away = math.sqrt(x * x + y * y + z * z)
					local facing = (dx * x + dy * y + dz * z) / away
					count = count + 1
					nearest = math.min(nearest, away)
					arrivals[count] = {
						away,
						loud * self:Random(0, 1) * (
							1.1 - facing * facing
						) * (
							distance / away
						) ^ 1.1,
						math.clamp(z / away, -0.8, 0.8),
					}
				end
			end
		end

		local at, strength = 0, 1

		for _ = 1, options.Strokes or 1 do
			for i = 1, count do
				local arrival = arrivals[i]
				local extra = arrival[1] - nearest
				local place = (at + extra / SOUND_SPEED) * RATE / CONTROL
				local block = math.floor(place)

				if block < blocks then
					local energy = arrival[2] * strength
					local to_left, to_right = energy * (1 - arrival[3]), energy * (1 + arrival[3])
					local mid, high = math.exp(-extra / (air * 7)), math.exp(-extra / air)
					arrived[1][block] = arrived[1][block] + to_left
					arrived[2][block] = arrived[2][block] + to_right
					arrived[3][block] = arrived[3][block] + to_left * mid
					arrived[4][block] = arrived[4][block] + to_right * mid
					arrived[5][block] = arrived[5][block] + to_left * high
					arrived[6][block] = arrived[6][block] + to_right * high
				end
			end

			at = at + self:Random(gap[1], gap[2])
			strength = strength * self:Random(0.35, 1)
		end

		local boom = options.Boom or 0.03
		-- how long an arrival is smeared in seconds, low to high
		local keep_low = math.exp(-CONTROL / RATE / (boom * 2))
		local keep_mid, keep_high = math.exp(-CONTROL / RATE / 0.012), math.exp(-CONTROL / RATE / 0.005)
		-- a part of every arrival comes late, or the claps would shut like doors
		local late_mid, late_high = math.exp(-CONTROL / RATE / 0.07), math.exp(-CONTROL / RATE / 0.035)
		local rise = 1 - math.exp(-CONTROL / RATE / boom)
		local ring_low, ring_mid = math.exp(-CONTROL / RATE / ring), math.exp(-CONTROL / RATE / (ring * 0.55))
		local cut_low, cut_mid, cut_high = 1 - math.exp(-2 * PI * 130 / RATE),
		1 - math.exp(-2 * PI * 1500 / RATE),
		1 - math.exp(-2 * PI * 2600 / RATE)
		local cut_hiss = 1 - math.exp(-2 * PI * 5500 / RATE)
		local cut_floor = 1 - math.exp(-2 * PI * 220 / RATE)
		-- how loud it is varies at every scale, from the whole of it down to a few ms
		local OCTAVES = 7
		local uneven = float_array(blocks)

		for octave = 1, OCTAVES do
			local length = 0.25 * 0.5 ^ (octave - 1) * RATE / CONTROL
			local from, to, place = self:Random(-1, 1), self:Random(-1, 1), 0

			for block = 0, blocks - 1 do
				uneven[block] = uneven[block] + (from + (to - from) * place * place * (3 - 2 * place)) * 0.3
				place = place + 1 / length

				if place >= 1 then
					place = place - 1
					from, to = to, self:Random(-1, 1)
				end
			end
		end

		-- close by both ears hear much the same
		local common = float_array(frames)

		for i = 0, frames - 1 do
			common[i] = noise(random)
		end

		for side = 1, 2 do
			local out = side == 1 and left or right
			local l_mid, l_high = 0, 0
			local lows, mids, highs = arrived[side], arrived[side + 2], arrived[side + 4]
			local e_low, e_mid, e_high, swell, r_low, r_mid = 0, 0, 0, 0, 0, 0
			local a_low, a_mid, a_high = 0, 0, 0
			local low, lower, mid, middle, floor, rest, hiss = 0, 0, 0, 0, 0, 0, 0

			for block = 0, blocks - 2 do
				e_low = e_low * keep_low + lows[block]
				swell = swell + (e_low - swell) * rise
				e_mid = e_mid * keep_mid + mids[block]
				e_high = e_high * keep_high + highs[block]
				l_mid = l_mid * late_mid + mids[block] * 0.22
				l_high = l_high * late_high + highs[block] * 0.18
				local rough = math.exp(uneven[block])
				r_low = r_low * ring_low + lows[block] * tail
				r_mid = r_mid * ring_mid + mids[block] * tail
				local b_low = math.sqrt(swell * 0.3 + r_low) * 11 * low_gain * rough ^ 0.5
				local b_mid = math.sqrt(e_mid + l_mid + r_mid) * 4.5 * rough
				local b_high = math.sqrt(e_high + l_high) * 1.6 * high_gain * rough

				for i = 0, math.min(CONTROL, frames - block * CONTROL) - 1 do
					tick()
					local f = i / CONTROL
					local value = common[block * CONTROL + i] * 0.8 + noise(random) * 0.6
					low = low + (value - low) * cut_low
					lower = lower + (low - lower) * cut_low
					mid = mid + (value - mid) * cut_mid
					middle = middle + (mid - middle) * cut_mid
					floor = floor + (middle - floor) * cut_floor
					rest = rest + (value - rest) * cut_high
					hiss = hiss + (value - rest - hiss) * cut_hiss
					out[block * CONTROL + i] = lower * (
							a_low + (
								b_low - a_low
							) * f
						) * 1.6 + (
							middle - floor
						) * (
							a_mid + (
								b_mid - a_mid
							) * f
						) + hiss * (
							a_high + (
								b_high - a_high
							) * f
						)
				end

				a_low, a_mid, a_high = b_low, b_mid, b_high
			end
		end
	end)
end

-- gas that comes up in something thick: Count bubbles over Time, Early like Shimmer's, each a tone between Low and High (Hz)
-- that slides up by Rise octaves while it closes, Length = {shortest, longest} ms, the low ones longest
function META:Bubbles(options)
	local random = self.random
	local length = options.Length or {12, 70}
	local low, high = options.Low or 180, options.High or 1400
	local rise = options.Rise or 0.8

	self:AddLayer(options, options.Time + length[2] * 0.006, function(left, right, frames)
		for _ = 1, options.Count do
			local at = self:Random(0, 1) ^ (options.Early or 1)
			local start = math.floor(at * options.Time * RATE)
			local pick = self:Random(0, 1)
			local f = low * (high / low) ^ pick
			local decay = length[2] * (length[1] / length[2]) ^ pick * self:Random(0.7, 1.3) * 0.001 * RATE
			local up = rise * self:Random(0.5, 1.4) * math.log(2) / (decay * 3)
			local level = self:Random(0.2, 1) ^ 2 * (low / f) ^ 0.3 * (1 - at * 0.4)
			local gain_left, gain_right = pan_gains(self:Random(-0.7, 0.7))
			local phase, breath = 0, 0

			for i = 0, math.min(math.floor(decay * 6), frames - start) - 1 do
				tick()
				phase = phase + 2 * PI * f * math.exp(up * i) / RATE
				-- the film around it is not still
				breath = breath + (noise(random) - breath) * 0.12
				local value = math.sin(phase + breath * 1.5) * math.exp(-i / decay) * math.min(i / (decay * 0.15), 1) * level
				left[start + i] = left[start + i] + value * gain_left
				right[start + i] = right[start + i] + value * gain_right
			end
		end
	end)
end

-- people who sing "aah" together: Singers to each of the Notes (Hz), who start, waver and drift on their own. Attack and
-- Release in seconds, Breath (0 to 1) is how much of the tone is air: overtones that are bands of noise around where they would be, the higher the
-- wider, instead of locked to the note like those of a sawtooth. Bright is how much of the high end is left
do
	local MAX_HARMONICS = 48
	local TOP = 9000
	-- frequency, width and level of what the throat lets through, for a low and for a high voice
	local LOW_VOICE = {{640, 140, 1}, {1080, 170, 0.5}, {2450, 320, 0.2}, {3300, 500, 0.14}}
	local HIGH_VOICE = {{820, 170, 1}, {1220, 200, 0.45}, {2850, 380, 0.18}, {3800, 600, 0.12}}

	local function get_throat(f, formants, scale)
		local sum = 0.05

		for i = 1, 4 do
			local formant = formants[i]
			local d = (f - formant[1] * scale) / (formant[2] * 1.6)
			sum = sum + formant[3] / (1 + d * d)
		end

		return sum
	end

	function META:Choir(options)
		local random = self.random
		local attack, release = options.Attack or 0.25, options.Release or 0.6
		local breath, bright = options.Breath or 0.3, options.Bright or 1
		local STEP = 64
		local levels = float_array(MAX_HARMONICS + 1)
		local steady_x, steady_y = float_array(MAX_HARMONICS + 1), float_array(MAX_HARMONICS + 1)
		local loose_x, loose_y = float_array(MAX_HARMONICS + 1), float_array(MAX_HARMONICS + 1)
		local target_x, target_y = float_array(MAX_HARMONICS + 1), float_array(MAX_HARMONICS + 1)
		local level_x, level_y = float_array(MAX_HARMONICS + 1), float_array(MAX_HARMONICS + 1)

		self:AddLayer(options, options.Time, function(left, right, frames)
			for _, note in ipairs(options.Notes) do
				local formants = note < 260 and LOW_VOICE or HIGH_VOICE

				for _ = 1, options.Singers or 5 do
					local base = note * 2 ^ (self:Random(-6, 6) / 1200)
					-- who sings higher than the vowel sits opens the mouth until it sits there again
					local scale = self:Random(0.93, 1.08) * math.max(1, base / formants[1][1])
					local count = math.min(math.floor(TOP / base), MAX_HARMONICS)
					local start = math.floor(self:Random(0, attack * 0.5) * RATE)
					local length = frames - start - math.floor(self:Random(0, release * 0.3) * RATE)
					local rate, depth = self:Random(4.7, 6), self:Random(0.002, 0.0045)
					local phase, vibrato = self:Random(0, 6.28), self:Random(0, 6.28)
					local drift, wander, swell = 0, 0, 1
					local gain_left, gain_right = pan_gains(self:Random(-0.8, 0.8))
					local tilt = 1.15 / bright
					local f, amplitude = base, 0

					for h = 1, count do
						local at = self:Random(0, 6.28)
						local air = math.min(breath * (0.1 + 0.35 * (h - 1)), 1)
						steady_x[h], steady_y[h] = math.cos(at) * math.sqrt(1 - air), math.sin(at) * math.sqrt(1 - air)
						loose_x[h], loose_y[h] = 0, 0
						level_x[h], level_y[h] = 0, 0
					end

					for i = 0, length - 1 do
						tick()

						if i % STEP == 0 then
							local t = i / RATE
							wander = wander + noise(random) * 0.0004 - wander * 0.02
							drift = drift + (wander - drift) * 0.1
							-- a voice settles on its note before it starts to waver
							local waver = math.min(math.max(t - 0.25, 0) / 0.5, 1)
							f = base * (
									1 + drift + depth * waver * math.sin(vibrato + rate * 6.2831853 * t) - 0.013 * math.exp(-t * 14)
								)
							swell = swell + (0.85 + noise(random) * 0.5 - swell) * 0.01
							local rise = math.min(t / attack, 1)
							local fall = math.min((length - i) / RATE / release, 1)
							amplitude = rise * rise * (3 - 2 * rise) * fall * fall * (3 - 2 * fall) * swell
							local power = 0

							for h = 1, count do
								local level = get_throat(f * h, formants, scale) * h ^ -tilt
								levels[h] = level
								power = power + level * level
							end

							-- the vowel colors a note but does not make it louder than the others
							power = math.sqrt(2 / power)

							for h = 1, count do
								local level = levels[h] * power
								local keep = math.exp(-6.2831853 * f * h * 0.008 * STEP / RATE)
								local air = math.min(breath * (0.1 + 0.35 * (h - 1)), 1)
								local push = math.sqrt((1 - keep * keep) * 1.5 * air)
								loose_x[h] = loose_x[h] * keep + noise(random) * push
								loose_y[h] = loose_y[h] * keep + noise(random) * push
								target_x[h] = (steady_x[h] + loose_x[h]) * level
								target_y[h] = (steady_y[h] + loose_y[h]) * level
							end
						end

						phase = (phase + 6.2831853 * f / RATE) % 6.2831853
						local c, s = math.cos(phase), math.sin(phase)
						local x, y = 1, 0
						local value = 0

						for h = 1, count do
							local nx = x * c - y * s
							y = x * s + y * c
							x = nx
							level_x[h] = level_x[h] + (target_x[h] - level_x[h]) * 0.02
							level_y[h] = level_y[h] + (target_y[h] - level_y[h]) * 0.02
							value = value + x * level_x[h] + y * level_y[h]
						end

						value = value * amplitude
						left[start + i] = left[start + i] + value * gain_left
						right[start + i] = right[start + i] + value * gain_right
					end
				end
			end
		end)
	end
end

-- Bands = {{Frequency, Gain (dB), Q}, ...}, a band without a Q is a shelf: everything above it
function META:Equalize(bands)
	for _, band in ipairs(bands) do
		local w = 2 * PI * band[1] / RATE
		local a = 10 ^ (band[2] / 40)
		local c, alpha = math.cos(w), math.sin(w) / (2 * (band[3] or 0.707))
		local b0, b1, b2, a0, a1, a2

		if band[3] then
			b0, b1, b2 = 1 + alpha * a, -2 * c, 1 - alpha * a
			a0, a1, a2 = 1 + alpha / a, -2 * c, 1 - alpha / a
		else
			local k = 2 * math.sqrt(a) * alpha
			b0 = a * ((a + 1) + (a - 1) * c + k)
			b1 = -2 * a * ((a - 1) + (a + 1) * c)
			b2 = a * ((a + 1) + (a - 1) * c - k)
			a0 = (a + 1) - (a - 1) * c + k
			a1 = 2 * ((a - 1) - (a + 1) * c)
			a2 = (a + 1) - (a - 1) * c - k
		end

		b0, b1, b2, a1, a2 = b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0

		for side = 1, 2 do
			local data = side == 1 and self.left or self.right
			local z1, z2 = 0, 0

			for i = 0, self.frames - 1 do
				tick()
				local x = data[i]
				local y = b0 * x + z1
				z1 = b1 * x - a1 * y + z2
				z2 = b2 * x - a2 * y
				data[i] = y
			end
		end
	end
end

-- a short echo of itself that feeds back and slides, From, Through and To in ms: the hollow edge of something charged
function META:Comb(options)
	local size = 4096
	local mask = size - 1
	local feedback, mix = options.Feedback or 0.6, options.Mix or 0.4
	local peak = options.Peak or 0.5
	local from, through, to = math.log(options.From), math.log(options.Through), math.log(options.To)

	for side = 1, 2 do
		local data = side == 1 and self.left or self.right
		local line = float_array(size)
		local damped = 0

		for i = 0, self.frames - 1 do
			tick()
			local t = i / self.frames
			local near = bell(t, peak, 1)
			local away = t < peak and from or to
			local delay = math.exp(away + (through - away) * near) * (
					side == 1 and
					1 or
					1.07
				) * 0.001 * RATE
			local echo = dsp.ReadLinear(line, mask, i - delay)
			damped = damped + (echo - damped) * 0.55
			line[bit.band(i, mask)] = data[i] + damped * feedback
			data[i] = data[i] * (1 - mix) + echo * mix
		end
	end
end

function META:Reverse()
	for _, data in ipairs{self.left, self.right} do
		for i = 0, math.floor(self.frames / 2) - 1 do
			local j = self.frames - 1 - i
			data[i], data[j] = data[j], data[i]
		end
	end
end

function META:Mix(other, at, gain)
	local start = math.floor((at or 0) * RATE)
	gain = db(gain or 0)

	for i = 0, math.min(other.frames, self.frames - start) - 1 do
		tick()
		self.left[start + i] = self.left[start + i] + other.left[i] * gain
		self.right[start + i] = self.right[start + i] + other.right[i] * gain
	end
end

-- a large bright space of its own that what is in the buffer rings out in, T60 = {low, mid, high}
function META:Reverb(options)
	local BLOCK = 512
	local reverb = dsp.CreateReverb(RATE)
	local input, output = float_array(BLOCK), float_array(BLOCK * 2)
	local gain = db(options.Gain or -12)
	local left, right = self.left, self.right

	for start = 0, self.frames - 1, BLOCK do
		local frames = math.min(BLOCK, self.frames - start)
		ffi.fill(input, BLOCK * 4)
		ffi.fill(output, BLOCK * 8)

		for i = 0, frames - 1 do
			tick()
			input[i] = (left[start + i] + right[start + i]) * 0.5
		end

		dsp.ProcessReverb(
			reverb,
			input,
			output,
			BLOCK,
			RATE,
			options.T60[1],
			options.T60[2],
			options.T60[3],
			options.Predelay or 0.012,
			options.Scale or 1.5,
			0.9,
			0,
			1,
			1,
			0,
			0
		)

		for i = 0, frames - 1 do
			tick()
			left[start + i] = left[start + i] + output[i * 2] * gain
			right[start + i] = right[start + i] + output[i * 2 + 1] * gain
		end
	end
end

-- the finished samples: without rumble below HighPass (Hz), leaned into by Drive, at a peak of Level (0.9) and faded out over
-- the last Fade of it
function META:Finish(options)
	local left, right, frames = self.left, self.right, self.frames
	local out = float_array(frames * 2)
	local cut = 1 - math.exp(-2 * PI * (options.HighPass or 28) / RATE)
	local low_left, low_right = 0, 0
	local peak = 0

	for i = 0, frames - 1 do
		tick()
		low_left = low_left + (left[i] - low_left) * cut
		low_right = low_right + (right[i] - low_right) * cut
		left[i], right[i] = left[i] - low_left, right[i] - low_right
		peak = math.max(peak, math.abs(left[i]), math.abs(right[i]))
	end

	local drive = options.Drive or 1
	local scale = (options.Level or 0.9) / math.tanh(drive)
	local fade = math.floor(frames * (options.Fade or 0.3))

	for i = 0, frames - 1 do
		tick()
		local tail = math.min((frames - 1 - i) / fade, 1)
		tail = tail * tail * (3 - 2 * tail) * scale
		out[i * 2] = math.tanh(left[i] / peak * drive) * tail
		out[i * 2 + 1] = math.tanh(right[i] / peak * drive) * tail
	end

	return out, frames
end

return synth
