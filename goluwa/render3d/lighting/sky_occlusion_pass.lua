local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local sky_occlusion = import("goluwa/render3d/lighting/sky_occlusion.lua")
return RenderPass.RegisterPass{
	Name = "sky_occlusion",
	Pipelines = {
		{
			Name = "sky_occlusion",
			ComputePass = true,
			ComputeInput = true,
			OnDraw = function(self, cmd)
				sky_occlusion.Draw(cmd)
			end,
		},
	},
}
