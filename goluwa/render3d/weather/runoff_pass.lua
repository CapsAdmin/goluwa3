local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local runoff = import("goluwa/render3d/weather/runoff.lua")
return RenderPass.RegisterPass{
	Name = "rain_runoff",
	Pipelines = {
		{
			Name = "rain_runoff",
			ComputePass = true,
			ComputeInput = true,
			OnDraw = function(self, cmd)
				runoff.Update(cmd)
			end,
		},
	},
}
