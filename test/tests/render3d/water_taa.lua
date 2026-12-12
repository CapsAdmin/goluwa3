local T = import("test/environment.lua")
local render3d = import("goluwa/render3d/render3d.lua")
local test_scene = import("goluwa/render3d/tools/test_scene.lua")
local Vec3 = import("goluwa/structs/vec3.lua")

local function luminance(texture, x, y)
	local r, g, b = texture:GetPixelFloat(x, y)
	return r * 0.2126 + g * 0.7152 + b * 0.0722
end

T.Test3DHardwareRayTracing("Graphics render3d taa follows animated water under a still camera", function(draw)
	render3d.Initialize{
		passes = {
			import("goluwa/render3d/lighting/light_grid_pass.lua"),
			import("goluwa/render3d/gbuffer/pass.lua"),
			import("goluwa/render3d/lighting/pass.lua"),
			import("goluwa/render3d/water/pass.lua"),
			import("goluwa/render3d/aa/taa_pass.lua"),
			import("goluwa/render3d/post/blit_pass.lua"),
		},
	}
	test_scene.Reset{sun = {elevation = 20, azimuth = 0}}
	render3d.SetOceanLevel(0)
	render3d.SetOceanEnabled(true)
	local camera = render3d.GetCamera()
	camera:SetFOV(math.rad(60))
	camera:SetPosition(Vec3(0, 4, 0))
	camera:SetAngles{x = math.rad(-25), y = 0, z = 0}
	local lag, level = 0, 0

	for i = 1, 48 do
		draw()

		if i > 40 then
			local source = render3d.GetSceneColor("taa"):Download()
			local output = render3d.GetSceneColor("effects_post"):Download()

			for y = math.floor(output.height * 0.6), math.floor(output.height * 0.9), 8 do
				for x = math.floor(output.width * 0.1), math.floor(output.width * 0.9), 8 do
					local sx = math.floor(x * source.width / output.width)
					local sy = math.floor(y * source.height / output.height)
					lag = lag + math.abs(luminance(output, x, y) - luminance(source, sx, sy))
					level = level + luminance(source, sx, sy)
				end
			end
		end
	end

	test_scene.Reset()
	T(lag / level < 0.09)["=="](true)
end)
