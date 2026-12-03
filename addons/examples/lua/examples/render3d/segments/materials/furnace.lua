local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
return {
	title = "White furnace",
	lines = {
		"a sealed room of uniformly emissive 50% grey walls",
		"white metal (top) and dielectric (bottom) spheres from smooth to rough should all vanish into it",
	},
	size = Vec3(16.4, 6.4, 12.4),
	build = function(seg)
		local w, d, h, t = 16, 12, 6, 0.2
		local wall = Material.FromConfig{
			Roughness = 1,
			Metallic = 0,
			SpecularMultiplier = 0,
			ColorMultiplier = Color(0.5, 0.5, 0.5, 1),
			AlbedoAlphaIsEmissive = true,
			EmissiveMultiplier = Color(1, 1, 1, 1),
		}
		seg:Box("floor", Vec3(0, -t / 2 + 0.01, 0), Vec3(w + 2 * t, t, d + 2 * t), wall)
		seg:Box("ceiling", Vec3(0, h + t / 2, 0), Vec3(w + 2 * t, t, d + 2 * t), wall)
		seg:Box("wall_left", Vec3(-w / 2 - t / 2, h / 2, 0), Vec3(t, h, d), wall)
		seg:Box("wall_right", Vec3(w / 2 + t / 2, h / 2, 0), Vec3(t, h, d), wall)
		seg:Box("wall_front", Vec3(0, h / 2, d / 2 + t / 2), Vec3(w, h, t), wall)
		seg:Box("wall_back", Vec3(0, h / 2, -d / 2 - t / 2), Vec3(w, h, t), wall)

		for column = 0, 4 do
			for row = 0, 1 do
				seg:Shape(
					"Sphere",
					{
						Name = "sphere_" .. column .. "_" .. row,
						Position = Vec3((2 - column) * 2.6, 3.6 - row * 2.2, -3),
						Radius = 0.9,
						Material = Material.FromConfig{Roughness = column / 4, Metallic = row == 0 and 1 or 0},
						Collision = false,
						RigidBody = false,
					}
				)
			end
		end

		seg:Station("inside", Vec3(0, 0, 3), {"sealed: gallery.Goto another segment to leave"})
	end,
}
