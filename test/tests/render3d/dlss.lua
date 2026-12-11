local T = import("test/environment.lua")
local dlss = import("goluwa/render3d/aa/dlss.lua")
local ngx = import("goluwa/bindings/ngx.lua")

T.Test3D("Graphics render3d dlss features are available on nvidia gpus", function()
	local ok, err = dlss.Initialize()

	if not ok then return T.Unavailable(err) end

	T(dlss.IsAvailable(ngx.Feature.SuperSampling))["=="](true)
	T(dlss.IsAvailable(ngx.Feature.RayReconstruction))["=="](true)
end)
