-- How flexible Crysis vegetation is in the wind (a material's Bending, deformation.lua). The levels author a Bending
-- per vegetation prototype, but the same model has 0, 0.2 or 1 on different levels, tuned to CryEngine's wind: it says
-- little about the plant. Only a 0 is kept, which levels give what should not sway (fallen branches, burned trunks,
-- house pieces); the rest bend by what they are, the same as the procedural foliage
local bending = {}
bending.GRASS = 3
bending.WOODY = 1

function bending.FromLevel(prototype)
	if (prototype.bending or 0) <= 0 then return 0 end

	local path = prototype.model_path:lower()

	if path:find("/ground_plants/", 1, true) or path:find("/grass/", 1, true) then
		return bending.GRASS
	end

	return bending.WOODY
end

return bending
