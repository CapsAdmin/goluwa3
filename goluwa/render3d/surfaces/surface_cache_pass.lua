local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local surface_cache = import("goluwa/render3d/surfaces/surface_cache.lua")
return RenderPass.RegisterPass{
	Name = "surface_cache",
	Group = "global illumination",
	Pipelines = {
		{
			Name = "surface_cache",
			ComputePass = true,
			ComputeInput = true,
			OnDraw = function(self, cmd)
				surface_cache.Update(cmd)
			end,
		},
	},
}
