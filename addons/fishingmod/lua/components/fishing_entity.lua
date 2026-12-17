local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local Entity = import("goluwa/entities/entity.lua")
local constraints = import("goluwa/physics/constraints.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local fishing = import("lua/fishing.lua")
local META = objects.CreateTemplate("fishing_entity")
META.Network = {
	Class = {"string", 0.5, "reliable"},
	Size = {"number", 0.5, "reliable"},
	Dead = {"boolean", 0.1, "reliable"},
	Material = {"string", 0.5, "reliable"},
	Hook = {"string", 0.1, "reliable"},
	Values = {"table", 0.1, "reliable"},
}
META:StartStorable()
META:GetSet("Class", "")
META:GetSet("Size", 1)
META:IsSet("Dead", false)
META:GetSet("Material", "", {callback = "OnMaterialChanged"})
META:EndStorable()
META:GetSet("Hook", "")
META:GetSet("Values", {})

function META:Initialize()
	self.rand = math.random()
	self.time = 0
	self.remove_time = math.huge
	self.hooked_until = 0
	self:AddGlobalEvent("PhysicsUpdate")
	self:AddGlobalEvent("Update")
end

function META:GetDefinition()
	return fishing.Get(self.Class)
end

function META:GetType()
	return self:GetDefinition().Type
end

function META:Call(name, ...)
	local func = self:GetDefinition()[name]

	if func then return func(self, ...) end
end

function META:OnEntityConstructed()
	local definition = self:GetDefinition()

	if network.HasAuthority() then
		self.Owner:AddComponent("rigid_body", definition:GetBodyConfig(self))
	end

	if RENDER_3D then
		self.model = Entity.New{
			Name = "model",
			Parent = self.Owner,
			transform = {},
			visual = {
				ModelPath = definition.Model,
				Visible = not (definition.HideModel or definition.Outfit and fishing.Outfits[definition.Outfit].HideOwner),
			},
			animator = {Playing = false},
		}
		self.model:SetTransient(true)

		if definition.Outfit then
			self.outfit = Entity.New{
				Name = "outfit",
				Parent = self.Owner,
				transform = {},
				prefab = {Path = fishing.Outfits[definition.Outfit].Path},
			}
			self.outfit:SetTransient(true)
		end

		self:OnMaterialChanged()
	end

	self:Call("PostInit")
end

function META:OnMaterialChanged()
	if self.model then
		self.model.visual:SetMaterialOverridePath(self.Material ~= "" and "materials/" .. self.Material .. ".vmt" or "")
	end
end

function META:GetOutfitNode(name)
	return self.outfit.prefab:GetNode(fishing.Outfits[self:GetDefinition().Outfit].Nodes[name])
end

function META:GetOutfitModel(name)
	return self.outfit.prefab:GetNode(fishing.Outfits[self:GetDefinition().Outfit].Models[name])
end

function META:SetValue(key, value)
	if self.Values[key] == value then return end

	local values = table.copy(self.Values)
	values[key] = value
	self:SetValues(values)
end

function META:GetValue(key)
	return self.Values[key]
end

function META:GetBody()
	local body = self.Owner.rigid_body
	return body and body:IsValid() and body or nil
end

function META:GetPosition()
	return self.Owner.transform:GetPosition()
end

function META:GetVelocity()
	local body = self:GetBody()

	if body then return body:GetVelocity() end

	return self.render_velocity or Vec3()
end

function META:GetMass()
	return self:GetBody():GetMass()
end

function META:GetWaterDepth()
	return fishing.GetWaterDepth(self:GetPosition())
end

function META:IsInWater()
	return self:GetWaterDepth() ~= nil
end

-- the body changes velocity by acceleration * dt, as the original changed it every tick with AddVelocity
function META:Accelerate(acceleration, dt)
	local body = self:GetBody()
	body:ApplyImpulse(acceleration * (body:GetMass() * dt))
end

function META:Damp(rate, dt)
	local body = self:GetBody()
	body:ApplyImpulse(body:GetVelocity() * (-math.min(rate * dt, 1) * body:GetMass()))
end

function META:DelayRemove(seconds)
	self.remove_time = system.GetElapsedTime() + seconds
end

function META:GetHook()
	if self.Hook == "" then return end

	local hook = objects.GetObjectByGUID(self.Hook)
	return hook:IsValid() and hook.fishing_hook or nil
end

function META:CanAttach()
	return self.Hook == "" and system.GetElapsedTime() > self.hooked_until
end

function META:Attach(hook)
	assert(network.HasAuthority())

	if self:Call("PreAttach", hook) == false then return false end

	local definition = self:GetDefinition()
	local hook_body = hook:GetBody()
	local rotation = hook_body:GetRotation() * definition.AttachRotation
	local position = hook_body:GetPosition() + hook_body:GetRotation():VecMul(definition.AttachOffset * hook.Owner.transform:GetScale().x)
	local body = self:GetBody()
	body:Teleport(position, rotation)
	body:SetVelocity(hook_body:GetVelocity():Copy())
	body:SetAngularVelocity(Vec3())
	body:SetCanSleep(false)
	self.weld = constraints.Weld(hook_body, body, position)
	self:SetHook(hook.Owner:GetGUID())
	hook:SetAttached(self:GetType(), self)
	self:DelayRemove(100)
	self:Call("OnAttach", hook)
	return true
end

function META:Detach()
	local hook = self:GetHook()

	if self.weld then
		self.weld:Remove()
		self.weld = nil
	end

	self:SetHook("")
	self.hooked_until = system.GetElapsedTime() + 2
	local body = self:GetBody()

	if body then
		body:SetCanSleep(true)
		body:Wake()
	end

	if hook then
		hook:SetAttached(self:GetType(), nil)
		self:Call("OnDetach", hook)
	end
end

function META:Kill()
	if self.Dead then return end

	self:SetDead(true)
	self:Call("OnDeath")
end

function META:Revive()
	if not self.Dead then return end

	self:SetDead(false)
	self:Call("OnRevive")
end

function META:OnDeath()
	if network.HasAuthority() then self:Kill() end
end

function META:OnTakeDamage(info)
	if network.HasAuthority() then self:Call("OnTakeDamage", info) end
end

function META:OnPhysicsUpdate(dt)
	if not network.HasAuthority() or not self:GetBody() then return end

	local in_water = self:IsInWater()

	if in_water ~= self.in_water then
		self.in_water = in_water
		self:Call(in_water and "OnEnterWater" or "OnExitWater")
	end

	self:Call("PhysicsSimulate", self:GetBody(), dt)
end

function META:OnUpdate(dt)
	self.time = self.time + dt

	if network.HasAuthority() then
		if not self:IsValid() then return end

		self:Call("Think", dt)

		if
			self:IsValid() and
			self.Hook == "" and
			system.GetElapsedTime() > self.remove_time and
			not fishing.IsWatched(self:GetPosition())
		then
			self.Owner:Remove()
		end
	elseif self:IsValid() then
		local position = self:GetPosition()

		if self.last_position and dt > 0 then
			self.render_velocity = (position - self.last_position) / dt
		end

		self.last_position = position:Copy()
	end

	if RENDER_3D and self:IsValid() then self:Call("Draw", dt) end
end

function META:OnRemove()
	if self.Hook ~= "" then self:Detach() end

	self:Call("OnRemove")
end

return META:Register()
