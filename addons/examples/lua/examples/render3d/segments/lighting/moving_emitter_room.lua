local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local system = import("goluwa/system.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Moving emitter room",
	lines = {"a sealed room lit only by a small emissive sphere flying around"},
	size = Vec3(12, 6, 12),
	build = function(seg)
		local w, h, d, t = 12, 6, 12, 0.4
		seg:Box("floor", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.white)
		seg:Box("roof", Vec3(0, h, 0), Vec3(w, t, d), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("front", Vec3(0, h / 2, d / 2), Vec3(w, h, t), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.red)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.green)
		seg:Box("pillar_a", Vec3(-2.5, 1.5, -2), Vec3(1.2, 3, 1.2), m.white)
		seg:Box("pillar_b", Vec3(2.5, 1, 2), Vec3(1.2, 2, 1.2), m.white)
		seg:Sphere("chrome", Vec3(0, 1, 0), 1, m.chrome)
		local emitter = seg:Shape(
			"Sphere",
			{
				Name = "emitter",
				Position = Vec3(0, 3, 0),
				Radius = 0.2,
				Material = gallery.Emissive(Color(1, 0.8, 0.55, 1), 60),
				Collision = false,
				RigidBody = false,
			}
		)

		seg:Update("emitter", function()
			local time = system.GetElapsedTime()
			emitter.transform:SetPosition(
				Vec3(
					math.sin(time * 0.7) * (w / 2 - 1),
					3 + math.sin(time * 1.3) * 1.8,
					math.sin(time * 0.9 + 1) * (d / 2 - 1)
				)
			)
		end)
	end,
}
