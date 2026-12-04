local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
local THICKNESSES = {0.3, 0.15, 0.08, 0.04, 0.02, 0.01, 0.005}
return {
	title = "Pole room",
	lines = {
		"a sealed dark room lit only by a large emissive panel on the back wall",
		"two rows of poles from 30 cm down to 5 mm cast soft shadows toward the camera",
	},
	size = Vec3(10, 5, 9),
	build = function(seg)
		local w, h, d, t = 10, 5, 9, 0.4
		-- dark walls keep the bounce light low, so the shadows are mostly the panel's
		local wall = gallery.Material(Color(0.3, 0.3, 0.3, 1), 0.9)
		seg:Box(
			"floor",
			Vec3(0, 0.05, 0),
			Vec3(w, 0.1, d),
			gallery.Material(Color(0.5, 0.5, 0.5, 1), 0.9)
		)
		seg:Box("roof", Vec3(0, h, 0), Vec3(w, t, d), wall)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), wall)
		seg:Box("front", Vec3(0, h / 2, d / 2), Vec3(w, h, t), wall)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), wall)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), wall)
		local panel_z = -d / 2 + t / 2 + 0.03
		seg:Box(
			"emitter",
			Vec3(0, 1.65, panel_z),
			Vec3(4, 2.5, 0.05),
			gallery.Emissive(Color(1, 0.95, 0.85, 1), 12)
		)

		for row, distance in ipairs{1, 2.5} do
			for i, thickness in ipairs(THICKNESSES) do
				local x = (i - (#THICKNESSES + 1) / 2) * 1.1
				seg:Box(
					"pole_" .. row .. "_" .. i,
					Vec3(x, 0.1 + 1, panel_z + distance),
					Vec3(thickness, 2, thickness),
					m.white
				)
			end
		end

		seg:Station(
			"view",
			Vec3(0, 1.7, d / 2 - 0.9),
			{"poles from 30 cm to 5 mm, a row 1 m and a row 2.5 m from the panel"}
		)
	end,
}
