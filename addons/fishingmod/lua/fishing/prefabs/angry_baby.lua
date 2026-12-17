local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "angry_baby",
	Kind = "fish",
	Model = "models/props_c17/doll01.mdl",
	Mass = 25,
	Rareness = 0.5,
	Description = "Babies hunt as one. They go\nfor melons first, then for\nanything that splashes.",
	Components = {fishing_angry_baby = {}},
}
