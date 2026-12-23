if not CLIENT or not AUDIO or not RENDER_3D then return end

-- Every splash on the water (render3d/water/impacts.lua: bodies slamming in, leaving and moving along, bullets, blasts) sounds.
-- Synthesized from what a splash is made of, sized by what made it:
-- - a slap as the surface is hit, shorter the smaller the body;
-- - the bubble left as the cavity closes behind it, ringing at the Minnaert frequency f = 3.26 m/s / radius and rising as it
--   comes up (a raindrop's plink, a stone's plop, a body's deep bloop);
-- - smaller bubbles caught in the churn, ringing kilohertz;
-- - the rush of the water thrown up, and the patter of the drops coming back down a fall time later.
-- Variants are made a few per size class at startup and rotated, since overlapping copies of one buffer comb-filter.
local ffi = require("ffi")
local event = import("goluwa/event.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local system = import("goluwa/system.lua")
local sounds = import("lua/sounds.lua")
local generated = import("goluwa/audio/generated.lua")
local water_impacts = import("goluwa/render3d/water/impacts.lua")
local SAMPLE_RATE = 32000
local VARIANTS = 4
local MAX_PER_SECOND = 24
local QUIETEST = 10 ^ (-40 / 20)
local MINNAERT = 3.26
local G = 9.81
-- sizes of what made the splash, metres (half its width at the waterline)
local SIZES = {0.02, 0.06, 0.15, 0.4, 1, 2.5}
-- levels in dB SPL at 1 m for a slam of a 0.15 m body, and how much louder bullets are (a supersonic slap) and blasts
local SLAM_SPL = 80
local BULLET_BONUS = 14
local WAKE_SPL = 58
local LEAVE_SPL = 56
local float_array = ffi.typeof("float[?]")
-- synthesis runs as a coroutine that gives the frame back after this much work, seconds per frame
local FRAME_BUDGET = 0.003
local deadline = math.huge
local work = 0

-- called in the synthesis loops: yields once the frame's budget is spent
local function tick()
	work = work + 1

	if work >= 2048 then
		work = 0

		if system.GetTime() > deadline then coroutine.yield() end
	end
end

local function one_pole(cutoff)
	return 1 - math.exp(-2 * math.pi * math.min(cutoff, SAMPLE_RATE * 0.45) / SAMPLE_RATE)
end

-- a bubble of radius r ringing from start, rising in pitch as it nears the surface
local function add_bubble(data, frames, start, radius, amplitude, rise)
	local frequency = MINNAERT / radius
	local decay = 25 / (math.pi * frequency)
	local length = math.min(math.floor(decay * 6 * SAMPLE_RATE), frames - 1 - start)
	local phase = 0

	for j = 0, length do
		local t = j / SAMPLE_RATE
		local f = frequency * (1 + rise * (1 - math.exp(-t / (decay * 3))))
		phase = phase + 2 * math.pi * f / SAMPLE_RATE
		-- a bubble is born with a jolt, not a click: a short onset
		local onset = math.min(t / 0.0008, 1)
		tick()
		data[start + j] = data[start + j] + amplitude * onset * math.sin(phase) * math.exp(-t / decay)
	end
end

local function add_noise_burst(data, frames, start, seconds, amplitude, cutoff)
	local k = one_pole(cutoff)
	local low = 0
	local length = math.min(math.floor(seconds * 6 * SAMPLE_RATE), frames - 1 - start)

	for j = 0, length do
		local t = j / SAMPLE_RATE
		local noise = math.random() * 2 - 1
		low = low + (noise - low) * k
		tick()
		data[start + j] = data[start + j] + amplitude * (noise - low) * math.exp(-t / seconds)
	end
end

local function finish(data, frames)
	local peak = 0

	for i = 0, frames - 1 do
		peak = math.max(peak, math.abs(data[i]))
	end

	if peak <= 0 then return data, frames end

	local fade = math.floor(math.min(0.15, frames / SAMPLE_RATE * 0.3) * SAMPLE_RATE)

	for i = 0, frames - 1 do
		tick()
		local tail = math.min((frames - 1 - i) / fade, 1)
		data[i] = data[i] / peak * 0.9 * tail
	end

	return data, frames
end

-- a body of half width a slamming in; blast throws far more water up for its size
local function synthesize_slam(a, seed, blast)
	math.randomseed(seed)
	local fall = math.sqrt(2 * math.min(a * (blast and 4 or 1.5), 6) / G) * 2
	local seconds = math.clamp(0.4 + fall + math.sqrt(a) * (blast and 1.6 or 0.8), 0.5, 5)
	local frames = math.floor(seconds * SAMPLE_RATE)
	local data = float_array(frames)
	-- the slap
	add_noise_burst(data, frames, 0, 0.0015 + 0.01 * math.sqrt(a), 0.7, 600)
	-- the rush of water thrown up and the column coming down
	local rush_k = one_pole(250 + 1800 / (1 + a * 3))
	local rush_k2 = one_pole(60)
	local rush, rush_smooth, rush_low = 0, 0, 0
	local rush_decay = 0.05 + 0.35 * math.sqrt(a) * (blast and 2 or 1)
	local rush_level = math.clamp(0.15 + 0.5 * math.sqrt(a), 0.1, 1)

	for i = 0, frames - 1 do
		local t = i / SAMPLE_RATE
		local noise = math.random() * 2 - 1
		rush = rush + (noise - rush) * rush_k
		rush_smooth = rush_smooth + (rush - rush_smooth) * rush_k
		rush_low = rush_low + (rush_smooth - rush_low) * rush_k2
		local envelope = (1 - math.exp(-t / 0.008)) * math.exp(-t / rush_decay)
		-- what fell back keeps hissing as it comes down
		local back = math.exp(-((t - fall) / (fall * 0.4 + 0.05)) ^ 2) * 0.5
		tick()
		data[i] = data[i] + (rush_smooth - rush_low) * 4 * rush_level * (envelope + back)
	end

	-- the cavity closes behind the body and leaves one big bubble
	local cavity = math.clamp(0.15 * a, 0.0012, 0.09)
	local close = math.floor(math.clamp(0.6 * math.sqrt(a / G), 0.003, 0.4) * SAMPLE_RATE)
	add_bubble(
		data,
		frames,
		close,
		cavity * (0.85 + math.random() * 0.3),
		0.9,
		0.3 + math.random() * 0.8
	)
	-- bubbles caught in the churn: more and larger for bigger splashes
	local count = math.floor(10 + 250 * math.sqrt(a) * (blast and 3 or 1))
	local largest = math.clamp(0.02 * math.sqrt(a), 0.002, 0.02)

	for _ = 1, count do
		local at = math.floor(-math.log(1 - math.random()) * (0.05 + 0.25 * math.sqrt(a)) * SAMPLE_RATE)

		if at < frames - 1 then
			local radius = 0.0007 + (largest - 0.0007) * math.random() ^ 3
			add_bubble(data, frames, at, radius, 0.05 + 0.12 * math.random(), math.random() * 0.4)
		end
	end

	-- the drops coming back: ticks, and a plink from those that trap air
	local drops = math.floor(15 + 700 * a * (blast and 2 or 1))
	local spread = fall * 0.6 + 0.05

	for _ = 1, math.min(drops, 3000) do
		local at = math.floor(
			(
					fall * (
						0.5 + math.random() * 0.7
					) + (
						math.random() - 0.5
					) * spread
				) * SAMPLE_RATE
		)

		if at > 0 and at < frames - 1 then
			local amplitude = 0.02 + 0.06 * math.random()
			add_noise_burst(data, frames, at, 0.0006, amplitude, 2000)

			if math.random() < 0.35 then
				add_bubble(
					data,
					frames,
					at + 20,
					0.0004 + 0.0012 * math.random(),
					amplitude * 1.5,
					0.5 + math.random()
				)
			end
		end
	end

	return finish(data, frames)
end

-- a body pushing along or rocking in the water: a slosh and a few bubbles
local function synthesize_wake(seed)
	math.randomseed(seed)
	local seconds = 0.5 + math.random() * 0.2
	local frames = math.floor(seconds * SAMPLE_RATE)
	local data = float_array(frames)
	local k_high, k_low = one_pole(1400), one_pole(180)
	local high, low = 0, 0

	for i = 0, frames - 1 do
		local t = i / seconds / SAMPLE_RATE
		local noise = math.random() * 2 - 1
		high = high + (noise - high) * k_high
		low = low + (high - low) * k_low
		data[i] = (high - low) * math.sin(math.pi * t) ^ 2
	end

	for _ = 1, 8 do
		add_bubble(
			data,
			frames,
			math.floor(math.random() * frames * 0.8),
			0.001 + 0.004 * math.random(),
			0.05 + 0.1 * math.random(),
			math.random() * 0.4
		)
	end

	return finish(data, frames)
end

-- water running off a body lifted out: drips plinking back
local function synthesize_leave(seed)
	math.randomseed(seed)
	local seconds = 1.2
	local frames = math.floor(seconds * SAMPLE_RATE)
	local data = float_array(frames)
	local at = 0

	for _ = 1, 40 do
		at = at + -math.log(1 - math.random()) * (0.015 + at * 0.12)

		if at >= seconds - 0.05 then break end

		local start = math.floor(at * SAMPLE_RATE)
		local amplitude = 0.3 + 0.7 * math.random()
		add_noise_burst(data, frames, start, 0.0005, amplitude * 0.3, 2500)

		if math.random() < 0.6 then
			add_bubble(
				data,
				frames,
				start + 30,
				0.0008 + 0.0015 * math.random(),
				amplitude,
				0.6 + math.random()
			)
		end
	end

	return finish(data, frames)
end

local ready = {}
local last_played = {}
local pending = {}

local function queue(name, make)
	ready[name] = {}

	for variant = 1, VARIANTS do
		list.insert(
			pending,
			{
				name = name,
				path = generated.Register(
					("generated/splash/%s_%d.lua"):format(name, variant),
					{seed = #name * 7919 + variant * 104729, sample_rate = SAMPLE_RATE, make = make}
				),
			}
		)
	end
end

for i, size in ipairs(SIZES) do
	queue("slam" .. i, function(seed)
		return synthesize_slam(size, seed)
	end)
end

for i = #SIZES - 2, #SIZES do
	local size = SIZES[i]

	queue("blast" .. i, function(seed)
		return synthesize_slam(size, seed, true)
	end)
end

queue("wake", synthesize_wake)
queue("leave", synthesize_leave)
local running

local function mark_ready(job)
	local key = job.path:sub(#"sound/" + 1)
	sounds.Preload(key)
	list.insert(ready[job.name], key)
	last_played[key] = -math.huge
end

-- variants in the disk cache are read back at once; the rest are made a few milliseconds a frame
event.AddListener("Update", "splash_sounds_synthesize", function()
	if not running then
		local job = list.remove(pending, 1)

		while job and generated.IsCached(job.path) do
			mark_ready(job)
			job = list.remove(pending, 1)
		end

		if not job then
			event.Call("SplashSoundsReady")
			return event.destroy_tag
		end

		running = {
			job = job,
			co = coroutine.create(function()
				generated.Build(job.path)
			end),
		}
	end

	deadline = system.GetTime() + FRAME_BUDGET
	local ok, err = coroutine.resume(running.co)
	deadline = math.huge

	if not ok then
		running = nil
		error(err, 0)
	end

	if coroutine.status(running.co) ~= "dead" then return end

	local job = running.job
	running = nil
	mark_ready(job)
end)

local function least_recent(name)
	local best

	for _, key in ipairs(ready[name] or {}) do
		if not best or last_played[key] < last_played[best] then best = key end
	end

	return best
end

-- the size class nearest a on a log scale, from first to last
local function nearest(a, first, last)
	local best, best_distance = first, math.huge

	for i = first, last do
		local distance = math.abs(math.log(a / SIZES[i]))

		if distance < best_distance then best, best_distance = i, distance end
	end

	return best
end

local position = Vec3()
local budget = MAX_PER_SECOND
local budget_time = 0

water_impacts.AddListener(function(info)
	-- the footsteps play recordings of it
	if info.kind == "step" then return end

	local now = system.GetElapsedTime()
	budget = math.min(budget + (now - budget_time) * MAX_PER_SECOND, MAX_PER_SECOND)
	budget_time = now

	if budget < 1 then return end

	local a = math.max(info.radius, 0.005)
	local kind = info.kind
	local name, spl, size

	if kind == "wake" then
		-- riding along quietly makes no sound worth a voice; churning through does
		if info.foam < 0.05 and math.abs(info.volume) < 0.02 * a ^ 2 then return end

		name = "wake"
		spl = WAKE_SPL + 20 * math.log10(a / 0.15) + 12 * math.min(info.foam, 1)
	elseif kind == "leave" then
		name = "leave"
		spl = LEAVE_SPL + 20 * math.log10(a / 0.15)
	elseif kind == "blast" then
		local i = nearest(a, #SIZES - 2, #SIZES)
		name, size = "blast" .. i, SIZES[i]
		spl = SLAM_SPL + 20 * math.log10(a / 0.15) + 6 * math.min(info.spray, 3)
	else
		local i = nearest(a, 1, #SIZES)
		name, size = "slam" .. i, SIZES[i]
		local down = math.max(-info.vy, 0)
		-- louder the harder it comes down, from a gentle set down to a slam
		spl = SLAM_SPL + 20 * math.log10(a / 0.15) + 20 * math.log10(math.clamp(down / 4, 0.1, 3))

		if kind == "bullet" then spl = spl + BULLET_BONUS end
	end

	position:Set(info.x, info.y + 0.05, info.z)
	local volume = sounds.SPLToVolume(spl)

	if sounds.GetLevel(position, volume) < QUIETEST then return end

	local key = least_recent(name)

	if not key then return end

	budget = budget - 1
	last_played[key] = now
	-- the rest of the way to the body's size, by pitch: a resonance scales with length
	local pitch = size and math.clamp((size / a) ^ 0.3, 0.8, 1.25) or math.randomf(0.9, 1.1)
	sounds.Play(key, position, volume, pitch)
end)
