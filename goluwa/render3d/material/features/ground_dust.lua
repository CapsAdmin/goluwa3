return {
	name = "ground_dust",
	category = "Weather",
	params = {
		{name = "GroundDust", default = 1.0, getter = "get_ground_dust"},
	},
	surface_members = [[
		float ground_dust;
	]],
	surface_default = [[
		s.ground_dust = 1.0;
	]],
	material_init = [[
		s.ground_dust = get_ground_dust();
	]],
}
