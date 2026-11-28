local RenderPass = import("goluwa/render3d/core/render_pass.lua")
local particles = import("goluwa/render3d/vfx/particles.lua")
import("goluwa/render3d/weather/precipitation.lua")
import("goluwa/render3d/vfx/particle_emitter_gpu.lua")
import("goluwa/render3d/surfaces/surface_condition_particles.lua")
return RenderPass.RegisterPass{
	Name = "particles",
	Group = "particles",
	Pipelines = particles.BuildSimulationPasses(),
}
