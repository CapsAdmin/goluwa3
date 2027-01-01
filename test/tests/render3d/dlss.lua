local T = import("test/environment.lua")
local dlss = import("goluwa/render3d/aa/dlss.lua")
local ngx = import("goluwa/bindings/ngx.lua")

T.Test3D("Graphics render3d dlss features are available on nvidia gpus", function()
	local ok, err = dlss.Initialize()

	if not ok then return T.Unavailable(err) end

	T(dlss.IsAvailable(ngx.Feature.SuperSampling))["=="](true)
	T(dlss.IsAvailable(ngx.Feature.RayReconstruction))["=="](true)
end)

T.Test3D("Graphics render3d ray reconstruction runs the gi per pixel at the gi height", function()
	local render = import("goluwa/render/render.lua")
	local render3d = import("goluwa/render3d/render3d.lua")
	local radiance = import("goluwa/render3d/raytraced/radiance.lua")
	local pvars = import("goluwa/cli/pvars.lua")
	local event = import("goluwa/event.lua")
	local changed

	event.AddListener("AntiAliasingModeChanged", "dlss_test", function(mode)
		changed = mode
	end)

	pvars.SetSession("r_upscale_height", -1)
	pvars.SetSession("radiance_height", 64)
	pvars.SetSession("r_aa", "dlss_rr")
	render3d.UpdateAntiAliasingMode()
	T(changed)["=="]("dlss_rr")
	T(radiance.GetScale())["=="](1)
	T(radiance.GetRayShare())["=="](1)
	T(render3d.GetInternalRenderSize().y)["=="](64)
	pvars.SetSession("r_aa", "taa")
	pvars.SetSession("radiance_rays", "half")
	render3d.UpdateAntiAliasingMode()
	T(changed)["=="]("taa")
	T(radiance.GetRayShare())["=="](2)
	T(render3d.GetInternalRenderSize().y)["=="](render.GetRenderImageSize().y)
	T(radiance.GetScale())["<"](1)
	event.RemoveListener("AntiAliasingModeChanged", "dlss_test")
	pvars.SetSession("radiance_height", 720)
end)
