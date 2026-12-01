local Vec3 = import("goluwa/structs/vec3.lua")
local signs = import("lua/props/signs.lua")
local common = import("lua/examples/render3d/segments/signs/common.lua")
local WHITE = {0.97, 0.96, 0.92}
local YELLOW = {0.98, 0.8, 0.15}
local RED = {0.8, 0.05, 0.06}

local function text(str, size, y, color, depth, bold, extra)
	local layer = {
		text = str,
		size = size,
		y = y,
		color = color,
		outline = bold and {width = size * 0.04, color = color} or nil,
		mode = depth > 0 and "extrude" or "print",
		depth = depth,
		side = {color[1] * 0.7, color[2] * 0.7, color[3] * 0.7},
	}

	for key, value in pairs(extra or {}) do
		layer[key] = value
	end

	return layer
end

return {
	title = "Phone shop front",
	lines = {
		"a red printed panel sign framed by a checkered strip of lit and unlit cells",
		"heavy lines stand out further than the light line, made heavy by extruding an outline in their own colour; the address is printed",
	},
	size = Vec3(10, 7, 6),
	build = function(seg)
		common.Facade(seg, "plaster_white")
		local off, on = signs.Checker(
			5.4,
			2.9,
			0.015,
			2,
			0.035,
			{color = WHITE, emissive = 2.5, roughness = 0.2},
			{color = {0.55, 0.03, 0.04}}
		)
		common.Place(
			seg,
			"main",
			{
				size = {5.4, 2.9},
				thickness = 0.1,
				color = RED,
				roughness = 0.35,
				layers = {
					off,
					on,
					text("THƯỜNG DƯƠNG MOBILE", 0.17, 1.07, YELLOW, 0.05, true, {x = -0.35}),
					text("PHỤ KIỆN GIÁ RẺ", 0.32, 0.5, WHITE, 0.05, true, {spacing = 0.15}),
					text("MUA BÁN SỬA CHỮA", 0.18, -0.1, YELLOW, 0.05, true, {spacing = 0.06}),
					text(
						"THAY MÀN HÌNH - ÉP KÍNH - DÁN CƯỜNG LỰC",
						0.16,
						-0.56,
						WHITE,
						0.015,
						false,
						{fit = 4.7}
					),
					text(
						"ĐC: 290 Trần Hưng Đạo - TP. Bắc Ninh",
						0.08,
						-1.13,
						YELLOW,
						0,
						false,
						{x = -2.5, align = "left"}
					),
					text(
						"ĐT: 0912 000 111 - 0987 000 222",
						0.08,
						-1.13,
						YELLOW,
						0,
						false,
						{x = 2.5, align = "right"}
					),
				},
			},
			Vec3(0, 4.65, -1.9)
		)
	end,
}
