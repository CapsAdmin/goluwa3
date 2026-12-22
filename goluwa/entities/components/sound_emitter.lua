local objects = import("goluwa/objects/objects.lua")
local vfs = import("goluwa/filesystem/vfs.lua")
local resource = import("goluwa/resource.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
-- plays one of its sound files where its entity is when the entity is shown, and stops, pauses or leaves it
-- ringing when the entity is hidden. While a sound plays it follows the entity, at the pitch and volume set
local SoundEmitter = objects.CreateTemplate("sound_emitter")
SoundEmitter:StartStorable()
SoundEmitter:GetSet("Enabled", true)
-- the files to pick from at every play
SoundEmitter:GetSet("Paths", nil, {type = "table", callback = "OnPathsChanged"})
-- which of them a play picks: any, or the next one, Step files on
SoundEmitter:GetSet("Order", "random", {enums = {"random", "sequence"}})
SoundEmitter:GetSet("Step", 1)
SoundEmitter:GetSet("Volume", 1, {min = 0})
-- how loud volume 1 is, in dB SPL a meter away
SoundEmitter:GetSet("Level", 70)
-- how many times the sound's own speed it plays at
SoundEmitter:GetSet("Pitch", 1)
-- a play adds a pitch picked between these two
SoundEmitter:GetSet("PitchRange", Vec2(0, 0))
SoundEmitter:GetSet("Loop", false)
-- a new play leaves the last one playing
SoundEmitter:GetSet("Overlap", false)
SoundEmitter:GetSet("WhenHidden", "stop", {enums = {"stop", "pause", "keep"}})
-- what starts it: its entity being shown, or only something that tells it to play (SoundEmitter:Play)
SoundEmitter:GetSet("Trigger", "shown", {enums = {"shown", "call"}})
SoundEmitter:EndStorable()
local REFERENCE_DISTANCE = 2

-- the engine's sound of a file, nil when there is no such file or nothing to play it with
function SoundEmitter.CreateSource(path)
	if not AUDIO or not vfs.IsFile(path) then return end

	resource.skip_providers = true
	local source = import("goluwa/audio.lua").CreateSource(path)
	resource.skip_providers = false
	source:SetNormalized(true)
	source:SetReferenceDistance(REFERENCE_DISTANCE)
	return source
end

function SoundEmitter:Initialize()
	self.sources = {}
	self.index = 1
	self.random = 0
	self:AddGlobalEvent("LateUpdate")
end

function SoundEmitter:OnPathsChanged()
	if self.sources then self:StopAll() end
end

function SoundEmitter:GetSource(path)
	local source = self.sources[path]

	if source == nil then
		source = SoundEmitter.CreateSource(path) or false
		self.sources[path] = source
	end

	return source or nil
end

function SoundEmitter:GetGain()
	local volume = math.max(self.Volume, 0)

	if not AUDIO then return volume end

	return volume * import("goluwa/audio.lua").SPLToVolume(self.Level - 20 * math.log10(REFERENCE_DISTANCE))
end

function SoundEmitter:Apply(source)
	source:SetPitch(math.max(self.Pitch + self.random, 0.01))
	source:SetGain(self:GetGain())
end

function SoundEmitter:GetPosition()
	local transform = self.Owner.transform

	if not transform then return Vec3(0, 0, 0) end

	return Vec3(transform:GetWorldMatrix():GetTranslation())
end

function SoundEmitter:Play()
	local paths = self.Paths

	if not paths or not paths[1] then return end

	local path

	if self.Order == "sequence" then
		path = paths[self.index] or paths[1]
		self.index = (self.index - 1 + self.Step) % #paths + 1
	else
		path = paths[math.random(#paths)]
	end

	local source = self:GetSource(path)

	if not source then return end

	if self.current and self.current ~= source and not self.Overlap then
		self.current:Stop()
	end

	local range = self.PitchRange
	self.random = range.x + (range.y - range.x) * math.random()
	self.current = source
	source:SetLooping(self.Loop)
	source:SetPosition(self:GetPosition())
	self:Apply(source)

	if self.WhenHidden == "pause" and source:IsPaused() then
		source:Resume()
	else
		source:Play()
	end
end

function SoundEmitter:Stop()
	if self.current then self.current:Stop() end
end

function SoundEmitter:StopAll()
	for _, source in pairs(self.sources) do
		if source then source:Stop() end
	end

	self.sources = {}
	self.current = nil
end

function SoundEmitter:OnLateUpdate()
	-- it starts on the frame after it was made, so that what hides its entity on its first frame keeps it silent
	if not self.started then
		self.started = true
		return
	end

	local shown = self.Enabled and not self.Owner.visibility_hidden

	if shown ~= self.shown then
		self.shown = shown

		if shown then
			if self.Trigger == "shown" then self:Play() end
		elseif self.current then
			if self.WhenHidden == "pause" then
				self.current:Pause()
			elseif self.WhenHidden == "stop" then
				self.current:Stop()
			end
		end
	end

	local source = self.current

	if source and source:IsPlaying() then
		source:SetPosition(self:GetPosition())
		self:Apply(source)
	end
end

function SoundEmitter:OnRemove()
	self:StopAll()
end

return SoundEmitter:Register()
