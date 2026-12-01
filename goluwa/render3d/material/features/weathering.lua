return {
	name = "weathering",
	category = "Weather",
	params = {
		{name = "Grime", default = 0.0, getter = "get_grime"},
	},
	surface_members = [[
		float grime;
	]],
	surface_default = [[
		s.grime = 0.0;
	]],
	material_init = [[
		s.grime = get_grime();
	]],
}
