local network = import("goluwa/network/network.lua")
local system = import("goluwa/system.lua")
local Entity = import("goluwa/entities/entity.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local sounds = import("lua/sounds.lua")
local bullets = import("lua/bullets.lua")
local fishing = import("lua/fishing.lua")
local FISH = {
	ClassName = "heavy",
	Type = "fish",
	Model = "models/props_junk/popcan01a.mdl",
	Mass = 0.5,
	Forward = false,
	RagdollModel = "models/player/heavy.mdl",
	-- the original spawned as often as anything with no limit; it is a whole ragdoll, so it is rare here
	Rareness = 0.95,
	MaxSpawned = 2,
	FollowRange = fishing.Units(1000),
	-- hovers this far from the player it follows
	HoverDistance = fishing.Units(200),
	FlyAcceleration = 6,
	Description = "Comes with a sandwich.",
}

function FISH:PlaySound(path)
	local now = system.GetElapsedTime()

	if (self.quiet_until or 0) > now then return end

	self.quiet_until = now + 3
	sounds.Emit(self:Call("GetRagdoll") or self.Owner, path, 100, math.randomf(0.9, 1.1))
end

function FISH:GetRagdoll()
	return self.ragdoll and self.ragdoll:IsValid() and self.ragdoll or nil
end

function FISH:PostInit()
	if not network.HasAuthority() then return end

	self.ragdoll = Entity.New{
		Name = "fishing_heavy",
		transform = {Position = self:GetPosition() + Vec3(0, 1, 0)},
		network = SERVER and {} or nil,
		source_ragdoll = {ModelPath = self:GetDefinition().RagdollModel},
	}
	self:SetValue("ragdoll", self.ragdoll:GetGUID())
	self:Call("PlaySound", string.format("vo/heavy_sandwichtaunt%02d.wav", math.random(17)))
end

-- the player this heavy flies to: whoever hooked it, else the nearest one
function FISH:FindTarget()
	local hook = self:GetHook()
	local player = hook and hook:GetPlayer()

	if player then return player end

	local position = self:GetPosition()
	local best, best_distance = nil, self:GetDefinition().FollowRange

	for _, candidate in ipairs(fishing.GetPlayers()) do
		local distance = candidate.transform:GetPosition():Distance(position)

		if distance < best_distance then best, best_distance = candidate, distance end
	end

	return best
end

-- the heavy flies on its own; the can on the hook is only what was caught
function FISH:PreMove(body, dt)
	local ragdoll = self:Call("GetRagdoll")
	local bodies = ragdoll and ragdoll.source_ragdoll.bodies

	if not (bodies and bodies[2]) then return false end

	local definition = self:GetDefinition()
	local target = self:Call("FindTarget")
	local acceleration = Vec3()

	if target then
		local offset = bullets.GetEye(target) - bodies[1]:GetPosition()
		local distance = offset:GetLength()

		if distance > definition.HoverDistance then
			acceleration = offset / distance * definition.FlyAcceleration
		end

		if math.random() < dt * 0.06 then
			self:Call("PlaySound", "vo/heavy_positivevocalization0" .. math.random(5) .. ".wav")
		end
	end

	for _, part in ipairs(bodies) do
		if part.GravityScale ~= 0 then part:SetGravityScale(0) end

		local mass = part:GetMass()
		part:ApplyImpulse(acceleration * (mass * dt) - part:GetVelocity() * (mass * math.min(dt * 2, 1)))
	end

	return false
end

function FISH:Draw(dt)
	local guid = self:GetValue("ragdoll")
	local ragdoll = guid and import("goluwa/objects/objects.lua").GetObjectByGUID(guid)

	if not (ragdoll and ragdoll:IsValid()) then return end

	if not self.ragdoll_visual then
		self.ragdoll_visual = Entity.New{
			Name = "visual",
			Parent = ragdoll,
			transform = {},
			visual = {ModelPath = self:GetDefinition().RagdollModel},
			animator = {Playing = false},
		}
		self.ragdoll_visual:SetTransient(true)
	end
end

function FISH:OnRemove()
	local ragdoll = self:Call("GetRagdoll")

	if ragdoll then ragdoll:Remove() end
end

return fishing.Register(FISH)
