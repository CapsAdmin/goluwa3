local objects = import("goluwa/objects/objects.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
local units = import("goluwa/static_world/units.lua")
-- turns its entity to face something every frame, where it is: another node of its prefab instance, the camera,
-- what the character it is on looks at, or the nearest other character. The entity's own turn and scale are
-- replaced by the facing
local LookAt = objects.CreateTemplate("look_at")
LookAt.Is3D = true
LookAt:StartStorable()
LookAt:GetSet("Enabled", true)
-- what it faces: "node" is the Target node, "camera" the viewer's camera, "look" where the nearest entity above
-- it with an eyes component looks (straight ahead of what its prefab is on without one), "nearest" the nearest
-- thing eyes look at that it is not on
LookAt:GetSet("At", "node", {enums = {"node", "camera", "look", "nearest"}})
-- the prefab node (a record's guid) of an entity in the same prefab instance
LookAt:GetSet("Target", "", {callback = "OnTargetChanged"})
-- "yaw" or "pitch" turns it only that way
LookAt:GetSet("Axis", "all", {enums = {"all", "yaw", "pitch"}})
-- pitch, yaw and roll in degrees (Source's angles), added to the facing
LookAt:GetSet("Angles", Vec3(0, 0, 0))
LookAt:EndStorable()

function LookAt:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

function LookAt:OnTargetChanged()
	self.target = nil
end

-- the entity this one is on: the nearest above it with eyes, or what its prefab instance is on
function LookAt:GetWearer()
	local wearer = self.wearer

	if wearer and wearer:IsValid() then return wearer end

	local node = self.Owner:GetParent()

	while node:IsValid() do
		if node.eyes then
			self.wearer = node
			return node
		end

		node = node:GetParent()
	end

	local instance = self.Owner.prefab_owner
	self.wearer = instance and instance.Owner or self.Owner
	return self.wearer
end

local function is_above(entity, other)
	local node = other

	while node:IsValid() do
		if node == entity then return true end

		node = node:GetParent()
	end

	return false
end

function LookAt:GetTargetPosition(from)
	local at = self.At

	if at == "camera" then
		if not RENDER_3D then return end

		return import("goluwa/render3d/render3d.lua").GetCamera():GetPosition()
	elseif at == "look" then
		local wearer = self:GetWearer()
		local position = wearer.eyes and wearer.eyes:GetLookPosition()

		if position then return position end

		-- straight ahead, level with the entity
		local matrix = wearer.transform:GetWorldMatrix()
		local forward = Vec3(-matrix.m20, -matrix.m21, -matrix.m22):GetNormalized()
		return from + forward * 2
	elseif at == "nearest" then
		local Eyes = import("goluwa/entities/components/eyes.lua")
		local found = {}
		local count = 0

		for _, source in ipairs(Eyes.TargetSources) do
			count = source(found, count)
		end

		local best, best_distance

		for i = 1, count do
			local entity = found[i]

			if entity:IsValid() and not is_above(entity, self.Owner) then
				local position = Eyes.GetTargetPosition(entity)
				local distance = (position - from):GetLength()

				if not best_distance or distance < best_distance then
					best, best_distance = position, distance
				end
			end
		end

		return best
	end

	if not (self.target and self.target:IsValid()) then
		local instance = self.Owner.prefab_owner or self.Owner.prefab
		self.target = instance and instance:GetNode(self.Target)

		if not self.target then return end
	end

	return self.target.transform:GetWorldPosition()
end

function LookAt:OnLateUpdate()
	if not self.Enabled then return end

	local transform = self.Owner.transform
	local from = Vec3(transform:GetUnoffsetWorldMatrix():GetTranslation())
	local to = self:GetTargetPosition(from)

	if not to then return end

	local direction = units.PositionFromEngine(to - from)
	local flat = math.sqrt(direction.x * direction.x + direction.y * direction.y)

	if flat < 1e-6 and math.abs(direction.z) < 1e-6 then return end

	local pitch = math.deg(math.atan2(-direction.z, flat))
	local yaw = math.deg(math.atan2(direction.y, direction.x))

	if self.Axis == "yaw" then
		pitch = 0
	elseif self.Axis == "pitch" then
		yaw = 0
	end

	local angles = self.Angles
	local world = Matrix44():Identity()
	world:SetRotation(units.AnglesToEngine(angles.x + pitch, angles.y + yaw, angles.z))
	world.m30, world.m31, world.m32 = from.x, from.y, from.z
	-- only turned: where it is stays what it was given. Taken back from the world it would be kept from a frame
	-- where what it is on was not yet where it belongs, such as the frame an outfit is put on in
	local position = transform:GetPosition():Copy()
	transform:SetUnoffsetWorldMatrix(world)
	transform:SetPosition(position)
end

return LookAt:Register()
