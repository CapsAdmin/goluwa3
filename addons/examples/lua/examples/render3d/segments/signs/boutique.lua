local Vec3 = import("goluwa/structs/vec3.lua")
local common = import("lua/examples/render3d/segments/signs/common.lua")
local WHITE = {0.96, 0.96, 0.94}
local GOLD = {0.86, 0.66, 0.3}
local BLACK = {0.05, 0.05, 0.05}

local function raised(layer)
	layer.color = layer.color or WHITE
	layer.roughness = 0.3
	layer.side = GOLD
	layer.side_metallic = 1
	layer.side_roughness = 0.25
	layer.mode = "extrude"
	return layer
end

return {
	title = "Boutique front",
	lines = {
		"a shop front with a marble look box sign: white raised letters with gold returns, a printed address",
		"and a band of gold raised letters over the shop opening",
	},
	size = Vec3(10, 7, 6),
	build = function(seg)
		common.Facade(seg, "plaster_cream")
		local layers = common.MarbleVeins(4, 4.4, 2.5, {0.62, 0.62, 0.6})

		for _, layer in ipairs{
			raised{shape = "ring", radius = 0.36, width = 0.04, y = 0.66, depth = 0.035},
			raised{text = "FM", size = 0.27, y = 0.66, depth = 0.035},
			raised{text = "FOR MEN", size = 0.42, y = -0.08, spacing = 0.05, depth = 0.05},
			raised{text = "BOUTIQUE", size = 0.17, y = -0.55, spacing = 0.15, depth = 0.035},
			{
				text = "ĐC: 223 Trần Hưng Đạo - Tiền An - Bắc Ninh",
				size = 0.1,
				x = -2.15,
				y = -1.08,
				align = "left",
				color = BLACK,
			},
			{
				text = "Hotline: 0912 345 678",
				size = 0.09,
				x = 2.15,
				y = -1.08,
				align = "right",
				color = BLACK,
			},
		} do
			layers[#layers + 1] = layer
		end

		common.Place(
			seg,
			"main",
			{
				size = {4.6, 2.7},
				thickness = 0.12,
				color = {0.9, 0.9, 0.88},
				roughness = 0.2,
				border = {margin = 0, width = 0.06, color = BLACK, roughness = 0.4},
				back_material = "metal_painted_green",
				layers = layers,
			},
			Vec3(0, 4.85, -1.9)
		)
		common.Place(
			seg,
			"band",
			{
				size = {4.4, 0.5},
				thickness = 0.06,
				color = {0.86, 0.8, 0.66},
				roughness = 0.5,
				layers = {
					{
						text = "GIÀY DÉP - PHỤ KIỆN THỜI TRANG",
						size = 0.2,
						fit = 4.1,
						color = GOLD,
						roughness = 0.25,
						metallic = 1,
						mode = "extrude",
						depth = 0.03,
					},
				},
			},
			Vec3(0, 3.15, -1.9)
		)
	end,
}
