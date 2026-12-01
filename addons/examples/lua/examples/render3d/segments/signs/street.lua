local Vec3 = import("goluwa/structs/vec3.lua")
local common = import("lua/examples/render3d/segments/signs/common.lua")
local WHITE = {0.95, 0.95, 0.93}
local BLUE = {0.05, 0.27, 0.62}
local RED = {0.78, 0.06, 0.06}
return {
	title = "Street signs",
	lines = {
		"pole signs, a street name plate and a house number drawn in 2d into the sign's textures",
		"text and shapes are printed, embossed into the normal map or extruded as geometry",
	},
	size = Vec3(10, 3.5, 5),
	build = function(seg)
		common.Wall(seg, 9, 3.2, Vec3(0, 0, -2))
		common.Place(
			seg,
			"street_name",
			{
				size = {0.9, 0.26},
				radius = 0.02,
				color = BLUE,
				border = {margin = 0.012, width = 0.01, color = WHITE},
				layers = {
					{text = "PHỐ HÀNG BÔNG", size = 0.07, y = 0.02, fit = 0.8, color = WHITE},
					{text = "Q. HOÀN KIẾM", size = 0.03, y = -0.075, color = WHITE},
				},
			},
			Vec3(0.8, 2.85, -2)
		)
		common.Place(
			seg,
			"house_number",
			{
				size = {0.24, 0.18},
				radius = 0.015,
				color = BLUE,
				border = {margin = 0.008, width = 0.006, color = WHITE, height = 0.0015},
				layers = {{text = "12", size = 0.09, color = WHITE, mode = "emboss", depth = 0.0015}},
			},
			Vec3(2.6, 2.7, -2)
		)
		common.Place(
			seg,
			"stop",
			{
				shape = "octagon",
				size = {0.75, 0.75},
				color = RED,
				border = {margin = 0.012, width = 0.02, color = WHITE},
				layers = {{text = "STOP", size = 0.2, fit = 0.6, color = WHITE}},
				post = 2.1,
			},
			Vec3(-3.5, 0, 0.5)
		)
		common.Place(
			seg,
			"no_entry",
			{
				shape = "circle",
				size = {0.6, 0.6},
				color = RED,
				layers = {{shape = "rect", w = 0.44, h = 0.1, color = WHITE}},
				post = 2.1,
			},
			Vec3(-1.8, 0, 0.5)
		)
		common.Place(
			seg,
			"parking",
			{
				size = {0.6, 0.6},
				radius = 0.04,
				color = BLUE,
				border = {margin = 0.012, width = 0.012, color = WHITE},
				layers = {{text = "P", size = 0.38, color = WHITE}},
				post = 2.1,
			},
			Vec3(-0.1, 0, 0.5)
		)
		common.Place(
			seg,
			"give_way",
			{
				shape = "triangle_down",
				size = {0.8, 0.8 * math.sqrt(3) / 2},
				color = WHITE,
				border = {margin = 0, width = 0.08, color = RED},
				post = 2.1,
			},
			Vec3(1.6, 0, 0.5)
		)
		common.Place(
			seg,
			"direction",
			{
				size = {1.2, 0.3},
				radius = 0.03,
				color = {0.0, 0.42, 0.25},
				border = {margin = 0.01, width = 0.01, color = WHITE},
				layers = {
					{text = "BẮC NINH", size = 0.08, x = -0.5, align = "left", color = WHITE},
					{text = "12 km", size = 0.06, x = 0.3, align = "right", color = WHITE},
					{
						shape = "arrow",
						length = 0.16,
						width = 0.04,
						head = 0.1,
						head_length = 0.07,
						x = 0.44,
						color = WHITE,
					},
				},
				post = 2.4,
			},
			Vec3(3.4, 0, 0.5)
		)
	end,
}
