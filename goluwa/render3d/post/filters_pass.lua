local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local look = import("goluwa/render3d/post/look.lua")
import("goluwa/render3d/post/filters/light.lua")
import("goluwa/render3d/post/filters/signal.lua")
import("goluwa/render3d/post/filters/video.lua")
import("goluwa/render3d/post/filters/mpeg.lua")
import("goluwa/render3d/post/filters/tape.lua")
import("goluwa/render3d/post/filters/screen.lua")
import("goluwa/render3d/post/filters/film.lua")
import("goluwa/render3d/post/filters/broadcast.lua")
return RenderPass.RegisterPass{
	Name = "filters",
	Group = "post processing",
	Requires = {"blit"},
	After = {"blit"},
	-- draws the pipelines of the chain's post steps, which come and go with the chain, in its order
	Pipelines = {
		{
			Name = "filters",
			ComputePass = true,
			OnDraw = function(self, cmd)
				look.Draw(cmd, "post")
			end,
			PresentTexture = function()
				return look.GetOutputTexture()
			end,
		},
	},
}
