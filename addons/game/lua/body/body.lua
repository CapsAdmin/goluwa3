local Color = import("goluwa/structs/color.lua")
-- bodies made in code on the skeleton of the Source player models
local body = import("goluwa/render3d/procedural/library.lua").New("body")
import.loaded["lua/body/body.lua"] = body
body.AddMaterial(
	"skin",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.62, 0.4, 0.3, 1),
			RoughnessMultiplier = 0.5,
			MetallicMultiplier = 0,
			Subsurface = 1,
		},
	}
)
body.AddMaterial(
	"suit",
	{
		textures = {},
		material = {
			ColorMultiplier = Color(0.09, 0.1, 0.12, 1),
			RoughnessMultiplier = 0.7,
			MetallicMultiplier = 0,
		},
	}
)
import("lua/body/generators/human.lua")
body.RegisterAll()
return body
