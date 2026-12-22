local objects = import("goluwa/objects/objects.lua")
-- what a character's footsteps sound like, on an entity under the character (an outfit's node): it can silence
-- the character's own footstep sounds, and it plays the sound emitter of its entity at every step. One on a
-- hidden entity does neither
local META = objects.CreateTemplate("footsteps")
META:StartStorable()
META:GetSet("Enabled", true)
-- the sound of the surface stepped on is not played
META:GetSet("Mute", false)
META:EndStorable()

function META:GetCharacter()
	local character = self.character

	if character and character:IsValid() and self.parent == self.Owner:GetParent() then
		return character
	end

	local node = self.Owner
	self.parent = node:GetParent()

	while node:IsValid() do
		if node.character_pose then
			self.character = node
			return node
		end

		node = node:GetParent()
	end

	self.character = nil
end

-- a step of a character: plays what the footsteps components under it play, and returns whether one of them
-- silences the step's own sound
function META.Step(character)
	local mute = false

	for _, footsteps in ipairs(META.Instances or {}) do
		if
			footsteps.Enabled and
			not footsteps.Owner.visibility_hidden and
			footsteps:GetCharacter() == character
		then
			mute = mute or footsteps.Mute
			local emitter = footsteps.Owner.sound_emitter

			if emitter and emitter.Enabled then emitter:Play() end
		end
	end

	return mute
end

return META:Register()
