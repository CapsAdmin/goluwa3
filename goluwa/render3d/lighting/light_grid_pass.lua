local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local light_grid = import("goluwa/render3d/lighting/light_grid.lua")
return RenderPass.RegisterPass{
	Name = "light_grid",
	Group = "lighting",
	Pipelines = {light_grid.pipeline},
}
