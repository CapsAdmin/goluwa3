local Vec3 = import("goluwa/structs/vec3.lua")
local assets = import("goluwa/assets.lua")
local gallery = import("lua/examples/gallery.lua")
return {
	title = "Textured room",
	lines = {"concrete, oak, rusted iron, aluminium, rubber, steel, chrome and ceramic", "under one shadowed point light"},
	size = Vec3(12, 4.5, 10),
	build = function(seg)
		local w, h, d = 12, 4.5, 10

		local function material(name)
			return assets.Load("materials/examples/" .. name .. ".lua")
		end

		seg:Room(w, h, d, material("concrete"))
		seg:Box("floor_boards", Vec3(0, 0.12, 0), Vec3(w - 0.4, 0.04, d - 0.4), material("wood_oak"))
		seg:Box("cabinet", Vec3(-4, 1.2, -3.6), Vec3(2.4, 2.4, 1.6), material("rusted_iron"))
		seg:Box("pillar", Vec3(1.5, h / 2, -1), Vec3(0.5, h, 0.5), material("brushed_aluminum"))
		seg:Box("mat", Vec3(3, 0.16, 1.5), Vec3(3, 0.04, 2), material("black_rubber"))
		seg:Box("crate", Vec3(-1.5, 0.6, 1), Vec3(1.2, 1, 1.2), material("weathered_steel"))
		seg:Sphere("chrome", Vec3(3.5, 0.9, -2.5), 0.75, material("smudged_chrome"))
		seg:Sphere("ceramic", Vec3(-3.5, 0.7, 2), 0.55, material("blue_ceramic"))
		seg:PointLight("light", Vec3(-2, h - 0.6, -1), gallery.colors.warm, 1800, 14)
	end,
}
