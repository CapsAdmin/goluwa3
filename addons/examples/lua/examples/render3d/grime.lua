local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
import("lua/saved_views.lua").SetScene()
return gallery.Build{
	name = "grime",
	directory = "lua/examples/render3d/segments/grime/",
	ground = gallery.Material(Color(0.4, 0.4, 0.38, 1), 0.9),
	rows = {
		{"wall_base", "ledges", "contact", "placed"},
		{"edges", "shelter", "ground", "tiles"},
		{"lod"},
	},
}
