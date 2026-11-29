local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Sealed room",
	lines = {"a room of one sided planes with no opening at all", "everything inside must stay black"},
	size = Vec3(8, 5.5, 8),
	build = function(seg)
		local fy, half, h = 1.5, 4, 4
		local top = fy + h

		for i, corner in ipairs{Vec2(-1, -1), Vec2(1, -1), Vec2(-1, 1), Vec2(1, 1)} do
			seg:Box("stilt_" .. i, Vec3(corner.x * (half - 0.2), fy / 2, corner.y * (half - 0.2)), Vec3(0.2, fy, 0.2), m.grey)
		end

		seg:Plane("floor", Vec3(0, fy, 0), Vec3(0, 1, 0), half, half, gallery.Material(Color(0.5, 0.5, 0.5, 1), 0.05))
		seg:Plane("roof", Vec3(0, top, 0), Vec3(0, -1, 0), half, half, m.white)
		seg:Plane("back", Vec3(0, fy + h / 2, -half), Vec3(0, 0, 1), half, h / 2, m.white)
		seg:Plane("front", Vec3(0, fy + h / 2, half), Vec3(0, 0, -1), half, h / 2, m.white)
		seg:Plane("left", Vec3(-half, fy + h / 2, 0), Vec3(1, 0, 0), half, h / 2, m.white)
		seg:Plane("right", Vec3(half, fy + h / 2, 0), Vec3(-1, 0, 0), half, h / 2, m.white)
		seg:Sphere("floor_ball", Vec3(2.5, fy + 0.45, 2.8), 0.5, gallery.Material(Color(0.9, 0.9, 0.9, 1), 0.15))
	end,
}
