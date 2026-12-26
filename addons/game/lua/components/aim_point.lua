local objects = import("goluwa/objects/objects.lua")
local physics = import("goluwa/physics.lua")
local units = import("goluwa/static_world/units.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local Quat = import("goluwa/structs/quat.lua")
local Matrix44 = import("goluwa/structs/matrix44.lua")
-- its entity is where the character it is under aims: the first thing ahead of the character's eyes, or as
-- far as Distance with nothing there. Its Offset and OffsetRotation are a place in the frame of that point.
-- One on a hidden entity does nothing
local META = objects.CreateTemplate("aim_point")
META.Is3D = true
META:StartStorable()
META:GetSet("Enabled", true)
-- which way the point faces: "normal" out of the surface that was hit, "aim" the way the character aims,
-- "level" that without looking up or down, "none" no way at all
META:GetSet("Facing", "normal", {enums = {"normal", "aim", "level", "none"}})
-- in meters: how far the character's aim reaches
META:GetSet("Distance", 300, {min = 0})
META:GetSet("Offset", Vec3(0, 0, 0))
META:GetSet("OffsetRotation", Quat(0, 0, 0, 1))
META:EndStorable()
local OPTIONS = {IgnoreRigidBodies = false, IgnoreKinematicBodies = false}

function META:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

function META:GetCharacter()
	local character = self.character

	if character and character:IsValid() and self.parent == self.Owner:GetParent() then
		return character
	end

	local node = self.Owner
	self.parent = node:GetParent()

	while node:IsValid() do
		if node.character_pose then
			self.character = node
			return node
		end

		node = node:GetParent()
	end

	self.character = nil
end

-- where the character aims and which way the surface there faces (nil with nothing there), and which way the
-- character aims
function META:GetAim()
	local character = self:GetCharacter()

	if not character then return end

	local movement = character.character_movement
	local origin = character.transform:GetPosition()

	if movement then origin = origin + movement:GetViewOffset() end

	local forward = character.character_pose.aim_rotation:GetForward()
	local hit = physics.RayCastAsync(self, origin, forward, self.Distance, character, nil, OPTIONS)

	if not hit then return origin + forward * self.Distance, nil, forward end

	return hit.position or origin + forward * hit.distance,
	physics.GetHitNormal(hit, origin) or hit.normal,
	forward
end

local function face(direction, level)
	direction = units.PositionFromEngine(direction)
	local flat = math.sqrt(direction.x * direction.x + direction.y * direction.y)
	local pitch = level and 0 or math.deg(math.atan2(-direction.z, flat))
	return units.AnglesToEngine(pitch, math.deg(math.atan2(direction.y, direction.x)), 0)
end

function META:OnLateUpdate()
	if not self.Enabled or self.Owner.visibility_hidden then return end

	local position, normal, forward = self:GetAim()

	if not position then return end

	local facing = self.Facing
	local frame = Matrix44():Identity()

	if facing == "normal" then
		-- with nothing hit it faces back at the character
		frame:SetRotation(face(normal or forward * -1))
	elseif facing ~= "none" then
		frame:SetRotation(face(forward, facing == "level"))
	end

	frame.m30, frame.m31, frame.m32 = position.x, position.y, position.z
	local offset = Matrix44():Identity()
	offset:SetRotation(self.OffsetRotation)
	offset.m30, offset.m31, offset.m32 = self.Offset.x, self.Offset.y, self.Offset.z
	local transform = self.Owner.transform
	local spring = self.Owner.spring_follow

	if spring and spring.Enabled then
		-- one that swings on a spring is pulled to the point, and is where its spring has it
		local position = transform:GetPosition():Copy()
		transform:SetUnoffsetWorldMatrix(offset:GetMultiplied(frame))
		spring:SetHeldPosition(transform:GetPosition())
		transform:SetPosition(position)
	else
		transform:SetUnoffsetWorldMatrix(offset:GetMultiplied(frame))
	end
end

return META:Register()
