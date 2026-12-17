local fishing = import("lua/fishing.lua")
return fishing.RegisterItem{
	Name = "hula_flyer",
	Kind = "bait",
	Model = "models/props_lab/huladoll.mdl",
	Description = "Moves swiftly through\nwater as you pull it in.",
	Components = {fishing_bait = {Sway = 3}},
}
