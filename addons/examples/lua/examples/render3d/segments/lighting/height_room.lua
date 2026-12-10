local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")
local Material = import("goluwa/render3d/material/material.lua")
local gallery = import("lua/examples/gallery.lua")
local m = gallery.materials
return {
	title = "Height room",
	lines = {
		"a tessellated cobble floor and a ridged back wall",
		"lit by an emissive strip on the right wall",
	},
	size = Vec3(12, 5, 12),
	build = function(seg)
		local w, h, d, t = 12, 5, 12, 0.4
		local cobbles = Material.FromConfig{
			Color = Color(0.55, 0.5, 0.45, 1),
			Roughness = 0.85,
			HeightTexture = Material.ResolveTexture([[
				float2 cell = uv * 3.0;
				float2 c = frac(cell) - 0.5;
				float stone = 1.0 - smoothstep(0.3, 0.48, max(abs(c.x), abs(c.y)));
				float bumps = sin(uv.x * 41.0) * sin(uv.y * 37.0);
				return float4(stone * (0.8 + 0.2 * bumps));
			]]),
			HeightScale = 0.03,
			HeightTessellate = true,
		}
		local ridges = Material.FromConfig{
			Color = Color(0.75, 0.72, 0.68, 1),
			Roughness = 0.6,
			HeightTexture = Material.ResolveTexture([[
				float ridge = abs(frac(uv.x * 9.0) - 0.5) * 2.0;
				return float4(smoothstep(0.2, 0.8, ridge));
			]]),
			HeightScale = 0.05,
			HeightTessellate = true,
		}
		seg:Plane(
			"floor",
			Vec3(0, 0.11, 0),
			Vec3(0, 1, 0),
			w / 2 - t / 2,
			d / 2 - t / 2,
			cobbles,
			24
		)
		seg:Plane(
			"ridged_back",
			Vec3(0, h / 2, -d / 2 + t / 2 + 0.01),
			Vec3(0, 0, 1),
			w / 2 - t / 2,
			h / 2,
			ridges,
			24
		)
		seg:Box("base", Vec3(0, 0.05, 0), Vec3(w, 0.1, d), m.grey)
		seg:Box("roof", Vec3(0, h, 0), Vec3(w, t, d), m.white)
		seg:Box("back", Vec3(0, h / 2, -d / 2), Vec3(w, h, t), m.white)
		seg:Box("left", Vec3(-w / 2, h / 2, 0), Vec3(t, h, d), m.red)
		seg:Box("right", Vec3(w / 2, h / 2, 0), Vec3(t, h, d), m.white)
		seg:Box("front_left", Vec3(-w / 4 - 0.75, h / 2, d / 2), Vec3(w / 2 - 1.5, h, t), m.white)
		seg:Box("front_right", Vec3(w / 4 + 0.75, h / 2, d / 2), Vec3(w / 2 - 1.5, h, t), m.white)
		seg:Box("front_top", Vec3(0, h - 0.75, d / 2), Vec3(3, 1.5, t), m.white)
		seg:Box(
			"lamp",
			Vec3(w / 2 - t / 2 - 0.1, h - 1, 0),
			Vec3(0.1, 0.3, d - 3),
			gallery.Emissive(Color(0.7, 0.85, 1, 1), 12)
		)
		seg:Sphere("ball", Vec3(2, 1, -1), 0.8, gallery.Material(Color(0.9, 0.9, 0.9, 1), 0.3, 1))
		seg:Box("block", Vec3(-2.5, 0.9, -2), Vec3(1.2, 1.6, 1.2), m.blue)
	end,
}
