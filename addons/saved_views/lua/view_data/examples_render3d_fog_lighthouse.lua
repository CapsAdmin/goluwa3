return {
	scene = "examples/render3d/fog_lighthouse",
	views = {
		["below the tower"] = {
			climate = {
				aerosol_visibility = 4000,
				ground_fog_visibility = 1500,
			},
			ev = -1.9999999378951525,
			fov = 1.0471975511965976,
			latitude = 21.1777703,
			longitude = 106.070245,
			note = "the tower and the beam leaving the lantern from the rocks",
			pos = Vec3(25, 6, 40),
			rot = Quat(0.1511041, 0.25563255, -0.040488218862836219, 0.9540337),
			time = 1795033497.5,
		},
		["from the sea"] = {
			climate = {
				aerosol_visibility = 4000,
				ground_fog_visibility = 1500,
			},
			ev = -3.9999999378951525,
			fov = 0.7853981633974483,
			latitude = 21.1777703,
			longitude = 106.070245,
			note = "two narrow beams sweep over the sea every 10 s (fog_lighthouse_period), lit fog shows only where they turn",
			pos = Vec3(0, 4, 220),
			rot = Quat(0.026176948, 0, 0, 0.99965732),
			time = 1795033497.5,
		},
	},
}
