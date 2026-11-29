local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local system = import("goluwa/system.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Flicker room",
	lines = {"a dark room lit through a thin roof gap, with moving objects", "the point light switches on and off every 2 s"},
	size = Vec3(18, 7, 16),
	build = function(seg)
		local w, h, d, t, gap = 18, 7, 16, 0.4, 0.3
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("front", Vec3(0, h / 2, d / 2), Vec3(w, h, t), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		local seg_x, seg_z = (w - gap) / 2, (d - gap) / 2
		local off_x, off_z = w / 2 - seg_x / 2, d / 2 - seg_z / 2
		seg:Box("roof_back", Vec3(0, h, -off_z), Vec3(w, t, seg_z), m.white)
		seg:Box("roof_front", Vec3(0, h, off_z), Vec3(w, t, seg_z), m.white)
		seg:Box("roof_left", Vec3(-off_x, h, 0), Vec3(seg_x, t, gap), m.white)
		seg:Box("roof_right", Vec3(off_x, h, 0), Vec3(seg_x, t, gap), m.white)
		seg:Box("pillar", Vec3(-4, 1.75, -3), Vec3(1.2, 3.5, 1.2), m.blue)
		seg:Box("crate", Vec3(3, 0.6, 3.5), Vec3(1.2, 1.2, 1.2), m.orange)
		seg:Box("shelf", Vec3(0, 1.2, -7.2), Vec3(3, 2.4, 0.8), m.grey)
		seg:Sphere("ball", Vec3(1.5, 0.9, -3), 0.9, m.white)
		local light = seg:PointLight("light", Vec3(-7, 2.5, 6), gallery.colors.warm, 3000, 12)
		local slider = seg:Shape(
			"Box",
			{
				Name = "slider",
				Position = Vec3(0, 0.8, 2),
				Size = Vec3(1.6, 1.6, 1.6),
				Material = m.red,
				Collision = false,
				RigidBody = false,
			}
		)
		local orbiter = seg:Shape(
			"Sphere",
			{
				Name = "orbiter",
				Position = Vec3(0, 1.5, 0),
				Radius = 0.6,
				Material = gallery.Material(Color(0.9, 0.9, 0.9, 1), 0.4),
				Collision = false,
				RigidBody = false,
			}
		)

		seg:Update("movers", function()
			local time = system.GetElapsedTime()
			slider.transform:SetPosition(Vec3(math.sin(time * 0.5) * 4, 0.8, 1))
			orbiter.transform:SetPosition(Vec3(math.cos(time * 0.8) * 3.5, 1.5 + math.sin(time * 1.7) * 0.8, math.sin(time * 0.8) * 3.5))
		end)

		-- harnesses remove this listener and switch the light themselves
		seg:Update("light", function()
			light:SetLumen(system.GetElapsedTime() % 4 < 2 and 3000 or 0)
		end)
	end,
}
