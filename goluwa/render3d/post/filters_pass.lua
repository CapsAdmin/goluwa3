local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local filters = import("goluwa/render3d/post/filters.lua")
import("goluwa/render3d/post/filters/dv.lua")
import("goluwa/render3d/post/filters/vhs.lua")
import("goluwa/render3d/post/filters/mpeg.lua")
import("goluwa/render3d/post/filters/crt.lua")
return RenderPass.RegisterPass{
	Name = "filters",
	Group = "post processing",
	Requires = {"blit"},
	After = {"blit"},
	Pipelines = filters.GetPipelineConfigs(),
}
