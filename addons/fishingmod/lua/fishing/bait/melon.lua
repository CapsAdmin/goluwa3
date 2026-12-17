local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
local BAIT = {
	ClassName = "melon",
	Type = "bait",
	Model = "models/props_junk/watermelon01.mdl",
	Description = "Melons are the babies'\nfavorite food. They can also\nbe used to lure babies.",
}

-- floats the hook up
function BAIT:MoveHook(body, dt, hook)
	self:Call("AddHookAcceleration", Vec3(0, 6, 0), dt)
end

return fishing.Register(BAIT)
