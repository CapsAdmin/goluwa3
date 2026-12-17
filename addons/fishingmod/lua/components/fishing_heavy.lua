local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local bullets = import("lua/bullets.lua")
local fishing = import("lua/fishing.lua")
-- the can on the hook comes with a heavy: a ragdoll that flies to whoever hooked it, else to the nearest player
local META = objects.CreateTemplate("fishing_heavy")
META.Network = {
	Ragdoll = {"string", 0.5, "reliable"},
}
META:StartStorable()
META:GetSet("RagdollModel", "models/player/heavy.mdl")
META:GetSet("FollowRange", fishing.Units(1000))
-- hovers this far from the player it follows
META:GetSet("HoverDistance", fishing.Units(200))
META:GetSet("FlyAcceleration", 6)
META:EndStorable()
META:GetSet("Ragdoll", "")

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.quiet_until = 0

	if RENDER_3D then self:AddGlobalEvent("Update") end
end

function META:GetItem()
	return self.Owner.fishing_item
end

function META:GetRagdoll()
	if self.Ragdoll == "" then return end

	local ragdoll = objects.GetObjectByGUID(self.Ragdoll)
	return ragdoll:IsValid() and ragdoll or nil
end

function META:PlaySound(path)
	local now = system.GetElapsedTime()

	if self.quiet_until > now then return end

	self.quiet_until = now + 3
	sounds.Emit(self:GetRagdoll() or self.Owner, path, 100, math.randomf(0.9, 1.1))
end

function META:OnEntityConstructed()
	if not network.HasAuthority() then return end

	local ragdoll = Entity.New{
		Name = "fishing_heavy",
		transform = {Position = self:GetItem():GetPosition() + Vec3(0, 1, 0)},
		network = SERVER and {} or nil,
		source_ragdoll = {ModelPath = self.RagdollModel},
	}
	self:SetRagdoll(ragdoll:GetGUID())
	self:PlaySound(string.format("vo/heavy_sandwichtaunt%02d.wav", math.random(17)))
end

function META:FindTarget()
	local item = self:GetItem()
	local hook = item:GetHook()
	local player = hook and hook:GetPlayer()

	if player then return player end

	local position = item:GetPosition()
	local best, best_distance = nil, self.FollowRange

	for _, candidate in ipairs(fishing.GetPlayers()) do
		local distance = candidate.transform:GetPosition():Distance(position)

		if distance < best_distance then best, best_distance = candidate, distance end
	end

	return best
end

-- the heavy flies on its own; the can on the hook is only what was caught
function META:OnFishMove(body, dt)
	local ragdoll = self:GetRagdoll()
	local bodies = ragdoll and ragdoll.source_ragdoll.bodies

	if not (bodies and bodies[2]) then return false end

	local target = self:FindTarget()
	local acceleration = Vec3()

	if target then
		local offset = bullets.GetEye(target) - bodies[1]:GetPosition()
		local distance = offset:GetLength()

		if distance > self.HoverDistance then
			acceleration = offset / distance * self.FlyAcceleration
		end

		if math.random() < dt * 0.06 then
			self:PlaySound("vo/heavy_positivevocalization0" .. math.random(5) .. ".wav")
		end
	end

	for _, part in ipairs(bodies) do
		if part.GravityScale ~= 0 then part:SetGravityScale(0) end

		local mass = part:GetMass()
		part:ApplyImpulse(acceleration * (mass * dt) - part:GetVelocity() * (mass * math.min(dt * 2, 1)))
	end

	return false
end

-- the ragdoll is drawn where it is shown
function META:OnUpdate()
	local ragdoll = self:GetRagdoll()

	if not ragdoll or self.ragdoll_visual then return end

	self.ragdoll_visual = Entity.New{
		Name = "visual",
		Parent = ragdoll,
		Transient = true,
		transform = {},
		visual = {ModelPath = self.RagdollModel},
		animator = {Playing = false},
	}
end

function META:OnRemove()
	local ragdoll = network.HasAuthority() and self:GetRagdoll()

	if ragdoll then ragdoll:Remove() end
end

return META:Register()
