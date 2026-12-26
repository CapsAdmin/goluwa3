local first_person_view = import("lua/components/first_person_view.lua")
local gaze = {}

-- where the eyes of a character are in the world, for whoever looks at it: the eye point its outfit has
-- (first_person_view), or else the one of its capsule. nil for what is no character
function gaze.GetEyePosition(entity)
	local avatar = entity.player_avatar
	local outfit = avatar and avatar.outfit
	local view = outfit and outfit:IsValid() and first_person_view.Find(outfit)

	if view then return view.Owner.transform:GetWorldPosition() end

	local movement = entity.character_movement

	if movement then
		return entity.transform:GetPosition() + movement:GetViewOffset()
	end
end

return gaze
