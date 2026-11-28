local T = import("test/environment.lua")
local radiance_specular_helpers = import("test/radiance_specular_helpers.lua")

T.Test3DRayTracing("Graphics render3d radiance specular of dielectrics matches the path tracer", function(draw)
	for _, case in ipairs{
		{0.05, 0, 0.03},
		{0.4, 0, 0.03},
		{0.9, 0, 0.03},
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
