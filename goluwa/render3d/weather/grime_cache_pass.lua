local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local grime_cache = import("goluwa/render3d/weather/grime_cache.lua")
return RenderPass.RegisterPass{
	Name = "grime_cache",
	Group = "global illumination",
	Pipelines = {
		{
			Name = "grime_cache",
			ComputePass = true,
			ComputeInput = true,
			OnDraw = function(self, cmd)
				grime_cache.Update(cmd)
			end,
		},
	},
}
