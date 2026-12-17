if not CLIENT or not AUDIO then return end

-- the sea's own noise as heard with the head under water: a low rumble of the swell and distant surf (the sea's ambient
-- noise falls ~5 dB per octave above a few hundred hertz and the submerged ear loses ~6 dB per octave on top of that, so
-- what is left is bass), swelling with each passing wave and surging irregularly.
-- Generated continuously as a non-spatial stream: it is already shaped as the ear hears it, so it skips the mixer's underwater
-- hearing stage, and a loop of frozen noise would be heard repeating.
local audio = import("goluwa/audio.lua")
local event = import("goluwa/event.lua")
local pvars = import("goluwa/cli/pvars.lua")
local SAMPLE_RATE = 24000
local BUFFER_SECONDS = 0.08
local RUMBLE_LEVEL = 0.08
local RUMBLE_CUTOFF = 55
local RUMBLE_DRIFT = 25
local RUMBLE_COMMON = 0.85
local SWELL_PERIOD = 7.5
local SWELL_DEPTH = 0.35
local SURGE_INTERVAL = {2.5, 6}
local SURGE_ATTACK = 0.4
local SURGE_DECAY = 1.8
local SEA_STATE_MIN = 0.5
local SEA_STATE_WIND = 12
local FADE = 0.15
local PARAMETER_SMOOTHING = 0.05
local RMS_NORM = 3.5
pvars.StartGroup("Engine", "Audio", {prefix = "audio_"})
local volume = pvars.Setup2{
	key = "audio_underwater_rumble",
	default = 1,
	min = 0,
	friendly = "underwater rumble",
	help = "level of the sea's rumble heard with your head under water, 0 turns it off",
}
pvars.EndGroup()
local parameter_k = 1 - math.exp(-1 / (PARAMETER_SMOOTHING * SAMPLE_RATE))
local fade_k = 1 - math.exp(-1 / (FADE * SAMPLE_RATE))
local swell_step = 2 * math.pi / (SWELL_PERIOD * SAMPLE_RATE)
local attack_k = 1 - math.exp(-1 / (SURGE_ATTACK * SAMPLE_RATE))
local decay_k = 1 - math.exp(-1 / (SURGE_DECAY * SAMPLE_RATE))
local state = {
	seed = 11,
	amount = 0,
	target_amount = 0,
	rumble = 0,
	target_rumble = 0,
	common_a = 0,
	common_b = 0,
	swell = 0,
	surge = 0,
	surging = 0,
	until_surge = SAMPLE_RATE,
	drift = 0,
	drift_target = 0,
	until_drift = 0,
}
local ears = {}

for i = 1, 2 do
	ears[i] = {low_a = 0, low_b = 0}
end

local function random(seed)
	seed = (seed * 16807) % 2147483647
	return seed, seed / 1073741823.5 - 1
end

local function fill(data, from, count)
	local s = state

	if s.amount < 0.0001 and s.target_amount == 0 then
		s.amount = 0

		for i = from * 2, (from + count) * 2 - 1 do
			data[i] = 0
		end

		return
	end

	local seed, white = s.seed

	for i = from, from + count - 1 do
		s.amount = s.amount + (s.target_amount - s.amount) * fade_k
		s.rumble = s.rumble + (s.target_rumble - s.rumble) * parameter_k
		-- the rumble's colour wanders slowly, like the swell's pressure does
		s.until_drift = s.until_drift - 1

		if s.until_drift <= 0 then
			seed, white = random(seed)
			s.drift_target = white * RUMBLE_DRIFT
			s.until_drift = SAMPLE_RATE * 1.5
		end

		s.drift = s.drift + (s.drift_target - s.drift) * (1 / SAMPLE_RATE)
		local cutoff = RUMBLE_CUTOFF + s.drift
		local k = 1 - math.exp(-2 * math.pi * cutoff / SAMPLE_RATE)
		local norm = RMS_NORM / math.sqrt(k)
		-- each passing wave lifts the noise, and now and then a bigger one surges
		s.swell = s.swell + swell_step

		if s.swell > 2 * math.pi then s.swell = s.swell - 2 * math.pi end

		s.until_surge = s.until_surge - 1

		if s.until_surge <= 0 then
			seed, white = random(seed)
			s.surging = 0.5 + 0.5 * math.abs(white)
			seed, white = random(seed)
			s.until_surge = SAMPLE_RATE * (
					SURGE_INTERVAL[1] + (
						SURGE_INTERVAL[2] - SURGE_INTERVAL[1]
					) * (
						white * 0.5 + 0.5
					)
				)
		end

		if s.surge < s.surging then
			s.surge = s.surge + (s.surging - s.surge) * attack_k

			if s.surging - s.surge < 0.01 then s.surging = 0 end
		else
			s.surge = s.surge + (s.surging - s.surge) * decay_k
		end

		local swell = 1 + SWELL_DEPTH * math.sin(s.swell)
		seed, white = random(seed)
		s.common_a = s.common_a + (white - s.common_a) * k
		s.common_b = s.common_b + (s.common_a - s.common_b) * k
		local common = s.common_b * norm

		for c = 1, 2 do
			local ear = ears[c]
			seed, white = random(seed)
			ear.low_a = ear.low_a + (white - ear.low_a) * k
			ear.low_b = ear.low_b + (ear.low_a - ear.low_b) * k
			local rumble = (
					RUMBLE_COMMON * common + (
						1 - RUMBLE_COMMON
					) * ear.low_b * norm
				) * RUMBLE_LEVEL * swell * (
					1 + 0.3 * s.surge
				)
			data[i * 2 + c - 1] = rumble * s.rumble * s.amount
		end
	end

	s.seed = seed
end

local sound

event.AddListener("Update", "underwater_rumble", function()
	if not audio.initialized then return end

	local level = volume:Get()
	local submerged = audio.IsListenerSubmerged() and level > 0

	if not sound then
		if not submerged then return end

		sound = audio.CreateStream(fill, BUFFER_SECONDS, SAMPLE_RATE, 2)
		sound:SetSpatial(false)
		sound:Play()
	end

	if not submerged then
		state.target_amount = 0
		return
	end

	-- the sea is louder the rougher it is, and the wind raises the sea
	local wind = audio.wind and audio.wind:GetLength() or 0
	local sea_state = SEA_STATE_MIN + (1 - SEA_STATE_MIN) * math.min(wind / SEA_STATE_WIND, 1)
	state.target_amount = level
	state.target_rumble = sea_state
end)
