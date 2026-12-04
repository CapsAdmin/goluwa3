return {
	scene = "examples/render3d/fog_cube_shell",
	views = {
		close = {
			climate = {
				aerosol_visibility = 3000,
				ground_fog_visibility = 120,
			},
			ev = 3.000000181537254,
			fov = 1.2217304763960306,
			latitude = 21.1777703,
			longitude = 106.070245,
			note = "shafts from close by, the fog in front of the gaps",
			pos = Vec3(9, 4, 14),
			rot = Quat(0.06652793, 0.2999733, -0.020976176, 0.9513937),
			time = 1795033497.5,
		},
		shafts = {
			climate = {
				aerosol_visibility = 3000,
				ground_fog_visibility = 120,
			},
			ev = 3.000000181537254,
			fov = 0.6981317007977318,
			latitude = 21.1777703,
			longitude = 106.070245,
			note = "an emissive cube in a ball of cubes, its light leaking out through the gaps; fog_cube_light point or area swaps the light",
			pos = Vec3(0, 8.7, 45),
			rot = Quat(-0.026176948, 0, 0, 0.99965732),
			time = 1795033497.5,
		},
	},
}
