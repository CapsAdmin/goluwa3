local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
import("lua/saved_views.lua").SetScene()
return gallery.Build{
	name = "lighting",
	directory = "lua/examples/render3d/segments/lighting/",
	ground = gallery.Material(Color(0.9, 0.9, 0.9, 1), 1, 1),
	rows = {
		{
			"cornell_box",
			"tunnel",
			"metal_stage",
			"colour_bleed",
			"partition",
			"lamp_hall",
			"tower",
		},
		{
			"lamp_room",
			"spot_room",
			"neighbours",
			"corridor",
			"desk_room",
			"single_sided_room",
			"sealed_ball_room",
			"street_lamps",
		},
		{
			"plane_room",
			"emitter_room",
			"cornell_reference",
			"tiny_emitter_room",
			"ceiling_gap_room",
			"moving_emitter_room",
			"spot_mover_room",
			"flicker_room",
		},
		{
			"textured_room",
			"height_room",
			"foliage_court",
			"bars_room",
			"glossy_room",
			"triangle_cloud_room",
		},
		{
			"emissive_doorway",
			"candle_room",
			"lumen_scale",
			"caustics",
			"pole_room",
			"grid_gap_room",
			"grid_tiny_room",
		},
		{"caves"},
	},
}
