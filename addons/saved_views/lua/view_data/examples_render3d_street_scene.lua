return {
	scene = "examples/render3d/street_scene",
	views = {
		["fog moving emitters"] = {
			climate = {
				ground_fog_visibility = 30,
				wind = Vec3(2, 0, 0.6),
			},
			ev = 8.856,
			fov = 1.5707963267949,
			latitude = -29.813806,
			longitude = 106.070245,
			note = "fog noise near thin moving emitters",
			pos = Vec3(32.296768, 3.557891, -41.073591),
			rot = Quat(-0.103110, -0.828588, -0.162506, 0.525740),
			time = 1797620951.8676,
		},
		["fog still emitters"] = {
			climate = {
				ground_fog_visibility = 30,
				wind = Vec3(2, 0, 0.6),
			},
			ev = 7.740,
			fov = 1.5707963267949,
			latitude = -29.813806,
			longitude = 106.070245,
			note = "fog noise near thin still emitters",
			pos = Vec3(32.686386, 3.539571, -16.845192),
			rot = Quat(-0.008093, -0.847862, -0.012946, 0.529997),
			time = 1797620951.8676,
		},
	},
}
