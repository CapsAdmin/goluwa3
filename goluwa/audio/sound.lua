local ffi = require("ffi")
local objects = import("goluwa/objects/objects.lua")
local codec = import("goluwa/codec.lua")
local resource = import("goluwa/resource.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local dsp = import("goluwa/audio/dsp.lua")
local module = {}
local MAX_LOUDNESS_GAIN = 10 ^ (30 / 20)

function module.Attach(audio)
	local clamp = math.clamp

	local function update_loudness_gain(sound)
		sound.LoudnessGain = sound:IsNormalized() and
			sound:GetBuffer() and
			math.min(10 ^ ((audio.reference_loudness - sound:GetLoudness()) / 20), MAX_LOUDNESS_GAIN) or
			1
	end

	local function configure_sound_buffer(sound, data, buffer_length, channels, sample_rate, decoded)
		if not data then return false end

		-- decodes that ran on a worker hand over their samples as a byte pointer
		sound:SetBuffer(ffi.cast("float *", data))
		sound.decoded = decoded
		-- the frame a looping sound goes back to when it reaches its end
		sound.loop_start = decoded and tonumber(decoded.loop_start) or 0
		sound:SetBufferLength(tonumber(buffer_length) or 0)
		sound:SetChannels(tonumber(channels) or 2)
		sound:SetSampleRate(tonumber(sample_rate) or 44100)
		sound.buffer_ref = data
		sound.Loudness = nil
		update_loudness_gain(sound)
		sound:MakeReady()
		return true
	end

	local function extract_sound_config(var)
		if not var then return end

		if type(var) == "cdata" then
			return {data = var, buffer_length = 0, channels = 2, sample_rate = 44100}
		end

		if type(var) ~= "table" then return end

		if var.data and var.samples then
			return {
				data = var.data,
				buffer_length = var.samples,
				channels = var.channels,
				sample_rate = var.sample_rate,
			}
		end

		if var.decoded_data then
			local info = var.info or {}
			return {
				data = var.decoded_data,
				buffer_length = var.length or var.sample_count or info.length or 0,
				channels = info.channels or var.channels,
				sample_rate = info.samplerate or info.sample_rate or var.sample_rate,
			}
		end

		if var.getPointer and var.getSampleCount then
			return {
				data = var:getPointer(),
				buffer_length = var:getSampleCount(),
				channels = var.getChannels and var:getChannels() or 2,
				sample_rate = var.getSampleRate and var:getSampleRate() or 44100,
				buffer = var.buffer,
			}
		end

		if var.GetData then
			return {
				data = var:GetData(),
				buffer_length = var.GetLength and var:GetLength() or 0,
				channels = var.GetChannels and var:GetChannels() or 2,
				sample_rate = var.GetSampleRate and var:GetSampleRate() or 44100,
				buffer = var,
			}
		end
	end

	local function get_loop_start(sound)
		local start = sound.loop_start or 0

		if start < 0 or start >= sound:GetBufferLength() then return 0 end

		return start
	end

	local function sync_active_sound_state(sound)
		if sound.slot == nil then return end

		local state = audio.state.slots[sound.slot]
		state.volume = sound:GetMixVolume()
		state.pitch = sound:GetPitch()
		state.looping = sound:IsLooping()
		state.loop_start = get_loop_start(sound)
		state.paused = sound:IsPaused()
		state.underwater_filter = state.spatial or sound:IsWorldSound()
	end

	local function clear_sound_slot(sound, reset_position, hard)
		if not sound or sound.slot == nil then return end

		local slot = sound.slot
		local state = audio.state.slots[slot]

		if hard then
			state.draining = false
			state.start_serial = state.start_serial + 1
		else
			state.draining = state.draining or (state.active and state.spatial)
		end

		state.active = false
		state.paused = false
		sound.slot = nil
		audio.active_sounds[slot] = nil
		sound:SetPlaying(false)
		sound:SetPaused(false)

		if reset_position then
			sound:SetPlaybackPosition(0)
		else
			sound:SetPlaybackPosition(state.playback_pos)
		end
	end

	local function get_sound_current_sample_info(sound)
		local buffer = sound and sound:GetBuffer()
		local buffer_length = sound and tonumber(sound:GetBufferLength()) or 0
		local channels = math.max(tonumber(sound and sound:GetChannels()) or 1, 1)
		local playback_position = tonumber(sound and sound:GetPlaybackPosition()) or 0
		local sample_index = math.floor(clamp(playback_position, 0, math.max(buffer_length - 1, 0)))
		local sample_window = 64
		local info = {
			index = sample_index,
			playback_position = playback_position,
			window = sample_window,
			raw_left = 0,
			raw_right = 0,
			raw_mono = 0,
			raw_peak = 0,
			left = 0,
			right = 0,
			peak = 0,
			active = sound and sound:IsPlaying() or false,
		}

		if not buffer or buffer_length <= 0 then return info end

		local samples = ffi.cast("float*", buffer)

		if channels >= 2 then
			info.raw_left = tonumber(samples[sample_index * 2]) or 0
			info.raw_right = tonumber(samples[sample_index * 2 + 1]) or 0
			info.raw_mono = (info.raw_left + info.raw_right) * 0.5
		else
			info.raw_mono = tonumber(samples[sample_index]) or 0
			info.raw_left = info.raw_mono
			info.raw_right = info.raw_mono
		end

		local window_end = math.min(sample_index + sample_window - 1, buffer_length - 1)

		for i = sample_index, window_end do
			local left
			local right

			if channels >= 2 then
				left = tonumber(samples[i * 2]) or 0
				right = tonumber(samples[i * 2 + 1]) or 0
			else
				left = tonumber(samples[i]) or 0
				right = left
			end

			info.raw_peak = math.max(info.raw_peak, math.abs(left), math.abs(right))
		end

		if not info.active then return info end

		local paths = audio.ComputePaths(sound)
		local source_gain = sound:GetMixVolume() * audio.state.master_volume * paths.attenuation * paths.cone_gain
		local left_gain = paths.ear_gain[2] / math.max(paths.attenuation * paths.cone_gain, 0.000001)
		local right_gain = paths.ear_gain[5] / math.max(paths.attenuation * paths.cone_gain, 0.000001)
		local mix = {
			total_gain = paths.attenuation * paths.cone_gain,
			left_gain = left_gain,
			right_gain = right_gain,
		}
		info.left = info.raw_left * source_gain * left_gain
		info.right = info.raw_right * source_gain * right_gain
		info.peak = info.raw_peak * source_gain * math.max(left_gain, right_gain)
		info.total_gain = source_gain
		info.mix = mix
		return info
	end

	audio._sync_active_sound_state = sync_active_sound_state
	audio._clear_sound_slot = clear_sound_slot
	audio._get_sound_current_sample_info = get_sound_current_sample_info
	local Sound = objects.CreateTemplate("audio_sound")
	Sound:StartStorable()
	Sound:GetSet("Volume", 1)
	Sound:GetSet("Pitch", 1)
	Sound:IsSet("Looping", false)
	Sound:EndStorable()
	Sound:GetSet("Buffer", nil)
	Sound:GetSet("BufferLength", 0)
	Sound:GetSet("Channels", 2)
	Sound:GetSet("Channel", 1)
	Sound:GetSet("SampleRate", 44100)
	Sound:GetSet("PlaybackPosition", 0)
	Sound:GetSet("FadeIn", 0)
	Sound:GetSet("FadeOut", 0)
	Sound:GetSet("FadeInFraction", 0)
	Sound:IsSet("Playing", false)
	Sound:IsSet("Paused", false)
	Sound:IsSet("Ready", false)
	Sound:GetSet("InnerConeAngle", 360)
	Sound:GetSet("OuterConeAngle", 360)
	Sound:GetSet("OuterConeGain", 0)
	Sound:GetSet("ReferenceDistance", 1)
	Sound:GetSet("MaxDistance", 1000000)
	Sound:GetSet("RolloffFactor", 1)
	Sound:GetSet("Direction", Vec3(0, 0, 0))
	Sound:GetSet("Position", Vec3(0, 0, 0))
	Sound:GetSet("BandGains", Vec3(1, 1, 1))
	Sound:IsSet("Spatial", true)
	Sound:IsSet("Traced", true)
	-- a non-spatial sound that belongs to the world (an ambience bed) rather than the interface: heard through the listener's medium,
	-- so it is muffled underwater like spatial sounds are; UI and music are not
	Sound:IsSet("WorldSound", false)
	Sound:IsSet("Normalized", false)
	Sound.LoudnessGain = 1

	function Sound:SetNormalized(normalized)
		self.Normalized = normalized
		update_loudness_gain(self)
	end

	function Sound:GetLoudness()
		if not self.Loudness then
			local decoded = self.decoded
			self.Loudness = decoded and
				decoded.loudness or
				dsp.MeasureLoudness(
					self:GetBuffer(),
					self:GetBufferLength(),
					self:GetChannels(),
					self:GetSampleRate()
				)

			if decoded then decoded.loudness = self.Loudness end
		end

		return self.Loudness
	end

	function Sound:SetLevel(spl)
		self:SetVolume(audio.SPLToVolume(spl))
	end

	function Sound:GetLevel()
		return audio.VolumeToSPL(self:GetVolume())
	end

	function Sound:GetMixVolume()
		return self:GetVolume() * self.LoudnessGain
	end

	-- a sound at a NaN position, or infinitely loud, would take the room, the reverb and every other sound with it
	function Sound:IsMixable()
		return math.abs(self:GetMixVolume()) <= audio.MAX_AMPLITUDE and
			audio.IsFinite(self:GetPitch()) and
			audio.IsFiniteVector(self:GetPosition())
	end

	function Sound:GetDuration()
		local buffer_len = self:GetBufferLength()
		local sample_rate = self:GetSampleRate()

		if sample_rate <= 0 then sample_rate = 44100 end

		return buffer_len / sample_rate
	end

	function Sound:MakeReady()
		self:SetReady(true)
		self:SetPlaying(false)
		self:SetPaused(false)
		self:SetPlaybackPosition(0)
	end

	local decoded_paths = table.weak("v")
	local decoding_paths = {}

	local function decode_shared(full_path, callback)
		local decoded = decoded_paths[full_path]

		if decoded then return callback(decoded) end

		local waiting = decoding_paths[full_path]

		if waiting then
			waiting[#waiting + 1] = callback
			return
		end

		waiting = {callback}
		decoding_paths[full_path] = waiting

		codec.DecodeFileAsync(full_path, function(decoded, err)
			decoding_paths[full_path] = nil

			if decoded then decoded_paths[full_path] = decoded end

			for _, waiting_callback in ipairs(waiting) do
				waiting_callback(decoded, err)
			end
		end)
	end

	function Sound:LoadPath(path)
		local function load(res)
			self:SetName(path)
			self:SetVolume(self:GetVolume())
			configure_sound_buffer(self, res.data, res.samples, res.channels, res.sample_rate, res)
			self:SetLooping(self:IsLooping())

			if self.play_on_ready then
				local ready = self.play_on_ready
				self.play_on_ready = nil
				self:Play(ready.position or 0, ready.unit)
			end
		end

		resource.Download(path):Then(function(full_path)
			decode_shared(full_path, function(decoded, err)
				if not decoded then
					print("failed to decode sound:", full_path, err)
					self:MakeReady()
					return
				end

				load(decoded)
			end)
		end):Catch(function(err)
			print("failed to download sound:", path, err)
			self:MakeReady()
		end)
	end

	function Sound:ApplySlotState(state)
		state.buffer = ffi.cast("void*", self:GetBuffer())
		state.buffer_len = self:GetBufferLength()
		state.playback_pos = self:GetPlaybackPosition()
		state.volume = self:GetMixVolume()
		state.played = 0
		state.fade_in = math.max(self:GetFadeIn(), self:GetFadeInFraction() * self:GetDuration())
		state.fade_out = self:GetFadeOut()
		state.pitch = self:GetPitch()
		state.sample_rate = self:GetSampleRate()
		state.channels = self:GetChannels()
		state.looping = self:IsLooping()
		state.loop_start = get_loop_start(self)
		state.paused = self:IsPaused()
		state.spatial = self:IsSpatial()
		state.underwater_filter = self:IsSpatial() or self:IsWorldSound()
		state.draining = false
		state.failed = false
		state.start_serial = state.start_serial + 1
	end

	function Sound:Play(start_position, unit)
		if not self:IsReady() or not self:GetBuffer() then
			self.play_on_ready = {position = tonumber(start_position) or 0, unit = unit}
			return nil
		end

		if not self:IsMixable() then
			llog(
				"%s is not played, volume %s pitch %s position %s\n%s",
				tostring(self:GetName()),
				tostring(self:GetMixVolume()),
				tostring(self:GetPitch()),
				tostring(self:GetPosition()),
				debug.traceback()
			)
			return nil
		end

		if unit == "fraction" then
			start_position = start_position * self:GetBufferLength()
		end

		clear_sound_slot(self, false)
		self:SetPlaybackPosition(clamp(tonumber(start_position) or 0, 0, self:GetBufferLength()))
		local slot = audio.GetFreeSlot()

		if not slot then
			if self:IsSpatial() then
				local paths = audio.ComputePaths(self)
				slot = audio.StealSlot(self:GetMixVolume() * paths.attenuation * paths.cone_gain)
			else
				slot = audio.StealSlot(math.huge)
			end
		end

		if not slot then return nil end

		self:SetPlaying(true)
		self:SetPaused(false)
		local state = audio.state.slots[slot]
		self:ApplySlotState(state)
		self.slot = slot
		self.audio_motion = nil
		audio.active_sounds[slot] = self

		if audio.acoustics and self:IsSpatial() and self:IsTraced() then
			audio.acoustics:Probe(self)
		end

		audio.UpdateSoundPaths(self, audio.clock())
		state.active = true
		return slot
	end

	function Sound:Start()
		return self:Play(0)
	end

	-- also what is still loading and was to play once it is there
	function Sound:Stop()
		self.play_on_ready = nil
		clear_sound_slot(self, true)
	end

	function Sound:Cut()
		self.play_on_ready = nil
		clear_sound_slot(self, true, true)
	end

	function Sound:Pause()
		if not self:IsPlaying() then return end

		self:SetPaused(true)

		if self.slot ~= nil then audio.state.slots[self.slot].paused = true end
	end

	function Sound:Resume()
		if not self:IsPaused() then return end

		self:SetPaused(false)

		if self.slot ~= nil and audio.state.slots[self.slot].active then
			audio.state.slots[self.slot].paused = false
			self:SetPlaying(true)
			return self.slot
		end

		return self:Play(self:GetPlaybackPosition())
	end

	function Sound:Rewind()
		self:SetPlaybackPosition(0)

		if self.slot ~= nil then audio.state.slots[self.slot].playback_pos = 0 end
	end

	function Sound:Seek(offset, unit)
		local playback_position

		if unit == "samples" then
			playback_position = tonumber(offset) or 0
		else
			playback_position = (tonumber(offset) or 0) * self:GetSampleRate()
		end

		playback_position = clamp(playback_position, 0, self:GetBufferLength())
		self:SetPlaybackPosition(playback_position)

		if self.slot ~= nil then
			audio.state.slots[self.slot].playback_pos = playback_position
		end

		return self:Tell(unit)
	end

	function Sound:Tell(unit_or_wrapper, maybe_unit)
		local unit = maybe_unit or unit_or_wrapper
		local playback_position = self:GetPlaybackPosition()

		if unit == "samples" then return playback_position end

		return playback_position / self:GetSampleRate()
	end

	function Sound:SetGain(gain)
		self:SetVolume(gain)

		if self.slot ~= nil then
			audio.state.slots[self.slot].volume = self:GetMixVolume()
		end
	end

	function Sound:GetGain()
		return self:GetVolume()
	end

	function Sound:GetLooping()
		return self:IsLooping()
	end

	function Sound:IsPlaying()
		if self.slot == nil then return false end

		local state = audio.state.slots[self.slot]
		return state.active and not state.paused
	end

	function Sound:SetPitch(pitch)
		pitch = tonumber(pitch) or 1
		self.Pitch = pitch

		if self.slot ~= nil then audio.state.slots[self.slot].pitch = pitch end
	end

	function Sound:SetLooping(looping)
		looping = not not looping
		self.Looping = looping

		if self.slot ~= nil then audio.state.slots[self.slot].looping = looping end
	end

	function Sound:SetBuffer(buffer)
		self.buffer_view = buffer
		self.decoded = nil

		if type(buffer) == "table" and buffer.GetData then
			self.Buffer = buffer:GetData()

			if buffer.GetLength then self:SetBufferLength(buffer:GetLength()) end

			if buffer.GetChannels then self:SetChannels(buffer:GetChannels()) end

			if buffer.GetSampleRate then self:SetSampleRate(buffer:GetSampleRate()) end

			return
		end

		self.Buffer = buffer
	end

	function Sound:GetBufferView()
		return self.buffer_view
	end

	function Sound:SetChannel(channel)
		self.Channel = tonumber(channel) or 1
	end

	function Sound:GetDirection()
		return self.Direction
	end

	function Sound:SetDirection(direction, ...)
		if select("#", ...) > 0 then
			error("SetDirection expects a Vec3-like value", 2)
		end

		self.Direction = Vec3.FromValue(direction)
		return self
	end

	function Sound:GetPosition()
		return self.Position
	end

	function Sound:SetPosition(position, ...)
		if select("#", ...) > 0 then
			error("SetPosition expects a Vec3-like value", 2)
		end

		self.Position = Vec3.FromValue(position)
		return self
	end

	function Sound:SetReferenceDistance(distance)
		self.ReferenceDistance = tonumber(distance) or 1
	end

	function Sound:SetInnerConeAngle(angle)
		self.InnerConeAngle = clamp(tonumber(angle) or 360, 0, 360)
	end

	function Sound:SetOuterConeAngle(angle)
		self.OuterConeAngle = clamp(tonumber(angle) or 360, 0, 360)
	end

	function Sound:SetOuterConeGain(gain)
		self.OuterConeGain = clamp(tonumber(gain) or 0, 0, 1)
	end

	function Sound:SetCone(inner_angle, outer_angle, outer_gain)
		self:SetInnerConeAngle(inner_angle)
		self:SetOuterConeAngle(outer_angle)
		self:SetOuterConeGain(outer_gain)
		return self
	end

	function Sound:SetMaxDistance(distance)
		self.MaxDistance = tonumber(distance) or 1000000
	end

	function Sound:SetRolloffFactor(factor)
		self.RolloffFactor = tonumber(factor) or 1
	end

	function Sound:IsStopped()
		return not self:IsPlaying() and not self:IsPaused()
	end

	function Sound:GetSampleCount()
		return self:GetBufferLength()
	end

	function Sound:GetCurrentSampleInfo()
		return get_sound_current_sample_info(self)
	end

	function Sound:GetCurrentSampleValue()
		return get_sound_current_sample_info(self).raw_mono
	end

	function Sound:GetCurrentSampleStereoVolume()
		local info = get_sound_current_sample_info(self)
		return info.left, info.right
	end

	function Sound:GetCurrentSampleVolume()
		return get_sound_current_sample_info(self).peak
	end

	function Sound:__tostring2()
		return (
			" %s | %.2f%%"
		):format(self:GetName(), (self:GetPlaybackPosition() / self:GetBufferLength()) * 100)
	end

	Sound = Sound:Register()

	function audio.CreateSound()
		return Sound:CreateObject()
	end

	function audio.CreateSource(var)
		local sound = audio.CreateSound()

		if type(var) == "string" then
			sound:SetName(var)
			local assets = import("goluwa/assets.lua")

			-- a sound made by a script (audio/generated.lua) is loaded through its virtual asset, at once
			if assets.virtual_assets[var] then
				var = assets.Load(var, {category = "sounds"})

				if not var then
					sound:MakeReady()
					return sound
				end
			else
				sound:LoadPath(var)
				return sound
			end
		end

		local config = extract_sound_config(var)

		if config then
			configure_sound_buffer(sound, config.data, config.buffer_length, config.channels, config.sample_rate)

			if config.buffer then sound:SetBuffer(config.buffer) end
		end

		return sound
	end

	function audio.LoadSound(path)
		return audio.CreateSource(path)
	end

	function audio.CreateSoundFromCallback(sample_callback, duration, sample_rate, channels)
		sample_rate = sample_rate or 44100
		duration = duration or 0.1
		channels = channels or 2
		local samples = math.ceil(duration * sample_rate)
		local data = ffi.new("float[?]", samples * channels)

		for i = 0, samples - 1 do
			local t = i / sample_rate
			local value = sample_callback(t)
			value = math.max(-1, math.min(1, value))

			for c = 0, channels - 1 do
				data[i * channels + c] = value
			end
		end

		local sound = audio.CreateSound()
		configure_sound_buffer(sound, data, samples, channels, sample_rate)
		sound.buffer_ref = data
		return sound
	end

	-- a looping buffer the main thread keeps refilling behind the audio thread's read position, so it never repeats. fill(data, from, count) writes frames from .. from + count - 1, channels interleaved; it is called for the whole buffer first, then each frame for what was played
	local STREAM_MARGIN = 4

	function audio.CreateStream(fill, seconds, sample_rate, channels)
		local frames = math.ceil(seconds * sample_rate)
		local data = ffi.new("float[?]", frames * channels)
		fill(data, 0, frames)
		local sound = audio.CreateSound()
		configure_sound_buffer(sound, data, frames, channels, sample_rate)
		sound:SetLooping(true)
		sound.stream = {fill = fill, at = 0}
		return sound
	end

	function audio.RefillStream(sound, position)
		local stream = sound.stream
		local length = sound:GetBufferLength()
		local data = sound:GetBuffer()
		local to = (math.floor(position) - STREAM_MARGIN) % length
		local from = stream.at

		if to == from then return end

		if to > from then
			stream.fill(data, from, to - from)
		else
			stream.fill(data, from, length - from)

			if to > 0 then stream.fill(data, 0, to) end
		end

		stream.at = to
	end

	function audio.GetCurrentSampleInfo(sound)
		if not sound then return end

		return get_sound_current_sample_info(sound)
	end

	return audio
end

return module
