local objects = import("goluwa/objects/objects.lua")
local particle_emitter = import("goluwa/render3d/vfx/particle_emitter.lua")
local ParticleEmitter = objects.CreateTemplate("particle_emitter")
ParticleEmitter.Is2D = false
ParticleEmitter:StartStorable()

for _, property in ipairs(particle_emitter.common) do
	ParticleEmitter:StartCategory(property[4])
	ParticleEmitter:GetSet(property[1], property[2], property[3])
end

ParticleEmitter:EndCategory()
ParticleEmitter:EndStorable()

function ParticleEmitter:OnCreate()
	particle_emitter.Add(self, self.ParticleBackend)
end

function ParticleEmitter:OnRemove()
	particle_emitter.Remove(self)
end

function ParticleEmitter:Burst(count)
	particle_emitter.Burst(self, count)
end

function ParticleEmitter:BurstAt(count, position, direction, velocity, arc, side, tint)
	particle_emitter.BurstAt(self, count, position, direction, velocity, arc, side, tint)
end

function ParticleEmitter:Restart()
	particle_emitter.Restart(self)
end

return ParticleEmitter:Register()
