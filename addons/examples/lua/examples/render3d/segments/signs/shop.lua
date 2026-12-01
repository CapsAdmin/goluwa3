local Vec3 = import("goluwa/structs/vec3.lua")
local common = import("lua/examples/render3d/segments/signs/common.lua")
return {
	title = "Shop signs",
	lines = {
		"a lightbox whose printed face glows, raised letters on a plate, lit channel letters on the wall",
		"and an embossed brass plaque; the lightbox text is outlined, the raised letters and the plaque are metal",
	},
	size = Vec3(10, 4.5, 5),
	build = function(seg)
		common.Wall(seg, 9, 4.2, Vec3(0, 0, -2))
		common.Place(
			seg,
			"lightbox",
			{
				size = {2.4, 0.6},
				thickness = 0.12,
				color = {0.98, 0.86, 0.2},
				glow = 0.8,
				layers = {
					{
						text = "PHỞ GÀ",
						size = 0.26,
						x = -0.25,
						color = {0.75, 0.05, 0.04},
						emissive = 0.8,
						outline = {width = 0.012, color = {1, 1, 1}},
					},
					{
						shape = "circle",
						radius = 0.2,
						x = 0.85,
						color = {0.75, 0.05, 0.04},
						emissive = 0.8,
					},
					{text = "24h", size = 0.1, x = 0.85, color = {0.98, 0.86, 0.2}, emissive = 0.8},
				},
			},
			Vec3(-2.3, 3.3, -2)
		)
		common.Place(
			seg,
			"raised",
			{
				size = {2.2, 0.5},
				thickness = 0.02,
				color = {0.12, 0.13, 0.14},
				roughness = 0.6,
				layers = {
					{
						text = "CAFÉ SỮA ĐÁ",
						size = 0.2,
						color = {0.86, 0.68, 0.3},
						roughness = 0.3,
						metallic = 1,
						mode = "extrude",
						depth = 0.02,
					},
				},
			},
			Vec3(2.3, 3.3, -2)
		)
		common.Place(
			seg,
			"channel",
			{
				shape = "none",
				size = {2.6, 0.5},
				layers = {
					{
						text = "KHÁCH SẠN",
						size = 0.36,
						color = {0.95, 0.12, 0.1},
						side = {0.15, 0.15, 0.16},
						mode = "extrude",
						depth = 0.06,
						emissive = 3,
					},
				},
			},
			Vec3(0, 2.2, -2)
		)
		common.Place(
			seg,
			"plaque",
			{
				size = {0.42, 0.3},
				radius = 0.01,
				thickness = 0.006,
				color = {0.72, 0.55, 0.25},
				roughness = 0.35,
				metallic = 1,
				border = {margin = 0.012, width = 0.006, color = {0.72, 0.55, 0.25}, height = 0.002},
				layers = {
					{
						text = "SỐ 37",
						size = 0.06,
						y = 0.05,
						color = {0.6, 0.45, 0.2},
						metallic = 1,
						mode = "emboss",
						depth = 0.002,
					},
					{
						text = "NHÀ SỐ 37 HÀNG BẠC",
						size = 0.022,
						y = -0.06,
						fit = 0.34,
						color = {0.6, 0.45, 0.2},
						metallic = 1,
						mode = "emboss",
						depth = 0.0015,
					},
				},
			},
			Vec3(3.2, 1.5, -2)
		)
	end,
}
