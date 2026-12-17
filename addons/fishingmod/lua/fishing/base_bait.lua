local Vec3 = import("goluwa/structs/vec3.lua")
local damage = import("lua/damage.lua")
local fishing = import("lua/fishing.lua")
local BAIT = {
	ClassName = "base_bait",
	Type = "bait",
	Model = "models/props/de_inferno/goldfish.mdl",
	Mass = 1,
	Health = 100,
}

-- baits move the hook they hang on while it is in the water and nothing bit yet
function BAIT:PhysicsSimulate(body, dt)
	local hook = self:GetHook()

	if not hook or hook:GetAttached("fish") or not hook:IsInWater() then return end

	self:Call("MoveHook", body, dt, hook, hook:GetPlayer())
end

-- accelerates the hook together with everything on it
function BAIT:AddHookAcceleration(acceleration, dt)
	local hook = self:GetHook()
	local hook_body = hook and hook:GetBody()

	if not hook_body then return end

	hook_body:ApplyImpulse(acceleration * ((hook_body:GetMass() + self:GetMass()) * dt))
end

function BAIT:DrainHealth(fish)
	damage.Deal(
		self.Owner,
		{
			Damage = fish:GetDefinition().BaitDamage * fish.Size,
			Type = "bite",
			Attacker = fish.Owner,
			Position = self:GetPosition(),
			Force = Vec3(),
		}
	)
end

return fishing.Register(BAIT)
