local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local fishing = import("lua/fishing.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local META = objects.CreateTemplate("fishing_hook")
META.Network = {
	Rod = {"string", 0.5, "reliable"},
}
META:StartStorable()
META:GetSet("Rod", "")
META:EndStorable()
META.Model = "models/props_junk/meathook001a.mdl"
META.Scale = 0.3
-- the eye at the top of the shank, where the line is tied, in the model's own space
META.AttachPoint = Vec3(-0.0775, 0.3954, -0.007)

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.attached = {}
	self:AddGlobalEvent("Update")
end

function META:OnEntityConstructed()
	if network.HasAuthority() then
		self.Owner:AddComponent(
			"rigid_body",
			{
				ShapeModelPath = self.Model,
				MotionType = "dynamic",
				Mass = 1,
				AutomaticMass = false,
				BuoyancyDensity = 2500,
				Friction = 0.5,
				CanSleep = false,
				CollisionGroup = usercmd.HELD_COLLISION_GROUP,
				CollisionMask = bit.bnot(usercmd.HELD_COLLISION_GROUP),
			}
		)
	end
end

function META:GetBody()
	local body = self.Owner.rigid_body
	return body and body:IsValid() and body or nil
end

function META:GetPosition()
	return self.Owner.transform:GetPosition()
end

-- where the line ties to the hook, in the world
function META:GetAttachPosition()
	local body = self:GetBody()

	-- the transform follows the body only after the physics step, so the body is what the rope has to go by
	if body then
		local scale = self.Owner.transform:GetScale()
		local offset = self.AttachPoint * scale
		return body:GetPosition() + body:GetRotation():VecMul(offset)
	end

	return self.Owner.transform:GetWorldMatrix():TransformVector(self.AttachPoint)
end

function META:GetVelocity()
	local body = self:GetBody()

	if body then return body:GetVelocity() end

	return self.render_velocity
end

function META:GetWaterDepth()
	return fishing.GetWaterDepth(self:GetPosition())
end

function META:IsInWater()
	return self:GetWaterDepth() ~= nil
end

function META:GetRod()
	if self.Rod == "" then return end

	local rod = objects.GetObjectByGUID(self.Rod)
	return rod:IsValid() and rod.fishing_rod or nil
end

-- the player holding the rod this hook hangs from
function META:GetPlayer()
	local rod = self:GetRod()
	return rod and rod:GetPlayer()
end

-- "bait" and "fish", one of each at most; kept by the authority
function META:GetAttached(kind)
	local component = self.attached[kind]
	return component and component:IsValid() and component or nil
end

function META:SetAttached(kind, component)
	self.attached[kind] = component
end

-- what the player would reel in: the fish if there is one, else the bait
function META:GetCatch()
	return self:GetAttached("fish") or self:GetAttached("bait")
end

function META:DetachAll()
	for _, kind in ipairs{"fish", "bait"} do
		local component = self:GetAttached(kind)

		if component then component:Detach() end
	end
end

function META:OnUpdate(dt)
	if network.HasAuthority() or dt <= 0 then return end

	local position = self:GetPosition()

	if self.last_position then
		self.render_velocity = (position - self.last_position) / dt
	end

	self.last_position = position:Copy()
end

function META:OnRemove()
	if network.HasAuthority() then self:DetachAll() end
end

return META:Register()
