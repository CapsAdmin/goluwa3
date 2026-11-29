local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
return {
	title = "Lumen scale",
	lines = {"unshadowed point lights from a 1 lm candle to a 10000 lm stage light", "each under a white panel on a dark pedestal"},
	size = Vec3(64, 5, 6),
	build = function(seg)
		local dark = gallery.Material(Color(0.12, 0.12, 0.12, 1), 0.95)
		local white = gallery.Material(Color(0.85, 0.85, 0.85, 1), 0.8)

		for _, info in ipairs{
			{"candle", -30, 1, Color(1, 0.6, 0.2, 1)},
			{"nightlight", -20, 10, Color(0.4, 0.8, 1, 1)},
			{"incandescent_40w", -10, 450, Color(1, 0.9, 0.7, 1)},
			{"incandescent_60w", 0, 850, Color(1, 0.92, 0.82, 1)},
			{"led", 10, 1000, Color(1, 1, 1, 1)},
			{"headlight", 20, 2500, Color(0.9, 0.95, 1, 1), 2, 4},
			{"stage", 30, 10000, Color(1, 0.8, 0.4, 1), 2, 4},
		} do
			local name, x, lumen, color = info[1], info[2], info[3], info[4]
			local pedestal, panel = info[5] or 1.5, info[6] or 3
			local light_y = pedestal + 0.8
			seg:Box(name .. "_pedestal", Vec3(x, pedestal / 2, 0), Vec3(pedestal, pedestal, pedestal), dark)
			seg:Box(name .. "_panel", Vec3(x, light_y + 1.2, 0), Vec3(panel, 0.1, panel), white)
			local light = seg:Entity(name .. "_light", Vec3(x, light_y, 0)):AddComponent("light_point")
			light:SetColor(color)
			light:SetLumen(lumen)
			seg:Station(name, Vec3(x, 0, 3.5), {name:gsub("_", " ") .. ", " .. lumen .. " lm"})
		end
	end,
}
