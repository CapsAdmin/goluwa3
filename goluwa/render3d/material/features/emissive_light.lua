return {
	name = "emissive_light",
	category = "Emission",
	params = {
		{
			name = "EmissiveLightIndex",
			default = -1.0,
			storable = false,
			callback = "InvalidateEmissiveLightIndex",
			getter = "get_emissive_light_index",
		},
	},
	material_init = [[
		#ifdef EMISSIVE_LIGHTS
		s.emissive *= get_emissive_light_factor(EMISSIVE_LIGHTS, int(get_emissive_light_index()), normalize(get_surface_camera_position() - s.world_pos), s.geometric_N);
		#endif
	]],
}
