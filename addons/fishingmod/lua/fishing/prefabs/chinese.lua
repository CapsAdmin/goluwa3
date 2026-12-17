local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "chinese",
	Kind = "bait",
	Model = "models/props_junk/garbage_takeoutcarton001a.mdl",
	Price = 10,
	AttachOffset = Vec3(0, -fishing.Units(5), 0),
	Description = "Some chinese food that will\nmost likely get you some\njunk food.",
	-- floats the hook up
	Components = {fishing_bait = {Lift = Vec3(0, 6, 0)}},
}
