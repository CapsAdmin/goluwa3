-- The sound of the surf, made while it plays from what the water is doing: breaking waves, sheets of water running over
-- the sand and fizzing foam in eight directions round the head, fixed in the world. Each direction is noise in six bands
-- whose gains follow how much breaks, runs and fizzes there, each with its own spectrum, wandering on several time
-- scales at once; and the closer the water, the more of it is single bubbles instead of noise: popping foam, the gurgle
-- of a bore, water trickling back, thrown drops. Each direction reaches the two ears with the delay and the shadow of a
-- head between them. After local_stuff/swash (src/audio/dsp/surf.ts, spatial.ts, rings.ts, random.ts)
--
--   voice.Feed(heard, ear)   what is heard (render3d/water/bore_face.lua GetHeard) and the ear: x, y above the sea, z,
--                            forward and right (unit vectors), speed (m/s), sea (how rough, 0..1.2)
--   voice.Render(out, from, count, gain)   count stereo frames into out (floats, interleaved) from frame from on
--   voice.GetCost()          seconds spent in Render and seconds of sound made, since the last call
local ffi = require("ffi")
local bit = require("bit")
local system = import("goluwa/system.lua")
local voice = {}
local RATE = 32000
voice.SAMPLE_RATE = RATE
local BLOCK = 128
local BLOCK_RATE = RATE / BLOCK
local SECTORS = 8
local TAU = 2 * math.pi
local exp, log, sqrt, sin, cos, abs, floor, min, max = math.exp,
math.log,
math.sqrt,
math.sin,
math.cos,
math.abs,
math.floor,
math.min,
math.max
local bxor, lshift, rshift, tobit = bit.bxor, bit.lshift, bit.rshift, bit.tobit
local doubles = ffi.typeof("double[?]")
local ints = ffi.typeof("int32_t[?]")

local function clamp(v, lo, hi)
	return v < lo and lo or v > hi and hi or v
end

local function smoothstep(a, b, v)
	local t = clamp((v - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

local function db_to_gain(db)
	return exp(db * 0.11512925464970229)
end

-- per step of a follower with a time constant, and per sample of a low pass at a frequency
local function follow_coef(tau, rate)
	return 1 - exp(-1 / (tau * rate))
end

local function lowpass_coef(hz)
	return 1 - exp(-TAU * hz / RATE)
end

local function flush(v)
	return (v < 1e-20 and v > -1e-20) and 0 or v
end

-- what the sensor gives for a strong wave at the waterline. The synth works with values around 1; this surf is bores of
-- a metre where swash has knee high ones, so more arrives than there
local INPUT = {breaking = 30, rush = 0.6, foam = 1.5}
-- surf all around adds up to a steady roar that hides the single wave: bores further off than this count less and less
local CLOSE = 4
-- values far above 1 are bent down, heavy seas get only a little louder
local HEADROOM = 5
-- the difference between wave and pause is stretched round a slow mean by this power
local CONTRAST = 1.5
local CONTRAST_SECONDS = 14
local SETTLE_SECONDS = 0.6
local SWING = 1.4
local BANDS = 6
local STATES = 22
-- upper corner of each band, 12 dB an octave
local CORNERS = {105, 320, 900, 2400, 6000, 10000}
-- power in each band at unit energy, and the power of the energy by which loud surf is darker
local BREAKING = {0.44, 0.56, 0.36, 0.085, 0.0044, 0.0008}
local BREAKING_SLOPE = {1.22, 1.2, 1.04, 0.86, 0.76, 0.72}
local RUSH = {0.006, 0.018, 0.04, 0.042, 0.004, 0.001}
local FOAM = {0, 0, 0.0007, 0.006, 0.0012, 0.0005}
-- how much more than the low end each band loses behind sand and dune
local SCREENING = {0.9, 1, 1, 1.5, 1.8, 1.9}
-- the surf far off
local BED = {0.00004, 0.00055, 0.00073, 0.00019, 0.000007, 0.0000015}
-- random gain of each band in dB: the slow swell of the texture and its fast roughness
local WANDER_DB = {2.6, 2.5, 2.3, 2.2, 2.2, 2.2}
local WANDER_TAU = {0.6, 0.5, 0.36, 0.25, 0.17, 0.12}
local ROUGH_DB = {0, 1, 1.5, 2, 2.4, 2.6}
local ROUGH_TAU = {0.05, 0.04, 0.022, 0.013, 0.008, 0.006}
-- the random walks of a direction: two a band, then these four
local GUST, FAR, CLUSTER, CLUSTER_SLOW, WALKS = 2 * BANDS, 2 * BANDS + 1, 2 * BANDS + 2, 2 * BANDS + 3, 2 * BANDS + 4
local WALK_TAU = {}

for i = 1, BANDS do
	WALK_TAU[i] = WANDER_TAU[i]
	WALK_TAU[BANDS + i] = ROUGH_TAU[i]
end

WALK_TAU[GUST + 1], WALK_TAU[FAR + 1], WALK_TAU[CLUSTER + 1], WALK_TAU[CLUSTER_SLOW + 1] = 0.9, 3.5, 0.1, 0.6
-- the whole beach breathes together a little, dB
local COMMON_DB = 1.5
-- power of the single bubbles at unit energy close by
local FOAM_GRAINS = 0.00007
local BREAKING_GRAINS = 0.0009
local TRICKLE_GRAINS = 0.00018
local SPRAY_GRAINS = 0.000008
-- the peak one grain at 4 kHz may come near: a lone tick far above the rest is a click, not water
local GRAIN_CEILING = 0.045
-- within this many metres water is heard as single bubbles
local GRAIN_REACH = 7

local function nearness(metres)
	local a = 1 + (metres / GRAIN_REACH) ^ 2
	return 1 / (a * a)
end

local FOAM_MARGIN = 1.2
local POP, GURGLE, TRICKLE, SPRAY, KINDS = 0, 1, 2, 3, 4
-- the ear's height over the water it hears, only to tilt the directions of what is close
local EAR_HEIGHT = 1.5
-- the head (Brown and Duda 1998)
local HEAD_SECONDS = 0.0875 / 343
local SHADOW_HZ = 2 * 343 / 0.0875 / TAU
local MID_HZ, HIGH_HZ = 750, 3200
local HISTORY, AHEAD = 80, 2
-- at level 1 the surf meets the levels swash was tuned to
local OUTPUT = 0.16
-- random numbers: xorshift32, and the normal distribution as a table of its 4096 quantiles
local random_state = 0x2f6b9d1

local function random_int()
	local s = random_state
	s = bxor(s, lshift(s, 13))
	s = bxor(s, rshift(s, 17))
	s = bxor(s, lshift(s, 5))
	random_state = s
	return s
end

local function random()
	local v = random_int()

	if v < 0 then v = v + 4294967296 end

	return v * 2.3283064365386963e-10
end

local function range(lo, hi)
	return lo + (hi - lo) * random()
end

local QUANTILES = doubles(4096)

do
	local x, area = -5, 0

	for i = 0, 4095 do
		local goal = (i + 0.5) / 4096

		while area < goal do
			area = area + 1e-3 * 0.3989422804014327 * exp(-0.5 * x * x)
			x = x + 1e-3
		end

		QUANTILES[i] = x
	end
end

local function normal()
	return QUANTILES[rshift(random_int(), 20)]
end

local function exponential()
	return -log(1 - random() * 0.999999)
end

-- mean reverting random walks of unit variance, one step a block
local walks = doubles(WALKS * SECTORS)
local walk_keep = doubles(WALKS * SECTORS)
local walk_kick = doubles(WALKS * SECTORS)

for i = 0, WALKS * SECTORS - 1 do
	walk_keep[i] = exp(-1 / (WALK_TAU[i % WALKS + 1] * BLOCK_RATE))
	walk_kick[i] = sqrt(1 - walk_keep[i] ^ 2)
end

local swing = 0
local swing_keep = exp(-1 / (0.75 * BLOCK_RATE))
local swing_kick = sqrt(1 - swing_keep ^ 2)
-- the ear
local pose = {
	x = 0,
	y = 1.7,
	z = 0,
	right_x = 1,
	right_z = 0,
	forward_x = 0,
	forward_y = 0,
	forward_z = -1,
	speed = 0,
	jumps = 0,
}

-- what the two ears make of a direction (x, y, z of cues, a unit vector from the head)
local function cues_for(cues)
	local lateral = clamp(cues.x * pose.right_x + cues.z * pose.right_z, -1, 1)
	local front = cues.x * pose.forward_x + cues.y * pose.forward_y + cues.z * pose.forward_z
	local right = math.acos(lateral)
	-- seconds by which the left ear lags
	cues.itd = HEAD_SECONDS * (lateral + math.pi / 2 - right)
	-- how much of the highs each ear keeps: 2 facing it, 0.1 deep in the head's shadow
	cues.shadow_r = 1.05 + 0.95 * cos(1.2 * right)
	cues.shadow_l = 1.05 + 0.95 * cos(1.2 * (math.pi - right))
	-- what is behind is duller
	cues.mid = 1 - 0.06 * front
	cues.high = 0.825 + 0.275 * front
end

local function shadow_gain(shadow, hz)
	local x = hz / SHADOW_HZ
	return sqrt((1 + shadow * shadow * x * x) / (1 + x * x))
end

local function tone_gain(mid, high, hz)
	local h = hz * hz / (hz * hz + HIGH_HZ * HIGH_HZ)
	local m = hz * hz / (hz * hz + MID_HZ * MID_HZ)
	return 1 + (mid - 1) * m + (high - mid) * h
end

local function new_cues()
	return {
		x = 0,
		y = 0,
		z = -1,
		itd = 0,
		shadow_l = 0.76,
		shadow_r = 0.76,
		mid = 1,
		high = 1,
	}
end

local K_MID, K_HIGH, K_SHADOW = lowpass_coef(MID_HZ), lowpass_coef(HIGH_HZ), lowpass_coef(SHADOW_HZ)

-- one block of one direction to both ears; everything glides over the block so that turning never clicks
local function spatialize(sp, input, out_l, out_r)
	local line = sp.line
	local step = 1 / BLOCK
	ffi.copy(line, line + BLOCK, HISTORY * 8)
	local mid, high, t1, t2 = sp.mid, sp.high, sp.t1, sp.t2
	local d_mid, d_high = (sp.mid_t - mid) * step, (sp.high_t - high) * step

	for n = 0, BLOCK - 1 do
		local x = input[n]
		t1 = t1 + K_MID * (x - t1)
		t2 = t2 + K_HIGH * (x - t2)
		line[HISTORY + n] = t1 + mid * (t2 - t1) + high * (x - t2)
		mid = mid + d_mid
		high = high + d_high
	end

	sp.mid, sp.high = sp.mid_t, sp.high_t
	sp.t1, sp.t2 = flush(t1), flush(t2)
	-- only the far ear is delayed. Where a source crosses the middle the lag goes through zero and the ears may swap
	local lag_end = sp.lag_t

	if sp.lag * lag_end < 0 then lag_end = 0 end

	local left_is_far = sp.lag + lag_end >= 0
	local near, far = out_l, out_r
	local sh_near, sh_far, sh_near_t, sh_far_t, p_near, p_far = sp.sh_l, sp.sh_r, sp.sh_l_t, sp.sh_r_t, sp.p_l, sp.p_r

	if left_is_far then
		near, far = out_r, out_l
		sh_near, sh_far, sh_near_t, sh_far_t, p_near, p_far = sp.sh_r, sp.sh_l, sp.sh_r_t, sp.sh_l_t, sp.p_r, sp.p_l
	end

	local d_near, d_far = (sh_near_t - sh_near) * step, (sh_far_t - sh_far) * step
	local at = HISTORY - AHEAD - abs(sp.lag)
	local d_at = 1 - (abs(lag_end) - abs(sp.lag)) * step
	local k = K_SHADOW

	for n = 0, BLOCK - 1 do
		local x = line[HISTORY - AHEAD + n]
		p_near = p_near + k * (x - p_near)
		near[n] = near[n] + p_near + sh_near * (x - p_near)
		sh_near = sh_near + d_near
		-- four point Hermite keeps the top octave while the lag moves
		local i = floor(at)
		local f = at - i
		local a, b, c, d = line[i - 1], line[i], line[i + 1], line[i + 2]
		local c1 = 0.5 * (c - a)
		local c3 = 1.5 * (b - c) + 0.5 * (d - a)
		local y = ((c3 * f + (a - b + c1 - c3)) * f + c1) * f + b
		p_far = p_far + k * (y - p_far)
		far[n] = far[n] + p_far + sh_far * (y - p_far)
		sh_far = sh_far + d_far
		at = at + d_at
	end

	sp.lag = lag_end
	sp.sh_l, sp.sh_r = sp.sh_l_t, sp.sh_r_t
	p_near, p_far = flush(p_near), flush(p_far)

	if left_is_far then
		sp.p_l, sp.p_r = p_far, p_near
	else
		sp.p_l, sp.p_r = p_near, p_far
	end
end

-- damped sines, what every bubble, drop and popping cell of foam is: each a two pole recursion written to both ears with
-- its own gain and delay
local RINGS = 320
local TAIL = 80
local ring_f = doubles(RINGS * 8)
local ring_i = ints(RINGS * 4)
local ring_left = doubles(BLOCK + TAIL)
local ring_right = doubles(BLOCK + TAIL)
local ring_count = 0
local ringing = false

-- start seconds from the next block's beginning, decay of the amplitude in 1/s, itd seconds the left ear lags, glide the
-- relative change of pitch a second
local function spawn_ring(start, hz, decay, gain_l, gain_r, itd, glide)
	local omega = TAU * hz / RATE
	local loudest = max(abs(gain_l), abs(gain_r))

	if omega > 2.9 or not (loudest > 2e-6) or ring_count >= RINGS then return end

	local r = ring_count
	ring_count = ring_count + 1
	local radius = exp(-decay / RATE)
	local a = r * 8
	-- the state just before its first sample, so that it starts where it crosses zero
	ring_f[a] = -sin(omega) / radius
	ring_f[a + 1] = -sin(2 * omega) / (radius * radius)
	ring_f[a + 2] = 2 * radius * cos(omega)
	ring_f[a + 3] = radius * radius
	ring_f[a + 4] = gain_l
	ring_f[a + 5] = gain_r
	ring_f[a + 6] = omega
	ring_f[a + 7] = glide == 0 and 1 or exp(glide * BLOCK / RATE)
	local b = r * 4
	local lag = clamp(floor(itd * RATE + 0.5), -TAIL, TAIL)
	ring_i[b] = max(0, floor(start * RATE + 0.5))
	-- until 96 dB below full scale or 60 dB below its own start, whichever comes later
	ring_i[b + 1] = math.ceil(log(max(loudest / 1.6e-5, 1000)) / decay * RATE)
	ring_i[b + 2] = lag > 0 and lag or 0
	ring_i[b + 3] = lag < 0 and -lag or 0
end

-- fills ring_left and ring_right, whose first BLOCK samples are this block; false when all is silent
local function render_rings()
	if ring_count == 0 and not ringing then return false end

	ffi.copy(ring_left, ring_left + BLOCK, TAIL * 8)
	ffi.copy(ring_right, ring_right + BLOCK, TAIL * 8)
	ffi.fill(ring_left + TAIL, BLOCK * 8)
	ffi.fill(ring_right + TAIL, BLOCK * 8)
	ringing = ring_count > 0
	local r = 0

	while r < ring_count do
		local b = r * 4
		local start = ring_i[b]

		if start >= BLOCK then
			ring_i[b] = start - BLOCK
			r = r + 1
		else
			local life = ring_i[b + 1]
			local stop = min(BLOCK, start + life)
			local a = r * 8
			local c1, c2, gl, gr = ring_f[a + 2], ring_f[a + 3], ring_f[a + 4], ring_f[a + 5]
			local dl, dr = ring_i[b + 2], ring_i[b + 3]
			local y1, y2 = ring_f[a], ring_f[a + 1]

			for n = start, stop - 1 do
				local y = c1 * y1 - c2 * y2
				y2 = y1
				y1 = y
				ring_left[n + dl] = ring_left[n + dl] + gl * y
				ring_right[n + dr] = ring_right[n + dr] + gr * y
			end

			if life <= stop - start then
				-- done: the last one takes its place
				ring_count = ring_count - 1
				local last = ring_count

				if r ~= last then
					ffi.copy(ring_f + a, ring_f + last * 8, 64)
					ffi.copy(ring_i + b, ring_i + last * 4, 16)
				end
			else
				ring_f[a] = flush(y1)
				ring_f[a + 1] = flush(y2)
				ring_i[b] = 0
				ring_i[b + 1] = life - (stop - start)
				local glide = ring_f[a + 7]

				if glide ~= 1 then
					local omega = min(2.9, ring_f[a + 6] * glide)
					ring_f[a + 6] = omega
					ring_f[a + 2] = 2 * sqrt(c2) * cos(omega)
				end

				r = r + 1
			end
		end
	end

	return true
end

-- the directions
local sectors = {}

for i = 0, SECTORS - 1 do
	local azimuth = i * math.pi / 4
	sectors[i + 1] = {
		index = i,
		azimuth = azimuth,
		seaward = 0.5,
		-- amplitudes (square roots of the energies), smoothed
		breaking = 0,
		rush = 0,
		foam = 0,
		distance = 20,
		reach = 20,
		breaking1 = 0,
		rush1 = 0,
		foam1 = 0,
		slow_breaking = 0,
		-- the peak of the last run up, falling as the water drains, and the backwash running off after it
		drained = 0,
		trickle = 0,
		-- how much the breaking has just risen
		rise = 0,
		surge_envelope = 0,
		surge_target = 0,
		surge_band = 2,
		surge_attack = 0.02,
		surge_release = 0.01,
		-- how far the bore lies off the middle of the direction
		lean = 0,
		x = cos(azimuth),
		z = sin(azimuth),
		target_breaking = 0,
		target_rush = 0,
		target_foam = 0,
		target_distance = 20,
		gains = doubles(BANDS),
		states = doubles(STATES),
		cues = new_cues(),
		-- what is left to wait for the next grain of each kind, in mean intervals
		wait = doubles(KINDS, 1, 1, 1, 1),
		spatial = {
			line = doubles(HISTORY + BLOCK),
			mid = 0,
			high = 0,
			lag = 0,
			sh_l = 0.76,
			sh_r = 0.76,
			mid_t = 0,
			high_t = 0,
			lag_t = 0,
			sh_l_t = 0.76,
			sh_r_t = 0.76,
			t1 = 0,
			t2 = 0,
			p_l = 0,
			p_r = 0,
		},
		silent = true,
	}
end

local sea_state = 0.4
local shore_distance = 10
local shore = 10
local common, bed, inland, lift = 0, 0, 1, 0
local mean, known, seen_jumps = 0, 0, -1
local UP, DOWN, SLOW, DRAIN = follow_coef(0.042, BLOCK_RATE),
follow_coef(0.12, BLOCK_RATE),
follow_coef(0.9, BLOCK_RATE),
follow_coef(2.2, BLOCK_RATE)
local SHORE_FOLLOW = follow_coef(0.4, BLOCK_RATE)
local DENSITY = sqrt(RATE / 48000)
local corners = doubles(BANDS)

for i = 1, BANDS do
	corners[i - 1] = lowpass_coef(CORNERS[i])
end

local mono = doubles(BLOCK)
local block_l = doubles(BLOCK)
local block_r = doubles(BLOCK)
local target = doubles(BANDS)
local rates = doubles(KINDS)
local levels = doubles(KINDS)
local grain_cues = new_cues()
local fed = false

function voice.Feed(heard, ear)
	local moved = abs(ear.x - pose.x) + abs(ear.y - pose.y) + abs(ear.z - pose.z)

	if moved > 4 or not fed then pose.jumps = pose.jumps + 1 end

	fed = true
	pose.x, pose.y, pose.z = ear.x, ear.y, ear.z
	pose.forward_x, pose.forward_y, pose.forward_z = ear.forward_x, ear.forward_y, ear.forward_z
	pose.right_x, pose.right_z = ear.right_x, ear.right_z
	pose.speed = min(ear.speed or 0, 8)
	sea_state = ear.sea or 0.4
	shore_distance = heard.shore
	-- only distances along the ground are known: from high above everything is further away
	local height = max(0, ear.y - 2.5) ^ 2

	for i = 1, SECTORS do
		local s = sectors[i]
		local from = heard[i]
		local flat = from.distance ^ 2
		local distance = sqrt(flat + height)
		local b = from.breaking / INPUT.breaking * (
				20 + flat
			) / (
				20 + flat + height
			) / (
				1 + (
					distance / CLOSE
				) ^ 2
			)
		local w = from.rush / INPUT.rush / (1 + height / 12)
		local f = from.foam / INPUT.foam / (1 + height / 8)
		-- amplitudes are smoother to follow than energies and are how loudness is heard
		s.target_breaking = sqrt(b / (1 + b / HEADROOM))
		s.target_rush = sqrt(w / (1 + w / HEADROOM))
		s.target_foam = sqrt(f / (1 + f / HEADROOM))
		s.target_distance = distance
		-- the surf far off is loudest out at sea
		s.seaward = 0.5 - 0.5 * (
				cos(s.azimuth) * heard.shoreward_x + sin(s.azimuth) * heard.shoreward_z
			)
	end
end

-- what arrives is late and uneven: two followers in a row make a curve without corners of it, quicker up than down
local function follow(s)
	local b = s.target_breaking
	s.breaking1 = s.breaking1 + (b - s.breaking1) * (b > s.breaking1 and UP or DOWN)
	s.breaking = s.breaking + (
			s.breaking1 - s.breaking
		) * (
			s.breaking1 > s.breaking and
			UP or
			DOWN
		)
	local w = s.target_rush
	s.rush1 = s.rush1 + (w - s.rush1) * (w > s.rush1 and UP or DOWN)
	s.rush = s.rush + (s.rush1 - s.rush) * (s.rush1 > s.rush and UP or DOWN)
	s.foam1 = s.foam1 + (s.target_foam - s.foam1) * DOWN
	s.foam = s.foam + (s.foam1 - s.foam) * DOWN
	s.distance = s.distance + (s.target_distance - s.distance) * DOWN
	s.slow_breaking = s.slow_breaking + (s.breaking - s.slow_breaking) * SLOW
	s.rise = max(0, s.breaking - s.slow_breaking)
	s.drained = s.rush > s.drained and s.rush or s.drained + (s.rush - s.drained) * DRAIN
	s.trickle = clamp(s.drained - 0.75 * s.rush - 0.6 * s.breaking, 0, 1)
end

-- how much waves are lifted and pauses lowered, from what the bores do against the last quarter of a minute
local function contrast()
	local total = 1e-4

	for i = 1, SECTORS do
		total = total + sectors[i].breaking ^ 2
	end

	local level = log(total)

	if pose.jumps ~= seen_jumps then
		seen_jumps = pose.jumps
		known = 0
	end

	known = known + 1 / BLOCK_RATE
	-- the followers arrive at a new place first, then its mean is learned
	local learned = known - SETTLE_SECONDS

	if learned <= 0 then
		mean = level
		lift = 0
		return
	end

	-- walking changes the mean itself, which is no wave
	local memory = min(0.5 + learned, CONTRAST_SECONDS / (1 + 0.8 * pose.speed))
	mean = mean + (level - mean) / (memory * BLOCK_RATE)
	lift = (CONTRAST - 1) * smoothstep(0, 6, learned) * clamp(level - mean, -SWING, SWING)
end

-- the bore lies between two directions most of the time: lean to the louder neighbour
local function aim(index)
	local s = sectors[index]
	local before = sectors[(index + SECTORS - 2) % SECTORS + 1].breaking ^ 2
	local after = sectors[index % SECTORS + 1].breaking ^ 2
	local lean = 0.32 * (after - before) / (before + after + s.breaking * s.breaking + 0.01)
	s.lean = s.lean + (lean - s.lean) * DOWN
	local azimuth = s.azimuth + s.lean
	s.x, s.z = cos(azimuth), sin(azimuth)
	local d = max(s.distance, EAR_HEIGHT)
	local slant = 1 / sqrt(d * d + EAR_HEIGHT * EAR_HEIGHT)
	local cues = s.cues
	cues.x = s.x * d * slant
	cues.y = -EAR_HEIGHT * slant
	cues.z = s.z * d * slant
	cues_for(cues)
	-- the air takes the highs on the way
	local sp = s.spatial
	sp.mid_t = cues.mid * db_to_gain(-0.02 * d)
	sp.high_t = cues.high * db_to_gain(-0.075 * d)
	local limit = HISTORY - AHEAD - 2
	sp.lag_t = clamp(cues.itd * RATE, -limit, limit)
	sp.sh_l_t, sp.sh_r_t = cues.shadow_l, cues.shadow_r
end

-- the gains of the bands for what the water does now; false when the direction is silent
local function shape(s, gain_surf, gain_foam)
	local walk = s.index * WALKS
	local near = nearness(s.reach)
	local loud = gain_surf * gain_surf
	local breaking = log(max(s.breaking * s.breaking, 1e-9)) + lift
	local rush = s.rush * s.rush * loud * exp(0.5 * lift)
	local foam = s.foam * s.foam * (1 - 0.7 * near) * gain_foam * gain_foam
	local screen = 2 * log(inland)
	local far = bed * (0.35 + 0.65 * s.seaward) * exp(0.5 * walks[walk + FAR])

	-- surges: the bore tumbles forward in random pulses of a tenth to half a second
	if s.surge_target > 0 then
		s.surge_envelope = s.surge_envelope + (s.surge_target - s.surge_envelope) * s.surge_attack

		if s.surge_envelope > 0.85 * s.surge_target then s.surge_target = 0 end
	else
		s.surge_envelope = s.surge_envelope - s.surge_envelope * s.surge_release

		if random() * BLOCK_RATE < 0.5 + 4 * s.breaking then
			s.surge_target = s.surge_envelope + 1.5 + 2.2 * exponential()
			s.surge_band = range(0.3, 4.2)
			s.surge_attack = follow_coef(range(0.02, 0.07), BLOCK_RATE)
			s.surge_release = follow_coef(range(0.07, 0.3), BLOCK_RATE)
		end
	end

	local gust = common + 1.5 * walks[walk + GUST]
	local loudest = 0

	for b = 0, BANDS - 1 do
		local rise = b == 0 and 2.2 * s.rise or b == 1 and 1.1 * s.rise or 0
		local close = loud * BREAKING[b + 1] * exp(BREAKING_SLOPE[b + 1] * breaking) * (
				1 + rise
			) + rush * RUSH[b + 1] + foam * FOAM[b + 1]
		local power = close * exp(SCREENING[b + 1] * screen) + far * BED[b + 1]
		local offset = b - s.surge_band
		local db = gust + WANDER_DB[b + 1] * walks[walk + b] + ROUGH_DB[b + 1] * walks[walk + BANDS + b] + s.surge_envelope * exp(-0.5 * offset * offset)
		target[b] = DENSITY * sqrt(power) * db_to_gain(min(db, 10))
		loudest = max(loudest, target[b], s.gains[b])
	end

	return loudest > 1e-7
end

-- neighbouring bands draw on two noises of their own: from one they would partly cancel where they cross whenever
-- their gains drift apart
local function noise(s)
	local gains, states = s.gains, s.states
	local step = 1 / BLOCK
	local k0, k1, k2, k3, k4, k5 = corners[0], corners[1], corners[2], corners[3], corners[4], corners[5]
	local g0, g2, g4 = gains[0], gains[2], gains[4]
	local d0, d2, d4 = (target[0] - g0) * step, (target[2] - g2) * step, (target[4] - g4) * step
	local seed = random_int()
	local a0, b0, a1, b1, a2, b2 = states[0], states[1], states[2], states[3], states[4], states[5]
	local a3, b3, a4, b4 = states[6], states[7], states[8], states[9]

	for n = 0, BLOCK - 1 do
		seed = tobit(seed * 1664525 + 1013904223)
		local u = seed * 4.656612873077393e-10
		-- cubed noise has rare large peaks, which is what spray sounds like; plain noise is static
		local w = u * u * u
		a0 = a0 + k0 * (u - a0)
		b0 = b0 + k0 * (a0 - b0)
		a1 = a1 + k1 * (u - a1)
		b1 = b1 + k1 * (a1 - b1)
		a2 = a2 + k2 * (u - a2)
		b2 = b2 + k2 * (a2 - b2)
		a3 = a3 + k3 * (w - a3)
		b3 = b3 + k3 * (a3 - b3)
		a4 = a4 + k4 * (w - a4)
		b4 = b4 + k4 * (a4 - b4)
		mono[n] = g0 * b0 + g2 * (b2 - b1) + g4 * (b4 - b3)
		g0 = g0 + d0
		g2 = g2 + d2
		g4 = g4 + d4
	end

	states[0], states[1], states[2], states[3], states[4], states[5] = a0, b0, a1, b1, a2, b2
	states[6], states[7], states[8], states[9] = a3, b3, a4, b4
	local g1, g3, g5 = gains[1], gains[3], gains[5]
	local d1, d3, d5 = (target[1] - g1) * step, (target[3] - g3) * step, (target[5] - g5) * step
	seed = random_int()
	a0, b0, a1, b1, a2, b2 = states[10], states[11], states[12], states[13], states[14], states[15]
	a3, b3, a4, b4 = states[16], states[17], states[18], states[19]
	local a5, b5 = states[20], states[21]

	for n = 0, BLOCK - 1 do
		seed = tobit(seed * 1664525 + 1013904223)
		local u = seed * 4.656612873077393e-10
		local w = u * u * u
		a0 = a0 + k0 * (u - a0)
		b0 = b0 + k0 * (a0 - b0)
		a1 = a1 + k1 * (u - a1)
		b1 = b1 + k1 * (a1 - b1)
		a2 = a2 + k2 * (w - a2)
		b2 = b2 + k2 * (a2 - b2)
		a3 = a3 + k3 * (w - a3)
		b3 = b3 + k3 * (a3 - b3)
		a4 = a4 + k4 * (w - a4)
		b4 = b4 + k4 * (a4 - b4)
		a5 = a5 + k5 * (w - a5)
		b5 = b5 + k5 * (a5 - b5)
		mono[n] = mono[n] + g1 * (b1 - b0) + g3 * (b3 - b2) + g5 * (b5 - b4)
		g1 = g1 + d1
		g3 = g3 + d3
		g5 = g5 + d5
	end

	states[10], states[11], states[12], states[13], states[14], states[15] = a0, b0, a1, b1, a2, b2
	states[16], states[17], states[18], states[19] = a3, b3, a4, b4
	states[20], states[21] = a5, b5

	for i = 0, STATES - 1 do
		states[i] = flush(states[i])
	end

	for i = 0, BANDS - 1 do
		gains[i] = target[i]
	end
end

local function grain(s, kind)
	local cues = grain_cues
	local level = levels[kind]
	local spread = 0.9
	local hz, decay, glide = 0, 0, 0

	if kind == POP then
		hz = clamp(4700 * exp(0.5 * normal()), 1500, 14000)
		-- it dies away as a bubble of its pitch does (van den Doel 2005), a little slower
		decay = (16 + 0.0399 * hz + 0.001223 * hz * sqrt(hz)) * 1.5
		level = level * sqrt(4700 / hz)
		spread = 0.8
	elseif kind == GURGLE then
		hz = clamp(900 * exp(0.6 * normal()), 240, 5000)
		decay = 16 + 0.0399 * hz + 0.001223 * hz * sqrt(hz)
		level = level * sqrt(900 / hz)
		spread = 1

		if random() < 0.3 then glide = range(0.3, 1.8) end
	elseif kind == TRICKLE then
		hz = clamp(980 * exp(0.52 * normal()), 330, 3600)
		decay = 16 + 0.0399 * hz + 0.001223 * hz * sqrt(hz)
		glide = range(0.6, 5)
	else
		-- thrown drops tick with hardly any pitch
		hz = range(1800, 8500)
		decay = 0.4 * hz
		spread = 0.6
	end

	local turn = range(-0.42, 0.42)
	local d = max(0.6, (kind == GURGLE and s.distance or s.reach) * range(0.6, 1.5))
	local slant = 1 / sqrt(d * d + EAR_HEIGHT * EAR_HEIGHT)
	local x = s.x - s.z * turn
	local z = s.z + s.x * turn
	local flat = d * slant / sqrt(x * x + z * z)
	cues.x = x * flat
	cues.y = -EAR_HEIGHT * slant
	cues.z = z * flat
	cues_for(cues)
	-- a ring of peak A and decay d carries the energy A^2 / 4d. Sizes spread log normally, the energy kept
	local wish = level * sqrt(4 * decay) * exp(spread * normal() - spread * spread)
	-- above 4 kHz the surf itself is thin, so the ceiling falls twice as fast there
	local excess = wish * wish * hz * max(1, hz / 4000) / (GRAIN_CEILING * GRAIN_CEILING * 4000)
	local amp = wish / sqrt(1 + excess) * tone_gain(cues.mid * db_to_gain(-0.02 * d), cues.high * db_to_gain(-0.075 * d), hz)
	spawn_ring(
		random() * BLOCK / RATE,
		hz,
		decay,
		amp * shadow_gain(cues.shadow_l, hz),
		amp * shadow_gain(cues.shadow_r, hz),
		cues.itd,
		glide
	)
end

-- the single bubbles of a direction for this block
local function grains(s, gain_foam)
	local near = nearness(s.reach)

	if near < 0.04 then return end

	local gain = gain_foam * inland
	-- bubbles come in gusts and gurgles, not evenly; both factors average to one
	local walk = s.index * WALKS
	local gusts = min(6, exp(0.85 * walks[walk + CLUSTER] + 0.5 * walks[walk + CLUSTER_SLOW] - 0.486))
	local foam, breaking, rush = s.foam * s.foam, s.breaking * s.breaking, s.rush * s.rush
	-- close by few loud pops are heard, further off many quiet ones
	local crowd = 1 + (s.reach / 2.5) ^ 2
	rates[POP] = min(1500, 120 + 900 * foam * crowd) * min(1, foam * 40)
	rates[GURGLE] = breaking > 1e-3 and 30 + 380 * breaking or 0
	rates[TRICKLE] = s.trickle > 0.01 and 10 + 110 * s.trickle or 0
	rates[SPRAY] = rush > 1e-3 and 4 + 46 * rush or 0
	levels[POP] = FOAM_GRAINS * foam * near
	levels[GURGLE] = BREAKING_GRAINS * breaking * nearness(s.distance)
	levels[TRICKLE] = TRICKLE_GRAINS * s.trickle * near
	levels[SPRAY] = SPRAY_GRAINS * rush * near

	for kind = 0, KINDS - 1 do
		local rate = rates[kind]

		if rate >= 1e-3 then
			-- the level of one grain of a train of them
			levels[kind] = gain * sqrt(levels[kind] / rate)
			s.wait[kind] = s.wait[kind] - rate * gusts / BLOCK_RATE

			while s.wait[kind] <= 0 do
				s.wait[kind] = s.wait[kind] + exponential()
				grain(s, kind)
			end
		end
	end
end

-- one block into block_l and block_r
local function render_block()
	ffi.fill(block_l, BLOCK * 8)
	ffi.fill(block_r, BLOCK * 8)
	shore = shore + (shore_distance - shore) * SHORE_FOLLOW
	-- soft sand and the dune's crest swallow sound on the way inland, far more than the distance alone
	local ashore = max(0, shore - 3) * smoothstep(1.2, 1.9, pose.y)
	inland = db_to_gain(-24 * (1 - exp(-ashore / 30)))
	local open = 1 / (1 + max(0, shore) / 35)
	bed = (0.25 + 0.95 * min(1.2, sea_state)) * open * open * sqrt(open)
	swing = swing * swing_keep + swing_kick * normal()

	for i = 0, WALKS * SECTORS - 1 do
		walks[i] = walks[i] * walk_keep[i] + walk_kick[i] * normal()
	end

	common = COMMON_DB * swing
	local beyond = max(0, pose.y - 2.5)
	local margin = abs(shore) + FOAM_MARGIN
	local reach = sqrt(margin * margin + beyond * beyond)

	for i = 1, SECTORS do
		follow(sectors[i])
	end

	contrast()

	for i = 1, SECTORS do
		local s = sectors[i]
		s.reach = min(s.distance, reach)
		aim(i)

		if shape(s, 1, 1) then
			grains(s, 1)
			noise(s)
			spatialize(s.spatial, mono, block_l, block_r)
			s.silent = false
		elseif not s.silent then
			-- its filters ring out once
			ffi.fill(mono, BLOCK * 8)
			spatialize(s.spatial, mono, block_l, block_r)
			s.silent = true
		end
	end

	if render_rings() then
		for n = 0, BLOCK - 1 do
			block_l[n] = block_l[n] + ring_left[n]
			block_r[n] = block_r[n] + ring_right[n]
		end
	end
end

-- what is left of the last block
local left_over = 0
local spent, made = 0, 0

function voice.Render(out, from, count, gain)
	local clock = system.GetTime()
	gain = OUTPUT * (gain or 1)
	local at = from

	while count > 0 do
		if left_over == 0 then
			render_block()
			left_over = BLOCK
		end

		local take = min(count, left_over)
		local first = BLOCK - left_over

		for n = 0, take - 1 do
			out[(at + n) * 2] = block_l[first + n] * gain
			out[(at + n) * 2 + 1] = block_r[first + n] * gain
		end

		at = at + take
		count = count - take
		left_over = left_over - take
	end

	spent = spent + system.GetTime() - clock
	made = made + (at - from) / RATE
end

function voice.GetCost()
	local s, m = spent, made
	spent, made = 0, 0
	return s, m
end

function voice.GetRingCount()
	return ring_count
end

return voice
