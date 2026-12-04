return {
	scene = "examples/render3d/fog_city",
	views = {
		["from 1 km"] = {
			climate = {
				aerosol_visibility = 6000.000000000001,
				ground_fog_visibility = 2500,
			},
			ev = -2.9999999378951525,
			fov = 0.20943951023931956,
			latitude = 21.1777703,
			longitude = 106.070245,
			note = "the lit ball of cubes in a city of blocks across 1 km of hazy night",
			pos = Vec3(0, 9.7, 1000),
			rot = Quat(-0.0026179909, 0, 0, 0.9999966),
			time = 1795033497.5,
		},
		["in the city"] = {
			climate = {
				aerosol_visibility = 6000.000000000001,
				ground_fog_visibility = 2500,
			},
			ev = -1.000000057327549,
			fov = 1.2217304763960306,
			latitude = 21.1777703,
			longitude = 106.070245,
			note = "the shafts above the blocks from a street near the ball",
			pos = Vec3(30, 2, 90),
			rot = Quat(0.069159697, 0.13020824, -0.009105047, 0.98902975),
			time = 1795033497.5,
		},
	},
}
