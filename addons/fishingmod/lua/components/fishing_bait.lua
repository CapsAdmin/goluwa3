local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local damage = import("lua/damage.lua")
local UP = Vec3(0, 1, 0)
-- moves the hook it hangs on while it is in the water and nothing bit yet, and loses health to bites
local META = objects.CreateTemplate("fishing_bait")
META:StartStorable()
-- acceleration given to the hook, as floating bait lifts it
META:GetSet("Lift", Vec3())
-- side to side swing while it is reeled in, in m/s² per m/s of the hook; once per 7 m of line
META:GetSet("Sway", 0)
META:EndStorable()

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.phase = 0
	self:AddGlobalEvent("PhysicsUpdate")
end

function META:GetItem()
	return self.Owner.fishing_item
end

function META:OnPhysicsUpdate(dt)
	if not network.HasAuthority() then return end

	local hook = self:GetItem():GetHook()

	if not hook or hook:GetAttached("fish") or not hook:IsInWater() then return end

	local acceleration = self.Lift
	local rod = hook:GetRod()
	local player = hook:GetPlayer()

	if self.Sway ~= 0 and player and rod and rod.reeling then
		local speed = hook:GetVelocity():GetLength()
		self.phase = self.phase + speed * dt * 0.87
		local side = (player.transform:GetPosition() - self:GetItem():GetPosition()):GetCross(UP)

		if side:GetLength() > 1e-3 then
			acceleration = acceleration + side:GetNormalized() * (math.sin(self.phase) * speed * self.Sway)
		end
	end

	if acceleration:GetLength() == 0 then return end

	-- the hook carries the bait, so it is accelerated with the mass of both
	local hook_body = hook:GetBody()
	hook_body:ApplyImpulse(acceleration * ((hook_body:GetMass() + self:GetItem():GetMass()) * dt))
end

function META:TakeBite(fish)
	local item = self:GetItem()
	damage.Deal(
		self.Owner,
		{
			Damage = fish.BaitDamage * fish:GetItem().Size,
			Type = "bite",
			Attacker = fish.Owner,
			Position = item:GetPosition(),
			Force = Vec3(),
		}
	)
end

return META:Register()
