local T = import("test/environment.lua")
local radiance_specular_helpers = import("test/radiance_specular_helpers.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local Entity = import("goluwa/entities/entity.lua")
local Material = import("goluwa/render3d/material/material.lua")
local weather = import("goluwa/render3d/weather/weather.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Color = import("goluwa/structs/color.lua")

T.Slow(T.Test3DRayTracing, "Graphics render3d radiance specular of metals matches the path tracer", function(draw)
	for _, case in ipairs{
		{0, 1, 0.05},
		{0.1, 1, 0.05},
		{0.3, 1, 0.05},
		{0.6, 1, 0.04},
		{1, 1, 0.04},
	} do
		local r = radiance_specular_helpers.Measure(draw, case[1], case[2], tonumber(os.getenv("FRAMES") or 90))
		logf(
			"radiance specular roughness %.2f metallic %d: raster/path %.3f, mean abs error %.1f%%\n",
			case[1],
			case[2],
			r.ratio,
			r.relative_error * 100
		)
		T(r.ratio)["~"](1, case[3])
	end
end)

T.Slow(T.Test3DRayTracing, "Graphics render3d light bounced off a metal floor keeps most of what the path tracer has", function(draw)
	local r = radiance_specular_helpers.Measure(
		draw,
		0,
		0,
		90,
		function(polygon3d, created)
			render3d.camera:SetPosition(Vec3(0, 1.5, 2))
			render3d.camera:SetAngles{x = math.rad(5), y = 0, z = 0}
			radiance_specular_helpers.AddBox(
				polygon3d,
				created,
				Vec3(-60, -1, -60),
				Vec3(60, 0, 60),
				Material.New{
					ColorMultiplier = Color(1.0, 0.78, 0.34, 1),
					RoughnessMultiplier = 0.4,
					MetallicMultiplier = 1,
				}
			)
			radiance_specular_helpers.AddBox(
				polygon3d,
				created,
				Vec3(-6, 0, -6.2),
				Vec3(6, 6, -5.8),
				Material.New{ColorMultiplier = Color(0.8, 0.8, 0.8, 1), MetallicMultiplier = 0}
			)
			local sun = Entity.New{
				Name = "radiance_specular_sun",
				transform = {},
				light_sun = {Color = Color(1, 0.95, 0.9), Lux = 100000},
			}
			sun.transform:SetRotation(weather.GetSunRotationFromDirection(Vec3(0.3, 0.55, 0.78)))
			created[#created + 1] = sun
		end
	)
	logf(
		"metal floor bounce: raster/path %.3f, mean abs error %.1f%%\n",
		r.ratio,
		r.relative_error * 100
	)
	-- the world cache that the bounced light is read from holds no direction, so a smooth floor passes on only a part of the
	-- sun it mirrors onto the wall, about two thirds here
	T(r.ratio)[">"](0.6)
	T(r.ratio)["<"](1.12)
end)
