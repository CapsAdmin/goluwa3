local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local Entity = import("goluwa/entities/entity.lua")
local sounds = import("lua/sounds.lua")
-- a heavy is a flying ragdoll npc (kind "heavy", motor "hover", lua/fishing/prefabs/heavy.lua): loyal to whoever it
-- follows, it punches whoever hurts them. This draws its ragdoll and gives it a voice
local META = objects.CreateTemplate("fishing_heavy_npc")
META:StartStorable()
META:GetSet("RagdollModel", "models/player/heavy.mdl")
META:EndStorable()

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.quiet_until = 0

	if RENDER_3D then self:AddGlobalEvent("Update") end
end

function META:PlaySound(path)
	local now = system.GetElapsedTime()

	if self.quiet_until > now then return end

	self.quiet_until = now + 3
	sounds.Emit(self.Owner, path, 100, math.randomf(0.9, 1.1))
end

function META:OnEntityConstructed()
	if network.HasAuthority() then
		self:PlaySound(string.format("vo/heavy_sandwichtaunt%02d.wav", math.random(17)))
	end
end

function META:OnNPCIdle()
	local ai = self.Owner.ai_controller

	if ai:IsFollowingLeader() and math.random() < 0.3 then
		self:PlaySound("vo/heavy_positivevocalization0" .. math.random(5) .. ".wav")
	end
end

function META:OnNPCAttack()
	self:PlaySound(string.format("vo/heavy_meleeing%02d.wav", math.random(8)))
end

-- the ragdoll is drawn where it is shown
function META:OnUpdate()
	if self.visual then return end

	self.visual = Entity.New{
		Name = "visual",
		Parent = self.Owner,
		Transient = true,
		transform = {},
		visual = {ModelPath = self.RagdollModel},
		animator = {Playing = false},
	}
end

return META:Register()
