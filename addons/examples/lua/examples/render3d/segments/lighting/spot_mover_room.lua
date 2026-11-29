local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local system = import("goluwa/system.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Spot tracking room",
	lines = {"a narrow spot follows a bouncing ball that changes colour", "the room is lit only by what the ball bounces"},
	size = Vec3(10, 6, 10),
	build = function(seg)
		local w, h, d, t = 10, 6, 10, 0.4
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.white)
		seg:Box("roof", Vec3(0, h, 0), Vec3(w, t, d), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("front", Vec3(0, h / 2, d / 2), Vec3(w, h, t), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("pillar", Vec3(3.5, 1.5, -3.5), Vec3(1, 3, 1), m.white)
		local spot_position = Vec3(0, h - t / 2 - 0.1, 0)
		local spot = seg:SpotLight("spot", spot_position, -90, 0, gallery.colors.neutral, 4000, 10, 6, 12)
		local mover_material = gallery.Material(Color(1, 1, 1, 1), 0.5)
		local mover = seg:Shape(
			"Sphere",
			{
				Name = "mover",
				Position = Vec3(2, 1.2, 0),
				Radius = 0.7,
				Material = mover_material,
				Collision = false,
				RigidBody = false,
			}
		)

		seg:Update("mover", function()
			local time = system.GetElapsedTime()
			local position = Vec3(
				math.cos(time * 0.6) * 2.5,
				1.2 + math.abs(math.sin(time * 1.5)) * 1.5,
				math.sin(time * 0.6) * 2.5
			)
			mover.transform:SetPosition(position)
			local dir = (position - spot_position):GetNormalized()
			spot.Owner.transform:SetRotation(QuatDeg3(math.deg(math.asin(dir.y)), math.deg(math.atan2(-dir.x, -dir.z)), 0))
			mover_material:SetColorMultiplier(Color.FromHSV(time * 0.15, 0.9, 1))
		end)
	end,
}
