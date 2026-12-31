return {
	FadeIn = 0.005,
	FadeOut = 0.03,
	Intensity = 0.5,
	Scale = 1,
	Speed = 1,
	-- the source follows the exposure of the camera all the way itself
	Daylight = 0,
	ColorA = {1, 1, 1, 1},
	ColorB = {1, 1, 1, 1},
	Params = {{Default = 0.011, Max = 0.5, Min = 0, Name = "Emissive"}},
	Source = [[
// a color laid over the surface that is as bright on the screen in the sun as in the dark
s.albedo *= 1.0 - fade;
s.metallic *= 1.0 - fade;
overlay_set_roughness(s, 1.0, fade);
s.emissive += l.color_a.rgb * fade * emissive * exp2(overlay_exposure_ev());
overlay_cover(s, fade);
]],
}
