local T = import("test/environment.lua")
local ffi = require("ffi")
local audio = import("goluwa/audio.lua")
local event = import("goluwa/event.lua")
local Vec3 = import("goluwa/structs/vec3.lua")

local function new_test_source(sample_count, channels, sample_rate)
	sample_count = sample_count or 8
	channels = channels or 2
	sample_rate = sample_rate or 8
	local data = ffi.new("float[?]", sample_count * channels)

	for i = 0, (sample_count * channels) - 1 do
		data[i] = ((i % channels) + 1) / 10
	end

	local source = audio.CreateSource{
		data = data,
		samples = sample_count,
		channels = channels,
		sample_rate = sample_rate,
	}
	return source, data
end

local function sync_audio_state(dt)
	event.Call("Update", dt or 0)
end

local function assert_close(actual, expected, epsilon)
	epsilon = epsilon or 0.0001
	T(math.abs(actual - expected) <= epsilon)["=="](true)
end

T.Test("audio compatibility API", function()
	audio.StopAll()
	audio.listener_motion = {}
	audio.SetDistanceModel("linear")
	audio.SetListenerPosition(Vec3(1, 2, 3))
	audio.SetListenerOrientation(Vec3(0, 0, -1), Vec3(0, 1, 0))
	audio.SetListenerGain(0.25)
	T(audio.GetDistanceModel())["=="]("linear")
	T(audio.GetListenerPosition().x)["=="](1)
	T(audio.GetListenerPosition().y)["=="](2)
	T(audio.GetListenerPosition().z)["=="](3)
	local orientation_forward, orientation_up = audio.GetListenerOrientation()
	T(orientation_forward.x)["=="](0)
	T(orientation_forward.y)["=="](0)
	T(orientation_forward.z)["=="](-1)
	T(orientation_up.x)["=="](0)
	T(orientation_up.y)["=="](1)
	T(orientation_up.z)["=="](0)
	assert_close(audio.GetListenerGain(), 0.25)
	local source = new_test_source(16, 2, 8)
	T(source:IsReady())["=="](true)
	T(source:GetSampleCount())["=="](16)
	T(source:GetDuration())["=="](2)
	T(source:IsPlaying())["=="](false)
	T(source:IsStopped())["=="](true)
	local slot = source:Play()
	T(slot)["~="](nil)
	T(source:IsPlaying())["=="](true)
	T(source:IsPaused())["=="](false)
	T(source:IsStopped())["=="](false)
	source:Pause()
	T(source:IsPaused())["=="](true)
	T(source:IsPlaying())["=="](false)
	local resumed_slot = source:Resume()
	T(resumed_slot)["=="](slot)
	T(source:IsPaused())["=="](false)
	T(source:IsPlaying())["=="](true)
	source:Seek(0.5)
	T(source:Tell())["=="](0.5)
	T(source:Tell("samples"))["=="](4)
	source:Seek(6, "samples")
	T(source:Tell())["=="](0.75)
	T(source:Tell("samples"))["=="](6)
	source:Rewind()
	T(source:Tell())["=="](0)
	source:Stop()
	T(source:IsPlaying())["=="](false)
	T(source:IsPaused())["=="](false)
	T(source:IsStopped())["=="](true)
	T(source:Tell())["=="](0)
	local property_source = new_test_source(8, 1, 4)
	property_source:SetGain(0.5)
	property_source:SetPitch(1.5)
	property_source:SetLooping(true)
	property_source:SetChannel(3)
	property_source:SetPosition(Vec3(10, 20, 30))
	property_source:SetDirection(Vec3(-1, 0, 1))
	property_source:SetReferenceDistance(12)
	property_source:SetMaxDistance(48)
	property_source:SetRolloffFactor(0.75)
	T(property_source:GetGain())["=="](0.5)
	T(property_source:GetPitch())["=="](1.5)
	T(property_source:GetLooping())["=="](true)
	T(property_source:GetChannel())["=="](3)
	T(property_source:GetPosition().x)["=="](10)
	T(property_source:GetPosition().y)["=="](20)
	T(property_source:GetPosition().z)["=="](30)
	T(property_source:GetDirection().x)["=="](-1)
	T(property_source:GetDirection().y)["=="](0)
	T(property_source:GetDirection().z)["=="](1)
	T(property_source:GetReferenceDistance())["=="](12)
	T(property_source:GetMaxDistance())["=="](48)
	T(property_source:GetRolloffFactor())["=="](0.75)
	T(property_source:GetChannels())["=="](1)
	audio.SetDistanceModel("inverse")
	audio.SetListenerPosition(Vec3(0, 0, 0))
	audio.SetListenerOrientation(Vec3(0, 0, -1), Vec3(0, 1, 0))
	property_source:SetReferenceDistance(1)
	property_source:SetMaxDistance(100)
	property_source:SetRolloffFactor(1)
	property_source:SetPosition(Vec3(10, 0, 0))
	local right_mix = audio.ComputePaths(property_source)
	assert_close(right_mix.attenuation, 0.1)
	T(right_mix.side > 0.99)["=="](true)
	T(right_mix.ear_gain[5] > right_mix.ear_gain[2])["=="](true)
	T(right_mix.ear_delay[1] > right_mix.ear_delay[2])["=="](true)
	property_source:SetPosition(Vec3(-10, 0, 0))
	local left_mix = audio.ComputePaths(property_source)
	T(left_mix.side < -0.99)["=="](true)
	T(left_mix.ear_gain[2] > left_mix.ear_gain[5])["=="](true)
	property_source:SetPosition(Vec3(0, 0, -4))
	local center_mix = audio.ComputePaths(property_source)
	assert_close(center_mix.side, 0)
	assert_close(center_mix.ear_gain[2], center_mix.ear_gain[5])
	assert_close(center_mix.ear_delay[1], center_mix.ear_delay[2])
	assert_close(
		center_mix.ear_delay[1],
		math.sqrt(16 + (audio.ear_distance / 2) ^ 2) / audio.GetSpeedOfSound(),
		0.000001
	)
	audio.SetDistanceModel("linear")
	property_source:SetReferenceDistance(1)
	property_source:SetMaxDistance(5)
	property_source:SetRolloffFactor(1)
	property_source:SetPosition(Vec3(3, 0, 0))
	local linear_mix = audio.ComputePaths(property_source)
	assert_close(linear_mix.attenuation, 0.5)
	property_source:SetPosition(Vec3(0, 0, 0))
	property_source:SetDirection(Vec3(0, 0, -1))
	property_source:SetCone(60, 120, 0.25)
	audio.SetListenerPosition(Vec3(0, 0, -10))
	local front_cone_mix = audio.ComputePaths(property_source)
	assert_close(front_cone_mix.cone_gain, 1)
	audio.SetListenerPosition(Vec3(0, 0, 10))
	local rear_cone_mix = audio.ComputePaths(property_source)
	assert_close(rear_cone_mix.cone_gain, 0.25)
	audio.SetListenerPosition(Vec3(10, 0, -10))
	local mid_cone_mix = audio.ComputePaths(property_source)
	assert_close(mid_cone_mix.cone_gain, 0.625)

	local function playback_rate(paths)
		return 1 - (paths.ear_rate[1] + paths.ear_rate[2]) / 2
	end

	audio.SetSpeedOfSound(100)
	audio.SetDopplerFactor(1)
	audio.SetListenerPosition(Vec3(10, 0, 0))
	audio.listener_motion = {velocity = Vec3(0, 0, 0)}
	property_source:SetPosition(Vec3(0, 0, 0))
	property_source.audio_motion = {velocity = Vec3(10, 0, 0)}
	assert_close(playback_rate(audio.ComputePaths(property_source)), 100 / 90)
	property_source.audio_motion = {velocity = Vec3(-10, 0, 0)}
	assert_close(playback_rate(audio.ComputePaths(property_source)), 100 / 110)
	property_source.audio_motion = {velocity = Vec3(0, 0, 0)}
	audio.listener_motion = {velocity = Vec3(-10, 0, 0)}
	assert_close(playback_rate(audio.ComputePaths(property_source)), 110 / 100)
	audio.listener_motion = {}
	property_source.audio_motion = nil
	audio.SetSpeedOfSound(343.3)
	audio.SetDopplerFactor(1)
	property_source:SetCone(360, 360, 0)
	local source_a = new_test_source(8, 2, 8)
	local source_b = new_test_source(8, 2, 8)
	T(source_a:Play())["~="](nil)
	T(source_b:Play())["~="](nil)
	T(source_a:IsPlaying())["=="](true)
	T(source_b:IsPlaying())["=="](true)
	audio.StopAll()
	sync_audio_state()
	T(source_a:IsPlaying())["=="](false)
	T(source_b:IsPlaying())["=="](false)
	T(source_a:IsStopped())["=="](true)
	T(source_b:IsStopped())["=="](true)
	T(source_a:Tell())["=="](0)
	T(source_b:Tell())["=="](0)
	audio.StopAll()
	local released_source = new_test_source(8, 2, 8)
	local slot = released_source:Play()
	T(slot)["~="](nil)
	audio.state.slots[slot].playback_pos = 3
	audio.state.slots[slot].active = false
	sync_audio_state()
	T(released_source:IsPlaying())["=="](false)
	T(released_source:IsPaused())["=="](false)
	T(released_source:IsStopped())["=="](true)
	T(released_source:Tell("samples"))["=="](3)
	T(released_source.slot)["=="](nil)
end)

T.Test("a normalized sound plays at the reference loudness", function()
	local dsp = import("goluwa/audio/dsp.lua")
	local sample_rate = 48000
	local data = ffi.new("float[?]", sample_rate * 2)

	for i = 0, sample_rate - 1 do
		data[i * 2] = math.sin(2 * math.pi * 997 * i / sample_rate)
		data[i * 2 + 1] = 0
	end

	assert_close(dsp.MeasureLoudness(data, sample_rate, 2, sample_rate), -3.01, 0.05)

	for i = 0, sample_rate - 1 do
		data[i * 2] = data[i * 2] * 0.1
	end

	local source = audio.CreateSource{data = data, samples = sample_rate, channels = 2, sample_rate = sample_rate}
	source:SetVolume(0.5)
	assert_close(source:GetMixVolume(), 0.5)
	source:SetNormalized(true)
	assert_close(source:GetLoudness(), -23.01, 0.05)
	assert_close(
		20 * math.log10(source:GetMixVolume() / 0.5),
		audio.reference_loudness + 23.01,
		0.05
	)
	T(source:Play())["~="](nil)
	sync_audio_state()
	assert_close(audio.state.slots[source.slot].volume, source:GetMixVolume())
	audio.StopAll()
end)

T.Test("a sound that finds every voice busy takes the quietest one-shot's", function()
	audio.StopAll()
	audio.SetDistanceModel("inverse")
	audio.SetListenerPosition(Vec3(0, 0, 0))
	local far = {}

	for i = 1, audio.SLOT_COUNT do
		local source = new_test_source(64, 1, 8)
		source:SetPosition(Vec3(40 + i, 0, 0))
		T(source:Play())["~="](nil)
		far[i] = source
	end

	T(audio.GetFreeSlot())["=="](nil)
	local farther = new_test_source(64, 1, 8)
	farther:SetPosition(Vec3(500, 0, 0))
	T(farther:Play())["=="](nil)
	local near = new_test_source(64, 1, 8)
	near:SetPosition(Vec3(1, 0, 0))
	T(near:Play())["~="](nil)
	T(far[audio.SLOT_COUNT]:IsPlaying())["=="](false)

	for i = 1, audio.SLOT_COUNT - 1 do
		T(far[i]:IsPlaying())["=="](true)
	end

	audio.StopAll()
end)

T.Test("a looping sound goes back to where its loop starts", function()
	local mix = import("goluwa/audio/mix.lua")
	audio.StopAll()
	local source = new_test_source(100, 1, 48000)
	source.loop_start = 60
	source:SetLooping(true)
	T(source:Play())["~="](nil)
	sync_audio_state()
	local slot = audio.state.slots[source.slot]
	T(slot.loop_start)["=="](60)
	local mixer = mix.CreateMixer(audio.state, 48000, 256)
	local out = ffi.new("float[?]", 512)
	mix.MixOutputBuffer(mixer, out, 300)
	-- 100 frames to the end, then 50 more around a loop of 40
	assert_close(slot.playback_pos, 70, 0.01)
	audio.StopAll()
end)

T.Test("a sound that does not mix to finite numbers is stopped and the mixer goes on", function()
	local mix = import("goluwa/audio/mix.lua")
	audio.StopAll()
	audio.listener_motion = {}
	audio.SetListenerPosition(Vec3(0, 0, 0))
	audio.UpdateListenerMotion(audio.clock())
	audio.UpdateCueGroups()
	local mixer = mix.CreateMixer(audio.state, 44100, 512)
	local out = ffi.new("float[?]", 1024)

	local function render(blocks)
		local peak = 0

		for _ = 1, blocks do
			mix.MixOutputBuffer(mixer, out, 1024)

			for i = 0, 1023 do
				T(out[i] - out[i])["=="](0)
				peak = math.max(peak, math.abs(out[i]))
			end
		end

		return peak
	end

	local good = new_test_source(44100, 1, 44100)
	good:Play()
	T(render(10))[">"](0)
	local bad = new_test_source(44100, 1, 44100)
	bad:SetPosition(Vec3(1, 0, 0))
	T(bad:Play())["~="](nil)
	audio.state.slots[bad.slot].volume = math.huge
	render(1)
	sync_audio_state()
	T(good:IsPlaying())["=="](true)
	T(bad:IsPlaying())["=="](false)
	T(event.IsListenerActive("Update", "audio_sync"))["=="](true)
	T(render(10))[">"](0)
	audio.StopAll()
end)

T.Test("a single NaN position or volume does not reach the listener or the mixer", function()
	audio.StopAll()
	audio.listener_motion = {}
	audio.SetListenerPosition(Vec3(0, 0, 0))
	sync_audio_state()
	audio.SetListenerPosition(Vec3(0 / 0, 0, 0))
	T(audio.GetListenerPosition().x)["=="](0)
	local source = new_test_source(44100, 1, 44100)
	source:SetVolume(math.huge)
	T(source:Play())["=="](nil)
	source:SetVolume(1)
	T(source:Play())["~="](nil)
	source:SetPosition(Vec3(0 / 0, 0, 0))
	sync_audio_state()
	T(source:IsPlaying())["=="](false)
	T(event.IsListenerActive("Update", "audio_sync"))["=="](true)
	audio.StopAll()
end)

T.Test("an error in the mixer is shown on the main thread and the sounds go on", function()
	local mix = import("goluwa/audio/mix.lua")
	audio.StopAll()
	audio.listener_motion = {}
	audio.SetListenerPosition(Vec3(0, 0, 0))
	sync_audio_state()
	local mixer = mix.CreateMixer(audio.state, 44100, 512)
	local out = ffi.new("float[?]", 1024)
	local source = new_test_source(44100, 1, 44100)
	source:Play()

	local function render(blocks)
		local peak = 0

		for _ = 1, blocks do
			mix.MixOutputBufferProtected(mixer, out, 1024)

			for i = 0, 1023 do
				peak = math.max(peak, math.abs(out[i]))
			end
		end

		return peak
	end

	T(render(10))[">"](0)
	local errors = audio.state.debug_mix_errors
	mixer.voices = nil
	T(render(1))["=="](0)
	T(audio.state.debug_mix_errors)["=="](errors + 1)
	T(render(10))[">"](0)
	local threads = import("goluwa/bindings/threads.lua")
	local raise, shown = threads.RaiseError

	function threads.RaiseError(message)
		shown = message
	end

	sync_audio_state()
	threads.RaiseError = raise
	T(shown ~= nil and shown:find("mix.lua", 1, true) ~= nil)["=="](true)
	T(source:IsPlaying())["=="](true)
	audio.StopAll()
end)
