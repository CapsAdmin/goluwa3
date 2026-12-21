local objects = import("goluwa/objects/objects.lua")
local network = import("goluwa/network/network.lua")
local usercmd = import("goluwa/network/usercmd.lua")
local constraints = import("goluwa/physics/constraints.lua")
local system = import("goluwa/system.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local fishing = import("lua/fishing.lua")
local spatial = import("goluwa/entities/spatial.lua")
-- a bait or fish: a body of its model that goes on and off the hook, sized per instance.
-- What it does lives in the fishing_fish or fishing_bait component next to it, and in components of its own
local META = objects.CreateTemplate("fishing_item")
-- found by where it is through goluwa/entities/spatial.lua
META.SpatialIndexed = true
META.Network = {
	Size = {"number", 0.5, "reliable"},
	Material = {"string", 0.5, "reliable"},
	Hook = {"string", 0.1, "reliable"},
	Catcher = {"string", 0.5, "reliable"},
	Cooked = {"number", 0.25, "reliable"},
}
META:StartStorable()
META:GetSet("Size", 1, {callback = "OnSizeChanged"})
META:GetSet("Material", "", {callback = "OnMaterialChanged"})
-- the collision model, also when the root has no model to draw
META:GetSet("ShapeModel", "models/props/de_inferno/goldfish.mdl")
-- models to pick one of when it is made, for both its shape and its root model
META:GetSet("Models", nil, {type = "table", shape = {list = {type = "string"}}})
-- kg at size 1
META:GetSet("Mass", 5)
META:GetSet("BuoyancyDensity", fishing.WaterDensity)
-- where it hangs on the hook, in the hook's frame
META:GetSet("AttachOffset", Vec3())
META:GetSet("AttachRotation", Quat(0, 0, 0, 1))
META:EndStorable()
META:GetSet("Hook", "")
-- the guid of the player whose hook it first bit
META:GetSet("Catcher", "")
-- how cooked it is, up to fishing.BurntAt, from a stove
META:GetSet("Cooked", 0, {callback = "OnCookedChanged"})

function META:Initialize()
	if self.initialized then return end

	self.initialized = true
	self.rand = math.random()
	self.remove_time = math.huge
	self.hooked_until = 0
	self:AddGlobalEvent("Update")
end

function META:OnEntityConstructed()
	self:OnSizeChanged()

	if network.HasAuthority() then
		if self.Models then
			self.ShapeModel = self.Models[math.random(#self.Models)]

			if self.Owner.model then self.Owner.model:SetModelPath(self.ShapeModel) end
		end

		self.Owner:AddComponent(
			"rigid_body",
			{
				ShapeModelPath = self.ShapeModel,
				MotionType = "dynamic",
				Mass = self.Mass * self.Size,
				AutomaticMass = false,
				BuoyancyDensity = self.BuoyancyDensity,
				Friction = 0.6,
				Restitution = 0.1,
				CollisionGroup = usercmd.HELD_COLLISION_GROUP,
				-- like debris: no players and no other fishing entities
				CollisionMask = bit.bnot(usercmd.HELD_COLLISION_GROUP),
			}
		)
	end

	self:OnMaterialChanged()
end

function META:OnSizeChanged()
	if not self.initialized then return end

	local size = self.Size
	self.Owner.transform:SetScale(Vec3(size, size, size))
	local body = self:GetBody()

	if body then body:SetMass(self.Mass * size) end
end

function META:OnMaterialChanged()
	local visual = RENDER_3D and self.Owner.visual

	if visual then
		visual:SetMaterialOverridePath(self.Material ~= "" and "materials/" .. self.Material .. ".vmt" or "")
	end
end

-- the prefab it was made from, which is also its name in the inventory
function META:GetClass()
	return self.Owner.prefab and self.Owner.prefab.Path or ""
end

function META:GetKind()
	return self.Owner.fishing_fish and "fish" or "bait"
end

function META:IsDead()
	local health = self.Owner.health
	return health ~= nil and health:IsDead()
end

function META:Kill()
	local health = self.Owner.health

	if health and not health:IsDead() then
		health:TakeDamage{Damage = health:GetMaxHealth(), Type = "generic"}
	end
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

-- removed after this many seconds unless it is on a hook or someone is near
function META:DelayRemove(seconds)
	self.remove_time = system.GetElapsedTime() + seconds
end

function META:GetHook()
	if self.Hook == "" then return end

	local hook = objects.GetObjectByGUID(self.Hook)
	return hook:IsValid() and hook.fishing_hook or nil
end

function META:GetCatcher()
	if self.Catcher == "" then return end

	local player = objects.GetObjectByGUID(self.Catcher)
	return player:IsValid() and player or nil
end

function META:CanAttach()
	return self.Hook == "" and system.GetElapsedTime() > self.hooked_until
end

function META:Attach(hook)
	assert(network.HasAuthority())
	local hook_body = hook:GetBody()
	local rotation = hook_body:GetRotation() * self.AttachRotation
	local position = hook_body:GetPosition() + hook_body:GetRotation():VecMul(self.AttachOffset * hook.Owner.transform:GetScale().x)
	local body = self:GetBody()
	body:Teleport(position, rotation)
	body:SetVelocity(hook_body:GetVelocity():Copy())
	body:SetAngularVelocity(Vec3())
	body:SetCanSleep(false)
	self.weld = constraints.Weld(hook_body, body, position)
	self:SetHook(hook.Owner:GetGUID())
	hook:SetAttached(self:GetKind(), self)
	self:DelayRemove(100)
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

	if hook then hook:SetAttached(self:GetKind(), nil) end
end

function META:OnUpdate(dt)
	if network.HasAuthority() then
		if
			self.Hook == "" and
			system.GetElapsedTime() > self.remove_time and
			not fishing.IsWatched(self:GetPosition())
		then
			self.Owner:Remove()
		end

		return
	end

	local position = self:GetPosition()

	if self.last_position and dt > 0 then
		self.render_velocity = (position - self.last_position) / dt
	end

	self.last_position = position:Copy()
end

function META:OnRemove()
	if self.Hook ~= "" then self:Detach() end
end

-- a live catch dies as soon as it starts to cook
local KILLED_COOKED = 50

function META:Cook(amount)
	self:SetCooked(math.min(self.Cooked + amount, fishing.BurntAt))
	local health = self.Owner.health

	if self.Cooked >= KILLED_COOKED and health and not health:IsDead() then
		import("lua/damage.lua").Deal(
			self.Owner,
			{
				Damage = 1000,
				Type = "burn",
				Attributes = {"fire"},
				Position = self:GetPosition(),
			}
		)
	end
end

function META:OnCookedChanged()
	local visual = self.Owner.visual

	if not visual then return end

	local tint = self.Cooked > 0 and fishing.GetCookedTint(self.Cooked) or nil
	local current = visual:GetTint()

	if tint and current and tint[1] == current[1] and tint[2] == current[2] then
		return
	end

	visual:SetTint(tint)
end

-- every bait and fish within radius of position, of one kind when given
function META.FindInRadius(position, radius, kind)
	local out = {}
	local items, count = spatial.Gather("fishing_item", position.x, position.z, radius)
	local radius2 = radius * radius

	for i = 1, count, 4 do
		local item = items[i]
		local dx, dy, dz = items[i + 1] - position.x, items[i + 2] - position.y, items[i + 3] - position.z

		if (not kind or item:GetKind() == kind) and dx * dx + dy * dy + dz * dz < radius2 then
			out[#out + 1] = item
		end
	end

	return out
end

-- every bait and fish made from the prefab class
function META.FindByClass(class)
	local out = {}

	for _, item in ipairs(META.Instances or {}) do
		if item:IsValid() and item:GetClass() == class then out[#out + 1] = item end
	end

	return out
end

return META:Register()
