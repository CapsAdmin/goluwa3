-- the source of the script that sets the angles and position of a pac3 part from its proxy parts
return [=[
local objects = import("goluwa/objects/objects.lua")
local pac_part = import("lua/pac3/part.lua")
local Vec3 = import("goluwa/structs/vec3.lua")
local units = import("goluwa/static_world/units.lua")
local META = objects.CreateTemplate("pac_transform_proxy")
META:StartStorable()
pac_part.DeclareProxies(META, {"angles", "position", "angle_offset", "position_offset"})
META:EndStorable()

function META:Initialize()
	self:AddGlobalEvent("LateUpdate")
end

function META:OnLateUpdate(dt)
	if not self.Proxies or self.Owner.visibility_hidden then return end

	local owner = self.Owner
	local values = pac_part.RunProxies(self, dt)
	local angles, position = values.angles, values.position

	if angles then
		-- a part that faces something adds its angles to the facing
		if owner.look_at then
			owner.look_at:SetAngles(Vec3(angles[1], angles[2], angles[3]))
		else
			owner.transform:SetRotation(units.AnglesToEngine(angles[1], angles[2], angles[3]))
		end
	end

	local angle_offset, position_offset = values.angle_offset, values.position_offset

	if angle_offset then
		owner.transform:SetRotationOffset(units.AnglesToEngine(angle_offset[1], angle_offset[2], angle_offset[3]))
	end

	if position_offset then
		owner.transform:SetPositionOffset(
			units.PositionToEngine(Vec3(position_offset[1], position_offset[2], position_offset[3]))
		)
	end

	if position then
		position = units.PositionToEngine(Vec3(position[1], position[2], position[3]))

		-- a part that jiggles is held there
		if owner.spring_follow then
			owner.spring_follow:SetHeldPosition(position)
		else
			owner.transform:SetPosition(position)
		end
	end
end

-- the proxies of a hidden part do not run, as in pac3
function META:OnShow()
	self:OnLateUpdate()
end

return META:Register()
]=]
