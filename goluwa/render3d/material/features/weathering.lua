local Color = import("goluwa/structs/color.lua")
return {
	name = "weathering",
	category = "Weather",
	block = "own",
	active = function(material)
		return material.Grime > 0
	end,
	params = {
		-- how readily the surface takes dirt; the instance's weathering age decides how much it has
		{name = "Grime", default = 0.0, getter = "get_grime"},
		-- what shows where the surface chips off with age, and how much of it does
		{name = "ChipColor", kind = "vec4", default = Color(0.4, 0.4, 0.39, 1.0)},
		{name = "Chipping", default = 0.0, getter = "get_chipping"},
		-- how readily moss and algae take hold where water stays
		{name = "Moss", default = 0.0, getter = "get_moss"},
		-- how much the green channel of the roughness texture counts as cavity (procedural textures bake their relief there)
		{name = "TextureCavity", default = 0.0, getter = "get_texture_cavity_scale"},
	},
	surface_members = [[
		float grime;
		float chipping;
		float moss;
		float texture_cavity;
		float3 chip_color;
	]],
	surface_default = [[
		s.grime = 0.0;
		s.chipping = 0.0;
		s.moss = 0.0;
		s.texture_cavity = 0.0;
		s.chip_color = float3(0.5);
	]],
	material_init = [[
		s.grime = get_grime();
		s.chipping = get_chipping();
		s.moss = get_moss();
		s.texture_cavity = get_texture_cavity_scale();
		s.chip_color = weathering_model.ChipColor.rgb;
	]],
}
