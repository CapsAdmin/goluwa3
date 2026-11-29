local Vec3 = import("goluwa/structs/vec3.lua")
local Vec2 = import("goluwa/structs/vec2.lua")
local Color = import("goluwa/structs/color.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Single sided room",
	lines = {
		"a room on stilts built from one sided planes",
		"sun through a roof slot and a small hole, a pipe and beams right under the roof",
		"a scaffold far above shades the roof",
	},
	size = Vec3(24, 23, 34),
	center = Vec3(7.8, 0, 13),
	build = function(seg)
		local fy, half, h, slot_x, slot = 1.5, 4, 4, -1, 0.4
		local top = fy + h

		for i, corner in ipairs{Vec2(-1, -1), Vec2(1, -1), Vec2(-1, 1), Vec2(1, 1)} do
			seg:Box("stilt_" .. i, Vec3(corner.x * (half - 0.2), fy / 2, corner.y * (half - 0.2)), Vec3(0.2, fy, 0.2), m.grey)
		end

		seg:Plane("floor", Vec3(0, fy, 0), Vec3(0, 1, 0), half, half, gallery.Material(Color(0.5, 0.5, 0.5, 1), 0.05))
		local left_end, right_start = slot_x - slot / 2, slot_x + slot / 2
		seg:Plane("roof_left", Vec3((-half + left_end) / 2, top, 0), Vec3(0, -1, 0), (left_end + half) / 2, half, m.white)
		seg:Plane("roof_right", Vec3((right_start + half) / 2, top, 0), Vec3(0, -1, 0), (half - right_start) / 2, half, m.white)
		seg:Plane("back", Vec3(0, fy + h / 2, -half), Vec3(0, 0, 1), half, h / 2, m.white)
		seg:Plane("left", Vec3(-half, fy + h / 2, 0), Vec3(1, 0, 0), half, h / 2, m.white)
		seg:Plane("right", Vec3(half, fy + h / 2, 0), Vec3(-1, 0, 0), half, h / 2, m.white)
		local hole_x, hole_y, hole = 1.5, fy + 1.6, 0.36
		local front_z = half
		seg:Plane("front_left", Vec3((-half + hole_x - hole) / 2, fy + h / 2, front_z), Vec3(0, 0, -1), (hole_x - hole + half) / 2, h / 2, m.white)
		seg:Plane("front_right", Vec3((hole_x + hole + half) / 2, fy + h / 2, front_z), Vec3(0, 0, -1), (half - hole_x - hole) / 2, h / 2, m.white)
		seg:Plane("front_below", Vec3(hole_x, (fy + hole_y - hole) / 2, front_z), Vec3(0, 0, -1), hole, (hole_y - hole - fy) / 2, m.white)
		seg:Plane("front_above", Vec3(hole_x, (hole_y + hole + top) / 2, front_z), Vec3(0, 0, -1), hole, (top - hole_y - hole) / 2, m.white)

		for i, z in ipairs{-2, 2} do
			seg:Box("beam_" .. i, Vec3(0, top, z), Vec3(half * 2, 0.35, 0.3), m.grey)
		end

		seg:Shape(
			"Capsule",
			{
				Name = "pipe",
				Position = Vec3(right_start + 0.4, top - 0.25, 0),
				Rotation = QuatDeg3(90, 0, 0),
				Radius = 0.12,
				Height = half * 2 - 0.2,
				Material = m.orange,
				RigidBody = gallery.static_body,
			}
		)
		seg:Sphere("wall_ball", Vec3(half, fy + 1.5, -1.5), 0.6, m.cyan)
		seg:Sphere("hole_ball", Vec3(hole_x, hole_y, front_z), 0.5, m.magenta)
		local blocker = seg:Shape(
			"Box",
			{
				Name = "hole_blocker",
				Position = Vec3(hole_x, hole_y, front_z),
				Size = Vec3(hole * 2, hole * 2, 0.02),
				Material = m.grey,
				Collision = false,
				RigidBody = false,
			}
		)
		blocker.visual:SetViewHidden(true)
		blocker.visual:SetRaycast(false)

		for i = -6, 6 do
			seg:Box("scaffold_" .. i, Vec3(10 + i * 1.5, top + 17, 15), Vec3(0.4, 0.4, 30), m.grey)
		end

		seg:Sphere("floor_ball", Vec3(2.5, fy + 0.45, 2.8), 0.5, gallery.Material(Color(0.9, 0.9, 0.9, 1), 0.15))
		seg:Station("room", Vec3(0, 0, half + 3), {"look in through the hole in the front wall"})
	end,
}
