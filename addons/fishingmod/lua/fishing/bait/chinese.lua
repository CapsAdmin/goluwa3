local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
local BAIT = {
	ClassName = "chinese",
	Type = "bait",
	Model = "models/props_junk/garbage_takeoutcarton001a.mdl",
	AttachOffset = Vec3(0, -fishing.Units(5), 0),
	Description = "Some chinese food that will\nmost likely get you some\njunk food.",
}

-- floats the hook up
function BAIT:MoveHook(body, dt, hook)
	self:Call("AddHookAcceleration", Vec3(0, 6, 0), dt)
end

return fishing.Register(BAIT)
