local prefab = import("goluwa/entities/prefab.lua")
-- what hangs from the rod's line; the rod places and scales it
prefab.Register(
	"fishing_hook",
	{
		info = {Category = "fishing"},
		entities = {
			{
				guid = "root",
				components = {
					model = {ModelPath = "models/props_junk/meathook001a.mdl"},
					fishing_hook = {},
				},
			},
		},
	}
).builtin = true
return "fishing_hook"
