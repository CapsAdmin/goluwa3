local event = import("goluwa/event.lua")
local sounds = import("lua/sounds.lua")
local sound_profiles = import("lua/sound_profiles.lua")
local footsteps = import("lua/components/footsteps.lua")
local splashes = import("lua/splashes.lua")
local LOUD_SPEED = 3
local QUIET = 0.15
local WET_DEPTH = 0.02

event.AddListener("Impact", "footsteps", function(info)
	if info.Kind ~= "foot" then return end

	-- an outfit can play sounds of its own at a step and silence the step's
	if footsteps.Step(info.Entity) then return end

	local voice = info.Entity.npc_sounds

	if voice and voice.Sounds.Foot then
		voice:Play("Foot", info.Position, math.clamp(info.Speed / LOUD_SPEED, QUIET, 1))
		return
	end

	local surface = splashes.GetDepth(info.Position) > WET_DEPTH and "water" or info.Surface
	local set = sound_profiles.Get().GetFootstep(surface, info.Speed)
	local index = math.random(#set)

	if index == set.last then index = index % #set + 1 end

	set.last = index
	sounds.Play(
		set[index],
		info.Position,
		set.gain * math.clamp(info.Speed / LOUD_SPEED, QUIET, 1),
		math.randomf(0.95, 1.05) / (
				info.Entity.ai_controller and
				info.Entity.transform:GetScale().y or
				1
			)
	)
end)
