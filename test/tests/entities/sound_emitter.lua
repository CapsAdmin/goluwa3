local T = import("test/environment.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local SoundEmitter = import("goluwa/entities/components/sound_emitter.lua")

T.Test("a sound emitter plays when its entity is shown and stops or pauses when it is hidden", function()
	local calls = {}
	local create = SoundEmitter.CreateSource
	SoundEmitter.CreateSource = function(path)
		local source = {path = path, set = {}}

		for _, name in ipairs{"SetLooping", "SetPosition", "SetPitch", "SetGain", "Play", "Resume", "Pause", "Stop"} do
			source[name] = function(self, value)
				self.set[name] = value == nil and true or value

				if name == "Pause" then
					self.paused = true
					self.playing = false
				elseif name == "Resume" or name == "Play" then
					self.paused = false
					self.playing = true
				elseif name == "Stop" then
					self.paused = false
					self.playing = false
				end

				calls[#calls + 1] = name
			end
		end

		function source:IsPaused()
			return self.paused
		end

		function source:IsPlaying()
			return self.playing
		end

		return source
	end
	local entity = Entity.New{
		transform = {},
		visibility = {},
		sound_emitter = {Paths = {"a.ogg"}, Pitch = 1, PitchRange = Vec2(0.5, 0.5), Loop = true},
	}
	local emitter = entity.sound_emitter
	-- nothing plays on the frame it is made
	emitter:OnLateUpdate()
	T(emitter.current)["=="](nil)
	emitter:OnLateUpdate()
	local source = emitter.current
	T(source.path)["=="]("a.ogg")
	T(source.set.SetLooping)["=="](true)
	-- the picked pitch is added to its own, and a pitch set while it plays is heard
	T(source.set.SetPitch)["=="](1.5)
	emitter:SetPitch(2)
	emitter:OnLateUpdate()
	T(source.set.SetPitch)["=="](2.5)
	entity.visibility:SetVisible(false)
	emitter:OnLateUpdate()
	T(calls[#calls])["=="]("Stop")
	emitter:SetWhenHidden("pause")
	entity.visibility:SetVisible(true)
	emitter:OnLateUpdate()
	entity.visibility:SetVisible(false)
	emitter:OnLateUpdate()
	T(calls[#calls])["=="]("Pause")
	entity.visibility:SetVisible(true)
	emitter:OnLateUpdate()
	T(source.set.Resume)["=="](true)
	T(source.playing)["=="](true)
	entity:Remove()
	T(calls[#calls])["=="]("Stop")
	SoundEmitter.CreateSource = create
end)
