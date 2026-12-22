-- what a character is doing right now, for things that react to it without knowing how characters are built
-- (outfits that show and hide parts, sounds, effects)
local character_state = {}

-- fills and returns out (or a new table) for the character entity:
-- speed (meters a second), rising (meters a second upwards), on_ground, crouching, swimming, flying,
-- shots (how many times it has fired or swung, counted up),
-- health (nil without a health component),
-- weapon (the prefab of the weapon drawn in the right hand, nil with none or with it put away),
-- sequence (the animation sequence its Source model plays, nil without one)
function character_state.Get(character, out)
	out = out or {}
	local pose = character.character_pose

	if pose then
		local forward, right, up = pose.forward_speed or 0, pose.right_speed or 0, pose.vertical_speed or 0
		out.speed = math.sqrt(forward * forward + right * right + up * up)
		out.rising = up
		out.shots = pose.Shots or 0
		out.on_ground = not pose.airborne
		out.crouching = pose:IsCrouching() and true or false
		out.swimming = pose.swimming and true or false
	else
		out.speed, out.on_ground, out.crouching, out.swimming = 0, true, false, false
		out.rising, out.shots = 0, 0
	end

	local movement = character.character_movement
	out.flying = movement ~= nil and movement:GetMode() == "fly"
	out.health = character.health and character.health:GetHealth() or nil
	local holder = character.weapon_holder
	local weapon = holder and holder:GetWeapon("right")
	out.weapon = weapon and weapon.prefab and not weapon.weapon:IsSheathed() and weapon.prefab:GetPath() or nil
	out.sequence = nil

	for _, child in ipairs(character:GetChildrenList()) do
		if child.source_pose and child.animator then
			local sequence = child.animator:GetSequence()

			if sequence ~= "" then out.sequence = sequence end

			break
		end
	end

	return out
end

return character_state
