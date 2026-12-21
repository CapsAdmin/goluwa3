-- pac3's sound parts: a sound is played when the part is shown and stopped, paused or left to ring out when it is
-- hidden. This is what plays them, for the part script
local vfs = import("goluwa/filesystem/vfs.lua")
local resource = import("goluwa/resource.lua")
local audio = AUDIO and import("goluwa/audio.lua")
local pac_sound = {}
-- how loud a sound at volume 1 is, in dB SPL a meter away
pac_sound.Level = 70
local REFERENCE_DISTANCE = 2
local META = {}
META.__index = META

-- the engine's sound of a file, nil when there is no such file or nothing to play it with
function pac_sound.CreateSource(path)
	if not audio or not vfs.IsFile(path) then return end

	resource.skip_providers = true
	local source = audio.CreateSource(path)
	resource.skip_providers = false
	source:SetNormalized(true)
	source:SetReferenceDistance(REFERENCE_DISTANCE)
	return source
end

function pac_sound.GetGain(volume)
	if not audio then return volume end

	return volume * audio.SPLToVolume(pac_sound.Level - 20 * math.log10(REFERENCE_DISTANCE))
end

-- config: {Paths = files to pick from, Volume, MaxVolume, Pitch (times the sound's own speed), RandomPitch =
-- {from, to} picked at every play (added to the pitch with RandomAdds, in its place without), Loop, Sequential,
-- SequentialStep, Overlapping (a new play leaves the last one playing), OnHide = "stop", "pause" or "keep"}
function pac_sound.New(config)
	return setmetatable({config = config, sources = {}, index = 1, random = 0}, META)
end

function META:GetSource(path)
	local source = self.sources[path]

	if source == nil then
		source = pac_sound.CreateSource(path) or false
		self.sources[path] = source
	end

	return source or nil
end

function META:Apply(source, pitch, volume)
	local config = self.config
	local rate = pitch or config.Pitch

	if config.RandomPitch then
		if config.RandomAdds then
			rate = rate + self.random
		elseif not pitch then
			rate = self.random
		end
	end

	source:SetPitch(math.max(rate, 0.01))
	source:SetGain(pac_sound.GetGain(math.min(math.max(volume or config.Volume, 0), config.MaxVolume or 1)))
end

-- pitch and volume: what proxies make of them, when they do
function META:Play(position, pitch, volume)
	local config = self.config
	local paths = config.Paths
	local path

	if config.Sequential then
		path = paths[self.index] or paths[1]
		self.index = (self.index - 1 + (config.SequentialStep or 1)) % #paths + 1
	else
		path = paths[math.random(#paths)]
	end

	local source = self:GetSource(path)

	if not source then return end

	if self.current and self.current ~= source and not config.Overlapping then
		self.current:Stop()
	end

	if config.RandomPitch then
		self.random = config.RandomPitch[1] + (
				config.RandomPitch[2] - config.RandomPitch[1]
			) * math.random()
	end

	self.current = source
	self.path = path
	source:SetLooping(config.Loop == true)
	source:SetPosition(position:Copy())
	self:Apply(source, pitch, volume)

	if config.OnHide == "pause" and source:IsPaused() then
		source:Resume()
	else
		source:Play()
	end
end

function META:Hide()
	local source = self.current

	if not source then return end

	if self.config.OnHide == "pause" then
		source:Pause()
	elseif self.config.OnHide == "stop" then
		source:Stop()
	end
end

-- while it plays the sound is where the part is, at the pitch and volume its proxies say
function META:Update(position, pitch, volume)
	local source = self.current

	if not source or not source:IsPlaying() then return end

	source:SetPosition(position:Copy())

	if pitch or volume then self:Apply(source, pitch, volume) end
end

function META:Remove()
	for _, source in pairs(self.sources) do
		if source then source:Stop() end
	end

	self.sources = {}
	self.current = nil
end

return pac_sound
