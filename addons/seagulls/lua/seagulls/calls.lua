local ffi = require("ffi")
local calls = {}
calls.SampleRate = 32000
local float_array = ffi.typeof("float[?]")
local sin, exp, pi, floor = math.sin, math.exp, math.pi, math.floor

-- a deterministic random stream, so every machine builds the same notes for a call and variant
local function stream(seed)
	local state = seed % 2147483646 + 1
	return function(a, b)
		state = state * 16807 % 2147483647
		return a + (b - a) * (state - 1) / 2147483646
	end
end

local function note(list, t, d, f0, f1, f2, peak, harsh, bright, amp, gape, vibrato)
	list[#list + 1] = {
		t = t,
		d = d,
		f0 = f0,
		f1 = f1,
		f2 = f2,
		peak = peak,
		harsh = harsh,
		bright = bright,
		amp = amp,
		gape = gape,
		vibrato = vibrato or 0,
	}
	return t + d
end

-- each kind builds its notes: when they start, how long they last, the pitch contour (start, peak, end), how rough,
-- bright and loud they are and how far the bill opens. level is dB SPL at 1 m
calls.Kinds = {
	-- the head thrown back laughing call: a long first note, then a falling series
	long_call = {
		variants = 4,
		level = 92,
		build = function(r, list)
			local t = note(
				list,
				0,
				r(0.32, 0.42),
				r(700, 780),
				r(1000, 1100),
				r(780, 860),
				0.35,
				0.25,
				0.7,
				1,
				0.5
			)
			t = t + r(0.12, 0.2)
			local count = floor(r(6, 11))
			local base = r(820, 900)

			for i = 1, count do
				local f = base * (1 - 0.025 * i)
				local d = r(0.12, 0.16) * (1 - 0.02 * i)
				note(
					list,
					t,
					d,
					f * 0.85,
					f * 1.12,
					f * 0.78,
					0.3,
					r(0.3, 0.45),
					0.7,
					0.95 - 0.03 * i,
					0.6
				)
				t = t + d + r(0.06, 0.09)
			end
		end,
	},
	-- the uneasy warning when someone comes too close or stares: short soft nasal "mep"s in a loose run
	warn = {
		variants = 4,
		level = 72,
		build = function(r, list)
			local t = 0
			local base = r(470, 540)

			for _ = 1, floor(r(3, 7)) do
				local f = base * r(0.96, 1.04)
				t = note(
					list,
					t,
					r(0.055, 0.075),
					f * 0.92,
					f * 1.1,
					f * 0.95,
					0.35,
					r(0.15, 0.25),
					0.4,
					r(0.75, 1),
					0.22
				)
				t = t + r(0.13, 0.26)
			end
		end,
	},
	alarm = {
		variants = 3,
		level = 88,
		build = function(r, list)
			local t = 0

			for _ = 1, floor(r(3, 5)) do
				t = note(
					list,
					t,
					r(0.08, 0.11),
					r(560, 620),
					r(680, 740),
					r(500, 540),
					0.3,
					r(0.55, 0.7),
					0.6,
					1,
					0.45
				)
				t = t + r(0.06, 0.09)
			end
		end,
	},
	mew = {
		variants = 3,
		level = 80,
		build = function(r, list)
			note(
				list,
				0,
				r(0.75, 1),
				r(820, 880),
				r(880, 940),
				r(560, 640),
				0.15,
				0.05,
				0.35,
				0.8,
				0.35,
				0.006
			)
		end,
	},
	choke = {
		variants = 3,
		level = 72,
		build = function(r, list)
			local t = 0

			for _ = 1, floor(r(6, 10)) do
				t = note(
					list,
					t,
					r(0.07, 0.09),
					r(260, 290),
					r(310, 340),
					r(240, 260),
					0.4,
					0.5,
					0.25,
					0.6,
					0.12
				)
				t = t + r(0.05, 0.07)
			end
		end,
	},
	-- the thin whine of a begging young bird
	beg = {
		variants = 3,
		level = 74,
		build = function(r, list)
			local t = 0

			for _ = 1, 3 do
				t = note(
					list,
					t,
					r(0.22, 0.3),
					r(2500, 2700),
					r(3100, 3300),
					r(2600, 2800),
					0.5,
					0.02,
					0.1,
					0.6,
					0.3,
					0.012
				)
				t = t + r(0.2, 0.3)
			end
		end,
	},
	copulation = {
		variants = 2,
		level = 85,
		build = function(r, list)
			local t = 0

			for _ = 1, floor(r(10, 16)) do
				t = note(
					list,
					t,
					r(0.06, 0.08),
					r(680, 720),
					r(820, 880),
					r(620, 660),
					0.35,
					0.4,
					0.6,
					0.9,
					0.4
				)
				t = t + r(0.06, 0.08)
			end
		end,
	},
	-- harsh notes of a bird going for another
	attack = {
		variants = 3,
		level = 90,
		build = function(r, list)
			local t = 0

			for _ = 1, floor(r(2, 4)) do
				t = note(
					list,
					t,
					r(0.05, 0.07),
					r(880, 920),
					r(980, 1040),
					r(780, 820),
					0.3,
					0.7,
					0.75,
					1,
					0.5
				)
				t = t + r(0.04, 0.06)
			end
		end,
	},
	pain = {
		variants = 3,
		level = 88,
		build = function(r, list)
			note(
				list,
				0,
				r(0.2, 0.28),
				r(850, 950),
				r(1250, 1350),
				r(650, 750),
				0.25,
				0.8,
				0.8,
				1,
				0.6
			)
		end,
	},
}
calls.Effects = {flap = {variants = 4, level = 62}, step = {variants = 3, level = 48}}
local notes_cache = {}

function calls.GetNotes(kind, variant)
	local key = kind .. variant
	local notes = notes_cache[key]

	if notes then return notes end

	notes = {}
	local seed = variant * 7919

	for i = 1, #kind do
		seed = seed * 31 + kind:byte(i)
	end

	calls.Kinds[kind].build(stream(seed), notes)
	local last = notes[#notes]
	notes.duration = last.t + last.d
	notes_cache[key] = notes
	return notes
end

-- the sound path of a variant, a generated sound (goluwa/audio/generated.lua)
function calls.GetKey(kind, variant)
	return "generated/seagulls/" .. kind .. "_" .. variant .. ".lua"
end

-- how far the bill is open at time t into a call
function calls.GetGape(notes, t)
	for _, n in ipairs(notes) do
		if t >= n.t - 0.03 and t < n.t + n.d + 0.04 then
			local x = math.clamp((t - n.t + 0.03) / (n.d + 0.07), 0, 1)
			return n.gape * sin(pi * x) ^ 0.6
		end
	end

	return 0
end

local function synthesize_notes(notes, seed)
	local rate = calls.SampleRate
	local frames = floor((notes.duration + 0.1) * rate)
	local data = float_array(frames)
	local random = stream(seed)
	local noise_low, wander, half_phase = 0, 0, 0

	for _, n in ipairs(notes) do
		local start = floor(n.t * rate)
		local length = floor(n.d * rate)
		local phases = {}
		local amplitudes = {}
		local harmonics = 1

		for k = 1, 16 do
			phases[k] = random(0, 2 * pi)
			amplitudes[k] = 0
		end

		for i = 0, length - 1 do
			local x = i / length
			local f

			if x < n.peak then
				local s = x / n.peak
				f = n.f0 + (n.f1 - n.f0) * sin(s * pi / 2)
			else
				local s = (x - n.peak) / (1 - n.peak)
				f = n.f1 + (n.f2 - n.f1) * (1 - math.cos(s * pi)) / 2
			end

			local t = i / rate
			wander = wander + 0.002 * (random(-1, 1) - wander)
			f = f * (1 + n.vibrato * sin(2 * pi * 28 * t) + n.harsh * 0.6 * wander)

			if i % 32 == 0 then
				harmonics = math.min(16, floor(rate * 0.45 / f))

				for k = 1, harmonics do
					local hf = k * f
					local formant = 1 + 2.2 * exp(-((hf - 1800) / 650) ^ 2) + 1.4 * exp(-((hf - 3400) / 900) ^ 2)
					amplitudes[k] = n.bright ^ (k - 1) * formant / k ^ 0.4
				end
			end

			local value = 0

			for k = 1, harmonics do
				local phase = phases[k] + 2 * pi * k * f / rate
				phases[k] = phase
				value = value + sin(phase) * amplitudes[k]
			end

			half_phase = half_phase + pi * f / rate
			value = value * (1 + n.harsh * 0.55 * sin(half_phase))
			local noise = random(-1, 1)
			noise_low = noise_low + 0.35 * (noise - noise_low)
			value = value + (noise - noise_low) * n.harsh * 0.9
			local envelope = math.min(x * n.d / 0.012, 1) * math.min((1 - x) * n.d / 0.03, 1) * sin(pi * x) ^ 0.3
			local index = start + i

			if index < frames then
				data[index] = data[index] + value * envelope * n.amp
			end
		end
	end

	return data, frames
end

local function synthesize_effect(kind, variant)
	local rate = calls.SampleRate
	local random = stream(variant * 104729 + #kind)
	local seconds = kind == "flap" and 0.16 or 0.03
	local frames = floor(seconds * rate)
	local data = float_array(frames)
	local low, band = 0, 0
	local cutoff = kind == "flap" and random(0.05, 0.09) or random(0.25, 0.35)

	for i = 0, frames - 1 do
		local x = i / frames
		local noise = random(-1, 1)
		low = low + cutoff * (noise - low)
		band = band + 0.5 * (low - band)
		local envelope

		if kind == "flap" then
			envelope = sin(pi * math.min(x / 0.7, 1)) ^ 2 * (1 - x)
		else
			envelope = exp(-x * 9)
		end

		data[i] = (low - band * 0.6) * envelope
	end

	return data, frames
end

function calls.Synthesize(kind, variant)
	local data, frames

	if calls.Kinds[kind] then
		data, frames = synthesize_notes(calls.GetNotes(kind, variant), variant * 131 + #kind)
	else
		data, frames = synthesize_effect(kind, variant)
	end

	local peak = 0

	for i = 0, frames - 1 do
		peak = math.max(peak, math.abs(data[i]))
	end

	local fade = math.min(floor(0.01 * calls.SampleRate), frames)

	for i = 0, frames - 1 do
		data[i] = data[i] / peak * 0.9 * math.min((frames - 1 - i) / fade, 1)
	end

	return data, frames
end

function calls.GetVariants(kind)
	return (calls.Kinds[kind] or calls.Effects[kind]).variants
end

function calls.GetLevel(kind)
	return (calls.Kinds[kind] or calls.Effects[kind]).level
end

calls.Ready = {}
return calls
