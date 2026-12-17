local prefab = import("goluwa/entities/prefab.lua")
prefab.Register(
	"fishing_seagull",
	{
		info = {Category = "fishing", Label = "seagull", Spawnable = true},
		inputs = {
			{
				Name = "Size",
				Type = "number",
				Default = 1,
				Min = 0,
				Targets = {{Node = "root", Component = "fishing_seagull", Property = "Size"}},
			},
		},
		entities = {
			{
				guid = "root",
				components = {fishing_seagull = {}, health = {Health = 100, MaxHealth = 100}},
			},
			{
				guid = "model",
				parent = "root",
				properties = {Name = "model"},
				components = {
					transform = {},
					visual = {ModelPath = "models/seagull.mdl"},
					animator = {Sequence = "Fly", Playing = false},
				},
			},
		},
	}
).builtin = true
return "fishing_seagull"
