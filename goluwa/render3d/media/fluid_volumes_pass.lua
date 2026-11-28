local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local fluid_volume_passes = import("goluwa/render3d/media/fluid_volume_passes.lua")
return RenderPass.RegisterPass{
	Name = "fluid_volumes",
	Group = "fluid volumes",
	Pipelines = {fluid_volume_passes.simulate},
}
