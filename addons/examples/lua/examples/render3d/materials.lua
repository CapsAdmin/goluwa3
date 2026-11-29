local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
import("lua/saved_views.lua").SetScene()
return gallery.Build{
	name = "materials",
	directory = "lua/examples/render3d/segments/materials/",
	ground = gallery.Material(Color(0.5, 0.5, 0.5, 1), 0.8),
	rows = {
		{"material_spheres", "mirror_floor", "plates", "furnace"},
		{"reflection_garden", "reflection_compare"},
		{"pbr_parameters"},
	},
}
